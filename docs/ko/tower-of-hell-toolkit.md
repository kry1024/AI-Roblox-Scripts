[← AI Roblox Scripts](README.md) · [English](../tower-of-hell-toolkit.md)

# tower-of-hell-toolkit

Tower of Hell 및 Pro Tower of Hell(지옥의 타워)용 단일 파일 Luau 툴킷. 0xKun1 UI(오프라인 내장 Rayfield Gen2 포크), Real executor에서 라이브 검증. 개발자: 0xKun1

- `tower-of-hell-toolkit.luau` — 5,266줄 / 997,120 B (v2.2.1)
- 대상 place: Tower of Hell `1962086868` (placeVersion `2467`) / Pro Tower of Hell `3582763398` (placeVersion `952`)
- 안티치트: 서버 측 모더레이션만 존재 — `Remotes.Moderation.kickUser` → `PlayerScripts.LocalScript`의 `kick()` 클로저 → `LocalPlayer:Kick()`. 클라이언트 DataModel 메타테이블 훅이나 주입된 프레임 리스너는 없음. `kick` 클로저 후킹 + `Kick` 네임콜 차단으로 우회하지만, 서버가 직접 발행한 강퇴는 되돌릴 수 없고(관찰: 서버 이동 28초 뒤 Error Code 267 `See ya later`, 이후 같은 계정이 Pro Tower에 재입장하자 Tower of Hell Appeals `5253186791`로 리다이렉트), 서버 소유 `data.localban`도 클라이언트에서 지울 수 없다(텔레포트 사용 후 `true`가 됐고 계속 `true` 유지).

## 불러오기

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/tower-of-hell-toolkit.luau"))()
```

## 기능

| 탭 | 내용 |
|---|---|
| 이동 | 이동 속도 16–200, 점프력 50–300, 무한 점프 토글, 이동 기본값 복원 |
| 보호 | 안티치트 우회 상태 + 우회 재설치 버튼, 킬브릭 면역 토글(기본 ON) |
| 텔레포트 | 실시간 섹션 드롭다운(로비, 타워 섹션, Finish), 선택 섹션으로 텔레포트, Run to Finish(전액 코인), 로비 스폰으로 텔레포트, 섹션 목록 새로고침, 현재 타워 / 서버 진행 / Finish 실행 상태 |
| Autofarm | 자동 서버 이동 토글(기본 ON), Autofarm 시작, Autofarm 중지, 실시간 상태·상세(단계, highestSection, 코인, 남은 라운드 시간, 마지막 지급액, 완료 라운드, 획득 코인, 서버 이동 횟수) |

## 동작 원리

### 타워 구조

- `workspace.tower.sections`에 로비(`i = 1`), 타워 섹션(`i = 2..N-1`), `finish`(`i = N`, 확인된 라운드에서는 `8`)가 들어 있다. 배치·섹션 이름·방향은 매 라운드 다시 생성되므로 인덱스를 실시간으로 찾는다: Finish는 이름이 `finish`인 섹션 또는 가장 높은 `i`. 좌표를 라운드 간 캐시하지 않는다. 드롭다운은 타워 시그니처가 바뀌면 갱신한다(Heartbeat에서 1.5초마다 확인).
- `workspace.tower.finishes`에는 상단 주변의 보이지 않는 `Finish` 트리거 파트 16개(`3 × 21.95 × 42`, `CanCollide = false`, `CanTouch = true`)가 있다. `sections.finish.FinishGlow`는 `1 × 21.95 × 22` 판이고 `finish.exit.carpet`이 finish 바닥이다.
- `ReplicatedStorage.data.<UserId>`에 플레이어 진행도가 있다: `highestSection`, `coins`, `xp`, `localban`, `visitedSections`(라운드가 바뀌어도 누적), `highestPoint`, `timeInGame` 등.
- `ReplicatedStorage.GameValues`에서 라이브로 확인한 자식: `bunnyJumping`, `globalJumps`, `skip`, `skipped`, `winnerSpeedUp`, `killbricksDisabled`, `roundTime`, `timeLinear`, `globalSpeed`, `towerRegenerating`, `lastWinner`, `roundTimeout`(480·600 확인). `tower`에는 라운드 식별용 `CreatedAt` 속성이 있다.

### 섹션 텔레포트

- 후보: `CanCollide`이고 `Transparency < 1`이며 `KillBrick` 태그가 없는 `BasePart`. 월드 크기 `ex, ey, ez`를 구해 `max(|RightVector.Y|, |UpVector.Y|, |LookVector.Y|) >= 0.95`, `ey <= 2.5`, `ex * ez >= 6`을 만족해야 한다. 상단면은 `Vector3.new(X, Y + ey * 0.5, Z)`.
- 후보는 상단면이 낮은 순, Anchored 우선, 면적 큰 순으로 정렬한다. 각 파트의 수평 로컬 축을 따라 오프셋을 샘플링해 `feet + 2.7`의 `2 × 5 × 2` 박스가 비어 있는(`OverlapParams`: 캐릭터 + 후보 제외, `RespectCanCollide = true`) 첫 지점을 고른다.
- 텔레포트는 `PivotTo(CFrame.new(spot + Vector3.new(0, 3.2, 0)))`로 이동하고 `AssemblyLinearVelocity` / `AssemblyAngularVelocity`를 0으로 만든다.
- 라이브 검증: 한 라운드의 6개 섹션 전부(Karma#2 ~ Maelstrom#7) spot + 3.2에 Running 상태로 착지, hp 100, 1.15초 후에도 낙하 없음. 이후 라운드의 Windmills#2는 `(0.00, 24.85, 44.50)`에 착지, 1.2초 후 hp 100.

### Run to Finish (전액 코인)

- `runToFinish`는 중복 실행(`state.finishing`)과 같은 라운드 재실행(`state.finishWinCreatedAt`에 확정된 라운드 `CreatedAt` 저장 → `"finish already confirmed this round"` 반환)을 막는다.
- 플레이어 데이터의 `highestSection`을 읽는다. `< 1`이면 로비 `SpawnLocation`으로 텔레포트해 `highestSection >= 1`을 기다린다(8초 타임아웃). 그다음 `max(2, hs + 1)`부터 `finishIndex - 1`까지 모든 섹션 인덱스에 대해 `"Section <i>/<N>: <name>"` 단계를 기록하고, 해당 섹션의 가장 낮은 안전 발판으로 텔레포트한 뒤 `highestSection >= i`를 최대 4초 기다리고 0.15초 안정화한다. 그래서 섹션을 항상 순서대로 방문한다: 낮은 `highestSection`에서 Finish로 바로 텔레포트하는 것이 서버 측 `localban`을 세운다.
- 다음으로 Finish 섹션 자체로 텔레포트하고(`findSectionSpot(finishSection)`) `highestSection >= finishIndex`를 기다린 뒤, Finish 트리거에 바깥에서 들어간다: zone 로컬 공간에서 접근점을 계산해(`spot`에서 `FinishGlow` 반대 방향으로 상자 경계까지 나간 뒤 +1.6스터드, 같은 바닥 레이캐스트) 그곳에 배치하고 0.5초 기다린 다음, zone spot을 향해 0.03초 간격 `PivotTo` 10스텝으로 이동한다.
- 승리 확인: 들어가기 전에 `Remotes.Game.playerWonEvent.OnClientEvent`를 연결해 인자를 `LocalPlayer`, 이름, UserId와 대조한다. zone 안에서는 0.05초마다 최대 10초 동안 확인하며, 성공 조건은 로컬 플레이어의 `playerWonEvent`, `coins` 증가, 또는 `lastWinner`가 로컬 플레이어와 일치하는 것이다. 확정 전 라운드가 바뀌면 최종 coins/winner를 다시 확인한다. 성공 시 `finishWinCreatedAt = runCreatedAt`을 저장한다.
- 바닥 레이와 zone 기하: `FinishGlow`에 가장 가까운 `Finish` zone을 고른다. 바닥 레이는 **zone 하단 + 1.0**에서 시작해 6스터드 아래로 쏘고 캐릭터·zone·glow를 제외하며 `RespectCanCollide = true`, `Normal.Y >= 0.9`를 요구한다. 회전된 라운드에서는 zone 상단 + 1에서 쏘면 위쪽 출구 구조물을 먼저 맞았다. 발 후보는 zone XZ 안쪽 여유 0.15를 만족하고 `feet + 2.7`의 `2 × 5 × 2` 박스가 비어 있어야 한다.
- 2026-12-27 라이브 검증(새 계정: `highestSection=1`, `coins=0`, `xp=0`, `localban=false`, 라운드 `CreatedAt=1798350152`): `TeleportToFinish()`가 **3.74초** 만에 `ok=true`, `"Finish confirmed - win event received (coins credited at round end)"` 반환. `playerWonEvent` 1회 수신(인자=로컬 플레이어), `highestSection 1 → 8`, 라운드 중 `coins`는 `0` 유지, `localban false → true`. 라운드가 끝나자 `coins 0 → 100`, `xp 0 → 100`, `lastWinner`가 로컬 플레이어가 됐고, 다음 라운드도 강퇴 없이 정상 시작됐으며 `localban`은 `true` 유지.
- 코인은 zone 진입 시점이 아니라 **라운드 종료 시** 지급된다 — 그래서 예전 10초 인-라운드 코인 검사는 +100을 보지 못하고 실패로 잘못 보고했다. 타이머의 `winnerCount`(`PlayerGui.timer.timerScript`의 `playerWonEvent`)와 다음 라운드의 `GameValues.lastWinner`가 다른 관측 신호다. 라운드 전환 중 `fetchRoundWinners`를 호출하지 않는다 — 멈출 수 있다.

### Autofarm (코인 전용 라운드 + 서버 이동)

- `climbToFinishSection`을 `runToFinish`와 Autofarm이 공유한다. `highestSection`을 읽어 섹션 인덱스 `max(2, hs + 1) .. finishIndex - 1`을 순서대로 이동하며 각 단계 후 최대 4초 동안 `highestSection >= i`를 기다린 뒤, Finish 섹션의 가장 낮은 안전 발판(`findSectionSpot(finishSection)`)으로 텔레포트하고 `highestSection >= finishIndex`를 확인한다. Autofarm은 여기서 멈추며 `enterFinishZone()`을 호출하지 않는다.
- `runAutofarmLoop`는 `workspace.tower:GetAttribute("CreatedAt")`이 바뀌는지 0.25초마다 확인한다. 대기 한도는 `(roundTimeout - roundTime) + 60초` 여유분이다(Pro Tower에서 `roundTimeout = 600` 확인). 라운드가 바뀐 뒤 `waitForAutofarmPayout`이 `ReplicatedStorage.data.<UserId>.coins`를 최대 15초 동안 확인해 증가분을 `lastPayout`에 기록하고, 코인 증가가 확인된 경우에만 계속 진행한다.
- `Auto Server Hop`(기본 ON): `request`로 `GET https://games.roblox.com/v1/games/<PlaceId>/servers/Public?sortOrder=Asc&limit=100&excludeFullGames=true`를 호출한다. `id == game.JobId`인 서버와 가득 찬 서버는 제외하고, `playing`이 가장 적은 서버를 고른다(동률이면 `fps`가 높은 쪽). `queue_on_teleport`로 부트스트랩을 예약하고 `TeleportService:TeleportToPlaceInstance(game.PlaceId, target.id, LocalPlayer)`를 호출한 뒤 최대 10초 동안 기존 job을 벗어났는지 확인한다. 부트스트랩은 `loadstring(game:HttpGet("https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/tower-of-hell-toolkit.luau"))()`를 최대 3회 재시도하고 입장 직후 캐릭터가 안정될 때까지 4초 기다린 뒤 `getgenv().__TowerOfHellToolkit.StartAutofarm()`을 호출한다. Auto Server Hop이 OFF이면 같은 서버에 남아 지급 확인 후 다음 라운드를 시작한다.
- 오류 처리: `waitForAutofarmReady`는 새 서버 입장 직후 캐릭터가 재배치되는 문제 때문에 등반 전에 안정된 생존 캐릭터가 2.5초 유지되는지 확인한다(`AUTOFARM_SETTLE_TIME`, 20초 타임아웃, `phase = "waiting_character"`). 등반 중 캐릭터 변경·리스폰은 실패 횟수를 초기화하고 `waiting_character`로 돌아가며, 라운드 변경은 초기화 후 다음 라운드를 기다린다. 그 밖의 실패는 1초 후 재시도하고 연속 3회 실패하면 Autofarm을 중지한다(`state.autofarm.phase = "error"`). Autofarm 중지는 `enabled = false`로 설정하며 루프는 다음 0.25초 폴링(또는 현재 텔레포트 대기 이후)에서 종료된다.
- 라이브 검증(2026-12-27): v2.2.0은 job `378588b8-f17f-4472-bcd6-c96564aab93f`에서 `highestSection` 1→14를 약 12초에 올라가 finish 섹션 발판에 멈췄고(가장 가까운 Finish 47.7스터드, 미진입), 라운드 `1798352515` 종료 후 `coins` 450→700(+250), `xp` 850→1100이 됐다. 예약된 이동으로 `5f828de9-2182-47b5-9046-58ed852f27a0`에 도착했고 부트스트랩이 v2.2.0을 자동 로드했다. 그 새 서버에서 v2.2.0 자동 시작은 입장 직후 캐릭터 재배치 중 4번 섹션에서 3회 실패(`progress not confirmed at section 4`)했으며 수동 `TeleportToIndex(4)`는 성공했다. v2.2.1은 시작 안정화를 추가했다: `5f828de9...`에서 `StartAutofarm`이 `highestSection 14/14`와 `waiting_round`에 도달했고, 라운드 종료 지급으로 `coins` 700→950(+250), 자동 이동으로 job `39325725-62d9-42d3-9e4f-53062ae0fd44`로 넘어갔다. v2.2.1 부트스트랩이 새 서버에서 자동 시작해 수동 로드 없이 1→14 등반 후 `waiting_round`(`highestSection 14/14`, coins 950, 남은 라운드 ~303초)에 들어갔다. StopAutofarm/GUI 검증(2026-12-27, v2.2.1, 부계 userId `12013597544`): 부계가 항소 맵으로 리다이렉트된 뒤 툴킷을 `5253186791`, job `49220339-85fd-4f3c-bd8c-9ed36a849b8a`에 로드했고, 로그 `Kick closure: HOOKED | Kick namecall: BLOCKED`, `Status()`는 `kickClosureHooked=true`, `namecallBlocked=true`, `killbrickImmunity=true`였다. `gethui()` 아래 0xKun1 UI에 `Autofarm` 탭, `Coin autofarm (no Finish)`, `Auto Server Hop`(기본 ON, `autoHop=true`), `Start Autofarm`, `Stop Autofarm`, `Autofarm status`, `Autofarm detail`가 표시됐다. `StartAutofarm()`은 `true`를 반환했고 0.8초 뒤 `enabled=true, running=true, phase="waiting_character", message="waiting for character to stabilize"`, 라벨은 `Autofarm: waiting_character - waiting for character to stabilize | rounds 0 | earned 0 coins | hops 0`, 상세는 `Autofarm detail: highestSection 1 / 8 | coins 0 | round left 271s | last payout +0`였다. `StopAutofarm("verification-stop")`은 `true`를 반환했고 직후 `enabled=false, phase="stopped", message="verification-stop", running=true`, 1.5초 뒤 `running=false, message="stopped"`, 라벨은 `Autofarm: stopped - stopped | rounds 0 | earned 0 coins | hops 0`가 됐다. 툴킷 로드 전에 찍힌 `Knit is not a valid member of Folder "ReplicatedStorage.Packages"` 오류 1건 외에 툴킷 로드·실행 중 새 콘솔 오류는 없었다.

### 로비 스폰

- `workspace.tower.sections.lobby.SpawnLocation` 상단면을 사용한다(`CFrame:PointToWorldSpace(Vector3.new(0, Size.Y * 0.5, 0))`). 확인된 착지점: `(0.01, 9.95, 22.11)`, `(0.00, 9.90, 22.10)`. 로비 스폰 위치에는 작은 랜덤 오프셋이 있다(예: `(-11.98, 9.95, 20.05)`).

### 이동

- 이동 속도는 16–200으로 제한해 `Humanoid.WalkSpeed`에 쓰고, 기본값이 아니면 매 Heartbeat 다시 적용한다. 점프력은 50–300으로 제한해 `UseJumpPower = true`와 `Humanoid.JumpPower`를 설정한다.
- 무한 점프: 켜져 있는 동안 Heartbeat에서 0.06초(`INFINITE_JUMP_INTERVAL`)마다 1회로 제한해 `Humanoid:ChangeState(Enum.HumanoidStateType.Jumping)`를 호출한다(예전 `Humanoid.Jump = true` 방식은 실제로 점프가 등록되지 않았다).
- 이동 기본값 복원은 16 / 50으로 되돌리고 무한 점프를 끈다.
- v2.1.0 라이브 검증: 0.35초 켬 → 루트 `y 9.74 → 26.89`(+17.15), `AssemblyLinearVelocity.Y = 46.46`, hp 100; 끔 → `y 9.74`로 안전 착지, hp 100. 이전 v2.0.0 검증: `9.95 → 24.34`(+14.39, `vy = 47.28`).

### 킬브릭 면역

- 기본 ON. `workspace.KillbrickFlag` 폴더를 만든다. 게임의 KillBrick 모듈이 이 폴더를 확인해 킬브릭을 비활성화한다(`GameValues.killbricksDisabled`). 섹션 지점 선택에서도 `KillBrick` 태그 파트를 제외한다. 라이브 검증: 플래그 존재, `killbrickImmunity = true`, 캐릭터 hp 100 유지.

### 안티치트 우회

- `dump-anticheat-hooks`(`scanConnections = true`)에서 DataModel `__namecall` / `__index` / `__newindex` Lua 훅과 주입된 프레임 리스너가 없음을 확인했다. 모더레이션 경로는 `Remotes.Moderation.kickUser.OnClientEvent` → `PlayerScripts.LocalScript`의 `kick` 클로저 → `LocalPlayer:Kick()`이다.
- 로드 시와 `CharacterAdded`마다 `hookfunction(getsenv(LocalScript).kick, no-op)`(클로저당 1회)을 설치하고, `self == LocalPlayer`이고 `not checkcaller()`일 때 `Kick`을 삼키는 `__namecall` 래퍼를 건다. 세션당 1회만 설치한다. 라이브 검증: 로드 로그 `Kick closure: HOOKED | Kick namecall: BLOCKED`, `check-hook`에서 `getgenv().__TowerOfHellToolkit.Guard.hookedKickFn` 후킹(Lua 클로저) 확인, Guard 플래그 둘 다 true, 테스트 중 모더레이션 킥 없음, 리로드 후 새 콘솔 오류 없음(게임 자체의 `Knit is not a valid member of Folder "ReplicatedStorage.Packages"` 오류는 콘솔 seq 0, 툴킷 로드 전).
- 한계: 가드는 클라이언트가 실행하는 강퇴(`kick()` 클로저 / `Kick` 네임콜)만 막는다. 서버가 직접 발행한 강퇴나 다른 place로의 이동은 클라이언트 제어 밖이고, `data.localban`은 서버 소유라 클라이언트에서 지울 수 없다. 텔레포트 사용 후 `localban`이 `true`가 됐고, 순차 실행으로 라운드 종료 시 +100 코인을 받았는데도 라운드가 바뀌어도 `true`로 유지됐다. 서버 측 강퇴 관찰: Autofarm이 job `39325725-62d9-42d3-9e4f-53062ae0fd44`로 이동한 뒤(06:40:47Z 입장) 서버가 28초 후인 06:41:15Z에 부계를 강퇴했다(`Error: Server Kick Message: See ya later`, Roblox Error Code 267). 이는 훅으로 막을 수 없다. 이후 Pro Tower `3582763398`에 다시 입장하자 서버가 약 2초 만에 Tower of Hell Appeals(`5253186791`, job `49220339-85fd-4f3c-bd8c-9ed36a849b8a`)로 리다이렉트했다(07:27:03.9Z 입장 → 07:27:05.8Z 5253186791 입장). 그곳에서 계정 데이터는 `coins=0`, `highestSection=0`, `localban=false`로 읽혔다. 서버 측 정확한 트리거/임계값은 클라이언트 스크립트나 로그에서 확인할 수 없다.

### 정리와 API

- `getgenv().__TowerOfHellToolkit` 가드는 로드 전에 이전 `Cleanup()`을 실행한다. Cleanup은 Heartbeat / CharacterAdded 연결 해제, 훅과 네임콜 원복, `Humanoid.WalkSpeed`를 `GameValues.globalSpeed.Value`(없으면 16)로, `JumpPower`를 50으로 복원, `KillbrickFlag` 제거, `finishWinCreatedAt` 초기화, Autofarm 중지(`enabled` / `running` false, phase `stopped` / `unloaded`), 창 언로드를 한다.
- `getgenv().__TowerOfHellToolkit`: `Version`(`2.2.1`), `Cleanup`, `Status`, `SetWalkSpeed`, `SetJumpPower`, `SetInfiniteJump`, `SetKillbrickImmunity`, `StartAutofarm`, `StopAutofarm`, `TeleportToIndex`, `TeleportToFinish`(`runToFinish`), `EnterFinishZone`, `TeleportToSpawn`, `FindSectionSpot`, `FindFinishSpot`, `RefreshSections`, `State`, `Guard`.
- `Status()` 필드: `kickClosureHooked`, `namecallBlocked`, `walkSpeed`, `jumpPower`, `infiniteJump`, `killbrickImmunity`, `killbrickFlagCreated`, `speedSetting`, `jumpSetting`, `selectedSectionIndex`, `finishIndex`, `finishing`, `finishWinRound`, `highestSection`, `coins`, `localban`, 그리고 `autofarm`(`enabled`, `running`, `autoHop`, `phase`, `message`, `roundsCompleted`, `coinsEarned`, `lastPayout`, `hops`, `lastHopJobId`, `lastError`).

## 요구사항

- Real executor (`hookfunction`, `getrawmetatable`, `setreadonly`, `getnamecallmethod`, `checkcaller`, `newcclosure`, `getsenv`, `getgenv` 사용; Autofarm 서버 이동은 `request` 또는 `http_request`, `queue_on_teleport`, `HttpService:JSONDecode`, `TeleportService:TeleportToPlaceInstance` 사용)
- 0xKun1 UI — 단일 파일에 내장(오프라인, 원격 라이브러리 로드 없음)
- Autofarm 서버 이동은 `queue_on_teleport`로 공개 raw 스크립트 로더를 예약하므로 수동 재입장 복원이 필요 없다
