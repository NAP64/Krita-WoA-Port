# Resumable build of the krita-deps-management stack for Windows on ARM.
#
# Same checkpointing design as build-deps-resumable.sh (see
# run-ci-build-wrapper.py): GitHub-hosted jobs are capped at 6 hours, so the
# build runs until the time budget expires, the driver exits 75, and the next
# job in the chain resumes from the restored cache.
#
# usage (pwsh):
#   ./build-deps-resumable.ps1 -Budget 16200
#
# Required environment:
#   KRITACI_DEPS_DIR      patched krita-deps-management checkout
#   KRITACI_CI_UTIL_DIR   patched krita-ci-utilities checkout
#   KRITACI_VENV          path of the setup-env.py PythonEnv (base-env applied)
# Optional:
#   KRITACI_BASE          scratch root, identical on every run (default D:\ci)
param(
    [int]$Budget = 16200
)

$ErrorActionPreference = 'Continue'
$base = if ($env:KRITACI_BASE) { $env:KRITACI_BASE } else { 'D:\ci' }
$deps = $env:KRITACI_DEPS_DIR
$ciutil = $env:KRITACI_CI_UTIL_DIR
$scripts = $PSScriptRoot

$install = Join-Path $base '_install'
$work = Join-Path $base 'work-win'
$state = Join-Path $base 'state-win'
$downloads = Join-Path $base 'downloads-win'
$cache = Join-Path $base 'cache-win'
$ccache = Join-Path $base 'ccache-win'
# NOTE: must differ from $ciutil (recreated from scratch on every run).
$util = Join-Path $base 'ci-utilities-wrapped'
$log = Join-Path $state 'build.log'

foreach ($d in @($install, $work, (Join-Path $state 'done'), $downloads, $cache, $ccache)) {
    New-Item -ItemType Directory -Force -Path $d | Out-Null
}

if (Test-Path (Join-Path $state 'COMPLETE')) {
    Write-Host '## Dependency stack for Windows is already complete'
    exit 0
}

# --- wrapper around run-ci-build.py -----------------------------------------
if (Test-Path $util) { Remove-Item -Recurse -Force $util }
Copy-Item -Recurse $ciutil $util
Move-Item (Join-Path $util 'run-ci-build.py') (Join-Path $util 'run-ci-build-real.py')
Copy-Item (Join-Path $scripts 'run-ci-build-wrapper.py') (Join-Path $util 'run-ci-build.py')

# --- environment --------------------------------------------------------------
# The Visual Studio / llvm-mingw / PythonEnv setup is done by the workflow
# before calling this script (vsdevcmd + base-env.bat), matching the manual
# procedure from the README.
$env:KDECI_BUILD = 'TRUE'
$env:KDECI_BUILD_TYPE = 'Release'
$env:KDECI_INSTALL_TARGET = 'ext_install'
$env:KDECI_SHARED_INSTALL_PATH = $install
$env:KDECI_WORKDIR_PATH = $work
# run-ci-build.py reads KDECI_CC_CACHE (not KDECI_CCACHE_DIR); keep the
# ccache dir explicit so it is part of the Actions cache checkpoint.
$env:KDECI_CC_CACHE = $ccache
$env:KDECI_CACHE_PATH = $cache
$env:KDECI_REPO_METADATA_PATH = (Join-Path $deps 'repo-metadata')
$env:KDECI_REMOVE_INSTALL_FOLDERS_AFTER_BUILD = 'False'
$env:EXTERNALS_DOWNLOAD_DIR = $downloads
$env:KRITACI_STATE_DIR = $state
# Stop cleanly between projects half an hour before the hard kill.
# (Get-Date -UFormat %s is culture-sensitive; DateTimeOffset is exact.)
$env:KRITACI_DEADLINE_EPOCH = [string]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() + $Budget - 1800)
$env:PYTHONDONTWRITEBYTECODE = '1'

# The native aarch64 llvm-mingw package provides an ARM64 cc/c++; make the
# target processor explicit for CMake's Python architecture check and Meson.
# Use PythonEnv for all pip/build work; base Python only supplies headers/libs.
$pythonBase = 'D:/ci/python-3.13.17-arm64'
$pythonEnv = 'D:/ci/PythonEnv/Scripts/python.exe'
$cmakeArgs = @(
    '-DCMAKE_SYSTEM_PROCESSOR=ARM64',
    "-DPython_EXECUTABLE=$pythonEnv",
    "-DPython_ROOT_DIR=$pythonBase"
)

# base/patch is GNU patch 2.5.9, which asserts on the lcms2 patch.  Prefer the
# newer GNU patch copied from Git for Windows by the toolchain step.
$gitPatch = Join-Path $base 'tools\patch\patch.exe'
if (Test-Path $gitPatch) {
    $cmakeArgs += '-DPatch_EXECUTABLE=' + ($gitPatch -replace '\\', '/')
    Write-Host "## Using GNU patch: $gitPatch"
}

if ($env:KDECI_EXTRA_CMAKE_ARGS) {
    $cmakeArgs += $env:KDECI_EXTRA_CMAKE_ARGS.Split(' ')
}
$env:KDECI_EXTRA_CMAKE_ARGS = $cmakeArgs -join ' '

# The Windows pipeline seeds deps-build-tools.yml as well as krita-deps.yml.
# Keep the same seed so base/patch, base/strawberryperl and base/nasm are
# built; the CMake patch steps themselves are pinned to the newer Git patch
# above, because the base/patch 2.5.9 binary asserts on lcms2.
$allSeed = Join-Path $deps 'all-deps-to-build.yml'
Write-Host '## Combining deps-build-tools.yml and krita-deps.yml'
& python (Join-Path $deps 'tools\concatenate-files.py') `
    -i (Join-Path $deps 'latest\deps-build-tools.yml') `
    -i (Join-Path $deps 'latest\krita-deps.yml') `
    -o $allSeed
if ($LASTEXITCODE -ne 0) {
    Write-Host '::error::failed to combine the dependency seed files'
    exit 1
}

# --- run ----------------------------------------------------------------------
Write-Host "## Building Windows dependency stack (budget ${Budget}s), log: $log"
$seed = Start-Process -FilePath 'python' `
    -ArgumentList @('-u', (Join-Path $util 'seed-package-registry.py'),
        '--seed-file', $allSeed,
        '--platform', 'Windows/Qt5/Shared',
        '--skip-dependencies-fetch') `
    -WorkingDirectory $deps `
    -RedirectStandardOutput $log -RedirectStandardError "$log.err" `
    -NoNewWindow -PassThru
if (-not $seed) {
    Write-Host '::error::failed to start the dependency seed'
    exit 1
}

$timedOut = $false
$exited = $seed.WaitForExit($Budget * 1000)
if (-not $exited) {
    $timedOut = $true
    # Kill the whole tree (seed -> wrapper -> cmake/ninja/msbuild).
    & taskkill /T /F /PID $seed.Id 2>$null | Out-Null
    $seed.WaitForExit()
}
$rc = $seed.ExitCode

if (Test-Path $log) {
    Write-Host "## Last stdout from $log"
    Get-Content $log -Tail 120
}
if (Test-Path "$log.err") {
    Write-Host "## Last stderr from $log.err"
    Get-Content "$log.err" -Tail 120
}

if ($timedOut) {
    # taskkill gives an arbitrary Windows exit code; never treat the budget
    # stop as a build failure or the resumable chain stops here.
    Write-Host '## Budget exhausted, progress checkpointed; rerun to continue'
    exit 75
}
if ($rc -eq 0) {
    New-Item -ItemType File -Force -Path (Join-Path $state 'COMPLETE') | Out-Null
    Write-Host '## Dependency stack complete for Windows'
    exit 0
}
if ($rc -eq 75 -or (Select-String -Quiet -Path $log -Pattern 'CI-WRAP: time budget exhausted')) {
    Write-Host '## Budget exhausted, progress checkpointed; rerun to continue'
    exit 75
}
Write-Host "## Dependency build failed (rc=$rc), see $log"
exit 1
