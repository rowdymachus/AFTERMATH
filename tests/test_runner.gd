class_name TestRunner
extends RefCounted
## Finds every res://tests/unit/test_*.gd, runs each test_ method and reports.
## Used by tests/cli.gd (headless) and tests/TestRunner.tscn (editor, F6).

const UNIT_DIR := "res://tests/unit"


static func run_all() -> Dictionary:
	var lines: Array[String] = []
	var passed := 0
	var failed := 0
	var files := _test_files()
	for path in files:
		var script: GDScript = load(path)
		if script == null or not script.can_instantiate():
			# a parse error used to abort the whole run (and hang the headless CLI)
			lines.append("  FAIL %s -> could not load (parse error?)" % path)
			failed += 1
			continue
		var suite: UnitTest = script.new()
		var suite_name := path.get_file().get_basename()
		for method in suite.get_method_list():
			var name: String = method["name"]
			if not name.begins_with("test_"):
				continue
			suite._reset()
			var finished: Variant = suite.call(name)
			var failures := suite._take_failures()
			if finished != true:
				# GDScript has no exceptions: a script error aborts the method and it
				# returns null. Every test ends with `return true`, so anything else
				# means the case did not run to the end.
				failures.append("did not finish (script error or missing `return true`)")
			if failures.is_empty():
				passed += 1
				lines.append("  PASS %s.%s" % [suite_name, name])
			else:
				failed += 1
				lines.append("  FAIL %s.%s -> %s" % [suite_name, name, "; ".join(failures)])
	var header := "AFTERMATH tests: %d passed, %d failed (%d files)" % [passed, failed, files.size()]
	return {"passed": passed, "failed": failed, "text": header + "\n" + "\n".join(lines)}


static func _test_files() -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(UNIT_DIR)
	if dir == null:
		return out
	for f in dir.get_files():
		# exported builds list .gd.remap / .gdc; strip to the source name
		var name := f.trim_suffix(".remap").trim_suffix(".gdc")
		if name.begins_with("test_") and name.ends_with(".gd") and not out.has(UNIT_DIR + "/" + name):
			out.append(UNIT_DIR + "/" + name)
	out.sort()
	return out
