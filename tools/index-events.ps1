#requires -Version 7.5
# The event contains numeric hints only. Membership and revocations come from the protected catalog.
. "$PSScriptRoot/index-status.ps1"

function Read-IndexState($Root,[byte[]]$Head,[byte[]]$Body,[byte[]]$WithdrawalBytes) {
    $envelope=Read-StrictJson $Head 12000
    $status=Read-Envelope $Root $envelope status -PriorStatus
    if ($status.denied -ccontains "key:$($envelope.keyId)") { throw 'Status key is withdrawn.' }
    if ($status.rootSha256 -cne (Get-CanonicalHash $Root) -or $status.bundleSha256 -cne (Get-ByteHash $Body)) {
        throw 'Root or bundle changed. Independent review required.'
    }
    $requested=Read-StrictJson $WithdrawalBytes
    Assert-IndexSchema $requested withdrawals
    foreach ($v in $status.denied) {
        if ($requested.denied -cnotcontains $v) { throw 'Withdrawal rollback.' }
    }
    $bundle=Read-StrictJson $Body
    Assert-IndexSchema $bundle bundle
    $known=@{}
    foreach ($record in $bundle.records) {
        $row=Read-Envelope $Root $record record
        $key="$($row.build.repositoryId)/$($row.release.id)/$($row.build.id)"
        if ($known.ContainsKey($key)) { throw 'Duplicate prior identity.' }
        $known[$key]=@{row=$row;envelope=$record}
    }
    @{status=$status;known=$known;denied=@($requested.denied)}
}
function Test-Withdrawn($Root,$Row,$Denied,[string]$KeyId) {
    $id=$Row.build.id
    $profiles=@($Root.programs | Where-Object id -CEQ $id)
    if ($profiles.Count -ne 1 -or $Row.scopeSha256 -cne (Get-CanonicalHash $profiles[0])) { throw 'Unapproved component.' }
    $profile=$profiles[0]
    return $Denied -ccontains "key:$KeyId" -or $Denied -ccontains "id:$id" -or
        $Denied -ccontains "rule:$($profile.ruleSha256)" -or $Denied -ccontains "build:$id@$($Row.build.version)" -or
        ($profile.project -and $Denied -ccontains "project:$id")
}
function Get-ReleaseEventRecords($Root,$Sources,$Fixed,$State,[long]$RepositoryId,[long]$ReleaseId,$RecordKey) {
    if ($RepositoryId -lt 1 -or $ReleaseId -lt 1) { throw 'Invalid release event.' }
    $kid=Get-TextHash (Get-Point $RecordKey)
    if ($State.denied -ccontains "key:$kid") { throw 'Withdrawn signing key.' }
    $count=0
    foreach ($profile in $Root.programs) {
        $id=$profile.id
        $rule=@($Sources.sources | Where-Object id -CEQ $id)
        if ($rule.Count -ne 1 -or $rule[0].repositoryId -ne $RepositoryId) { continue }
        ++$count
        if ($State.known.ContainsKey("$RepositoryId/$ReleaseId/$id") -or
            $State.denied -ccontains "id:$id" -or $State.denied -ccontains "rule:$($profile.ruleSha256)" -or
            ($profile.project -and $State.denied -ccontains "project:$id")) { continue }
        $row=Get-ComponentRecord $Root $Sources $Fixed $id '' $ReleaseId
        if (!$row -or (Test-Withdrawn $Root $row $State.denied $kid)) { continue }
        New-Envelope $Root $row record $RecordKey
    }
    if (!$count) { throw 'No reviewed component for this repository.' }
}
function New-IndexEvent($Root,$Sources,$Fixed,$State,[array]$Incoming,[long]$RepositoryId,[long]$ReleaseId,$StatusKey,[long]$Now) {
    if ($Now -lt $State.status.issuedAt) { throw 'Clock rollback.' }
    $urgent=$State.denied.Count -gt $State.status.denied.Count
    $out=[Collections.Generic.List[object]]::new()
    foreach ($key in ($State.known.psbase.Keys | Sort-Object -CaseSensitive)) {
        $item=$State.known[$key]
        if (!(Test-Withdrawn $Root $item.row $State.denied $item.envelope.keyId)) { $out.Add($item.envelope) }
    }
    $added=0
    if (!$urgent) {
        foreach ($envelope in $Incoming) {
            $row=Read-Envelope $Root $envelope record
            if ($row.build.repositoryId -ne $RepositoryId -or $row.release.id -ne $ReleaseId) { throw 'Wrong event.' }
            if (Test-Withdrawn $Root $row $State.denied $envelope.keyId) { continue }
            $key="$RepositoryId/$ReleaseId/$($row.build.id)"
            if ($State.known.ContainsKey($key)) {
                if ((Get-CanonicalHash $State.known[$key].row) -cne (Get-CanonicalHash $row)) { throw 'Event fork.' }
                continue
            }
            $out.Add($envelope)
            ++$added
        }
    }
    if (!$urgent -and !$added) { return }
    $next=New-ReleaseSnapshot $Root $Sources $Fixed $out.ToArray() $State.denied ($State.status.sequence+1) $Now $StatusKey $State.status -Accepted $State.known
    $next.withdrawal=$urgent
    return $next
}
# Compare-and-swap the complete pair. Never reuse a candidate sequence after a conflict or lost response.
function Publish-IndexEvent($Root,$Sources,$Fixed,[array]$Incoming,[long]$RepositoryId,[long]$ReleaseId,$StatusKey,
    [scriptblock]$ReadCurrent,[scriptblock]$Publish,[scriptblock]$Delay={param($n) Start-Sleep -Seconds $n}) {
    for ($attempt=0;$attempt -lt 5;++$attempt) {
        try {
            $tip=& $ReadCurrent
            $result=New-IndexEvent $Root $Sources $Fixed $tip.state $Incoming $RepositoryId $ReleaseId $StatusKey ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
            if (!$result) { return }
            if (& $Publish $tip.commit $result) {
                if ($result.withdrawal -and $Incoming.Count) { continue }
                return
            }
        } catch {
            if ($attempt -eq 4 -or $_.Exception.Message -ceq 'GitHub rate limit or access denied.') { throw }
        }
        if ($attempt -lt 4) { & $Delay (1 -shl $attempt) }
    }
    throw 'Publication did not converge. Re-run this event from the current protected branch.'
}
