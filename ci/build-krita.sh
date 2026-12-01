#!/bin/bash
# Configure and build Krita against the shared dependency install, within a
# wall-clock budget.  Designed to be re-run by the next job in the chain:
# the build tree is recreated from scratch but ccache (kept in the Actions
# cache) makes already-compiled translation units nearly free.
#
# usage: build-krita.sh <qt6|qt5> <budget-seconds>
#
# Required environment:
#   KRITACI_KRITA_DIR   patched krita source checkout
#   KRITACI_VERSION     version string of this flavour (e.g. 6.0.5.1)
# Optional:
#   KRITACI_BASE        scratch root, identical on every run (default /ci)
#
# Exit codes: 0 = build finished, 75 = budget exhausted (rerun to continue).
set -u
flavor="$1"
budget="${2:-16800}"

base="${KRITACI_BASE:-/ci}"
src="$KRITACI_KRITA_DIR"
version="$KRITACI_VERSION"

install="$base/install-$flavor"
build="$base/krita-build-$flavor"
state="$base/state-krita-$flavor"
ccache="$base/ccache-krita-$flavor"

if [ -f "$state/BUILT" ] && [ -x "$build/_build/bin/krita" ]; then
    echo "## Krita $version ($flavor) is already built"
    exit 0
fi
mkdir -p "$state" "$ccache"

export CC=clang-22
export CXX=clang++-22
export CCACHE_DIR="$ccache"
# Two flavors share the repository's 10 GB cache quota; 3G each leaves
# room for the dependency caches and test/package results.
export CCACHE_MAXSIZE=3G
export CCACHE_BASEDIR="$base"
export LD_LIBRARY_PATH="$install/lib:$install/lib/aarch64-linux-gnu"
export PATH="$install/bin:$PATH"
export CMAKE_PREFIX_PATH="$install"
export PKG_CONFIG_PATH="$install/lib/pkgconfig:$install/share/pkgconfig:/usr/lib/pkgconfig:/usr/share/pkgconfig"

if [ "$flavor" = qt6 ]; then
    qt_args=(-DBUILD_WITH_QT6=ON -DALLOW_UNSTABLE=QT6)
else
    qt_args=(-DBUILD_WITH_QT6=OFF)
fi

mkdir -p "$build/_build"
cd "$build/_build" || exit 1
if [ ! -f CMakeCache.txt ]; then
    cmake -DCMAKE_BUILD_TYPE=RelWithDebInfo \
          "${qt_args[@]}" \
          -DBUILD_TESTING=ON \
          -DCMAKE_INSTALL_PREFIX="$install" \
          -DCMAKE_EXPORT_COMPILE_COMMANDS=ON \
          -DCMAKE_C_COMPILER_LAUNCHER=ccache \
          -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
          -DKRITA_ENABLE_PCH=OFF \
          -DFOUNDATION_BUILD=ON \
          -DHIDE_SAFE_ASSERTS=OFF \
          "$src" > "$state/configure.log" 2>&1 || { echo '## configure failed'; tail -n 60 "$state/configure.log"; exit 1; }
fi

echo "## Building Krita $version ($flavor), budget ${budget}s"
timeout -s TERM -k 120 "$budget" make -j4 2>&1 | tail -n 5
rc=${PIPESTATUS[0]}
if [ "$rc" -eq 0 ]; then
    touch "$state/BUILT"
    echo "## Krita build finished"
    exit 0
fi
if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ] || [ "$rc" -eq 143 ]; then
    echo "## Build budget exhausted, ccache checkpointed; rerun to continue"
    exit 75
fi
echo "## Build failed (rc=$rc)"
exit 1
