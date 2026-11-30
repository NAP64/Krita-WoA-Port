#!/bin/bash
# Install Krita, build the out-of-tree GMic plugin (with GCC: Clang 22
# crashes on gmic.cpp) and package the AppImage, or run the ctest suite.
# The phases are separate so a slow/hanging test cannot lose an otherwise
# finished package.
# Must run in the same job that finished build-krita.sh (the build tree is
# not cached, only the install prefix, ccache and the marker files are).
#
# usage: finalize-krita.sh <qt6|qt5> [package|test]
#
# Required environment:
#   KRITACI_KRITA_DIR   patched krita source checkout
#   KRITACI_VERSION     version string of this flavour (e.g. 6.0.5.1)
#   KRITACI_RESULTS     directory for junit xml + AppImage outputs
# Optional:
#   KRITACI_BASE        scratch root, identical on every run (default /ci)
set -u
flavor="$1"
mode="${2:-package}"
case "$mode" in
    package|test) ;;
    *) echo "usage: $0 <qt6|qt5> [package|test]" >&2; exit 2 ;;
esac

base="${KRITACI_BASE:-/ci}"
src="$KRITACI_KRITA_DIR"
version="$KRITACI_VERSION"
results="$KRITACI_RESULTS"
selfdir="$(cd "$(dirname "$0")" && pwd)"

install="$base/install-$flavor"
build="$base/krita-build-$flavor/_build"
state="$base/state-krita-$flavor"
downloads="$base/downloads-$flavor"
appdir="$base/appdir-$flavor"
mkdir -p "$state" "$results"

export LD_LIBRARY_PATH="$install/lib:$install/lib/aarch64-linux-gnu"
export PATH="$install/bin:$PATH"
export CMAKE_PREFIX_PATH="$install"
export PKG_CONFIG_PATH="$install/lib/pkgconfig:$install/share/pkgconfig:/usr/lib/pkgconfig:/usr/share/pkgconfig"

if [ "$mode" = test ]; then
    echo "## ctest"
    bash "$selfdir/run-krita-tests.sh" \
        "$build" "$install" "$results/ctest.xml" 4 300 \
        > "$state/ctest.log" 2>&1
    ctest_rc=$?
    echo "## ctest exit: $ctest_rc (see ctest.log)"
    grep -E 'tests passed|tests failed' "$state/ctest.log" | tail -2 || true
    cp "$state/ctest.log" "$results/ctest.log" 2>/dev/null || true
    exit 0
fi

echo "## make install"
( cd "$build" && make -j4 install ) > "$state/install.log" 2>&1 || {
    tail -n 40 "$state/install.log"; echo "## install failed"; exit 1; }
tail -n 3 "$state/install.log"

echo "## GMic plugin (GCC 12)"
mkdir -p "$build/plugins"
# build-plugins.py installs into $PWD/_install but 3rdparty_plugins/CMakeLists.txt
# aborts unless that directory already exists.
mkdir -p "$build/plugins/_install"
if ! ( cd "$build/plugins" && env CC=gcc-12 CXX=g++-12 \
    KDECI_SOURCES_DIR="$src" \
    KDECI_CACHE_PATH="$base/cache-$flavor" \
    KDECI_INTERNAL_USE_CCACHE=False \
    KDECI_BUILD_TYPE=RelWithDebInfo \
    KRITACI_PARALLEL_JOBS=4 \
    python3 "$src/build-tools/ci-scripts/build-plugins.py" ) > "$state/gmic.log" 2>&1; then
    tail -n 40 "$state/gmic.log"
    echo "## WARNING: GMic plugin build failed, continuing without it"
elif [ ! -f "$build/plugins/_install/lib/kritaplugins/krita_gmic_qt.so" ]; then
    echo "## WARNING: krita_gmic_qt.so missing after build-plugins.py"
fi

echo "## Assembling AppDir"
rm -rf "$appdir"
mkdir -p "$appdir/usr"
for d in bin etc lib libexec plugins qml share translations; do
    if [ -d "$install/$d" ]; then
        rsync -a "$install/$d" "$appdir/usr/"
    fi
done
if [ -d "$build/plugins/_install" ]; then
    # 3rdparty_plugins installs to <root>/lib/kritaplugins and <root>/share/gmic
    # (no usr/ prefix on Linux); the AppDir expects everything under usr/.
    rsync -a "$build/plugins/_install/" "$appdir/usr/"
fi

echo "## Packaging AppImage"
export CI_COMMIT_BRANCH="release/$version"
export KRITA_APPDIR_PATH="$appdir"
export KRITA_DEPS_PATH="$install"
export KRITA_BUILD_PATH="$build"
export KRITA_DOWNLOADS_PATH="$downloads"
( cd "$base" && bash "$src/packaging/linux/appimage/build-image.sh" "$base" "$src" ) > "$state/packaging.log" 2>&1 || {
    tail -n 40 "$state/packaging.log"; echo "## packaging failed"; exit 1; }
tail -n 10 "$state/packaging.log"

appimage=$(find "$base" -maxdepth 1 -name "krita-${version}-aarch64.AppImage" | head -1)
[ -n "$appimage" ] || { echo "## AppImage not found after packaging"; ls -l "$base"; exit 1; }
cp "$appimage" "$results/"
zsync=$(find "$base" -maxdepth 1 -iname "*aarch64.appimage.zsync" | head -1)
[ -n "$zsync" ] && cp "$zsync" "$results/krita-${version}-aarch64.AppImage.zsync"
echo "## Packaged: $(ls "$results")"
