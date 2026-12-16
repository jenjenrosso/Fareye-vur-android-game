# Gradle'siz tam derleme: aapt2 + kotlinc(embeddable) + d8 + zipalign + apksigner
param(
    [string]$ProjectDir = "",
    [string]$WorkDir = "$env:TEMP\fareye-build",
    [string]$SdkDir = "$env:LOCALAPPDATA\Android\Sdk"
)
if (!$ProjectDir) { $ProjectDir = Split-Path $PSScriptRoot -Parent }
$ErrorActionPreference = 'Stop'

$DepsDir = Join-Path $WorkDir 'deps'
$Stage = Join-Path $WorkDir 'stage'
$OutApk = Join-Path $ProjectDir 'FareyeVur-debug.apk'

# --- 1. JDK bul ---
$jdk = Get-ChildItem "$env:LOCALAPPDATA\Java" -Directory -Filter 'jdk-*' | Sort-Object Name -Descending | Select-Object -First 1
if (!$jdk) { throw "JDK bulunamadı ($env:LOCALAPPDATA\Java). Önce MS JDK zip açılmalı." }
$env:JAVA_HOME = $jdk.FullName
$env:PATH = "$($jdk.FullName)\bin;$env:PATH"
java -version

# --- 2. SDK paketleri ---
$env:ANDROID_HOME = $SdkDir
$env:PATH = "$SdkDir\cmdline-tools\latest\bin;$env:PATH"
$sm = "$SdkDir\cmdline-tools\latest\bin\sdkmanager.bat"
1..100 | ForEach-Object { 'y' } | & $sm --licenses | Out-Null
& $sm 'platform-tools' 'platforms;android-34' 'build-tools;34.0.0'
$BT = "$SdkDir\build-tools\34.0.0"
$androidJar = "$SdkDir\platforms\android-34\android.jar"
if (!(Test-Path $androidJar)) { throw "android.jar yok: $androidJar" }

# --- 3. AAR aç + sınıfyolu kur ---
if (Test-Path $Stage) { Remove-Item -Recurse -Force $Stage }
New-Item -ItemType Directory -Force "$Stage/flats", "$Stage/gen", "$Stage/classes", "$Stage/dex", "$Stage/aar" | Out-Null
$manifest = Get-Content (Join-Path $DepsDir 'manifest.json') -Raw | ConvertFrom-Json
$toolchain = @('kotlin-compiler-embeddable', 'kotlin-daemon-embeddable', 'kotlin-script-runtime',
    'kotlin-reflect', 'trove4j', 'kotlin-test', 'junit', 'truth')
$cpJars = @()
$hasAndroidVariant = @{}
foreach ($e in $manifest) {
    if ($e.ext -eq 'aar' -and $e.a.EndsWith('-android')) {
        $hasAndroidVariant["$($e.g):$($e.a.Substring(0, $e.a.Length - 8))"] = $true
    }
}
# KMP kökleri -jvm varken düşer (aynı sınıflar iki kez dex'e girer)
$jvmPresent = @{}
foreach ($e in $manifest) {
    if ($e.a.EndsWith('-jvm')) { $jvmPresent["$($e.g):$($e.a.Substring(0, $e.a.Length - 4))"] = $true }
}
$aarList = @()
foreach ($e in $manifest) {
    if ($e.a -in $toolchain) { continue }
    if ($e.ext -eq 'aar' -and $hasAndroidVariant.ContainsKey("$($e.g):$($e.a)")) { continue }
    if ($e.ext -eq 'jar' -and $jvmPresent.ContainsKey("$($e.g):$($e.a)")) { continue }
    if ($e.g -eq 'androidx.collection' -and $e.a -eq 'collection-ktx') { continue }
    if ($e.ext -eq 'jar') { $cpJars += $e.file }
    else {
        $d = Join-Path "$Stage/aar" "$($e.g).$($e.a)"
        New-Item -ItemType Directory -Force $d | Out-Null
        $tmpZip = Join-Path $d '_x.zip'
        Copy-Item $e.file $tmpZip -Force
        Expand-Archive -Force $tmpZip "$d/_x"
        Remove-Item $tmpZip -Force
        $cj = Join-Path "$d/_x" 'classes.jar'
        if (Test-Path $cj) { $cpJars += $cj }
        $aarList += $d
    }
}
# kotlin derleyici + compose eklentisi
$embed = ($manifest | Where-Object { $_.a -eq 'kotlin-compiler-embeddable' }).file
$stdlibJar = ($manifest | Where-Object { $_.g -eq 'org.jetbrains.kotlin' -and $_.a -eq 'kotlin-stdlib' }).file
$annotationsJar = ($manifest | Where-Object { $_.g -eq 'org.jetbrains' -and $_.a -eq 'annotations' }).file
$plugin = Join-Path $DepsDir 'androidx.compose.compiler/compiler-1.5.14.jar'
if (!(Test-Path $embed)) { throw "embeddable compiler yok" }
if (!(Test-Path $plugin)) { throw "compose compiler plugin yok: $plugin" }

# --- 4. aapt2 compile + link ---
# Proje yolu Türkçe karakter içeriyor; aapt2 için ASCII stage alanına kopyala
$stageSrc = "$Stage/src"
if (Test-Path $stageSrc) { Remove-Item -Recurse -Force $stageSrc }
New-Item -ItemType Directory -Force "$stageSrc/res", "$stageSrc/java" | Out-Null
Copy-Item (Join-Path $ProjectDir 'app\src\main\res\*') "$stageSrc/res" -Recurse -Force
Copy-Item (Join-Path $ProjectDir 'app\src\main\AndroidManifest.xml') "$stageSrc/AndroidManifest.xml" -Force
Copy-Item (Join-Path $ProjectDir 'app\src\main\java\*') "$stageSrc/java" -Recurse -Force
[xml]$manXml = Get-Content "$stageSrc/AndroidManifest.xml" -Raw
$manXml.manifest.SetAttribute('package', 'com.jenjenrosso.fareyevur')
$manXml.Save("$stageSrc/AndroidManifest.xml")
$appRes = "$stageSrc/res"
$appMan = "$stageSrc/AndroidManifest.xml"
$flats = @()
$i = 0
foreach ($d in $aarList) {
    $res = Join-Path "$d/_x" 'res'
    if ((Test-Path $res) -and (Get-ChildItem $res -Recurse -File | Select-Object -First 1)) {
        $o = "$Stage/flats/lib$i.zip"
        & "$BT\aapt2.exe" compile --dir $res -o $o
        $flats += $o; $i++
    }
}
$appFlat = "$Stage/flats/app.zip"
& "$BT\aapt2.exe" compile --dir $appRes -o $appFlat
$flats += $appFlat
$linkArgs = @('link', '-o', "$Stage/base.apk", '-I', $androidJar,
    '--manifest', $appMan,
    '--min-sdk-version', '24', '--target-sdk-version', '34',
    '--version-code', '1', '--version-name', '1.0') + $flats
& "$BT\aapt2.exe" @linkArgs
if ($LASTEXITCODE -ne 0) { throw "aapt2 link basarisiz" }

# --- 5. kotlinc ---
$srcList = Get-ChildItem "$stageSrc/java" -Recurse -Filter '*.kt' | ForEach-Object { $_.FullName }
$cp = ($cpJars + @($androidJar)) -join ';'
$kotlincCp = (@($embed) + @($manifest | ForEach-Object { $_.file } | Where-Object { $_ -like '*.jar' })) -join ';'
"PLUGIN PATH: $plugin"
"EMBED: $embed"
if (!(Test-Path $plugin)) { throw "compose plugin yok: $plugin" }
$kotlincArgs = @('-no-stdlib', '-no-reflect', '-jvm-target', '1.8', "-Xplugin=$plugin", '-cp', $cp, '-d', "$Stage/classes") + $srcList
& "$($jdk.FullName)\bin\java.exe" -cp $kotlincCp org.jetbrains.kotlin.cli.jvm.K2JVMCompiler @kotlincArgs
if ($LASTEXITCODE -ne 0) { throw "kotlinc basarisiz" }

# --- 6. d8 ---
$d8cp = ($cpJars) -join ';'
$dexInputs = Join-Path "$Stage/dex" 'inputs.txt'
Get-ChildItem "$Stage/classes" -Recurse -Filter '*.class' | ForEach-Object { $_.FullName } | Set-Content $dexInputs -Encoding ASCII
& "$BT\d8.bat" --lib $androidJar --min-api 24 --output "$Stage/dex" --classpath $d8cp "@$dexInputs"
if ($LASTEXITCODE -ne 0) { throw "d8 basarisiz" }

# --- 7. dex'i APK'ye koy + hizala + imzala ---
Copy-Item "$Stage/base.apk" "$Stage/aligned-input.apk"
& "$($jdk.FullName)\bin\jar.exe" uf "$Stage/aligned-input.apk" -C "$Stage/dex" classes.dex
& "$BT\zipalign.exe" -f 4 "$Stage/aligned-input.apk" "$Stage/aligned.apk"
$ks = Join-Path $WorkDir 'debug.keystore'
if (!(Test-Path $ks)) {
    & "$($jdk.FullName)\bin\keytool.exe" -genkeypair -keystore $ks -alias androiddebugkey `
        -storepass android -keypass android -keyalg RSA -keysize 2048 -validity 10950 `
        -dname 'CN=Android Debug,O=Android,C=US'
}
& "$BT\apksigner.bat" sign --ks $ks --ks-pass pass:android --key-pass pass:android --out $OutApk "$Stage/aligned.apk"

# --- 8. doğrula ---
& "$BT\apksigner.bat" verify --print-certs $OutApk
& "$BT\aapt2.exe" dump badging $OutApk | Select-Object -First 6
"APK: $OutApk ($([math]::Round((Get-Item $OutApk).Length/1MB,1)) MB)"
