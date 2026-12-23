#!/usr/bin/env bash
# Server-authoritative MOVEMENT over loopback ENet, separate processes (owner approval
# 2026-12-20). Clients send inputs {n, dir, ms}; the server integrates (ServerMotion) and
# answers "correct" with ITS position. No client ever sends a position that is used.
# Usage: tests/net_move.sh <godot binary>       (Linux/macOS shell)
set -u
GODOT="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$(mktemp -d)"
P=$(( 28000 + RANDOM % 900 ))
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
pf() { bash "$ROOT/tests/player_file.sh" "$1" "${2:-rowdy}"; }   # that test player's save file
waitfor() { for i in $(seq 1 150); do grep -q "$2" "$1" && return 0; sleep 0.1; done; return 1; }
t() { "$GODOT" --headless --path "$ROOT" -s res://tests/net_client_cli.gd -- "$@" 2>&1 | grep "^NETTEST"; }
expect() { echo "$2" | grep -qE "$3" && ok "$1" || bad "$1: $2"; }
# the server position a client last saw ("pos=x,z") and the welcome snapshot's position
posx() { echo "$1" | grep -o " pos=[-0-9.]*,[-0-9.]*" | tail -1 | sed 's/ pos=//' | cut -d, -f1; }
youpos() { echo "$1" | grep -o '"pos":\[[^]]*\]' | head -1 | sed 's/"pos":\[//; s/\]//'; }
le() { python3 -c "import sys; sys.exit(0 if float('$1') <= float('$2') else 1)"; }
near() { python3 -c "import sys; a=[float(x) for x in '$1'.split(',')]; b=[float(x) for x in '$2'.split(',')]; sys.exit(0 if len(a)==len(b) and max(abs(x-y) for x,y in zip(a,b)) <= $3 else 1)"; }
wood() { python3 -c "import json; d=json.load(open('$(pf "$1")')); print(sum(s['quantity'] for s in d['inventory'] if s['item_id']=='wood'))"; }
axes() { python3 -c "import json; d=json.load(open('$(pf "$1")')); print(sum(s['quantity'] for s in d['inventory'] if s['item_id']=='axe_basic'))"; }
start() { local w="$1" p="$2"; shift 2
  "$GODOT" --headless --path "$ROOT" -- --server --world "$w" --port "$p" "$@" > "$w.log" 2>&1 &
  echo $! > "$w.pid"; waitfor "$w.log" "\[server\] ready"; }
stop() { touch "$1.stop"; wait "$(cat "$1.pid")" 2>/dev/null; }

# 1. the real loop, inputs only: spawn -> rack -> take axe -> oak -> harvest
W="$DIR/w1"; start "$W" $P
R=$(t loop $P rowdy)
echo "$R" | sed 's/^/      /'
expect "walk to the rack and take the axe, walk to the oak and harvest: ok, ok3" "$R" "results=ok-?[0-9]*,ok3 "
[ "$(axes "$W")" = "1" ] && [ "$(wood "$W")" = "2" ] && ok "on disk: 1 axe, 2 wood" || bad "loop files: axes=$(axes "$W") wood=$(wood "$W")"
echo "$R" | grep -q "TooFar" && bad "the loop hit TooFar" || ok "no TooFar on the way"
stop "$W"

W="$DIR/w2"; start "$W" $((P+1))
# 2. speed hack: 40 max-length inputs in one frame after a 0.5 s pause
R=$(t speedhack $((P+1)) rowdy)
X=$(posx "$R")
le "${X:-99}" 1.30 && ok "40 inputs x 200 ms at once moved only ${X} m (<= 5 m/s x 0.25 s banked)" || bad "speed hack moved to $X: $R"
echo "$R" | grep -qE "TooFast|RateLimited|disconnected=true" && ok "excess inputs refused (TooFast / rate limit)" || bad "no refusal: $R"
# 3. teleport: a move carrying a position and an over-long dir are dropped at the edge
R=$(t teleport $((P+1)) rowdy)
B=$(youpos "$R")
X=$(posx "$R")
python3 -c "import sys; b=[float(v) for v in '$B'.split(',')]; sys.exit(0 if abs(float('$X')-(b[0]+0.5))<0.02 else 1)" \
  && ok "position field and dir [50,0] ignored; one valid 100 ms input moved 0.5 m (x $B -> $X)" || bad "teleport: $R"
expect "no correction for the dropped packets (only the valid input answered)" "$R" "corrects=ok pos="
# 4. stale / replayed input numbers move nothing
R=$(t stale $((P+1)) rowdy)
expect "n=5 ok, then n=5 and n=3 again: StaleMove, StaleMove" "$R" "corrects=ok,StaleMove,StaleMove "
# 5. reconnect keeps the server position
R=$(t walk $((P+1)) rowdy "0,1" 0.5)
END=$(echo "$R" | grep -o " pos=[-0-9.,]*" | sed 's/ pos=//')
R2=$(t watch $((P+1)) rowdy)
YP=$(youpos "$R2")
Y3=$(python3 -c "v='$YP'.split(','); print(v[0]+','+v[2])")
near "$Y3" "$END" 0.01 && ok "reconnect: the welcome reports the same server position ($END)" || bad "reconnect: walked to $END, welcome says $YP"
# 6. another player moves only themselves
t hold $((P+1)) rowdy > "$DIR/hold.txt" &
H=$!
waitfor "$W.log" "peer .* welcomed"; sleep 0.5
expect "another player starts at spawn and moves themselves" "$(t move $((P+1)) neighbour)" "corrects=ok pos=0.50,-2.00"
YP2=$(NETTEST_LIMIT=0.5 t watch $((P+1)) neighbour); wait $H; YP3=$(youpos "$(t watch $((P+1)) rowdy)")
[ "$YP3" = "$YP" ] && [ "$(youpos "$YP2")" != "$YP" ] && ok "the first player did not move ($YP3)" || bad "positions mixed up: before $YP after $YP3 other $(youpos "$YP2")"
stop "$W"
# 7. server restart: position is not saved in this DEV slice -> spawn
start "$W" $((P+2))
YP=$(youpos "$(t watch $((P+2)) rowdy)")
near "$YP" "0,0,-2" 0.001 && ok "after a server restart: spawn (0,0,-2)" || bad "restart position: $YP"
# restart-to-spawn grants nothing: the oak and the rack are out of reach again
expect "after restart, harvest from spawn: TooFar" "$(t harvest $((P+2)) rowdy)" "results=TooFar "
expect "after restart, take the axe from spawn: TooFar" "$(t take_tool $((P+2)) rowdy)" "results=TooFar "
stop "$W"

# 8. collisions and bounds
W="$DIR/w3"; start "$W" $((P+3)) --test-player-pos 3,0,0
X=$(posx "$(t walk $((P+3)) rowdy "1,0" 1.5)")
near "$X" "5.0" 0.01 && ok "walking into the oak stops at its rim (x=$X)" || bad "oak collider: x=$X"
stop "$W"
W="$DIR/w4"; start "$W" $((P+4)) --test-player-pos 29,0,0
X=$(posx "$(t walk $((P+4)) rowdy "1,0" 1.0)")
near "$X" "30.0" 0.001 && ok "the world bound holds (x=$X)" || bad "bound: x=$X"
stop "$W"
grep -q "ATTACKER\|\"pos\"" "$W.log" && bad "request text logged" || ok "no request text in the server log"

rm -rf "$DIR"
if [ $fail -eq 0 ]; then echo "NET MOVE: PASS"; else echo "NET MOVE: FAIL"; fi
exit $fail
