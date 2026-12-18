#!/usr/bin/env bash
#
# G1.2 — deterministic macOS arm64 build of commoncommo (the CoT comms stack).
#
# Reproduces the comms layer atak-headless runs on, without touching the
# evidence tree:
#   src/commoncommo → dev/g1/build-commo/commo (throwaway copy)
#   + dev/g1/patches/commo/*.patch (-p1, relative to the copy root; separate
#     from dev/g1/patches/*.patch, which are -p3 ENGINE patches — keep it so)
#   + build-commo/shim: a takthirdparty-style layout made of dev/deps/dist
#     (OpenSSL 3, libxml2, protobuf + abseil, built from pinned source, #386:
#     include/libxml2, include/openssl, include/google, include/absl,
#     microhttpd.h, lib/*)
#   + ngtcp2 (dev/g1/fetch-ngtcp2.sh: its ossl backend over OpenSSL 3
#     (dev/deps), static) — 5.5 compiles commo's QUIC unconditionally
#   → libcommoncommo.dylib   (core/impl Makefile; protobuf objects
#                             precompiled -std=c++17 because protoc ≥27
#                             no longer emits C++11)
#   → libcommoncommojni.dylib (jni/native Makefile TARGET=macos; classes and
#                             javac -h headers are seeded first, so the
#                             Makefile's ant hook never fires)
#   → jcommoncommo.jar       (com.atakmap.commoncommo API classes)
#   → include/commo/*.h      (the public headers, patched: the app's shim
#                             compiles against them)
#   staged in dev/g1/native-dist/ with @rpath install names; the JNI library
#   finds the core through its @loader_path rpath, and so can a Swift binary
#   or an app bundle with its own rpath (issue #152)
#   (+ ad-hoc codesign — install_name_tool invalidates the linker signature
#   and arm64 refuses unsigned dylibs).
#
# Canaries: dlopen, Java_com_atakmap_commoncommo exports, one OpenSSL runtime
# with ngtcp2 linked in statically, and a JVM load that constructs + shuts
# down a real Commo instance (no server needed). The live CoT round-trip
# lives in dev/g1/headless/run.sh, QUIC in dev/g1/headless/test/quic.sh.
#
# Everything lands under g1/build-commo (wiped each run). A clean build is
# well under a minute at -j$(hw.ncpu), plus ngtcp2 once.
set -euo pipefail

export MACOSX_DEPLOYMENT_TARGET=27.0   # the supported floor (as dev/deps/build-deps.sh)

DEV="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # <repo>/dev — this script lives at dev/g1/
ROOT="$(cd "$DEV/.." && pwd)"                             # <repo>
G1="$DEV/g1"
WORK="$G1/build-commo"
OUT="$G1/native-dist"
COMMOSRC="$ROOT/src/commoncommo"
NGTCP2="$G1/build-ngtcp2/prefix"
CURL="$G1/build-curl/prefix"
MHD="$G1/build-microhttpd/prefix"
JOBS="$(sysctl -n hw.ncpu)"
DEPS="${MACTAK_DEPS_DIST:-$ROOT/dev/deps/dist}"

log() { printf '\n[g1-commo] %s\n' "$*"; }
die() { printf '\n[g1-commo] FATAL: %s\n' "$*" >&2; exit 1; }

# Minimal EXIT trap: on failure, report context; always, kill any lingering
# background job and sweep the throwaway build tree if we created it.
_rc=0
trap '_rc=$?; if (( _rc != 0 )); then
        printf "[g1-commo] build FAILED (exit %s) at line %s — inspect %s if present\n" "$_rc" "${LINENO:-?}" "$WORK" >&2
      fi
      # Only our own background jobs: `kill -- -$$` signalled the whole
      # process group, and when run from a terminal this script LEADS its
      # group — it SIGTERMed itself, exiting 143 after a successful build
      # and skipping the rest of this trap (failure cleanup).
      { kill $(jobs -p) 2>/dev/null || true; }
      if [[ -n "${WORK:-}" && -d "$WORK" && _rc -ne 0 ]]; then
        rm -rf "$WORK"
      fi' EXIT

# --- preflight -----------------------------------------------------------
[[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]] \
  || die "requires macOS arm64 (got $(uname -s) $(uname -m))"
for t in make clang++ patch python3 rsync git codesign; do
  command -v "$t" >/dev/null 2>&1 || die "missing tool: $t"
done
python3 -I "$DEV/deps/brew-pins.py" pkgconf \
  || die "Homebrew drifted from Brewfile.lock.json (above)"
# shellcheck source=SCRIPTDIR/../jdk.sh
source "$DEV/jdk.sh"
JDK="$(mactak_jdk_home 21 || true)"
[[ -n "$JDK" ]] || die "JDK 21 required (dev/jdk.sh)"

# dev/deps' pinned-source dist (OpenSSL 3, libxml2, protobuf + protoc,
# nlohmann-json) — skipped when dist is already current (#386)
bash "$DEV/deps/build-deps.sh"
for f in bin/protoc lib/libssl.dylib lib/libxml2.dylib lib/libprotobuf-lite.a; do
  [[ -e "$DEPS/$f" ]] \
    || die "missing $DEPS/$f — run dev/deps/build-deps.sh"
done
PROTOC="$DEPS/bin/protoc"
[[ -d "$COMMOSRC/core/impl" ]] \
  || die "commoncommo tree missing at $COMMOSRC — populate src/ per CONTRIBUTING.md (Setup)"

log "preflight ok (root=$ROOT, -j$JOBS)"

log "ngtcp2 (QUIC) against OpenSSL 3 (dev/deps)"
bash "$G1/fetch-ngtcp2.sh"

log "curl against OpenSSL 3 (dev/deps, static; issue #157)"
bash "$G1/fetch-curl.sh"

log "libmicrohttpd without HTTPS (static; no GnuTLS)"
bash "$G1/fetch-microhttpd.sh"

# --- work tree -----------------------------------------------------------
rm -rf "$WORK"
mkdir -p "$WORK/shim" "$WORK/canary" "$OUT"

log "copying commoncommo tree → $WORK/commo"
rsync -a --exclude .git "$COMMOSRC/" "$WORK/commo/"

for p in "$G1"/patches/commo/*.patch; do
  [[ -e "$p" ]] || continue
  patch --forward --silent --fuzz=0 -p1 -d "$WORK/commo" < "$p" || die "patch failed: $(basename "$p")"
  log "  applied $(basename "$p")"
done

# --- thirdparty shim (takthirdparty layout over dev/deps/dist) ------------
log "linking dev/deps/dist into takthirdparty-style shim"
mkdir -p "$WORK/shim/include" "$WORK/shim/PGSC_Utils/include" "$WORK/shim/lib"
ln -sfn "$DEPS/include/libxml2"                         "$WORK/shim/include/libxml2"
ln -sfn "$DEPS/include/openssl"                         "$WORK/shim/include/openssl"
ln -sfn "$DEPS/include/google"                          "$WORK/shim/include/google"
ln -sfn "$DEPS/include/absl"                            "$WORK/shim/include/absl"
# protobuf's parse_context.h includes "utf8_validity.h" from the top level
ln -sf  "$DEPS/include/utf8_validity.h"                 "$WORK/shim/include/"
ln -sf  "$DEPS/include/utf8_range.h"                    "$WORK/shim/include/"
# libmicrohttpd, static and without HTTPS (fetch-microhttpd.sh): Homebrew's
# links GnuTLS, a second TLS stack commo's plain-HTTP web server never uses
ln -sf  "$MHD/include/microhttpd.h"                     "$WORK/shim/include/microhttpd.h"
ln -sf  "$DEPS/lib/libxml2.dylib"                       "$WORK/shim/lib/"
ln -sf  "$DEPS/lib/libssl.dylib"                        "$WORK/shim/lib/"
ln -sf  "$DEPS/lib/libcrypto.dylib"                     "$WORK/shim/lib/"
ln -sf  "$MHD/lib/libmicrohttpd.a"                     "$WORK/shim/lib/"
# protobuf-lite is static (#401): it, abseil and utf8_range link into
# libcommoncommo only. The JNI library's link names it too, but resolves no
# symbol from it, so no second copy lands there (checked below).
ln -sf  "$DEPS/lib/libprotobuf-lite.a"                  "$WORK/shim/lib/"
# ngtcp2's static archives land in the shim's lib dir, the one dir the link
# line searches, so nothing outside dev/deps/dist ends up linked
ln -sfn "$NGTCP2/include/ngtcp2" "$WORK/shim/include/ngtcp2"
ln -sf  "$NGTCP2"/lib/libngtcp2*.a "$WORK/shim/lib/"
# curl, static on dev/deps' OpenSSL 3 (fetch-curl.sh): commo edits curl's
# SSL_CTX with its own OpenSSL calls, so curl's TLS library must be commo's.
# Neither Apple's libcurl (LibreSSL) nor Homebrew's (openssl@4) is (#157).
ln -sfn "$CURL/include/curl" "$WORK/shim/include/curl"
ln -sf  "$CURL/lib/libcurl.a" "$WORK/shim/lib/"
# The JNI Makefile links $(CURL_CONF) --libs. Give it nothing: its one curl
# call (curl_global_init, in initThirdpartyNativeLibraries) must reach the
# core's copy, which libcommoncommo exports, not a second curl of its own.
mkdir -p "$WORK/shim/bin"
printf '#!/bin/sh\n# build-commo.sh: the JNI library takes curl from libcommoncommo\nexit 0\n' \
  > "$WORK/shim/bin/curl-config"
chmod +x "$WORK/shim/bin/curl-config"
CURL_CONF="$WORK/shim/bin/curl-config"

# --- protobuf codegen + objects ------------------------------------------
# New protoc emits code that no longer compiles as C++11; the 2016 core
# stays C++11, so the pb objects are precompiled here and make picks them
# up (newer than their .pb.cc/.pb.h, its implicit rule never fires).
log "generating protobuf C++ (dev/deps protoc)"
make -C "$WORK/commo/core/impl" protogen \
  TAKTHIRDPARTYDIR="$WORK/shim" PROTOC="$PROTOC"
for cc in "$WORK"/commo/core/impl/protobuf/*.pb.cc; do
  clang++ -c -std=c++17 -g -O2 -fPIC -ffile-prefix-map="$WORK=/mactak-commo" \
    -I"$WORK/commo/core/impl/protobuf" -I"$WORK/shim/include" \
    -o "${cc%.cc}.o" "$cc"
done
log "  protobuf objects precompiled (-std=c++17)"

# --- core library ---------------------------------------------------------
log "building libcommoncommo (core/impl, -j$JOBS)"
# Command-line CXXFLAGS replaces the Makefile's -Werror chain wholesale;
# everything the Makefile would have added is restated here (shim paths
# stand in for takthirdparty). curl/absl/utf8 are linked explicitly because
# the 2016 link line never lists them. abseil is a set of static archives
# (#401): naming them all costs nothing, as ld64 takes from an archive only
# the members that resolve a symbol, and finds them in any order.
# -dead_strip_dylibs still drops any dylib that resolved no symbol.
# -ffile-prefix-map: __FILE__ relative to the build folder, not this Mac's path (#408).
ABSL_LIBS=""
for f in "$DEPS/lib"/libabsl_*.a; do
  [[ -e "$f" ]] || continue
  base="${f##*/}"        # libabsl_x.a
  base="${base#lib}"     # absl_x.a
  base="${base%.a}"      # absl_x
  ABSL_LIBS+=" -l$base"
done
CORE_CXXFLAGS="-g -O2 -fPIC -ffile-prefix-map=$WORK=/mactak-commo -std=c++17 -Wall -fstack-protector-all \
 -D__STDC_FORMAT_MACROS -DCURL_STATICLIB \
 -I../include -I$WORK/shim/include/libxml2 -I$WORK/shim/include \
 -Wl,-rpath,$DEPS/lib -Wl,-dead_strip_dylibs \
 -L$WORK/shim/lib \
 -lcurl -lz -framework CoreFoundation -framework CoreServices -framework SystemConfiguration \
 -L$DEPS/lib $ABSL_LIBS -lutf8_validity -lutf8_range \
 -Wno-deprecated-declarations -Wno-deprecated \
 -Wno-unused-command-line-argument \
 -Wno-unused-variable -Wno-unused-parameter -Wno-unused-but-set-variable \
 -Wno-sign-compare"
make -C "$WORK/commo/core/impl" -j"$JOBS" all \
  TAKTHIRDPARTYDIR="$WORK/shim" PROTOC="$PROTOC" CXXFLAGS="$CORE_CXXFLAGS"

# --- Java API (seeded classes + headers so the Makefile's ant hook never fires)
log "compiling com.atakmap.commoncommo API + JNI headers (javac -h)"
mkdir -p "$WORK/commo/jni/classes"
# Only the public API package; InternalNativeInitializer is the ant-selected
# alternative to ExternalNativeInitializer (both declare NativeInitializer) —
# atak-headless loads the dylibs itself, which is what the External variant
# is for. commoncommotest is a desktop test harness, not part of the API.
find "$WORK/commo/jni/com/atakmap/commoncommo" -maxdepth 1 -name '*.java' \
  ! -name 'InternalNativeInitializer.java' > "$WORK/java-srcs.txt"
# -h writes the headers the Makefile's usejavacheaders branch copies from
# jni/native/headers (javah is gone since JDK 10)
"$JDK/bin/javac" -d "$WORK/commo/jni/classes" -h "$WORK/commo/jni/native/headers" \
  @"$WORK/java-srcs.txt"
# Fresh-mtime .class files sit next to the .java sources; make's %.class
# rule (which shells out to ant) is satisfied and never runs.
cp -R "$WORK/commo/jni/classes/com" "$WORK/commo/jni/"

# --- JNI glue --------------------------------------------------------------
log "building libcommoncommojni (jni/native TARGET=macos)"
# macTAK shim: OpenSSL 3 legacy provider loader for RC2-40 data-package PKCS#12
# (the Makefile compiles every *.cpp in jni/native and links libcrypto).
cp "$G1/jni-extra/mactak_ssl.cpp" "$WORK/commo/jni/native/"
JNI_CXXFLAGS="-g -O2 -fPIC -ffile-prefix-map=$WORK=/mactak-commo -std=c++17 -Wall -Wno-unused \
 -D__STDC_LIMIT_MACROS -DCURL_STATICLIB -fstack-protector-all \
 -I$WORK/commo/core/include -I$WORK/shim/include \
 -I$WORK/shim/PGSC_Utils/include \
 -I$JDK/include -I$JDK/include/darwin -I$WORK/shim/include/libxml2 \
 -Wno-deprecated-declarations"
# javaversion=usejavacheaders: the Makefile otherwise asks ant, and without
# ant (or with a JDK that has no javah) its javah branch fails; this branch
# takes the javac -h headers seeded above. dist's OpenSSL and libxml2
# carry @rpath install names, so the link adds an rpath to
# dist (the app bundle replaces it, dev/deps/stage-runtime.py, #152), with
# header room for the install-name edits below: install_name_tool can't
# add a load command to an unpadded dylib.
make -C "$WORK/commo/jni/native" -j"$JOBS" all TARGET=macos \
  JAVA_HOME="$JDK" TAKTHIRDPARTYDIR="$WORK/shim" CURL_CONF="$CURL_CONF" \
  CXXFLAGS="$JNI_CXXFLAGS" javaversion=usejavacheaders \
  LINK_FLAGS="-shared -Wl,-rpath,$DEPS/lib -Wl,-headerpad_max_install_names"

# --- Java jar --------------------------------------------------------------
log "packing jcommoncommo.jar"
"$JDK/bin/jar" cf "$OUT/jcommoncommo.jar" -C "$WORK/commo/jni/classes" com

# --- stage + wire @rpath ----------------------------------------------------
log "staging → $OUT (install_name wiring + ad-hoc codesign)"
cp "$WORK/commo/core/impl/libcommoncommo.so" "$OUT/libcommoncommo.dylib"
cp "$WORK/commo/jni/native/libcommoncommojni.dylib" "$OUT/"
CORE_ID="$(otool -D "$OUT/libcommoncommo.dylib" | sed -n 2p | sed 's/^[[:space:]]*//')"
# @rpath, not @loader_path: @loader_path suits only the JNI library beside
# the core, and made the Swift package restage it (#152, G3 trap 2)
install_name_tool -id "@rpath/libcommoncommo.dylib" "$OUT/libcommoncommo.dylib"
install_name_tool -id "@rpath/libcommoncommojni.dylib" \
  -change "$CORE_ID" "@rpath/libcommoncommo.dylib" \
  "$OUT/libcommoncommojni.dylib"
install_name_tool -add_rpath "@loader_path" "$OUT/libcommoncommojni.dylib"
codesign --force --sign - "$OUT/libcommoncommo.dylib" "$OUT/libcommoncommojni.dylib"
# commo's public headers as patched, beside the library they describe: the
# app's shim compiles against these, not src/'s unpatched copy, which lacks
# the patches' API (0012's overloads, 0013's tlsfloor.h; G1.35 trap 1)
rm -rf "$OUT/include/commo"
mkdir -p "$OUT/include/commo"
cp "$WORK/commo/core/include/"*.h "$OUT/include/commo/"

# --- canaries ---------------------------------------------------------------
log "canary 1/4: dlopen (jni pulls core via @rpath, its rpath @loader_path)"
python3 - "$OUT/libcommoncommojni.dylib" <<'PY'
import ctypes, sys
ctypes.CDLL(sys.argv[1])
print("[g1-commo] dlopen OK:", sys.argv[1])
PY

log "canary 2/4: JNI exports"
nm -gU "$OUT/libcommoncommojni.dylib" | grep 'Java_com_atakmap_commoncommo' >/dev/null \
  || die "libcommoncommojni.dylib is missing the commoncommo JNI exports"
nm -gU "$OUT/libcommoncommojni.dylib" | grep 'Java_mactak_headless_NativeSsl_loadLegacyProvider' >/dev/null \
  || die "libcommoncommojni.dylib is missing the macTAK OpenSSL legacy-provider shim (dev/g1/jni-extra)"
# One OpenSSL runtime per process: the shim's -L dir is searched first and
# dist carries the only libcrypto, so both dylibs must show libcrypto as a
# @rpath load (dist's install name), or the legacy provider the shim loads
# lands in a libcrypto commo never calls.
for lib in libcommoncommo libcommoncommojni; do
  otool -L "$OUT/$lib.dylib" | grep '@rpath/libcrypto.3.dylib' >/dev/null \
    || die "$lib.dylib does not link dev/deps' libcrypto: $(otool -L "$OUT/$lib.dylib" | grep -i crypto | tr -s ' ')"
done

log "canary 3/4: no second OpenSSL or TLS library; ngtcp2 and curl static on OpenSSL 3 (dev/deps)"
for lib in libcommoncommo libcommoncommojni; do
  linkage="$(otool -L "$OUT/$lib.dylib")"
  if grep -Eq 'openssl@4|libngtcp2' <<<"$linkage"; then
    die "$lib.dylib links a second OpenSSL or a shared ngtcp2: $(grep -E 'openssl|ngtcp2' <<<"$linkage" | tr -s ' ')"
  fi
  # nothing from Homebrew's prefix may end up linked: the TLS stack is
  # dev/deps/dist's, and a stray brew dylib brings a second OpenSSL runtime
  if grep -q '/opt/homebrew/' <<<"$linkage"; then
    die "$lib.dylib links a Homebrew library: $(grep '/opt/homebrew/' <<<"$linkage" | tr -s ' ')"
  fi
  # any shared libcurl brings its own TLS library: Apple's is LibreSSL,
  # Homebrew's openssl@4, and commo's SSL_CTX callbacks crash on both (#157)
  if grep -q 'libcurl' <<<"$linkage"; then
    die "$lib.dylib links a shared libcurl: $(grep libcurl <<<"$linkage" | tr -s ' ')"
  fi
done
# capture, then grep: grep -q at a pipe's end under pipefail (g55 trap 3)
exports="$(nm -gU "$OUT/libcommoncommo.dylib")"
grep -q '_ngtcp2_crypto_ossl_configure_client_session' <<<"$exports" \
  || die "libcommoncommo.dylib does not carry ngtcp2's ossl backend"
grep -q '_curl_easy_init' <<<"$exports" \
  || die "libcommoncommo.dylib does not carry curl (fetch-curl.sh)"
# #401: protobuf-lite, abseil and utf8_range are static inside
# libcommoncommo, once. Neither dylib may load them shared, and the JNI
# library must carry no copy of its own: two copies of abseil's
# process-wide state in one process is unsafe.
for lib in libcommoncommo libcommoncommojni; do
  if grep -Eq 'libabsl_|libprotobuf|libutf8_' <<<"$(otool -L "$OUT/$lib.dylib")"; then
    die "$lib.dylib loads a shared protobuf, abseil or utf8_range (#401)"
  fi
done
grep -q 'google8protobuf' <<<"$exports" \
  || die "libcommoncommo.dylib does not carry protobuf-lite (#401)"
grep -q 'absl' <<<"$exports" \
  || die "libcommoncommo.dylib does not carry abseil (#401)"
jni_defs="$(nm -U "$OUT/libcommoncommojni.dylib")"
if grep -Eq 'google8protobuf|absl' <<<"$jni_defs"; then
  die "libcommoncommojni.dylib carries its own protobuf or abseil code (#401)"
fi
grep -q '_Curl_ossl_ctx_init' <<<"$(nm "$OUT/libcommoncommo.dylib")" \
  || die "libcommoncommo.dylib's curl has no OpenSSL backend"

log "canary 4/4: JVM in-process Commo create"
cat > "$WORK/canary/CommoLoadSmoke.java" <<'JAVA'
import com.atakmap.commoncommo.Commo;
import com.atakmap.commoncommo.CommoException;
import com.atakmap.commoncommo.CommoLogger;

public class CommoLoadSmoke {
    public static class Quiet implements CommoLogger {
        public void log(CommoLogger.Level l, CommoLogger.Type t,
                        String m, CommoLogger.LoggingDetail d) {
            if (l == CommoLogger.Level.ERROR) System.err.println("[commo] " + m);
        }
    }
    public static void main(String[] args) throws CommoException {
        System.load(args[0]); // libcommoncommo.dylib
        System.load(args[1]); // libcommoncommojni.dylib
        Commo c = new Commo(new Quiet(), "g1-commo-canary", "CANARY");
        c.shutdown();
        System.out.println("COMMO-LOAD-OK");
    }
}
JAVA
"$JDK/bin/javac" -cp "$OUT/jcommoncommo.jar" -d "$WORK/canary" "$WORK/canary/CommoLoadSmoke.java"
# to a file, then grep: grep -q at a pipe's end under pipefail (G1 trap 2)
if ! "$JDK/bin/java" -cp "$OUT/jcommoncommo.jar:$WORK/canary" CommoLoadSmoke \
       "$OUT/libcommoncommo.dylib" "$OUT/libcommoncommojni.dylib" \
       >"$WORK/canary/out.txt" \
   || ! grep -q COMMO-LOAD-OK "$WORK/canary/out.txt"; then
  cat "$WORK/canary/out.txt" >&2 || true
  die "JVM Commo canary failed"
fi

log "G1.2 comms stack OK — dylibs + jar staged in $OUT"
file "$OUT/libcommoncommo.dylib" "$OUT/libcommoncommojni.dylib"
otool -L "$OUT/libcommoncommojni.dylib" | sed 's/^/  /'
ls -lh "$OUT"

