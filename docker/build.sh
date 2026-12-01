#!/bin/bash
set -e

export DEBIAN_FRONTEND=noninteractive

apt-get update --error-on=any
apt-get install -y apt-transport-https ca-certificates gnupg software-properties-common wget curl git-core

# Some software demands a newer GCC because they're using C++14/17 stuff.
add-apt-repository -y ppa:ubuntu-toolchain-r/test

# LLVM/Clang 22 (apt.llvm.org): the whole Krita and dependency stack is built
# with clang-22, and GMic's build-plugins step falls back to gcc-12.
wget -qO- https://apt.llvm.org/llvm-snapshot.gpg.key | gpg --dearmor -o /usr/share/keyrings/llvm-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/llvm-archive-keyring.gpg] https://apt.llvm.org/jammy/ llvm-toolchain-jammy-22 main" > /etc/apt/sources.list.d/llvm.list
apt-get update --error-on=any
apt-get install -y clang-22 lld-22 llvm-22 llvm-22-dev llvm-22-linker-tools libomp-22-dev

# apt.llvm.org ships only versioned binaries, but build systems expect the
# standard unversioned names: Qt5's linux-clang mkspec hardcodes
# QMAKE_CXX = clang++ and its configure bootstrap invokes it before any
# command-line compiler overrides take effect (this is what the clang
# meta-package provides on normal installs and on the local build host).
for tool in clang clang++ clang-cpp lld ld.lld lld-link llvm-config llvm-ar llvm-nm wasm-ld; do
    update-alternatives --install /usr/bin/$tool $tool /usr/bin/${tool}-22 100
done

apt-get update --error-on=any
apt-get install -y cargo rustc

packages=(
  # General requirements for building KDE software
  build-essential gcc-11 g++-11 gcc-12 g++-12 gcc-13 g++-13 git-core locales rsync
  # General requirements for building other software
  automake libxml-parser-perl libpq-dev libaio-dev
  # Needed for some frameworks
  bison gettext
  # Base system deps
  gperf libnss3-dev libpci-dev libatkmm-1.6-dev libbz2-dev libcap-dev libdbus-1-dev libudev-dev
  # OpenSSL and libgcrypt libraries
  libssl-dev libgcrypt-dev
  # DRM and openGL libraries
  libdrm-dev libegl1-mesa-dev libgl1-mesa-dev mesa-common-dev
  # Font libraries
  libfontconfig1-dev libfreetype6-dev libharfbuzz-dev
  # GNU Scientific Library
  libgsl-dev
  # GStreamer plugins for Qt Multimedia
  libpulse-dev libasound2-dev
  gstreamer1.0-alsa gstreamer1.0-pulseaudio gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-ugly
  libgstreamer1.0-dev libgstreamer-plugins-good1.0-dev libgstreamer-plugins-bad1.0-dev libgstreamer-plugins-base1.0-dev
  # XCB Libraries for Qt
  libwayland-dev
  libicu-dev libxcb-shm0-dev libxinerama-dev libxcb-icccm4-dev libxcb-xinerama0-dev libxcb-image0-dev libxcb-render-util0-dev
  libx11-dev libxkbcommon-x11-dev libxcb-glx0-dev libxcb-keysyms1-dev libxcb-util0-dev libxcb-res0-dev libxcb1-dev
  libxcomposite-dev libxcursor-dev libxdamage-dev libxext-dev libxfixes-dev libxi-dev libxrandr-dev libxrender-dev
  libxcb-randr0-dev libxcb-shape0-dev libxcb-xfixes0-dev libxcb-sync-dev libxcb-xinput-dev
  libxss-dev libxtst-dev
  # for Qt6's XCB-QPA module
  libxcb-cursor-dev
  # for Qt6's Wayland-QPA module
  libinput-dev
  # for Wayland libraries
  libxml2-dev
  # Krita AppImage Python extra dependencies
  libffi-dev
  # Other
  flex
  cppcheck
  # packages necessary by appimage build tools
  file squashfs-tools patchelf zsync desktop-file-utils
  # libheif / liblzma / misc
  liblzma-dev zlib1g-dev libjpeg-dev libpng-dev libtiff-dev
  # Python / build utilities
  python3-pip python3-venv python3-yaml python3-packaging python3-lxml python3-clint
  # runtime test helpers
  openbox menu xvfb dbus-x11 graphviz
  # build cache (used by KDECI_CCACHE_DIR and the Krita ccache checkpoints)
  ccache
)

apt-get install -y "${packages[@]}"

# CMake 3.31.6 (same as official image), ninja and meson: Ubuntu 22.04's versions are too old.
python3 -m pip install --no-cache-dir 'cmake==3.31.6' ninja 'meson==1.9.1'
# Use the real CMake binary, not the Python wrapper installed by the wheel.
ln -sf /usr/local/lib/python3.10/dist-packages/cmake/data/bin/cmake /usr/local/bin/cmake
# Keep the rest of the tooling close to official image
python3 -m pip install --no-cache-dir python-gitlab gcovr==5.0 cppcheck-codequality graphviz

# GCC 13 is what the official image prefers, but the 13.4 arm64 PPA build
# crashes on some hosts.  GCC 12.3 is the stable default here; the other
# compilers remain available for experiments.
update-alternatives --install /usr/bin/gcc gcc /usr/bin/gcc-12 40
update-alternatives --install /usr/bin/gcc gcc /usr/bin/gcc-13 30
update-alternatives --install /usr/bin/gcc gcc /usr/bin/gcc-11 20
update-alternatives --install /usr/bin/g++ g++ /usr/bin/g++-12 40
update-alternatives --install /usr/bin/g++ g++ /usr/bin/g++-13 30
update-alternatives --install /usr/bin/g++ g++ /usr/bin/g++-11 20
update-alternatives --install /usr/bin/gcov gcov /usr/bin/gcov-12 40
update-alternatives --install /usr/bin/gcov gcov /usr/bin/gcov-13 30
update-alternatives --install /usr/bin/gcov gcov /usr/bin/gcov-11 20
update-alternatives --install /usr/bin/gcov-dump gcov-dump /usr/bin/gcov-dump-12 40
update-alternatives --install /usr/bin/gcov-dump gcov-dump /usr/bin/gcov-dump-13 30
update-alternatives --install /usr/bin/gcov-dump gcov-dump /usr/bin/gcov-dump-11 20
update-alternatives --install /usr/bin/gcov-tool gcov-tool /usr/bin/gcov-tool-12 40
update-alternatives --install /usr/bin/gcov-tool gcov-tool /usr/bin/gcov-tool-13 30
update-alternatives --install /usr/bin/gcov-tool gcov-tool /usr/bin/gcov-tool-11 20
update-alternatives --set gcc /usr/bin/gcc-12
update-alternatives --set g++ /usr/bin/g++-12
update-alternatives --set gcov /usr/bin/gcov-12

# GitHub CLI: the workflow's patch-drift notifications run inside the
# container, where the host's gh is not available.
GH_VERSION=2.106.0
wget -q "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_arm64.tar.gz" -O /tmp/gh.tar.gz
tar xzf /tmp/gh.tar.gz -C /usr/local --strip-components=1
rm -f /tmp/gh.tar.gz

# Setup build and cache folders.  /ci is the scratch root used by the
# workflow caches.  The image user is UID 1001, matching the owner of the
# workspace mounted by GitHub-hosted Ubuntu runners.
mkdir -p /builds /cache /ci
chown 1001:1001 /builds /cache /ci

# Make sure pip-installed cmake/ninja shadow the apt versions for all users
ln -sf /usr/local/bin/cmake /usr/bin/cmake
ln -sf /usr/local/bin/ninja /usr/bin/ninja
