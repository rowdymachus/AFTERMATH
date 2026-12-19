class_name ServerMain
extends Node
## Authoritative server process (G3.0). Started with
##   godot --headless --path <project> -- --server --world <absolute dir> [--port N]
##        [--run-seconds N] [--stop-file <path>] [--seed-planks N] [--test-add-planks N]
## With --port the server listens on 127.0.0.1:N (ServerNet, hello/welcome only).
## Graceful stop (the supported trigger): create the stop file, by default
## "<world dir>.stop" next to the world folder. The server then refuses new work, saves
## if anything changed, releases its lock and exits 0. (Same code on every OS; tested on
## Linux only.)
## Stop-file rules (tests/server_boundary.sh, B04-B05):
##  - The stop path must be absolute, already normalized (no "..", "." or "//"), and sit
##    directly beside the world folder (same parent). Anything else: exit 6, world untouched.
##  - A stop request already present at start is NEVER deleted: the server refuses to
##    start (exit 6) and leaves it for the operator to remove. So a request cannot be
##    silently consumed by startup; one created at any moment after that check is honoured.
##  - Any entry at the stop path counts as a request (file, symlink, directory). Only its
##    presence is checked, never its content, so an unreadable file still stops the server.
##  - On stop the server removes a file or symlink (the link itself, never its target)
##    or an EMPTY directory (the client's create-only request). A non-empty directory
##    is left alone. If the request cannot be removed, or the final save
##    failed, the server still releases its lock but exits 7 (stop incomplete), never 0.
## OS signals are NOT a graceful stop: SIGTERM/SIGKILL end the process without a save
## (tested in tests/server_boundary.sh as the crash path: the next server takes over the
## dead owner's lock and loads the last saved state).
## It is the ONLY role that opens a world store, and it keeps the store (and its lock)
## for its whole lifetime: load once at start, save on orderly shutdown, heartbeat while
## running. Exit codes: 0 orderly stop, 2 world locked by another live process,
## 3 world could not be loaded (nothing written), 4 bad arguments / role refused,
## 5 lost the lock, 8 could not open the network port (lock released), 6 stop control refused at start (bad stop path, or a stop request
## already present; nothing touched), 7 stopped but incomplete (final save failed or the
## stop request could not be removed; lock released).
## Network: hello/welcome only (ServerNet). No gameplay message is accepted over it.

var world_dir := ""
var store: SplitSaveStore
var session: GameSession
var _deadline := -1.0
var _stop_file := ""
var _heartbeat_left := SplitSaveStore.LOCK_HEARTBEAT_SECONDS
var _stopping := false
var _draining := false
var _drain_left := 0.0
var net: ServerNet
const DRAIN_SECONDS := 0.5           ## peers get ShuttingDown, then the final save
var _drain_seconds := DRAIN_SECONDS
## With --port and --idle-stop-seconds N: no peer connected for N seconds -> graceful
## stop (save + release). The world itself persists; it is reopened on the next start.
var _idle_stop := 0.0
var _idle_for := 0.0
var _stop_poll_left := 0.0
const STOP_POLL_SECONDS := 0.2


static func parse_args(args: PackedStringArray) -> Dictionary:
	var out := {"world": "", "run_seconds": -1.0, "stop_file": "", "seed_planks": 0, "test_add_planks": 0,
		"test_startup_delay": 0.0, "port": 0, "test_drain_seconds": -1.0,
		"idle_stop_seconds": 0.0}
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
			"--test-startup-delay": out["test_startup_delay"] = v.to_float(); i += 1
			"--port": out["port"] = v.to_int(); i += 1
			"--test-drain-seconds": out["test_drain_seconds"] = v.to_float(); i += 1
			"--idle-stop-seconds": out["idle_stop_seconds"] = v.to_float(); i += 1
		i += 1
	return out


## Default stop path: "<world dir>.stop", beside the world folder.
static func default_stop_path(world: String) -> String:
	return world.simplify_path().trim_suffix("/") + ".stop"


## "" if `stop` is an acceptable stop path for `world`, else why not.
static func stop_path_problem(world: String, stop: String) -> String:
	if stop == "" or not stop.is_absolute_path():
		return "stop path must be absolute"
	if stop.simplify_path() != stop or stop.ends_with("/"):
		return "stop path must be normalized (no '..', '.', '//' or trailing '/')"
	var w := world.simplify_path().trim_suffix("/")
	if stop == w:
		return "stop path cannot be the world folder"
	if stop.get_base_dir() != w.get_base_dir():
		return "stop path must sit directly beside the world folder (in %s)" % w.get_base_dir()
	if not DirAccess.dir_exists_absolute(stop.get_base_dir()):
		return "stop path folder does not exist"
	return ""


## What is at `path`, without following a symlink: "none", "file", "link" or "dir".
static func stop_entry(path: String) -> String:
	var d := DirAccess.open(path.get_base_dir())
	if d == null:
		return "none"
	var n := path.get_file()
	if d.is_link(n):
		return "link"
	if d.dir_exists(n):
		return "dir"
	if d.file_exists(n):
		return "file"
	return "none"


func _ready() -> void:
	var a := parse_args(OS.get_cmdline_user_args())
	world_dir = a["world"]
	if world_dir == "" or not world_dir.is_absolute_path():
		_exit(4, "--world <absolute dir> is required")
		return
	if not StoreAuthority.claim("server"):
		_exit(4, "process role already '%s'" % StoreAuthority.role())
		return
	# Stop control is checked BEFORE the world is touched.
	_stop_file = a["stop_file"] if a["stop_file"] != "" else default_stop_path(world_dir)
	# the folder that holds the world (and its stop path) belongs to the server: make it
	# on a first start so a new world has a control location (nothing else is created)
	if a["stop_file"] == "":
		DirAccess.make_dir_recursive_absolute(world_dir.simplify_path().get_base_dir())
	var why := stop_path_problem(world_dir, _stop_file)
	if why != "":
		_exit(6, why)
		return
	var present := stop_entry(_stop_file)
	if present != "none":
		_exit(6, "a stop request (%s) is already at %s; it was left in place. Remove it to start." % [present, _stop_file])
		return
	print("[server] stop control ok: ", _stop_file)
	if a["test_startup_delay"] > 0.0: # test-only: widens the window after the check
		OS.delay_msec(int(a["test_startup_delay"] * 1000.0))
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
	if a["test_drain_seconds"] >= 0.0:
		_drain_seconds = a["test_drain_seconds"]
	if a["port"] != 0:
		if a["port"] < 1024 or a["port"] > 65535:
			store.release_lock()
			_exit(4, "--port must be 1024..65535")
			return
		net = ServerNet.new()
		net.name = "Net"
		net.server = self
		var err := net.open(a["port"])
		if err != "":
			net = null
			store.release_lock()
			_exit(8, err)
			return
		add_child(net)
	_idle_stop = a["idle_stop_seconds"]
	if a["run_seconds"] > 0.0:
		_deadline = Time.get_ticks_msec() / 1000.0 + a["run_seconds"]
	print("[server] ready world=%s source=%s generation=%d planks=%d walls=%d" % [world_dir, loaded["source"],
		store.generation, InventoryRules.count(session.save["inventory"], "plank"), session.save["structures"].size()])


func _process(delta: float) -> void:
	if _draining:
		_drain_left -= delta
		if _drain_left <= 0.0:
			_draining = false
			_finish_shutdown()
		return
	if store == null or _stopping:
		return
	_heartbeat_left -= delta
	if _heartbeat_left <= 0.0:
		_heartbeat_left = SplitSaveStore.LOCK_HEARTBEAT_SECONDS
		if not store.heartbeat(int(Time.get_unix_time_from_system())):
			_exit(5, "lost the world lock; stopping without writing")
			return
	var stop_now := _deadline > 0.0 and Time.get_ticks_msec() / 1000.0 >= _deadline
	_stop_poll_left -= delta
	if _stop_poll_left <= 0.0:
		_stop_poll_left = STOP_POLL_SECONDS
		if stop_entry(_stop_file) != "none":
			stop_now = true
	if net != null and _idle_stop > 0.0:
		_idle_for = _idle_for + delta if net.peer_count() == 0 else 0.0
		if _idle_for >= _idle_stop:
			print("[server] idle: no player for %.0f s, stopping (the world is saved and kept)" % _idle_stop)
			stop_now = true
	if stop_now:
		shutdown()


## The server's door for client requests (the network adapter will call this).
## Refused once shutdown has begun, so nothing lands after the final save.
func request(intent: Variant) -> Dictionary:
	if _stopping or session == null:
		return {"ok": false, "reason": "ShuttingDown"}
	return session.handle_intent(intent)


## A network hello asks to join. Refused once shutdown has begun (same gate as request()).
func greet(player_name: String, in_use: Array) -> Dictionary:
	if _stopping or session == null:
		return {"ok": false, "reason": "ShuttingDown"}
	if player_name in in_use:
		return {"ok": false, "reason": "NameInUse"}
	return {"ok": true, "reason": ""}


## Orderly stop: refuse new work, tell connected peers (drain), then save if anything
## changed, release the lock and exit 0 (or 7 if incomplete).
func shutdown() -> void:
	if _stopping:
		return
	_stopping = true
	if net != null:
		print("[server] draining: %d peer(s) told ShuttingDown" % net.peer_count())
		net.begin_drain()
		_draining = true
		_drain_left = _drain_seconds
		return
	_finish_shutdown()


func _finish_shutdown() -> void:
	if net != null:
		net.close()
	var problems: Array[String] = []
	if session != null and session.dirty:
		var r := store.save(session.save)
		print("[server] final save ok=%s %s" % [r["ok"], r.get("reason", "")])
		if not r["ok"]:
			problems.append("final save failed: %s" % r.get("reason", ""))
	store.release_lock()
	var kind := stop_entry(_stop_file)
	if kind == "file" or kind == "link":
		if DirAccess.remove_absolute(_stop_file) != OK or stop_entry(_stop_file) != "none":
			problems.append("stop request could not be removed: " + _stop_file)
	elif kind == "dir":
		# An EMPTY directory is the client's create-only stop request (ClientStopRequest,
		# mkdir). rmdir removes only an empty directory and never follows a link. A
		# directory with anything in it was not made by the client: kept, exit 7.
		if not DirAccess.get_files_at(_stop_file).is_empty() or not DirAccess.get_directories_at(_stop_file).is_empty() \
				or DirAccess.remove_absolute(_stop_file) != OK or stop_entry(_stop_file) != "none":
			problems.append("stop request is a non-empty directory (or could not be removed) and was left in place: " + _stop_file)
	if problems.is_empty():
		print("[server] stopped, lock released")
		get_tree().quit(0)
	else:
		print("[server] exit 7: stopped (lock released) but incomplete: ", "; ".join(problems))
		get_tree().quit(7)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and store != null:
		shutdown()


func _exit(code: int, why: String) -> void:
	print("[server] exit %d: %s" % [code, why])
	_stopping = true
	if net != null:
		net.close()
	get_tree().quit(code)
