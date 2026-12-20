class_name NativeStop
extends RefCounted
## Bridge to the native stop helper tools/stopctl (workstream 3, owner approval 2026-12-20).
##
## The helper does the race-sensitive filesystem work with fd-relative, no-follow calls
## (see tools/stopctl/stopctl.c). It is given ONLY the world directory; it derives
## "<world>.stop" itself. Nothing here builds a path for it.
##
## Mode (environment AFTERMATH_STOP_MODE):
##   auto      (default) use the helper when its probe succeeds; otherwise the GDScript
##             path, which is labelled NOT race-free everywhere it is reported
##   native    the helper is REQUIRED: if it is missing or unsupported, stop requests are
##             refused (fail closed) and the server will not start
##   fallback  always the GDScript path (tests / comparison); NOT race-free
## Helper location: environment AFTERMATH_STOPCTL, else res://tools/stopctl/build/stopctl.
## Windows: there is no helper build; "auto" falls back, "native" refuses.

const RACE_FREE_LABEL := "native stopctl (fd-relative, no-follow)"
const FALLBACK_LABEL := "GDScript fallback: NOT race-free"


static func mode() -> String:
	var m := OS.get_environment("AFTERMATH_STOP_MODE")
	return m if m in ["auto", "native", "fallback"] else "auto"


static func helper_path() -> String:
	var env := OS.get_environment("AFTERMATH_STOPCTL")
	if env != "":
		return env
	return ProjectSettings.globalize_path("res://tools/stopctl/build/stopctl")


## True when the helper exists here and answers its probe.
static func available() -> bool:
	if OS.get_name() == "Windows":
		return false
	var p := helper_path()
	if not p.is_absolute_path() or not FileAccess.file_exists(p):
		return false
	var r := _run(["probe"])
	return r["code"] == 0 and r["word"] == "supported"


## -> {"use": "native"|"fallback"|"refuse", "label": String}
static func decide() -> Dictionary:
	var m := mode()
	if m == "fallback":
		return {"use": "fallback", "label": FALLBACK_LABEL}
	if available():
		return {"use": "native", "label": RACE_FREE_LABEL}
	if m == "native":
		return {"use": "refuse", "label": "native stop helper required but unavailable"}
	return {"use": "fallback", "label": FALLBACK_LABEL}


## -> {"code": int, "word": String}; word is the helper's one-word outcome.
static func _run(args: Array) -> Dictionary:
	var out := []
	var code := OS.execute(helper_path(), PackedStringArray(args), out, true)
	var text := "".join(out)
	var word := ""
	for line in text.split("\n"):
		if line.begins_with("STOPCTL ") and not line.begins_with("STOPCTL window"):
			var parts := line.split(" ")
			if parts.size() >= 3:
				word = parts[2].strip_edges()
	return {"code": code, "word": word}


static func request(world: String) -> Dictionary:
	return _run(["request", world])


static func consume(world: String) -> Dictionary:
	return _run(["consume", world])
