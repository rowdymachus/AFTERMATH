# Evidence 2026-12-23 - first run on the owner's PC, reopen loop

**Owner-interactive, Windows (screenshots from the owner, code 09eb6ce):** play_local.tscn
starts its server, connects and renders (D3D12, RX 5700 XT), no errors shown. Reopening at
once FAILED: it kept saying "The last session is still saving".
Not yet confirmed by the owner: axe, chopping, progress after reopening.

Cause: same port every launch + slow server start on Windows -> each retry was welcomed by
the previous server, which reset that server's 15 s idle stop. The cloud test missed it: it
used a new port per launch and a fast server. Reproduced (play_scene_before_fix.txt), then
fixed: after a foreign answer that port is left alone, and every retry uses the next port.

Linux cloud, 0 failures: cli 186, play_scene 27, lifecycle 13, stop_race_native 15.
Other suites not rerun (launcher-only change).
