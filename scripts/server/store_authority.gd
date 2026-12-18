class_name StoreAuthority
extends RefCounted
## Which role this PROCESS plays, decided once at startup (G3 server boundary).
##   "server"      the authoritative server: the only role that may open a world store
##   "standalone"  TEMPORARY legacy mode: the G2 single-process game (server + client in
##                 one process). It is NOT the authoritative networked architecture, gets
##                 no network transport, and is removed once the networked client can
##                 play the whole Heartland slice through the server (removal condition).
##   "client"      a networked client: never opens world, player or journal files
## A role can be claimed once; a later claim of a DIFFERENT role is refused, so client
## code cannot promote itself. SplitSaveStore checks may_open_store() in its constructor
## and is inert (every call refuses) in any other role.

const META := "aftermath_process_role"
const ROLES := ["server", "standalone", "client"]


## Returns true if this process now has `role` (claimed now or already).
static func claim(role: String) -> bool:
	if not role in ROLES:
		return false
	var current: Variant = Engine.get_meta(META, "")
	if current == "":
		Engine.set_meta(META, role)
		return true
	return current == role


static func role() -> String:
	return str(Engine.get_meta(META, ""))


static func may_open_store() -> bool:
	return role() in ["server", "standalone"]


## Unit tests only (tests/cli.gd runs every role's tests in one process). Never called
## by game code; tests/unit/test_server_boundary.gd checks game code does not call it.
static func _set_role_for_tests(r: String) -> void:
	Engine.set_meta(META, r)
