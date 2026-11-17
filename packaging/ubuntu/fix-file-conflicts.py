#!/usr/bin/python3
"""Add Replaces/Breaks for files that move between packages relative to Ubuntu 26.04.

usage (inside krdp-ubuntu): fix-file-conflicts.py /repo
Debian's packaging (what the stack is rebuilt from) splits files differently than Ubuntu's, so an
upgrade hits "trying to overwrite ... which is also in package X". For every file a rebuilt package
ships that 26.04 has in another package X, the rebuilt package gets Replaces/Breaks: X (<< next),
where next sorts just above X's 26.04 version. Debs are repacked in place; reruns are no-ops.
"""
import glob, gzip, os, re, subprocess, sys, tempfile, urllib.request
import apt_pkg

apt_pkg.init()
repo = sys.argv[1]
MIRROR = "http://archive.ubuntu.com/ubuntu/dists"

def run(*cmd):
    return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout

debs = sorted(d for d in glob.glob(f"{repo}/*.deb") if "-dbgsym_" not in d)
ours = {}          # deb -> (package, files)
wanted = set()
for d in debs:
    pkg = run("dpkg-deb", "-f", d, "Package").strip()
    files = {l.split(None, 5)[5].split(" -> ")[0].lstrip("./") for l in run("dpkg-deb", "-c", d).splitlines()
             if not l.startswith("d")}
    ours[d] = (pkg, files)
    wanted |= files
our_names = {p for p, _ in ours.values()}

owners = {}        # path -> {26.04 packages}
for suite in ("resolute", "resolute-updates"):
    with urllib.request.urlopen(f"{MIRROR}/{suite}/Contents-amd64.gz") as r, gzip.open(r, "rt") as f:
        for line in f:
            path, _, locs = line.rstrip("\n").rpartition(" ")
            path = path.strip()
            if path in wanted:
                owners.setdefault(path, set()).update(l.rsplit("/", 1)[-1] for l in locs.split(","))

ub_version = {}    # 26.04 package -> newest version
for f in glob.glob("/var/lib/apt/lists/*ubuntu_dists_resolute*binary-amd64_Packages") + \
         glob.glob("/var/lib/apt/lists/*ubuntu_dists_resolute*binary-all_Packages"):
    pkg = None
    for line in open(f, encoding="utf-8"):
        if line.startswith("Package: "):
            pkg = line[9:].strip()
        elif line.startswith("Version: ") and pkg:
            v = line[9:].strip()
            if pkg not in ub_version or apt_pkg.version_compare(v, ub_version[pkg]) > 0:
                ub_version[pkg] = v

def add_relation(control, field, rels):
    """Add rels to field; an existing clause on the same package is replaced if its bound is too low."""
    m = re.search(rf"^{field}: (.*)$", control, re.M)
    clauses = [c.strip() for c in m.group(1).split(",")] if m else []
    for rel in rels:
        name, bound = rel.split()[0], rel.split("<< ")[1].rstrip(")")
        hit = [i for i, c in enumerate(clauses) if c.split()[0] == name]
        if not hit:
            clauses.append(rel)
            continue
        old = clauses[hit[0]]
        old_bound = re.search(r"<<\s*([^)]+)\)", old)
        # unversioned clauses already cover everything; raise "<< X" when X doesn't cover 26.04
        if old_bound and apt_pkg.version_compare(old_bound.group(1).strip(), bound) < 0:
            clauses[hit[0]] = rel
    line = f"{field}: " + ", ".join(clauses)
    if m:
        return control[:m.start()] + line + control[m.end():]
    return control.rstrip("\n") + "\n" + line + "\n" if clauses else control

changed = 0
for d, (pkg, files) in ours.items():
    others = {o for f in files for o in owners.get(f, ()) if o != pkg and o in ub_version}
    if not others:
        continue
    # "+mm0" sorts after the 26.04 version and before every rebuilt (+mm1 / -0mm1) version
    rels = sorted(f"{o} (<< {ub_version[o]}+mm0)" for o in others)
    with tempfile.TemporaryDirectory() as t:
        run("dpkg-deb", "-R", d, t)
        cf = os.path.join(t, "DEBIAN", "control")
        control = open(cf).read()
        new = add_relation(add_relation(control, "Replaces", rels), "Breaks", rels)
        if new == control:
            continue
        open(cf, "w").write(new)
        run("dpkg-deb", "--root-owner-group", "-b", t, d)
    changed += 1
    print(f"{pkg}: Replaces/Breaks {', '.join(sorted(others))}")
print(f"{changed} packages updated")
