# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds libKML

# GDAL's LIBKML driver. On our minizip and uriparser, macOS's expat and zlib,
# and Boost's headers (build_boost_headers), configured as Homebrew does:
# CMake 4 needs the 3.5 policy floor, and the code is C++14. Every
# dependency is named, so libKML's CMakeLists never falls back to its
# ExternalProject downloads.
build_libkml() {
  log "libKML $(pin libkml | cut -d' ' -f1): on our minizip and uriparser"
  local src
  src="$(fetch libkml)"
  CMAKE_POLICY_VERSION_MINIMUM=3.5 cmake_build libkml "$src" \
    -DCMAKE_CXX_STANDARD=14 \
    -DBUILD_EXAMPLES=OFF \
    -DWITH_SWIG=OFF -DWITH_PYTHON=OFF -DWITH_JAVA=OFF \
    -DBoost_INCLUDE_DIR="$BOOST_HEADERS" \
    -DMINIZIP_INCLUDE_DIR="$DIST/include" \
    -DMINIZIP_LIBRARY="$DIST/lib/libminizip.dylib" \
    -DURIPARSER_INCLUDE_DIR="$DIST/include" \
    -DURIPARSER_LIBRARY="$DIST/lib/liburiparser.dylib"
  if grep -q "Performing download step" "$WORK/libkml-build.log"; then
    die "libKML fetched a dependency of its own (see $WORK/libkml-build.log)"
  fi
}
