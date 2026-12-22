# Evidence 2026-12-22c - F6 play scene for the owner's PC, slice test clock

Linux cloud, headless Godot 4.8, loopback only. Counts = "  PASS" lines, 0 failures:
cli 186, slice 79 (6 of 6 repeats), startup clean, play_scene 27, lifecycle 13,
stop_race_native 15, net_move 16, net_harvest 39, net_axe 15, net_handshake 28,
window_input 4 (virtual screen). Not rerun (code not touched): server_boundary, owner_slot,
lock_race, stop_race, stopctl, unprivileged-user runs.

- scenes/play_local.tscn (F6), child server started with an explicit scene path: the
  owner's project.godot had lost run/main_scene. play_scene 8b/8c cover: no main scene, no
  helper (as on Windows), immediate reopen.
- slice first FAILED (10 fails, then a hang) about half the time, on dfdb211 too: the test
  waited out the 1.5 s teleport lock in frame time, the game counts real time. Test fixed.
