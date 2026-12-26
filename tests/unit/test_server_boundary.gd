extends UnitTest
## G3 server boundary: only the server (or the legacy standalone game) may open a world
## store; a client process cannot, and client code has no path to it. These run in one
## process, so the role is switched with the test-only setter and always restored.

func _restore() -> void:
	StoreAuthority._set_role_for_tests("server")


func test_b01_role_is_claimed_once() -> bool:
	StoreAuthority._set_role_for_tests("")
	check(StoreAuthority.claim("client"), "first claim")
	check(StoreAuthority.claim("client"), "same role again is fine")
	check(not StoreAuthority.claim("server"), "a client cannot promote itself to server")
	check(not StoreAuthority.claim("standalone"), "nor to standalone")
	check_eq(StoreAuthority.role(), "client")
	check(not StoreAuthority.may_open_store())
	StoreAuthority._set_role_for_tests("")
	check(not StoreAuthority.claim("admin"), "unknown roles refused")
	_restore()
	return true


func test_b02_store_is_inert_in_a_client_process() -> bool:
	var d := "user://test_saves/b02_%d_%d" % [Time.get_ticks_usec(), randi()]
	StoreAuthority._set_role_for_tests("client")
	var st := SplitSaveStore.new(d)
	check(not st.allowed, "store not allowed in a client")
	check(not DirAccess.dir_exists_absolute(d), "constructing it created nothing on disk")
	var a := st.acquire_lock("client", 1)
	check(not a["ok"] and a["reason"] == "NotServer", str(a))
	var s := SaveSchema.create_template()
	SaveSchema.normalize(s, 1)
	check_eq(st.save(s, 1)["reason"], "NotServer")
	check_eq(st.load_save(1)["reason"], "NotServer")
	check(st.diagnose()["files"].is_empty(), "diagnose reads nothing")
	check_eq(SplitSaveStore.force_unlock(d, SplitSaveStore.FORCE_PHRASE)["reason"], "NotServer")
	check(not DirAccess.dir_exists_absolute(d), "still nothing on disk")
	_restore()
	return true


func test_b03_client_code_has_no_path_to_the_store() -> bool:
	# The networked client (ClientMain and anything under scripts/net/client*) must not
	# mention the store, the backend, the session, the world adapter, or file access.
	var forbidden := ["SplitSaveStore", "LocalSaveBackend", "GameSession", "WorldAdapter", "FileAccess", "DirAccess", "_set_role_for_tests"]
	# everything in scripts/client except the standalone player controller
	var files: Array = []
	for f in DirAccess.get_files_at("res://scripts/client"):
		if f.ends_with(".gd") and f != "player_controller.gd":
			files.append("res://scripts/client/" + f)
	check(files.size() >= 7, "client files scanned: %d" % files.size())
	for f in DirAccess.get_files_at("res://scripts/net"):
		if f.begins_with("client") and f.ends_with(".gd"):
			files.append("res://scripts/net/" + f)
	# The one approved exception (owner, 2026-12-19): client_stop_request.gd may use
	# exactly these read-only checks and ONE create-only mkdir. Nothing else.
	var allowed_dir_calls := ["DirAccess.open(", "DirAccess.dir_exists_absolute(", "DirAccess.make_dir_absolute("]
	for path in files:
		var text := FileAccess.get_file_as_string(path)
		check(text.length() > 0, "%s readable" % path)
		# ignore comment lines: the rule is about code
		var code := ""
		for line in text.split("\n"):
			if not line.strip_edges().begins_with("#"):
				code += line + "\n"
		if path.ends_with("client_stop_request.gd"):
			for call in allowed_dir_calls:
				code = code.replace(call, "")
			for word in ["remove", "rename", "copy", "make_dir_recursive", "WRITE", "store_", "FileAccess"]:
				check(not word in code, "%s: the stop capability must not use %s" % [path, word])
			check("static func request_stop() ->" in code, "request_stop() takes no path argument")
		if path.ends_with("dev_identity.gd"):
			# owner approval 2026-12-23: exactly one key file in user://, never a save
			check('const PATH := "user://dev_identity.key"' in code, "one fixed key file")
			check(not "saves" in code, "the identity file is not in the saves folder")
			for call in ["FileAccess.file_exists(", "FileAccess.open(tmp, FileAccess.WRITE)", "FileAccess.get_file_as_string(path)",
					"DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))", "DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))"]:
				check(call in code, "dev_identity.gd: expected call %s" % call)
				code = code.replace(call, "")
		for word in forbidden:
			check(not word in code, "%s references %s" % [path, word])
	# and no game code (outside tests) calls the test-only role setter
	for dir in ["res://scripts/rules", "res://scripts/server", "res://scripts/client", "res://scripts/net", "res://scripts"]:
		if not DirAccess.dir_exists_absolute(dir):
			continue
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".gd") and f != "store_authority.gd":
				check(not "_set_role_for_tests" in FileAccess.get_file_as_string(dir.path_join(f)), "%s/%s calls the test-only setter" % [dir, f])
	return true


func test_b04_stop_path_rules() -> bool:
	var base := ProjectSettings.globalize_path("user://test_saves/b04_%d_%d" % [Time.get_ticks_usec(), randi()])
	DirAccess.make_dir_recursive_absolute(base)
	var w := base + "/world"
	check_eq(ServerMain.default_stop_path(w), w + ".stop")
	check_eq(ServerMain.default_stop_path(w + "/"), w + ".stop", "trailing slash on the world")
	check_eq(ServerMain.stop_path_problem(w, w + ".stop"), "", "the default is accepted")
	check_eq(ServerMain.stop_path_problem(w, base + "/halt"), "", "any name beside the world")
	for bad in ["", "relative.stop", base + "/../world.stop", base + "/./world.stop", base + "//world.stop",
			base + "/x/../world.stop", w + "/inside.stop", w, "/tmp/elsewhere.stop", base + "/sub/world.stop",
			base + "/world.stop/"]:
		check(ServerMain.stop_path_problem(w, bad) != "", "refused: '%s'" % bad)
	check(ServerMain.stop_path_problem(base + "/missing/world", base + "/missing/world.stop") != "",
		"a parent folder that does not exist is refused")
	check_eq(ServerMain.stop_entry(w + ".stop"), "none")
	var f := FileAccess.open(w + ".stop", FileAccess.WRITE)
	f.close()
	check_eq(ServerMain.stop_entry(w + ".stop"), "file")
	DirAccess.remove_absolute(w + ".stop")
	DirAccess.make_dir_absolute(w + ".stop")
	check_eq(ServerMain.stop_entry(w + ".stop"), "dir")
	DirAccess.remove_absolute(w + ".stop")
	return true


func test_b05_only_the_server_role_has_a_transport() -> bool:
	# The legacy standalone game gets no network: nothing outside ServerMain creates the
	# server adapter, and only the two adapters touch ENet.
	var enet_ok := ["res://scripts/net/server_net.gd", "res://scripts/net/client_net.gd"]
	var server_net_ok := ["res://scripts/net/server_net.gd", "res://scripts/server/server_main.gd"]
	for dir in ["res://scripts", "res://scripts/rules", "res://scripts/server", "res://scripts/client", "res://scripts/net"]:
		for f in DirAccess.get_files_at(dir):
			if not f.ends_with(".gd"):
				continue
			var path: String = dir.path_join(f)
			var code := ""
			for line in FileAccess.get_file_as_string(path).split("\n"):
				if not line.strip_edges().begins_with("#"):
					code += line + "\n"
			if not path in enet_ok:
				check(not "ENet" in code, "%s uses ENet" % path)
				check(not "MultiplayerPeer" in code and not "multiplayer" in code, "%s uses the multiplayer API" % path)
			if not path in server_net_ok:
				check(not "ServerNet" in code, "%s references ServerNet" % path)
	return true


func test_b06_network_adapter_cannot_reach_gameplay() -> bool:
	# (Since 2026-12-20 the adapter may hand intents to ServerMain.network_request() only.)
	# Hello/welcome step: the server adapter answers intents and moves itself
	# (NotAvailable). It must not hold or call the session, the store or request().
	var code := ""
	for line in FileAccess.get_file_as_string("res://scripts/net/server_net.gd").split("\n"):
		if not line.strip_edges().begins_with("#"):
			code += line + "\n"
	check("server.greet(" in code, "hello goes through ServerMain.greet()")
	check("server.network_request(" in code, "intents go through ServerMain.network_request()")
	check("server.world_nodes(" in code, "shared node state comes from ServerMain.world_nodes()")
	check("server.network_move(" in code, "movement inputs go through ServerMain.network_move()")
	code = code.replace("server.network_request(", "").replace("server.network_move(", "").replace("server.world_nodes(", "")
	for word in ["GameSession", "session", "request(", "SplitSaveStore", "store", "WorldAdapter", "handle_intent", "FileAccess", "DirAccess"]:
		check(not word in code, "server_net.gd references %s" % word)
	return true


func test_b07_client_stop_request_is_create_only() -> bool:
	# Both paths: the GDScript fallback and (where the helper is built) native stopctl.
	var modes := ["fallback"]
	if NativeStop.available():
		modes.append("native")
	else:
		print("    note: native stopctl not built here; B07 covers the fallback only")
	for m in modes:
		OS.set_environment("AFTERMATH_STOP_MODE", m)
		_b07_once(m)
	OS.set_environment("AFTERMATH_STOP_MODE", "")
	return true


## The stop request has a fixed path under user://. For these tests user:// itself is moved
## into a new folder under test_saves, so the real saves of whoever runs them are never
## touched. False (and nothing may be written) if that did not work.
func _own_user_dir() -> bool:
	var real := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var base := OS.get_data_dir().replace("\\", "/").trim_suffix("/") + "/"
	var mine := "%s/test_saves/user_%d_%d" % [real, Time.get_ticks_usec(), randi()]
	if real.begins_with(base):
		ProjectSettings.set_setting("application/config/use_custom_user_dir", true)
		ProjectSettings.set_setting("application/config/custom_user_dir_name", mine.trim_prefix(base))
	var ok := ClientStopRequest.world_dir().begins_with(mine + "/")
	check(ok, "the test must not use the real save folder: %s" % ClientStopRequest.world_dir())
	return ok


func _real_user_dir() -> void:
	ProjectSettings.set_setting("application/config/use_custom_user_dir", false)
	ProjectSettings.set_setting("application/config/custom_user_dir_name", "")


func _b07_once(mode: String) -> void:
	if _own_user_dir():
		_b07_in_own_dir(mode)
	_real_user_dir()
	StoreAuthority._set_role_for_tests("server")


## A link at `at` to `target`. Windows may not allow that (needs developer mode): noted there.
func _link(target: String, at: String) -> bool:
	var ok := DirAccess.open(at.get_base_dir()).create_link(target, at) == OK
	if not ok and OS.get_name() == "Windows":
		print("    note: links are not allowed for this Windows user; B07 link cases skipped")
	else:
		check(ok, "link created")
	return ok


func _b07_in_own_dir(mode: String) -> void:
	# Runs in this test process (role switched to client and restored by the caller).
	StoreAuthority._set_role_for_tests("client")
	var path := ClientStopRequest.stop_path()
	var parent := path.get_base_dir()
	# a world folder with its marker (the native helper only acts next to a real world)
	DirAccess.make_dir_recursive_absolute(ClientStopRequest.world_dir())
	var wf := FileAccess.open(ClientStopRequest.world_dir().path_join("world.json"), FileAccess.WRITE)
	wf.store_string("{}")
	wf.close()
	check_eq(path, ClientStopRequest.world_dir() + ".stop", "path is the world folder + .stop")
	check(not "user://saves/slot_1".trim_prefix("user://") in path, "never the owner's G2 slot")
	var a := ClientStopRequest.request_stop()
	check(a["created"] and DirAccess.dir_exists_absolute(path), "[%s] created an empty directory: %s" % [mode, str(a)])
	check_eq(a.get("via"), mode, "[%s] the request went through:" % mode)
	var b := ClientStopRequest.request_stop()
	check(not b["created"] and b["reason"] == "Exists", "repeated request: no write, Exists")
	DirAccess.remove_absolute(path)
	# a pre-existing FILE is never overwritten or truncated
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("someone else's bytes")
	f.close()
	var c := ClientStopRequest.request_stop()
	check(not c["created"] and c["reason"] == "Exists", str(c))
	check_eq(FileAccess.get_file_as_string(path), "someone else's bytes", "file untouched:")
	DirAccess.remove_absolute(path)
	# a symlink at the stop path is never followed (target is not created/changed)
	var target := parent.path_join("b07_target")
	if not _link(target, path):
		return
	var d := ClientStopRequest.request_stop()
	check(not d["created"] and d["reason"] == "Exists", "symlink: %s" % str(d))
	check(not DirAccess.dir_exists_absolute(target) and not FileAccess.file_exists(target), "link target not created")
	DirAccess.remove_absolute(path)
	# a parent folder replaced by a symlink is refused
	var real_parent := parent + "_real"
	check_eq(DirAccess.rename_absolute(parent, real_parent), OK, "parent moved:")
	if _link(real_parent, parent):
		var e := ClientStopRequest.request_stop()
		check(not e["created"] and e["reason"] == "ParentIsLink", "symlinked parent: %s" % str(e))
		check(not DirAccess.dir_exists_absolute(real_parent.path_join(path.get_file())), "nothing created through the link")


func test_b08_network_gate_allows_only_approved_intents_from_joined_players() -> bool:
	var h := {"kind": "harvest", "node_id": "oak_1"}
	check_eq(ServerMain.network_gate(h, true, false), "", "a joined player's harvest passes the gate")
	check_eq(ServerMain.network_gate(h, true, true), "ShuttingDown")
	check_eq(ServerMain.network_gate(h, false, false), "WrongSession", "not joined:")
	check_eq(ServerMain.network_gate({"kind": "take_tool"}, true, false), "", "take_tool (starter axe) passes the gate")
	for k in ["craft", "place", "dismantle", "move", "teleport", "drop", "give", "sell"]:
		check_eq(ServerMain.network_gate({"kind": k}, true, false), "NotAvailable", "%s:" % k)
	for bad in [null, 5, "harvest", [], {"kind": 3}, {}]:
		check_eq(ServerMain.network_gate(bad, true, false), "BadIntent", "%s:" % str(bad))
	check_eq(ServerMain.NETWORK_INTENTS, ["harvest", "take_tool"], "exactly the approved network intents:")
	return true


func test_b09_no_setting_leaves_a_server_without_an_end() -> bool:
	# the launcher: whatever idle value it is given, the child gets a bounded one
	for v in [0.0, -5.0, NAN, INF, -INF, 1e12, 0.001, 60.0, 600.0]:
		var b := LocalPlay.bounded_idle(v)
		check(b >= LocalPlay.IDLE_MIN and b <= LocalPlay.IDLE_MAX, "idle %s -> %s" % [str(v), str(b)])
	check(LocalPlay.IDLE_MAX <= ServerMain.MAX_OWN_END, "the server accepts every launcher value as an end")
	# the server without stop control: only a bounded own end lets it start
	for c in [["--idle-stop-seconds", "60", true, true], ["--idle-stop-seconds", "60", false, false],
			["--idle-stop-seconds", "0", true, false], ["--idle-stop-seconds", "-1", true, false],
			["--idle-stop-seconds", "999999999", true, false], ["--run-seconds", "5", false, true],
			["--run-seconds", "0", true, false], ["--run-seconds", "999999999", true, false], ["--world", "/x", true, false]]:
		var args := PackedStringArray([c[0], c[1]])
		if c[2]:
			args.append_array(["--port", "25000"])
		check_eq(ServerMain.has_bounded_end(ServerMain.parse_args(args)), c[3], "%s:" % str(c))
	return true


func test_b10_a_refusal_that_will_not_change_is_told_at_once() -> bool:
	if not _own_user_dir():
		_real_user_dir()
		return true
	StoreAuthority._set_role_for_tests("client")
	for c in [["ProfileUnreadable", "damaged"], ["BadKey", "key"], ["Version", "version"], ["WorldFull", "most players"],
			["NameInUse", "name"], ["BadName", "name"]]:
		var lp := _launcher()
		var said := []
		lp.status.connect(func(t: String) -> void: said.append(t))
		lp._on_refused({"type": "refuse", "reason": c[0], "server_pid": 77})
		check(lp._phase in ["stopping", "failed"], "%s: stops trying (%s)" % [c[0], lp._phase])
		check(said.size() >= 1 and said.all(func(t: String) -> bool: return c[1] in t and not "too long" in t), "%s: %s" % [c[0], str(said)])
		if lp._phase == "failed":
			check_eq(lp._exit_code, 9, "%s exit code:" % c[0])
		lp.free()
	# temporary ones: keep trying, and if the time runs out say what we waited for
	for reason in ["SaveFailed", "ProfileBusy", "WorldBusy", "AlreadyConnected", "ShuttingDown", "HelloTimeout"]:
		var lp := _launcher()
		var said := []
		lp.status.connect(func(t: String) -> void: said.append(t))
		lp._on_refused({"type": "refuse", "reason": reason, "server_pid": 77})
		check(lp._phase == "starting" and said.is_empty(), "%s: keeps waiting" % reason)
		lp._why = "timeout"
		lp._end(11)
		check(said.size() == 1 and ("too long" in said[0]) == (not LocalPlay.WAITED_FOR.has(reason)), "%s, time ran out: %s" % [reason, str(said)])
		lp.free()
	# another server on our port says nothing about us
	for m in [{"reason": "ProfileUnreadable", "server_pid": 78}, {"reason": "ProfileUnreadable"}]:
		var lp := _launcher()
		lp._on_refused(m)
		check(lp._phase == "starting" and (lp._retry_in == INF) == m.has("server_pid"), "not our server: %s" % str(m))
		lp.free()
	_real_user_dir()
	_restore()
	return true


func _launcher() -> LocalPlay:
	var lp := LocalPlay.new()
	lp.show_status = true
	lp._pid = 77
	return lp
