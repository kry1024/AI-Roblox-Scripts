[← AI Roblox Scripts](../README.md) · [한국어](ko/tower-of-hell-toolkit.md)

# tower-of-hell-toolkit

Single-file Luau toolkit for Tower of Hell (지옥의 타워). 0xKun1 UI (embedded offline fork of Rayfield Gen2), live-verified on Real executor. Developer: 0xKun1

- `tower-of-hell-toolkit.luau` — 4,430 lines / 961,381 B
- Target place: Tower of Hell `1962086868` (placeVersion `2467`)
- Anticheat: server-side moderation only — `Remotes.Moderation.kickUser` → `PlayerScripts.LocalScript` `kick()` closure → `LocalPlayer:Kick()`; no client DataModel metatable hooks or position checks. Bypassed by hooking the `kick` closure and blocking `Kick` namecalls.

## Loading

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/tower-of-hell-toolkit.luau"))()
```

## Features

| Tab | Description |
|---|---|
| Movement | Walk Speed 16–200, Jump Power 50–300, Infinite Jump toggle, Reset Movement |
| Protection | Anticheat bypass status + Reinstall Bypass button, KillBrick Immunity toggle (default ON) |
| Teleport | Live section dropdown (Lobby, tower sections, Finish), Teleport to Selected Section, Teleport to Finish (Exit), Teleport to Lobby Spawn, Refresh Section List, current tower text |

## How it works

### Tower structure

- `workspace.tower.sections` holds the lobby (`i = 1`), the tower sections (`i = 2..7`) and `finish` (`i = 8`). The tower layout and orientation are regenerated every round, so every target is computed live from the current round; the dropdown also refreshes on a 1.5 s Heartbeat check.
- `workspace.tower.finishes` holds 16 invisible `Finish` trigger parts (`3.00 × 21.95 × 42.00`, `CanCollide = false`, `CanTouch = true`). `sections.finish.FinishGlow` is a solid `1 × 21.95 × 22` slab, and `finish.exit.carpet` is the finish floor.
- `ReplicatedStorage.GameValues` children observed live: `bunnyJumping`, `globalJumps`, `skip`, `skipped`, `winnerSpeedUp`, `killbricksDisabled`, `roundTime`, `timeLinear`, `globalSpeed`, `towerRegenerating`, `lastWinner`, `roundTimeout` (varies per round; 480 and 600 observed).

### Section teleport

- Candidate parts: `BasePart` with `CanCollide`, `Transparency < 1`, not tagged `KillBrick`. World extents give `ex, ey, ez`; acceptance requires `max(|RightVector.Y|, |UpVector.Y|, |LookVector.Y|) >= 0.95`, `ey <= 2.5` and `ex * ez >= 6`; the top is `Vector3.new(X, Y + ey * 0.5, Z)`.
- Candidates are sorted lowest top first, anchored first, largest area first. Footprint axes are the part's local axes whose horizontal projection is ≥ 0.7 (fallback world X/Z). Grid offsets are sampled; the first spot whose `2 × 5 × 2` box at `feet + 2.7` is clear (`OverlapParams`: exclude character + candidate, `RespectCanCollide = true`) wins.
- Teleport moves the character with `PivotTo(CFrame.new(spot + Vector3.new(0, 3.2, 0)))` and zeroes `AssemblyLinearVelocity` / `AssemblyAngularVelocity`.
- Live verified 2026-12-27: all six sections of one round — Karma#2, Nuclear Power#3, Rows#4, Running On Circles#5, Reactor#6, Maelstrom#7 — landed Running at spot + 3.2, hp 100, no drop after 1.15 s. A later round's Windmills#2 landed at `(0.00, 24.85, 44.50)`, hp 100 after 1.2 s.

### Finish teleport and win registration

- The nearest `Finish` zone to `FinishGlow` is selected. The floor ray starts at **zone bottom + 1.0** (`zone.Position.Y - zoneExtY * 0.5 + 1.0`), goes 6 studs down, ignores character/zone/glow, uses `RespectCanCollide = true` and requires `Normal.Y >= 0.9`. The finish floor sits at zone bottom + 0.25; in rotated rounds probing from zone top + 1 hit overhead exit structure instead (e.g. y = 344.70 above the real floor at y = 322.00).
- A feet candidate must be inside the zone in XZ with a 0.15 margin and have a clear box at `feet + 2.7`. Search starts `glowHalf + 1.4` from the glow along the glow→zone direction, steps 0.8 up to `zoneHalf - 0.3`, and tries lateral offsets 0, ±1, ±2, ±3.
- Win detection is server-side. The client `PlayerGui.timer.timerScript` only listens to `Remotes.Game.playerWonEvent` and shows `"x" .. 2^winnerCount`. A direct teleport from the lobby into the zone did not register; entering the zone from outside does. `teleportToFinish` computes an approach point in zone-local space (from the spot, march away from the glow to the box exit, add 1.6 studs, raycast the same floor), places the character there, waits 0.15 s, then places it on the zone spot.
- Live verified 2026-12-27 on a rotated finish (`R = (0.92, 0, 0.38)`, glow `(101.16, 332.72, 41.90)`): spot `(99.41, 322.00, 41.18)` → landed `(99.41, 325.10, 41.18)`, hp 100, Running; `playerWonEvent` arrived as `who=awugyawghuiawg isMe=true`; timer multiplier became `x2`; `roundTime - timeLinear` began increasing (1.08 after 1.3 s).
- Other winner checks: `Remotes.Game.fetchRoundWinners:InvokeServer()` returned the current winners (`sta_y14300`, `hjseo110` in one test), and `GameValues.lastWinner` updates on the next round. Do not call `fetchRoundWinners` during round transitions — it can hang. `GameValues.winnerSpeedUp` is a per-round setting, not a winner flag; use `playerWonEvent`, the timer multiplier, or `roundTime - timeLinear > 0`.
- Finish orientation varies per round (axis-aligned, 45°, 22.6° observed); all coordinates are recomputed from the live round.

### Lobby spawn

- Uses `workspace.tower.sections.lobby.SpawnLocation` top surface (`CFrame:PointToWorldSpace(Vector3.new(0, Size.Y * 0.5, 0))`). Observed landings: `(0.01, 9.95, 22.11)` and `(0.00, 9.90, 22.10)`; lobby spawn positions carry a small random offset (e.g. `(-11.98, 9.95, 20.05)`).

### Movement

- Walk Speed clamps to 16–200 and writes `Humanoid.WalkSpeed`, reapplied every Heartbeat while not the default. Jump Power clamps to 50–300, sets `UseJumpPower = true` and writes `Humanoid.JumpPower`. Infinite Jump sets `Humanoid.Jump = true` every Heartbeat while enabled. Reset Movement returns 16 / 50 and turns Infinite Jump off.
- Live verified: WalkSpeed 72 → `Humanoid.WalkSpeed = 72`; JumpPower 130 → `JumpPower = 130`, `UseJumpPower = true`; reset → 16 / 50, character hp 100.

### KillBrick immunity

- ON by default. Creates a `workspace.KillbrickFlag` Folder; the game's KillBrick module checks for it and disables killbricks (`GameValues.killbricksDisabled`). Section spot selection also excludes parts tagged `KillBrick`. Live verified: flag exists, `killbrickImmunity = true`, character stayed hp 100.

### Anticheat bypass

- `dump-anticheat-hooks` (`scanConnections = true`) found no DataModel `__namecall` / `__index` / `__newindex` Lua hooks and no injected per-frame listeners. The moderation path is `Remotes.Moderation.kickUser.OnClientEvent` → `PlayerScripts.LocalScript` closure `kick` → `LocalPlayer:Kick()`.
- On load and on `CharacterAdded`: `hookfunction(getsenv(LocalScript).kick, no-op)` (once per closure) plus a `__namecall` wrapper that swallows `Kick` when `self == LocalPlayer` and `not checkcaller()`. Installed once per session. Live verified: `check-hook` reports `getgenv().__TowerOfHellToolkit.Guard.hookedKickFn` hooked, Guard flags both true, and no moderation kicks during tests. Cleanup restores the hook and original namecall if they are still ours.

### Cleanup and API

- The `getgenv().__TowerOfHellToolkit` guard runs the previous `Cleanup()` before loading. Cleanup disconnects Heartbeat / CharacterAdded, restores the hook and namecall, resets `Humanoid.WalkSpeed` to `GameValues.globalSpeed.Value` (or 16) and `JumpPower` to 50, destroys `KillbrickFlag`, and unloads the window.
- `getgenv().__TowerOfHellToolkit` exposes `Version`, `Cleanup`, `Status`, `SetWalkSpeed`, `SetJumpPower`, `SetInfiniteJump`, `SetKillbrickImmunity`, `TeleportToIndex`, `TeleportToFinish`, `TeleportToSpawn`, `FindSectionSpot`, `FindFinishSpot`, `RefreshSections`, `State`, `Guard`.

## Requirements

- Real executor (uses `hookfunction`, `getrawmetatable`, `setreadonly`, `getnamecallmethod`, `checkcaller`, `newcclosure`, `getsenv`, `getgenv`)
- 0xKun1 UI — embedded in the single file (offline, no remote library load)
- No rejoin restore is used (`queue_on_teleport` is not required)
