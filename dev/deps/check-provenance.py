#!/usr/bin/env python3
"""
Guard: every library the app bundle ships is macTAK's own build or an
allowlisted Homebrew package.

dev/deps/stage-runtime.py writes DEST/RUNTIME-MANIFEST.txt, one line per
staged library: its name, its sha256 and the file it was copied from. This
check fails when that file is:

  - a Homebrew package that dev/deps/homebrew-allowlist.txt no longer lists,
    while issue #386 moves each package to a dev/deps build from upstream
    source (the last PR of #386 deletes the allowlist);
  - neither Homebrew's nor one of macTAK's own build trees (dev/deps/dist,
    dev/g1/native-dist, dev/g2/gdal-java-dist);
  - ANGLE (libEGL.dylib, libGLESv2.dylib) copied from an Electron app rather
    than built by dev/g2/build-angle.sh.

Usage: check-provenance.py MANIFEST [ANGLE_PROVENANCE]   (exit 0 PASS, 1 FAIL, 2 usage)
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))
# macTAK's own build trees. A manifest may have been written on another
# machine, so the part of a source in front of these is not this checkout's
# ROOT: a source counts as our own when it contains one of them, wherever it
# sits.
OWN_BUILDS = ("/dev/deps/dist/", "/dev/g1/native-dist/", "/dev/g2/gdal-java-dist/")
ANGLE_LIBS = ("libEGL.dylib", "libGLESv2.dylib")


def manifest_libraries(path):
    """(name, digest, source) for every library the manifest lists."""
    entries = []
    with open(path) as f:
        for line in f:
            if not line.strip() or line.startswith("#"):
                continue
            name, digest, source = line.split(None, 2)
            entries.append((name, digest, source.strip()))
    return entries


def allowed_packages(path):
    """The Homebrew packages the allowlist still permits."""
    with open(path) as f:
        return {line.strip() for line in f if line.strip() and not line.startswith("#")}


def angle_failure(path):
    """Why ANGLE at `path` can't ship, or None when it is a source build."""
    if not os.path.exists(path):
        return "ANGLE: no %s (stage ANGLE with make angle-from-source)" % path
    with open(path) as f:
        lines = [line.strip() for line in f]
    if any(line.startswith("source_app:") for line in lines) or \
            not any(line.startswith("angle_rev:") for line in lines):
        return ("ANGLE: %s is not a source build (dev/g2/build-angle.sh): "
                "Electron's prebuilt ANGLE can't ship (issue #386); run make angle-from-source"
                % path)
    return None


def main(argv):
    if not 1 <= len(argv) <= 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    angle = argv[1] if len(argv) > 1 else os.path.join(ROOT, "dev", "g2", "angle-dist", "PROVENANCE.txt")
    allowlist = os.environ.get("MACTAK_HOMEBREW_ALLOWLIST",
                               os.path.join(ROOT, "dev", "deps", "homebrew-allowlist.txt"))
    entries = manifest_libraries(argv[0])
    allowed = allowed_packages(allowlist)
    failures, shipped = [], set()
    angle_checked = False
    for name, _, source in entries:
        if name in ANGLE_LIBS and not angle_checked:   # one ANGLE verdict, not one per library
            angle_checked = True
            why = angle_failure(angle)
            if why:
                failures.append(why)
        if source.startswith("homebrew "):
            package, _, version = source[len("homebrew "):].strip().partition(" ")
            shipped.add(package)
            if package not in allowed:
                failures.append("%s: Homebrew's %s %s, not on dev/deps/homebrew-allowlist.txt "
                                "(build it in dev/deps, issue #386)" % (name, package, version))
        elif not any(build in source for build in OWN_BUILDS):
            failures.append("%s: from %s, which is not one of macTAK's own builds" % (name, source))
    idle = sorted(allowed - shipped)
    if idle:
        print("[provenance] note: allowlisted but not shipped: %s" % " ".join(idle))
    if failures:
        print("[provenance] FAIL:")
        for failure in sorted(set(failures)):
            print("    " + failure)
        return 1
    print("[provenance] PASS: %d libraries, all macTAK's own builds or allowlisted Homebrew "
          "packages (%d still Homebrew: %s)"
          % (len(entries), len(shipped), " ".join(sorted(shipped))))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
