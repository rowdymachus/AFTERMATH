#!/usr/bin/env bash
# Stop-request replacement races (ChatGPT review 2026-12-20): the request directory or
# its PARENT is swapped between validation and use. Test-only windows make the race
# deterministic: --test-stop-consume-delay (server) and --test-request-window (client).
# Proves: the server removes only the exact empty request it checked, never follows a
# substituted path, never removes unrelated content, and fails closed (exit 7, left in
# place) when the entry or its folder changed. Separate processes, throwaway folders.
# Usage: tests/stop_race.sh <godot binary>
set -u
GODOT="$1"
# This suite documents the GDScript FALLBACK (NOT race-free). The native helper path is
# tested by tests/stop_race_native.sh.
export AFTERMATH_STOP_MODE=fallback
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
waitfor() { for i in $(seq 1 200); do grep -q "$2" "$1" && return 0; sleep 0.05; done; return 1; }
srv() { "$GODOT" --headless --path "$ROOT" -- --server "$@" 2>&1; }

# Each case: own control folder C (parent of the world), world W=C/world, request R=W.stop
case_setup() { C="$T/$1"; mkdir -p "$C"; W="$C/world"; R="$W.stop"; }
run_server() { srv --world "$W" --test-stop-consume-delay 1.5 > "$C.log" & SP=$!; waitfor "$C.log" "\[server\] ready"; }

# 1. baseline: an empty request directory is consumed (exit 0)
case_setup base; run_server
mkdir "$R"; wait $SP; c=$?
[ $c -eq 0 ] && [ ! -e "$R" ] && ok "baseline: empty request directory consumed, exit 0" || bad "baseline: $c $(tail -2 "$C.log")"

# 2. request directory replaced by a NON-EMPTY directory inside the window
case_setup nonempty; run_server
mkdir "$R"; waitfor "$C.log" "stop request checked"
mkdir "$T/other_dir"; echo precious > "$T/other_dir/data.txt"; rmdir "$R"; mv "$T/other_dir" "$R"
wait $SP; c=$?
[ $c -eq 7 ] && [ -f "$R/data.txt" ] && grep -q precious "$R/data.txt" && ok "swapped for a non-empty directory: content kept, exit 7" || bad "nonempty swap: $c $(tail -2 "$C.log")"

# 3. request directory replaced by a SYMLINK to an empty directory elsewhere (victim)
case_setup link; run_server
mkdir -p "$T/victim_empty"; mkdir "$R"; waitfor "$C.log" "stop request checked"
rmdir "$R"; ln -s "$T/victim_empty" "$R"
wait $SP; c=$?
[ $c -eq 7 ] && [ -d "$T/victim_empty" ] && [ -L "$R" ] && ok "swapped for a symlink to an empty directory: victim kept, link kept, exit 7" || bad "link swap: $c $(ls -la "$R" "$T/victim_empty" 2>&1 | head -3) $(tail -2 "$C.log")"

# 4. the PARENT folder replaced by a symlink to another folder holding an identically
#    named empty directory (the server must not rmdir through the substituted parent)
case_setup parent; run_server
mkdir "$R"; waitfor "$C.log" "stop request checked"
ELSE="$T/elsewhere"; mkdir -p "$ELSE/world.stop"
mv "$C" "$C.real"; ln -s "$ELSE" "$C"
wait $SP; c=$?
[ $c -eq 7 ] && [ -d "$ELSE/world.stop" ] && grep -q "symlink" "$C.log" && ok "parent swapped for a symlink: nothing removed through it, exit 7" || bad "parent swap: $c $(tail -2 "$C.log")"
rm -f "$C"; mv "$C.real" "$C"

# 5. a request FILE swapped for a file of someone else's (same name) through a parent
#    symlink is covered by 4; here the request file is replaced by a symlink to a file
case_setup filelink; run_server
touch "$R"; waitfor "$C.log" "stop request checked"
echo keep > "$T/victim_file"; rm -f "$R"; ln -s "$T/victim_file" "$R"
wait $SP; c=$?
[ $c -eq 7 ] && grep -q keep "$T/victim_file" && ok "request file swapped for a symlink: target kept, exit 7 (kind changed)" || bad "file->link: $c $(tail -2 "$C.log")"

# 6. client side: the parent is swapped for a symlink between the client's check and its
#    mkdir -> it reports ParentChanged (it may have created ONE empty directory at the
#    link target; it never writes data, never deletes)
H="$T/userdata"; SAVES="$H/godot/app_userdata/AFTERMATH/saves"; mkdir -p "$SAVES"
OTHER="$T/client_other"; mkdir -p "$OTHER"
XDG_DATA_HOME="$H" HOME="$T/h" "$GODOT" --headless --path "$ROOT" -- --client --request-stop-only --test-request-window 1.5 > "$T/cl.log" 2>&1 &
CP=$!
waitfor "$T/cl.log" "stop request checked"
mv "$SAVES" "$SAVES.real"; ln -s "$OTHER" "$SAVES"
wait $CP
grep -q "created=true reason=ParentChanged" "$T/cl.log" && [ -z "$(ls -A "$SAVES.real")" ] \
  && [ "$(find "$OTHER" -mindepth 1 | wc -l)" -le 1 ] && [ -z "$(find "$OTHER" -type f)" ] \
  && ok "client: parent swapped mid-request -> ParentChanged reported; at most one empty dir at the target, no file written" \
  || bad "client parent swap: $(grep 'stop request' "$T/cl.log") $(find "$OTHER")"
rm -f "$SAVES"; mv "$SAVES.real" "$SAVES"

# 7. client side: the request path is replaced by a symlink right before mkdir -> Exists,
#    the link target is never created
rm -rf "$OTHER"; mkdir -p "$OTHER"
XDG_DATA_HOME="$H" HOME="$T/h" "$GODOT" --headless --path "$ROOT" -- --client --request-stop-only --test-request-window 1.5 > "$T/cl2.log" 2>&1 &
CP=$!
waitfor "$T/cl2.log" "stop request checked"
ln -s "$OTHER/target" "$SAVES/g3_net_dev.stop"
wait $CP
grep -q "created=false reason=Exists" "$T/cl2.log" && [ ! -e "$OTHER/target" ] && ok "client: request path became a symlink -> Exists, target not created" || bad "client link: $(grep 'stop request' "$T/cl2.log")"

rm -rf "$T"
if [ $fail -eq 0 ]; then echo "STOP RACE: PASS"; else echo "STOP RACE: FAIL"; fi
exit $fail
