#!/usr/bin/env bash
# World-lock tests with REAL processes (Linux/macOS shell; uses kill -STOP/-CONT).
# Usage: tests/lock_race.sh <godot binary> [contenders=8]
set -u
GODOT="$1"; N="${2:-8}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$(mktemp -d)"
gd() { "$GODOT" --headless --path "$ROOT" -s res://tests/lock_race_cli.gd -- "$@" 2>&1 | grep -E "^(RACE|HOLD|WRITER|CHECK|HOSTID)"; }
fail=0
note() { echo "$1"; }

race_round() {
  local label="$1"; local start; start=$(python3 -c "import time; print(time.time() + 4)")
  local out="$DIR/out_$label.txt"; : > "$out"
  for i in $(seq 1 "$N"); do gd race "$DIR/w" "$start" "p$i" >> "$out" & done
  wait
  local won held; won=$(grep -c " WON" "$out"); held=$(grep -c "still_holds=true" "$out")
  note "$label: contenders=$N won=$won held_after_3s=$held"
  sed 's/^/  /' "$out" | sort
  [ "$won" -eq 1 ] && [ "$held" -eq 1 ] || fail=1
}

# 1. free lock
rm -rf "$DIR/w"; mkdir -p "$DIR/w"; race_round free_lock
# 2. dead owner (pid that does not exist, this machine): exactly one takes over
HOST=$(gd hostid | awk '{print $2}')
rm -rf "$DIR/w"; mkdir -p "$DIR/w/world.lock"
echo "{\"name\":\"dead\",\"token\":\"dead\",\"generation\":1,\"host\":\"$HOST\",\"pid\":4000000,\"heartbeat\":1000}" > "$DIR/w/world.lock/owner.json"
race_round dead_owner_takeover
# 3. frozen owner (alive, SIGSTOP): nobody gets in, however long it is frozen
rm -rf "$DIR/w"; mkdir -p "$DIR/w"
"$GODOT" --headless --path "$ROOT" -s res://tests/lock_race_cli.gd -- hold "$DIR/w" holder > "$DIR/hold.txt" 2>&1 &
HP=$!
for i in $(seq 1 50); do grep -q HELD "$DIR/hold.txt" && break; sleep 0.2; done
GP=$(pgrep -f "lock_race_cli.gd -- hold $DIR/w" | head -1)
kill -STOP "$GP"
out="$DIR/frozen.txt"; : > "$out"
for i in $(seq 1 4); do (for k in 1 2 3 4; do gd checker "$DIR/w" "c$i"; sleep 1; done) >> "$out" & done
wait $(jobs -p | grep -v "^$HP$") 2>/dev/null
kill -CONT "$GP"; wait $HP
won=$(grep -c "CHECK .* WON" "$out"); lost=$(grep -c "LOST Alive" "$out")
note "frozen_owner: attempts=$((lost+won)) won=$won lost_alive=$lost"
grep "still_holds" "$DIR/hold.txt" | sed 's/^/  /'
[ "$won" -eq 0 ] && grep -q "still_holds=true" "$DIR/hold.txt" || fail=1
# 4. writer frozen INSIDE a save (between world and player file), then dies without release
rm -rf "$DIR/w"; mkdir -p "$DIR/w"
"$GODOT" --headless --path "$ROOT" -s res://tests/lock_race_cli.gd -- writer "$DIR/w" writer > "$DIR/writer.txt" 2>&1 &
WP=$!
for i in $(seq 1 100); do grep -q frozen_mid_write "$DIR/writer.txt" && break; sleep 0.1; done
out="$DIR/mid.txt"; : > "$out"
for i in $(seq 1 4); do gd checker "$DIR/w" "m$i" >> "$out" & done
wait $(jobs -p | grep -v "^$WP$") 2>/dev/null
wait $WP
after=$(gd checker "$DIR/w" after)
won_during=$(grep -c "WON" "$out")
note "frozen_mid_write: during_freeze won=$won_during (must be 0); writer: $(grep SAVED "$DIR/writer.txt")"
note "  after the writer died: $after"
[ "$won_during" -eq 0 ] && echo "$after" | grep -q "WON took_over=true state=4 planks 1 walls" || fail=1
rm -rf "$DIR"
if [ $fail -eq 0 ]; then echo "LOCK RACE: PASS"; else echo "LOCK RACE: FAIL"; fi
exit $fail
