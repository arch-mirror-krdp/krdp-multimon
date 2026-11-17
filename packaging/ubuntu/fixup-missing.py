#!/usr/bin/python3
"""Assign files dh_missing found uninstalled (new in the bumped upstream release) to binary packages.

usage: fixup-missing.py PATH...            (run in the package source dir)
       fixup-missing.py --drop PKG PATTERN   remove a listed pattern the new release no longer installs
       fixup-missing.py --qml                add ${qml6:Depends} to every binary package (dh_qmldeps
                                             from pkg-kde-tools >= 0.22 errors without it at compat 14)
Dev files go to the -dev package; anything else to the package whose .install already has the
longest matching path prefix. Crude, but these are files the old packaging could not know about.
"""
import os, re, sys
from debian import deb822

pkgs = [p["Package"] for p in deb822.Deb822.iter_paragraphs(open("debian/control")) if "Package" in p
        and not re.search(r"-(doc|dbg|dbgsym)$", p["Package"]) and "!nodoc" not in p.get("Build-Profiles", "")]

def entries(pkg):
    try:
        lines = open(f"debian/{pkg}.install").read().splitlines()
    except FileNotFoundError:
        return []
    return [l.split()[0].replace("${DEB_HOST_MULTIARCH}", "x86_64-linux-gnu").lstrip("/")
            for l in lines if l.strip() and not l.startswith("#")]

def common(a, b):
    n = 0
    for x, y in zip(a.split("/"), b.split("/")):
        if x != y:
            break
        n += 1
    return n

if sys.argv[1] == "--qml":
    paras = open("debian/control").read().split("\n\n")
    for i, para in enumerate(paras):
        if not re.search(r"^Package:", para, re.M) or "${qml6:Depends}" in para:
            continue
        if re.search(r"^Depends:", para, re.M):
            paras[i] = re.sub(r"^Depends:[ \t]*", "Depends: ${qml6:Depends}, ", para, count=1, flags=re.M)
        else:
            paras[i] = re.sub(r"^(Package:.*)$", r"\1\nDepends: ${qml6:Depends}", para, count=1, flags=re.M)
    open("debian/control", "w").write("\n\n".join(paras))
    sys.exit(0)

if sys.argv[1] == "--drop":
    pkg, pattern = sys.argv[2], sys.argv[3]
    f = f"debian/{pkg}.install"
    lines = open(f).read().splitlines(keepends=True)
    keep = [l for l in lines if not l.strip() or l.split()[0].replace("${DEB_HOST_MULTIARCH}", "x86_64-linux-gnu").lstrip("/") != pattern]
    open(f, "w").writelines(keep)
    with open("debian/.fixup-dropped", "a") as d:   # remembered so a renamed soname lands in the same package
        d.write(f"{pkg} {pattern}\n")
    print(f"fixup: dropped {pattern} from {pkg} ({len(lines) - len(keep)} lines)")
    sys.exit(0)

dev = next((p for p in pkgs if p.endswith("-dev")), None)
for path in sys.argv[1:]:
    is_dev = (path.endswith(".so") and "/plugins/" not in path and "/qt6/qml/" not in path) or \
             any(k in path for k in ("/include/", "/cmake/", "/pkgconfig/", "/metatypes/"))
    if is_dev and dev:
        target = dev
    else:
        cands = [p for p in pkgs if p != dev] or pkgs
        stem = re.sub(r"\.so(\.\d+)*$", "", os.path.basename(path))
        same_lib = lambda e: re.sub(r"\.so(\.[\d*]+)*$", "", os.path.basename(e)) == stem
        dropped = [l.split() for l in open("debian/.fixup-dropped")] if os.path.exists("debian/.fixup-dropped") else []
        owners = [p for p, e in dropped if same_lib(e)] + [p for p in cands for e in entries(p) if same_lib(e)]
        target = owners[0] if stem != os.path.basename(path) and owners else \
            max(cands, key=lambda p: max((common(path, e) for e in entries(p)), default=0))
    with open(f"debian/{target}.install", "a") as f:
        f.write(path + "\n")
    print(f"fixup: {path} -> {target}")
