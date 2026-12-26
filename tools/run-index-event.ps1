#requires -Version 7.5
[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('Collect','Publish')]$Phase)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$false
if ($env:GITHUB_REPOSITORY -cne 'EthenGod/ChatGPT-Launcher-Verified-Programs' -or
    $env:GITHUB_REPOSITORY_ID -cne '1506028113' -or $env:GITHUB_REPOSITORY_OWNER_ID -cne '168217836' -or
    $env:GITHUB_REF -cne 'refs/heads/main' -or $env:GITHUB_EVENT_NAME -cnotin @('workflow_dispatch','push')) {
    throw 'Not the protected catalog event.'
}
. "$PSScriptRoot/index-publish.ps1"
$repoId=0L; $releaseId=0L
$path=Join-Path $env:RUNNER_TEMP 'signed-candidates.json'
if ($env:GITHUB_EVENT_NAME -ceq 'workflow_dispatch') {
    if ($env:SOURCE_ID -cnotmatch '^[1-9][0-9]{0,15}$' -or $env:RELEASE_NUMBER -cnotmatch '^[1-9][0-9]{0,15}$') { throw 'Expected numeric IDs.' }
    $repoId=[long]$env:SOURCE_ID
    $releaseId=[long]$env:RELEASE_NUMBER
} elseif ($Phase -ceq 'Collect') { throw 'No record key for withdrawals.' }
$root=Read-StrictJson ([IO.File]::ReadAllBytes("$PSScriptRoot/../release-root.json"))
$sources=Read-StrictJson ([IO.File]::ReadAllBytes("$PSScriptRoot/../github-sources.json"))
$fixed=Read-StrictJson ([IO.File]::ReadAllBytes("$PSScriptRoot/../catalog.json"))
$key=Open-EventKey
try {
    $null=& "$PSScriptRoot/check.ps1"
    if ($Phase -ceq 'Collect') {
        $state=(Get-ProtectedTip $root).state
        for ($pass=0;$pass -lt 3;++$pass) {
            try {
                $rows=@(Get-ReleaseEventRecords $root $sources $fixed $state $repoId $releaseId $key)
                break
            } catch {
                if ($pass -eq 2 -or $_.Exception.Message -ceq 'GitHub rate limit or access denied.') { throw }
                Start-Sleep -Seconds (4 -shl $pass)
            }
        }
        $data=@{records=$rows}
        Assert-IndexSchema $data bundle
        $wire=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $data -Depth 12 -Compress))
        if ($wire.Length -gt 60000) { throw 'Candidate set too large.' }
        $output=[IO.File]::Open($path,'CreateNew','Write','None')
        try { $output.Write($wire) } finally { $output.Dispose() }
    } else {
        $incoming=@()
        if ($repoId) {
            $data=Read-StrictJson ([IO.File]::ReadAllBytes($path))
            Assert-IndexSchema $data bundle
            $incoming=@($data.records)
        }
        Publish-IndexEvent $root $sources $fixed $incoming $repoId $releaseId $key {Get-ProtectedTip $root} {
            param($commit,$result) Write-ProtectedTip $commit $result
        }
    }
} finally { $key.Dispose() }
