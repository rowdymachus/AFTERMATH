# AFTERMATH sound

Status 2026-12-25: every sound on the list exists in `assets/audio/sounds/`, made with
ElevenLabs. **The owner listened on 2026-12-25 and likes them.** Connected
to the networked scene on 2026-12-26: chop, tree_fall, pickup, ui_error, own step_grass, wind,
music. Not yet: saw, place_wall, bird, ui_click. The volumes still need a check in real play.
**This folder is not published** (.gitignore); without it the game is silent and works.

Mood: calm, natural, wood and grass. No arcade beeps. The mood is not finally approved.

**Rule: a sound only follows something the server confirmed. Sounds never decide a result.**

## Sound list

Loudness is the `db` value in `sound_player.gd` (0 = full, -10 = about half as loud).
"3D" = comes from a place in the world and gets quieter with distance.

| Name in code | When it plays | Loudness | 3D, heard up to | How it varies |
|---|---|---|---|---|
| `chop` | server confirmed a chop | 0 | yes, 60 m | 7 versions, pitch ±8 %, up to 2.5 dB quieter |
| `tree_fall` | confirmed chop left 0 wood in the tree | +2 | yes, 110 m | 4 versions, pitch ±6 % |
| `pickup` | an item was confirmed into the pack | -8 | own pack: no; other players: yes, 15 m | 3 versions, pitch ±5 % |
| `step_grass` | every 1.8 m walked on the ground | -14 | own steps: no; other players: yes, 22 m | 6 versions, pitch ±10 %, up to 3 dB quieter |
| `saw` | server confirmed planks were made | -4 | yes, 40 m | 4 versions, pitch ±5 % |
| `place_wall` | server confirmed a wall | -2 | yes, 50 m | 4 versions, pitch ±6 % |
| `ui_click` | a button is pressed | -14 | no | pitch ±3 % |
| `ui_error` | the server refused, or nothing to use | -10 | no | always the same, so it is recognised |
| `wind` | always outdoors, from joining the world | -10 | no | 29 s loop with slow gusts |
| `bird` | by day, every 8 to 25 s from a random tree nearby | -14 | yes, 70 m | 3 versions, pitch ±8 %, up to 6 dB quieter |
| `music` | one calm piece, then 3 to 6 minutes of silence | -18 | no | long pauses; never constant |

The same version never plays twice in a row. At most 24 world sounds and 8 flat sounds play at
once; more are skipped.

## For the builder

Add `res://assets/audio/sound_player.tscn` once to the client scene (never on the server).

```gdscript
sounds.play("chop", tree_position)   # in the world
sounds.play("ui_click")              # no place
sounds.start_loop("wind")            # fades in; stop_loop("wind") fades out
sounds.set_volume("Music", 0.5)      # 0 to 1; groups: Effects, Ambience, Music
```

- **No project setting is needed.** The player creates the three volume groups itself. If the
  project later gets a `default_bus_layout.tres` with buses of the same names, it uses those.
- An unknown name gives a warning. A known sound without files stays silent.
- The random timing of `bird` is not in the player: call `play` from a timer.
- Where to call it in `scripts/client/net_scene.gd`, `_on_result`: ok + `harvest` -> `chop` at the
  tree, then `pickup`; if `remaining` is 0 also `tree_fall`. ok + `take_tool` -> `pickup`.
  Not ok -> `ui_error`.
- Today a client is only told about its own results. Hearing another player chop needs the server
  to tell nearby clients; that is a game decision, not a sound one.
- Steps follow the shown movement. Do not count the jump when the server corrects a position.
- 3D sounds are heard from the active camera.
- Volume settings are not saved between runs; the settings screen would have to do that.
- `start_loop("music")` handles the 3 to 6 minutes of silence between repeats itself.

## Files

- `assets/audio/listen.tscn`: listening room with a button per sound (open it, press F6)
- `assets/audio/sounds/`: the sounds the player uses
- `assets/audio/tools/make_placeholders.gd`: makes free rough placeholders in
  `assets/audio/placeholder/` (deleted, no longer used); the command is at its top

To swap a sound, put the new file in `assets/audio/sounds/` and change `files` in
`sound_player.gd`. The calls in the game stay the same.

## Checked and not checked

Checked in a copy of the project: all 35 files load, no clipping, clean starts and ends, the wind
loop joins without a jump; the player's variation, limits, groups, fades and loop work.
Not checked: anything inside the real game.

## Where the sounds came from

Made on 2026-12-25 with ElevenLabs after the owner's yes: 1252 credits (quoted 2540). Effects:
`eleven_text_to_sound_v3`, 48 takes, of which 33 effect files and the wind are used. Music:
`eleven_music_v2_5`, one 2 minute piece (900 credits). All takes stay in the owner's account.

Left out: one far too quiet chop, two blurry steps, one bird with background noise, and spare takes
of the pickup, clicks, errors and wind. The rest were trimmed and brought to the same loudness.

Before the game is sold, check that the ElevenLabs plan allows commercial use.
