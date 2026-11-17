#!/bin/bash
# Rebuild Qt 6.11 / KF6 / Plasma 6.8 + krdp-multimon for Ubuntu 26.04, entirely in containers.
# usage: packaging/ubuntu/build-stack.sh box-pkglist.txt [parallel-builds]
#   box-pkglist.txt = `dpkg-query -W -f '${Package}\n'` from the Ubuntu box
# out: dist/ubuntu/repo (flat apt repo) + box.sh; logs in dist/ubuntu/logs. Re-run to resume.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
OUT=$PWD/dist/ubuntu
PLASMA=6.8.3

if [ "${1:-}" = --one ]; then   # make recipe: build one source package
  shift; n=$1 sv=$2 v=$3 up=${4:-} tb=${5:-}; shift $(( $# < 5 ? $# : 5 ))
  [ -e "$OUT/done/${n}_$v" ] && exit 0
  echo "build $n $v"
  if docker run --rm -e EXTRA_BDEPS -e UPSTREAM_SHA256 -e PROFILES -e JOBS=$(( $(nproc) * 2 / J )) -v "$OUT/repo":/repo:z \
       -v "$OUT/build-one.sh":/build-one.sh:ro,z -v "$OUT/fixup-missing.py":/fixup-missing.py:ro,z $EXTRA krdp-ubuntu \
       /build-one.sh "$n" "$sv" "$v" $up $tb > "$OUT/logs/$n.log" 2>&1; then
    touch "$OUT/done/${n}_$v"
  else
    echo "FAILED $n (dist/ubuntu/logs/$n.log)"; exit 1
  fi
  exit 0
fi

LIST=$(realpath "$1"); export J=${2:-3} EXTRA=
SHA=$(git rev-parse --short HEAD)
mkdir -p "$OUT"/{repo,logs,done}
[ -f "$OUT/repo/Packages" ] || touch "$OUT/repo/Packages"
docker build -q -t krdp-ubuntu packaging/ubuntu >/dev/null
cp packaging/ubuntu/build-one.sh packaging/ubuntu/fixup-missing.py "$OUT/"   # snapshot: editing the script mid-run must not hit running builds
cp packaging/ubuntu/build-stack.sh "$OUT/build-stack.sh"

[ -f "$OUT/plan.json" ] || docker run --rm -v "$LIST":/list:ro,Z -v "$PWD/packaging/ubuntu/plan.py":/plan.py:ro,Z krdp-ubuntu \
  python3 /plan.py /list $PLASMA > "$OUT/plan.json"

# one make target per source package, depending on the sources it build-depends on
python3 - "$OUT/plan.json" "$OUT/build-stack.sh" <<'PY' > "$OUT/Makefile"
import json, sys
d = json.load(open(sys.argv[1]))
print("all:", " ".join(d["sources"]))
print(".PHONY: all", " ".join(d["sources"]))
for n, s in d["sources"].items():
    print(f"{n}:", " ".join(s["deps"]))
    print(f"\t@EXTRA_BDEPS='{s.get('extra_build_deps', '')}' UPSTREAM_SHA256='{s.get('sha256', '')}' PROFILES='{s.get('profiles', 'nocheck nodoc')}' bash {sys.argv[2]} --one {n} '{s['srcversion']}' '{s['version']}' {s.get('upstream', '')} {s.get('tarball', '')}")
PY
make -k -j"$J" -f "$OUT/Makefile" all 2>&1 | grep --line-buffered -v "^make.*Error\|Target .* not remade" || true

# the fork, on top of the rebuilt stack (stock krdp $PLASMA stays in the repo for reverting)
if [ -e "$OUT/done/krdp_$PLASMA-0mm1" ]; then
  git archive --format=tar --prefix=krdp-$PLASMA/ HEAD | xz -T0 > "$OUT/krdp-fork.tar.xz"
  eval "$(python3 -c "import json,shlex;k=json.load(open('$OUT/plan.json'))['sources']['krdp']
print('KRDP_SRC=' + shlex.quote(k['srcversion']), 'EXTRA_BDEPS=' + shlex.quote(k['extra_build_deps']),
      'PROFILES=' + shlex.quote(k['profiles']))")"
  EXTRA="-v $OUT/krdp-fork.tar.xz:/fork:ro,z" EXTRA_BDEPS=$EXTRA_BDEPS PROFILES=$PROFILES \
    bash "$OUT/build-stack.sh" --one krdp "$KRDP_SRC" "$PLASMA-0mm1+multimon.$SHA" $PLASMA krdp || true
  rm "$OUT/krdp-fork.tar.xz"
fi

# Debian splits files differently than Ubuntu: add Replaces/Breaks so the upgrade can move them
docker run --rm -v "$OUT/repo":/repo:z -v "$PWD/packaging/ubuntu/fix-file-conflicts.py":/fix.py:ro,z krdp-ubuntu \
  bash -c 'apt-get update -qq && python3 /fix.py /repo && cd /repo && dpkg-scanpackages -m . > .Packages.tmp 2>/dev/null && mv .Packages.tmp Packages'

cp packaging/ubuntu/box.sh "$OUT/"
python3 - "$OUT" <<'PY'
import json, os, sys
out = sys.argv[1]
plan = json.load(open(f"{out}/plan.json"))["sources"]
done = set(os.listdir(f"{out}/done"))
missing = [n for n, s in plan.items() if f"{n}_{s['version']}" not in done]
print(f"done: {len(plan) - len(missing)} of {len(plan)} sources built" + (f"; missing: {' '.join(missing)}" if missing else ""))
PY
