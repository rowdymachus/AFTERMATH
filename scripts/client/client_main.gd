class_name ClientMain
extends Node
## Networked client process (G3.0). Started with
##   godot --path <project> -- --client [--server-address 127.0.0.1] [--port N]
## It claims the "client" role first, so this process can never open a world store
## (SplitSaveStore is inert in this role). This script and everything it uses must not
## reference the store, the save backend, GameSession or WorldAdapter;
## tests/unit/test_server_boundary.gd scans for that. No network yet: the hello/welcome
## handshake is the next G3.0 step, so today the client only starts and reports.

func _ready() -> void:
	if not StoreAuthority.claim("client"):
		print("[client] exit 4: process role already '%s'" % StoreAuthority.role())
		get_tree().quit(4)
		return
	var args := OS.get_cmdline_user_args()
	print("[client] started role=%s (no world access; network handshake not implemented yet)" % StoreAuthority.role())
	if "--quit" in args:
		get_tree().quit(0)
