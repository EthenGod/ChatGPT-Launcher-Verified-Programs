#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$examples = "$PSScriptRoot/../examples"
$sourcePath = "$examples/github-sources.json"
$sampleFiles = @{
    Catalog = "$examples/catalog.json"
    ReleaseRoot = "$examples/release-root.json"
    Sources = $sourcePath
    Settings = "$examples/settings-rules.json"
    Build = "$examples/timer.build.json"
}
$temp = [IO.Path]::GetTempFileName()
function Test-ProjectSet($Items, [bool]$Valid) {
    $data = @{schemaVersion=1; sources=@($Items)}
    [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $data -Depth 20))
    try {
        & "$PSScriptRoot/check.ps1" @sampleFiles -Projects $temp | Out-Null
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
    $build = Get-Content -LiteralPath $sampleFiles.Build -Raw | ConvertFrom-Json -AsHashtable
    $build.sourceCommit = '0' * 40
    if (Test-Json -Json ($build | ConvertTo-Json -Depth 10) -ErrorAction SilentlyContinue -SchemaFile "$PSScriptRoot/../schemas/github-build.schema.json") {
        throw 'Test package accepted as a release.'
    }
    'PASS project scope, withdrawal and test-only commit rejection'
} finally {
    [IO.File]::Delete($temp)
}
