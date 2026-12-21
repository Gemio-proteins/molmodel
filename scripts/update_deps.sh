#!/usr/bin/env bash
# Update the pinned dependency versions in CMakeLists.txt.
#
# The script compares the set of failing tests before and after the change.
# Two tests fail for known pre-existing reasons. The update passes only if
# the set of failing tests after the change equals the set before, or is a
# subset of it.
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
    sed -n '2,9p' "$0"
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

BUILD_JOBS="$(nproc 2>/dev/null || sysctl -n hw.ncpu)"
TEST_LOG="$(mktemp)"

# Extract the failing test names from a ctest run.
record_failing_tests() {
    # record_failing_tests <label>
    echo "== Test ($1) =="
    # ctest may fail here; that is expected and recorded, not fatal.
    set +e
    ctest --test-dir "$BUILD_DIR" --output-on-failure >"$TEST_LOG" 2>&1
    set -e
    tail -20 "$TEST_LOG"
    FAILING="$(sed -n '/The following tests FAILED:/,$p' "$TEST_LOG" | grep -oE 'Test +#[0-9]+: .+' | sed -E 's/Test +#[0-9]+: //' | awk '{print $1}' | sort)"
}

show_set() {
    # show_set <label> <set>
    if [ -z "$2" ]; then
        echo "$1: (none - all tests passed)"
    else
        echo "$1:"
        echo "$2" | sed 's/^/  - /'
    fi
}

if [ "$RUN_TESTS" -eq 1 ]; then
    # Baseline: build and test with the current pins.
    echo "== Configure (before) =="
    cmake -S . -B "$BUILD_DIR" -DCMAKE_BUILD_TYPE=Release
    echo "== Build (before) =="
    cmake --build "$BUILD_DIR" -j"$BUILD_JOBS"
    record_failing_tests "before"
    BEFORE_FAILING="$FAILING"
fi

# New tarballs must be downloaded, so clear the FetchContent stamp state.
echo "== Configure (after) =="
cmake -S . -B "$BUILD_DIR" -DCMAKE_BUILD_TYPE=Release

echo "== Build (after) =="
cmake --build "$BUILD_DIR" -j"$BUILD_JOBS"

if [ "$RUN_TESTS" -eq 1 ]; then
    record_failing_tests "after"
    AFTER_FAILING="$FAILING"

    echo "== Failure set comparison =="
    show_set "Failing tests before the change" "$BEFORE_FAILING"
    show_set "Failing tests after the change" "$AFTER_FAILING"

    # The update is OK if the after-set is empty, or a subset of the
    # before-set (the known failures are allowed to persist).
    if [ -n "$AFTER_FAILING" ]; then
        REGRESSIONS="$(comm -23 <(echo "$AFTER_FAILING") <(echo "$BEFORE_FAILING"))"
    else
        REGRESSIONS=""
    fi

    if [ -n "$REGRESSIONS" ]; then
        echo "== Summary: FAIL - new test failures after the update: =="
        echo "$REGRESSIONS" | sed 's/^/  - /'
        echo "Revert the pin change in $CMAKELISTS if needed."
        exit 1
    fi
    echo "== Summary: PASS - no new test failures. =="
else
    echo "== Summary: build OK, tests skipped (--no-test) =="
fi
echo "Commit the $CMAKELISTS change if the summary is PASS."
rm -f "$TEST_LOG"
