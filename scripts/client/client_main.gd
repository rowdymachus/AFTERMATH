class_name ClientMain
extends Node
## Networked client process (G3.0). Started with
##   godot --path <project> -- --client [--quit]                         (start, report, exit)
##   godot --path <project> -- --client --port N [--address 127.0.0.1] [--name NAME]
##        [--quit-after-welcome]                                         (hello/welcome)
##   godot --path <project> -- --client --play-local ...   (starts its own local server: LocalPlay)
## It claims the "client" role first, so this process can never open a world store
## (SplitSaveStore is inert in this role). This script and everything it uses must not
## reference the store, the save backend, GameSession or WorldAdapter;
## tests/unit/test_server_boundary.gd scans for that.
## Network: with --port only hello/welcome; --play-local runs the playable scene. The key is a random per-run dev key
## for now (identity key files come with the next step; see ARCHITECTURE).
## Exit codes: 0 ok, 4 role refused, 9 refused or disconnected before welcome,
## 10 could not connect within CONNECT_TIMEOUT.

const CONNECT_TIMEOUT := 5.0

var net: ClientNet
var _name := "player"
var _key := ""
var _quit_after_welcome := false
var _welcomed := false
var _started := 0.0
var _bye_left := -1.0


func _ready() -> void:
	if not StoreAuthority.claim("client"):
		print("[client] exit 4: process role already '%s'" % StoreAuthority.role())
		get_tree().quit(4)
		return
	var args := OS.get_cmdline_user_args()
	if "--play-local" in args:
		var lp := LocalPlay.new()
		lp.name = "LocalPlay"
		add_child(lp)
		return
	if "--request-stop-only" in args:   # test/tool helper: the capability alone
		var w := 0.0
		var wi := args.find("--test-request-window")
		if wi >= 0 and wi + 1 < args.size():
			w = args[wi + 1].to_float()
		var r := ClientStopRequest._request(w) if w > 0.0 else ClientStopRequest.request_stop()
		print("[client] stop request created=%s reason=%s via=%s path=%s" % [r["created"], r["reason"], r.get("via", "?"), ClientStopRequest.stop_path()])
		get_tree().quit(0)
		return
	var port := 0
	var address := "127.0.0.1"
	var i := 0
	while i < args.size():
		var v := args[i + 1] if i + 1 < args.size() else ""
		match args[i]:
			"--port": port = v.to_int(); i += 1
			"--address": address = v; i += 1
			"--name": _name = v; i += 1
		i += 1
	_quit_after_welcome = "--quit-after-welcome" in args
	if port == 0:
		print("[client] started role=%s (no world access; not connecting: no --port)" % StoreAuthority.role())
		if "--quit" in args:
			get_tree().quit(0)
		return
	var me := DevIdentity.load_or_create()
	if not me["ok"]:
		print("[client] exit 9: ", me["reason"])
		get_tree().quit(9)
		return
	_key = me["key"]
	net = ClientNet.new()
	var err := net.connect_to(address, port)
	if err != "":
		print("[client] exit 10: ", err)
		get_tree().quit(10)
		return
	_started = Time.get_ticks_msec() / 1000.0
	print("[client] started role=%s connecting to %s:%d" % [StoreAuthority.role(), address, port])


func _process(delta: float) -> void:
	if net == null:
		return
	if _bye_left >= 0.0:
		net.poll()
		_bye_left -= delta
		if _bye_left < 0.0:
			net.close()
			print("[client] closed")
			get_tree().quit(0)
		return
	for ev in net.poll():
		match ev["kind"]:
			"connected":
				net.send({"type": "hello", "name": _name, "key": _key})
			"message":
				var m: Dictionary = ev["msg"]
				if m["type"] == "welcome":
					_welcomed = true
					print("[client] welcomed as %s (peer %d)" % [str(m.get("name")), int(m.get("peer", 0))])
					if _quit_after_welcome:
						net.send({"type": "bye"})
						net.flush()
						_bye_left = 0.3
						return
				elif m["type"] == "refuse":
					print("[client] refused: ", str(m.get("reason")))
			"bad":
				print("[client] ignored a malformed server packet (%s)" % ev["reason"])
			"disconnected":
				print("[client] disconnected by server (welcomed=%s)" % _welcomed)
				net.close()
				get_tree().quit(0 if _welcomed else 9)
				return
	if not net.connected and not _welcomed and Time.get_ticks_msec() / 1000.0 - _started > CONNECT_TIMEOUT:
		print("[client] exit 10: no connection within %.0f s" % CONNECT_TIMEOUT)
		net.close()
		get_tree().quit(10)
