# Save recovery (G3.0 split saves)

## When the game refuses to open a world with "JournalDamaged"

`journal.json` exists but cannot be proven intact (bad JSON, truncated, missing fields,
unknown version, SHA-256 mismatch, or a document that is not a valid save). A journal
only exists between the commit point and the end of a save, so the data files may be
half old / half new. The game **changes nothing** and does not open the world.

Non-destructive steps for a person:
1. Copy the whole world folder somewhere safe first.
2. Run the diagnosis (read-only): `SplitSaveStore.new(<dir>).diagnose()` lists every file
   with its size and SHA-256 and says why the journal is damaged.
3. Decide with that information:
   - If world.json and player_*.json are both from the same save (e.g. both older than
     the journal), rename `journal.json` to `journal.json.damaged-<date>` and open again.
   - If they disagree (one newer than the other), restore the pair from the `.bak` files
     of the same save, then rename the journal as above.
4. Never delete the damaged journal; keep it with the backup.
No automatic repair exists on purpose: guessing which half is right can lose a
committed save or duplicate items.

## "Busy: a save from ... is still being written"

A `world.commit/` directory exists from another writer whose process is still running
(or cannot be checked). Close the other game. A commit directory left by a process that
no longer exists is cleared automatically by the next lock holder.

## "this world is open in another game" (LockedByOther)

`world.lock/owner.json` names a process that is still running on this machine (even if
frozen), a process on another machine, or it cannot be read. The game never takes over
such a lock, and nothing here is automatic cleanup. A lock whose owner process is
**proven gone on this same machine** is taken over by the next server by itself (old
lock kept as `world.lock.dead-<time>-<id>`), so most people never need this section.

### The tool: `force_unlock` (only for an owner proven dead)

`SplitSaveStore.force_unlock(<world dir>, "I closed every game using this world")`

- Refuses without that exact phrase.
- **Refuses whatever the phrase** unless every recorded writer (the lock owner and any
  `world.commit/by.json` writer) is proven gone on this machine. It answers:
  - `OwnerAlive`: the process exists (running, frozen, or its PID was reused). Never forced.
  - `OtherMachine`: the record comes from another computer. Cannot be checked from here.
  - `OwnerUnknown`: no record, an unreadable one, or an odd one. Cannot be checked.
- When it does proceed, it **first copies** every file of the world folder plus the
  lock records into `<world>/recovery-<time>-<id>/`, then moves the lock folders aside
  (kept, never deleted). World, player, journal and backup files are not changed (X21).
  Tests: X16, X20, X21, X24 (live / frozen / unknown / other machine / live commit
  writer all refused, nothing changed, no copy made).

### By hand (OtherMachine, OwnerUnknown, PID reuse): only after all of these

1. **Copy the whole world folder** (including `world.lock/`) somewhere safe.
2. **Prove nothing uses it**, on every computer that can reach this folder: close every
   AFTERMATH game and server and check the task list (Windows: Task Manager, look for
   Godot; Linux/macOS: `ps`). For the PID in `owner.json`, check what that process is.
3. If you cannot establish this for certain (another computer you cannot check, a PID
   you cannot identify): **stop**. Leave the world closed. Opening it is the unsafe option.
4. Only then rename `world.lock` to `world.lock.manual-<date>` (do not delete it), and
   the same for `world.commit` and `world.lock.takeover` if present (a takeover that was
   killed half way leaves the last one; while it is there no dead lock is taken over). Start the server; it decides about any
   journal (replays if intact, refuses if not).

Note: since the 2026-12-19 recovery change, a server whose lock folder cannot be removed at shutdown (for
example a read-only world folder) puts its owner record back instead of leaving an empty
lock folder, so the next server can prove it gone by itself (X25, tests/nonroot_stop.sh).

## What the lock does and does not guarantee

Guaranteed (tested with real processes on Linux, tests/lock_race.sh):
- Only one process can acquire a free lock (8 racing: 1 winner).
- A lock is taken over only when its owner process no longer exists on this machine, and
  only one process can do that takeover (8 racing on a dead owner: 1 winner). The first
  version without the takeover re-check produced TWO winners in this test; fixed.
- A live owner is never displaced, however long it is frozen (SIGSTOP: 16 attempts, 0
  winners) - including when frozen inside a save between the world and player files (0
  winners during an 8 s freeze; after the writer died, the next owner loaded its complete
  save).
- A holder whose token/generation no longer matches is refused at heartbeat, at every
  save, inside the commit mutex and before each file.
Not guaranteed / not verified:
- Windows: the liveness check uses PowerShell Get-Process exit codes (language independent); not yet run on Windows (owner checklist).
- PID reuse can make a dead owner look alive -> the game refuses (safe); force_unlock refuses too -> by hand, see above.
- A lock from another machine (shared folder) is never judged -> by hand, see above.
- Power loss: no fsync or directory sync. Recovery covers process crashes.
