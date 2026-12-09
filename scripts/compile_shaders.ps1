# Compile upstream SpektraLab Vulkan compute shaders to SPIR-V and sync engine resources into OHOS rawfile
param(
    [string]$GlslangPath = "",
    [switch]$Force
)

$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $PSScriptRoot
$EngineDir = Join-Path $RepoRoot "third_party\SpektraLab\engine"
$ShaderSrcDir = Join-Path $EngineDir "src\shaders\vulkan"
$UpstreamResDir = Join-Path $EngineDir "resources"
$RawfileOutDir = Join-Path $RepoRoot "entry\src\main\resources\rawfile\engine_resources"
$SpirvOutDir = Join-Path $RawfileOutDir "vulkan"
$LocalGlslangDir = Join-Path $RepoRoot "tools\glslang"

if (-not (Test-Path (Join-Path $EngineDir "CMakeLists.txt"))) {
    throw "Upstream SpektraLab engine not found at $EngineDir. Run git submodule update --init first."
}

function Resolve-Glslang {
    param([string]$Explicit)
    if ($Explicit -and (Test-Path $Explicit)) { return $Explicit }
    if ($env:VULKAN_SDK) {
        foreach ($sub in @("Bin\glslangValidator.exe", "bin\glslangValidator.exe", "Bin\glslang.exe")) {
            $cand = Join-Path $env:VULKAN_SDK $sub
            if (Test-Path $cand) { return $cand }
        }
    }
    foreach ($name in @("glslangValidator", "glslang")) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    foreach ($sub in @("bin\glslangValidator.exe", "bin\glslang.exe", "glslangValidator.exe")) {
        $cand = Join-Path $LocalGlslangDir $sub
        if (Test-Path $cand) { return $cand }
    }
    return $null
}

$glslang = Resolve-Glslang -Explicit $GlslangPath
if (-not $glslang) {
    Write-Host "glslangValidator not found locally; downloading official KhronosGroup/glslang Windows Release..." -ForegroundColor Cyan
    New-Item -ItemType Directory -Force -Path $LocalGlslangDir | Out-Null
    $zipPath = Join-Path $LocalGlslangDir "glslang-windows-Release.zip"
    $urls = @(
        "https://github.com/KhronosGroup/glslang/releases/download/16.7.0/glslang-16.7.0-windows-x86_64-release.zip"
    )
    $downloaded = $false
    foreach ($u in $urls) {
        try {
            Write-Host "Trying $u ..."
            Invoke-WebRequest -Uri $u -OutFile $zipPath -UseBasicParsing -TimeoutSec 120
            $downloaded = $true
            break
        } catch {
            Write-Warning "Failed to download from $u : $($_.Exception.Message)"
        }
    }
    if (-not $downloaded) {
        throw "Could not download glslang automatically. Install Vulkan SDK or pass -GlslangPath."
    }
    tar -xf $zipPath -C $LocalGlslangDir
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to extract $zipPath with tar"
    }
    Remove-Item $zipPath -Force -ErrorAction SilentlyContinue
    $glslang = Resolve-Glslang -Explicit ""
    if (-not $glslang) {
        $found = Get-ChildItem -Path $LocalGlslangDir -Recurse -Filter "glslang*.exe" | Where-Object { $_.Name -match "^glslang(Validator)?\.exe$" } | Select-Object -First 1
        if ($found) { $glslang = $found.FullName }
    }
    if (-not $glslang) {
        throw "Extracted glslang archive but could not locate glslangValidator.exe under $LocalGlslangDir"
    }
}

Write-Host "Using shader compiler: $glslang" -ForegroundColor Green

# Parse SPEKTRALAB_VULKAN_KERNELS list from upstream engine/CMakeLists.txt
$cmakeText = Get-Content (Join-Path $EngineDir "CMakeLists.txt") -Raw
$m = [regex]::Match($cmakeText, 'set\(SPEKTRALAB_VULKAN_KERNELS([\s\S]*?)CACHE INTERNAL ""\)')
if (-not $m.Success) {
    throw "Could not find SPEKTRALAB_VULKAN_KERNELS in upstream engine/CMakeLists.txt"
}
$kernels = ($m.Groups[1].Value -split '\s+') | Where-Object { $_ -and -not $_.StartsWith('#') }
Write-Host "Found $($kernels.Count) Vulkan compute kernels." -ForegroundColor Cyan

# Sync upstream resources first
New-Item -ItemType Directory -Force -Path $RawfileOutDir | Out-Null
New-Item -ItemType Directory -Force -Path $SpirvOutDir | Out-Null

function Copy-ResourceFile {
    param([string]$Src, [string]$Dst)
    $dstDir = Split-Path -Parent $Dst
    if (-not (Test-Path $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
    $ext = [System.IO.Path]::GetExtension($Src).ToLowerInvariant()
    if ($ext -in @(".json", ".txt", ".md")) {
        # Preserve exact upstream LF line endings (required by minilab/index.json profile hashes on Windows)
        $rawBytes = [System.IO.File]::ReadAllBytes($Src)
        $ms = New-Object System.IO.MemoryStream($rawBytes.Length)
        for ($i = 0; $i -lt $rawBytes.Length; $i++) {
            if ($rawBytes[$i] -eq 13 -and ($i + 1) -lt $rawBytes.Length -and $rawBytes[$i + 1] -eq 10) {
                continue
            }
            $ms.WriteByte($rawBytes[$i])
        }
        [System.IO.File]::WriteAllBytes($Dst, $ms.ToArray())
        $ms.Dispose()
    } else {
        Copy-Item -Path $Src -Destination $Dst -Force
    }
}

# Copy upstream engine/resources tree
Get-ChildItem -Path $UpstreamResDir -Recurse -File | ForEach-Object {
    $rel = $_.FullName.Substring($UpstreamResDir.Length + 1)
    $dst = Join-Path $RawfileOutDir $rel
    Copy-ResourceFile -Src $_.FullName -Dst $dst
}

# Overlay SpektraLab product profiles (B&W, CineStill 800T, Portra NC/VC, Fujifilm/Kodak/Ilford)
# per upstream resources_product/NOTICE.md (keep engine/resources/neutral_print_filters.json intact)
$UpstreamProductDir = Join-Path $EngineDir "resources_product"
if (Test-Path $UpstreamProductDir) {
    $prodProfiles = Join-Path $UpstreamProductDir "profiles"
    $outProfiles = Join-Path $RawfileOutDir "profiles"
    if (Test-Path $prodProfiles) {
        New-Item -ItemType Directory -Force -Path $outProfiles | Out-Null
        Get-ChildItem -Path $prodProfiles -Filter "*.json" -File | ForEach-Object {
            Copy-ResourceFile -Src $_.FullName -Dst (Join-Path $outProfiles $_.Name)
        }
    }
    foreach ($extra in @("neutral_print_filters_colour.json", "paper_grades.json")) {
        $srcExtra = Join-Path $UpstreamProductDir $extra
        if (Test-Path $srcExtra) {
            Copy-ResourceFile -Src $srcExtra -Dst (Join-Path $RawfileOutDir $extra)
        }
    }
    $prodNotice = Join-Path $UpstreamProductDir "NOTICE.md"
    if (Test-Path $prodNotice) {
        Copy-ResourceFile -Src $prodNotice -Dst (Join-Path $RawfileOutDir "licenses\RESOURCES_PRODUCT_NOTICE.md")
    }
}

# Copy upstream license files into rawfile/engine_resources/licenses
$licenseDir = Join-Path $RepoRoot "third_party\SpektraLab\license"
$rawLicenseDir = Join-Path $RawfileOutDir "licenses"
New-Item -ItemType Directory -Force -Path $rawLicenseDir | Out-Null
if (Test-Path $licenseDir) {
    Get-ChildItem -Path $licenseDir -File | ForEach-Object {
        Copy-Item -Path $_.FullName -Destination (Join-Path $rawLicenseDir $_.Name) -Force
    }
}

# Copy LibRaw LGPL-2.1 license & copyright notices if LibRaw 0.22.2 is extracted
$librawDir = Join-Path $RepoRoot "tools\deps\LibRaw-0.22.2"
if (Test-Path (Join-Path $librawDir "LICENSE.LGPL")) {
    Copy-Item -Path (Join-Path $librawDir "LICENSE.LGPL") -Destination (Join-Path $rawLicenseDir "LIBRAW_LICENSE.LGPL") -Force
}
if (Test-Path (Join-Path $librawDir "COPYRIGHT")) {
    Copy-Item -Path (Join-Path $librawDir "COPYRIGHT") -Destination (Join-Path $rawLicenseDir "LIBRAW_COPYRIGHT") -Force
}

# Stage shaders into tools/shader_compat with glslang 16+ compat macro for spk_global_index
$CompatDir = Join-Path $RepoRoot "tools\shader_compat"
New-Item -ItemType Directory -Force -Path $CompatDir | Out-Null
Get-ChildItem -Path $ShaderSrcDir -File | ForEach-Object {
    Copy-Item -Path $_.FullName -Destination (Join-Path $CompatDir $_.Name) -Force
}
foreach ($hdr in @("spk_lens.glsl", "spk_overscan.glsl")) {
    $compatHdr = Join-Path $CompatDir $hdr
    if (Test-Path $compatHdr) {
        $txt = [System.IO.File]::ReadAllText($compatHdr)
        $patched = [regex]::Replace(
            $txt,
            'uint\s+spk_global_index\(\)\s*\{\s*return\s+gl_GlobalInvocationID\.y\s*\*\s*\(gl_NumWorkGroups\.x\s*\*\s*gl_WorkGroupSize\.x\)\s*\+\s*gl_GlobalInvocationID\.x;\s*\}',
            '#define spk_global_index() (gl_GlobalInvocationID.y * (gl_NumWorkGroups.x * gl_WorkGroupSize.x) + gl_GlobalInvocationID.x)'
        )
        [System.IO.File]::WriteAllText($compatHdr, $patched, (New-Object System.Text.UTF8Encoding($false)))
    }
}

# Compile each .comp shader to .spv
$includes = Get-ChildItem -Path $ShaderSrcDir -Filter "*.glsl" -ErrorAction SilentlyContinue
$newestInclude = if ($includes) { ($includes | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).LastWriteTimeUtc } else { [DateTime]::MinValue }

$compiled = 0
$skipped = 0
foreach ($k in $kernels) {
    $origSrc = Join-Path $ShaderSrcDir "$k.comp"
    $src = Join-Path $CompatDir "$k.comp"
    $dst = Join-Path $SpirvOutDir "$k.spv"
    if (-not (Test-Path $origSrc)) {
        throw "Missing shader source: $origSrc"
    }
    $needBuild = $Force -or -not (Test-Path $dst)
    if (-not $needBuild) {
        $dstTime = (Get-Item $dst).LastWriteTimeUtc
        $srcTime = (Get-Item $origSrc).LastWriteTimeUtc
        if ($srcTime -gt $dstTime -or $newestInclude -gt $dstTime) {
            $needBuild = $true
        }
    }
    if ($needBuild) {
        & $glslang -V --target-env vulkan1.0 "-I$CompatDir" -o $dst $src
        if ($LASTEXITCODE -ne 0) {
            throw "Failed compiling shader $k ($src)"
        }
        $compiled++
    } else {
        $skipped++
    }
}

Write-Host "Shaders ready: $compiled compiled, $skipped up-to-date." -ForegroundColor Green

# Generate deterministic manifest (both manifest.txt for zero-overhead Cangjie parsing and manifest.json)
$allFiles = Get-ChildItem -Path $RawfileOutDir -Recurse -File |
    Where-Object { $_.Name -notin @("manifest.txt", "manifest.json") } |
    Sort-Object FullName

$sha = [System.Security.Cryptography.SHA256]::Create()
$relPaths = New-Object System.Collections.Generic.List[string]
$sb = New-Object System.Text.StringBuilder
foreach ($f in $allFiles) {
    $rel = $f.FullName.Substring($RawfileOutDir.Length + 1).Replace('\', '/')
    $relPaths.Add($rel)
    $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
    $h = ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '')
    [void]$sb.AppendLine("$rel`:$h")
}
$manifestBytes = [System.Text.Encoding]::UTF8.GetBytes($sb.ToString())
$versionHash = ([BitConverter]::ToString($sha.ComputeHash($manifestBytes)) -replace '-', '').Substring(0, 16).ToLowerInvariant()

$txtLines = @($versionHash) + $relPaths.ToArray()
[System.IO.File]::WriteAllLines((Join-Path $RawfileOutDir "manifest.txt"), $txtLines, (New-Object System.Text.UTF8Encoding($false)))

$jsonObj = [ordered]@{
    version = $versionHash
    kernelCount = $kernels.Count
    fileCount = $relPaths.Count
    files = $relPaths.ToArray()
}
$jsonText = $jsonObj | ConvertTo-Json -Depth 4
[System.IO.File]::WriteAllText((Join-Path $RawfileOutDir "manifest.json"), $jsonText, (New-Object System.Text.UTF8Encoding($false)))

Write-Host "Synced $($relPaths.Count) files to $RawfileOutDir (version=$versionHash)." -ForegroundColor Green
