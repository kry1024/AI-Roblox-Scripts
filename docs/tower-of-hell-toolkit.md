[← AI Roblox Scripts](../README.md) · [한국어](ko/tower-of-hell-toolkit.md)

# tower-of-hell-toolkit

Single-file Luau toolkit for Tower of Hell (지옥의 타워). 0xKun1 UI (embedded offline fork of Rayfield Gen2), live-verified on Real executor. Developer: 0xKun1

- `tower-of-hell-toolkit.luau` — 4,737 lines / 974,193 B (v2.1.0)
- Target place: Tower of Hell `1962086868` (placeVersion `2467`)
- Anticheat: server-side moderation only — `Remotes.Moderation.kickUser` → `PlayerScripts.LocalScript` `kick()` closure → `LocalPlayer:Kick()`; no client DataModel metatable hooks or injected frame listeners. Bypassed client-side by hooking the `kick` closure and blocking `Kick` namecalls. A kick issued by the server directly cannot be undone, and server-owned `data.localban` cannot be cleared from the client (it turned `true` after teleport use and stayed `true`).

## Loading

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/tower-of-hell-toolkit.luau"))()
```

## Features

| Tab | Description |
|---|---|
| Movement | Walk Speed 16–200, Jump Power 50–300, Infinite Jump toggle, Reset Movement |
| Protection | Anticheat bypass status + Reinstall Bypass button, KillBrick Immunity toggle (default ON) |
| Teleport | Live section dropdown (Lobby, tower sections, Finish), Teleport to Selected Section, Run to Finish (Full Coins), Teleport to Lobby Spawn, Refresh Section List, current tower / server progress / Finish run status |

## How it works

### Tower structure

- `workspace.tower.sections` holds the lobby (`i = 1`), the tower sections (`i = 2..N-1`) and `finish` (`i = N`, `8` in observed rounds). Layout, section names and orientation are regenerated every round, so indices are discovered live: Finish is the section named `finish` or the highest `i`; no coordinates are cached across rounds. The dropdown refreshes when the tower signature changes (checked every 1.5 s on Heartbeat).
- `workspace.tower.finishes` holds 16 invisible `Finish` trigger parts (`3 × 21.95 × 42`, `CanCollide = false`, `CanTouch = true`) around the top. `sections.finish.FinishGlow` is a `1 × 21.95 × 22` slab, and `finish.exit.carpet` is the finish floor.
- `ReplicatedStorage.data.<UserId>` holds player progress: `highestSection`, `coins`, `xp`, `localban`, `visitedSections` (accumulates across rounds), `highestPoint`, `timeInGame`, etc.
- `ReplicatedStorage.GameValues` children observed live: `bunnyJumping`, `globalJumps`, `skip`, `skipped`, `winnerSpeedUp`, `killbricksDisabled`, `roundTime`, `timeLinear`, `globalSpeed`, `towerRegenerating`, `lastWinner`, `roundTimeout` (480 and 600 observed). `tower` also carries a `CreatedAt` attribute identifying the round.

### Section teleport

- Candidates: `BasePart` with `CanCollide`, `Transparency < 1`, not tagged `KillBrick`. World extents give `ex, ey, ez`; acceptance requires `max(|RightVector.Y|, |UpVector.Y|, |LookVector.Y|) >= 0.95`, `ey <= 2.5` and `ex * ez >= 6`. The top surface is `Vector3.new(X, Y + ey * 0.5, Z)`.
- Candidates are sorted lowest top first, anchored first, largest area first. Each part's footprint samples offsets along its horizontal local axes; the first spot whose `2 × 5 × 2` box at `feet + 2.7` is clear (`OverlapParams`: exclude character + candidate, `RespectCanCollide = true`) wins.
- Teleport moves the character with `PivotTo(CFrame.new(spot + Vector3.new(0, 3.2, 0)))` and zeroes `AssemblyLinearVelocity` / `AssemblyAngularVelocity`.
- Live verified: all six sections of one round (Karma#2 through Maelstrom#7) landed Running at spot + 3.2, hp 100, no drop after 1.15 s; a later round's Windmills#2 landed at `(0.00, 24.85, 44.50)`, hp 100 after 1.2 s.

### Run to Finish (full coins)

- `runToFinish` guards against overlapping runs (`state.finishing`) and against a repeated run in the same round (`state.finishWinCreatedAt` holds the round `CreatedAt` after a confirmed win → returns `"finish already confirmed this round"`).
- It reads `highestSection` from player data. If it is `< 1`, it teleports to the lobby `SpawnLocation` and waits for `highestSection >= 1` (8 s timeout). Then, for every section index from `max(2, hs + 1)` up to `finishIndex - 1`, it stages `"Section <i>/<N>: <name>"`, teleports to that section's lowest safe platform, waits up to 4 s for `highestSection >= i`, and settles 0.15 s. Sections are therefore always visited in order: teleporting straight to Finish from a lower `highestSection` is what sets server-side `localban`.
- Next it stages the Finish section itself (`findSectionSpot(finishSection)`), waits for `highestSection >= finishIndex`, then enters the Finish trigger from outside: an approach point is computed in the zone's local space (march from the spot away from `FinishGlow` to the box edge, +1.6 studs, same floor raycast), the character is placed there and waits 0.5 s, then is moved toward the zone spot in 10 `PivotTo` steps of 0.03 s.
- Win confirmation: before entering, it connects `Remotes.Game.playerWonEvent.OnClientEvent` and matches the argument against `LocalPlayer`, its name or its UserId. Inside the zone it polls every 0.05 s for up to 10 s: success is `playerWonEvent` for the local player, a `coins` increase, or `lastWinner` matching the local player. A round change before confirmation re-checks final coins/winner. On success it stores `finishWinCreatedAt = runCreatedAt`.
- Floor probe and zone geometry: the nearest `Finish` zone to `FinishGlow` is selected; the floor ray starts at **zone bottom + 1.0**, goes 6 studs down, ignores character/zone/glow, uses `RespectCanCollide = true`, and requires `Normal.Y >= 0.9`. Probing from zone top + 1 hit overhead exit structure in rotated rounds. Feet candidates must be inside the zone in XZ with a 0.15 margin and have a clear `2 × 5 × 2` box at `feet + 2.7`.
- Live verified 2026-12-27 on a fresh account (`highestSection=1`, `coins=0`, `xp=0`, `localban=false`, round `CreatedAt=1798350152`): `TeleportToFinish()` returned `ok=true` in **3.74 s** with `"Finish confirmed - win event received (coins credited at round end)"`; `playerWonEvent` arrived once with the local player as argument; `highestSection` went `1 → 8`; `coins` stayed `0` during the round; `localban` went `false → true`. When the round ended, `coins 0 → 100`, `xp 0 → 100`, `lastWinner` became the local player, and the next round started normally (no kick) with `localban` still `true`.
- Coins are credited at **round end**, not on zone entry — the old 10 s in-round coin check could not see the +100 and wrongly reported failure. The timer's `winnerCount` (`playerWonEvent` in `PlayerGui.timer.timerScript`) and `GameValues.lastWinner` on the next round are the other observable signals. Do not call `fetchRoundWinners` during round transitions — it can hang.

### Lobby spawn

- Uses `workspace.tower.sections.lobby.SpawnLocation` top surface (`CFrame:PointToWorldSpace(Vector3.new(0, Size.Y * 0.5, 0))`). Observed landings: `(0.01, 9.95, 22.11)` and `(0.00, 9.90, 22.10)`; lobby spawn positions carry a small random offset (e.g. `(-11.98, 9.95, 20.05)`).

### Movement

- Walk Speed clamps to 16–200 and writes `Humanoid.WalkSpeed`, reapplied every Heartbeat while not the default. Jump Power clamps to 50–300, sets `UseJumpPower = true` and writes `Humanoid.JumpPower`.
- Infinite Jump: while enabled, Heartbeat is debounced to one call per 0.06 s (`INFINITE_JUMP_INTERVAL`) and calls `Humanoid:ChangeState(Enum.HumanoidStateType.Jumping)` (the earlier `Humanoid.Jump = true` approach did not register jumps in practice).
- Reset Movement returns 16 / 50 and turns Infinite Jump off.
- Live verified v2.1.0: enabled 0.35 s → root `y 9.74 → 26.89` (+17.15), `AssemblyLinearVelocity.Y = 46.46`, hp 100; disabled → settled back at `y 9.74`, hp 100. Earlier v2.0.0 test: `9.95 → 24.34` (+14.39, `vy = 47.28`).

### KillBrick immunity

- ON by default. Creates a `workspace.KillbrickFlag` Folder; the game's KillBrick module checks for it and disables killbricks (`GameValues.killbricksDisabled`). Section spot selection also excludes parts tagged `KillBrick`. Live verified: flag exists, `killbrickImmunity = true`, character stayed hp 100.

### Anticheat bypass

- `dump-anticheat-hooks` (`scanConnections = true`) found no DataModel `__namecall` / `__index` / `__newindex` Lua hooks and no injected per-frame listeners. The moderation path is `Remotes.Moderation.kickUser.OnClientEvent` → `PlayerScripts.LocalScript` closure `kick` → `LocalPlayer:Kick()`.
- On load and on `CharacterAdded`: `hookfunction(getsenv(LocalScript).kick, no-op)` (once per closure) plus a `__namecall` wrapper that swallows `Kick` when `self == LocalPlayer` and `not checkcaller()`. Installed once per session. Live verified: load log reports `Kick closure: HOOKED | Kick namecall: BLOCKED`; `check-hook` reports `getgenv().__TowerOfHellToolkit.Guard.hookedKickFn` hooked (Lua closure); Guard flags both true; no moderation kicks during tests; no new console errors after reload (the game's own `Knit is not a valid member of Folder "ReplicatedStorage.Packages"` error at console seq 0 appears before toolkit load).
- Limitations: the guard only stops client-executed kicks (`kick()` closure / `Kick` namecall). A server-issued kick or redirect is outside client control, and `data.localban` is server-owned and cannot be cleared from the client. After teleport use `localban` became `true`; it persisted across rounds even though the ordered run was credited +100 coins at round end.

### Cleanup and API

- The `getgenv().__TowerOfHellToolkit` guard runs the previous `Cleanup()` before loading. Cleanup disconnects Heartbeat / CharacterAdded, restores the hook and namecall, resets `Humanoid.WalkSpeed` to `GameValues.globalSpeed.Value` (or 16) and `JumpPower` to 50, destroys `KillbrickFlag`, clears `finishWinCreatedAt`, and unloads the window.
- `getgenv().__TowerOfHellToolkit`: `Version` (`2.1.0`), `Cleanup`, `Status`, `SetWalkSpeed`, `SetJumpPower`, `SetInfiniteJump`, `SetKillbrickImmunity`, `TeleportToIndex`, `TeleportToFinish` (`runToFinish`), `EnterFinishZone`, `TeleportToSpawn`, `FindSectionSpot`, `FindFinishSpot`, `RefreshSections`, `State`, `Guard`.
- `Status()` fields: `kickClosureHooked`, `namecallBlocked`, `walkSpeed`, `jumpPower`, `infiniteJump`, `killbrickImmunity`, `killbrickFlagCreated`, `speedSetting`, `jumpSetting`, `selectedSectionIndex`, `finishIndex`, `finishing`, `finishWinRound`, `highestSection`, `coins`, `localban`.

## Requirements

- Real executor (`hookfunction`, `getrawmetatable`, `setreadonly`, `getnamecallmethod`, `checkcaller`, `newcclosure`, `getsenv`, `getgenv`)
- 0xKun1 UI — embedded in the single file (offline, no remote library load)
- No rejoin restore is used (`queue_on_teleport` is not required)
