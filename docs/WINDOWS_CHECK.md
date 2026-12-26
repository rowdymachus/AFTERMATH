# Windows toolchain check (owner machine) - PENDING

Status: steps for the owner not done; nothing on the machine is changed without the owner.
Automatic real-process checks (2026-12-26, this PC): `tests/windows/run_checks.ps1`, 27 checks;
start it with `-Godot <exe> -Root <project>`. It uses a throwaway user folder, not your saves.

## Expected official hashes (Godot 4.8 stable, from the official SHA512-SUMS.txt,
github.com/godotengine/godot-builds/releases/tag/4.8-stable)
- Godot_v4.8-stable_win64.exe.zip
  `77434f7784af1cdec189904028a8ba1fe491c101d95eed480f9fe09d960eb33c06bd1115b03f5ad70a644315973b869296eb1cc9b8be45940b0acce4a0dd9b7a`
- Godot_v4.8-stable_export_templates.tpz (not installed yet; needed before the first export)
  `1a9f118018565249d83751c9278940b08c1c00bf5c02951a55741a122cefed497fe7178832ec3818b3887f7adab03b0e4f07b0526080325292d2a08679f7e307`
- Cloud/CI record (separate): Godot_v4.8-stable_linux.x86_64.zip
  `3b56f9fe8f0ea24c9af9ed820d6f7897664aef4aa0fba5fa8cfc2ed6022782bba1a7a1ca69b940e680b0e942b3e154c651db1609c9eb9c96f31f2fad8352193b`
  (verified in the cloud workspace). Engine build: 4.8.stable.official.6b1d9928d.

## Steps for the owner (about 5 minutes)
0. Get the latest code: the PC folder is older than the repo. Either clone/pull
   github.com/rowdymachus/AFTERMATH into the project folder, or ask Claude to copy the files over.
1. Godot: Help > About. It must say `4.8.stable.official.6b1d9928d`.
2. If the downloaded zip is still there, in PowerShell:
   `certutil -hashfile "$HOME\Downloads\Godot_v4.8-stable_win64.exe.zip" SHA512`
   and compare with the win64 hash above.
3. Open `tests/TestRunner.tscn`, press F6. Expected: `AFTERMATH tests: 229 passed, 0 failed (16 files)`.
   This runs the save tests (including the failure matrix) on the Windows filesystem.
4. Press F5 (runs the project main scene, scenes/main.tscn), play the loop: E on the rack (axe), E on the tree
   x4, E on the sawhorse x2, look at the ground and press B, X on the wall, close the
   window, start again: the tree must still be a stump, the pack the same. Report what you saw.
