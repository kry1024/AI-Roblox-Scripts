[← AI Roblox Scripts](README.md) · [English](../regretevator-movement-toolkit.md)

# regretevator-movement-toolkit

Regretevator([Elevator Simulator])용 단일 파일 Luau 스크립트. 0xKun1 UI(오프라인 내장 Rayfield Gen2 포크), Real executor에서 라이브 검증. 개발자: 0xKun1

- `regretevator-movement-toolkit.luau` — 4,874줄 / 978,458 B (v1.5.0)
- 대상 place: Regretevator [Elevator Simulator] `4972273297` (placeVersion `8735`)
- 안티치트: 없음 — `dump-anticheat-hooks`에서 DataModel 메타메서드(`__index` / `__namecall` / `__newindex`)가 모두 순수 C 클로저이고 주입된 프레임 리스너가 0개였다. 1,086개 스크립트 인덱스 스캔에서도 킥이나 속도 강제 코드가 없었다. 서버 측 Osmium 효과 시스템이 `Humanoid.WalkSpeed`를 덮어쓸 수 있어, 켜져 있는 Speed / Jump Power 오버라이드는 매 Heartbeat 다시 적용한다.

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/regretevator-movement-toolkit.luau"))()
```

## 기능

| 탭 / 섹션 | 내용 |
|---|---|
| Movement → Speed | Speed Override 토글 · Speed 슬라이더 16–500 studs/s(기본 16, 드래그하면 오버라이드 켜짐) · Restore Speed 버튼(16으로 복원, 오버라이드 끔). 매 Heartbeat `WalkSpeed` 재적용. |
| Movement → Jump | Jump Power Override 토글 · Jump Power 슬라이더 15–500(기본 15, 드래그하면 오버라이드 켜짐) · Restore Jump Power 버튼(15로 복원, 오버라이드 끔, `JumpHeight` 7.2, `UseJumpPower = true`). `UseJumpPower = true`를 강제하고 매 Heartbeat `JumpPower` 재적용. |
| Movement → Fly | Fly 토글 · Fly Speed 슬라이더 10–500 studs/s(기본 64). WASD는 카메라 기준 이동, Space 상승, Left Ctrl 또는 C 하강. 비행 중 캐릭터가 카메라 방향(위아래 피치 포함)을 바라보고, 비행이 다른 플레이어에게도 복제된다. |
| Movement → Noclip | Noclip 토글. 캐릭터의 모든 파트 `CanCollide`를 끈다. 끄면 각 파트의 원래 값으로 복원한다. |
| Movement → Infinite Jump | Infinite Jump 토글. Space를 새로 누를 때마다 공중에서 다시 점프한다 — 누르고 있어도 계속 올라가지 않고 연타해야 상승한다. |
| Visuals → Fullbright | Fullbright 토글. Brightness 2, ClockTime 14, Ambient/OutdoorAmbient 흰색, 전역 그림자 끔, FogEnd 100000. 클라이언트 전용이며, 켤 때 원래 Lighting 값을 저장해 끄거나 언로드할 때 복원한다. |
| Visuals → Overlay | Player Overlay 토글(기본 켜짐). 툴킷 창 밖 오른쪽 위에 뜨는 별도 반투명 패널: 전체 플레이어 수, 현재 라운드 생존자 수, 라운드 남은 시간, 관전 모드 플레이어. 드래그 가능하며, 세션 동안 옮긴 위치를 유지한다. |
| Coins → Coins | Collect All Coins 버튼 + 키바인드. 층의 `Coin` 태그 파트를 모두 찾아가 서버가 코인을 제거할 때까지 머무른다(코인당 최대 1.5초, 2회 패스). 킬/데미지/용암 위험 파트와 낙하 한계 아래의 코인은 미리 건너뛰고, 코인을 먹는 중 체력이 줄면 즉시 원래 위치로 돌아가 그 코인을 건너뛴다(체력이 위험 수준이면 중단). 끝나면 시작 위치로 복귀. `Coins collected: X / Y`와 건너뛴 개수 표시. 사망·관전 중이거나 층에 코인이 없으면 실행하지 않는다. |
| Rounds → Round Complete | Round Complete 버튼 + 키바인드. 층의 목표 파트를 이름으로 찾는다 — `WinPart`, `WINTHEGAME` / `WinGame` / `WinPad` / `WinZone`, `Finish`, `Goal` (장식용 이름 제외, `RoomScript` 템플릿 트리 제외). 캐릭터를 그 위로 옮기고 터치를 발생시킨 뒤 서버의 `PlayerWonUI` 완료 신호를 최대 1초 기다린다. 터치가 거부되면 시작 위치로 되돌린다. 목표 파트가 없는 층은 `This floor has no goal area (WinPart/Finish/Goal)`로 알린다. |
| 키바인드 (전 기능) | 모든 기능에 전용 키바인드가 있다: Speed · Jump Power · Fly · Noclip · Infinite Jump · Fullbright · Player Overlay · Collect All Coins · Round Complete — 기본값은 모두 None(`Enum.KeyCode.Unknown`), GUI에서 변경 가능. 키마다 0.2초 디바운스. 창 표시/숨김 키는 0xKun1 UI 기본 `K`(Settings → General → Toggle Keybind). |

## 동작 원리

### 게임 구조

- PlaceId `4972273297`, placeVersion `8735`. 게임 이름: `Regretevator [Elevator Simulator]`.
- LocalPlayer 캐릭터는 R6. 측정된 기본값: `Humanoid.WalkSpeed = 16`, `Humanoid.JumpPower = 15`, `Humanoid.JumpHeight = 7.2`, `Humanoid.UseJumpPower = true`, `Workspace.Gravity = 45`.
- 안티치트: `dump-anticheat-hooks`(`scanConnections: true`)에서 DataModel 메타메서드(`__index` / `__namecall` / `__newindex`)가 순수 C 클로저이고 주입된 프레임 리스너는 0개였다. 1,086개 스크립트 인덱스 스캔에서 `:Kick(` 호출이나 속도 강제 코드는 없었다. 리모트를 발사하거나 차단하지 않으며, 스크립트는 Humanoid 값, 루트 CFrame, 로컬 Lighting, 그리고 Coin 파트·WinPart에 대한 `firetouchinterest`만 쓴다.
- 서버 측 효과 참고: 게임의 Osmium 효과 시스템이 이모트/부스트 이벤트에서 `Humanoid.WalkSpeed`를 덮어쓸 수 있다. 오버라이드가 켜져 있으면 Heartbeat 재적용이 다음 프레임에 슬라이더 값으로 되돌린다.
- 층 상태 값: `workspace.Values.CurrentRoom`(ObjectValue → 현재 층 모델, 전환 중에는 nil), `room.RoomSettings` 속성(`EndFloorViaWait`, `RoomTime`, `ProperName`, `OpenDoors`, ...), `workspace:GetAttribute("FloorTimestampEnd")`(층이 끝나는 서버 시간), `workspace.Needed:GetAttribute("FloorOngoing")`(불리언), `player:GetAttribute("InElevator")`, `player:GetAttribute("SessionCoins")`, CollectionService 태그 `Coin` / `Spectators`.
- `EndFloorViaWait = true`는 시간제 층에도 붙어 있어 목표 구역형 층 식별에는 쓸 수 없다. 스크립트는 목표 파트(`WinPart`, `Finish`, `WINTHEGAME`, `Goal`, ...) 존재 여부로 판단한다.
- 입력 참고: 이 게임에서는 Space 키를 눌러도 `UserInputService.JumpRequest`가 발화하지 않는다(라이브 테스트 0회). 그래서 Infinite Jump는 `UserInputService.InputBegan` / `InputEnded`를 사용한다.

### Speed와 Jump Power

- Speed Override는 `Humanoid.WalkSpeed = speedValue`를 쓴다. 슬라이더를 드래그하면 오버라이드가 켜진다. 켜져 있는 동안 다른 무언가가 값을 바꾸면 Heartbeat 검사가 다시 쓴다. Restore는 16으로 되돌리고 오버라이드를 끈다.
- Jump Power Override는 `Humanoid.UseJumpPower = true`를 강제하고 `JumpPower = jumpValue`를 쓴다. 슬라이더를 드래그하면 오버라이드가 켜진다. Heartbeat 검사가 둘 다 바뀌었을 때 되돌린다. Restore는 기본값(`UseJumpPower = true`, `JumpPower = 15`, `JumpHeight = 7.2`)을 쓰고 오버라이드를 끈다.
- 리스폰: `CharacterAdded`가 `Humanoid`와 `HumanoidRootPart`를 기다린 뒤, 켜져 있는 Speed / Jump Power / Noclip / Fly 상태를 새 캐릭터에 다시 적용한다.
- 라이브 검증: Speed 80 적용 → 외부 덮어쓰기가 80으로 복구됨 → Restore 후 16, 오버라이드 꺼짐. Jump Power 120 적용(`UseJumpPower = true`) → 덮어쓰기가 120으로 복구됨 → Restore 후 15 / 7.2 / 오버라이드 꺼짐.

### Fly

- 켤 때: `HumanoidRootPart.AssemblyLinearVelocity`를 0으로 만들고, 현재 루트 위치를 `flyPosition`에 저장하고, `Humanoid.PlatformStand = true`로 설정한다.
- 매 `RenderStepped`: 카메라 CFrame과 `UserInputService:IsKeyDown`으로 W / S / A / D(카메라 기준), Space(+Y), Left Ctrl 또는 C(−Y)를 읽는다. 방향을 정규화하고 이동량은 `flySpeed * min(deltaTime, 0.1)`이다. 루트를 `CFrame.new(newPosition) * camera.CFrame.Rotation`으로 설정하고 속도를 0으로 유지하므로, 캐릭터가 카메라의 전체 회전(좌우 yaw + 위아래 pitch)을 바라보고 호버링 중에도 밀리지 않는다.
- 다른 플레이어에게 보임: `HumanoidRootPart`는 클라이언트 소유이므로 매 프레임 CFrame을 설정하면 위치와 회전이 서버와 다른 클라이언트에 복제된다 — Fly는 카메라나 로컬 전용 연출이 아니라 실제 비행이다. BodyMover 인스턴스는 만들지 않는다.
- 끌 때: `flyPosition = nil`, `PlatformStand = false`.
- 라이브 검증: 비행 중 `PlatformStand = true`; 루트 LookVector와 카메라 LookVector의 내적 ≈ 1.0(피치 포함); 0.5초간 호버링 드리프트 0.0016 studs; W 입력 시 카메라 LookVector 방향으로 이동; Space 상승, C 하강; 키바인드로 Fly를 끄면 토글 UI도 동기화됨. 공중에서 Fly를 끈 뒤 게임 자체의 관전/리스폰 흐름으로 캐릭터가 로비로 돌아왔다.

### Noclip

- 켜져 있는 동안 매 `Stepped`가 캐릭터의 `BasePart`마다 `CanCollide = false`로 설정하고, 처음 바꿀 때 원래 값을 저장한다. 끄면 저장된 값을 복원하고 맵을 비운다.
- 라이브 검증: 켜면 파트 13개가 `CanCollide = false`; 끄면 `Head`, `HumanoidRootPart`, `Torso`가 `true`로 복원되고(팔다리는 원래부터 `false`) `noclipParts`가 0으로 돌아왔다.

### Infinite Jump

- Space `InputBegan`(키보드, `gameProcessed == false`)은 새로 누른 경우(`spaceHeld` false → true)에만 동작하므로 누르고 있어도 반복되지 않는다. `InputEnded`가 `spaceHeld`를 지운다. `spaceHeld`가 true인 동안 Heartbeat가 `Humanoid.Jump`를 지운다.
- `triggerInfiniteJump()`는 Infinite Jump가 꺼져 있거나 Fly 중이거나 캐릭터가 죽었으면 일찍 반환하고, 아니면 `SetStateEnabled(Jumping, true)` 후 `ChangeState(Jumping)`을 호출한다.
- 라이브 검증: Space를 2.5초 누르고 있어도 0.67 studs만 올라가고 멈췄다(연속 상승 없음). 공중에서 Space를 새로 누를 때마다 다시 점프했다.

### Fullbright

- 로컬 `Lighting`에 쓰는 값: `Brightness = 2`, `ClockTime = 14`, `Ambient = Color3.fromRGB(255,255,255)`, `OutdoorAmbient = Color3.fromRGB(255,255,255)`, `GlobalShadows = false`, `FogEnd = 100000`.
- 켤 때 이 여섯 속성의 원래 값을 한 번 저장하고, 끄거나 `Cleanup()`할 때 되돌린다. 켜져 있는 동안에는 층 전환이 Lighting을 바꾸므로 매 Heartbeat 다시 적용한다.
- 클라이언트 전용 — 다른 플레이어는 영향을 받지 않는다.
- 라이브 검증: `Lighting.Brightness` 0.15 → 켜면 2 → 끄면 0.15로 복원; `ClockTime`도 복원됨.

### Overlay

- 별도 `ScreenGui`(`RegretevatorToolkitOverlay`)를 `gethui()`(없으면 `CoreGui`, 그다음 `PlayerGui`) 아래에 만들고 `IgnoreGuiInset = true`, `DisplayOrder = 2147483647`, `ResetOnSpawn = false`로 설정한다. 툴킷 창에 붙어 있지 않아 창을 숨겨도 계속 보인다.
- 패널: 너비 260 px, `AutomaticSize = Y`, 배경 `RGB(16,16,20)` 및 `BackgroundTransparency = 0.35`, 라벨은 `RobotoMono`.
- 텍스트: 제목 `0xKun1 | Regretevator`; `Players: N` = `#Players:GetPlayers()`; `Alive: N` = `InElevator == true`, `Spectators` 태그 없음, 살아 있는 Humanoid(`Health > 0`, 상태 `Dead` 아님)를 모두 만족하는 플레이어 수; `Round: MM:SS`(또는 `Round: lobby` / `Round: --:--`) = `workspace.Needed.FloorOngoing == true`일 때 `FloorTimestampEnd − workspace:GetServerTimeNow()`; `Spectating (N): names` = `Spectators` CollectionService 태그를 가진 플레이어.
- 게임은 "누가 누구를 관전 중인지"를 클라이언트에만 두므로(`CameraSubject` / 관전 대상은 로컬), 내가 아닌 플레이어를 지켜보는 사람은 나열할 수 없다. 대신 관전 모드에 있는 플레이어를 나열한다.
- 갱신: `Heartbeat`에서 누적해 0.25초마다 갱신. 드래그: 패널의 `InputBegan`에서 `UserInputService.InputChanged` 추적을 시작하고, 위치는 카메라 뷰포트 안으로 제한하며 `overlayPosition`에 저장해 오버레이를 다시 만들 때도 유지한다.
- 라이브 검증: 오버레이가 오른쪽 위에 뜨고 `Players`, `Alive`, `Round` 타이머, `Spectating` 줄이 0.25초마다 갱신됨; 드래그로 패널을 옮기면 새 위치가 유지됨.

### Coins

- 버튼/키바인드는 `CollectionService:GetTagged("Coin")`에서 `workspace` 안의 `BasePart`(그리고 `workspace.Values.CurrentRoom.Value`가 Instance면 그 층 모델 안)을 모은 뒤, 안전한 대상에 대해 2회 패스로 훑는다.
- 위험 사전 필터(`prepareCoinTargets`): 현재 층 `BasePart`의 이름·CollectionService 태그·속성·상위 이름(최대 3단계)에 `kill`, `lava`, `spike`, `hazard`, `hurt`, `damage`, `danger`, `deadly`, `trap`, `acid`, `poison`, `crusher`, `instakill`이 들어가거나 숫자 데미지/킬 속성이 0보다 크면 위험 파트로 본다. 코인 위치가 그런 파트 내부(1.5 studs 여유)이거나 `workspace:GetAttribute("FallHeight") + 50` 아래면 터치하지 않고 건너뛴다.
- 코인마다: `HumanoidRootPart.CFrame = CFrame.new(coin.Position) * originalRotation`으로 옮기고 `firetouchinterest(root, coin, true)` 호출 후 0.05초마다 최대 30틱(1.5초) CFrame을 다시 고정한다. 코인이 사라지거나 `Humanoid.Health`가 줄면 즉시 멈추고, `firetouchinterest(root, coin, false)`를 호출한다. 제거된 코인은 획득으로 세고, 남은 코인은 2회 패스에서 재시도한다(전체 제한 60초). 끝나면 시작 CFrame과 속도 0으로 되돌아온다.
- 체력 보호: 코인 위에서 체력이 줄면 시작 위치로 돌아가 그 코인을 위험으로 표시하고 건너뛴다. 체력이 `min(35, MaxHealth * 0.35)` 이하이면 중단한다. 첫 피해 이후에만 반응하므로, 위 이름/태그/속성 휴리스틱에 걸리지 않는 즉사 파트는 미리 감지할 수 없다.
- 가드: 실행 중에는 `busy`, 살아 있는 캐릭터가 없으면 `no_character`, `Spectators` 태그가 있으면 `spectating`, 층에 코인이 없으면 `no_coins`. Fly 중이면 `flyPosition`도 코인을 따라가고 끝나면 복원한다.
- 알림: `Coins collected: X / Y`, `(N risky skipped)`, 중단 시 `Coin collection stopped (hazard/health)`.
- 라이브 검증: 이전 0.1초 단일 패스 버전은 `InfectedRacing`에서 코인 일부를 남겼다(25개 `Itembox` 코인, `CanTouch = false`). v1.5.0은 코인이 사라질 때까지 기다리고 재시도한다. v1.5.0 로드 시 콘솔 문제 0건 확인; 새 대기/건너뛰기 루프는 실제 코인 층에서 수동 확인이 필요하다. `SessionCoins`(플레이어 속성)는 스크립트가 아니라 게임이 갱신한다.

### Round Complete

- 목적: 어떤 층은 플레이어가 목표 구역에 도달하면 즉시 끝난다. 층 안의 서버 Script가 터치를 직접 처리하며, `ReplicatedStorage.RE`에 클라이언트가 호출할 수 있는 "층 완료" 리모트는 없다. `ServerStorage.Events.PlayerCompletedFloor` / `Common.PlayerCompletedFloor(player)`는 서버 전용이고, `RE.PlayerWonUI`는 서버 → 클라이언트 완료 알림이다. `RE.FloorGuiEnd` / `FloorGUI.FireEndEvent`는 연출용 종료 UI일 뿐이다.
- 목표 파트 탐색(`getWinParts`): 현재 층(`workspace.Values.CurrentRoom.Value`)의 자손 중 `BasePart`, 단 층의 `RoomScript` 하위(템플릿 복사본)는 제외. 이름/태그 우선순위(`goalPriorityForName`): `winpart`(1), `winthegame` / `wingame` / `winpad` / `winzone` / `winarea` / `winblock`(2), `finish`(3), `goal`(4), 그 밖의 `win`으로 시작하는 이름(5). `window`, `wing`, `winner`, `winter`, `wind`, `light`, `lamp`, `sign`, `text`, `gui`, `decal`, `button`, `sound`, `particle`이 들어간 이름은 제외하며, 일반적인 `end` 이름은 절대 매칭하지 않는다(`End` 계단 무시). 후보는 우선순위 → `CanTouch = true` 우선 → 전체 이름순으로 정렬한다. 관측된 파트:
  - `Workspace.Minefield.Build.WinPart` — 20.86 × 10.33 × 27.28 studs, `CanTouch = true`.
  - `Workspace.GumballMachine.Build.Generated.EndColumn.WinPart` — 3 × 3 × 3 studs; 템플릿 `Workspace.GumballMachine.RoomScript.EndColumn.WinPart`는 제외.
  - `Workspace.RedBallTemple.Build.WinPart` — 62 × 22 × 54 studs, `CanTouch = true`, `CanCollide = false`.
  - `Workspace.FruityBeatBlockStudio.Build.Ending.WinPart` — 100 × 52 × 49.5 studs.
  - `Workspace.WhoKilledYouObby.Build.Ending.WinPart` — 79 × 14 × 57 studs.
  - `Workspace.TeapotDodgeball.Build.Finish` — 11 × 10.8 × 12 studs, `CanTouch = true` (이 층에는 `WinPart`가 없어 v1.4.0 탐색은 0개를 반환하고 `no_win_part`를 알렸다).
  - `Workspace.InfectedRacing.Build.WINTHEGAME` — 90.8 × 26 × 1.6 studs, 투명 (여기서도 v1.4.0 탐색은 0개를 반환했다).
  - `SnowySlope` 층에서도 실제 `WinPart`가 관측됨(로그만).
- 순서(`completeRound`):
  1. 가드: 이미 실행 중이면 `busy`, 캐릭터가 없거나 `Health <= 0`이면 `no_character`, `Spectators` 태그가 있으면 `spectating`, `CurrentRoom`이 Instance가 아니면 `no_round`, 목표 파트가 없으면 `no_win_part`.
  2. `RE.PlayerWonUI.OnClientEvent`(pcall)를 연결해 완료 신호를 잡는다.
  3. 각 목표 파트마다 `HumanoidRootPart.CFrame = CFrame.new(winPart.Position) * originalRotation`으로 옮기고, Fly 중이면 `flyPosition`을 함께 맞춘 뒤 `firetouchinterest(root, winPart, true)`를 호출한다. 20 × 0.05초(1초) 동안 신호를 확인하고 `firetouchinterest(root, winPart, false)`를 호출한다.
  4. 신호가 오거나 파트가 제거되면 성공 — `lastWinPart`에 파트 전체 경로를 기록하고 `Round complete triggered` 알림을 띄운다.
  5. 어느 파트도 터치가 받아들여지지 않으면 원래 CFrame(속도 0)과 `flyPosition`으로 복원하고 `Could not complete this round (no goal part touch accepted)`를 알린다.
- 버튼은 이동을 시작한 뒤 바로 반환하며 결과는 알림, `Status().completingRound`, `Status().lastRoundComplete`, `Status().lastWinPart`로 보고한다.
- 라이브 관찰 상태(v1.4.0): WinPart 탐색과 터치 흐름은 `RedBallTemple`, `FruityBeatBlockStudio`, `WhoKilledYouObby`에서 실행해 봤다. 캐릭터가 WinPart로 이동했고 로컬 `Touched` 이벤트도 캐릭터 파트들로 발화했지만(`WhoKilledYouObby` 13회), 그 실행들에서는 `PlayerWonUI` 완료 신호가 오지 않았다 — 당시 캐릭터가 층과 떨어진 로비에 서 있었다. 따라서 목표 층 안에서의 완료는 아직 확인되지 않았고, 라운드 안에 서 있는 상태에서 수동 테스트가 필요하다.

### 키바인드, UI, 정리, API

- 창: `Rayfield:CreateWindow({ name = "Regretevator Toolkit", subtitle = "by 0xKun1", sidebarLayout = true })`, 탭 `Movement`(Speed, Jump, Fly, Noclip, Infinite Jump), `Visuals`(Fullbright, Overlay), `Coins`(Coins), `Rounds`(Round Complete). 0xKun1 UI 라이브러리는 파일에 내장(오프라인, 원격 loadstring 없음).
- 키바인드: 모든 기능에 `CreateKeybind`(`Collect All Coins Key` 포함) — 기본값은 전부 `Enum.KeyCode.Unknown`(None). 각 콜백은 0.2초 디바운스(`KEY_DEBOUNCE = 0.2`)로 감쌌다. 토글 키바인드는 기능을 토글하고 해당 토글 UI를 동기화하며, Collect All Coins와 Round Complete 키바인드는 버튼과 같은 핸들러를 호출한다. 창 표시/숨김 키는 라이브러리 기본 `K`(Settings → General → Toggle Keybind).
- 토글 동기화: 스크립트 쪽 setter는 `toggle:Set(enabled, true)`로 토글을 동기화하고, Restore는 슬라이더도 콜백 없이 되돌린다.
- 중복 실행 가드: `getgenv().__RegretevatorToolkit` — 이전 인스턴스가 있으면 먼저 그 `Cleanup()`을 실행한다.
- `Cleanup()`은 모든 연결을 끊고, Fly를 멈추고, Noclip으로 바꾼 모든 파트의 원래 `CanCollide`를 복원하고, 오버레이를 제거하고, Lighting을 복원하고, `PlatformStand = false`, `WalkSpeed = 16`, `UseJumpPower = true`, `JumpPower = 15`, `JumpHeight = 7.2`로 되돌리고, `Window:Unload()`로 창을 내린 뒤 전역을 지운다.
- `getgenv().__RegretevatorToolkit`: `Version`(`1.5.0`), `State`, `Cleanup`, `SetSpeedEnabled`, `SetSpeedValue`, `RestoreSpeed`, `SetJumpEnabled`, `SetJumpValue`, `RestoreJump`, `SetFlyEnabled`, `SetFlySpeed`, `SetNoclipEnabled`, `SetInfiniteJumpEnabled`, `SetFullbrightEnabled`, `SetOverlayEnabled`, `CollectAllCoins`, `CompleteRound`, `Status`.
- `Status()` 필드: `speedEnabled`, `speedValue`, `jumpEnabled`, `jumpValue`, `flyEnabled`, `flySpeed`, `noclipEnabled`, `infiniteJump`, `fullbrightEnabled`, `overlayEnabled`, `overlayParent`, `overlayPosition`, `overlayText`(players, alive, timer, spectators), `collectingCoins`, `lastCoinCollected`, `lastCoinTotal`, `lastCoinSkipped`, `coinCount`, `completingRound`, `lastWinPart`, `lastRoundComplete`, `winPartCount`, `spaceHeld`, `lightingBrightness`, `lightingClockTime`, `walkSpeed`, `jumpPower`, `useJumpPower`, `platformStand`, `humanoidState`, `position`, `cameraLook`, `rootLook`, `noclipParts`, `uiToggles`(speed, jump, fly, noclip, infiniteJump, fullbright, overlay).
- 검증 메모: 임베드 전 스텁 기준 `check-script` 오류 0 / 경고 0; v1.5.0은 Real에서 콘솔 오류/경고 없이 로드됨. 실제 목표 층에서의 `Round Complete` 완료와 새 코인 대기/건너뛰기 루프는 라운드 층에서 수동 확인이 필요하다.

## 요구사항

- Real executor (`getgenv`, `firetouchinterest`, `gethui`, 스크립트 실행용 `loadstring` / `loadfile`; 내장 0xKun1 UI는 실행기의 파일시스템/입력 전역 사용)
- 0xKun1 UI — 단일 파일에 내장(오프라인, 원격 라이브러리 로드 없음)
- 재입장 복원은 사용하지 않음(`queue_on_teleport` 불필요)
