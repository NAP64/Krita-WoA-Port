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
#   KRITACI_ICO_SETUP   URL of an official Krita Windows x64 setup.exe used to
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
# in-tree.  The official setup.exe ships the installed shell-extension icons
# under shellex\; the portable zip does not contain them.  Cache the extracted
# icons under $base\ico, so only the first job of a run downloads the setup.
$icoDir = Join-Path $base 'ico'
$icoFiles = @('krita.ico', 'kritafile.ico')
$missingIcons = $icoFiles | Where-Object { -not (Test-Path (Join-Path $icoDir $_)) }
if ($missingIcons) {
    New-Item -ItemType Directory -Force -Path $icoDir | Out-Null
    $setup = Join-Path $base 'krita-ico-setup.exe'
    if (-not (Test-Path $setup)) {
        Write-Host "## Fetching Krita icons from $env:KRITACI_ICO_SETUP"
        # Download to a .part file so an interrupted transfer cannot poison
        # the cached setup.exe for later jobs.
        $part = "$setup.part"
        $downloaded = $false
        for ($attempt = 1; $attempt -le 3 -and -not $downloaded; $attempt++) {
            Remove-Item -Force $part -ErrorAction SilentlyContinue
            try {
                Invoke-WebRequest -Uri $env:KRITACI_ICO_SETUP -OutFile $part -ErrorAction Stop
                $downloaded = $true
            } catch {
                Write-Host "## icon download attempt $attempt failed: $($_.Exception.Message)"
                Start-Sleep -Seconds 5
            }
        }
        if (-not $downloaded) {
            Remove-Item -Force $part -ErrorAction SilentlyContinue
            Write-Host '::error::failed to download the Krita installer'
            exit 1
        }
        Move-Item -Force $part $setup
    }
    $sevenZip = Join-Path $env:ProgramFiles '7-Zip\7z.exe'
    if (-not (Test-Path $sevenZip)) {
        $sevenZip = (Get-Command '7z.exe' -ErrorAction SilentlyContinue).Source
    }
    if (-not $sevenZip) {
        Write-Host '::error::7-Zip is required to extract the icons from the Krita installer'
        exit 1
    }
    $extract = Join-Path $base 'ico-extract'
    Remove-Item -Recurse -Force $extract -ErrorAction SilentlyContinue
    & $sevenZip x -y "-o$extract" $setup 'shellex/krita.ico' 'shellex/kritafile.ico' | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host '::error::failed to extract the Krita icons from the installer'
        exit 1
    }
    foreach ($f in $icoFiles) {
        Copy-Item (Join-Path $extract "shellex\$f") (Join-Path $icoDir $f) -Force
    }
    Remove-Item -Recurse -Force $extract -ErrorAction SilentlyContinue
}
# ninja install expects them in the build's krita/ directory.
$iconTarget = Join-Path $bdir 'krita'
New-Item -ItemType Directory -Force -Path $iconTarget | Out-Null
foreach ($f in $icoFiles) {
    Copy-Item (Join-Path $icoDir $f) (Join-Path $iconTarget $f) -Force
    if (-not (Test-Path (Join-Path $iconTarget $f))) {
        Write-Host "::error::$f could not be placed in $iconTarget"
        exit 1
    }
}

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
    --no-interactive `
    --src-dir $src --deps-install-dir $install --krita-install-dir $install `
    --package-name "krita-woa-$version" > (Join-Path $state 'packaging.log') 2>&1
if ($LASTEXITCODE -ne 0) {
    Get-Content (Join-Path $state 'packaging.log') -Tail 40
    Write-Host '## packaging failed'; exit 1
}
Get-ChildItem $pkgOut -Filter '*.zip' | Copy-Item -Destination $results -Force
Write-Host "## Packaged: $((Get-ChildItem $results | ForEach-Object Name) -join ' ')"
