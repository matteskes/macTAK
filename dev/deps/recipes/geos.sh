# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds GEOS

# Built here so libspatialite, GDAL and the engine all share one GEOS, the way
# they share one sqlite. No geosop binary and no benchmarks: nothing runs them.
build_geos() {
  log "geos $(pin geos | cut -d' ' -f1): the engine's, GDAL's and SpatiaLite's geometry library"
  local src
  src="$(fetch geos)"
  cmake_build geos "$src" \
    -DBUILD_SHARED_LIBS=ON -DBUILD_BENCHMARKS=OFF -DBUILD_DOCUMENTATION=OFF -DBUILD_GEOSOP=OFF
}