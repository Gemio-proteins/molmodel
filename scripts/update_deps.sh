#!/usr/bin/env bash
# Update the pinned dependency versions in CMakeLists.txt.
# Run from the repository root.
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
#
# For every dependency whose version actually changes, the script also
# recomputes the matching MOLMODEL_*_SHA256 pin: it builds the tarball URL
# from the URL template read out of CMakeLists.txt (single source of truth),
# downloads the tarball, hashes it, and updates the pin. Hashes are computed
# before any edit: if a download or hash fails, the script errors out before
# touching CMakeLists.txt and exits nonzero. A wrong hash for an unchanged
# version is NOT fixed automatically - fix it by hand.

set -eu

SIMBODY="" ; GEMMI="" ; OPENMM="" ; BUILD_DIR="build" ; RUN_TESTS=1
SIMBODY_SET=0 ; GEMMI_SET=0 ; OPENMM_SET=0

usage() {
    sed -n '2,29p' "$0"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --simbody) [ $# -ge 2 ] || { echo "ERROR: --simbody needs a value" >&2; exit 2; }; SIMBODY="$2"; SIMBODY_SET=1; shift 2 ;;
        --gemmi) [ $# -ge 2 ] || { echo "ERROR: --gemmi needs a value" >&2; exit 2; }; GEMMI="$2"; GEMMI_SET=1; shift 2 ;;
        --openmm) [ $# -ge 2 ] || { echo "ERROR: --openmm needs a value" >&2; exit 2; }; OPENMM="$2"; OPENMM_SET=1; shift 2 ;;
        --build-dir) BUILD_DIR="$2"; shift 2 ;;
        --no-test) RUN_TESTS=0; shift ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

# A version must start with a digit and use only digits, letters,
# dots and hyphens. This blocks sed metacharacters (| \ &) and empty values.
check_ver() {
    # check_ver <label> <value>
    case "$2" in
        "") echo "ERROR: empty version for --$1" >&2; exit 2 ;;
        *[!0-9A-Za-z.-]*|[!0-9]*) echo "ERROR: invalid version '$2' for --$1 (use digits, letters, dots, hyphens; start with a digit)" >&2; exit 2 ;;
    esac
}

[ "$SIMBODY_SET" -eq 1 ] && check_ver simbody "$SIMBODY"
[ "$GEMMI_SET" -eq 1 ] && check_ver gemmi "$GEMMI"
[ "$OPENMM_SET" -eq 1 ] && check_ver openmm "$OPENMM"

CMAKELISTS="CMakeLists.txt"
[ -f "$CMAKELISTS" ] || { echo "ERROR: run from the repository root."; exit 1; }

BUILD_JOBS="$(nproc 2>/dev/null || sysctl -n hw.ncpu)"
NEW_BUILD_DIR="${BUILD_DIR}-updated"
TEST_LOG="$(mktemp)"
PIN_TMP="$(mktemp)"
# Single combined EXIT trap: removes temp files and warns about unfinished pin edits.
trap 'rm -f "$TEST_LOG" "$PIN_TMP"; if [ -n "${PINS_EDITED:-}" ]; then echo "NOTE: pins in $CMAKELISTS were changed but the script did not finish. Revert with: git checkout -- $CMAKELISTS"; fi' EXIT

# Read the OLD value of a pin from CMakeLists.txt.
read_pin() {
    # read_pin <var-name>
    grep -o "set($1 \"[^\"]*\")" "$CMAKELISTS" | sed "s/set($1 \"\(.*\)\")/\1/"
}

# Read the tarball URL template for a dependency from CMakeLists.txt.
# The template still contains ${MOLMODEL_*_VERSION}; the caller substitutes
# the actual version, so CMakeLists.txt stays the single source of truth.
read_url_template() {
    # read_url_template <version-var-name>
    grep -o "URL https://[^ ]*\${$1}[^ ]*" "$CMAKELISTS" | head -1 | sed "s/^URL //"
}

# Download a tarball and print its SHA256. Prints nothing and returns
# nonzero on failure; the caller decides how to report it.
compute_sha256() {
    # compute_sha256 <version-var-name> <version> <outfile>
    local template url
    template="$(read_url_template "$1")" || return 1
    [ -n "$template" ] || return 1
    # Substitute ${$1} in the template with the version, exactly as CMake
    # would when interpolating the same variable.
    url="${template//\$\{$1\}/$2}"
    curl -sL --fail -o "$3" "$url" || return 1
    sha256sum "$3" | awk '{print $1}'
}

# Read the OLD pins BEFORE any edit. The baseline below must use them.
OLD_SIMBODY="$(read_pin MOLMODEL_SIMBODY_VERSION)"
OLD_GEMMI="$(read_pin MOLMODEL_GEMMI_VERSION)"
OLD_OPENMM="$(read_pin MOLMODEL_OPENMM_VERSION)"

set_pin() {
    # set_pin <var-name> <new-value>
    # The version pins are quoted (set(VAR "x")); the SHA256 pins are not
    # (set(VAR hexhash)). Handle both forms.
    case "$2" in
        [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]\
[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]\
[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]\
[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]\
[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]\
[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]\
[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]\
[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;;
        *) check_ver "$1" "$2" ;;
    esac
    if grep -q "set($1 \"[^\"]*\")" "$CMAKELISTS"; then
        sed "s|set($1 \"[^\"]*\")|set($1 \"$2\")|" "$CMAKELISTS" > "$PIN_TMP" && mv "$PIN_TMP" "$CMAKELISTS"
        if ! grep -qF "set($1 \"$2\")" "$CMAKELISTS"; then
            echo "ERROR: pin $1 was not set to '$2'. Revert with: git checkout -- $CMAKELISTS" >&2
            exit 1
        fi
        echo "Set $1 to $2 (verified)"
    elif grep -qE "set\\($1 [^)]*\\)" "$CMAKELISTS"; then
        sed "s|set($1 [^)]*)|set($1 $2)|" "$CMAKELISTS" > "$PIN_TMP" && mv "$PIN_TMP" "$CMAKELISTS"
        if ! grep -qF "set($1 $2)" "$CMAKELISTS"; then
            echo "ERROR: pin $1 was not set to '$2'. Revert with: git checkout -- $CMAKELISTS" >&2
            exit 1
        fi
        echo "Set $1 to $2 (verified)"
    else
        echo "ERROR: pin $1 not found in $CMAKELISTS"
        exit 1
    fi
}

if [ "$SIMBODY_SET" -eq 0 ] && [ "$GEMMI_SET" -eq 0 ] && [ "$OPENMM_SET" -eq 0 ]; then
    echo "Nothing to update. Give at least one of --simbody, --gemmi, --openmm."
    usage
    exit 0
fi

# Extract the failing test names from a ctest run.
record_failing_tests() {
    # record_failing_tests <label> <build-dir>
    echo "== Test ($1) =="
    # ctest may fail here; that is expected and recorded, not fatal.
    set +e
    ctest --test-dir "$2" --output-on-failure >"$TEST_LOG" 2>&1
    CTEST_EXIT=$?
    set -e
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

# Figure out up front which versions actually change. If every requested
# version already matches the pin, there is nothing to do - do not re-hash
# anything and do not start the baseline build.
ANY_CHANGE=0
[ -n "$SIMBODY" ] && [ "$SIMBODY" != "$OLD_SIMBODY" ] && ANY_CHANGE=1
[ -n "$GEMMI" ] && [ "$GEMMI" != "$OLD_GEMMI" ] && ANY_CHANGE=1
[ -n "$OPENMM" ] && [ "$OPENMM" != "$OLD_OPENMM" ] && ANY_CHANGE=1
if [ "$ANY_CHANGE" -eq 0 ]; then
    echo "Nothing to update: all requested versions already match the pins."
    exit 0
fi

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

# Apply the NEW pins, but only for versions that actually change.
# The SHA256 pins are computed BEFORE any edit, so a failed download or
# hash leaves CMakeLists.txt completely unchanged.
compute_hash_or_die() {
    # compute_hash_or_die <label> <version-var> <new-version>
    echo "== Computing SHA256 for $1 $3 ==" >&2
    TARBALL_TMP="$(mktemp)"
    if ! HASH="$(compute_sha256 "$2" "$3" "$TARBALL_TMP")" || [ -z "$HASH" ]; then
        rm -f "$TARBALL_TMP"
        echo "ERROR: could not download or hash the $1 tarball for version $3. No pins were changed." >&2
        exit 1
    fi
    rm -f "$TARBALL_TMP"
    echo "SHA256($1 $3) = $HASH" >&2
    echo "$HASH"
}

NEW_SIMBODY_SHA="" ; NEW_GEMMI_SHA="" ; NEW_OPENMM_SHA=""
[ -n "$SIMBODY" ] && [ "$SIMBODY" != "$OLD_SIMBODY" ] && \
    NEW_SIMBODY_SHA="$(compute_hash_or_die Simbody MOLMODEL_SIMBODY_VERSION "$SIMBODY")"
[ -n "$GEMMI" ] && [ "$GEMMI" != "$OLD_GEMMI" ] && \
    NEW_GEMMI_SHA="$(compute_hash_or_die gemmi MOLMODEL_GEMMI_VERSION "$GEMMI")"
[ -n "$OPENMM" ] && [ "$OPENMM" != "$OLD_OPENMM" ] && \
    NEW_OPENMM_SHA="$(compute_hash_or_die OpenMM MOLMODEL_OPENMM_VERSION "$OPENMM")"

if [ -n "$SIMBODY" ] && [ "$SIMBODY" != "$OLD_SIMBODY" ]; then
    set_pin MOLMODEL_SIMBODY_VERSION "$SIMBODY"
fi
if [ -n "$GEMMI" ] && [ "$GEMMI" != "$OLD_GEMMI" ]; then
    set_pin MOLMODEL_GEMMI_VERSION "$GEMMI"
fi
if [ -n "$OPENMM" ] && [ "$OPENMM" != "$OLD_OPENMM" ]; then
    set_pin MOLMODEL_OPENMM_VERSION "$OPENMM"
fi
[ -n "$NEW_SIMBODY_SHA" ] && set_pin MOLMODEL_SIMBODY_SHA256 "$NEW_SIMBODY_SHA"
[ -n "$NEW_GEMMI_SHA" ] && set_pin MOLMODEL_GEMMI_SHA256 "$NEW_GEMMI_SHA"
[ -n "$NEW_OPENMM_SHA" ] && set_pin MOLMODEL_OPENMM_SHA256 "$NEW_OPENMM_SHA"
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
