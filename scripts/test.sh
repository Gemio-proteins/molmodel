#!/usr/bin/env bash
# Configure (if needed), build, and test molmodel locally.
#
# Run from the repository root.
#
# Usage: scripts/test.sh [--build-dir DIR] [--help]
#   --build-dir DIR  Build directory. Default: build
#   --help           Show this help.

set -eu

BUILD_DIR="build"

usage() {
    sed -n '2,8p' "$0"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --build-dir) BUILD_DIR="$2"; shift 2 ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

[ -f CMakeLists.txt ] || { echo "ERROR: run from the repository root." >&2; exit 1; }

echo "== Configure =="
cmake -S . -B "$BUILD_DIR" -DCMAKE_BUILD_TYPE=Release

echo "== Build =="
cmake --build "$BUILD_DIR" -j"$(nproc 2>/dev/null || sysctl -n hw.ncpu)"

echo "== Test =="
if ctest --test-dir "$BUILD_DIR" --output-on-failure; then
    STATUS=0
else
    STATUS=$?
fi

echo "== Summary =="
echo "Build directory: $BUILD_DIR"
if [ "$STATUS" -eq 0 ]; then
    echo "Result: PASS - all tests passed."
else
    echo "Result: FAIL - see test output above."
fi
exit "$STATUS"
