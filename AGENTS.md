# Guide for AI agents and new contributors

Read this before changing anything. The header of `mod/zombvies.luau` explains the code itself: the round's phases, the layout of the file and the units this game build uses.

## Where things are

| Path | What it is |
| --- | --- |
| `mod/zombvies.luau` | The mod, in one file. Tunable numbers are in `CONFIG` at the top. |
| `mod/zombvies/siren.wav` | Background siren, made by `tools/make_siren.py`. |
| `mod/zombvies_smoke.luau` | Read-only check that VISE and the needed game calls work on a PC. |
| `tests/fake_game.lua` | A strict stand-in for the game. |
| `tests/run.lua` | The tests. |

## Rules

1. **Never call a native from the HUD callback.** Only from the tick or `on_unload`.
2. **Never touch an entity after deleting it**, not even with `DOES_ENTITY_EXIST`. Its handle points at freed memory.
3. **Never keep a handle to something the game owns** (street cars, drivers) from one tick to the next. Look it up again.
4. **Give back whatever you change.** Save it when the mode starts, restore it in `stop_mode()`, and add it to `is_clean` in `tests/run.lua`.
5. **Do not guess a native's signature.** Wrong ones crash the game. Look it up in [VISE's docs](https://github.com/letilav0/VISE/tree/main/docs). GTA V knowledge is often wrong here: many calls were removed, renumbered or changed units.
6. **Stay in the syntax Lua 5.4 and Luau share**: no `+=`, `continue` or type annotations. The tests run the same file in plain Lua.
7. **Route every native through `try()` or `ask()`**, so one failure cannot end the mod halfway through a round.

## Checking a change

```
lua tests/run.lua "%LOCALAPPDATA%\tequila-n\profiles\natives.1.0.2.1.json"
python "%LOCALAPPDATA%\tequila-n\tools\validate-luau-scripts.py" mod --check
```

Both files come with VISE; adjust the folder to where yours is installed. The validator always warns about `TASK_GO_STRAIGHT_TO_COORD`. That call matches the layout VISE documents.

Passing tests mean the logic holds up. They do not prove the game behaves the same way, so say what still needs a try in the game. The mod logs what it does to `vise.log`, on lines starting with `zombvies:`.

## Things learned the hard way

- After a death the game shows a loading screen and a hospital scene. That scene counts as a cutscene, so it must not stop the mode.
- Low engine health sets a car on fire. Left alone, the fire can finish the engine and blow the car up, so both health values are written back every second.
- `TASK_GRAPPLE` does nothing on this build. Grabs are done by capping the player's speed.
- `TASK_PLAY_ANIM` no longer exists. Its replacement is `PLAY_ENTITY_SCRIPTED_ANIM`, which takes a struct.
- Entities created by a script arrive invisible. Set them visible and their alpha to 255.
- A bank balance read right after a credit still shows the old figure, so never pay twice on the strength of one reading.
