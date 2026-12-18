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

## G3.0 split save (SplitSaveStore) - tests/unit/test_split_save_store.gd

Setup: committed state A = 8 planks, 0 walls; the failing save writes state B = 4 planks,
1 wall. A wall costs 4 planks, so planks + 4 x walls must stay 8 (no dupe, no loss).

| # | Failure point | Files left right after | Next load | Conserved |
| --- | --- | --- | --- | --- |
| X07 | crash while writing the journal (half journal.json.tmp) | old world, old player, tmp | A (tmp ignored) | yes |
| X04 | crash right after the journal commit | old world, old player, journal | B (replayed) | yes |
| X05 | crash after world file, before player file | NEW world (1 wall), OLD player (8 planks) = a dupe on disk, + journal | B (replayed) | yes |
| X06 | crash after both files, before journal removal | new world, new player, journal | B (replay is idempotent) | yes |
| X08 | journal.json damaged (malformed, truncated, empty, missing fields, wrong version, checksum mismatch, invalid document) x data files old / partial / new = 21 cases | unchanged | **refused (JournalDamaged), every file byte-identical**; diagnose() reports the damage (fail closed, docs/SAVE_RECOVERY.md) | n/a - not opened |
| X13 | intact journal (valid SHA-256) after a crash between files | new world, old player, journal | B (replayed) | yes |
| X14 | a frozen holder's commit mutex | lock stale, commit young | Busy until the mutex is 60 s old, then B; the resumed old holder is refused | yes |
| X12 | invalid data | unchanged | A; no journal written | yes |

Lock tests (no takeover of a live owner, review 2026-12-18):
- X03 an alive holder is never taken over, even with a day-old heartbeat; only after its
  process is gone; the old token is then refused everywhere. X14 owner frozen INSIDE the
  save (between world and player file): takeover, save and load by another writer all
  refused; the owner's save completes. X15 replaced owner file. X16 force_unlock needs the
  phrase. X17 unknown or foreign owner never taken over.
- tests/lock_race.sh (real processes): free lock 8 racing -> 1 winner; dead owner 8 racing
  -> 1 winner; SIGSTOP-frozen owner -> 0 of 16 attempts win; writer frozen 8 s mid-save ->
  0 winners during the freeze, and after it died the next owner loaded its complete save.
  Without the takeover re-check this harness produced 2 winners (fixed). A planted
  non-atomic acquire let 8 win.
- Ambiguous cases (review 2026-12-18), each refuses with the whole directory tree,
  lock directories included, byte-identical: X18 malformed / non-object / missing pid /
  pid as text (found accepted at first, fixed) / missing host / other host / PID reuse /
  inspection error; X19 owner replaced during the takeover decision (refused, newcomer's
  lock untouched); X20 a crashed takeover mutex blocks takeover until force_unlock;
  X21 force_unlock moves lock + commit mutex aside, world/player/journal/backup files
  byte-identical, old lock kept with its owner file; X22 liveness helpers: /proc with
  hidepid -> alive, only "not found" exit codes mean dead (ps 1, PowerShell 3).

**Scope of these results:** simulated process crashes (hooks) and real concurrent
processes on Linux. NOT power-loss durability (no fsync), NOT Windows (pending), NOT a
process killed at every instruction (G3.2 plans real process kills).

Every per-file write inside the journal still uses the LocalSaveBackend rules above (M01-M11).
Planted-bug check: with the journal replay removed, X05 loads "8 planks, 1 walls" (a dupe)
and fails. Same limits as above: simulated crashes, no fsync guarantee, no Windows run yet.
