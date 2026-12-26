class_name PlayEffects
extends Node3D
## Effects and sounds of the networked scene (docs/art/EFFECTS_UI.md, docs/art/SOUND.md).
## NetScene creates it only when there is a window, and calls it only with what the server has
## confirmed. It shows and plays; it decides, sends and saves nothing. The assets are loaded
## here at run time, never preloaded, so a server or a headless run never touches them.

const STEP := 1.8                ## metres walked per step sound
const WALK_SLACK := 1.5          ## a frame may move this much more than walking, else it is a correction
const FALL_SECONDS := 0.9
const LYING_SECONDS := 1.4       ## the fallen trunk stays this long
const TREE_HEIGHT := 4.0         ## Greybox oak
const STUMP := Vector3(1, 0.15, 1)   ## low enough to see the trunk come down behind it

var chips: Node3D
var dust: Node3D
var sparkle: Node3D
var kick: Node
var sounds: Node
var _trees := {}                 ## node id -> {"mesh", "stump", "tween", "standing"}
var _walked := 0.0
var _last := Vector3.INF


func _add(parent: Node, path: String) -> Node:
	var n: Node = load(path).instantiate()
	parent.add_child(n)
	return n


## `bodies`: fixture id -> body built by Greybox. Call once, after this node is in the tree.
func setup(camera: Camera3D, bodies: Dictionary) -> void:
	chips = _add(self, "res://assets/effects/wood_chips.tscn")
	dust = _add(self, "res://assets/effects/tree_fall_dust.tscn")
	sparkle = _add(self, "res://assets/effects/pickup_sparkle.tscn")
	kick = _add(camera, "res://assets/effects/axe_swing_kick.tscn")
	sounds = _add(self, "res://assets/audio/sound_player.tscn")
	for id in bodies:
		if bodies[id].has_meta("node_id"):
			for c in bodies[id].get_children():
				if c is MeshInstance3D:
					_trees[id] = _tree(c)


## Wind and music, once we are in the world. Calling it again changes nothing.
func start() -> void:
	sounds.start_loop("wind")
	sounds.start_loop("music")


func set_kick(on: bool) -> void:
	kick.strength = 1.0 if on else 0.0


## A confirmed chop. `at`: where the axe was aimed (display only).
func chop(id: String, at: Vector3, from: Vector3) -> void:
	var trunk: Vector3 = HeartlandLayout.NODES[id]["position"] if HeartlandLayout.NODES.has(id) else at
	if not at.is_finite():
		at = trunk + Vector3(0, 1.2, 0)
	chips.play_at(at, from - trunk)
	kick.play()
	sounds.play("chop", at)


## An item the server put into our own pack.
func pickup(at: Vector3, from: Vector3) -> void:
	var near := from + Vector3(0, 1.0, 0)
	if at.is_finite():               # just in front of the thing, not inside it
		sparkle.play_at(at + (near - at).limit_length(0.1))
	else:
		sparkle.play_at(near)
	sounds.play("pickup")


func refused() -> void:
	sounds.play("ui_error")


## Our own steps, along the shown path. Being put back by the server is not walking.
func walk(feet: Vector3, delta: float, walking: bool) -> void:
	var moved := feet.distance_to(_last) if _last.is_finite() else 0.0
	_last = feet
	if not walking or moved > ServerMotion.WALK_SPEED * delta * WALK_SLACK + 0.02:
		return
	_walked += moved
	if _walked >= STEP:
		_walked = fmod(_walked, STEP)
		sounds.play("step_grass")


# ---------------------------------------------------------------- trees

func _tree(mesh: MeshInstance3D) -> Dictionary:
	var stump: MeshInstance3D = mesh.duplicate()
	stump.position.y *= STUMP.y
	stump.scale = STUMP
	stump.visible = false
	mesh.get_parent().add_child(stump)
	return {"mesh": mesh, "stump": stump, "stands": mesh.transform, "tween": null, "standing": true}


## Shows every tree as standing or as a stump, from the units the server reported. `falling`:
## the tree our own confirmed chop has just emptied; it tips over, away from `from`.
func show_trees(units: Dictionary, falling := "", from := Vector3.ZERO) -> void:
	for id in _trees:
		if not units.has(id):
			continue
		var t: Dictionary = _trees[id]
		var stands := int(units[id]) > 0
		if stands == t["standing"]:
			continue
		t["standing"] = stands
		if t["tween"] != null:
			t["tween"].kill()
		t["mesh"].transform = t["stands"]
		t["stump"].visible = not stands
		t["mesh"].visible = stands or id == falling
		if id == falling and not stands:
			_fall(t, from)


func _fall(t: Dictionary, from: Vector3) -> void:
	var base: Vector3 = t["mesh"].get_parent().global_position
	var away := base - from
	# along one side of the square greybox trunk, so it lies flat on the ground
	var dir := Vector3(signf(away.x), 0, 0) if absf(away.x) >= absf(away.z) else Vector3(0, 0, signf(away.z))
	if dir == Vector3.ZERO:
		dir = Vector3.FORWARD
	var mesh: Node3D = t["mesh"]
	var stands: Transform3D = t["stands"]
	var edge: Vector3 = dir * stands.origin.y * 0.2      # the trunk is 0.8 wide and 4 high
	var axis := Vector3.UP.cross(dir)
	var tip := func(angle: float) -> void:
		mesh.transform = Transform3D(Basis.IDENTITY, edge) * Transform3D(Basis(axis, angle), Vector3.ZERO) * Transform3D(Basis.IDENTITY, -edge) * stands
	sounds.play("tree_fall", base)
	var tween := create_tween()
	t["tween"] = tween
	tween.tween_method(tip, 0.0, PI / 2.0, FALL_SECONDS).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	tween.tween_callback(dust.play_fall.bind(base, dir, TREE_HEIGHT))
	tween.tween_interval(LYING_SECONDS)
	tween.tween_callback(mesh.hide)