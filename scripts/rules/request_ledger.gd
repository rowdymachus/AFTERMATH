class_name RequestLedger
extends RefCounted
## Durable idempotency for network intents (ChatGPT review 2026-12-20: exactly-once
## across reconnect and restart). The client gives every logical action a random request
## id ("rid") and REUSES it when it retries after a lost reply, a reconnect or a server
## restart. The server records the result of every request that CHANGED state, in the
## player's save, in the SAME commit as the change. A rid already recorded is answered
## from the record and never executed again. Refusals change nothing and are not
## recorded, so a refused request may be retried (and re-checked) with the same rid.

const FIELD := "applied_requests"
const MAX_ENTRIES := 256          ## oldest records are dropped first (by "n")
const RID_MIN := 16
const RID_MAX := 64


static func valid_rid(rid: Variant) -> bool:
	if typeof(rid) != TYPE_STRING or rid.length() < RID_MIN or rid.length() > RID_MAX:
		return false
	for c in rid:
		if not c in "0123456789abcdef":
			return false
	return true


## The recorded result for rid, or {} when it was never applied.
static func lookup(save: Dictionary, rid: String) -> Dictionary:
	var led: Variant = save.get(FIELD)
	if typeof(led) != TYPE_DICTIONARY or not led.has(rid):
		return {}
	var e: Variant = led[rid]
	return e["result"].duplicate() if typeof(e) == TYPE_DICTIONARY and typeof(e.get("result")) == TYPE_DICTIONARY else {}


## Records a state-changing result for rid (call before the save that persists it).
static func record(save: Dictionary, rid: String, result: Dictionary, now: int) -> void:
	if typeof(save.get(FIELD)) != TYPE_DICTIONARY:
		save[FIELD] = {}
	var led: Dictionary = save[FIELD]
	var n := 0
	for k in led:
		n = maxi(n, int(led[k].get("n", 0)))
	led[rid] = {"result": result.duplicate(), "at": now, "n": n + 1}
	while led.size() > MAX_ENTRIES:
		var oldest := ""
		var low := INF
		for k in led:
			if float(led[k].get("n", 0)) < low:
				low = float(led[k].get("n", 0))
				oldest = k
		led.erase(oldest)


## Load-time repair: a malformed ledger is replaced by an empty one (returns a note).
static func sanitize(save: Dictionary) -> String:
	if not save.has(FIELD):
		save[FIELD] = {}
		return ""
	var led: Variant = save[FIELD]
	if typeof(led) != TYPE_DICTIONARY:
		save[FIELD] = {}
		return "applied_requests was not a dictionary; reset (retries of old requests may run again)"
	var bad := []
	for k in led:
		if not valid_rid(k) or typeof(led[k]) != TYPE_DICTIONARY or typeof(led[k].get("result")) != TYPE_DICTIONARY:
			bad.append(k)
	for k in bad:
		led.erase(k)
	return "" if bad.is_empty() else "dropped %d malformed applied_requests entries" % bad.size()
