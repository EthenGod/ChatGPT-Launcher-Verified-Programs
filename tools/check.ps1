#requires -Version 7.4
# Offline only. A successful check does not approve a publisher or a binary.
[CmdletBinding()]
param(
    [string]$Catalog = "$PSScriptRoot/../catalog.json",
    [string]$Sources = "$PSScriptRoot/../github-sources.json",
    [string]$Settings = "$PSScriptRoot/../settings-rules.json",
    [string]$Build,
    [string]$Projects = "$PSScriptRoot/../trusted-projects.json",
    [string]$ReleaseRoot = "$PSScriptRoot/../release-root.json",
    [string]$Withdrawals = "$PSScriptRoot/../release-withdrawals.json",
    [string]$ClientRoot
)
$ErrorActionPreference = 'Stop'

function Test-JsonFields([System.Text.Json.JsonElement]$Value) {
    if ($Value.ValueKind -eq 'Object') {
        $keys = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($pair in $Value.EnumerateObject()) {
            if ($pair.Name -match '[\x00-\x1f\x7f]' -or !$keys.Add($pair.Name)) { throw 'Invalid or duplicate JSON key.' }
            Test-JsonFields $pair.Value
        }
    } elseif ($Value.ValueKind -eq 'String' -and $Value.GetString() -match '[\x00-\x1f\x7f]') {
        throw 'Control character in text.'
    } elseif ($Value.ValueKind -eq 'Array') {
        foreach ($item in $Value.EnumerateArray()) { Test-JsonFields $item }
    }
}

function Read-Record([string]$Path, [string]$Schema) {
    $file = Get-Item -LiteralPath $Path
    if ($file.PSProvider.Name -ne 'FileSystem' -or $file.PSIsContainer -or
        ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Expected a regular JSON file.' }
    if ($file.Length -gt 60000) { throw "$Schema exceeds 60000 bytes." }
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    $json = [Text.UTF8Encoding]::new($false, $true).GetString($bytes)
    if ($json.StartsWith([string][char]0xfeff, [StringComparison]::Ordinal)) { throw 'Unexpected BOM.' }
    $doc = [System.Text.Json.JsonDocument]::Parse($json)
    try { Test-JsonFields $doc.RootElement } finally { $doc.Dispose() }
    if (!(Test-Json -Json $json -SchemaFile "$PSScriptRoot/../schemas/$Schema.schema.json")) {
        throw "Invalid $Schema."
    }
    ConvertFrom-Json -InputObject $json -AsHashtable
}

function Test-FileSet($Record, [string[]]$Dependencies) {
    $paths = @($Record.entry, 'companion.json', 'companion.ui.json') + $Dependencies
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($path in $paths) {
        if (!$seen.Add($path) -or $path -match '(^|/)(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|/|$)' -or
            $path -match '[. ]$') { throw "Unsafe or duplicate path for $($Record.id)." }
    }
    foreach ($path in $paths) {
        for ($pos = $path.IndexOf('/'); $pos -ge 0; $pos = $path.IndexOf('/', $pos + 1)) {
            if ($seen.Contains($path.Substring(0, $pos))) { throw 'File used as a directory.' }
        }
    }
    if ($Record.id -eq 'io.github.ethengod.chatroute' -and $Dependencies -cnotcontains 'sdk/WinDivert.dll') {
        throw 'Missing ChatRoute dependency.'
    }
    return $paths
}

function Test-SameSet([string[]]$Actual, [string[]]$Expected) {
    if ($Actual.Count -ne $Expected.Count) { throw 'Unexpected file count.' }
    foreach ($key in $Expected) {
        if ($Actual -cnotcontains $key) { throw "Missing file: $key" }
    }
}

$fixed = Read-Record $Catalog 'catalog'
$github = Read-Record $Sources 'github-sources'
$pins = @{}
$rules = @{}
foreach ($item in $fixed.programs) {
    $null = [version]$item.version
    $null = Test-FileSet $item @($item.files.psbase.Keys)
    $key = "$($item.id)@$($item.version)"
    if ($pins.ContainsKey($key)) { throw "Duplicate fixed build: $key" }
    $pins[$key] = $item
}
foreach ($rule in $github.sources) {
    $null = [version]$rule.minimumVersion
    if ($rules.ContainsKey($rule.id)) { throw "Duplicate source: $($rule.id)" }
    $rules[$rule.id] = $rule
    foreach ($item in $fixed.programs) {
        if ($item.id -ne $rule.id) { continue }
        if ($item.developer -cne $rule.developer -or $item.projectUrl -ine "https://github.com/$($rule.repository)") {
            throw 'Source conflicts with the publisher or project of a fixed build.'
        }
    }
    $paths = Test-FileSet $rule $rule.dependencies
    if ($rule.release.method -eq 'assets') {
        $map = $rule.release.assets
        Test-SameSet @($map.psbase.Keys) $paths
        $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($value in $map.psbase.Values) {
            if (!$names.Add($value.Replace('{version}', $rule.minimumVersion))) { throw 'Ambiguous asset names.' }
        }
    }
}
# A project is one complete, separately approved rule, never an owner or repository wildcard.
$trusted = Read-Record $Projects 'github-sources'
$seenProjects = @{}
foreach ($project in $trusted.sources) {
    if ($seenProjects.ContainsKey($project.id)) { throw 'Duplicate trusted project.' }
    $seenProjects[$project.id] = $true
    $source = $rules[$project.id]
    if (!$source -or ![string]::Equals(
        (ConvertTo-Json -InputObject $source -Depth 20 -Compress),
        (ConvertTo-Json -InputObject $project -Depth 20 -Compress),
        [StringComparison]::Ordinal)) { throw 'Trusted project must copy the complete approved source rule.' }
}
$permissions = Read-Record $Settings 'settings-rules'
$seenSettings = @{}
foreach ($item in $permissions.rules) {
    $key = "$($item.scope)/$($item.id)@$($item.version)"
    if ($seenSettings.ContainsKey($key)) { throw 'Duplicate settings rule.' }
    $seenSettings[$key] = $true
    if ($item.keys -imatch '^(requestElevation|priority|entry|arguments|hostPath|workingDirectory|runtime|command|executable|dependsOn|constructor|prototype)$') {
        throw 'Settings cannot grant execution privileges.'
    }
    if ($item.scope -ceq 'fixed') {
        $pin = $pins["$($item.id)@$($item.version)"]
        if (!$pin -or $pin.manifestSha256 -cne $item.policySha256) { throw 'Settings rule does not match a fixed build.' }
    } else {
        $rule = $rules[$item.id]
        if (!$rule -or $rule.minimumVersion -cne $item.version -or $rule.launchPolicySha256 -cne $item.policySha256) {
            throw 'Settings rule does not match a source policy.'
        }
    }
}
if ($Build) {
    $record = Read-Record $Build 'github-build'
    $rule = $rules[$record.id]
    if (!$rule -or $rule.release.method -ne 'manifest' -or $rule.repositoryId -ne $record.repositoryId -or
        $rule.entry -cne $record.entry -or [version]$record.version -lt [version]$rule.minimumVersion) {
        throw 'Build does not match the source rule.'
    }
    if ($pins.ContainsKey("$($record.id)@$($record.version)")) { throw 'Version reserved for a fixed build.' }
    if ($record.version -eq $rule.minimumVersion -and $record.manifestSha256 -cne $rule.launchPolicySha256) {
        throw 'Baseline launch policy differs.'
    }
    Test-SameSet @($record.files.psbase.Keys) $rule.dependencies
}
. "$PSScriptRoot/index-common.ps1"
$authority=Read-StrictJson ([IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $ReleaseRoot).Path))
Assert-ReleaseRoot $authority $github $trusted $permissions
$revoked=Read-StrictJson ([IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Withdrawals).Path))
Assert-IndexSchema $revoked withdrawals
if ([Text.Encoding]::UTF8.GetByteCount((Get-CanonicalText $revoked.denied)) -ge 3000) { throw 'Revocation list too large.' }
foreach ($profile in $authority.programs) {
    if (!$profile.project -and !($fixed.programs | Where-Object id -CEQ $profile.id)) {
        throw 'A source-only index entry needs a reviewed fixed program.'
    }
}
if ($ClientRoot) {
    # Compare data only. Never compile or run the client checkout.
    $header=Get-Content -Raw -LiteralPath $ClientRoot
    $embedded=[regex]::Matches($header,'(?m)^inline constexpr char PinnedRoot\[\]=R"root\(([^\r\n]+)\)root";\r?$')
    if ($embedded.Count -ne 1) { throw 'Expected exactly one pinned client root.' }
    $client=Read-StrictJson ([Text.Encoding]::UTF8.GetBytes($embedded[0].Groups[1].Value))
    if ((Get-CanonicalHash $client) -cne (Get-CanonicalHash $authority)) { throw 'Client and catalogue roots differ.' }
}
'PASS offline structure and consistency checks'
