# Evidence 2026-12-23c - several players in one world (G3.1 part 2)

Linux cloud, headless Godot 4.8, loopback only. Counts = "  PASS" lines; every command
exited 0, no failures. No Windows, no owner PC, no human play test.

- In-process: cli 195 (P01-P09 new), slice 79, startup clean.
- Separate processes: net_multi 25 (`python3 tests/net_multi.py <godot> 20 200`: 4 players +
  a bot with a stolen key per fresh world; 19 kill -9, 21 restarts, 117 replays; half the
  rounds with a SIMULATED bad network, 1171 packets lost, 672 duplicated), upgrade 9 (real
  b040acf build, then this one), net_handshake 30, net_harvest 39, net_axe 17, net_move 17,
  server_boundary 29, owner_slot 4, play_scene 27, lifecycle 13, lock_race PASS.
- Stop: stop_race_native 15; explicit fallback stop_race 7 (NOT race-free).
- Virtual-screen window: window_input 4. Unprivileged user: 36 (nonroot_stop 9 + play_scene 27).
- Not rerun: stopctl alone (its code did not change).

Planted bugs, all caught in the end: shared changes not taken back; only one player's file
saved; old pack handed out twice; same player joins twice; shared position; damaged profile
replaced by an empty one; copies of a damaged file pile up.
History: the shared-position bug was NOT caught at first, hidden by a wrong check of mine
that failed in every run; both fixed. "Copies pile up" was a real flaw found on the way
(each retry copied the damaged file again); fixed, and its first test could not see it
because all retries fell into one second.
