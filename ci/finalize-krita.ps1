# Install Krita (Windows on ARM) and produce the distributable zip via
# packaging/windows/package-complete.py, or run the ctest suite.
# The phases are separate so a slow/hanging test cannot lose an otherwise
# finished package.
# Must run in the same job that finished build-krita.ps1.
#
# usage (pwsh):
#   ./finalize-krita.ps1 -Mode package
#   ./finalize-krita.ps1 -Mode test
#
# Required environment:
#   KRITACI_KRITA_DIR   patched krita source checkout
#   KRITACI_VERSION     version string (e.g. 5.3.5.1)
#   KRITACI_RESULTS     directory for the zip + test results
#   KRITACI_ICO_ZIP     URL of an official Krita Windows x64 zip used to
#                       source krita.ico / kritafile.ico (icoutils does not
#                       build for aarch64, see README)
# Optional:
#   KRITACI_BASE        scratch root (default D:\ci)
param(
    [ValidateSet('package', 'test')]
    [string]$Mode = 'package'
)

$ErrorActionPreference = 'Continue'
$base = if ($env:KRITACI_BASE) { $env:KRITACI_BASE } else { 'D:\ci' }
$src = $env:KRITACI_KRITA_DIR
$version = $env:KRITACI_VERSION
$results = $env:KRITACI_RESULTS

$install = Join-Path $base '_install'
$bdir = Join-Path $base 'krita-build-win\_build'
$state = Join-Path $base 'state-krita-win'
$env:PYTHONPATH = Join-Path $install 'lib\site-packages'
New-Item -ItemType Directory -Force -Path $state, $results | Out-Null

if ($Mode -eq 'test') {
    # --- tests (non-fatal) -----------------------------------------------------
    Set-Location $bdir
    Write-Host '## ctest'
    & cmd /c 'ctest -j 4 --output-on-failure --timeout 300 --output-junit "%KRITACI_RESULTS%\ctest.xml"' > (Join-Path $state 'ctest.log') 2>&1
    Write-Host "## ctest exit: $LASTEXITCODE (see ctest.log)"
    Select-String -Path (Join-Path $state 'ctest.log') -Pattern 'tests passed|tests failed' | Select-Object -Last 2
    Copy-Item (Join-Path $state 'ctest.log') (Join-Path $results 'ctest.log') -Force
    Write-Host "## Test results: $((Get-ChildItem $results | ForEach-Object Name) -join ' ')"
    exit 0
}

# --- icons workaround ---------------------------------------------------------
# ext_icoutils is disabled for aarch64, so the .ico files cannot be generated
# in-tree; take them from an official Krita Windows build (cached by the
# workflow under $base\ico).
$icoDir = Join-Path $base 'ico'
if (-not (Test-Path (Join-Path $icoDir 'krita.ico'))) {
    New-Item -ItemType Directory -Force -Path $icoDir | Out-Null
    $zip = Join-Path $base 'krita-ico-source.zip'
    if (-not (Test-Path $zip)) { Invoke-WebRequest -Uri $env:KRITACI_ICO_ZIP -OutFile $zip }
    Expand-Archive -Path $zip -DestinationPath (Join-Path $base 'ico-extract') -Force
    Get-ChildItem -Recurse (Join-Path $base 'ico-extract') -Include krita.ico, kritafile.ico |
        Copy-Item -Destination $icoDir
}
Copy-Item (Join-Path $icoDir '*.ico') (Join-Path $bdir 'krita') -Force -ErrorAction SilentlyContinue

# --- install -------------------------------------------------------------------
Set-Location $bdir
& cmd /c 'ninja install' > (Join-Path $state 'install.log') 2>&1
if ($LASTEXITCODE -ne 0) {
    Get-Content (Join-Path $state 'install.log') -Tail 40
    Write-Host '## install failed'; exit 1
}

# --- packaging -------------------------------------------------------------------
Write-Host '## package-complete.py'
$pkgOut = Join-Path $base 'package'
New-Item -ItemType Directory -Force -Path $pkgOut | Out-Null
Set-Location $pkgOut
& python (Join-Path $src 'packaging\windows\package-complete.py') `
    --src-dir $src --deps-install-dir $install --krita-install-dir $install `
    --package-name "krita-woa-$version" > (Join-Path $state 'packaging.log') 2>&1
if ($LASTEXITCODE -ne 0) {
    Get-Content (Join-Path $state 'packaging.log') -Tail 40
    Write-Host '## packaging failed'; exit 1
}
Get-ChildItem $pkgOut -Filter '*.zip' | Copy-Item -Destination $results -Force
Write-Host "## Packaged: $((Get-ChildItem $results | ForEach-Object Name) -join ' ')"
