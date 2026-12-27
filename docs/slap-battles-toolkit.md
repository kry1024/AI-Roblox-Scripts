[← AI Roblox Scripts](../README.md) · [한국어](ko/slap-battles-toolkit.md)

# slap-battles-toolkit

Single-file Luau script for Slap Battles ([🎄 크리스마스] 슬랩 배틀 👏). 0xKun1 UI (embedded offline fork of Rayfield Gen2), live-verified on Real executor. Developer: 0xKun1

- `slap-battles-toolkit.luau` — 4,005 lines / 944,315 B (v1.0.2)
- Target place: Slap Battles `6403373529` (placeVersion `6119`)
- Anticheat: no client DataModel metamethod hooks or injected frame listeners — network-layer only. `BACKEND.Lib.Network` rotates every `_NETWORK` remote to a random GUID about once per second; restoring a canonical name fires Boot and `Player:Kick("Error Code 1337")`, and touching the `PlaySoundRemote` honeypot kicks immediately (`Stop! No! Bad!`). `LegacyClient.Main` / `Antidream` reset WalkSpeed 20, JumpPower 50 and Gravity 196.2. Bypassed by never naming or firing remotes, re-applying Humanoid values every Heartbeat, and moving Fly with `HumanoidRootPart.CFrame` only (no BodyMover instances).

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

## How it works

### Game structure

- PlaceId `6403373529`, universe `2380077519`, placeVersion `6119`. Game name: `[🎄 크리스마스] 슬랩 배틀 👏` (Slap Battles).
- LocalPlayer character is R6. Measured defaults: `Humanoid.WalkSpeed = 20`, `Humanoid.JumpPower = 50`, `Humanoid.UseJumpPower = true`, `Humanoid.JumpHeight = 7.2`, `Workspace.Gravity = 196.2`.
- None of the three features needs a remote; the script only reads and writes Humanoid and HumanoidRootPart properties.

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

### UI, Cleanup and API

- Window: `Rayfield:CreateWindow({ name = "Slap Battles Toolkit", subtitle = "by 0xKun1", sidebarLayout = true })` with a single `Movement` tab. The 0xKun1 UI library is embedded in the file (offline, no remote loadstring); `getgenv().KUN1_ANALYTICS = false` is set before window creation.
- Duplicate-run guard: `getgenv().__SlapBattlesToolkit` — if a previous instance exists, its `Cleanup()` runs first.
- `Cleanup()` disconnects Heartbeat / CharacterAdded / Died, stops Fly, restores WalkSpeed 20 / `UseJumpPower = true` / JumpPower 50, unloads the window with `Window:Unload()`, and clears the global. Live verified: Cleanup at WalkSpeed 70 → 20, global nil, `state.alive` false.
- `getgenv().__SlapBattlesToolkit`: `Version` (`1.0.2`), `State`, `Cleanup`, `SetSpeedEnabled`, `SetWalkSpeed`, `SetJumpEnabled`, `SetJumpPower`, `SetFlyEnabled`, `SetFlySpeed`. API setters sync the matching toggle/slider without firing its callback (`Set(value, true)`).
- `State` fields: `alive`, `speedEnabled`, `speedValue` (60), `jumpEnabled`, `jumpValue` (120), `flyEnabled`, `flySpeed` (60), plus internal `flyPrevPlatformStand`, `flyCFrame`.
- Verification notes: `check-script` reports 0 errors / 0 warnings; console problems since reload = 0 (only the load print); the script stayed loaded through multiple respawns, mode toggles, Fly on/off cycles and a `Cleanup` → reload cycle without a kick.

## Requirements

- Real executor (`getgenv`; the embedded 0xKun1 UI uses the executor's filesystem/input globals)
- 0xKun1 UI — embedded in the single file (offline, no remote library load)
- No rejoin restore is used (`queue_on_teleport` is not required)
