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
	var files: Array = ["res://scripts/client/client_main.gd"]
	for f in DirAccess.get_files_at("res://scripts/net"):
		if f.begins_with("client") and f.ends_with(".gd"):
			files.append("res://scripts/net/" + f)
	for path in files:
		var text := FileAccess.get_file_as_string(path)
		check(text.length() > 0, "%s readable" % path)
		# ignore comment lines: the rule is about code
		var code := ""
		for line in text.split("\n"):
			if not line.strip_edges().begins_with("#"):
				code += line + "\n"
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
	# Hello/welcome step: the server adapter answers intents and moves itself
	# (NotAvailable). It must not hold or call the session, the store or request().
	var code := ""
	for line in FileAccess.get_file_as_string("res://scripts/net/server_net.gd").split("\n"):
		if not line.strip_edges().begins_with("#"):
			code += line + "\n"
	for word in ["GameSession", "session", "request(", "SplitSaveStore", "store", "WorldAdapter", "handle_intent", "FileAccess", "DirAccess"]:
		check(not word in code, "server_net.gd references %s" % word)
	check("server.greet(" in code, "hello goes through ServerMain.greet()")
	return true
