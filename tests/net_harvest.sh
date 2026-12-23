#!/usr/bin/env bash
# The one approved gameplay network intent: HARVEST over loopback ENet, separate
# processes (owner approval 2026-12-20). The server decides everything; the harness reads
# the saved files afterwards as the trusted observer (clients never touch them).
# Usage: tests/net_harvest.sh <godot binary>       (Linux/macOS shell)
# DEV/test fixtures used on the SERVER only: --test-give-tool axe_basic and --test-player-pos,
# so these cases stay focused on harvest. Taking the axe and walking over the network are
# tested for real in net_axe.sh and net_move.sh (the "loop" case does the whole path).
set -u
GODOT="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$(mktemp -d)"
P=$(( 26000 + RANDOM % 900 ))
NEAR="5,0,0"                      # 1 m from oak_1 at (6,0,0); spawn (0,0,-2) is ~6.3 m away
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
pf() { bash "$ROOT/tests/player_file.sh" "$1" "${2:-rowdy}"; }   # that test player's save file
waitfor() { for i in $(seq 1 150); do grep -q "$2" "$1" && return 0; sleep 0.1; done; return 1; }
t() { "$GODOT" --headless --path "$ROOT" -s res://tests/net_client_cli.gd -- "$@" 2>&1 | grep "^NETTEST"; }
t2() { t "$@"; }
expect() { echo "$2" | grep -qE "$3" && ok "$1" || bad "$1: $2"; }
# wood / oak_1 remaining as saved on disk
wood() { python3 -c "import json,sys; d=json.load(open('$(pf "$1")')); print(sum(s['quantity'] for s in d['inventory'] if s['item_id']=='wood'))"; }
left() { python3 -c "import json; d=json.load(open('$1/world.json')); r=d['resources'].get('oak_1'); print(r['remaining'] if r else 4)"; }
start() { # world, port, extra...
  local w="$1" p="$2"; shift 2
  "$GODOT" --headless --path "$ROOT" -- --server --world "$w" --port "$p" "$@" > "$w.log" 2>&1 &
  echo $! > "$w.pid"; waitfor "$w.log" "\[server\] ready"
}
stop() { touch "$1.stop"; wait "$(cat "$1.pid")" 2>/dev/null; }

# 1. success: one harvest, result from the server, saved immediately
W="$DIR/w1"; start "$W" $P --test-give-tool axe_basic --test-player-pos $NEAR
expect "harvest by the session owner: ok, 3 left" "$(t harvest $P rowdy)" "welcome=1 .*results=ok3 "
[ "$(wood "$W")" = "2" ] && [ "$(left "$W")" = "3" ] && ok "saved at once: 2 wood in the player file, oak_1 has 3 left in the world file" || bad "files: wood=$(wood "$W") left=$(left "$W")"
# 2. duplicate seq: replayed from the cache, executed once
expect "the same seq twice: two identical results, executed once" "$(t harvest_dup $P rowdy)" "results=ok2,ok2 "
[ "$(wood "$W")" = "4" ] && ok "exactly one more harvest on disk (4 wood)" || bad "dup: wood=$(wood "$W")"
# 3. spam: 30 distinct seqs at once -> rate limit + cooldown, at most one success
r=$(t harvest_spam $P rowdy); n=$(echo "$r" | grep -o "ok[0-9]" | wc -l)
echo "$r" | grep -q "RateLimited" && echo "$r" | grep -q "Cooldown" && [ "$n" -le 1 ] \
  && ok "30 intents at once: RateLimited + Cooldown, $n success" || bad "spam: $r"
w_after_spam=$(wood "$W")
# 4. invalid targets and other intents: refused, nothing changes
sleep 1   # past the 0.9 s cooldown of the spam's one success (cooldown is checked first)
# the 200-char node id breaks the protocol's 128-char string limit: dropped at the edge
# (a strike, no result), so only 4 results come back
expect "unknown node / bad id / craft / missing request id: refused; over-long id dropped at the edge" "$(t harvest_bad $P rowdy)" "results=UnknownNode,BadIntent,NotAvailable,BadRequestId "
# 5. a second player harvests at the same time: into THEIR pack, from the SAME tree
t hold $P rowdy > "$DIR/hold.txt" &
H=$!
waitfor "$W.log" "peer .* welcomed" ; sleep 0.5
l0=$(left "$W")
expect "a second player harvests while the first is connected: ok" "$(t harvest $P neighbour)" "welcome=1 .*results=ok$((l0-1)) .*\"wood\":0"
nb=$(python3 -c "import json; d=json.load(open('$(pf "$W" neighbour)')); print(sum(s['quantity'] for s in d['inventory'] if s['item_id']=='wood'))")
[ "$(wood "$W")" = "$w_after_spam" ] && [ "$nb" = 2 ] && [ "$(left "$W")" = $((l0-1)) ] && ok "their own 2 wood, the first player's pack unchanged, one unit less on the shared tree" || bad "packs: $(wood "$W") $nb left=$(left "$W")"
stop "$W"; wait $H
grep -q "attacker\|ATTACKER" "$W.log" && bad "request text logged" || ok "no request text in the server log"

# 6. out of range: the server-held position (spawn) is too far; no tool
W="$DIR/w2"; start "$W" $((P+1)) --test-give-tool axe_basic
expect "out of range (server-held spawn position): TooFar" "$(t harvest $((P+1)) rowdy)" "results=TooFar "
stop "$W"
W="$DIR/w3"; start "$W" $((P+2)) --test-player-pos $NEAR
expect "no axe: NoTool" "$(t harvest $((P+2)) rowdy)" "results=NoTool "
[ "$(wood "$W")" = "0" ] && ok "refusals changed nothing on disk" || bad "w3 wood=$(wood "$W")"
stop "$W"

# 7. depleted: 4 harvests, then Depleted; the server restart keeps the stump
W="$DIR/w4"; start "$W" $((P+3)) --test-give-tool axe_basic --test-player-pos $NEAR
expect "4 harvests 1 s apart, the 5th: Depleted" "$(t harvest_deplete $((P+3)) rowdy)" "results=ok3,ok2,ok1,ok0,Depleted "
[ "$(wood "$W")" = "8" ] && [ "$(left "$W")" = "0" ] && ok "8 wood saved, oak_1 at 0" || bad "deplete files: wood=$(wood "$W") left=$(left "$W")"
# 8. disconnect / reconnect: the welcome shows what really happened; a new request works
expect "reconnect: the welcome reports the saved state (8 wood, oak_1 = 0)" "$(t watch $((P+3)) rowdy)" '"nodes":\{"oak_1":0(\.0)?\},"pos":.*"wood":8(\.0)?\}'
stop "$W"
# 9. server restart: graceful stop -> restart -> same world, same state
start "$W" $((P+3)) --test-player-pos $NEAR
grep -q "source=files" "$W.log" && ok "restart reopened the same world (source=files)" || bad "restart: $(cat "$W.log")"
expect "after restart: still 8 wood and a stump; harvest refused Depleted" "$(t watch_then_harvest $((P+3)) rowdy)" 'results=Depleted .*"nodes":\{"oak_1":0(\.0)?\},"pos":.*"wood":8(\.0)?\}'
stop "$W"
# 10. crash right after a harvest: the reply was only sent after the save
W="$DIR/w5"; start "$W" $((P+4)) --test-give-tool axe_basic --test-player-pos $NEAR
expect "harvest before the crash: ok" "$(t harvest $((P+4)) rowdy)" "results=ok3 "
kill -9 "$(cat "$W.pid")"; wait "$(cat "$W.pid")" 2>/dev/null
start "$W" $((P+4)) --test-player-pos $NEAR
expect "after kill -9 and restart the harvest is still there (2 wood, 3 left)" "$(t watch $((P+4)) rowdy)" '"nodes":\{"oak_1":3(\.0)?\},"pos":.*"wood":2(\.0)?\}'
stop "$W"

# 11. lost reply -> reconnect -> retry with the SAME request id: executed once
W="$DIR/w6"; start "$W" $((P+5)) --test-give-tool axe_basic --test-player-pos $NEAR
RA=$(t2 lost_reply $((P+5)) rowdy 1 | grep -o "rid=[0-9]*:[0-9]*" | cut -d= -f2)
waitfor "$W.log" "harvest by rowdy: ok=true"
[ -n "$RA" ] && [ "$(wood "$W")" = "2" ] && ok "lost reply: the server committed and saved the harvest (2 wood, rid $RA)" || bad "lost reply: rid=$RA wood=$(wood "$W")"
expect "retry with the same request id after reconnect: answered from the record (ok3R), not executed" "$(t retry $((P+5)) rowdy "$RA")" "results=ok3R "
[ "$(wood "$W")" = "2" ] && [ "$(left "$W")" = "3" ] && ok "still exactly one harvest on disk (2 wood, 3 left)" || bad "retry: wood=$(wood "$W") left=$(left "$W")"
# 12. ... and across a server crash + restart (the record is in the same save as the change)
kill -9 "$(cat "$W.pid")"; wait "$(cat "$W.pid")" 2>/dev/null
start "$W" $((P+5)) --test-player-pos $NEAR
expect "retry after kill -9 + restart: still answered from the record (ok3R)" "$(t retry $((P+5)) rowdy "$RA")" "results=ok3R "
[ "$(wood "$W")" = "2" ] && ok "exactly once across reconnect AND restart (2 wood)" || bad "restart retry: wood=$(wood "$W")"
expect "a request without a request id: BadRequestId" "$(t no_rid $((P+5)) rowdy)" "results=BadRequestId "
expect "a request id from an epoch never issued: BadRequestId (a client cannot invent epochs)" "$(t retry $((P+5)) rowdy 999999:1)" "results=BadRequestId "
# 12b. retention horizon: after more than 16 newer epochs (connections) the old id is
#      no longer checkable -> RequestExpired, never executed; also after a restart
for i in $(seq 1 17); do NETTEST_LIMIT=0.3 t watch $((P+5)) rowdy > /dev/null; done
expect "old request id after 17 newer epochs: RequestExpired (refused, not executed)" "$(t retry $((P+5)) rowdy "$RA")" "results=RequestExpired "
[ "$(wood "$W")" = "2" ] && ok "expired retry changed nothing (2 wood)" || bad "expired: wood=$(wood "$W")"
stop "$W"; start "$W" $((P+5)) --test-player-pos $NEAR
expect "after a restart the expired id is still refused (RequestExpired)" "$(t retry $((P+5)) rowdy "$RA")" "results=RequestExpired "
[ "$(wood "$W")" = "2" ] && ok "still 2 wood" || bad "expired after restart: wood=$(wood "$W")"
stop "$W"

# 13. two eligible requests compete for oak_1's LAST unit
W="$DIR/w7"; start "$W" $((P+6)) --test-give-tool axe_basic --test-player-pos $NEAR
expect "three harvests leave one unit" "$(t harvest_three $((P+6)) rowdy)" "results=ok3,ok2,ok1 "
R=$(t race_last $((P+6)) rowdy 1 2); E=$(echo "$R" | grep -o "epoch=[0-9]*" | cut -d= -f2)
expect "two requests for the last unit at once: one wins (ok0), the other is refused (Cooldown)" "$R" "results=ok0,Cooldown "
[ "$(wood "$W")" = "8" ] && [ "$(left "$W")" = "0" ] && ok "disk consistent: 8 wood, oak_1 at 0" || bad "race: wood=$(wood "$W") left=$(left "$W")"
sleep 1
expect "the winner's request id replayed at the boundary: ok0R (not Depleted, not executed)" "$(t retry $((P+6)) rowdy "$E:1")" "results=ok0R "
sleep 1
expect "the loser's request id retried later: Depleted (re-evaluated, nothing to take)" "$(t retry $((P+6)) rowdy "$E:2")" "results=Depleted "
[ "$(wood "$W")" = "8" ] && ok "still 8 wood" || bad "after race retries: wood=$(wood "$W")"
stop "$W"

# 14. refusal semantics: a REFUSED id is not recorded; retried after the cooldown it is
#     re-evaluated and succeeds once; retried again it is a replay
W="$DIR/w8"; start "$W" $((P+7)) --test-give-tool axe_basic --test-player-pos $NEAR
R=$(t harvest_then_same $((P+7)) rowdy)
expect "same id: Cooldown first, then ok after the cooldown (re-evaluated, executed once)" "$R" "results=ok3,Cooldown,ok2 "
E=$(echo "$R" | grep -o "epoch=[0-9]*" | cut -d= -f2)
expect "that id retried again: replay (ok2R), not executed" "$(t retry $((P+7)) rowdy "$E:2")" "results=ok2R "
[ "$(wood "$W")" = "4" ] && ok "two harvests in total on disk (4 wood)" || bad "refused retry: wood=$(wood "$W")"
stop "$W"

rm -rf "$DIR"
if [ $fail -eq 0 ]; then echo "NET HARVEST: PASS"; else echo "NET HARVEST: FAIL"; fi
exit $fail
