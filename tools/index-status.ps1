#requires -Version 7.5
. "$PSScriptRoot/index-collect.ps1"

# Only add an already signed, approved release. The ordinary publication job never signs collected hashes.
function New-ReleaseSnapshot($Root,$Sources,$Fixed,[array]$Records,[string[]]$Denied,
    [long]$Sequence,[long]$Now,[long]$Lifetime,[Security.Cryptography.ECDsa]$SigningKey,$Prior) {
    if ($Sequence -lt 1 -or $Lifetime -lt 1 -or $Lifetime -gt 900 -or $Records.Count -gt 128) { throw 'Invalid status window.' }
    if ($Prior) {
        if ($Sequence -le $Prior.sequence -or $Now -lt $Prior.issuedAt) { throw 'Replayed sequence.' }
        foreach ($v in $Prior.denied) { if ($Denied -cnotcontains $v) { throw 'Revocation lost.' } }
    }
    $revocations=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($v in $Denied) { if (!$revocations.Add($v)) { throw 'Repeated revocation.' } }
    if ($revocations.Contains('key:'+(Get-TextHash (Get-Point $SigningKey))) -or
        [Text.Encoding]::UTF8.GetByteCount((Get-CanonicalText $Denied)) -ge 3000) { throw 'Invalid key or revocation set.' }
    $builds=@{}; $identities=@{}; $seen=@{}
    foreach ($envRecord in $Records) {
        $row=Read-Envelope $Root $envRecord record
        $id=$row.build.id
        $version=$row.build.version
        $component="$id@$version"
        $profile=@($Root.programs | Where-Object id -CEQ $id)
        $rule=@($Sources.sources | Where-Object id -CEQ $id)
        if ($profile.Count -ne 1 -or $rule.Count -ne 1 -or ($Fixed.programs | Where-Object {
                $_.id -ceq $id -and $_.version -ceq $version })) { throw 'Outside approved scope.' }
        $rule=$rule[0];$profile=$profile[0]
        if ($row.scopeSha256 -cne (Get-CanonicalHash $profile) -or $row.repository -cne $rule.repository -or
            $row.ownerId -ne $rule.ownerId -or $row.build.repositoryId -ne $rule.repositoryId -or
            $row.launchPolicySha256 -cne $rule.launchPolicySha256 -or $row.build.entry -cne $rule.entry -or
            $row.build.tag -cne $row.release.tag_name -or [version]$version -lt [version]$rule.minimumVersion -or
            $row.release.url -cne "https://api.github.com/repos/$($rule.repository)/releases/$($row.release.id)") {
            throw 'Release identity changed.'
        }
        foreach ($v in @("key:$($envRecord.keyId)","id:$id","build:$component","rule:$($profile.ruleSha256)")) {
            if ($revocations.Contains($v)) { throw 'Remove withdrawn records before signing.' }
        }
        $release="$($rule.repositoryId)/$($row.release.id)"
        $identity=(Get-CanonicalHash $row.release)+$row.build.sourceCommit
        if ($seen.ContainsKey("$id/$release") -or ($identities.ContainsKey($release) -and $identities[$release] -cne $identity)) {
            throw 'Duplicate component or forked release.'
        }
        # Immutable assets do not guarantee that a release is still public and stable.
        # Refresh metadata once per release, even for suites containing several components.
        if (!$identities.ContainsKey($release)) {
            $live=Get-ReleaseIdentity $rule $row.release.id
            if ($live.commit -cne $row.build.sourceCommit -or
                (Get-CanonicalHash $live.release) -cne (Get-CanonicalHash $row.release)) {
                throw 'Public release no longer matches its signed record.'
            }
        }
        $seen["$id/$release"]=$true
        $identities[$release]=$identity
        $content=@{}
        foreach ($field in @('entrySha256','manifestSha256','displaySha256','files')) { $content[$field]=$row.build[$field] }
        $hash=Get-CanonicalHash $content
        if ($builds.ContainsKey($component) -and $builds[$component] -cne $hash) { throw 'Component bytes changed without a version bump.' }
        $builds[$component]=$hash
    }
    $bundle=[ordered]@{records=@($Records)}
    Assert-IndexSchema $bundle bundle
    $bytes=[Text.Encoding]::UTF8.GetBytes(($bundle | ConvertTo-Json -Compress -Depth 40))
    if ($bytes.Length -gt 60000) { throw 'Record set exceeds client limit.' }
    $status=[ordered]@{purpose='launcher-status-v1';catalog=$Root.catalog;catalogId=$Root.catalogId;
        catalogOwnerId=$Root.catalogOwnerId;rootSha256=(Get-CanonicalHash $Root);sequence=$Sequence;issuedAt=$Now;
        expiresAt=($Now+$Lifetime);bundleSha256=(Get-ByteHash $bytes);denied=@($Denied)}
    $signed=New-Envelope $Root $status status $SigningKey
    $head=[Text.Encoding]::UTF8.GetBytes(($signed | ConvertTo-Json -Depth 8 -Compress))
    if ($head.Length -gt 12000) { throw 'Status exceeds client limit.' }
    @{records=$bytes;status=$head}
}
