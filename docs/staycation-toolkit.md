[← AI Roblox Scripts](../README.md) · [한국어](ko/staycation-toolkit.md)

# staycation-toolkit

Single-file Luau toolkit for Secret Staycation. 0xKun1 UI (embedded offline fork of Rayfield Gen2), live-verified on Real executor.

- `staycation-toolkit.luau` — 5,048 lines / 186,080 B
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
| Movement | Apply walk speed toggle (default OFF), speed/jump power adjustment, Fly toggle, Noclip toggle, language selection (한국어/English/中文/日本語), restore defaults |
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
- Fly uses only the same replication path as walking (2026-12-23 v10, measured on an observer client): on start, it sets handler `CanMove=false` + `ControllableTrigger` lock (`SetControllableTrigger(false)` → `LockControllableTrigger()`) to stop the game controller's StandUp/platform rollback, then every frame moves the leg target in the camera-relative WASD + Space/LeftCtrl direction, synchronizes `LegBasePos`, registers **only the leg base** with `BulkMoveHandler`, drives the body `AssemblyLinearVelocity` at the same speed, and applies camera-facing (`AlignOrientation`, RotateBody mirror). Directly BulkMove/PivotTo-ing the body/segments only shows locally and doesn't replicate to other clients (anchored or not); registering only the leg base makes the body fall because the socket can't pull it up; giving only velocity keeps it tied to the leg target and it won't rise — all three together are needed for it to appear whole on others' screens. With no input, velocity is set to 0 to hover in place. On exit, it raycasts down to place the character on the ground and restores `CanMove` and the trigger lock. GUI unload (`Window:Unload`) also runs cleanup, clearing the speed loop, fly, and continuous-fire loop.
- Noclip forces `CanCollide=false` on all character parts every Stepped (in case the game/server reverts it). It saves the collision map before starting and restores it on off; when a new character spawns, it auto-reapplies while on. With fly on, you can fly through walls (2026-12-23 live verified: ON → collisions 0/29, OFF → saved map restored, no console errors).
- Language can be changed from the dropdown at the bottom of the Movement tab (한국어/English/中文/日本語). It translates GUI names, descriptions, and notifications from the Korean source key dictionary; the choice is stored in `getgenv().__StaycationToolkitLang` and persists to the next load in the same session. On change it runs cleanup + GUI Unload and reloads from the Workspace file (the rejoin queue keeps the Korean source as-is). Rayfield's default font (`rbxassetid://12187365364`) lacks CJK glyphs, so zh/ja swap to `SourceHanSansSC/JP`. The initial value, if no saved value exists, is decided by `LocalizationService.LocaleId` (2026-12-24 live verified: en/zh/ja/ko screens display, no console errors).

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
- Rayfield Gen2 — loaded from `https://sirius.menu/gen2` (3 retries; if all fail, only the GUI falls back to a no-op stub and automation, rejoin restore, and home defense keep working — 2026-12-23)
- To use rejoin restore, copy `staycation-toolkit.luau` into the Real Workspace (`Real/Workspace/staycation-toolkit.luau`)
