# Evidence 2026-12-22 - fail-closed stop default + playable networked scene

Linux cloud workspace, headless Godot 4.8 stable, loopback only. No Windows/macOS, no owner PC,
no human play test. Counts = lines starting "  PASS". Commands: `godot --headless --path . -s
res://tests/cli.gd` (and slice_cli.gd), `--quit-after 120`, `bash tests/<name>.sh <godot>`.
Every command exited 0.

| Class | Suite | Pass / fail |
|---|---|---|
| in-process | cli | 183 / 0 (14 files) |
| in-process | slice | 79 / 0 |
| in-process | startup | exit 0, no errors |
| separate processes, loopback | net_handshake, net_harvest, net_axe, net_move | 28, 39, 15, 16 / 0 |
| separate processes | server_boundary, lifecycle, owner_slot | 29, 13, 4 / 0 |
| separate processes | lock_race | PASS (one verdict line) |
| separate processes, playable scene | play_scene (new) | 20 / 0 |
| through Godot + native helper | stop_race_native | 15 / 0 |
| through Godot, explicit fallback (NOT race-free) | stop_race | 7 / 0 |
| native helper alone | stopctl as root | 35 / 0 |
| unprivileged user `tester` | nonroot_stop native 9, fallback 9, stop_race_native 15, play_scene 20, stopctl 34 | 87 / 0 |
| real window, X key/mouse events, virtual screen | window_input (new) | 4 / 0 (screenshots here) |

Planted bugs (separate copies), all caught:
- client ignores corrections -> M01, M03, M06 and play_scene FAIL
- missing helper falls back by default -> stop_race_native and play_scene FAIL
- server acts on a refused stop entry -> stop_race_native FAIL
- launcher accepts a foreign server -> lifecycle FAIL
- client shows an item after a refusal -> NOT caught at first; play_scene gained the check
  "refused while too far: the pack stays empty" and now catches it

Bugs found and fixed on the way: player drawn at the wrong place for the first frame after a
welcome; mouse look speed depended on the window size (now screen_relative); project.godot
named an icon.svg that does not exist (error at every windowed start).
