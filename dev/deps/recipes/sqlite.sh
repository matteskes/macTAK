# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds SQLite

# Only what macTAK uses (owner's decision on #386): the R-tree (GeoPackage and
# SpatiaLite spatial indexes, the engine's GeoPackage reader) and column
# metadata (GDAL's GeoPackage driver). API armor is a safety check, not a
# feature. No FTS3/4/5, Geopoly, session, JSON, math functions or extension
# loading: the engine, GDAL and PROJ use none of them, and libspatialite does
# not call the one load-extension entry point either (recipes/libspatialite.sh
# patches it out), so it links without them too.
build_sqlite() {
  log "sqlite $(pin sqlite | cut -d' ' -f1): R-tree and column metadata only"
  local src
  src="$(fetch sqlite)"
  (
    cd "$src"
    CPPFLAGS="$PREFIX_MAP -DSQLITE_ENABLE_API_ARMOR=1" ./configure --prefix="$DIST" \
      --disable-static --disable-static-shell --disable-readline \
      --disable-load-extension --disable-math --disable-json \
      --rtree --column-metadata \
      > "$WORK/sqlite-configure.log" 2>&1 || { tail -30 "$WORK/sqlite-configure.log" >&2; exit 1; }
    make -j "$JOBS" > "$WORK/sqlite-build.log" 2>&1 || { tail -30 "$WORK/sqlite-build.log" >&2; exit 1; }
    make install > /dev/null
  ) || die "sqlite build failed (logs in $WORK)"
  # libtool records the absolute install path; make it @rpath like the rest
  rpath_ids "$DIST"/lib/libsqlite3*.dylib
  # the shell is a build tool for PROJ (proj.db) and is never shipped, but it
  # has to find the library it was built against
  install_name_tool -add_rpath @loader_path/../lib "$DIST/bin/sqlite3" 2>/dev/null || true
}