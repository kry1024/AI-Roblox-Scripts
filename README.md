# Roblox Scripts

에이전트가 제작한 로블록스 스크립트 모음.

## 목록

| 스크립트 | 게임 | 설명 |
|---|---|---|
| [`staycation-toolkit.luau`](staycation-toolkit.luau) | Secret Staycation (비밀 정착소) | Rayfield Gen2 GUI 통합 도구 — 스킨 수집 · 플레이어 날리기/복귀 · 관전 · 모드/맵 텔레포트 |

## staycation-toolkit.luau

### 요구 사항

- 실행기: Real (`gethui` / `queue_on_teleport` / `loadstring` 지원)
- GUI: Rayfield Gen2 (`https://sirius.menu/gen2`) — 스크립트 실행 시 자동 로드
- 기준 덤프: Home `15240723287`, placeVersion `2723`

### 기능

- **스킨 수집** — 현재 place 의 `workspace.UncollectedSkins` 중 미보유 스킨만 수집. 라운드 대기(스펙테이터) 상태와 맵 충돌 지형을 감지해 안전한 착지 지점에서만 수집합니다. 모드/맵 이동 후에는 `queue_on_teleport` 예약 실행으로 도착 즉시 자동 수집합니다.
- **플레이어 날리기** — 게임 정식 `Push` 리모트로 대상 6스터드 옆에서 발사. 발사 후 원래 자리로 복귀(토글), 연속 발사(0.18초 간격) 지원. 대상 플레이어 목록은 `디스플레이 (@계정닉)` 으로 표시됩니다.
- **관전** — 로컬 카메라를 대상 `Humanoid` 에 붙입니다. 대상 리스폰 시 자동 재부착, 퇴장 시 자동 종료. 서버 호출 없음.
- **텔레포트** — Hide and Seek(Store/Playground), Juice Party, Toilet Boss(Edamame Mansion), Small Farm, Dark Places, Home.

### 사용법

```lua
loadstring(game:HttpGet("<raw 파일 URL 또는 로컬 경로에서 읽은 소스>"))()
```

비공개 레포이므로 raw URL 접근에는 토큰이 필요합니다. 로컬 파일을 실행기에 그대로 넣어도 됩니다.

### 안티치트 메모

게임의 `IDontLikeHackers` 는 캐릭터 `HumanoidRootPart`/`Torso` 의 `BodyGyro`/`BodyVelocity` 와 `Torso.MeshContent`/`TextureContent` 변경만 검사합니다. 이 스크립트는 해당 인스턴스를 만들지 않고, 이동은 `Character:PivotTo` 로만 합니다.

### 검증된 라이브 동작

- Home 45/45 수집, Dark Places 11/11 수집, Juice Party 2/2 수집, Edamame Mansion(Chicken Nugget) 수집
- Hide and Seek Store 라운드 대기(스펙테이터) → 라운드 시작 후 수집
- Toilet Boss / Small Farm / Dark Places / Juice Party / Hide and Seek / Home 텔레포트 및 자동 수집
- 플레이어 Push 발사 및 원래 자리 복귀, 관전 시작/종료
