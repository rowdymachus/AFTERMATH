#!/usr/bin/env bash
# G3.0 local lifecycle with REAL processes (Linux/macOS shell): a client starts its own
# child server on the DEV world, plays hello/welcome only, and stops it gracefully.
# HOME/XDG_DATA_HOME point at a throwaway folder, so user:// is disposable.
# Usage: tests/lifecycle.sh <godot binary>
set -u
GODOT="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; export HOME="$T/home" XDG_DATA_HOME="$T/data"
UD="$XDG_DATA_HOME/godot/app_userdata/AFTERMATH"; W="$UD/saves/g3_net_dev"
P=$(( 25000 + RANDOM % 500 ))
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
waitfor() { for i in $(seq 1 200); do grep -q "$2" "$1" && return 0; sleep 0.1; done; return 1; }
tree_hash() { (cd "$1" 2>/dev/null && find . -path ./world.lock -prune -o -print0 | sort -z | xargs -0 -I{} sh -c 'if [ -f "{}" ]; then echo "{} $(sha256sum < "{}")"; else echo "{} dir"; fi') | sha256sum; }
play() { "$GODOT" --headless --path "$ROOT" -- --client --play-local --port-base $P "$@" 2>&1; }
srv() { "$GODOT" --headless --path "$ROOT" -- --server "$@" 2>&1; }

# 1. start, welcome, graceful stop through the create-only request
o=$(play --name rowdy --quit-after-welcome); c=$?
echo "$o" | grep -q "welcomed as rowdy by the local server" && echo "$o" | grep -q "stop requested (quit): created=true" \
  && echo "$o" | grep -q "server exited 0" && [ $c -eq 0 ] && ok "client started its server, was welcomed, stopped it cleanly (exit 0)" || bad "run 1: $c $o"
[ -f "$W/world.json" ] && [ ! -e "$W.stop" ] && [ ! -d "$W/world.lock" ] && ok "world saved, stop request consumed, lock released" || bad "after run 1: $(ls -a "$UD/saves" "$W" 2>&1)"
# 2. the world persists with nobody online and is reopened next time
o=$(play --quit-after-welcome); c=$?
echo "$o" | grep -q "source=files generation=2" && [ $c -eq 0 ] && ok "second session reopened the SAME world (source=files, generation 2)" || bad "run 2: $c $o"

# 3. port taken by something else: the launcher moves to the next port
srv --world "$T/other" --port $P > "$T/other.txt" &
OTHER=$!
waitfor "$T/other.txt" "\[server\] ready"
o=$(play --quit-after-welcome); c=$?
echo "$o" | grep -q "port $P is in use, trying $((P+1))" && echo "$o" | grep -q "port $((P+1)))" && [ $c -eq 0 ] \
  && ok "port collision (exit 8) -> next port, welcomed, clean stop" || bad "port collision: $c $o"
touch "$T/other.stop"; wait $OTHER

# 4. the child cannot start (world open in another server): reported, no fallback
srv --world "$W" --port $((P+50)) > "$T/hold.txt" &
HOLD=$!
waitfor "$T/hold.txt" "\[server\] ready"
before=$(tree_hash "$W")
o=$(play --quit-after-welcome); c=$?
echo "$o" | grep -q "could not start (exit 2: world is open in another game); not playing, no local fallback" && [ $c -eq 9 ] \
  && ok "world already open elsewhere: child exit 2 reported, client exit 9" || bad "locked: $c $o"
[ "$before" = "$(tree_hash "$W")" ] && ok "the failed attempt changed nothing in the world" || bad "world changed"
touch "$W.stop"; wait $HOLD; rm -f "$W.stop"

# 5. the server dies under a connected client: reported, client exits, no fallback
play --hold > "$T/k.txt" &
CL=$!
waitfor "$T/k.txt" "welcomed as"
SP=$(grep -o "started server pid [0-9]*" "$T/k.txt" | head -1 | awk '{print $4}')
before=$(tree_hash "$W")
kill -9 "$SP"
wait $CL; c=$?
grep -q "server stopped (exit" "$T/k.txt" && grep -q "no local fallback" "$T/k.txt" && [ $c -eq 9 ] \
  && ok "server killed under the client: reported, client exit 9, no fallback" || bad "server killed: $c $(tail -3 "$T/k.txt")"
[ "$before" = "$(tree_hash "$W")" ] && ok "client wrote nothing after the server died" || bad "world changed after the kill"
o=$(play --quit-after-welcome); c=$?
[ $c -eq 0 ] && echo "$o" | grep -q "source=files" && ok "next session takes over the dead server's lock and loads the world" || bad "after kill: $c $o"

# 6. the client dies: its server stops by itself after the idle time (world kept)
play --hold --idle-stop-seconds 3 > "$T/i.txt" &
CL=$!
waitfor "$T/i.txt" "welcomed as"
SP=$(grep -o "started server pid [0-9]*" "$T/i.txt" | head -1 | awk '{print $4}')
GC=$(pgrep -f -- "--play-local --port-base $P --hold --idle-stop-seconds 3" | head -1)   # the Godot client itself
kill -9 "$GC"; wait $CL 2>/dev/null
for i in $(seq 1 250); do kill -0 "$SP" 2>/dev/null || break; sleep 0.1; done   # ENet notices (~2-4 s) + 3 s idle
! kill -0 "$SP" 2>/dev/null && grep -q "idle: no player for 3 s" "$T/i.txt" && [ ! -d "$W/world.lock" ] \
  && ok "client killed -> orphan server stopped itself after 3 s idle, lock released" || bad "idle stop: $(tail -4 "$T/i.txt")"
[ -f "$W/world.json" ] && ok "the world is still there (idle stop saves, never discards)" || bad "world missing"

# 7. concurrent stop requests: exactly one is created, the server stops once
srv --world "$W" --port $((P+60)) > "$T/c.txt" &
S=$!
waitfor "$T/c.txt" "\[server\] ready"
r1="$T/r1.txt"; r2="$T/r2.txt"
"$GODOT" --headless --path "$ROOT" -- --client --request-stop-only > "$r1" 2>&1 &
A=$!
"$GODOT" --headless --path "$ROOT" -- --client --request-stop-only > "$r2" 2>&1 &
B=$!
wait $A; wait $B; wait $S; sc=$?
n=$(cat "$r1" "$r2" | grep -c "created=true")
m=$(cat "$r1" "$r2" | grep -c "created=false reason=Exists")
# the second may also find nothing if the server already consumed the first: then it
# creates a NEW request for a server that is gone -> it must be cleared by hand; record it
if [ "$n" -eq 1 ] && [ "$m" -eq 1 ]; then ok "two simultaneous stop requests: one created, one Exists"
elif [ "$n" -eq 2 ]; then echo "  NOTE both created (the server consumed the first in between)"; rm -rf "$W.stop"
else bad "concurrent: created=$n exists=$m $(cat "$r1" "$r2" | grep 'stop request')"; fi
[ $sc -eq 0 ] && [ "$(grep -c 'final save\|lock released' "$T/c.txt")" -ge 1 ] && [ "$(grep -c 'stopped, lock released' "$T/c.txt")" -eq 1 ] \
  && ok "server stopped exactly once, exit 0" || bad "server: $sc $(tail -3 "$T/c.txt")"

rm -rf "$T"
if [ $fail -eq 0 ]; then echo "LIFECYCLE: PASS"; else echo "LIFECYCLE: FAIL"; fi
exit $fail
