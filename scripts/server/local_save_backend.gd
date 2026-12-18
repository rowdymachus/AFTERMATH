class_name LocalSaveBackend
extends RefCounted
## File adapter for the save (plan v1, correction 7). Owns bytes on disk only;
## SaveSchema owns the shape. Single-player, one save slot per directory.
##
## Write order (save):
##   1. write save.json.tmp, flush, close; read it back and check it parses
##   2. if save.json exists: rename save.json -> save.json.bak (old .bak removed first)
##   3. rename save.json.tmp -> save.json
## A crash at any point leaves at least one complete file: before 2 the old
## save.json is untouched; between 2 and 3 save.json.bak is the last good save and
## load() falls back to it; after 3 the new save is in place.
## This does NOT depend on rename replacing an existing file atomically, which
## differs between filesystems; we never rename onto an existing file.
## Not guaranteed: durability against power loss before the OS flushes its cache
## (Godot's flush() is not fsync on every platform). Documented, not hidden.
##
## Load order: save.json, then save.json.bak. A file that exists but cannot be
## used is copied to save.json.corrupt-<unix time> and never overwritten or deleted.

const MAIN := "save.json"
const TMP := "save.json.tmp"
const BAK := "save.json.bak"

var dir_path: String
## Test hooks (stay off in the game):
## crash_after_step: stop after write step 1 or 2, as if the process died there. 0 = off.
## fault: make one operation fail as the OS could ("temp_open", "readback",
## "rename_main", "rename_tmp"). "" = off.
var crash_after_step := 0
var fault := ""


## Per-instance file names. Default "save" keeps the G2 names (save.json, .tmp, .bak)
## that the constants MAIN/TMP/BAK document; the split store (G3) uses "world" and
## "player_<id>" with the same write/recovery rules.
var main_name := MAIN
var tmp_name := TMP
var bak_name := BAK


func _init(directory: String = "user://saves/slot_1", base_name: String = "save") -> void:
	dir_path = directory
	main_name = base_name + ".json"
	tmp_name = main_name + ".tmp"
	bak_name = main_name + ".bak"
	DirAccess.make_dir_recursive_absolute(dir_path)


func _p(name: String) -> String:
	return dir_path.path_join(name)


## Returns {"ok", "reason"}.
func save(data: Dictionary) -> Dictionary:
	var problem := SaveSchema.check_invariants(data)
	if problem != "":
		return {"ok": false, "reason": "refusing to write invalid save: " + problem}
	var text := SaveSchema.to_json(data)

	var f := FileAccess.open(_p(tmp_name), FileAccess.WRITE) if fault != "temp_open" else null
	if f == null:
		return {"ok": false, "reason": "cannot open temp file: %s" % error_string(FileAccess.get_open_error())}
	f.store_string(text)
	f.flush()
	var write_err := f.get_error()
	f.close()
	if write_err != OK:
		return {"ok": false, "reason": "temp write failed: %s" % error_string(write_err)}
	var check := FileAccess.get_file_as_string(_p(tmp_name))
	if check != text or fault == "readback":
		return {"ok": false, "reason": "temp file read-back mismatch"}
	if crash_after_step == 1:
		return {"ok": false, "reason": "simulated crash after step 1"}

	var dir := DirAccess.open(dir_path)
	if dir == null:
		return {"ok": false, "reason": "cannot open save directory"}
	if dir.file_exists(main_name):
		if dir.file_exists(bak_name):
			var rm := dir.remove(bak_name)
			if rm != OK:
				return {"ok": false, "reason": "cannot remove old backup: %s" % error_string(rm)}
		var mv := dir.rename(main_name, bak_name) if fault != "rename_main" else ERR_FILE_CANT_WRITE
		if mv != OK:
			return {"ok": false, "reason": "cannot move save to backup: %s" % error_string(mv)}
	if crash_after_step == 2:
		return {"ok": false, "reason": "simulated crash after step 2"}

	var final := dir.rename(tmp_name, main_name) if fault != "rename_tmp" else ERR_FILE_CANT_WRITE
	if final != OK:
		return {"ok": false, "reason": "cannot move temp into place: %s" % error_string(final)}
	return {"ok": true, "reason": ""}


## Returns {"ok", "data", "source", "notes", "reason"}.
## ok=true with source "new" means no save existed: data is a fresh template.
## ok=false means files exist but none is usable: do NOT start a game that would
## save over them. The unusable files have been copied aside (never deleted).
func load_save(now: int) -> Dictionary:
	var notes: Array[String] = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return {"ok": false, "data": null, "source": "", "notes": notes, "reason": "cannot open save directory"}
	if dir.file_exists(tmp_name):
		notes.append("found leftover %s from an interrupted save (ignored, kept)" % tmp_name)
	var any_file := false
	for name in [main_name, bak_name]:
		if not dir.file_exists(name):
			continue
		any_file = true
		var attempt := _try_load(name, now)
		if attempt["ok"]:
			if name == bak_name:
				notes.append("loaded backup: main save missing or unusable")
			notes.append_array(attempt["notes"])
			return {"ok": true, "data": attempt["data"], "source": name, "notes": notes, "reason": ""}
		notes.append("%s unusable: %s" % [name, attempt["reason"]])
		var copy_to := "%s.corrupt-%d" % [name, now]
		if dir.file_exists(copy_to):
			notes.append("%s already exists, left as is" % copy_to)
		else:
			var c := DirAccess.copy_absolute(_p(name), _p(copy_to))
			if c == OK:
				notes.append("copied %s to %s" % [name, copy_to])
			else:
				notes.append("could not copy %s aside: %s (original left in place)" % [name, error_string(c)])
	if any_file:
		return {"ok": false, "data": null, "source": "", "notes": notes, "reason": "no usable save file"}
	var fresh := SaveSchema.create_template()
	SaveSchema.normalize(fresh, now)
	return {"ok": true, "data": fresh, "source": "new", "notes": notes, "reason": ""}


func _try_load(name: String, now: int) -> Dictionary:
	var text := FileAccess.get_file_as_string(_p(name))
	if text.is_empty():
		return {"ok": false, "reason": "empty or unreadable"}
	var parsed := SaveSchema.from_json(text)
	if not parsed["ok"]:
		return {"ok": false, "reason": parsed["reason"]}
	var data: Dictionary = parsed["data"]
	var m := SaveSchema.migrate(data)
	if m["status"] != "Ok":
		return {"ok": false, "reason": "%s: %s" % [m["status"], m["reason"]]}
	var n := SaveSchema.normalize(data, now)
	if not n["ok"]:
		return {"ok": false, "reason": n["hard_error"]}
	var problem := SaveSchema.check_invariants(data)
	if problem != "":
		return {"ok": false, "reason": "invariants after normalize: " + problem}
	return {"ok": true, "data": data, "notes": n["notes"]}
