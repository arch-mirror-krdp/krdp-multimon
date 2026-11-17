#!/bin/bash
# Consistent snapshots of the full Arch repos (incl. debug) for an offline mirror, with small updates.
#
#   online:   mirror-snapshot.sh sync   ROOT                  # new snapshot (rerun daily/weekly)
#             mirror-snapshot.sh export ROOT BASE|full OUT    # what the offline side lacks, into OUT/
#   offline:  mirror-snapshot.sh apply  ROOT OUT/<stamp>      # rebuild + verify that snapshot there
#
# ROOT/snapshots/<stamp>/ are complete repo trees (serve ROOT/current, a symlink, over http).
# <stamp> is upstream's `lastupdate`, so both sides name the same state the same way.
# Unchanged files are hardlinked between snapshots: each one costs only what changed.
# Old snapshots are never modified, and `current` switches only after a full sha256 check
# against the repo databases, so clients never see a half-updated mirror.
#
# env: REPOS (default: core extra multilib core-debug extra-debug multilib-debug)
#      UPSTREAM (an rsync mirror carrying the -debug repos), KEEP (snapshots kept, default 3)
# Needs bash, rsync, GNU tar, sha256sum, coreutils.
set -euo pipefail
REPOS=${REPOS:-core extra multilib core-debug extra-debug multilib-debug}
UPSTREAM=${UPSTREAM:-rsync://mirrors.kernel.org/archlinux}
KEEP=${KEEP:-3}

verify() {  # DIR: every file every db lists exists with its sha256; bad ones are deleted
  local r d bad
  bad=$(for r in $REPOS; do
    d=$1/$r/os/x86_64
    [ -f "$d/$r.db" ] || { echo "  $d/$r.db: FAILED missing db" >&2; continue; }
    tar -xOf "$d/$r.db" --wildcards '*/desc' | awk -v d="$d" '
      /^%FILENAME%$/ {getline f} /^%SHA256SUM%$/ {getline s; print s "  " d "/" f}'
  done | sha256sum -c --quiet 2>/dev/null | sed -n 's/: FAILED.*$//p')
  for r in $REPOS; do [ -f "$1/$r/os/x86_64/$r.db" ] || bad+=$'\n'"missing db $r"; done
  [ -z "${bad//$'\n'/}" ] && return 0
  echo "$bad" | sed '/^$/d; s/^/  bad or missing: /' >&2
  echo "$bad" | grep -v '^missing db' | xargs -r -d '\n' rm -f
  return 1
}

# NEW STAMP: start from a hardlinked copy of current (rsync replaces files, never edits them in place)
start() { rm -rf "$1"; mkdir -p "$1"; [ -e "$ROOT/current" ] && cp -al "$ROOT/current/." "$1/"; return 0; }

publish() {  # DIR STAMP
  local s=$ROOT/snapshots/$2
  rm -rf "$s"; mv "$1" "$s"; rm -f "$s/lastupdate"; echo "$2" > "$s/lastupdate"  # rm: it may be a hardlink into the previous snapshot
  ln -sfn "snapshots/$2" "$ROOT/current.new" && mv -T "$ROOT/current.new" "$ROOT/current"
  ls -1 "$ROOT/snapshots" | sort -n | head -n -"$KEEP" | sed "s|^|$ROOT/snapshots/|" | xargs -r rm -rf
  echo "current = $2 ($(date -ud @"$2")), $(du -sh "$s" | cut -f1) in $s"
}

cmd=${1:-}; ROOT=${2:?usage: see the top of $0}
mkdir -p "$ROOT/snapshots"
case $cmd in
sync)
  stamp() { rsync --no-motd "$UPSTREAM/lastupdate" "$ROOT/.lastupdate" && cat "$ROOT/.lastupdate"; }
  new=$ROOT/snapshots/.incoming
  [ -d "$new" ] || start "$new"   # an interrupted sync continues where it stopped
  for pass in 1 2 3 4 5 6; do
    before=$(stamp)
    if [ -e "$ROOT/current" ] && [ "$(cat "$ROOT/current/lastupdate")" = "$before" ]; then
      echo "already at upstream state $before"; rm -rf "$new"; exit 0
    fi
    rc=0
    for r in $REPOS; do
      mkdir -p "$new/$r/os/x86_64"
      # --copy-links: real files instead of symlinks into upstream's pool/
      rsync -rtL --no-motd --delete-delay --delay-updates --partial-dir=.rsync-partial \
        "$UPSTREAM/$r/os/x86_64/" "$new/$r/os/x86_64/" || rc=$?
    done
    after=$(stamp)
    # 24 = a file vanished upstream mid-pass: upstream moved on, go again
    [ "$rc" -eq 0 ] || [ "$rc" -eq 24 ] || { echo "rsync failed ($rc)" >&2; exit 1; }
    if [ "$rc" -eq 0 ] && [ "$before" = "$after" ]; then
      verify "$new" && { publish "$new" "$after"; exit 0; }
      echo "pass $pass: files don't match the databases; retrying" >&2
    else
      echo "pass $pass: upstream changed during the pass ($before -> $after); retrying" >&2
    fi
  done
  echo "no consistent pass after 6 tries; rerun later (it resumes)" >&2; exit 1 ;;

export)
  base=${3:?base stamp (what the offline mirror has: cat its current/lastupdate) or "full"}
  cur=$(cat "$ROOT/current/lastupdate"); out=${4:?output dir}/$cur
  [ "$base" = full ] || [ -d "$ROOT/snapshots/$base" ] || { echo "no snapshot $base here (KEEP more?)" >&2; exit 1; }
  rm -rf "$out"; mkdir -p "$out/files"
  cmp=(); [ "$base" = full ] || cmp=(--compare-dest="$ROOT/snapshots/$base/")
  rsync -rt "${cmp[@]}" "$ROOT/current/" "$out/files/"   # new or changed files only
  (cd "$ROOT/current" && find . -type f | sort) > "$out/MANIFEST"
  echo "$base" > "$out/BASE"
  cp "$0" "$out/mirror-snapshot.sh"
  echo "$cur from base $base: $(du -sh "$out" | cut -f1) in $out; offline: $out/mirror-snapshot.sh apply ROOT $out" ;;

apply)
  d=${3:?delta dir}; stamp=$(basename "$d"); base=$(cat "$d/BASE")
  have=$( [ -e "$ROOT/current" ] && cat "$ROOT/current/lastupdate" || echo none)
  [ "$have" = "$stamp" ] && { echo "already at $stamp"; exit 0; }
  [ "$base" = full ] || [ "$base" = "$have" ] || { echo "delta needs base $base, this mirror has $have" >&2; exit 1; }
  new=$ROOT/snapshots/.incoming
  if [ "$base" = full ]; then rm -rf "$new"; mkdir -p "$new"; else start "$new"; fi
  cp -a --remove-destination "$d/files/." "$new/"
  # drop what the new state no longer has (old package versions)
  (cd "$new" && find . -type f | sort | comm -23 - "$d/MANIFEST" | xargs -r -d '\n' rm -f)
  verify "$new" || { echo "verification failed, current left unchanged" >&2; exit 1; }
  publish "$new" "$stamp" ;;

*) sed -n '2,17p' "$0" >&2; exit 1 ;;
esac
