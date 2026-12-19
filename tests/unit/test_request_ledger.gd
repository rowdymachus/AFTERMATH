extends UnitTest
## Durable request ids: exactly-once across reconnect and restart (RequestLedger).

const RID_A := "0123456789abcdef0123456789abcdef"
const RID_B := "fedcba9876543210fedcba9876543210"


func test_l01_request_ids() -> bool:
	check(RequestLedger.valid_rid(RID_A))
	check(RequestLedger.valid_rid("0123456789abcdef"), "16 hex chars is the minimum")
	for bad in [null, 5, "", "0123456789abcde", "0123456789ABCDEF", "g123456789abcdef", "x".repeat(65), "0123456789abcdef ", "../../../../etc/pass"]:
		check(not RequestLedger.valid_rid(bad), "refused: %s" % str(bad))
	return true


func test_l02_record_and_lookup() -> bool:
	var save := SaveSchema.create_template()
	check(RequestLedger.lookup(save, RID_A).is_empty(), "nothing recorded yet")
	RequestLedger.record(save, RID_A, {"ok": true, "reason": "", "remaining": 3}, 1000)
	var r := RequestLedger.lookup(save, RID_A)
	check(r["ok"] and r["remaining"] == 3, str(r))
	r["remaining"] = 99
	check_eq(RequestLedger.lookup(save, RID_A)["remaining"], 3, "lookup returns a copy:")
	check(RequestLedger.lookup(save, RID_B).is_empty(), "another rid is unknown")
	check_eq(SaveSchema.check_invariants(save), "", "a save with a ledger is still valid:")
	return true


func test_l03_bounded_oldest_dropped_first() -> bool:
	var save := SaveSchema.create_template()
	for i in RequestLedger.MAX_ENTRIES + 10:
		RequestLedger.record(save, "%032x" % (i + 1), {"ok": true, "reason": "", "i": i}, 1000 + i)
	check_eq(save[RequestLedger.FIELD].size(), RequestLedger.MAX_ENTRIES)
	check(RequestLedger.lookup(save, "%032x" % 1).is_empty(), "the oldest is dropped")
	check_eq(RequestLedger.lookup(save, "%032x" % (RequestLedger.MAX_ENTRIES + 10))["i"], RequestLedger.MAX_ENTRIES + 9, "the newest is kept:")
	return true


func test_l04_sanitize_on_load() -> bool:
	var a := {}
	check_eq(RequestLedger.sanitize(a), "", "missing -> empty, no note")
	check_eq(a[RequestLedger.FIELD], {})
	var b := {RequestLedger.FIELD: "garbage"}
	check(RequestLedger.sanitize(b) != "", "not a dictionary -> reset with a note")
	check_eq(b[RequestLedger.FIELD], {})
	var c := {RequestLedger.FIELD: {RID_A: {"result": {"ok": true}}, "BAD": {"result": {}}, RID_B: 7}}
	check(RequestLedger.sanitize(c).begins_with("dropped 2"), "bad keys/entries dropped")
	check_eq(c[RequestLedger.FIELD].keys(), [RID_A])
	return true


func test_l05_ledger_lives_in_the_player_file() -> bool:
	var combined := SaveSchema.create_template()
	RequestLedger.record(combined, RID_A, {"ok": true, "reason": ""}, 1000)
	var parts := SplitSaveStore.split(combined, "local")
	check(parts["player"].has(RequestLedger.FIELD), "player doc holds the ledger")
	check(not parts["world"].has(RequestLedger.FIELD), "world doc does not")
	var back := SplitSaveStore.join(parts["world"], parts["player"])
	check(not RequestLedger.lookup(back, RID_A).is_empty(), "join brings it back")
	return true


func test_l06_competing_requests_for_the_last_unit() -> bool:
	# Two eligible harvests for oak_1's LAST unit, decided strictly in order by the
	# single-threaded session: exactly one changes state, the other is refused, and a
	# replay of the winner's rid would be answered from the record (server side).
	var save := SaveSchema.create_template()
	save["inventory"] = [{"item_id": "axe_basic", "quantity": 1}]
	save["resources"] = {"oak_1": {"remaining": 1, "regrow_at": 0}}
	SaveSchema.normalize(save, 1)
	var t := [100.0]
	var s := GameSession.new(save)
	s.clock = func() -> float: return t[0]
	s.wall_clock = func() -> int: return 1_800_000_000
	s.player_position_provider = func() -> Vector3: return Vector3(5, 0, 0)
	s.register_node("oak_1", "oak_tree", Vector3(6, 0, 0))
	var first := s.handle_intent({"kind": "harvest", "node_id": "oak_1"})
	var second := s.handle_intent({"kind": "harvest", "node_id": "oak_1"})   # same instant
	check(first["ok"] and first["remaining"] == 0, "first wins: %s" % str(first))
	check(not second["ok"] and second["reason"] == "Cooldown", "same instant: deterministic Cooldown, got %s" % str(second))
	t[0] += 5.0
	var later := s.handle_intent({"kind": "harvest", "node_id": "oak_1"})
	check(not later["ok"] and later["reason"] == "Depleted", "after the cooldown: Depleted, got %s" % str(later))
	check_eq(InventoryRules.count(s.save["inventory"], "wood"), 2, "exactly one yield:")
	return true
