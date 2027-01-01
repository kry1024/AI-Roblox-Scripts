[← AI Roblox Scripts](../README.md) · [한국어](ko/regretevator-movement-toolkit.md)

# regretevator-movement-toolkit

Single-file Luau script for Regretevator [Elevator Simulator]. Live-verified on 0xKun1 UI (embedded offline fork of Rayfield Gen2), Real executor. Developer: 0xKun1

- `regretevator-movement-toolkit.luau` — 4,665 lines / 969,649 B (v1.4.0)
- Target place: Regretevator [Elevator Simulator] `4972273297` (placeVersion `8735`)
- Anticheat: none found — `dump-anticheat-hooks` reported C-closure DataModel metamethods (`__index` / `__namecall` / `__newindex`) and zero injected frame listeners, and a 1,086-script index scan found no kick or speed-enforcement code. The server-side Osmium effect system can overwrite `Humanoid.WalkSpeed`, so active Speed and Jump Power overrides re-apply every Heartbeat.

## Loading

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/regretevator-movement-toolkit.luau"))()
```

## Features

| Tab / Section | Description |
|---|---|
| Movement → Speed | Speed Override toggle · Speed slider 16–500 studs/s (default 16; dragging turns the override on) · Restore Speed button (back to 16, override off). Re-applies `WalkSpeed` every Heartbeat. |
| Movement → Jump | Jump Power Override toggle · Jump Power slider 15–500 (default 15; dragging turns the override on) · Restore Jump Power button (back to 15, override off, `JumpHeight` 7.2, `UseJumpPower = true`). Forces `UseJumpPower = true` and re-applies `JumpPower` every Heartbeat. |
| Movement → Fly | Fly toggle · Fly Speed slider 10–500 studs/s (default 64). WASD moves relative to the camera, Space rises, Left Ctrl or C descends. While flying the character faces the camera direction including up/down pitch, and the flight replicates to other players. |
| Movement → Noclip | Noclip toggle. Turns off `CanCollide` on every character part; off restores each part's original value. |
| Movement → Infinite Jump | Infinite Jump toggle. Each fresh Space press jumps again while airborne; holding Space does not keep rising — tap repeatedly. |
| Visuals → Fullbright | Fullbright toggle. Brightness 2, ClockTime 14, white Ambient/OutdoorAmbient, global shadows off, FogEnd 100000. Client-side only; the original Lighting values are saved when enabled and restored when disabled or unloaded. |
| Visuals → Overlay | Player Overlay toggle (on by default). Separate translucent panel at the top right, outside the toolkit window: total players, alive players this round, round time left and players currently in spectate mode. Draggable; the new position is kept while the session lasts. |
| Coins → Coins | Collect All Coins button. Moves through every Coin-tagged part on the floor, touches it and counts the parts the server removed, then returns to the starting position. Shows `Coins collected: X / Y`. Refuses when dead, spectating or when the floor has no coins. |
| Rounds → Round Complete | Round Complete button + keybind. On goal-area floors it moves the character onto the floor's `WinPart`, fires touch interest and waits up to 0.6 s for the server's `PlayerWonUI` completion signal. If the touch is not accepted it returns to the starting position. Floors without a `WinPart` report `This floor has no goal area (WinPart)`. |
| Keybinds (all features) | Every feature has its own keybind control — Speed, Jump Power, Fly, Noclip, Infinite Jump, Fullbright, Player Overlay, Round Complete — all default to None (`Enum.KeyCode.Unknown`), rebindable in the GUI. 0.2 s debounce per key. The window show/hide key is the 0xKun1 UI default `K` (Settings → General → Toggle Keybind). |

## How it works

### Game structure

- PlaceId `4972273297`, placeVersion `8735`. Game name: `Regretevator [Elevator Simulator]`.
- LocalPlayer character is R6. Measured defaults: `Humanoid.WalkSpeed = 16`, `Humanoid.JumpPower = 15`, `Humanoid.JumpHeight = 7.2`, `Humanoid.UseJumpPower = true`, `Workspace.Gravity = 45`.
- Anticheat: `dump-anticheat-hooks` (`scanConnections: true`) showed pure C-closure DataModel metamethods (`__index` / `__namecall` / `__newindex`) and zero injected frame listeners. A 1,086-script index scan found no `:Kick(` call and no speed-enforcement code. The script fires no remote and blocks none; it only writes Humanoid values, the root CFrame, local Lighting, and calls `firetouchinterest` against Coin parts and WinPart.
- Server-side effect note: the game's Osmium effect system can overwrite `Humanoid.WalkSpeed` on emote/boost events; while an override is on, the Heartbeat re-apply puts the slider value back on the next frame.
- Floor state values: `workspace.Values.CurrentRoom` (ObjectValue → the current floor model, nil while transitioning), `room.RoomSettings` attributes (`EndFloorViaWait`, `RoomTime`, `ProperName`, `OpenDoors`, ...), `workspace:GetAttribute("FloorTimestampEnd")` (server unix time the floor ends), `workspace.Needed:GetAttribute("FloorOngoing")` (boolean), `player:GetAttribute("InElevator")`, `player:GetAttribute("SessionCoins")`, and CollectionService tags `Coin` and `Spectators`.
- `EndFloorViaWait = true` appears on time-based floors too, so it does not identify goal-area floors; the script keys on the presence of a `WinPart`.
- Input note: in this game `UserInputService.JumpRequest` does not fire for the Space key (live-tested: 0 events). Infinite Jump therefore uses `UserInputService.InputBegan` / `InputEnded`.

### Speed and Jump Power

- Speed Override writes `Humanoid.WalkSpeed = speedValue`; dragging the slider turns the override on. While enabled, a Heartbeat check writes the value again whenever something changes it. Restore sets 16 and turns the override off.
- Jump Power Override forces `Humanoid.UseJumpPower = true` and writes `JumpPower = jumpValue`; dragging the slider turns the override on. The Heartbeat check restores both if something changes them. Restore writes the defaults (`UseJumpPower = true`, `JumpPower = 15`, `JumpHeight = 7.2`) and turns the override off.
- Respawn: `CharacterAdded` waits for `Humanoid` and `HumanoidRootPart`, then re-applies active Speed, Jump Power, Noclip and Fly state to the new character.
- Live verified: Speed 80 applied → an external overwrite was reverted to 80 → Restore gave 16 and override off. Jump Power 120 applied (`UseJumpPower = true`) → an overwrite was reverted to 120 → Restore gave 15 / 7.2 / override off.

### Fly

- On enable: zeroes `HumanoidRootPart.AssemblyLinearVelocity`, stores the current root position as `flyPosition`, and sets `Humanoid.PlatformStand = true`.
- Every `RenderStepped`: reads the camera CFrame and `UserInputService:IsKeyDown` for W / S / A / D (camera-relative), Space (+Y) and Left Ctrl or C (−Y). The direction is normalized; displacement is `flySpeed * min(deltaTime, 0.1)`. The root is set to `CFrame.new(newPosition) * camera.CFrame.Rotation` and its velocity is kept at zero, so the character faces the camera's full rotation (yaw + pitch) and does not drift while hovering.
- Visibility: `HumanoidRootPart` is client-owned, so setting its CFrame every frame replicates position and rotation to the server and other clients — Fly is real flight, not a camera or local-only effect. No BodyMover instances are created.
- On disable: `flyPosition = nil`, `PlatformStand = false`.
- Live verified: while flying `PlatformStand = true`; root LookVector vs camera LookVector dot ≈ 1.0 including pitch; hover drift 0.0016 studs over 0.5 s; W moved along the camera's LookVector; Space rose and C descended; tapping the `F` keybind turned Fly off and synced the toggle. After switching Fly off in mid-air the game's own spectator/respawn flow returned the character to the lobby.

### Noclip

- While enabled, every `Stepped` sets `CanCollide = false` on the character's `BasePart`s and stores each part's original value the first time it is changed. Disabling restores the stored values and clears the map.
- Live verified: enabling set 13 parts to `CanCollide = false`; disabling restored `Head`, `HumanoidRootPart` and `Torso` to `true` (the limbs were already `false` by default) and `noclipParts` returned to 0.

### Infinite Jump

- `InputBegan` for Space (keyboard, `gameProcessed == false`) only acts on a fresh press (`spaceHeld` false → true), so holding Space does not repeat. `InputEnded` clears `spaceHeld`. While `spaceHeld` is true, the Heartbeat clears `Humanoid.Jump`.
- `triggerInfiniteJump()` returns early when Infinite Jump is off, Fly is on, or the character is dead; otherwise it calls `SetStateEnabled(Jumping, true)` and `ChangeState(Jumping)`.
- Live verified: holding Space for 2.5 s rose only 0.67 studs and then stopped (no continuous climb); each new Space press while airborne jumps again.

### Fullbright

- Values written to the local `Lighting`: `Brightness = 2`, `ClockTime = 14`, `Ambient = Color3.fromRGB(255,255,255)`, `OutdoorAmbient = Color3.fromRGB(255,255,255)`, `GlobalShadows = false`, `FogEnd = 100000`.
- On enable the original values of those six properties are saved once; on disable or `Cleanup()` they are written back. While enabled the values are re-applied every Heartbeat because floor changes alter `Lighting`.
- Client-side only — other players are unaffected.
- Live verified: `Lighting.Brightness` 0.15 → 2 while on → 0.15 restored when off; `ClockTime` restored as well.

### Overlay

- A separate `ScreenGui` (`RegretevatorToolkitOverlay`) is created under `gethui()` (falling back to `CoreGui`, then `PlayerGui`), with `IgnoreGuiInset = true`, `DisplayOrder = 2147483647` and `ResetOnSpawn = false`. It is not parented to the toolkit window and stays visible when the window is hidden.
- Panel: 260 px wide, `AutomaticSize = Y`, background `RGB(16,16,20)` at `BackgroundTransparency = 0.35`, labels in `RobotoMono`.
- Text: title `0xKun1 | Regretevator`; `Players: N` = `#Players:GetPlayers()`; `Alive: N` = players with `InElevator == true`, no `Spectators` tag, and a living Humanoid (`Health > 0`, state not `Dead`); `Round: MM:SS` (or `Round: lobby` / `Round: --:--`) = `FloorTimestampEnd − workspace:GetServerTimeNow()` while `workspace.Needed.FloorOngoing == true`; `Spectating (N): names` = players carrying the `Spectators` CollectionService tag.
- The game keeps "who is watching whom" client-side only (`CameraSubject` / spectator target are local), so the panel cannot list players watching you; it lists players in spectate mode instead.
- Refresh: accumulated in `Heartbeat`, updated every 0.25 s. Dragging: `InputBegan` on the panel starts tracking `UserInputService.InputChanged`; the position is clamped inside the camera viewport and stored in `overlayPosition`, which is reused when the overlay is rebuilt.
- Live verified: overlay showed on the top right with `Players`, `Alive`, `Round` timer and `Spectating` lines, updated every 0.25 s; dragging moved the panel and kept the new position.

### Coins

- The button reads `CollectionService:GetTagged("Coin")`, keeps `BasePart`s inside `workspace`, then for each coin sets `HumanoidRootPart.CFrame = CFrame.new(coin.Position) * originalRotation`, calls `firetouchinterest(root, coin, true)`, waits 0.1 s, calls `firetouchinterest(root, coin, false)`, and counts the coin as collected when it has been removed (`coin.Parent == nil`) — the server owns the actual collection. It ends by restoring the starting CFrame with zero velocity.
- Guards: `busy` while a run is in progress, `no_character` when there is no living character, `spectating` when the player has the `Spectators` tag, `no_coins` when the floor has none. If Fly is on, `flyPosition` follows the coins and is restored afterwards.
- Live verified by the user on real floors; `SessionCoins` (player attribute) is updated by the game, not by the script.

### Round Complete

- Goal: some floors end early when the player reaches a goal area. The server Script inside the floor handles the touch itself; there is no client-callable "complete floor" remote in `ReplicatedStorage.RE`. `ServerStorage.Events.PlayerCompletedFloor` / `Common.PlayerCompletedFloor(player)` is server-only, and `RE.PlayerWonUI` is the server → client notification that the floor was completed. `RE.FloorGuiEnd` / `FloorGUI.FireEndEvent` is only the end-of-floor UI animation.
- Goal part lookup (`getWinParts`): descendants of the current floor (`workspace.Values.CurrentRoom.Value`) that are `BasePart`s whose lowercased name contains `winpart`, excluding anything under the floor's `RoomScript` (the template copies). Observed parts:
  - `Workspace.Minefield.Build.WinPart` — 20.86 × 10.33 × 27.28 studs, `CanTouch = true`.
  - `Workspace.GumballMachine.Build.Generated.EndColumn.WinPart` — 3 × 3 × 3 studs; the template `Workspace.GumballMachine.RoomScript.EndColumn.WinPart` is excluded.
  - `Workspace.RedBallTemple.Build.WinPart` — 62 × 22 × 54 studs, `CanTouch = true`, `CanCollide = false`.
  - `Workspace.FruityBeatBlockStudio.Build.Ending.WinPart` — 100 × 52 × 49.5 studs.
  - `Workspace.WhoKilledYouObby.Build.Ending.WinPart` — 79 × 14 × 57 studs.
  - A floor named `SnowySlope` also had a real `WinPart` (log only).
- Sequence (`completeRound`):
  1. Guards: `busy` if already running, `no_character` if the character is missing or `Health <= 0`, `spectating` if the player has the `Spectators` tag, `no_round` if `CurrentRoom` is not an Instance, `no_win_part` if no goal part exists.
  2. Connects `RE.PlayerWonUI.OnClientEvent` (pcall) to catch the completion signal.
  3. For each goal part: sets `HumanoidRootPart.CFrame = CFrame.new(winPart.Position) * originalRotation`, updates `flyPosition` when Fly is on, calls `firetouchinterest(root, winPart, true)`, polls 12 × 0.05 s (0.6 s) for the signal, then `firetouchinterest(root, winPart, false)`.
  4. Success when the signal arrived or the part was removed; `lastWinPart` records the part's full name and the notification shows `Round complete triggered`.
  5. If no part was accepted: restores the original CFrame with zero velocity and the original `flyPosition`, and shows `Could not complete this round (no WinPart touch accepted)`.
- The button returns immediately after starting the move and reports its outcome through the notification, `Status().completingRound`, `Status().lastRoundComplete` and `Status().lastWinPart`.
- Live observation status (v1.4.0): the WinPart lookup and touch flow were exercised on `RedBallTemple`, `FruityBeatBlockStudio` and `WhoKilledYouObby`. The character moved onto the WinPart and the local `Touched` event fired with the character's parts (13 hits on `WhoKilledYouObby`), but no `PlayerWonUI` completion signal arrived in those runs — the character was standing in the lobby (far from the floor) at that time. Completion from inside a goal floor is therefore not yet confirmed; test it manually while standing in the round.

### Keybinds, UI, Cleanup and API

- Window: `Rayfield:CreateWindow({ name = "Regretevator Toolkit", subtitle = "by 0xKun1", sidebarLayout = true })` with tabs `Movement` (Speed, Jump, Fly, Noclip, Infinite Jump), `Visuals` (Fullbright, Overlay), `Coins` (Coins) and `Rounds` (Round Complete). The 0xKun1 UI library is embedded in the file (offline, no remote loadstring).
- Keybinds: `CreateKeybind` for every feature, all defaulting to `Enum.KeyCode.Unknown` (shown as None). Each callback is wrapped in a 0.2 s debounce (`KEY_DEBOUNCE = 0.2`). A keybind toggles the feature and syncs the matching toggle. The window show/hide key remains the library's `K` (Settings → General → Toggle Keybind).
- Toggle sync: script-side setters sync the matching toggle via `toggle:Set(enabled, true)`; Restore also resets the slider without firing its callback.
- Duplicate-run guard: `getgenv().__RegretevatorToolkit` — if a previous instance exists, its `Cleanup()` runs first.
- `Cleanup()` disconnects all connections, stops Fly, restores every Noclip part's original `CanCollide`, destroys the overlay, restores Lighting, resets `PlatformStand = false`, `WalkSpeed = 16`, `UseJumpPower = true`, `JumpPower = 15`, `JumpHeight = 7.2`, unloads the window with `Window:Unload()`, and clears the global.
- `getgenv().__RegretevatorToolkit`: `Version` (`1.4.0`), `State`, `Cleanup`, `SetSpeedEnabled`, `SetSpeedValue`, `RestoreSpeed`, `SetJumpEnabled`, `SetJumpValue`, `RestoreJump`, `SetFlyEnabled`, `SetFlySpeed`, `SetNoclipEnabled`, `SetInfiniteJumpEnabled`, `SetFullbrightEnabled`, `SetOverlayEnabled`, `CollectAllCoins`, `CompleteRound`, `Status`.
- `Status()` fields: `speedEnabled`, `speedValue`, `jumpEnabled`, `jumpValue`, `flyEnabled`, `flySpeed`, `noclipEnabled`, `infiniteJump`, `fullbrightEnabled`, `overlayEnabled`, `overlayParent`, `overlayPosition`, `overlayText` (players, alive, timer, spectators), `collectingCoins`, `lastCoinCollected`, `lastCoinTotal`, `coinCount`, `completingRound`, `lastWinPart`, `lastRoundComplete`, `winPartCount`, `spaceHeld`, `lightingBrightness`, `lightingClockTime`, `walkSpeed`, `jumpPower`, `useJumpPower`, `platformStand`, `humanoidState`, `position`, `cameraLook`, `rootLook`, `noclipParts`, `uiToggles` (speed, jump, fly, noclip, infiniteJump, fullbright, overlay).
- Verification notes: `check-script` reports 0 errors / 0 warnings on the pre-embed stub; the script produces no console problems.

## Requirements

- Real executor (`getgenv`, `firetouchinterest`, `gethui`, `loadstring` / `loadfile` to run the script; the embedded 0xKun1 UI uses the executor's filesystem/input globals)
- 0xKun1 UI — embedded in the single file (offline, no remote library load)
- No rejoin restore is used (`queue_on_teleport` is not required)
