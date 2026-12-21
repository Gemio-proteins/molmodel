#!/usr/bin/env bash
# Update the pinned dependency versions in CMakeLists.txt.
#
# The script builds and tests the project twice: once with the OLD pins
# (the baseline), then with the NEW pins. Two tests fail for known
# pre-existing reasons. The update passes only if the set of failing
# tests after the change is empty, or a subset of the baseline set.
#
# The "after" run configures into its own build directory. A fresh cache
# forces FetchContent to download the new versions.
#
# Usage: scripts/update_deps.sh [--simbody VER] [--gemmi VER] [--openmm VER] [--build-dir DIR] [--no-test] [--help]
#   --simbody VER    New Simbody version (example: 3.9)
#   --gemmi VER      New gemmi version (example: 0.6.2)
#   --openmm VER     New OpenMM version (example: 8.6.1)
#   --build-dir DIR  Build directory for the OLD-pin baseline run.
#                    Default: build. The NEW-pin run uses <DIR>-updated.
#   --no-test        Edit and rebuild, but skip ctest
#   --help           Show this help

set -eu

SIMBODY="" ; GEMMI="" ; OPENMM="" ; BUILD_DIR="build" ; RUN_TESTS=1

usage() {
    sed -n '2,18p' "$0"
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

BUILD_JOBS="$(nproc 2>/dev/null || sysctl -n hw.ncpu)"
NEW_BUILD_DIR="${BUILD_DIR}-updated"
TEST_LOG="$(mktemp)"
PIN_TMP="$(mktemp)"
trap 'rm -f "$TEST_LOG" "$PIN_TMP"' EXIT

# Read the OLD value of a pin from CMakeLists.txt.
read_pin() {
    # read_pin <var-name>
    grep -o "set($1 \"[^\"]*\")" "$CMAKELISTS" | sed "s/set($1 \"\(.*\)\")/\1/"
}

# Read the OLD pins BEFORE any edit. The baseline below must use them.
OLD_SIMBODY="$(read_pin MOLMODEL_SIMBODY_VERSION)"
OLD_GEMMI="$(read_pin MOLMODEL_GEMMI_VERSION)"
OLD_OPENMM="$(read_pin MOLMODEL_OPENMM_VERSION)"

set_pin() {
    # set_pin <var-name> <new-value>. Portable in-place edit: BSD/macOS
    # sed needs an argument after -i, so write to a temp file and mv.
    if grep -q "set($1 \"[^\"]*\")" "$CMAKELISTS"; then
        sed "s|set($1 \"[^\"]*\")|set($1 \"$2\")|" "$CMAKELISTS" > "$PIN_TMP" && mv "$PIN_TMP" "$CMAKELISTS"
        echo "Set $1 to $2"
    else
        echo "ERROR: pin $1 not found in $CMAKELISTS"
        exit 1
    fi
}

if [ -z "$SIMBODY" ] && [ -z "$GEMMI" ] && [ -z "$OPENMM" ]; then
    echo "Nothing to update. Give at least one of --simbody, --gemmi, --openmm."
    usage
fi

# Extract the failing test names from a ctest run.
record_failing_tests() {
    # record_failing_tests <label> <build-dir>
    echo "== Test ($1) =="
    # ctest may fail here; that is expected and recorded, not fatal.
    set +e
    ctest --test-dir "$2" --output-on-failure >"$TEST_LOG" 2>&1
    set -e
    CTEST_EXIT=$?
    tail -20 "$TEST_LOG"
    # Parse the summary section: lines like "  2 - FailTest (Failed)".
    # Field 3 (whitespace-separated) is the test name.
    FAILING="$(sed -n '/The following tests FAILED:/,$p' "$TEST_LOG" | grep -E '^[[:space:]]*[0-9]+ - [^ ]+ \(' | awk '{print $3}' | sort)"
    # A nonzero exit with no parsed failures means ctest itself broke
    # (crash, no tests found, empty output); never treat that as pass.
    if [ "$CTEST_EXIT" -ne 0 ] && [ -z "$FAILING" ]; then
        echo "ERROR: ctest exited with status $CTEST_EXIT but no failing tests were parsed; cannot verify."
        exit 1
    fi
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

echo "== Old pins: Simbody ${OLD_SIMBODY:-?}, gemmi ${OLD_GEMMI:-?}, OpenMM ${OLD_OPENMM:-?} =="

if [ "$RUN_TESTS" -eq 1 ]; then
    # Baseline: build and test with the OLD pins. Reuse an existing build
    # directory (incremental) when it is already configured; otherwise
    # configure it fresh. Correctness matters more than speed here.
    if [ -f "$BUILD_DIR/CMakeCache.txt" ]; then
        echo "== Baseline: reusing existing build dir $BUILD_DIR (old pins) =="
        cmake -S . -B "$BUILD_DIR" -DCMAKE_BUILD_TYPE=Release
    else
        echo "== Baseline: fresh configure of $BUILD_DIR (old pins) =="
        cmake -S . -B "$BUILD_DIR" -DCMAKE_BUILD_TYPE=Release
    fi
    echo "== Build (before, old pins) =="
    cmake --build "$BUILD_DIR" -j"$BUILD_JOBS"
    record_failing_tests "before" "$BUILD_DIR"
    BEFORE_FAILING="$FAILING"
fi

# If a later configure/build failure aborts the script, the pins have
# already been edited. Revert with: git checkout -- CMakeLists.txt
trap 'if [ -n "${PINS_EDITED:-}" ]; then echo "NOTE: pins in $CMAKELISTS were changed but the script did not finish. Revert with: git checkout -- $CMAKELISTS"; fi' EXIT

# Apply the NEW pins.
[ -n "$SIMBODY" ] && set_pin MOLMODEL_SIMBODY_VERSION "$SIMBODY"
[ -n "$GEMMI" ] && set_pin MOLMODEL_GEMMI_VERSION "$GEMMI"
[ -n "$OPENMM" ] && set_pin MOLMODEL_OPENMM_VERSION "$OPENMM"
PINS_EDITED=1

# The new tarballs must be downloaded, so configure into a fresh build
# directory. A stale cache would keep the old downloaded sources.
rm -rf "$NEW_BUILD_DIR"
echo "== Configure (after, new pins) in $NEW_BUILD_DIR =="
cmake -S . -B "$NEW_BUILD_DIR" -DCMAKE_BUILD_TYPE=Release

echo "== Build (after, new pins) =="
cmake --build "$NEW_BUILD_DIR" -j"$BUILD_JOBS"

if [ "$RUN_TESTS" -eq 1 ]; then
    record_failing_tests "after" "$NEW_BUILD_DIR"
    AFTER_FAILING="$FAILING"

    echo "== Failure set comparison =="
    show_set "Failing tests before the change (old pins)" "$BEFORE_FAILING"
    show_set "Failing tests after the change (new pins)" "$AFTER_FAILING"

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
    PINS_EDITED=""; # pins now match a finished run; no revert hint needed
echo "== Summary: build OK with the new pins, tests skipped (--no-test) =="
fi
PINS_EDITED=""
echo "Commit the $CMAKELISTS change if the summary is PASS."
