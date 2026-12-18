#!/usr/bin/env bash
# Lock race between real processes: N contenders start at the same instant on one world
# directory. Pass = exactly one WON, and it still held the lock 3 s later.
# Usage: tests/lock_race.sh <godot binary> [contenders=8]
set -u
GODOT="$1"; N="${2:-8}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$(mktemp -d)"
run_round() {
  local label="$1"; local start; start=$(python3 -c "import time; print(time.time() + 4)")
  local out="$DIR/out_$label.txt"; : > "$out"
  for i in $(seq 1 "$N"); do
    "$GODOT" --headless --path "$ROOT" -s res://tests/lock_race_cli.gd -- "$DIR/world" "$start" "p$i" >> "$out" 2>&1 &
  done
  wait
  local won; won=$(grep -c "WON" "$out")
  local held; held=$(grep -c "still_holds=true" "$out")
  echo "$label: contenders=$N won=$won held_after_3s=$held"
  grep "RACE" "$out" | sort | sed 's/^/  /'
  [ "$won" -eq 1 ] && [ "$held" -eq 1 ]
}
mkdir -p "$DIR/world"
ok=0
run_round "free_lock" || ok=1
# stale lock: a dead holder's lock (heartbeat long ago) -> exactly one takes it over
mkdir -p "$DIR/world/world.lock"
echo '{"name":"dead","token":"dead","generation":1,"heartbeat":1000}' > "$DIR/world/world.lock/owner.json"
run_round "stale_takeover" || ok=1
echo "stale lock copies kept aside: $(ls -d "$DIR"/world/world.lock.stale-* 2>/dev/null | wc -l)"
rm -rf "$DIR"
if [ $ok -eq 0 ]; then echo "LOCK RACE: PASS"; else echo "LOCK RACE: FAIL"; fi
exit $ok
