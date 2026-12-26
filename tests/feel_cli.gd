extends SceneTree
## The networked scene with its REAL screen, effects and sounds inside a running tree. The
## server's answers are given by hand; no network, no saves.
##   godot --headless --path . -s res://tests/feel_cli.gd      (exit 0 = all passed)
## Runs the same with and without assets/audio/sounds (that folder is not published).
## Headless: whether it LOOKS and SOUNDS right is not covered.

var passes := 0
var failures := 0
var net: NetScene
var _seq := 0
var _finished := false


func check(ok: bool, what: String) -> void:
	if ok:
		passes += 1
		print("  PASS ", what)
	else:
		failures += 1
		print("  FAIL ", what)


func _initialize() -> void:
	create_timer(60.0).timeout.connect(func() -> void:
		if not _finished:
			print("  FAIL the run did not finish\nAFTERMATH feel: %d passed, %d failed + did not finish" % [passes, failures])
			quit(1))
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## The sounds playing now (loops left out), e.g. ["chop", "pickup"].
func _playing(player: Node) -> Array:
	var out := []
	for p in player._world + player._flat:
		if p.playing:
			out.append(p.stream.resource_path.get_file().get_basename().rstrip("0123456789_"))
	out.sort()
	return out


func _hush(player: Node) -> void:
	for p in player._world + player._flat:
		p.stop()


func _settle(effect: Node) -> void:
	for burst in effect._sets:
		for p in burst:
			p.emitting = false


func _answer(kind: String, m: Dictionary) -> void:
	_seq += 1
	net._in_flight[_seq] = {"kind": kind, "node_id": "oak_1"} if kind == "harvest" else {"kind": kind, "giver_id": "rack_1"}
	m["type"] = "result"
	m["seq"] = _seq
	net.on_message(m)


func _run() -> void:
	var plain := NetScene.new()
	root.add_child(plain)
	await _frames(2)
	var loaded := ["res://assets/ui/game_screen.tscn", "res://assets/effects/wood_chips.tscn", "res://assets/audio/sound_player.tscn"].filter(
		func(p: String) -> bool: return ResourceLoader.has_cached(p))
	check(plain.screen == null and plain.fx == null and loaded.is_empty(), "a headless scene loads no screen, effects or sounds: %s" % str(loaded))
	plain.free()

	net = NetScene.new()
	net.present = true
	root.add_child(net)
	await _frames(1)
	var fx := net.fx
	var ui := net.screen
	var s: Node = fx.sounds
	var have: bool = ResourceLoader.exists("res://assets/audio/sounds/chop_1.wav")
	print("  note: sound files %s" % ("found" if have else "MISSING (silent run)"))
	net.on_welcome({"epoch": 1, "you": {"nodes": {"oak_1": 4}, "pos": [4.5, 0, 0]}})
	await _frames(2)
	check(s._loops.has("wind") == have and s._loops.has("music") == have, "wind and music start with the welcome (or stay silent)")
	check(ui._connection_text.text == "Connected" and not ui._save_warning.visible and ui._empty.visible, "screen: connected, empty pack, no warning")

	# ---- the aim and the "Press E" line
	net.look_at_point(HeartlandLayout.TREE_POS + Vector3(0, 1.2, 0))
	await physics_frame
	await physics_frame
	await _frames(1)
	check(ui._prompt.visible and ui._letter.text == "E" and ui._action.text == "Chop tree" and ui._note.text == "4 left" and ui._crosshair.active, "Press E, chop tree, 4 left")
	var sent := []
	net.send.connect(func(m: Dictionary) -> void: sent.append(m))
	net.use()
	check(sent.size() == 1 and sent[0]["intent"].keys() == ["kind", "node_id", "rid"], "E sends the bare intent only: %s" % str(sent))
	check(not fx.chips.is_playing() and _playing(s).is_empty() and fx.kick._tween == null, "nothing shown or heard before the answer")
	_seq = 1
	var cam: Camera3D = net._camera
	var before := cam.global_transform
	var hit: Vector3 = net._look()["position"]
	net.on_message({"type": "result", "seq": 1, "ok": true, "item_id": "wood", "quantity": 2, "remaining": 3, "saved": true})
	check(fx.chips.is_playing() and fx.sparkle.is_playing() and not fx.dust.is_playing(), "a confirmed chop: chips and sparkle, no tree-fall dust")
	check(fx.chips.global_position.distance_to(hit) < 0.05, "chips fly where the axe was aimed")
	check(_playing(s) == (["chop", "pickup"] if have else []), "one chop and one pickup sound: %s" % str(_playing(s)))
	check(ui._slots.get_child_count() == 1 and ui._messages.get_child_count() == 1, "wood in the pack, one +2 message")
	var most := 0.0
	var steady := true
	var end := Time.get_ticks_msec() + 700
	while Time.get_ticks_msec() < end:
		await process_frame
		most = maxf(most, absf(cam.rotation.z))
		steady = steady and cam.global_transform.basis.z.distance_to(before.basis.z) < 0.0001 \
			and cam.global_position.is_equal_approx(before.origin) and net._look()["position"].distance_to(hit) < 0.001
	check(most > 0.005, "the camera kicks (roll %.4f)" % most)
	check(steady, "and the aim does not move while it does")
	check(absf(cam.rotation.z) < 0.0001 and absf(cam.h_offset) < 0.0001 and absf(cam.v_offset) < 0.0001, "and it comes back to rest")
	net.toggle_camera_kick()
	fx.kick._tween = null
	_answer("harvest", {"ok": true, "item_id": "wood", "quantity": 2, "remaining": 2, "saved": true})
	check(fx.kick._tween == null, "switched off: no camera kick")
	net.toggle_camera_kick()

	# ---- refusals
	_hush(s)
	_settle(fx.chips)
	_settle(fx.sparkle)
	_answer("harvest", {"ok": false, "reason": "TooFar"})
	check(not fx.chips.is_playing() and not fx.sparkle.is_playing() and not fx.dust.is_playing() and fx.kick._tween == null, "a refusal shows no effect")
	check(_playing(s) == (["ui_error"] if have else []), "and only the error sound: %s" % str(_playing(s)))
	var texts: Array = ui._messages.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	check("Too far away" in texts, "in plain words: %s" % str(texts))

	# ---- not saved yet
	_answer("harvest", {"ok": true, "item_id": "wood", "quantity": 2, "remaining": 1, "saved": false})
	check(ui._save_warning.visible, "saved=false: the Not saved yet box")
	_answer("harvest", {"ok": false, "reason": "Cooldown"})
	check(ui._save_warning.visible, "it stays while nobody says the save worked")
	net.on_message({"type": "world", "saved": true})
	check(not ui._save_warning.visible, "gone when a later save worked")

	# ---- the tree falls
	_hush(s)
	var tree: Dictionary = fx._trees["oak_1"]
	_answer("harvest", {"ok": true, "item_id": "wood", "quantity": 2, "remaining": 0, "saved": true})
	check(_playing(s) == (["chop", "pickup", "tree_fall"] if have else []), "the last chop also fells it: %s" % str(_playing(s)))
	check(tree["stump"].visible and tree["mesh"].visible and not fx.dust.is_playing(), "it tips first, no dust yet")
	await create_timer(PlayEffects.FALL_SECONDS + 0.2).timeout
	var box: AABB = tree["mesh"].global_transform * tree["mesh"].get_aabb()
	check(fx.dust.is_playing() and absf(box.position.y) < 0.02 and box.size.y < 0.9 and box.position.x > 6.0, "then lies flat on the ground, away from the player, with dust: %s" % str(box))
	await create_timer(PlayEffects.LYING_SECONDS + 0.1).timeout
	check(tree["stump"].visible and not tree["mesh"].visible, "only the stump is left")
	check(net._hint.begins_with("Stump"), "the line says it is a stump: %s" % net._hint)
	_settle(fx.dust)
	net.on_message({"type": "world", "nodes": {"oak_1": 3}})
	check(tree["mesh"].visible and not tree["stump"].visible and tree["mesh"].transform == tree["stands"], "grown back: it stands again")
	await _frames(2)
	check(net._hint == "E: Chop tree (3 left)" and ui._prompt.visible and ui._note.text == "3 left", "and the line offers to chop it again: %s" % net._hint)
	_hush(s)
	net.on_message({"type": "world", "nodes": {"oak_1": 0}})
	check(tree["stump"].visible and not tree["mesh"].visible and _playing(s).is_empty(), "another player's last chop: a stump, no sound or effect")

	# ---- steps: only real walking counts
	for walk in [[true, 5.0, true], [false, 5.0, false], [true, 60.0, false]]:
		_hush(s)
		fx._walked = 0.0
		fx._last = Vector3.ZERO
		var heard := false
		for i in 120:
			fx.walk(Vector3(0, 0, walk[1] * (i + 1) / 60.0), 1.0 / 60.0, walk[0])
			heard = heard or not _playing(s).is_empty()
		check(heard == (walk[2] and have) and (fx._walked > 0.0) == walk[2], "steps (input=%s, %.0f m/s): %s" % [walk[0], walk[1], "counted" if walk[2] else "none"])

	# ---- connection
	net.on_lost()
	await _frames(2)
	check(ui._connection_text.text.begins_with("Connection lost") and not ui._prompt.visible, "connection lost is shown, no Press E")
	net.on_welcome({"epoch": 2, "you": {"nodes": {"oak_1": 1}, "wood": 8, "axe": 1}})
	await _frames(2)
	check(ui._connection_text.text == "Connected" and ui._slots.get_child_count() == 2, "back again, pack from the server")
	check(s._loops.size() == (2 if have else 0), "the wind is not started twice")
	net.free()

	# ---- waiting screen: every launcher text in plain words
	var w: Node = load("res://assets/ui/waiting_screen.tscn").instantiate()
	root.add_child(w)
	check(w._root.visible and w._mark.visible and w._heading.text == "Starting your world...", "waiting screen: starting")
	w.set_status("The last session is still saving. Starting in a moment...")
	check("still saving" in w._heading.text and w._mark.visible, "waiting screen: still saving")
	for code in LocalPlay.EXIT_MEANING:
		w.set_status("Sorry: server could not start (exit %d: %s); not playing, no local fallback" % [code, LocalPlay.EXIT_MEANING[code]])
		check(w._heading.text == "The game could not start" and not "exit" in w._detail.text and not "fallback" in w._detail.text
			and not "unexpectedly" in w._detail.text and w._detail.text.ends_with("(Code %d)" % code) and not w._mark.visible, "exit code %d: %s" % [code, w._detail.text])
	for t in LocalPlay.REFUSED.values() + LocalPlay.WAITED_FOR.values():
		w.set_status("Sorry: " + t)
		check(w._detail.text.to_lower() == t.to_lower() and w._heading.text == "The game could not start", "kept word for word: %s" % t.left(40))
	w.set_status("Sorry: the connection to the game server was lost.", true)
	check(w._heading.text == "The game had to stop", "after playing: had to stop")
	w.set_status("")
	check(not w._root.visible, "playing: hidden")
	w.free()
	_finished = true
	print("AFTERMATH feel: %d passed, %d failed" % [passes, failures])
	quit(0 if failures == 0 else 1)
