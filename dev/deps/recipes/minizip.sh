# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds minizip (zlib's contrib/minizip)

# libKML and libspatialite read zip archives (KMZ) through it, and the engine
# links it directly. On macOS's own libz, as Homebrew's minizip is; through
# the CMake wrapper in dev/deps/minizip, since no autotools are installed.
build_minizip() {
  log "minizip $(pin minizip | cut -d' ' -f1): zlib's contrib/minizip, on macOS's libz"
  local src
  src="$(fetch minizip)"
  cmake_build minizip "$HERE/minizip" \
    -DMINIZIP_SRC="$src/contrib/minizip" \
    -DMINIZIP_ZLIB_VERSION="$(pin minizip | cut -d' ' -f1)"
}
