[← AI Roblox Scripts](README.md) · [English](../drive-cars-down-a-hill-autofarm.md)

# drive-cars-down-a-hill-autofarm

🐮🚗 Drive Cars Down A Hill!용 단일 파일 Luau 스크립트. Rayfield Gen2 GUI, Real executor 에서 라이브 검증. Developer: 0xKun1

- `drive-cars-down-a-hill-autofarm.luau` — 1,154줄 / 39,751 B
- 대상 place: `15200690018` (placeVersion 112)
- 안티치트: 클라이언트 안티치트 없음(라이브 덤프) — DataModel 메타테이블 훅 0개, `HackDetected`/kick·ban 검사 0건, kick/ban/report/detect/hack/cheat 이름의 리모트 0개. 세션당 1회 `__namecall` 가드 + `PivotTo` 전용 이동(`BodyGyro`/`BodyVelocity` 미사용)
- 자동화 두 가지: **자동 코인**(CP2~CP6 체크포인트 텔레포트 파밍 → 같은 서버 재입장 반복) · **자동 구매**(싼 미보유 차량부터 자동 구매)

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/drive-cars-down-a-hill-autofarm.luau"))()
```

## 기능

| 탭/기능 | 내용 |
|---|---|
| 자동 코인 | Beater 소환 → 운전석 탑승 → CP2~CP6 `PivotTo` → 같은 서버 재입장 반복. 판당 약 $40,000~$50,000 |
| 자동 구매 | 잔액이 충분해지면 상점 표시 차량(V2 섀시, `Unavailable` 제외, 미보유)을 싼 순서로 구매 |
| 재입장 복원 | `queue_on_teleport` 로 재입장 후 스크립트를 다시 불러 켜 둔 토글을 복원하고 파밍·구매를 이어 감 |
| GUI | Rayfield Gen2 — 창 "Drive Cars Down A Hill 오토팜", 탭 "자동화": 상태 텍스트 · 자동 코인 토글 · 자동 구매 토글 · 오토팜 로그 콘솔 · 스크립트 언로드 버튼 |

## 동작 요약

### 자동 코인 — 체크포인트 파밍

- 체크포인트 진행은 "운전석(`CarSeatDriver`)에 앉은 차량이 체크포인트 안에 있는가"로 판정된다. 뒤집힌(Seat) 일반 좌석에 앉으면 Cash 는 들어와도 `cp` 가 오르지 않으므로 반드시 `CarSeatDriver` 에 `Seat:Sit(Humanoid)` 로 탑승한다.
- 흐름:
  1. `ReplicatedStorage.Remotes.DispenseVehicle:FireServer("Beater", camera.CFrame)` → `workspace[LocalPlayer.Name .. "sCar"]` 모델로 Beater 가 소환된다(`CarType` attribute). 다른 차량을 타고 있거나 구매 후에도 Beater 로 되돌아온다.
  2. 차량의 `CarSeats.CarSeatDriver`(`Seat`) 에 `Seat:Sit(Humanoid)` 로 탑승.
  3. `car:PivotTo(CFrame.new(체크포인트 좌표) * car:GetPivot().Rotation)` (차량 현재 회전 유지 + 전 파츠 속도 0 settle) → 0.2~0.7초 안에 `cp` 증가, 1초 안에 Cash 지급. 체크포인트당 2.2초 체류한다.
  4. CP6 에서는 결승 지점 피니시 패드를 밟아 라운드를 클리어하지 않고, 결승 패드는 건드리지 않는다.
  5. `TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)` 로 같은 JobId 에 재입장 → `cp` 는 1 로 초기화, Cash 는 유지.
- 체크포인트 좌표 (`Workspace.StaticIgnore.CheckpointBounds`, attribute `CheckpointIndex`, CollectionService tag `Checkpoint` 기준):

| CP | 좌표 |
|---|---|
| CP2 | `(-81.8, 560, 208.6)` |
| CP3 | `(-81.8, -1094, 6277.6)` |
| CP4 | `(-65.8, -2336, 9420.6)` |
| CP5 | `(-65.8, -3070, 13177.6)` |
| CP6 | `(-65.0, -2743, 16128)` |

- 실측 지급(판마다 변동): CP2 `+9,584~10,006` / CP3 `+7,565~12,736` / CP4 `+4,042~6,188` / CP5 `+9,188` / CP6 `+9,498`.
- 진행 확인은 `Remotes.getCurrentCheckpoint:InvokeServer()` 로 한다. 체크포인트당 최대 3회 시도(대기 3.2초), 연속 3사이클 실패 시 같은 서버 재입장으로 초기화.
- **하차 정리(2026-12-23 수정)**: 자동 코인 토글 OFF · 언로드 · 사이클 실패/사용자 중지 복귀 시 `standUp()`(`Humanoid.Sit=false` 후 `SeatPart==nil` 확인, 최대 2초)이 운전석에서 확실히 내려오게 한다. 종전에는 착석한 채로 남아 걷기/점프가 막히고 이동이 어색했다. `DispenseVehicle` 직전 하차도 같은 방식으로 검증하고, 차량 준비 대기 루프는 토글 OFF를 즉시 감지해 중단한다.

### 자동 구매

- 카탈로그: `require(ReplicatedStorage.ClientServices.ClientLiveOpsService):waitForDataReady().Vehicles` (82종, `Name` / `DisplayName` / `Price` / `ChassisVersion` / `Unavailable` / `Stats`).
- 보유 목록: `Remotes.VehicleOwnership.getOwnedVehicles:InvokeServer()` → `{ [Name] = true }`.
- 구매: 보유하지 않은 차량 이름으로 `DispenseVehicle:FireServer(Name, camera.CFrame)` → 서버가 Cash 를 차감하고 `carPurchaseAttempted:FireClient(true)` (실패 시 `false`). 장착 차량이 새 차량으로 바뀌고 새 차량 모델이 워크스페이스에 스폰된다.
- 구매 대상: `Unavailable ~= true`, `ChassisVersion ~= 1`(현재 V2 상점에서 숨기는 구형 섀시), `Price > 0`, 미보유, 잔액 >= 가격. 싼 차부터 구매.
- 서버가 `carPurchaseAttempted(false)` 로 거부한 차량은 10분간 건너뛰고 다음 후보를 계속 시도한다. 실측: Lance 는 잔액 $162,618 로도 거부됨 — 같은 가격대 RustBucket($100,000)은 구매 성공.
- 직전 소환/구매 직후(0.4초 뒤) 보낸 `DispenseVehicle` 은 서버가 응답 없이 버린다(실측: 25초 무응답, 약 1초 뒤 재요청은 통과). 버려진 요청은 차감도 없다 → 응답이 없으면 1.5초 뒤 같은 차량으로 재시도하고, 구매 성공 후 다음 차량까지 1.5초 쉰다.
- 라이브 구매 확인 차량(실측): Cheeseroll $5,000 · Bike $10,000 · Suzuk Carrier $10,000 · Minivan $22,000 · Jalopy $25,000 · Chevan $25,000 · Marle $50,000 · Lada 2106 $50,000 · Yeep $50,000 · Vaz $50,000 · Nermal $50,000 · RustBucket $100,000.

### 재입장 부트스트랩 — `queue_on_teleport`

- 큐 스크립트는 (1) `LocalPlayer` 등장(최대 45초) + `game:IsLoaded()`(최대 30초) 대기, (2) raw GitHub 에서 본문 `HttpGet`, 실패 시 `readfile("drive-cars-down-a-hill-autofarm.luau")` 폴백, (3) `loadstring` 후 `{ resume = true, autoCoin, autoBuy }` 를 인자로 실행 → 토글 복원.
- 큐 실행 안에서는 `queue_on_teleport` 를 부르지 않는다(연쇄 실행 방지). 재입장 복원 후 20초(`REJOIN_SETTLE`)가 지나야 재큐잉한다.
- 큐는 `clear_teleport_queue` + `queue_on_teleport` 로 항상 1개만 유지한다.
- 재입장 직후 `leaderstats.Cash` 는 서버 데이터가 도착하기 전까지 `-1` 로 읽힌다(실측). 음수는 "로딩 중"으로 표시하고, 준비될 때까지 첫 사이클을 미룬다.
- 게임 로딩 화면(`pInit`)이 끝나기 전에는 체크포인트 진행이 서버에 반영되지 않는다(실측: 로딩 중 CP2 텔레포트 3회 연속 무반응). 첫 사이클은 로딩 화면 `LoadingSplashscreen.BoxImageGhost.DCDAH.TextLabel` 이 `"READY, SET, GO!!!"` 로 바뀔 때까지(최대 30초) 기다렸다 시작한다.
- 재입장 후 게임이 마지막 구매 차량을 장착한 채 시작할 수 있어, Beater 소환 요청이 버려지면 1.5초 간격으로 최대 3회 재요청한다.

### 안티치트

- `dump-anticheat-hooks (scanConnections: true)`: DataModel `__index`/`__namecall`/`__newindex` 훅 없음, 출처 없는 per-frame 리스너 0개.
- 424개 클라이언트 스크립트 검색: `HackDetected` 0건, kick/ban 검사 0건, kick/ban/report/detect/hack/cheat 이름의 RemoteEvent/RemoteFunction 0개.
- 그래도 세션당 1회 `__namecall` 가드를 설치해 두고, 저 이름 패턴에 해당하는 리모트가 생기면 `FireServer`/`InvokeServer` 를 차단한다(현재 차단 대상 0개).
- 클라이언트에서 보이는 안티치트는 없지만, 서버가 보는 흔적은 남기지 않는다: `BodyGyro`/`BodyVelocity` 같은 물리 인스턴스를 만들지 않고 게임 정식 이동 경로인 `car:PivotTo(CFrame)` 만 쓴다.

## 요구사항

- Real executor (`HttpGet`, `loadstring`, `getgenv`, `readfile`, `queue_on_teleport`, `clear_teleport_queue`, `hookmetamethod`, `getnamecallmethod` 사용)
- Rayfield Gen2 — https://sirius.menu/gen2 (3회 재시도; 실패 시 GUI 없이 백그라운드로 계속 — 자동 코인/구매·재입장 복원은 유지되며 끄려면 스크립트 재실행)
- 재입장 복원의 `readfile` 폴백을 쓰려면 스크립트 파일을 Real Workspace 에 복사해 둘 것 (온라인이면 raw GitHub 에서 먼저 받는다)
