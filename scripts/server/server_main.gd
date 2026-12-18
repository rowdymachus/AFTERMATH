class_name ServerMain
extends Node
## Authoritative server process (G3.0). Started with
##   godot --headless --path <project> -- --server --world <absolute dir> [--run-seconds N]
##        [--stop-file <path>] [--seed-planks N] [--test-add-planks N]
## Graceful stop (the supported trigger): create the stop file, by default
## "<world dir>.stop" next to the world folder. The server then refuses new work, saves
## if anything changed, releases its lock and exits 0. Works the same on every OS.
## OS signals are NOT a graceful stop: SIGTERM/SIGKILL end the process without a save
## (tested in tests/server_boundary.sh as the crash path: the next server takes over the
## dead owner's lock and loads the last saved state).
## It is the ONLY role that opens a world store, and it keeps the store (and its lock)
## for its whole lifetime: load once at start, save on orderly shutdown, heartbeat while
## running. Exit codes: 0 orderly stop, 2 world locked by another live process,
## 3 world could not be loaded (nothing written), 4 bad arguments / role refused.
## No network yet: the protocol (hello/welcome) is the next G3.0 step.

var world_dir := ""
var store: SplitSaveStore
var session: GameSession
var _deadline := -1.0
var _stop_file := ""
var _heartbeat_left := SplitSaveStore.LOCK_HEARTBEAT_SECONDS
var _stopping := false


static func parse_args(args: PackedStringArray) -> Dictionary:
	var out := {"world": "", "run_seconds": -1.0, "stop_file": "", "seed_planks": 0, "test_add_planks": 0}
	var i := 0
	while i < args.size():
		var a := args[i]
		var v := args[i + 1] if i + 1 < args.size() else ""
		match a:
			"--world": out["world"] = v; i += 1
			"--run-seconds": out["run_seconds"] = v.to_float(); i += 1
			"--stop-file": out["stop_file"] = v; i += 1
			"--seed-planks": out["seed_planks"] = v.to_int(); i += 1
			"--test-add-planks": out["test_add_planks"] = v.to_int(); i += 1
		i += 1
	return out


func _ready() -> void:
	var a := parse_args(OS.get_cmdline_user_args())
	world_dir = a["world"]
	if world_dir == "" or not world_dir.is_absolute_path():
		_exit(4, "--world <absolute dir> is required")
		return
	if not StoreAuthority.claim("server"):
		_exit(4, "process role already '%s'" % StoreAuthority.role())
		return
	var now := int(Time.get_unix_time_from_system())
	store = SplitSaveStore.new(world_dir)
	var lock := store.acquire_lock("server_%d" % OS.get_process_id(), now)
	if not lock["ok"]:
		_exit(2, "world is owned by another process (%s/%s)" % [lock.get("reason"), lock.get("why")])
		return
	var loaded := store.load_save(now)
	for n in loaded["notes"]:
		print("[server] ", n)
	if not loaded["ok"]:
		store.release_lock()
		_exit(3, "world could not be loaded: %s (nothing written)" % loaded["reason"])
		return
	session = GameSession.new(loaded["data"])
	if loaded["source"] == "new":
		if a["seed_planks"] > 0: # test/dev seeding of a NEW world only
			InventoryRules.add(session.save["inventory"], "plank", a["seed_planks"])
		var first := store.save(session.save, now)
		if not first["ok"]:
			store.release_lock()
			_exit(3, "first save failed: %s" % first["reason"])
			return
	if a["test_add_planks"] > 0: # test-only: a change that only the final save can persist
		InventoryRules.add(session.save["inventory"], "plank", a["test_add_planks"])
		session.dirty = true
	_stop_file = a["stop_file"] if a["stop_file"] != "" else world_dir.trim_suffix("/") + ".stop"
	if FileAccess.file_exists(_stop_file):
		DirAccess.remove_absolute(_stop_file) # a leftover request from an earlier run, not for us
	if a["run_seconds"] > 0.0:
		_deadline = Time.get_ticks_msec() / 1000.0 + a["run_seconds"]
	print("[server] ready world=%s source=%s generation=%d planks=%d walls=%d" % [world_dir, loaded["source"],
		store.generation, InventoryRules.count(session.save["inventory"], "plank"), session.save["structures"].size()])


func _process(delta: float) -> void:
	if store == null or _stopping:
		return
	_heartbeat_left -= delta
	if _heartbeat_left <= 0.0:
		_heartbeat_left = SplitSaveStore.LOCK_HEARTBEAT_SECONDS
		if not store.heartbeat(int(Time.get_unix_time_from_system())):
			_exit(5, "lost the world lock; stopping without writing")
			return
	var stop_now := _deadline > 0.0 and Time.get_ticks_msec() / 1000.0 >= _deadline
	if FileAccess.file_exists(_stop_file):
		stop_now = true
	if stop_now:
		shutdown()


## The server's door for client requests (the network adapter will call this).
## Refused once shutdown has begun, so nothing lands after the final save.
func request(intent: Variant) -> Dictionary:
	if _stopping or session == null:
		return {"ok": false, "reason": "ShuttingDown"}
	return session.handle_intent(intent)


## Orderly stop: refuse new work, save if anything changed, release the lock, exit 0.
func shutdown() -> void:
	if _stopping:
		return
	_stopping = true
	if session != null and session.dirty:
		var r := store.save(session.save)
		print("[server] final save ok=%s %s" % [r["ok"], r.get("reason", "")])
	store.release_lock()
	if FileAccess.file_exists(_stop_file):
		DirAccess.remove_absolute(_stop_file)
	print("[server] stopped, lock released")
	get_tree().quit(0)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and store != null:
		shutdown()


func _exit(code: int, why: String) -> void:
	print("[server] exit %d: %s" % [code, why])
	_stopping = true
	get_tree().quit(code)
