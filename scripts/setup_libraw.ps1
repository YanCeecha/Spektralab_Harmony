# Download, SHA-256 verify, and extract pinned official LibRaw 0.22.2 source
# into gitignored tools/deps/LibRaw-0.22.2 for OHOS arm64-v8a cross-compilation.
param(
    [string]$DependencyDirectory = (Join-Path $PSScriptRoot '..\tools\deps')
)

$ErrorActionPreference = 'Stop'
$DependencyDirectory = [IO.Path]::GetFullPath($DependencyDirectory)
New-Item -ItemType Directory -Path $DependencyDirectory -Force | Out-Null

$archive = Join-Path $DependencyDirectory 'LibRaw-0.22.2.zip'
$source = Join-Path $DependencyDirectory 'LibRaw-0.22.2'
$url = 'https://codeload.github.com/LibRaw/LibRaw/zip/refs/tags/0.22.2'
$expectedSha256 = '02275a04cf0d1477ab9fd7ee231ddea59e7b14497458da6e3ba957517d6655c7'

function Get-Sha256Hex([string]$filePath) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $fs = [IO.File]::OpenRead($filePath)
    try {
        $hash = $sha.ComputeHash($fs)
        return ([BitConverter]::ToString($hash)).Replace('-', '').ToLowerInvariant()
    } finally {
        $fs.Dispose()
        $sha.Dispose()
    }
}

if (Test-Path -LiteralPath (Join-Path $source 'libraw\libraw.h')) {
    if (Test-Path -LiteralPath $archive) {
        $actual = Get-Sha256Hex $archive
        if ($actual -ne $expectedSha256) {
            throw "LibRaw archive SHA-256 mismatch: $actual != $expectedSha256"
        }
    }
    Write-Output "LibRaw 0.22.2 already ready at $source"
    exit 0
}

if (-not (Test-Path -LiteralPath $archive)) {
    Write-Output "Downloading LibRaw 0.22.2 from $url ..."
    Invoke-WebRequest -Uri $url -OutFile $archive
}

$actualSha = Get-Sha256Hex $archive
if ($actualSha -ne $expectedSha256) {
    throw "LibRaw archive SHA-256 mismatch: $actualSha != $expectedSha256"
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
Write-Output "Verified SHA-256 ($actualSha). Extracting to $DependencyDirectory ..."
[IO.Compression.ZipFile]::ExtractToDirectory($archive, $DependencyDirectory)

if (-not (Test-Path -LiteralPath (Join-Path $source 'libraw\libraw.h'))) {
    throw "Extraction succeeded but libraw/libraw.h not found under $source"
}

Write-Output "LibRaw 0.22.2 ready at $source"
