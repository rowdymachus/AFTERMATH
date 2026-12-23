extends UnitTest
## Several players in one world (G3.1): separate packs, claims, ledgers and positions, one
## shared tree, one commit per change. ServerMain runs here without a network or a process
## of its own; tests/net_multi.py does the same with real processes.

const KEY_A := "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
const KEY_B := "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"


func _dir() -> String:
	return ProjectSettings.globalize_path("user://test_saves/pl_%d_%d" % [Time.get_ticks_usec(), randi()])


func _server(d: String, tool := "axe_basic", at := Vector3(4.5, 0, 0)) -> ServerMain:
	var s := ServerMain.new()
	s.store = SplitSaveStore.new(d)
	check(s.store.acquire_lock("t", 1)["ok"], "lock")
	var l := s.store.load_save(1)
	check(l["ok"], "load: %s" % l["reason"])
	s.session = GameSession.new(l["data"])
	RequestLedger.sanitize(s.session.save)
	s._world = SplitSaveStore.split(s.session.save, "local")["world"]
	s._register_world(s.session)
	s._give_tool = tool
	s._start_pos = at
	return s


func _close(s: ServerMain) -> void:
	s.store.release_lock()
	s.free()


func _wood(s: ServerMain, id: String) -> int:
	return InventoryRules.count(s._players[id]["session"].save["inventory"], "wood")


func _chop(s: ServerMain, g: Dictionary, n: int) -> Dictionary:
	s._players[g["player"]]["session"]._last_harvest_at = -INF
	return s.network_request(g["player"], {"kind": "harvest", "node_id": "oak_1", "rid": "%d:%d" % [g["epoch"], n]})


func _on_disk(d: String, id: String) -> Dictionary:
	var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(d.path_join("player_%s.json" % id)))
	return j if typeof(j) == TYPE_DICTIONARY else {}


func test_p01_two_players_share_the_tree_but_not_the_pack() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	var b := s.greet("bob", KEY_B, ["ann"])
	check(a["ok"] and b["ok"] and a["player"] != b["player"], "both joined as different players: %s %s" % [str(a), str(b)])
	check(_chop(s, a, 1)["remaining"] == 3 and _chop(s, b, 1)["remaining"] == 2 and _chop(s, a, 2)["remaining"] == 1, "one shared tree counts down")
	check_eq([_wood(s, a["player"]), _wood(s, b["player"])], [4, 2], "each keeps their own wood:")
	check(_chop(s, b, 2)["ok"] and _chop(s, a, 3)["reason"] == "Depleted" and _chop(s, b, 3)["reason"] == "Depleted", "the last unit goes to one player only")
	check_eq(s.world_nodes(), {"oak_1": 0})
	var ids := [a["player"], b["player"]]
	_close(s)
	s = _server(d)                                        # restart: everything from disk
	a = s.greet("ann", KEY_A, [])
	b = s.greet("bob renamed", KEY_B, [])
	check_eq([a["player"], b["player"]], ids, "the key, not the name, is the player:")
	check_eq([_wood(s, a["player"]), _wood(s, b["player"]), s.world_nodes()["oak_1"]], [4, 4, 0], "after a restart:")
	_close(s)
	return true


func test_p02_request_ids_claims_and_positions_are_per_player() -> bool:
	var s := _server(_dir(), "", HeartlandLayout.RACK_POS + Vector3(1.5, 0, 0))
	var a := s.greet("ann", KEY_A, [])
	var b := s.greet("bob", KEY_B, [])
	var take := func(g: Dictionary, n: int) -> Dictionary:
		return s.network_request(g["player"], {"kind": "take_tool", "giver_id": "rack_1", "rid": "%d:%d" % [g["epoch"], n]})
	check(take.call(a, 1)["ok"], "ann takes her axe")
	var rb: Dictionary = take.call(b, 1)
	check(rb["ok"] and not rb.get("replayed", false), "bob's equal request id is his own request, not a replay of ann's: %s" % str(rb))
	check(take.call(a, 1).get("replayed", false), "ann's retry is a replay")
	check(take.call(a, 2)["reason"] == "AlreadyClaimed" and take.call(b, 2)["reason"] == "AlreadyClaimed", "one axe each")
	s._players[a["player"]]["motion"]["last"] -= 1.0
	check(s.network_move(a["player"], {"n": 1, "dir": Vector2(1, 0), "ms": 100})["ok"], "ann walks")
	var ann_at: Vector3 = s._players[a["player"]]["motion"]["pos"]
	check(ann_at != s._start_pos and s._players[b["player"]]["motion"]["pos"] == s._start_pos, "bob does not move with her")
	s._players[b["player"]]["motion"]["last"] -= 1.0
	check(s.network_move(b["player"], {"n": 1, "dir": Vector2(0, 1), "ms": 100})["ok"], "bob walks")
	check(s._players[a["player"]]["motion"]["pos"] == ann_at and s._players[b["player"]]["motion"]["pos"] != s._start_pos, "ann does not move with him")
	check_eq(s.network_move("k" + "0".repeat(32), {"n": 1, "dir": Vector2(1, 0), "ms": 100})["reason"], "WrongSession", "an unknown player:")
	s.peer_left(a["player"])
	check_eq(take.call(a, 3)["reason"], "WrongSession", "a player who left:")
	check(s.snapshot_for(a["player"]).is_empty(), "and gets no snapshot")
	_close(s)
	return true


func test_p03_joining_rules() -> bool:
	var s := _server(_dir())
	var a := s.greet("ann", KEY_A, [])
	check_eq(s.greet("ann2", KEY_A, ["ann"])["reason"], "AlreadyConnected", "same key twice:")
	check_eq(s.greet("ann", KEY_B, ["ann"])["reason"], "NameInUse", "same name, other key:")
	s.peer_left(a["player"])
	var again := s.greet("ann", KEY_A, [])
	check(again["ok"] and again["epoch"] == a["epoch"] + 1, "rejoin: same player, next epoch")
	for i in ServerMain.MAX_PROFILES - 1:
		check(s.greet("p%d" % i, "%032x" % (i + 1), [])["ok"], "player %d" % i)
	check_eq(s.greet("late", "f".repeat(32), [])["reason"], "WorldFull", "one too many:")
	check_eq(s.store.player_ids().size(), ServerMain.MAX_PROFILES, "no file for the refused one:")
	_close(s)
	return true


func test_p04_the_old_pack_is_handed_out_exactly_once() -> bool:
	var d := _dir()
	var old := SplitSaveStore.new(d)
	old.acquire_lock("old", 1)
	var c: Dictionary = old.load_save(1)["data"]
	InventoryRules.add(c["inventory"], "axe_basic", 1)
	InventoryRules.add(c["inventory"], "wood", 6)
	GameSession.normalize_claims(c)
	RequestLedger.issue_epoch(c)
	RequestLedger.record(c, "1:1", {"ok": true, "reason": ""}, 1)
	check(old.save(c, 1)["ok"], "old single-player save")
	old.release_lock()
	var before := FileAccess.get_file_as_bytes(d.path_join("player_local.json"))
	var s := _server(d, "", HeartlandLayout.RACK_POS + Vector3(1.5, 0, 0))
	var a := s.greet("ann", KEY_A, [])
	var b := s.greet("bob", KEY_B, [])
	check_eq([_wood(s, a["player"]), _wood(s, b["player"])], [6, 0], "first joiner gets it, the second starts empty:")
	check(a["epoch"] == 2 and s.network_request(a["player"], {"kind": "take_tool", "giver_id": "rack_1", "rid": "1:1"}).get("replayed", false), "request history came along")
	check_eq(s.network_request(a["player"], {"kind": "take_tool", "giver_id": "rack_1", "rid": "2:1"})["reason"], "AlreadyClaimed", "and the axe claim:")
	_close(s)
	s = _server(d, "")
	check(s.greet("cat", "c".repeat(32), [])["ok"] and _wood(s, SplitSaveStore.id_from_key("c".repeat(32))) == 0, "not again after a restart")
	s.greet("ann", KEY_A, [])
	check_eq(_wood(s, a["player"]), 6, "ann still has it:")
	_close(s)
	check(FileAccess.get_file_as_bytes(d.path_join("player_local.json")) == before, "player_local.json is byte-identical (the backup)")
	return true


func test_p05_a_crash_at_any_step_never_splits_tree_and_wood() -> bool:
	for step in ["journal", "world", "player"]:
		for adopt in [false, true]:
			var d := _dir()
			if adopt:
				var o := SplitSaveStore.new(d)
				o.acquire_lock("old", 1)
				var c: Dictionary = o.load_save(1)["data"]
				InventoryRules.add(c["inventory"], "wood", 6)
				o.save(c, 1)
				o.release_lock()
			var s := _server(d)
			var a := s.greet("ann", KEY_A, [])
			var b := s.greet("bob", KEY_B, [])
			var base := 6 if adopt else 0
			check(_chop(s, b, 1)["ok"], "bob chops first")
			s.store.crash_after = step
			var r := _chop(s, a, 1)
			check(r["ok"] and r["saved"] == false, "%s: the save died" % step)
			s.free()                                      # no release: the process is gone
			var st := SplitSaveStore.new(d)
			st.is_alive = func(_pid: int) -> bool: return false
			check(st.acquire_lock("next", 2)["ok"] and st.load_save(2)["ok"], "%s: next server opens it" % step)
			st.release_lock()
			s = _server(d)
			a = s.greet("ann", KEY_A, [])
			b = s.greet("bob", KEY_B, [])
			var total := _wood(s, a["player"]) + _wood(s, b["player"]) - base
			check_eq(total, 2 * (4 - int(s.world_nodes()["oak_1"])), "%s adopt=%s: wood matches the tree:" % [step, adopt])
			check_eq([_wood(s, a["player"]) - base, _wood(s, b["player"])], [2, 2], "%s adopt=%s: both packs:" % [step, adopt])
			check(_chop(s, a, 9)["ok"], "and play goes on")
			_close(s)
	return true


func test_p06_a_failed_save_goes_out_with_the_next_players_save() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	var b := s.greet("bob", KEY_B, [])
	var real := s.store.token
	s.store.token = "lost"                                # this save is refused
	check(_chop(s, a, 1)["saved"] == false, "ann's save failed")
	s.store.token = real
	check(_chop(s, b, 1)["saved"], "bob's save works")
	check_eq(InventoryRules.count(_on_disk(d, a["player"])["inventory"], "wood"), 2, "ann's wood is on disk with the same tree state:")
	_close(s)
	return true


func test_p07_a_damaged_profile_is_refused_and_kept() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	_chop(s, a, 1)
	_close(s)
	var path := d.path_join("player_%s.json" % a["player"])
	for p in [path, path + ".bak"]:
		var f := FileAccess.open(p, FileAccess.WRITE)
		f.store_string("{ not json")
		f.close()
	s = _server(d)
	check_eq(s.greet("ann", KEY_A, [])["reason"], "ProfileUnreadable", "damaged:")
	check(s.greet("bob", KEY_B, [])["ok"], "others can still play")
	for p in [path, path + ".bak"]:
		check_eq(FileAccess.get_file_as_string(p), "{ not json", "damaged file untouched:")
	var files := DirAccess.get_files_at(d).size()
	OS.delay_msec(1100)                                   # copies are named by the second
	for i in 5:
		check_eq(s.greet("ann", KEY_A, [])["reason"], "ProfileUnreadable", "retry:")
	check_eq(DirAccess.get_files_at(d).size(), files, "retries do not pile up copies:")
	check(not s._players.has(a["player"]), "no empty replacement in memory")
	# a file that belongs to someone else (renamed by hand) is not accepted either
	DirAccess.copy_absolute(d.path_join("player_%s.json" % SplitSaveStore.id_from_key(KEY_B)), d.path_join("player_%s.json" % SplitSaveStore.id_from_key("d".repeat(32))))
	check_eq(s.greet("dan", "d".repeat(32), [])["reason"], "ProfileUnreadable", "another player's file:")
	_close(s)
	# profiles without a world file: never start a new world under them
	DirAccess.remove_absolute(d.path_join("world.json"))
	DirAccess.remove_absolute(d.path_join("world.json.bak"))
	DirAccess.remove_absolute(d.path_join("player_local.json"))
	DirAccess.remove_absolute(d.path_join("player_local.json.bak"))
	var st := SplitSaveStore.new(d)
	st.acquire_lock("t", 1)
	check(not st.load_save(1)["ok"], "players but no world: refused")
	st.release_lock()
	return true


func test_p08_player_ids() -> bool:
	var id := SplitSaveStore.id_from_key(KEY_A)
	check(SplitSaveStore.valid_player_id(id) and not KEY_A in id, "hash, not the key: %s" % id)
	for bad in ["", "k", "../x", "k" + "g".repeat(32), "k" + "A".repeat(32), id + "/..", id + "0", "Local", null, 5]:
		check(not SplitSaveStore.valid_player_id(bad), "refused: %s" % str(bad))
	return true


func test_p09_dev_identity_file() -> bool:
	var p := "user://test_saves/id_%d.key" % randi()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://test_saves"))
	var a := DevIdentity.load_or_create(p)
	check(a["ok"] and a["key"].length() == 32 and Protocol._valid_key(a["key"]), "created")
	check_eq(DevIdentity.load_or_create(p)["key"], a["key"], "stable:")
	for bad in ["", "short", "Z".repeat(32), a["key"] + "00"]:
		var f := FileAccess.open(p, FileAccess.WRITE)
		f.store_string(bad)
		f.close()
		check(not DevIdentity.load_or_create(p)["ok"] and FileAccess.get_file_as_string(p) == bad, "damaged file refused and left alone: '%s'" % bad)
	return true
