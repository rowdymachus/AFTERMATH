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

## The DEV world the local child server runs (never the owner's G2 slot).
const WORLD := "user://saves/g3_net_dev"


static func world_dir() -> String:
	return ProjectSettings.globalize_path(WORLD).simplify_path().trim_suffix("/")


static func stop_path() -> String:
	return world_dir() + ".stop"


## -> {"created": bool, "reason": ""|"Exists"|"NotCanonical"|"ParentIsLink"|"ParentMissing"|"CannotCreate"}
static func request_stop() -> Dictionary:
	var path := stop_path()
	if not path.is_absolute_path() or path.simplify_path() != path or path.get_file() != world_dir().get_file() + ".stop":
		return {"created": false, "reason": "NotCanonical"}
	var parent := path.get_base_dir()
	var up := DirAccess.open(parent.get_base_dir())
	if up == null or not DirAccess.dir_exists_absolute(parent):
		return {"created": false, "reason": "ParentMissing"}
	if up.is_link(parent.get_file()):
		return {"created": false, "reason": "ParentIsLink"}
	var err := DirAccess.make_dir_absolute(path)
	if err == OK:
		return {"created": true, "reason": ""}
	if err == ERR_ALREADY_EXISTS:
		return {"created": false, "reason": "Exists"}
	return {"created": false, "reason": "CannotCreate"}
