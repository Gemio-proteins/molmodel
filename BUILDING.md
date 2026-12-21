# Building molmodel

This project builds with CMake. Three libraries (Simbody, gemmi, OpenMM) come
from pinned source releases. FetchContent downloads them at configure time.

## Prerequisites

You need these system packages:

- build-essential (compiler and make)
- cmake 3.16 or newer
- libblas-dev, liblapack-dev
- zlib1g-dev
- libxml2-dev, libfftw3-dev (OpenMM needs LibXml2 and FFTW)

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

## Configure, build, and test

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j$(nproc)
ctest --test-dir build --output-on-failure
```

Or use the helper script. It configures, builds, and runs the tests:

```sh
scripts/test.sh
```

## Pinned dependency versions

| Library | Version | Pin |
| --- | --- | --- |
| Simbody | 3.9 | `Simbody-3.9.tar.gz` |
| gemmi | 0.6.2 | `v0.6.2.tar.gz` |
| OpenMM | 8.6.1 | `8.6.1.tar.gz` |

The versions are pinned for reproducible builds. Newer gemmi does not compile
against this code. The versions are set in one place in `CMakeLists.txt`.
Use `scripts/update_deps.sh` to change them. The script edits the pins,
rebuilds, and reruns the tests.

## Docker and CI

- `Dockerfile` builds the project in an ubuntu:24.04 image.
- `.github/workflows/build.yml` builds and tests on every push and pull
  request.
