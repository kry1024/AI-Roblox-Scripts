[← AI Roblox Scripts](README.md) · [English](../universal-script.md)

# universal-script

게임에 종속되지 않는 단일 파일 로블록스 툴킷. Rayfield Gen2 GUI, Real executor 에서 라이브 검증. Developer: 0xKun1

- `universal-script.luau` — 2,105줄 / 55,137 B
- 검증 place: `[Up] 그냥 베이스플레이트일 뿐이에요.` — place `123974602339071` (placeVersion 1250)
- 안티치트: 없음(라이브 덤프) — DataModel `__index`/`__namecall`/`__newindex` 모두 일반 C 클로저(`LikelyHooked=false`), 주입된 per-frame 연결 0개. 이 place 의 `MainGui.LocalScript` 는 상점·툴·베이스플레이트 설정 메뉴이며 안티치트가 아니다. hack·kick·report 리모트나 감지 루프도 발견되지 않았다. 사일런트 에임 브로커는 소유자가 없는 모든 호출을 그대로 통과시킨다.
- 탭 5개: **Visuals** · **Combat** · **Movement** · **Teleport** · **Server**. 게임별 리모트나 하드코딩된 place ID 를 쓰지 않는다.

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/universal-script.luau"))()
```

## 기능

| 탭 | 컨트롤 |
|---|---|
| Visuals | 플레이어 ESP(박스 · 체력바 · 이름/HP/거리 라벨 · 트레이서 선택) · ESP 팀 체크 · ESP 트레이서 · ESP 색상 선택 · FOV 원 토글 · Fullbright |
| Combat | 에임봇 켜기 · 에임 홀드 키(기본 `E`, 홀드 방식, 0.05초 임계값) · 에임 모드(`Camera`, `Silent`, `Camera + Silent`) · 에임 부위(`Head`, `Torso`) · 에임봇 FOV 10~600 px · 에임 스무딩 1~20× · 에임 예측 0~0.5초 · 벽 체크 · 에임봇 팀 체크 |
| Movement | 이동 속도 지정(토글 + 8~500 슬라이더) · 점프력 지정(토글 + 10~500 슬라이더) · 무한 점프 · 플라이(카메라 기준 WASD, Space 상승, LeftCtrl 하강; `Z`/`X` 플라이 속도 −/+) · 노클립 · 이동 설정 초기화 |
| Teleport | 대상 플레이어 드롭다운(입·퇴장 시 자동 갱신) · 플레이어 목록 새로고침 · 선택 플레이어에게 텔레포트 · 커서로 텔레포트 · 텔레포트 워크 토글 + 홀드 키(기본 `F`) · 현재 위치를 클립보드에 복사 |
| Server | 안티 AFK · 이 서버에 재입장 · 서버 호핑 · 세션 정보 콘솔 · Universal Script 언로드 |

## 동작 요약

### ESP (Visuals)

- 화면에 보이는 플레이어마다 `Drawing` 5개: 박스(`Square`), 체력바 배경 + 채움(`Square`), 트레이서(`Line`), 라벨(`Text`). 필요할 때 생성해 매 `RenderStepped` 마다 갱신하며, 플레이어 퇴장, 캐릭터 제거, ESP OFF, 언로드 시 제거한다.
- 투영에는 `Camera:WorldToViewportPoint` 를 쓴다. Real 의 `Drawing` 표면은 뷰포트 정렬(상단바 36 px 인셋 없음)이기 때문이다. `WorldToScreenPoint` 는 의도적으로 쓰지 않는다.
- 박스 높이는 `character:GetBoundingBox()` 반높이(2.5~20 스터드로 클램프)를 루트 위아래로 투영해 구한다. 라벨 텍스트는 `DisplayName [hp | distance]`.
- FOV 원은 ESP 가 아니라 에임봇 소속이다. 자체 토글이 켜져 있으면 플레이어 ESP 가 꺼져 있어도 그려진다.
- **라이브 확인:** 화면에 4~6명일 때 켜면 Drawing 핸들 21~26개, 끄면 0개. 체력바 채움은 `Humanoid.Health / MaxHealth` 를 따르며 50% 초과 초록, 25% 초과 노랑, 그 외 빨강.

### 에임봇 (Combat)

- 대상 선택: FOV 반경 안에서 화면 중앙에 가장 가까운 플레이어의 `Head`(에임 부위가 Torso 면 `UpperTorso`/`Torso`). 벽 체크는 카메라에서 대상까지 레이캐스트하며 로컬 캐릭터와 대상을 제외하고, 팀 체크는 `player.Team == LocalPlayer.Team` 인 플레이어를 건너뛴다(팀이 없는 게임에서는 아무 효과 없음).
- **Camera 모드:** `camera.CFrame = camera.CFrame:Lerp(CFrame.lookAt(origin, targetPosition), alpha)`, `alpha = clamp(dt * 18 / smoothness, 0, 1)`. 스무딩 `1` 이면 즉시 고정된다.
- **Silent 모드:** 에임 키를 누르고 있는 동안 클라이언트의 `Workspace:Raycast`, `FindPartOnRay`, `FindPartOnRayWithIgnoreList`, `FindPartOnRayWithWhitelist` 호출을 선택한 대상 쪽으로 돌린다.
  - DataModel 당 되돌릴 수 있는 `__namecall` 브로커 1개를 설치한다. 활성 소유자는 매 호출마다 공유 버스(`getgenv().__UniversalScriptAimHook`)에서 읽으므로 라이브 리로드·재실행도 깔끔하게 넘겨받는다.
  - 빠른 경로: 소유자가 없을 때(에임 OFF, 대상 없음, 메뉴 조작)에는 훅이 `owner ~= nil and self == workspace` 확인만 하고 그대로 통과시킨다.
  - 사전 필터: `self == workspace` 이고 메서드 이름이 네 레이캐스트 메서드일 때만 처리한다. 리다이렉터 자체는 인스턴스 namecall 을 하지 않아 훅 재귀를 피한다.
  - 리다이렉트된 호출은 호출자의 원래 `RaycastParams` / 무시 목록 / 화이트리스트를 그대로 엔진 원본 함수로 넘기고, 엔진이 만든 진짜 `RaycastResult` 또는 레거시 반환 튜플을 돌려준다. Lua 테이블을 반환하지 않는다.
- 예측은 `Heartbeat` 마다 살아 있는 플레이어의 루트 속도를 샘플링해 `velocity * aimPrediction` 초만큼 대상을 앞지르게 조준한다.
- **라이브 확인:** 스무딩 1 에서 카메라 에임이 선택한 대상을 12 샘플 동안 각도 오차 0.00~0.03° 로 유지했다. 에임을 누른 상태에서 일부러 위로 쏜 테스트 광선 `(0, 1, 0) * 800` 이 623.3 스터드 지점의 선택 대상 모델로 우회됐고 `typeof(result) == "RaycastResult"`, 브로커 처리 카운트는 정확히 1(`seenDelta = 1`)이었다.

### 이동

- **이동 속도 / 점프력:** 현재 캐릭터에 토글을 처음 적용할 때 원래 값을 저장하고, 토글을 끄면 복원한다. 적용과 복원 모두 `Heartbeat` 에서 실행되므로 콜백이 건너뛰어져도 `state` 가 단일 진실 원천이다. 점프력은 `UseJumpPower = true` 를 강제하고 `UseJumpPower` 와 `JumpPower` 를 함께 복원한다. 슬라이더 변경은 즉시 반영된다.
- **무한 점프:** `UserInputService.JumpRequest` 에 연결해 토글이 켜져 있으면 `Humanoid.Jump = true` 로 점프를 다시 넣는다.
- **플라이:** `HumanoidRootPart` 에 `BodyVelocity`(`P = 1250`, `MaxForce = huge`)와 `BodyGyro`(`P = 1250`, `D = 50`, `MaxTorque = 400000`)를 `UniversalScriptFlyVelocity` / `UniversalScriptFlyGyro` 이름으로 만든다. 방향은 평탄화한 카메라 시선 벡터 기준 WASD, Space 상승, LeftCtrl 하강이며 속도는 `dt * 12` 비율로 `direction * flySpeed` 에 수렴한다. 토글 OFF, 리스폰, 언로드 시 두 무버 인스턴스를 즉시 파괴하고 `PlatformStand` 를 해제해 캐릭터가 계속 미끄러지지 않게 한다.
- **노클립:** 캐릭터의 모든 `BasePart` 의 `CanCollide` 를 저장한 뒤 끄고, 토글을 끄면 저장한 값을 그대로 복원한다.
- **초기화:** 속도, 점프, 무한 점프, 플라이, 노클립을 모두 끄고 슬라이더를 32 / 80 으로 되돌리며 같은 복원 경로를 탄다.
- **라이브 확인:** 이동 속도 66 → 슬라이더 실시간 변경 88 → OFF 시 16 복원, 점프력 111 → OFF 시 50 복원, 노클립은 캐릭터 파츠 17개 모두 `CanCollide=false` 후 복원 불일치 0, 플라이 ON 시 무버 2개 생성 / OFF 시 캐릭터 아래 잔여 인스턴스 0.

### 텔레포트

- **플레이어에게 텔레포트:** `character:PivotTo(CFrame.new(targetRoot.Position + Vector3.new(0, 3.2, 0)))`.
- **커서로 텔레포트:** 카메라에서 마우스 히트 방향으로 최대 600 스터드 레이캐스트한 뒤 히트 지점 3.2 스터드 위로 피벗한다.
- **텔레포트 워크:** 토글이 켜져 있고 홀드 키를 누르는 동안 50 ms 마다 커서 텔레포트를 반복한다. 키를 떼거나 토글을 끄면 루프가 끝난다.
- **클립보드:** `setclipboard`(없으면 `toclipboard`)로 루트 파츠의 `X, Y, Z` 를 복사한다.
- **라이브 확인:** 움직이는 플레이어에게 텔레포트하자 579.5 스터드를 이동해 대상 루트에서 4.1 스터드 거리에 착지했다. 커서 텔레포트는 시선 방향으로 502 스터드 이동했다.

### 서버

- **안티 AFK:** `LocalPlayer.Idled` 가 발생하면 토글이 켜져 있을 때 `VirtualUser:CaptureController()` 와 `VirtualUser:ClickButton2(Vector2.new(0, 0))` 를 호출한다.
- **재입장:** `TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)`. JobId 가 빈 예약 서버에서는 거부한다.
- **서버 호핑:** `GET https://games.roblox.com/v1/games/{placeId}/servers/Public?sortOrder=Asc&limit=100&excludeFullGames=true` 를 최대 3페이지 조회한다(커서는 `HttpService` 로 URL 인코딩). `id` / `playing` 을 파싱해 현재 JobId 와 가득 찬 서버를 건너뛰고, 가장 한산한 후보에 접속한다. 라이브 probe 에서 HTTP 200 을 확인했다.
- **세션 정보 콘솔:** place ID, JobId, executor 이름, 플레이어 수, 브로커 상태 출력.
- **Universal Script 언로드:** 모든 연결을 끊고, 브로커 소유자를 비우고, 이동 속도 / 점프력 / 노클립 / 플라이 / Lighting 을 복원하고, 모든 Drawing 객체와 Rayfield 창을 제거하고, `getgenv` 키를 정리한다.

### 중복 실행·리로드·정리

- 시작 시 이전 인스턴스의 정리 함수(`getgenv().__UniversalScriptCleanup`)를 호출해 루프, 연결, Drawing 객체가 겹치지 않게 한다.
- 사일런트 에임 브로커는 `getgenv` 로 공유한다. 재입장으로 DataModel 이 바뀌면 저장된 game 참조가 더 이상 일치하지 않으므로 훅 플래그를 초기화한 뒤 새 훅을 설치한다.
- **라이브 정리 확인**(ESP, 이동 속도 71, 노클립, 플라이, Fullbright 동시 활성): 언로드 후 ESP 항목 0, Drawing 핸들 0, WalkSpeed 16 복원, 충돌 복원 불일치 0, 플라이 무버 0, Lighting 14.00 / 2.00 / 그림자 ON 복원, API·정리 키 제거, 브로커 소유자 nil, 창 닫힘.
- Real `check-script` 정적 검사: 오류 0, 경고 0.

## 안티치트

- `dump-anticheat-hooks (scanConnections: true)`: `__index`, `__namecall`, `__newindex` 모두 일반 C 클로저(`LikelyHooked=false`), 주입된 per-frame 연결 0개.
- 이 place 는 공개 베이스플레이트 샌드박스다. `Players.<나>.PlayerGui.MainGui.LocalScript` 는 `ReplicatedStorage.01_server`(RemoteEvent), `02_client`, `03_client`(RemoteFunction)을 쓰는 상점·툴·베이스플레이트 메뉴이며 안티치트가 아니다. hack·kick·report 리모트나 클라이언트 감지 루프는 발견되지 않았다.
- 이 스크립트는 서버 측 검증을 우회하려 하지 않는다. ESP, 이동, 플라이, 노클립, 텔레포트, 카메라 에임은 클라이언트 측이며, 사일런트 에임은 이 클라이언트의 레이캐스트 인자만 바꾼다. 명중 여부는 여전히 서버가 결정한다.

## 요구사항

- Real executor: `getgenv`, `hookmetamethod`, `getnamecallmethod`, `Drawing`(`Square`, `Line`, `Text`, `Circle`; `TextBounds`), `request`, `setclipboard`/`toclipboard`, `identifyexecutor`, `VirtualUser`, `HttpService:UrlEncode`.
- Rayfield Gen2 — `https://sirius.menu/gen2` (3회 로드 시도, 모두 실패하면 경고를 남기고 중단).
- `getgenv().__UniversalScriptAPI` 는 검증용 소형 조회 표면이다(state, 카운트, 훅/플라이 상태, 핸들, cleanup). UI 는 이에 의존하지 않는다.

## 알려진 제한

- 사일런트 에임은 클라이언트의 `Workspace` 레이캐스트로 명중을 판정하는 게임에서만 동작한다. 명중을 서버에서만 계산·검증하는 게임은 어떤 클라이언트 에임봇으로도 영향을 줄 수 없다.
- 카메라 에임과 사일런트 에임은 에임 키를 누르고 있고 대상이 FOV 안에 있을 때만 동작한다.
- 플라이는 `BodyVelocity` + `BodyGyro` 를 쓰므로 속도·인스턴스 검사를 하는 게임은 거부하거나 탐지할 수 있다.
- 텔레포트 워크와 플레이어에게 텔레포트는 클라이언트 `PivotTo` 다. 서버 안티 텔레포트 검사가 캐릭터를 되끌어올 수 있다.
- ESP 는 캐릭터 모델이 로드되어 있고 루트가 카메라 앞으로 투영되는 플레이어만 그린다. `StreamingEnabled` place 에서는 먼 플레이어가 스트리밍될 때까지 보이지 않는다.
- 재입장과 서버 호핑은 현재 클라이언트 세션을 끝낸다. 텔레포트 후 스크립트를 다시 실행할 것.
