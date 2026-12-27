[← AI Roblox Scripts](../README.md) · [한국어](ko/tower-of-hell-toolkit.md)

# tower-of-hell-toolkit

Single-file Luau toolkit for Tower of Hell and Pro Tower of Hell (지옥의 타워). 0xKun1 UI (embedded offline fork of Rayfield Gen2), live-verified on Real executor. Developer: 0xKun1

- `tower-of-hell-toolkit.luau` — 5,266 lines / 997,120 B (v2.2.1)
- Target place: Tower of Hell `1962086868` (placeVersion `2467`) / Pro Tower of Hell `3582763398` (placeVersion `952`)
- Anticheat: server-side moderation only — `Remotes.Moderation.kickUser` → `PlayerScripts.LocalScript` `kick()` closure → `LocalPlayer:Kick()`; no client DataModel metatable hooks or injected frame listeners. Bypassed client-side by hooking the `kick` closure and blocking `Kick` namecalls. A kick issued by the server directly cannot be undone (observed: Error Code 267 `See ya later` 28 s after a server hop, and the account's next Pro Tower join was redirected to Tower of Hell Appeals `5253186791`), and server-owned `data.localban` cannot be cleared from the client (it turned `true` after teleport use and stayed `true`).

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
| Autofarm | Auto Server Hop toggle (default ON), Start Autofarm, Stop Autofarm, live status and detail (phase, highestSection, coins, round time left, last payout, rounds, coins earned, hops) |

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

### Autofarm (coin-only rounds + server hop)

- `climbToFinishSection` is shared by `runToFinish` and Autofarm. It reads `highestSection` and steps through section indices `max(2, hs + 1) .. finishIndex - 1`, waiting up to 4 s for `highestSection >= i` after each step, then teleports to the finish section's lowest safe platform (`findSectionSpot(finishSection)`) and confirms `highestSection >= finishIndex`. Autofarm stops there and never calls `enterFinishZone()`.
- `runAutofarmLoop` polls `workspace.tower:GetAttribute("CreatedAt")` every 0.25 s for a new value. The wait deadline is `(roundTimeout - roundTime) + 60 s` grace (`roundTimeout = 600` observed in Pro Tower). After the round changes, `waitForAutofarmPayout` polls `ReplicatedStorage.data.<UserId>.coins` for up to 15 s and records the increase as `lastPayout`; it continues only after a confirmed coin increase.
- `Auto Server Hop` (default ON): `request` sends `GET https://games.roblox.com/v1/games/<PlaceId>/servers/Public?sortOrder=Asc&limit=100&excludeFullGames=true`; entries with `id == game.JobId` or full servers are skipped, and the lowest `playing` count wins (ties: higher `fps`). It queues a bootstrap with `queue_on_teleport`, calls `TeleportService:TeleportToPlaceInstance(game.PlaceId, target.id, LocalPlayer)`, and waits up to 10 s to confirm leaving the old job. The bootstrap retries `loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/tower-of-hell-toolkit.luau"))()` up to 3 times, waits 4 s for the joiner to settle, then calls `getgenv().__TowerOfHellToolkit.StartAutofarm()`. With Auto Server Hop OFF, Autofarm stays on the same server and starts the next round after payout.
- Failure handling: `waitForAutofarmReady` requires 2.5 s of a stable live character (`AUTOFARM_SETTLE_TIME`; 20 s timeout, `phase = "waiting_character"`) before climbing, because a fresh-server join resets the character shortly after loading. A character change or respawn during the climb resets the failure counter and returns to `waiting_character`; a round change resets it and waits for the next round; other failures retry after 1 s and stop Autofarm after 3 consecutive failures (`state.autofarm.phase = "error"`). Stop Autofarm sets `enabled = false`; the loop exits at its next 0.25 s poll (or after the current teleport wait).
- Live verification (2026-12-27): v2.2.0 on job `378588b8-f17f-4472-bcd6-c96564aab93f` climbed `highestSection` 1→14 in ~12 s and stopped on the finish-section platform (nearest Finish 47.7 studs away, not entered); after round `1798352515` ended, `coins` went 450→700 (+250) and `xp` 850→1100. The queued hop moved to `5f828de9-2182-47b5-9046-58ed852f27a0`, where the bootstrap auto-loaded v2.2.0. On that fresh server v2.2.0 auto-start failed section 4 three times (`progress not confirmed at section 4`) while the post-join character was being reset; manual `TeleportToIndex(4)` succeeded. v2.2.1 added startup stabilization: on `5f828de9...`, `StartAutofarm` reached `highestSection 14/14` and `waiting_round`; the round-end payout raised `coins` 700→950 (+250), and the automatic hop moved to job `39325725-62d9-42d3-9e4f-53062ae0fd44`. The v2.2.1 bootstrap then auto-started on the fresh server and climbed 1→14 to `waiting_round` (`highestSection 14/14`, coins 950, round left ~303 s) without a manual load. StopAutofarm/GUI verification (2026-12-27, v2.2.1, alt account userId `12013597544`): after the alt account was redirected to the Appeals place, the toolkit was loaded there (`5253186791`, job `49220339-85fd-4f3c-bd8c-9ed36a849b8a`), logging `Kick closure: HOOKED | Kick namecall: BLOCKED` with `Status()` `kickClosureHooked=true`, `namecallBlocked=true`, `killbrickImmunity=true`. The 0xKun1 UI (under `gethui()`) showed `Autofarm` tab, `Coin autofarm (no Finish)`, `Auto Server Hop` (default ON, `autoHop=true`), `Start Autofarm`, `Stop Autofarm`, `Autofarm status`, `Autofarm detail`. `StartAutofarm()` returned `true`; 0.8 s later `enabled=true, running=true, phase="waiting_character", message="waiting for character to stabilize"`, label `Autofarm: waiting_character - waiting for character to stabilize | rounds 0 | earned 0 coins | hops 0`, detail `Autofarm detail: highestSection 1 / 8 | coins 0 | round left 271s | last payout +0`. `StopAutofarm("verification-stop")` returned `true`; immediately `enabled=false, phase="stopped", message="verification-stop", running=true`, and 1.5 s later `running=false, message="stopped"` with label `Autofarm: stopped - stopped | rounds 0 | earned 0 coins | hops 0`. No toolkit console errors (the only error in that client was the pre-existing `Knit is not a valid member of Folder "ReplicatedStorage.Packages"` line logged before the toolkit loaded).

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
- Limitations: the guard only stops client-executed kicks (`kick()` closure / `Kick` namecall). A server-issued kick or redirect is outside client control, and `data.localban` is server-owned and cannot be cleared from the client. After teleport use `localban` became `true`; it persisted across rounds even though the ordered run was credited +100 coins at round end. Observed server-side kick: after Autofarm hopped to job `39325725-62d9-42d3-9e4f-53062ae0fd44` (joined 06:40:47Z), the server kicked the alt account 28 s later at 06:41:15Z (`Error: Server Kick Message: See ya later`, Roblox Error Code 267), which the hook cannot block. The next launch into Pro Tower `3582763398` was redirected by the server to Tower of Hell Appeals (`5253186791`, job `49220339-85fd-4f3c-bd8c-9ed36a849b8a`) within ~2 s (07:27:03.9Z join → 07:27:05.8Z join 5253186791); in that place the account's data read `coins=0`, `highestSection=0`, `localban=false`. The exact server-side trigger/threshold is not visible in client scripts or logs.

### Cleanup and API

- The `getgenv().__TowerOfHellToolkit` guard runs the previous `Cleanup()` before loading. Cleanup disconnects Heartbeat / CharacterAdded, restores the hook and namecall, resets `Humanoid.WalkSpeed` to `GameValues.globalSpeed.Value` (or 16) and `JumpPower` to 50, destroys `KillbrickFlag`, clears `finishWinCreatedAt`, stops Autofarm (`enabled` / `running` false, phase `stopped` / `unloaded`), and unloads the window.
- `getgenv().__TowerOfHellToolkit`: `Version` (`2.2.1`), `Cleanup`, `Status`, `SetWalkSpeed`, `SetJumpPower`, `SetInfiniteJump`, `SetKillbrickImmunity`, `StartAutofarm`, `StopAutofarm`, `TeleportToIndex`, `TeleportToFinish` (`runToFinish`), `EnterFinishZone`, `TeleportToSpawn`, `FindSectionSpot`, `FindFinishSpot`, `RefreshSections`, `State`, `Guard`.
- `Status()` fields: `kickClosureHooked`, `namecallBlocked`, `walkSpeed`, `jumpPower`, `infiniteJump`, `killbrickImmunity`, `killbrickFlagCreated`, `speedSetting`, `jumpSetting`, `selectedSectionIndex`, `finishIndex`, `finishing`, `finishWinRound`, `highestSection`, `coins`, `localban`, and `autofarm` (`enabled`, `running`, `autoHop`, `phase`, `message`, `roundsCompleted`, `coinsEarned`, `lastPayout`, `hops`, `lastHopJobId`, `lastError`).

## Requirements

- Real executor (`hookfunction`, `getrawmetatable`, `setreadonly`, `getnamecallmethod`, `checkcaller`, `newcclosure`, `getsenv`, `getgenv`; Autofarm server hop uses `request` or `http_request`, `queue_on_teleport`, `HttpService:JSONDecode`, `TeleportService:TeleportToPlaceInstance`)
- 0xKun1 UI — embedded in the single file (offline, no remote library load)
- Autofarm server hop queues the public raw script loader with `queue_on_teleport`; no manual rejoin restore is needed
