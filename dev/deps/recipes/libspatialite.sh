# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds libspatialite against this PROJ

# Rebuilt only so it links this PROJ: Homebrew's links Homebrew's PROJ.
# Configured as Homebrew's formula is (geocallbacks, rttopo), but without
# libxml2: that is its XmlBLOB functions and its WFS client, whose HTTP calls
# libxml2 2.15 removed (Homebrew patches them out). The engine uses neither.
# Include paths are per package: a blanket $HB/include would put Homebrew's
# installed spatialite headers ahead of these.
build_libspatialite() {
  log "libspatialite $(pin libspatialite | cut -d' ' -f1): against this PROJ"
  src="$(fetch libspatialite)"
  (
    cd "$src"
    export PKG_CONFIG_PATH="$DIST/lib/pkgconfig:$HB/opt/librttopo/lib/pkgconfig:$SQLITE/lib/pkgconfig"
    export CPPFLAGS="-I$DIST/include -I$SQLITE/include -I$HB/opt/librttopo/include -I$HB/opt/geos/include"
    export LDFLAGS="-L$DIST/lib -L$SQLITE/lib -L$HB/opt/librttopo/lib -L$HB/opt/geos/lib -Wl,-rpath,@loader_path"
    ./configure --prefix="$DIST" --disable-static --disable-examples \
      --enable-geocallbacks --enable-rttopo=yes --disable-libxml2 \
      --with-geosconfig="$HB/opt/geos/bin/geos-config" \
      > "$WORK/spatialite-configure.log" 2>&1 || { tail -30 "$WORK/spatialite-configure.log" >&2; exit 1; }
    make -j "$JOBS" > "$WORK/spatialite-build.log" 2>&1 || { tail -30 "$WORK/spatialite-build.log" >&2; exit 1; }
    make install > /dev/null
  ) || die "libspatialite build failed (logs in $WORK)"
  # libtool records the absolute install path; make it @rpath like the rest
  rpath_ids "$DIST"/lib/libspatialite*.dylib "$DIST"/lib/mod_spatialite*.dylib
}
