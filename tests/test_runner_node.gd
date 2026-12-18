extends Node
## Editor entry point: open tests/TestRunner.tscn and press F6.
## Results print to the Output panel.


func _ready() -> void:
	StoreAuthority._set_role_for_tests("server")
	var result := TestRunner.run_all()
	print(result["text"])
	get_tree().quit(0 if result["failed"] == 0 else 1)
