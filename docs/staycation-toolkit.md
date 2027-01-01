[← AI Roblox Scripts](../README.md) · [한국어](ko/staycation-toolkit.md)

# staycation-toolkit

Single-file Luau toolkit for Secret Staycation. 0xKun1 UI (embedded offline fork of Rayfield Gen2), live-verified on Real executor.

- `staycation-toolkit.luau` — 9,167 lines / 1,160,325 B (0xKun1 UI library embedded; pushed via local git)
- Target places: Home `15240723287` · Hide and Seek `17866306278` · Juice Party `133333001204850`
- All movement uses only `Character:PivotTo` and official game remote calls. It never creates `BodyGyro` / `BodyVelocity` — the game anticheat's first check looks for those instances on `HumanoidRootPart` / `Torso`.

## Loading

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/staycation-toolkit.luau"))()
```

## Features

| Tab | Description |
|---|---|
| Skin collection | Iterates uncollected skins placed in the current place and collects them via `FoundUncollectedSkin:InvokeServer(part)`. Progress, return to original position after collecting, and force-show unowned skins options |
| Player | Fling via the official `Push` remote (direction and power adjustable), spectate (local camera), player list |
| Movement | Apply walk speed toggle (default OFF), speed/jump power adjustment, Fly toggle (camera-facing, altitude-holding), Noclip toggle, AntiFling toggle (default ON), language selection (한국어/English/中文/日本語), restore defaults |
| Teleport | Home · Hide and Seek (Store/Playground) · Juice Party · Toilet Boss · Small Farm · Dark Places, auto re-queue on teleport (`queue_on_teleport`) |
| Mode automation | Hide and Seek (find hider when detective) · Juice Party (shoot enemy survivors) point farming, auto-buy rewards |

## How it works

### Skin collection

- Each BasePart under `workspace.UncollectedSkins` is an uncollected skin. The server checks the character↔part distance, so `PivotTo` within 10 studs before calling.
- Parts with the `UserIDsToAllowCollect` attribute are restricted to specific users; skip them unless you are a target.
- Ownership is determined by the `LocalPlayer.SkinCollections` attribute (`Length`, `[1..Length]`, `EquipedSkin`).
- When joining mid-round (spectating), the server rejects the call with nil even at the same position. Wait until the round ends and the next round starts, then collect.

### Player fling

- `ReplicatedStorage.CharacterSkins.Assets.Events.Push:FireServer(target, velocityNumber, directionVector3)`.
- The server only accepts when the two Torsos are within 20 studs, so `PivotTo` next to the target (6 studs) right before the call to satisfy the distance condition.
- `velocityNumber` is fixed at 55; the server forwards the direction vector without a magnitude check, so scale power as unit vector × power.

### Teleport paths

| Destination | Path |
|---|---|
| Hide and Seek | `HideAndSeekSystem.Events.Play:InvokeServer("Store" \| "Playground")` |
| Juice Party | `JuicePartySystem.Events.Play:InvokeServer(nil)` |
| Toilet Boss | `PivotTo` into `workspace.CookingPlaces.Wash.Toilet.Zone.Part` → zone detection → `CanBattle(FoodWeight>=6)` → 10 seconds later |
| Small Farm | `PivotTo` into `workspace.Ventilation.GoTeleportZone` → zone detection → 4 seconds later |
| Dark Places | `PivotTo` into `workspace["クーラーボックス"].入った判定` → 15 seconds later |
| Home | `TeleportService:Teleport(PlaceIDs.Home)` — called directly from the client |

### Walk speed · jump power · fly

- The game does not use `Humanoid.WalkSpeed`. `CharacterMovementHandler` forces `PlatformStand=true` + leg anchors every Heartbeat, so **only when the 'Apply walk speed' toggle in the Movement tab is on** does it accumulate `Character:PivotTo` along the horizontal `MoveDirection` on `RenderStepped` and converge to the target speed with a 0.4-second window measured correction. **Default is OFF** — previously a loop ran at default speed 16 right after load and fought the game's leg controller, making movement feel awkward (fixed 2026-12-23); when off, the game's natural movement (about 10 studs/s) is left as-is. On fly exit, the measurement window and trim are reset so speed correction isn't polluted by fly distance, and it does not PivotTo while the root is `Anchored`.
- Jump power directly modifies `SkinModule.JumpPower` and is re-applied on each `CharacterAdded` only after the slider is touched (`jumpDirty`). The restore defaults button clears dirty, and cleanup (unload/re-run) resets it to 13 (the game default).
- Fly uses only the same replication path as walking (measured on an observer client): on start it sets handler `CanMove=false` + `ControllableTrigger` lock (`SetControllableTrigger(false)` → `LockControllableTrigger()`) to stop the game controller's StandUp/platform rollback. It also saves the leg local offsets and disables `Torso.LeftLegAlignOrientation` / `Torso.RightLegAlignOrientation` during flight (the 250-torque AlignOrientation on the ~0.18-mass assembly caused random spin/oscillation) and sets the initial target 5 studs above the takeoff point so ground friction cannot block rotation.
  - Every `RenderStepped`: input is camera-relative WASD + Space (up) / LeftCtrl (down); the target integrates `dirUnit * flySpeed * dt` and is clamped within 6 studs of the root so wall/ceiling contact cannot make the target run away.
  - Leg anchors follow `CFrame.lookAt(target, target + lookFlat) * saved leg offset`; both the stored leg position (`handler:LegBasePos`) and `BulkMoveHandler:RegisterObjectCFrame` (position-only CFrame) are registered every frame. Registering only the leg base makes the body fall because the socket can't pull it up; giving only velocity keeps it tied to the leg target — together they keep the whole character replicated to other clients.
  - The body is held upright with velocity control only: `Torso.AssemblyLinearVelocity = dirUnit * speed + (target - root.Position) * 8 + Vector3.new(0, workspace.Gravity * dt, 0)`; yaw is a PD angular-velocity controller from `(CFrame.lookAt(target, target + lookFlat) * root.CFrame:Inverse()):ToAxisAngle()` with `axis * clamp(angle * 12, -10, 10)`. No `BodyGyro` / `BodyVelocity` is created.
  - Live-verified (Home `15240723287`, 2027-01-01): hover holds altitude (dY 0.03, lift +4.95 studs), zero horizontal drift, yaw error settles to 0.0°, tilt 0.2°, angular velocity 0.00; A-strafe at 80 studs/s moved 83.66 studs in 1.03 s (81.3 studs/s), direction dot 1.00, dY 0.02, yaw error -1.2°, tilt 1.2°, no spin. On exit it raycasts down to place the character on the ground and restores `CanMove`, the trigger lock, and the align constraints' previous `Enabled` state. GUI unload (`Window:Unload`) also runs cleanup, clearing the speed loop, fly, and continuous-fire loop.
- AntiFling (Movement tab, default ON): incoming pushes are applied locally by `ReplicatedStorage.CharacterSkins.BaseClass:Push(velocity, direction)`. The server remote `ReplicatedStorage.CharacterSkins.Assets.Events.Push` validates and sends `PushEvent` to the target client, whose `OnClientEvent` resolves `CharacterSkinHandler:GetSkinModule(LocalPlayer.Character)` and calls `skinModule:Push(a2, a3)`. BaseClass compares `MinPushedVelocityToBeUncontrollable` (15 on the live local skin) with the velocity, calls `CharacterModelHandler:SetCharacterControllable(false)` when exceeded, then applies `Torso:ApplyImpulse(direction * clamp(velocity - MinPushedVelocityToBeUncontrollable, 0, inf))`.
  - While enabled, the toolkit resolves the current skin module via `PlayerSystems.CharacterSystems.SkinSystem.Modules.CharacterSkinHandler:GetSkinModule(character)` and installs its own `Push` wrapper on the skin instance with `rawset` (the class method is inherited through the metatable). The wrapper returns without calling the original while AntiFling is on.
  - A Heartbeat check every 0.25 s re-arms the wrapper after respawns or skin swaps, and `CharacterAdded` triggers an immediate re-wrap. Turning the toggle off or running cleanup restores the original method (`rawset(skin, \"Push\", nil)` when the instance had no own field).
  - Live-verified (2027-01-01): toggling off removes the own `Push` field (`rawget = nil`), toggling on restores it (`rawget = function`); calling `skin:Push(50, Vector3.new(1, 0, 0))` with AntiFling on left speed unchanged (0.61 → 0.64) and `IsControllable()` true. Earlier unwrapped probe produced speed 0.63 → 13.84 and controllable=false.
- Noclip forces `CanCollide=false` on all character parts every Stepped (in case the game/server reverts it). It saves the collision map before starting and restores it on off; when a new character spawns, it auto-reapplies while on. With fly on, you can fly through walls (2026-12-23 live verified: ON → collisions 0/29, OFF → saved map restored, no console errors).
- Language can be changed from the dropdown at the bottom of the Movement tab (한국어/English/中文/日本語). It translates GUI names, descriptions, and notifications from the Korean source key dictionary; the choice is stored in `getgenv().__StaycationToolkitLang` and persists to the next load in the same session. On change it runs cleanup + GUI Unload and reloads from the Workspace file (the rejoin queue keeps the Korean source as-is). The UI default font lacks CJK glyphs, so zh/ja swap to `SourceHanSansSC/JP`. The initial value, if no saved value exists, is decided by `LocalizationService.LocaleId` (2026-12-24 live verified: en/zh/ja/ko screens display, no console errors).

### Mode automation

- The point wallet is the `LocalPlayer.PointData_<GameType>.Point` attribute.
- Reward purchase is `PlayerSystems.<GameType>System.Events.GetReward:InvokeServer(cost)`.
- Hide and Seek: when detective, `PivotTo` +6 X next to the hider → wait 0.26s (server replication) → `FindHider:InvokeServer(Player)`.
- Juice Party: `PivotTo` to the floor at the same height next to an enemy survivor → wait 0.42s → compute the fire point with `ShootJuiceStrawHandler:GetShootPointOfStraw` → `ShotReplicationHandler:SendShot`.
- When the round ends, the server starts the next round automatically. Hide and Seek proceeds without intervention; Juice Party needs the round-boundary handling below.

### Juice Party round boundary · rejoin restore

- If participants are left in place when the round ends, the client is sent Home and the toolkit unloads. AntiAFK calls `LocalPlayer.Idled → TeleportToHome:InvokeServer()`, and if GameEndMenu's `PlayAgain:InvokeServer()` is truthy, the player is moved to another server 6 seconds later.
- Countermeasure 1 — block `TeleportToHome`'s `InvokeServer` in a `__namecall` hook. It only works while the automation toggle is on, and the hook is installed only once per client session.
- Countermeasure 2 — only when the round has ended (`IsGameEnded`) + you are participating (`IsJoinedThisGame`), call `PlayAgain:InvokeServer()` once per round (first call nil → retry true). Spectators (joined=No) don't press it and wait to auto-join when the next round starts.
- Countermeasure 3 — schedule the rejoin bootstrap with `queue_on_teleport`. In the next server, `readfile` the Workspace `staycation-toolkit.luau` → `loadstring` → run, then restore the toggles that were on. It waits for `Players.LocalPlayer` and `game:IsLoaded()` before running, and the queue is kept to one entry via `clear` + `queue` only when the source changes. The restore function doesn't refill the queue; the worker re-queues after a 30-second settle time.

## Requirements

- Real executor (uses `request`, `hookmetamethod`, `queue_on_teleport`, `readfile`, `getgenv`)
- 0xKun1 UI — self-contained offline Rayfield Gen2 fork embedded into the single script file (JetBrains Mono, square corners; no remote loadstring)
- To use rejoin restore, copy `staycation-toolkit.luau` into the Real Workspace (`Real/Workspace/staycation-toolkit.luau`)
