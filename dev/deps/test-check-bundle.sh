#!/usr/bin/env bash
#
# A/B test for the minos WARNING in check-bundle.py: builds one dylib at
# macOS 27.0 (macTAK's floor) and one at 27.2, the 27.2 one also stored
# inside a .jar, and proves the guard warns on both while still exiting 0,
# and says nothing when only the floor dylib is present.
#
# Usage: bash dev/deps/test-check-bundle.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/deps

DIR="$(mktemp -d)"
trap 'rm -rf "$DIR"' EXIT

printf 'int f(void){return 1;}\n' > "$DIR/x.c"
mkdir -p "$DIR/b" "$DIR/old" "$DIR/jarsrc/natives"

clang -dynamiclib -arch arm64 -mmacosx-version-min=27.0 \
      -install_name @rpath/libold.dylib -o "$DIR/b/libold.dylib" "$DIR/x.c"
if ! clang -dynamiclib -arch arm64 -mmacosx-version-min=27.2 \
      -install_name @rpath/libnew.dylib -o "$DIR/b/libnew.dylib" "$DIR/x.c" 2>/dev/null; then
  echo "SKIP: SDK can't target 27.2"
  exit 0
fi

cp "$DIR/b/libnew.dylib" "$DIR/jarsrc/natives/libnew.dylib"
(cd "$DIR/jarsrc" && zip -q ../b/natives.jar natives/libnew.dylib)

rc=0
rc_a=0
out_a="$(python3 -I "$HERE/check-bundle.py" "$DIR/b" 2>&1)" || rc_a=$?
[[ "$rc_a" -eq 0 ]] || { echo "[test-check-bundle] FAIL: exit $rc_a, want 0"; rc=1; }
[[ "$out_a" == *"libnew.dylib: minos 27.2"* ]] \
  || { echo "[test-check-bundle] FAIL: no warning for libnew.dylib"; rc=1; }
[[ "$out_a" == *"natives.jar!natives/libnew.dylib: minos 27.2"* ]] \
  || { echo "[test-check-bundle] FAIL: no warning for the jar entry"; rc=1; }
[[ "$out_a" != *"libold.dylib: minos"* ]] \
  || { echo "[test-check-bundle] FAIL: warned about libold.dylib (the floor)"; rc=1; }

# B side: the floor dylib alone must not warn
cp "$DIR/b/libold.dylib" "$DIR/old/libold.dylib"
out_b="$(python3 -I "$HERE/check-bundle.py" "$DIR/old" 2>&1)"
[[ "$out_b" != *"WARN"* ]] \
  || { echo "[test-check-bundle] FAIL: warned on a floor-only directory"; rc=1; }

[[ "$rc" -eq 0 ]] || exit 1
echo "[test-check-bundle] PASS"