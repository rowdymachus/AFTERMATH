extends Node
## Light camera kick for one axe swing. Add it as a child of the Camera3D and call play().
##
## It uses only the camera's roll and its small picture offsets. It never touches the
## camera's position or its look direction (rotation x / y), so mouse look, the aim ray and
## what the server is asked for stay exactly the same while it plays.

## 1 = normal, 0 = off (for players who get motion sick).
@export_range(0.0, 2.0) var strength := 1.0

const ROLL := 0.022          ## radians, about 1.3 degrees
const DIP := 0.035           ## metres
const SIDE := 0.02           ## metres

var _camera: Camera3D
var _tween: Tween
var _amount := 0.0


func _ready() -> void:
	_camera = get_parent() as Camera3D
	if _camera == null:
		push_warning("AxeSwingKick must be a child of a Camera3D; it does nothing here.")


func play() -> void:
	if _camera == null or strength <= 0.0:
		return
	if _tween != null:
		_tween.kill()
	_tween = create_tween()
	_tween.tween_method(_apply, _amount, -0.45, 0.09).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_SINE)
	_tween.tween_method(_apply, -0.45, 1.0, 0.07).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	_tween.tween_method(_apply, 1.0, 0.0, 0.26).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)


func _apply(v: float) -> void:
	_amount = v
	_camera.rotation.z = -ROLL * v * strength
	_camera.v_offset = -DIP * v * strength
	_camera.h_offset = -SIDE * v * strength


func _exit_tree() -> void:
	if _camera != null:
		_apply(0.0)
