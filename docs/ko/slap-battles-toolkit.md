[← AI Roblox Scripts](README.md) · [English](../slap-battles-toolkit.md)

# slap-battles-toolkit

Slap Battles([🎄 크리스마스] 슬랩 배틀 👏)용 단일 파일 Luau 스크립트. 0xKun1 UI(오프라인 내장 Rayfield Gen2 포크), Real executor에서 라이브 검증. 개발자: 0xKun1

- `slap-battles-toolkit.luau` — 4,397줄 / 957,520 B (v1.0.4)
- 대상 place: Slap Battles `6403373529` (placeVersion `6119`)
- 안티치트: 클라이언트 DataModel 메타테이블 훅이나 주입된 프레임 리스너는 없음 — 네트워크 계층만 존재. `BACKEND.Lib.Network`가 모든 `_NETWORK` 리모트를 약 1초마다 랜덤 GUID로 회전시키고, 원래 이름으로 되돌리면 Boot와 `Player:Kick("Error Code 1337")`가 발생한다. `PlaySoundRemote` 미끼를 건드리면 즉시 강퇴(`Stop! No! Bad!`). `LegacyClient.Main` / `Antidream`이 WalkSpeed 20, JumpPower 50, Gravity 196.2를 리셋한다. 회피: 리모트를 이름으로 부르거나 발사하지 않고, Humanoid 값을 매 Heartbeat 다시 적용하고, Fly는 `HumanoidRootPart.CFrame`으로만 이동(BodyMover 인스턴스 없음)하며, 보호 기능의 상태 복구는 캐릭터 로컬에서만 수행한다.

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/slap-battles-toolkit.luau"))()
```

## 기능

| 탭 / 섹션 | 내용 |
|---|---|
| Movement → Speed | Speed Override 토글 · Walk Speed 슬라이더 20–200 studs/s(기본 60). 매 Heartbeat WalkSpeed 재적용. |
| Movement → Jump Power | Jump Power Override 토글 · Jump Power 슬라이더 50–250(기본 120, 간격 5). `UseJumpPower = true` 강제 후 매 Heartbeat JumpPower 재적용. |
| Movement → Fly | Fly 토글 · Fly Speed 슬라이더 10–200 studs/s(기본 60). WASD는 카메라 기준 이동, Space 상승, Left Ctrl 하강. 비행 중 캐릭터가 화면 중앙을 유지하며 카메라 방향(좌우 + 위아래 피치)을 바라본다. |
| Protection → Anti-Ragdoll | 기본 켜짐. `Ragdolled` 취소, `ignore_ragdolled` 설정, `PlatformStand` 해제, `AutoRotate`·`Running` 복구, R6 관절 재활성화, BallSocketConstraint 비활성화, 모든 넉백 힘(BodyVelocity, BodyAngularVelocity, LinearVelocity, AngularVelocity, VectorForce, Torque, BodyForce, BodyThrust, BodyGyro, BodyPosition, AlignPosition, AlignOrientation, LineForce) 무력화, `Massless` 해제, 외부 직접 속도 발사 제한. |
| Protection → Anti-Stun | 기본 켜짐. 느려진 `WalkSpeed` / `JumpPower`를 현재 목표치(기본 20 / 50)로 복구, `UseJumpPower` 강제, 구속 속성 해제, 캐릭터 파트 앵커 해제, `TemporaryStun` 제거. |
| Protection → Anti-Death | 기본 켜짐. 체력이 0이 되는 즉시 `Health`를 `MaxHealth`로 복구(HealthChanged, Died, Heartbeat 복구). |

## 동작 원리

### 게임 구조

- PlaceId `6403373529`, universe `2380077519`, placeVersion `6119`. 게임 이름: `[🎄 크리스마스] 슬랩 배틀 👏`(Slap Battles).
- LocalPlayer 캐릭터는 R6. 측정된 기본값: `Humanoid.WalkSpeed = 20`, `Humanoid.JumpPower = 50`, `Humanoid.UseJumpPower = true`, `Humanoid.JumpHeight = 7.2`, `Workspace.Gravity = 196.2`, `MaxHealth = 100`.
- 어떤 기능도 리모트가 필요 없다. 스크립트는 Humanoid, HumanoidRootPart, 캐릭터 속성/인스턴스 상태만 읽고 쓴다.
- 피격 판정은 공격자 클라이언트 측에서 이뤄진다. 글러브 도구 스크립트가 로컬에서 `GloveCommonClient.IsHitValid` / `TargetHasIFrames`를 검사하고 서버가 데미지·래그돌·스턴을 적용한다. 피격자 로컬 상태로는 그 검증이나 서버 결과를 바꿀 수 없으므로 "아예 안 맞게" 하는 것은 클라이언트에서 불가능하며, v1.0.4는 효과가 들어온 뒤 로컬 캐릭터 상태를 복구하고 넉백/발사를 차단하는 방식이다.

### Speed와 Jump Power

- Speed는 20–200으로 제한한다. 켜져 있는 동안 Heartbeat의 `writeSpeed`가 현재 값이 다를 때만 `Humanoid.WalkSpeed = speedValue`를 쓴다. 끄면 20으로 복원한다.
- Jump Power는 50–250으로 제한한다. `writeJump`가 `UseJumpPower = true`를 강제하고 `JumpPower`를 쓴다. 끄면 `UseJumpPower = true`와 함께 50으로 복원한다.
- 게임의 `LegacyClient.Main` / `Antidream`이 이 값을 리셋하지만, Heartbeat 재적용이 다음 프레임에 이긴다(라이브 측정: 20 / 50 / `UseJumpPower = false`로 리셋된 뒤 0.5초 내 재적용).
- 리스폰: `CharacterAdded`가 `WaitForChild("Humanoid")`와 `WaitForChild("HumanoidRootPart")` 후 다시 바인딩한다. 켜져 있던 Speed/Jump 값을 새 Humanoid에 적용하고 `Died`를 다시 연결한다. Fly는 사망 / 캐릭터 변경 시 꺼지고 UI 토글도 따라간다.
- 라이브 검증: 75 / 140 설정 → 적용. 수동으로 20 / 50 / `UseJumpPower = false` 리셋 → 0.5초 내 75 / 140 / `true` 재적용, 2초 유지. 해제 → 20 / 50. 90 / 160으로 리스폰 테스트: 새 캐릭터에서 90 / 160 / `UseJumpPower = true` 확인. 해제 → 즉시 20 / 50, 1초 후에도 유지, hp 100.

### Fly

- 켤 때: 이전 `PlatformStand` 값을 저장하고 `Humanoid.PlatformStand = true` 설정, `HumanoidRootPart.CFrame` 캐시, `AssemblyLinearVelocity` / `AssemblyAngularVelocity`를 0으로 만들고, 렌더 스텝 콜백 두 개를 바인딩한다: 이동용 `RunService:BindToRenderStep("SlapBattlesToolkitFly", Enum.RenderPriority.Camera.Value - 1, flyStep)`, 회전용 `RunService:BindToRenderStep("SlapBattlesToolkitFlyFace", Enum.RenderPriority.Camera.Value + 1, flyFaceStep)`.
- 이동(`flyStep`, 우선순위 `Camera − 1`, 기본 카메라 갱신 전): 카메라 CFrame과 `UserInputService:IsKeyDown`으로 W / S / A / D(카메라 기준), Space(+Y), Left Ctrl(−Y)를 읽는다. 방향을 정규화하고 `flySpeed * min(deltaTime, 0.1)`만큼 이동한다. 루트를 카메라 갱신 전에 `CFrame.new(position) * camera.CFrame.Rotation`으로 설정하므로, 카메라가 같은 프레임에 새 위치를 비추고 캐릭터가 이동 중에도 화면 중앙에 머문다. 속도는 0으로 유지하며 `BodyVelocity` / `BodyGyro` / `LinearVelocity` 인스턴스는 만들지 않는다.
- 회전(`flyFaceStep`, 우선순위 `Camera + 1`, 카메라 갱신 후): 새 카메라 CFrame으로 `CFrame.new(current.Position) * camera.CFrame.Rotation`을 다시 적용한다. 그래서 위치는 `flyStep`이 정한 값을 유지하면서 시선 방향이 같은 프레임의 좌우 yaw와 위아래 pitch를 따라간다 — 1인칭이나 쉬프트락이 필요 없다.
- 시야 범위: 루트 파트는 클라이언트 소유이므로 `CFrame`(위치와 회전)이 서버와 다른 플레이어에게 복제된다. Fly는 자기 화면에만 보이는 연출이 아니다.
- 끌 때: `unbindFly()`가 `SlapBattlesToolkitFly`와 `SlapBattlesToolkitFlyFace`를 모두 해제하고, 저장해 둔 `PlatformStand`를 복원하며 속도를 0으로 만든다. 사망이나 캐릭터 변경 시에는 이전 상태를 강제하지 않고 중지한다.
- v1.0.2 중앙 고정 수정: v1.0.1은 Fly를 `RenderStepped`에서 돌렸는데, 이는 기본 카메라 갱신 뒤에 실행되므로 이동할 때마다 카메라가 이전 위치를 비춘 뒤에 루트를 옮겨 이동 방향으로 한 프레임만큼 화면이 치우쳤다(라이브 측정: Fly Speed 60에서 D 평균 x +173.84 px, A −176.34 px, S 평균 y +45.5 px). 이동(`Camera − 1`)과 회전(`Camera + 1`)을 분리해 모든 축의 치우침을 없앴다.
- 중앙 고정 라이브 검증(v1.0.2, Fly Speed 60, +150 studs 상승, 카메라 회전 고정): 정지 화면 오프셋 `(0.00, 205.04)`, 루트와 카메라 거리 5.82 studs. W / D / S / A 이동량 38.00 / 38.02 / 37.86 / 37.98 studs. 이동 중 수평 화면 이탈 최대 0.021 px, 수직 최대 4.19 px, 카메라 거리 5.82 studs 유지, `lookDot` 최소 1.000000. 시작 지점 복귀 오차 0.034 studs, 해제 후 `PlatformStand = false`, hp 100, WalkSpeed 20, JumpPower 50.
- 시선 방향 라이브 검증: 카메라를 매 프레임 강제로 움직인 상태(샘플 20개, 샘플당 평균 카메라 회전 10.97°)에서 `root.CFrame.LookVector`와 `camera.CFrame.LookVector`의 내적 평균 1.000000, 최소 1.000000, 최대 각도 차 0.028°. 이전 정적 확인: 카메라를 위쪽 +30° / 좌우 40°로 고정했을 때 `rootLook`은 `(-0.5567, 0.5000, -0.6634)` — 내적 1.000000, 피치/yaw 차 0.000°.
- 네이티브 입력(`isrbxactive() = true`) 라이브 검증: Fly 60 studs/s 상태에서 W + Space를 1초간 누름 → `(-1281.29, 324.77, 1.30)`에서 `(-1230.79, 358.28, -4.59)`로 이동. 수평 50.83 studs, 수직 +33.51 studs. `lookDot = 1.000000`. Fly 중 `PlatformStand = true`, 해제 후 `false`, hp 100, 해제 후 WalkSpeed 20 / JumpPower 50. Fly 콜백 두 개가 모두 켜진 상태에서 `profile-frames`는 60 FPS(평균 16.67 ms, 최악 21.97 ms, 3초간 slow frame 0, 창 포커스 유지)를 기록했다.

### Protection (v1.0.4)

- `applyProtection()`은 Heartbeat 연결에서 `writeSpeed` / `writeJump` 확인 뒤 실행되며, 토글 세 개가 모두 꺼져 있으면 즉시 반환한다. 세 토글 모두 로드 시 켜진 상태로 시작한다. 리모트를 발사하지 않고 로컬 캐릭터 상태만 바꾼다.
- 목표치: Anti-Stun은 `WalkSpeed` / `JumpPower`가 현재 목표치보다 낮을 때만 끌어올린다. 목표치는 Speed / Jump Override가 켜져 있으면 그 슬라이더 값, 아니면 기본값 20 / 50이다. 보호 기능이 더 강한 오버라이드 값을 낮추는 일은 없고, 오버라이드가 꺼져 있을 때는 같은 목표치가 게임이 건 감속도 되돌린다.
- Anti-Ragdoll:
  - 서버가 캐릭터의 `Ragdolled` `BoolValue`를 `true`로 만들면 `false`로 되돌린다.
  - 로컬 속성 `ignore_ragdolled = true`를 설정한다. 처음 쓸 때 원래 값을 기록하고(보통 없음), 게임의 `Ragdoll` LocalScript(doc 884)는 이 속성이 참이면 `Ragdolled` 변화 시의 `PlatformStand` 반복 루프를 건너뛴다. 속성은 토글 해제, 캐릭터 변경, Cleanup 시 원래 값으로 복원된다.
  - `Humanoid.AutoRotate = true`를 복구하고(비행 중에도), 비행 중이 아닐 때는 `PlatformStand = false`로 되돌리고 `Physics` 상태를 `ChangeState`로 `Running`으로 바꾼다.
  - 비활성화된 R6 `Motor6D` 관절(`RootJoint`, `Neck`, `Right Shoulder`, `Left Shoulder`, `Right Hip`, `Left Hip`)을 다시 켜고, `BallSocketConstraints_Client` / `BallSocketConstraints_Server` 폴더 안의 `BallSocketConstraint`를 비활성화한다.
  - `neutralizeForce(inst)`는 넉백 힘을 제거하지 않고 그 자리에서 무력화한다. `ForcesHandler.Get(character)`가 힘 인스턴스를 캐시하므로 제거하면 캐시된 `Parent` 재사용이 깨진다. `BodyVelocity` → `Velocity = Vector3.zero`, `MaxForce = Vector3.zero`; `BodyAngularVelocity` → `AngularVelocity = Vector3.zero`, `MaxTorque = Vector3.zero`; `LinearVelocity` → `Enabled = false`, `VectorVelocity = Vector3.zero`, `MaxForce = 0`(숫자 속성); `AngularVelocity` → `Enabled = false`, `AngularVelocity = Vector3.zero`, `MaxTorque = 0`(숫자 속성); `VectorForce` / `Torque` → `Enabled = false` 및 벡터 0; `BodyForce` / `BodyThrust` → `Force = Vector3.zero`; `BodyGyro` → `MaxTorque = Vector3.zero`; `BodyPosition` → `MaxForce = Vector3.zero`; `AlignPosition` / `AlignOrientation` / `LineForce` → `Enabled = false`. 표준 `KnockbackHandler`(`Forces.BodyVelocity` + `Forces.BodyAngularVelocity`를 HRP 바로 아래에 생성), 백엔드 `KnockbackHandler`(`Attachment` + `LinearVelocity` + `AngularVelocity`), Eggler 혀 클라이언트 경로(`BodyVelocity` + `BodyAngularVelocity`)를 모두 포함한다.
  - Heartbeat 스윕이 캐릭터의 모든 디센던트에서 `BodyMover` / `Constraint`를 찾아 무력화하고, 현재 캐릭터의 `DescendantAdded` 리스너가 힘이 부모에 붙는 즉시(다음 Heartbeat 전에) 무력화한다. 리스너는 캐릭터가 바뀔 때마다 다시 연결되고 `Cleanup`에서 끊는다.
  - `resetKnockbackMotion(root, ch)`는 `AssemblyLinearVelocity` / `AssemblyAngularVelocity`를 0으로 만들고 캐릭터 모든 `BasePart`의 `Massless`를 해제한다(`KnockbackHandler.DisableMass(true)`가 파트를 무질량으로 만든다). 힘이 무력화되거나 `Ragdolled`가 취소될 때 실행된다.
  - 직접 발사 감시 `clampExternalVelocity(root, hum)`는 Anti-Ragdoll이 켜져 있고 캐릭터가 살아 있으며 비행 중도 아니고 좌석에 앉아 있지 않을 때 `applyProtection` 끝에서 실행된다. `HumanoidRootPart.AssemblyLinearVelocity`를 읽어 수평 속도가 `(Speed Override 값 또는 20) + 20`을 초과하거나 상승 속도가 `(Jump Power Override 값 또는 50) + 20`을 초과하면 `AssemblyLinearVelocity`와 `AssemblyAngularVelocity`를 0으로 만들고 `State.knockbackBlocks`를 1 올린다. 하강 속도는 제한하지 않는다. Eggler 서버 슬랩(`Vector3.new(0, 50, 0) + look * 48`, 마스터 시 `67.5 + look * 60`)처럼 힘 인스턴스 없이 `AssemblyLinearVelocity`를 직접 대입하는 서버 경로를 막는다. 기본 한도는 수평 40 studs/s, 상승 70 studs/s로 일반 걷기(20)와 점프(초기 약 50)보다 높다.
- Anti-Stun:
  - 위와 같이 `WalkSpeed` / `JumpPower`를 끌어올리고 `UseJumpPower = true`를 강제한다.
  - 관측된 구속 속성 16개가 `true`일 때 `false`로 되돌린다: `Stunned`, `Grabbed`, `grabbed`, `isgrabbed`, `KrakenGrabbed`, `RojoLocked`, `JailLock`, `rooted`, `petrified`, `cannot_move`, `InIce`, `InOven`, `InLawnmower`, `IsBubbled`, `isEgg`, `stabbed`.
  - 캐릭터 안의 앵커된 `BasePart`를 앵커 해제하고 `TemporaryStun` 인스턴스(`Common.Functions.StunTarget`이 생성)를 제거한다.
- Anti-Death:
  - 현재 Humanoid의 `HealthChanged` 핸들러: Anti-Death가 켜져 있고 체력이 0 이하이면 핸들러 안에서 `Health = MaxHealth`(MaxHealth가 양수가 아니면 100)로 쓴다.
  - `Died` 핸들러: 체력이 아직 0 이하이면 같은 복구를 먼저 시도하고, 체력이 여전히 0 이하일 때만 Fly를 중지한다.
  - Heartbeat에서도 체력 0 이하 또는 NaN을 복구하고, `Health <= 0` 또는 상태 `Dead`이면 나머지 보호 작업을 건너뛴다.
- Fly와의 상호작용: Fly 중에도 Anti-Ragdoll은 `Ragdolled` 취소, `AutoRotate`·관절·넉백 복구를 수행하지만 `PlatformStand`와 Humanoid 상태는 Fly에 맡기고 `clampExternalVelocity`는 건너뛴다. Fly를 끄면 지상 상태로 정상 복귀한다.
- 라이브 검증 모의 피격(v1.0.3, placeVersion 6119): `Ragdolled = true`, `PlatformStand = true`, `AutoRotate = false`, `JumpPower = 0`, `WalkSpeed = 0`, HRP 앵커, 구속 속성 `Stunned` / `stabbed` / `cannot_move` / `rooted` / `petrified` = true, `TemporaryStun` IntValue, Motor6D 6개 전부 비활성화, `BallSocketConstraints_Client` 안의 `BallSocketConstraint`, HRP 아래 `Attachment` + `LinearVelocity` + `AngularVelocity`를 주입 → 0.25초 후: `Ragdolled = false`, `PlatformStand = false`, `AutoRotate = true`, `JumpPower = 50`, `WalkSpeed = 20`, HRP 앵커 해제, `TemporaryStun` 제거, Linear/AngularVelocity와 Attachment 제거, BallSocket 비활성화, 관절 6/6 활성화, 구속 속성 전부 false, 상태 `Running`, hp 100.
- 라이브 검증 모의 치명타(v1.0.3): `Health = 0` → `HealthChanged` 0 발생, 핸들러 안에서 체력 100 복구, `Died` 0회, 0.15초 후에도 같은 캐릭터 생존; `TakeDamage(999)` → 동일 결과(`Died` 0, 체력 100, 상태 `Running`, `PlatformStand = false`, WalkSpeed 20, JumpPower 50).
- 라이브 검증 토글 / 오버라이드(v1.0.3): Anti-Ragdoll 끄면 `ignore_ragdolled`가 `nil`로 복원, 켜면 `true`; Anti-Stun 끄면 `WalkSpeed 5`가 0.1초간 유지, 켜면 20 복구; Speed Override 60 → 0으로 강제해도 0.1초 내 60 복구, 끄면 20; Jump Override 120 → 0으로 강제해도 0.1초 내 120 복구, 끄면 50.
- 라이브 검증 Fly 상호작용(v1.0.3): Fly 중 `Ragdolled = true`, `JumpPower = 0`, `AutoRotate = false` 주입 → `Ragdolled = false`, `JumpPower = 50`, `AutoRotate = true`, `PlatformStand`는 `true` 유지, Fly 유지, 루트 위치 흔들림 0.01 studs; Space 0.5초 → +3.85 studs; Fly 끄기 → `PlatformStand = false`, `AutoRotate = true`, hp 100, WalkSpeed 20, JumpPower 50.
- 라이브 검증 보호 ON 상태 네이티브 이동(v1.0.3): W 0.65초 → 수평 12.87 studs 이동; Space 탭 → 7.27 studs 상승 후 착지; 상태 `Running`, hp 100, WalkSpeed 20, JumpPower 50.
- 라이브 검증 성능(v1.0.3): 보호 ON 60 FPS(4초간 평균 16.66 ms, slow frame 0) vs 보호 OFF 60 FPS(평균 16.67 ms, slow frame 0). 캐릭터 디센던트가 152개라 프레임당 스캔 비용은 무시할 수준이다.
- v1.0.4 원인: v1.0.3은 HRP의 `LinearVelocity` / `AngularVelocity`와 `Attachment`만 제거했다. 남은 날림은 v1.0.3이 다루지 않은 경로에서 발생했다: 표준 `KnockbackHandler`가 HRP 바로 아래에 `BodyVelocity` / `BodyAngularVelocity`(`Forces.BodyVelocity` / `Forces.BodyAngularVelocity`)를 생성하고, 백엔드 `KnockbackHandler`는 `Attachment` + `LinearVelocity` + `AngularVelocity`를 사용하며, Eggler 혀 클라이언트 경로는 `BodyVelocity` + `BodyAngularVelocity`를 만들고, Eggler 서버 슬랩은 힘 인스턴스 없이 `HumanoidRootPart.AssemblyLinearVelocity`를 직접 설정한다.
- v1.0.4 라이브 검증 넉백 무력화: 표준 `BodyVelocity` `(0, 250, 0)`(MaxForce 무한) → 0 studs 이동, `Velocity` / `MaxForce` 0; 표준 `BodyAngularVelocity` `(200, 300, 150)` → 0 이동, `AngularVelocity` / `MaxTorque` 0; Eggler 혀형 `BodyVelocity` `(48, 50, 0)` + 각속도 → 0 이동, 전부 0; 백엔드형 `Attachment` + `LinearVelocity` `(0, 300, 250)` + `AngularVelocity` `(150, 250, 100)` → 0 이동, `Enabled = false`, `MaxForce` / `MaxTorque` 0, 벡터 0. 모의 힘 제거 후: 잔여 힘 없음, `knockbackBlocks = 1`(직접 속도 테스트분), 속도 ~0, hp 100.
- v1.0.4 라이브 검증 직접 속도 감시: 보호 OFF에서 `AssemblyLinearVelocity = (100, 100, 0)`은 캐릭터를 발사했다(x +23.97, y +25.25, 상태 `Freefall`). 보호 ON에서 같은 대입 → `knockbackBlocks` +1, 0 studs 이동, 속도 0. 순수 하강 속도는 제한하지 않으며, 네이티브 W / S / Space와 Fly는 감시를 한 번도 발동시키지 않았다(아래 참조).
- v1.0.4 라이브 검증 리스폰 재바인딩: 맵 밖으로 떨어져 리스폰된 뒤 새 캐릭터의 `BodyVelocity`는 0 studs 이동 후 0으로 초기화됐고, `AssemblyLinearVelocity = (120, 90, -60)`은 0 studs 이동과 `knockbackBlocks` +1을 기록했다. `SetAntiRagdoll(false)` → 상태 false, `SetAntiRagdoll(true)` → 상태 true.
- v1.0.4 라이브 검증 보호 회귀: `Ragdolled = true`, `WalkSpeed = 8`, `JumpPower = 10`, `PlatformStand = true`, `Physics` 상태, 구속 속성 `Stunned` / `Grabbed` / `rooted` = true, `Torso` 앵커 주입 → 0.25초 후 `WalkSpeed = 20`, `JumpPower = 50`, `PlatformStand = false`, `Ragdolled = false`, `Torso.Anchored = false`, 구속 속성 전부 false, `ignore_ragdolled = true`, 상태 `Running`; `TakeDamage(999)` → `Health = 100`, 같은 캐릭터, 상태 `Running`. 리스폰 후 Heartbeat 복구도 확인: `WalkSpeed = 5` 강제 → 0.1초 내 20 복구.
- v1.0.4 라이브 검증 보호 ON 네이티브 이동 및 Fly: 모든 키를 뗀 상태에서 S 1.03초 유지 → 최대 수평 속도 20, `knockbackBlocks` +0(절벽으로 달려 떨어짐); Space 유지 → 최대 상승 속도 53.04(한도 70 미만)로 점프, `knockbackBlocks` +0, 상태 `Jumping` / `Freefall` / `Landed`; Fly 60 studs/s에서 W 0.53초 유지 → 32.12 studs 이동, 루트-카메라 시선 내적 0.995–1.000, `knockbackBlocks` +0, Fly 해제 후 `PlatformStand = false`.
- v1.0.4 라이브 검증 성능 및 콘솔: `profile-frames` 60 FPS(3초간 평균 16.66 ms, 최악 22.24 ms, slow frame 0), 콘솔 문제 0건, 에디터 diagnostics 0.
- 한계: 모두 클라이언트 측 복구다. 서버는 피격·데미지·래그돌·위치에 대해 여전히 권위를 가진다 — 서버가 직접 죽이거나, `CFrame`으로 강제 텔레포트하거나, `LoadCharacter`로 리스폰시키면 캐릭터가 이동·교체될 수 있으며 속도 감시는 서버가 설정한 위치 변경을 되돌리지 못한다. 검증 시점에 서버에 Error / Overkill / Stun 글러브를 낀 다른 플레이어가 없어 실제 피격은 관측하지 못했다. 모의 주입 및 힘 테스트는 로컬 복구·무력화 경로를 검증한 것이지 서버의 킬 판정까지 검증한 것은 아니다.

### UI, 정리, API

- 창: `Rayfield:CreateWindow({ name = "Slap Battles Toolkit", subtitle = "by 0xKun1", sidebarLayout = true })`에 `Movement` 탭과 `Protection` 탭. 0xKun1 UI 라이브러리는 파일에 내장(오프라인, 원격 loadstring 없음). 창 생성 전에 `getgenv().KUN1_ANALYTICS = false`를 설정한다.
- 중복 실행 가드: `getgenv().__SlapBattlesToolkit` — 이전 인스턴스가 있으면 먼저 그 `Cleanup()`을 실행한다.
- `Cleanup()`은 Heartbeat / CharacterAdded / HealthChanged / Died / DescendantAdded 연결을 끊고, Fly를 멈추고, 원래 `ignore_ragdolled` 속성을 복원하고, WalkSpeed 20 / `UseJumpPower = true` / JumpPower 50으로 복원하고, 보호 상태 플래그를 모두 끄고, `Window:Unload()`로 창을 내린 뒤 전역을 지운다. 라이브 검증(v1.0.3): Speed 60 / Jump 120 켠 상태 → Cleanup 후 WalkSpeed 20, JumpPower 50, `UseJumpPower = true`, `ignore_ragdolled = nil`, 전역 nil, 상태 플래그 전부 false.
- `getgenv().__SlapBattlesToolkit`: `Version`(`1.0.4`), `State`, `Cleanup`, `SetSpeedEnabled`, `SetWalkSpeed`, `SetJumpEnabled`, `SetJumpPower`, `SetFlyEnabled`, `SetFlySpeed`, `SetAntiRagdoll`, `SetAntiStun`, `SetAntiDeath`. API setter는 콜백을 발동하지 않고 해당 토글/슬라이더를 동기화한다(`Set(value, true)`).
- `State` 필드: `alive`, `speedEnabled`, `speedValue`(60), `jumpEnabled`, `jumpValue`(120), `flyEnabled`, `flySpeed`(60), `antiRagdoll`(true), `antiStun`(true), `antiDeath`(true), `knockbackBlocks`(0, 로드 후 차단한 직접 속도 발사 횟수), 내부용 `flyPrevPlatformStand`, `flyCFrame`.
- 검증 메모: `check-script` 오류 0 / 경고 0(내장 라이브러리가 `Rayfield` 전역 제공), v1.0.4 에디터 diagnostics 0; 콘솔 문제 0건; 힘 무력화, 직접 속도 차단, 리스폰, 모의 피격 / 치명타, 토글, Fly, `Cleanup` → 재로드 사이클 동안 킥 없이 로드 상태를 유지했다.

## 요구사항

- Real executor (`getgenv` 사용, 내장 0xKun1 UI는 실행기의 파일시스템/입력 전역 사용)
- 0xKun1 UI — 단일 파일에 내장(오프라인, 원격 라이브러리 로드 없음)
- 재입장 복원은 사용하지 않음(`queue_on_teleport` 불필요)
