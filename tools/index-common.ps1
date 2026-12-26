#requires -Version 7.4
# Run only from a protected, reviewed checkout. No executable code is loaded from a release.
function Get-ByteHash([byte[]]$Bytes) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}
function Get-TextHash([string]$Text) { Get-ByteHash ([Text.Encoding]::UTF8.GetBytes($Text)) }

# Match AutomationJson::WriteJson (ordinal keys, compact UTF-8, final LF).
function Get-CanonicalText($Value) {
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [Collections.IDictionary]) {
        [string[]]$names = @($Value.psbase.Keys)
        [Array]::Sort($names,[StringComparer]::Ordinal)
        $parts = foreach ($name in $names) {
            (Get-CanonicalText $name) + ':' + (Get-CanonicalText $Value[$name])
        }
        return '{' + ($parts -join ',') + '}'
    }
    if ($Value -is [array]) {
        $parts = foreach ($item in $Value) { Get-CanonicalText $item }
        return '[' + ($parts -join ',') + ']'
    }
    if ($Value -is [string]) {
        if ($Value -match '[\x00-\x1f]') { throw 'Control character in signed field.' }
        return '"' + $Value.Replace('\','\\').Replace('"','\"') + '"'
    }
    if ($Value -is [bool]) { return $Value.ToString().ToLowerInvariant() }
    if ($Value -is [long] -or $Value -is [int]) { return [string]$Value }
    throw 'Use integers, booleans and strings for signed fields.'
}
function Get-CanonicalHash($Value) { Get-TextHash ((Get-CanonicalText $Value) + [char]10) }
function Read-StrictJson([byte[]]$Bytes, [int]$Limit=60000) {
    if (!$Bytes.Length -or $Bytes.Length -gt $Limit) { throw 'Invalid JSON size.' }
    $raw = [Text.UTF8Encoding]::new($false,$true).GetString($Bytes)
    $doc = [System.Text.Json.JsonDocument]::Parse($raw)
    try {
        function Confirm-Names($Element) {
            if ($Element.ValueKind -eq 'Object') {
                $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($pair in $Element.EnumerateObject()) {
                    if (!$seen.Add($pair.Name)) { throw 'Duplicate field.' }
                    Confirm-Names $pair.Value
                }
            } elseif ($Element.ValueKind -eq 'Array') {
                foreach ($item in $Element.EnumerateArray()) { Confirm-Names $item }
            } elseif ($Element.ValueKind -eq 'Number' -and $Element.GetRawText() -cnotmatch '^-?(0|[1-9]\d*)$') {
                throw 'Unsupported number format.'
            }
        }
        Confirm-Names $doc.RootElement
    } finally { $doc.Dispose() }
    # Root-only offline checks still run in 7.4. Signed records preserve timestamp spelling in 7.5+.
    $options=@{}
    if ($PSVersionTable.PSVersion -ge [version]'7.5') { $options.DateKind='String' }
    ConvertFrom-Json -InputObject $raw -AsHashtable -Depth 32 -NoEnumerate @options
}
function Assert-IndexSchema($Value,[string]$Section) {
    $schema = Get-Content -LiteralPath "$PSScriptRoot/../schemas/release-index.schema.json" -Raw | ConvertFrom-Json -AsHashtable
    $schema.Remove('oneOf')
    $schema['$ref'] = '#/$defs/' + $Section
    $json=ConvertTo-Json -InputObject $Value -Compress -Depth 40
    if (!(Test-Json -Json $json -Schema ($schema | ConvertTo-Json -Depth 40 -Compress))) { throw "Invalid $Section." }
}
function Get-Point([Security.Cryptography.ECDsa]$Key) {
    $p=$Key.ExportParameters($false)
    if ($p.Curve.Oid.Value -ne '1.2.840.10045.3.1.7') { throw 'P-256 required.' }
    [Convert]::ToHexString([byte[]]($p.Q.X+$p.Q.Y)).ToLowerInvariant()
}
function Open-Point([string]$Point) {
    $p=[Security.Cryptography.ECParameters]::new()
    $p.Curve=[Security.Cryptography.ECCurve+NamedCurves]::nistP256
    $q=[Security.Cryptography.ECPoint]::new()
    $q.X=[Convert]::FromHexString($Point.Substring(0,64))
    $q.Y=[Convert]::FromHexString($Point.Substring(64))
    $p.Q=$q
    [Security.Cryptography.ECDsa]::Create($p)
}
function Assert-ReleaseRoot($Root,$Sources,$Projects,$Permissions) {
    Assert-IndexSchema $Root root
    $keys=@{}; $ids=@{}
    foreach ($key in $Root.keys) {
        if ($keys.ContainsKey($key.publicKey)) { throw 'Key reuse.' }
        $keys[$key.publicKey]=$key.role
        $point=Open-Point $key.publicKey
        $point.Dispose()
    }
    if ($Root.programs.Count -and ($keys.Values -cnotcontains 'record' -or $keys.Values -cnotcontains 'status')) {
        throw 'Separate record and status keys required.'
    }
    foreach ($profile in $Root.programs) {
        $id=$profile.id
        $rule=@($Sources.sources | Where-Object id -CEQ $id)
        if ($ids.ContainsKey($id) -or $rule.Count -ne 1 -or (Get-CanonicalHash $rule[0]) -cne $profile.ruleSha256) {
            throw 'Unapproved source scope.'
        }
        $ids[$id]=$true
        $rule=$rule[0]
        $project=@($Projects.sources | Where-Object id -CEQ $id)
        if ($profile.project -ne ($project.Count -eq 1) -or ($profile.project -and (Get-CanonicalHash $project[0]) -cne $profile.ruleSha256)) {
            throw 'Project scope mismatch.'
        }
        $grant=@($Permissions.rules | Where-Object { $_.id -ceq $id -and $_.scope -ceq 'github' -and
            $_.version -ceq $rule.minimumVersion -and $_.policySha256 -ceq $rule.launchPolicySha256 })
        foreach ($name in $profile.settings) {
            if ($grant.Count -ne 1 -or $grant[0].keys -cnotcontains $name) { throw 'Unapproved setting.' }
        }
        if ($rule.release.method -ceq 'assets') {
            if ($profile.layout.type -cne 'assets') { throw 'Asset layout required.' }
        } else {
            if ($profile.layout.type -cne 'rcdata' -or $profile.layout.asset -eq $rule.release.asset) { throw 'Invalid container.' }
            $map=$profile.layout.resources
            $paths=@($rule.entry,'companion.json','companion.ui.json') + @($rule.dependencies)
            if ((Compare-Object $paths @($map.psbase.Keys) -CaseSensitive) -or
                @($map.psbase.Values | Sort-Object -Unique).Count -ne $paths.Count) { throw 'Invalid resource map.' }
        }
    }
}
function New-Envelope($Root,$Document,[ValidateSet('status','record')]$Role,[Security.Cryptography.ECDsa]$SigningKey) {
    Assert-IndexSchema $Document $Role
    $point=Get-Point $SigningKey
    if (!($Root.keys | Where-Object { $_.role -ceq $Role -and $_.publicKey -ceq $point })) { throw 'Signer outside root.' }
    $text=ConvertTo-Json -InputObject $Document -Depth 40 -Compress
    $bytes=[Text.Encoding]::UTF8.GetBytes($text)
    if ($bytes.Length -gt 24000) { throw 'Oversize statement.' }
    $sig=$SigningKey.SignData($bytes,[Security.Cryptography.HashAlgorithmName]::SHA256,
        [Security.Cryptography.DSASignatureFormat]::IeeeP1363FixedFieldConcatenation)
    [ordered]@{keyId=(Get-TextHash $point);document=$text;signature=[Convert]::ToHexString($sig).ToLowerInvariant()}
}
function Read-Envelope($Root,$Envelope,[ValidateSet('status','record')]$Role,[switch]$PriorStatus) {
    Assert-IndexSchema $Envelope envelope
    $match=@($Root.keys | Where-Object { $_.role -ceq $Role -and (Get-TextHash $_.publicKey) -ceq $Envelope.keyId })
    if ($match.Count -ne 1) { throw 'Unknown signer.' }
    $key=Open-Point $match[0].publicKey
    try {
        $bytes=[Text.Encoding]::UTF8.GetBytes($Envelope.document)
        if (!$key.VerifyData($bytes,[Convert]::FromHexString($Envelope.signature),
            [Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.DSASignatureFormat]::IeeeP1363FixedFieldConcatenation)) {
            throw 'Bad signature.'
        }
        $doc=Read-StrictJson $bytes 24000
        if ($PriorStatus -and $Role -ceq 'status' -and $doc.purpose -ceq 'launcher-status-v1') {
            Assert-IndexSchema $doc previousStatus
            if ($doc.expiresAt -le $doc.issuedAt -or $doc.expiresAt-$doc.issuedAt -gt 900) {
                throw 'Invalid prior status window.'
            }
        } else { Assert-IndexSchema $doc $Role }
        return $doc
    } finally { $key.Dispose() }
}
