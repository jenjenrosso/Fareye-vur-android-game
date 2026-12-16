# Yinelenen sınıf taraması (d8 öncesi kontrol)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
$depsDir = Join-Path $env:TEMP 'fareye-build\deps'
$m = Get-Content (Join-Path $depsDir 'manifest.json') -Raw | ConvertFrom-Json
$toolchain = @('kotlin-compiler-embeddable', 'kotlin-daemon-embeddable', 'kotlin-script-runtime',
    'kotlin-reflect', 'trove4j', 'kotlin-test', 'junit', 'truth')
$hasA = @{}
foreach ($e in $m) {
    if ($e.ext -eq 'aar' -and $e.a.EndsWith('-android')) {
        $hasA["$($e.g):$($e.a.Substring(0, $e.a.Length - 8))"] = $true
    }
}
$jvmP = @{}
foreach ($e in $m) {
    if ($e.a.EndsWith('-jvm')) { $jvmP["$($e.g):$($e.a.Substring(0, $e.a.Length - 4))"] = $true }
}
$files = @()
foreach ($e in $m) {
    if ($e.a -in $toolchain) { continue }
    if ($e.ext -eq 'aar' -and $hasA.ContainsKey("$($e.g):$($e.a)")) { continue }
    if ($e.ext -eq 'jar' -and $jvmP.ContainsKey("$($e.g):$($e.a)")) { continue }
    if ($e.g -eq 'androidx.collection' -and $e.a -eq 'collection-ktx') { continue }
    $files += $e.file
}
"dosya sayisi: $($files.Count)"
$map = @{}
foreach ($f in $files) {
    $leaf = Split-Path $f -Leaf
    if ($f -like '*.aar') {
        $fs = [IO.File]::OpenRead($f)
        $z = New-Object IO.Compression.ZipArchive($fs, 'Read')
        $cj = @($z.Entries | Where-Object { $_.FullName -eq 'classes.jar' })[0]
        if ($cj -eq $null) { $z.Dispose(); $fs.Dispose(); continue }
        $ms = New-Object IO.MemoryStream
        $cj.Open().CopyTo($ms)
        $inner = New-Object IO.Compression.ZipArchive($ms, 'Read')
        foreach ($en in $inner.Entries) {
            $n = $en.FullName
            if ($n -like '*.class' -and $n -notlike 'META-INF/*') {
                if (!$map.ContainsKey($n)) { $map[$n] = @() }
                $map[$n] += $leaf
            }
        }
        $inner.Dispose(); $z.Dispose(); $fs.Dispose()
    } else {
        $fs = [IO.File]::OpenRead($f)
        $z = New-Object IO.Compression.ZipArchive($fs, 'Read')
        foreach ($en in $z.Entries) {
            $n = $en.FullName
            if ($n -like '*.class' -and $n -notlike 'META-INF/*' -and $n -ne 'module-info.class') {
                if (!$map.ContainsKey($n)) { $map[$n] = @() }
                $map[$n] += $leaf
            }
        }
        $z.Dispose(); $fs.Dispose()
    }
}
$dups = @($map.Keys | Where-Object { $map[$_].Count -gt 1 })
"TOPLAM SINIF: $($map.Count), YINELENEN: $($dups.Count)"
foreach ($k in ($dups | Select-Object -First 30)) { "DUP: $k <= $($map[$k] -join ' | ')" }
