[← AI Roblox Scripts](../README.md) · [한국어](ko/universal-script.md)

# universal-script

Single-file, game-agnostic Roblox toolkit. Rayfield Gen2 GUI, live-verified on Real executor. Developer: 0xKun1

- `universal-script.luau` — 2,105 lines / 55,137 B
- Verified in: `[Up] It's Just a Baseplate` — place `123974602339071` (placeVersion 1250)
- Anticheat: none detected (live dump) — DataModel `__index`/`__namecall`/`__newindex` are plain C closures, `LikelyHooked=false`, 0 injected per-frame connections. The place's `MainGui.LocalScript` is a shop / tool / baseplate settings menu, not an anticheat; no hack / kick / report remote or detection loop was found. The silent-aim broker passes every non-owned call straight through.
- Five tabs: **Visuals** · **Combat** · **Movement** · **Teleport** · **Server**. No game-specific remote or hard-coded place ID is used.

## Loading

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/universal-script.luau"))()
```

## Features

| Tab | Controls |
|---|---|
| Visuals | Player ESP (box · health bar · name/HP/distance label · optional tracer) · ESP team check · ESP tracers · ESP color picker · FOV circle toggle · Fullbright |
| Combat | Aimbot enabled · Aim hold key (default `E`, hold mode, 0.05s threshold) · Aim mode (`Camera`, `Silent`, `Camera + Silent`) · Aim part (`Head`, `Torso`) · Aimbot FOV 10–600 px · Aim smoothness 1–20× · Aim prediction 0–0.5 s · Wall check · Aimbot team check |
| Movement | Custom walk speed (toggle + 8–500 slider) · Custom jump power (toggle + 10–500 slider) · Infinite jump · Fly (WASD camera-relative, Space up, LeftCtrl down; `Z`/`X` fly speed −/+) · Noclip · Reset movement settings |
| Teleport | Target player dropdown (auto-refreshes on join/leave) · Refresh player list · Teleport to selected player · Teleport to cursor · Teleport Walk toggle + hold key (default `F`) · Save current position to clipboard |
| Server | Anti-AFK · Rejoin this server · Server hop · Session info console · Unload Universal Script |

## How it works

### ESP (Visuals)

- Each visible player gets five `Drawing` objects: box (`Square`), health bar background + fill (`Square`), tracer (`Line`) and a label (`Text`). They are created lazily, updated every `RenderStepped`, and removed on player leave, character removal, ESP off, or unload.
- Projection uses `Camera:WorldToViewportPoint` because Real's `Drawing` surface is viewport-aligned (no 36 px topbar inset). `WorldToScreenPoint` is intentionally not used.
- Box height comes from `character:GetBoundingBox()` half-height (clamped 2.5–20 studs) projected above and below the root. Label text is `DisplayName [hp | distance]`.
- The FOV circle belongs to the aimbot, not ESP: it is drawn whenever its own toggle is on, even with Player ESP off.
- **Live check:** enabled with 4–6 visible players → 21–26 Drawing handles, 0 entries when turned off. Health bar fill follows `Humanoid.Health / MaxHealth` (green > 50%, yellow > 25%, red otherwise).

### Aimbot (Combat)

- Target selection: nearest player `Head` (or `UpperTorso`/`Torso` when Aim part = Torso) to the screen center within the FOV radius. Optional wall check raycasts from the camera to the target while excluding the local character and the target; optional team check skips `player.Team == LocalPlayer.Team` (no-op when teams are absent).
- **Camera mode:** `camera.CFrame = camera.CFrame:Lerp(CFrame.lookAt(origin, targetPosition), alpha)` where `alpha = clamp(dt * 18 / smoothness, 0, 1)`; smoothness `1` snaps immediately.
- **Silent mode:** redirects client `Workspace:Raycast`, `FindPartOnRay`, `FindPartOnRayWithIgnoreList` and `FindPartOnRayWithWhitelist` calls toward the selected target while the aim key is held.
  - One reversible `__namecall` broker is installed per DataModel. The active owner is read from a shared bus (`getgenv().__UniversalScriptAimHook`) on every call, so a live-reload or re-run takes over cleanly.
  - Fast path: while no owner is set (aim off, no target, menu use), the hook only does `owner ~= nil and self == workspace` checks and passes straight through.
  - Pre-filter: `self == workspace` and method name in the four raycast methods; the redirector itself performs no instance namecalls, which avoids hook recursion.
  - The redirected call goes through the original engine function with the caller's own `RaycastParams` / ignore list / whitelist and returns the engine's genuine `RaycastResult` or legacy return tuple — never a plain Lua table.
- Prediction samples each alive player's root velocity on `Heartbeat` and leads the target by `velocity * aimPrediction` seconds.
- **Live check:** camera aim held 0.00–0.03° angular error on the selected target across 12 samples (smoothness 1). A deliberately vertical test ray `(0, 1, 0) * 800` while aim was held was redirected into the selected player's model at 623.3 studs, returned `typeof(result) == "RaycastResult"`, and the broker saw exactly one handled raycast (`seenDelta = 1`).

### Movement

- **Walk speed / jump power:** original values are captured the first time a toggle is applied to the current character and restored when the toggle is switched off. Both application and restoration run in `Heartbeat`, so state is the single source of truth even if a callback is skipped. Jump power forces `UseJumpPower = true` and restores both `UseJumpPower` and `JumpPower`. Slider changes apply live.
- **Infinite jump:** connects `UserInputService.JumpRequest` and sets `Humanoid.Jump = true` while the toggle is on.
- **Fly:** creates `BodyVelocity` (`P = 1250`, `MaxForce = huge`) and `BodyGyro` (`P = 1250`, `D = 50`, `MaxTorque = 400000`) named `UniversalScriptFlyVelocity` / `UniversalScriptFlyGyro` on `HumanoidRootPart`. Direction is built from WASD relative to the flattened camera look vector, Space rises, LeftCtrl descends; velocity lerps toward `direction * flySpeed` at `dt * 12`. Both mover instances are destroyed immediately on toggle off, respawn and unload (`PlatformStand` is cleared) so the character never keeps drifting.
- **Noclip:** saves and clears `CanCollide` on every `BasePart` of the character, then restores the exact saved values when switched off.
- **Reset:** turns speed, jump, infinite jump, fly and noclip off, returns sliders to 32 / 80 and calls the same restoration paths.
- **Live check:** walk speed 66 → live slider 88 → OFF restores 16; jump 111 → OFF restores 50; noclip disables all 17 character parts with 0 restore mismatches; Fly ON creates 2 movers, OFF leaves 0 instances under the character.

### Teleport

- **Teleport to player:** `character:PivotTo(CFrame.new(targetRoot.Position + Vector3.new(0, 3.2, 0)))`.
- **Teleport to cursor:** raycasts from the camera through the mouse hit direction (up to 600 studs) and pivots 3.2 studs above the hit point.
- **Teleport Walk:** while enabled and the hold key is held, repeats the cursor teleport every 50 ms; releasing the key or turning the toggle off ends the loop.
- **Clipboard:** `setclipboard` with `toclipboard` fallback copies `X, Y, Z` of the root part.
- **Live check:** teleport to a moving player landed 4.1 studs from the target root after a 579.5-stud jump; cursor teleport moved 502 studs along the view ray.

### Server

- **Anti-AFK:** on `LocalPlayer.Idled`, calls `VirtualUser:CaptureController()` and `VirtualUser:ClickButton2(Vector2.new(0, 0))` when the toggle is on.
- **Rejoin:** `TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)`; refuses reserved servers with an empty JobId.
- **Server hop:** `GET https://games.roblox.com/v1/games/{placeId}/servers/Public?sortOrder=Asc&limit=100&excludeFullGames=true` for up to 3 pages (cursor URL-encoded through `HttpService`), parses `id` / `playing`, skips the current JobId and full servers, and joins the least-full candidate. The endpoint returned HTTP 200 during the live probe.
- **Session info console:** place ID, JobId, executor name, player count, broker state.
- **Unload Universal Script:** disconnects every connection, clears the broker owner, restores walk speed / jump power / noclip / fly / lighting, removes every Drawing object, unloads the Rayfield window and clears the `getgenv` keys.

### Duplicate run, reload and cleanup

- On startup the previous instance's cleanup function (`getgenv().__UniversalScriptCleanup`) is invoked, so loops, connections and Drawing objects never stack.
- The silent-aim broker is shared through `getgenv`; when the DataModel changes (rejoin), the stored game reference no longer matches and the hook flags are reset before a fresh hook is installed.
- **Live cleanup check** (ESP, speed 71, noclip, Fly and Fullbright all active): after unload — ESP entries 0, Drawing handles 0, WalkSpeed back to 16, 0 collision mismatches, Fly movers 0, lighting back to 14.00 / 2.00 / shadows on, API and cleanup keys removed, broker owner nil, window closed.
- `real_check_script`-equivalent static analysis through Real's `check-script`: 0 errors, 0 warnings.

## Anticheat

- `dump-anticheat-hooks (scanConnections: true)`: `__index`, `__namecall`, `__newindex` are plain C closures (`LikelyHooked=false`), 0 injected per-frame connections.
- The place is a public baseplate sandbox; `Players.<you>.PlayerGui.MainGui.LocalScript` is a shop / tools / baseplate menu using `ReplicatedStorage.01_server` (RemoteEvent), `02_client` and `03_client` (RemoteFunctions) — not an anticheat. No hack / kick / report remote or client detection loop was found.
- This script does not attempt to defeat server-side validation. ESP, movement, fly, noclip, teleport and camera aim are client-side; silent aim only rewrites raycast arguments on this client, and the server still decides whether a hit is accepted.

## Requirements

- Real executor: `getgenv`, `hookmetamethod`, `getnamecallmethod`, `Drawing` (`Square`, `Line`, `Text`, `Circle`; `TextBounds`), `request`, `setclipboard`/`toclipboard`, `identifyexecutor`, `VirtualUser`, `HttpService:UrlEncode`.
- Rayfield Gen2 — `https://sirius.menu/gen2` (3 load attempts; the script aborts with a warning if all fail).
- `getgenv().__UniversalScriptAPI` is a small inspection surface used for verification (state, counts, hook/fly state, handles, cleanup). The UI does not depend on it.

## Known limitations

- Silent aim can only affect games that resolve shots from client `Workspace` raycasts. Games that validate or compute hits entirely on the server are unaffected by any client-side aimbot.
- Camera aim and silent aim only act while the aim key is held and a target is inside the FOV.
- Fly uses `BodyVelocity` + `BodyGyro`; games with velocity/instance checks may reject or flag it.
- Teleport Walk and Teleport to player are client-side `PivotTo`; server anti-teleport checks may pull the character back.
- ESP only draws players whose character model is loaded and whose root projects in front of the camera; in `StreamingEnabled` places, far players are absent until streamed in.
- Rejoin and Server hop end the current client session; run the script again after the teleport.
