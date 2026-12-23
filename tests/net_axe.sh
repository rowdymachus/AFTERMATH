#!/usr/bin/env bash
# Taking the STARTER AXE over loopback ENet, separate processes (owner approval
# 2026-12-20): server-validated, a durable ONE-TIME claim in the player doc. There is no
# drop / trade / sell / destroy / general inventory API, so "take it again after losing
# it" cannot be reached over the network; GameSession unit test G22 covers that case.
# Usage: tests/net_axe.sh <godot binary>       (Linux/macOS shell)
# DEV/test fixture on the SERVER only: --test-player-pos (net_move.sh walks there for real).
set -u
GODOT="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$(mktemp -d)"
P=$(( 27000 + RANDOM % 900 ))
NEAR="-5,0,0"                     # 1 m from rack_1 at (-6,0,0); spawn (0,0,-2) is ~6.3 m away
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
pf() { bash "$ROOT/tests/player_file.sh" "$1" "${2:-rowdy}"; }   # that test player's save file
waitfor() { for i in $(seq 1 150); do grep -q "$2" "$1" && return 0; sleep 0.1; done; return 1; }
t() { "$GODOT" --headless --path "$ROOT" -s res://tests/net_client_cli.gd -- "$@" 2>&1 | grep "^NETTEST"; }
expect() { echo "$2" | grep -qE "$3" && ok "$1" || bad "$1: $2"; }
axes() { python3 -c "import json; d=json.load(open('$(pf "$1")')); print(sum(s['quantity'] for s in d['inventory'] if s['item_id']=='axe_basic'))"; }
claimed() { python3 -c "import json; d=json.load(open('$(pf "$1")')); print(d.get('claims',{}).get('starter_axe') is True)"; }
start() { # world, port, extra...
  local w="$1" p="$2"; shift 2
  "$GODOT" --headless --path "$ROOT" -- --server --world "$w" --port "$p" "$@" > "$w.log" 2>&1 &
  echo $! > "$w.pid"; waitfor "$w.log" "\[server\] ready"
}
stop() { touch "$1.stop"; wait "$(cat "$1.pid")" 2>/dev/null; }

# 1. take: ok, saved at once with the claim in the same commit
W="$DIR/w1"; start "$W" $P --test-player-pos $NEAR
R=$(t take_tool $P rowdy)
expect "take the starter axe: ok" "$R" "welcome=1 .*results=ok"
[ "$(axes "$W")" = "1" ] && [ "$(claimed "$W")" = "True" ] && ok "saved at once: 1 axe and claims.starter_axe=true in the player file" || bad "files: axes=$(axes "$W") claimed=$(claimed "$W")"
E1=$(echo "$R" | grep -o "epoch=[0-9]*" | cut -d= -f2)
# 2. a second take (new request id, new connection): AlreadyClaimed
expect "take again: AlreadyClaimed" "$(t take_tool $P rowdy)" "results=AlreadyClaimed "
# 3. the first request id sent again from a NEW connection: a replay, not a second axe
expect "first request id replayed from a new connection: ok, replayed" "$(t take_rid $P rowdy "$E1:1")" "results=ok-?[0-9]*R "
[ "$(axes "$W")" = "1" ] && ok "still exactly 1 axe" || bad "axes=$(axes "$W")"
# 4. a second player takes THEIR one axe; the first player's claim is not affected
t hold $P rowdy > "$DIR/hold.txt" &
H=$!
waitfor "$W.log" "peer .* welcomed"; sleep 0.5
expect "a second player's own axe: ok" "$(t take_tool $P neighbour)" "welcome=1 .*results=ok"
expect "but only one: AlreadyClaimed" "$(t take_tool $P neighbour)" "results=AlreadyClaimed "
[ "$(axes "$W")" = "1" ] && ok "the first player still has exactly 1" || bad "axes=$(axes "$W")"
stop "$W"; wait $H
# 5. restart: the claim is durable
start "$W" $((P+1)) --test-player-pos $NEAR
expect "after a server restart: AlreadyClaimed" "$(t take_tool $((P+1)) rowdy)" "results=AlreadyClaimed "
[ "$(axes "$W")" = "1" ] && ok "still exactly 1 axe after restart" || bad "axes=$(axes "$W")"
stop "$W"

# 6. two takes on one connection, the second after the cooldown: ok then AlreadyClaimed
W="$DIR/w2"; start "$W" $((P+2)) --test-player-pos $NEAR
expect "take twice on one connection: ok, then AlreadyClaimed" "$(t take_twice $((P+2)) rowdy)" "results=ok-?[0-9]*,AlreadyClaimed "
[ "$(axes "$W")" = "1" ] && ok "exactly 1 axe" || bad "axes=$(axes "$W")"
stop "$W"

# 7. out of reach (server-held spawn position): TooFar, nothing saved
W="$DIR/w3"; start "$W" $((P+3))
expect "take from spawn: TooFar" "$(t take_tool $((P+3)) rowdy)" "results=TooFar "
[ "$(axes "$W")" = "0" ] && [ "$(claimed "$W")" = "False" ] && ok "no axe and no claim on disk" || bad "TooFar changed files: axes=$(axes "$W") claimed=$(claimed "$W")"
stop "$W"

# 8. migration: an older save that HAS the axe but no claim record is treated as claimed
W="$DIR/w4"; start "$W" $((P+4)) --test-player-pos $NEAR; t take_tool $((P+4)) rowdy > /dev/null; stop "$W"
python3 - "$(pf "$W")" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d.pop("claims", None); json.dump(d, open(sys.argv[1], "w"), indent="\t")
PY
[ "$(claimed "$W")" = "False" ] && ok "fixture: claim record removed by hand (pre-claims save)" || bad "fixture"
start "$W" $((P+5)) --test-player-pos $NEAR
expect "old save holding the axe: AlreadyClaimed" "$(t take_tool $((P+5)) rowdy)" "results=AlreadyClaimed "
stop "$W"
[ "$(axes "$W")" = "1" ] && [ "$(claimed "$W")" = "True" ] && ok "migration wrote the claim back; still 1 axe" || bad "migration: axes=$(axes "$W") claimed=$(claimed "$W")"

rm -rf "$DIR"
if [ $fail -eq 0 ]; then echo "NET AXE: PASS"; else echo "NET AXE: FAIL"; fi
exit $fail
