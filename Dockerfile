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

# Configure, build, and install. FetchContent downloads the pinned tarballs
# here, so the build needs network access. The image build does not run the
# full test suite; two tests fail for known pre-existing reasons, so a full
# ctest here would make the image unbuildable. CI and scripts/test.sh run
# the full suite.
RUN cmake -S . -B build -DCMAKE_BUILD_TYPE=Release && \
    cmake --build build -j"$(nproc)" && \
    cmake --install build && \
    ldconfig

# Smoke test: running the container runs TestEthane, a program that does
# not need a visualizer and passes.
CMD ["build/TestEthane"]
