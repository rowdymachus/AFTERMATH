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

A `world.commit/` directory exists from a save that did not finish (a crashed or frozen
game). It is taken over automatically once it is older than 60 s. Wait a minute and try
again. If the other game is still running, close it first.

## "this world is open in another game"

`world.lock/owner.json` has a heartbeat younger than 15 s. Close the other game. A
crashed game's lock goes stale after 15 s and is taken over automatically (the old lock
directory is kept as `world.lock.stale-<time>-<id>`).

## What the lock does and does not guarantee

Guaranteed (tested, including 8 real processes racing):
- Only one process can acquire a free lock, and only one can take over a stale lock
  (directory creation and rename are atomic in the OS).
- A holder that lost the lock (paused, then taken over) is refused at its next
  heartbeat, at the start of every save, inside the commit mutex, and before each file.
Not guaranteed (residual):
- A process frozen for more than 60 s **in the middle of writing one file**, whose
  commit mutex is then broken by a new holder, can finish that single file write after
  it resumes. Plain files cannot reject a write from a stale holder; that needs storage
  that checks a fencing token (a later server/database decision).
- Power loss: no fsync or directory sync, so the last save before a power cut may be
  lost. Recovery covers process crashes.
- Windows: not yet verified (owner checklist).
