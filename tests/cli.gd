extends SceneTree
## Headless entry point:
##   godot --headless --path <project> -s res://tests/cli.gd
## Exit code 0 = all passed, 1 = something failed.


func _init() -> void:
	var result := TestRunner.run_all()
	print(result["text"])
	quit(0 if result["failed"] == 0 else 1)
