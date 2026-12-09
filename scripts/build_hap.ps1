# Build SpektraLab Harmony (Cangjie + C++20/Vulkan) HAP via DevEco Studio CLI
param(
    [string]$BuildMode = "debug",
    [string]$DevEcoHome = "D:\Program Files\Huawei\DevEco Studio",
    [string]$CangjieSdk = "$env:USERPROFILE\.cangjie-sdk\26.0\cangjie"
)

$ErrorActionPreference = "Stop"

# Ensure pinned LibRaw 0.22.2 source is extracted and SHA-256 verified before CMake runs
$librawHeader = Join-Path $PSScriptRoot "..\tools\deps\LibRaw-0.22.2\libraw\libraw.h"
if (-not (Test-Path -LiteralPath $librawHeader)) {
    & (Join-Path $PSScriptRoot "setup_libraw.ps1")
}

$env:DEVECO_SDK_HOME = Join-Path $DevEcoHome "sdk"
$env:DEVECO_CANGJIE_PATH = $CangjieSdk
$env:DEVECO_CANGJIE_HOME = $CangjieSdk
$env:CANGJIE_HOME = Join-Path $CangjieSdk "build-tools"
$env:DEVECO_CANGJIE_PLUGIN_ENABLED = "true"
$env:NODE_HOME = Join-Path $DevEcoHome "tools\node"
$env:PATH = "$env:CANGJIE_HOME\bin;$env:CANGJIE_HOME\tools\bin;$env:NODE_HOME;$env:PATH"

$hvigorw = Join-Path $DevEcoHome "tools\hvigor\bin\hvigorw.bat"
& $hvigorw --mode module -p module=entry@default -p buildMode=$BuildMode assembleHap --no-daemon
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}
