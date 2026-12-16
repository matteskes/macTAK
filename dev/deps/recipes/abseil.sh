# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds abseil

# protobuf's runtime. Shared like Homebrew's; commo links with
# -dead_strip_dylibs so only the abseil libraries it calls ship (owner,
# #386).
build_abseil() {
  log "abseil $(pin abseil | cut -d' ' -f1): protobuf's runtime"
  local src
  src="$(fetch abseil)"
  cmake_build abseil "$src" \
    -DCMAKE_CXX_STANDARD=17 \
    -DBUILD_SHARED_LIBS=ON \
    -DABSL_PROPAGATE_CXX_STD=ON \
    -DABSL_ENABLE_INSTALL=ON \
    -DABSL_BUILD_TESTING=OFF \
    -DABSL_BUILD_TEST_HELPERS=OFF
}
