class_name DevIdentity
extends RefCounted
## Who this player is on a DEV server: a random key kept in user://dev_identity.key
## (G3 design v0). NOT security: whoever has the file is that player. No account, nothing
## personal, never logged, sent only to the loopback server.
## A damaged file is reported, never silently replaced: a new key would be a new, empty
## player and the old pack would seem lost.

const PATH := "user://dev_identity.key"
const LENGTH := 32


## -> {"ok", "key", "reason"}
static func load_or_create(path: String = PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		var tmp := "%s.%d.tmp" % [path, OS.get_process_id()]
		var f := FileAccess.open(tmp, FileAccess.WRITE)
		if f == null:
			return {"ok": false, "key": "", "reason": "cannot create " + path}
		f.store_string(Crypto.new().generate_random_bytes(LENGTH / 2).hex_encode())
		f.close()
		if FileAccess.file_exists(path):       # another window was faster: use its key
			DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		elif DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) != OK:
			return {"ok": false, "key": "", "reason": "cannot create " + path}
	var key := FileAccess.get_file_as_string(path).strip_edges()
	if key.length() != LENGTH or not key.is_valid_hex_number() or key != key.to_lower():
		return {"ok": false, "key": "", "reason": "%s is damaged; restore it from a copy (deleting it makes you a new player)" % path}
	return {"ok": true, "key": key, "reason": ""}
