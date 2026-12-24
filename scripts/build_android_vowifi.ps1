param(
    [string]$Targets = "android/arm64",
    [int]$AndroidApi = 24
)

$ErrorActionPreference = "Stop"
$ProjectDir = Split-Path -Parent $PSScriptRoot
$MobilecoreDir = Join-Path $ProjectDir "mobilecore"
$BuildDir = Join-Path $MobilecoreDir "build"
$OutDir = Join-Path $ProjectDir "local_packages\proletarius_vowifi\android\libs"
$OutAar = Join-Path $OutDir "mobilecore.aar"

if (-not $env:JAVA_HOME -and (Test-Path "E:\dev\jdk17\bin\java.exe")) {
    $env:JAVA_HOME = "E:\dev\jdk17"
}
if (-not $env:ANDROID_HOME -and (Test-Path "E:\dev\android-sdk\platform-tools")) {
    $env:ANDROID_HOME = "E:\dev\android-sdk"
    $env:ANDROID_SDK_ROOT = "E:\dev\android-sdk"
}
if ($env:ANDROID_HOME -and -not $env:ANDROID_NDK_HOME) {
    $ndk = Get-ChildItem "$($env:ANDROID_HOME)\ndk" -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
    if ($ndk) { $env:ANDROID_NDK_HOME = $ndk.FullName }
}
if (Test-Path "E:\dev\go\bin\go.exe") {
    $env:GOROOT = "E:\dev\go"
    if (-not $env:GOPATH) { $env:GOPATH = "E:\dev\gopath" }
    $env:PATH = "E:\dev\go\bin;$($env:GOPATH)\bin;$($env:JAVA_HOME)\bin;$($env:PATH)"
}

New-Item -ItemType Directory -Force -Path $BuildDir, $OutDir | Out-Null

# Build static libopencore-amrnb.a for android-arm64 (pure C99, zero libc++ dependency) if missing
$AmrRoot = Join-Path $MobilecoreDir "third_party\opencore-amr"
$AmrPrebuilt = Join-Path $AmrRoot "prebuilt\android-arm64"
$AmrLib = Join-Path $AmrPrebuilt "lib\libopencore-amrnb.a"
$AmrInc = Join-Path $AmrPrebuilt "include\opencore-amrnb"

if (-not (Test-Path $AmrLib)) {
    Write-Host "==> Cross-compiling libopencore-amrnb.a for android-arm64..."
    if (-not $env:ANDROID_NDK_HOME) {
        throw "ANDROID_NDK_HOME is required to cross-compile opencore-amrnb"
    }
    $llvmBin = Join-Path $env:ANDROID_NDK_HOME "toolchains\llvm\prebuilt\windows-x86_64\bin"
    $clang = Join-Path $llvmBin "aarch64-linux-android$AndroidApi-clang.cmd"
    if (-not (Test-Path $clang)) {
        $clang = Join-Path $llvmBin "clang.exe"
    }
    $ar = Join-Path $llvmBin "llvm-ar.exe"

    $objDir = Join-Path $BuildDir "opencore-amrnb-obj"
    if (Test-Path $objDir) { Remove-Item -Recurse -Force $objDir }
    New-Item -ItemType Directory -Force -Path $objDir, (Split-Path $AmrLib), $AmrInc | Out-Null

    Copy-Item -Force (Join-Path $AmrRoot "amrnb\interf_enc.h") (Join-Path $AmrInc "interf_enc.h")
    Copy-Item -Force (Join-Path $AmrRoot "amrnb\interf_dec.h") (Join-Path $AmrInc "interf_dec.h")

    $amrBase = Join-Path $AmrRoot "opencore\codecs_v2\audio\gsm_amr"
    $decDir = Join-Path $amrBase "amr_nb\dec"
    $encDir = Join-Path $amrBase "amr_nb\enc"
    $commonDir = Join-Path $amrBase "amr_nb\common"
    $osclDir = Join-Path $AmrRoot "oscl"

    $excluded = @(
        "decoder_gsm_amr.cpp",
        "pvgsmamrdecoder.cpp",
        "gsmamr_encoder_wrapper.cpp"
    )
    $commonExcluded = @(
        "bits2prm.cpp",
        "copy.cpp",
        "div_32.cpp",
        "l_abs.cpp",
        "r_fft.cpp",
        "vad1.cpp",
        "vad2.cpp"
    )

    $sources = New-Object System.Collections.Generic.List[string]
    $sources.Add((Join-Path $AmrRoot "amrnb\wrapper.cpp"))
    Get-ChildItem (Join-Path $decDir "src\*.cpp") | Where-Object { $excluded -notcontains $_.Name } | ForEach-Object { $sources.Add($_.FullName) }
    Get-ChildItem (Join-Path $encDir "src\*.cpp") | Where-Object { $excluded -notcontains $_.Name } | ForEach-Object { $sources.Add($_.FullName) }
    Get-ChildItem (Join-Path $commonDir "src\*.cpp") | Where-Object { $commonExcluded -notcontains $_.Name } | ForEach-Object { $sources.Add($_.FullName) }

    $incArgs = @(
        "-I$osclDir",
        "-I$(Join-Path $decDir 'src')",
        "-I$(Join-Path $commonDir 'include')",
        "-I$(Join-Path $decDir 'include')",
        "-I$(Join-Path $amrBase 'common\dec\include')",
        "-I$(Join-Path $encDir 'src')",
        "-I$(Join-Path $AmrRoot 'amrnb')"
    )

    $objs = New-Object System.Collections.Generic.List[string]
    $idx = 0
    foreach ($src in $sources) {
        $idx++
        $obj = Join-Path $objDir ("{0:D3}_{1}.o" -f $idx, [System.IO.Path]::GetFileNameWithoutExtension($src))
        & $clang --target=aarch64-linux-android$AndroidApi -x c -std=c99 -O2 -fPIC -Wno-everything @incArgs -c $src -o $obj
        if ($LASTEXITCODE -ne 0) {
            throw "Failed compiling $src"
        }
        $objs.Add($obj)
    }
    & $ar rcs $AmrLib @objs
    if ($LASTEXITCODE -ne 0) {
        throw "llvm-ar failed creating $AmrLib"
    }
    Write-Host "==> Built $AmrLib ($($objs.Count) objects)"
}

Push-Location $MobilecoreDir
try {
    & gomobile bind -v -trimpath "-ldflags=-s -w" "-target=$Targets" "-androidapi=$AndroidApi" "-javapkg=io.github.wangskaa.esimroampilot.vowifi" -o "build/mobilecore.aar" .
    if ($LASTEXITCODE -ne 0) {
        throw "gomobile bind failed with exit code $LASTEXITCODE"
    }
} finally {
    Pop-Location
}

Copy-Item -Force (Join-Path $BuildDir "mobilecore.aar") $OutAar
Write-Host "Android VoWiFi mobilecore.aar built -> $OutAar"
