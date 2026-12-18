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
frozen), a process on another machine, or cannot be read. The game never takes over such
a lock. Close the other game. If you are sure nothing is using the world (for example the
owner process shows as running only because its PID was reused by something else, or the
lock came from another computer through a shared folder):

**Before forcing: close every game and server that might use this world.** Forcing
while one still runs lets two writers touch the same files. Then:

`SplitSaveStore.force_unlock(<world dir>, "I closed every game using this world")`

It refuses without that exact phrase. It only moves lock directories aside (kept, with
their owner files); world, player, journal and backup files are never touched (X21). If a
journal is present, the next load decides about it (replays it if intact, refuses if not).

moves `world.lock/`, `world.commit/` and `world.lock.takeover/` aside (kept, not deleted).
A lock whose owner process no longer exists on this machine is taken over automatically
(old lock kept as `world.lock.dead-<time>-<id>`).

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
- PID reuse can make a dead owner look alive -> the game refuses (safe) -> force_unlock.
- A lock from another machine (shared folder) is never judged -> force_unlock.
- Power loss: no fsync or directory sync. Recovery covers process crashes.
