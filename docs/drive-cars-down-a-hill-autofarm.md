[← AI Roblox Scripts](../README.md) · [한국어](ko/drive-cars-down-a-hill-autofarm.md)

# drive-cars-down-a-hill-autofarm

Single-file Luau script for 🐮🚗 Drive Cars Down A Hill!. Rayfield Gen2 GUI, live-verified on Real executor. Developer: 0xKun1

- `drive-cars-down-a-hill-autofarm.luau` — 1,154 lines / 39,751 B
- Target place: `15200690018` (placeVersion 112)
- Anticheat: no client anticheat (live dump) — 0 DataModel metatable hooks, 0 `HackDetected`/kick·ban checks, 0 remotes named kick/ban/report/detect/hack/cheat. One `__namecall` guard per session + `PivotTo`-only movement (no `BodyGyro`/`BodyVelocity`)
- Two automations: **Auto Coin** (CP2–CP6 checkpoint teleport farming → rejoin the same server repeatedly) · **Auto Buy** (auto-buys the cheapest unowned vehicles first)

## Loading

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/drive-cars-down-a-hill-autofarm.luau"))()
```

## Features

| Tab/Feature | Description |
|---|---|
| Auto Coin | Spawn Beater → sit in driver seat → `PivotTo` CP2–CP6 → rejoin the same server repeatedly. About $40,000–$50,000 per run |
| Auto Buy | When balance is sufficient, buys shop-visible vehicles (V2 chassis, excluding `Unavailable`, unowned) cheapest first |
| Rejoin restore | After rejoining via `queue_on_teleport`, reloads the script and restores toggles that were on, continuing farming/buying |
| GUI | Rayfield Gen2 — window "Drive Cars Down A Hill 오토팜" (Auto Farm), tab "자동화" (Automation): status text · Auto Coin toggle · Auto Buy toggle · autofarm log console · unload script button |

## How it works

### Auto Coin — checkpoint farming

- Checkpoint progress is judged by "is the vehicle the player is sitting in (`CarSeatDriver`) inside the checkpoint". Sitting in a normal flipped (Seat) seat gives Cash but does not increase `cp`, so you must board via `Seat:Sit(Humanoid)` on `CarSeatDriver`.
- Flow:
  1. `ReplicatedStorage.Remotes.DispenseVehicle:FireServer("Beater", camera.CFrame)` → Beater spawns as the `workspace[LocalPlayer.Name .. "sCar"]` model (`CarType` attribute). If you are in another vehicle or after a purchase, it switches back to the Beater.
  2. Board the vehicle's `CarSeats.CarSeatDriver` (`Seat`) via `Seat:Sit(Humanoid)`.
  3. `car:PivotTo(CFrame.new(checkpoint coordinates) * car:GetPivot().Rotation)` (keeps the vehicle's current rotation + settles all part velocities to 0) → `cp` increases within 0.2–0.7s, Cash is paid within 1s. Stays 2.2s per checkpoint.
  4. At CP6, it does not step on the finish pad to clear the round, and never touches the finish pad.
  5. `TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)` rejoins the same JobId → `cp` resets to 1, Cash is kept.
- Checkpoint coordinates (based on `Workspace.StaticIgnore.CheckpointBounds`, attribute `CheckpointIndex`, CollectionService tag `Checkpoint`):

| CP | Coordinates |
|---|---|
| CP2 | `(-81.8, 560, 208.6)` |
| CP3 | `(-81.8, -1094, 6277.6)` |
| CP4 | `(-65.8, -2336, 9420.6)` |
| CP5 | `(-65.8, -3070, 13177.6)` |
| CP6 | `(-65.0, -2743, 16128)` |

- Measured payouts (varies per run): CP2 `+9,584–10,006` / CP3 `+7,565–12,736` / CP4 `+4,042–6,188` / CP5 `+9,188` / CP6 `+9,498`.
- Progress is checked with `Remotes.getCurrentCheckpoint:InvokeServer()`. Up to 3 attempts per checkpoint (3.2s wait); after 3 consecutive failed cycles, reset by rejoining the same server.
- **Exit cleanup (fixed 2026-12-23)**: when the Auto Coin toggle turns OFF, on unload, or when returning after a cycle failure/user stop, `standUp()` (`Humanoid.Sit=false` then confirm `SeatPart==nil`, up to 2s) makes sure the character gets out of the driver seat. Previously the character stayed seated, blocking walking/jumping and making movement awkward. Disembarking right before `DispenseVehicle` is verified the same way, and the vehicle-ready wait loop detects toggle OFF immediately and stops.

### Auto Buy

- Catalog: `require(ReplicatedStorage.ClientServices.ClientLiveOpsService):waitForDataReady().Vehicles` (82 entries, `Name` / `DisplayName` / `Price` / `ChassisVersion` / `Unavailable` / `Stats`).
- Owned list: `Remotes.VehicleOwnership.getOwnedVehicles:InvokeServer()` → `{ [Name] = true }`.
- Purchase: `DispenseVehicle:FireServer(Name, camera.CFrame)` with an unowned vehicle name → the server deducts Cash and fires `carPurchaseAttempted:FireClient(true)` (false on failure). The equipped vehicle changes to the new one and the new vehicle model spawns in the workspace.
- Purchase targets: `Unavailable ~= true`, `ChassisVersion ~= 1` (old chassis hidden from the current V2 shop), `Price > 0`, unowned, balance >= price. Cheapest first.
- Vehicles the server rejects with `carPurchaseAttempted(false)` are skipped for 10 minutes while the next candidate is tried. Measured: Lance was rejected even with a $162,618 balance — RustBucket ($100,000) in the same price range succeeded.
- A `DispenseVehicle` sent right after a summon/purchase (0.4s later) is dropped by the server without a response (measured: 25s no response; re-request about 1s later passes). A dropped request is not charged either → if there is no response, retry the same vehicle after 1.5s, and rest 1.5s after a successful purchase before the next vehicle.
- Vehicles confirmed purchased live (measured): Cheeseroll $5,000 · Bike $10,000 · Suzuk Carrier $10,000 · Minivan $22,000 · Jalopy $25,000 · Chevan $25,000 · Marle $50,000 · Lada 2106 $50,000 · Yeep $50,000 · Vaz $50,000 · Nermal $50,000 · RustBucket $100,000.

### Rejoin bootstrap — `queue_on_teleport`

- The queue script (1) waits for `LocalPlayer` (up to 45s) + `game:IsLoaded()` (up to 30s), (2) `HttpGet`s the body from raw GitHub, falling back to `readfile("drive-cars-down-a-hill-autofarm.luau")` on failure, (3) runs it after `loadstring` with `{ resume = true, autoCoin, autoBuy }` as arguments → restores toggles.
- Inside the queue run, `queue_on_teleport` is not called (prevents chained runs). Re-queueing happens only after 20s (`REJOIN_SETTLE`) from the rejoin restore.
- The queue is always kept to one entry via `clear_teleport_queue` + `queue_on_teleport`.
- Right after rejoining, `leaderstats.Cash` reads as `-1` until server data arrives (measured). Negative values are shown as "loading", and the first cycle is delayed until ready.
- Checkpoint progress is not reflected on the server until the game loading screen (`pInit`) finishes (measured: 3 consecutive CP2 teleports during loading did nothing). The first cycle waits until the loading screen's `LoadingSplashscreen.BoxImageGhost.DCDAH.TextLabel` changes to `"READY, SET, GO!!!"` (up to 30s) before starting.
- After rejoining, the game may start with the last purchased vehicle equipped, so if the Beater summon request is dropped, it re-requests up to 3 times at 1.5s intervals.

### Anticheat

- `dump-anticheat-hooks (scanConnections: true)`: no DataModel `__index`/`__namecall`/`__newindex` hooks, 0 per-frame listeners with unknown source.
- Searched 424 client scripts: 0 `HackDetected`, 0 kick/ban checks, 0 RemoteEvent/RemoteFunction named kick/ban/report/detect/hack/cheat.
- Still installs one `__namecall` guard per session, blocking `FireServer`/`InvokeServer` if a remote matching those name patterns appears (currently 0 blocked targets).
- There is no client-visible anticheat, but it leaves no traces the server can see: it creates no physics instances like `BodyGyro`/`BodyVelocity` and only uses the game's official movement path `car:PivotTo(CFrame)`.

## Requirements

- Real executor (uses `HttpGet`, `loadstring`, `getgenv`, `readfile`, `queue_on_teleport`, `clear_teleport_queue`, `hookmetamethod`, `getnamecallmethod`)
- Rayfield Gen2 — https://sirius.menu/gen2 (3 retries; on failure continues in the background without GUI — Auto Coin/Buy and rejoin restore keep working; re-run the script to turn it off)
- To use the `readfile` fallback for rejoin restore, copy the script file into the Real Workspace (when online it is fetched from raw GitHub first)
