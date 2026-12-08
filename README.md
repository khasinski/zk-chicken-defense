# Zero-K Chicken Defense

A mutator for [Zero-K](https://zero-k.info) that reworks the chicken mode for defensive co-op play:

- burrows spawn only in a chosen zone (start box 2, the far side of the map, or anywhere as in the original), with no penalty for turtling;
- waves come less often but are bigger, the next wave's composition is previewed, and every 5th wave is elite;
- optional wave scaling with the value of your army (`chicken_armyscale`), with chickens picked to counter what you build;
- six queen types (Classic, Brood Mother, Twin Queens, Burrowing Queen, Siege Queen, Sky Queen) that enrage at 66% and 33% health and get health scaled to your army; random, fixed, or adaptive (picked against the weak spot of your army);
- optional growing hive (burrows spread from one nest towards you), burrows only on free metal spots, builder chickens that carry the hive forward, and a queen that comes when you destroy the hive instead of on a timer;
- optional creep (Burrow Zone: Creep): a living field that grows around every burrow, new burrows appear only on it, players cannot build on it (extractors included), chickens run faster on it, and it recedes when its burrow dies. With Creep Growth "Metal Spots" there is no burrow timer: every free metal spot the creep covers grows a new burrow, and the creep speed (scaled by difficulty and player count) sets the pace.
- optional day and night (Creep Growth "Day and Night", inspired by Rise to Ruins): the creep spreads unevenly and only at night, stays after its burrow dies and is cleansed by day around your ground units; waves come only at night, chickens also crawl out of the creep at night, and at dawn the ones on the creep go back into it;
- optional Mother Nest: the first burrow is a big one (15x health, 3x waves, wider creep); with the hive queen trigger, killing it brings the queen.

Requires the game `Zero-K v1.14.10.3` and engine `2026.07.04`. All options are described in `ModOptions.lua` (section "Chicken Defense additions").

## Layout

```
zk-chicken-defense.sdd/        the mod as a directory (the engine reads it directly)
  modinfo.lua                  name and version; depends on Zero-K v1.14.10.3
  ModOptions.lua               battle options (copy of Zero-K's + our chicken_* options)
  LuaAI.lua                    list of Chicken bots
  LuaRules/Configs/spawn_defs.lua      wave, queen and scaling settings
  LuaRules/Gadgets/unit_spawner.lua    chicken logic (synced!)
  LuaRules/Gadgets/game_sudden_death.lua
  LuaUI/Widgets/gui_chili_chicken.lua          chicken panel
  LuaUI/Widgets/gui_chicken_wave_preview.lua   burrow zone, queen marker, ELITE labels
  LuaUI/Widgets/gui_chicken_creep.lua          draws the creep (GLSL shader on a ground mesh) and its minimap overlay
  LuaUI/Widgets/gui_chicken_daynight.lua       darkens the screen at night
build.sh                       packs the mod into dist/zk-chicken-defense-<version>.sdz
sdp_extract.py                 extracts files from a Zero-K rapid package (to compare with the originals)
```

Files in `zk-chicken-defense.sdd` override the Zero-K files with the same path. The originals are in
[ZeroK-RTS/Zero-K](https://github.com/ZeroK-RTS/Zero-K) (version v1.14.10.3); compare against them when making changes.

## Testing changes

1. Clone the repo and symlink (or copy) `zk-chicken-defense.sdd` into the `games` folder of your Zero-K data directory.
   The directory name must end in `.sdd`. Remove any `.sdz` of the same version from `games` so the engine does not see two copies.
2. Start a Skirmish from the lobby with a Chicken bot (game "Zero-K Chicken Defense"). The **Chicken: Custom** bot lets you set
   e.g. `queentime` and `graceperiod` to reach the queen quickly.
3. Lua errors go to `infolog.txt` in the data directory.

Code in the `if (gadgetHandler:IsSyncedCode())` part of `LuaRules/Gadgets` must be deterministic: same result for every player.
Do not use system time, UI data, or anything that depends on the local player there (`math.random` is safe in synced code:
the engine replaces it with a shared generator). Otherwise multiplayer games will desync.

## Releasing a new version

1. Bump `version` in `zk-chicken-defense.sdd/modinfo.lua` (every player needs exactly the same file, so every change is a new version).
2. Run `./build.sh`; the file goes to `dist/`.
3. Create a GitHub release with the `.sdz`; the server owner deploys it to the server.

## License

GNU GPL v2 or later (like Zero-K, which most of the code comes from); see `LICENSE`.
