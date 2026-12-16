#!/usr/bin/env python3
"""
Guard (issue #386 PR f review): the OSV waivers for build- and test-only
jars must never cover a jar the app ships.

dev/g1/kernel/gradle/osv-scanner.toml waives two kinds of advisory:

  - [[IgnoredVulns]], by advisory id: the shipped jars held at ATAK 5.5's
    pins (issue #399). An id-only waiver hides that advisory wherever it
    turns up, so it is only for jars the app ships anyway.
  - [[PackageOverrides]], by Maven coordinate and version: build- and
    test-only jars. Each one hides every advisory for that jar, so the jar
    must not ship.

Checks:
  - every override is a Maven package, group:artifact plus an exact
    version, with vulnerability.ignore, an effectiveUntil date and a reason;
  - its artifact-version.jar is not in licenses/engine-jars.txt (the jars
    the app ships; check-licenses.py --bundle holds the bundle to it);
  - it names a component pinned in verification-metadata.xml (no stale
    overrides);
  - no [[IgnoredVulns]] waiver calls its jar build/test-only: those go in
    [[PackageOverrides]].

supply-chain.yml runs this before the OSV scan; make lint runs it too.

Usage: check-osv-waivers.py   (exit 0 PASS, 1 FAIL)
"""
import datetime
import os
import re
import sys
import tomllib

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
GRADLE = os.path.join(ROOT, "dev", "g1", "kernel", "gradle")
TOML = os.path.join(GRADLE, "osv-scanner.toml")
META = os.path.join(GRADLE, "verification-metadata.xml")
SHIPPED = os.path.join(ROOT, "licenses", "engine-jars.txt")


def main():
    with open(TOML, "rb") as f:
        config = tomllib.load(f)
    with open(META) as f:
        pinned = set(re.findall(r'<component group="([^"]+)" name="([^"]+)" version="([^"]+)"', f.read()))
    with open(SHIPPED) as f:
        shipped = {line.strip() for line in f if line.strip()}

    failures = []
    overrides = config.get("PackageOverrides", [])
    for i, o in enumerate(overrides, 1):
        label = "PackageOverrides #%d (%s %s)" % (i, o.get("name", "?"), o.get("version", "?"))
        if o.get("ecosystem") != "Maven":
            failures.append("%s: ecosystem must be \"Maven\"" % label)
        name, version = o.get("name", ""), o.get("version", "")
        if name.count(":") != 1 or not version:
            failures.append("%s: needs name = \"group:artifact\" and an exact version" % label)
            continue
        if o.get("ignore"):
            failures.append("%s: ignore = true drops the package from the scan; use vulnerability.ignore" % label)
        if o.get("vulnerability", {}).get("ignore") is not True:
            failures.append("%s: needs vulnerability.ignore = true" % label)
        if not isinstance(o.get("effectiveUntil"), datetime.date):
            failures.append("%s: needs an effectiveUntil date" % label)
        if not o.get("reason"):
            failures.append("%s: needs a reason" % label)
        group, artifact = name.split(":")
        if "%s-%s.jar" % (artifact, version) in shipped:
            failures.append("%s: %s-%s.jar ships in the app (licenses/engine-jars.txt); "
                            "waive its advisories by id in the shipped section" % (label, artifact, version))
        if (group, artifact, version) not in pinned:
            failures.append("%s: not pinned in verification-metadata.xml (stale?)" % label)

    for w in config.get("IgnoredVulns", []):
        if re.search(r"build/test|not shipped", w.get("reason", "")):
            failures.append("IgnoredVulns %s: a build/test-only jar's waiver goes in [[PackageOverrides]]"
                            % w.get("id", "?"))

    if failures:
        for f in failures:
            print("[osv-waivers] FAIL: " + f, file=sys.stderr)
        return 1
    print("[osv-waivers] PASS: %d package overrides, none for a shipped jar; %d advisory waivers"
          % (len(overrides), len(config.get("IgnoredVulns", []))))
    return 0


if __name__ == "__main__":
    sys.exit(main())
