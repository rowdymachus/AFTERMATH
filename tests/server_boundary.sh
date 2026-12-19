#!/usr/bin/env bash
# G3 server boundary with REAL processes (Linux/macOS shell).
# Usage: tests/server_boundary.sh <godot binary>
set -u
GODOT="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$(mktemp -d)"; W="$DIR/world"
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
tree_hash() { (cd "$1" 2>/dev/null && find . -print0 | sort -z | xargs -0 -I{} sh -c 'if [ -f "{}" ]; then echo "{} $(sha256sum < "{}")"; else echo "{} dir"; fi') | sha256sum; }
run() { "$GODOT" --headless --path "$ROOT" -- "$@" 2>&1; }

# 1. server starts on a new test world, seeds it, and holds it
run --server --world "$W" --seed-planks 8 > "$DIR/s1.txt" &
S1=$!
for i in $(seq 1 100); do grep -q "\[server\] ready" "$DIR/s1.txt" && break; sleep 0.1; done
grep -q "ready world=$W source=new generation=1 planks=8 walls=0" "$DIR/s1.txt" && ok "server opened a new world and seeded it" || bad "server start: $(cat "$DIR/s1.txt")"
[ -f "$W/world.json" ] && [ -f "$W/player_local.json" ] && ok "world files written by the server" || bad "world files missing"
grep -q "\"pid\":$(pgrep -f "\-\-server \-\-world $W" | head -1)" "$W/world.lock/owner.json" 2>/dev/null && ok "world.lock names the server process" || bad "lock owner: $(cat "$W/world.lock/owner.json" 2>/dev/null)"

# 2. a client process starting next to it touches nothing in the world
before=$(tree_hash "$W")
c=$(run --client --quit); ccode=$?
after=$(tree_hash "$W")
echo "$c" | grep -q "role=client" && [ $ccode -eq 0 ] && ok "client started (role=client)" || bad "client start: $c"
[ "$before" = "$after" ] && ok "client startup left the world tree byte-identical" || bad "client changed the world"
ls "$ROOT" | grep -q "^world" && bad "client created files in the project" || ok "client created no world files anywhere in the project"

# 3. a second server refuses while the first is live, and changes nothing
before=$(tree_hash "$W")
s2=$(run --server --world "$W" --run-seconds 2); s2code=$?
after=$(tree_hash "$W")
[ $s2code -eq 2 ] && ok "second server refused (exit 2): $(echo "$s2" | grep exit)" || bad "second server exit $s2code: $s2"
[ "$before" = "$after" ] && ok "refused server changed nothing" || bad "refused server changed files"

# 4. graceful stop via the stop file (the supported trigger) releases ownership
touch "$W.stop"; wait $S1; s1code=$?
[ $s1code -eq 0 ] && grep -q "lock released" "$DIR/s1.txt" && ok "orderly shutdown, exit 0" || bad "shutdown exit $s1code: $(tail -3 "$DIR/s1.txt")"
[ ! -d "$W/world.lock" ] && ok "no lock left after shutdown" || bad "lock left behind"

# 5. restart recovers the saved world
r=$(run --server --world "$W" --run-seconds 1.5); rcode=$?
echo "$r" | grep -q "source=files generation=2 planks=8 walls=0" && [ $rcode -eq 0 ] && ok "restart loaded the saved world (8 planks, generation 2)" || bad "restart: $r"

# 5b. a dirty server is saved by the graceful stop: +3 planks only the final save can keep
run --server --world "$W" --test-add-planks 3 > "$DIR/s4.txt" &
S4=$!
for i in $(seq 1 100); do grep -q "\[server\] ready" "$DIR/s4.txt" && break; sleep 0.1; done
touch "$W.stop"; wait $S4; s4code=$?
grep -q "final save ok=true" "$DIR/s4.txt" && [ $s4code -eq 0 ] && [ ! -f "$W.stop" ] && ok "graceful stop saved the change, consumed the stop file, exit 0" || bad "dirty stop: $(cat "$DIR/s4.txt")"
r2=$(run --server --world "$W" --run-seconds 1.5)
echo "$r2" | grep -q "planks=11" && ok "the change survived the restart (8 + 3 planks)" || bad "after dirty stop: $r2"

# 5c. SIGTERM is NOT graceful: the process ends without a save and leaves its lock;
#     the next server treats it as a crash (dead owner) and loads the last saved state
run --server --world "$W" --test-add-planks 5 > "$DIR/s5.txt" &
for i in $(seq 1 100); do grep -q "\[server\] ready" "$DIR/s5.txt" && break; sleep 0.1; done
kill -TERM $(pgrep -f "\-\-server \-\-world $W \-\-test-add-planks 5" | head -1) 2>/dev/null; sleep 1
[ -d "$W/world.lock" ] && ! grep -q "final save" "$DIR/s5.txt" && ok "SIGTERM: no final save, lock left (crash path, documented)" || bad "SIGTERM behaved differently: $(cat "$DIR/s5.txt")"
r3=$(run --server --world "$W" --run-seconds 1.5)
echo "$r3" | grep -q "planks=11" && ok "after SIGTERM the next server loads the last SAVED state (11, not 16)" || bad "after SIGTERM: $r3"

# 6. a server killed hard (no release) -> the next server takes over its dead lock
run --server --world "$W" > "$DIR/s3.txt" &
for i in $(seq 1 100); do grep -q "\[server\] ready" "$DIR/s3.txt" && break; sleep 0.1; done
kill -9 $(pgrep -f "\-\-server \-\-world $W\$" | head -1) 2>/dev/null; sleep 0.5
[ -d "$W/world.lock" ] && ok "killed server left its lock behind" || bad "no lock after kill -9"
k=$(run --server --world "$W" --run-seconds 1.5); kcode=$?
echo "$k" | grep -q "source=files" && echo "$k" | grep -q "planks=11" && [ $kcode -eq 0 ] && ok "next server took over the dead lock and loaded the world" || bad "after kill: $k"

# 7. bad arguments
b=$(run --server --world relative/dir); [ $? -eq 4 ] && ok "relative --world refused (exit 4)" || bad "bad args: $b"

# 8. stop-file rules (B05): never deleted at start, paths confined, odd entries fail safe
waitfor() { for i in $(seq 1 150); do grep -q "$2" "$1" && return 0; sleep 0.1; done; return 1; }
# 8a. a stop request already present at start is refused and LEFT IN PLACE; world untouched
touch "$W.stop"; before=$(tree_hash "$W")
o=$(run --server --world "$W" --run-seconds 1); oc=$?
[ $oc -eq 6 ] && [ -f "$W.stop" ] && [ "$before" = "$(tree_hash "$W")" ] && [ ! -d "$W/world.lock" ] && ok "pre-existing stop file: start refused (exit 6), file kept, world untouched" || bad "pre-existing stop: $oc $o"
rm -f "$W.stop"; mkdir "$W.stop"
o=$(run --server --world "$W" --run-seconds 1); oc=$?
[ $oc -eq 6 ] && [ -d "$W.stop" ] && ok "pre-existing stop DIRECTORY: refused (exit 6), left in place" || bad "pre-existing stop dir: $oc $o"
rmdir "$W.stop"
echo secret > "$DIR/target.txt"; ln -s "$DIR/target.txt" "$W.stop"
o=$(run --server --world "$W" --run-seconds 1); oc=$?
[ $oc -eq 6 ] && [ -L "$W.stop" ] && grep -q secret "$DIR/target.txt" && ok "pre-existing stop SYMLINK: refused (exit 6), link and target untouched" || bad "pre-existing stop link: $oc $o"
rm -f "$W.stop"
# 8b. stop paths outside the control location are refused before the world is touched
before=$(tree_hash "$W"); allbad=1
for sp in "relative.stop" "$DIR/../escape.stop" "$DIR/./world.stop" "$W/inside.stop" "/tmp/elsewhere_$$.stop" "$DIR/nodir/x.stop"; do
  o=$(run --server --world "$W" --stop-file "$sp" --run-seconds 1); [ $? -eq 6 ] || { allbad=0; echo "    accepted: $sp"; }
done
[ $allbad -eq 1 ] && [ "$before" = "$(tree_hash "$W")" ] && ok "traversal/relative/inside-world/elsewhere stop paths refused (exit 6), world untouched" || bad "a bad stop path was accepted"
# 8c. startup race: a request created right AFTER the start-up check is honoured, never lost
run --server --world "$W" --test-startup-delay 2 > "$DIR/r1.txt" &
R1=$!
waitfor "$DIR/r1.txt" "stop control ok" && touch "$W.stop"   # inside the widened window, before load
wait $R1; rc=$?
[ $rc -eq 0 ] && grep -q "\[server\] ready" "$DIR/r1.txt" && grep -q "lock released" "$DIR/r1.txt" && [ ! -e "$W.stop" ] && ok "stop created during start-up: honoured after load, consumed, exit 0" || bad "startup race: $rc $(cat "$DIR/r1.txt")"
# 8d. repeated stop requests: one orderly stop, one final save
run --server --world "$W" --test-add-planks 1 > "$DIR/r2.txt" &
R2=$!
waitfor "$DIR/r2.txt" "\[server\] ready"; touch "$W.stop"; touch "$W.stop"; sleep 0.05; touch "$W.stop"
wait $R2; rc=$?
n=$(grep -c "final save ok=true" "$DIR/r2.txt")
rm -f "$W.stop"   # a touch that landed after the removal is a request for the NEXT run; clear it
[ $rc -eq 0 ] && [ "$n" -eq 1 ] && ok "repeated stop requests: one final save, exit 0" || bad "repeated stop: $rc saves=$n $(cat "$DIR/r2.txt")"
# 8e. a symlink created as the request: the LINK is removed, its target is never touched
run --server --world "$W" > "$DIR/r3.txt" &
R3=$!
waitfor "$DIR/r3.txt" "\[server\] ready"; ln -s "$DIR/target.txt" "$W.stop"
wait $R3; rc=$?
[ $rc -eq 0 ] && [ ! -L "$W.stop" ] && grep -q secret "$DIR/target.txt" && ok "symlink request: stopped, link removed, target intact" || bad "symlink request: $rc $(cat "$DIR/r3.txt")"
# 8f. an unreadable request still stops the server (only presence is checked)
run --server --world "$W" > "$DIR/r4.txt" &
R4=$!
waitfor "$DIR/r4.txt" "\[server\] ready"; touch "$W.stop.tmp"; chmod 000 "$W.stop.tmp"; mv "$W.stop.tmp" "$W.stop"
wait $R4; rc=$?
[ $rc -eq 0 ] && [ ! -e "$W.stop" ] && ok "mode-000 stop file: stopped, removed, exit 0 (note: run as $(whoami))" || bad "unreadable request: $rc $(cat "$DIR/r4.txt")"
# 8g. an unremovable request (a directory): lock released but exit 7, never a silent 0;
#     the next start refuses until the operator clears it
run --server --world "$W" > "$DIR/r5.txt" &
R5=$!
waitfor "$DIR/r5.txt" "\[server\] ready"; mkdir "$DIR/stopdir"; touch "$DIR/stopdir/keep"; mv "$DIR/stopdir" "$W.stop"   # appears non-empty, atomically
wait $R5; rc=$?
[ $rc -eq 7 ] && [ -f "$W.stop/keep" ] && [ ! -d "$W/world.lock" ] && grep -q "incomplete" "$DIR/r5.txt" && ok "NON-EMPTY directory request: exit 7 (incomplete), lock released, directory kept" || bad "dir request: $rc $(cat "$DIR/r5.txt")"
o=$(run --server --world "$W" --run-seconds 1); oc=$?
[ $oc -eq 6 ] && ok "next start refuses while that request is still there (exit 6)" || bad "after dir request: $oc"
rm -rf "$W.stop"
r=$(run --server --world "$W" --run-seconds 1.5); rc=$?
[ $rc -eq 0 ] && echo "$r" | grep -q "planks=12" && ok "after clearing it the world starts normally (12 planks: nothing lost)" || bad "final restart: $rc $r"
rm -rf "$DIR"
if [ $fail -eq 0 ]; then echo "SERVER BOUNDARY: PASS"; else echo "SERVER BOUNDARY: FAIL"; fi
exit $fail
