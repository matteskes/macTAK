# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds librttopo against this GEOS

# libspatialite's topology library (--enable-rttopo). Rebuilt only so it links
# this GEOS, like libspatialite is rebuilt for this PROJ.
build_librttopo() {
  log "librttopo $(pin librttopo | cut -d' ' -f1): SpatiaLite's topology library, on this GEOS"
  local src
  src="$(fetch librttopo)"
  (
    cd "$src"
    export CPPFLAGS="$PREFIX_MAP -I$DIST/include" LDFLAGS="-L$DIST/lib -Wl,-rpath,@loader_path"
    ./configure --prefix="$DIST" --disable-static \
      --with-geosconfig="$DIST/bin/geos-config" \
      > "$WORK/librttopo-configure.log" 2>&1 || { tail -30 "$WORK/librttopo-configure.log" >&2; exit 1; }
    make -j "$JOBS" > "$WORK/librttopo-build.log" 2>&1 || { tail -30 "$WORK/librttopo-build.log" >&2; exit 1; }
    make install > /dev/null
  ) || die "librttopo build failed (logs in $WORK)"
  # libtool records the absolute install path; make it @rpath like the rest
  rpath_ids "$DIST"/lib/librttopo*.dylib
}