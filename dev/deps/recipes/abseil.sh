# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds abseil

# protobuf's runtime. Static and position-independent (#401): protobuf-lite
# and abseil link into libcommoncommo.dylib, their one consumer, so one copy
# of abseil's process-wide state (logging, synchronisation) is in the
# process and no abseil dylib ships.
build_abseil() {
  log "abseil $(pin abseil | cut -d' ' -f1): protobuf's runtime"
  local src
  src="$(fetch abseil)"
  cmake_build abseil "$src" \
    -DCMAKE_CXX_STANDARD=17 \
    -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DABSL_PROPAGATE_CXX_STD=ON \
    -DABSL_ENABLE_INSTALL=ON \
    -DABSL_BUILD_TESTING=OFF \
    -DABSL_BUILD_TEST_HELPERS=OFF
}
