#!/usr/bin/env bash
#
# Proves deps-watch.py's rules (issue #389) against fixtures, without the
# network: --fixtures points every NVD and Anitya query at JSON files
# written below. Two pins: foo (NVD product acme:foo, a CVE fixed in
# 1.2.1, Anitya says 1.3.0 is out) and bar (no NVD product, so only the
# name search covers it).
#
#   1-3  --check-lock: a complete lock passes; a line without the search
#        column fails; a waiver with a bad date fails
#   4    A/B: a PR adding foo 1.2.0 fails on CVE-2026-0001; 1.2.1 passes
#   5-6  a waiver until a later date lets 1.2.0 pass; an expired one doesn't
#   7    a pin the PR didn't change is not checked
#   8    --report: confirmed, needs-review and stale sections; a CVE that
#        only has the word inside another word ("foobar") is not listed
#   9    the repo's own deps.lock and cve-waivers.txt pass --check-lock
#
# Usage: bash dev/deps/test-deps-watch.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/deps
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
FX="$T/fx"
mkdir -p "$FX"
HEX=0000000000000000000000000000000000000000000000000000000000000000
cases=0

pin_foo() { printf 'foo  %s  %s  https://x/foo.tar.gz  self  acme:foo  101  foo\n' "$1" "$HEX"; }
pin_bar() { printf 'bar  2.0  %s  https://x/bar.tar.gz  self  -  102  bar\n' "$HEX"; }

# one NVD CVE as JSON: id, description, configurations (JSON array)
cve() {
  printf '{"cve":{"id":"%s","vulnStatus":"Awaiting Analysis","published":"2026-11-02T10:00:00.000","descriptions":[{"lang":"en","value":"%s"}],"metrics":{"cvssMetricV31":[{"cvssData":{"baseSeverity":"HIGH"}}]},"configurations":%s}}' "$1" "$2" "$3"
}
# an NVD response holding the CVEs given
nvd() { local IFS=,; printf '{"resultsPerPage":2000,"startIndex":0,"totalResults":%d,"vulnerabilities":[%s]}\n' "$#" "$*"; }

FOO_CFG='[{"nodes":[{"operator":"OR","negate":false,"cpeMatch":[{"vulnerable":true,"criteria":"cpe:2.3:a:acme:foo:*:*:*:*:*:*:*:*","versionEndExcluding":"1.2.1"}]}]}]'
C1=$(cve CVE-2026-0001 "foo before 1.2.1 overflows a buffer." "$FOO_CFG")
C2=$(cve CVE-2026-0002 "foo through 1.2.0 reads past a buffer." '[]')
C3=$(cve CVE-2026-0003 "bar before 2.1 leaks memory." '[]')
C4=$(cve CVE-2026-0004 "the foobar tool crashes." '[]')
nvd "$C1" > "$FX/nvd-cpe-acme_foo.json"
nvd "$C1" "$C2" > "$FX/nvd-word-foo.json"
nvd "$C3" "$C4" > "$FX/nvd-word-bar.json"
printf '{"version":"1.3.0","stable_versions":["1.3.0","1.2.0"]}\n' > "$FX/anitya-101.json"
printf '{"version":"2.0","stable_versions":["2.0"]}\n' > "$FX/anitya-102.json"
: > "$T/waivers"

# run deps-watch.py on the fixtures; output in $out, exit status in $rc
watch() {
  rc=0
  out=$(python3 -I "$HERE/deps-watch.py" --fixtures "$FX" --today 2026-12-14 \
          --waivers "$T/waivers" "$@" 2>&1) || rc=$?
}
pass() { cases=$((cases + 1)); echo "[test-deps-watch] PASS: $1"; }
fail() { echo "[test-deps-watch] FAIL: $1"; printf '%s\n' "$out"; exit 1; }
# expect STATUS PATTERN NAME: exit status STATUS (0 or 1) and PATTERN in the output
expect() {
  if [ "$rc" -ne "$1" ]; then fail "$3 (exit $rc, wanted $1)"; fi
  if ! grep -q -- "$2" <<<"$out"; then fail "$3 (no '$2' in the output)"; fi
  pass "$3"
}

echo "[test-deps-watch] $HERE/deps-watch.py against fixtures in $T"

# 1-3: the offline guard
{ pin_foo 1.2.0; pin_bar; } > "$T/lock"
watch --lock "$T/lock" --check-lock
expect 0 "PASS: 2 pins" "check-lock: a complete lock passes"

{ pin_foo 1.2.0; pin_bar | awk '{NF=7; print}'; } > "$T/short"
watch --lock "$T/short" --check-lock
expect 1 "FAIL: bar" "check-lock: a line without the search column fails"

printf 'CVE-2026-0001 foo 2027-13-45 bad date\n' > "$T/waivers"
watch --lock "$T/lock" --check-lock
expect 1 "malformed waiver" "check-lock: a waiver with a bad date fails"
: > "$T/waivers"

# 4: A/B, a PR adding foo
pin_bar > "$T/base"
watch --lock "$T/lock" --pr "$T/base"
expect 1 "FAIL: foo 1.2.0: CVE-2026-0001" "pr: adding foo 1.2.0 (CVE-2026-0001) fails"

{ pin_foo 1.2.1; pin_bar; } > "$T/fixed"
watch --lock "$T/fixed" --pr "$T/base"
expect 0 "PASS: 1 changed pins" "pr: adding the fixed foo 1.2.1 passes"

# 5-6: waivers, live and lapsed
printf 'CVE-2026-0001 foo 2027-01-31 no fixed release yet\n' > "$T/waivers"
watch --lock "$T/lock" --pr "$T/base"
expect 0 "waived until 2027-01-31" "pr: a waiver until 2027-01-31 lets foo 1.2.0 pass"

printf 'CVE-2026-0001 foo 2026-12-01 no fixed release yet\n' > "$T/waivers"
watch --lock "$T/lock" --pr "$T/base"
expect 1 "FAIL: foo 1.2.0: CVE-2026-0001" "pr: a waiver that lapsed on 2026-12-01 fails again"
: > "$T/waivers"

# 7: an unchanged pin is not checked
watch --lock "$T/lock" --pr "$T/lock"
expect 0 "PASS: 0 changed pins" "pr: a pin the PR didn't change is not checked"

# 8: the weekly report
watch --lock "$T/lock" --report "$T/report.md"
expect 0 "1 confirmed (1 open), 2 need review, 1 stale" "report: counts"
report=$(cat "$T/report.md")
confirmed=$(awk '/^## Confirmed/{f=1;next} /^## /{f=0} f' <<<"$report")
review=$(awk '/^## Needs review/{f=1;next} /^## /{f=0} f' <<<"$report")
stale=$(awk '/^## Stale/{f=1;next} /^## /{f=0} f' <<<"$report")
grep -q -- "CVE-2026-0001" <<<"$confirmed" || { out=$report; fail "report: CVE-2026-0001 not confirmed"; }
grep -q -- "CVE-2026-0002" <<<"$review" || { out=$report; fail "report: CVE-2026-0002 not under needs review"; }
grep -q -- "CVE-2026-0003" <<<"$review" || { out=$report; fail "report: CVE-2026-0003 not under needs review"; }
if grep -q -- "CVE-2026-0001" <<<"$review"; then out=$report; fail "report: tagged CVE-2026-0001 listed for review"; fi
if grep -q -- "CVE-2026-0004" <<<"$report"; then out=$report; fail "report: 'foobar' matched the word bar"; fi
grep -q -- "| foo | 1.2.0 | 1.3.0 |" <<<"$stale" || { out=$report; fail "report: foo not stale"; }
pass "report: confirmed, needs-review and stale sections; whole-word search"

# 9: the repo's own files
rc=0
out=$(python3 -I "$HERE/deps-watch.py" --check-lock 2>&1) || rc=$?
expect 0 "PASS:" "check-lock: dev/deps/deps.lock and cve-waivers.txt"

echo "[test-deps-watch] all $cases cases passed"
