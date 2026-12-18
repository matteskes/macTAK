#!/usr/bin/env python3
"""
Guard (issue #152): every Mach-O file under DIR (an app bundle, or a
directory stage-runtime.py filled) loads only what DIR carries or macOS
provides, so it runs on a Mac that never built macTAK.

Fails when a Mach-O file:
  - links a library by an absolute path outside /usr/lib and /System;
  - has an absolute rpath (it could find a library on this Mac only);
  - names an @rpath, @loader_path or @executable_path library that its own
    rpaths don't resolve to a file inside DIR. Each file is checked with its
    own rpaths alone: the engine libraries are dlopen'ed by the JVM, and get
    no help from an executable's. An @executable_path rpath counts only in
    an executable, where it is the file's own directory. In the bundled Java
    runtime (any directory ending in `Contents/runtime/Contents/Home`),
    `@rpath/libjvm.dylib` also resolves to that home's
    `lib/server/libjvm.dylib`, which libjli loads first (#388).

Warns (never fails) on any Mach-O file, including one stored inside a
.jar, whose minos is newer than macOS 27.0, macTAK's floor (issue #386).

Usage: check-bundle.py DIR   (exit 0 PASS, 1 FAIL, 2 usage)
"""
import os
import subprocess
import sys
import tempfile
import zipfile

THIN_MAGIC = {b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe"}
FAT_MAGIC = b"\xca\xfe\xba\xbe"
# A Java class file starts with the same 0xCAFEBABE as a fat Mach-O; the next
# four bytes tell them apart: a fat file's architecture count is small, a
# class file's version (minor, major) is at least 45.
MAX_FAT_ARCHS = 30
FLOOR = (27, 0)   # macTAK's oldest supported macOS
RUNTIME_HOME = os.sep + "Contents/runtime/Contents/Home"


def is_macho_head(head):
    if head[:4] in THIN_MAGIC:
        return True
    return head[:4] == FAT_MAGIC and 0 < int.from_bytes(head[4:8], "big") < MAX_FAT_ARCHS


def is_macho(path):
    try:
        with open(path, "rb") as f:
            head = f.read(8)
    except OSError:
        return False
    return is_macho_head(head)


def is_executable(path):
    header = subprocess.run(["otool", "-hv", path], capture_output=True, text=True).stdout.split()
    return "EXECUTE" in header


def load_commands(path):
    out = subprocess.run(["otool", "-l", path], capture_output=True, text=True).stdout
    deps, rpaths, cmd = [], [], None
    for line in out.splitlines():
        line = line.strip()
        if line.startswith("cmd "):
            cmd = line.split()[1]
        elif line.startswith("name ") and cmd in ("LC_LOAD_DYLIB", "LC_LOAD_WEAK_DYLIB", "LC_REEXPORT_DYLIB"):
            deps.append(line.split()[1])
        elif line.startswith("path ") and cmd == "LC_RPATH":
            rpaths.append(line.split()[1])
    return deps, rpaths


def minos_versions(path):
    """One minos tuple per architecture slice, from `otool -l`."""
    out = subprocess.run(["otool", "-l", path], capture_output=True, text=True).stdout
    versions, cmd = [], None
    for line in out.splitlines():
        line = line.strip()
        if line.startswith("cmd "):
            cmd = line.split()[1]
        elif cmd == "LC_BUILD_VERSION" and line.startswith("minos "):
            versions.append(tuple(int(x) for x in line.split()[1].split(".")))
        elif cmd == "LC_VERSION_MIN_MACOSX" and line.startswith("version "):
            versions.append(tuple(int(x) for x in line.split()[1].split(".")))
    return versions


def jar_machos(jar_path):
    """Yield (entry_name, tmp_path) for every Mach-O entry of the jar, in
    one temp directory the caller may read while the generator lives."""
    try:
        zf = zipfile.ZipFile(jar_path)
    except zipfile.BadZipFile:
        return
    with zf, tempfile.TemporaryDirectory() as tmpdir:
        for index, info in enumerate(zf.infolist()):
            with zf.open(info) as entry:
                if not is_macho_head(entry.read(8)):
                    continue
            # a safe name of our own, never the entry's
            tmp = os.path.join(tmpdir, "%d.bin" % index)
            with open(tmp, "wb") as f:
                f.write(zf.read(info))
            yield info.filename, tmp


def system(p):
    return p.startswith("/usr/lib/") or p.startswith("/System/")


def main(argv):
    if len(argv) != 1 or not os.path.isdir(argv[0]):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    top = os.path.realpath(argv[0])
    files = []
    for dirpath, _, names in os.walk(top):
        for n in names:
            p = os.path.join(dirpath, n)
            if not os.path.islink(p) and is_macho(p):
                files.append(p)
    failures = []
    for path in files:
        rel = os.path.relpath(path, top)
        here = os.path.dirname(path)
        deps, rpaths = load_commands(path)
        for rp in rpaths:
            if not rp.startswith(("@loader_path", "@executable_path")):
                failures.append("%s: absolute rpath %s" % (rel, rp))
        # @executable_path is the file's own directory only in an executable
        # (the app, since G3.2d links commo through it); in a library it
        # depends on the process, and the JVM loads the engine's
        prefixes = ("@loader_path", "@executable_path") if is_executable(path) else ("@loader_path",)
        expanded = [here + rp[rp.index("_path") + len("_path"):] for rp in rpaths if rp.startswith(prefixes)]
        for name in deps:
            if system(name):
                continue
            if name.startswith("/"):
                failures.append("%s: links %s by an absolute path" % (rel, name))
                continue
            if name.startswith("@rpath/"):
                candidates = [os.path.join(rp, name[len("@rpath/"):]) for rp in expanded]
                # libjli loads libjvm before the runtime's rpaths resolve, so
                # @rpath/libjvm.dylib also means the bundled home's
                # lib/server/libjvm.dylib (#388).
                if name == "@rpath/libjvm.dylib" and RUNTIME_HOME + os.sep in path:
                    candidates.append(os.path.join(
                        path[:path.index(RUNTIME_HOME) + len(RUNTIME_HOME)], "lib", "server", "libjvm.dylib"))
            elif name.startswith("@loader_path/"):
                candidates = [os.path.join(here, name[len("@loader_path/"):])]
            else:
                continue   # @executable_path: the executable's, checked where it is one
            found = [os.path.realpath(c) for c in candidates if os.path.exists(c)]
            if not found:
                failures.append("%s: %s resolves to nothing (rpaths %s)" % (rel, name, rpaths or "none"))
            elif not found[0].startswith(top + os.sep):
                failures.append("%s: %s resolves outside %s, to %s" % (rel, name, top, found[0]))
    # warn (never fail) on Mach-O files built for a macOS newer than FLOOR,
    # including the ones stored inside .jar files
    too_new = []
    for path in files:
        vers = minos_versions(path)
        if vers and max(vers) > FLOOR:
            too_new.append((os.path.relpath(path, top), max(vers)))
    for dirpath, _, names in os.walk(top):
        for n in names:
            p = os.path.join(dirpath, n)
            if not n.endswith(".jar") or os.path.islink(p):
                continue
            for entry, tmp in jar_machos(p):
                vers = minos_versions(tmp)
                if vers and max(vers) > FLOOR:
                    too_new.append(("%s!%s" % (os.path.relpath(p, top), entry), max(vers)))
    if too_new:
        print("[bundle] WARN: %d Mach-O files need a macOS newer than 27.0 (macTAK's floor):" % len(too_new))
        for label, version in too_new:
            print("    %s: minos %s" % (label, ".".join(str(v) for v in version)))
    if failures:
        print("[bundle] FAIL:")
        for f in failures:
            print("    " + f)
        return 1
    print("[bundle] PASS: %d Mach-O files in %s load only what it carries and macOS provides"
          % (len(files), top))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
