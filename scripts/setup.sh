#!/usr/bin/env bash
# Prepare the system and build molmodel.
#
# Phase 1 checks or installs the system packages molmodel needs.
# Phase 2 calls scripts/rebuild.sh to configure and build molmodel.
# The three pinned libraries (Simbody, gemmi, OpenMM) are downloaded
# and built by FetchContent during the configure step. Later runs skip
# the downloads and only rebuild what changed, so they work offline.
#
# Works from any directory.
#
# Usage: scripts/setup.sh [--dry-run] [--help]
#   --dry-run  Print the current system status only. Change nothing.
#   --help     Show this help.

set -u

MODE="apply"

usage() {
    sed -n '2,14p' "$0"
}

for arg in "$@"; do
    case "$arg" in
        --dry-run|-n) MODE="dry" ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
    esac
done

# --- Package manager layer. Add a new manager as a block in install_pkgs(). ---
# Debian/Ubuntu (apt) is the primary, tested path. The other managers use
# package names taken from the previous setup script; they are best effort
# and may need adjustment.
PKG_MANAGER=""
if command -v apt-get >/dev/null 2>&1; then
    PKG_MANAGER="apt"
elif command -v dnf >/dev/null 2>&1 || command -v yum >/dev/null 2>&1; then
    PKG_MANAGER="dnf"
elif command -v pacman >/dev/null 2>&1; then
    PKG_MANAGER="pacman"
elif command -v apk >/dev/null 2>&1; then
    PKG_MANAGER="apk"
elif command -v brew >/dev/null 2>&1; then
    PKG_MANAGER="brew"
else
    echo "ERROR: no supported package manager found (apt, dnf/yum, pacman, apk, brew)."
    echo "Install these packages by hand: a C/C++ compiler, cmake, BLAS, LAPACK, zlib."
    exit 1
fi

case "$PKG_MANAGER" in
    apt)
        # ca-certificates: minimal and older systems may lack the HTTPS
        # trust store that FetchContent's downloads need. Harmless if present.
        PKGS="build-essential cmake ca-certificates libblas-dev liblapack-dev zlib1g-dev"
        ;;
    dnf)
        PKGS="gcc-c++ cmake blas-devel lapack-devel zlib-devel"
        ;;
    pacman)
        PKGS="base-devel cmake blas lapack zlib"
        ;;
    apk)
        # No separate lapack package on Alpine; openblas provides both.
        PKGS="build-base cmake openblas-dev zlib-dev"
        ;;
    brew)
        # macOS supplies BLAS/LAPACK through the Accelerate framework, and
        # the compiler comes with the Xcode command line tools.
        PKGS="cmake zlib"
        ;;
esac

pkg_status() {
    # Print "ok" or "MISSING" for one package with the current manager.
    case "$PKG_MANAGER" in
        apt)    dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q "install ok installed" ;;
        dnf)    rpm -q "$1" >/dev/null 2>&1 ;;
        pacman) pacman -Qi "$1" >/dev/null 2>&1 ;;
        apk)    apk info -e "$1" >/dev/null 2>&1 ;;
        brew)   brew list --formula "$1" >/dev/null 2>&1 ;;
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
        dnf)
            # shellcheck disable=SC2086
            sudo dnf install -y $MISSING || exit 1
            ;;
        pacman)
            # shellcheck disable=SC2086
            sudo pacman -S --needed --noconfirm $MISSING || exit 1
            ;;
        apk)
            # shellcheck disable=SC2086
            sudo apk add $MISSING || exit 1
            ;;
        brew)
            # shellcheck disable=SC2086
            brew install $MISSING || exit 1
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

# --- Phase 2: configure and build molmodel (delegates to rebuild.sh). ---

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo
echo "Building molmodel in $ROOT (FetchContent downloads the pinned libraries on the first run):"
"$ROOT/scripts/rebuild.sh" || exit 1
