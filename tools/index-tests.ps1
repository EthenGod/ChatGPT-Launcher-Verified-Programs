#requires -Version 7.5
# Ephemeral keys, in-memory HTTPS substitutes, synthetic component files only.
param([string]$Export)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot/index-publish.ps1"
function Reject([scriptblock]$Action) {
    try { $null=& $Action } catch { return }
    throw "Expected failure in $Action"
}
function Bytes($Json) { return ,([Text.Encoding]::UTF8.GetBytes(($Json | ConvertTo-Json -Compress -Depth 40))) }
function Clone($Object) { Read-StrictJson (Bytes $Object) }
$runner=[Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
$issuer=[Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
try {
    $keys=@(@{role='record';publicKey=(Get-Point $runner)},@{role='status';publicKey=(Get-Point $issuer)})
    $root=Read-StrictJson ([IO.File]::ReadAllBytes("$PSScriptRoot/../examples/release-root.json"))
    $root.keys=$keys
    $name='Example/Tools'
    $id='org.example.widget'
    $manifest=@{id=$id;name='Widget';version='1.0.0';entry=@{runtime='exe';path='Widget.exe'}}
    $display=@{id=$id;developer='Example';projectUrl="https://github.com/$name"}
    $rule=@{type='github';id=$id;name='Widget';developer='Example';repository=$name;repositoryId=42;ownerId=123;
        minimumVersion='1.0.0';entry='Widget.exe';dependencies=@();launchPolicySha256=(Get-CanonicalHash $manifest);
        release=@{method='assets';tagTemplate='v{version}';assets=@{'Widget.exe'='Widget.exe';'companion.json'='widget.json';
        'companion.ui.json'='widget.ui.json'}}}
    $profile=@{id=$id;ruleSha256=(Get-CanonicalHash $rule);project=$true;settings=@();layout=@{type='assets'}}
    $root.programs=@($profile)
    $sources=@{schemaVersion=1;sources=@($rule)}
    $fixed=@{programs=@()}
    $empty=@{rules=@()}
    Assert-ReleaseRoot $root $sources $sources $empty
    Reject {Assert-ReleaseRoot $root $sources @{sources=@()} $empty}
    $bad=Clone $root; $bad.keys[0].publicKey=$bad.keys[1].publicKey
    Reject { Assert-ReleaseRoot $bad $sources $sources $empty }
    $bad=Clone $root; $bad.programs[0].settings=@('admin')
    Reject { Assert-ReleaseRoot $bad $sources $sources $empty }
    $base="/repos/$name"
    $meta=@{}
    $meta[$base]=@{full_name=$name;id=42;owner=@{id=123};private=$false;disabled=$false;archived=$false}
    $assetData=@{11=[byte[]](42,30,12);12=(Bytes $manifest);13=(Bytes $display)}
    $assets=@(foreach ($key in @(11,12,13)) {
        $bytes=$assetData[$key]
        @{name=@('Widget.exe','widget.json','widget.ui.json')[$key-11];id=$key;size=$bytes.Length;
          digest=('sha256:'+(Get-ByteHash $bytes));state='uploaded'}
    })
    $release=@{id=7;url="https://api.github.com$base/releases/7";tag_name='v1.0.0';immutable=$true;prerelease=$false;
        draft=$false;published_at='2026-01-01T00:00:00Z';assets=$assets}
    $meta["$base/releases/7"]=$release
    $meta["$base/git/ref/tags/v1.0.0"]=@{ref='refs/tags/v1.0.0';object=@{type='commit';sha=('a'*40)}}
    $script:calls=0
    function Get-PublicDocument([string]$Path) { ++$script:calls; return $meta[$Path] }
    function Read-PublicBytes([string]$Path,[int]$Limit,[switch]$Asset) {
        if (!$Asset -or $Path -cnotmatch '/assets/(\d+)$') { throw 'Unexpected request.' }
        return ,$assetData[[int]$Matches[1]]
    }
    function Collect { Get-ComponentRecord $root $sources $fixed $id '1.0.0' 7 }
    $doc=Collect
    $assetData[11][1]=8
    Reject { Collect }
    $assetData[11][1]=30
    $release.immutable=$false
    Reject { Collect }
    $release.immutable=$true
    $meta[$base].owner.id=22
    Reject { Collect }
    $meta[$base].owner.id=123
    $fixed.programs=@($manifest)
    Reject { Collect }
    $fixed.programs=@()
    $record=New-Envelope $root $doc record $runner
    Reject { New-Envelope $root $doc record $issuer }
    $now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $snapshot=New-ReleaseSnapshot $root $sources $fixed @($record) @() 1 $now $issuer $null
    $status=Read-Envelope $root (Read-StrictJson $snapshot.status) status
    if ($status.bundleSha256 -cne (Get-ByteHash $snapshot.records)) { throw 'Digest mismatch.' }
    Reject { New-ReleaseSnapshot $root $sources $fixed @($record) @() 1 $now $issuer $status }
    Reject { New-ReleaseSnapshot $root $sources $fixed @($record) @() 2 $now $issuer $status }
    Reject { New-ReleaseSnapshot $root $sources $fixed @($record,$record) @() 2 $now $issuer $status }
    $release.prerelease=$true
    Reject { New-ReleaseSnapshot $root $sources $fixed @($record) @() 2 $now $issuer $status }
    $release.prerelease=$false
    $release.immutable='true'
    Reject { Collect }
    $release.immutable=$true
    $ref=$meta["$base/git/ref/tags/v1.0.0"]
    $ref.object.sha='b'*40
    Reject { New-ReleaseSnapshot $root $sources $fixed @($record) @() 2 $now $issuer $status }
    $ref.object.sha='a'*40
    $backupKey=[Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
    try {
        $next=Clone $root
        $next.epoch++
        $next.keys+=@{role='status';publicKey=(Get-Point $backupKey)}
        $banned=@('key:'+(Get-TextHash (Get-Point $issuer)))
        Reject { New-ReleaseSnapshot $next $sources $fixed @($record) $banned 2 $now $issuer $status }
        $updated=New-ReleaseSnapshot $next $sources $fixed @($record) $banned 2 $now $backupKey $status
        $null=Read-Envelope $next (Read-StrictJson $updated.status) status
        Reject { Read-Envelope $root (Read-StrictJson $updated.status) status }
    } finally { $backupKey.Dispose() }
    $fake=Clone $record; $fake.document+=' '
    Reject { New-ReleaseSnapshot $root $sources $fixed @($fake) @() 2 $now $issuer $status }
    $denied=@("id:$id","key:$($record.keyId)")
    Reject { New-ReleaseSnapshot $root $sources $fixed @($record) $denied 2 $now $issuer $status }
    $withdraw=New-ReleaseSnapshot $root $sources $fixed @() $denied 2 $now $issuer $status
    $revoked=Read-Envelope $root (Read-StrictJson $withdraw.status) status
    Reject { New-ReleaseSnapshot $root $sources $fixed @() @() 3 $now $issuer $revoked }
    Reject { Read-StrictJson ([Text.Encoding]::UTF8.GetBytes('{"id":1,"id":2}')) }
    if ($Export) {
        if (Test-Path $Export) { throw 'New fixture directory required.' }
        [void][IO.Directory]::CreateDirectory($Export)
        [IO.File]::WriteAllBytes("$Export/root.json",(Bytes $root))
        [IO.File]::WriteAllBytes("$Export/sources.json",(Bytes $sources))
        [IO.File]::WriteAllBytes("$Export/status.json",$snapshot.status)
        [IO.File]::WriteAllBytes("$Export/records.json",$snapshot.records)
        [IO.File]::WriteAllBytes("$Export/revoked.json",$withdraw.status)
    }
    # Two independently scoped components in one repository and one release.
    $other=Clone $rule
    $other.id='org.example.other'
    $other.name='Other'
    $other.entry='Other.exe'
    $other.release.assets=@{'Other.exe'='Other.exe';'companion.json'='other.json';'companion.ui.json'='other.ui.json'}
    $otherManifest=Clone $manifest
    $otherManifest.id=$other.id; $otherManifest.name=$other.name; $otherManifest.entry.path=$other.entry
    $other.launchPolicySha256=Get-CanonicalHash $otherManifest
    $otherDisplay=Clone $display; $otherDisplay.id=$other.id
    $sources.sources+=$other
    $root.programs+=@{id=$other.id;ruleSha256=(Get-CanonicalHash $other);project=$true;settings=@();layout=@{type='assets'}}
    Assert-ReleaseRoot $root $sources $sources $empty
    $assetData[14]=[byte[]](43,31,12);$assetData[15]=Bytes $otherManifest;$assetData[16]=Bytes $otherDisplay
    foreach ($key in @(14,15,16)) {
        $bytes=$assetData[$key]
        $release.assets+=@{name=@('Other.exe','other.json','other.ui.json')[$key-14];id=$key;size=$bytes.Length;
            digest=('sha256:'+(Get-ByteHash $bytes));state='uploaded'}
    }
    $first=New-Envelope $root (Collect) record $runner
    $second=New-Envelope $root (Get-ComponentRecord $root $sources $fixed $other.id '1.0.0' 7) record $runner
    $script:calls=0
    $both=New-ReleaseSnapshot $root $sources $fixed @($first,$second) @() 1 $now $issuer $null
    if ($script:calls -ne 3 -or (Read-StrictJson $both.records).records.Count -ne 2) { throw 'Duplicate release lookup.' }
    Reject { New-ReleaseSnapshot $root $sources $fixed @($record,$second) @() 2 $now $issuer $status }
    $clear=Bytes @{schemaVersion=1;denied=@()}
    $blocked=Bytes @{schemaVersion=1;denied=@("id:$id")}
    $initial=New-ReleaseSnapshot $root $sources $fixed @() @() 1 ($now-180*86400) $issuer $null
    $oldState=Read-IndexState $root $initial.status $initial.records $clear
    if (New-IndexEvent $root $sources $fixed $oldState @() 0 0 $issuer $now) { throw 'Periodic re-signing.' }
    Reject { Read-IndexState $root $both.status $initial.records $clear }
    Reject { Get-ReleaseEventRecords $root $sources $fixed $oldState 99 7 $runner }
    $candidates=@(Get-ReleaseEventRecords $root $sources $fixed $oldState 42 7 $runner)
    if ($candidates.Count -ne 2) { throw 'Failed to discover both component versions.' }
    Reject { New-IndexEvent $root $sources $fixed $oldState $candidates 42 88 $issuer $now }
    $indexed=New-IndexEvent $root $sources $fixed $oldState $candidates 42 7 $issuer $now
    $state=Read-IndexState $root $indexed.status $indexed.records $clear
    if ($state.status.sequence -ne 2 -or $state.known.Count -ne 2) { throw 'Wrong first event.' }
    $script:calls=0
    if (@(Get-ReleaseEventRecords $root $sources $fixed $state 42 7 $runner).Count -or
        (New-IndexEvent $root $sources $fixed $state $candidates 42 7 $issuer ($now+180*86400)) -or $script:calls) {
        throw 'Duplicate event was not a no-op.'
    }
    # A signed v1 baseline is accepted for publisher migration only, never as fresh client evidence.
    $v1=Clone $oldState.status
    $v1.purpose='launcher-status-v1'
    $v1.expiresAt=$v1.issuedAt+600
    $legacy=Read-StrictJson $initial.status
    $v1bytes=Bytes $v1
    $legacy.document=[Text.Encoding]::UTF8.GetString($v1bytes)
    $legacy.signature=[Convert]::ToHexString($issuer.SignData($v1bytes,[Security.Cryptography.HashAlgorithmName]::SHA256,
        [Security.Cryptography.DSASignatureFormat]::IeeeP1363FixedFieldConcatenation)).ToLowerInvariant()
    Reject { Read-Envelope $root $legacy status }
    $fromV1=Read-IndexState $root (Bytes $legacy) $initial.records $clear
    $upgrade=New-IndexEvent $root $sources $fixed $fromV1 $candidates 42 7 $issuer $now
    if ((Read-IndexState $root $upgrade.status $upgrade.records $clear).status.purpose -cne 'launcher-status-v2') {
        throw 'Failed to migrate the next event.'
    }
    $script:round=0
    $script:tip=@{commit=('a'*40);state=$oldState}
    $script:committed=@()
    $read={ return $script:tip }
    $publish={
        param($expected,$change)
        ++$script:round
        if ($script:round -eq 1) {
            # A reviewed withdrawal arrived after this publication had read the old head.
            $script:tip=@{commit=('b'*40);state=(Read-IndexState $root $initial.status $initial.records $blocked)}
            return $false
        }
        if ($expected -cne $script:tip.commit) { throw 'Wrong expected parent.' }
        $query=New-CommitRequest $expected $change
        if ($query.variables.input.expectedHeadOid -cne $expected -or $query.variables.input.fileChanges.additions.Count -ne 2) {
            throw 'Missing atomic compare-and-swap.'
        }
        $next=Read-IndexState $root $change.status $change.records $blocked
        $script:committed+=@($next)
        $script:tip=@{commit=('c'*40);state=$next}
        if ($script:round -eq 3) { throw 'Simulate lost success response.' }
        return $true
    }
    Publish-IndexEvent $root $sources $fixed $candidates 42 7 $issuer $read $publish {}
    if ($script:committed.Count -ne 2 -or $script:committed[0].known.Count -ne 0 -or
        $script:committed[0].status.sequence -ne 2 -or $script:tip.state.status.sequence -ne 3 -or
        $script:tip.state.known.Count -ne 1 -or !$script:tip.state.known.ContainsKey("42/7/$($other.id)")) {
        throw 'Lost concurrent update or withdrawal.'
    }
    $script:calls=0
    $urgent=Read-IndexState $root $indexed.status $indexed.records $blocked
    $offline=New-IndexEvent $root $sources $fixed $urgent @() 0 0 $issuer $now
    if (!$offline.withdrawal -or $script:calls) { throw 'Withdrawal contacted the publisher.' }
    Reject { Read-IndexState $root $offline.status $offline.records $clear }
    $script:attempts=0
    Reject { Publish-IndexEvent $root $sources $fixed @() 0 0 $issuer {++$script:attempts;throw 'offline'} $publish {} }
    if ($script:attempts -ne 5) { throw 'Unbounded retry or no retry.' }
    $script:attempts=0
    Reject { Publish-IndexEvent $root $sources $fixed @() 0 0 $issuer {++$script:attempts;throw 'GitHub rate limit or access denied.'} $publish {} }
    if ($script:attempts -ne 1) { throw 'Retrying while rate limited.' }
    $script:writeAttempt=$false
    function Invoke-RestMethod($Method,$Uri,$MaximumRedirection,$TimeoutSec,$ContentType,$Headers,$Body) {
        if ($Method -cne 'Post' -or $Uri -cne 'https://api.github.com/graphql' -or $MaximumRedirection -ne 0 -or
            $TimeoutSec -ne 30 -or $ContentType -cne 'application/json') { throw 'Incorrect write target.' }
        $write=ConvertFrom-Json $Body -AsHashtable
        if ($write.variables.input.fileChanges.additions.Count -ne 2 -or $write.variables.input.branch.branchName -cne 'main') {
            throw 'Expected a single commit containing both files.'
        }
        $script:writeAttempt=$true
        [pscustomobject]@{data=@{createCommitOnBranch=@{commit=@{oid=('a'*40)}}}}
    }
    if (!(Write-ProtectedTip ('c'*40) $offline) -or !$script:writeAttempt) { throw 'Mock atomic update failed.' }
    'PASS event-only signing, six-month idle, duplicate suppression, atomic conflict, withdrawal priority, lost response, bounded retry and migration.'
    $sample=Read-StrictJson ([IO.File]::ReadAllBytes("$PSScriptRoot/../examples/chatroute-index.example.json"))
    if ((Get-CanonicalHash $sample.source) -cne $sample.profile.ruleSha256) { throw 'Stale sample.' }
    if (!('ReleaseResources' -as [type])) { Add-Type -Path "$PSScriptRoot/ResourceReader.cs" }
    Reject { [ReleaseResources]::new([byte[]](0,1,2)) }
    'PASS metadata refresh, rotation, independent component scopes, same-release batching and malformed PE.'
    'PASS separate roles, public-byte verification, stable release, project, scope, settings, digest, duplicate, replay and withdrawal.'
} finally { $runner.Dispose(); $issuer.Dispose() }
