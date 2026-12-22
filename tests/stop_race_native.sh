#!/usr/bin/env bash
# The same stop-request races as tests/stop_race.sh, but THROUGH GODOT with the native
# helper (AFTERMATH_STOP_MODE=native). The race window is the helper's TEST build
# (tools/stopctl/build/stopctl_testhooks, env STOPCTL_TEST_WINDOW_MS): it pauses after
# pinning the parent folder, before acting. The production build has no such hook.
# Usage: tests/stop_race_native.sh <godot binary>     (Linux/macOS; helper must be built)
set -u
GODOT="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HOOKS="$ROOT/tools/stopctl/build/stopctl_testhooks"
[ -x "$HOOKS" ] || { echo "stopctl test build missing: run tools/stopctl/build.sh"; echo "STOP RACE NATIVE: FAIL"; exit 1; }
export AFTERMATH_STOP_MODE=native AFTERMATH_STOPCTL="$HOOKS"
T="$(mktemp -d)"
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
waitfor() { for i in $(seq 1 200); do grep -q "$2" "$1" && return 0; sleep 0.05; done; return 1; }
case_setup() { C="$T/$1"; mkdir -p "$C"; W="$C/world"; R="$W.stop"; }
run_server() { "$GODOT" --headless --path "$ROOT" -- --server --world "$W" > "$C.log" 2>&1 & SP=$!; waitfor "$C.log" "\[server\] ready"; }

# 0. the server reports which path it uses
case_setup label; STOPCTL_TEST_WINDOW_MS=0 run_server
grep -q "stop control ok: .*\[native stopctl (fd-relative, no-follow)\]" "$C.log" && ok "server reports the native helper as its stop control" || bad "label: $(grep 'stop control' "$C.log")"
mkdir "$R"; wait $SP; c=$?
[ $c -eq 0 ] && [ ! -e "$R" ] && ok "baseline: request consumed by the helper, exit 0" || bad "baseline: $c $(tail -2 "$C.log")"

# 1. the PARENT folder is swapped for a symlink to a folder holding an identically named
#    empty directory while the helper is paused: the victim's entry is never removed
case_setup parent
export STOPCTL_TEST_WINDOW_MS=1500
run_server
mkdir "$R"
for i in $(seq 1 100); do [ -e "$R" ] && pgrep -f "stopctl_testhooks consume" >/dev/null && break; sleep 0.05; done
ELSE="$T/elsewhere"; mkdir -p "$ELSE/world.stop"
mv "$C" "$C.real"; ln -s "$ELSE" "$C"
wait $SP; c=$?
[ -d "$ELSE/world.stop" ] && ok "parent swapped mid-consume: the victim's entry is untouched" || bad "parent swap: victim entry removed"
[ ! -e "$C.real/world.stop" ] && ok "the helper removed the request in the pinned original folder" || bad "original request not removed"
[ $c -eq 7 ] && grep -q "ParentChanged" "$C.log" && ok "and reported it: exit 7 (ParentChanged)" || bad "parent swap report: exit $c $(tail -1 "$C.log")"
rm -f "$C"; mv "$C.real" "$C"

# 2. the request directory is swapped for a symlink to a victim directory mid-consume:
#    the LINK is what gets removed (never the victim)
case_setup link; run_server
mkdir -p "$T/victim_dir"; echo keep > "$T/victim_dir/data"; mkdir "$R"
for i in $(seq 1 100); do pgrep -f "stopctl_testhooks consume" >/dev/null && break; sleep 0.05; done
rmdir "$R"; ln -s "$T/victim_dir" "$R"
wait $SP; c=$?
grep -q keep "$T/victim_dir/data" && [ -d "$T/victim_dir" ] && ok "request swapped for a symlink: victim directory and its data intact (exit $c)" || bad "link swap: victim damaged"

# 3. request swapped for a NON-EMPTY directory mid-consume: content kept, exit 7
case_setup nonempty; run_server
mkdir "$R"
for i in $(seq 1 100); do pgrep -f "stopctl_testhooks consume" >/dev/null && break; sleep 0.05; done
rmdir "$R"; mkdir "$R"; echo precious > "$R/data.txt"
wait $SP; c=$?
[ $c -eq 7 ] && grep -q precious "$R/data.txt" && grep -q "NotEmpty" "$C.log" && ok "swapped for a non-empty directory: content kept, exit 7 (NotEmpty)" || bad "nonempty: $c $(tail -1 "$C.log")"
unset STOPCTL_TEST_WINDOW_MS

# 4. client side, native: the parent is swapped for a symlink while the helper is paused
#    -> the request lands in the pinned ORIGINAL folder; NOTHING is created at the target
H="$T/userdata"; SAVES="$H/godot/app_userdata/AFTERMATH/saves"; mkdir -p "$SAVES/g3_net_dev"; echo '{}' > "$SAVES/g3_net_dev/world.json"
OTHER="$T/client_other"; mkdir -p "$OTHER/g3_net_dev"; echo '{}' > "$OTHER/g3_net_dev/world.json"
STOPCTL_TEST_WINDOW_MS=1500 XDG_DATA_HOME="$H" HOME="$T/h" "$GODOT" --headless --path "$ROOT" -- --client --request-stop-only > "$T/cl.log" 2>&1 &
CP=$!
for i in $(seq 1 200); do pgrep -f "stopctl_testhooks request" >/dev/null && break; sleep 0.05; done
mv "$SAVES" "$SAVES.real"; ln -s "$OTHER" "$SAVES"
wait $CP
[ ! -e "$OTHER/g3_net_dev.stop" ] && ok "client: parent swapped mid-request: nothing created at the link target" || bad "client: created at the target (the fallback's documented weakness)"
[ -d "$SAVES.real/g3_net_dev.stop" ] && grep -q "created=true reason=ParentChanged via=native" "$T/cl.log" && ok "client: created in the pinned original folder and reported ParentChanged" || bad "client report: $(grep 'stop request' "$T/cl.log")"
rm -f "$SAVES"; mv "$SAVES.real" "$SAVES"; rmdir "$SAVES/g3_net_dev.stop" 2>/dev/null

# 5. fail closed BY DEFAULT (no mode set at all): helper missing -> a server with no other
#    graceful end does not start; the client refuses the request; nothing falls back
unset AFTERMATH_STOP_MODE
case_setup missing
AFTERMATH_STOPCTL="$T/nope/stopctl" timeout 20 "$GODOT" --headless --path "$ROOT" -- --server --world "$W" > "$C.log" 2>&1; c=$?
[ $c -eq 6 ] && grep -q "native stop helper required but unavailable" "$C.log" && [ ! -e "$W" ] && ok "default, helper missing: server exit 6 before touching the world" || bad "missing helper server: $c $(tail -1 "$C.log")"
AFTERMATH_STOPCTL="$T/nope/stopctl" XDG_DATA_HOME="$H" HOME="$T/h" timeout 20 "$GODOT" --headless --path "$ROOT" -- --client --request-stop-only > "$T/cl3.log" 2>&1
grep -q "created=false reason=NativeUnavailable via=none" "$T/cl3.log" && [ ! -e "$SAVES/g3_net_dev.stop" ] && ok "default, helper missing: client refuses, nothing created" || bad "missing helper client: $(grep 'stop request' "$T/cl3.log")"

# 6. helper missing but the server has its own end (run time): it starts, says stop control
#    is unavailable, REFUSES a stop entry, never consumes it, and still ends cleanly
case_setup ownend
AFTERMATH_STOPCTL="$T/nope/stopctl" timeout 30 "$GODOT" --headless --path "$ROOT" -- --server --world "$W" --run-seconds 4 > "$C.log" 2>&1 & SP=$!
waitfor "$C.log" "\[server\] ready"; mkdir "$R"; s0=$(date +%s%N)
wait $SP; c=$?; ms=$(( ($(date +%s%N) - s0) / 1000000 ))
[ $c -eq 0 ] && grep -q "stop control UNAVAILABLE" "$C.log" && ok "server with its own end starts and reports stop control UNAVAILABLE" || bad "own end: $c $(tail -2 "$C.log")"
grep -q "stop request refused: NativeUnavailable" "$C.log" && [ -d "$R" ] && [ $ms -gt 2500 ] && ok "a stop entry is refused, left in place, and did not stop it early (${ms} ms)" || bad "refusal: ${ms} ms $(grep refused "$C.log")"

# 7. the weaker path runs only when asked for by name; an unknown mode is NOT a fallback
case_setup named
AFTERMATH_STOP_MODE=fallback AFTERMATH_STOPCTL="$T/nope/stopctl" timeout 20 "$GODOT" --headless --path "$ROOT" -- --server --world "$W" --run-seconds 1 > "$C.log" 2>&1
grep -q "GDScript fallback: NOT race-free" "$C.log" && ok "explicit fallback: used and labelled NOT race-free" || bad "fallback label: $(grep 'stop control' "$C.log")"
case_setup oldauto
AFTERMATH_STOP_MODE=auto AFTERMATH_STOPCTL="$T/nope/stopctl" timeout 20 "$GODOT" --headless --path "$ROOT" -- --server --world "$W" > "$C.log" 2>&1; c=$?
[ $c -eq 6 ] && ok "the removed 'auto' mode is treated as native-required (exit 6)" || bad "auto: $c $(tail -1 "$C.log")"

rm -rf "$T"
if [ $fail -eq 0 ]; then echo "STOP RACE NATIVE: PASS"; else echo "STOP RACE NATIVE: FAIL"; fi
exit $fail
