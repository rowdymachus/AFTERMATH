#!/usr/bin/env bash
# The PLAYABLE networked scene (--client --play-local, NetScene) with REAL processes: the
# client starts its own child server and plays through it. --test-drive only presses the
# player's buttons (hold a direction, look, E, close window); it cannot set a position.
# Headless: the input vector is scripted at the point where the keyboard is read; the
# window, keyboard and mouse themselves are NOT covered here.
# Usage: tests/play_scene.sh <godot binary>      (Linux/macOS; native helper must be built)
set -u
GODOT="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; export HOME="$T/home" XDG_DATA_HOME="$T/data"; unset AFTERMATH_STOP_MODE
W="$XDG_DATA_HOME/godot/app_userdata/AFTERMATH/saves/g3_net_dev"
P=$(( 26000 + RANDOM % 500 ))
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
waitfor() { for i in $(seq 1 300); do grep -q "$2" "$1" && return 0; sleep 0.05; done; return 1; }
play() { P=$((P+1)); timeout 60 "$GODOT" --headless --path "$ROOT" -- --client --play-local --port-base $P "$@" 2>&1; }
line() { grep "^\[drive\] $2 " "$1"; }
val() { line "$1" "$2" | grep -o " $3=[^ ]*" | head -1 | cut -d= -f2; }
spid() { grep -o "started server pid [0-9]*" "$1" | tail -1 | awk '{print $4}'; }
calc() { python3 -c "import sys; sys.exit(0 if ($1) else 1)"; }
disk() { python3 -c "import json; d=json.load(open('$(ls $W/player_k*.json | head -1)')); print(sum(s['quantity'] for s in d['inventory'] if s['item_id']=='$1'))"; }
x() { echo "${1%,*}"; }; z() { echo "${1#*,}"; }
gone() { for i in $(seq 1 200); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.1; done; return 1; }

# 1. start-up, movement, both approved actions, window close
L="$T/1"; play --test-drive "print:start;face:rack;hold:0,-1,0.4;wait:0.2;use;print:early;hold:0,-1,1.2;wait:0.3;use;print:rack;face:oak;hold:0,-1,2.6;wait:0.3;use;print:oak;close" > "$L"; c=$?
[ "$(val "$L" start server)" = "0.00,-2.00" ] && line "$L" start | grep -q "axe=0 wood=0" && ok "ready: scene starts at the server's spawn with the server's empty pack" || bad "start: $(line "$L" start)"
[ "$(val "$L" rack server)" = "$(val "$L" rack shown)" ] && calc "$(x "$(val "$L" rack server)") < -4" && ok "walked to the rack; shown position = server position ($(val "$L" rack server))" || bad "rack: $(line "$L" rack)"
line "$L" early | grep -q "axe=0 .*last=take_tool:TooFar.*Pack: empty" && ok "refused while too far: the pack stays empty (nothing shown that the server did not grant)" || bad "early: $(line "$L" early)"
line "$L" rack | grep -q "axe=1 .*last=take_tool:ok" && line "$L" oak | grep -q "wood=2 .*last=harvest:ok.*wood x2" && ok "took the axe and chopped the oak from the scene; pack shows both" || bad "actions: $(line "$L" oak)"
calc "$(val "$L" oak snap) < 0.26" && ok "no visible position jumps while walking (max $(val "$L" oak snap) m)" || bad "snap: $(val "$L" oak snap)"
[ $c -eq 0 ] && grep -q "stop requested (quit): created=true  via=native" "$L" && grep -q "server exited 0" "$L" && [ ! -e "$W.stop" ] && [ ! -d "$W/world.lock" ] && ok "closing the window: native stop request, server saved and exited 0, client exit 0" || bad "close: $c $(tail -3 "$L")"
[ "$(disk axe_basic)" = 1 ] && [ "$(disk wood)" = 2 ] && ok "on disk: 1 axe, 2 wood" || bad "disk: $(disk axe_basic) $(disk wood)"

# 2. server restart: progress kept, position back at spawn (not saved in this DEV slice);
#    refusals reach the player and change nothing
L="$T/2"; play --test-drive "print:start;face:rack;hold:0,-1,0.4;wait:0.2;use;print:far;face:rack;hold:0,-1,1.4;wait:0.3;use;print:again;quit" > "$L"; c=$?
[ "$(val "$L" start server)" = "0.00,-2.00" ] && line "$L" start | grep -q "axe=1 wood=2" && ok "after a server restart: pack kept, back at spawn" || bad "restart: $(line "$L" start)"
line "$L" far | grep -q "last=take_tool:TooFar" && ok "out of reach: the server refuses (TooFar)" || bad "far: $(line "$L" far)"
line "$L" again | grep -q "axe=1 .*last=take_tool:AlreadyClaimed" && [ $c -eq 0 ] && ok "second axe refused (AlreadyClaimed), still 1 axe" || bad "again: $c $(line "$L" again)"

# 3. short server freeze while walking: the client stops ~0.5 s ahead, then the server's
#    answer pulls it back; no disconnect, both agree afterwards
L="$T/3"; play --test-drive "hold:0,1,0.5;print:a;hold:0,1,2.0;wait:1.0;print:b;quit" > "$L" & CL=$!
waitfor "$L" "\[drive\] a "; S=$(spid "$L"); kill -STOP $S; sleep 1.2; kill -CONT $S; wait $CL; c=$?
[ "$(val "$L" b server)" = "$(val "$L" b shown)" ] && calc "$(val "$L" b snap) > 0.2" && ok "server frozen 1.2 s mid-walk: client corrected by $(val "$L" b snap) m, then agrees with the server" || bad "freeze: $(line "$L" b)"
calc "1.0 < abs($(z "$(val "$L" b server)") - ($(z "$(val "$L" a server)"))) < 5*(2.0-1.2+0.25)+1.0" && ! grep -q "connection to the local server lost" "$L" && [ $c -eq 0 ] && ok "the frozen time bought no distance; same connection, clean exit" || bad "freeze distance: a=$(val "$L" a server) b=$(val "$L" b server) $c"

# 4. connection dropped: reconnect to the same child, same position, and play goes on
L="$T/4"; play --test-drive "hold:1,0,1.0;wait:0.3;print:a;drop;print:b;hold:1,0,0.5;wait:0.3;print:c;quit" > "$L"; c=$?
grep -q "welcomed back" "$L" && [ "$(grep -c 'started server pid' "$L")" = 1 ] && [ "$(val "$L" a server)" = "$(val "$L" b server)" ] && ok "dropped: welcomed back by the same child at the same position" || bad "drop: $(grep -c 'started server' "$L") $(line "$L" a) $(line "$L" b)"
calc "abs($(x "$(val "$L" c server)") - ($(x "$(val "$L" b server)"))) > 2" && [ $c -eq 0 ] && ok "movement works after the reconnect" || bad "after reconnect: $c $(line "$L" c)"

# 5. long freeze: the client notices the dead connection and reconnects when it thaws
L="$T/5"; play --test-drive "wait:0.5;print:a;wait:8;print:b;hold:0,1,0.5;wait:0.3;print:c;quit" > "$L" & CL=$!
waitfor "$L" "\[drive\] a "; S=$(spid "$L"); kill -STOP $S; waitfor "$L" "local server lost"; l=$?; sleep 1; kill -CONT $S; wait $CL; c=$?
[ $l -eq 0 ] && grep -q "welcomed back" "$L" && line "$L" b | grep -q "online=true" && calc "abs($(z "$(val "$L" c server)") - ($(z "$(val "$L" b server)"))) > 2" && [ $c -eq 0 ] && ok "frozen server: connection loss noticed, reconnected after the thaw, movement works, clean exit" || bad "long freeze: $l $c $(tail -4 "$L")"

# 6. the server dies mid-walk: reported, exit 9, no fallback, no restart, nothing written
L="$T/6"; play --test-drive "hold:0,1,0.5;print:a;hold:0,1,20" > "$L" & CL=$!
waitfor "$L" "\[drive\] a "; S=$(spid "$L"); h=$(cat "$W/world.json" "$W"/player_k*.json | sha256sum); kill -9 $S; wait $CL; c=$?
[ $c -eq 9 ] && grep -q "no local fallback" "$L" && [ "$(grep -c 'started server pid' "$L")" = 1 ] && ok "server killed mid-walk: reported, client exit 9, not restarted, no fallback" || bad "kill: $c $(tail -3 "$L")"
[ "$h" = "$(cat "$W/world.json" "$W"/player_k*.json | sha256sum)" ] && ok "the client wrote nothing after the server died" || bad "files changed"

# 7. no native helper (the default is fail closed): play works, stop is REFUSED, the
#    child is left running (never killed) and ends by its own idle stop, saved
L="$T/7"; AFTERMATH_STOPCTL="$T/nope" play --idle-stop-seconds 3 --test-drive "print:a;hold:0,1,0.5;wait:0.2;print:b;close" > "$L"; c=$?; S=$(spid "$L")
[ $c -eq 12 ] && grep -q "stop refused: the native stop helper is not available" "$L" && [ ! -e "$W.stop" ] && line "$L" b | grep -q "online=true" && ok "no helper: played, stop refused and reported, exit 12, no stop entry created" || bad "no helper: $c $(tail -3 "$L")"
kill -0 "$S" 2>/dev/null && ok "the child server was left running, not killed" || bad "child already gone"
t0=$(date +%s%N); sleep 1.5; kill -0 "$S" 2>/dev/null && ok "still running 1.5 s later: it waits for its own idle stop" || bad "child ended early"
gone "$S" && [ $(( ($(date +%s%N) - t0) / 1000000 )) -lt 8000 ] && grep -q "stopped, lock released" "$L" && ok "it then exited cleanly ('stopped, lock released'), not killed by the client" || bad "own end: $(tail -3 "$L")"
[ ! -e "$W.stop" ] && grep -q "idle: no player for 3 s" "$L" && [ ! -d "$W/world.lock" ] && ok "it stopped by itself when idle; lock released" || bad "idle: $(tail -3 "$L")"

# 8. the child dies while the client is trying to reconnect: reported, exit 9, no restart
L="$T/8"; play --test-drive "wait:0.5;print:a;wait:30" > "$L" & CL=$!
waitfor "$L" "\[drive\] a "; S=$(spid "$L"); kill -STOP $S; waitfor "$L" "local server lost"; kill -9 $S; wait $CL; c=$?
[ $c -eq 9 ] && line "$L" a | grep -q "online=true" && grep -q "local server lost" "$L" && grep -q "no local fallback" "$L" && [ "$(grep -c 'started server pid' "$L")" = 1 ] && ok "child killed during the reconnect: reported, exit 9, not restarted" || bad "reconnect death: $c $(tail -3 "$L")"

# 8b. started the way the owner does (scenes/play_local.tscn, F6), no helper as on Windows,
#     and with NO main scene set in project.godot (seen on the owner's PC). Then reopened at
#     once: the old server still holds the world, so it waits for it and then starts.
P=$((P+1)); PRJ="$T/project"; cp -r "$ROOT" "$PRJ"; sed -i '/^run\/main_scene/d' "$PRJ/project.godot"
scene() { AFTERMATH_STOPCTL="$T/nope" timeout 60 "$GODOT" --headless --path "$PRJ" res://scenes/play_local.tscn -- --port-base $P "$@" 2>&1; }
L="$T/8b"; scene --test-drive "hold:0,1,0.5;wait:0.2;print:a;close" > "$L"; c=$?; S=$(spid "$L")
line "$L" a | grep -q "server=0.00,-4\.[3-7].*online=true" && [ $c -eq 12 ] && ok "F6 scene without helper and without a main scene setting: playable" || bad "F6 scene: $c $(tail -4 "$L")"
# same port as before and a slow new server (Windows): the client must not keep the old
# server awake by knocking on it (owner's PC, 2026-12-23: it waited forever)
L="$T/8c"; scene --test-child-delay 1.5 --test-drive "print:a;close" > "$L"; c=$?
grep -q "world is still in use" "$L" && [ "$(grep -c "answered by another server" "$L")" -le 1 ] && line "$L" a | grep -q "axe=1 wood=2.*online=true" && [ $c -eq 12 ] && ok "reopened at once: waited for the old server, then started with the saved pack" || bad "reopen: $c $(tail -4 "$L")"
S2=$(spid "$L"); ps -ww -o args= -p "$S2" | grep -qE -- "--idle-stop-seconds 15" && gone "$S" && gone "$S2" && ok "both servers ended by themselves (15 s idle stop without the helper)" || bad "idle: $S $S2"

# 9. (last: it leaves a killed server's lock behind) no setting can orphan the child: idle stop asked to be OFF -> it still gets one
L="$T/9"; P=$((P+1)); AFTERMATH_STOPCTL="$T/nope" "$GODOT" --headless --path "$ROOT" -- --client --play-local --port-base $P --idle-stop-seconds 0 > "$L" 2>&1 & CL=$!
waitfor "$L" "welcomed as"; S=$(spid "$L"); a="$(ps -ww -o args= -p "$S") "
echo "$a" | grep -qE -- "--idle-stop-seconds 60(\.0)? " && ok "idle stop 'off' is not accepted: the child still gets the 60 s default" || bad "idle arg: $a"
kill -9 $CL $S; wait $CL 2>/dev/null

rm -rf "$T"
if [ $fail -eq 0 ]; then echo "PLAY SCENE: PASS"; else echo "PLAY SCENE: FAIL"; fi
exit $fail
