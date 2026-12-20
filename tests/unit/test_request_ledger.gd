extends UnitTest
## Durable request ids "<epoch>:<n>" (RequestLedger v2): exactly-once inside the
## retention horizon, RequestExpired outside it, never "new" for an old id.


func _save() -> Dictionary:
	var s := SaveSchema.create_template()
	RequestLedger.sanitize(s)
	return s


func test_l01_request_id_format() -> bool:
	for good in ["1:1", "12:345", "999999999:999999999"]:
		check(not RequestLedger.parse(good).is_empty(), "accepted: %s" % good)
	for bad in [null, 5, "", "1", "1:", ":1", "0:1", "1:0", "01:1", "1:01", "-1:1", "+1:1", "1:1:1", "a:1",
			"1:1 ", "1234567890123456:1", "0123456789abcdef0123456789abcdef", "../1:1"]:
		var p := RequestLedger.parse(bad)
		check(p.is_empty() or p["e"] < 1 or p["n"] < 1, "refused: %s" % str(bad))
	return true


func test_l02_epochs_are_issued_by_the_server_only() -> bool:
	var s := _save()
	check_eq(RequestLedger.check(s, "1:1")["state"], "bad", "no epoch issued yet:")
	check_eq(RequestLedger.issue_epoch(s), 1)
	check_eq(RequestLedger.issue_epoch(s), 2)
	check_eq(RequestLedger.check(s, "2:1")["state"], "new")
	check_eq(RequestLedger.check(s, "3:1")["state"], "bad", "a future epoch cannot be invented:")
	check_eq(SaveSchema.check_invariants(s), "", "the save stays valid:")
	return true


func test_l03_record_replay_and_refusal_semantics() -> bool:
	var s := _save()
	var e := RequestLedger.issue_epoch(s)
	var rid := "%d:7" % e
	check_eq(RequestLedger.check(s, rid)["state"], "new")
	# a refusal is not recorded: the same id stays "new" and may be re-evaluated
	check_eq(RequestLedger.check(s, rid)["state"], "new", "after a refusal (not recorded):")
	RequestLedger.record(s, rid, {"ok": true, "reason": "", "remaining": 2}, 1000)
	var r := RequestLedger.check(s, rid)
	check(r["state"] == "replay" and r["result"]["remaining"] == 2, str(r))
	r["result"]["remaining"] = 99
	check_eq(RequestLedger.check(s, rid)["result"]["remaining"], 2, "replay returns a copy:")
	return true


func test_l04_per_epoch_eviction_floor_expires_old_ids() -> bool:
	var s := _save()
	var e := RequestLedger.issue_epoch(s)
	for n in range(1, RequestLedger.MAX_RESULTS + 6):    # 69 successes: 1..5 evicted
		RequestLedger.record(s, "%d:%d" % [e, n], {"ok": true, "reason": "", "n": n}, 1000 + n)
	for n in range(1, 6):
		check_eq(RequestLedger.check(s, "%d:%d" % [e, n])["state"], "expired", "evicted %d:" % n)
	check_eq(RequestLedger.check(s, "%d:%d" % [e, 6])["state"], "replay", "oldest retained:")
	check_eq(RequestLedger.check(s, "%d:3" % e)["state"], "expired", "a refused-and-never-applied id below the floor is also refused")
	check_eq(RequestLedger.check(s, "%d:500" % e)["state"], "new", "above the floor: new")
	# survives a save/split/join round trip (= a restart)
	var parts := SplitSaveStore.split(s, "local")
	check(parts["player"].has(RequestLedger.FIELD) and not parts["world"].has(RequestLedger.FIELD), "ledger lives in the player file")
	var back := SplitSaveStore.join(parts["world"], parts["player"])
	check_eq(RequestLedger.sanitize(back), "", "clean after the round trip:")
	check_eq(RequestLedger.check(back, "%d:2" % e)["state"], "expired", "still expired after restart:")
	check_eq(RequestLedger.check(back, "%d:60" % e)["state"], "replay", "still replayed after restart:")
	return true


func test_l05_old_epochs_expire_never_become_new() -> bool:
	var s := _save()
	var first := RequestLedger.issue_epoch(s)
	RequestLedger.record(s, "%d:1" % first, {"ok": true, "reason": ""}, 1000)
	for i in RequestLedger.MAX_EPOCHS:
		RequestLedger.issue_epoch(s)
	check_eq(RequestLedger.check(s, "%d:1" % first)["state"], "expired", "epoch dropped from retention:")
	check_eq(RequestLedger.check(s, "%d:2" % first)["state"], "expired", "any id of it:")
	check_eq(s[RequestLedger.FIELD]["epochs"].size(), RequestLedger.MAX_EPOCHS, "bounded:")
	return true


func test_l06_sanitize_keeps_next_epoch_and_refuses_old_formats() -> bool:
	var a := {}
	check_eq(RequestLedger.sanitize(a), "", "missing -> empty v2, no note")
	var v1 := {RequestLedger.FIELD: {"0123456789abcdef0123456789abcdef": {"result": {"ok": true}}}}
	check(RequestLedger.sanitize(v1) != "", "a v1 ledger is replaced with a note")
	check_eq(RequestLedger.check(v1, "0123456789abcdef0123456789abcdef")["state"], "bad", "old v1 ids are refused, never executed:")
	var s := _save()
	for i in 5:
		RequestLedger.issue_epoch(s)
	s[RequestLedger.FIELD]["epochs"]["junk"] = 3
	s[RequestLedger.FIELD]["epochs"]["99"] = {"floor": 0, "results": {}}   # never issued
	check(RequestLedger.sanitize(s).begins_with("dropped 2"), "bad epochs dropped")
	check_eq(int(s[RequestLedger.FIELD]["next_epoch"]), 6, "next_epoch kept, so no epoch is ever reissued:")
	return true


func test_l08_a_reset_ledger_never_reissues_an_old_epoch() -> bool:
	# Review 2026-12-20: an id from before a ledger reset must never run as new, however
	# many reconnects happen after the reset.
	var s := _save()
	for i in 5:
		RequestLedger.issue_epoch(s)
	var old_rid := "5:1"
	RequestLedger.record(s, old_rid, {"ok": true}, 0)
	s[RequestLedger.FIELD]["next_epoch"] = "garbage"            # damaged
	check(RequestLedger.sanitize(s, 1_797_773_460_000) != "", "damaged ledger replaced with a note")
	for i in 40:                                                  # many reconnects later
		RequestLedger.issue_epoch(s)
	check_eq(RequestLedger.check(s, old_rid)["state"], "expired", "pre-reset id is refused, never new:")
	check_eq(RequestLedger.check(s, "1:1")["state"], "expired", "any small epoch:")
	var e := RequestLedger.issue_epoch(s)
	check(e > 1_797_773_460_000, "new epochs start above the reset base")
	var rid := "%d:1" % e
	check_eq(RequestLedger.check(s, rid)["state"], "new", "a 13-digit id parses and works:")
	check(rid.length() < Protocol.MAX_STRING, "id stays under the protocol string limit")
	# a second reset later still lands above everything issued since the first
	s[RequestLedger.FIELD]["v"] = 1
	RequestLedger.sanitize(s, 1_797_773_470_000)
	check_eq(RequestLedger.check(s, rid)["state"], "expired", "id from between the two resets refused:")
	return true


func test_l07_competing_requests_for_the_last_unit() -> bool:
	# Two eligible harvests for oak_1's LAST unit, decided strictly in order by the
	# single-threaded session (single owner, arrival order; NOT a multi-player fairness test).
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
	var second := s.handle_intent({"kind": "harvest", "node_id": "oak_1"})
	check(first["ok"] and first["remaining"] == 0, "first wins: %s" % str(first))
	check(not second["ok"] and second["reason"] == "Cooldown", "same instant: Cooldown, got %s" % str(second))
	t[0] += 5.0
	var later := s.handle_intent({"kind": "harvest", "node_id": "oak_1"})
	check(not later["ok"] and later["reason"] == "Depleted", "after the cooldown: Depleted, got %s" % str(later))
	check_eq(InventoryRules.count(s.save["inventory"], "wood"), 2, "exactly one yield:")
	return true
