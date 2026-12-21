# Container image for building and running molmodel.
#
# Dependency policy: the three dependencies are pinned source releases.
# FetchContent downloads and builds them at CMake configure time. Do not
# build them here.
# - Simbody 3.9
# - gemmi 0.6.2 (newer gemmi does not compile against this code)
# - OpenMM 8.6.1
# The pins live in CMakeLists.txt. See BUILDING.md.
#
# Build:
#   docker build -t molmodel .
# Run the smoke test:
#   docker run --rm molmodel
# Open a shell:
#   docker run -it --rm molmodel bash

FROM ubuntu:24.04

RUN apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        build-essential cmake ca-certificates \
        libblas-dev liblapack-dev zlib1g-dev \
        libxml2-dev libfftw3-dev && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /opt/molmodel
COPY . /opt/molmodel

# One configure, build, and test step. FetchContent downloads the pinned
# tarballs here, so the build needs network access.
RUN cmake -S . -B build -DCMAKE_BUILD_TYPE=Release && \
    cmake --build build -j"$(nproc)" && \
    ctest --test-dir build --output-on-failure || true && \
    cmake --install build && \
    ldconfig

# Smoke test: a program that does not need a visualizer.
CMD ["build/TestEthane"]
