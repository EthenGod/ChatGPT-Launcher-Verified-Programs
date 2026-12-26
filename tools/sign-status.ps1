#requires -Version 7.5
[CmdletBinding(DefaultParameterSetName='Continue')]
param(
    [Parameter(Mandatory)][Security.Cryptography.ECDsa]$SigningKey,
    [Parameter(Mandatory)][long]$Sequence,
    [Parameter(Mandatory)][string]$Destination,
    [Parameter(Mandatory,ParameterSetName='First')][switch]$Initialize,
    [Parameter(Mandatory,ParameterSetName='Continue')][string]$Previous,
    [string[]]$RecordFiles=@(),
    [string[]]$Denied=@(),
    [ValidateRange(1,900)][int]$Lifetime=600
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot/index-status.ps1"
$null=& "$PSScriptRoot/check.ps1"
$root=Read-StrictJson ([IO.File]::ReadAllBytes("$PSScriptRoot/../release-root.json"))
$sources=Read-StrictJson ([IO.File]::ReadAllBytes("$PSScriptRoot/../github-sources.json"))
$fixed=Read-StrictJson ([IO.File]::ReadAllBytes("$PSScriptRoot/../catalog.json"))
if ($Initialize -and $Sequence -ne 1) { throw 'Initialize only sequence 1.' }
if (Test-Path -LiteralPath $Destination) { throw 'Publish to a new directory.' }
$prior=if (!$Initialize) { Read-Envelope $root (Read-StrictJson ([IO.File]::ReadAllBytes($Previous)) 12000) status }
$rows=@(foreach ($file in $RecordFiles) { Read-StrictJson ([IO.File]::ReadAllBytes($file)) })
$result=New-ReleaseSnapshot $root $sources $fixed $rows $Denied $Sequence ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) $Lifetime $SigningKey $prior
$issued=Read-Envelope $root (Read-StrictJson $result.status 12000) status
if ($issued.expiresAt -le [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) { throw 'Refresh took too long.' }
[void][IO.Directory]::CreateDirectory($Destination)
foreach ($file in 'records','status') {
    $stream=[IO.File]::Open((Join-Path $Destination "$file.json"),'CreateNew','Write','None')
    try { $stream.Write($result[$file]) } finally { $stream.Dispose() }
}
