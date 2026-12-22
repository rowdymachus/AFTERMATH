# Evidence 2026-12-22b - review hardening: bad corrections, no orphaned server

Linux cloud workspace, headless Godot 4.8, loopback only. No Windows/macOS, no owner PC, no
human play test. Counts = lines starting "  PASS"; every command exited 0.

In-process: cli 186, slice 79, startup clean. Separate processes: net_handshake 28,
net_harvest 39, net_axe 15, net_move 16, owner_slot 4, server_boundary 29, lifecycle 13,
lock_race PASS, play_scene 24. Native: stop_race_native 15 (through Godot), stopctl 35
(alone, root). Explicit fallback: stop_race 7. Virtual-screen window: window_input 4.
As `tester`: 9 + 9 + 15 + 24 + 34 = 91. No failures.

Planted bugs, all caught: stale answers accepted (M07); idle stop can be switched off
(play_scene); client kills the child when the stop is refused (play_scene); endless server
allowed without stop control (stop_race_native).

History worth keeping:
- The first version of "child killed during the reconnect" PASSED WITHOUT TESTING IT: the
  case before it left the world locked, so no server ran. Seen from "No such process" in the
  output. Cases reordered; the check now requires the welcome and the lost connection.
- "same position after a reconnect" failed about 1 run in 5 by 0.01 m: the welcome sent full
  precision, corrections 1 mm. Both now round the same way; 0 of 24 repeats differ.
  This flake was already possible in 5ea8e85, whose gate happened to pass.
