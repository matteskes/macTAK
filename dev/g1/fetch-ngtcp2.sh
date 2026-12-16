#!/usr/bin/env bash
#
# ngtcp2 for commo's QUIC (5.5 compiles it unconditionally), on the OpenSSL
# commo already uses. build-commo.sh runs this first; the build is cached.
#
# 5.5 commo links ngtcp2 with its quictls backend; upstream builds
# ngtcp2 1.6.0 against openssl-3.0.14-quic1 (takthirdparty), and OpenSSL
# 3.0 reached end of life on 2026-09-07. Homebrew's libngtcp2 ships the
# ossl backend (OpenSSL 3.5's own QUIC TLS API) but links openssl@4, a
# second OpenSSL runtime beside commo's openssl@3. So: the same ngtcp2
# release Homebrew packages, built here against OpenSSL 3 (dev/deps),
# static, library only (dev/spike/g55/NOTES.md §Commo).
#
# usage: fetch-ngtcp2.sh               → dev/g1/build-ngtcp2/prefix/{include,lib}
# needs: OpenSSL 3 (dev/deps, ≥ 3.5, for SSL_set_quic_tls_cbs), pkg-config, curl
set -euo pipefail

export MACOSX_DEPLOYMENT_TARGET=27.0   # the supported floor (as dev/deps/build-deps.sh)

G1="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g1
WORK="$G1/build-ngtcp2/src"
PREFIX="$G1/build-ngtcp2/prefix"
VERSION="1.26.0"
# Homebrew's libngtcp2 formula pins the same tarball and checksum
SHA256="7804aa0fa1c39942ba322a90805824c37231f7675b08d0c3cc4332858a7b085e"
URL="https://github.com/ngtcp2/ngtcp2/releases/download/v$VERSION/ngtcp2-$VERSION.tar.xz"
MIN_OPENSSL="3.5"

log() { printf '[g1-ngtcp2] %s\n' "$*"; }
die() { printf '[g1-ngtcp2] FATAL: %s\n' "$*" >&2; exit 2; }

for t in curl pkg-config make shasum; do
  command -v "$t" >/dev/null 2>&1 || die "missing tool: $t"
done
DEPS="${MACTAK_DEPS_DIST:-$G1/../deps/dist}"
OPENSSL="$DEPS"
[[ -f "$OPENSSL/lib/libssl.dylib" ]] \
  || die "no OpenSSL in $OPENSSL — run dev/deps/build-deps.sh (build-commo.sh does)"
openssl_version="$(PKG_CONFIG_PATH="$OPENSSL/lib/pkgconfig" pkg-config --modversion openssl)"
[[ "$(printf '%s\n%s\n' "$MIN_OPENSSL" "$openssl_version" | sort -V | head -1)" == "$MIN_OPENSSL" ]] \
  || die "dev/deps' OpenSSL is $openssl_version; the ossl backend needs ≥ $MIN_OPENSSL (SSL_set_quic_tls_cbs)"
# the pin follows Homebrew's libngtcp2 formula: an ngtcp2 release fails this
# until VERSION and SHA256 move too (CONTRIBUTING.md, "Moving a Homebrew
# pin", the security fast path; issue #318)
python3 -I "$G1/../deps/brew-pins.py" --formula libngtcp2 "$VERSION" "$SHA256" dev/g1/fetch-ngtcp2.sh \
  || die "Homebrew's libngtcp2 moved past this pin (above)"

# the stamp records which OpenSSL it was built against (dev/deps' since #386)
if [[ -f "$PREFIX/lib/libngtcp2_crypto_ossl.a" && -f "$PREFIX/.version-$VERSION-deps-openssl-$openssl_version-macos$MACOSX_DEPLOYMENT_TARGET" ]]; then
  log "ngtcp2 $VERSION already built in $PREFIX"
  exit 0
fi

rm -rf "$WORK" "$PREFIX"
mkdir -p "$WORK"
tarball="$WORK/ngtcp2-$VERSION.tar.xz"
log "fetching $URL"
curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 -o "$tarball" "$URL"
echo "$SHA256  $tarball" | shasum -a 256 -c - >/dev/null || die "ngtcp2 tarball checksum mismatch"
tar -xJf "$tarball" -C "$WORK"

log "configuring against dev/deps' OpenSSL $openssl_version (library only, static)"
(cd "$WORK/ngtcp2-$VERSION" && \
  PKG_CONFIG_PATH="$OPENSSL/lib/pkgconfig" \
  LDFLAGS="-Wl,-rpath,$OPENSSL/lib" ./configure \
    --prefix="$PREFIX" --enable-lib-only --disable-shared --enable-static \
    --with-openssl --without-gnutls --without-boringssl --without-picotls \
    --without-wolfssl --without-libnghttp3 --without-jemalloc \
    >"$WORK/configure.log" 2>&1) \
  || { tail -n 30 "$WORK/configure.log" >&2; die "configure failed (log: $WORK/configure.log)"; }
make -C "$WORK/ngtcp2-$VERSION" -j"$(sysctl -n hw.ncpu)" install >"$WORK/build.log" 2>&1 \
  || { tail -n 30 "$WORK/build.log" >&2; die "build failed (log: $WORK/build.log)"; }

[[ -f "$PREFIX/lib/libngtcp2.a" && -f "$PREFIX/lib/libngtcp2_crypto_ossl.a" \
   && -f "$PREFIX/include/ngtcp2/ngtcp2_crypto_ossl.h" ]] \
  || die "the ossl backend was not built (configure did not find OpenSSL's QUIC API?)"
touch "$PREFIX/.version-$VERSION-deps-openssl-$openssl_version-macos$MACOSX_DEPLOYMENT_TARGET"
log "PASS: ngtcp2 $VERSION + crypto_ossl (dev/deps' OpenSSL $openssl_version) in $PREFIX"
