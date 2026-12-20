#!/usr/bin/env bash
# Adversarial tests for the native stop helper tools/stopctl (workstream 3, 2026-12-20).
# Usage: tests/stopctl.sh [stopctl binary]   (POSIX; run as root AND as an unprivileged user)
# Evidence class: NATIVE HELPER, standalone. The helper is not yet wired into Godot.
set -u
S="${1:-$(cd "$(dirname "$0")/.." && pwd)/tools/stopctl/build/stopctl}"
D="$(mktemp -d)"; chmod 755 "$D"
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
run() { "$S" "$@" > "$D/out" 2>&1; echo $?; }
is() { # name, expected exit, expected word, args...
  local n="$1" ec="$2" word="$3"; shift 3
  local rc; rc=$(run "$@")
  [ "$rc" = "$ec" ] && grep -q " $word$" "$D/out" && ok "$n ($word, exit $rc)" || bad "$n: exit $rc $(cat "$D/out")"
}
mkworld() { mkdir -p "$1"; echo '{}' > "$1/world.json"; }
W="$D/p/w"; mkworld "$W"

is "probe" 0 supported probe
is "check, nothing there" 1 Absent check "$W"
is "request creates the entry" 0 Created request "$W"
[ -d "$D/p/w.stop" ] && ok "entry is a directory next to the world" || bad "no entry"
is "second request: create-only" 4 Exists request "$W"
is "check: present" 0 Present check "$W"
is "consume removes it" 0 Consumed consume "$W"
[ ! -e "$D/p/w.stop" ] && ok "entry gone" || bad "entry left"
is "consume again: nothing" 1 Absent consume "$W"

# argument hygiene: no relative paths, no climbing, no non-worlds
is "relative world refused" 2 BadWorld request "p/w"
is "world '/' refused" 2 BadWorld request "/"
is "'..' world refused" 2 BadWorld request "$D/p/.."
is "'..' inside the path refused" 7 ParentMissing request "$D/p/../p/w"
is "a directory that is not a world refused" 3 NotAWorld request "$D/p"
[ ! -e "$D.stop" ] && ok "nothing created for the non-world" || bad "created next to a non-world"
# (a system directory is checked with a stand-in inside the temp dir: a broken helper must
#  never be able to write next to a real system path during a test)
mkdir -p "$D/sys/etc"; echo x > "$D/sys/etc/passwd"
is "a system-like directory is not a world" 3 NotAWorld request "$D/sys/etc"
[ ! -e "$D/sys/etc.stop" ] && ok "nothing created next to it" || bad "created next to a non-world"
mkdir -p "$D/realw"; mkworld "$D/realw/w"; ln -s "$D/realw/w" "$D/p/lw"
is "world itself a symlink refused" 3 WorldNotDir request "$D/p/lw"

# a symlink anywhere in the parent path is refused, never followed
mkdir -p "$D/real/x"; mkworld "$D/real/x/w"; ln -s "$D/real" "$D/link"
is "symlinked path component refused" 3 Symlink request "$D/link/x/w"
[ ! -e "$D/real/x/w.stop" ] && ok "nothing created through the link" || bad "created through a symlink"

# pre-existing entries of every kind
echo secret > "$D/target.txt"; ln -s "$D/target.txt" "$D/p/w.stop"
is "entry is a symlink: request refused" 4 Exists request "$W"
is "consume a symlink: the LINK is removed" 0 Consumed consume "$W"
[ ! -L "$D/p/w.stop" ] && grep -q secret "$D/target.txt" && ok "link gone, target intact" || bad "symlink consume"
ln -s "$D/real" "$D/p/w.stop"
is "consume a symlink to a directory: link only" 0 Consumed consume "$W"
[ -d "$D/real/x" ] && ok "linked directory untouched" || bad "linked dir damaged"
echo x > "$D/p/w.stop"
is "regular file: request refused" 4 Exists request "$W"
is "regular file of ours: consumed" 0 Consumed consume "$W"
mkdir "$D/p/w.stop"; echo keep > "$D/p/w.stop/inner"
is "non-empty directory: refused" 8 NotEmpty consume "$W"
[ -f "$D/p/w.stop/inner" ] && ok "its contents untouched" || bad "contents removed"
rm -rf "$D/p/w.stop"; mkfifo "$D/p/w.stop"
is "fifo: refused" 5 WrongType consume "$W"
rm -f "$D/p/w.stop"
if [ "$(id -u)" = "0" ] && id tester >/dev/null 2>&1; then
  mkdir "$D/p/w.stop"; chown tester "$D/p/w.stop"
  is "root: a directory owned by another user is not consumed" 5 NotOwned consume "$W"
  rmdir "$D/p/w.stop"
fi

# RACE 1: the parent path flips between the real directory and a symlink to a victim
# directory while requests run. Nothing may ever be created in the victim.
mkdir -p "$D/victim/w"; echo '{}' > "$D/victim/w/world.json"
R="$D/race"; mkdir -p "$R/a"; mkworld "$R/a/w"
( for i in $(seq 1 3000); do mv "$R/a" "$R/a.real" 2>/dev/null; ln -s "$D/victim" "$R/a" 2>/dev/null; rm -f "$R/a"; mv "$R/a.real" "$R/a" 2>/dev/null; done ) &
F=$!
created=0; changed=0; refused=0
for i in $(seq 1 400); do
  rc=$(run request "$R/a/w")
  case $rc in 0) created=$((created+1)); "$S" consume "$R/a/w" >/dev/null 2>&1 || true ;; 6) changed=$((changed+1));; *) refused=$((refused+1));; esac
  [ -e "$R/a.real/w.stop" ] && rmdir "$R/a.real/w.stop" 2>/dev/null
done
wait $F; [ -d "$R/a.real" ] && mv "$R/a.real" "$R/a" 2>/dev/null
[ ! -e "$D/victim/w.stop" ] && ok "parent flip race x400: never created in the victim (created=$created parentchanged=$changed refused=$refused)" || bad "RACE: created in the victim"

# RACE 2: the stop entry flips between an empty dir and a symlink to a victim file while
# consume runs. The victim must survive every time.
echo precious > "$D/victim.txt"
( for i in $(seq 1 3000); do rmdir "$D/p/w.stop" 2>/dev/null; ln -s "$D/victim.txt" "$D/p/w.stop" 2>/dev/null; rm -f "$D/p/w.stop"; mkdir "$D/p/w.stop" 2>/dev/null; done ) &
F=$!
for i in $(seq 1 400); do "$S" consume "$W" >/dev/null 2>&1; done
wait $F
grep -q precious "$D/victim.txt" && ok "entry flip race x400: the symlink target was never touched" || bad "RACE: victim file damaged"

# RACE 3: two requesters at once: exactly one Created
rm -rf "$D/p/w.stop"
won=0
for i in $(seq 1 50); do
  "$S" request "$W" > "$D/r1" & "$S" request "$W" > "$D/r2" & wait
  n=$(cat "$D/r1" "$D/r2" | grep -c Created); [ "$n" = "1" ] && won=$((won+1))
  "$S" consume "$W" >/dev/null 2>&1
done
[ "$won" = "50" ] && ok "concurrent requests x50: exactly one Created each time" || bad "concurrent: $won/50"

grep -rq "$D" "$D/out" && bad "helper printed a path" || ok "helper output carries no path text"
rm -rf "$D"
if [ $fail -eq 0 ]; then echo "STOPCTL ($(id -un)): PASS"; else echo "STOPCTL ($(id -un)): FAIL"; fi
exit $fail
