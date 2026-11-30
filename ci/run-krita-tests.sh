#!/bin/bash
# Run the Krita test suite in a virtual X11 + D-Bus session.
# usage: run-krita-tests.sh <build-dir> <install-prefix> <result-junit> [jobs] [timeout]
set -u
build="$1"
prefix="$2"
result="$3"
jobs="${4:-6}"
timeout="${5:-240}"

export LD_LIBRARY_PATH="$prefix/lib:$prefix/lib/aarch64-linux-gnu:${LD_LIBRARY_PATH:-}"
export PATH="$prefix/bin:$PATH"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig:$prefix/share/pkgconfig:${PKG_CONFIG_PATH:-}"
export CMAKE_PREFIX_PATH="$prefix"
export QT_PLUGIN_PATH="$prefix/plugins"
export QT_QPA_PLATFORM=xcb
export QT_LOGGING_TO_CONSOLE=1
export QT_FORCE_STDERR_LOGGING=1
export LIBGL_ALWAYS_SOFTWARE=true
export XDG_RUNTIME_DIR=/tmp/runtime-krita-tests
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

cd "$build" || exit 1
xvfb-run -a -s "-screen 0 1600x1200x24" bash -c '
    openbox >/dev/null 2>&1 &
    exec dbus-run-session -- ctest -j '"$jobs"' --output-on-failure --timeout '"$timeout"' --output-junit '"$result"'
'
