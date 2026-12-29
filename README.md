# ZombVIes

Zombie survival for GTA VI story mode. Pick any street, press **F9**, and it turns into permanent sunset with burning cars, panicking traffic, a distant air raid siren and six infected coming for you. Three bites and you are dead. The next round starts after you respawn.

This is an early version. See [what works so far](#what-works-so-far).

## What you need

- GTA VI, build 1.0.2.1, story mode, offline
- [VISE](https://github.com/letilav0/VISE) with Luau scripts (made with 1.2.1)

## Install

1. Download this repository (green **Code** button, then **Download ZIP**) and extract it.
2. Find the `scripts` folder of your VISE install. For Tequila it is `%LOCALAPPDATA%\tequila-n\scripts`.
3. Copy `zombvies.luau` **and** the `zombvies` folder from `mod` into it.

To uninstall, delete both again. Use a spare save while the mod is this new.

## Play

Stand on foot in the middle of a wide street, face along it and press **F9**.

| Key | What it does |
| --- | --- |
| **F9** | Start or stop |
| **Shift+F9** | Restart from round one |
| **Space**, or **A** / **Cross** on a controller | Tap to break out of a grab |

- **MOVE!** means one is about to grab you. Step back.
- **GRABBED!** means it has you. Tap five times before it bites.
- Put all six down to clear the round.

The VISE menu has a ZombVIes page under *Extensions & Custom Menus*, with the siren's volume and an experimental zombie look.

## What it does to your game

- **Police and criminal profile:** you cannot get wanted and your profile cannot drop while it runs.
- **Money:** if you die in the mode, the hospital bill is paid back once you are up again.
- **Cars:** empty street cars near you burn, except the one you drove last and any that belong to the story. Drivers flee or jump out.
- **Stopping** puts back the clock, the police and your profile, removes everything the mod spawned, and puts out the fires near you.

## Settings

Open `zombvies.luau` in a text editor. The `CONFIG` block at the top has every number: how many infected, bites to die, how far cars burn, how loud the siren is. Save, and VISE reloads it while the game runs.

## What works so far

Tried in the game: starting a round, sunset, wrecks, infected walking up, dodging, bites, and dying on the third.

New and not yet confirmed in the game: grabs, fighting up close, street cars burning without exploding, fleeing drivers, no police, the profile and hospital refund, the siren, and the next round after a respawn.

Not there yet: a real grab or bite animation, and proper zombie models by default.

If something breaks, look for lines starting with `zombvies:` in `vise.log` and open an issue with them.

## Building on it

Start with [AGENTS.md](AGENTS.md). It is written for people and AI agents alike: where things are, the rules that keep the game from crashing, and how to run the tests without the game.

## Credits and license

Built on [VISE](https://github.com/letilav0/VISE) and its documentation. The calls for the criminal profile were found through [No Honor](https://github.com/noburuboer/gta6-no-honor). Made with the help of Claude. The siren was synthesised for this mod.

[MIT license](LICENSE): use it, change it, share it. This is an unofficial fan project, not affiliated with Rockstar Games or Take-Two Interactive. It contains no game files.
