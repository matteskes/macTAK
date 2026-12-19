# shellcheck shell=bash
# sourced by dev/deps/build-deps.sh: builds openssl

# OpenSSL 3.5 LTS, the one TLS stack in the process: commo, its static curl
# and ngtcp2 link it. Shared build, no apps/docs/tests; the legacy provider
# ships as ossl-modules/legacy.dylib, which is why the link check lets it
# (and libssl) link libcrypto.
build_openssl() {
  log "openssl $(pin openssl | cut -d' ' -f1): the one TLS stack in the process"
  local src
  src="$(fetch openssl)"
  (
    cd "$src" || exit
    # OpenSSL compiles with source-relative paths already, and records its
    # flags in libcrypto (OpenSSL_version): build-deps.sh's CPPFLAGS, which
    # names the build folder, stays out (#408)
    unset CPPFLAGS
    ./Configure darwin64-arm64-cc enable-ec_nistp_64_gcc_128 shared no-ssl3 no-ssl3-method no-zlib no-apps no-docs no-tests \
      --prefix="$DIST" --libdir=lib --openssldir=/var/empty/mactak-openssl \
      > "$WORK/openssl-configure.log" 2>&1 \
      || { tail -30 "$WORK/openssl-configure.log" >&2; die "openssl configure failed"; }
    # OpenSSL reads openssl.cnf from OPENSSLDIR and loads providers from
    # MODULESDIR at runtime, and a path inside the build folder
    # (/Users/runner/... on CI) is one any user of that name could create on
    # someone else's Mac; the app sets OPENSSL_MODULES itself
    # (CommsRuntime.swift). So the compiled-in search paths point at a
    # root-only directory that never exists, and install_sw runs without
    # MODULESDIR/ENGINESDIR so the files land under $DIST/lib/ossl-modules
    # and $DIST/lib/engines-3.
    make -j "$JOBS" build_sw MODULESDIR=/var/empty/mactak-openssl/ossl-modules ENGINESDIR=/var/empty/mactak-openssl/engines \
      > "$WORK/openssl-build.log" 2>&1 \
      || { tail -30 "$WORK/openssl-build.log" >&2; die "openssl build failed"; }
    make install_sw > /dev/null
  )
  # OpenSSL's dylibs carry absolute install names; make them @rpath like the
  # rest, and point their libcrypto links at @rpath too
  rpath_ids "$DIST/lib/libcrypto.3.dylib" "$DIST/lib/libssl.3.dylib"
  local lib
  for lib in "$DIST/lib/libssl.3.dylib" "$DIST"/lib/ossl-modules/*.dylib "$DIST"/lib/engines-3/*.dylib; do
    install_name_tool -change "$DIST/lib/libcrypto.3.dylib" @rpath/libcrypto.3.dylib "$lib"
  done
  # libssl finds libcrypto next to itself; legacy.dylib (one level down) too
  install_name_tool -add_rpath @loader_path "$DIST/lib/libssl.3.dylib" 2>/dev/null || true
  install_name_tool -add_rpath @loader_path/.. "$DIST/lib/ossl-modules/legacy.dylib" 2>/dev/null || true
  [[ -f "$DIST/lib/ossl-modules/legacy.dylib" ]] || die "openssl installed no ossl-modules/legacy.dylib"
  # the compiled-in MODULESDIR must be the root-only one, never the build
  # folder: a user of that name could plant providers there on someone else's
  # Mac
  local s
  s="$(strings "$DIST/lib/libcrypto.3.dylib")"
  grep -F -- "/var/empty/mactak-openssl/ossl-modules" <<<"$s" >/dev/null \
    || die "openssl's libcrypto has no compiled-in MODULESDIR"
  if grep -F -- "$DIST/lib/ossl-modules" <<<"$s" >/dev/null; then
    die "openssl's libcrypto still has the build folder as its MODULESDIR"
  fi
}
