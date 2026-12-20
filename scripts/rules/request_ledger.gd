class_name RequestLedger
extends RefCounted
## Durable idempotency for network intents (ChatGPT reviews 2026-12-20).
##
## Request ids are "<epoch>:<n>":
##   - epoch: a positive integer ISSUED BY THE SERVER in the welcome (one per connection
##     of the session owner) and saved before it is sent, so it is never issued twice,
##     even across a server restart.
##   - n: a positive integer the client picks per logical action, increasing; a retry
##     (after a lost reply, a reconnect or a server restart) REUSES the same "<epoch>:<n>".
##
## Server rules, in order:
##   1. not "<int>:<int>", or an epoch never issued (>= next_epoch)  -> BadRequestId
##   2. recorded result for (epoch, n)                                -> answered from the
##      record (replayed), never executed again
##   3. epoch older than the retained epochs, or n <= that epoch's
##      eviction floor                                               -> RequestExpired,
##      never executed (an old retry can no longer be checked, so it is refused, not
##      treated as new)
##   4. otherwise                                                     -> new: executed
##
## Refusals: a request that changed nothing is NOT recorded. Retrying the same id after a
## refusal re-evaluates it (it may succeed later, e.g. after a cooldown); once it succeeds
## it is recorded and any further retry is a replay. A client that wants a NEW action
## must use a new n.
##
## Retention horizon (the guarantee is exactly-once INSIDE it, refused outside it):
## the last MAX_EPOCHS epochs, and in each the last MAX_RESULTS state-changing requests.

const FIELD := "applied_requests"
const VERSION := 2
const MAX_EPOCHS := 16
const MAX_RESULTS := 64
const MAX_INT := 999_999_999_999_999   ## 15 digits; ids stay far under the 128-char limit
const MAX_DIGITS := 15


static func _empty() -> Dictionary:
	return {"v": VERSION, "next_epoch": 1, "epochs": {}}


static func _led(save: Dictionary) -> Dictionary:
	if typeof(save.get(FIELD)) != TYPE_DICTIONARY or int(save[FIELD].get("v", 0)) != VERSION:
		save[FIELD] = _empty()
	return save[FIELD]


## Issues a new epoch for a (re)connecting session owner. The caller must SAVE before
## telling the client (so a restart can never reissue it).
static func issue_epoch(save: Dictionary) -> int:
	var led := _led(save)
	var e := int(led["next_epoch"])
	led["next_epoch"] = e + 1
	led["epochs"][str(e)] = {"floor": 0, "results": {}}
	while led["epochs"].size() > MAX_EPOCHS:
		var oldest := MAX_INT
		for k in led["epochs"]:
			oldest = mini(oldest, int(k))
		led["epochs"].erase(str(oldest))
	return e


## "<epoch>:<n>" -> {"e", "n"} or {} when malformed.
static func parse(rid: Variant) -> Dictionary:
	if typeof(rid) != TYPE_STRING or rid.length() > 2 * MAX_DIGITS + 1:
		return {}
	var parts: PackedStringArray = rid.split(":")
	if parts.size() != 2:
		return {}
	for p in parts:
		if p.is_empty() or p.length() > MAX_DIGITS or not p.is_valid_int() or p.begins_with("0") or p.begins_with("-") or p.begins_with("+"):
			return {}
	return {"e": parts[0].to_int(), "n": parts[1].to_int()}


## -> {"state": "bad"|"replay"|"expired"|"new", "result"?}
static func check(save: Dictionary, rid: Variant) -> Dictionary:
	var id := parse(rid)
	if id.is_empty():
		return {"state": "bad"}
	var led := _led(save)
	if id["e"] < 1 or id["e"] >= int(led["next_epoch"]):
		return {"state": "bad"}
	var ep: Variant = led["epochs"].get(str(id["e"]))
	if typeof(ep) != TYPE_DICTIONARY:
		return {"state": "expired"}          # issued once, no longer retained
	if ep["results"].has(str(id["n"])):
		return {"state": "replay", "result": ep["results"][str(id["n"])]["result"].duplicate()}
	if id["n"] <= int(ep["floor"]):
		return {"state": "expired"}
	return {"state": "new"}


## Records a state-changing result (call before the save that persists the change).
static func record(save: Dictionary, rid: String, result: Dictionary, now: int) -> void:
	var id := parse(rid)
	var ep: Dictionary = _led(save)["epochs"][str(id["e"])]
	ep["results"][str(id["n"])] = {"result": result.duplicate(), "at": now}
	while ep["results"].size() > MAX_RESULTS:
		var low := MAX_INT
		for k in ep["results"]:
			low = mini(low, int(k))
		ep["results"].erase(str(low))
		ep["floor"] = maxi(int(ep["floor"]), low)


## Load-time repair. Anything malformed is replaced by an EMPTY ledger whose next_epoch is
## kept if readable (so no epoch is ever reissued). Returns a note, "" when fine.
static func sanitize(save: Dictionary, now_ms: int = -1) -> String:
	var led: Variant = save.get(FIELD)
	if led == null:
		save[FIELD] = _empty()
		return ""
	if typeof(led) == TYPE_DICTIONARY and int(led.get("v", 0)) == VERSION and typeof(led.get("epochs")) == TYPE_DICTIONARY \
			and (typeof(led.get("next_epoch")) == TYPE_INT or typeof(led.get("next_epoch")) == TYPE_FLOAT) and int(led["next_epoch"]) >= 1:
		var bad := 0
		for k in led["epochs"].keys():
			var ep: Variant = led["epochs"][k]
			if not str(k).is_valid_int() or int(k) < 1 or int(k) >= int(led["next_epoch"]) or typeof(ep) != TYPE_DICTIONARY \
					or typeof(ep.get("results")) != TYPE_DICTIONARY:
				led["epochs"].erase(k)
				bad += 1
		led["next_epoch"] = int(led["next_epoch"])
		return "" if bad == 0 else "dropped %d malformed request-ledger epochs (their old retries now answer RequestExpired)" % bad
	# older (v1, rid->result) or garbage: start a fresh v2 ledger. Its epochs must never
	# reuse a number issued before the damage (an old delayed id would then run as NEW), so
	# the new range starts at a millisecond clock base, above every epoch issued before
	# (epochs grow by one per welcome; earlier ranges began at 1 or an earlier base). Old
	# ids below the base answer RequestExpired; nothing old is ever executed.
	if now_ms < 0:
		now_ms = int(Time.get_unix_time_from_system() * 1000.0)
	var fresh := _empty()
	fresh["next_epoch"] = clampi(now_ms, 1, MAX_INT / 2)
	fresh["reset_base"] = fresh["next_epoch"]
	save[FIELD] = fresh
	return "request ledger was not v%d; replaced by an empty one (old request ids are refused, never executed)" % VERSION
