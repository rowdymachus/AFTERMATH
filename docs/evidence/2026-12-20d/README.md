# Evidence 2026-12-20d - review fixes (tunnelling, claim fail-closed, ledger reset) + native stop helper

Linux cloud workspace (kernel 6.18, gcc 13.3), headless Godot 4.8 stable, loopback only.
Classes: in-process (cli, slice, startup); separate-process loopback (net_*, lifecycle,
stop_race, lock_race, server_boundary, owner_slot, nonroot_stop); native helper standalone
(stopctl_*). No Windows/macOS, no owner PC, helper NOT wired into Godot.

Counts are lines starting "  PASS" (exact checks; footers not counted):

| Suite | Result |
|---|---|
| cli (unit) | 177 / 0 fail (13 files) |
| slice | 79 / 0 |
| startup | exit 0, no errors |
| net_handshake | 28 / 0 |
| net_harvest | 39 / 0 |
| net_axe | 15 / 0 |
| net_move | 16 / 0 (+2: restart-to-spawn grants nothing) |
| server_boundary | 29 / 0 |
| lifecycle | 13 / 0 |
| stop_race | 7 / 0 (Godot stop path still NOT race-free) |
| lock_race | PASS (single verdict line) |
| owner_slot | 4 / 0 |
| nonroot_stop (user tester) | 9 / 0 |
| stopctl as root | 35 / 0 |
| stopctl as tester | 34 / 0 (root-only ownership case skipped) |

Bugs found by the review prompts and fixed, each with a test that failed first:
- movement tunnelling through colliders at max step length (V06 failed, now passes);
- a damaged claims record reset the one-time claim (G24 failed, now passes);
- a reset request ledger restarted epochs at 1, so a pre-reset id could later run as new
  (L08 added; fixed with a millisecond-clock epoch base).

Planted bugs in the helper (separate copies), all caught: no O_NOFOLLOW in the walk;
world-marker check removed; consume ignores ownership; request not create-only.
Incident: the "marker check removed" plant, run as root, really created an empty
`/etc.stop` directory in the CLOUD sandbox (not the owner PC). Removing it was blocked by
the sandbox safety check, so it was left in place (empty, harmless). The test now uses a
stand-in directory inside its temp dir.

Count correction for 2026-12-20c: 29/40/15 there counted each suite's footer line; the
exact checks were 28/39/14 (README there corrected with strikethrough).
