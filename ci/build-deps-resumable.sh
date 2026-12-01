#!/bin/bash
# Resumable build of the krita-deps-management stack for one Qt flavour.
#
# GitHub-hosted jobs are capped at 6 hours, while a full dependency build on
# a 4-core arm64 runner needs far longer.  This script drives
# seed-package-registry.py through a wrapper around run-ci-build.py that
#
#   * skips projects recorded as done under $state/done/,
#   * aborts the whole seed (exit code 75) when the wall-clock budget runs
#     out before the next project starts,
#   * deletes each finished project's build tree to stay inside the runner's
#     14 GB disk.
#
# Re-running the script with the same state, install and download directories
# (i.e. the same restored Actions cache) resumes exactly where the previous
# run stopped.  Exit codes: 0 = complete, 75 = budget exhausted (rerun to
# continue), anything else = real failure.
#
# usage: build-deps-resumable.sh <qt6|qt5> <budget-seconds>
#
# Required environment:
#   KRITACI_DEPS_DIR      patched krita-deps-management checkout
#   KRITACI_CI_UTIL_DIR   patched krita-ci-utilities checkout
# Optional:
#   KRITACI_BASE          scratch root, must be identical on every run
#                         (default /ci; the Actions cache stores absolute
#                         paths, so the install tree only works at the same
#                         location)
set -u
flavor="$1"
budget="${2:-16800}"

base="${KRITACI_BASE:-/ci}"
deps="$KRITACI_DEPS_DIR"
ciutil="$KRITACI_CI_UTIL_DIR"

install="$base/install-$flavor"
work="$base/work-$flavor"
state="$base/state-$flavor"
downloads="$base/downloads-$flavor"
cache="$base/cache-$flavor"
ccache="$base/ccache-$flavor"
# NOTE: must differ from $ciutil: the wrapper copy is recreated from scratch
# on every run (rm -rf + cp), so reusing the source directory would delete it.
util="$base/ci-utilities-wrapped-$flavor"
log="$state/build.log"

mkdir -p "$install" "$work" "$state/done" "$downloads" "$cache" "$ccache"

if [ -f "$state/COMPLETE" ]; then
    echo "## Dependency stack for $flavor is already complete"
    exit 0
fi

# --- wrapper around run-ci-build.py -----------------------------------------
# seed-package-registry.py invokes run-ci-build.py from its own directory, so
# copy the utilities tree and replace that one file.
rm -rf "$util"
cp -a "$ciutil" "$util"
mv "$util/run-ci-build.py" "$util/run-ci-build-real.py"
cp "$(cd "$(dirname "$0")" && pwd)/run-ci-build-wrapper.py" "$util/run-ci-build.py"

# --- environment ------------------------------------------------------------
export KDECI_BUILD=TRUE
export KDECI_BUILD_TYPE=Release
export KDECI_INSTALL_TARGET=ext_install
export KDECI_SHARED_INSTALL_PATH="$install"
export KDECI_WORKDIR_PATH="$work"
# run-ci-build.py reads KDECI_CC_CACHE (not KDECI_CCACHE_DIR).
export KDECI_CC_CACHE="$ccache"
export KDECI_CACHE_PATH="$cache"
export KDECI_REPO_METADATA_PATH="$deps/repo-metadata"
export KDECI_REMOVE_INSTALL_FOLDERS_AFTER_BUILD=False
export EXTERNALS_DOWNLOAD_DIR="$downloads"
export CC=clang-22
export CXX=clang++-22
export LD_LIBRARY_PATH="$install/lib"
export PATH="$install/bin:$PATH"
export CMAKE_PREFIX_PATH="$install"
export PKG_CONFIG_PATH="$install/lib/pkgconfig:$install/share/pkgconfig:/usr/lib/pkgconfig:/usr/share/pkgconfig"
export PYTHONDONTWRITEBYTECODE=1
export KRITACI_STATE_DIR="$state"
# Stop cleanly between projects half an hour before the watchdog would
# hard-kill the build, so progress is checkpointed at project boundaries.
export KRITACI_DEADLINE_EPOCH=$(( $(date +%s) + budget - 1800 ))

if [ "$flavor" = qt6 ]; then
    platform='Linux/Qt6/Shared'
else
    platform='Linux/Qt5/Shared'
fi

# --- run --------------------------------------------------------------------
# Run the seed in its own process group so the watchdog can kill the whole
# tree (seed -> wrapper -> cmake -> compilers) when the budget expires.
# `setsid --wait` propagates the exit code; the group id is written to a
# pidfile because the child, not setsid, is the group leader.
echo "## Building $flavor dependency stack (budget ${budget}s), log: $log"
cd "$deps" || exit 1
pidfile="$state/seed.pid"
rm -f "$pidfile"
touch "$log"
log_lines_before=$(wc -l < "$log")
setsid --wait bash -c "echo \$\$ > '$pidfile'; exec python3 '$util/seed-package-registry.py' \
    --seed-file latest/krita-deps.yml \
    --platform '$platform' \
    --skip-dependencies-fetch >> '$log' 2>&1" < /dev/null &
seed=$!
(
    # Wait for the group leader to publish its pid (poll, do not assume a
    # fixed startup latency on a loaded runner).
    pg=""
    for _ in $(seq 1 60); do
        pg=$(cat "$pidfile" 2>/dev/null || echo "")
        [ -n "$pg" ] && break
        sleep 1
    done
    sleep "$budget"
    if [ -n "$pg" ]; then
        kill -TERM -"$pg" 2>/dev/null
        sleep 120
        kill -KILL -"$pg" 2>/dev/null
    fi
) &
watchdog=$!
wait "$seed"
rc=$?
kill "$watchdog" 2>/dev/null
wait "$watchdog" 2>/dev/null

echo "## Last errors from $log:"
grep -n -i -E 'error|failed|not found|No such' "$log" | tail -n 40 || true
tail -n 200 "$log"

if [ "$rc" -eq 0 ]; then
    touch "$state/COMPLETE"
    echo "## Dependency stack complete for $flavor"
    exit 0
fi
# Only look at lines appended by *this* attempt: the log accumulates across
# resumable runs, and an old "budget exhausted" line must not mask a real
# failure now.
if [ "$rc" -eq 143 ] || [ "$rc" -eq 137 ] || \
   tail -n +"$(( log_lines_before + 1 ))" "$log" | grep -q 'CI-WRAP: time budget exhausted'; then
    echo "## Budget exhausted, progress checkpointed; rerun to continue"
    exit 75
fi
echo "## Dependency build failed (rc=$rc), see $log"
exit 1
