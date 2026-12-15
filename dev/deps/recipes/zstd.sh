# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds zstd

# Only libtiff links it. Legacy (pre-0.8) frames never occur in a TIFF, so
# legacy decoding is off; the library and its multithreaded part are on.
build_zstd() {
  log "zstd $(pin zstd | cut -d' ' -f1): only libtiff links it"
  local src
  src="$(fetch zstd)"
  cmake_build zstd "$src/build/cmake" \
    -DZSTD_BUILD_SHARED=ON \
    -DZSTD_BUILD_STATIC=OFF \
    -DZSTD_BUILD_PROGRAMS=OFF \
    -DZSTD_BUILD_TESTS=OFF \
    -DZSTD_BUILD_CONTRIB=OFF \
    -DZSTD_LEGACY_SUPPORT=OFF \
    -DZSTD_MULTITHREAD_SUPPORT=ON
}