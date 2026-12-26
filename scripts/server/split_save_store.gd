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
##   world.lock/           directory: who may write this world (owner.json: token,
##                         generation, heartbeat); world.commit/ while a save is written
##   save.json             the G2 single-file save; read once for migration, then left as a backup
## Each data file is written by LocalSaveBackend (temp + read-back + .bak, tested matrix)
## and is a valid SaveSchema document by itself (with "role": "world" / "player").
##
## Commit protocol (save):
##   1. write journal.json.tmp, read it back, rename to journal.json  (the commit point)
##   2. write every file in the journal
##   3. remove journal.json
## Load: if journal.json exists and is intact (version, SHA-256 of its content, every
## document valid), write its files again (idempotent: same full content), then remove
## it. If it exists but is NOT intact, FAIL CLOSED: nothing is changed and the world
## does not open (the data files may be half old / half new; docs/SAVE_RECOVERY.md).
## So a process crash leaves either the old state (journal never committed) or the new
## state (journal replayed) - never world from one save and player from another.
## Scope: process crashes. Not proven: power loss (no fsync / directory sync).
##
## In memory GameSession keeps working on ONE combined SaveSchema dictionary
## (inventory + structures + resources); this store splits and joins it.

const JOURNAL := "journal.json"
const JOURNAL_VERSION := 2
const JOURNAL_TMP := "journal.json.tmp"
const LEGACY_BASE := "save"
const WORLD_BASE := "world"
const LOCK_HEARTBEAT_SECONDS := 5.0

## The old single-player pack (player_local.json) was handed to a keyed player: recorded in
## the world document and, because world.json.bak can be older, in a file of its own.
const LEGACY_FIELD := "local_profile_adopted_by"
const ADOPTED_FILE := "player_local.adopted"

var dir_path: String
var player_id: String
var holder := ""            ## display name of the lock holder (set by acquire_lock)
## Test hook: stop after this commit step to simulate a crash:
## "journal" (after 1), "world" (after the world file), "player" (after all files, before 3).
var crash_after := ""


## False when this process may not open world stores (a client): every call refuses
## and nothing on disk is created, read for writing or changed.
var allowed := false


func _init(directory: String, p_player_id: String = "local") -> void:
	dir_path = directory
	player_id = p_player_id
	allowed = StoreAuthority.may_open_store()
	if not allowed:
		push_error("SplitSaveStore: refused in process role '%s' (only the server opens worlds)" % StoreAuthority.role())
		return
	DirAccess.make_dir_recursive_absolute(dir_path)


func _p(name: String) -> String:
	return dir_path.path_join(name)


func _player_base() -> String:
	return "player_" + player_id


# ---------------------------------------------------------------- lock
# Single writer per world directory (review 2026-12-18: no takeover of an owner that
# may still be alive). Built from:
#   * acquire = make_dir("world.lock"): exactly one creator wins, even when several
#     processes try at the same instant (tests/lock_race.sh, real processes)
#   * owner.json inside it: random token, generation, host id, pid, heartbeat
#   * an existing lock is taken over ONLY when its owner process is PROVEN gone on this
#     same machine (a dead process cannot write), and only under a takeover mutex that
#     re-checks the owner, so a live lock that just replaced the dead one is never moved. Owner alive (even frozen), on another
#     machine, unreadable, or liveness unknown -> REFUSE; a person recovers by hand
#     (docs/SAVE_RECOVERY.md, force_unlock). Heartbeat times are shown, never decide.
#   * every save takes a commit mutex (make_dir "world.commit"), same rule: broken only
#     if its writer process is gone; ownership is re-checked inside it and before each file
# PID reuse can only make a dead owner look alive -> refusal (safe direction).

const LOCK_DIR := "world.lock"
const LOCK_OWNER := "owner.json"
const COMMIT_DIR := "world.commit"
## Held for the few milliseconds of a dead-owner takeover. A process that dies while
## holding it leaves it behind: then no automatic takeover happens (fail closed) until a
## person runs force_unlock.
const TAKEOVER_DIR := "world.lock.takeover"
const GENERATION_FILE := "lock.generation"
const FORCE_PHRASE := "I closed every game using this world"

var token := ""
var generation := 0
## Is a process on THIS machine still running? Injectable for unit tests (they run every
## "process" inside one real process); the default asks the OS. Unknown -> true.
var is_alive: Callable = SplitSaveStore.process_alive
## Test hook: called inside _apply right before the given file is written ("world" /
## "player_<id>") - lets a test freeze a writer in the middle of a save.
var before_file_write: Callable = Callable()
## Test hook: called after an unfinished save was completed, before its journal is replaced.
var before_journal_swap: Callable = Callable()


static func host_id() -> String:
	var id := OS.get_unique_id()
	if id == "":
		id = OS.get_environment("COMPUTERNAME") + OS.get_environment("HOSTNAME")
	return id if id != "" else "unknown-host"


## True if the process exists, or if that cannot be determined (fail closed). Every
## "dead" answer needs positive evidence of absence; errors, missing tools, hidden
## process tables or unparseable output all answer "alive" (the caller then refuses).
static func process_alive(pid: int) -> bool:
	if pid <= 0:
		return true
	if pid == OS.get_process_id():
		return true
	match OS.get_name():
		"Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD":
			if DirAccess.dir_exists_absolute("/proc/self"):
				return linux_proc_alive(pid, "/proc")
			return exit_code_alive(OS.execute("ps", ["-p", str(pid)]), 1)
		"macOS":
			return exit_code_alive(OS.execute("ps", ["-p", str(pid)]), 1)
		"Windows":
			# PowerShell exit codes do not depend on the system language (tasklist's text does).
			var script := "if (Get-Process -Id %d -ErrorAction SilentlyContinue) { exit 0 } else { exit 3 }" % pid
			return exit_code_alive(OS.execute("powershell", ["-NoProfile", "-NonInteractive", "-Command", script]), 3)
	return true


## /proc based check. A /proc mounted with hidepid hides other users' processes, which
## would make them look dead: PID 1 always exists, so if it is not visible the answer is
## unknown -> alive.
static func linux_proc_alive(pid: int, proc_root: String) -> bool:
	if not DirAccess.dir_exists_absolute(proc_root.path_join("1")):
		return true
	return DirAccess.dir_exists_absolute(proc_root.path_join(str(pid)))


## Only the one exit code that positively means "no such process" counts as dead.
## Anything else (found = 0, tool missing = -1, errors, other codes) counts as alive.
static func exit_code_alive(code: int, dead_code: int) -> bool:
	return code != dead_code


static func _random_hex(n: int) -> String:
	var b := PackedByteArray()
	for i in n:
		b.append(randi() % 256)
	return b.hex_encode()


func _owner_path() -> String:
	return _p(LOCK_DIR).path_join(LOCK_OWNER)


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var text := FileAccess.get_file_as_string(path)
	for i in 5:                   # empty: being written, or held by another program right now
		if text != "":
			break
		OS.delay_msec(20)
		text = FileAccess.get_file_as_string(path)
	var j: Variant = JSON.parse_string(text) if text != "" else null
	return j if typeof(j) == TYPE_DICTIONARY else {"unreadable": true}


## End of the temporary file _write_json writes first.
const RECORD_TMP := ".tmp"


## Replaces a lock record so that a whole one exists at every moment, wherever the process is
## killed: written beside it, read back, then renamed over it. If the old record is in use
## and cannot be replaced, it simply stays (false).
func _write_json(path: String, d: Dictionary) -> bool:
	var tmp := path + RECORD_TMP
	if not FileAccess.file_exists(path) and not _whole_record(tmp).is_empty():
		# an earlier replace stopped half way: the temp file is the only record, keep it safe
		if rename_op.call(tmp, path) != OK:
			return false
	var text := JSON.stringify(d)
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	if FileAccess.get_file_as_string(tmp) != text:
		DirAccess.remove_absolute(tmp)
		return false
	return rename_op.call(tmp, path) == OK


## A record written by _write_json. Where a rename cannot replace a file in one step (Windows),
## a kill in between leaves no main file but a finished temp file: then that is the record.
## A temp file beside a main file, or a half-written one, is never used.
func _read_record(path: String) -> Dictionary:
	for i in 3:
		if FileAccess.file_exists(path):
			return _read_json(path)
		var spare := _whole_record(path + RECORD_TMP)
		if not FileAccess.file_exists(path):
			return spare
	return {"unreadable": true}


## The record in `path`, {} if there is none or it is not whole, "unreadable" if it is in use.
func _whole_record(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"unreadable": true}
	var j := JSON.new()
	if j.parse(f.get_as_text()) != OK or typeof(j.data) != TYPE_DICTIONARY:
		return {}
	return j.data


## Test hook: lets a test make the rename of a lock record fail like a busy file on Windows.
var rename_op: Callable = DirAccess.rename_absolute


## Can the writer recorded in `info` still write? "" = it is proven gone, else why not.
func _still_a_writer(info: Dictionary) -> String:
	if info.is_empty() or info.has("unreadable"):
		return "OwnerUnknown"   # mid-creation or damaged: never guess
	# a record that is not exactly what _write_owner writes is never judged
	var pid: Variant = info.get("pid")
	var pid_ok: bool = (typeof(pid) == TYPE_INT or (typeof(pid) == TYPE_FLOAT and is_finite(pid) and pid == floorf(pid))) and pid > 0
	if not pid_ok or typeof(info.get("host")) != TYPE_STRING or typeof(info.get("token")) != TYPE_STRING:
		return "OwnerUnknown"
	if str(info.get("host", "")) != host_id():
		return "OtherMachine"
	if is_alive.call(int(info.get("pid", 0))):
		return "Alive"
	return ""


## Returns {"ok", "reason", "took_over"}.
func acquire_lock(p_holder: String, now: int) -> Dictionary:
	if not allowed:
		return {"ok": false, "reason": "NotServer", "why": "NotServer"}
	if holds_lock():
		return {"ok": true, "reason": "", "took_over": false}
	var took_over := false
	if DirAccess.make_dir_absolute(_p(LOCK_DIR)) != OK:
		var owner := _read_record(_owner_path())
		var why := _still_a_writer(owner)
		if why != "":
			return {"ok": false, "reason": "LockedByOther", "why": why, "holder": owner.get("name", "?"),
				"heartbeat_age": now - int(owner.get("heartbeat", now))}
		# Taking over a dead owner's lock. Only one process may do this at a time
		# (make_dir again), and the owner is judged AGAIN under that mutex: between the
		# first look and now another process may already have replaced the dead lock
		# with its own live one (found by tests/lock_race.sh: two winners without this).
		if DirAccess.make_dir_absolute(_p(TAKEOVER_DIR)) != OK:
			return {"ok": false, "reason": "LockRace", "why": "TakeoverInProgress"}
		var again := _read_record(_owner_path())
		var why2 := _still_a_writer(again) if DirAccess.dir_exists_absolute(_p(LOCK_DIR)) else "Gone"
		if why2 != "" or again.get("token") != owner.get("token"):
			DirAccess.remove_absolute(_p(TAKEOVER_DIR))
			return {"ok": false, "reason": "LockRace", "why": "OwnerChanged"}
		var aside := "%s.dead-%d-%s" % [LOCK_DIR, now, _random_hex(4)]
		var moved := DirAccess.rename_absolute(_p(LOCK_DIR), _p(aside)) == OK
		var made := moved and DirAccess.make_dir_absolute(_p(LOCK_DIR)) == OK
		DirAccess.remove_absolute(_p(TAKEOVER_DIR))
		if not made:
			return {"ok": false, "reason": "LockRace"}
		took_over = true
	token = _random_hex(16)
	holder = p_holder
	generation = int(FileAccess.get_file_as_string(_p(GENERATION_FILE)).to_int()) + 1
	var gf := FileAccess.open(_p(GENERATION_FILE), FileAccess.WRITE)
	if gf != null:
		gf.store_string(str(generation))
		gf.close()
	if LocalSaveBackend.retry_io(func() -> Error: return OK if _write_owner(now) else FAILED) != OK:
		if _read_record(_owner_path()).is_empty():
			DirAccess.remove_absolute(_p(LOCK_DIR))   # never leave an empty lock behind
		return {"ok": false, "reason": "LockWriteFailed"}
	_journal_applied = false
	return {"ok": true, "reason": "", "took_over": took_over, "generation": generation}


func _write_owner(now: int) -> bool:
	return _write_json(_owner_path(), {"name": holder, "token": token, "generation": generation,
		"host": host_id(), "pid": OS.get_process_id(), "heartbeat": now})


func holds_lock() -> bool:
	if token == "":
		return false
	var owner := _read_record(_owner_path())
	return owner.get("token") == token and int(owner.get("generation", -1)) == generation


func heartbeat(now: int) -> bool:
	return heartbeat_state(now) == "ok"


## "ok", "lost" (the record is gone or names someone else: stop now) or "retry" (our record
## could not be read this time; nobody can take over while this process lives, and every
## save checks the lock again by itself). A record that is ours but could not be refreshed
## (in use by another program) is "ok": its time is only shown, never judged.
func heartbeat_state(now: int) -> String:
	if token == "":
		return "lost"
	var owner := _read_record(_owner_path())
	if owner.has("unreadable"):
		return "retry"
	if owner.get("token") != token or int(owner.get("generation", -1)) != generation:
		return "lost"
	_write_owner(now)
	return "ok"


func release_lock() -> void:
	if holds_lock():
		var record := _read_record(_owner_path())
		DirAccess.remove_absolute(_owner_path() + RECORD_TMP)
		DirAccess.remove_absolute(_owner_path())
		if DirAccess.remove_absolute(_p(LOCK_DIR)) != OK:
			# The folder could not be removed (e.g. the world folder became read-only).
			# Put the owner record back: an EMPTY lock folder would be "OwnerUnknown"
			# forever, while this record lets the next server prove this process gone.
			_write_json(_owner_path(), record)
	token = ""
	holder = ""


## Manual recovery only (never called by the game). Moves lock directories aside (kept)
## after preserving a copy of the world folder's files. It REFUSES, whatever phrase is
## given, unless every recorded writer (world.lock/owner.json and world.commit/by.json)
## is PROVEN gone on this same machine:
##   owner alive (even frozen)            -> "OwnerAlive"
##   owner on another machine             -> "OtherMachine"
##   no/unreadable/odd owner record       -> "OwnerUnknown"
## Those cases need a person to check and move the folders by hand (docs/SAVE_RECOVERY.md).
## `alive` is injectable for tests; the default asks the OS (unknown -> alive).
static func force_unlock(dir: String, confirm: String, alive: Callable = Callable()) -> Dictionary:
	if not StoreAuthority.may_open_store():
		return {"ok": false, "reason": "NotServer"}
	if confirm != FORCE_PHRASE:
		return {"ok": false, "reason": "confirmation phrase required: \"%s\"" % FORCE_PHRASE}
	var probe := SplitSaveStore.new(dir)
	if alive.is_valid():
		probe.is_alive = alive
	for rec in [[LOCK_DIR, LOCK_OWNER], [COMMIT_DIR, "by.json"]]:
		var d: String = dir.path_join(rec[0])
		if not DirAccess.dir_exists_absolute(d):
			continue
		var why := probe._still_a_writer(probe._read_record(d.path_join(rec[1])))
		if why == "Alive":
			return {"ok": false, "reason": "OwnerAlive", "where": rec[0]}
		if why != "":
			return {"ok": false, "reason": why, "where": rec[0]}
	var now := int(Time.get_unix_time_from_system())
	# preserved copy of every file of the world folder and of the lock records, first
	var copy_dir := dir.path_join("recovery-%d-%s" % [now, _random_hex(3)])
	if DirAccess.make_dir_absolute(copy_dir) != OK:
		return {"ok": false, "reason": "could not create the recovery copy folder"}
	var sources := []
	for f in DirAccess.get_files_at(dir):
		sources.append([dir.path_join(f), copy_dir.path_join(f)])
	for d in [LOCK_DIR, COMMIT_DIR, TAKEOVER_DIR]:
		if DirAccess.dir_exists_absolute(dir.path_join(d)):
			for f in DirAccess.get_files_at(dir.path_join(d)):
				sources.append([dir.path_join(d).path_join(f), copy_dir.path_join(d + "." + f)])
	for pair in sources:
		if DirAccess.copy_absolute(pair[0], pair[1]) != OK:
			return {"ok": false, "reason": "could not copy %s; nothing was moved" % pair[0].get_file()}
	var moved := []
	for d in [LOCK_DIR, COMMIT_DIR, TAKEOVER_DIR]:
		var path := dir.path_join(d)
		if DirAccess.dir_exists_absolute(path):
			var aside := "%s.forced-%d" % [d, now]
			if DirAccess.rename_absolute(path, dir.path_join(aside)) != OK:
				return {"ok": false, "reason": "could not move %s" % d, "copy": copy_dir}
			moved.append(aside)
	return {"ok": true, "reason": "", "moved": moved, "copy": copy_dir}


## Short mutex around one commit. Returns "" or a refusal reason.
func _enter_commit(now: int) -> String:
	if DirAccess.make_dir_absolute(_p(COMMIT_DIR)) != OK:
		var info := _read_record(_p(COMMIT_DIR).path_join("by.json"))
		# No record at all, while we hold the world lock: its writer died between creating
		# the folder and signing it. Only a lock holder saves, and the lock is taken over
		# only from a process proven gone, so nobody else can be in there. (A damaged,
		# non-empty record is still refused: that is for a person to judge.)
		# Our own token: an earlier save of THIS process could not remove its mutex.
		var ours: bool = token != "" and info.get("token") == token
		var unsigned := _record_is_empty() and holds_lock()
		var why := "" if ours or unsigned else _still_a_writer(info)
		if why != "":
			return "Busy: a save from %s is still being written (%s)" % [str(info.get("name", "another game")), why]
		var aside := "%s.dead-%d-%s" % [COMMIT_DIR, now, _random_hex(4)]
		if DirAccess.rename_absolute(_p(COMMIT_DIR), _p(aside)) != OK or DirAccess.make_dir_absolute(_p(COMMIT_DIR)) != OK:
			return "CommitRace"
	var record := {"name": holder, "token": token, "host": host_id(), "pid": OS.get_process_id(), "started": now}
	if LocalSaveBackend.retry_io(func() -> Error: return OK if _write_json(_p(COMMIT_DIR).path_join("by.json"), record) else FAILED) != OK:
		for n in ["by.json" + RECORD_TMP, "by.json"]:
			DirAccess.remove_absolute(_p(COMMIT_DIR).path_join(n))
		DirAccess.remove_absolute(_p(COMMIT_DIR))
		return "cannot write the save mutex"
	if not holds_lock():
		_leave_commit()
		return "no lock: another process took over this world"
	return ""


## True only if the mutex record is absent (at most a half-written temp file is there) or
## really 0 bytes long (not merely unreadable).
func _record_is_empty() -> bool:
	var path := _p(COMMIT_DIR).path_join("by.json")
	if not FileAccess.file_exists(path):
		for n in DirAccess.get_files_at(_p(COMMIT_DIR)):
			if n != "by.json" + RECORD_TMP:
				return false
		return _whole_record(path + RECORD_TMP).is_empty()
	var f := FileAccess.open(path, FileAccess.READ)
	return f != null and f.get_length() == 0


func _leave_commit() -> void:
	var info := _read_record(_p(COMMIT_DIR).path_join("by.json"))
	if info.get("token") == token:
		for n in ["by.json" + RECORD_TMP, "by.json"]:
			if FileAccess.file_exists(_p(COMMIT_DIR).path_join(n)):
				_remove(_p(COMMIT_DIR).path_join(n))
		if _remove(_p(COMMIT_DIR)) != OK:
			# never leave an empty mutex: it would be "OwnerUnknown" for every later start
			_write_json(_p(COMMIT_DIR).path_join("by.json"), info)


func _remove(path: String) -> Error:
	return LocalSaveBackend.retry_io(func() -> Error: return remove_op.call(path))


## Test hook: lets a test make deletes fail the way a busy file does on Windows.
var remove_op: Callable = DirAccess.remove_absolute


# ---------------------------------------------------------------- split / join

static func _is_inventory_field(entry: Variant) -> bool:
	return typeof(entry) == TYPE_DICTIONARY and str(entry.get("field", "")).begins_with("inventory")


## Combined -> {"world": doc, "player": doc}. Both are valid SaveSchema documents.
static func split(combined: Dictionary, p_player_id: String) -> Dictionary:
	var world: Dictionary = combined.duplicate(true)
	world["role"] = "world"
	world["inventory"] = []
	world["quarantine"] = []
	world.erase(RequestLedger.FIELD)         # the request ledger belongs to the player
	world.erase(GameSession.CLAIMS)          # so do one-time claims
	var player := SaveSchema.create_template()
	player["role"] = "player"
	player["player_id"] = p_player_id
	player["inventory"] = combined["inventory"].duplicate(true)
	if combined.has(RequestLedger.FIELD):
		player[RequestLedger.FIELD] = combined[RequestLedger.FIELD].duplicate(true)
	if combined.has(GameSession.CLAIMS):
		player[GameSession.CLAIMS] = combined[GameSession.CLAIMS].duplicate(true)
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
	if player.has(RequestLedger.FIELD):
		combined[RequestLedger.FIELD] = player[RequestLedger.FIELD].duplicate(true)
	if player.has(GameSession.CLAIMS):
		combined[GameSession.CLAIMS] = player[GameSession.CLAIMS].duplicate(true)
	combined["quarantine"] = world["quarantine"].duplicate(true) + player["quarantine"].duplicate(true)
	combined["repair_log"] = (world["repair_log"] + player["repair_log"]).slice(-SaveSchema.MAX_REPAIR_LOG_ENTRIES)
	combined["updated_at"] = maxi(int(world.get("updated_at", 0)), int(player.get("updated_at", 0)))
	return combined


# ---------------------------------------------------------------- save

## Returns {"ok", "reason"}. Refuses without the lock or for invalid data.
func save(combined: Dictionary, now: int = -1) -> Dictionary:
	if not allowed:
		return {"ok": false, "reason": "NotServer"}
	if now < 0:
		now = int(Time.get_unix_time_from_system())
	if not holds_lock():
		return {"ok": false, "reason": "no lock: another process may own this world"}
	var problem := SaveSchema.check_invariants(combined)
	if problem != "":
		return {"ok": false, "reason": "refusing to write invalid save: " + problem}
	var parts := split(combined, player_id)
	return _save_files({WORLD_BASE: parts["world"], _player_base(): parts["player"]}, now)


## Several players (G3.1, owner approval 2026-12-23): the shared world document plus every
## given player document, in ONE journal commit. A crash leaves all of them old or all new,
## so a tree unit can never be gone without its wood, or the other way round.
## `players`: {player_id: player document}. Files of other players are not touched.
func save_docs(world: Dictionary, players: Dictionary, now: int = -1) -> Dictionary:
	if not allowed:
		return {"ok": false, "reason": "NotServer"}
	if not holds_lock():
		return {"ok": false, "reason": "no lock: another process may own this world"}
	var files := {WORLD_BASE: world}
	for id in players:
		if not valid_player_id(id) or players[id].get("player_id") != id:
			return {"ok": false, "reason": "bad player id"}
		files["player_" + id] = players[id]
	return _save_files(files, now if now >= 0 else int(Time.get_unix_time_from_system()))


## "local" (the single-player profile) or "k" + 32 hex digits (id_from_key).
static func valid_player_id(id: Variant) -> bool:
	if typeof(id) != TYPE_STRING:
		return false
	return id == "local" or (id.length() == 33 and id[0] == "k" and id.substr(1).is_valid_hex_number() and id == id.to_lower())


## The player file is named after a hash, so the key itself is never stored or logged.
static func id_from_key(key: String) -> String:
	return "k" + ("aftermath-player:" + key).sha256_text().left(32)


## Ids of every keyed player profile in this world (not "local").
func player_ids() -> Array:
	var out := {}
	for f in DirAccess.get_files_at(dir_path):
		var base := f.trim_suffix(".bak").trim_suffix(".json")
		if base != f and base.begins_with("player_") and base != "player_local" and valid_player_id(base.trim_prefix("player_")):
			out[base.trim_prefix("player_")] = true
	return out.keys()


## load_player's reason when owner.json could not be read, or no longer names this server.
const LOCK_UNCHECKED := "the world lock cannot be checked right now"


## One player's document. {"ok", "doc", "source": "new"|..., "notes", "reason", "later"}. An
## unreadable profile is refused, never replaced by an empty one. later=true: nothing is wrong
## with the profile itself, the same call may work in a moment.
func load_player(id: String, now: int) -> Dictionary:
	var refuse := func(reason: String, notes: Array = [], later: bool = false) -> Dictionary:
		return {"ok": false, "doc": {}, "source": "", "notes": notes, "reason": reason, "later": later}
	if not allowed or not valid_player_id(id):
		return refuse.call("not available")
	if not holds_lock():
		# owner.json may only be in use for a moment. Nothing is known about the profile, so it
		# must not count as damaged; a lock that is really lost ends the server by its heartbeat.
		return refuse.call(LOCK_UNCHECKED, [], true)
	# a journal left behind: this player's file may be the old half of that save
	var unfinished := finish_journal(now)
	if unfinished != "":
		return refuse.call("an unfinished save must be completed first: " + unfinished, [], true)
	for end in [".json", ".json.bak", ".json.tmp"]:
		if DirAccess.dir_exists_absolute(_p("player_" + id + end)):
			# this player could never be saved, and would stop everyone else's saves too
			return refuse.call("a folder is in the way: player_%s%s" % [id, end])
	var r := LocalSaveBackend.new(dir_path, "player_" + id).load_save(now)
	if not r["ok"]:
		return refuse.call(r["reason"], r["notes"], r["busy"])
	var doc: Dictionary = r["data"]
	if r["source"] == "new":
		doc["role"] = "player"
		doc["player_id"] = id
	elif doc.get("player_id") != id:
		return refuse.call("the file belongs to another player", r["notes"])
	return {"ok": true, "doc": doc, "source": r["source"], "notes": r["notes"], "reason": "", "later": false}


func _save_files(files: Dictionary, now: int) -> Dictionary:
	for base in files:
		var p := SaveSchema.check_invariants(files[base])
		if p != "":
			return {"ok": false, "reason": "split %s invalid: %s" % [base, p]}
	var entered := _enter_commit(now)
	if entered != "":
		return {"ok": false, "reason": entered}
	var r := _commit(files)
	if crash_after == "":
		_leave_commit() # a simulated crash leaves the mutex behind, like a real one
	return r


func _commit(files: Dictionary) -> Dictionary:
	# 0. an earlier save stopped half way: finish it first. Its journal is the only record
	# that can make those files whole, so it is never dropped before they are. (A damaged
	# one can repair nothing; the new journal replaces it.)
	if FileAccess.file_exists(_p(JOURNAL)) and not _journal_applied:
		var old := read_journal()
		if old["busy"]:
			return {"ok": false, "reason": "an earlier save is still unfinished: " + old["reason"]}
		if old["ok"]:
			var redo := _apply(old["files"], false)
			if not redo["ok"]:
				return {"ok": false, "reason": "an earlier save is still unfinished: " + redo["reason"]}
			_journal_applied = true
			if before_journal_swap.is_valid():
				before_journal_swap.call()
	# 1. commit point. The file contents travel as one JSON string with its SHA-256, so
	# load can tell an intact journal from a damaged one before using any of it.
	var files_json := JSON.stringify(files)
	var text := JSON.stringify({"v": JOURNAL_VERSION, "files_json": files_json, "sha256": files_json.sha256_text()})
	var f := FileAccess.open(_p(JOURNAL_TMP), FileAccess.WRITE)
	if f == null:
		return {"ok": false, "reason": "cannot open journal temp"}
	f.store_string(text)
	f.flush()
	f.close()
	if FileAccess.get_file_as_string(_p(JOURNAL_TMP)) != text:
		return {"ok": false, "reason": "journal read-back mismatch"}
	if FileAccess.file_exists(_p(JOURNAL)) and _remove(_p(JOURNAL)) != OK:   # fully applied in step 0 (or damaged)
		return {"ok": false, "reason": "the journal of the last save is in use by another program"}
	if LocalSaveBackend.retry_io(func() -> Error: return DirAccess.rename_absolute(_p(JOURNAL_TMP), _p(JOURNAL))) != OK:
		return {"ok": false, "reason": "cannot commit journal"}
	_journal_applied = false
	if crash_after == "journal":
		return {"ok": false, "reason": "simulated crash after journal"}
	# 2. apply
	var applied := _apply(files, true)
	if not applied["ok"]:
		return applied # journal stays: the next load replays it
	_journal_applied = true
	if crash_after == "player":
		return {"ok": false, "reason": "simulated crash before journal removal"}
	# 3. done. If the journal cannot be deleted now, finish_journal does it later.
	_remove(_p(JOURNAL))
	return {"ok": true, "reason": ""}


## True while the journal on disk is one this store has written completely into the files:
## then it only has to be deleted.
var _journal_applied := false


## Finishes what a journal left behind still needs: its files are written (unless this store
## already did), only then is it deleted. "" = no journal is left, else why it is still there.
## Called before a player is loaded and with every heartbeat of the server.
func finish_journal(now: int) -> String:
	if not FileAccess.file_exists(_p(JOURNAL)):
		return ""
	if not allowed or not holds_lock():
		return "no lock: another process may own this world"
	if not _journal_applied:
		var entered := _enter_commit(now)
		if entered != "":
			return entered
		var j := read_journal()
		var applied: Dictionary = _apply(j["files"], false) if j["ok"] else j
		_leave_commit()
		if not applied["ok"]:
			return applied["reason"]
		_journal_applied = true
	return "" if _remove(_p(JOURNAL)) == OK else "the finished journal is in use by another program"


func _apply(files: Dictionary, allow_crash: bool) -> Dictionary:
	# world first, then players (fixed order so the crash hooks mean the same every time)
	var order: Array = [WORLD_BASE] if files.has(WORLD_BASE) else []
	for base in files:
		if base != WORLD_BASE:
			order.append(base)
	for base in order:
		if not holds_lock():
			return {"ok": false, "reason": "lost the lock during the save; stopped before %s" % base}
		if before_file_write.is_valid():
			before_file_write.call(base)
		var r := LocalSaveBackend.new(dir_path, base).save(files[base])
		if not r["ok"]:
			return {"ok": false, "reason": "%s: %s" % [base, r["reason"]]}
		if allow_crash and crash_after == "world" and base == WORLD_BASE:
			return {"ok": false, "reason": "simulated crash after world file"}
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------- journal check / diagnosis

## Read-only. {"ok", "reason", "files"}: ok only if the journal is the current version,
## its hash matches, and every document in it is a valid save for a known file. "busy": it
## could not be opened, so nothing is known about it (never treat that as damaged).
func read_journal() -> Dictionary:
	var bad := func(reason: String) -> Dictionary:
		return {"ok": false, "reason": reason, "files": {}, "busy": false}
	var got := LocalSaveBackend.read_file(_p(JOURNAL))
	if got["state"] == "busy":
		return {"ok": false, "reason": "journal.json is in use by another program", "files": {}, "busy": true}
	var text: String = got["text"]
	if text.is_empty():
		return bad.call("empty")
	var j: Variant = JSON.parse_string(text)
	if typeof(j) != TYPE_DICTIONARY:
		return bad.call("not a JSON object (truncated or corrupt)")
	if j.get("v") != JOURNAL_VERSION and not (typeof(j.get("v")) == TYPE_FLOAT and int(j["v"]) == JOURNAL_VERSION):
		return bad.call("unknown journal version %s" % str(j.get("v")))
	if typeof(j.get("files_json")) != TYPE_STRING or typeof(j.get("sha256")) != TYPE_STRING:
		return bad.call("missing fields")
	if j["files_json"].sha256_text() != j["sha256"]:
		return bad.call("checksum mismatch")
	var files: Variant = JSON.parse_string(j["files_json"])
	if typeof(files) != TYPE_DICTIONARY or files.is_empty():
		return bad.call("no files")
	for base in files:
		if not (base == WORLD_BASE or str(base).begins_with("player_")):
			return bad.call("unknown file %s" % str(base))
		var doc: Variant = files[base]
		if typeof(doc) != TYPE_DICTIONARY:
			return bad.call("%s is not a document" % base)
		# save() only journals documents that already pass the invariants, so one that
		# needs migration or repair was not written by save(): damage, not data.
		var problem := SaveSchema.check_invariants(doc)
		if problem != "":
			return bad.call("%s fails the save schema (%s)" % [base, problem])
		var q_before: int = doc["quarantine"].size()
		var n := SaveSchema.normalize(doc, 0) # here it only converts JSON floats back to ints
		if not n["ok"] or doc["quarantine"].size() != q_before:
			return bad.call("%s needed repair" % base)
	return {"ok": true, "reason": "", "files": files, "busy": false}


## Read-only report of every file in the world directory, for a person deciding how to
## recover (docs/SAVE_RECOVERY.md). Changes nothing.
func diagnose() -> Dictionary:
	if not allowed:
		return {"dir": dir_path, "files": {}, "journal": "not available: NotServer"}
	var report := {"dir": dir_path, "files": {}, "journal": "none"}
	for f in DirAccess.get_files_at(dir_path):
		var text := FileAccess.get_file_as_string(_p(f))
		report["files"][f] = {"bytes": text.length(), "sha256": text.sha256_text()}
	if FileAccess.file_exists(_p(JOURNAL)):
		var r := read_journal()
		report["journal"] = "intact" if r["ok"] else "damaged: " + r["reason"]
	return report


# ---------------------------------------------------------------- load

## Returns {"ok", "data", "source", "notes", "reason"}. ok=false: do not start and do
## not write. source: "new", "files", "journal", "migrated".
func load_save(now: int) -> Dictionary:
	var notes: Array[String] = []
	var source := "files"
	var fail := func(reason: String) -> Dictionary:
		return {"ok": false, "data": null, "source": "", "notes": notes, "reason": reason}
	if not allowed:
		return fail.call("NotServer")
	if not holds_lock():
		return fail.call("no lock: another process may own this world")

	# a committed journal wins: replay it. A journal that exists but cannot be proven
	# intact FAILS CLOSED: nothing is moved, replayed or written, the world does not open.
	# (The data files may be half old / half new; only the journal knows which.)
	if FileAccess.file_exists(_p(JOURNAL)):
		var check := read_journal()
		if check["busy"]:
			return fail.call("%s. Nothing was changed." % check["reason"])
		if not check["ok"]:
			return fail.call("JournalDamaged: %s. Nothing was changed. See docs/SAVE_RECOVERY.md." % check["reason"])
		var entered := _enter_commit(now)
		if entered != "":
			return fail.call(entered)
		var applied := _apply(check["files"], false)
		if not applied["ok"]:
			_leave_commit()
			return fail.call("journal replay failed: " + applied["reason"])
		_journal_applied = true
		if _remove(_p(JOURNAL)) != OK:
			notes.append("the finished journal is in use by another program; deleted later")
		_leave_commit()
		notes.append("replayed journal from an interrupted save")
		source = "journal"
	if FileAccess.file_exists(_p(JOURNAL_TMP)):
		notes.append("ignored %s (never committed)" % JOURNAL_TMP)

	var wb := LocalSaveBackend.new(dir_path, WORLD_BASE)
	var pb := LocalSaveBackend.new(dir_path, _player_base())
	var w := wb.load_save(now)
	# Once a player has taken over the old single-player pack, player_local.json is only a
	# keepsake: whatever happened to it, it must not keep the world closed. (Server only: the
	# standalone game would play on, and save over, that file.)
	var adopted: bool = player_id == "local" and StoreAuthority.role() == "server" \
		and (FileAccess.file_exists(_p(ADOPTED_FILE)) or (w["ok"] and w["data"].has(LEGACY_FIELD)))
	var pl := pb.load_save(now, not adopted)
	for n in w["notes"] + pl["notes"]:
		notes.append(n)
	if not w["ok"]:
		return fail.call("world: " + w["reason"])
	if adopted and (not pl["ok"] or SaveSchema.check_invariants(join(w["data"], pl["data"])) != ""):
		notes.append("%s.json is not usable; ignored, its pack already belongs to a player" % _player_base())
		pl = {"ok": true, "data": SaveSchema.create_template(), "source": "adopted", "reason": ""}
	if not pl["ok"]:
		return fail.call("player: " + pl["reason"])

	if w["source"] == "new":
		if pl["source"] != "new" or not player_ids().is_empty():
			return fail.call("player file without a world file: refusing to start a new world under it")
		var legacy := LocalSaveBackend.new(dir_path, LEGACY_BASE)
		var had_legacy := FileAccess.file_exists(_p("save.json")) or FileAccess.file_exists(_p("save.json.bak"))
		if had_legacy:
			var old := legacy.load_save(now)
			for n in old["notes"]:
				notes.append(n)
			if not old["ok"]:
				return fail.call("G2 save could not be loaded for migration: " + old["reason"])
			var s := save(old["data"], now)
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
