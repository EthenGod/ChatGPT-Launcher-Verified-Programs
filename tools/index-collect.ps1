#requires -Version 7.5
# Fetch only a reviewed repository and numeric release/asset IDs. Never use a supplied download URL.
. "$PSScriptRoot/index-common.ps1"
function Read-PublicBytes([string]$Path,[int]$Limit,[switch]$Asset) {
    if ($Path -cnotmatch '^/repos/[A-Za-z0-9-]+/[A-Za-z0-9_.-]+(/releases/(assets/)?\d+|/git/ref/tags/[A-Za-z0-9_.-]+|/git/tags/[0-9a-f]{40})?$' -or
        $Path.Contains('..') -or $Path.Contains('/./') -or $Limit -gt 67108864) { throw 'Invalid API request.' }
    $handler=[Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect=$false
    $handler.UseCookies=$false
    $handler.CheckCertificateRevocationList=$true
    $client=[Net.Http.HttpClient]::new($handler)
    $stop=[Threading.CancellationTokenSource]::new(60000)
    try {
        $client.DefaultRequestHeaders.UserAgent.ParseAdd('Launcher-Catalog/1')
        $client.DefaultRequestHeaders.Accept.ParseAdd($(if ($Asset){'application/octet-stream'}else{'application/vnd.github+json'}))
        $uri=[uri]("https://api.github.com"+$Path)
        for ($hop=0;$hop -lt 2;$hop++) {
            $reply=$client.GetAsync($uri,[Net.Http.HttpCompletionOption]::ResponseHeadersRead,$stop.Token).GetAwaiter().GetResult()
            try {
                if ($reply.StatusCode -eq 302 -and !$hop -and $Asset) {
                    $uri=$reply.Headers.Location
                    if (!$uri.IsAbsoluteUri -or $uri.Scheme -cne 'https' -or $uri.Host -cne 'release-assets.githubusercontent.com' -or
                        $uri.Port -ne 443 -or $uri.UserInfo -or $uri.Fragment) { throw 'Unapproved redirect.' }
                    continue
                }
                if ([int]$reply.StatusCode -in 403,429) { throw 'GitHub rate limit or access denied.' }
                if ($reply.StatusCode -ne 200 -or $reply.Content.Headers.ContentLength -gt $Limit) { throw 'Invalid GitHub response.' }
                $stream=$reply.Content.ReadAsStream($stop.Token)
                $buffer=[byte[]]::new(32768); $result=[IO.MemoryStream]::new()
                try {
                    while (($n=$stream.ReadAsync($buffer,0,$buffer.Length,$stop.Token).GetAwaiter().GetResult()) -gt 0) {
                        if ($result.Length+$n -gt $Limit) { throw 'Response exceeds limit.' }
                        $result.Write($buffer,0,$n)
                    }
                    return ,$result.ToArray()
                } finally { $result.Dispose(); $stream.Dispose() }
            } finally { $reply.Dispose() }
        }
    } finally { $stop.Dispose(); $client.Dispose() }
}
function Get-PublicDocument([string]$Path) { Read-StrictJson (Read-PublicBytes $Path 262144) 262144 }

function Get-ReleaseIdentity($Rule,[long]$ReleaseId) {
    if ($ReleaseId -lt 1) { throw 'Invalid release ID.' }
    $base='/repos/'+$Rule.repository
    $repo=Get-PublicDocument $base
    if ($repo.private -isnot [bool] -or $repo.archived -isnot [bool] -or $repo.disabled -isnot [bool] -or
        $repo.full_name -cne $Rule.repository -or $repo.id -ne $Rule.repositoryId -or $repo.owner.id -ne $Rule.ownerId -or
        $repo.private -ne $false -or $repo.archived -ne $false -or $repo.disabled -ne $false) { throw 'Wrong project.' }
    $path="$base/releases/$ReleaseId"
    $rel=Get-PublicDocument $path
    if ($rel.immutable -isnot [bool] -or $rel.draft -isnot [bool] -or $rel.prerelease -isnot [bool] -or
        $rel.id -ne $ReleaseId -or $rel.url -cne "https://api.github.com$path" -or $rel.immutable -ne $true -or
        $rel.draft -ne $false -or $rel.prerelease -ne $false -or $rel.assets.Count -notin (1..128) -or
        $rel.tag_name -cnotmatch '^(?!.*\.\.)[A-Za-z0-9_-][A-Za-z0-9_.-]{0,127}$') { throw 'Expected an immutable stable release.' }
    $ref=Get-PublicDocument "$base/git/ref/tags/$($rel.tag_name)"
    if ($ref.ref -cne "refs/tags/$($rel.tag_name)") { throw 'Tag mismatch.' }
    $refHash=Get-CanonicalHash $ref.object
    for ($depth=0; ;$depth++) {
        $sha=$ref.object.sha
        if ($sha -cnotmatch '^(?!0{40})[a-f0-9]{40}$') { throw 'Invalid SHA.' }
        if ($ref.object.type -ceq 'commit') { break }
        if ($ref.object.type -cne 'tag' -or $depth -ge 3) { throw 'Invalid tag chain.' }
        $ref=Get-PublicDocument "$base/git/tags/$sha"
        if ($ref.sha -cne $sha) { throw 'Wrong annotated tag.' }
    }
    $names=@{}; $ids=@{}
    $assets=foreach ($a in $rel.assets) {
        if ($a.state -cne 'uploaded' -or $a.id -lt 1 -or $a.size -lt 1 -or $a.digest -cnotmatch '^sha256:[a-f0-9]{64}$' -or
            $names.ContainsKey($a.name) -or $ids.ContainsKey($a.id)) { throw 'Ambiguous asset.' }
        $names[$a.name]=$true; $ids[$a.id]=$true
        [ordered]@{id=$a.id;name=$a.name;state=$a.state;size=$a.size;digest=$a.digest}
    }
    $release=[ordered]@{id=$ReleaseId;url=$rel.url;immutable=$true;draft=$false;prerelease=$false;
        tag_name=$rel.tag_name;published_at=$rel.published_at;assets=@($assets)}
    @{release=$release;commit=$sha;reference=$refHash}
}
function Read-Distribution($Rule,$Release,[string]$Name,[int]$Limit) {
    $assets=@($Release.assets | Where-Object name -CEQ $Name)
    if ($assets.Count -ne 1 -or $assets[0].size -gt $Limit) { throw 'Missing or oversized asset.' }
    $asset=$assets[0]
    $bytes=Read-PublicBytes "/repos/$($Rule.repository)/releases/assets/$($asset.id)" $Limit -Asset
    if ($bytes.Length -ne $asset.size -or ('sha256:'+(Get-ByteHash $bytes)) -cne $asset.digest) { throw 'Public digest mismatch.' }
    return ,$bytes
}

function Get-ComponentFiles($Profile,$Rule,$Release,[string]$Version) {
    $layout=$Profile.layout
    $files=@{}
    if ($layout.type -ceq 'rcdata') {
        if (!('ReleaseResources' -as [type])) { Add-Type -Path "$PSScriptRoot/ResourceReader.cs" }
        $container=Read-Distribution $Rule $Release $layout.asset 67108864
        $pe=[ReleaseResources]::new($container)
        try {
            foreach ($path in $layout.resources.psbase.Keys) { $files[$path]=$pe.Extract($layout.resources[$path]) }
        } finally { $pe.Dispose() }
    } elseif ($layout.type -ceq 'assets') {
        if ($Release.tag_name -cne $Rule.release.tagTemplate.Replace('{version}', $Version)) { throw 'Unexpected tag.' }
        $used=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($path in $Rule.release.assets.psbase.Keys) {
            $name=$Rule.release.assets[$path].Replace('{version}',$Version)
            if (!$used.Add($name)) { throw 'Ambiguous asset name for this version.' }
            $files[$path]=Read-Distribution $Rule $Release $name 8388608
        }
    } else { throw 'Unsupported extraction.' }
    return $files
}
function Set-RouteDefaults($Manifest) {
    $config=$Manifest.config
    if ($config.requestElevation -isnot [bool]) { throw 'Missing elevation setting.' }
    if ($Manifest.Contains('settings')) {
        if ($config.Count -ne 1 -or $Manifest.settings.Count -ne 3) { throw 'Unexpected ChatRoute layout.' }
        $keys=@('socksPort','rtc','quic')
        for ($i=0;$i -lt 3;$i++) {
            $s=$Manifest.settings[$i]
            if ($s.key -cne $keys[$i] -or ($i -gt 0 -and $s.default -isnot [bool]) -or
                (!$i -and ($s.default -isnot [long] -or $s.default -lt 1 -or $s.default -gt 65535))) { throw 'Invalid port or mode.' }
            $s.default=if ($i){$false}else{1080}
        }
    } else {
        if ($config.Count -ne 4) { throw 'Invalid ChatRoute configuration.' }
        foreach ($key in @('socksPort','rtcSocksPort','quicSocksPort')) {
            $v=$config[$key]
            if ($v -isnot [long] -or $v -lt 0 -or $v -gt 65535 -or (!$v -and $key -eq 'socksPort')) { throw 'Invalid port.' }
            $config[$key]=if ($key -eq 'socksPort'){1080}else{0}
        }
    }
    $config.requestElevation=$false
}

function Get-ComponentRecord($Root,$Sources,$Fixed,[string]$ProgramId,[string]$Version,[long]$ReleaseId) {
    $profile=@($Root.programs | Where-Object id -CEQ $ProgramId)
    $rule=@($Sources.sources | Where-Object id -CEQ $ProgramId)
    if ($profile.Count -ne 1 -or $rule.Count -ne 1) { throw 'Unreviewed component.' }
    $profile=$profile[0]; $rule=$rule[0]
    if ((Get-CanonicalHash $rule) -cne $profile.ruleSha256) { throw 'Scope mismatch.' }
    $proof=Get-ReleaseIdentity $rule $ReleaseId
    $release=$proof.release
    $pattern='(0|[1-9]\d{0,9})(\.(0|[1-9]\d{0,9})){2}'
    if (!$Version -and $profile.layout.type -ceq 'assets') {
        $parts=$rule.release.tagTemplate.Split('{version}',[StringSplitOptions]::None)
        if ($parts.Count -ne 2) { throw 'Expected one tag version.' }
        $tagPattern='^'+[regex]::Escape($parts[0])+'(?<component>'+$pattern+')'+[regex]::Escape($parts[1])+'$'
        if ($release.tag_name -cnotmatch $tagPattern) { return }
        $Version=$Matches.component
    }
    if (!$Version -and $profile.layout.type -ceq 'rcdata' -and
        !($release.assets | Where-Object name -CEQ $profile.layout.asset)) { return }
    if ($Version -and $Version -cnotmatch ('^'+$pattern+'$')) { throw 'Invalid version.' }
    $files=Get-ComponentFiles $profile $rule $release $Version
    $manifest=Read-StrictJson $files['companion.json']
    if (!$Version) { $Version=$manifest.version }
    if ($Version -cnotmatch ('^'+$pattern+'$') -or [version]$Version -lt [version]$rule.minimumVersion -or
        ($Fixed.programs | Where-Object { $_.id -ceq $ProgramId -and $_.version -ceq $Version })) { throw 'Reserved or invalid version.' }
    $display=Read-StrictJson $files['companion.ui.json']
    if ($manifest.id -cne $rule.id -or $manifest.name -cne $rule.name -or $manifest.version -cne $Version -or
        $manifest.entry.runtime -cne 'exe' -or $manifest.entry.path -cne $rule.entry -or $display.id -cne $rule.id -or
        $display.developer -cne $rule.developer -or $display.projectUrl -cne "https://github.com/$($rule.repository)") {
        throw 'Component identity mismatch.'
    }
    if ($ProgramId -ceq 'io.github.ethengod.chatroute') { Set-RouteDefaults $manifest }
    $manifest.version=$rule.minimumVersion
    if ((Get-CanonicalHash $manifest) -cne $rule.launchPolicySha256) { throw 'Launch policy changed. Review required.' }
    $manifest.version=$Version
    $manifestHash=if ($profile.layout.type -ceq 'assets') { Get-ByteHash $files['companion.json'] } else { Get-CanonicalHash $manifest }
    $deps=@{}
    foreach ($path in $rule.dependencies) { $deps[$path]=Get-ByteHash $files[$path] }
    $build=[ordered]@{schemaVersion=1;repositoryId=$rule.repositoryId;tag=$release.tag_name;sourceCommit=$proof.commit;
        id=$rule.id;version=$Version;entry=$rule.entry;entrySha256=(Get-ByteHash $files[$rule.entry]);
        manifestSha256=$manifestHash;displaySha256=(Get-ByteHash $files['companion.ui.json']);files=$deps}
    if ($profile.layout.type -ceq 'rcdata' -and ($release.assets | Where-Object name -EQ $rule.release.asset)) {
        $legacy=Read-Distribution $rule $release $rule.release.asset 60000
        if ((Get-ByteHash $legacy) -cne (Get-CanonicalHash $build)) { throw 'Conflicting legacy manifest.' }
    }
    if ((Get-CanonicalHash (Get-ReleaseIdentity $rule $ReleaseId)) -cne (Get-CanonicalHash $proof)) { throw 'Release changed.' }
    $document=[ordered]@{purpose='launcher-record-v1';catalog=$Root.catalog;catalogId=$Root.catalogId;
        catalogOwnerId=$Root.catalogOwnerId;scopeSha256=(Get-CanonicalHash $profile);repository=$rule.repository;
        ownerId=$rule.ownerId;launchPolicySha256=$rule.launchPolicySha256;release=$release;build=$build}
    Assert-IndexSchema $document record
    return $document
}
