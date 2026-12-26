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
## Several players share this world (G3.1, owner approval 2026-12-23, DEV + loopback).
## `session` stays the "local" profile: it holds the world's fixtures and the old
## single-player pack until the first keyed player adopts that pack (see _adopt_local).
## _world is the ONLY copy of the shared state (structures, resources); a player's session
## borrows it for one request at a time (_with_world). Requests run one by one on the main
## thread, so two players can never both take the same unit.
const MAX_PROFILES := 32       ## player files per world; a new key beyond that is refused
var _world := {}               ## the world document (role "world")
var _players := {}             ## player id -> {"name", "session", "motion", "online", "log"}
var _unreadable := {}          ## ids whose file is damaged: checked once per server run, because
                               ## every check copies the damaged file aside
## A save failed and its changes are only in memory: tried again with every heartbeat.
var _save_pending := false
var _heartbeat_misses := 0
const MAX_HEARTBEAT_MISSES := 5
var _start_pos := HeartlandLayout.SPAWN
var _give_tool := ""           ## DEV/test fixture: new profiles start with this tool
## Network movement: inputs only, server-integrated (ServerMotion, approval 2026-12-20).
## Network intents allowed so far (owner approval 2026-12-20: harvest only).
## harvest (2026-12-20 approval 1), take_tool = the starter axe only (2026-12-20 approval 2)
const NETWORK_INTENTS := ["harvest", "take_tool"]
var _deadline := -1.0
var _stop_file := ""
var _stop_ctl := {"use": "refuse", "label": "not decided yet"}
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
var _consume_delay := 0.0     ## test-only window between checking and removing the stop request
var _stop_poll_left := 0.0
var _refusal_logged := false
const STOP_POLL_SECONDS := 0.2
## Trees grow back by the clock alone (GameSession.node_remaining), so nobody would notice:
## with a network the server looks once a second and tells the players (tell_nodes).
const NODE_CHECK_SECONDS := 1.0
var _node_check_left := 0.0
var _stumps := {}              ## node id -> true: empty when last looked at or harvested
const MAX_OWN_END := 3600.0   ## without stop control, an own end later than this is no end


## True if this server is sure to end by itself: a run time, or an idle stop on a port.
static func has_bounded_end(a: Dictionary) -> bool:
	var run: float = a["run_seconds"]
	var idle: float = a["idle_stop_seconds"]
	return (run > 0.0 and run <= MAX_OWN_END) or (a["port"] != 0 and idle > 0.0 and idle <= MAX_OWN_END)


static func parse_args(args: PackedStringArray) -> Dictionary:
	var out := {"world": "", "run_seconds": -1.0, "stop_file": "", "seed_planks": 0, "test_add_planks": 0,
		"test_startup_delay": 0.0, "port": 0, "test_drain_seconds": -1.0,
		"idle_stop_seconds": 0.0, "test_player_pos": "", "test_give_tool": "", "test_stop_consume_delay": 0.0}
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
			"--test-player-pos": out["test_player_pos"] = v; i += 1
			"--test-give-tool": out["test_give_tool"] = v; i += 1
			"--test-stop-consume-delay": out["test_stop_consume_delay"] = v.to_float(); i += 1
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
	# Who removes the request at the end: the native helper (canonical path only), or the
	# GDScript path when AFTERMATH_STOP_MODE=fallback asks for it (labelled NOT race-free).
	# Without the helper stop requests are refused: such a server may only start if it has
	# its own graceful end (idle stop or run time); it never consumes a stop entry.
	_stop_ctl = NativeStop.decide()
	if _stop_ctl["use"] == "native" and a["stop_file"] != "":
		# the helper only knows "<world>.stop"; a custom path cannot use it
		_stop_ctl = {"use": "refuse", "label": "a custom --stop-file cannot use the native helper"}
	if _stop_ctl["use"] == "refuse":
		var ends_itself: bool = has_bounded_end(a)
		if not ends_itself:
			_exit(6, "stop control refused: " + _stop_ctl["label"] + ", and no --idle-stop-seconds or --run-seconds (up to %d s) to end by" % int(MAX_OWN_END))
			return
		print("[server] stop control UNAVAILABLE: %s; stop requests are refused (NativeUnavailable), this server ends only by idle stop or run time" % _stop_ctl["label"])
	else:
		print("[server] stop control ok: %s [%s]" % [_stop_file, _stop_ctl["label"]])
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
	var ledger_note := _open_session(loaded["data"])
	if ledger_note != "":
		print("[server] ", ledger_note)
	if loaded["source"] == "new":
		if a["seed_planks"] > 0: # test/dev seeding of a NEW world only
			InventoryRules.add(session.save["inventory"], "plank", a["seed_planks"])
		var first := store.save(session.save, now)
		if not first["ok"]:
			store.release_lock()
			_exit(3, "first save failed: %s" % first["reason"])
			return
	_world = SplitSaveStore.split(session.save, "local")["world"]
	_register_world(session)
	if a["test_player_pos"] != "": # DEV/test fixture only: where players start
		var parts: PackedStringArray = a["test_player_pos"].split(",")
		if parts.size() != 3:
			store.release_lock()
			_exit(4, "--test-player-pos must be x,y,z")
			return
		_start_pos = Vector3(parts[0].to_float(), parts[1].to_float(), parts[2].to_float())
	if a["test_give_tool"] != "": # DEV/test fixture only: every NEW player starts with it
		if not ItemConfig.ITEMS.has(a["test_give_tool"]):
			store.release_lock()
			_exit(4, "--test-give-tool: unknown item")
			return
		_give_tool = a["test_give_tool"]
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
	_consume_delay = a["test_stop_consume_delay"]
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
		match store.heartbeat_state(int(Time.get_unix_time_from_system())):
			"ok":
				_heartbeat_misses = 0
			"retry" when _heartbeat_misses < MAX_HEARTBEAT_MISSES:
				_heartbeat_misses += 1
				print("[server] could not refresh the world lock (%d in a row); trying again" % _heartbeat_misses)
			_:
				_exit(5, "lost the world lock; stopping without writing")
				return
		if _save_pending:
			var again := _save_changes()
			print("[server] retrying the failed save: ok=%s %s" % [again["ok"], again["reason"]])
		else:
			var left := store.finish_journal(int(Time.get_unix_time_from_system()))
			if left != "":
				print("[server] the last journal could not be cleared yet: ", left)
	var stop_now := _deadline > 0.0 and Time.get_ticks_msec() / 1000.0 >= _deadline
	_stop_poll_left -= delta
	if _stop_poll_left <= 0.0:
		_stop_poll_left = STOP_POLL_SECONDS
		if stop_entry(_stop_file) != "none":
			if _stop_ctl["use"] != "refuse":
				stop_now = true
			elif not _refusal_logged:
				_refusal_logged = true
				print("[server] stop request refused: NativeUnavailable (left in place, not consumed): ", _stop_file)
	_node_check_left -= delta
	if net != null and _node_check_left <= 0.0:
		_node_check_left = NODE_CHECK_SECONDS
		if _look_for_regrown():
			net.tell_nodes()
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


## The server's own world: the shared slice layout (never taken from a client).
func _register_world(gs: GameSession) -> void:
	for id in HeartlandLayout.NODES:
		gs.register_node(id, HeartlandLayout.NODES[id]["type"], HeartlandLayout.NODES[id]["position"])
	for gid in HeartlandLayout.GIVERS:
		gs.register_giver(gid, HeartlandLayout.GIVERS[gid])
	gs.register_spawn(HeartlandLayout.SPAWN)


## Pure gate for a network intent: "" when it may go to the player's session.
static func network_gate(intent: Variant, joined: bool, stopping: bool) -> String:
	if stopping:
		return "ShuttingDown"
	if typeof(intent) != TYPE_DICTIONARY or typeof(intent.get("kind")) != TYPE_STRING:
		return "BadIntent"
	if not intent["kind"] in NETWORK_INTENTS:
		return "NotAvailable"
	if not joined:
		return "WrongSession"
	return ""


func _joined(id: String) -> bool:
	return _players.has(id) and _players[id]["online"]


## Lends the shared world state to one player's session while `work` runs, then takes the
## (possibly replaced) state back.
func _with_world(gs: GameSession, work: Callable) -> Variant:
	for f in ["structures", "resources"]:
		gs.save[f] = _world[f]
	var out: Variant = work.call()
	for f in ["structures", "resources"]:
		_world[f] = gs.save[f]
	return out


func _player_doc(id: String) -> Dictionary:
	var doc: Dictionary = SplitSaveStore.split(_players[id]["session"].save, id)["player"]
	doc["repair_log"] = _players[id]["log"]
	return doc


## The loaded world plus the old single-player pack. Tidying that pack in memory (a claim
## it never recorded) is not a change to save: player_local.json is a backup and is only
## written by dev fixtures. The next load tidies it again.
func _open_session(data: Dictionary) -> String:
	session = GameSession.new(data)
	var note := RequestLedger.sanitize(session.save)
	session.dirty = false
	return note


## Saves the world and EVERY player with unsaved changes in one commit. If an earlier save
## failed, that player's half is still here and goes out with the next one.
func _save_changes() -> Dictionary:
	var failed_before := _save_pending
	_save_pending = true
	var docs := {}
	for id in _players:
		if _players[id]["session"].dirty:
			docs[id] = _player_doc(id)
	if session.dirty:
		docs["local"] = SplitSaveStore.split(session.save, "local")["player"]
	var r := store.save_docs(_world, docs)
	if r["ok"]:
		for id in _players:
			_players[id]["session"].dirty = false
		session.dirty = false
		_save_pending = false
		_mark_adopted()
		if failed_before and net != null:
			net.tell_saved()             # players may still see "Not saved yet"
	return r


func _unsaved() -> bool:
	return session.dirty or _players.values().any(func(p: Dictionary) -> bool: return p["session"].dirty)


## A network intent from a joined player (ServerNet). The server decides everything;
## a successful change is saved before the reply goes out.
func network_request(id: String, intent: Variant) -> Dictionary:
	var why := network_gate(intent, _joined(id), _stopping or session == null)
	if why != "":
		return {"ok": false, "reason": why}
	var who: String = _players[id]["name"]
	var gs: GameSession = _players[id]["session"]
	# Every network intent carries a request id "<epoch>:<n>" (RequestLedger, one ledger per
	# player): the epoch was issued to this player in a welcome; a retry reuses the id.
	var rid: Variant = intent.get("rid")
	var known := RequestLedger.check(gs.save, rid)
	match known["state"]:
		"bad":
			return {"ok": false, "reason": "BadRequestId"}
		"expired":
			print("[server] %s by %s: request id outside the retention horizon; refused, not executed" % [intent["kind"], who])
			return {"ok": false, "reason": "RequestExpired"}
		"replay":
			var done: Dictionary = known["result"]
			done["replayed"] = true
			print("[server] %s by %s: request already applied, answered from the record (not executed)" % [intent["kind"], who])
			return done
	var r: Dictionary = _with_world(gs, func() -> Dictionary: return gs.handle_intent(intent))
	if r["ok"] and r.has("remaining"):
		_note_units(intent["node_id"], r["remaining"])   # everybody hears about this one anyway
	if r["ok"] and gs.dirty:
		# the record goes into the SAME save as the change: both persist or neither does
		RequestLedger.record(gs.save, rid, r, int(Time.get_unix_time_from_system()))
		var saved := _save_changes()
		r["saved"] = saved["ok"]
		if not saved["ok"]:
			print("[server] save after %s failed: %s (kept in memory, the next save retries)" % [intent["kind"], saved["reason"]])
	print("[server] %s by %s: ok=%s %s remaining=%s wood=%d axe=%d" % [intent["kind"], who, r["ok"], r["reason"],
		str(r.get("remaining", "-")), InventoryRules.count(gs.save["inventory"], "wood"),
		InventoryRules.count(gs.save["inventory"], ResourceConfig.STARTER_TOOL)])
	return r


## Units left on every shared node, for all clients.
func world_nodes() -> Dictionary:
	return _with_world(session, func() -> Dictionary:
		var nodes := {}
		for id in HeartlandLayout.NODES:
			nodes[id] = session.node_remaining(id)
		return nodes)


## Remembers whether a node is empty. True when it was empty and has units again.
func _note_units(id: String, units: int) -> bool:
	if units <= 0:
		_stumps[id] = true
		return false
	return _stumps.erase(id)


## True once when at least one node has grown back. Only reads: nothing here is saved.
func _look_for_regrown() -> bool:
	var nodes := world_nodes()
	var grown := false
	for id in nodes:
		grown = _note_units(id, nodes[id]) or grown
	return grown


## What a (re)connecting player is told about their OWN state (nothing about others), so a
## client that lost a reply can see what actually happened.
func snapshot_for(id: String) -> Dictionary:
	if session == null or not _joined(id):
		return {}
	var inv: Array = _players[id]["session"].save["inventory"]
	var at: Vector3 = _players[id]["motion"]["pos"]
	return {"wood": InventoryRules.count(inv, "wood"), "nodes": world_nodes(),
		"axe": InventoryRules.count(inv, ResourceConfig.STARTER_TOOL),
		"pos": [snappedf(at.x, 0.001), snappedf(at.y, 0.001), snappedf(at.z, 0.001)]}   # rounded like every "correct"


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


## A movement INPUT from a joined player (owner approval 2026-12-20). It moves only that
## player; the server integrates (ServerMotion) and answers with ITS position.
func network_move(id: String, msg: Dictionary) -> Dictionary:
	if not _joined(id):
		return {"ok": false, "reason": "WrongSession", "pos": Vector3.ZERO}
	var motion: Dictionary = _players[id]["motion"]
	if _stopping or session == null:
		return {"ok": false, "reason": "ShuttingDown", "pos": motion["pos"]}
	return ServerMotion.step(motion, msg["n"], msg["dir"], msg["ms"], _now())


## The player stays in memory (position, and any change a failed save left behind).
func peer_left(id: String) -> void:
	if _players.has(id):
		_players[id]["online"] = false


## Removes the stop request at `path` after the stop, or returns why it was kept.
## Fail closed: nothing is removed when the parent folder is (or became) a symlink, or
## when the entry changed between the check and the removal. A file or symlink is
## unlinked (never its target); an EMPTY directory is rmdir'ed (never follows a link,
## never removes content). `delay` widens the check-to-use window for tests only.
static func consume_stop_request(path: String, delay: float = 0.0) -> String:
	var first := _stop_request_state(path)
	if first["kind"] == "none":
		return ""
	if first["problem"] != "":
		return first["problem"]
	if delay > 0.0:
		print("[server] stop request checked; consuming in %.1f s (test window)" % delay)
		OS.delay_msec(int(delay * 1000.0))
	var again := _stop_request_state(path)   # re-check right before the removal
	if again["kind"] != first["kind"] or again["problem"] != "":
		return "stop request changed between check and removal (%s -> %s %s); left in place: %s" % [
			first["kind"], again["kind"], again["problem"], path]
	if DirAccess.remove_absolute(path) != OK or stop_entry(path) != "none":
		return "stop request could not be removed (%s); left in place: %s" % [first["kind"], path]
	return ""


## Native removal (tools/stopctl): only the exact pinned entry, never through a link.
func _consume_native() -> String:
	var r := NativeStop.consume(world_dir.simplify_path().trim_suffix("/"))
	match r["word"]:
		"Consumed", "Absent":
			return ""
		"ParentChanged":
			return "stop request removed in the pinned folder, but the folder path changed meanwhile (native stopctl ParentChanged); check: " + _stop_file
		_:
			return "stop request left in place (native stopctl: %s, exit %d): %s" % [r["word"] if r["word"] != "" else "no answer", r["code"], _stop_file]


static func _stop_request_state(path: String) -> Dictionary:
	var parent := path.get_base_dir()
	var up := DirAccess.open(parent.get_base_dir())
	if up == null or up.is_link(parent.get_file()):
		return {"kind": stop_entry(path), "problem": "the stop path's folder is a symlink (or unreadable); nothing removed: " + path}
	var kind := stop_entry(path)
	if kind == "dir" and (not DirAccess.get_files_at(path).is_empty() or not DirAccess.get_directories_at(path).is_empty()):
		return {"kind": kind, "problem": "stop request is a non-empty directory and was left in place: " + path}
	return {"kind": kind, "problem": ""}


## A network hello asks to join. The KEY decides who the player is (dev identity, not
## security); the name is only a label. Refused once shutdown has begun.
func greet(player_name: String, key: String, names_in_use: Array) -> Dictionary:
	if _stopping or session == null:
		return {"ok": false, "reason": "ShuttingDown"}
	var id := SplitSaveStore.id_from_key(key)
	if _joined(id):
		return {"ok": false, "reason": "AlreadyConnected"}
	if player_name in names_in_use:
		return {"ok": false, "reason": "NameInUse"}
	if not _players.has(id):
		var why := _open_player(id)
		if why != "":
			return {"ok": false, "reason": why}
	var p: Dictionary = _players[id]
	# a fresh request-id epoch, saved BEFORE the client can use it
	var e := RequestLedger.issue_epoch(p["session"].save)
	p["session"].dirty = true
	var saved := _save_changes()
	if not saved["ok"]:
		print("[server] could not save a joining player: ", saved["reason"])
		return {"ok": false, "reason": "SaveFailed"}   # this epoch is burnt, never reused
	p["name"] = player_name
	p["online"] = true
	ServerMotion.reconnect(p["motion"], _now())
	return {"ok": true, "reason": "", "player": id, "epoch": e}


## Loads or creates a player's profile. "" or a refusal reason (nothing is written here).
func _open_player(id: String) -> String:
	if _unreadable.has(id):
		return "ProfileUnreadable"
	if _save_pending and not _save_changes()["ok"]:
		return "SaveFailed"                  # someone else's save failed and still does
	var got := store.load_player(id, int(Time.get_unix_time_from_system()))
	for n in got["notes"]:
		print("[server] player %s: %s" % [id.left(9), n])
	if not got["ok"]:
		print("[server] player %s refused: profile not usable now (%s); nothing was changed" % [id.left(9), got["reason"]])
		if got["reason"] == SplitSaveStore.LOCK_UNCHECKED:
			return "WorldBusy"
		if got["later"]:                     # not this profile's fault: asked again next time
			return "SaveFailed" if FileAccess.file_exists(store.dir_path.path_join(SplitSaveStore.JOURNAL)) else "ProfileBusy"
		_unreadable[id] = true
		return "ProfileUnreadable"
	var doc: Dictionary = got["doc"]
	var fresh: bool = got["source"] == "new"
	if fresh:
		var known := {}
		for k in store.player_ids() + _players.keys():
			known[k] = true
		if known.size() >= MAX_PROFILES:
			return "WorldFull"
		if _local_is_unclaimed(id):
			doc = _adopt_local(id)
	var joined := SplitSaveStore.join(_world, doc)
	var problem := SaveSchema.check_invariants(joined)
	if problem != "":
		# each file is valid alone but not together: only this player is refused
		if _world.get(LEGACY_FIELD) == id and fresh:
			_world.erase(LEGACY_FIELD)
		print("[server] player %s refused: does not fit this world (%s); nothing was changed" % [id.left(9), problem])
		_unreadable[id] = true
		return "ProfileUnreadable"
	var gs := GameSession.new(joined)
	if gs.claims_note != "":
		print("[server] player %s: %s" % [id.left(9), gs.claims_note])
	var note := RequestLedger.sanitize(gs.save)
	if note != "":
		print("[server] player %s: %s" % [id.left(9), note])
	if fresh and _give_tool != "" and InventoryRules.count(gs.save["inventory"], _give_tool) == 0:
		InventoryRules.add(gs.save["inventory"], _give_tool, 1)
		GameSession.normalize_claims(gs.save)   # a held starter axe is always a recorded claim
	_register_world(gs)
	var p := {"name": "", "session": gs, "motion": ServerMotion.new_state(_start_pos, _now()), "online": false, "log": doc["repair_log"]}
	gs.player_position_provider = func() -> Vector3: return p["motion"]["pos"]
	_players[id] = p
	return ""


## The old single-player pack (player_local.json) belongs to exactly one keyed player: the
## first new one to join. The world file records who, in the same commit as the new
## profile, so it can be handed out only once. player_local.json is never changed or
## deleted; it stays as the backup of that moment.
const LEGACY_FIELD := SplitSaveStore.LEGACY_FIELD


## Second record of the adoption, beside the world file: world.json.bak can be older than
## the adoption, and restoring it must not hand the pack out again.
const ADOPTED_FILE := SplitSaveStore.ADOPTED_FILE


func _mark_adopted() -> void:
	var path := store.dir_path.path_join(ADOPTED_FILE)
	if not _world.has(LEGACY_FIELD) or FileAccess.file_exists(path):
		return
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(str(_world[LEGACY_FIELD]))
		f.close()


func _local_is_unclaimed(id: String) -> bool:
	if _world.has(LEGACY_FIELD):
		return false
	var marker := store.dir_path.path_join(ADOPTED_FILE)
	if FileAccess.file_exists(marker) and FileAccess.get_file_as_string(marker) != id:
		return false
	var d: Dictionary = session.save
	return not d["inventory"].is_empty() or not d[GameSession.CLAIMS].is_empty() or int(d[RequestLedger.FIELD]["next_epoch"]) > 1


func _adopt_local(id: String) -> Dictionary:
	_world[LEGACY_FIELD] = id
	print("[server] player %s takes over the single-player pack (player_local.json stays as a backup)" % id.left(9))
	return SplitSaveStore.split(session.save, id)["player"]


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
	if session != null and _unsaved():
		var r := _save_changes()
		print("[server] final save ok=%s %s" % [r["ok"], r.get("reason", "")])
		if not r["ok"]:
			problems.append("final save failed: %s" % r.get("reason", ""))
	store.release_lock()
	var why_kept := ""
	match _stop_ctl["use"]:
		"native": why_kept = _consume_native()
		"fallback": why_kept = consume_stop_request(_stop_file, _consume_delay)
		_: pass   # refused control: a stop entry is never touched
	if why_kept != "":
		problems.append(why_kept)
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
