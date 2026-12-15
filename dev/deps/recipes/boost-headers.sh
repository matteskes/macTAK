# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: unpacks Boost's headers for libKML

# libKML compiles against a few header-only Boost pieces. Nothing is built or
# installed, and no Boost file ships: BOOST_HEADERS is the directory holding
# boost/, for build_libkml.
build_boost_headers() {
  log "Boost $(pin boost-headers | cut -d' ' -f1): headers for libKML (nothing installed)"
  # shellcheck disable=SC2034  # read by build_libkml and build_gdal
  BOOST_HEADERS="$(fetch boost-headers)"
}
