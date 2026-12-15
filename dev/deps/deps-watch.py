#!/usr/bin/env python3
"""CVE and staleness watch for the source pins in dev/deps/deps.lock.

Three modes, exactly one of which is required:

  --check-lock    Offline guard for the lock file and the waiver file: every
                  pin line is complete (8 columns, a usable CPE, an Anitya
                  project id, a search word) and every waiver is well-formed
                  and names a pin that exists. No network access.

  --pr BASE_LOCK  PR gate. Only pins whose line changed against BASE_LOCK are
                  queried (NVD only, never Anitya). A confirmed CVE that is
                  not waived fails the check; CVEs that need review and stale
                  pins are printed but never fail. BASE_LOCK may not exist,
                  in which case every pin counts as new.

  --report OUT.md Weekly report. Every pin is queried (NVD and Anitya) and
                  the confirmed CVEs, the CVEs that need review and the stale
                  pins are written as Markdown for the weekly issue.

With --fixtures DIR, every network response is read from a file in DIR
instead of the network: nvd-cpe-<vendor>_<product>.json, nvd-word-<WORD>.json
and anitya-<id>.json, each holding one full single-page response. A missing
fixture file is an error.

NVD (services.nvd.nist.gov) is queried by CPE match string for pins that
carry a CPE and by keyword for the search word; Anitya
(release-monitoring.org) supplies the latest stable version. Requests are
spaced out, retried on 403/429/5xx/timeout, and a failed request is an error:
an unreachable API is never treated as "no CVEs".
"""

import argparse
import datetime
import json
import os
import re
import socket
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, os.pardir, os.pardir)

NVD_BASE = "https://services.nvd.nist.gov/rest/json/cves/2.0"
ANITYA_BASE = "https://release-monitoring.org/api/project/"
USER_AGENT = "macTAK-deps-watch"
RESULTS_PER_PAGE = 2000
RETRY_DELAYS = (10, 20, 30, 40)

CVE_ID_RE = re.compile(r"^CVE-\d{4}-\d+$")
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
CPE_RE = re.compile(r"^[a-z0-9_.\-]+:[a-z0-9_.\-]+$")


class WatchError(Exception):
    """A problem the script reports and exits non-zero for."""


# --------------------------------------------------------------------------
# Lock file and waivers
# --------------------------------------------------------------------------

def read_pins(path):
    """Parse a deps.lock file into a list of pin dicts."""
    pins = []
    with open(path, encoding="utf-8") as handle:
        for raw in handle:
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            cols = line.split()
            pin = {"line": line}
            if len(cols) >= 8:
                pin["name"] = cols[0]
                pin["version"] = cols[1]
                pin["cpe"] = cols[5]
                pin["anitya"] = cols[6]
                pin["search"] = cols[7]
            else:
                pin["name"] = cols[0] if cols else ""
                pin["version"] = ""
                pin["cpe"] = None
                pin["anitya"] = None
                pin["search"] = None
            pins.append(pin)
    return pins


def read_waivers(path):
    """Parse cve-waivers.txt into a list of waiver dicts.

    A missing file means no waivers. A malformed line raises WatchError.
    """
    waivers = []
    if not os.path.isfile(path):
        return waivers
    with open(path, encoding="utf-8") as handle:
        for lineno, raw in enumerate(handle, 1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            fields = line.split()
            if len(fields) < 4 or not CVE_ID_RE.match(fields[0]) \
                    or not DATE_RE.match(fields[2]):
                raise WatchError(
                    f"malformed waiver line {lineno} in {path}: {line}")
            try:
                until = datetime.date.fromisoformat(fields[2])
            except ValueError:
                raise WatchError(
                    f"malformed waiver line {lineno} in {path}: {line}") \
                    from None
            waivers.append({
                "cve": fields[0],
                "pin": fields[1],
                "until": until,
                "reason": " ".join(fields[3:]),
            })
    return waivers


def check_lock(pins, waivers):
    """Return a list of problem descriptions; empty means the files are OK."""
    problems = []
    for pin in pins:
        cols = pin["line"].split()
        if len(cols) < 8:
            problems.append(f"{pin['name'] or pin['line']}: "
                            f"fewer than 8 columns")
            continue
        if pin["cpe"] != "-" and not CPE_RE.match(pin["cpe"]):
            problems.append(f"{pin['name']}: cpe '{pin['cpe']}' is not - "
                            f"or vendor:product")
        if not pin["anitya"].isdigit() or int(pin["anitya"]) < 1:
            problems.append(f"{pin['name']}: anitya '{pin['anitya']}' is "
                            f"not a positive integer")
        if not pin["search"]:
            problems.append(f"{pin['name']}: search word is empty")
    known = {pin["name"] for pin in pins}
    for waiver in waivers:
        if waiver["pin"] not in known:
            problems.append(f"{waiver['pin']}: waiver for {waiver['cve']} "
                            f"names a pin not in deps.lock")
    return problems


# --------------------------------------------------------------------------
# Version comparison
# --------------------------------------------------------------------------

def version_key(version):
    """Sortable key for a version string.

    Splits on . - _ and between digit/letter runs ("1.0.0h" -> 1, 0, 0, "h").
    Numbers compare as numbers and sort before letters.
    """
    key = []
    for part in re.split(r"[.\-_]", version):
        for token in re.findall(r"\d+|[A-Za-z]+", part):
            if token.isdigit():
                key.append((0, int(token), ""))
            else:
                key.append((1, 0, token))
    return key


# --------------------------------------------------------------------------
# NVD response shape
# --------------------------------------------------------------------------

def cpe_parts(criteria):
    parts = criteria.split(":")
    return parts if len(parts) >= 6 else None


def cpe_affects(match, vendor, product, version):
    """True when one cpeMatch entry affects the given version."""
    if not match.get("vulnerable"):
        return False
    parts = cpe_parts(match.get("criteria", ""))
    if parts is None or parts[3] != vendor or parts[4] != product:
        return False
    cpe_version = parts[5]
    if cpe_version == "*":
        key = version_key(version)
        # keep: the comparison against the bound that still means affected
        for field, keep in (
                ("versionStartIncluding", "ge"),
                ("versionStartExcluding", "gt"),
                ("versionEndIncluding", "le"),
                ("versionEndExcluding", "lt")):
            bound = match.get(field)
            if bound is None:
                continue
            bound_key = version_key(bound)
            if keep == "ge" and key < bound_key:
                return False
            if keep == "gt" and key <= bound_key:
                return False
            if keep == "le" and key > bound_key:
                return False
            if keep == "lt" and key >= bound_key:
                return False
        return True
    if cpe_version == "-":
        return False
    return cpe_version == version


def cve_confirms(cve, vendor, product, version):
    """True when any cpeMatch in any configuration affects the version."""
    for config in cve.get("configurations") or []:
        for node in config.get("nodes") or []:
            for match in node.get("cpeMatch") or []:
                if cpe_affects(match, vendor, product, version):
                    return True
    return False


def cve_tagged(cve, vendor, product):
    """True when any cpeMatch names the vendor:product, affected or not."""
    for config in cve.get("configurations") or []:
        for node in config.get("nodes") or []:
            for match in node.get("cpeMatch") or []:
                parts = cpe_parts(match.get("criteria", ""))
                if parts and parts[3] == vendor and parts[4] == product:
                    return True
    return False


def cve_severity(cve):
    metrics = cve.get("metrics") or {}
    for name in ("cvssMetricV40", "cvssMetricV31", "cvssMetricV30"):
        entries = metrics.get(name)
        if entries:
            return entries[0].get("cvssData", {}).get("baseSeverity",
                                                      "UNSCORED")
    entries = metrics.get("cvssMetricV2")
    if entries:
        return entries[0].get("baseSeverity", "UNSCORED")
    return "UNSCORED"


def english_description(cve):
    for description in cve.get("descriptions") or []:
        if description.get("lang") == "en":
            return description.get("value", "")
    return ""


# --------------------------------------------------------------------------
# Network (or fixtures)
# --------------------------------------------------------------------------

def load_fixture(path, what):
    if not os.path.isfile(path):
        raise WatchError(f"missing fixture {path} for {what}")
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def nvd_sleep():
    return 0.7 if os.environ.get("NVD_API_KEY") else 6.5


_last_nvd_request = None


def throttle_nvd():
    """Space every NVD request out, across queries and pins: NVD allows
    5 requests per 30 s without a key and 50 with one."""
    global _last_nvd_request
    if _last_nvd_request is not None:
        wait = _last_nvd_request + nvd_sleep() - time.monotonic()
        if wait > 0:
            time.sleep(wait)
    _last_nvd_request = time.monotonic()


def nvd_request(params):
    """One NVD API page; retries 403/429/5xx/timeout, then raises."""
    url = NVD_BASE + "?" + urllib.parse.urlencode(params)
    delays = iter(RETRY_DELAYS)
    while True:
        throttle_nvd()
        try:
            request = urllib.request.Request(url,
                                             headers={"User-Agent":
                                                      USER_AGENT})
            api_key = os.environ.get("NVD_API_KEY", "")
            if api_key:
                request.add_header("apiKey", api_key)
            with urllib.request.urlopen(request, timeout=60) as response:
                return json.loads(response.read().decode("utf-8"))
        except urllib.error.HTTPError as err:
            if not (err.code in (403, 429) or 500 <= err.code < 600):
                raise WatchError(f"NVD request failed: HTTP {err.code} "
                                 f"for {url}") from None
            detail = f"HTTP {err.code}"
        except (urllib.error.URLError, socket.timeout, TimeoutError) as err:
            detail = str(err)
        try:
            delay = next(delays)
        except StopIteration:
            raise WatchError(f"NVD request failed after {len(RETRY_DELAYS)} "
                             f"retries: {detail} for {url}") from None
        time.sleep(delay)


def cves_in(response):
    """The CVE records of one NVD response page: each entry of
    "vulnerabilities" wraps its record as {"cve": {...}}."""
    return [entry["cve"] for entry in response.get("vulnerabilities") or []
            if "cve" in entry]


def nvd_pages(params):
    """All pages of one NVD query, as a list of CVE records."""
    vulnerabilities = []
    start = 0
    while True:
        data = nvd_request(dict(params, resultsPerPage=RESULTS_PER_PAGE,
                                startIndex=start))
        vulnerabilities.extend(cves_in(data))
        start += RESULTS_PER_PAGE
        if start >= int(data.get("totalResults") or 0):
            return vulnerabilities


def fetch_nvd_cpe(vendor, product, fixtures):
    if fixtures is not None:
        path = os.path.join(fixtures, f"nvd-cpe-{vendor}_{product}.json")
        data = load_fixture(path, f"NVD CPE query {vendor}:{product}")
        return cves_in(data)
    return nvd_pages({"virtualMatchString": f"cpe:2.3:a:{vendor}:{product}"})


def fetch_nvd_word(word, fixtures):
    if fixtures is not None:
        path = os.path.join(fixtures, f"nvd-word-{word}.json")
        data = load_fixture(path, f"NVD keyword query {word}")
        return cves_in(data)
    return nvd_pages({"keywordSearch": word})


def fetch_latest(project_id, fixtures):
    """Anitya's latest stable version for a project id."""
    if fixtures is not None:
        path = os.path.join(fixtures, f"anitya-{project_id}.json")
        data = load_fixture(path, f"Anitya project {project_id}")
    else:
        url = ANITYA_BASE + str(project_id)
        request = urllib.request.Request(url,
                                         headers={"User-Agent": USER_AGENT})
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                data = json.loads(response.read().decode("utf-8"))
        except (urllib.error.URLError, socket.timeout, TimeoutError,
                urllib.error.HTTPError, ValueError) as err:
            raise WatchError(f"Anitya request failed for project "
                             f"{project_id}: {err}") from None
    stable = data.get("stable_versions") or []
    if stable:
        return stable[0]
    return data.get("version") or ""


# --------------------------------------------------------------------------
# Per-pin check
# --------------------------------------------------------------------------

def waiver_dates(cve_id, pin_name, waivers, today):
    """(active until, expired until) for a (CVE, pin) pair, if any."""
    active = None
    expired = None
    for waiver in waivers:
        if waiver["cve"] != cve_id or waiver["pin"] != pin_name:
            continue
        if waiver["until"] > today:
            if active is None or waiver["until"] > active:
                active = waiver["until"]
        elif expired is None or waiver["until"] > expired:
            expired = waiver["until"]
    return active, expired


def cve_entry(cve, pin_name, waivers, today):
    cve_id = cve.get("id", "?")
    entry = {
        "id": cve_id,
        "severity": cve_severity(cve),
        "published": (cve.get("published") or "")[:10],
        "summary": " ".join(english_description(cve).split())[:160],
    }
    active, expired = waiver_dates(cve_id, pin_name, waivers, today)
    if active is not None:
        entry["waived_until"] = active.isoformat()
    if expired is not None:
        entry["expired_waiver"] = expired.isoformat()
    return entry


def check_pin(pin, waivers, today, fixtures, with_latest):
    """NVD (and optionally Anitya) results for one pin."""
    vendor_product = pin["cpe"]
    confirmed = []
    if vendor_product != "-":
        vendor, product = vendor_product.split(":", 1)
        for cve in fetch_nvd_cpe(vendor, product, fixtures):
            if cve.get("vulnStatus") == "Rejected":
                continue
            if cve_confirms(cve, vendor, product, pin["version"]):
                confirmed.append(cve_entry(cve, pin["name"], waivers, today))
    review = []
    word = pin["search"]
    # whole word, any case ("Assimp", "assimp"); a word ending in "." needs
    # a word character after it ("Boost." matches "Boost.JSON", not "Boost")
    word_re = re.compile(r"\b" + re.escape(word) + r"\b", re.IGNORECASE)
    tagged = vendor_product != "-"
    if tagged:
        vendor, product = vendor_product.split(":", 1)
    for cve in fetch_nvd_word(word, fixtures):
        if cve.get("vulnStatus") == "Rejected":
            continue
        if tagged and cve_tagged(cve, vendor, product):
            continue
        if cve.get("configurations"):
            continue
        if not word_re.search(english_description(cve)):
            continue
        review.append(cve_entry(cve, pin["name"], waivers, today))
    latest = None
    stale = False
    if with_latest:
        latest = fetch_latest(pin["anitya"], fixtures)
        if latest:
            stale = version_key(latest) > version_key(pin["version"])
    return {"confirmed": confirmed, "review": review,
            "latest": latest, "stale": stale}


# --------------------------------------------------------------------------
# Modes
# --------------------------------------------------------------------------

def run_check_lock(pins, waivers):
    problems = check_lock(pins, waivers)
    if problems:
        for problem in problems:
            print(f"[deps-watch] FAIL: {problem}")
        return 1
    print(f"[deps-watch] PASS: {len(pins)} pins have cpe, anitya and "
          f"search; {len(waivers)} waivers well-formed")
    return 0


def run_pr(pins, waivers, today, base_lock, fixtures):
    base_lines = set()
    if os.path.isfile(base_lock):
        base_lines = {pin["line"] for pin in read_pins(base_lock)}
    changed = [pin for pin in pins if pin["line"] not in base_lines]
    failures = 0
    for pin in changed:
        result = check_pin(pin, waivers, today, fixtures, with_latest=False)
        for cve in result["confirmed"]:
            if cve.get("waived_until"):
                print(f"[deps-watch] waived: {pin['name']} "
                      f"{pin['version']}: {cve['id']} ({cve['severity']}) "
                      f"waived until {cve['waived_until']}")
                continue
            failures += 1
            print(f"[deps-watch] FAIL: {pin['name']} {pin['version']}: "
                  f"{cve['id']} ({cve['severity']})")
        for cve in result["review"]:
            print(f"[deps-watch] review: {pin['name']} {pin['version']}: "
                  f"{cve['id']} ({cve['severity']}) {cve['summary']}")
    if failures:
        print("[deps-watch] hint: move to a fixed release or add a waiver "
              "with a review date to dev/deps/cve-waivers.txt")
        return 1
    print(f"[deps-watch] PASS: {len(changed)} changed pins, no unwaived CVE")
    return 0


def cve_row(pin, version, cve):
    if cve.get("waived_until"):
        status = f"waived until {cve['waived_until']}"
    elif cve.get("expired_waiver"):
        status = f"waiver expired {cve['expired_waiver']}"
    else:
        status = "open"
    return [pin["name"], version, cve["id"], cve["severity"],
            cve["published"], status, cve["summary"].replace("|", "\\|")]


def write_table(lines, header, rows):
    if not rows:
        lines.append("None.")
        return
    lines.append("| " + " | ".join(header) + " |")
    lines.append("|" + " --- |" * len(header))
    for row in rows:
        lines.append("| " + " | ".join(row) + " |")


def run_report(pins, waivers, today, out_path, fixtures):
    confirmed_rows = []
    review_rows = []
    stale_rows = []
    for pin in pins:
        result = check_pin(pin, waivers, today, fixtures, with_latest=True)
        for cve in result["confirmed"]:
            confirmed_rows.append(cve_row(pin, pin["version"], cve))
        for cve in result["review"]:
            review_rows.append(cve_row(pin, pin["version"], cve))
        if result["stale"]:
            stale_rows.append([pin["name"], pin["version"], result["latest"]])
    open_count = sum(1 for row in confirmed_rows if row[5] == "open")
    lines = [f"Generated {today} by dev/deps/deps-watch.py from "
             f"dev/deps/deps.lock (issue #389).", ""]
    lines.append("## Confirmed CVEs")
    lines.append("")
    write_table(lines,
                ["pin", "version", "CVE", "severity", "published", "status",
                 "summary"],
                confirmed_rows)
    lines.append("")
    lines.append("## Needs review (untagged in NVD)")
    lines.append("")
    write_table(lines,
                ["pin", "version", "CVE", "severity", "published", "status",
                 "summary"],
                review_rows)
    lines.append("")
    lines.append("## Stale pins")
    lines.append("")
    write_table(lines, ["pin", "pinned", "latest"], stale_rows)
    lines.append("")
    lines.append("## Checked")
    lines.append("")
    for pin in pins:
        lines.append(f"- {pin['name']} {pin['version']} — cpe {pin['cpe']}, "
                     f"anitya {pin['anitya']}, search {pin['search']}")
    lines.append("")
    with open(out_path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines))
    print(f"[deps-watch] report: {len(confirmed_rows)} confirmed "
          f"({open_count} open), {len(review_rows)} need review, "
          f"{len(stale_rows)} stale")
    return 0


# --------------------------------------------------------------------------
# Entry point
# --------------------------------------------------------------------------

def parse_args(argv):
    parser = argparse.ArgumentParser(
        description="CVE and staleness watch for dev/deps/deps.lock "
                    "(issue #389).")
    parser.add_argument("--lock", default=os.path.join(HERE, "deps.lock"),
                        help="deps.lock to check (default: next to this "
                             "script)")
    parser.add_argument("--waivers",
                        default=os.path.join(HERE, "cve-waivers.txt"),
                        help="CVE waiver file (default: next to this "
                             "script)")
    parser.add_argument("--today",
                        default=datetime.datetime.now(
                            datetime.timezone.utc).date().isoformat(),
                        help="YYYY-MM-DD used for waiver expiry (default: "
                             "today, UTC)")
    parser.add_argument("--fixtures", default=None,
                        help="read all network responses from files in DIR "
                             "instead of the network")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check-lock", action="store_true",
                      help="offline guard for deps.lock and the waivers")
    mode.add_argument("--pr", metavar="BASE_LOCK",
                      help="PR gate against the base branch's deps.lock")
    mode.add_argument("--report", metavar="OUT.md",
                      help="write the weekly Markdown report to OUT.md")
    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(argv)
    try:
        pins = read_pins(args.lock)
        waivers = read_waivers(args.waivers)
        problems = check_lock(pins, waivers)
        if problems:
            for problem in problems:
                print(f"[deps-watch] FAIL: {problem}")
            return 1
        if args.check_lock:
            return run_check_lock(pins, waivers)
        if not DATE_RE.match(args.today):
            raise WatchError(f"--today must be YYYY-MM-DD, got "
                             f"'{args.today}'")
        today = datetime.date.fromisoformat(args.today)
        if args.pr is not None:
            return run_pr(pins, waivers, today, args.pr, args.fixtures)
        return run_report(pins, waivers, today, args.report, args.fixtures)
    except WatchError as err:
        print(f"[deps-watch] FAIL: {err}", file=sys.stderr)
        return 1
    except OSError as err:
        print(f"[deps-watch] FAIL: {err}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())