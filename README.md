# AI Roblox Scripts

A hub for Roblox scripts written by AI. One script per game — `<name>.luau` at the root, detailed docs in `docs/<name>.md` (English) and `docs/ko/<name>.md` (Korean).

## Scripts

| Script | Game | Description | Docs |
|---|---|---|---|
| [`staycation-toolkit.luau`](staycation-toolkit.luau) | Secret Staycation | 0xKun1 UI all-in-one toolkit — skin collection · player · movement · teleport · mode automation · rejoin restore | [docs/staycation-toolkit.md](docs/staycation-toolkit.md) · [한국어](docs/ko/staycation-toolkit.md) |
| [`drive-cars-down-a-hill-autofarm.luau`](drive-cars-down-a-hill-autofarm.luau) | 🐮🚗 Drive Cars Down A Hill! | Checkpoint teleport auto coin farming (CP2–CP6 → rejoin same server loop) · auto-buy cheap unowned vehicles · rejoin restore | [docs/drive-cars-down-a-hill-autofarm.md](docs/drive-cars-down-a-hill-autofarm.md) · [한국어](docs/ko/drive-cars-down-a-hill-autofarm.md) |
| [`universal-script.luau`](universal-script.luau) | Universal (any place) | 0xKun1 UI all-in-one toolkit — Player ESP · camera + silent aimbot · walk speed / jump / infinite jump / fly / noclip · teleport (player, cursor, teleport walk, clipboard) · anti-AFK · rejoin / server hop | [docs/universal-script.md](docs/universal-script.md) · [한국어](docs/ko/universal-script.md) |
| [`tower-of-hell-toolkit.luau`](tower-of-hell-toolkit.luau) | Tower of Hell / Pro Tower | 0xKun1 UI toolkit — dynamic section teleport · ordered Run to Finish · Autofarm (coin-only climb, payout confirmation, auto server hop) · walk speed / jump / infinite jump · Kick guard · KillBrick immunity | [docs/tower-of-hell-toolkit.md](docs/tower-of-hell-toolkit.md) · [한국어](docs/ko/tower-of-hell-toolkit.md) |
| [`slap-battles-toolkit.luau`](slap-battles-toolkit.luau) | Slap Battles | 0xKun1 UI toolkit — walk speed · jump power · CFrame fly centered on screen and facing the camera (WASD / Space / Left Ctrl) · Protection tab (anti-ragdoll with knockback force neutralization and launch clamp · anti-stun · anti-death, on by default) | [docs/slap-battles-toolkit.md](docs/slap-battles-toolkit.md) · [한국어](docs/ko/slap-battles-toolkit.md) |
| [`regretevator-movement-toolkit.luau`](regretevator-movement-toolkit.luau) | Regretevator | 0xKun1 UI toolkit — speed override with slider + restore · jump power override + restore · server-replicated CFrame fly facing the camera including pitch (WASD / Space / C) · noclip · tap-only infinite jump · fullbright · draggable top-right overlay (players, alive, round timer, spectators) · collect all coins with hazard skipping + keybind · Round Complete via goal part (WinPart/Finish/WINTHEGAME/Goal) · rebindable keybinds (all default None) | [docs/regretevator-movement-toolkit.md](docs/regretevator-movement-toolkit.md) · [한국어](docs/ko/regretevator-movement-toolkit.md) |

## Loading

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/staycation-toolkit.luau"))()
```

Each script's doc starts with the same one-line loader. Common requirements: Real executor. GUI: embedded 0xKun1 UI (offline, no remote dependency).

Cracked scripts live in [kry1024/Cracked-Roblox-Script](https://github.com/kry1024/Cracked-Roblox-Script).

## Rules for adding scripts

- Upload a single file `<game>-<name>.luau` to the `main` root.
- Write the English doc at `docs/<same name>.md` and the Korean doc at `docs/ko/<same name>.md`, and add a row to the table above.
- Leave the live-dump place ID · placeVersion · anticheat summary in the header comment at the top of the file.
