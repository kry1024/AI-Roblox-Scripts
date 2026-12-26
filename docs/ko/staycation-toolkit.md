[← AI Roblox Scripts](README.md) · [English](../staycation-toolkit.md)

# staycation-toolkit

비밀 정착소(Secret Staycation)용 단일 파일 Luau 툴킷. 0xKun1 UI (내장, 오프라인) GUI, Real executor 에서 라이브 검증.

- `staycation-toolkit.luau` — 8,814줄 / 1,147,515 B (0xKun1 UI 라이브러리 내장; 로컬 git으로 푸시)
- 대상 place: Home `15240723287` · Hide and Seek `17866306278` · Juice Party `133333001204850`
- 모든 이동은 `Character:PivotTo` 와 게임 정식 리모트 호출로만 한다. `BodyGyro` / `BodyVelocity` 는 만들지 않는다 — 게임 안티치트의 1번 검사가 `HumanoidRootPart` / `Torso` 의 해당 인스턴스 존재 여부를 본다.

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/staycation-toolkit.luau"))()
```

## 기능

| 탭 | 내용 |
|---|---|
| 스킨 수집 | 현재 place 에 배치된 미수집 스킨을 순회하며 `FoundUncollectedSkin:InvokeServer(part)` 로 수집. 진행률·수집 후 원래 위치 복귀·미보유 스킨 강제 표시 옵션 |
| 플레이어 | 정식 `Push` 리모트 기반 날리기(방향·세기 조절), 관전(로컬 카메라), 플레이어 목록 |
| 이동 | 이동 속도 적용 토글(기본 OFF)·속도/점프력 조절, 비행(Fly) 토글, 노클립(Noclip) 토글, 언어 선택(한국어/English/中文/日本語), 기본값 복원 |
| 텔레포트 | Home·Hide and Seek(Store/Playground)·Juice Party·Toilet Boss·Small Farm·Dark Places, 이동 시 자동 재예약(`queue_on_teleport`) |
| 모드 자동화 | Hide and Seek(탐정일 때 히더 찾기)·Juice Party(적 생존자 사격) 포인트 수집, 리워드 자동 구매 |

## 동작 요약

### 스킨 수집

- `workspace.UncollectedSkins` 아래 BasePart 하나가 미수집 스킨. 서버가 캐릭터↔파트 거리를 검사하므로 10스터드 이내로 `PivotTo` 한 뒤 호출한다.
- `UserIDsToAllowCollect` 속성이 있는 파트는 지정 유저 전용이라 대상이 아니면 건너뛴다.
- 보유 여부는 `LocalPlayer.SkinCollections` 속성(`Length`, `[1..Length]`, `EquipedSkin`)으로 판정.
- 라운드 중간 합류(관전) 상태에서는 서버가 같은 자리에서도 호출을 nil 로 거부한다. 라운드가 끝나고 다음 라운드가 시작될 때까지 대기한 뒤 수집한다.

### 플레이어 날리기

- `ReplicatedStorage.CharacterSkins.Assets.Events.Push:FireServer(target, velocityNumber, directionVector3)`.
- 서버는 두 Torso 거리 20스터드 이내일 때만 통과시키므로, 호출 직전 대상 6스터드 옆으로 `PivotTo` 해서 거리 조건을 맞춘다.
- `velocityNumber` 는 55 고정, 방향 벡터는 서버가 크기 검사 없이 전달하므로 단위벡터 × power 로 강도를 조절한다.

### 텔레포트 경로

| 목적지 | 경로 |
|---|---|
| Hide and Seek | `HideAndSeekSystem.Events.Play:InvokeServer("Store" \| "Playground")` |
| Juice Party | `JuicePartySystem.Events.Play:InvokeServer(nil)` |
| Toilet Boss | `workspace.CookingPlaces.Wash.Toilet.Zone.Part` 안으로 `PivotTo` → 존 감지 → `CanBattle(FoodWeight>=6)` → 10초 뒤 |
| Small Farm | `workspace.Ventilation.GoTeleportZone` 안으로 `PivotTo` → 존 감지 → 4초 뒤 |
| Dark Places | `workspace["クーラーボックス"].入った判定` 안으로 `PivotTo` → 15초 뒤 |
| Home | `TeleportService:Teleport(PlaceIDs.Home)` — 클라이언트에서 직접 호출 |

### 이동 속도 · 점프력 · 비행

- 게임은 `Humanoid.WalkSpeed` 를 쓰지 않는다. `CharacterMovementHandler` 가 매 Heartbeat `PlatformStand=true` + 레그 앵커를 강제하므로, 이동 탭의 **'이동 속도 적용' 토글을 켰을 때만** `RenderStepped` 에서 `MoveDirection` 수평 방향으로 `Character:PivotTo` 를 누적하고 0.4초 창 실측 보정으로 목표 속도에 수렴시킨다. **기본값은 OFF** — 종전에는 로드 즉시 기본 속도 16으로 loop 가 돌며 게임 레그 컨트롤러와 싸워 이동감이 어색해졌고(2026-12-23 수정), 꺼 둔 상태에서는 게임 자연 이동(약 10 studs/s) 그대로다. 비행 종료 시에는 측정 창과 trim 을 초기화해 속도 보정이 비행 거리로 오염되지 않고, 루트 `Anchored` 중에는 PivotTo 하지 않는다.
- 점프력은 `SkinModule.JumpPower` 를 직접 수정하고, 슬라이더를 건드린 뒤(`jumpDirty`)에만 `CharacterAdded` 마다 재적용한다. 기본값 복원 버튼은 dirty 를 끄고 cleanup(언로드/재실행)은 13(게임 기본값)으로 되돌린다.
- 비행은 걷기와 같은 복제 경로만 쓴다(2026-12-23 v10, 관찰자 클라이언트 실측): 시작 시 핸들러 `CanMove=false` + `ControllableTrigger` 잠금(`SetControllableTrigger(false)` → `LockControllableTrigger()`)으로 게임 컨트롤러의 StandUp/발판 되돌리기를 막고, 매 프레임 카메라 기준 WASD + Space/LeftCtrl 방향으로 레그 타깃을 이동해 `LegBasePos` 동기화 + `BulkMoveHandler` 에 **레그베이스만** 등록하고 몸통 `AssemblyLinearVelocity` 를 같은 속도로 구동하며 `AlignOrientation` 으로 카메라 응시(RotateBody 미러)를 적용한다. 몸통/세그먼트를 직접 BulkMove/PivotTo 하면 로컬에만 보이고 다른 클라이언트에 복제되지 않으며(앵커든 언앵커든), 레그베이스만 등록하면 몸통은 소켓이 못 끌어올려 떨어지고, 속도만 주면 레그 타깃에 묶여 뜨지 않는다 — 세 가지가 함께여야 타인 화면에 통째로 보인다. 입력이 없으면 속도를 0으로 해 제자리 호버링한다. 종료 시 아래로 레이캐스트해 지면 위에 내려놓고 `CanMove`·트리거 잠금을 복원한다. GUI 언로드(`Window:Unload`) 시에도 cleanup 이 실행돼 속도 loop · 비행 · 연속 발사 반복이 정리된다.
- 노클립은 캐릭터 전 파츠의 `CanCollide=false` 를 매 Stepped 강제한다(게임/서버가 되돌리는 경우 대비). 시작 전 충돌 맵을 저장해 끄면 그대로 복원하고, 새 캐릭터가 스폰되면 켜진 상태로 자동 재적용한다. 비행과 함께 켜면 벽을 통과하며 날 수 있다(2026-12-23 라이브 검증: ON 시 충돌 0/29, OFF 시 저장 맵 복원, 콘솔 오류 없음).
- 언어는 이동 탭 하단 드롭다운(한국어/English/中文/日本語)에서 바꿀 수 있다. 한국어 원문 키 사전으로 GUI 이름·설명·알림을 번역하고, 선택은 `getgenv().__StaycationToolkitLang` 에 저장해 같은 세션의 다음 로드에도 유지한다. 변경 시 cleanup + GUI Unload 후 Workspace 파일로 재로드한다(재입장 큐는 한국어 원문 그대로 유지). Rayfield 기본 폰트(`rbxassetid://12187365364`)는 CJK 글리프가 없어 zh/ja에서는 `SourceHanSansSC/JP` 로 교체한다. 초기값은 저장값이 없으면 `LocalizationService.LocaleId` 로 결정한다(2026-12-24 라이브 검증: en/zh/ja/ko 화면 표시, 콘솔 오류 없음).

### 모드 자동화

- 포인트 지갑은 `LocalPlayer.PointData_<GameType>.Point` 속성.
- 리워드 구매는 `PlayerSystems.<GameType>System.Events.GetReward:InvokeServer(cost)`.
- Hide and Seek: 탐정일 때 히더 옆 +6 X 로 `PivotTo` → 0.26초 대기(서버 복제) → `FindHider:InvokeServer(Player)`.
- Juice Party: 적 생존자 옆 같은 높이 바닥으로 `PivotTo` → 0.42초 대기 → `ShootJuiceStrawHandler:GetShootPointOfStraw` 로 발사점 계산 → `ShotReplicationHandler:SendShot`.
- 라운드가 끝나면 서버가 다음 라운드를 자동 시작한다. Hide and Seek 는 개입 없이 진행되고, Juice Party 는 아래의 라운드 경계 처리가 필요하다.

### Juice Party 라운드 경계 · 재입장 복원

- 라운드 종료 시 참가자를 그대로 두면 클라이언트가 Home 으로 보내 툴킷이 언로드된다. AntiAFK 가 `LocalPlayer.Idled → TeleportToHome:InvokeServer()` 를 호출하고, GameEndMenu 의 `PlayAgain:InvokeServer()` 가 truthy 면 6초 뒤 다른 서버로 재배치된다.
- 대응 1 — `TeleportToHome` 의 `InvokeServer` 를 `__namecall` 훅에서 차단한다. 자동화 토글이 켜져 있을 때만 동작하고, 훅은 클라이언트 세션당 1회만 설치한다.
- 대응 2 — 라운드 종료(`IsGameEnded`) + 참여 중(`IsJoinedThisGame`)일 때만 라운드당 1회 `PlayAgain:InvokeServer()` 를 호출한다(첫 호출 nil → 재시도 true). 관전자(joined=No)는 누르지 않고 다음 라운드 시작 시 자동 합류를 기다린다.
- 대응 3 — `queue_on_teleport` 로 재입장 부트스트랩을 예약한다. 다음 서버에서 Workspace 의 `staycation-toolkit.luau` 를 `readfile` → `loadstring` → 실행 후 켜져 있던 토글을 복원한다. `Players.LocalPlayer` 와 `game:IsLoaded()` 를 기다린 뒤 실행하고, 큐는 소스가 바뀔 때만 `clear` + `queue` 로 1개만 유지한다. 복원 함수는 큐를 다시 채우지 않고 30초 정착 시간 뒤 워커가 재큐한다.

## 요구사항

- Real executor (`request`, `hookmetamethod`, `queue_on_teleport`, `readfile`, `getgenv` 사용)
- Rayfield Gen2 — `https://sirius.menu/gen2` 에서 로드 (3회 재시도; 모두 실패하면 GUI만 no-op 스텁으로 우회하고 자동화·재입장 복원·홈 방어는 계속 동작 — 2026-12-23)
- 재입장 복원을 쓰려면 `staycation-toolkit.luau` 를 Real Workspace(`Real/Workspace/staycation-toolkit.luau`)에 복사해 둔다
