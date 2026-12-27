[← AI Roblox Scripts](README.md) · [English](../tower-of-hell-toolkit.md)

# tower-of-hell-toolkit

Tower of Hell(지옥의 타워)용 단일 파일 Luau 툴킷. 0xKun1 UI(오프라인 내장 Rayfield Gen2 포크), Real executor에서 라이브 검증. 개발자: 0xKun1

- `tower-of-hell-toolkit.luau` — 4,430줄 / 961,381 B
- 대상 place: Tower of Hell `1962086868` (placeVersion `2467`)
- 안티치트: 서버 측 모더레이션만 존재 — `Remotes.Moderation.kickUser` → `PlayerScripts.LocalScript`의 `kick()` 클로저 → `LocalPlayer:Kick()`. 클라이언트 DataModel 메타테이블 훅이나 위치 검사는 없음. `kick` 클로저 후킹 + `Kick` 네임콜 차단으로 우회.

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/tower-of-hell-toolkit.luau"))()
```

## 기능

| 탭 | 내용 |
|---|---|
| 이동 | 이동 속도 16–200, 점프력 50–300, 무한 점프 토글, 이동 기본값 복원 |
| 보호 | 안티치트 우회 상태 + 우회 재설치 버튼, 킬브릭 면역 토글(기본 ON) |
| 텔레포트 | 실시간 섹션 드롭다운(로비, 타워 섹션, Finish), 선택 섹션으로 텔레포트, Finish(출구)로 텔레포트, 로비 스폰으로 텔레포트, 섹션 목록 새로고침, 현재 타워 표시 |

## 동작 원리

### 타워 구조

- `workspace.tower.sections`에 로비(`i = 1`), 타워 섹션(`i = 2..7`), `finish`(`i = 8`)가 들어 있다. 타워 배치와 방향은 매 라운드 다시 생성되므로 모든 목표를 현재 라운드에서 실시간 계산한다. 드롭다운은 Heartbeat에서 1.5초마다 갱신 여부도 확인한다.
- `workspace.tower.finishes`에는 보이지 않는 `Finish` 트리거 파트 16개(`3.00 × 21.95 × 42.00`, `CanCollide = false`, `CanTouch = true`)가 있다. `sections.finish.FinishGlow`는 `1 × 21.95 × 22`의 충돌되는 판이고, `finish.exit.carpet`이 finish 바닥이다.
- `ReplicatedStorage.GameValues`에서 라이브로 확인한 자식: `bunnyJumping`, `globalJumps`, `skip`, `skipped`, `winnerSpeedUp`, `killbricksDisabled`, `roundTime`, `timeLinear`, `globalSpeed`, `towerRegenerating`, `lastWinner`, `roundTimeout` (라운드마다 다르며 480·600 확인).

### 섹션 텔레포트

- 후보 파트: `CanCollide`이고 `Transparency < 1`이며 `KillBrick` 태그가 없는 `BasePart`. 월드 크기 `ex, ey, ez`를 구해 `max(|RightVector.Y|, |UpVector.Y|, |LookVector.Y|) >= 0.95`, `ey <= 2.5`, `ex * ez >= 6`을 만족해야 하며, 상단면은 `Vector3.new(X, Y + ey * 0.5, Z)`.
- 후보는 상단면이 낮은 순, Anchored 우선, 면적 큰 순으로 정렬한다. 발판 축은 수평 투영 크기가 0.7 이상인 파트 로컬 축(부족하면 월드 X/Z)을 사용한다. 격자 오프셋을 샘플링해 `feet + 2.7`의 `2 × 5 × 2` 박스가 비어 있는(`OverlapParams`: 캐릭터 + 후보 제외, `RespectCanCollide = true`) 첫 지점을 고른다.
- 텔레포트는 `PivotTo(CFrame.new(spot + Vector3.new(0, 3.2, 0)))`로 이동하고 `AssemblyLinearVelocity` / `AssemblyAngularVelocity`를 0으로 만든다.
- 2026-12-27 라이브 검증: 한 라운드의 6개 섹션 전부 — Karma#2, Nuclear Power#3, Rows#4, Running On Circles#5, Reactor#6, Maelstrom#7 — spot + 3.2에 Running 상태로 착지, hp 100, 1.15초 후에도 낙하 없음. 이후 라운드의 Windmills#2는 `(0.00, 24.85, 44.50)`에 착지, 1.2초 후 hp 100.

### Finish 텔레포트와 승리 등록

- `FinishGlow`에 가장 가까운 `Finish` 존을 고른다. 바닥 레이는 **zone 하단 + 1.0**(`zone.Position.Y - zoneExtY * 0.5 + 1.0`)에서 시작해 6스터드 아래로 쏘고, 캐릭터·zone·glow를 제외하며 `RespectCanCollide = true`, `Normal.Y >= 0.9`를 요구한다. finish 바닥은 zone 하단 + 0.25에 있는데, 회전된 라운드에서 zone 상단 + 1에서 쏘면 위쪽 출구 구조물(예: y = 344.70)을 먼저 맞아 실제 바닥(y = 322.00)을 놓쳤다.
- 발 위치 후보는 zone XZ 안쪽에서 여유 0.15를 만족하고 `feet + 2.7` 박스가 비어 있어야 한다. 검색은 glow에서 glow→zone 방향으로 `glowHalf + 1.4` 떨어진 곳에서 시작해 `zoneHalf - 0.3`까지 0.8 간격으로 나아가며, 좌우 오프셋 0, ±1, ±2, ±3을 시도한다.
- 승리 판정은 서버 측이다. 클라이언트 `PlayerGui.timer.timerScript`는 `Remotes.Game.playerWonEvent`만 수신해 `"x" .. 2^winnerCount`를 표시한다. 로비에서 zone 안으로 바로 텔레포트하면 등록되지 않았고, 밖에서 안으로 들어가면 등록됐다. 그래서 `teleportToFinish`는 zone 로컬 공간에서 접근점을 계산한다(spot에서 glow 반대 방향으로 상자 경계까지 나간 뒤 1.6스터드 더, 같은 바닥 레이캐스트). 접근점에 먼저 배치하고 0.15초 기다린 뒤 zone spot으로 배치한다.
- 2026-12-27 라이브 검증(회전 finish, `R = (0.92, 0, 0.38)`, glow `(101.16, 332.72, 41.90)`): spot `(99.41, 322.00, 41.18)` → 착지 `(99.41, 325.10, 41.18)`, hp 100, Running. `playerWonEvent`가 `who=awugyawghuiawg isMe=true`로 수신됐고 타이머 배수가 `x2`가 됐으며 `roundTime - timeLinear`가 증가하기 시작했다(1.3초 후 1.08).
- 다른 승자 확인 방법: `Remotes.Game.fetchRoundWinners:InvokeServer()`가 현재 승자 목록을 반환했고(`sta_y14300`, `hjseo110` 확인), `GameValues.lastWinner`는 다음 라운드에 갱신된다. 라운드 전환 중에는 `fetchRoundWinners`를 호출하지 않는다 — 멈출 수 있다. `GameValues.winnerSpeedUp`은 라운드 설정값이지 승자 플래그가 아니므로 `playerWonEvent`, 타이머 배수, `roundTime - timeLinear > 0`으로 판단한다.
- finish 방향은 라운드마다 달라진다(축 정렬, 45°, 22.6° 확인). 모든 좌표를 현재 라운드에서 다시 계산한다.

### 로비 스폰

- `workspace.tower.sections.lobby.SpawnLocation` 상단면을 사용한다(`CFrame:PointToWorldSpace(Vector3.new(0, Size.Y * 0.5, 0))`). 확인된 착지점: `(0.01, 9.95, 22.11)`, `(0.00, 9.90, 22.10)`. 로비 스폰 위치에는 작은 랜덤 오프셋이 있다(예: `(-11.98, 9.95, 20.05)`).

### 이동

- 이동 속도는 16–200으로 제한해 `Humanoid.WalkSpeed`에 쓰고, 기본값이 아니면 매 Heartbeat 다시 적용한다. 점프력은 50–300으로 제한해 `UseJumpPower = true`와 `Humanoid.JumpPower`를 설정한다. 무한 점프는 켜져 있는 동안 매 Heartbeat `Humanoid.Jump = true`를 설정한다. 이동 기본값 복원은 16 / 50으로 되돌리고 무한 점프를 끈다.
- 라이브 검증: WalkSpeed 72 → `Humanoid.WalkSpeed = 72`, JumpPower 130 → `JumpPower = 130`·`UseJumpPower = true`, 복원 → 16 / 50, 캐릭터 hp 100.

### 킬브릭 면역

- 기본 ON. `workspace.KillbrickFlag` 폴더를 만든다. 게임의 KillBrick 모듈이 이 폴더를 확인해 킬브릭을 비활성화한다(`GameValues.killbricksDisabled`). 섹션 지점 선택에서도 `KillBrick` 태그 파트를 제외한다. 라이브 검증: 플래그 존재, `killbrickImmunity = true`, 캐릭터 hp 100 유지.

### 안티치트 우회

- `dump-anticheat-hooks`(`scanConnections = true`)에서 DataModel `__namecall` / `__index` / `__newindex` Lua 훅과 주입된 프레임 리스너가 없음을 확인했다. 모더레이션 경로는 `Remotes.Moderation.kickUser.OnClientEvent` → `PlayerScripts.LocalScript`의 `kick` 클로저 → `LocalPlayer:Kick()`이다.
- 로드 시와 `CharacterAdded`마다 `hookfunction(getsenv(LocalScript).kick, no-op)`(클로저당 1회)을 설치하고, `self == LocalPlayer`이고 `not checkcaller()`일 때 `Kick`을 삼키는 `__namecall` 래퍼를 건다. 세션당 1회만 설치한다. 라이브 검증: `check-hook`에서 `getgenv().__TowerOfHellToolkit.Guard.hookedKickFn` 후킹 확인, Guard 플래그 둘 다 true, 테스트 중 모더레이션 킥 없음. Cleanup은 훅과 네임콜이 아직 우리 것이면 원복한다.

### 정리와 API

- `getgenv().__TowerOfHellToolkit` 가드는 로드 전에 이전 `Cleanup()`을 실행한다. Cleanup은 Heartbeat / CharacterAdded 연결 해제, 훅과 네임콜 원복, `Humanoid.WalkSpeed`를 `GameValues.globalSpeed.Value`(없으면 16)로, `JumpPower`를 50으로 복원, `KillbrickFlag` 제거, 창 언로드를 한다.
- `getgenv().__TowerOfHellToolkit` 공개 API: `Version`, `Cleanup`, `Status`, `SetWalkSpeed`, `SetJumpPower`, `SetInfiniteJump`, `SetKillbrickImmunity`, `TeleportToIndex`, `TeleportToFinish`, `TeleportToSpawn`, `FindSectionSpot`, `FindFinishSpot`, `RefreshSections`, `State`, `Guard`.

## 요구사항

- Real executor (`hookfunction`, `getrawmetatable`, `setreadonly`, `getnamecallmethod`, `checkcaller`, `newcclosure`, `getsenv`, `getgenv` 사용)
- 0xKun1 UI — 단일 파일에 내장(오프라인, 원격 라이브러리 로드 없음)
- 재입장 복원은 사용하지 않음(`queue_on_teleport` 불필요)
