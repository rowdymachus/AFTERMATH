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
	s._open_session(l["data"])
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


# ---- hardening round 2026-12-25 (findings of the review agents)

## Makes one player's file impossible to replace (a folder with content sits in its place)
## the way a disk problem would. Works for root too.
func _block(d: String, id: String) -> void:
	DirAccess.make_dir_recursive_absolute(d.path_join("player_%s.json.tmp/x" % id))


func _unblock(d: String, id: String) -> void:
	DirAccess.remove_absolute(d.path_join("player_%s.json.tmp/x" % id))
	DirAccess.remove_absolute(d.path_join("player_%s.json.tmp" % id))


func test_p10_a_half_done_save_is_finished_before_its_journal_goes() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	_block(d, a["player"])
	var r := _chop(s, a, 1)
	check(r["ok"] and r["saved"] == false, "the save stops half way and the reply says so: %s" % str(r))
	check(FileAccess.file_exists(d.path_join("journal.json")), "its journal stays")
	_unblock(d, a["player"])
	# at the moment the old journal is replaced, the files must already be whole
	var seen := []
	s.store.before_journal_swap = func() -> void: seen.append(InventoryRules.count(_on_disk(d, a["player"])["inventory"], "wood"))
	check(_chop(s, a, 2)["saved"], "the next save works")
	check_eq(seen, [2], "wood on disk when the old journal is dropped:")
	check_eq(InventoryRules.count(_on_disk(d, a["player"])["inventory"], "wood"), 4)
	_close(s)
	return true


func test_p11_a_failed_save_does_not_lock_out_the_next_player() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	_block(d, a["player"])
	_chop(s, a, 1)
	s.peer_left(a["player"])
	check_eq(s.greet("bob", KEY_B, [])["reason"], "SaveFailed", "still broken:")
	_unblock(d, a["player"])
	check(s.greet("bob", KEY_B, [])["ok"], "bob joins as soon as saving works again")
	check_eq(InventoryRules.count(_on_disk(d, a["player"])["inventory"], "wood"), 2, "and ann's wood is on disk:")
	_close(s)
	return true


func test_p12_a_profile_that_does_not_fit_stops_only_its_player() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	var b := s.greet("bob", KEY_B, ["ann"])
	_close(s)
	var entry := {"field": "inventory[0]", "value": 1, "reason": "test", "at": 1}
	var doc := _on_disk(d, b["player"])
	for i in SaveSchema.MAX_QUARANTINE_ENTRIES:
		doc["quarantine"].append(entry)
	var f := FileAccess.open(d.path_join("player_%s.json" % b["player"]), FileAccess.WRITE)
	f.store_string(JSON.stringify(doc))
	f.close()
	s = _server(d)
	s._world["quarantine"].append({"field": "resources.x", "value": 1, "reason": "test", "at": 1})
	a = s.greet("ann", KEY_A, [])
	check(a["ok"], "ann joins")
	check_eq(s.greet("bob", KEY_B, ["ann"])["reason"], "ProfileUnreadable", "bob is refused:")
	check(_chop(s, a, 1).get("saved") == true, "ann still plays and saves")
	_close(s)
	return true


func test_p13_an_old_world_backup_does_not_hand_the_old_pack_out_twice() -> bool:
	var d := _dir()
	var s := _server(d)
	InventoryRules.add(s.session.save["inventory"], "plank", 7)
	s.session.dirty = true
	check(s._save_changes()["ok"])
	var before := FileAccess.get_file_as_string(d.path_join("world.json"))
	var a := s.greet("ann", KEY_A, [])
	check_eq(InventoryRules.count(s._players[a["player"]]["session"].save["inventory"], "plank"), 7, "ann takes over the old pack:")
	_close(s)
	var f := FileAccess.open(d.path_join("world.json"), FileAccess.WRITE)
	f.store_string(before)
	f.close()
	s = _server(d)
	var b := s.greet("bob", KEY_B, [])
	check(b["ok"], "bob joins")
	check_eq(InventoryRules.count(s._players[b["player"]]["session"].save["inventory"], "plank"), 0, "bob does not get it again:")
	_close(s)
	return true


func test_p14_deletes_that_fail_do_not_block_saving() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	# the record goes, the folder does not: the worst case (an empty mutex blocks every start)
	s.store.remove_op = func(p: String) -> Error:
		return ERR_FILE_CANT_WRITE if p.ends_with("world.commit") else DirAccess.remove_absolute(p)
	check(_chop(s, a, 1)["ok"], "chop while every delete fails")
	check(FileAccess.file_exists(d.path_join("world.commit/by.json")), "the mutex kept its record (never an empty folder)")
	s.store.remove_op = DirAccess.remove_absolute
	check(_chop(s, a, 2)["saved"], "the same server saves again")
	check(not DirAccess.dir_exists_absolute(d.path_join("world.commit")), "and cleans up")
	# a file that is busy only for a moment is simply tried again
	var fails := [3]
	s.store.remove_op = func(p: String) -> Error:
		if fails[0] > 0:
			fails[0] -= 1
			return ERR_FILE_CANT_WRITE
		return DirAccess.remove_absolute(p)
	check(_chop(s, a, 3)["saved"] and not DirAccess.dir_exists_absolute(d.path_join("world.commit")), "short hiccup")
	_close(s)
	return true


func test_p15_one_bad_heartbeat_is_not_a_lost_lock() -> bool:
	var d := _dir()
	var s := _server(d)
	var owner := d.path_join("world.lock/owner.json")
	var good := FileAccess.get_file_as_string(owner)
	var put := func(text: String) -> void:
		var f := FileAccess.open(owner, FileAccess.WRITE)
		f.store_string(text)
		f.close()
	put.call("")
	check_eq(s.store.heartbeat_state(5), "retry", "unreadable for a moment:")
	put.call(good)
	check_eq(s.store.heartbeat_state(6), "ok")
	var other: Dictionary = JSON.parse_string(good)
	other["token"] = "someone else"
	put.call(JSON.stringify(other))
	check_eq(s.store.heartbeat_state(7), "lost", "someone else's lock:")
	DirAccess.remove_absolute(owner)
	check_eq(s.store.heartbeat_state(8), "lost", "record gone:")
	s.free()
	return true


func test_p16_a_crash_before_the_save_mutex_is_signed_does_not_lock_the_world() -> bool:
	for content in [null, "", "{half"]:
		var d := _dir()
		var s := _server(d)
		check(s.greet("ann", KEY_A, [])["ok"])
		_close(s)
		DirAccess.make_dir_absolute(d.path_join("world.commit"))
		if content != null:
			var f := FileAccess.open(d.path_join("world.commit/by.json"), FileAccess.WRITE)
			f.store_string(content)
			f.close()
		s = _server(d)
		var g := s.greet("ann", KEY_A, [])
		if content == "{half":
			check_eq(g["reason"], "SaveFailed", "a damaged record is never guessed at:")
		else:
			check(g["ok"] and _chop(s, g, 1).get("saved") == true, "joins and saves after an unsigned mutex (%s): %s" % [str(content), str(g)])
		_close(s)
	return true


func test_p17_a_folder_in_place_of_a_profile_stops_only_its_player() -> bool:
	for end in [".json", ".json.bak", ".json.tmp"]:
		var d := _dir()
		var s := _server(d)
		var a := SplitSaveStore.id_from_key(KEY_A)
		DirAccess.make_dir_recursive_absolute(d.path_join("player_%s%s/x" % [a, end]))
		check_eq(s.greet("ann", KEY_A, [])["reason"], "ProfileUnreadable", "ann %s:" % end)
		var b := s.greet("bob", KEY_B, [])
		check(b["ok"] and _chop(s, b, 1).get("saved") == true, "bob plays and saves (%s)" % end)
		_close(s)
	return true


func test_p18_the_old_pack_file_is_never_rewritten() -> bool:
	var d := _dir()
	var s := _server(d)
	InventoryRules.add(s.session.save["inventory"], "axe_basic", 1)   # an axe without a recorded claim
	s.session.dirty = true
	check(s._save_changes()["ok"])
	_close(s)
	var before := FileAccess.get_file_as_bytes(d.path_join("player_local.json"))
	s = _server(d)
	var a := s.greet("ann", KEY_A, [])
	check(a["ok"] and _chop(s, a, 1).get("saved") == true, "ann takes it over and plays")
	check(FileAccess.get_file_as_bytes(d.path_join("player_local.json")) == before, "player_local.json byte-identical")
	check(s._players[a["player"]]["session"].save[GameSession.CLAIMS].size() == 1, "her own claim is recorded")
	_close(s)
	return true


func test_p19_the_client_is_told_when_a_change_is_not_saved() -> bool:
	var n := NetScene.new()
	var said := []
	n.message.connect(func(t: String) -> void: said.append(t))
	for saved in [true, false]:
		n._in_flight[1] = {"kind": "harvest", "node_id": "oak_1"}
		n._on_result({"seq": 1, "ok": true, "quantity": 2, "remaining": 1, "saved": saved})
	check(said.size() == 2 and not said[0].contains("NOT SAVED") and said[1].contains("NOT SAVED"), str(said))
	n.free()
	return true


# ---- leftover journals, files in use, the heartbeat (review 2026-12-25)

func _beat(s: ServerMain) -> void:
	s._stop_file = s.store.dir_path + ".stop"
	s._process(SplitSaveStore.LOCK_HEARTBEAT_SECONDS + 0.1)


func _keep_journal(p: String) -> Error:
	return ERR_FILE_CANT_WRITE if p.ends_with("journal.json") else DirAccess.remove_absolute(p)


func test_p20_a_journal_that_could_not_be_deleted_does_not_keep_players_out() -> bool:
	for by_heartbeat in [false, true]:
		var d := _dir()
		var journal := d.path_join("journal.json")
		var s := _server(d)
		var a := s.greet("ann", KEY_A, [])
		s.store.remove_op = _keep_journal
		check(_chop(s, a, 1)["saved"] and FileAccess.file_exists(journal), "a good save, its journal is in use")
		check_eq(s.greet("bob", KEY_B, ["ann"])["reason"], "SaveFailed", "while it is in use, bob may try again later:")
		check(FileAccess.file_exists(journal), "still there")
		s.store.remove_op = DirAccess.remove_absolute
		if by_heartbeat:
			_beat(s)
			check(not FileAccess.file_exists(journal), "the heartbeat clears it")
		check(s.greet("bob", KEY_B, ["ann"])["ok"], "bob joins once it is free (heartbeat=%s)" % by_heartbeat)
		check(not FileAccess.file_exists(journal), "gone")
		check_eq(InventoryRules.count(_on_disk(d, a["player"])["inventory"], "wood"), 2, "ann's wood:")
		_close(s)
	return true


func test_p21_the_same_after_a_replay_at_the_start() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	s.store.crash_after = "world"
	_chop(s, a, 1)
	s.free()
	s = ServerMain.new()
	s.store = SplitSaveStore.new(d)
	s.store.is_alive = func(_pid: int) -> bool: return false
	check(s.store.acquire_lock("next", 2)["ok"])
	s.store.remove_op = _keep_journal
	var l := s.store.load_save(2)
	check(l["ok"] and FileAccess.file_exists(d.path_join("journal.json")), "replayed, but the journal cannot be deleted: %s" % l["reason"])
	s._open_session(l["data"])
	s._world = SplitSaveStore.split(s.session.save, "local")["world"]
	s._register_world(s.session)
	s.store.remove_op = DirAccess.remove_absolute
	a = s.greet("ann", KEY_A, [])
	check(a["ok"], "ann joins: %s" % str(a))
	check_eq([_wood(s, a["player"]), s.world_nodes()["oak_1"]] if a["ok"] else [], [2, 3], "wood and tree:")
	_close(s)
	return true


func test_p22_a_journal_is_never_dropped_before_its_files_are_whole() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	_block(d, a["player"])
	check(_chop(s, a, 1)["saved"] == false, "stopped half way")
	for i in 2:
		check(s.store.finish_journal(3) != "", "cannot be finished yet")
		_beat(s)
		check(FileAccess.file_exists(d.path_join("journal.json")), "so it stays")
	_unblock(d, a["player"])
	check_eq(s.store.finish_journal(4), "", "finished:")
	check(not FileAccess.file_exists(d.path_join("journal.json")) and not DirAccess.dir_exists_absolute(d.path_join("world.commit")), "cleared, mutex too")
	check_eq(InventoryRules.count(_on_disk(d, a["player"])["inventory"], "wood"), 2, "with its files written:")
	_close(s)
	return true


func test_p23_a_profile_in_use_is_refused_only_for_now() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	_chop(s, a, 1)
	_chop(s, a, 2)
	_close(s)
	s = _server(d)
	LocalSaveBackend.is_held = func(path: String) -> bool: return path.get_file() == "player_%s.json" % a["player"]
	check_eq(s.greet("ann", KEY_A, [])["reason"], "ProfileBusy", "in use:")
	check(s.greet("bob", KEY_B, [])["ok"], "others can join")
	LocalSaveBackend.is_held = Callable()
	a = s.greet("ann", KEY_A, [])
	check(a["ok"], "ann joins once it is free: %s" % str(a))
	check_eq([_wood(s, a["player"]), s.world_nodes()["oak_1"]] if a["ok"] else [], [4, 2], "with everything, not the older backup:")
	_close(s)
	return true


func test_p24_a_failed_save_is_retried_by_the_heartbeat_alone() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	_block(d, a["player"])
	check(_chop(s, a, 1)["saved"] == false, "the save fails")
	_beat(s)
	check(s._save_pending and InventoryRules.count(_on_disk(d, a["player"])["inventory"], "wood") == 0, "still blocked: kept for the next heartbeat")
	_unblock(d, a["player"])
	_beat(s)
	check(not s._save_pending and not s._unsaved(), "saved without any player doing anything")
	check_eq(InventoryRules.count(_on_disk(d, a["player"])["inventory"], "wood"), 2, "ann's wood on disk:")
	check(not FileAccess.file_exists(d.path_join("journal.json")), "no journal left")
	_close(s)
	return true


func test_p25_a_damaged_old_pack_does_not_close_the_world_after_adoption() -> bool:
	var d := _dir()
	var s := _server(d)
	InventoryRules.add(s.session.save["inventory"], "plank", 7)
	s.session.dirty = true
	check(s._save_changes()["ok"])
	var a := s.greet("ann", KEY_A, [])
	_close(s)
	for n in ["player_local.json", "player_local.json.bak"]:
		var f := FileAccess.open(d.path_join(n), FileAccess.WRITE)
		f.store_string("{ bad")
		f.close()
	s = _server(d)
	a = s.greet("ann", KEY_A, [])
	var b := s.greet("bob", KEY_B, ["ann"])
	check(a["ok"] and b["ok"], "both play")
	for g in [[a, 7], [b, 0]]:
		check_eq(InventoryRules.count(s._players[g[0]["player"]]["session"].save["inventory"], "plank"), g[1], "planks:")
	check_eq(FileAccess.get_file_as_string(d.path_join("player_local.json")), "{ bad", "the old file is left alone:")
	_close(s)
	return true


func test_p26_a_world_lock_in_use_is_not_a_damaged_profile() -> bool:
	var d := _dir()
	var s := _server(d)
	var a := s.greet("ann", KEY_A, [])
	_chop(s, a, 1)
	_close(s)
	s = _server(d)
	# an empty answer is what a record held by another program looks like (_read_json)
	var owner := d.path_join("world.lock/owner.json")
	var record := FileAccess.get_file_as_string(owner)
	var write := func(text: String) -> void:
		var f := FileAccess.open(owner, FileAccess.WRITE)
		f.store_string(text)
		f.close()
	write.call("")
	var profile := FileAccess.get_file_as_bytes(d.path_join("player_%s.json" % a["player"]))
	for i in 2:
		check_eq(s.greet("ann", KEY_A, [])["reason"], "WorldBusy", "while the lock record is in use:")
	check(not LocalPlay.REFUSED.has("WorldBusy") and "lock file" in LocalPlay.WAITED_FOR.get("WorldBusy", ""), "the launcher waits, and says what for")
	check(FileAccess.get_file_as_bytes(d.path_join("player_%s.json" % a["player"])) == profile, "her file is untouched")
	write.call(record)
	a = s.greet("ann", KEY_A, [])
	check(a["ok"], "ann joins on the next try, same server: %s" % str(a))
	check_eq([_wood(s, a["player"]), s.world_nodes()["oak_1"]] if a["ok"] else [], [2, 3], "with everything:")
	_close(s)
	return true


# ---- trees that grow back by the clock

## Serves the real loopback connection until everything on the way has arrived.
func _pump(net: ServerNet, clients: Array, got: Array, until: Callable) -> void:
	var end := Time.get_ticks_msec() + 3000
	var quiet := 0
	while quiet < 20 and Time.get_ticks_msec() < end:
		net._process(0.0)
		for i in clients.size():
			for e in clients[i].poll():
				if e["kind"] == "message":
					got[i].append(e["msg"])
		quiet = quiet + 1 if until.call() else 0
		OS.delay_msec(2)
	check(until.call(), "arrived in time: %s" % str(got))


func test_p27_a_tree_that_grew_back_is_told_once_to_every_joined_player() -> bool:
	var d := _dir()
	var s := _server(d)
	s._stop_file = d + ".stop"
	var net := ServerNet.new()
	net.server = s
	check_eq(net.open(0), "", "a free port:")
	s.net = net
	var clients := [ClientNet.new(), ClientNet.new(), ClientNet.new()]     # the third never says hello
	var got := [[], [], []]
	for c in clients:
		c.connect_to("127.0.0.1", net.host.get_local_port())
	_pump(net, clients, got, func() -> bool: return clients.all(func(c: ClientNet) -> bool: return c.connected))
	clients[0].send({"type": "hello", "name": "ann", "key": KEY_A})
	clients[1].send({"type": "hello", "name": "bob", "key": KEY_B})
	_pump(net, clients, got, func() -> bool: return got[0].size() == 1 and got[1].size() == 1)
	check(got[0][0]["type"] == "welcome" and got[1][0]["type"] == "welcome", "both joined: %s" % str(got))
	var now := [1_800_000_000]
	var clock := func() -> int: return now[0]
	s.session.wall_clock = clock
	for id in s._players:
		s._players[id]["session"].wall_clock = clock
	var ann := SplitSaveStore.id_from_key(KEY_A)
	var a := {"player": ann, "epoch": int(got[0][0]["epoch"])}
	# one look by the server's own step; then what each client was told
	var look := func(times: int) -> Array:
		for g in got:
			g.clear()
		for i in times:
			s._process(ServerMain.NODE_CHECK_SECONDS + 0.1)
		_pump(net, clients, got, func() -> bool: return true)
		return got.map(func(g: Array) -> Array: return g.map(func(m: Dictionary) -> Variant: return [m["type"], int(m["nodes"]["oak_1"])]))
	check_eq(look.call(3), [[], [], []], "a full tree:")
	for i in 4:
		check(_chop(s, a, i + 1)["ok"], "chop %d" % i)
	var saves := s.store.generation
	var wait: int = ResourceConfig.NODE_TYPES["oak_tree"]["respawn_seconds"]
	now[0] += wait - 1
	check_eq(look.call(3), [[], [], []], "still a stump:")
	now[0] += 1
	check_eq(look.call(5), [[["world", 4]], [["world", 4]], []], "grown back, told once to the joined only:")
	check(s.store.generation == saves and not s._unsaved(), "nothing is written for it")
	# emptied and grown back between two looks (the PC slept): still told
	for i in 4:
		check(_chop(s, a, i + 5)["ok"], "second round, chop %d" % i)
	now[0] += wait
	check_eq(look.call(3), [[["world", 4]], [["world", 4]], []], "the second time too:")
	# chopped again before the server looked: that harvest is told on its own
	for i in 4:
		_chop(s, a, i + 9)
	now[0] += wait
	check_eq(_chop(s, a, 13)["remaining"], 3, "chopped at once:")
	check_eq(look.call(3), [[], [], []], "no second message:")
	for c in clients:
		c.close()
	net.close()
	net.free()
	s.net = null
	_close(s)
	# a server started on a stump notices it as well
	s = _server(d)
	s._world["resources"]["oak_1"] = {"remaining": 0, "regrow_at": now[0] + wait}
	s.session.wall_clock = clock
	check(not s._look_for_regrown(), "a stump from the save")
	now[0] += wait
	check(s._look_for_regrown() and not s._look_for_regrown(), "grown back: noticed once")
	_close(s)
	return true
