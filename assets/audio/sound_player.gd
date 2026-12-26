class_name SoundPlayer
extends Node
## Plays the game's sounds. Client only. It decides nothing: call it AFTER the server has
## confirmed something. How to use it and the full sound list: docs/art/SOUND.md
##
##   play("chop", tree_position)     a sound in the world
##   play("ui_click")                a sound without a place
##   start_loop("wind")              wind or music, fades in; stop_loop("wind") fades out
##   set_volume("Music", 0.5)        0 = silent, 1 = full; groups: Effects, Ambience, Music

const GROUPS := ["Effects", "Ambience", "Music"]
const DIR := "res://assets/audio/sounds/"
const MAX_WORLD := 24          ## sounds in the world at once; more are skipped
const MAX_FLAT := 8            ## sounds without a place at once

## files: variants, never the same one twice in a row. db: loudness. pitch: 0.08 = up to 8 %
## higher or lower. vary_db: up to this much quieter. near / far (metres): full loudness up to
## about `near`, silent beyond `far`. pause: seconds of silence between repeats of a loop.
## No files = known sound, stays silent.
const SOUNDS := {
	"chop": {"group": "Effects", "db": 0.0, "pitch": 0.08, "vary_db": 2.5, "near": 6.0, "far": 60.0,
		"files": ["chop_1.wav", "chop_2.wav", "chop_3.wav", "chop_4.wav", "chop_5.wav", "chop_6.wav", "chop_7.wav"]},
	"tree_fall": {"group": "Effects", "db": 2.0, "pitch": 0.06, "vary_db": 1.0, "near": 10.0, "far": 110.0,
		"files": ["tree_fall_1.wav", "tree_fall_2.wav", "tree_fall_3.wav", "tree_fall_4.wav"]},
	"pickup": {"group": "Effects", "db": -8.0, "pitch": 0.05, "vary_db": 1.5, "near": 3.0, "far": 15.0,
		"files": ["pickup_1.wav", "pickup_2.wav", "pickup_3.wav"]},
	"step_grass": {"group": "Effects", "db": -14.0, "pitch": 0.1, "vary_db": 3.0, "near": 3.0, "far": 22.0,
		"files": ["step_grass_1.wav", "step_grass_2.wav", "step_grass_3.wav", "step_grass_4.wav",
			"step_grass_5.wav", "step_grass_6.wav"]},
	"saw": {"group": "Effects", "db": -4.0, "pitch": 0.05, "vary_db": 1.5, "near": 5.0, "far": 40.0,
		"files": ["saw_1.wav", "saw_2.wav", "saw_3.wav", "saw_4.wav"]},
	"place_wall": {"group": "Effects", "db": -2.0, "pitch": 0.06, "vary_db": 1.5, "near": 6.0, "far": 50.0,
		"files": ["place_wall_1.wav", "place_wall_2.wav", "place_wall_3.wav", "place_wall_4.wav"]},
	"bird": {"group": "Ambience", "db": -14.0, "pitch": 0.08, "vary_db": 6.0, "near": 8.0, "far": 70.0,
		"files": ["bird_1.wav", "bird_2.wav", "bird_3.wav"]},
	"ui_click": {"group": "Effects", "db": -14.0, "pitch": 0.03, "vary_db": 1.0, "files": ["ui_click_1.wav"]},
	"ui_error": {"group": "Effects", "db": -10.0, "pitch": 0.02, "vary_db": 0.0, "files": ["ui_error_1.wav"]},
	"wind": {"group": "Ambience", "db": -10.0, "files": ["wind_1.wav"]},
	"music": {"group": "Music", "db": -18.0, "pause": [180.0, 360.0], "files": ["music_1.mp3"]},
}

var _streams := {}             ## name -> Array of AudioStream
var _last := {}                ## name -> index of the variant played last
var _loops := {}               ## name -> AudioStreamPlayer
var _world: Array[AudioStreamPlayer3D] = []
var _flat: Array[AudioStreamPlayer] = []


func _ready() -> void:
	for g in GROUPS:
		if AudioServer.get_bus_index(g) < 0:
			AudioServer.add_bus()
			AudioServer.set_bus_name(AudioServer.bus_count - 1, g)
	var found := 0
	var missing: Array[String] = []
	for sound in SOUNDS:
		_streams[sound] = []
		for f in SOUNDS[sound]["files"]:
			if ResourceLoader.exists(DIR + f):
				_streams[sound].append(load(DIR + f))
				found += 1
			else:
				missing.append(f)
	if found == 0:                   # the sounds are not part of the public download
		print("[sound] no sound files here (%s): playing silently" % DIR)
	elif not missing.is_empty():
		push_warning("SoundPlayer: missing in %s: %s" % [DIR, ", ".join(missing)])
	for i in MAX_WORLD:
		_world.append(AudioStreamPlayer3D.new())
		add_child(_world[i])
	for i in MAX_FLAT:
		_flat.append(AudioStreamPlayer.new())
		add_child(_flat[i])


## Plays one variant. `position` is a Vector3 in the world, or null for no place.
## Returns the node that plays it, or null when nothing was played.
func play(sound: String, position: Variant = null) -> Node:
	if not SOUNDS.has(sound):
		push_warning("SoundPlayer: unknown sound '%s'" % sound)
		return null
	var stream := _pick(sound)
	if stream == null:
		return null
	var s: Dictionary = SOUNDS[sound]
	var in_world: bool = position is Vector3 and s.has("near")
	var p: Node = null
	for candidate in (_world if in_world else _flat):
		if not candidate.playing:
			p = candidate
			break
	if p == null:
		return null                  # too much at once: skipping is better than cutting one off
	p.stream = stream
	p.bus = s["group"]
	p.volume_db = s["db"] - randf() * s.get("vary_db", 0.0)
	p.pitch_scale = 1.0 + randf_range(-1.0, 1.0) * s.get("pitch", 0.0)
	if in_world:
		p.global_position = position
		p.unit_size = s["near"]
		p.max_distance = s["far"]
	p.play()
	return p


## Starts wind or music, quietly at first. Calling it again while it plays changes nothing.
func start_loop(sound: String, fade_seconds := 3.0) -> void:
	if not SOUNDS.has(sound):
		push_warning("SoundPlayer: unknown sound '%s'" % sound)
		return
	if _loops.has(sound):
		return
	var stream := _pick(sound)
	if stream == null:
		return
	stream = stream.duplicate()
	var pause: Array = SOUNDS[sound].get("pause", [])
	if not pause.is_empty():
		pass                         # plays to its end; the timer below starts it again
	elif stream is AudioStreamWAV:
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		stream.loop_begin = 0
		stream.loop_end = roundi(stream.get_length() * stream.mix_rate)
	elif "loop" in stream:
		stream.loop = true
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.bus = SOUNDS[sound]["group"]
	p.volume_db = -60.0
	add_child(p)
	if not pause.is_empty():
		var timer := Timer.new()
		timer.one_shot = true
		p.add_child(timer)
		timer.timeout.connect(p.play)
		p.finished.connect(func() -> void: timer.start(randf_range(pause[0], pause[1])))
	p.play()
	p.create_tween().tween_property(p, "volume_db", SOUNDS[sound]["db"], maxf(fade_seconds, 0.01)) \
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_loops[sound] = p


func stop_loop(sound: String, fade_seconds := 3.0) -> void:
	if not _loops.has(sound):
		return
	var p: AudioStreamPlayer = _loops[sound]
	_loops.erase(sound)
	var t := p.create_tween()
	t.tween_property(p, "volume_db", -60.0, maxf(fade_seconds, 0.01)) \
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)
	t.tween_callback(p.queue_free)


func set_volume(group: String, level: float) -> void:
	var i := AudioServer.get_bus_index(group)
	if i < 0 or not group in GROUPS:
		push_warning("SoundPlayer: unknown group '%s'" % group)
		return
	level = clampf(level, 0.0, 1.0)
	AudioServer.set_bus_mute(i, level <= 0.0)
	AudioServer.set_bus_volume_db(i, linear_to_db(maxf(level, 0.001)))


func get_volume(group: String) -> float:
	var i := AudioServer.get_bus_index(group)
	if i < 0 or AudioServer.is_bus_mute(i):
		return 0.0
	return db_to_linear(AudioServer.get_bus_volume_db(i))


func _pick(sound: String) -> AudioStream:
	var list: Array = _streams[sound]
	if list.is_empty():
		return null
	var i := randi() % list.size()
	if list.size() > 1 and i == _last.get(sound, -1):
		i = (i + 1 + randi() % (list.size() - 1)) % list.size()
	_last[sound] = i
	return list[i]
