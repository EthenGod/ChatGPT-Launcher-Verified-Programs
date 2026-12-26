#requires -Version 7.5
. "$PSScriptRoot/index-collect.ps1"

# Only add an already signed, approved release. The ordinary publication job never signs collected hashes.
function New-ReleaseSnapshot($Root,$Sources,$Fixed,[array]$Records,[string[]]$Denied,
    [long]$Sequence,[long]$Now,[Security.Cryptography.ECDsa]$SigningKey,$Prior,[hashtable]$Accepted=@{}) {
    if ($Sequence -lt 1 -or $Records.Count -gt 128) { throw 'Invalid sequence or record count.' }
    $withdrawal=$Prior -and $Denied.Count -gt $Prior.denied.Count
    if ($Prior) {
        if ($Sequence -le $Prior.sequence -or $Now -lt $Prior.issuedAt) { throw 'Replayed sequence.' }
        foreach ($v in $Prior.denied) { if ($Denied -cnotcontains $v) { throw 'Revocation lost.' } }
    }
    $revocations=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($v in $Denied) { if (!$revocations.Add($v)) { throw 'Repeated revocation.' } }
    if ($revocations.Contains('key:'+(Get-TextHash (Get-Point $SigningKey))) -or
        [Text.Encoding]::UTF8.GetByteCount((Get-CanonicalText $Denied)) -ge 3000) { throw 'Invalid key or revocation set.' }
    $builds=@{}; $identities=@{}; $seen=@{}; $confirmed=@{}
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
        # A withdrawal never waits for the publisher. The client separately checks live
        # metadata before showing a badge. Only newly added records need an online check here.
        $previousKey="$release/$id"
        $retained=$Accepted.ContainsKey($previousKey) -and $Accepted[$previousKey].envelope.document -ceq $envRecord.document
        if (!$retained -and !$confirmed.ContainsKey($release)) {
            $live=Get-ReleaseIdentity $rule $row.release.id
            if ($live.commit -cne $row.build.sourceCommit -or
                (Get-CanonicalHash $live.release) -cne (Get-CanonicalHash $row.release)) {
                throw 'Public release no longer matches its signed record.'
            }
            $confirmed[$release]=$true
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
    $status=[ordered]@{purpose='launcher-status-v2';catalog=$Root.catalog;catalogId=$Root.catalogId;
        catalogOwnerId=$Root.catalogOwnerId;rootSha256=(Get-CanonicalHash $Root);sequence=$Sequence;issuedAt=$Now;
        bundleSha256=(Get-ByteHash $bytes);denied=@($Denied)}
    if ($Prior -and !$withdrawal -and $Prior.purpose -ceq 'launcher-status-v2' -and
        $Prior.bundleSha256 -ceq $status.bundleSha256 -and $Prior.rootSha256 -ceq $status.rootSha256) {
        throw 'Unchanged state. No signature needed.'
    }
    $signed=New-Envelope $Root $status status $SigningKey
    $head=[Text.Encoding]::UTF8.GetBytes(($signed | ConvertTo-Json -Depth 8 -Compress))
    if ($head.Length -gt 12000) { throw 'Status exceeds client limit.' }
    @{records=$bytes;status=$head}
}
