#!/usr/bin/env bash
# Stop-file failure branches that need ordinary (non-root) permissions.
# Usage: tests/nonroot_stop.sh <godot binary>     (run as an UNPRIVILEGED user)
# A second, privileged helper is not needed: the test makes folders read-only for itself.
# As root, permissions are ignored, so the script refuses to call anything covered.
set -u
GODOT="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ "$(id -u)" -eq 0 ]; then echo "NONROOT STOP: UNVERIFIED (running as root; permissions would be ignored)"; exit 2; fi
BASE="$(mktemp -d)"; fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
waitfor() { for i in $(seq 1 150); do grep -q "$2" "$1" && return 0; sleep 0.1; done; return 1; }
srv() { "$GODOT" --headless --path "$ROOT" -- --server "$@" 2>&1; }

# 1. unremovable stop request: the control folder is read-only for the server user, so
#    the request file can be seen but not removed -> lock released, exit 7, file kept
P1="$BASE/ctl1"; mkdir -p "$P1"; W1="$P1/world"
srv --world "$W1" --seed-planks 1 > "$BASE/a.txt" &
A=$!
waitfor "$BASE/a.txt" "\[server\] ready"
touch "$W1.stop"; chmod 555 "$P1"           # the world folder itself stays writable
wait $A; ac=$?
chmod 755 "$P1"
# (wording differs by path: GDScript fallback "could not be removed", native "RemoveFailed")
[ $ac -eq 7 ] && [ -e "$W1.stop" ] && [ ! -d "$W1/world.lock" ] && grep -qE "could not be removed|RemoveFailed" "$BASE/a.txt" \
  && ok "unremovable stop request (read-only control folder): exit 7, lock released, request kept" \
  || bad "unremovable request: exit $ac $(tail -4 "$BASE/a.txt")"
o=$(srv --world "$W1" --run-seconds 1); oc=$?
[ $oc -eq 6 ] && ok "next start refuses while that request is still there (exit 6)" || bad "restart after: $oc"
rm -f "$W1.stop"

# 2. unreadable stop request (mode 000, non-root): presence alone stops the server
P2="$BASE/ctl2"; mkdir -p "$P2"; W2="$P2/world"
srv --world "$W2" > "$BASE/b.txt" &
B=$!
waitfor "$BASE/b.txt" "\[server\] ready"
touch "$P2/tmp.stop"; chmod 000 "$P2/tmp.stop"; mv "$P2/tmp.stop" "$W2.stop"
wait $B; bc=$?
[ $bc -eq 0 ] && [ ! -e "$W2.stop" ] && ok "mode-000 request as non-root: honoured and removed, exit 0" || bad "unreadable: $bc $(tail -3 "$BASE/b.txt")"

# 3. final save fails: the world folder becomes read-only while the server holds unsaved
#    changes -> "final save ok=false", exit 7 (never 0), nothing half-written
P3="$BASE/ctl3"; mkdir -p "$P3"; W3="$P3/world"
srv --world "$W3" --seed-planks 2 > /dev/null 2>&1 --run-seconds 1
before=$(cd "$W3" && sha256sum world.json player_local.json)
srv --world "$W3" --test-add-planks 5 > "$BASE/c.txt" &
C=$!
waitfor "$BASE/c.txt" "\[server\] ready"
chmod 555 "$W3"; touch "$W3.stop"
wait $C; cc=$?
chmod 755 "$W3"
after=$(cd "$W3" && sha256sum world.json player_local.json)
[ $cc -eq 7 ] && grep -q "final save ok=false" "$BASE/c.txt" && grep -q "final save failed" "$BASE/c.txt" \
  && ok "final save failed (read-only world folder): exit 7, reported" || bad "failed save: exit $cc $(tail -4 "$BASE/c.txt")"
[ "$before" = "$after" ] && ok "the saved files are unchanged (no partial write)" || bad "files changed after a failed save"
ls "$W3" | grep -q "\.tmp$" && bad "temp files left behind" || ok "no temp files left in the world folder"
# the lock folder cannot be removed from a read-only world folder; the server puts its
# owner record back, so once the folder is writable again the next server can prove the
# old owner gone and open the world by itself (no manual recovery)
[ -f "$W3/world.lock/owner.json" ] && ok "lock folder kept WITH its owner record (not an empty, unknown lock)" || bad "lock left without owner record"
n=$(srv --world "$W3" --run-seconds 1); nc=$?
[ $nc -eq 0 ] && echo "$n" | grep -q "ready .*planks=2" && ok "next start takes over the dead owner's lock and loads the last saved state (2 planks)" || bad "next start: $nc $n"

# 4. the client's create-only stop request without permission: refused, nothing created
#    (a real DEV world is present: the native helper only acts next to one)
H="$BASE/userdata"; SAVES="$H/godot/app_userdata/AFTERMATH/saves"; mkdir -p "$SAVES/g3_net_dev"
echo '{}' > "$SAVES/g3_net_dev/world.json"; chmod 555 "$SAVES"
r=$(XDG_DATA_HOME="$H" HOME="$BASE/h" "$GODOT" --headless --path "$ROOT" -- --client --request-stop-only 2>&1 | grep "stop request")
chmod 755 "$SAVES"
echo "$r" | grep -q "created=false reason=CannotCreate" && [ ! -e "$SAVES/g3_net_dev.stop" ] && [ "$(ls -A "$SAVES")" = "g3_net_dev" ] \
  && ok "client stop request in a folder it may not write: CannotCreate, nothing created" || bad "client capability: $r $(ls -A "$SAVES")"

rm -rf "$BASE"
if [ $fail -eq 0 ]; then echo "NONROOT STOP: PASS (user $(id -un))"; else echo "NONROOT STOP: FAIL"; fi
exit $fail
