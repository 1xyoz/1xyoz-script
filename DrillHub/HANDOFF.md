# DrillHub handoff (2026-11-30, v3.4)

## Request
Continue DrillHub for 지구의 핵까지 드릴링하기 on account 1xyoz: much higher quality, full game understanding,
silent aimbot, longer kill aura range, many more features, Obsidian UI library.

## What changed in v3.0
- UI moved from WindUI to Obsidian (deividcomsono/Obsidian main) with ThemeManager / SaveManager
  (configs in `DrillHub/earth`, themes in `DrillHub`). Tabs: 전투, 파밍, 시각, 플레이어, 이동, 로비, 설정.
- Silent aim: replaces `CameraController.GetAimRay` (Revolver / Rifle / Shotgun), wraps `RPG.Shoot` and
  `BlackholeGun.Shoot` to turn the camera for the one call. FOV in degrees around the HUD cursor ray, part,
  priority, wall check, max distance, hit chance, FOV circle and target line (Drawing), trigger bot, auto reload.
- Melee kill aura rewritten on the game's own `Shared.MeleeSwingBounds` (exact client hit test), faces the
  nearest enemy so straight-ahead reach is 1.25 x Range, optional reach bonus, blink hit (teleport, wait N
  heartbeats, swing, return) up to 200 studs, in-hub range probe (records hit / ignored distances).
- Farm kill aura shoots through the silent aim path instead of moving the camera.
- Drawing enemy ESP (box, name / HP / distance, health bar, tracer). Billboard ESP kept for ores, items, chests, players.
- UI built inside `buildUI()` because the main chunk hit Luau's 200-local limit.

## Measured this session (run place 74507545904779, placeVersion 190, Delta 1.0.747.1486 arm64)
- `rawget(CameraController, "GetAimRay")` is a function; replacing it works. Forced point -> returned ray
  direction error 0, origin unchanged; with no target the ray equals the original.
- `require(Classes.Tools.Sword)` == metatable of the live Sword ActiveTool (class patching reaches live tools).
- Game `MeleeSwingBounds` with Range 13, enemy at same height: hit at 16.2 ahead, miss at 16.3; hit 9.7 behind, miss 10.
- Hub file loads in game: no errors, 43 toggles / 51 options, aim-ray hook and both Shoot patches installed,
  autodrive namecall hook installed, Drawing available, info label reads drill state.
- File written to executor workspace as `DrillHub.lua` (103985 bytes, adler32 2798179540 matches local).

## Session 2 findings (2026-11-30 22:00 KST)
- The client was idle-kicked at 12:58:43 UTC: Roblox prompt "20분 동안 기본 상태로 있어 연결이 끊겼어요 (오류 코드: 278)",
  21 min after the bridge first saw it. The hub loaded about 10 s before that, so its anti-AFK came too late.
  Every server-side test after 12:58:43 (teleports, tutorial wave trigger, EquipTool, other RFs that timed out)
  ran on a dead connection and proves nothing.
- After the disconnect `LocalPlayer.PlayerScripts` no longer existed and `require(RPG)` failed. v3.0 used
  `LP:WaitForChild("PlayerScripts")` at load and would hang forever in that state. Fixed in v3.0.1:
  no PlayerScripts dependency; RPG / BlackholeGun are patched through `getmetatable(ActiveTool)` when equipped.
- v3.0.1 reloaded over v3.0 on the disconnected client: no errors, one Obsidian window, one ESP folder,
  GetAimRay hook installed. Executor file `DrillHub.lua` = 104248 bytes, adler32 1933065680 (matches local).
- Tutorial dungeon (DungeonGate_Tier1ATutorial): Gate.SpawnNode is inside, WaveTrigger at the arena entrance.
  Whether walking into WaveTrigger starts the wave is unknown (the test ran after the disconnect).
- World runs along +X: drill at x=-740, rock walls at -595, -195, 0, FinalWall at 173; camps lie past the walls.

## Session 3 combat measurements (after reconnect, run job 7d43cafc, v3.0.1 -> v3.1)
- Fuel 0 on a fresh run did NOT spawn a wave in 3 min (this run still has PassedTutorial=false).
- Enemies came from the tutorial dungeon: fire `DungeonGate_Tier1ATutorial.Gate.Attachment.ProximityPrompt`
  (Enter) -> server moves you to Gate.SpawnNode, InDungeon=true; standing in Wave.WaveTrigger starts the wave.
  Teleporting outside the dungeon floor ejects you back to the drill (InDungeon=false).
- Melee kill aura (Range 13, ReachBonus 0) cleared the tutorial wave: 4x Goblin1/2 (100 HP) + Goblin_Brute (250 HP),
  22 hits / 0 ignored, farthest hit 16.1 studs, own HP 100 -> 81.
- Server tolerance: with ReachBonus 6 a swing at 21.0 studs was ignored, 16.7 hit; with ReachBonus 12 at 30 ignored.
  Ignored swings still burn the cooldown, so ReachBonus is capped at 5 and 0 is recommended.
- Blink: 60 studs out, 8 heartbeats (0.13 s at 61 fps) -> 5/5 ignored; 15 heartbeats (0.25 s) -> 3 hit, 1 ignored;
  v3.1 time-based 0.3 s -> 1/1 hit (killed the goblin), returned to start within 0.2 studs.
- v3.1: BlinkFrames replaced by BlinkDelay (seconds, default 0.3), ReachBonus max 5, measured values in tooltips.
  Executor file `DrillHub.lua` = 104574 bytes, adler32 3131487278 (matches local).

## v3.2 chests (2026-11-30 22:30 KST)
- World chests are `ChestNode` tagged Parts with a ProximityPrompt "Interact" (MaxActivationDistance 12, hold 0.5),
  attributes ChestOpenState (Idle), Locked, SessionChestSelectedModel. Opening removes the tag and drops loot into workspace.Items.
- Measured: fireproximityprompt from 5 studs opened all 3 TutorialCommonChests (manual test 1, `AutoChest` worker 2).
  Loot: GoldBar, Rusty_Helmet, Goblet_Diamond, Vase_Silver, Compass. First AutoChest open took 5.9 s after toggling on.
- Added: 자동 상자 열기 (worker step between combat and collect), 상자 탐색 반경, 상자 아우라 (fires prompts within 11 studs,
  NOT measured: no chest left to try), 보유 상자 자동 열기 in lobby tab (ArmoryChestService.GetOwnedChests returned all 0,
  so OpenChest is NOT measured).
- Executor file `DrillHub.lua` = 108412 bytes, adler32 1531507850 (matches local).

## v3.3 silent aim test with a Revolver (2026-11-30 22:30-22:45 KST, run job e781e56b)
- Test method: capture `ToolService.RE.Update` "Shoot" packets, call `ActiveTool:Shoot()` directly (as a tap would),
  compare goblin Humanoid.Health 0.55 s later.
- Control (silent off, aim 117 deg away): packet hit a dungeon wall, no damage. Correct.
- Silent on, goblin 25 studs away in clear line of sight, character body facing ~100-110 deg away:
  shot 1 packet hit a wall (muzzle trace blocked); shots 2-3 packet hit `Npc.Goblin.Head.Head`, goblin HP stayed 100.
  => the client side bends the shot onto the head, but the SERVER IGNORED those hits. Likely server check on shot
  direction vs body facing (guns normally auto-face the camera), not confirmed.
- Wall check worked: goblins in cells were rejected (LOS hit DungeonWall_3 / DungeonPillar).
- Earlier wave kills that looked like silent hits (one-shot 100 -> 0, a 250 HP brute vanishing) were probably not ours;
  something else in the dungeon also kills goblins. Do not count them.
- v3.3 adds SilentFace (default on): body turns to the silent target every Heartbeat while a gun is held, and fireAt
  turns the body before shooting. NOT measured: ran out of ammo (Pistol_Ammo 0; ammo items lie past FinalWall at x=366,
  Pickup returns false there) and no enemy left.
- Executor file `DrillHub.lua` = 109406 bytes, adler32 1417902264 (matches local); v3.3 loads without errors.

## v3.4 silent aim confirmed (2026-11-30 22:40-22:50 KST, run job 2e68e5b8) - supersedes the v3.3 guess
- Goblin_Brute in the tutorial wave, camera aimed 77 deg away, silent on: 3/3 shots hit, 250 -> 170 -> 90 -> 10
  (80 per shot = Revolver Damage 40 x2, packet hit = Head). Three earlier wave shots each named a goblin Head and
  the goblin was gone 0.5 s later (head shot one-shots a 100 HP goblin).
- Goblin2 standing in a tutorial cell, 25 studs, clear client line of sight, body turned to it (0-3 deg), aim 66-74 deg:
  2/2 shots no damage. Same result in v3.3 tests. So the no-damage cases were cell goblins (server-side block),
  not body facing. SilentFace removed again in v3.4 (it was also overridden by the gun's camera-facing).
- Executor file `DrillHub.lua` = 108761 bytes, adler32 3678495951 (matches local); v3.4 loads without errors.

## Shotgun (2026-11-30 22:45 KST, run job af037eb2, v3.4 unchanged)
- Shotgun: Damage 15, Pellets 8, mag 4, Shotgun_Ammo reserve 0.
- Control (silent off, aim 65 deg away, goblin 20 studs): no damage.
- Silent on, aim 57-58 deg away, goblins at 3 studs: 2/2 shots, Goblin2 100 -> 0 and Goblin1 100 -> 0.
  Third shot had no target left in reach. Long-range shotgun spread not measured.
- Melee kill aura then finished the wave: 14 hits / 0 ignored.

## Not measured
- Silent aim with Rifle / RPG / BlackholeGun, shotgun beyond 3 studs, trigger bot and auto reload against live enemies.
- Drawing enemy ESP and the farm kill aura (teleport mode) were not switched on while enemies existed.
- RPG / BlackholeGun camera turn path never fired.
- Pickup max server distance (GrabRange default 10) still unmeasured.

## Next verifiable steps
1. Next to goblins with Wooden Sword: 근접 킬 아우라 on, watch 측정 label (hits / max distance).
2. Turn ReachBonus up 1 stud at a time until 무시 appears; that is the server tolerance.
3. Blink hit on an enemy 30-40 studs away; if 무시, raise 블링크 대기 프레임.
4. With a Revolver and ammo: 사일런트 에임 on, shoot away from an enemy inside FOV; HP should drop.

## Files
- `DrillHub/DrillHub.lua` - hub
- Previous WindUI version: commit 90e96f1 on main.
