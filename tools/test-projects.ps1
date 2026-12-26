#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$sourcePath = "$PSScriptRoot/../examples/github-sources.json"
$temp = [IO.Path]::GetTempFileName()
function Test-ProjectSet($Items, [bool]$Valid) {
    $data = @{schemaVersion=1; sources=@($Items)}
    [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $data -Depth 20))
    try {
        & "$PSScriptRoot/check.ps1" -Sources $sourcePath -Projects $temp | Out-Null
    } catch {
        if ($Valid -or $_.Exception.Message -notmatch 'Duplicate trusted project|Trusted project must copy|Found duplicates') { throw }
        return
    }
    if (!$Valid) { throw 'Unexpected project grant.' }
}
try {
    $sample = (Get-Content $sourcePath -Raw | ConvertFrom-Json -AsHashtable).sources
    Test-ProjectSet @() $true
    Test-ProjectSet $sample[0] $true
    Test-ProjectSet $sample $true
    Test-ProjectSet @($sample[0],$sample[0]) $false
    foreach ($field in @('id','repository','ownerId','repositoryId','launchPolicySha256','release')) {
        $changed = (Get-Content $sourcePath -Raw | ConvertFrom-Json -AsHashtable).sources[0]
        $changed[$field] = switch ($field) {
            'id' { 'io.example.other' }
            'repository' { 'example-owner/other' }
            'launchPolicySha256' { 'a' * 64 }
            'release' { $sample[1].release }
            default { 98765432 }
        }
        Test-ProjectSet $changed $false
    }
    'PASS project scope and withdrawal'
} finally {
    [IO.File]::Delete($temp)
}
