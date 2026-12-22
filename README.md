# Zero-K Chicken Defense

A mutator for [Zero-K](https://zero-k.info) that reworks the chicken mode. It has no options of its own: add a chicken bot and play.

- **Mother Nest**: the first burrow, far from the players, with a bigger model, 15x health and 3x waves, split evenly between the players. Destroying it brings the queen (45 s later, where the nest stood); the queen no longer comes on a timer.
- **Builder chickens**: no burrow timer. Every wave the Mother Nest sends one builder per player. Each one is meant for the player with the fewest burrows facing them, walks to a spot as far from the players as allowed and digs in as a new burrow. Builders stay on the chickens' side: they pick spots they can reach without passing within 600 of your units, and if your units get in the way they turn to another spot (or back to the nest). Burrows per player: 1 at the start, +1 every 4 minutes, at most 6.
- **Waves from a Markov chain**: every wave walks a newly generated chain over the chicken types that are unlocked and not obsolete, from the hardest to the easiest. The chain can go forward, skip types, repeat a type or go back; only the easiest type leads to the end. Every visit is one portion of that type (rounded at random). The walk decides what comes, not how much: the portions share the old wave size, up to 1.5x for long walks (+10% per extra portion). Each game has its own seed, shown in the log. Chicken types come at the Zero-K pace.
- **Burrows grow**: every burrow grows with the minutes it lives: x(1 + 0.05 x minutes) health, model size, chickens per wave and damage of its anti-air (2x after 20 minutes); damage taken stays taken. A destroyed burrow does not come back; new ones come only from builders.
- **Typed burrows**: the Mother Nest and the plain burrows send only basic chickens. Air (pigeons, flyers, rocs, blimps), artillery (lobbers, spore shooters, blobbers) and heavy chickens (armored, crabs, wurms, tiamats) come from their own AIR, ARTILLERY and HEAVY NESTs. Builders bring new typed nests as their chickens unlock, the rarest type first. Each burrow walks its own Markov chain over its own chickens. The wave size depends on time and players, and only a little on the burrow count (+10% per burrow).
- **Penalties for killing burrows** (lobby options, "Chicken Defense" section):
  - Takeover (`cd_takeover`, on): when the last nest of a type dies, the Mother Nest sends those chickens itself, 1.5x as many (`cd_takeover_mult`). Builders bring that type again only after 3 minutes (`cd_takeover_rebuild`).
  - Queen timer (`cd_queen_time`, 45 min, 0 = off): the queen comes at this minute even when the Mother Nest is alive.
  - Every destroyed typed nest brings her 1 minute sooner (`cd_queen_per_burrow`).
  - When no typed nests are left (and the Mother Nest lives), the queen comes within 3 minutes (`cd_queen_desperate`).
- **Burrow bounty**: killing a burrow gives the killer's team 300 metal, and no builders come for that player for 2 minutes.
- **Creep**: a fixed field around every burrow (radius 600, 900 around the nest). It does not spread, and it stays when its burrow dies: only the energy grid removes it. No building on it; chickens on it are 25% faster and take 25% less damage, your units are 25% slower.
- **The energy grid cleans the creep**: a grid with at least 20 energy cleans creep within the pylon range of its buildings, one 64x64 cell per second per 20 energy, nearest first. The core around a living burrow (its inner part) cannot be cleaned; creep left by a dead burrow can be cleaned completely.
- **Elite waves**: from wave 10, every 5th wave has 3x health, 1.5x attack speed and 1.25x move speed.
- **Queen vs your army**: the queen gets at least 5 health per metal of your combat units (finished units and turrets with a weapon, averaged over 60 s), up to 10x her normal health, so a big army does not kill her in seconds.
- **Panel**: countdown to the next wave, all its chicken types shown 30 s ahead (ELITE marked), builders on the way, and a warning when the Mother Nest dies.

Everything else is the original Zero-K chicken mode. Requires the game `Zero-K v1.14.12.6` and engine `2026.11.08`. Versions up to v0.7.3 (zones, hive, day and night, night themes, army scaling, queen types, many options) are in the git history.

## Layout

```
zk-chicken-defense.sdd/        the mod as a directory (the engine reads it directly)
  modinfo.lua                  name and version; depends on Zero-K v1.14.12.6
  LuaRules/Configs/spawn_defs.lua      Zero-K's settings + ours at the end
  LuaRules/Gadgets/unit_spawner.lua    chicken logic (synced!): Zero-K's + the "Chicken Defense" block
  LuaRules/Configs/chicken_markov.lua  Markov chain waves and the per-game random generator
  LuaUI/Widgets/gui_chili_chicken.lua  chicken panel (Mother Nest / queen status, next wave preview, elite waves)
  LuaUI/Widgets/gui_chicken_labels.lua MOTHER NEST / ELITE / BUILDER labels, map marker on the nest
  LuaUI/Widgets/gui_chicken_creep.lua  draws the creep (GLSL shader on a ground mesh) and its minimap overlay
build.sh                       packs the mod into dist/zk-chicken-defense-<version>.sdz
sdp_extract.py                 extracts files from a Zero-K rapid package (to compare with the originals)
```

Files in `zk-chicken-defense.sdd` override the Zero-K files with the same path. The originals are in
[ZeroK-RTS/Zero-K](https://github.com/ZeroK-RTS/Zero-K) (version v1.14.12.6); compare against them when making changes.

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
