#requires -Version 7.5
# Only run from the protected catalog checkout. No checkout or subprocess from a publisher.
. "$PSScriptRoot/index-events.ps1"

function Read-IndexBlob([string]$Commit,[string]$Path) {
    if ($Commit -cnotmatch '^[a-f0-9]{40}$' -or $Path -cnotin @('release-index/status.json',
        'release-index/records.json','release-withdrawals.json')) { throw 'Unexpected catalog object.' }
    $entry=git ls-tree -l $Commit -- $Path
    if ($LASTEXITCODE -or !$entry -or $entry -cnotmatch '^100644 blob ([a-f0-9]{40})\s+([0-9]+)\t' -or
        [long]$Matches[2] -gt 60000) { throw 'Missing or invalid baseline. Independent initialization required.' }
    $size=[int]$Matches[2]
    # Git bytes must not pass through the console's newline conversion.
    $info=[Diagnostics.ProcessStartInfo]::new('git')
    $info.WorkingDirectory=$PWD.ProviderPath
    $info.UseShellExecute=$false
    $info.RedirectStandardOutput=$true
    foreach ($arg in @('cat-file','blob',$Matches[1])) { $info.ArgumentList.Add($arg) }
    $child=[Diagnostics.Process]::Start($info)
    try {
        $bytes=[byte[]]::new($size)
        $child.StandardOutput.BaseStream.ReadExactly($bytes,0,$size)
        $child.WaitForExit()
        if ($child.ExitCode) { throw 'Read failed.' }
        return ,$bytes
    } finally { $child.Dispose() }
}
function Get-ProtectedTip($Root) {
    git fetch --quiet --no-tags --depth=1 https://github.com/EthenGod/ChatGPT-Launcher-Verified-Programs.git refs/heads/main
    if ($LASTEXITCODE) { throw 'Failed to refresh main.' }
    $commit=git rev-parse --verify FETCH_HEAD
    if ($LASTEXITCODE -or $commit -cnotmatch '^[0-9a-f]{40}$') { throw 'Invalid current commit.' }
    git diff --quiet HEAD $commit -- .github tools schemas catalog.json github-sources.json trusted-projects.json settings-rules.json release-root.json
    if ($LASTEXITCODE) { throw 'Trust, workflow or reviewer changed. Restart using the reviewed revision.' }
    $head=Read-IndexBlob $commit 'release-index/status.json'
    $body=Read-IndexBlob $commit 'release-index/records.json'
    $denied=Read-IndexBlob $commit 'release-withdrawals.json'
    @{commit=$commit;state=(Read-IndexState $Root $head $body $denied)}
}
function New-CommitRequest([string]$Expected,$Snapshot) {
    if ($Expected -cnotmatch '^[0-9a-f]{40}$') { throw 'Missing expected commit.' }
    $files=@(foreach ($kind in 'records','status') {
        @{path="release-index/$kind.json";contents=[Convert]::ToBase64String($Snapshot[$kind])}
    })
    $inputData=@{branch=@{repositoryNameWithOwner='EthenGod/ChatGPT-Launcher-Verified-Programs';branchName='main'}
        expectedHeadOid=$Expected;fileChanges=@{additions=$files}
        message=@{headline=$(if ($Snapshot.withdrawal) {'Apply reviewed withdrawals'} else {'Index verified release'})}}
    @{query='mutation($input: CreateCommitOnBranchInput!) { createCommitOnBranch(input:$input) { commit { oid } } }'
      variables=@{input=$inputData}}
}
function Write-ProtectedTip([string]$Expected,$Snapshot) {
    $query=New-CommitRequest $Expected $Snapshot
    $response=Invoke-RestMethod -Method Post -Uri 'https://api.github.com/graphql' -MaximumRedirection 0 -TimeoutSec 30 -ContentType 'application/json' -Headers @{
        Authorization=('Bearer '+$env:GH_TOKEN)
    } -Body (ConvertTo-Json $query -Depth 12 -Compress)
    # A conflict or lost response must always lead to another read, never a force push.
    return !$response.PSObject.Properties['errors'] -and $response.data.createCommitOnBranch.commit.oid -cmatch '^[0-9a-f]{40}$'
}
function Open-EventKey {
    if (!$env:INDEX_SIGNING_KEY) { throw 'Missing protected signing credential.' }
    try { $bytes=[Convert]::FromBase64String($env:INDEX_SIGNING_KEY) }
    finally { $env:INDEX_SIGNING_KEY=$null }
    $key=[Security.Cryptography.ECDsa]::Create()
    try {
        $used=0
        $key.ImportPkcs8PrivateKey($bytes,[ref]$used)
        if ($used -ne $bytes.Length) { throw 'Invalid signing credential.' }
        $null=Get-Point $key
        return $key
    } catch { $key.Dispose(); throw 'Invalid signing credential.' }
    finally { [Array]::Clear($bytes,0,$bytes.Length) }
}
