#!/usr/bin/env bash
# Update the pinned dependency versions in CMakeLists.txt.
# After the edit, this script reconfigures, rebuilds, and reruns the tests.
#
# Usage: scripts/update_deps.sh [--simbody VER] [--gemmi VER] [--openmm VER] [--build-dir DIR] [--no-test] [--help]
#   --simbody VER    New Simbody version (example: 3.9)
#   --gemmi VER      New gemmi version (example: 0.6.2)
#   --openmm VER     New OpenMM version (example: 8.6.1)
#   --build-dir DIR  Build directory. Default: build
#   --no-test        Edit and rebuild, but skip ctest
#   --help           Show this help

set -eu

SIMBODY="" ; GEMMI="" ; OPENMM="" ; BUILD_DIR="build" ; RUN_TESTS=1

usage() {
    sed -n '2,12p' "$0"
    exit 0
}

while [ $# -gt 0 ]; do
    case "$1" in
        --simbody) SIMBODY="$2"; shift 2 ;;
        --gemmi) GEMMI="$2"; shift 2 ;;
        --openmm) OPENMM="$2"; shift 2 ;;
        --build-dir) BUILD_DIR="$2"; shift 2 ;;
        --no-test) RUN_TESTS=0; shift ;;
        --help|-h) usage ;;
        *) echo "Unknown option: $1"; usage ;;
    esac
done

CMAKELISTS="CMakeLists.txt"
[ -f "$CMAKELISTS" ] || { echo "ERROR: run from the repository root."; exit 1; }

set_pin() {
    # set_pin <var-name> <new-value>
    if grep -q "set($1 \"[^\"]*\")" "$CMAKELISTS"; then
        sed -i "s|set($1 \"[^\"]*\")|set($1 \"$2\")|" "$CMAKELISTS"
        echo "Set $1 to $2"
    else
        echo "ERROR: pin $1 not found in $CMAKELISTS"
        exit 1
    fi
}

[ -n "$SIMBODY" ] && set_pin MOLMODEL_SIMBODY_VERSION "$SIMBODY"
[ -n "$GEMMI" ] && set_pin MOLMODEL_GEMMI_VERSION "$GEMMI"
[ -n "$OPENMM" ] && set_pin MOLMODEL_OPENMM_VERSION "$OPENMM"

if [ -z "$SIMBODY" ] && [ -z "$GEMMI" ] && [ -z "$OPENMM" ]; then
    echo "Nothing to update. Give at least one of --simbody, --gemmi, --openmm."
    usage
fi

# New tarballs must be downloaded, so clear the FetchContent stamp state.
echo "== Configure =="
cmake -S . -B "$BUILD_DIR" -DCMAKE_BUILD_TYPE=Release

echo "== Build =="
cmake --build "$BUILD_DIR" -j"$(nproc 2>/dev/null || sysctl -n hw.ncpu)"

if [ "$RUN_TESTS" -eq 1 ]; then
    echo "== Test =="
    if ctest --test-dir "$BUILD_DIR" --output-on-failure; then
        echo "== Summary: PASS =="
    else
        echo "== Summary: FAIL - tests failed after the update. =="
        echo "Check the new versions and revert the pin if needed."
        exit 1
    fi
else
    echo "== Summary: build OK, tests skipped (--no-test) =="
fi
echo "Commit the CMakeLists.txt change if the tests pass."
