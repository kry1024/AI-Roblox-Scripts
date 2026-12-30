[← AI Roblox Scripts](README.md) · [English](../regretevator-movement-toolkit.md)

# regretevator-movement-toolkit

Regretevator([Elevator Simulator])용 단일 파일 Luau 스크립트. 0xKun1 UI(오프라인 내장 Rayfield Gen2 포크), Real executor에서 라이브 검증. 개발자: 0xKun1

- `regretevator-movement-toolkit.luau` — 4,114줄 / 947,228 B (v1.0.0)
- 대상 place: Regretevator [Elevator Simulator] `4972273297` (placeVersion `8731`)
- 안티치트: 없음 — `dump-anticheat-hooks`에서 DataModel 메타메서드(`__index` / `__namecall` / `__newindex`)가 모두 순수 C 클로저이고 주입된 프레임 리스너가 0개였다. 864개 스크립트 인덱스 스캔에서도 킥이나 속도 강제 코드가 없었다. 서버 측 Osmium 효과 시스템이 `Humanoid.WalkSpeed`를 덮어쓸 수 있어, 켜져 있는 Speed / Jump Power 오버라이드는 매 Heartbeat 다시 적용한다.

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/regretevator-movement-toolkit.luau"))()
```

## 기능

| 탭 / 섹션 | 내용 |
|---|---|
| Movement → Speed | Speed Override 토글 · Speed 슬라이더 16–500 studs/s(기본 16, 드래그하면 오버라이드 켜짐) · Restore Speed 버튼(16 복원 + 오버라이드 끔). 매 Heartbeat `WalkSpeed` 재적용. |
| Movement → Jump | Jump Power Override 토글 · Jump Power 슬라이더 15–500(기본 15, 드래그하면 오버라이드 켜짐) · Restore Jump Power 버튼(15 복원 + 오버라이드 끔, `JumpHeight` 7.2, `UseJumpPower = true`). `UseJumpPower = true`를 강제하고 매 Heartbeat `JumpPower` 재적용. |
| Movement → Fly | Fly 토글 · Fly Speed 슬라이더 10–500 studs/s(기본 64). WASD는 카메라 기준 이동, Space 상승, Left Ctrl 또는 C 하강. 비행 중 캐릭터가 카메라 방향(위아래 피치 포함)을 바라보며, 비행이 다른 플레이어에게도 복제된다. |
| Movement → Noclip | Noclip 토글. 캐릭터의 모든 파트 `CanCollide`를 끈다. 끄면 각 파트의 원래 값으로 복원한다. |
| Movement → Infinite Jump | Infinite Jump 토글. Space를 누를 때마다(게임패드/터치의 `JumpRequest` 포함) 공중에서도 점프가 발동해, Space를 연타하거나 누르고 있으면 계속 상승한다. |
| 키바인드 (전 기능) | 모든 기능에 전용 키바인드 컨트롤이 있다: 기본값 Speed `H` · Jump Power `B` · Fly `F` · Noclip `N` · Infinite Jump `J`, GUI에서 변경 가능. 키마다 0.2초 디바운스. |

## 동작 원리

### 게임 구조

- PlaceId `4972273297`, placeVersion `8731`. 게임 이름: `Regretevator [Elevator Simulator]`.
- LocalPlayer 캐릭터는 R6. 측정된 기본값: `Humanoid.WalkSpeed = 16`, `Humanoid.JumpPower = 15`, `Humanoid.JumpHeight = 7.2`, `Humanoid.UseJumpPower = true`, `Workspace.Gravity = 45`.
- 안티치트: `dump-anticheat-hooks`(`scanConnections: true`)에서 DataModel 메타메서드(`__index` / `__namecall` / `__newindex`)가 순수 C 클로저이고 주입된 프레임 리스너는 0개였다. 864개 스크립트 인덱스 스캔에서 `:Kick(` 호출이나 속도 강제 코드는 없었다. 리모트를 발사하거나 차단하지 않으며, 스크립트는 Humanoid 값과 루트 CFrame만 쓴다.
- 서버 측 효과 참고: 게임의 Osmium 효과 시스템이 이모트/부스트 이벤트에서 `Humanoid.WalkSpeed`를 덮어쓸 수 있다. 오버라이드가 켜져 있으면 Heartbeat 재적용이 다음 프레임에 슬라이더 값으로 되돌린다.
- 입력 참고: 이 게임에서는 Space 키를 눌러도 `UserInputService.JumpRequest`가 발화하지 않는다(로비·백룸 라이브 테스트 모두 0회). 게임 자체도 `CosmeticHandler.Emotes`와 `InputTypeHandler`에서만 `JumpRequest`를 사용한다. 그래서 Infinite Jump는 `UserInputService.InputBegan`(`KeyCode.Space`, `gameProcessed == false`)도 함께 듣는다.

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
- 라이브 검증: 비행 중 `PlatformStand = true`; 루트 LookVector와 카메라 LookVector의 내적 ≈ 1.0(피치 포함); 0.5초간 호버링 드리프트 0.0016 studs; W 입력 시 카메라 LookVector 방향으로 이동; Space 상승, C 하강; `F` 키바인드로 Fly를 끄면 토글 UI도 동기화됨. 공중에서 Fly를 끈 뒤 게임 자체의 관전/리스폰 흐름으로 캐릭터가 로비로 돌아왔다.

### Noclip

- 켜져 있는 동안 매 `Stepped`가 캐릭터의 `BasePart`마다 `CanCollide = false`로 설정하고, 처음 바꿀 때 원래 값을 저장한다. 끄면 저장된 값을 복원하고 맵을 비운다.
- 라이브 검증: 켜면 파트 13개가 `CanCollide = false`; 끄면 `Head`, `HumanoidRootPart`, `Torso`가 `true`로 복원되고(팔다리는 원래부터 `false`) `noclipParts`가 0으로 돌아왔다.

### Infinite Jump

- `triggerInfiniteJump()`는 `UserInputService.JumpRequest`와 Space 키의 `UserInputService.InputBegan`(키보드, gameProcessed 아님)에서 실행된다. Fly가 켜져 있거나 캐릭터가 죽었으면 일찍 반환하고, 아니면 `SetStateEnabled(Jumping, true)` 후 `ChangeState(Jumping)`을 호출한다.
- 라이브 검증: Infinite Jump를 켠 상태에서 Space 입력으로 지상 점프(상승 속도 ≈ +15.7)가 발생했고, 공중에서 Space를 누를 때마다 `Freefall`에서 `Jumping`으로 다시 들어가 상승 속도 ≈ +15.9가 재적용되며 5.37 → 7.89 → 9.28 studs로 상승했다.

### 키바인드, UI, 정리, API

- 창: `Rayfield:CreateWindow({ name = "Regretevator Toolkit", subtitle = "by 0xKun1", sidebarLayout = true })`에 `Movement` 탭 하나(Speed, Jump, Fly, Noclip, Infinite Jump 섹션). 0xKun1 UI 라이브러리는 파일에 내장(오프라인, 원격 loadstring 없음).
- 키바인드: 모든 기능에 `CreateKeybind` — 기본값 Speed `H`, Jump Power `B`, Fly `F`, Noclip `N`, Infinite Jump `J`. 라이브러리 키 콜백이 반복 발화할 수 있어 각 콜백을 0.2초 디바운스(`KEY_DEBOUNCE = 0.2`)로 감쌌다. 키바인드는 기능을 토글하고 해당 토글 UI를 동기화한다.
- 토글 동기화: 스크립트 쪽 setter는 `toggle:Set(enabled, true)`로 토글을 동기화하고, Restore는 슬라이더도 콜백 없이 되돌린다.
- 중복 실행 가드: `getgenv().__RegretevatorToolkit` — 이전 인스턴스가 있으면 먼저 그 `Cleanup()`을 실행한다.
- `Cleanup()`은 모든 연결을 끊고, Fly를 멈추고, Noclip으로 바꾼 모든 파트의 원래 `CanCollide`를 복원하고, `PlatformStand = false`, `WalkSpeed = 16`, `UseJumpPower = true`, `JumpPower = 15`, `JumpHeight = 7.2`로 되돌리고, `Window:Unload()`로 창을 내린 뒤 전역을 지운다. 라이브 리로드에서 이전 인스턴스의 `Cleanup()`이 오류 없이 실행되고 새 인스턴스가 깨끗하게 시작했다.
- `getgenv().__RegretevatorToolkit`: `Version`(`1.0.0`), `State`, `Cleanup`, `SetSpeedEnabled`, `SetSpeedValue`, `RestoreSpeed`, `SetJumpEnabled`, `SetJumpValue`, `RestoreJump`, `SetFlyEnabled`, `SetFlySpeed`, `SetNoclipEnabled`, `SetInfiniteJumpEnabled`, `Status`.
- `Status()` 필드: `speedEnabled`, `speedValue`, `jumpEnabled`, `jumpValue`, `flyEnabled`, `flySpeed`, `noclipEnabled`, `infiniteJump`, `walkSpeed`, `jumpPower`, `useJumpPower`, `platformStand`, `humanoidState`, `position`, `cameraLook`, `rootLook`, `noclipParts`, `uiToggles`.
- 검증 메모: 임베드 전 스텁 기준 `check-script` 오류 0 / 경고 0; 스크립트로 인한 콘솔 문제 0건(콘솔 문제 줄은 게임 자체의 `Packages is not a valid member of ReplicatedStorage` 런타임 오류 하나뿐).
- 키바인드 라이브 검증: `H`로 Speed 켜기/끄기, `B`로 Jump Power, `N`으로 Noclip(파트 13개), `J`로 Infinite Jump, `F`로 Fly 끄기 — 각각 GUI 토글이 동기화됐다.

## 요구사항

- Real executor (`getgenv`, 스크립트 실행용 `loadstring` / `loadfile`; 내장 0xKun1 UI는 실행기의 파일시스템/입력 전역 사용)
- 0xKun1 UI — 단일 파일에 내장(오프라인, 원격 라이브러리 로드 없음)
- 재입장 복원은 사용하지 않음(`queue_on_teleport` 불필요)
