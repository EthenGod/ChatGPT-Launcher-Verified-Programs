#requires -Version 7.5
# No caller-supplied download, digest, command, checkout or trust root.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProgramId,
    [Parameter(Mandatory)][string]$Version,
    [Parameter(Mandatory)][long]$ReleaseId,
    [Parameter(Mandatory)][Security.Cryptography.ECDsa]$SigningKey,
    [Parameter(Mandatory)][string]$Destination
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot/index-collect.ps1"
$null=& "$PSScriptRoot/check.ps1"
$root=Read-StrictJson ([IO.File]::ReadAllBytes("$PSScriptRoot/../release-root.json"))
$sources=Read-StrictJson ([IO.File]::ReadAllBytes("$PSScriptRoot/../github-sources.json"))
$fixed=Read-StrictJson ([IO.File]::ReadAllBytes("$PSScriptRoot/../catalog.json"))
$doc=Get-ComponentRecord $root $sources $fixed $ProgramId $Version $ReleaseId
$record=New-Envelope $root $doc record $SigningKey
$stream=[IO.File]::Open($Destination,'CreateNew','Write','None')
try { $stream.Write([Text.Encoding]::UTF8.GetBytes(($record|ConvertTo-Json -Compress))) }
finally { $stream.Dispose() }
