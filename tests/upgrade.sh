#!/usr/bin/env bash
# Upgrade test with REAL old code: play the last single-player build (git b040acf, the one
# on the owner's PC), then open the same save with this build. Pack, claim and tree must
# survive, once, and the old player file must stay byte-identical as the backup.
# Usage: tests/upgrade.sh <godot binary>      (needs the git history; native helper built)
set -u
GODOT="$1"; ROOT="$(cd "$(dirname "$0")/.." && pwd)"; OLD=b040acf
T="$(mktemp -d)"; export HOME="$T/home" XDG_DATA_HOME="$T/data"; unset AFTERMATH_STOP_MODE
W="$XDG_DATA_HOME/godot/app_userdata/AFTERMATH/saves/g3_net_dev"; U="$XDG_DATA_HOME/godot/app_userdata/AFTERMATH"
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
mkdir "$T/old"; git -C "$ROOT" archive $OLD | tar x -C "$T/old" || { echo "UPGRADE: UNVERIFIED (no git history)"; exit 2; }
mkdir -p "$T/old/tools/stopctl/build"; cp "$ROOT"/tools/stopctl/build/* "$T/old/tools/stopctl/build/"
timeout 90 "$GODOT" --headless --path "$T/old" --import > /dev/null 2>&1
P=$((29100 + RANDOM % 300))
play() { P=$((P+1)); timeout 60 "$GODOT" --headless --path "$1" -- --client --play-local --port-base $P --test-drive "$2" 2>&1; }
o=$(play "$T/old" "face:rack;hold:0,-1,1.6;wait:0.3;use;face:oak;hold:0,-1,2.6;wait:0.3;use;wait:0.8;use;print:old;close"); c=$?
echo "$o" | grep -q "drive\] old .*axe=1 wood=4" && [ $c -eq 0 ] && ok "old build: took the axe, chopped twice (4 wood), saved" || bad "old build: $c $(echo "$o" | tail -4)"
h=$(sha256sum < "$W/player_local.json")
n=$(play "$ROOT" "print:new;face:rack;hold:0,-1,1.6;wait:0.3;use;print:again;close"); c=$?
echo "$n" | grep -q "drive\] new .*axe=1 wood=4" && [ $c -eq 0 ] && ok "new build: same pack on the first start (1 axe, 4 wood)" || bad "new build: $c $(echo "$n" | tail -5)"
echo "$n" | grep -q "last=take_tool:AlreadyClaimed" && ok "the axe claim came along: no second axe" || bad "claim: $(echo "$n" | grep again)"
[ "$h" = "$(sha256sum < "$W/player_local.json")" ] && ok "player_local.json byte-identical (backup)" || bad "old file changed"
[ "$(ls "$W"/player_k*.json | wc -l)" = 1 ] && [ -s "$U/dev_identity.key" ] && ok "one player file, one identity key" || bad "files: $(ls "$W" "$U")"
n2=$(play "$ROOT" "print:third;close")
echo "$n2" | grep -q "drive\] third .*axe=1 wood=4" && ok "next start: still there, still the same player" || bad "third: $(echo "$n2" | tail -4)"
mv "$U/dev_identity.key" "$U/kept.key"
n3=$(play "$ROOT" "print:stranger;close")
echo "$n3" | grep -q "drive\] stranger .*axe=0 wood=0" && ok "someone with another key starts with an empty pack" || bad "stranger: $(echo "$n3" | tail -4)"
echo garbage > "$U/dev_identity.key"
n4=$(play "$ROOT" "print:x;close"); c=$?
[ $c -eq 9 ] && echo "$n4" | grep -q "dev_identity.key is damaged" && [ "$(cat "$U/dev_identity.key")" = garbage ] && ! echo "$n4" | grep -q "started server" && ok "damaged key file: reported, exit 9, not replaced, no server started" || bad "damaged key: $c $(echo "$n4" | tail -3)"
mv "$U/kept.key" "$U/dev_identity.key"
n5=$(play "$ROOT" "print:back;close")
echo "$n5" | grep -q "drive\] back .*axe=1 wood=4" && ok "key restored: the pack is back" || bad "back: $(echo "$n5" | tail -4)"
rm -rf "$T"
if [ $fail -eq 0 ]; then echo "UPGRADE: PASS"; else echo "UPGRADE: FAIL"; fi
exit $fail
