#!/usr/bin/env bash
#
# Proves check-provenance.py's rules against fixture manifests: an allowlisted
# Homebrew package plus our own builds plus a source-built ANGLE passes; a
# Homebrew package off the allowlist fails; a library from somewhere that is
# not one of macTAK's own build trees fails; ANGLE copied from an Electron app
# fails. Each case writes $T/manifest.txt, $T/allow.txt and
# $T/angle-provenance.txt, and runs the check with
# MACTAK_HOMEBREW_ALLOWLIST pointed at the fixture allowlist and the ANGLE
# provenance file passed as the second argument.
#
# Usage: bash dev/deps/test-check-provenance.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/deps
ROOT="$(cd "$HERE/../.." && pwd)"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

printf 'zstd\n' > "$T/allow.txt"
printf 'angle_rev: abc\n' > "$T/angle-provenance.txt"

# one manifest line: name padded to 44, sha256, source
line() { printf '%-44s %s  %s\n' "$1" "$2" "$3"; }

# a manifest: the allowlisted Homebrew zstd, our own libproj, and ANGLE
# staged from dev/g1/native-dist
good_manifest() {
  printf '%s\n' '# staged by dev/deps/stage-runtime.py: name, sha256 (after relinking), source'
  line libzstd.1.dylib 0a1b "homebrew zstd 1.5.7"
  line libproj.25.dylib 30ac "/x/dev/deps/dist/lib/libproj.25.2.1.dylib"
  line libEGL.dylib bb75 "/x/dev/g1/native-dist/libEGL.dylib"
} > "$T/manifest.txt"

echo "[test-check-provenance] $HERE/check-provenance.py against fixtures in $T (repo $ROOT)"

# 1. a good manifest: allowlisted Homebrew, our own build, source-built ANGLE
good_manifest
out=$(MACTAK_HOMEBREW_ALLOWLIST="$T/allow.txt" python3 -I "$HERE/check-provenance.py" \
        "$T/manifest.txt" "$T/angle-provenance.txt") && rc=0 || rc=$?
if [[ $rc -ne 0 || "$out" != *"[provenance] PASS: 3 libraries"* ]]; then
  echo "FAIL: a good manifest should exit 0 with the PASS line (rc=$rc):"
  echo "$out"
  exit 1
fi

# 2. a Homebrew package the allowlist does not name
{
  printf '%s\n' '# staged by dev/deps/stage-runtime.py: name, sha256 (after relinking), source'
  line libminizip.1.dylib 0a1b "homebrew minizip 1.4"
  line libproj.25.dylib 30ac "/x/dev/deps/dist/lib/libproj.25.2.1.dylib"
  line libEGL.dylib bb75 "/x/dev/g1/native-dist/libEGL.dylib"
} > "$T/manifest.txt"
out=$(MACTAK_HOMEBREW_ALLOWLIST="$T/allow.txt" python3 -I "$HERE/check-provenance.py" \
        "$T/manifest.txt" "$T/angle-provenance.txt") && rc=0 || rc=$?
if [[ $rc -ne 1 || "$out" != *minizip* ]]; then
  echo "FAIL: Homebrew's minizip should exit 1 naming minizip (rc=$rc):"
  echo "$out"
  exit 1
fi

# 3. a library from somewhere that is not one of macTAK's own builds
{
  printf '%s\n' '# staged by dev/deps/stage-runtime.py: name, sha256 (after relinking), source'
  line libzstd.1.dylib 0a1b "homebrew zstd 1.5.7"
  line libfoo.dylib 30ac "/opt/homebrew/lib/libfoo.dylib"
  line libEGL.dylib bb75 "/x/dev/g1/native-dist/libEGL.dylib"
} > "$T/manifest.txt"
out=$(MACTAK_HOMEBREW_ALLOWLIST="$T/allow.txt" python3 -I "$HERE/check-provenance.py" \
        "$T/manifest.txt" "$T/angle-provenance.txt") && rc=0 || rc=$?
if [[ $rc -ne 1 || "$out" != *"not one of macTAK's own builds"* ]]; then
  echo "FAIL: a foreign path should exit 1 with the own-builds failure (rc=$rc):"
  echo "$out"
  exit 1
fi

# 4. ANGLE copied from an Electron app: source_app, no angle_rev
printf 'source_app: /Applications/Foo.app 1.0\n' > "$T/angle-provenance.txt"
good_manifest
out=$(MACTAK_HOMEBREW_ALLOWLIST="$T/allow.txt" python3 -I "$HERE/check-provenance.py" \
        "$T/manifest.txt" "$T/angle-provenance.txt") && rc=0 || rc=$?
if [[ $rc -ne 1 || "$out" != *"not a source build"* ]]; then
  echo "FAIL: Electron's prebuilt ANGLE should exit 1 with the source-build failure (rc=$rc):"
  echo "$out"
  exit 1
fi

echo "[test-check-provenance] PASS"
