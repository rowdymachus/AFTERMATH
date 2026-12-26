class_name LocalPlay
extends Node
## Client-side launcher for single-player over the real network path (lifecycle spec v0,
## G3 design page). Started by ClientMain with:
##   godot --path <project> -- --client --play-local [--name N] [--port-base P]
##        [--quit-after-welcome | --hold] [--test-drive STEPS] [--idle-stop-seconds S]
## It starts ONE child server process on the DEV world (ClientStopRequest.WORLD), waits
## until it is welcomed, and stops the child gracefully at the end. Rules:
##   - the client never opens world files and never falls back to standalone, whatever
##     happens to the server; it only reports what the child's exit code means
##   - port taken by something else (child exit 8): next port, up to TRIES
##   - quit: bye -> create-only stop request -> wait up to STOP_WAIT; a child still
##     running then is LEFT running (never killed: a kill is the crash path)
##   - a welcome counts only if it comes from OUR child (server_pid matches); a stop
##     request is only created for our own running child
##   - after the welcome the playable scene (NetScene) runs: inputs go out, the server's
##     positions and results come back; the client decides nothing
##   - connection lost while our child still runs: reconnect to the SAME child (pid checked
##     again) for up to RECONNECT_TIMEOUT; child gone: report and exit, never restart it
##   - stop requests need the native helper (NativeStop). Without it the request is
##     refused (NativeUnavailable): the child is left running and ends by its idle stop
##   - refused by our own child: a reason that will not change by waiting (REFUSED) is shown
##     at once and ends the launcher (exit 9); anything else is tried again
## Exit codes: 0 clean, 7 server stopped incomplete, 9 server refused / stopped / could
## not start, 11 not ready in time (stop requested), 12 server still running after the
## stop wait or stop refused (left running).

const READY_TIMEOUT := 15.0
const READY_TIMEOUT_WINDOWS := 40.0   # lock checks there start PowerShell, slow on old PCs
const STOP_WAIT := 10.0
const TRIES := 10
## The child ALWAYS gets a bounded idle stop, whatever the arguments say, so a child we can
## no longer stop (client killed, stop refused) can never run on forever.
const IDLE_MIN := 1.0
const IDLE_MAX := 600.0
const IDLE_DEFAULT := 60.0
const IDLE_NO_HELPER := 15.0    ## no stop helper (Windows): the child ends sooner by itself
const RECONNECT_TIMEOUT := 12.0
const EXIT_MEANING := {0: "stopped", 2: "world is open in another game", 3: "world could not be loaded",
	4: "bad arguments", 5: "lost the world lock", 6: "stop control refused (a stop request is already there, or a bad stop path)",
	7: "stopped but incomplete", 8: "port in use"}
## Refusals that waiting cannot change, in words for the player.
const REFUSED := {
	"ProfileUnreadable": "your saved player file in this world is damaged or does not fit it. Nothing was changed or deleted; the world itself is fine.",
	"WorldFull": "this world already has the most players it can hold.",
	"NameInUse": "another player in this world is already using your name.",
	"BadName": "the game server does not accept your player name.",
	"BadKey": "the game server does not accept your player key (the file dev_identity.key).",
	"Version": "the game and its server are different versions. Please update the game.",
}
## Why we were still waiting when the time ran out, if the server said so.
const WAITED_FOR := {
	"SaveFailed": "the game server cannot save the world right now. Another program may be using the save files, or the disk may be full.",
	"WorldBusy": "the game server cannot check the lock file of this world right now. Another program may be using the save files. Your saved player file is not the problem.",
	"ProfileBusy": "your saved player file is in use by another program. Please try again in a minute.",
	"AlreadyConnected": "you are already playing in this world in another window.",
}

var _name := "player"
var _port := 24700
var _test_child_delay := 0.0   ## test only: a slow server start-up, as seen on Windows
var _tries_left := TRIES
var _quit_after_welcome := false
var _hold := false
var _idle := IDLE_DEFAULT
var _pid := -1
var _key := ""
var _net: ClientNet
var _t := 0.0
var _since_start := 0.0
var _retry_in := 0.3
var _welcomed := false
var _phase := "starting"     # starting -> playing <-> reconnecting -> stopping
var _scene: NetScene
var _drive: PlayScript
var _greeted := false        ## welcomed on the CURRENT connection
var _why := ""
var _refusal := ""           ## the last reason our own server gave for not letting us in
## Set by scenes/play_local.tscn (started from the editor, no console to read):
var show_status := false        ## keep a failure on screen for a few seconds before exiting
var camera_kick := true         ## false: the scene starts without it (NetScene)
var lock_wait := 0.0            ## seconds to wait for the previous session's server to finish
var _restart_in := -1.0
var _exit_in := -1.0
var _exit_code := 0

signal status(text: String)     ## "" = playing


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var v := args[i + 1] if i + 1 < args.size() else ""
		match args[i]:
			"--name": _name = v; i += 1
			"--port-base": _port = v.to_int(); i += 1
			"--test-child-delay": _test_child_delay = v.to_float(); i += 1
			"--idle-stop-seconds": _idle = bounded_idle(v.to_float()); i += 1
		i += 1
	if not "--idle-stop-seconds" in args and not NativeStop.available():
		_idle = IDLE_NO_HELPER
	_quit_after_welcome = "--quit-after-welcome" in args
	_hold = "--hold" in args
	var di := args.find("--test-drive")
	if di >= 0 and di + 1 < args.size():
		_drive = PlayScript.new(args[di + 1])
	var me := DevIdentity.load_or_create()
	if not me["ok"]:
		_fail("cannot play: " + me["reason"])
		return
	_key = me["key"]
	get_tree().auto_accept_quit = false   # closing the window stops the server first
	_start_child()


static func bounded_idle(seconds: float) -> float:
	return clampf(seconds, IDLE_MIN, IDLE_MAX) if is_finite(seconds) and seconds > 0.0 else IDLE_DEFAULT


## Was the player already in the world? (The waiting screen words a failure by this.)
func was_playing() -> bool:
	return _welcomed


func _start_child() -> void:
	var project := ProjectSettings.globalize_path("res://").trim_suffix("/")
	var world := ClientStopRequest.world_dir()
	var child_args := ["--headless", "--path", project, "res://scenes/main.tscn", "--", "--server", "--world", world,
		"--port", str(_port), "--idle-stop-seconds", str(_idle)]
	if _test_child_delay > 0.0:
		child_args.append_array(["--test-startup-delay", str(_test_child_delay)])
	_pid = OS.create_process(OS.get_executable_path(), child_args)
	_since_start = 0.0
	_retry_in = 0.3
	print("[launcher] started server pid %d on 127.0.0.1:%d (world %s)" % [_pid, _port, world.get_file()])


## Nothing to play: say why, on screen too when there is no console, then exit 9.
func _fail(text: String) -> void:
	print("[launcher] ", text)
	_phase = "failed"
	if not show_status:
		get_tree().quit(9)
		return
	status.emit("Sorry: " + text)
	_exit_in = 8.0
	_exit_code = 9


## Ends the launcher; after a failure a player in the window is told why first.
func _end(code: int) -> void:
	var text: String = {"timeout": WAITED_FOR.get(_refusal, "the game server took too long to start. Please try again in a minute."),
		"refused": REFUSED.get(_refusal, ""),
		"lost": "the connection to the game server was lost."}.get(_why, "")
	if not show_status or text == "":
		get_tree().quit(code)
		return
	_phase = "failed"
	status.emit("Sorry: " + text)
	_exit_in = 8.0
	_exit_code = code


func _child_code() -> int:
	return OS.get_process_exit_code(_pid)


func _process(delta: float) -> void:
	_t += delta
	_since_start += delta
	if _exit_in > 0.0:
		_exit_in -= delta
		if _exit_in <= 0.0:
			get_tree().quit(_exit_code)
		return
	if _restart_in > 0.0:
		_restart_in -= delta
		if _restart_in <= 0.0:
			_start_child()
		return
	match _phase:
		"starting", "playing", "reconnecting":
			_tick_connection(delta)
			if _phase == "playing" and _drive != null:
				_run_drive(delta)
		"stopping":
			_tick_stopping(delta)


func _tick_connection(delta: float) -> void:
	if not OS.is_process_running(_pid):
		var code := _child_code()
		if _net != null:
			_net.close()
			_net = null
		if _phase == "starting" and code == 8 and _tries_left > 1:
			_tries_left -= 1
			print("[launcher] port %d is in use, trying %d" % [_port, _port + 1])
			_port += 1
			_start_child()
			return
		if _phase == "starting" and code == 2 and _t < lock_wait:
			print("[launcher] the world is still in use (previous session finishing?); trying again")
			status.emit("The last session is still saving. Starting in a moment...")
			_restart_in = 2.0
			_port += 1        # the previous server may still answer on the old one
			return
		var text := "server %s (exit %d: %s); not playing, no local fallback" % [
			"could not start" if not _welcomed else "stopped", code, EXIT_MEANING.get(code, "unexpected")]
		_fail(text)
		return
	if _net == null:
		_retry_in -= delta
		if _retry_in > 0.0:
			return
		_net = ClientNet.new()
		_net.connect_to("127.0.0.1", _port)
	for ev in _net.poll():
		match ev["kind"]:
			"connected":
				_net.send({"type": "hello", "name": _name, "key": _key})
			"message":
				var m: Dictionary = ev["msg"]
				if m["type"] == "welcome" and not _greeted:
					# Only OUR child counts. Something else may already listen on this
					# port (found by tests/lifecycle.sh: the client was welcomed by a
					# foreign server and then asked the wrong world to stop).
					if int(m.get("server_pid", -1)) != _pid:
						_leave_other_server(m)
						return
					print("[client] %s as %s by the local server (pid %d, port %d)" % ["welcomed back" if _welcomed else "welcomed",
						str(m.get("name")), _pid, _port])
					_welcomed = true
					_greeted = true
					_phase = "playing"
					if _quit_after_welcome:
						_begin_stop("quit")
						return
					if _scene == null:
						_scene = NetScene.new()
						_scene.name = "NetScene"
						_scene.camera_kick = camera_kick
						_scene.send.connect(func(msg: Dictionary) -> void: if _net != null: _net.send(msg))
						add_child(_scene)
					_scene.on_welcome(m)
					status.emit("")
				elif _greeted and _scene != null and m["type"] in ["correct", "result", "world"]:
					_scene.on_message(m)
				elif m["type"] == "refuse":
					_on_refused(m)
					if _net == null or _phase == "stopping":
						return
			"disconnected":
				_net.close()
				_net = null
				if _greeted:
					_lost("disconnected")
					return
				_retry_in = 0.5      # server not listening yet (or still busy): try again
	var ready_limit := READY_TIMEOUT_WINDOWS if OS.get_name() == "Windows" else READY_TIMEOUT
	if _phase == "starting" and _since_start > ready_limit:
		print("[launcher] server not ready after %.0f s" % ready_limit)
		_begin_stop("timeout")
	elif _phase == "reconnecting" and _t > RECONNECT_TIMEOUT:
		print("[launcher] could not reconnect within %.0f s" % RECONNECT_TIMEOUT)
		_begin_stop("lost")


## Something else answered on our port (or our own previous server).
func _leave_other_server(m: Dictionary) -> void:
	print("[launcher] port %d answered by another server (pid %s), not ours; disconnecting" % [_port, str(m.get("server_pid"))])
	if _net != null:
		_net.send({"type": "bye"})
		_net.flush()
		_net.close()
		_net = null
	# Never knock on that port again: every visit resets the other server's idle stop, and if
	# it is our own previous server we would wait for it forever (owner's PC, 2026-12-23). Our
	# child cannot have this port, so it ends by itself; the next one gets a new port.
	_retry_in = INF


## A server refused us. Only our own child's answer says anything about us; a reason that
## waiting cannot change is told to the player at once.
func _on_refused(m: Dictionary) -> void:
	print("[client] refused: ", str(m.get("reason")))
	if not m.has("server_pid"):
		return
	if int(m["server_pid"]) != _pid:
		_leave_other_server(m)
		return
	_refusal = str(m.get("reason"))
	if not REFUSED.has(_refusal):
		return                       # temporary: the disconnect that follows tries again
	print("[launcher] cannot play: ", REFUSED[_refusal])
	status.emit("Sorry: " + REFUSED[_refusal])
	_begin_stop("refused")


## The connection is gone but our child may still run: keep the scene, try again.
func _lost(how: String) -> void:
	print("[client] connection to the local server lost (%s); reconnecting" % how)
	_greeted = false
	_phase = "reconnecting"
	_t = 0.0
	_retry_in = 0.3
	_scene.on_lost()


func _run_drive(delta: float) -> void:
	match _drive.tick(_scene, delta):
		"quit":
			_begin_stop("quit")
		"close":
			get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
		"drop":
			_net.close()
			_net = null
			_lost("test drop")


func _notification(what: int) -> void:
	if what != NOTIFICATION_WM_CLOSE_REQUEST or _phase == "stopping":
		return
	if _exit_in > 0.0 or _restart_in > 0.0:
		get_tree().quit(9)       # no child of ours is running
		return
	_begin_stop("quit")


func _begin_stop(why: String) -> void:
	if _net != null:
		_net.send({"type": "bye"})
		_net.flush()
	var r := ClientStopRequest.request_stop()
	print("[launcher] stop requested (%s): created=%s %s via=%s" % [why, r["created"], r["reason"], r.get("via", "?")])
	_phase = "stopping"
	_t = 0.0
	_why = why
	if _scene != null:
		_scene.online = false
	if r["reason"] == "NativeUnavailable":
		print("[launcher] stop refused: the native stop helper is not available here. Server pid %d is left running (not killed); it saves and ends by itself after %.0f s without a player" % [_pid, _idle])
		if _net != null:
			_net.close()
			_net = null
		_end({"timeout": 11, "refused": 9}.get(why, 12))


func _tick_stopping(_delta: float) -> void:
	if _net != null:
		_net.poll()
	if not OS.is_process_running(_pid):
		var code := _child_code()
		if _net != null:
			_net.close()
		print("[launcher] server exited %d (%s)" % [code, EXIT_MEANING.get(code, "unexpected")])
		if _why == "timeout":
			_end(11)
		elif _why in ["lost", "refused"]:
			_end(9)
		else:
			get_tree().quit(0 if code == 0 else (7 if code == 7 else 9))
		return
	if _t > STOP_WAIT:
		print("[launcher] server pid %d still running after %.0f s; left running (not killed)" % [_pid, STOP_WAIT])
		if _net != null:
			_net.close()
		get_tree().quit(12)
