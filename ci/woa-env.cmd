@echo off
rem Activate the WoA deps/Krita build environment in cmd.
rem setup-env.py writes base-env.bat into the directory it is run from
rem (D:\ci), not into PythonEnv\Scripts.  Rebuild PATH after activation so
rem the manual build order is kept: PythonEnv, llvm, ninja, Windows, CMake,
rem ..., Strawberry Perl.  base-env.bat may replace PATH on its own.

set "CI_ROOT=D:\ci"
set "SYS_PATH=%PATH%"

set "NINJA_DIR="
for /f "delims=" %%I in ('where ninja 2^>nul') do if not defined NINJA_DIR set "NINJA_DIR=%%~dpI"
set "CMAKE_DIR="
for /f "delims=" %%I in ('where cmake 2^>nul') do if not defined CMAKE_DIR set "CMAKE_DIR=%%~dpI"
set "PERL_DIR="
for /f "delims=" %%I in ('where perl 2^>nul') do if not defined PERL_DIR set "PERL_DIR=%%~dpI"

if not exist "%CI_ROOT%\base-env.bat" (
  echo ::error::%CI_ROOT%\base-env.bat is missing; the dependency checkpoint is incomplete 1>&2
  exit /b 1
)

call "%CI_ROOT%\base-env.bat"
if errorlevel 1 exit /b 1

set "WOA_PATH=%CI_ROOT%\PythonEnv\Scripts;%CI_ROOT%\tools\llvm-mingw\bin;%CI_ROOT%\tools\llvm-mingw\aarch64-w64-mingw32\bin"
if defined NINJA_DIR set "WOA_PATH=%WOA_PATH%;%NINJA_DIR%"
set "WOA_PATH=%WOA_PATH%;%SystemRoot%\system32;%SystemRoot%;%SystemRoot%\System32\Wbem"
if defined CMAKE_DIR set "WOA_PATH=%WOA_PATH%;%CMAKE_DIR%"
set "WOA_PATH=%WOA_PATH%;%CI_ROOT%\tools\ccache"
if defined PERL_DIR set "WOA_PATH=%WOA_PATH%;%PERL_DIR%"
set "PATH=%WOA_PATH%;%SYS_PATH%"
set "LLVM_INSTALL_DIR=%CI_ROOT%\tools\llvm-mingw"
exit /b 0
