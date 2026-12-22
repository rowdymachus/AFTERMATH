class_name ClientNet
extends RefCounted
## G3.0 ENet adapter, client side. Moves bytes; no world access.
## Channel 0 is reliable + ordered (transport contract in protocol.gd).

const CHANNEL := 0
const CHANNELS := 2

var host: ENetConnection
var peer: ENetPacketPeer
var connected := false


func connect_to(address: String, port: int) -> String:
	host = ENetConnection.new()
	var err := host.create_host(1, CHANNELS)
	if err != OK:
		return "could not create client host (error %d)" % err
	peer = host.connect_to_host(address, port, CHANNELS)
	if peer == null:
		return "could not start connecting to %s:%d" % [address, port]
	return ""


func send(msg: Dictionary) -> void:
	send_raw(Protocol.encode(msg))


## Test helper too: sends exactly these bytes (malformed / oversized / wrong version).
func send_raw(bytes: PackedByteArray) -> void:
	if peer != null and connected:
		peer.send(CHANNEL, bytes, ENetPacketPeer.FLAG_RELIABLE)


## Services the connection; returns events in order:
## {"kind":"connected"} · {"kind":"message","msg":{...}} · {"kind":"bad","reason"} · {"kind":"disconnected"}
func poll() -> Array:
	var out := []
	if host == null:
		return out
	for _i in 256:
		var ev: Array = host.service(0)
		var kind: int = ev[0]
		if kind == ENetConnection.EVENT_NONE or kind == ENetConnection.EVENT_ERROR:
			break
		match kind:
			ENetConnection.EVENT_CONNECT:
				connected = true
				# loopback: notice a dead or frozen server within seconds
				peer.set_timeout(1000, 2000, 4000)   # limit < min < max
				out.append({"kind": "connected"})
			ENetConnection.EVENT_DISCONNECT:
				connected = false
				out.append({"kind": "disconnected"})
			ENetConnection.EVENT_RECEIVE:
				var d := Protocol.decode_s2c(ev[1].get_packet())
				if d["ok"]:
					out.append({"kind": "message", "msg": d["msg"]})
				else:
					out.append({"kind": "bad", "reason": d["reason"]})
	return out


func flush() -> void:
	if host != null:
		host.flush()


func close() -> void:
	if host == null:
		return
	if peer != null and connected:
		peer.peer_disconnect()
		host.flush()
	host.destroy()
	host = null
	connected = false
