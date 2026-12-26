# Effects and UI: how to connect them

Made inside Godot, no downloads, no image files. Connected to the networked scene on
2026-12-26 (`scripts/client/play_effects.gd`, `net_scene.gd`, `play_local_scene.gd`; how, and
what is different from below: ARCHITECTURE.md "What the player sees and hears").
Effects and screens only show things. They never decide a result, save, or send anything.
The look is a first try; the owner has not approved it yet.

No `class_name` is used. Load everything by path, for example:

```gdscript
var chips = preload("res://assets/effects/wood_chips.tscn").instantiate()
add_child(chips)                       # once, then reuse it
chips.play_at(hit_point, to_player)    # as often as needed
```

## Effects (`assets/effects/`)

Add each scene once to the world and keep it. Nothing is created or freed while playing.
All of them have `play()`, `play_at(world_position, facing := none)` and `is_playing()`.

| Scene | Call | When |
|---|---|---|
| `wood_chips.tscn` | `play_at(hit_point, direction_from_tree_to_player)` | The server answered `harvest` with ok |
| `tree_fall_dust.tscn` | `play_fall(stump_position, fall_direction, length := 4.0)` | The trunk touches the ground, not when it starts to tip |
| `pickup_sparkle.tscn` | `play_at(item_position)` | The server confirmed the item |
| `footstep_dust.tscn` | `walk_to(feet_position)` every frame, or `play_at(feet)` per step | Player on the ground and moving. Puffs every 1.7 m; ignores jumps of over 2 m in one frame. One per player |
| `axe_swing_kick.tscn` | `play()` | When E is pressed on a tree. Must be a child of the `Camera3D` |

- The camera kick uses only camera roll and `h_offset` / `v_offset`. It does not touch look
  direction or position, so the aim ray does not move. `strength = 0` turns it off (motion
  sickness setting). Nothing else may write those three camera values.
- Your own footstep dust is behind and below the first-person view. It is mostly seen on
  other players.
- Cost per burst: 20 (chips), 40 (tree fall), 11 (pickup), 5 (step) small CPU particles. No
  lights, no screen or depth effects.

## In-game screen (`assets/ui/game_screen.tscn`)

A `CanvasLayer`. Add it to the tree first, then call:

| Function | Shows |
|---|---|
| `set_pack(items)` | Pack with pictures. Same list as `inventory_changed`: `[{"item_id", "quantity"}]` |
| `set_hint(text)` | Takes today's `hint_changed` lines as they are: `"E: Chop tree (5 left)"`, `""` |
| `set_prompt(key, action, note := "")` | Press [E] Chop tree, 5 left |
| `set_info(text)` / `clear_prompt()` | Text without a key / nothing |
| `show_message(text, kind := "info", seconds := 3.0)` | Short message; kind `info`, `good` or `bad`. At most 3 at once |
| `show_gain(item_id, quantity)` | "+1 Wood" with its picture |
| `show_save_warning(text := default)` / `clear_save_warning()` | Yellow "Not saved yet" box; stays until cleared |
| `set_connection(state)` | `connecting`, `online`, `waiting`, `reconnecting`, `offline` |
| `set_help(text)` | Key list at the bottom left; `""` hides it |

- `show_message` wants finished words. `Hud.reason_text()` already turns `TooFar` into words.
- Item names come from `ItemConfig`. New items need a drawing in `item_icon.gd`; until then
  they show a small sack.
- The screen lets all clicks through, so mouse capture and placing walls keep working.

## Waiting screen (`assets/ui/waiting_screen.tscn`)

A `CanvasLayer` above everything. Connect `LocalPlay.status` straight to `set_status(text)`:
it recognises "still saving", "Sorry, ..." and `""` (hide). If those texts change in
`local_play.gd`, call these directly instead: `show_starting()`, `show_still_saving()`,
`show_problem(text, heading)`, `hide_screen()`.

## Theme

`assets/ui/aftermath_theme.tres`. Title letters use a font already on the PC (Palatino, else
Georgia, else any serif), so they can look a little different on another computer.

## Needs a change in the game code first (done 2026-12-26 for the networked game)

**"Not saved yet" cannot work online today.** After a failed save the server sets
`saved = false` in its own result (`server_main.gd`, after `store.save`), but
`server_net.gd` copies only `item_id`, `quantity`, `remaining` and `replayed` into the
answer. The builder has to send `saved` too, and `net_scene.gd` has to read it: false = show
the warning, true = clear it. Do not clear it on an answer that has no `saved` value.
The standalone game does not report failed saves to the screen either (`WorldAdapter.save_now`
only logs them).

## Checked

Rendered at 1280x720 and 1920x1080 in the normal graphics mode, and at 1280x720 in Godot's
Compatibility mode for weak PCs, in a separate copy of the project. No errors or warnings.
Not checked: a real weak PC, and use inside the running game.
