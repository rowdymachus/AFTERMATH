class_name SplitSaveStore
extends RefCounted
## G3.0 persistence: the world and each player in separate files, kept consistent by a
## journal, plus a single-writer lock for the world directory. (G3 design v0, "save split".)
##
## Files in the world directory:
##   world.json            structures, resources, timestamps (+ quarantine/repair log of those)
##   player_<id>.json      that player's inventory (+ quarantine entries for inventory)
##   journal.json          only while a save is in progress: the complete new content of
##                         every file this save writes
##   world.lock            who may write this directory (process + heartbeat)
##   save.json             the G2 single-file save; read once for migration, then left as a backup
## Each data file is written by LocalSaveBackend (temp + read-back + .bak, tested matrix)
## and is a valid SaveSchema document by itself (with "role": "world" / "player").
##
## Commit protocol (save):
##   1. write journal.json.tmp, read it back, rename to journal.json  (the commit point)
##   2. write every file in the journal
##   3. remove journal.json
## Load: if journal.json exists, write its files again (idempotent: same full content),
## then remove it. So a crash anywhere leaves either the old state (journal never
## committed) or the new state (journal replayed) - never world from one save and
## player from another. Planks cannot be duplicated or lost between the two files.
##
## In memory GameSession keeps working on ONE combined SaveSchema dictionary
## (inventory + structures + resources); this store splits and joins it.

const JOURNAL := "journal.json"
const JOURNAL_TMP := "journal.json.tmp"
const LOCK := "world.lock"
const LEGACY_BASE := "save"
const WORLD_BASE := "world"
const LOCK_STALE_SECONDS := 15
const LOCK_HEARTBEAT_SECONDS := 5.0

var dir_path: String
var player_id: String
var holder := ""            ## who holds the lock (set by acquire_lock)
## Test hook: stop after this commit step to simulate a crash:
## "journal" (after 1), "world" (after the world file), "player" (after all files, before 3).
var crash_after := ""


func _init(directory: String, p_player_id: String = "local") -> void:
	dir_path = directory
	player_id = p_player_id
	DirAccess.make_dir_recursive_absolute(dir_path)


func _p(name: String) -> String:
	return dir_path.path_join(name)


func _player_base() -> String:
	return "player_" + player_id


# ---------------------------------------------------------------- lock

## Returns {"ok", "reason"}. Refuses while another holder's heartbeat is fresh.
## A stale lock (no heartbeat for LOCK_STALE_SECONDS) is taken over, with a note.
func acquire_lock(p_holder: String, now: int) -> Dictionary:
	var existing := _read_lock()
	if not existing.is_empty() and existing.get("holder") != p_holder:
		var age := now - int(existing.get("heartbeat", 0))
		if age < LOCK_STALE_SECONDS:
			return {"ok": false, "reason": "LockedByOther", "holder": existing.get("holder"), "age": age}
	holder = p_holder
	var r := _write_lock(now)
	if not r:
		return {"ok": false, "reason": "LockWriteFailed"}
	return {"ok": true, "reason": "", "took_over": not existing.is_empty() and existing.get("holder") != p_holder}


func heartbeat(now: int) -> bool:
	var existing := _read_lock()
	if holder == "" or existing.get("holder") != holder:
		return false # lost the lock (someone took it over): stop writing
	return _write_lock(now)


func release_lock() -> void:
	if holder != "" and _read_lock().get("holder") == holder:
		DirAccess.remove_absolute(_p(LOCK))
	holder = ""


func holds_lock() -> bool:
	return holder != "" and _read_lock().get("holder") == holder


func _read_lock() -> Dictionary:
	if not FileAccess.file_exists(_p(LOCK)):
		return {}
	var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(_p(LOCK)))
	return j if typeof(j) == TYPE_DICTIONARY else {"holder": "?unreadable", "heartbeat": 0}


func _write_lock(now: int) -> bool:
	var f := FileAccess.open(_p(LOCK), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify({"holder": holder, "pid": OS.get_process_id(), "heartbeat": now}))
	f.close()
	return true


# ---------------------------------------------------------------- split / join

static func _is_inventory_field(entry: Variant) -> bool:
	return typeof(entry) == TYPE_DICTIONARY and str(entry.get("field", "")).begins_with("inventory")


## Combined -> {"world": doc, "player": doc}. Both are valid SaveSchema documents.
static func split(combined: Dictionary, p_player_id: String) -> Dictionary:
	var world: Dictionary = combined.duplicate(true)
	world["role"] = "world"
	world["inventory"] = []
	world["quarantine"] = []
	var player := SaveSchema.create_template()
	player["role"] = "player"
	player["player_id"] = p_player_id
	player["inventory"] = combined["inventory"].duplicate(true)
	player["created_at"] = combined.get("created_at", 0)
	player["updated_at"] = combined.get("updated_at", 0)
	for e in combined["quarantine"]:
		(player if _is_inventory_field(e) else world)["quarantine"].append(e)
	return {"world": world, "player": player}


## {"world", "player"} -> combined. Inverse of split for everything GameSession uses.
static func join(world: Dictionary, player: Dictionary) -> Dictionary:
	var combined: Dictionary = world.duplicate(true)
	combined.erase("role")
	combined["inventory"] = player["inventory"].duplicate(true)
	combined["quarantine"] = world["quarantine"].duplicate(true) + player["quarantine"].duplicate(true)
	combined["repair_log"] = (world["repair_log"] + player["repair_log"]).slice(-SaveSchema.MAX_REPAIR_LOG_ENTRIES)
	combined["updated_at"] = maxi(int(world.get("updated_at", 0)), int(player.get("updated_at", 0)))
	return combined


# ---------------------------------------------------------------- save

## Returns {"ok", "reason"}. Refuses without the lock or for invalid data.
func save(combined: Dictionary) -> Dictionary:
	if not holds_lock():
		return {"ok": false, "reason": "no lock: another process may own this world"}
	var problem := SaveSchema.check_invariants(combined)
	if problem != "":
		return {"ok": false, "reason": "refusing to write invalid save: " + problem}
	var parts := split(combined, player_id)
	var files := {WORLD_BASE: parts["world"], _player_base(): parts["player"]}
	for base in files:
		var p := SaveSchema.check_invariants(files[base])
		if p != "":
			return {"ok": false, "reason": "split %s invalid: %s" % [base, p]}
	# 1. commit point
	var text := JSON.stringify({"v": 1, "files": files})
	var f := FileAccess.open(_p(JOURNAL_TMP), FileAccess.WRITE)
	if f == null:
		return {"ok": false, "reason": "cannot open journal temp"}
	f.store_string(text)
	f.flush()
	f.close()
	if FileAccess.get_file_as_string(_p(JOURNAL_TMP)) != text:
		return {"ok": false, "reason": "journal read-back mismatch"}
	if FileAccess.file_exists(_p(JOURNAL)):
		DirAccess.remove_absolute(_p(JOURNAL)) # an older, already-applied-or-replayable journal
	if DirAccess.rename_absolute(_p(JOURNAL_TMP), _p(JOURNAL)) != OK:
		return {"ok": false, "reason": "cannot commit journal"}
	if crash_after == "journal":
		return {"ok": false, "reason": "simulated crash after journal"}
	# 2. apply
	var applied := _apply(files, true)
	if not applied["ok"]:
		return applied # journal stays: the next load replays it
	if crash_after == "player":
		return {"ok": false, "reason": "simulated crash before journal removal"}
	# 3. done
	DirAccess.remove_absolute(_p(JOURNAL))
	return {"ok": true, "reason": ""}


func _apply(files: Dictionary, allow_crash: bool) -> Dictionary:
	# world first, then players (fixed order so the crash hooks mean the same every time)
	var order: Array = [WORLD_BASE]
	for base in files:
		if base != WORLD_BASE:
			order.append(base)
	for base in order:
		var r := LocalSaveBackend.new(dir_path, base).save(files[base])
		if not r["ok"]:
			return {"ok": false, "reason": "%s: %s" % [base, r["reason"]]}
		if allow_crash and crash_after == "world" and base == WORLD_BASE:
			return {"ok": false, "reason": "simulated crash after world file"}
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------- load

## Returns {"ok", "data", "source", "notes", "reason"}. ok=false: do not start and do
## not write. source: "new", "files", "journal", "migrated".
func load_save(now: int) -> Dictionary:
	var notes: Array[String] = []
	var source := "files"
	var fail := func(reason: String) -> Dictionary:
		return {"ok": false, "data": null, "source": "", "notes": notes, "reason": reason}
	if not holds_lock():
		return fail.call("no lock: another process may own this world")

	# a committed journal wins: replay it
	if FileAccess.file_exists(_p(JOURNAL)):
		var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(_p(JOURNAL)))
		var valid: bool = typeof(j) == TYPE_DICTIONARY and j.get("v") == 1 and typeof(j.get("files")) == TYPE_DICTIONARY
		if valid:
			var files: Dictionary = j["files"]
			for base in files:
				if typeof(files[base]) != TYPE_DICTIONARY:
					valid = false
					break
				var doc: Dictionary = files[base]
				SaveSchema.migrate(doc)
				SaveSchema.normalize(doc, now)
				if SaveSchema.check_invariants(doc) != "":
					valid = false
					break
		if valid:
			var applied := _apply(j["files"], false)
			if not applied["ok"]:
				return fail.call("journal replay failed: " + applied["reason"])
			DirAccess.remove_absolute(_p(JOURNAL))
			notes.append("replayed journal from an interrupted save")
			source = "journal"
		else:
			# the journal is renamed into place only after a full read-back, so a broken one
			# means outside damage: keep it aside, never apply part of it
			var aside := "%s.corrupt-%d" % [JOURNAL, now]
			DirAccess.rename_absolute(_p(JOURNAL), _p(aside))
			notes.append("journal unreadable; moved to %s and ignored" % aside)
	if FileAccess.file_exists(_p(JOURNAL_TMP)):
		notes.append("ignored %s (never committed)" % JOURNAL_TMP)

	var wb := LocalSaveBackend.new(dir_path, WORLD_BASE)
	var pb := LocalSaveBackend.new(dir_path, _player_base())
	var w := wb.load_save(now)
	var pl := pb.load_save(now)
	for n in w["notes"] + pl["notes"]:
		notes.append(n)
	if not w["ok"]:
		return fail.call("world: " + w["reason"])
	if not pl["ok"]:
		return fail.call("player: " + pl["reason"])

	if w["source"] == "new":
		if pl["source"] != "new":
			return fail.call("player file without a world file: refusing to start a new world under it")
		var legacy := LocalSaveBackend.new(dir_path, LEGACY_BASE)
		var had_legacy := FileAccess.file_exists(_p("save.json")) or FileAccess.file_exists(_p("save.json.bak"))
		if had_legacy:
			var old := legacy.load_save(now)
			for n in old["notes"]:
				notes.append(n)
			if not old["ok"]:
				return fail.call("G2 save could not be loaded for migration: " + old["reason"])
			var s := save(old["data"])
			if not s["ok"]:
				return fail.call("migration write failed: " + s["reason"])
			notes.append("migrated G2 save.json to world.json + %s.json (save.json kept as a backup)" % _player_base())
			return {"ok": true, "data": old["data"], "source": "migrated", "notes": notes, "reason": ""}
		return {"ok": true, "data": w["data"], "source": "new", "notes": notes, "reason": ""}

	var combined := join(w["data"], pl["data"])
	var problem := SaveSchema.check_invariants(combined)
	if problem != "":
		return fail.call("joined save invalid: " + problem)
	return {"ok": true, "data": combined, "source": source, "notes": notes, "reason": ""}
