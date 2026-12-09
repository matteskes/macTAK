#!/usr/bin/env bash
#
# Fail when a workflow or action under .github/ uses an action or a
# reusable workflow that is not pinned to a full 40-character commit SHA.
# A tag or branch (`@v4`, `@main`) can be moved to other code after
# review; a SHA cannot. The repo requires SHA pinning in its Actions
# settings (2026-12-09), so an unpinned `uses:` fails the run with a
# terse startup error: this check names the file and line instead.
# Write `uses: owner/repo@<sha> # vX.Y.Z`, keeping the tag as a comment.
#
# Allowed: local actions (`./path`), and Docker images pinned by digest
# (`docker://image@sha256:<64 hex>`).
#
# Used by `make lint` and CI's lint job.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# `uses:` as a key, optionally a list item; captures the value
USES_LINE='^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*(.*)$'
PINNED_SHA='@[0-9a-f]{40}$'
PINNED_DIGEST='^docker://[^@]+@sha256:[0-9a-f]{64}$'

is_pinned() {
  local ref="$1"
  [[ "$ref" == ./* ]] && return 0
  [[ "$ref" =~ $PINNED_DIGEST ]] && return 0
  [[ "$ref" != docker://* && "$ref" =~ $PINNED_SHA ]]
}

bad=0
checked=0
while IFS= read -r file; do
  lineno=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    lineno=$((lineno + 1))
    [[ "$line" =~ $USES_LINE ]] || continue
    ref="${BASH_REMATCH[2]}"
    ref="${ref%%#*}"                       # trailing comment
    ref="${ref%"${ref##*[![:space:]]}"}"   # trailing space
    ref="${ref#[\"\']}"
    ref="${ref%[\"\']}"
    checked=$((checked + 1))
    if ! is_pinned "$ref"; then
      echo "[check-pinned-actions] FAIL $file:$lineno: '$ref' is not pinned to a full commit SHA" >&2
      bad=1
    fi
  done <"$file"
done < <(git ls-files '.github/*.yml' '.github/*.yaml' '.github/**/*.yml' '.github/**/*.yaml')

if [[ "$bad" -ne 0 ]]; then
  exit 1
fi
echo "[check-pinned-actions] OK: $checked uses: line(s), all pinned"
