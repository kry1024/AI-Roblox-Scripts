[← AI Roblox Scripts](README.md) · [English](../slap-battles-toolkit.md)

# slap-battles-toolkit

Slap Battles([🎄 크리스마스] 슬랩 배틀 👏)용 단일 파일 Luau 스크립트. 0xKun1 UI(오프라인 내장 Rayfield Gen2 포크), Real executor에서 라이브 검증. 개발자: 0xKun1

- `slap-battles-toolkit.luau` — 3,972줄 / 943,224 B (v1.0.1)
- 대상 place: Slap Battles `6403373529` (placeVersion `6119`)
- 안티치트: 클라이언트 DataModel 메타테이블 훅이나 주입된 프레임 리스너는 없음 — 네트워크 계층만 존재. `BACKEND.Lib.Network`가 모든 `_NETWORK` 리모트를 약 1초마다 랜덤 GUID로 회전시키고, 원래 이름으로 되돌리면 Boot와 `Player:Kick("Error Code 1337")`가 발생한다. `PlaySoundRemote` 미끼를 건드리면 즉시 강퇴(`Stop! No! Bad!`). `LegacyClient.Main` / `Antidream`이 WalkSpeed 20, JumpPower 50, Gravity 196.2를 리셋한다. 회피: 리모트를 이름으로 부르거나 발사하지 않고, Humanoid 값을 매 Heartbeat 다시 적용하고, Fly는 `HumanoidRootPart.CFrame`으로만 이동(BodyMover 인스턴스 없음).

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/slap-battles-toolkit.luau"))()
```

## 기능

| 탭 / 섹션 | 내용 |
|---|---|
| Movement → Speed | Speed Override 토글 · Walk Speed 슬라이더 20–200 studs/s(기본 60). 매 Heartbeat WalkSpeed 재적용. |
| Movement → Jump Power | Jump Power Override 토글 · Jump Power 슬라이더 50–250(기본 120, 간격 5). `UseJumpPower = true` 강제 후 매 Heartbeat JumpPower 재적용. |
| Movement → Fly | Fly 토글 · Fly Speed 슬라이더 10–200 studs/s(기본 60). WASD는 카메라 기준 이동, Space 상승, Left Ctrl 하강. 비행 중 캐릭터가 카메라 방향(좌우 + 위아래 피치)을 바라본다. |

## 동작 원리

### 게임 구조

- PlaceId `6403373529`, universe `2380077519`, placeVersion `6119`. 게임 이름: `[🎄 크리스마스] 슬랩 배틀 👏`(Slap Battles).
- LocalPlayer 캐릭터는 R6. 측정된 기본값: `Humanoid.WalkSpeed = 20`, `Humanoid.JumpPower = 50`, `Humanoid.UseJumpPower = true`, `Humanoid.JumpHeight = 7.2`, `Workspace.Gravity = 196.2`.
- 세 기능 모두 리모트가 필요 없다. 스크립트는 Humanoid와 HumanoidRootPart 속성만 읽고 쓴다.

### Speed와 Jump Power

- Speed는 20–200으로 제한한다. 켜져 있는 동안 Heartbeat의 `writeSpeed`가 현재 값이 다를 때만 `Humanoid.WalkSpeed = speedValue`를 쓴다. 끄면 20으로 복원한다.
- Jump Power는 50–250으로 제한한다. `writeJump`가 `UseJumpPower = true`를 강제하고 `JumpPower`를 쓴다. 끄면 `UseJumpPower = true`와 함께 50으로 복원한다.
- 게임의 `LegacyClient.Main` / `Antidream`이 이 값을 리셋하지만, Heartbeat 재적용이 다음 프레임에 이긴다(라이브 측정: 20 / 50 / `UseJumpPower = false`로 리셋된 뒤 0.5초 내 재적용).
- 리스폰: `CharacterAdded`가 `WaitForChild("Humanoid")`와 `WaitForChild("HumanoidRootPart")` 후 다시 바인딩한다. 켜져 있던 Speed/Jump 값을 새 Humanoid에 적용하고 `Died`를 다시 연결한다. Fly는 사망 / 캐릭터 변경 시 꺼지고 UI 토글도 따라간다.
- 라이브 검증: 75 / 140 설정 → 적용. 수동으로 20 / 50 / `UseJumpPower = false` 리셋 → 0.5초 내 75 / 140 / `true` 재적용, 2초 유지. 해제 → 20 / 50. 90 / 160으로 리스폰 테스트: 새 캐릭터에서 90 / 160 / `UseJumpPower = true` 확인. 해제 → 즉시 20 / 50, 1초 후에도 유지, hp 100.

### Fly

- 켤 때: 이전 `PlatformStand` 값을 저장하고 `Humanoid.PlatformStand = true` 설정, `HumanoidRootPart.CFrame` 캐시, `AssemblyLinearVelocity` / `AssemblyAngularVelocity`를 0으로 만들고 `RenderStepped`를 연결한다.
- 매 프레임: `Workspace.CurrentCamera.CFrame`(`LookVector` / `RightVector` / `Rotation`)와 `UserInputService:IsKeyDown`으로 W / S / A / D(카메라 기준), Space(+Y), Left Ctrl(−Y)를 읽는다. 방향을 정규화하고 `flySpeed * min(deltaTime, 0.1)`만큼 이동한다. 루트는 `CFrame.new(position) * camera.CFrame.Rotation`으로 설정하므로 위치와 시선 방향이 매 프레임 카메라를 따라간다 — 1인칭이나 쉬프트락 없이도 좌우 yaw와 위아래 pitch가 모두 반영된다. 속도는 0으로 유지하며 `BodyVelocity` / `BodyGyro` / `LinearVelocity` 인스턴스는 만들지 않는다.
- 시야 범위: 루트 파트는 클라이언트 소유이므로 `CFrame`(위치와 회전)이 서버와 다른 플레이어에게 복제된다. Fly는 자기 화면에만 보이는 연출이 아니다.
- 끌 때: RenderStepped 루프를 끊고 저장해 둔 `PlatformStand`를 복원하며 속도를 0으로 만든다. 사망이나 캐릭터 변경 시에는 이전 상태를 강제하지 않고 중지한다.
- 시선 방향 라이브 검증: Fly 중 실제 카메라가 아래로 기울어진 상태(`LookVector.Y = -0.3942`)에서 `root.CFrame.LookVector`가 `camera.CFrame.LookVector`와 내적 1.000000, 피치/yaw 차 0.000°로 일치했다. 카메라를 위쪽 +30° / 좌우 40°로 고정한 테스트에서는 `rootLook`이 `(-0.5567, 0.5000, -0.6634)` — 내적 1.000000, 피치/yaw 차 0.000°, `PlatformStand = true`, hp 100이었다.
- 네이티브 입력(`isrbxactive() = true`)으로 라이브 검증: Fly 60 studs/s 상태에서 W + Space를 1초간 누름 → `(-1281.29, 324.77, 1.30)`에서 `(-1230.79, 358.28, -4.59)`로 이동. 수평 50.83 studs, 수직 +33.51 studs. `lookDot = 1.000000`(피치/yaw 차 0.000°). Fly 중 `PlatformStand = true`, 해제 후 `false`, hp 100, 해제 후 WalkSpeed 20 / JumpPower 50. Fly 루프가 켜진 상태에서 `profile-frames`는 60 FPS(평균 16.66 ms, 최악 23.03 ms, 3초간 slow frame 0)를 기록했다.

### UI, 정리, API

- 창: `Rayfield:CreateWindow({ name = "Slap Battles Toolkit", subtitle = "by 0xKun1", sidebarLayout = true })`에 `Movement` 탭 하나. 0xKun1 UI 라이브러리는 파일에 내장(오프라인, 원격 loadstring 없음). 창 생성 전에 `getgenv().KUN1_ANALYTICS = false`를 설정한다.
- 중복 실행 가드: `getgenv().__SlapBattlesToolkit` — 이전 인스턴스가 있으면 먼저 그 `Cleanup()`을 실행한다.
- `Cleanup()`은 Heartbeat / CharacterAdded / Died 연결을 끊고 Fly를 멈추며 WalkSpeed 20 / `UseJumpPower = true` / JumpPower 50으로 복원하고 `Window:Unload()`로 창을 내린 뒤 전역을 지운다. 라이브 검증: WalkSpeed 70 상태에서 Cleanup → 20, 전역 nil, `state.alive` false.
- `getgenv().__SlapBattlesToolkit`: `Version`(`1.0.1`), `State`, `Cleanup`, `SetSpeedEnabled`, `SetWalkSpeed`, `SetJumpEnabled`, `SetJumpPower`, `SetFlyEnabled`, `SetFlySpeed`. API setter는 콜백을 발동하지 않고 해당 토글/슬라이더를 동기화한다(`Set(value, true)`).
- `State` 필드: `alive`, `speedEnabled`, `speedValue`(60), `jumpEnabled`, `jumpValue`(120), `flyEnabled`, `flySpeed`(60), 내부용 `flyPrevPlatformStand`, `flyCFrame`.
- 검증 메모: `check-script` 오류 0 / 경고 0, 로드 이후 콘솔 문제 0건. 여러 번의 리스폰, 모드 토글, `Cleanup` → 재로드 사이클 동안 킥 없이 로드 상태를 유지했다.

## 요구사항

- Real executor (`getgenv` 사용, 내장 0xKun1 UI는 실행기의 파일시스템/입력 전역 사용)
- 0xKun1 UI — 단일 파일에 내장(오프라인, 원격 라이브러리 로드 없음)
- 재입장 복원은 사용하지 않음(`queue_on_teleport` 불필요)
