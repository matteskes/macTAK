#!/usr/bin/env bash
# verify-signatures.sh — check the signed and hashed pins in dev/deps/deps.lock.
#
# For every deps.lock pin whose verify column is `gpg`, this downloads the
# tarball, checks the pinned sha256, and verifies the committed signature
# (dev/deps/sigs/<tarball>.sig or .asc) with gpgv against only the pinned key
# (dev/deps/keys/<name>.asc). No user keyring is ever read: gpgv runs against a
# fresh GNUPGHOME holding just that one pin's key.
#
# For every pin whose verify column is `sha3`, this downloads the tarball,
# checks the pinned sha256, and checks the tarball's SHA3-256 against the
# committed dev/deps/sigs/<tarball>.sha3-256, the value upstream publishes
# itself (sqlite.org).
#
# Runs in the deps-watch workflow on Ubuntu (gpg and gpgv are preinstalled) and
# locally. Usage: dev/deps/verify-signatures.sh. Exit 0 = PASS, 1 = FAIL.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCK="$HERE/deps.lock"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export GNUPGHOME="$tmp/gnupg"
mkdir -m 700 "$GNUPGHOME"

failures=()
count=0

# name version sha256 url of each pin whose verify column is `gpg`
gpg_pins="$(awk '$0 !~ /^[[:space:]]*#/ && NF >= 5 && $5 == "gpg" {print $1, $2, $3, $4}' "$LOCK")"

if [[ -z "$gpg_pins" ]]; then
  echo "[signatures] FAIL:"
  echo "  no gpg pins found in $LOCK"
  exit 1
fi

# basenames of keys and signatures that belong to a gpg pin, for the orphan
# check (newline-separated; empty arrays under set -u are a bash < 4.4 trap)
seen_keys=$'\n'
seen_sigs=$'\n'

while read -r name version sha256 url; do
  count=$((count + 1))

  key="$HERE/keys/$name.asc"
  if [[ ! -f "$key" ]]; then
    failures+=("missing key: $key (pin $name $version)")
    continue
  fi
  seen_keys="$seen_keys$name.asc
"

  b="$(basename "$url")"
  sig=""
  for ext in sig asc; do
    if [[ -f "$HERE/sigs/$b.$ext" ]]; then
      sig="$HERE/sigs/$b.$ext"
      break
    fi
  done
  if [[ -z "$sig" ]]; then
    failures+=("missing signature for $name $version: sigs/$b.sig or sigs/$b.asc")
    continue
  fi
  seen_sigs="$seen_sigs$(basename "$sig")
"

  if ! curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors -o "$tmp/$b" "$url"; then
    failures+=("download failed: $name $version ($url)")
    continue
  fi

  actual="$(shasum -a 256 "$tmp/$b" | awk '{print $1}')"
  if [[ "$actual" != "$sha256" ]]; then
    failures+=("sha256 mismatch for $name $version: pinned $sha256, got $actual")
    continue
  fi

  if ! gpg --batch --quiet --dearmor < "$key" > "$tmp/$name.gpg"; then
    failures+=("could not dearmor key: $key")
    continue
  fi

  if gpgv_out="$(gpgv --keyring "$tmp/$name.gpg" "$sig" "$tmp/$b" 2>&1)"; then
    good="$(printf '%s\n' "$gpgv_out" | sed -n 's/^.*Good signature from //p' | head -n 1)"
    echo "  ok   $name $version: signed by $good"
  else
    failures+=("signature check failed for $name $version ($(basename "$sig"))")
  fi
done <<< "$gpg_pins"

# name version sha256 url of each pin whose verify column is `sha3` (there may
# be none; that is fine)
sha3_pins="$(awk '$0 !~ /^[[:space:]]*#/ && NF >= 5 && $5 == "sha3" {print $1, $2, $3, $4}' "$LOCK")"

if [[ -n "$sha3_pins" ]]; then
  while read -r name version sha256 url; do
    count=$((count + 1))

    b="$(basename "$url")"
    ref="$HERE/sigs/$b.sha3-256"
    if [[ ! -f "$ref" ]]; then
      failures+=("missing SHA3-256 for $name $version: sigs/$b.sha3-256")
      continue
    fi
    seen_sigs="$seen_sigs$(basename "$ref")
"

    if ! curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors -o "$tmp/$b" "$url"; then
      failures+=("download failed: $name $version ($url)")
      continue
    fi

    actual="$(shasum -a 256 "$tmp/$b" | awk '{print $1}')"
    if [[ "$actual" != "$sha256" ]]; then
      failures+=("sha256 mismatch for $name $version: pinned $sha256, got $actual")
      continue
    fi

    actual3="$(python3 -I -c 'import hashlib,sys; print(hashlib.sha3_256(open(sys.argv[1],"rb").read()).hexdigest())' "$tmp/$b")"
    want3="$(tr -d '[:space:]' < "$ref")"
    if [[ "$actual3" == "$want3" ]]; then
      echo "  ok   $name $version: SHA3-256 matches upstream's"
    else
      failures+=("SHA3-256 mismatch for $name $version: upstream $want3, got $actual3")
    fi
  done <<< "$sha3_pins"
fi

# orphans: every committed key must be a gpg pin's key, every signature must
# belong to a gpg or sha3 pin's tarball
for f in "$HERE"/keys/*.asc; do
  [[ -e "$f" ]] || continue
  if [[ "$seen_keys" != *$'\n'"$(basename "$f")"$'\n'* ]]; then
    failures+=("orphan key: keys/$(basename "$f") belongs to no gpg pin")
  fi
done

for f in "$HERE"/sigs/*; do
  [[ -e "$f" ]] || continue
  if [[ "$seen_sigs" != *$'\n'"$(basename "$f")"$'\n'* ]]; then
    failures+=("orphan signature: sigs/$(basename "$f") belongs to no gpg or sha3 pin")
  fi
done

if ((${#failures[@]} > 0)); then
  echo "[signatures] FAIL:"
  for f in "${failures[@]}"; do
    echo "  $f"
  done
  exit 1
fi

echo "[signatures] PASS: $count pins verified (gpg and sha3)"
exit 0
