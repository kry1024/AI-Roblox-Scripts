[← AI Roblox Scripts](../README.md) · [한국어](ko/regretevator-movement-toolkit.md)

# regretevator-movement-toolkit

Single-file Luau script for Regretevator [Elevator Simulator]. 0xKun1 UI (embedded offline fork of Rayfield Gen2), live-verified on Real executor. Developer: 0xKun1

- `regretevator-movement-toolkit.luau` — 4,114 lines / 947,228 B (v1.0.0)
- Target place: Regretevator [Elevator Simulator] `4972273297` (placeVersion `8731`)
- Anticheat: none found — `dump-anticheat-hooks` reported C-closure DataModel metamethods (`__index` / `__namecall` / `__newindex`) and zero injected frame listeners, and an 864-script index scan found no kick or speed-enforcement code. The server-side Osmium effect system can overwrite `Humanoid.WalkSpeed`, so active Speed and Jump Power overrides re-apply every Heartbeat.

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
| Movement → Infinite Jump | Infinite Jump toggle. Every Space press (plus gamepad/touch `JumpRequest`) triggers a jump even while airborne, so tapping or holding Space keeps climbing. |
| Keybinds (all features) | Every feature has its own keybind control: defaults Speed `H` · Jump Power `B` · Fly `F` · Noclip `N` · Infinite Jump `J`, rebindable in the GUI. 0.2 s debounce per key. |

## How it works

### Game structure

- PlaceId `4972273297`, placeVersion `8731`. Game name: `Regretevator [Elevator Simulator]`.
- LocalPlayer character is R6. Measured defaults: `Humanoid.WalkSpeed = 16`, `Humanoid.JumpPower = 15`, `Humanoid.JumpHeight = 7.2`, `Humanoid.UseJumpPower = true`, `Workspace.Gravity = 45`.
- Anticheat: `dump-anticheat-hooks` (`scanConnections: true`) showed pure C-closure DataModel metamethods (`__index` / `__namecall` / `__newindex`) and zero injected frame listeners. A script index scan over 864 scripts found no `:Kick(` call and no speed-enforcement code. No remote is fired or blocked; the script only writes Humanoid values and the root CFrame.
- Server-side effect note: the game's Osmium effect system can overwrite `Humanoid.WalkSpeed` on emote/boost events; while an override is on, the Heartbeat re-apply puts the slider value back on the next frame.
- Input note: in this game `UserInputService.JumpRequest` does not fire for the Space key (live-tested in the lobby and backrooms: 0 events). The game itself only uses `JumpRequest` in `CosmeticHandler.Emotes` and `InputTypeHandler`. Infinite Jump therefore also listens to `UserInputService.InputBegan` (`KeyCode.Space`, `gameProcessed == false`).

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

- `triggerInfiniteJump()` runs on `UserInputService.JumpRequest` and on `UserInputService.InputBegan` for Space (keyboard, not gameProcessed). It returns early while Fly is on or the character is dead; otherwise it calls `SetStateEnabled(Jumping, true)` and `ChangeState(Jumping)`.
- Live verified: with Infinite Jump on, Space presses produced jumps from the ground (upward velocity ≈ +15.7) and while airborne each further Space press re-entered `Jumping` from `Freefall` with upward velocity ≈ +15.9, climbing 5.37 → 7.89 → 9.28 studs.

### Keybinds, UI, Cleanup and API

- Window: `Rayfield:CreateWindow({ name = "Regretevator Toolkit", subtitle = "by 0xKun1", sidebarLayout = true })` with one `Movement` tab (Speed, Jump, Fly, Noclip, Infinite Jump sections). The 0xKun1 UI library is embedded in the file (offline, no remote loadstring).
- Keybinds: `CreateKeybind` for every feature — defaults Speed `H`, Jump Power `B`, Fly `F`, Noclip `N`, Infinite Jump `J`. Each callback is wrapped in a 0.2 s debounce (`KEY_DEBOUNCE = 0.2`) because the library's key callback can fire repeatedly. A keybind toggles the feature and syncs the matching toggle.
- Toggle sync: script-side setters sync the matching toggle via `toggle:Set(enabled, true)`; Restore also resets the slider without firing its callback.
- Duplicate-run guard: `getgenv().__RegretevatorToolkit` — if a previous instance exists, its `Cleanup()` runs first.
- `Cleanup()` disconnects all connections, stops Fly, restores every Noclip part's original `CanCollide`, resets `PlatformStand = false`, `WalkSpeed = 16`, `UseJumpPower = true`, `JumpPower = 15`, `JumpHeight = 7.2`, unloads the window with `Window:Unload()`, and clears the global. A live reload ran the previous instance's `Cleanup()` without errors and the new instance started clean.
- `getgenv().__RegretevatorToolkit`: `Version` (`1.0.0`), `State`, `Cleanup`, `SetSpeedEnabled`, `SetSpeedValue`, `RestoreSpeed`, `SetJumpEnabled`, `SetJumpValue`, `RestoreJump`, `SetFlyEnabled`, `SetFlySpeed`, `SetNoclipEnabled`, `SetInfiniteJumpEnabled`, `Status`.
- `Status()` fields: `speedEnabled`, `speedValue`, `jumpEnabled`, `jumpValue`, `flyEnabled`, `flySpeed`, `noclipEnabled`, `infiniteJump`, `walkSpeed`, `jumpPower`, `useJumpPower`, `platformStand`, `humanoidState`, `position`, `cameraLook`, `rootLook`, `noclipParts`, `uiToggles`.
- Verification notes: `check-script` reports 0 errors / 0 warnings on the pre-embed stub; the script produces no console problems (the only console problem line is the game's own `Packages is not a valid member of ReplicatedStorage` runtime error).
- Keybind live verified: `H` toggled Speed on and off, `B` toggled Jump Power, `N` toggled Noclip (13 parts), `J` toggled Infinite Jump, `F` turned Fly off — each synced the matching GUI toggle.

## Requirements

- Real executor (`getgenv`, `loadstring` / `loadfile` to run the script; the embedded 0xKun1 UI uses the executor's filesystem/input globals)
- 0xKun1 UI — embedded in the single file (offline, no remote library load)
- No rejoin restore is used (`queue_on_teleport` is not required)
