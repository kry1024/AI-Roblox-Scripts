[← AI Roblox Scripts](../README.md)

# korean-murder-toolkit

한국 머더(Korean Murder)용 단일 파일 Luau 툴킷. Rayfield Gen2 GUI, Real executor 에서 라이브 검증.

- `korean-murder-toolkit.luau` — 1,907줄 / 56,627 B
- 대상 place: `5720801512` · placeVersion `13880` · universeId `2027832238`
- 무기 명중은 게임 정식 클라이언트와 같은 리모트 · 같은 페이로드로 보낸다. `WeaponConfigData` 라이브 값: `AntiCheatEnabled=false` · `EnforceMassKill=false` · `EnforceKnifeBudget=false` · `ClientFirstRevolver=true` · `ClientFirstKnife=true` · `ProjectileHitRadius=0`

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/korean-murder-toolkit.luau"))()
```

## 기능

| 탭 | 내용 |
|---|---|
| ESP | 역할 · 닉네임 표시, 로비 플레이어 제외, 트레이서, 박스 / 스켈레톤 / 하이라이트 동시 표시(각각 토글), 총기 ESP |
| 이동 | 이동 속도 슬라이더, 점프력 슬라이더, 비행(Fly) + 비행 속도 |
| 은신 | 투명(투명인간 퍽 발동), 갓모드, 코인 파밍(탐색 반경 · 파밍 중 투명/갓모드 자동 켜기) |
| 스킨 | 리볼버 · 나이프 보유 스킨 목록, 선택 스킨 장착 |
| 플레이어 | 날리기 — 역할이 붙은 플레이어 다중 선택, '전체 (All)', 한 번 / 계속 날리기 |
| 킬 | 자동 사격, 즉시 사격, 즉시 처형(다중 선택), 자동 처형 |

## 동작 요약

### ESP

- `Drawing` API(Square · Text · Line) + `Camera:WorldToViewportPoint`, 하이라이트는 `Highlight` 인스턴스(`DepthMode=AlwaysOnTop`).
- 박스 · 스켈레톤 · 하이라이트 · 트레이서 · 총기 ESP 는 각각 독립 토글이라 동시에 켜서 겹칠 수 있다.
- 내 역할은 `LocalPlayer.PlayerGui:GetAttribute("LiveRole")`, 남의 역할은 게임이 복제하지 않는다. `Backpack` / `Character` 의 Tool 로 추정한다 — `Knife` → Murderer · `Revolver` → Sheriff · `HeroRevolver` → Hero · `DetectiveRevolver` → Detective. `remote_TraitorVision` 이 공개한 역할은 따로 캐시해 덮어쓴다.
- 로비 판별은 `Player.Session.InLobby.Value`. 켜 두면 로비 플레이어는 ESP 대상에서 빠진다.

### 이동 속도 · 점프력 · 비행

- 게임은 `ReplicatedStorage.Modules.WalkSpeed` 가 매 Heartbeat `Humanoid.WalkSpeed` · `JumpPower` 를 상태에서 다시 계산해 덮어쓴다(기본 17). 같은 Heartbeat 에 연결해도 17 로 돌아간다. 물리 스텝 직전인 `RenderStepped` 에서 쓰면 그 프레임 이동에 슬라이더 값이 적용된다.
- 점프력은 `UseJumpPower = true` + `JumpPower = 슬라이더 값`.
- 비행은 `Humanoid.PlatformStand = true` 후 `RenderStepped` 에서 `HumanoidRootPart.CFrame` 을 누적한다. WASD = 카메라 기준 이동, Space = 상승, LeftCtrl = 하강. `BodyVelocity` / `BodyGyro` 는 만들지 않는다. 종료 시 `PlatformStand = false`.

### 투명 · 갓모드 · 코인 파밍

- 투명의 서버 경로는 게임 정식 **투명인간 퍽** 하나다. 보유하면 `InventoryEquipItem` 으로 장착하고 `Character.PerkScript.PerkFeedback:InvokeServer()` 로 발동한다. 서버가 발동하면 모든 클라이언트의 `Perks.Invisibility` 가 `PerkSetInvisibility(player, alpha)` 를 받아 그 캐릭터를 숨긴다.
- 퍽이 없으면 로컬 `Transparency` 만 적용된다 — 타인에게는 그대로 보인다. `remote_PerkSetInvisibility` 를 클라이언트에서 직접 쏘는 것은 무효다(라이브: 캐릭터 변화 0).
- 갓모드는 `MaxHealth = 1000000` + 워커가 매 틱 `Health` 를 최대로 되돌린다. 서버가 `Humanoid.Health` 를 직접 내리면 클라이언트 회복은 표시용에 그친다. 끄면 `MaxHealth = 100` 으로 복원.
- 코인 파밍은 `workspace.Game.Coins` 의 `Coin` 파트(서버 `TouchTransmitter` 수집) 중 탐색 반경 안의 가장 가까운 하나로 `HumanoidRootPart.CFrame` 을 옮긴다. 코인이 사라지면 1개로 센다. '파밍 중 투명' · '파밍 중 갓모드' 는 파밍을 시작할 때 꺼져 있으면 켜고, 끝날 때 자기가 켠 것만 되돌린다.

### 스킨 체인저

- 목록은 보유 스킨만 나온다 — `LocalPlayer.Inventory.RevolverSkins` / `KnifeSkins` 폴더의 자식.
- 장착은 `Network.FireServer("InventoryEquipItem", category, ReplicatedStorage[category][스킨], Inventory[category][스킨])` — `Inventory.V1` 1598행과 같은 3인자다.
- 서버가 보유 여부를 검사한다(미보유 스킨은 거부 — 라이브 확인). 성공하면 `Settings.Equipped.RevolverSkin` / `KnifeSkin` 이 바뀌고 전원에게 복제되므로 타인에게도 보인다.

### 날리기

- 선택한 플레이어의 `HumanoidRootPart.CFrame` 으로 내 `HumanoidRootPart` 를 옮기고 `AssemblyLinearVelocity = LookVector * 4000 + (0, 4000, 0)`, `AssemblyAngularVelocity = (9000, 9000, 9000)` 을 준다. 물리 충돌로 대상을 날리는 방식이다.
- '전체 (All)' 은 로비 제외 전원. '계속 날리기' 는 0.1초마다 반복하고, 대상이 서버에서 사라지면 스스로 끈다.

### 킬

- 리볼버 — `Tool.RequestFire:FireServer({ MousePosition, HitUserId, HitPosition, TargetRootPosition, Seed })`. `ClientFirstRevolver=true` 라서 서버는 `HitUserId` 를 그대로 받는다 → 벽 뒤 대상도 맞는다. `Seed = Tool:GetAttribute("Seed")`.
- 나이프 — `Tool.RequestStab:FireServer()` 후 `Tool.RequestHit:FireServer({ UserId, HitPosition, Seed })`. 근접 히트에는 `Throwing` 필드가 없다(던지기는 `Throwing = true` — Knife.Client 618행).
- 자동 사격은 0.15초마다 살아있는 머더를 찾아 쏘고, 자동 처형은 내가 Murderer 일 때 0.2초마다 라운드 참가자 전원에게 나이프 히트를 보낸다. 즉시 처형은 선택한 플레이어를 총 → 나이프 순으로 처형한다.

## 요구사항

- Real executor (`Drawing`, `getgenv`, `loadstring`)
- Rayfield Gen2 — `https://sirius.menu/gen2` 에서 로드
- 투명이 타인에게도 통하려면 게임 퍽 '투명인간' 보유

## 라이브 검증 범위

- 확인됨: ESP 표시(박스 · 스켈레톤 선 56개 · 하이라이트 4개), 이동 속도(17 → 80 유지), 점프력(200), 비행 시작/종료(`PlatformStand`), 갓모드(`MaxHealth 1000000` → 복원 100), 미보유 스킨 장착 거부, `remote_PerkSetInvisibility` 직접 호출 무효.
- 미확인: 퍽 발동(검증 계정이 투명인간 미보유), 코인 파밍의 실제 수집(로비에서만 실행), 날리기 · 킬 리모트의 실제 처치 결과.
