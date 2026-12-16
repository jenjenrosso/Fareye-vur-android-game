# Bağımlılık indirici v3: effKey (gerçek varyant) birleştirmeli iki fazlı çözümleyici.
# -android probu isme göre değil, depolama yoklamasıyla yapılır; sürümde MAX kazanır (Gradle gibi).
param(
    [string]$OutDir = "$env:TEMP\fareye-build\deps"
)
$ErrorActionPreference = 'Stop'

$GM = 'https://dl.google.com/dl/android/maven2'
$MC = 'https://repo1.maven.org/maven2'

$script:requests = @{}   # rawham "g:a" -> vers @()
$script:effReq   = @{}   # effkey "g:effA" -> vers @()
$script:resolved = @{}   # "g|a|v" -> @{effA; xml; repo} / $null
$script:expanded = @{}   # effkey -> walked version
$script:effFromRoot = @{}
$script:probedAndroid = @{}
$script:stats = @{ poms = 0; files = 0; bytes = 0 }

$denyExact = @('ui-test', 'ui-test-junit4', 'ui-test-manifest', 'ui-tooling', 'ui-tooling-data',
    'ui-tooling-preview', 'ui-viewbinding', 'ui-text-google-fonts', 'junit', 'truth', 'guava')
$denySuffix = @('-samples', '-lint')

function Dl([string]$url, [string]$dest) {
    $dir = Split-Path $dest -Parent
    if ($dir -and !(Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
    if (Test-Path $dest) { Remove-Item -Force $dest }
    & curl.exe -s --ssl-no-revoke -o $dest $url
    if ($LASTEXITCODE -ne 0 -or !(Test-Path $dest)) { throw "indirilemedi: $url" }
}

function Repos-For([string]$g) {
    if ($g -like 'androidx.*') { return @($GM) }
    return @($MC)
}

function GPath([string]$g, [string]$a, [string]$v, [string]$f) {
    return "$($g.Replace('.','/'))/$a/$v/$f"
}

function Denied([string]$a) {
    if ($denyExact -contains $a) { return $true }
    foreach ($s in $denySuffix) { if ($a.EndsWith($s)) { return $true } }
    return $false
}

function Get-Pom([string]$g, [string]$a, [string]$v, [string[]]$repos) {
    $rel = GPath $g $a $v "$a-$v.pom"
    $dest = Join-Path $OutDir "_poms\$g.$a-$v.pom"
    if (Test-Path $dest) {
        try { return @{ xml = [xml](Get-Content $dest -Raw); repo = $repos[0] } } catch { }
    }
    foreach ($r in $repos) {
        try {
            Dl "$r/$rel" $dest
            $script:stats.poms++
            return @{ xml = [xml](Get-Content $dest -Raw); repo = $r }
        } catch { }
    }
    return $null
}

function Props-Of($xml, [string[]]$repos) {
    $chain = @()
    $cur = $xml
    $guard = 0
    while ($cur -ne $null -and $guard -lt 8) {
        $guard++
        $chain += $cur
        $p = $cur.project.parent
        if ($p -eq $null) { break }
        $got = Get-Pom $p.groupId $p.artifactId $p.version $repos
        if ($got -eq $null) { break }
        $cur = $got.xml
    }
    $props = @{}
    for ($i = $chain.Count - 1; $i -ge 0; $i--) {
        $pp = $chain[$i].project.properties
        if ($pp -ne $null) {
            foreach ($n in $pp.ChildNodes) {
                if ($n.Name -notlike '#*') { $props[$n.Name] = $n.InnerText }
            }
        }
    }
    return $props
}

function Sub([string]$s, $props) {
    $out = $s
    $guard = 0
    while ($out -match '\$\{([^}]+)\}' -and $guard -lt 10) {
        $guard++
        $k = $Matches[1]
        if ($props.ContainsKey($k)) { $out = $out.Replace('${' + $k + '}', $props[$k]) }
        else { break }
    }
    return $out
}

function Norm-Ver([string]$v) {
    if ($v -match '^\[([^\],]+)\]$') { return $Matches[1] }
    if ($v -match '^[0-9][0-9A-Za-z.\-]*$') { return $v }
    return $null
}

function VerCmp([string]$x, [string]$y) {
    $xs = $x -split '[.\-]'; $ys = $y -split '[.\-]'
    $n = [Math]::Max($xs.Count, $ys.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $a = if ($i -lt $xs.Count) { $xs[$i] } else { '0' }
        $b = if ($i -lt $ys.Count) { $ys[$i] } else { '0' }
        $an = $a -match '^\d+$'; $bn = $b -match '^\d+$'
        if ($an -and $bn) { $d = [long]$a - [long]$b; if ($d -ne 0) { return $d } }
        elseif ($an) { return 1 }
        elseif ($bn) { return -1 }
        else { $d = [string]::Compare($a, $b); if ($d -ne 0) { return $d } }
    }
    return 0
}

function Sort-Desc([array]$vers) {
    $o = @($vers)
    for ($i = 1; $i -lt $o.Count; $i++) {
        $t = $o[$i]; $j = $i - 1
        while ($j -ge 0 -and (VerCmp $o[$j] $t) -lt 0) { $o[$j + 1] = $o[$j]; $j-- }
        $o[$j + 1] = $t
    }
    return $o
}

function Max-Of([array]$vers) {
    $best = $null
    foreach ($v in $vers) { if ($best -eq $null -or (VerCmp $v $best) -gt 0) { $best = $v } }
    return $best
}

function Add-Req([string]$g, [string]$a, [string]$v) {
    if (Denied $a) { return }
    $nv = Norm-Ver $v
    if (!$nv) { return }
    $key = "${g}:${a}"
    if (!$script:requests.ContainsKey($key)) { $script:requests[$key] = @() }
    if ($script:requests[$key] -notcontains $nv) { $script:requests[$key] += $nv }
}

function Probe-Android([string]$g, [string]$base, [string]$v, [string]$repo) {
    $k = "${g}:${base}:${v}"
    if ($script:probedAndroid.ContainsKey($k)) { return $script:probedAndroid[$k] }
    $url = "$repo/$(GPath $g ($base + '-android') $v "$base-android-$v.aar")"
    $ok = $false
    try {
        $h = & curl.exe -s --ssl-no-revoke -I --max-time 30 $url 2>$null
        $code = ($h | Select-String -Pattern '^HTTP/' | Select-Object -Last 1) -replace '.* (\d\d\d) .*', '$1'
        $len = ($h | Select-String -Pattern '^Content-Length:\s*(\d+)' | Select-Object -Last 1)
        $size = if ($len) { [long]$len.Matches[0].Groups[1].Value } else { -1 }
        $ok = ($code -eq '200' -and $size -gt 4096)
    } catch { }
    $script:probedAndroid[$k] = $ok
    return $ok
}

function Resolve-Eff([string]$g, [string]$a, [string]$v) {
    $ck = "$g|$a|$v"
    if ($script:resolved.ContainsKey($ck)) { return $script:resolved[$ck] }
    $repos = Repos-For $g
    $got = Get-Pom $g $a $v $repos
    if ($got -eq $null) { $script:resolved[$ck] = $null; return $null }
    $xml = $got.xml; $repo = $got.repo; $effA = $a
    if ($xml.project.packaging -eq 'aar' -and !$a.EndsWith('-android')) {
        if (Probe-Android $g $a $v $got.repo) {
            $got2 = Get-Pom $g "$a-android" $v $repos
            if ($got2 -ne $null) { $effA = "$a-android"; $xml = $got2.xml; $repo = $got2.repo }
        }
    }
    $r = @{ effA = $effA; xml = $xml; repo = $repo }
    $script:resolved[$ck] = $r
    if ($effA -ne $a) { $script:resolved["$g|$effA|$v"] = $r }
    return $r
}

function Walk-Eff([string]$eff, [string]$v, $r) {
    $g = ($eff -split ':', 2)[0]
    $props = Props-Of $r.xml (Repos-For $g)
    $deps = @()
    if ($r.xml.project.dependencies -ne $null) { $deps += $r.xml.project.dependencies.dependency }
    foreach ($d in $deps) {
        if ($d -eq $null) { continue }
        $scope = if ($d.scope) { $d.scope } else { 'compile' }
        if ($scope -notin @('compile', 'runtime')) { continue }
        if ($d.optional -eq 'true') { continue }
        if ($d.classifier) { continue }
        $type = if ($d.type) { $d.type } else { 'jar' }
        if ($type -notin @('jar', 'aar')) { continue }
        $dg = Sub $d.groupId $props
        $da = Sub $d.artifactId $props
        $dv = Sub $d.version $props
        if (!$dg -or !$da -or !$dv -or $dv -match '\$') { continue }
        Add-Req $dg $da $dv
    }
    $script:expanded[$eff] = $v
}

# --- FAZ 1: yakınsama ---
$bomDest = Join-Path $OutDir '_poms\compose-bom-2024.06.00.pom'
if (!(Test-Path $bomDest)) {
    Dl "$GM/androidx/compose/compose-bom/2024.06.00/compose-bom-2024.06.00.pom" $bomDest
}
$bom = [xml](Get-Content $bomDest -Raw)
$bomVers = @{}
foreach ($d in $bom.project.dependencyManagement.dependencies.dependency) {
    $k = "$($d.groupId):$($d.artifactId)"
    if (!$bomVers.ContainsKey($k)) { $bomVers[$k] = $d.version }
}
function BomV([string]$g, [string]$a) { return $bomVers["${g}:${a}"] }

$roots = @(
    @('androidx.compose.ui', 'ui', (BomV 'androidx.compose.ui' 'ui')),
    @('androidx.compose.ui', 'ui-graphics', (BomV 'androidx.compose.ui' 'ui-graphics')),
    @('androidx.compose.foundation', 'foundation', (BomV 'androidx.compose.foundation' 'foundation')),
    @('androidx.compose.material3', 'material3', (BomV 'androidx.compose.material3' 'material3')),
    @('androidx.compose.animation', 'animation-core', (BomV 'androidx.compose.animation' 'animation-core')),
    @('androidx.compose.runtime', 'runtime', (BomV 'androidx.compose.runtime' 'runtime')),
    @('androidx.activity', 'activity-compose', '1.9.2'),
    @('androidx.core', 'core-ktx', '1.13.1'),
    @('androidx.lifecycle', 'lifecycle-runtime-ktx', '2.8.3'),
    @('org.jetbrains.kotlinx', 'kotlinx-coroutines-android', '1.8.1'),
    @('org.jetbrains.kotlin', 'kotlin-stdlib', '1.9.24'),
    @('org.jetbrains.kotlin', 'kotlin-compiler-embeddable', '1.9.24')
)
$script:rootKeys = @{}
foreach ($r in $roots) {
    Add-Req $r[0] $r[1] $r[2]
    $script:rootKeys["$($r[0]):$($r[1])"] = $true
}

$iter = 0
while ($iter -lt 30) {
    $iter++
    foreach ($raw in @($script:requests.Keys)) {
        $mv = Max-Of $script:requests[$raw]
        $parts = $raw -split ':', 2
        $r = Resolve-Eff $parts[0] $parts[1] $mv
        if ($r -eq $null) { continue }
        $eff = "$($parts[0]):$($r.effA)"
        if (!$script:effReq.ContainsKey($eff)) { $script:effReq[$eff] = @() }
        foreach ($vv in $script:requests[$raw]) {
            if ($script:effReq[$eff] -notcontains $vv) { $script:effReq[$eff] += $vv }
        }
        if ($script:rootKeys.ContainsKey($raw)) { $script:effFromRoot[$eff] = $true }
    }
    $pending = @($script:effReq.Keys | Where-Object {
        $mv = Max-Of $script:effReq[$_]
        !$script:expanded.ContainsKey($_) -or $script:expanded[$_] -ne $mv
    })
    if ($pending.Count -eq 0) { break }
    foreach ($eff in $pending) {
        $parts = $eff -split ':', 2
        $mv = Max-Of $script:effReq[$eff]
        $r = Resolve-Eff $parts[0] $parts[1] $mv
        if ($r -eq $null) {
            if ($script:effFromRoot.ContainsKey($eff)) { throw "kök POM bulunamadı: $eff" }
            Write-Warning "atlanıyor: $eff"
            $script:expanded[$eff] = $mv
            continue
        }
        Walk-Eff $eff $mv $r
    }
}
"FAZ1: $($script:effReq.Count) modul, $iter tur"

foreach ($pair in @(@('androidx.collection:collection', 'androidx.collection:collection-jvm'),
                    @('androidx.annotation:annotation', 'androidx.annotation:annotation-jvm'),
                    @('org.jetbrains.kotlinx:kotlinx-coroutines-core', 'org.jetbrains.kotlinx:kotlinx-coroutines-core-jvm'))) {
    if ($script:effReq.ContainsKey($pair[1])) { $script:effReq.Remove($pair[0]) }
}

# --- FAZ 2: indir ---
$script:entries = @()
foreach ($eff in $script:effReq.Keys) {
    $parts = $eff -split ':', 2
    $done = $false
    foreach ($v in (Sort-Desc $script:effReq[$eff])) {
        $r = Resolve-Eff $parts[0] $parts[1] $v
        if ($r -eq $null) { continue }
        $ext = if ($r.xml.project.packaging -eq 'aar') { 'aar' } else { 'jar' }
        $effA = $r.effA
        $fname = "$effA-$v.$ext"
        $dest = Join-Path $OutDir "$($parts[0])/$fname"
        if (Test-Path $dest) {
            $script:entries += @{ g = $parts[0]; a = $effA; v = $v; file = $dest; ext = $ext }
            $script:stats.files++; $script:stats.bytes += (Get-Item $dest).Length
            $done = $true; break
        }
        try {
            Dl "$($r.repo)/$(GPath $parts[0] $effA $v $fname)" $dest
            $script:entries += @{ g = $parts[0]; a = $effA; v = $v; file = $dest; ext = $ext }
            $script:stats.files++; $script:stats.bytes += (Get-Item $dest).Length
            $done = $true; break
        } catch {
            if (Test-Path $dest) { Remove-Item -Force $dest }
        }
    }
    if (!$done) { Write-Warning "indirilemedi, atlanıyor: $eff" }
}

$plugDest = Join-Path $OutDir 'androidx.compose.compiler/compiler-1.5.14.jar'
if (!(Test-Path $plugDest)) {
    Dl "$GM/androidx/compose/compiler/compiler/1.5.14/compiler-1.5.14.jar" $plugDest
}
$script:stats.files++; $script:stats.bytes += (Get-Item $plugDest).Length

$script:entries | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $OutDir 'manifest.json') -Encoding UTF8
"PON: $($script:effReq.Count) modul, $($script:stats.files) dosya, $([math]::Round($script:stats.bytes/1MB,1)) MB, $($script:stats.poms) pom"
$script:entries | ForEach-Object { "$($_.g):$($_.a):$($_.v) [$([math]::Round((Get-Item $_.file).Length/1KB)) KB]" }
