#!/usr/bin/env bash
# Prepare the system and build molmodel.
#
# Phase 1 checks or installs the system packages molmodel needs.
# Phase 2 configures and builds molmodel. The three pinned libraries
# (Simbody, gemmi, OpenMM) are downloaded and built by FetchContent
# during the configure step. Later runs skip the downloads and only
# rebuild what changed, so they work offline.
#
# Works from any directory.
#
# Usage: scripts/setup.sh [--dry-run] [--help]
#   --dry-run  Print the current system status only. Change nothing.
#   --help     Show this help.

set -u

MODE="apply"

usage() {
    sed -n '2,10p' "$0"
}

for arg in "$@"; do
    case "$arg" in
        --dry-run|-n) MODE="dry" ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
    esac
done

# --- Package manager layer. Add a new manager as a block in install_pkgs(). ---
PKG_MANAGER=""
if command -v apt-get >/dev/null 2>&1; then
    PKG_MANAGER="apt"
else
    echo "ERROR: no supported package manager found (apt)."
    echo "Install these packages by hand: build-essential cmake libblas-dev liblapack-dev zlib1g-dev libxml2-dev libfftw3-dev"
    exit 1
fi

case "$PKG_MANAGER" in
    apt)
        PKGS="build-essential cmake libblas-dev liblapack-dev zlib1g-dev libxml2-dev libfftw3-dev"
        ;;
esac

pkg_status() {
    # Print "ok" or "MISSING" for one package with the current manager.
    case "$PKG_MANAGER" in
        apt) dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q "install ok installed" ;;
    esac
}

have_cmake() { command -v cmake >/dev/null 2>&1; }
# CMake >= 3.21 for FetchContent, ctest --test-dir, and Simbody 3.9.
cmake_ok() {
    have_cmake || return 1
    cmake --version | awk 'NR==1 { split($3,a,"."); \
        if (a[1]>3) exit 0; if (a[1]==3 && a[2]>=21) exit 0; exit 1 }'
}

echo "System status:"
echo "  package manager: $PKG_MANAGER"
for p in $PKGS; do
    # cmake has its own status line below, with the version check.
    if [ "$p" = "cmake" ]; then continue; fi
    if pkg_status "$p"; then s="ok"; else s="MISSING"; fi
    printf '  %-18s %s\n' "$p" "$s"
done

if have_cmake; then
    v=$(cmake --version | awk 'NR==1{print $3}')
    if cmake_ok; then s="ok"; else s="TOO OLD (need >= 3.21)"; fi
    printf '  %-18s %s\n' "cmake" "$v $s"
else
    printf '  %-18s %s\n' "cmake" "MISSING"
fi

if command -v gcc >/dev/null 2>&1; then
    printf '  %-18s %s\n' "compiler" "$(gcc --version | awk 'NR==1{print $1, $4}')"
else
    printf '  %-18s %s\n' "compiler" "MISSING"
fi

# Network reachability of the pinned dependency tarballs.
for url in \
    https://github.com/simbody/simbody/archive/refs/tags/Simbody-3.9.tar.gz \
    https://github.com/project-gemmi/gemmi/archive/refs/tags/v0.6.2.tar.gz \
    https://github.com/openmm/openmm/archive/refs/tags/8.6.1.tar.gz
do
    code=$(curl -s -o /dev/null -w '%{http_code}' --head -L --max-time 15 "$url" 2>/dev/null)
    case "$code" in
        200) s="ok" ;;
        "")  s="UNREACHABLE" ;;
        *)   s="HTTP $code" ;;
    esac
    printf '  %-18s %s (%s)\n' "pin" "$s" "$(basename "$url")"
done

if [ "$MODE" = "dry" ]; then
    echo "Dry run: no changes made."
    exit 0
fi

MISSING=""
for p in $PKGS; do
    pkg_status "$p" || MISSING="$MISSING $p"
done

if [ -n "$MISSING" ]; then
    echo "Installing:$MISSING"
    case "$PKG_MANAGER" in
        apt)
            sudo apt-get update || exit 1
            # shellcheck disable=SC2086
            sudo apt-get install -y $MISSING || exit 1
            ;;
    esac
else
    echo "No missing packages to install."
fi

if ! cmake_ok; then
    if have_cmake; then
        v=$(cmake --version | awk 'NR==1{print $3}')
        echo "ERROR: cmake $v is installed but too old. CMake >= 3.21 is required (ctest --test-dir needs it, and fetched Simbody 3.9 declares cmake_minimum_required(VERSION 3.21))." >&2
        echo "Please upgrade cmake manually (e.g. pip install --upgrade cmake, snap, or the Kitware APT repo) and re-run this script." >&2
    else
        echo "ERROR: cmake is not installed and could not be installed automatically." >&2
    fi
    exit 1
fi

# --- Phase 2: configure and build molmodel. ---

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"

# A cache created from a different source or build location is unusable.
# Remove it so the configure can start fresh.
if [ -f "$BUILD_DIR/CMakeCache.txt" ]; then
    cached_home="$(sed -n 's/^CMAKE_HOME_DIRECTORY:INTERNAL=//p' "$BUILD_DIR/CMakeCache.txt" | head -1)"
    if [ -n "$cached_home" ] && [ "$cached_home" != "$ROOT" ]; then
        echo "Removing stale build cache from another location: $cached_home"
        rm -rf "$BUILD_DIR"
    fi
fi

echo
echo "Building molmodel in $ROOT (FetchContent downloads the pinned libraries on the first run):"
cmake -S "$ROOT" -B "$BUILD_DIR" -DCMAKE_BUILD_TYPE=Release || exit 1
cmake --build "$BUILD_DIR" -j"$(nproc 2>/dev/null || sysctl -n hw.ncpu)" || exit 1

echo
echo "Build finished. The build directory holds the libraries and test binaries."
echo "To run the test suite:"
echo "    ctest --test-dir $BUILD_DIR --output-on-failure"
