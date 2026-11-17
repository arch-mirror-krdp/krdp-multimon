#!/usr/bin/python3
"""Work out which source packages to rebuild on Ubuntu 26.04 to get Qt 6.11 / KF6 / Plasma 6.8.

usage (inside krdp-ubuntu): plan.py BOX_PKGLIST PLASMA_VERSION > plan.json
Rebuild set = Plasma/Qt/KF6 sources with a binary on the box (taken from Debian sid, Plasma bumped to
PLASMA_VERSION tarballs), plus every box source that is tied to Qt's private ABI, plus whatever
newer build-deps those need from sid. Output is in build order (waves of mutually independent sources).
"""
import glob, json, re, sys, urllib.request
import logging
import apt_pkg
from debian import deb822
from debian.deb822 import PkgRelation

apt_pkg.init()
logging.disable(logging.WARNING)   # python-debian warns on every empty relation field
vcmp = apt_pkg.version_compare
NEEDS_DOCS = {"kf6-extra-cmake-modules",   # .install lists generated man pages
              "pyqt6"}                     # rules edit examples that dh_installexamples skips under nodoc

def profiles(name):
    # nodoc keeps doc toolchains (qdoc, newer sphinx) out of the build graph
    return {"nocheck"} if name in NEEDS_DOCS else {"nocheck", "nodoc"}
box = {l.split(":")[0].strip() for l in open(sys.argv[1]) if l.strip()}
plasma_ver = sys.argv[2]

def sources(pattern):
    out = {}
    for f in glob.glob(f"/var/lib/apt/lists/{pattern}"):
        for s in deb822.Sources.iter_paragraphs(open(f, encoding="utf-8")):
            old = out.get(s["Package"])
            if not old or vcmp(s["Version"], old["Version"]) > 0:
                out[s["Package"]] = s
    return out

ub_src = sources("*ubuntu_dists_resolute*_source_Sources")
sid_src = sources("*debian_dists_sid_main_source_Sources")

# resolute binaries: name -> [(version, source)], provides included
ub_bin = {}
for f in glob.glob("/var/lib/apt/lists/*ubuntu_dists_resolute*binary-amd64_Packages"):
    for p in deb822.Packages.iter_paragraphs(open(f, encoding="utf-8")):
        src = p.get("Source", p["Package"]).split()[0]
        ub_bin.setdefault(p["Package"], []).append((p["Version"], src))
        for prov in PkgRelation.parse_relations(p["Provides"]) if "Provides" in p else []:
            for a in prov:
                ub_bin.setdefault(a["name"], []).append((a["version"][1] if a["version"] else None, src))
        if any(a["name"].startswith("qt6-") and a["name"].endswith("private-abi")
               for r in PkgRelation.parse_relations(p.get("Depends", "")) for a in r):
            ub_bin.setdefault("@private-abi", []).append((p["Package"], src))

# sid binary index (metadata only): provides -> sources, so virtual build-deps resolve too
sid_prov = {}
prov_by_src = {}   # sid source -> [(provided name, version)]
dev_depends = {}   # sid source -> Depends of its -dev binaries (hand-written, survive a rebuild)
for f in glob.glob("/var/lib/apt/lists/*debian_dists_sid_main_binary-amd64_Packages"):
    for p in deb822.Packages.iter_paragraphs(open(f, encoding="utf-8")):
        src = p.get("Source", p["Package"]).split()[0]
        if p["Package"].endswith("-dev") and "Depends" in p:
            dev_depends.setdefault(src, []).extend(PkgRelation.parse_relations(p["Depends"]))
        for prov in PkgRelation.parse_relations(p["Provides"]) if "Provides" in p else []:
            for a in prov:
                sid_prov.setdefault(a["name"], []).append((a["version"][1] if a["version"] else None, src))
                prov_by_src.setdefault(src, []).append((a["name"], a["version"][1] if a["version"] else None))

def binaries(s):
    return set(s["Binary"].replace(",", " ").split())

TARBALL_TO_SOURCE = {"spectacle": "kde-spectacle", "union": "plasma-union"}
# build-deps the packaging doesn't declare precisely enough for a 26.04 base
EXTRA_BUILD_DEPS = {"kinfocenter": "qt6-graphs-dev, qt6-quick3d-dev",  # Qt6GraphsConfig needs Quick3D
                    "krdp": "libei-dev (>= 1.6)",
                    # sid's kate needs the Qt6/CMake-config build of SingleApplication (3.5.6)
                    "kate": "libsingleapplication-dev (>= 3.5.6)",
                    "kde-spectacle": "kquickimageeditor-dev (>= 0.7)",
                    "kquickimageeditor": "qt6-shadertools-dev, libhwy-dev (>= 1.3.0)",  # new in 0.7
                    "plasma-workspace": "kde-style-union (>= 6.8)",  # Union is required since 6.8
                    "plasma-union": "zlib1g-dev",  # new in 6.8
                    "xdg-desktop-portal-kde": "libpipewire-0.3-dev, libkpipewire-dev",  # new in 6.8
                    "plasma-desktop": "libpolkit-qt6-1-dev",  # new in 6.8
                    "pyqt6": "python3-pyqt6.sip (>= 13.13)",  # runtime dep; listed so pyqt6-sip gets rebuilt first
}
# Union's CSS input needs cxx-rust-cssparser, i.e. a few hundred newer Rust crates. Union is only
# used by the Style KCM in 6.8, so it is built without that input (build-one.sh turns it off).
DROP_BUILD_DEPS = {"plasma-union": {"libcxx-rust-cssparser-dev"}}
# non-Plasma packages that need a newer upstream than Debian has; the tarball hash is pinned
UPSTREAM_BUMPS = {"libei": dict(version="1.6.0", sha256="5ed6078fa63afd554cc04b1001675615da0ed8fe23b80492ab63403140b5a830",
                                tarball="https://gitlab.freedesktop.org/libinput/libei/-/archive/1.6.0/libei-1.6.0.tar.bz2"),
                  # KDE-signed (Noah Davis) tarball, checked with gpgv before pinning
                  "kquickimageeditor": dict(version="0.7.0", sha256="56789a323250a52cfaa14175c6836e66cef9f2fbb4e56f8cac9f526c243633ae",
                                tarball="https://download.kde.org/stable/kquickimageeditor/kquickimageeditor-0.7.0.tar.xz")}
plasma_tarballs = set(re.findall(r'href="([a-z0-9-]+)-' + re.escape(plasma_ver) + r'\.tar\.xz"',
             urllib.request.urlopen(f"https://download.kde.org/stable/plasma/{plasma_ver}/").read().decode()))
plasma = {TARBALL_TO_SOURCE.get(t, t): t for t in plasma_tarballs}

# not part of Plasma 6.8 (its KCM lives in plasma-desktop); the old package goes away on upgrade
EXCLUDE = {"wacomtablet"}
chosen = {}   # source -> dict(origin, version, upstream)
def choose(name, why):
    if name in chosen or name in EXCLUDE:
        return
    sid, ub = sid_src.get(name), ub_src.get(name)
    if name in UPSTREAM_BUMPS and sid:
        b = UPSTREAM_BUMPS[name]
        chosen[name] = dict(origin="sid", version=f"{b['version']}-0mm1", upstream=b["version"],
                            tarball=b["tarball"], sha256=b["sha256"], why=why)
    elif name == "plasma-version" and sid:
        # Debian-native; provides plasma-version-base-MAJOR.MINOR from its own version
        chosen[name] = dict(origin="sid", version=plasma_ver, why=why)
    elif name in plasma and sid:
        epoch = sid["Version"].split(":")[0] + ":" if ":" in sid["Version"] else ""
        chosen[name] = dict(origin="sid", version=f"{epoch}{plasma_ver}-0mm1", upstream=plasma_ver,
                            tarball=plasma[name], why=why)
    elif sid and (not ub or vcmp(sid["Version"], ub["Version"]) >= 0):
        chosen[name] = dict(origin="sid", version=sid["Version"] + "+mm1", why=why)
    elif ub:
        chosen[name] = dict(origin="resolute", version=ub["Version"] + "+mm1", why=why)
    else:
        print(f"warning: no source for {name} ({why})", file=sys.stderr)

box_src = {src for b in box for _, src in ub_bin.get(b, []) if b in ub_bin}
for s in sorted(box_src):
    if s in plasma or s.startswith(("qt6-", "kf6-")) or s == "extra-cmake-modules":
        choose(s, "on box, stack")
for b, src in ub_bin.get("@private-abi", []):
    if b in box:
        choose(src, f"{b} uses Qt private ABI")
for s in ("krdp", "kwin", "plasma-workspace", "kpipewire", "libei"):
    choose(s, "krdp-multimon needs it")

def src_paragraph(name):
    return (sid_src if chosen[name]["origin"] == "sid" else ub_src)[name]

def version_of(name):
    return chosen[name].get("upstream") and chosen[name]["version"] or src_paragraph(name)["Version"]

def active(rel, name):
    if rel.get("arch") and not any(en == (a in ("amd64", "any", "linux-any")) for en, a in rel["arch"]):
        return False
    if rel.get("restrictions"):
        return any(all((p in profiles(name)) == en for en, p in grp) for grp in rel["restrictions"])
    return True

def satisfied(alt, ver):
    if not alt["version"]:
        return True
    if ver is None:
        return False
    op, want = alt["version"]
    c = vcmp(ver, want)
    return {"<<": c < 0, "<=": c <= 0, "=": c == 0, ">=": c >= 0, ">>": c > 0}[op]

priv_src = {src for _, src in ub_bin.get("@private-abi", [])}
sid_by_bin = {}
for n, p in sid_src.items():
    for b in binaries(p):
        sid_by_bin.setdefault(b, []).append(n)

def effective_version(n):
    """Version a sid source would get if chosen (Plasma sources are bumped to the new release)."""
    v = sid_src[n]["Version"]
    if n in plasma:
        return (v.split(":")[0] + ":" if ":" in v else "") + f"{plasma_ver}-0mm1"
    return v

def build_deps(name):
    """Sources in the set that must be built before name; pulls newer build-deps from sid."""
    s = src_paragraph(name)
    deps = set()
    # Rust crates: a -dev package's dependencies on other crate -dev packages are what builds against it
    # need (Debian ships crates as source). Other -dev deps already resolve on 26.04 and would loop.
    dev_rels = [alts for alts in dev_depends.get(name, []) if all(a["name"].startswith("librust-") for a in alts)] \
        if name.startswith(("rust-", "cxx-rust-")) else []
    rels = dev_rels + PkgRelation.parse_relations(", ".join([s[f] for f in
                                       ("Build-Depends", "Build-Depends-Arch", "Build-Depends-Indep") if f in s]
                                       + ([EXTRA_BUILD_DEPS[name]] if name in EXTRA_BUILD_DEPS else [])))
    for alts in rels:
        alts = [a for a in alts if active(a, name) and a["name"] not in DROP_BUILD_DEPS.get(name, ())]
        if not alts:
            continue
        inset = [o for a in alts for o in chosen if o != name and (
                     (a["name"] in binaries(src_paragraph(o)) and satisfied(a, version_of(o)))
                     or (chosen[o]["origin"] == "sid"
                         and any(n == a["name"] and satisfied(a, v) for n, v in prov_by_src.get(o, []))))]
        if inset:
            deps.add(inset[0]); continue
        # 26.04 binaries of a source being rebuilt are replaced by the rebuild, so they don't count
        ub_hits = [src for a in alts for v, src in ub_bin.get(a["name"], []) if satisfied(a, v) and src not in chosen]
        if ub_hits:
            # a 26.04 package tied to Qt 6.10's private ABI can't be installed next to the new Qt
            if all(src in priv_src for src in ub_hits):
                choose(ub_hits[0], f"build-dep of {name} tied to Qt private ABI")
                deps.add(ub_hits[0])
            continue
        hit = [n for a in alts for n in sid_by_bin.get(a["name"], []) if satisfied(a, effective_version(n))]
        hit += [n for a in alts for v, n in sid_prov.get(a["name"], []) if n in sid_src and satisfied(a, v)]
        if hit:
            choose(hit[0], f"newer build-dep of {name}: {alts[0]['name']} {alts[0]['version']}")
            deps.add(hit[0])
        else:
            print(f"warning: {name}: unsatisfiable build-dep {[(a['name'], a['version']) for a in alts]}", file=sys.stderr)
    return deps

seen = 0
while seen != len(chosen):          # closure: keep going while sid pulls add sources
    seen = len(chosen)
    for n in list(chosen):
        build_deps(n)
edges = {n: build_deps(n) for n in chosen}
# bumped Plasma packages depend on plasma-version-base-<new>, which only the rebuilt plasma-version provides
choose("plasma-version", "Plasma packages depend on plasma-version-base-" + ".".join(plasma_ver.split(".")[:2]))
edges.setdefault("plasma-version", build_deps("plasma-version"))
for n in chosen:
    if chosen[n].get("upstream"):
        edges[n].add("plasma-version")

waves, done = [], set()
while len(done) < len(chosen):
    ready = sorted(n for n in chosen if n not in done and edges.get(n, set()) <= done)
    if not ready:   # cycle: take the one with fewest unbuilt deps
        n = min((n for n in chosen if n not in done), key=lambda n: len(edges[n] - done))
        print(f"warning: cycle, building {n} before {sorted(edges[n] - done)}", file=sys.stderr)
        ready = [n]
    waves.append(ready); done |= set(ready)
json.dump({"waves": waves, "sources": {n: dict(chosen[n], srcversion=src_paragraph(n)["Version"], deps=sorted(edges[n]),
                                              extra_build_deps=EXTRA_BUILD_DEPS.get(n, ""),
                                              profiles=" ".join(sorted(profiles(n))))
                                       for n in chosen}}, sys.stdout, indent=1)
