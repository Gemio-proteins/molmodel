# Building molmodel

This project builds with CMake. Three libraries (Simbody, gemmi, OpenMM) come
from pinned source releases. FetchContent downloads them at configure time.

## Prerequisites

You need these system packages:

- build-essential (compiler and make)
- cmake 3.21 or newer (needed for FetchContent, `ctest --test-dir`, and the fetched Simbody 3.9, which requires 3.21)
- libblas-dev, liblapack-dev
- zlib1g-dev

Note: OpenMM 8.6.1 bundles its own XML parser (irrxml) and FFT code
(pocketfft/vkfft), so no libxml2-dev or libfftw3-dev is needed.

The script `scripts/setup.sh` checks and installs these packages. Run a dry
run first. A dry run prints the system status and changes nothing:

```sh
scripts/setup.sh --dry-run
```

To install what is missing:

```sh
scripts/setup.sh
```

Do not install Simbody, gemmi, or OpenMM yourself. The build fetches them.

### Other systems

The setup script also detects dnf/yum, pacman, apk, and Homebrew (brew),
and maps the package names for each. Only the apt/Ubuntu path is tested;
on other systems the names are best effort. On macOS the compiler comes
with the Xcode command line tools and BLAS/LAPACK come with the system.

## Build and test

`scripts/setup.sh` does the whole job in one command: it installs the
missing system packages, then calls `scripts/rebuild.sh` to configure
and build molmodel. The first run
downloads the three pinned libraries over the network and builds them.
Later runs work offline. They reuse the copies in the build directory and
rebuild only what changed:

```sh
scripts/setup.sh
```

The build directory `build/` holds the libraries and the test binaries. To
run the test suite after a build:

```sh
ctest --test-dir build --output-on-failure
```

## Rebuild only

`scripts/rebuild.sh` brings an existing build up to date. It reconfigures
the build directory if needed (the configure step is cheap and
incremental), then builds all targets. It does not install packages and
does not run the tests. Use it when the packages are already in place and
you only want to compile your changes. It works from any directory:

```sh
scripts/rebuild.sh
```

Use `scripts/setup.sh` for the first build or when packages may be
missing. Use `scripts/rebuild.sh` for every later build.

When you change source files under `src/`, run `scripts/rebuild.sh`.
It rebuilds what changed. Then run the tests.

Or use the helper script for tests only. It configures, builds, and runs
the full test suite:

```sh
scripts/test.sh
```

The full test suite runs. A fresh build passes 35 of 37 tests. Two tests
fail for known pre-existing reasons:

- TestNoseHooverThermostat
- TestPdb

The command exits with a failure status. This is the expected result. Any
other failing test is a new problem. Report it.

A plain `cmake --install build` also installs the fetched dependency
artifacts (SimTK, gemmi, OpenMM) into the prefix. Use
`-DCMAKE_INSTALL_PREFIX` to choose a different location.

## Pinned dependency versions

| Library | Version | Pin |
| --- | --- | --- |
| Simbody | 3.9 | `Simbody-3.9.tar.gz` |
| gemmi | 0.6.2 | `v0.6.2.tar.gz` |
| OpenMM | 8.6.1 | `8.6.1.tar.gz` |

The versions are pinned for reproducible builds. Newer gemmi does not compile
against this code. The versions are set in one place in `CMakeLists.txt`.
Use `scripts/update_deps.sh` to change them. The script runs the tests
before and after the change. It compares the two sets of failing tests and
reports them. The update passes only if the set of failing tests after the
change is equal to, or a subset of, the set before the change.

## Docker and CI

- `Dockerfile` builds and installs the project in an ubuntu:24.04 image.
  The image build does not run the test suite. The smoke test is to run
  the container, which runs `TestEthane`:

  ```sh
  docker build -t molmodel .
  docker run --rm molmodel
  ```

  The full test suite runs in CI and with `scripts/test.sh`, not in the
  image build.
- `.github/workflows/build.yml` builds and tests on pushes to `master`
  and `dev`, on pull requests, and on manual workflow_dispatch runs from
  the Actions tab. It also runs the Docker smoke test.
