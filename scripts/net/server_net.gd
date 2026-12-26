class_name ServerNet
extends Node
## G3.0 ENet adapter, server side: hello/welcome, plus the approved network intents
## (harvest only, owner approval 2026-12-20) handed to ServerMain.network_request().
## Any other intent kind is answered NotAvailable by ServerMain's gate. Movement inputs
## go to ServerMain.network_move() (approval 2026-12-20). The adapter never touches the session or files itself. Created only by ServerMain (role "server"); the
## standalone game never creates one.
##
## Transport contract (protocol.gd): ENetConnection, channel 0 = reliable + ordered for
## every client->server packet. Each received packet goes, unmodified and in arrival
## order, to that peer's own PeerGuard.admit() and is finished before the next packet.
## Every connection gets a FRESH PeerGuard (nothing carries over a reconnect).
## Logging is bounded: one "refused:" summary per peer per Protocol.LOG_INTERVAL, plus
## one closing summary per connection; packet text is never logged.

const CHANNEL := 0
const CHANNELS := 2                  ## 0 reliable ordered (contract), 1 reserved for moves
const MAX_PEERS := 8
const HELLO_TIMEOUT := 5.0
const PEER_TIMEOUT_MS := 2000       ## a silent peer is dropped after ~2-4 s (loopback only)           ## a peer that has not said hello by then is dropped
const BIND_ADDRESS := "127.0.0.1"    ## loopback only (G3 decision: local/LAN, nothing public)

var server: ServerMain
var host: ENetConnection
var port := 0
var _peers := {}                     ## ENetPacketPeer -> {"guard", "since", "name", "id"}
var _next_id := 1
var _draining := false


## Returns "" on success, else why the port could not be opened.
func open(p: int) -> String:
	host = ENetConnection.new()
	var err := host.create_host_bound(BIND_ADDRESS, p, MAX_PEERS, CHANNELS)
	if err != OK:
		host = null
		return "could not listen on %s:%d (error %d)" % [BIND_ADDRESS, p, err]
	port = p
	print("[net] listening on %s:%d (loopback DEV)" % [BIND_ADDRESS, p])
	return ""


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func _process(_delta: float) -> void:
	if host == null:
		return
	var now := _now()
	for _i in 256: # bounded work per frame
		var ev: Array = host.service(0)
		var kind: int = ev[0]
		if kind == ENetConnection.EVENT_NONE or kind == ENetConnection.EVENT_ERROR:
			break
		var peer: ENetPacketPeer = ev[1]
		match kind:
			ENetConnection.EVENT_CONNECT:
				# loopback: notice a vanished client within seconds, not ENet's default ~30 s
				peer.set_timeout(PEER_TIMEOUT_MS / 2, PEER_TIMEOUT_MS, PEER_TIMEOUT_MS * 2)   # limit < min < max
				_peers[peer] = {"guard": Protocol.PeerGuard.new(), "since": now, "name": "", "player": "", "id": _next_id}
				print("[net] peer %d connected" % _next_id)
				_next_id += 1
			ENetConnection.EVENT_DISCONNECT:
				_closed(peer, "left")
			ENetConnection.EVENT_RECEIVE:
				var bytes := peer.get_packet()
				if _peers.has(peer):
					_receive(peer, bytes, now)
	for peer in _peers.keys():
		var p: Dictionary = _peers[peer]
		if p["name"] == "" and now - p["since"] > HELLO_TIMEOUT:
			_drop(peer, "HelloTimeout")
			continue
		var line: String = p["guard"].take_log_line(now)
		if line != "":
			print("[net] peer %d %s" % [p["id"], line])


func _receive(peer: ENetPacketPeer, bytes: PackedByteArray, now: float) -> void:
	var p: Dictionary = _peers[peer]
	var guard: Protocol.PeerGuard = p["guard"]
	var d := guard.admit(bytes, now)
	match d["action"]:
		"disconnect":
			_drop(peer, d["reason"])
		"drop":
			pass # counted by the guard, summarised by take_log_line
		"replay", "reply":
			var r: Dictionary = d["result"].duplicate()
			r["type"] = "result"
			_send(peer, r)
		"handle":
			var msg: Dictionary = d["msg"]
			match msg["type"]:
				"hello":
					var g := server.greet(msg["name"], msg["key"], _names_in_use())
					if not g["ok"]:
						_drop(peer, g["reason"])
						return
					p["name"] = msg["name"]
					p["player"] = g["player"]
					_send(peer, {"type": "welcome", "name": msg["name"], "peer": p["id"], "server_pid": OS.get_process_id(),
						"you": server.snapshot_for(g["player"]), "epoch": g["epoch"]})
					print("[net] peer %d welcomed" % p["id"])
				"bye":
					_drop(peer, "Bye")
				"intent":
					# Only the approved network intents reach the server (harvest, owner
					# approval 2026-12-20); ServerMain.network_gate decides, the session
					# validates. The result is cached by seq, so a resent seq is replayed
					# from the cache and never executed twice.
					var res: Dictionary = server.network_request(p["player"], msg["intent"])
					var out := {"seq": msg["seq"], "ok": res["ok"], "reason": res["reason"]}
					for k in ["item_id", "quantity", "remaining", "replayed", "saved"]:
						if res.has(k):
							out[k] = res[k]
					guard.remember(msg["seq"], out, now)
					var r := out.duplicate()
					r["type"] = "result"
					_send(peer, r)
					if res["ok"] and res.has("remaining") and not res.get("replayed", false):
						tell_nodes(peer)
				"move":
					# an INPUT (direction + duration); the server integrates and answers with
					# the authoritative position. Not seq-cached: n ordering is in ServerMotion.
					var mv: Dictionary = server.network_move(p["player"], msg)
					var pos: Vector3 = mv["pos"]
					_send(peer, {"type": "correct", "n": msg["n"], "ok": mv["ok"], "reason": mv["reason"],
						"pos": [snappedf(pos.x, 0.001), snappedf(pos.y, 0.001), snappedf(pos.z, 0.001)]})


func _names_in_use() -> Array:
	var out := []
	for peer in _peers:
		if _peers[peer]["name"] != "":
			out.append(_peers[peer]["name"])
	return out


## A shared change (units left on a tree) goes to every other welcomed player.
func _tell_others(except: ENetPacketPeer, msg: Dictionary) -> void:
	for peer in _peers:
		if peer != except and _peers[peer]["name"] != "":
			_send(peer, msg)


## Units left on the shared nodes, after a harvest (`except` has its result) or a regrowth.
func tell_nodes(except: ENetPacketPeer = null) -> void:
	_tell_others(except, {"type": "world", "nodes": server.world_nodes()})


## A save that had failed is now on disk, with everything that was waiting. Same "world"
## message as above (an older client ignores the extra field).
func tell_saved() -> void:
	_tell_others(null, {"type": "world", "saved": true})


func _send(peer: ENetPacketPeer, msg: Dictionary) -> void:
	peer.send(CHANNEL, Protocol.encode(msg), ENetPacketPeer.FLAG_RELIABLE)


## Tell the peer why (reliable, delivered before the disconnect), then close it.
func _drop(peer: ENetPacketPeer, reason: String) -> void:
	if not _peers.has(peer):
		return
	# reason is one of our own constants (PeerGuard / ServerMain), never packet text; the pid
	# lets a launcher tell its own server from another one on the same port (as in welcome)
	_send(peer, {"type": "refuse", "reason": reason, "server_pid": OS.get_process_id()})
	peer.peer_disconnect_later()
	_closed(peer, reason)


func _closed(peer: ENetPacketPeer, why: String) -> void:
	if not _peers.has(peer):
		return
	var p: Dictionary = _peers[peer]
	var g: Protocol.PeerGuard = p["guard"]
	var summary := ""
	if not g.counts.is_empty():
		var keys := g.counts.keys()
		keys.sort()
		var parts: Array[String] = []
		for k in keys:
			parts.append("%s=%d" % [k, g.counts[k]])
		summary = " refused: " + ", ".join(parts)
	print("[net] peer %d closed (%s)%s" % [p["id"], why, summary])
	_peers.erase(peer)
	server.peer_left(p["player"])


func peer_count() -> int:
	return _peers.size()


## Graceful stop, step 1: every connected peer is told ShuttingDown and closed. New
## connections are still serviced (and refused) until close() so nothing hangs.
func begin_drain() -> void:
	_draining = true
	for peer in _peers.keys():
		_drop(peer, "ShuttingDown")
	if host != null:
		host.flush()


## Graceful stop, last step: flush what is queued and release the port.
func close() -> void:
	if host == null:
		return
	host.flush()
	for peer in host.get_peers():
		peer.peer_disconnect_now()
	host.destroy()
	host = null
	print("[net] closed")
