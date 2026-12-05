#!/usr/bin/env bash
#
# Crypto floor canary, ADR 0001 items A1, A2 and A3 (#315, #316): commo's
# streaming TLS client must refuse a server that only speaks TLS 1.1, and
# must reach a TLS 1.3 server whatever single group it offers: the hybrid
# post-quantum groups (X25519MLKEM768, SecP384r1MLKEM1024), the classical
# ones ATAK 5.5 and Java TAK Servers use (X25519, P-256, P-384), and FFDHE.
#
# TLS 1.2 (A2): a server with a forward-secret AEAD suite (ECDHE or DHE,
# with AES-GCM or ChaCha20-Poly1305) connects; one with only static RSA
# key exchange or only CBC with SHA-1 is refused, and commo's log points at
# the server's legacy TLS compatibility switch. With the switch on
# (atak-headless --legacy-tls) the same servers connect and the log says
# so, and TLS 1.3 servers connect either way.
#
# Each leg is openssl@3's s_server limited to one protocol version, one
# cipher suite or one group. When a server offers a single suite or group, a
# successful handshake proves it was negotiated. Before patches/commo/0011,
# commo used OpenSSL's default groups, which leave out SecP384r1MLKEM1024,
# so that leg failed. Before 0012, commo used OpenSSL's DEFAULT TLS 1.2
# list, so the static RSA and CBC-SHA1 servers connected.
#
# Needs the staged engine + comms stack (build-native.sh + build-commo.sh),
# JDK 21 (atak-headless finds it), python3, and Homebrew's openssl@3 (macOS's
# LibreSSL has no ML-KEM).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g1/headless/test
CLI="$HERE/../atak-headless"
PASS=atakatak
DURATION=6
BASE_PORT="${TLS_FLOOR_TEST_PORT:-18189}"

OPENSSL="$(brew --prefix openssl@3 2>/dev/null)/bin/openssl"
[[ -x "$OPENSSL" ]] || { echo "[tls-floor] openssl@3 not found (brew install openssl@3)" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/mactak-tls-floor.XXXXXX")"
SERVER_PID=""
# shellcheck disable=SC2317,SC2329  # invoked via trap (SC2317 on shellcheck < 0.10)
cleanup() {
  if [[ -n "$SERVER_PID" ]]; then kill "$SERVER_PID" 2>/dev/null || true; fi
  rm -rf "$WORK"
}
trap cleanup EXIT

# --- PKI: one CA, a server leaf, the client's data-package pair -----------
printf 'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\n' > "$WORK/ca.ext"
"$OPENSSL" req -new -newkey rsa:2048 -nodes -keyout "$WORK/ca.key" -out "$WORK/ca.csr" \
  -subj "/CN=mactak-tls-floor-ca" 2>/dev/null
"$OPENSSL" x509 -req -in "$WORK/ca.csr" -signkey "$WORK/ca.key" -out "$WORK/ca.crt" \
  -days 2 -extfile "$WORK/ca.ext" 2>/dev/null

leaf() {   # leaf NAME EXT_LINE
  local name="$1" ext="$2"
  printf '%s\n' "$ext" > "$WORK/$name.ext"
  "$OPENSSL" req -new -newkey rsa:2048 -nodes -keyout "$WORK/$name.key" \
    -out "$WORK/$name.csr" -subj "/CN=$name" 2>/dev/null
  "$OPENSSL" x509 -req -in "$WORK/$name.csr" -CA "$WORK/ca.crt" -CAkey "$WORK/ca.key" \
    -CAcreateserial -out "$WORK/$name.crt" -days 2 -extfile "$WORK/$name.ext" 2>/dev/null
}
leaf server "extendedKeyUsage=serverAuth"
leaf client "extendedKeyUsage=clientAuth"

# As an ATAK data package ships them. -legacy: commo reads them through
# OpenSSL's legacy provider today, as TAK servers' packages are written.
"$OPENSSL" pkcs12 -export -legacy -in "$WORK/client.crt" -inkey "$WORK/client.key" \
  -out "$WORK/client.p12" -passout "pass:$PASS" -name client 2>/dev/null
"$OPENSSL" pkcs12 -export -legacy -nokeys -in "$WORK/ca.crt" \
  -out "$WORK/truststore.p12" -passout "pass:$PASS" -name ca 2>/dev/null

# --- one leg: an s_server with ARGS, connect, capture the client's log -----
rc=0
port="$BASE_PORT"
LEGACY_USED='connected with legacy TLS compatibility'
LEGACY_HINT='legacy TLS compatibility switch reaches it'
run_leg() {   # run_leg NAME EXPECT(accept|refuse) CLIENT(floor|legacy) S_SERVER_ARGS...
  local name="$1" expect="$2" client="$3" log="$WORK/$1.$3.client.log" ok=1
  local -a flags=()
  shift 3
  if [[ "$client" == legacy ]]; then flags=(--legacy-tls); fi
  # -www: s_server answers on its own and ignores stdin, so it stays up in
  # the background.
  "$OPENSSL" s_server -www -accept "$port" -cert "$WORK/server.crt" \
    -key "$WORK/server.key" "$@" > "$WORK/$name.$client.server.log" 2>&1 &
  SERVER_PID=$!
  sleep 1
  MACTAK_CERT_PASS="$PASS" MACTAK_CA_PASS="$PASS" \
    "$CLI" --connect "127.0.0.1:$port" --cert "$WORK/client.p12" \
    --ca "$WORK/truststore.p12" --uid "tls-floor-$name" --callsign "FLOOR-$name" \
    --duration "$DURATION" ${flags[@]+"${flags[@]}"} > "$log" 2>&1 || true
  kill "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  SERVER_PID=""
  port=$((port + 1))

  if [[ "$expect" == accept ]]; then
    grep -q '^headless: iface-up' "$log" || ok=0
  else
    grep -q '^headless: iface-error' "$log" || ok=0
    if grep -q '^headless: iface-up' "$log"; then ok=0; fi
  fi
  # A TLS 1.2 connection with the switch on says so; TLS 1.3 needs no
  # switch, and a refused TLS 1.2 server's error names it.
  case "$client/$expect/$name" in
    legacy/accept/tls12-*) grep -qF "$LEGACY_USED" "$log" || ok=0 ;;
    legacy/*)              if grep -qF "$LEGACY_USED" "$log"; then ok=0; fi ;;
    floor/refuse/tls12-*)  grep -qF "$LEGACY_HINT" "$log" || ok=0 ;;
  esac
  if [[ "$ok" == 1 ]]; then
    echo "[tls-floor] ok   $name: $expect ($client)"
  else
    echo "[tls-floor] FAIL $name: expected $expect ($client)"; rc=1
  fi
  # patches/commo/0001's [commo-diag] lines are warnings too: leave them out
  grep -E '^headless: (iface|connecting)|commo\[(ERROR|WARNING)\]' "$log" \
    | grep -vF '[commo-diag]' | sed 's/^/    /' || true
}

# A1: below the floor. OpenSSL 3.5 serves TLS 1.1 only at security level 0.
run_leg tls11-only          refuse floor  -tls1_1 -cipher 'DEFAULT:@SECLEVEL=0'
# A2: one TLS 1.2 suite per server. Forward-secret AEAD connects...
run_leg tls12-ecdhe-gcm     accept floor  -tls1_2 -cipher ECDHE-RSA-AES128-GCM-SHA256 -groups secp256r1
run_leg tls12-ecdhe-chacha  accept floor  -tls1_2 -cipher ECDHE-RSA-CHACHA20-POLY1305
run_leg tls12-dhe-gcm       accept floor  -tls1_2 -cipher DHE-RSA-AES256-GCM-SHA384
# ...static RSA key exchange and CBC-SHA1 don't, unless the switch is on.
run_leg tls12-static-rsa    refuse floor  -tls1_2 -cipher AES128-GCM-SHA256
run_leg tls12-cbc-sha1      refuse floor  -tls1_2 -cipher ECDHE-RSA-AES128-SHA
run_leg tls12-static-rsa    accept legacy -tls1_2 -cipher AES128-GCM-SHA256
run_leg tls12-cbc-sha1      accept legacy -tls1_2 -cipher ECDHE-RSA-AES128-SHA
# A3: one TLS 1.3 group per server.
run_leg x25519mlkem768      accept floor  -tls1_3 -groups X25519MLKEM768
run_leg secp384r1mlkem1024  accept floor  -tls1_3 -groups SecP384r1MLKEM1024
run_leg x25519              accept floor  -tls1_3 -groups X25519
run_leg p256                accept floor  -tls1_3 -groups secp256r1
run_leg p384                accept floor  -tls1_3 -groups secp384r1
run_leg ffdhe2048           accept floor  -tls1_3 -groups ffdhe2048
# The switch leaves TLS 1.3 as it is.
run_leg x25519mlkem768      accept legacy -tls1_3 -groups X25519MLKEM768
run_leg secp384r1mlkem1024  accept legacy -tls1_3 -groups SecP384r1MLKEM1024

if [[ "$rc" == 0 ]]; then
  echo "[tls-floor] PASS: TLS 1.1 refused; TLS 1.2 forward-secret AEAD only, older suites behind the legacy switch; every TLS 1.3 group reached, hybrid post-quantum included"
else
  echo "[tls-floor] FAIL"
fi
exit "$rc"
