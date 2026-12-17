# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds protobuf

# commo's TAK protocol messages: libprotobuf-lite at runtime, and protoc,
# which generates commo's C++ at build time (protoc never ships). Static and
# position-independent, like abseil (#401): libprotobuf-lite.a and
# utf8_range's archives link into libcommoncommo.dylib only. Against the
# dist's own abseil (protobuf_ABSL_PROVIDER=package), no zlib, no
# tests/conformance/examples.
build_protobuf() {
  log "protobuf $(pin protobuf | cut -d' ' -f1): libprotobuf-lite and protoc"
  local src
  src="$(fetch protobuf)"
  cmake_build protobuf "$src" \
    -DCMAKE_CXX_STANDARD=17 \
    -DBUILD_SHARED_LIBS=OFF \
    -Dprotobuf_BUILD_SHARED_LIBS=OFF \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -Dprotobuf_BUILD_TESTS=OFF \
    -Dprotobuf_BUILD_CONFORMANCE=OFF \
    -Dprotobuf_BUILD_EXAMPLES=OFF \
    -Dprotobuf_BUILD_LIBPROTOC=ON \
    -Dprotobuf_BUILD_PROTOC_BINARIES=ON \
    -Dprotobuf_INSTALL=ON \
    -Dprotobuf_WITH_ZLIB=OFF \
    -Dprotobuf_ABSL_PROVIDER=package \
    -Dprotobuf_LOCAL_DEPENDENCIES_ONLY=ON \
    -Dprotobuf_FORCE_FETCH_DEPENDENCIES=OFF
  [[ -f "$DIST/bin/protoc" ]] || die "protobuf installed no bin/protoc"
  local v want
  v="$("$DIST/bin/protoc" --version)"
  want="libprotoc $(pin protobuf | cut -d' ' -f1)"
  [[ "$v" == "$want" ]] || die "protoc reports $v, want $want"
}
