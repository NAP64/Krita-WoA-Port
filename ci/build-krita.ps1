# Configure and build Krita for Windows on ARM against the shared dependency
# install, within a wall-clock budget.  Resumable across jobs via ccache
# (same design as build-krita.sh).
#
# usage (pwsh):
#   ./build-krita.ps1 -Budget 14400
#
# Required environment:
#   KRITACI_KRITA_DIR   patched krita source checkout
#   KRITACI_VERSION     version string (e.g. 5.3.5.1)
#   (the workflow must have activated the PythonEnv / vsdevcmd / llvm-mingw
#    PATH additions before calling this, as in the manual README procedure)
# Optional:
#   KRITACI_BASE        scratch root, identical on every run (default D:\ci)
#
# Exit codes: 0 = build finished, 75 = budget exhausted (rerun to continue).
param(
    [int]$Budget = 14400
)

$ErrorActionPreference = 'Continue'
$base = if ($env:KRITACI_BASE) { $env:KRITACI_BASE } else { 'D:\ci' }
$src = $env:KRITACI_KRITA_DIR
$version = $env:KRITACI_VERSION

$install = Join-Path $base '_install'
$build = Join-Path $base 'krita-build-win'
$state = Join-Path $base 'state-krita-win'
$ccache = Join-Path $base 'ccache-krita-win'
foreach ($d in @($state, $ccache)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }

if ((Test-Path (Join-Path $state 'BUILT')) -and (Test-Path (Join-Path $build '_build\bin\krita.exe'))) {
    Write-Host "## Krita $version (Windows) is already built"
    exit 0
}

$env:CCACHE_DIR = $ccache
$env:CCACHE_MAXSIZE = '3G'
$env:CCACHE_BASEDIR = $base
$ccacheCmd = Get-Command ccache -ErrorAction SilentlyContinue
if (-not $ccacheCmd) {
    Write-Host '::warning::ccache was not found on PATH; this build will not be resumable across jobs'
}

$bdir = Join-Path $build '_build'
New-Item -ItemType Directory -Force -Path $bdir | Out-Null
Set-Location $bdir

# Krita consumes Python packages from the dependency install, not from the
# base interpreter or an implicit user site.
$env:PYTHONPATH = Join-Path $install 'lib\site-packages'

# base-env.bat points EXTERNALS_DOWNLOAD_DIR at <base>\cache\downloads, which
# the dependency build never creates (it downloads into downloads-win).  Krita
# only runs file(TO_CMAKE_PATH) when that directory exists; otherwise the raw
# backslashes reach the generated libraqm FetchContent subbuild and CMake fails
# with "Invalid character escape '\c'".  Use the real download cache and the
# CMake path form.
$downloads = Join-Path $base 'downloads-win'
New-Item -ItemType Directory -Force -Path $downloads | Out-Null
$env:EXTERNALS_DOWNLOAD_DIR = $downloads -replace '\\', '/'

if (-not (Test-Path (Join-Path $bdir 'CMakeCache.txt'))) {
    # The compiler comes from the activated environment (llvm-mingw clang,
    # matching the dependency stack); ccache is used when on PATH.
    $launcher = if ($ccacheCmd) {
        @('-DCMAKE_C_COMPILER_LAUNCHER=ccache', '-DCMAKE_CXX_COMPILER_LAUNCHER=ccache')
    } else { @() }
    $pythonBase = 'D:/ci/python-3.13.17-arm64'
    $pythonEnv = 'D:/ci/PythonEnv/Scripts/python.exe'
    $env:CMAKE_PREFIX_PATH = $install
    & cmake -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo -DBUILD_TESTING=ON `
        -DCMAKE_SYSTEM_PROCESSOR=ARM64 `
        -DPython_EXECUTABLE="$pythonEnv" -DPython_ROOT_DIR="$pythonBase" `
        -DCMAKE_INSTALL_PREFIX="$install" -DCMAKE_PREFIX_PATH="$install" `
        -DKRITA_ENABLE_PCH=OFF -DFOUNDATION_BUILD=ON `
        -DHIDE_SAFE_ASSERTS=OFF @launcher $src > (Join-Path $state 'configure.log') 2>&1
    if ($LASTEXITCODE -ne 0) {
        Get-Content (Join-Path $state 'configure.log') -Tail 60
        Write-Host '## configure failed'
        exit 1
    }
}

Write-Host "## Building Krita $version (Windows), budget ${Budget}s"
$make = Start-Process -FilePath 'cmd' -ArgumentList '/c', 'ninja' `
    -WorkingDirectory $bdir -RedirectStandardOutput build.cont.log `
    -RedirectStandardError build.cont.err -NoNewWindow -PassThru
if (-not $make) {
    Write-Host '## failed to start ninja'
    exit 1
}
$timedOut = $false
$exited = $make.WaitForExit($Budget * 1000)
if (-not $exited) {
    $timedOut = $true
    & taskkill /T /F /PID $make.Id 2>$null | Out-Null
    $make.WaitForExit()
}
Get-Content build.cont.log -Tail 5 -ErrorAction SilentlyContinue
if ($timedOut) {
    # Distinguish "killed by budget" from a real failure; do not infer this
    # from log text, a killed ninja may leave any tail.
    Write-Host '## Build budget exhausted, ccache checkpointed; rerun to continue'
    exit 75
}
if ($make.ExitCode -eq 0 -and (Test-Path (Join-Path $bdir 'bin\krita.exe'))) {
    New-Item -ItemType File -Force -Path (Join-Path $state 'BUILT') | Out-Null
    Write-Host '## Krita build finished'
    exit 0
}
Write-Host "## Build failed (rc=$($make.ExitCode), krita.exe exists: $(Test-Path (Join-Path $bdir 'bin\krita.exe')))"
exit 1
