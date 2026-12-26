extends UnitTest
## What the networked scene shows and plays: once per confirmed action, nothing for a refusal,
## and "Not saved yet" follows the server's `saved`. Recorders stand in for the screen and the
## effects; tests/feel_cli.gd does the same with the real ones inside a running tree.

class Recorder extends Node:
	var log: Array = []
	func count(what: String) -> int:
		return log.filter(func(e: String) -> bool: return e == what or e.begins_with(what + " ")).size()

class Fx extends Recorder:
	func start() -> void: log.append("start")
	func set_kick(on: bool) -> void: log.append("kick %s" % on)
	func chop(id: String, _at: Vector3, _from: Vector3) -> void: log.append("chop " + id)
	func pickup(_at: Vector3, _from: Vector3) -> void: log.append("pickup")
	func refused() -> void: log.append("refused")
	func show_trees(units: Dictionary, falling := "", _from := Vector3.ZERO) -> void: log.append("trees %s fall=%s" % [units, falling])

class Screen extends Recorder:
	var warning := false
	func show_gain(item: String, n: int) -> void: log.append("gain %s %d" % [item, n])
	func show_message(t: String, kind := "info", _s := 3.0) -> void: log.append("say %s %s" % [kind, t])
	func show_save_warning(_t := "") -> void: warning = true
	func clear_save_warning() -> void: warning = false

class ToldNet extends ServerNet:
	var told := 0
	func tell_saved() -> void: told += 1


func _scene() -> NetScene:
	var n := NetScene.new()
	n.fx = Fx.new()
	n.screen = Screen.new()
	n.on_welcome({"epoch": 1, "you": {"nodes": {"oak_1": 4}}})
	n.fx.log.clear()
	return n


func _free(n: NetScene) -> void:
	for part in [n.fx, n.screen, n._player, n._camera, n]:
		if part != null:
			part.free()


func _answer(n: NetScene, kind: String, m: Dictionary) -> void:
	n._in_flight[1] = {"kind": kind, "node_id": "oak_1"} if kind == "harvest" else {"kind": kind, "giver_id": "rack_1"}
	m.merge({"type": "result", "seq": 1})
	n.on_message(m)


func test_f01_effects_once_per_confirmed_action() -> bool:
	var n := _scene()
	var ok := {"ok": true, "item_id": "wood", "quantity": 2, "remaining": 3, "saved": true}
	_answer(n, "harvest", ok)
	check_eq([n.fx.count("chop oak_1"), n.fx.count("pickup"), n.fx.count("refused"), n.screen.count("gain wood 2")], [1, 1, 0, 1], "one chop:")
	check(n.fx.log.all(func(e: String) -> bool: return not "fall=oak_1" in e), "the tree still stands: %s" % str(n.fx.log))
	n.on_message(ok)                        # the same answer again: not ours any more
	check_eq(n.fx.count("chop"), 1, "a repeated answer:")
	_answer(n, "harvest", {"ok": true, "item_id": "wood", "quantity": 2, "remaining": 3, "replayed": true})
	check_eq(n.fx.count("chop"), 1, "an answer from the server's record is not a new chop:")
	_answer(n, "harvest", {"ok": true, "item_id": "wood", "quantity": 2, "remaining": 0, "saved": true})
	check_eq([n.fx.count("chop"), n.fx.log.filter(func(e: String) -> bool: return "fall=oak_1" in e).size()], [2, 1], "the last unit fells it once:")
	n.fx.log.clear()
	_answer(n, "take_tool", {"ok": true, "saved": true})
	check_eq(n.fx.log, ["pickup"], "taking the axe:")
	check_eq(n.screen.count("gain axe_basic 1"), 1)
	_free(n)
	return true


func test_f02_a_refusal_only_sounds_like_one() -> bool:
	for reason in ["Cooldown", "TooFar", "NoTool", "Depleted", "RateLimited", "RequestExpired"]:
		var n := _scene()
		_answer(n, "harvest", {"ok": false, "reason": reason})
		check_eq(n.fx.log, ["refused"], "%s:" % reason)
		check_eq([n.screen.count("gain"), n.screen.count("say bad"), n.wood], [0, 1, 0], "%s on screen:" % reason)
		check(not reason in str(n.screen.log), "in plain words: %s" % str(n.screen.log))
		_free(n)
	# somebody else's chop only changes the tree
	var o := _scene()
	o.on_message({"type": "world", "nodes": {"oak_1": 0}})
	check(o.fx.log.size() == 1 and o.fx.log[0].ends_with("fall="), "another player's chop: %s" % str(o.fx.log))
	_free(o)
	return true


func test_f03_not_saved_box_follows_the_server() -> bool:
	var n := _scene()
	var chop := {"ok": true, "item_id": "wood", "quantity": 2, "remaining": 3}
	_answer(n, "harvest", chop.merged({"saved": false}))
	check(n.unsaved and n.screen.warning, "a failed save shows the box")
	_answer(n, "harvest", {"ok": false, "reason": "Cooldown"})
	_answer(n, "harvest", chop.duplicate())
	n.on_message({"type": "world", "nodes": {"oak_1": 2}})
	check(n.screen.warning, "an answer that says nothing about saving leaves it")
	_answer(n, "harvest", chop.merged({"saved": true}))
	check(not n.unsaved and not n.screen.warning, "a later save that worked clears it")
	_answer(n, "harvest", chop.merged({"saved": false}))
	n.on_message({"type": "world", "saved": true})
	check(not n.screen.warning, "so does the server's own retry")
	_answer(n, "harvest", chop.merged({"saved": false}))
	n.on_lost()
	check(n.screen.warning, "losing the connection does not")
	n.on_welcome({"epoch": 2, "you": {"nodes": {"oak_1": 1}}})
	check(not n.screen.warning, "a welcome does: the server saved everything first")
	_free(n)
	return true


func test_f04_the_server_tells_when_a_failed_save_worked() -> bool:
	var s := ServerMain.new()
	var net := ToldNet.new()
	s.store = SplitSaveStore.new(ProjectSettings.globalize_path("user://test_saves/f4_%d_%d" % [Time.get_ticks_usec(), randi()]))
	s.store.acquire_lock("t", 1)
	s._open_session(s.store.load_save(1)["data"])
	s._world = SplitSaveStore.split(s.session.save, "local")["world"]
	s._register_world(s.session)
	s.net = net
	check(s._save_changes()["ok"] and net.told == 0, "an ordinary save is not announced")
	var token := s.store.token
	s.store.token = "somebody else"
	check(not s._save_changes()["ok"] and not s._save_changes()["ok"] and net.told == 0, "failed twice, nothing to announce")
	s.store.token = token
	check(s._save_changes()["ok"] and net.told == 1, "the first that works again is announced")
	check(s._save_changes()["ok"] and net.told == 1, "once")
	s.store.release_lock()
	net.free()
	s.free()
	return true


func test_f05_the_show_sends_and_decides_nothing() -> bool:
	for shown in [true, false]:
		var n := _scene()
		if not shown:
			n.fx.free()
			n.screen.free()
			n.fx = null
			n.screen = null
		var sent := []
		n.send.connect(func(m: Dictionary) -> void: sent.append(m))
		for r in [{"ok": true, "quantity": 2, "remaining": 0, "saved": false}, {"ok": false, "reason": "TooFar"}]:
			_answer(n, "harvest", r)
		n.toggle_camera_kick()
		check_eq(sent, [], "nothing sent (shown=%s):" % shown)
		check_eq([n.wood, n.nodes, n.unsaved], [2, {"oak_1": 0}, true], "same state (shown=%s):" % shown)
		_free(n)
	return true


func test_f06_no_script_loads_the_show_by_itself() -> bool:
	# Effects, screens and sounds may only be loaded at run time by these client files, behind
	# the "is there a window" question, so a server or a headless run never loads them.
	var may := {"res://scripts/client/net_scene.gd": "if present:", "res://scripts/client/play_effects.gd": "func setup(",
		"res://scripts/client/play_local_scene.gd": 'DisplayServer.get_name() != "headless"'}
	for dir in ["res://scripts", "res://scripts/rules", "res://scripts/server", "res://scripts/client", "res://scripts/net"]:
		for f in DirAccess.get_files_at(dir):
			if not f.ends_with(".gd"):
				continue
			var path: String = dir.path_join(f)
			var code := FileAccess.get_file_as_string(path)
			if may.has(path):
				check(may[path] in code and "res://assets/" in code, "%s asks first" % path)
				check(not "preload(" in code, "%s must not preload" % path)
			else:
				check(not '"res://assets/' in code, "%s names an asset" % path)
			check(not "SoundPlayer" in code, "%s names the sound class (that would load it)" % path)
	for f in DirAccess.get_files_at("res://scenes"):
		check(not "res://assets/" in FileAccess.get_file_as_string("res://scenes/" + f), "scene %s names an asset" % f)
	if DisplayServer.get_name() == "headless":
		var n := NetScene.new()
		check(not n.present, "no window: nothing to show")
		_free(n)
	return true
