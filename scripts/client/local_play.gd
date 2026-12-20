class_name LocalPlay
extends Node
## Client-side launcher for single-player over the real network path (lifecycle spec v0,
## G3 design page). Started by ClientMain with:
##   godot --path <project> -- --client --play-local [--name N] [--port-base P]
##        [--quit-after-welcome | --hold] [--idle-stop-seconds S]
## It starts ONE child server process on the DEV world (ClientStopRequest.WORLD), waits
## until it is welcomed, and stops the child gracefully at the end. Rules:
##   - the client never opens world files and never falls back to standalone, whatever
##     happens to the server; it only reports what the child's exit code means
##   - port taken by something else (child exit 8): next port, up to TRIES
##   - quit: bye -> create-only stop request -> wait up to STOP_WAIT; a child still
##     running then is LEFT running (never killed: a kill is the crash path)
##   - a welcome counts only if it comes from OUR child (server_pid matches); a stop
##     request is only created for our own running child
## No gameplay is sent: hello/welcome only.
## Exit codes: 0 clean, 7 server stopped incomplete, 9 server refused / stopped / could
## not start, 11 not ready in time (stop requested), 12 server still running after the
## stop wait (left running).

const READY_TIMEOUT := 15.0
const STOP_WAIT := 10.0
const TRIES := 10
const EXIT_MEANING := {0: "stopped", 2: "world is open in another game", 3: "world could not be loaded",
	4: "bad arguments", 5: "lost the world lock", 6: "stop control refused (a stop request is already there, or a bad stop path)",
	7: "stopped but incomplete", 8: "port in use"}

var _name := "player"
var _port := 24700
var _tries_left := TRIES
var _quit_after_welcome := false
var _hold := false
var _idle := 60.0
var _pid := -1
var _net: ClientNet
var _t := 0.0
var _since_start := 0.0
var _retry_in := 0.3
var _welcomed := false
var _phase := "starting"     # starting -> playing -> stopping


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var v := args[i + 1] if i + 1 < args.size() else ""
		match args[i]:
			"--name": _name = v; i += 1
			"--port-base": _port = v.to_int(); i += 1
			"--idle-stop-seconds": _idle = v.to_float(); i += 1
		i += 1
	_quit_after_welcome = "--quit-after-welcome" in args
	_hold = "--hold" in args
	_start_child()


func _start_child() -> void:
	var project := ProjectSettings.globalize_path("res://").trim_suffix("/")
	var world := ClientStopRequest.world_dir()
	var child_args := ["--headless", "--path", project, "--", "--server", "--world", world,
		"--port", str(_port), "--idle-stop-seconds", str(_idle)]
	_pid = OS.create_process(OS.get_executable_path(), child_args)
	_since_start = 0.0
	_retry_in = 0.3
	print("[launcher] started server pid %d on 127.0.0.1:%d (world %s)" % [_pid, _port, world.get_file()])


func _child_code() -> int:
	return OS.get_process_exit_code(_pid)


func _process(delta: float) -> void:
	_t += delta
	_since_start += delta
	match _phase:
		"starting", "playing":
			_tick_connection(delta)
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
		print("[launcher] server %s (exit %d: %s); not playing, no local fallback" % [
			"could not start" if not _welcomed else "stopped", code, EXIT_MEANING.get(code, "unexpected")])
		get_tree().quit(9)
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
				var key := Crypto.new().generate_random_bytes(16).hex_encode()
				_net.send({"type": "hello", "name": _name, "key": key})
			"message":
				var m: Dictionary = ev["msg"]
				if m["type"] == "welcome" and not _welcomed:
					# Only OUR child counts. Something else may already listen on this
					# port (found by tests/lifecycle.sh: the client was welcomed by a
					# foreign server and then asked the wrong world to stop).
					if int(m.get("server_pid", -1)) != _pid:
						print("[launcher] port %d answered by another server (pid %s), not ours; disconnecting" % [_port, str(m.get("server_pid"))])
						_net.send({"type": "bye"})
						_net.flush()
						_net.close()
						_net = null
						_retry_in = 0.5
						return
					_welcomed = true
					_phase = "playing"
					print("[client] welcomed as %s by the local server (pid %d, port %d)" % [str(m.get("name")), _pid, _port])
					if _quit_after_welcome:
						_begin_stop("quit")
						return
				elif m["type"] == "refuse":
					print("[client] refused: ", str(m.get("reason")))
			"disconnected":
				_net.close()
				_net = null
				if _welcomed:
					print("[client] disconnected from the local server; waiting for it to finish")
					_phase = "stopping"
					_t = 0.0
					return
				_retry_in = 0.5      # server not listening yet: try again
	if _phase == "starting" and _since_start > READY_TIMEOUT:
		print("[launcher] server not ready after %.0f s" % READY_TIMEOUT)
		_begin_stop("timeout")


func _begin_stop(why: String) -> void:
	if _net != null:
		_net.send({"type": "bye"})
		_net.flush()
	var r := ClientStopRequest.request_stop()
	print("[launcher] stop requested (%s): created=%s %s via=%s" % [why, r["created"], r["reason"], r.get("via", "?")])
	_phase = "stopping"
	_t = 0.0
	set_meta("why", why)


func _tick_stopping(_delta: float) -> void:
	if _net != null:
		_net.poll()
	if not OS.is_process_running(_pid):
		var code := _child_code()
		if _net != null:
			_net.close()
		print("[launcher] server exited %d (%s)" % [code, EXIT_MEANING.get(code, "unexpected")])
		if get_meta("why", "") == "timeout":
			get_tree().quit(11)
		elif not has_meta("why"):
			get_tree().quit(9)      # the server went away on its own
		else:
			get_tree().quit(0 if code == 0 else (7 if code == 7 else 9))
		return
	if _t > STOP_WAIT:
		print("[launcher] server pid %d still running after %.0f s; left running (not killed)" % [_pid, STOP_WAIT])
		if _net != null:
			_net.close()
		get_tree().quit(12)
