#!/usr/bin/env bash
# G3.0 loopback ENet hello/welcome with REAL processes (Linux/macOS shell).
# Usage: tests/net_handshake.sh <godot binary>
# Server and clients are separate Godot processes talking over 127.0.0.1 UDP (ENet).
# Only hello/welcome exists: no gameplay goes over the socket.
set -u
GODOT="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$(mktemp -d)"; W="$DIR/world"
PORT=$(( 24000 + RANDOM % 1000 ))
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
# world content hash, ignoring world.lock (heartbeat) and the player doc, which a welcome
# legitimately rewrites (a fresh request-id epoch, ledger v2; checked separately below), and
# the .bak copies that any save leaves (world.json itself must stay byte-identical).
tree_hash() { (cd "$1" 2>/dev/null && find . -path ./world.lock -prune -o -name 'player_*.json*' -prune -o -name world.json -prune -o -name player_local.adopted -prune -o -name '*.bak' -prune -o -print0 | sort -z | xargs -0 -I{} sh -c 'if [ -f "{}" ]; then echo "{} $(sha256sum < "{}")"; else echo "{} dir"; fi') | sha256sum; }
waitfor() { for i in $(seq 1 150); do grep -q "$2" "$1" && return 0; sleep 0.1; done; return 1; }
srv() { "$GODOT" --headless --path "$ROOT" -- --server "$@" 2>&1; }
cli() { "$GODOT" --headless --path "$ROOT" -- --client "$@" 2>&1; }
t() { "$GODOT" --headless --path "$ROOT" -s res://tests/net_client_cli.gd -- "$@" 2>&1 | grep "^NETTEST"; }
expect() { # name, line, pattern
  echo "$2" | grep -qE "$3" && ok "$1" || bad "$1: $2"
}

srv --world "$W" --port $PORT --seed-planks 4 > "$DIR/s1.txt" &
S1=$!
waitfor "$DIR/s1.txt" "\[server\] ready" && ok "server listening on 127.0.0.1:$PORT" || bad "server start: $(cat "$DIR/s1.txt")"
before=$(tree_hash "$W"); cp "$W/world.json" "$DIR/world_before.json"; cp "$W/player_local.json" "$DIR/local_before.json"; lock_before=$(cat "$W/world.lock/owner.json" | grep -o '"pid":[0-9]*')

# 1. the real client process: connect, hello, welcome, bye
c=$(cli --port $PORT --name rowdy --quit-after-welcome); cc=$?
echo "$c" | grep -q "welcomed as rowdy" && [ $cc -eq 0 ] && ok "client process: handshake welcomed, exit 0" || bad "client: $cc $c"

# 2. hostile and edge cases (separate client processes, each with a fresh connection)
expect "bad protocol version: refused Version, disconnected" "$(t badversion $PORT)" "welcome=0 refuse=Version .*disconnected=true"
expect "malformed packets (not JSON, invalid UTF-8, no type, wrong shape) dropped; hello still welcomed" "$(t malformed $PORT m1)" "welcome=1 refuse= .*disconnected=false"
expect "oversized packet dropped unread; hello still welcomed" "$(t oversized $PORT o1)" "welcome=1 refuse= .*disconnected=false"
expect "flood of bad packets: disconnected (TooManyBadMessages)" "$(t flood $PORT)" "welcome=0 refuse=TooManyBadMessages.*disconnected=true"
expect "duplicate hello: exactly one welcome, connection kept" "$(t duphello $PORT d1)" "welcome=1 refuse= .*disconnected=false"
expect "message before hello: refused NoHello, disconnected" "$(t nohello $PORT)" "welcome=0 refuse=NoHello .*disconnected=true"
expect "silent peer: refused HelloTimeout, disconnected" "$(t silent $PORT)" "welcome=0 refuse=HelloTimeout .*disconnected=true"
expect "intent after welcome: NotAvailable (twice, 2nd replayed), no gameplay" "$(t intent $PORT i1)" "welcome=1 refuse= results=NotAvailable,NotAvailable disconnected=false"
expect "move input after welcome: answered with the server position (correct), connection kept" "$(t move $PORT mv1)" "welcome=1 refuse= results= disconnected=false .*corrects=ok pos=0.50,-2.00"
expect "reconnect isolation: 15 bad, leave, 10 bad + hello -> welcomed (fresh guard)" "$(t reconnect $PORT r1)" "welcome=1 .*disconnected=false"

# 3. peer lifecycle: two live peers; a name already in use is refused; leaving frees it
t hold $PORT twin > "$DIR/h1.txt" &
H1=$!
waitfor "$DIR/s1.txt" "welcomed" ; sleep 0.5
expect "another player with a name in use: refused NameInUse" "$(NETTEST_AS=someone t ok $PORT twin)" "welcome=0 refuse=NameInUse .*disconnected=true"
expect "the same player (key) twice at once: refused AlreadyConnected" "$(NETTEST_AS=twin t ok $PORT twin2)" "welcome=0 refuse=AlreadyConnected .*disconnected=true"
expect "another name connects alongside" "$(t ok $PORT other)" "welcome=1 .*disconnected=false"

# 4. bounded logging: no attacker text ever reaches the log, and each peer has few lines
grep -q "ATTACKER_TEXT" "$DIR/s1.txt" && bad "attacker text was logged" || ok "attacker text never logged"
grep -q "Unicode parsing error" "$DIR/s1.txt" && bad "engine logged invalid UTF-8" || ok "invalid UTF-8 rejected before the engine could log it"
maxper=$(grep -o "^\[net\] peer [0-9]*" "$DIR/s1.txt" | sort | uniq -c | sort -rn | head -1 | awk '{print $1}')
[ "${maxper:-99}" -le 5 ] && ok "at most $maxper log lines for any one peer (connected/welcomed/refused/closed)" || bad "a peer produced $maxper lines"

# 5. the server alone owns the store. Joining creates one player file each and issues
#    request-id epochs; nothing else in the world changes and nothing is created twice
[ "$before" = "$(tree_hash "$W")" ] && ok "no other file in the world folder changed" || bad "world changed during handshakes"
cmp -s "$DIR/local_before.json" "$W/player_local.json" && ok "player_local.json byte-identical (the backup of the old pack)" || bad "player_local.json changed"
grep -q "\"local_profile_adopted_by\": *\"$(cat "$W/player_local.adopted")\"" "$W/world.json" && ok "player_local.adopted names the same player as world.json" || bad "adoption records differ"
python3 - "$DIR/world_before.json" "$W" <<'PY' && ok "world.json: only 'who took over the old pack' was added; 4 planks exist once, every other player file is empty" || bad "joins changed more than they may"
import glob, json, sys
a, b = json.load(open(sys.argv[1])), json.load(open(sys.argv[2] + "/world.json"))
who = b.pop("local_profile_adopted_by")
files = {f.split("player_")[1][:-5]: json.load(open(f)) for f in glob.glob(sys.argv[2] + "/player_k*.json")}
packs = {k: sum(s["quantity"] for s in d["inventory"]) for k, d in files.items()}
sys.exit(0 if a == b and packs.pop(who) == 4 and len(packs) >= 5 and not any(packs.values()) and all(d["player_id"] == k for k, d in files.items()) else 1)
PY
[ "$lock_before" = "$(cat "$W/world.lock/owner.json" | grep -o '"pid":[0-9]*')" ] && ok "world.lock still names the server process" || bad "lock owner changed"
ls "$ROOT" | grep -q "^world" && bad "a client created world files in the project" || ok "no world files created in the project"

# 6. graceful stop with a live, welcomed peer: peer told ShuttingDown; new hellos refused
#    during the drain; final save; lock released
touch "$W.stop"; wait $S1; s1code=$?
wait $H1
grep -q "refuse=ShuttingDown .*disconnected=true" "$DIR/h1.txt" && ok "live peer told ShuttingDown and disconnected" || bad "live peer: $(cat "$DIR/h1.txt")"
[ $s1code -eq 0 ] && [ ! -d "$W/world.lock" ] && grep -q "\[net\] closed" "$DIR/s1.txt" && ok "server exit 0, port closed, lock released" || bad "stop: $s1code $(tail -5 "$DIR/s1.txt")"

srv --world "$W" --port $PORT --test-add-planks 2 --test-drain-seconds 3 > "$DIR/s2.txt" &
S2=$!
waitfor "$DIR/s2.txt" "\[server\] ready"
t hold $PORT keeper > "$DIR/h2.txt" &
H2=$!
waitfor "$DIR/s2.txt" "welcomed"
touch "$W.stop"; waitfor "$DIR/s2.txt" "draining"
late=$(t ok $PORT latecomer)
expect "hello during the drain: refused ShuttingDown (ServerMain.greet gate)" "$late" "welcome=0 refuse=ShuttingDown .*disconnected=true"
wait $S2; s2code=$?; wait $H2
grep -q "draining: 1 peer" "$DIR/s2.txt" && grep -q "refuse=ShuttingDown" "$DIR/h2.txt" && ok "the welcomed peer was told before the save" || bad "drain: $(cat "$DIR/s2.txt")"
[ $s2code -eq 0 ] && ! grep -q "save.*failed\|INCOMPLETE" "$DIR/s2.txt" && ok "stopped after the drain with everything saved, exit 0" || bad "dirty stop: $s2code"
r=$(srv --world "$W" --run-seconds 1.5)
echo "$r" | grep -q "planks=6" && ok "restart shows the change (4 + 2 planks)" || bad "restart: $r"

# 7. port already taken: the second server releases its world lock and exits 8
srv --world "$W" --port $PORT > "$DIR/s3.txt" &
S3=$!
waitfor "$DIR/s3.txt" "\[server\] ready"
o=$(srv --world "$DIR/other" --port $PORT); oc=$?
[ $oc -eq 8 ] && [ ! -d "$DIR/other/world.lock" ] && ok "port in use: exit 8, its world lock released" || bad "port clash: $oc $o"
touch "$W.stop"; wait $S3

rm -rf "$DIR"
if [ $fail -eq 0 ]; then echo "NET HANDSHAKE: PASS"; else echo "NET HANDSHAKE: FAIL"; fi
exit $fail
