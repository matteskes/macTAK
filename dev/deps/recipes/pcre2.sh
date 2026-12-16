# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds pcre2

# glib's regex engine. 8-bit only and no JIT: glib needs pcre2 to build
# GRegex, which neither libmdb nor the engine calls, so the smallest build that
# satisfies the link is the one to ship.
build_pcre2() {
  log "pcre2 $(pin pcre2 | cut -d' ' -f1): 8-bit, no JIT"
  local src
  src="$(fetch pcre2)"
  (
    cd "$src" || exit
    ./configure --prefix="$DIST" --disable-static --enable-pcre2-8 --disable-pcre2-16 \
      --disable-pcre2-32 --disable-jit --enable-unicode \
      > "$WORK/pcre2-configure.log" 2>&1 \
      || { tail -30 "$WORK/pcre2-configure.log" >&2; die "pcre2 configure failed"; }
    make -j "$JOBS" > "$WORK/pcre2-build.log" 2>&1 \
      || { tail -30 "$WORK/pcre2-build.log" >&2; die "pcre2 build failed"; }
    make install > /dev/null
  )
  # libtool records the absolute install path; make it @rpath like the rest
  rpath_ids "$DIST"/lib/libpcre2*.dylib
}