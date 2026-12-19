#!/usr/bin/env bash
# The standalone build must never open, migrate or change the legacy G2 slot
# (user://saves/slot_1). Real process, disposable fixture: HOME/XDG_DATA_HOME point at a
# temporary folder, so Godot's user:// is a throwaway copy, never anyone's real data.
# Usage: tests/owner_slot.sh <godot binary>      (Linux/macOS shell)
set -u
GODOT="$1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
fail=0
ok()  { echo "  PASS $1"; }
bad() { echo "  FAIL $1"; fail=1; }
export HOME="$T/home" XDG_DATA_HOME="$T/data"
UD="$XDG_DATA_HOME/godot/app_userdata/AFTERMATH"
SLOT="$UD/saves/slot_1"
mkdir -p "$SLOT"
# sentinels: a valid-looking G2 save and backup, with marker bytes
printf '{"schema_version":2,"SENTINEL":"main-%s"}' "$$" > "$SLOT/save.json"
printf '{"schema_version":2,"SENTINEL":"bak-%s"}' "$$" > "$SLOT/save.json.bak"
snap() { (cd "$SLOT" && find . -print0 | sort -z | xargs -0 -I{} sh -c 'if [ -f "{}" ]; then echo "{} $(sha256sum < "{}")"; else echo "{} dir"; fi'); }
before=$(snap)

out=$("$GODOT" --headless --path "$ROOT" --quit-after 120 2>&1); code=$?
echo "$out" | grep -q "started=true save_dir=user://saves/g3_dev" && [ $code -eq 0 ] \
  && ok "standalone started in the DEV slot (user://saves/g3_dev), exit 0" || bad "start: $code $(echo "$out" | grep main)"
[ "$before" = "$(snap)" ] && ok "legacy slot_1: save.json and .bak byte-identical, nothing added or removed" || bad "slot_1 changed:
$(snap)"
ls "$SLOT" | grep -qE "world|player_|journal|lock|corrupt" && bad "migration or lock artifacts in slot_1" || ok "no migration, journal, lock or corrupt-copy artifacts in slot_1"
[ -f "$UD/saves/g3_dev/lock.generation" ] && ok "the DEV slot (in the throwaway user folder) is the one the game opened" || bad "g3_dev not used: $(ls "$UD/saves" 2>&1)"

rm -rf "$T"
if [ $fail -eq 0 ]; then echo "OWNER SLOT: PASS"; else echo "OWNER SLOT: FAIL"; fi
exit $fail
