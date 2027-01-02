[← AI Roblox Scripts](../../README.md) · [English](../../README.md)

# AI Roblox Scripts

AI 가 작성한 로블록스 스크립트를 모아 두는 허브. 게임 하나당 스크립트 하나 — 루트에 `<이름>.luau`, 상세 문서는 `docs/<이름>.md` (영어) 와 `docs/ko/<이름>.md` (한국어).

## 스크립트

| 스크립트 | 게임 | 내용 | 문서 |
|---|---|---|---|
| [`staycation-toolkit.luau`](../../staycation-toolkit.luau) | Secret Staycation (비밀 정착소) | 0xKun1 UI 통합 툴킷 — 스킨 수집 · 플레이어 · 이동 · 텔레포트 · 모드 자동화 · 재입장 복원 | [한국어](staycation-toolkit.md) · [English](../staycation-toolkit.md) |
| [`drive-cars-down-a-hill-autofarm.luau`](../../drive-cars-down-a-hill-autofarm.luau) | 🐮🚗 Drive Cars Down A Hill! | 체크포인트 텔레포트 자동 코인 파밍(CP2~CP6 → 같은 서버 재입장 반복) · 싼 미보유 차량 자동 구매 · 재입장 복원 | [한국어](drive-cars-down-a-hill-autofarm.md) · [English](../drive-cars-down-a-hill-autofarm.md) |
| [`universal-script.luau`](../../universal-script.luau) | Universal (모든 게임) | 0xKun1 UI 통합 올인원 툴킷 — 플레이어 ESP · 카메라 + 사일런트 에임봇 · 이동 속도 / 점프 / 무한 점프 / 플라이 / 노클립 · 텔레포트(플레이어, 커서, 텔레포트 워크, 클립보드) · 안티 AFK · 재입장 / 서버 호핑 | [한국어](universal-script.md) · [English](../universal-script.md) |
| [`tower-of-hell-toolkit.luau`](../../tower-of-hell-toolkit.luau) | Tower of Hell / Pro Tower (지옥의 타워) | 0xKun1 UI 툴킷 — 동적 섹션 텔레포트 · 순차 Run to Finish · Autofarm(Finish 없이 코인 상승, 지급 확인, 자동 서버 이동) · 이동 속도 / 점프 / 무한 점프 · Kick 가드 · 킬브릭 면역 | [한국어](tower-of-hell-toolkit.md) · [English](../tower-of-hell-toolkit.md) |
| [`slap-battles-toolkit.luau`](../../slap-battles-toolkit.luau) | Slap Battles (슬랩 배틀) | 0xKun1 UI 툴킷 — 이동 속도 · 점프력 · 화면 중앙을 유지하며 카메라 방향을 바라보는 CFrame 플라이(WASD / Space / Left Ctrl) · Protection 탭(래그돌 방지 · 스턴 방지 · 즉사 방지, 기본 켜짐) | [한국어](slap-battles-toolkit.md) · [English](../slap-battles-toolkit.md) |
| [`regretevator-movement-toolkit.luau`](../../regretevator-movement-toolkit.luau) | Regretevator (레그레테베이터) | 0xKun1 UI 툴킷 — 슬라이더 + 복원이 있는 이동 속도 오버라이드 · 점프력 오버라이드 + 복원 · 카메라 방향(피치 포함)을 바라보며 서버에 복제되는 CFrame 플라이(WASD / Space / C) · 노클립 · 연타 전용 무한 점프 · 풀브라이트 · 드래그 가능한 오른쪽 위 오버레이(플레이어 수, 생존자, 라운드 타이머, 관전자) · 위험 구역 건너뛰는 코인 전체 수집 + 키바인드 · 목표 파트(WinPart/Finish/WINTHEGAME/Goal) 기반 Round Complete · 모든 기능 키바인드(기본값 전부 None) | [한국어](regretevator-movement-toolkit.md) · [English](../regretevator-movement-toolkit.md) |

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/staycation-toolkit.luau"))()
```

각 스크립트의 상세 문서 첫머리에 같은 형식의 한 줄 로더가 있다. 공통 요구사항: Real executor. GUI: 내장 0xKun1 UI(오프라인, 원격 의존성 없음).

크랙 스크립트는 [kry1024/Cracked-Roblox-Script](https://github.com/kry1024/Cracked-Roblox-Script) 에 있다.

## 스크립트 추가 규칙

- `main` 루트에 `<게임>-<이름>.luau` 단일 파일로 올린다.
- 영어 문서는 `docs/<같은 이름>.md`, 한국어 문서는 `docs/ko/<같은 이름>.md` 에 쓰고, 위 표에 한 줄 추가한다.
- 파일 상단 주석에 라이브 덤프 기준 place ID · placeVersion · 안티치트 요약을 남긴다.
