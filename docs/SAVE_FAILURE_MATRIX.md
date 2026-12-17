# Save failure matrix

Setup for every row: main save = 5 wood, older .bak = 3 wood. Then a save of 9 wood
fails at one point. Test file: `tests/unit/test_save_failure_matrix.gd` (real
filesystem, headless Godot 4.8, Linux). Faults are simulated with the backend's test
hooks; real disk-full and power loss are not reproduced.

| # | Failure point | Save result | Files left | Next load | Next good save |
| --- | --- | --- | --- | --- | --- |
| M01 | temp file cannot be opened | fails | main, bak | 5 from main | recovers (M07) |
| M02 | read-back of temp differs | fails | main, bak, tmp | 5 from main | recovers, tmp replaced |
| M03 | crash after temp written | fails | main, bak, tmp | 5 from main | recovers |
| M04 | main -> bak rename fails (old bak already removed) | fails | main, tmp | 5 from main | recovers |
| M05 | crash between the two renames | fails | bak, tmp | 5 from bak | recovers |
| M06 | tmp -> main rename fails | fails | bak, tmp | 5 from bak (the 9 is lost) | recovers |
| M08 | half-written tmp left by a crash mid-write | - | main, bak, tmp | 5 from main | overwrites tmp |
| M09 | main is valid JSON but fails the schema (quarantine over cap) | - | main copied to .corrupt-<t> | 3 from bak | - |
| M10 | main and bak both unusable | - | both untouched | refused, game does not start | - |
| M11 | save path is not a usable directory | fails | blocker untouched | refused | - |
| B05 | main truncated JSON | - | main copied aside | from bak | - |
| B07 | main from a newer schema version | - | untouched | refused | - |

Every failing save leaves at least one complete earlier save, except where none existed.
The worst case loses the newest save only (M05/M06: the previous one loads).

Not covered and not claimed:
- Power loss after a "successful" save: `FileAccess.flush()` is not a guaranteed fsync
  on every platform. The previous save is still in .bak.
- Disk full mid-write is simulated only as a failed open/read-back, not reproduced.
- Windows behaviour of rename/copy: pending the owner-machine run (WINDOWS_CHECK.md).
