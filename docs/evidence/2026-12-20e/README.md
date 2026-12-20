# Evidence 2026-12-20e - native stop helper wired into Godot

Linux cloud workspace, headless Godot 4.8, loopback only. Classes: in-process (cli, slice,
startup); separate-process loopback (net_*, lifecycle, lock_race, server_boundary,
owner_slot, stop_race [fallback], stop_race_native [native, through Godot]); native helper
standalone (stopctl_*); unprivileged user `tester` (nonroot_tester.txt). No Windows/macOS,
no owner PC. Counts = lines starting "  PASS".

Default mode is now `auto`, and here the helper is built, so every suite except
stop_race.sh ran with the NATIVE helper (default_mode_label.txt shows the server line).

| Suite | Result |
|---|---|
| cli | 177 / 0 (B07 runs in both modes) |
| slice | 79 / 0 |
| startup | exit 0, no errors |
| net_handshake / net_harvest / net_axe / net_move | 28 / 39 / 15 / 16, 0 fail |
| server_boundary / lifecycle / owner_slot | 29 / 13 / 4, 0 fail |
| lock_race | PASS (single verdict line) |
| stop_race (fallback, NOT race-free) | 7 / 0 |
| stop_race_native (through Godot) | 12 / 0 |
| stopctl root / tester | 35 / 34, 0 fail |
| as tester: nonroot_stop native + nonroot_stop fallback + stop_race_native | 9 + 9 + 12 = 30 / 0 |

Planted bugs (copies), all caught:
- `native` mode silently falls back -> stop_race_native FAIL (2 checks). First run of this
  plant HUNG instead of failing (the fallback server never stopped); the case now has a
  run limit and fails cleanly.
- server keeps the GDScript removal in native mode -> stop_race_native FAIL (ParentChanged
  and NotEmpty not reported).
- client ignores the helper -> unit B07 [native] and stop_race_native FAIL.

nonroot_stop.sh adjusted for the native path (not loosened): case 1 accepts the native
wording "RemoveFailed" for the same outcome (exit 7, request kept, lock released); case 4
now has a real DEV world present (the helper only acts next to one) and checks that no
stop entry was created.
