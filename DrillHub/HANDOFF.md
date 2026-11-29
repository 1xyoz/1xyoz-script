# DrillHub handoff (2026-11-29)

## Request
Continue DrillHub.lua: fix kill aura / miner aura, add auto grab (pick up items within N studs
without teleporting, by calling the remote repeatedly), use remotes directly, finish the auto farm.

## Measured in game (run place 74507545904779, placeVersion 190, Wooden Pickaxe / Wooden Sword)
- Swing protocol: `ToolService.RE.Update:FireServer({"BeginSwing", ActiveTool.Tool, guid})` then
  `{"Swing", {targets}, guid}` (pickaxe). Captured with a __namecall hook during a real swing.
- Remote-only pickaxe swing (no animation) damaged ore: 2 coal nodes broken in 2.1 s and 3.6 s.
- Server cooldown: 8 packets in 0.8 s gave 2 hits. Interval = AttackSpeed.GetPickaxeInterval = 0.667 s.
- Server ore range: hit at 14.3 studs from the ore's horizontal side, ignored at 17.2 and at 513.
- Old animated farm (before this change): mine, collect, fuel, auto drive all worked.
- Pickup works from 3 studs above the item; returns false for items past the layer's FinalWall.
- Enemy folder contains `VoidCompanion` (NpcFaction FriendlyCompanion) and `Mimic_Chest` (~1e11 HP):
  both used to be counted as enemies.
- Drill fuel drains about 1 per second at full throttle. At fuel 0 a goblin wave (20 Goblin1..3)
  arrived and killed the character.

## Not measured (code is written, values are from the decompiled client only)
- Sword packet `{"Swing", {npcs}, {false,...}, guid}`: shape from Sword.HitAtSlashStart, not replayed.
- Server melee range; whether the server accepts several ores/enemies in one packet.
- Pickup max server distance (GrabRange default 10 is a guess between 3 = ok and 61 = rejected,
  and the 61 case may have been the FinalWall rule).
- The new file has not been loaded in game and not compiled (no executor connected, Luau
  compiler download was not allowed in this session).

## Next verifiable steps
1. Load the hub in a run; watch output for `[DrillHub]` errors.
2. Next to a goblin, turn on 근접 킬 아우라; check Humanoid.Health drops every ~0.5 s.
3. Stand between two ores within 14 studs of both, turn on 마이너 아우라; check both lose HP per swing.
4. Drop an item, turn on 오토 그랩 at 10, step back 1 stud at a time to find the server limit.

Rollback: previous version is commit 96e9833.
