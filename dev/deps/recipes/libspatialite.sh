# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds libspatialite against this PROJ

# Rebuilt only so it links this PROJ: Homebrew's links Homebrew's PROJ.
# Configured as Homebrew's formula is (geocallbacks, rttopo), but without
# libxml2: that is its XmlBLOB functions and its WFS client, whose HTTP calls
# libxml2 2.15 removed (Homebrew patches them out). The engine uses neither.
build_libspatialite() {
  log "libspatialite $(pin libspatialite | cut -d' ' -f1): against this PROJ"
  src="$(fetch libspatialite)"
  (
    cd "$src"
    # Our sqlite has no extension loading (recipes/sqlite.sh), so it doesn't
    # export sqlite3_enable_load_extension. libspatialite calls it in one
    # place: SqlProcExec's cloned connection turns extension loading on. Drop
    # that call; the clone gets the same (absent) extension loading as every
    # other connection. Not -DLOADABLE_EXTENSION, which would build the whole
    # library as a loadable extension, calling sqlite through an
    # sqlite3_api pointer nothing sets (dev/g1/NOTES.md §G1.42).
    sp=src/stored_procedures/stored_procedures.c
    [[ "$(grep -c 'sqlite3_enable_load_extension (handle, 1);' "$sp")" == 1 ]] \
      || { echo "libspatialite: the sqlite3_enable_load_extension call moved; recheck $sp" >&2; exit 1; }
    sed -i '' 's|sqlite3_enable_load_extension (handle, 1);|/* macTAK: no extension loading */|' "$sp"
    export PKG_CONFIG_PATH="$DIST/lib/pkgconfig"
    export CPPFLAGS="$PREFIX_MAP -I$DIST/include"
    export LDFLAGS="-L$DIST/lib -Wl,-rpath,@loader_path"
    ./configure --prefix="$DIST" --disable-static --disable-examples \
      --enable-geocallbacks --enable-rttopo=yes --disable-libxml2 \
      --with-geosconfig="$DIST/bin/geos-config" \
      > "$WORK/spatialite-configure.log" 2>&1 || { tail -30 "$WORK/spatialite-configure.log" >&2; exit 1; }
    make -j "$JOBS" > "$WORK/spatialite-build.log" 2>&1 || { tail -30 "$WORK/spatialite-build.log" >&2; exit 1; }
    make install > /dev/null
  ) || die "libspatialite build failed (logs in $WORK)"
  # libtool records the absolute install path; make it @rpath like the rest
  rpath_ids "$DIST"/lib/libspatialite*.dylib "$DIST"/lib/mod_spatialite*.dylib
}
