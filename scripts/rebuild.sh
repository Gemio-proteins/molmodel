#!/usr/bin/env bash
# Bring an existing molmodel build up to date.
#
# Reconfigures the build directory if needed (the configure step is
# incremental and cheap), then builds all targets. It does not run
# the tests. Use scripts/test.sh for that.
#
# Works from any directory.
#
# Usage: scripts/rebuild.sh [--help]
#   --help  Show this help.

set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"

usage() {
    sed -n '2,11p' "$0"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

# A cache created from a different source or build location is unusable.
# Remove it so the configure can start fresh.
if [ -f "$BUILD_DIR/CMakeCache.txt" ]; then
    cached_home="$(sed -n 's/^CMAKE_HOME_DIRECTORY:INTERNAL=//p' "$BUILD_DIR/CMakeCache.txt" | head -1)"
    if [ -n "$cached_home" ] && [ "$cached_home" != "$ROOT" ]; then
        echo "Removing stale build cache from another location: $cached_home"
        rm -rf "$BUILD_DIR"
    fi
fi

cmake -S "$ROOT" -B "$BUILD_DIR" -DCMAKE_BUILD_TYPE=Release || exit 1
cmake --build "$BUILD_DIR" -j"$(nproc 2>/dev/null || sysctl -n hw.ncpu)" || exit 1

echo
echo "Build finished. The build directory holds the libraries and test binaries."

# Platform-specific run-time hints. The build tree binaries locate the
# dependency libraries through RPATH, so these notes only matter if you
# link your own programs against the installed libraries.
case "$(uname -s)" in
    Darwin)
        echo "On macOS, OpenMM, gemmi and molmodel dylibs are in: $BUILD_DIR."
        echo "The SimTK dylibs are in: $BUILD_DIR/_deps/simbody-build."
        echo "If a program cannot find them at run time, add both directories to DYLD_LIBRARY_PATH."
        ;;
    CYGWIN*|MSYS*|MINGW*)
        echo "On Windows, the import library is OpenMM.lib in the build directory."
        echo "Before running the tests, put the dependency DLLs on PATH:"
        echo "    export PATH=\"$BUILD_DIR:\$PATH\""
        ;;
esac

echo "To run the test suite:"
echo "    ctest --test-dir $BUILD_DIR --output-on-failure"
