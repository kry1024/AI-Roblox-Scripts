# AI Roblox Scripts

AI 가 작성한 로블록스 스크립트를 모아 두는 허브. 게임 하나당 스크립트 하나 — 루트에 `<이름>.luau`, 상세 문서는 `docs/<이름>.md`.

## 스크립트

| 스크립트 | 게임 | 내용 | 문서 |
|---|---|---|---|
| [`staycation-toolkit.luau`](staycation-toolkit.luau) | Secret Staycation (비밀 정착소) | Rayfield Gen2 통합 툴킷 — 스킨 수집 · 플레이어 · 이동 · 텔레포트 · 모드 자동화 · 재입장 복원 | [docs/staycation-toolkit.md](docs/staycation-toolkit.md) |
| [`korean-murder-toolkit.luau`](korean-murder-toolkit.luau) | 한국 머더 (Korean Murder) | Rayfield Gen2 통합 툴킷 — ESP · 이동/비행 · 은신/코인 파밍 · 스킨 체인저 · 플레이어 날리기 · 킬 | [docs/korean-murder-toolkit.md](docs/korean-murder-toolkit.md) |

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/staycation-toolkit.luau"))()
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/korean-murder-toolkit.luau"))()
```

각 스크립트의 상세 문서 첫머리에 같은 형식의 한 줄 로더가 있다. 공통 요구사항: Real executor, Rayfield Gen2 (`https://sirius.menu/gen2`).

## 스크립트 추가 규칙

- `main` 루트에 `<게임>-<이름>.luau` 단일 파일로 올린다.
- 문서는 `docs/<같은 이름>.md` 에 쓰고, 위 표에 한 줄 추가한다.
- 파일 상단 주석에 라이브 덤프 기준 place ID · placeVersion · 안티치트 요약을 남긴다.
