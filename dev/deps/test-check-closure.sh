#!/usr/bin/env bash
#
# Proves the dual-load rule in check-closure.py: the same library from two
# files, one of them "Homebrew's", fails the check; the same library from
# two of our own files does not. Builds libdup twice (into $T/own and a
# fake Homebrew dir $T/hb) and two users linking one copy each, with
# MACTAK_CLOSURE_HOMEBREW pointed at $T/hb.
#
# Usage: bash dev/deps/test-check-closure.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/deps

T=$(cd "$(mktemp -d)" && pwd -P)   # real path: check-closure.py resolves everything with realpath
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/own" "$T/hb"

printf 'int dup(void){return 1;}\n' > "$T/dup.c"
printf 'int dup(void); int user(void){return dup();}\n' > "$T/user.c"

for d in own hb; do
  clang -dynamiclib -arch arm64 -mmacosx-version-min=27.0 \
    -install_name "$T/$d/libdup.1.dylib" -o "$T/$d/libdup.1.dylib" "$T/dup.c"
done

clang -dynamiclib -arch arm64 -mmacosx-version-min=27.0 \
  -install_name "$T/own/libuserA.dylib" -o "$T/own/libuserA.dylib" "$T/user.c" "$T/own/libdup.1.dylib"
clang -dynamiclib -arch arm64 -mmacosx-version-min=27.0 \
  -install_name "$T/own/libuserB.dylib" -o "$T/own/libuserB.dylib" "$T/user.c" "$T/hb/libdup.1.dylib"

# A: own libdup + Homebrew libdup must FAIL
out=$(MACTAK_CLOSURE_HOMEBREW="$T/hb" python3 -I "$HERE/check-closure.py" \
        "$T/own/libuserA.dylib" "$T/own/libuserB.dylib") && rc=0 || rc=$?
if [[ $rc -ne 1 || "$out" != *"libdup loaded from 2 files, one of them Homebrew's"* ]]; then
  echo "FAIL: dual load (own + Homebrew) should exit 1 with the dual-load failure (rc=$rc):"
  echo "$out"
  exit 1
fi

# B: two of our own copies of libdup must PASS
clang -dynamiclib -arch arm64 -mmacosx-version-min=27.0 \
  -install_name "$T/own/libuserC.dylib" -o "$T/own/libuserC.dylib" "$T/user.c" "$T/own/libdup.1.dylib"
out=$(MACTAK_CLOSURE_HOMEBREW="$T/hb" python3 -I "$HERE/check-closure.py" \
        "$T/own/libuserA.dylib" "$T/own/libuserC.dylib") && rc=0 || rc=$?
if [[ $rc -ne 0 || "$out" != *PASS* ]]; then
  echo "FAIL: own libdup from two users should exit 0 with PASS (rc=$rc):"
  echo "$out"
  exit 1
fi

echo "[test-check-closure] PASS"