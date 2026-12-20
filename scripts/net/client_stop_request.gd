class_name ClientStopRequest
extends RefCounted
## The ONE filesystem capability of the client (owner approval 2026-12-19, narrow):
## ask the local child server to stop gracefully by CREATING an empty directory at the
## server's stop path. Nothing else:
##   - no caller-supplied path: the path is fixed, derived from the DEV world below
##   - create only (mkdir): never overwrites, truncates, deletes, renames or writes data;
##     mkdir fails on anything already there, including a symlink (never followed)
##   - refuses if the parent folder is a symlink or the path is not canonical
## The server removes the empty directory when it stops (rmdir, empty only).
## Allowed by unit test B03/B07 as the only DirAccess use in client code.
## Since 2026-12-20 (workstream 3) the request goes through the native helper
## (NativeStop / tools/stopctl, fd-relative, no-follow) when it is available; the GDScript
## mkdir below is the fallback and is NOT race-free. AFTERMATH_STOP_MODE=native refuses
## instead of falling back (reason NativeUnavailable).

## The DEV world the local child server runs (never the owner's G2 slot).
const WORLD := "user://saves/g3_net_dev"


static func world_dir() -> String:
	return ProjectSettings.globalize_path(WORLD).simplify_path().trim_suffix("/")


static func stop_path() -> String:
	return world_dir() + ".stop"


## -> {"created": bool, "reason": ""|"Exists"|"NotCanonical"|"ParentIsLink"|"ParentMissing"
##     |"CannotCreate"|"ParentChanged"}
static func request_stop() -> Dictionary:
	return _request(0.0)


## `window` (tests only, via --request-stop-only --test-request-window S) widens the gap
## between the checks and the mkdir. After the mkdir the parent is checked again: if it
## was swapped for a symlink in that gap, the result says so (ParentChanged). The client
## has no delete capability, so an empty directory may then exist at the link's target;
## nothing else is ever written.
static func _request(window: float) -> Dictionary:
	var how := NativeStop.decide()
	if how["use"] == "refuse":
		return {"created": false, "reason": "NativeUnavailable", "via": "none"}
	if how["use"] == "native":
		var r := NativeStop.request(world_dir())
		var map := {"Created": [true, ""], "ParentChanged": [true, "ParentChanged"], "Exists": [false, "Exists"],
			"Symlink": [false, "ParentIsLink"], "WorldNotDir": [false, "ParentIsLink"], "NoWorld": [false, "ParentMissing"],
			"NotAWorld": [false, "ParentMissing"], "ParentMissing": [false, "ParentMissing"]}
		var m: Array = map.get(r["word"], [false, "CannotCreate"])
		return {"created": m[0], "reason": m[1], "via": "native"}
	var res := _request_fallback(window)
	res["via"] = "fallback"
	return res


static func _request_fallback(window: float) -> Dictionary:
	var path := stop_path()
	if not path.is_absolute_path() or path.simplify_path() != path or path.get_file() != world_dir().get_file() + ".stop":
		return {"created": false, "reason": "NotCanonical"}
	var before := _parent_state(path)
	if before != "":
		return {"created": false, "reason": before}
	if window > 0.0:
		print("[client] stop request checked; creating in %.1f s (test window)" % window)
		OS.delay_msec(int(window * 1000.0))
	var err := DirAccess.make_dir_absolute(path)
	var after := _parent_state(path)
	if err == OK:
		return {"created": true, "reason": "" if after == "" else "ParentChanged"}
	if err == ERR_ALREADY_EXISTS:
		return {"created": false, "reason": "Exists"}
	return {"created": false, "reason": "CannotCreate"}


static func _parent_state(path: String) -> String:
	var parent := path.get_base_dir()
	var up := DirAccess.open(parent.get_base_dir())
	if up == null or not DirAccess.dir_exists_absolute(parent):
		return "ParentMissing"
	if up.is_link(parent.get_file()):
		return "ParentIsLink"
	return ""
