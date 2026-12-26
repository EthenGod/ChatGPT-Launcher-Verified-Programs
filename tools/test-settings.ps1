#requires -Version 7.4
# No online requests or changes to any of the catalogs.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$sampleFiles = @{
    Catalog = "$root/examples/catalog.json"
    ReleaseRoot = "$root/examples/release-root.json"
    Sources = "$root/examples/github-sources.json"
    Projects = "$root/examples/github-sources.json"
}
$fixed = (Get-Content -Raw $sampleFiles.Catalog | ConvertFrom-Json).programs[0]
$github = (Get-Content -Raw $sampleFiles.Sources | ConvertFrom-Json).sources[0]
$temp = [IO.Path]::GetTempFileName()
function Test-Policy([array]$Rules, [bool]$Accept) {
    $doc = @{schemaVersion=1; rules=$Rules} | ConvertTo-Json -Depth 10
    [IO.File]::WriteAllText($temp, $doc)
    $success = $false
    try {
        $null = & "$PSScriptRoot/check.ps1" @sampleFiles -Settings $temp
        $success = $true
    } catch { if ($Accept) { throw } }
    if ($success -ne $Accept) { throw 'Unexpected review result' }
}
try {
    $a = @{scope='fixed'; id=$fixed.id; version=$fixed.version; policySha256=$fixed.manifestSha256; keys=@('enabled','mode')}
    $b = @{scope='github'; id=$github.id; version=$github.minimumVersion; policySha256=$github.launchPolicySha256; keys=@('port')}
    Test-Policy @($a,$b) $true
    Test-Policy @($a,$a) $false
    Test-Policy @($b,$b) $false
    foreach ($action in @({$it.keys=@('priority')}, {$it.keys=@('requestElevation')}, {$it.keys=@('x','x')},
        {$it.keys=@('constructor')}, {$it.keys=@('pRototype')},
        {$it.policySha256='0'*64}, {$it.id='org.example.other'}, {$it.version='0.0.0'}, {$it.extra='unexpected'})) {
        foreach ($item in @($a,$b)) {
            $it = $item.Clone()
            & $action
            Test-Policy @($it) $false
        }
    }
    & "$PSScriptRoot/check.ps1"
    'PASS fixed and GitHub bindings, changed identity, policy, duplicates and forbidden settings'
} finally {
    [IO.File]::Delete($temp)
}
