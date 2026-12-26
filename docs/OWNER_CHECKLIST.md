# Owner checklist (when the PC is on) - about 10 minutes

## Play test of the networked scene (2026-12-22, new)

1. In Godot: **Project > Reload Current Project** (answer "Reload" if asked).
2. Open `scenes/play_local.tscn` and press **F6** (not F5: that is the old standalone game).
3. Click the window to capture the mouse. WASD walks, E uses, K turns the camera kick off, Esc frees the mouse.
   Grey box to the right of the spawn view = tool rack (take the axe), tall green box to the
   left = oak (chop), brown box ahead = sawhorse (does nothing yet).
4. Close the window. There is no Windows stop helper yet, so the hidden server saves and ends
   by itself about 15 s later. Starting again sooner just waits for it.
5. Start again: the axe and wood are still there; you are back at the spawn point.

Uses its own save (saves/g3_net_dev). Your old save slot_1 is never opened.


The automatic tests have been run on this Windows PC (2026-12-26); nobody has played it by hand yet.

Note: pressing F5 runs the **standalone** mode (the G2 single-process game). That is a
temporary local mode, not the networked server/client architecture, which is still being
built and tested in the cloud. Do not try to run two game clients on this PC. Results go in Notion as
"owner-verified", separate from the cloud test results.

0. **Back up first.** DONE 2026-12-19 by Claude: the old project files are in
   Documents\aftermath\_backup_2026-12-19_pre_sync (with a .gdignore, so Godot ignores
   it). The editor caches (.godot) and your saves in %APPDATA% were not touched.
1. **Get the current code.** DONE 2026-12-19 by Claude: Documents\aftermath now matches
   github main (ec235b7, 98 files, sizes checked). In the open editor use
   **Project > Reload Current Project** first (answer "Reload" if asked about changed files).
2. **Engine:** Godot > Help > About must show `4.8.stable.official.6b1d9928d`.
   (Optional: `certutil -hashfile <path to Godot_v4.8-stable_win64.exe.zip> SHA512`,
   compare with docs/WINDOWS_CHECK.md.)
3. **Tests:** open `tests/TestRunner.tscn`, press **F6**. Expect
   `AFTERMATH tests: 229 passed, 0 failed (16 files)` in the Output panel.
   Copy the last lines if anything fails.
4. **Play once:** press **F5**. (Actions are refused for the first 1.5 s after start.)
   - Walk to the grey rack, look at it, **E** (axe).
   - Tree: **E** four times (wait a second between). It shrinks to a stump.
   - Brown sawhorse: **E** twice. Pack shows plank x4, wood x2.
   - Press **B** (build mode): a see-through wall follows where you look. Green = it can
     go there, red = it cannot, and the line at the top says why. **R** rotates.
     **Left click** places it. Press **B** again to leave build mode.
   - Check the ghost is red next to the tree / sawhorse / rack and on top of a wall.
   - Try to jump over the wall (**Space**): you should not get over.
   - Look at the wall, **X** (dismantle, 2 planks back).
   - Close the window. Press **F5** again: the tree is still a stump, the pack is the same.
   - Wait about 3 minutes: the stump grows back into a full tree on its own.
   - Try to build a wall where you first appeared: it is refused (spawn point kept clear).
   - Movement check: run around, jump a lot, jump off things, walk into walls for a
     minute. You should NEVER see "Moved back: impossible movement" or be snapped back.
     If you do, note where and what you were doing (that is a false positive to fix).
   - This build plays in a NEW dev world (saves\g3_dev), so you start fresh: your old
     G2 save in saves\slot_1 is not opened, converted or changed.
   - Save files: in %APPDATA%\Godot\app_userdata\AFTERMATH\saves\g3_dev you should see
     world.json and player_local.json after the first save (and a world.lock folder
     while playing).
   - Start the game a second time while the first is still open: the second one must
     say the world is open in another game and not start.
   - End the game with Task Manager (End task) instead of closing it, then start it
     again: it must open the world normally (a dead game's lock is taken over) and the
     pack must be as of the last save. This checks the Windows process check (PowerShell Get-Process).
5. **Stop at the first failure** and keep the Output panel text and the save folder
   (%APPDATA%\Godot\app_userdata\AFTERMATH\saves). Don't change anything to make it pass.
   - The line under "Pack" should always say what E / X / click would do right now.
6. **Report:** what worked, what felt wrong, any red errors in the Output panel.
