# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds GDAL with the allowlisted drivers only

# Only the drivers mactak_gdal.cpp's allowlist names, with no network code.
# Some drivers come with others from the same source: SQLite (GPKG needs
# it), COG (GTiff), BIGGIF (GIF), RPFTOC and ECRGTOC (NITF), and GeoJSONSeq,
# ESRIJSON and TopoJSON (GeoJSON). keepOffline() skips them all at runtime.
# VRT always builds and registers (GDAL uses it internally, and 3.13's CMake
# defines FRMT_vrt even with GDAL_ENABLE_DRIVER_VRT=OFF); it is skipped at
# runtime like the rest. dev/deps/check-gdal-drivers.sh fails on any other
# driver. libKML's public headers include Boost's: the LIBKML driver
# compiles against the headers build_boost_headers unpacked.
build_gdal() {
  log "GDAL $(pin gdal | cut -d' ' -f1): the allowlisted drivers only, no curl"
  src="$(fetch gdal)"
  cmake -S "$src" -B "$WORK/gdal" "${CMAKE_COMMON[@]}" \
    -DCMAKE_INSTALL_PREFIX="$(neutral gdal)" \
    -DGDAL_USE_EXTERNAL_LIBS=OFF \
    -DGDAL_USE_INTERNAL_LIBS=ON \
    -DGDAL_USE_SQLITE3=ON \
    -DGDAL_USE_GEOS=ON \
    -DGEOS_DIR="$DIST/lib/cmake/GEOS" \
    -DGDAL_USE_OPENJPEG=ON \
    -DOPENJPEG_INCLUDE_DIR="$DIST/include/openjpeg-2.5" \
    -DOPENJPEG_LIBRARY="$DIST/lib/libopenjp2.dylib" \
    -DGDAL_USE_LIBKML=ON \
    -DCMAKE_CXX_FLAGS="$PREFIX_MAP -isystem $BOOST_HEADERS" \
    -DGDAL_USE_EXPAT=ON \
    -DGDAL_USE_ICONV=ON \
    -DGDAL_BUILD_OPTIONAL_DRIVERS=OFF \
    -DOGR_BUILD_OPTIONAL_DRIVERS=OFF \
    -DGDAL_ENABLE_DRIVER_GTIFF=ON \
    -DGDAL_ENABLE_DRIVER_NITF=ON \
    -DGDAL_ENABLE_DRIVER_DTED=ON \
    -DGDAL_ENABLE_DRIVER_SRTMHGT=ON \
    -DGDAL_ENABLE_DRIVER_JP2OPENJPEG=ON \
    -DGDAL_ENABLE_DRIVER_PNG=ON \
    -DGDAL_ENABLE_DRIVER_JPEG=ON \
    -DGDAL_ENABLE_DRIVER_GIF=ON \
    -DOGR_ENABLE_DRIVER_GEOJSON=ON \
    -DOGR_ENABLE_DRIVER_SQLITE=ON \
    -DOGR_ENABLE_DRIVER_GPKG=ON \
    -DOGR_ENABLE_DRIVER_KML=ON \
    -DOGR_ENABLE_DRIVER_LIBKML=ON \
    -DOGR_ENABLE_DRIVER_SHAPE=ON \
    -DOGR_ENABLE_DRIVER_GPX=ON \
    -DOGR_ENABLE_DRIVER_GML=ON \
    -DENABLE_GNM=OFF \
    -DBUILD_APPS=OFF \
    -DBUILD_PYTHON_BINDINGS=OFF \
    -DBUILD_JAVA_BINDINGS=OFF \
    -DBUILD_CSHARP_BINDINGS=OFF \
    > "$WORK/gdal-configure.log" 2>&1 || { tail -40 "$WORK/gdal-configure.log" >&2; die "GDAL configure failed"; }
  cmake --build "$WORK/gdal" -j "$JOBS" > "$WORK/gdal-build.log" 2>&1 \
    || { tail -40 "$WORK/gdal-build.log" >&2; die "GDAL build failed"; }
  # configured on the neutral prefix, so GDAL's compiled-in data, plugin and
  # gdalrc folders lead nowhere (#408); installed into dist
  cmake --install "$WORK/gdal" --prefix "$DIST" > /dev/null
  undo_neutral gdal
}
