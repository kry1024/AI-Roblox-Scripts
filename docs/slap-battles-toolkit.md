[← AI Roblox Scripts](../README.md) · [한국어](ko/slap-battles-toolkit.md)

# slap-battles-toolkit

Single-file Luau script for Slap Battles ([🎄 크리스마스] 슬랩 배틀 👏). 0xKun1 UI (embedded offline fork of Rayfield Gen2), live-verified on Real executor. Developer: 0xKun1

- `slap-battles-toolkit.luau` — 4,267 lines / 953,442 B (v1.0.3)
- Target place: Slap Battles `6403373529` (placeVersion `6119`)
- Anticheat: no client DataModel metamethod hooks or injected frame listeners — network-layer only. `BACKEND.Lib.Network` rotates every `_NETWORK` remote to a random GUID about once per second; restoring a canonical name fires Boot and `Player:Kick("Error Code 1337")`, and touching the `PlaySoundRemote` honeypot kicks immediately (`Stop! No! Bad!`). `LegacyClient.Main` / `Antidream` reset WalkSpeed 20, JumpPower 50 and Gravity 196.2. Bypassed by never naming or firing remotes, re-applying Humanoid values every Heartbeat, moving Fly with `HumanoidRootPart.CFrame` only (no BodyMover instances), and keeping protection state-restoration purely local on the character.

## Loading

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/slap-battles-toolkit.luau"))()
```

## Features

| Tab / Section | Description |
|---|---|
| Movement → Speed | Speed Override toggle · Walk Speed slider 20–200 studs/s (default 60). Re-applies WalkSpeed every Heartbeat. |
| Movement → Jump Power | Jump Power Override toggle · Jump Power slider 50–250 (default 120, step 5). Forces `UseJumpPower = true` and re-applies JumpPower every Heartbeat. |
| Movement → Fly | Fly toggle · Fly Speed slider 10–200 studs/s (default 60). WASD moves relative to the camera, Space ascends, Left Ctrl descends. While flying, the character stays centered on screen and faces the camera direction, including up/down pitch. |
| Protection → Anti-Ragdoll | On by default. Cancels `Ragdolled`, sets `ignore_ragdolled`, clears `PlatformStand`, restores `AutoRotate` and `Running`, re-enables R6 joints, disables BallSocketConstraints, removes knockback `LinearVelocity` / `AngularVelocity` and their `Attachment`. |
| Protection → Anti-Stun | On by default. Restores slowed `WalkSpeed` / `JumpPower` to the current target (default 20 / 50), forces `UseJumpPower`, clears restraint attributes, unanchors character parts, removes `TemporaryStun`. |
| Protection → Anti-Death | On by default. Restores `Health` to `MaxHealth` as soon as it drops to 0 (HealthChanged, Died and Heartbeat recovery). |

## How it works

### Game structure

- PlaceId `6403373529`, universe `2380077519`, placeVersion `6119`. Game name: `[🎄 크리스마스] 슬랩 배틀 👏` (Slap Battles).
- LocalPlayer character is R6. Measured defaults: `Humanoid.WalkSpeed = 20`, `Humanoid.JumpPower = 50`, `Humanoid.UseJumpPower = true`, `Humanoid.JumpHeight = 7.2`, `Workspace.Gravity = 196.2`, `MaxHealth = 100`.
- None of the features needs a remote; the script only reads and writes Humanoid, HumanoidRootPart and character attribute/instance state.
- Hit registration is attacker-side: glove tool scripts validate locally (`GloveCommonClient.IsHitValid` / `TargetHasIFrames`) and the server applies damage, ragdoll and stun. Local state on the victim cannot change that validation or the server result, so "never get hit" is not achievable from the client; v1.0.3 restores local character state after effects land instead.

### Speed and Jump Power

- Speed clamps to 20–200. While enabled, the Heartbeat `writeSpeed` check writes `Humanoid.WalkSpeed = speedValue` only when the current value differs; disabling restores 20.
- Jump Power clamps to 50–250. `writeJump` forces `UseJumpPower = true` and writes `JumpPower`; disabling restores 50 with `UseJumpPower = true`.
- The game's `LegacyClient.Main` / `Antidream` reset these values; the Heartbeat re-apply wins on the next frame (live measured: a reset to 20 / 50 / `UseJumpPower = false` was re-applied within 0.5 s).
- Respawn: `CharacterAdded` rebinds after `WaitForChild("Humanoid")` and `WaitForChild("HumanoidRootPart")`; enabled Speed and Jump values are applied to the new Humanoid and `Died` is reconnected. Fly is turned off on death / character change and the UI toggle follows.
- Live verified: set 75 / 140 → applied; manual reset to 20 / 50 / `UseJumpPower = false` → re-applied to 75 / 140 / `true` within 0.5 s and held for 2 s; disable → 20 / 50. Respawn test at 90 / 160: the new character had 90 / 160 / `UseJumpPower = true`; disable → 20 / 50 immediately and after 1 s, hp 100.

### Fly

- On enable: stores the previous `PlatformStand`, sets `Humanoid.PlatformStand = true`, caches `HumanoidRootPart.CFrame`, zeroes `AssemblyLinearVelocity` / `AssemblyAngularVelocity`, and binds two render-step callbacks: `RunService:BindToRenderStep("SlapBattlesToolkitFly", Enum.RenderPriority.Camera.Value - 1, flyStep)` for movement and `RunService:BindToRenderStep("SlapBattlesToolkitFlyFace", Enum.RenderPriority.Camera.Value + 1, flyFaceStep)` for rotation.
- Movement (`flyStep`, priority `Camera − 1`, before the default camera update): reads the camera CFrame and `UserInputService:IsKeyDown` for W / S / A / D (camera-relative), Space (+Y) and Left Ctrl (−Y). The direction is normalized; displacement is `flySpeed * min(deltaTime, 0.1)`. The root is set to `CFrame.new(position) * camera.CFrame.Rotation` before the camera updates, so the camera frames the new position in the same frame and the character stays centered while moving. Velocities are zeroed; no `BodyVelocity` / `BodyGyro` / `LinearVelocity` instances are created.
- Rotation (`flyFaceStep`, priority `Camera + 1`, after the camera update): re-applies `CFrame.new(current.Position) * camera.CFrame.Rotation` from the fresh camera CFrame, so facing follows the same frame's yaw and pitch — without first person or shift lock — while the position from `flyStep` is kept.
- Visibility: the root part is client-owned, so its `CFrame` (position and rotation) replicates to the server and other players — Fly is not local-only.
- On disable: `unbindFly()` unbinds both `SlapBattlesToolkitFly` and `SlapBattlesToolkitFlyFace`, restores the saved `PlatformStand`, and zeroes velocities. On death or character change it stops without forcing stale state.
- v1.0.2 centering fix: v1.0.1 drove Fly from `RenderStepped`, which runs after the default camera update, so each move changed the root after the camera had framed the previous position and left a steady one-frame viewport offset toward the movement direction (measured v1.0.1 at Fly Speed 60: D avg x +173.84 px, A −176.34 px, S avg y +45.5 px). Splitting movement (`Camera − 1`) and rotation (`Camera + 1`) removes the offset on all axes.
- Live verified centering (v1.0.2, Fly Speed 60, lifted +150 studs, camera rotation held fixed): rest viewport offset `(0.00, 205.04)` at 5.82 studs from the root. W / D / S / A moved 38.00 / 38.02 / 37.86 / 37.98 studs; while moving, horizontal viewport deviation max 0.021 px, vertical max 4.19 px, camera distance held 5.82 studs, `lookDot` min 1.000000. Returned to start within 0.034 studs; after disable `PlatformStand = false`, hp 100, WalkSpeed 20, JumpPower 50.
- Live verified facing: with the camera driven every frame (20 samples, average camera step 10.97°/sample), `root.CFrame.LookVector` vs `camera.CFrame.LookVector` dot avg 1.000000, min 1.000000, max angle difference 0.028°. Earlier static check: with the camera pitched +30° / yaw 40°, `rootLook` was `(-0.5567, 0.5000, -0.6634)` — dot 1.000000, pitch/yaw difference 0.000°.
- Live verified with native input (`isrbxactive() = true`): Fly at 60 studs/s, W + Space held for 1 s → moved from `(-1281.29, 324.77, 1.30)` to `(-1230.79, 358.28, -4.59)`, horizontal 50.83 studs and vertical +33.51 studs; `lookDot = 1.000000`; `PlatformStand` was `true` while flying and `false` after disable; hp 100, WalkSpeed 20, JumpPower 50 after disable. With both Fly callbacks active, `profile-frames` reported 60 FPS (avg 16.67 ms, worst 21.97 ms, slow frames 0 over 3 s, window focused).

### Protection (v1.0.3)

- `applyProtection()` runs from the Heartbeat connection after `writeSpeed` / `writeJump` checks, and returns immediately when all three toggles are off. All three toggles start ON at load. No remote is fired; the loop only changes local character state.
- Targets: Anti-Stun lifts `WalkSpeed` / `JumpPower` only when they are below the current target — the Speed / Jump Override slider value when that override is enabled, otherwise the defaults 20 / 50. Stronger overrides are never lowered by protection, and when the overrides are off the same target restores game-imposed slowdowns.
- Anti-Ragdoll:
  - Resets the character's `Ragdolled` `BoolValue` to `false` when the server sets it `true`.
  - Sets local attribute `ignore_ragdolled = true`; the first write records the original value (normally absent). The game's `Ragdoll` LocalScript (doc 884) skips its `PlatformStand` repeat loop when `Ragdolled` changes while this attribute is truthy. The attribute is restored on toggle-off, character change and cleanup.
  - Restores `Humanoid.AutoRotate = true` (also while flying), and when not flying restores `PlatformStand = false` and changes a `Physics` state back to `Running` via `ChangeState`.
  - Re-enables disabled R6 `Motor6D` joints (`RootJoint`, `Neck`, `Right Shoulder`, `Left Shoulder`, `Right Hip`, `Left Hip`) and disables `BallSocketConstraint`s inside `BallSocketConstraints_Client` / `BallSocketConstraints_Server`.
  - Removes `LinearVelocity` / `AngularVelocity` parented to `HumanoidRootPart` (the game's `KnockbackHandler.KnockbackPart` client path creates an `Attachment` + `LinearVelocity` + `AngularVelocity` under HRP), destroys the now-unused `Attachment` named `Attachment`, and zeroes `AssemblyLinearVelocity` / `AssemblyAngularVelocity`.
- Anti-Stun:
  - Lifts `WalkSpeed` / `JumpPower` as above and forces `UseJumpPower = true`.
  - Clears 16 observed restraint attributes when `true` (sets them to `false`): `Stunned`, `Grabbed`, `grabbed`, `isgrabbed`, `KrakenGrabbed`, `RojoLocked`, `JailLock`, `rooted`, `petrified`, `cannot_move`, `InIce`, `InOven`, `InLawnmower`, `IsBubbled`, `isEgg`, `stabbed`.
  - Unanchors anchored `BasePart`s in the character and destroys `TemporaryStun` instances (created by `Common.Functions.StunTarget`).
- Anti-Death:
  - `HealthChanged` handler on the current Humanoid: when Anti-Death is on and health ≤ 0, writes `Health = MaxHealth` (fallback 100 if `MaxHealth` is not a positive number) inside the handler.
  - `Died` handler: if health is still ≤ 0 it tries the same restore first, and stops Fly only if health remains ≤ 0.
  - Heartbeat also restores health ≤ 0 or NaN and skips the remaining protection work while `Health <= 0` or state is `Dead`.
- Interaction with Fly: while Fly is active, Anti-Ragdoll still cancels `Ragdolled`, restores `AutoRotate`, joints and knockback, but leaves `PlatformStand` and the Humanoid state to Fly. Turning Fly off then returns the character to normal ground state.
- Live verified mock hit (placeVersion 6119): injected `Ragdolled = true`, `PlatformStand = true`, `AutoRotate = false`, `JumpPower = 0`, `WalkSpeed = 0`, anchored HRP, restrained attributes `Stunned` / `stabbed` / `cannot_move` / `rooted` / `petrified` = true, a `TemporaryStun` IntValue, all 6 Motor6D disabled, a `BallSocketConstraint` in `BallSocketConstraints_Client`, and `Attachment` + `LinearVelocity` + `AngularVelocity` under HRP → after 0.25 s: `Ragdolled = false`, `PlatformStand = false`, `AutoRotate = true`, `JumpPower = 50`, `WalkSpeed = 20`, HRP unanchored, `TemporaryStun` removed, Linear/AngularVelocity and Attachment removed, BallSocket disabled, joints 6/6 enabled, all restraint attributes false, state `Running`, hp 100.
- Live verified mock lethal hit: `Health = 0` → `HealthChanged` fired with 0, health restored to 100 inside the handler, `Died` count 0, same character still alive after 0.15 s; `TakeDamage(999)` → same result (`Died` 0, health 100, state `Running`, `PlatformStand = false`, WalkSpeed 20, JumpPower 50).
- Live verified toggle / override behavior: Anti-Ragdoll off → `ignore_ragdolled` restored to `nil`, on → `true`; Anti-Stun off → `WalkSpeed 5` held for 0.1 s, on → restored to 20; Speed Override 60 → forced to 0 and reverted to 60 within 0.1 s, off → 20; Jump Override 120 → forced to 0 and reverted to 120 within 0.1 s, off → 50.
- Live verified Fly interaction: during Fly, injected `Ragdolled = true`, `JumpPower = 0`, `AutoRotate = false` → `Ragdolled = false`, `JumpPower = 50`, `AutoRotate = true`, `PlatformStand` stayed `true`, Fly stayed on, root drift 0.01 studs; Space held 0.5 s → +3.85 studs; Fly off → `PlatformStand = false`, `AutoRotate = true`, hp 100, WalkSpeed 20, JumpPower 50.
- Live verified native movement with protection ON: W held 0.65 s → moved 12.87 studs horizontally; Space tap → climbed 7.27 studs and landed; state `Running`, hp 100, WalkSpeed 20, JumpPower 50.
- Live verified performance: protections ON 60 FPS (avg 16.66 ms, slow frames 0 over 4 s) vs protections OFF 60 FPS (avg 16.67 ms, slow frames 0); the character had 152 descendants, so the per-frame scan is negligible.
- Limits: Anti-Death restores client-side `Health`, but the server remains authoritative — a server-driven kill or `LoadCharacter` respawn can still replace the character. A real hit from Error / Overkill gloves was not observed live because no player with those gloves was in the server during verification; the mock injection tests cover the local state recovery path, not the server's kill decision.

### UI, Cleanup and API

- Window: `Rayfield:CreateWindow({ name = "Slap Battles Toolkit", subtitle = "by 0xKun1", sidebarLayout = true })` with a `Movement` tab and a `Protection` tab. The 0xKun1 UI library is embedded in the file (offline, no remote loadstring); `getgenv().KUN1_ANALYTICS = false` is set before window creation.
- Duplicate-run guard: `getgenv().__SlapBattlesToolkit` — if a previous instance exists, its `Cleanup()` runs first.
- `Cleanup()` disconnects Heartbeat / CharacterAdded / HealthChanged / Died, stops Fly, restores the original `ignore_ragdolled` attribute, restores WalkSpeed 20 / `UseJumpPower = true` / JumpPower 50, disables all protection state flags, unloads the window with `Window:Unload()`, and clears the global. Live verified (v1.0.3): with Speed 60 and Jump 120 enabled → after Cleanup WalkSpeed 20, JumpPower 50, `UseJumpPower = true`, `ignore_ragdolled = nil`, global nil, all state flags false.
- `getgenv().__SlapBattlesToolkit`: `Version` (`1.0.3`), `State`, `Cleanup`, `SetSpeedEnabled`, `SetWalkSpeed`, `SetJumpEnabled`, `SetJumpPower`, `SetFlyEnabled`, `SetFlySpeed`, `SetAntiRagdoll`, `SetAntiStun`, `SetAntiDeath`. API setters sync the matching toggle/slider without firing its callback (`Set(value, true)`).
- `State` fields: `alive`, `speedEnabled`, `speedValue` (60), `jumpEnabled`, `jumpValue` (120), `flyEnabled`, `flySpeed` (60), `antiRagdoll` (true), `antiStun` (true), `antiDeath` (true), plus internal `flyPrevPlatformStand`, `flyCFrame`.
- Verification notes: `check-script` reports 0 errors / 0 warnings (the embedded library supplies the `Rayfield` global); console problems since reload = 0 (only the load print); the script stayed loaded through mock hit tests, lethal-hit tests, toggle cycles, Fly cycles and a `Cleanup` → reload cycle without a kick.

## Requirements

- Real executor (`getgenv`; the embedded 0xKun1 UI uses the executor's filesystem/input globals)
- 0xKun1 UI — embedded in the single file (offline, no remote library load)
- No rejoin restore is used (`queue_on_teleport` is not required)
