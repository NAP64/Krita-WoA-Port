@echo off
rem Activate the WoA deps/Krita build environment in cmd.
rem setup-env.py writes base-env.bat into the directory it is run from
rem (D:\ci), not into PythonEnv\Scripts.  Rebuild PATH after activation from
rem an explicit allow-list instead of inheriting the runner's PATH: the
rem Windows runner also carries MSVC, system LLVM, Git's clang and a MinGW
rem GCC, which can make CMake identify the wrong target architecture.

set "CI_ROOT=D:\ci"

set "NINJA_DIR="
for /f "delims=" %%I in ('where ninja 2^>nul') do if not defined NINJA_DIR set "NINJA_DIR=%%~dpI"
set "CMAKE_DIR="
for /f "delims=" %%I in ('where cmake 2^>nul') do if not defined CMAKE_DIR set "CMAKE_DIR=%%~dpI"
set "PWSH_DIR="
for /f "delims=" %%I in ('where pwsh 2^>nul') do if not defined PWSH_DIR set "PWSH_DIR=%%~dpI"
rem Use Git's cmd shim, not Git\bin or Git\usr\bin.  Those directories put
rem MSYS sh.exe on PATH; mingw32-make then uses it and rewrites D:/... to
rem /d/..., which breaks Qt syncqt's forwarding-header paths.
set "GIT_CMD_DIR=C:\Program Files\Git\cmd"
if not exist "%GIT_CMD_DIR%\git.exe" (
  set "GIT_CMD_DIR="
  for /f "delims=" %%I in ('where git 2^>nul') do if not defined GIT_CMD_DIR set "GIT_CMD_DIR=%%~dpI"
)
set "GH_DIR="
for /f "delims=" %%I in ('where gh 2^>nul') do if not defined GH_DIR set "GH_DIR=%%~dpI"

if not exist "%CI_ROOT%\base-env.bat" (
  echo ::error::%CI_ROOT%\base-env.bat is missing; the dependency checkpoint is incomplete 1>&2
  exit /b 1
)

call "%CI_ROOT%\base-env.bat"
if errorlevel 1 exit /b 1

set "WOA_PATH=%CI_ROOT%\PythonEnv\Scripts;%CI_ROOT%\tools\llvm-mingw\bin;%CI_ROOT%\tools\llvm-mingw\aarch64-w64-mingw32\bin"
if defined NINJA_DIR set "WOA_PATH=%WOA_PATH%;%NINJA_DIR%"
set "WOA_PATH=%WOA_PATH%;%SystemRoot%\system32;%SystemRoot%;%SystemRoot%\System32\Wbem;%SystemRoot%\System32\WindowsPowerShell\v1.0\;%SystemRoot%\System32\OpenSSH\"
if defined CMAKE_DIR set "WOA_PATH=%WOA_PATH%;%CMAKE_DIR%"
if defined PWSH_DIR set "WOA_PATH=%WOA_PATH%;%PWSH_DIR%"
if defined GIT_CMD_DIR set "WOA_PATH=%WOA_PATH%;%GIT_CMD_DIR%"
if defined GH_DIR set "WOA_PATH=%WOA_PATH%;%GH_DIR%"
set "WOA_PATH=%WOA_PATH%;%CI_ROOT%\tools\ccache"
rem Keep the complete Strawberry Perl installation last, matching the
rem manual build.  Its GCC directory is only reachable after the selected
rem llvm-mingw, CMake and Ninja paths.
if exist "C:\Strawberry\perl\bin" set "WOA_PATH=%WOA_PATH%;C:\Strawberry\perl\bin"
if exist "C:\Strawberry\perl\site\bin" set "WOA_PATH=%WOA_PATH%;C:\Strawberry\perl\site\bin"
if exist "C:\Strawberry\c\bin" set "WOA_PATH=%WOA_PATH%;C:\Strawberry\c\bin"

set "PATH=%WOA_PATH%"
set "LLVM_INSTALL_DIR=%CI_ROOT%\tools\llvm-mingw"

git --version >nul 2>&1
if errorlevel 1 (
  echo ::error::git is not usable with the cleaned PATH 1>&2
  exit /b 1
)
where pwsh >nul 2>&1
if errorlevel 1 (
  echo ::error::pwsh is not available on the cleaned PATH 1>&2
  exit /b 1
)
exit /b 0
