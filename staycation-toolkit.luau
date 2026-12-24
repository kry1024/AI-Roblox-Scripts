-- Secret Staycation (비밀 정착소) — 통합 도구
--   · 스킨 수집 (현재 place 전용)
--   · 플레이어 날리기 (게임 정식 Push 리모트 + 근접 PivotTo) · 관전 (로컬 카메라)
--   · 모드/맵 텔레포트 (Play 리모트 / 출입구 Zone 진입 / Home TeleportAsync)
--   · 이동 속도 · 점프력 조절 · 비행 (이동 탭)
--   · 모드 자동화 (Hide and Seek / Juice Party 포인트 수집 · 리워드 자동 구매)
-- executor: Real · place 15240723287 (Home) placeVersion 2723 라이브 덤프 기준
--
-- [안티치트 — ReplicatedStorage.PlayerSystems.IDontLikeHackers.LocalScript 전문 확인]
--   캐릭터 Heartbeat 마다 두 가지만 검사한다:
--     1) HumanoidRootPart / Torso 에 BodyGyro 또는 BodyVelocity 가 있으면
--        HackDetected:FireServer(1) → Kick("Flying hack has been detected...")
--     2) Torso.MeshContent / Torso.TextureContent 가 바뀌면
--        HackDetected:FireServer(2) → Kick("Modification of game assets has been detected...")
--   속도/텔레포트/리모트 호출 빈도 검사는 없다.
--   → 이 스크립트는 BodyGyro/BodyVelocity 를 절대 만들지 않고, 이동은 항상
--     Character:PivotTo(CFrame) 로만 한다. Torso 의 Mesh/Texture 도 건드리지 않는다.
--
-- [스킨 수집 — 라이브 확인]
--   workspace.UncollectedSkins 아래 BasePart 하나 = 이 place 에 배치된 미수집 스킨.
--   ReplicatedStorage.PlayerSystems.SkinCollectionSystem.Events.FoundUncollectedSkin
--     (RemoteFunction):InvokeServer(part) → 성공 true, 거부 nil.
--   서버가 캐릭터↔파트 거리를 검사하므로 10스터드 이내로 PivotTo 한 뒤 호출한다.
--   UserIDsToAllowCollect 속성이 있는 파트는 지정 유저 전용 → 대상 아니면 건너뜀.
--   보유 여부 = LocalPlayer.SkinCollections 속성(Length, [1..Length], EquipedSkin).
--   Hide and Seek Store 라운드 중간 합류(스펙테이터) 상태에서는 캐릭터가
--   InactiveSpawn 으로 anchored + IsJoinedThisGame ~= true → 서버가 같은 자리에서도
--   InvokeServer 를 nil 로 거부한다(실측). 라운드가 끝나고 다음 라운드가 시작되면
--   (최대 5분 + 15초) 새 캐릭터가 스폰되며 그때부터 정상 수집됨(실측: 3종 획득).
--   → 수집 전에 이 상태를 감지해 라운드 시작까지 기다린다.
--
-- [스킨 장착 — SkinCollectionMenuSystem 과 동일 경로]
--   SkinCollectionSystem.Events.EquipSKin:InvokeServer(SkinID 문자열) → 성공 시
--   require(PlayerSystems.SpawnSystem.Modules.SpawnHandler):Spawn() 으로 리스폰.
--
-- [입장 조건]
--   HideAndSeekSystem: MinFoodSize=6, SkinExclusions/SkinIncludes 모듈
--   EdamameBossBattleSystem: MinFoodSize=6
--   JuicePartySystem / VentilationSystem: 조건 없음
--   조건 미달이면 입장 전 보유 스킨 중 조건을 만족하는 가장 큰 스킨을 자동 장착한다.
--
-- [플레이어 날리기 — ReplicatedStorage.CharacterSkins.BaseClass Push 핸들러]
--   클라이언트: ReplicatedStorage.CharacterSkins.Assets.Events.Push:FireServer(target, velocityNumber, directionVector3)
--   서버: target 이 Players 하위 + Character.Torso 존재, 호출자 Character.Torso 존재,
--         호출자 스킨 모듈 CollideDetectionCooldownTime(0.01s) 쿨다운,
--         두 Torso 거리 <= 20 스터드 일 때만 통과 →
--         target 클라이언트로 FireClient(target, Torso, clamp(velocity + PushPower, 0, 55), direction)
--   target 클라이언트: MinPushedVelocityToBeUncontrollable < 수치 이면
--         SetCharacterControllable(false) 후 Torso:ApplyImpulse(direction * (수치 - MinPushed))
--   → velocityNumber 55 고정, direction 은 서버가 크기 검사 없이 그대로 전달하므로
--     단위벡터 × power 로 발사 강도를 조절한다. 20스터드 밖이면 서버가 조용히 버리므로
--     호출 직전 대상 6스터드 옆으로 PivotTo 해서 거리 조건을 맞춘다.
--     (BodyGyro/BodyVelocity 없음 → 안티치트 무관)
--
-- [텔레포트 경로]
--   HideAndSeek  : HideAndSeekSystem.Events.Play:InvokeServer("Store" | "Playground")
--                  → 서버 PlayHandler.Play → PlaceIDs["HideAndSeek_"..맵] 로 TeleportAsync
--   JuiceParty   : JuicePartySystem.Events.Play:InvokeServer(nil) → PlaceIDs.JuiceParty
--   Toilet Boss  : workspace.CookingPlaces.Wash.Toilet.Zone.Part 안으로 PivotTo
--                  → 클라 ToiletSystem 존 감지 → ToiletHandler → CanBattle(FoodWeight>=6)
--                  → 10초 뒤 PlaceIDs.EdamameMansion 으로 TeleportAsync
--   Small Farm   : workspace.Ventilation.GoTeleportZone 안으로 PivotTo
--                  → 클라 VentilationSystem 존 감지 → StartTeleporting:FireServer()
--                  → 4초 뒤 PlaceIDs.SmallFarm 으로 TeleportAsync
--   Dark Places  : workspace["クーラーボックス"].入った判定 안으로 PivotTo
--                  → 서버 CoolerBoxHandler → ReadyToTeleport → 15초 뒤 DarkPlaces.Home
--   Home         : TeleportService:Teleport(PlaceIDs.Home) — 클라이언트에서 동작 확인.
--                  (TeleportAsync 는 클라이언트에서 'TeleportUnknown must be called from a Server' 로 거부됨)
--
-- [이동 속도 · 점프력 · 비행 — CharacterMovementHandler 라이브 분석]
--   게임은 Humanoid.WalkSpeed 를 쓰지 않는다. Humanoid.PlatformStand=true 를 매
--   Heartbeat 강제하고, ReplicatedStorage.PlayerSystems.CharacterSystems.
--   MovementSystem.Modules.CharacterMovementHandler 가 몸을 끌고 다닌다:
--     · KeepLegBaseAnchored — PlatformStand=true, LeftLegBase/RightLegBase 를
--       LegBasePos(앵커 테이블) 로 매 Heartbeat 순간이동 (둘 다 Anchored=true 면 조기 반환).
--     · Walk — Humanoid.MoveDirection 으로 레그 스텝 애니메이션 시작.
--     · Jump — Torso:ApplyImpulse((dir + up) * SkinModule.JumpPower) (기본 13).
--     · CharacterModelHandler:IsControllable() == false(공중 등)면 이동하지 않는다.
--   실측: Humanoid.WalkSpeed 를 100 으로 올려도 이동 4 studs/s (기본 약 10, 효과 없음).
--   이동 속도: RenderStepped 에서 MoveDirection 수평 방향으로 Character:PivotTo 누적.
--     실측(테스트 플랫폼): cmd 40→18.1, 60→34.9, 80→54.2, 120→93.4 studs/s
--     → 실제 ≈ 0.94*cmd − 19.5  →  cmd = (목표 + 19.5) / 0.94.
--     0.4초 창 단위 실측 보정(trim)으로 목표에 수렴시킨다.
--   점프력: SkinModule.JumpPower 직접 수정(캐릭터마다 1개 → CharacterAdded 마다 재적용).
--     실측 피크(스터드): 13→5.9, 26→24.6, 39→54.7 (높이 ∝ JumpPower²).
--   비행: 걷기와 같은 복제 경로만 쓴다 — 핸들러 CanMove=false + ControllableTrigger 잠금 후
--     레그 타깃(BulkMove 등록 + LegBasePos 동기화)을 카메라 기준 WASD + Space/LeftCtrl 로 이동하고
--     몸통 AssemblyLinearVelocity 를 같은 속도로 구동 + AlignOrientation 으로 카메라 응시.
--     몸통/세그먼트 직접 BulkMove/PivotTo 는 서버 판정에는 닿아도 타인 화면에 복제되지 않는다(관찰자 실측).
--     종료 시 아래로 레이캐스트해 지면 위로 내려놓고 CanMove·트리거를 복원.
--   BodyGyro/BodyVelocity 는 여전히 만들지 않는다 (안티치트 1번 검사).
--
-- [모드 자동화 — Hide and Seek / Juice Party (라이브 확인)]
--   포인트 지갑: LocalPlayer.PointData_HideAndSeek / PointData_JuiceParty 폴더의
--     Point 속성(숫자). 서버가 갱신하고 리워드 구매 시 차감된다.
--   리워드: PlayerSystems.<GameType>System.Modules.RewardsData.SkinIDs[cost] = 스킨 이름
--     구매: PlayerSystems.<GameType>System.Events.GetReward:InvokeServer(cost)
--       → 성공 truthy, 거부/잔액 부족 nil. 클라 GUI 는 호출 사이 2초 디바운스(u99).
--     보유 판정: require(SkinCollectionDataHandler).new(plr):FindSkin(name) ~= nil.
--     Hide and Seek  {200=Takoyaki,500=Leek,1000=Detective Egg,1500=Shine Muscat,
--                     2000=Green Kiwi,2500=Apprentice Brussels Sprouts}
--     Juice Party    {100=Cherry,250=Ikura Sushi,500=Strawberry Milk Ice Pop}
--   Hide and Seek (place 17866306278, live):
--     ReplicatedStorage.EnvironmentSystems.HideAndSeekGameSystem.Configuration
--       IsGameStarted / IsGameEnded / AreDetectivesAwake / DetectivePlayerIDs /
--       FoundHiderPlayerIDs (둘 다 JSON 배열 문자열) / GameEndTime
--     탐정일 때: 히더 HumanoidRootPart 옆 +6 X 로 PivotTo → 0.26초 대기(서버 복제)
--       → HideAndSeekGameSystem.Events.FindHider:InvokeServer(Player)
--       → 서버가 FoundHiderPlayerIDs 에 추가 + 포인트 지급 (실측 13+명, 6~25스터드).
--     라운드가 끝나면 서버가 다음 라운드를 자동 시작한다(실측: PlayAgain 없이
--       새 라운드 endT 갱신 + joined=true + 역할 재배정). 캐릭터도 자동 재스폰.
--   Juice Party (place 133333001204850, live):
--     ReplicatedStorage.EnvironmentSystems.JuicePartyGameSystem.Configuration
--       IsGameStarted / IsGameEnded / TeamPoints(JSON 문자열) / GameEndTime
--     적 팀 생존자 옆 같은 높이 바닥(레이캐스트로 확인, 없으면 대상 발밑)으로 PivotTo → 0.42초 대기
--       → ShootJuiceStrawHandler:GetShootPointOfStraw(char) 로 발사점
--       → dir = (적 root + (0,0.5,0) - 발사점).Unit
--       → ShotReplicationHandler:SendShot(발사점, dir, workspace:GetServerTimeNow())
--     서버 ValidateShotOnServer: 시간 now-1..now, 위치 |루트-pos| <= 30+... 통과.
--     실측: 같은 대상 LifeLeft 8.92 → 0.76 → 처치 시 TeamPoints [4,17]→[5,17],
--       라운드 종료 후 PointData_JuiceParty.Point 0 → 2.
--   Juice Party 라운드 경계 (실측):
--     종료 시 참가자를 그대로 두면 클라이언트가 Home 으로 보내 툴킷이 언로드된다.
--     AntiAFK 스크립트가 LocalPlayer.Idled → TeleportToHome:InvokeServer() 를 부르고,
--     GameEndMenu 의 PlayAgain 버튼은 PlayAgain:InvokeServer() → truthy 면 6초 뒤
--     다른 Juice Party 서버(JobId 변경)로 재배치된다. → 이때 getgenv() 가 비어
--     툴킷도 함께 사라진다.
--     대응:
--       1) TeleportToHome RemoteFunction 의 InvokeServer 를 __namecall 훅에서 차단
--          (자동화 토글 ON 일 때만, homeGuard.active).
--       2) 라운드 종료(IsGameEnded) + 참여 중(IsJoinedThisGame)일 때만 라운드당 1회
--          PlayAgain:InvokeServer() → 새 서버에서 다음 라운드. 관전자(joined=No)는 누르지
--          않는다 (실측: 관전 상태 PlayAgain → 같은 관전 상태로 새 서버 재배치, 미합류;
--          관전자는 게임이 다음 라운드 시작 시 자동 합류시킨다).
--       3) queue_on_teleport 로 재입장 부트스트랩 예약 — 다음 서버에서 Real Workspace 의
--          staycation-toolkit.luau 를 readfile → loadstring → 실행 후 켜져 있던 토글 복원.
--          (파일은 F:\scripts\staycation-toolkit.luau 를 WorkSpace 로 복사해 둔 것)
--          · 텔레포트 직후 Players.LocalPlayer 가 아직 nil 인 시점에 큐가 돌면 스크립트가
--            2364행(LocalPlayer.CharacterAdded)에서 죽고, 그 전에 연결한 RenderStepped 가
--            남아 매 프레임 오류를 뿜는다 → LocalPlayer + game:IsLoaded() 대기 후 실행.
--          · queue_on_teleport 를 반복 호출하면 큐가 쌓여 부트스트랩이 여러 번 실행된다
--            → 소스가 바뀔 때만 clear+queue 로 1개만 유지 (syncRejoinQueue).
--          · 복원(applyRestoredAutomation)은 queue_on_teleport 를 부르지 않는다 —
--            텔레포트 큐 실행 안에서 다시 큐를 채우면 같은 실행이 연쇄 실행된다(실측 30연속 →
--            Luau VM wedge). 재큐는 정착 시간(REJOIN_SETTLE 30초) 뒤 워커가 한다.
--   안티치트: BodyGyro/BodyVelocity 없음. 전부 Character:PivotTo + 정식 리모트 호출.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")
local StarterGui = game:GetService("StarterGui")
local HttpService = game:GetService("HttpService")
local LocalPlayer = Players.LocalPlayer

local env = (getgenv and getgenv()) or _G

if env.__StaycationToolkit then
	pcall(function()
		env.__StaycationToolkit:Unload()
	end)
	env.__StaycationToolkit = nil
end

-- 이전 실행이 남긴 관전 카메라/연결 정리
if env.__StaycationToolkitCleanup then
	pcall(env.__StaycationToolkitCleanup)
	env.__StaycationToolkitCleanup = nil
end

-- 이전에 예약된 자동 수집은 새 설정으로 다시 걸리므로 지운다.
if type(clear_teleport_queue) == "function" then
	pcall(clear_teleport_queue)
end

-- 언어 사전: 한국어(기준) -> 영어/중국어/일본어. 키는 GUI 표시용 한국어 원문.
local LANGUAGES = { ko = "한국어", en = "English", zh = "中文", ja = "日本語" }
local LANG_ORDER = { "ko", "en", "zh", "ja" }

local function resolveLanguage()
	local saved = nil
	pcall(function()
		saved = getgenv().__StaycationToolkitLang
	end)
	if type(saved) == "string" and LANGUAGES[saved] then
		return saved
	end
	local detected = ""
	pcall(function()
		detected = tostring(game:GetService("LocalizationService").LocaleId or "")
	end)
	if detected:sub(1, 2) == "ko" then
		return "ko"
	elseif detected:sub(1, 2) == "ja" then
		return "ja"
	elseif detected:sub(1, 2) == "zh" then
		return "zh"
	end
	return "en"
end

local CURRENT_LANG = resolveLanguage()

local STRINGS = {
	-- 창/탭 이름
	["비밀 정착소 통합 도구"] = { en = "Secret Staycation Toolkit", zh = "秘密度假村工具箱", ja = "シークレットステイケーション ツールキット" },
	["스킨 수집"] = { en = "Skin Collection", zh = "皮肤收集", ja = "スキン収集" },
	["플레이어"] = { en = "Players", zh = "玩家", ja = "プレイヤー" },
	["이동"] = { en = "Movement", zh = "移动", ja = "移動" },
	["텔레포트"] = { en = "Teleport", zh = "传送", ja = "テレポート" },
	["모드 자동화"] = { en = "Mode Automation", zh = "模式自动化", ja = "モード自動化" },
	["현재 위치"] = { en = "Current Location", zh = "当前位置", ja = "現在地" },
	["진행률"] = { en = "Progress", zh = "进度", ja = "進捗" },
	["옵션"] = { en = "Options", zh = "选项", ja = "オプション" },
	["실행"] = { en = "Run", zh = "执行", ja = "実行" },
	["로그"] = { en = "Log", zh = "日志", ja = "ログ" },
	-- 공통
	["수집 후 원래 위치로 복귀"] = { en = "Return to original position after collecting", zh = "收集后返回原位置", ja = "収集後に元の位置へ戻る" },
	["넓은 맵 스트리밍 훑기"] = { en = "Sweep wide-map streaming", zh = "扫描宽地图流式加载", ja = "広いマップのストリーミングを走査" },
	["항목당 추가 대기"] = { en = "Extra delay per item", zh = "每项额外延迟", ja = "項目ごとの追加待機" },
	["미보유 스킨 전부 수집 (현재 맵)"] = { en = "Collect all unowned skins (current place)", zh = "收集当前地图全部未拥有皮肤", ja = "現在のマップの未所持スキンを全て収集" },
	["이 place 의 workspace.UncollectedSkins 중 아직 보유하지 않은 스킨을 전부 수집합니다."] = { en = "Collects every skin in workspace.UncollectedSkins of this place that you do not own yet.", zh = "收集当前场所 workspace.UncollectedSkins 中你尚未拥有的全部皮肤。", ja = "このプレイスの workspace.UncollectedSkins のうち、まだ所持していないスキンを全て収集します。" },
	["대상 목록 갱신"] = { en = "Refresh target list", zh = "刷新目标列表", ja = "対象リストを更新" },
	["지금 이 place 에서 아직 안 가진 스킨 목록을 로그에 출력합니다."] = { en = "Prints the list of skins you still do not own in this place to the log.", zh = "将当前场所你尚未拥有的皮肤列表打印到日志。", ja = "このプレイスでまだ所持していないスキン一覧をログに出力します。" },
	["수집 로그"] = { en = "Collection Log", zh = "收集日志", ja = "収集ログ" },
	["수집 중"] = { en = "Collecting", zh = "收集中", ja = "収集中" },
	["이미 수집이 진행 중입니다."] = { en = "Collection is already running.", zh = "收集正在进行中。", ja = "すでに収集が進行中です。" },
	["중단"] = { en = "Stopped", zh = "已停止", ja = "停止" },
	["대상"] = { en = "Target", zh = "目标", ja = "対象" },
	["대상 플레이어"] = { en = "Target Player", zh = "目标玩家", ja = "対象プレイヤー" },
	["디스플레이 이름 (@계정 닉네임) 순으로 표시됩니다."] = { en = "Sorted by display name (@username).", zh = "按显示名（@用户名）排序。", ja = "表示名（@ユーザー名）順に表示されます。" },
	["플레이어 목록 새로고침"] = { en = "Refresh Player List", zh = "刷新玩家列表", ja = "プレイヤーリストを更新" },
	["지금 서버에 있는 플레이어 목록을 다시 읽습니다. (입·퇴장 시 자동 갱신)"] = { en = "Re-reads the current server's player list. (Auto-refreshes on join/leave)", zh = "重新读取当前服务器的玩家列表。（加入/离开时自动刷新）", ja = "現在のサーバーのプレイヤーリストを再読込します。（入退室時に自動更新）" },
	["관전"] = { en = "Spectate", zh = "观战", ja = "観戦" },
	["선택한 대상 관전"] = { en = "Spectate Selected", zh = "观战所选目标", ja = "選択した対象を観戦" },
	["내 카메라를 대상 플레이어에게 붙입니다. 내 캐릭터는 그 자리에 그대로 있고 서버 호출은 없습니다."] = { en = "Attaches your camera to the target player. Your character stays put; no server calls.", zh = "将你的相机附着到目标玩家。你的角色留在原地，不调用服务器。", ja = "カメラを選択したプレイヤーに固定します。自分のキャラはそのままで、サーバー呼び出しはありません。" },
	["대상 없음"] = { en = "No Target", zh = "无目标", ja = "対象なし" },
	["관전 종료 (내 캐릭터로 복귀)"] = { en = "Stop Spectating (return to my character)", zh = "停止观战（返回我的角色）", ja = "観戦終了（自分のキャラに戻る）" },
	["카메라를 다시 내 캐릭터에게 붙입니다."] = { en = "Re-attaches the camera to your character.", zh = "将相机重新附着到你的角色。", ja = "カメラを自分のキャラに戻します。" },
	["세기"] = { en = "Power", zh = "强度", ja = "強さ" },
	["발사 배율"] = { en = "Launch Multiplier", zh = "发射倍率", ja = "発射倍率" },
	["위로 띄우는 정도"] = { en = "Upward Launch Amount", zh = "向上弹射程度", ja = "上向きに飛ばす量" },
	["발사"] = { en = "Launch", zh = "发射", ja = "発射" },
	["한 번 날리기"] = { en = "Launch Once", zh = "发射一次", ja = "一度だけ飛ばす" },
	["선택한 플레이어에게 게임의 Push 리모트를 한 번 발사합니다."] = { en = "Fires the game's Push remote at the selected player once.", zh = "对所选玩家发射一次游戏的 Push 远程事件。", ja = "選択したプレイヤーにゲームの Push リモートを一度発射します。" },
	["연속으로 날리기 (0.18초 간격)"] = { en = "Repeat Launch (every 0.18s)", zh = "连续发射（每0.18秒）", ja = "連続で飛ばす（0.18秒間隔）" },
	["날린 뒤 제자리로 복귀"] = { en = "Return to spot after launching", zh = "发射后返回原位", ja = "飛ばした後に元の位置へ戻る" },
	["발사 후 원래 서 있던 자리로 되돌아옵니다. (접근 이동을 했을 때만)"] = { en = "Returns to where you stood after launching. (Only when approach movement was used)", zh = "发射后返回你站立的位置。（仅在进行了接近移动时）", ja = "発射後に立っていた位置に戻ります。（接近移動をしたときのみ）" },
	["발사 로그"] = { en = "Launch Log", zh = "发射日志", ja = "発射ログ" },
	["게임 이동 방식"] = { en = "How Movement Works", zh = "移动方式说明", ja = "移動の仕組み" },
	["이 게임은 Humanoid.WalkSpeed 가 아니라 자체 레그 앵커 컨트롤러(CharacterMovementHandler)로 걷습니다. 이 탭은 그 위에 속도·점프력·비행을 직접 겁니다."] = { en = "This game walks with its own leg-anchor controller (CharacterMovementHandler), not Humanoid.WalkSpeed. This tab layers speed, jump power and flight on top of it.", zh = "本游戏使用自有腿部锚定控制器（CharacterMovementHandler）行走，而非 Humanoid.WalkSpeed。本页在此基础上叠加速度、跳跃力和飞行。", ja = "このゲームは Humanoid.WalkSpeed ではなく独自のレッグアンカーコントローラ（CharacterMovementHandler）で歩きます。このタブはその上に速度・ジャンプ力・飛行を乗せます。" },
	["속도 · 점프력"] = { en = "Speed · Jump Power", zh = "速度 · 跳跃力", ja = "速度・ジャンプ力" },
	["이동 속도 적용 켜기"] = { en = "Enable Walk Speed", zh = "启用移动速度", ja = "移動速度を適用" },
	["끄면 게임 자연 이동 그대로 둡니다(약 10 studs/s). 켜면 아래 목표 속도로 PivotTo 누적 이동을 적용합니다."] = { en = "Off keeps natural game movement (~10 studs/s). On applies PivotTo-accumulated movement at the target speed below.", zh = "关闭时保持游戏自然移动（约10 studs/s）。开启后按下方的目标速度应用 PivotTo 累积移动。", ja = "オフではゲーム自然移動のまま（約10 studs/s）。オンでは下の目標速度で PivotTo 累積移動を適用します。" },
	["이동 속도"] = { en = "Walk Speed", zh = "移动速度", ja = "移動速度" },
	["걸을 때 목표 속도(studs/s). 게임 자연 이동은 약 10 studs/s. 위 토글을 켜야 적용됩니다."] = { en = "Target walking speed (studs/s). Natural game movement is ~10 studs/s. Requires the toggle above.", zh = "行走目标速度（studs/s）。游戏自然移动约10 studs/s。需启用上方开关。", ja = "歩行時の目標速度（studs/s）。ゲーム自然移動は約10 studs/s。上のトグルが必要です。" },
	["점프력"] = { en = "Jump Power", zh = "跳跃力", ja = "ジャンプ力" },
	["SkinModule.JumpPower (게임 기본 13). 점프 높이 ∝ 값² — 실측 13→5.9, 26→24.6, 39→54.7 스터드."] = { en = "SkinModule.JumpPower (game default 13). Jump height ∝ value² — measured 13→5.9, 26→24.6, 39→54.7 studs.", zh = "SkinModule.JumpPower（游戏默认13）。跳跃高度∝值²——实测13→5.9、26→24.6、39→54.7格。", ja = "SkinModule.JumpPower（ゲーム既定13）。ジャンプ高度∝値²——実測 13→5.9、26→24.6、39→54.7スタッド。" },
	["속도 · 점프력 기본값으로"] = { en = "Reset Speed · Jump Power", zh = "重置速度·跳跃力", ja = "速度・ジャンプ力を既定に戻す" },
	["이동 속도 16 studs/s · 점프력 13 으로 되돌립니다."] = { en = "Returns walk speed to 16 studs/s and jump power to 13.", zh = "将移动速度重置为16 studs/s，跳跃力重置为13。", ja = "移動速度を16 studs/s、ジャンプ力を13に戻します。" },
	["비행 (Fly)"] = { en = "Flight (Fly)", zh = "飞行 (Fly)", ja = "飛行 (Fly)" },
	["비행 속도"] = { en = "Fly Speed", zh = "飞行速度", ja = "飛行速度" },
	["비행 중 WASD 이동 속도(studs/s)."] = { en = "WASD movement speed while flying (studs/s).", zh = "飞行时 WASD 移动速度（studs/s）。", ja = "飛行中のWASD移動速度（studs/s）。" },
	["비행 (Fly) 켜기"] = { en = "Enable Flight (Fly)", zh = "启用飞行 (Fly)", ja = "飛行 (Fly) を有効化" },
	["WASD = 카메라 기준 이동 · Space = 상승 · LeftCtrl = 하강. 끄면 아래 지면으로 착지합니다."] = { en = "WASD = camera-relative move · Space = ascend · LeftCtrl = descend. Turning off lands on the ground below.", zh = "WASD = 相机相对移动 · Space = 上升 · LeftCtrl = 下降。关闭后降落在下方地面。", ja = "WASD = カメラ基準移動 · Space = 上昇 · LeftCtrl = 下降。オフで下の地面に着陸します。" },
	["노클립 (Noclip)"] = { en = "Noclip", zh = "穿墙 (Noclip)", ja = "ノークリップ (Noclip)" },
	["노클립 켜기"] = { en = "Enable Noclip", zh = "启用穿墙", ja = "ノークリップを有効化" },
	["캐릭터 전 파츠 CanCollide=false 로 벽을 통과합니다. 끄면 시작 전 충돌 상태로 복원합니다. 비행과 함께 켜도 됩니다."] = { en = "Sets every character part CanCollide=false to pass through walls. Turning off restores the pre-toggle collision state. Works together with Fly.", zh = "将角色全部部件设为 CanCollide=false 以穿过墙壁。关闭时恢复开启前的碰撞状态。可与飞行同时使用。", ja = "全パーツを CanCollide=false にして壁を抜けます。オフで啟動前の衝突状態に戻します。飛行と併用できます。" },
	["이동 로그"] = { en = "Movement Log", zh = "移动日志", ja = "移動ログ" },
	["현재 place: "] = { en = "Current place: ", zh = "当前场所：", ja = "現在のプレイス: " },
	["Home 으로 복귀"] = { en = "Return to Home", zh = "返回 Home", ja = "Home へ戻る" },
	["Play:InvokeServer(\"Store\") — 서버가 PlaceIDs.HideAndSeek_Store 로 이동합니다."] = { en = "Play:InvokeServer(\"Store\") — the server moves you to PlaceIDs.HideAndSeek_Store.", zh = "Play:InvokeServer(\"Store\")——服务器将你移动到 PlaceIDs.HideAndSeek_Store。", ja = "Play:InvokeServer(\"Store\") — サーバーが PlaceIDs.HideAndSeek_Store へ移動させます。" },
	["Play:InvokeServer(\"Playground\") — 서버가 PlaceIDs.HideAndSeek_Playground 로 이동합니다."] = { en = "Play:InvokeServer(\"Playground\") — the server moves you to PlaceIDs.HideAndSeek_Playground.", zh = "Play:InvokeServer(\"Playground\")——服务器将你移动到 PlaceIDs.HideAndSeek_Playground。", ja = "Play:InvokeServer(\"Playground\") — サーバーが PlaceIDs.HideAndSeek_Playground へ移動させます。" },
	["Play:InvokeServer(nil) — 서버가 PlaceIDs.JuiceParty 로 이동합니다."] = { en = "Play:InvokeServer(nil) — the server moves you to PlaceIDs.JuiceParty.", zh = "Play:InvokeServer(nil)——服务器将你移动到 PlaceIDs.JuiceParty。", ja = "Play:InvokeServer(nil) — サーバーが PlaceIDs.JuiceParty へ移動させます。" },
	["환경 출입구"] = { en = "Environment Entrances", zh = "环境入口", ja = "環境入口" },
	["Toilet Boss · Edamame Mansion"] = { en = "Toilet Boss · Edamame Mansion", zh = "Toilet Boss · Edamame Mansion", ja = "Toilet Boss · Edamame Mansion" },
	["변기 Zone 안으로 들어갑니다. 약 10초 뒤 에도마메 보스전으로 이동합니다."] = { en = "Enters the Toilet zone. Moves to the Edamame boss battle after ~10s.", zh = "进入马桶区域。约10秒后移动到 Edamame Boss 战。", ja = "トイレゾーンに入ります。約10秒後にエダマメのボス戦へ移動します。" },
	["Small Farm · 환풍구"] = { en = "Small Farm · Vent", zh = "Small Farm · 通风口", ja = "Small Farm · 通風口" },
	["Ventilation.GoTeleportZone 안으로 들어갑니다. 약 4초 뒤 Small Farm 으로 이동합니다."] = { en = "Enters Ventilation.GoTeleportZone. Moves to Small Farm after ~4s.", zh = "进入 Ventilation.GoTeleportZone。约4秒后移动到 Small Farm。", ja = "Ventilation.GoTeleportZone に入ります。約4秒後に Small Farm へ移動します。" },
	["Dark Places · 쿨러박스"] = { en = "Dark Places · Cooler Box", zh = "Dark Places · 冷藏箱", ja = "Dark Places · クーラーボックス" },
	["쿨러박스 안으로 들어갑니다. 최대 15초 뒤 Dark Places 로 이동합니다."] = { en = "Enters the cooler box. Moves to Dark Places within 15s.", zh = "进入冷藏箱。15秒内移动到 Dark Places。", ja = "クーラーボックスに入ります。最大15秒後に Dark Places へ移動します。" },
	["자동 수집"] = { en = "Auto Collect", zh = "自动收集", ja = "自動収集" },
	["이동 후 자동 수집 (queue_on_teleport)"] = { en = "Auto-collect after teleport (queue_on_teleport)", zh = "传送后自动收集 (queue_on_teleport)", ja = "テレポート後に自動収集 (queue_on_teleport)" },
	["자동 수집 켬"] = { en = "Auto-collect ON", zh = "自动收集开启", ja = "自動収集オン" },
	["자동 수집 끔"] = { en = "Auto-collect OFF", zh = "自动收集关闭", ja = "自動収集オフ" },
	["텔레포트 로그"] = { en = "Teleport Log", zh = "传送日志", ja = "テレポートログ" },
	["언어"] = { en = "Language", zh = "语言", ja = "言語" },
	["언어 선택"] = { en = "Select Language", zh = "选择语言", ja = "言語を選択" },
	["언어 변경 시 GUI가 새 언어로 다시 로드됩니다."] = { en = "Changing the language reloads the GUI in the new language.", zh = "更改语言会以新语言重新加载界面。", ja = "言語を変更すると新しい言語でGUIを再読み込みします。" },
	["보유 "] = { en = "Owned ", zh = "已拥有 ", ja = "所持 " },
	["종"] = { en = "", zh = "种", ja = "種" },
	["모드 입장 전 스킨 조건은 자동으로 맞춥니다."] = { en = "Skin requirements are met automatically before entering a mode.", zh = "进入模式前会自动满足皮肤条件。", ja = "モード入場前のスキン条件は自動で揃えます。" },
}

local function t(text)
	if type(text) ~= "string" or CURRENT_LANG == "ko" then
		return text
	end
	local entry = STRINGS[text]
	if entry and entry[CURRENT_LANG] then
		return entry[CURRENT_LANG]
	end
	return text
end

-- Rayfield 기본 폰트(custom asset id)는 CJK 글리프가 없어 중국어/일본어가 깨진다(2026-12-24 실측).
-- CJK 언어일 때만 GUI 폰트를 SourceHanSans 계열로 교체한다. 한국어/영어는 기본 폰트 유지.
local function applyCjkFont()
	if CURRENT_LANG ~= "zh" and CURRENT_LANG ~= "ja" then
		return
	end
	local family = CURRENT_LANG == "zh" and "rbxasset://fonts/families/SourceHanSansSC.json" or "rbxasset://fonts/families/SourceHanSansJP.json"
	local function paint()
		local hui = gethui and gethui()
		if not hui then
			return false
		end
		local font = Font.new(family)
		local painted = 0
		for _, descendant in ipairs(hui:GetDescendants()) do
			if descendant:IsA("TextLabel") or descendant:IsA("TextButton") or descendant:IsA("TextBox") then
				descendant.FontFace = font
				painted = painted + 1
			end
		end
		return painted > 0
	end
	if not pcall(paint) then
		-- ignore
	end
	task.spawn(function()
		for _ = 1, 8 do
			if pcall(paint) then
				break
			end
			task.wait(0.3)
		end
	end)
end

local function setSavedLanguage(lang)
	if type(lang) == "string" and LANGUAGES[lang] then
		pcall(function()
			getgenv().__StaycationToolkitLang = lang
		end)
		return true
	end
	return false
end

-- ─────────────────────────────────────────────────────────────────────────────
-- place 정보
-- ─────────────────────────────────────────────────────────────────────────────
local function resolvePlaceIDs()
	local ok, ids = pcall(function()
		return require(ReplicatedStorage:WaitForChild("PlaceIDs", 30))
	end)
	if ok and type(ids) == "table" then
		return ids
	end
	return {}
end

local PlaceIDs = resolvePlaceIDs()

local PLACE = {
	Home = type(PlaceIDs.Home) == "number" and PlaceIDs.Home or 15240723287,
	HideAndSeek_Store = type(PlaceIDs.HideAndSeek_Store) == "number" and PlaceIDs.HideAndSeek_Store or 16386605224,
	HideAndSeek_Playground = type(PlaceIDs.HideAndSeek_Playground) == "number" and PlaceIDs.HideAndSeek_Playground or 17866306278,
	EdamameMansion = type(PlaceIDs.EdamameMansion) == "number" and PlaceIDs.EdamameMansion or 17434235454,
	SmallFarm = type(PlaceIDs.SmallFarm) == "number" and PlaceIDs.SmallFarm or 18744646762,
	JuiceParty = type(PlaceIDs.JuiceParty) == "number" and PlaceIDs.JuiceParty or 133333001204850,
	DarkPlaces = type(PlaceIDs.DarkPlaces) == "table" and type(PlaceIDs.DarkPlaces.Home) == "number"
		and PlaceIDs.DarkPlaces.Home or 70554197060609,
}

local function buildPlaceNameMap(ids)
	local nameById = {}

	local function walk(tbl, prefix)
		for key, value in pairs(tbl) do
			if type(value) == "number" then
				if nameById[value] == nil then
					nameById[value] = tostring(prefix) .. tostring(key)
				end
			elseif type(value) == "table" then
				walk(value, tostring(prefix) .. tostring(key) .. ".")
			end
		end
	end

	walk(ids, "")
	return nameById
end

local PlaceNames = buildPlaceNameMap(PlaceIDs)

local function currentPlaceLabel()
	return PlaceNames[game.PlaceId] or ("Place " .. tostring(game.PlaceId))
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 런타임 상태 (버튼/토글 콜백이 참조하므로 먼저 선언)
-- ─────────────────────────────────────────────────────────────────────────────
local state = {
	autoCollect = true,
	restorePosition = true,
	delayMs = 150,
	sweepStreaming = true,
}

-- 모드 자동화(Hide and Seek / Juice Party) 상태. 워커 루프가 이 테이블을 읽는다.
local automationState = {
	alive = true,
	autoReward = false,
	autoHideAndSeek = false,
	autoJuiceParty = false,
	rewardNextTry = 0,
	rewardLastInvoke = 0,
	rewardBlockedUntil = {},
	hsPending = nil,
	hsLastFind = 0,
	hsFailedUntil = {},
	hsFinds = 0,
	jpWaitUntil = 0,
	jpLastTeamPoints = nil,
	jpEndToken = nil,
	jpPlayAgainPending = false,
	jpPlayAgainAt = 0,
	jpPlayAgainCount = 0,
	jpPlayAgainTries = 0,
	guardActive = false,
	homeBlockedSeen = 0,
	lastGuardRefresh = 0,
	rejoinQueued = false,
	rejoinAt = 0,
	rejoinNotBefore = 0,
	rejoinSource = nil,
	lastPhase = nil,
	lastStatusUpdate = 0,
	lastStatusText = "",
	lastErrorLog = 0,
	status = "대기",
}
local autoConsole = nil
local automationStatusLabel = nil

-- ─────────────────────────────────────────────────────────────────────────────
-- 캐릭터 / 컬렉션 헬퍼
-- ─────────────────────────────────────────────────────────────────────────────
local function getCharacter()
	local character = LocalPlayer.Character
	if not character or not character.Parent then
		return nil, nil
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil, nil
	end

	local root = character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
	if not root then
		return nil, nil
	end

	return character, root
end

-- 게임 모드 place(Hide and Seek / Juice Party)에서 라운드 중간에 합류하면
-- 캐릭터가 InactiveSpawn 으로 고정된다 (root.Anchored == true,
-- IsJoinedThisGame 이 "No"/nil). 이 상태에서 InvokeServer 는 같은 자리에서도
-- 서버가 거부하므로(실측: HS Store, Juice Party 둘 다 거부) 라운드가 시작되어
-- 새 캐릭터가 스폰될 때까지 기다려야 한다.
-- Hide and Seek 는 IsJoinedThisGame 이 boolean true, Juice Party 는 문자열 "Yes".
local function isJoinedGameAttribute()
	local value = LocalPlayer:GetAttribute("IsJoinedThisGame")
	return value == true or value == "Yes"
end

local function isWaitingForRound()
	local environment = ReplicatedStorage:FindFirstChild("EnvironmentSystems")
	if not environment then
		return false
	end
	local juiceParty = environment:FindFirstChild("JuicePartyGameSystem")
	local hideAndSeek = environment:FindFirstChild("HideAndSeekGameSystem")
	if not juiceParty and not hideAndSeek then
		return false
	end

	-- 참여 중이 아니면 대기.
	if not isJoinedGameAttribute() then
		return true
	end

	-- Juice Party: 라운드가 시작(IsGameStarted)되지 않았으면 대기.
	if juiceParty then
		local configuration = juiceParty:FindFirstChild("Configuration")
		local isGameStarted = configuration and configuration:FindFirstChild("IsGameStarted")
		if isGameStarted and isGameStarted.Value ~= true then
			return true
		end
	end

	return false
end

local function getPlayerSystems()
	return ReplicatedStorage:FindFirstChild("PlayerSystems")
end

local function getCollectionFolder()
	return LocalPlayer:FindFirstChild("SkinCollections")
end

local function isOwned(name)
	local folder = getCollectionFolder()
	if not folder then
		return false
	end

	local length = folder:GetAttribute("Length")
	if type(length) ~= "number" then
		return false
	end

	for index = 1, length do
		if folder:GetAttribute(index) == name then
			return true
		end
	end

	return false
end

-- 텔레포트 직후에는 SkinCollections 의 속성(Length, [1..Length]) 이 아직
-- 복제되지 않아 isOwned 가 전부 false 로 나온다 (실측: Home 도착 직후 49개가
-- 전부 미보유로 잡혀 이미 보유한 Apple Pie·Avocado 까지 재수집 시도).
-- Length 속성이 숫자로 올 때까지 최대 maxSeconds 기다린다.
local function waitForCollectionsLoaded(maxSeconds)
	local deadline = os.clock() + (maxSeconds or 15)
	repeat
		local folder = getCollectionFolder()
		if folder and type(folder:GetAttribute("Length")) == "number" then
			return true
		end
		task.wait(0.25)
	until os.clock() >= deadline
	local folder = getCollectionFolder()
	return folder ~= nil and type(folder:GetAttribute("Length")) == "number"
end

local function getEquippedSkinInfo()
	local folder = getCollectionFolder()
	if not folder then
		return nil
	end

	local id = folder:GetAttribute("EquipedSkin")
	if id == nil then
		return nil
	end

	return { id = id, name = folder:GetAttribute(id) }
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 스킨 메타데이터
-- ─────────────────────────────────────────────────────────────────────────────
local skinHandler = nil
local skinHandlerResolved = false

local function getSkinHandler()
	if skinHandlerResolved then
		return skinHandler
	end
	skinHandlerResolved = true

	local ok, handler = pcall(function()
		local systems = ReplicatedStorage:WaitForChild("PlayerSystems", 15)
		return require(systems.CharacterSystems.SkinSystem.Modules.CharacterSkinHandler)
	end)
	if ok and handler then
		skinHandler = handler
	end
	return skinHandler
end

local function getSkinModule(skinName)
	if type(skinName) ~= "string" then
		return nil
	end

	local handler = getSkinHandler()
	if not handler then
		return nil
	end

	local ok, module = pcall(function()
		return handler:GetSkinModule(skinName)
	end)
	if ok and type(module) == "table" then
		return module
	end
	return nil
end

local function getOwnedSkins()
	local out = {}
	local folder = getCollectionFolder()
	if not folder then
		return out
	end

	local length = folder:GetAttribute("Length")
	if type(length) ~= "number" then
		return out
	end

	for index = 1, length do
		local name = folder:GetAttribute(index)
		if type(name) == "string" and name ~= "" then
			local module = getSkinModule(name)
			out[#out + 1] = {
				id = index,
				name = name,
				weight = module and tonumber(module.FoodWeight) or 0,
				pushPower = module and tonumber(module.PushPower) or 0,
			}
		end
	end

	return out
end

-- 게임 스킨 메뉴의 'Use this skin' 버튼과 같은 순서:
--   EquipSKin:InvokeServer(SkinID) → true 면 SpawnHandler:Spawn()
local function equipSkin(skinName)
	local systems = getPlayerSystems()
	local collection = systems and systems:FindFirstChild("SkinCollectionSystem")
	local events = collection and collection:FindFirstChild("Events")
	local equipRemote = events and events:FindFirstChild("EquipSKin")
	if not equipRemote then
		return false, "EquipSKin 리모트를 찾지 못했습니다."
	end

	local oldCharacter = LocalPlayer.Character
	local ok, result = pcall(function()
		return equipRemote:InvokeServer(skinName)
	end)
	if not ok then
		return false, "EquipSKin 호출 오류: " .. tostring(result)
	end
	if not result then
		return false, string.format("서버가 '%s' 장착을 거부했습니다.", tostring(skinName))
	end

	local okSpawn, spawnError = pcall(function()
		local spawnHandler = require(systems.SpawnSystem.Modules.SpawnHandler)
		spawnHandler:Spawn()
	end)
	if not okSpawn then
		return false, "Spawn 호출 오류: " .. tostring(spawnError)
	end

	local deadline = os.clock() + 8
	repeat
		task.wait(0.1)
	until os.clock() >= deadline or (LocalPlayer.Character ~= oldCharacter and getCharacter() ~= nil)
	task.wait(0.35)

	if LocalPlayer.Character == oldCharacter then
		return false, "스폰 후 캐릭터가 바뀌지 않았습니다."
	end

	return true, string.format("스킨 '%s' 장착 완료", skinName)
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 입장 조건 (PlayHandler.CanPlay / EdamameBossBattleHandler.CanBattle 와 동일 규칙)
-- ─────────────────────────────────────────────────────────────────────────────
local entryRulesCache = {}

local function getModeSystem(gameType)
	local systems = getPlayerSystems()
	return systems and systems:FindFirstChild(gameType .. "System")
end

local function getModeEvent(gameType, eventName)
	local system = getModeSystem(gameType)
	local events = system and system:FindFirstChild("Events")
	return events and events:FindFirstChild(eventName)
end

local function loadEntryRules(gameType)
	if entryRulesCache[gameType] then
		return entryRulesCache[gameType]
	end

	local system = getModeSystem(gameType)
	local modules = system and system:FindFirstChild("Modules")
	local rules = {
		minFoodSize = system and tonumber(system:GetAttribute("MinFoodSize")) or nil,
		exclusions = {},
		includes = {},
	}

	if modules then
		local ok, data = pcall(function()
			return require(modules:FindFirstChild("SkinExclusionsAndIncludes"))
		end)
		if ok and type(data) == "table" then
			rules.exclusions = data.SkinExclusions or {}
			for index, id in ipairs(data.SkinIncludes or {}) do
				rules.includes[id] = true
				rules.includes[tostring(index)] = true
			end
		end
	end

	entryRulesCache[gameType] = rules
	return rules
end

local function checkSkinFor(gameType, skinName, weight)
	local rules = loadEntryRules(gameType)

	if table.find(rules.exclusions, skinName) then
		return false, "제외 목록에 있는 스킨"
	end

	local minSize = rules.minFoodSize
	if type(minSize) == "number" and type(weight) == "number" and weight < minSize then
		if not (rules.includes[skinName] or rules.includes[tostring(skinName)]) then
			return false, string.format("무게 %.1f < 최소 %d", weight, minSize)
		end
	end

	return true
end

-- 현재 장착 스킨이 조건을 만족하면 그대로, 아니면 보유 스킨 중 조건을 만족하는
-- 가장 큰 스킨을 찾아 EquipSKin + Spawn 으로 갈아입힌다.
local function ensureValidSkin(gameType)
	local equipped = getEquippedSkinInfo()
	if equipped and equipped.name then
		local module = getSkinModule(equipped.name)
		local weight = module and tonumber(module.FoodWeight) or 0
		local okSkin = checkSkinFor(gameType, equipped.name, weight)
		if okSkin then
			return true, string.format("%s (무게 %.1f)", equipped.name, weight), equipped.name
		end
	end

	local best = nil
	for _, skin in ipairs(getOwnedSkins()) do
		if checkSkinFor(gameType, skin.name, skin.weight) then
			if not best or skin.weight > best.weight then
				best = skin
			end
		end
	end

	if not best then
		return false, string.format("%s 입장 조건을 만족하는 보유 스킨이 없습니다.", gameType), nil
	end

	local okEquip, equipMessage = equipSkin(best.name)
	if not okEquip then
		return false, "자동 장착 실패 — " .. equipMessage, nil
	end

	local after = getEquippedSkinInfo()
	if not after or after.name ~= best.name then
		local deadline = os.clock() + 2
		repeat
			task.wait(0.1)
			after = getEquippedSkinInfo()
		until os.clock() >= deadline or (after and after.name == best.name)
	end
	if not after or after.name ~= best.name then
		return false, string.format("자동 장착 후에도 장착 스킨이 '%s' 가 아닙니다.", best.name), nil
	end

	return true, string.format("%s (무게 %.1f, 자동 장착)", best.name, best.weight), best.name
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 스킨 수집 (현재 place)
-- ─────────────────────────────────────────────────────────────────────────────
local collectionRunning = false

local function getCollectRemote()
	local systems = getPlayerSystems()
	local collection = systems and systems:FindFirstChild("SkinCollectionSystem")
	local events = collection and collection:FindFirstChild("Events")
	return events and events:FindFirstChild("FoundUncollectedSkin")
end

local function getUncollectedContainer(waitSeconds)
	local deadline = os.clock() + (waitSeconds or 0)

	repeat
		local container = workspace:FindFirstChild("UncollectedSkins")
		if container then
			return container
		end

		if os.clock() >= deadline then
			break
		end

		task.wait(0.25)
	until false

	return nil
end

-- UserIDsToAllowCollect 가 걸린 파트는 특정 유저 전용이다. 우리가 대상이 아니면 건드리지 않는다.
local function isPermitted(item)
	local raw = item:GetAttribute("UserIDsToAllowCollect")
	if type(raw) ~= "string" then
		return true
	end

	local ok, list = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	if not ok or type(list) ~= "table" then
		return true
	end

	return table.find(list, LocalPlayer.UserId) ~= nil
end

local function buildTargets(container, skipOwned)
	local out = {}
	if not container then
		return out
	end

	-- 같은 스킨 파트가 맵에 여러 개 배치되어 있을 수 있다(예: Juice Party 미러 배치).
	-- 이름이 같으면 하나만 시도한다.
	-- 단, Juice Party 는 자기 팀 쪽 스킨을 CFrame(0,-200,0) 으로 숨기므로
	-- (CreateSkinsInMapHandler:OnlyShowSkinsOtherTeamsSide) 지하로 내려간 파트는
	-- 건너뛰고 상대 팀 쪽(실제 맵 위) 파트를 대상으로 잡는다.
	local seen = {}
	for _, item in ipairs(container:GetChildren()) do
		if item:IsA("BasePart") and item.Position.Y > -100 and isPermitted(item) and not seen[item.Name] then
			if not skipOwned or not isOwned(item.Name) then
				seen[item.Name] = true
				out[#out + 1] = item
			end
		end
	end

	table.sort(out, function(a, b)
		return a.Name < b.Name
	end)

	return out
end

-- StreamingEnabled 인 place 에서 멀리 있는 파트를 클라이언트로 불러온다.
local function requestStreamSweep(budget)
	if not workspace.StreamingEnabled then
		return 0
	end
	if typeof(LocalPlayer.RequestStreamAroundAsync) ~= "function" then
		return 0
	end

	local seen = {}
	local points = {}

	for _, descendant in ipairs(workspace:GetDescendants()) do
		if descendant:IsA("BasePart") then
			local position = descendant.Position
			local keyX = math.floor(position.X / 150)
			local keyZ = math.floor(position.Z / 150)
			local key = keyX .. "_" .. keyZ
			if not seen[key] then
				seen[key] = true
				points[#points + 1] = Vector3.new(keyX * 150, position.Y, keyZ * 150)
			end
		end
	end

	local sent = 0
	local limit = math.min(#points, budget or 120)

	for index = 1, limit do
		pcall(function()
			LocalPlayer:RequestStreamAroundAsync(points[index], 0.4)
		end)
		sent = sent + 1
		if index % 8 == 0 then
			task.wait()
		end
	end

	return sent
end

-- 아이템 근처에서 "충돌체와 겹치지 않는" 착지 지점을 찾는다.
--
-- 왜 필요한가: 이 게임은 HumanoidRootPart 의 AssemblyLinearVelocity 가 1000 이상이거나
-- 위치 벡터 크기가 900 을 넘으면 캐릭터를 즉시 파괴한다
-- (PlayerScripts.DefaultPlayerSettings.BlowAwayPrevention → CharacterModelHandler
--  EnableBlowAwayPrevention(1000, 900)).
-- 벽·욕조·계단 같은 PreciseConvexDecomposition 메시와 겹치는 자리로 PivotTo 하면
-- 물리 솔버가 캐릭터를 튕겨내며 속도가 15000+ 로 치솟고 그 프레임에 캐릭터가 죽는다
-- (실측: 욕조 Blueberry, item.Position + (0,3,0) → 1프레임 만에 파괴).
-- 그래서 임시 프로브 파트를 실제 충돌 형상(GetPartsInPart)으로 겹침 검사한다.
-- (GetPartBoundsInBox 는 MeshPart AABB 만 보므로 욕조 내부 전체가 막힌 것으로 나와 부적합)
local function findClearApproach(item, character)
	local torso = character and character:FindFirstChild("Torso")
	local torsoSize = (torso and torso.Size) or Vector3.new(2, 4.5, 2)
	local halfHeight = torsoSize.Y / 2

	local probe = Instance.new("Part")
	probe.Name = "__StaycationProbe"
	probe.Size = torsoSize + Vector3.new(0.25, 0.25, 0.25)
	probe.Anchored = true
	probe.CanCollide = false
	probe.CanTouch = false
	probe.CanQuery = false
	probe.Massless = true
	probe.Transparency = 1
	probe.Parent = workspace

	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { probe, character, item.Parent }
	params.MaxParts = 60

	local function isClear(position)
		probe.CFrame = CFrame.new(position)
		local ok, hits = pcall(function()
			return workspace:GetPartsInPart(probe, params)
		end)
		if not ok then
			return false
		end
		for _, hit in ipairs(hits) do
			if hit:IsA("BasePart") and hit.CanCollide then
				return false
			end
		end
		return true
	end

	local base = item.Position
	local candidates = {}

	-- 1) 아이템 바로 위에서 시작해 조금씩 위로
	for step = 0, 14 do
		candidates[#candidates + 1] = base + Vector3.new(0, halfHeight + 0.15 + step * 0.5, 0)
	end

	-- 2) 주변 링: 반경 2..12, 16방향, 높이 4단
	for radius = 2, 12 do
		for angleIndex = 0, 15 do
			local angle = angleIndex * math.pi / 8
			local dx = math.cos(angle) * radius
			local dz = math.sin(angle) * radius
			for _, dy in ipairs({ halfHeight + 0.15, halfHeight + 0.8, halfHeight + 1.8, halfHeight + 3.2 }) do
				candidates[#candidates + 1] = base + Vector3.new(dx, dy, dz)
			end
		end
	end

	table.sort(candidates, function(a, b)
		return (a - base).Magnitude < (b - base).Magnitude
	end)

	local best, bestDistance = nil, math.huge
	for _, candidate in ipairs(candidates) do
		local distance = (candidate - base).Magnitude
		if distance > 17 then
			break
		end
		if distance < bestDistance and isClear(candidate) then
			best = candidate
			bestDistance = distance
			break
		end
	end

	probe:Destroy()
	return best, bestDistance
end

-- Zone 파트(변기·쿨러박스 등) 안에서 "캐릭터가 겹침 없이 들어갈 수 있는" 진입 지점을 찾는다.
-- Zone 판정은 CharacterZoneHandler 가 Torso 파트와 zonePart 의 실제 충돌 형상(GetPartsInPart)
-- 겹침을 0.2초마다 검사하는 방식이다(서버/클라 동일). Zone MeshPart 는 회전돼 있어서
-- Size 를 world AABB 로 펼친 뒤, Torso 크기 프로브로 (1) zone 형상과 겹치고
-- (2) CanCollide 파트와 겹치지 않는 셀을 위에서 아래로 훑어 찾는다.
-- (실측: Toilet Zone 은 회전된 37×16.5×24.9 박스, 형상 윗부분 y≈11~13 이 자유 공간이고
--  그 아래는 변기 메시가 막고 있다. zone.Position 으로 PivotTo 하면 메시와 겹쳐 튕겨 죽는다)
local function findZoneLanding(zonePart, character)
	local torso = character and character:FindFirstChild("Torso")
	local torsoSize = (torso and torso.Size) or Vector3.new(6.2, 6.1, 6.2)

	local probe = Instance.new("Part")
	probe.Name = "__StaycationZoneProbe"
	probe.Size = torsoSize + Vector3.new(0.2, 0.2, 0.2)
	probe.Anchored = true
	probe.CanCollide = false
	probe.CanTouch = false
	probe.CanQuery = true
	probe.Massless = true
	probe.Transparency = 1
	probe.Parent = workspace

	local zoneParams = OverlapParams.new()
	zoneParams.FilterType = Enum.RaycastFilterType.Include
	zoneParams.FilterDescendantsInstances = { probe }
	zoneParams.MaxParts = 4

	local collideParams = OverlapParams.new()
	collideParams.FilterType = Enum.RaycastFilterType.Exclude
	collideParams.FilterDescendantsInstances = { probe, character, zonePart }
	collideParams.MaxParts = 80

	local center = zonePart.Position
	local cf = zonePart.CFrame
	local half = zonePart.Size * 0.5
	local ax = cf:VectorToWorldSpace(Vector3.new(half.X, 0, 0))
	local ay = cf:VectorToWorldSpace(Vector3.new(0, half.Y, 0))
	local az = cf:VectorToWorldSpace(Vector3.new(0, 0, half.Z))
	local ext = Vector3.new(
		math.abs(ax.X) + math.abs(ay.X) + math.abs(az.X),
		math.abs(ax.Y) + math.abs(ay.Y) + math.abs(az.Y),
		math.abs(ax.Z) + math.abs(ay.Z) + math.abs(az.Z)
	)
	local margin = probe.Size * 0.5

	local best, bestDistance = nil, math.huge

	local function isFree(position)
		probe.CFrame = CFrame.new(position)
		local okZone, zoneHits = pcall(function()
			return workspace:GetPartsInPart(zonePart, zoneParams)
		end)
		if not okZone or #zoneHits == 0 then
			return false
		end
		local okHits, hits = pcall(function()
			return workspace:GetPartsInPart(probe, collideParams)
		end)
		if not okHits then
			return false
		end
		for _, hit in ipairs(hits) do
			if hit:IsA("BasePart") and hit.CanCollide then
				return false
			end
		end
		return true
	end

	-- 위에서 아래로 훑는다. 자유 셀이 몇 층 이어진 뒤 2층 연속으로 비면 그 아래는
	-- 막힌 메시라고 보고 멈춘다. 찾은 자유 셀 중 zone 중심에 가장 가까운 것을 고른다.
	local top = center.Y + ext.Y - margin.Y
	local bottom = center.Y - ext.Y + margin.Y
	local y = top
	local foundAny = false
	local emptyStreak = 0
	local checked = 0
	while y >= bottom and checked < 8000 do
		local layerFound = false
		local z = center.Z - ext.Z + margin.Z
		while z <= center.Z + ext.Z - margin.Z and checked < 8000 do
			local x = center.X - ext.X + margin.X
			while x <= center.X + ext.X - margin.X and checked < 8000 do
				local position = Vector3.new(x, y, z)
				checked = checked + 1
				if isFree(position) then
					layerFound = true
					local distance = (position - center).Magnitude
					if distance < bestDistance then
						best = position
						bestDistance = distance
					end
				end
				x = x + 1.5
			end
			z = z + 1.5
		end
		if layerFound then
			foundAny = true
			emptyStreak = 0
		elseif foundAny then
			emptyStreak = emptyStreak + 1
			if emptyStreak >= 2 then
				break
			end
		end
		y = y - 1.0
	end

	probe:Destroy()
	return best, bestDistance
end

-- Zone 진입 지점으로 PivotTo 한 뒤, 서버가 캐릭터를 앵커할 때까지(Anchored=true)
-- 최대 maxSeconds 동안 그 자리에 붙잡아 둔다. zone 판정 폴링 주기는 0.2초다.
local function pivotAndHold(character, landing, maxSeconds)
	if not character then
		return
	end
	local target = CFrame.new(landing)
	pcall(function()
		character:PivotTo(target)
	end)
	local deadline = os.clock() + (maxSeconds or 1.5)
	repeat
		local current, root = getCharacter()
		if not current or not root then
			break
		end
		if root.Anchored then
			break
		end
		if (root.Position - landing).Magnitude > 1.6 then
			pcall(function()
				current:PivotTo(target)
			end)
		end
		RunService.Heartbeat:Wait()
	until os.clock() >= deadline
end

local function waitForCharacterRespawn(maxSeconds)
	local function ready()
		local character, root = getCharacter()
		return character ~= nil and root ~= nil and not root.Anchored
	end
	if ready() then
		return true
	end
	local deadline = os.clock() + (maxSeconds or 12)
	repeat
		task.wait(0.25)
	until os.clock() >= deadline or ready()
	return ready()
end

local function collectOne(item, remote)
	local lastReason = "알 수 없음"

	for _ = 1, 3 do
		local character = getCharacter()
		if not character then
			return false, "캐릭터 없음"
		end

		local goal = findClearApproach(item, character)
		if not goal then
			-- 안전한 착지 지점이 없으면 겹침 상태로 순간이동하지 않는다
			-- (BlowAwayPrevention: 속도 1000 이상 → 즉시 캐릭터 파괴).
			return false, "안전 접근 지점 없음"
		end

		-- 위치 복제가 서버에 도달할 때까지 같은 자리를 유지한다(서버 거리 검사).
		-- 실측: 텔레포트 직후 1프레임 만에 호출하면 서버가 옛 위치로 거리 검사 → nil.
		-- 0.45초 고정 후 호출하면 거리 10.9 에서도 통과(true, 보유 12→13).
		-- (물 웅덩이 안에서는 캐릭터가 위로 떠오르므로 매 프레임 다시 고정한다)
		local settleUntil = os.clock() + 0.45
		repeat
			local current = getCharacter()
			if not current then
				break
			end
			pcall(function()
				current:PivotTo(CFrame.new(goal))
			end)
			RunService.Heartbeat:Wait()
		until os.clock() >= settleUntil

		local current, currentRoot = getCharacter()
		if not current then
			lastReason = "캐릭터 없음"
		else
			local distance = (currentRoot.Position - item.Position).Magnitude
			if distance <= 13 then
				local ok, result = pcall(function()
					return remote:InvokeServer(item)
				end)
				if ok and result then
					return true
				end
				-- 반환값이 nil 이어도 서버가 이미 반영했을 수 있다(실측: HS Store 에서
				-- nil 반환인데 보유 수 증가). 보유 목록에서 확인한다.
				task.wait(0.4)
				if isOwned(item.Name) then
					return true
				end
				lastReason = ok and string.format("서버 거부 (거리 %.1f)", distance) or tostring(result)
			else
				lastReason = string.format("접근 실패 (거리 %.1f)", distance)
			end
		end

		-- 캐릭터가 죽었거나 InactiveSpawn(Defeated) 으로 고정됐으면 풀릴 때까지 기다린다.
		local _, endRoot = getCharacter()
		if not endRoot or endRoot.Anchored then
			waitForCharacterRespawn(12)
		end
	end

	return false, lastReason
end

local function runCollect(opts)
	opts = opts or {}
	local log = opts.log or function(text)
		print("[collect] " .. text)
	end
	local progress = opts.progress or function() end

	if collectionRunning then
		return false, "이미 수집 중입니다."
	end

	local character0, root0 = getCharacter()
	if not character0 then
		return false, "캐릭터가 없습니다. 스폰된 뒤 다시 시도하세요."
	end

	local remote = getCollectRemote()
	if not remote then
		return false, "FoundUncollectedSkin 리모트가 없습니다. 이 place 에서는 수집할 수 없습니다."
	end

	if opts.sweep then
		local swept = requestStreamSweep(120)
		if swept > 0 then
			log(string.format("스트리밍 훑기 — %d개 지점 요청", swept))
		end
		task.wait(0.4)
	end

	local container = getUncollectedContainer(3)
	if not container then
		return false, "이 place 에는 workspace.UncollectedSkins 가 없습니다."
	end

	waitForCollectionsLoaded(15)

	-- 게임 모드 place(Hide and Seek / Juice Party)에서 라운드 중간에 합류하면
	-- InactiveSpawn 스펙테이터 상태라 서버가 수집을 거부한다. 라운드가 시작되어
	-- 새 캐릭터가 스폰될 때까지 기다린다 (최대 8분: 라운드 4~5분 + 루프 대기).
	local waitStartedAt = os.clock()
	local waitNextNotice = nil
	while isWaitingForRound() and os.clock() - waitStartedAt < 480 do
		if not waitNextNotice then
			waitNextNotice = 30
			log("라운드 대기(스펙테이터) 상태 — 라운드가 시작되면 수집합니다.")
		elseif os.clock() - waitStartedAt >= waitNextNotice then
			waitNextNotice = waitNextNotice + 30
			log(string.format("라운드 시작 대기 중… %d초 경과", math.floor(os.clock() - waitStartedAt)))
		end
		task.wait(0.5)
	end

	-- 라운드 시작 직후 새 캐릭터 스폰(고정 해제)을 잠시 기다린다.
	local spawnDeadline = os.clock() + 15
	repeat
		character0, root0 = getCharacter()
		if character0 and root0 and not root0.Anchored then
			break
		end
		task.wait(0.25)
	until os.clock() >= spawnDeadline

	if isWaitingForRound() or not character0 or not root0 or root0.Anchored then
		return false, "라운드 대기 상태가 풀리지 않았습니다. 라운드 시작 후 다시 시도하세요."
	end

	-- 라운드 시작 시점 이후에 대상을 다시 고른다 (Juice Party 는 시작 시 자기 팀 쪽
	-- 스킨을 지하로 숨기므로 대기 전 목록은 위치가 틀리다).
	local targets = buildTargets(container, true)
	if #targets == 0 then
		if #container:GetChildren() == 0 then
			return false, "이 place 에는 수집할 스킨이 없습니다."
		end
		return false, "이 place 의 스킨은 이미 전부 보유 중입니다."
	end

	local origin = root0.CFrame
	collectionRunning = true
	progress(0)
	log(string.format("대상 %d개 — 수집을 시작합니다.", #targets))

	local done = 0
	local failed = {}

	for index = 1, #targets do
		local item = targets[index]

		-- 라운드가 끝나 대기 상태로 돌아갔으면 다음 라운드 시작을 기다린다.
		if isWaitingForRound() then
			log("라운드가 끝났습니다 — 다음 라운드 시작을 기다립니다.")
			local roundWaitStart = os.clock()
			while isWaitingForRound() and os.clock() - roundWaitStart < 480 do
				task.wait(0.5)
			end
			local spawnWait = os.clock() + 15
			repeat
				task.wait(0.25)
				character0, root0 = getCharacter()
			until os.clock() >= spawnWait or (character0 and root0 and not root0.Anchored)
			item = container:FindFirstChild(item.Name) or item
		end

		if not getCharacter() and not waitForCharacterRespawn(12) then
			log("캐릭터가 돌아오지 않아 중단합니다.")
			break
		end
		if not item.Parent then
			item = container:FindFirstChild(item.Name) or item
		end

		local okCollect, reason = collectOne(item, remote)
		if okCollect then
			done = done + 1
			log(string.format("[%d/%d] %s  획득", index, #targets, item.Name))
		else
			failed[#failed + 1] = item.Name
			log(string.format("[%d/%d] %s  실패 — %s", index, #targets, item.Name, tostring(reason)))
		end

		progress(index / #targets)

		if opts.delayMs and opts.delayMs > 0 then
			task.wait(opts.delayMs / 1000)
		end
	end

	if opts.restore and character0.Parent and character0 == LocalPlayer.Character then
		pcall(function()
			character0:PivotTo(origin)
		end)
		log("원래 위치로 복귀했습니다.")
	end

	collectionRunning = false

	local summary = string.format("%d개 획득", done)
	if #failed > 0 then
		summary = summary .. string.format(", %d개 실패 (%s)", #failed, table.concat(failed, ", "))
	end
	log("완료 — " .. summary)
	return true, summary
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 텔레포트 큐에 넣을 자동 수집 코드 (queue_on_teleport)
--
-- 실행기 readfile 로 이 파일을 읽을 수 없으므로(경로 제한) 필요한 로직을 내장한다.
-- 위 collectOne 과 같은 규칙: PivotTo → 정착 대기 → InvokeServer, 최대 3회.
-- ─────────────────────────────────────────────────────────────────────────────
local AUTO_COLLECT_SOURCE = [==[
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local P = Players.LocalPlayer

-- queue_on_teleport 로 실행된 스크립트는 도착 직후 LocalPlayer 가 아직 없을 수 있다.
-- (Hide and Seek 도착 시 실측: Players.LocalPlayer == nil 상태로 실행되어 isOwned 가 죽었다)
if not P then
	for _ = 1, 120 do
		task.wait(0.5)
		P = Players.LocalPlayer
		if P then
			break
		end
	end
end

if not P then
	print("[staycation auto-collect] LocalPlayer 가 없어 건너뜁니다.")
	return
end

local function notify(text, duration)
	pcall(function()
		StarterGui:SetCore("SendNotification", {
			Title = "자동 수집",
			Text = text,
			Duration = duration or 8,
		})
	end)
	print("[staycation auto-collect] " .. text)
end

-- UncollectedSkins 가 스트리밍으로 늦게 올 수 있으므로 최대 45초 기다린다.
local container = nil
for _ = 1, 90 do
	container = workspace:FindFirstChild("UncollectedSkins")
	if container then
		break
	end
	task.wait(0.5)
end

if not container then
	notify("이 place 에는 UncollectedSkins 가 없습니다. 수집을 건너뜁니다.")
	return
end

local remote = nil
for _ = 1, 60 do
	local systems = ReplicatedStorage:FindFirstChild("PlayerSystems")
	local collection = systems and systems:FindFirstChild("SkinCollectionSystem")
	local events = collection and collection:FindFirstChild("Events")
	remote = events and events:FindFirstChild("FoundUncollectedSkin")
	if remote then
		break
	end
	task.wait(0.5)
end

if not remote then
	notify("FoundUncollectedSkin 리모트가 없습니다. 수집을 건너뜁니다.")
	return
end

-- 텔레포트 직후에는 SkinCollections 속성(Length, [1..Length]) 이 아직 복제되지 않아
-- 모든 스킨이 "미보유" 로 잡힌다 (실측: Home 도착 직후 49개 전부 대상).
-- Length 가 숫자로 올 때까지 최대 15초 기다린다.
for _ = 1, 30 do
	local folder = P:FindFirstChild("SkinCollections")
	if folder and type(folder:GetAttribute("Length")) == "number" then
		break
	end
	task.wait(0.5)
end

local function getCharacter()
	local character = P.Character
	if not character or not character.Parent then
		return nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil, nil
	end
	local root = character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
	if not root then
		return nil, nil
	end
	return character, root
end

local function isOwned(name)
	local folder = P:FindFirstChild("SkinCollections")
	if not folder then
		return false
	end
	local length = folder:GetAttribute("Length")
	if type(length) ~= "number" then
		return false
	end
	for index = 1, length do
		if folder:GetAttribute(index) == name then
			return true
		end
	end
	return false
end

local function isPermitted(item)
	local raw = item:GetAttribute("UserIDsToAllowCollect")
	if type(raw) ~= "string" then
		return true
	end
	local ok, list = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	if not ok or type(list) ~= "table" then
		return true
	end
	return table.find(list, P.UserId) ~= nil
end

-- 게임 모드 place(Hide and Seek / Juice Party) 판별 + 라운드 대기 조건.
-- Hide and Seek: IsJoinedThisGame 이 boolean true.
-- Juice Party: IsJoinedThisGame 이 문자열 "Yes" 이고 IsGameStarted.Value == true.
local function isJoinedGameAttribute()
	local value = P:GetAttribute("IsJoinedThisGame")
	return value == true or value == "Yes"
end

local function isWaitingForRound()
	local environment = ReplicatedStorage:FindFirstChild("EnvironmentSystems")
	if not environment then
		return false
	end
	local juiceParty = environment:FindFirstChild("JuicePartyGameSystem")
	local hideAndSeek = environment:FindFirstChild("HideAndSeekGameSystem")
	if not juiceParty and not hideAndSeek then
		return false
	end
	if not isJoinedGameAttribute() then
		return true
	end
	if juiceParty then
		local configuration = juiceParty:FindFirstChild("Configuration")
		local isGameStarted = configuration and configuration:FindFirstChild("IsGameStarted")
		if isGameStarted and isGameStarted.Value ~= true then
			return true
		end
	end
	return false
end

-- 라운드 중간에 합류하면 캐릭터가 InactiveSpawn 으로 고정되어
-- (root.Anchored, IsJoinedThisGame 이 "No"/nil) 서버가 같은 자리에서도 수집을
-- 거부한다(실측: Hide and Seek Store, Juice Party 둘 다 거부). 라운드가 시작되어
-- 새 캐릭터가 풀릴 때까지 기다린다 — 최대 8분 (라운드 4~5분 + 루프 대기).
if isWaitingForRound() then
	local waited = 0
	local notified = false
	while isWaitingForRound() and waited < 480 do
		if not notified then
			notified = true
			notify("라운드 대기(스펙테이터) 상태 — 라운드가 시작되면 수집합니다.", 8)
		end
		task.wait(0.5)
		waited = waited + 0.5
	end
	if isWaitingForRound() then
		notify("라운드가 시작되지 않아 수집을 건너뜁니다.", 10)
		return
	end
end

-- 라운드 시작 직후 새 캐릭터 스폰(고정 해제)을 기다린다 (최대 30초).
local ready = false
for _ = 1, 60 do
	local character, root = getCharacter()
	if character and root and not root.Anchored then
		ready = true
		break
	end
	task.wait(0.5)
end

if not ready then
	notify("캐릭터가 스폰되지 않아 수집을 건너뜁니다.", 10)
	return
end

-- 대상 목록은 라운드 시작 이후에 만든다. Juice Party 는 라운드 시작 시
-- 자기 팀 쪽 스킨을 CFrame(0,-200,0) 으로 숨기므로(CreateSkinsInMapHandler:
-- OnlyShowSkinsOtherTeamsSide) 지하(Y <= -100) 파트는 건너뛰고 상대 팀 쪽을 잡는다.
local targets = {}
local seen = {}
for _, item in ipairs(container:GetChildren()) do
	if item:IsA("BasePart") and item.Position.Y > -100 and not isOwned(item.Name) and isPermitted(item) and not seen[item.Name] then
		seen[item.Name] = true
		targets[#targets + 1] = item
	end
end

table.sort(targets, function(a, b)
	return a.Name < b.Name
end)

if #targets == 0 then
	if #container:GetChildren() == 0 then
		notify("이 place 에는 수집할 스킨이 없습니다.")
	else
		notify("이 place 의 스킨은 이미 전부 보유 중입니다.")
	end
	return
end

-- 아이템 근처에서 충돌체와 겹치지 않는 착지 지점을 찾는다.
-- (HumanoidRootPart 속도 >= 1000 또는 위치 크기 > 900 이면 즉시 캐릭터 파괴:
--  CharacterModelHandler:EnableBlowAwayPrevention(1000, 900).
--  메시·욕조·계단과 겹친 채 순간이동하면 물리 솔버가 튕겨내며 15000+ 속도로 죽는다.)
local function findClearApproach(item, character)
	local torso = character and character:FindFirstChild("Torso")
	local torsoSize = (torso and torso.Size) or Vector3.new(2, 4.5, 2)
	local halfHeight = torsoSize.Y / 2

	local probe = Instance.new("Part")
	probe.Name = "__StaycationProbe"
	probe.Size = torsoSize + Vector3.new(0.25, 0.25, 0.25)
	probe.Anchored = true
	probe.CanCollide = false
	probe.CanTouch = false
	probe.CanQuery = false
	probe.Massless = true
	probe.Transparency = 1
	probe.Parent = workspace

	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { probe, character, item.Parent or workspace }
	params.MaxParts = 60

	local function isClear(position)
		probe.CFrame = CFrame.new(position)
		local ok, hits = pcall(function()
			return workspace:GetPartsInPart(probe, params)
		end)
		if not ok then
			return false
		end
		for _, hit in ipairs(hits) do
			if hit:IsA("BasePart") and hit.CanCollide then
				return false
			end
		end
		return true
	end

	local base = item.Position
	local candidates = {}

	for step = 0, 14 do
		candidates[#candidates + 1] = base + Vector3.new(0, halfHeight + 0.15 + step * 0.5, 0)
	end

	for radius = 2, 12 do
		for angleIndex = 0, 15 do
			local angle = angleIndex * math.pi / 8
			local dx = math.cos(angle) * radius
			local dz = math.sin(angle) * radius
			for _, dy in ipairs({ halfHeight + 0.15, halfHeight + 0.8, halfHeight + 1.8, halfHeight + 3.2 }) do
				candidates[#candidates + 1] = base + Vector3.new(dx, dy, dz)
			end
		end
	end

	table.sort(candidates, function(a, b)
		return (a - base).Magnitude < (b - base).Magnitude
	end)

	local best = nil
	for _, candidate in ipairs(candidates) do
		if (candidate - base).Magnitude > 17 then
			break
		end
		if isClear(candidate) then
			best = candidate
			break
		end
	end

	probe:Destroy()
	return best
end

local function waitForCharacterRespawn(maxSeconds)
	local deadline = os.clock() + (maxSeconds or 12)
	repeat
		local character, root = getCharacter()
		if character and root and not root.Anchored then
			return true
		end
		task.wait(0.25)
	until os.clock() >= deadline
	local character, root = getCharacter()
	return character ~= nil and root ~= nil and not root.Anchored
end

local function collectOne(item)
	if not item or not item.Parent then
		return false, "아이템 없음"
	end
	local lastReason = "알 수 없음"

	for _ = 1, 3 do
		local character = getCharacter()
		if not character or not item.Parent then
			return false, "캐릭터 또는 아이템 없음"
		end

		local goal = findClearApproach(item, character)
		if not goal then
			return false, "안전 접근 지점 없음"
		end

		-- 서버 거리 검사는 복제된 위치로 판정한다 → 0.45초 같은 자리 유지 후 호출.
		local settleUntil = os.clock() + 0.45
		repeat
			local current = getCharacter()
			if not current then
				break
			end
			pcall(function()
				current:PivotTo(CFrame.new(goal))
			end)
			RunService.Heartbeat:Wait()
		until os.clock() >= settleUntil

		local current, currentRoot = getCharacter()
		if not current then
			lastReason = "캐릭터 사망"
		else
			local distance = (currentRoot.Position - item.Position).Magnitude
			if distance <= 13 then
				local ok, result = pcall(function()
					return remote:InvokeServer(item)
				end)
				if ok and result then
					return true
				end
				task.wait(0.4)
				if isOwned(item.Name) then
					return true
				end
				lastReason = ok and string.format("서버 거부 (거리 %.1f)", distance) or tostring(result)
			else
				lastReason = string.format("접근 실패 (거리 %.1f)", distance)
			end
		end

		if not getCharacter() then
			if not waitForCharacterRespawn(12) then
				return false, "캐릭터 재스폰 대기 시간 초과"
			end
		end
		task.wait(0.1)
	end

	return false, lastReason
end

local character0, root0 = getCharacter()
local origin = root0 and root0.CFrame

notify(string.format("대상 %d개 — 수집을 시작합니다.", #targets), 6)

local done = 0
local failed = {}
for _, entry in ipairs(targets) do
	-- 라운드가 끝나 대기 상태로 돌아갔으면 다음 라운드 시작을 기다린다.
	if isWaitingForRound() then
		notify("라운드가 끝났습니다 — 다음 라운드 시작을 기다립니다.", 6)
		local roundWaited = 0
		while isWaitingForRound() and roundWaited < 480 do
			task.wait(0.5)
			roundWaited = roundWaited + 0.5
		end
		local roundReady = false
		for _ = 1, 60 do
			local character, root = getCharacter()
			if character and root and not root.Anchored then
				roundReady = true
				break
			end
			task.wait(0.5)
		end
		if not roundReady then
			notify("다음 라운드가 시작되지 않아 남은 스킨 수집을 건너뜁니다.", 10)
			break
		end
	end
	-- 라운드 대기 중 파트가 교체됐을 수 있으니 이름으로 다시 찾는다.
	-- (Juice Party 는 라운드마다 팀이 바뀌어 보이는 쪽 파트가 달라질 수 있다)
	local item = container:FindFirstChild(entry.Name) or entry
	if item.Position.Y <= -100 then
		item = nil
		for _, candidate in ipairs(container:GetChildren()) do
			if candidate.Name == entry.Name and candidate:IsA("BasePart") and candidate.Position.Y > -100 then
				item = candidate
				break
			end
		end
	end
	if not item or not item.Parent then
		failed[#failed + 1] = entry.Name
		continue
	end
	if not getCharacter() and not waitForCharacterRespawn(12) then
		failed[#failed + 1] = entry.Name
		break
	end
	local okCollect = collectOne(item)
	if okCollect then
		done = done + 1
	else
		failed[#failed + 1] = entry.Name
	end
	task.wait(0.12)
end

if origin and character0 and character0.Parent and character0 == P.Character then
	pcall(function()
		character0:PivotTo(origin)
	end)
end

if #failed == 0 then
	notify(string.format("%d개 획득 완료.", done), 10)
else
	notify(string.format("%d개 획득, %d개 실패 (%s)", done, #failed, table.concat(failed, ", ")), 12)
end
]==]

-- 내장 문자열의 이스케이프가 깨지면 조용히 실패하므로 여기서 한 번 컴파일해 본다.
local compiledAutoCollect, autoCollectCompileError = loadstring(AUTO_COLLECT_SOURCE)
if not compiledAutoCollect then
	warn("내장 자동 수집 코드 컴파일 실패: " .. tostring(autoCollectCompileError))
end

local function queueAutoForTeleport()
	if not state.autoCollect then
		return ""
	end
	if type(queue_on_teleport) ~= "function" then
		return " · queue_on_teleport 미지원"
	end
	local ok = pcall(function()
		queue_on_teleport(AUTO_COLLECT_SOURCE)
	end)
	if not ok then
		return " · 자동 수집 예약 실패"
	end
	return " · 도착 후 자동 수집 예약"
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 플레이어 날리기 (Push 리모트)
--
-- ReplicatedStorage.CharacterSkins.Assets.Events.Push:FireServer(target, velocity, direction)
--   서버 검증: target/호출자 Torso 존재, 호출자 스킨 쿨다운 0.01s, 두 Torso 거리 <= 20.
--   통과 시 target 클라이언트로 clamp(velocity + PushPower, 0, 55) 와 direction 을 그대로 전달.
--   target 클라이언트는 direction * (수치 - MinPushed) 를 Torso:ApplyImpulse 로 적용.
-- ─────────────────────────────────────────────────────────────────────────────
local flingState = {
	targetName = nil,
	power = 2,
	upBias = 1.5,
	repeatFling = false,
	returnAfterFling = true,
	token = 0,
}

-- 드롭다운 표시 라벨("디스플레이 (@닉)") ↔ 실제 계정 Name 매핑
local flingLabelToName = {}
local flingNameToLabel = {}

local flingLog = function(text)
	print("[fling] " .. text)
end

local function playerOptionLabel(player)
	return string.format("%s (@%s)", player.DisplayName, player.Name)
end

local function formatPlayer(player)
	if not player then
		return "?"
	end
	return playerOptionLabel(player)
end

local function getPushEvent()
	local skins = ReplicatedStorage:FindFirstChild("CharacterSkins")
	local assets = skins and skins:FindFirstChild("Assets")
	local events = assets and assets:FindFirstChild("Events")
	return events and events:FindFirstChild("Push")
end

local function getTargetTorso(targetPlayer)
	local character = targetPlayer.Character
	local torso = character and character:FindFirstChild("Torso")
	if torso and torso:IsDescendantOf(workspace) then
		return torso
	end
	return nil
end

local function resolveTargetPlayer()
	local name = flingState.targetName
	if not name then
		return nil
	end
	local player = Players:FindFirstChild(name)
	if player and player:IsA("Player") then
		return player
	end
	return nil
end

local function flingOnce(targetPlayer)
	local push = getPushEvent()
	if not push then
		return false, "Push 리모트를 찾지 못했습니다."
	end
	if not targetPlayer then
		return false, "대상 플레이어가 없습니다."
	end

	local torso = getTargetTorso(targetPlayer)
	if not torso then
		return false, "대상의 Torso 가 아직 로드되지 않았습니다."
	end

	local character, root = getCharacter()
	if not character or not root then
		return false, "내 캐릭터가 없습니다."
	end

	local torsoPos = torso.Position
	local myPos = root.Position
	local originCFrame = root.CFrame
	local movedForFling = false

	-- 서버는 두 Torso 거리 20스터드 초과면 조용히 버린다 → 6스터드 옆으로 붙는다.
	local flatOffset = Vector3.new(myPos.X - torsoPos.X, 0, myPos.Z - torsoPos.Z)
	if flatOffset.Magnitude < 1 then
		flatOffset = Vector3.new(6, 0, 0)
	else
		flatOffset = flatOffset.Unit * 6
	end
	local standPos = torsoPos + flatOffset + Vector3.new(0, 1.5, 0)

	if (myPos - torsoPos).Magnitude > 16 then
		movedForFling = true
		pcall(function()
			character:PivotTo(CFrame.new(standPos))
		end)
		task.wait(0.15) -- 이동이 서버에 복제될 시간

		local _, movedRoot = getCharacter()
		if not movedRoot then
			return false, "캐릭터가 사라졌습니다."
		end
		root = movedRoot
		myPos = root.Position

		-- 복제가 아직 안 닿았으면 한 번 더 붙인다.
		if (myPos - torsoPos).Magnitude > 19 then
			pcall(function()
				character:PivotTo(CFrame.new(standPos))
			end)
			task.wait(0.15)
			local _, movedRoot2 = getCharacter()
			if movedRoot2 then
				root = movedRoot2
				myPos = root.Position
			end
		end
	end

	local torsoNow = getTargetTorso(targetPlayer)
	if torsoNow then
		torsoPos = torsoNow.Position
	end

	-- 방향 = 내 쪽에서 대상을 향하는 수평 방향 + 위쪽 성분. 수평 오프셋이 없으면 +X.
	local flat = Vector3.new(torsoPos.X - myPos.X, 0, torsoPos.Z - myPos.Z)
	if flat.Magnitude < 0.01 then
		flat = Vector3.new(1, 0, 0)
	else
		flat = flat.Unit
	end
	local direction = (flat + Vector3.new(0, flingState.upBias, 0)).Unit

	-- velocity 55 + PushPower → clamp 55. direction 은 크기 검사가 없으므로 power 로 배율을 준다.
	local ok, err = pcall(function()
		push:FireServer(targetPlayer, 55, direction * flingState.power)
	end)

	-- 발사 후 제자리 복귀: 접근용으로 이동했을 때만 원래 있던 자리로 되돌아간다.
	-- FireServer 직후 바로 PivotTo 하면 서버 거리 검사(<=20)가 멀어진 위치로 판정해
	-- 발사가 버려질 수 있으므로, 서버가 근접 거리에서 판정할 시간(0.25초)을 준 뒤 복귀한다.
	local returnedNote = ""
	if movedForFling and flingState.returnAfterFling then
		task.wait(ok and 0.25 or 0.05)
		local backCharacter, backRoot = getCharacter()
		if backCharacter and backRoot then
			pcall(function()
				backCharacter:PivotTo(originCFrame)
			end)
			task.wait(0.05)
			returnedNote = " · 제자리 복귀"
		end
	end

	if not ok then
		return false, "Push 호출 오류: " .. tostring(err)
	end

	return true, string.format(
		"%s 발사 — power %.1f, 위로 %.1f, 거리 %.1f%s",
		formatPlayer(targetPlayer),
		flingState.power,
		flingState.upBias,
		(myPos - torsoPos).Magnitude,
		returnedNote
	)
end

local function setFlingRepeat(enabled)
	flingState.token = flingState.token + 1
	flingState.repeatFling = enabled == true

	if not enabled then
		flingLog("연속 발사 중지")
		return
	end

	local token = flingState.token
	flingLog(string.format("연속 발사 시작 — power %.1f, 위로 %.1f", flingState.power, flingState.upBias))

	task.spawn(function()
		local lastMessage = nil

		while flingState.repeatFling and flingState.token == token do
			local target = resolveTargetPlayer()
			if not target then
				if lastMessage ~= "no-target" then
					flingLog("대상이 없습니다. 대상 플레이어를 선택하세요.")
					lastMessage = "no-target"
				end
			else
				local ok, message = flingOnce(target)
				if ok then
					if lastMessage ~= "ok" then
						flingLog(message)
						lastMessage = "ok"
					end
				elseif lastMessage ~= message then
					flingLog("실패 — " .. message)
					lastMessage = message
				end
			end

			task.wait(0.18)
		end
	end)
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 관전 — 로컬 카메라를 대상 Humanoid 로 돌린다. 서버 호출 없음, 내 캐릭터는 그대로.
-- ─────────────────────────────────────────────────────────────────────────────
local spectateState = {
	active = false,
	targetName = nil,
	targetLabel = nil,
	previousSubject = nil,
	previousCameraType = nil,
	connections = {},
}

local function getPlayerHumanoid(player)
	local character = player and player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		return humanoid
	end
	return nil
end

local function settleSpectateSubject(targetPlayer)
	local humanoid = getPlayerHumanoid(targetPlayer)
	if not humanoid then
		return false
	end
	local camera = workspace.CurrentCamera
	camera.CameraType = Enum.CameraType.Custom
	camera.CameraSubject = humanoid
	return true
end

local function stopSpectate(silent)
	local wasActive = spectateState.active
	for _, connection in ipairs(spectateState.connections) do
		pcall(function()
			connection:Disconnect()
		end)
	end
	table.clear(spectateState.connections)

	local previousSubject = spectateState.previousSubject
	local previousCameraType = spectateState.previousCameraType
	spectateState.active = false
	spectateState.targetName = nil
	spectateState.targetLabel = nil
	spectateState.previousSubject = nil
	spectateState.previousCameraType = nil

	if not wasActive then
		return false, "관전 중이 아닙니다."
	end

	pcall(function()
		local camera = workspace.CurrentCamera
		local subject = previousSubject
		if not (subject and subject.Parent) then
			-- 내 캐릭터가 리스폰 등으로 바뀌었으면 현재 내 카메라 대상을 쓴다.
			local character = LocalPlayer.Character
			subject = character
				and (character:FindFirstChild("CameraSubjectPart") or character:FindFirstChildOfClass("Humanoid"))
				or nil
		end
		camera.CameraType = previousCameraType or Enum.CameraType.Custom
		camera.CameraSubject = subject
	end)

	if not silent then
		flingLog("관전 종료 — 내 캐릭터로 카메라 복귀")
	end
	return true, "관전을 종료했습니다."
end

local function startSpectate(targetPlayer)
	if not targetPlayer or not targetPlayer:IsA("Player") then
		return false, "관전할 대상 플레이어가 없습니다."
	end
	if targetPlayer == LocalPlayer then
		return false, "자기 자신은 관전할 수 없습니다."
	end
	if not getPlayerHumanoid(targetPlayer) then
		return false, string.format("%s 의 캐릭터가 아직 로드되지 않았습니다.", formatPlayer(targetPlayer))
	end

	if spectateState.active then
		stopSpectate(true)
	end

	local label = formatPlayer(targetPlayer)
	local camera = workspace.CurrentCamera
	spectateState.active = true
	spectateState.targetName = targetPlayer.Name
	spectateState.targetLabel = label
	spectateState.previousSubject = camera.CameraSubject
	spectateState.previousCameraType = camera.CameraType

	-- 대상이 리스폰하면 새 Humanoid 로 다시 붙는다.
	table.insert(spectateState.connections, targetPlayer.CharacterAdded:Connect(function(character)
		if not spectateState.active or spectateState.targetName ~= targetPlayer.Name then
			return
		end
		task.spawn(function()
			local humanoid = character:WaitForChild("Humanoid", 10)
			if humanoid and spectateState.active and spectateState.targetName == targetPlayer.Name then
				pcall(function()
					local cam = workspace.CurrentCamera
					cam.CameraType = Enum.CameraType.Custom
					cam.CameraSubject = humanoid
				end)
			end
		end)
	end))

	-- 대상이 서버에서 나가면 자동 종료. (Player 인스턴스 속성 접근을 피하려 라벨은 미리 저장)
	table.insert(spectateState.connections, targetPlayer.AncestryChanged:Connect(function(_, parent)
		if parent == nil and spectateState.active and spectateState.targetName == targetPlayer.Name then
			local departedLabel = spectateState.targetLabel or label
			stopSpectate(true)
			flingLog(tostring(departedLabel) .. " 퇴장 — 관전 자동 종료")
		end
	end))

	if not settleSpectateSubject(targetPlayer) then
		stopSpectate(true)
		return false, "관전 시작 실패 — 대상 Humanoid 를 찾지 못했습니다."
	end

	flingLog("관전 시작 — " .. label)
	return true, label .. " 관전 중"
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 이동 — 속도 · 점프력 · 비행
--   게임 커스텀 컨트롤러(CharacterMovementHandler)는 Humanoid.WalkSpeed 를 쓰지
--   않고 레그 앵커(LegBasePos) + 레그 스텝으로 몸을 끌고 다닌다. 그래서:
--     · 속도 = RenderStepped 에서 MoveDirection 수평 방향으로 PivotTo 누적
--       (실측 보정: 실제 ≈ 0.94*cmd − 19.5, 0.4초 창 단위 trim 으로 보정)
--     · 점프력 = SkinModule.JumpPower (기본 13, 높이 ∝ 값²)
--     · 비행 = 레그 타깃 BulkMove 등록 + 몸통 속도 구동 + 카메라 응시 (걷기와 같은 복제 경로)
--     · 노클립 = 매 스텝 캐릭터 전 파츠 CanCollide=false 강제 (꺼지면 시작 전 맵대로 복원)
--     · 속도 loop 는 기본 OFF — 이동 탭 '이동 속도 적용' 토글을 켤 때만 돈다.
--       기본 ON 이면 게임 레그 컨트롤러와 싸워 이동감이 어색해졌다(2026-12-23 수정).
--   BodyGyro/BodyVelocity 는 만들지 않는다 — 안티치트 1번 검사가 그 둘만 본다.
-- ─────────────────────────────────────────────────────────────────────────────
local UserInputService = game:GetService("UserInputService")

local moveState = {
	speedEnabled = false,
	walkSpeed = 16,
	jumpPower = 13,
	flySpeed = 80,
	jumpDirty = false,
	flyToggle = nil,
	noclipEnabled = false,
	noclipToggle = nil,
}

local noclipState = {
	active = false,
	connection = nil,
	character = nil,
	savedCanCollide = nil,
}

local moveLog = function(text)
	print("[move] " .. text)
end

local function getMovementHandler(character)
	if not character then
		return nil
	end

	local systems = getPlayerSystems()
	local characterSystems = systems and systems:FindFirstChild("CharacterSystems")
	local movementSystem = characterSystems and characterSystems:FindFirstChild("MovementSystem")
	local modules = movementSystem and movementSystem:FindFirstChild("Modules")
	local moduleScript = modules and modules:FindFirstChild("CharacterMovementHandler")
	if not moduleScript then
		return nil
	end

	local ok, module = pcall(require, moduleScript)
	if not ok or type(module) ~= "table" then
		return nil
	end

	for _, key in ipairs({ "get", "Get" }) do
		local accessor = module[key]
		if type(accessor) == "function" then
			local okGet, handler = pcall(accessor, character)
			if okGet and type(handler) == "table" then
				return handler
			end
		end
	end

	return nil
end

local function applyJumpPower()
	local character = LocalPlayer.Character
	local handler = getMovementHandler(character)
	local skin = handler and handler.SkinModule
	if type(skin) ~= "table" then
		return false
	end

	local value = math.clamp(moveState.jumpPower, 1, 100)
	local ok = pcall(function()
		skin.JumpPower = value
	end)
	return ok
end

local speedState = {
	character = nil,
	humanoid = nil,
	root = nil,
	handler = nil,
	handlerRetryAt = 0,
	windowPosition = nil,
	windowTime = 0,
	windowDirection = nil,
	trim = 0,
}

-- 실측 모델(테스트 플랫폼, 현재 스킨): 실제 studs/s ≈ 0.94*cmd − 19.5
local SPEED_MODEL_SLOPE = 0.94
local SPEED_MODEL_INTERCEPT = 19.5

local function speedCommandFor(target)
	return (target + SPEED_MODEL_INTERCEPT) / SPEED_MODEL_SLOPE
end

local function isHandlerControllable(handler)
	if not handler then
		return false
	end
	if handler.CanMove == false then
		return false
	end

	local modelHandler = handler.CharacterModelHandler
	if modelHandler and type(modelHandler.IsControllable) == "function" then
		local ok, controllable = pcall(function()
			return modelHandler:IsControllable()
		end)
		if ok and controllable == false then
			return false
		end
	end

	return true
end

local function refreshSpeedCharacter()
	local character = LocalPlayer.Character
	if character == speedState.character then
		return
	end

	speedState.character = character
	speedState.humanoid = character and character:FindFirstChildOfClass("Humanoid")
	speedState.root = character and character:FindFirstChild("HumanoidRootPart")
	speedState.handler = nil
	speedState.handlerRetryAt = 0
	speedState.windowPosition = nil
	speedState.windowDirection = nil
	speedState.trim = 0
end

local flyState = {
	active = false,
	connection = nil,
	character = nil,
	root = nil,
	legLeft = nil,
	legRight = nil,
	previousCanMove = nil,
	previousControllableTrigger = nil,
	legLeftPos = nil,
	legRightPos = nil,
}

local function stopFly(silent)
	if not flyState.active then
		return false, "비행 중이 아닙니다."
	end

	flyState.active = false
	if flyState.connection then
		pcall(function()
			flyState.connection:Disconnect()
		end)
		flyState.connection = nil
	end

	local character = flyState.character
	local root = flyState.root
	if root then
		pcall(function()
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end)
	end
	local legLeft = flyState.legLeft
	local legRight = flyState.legRight

	local handler = character and getMovementHandler(character)
	if handler then
		pcall(function()
			handler.CanMove = flyState.previousCanMove ~= false
			handler.IsControllableTriggerLocked = nil
			handler:SetControllableTrigger(flyState.previousControllableTrigger ~= false)
		end)
	end
	local torso = character and character:FindFirstChild("Torso")
	if torso then
		pcall(function()
			torso.AssemblyLinearVelocity = Vector3.zero
			torso.AssemblyAngularVelocity = Vector3.zero
		end)
	end

	-- 안전 착지: 아래로 레이캐스트해서 지면 위로 내려놓고 레그 앵커를 지면으로 옮긴다.
	if character and character.Parent and root and root.Parent then
		pcall(function()
			local rayParams = RaycastParams.new()
			rayParams.FilterDescendantsInstances = { character }
			rayParams.FilterType = Enum.RaycastFilterType.Exclude
			local hit = workspace:Raycast(root.Position, Vector3.new(0, -600, 0), rayParams)
			if not hit then
				return
			end

			local landing = hit.Position + Vector3.new(0, 3.5, 0)
			character:PivotTo(CFrame.new(landing) * character:GetPivot().Rotation)

			if handler and type(handler.LegBasePos) == "function" then
				if handler.LeftLegBase then
					handler:LegBasePos(handler.LeftLegBase, hit.Position)
				end
				if handler.RightLegBase then
					handler:LegBasePos(handler.RightLegBase, hit.Position)
				end
			end
		end)
	end

	flyState.character = nil
	flyState.root = nil
	flyState.legLeft = nil
	flyState.legRight = nil
	flyState.previousCanMove = nil
	flyState.previousControllableTrigger = nil
	flyState.legLeftPos = nil
	flyState.legRightPos = nil
	noclipState.savedCanCollide = nil
	-- 비행 중 이동 거리로 속도 trim 이 오염되지 않게 측정 창과 trim 초기화
	speedState.trim = 0
	speedState.windowPosition = nil
	speedState.windowDirection = nil

	if moveState.flyToggle then
		pcall(function()
			moveState.flyToggle:Set(false, true)
		end)
	end

	if not silent then
		moveLog("비행 종료 — 지면으로 착지하고 이동 상태를 복원했습니다.")
	end
	return true, "비행을 종료했습니다."
end

-- 노클립: 캐릭터 전 파츠 CanCollide=false. 게임/서버가 매 프레임 되돌릴 수 있어 매 스텝 강제한다.
-- 저장(map)은 시뮬레이션 시작 전에 1회만 채우고, 끄면 맵대로 복원한다(맵에 없는 부분은 건드리지 않음).
local restoreNoclip
local function applyNoclip(character)
	if not character then
		return false, "캐릭터가 없습니다. 스폰된 뒤 다시 시도하세요."
	end
	if noclipState.active and noclipState.character == character then
		return true, "이미 노클립 중입니다."
	end
	if noclipState.active then
		pcall(function()
			restoreNoclip(true)
		end)
	end
	noclipState.savedCanCollide = {}
	for _, descendant in ipairs(character:GetDescendants()) do
		if descendant:IsA("BasePart") and noclipState.savedCanCollide[descendant] == nil then
			noclipState.savedCanCollide[descendant] = descendant.CanCollide
		end
	end
	noclipState.character = character
	noclipState.active = true
	moveState.noclipEnabled = true
	pcall(function()
		for part in pairs(noclipState.savedCanCollide) do
			if part.Parent then
				part.CanCollide = false
			end
		end
	end)
	if noclipState.connection then
		pcall(function()
			noclipState.connection:Disconnect()
		end)
		noclipState.connection = nil
	end
	noclipState.connection = RunService.Stepped:Connect(function()
		if not noclipState.active then
			return
		end
		local current = noclipState.character
		if not (current and current.Parent) then
			pcall(function()
				restoreNoclip(true)
			end)
			return
		end
		if moveState.noclipEnabled ~= true then
			return
		end
		for _, descendant in ipairs(current:GetDescendants()) do
			if descendant:IsA("BasePart") then
				if noclipState.savedCanCollide[descendant] == nil then
					noclipState.savedCanCollide[descendant] = descendant.CanCollide
				end
				if descendant.CanCollide then
					descendant.CanCollide = false
				end
			end
		end
	end)
	return true, "노클립을 켰습니다."
end

restoreNoclip = function(silent)
	local wasActive = noclipState.active
	if noclipState.connection then
		pcall(function()
			noclipState.connection:Disconnect()
		end)
		noclipState.connection = nil
	end
	if noclipState.savedCanCollide then
		for part, wasCollide in pairs(noclipState.savedCanCollide) do
			pcall(function()
				if part.Parent then
					part.CanCollide = wasCollide
				end
			end)
		end
		noclipState.savedCanCollide = nil
	end
	noclipState.character = nil
	noclipState.active = false
	moveState.noclipEnabled = false
	if moveState.noclipToggle then
		pcall(function()
			moveState.noclipToggle:Set(false, true)
		end)
	end
	if not silent and wasActive then
		moveLog("노클립 종료 — 충돌을 복원했습니다.")
	end
	return wasActive, "노클립을 종료했습니다."
end

local function setNoclip(enabled)
	if enabled then
		local character = LocalPlayer and LocalPlayer.Character
		if not character then
			moveLog("노클립 실패 — 캐릭터가 없습니다. 스폰된 뒤 다시 시도하세요.")
			if moveState.noclipToggle then
				pcall(function()
					moveState.noclipToggle:Set(false, true)
				end)
			end
			return false, "캐릭터가 없습니다."
		end
		local ok, message = applyNoclip(character)
		if ok then
			moveLog("노클립 켜짐 — 캐릭터가 벽을 통과합니다.")
		else
			moveLog("노클립 실패 — " .. tostring(message))
		end
		return ok, message
	end
	local ok, message = restoreNoclip()
	if ok then
		moveLog("노클립 꺼짐 — 충돌을 복원했습니다.")
	end
	return ok, message
end

-- 게임 자체 복제 이동 경로: 프레임마다 등록분을 workspace:BulkMoveTo 로 적용한다(PostSimulation).
-- Model/Part:BulkMoveTo 는 이 executor 에서 막혀 있어 핸들러 모듈 경유로 쓴다.
local BulkMoveHandler = nil
pcall(function()
	BulkMoveHandler = require(ReplicatedStorage:WaitForChild("Libraries"):WaitForChild("BulkMoveHandler", 10))
end)

local function startFly()
	local character, root = getCharacter()
	if not character or not root then
		return false, "캐릭터가 없습니다. 스폰된 뒤 다시 시도하세요."
	end
	if flyState.active then
		return true, "이미 비행 중입니다."
	end

	local handler = getMovementHandler(character)
	local legLeft = character:FindFirstChild("LeftLegBase")
	local legRight = character:FindFirstChild("RightLegBase")

	flyState.previousCanMove = true
	if handler then
		flyState.previousCanMove = handler.CanMove ~= false
		pcall(function()
			handler.CanMove = false
		end)
	end
	-- 걷기 때와 같은 복제 경로로만 움직인다: 핸들러를 잠그고 레그 타깃 + 몸통 속도를 구동한다.
	-- 몸통/세그먼트를 직접 BulkMove/PivotTo 하면 로컬에만 보이고 다른 클라이언트에 복제되지 않는다(관찰자 테스트).
	-- 레그베이스만 등록하면 몸통은 소켓이 못 끌어올려 떨어지고, 몸통 속도만 주면 레그 타깃에 묶여 뜨지 않는다.
	if handler then
		flyState.previousControllableTrigger = handler.ControllableTrigger
		pcall(function()
			handler:SetControllableTrigger(false)
			handler:LockControllableTrigger()
		end)
	end
	local function currentLegPos(part)
		if handler and part then
			local okPos, pos = pcall(function()
				return handler:LegBasePos(part)
			end)
			if okPos and pos then
				return pos
			end
		end
		return part and part.Position or nil
	end
	flyState.legLeftPos = currentLegPos(legLeft)
	flyState.legRightPos = currentLegPos(legRight)

	flyState.active = true
	flyState.character = character
	flyState.root = root
	flyState.legLeft = legLeft
	flyState.legRight = legRight

	flyState.connection = RunService.RenderStepped:Connect(function(dt)
		if not flyState.active then
			return
		end
		if not (character.Parent and root.Parent) then
			stopFly(true)
			return
		end

		local camera = workspace.CurrentCamera
		local cameraCFrame = camera and camera.CFrame
		if not cameraCFrame then
			return
		end

		local direction = Vector3.new(0, 0, 0)
		if UserInputService:IsKeyDown(Enum.KeyCode.W) then
			direction = direction + cameraCFrame.LookVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) then
			direction = direction - cameraCFrame.LookVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) then
			direction = direction + cameraCFrame.RightVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) then
			direction = direction - cameraCFrame.RightVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.Space) then
			direction = direction + Vector3.new(0, 1, 0)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then
			direction = direction - Vector3.new(0, 1, 0)
		end

		-- 카메라가 보는 방향으로 몸통 회전 (핸들러 RotateBody 미러, 비행 중에도 적용)
		if handler and cameraCFrame then
			pcall(function()
				local lookFlat = Vector3.new(cameraCFrame.LookVector.X, 0, cameraCFrame.LookVector.Z)
				if lookFlat.Magnitude > 0.01 and handler.Torso then
					local offset = handler.SkinModule.DefaultOrientationOffset
					local facing = (CFrame.lookAt(handler.Torso.Position, handler.Torso.Position + lookFlat))
						* CFrame.Angles(math.rad(offset.X), math.rad(offset.Y), math.rad(offset.Z))
					if handler.Torso.RightLegAlignOrientation then
						handler.Torso.RightLegAlignOrientation.CFrame = facing
					end
					if handler.Torso.LeftLegAlignOrientation then
						handler.Torso.LeftLegAlignOrientation.CFrame = facing
					end
				end
			end)
		end

		if BulkMoveHandler and handler and handler.Torso and flyState.legLeftPos and flyState.legRightPos then
			local moving = direction.Magnitude > 0
			local speed = math.clamp(moveState.flySpeed, 10, 400)
			local velocity = Vector3.zero
			if moving then
				velocity = direction.Unit * speed
				local delta = velocity * dt
				flyState.legLeftPos = flyState.legLeftPos + delta
				flyState.legRightPos = flyState.legRightPos + delta
			end
			pcall(function()
				handler:LegBasePos(handler.LeftLegBase, flyState.legLeftPos)
				handler:LegBasePos(handler.RightLegBase, flyState.legRightPos)
			end)
			BulkMoveHandler:RegisterObjectCFrame(handler.LeftLegBase, CFrame.new(flyState.legLeftPos))
			BulkMoveHandler:RegisterObjectCFrame(handler.RightLegBase, CFrame.new(flyState.legRightPos))
			pcall(function()
				handler.Torso.AssemblyLinearVelocity = velocity
			end)
		elseif direction.Magnitude > 0 then
			local speed = math.clamp(moveState.flySpeed, 10, 400)
			character:PivotTo(character:GetPivot() + direction.Unit * speed * dt)
		end
	end)

	return true, "비행을 시작했습니다."
end

-- 이동 속도 컨트롤러: 게임이 걷고 있을 때만(controllable) 수평 방향으로 PivotTo 누적.
local speedConnection = RunService.RenderStepped:Connect(function(dt)
	if flyState.active or not moveState.speedEnabled then
		speedState.windowPosition = nil
		speedState.windowDirection = nil
		return
	end

	refreshSpeedCharacter()
	local character = speedState.character
	local humanoid = speedState.humanoid
	local root = speedState.root
	if not (character and humanoid and root and character.Parent and root.Parent) then
		return
	end
	if humanoid.Health <= 0 then
		return
	end
	if root.Anchored then
		speedState.windowPosition = nil
		speedState.windowDirection = nil
		return
	end

	local now = os.clock()
	if not speedState.handler and now >= speedState.handlerRetryAt then
		speedState.handler = getMovementHandler(character)
		speedState.handlerRetryAt = now + (speedState.handler and 0 or 0.5)
	end

	local moveDirection = humanoid.MoveDirection
	local flat = Vector3.new(moveDirection.X, 0, moveDirection.Z)
	if flat.Magnitude < 0.05 or not isHandlerControllable(speedState.handler) then
		speedState.windowPosition = nil
		speedState.windowDirection = nil
		return
	end

	local direction = flat.Unit
	local target = math.clamp(moveState.walkSpeed, 4, 400)

	-- 0.4초 창 단위 실측 보정: 실제 이동 속도가 목표와 다르면 trim 을 조금씩 조정.
	if speedState.windowPosition == nil
		or speedState.windowDirection == nil
		or (speedState.windowDirection.X * direction.X + speedState.windowDirection.Z * direction.Z) < 0.98 then
		speedState.windowPosition = root.Position
		speedState.windowTime = now
		speedState.windowDirection = direction
	else
		local elapsed = now - speedState.windowTime
		if elapsed >= 0.4 then
			local delta = root.Position - speedState.windowPosition
			local measured = (delta.X * direction.X + delta.Z * direction.Z) / elapsed
			local errorValue = target - measured
			if math.abs(errorValue) > math.max(1.5, target * 0.08) then
				speedState.trim = math.clamp(speedState.trim + math.clamp(errorValue * 0.5, -10, 10), -30, 45)
			end
			speedState.windowPosition = root.Position
			speedState.windowTime = now
			speedState.windowDirection = direction
		end
	end

	local command = math.max(0, speedCommandFor(target) + speedState.trim)
	local stepDt = math.clamp(dt, 0, 0.1)
	local step = direction * command * stepDt
	if step.Magnitude > 0 then
		character:PivotTo(character:GetPivot() + step)
	end
end)

-- 캐릭터가 새로 스폰되면: 비행 · 노클립 정리 · 점프력 재적용 · 속도 컨트롤러는 자동 재바인딩.
local movementRespawnConnection = LocalPlayer.CharacterAdded:Connect(function(character)
	if flyState.active then
		stopFly(true)
	end
	local wantNoclip = moveState.noclipEnabled == true
	if noclipState.active then
		pcall(function()
			restoreNoclip(wantNoclip)
		end)
	end
	if wantNoclip then
		task.spawn(function()
			local deadline = os.clock() + 6
			repeat
				task.wait(0.1)
			until os.clock() >= deadline or character.Parent ~= nil
			if moveState.noclipEnabled == true and LocalPlayer.Character == character then
				local okNoclip = applyNoclip(character)
				moveLog(okNoclip and "새 캐릭터에 노클립을 다시 적용했습니다." or "새 캐릭터 노클립 재적용 실패.")
			end
		end)
	end

	task.spawn(function()
		local deadline = os.clock() + 6
		repeat
			task.wait(0.1)
		until os.clock() >= deadline or getMovementHandler(character) ~= nil

		if moveState.jumpDirty and automationState.alive then
			applyJumpPower()
		end
	end)
end)

env.__StaycationToolkitCleanup = function()
	automationState.alive = false
	-- 이동 상태 원복: 연속 발사 중지 · 속도 loop 끄기 · 점프력 기본값(13) 복원
	flingState.repeatFling = false
	flingState.token = flingState.token + 1
	moveState.speedEnabled = false
	moveState.jumpDirty = false
	moveState.jumpPower = 13
	applyJumpPower()
	local guard = getgenv().__StaycationHomeGuard
	if guard then
		guard.active = false
		guard.allow = false
	end
	if flyState.active then
		stopFly(true)
	end
	if noclipState.active then
		pcall(function()
			restoreNoclip(true)
		end)
	end
	moveState.noclipEnabled = false
	if spectateState.active then
		stopSpectate(true)
	end
	if speedConnection then
		pcall(function()
			speedConnection:Disconnect()
		end)
		speedConnection = nil
	end
	if movementRespawnConnection then
		pcall(function()
			movementRespawnConnection:Disconnect()
		end)
		movementRespawnConnection = nil
	end
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 텔레포트
-- ─────────────────────────────────────────────────────────────────────────────
local function getZonePart(root)
	if not root then
		return nil
	end
	if root:IsA("BasePart") then
		return root
	end
	for _, descendant in ipairs(root:GetDescendants()) do
		if descendant:IsA("BasePart") then
			return descendant
		end
	end
	return nil
end

local function isAtPlace(placeId)
	return game.PlaceId == placeId
end

local function enterHideAndSeek(mapName, label)
	label = label or (mapName == "Store" and "Hide and Seek Store" or "Hide and Seek")
	if collectionRunning then
		return false, "수집 중입니다. 끝난 뒤에 이동하세요."
	end

	local targetPlace = mapName == "Store" and PLACE.HideAndSeek_Store or PLACE.HideAndSeek_Playground
	if isAtPlace(targetPlace) then
		return false, string.format("이미 %s 에 있습니다.", label)
	end

	local okSkin, skinMessage = ensureValidSkin("HideAndSeek")
	if not okSkin then
		return false, skinMessage
	end

	local play = getModeEvent("HideAndSeek", "Play")
	if not play then
		return false, "HideAndSeekSystem.Events.Play 리모트가 없습니다. 모드 place 안일 수 있습니다."
	end

	local note = queueAutoForTeleport()
	local ok, result = pcall(function()
		return play:InvokeServer(mapName)
	end)
	if not ok then
		return false, "Play 호출 실패: " .. tostring(result)
	end
	if result == false then
		return false, "서버가 입장을 거부했습니다. (스킨 조건: " .. skinMessage .. ")"
	end

	return true, string.format("%s 이동 요청 — 스킨 %s%s", label, skinMessage, note)
end

local function enterJuiceParty()
	if collectionRunning then
		return false, "수집 중입니다. 끝난 뒤에 이동하세요."
	end
	if isAtPlace(PLACE.JuiceParty) then
		return false, "이미 Juice Party 에 있습니다."
	end

	local okSkin, skinMessage = ensureValidSkin("JuiceParty")
	if not okSkin then
		return false, skinMessage
	end

	local play = getModeEvent("JuiceParty", "Play")
	if not play then
		return false, "JuicePartySystem.Events.Play 리모트가 없습니다. 모드 place 안일 수 있습니다."
	end

	local note = queueAutoForTeleport()
	local ok, result = pcall(function()
		return play:InvokeServer(nil)
	end)
	if not ok then
		return false, "Play 호출 실패: " .. tostring(result)
	end
	if result == false then
		return false, "서버가 입장을 거부했습니다."
	end

	return true, string.format("Juice Party 이동 요청 — 스킨 %s%s", skinMessage, note)
end

local function enterToiletBoss()
	if collectionRunning then
		return false, "수집 중입니다. 끝난 뒤에 이동하세요."
	end
	if isAtPlace(PLACE.EdamameMansion) then
		return false, "이미 에도마메 보스전에 있습니다."
	end

	local okSkin, skinMessage = ensureValidSkin("EdamameBossBattle")
	if not okSkin then
		return false, skinMessage
	end

	local cooking = workspace:FindFirstChild("CookingPlaces")
	local wash = cooking and cooking:FindFirstChild("Wash")
	local toilet = wash and wash:FindFirstChild("Toilet")
	local zone = toilet and toilet:FindFirstChild("Zone")
	local part = zone and (zone:FindFirstChild("Part") or getZonePart(zone))
	if not part then
		return false, "변기 Zone 파트를 찾지 못했습니다."
	end

	local character = getCharacter()
	if not character then
		return false, "캐릭터가 없습니다."
	end

	local environment = ReplicatedStorage:FindFirstChild("EnvironmentSystems")
	local toiletSystem = environment and environment:FindFirstChild("ToiletSystem")
	local delay = toiletSystem and tonumber(toiletSystem:GetAttribute("TeleportDelayTime")) or 10

	-- zone.Position 은 회전된 MeshPart 중심이라 변기 메시 충돌체 안이다.
	-- 거기로 PivotTo 하면 물리 솔버가 튕겨내며 BlowAwayPrevention 에 죽는다.
	-- 실제 충돌 형상을 검사해 자유 공간(zone 상단)으로 들어간다.
	local landing = findZoneLanding(part, character)
	if not landing then
		return false, "변기 Zone 안에 안전한 진입 지점을 찾지 못했습니다."
	end

	local note = queueAutoForTeleport()
	pivotAndHold(character, landing, 1.5)

	return true, string.format(
		"변기 안으로 들어갔습니다 (%.1f, %.1f, %.1f) — 약 %.0f초 뒤 에도마메 보스전으로 이동 (스킨 %s)%s",
		landing.X,
		landing.Y,
		landing.Z,
		delay,
		skinMessage,
		note
	)
end

local function enterSmallFarm()
	if collectionRunning then
		return false, "수집 중입니다. 끝난 뒤에 이동하세요."
	end
	if isAtPlace(PLACE.SmallFarm) then
		return false, "이미 Small Farm 에 있습니다."
	end

	local vent = workspace:FindFirstChild("Ventilation")
	local zone = vent and (vent:FindFirstChild("GoTeleportZone") or vent)
	local part = getZonePart(zone)
	if not part then
		return false, "Ventilation GoTeleportZone 파트를 찾지 못했습니다."
	end

	local character = getCharacter()
	if not character then
		return false, "캐릭터가 없습니다."
	end

	local environment = ReplicatedStorage:FindFirstChild("EnvironmentSystems")
	local ventSystem = environment and environment:FindFirstChild("VentilationSystem")
	local delay = ventSystem and tonumber(ventSystem:GetAttribute("TeleportDelayTime")) or 4

	local note = queueAutoForTeleport()
	pcall(function()
		character:PivotTo(CFrame.new(part.Position))
	end)

	return true, string.format(
		"환풍구 안으로 들어갔습니다 — 약 %.0f초 뒤 Small Farm 으로 이동%s",
		delay,
		note
	)
end

-- 쿨러박스 모델/판정 파트는 이름이 일본어다. 문자열이 깨진 환경에서도 찾도록 구조로도 훑는다.
local function findCoolerZone()
	local cooler = workspace:FindFirstChild("クーラーボックス")
	if not cooler then
		for _, child in ipairs(workspace:GetChildren()) do
			if child:IsA("Model") and child:FindFirstChild("SpawnPoint") and child:FindFirstChild("PushTarget") then
				cooler = child
				break
			end
		end
	end
	if not cooler then
		return nil
	end

	local zone = cooler:FindFirstChild("入った判定")
	if zone and zone:IsA("BasePart") then
		return zone
	end
	for _, child in ipairs(cooler:GetChildren()) do
		if child:IsA("BasePart") and child.Name ~= "SpawnPoint" and child.Name ~= "PushTarget" and child.Transparency > 0.9 then
			return child
		end
	end
	return nil
end

local function enterDarkPlaces()
	if collectionRunning then
		return false, "수집 중입니다. 끝난 뒤에 이동하세요."
	end
	if isAtPlace(PLACE.DarkPlaces) then
		return false, "이미 Dark Places 에 있습니다."
	end

	local zone = findCoolerZone()
	if not zone then
		return false, "쿨러박스 입구 파트를 찾지 못했습니다."
	end

	local character = getCharacter()
	if not character then
		return false, "캐릭터가 없습니다."
	end

	local environment = ReplicatedStorage:FindFirstChild("EnvironmentSystems")
	local coolerSystem = environment and environment:FindFirstChild("CoolerBoxSystem")
	local delay = coolerSystem and tonumber(coolerSystem:GetAttribute("TeleportDelayTime")) or 15

	-- Toilet 과 같은 이유로 zone 중앙(메시 내부)이 아니라 충돌 검사를 통과한
	-- 자유 공간으로 들어간다.
	local landing = findZoneLanding(zone, character)
	if not landing then
		return false, "쿨러박스 입구 안에 안전한 진입 지점을 찾지 못했습니다."
	end

	local note = queueAutoForTeleport()
	pivotAndHold(character, landing, 1.5)

	return true, string.format(
		"쿨러박스 안으로 들어갔습니다 (%.1f, %.1f, %.1f) — 최대 %.0f초 뒤 Dark Places 로 이동%s",
		landing.X,
		landing.Y,
		landing.Z,
		delay,
		note
	)
end

local function goHome()
	if collectionRunning then
		return false, "수집 중입니다. 끝난 뒤에 이동하세요."
	end

	local homeId = PLACE.Home
	if isAtPlace(homeId) then
		return false, "이미 Home 입니다."
	end

	local note = queueAutoForTeleport()

	-- 클라이언트에서는 Teleport() 가 동작한다 (SmallFarm → Home 라이브 확인).
	-- TeleportAsync 는 클라이언트에서 "TeleportUnknown must be called from a Server"
	-- 오류로 거부되므로 Teleport 를 먼저 시도하고 Async 는 폴백으로만 둔다.
	local ok, err = pcall(function()
		TeleportService:Teleport(homeId)
	end)
	if ok then
		return true, "Home 으로 이동합니다." .. note
	end

	local okFallback, errFallback = pcall(function()
		TeleportService:TeleportAsync(homeId, { LocalPlayer })
	end)
	if okFallback then
		return true, "Home 으로 이동합니다." .. note
	end

	return false, string.format("Home 텔레포트 실패 — %s / %s", tostring(err), tostring(errFallback))
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 모드 자동화 — Hide and Seek / Juice Party (포인트 수집 · 리워드 자동 구매)
-- ─────────────────────────────────────────────────────────────────────────────
local function automationLog(text)
	text = tostring(text)
	print("[auto] " .. text)
	if autoConsole then
		pcall(function()
			autoConsole:Append(text)
		end)
	end
end

local function setAutomationPhase(text, quiet)
	if automationState.lastPhase == text then
		return
	end
	automationState.lastPhase = text
	automationState.status = text
	if not quiet then
		automationLog(text)
	end
end

-- 현재 place 의 모드 컨텍스트. Hide and Seek / Juice Party place 가 아니면 nil.
local function getModeContext()
	local envs = ReplicatedStorage:FindFirstChild("EnvironmentSystems")
	if not envs then
		return nil
	end

	local gameType = nil
	if isAtPlace(PLACE.HideAndSeek_Playground) or isAtPlace(PLACE.HideAndSeek_Store) then
		gameType = "HideAndSeek"
	elseif isAtPlace(PLACE.JuiceParty) then
		gameType = "JuiceParty"
	elseif LocalPlayer:FindFirstChild("PointData_HideAndSeek") then
		gameType = "HideAndSeek"
	elseif LocalPlayer:FindFirstChild("PointData_JuiceParty") then
		gameType = "JuiceParty"
	end
	if not gameType then
		return nil
	end

	local envSystem = envs:FindFirstChild(gameType .. "GameSystem")
	if not envSystem then
		return nil
	end
	local system = getModeSystem(gameType)
	return {
		gameType = gameType,
		envSystem = envSystem,
		config = envSystem:FindFirstChild("Configuration"),
		envEvents = envSystem:FindFirstChild("Events"),
		events = system and system:FindFirstChild("Events"),
	}
end

local function getContextRemote(ctx, name)
	if not ctx then
		return nil
	end
	local remote = ctx.events and ctx.events:FindFirstChild(name)
	if remote then
		return remote
	end
	return ctx.envEvents and ctx.envEvents:FindFirstChild(name)
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 홈 텔레포트 방어
-- 라운드 중·종료 후 클라이언트가 TeleportToHome:InvokeServer() 를 부르면 Home place 로
-- 넘어가면서 툴킷이 통째로 언로드된다(실측: JP 라운드 중 AntiAFK Idled → Home).
-- 게임 쪽 AntiAFK / 종료 메뉴가 호출하는 그 RemoteFunction 만 __namecall 에서 삼킨다.
-- 훅은 클라이언트 세션당 1회만 설치하고, 상태는 getgenv() 공유 테이블에 두어
-- live-reload 가 반복돼도 훅이 겹겹이 쌓이지 않게 한다(이전 런의 클로저가 남으면
-- 꺼진 줄 알았던 차단이 계속 살아 있게 된다).
-- ─────────────────────────────────────────────────────────────────────────────
local genv = getgenv()
genv.__StaycationHomeGuard = genv.__StaycationHomeGuard or {
	installed = false,
	active = false,
	allow = false,
	remotes = {},
	blocks = 0,
	lastBlockAt = 0,
}
local homeGuard = genv.__StaycationHomeGuard

local function installHomeTeleportGuard()
	if homeGuard.installed then
		return true
	end
	local ok, err = pcall(function()
		local original
		original = hookmetamethod(game, "__namecall", function(self, ...)
			if not homeGuard.active or homeGuard.allow then
				return original(self, ...)
			end
			if homeGuard.remotes[self] and getnamecallmethod() == "InvokeServer" then
				homeGuard.blocks = homeGuard.blocks + 1
				homeGuard.lastBlockAt = os.clock()
				return nil
			end
			return original(self, ...)
		end)
		homeGuard.original = original
	end)
	homeGuard.installed = ok and homeGuard.original ~= nil
	if not homeGuard.installed then
		automationLog("홈 텔레포트 방어 설치 실패: " .. tostring(err))
	end
	return homeGuard.installed
end

-- EnvironmentSystems.<GameType>GameSystem.Events.TeleportToHome 을 매번 다시 찾는다.
-- place 이동이나 시스템 재생성으로 인스턴스가 갈리므로 참조를 캐시하지 않는다.
local function refreshHomeGuardRemotes()
	local remotes = {}
	local envs = ReplicatedStorage:FindFirstChild("EnvironmentSystems")
	if envs then
		for _, system in ipairs(envs:GetChildren()) do
			local events = system:FindFirstChild("Events")
			local remote = events and events:FindFirstChild("TeleportToHome")
			if remote then
				remotes[remote] = true
			end
		end
	end
	homeGuard.remotes = remotes
	homeGuard.active = automationState.autoJuiceParty or automationState.autoHideAndSeek
	automationState.guardActive = homeGuard.active
	return remotes
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 텔레포트 생존 — Juice Party 는 라운드 종료 시 PlayAgain 로 다른 서버에 재배치된다
-- (실측: PlayAgain → true 뒤 JobId 변경, getgenv() 초기화로 툴킷 언로드).
-- queue_on_teleport 로 다음 클라이언트에서 툴킷을 다시 읽어 켜져 있던 자동화를 복원한다.
-- 파일은 Real Workspace 기준 상대경로 (readfile 은 workspace 밖을 거부).
--
-- 실측 함정 3가지:
--  1) 텔레포트 직후에는 Players.LocalPlayer 가 아직 nil 인 채로 큐 스크립트가 돈다.
--     그대로 loadstring 하면 2364행(LocalPlayer.CharacterAdded)에서 죽고, 그 전에 연결한
--     RenderStepped 가 남아 매 프레임 오류를 뿜었다 → LocalPlayer + IsLoaded 대기.
--  2) queue_on_teleport 를 반복 호출하면 큐가 쌓여 부트스트랩이 여러 번 실행됐다
--     (성공 실행을 뒤의 실패 실행이 cleanup 으로 꺼버림) → 소스가 바뀔 때만 clear+queue.
--  3) 큐 실행 안에서 queue_on_teleport 를 부르면 같은 실행이 연쇄한다(실측 30연속 →
--     Luau VM wedge) → 복원(applyRestoredAutomation)은 재큐하지 않고, 재큐는 정착 시간
--     (REJOIN_SETTLE 30초) 뒤 워커가 일반 컨텍스트에서 한다.
-- ─────────────────────────────────────────────────────────────────────────────
local TOOLKIT_REJOIN_FILE = "staycation-toolkit.luau"
local REJOIN_SETTLE = 30
local function buildRejoinSource()
	local flags = string.format(
		"{ reward = %s, hideAndSeek = %s, juiceParty = %s }",
		automationState.autoReward and "true" or "false",
		automationState.autoHideAndSeek and "true" or "false",
		automationState.autoJuiceParty and "true" or "false"
	)
	return string.format([[
local Players = game:GetService("Players")
local genv = getgenv()
if genv.__StaycationRejoinHandled then
	return
end
local waitDeadline = os.clock() + 45
while not Players.LocalPlayer do
	if os.clock() >= waitDeadline then
		warn("[staycation-rejoin] LocalPlayer 대기 시간 초과")
		return
	end
	task.wait(0.05)
end
local loadDeadline = os.clock() + 30
while not game:IsLoaded() and os.clock() < loadDeadline do
	task.wait(0.1)
end
if genv.__StaycationRejoinHandled then
	return
end
genv.__StaycationRejoinHandled = true
local okRead, src = pcall(readfile, %q)
if not okRead or type(src) ~= "string" then
	warn("[staycation-rejoin] readfile 실패: " .. tostring(src))
	return
end
local chunk, compileErr = loadstring(src, "@staycation-toolkit-rejoin")
if not chunk then
	warn("[staycation-rejoin] compile 실패: " .. tostring(compileErr))
	return
end
local okRun, runErr = pcall(chunk)
if not okRun then
	warn("[staycation-rejoin] 실행 실패: " .. tostring(runErr))
	return
end
local t = getgenv().__StaycationToolkitTest
if t then
	local okRestore, restoreErr = pcall(t.applyRestoredAutomation, %s)
	if not okRestore then
		warn("[staycation-rejoin] 복원 실패: " .. tostring(restoreErr))
		return
	end
	print("[staycation-rejoin] 복원 완료 — place " .. tostring(game.PlaceId))
end
]], TOOLKIT_REJOIN_FILE, flags)
end

-- 큐에는 최신 소스 1개만 유지한다 — 소스는 토글 상태가 바뀔 때만 달라진다.
local function syncRejoinQueue()
	local anyOn = automationState.autoReward or automationState.autoHideAndSeek or automationState.autoJuiceParty
	local source = anyOn and buildRejoinSource() or nil
	if source == automationState.rejoinSource then
		if source == nil then
			automationState.rejoinQueued = false
		end
		return
	end
	if os.clock() < automationState.rejoinNotBefore then
		return
	end
	if type(clear_teleport_queue) == "function" then
		pcall(clear_teleport_queue)
	end
	if source == nil or type(queue_on_teleport) ~= "function" then
		automationState.rejoinSource = nil
		automationState.rejoinQueued = false
		automationState.rejoinAt = 0
		return
	end
	local ok, err = pcall(queue_on_teleport, source)
	if ok then
		automationState.rejoinSource = source
		automationState.rejoinQueued = true
		automationState.rejoinAt = os.clock()
	else
		automationState.rejoinSource = nil
		automationState.rejoinQueued = false
		automationLog("재입장 큐 실패: " .. tostring(err):sub(1, 120))
	end
end

local function applyRestoredAutomation(flags)
	flags = type(flags) == "table" and flags or {}
	if flags.reward then
		automationState.autoReward = true
	end
	if flags.hideAndSeek then
		automationState.autoHideAndSeek = true
	end
	if flags.juiceParty then
		automationState.autoJuiceParty = true
	end
	automationState.lastPhase = nil
	automationState.rewardNextTry = 0
	automationState.rejoinSource = nil
	automationState.rejoinQueued = false
	automationState.rejoinNotBefore = os.clock() + REJOIN_SETTLE
	installHomeTeleportGuard()
	refreshHomeGuardRemotes()
	automationLog(string.format(
		"재입장 복원 — 리워드 %s · Hide and Seek %s · Juice Party %s",
		automationState.autoReward and "ON" or "OFF",
		automationState.autoHideAndSeek and "ON" or "OFF",
		automationState.autoJuiceParty and "ON" or "OFF"
	))
end

local function getConfigValue(config, name)
	if not config then
		return nil
	end
	local value = config:FindFirstChild(name)
	if value == nil then
		return nil
	end
	if value:IsA("ValueBase") then
		return value.Value
	end
	return value
end

local function getModePoints(gameType)
	local folder = LocalPlayer:FindFirstChild("PointData_" .. tostring(gameType))
	if not folder then
		return nil
	end
	local value = folder:GetAttribute("Point")
	if type(value) == "number" then
		return value
	end
	return tonumber(value)
end

local function getRewardData(gameType)
	local system = getModeSystem(gameType)
	local modules = system and system:FindFirstChild("Modules")
	local moduleScript = modules and modules:FindFirstChild("RewardsData")
	if not moduleScript then
		return nil
	end
	local ok, data = pcall(require, moduleScript)
	if ok and type(data) == "table" and type(data.SkinIDs) == "table" then
		return data
	end
	return nil
end

local function getRewardList(gameType)
	local data = getRewardData(gameType)
	if not data then
		return nil
	end
	local list = {}
	for cost, skinName in pairs(data.SkinIDs) do
		local numericCost = tonumber(cost)
		if numericCost and type(skinName) == "string" then
			list[#list + 1] = { cost = numericCost, name = skinName }
		end
	end
	table.sort(list, function(a, b)
		return a.cost < b.cost
	end)
	return list
end

local skinCollectionModule = nil
local skinCollectionResolved = false

local function getSkinCollectionModule()
	if skinCollectionResolved then
		return skinCollectionModule
	end
	skinCollectionResolved = true
	local systems = getPlayerSystems()
	local collection = systems and systems:FindFirstChild("SkinCollectionSystem")
	local modules = collection and collection:FindFirstChild("Modules")
	local moduleScript = modules and modules:FindFirstChild("SkinCollectionDataHandler")
	if moduleScript then
		local ok, module = pcall(require, moduleScript)
		if ok and type(module) == "table" then
			skinCollectionModule = module
		end
	end
	return skinCollectionModule
end

local function isSkinCollected(skinName)
	if type(skinName) ~= "string" then
		return false
	end
	local module = getSkinCollectionModule()
	if module then
		local ok, result = pcall(function()
			local handler = module.new(LocalPlayer)
			if not handler then
				return nil
			end
			return handler:FindSkin(skinName)
		end)
		if ok then
			return result ~= nil and result ~= false
		end
	end
	return isOwned(skinName)
end

local function refreshRewardReport(ctx)
	ctx = ctx or getModeContext()
	if not ctx then
		automationLog("현재 place에는 포인트/리워드 시스템이 없습니다.")
		return
	end
	local point = getModePoints(ctx.gameType)
	local list = getRewardList(ctx.gameType)
	local getReward = getContextRemote(ctx, "GetReward")
	if not list then
		automationLog(string.format("%s RewardsData 를 읽지 못했습니다.", ctx.gameType))
		return
	end
	if not getReward then
		automationLog(string.format("%s GetReward 리모트를 찾지 못했습니다.", ctx.gameType))
		return
	end
	if type(point) ~= "number" then
		automationLog(string.format("%s 포인트 폴더가 아직 없습니다.", ctx.gameType))
		return
	end

	automationLog(string.format("── %s 리워드 목록 · 잔액 %d 포인트 ──", ctx.gameType, point))
	for _, entry in ipairs(list) do
		local owned = isSkinCollected(entry.name)
		local stateText
		if owned then
			stateText = "보유"
		elseif point >= entry.cost then
			stateText = "구매 가능"
		else
			stateText = "잔액 부족"
		end
		automationLog(string.format("  %d · %s — %s", entry.cost, entry.name, stateText))
	end
end

-- 잔액이 되는 가장 싼 미보유 리워드를 2.3초 간격으로 하나씩 구매한다.
local function processAutoReward(ctx)
	if not automationState.autoReward or not ctx then
		return
	end
	local now = os.clock()
	if now < automationState.rewardNextTry then
		return
	end
	if now - automationState.rewardLastInvoke < 2.2 then
		return
	end

	local point = getModePoints(ctx.gameType)
	if type(point) ~= "number" then
		return
	end
	local list = getRewardList(ctx.gameType)
	if not list then
		return
	end
	local getReward = getContextRemote(ctx, "GetReward")
	if not getReward then
		return
	end

	for _, entry in ipairs(list) do
		if point < entry.cost then
			break -- 오름차순 정렬이므로 이후 리워드도 전부 잔액 부족
		end
		local blockedUntil = automationState.rewardBlockedUntil[entry.cost]
		if blockedUntil and now < blockedUntil then
			continue
		end
		if isSkinCollected(entry.name) then
			continue
		end

		automationState.rewardLastInvoke = now
		automationState.rewardNextTry = now + 2.3
		local ok, result = pcall(function()
			return getReward:InvokeServer(entry.cost)
		end)
		if ok and result then
			automationState.rewardBlockedUntil[entry.cost] = nil
			automationState.rewardLastInvoke = os.clock()
			automationLog(string.format("리워드 구매 성공 — %s (%d 포인트)", entry.name, entry.cost))
		elseif ok then
			automationState.rewardBlockedUntil[entry.cost] = now + 30
			automationLog(string.format(
				"리워드 구매 거부 — %s (%d 포인트) · 잔액 %d · 30초 후 재시도",
				entry.name,
				entry.cost,
				point
			))
		else
			automationState.rewardBlockedUntil[entry.cost] = now + 30
			automationLog(string.format(
				"리워드 구매 오류 — %s (%d 포인트): %s",
				entry.name,
				entry.cost,
				tostring(result):sub(1, 120)
			))
		end
		return
	end

	automationState.rewardNextTry = now + 2.0
end

local function decodePlayerIdSet(raw)
	local set = {}
	if type(raw) == "table" then
		for _, id in ipairs(raw) do
			set[tonumber(id) or id] = true
		end
		return set
	end
	if type(raw) ~= "string" then
		return set
	end
	local ok, decoded = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	if ok and type(decoded) == "table" then
		for _, id in ipairs(decoded) do
			set[tonumber(id) or id] = true
		end
	end
	return set
end

-- Hide and Seek: 탐정이면 아직 못 찾은 히더 옆으로 PivotTo → FindHider:InvokeServer.
-- 라운드는 서버가 자동으로 다시 시작하므로 PlayAgain 호출/텔레포트가 필요 없다.
local function processAutoHideAndSeek(ctx)
	if not automationState.autoHideAndSeek then
		return
	end
	if not ctx or ctx.gameType ~= "HideAndSeek" then
		return
	end
	local config = ctx.config
	if not config then
		setAutomationPhase("Hide and Seek: Configuration 없음")
		return
	end

	local started = getConfigValue(config, "IsGameStarted") == true
	local ended = getConfigValue(config, "IsGameEnded") == true
	if ended then
		automationState.hsPending = nil
		setAutomationPhase("Hide and Seek: 라운드 종료 — 다음 라운드 자동 시작 대기")
		return
	end
	if not started then
		automationState.hsPending = nil
		setAutomationPhase("Hide and Seek: 라운드 시작 대기")
		return
	end
	if not isJoinedGameAttribute() then
		automationState.hsPending = nil
		setAutomationPhase("Hide and Seek: 관전 상태 — 다음 라운드 합류 대기")
		return
	end

	local detectiveSet = decodePlayerIdSet(getConfigValue(config, "DetectivePlayerIDs"))
	local myUserId = LocalPlayer.UserId
	if not detectiveSet[myUserId] then
		automationState.hsPending = nil
		setAutomationPhase("Hide and Seek: 히더 역할 — 다음 라운드까지 대기")
		return
	end
	if getConfigValue(config, "AreDetectivesAwake") ~= true then
		automationState.hsPending = nil
		setAutomationPhase("Hide and Seek: 탐정 등장(AreDetectivesAwake) 대기")
		return
	end

	local findHider = getContextRemote(ctx, "FindHider")
	if not findHider then
		setAutomationPhase("Hide and Seek: FindHider 리모트 없음")
		return
	end

	local now = os.clock()
	local pending = automationState.hsPending
	if pending then
		if now - pending.pivotAt < 0.26 then
			return
		end
		local char, root = getCharacter()
		local target = pending.target
		local targetChar = target and target.Character
		local targetRoot = targetChar and targetChar:FindFirstChild("HumanoidRootPart")
		local targetHumanoid = targetChar and targetChar:FindFirstChildOfClass("Humanoid")
		if not char or not root or not targetRoot or not targetHumanoid or targetHumanoid.Health <= 0 then
			automationState.hsPending = nil
			if target then
				automationState.hsFailedUntil[target.UserId] = now + 2
			end
			return
		end

		local distance = (targetRoot.Position - root.Position).Magnitude
		if distance > 19 then
			if pending.repivots < 3 then
				pcall(function()
					char:PivotTo(CFrame.new(targetRoot.Position + Vector3.new(6, 0, 0)))
				end)
				pending.pivotAt = now
				pending.repivots = pending.repivots + 1
				return
			end
			automationState.hsPending = nil
			automationState.hsFailedUntil[target.UserId] = now + 3
			return
		end

		automationState.hsPending = nil
		automationState.hsLastFind = now
		local ok, result = pcall(function()
			return findHider:InvokeServer(target)
		end)
		if ok and result then
			automationState.hsFinds = automationState.hsFinds + 1
			automationLog(string.format(
				"히더 발견 — %s (누적 %d회 · 잔액 %s 포인트)",
				target.Name,
				automationState.hsFinds,
				tostring(getModePoints("HideAndSeek"))
			))
		elseif ok then
			automationState.hsFailedUntil[target.UserId] = now + 4
			automationLog(string.format(
				"FindHider 거부 — %s (거리 %.1f · 잔액 %s)",
				target.Name,
				distance,
				tostring(getModePoints("HideAndSeek"))
			))
		else
			automationState.hsFailedUntil[target.UserId] = now + 4
			automationLog(string.format("FindHider 오류 — %s: %s", target.Name, tostring(result):sub(1, 120)))
		end
		return
	end

	if now - automationState.hsLastFind < 0.4 then
		return
	end

	local foundSet = decodePlayerIdSet(getConfigValue(config, "FoundHiderPlayerIDs"))
	local target = nil
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer
			and not detectiveSet[player.UserId]
			and not foundSet[player.UserId]
			and (automationState.hsFailedUntil[player.UserId] or 0) <= now then
			local joinedAttr = player:GetAttribute("IsJoinedThisGame")
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if joinedAttr ~= false
				and joinedAttr ~= "No"
				and root
				and humanoid
				and humanoid.Health > 0 then
				target = player
				break
			end
		end
	end

	if not target then
		setAutomationPhase("Hide and Seek: 찾을 히더 없음 — 대기", true)
		return
	end

	local char, root = getCharacter()
	if not char or not root then
		setAutomationPhase("Hide and Seek: 캐릭터 없음 — 리스폰 대기", true)
		return
	end
	local targetRoot = target.Character:FindFirstChild("HumanoidRootPart")
	if not targetRoot then
		automationState.hsFailedUntil[target.UserId] = now + 2
		return
	end

	setAutomationPhase("Hide and Seek: 탐정 — 히더 탐색 중")
	pcall(function()
		char:PivotTo(CFrame.new(targetRoot.Position + Vector3.new(6, 0, 0)))
	end)
	automationState.hsPending = { target = target, pivotAt = now, repivots = 0 }
end

local strawHandlerModule = nil
local strawHandlerResolved = false

local function getStrawHandlerModule()
	if strawHandlerResolved then
		return strawHandlerModule
	end
	strawHandlerResolved = true
	local systems = getPlayerSystems()
	local shootSystem = systems and systems:FindFirstChild("ShootJuiceSystem")
	local strawSystem = shootSystem and shootSystem:FindFirstChild("StrawSystem")
	local modules = strawSystem and strawSystem:FindFirstChild("Modules")
	local moduleScript = modules and modules:FindFirstChild("ShootJuiceStrawHandler")
	if moduleScript then
		local ok, module = pcall(require, moduleScript)
		if ok and type(module) == "table" then
			strawHandlerModule = module
		end
	end
	return strawHandlerModule
end

local shotReplicationModule = nil
local shotReplicationResolved = false

local function getShotReplicationModule()
	if shotReplicationResolved then
		return shotReplicationModule
	end
	shotReplicationResolved = true
	local systems = getPlayerSystems()
	local shootSystem = systems and systems:FindFirstChild("ShootJuiceSystem")
	local styleSystem = shootSystem and shootSystem:FindFirstChild("JuiceShootingStyleSystem")
	local modules = styleSystem and styleSystem:FindFirstChild("Modules")
	local moduleScript = modules and modules:FindFirstChild("ShotReplicationHandler")
	if moduleScript then
		local ok, module = pcall(require, moduleScript)
		if ok and type(module) == "table" then
			shotReplicationModule = module
		end
	end
	return shotReplicationModule
end

local function findNearestEnemy()
	local character, root = getCharacter()
	if not character or not root then
		return nil, nil, nil
	end
	local myTeam = LocalPlayer.Team
	local best, bestRoot, bestDistance = nil, nil, nil
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer and player.Character then
			local sameTeam = myTeam ~= nil and player.Team == myTeam
			if not sameTeam then
				local humanoid = player.Character:FindFirstChildOfClass("Humanoid")
				local otherRoot = player.Character:FindFirstChild("HumanoidRootPart")
				if humanoid and humanoid.Health > 0 and otherRoot then
					local distance = (otherRoot.Position - root.Position).Magnitude
					if not bestDistance or distance < bestDistance then
						best, bestRoot, bestDistance = player, otherRoot, distance
					end
				end
			end
		end
	end
	return best, bestRoot, bestDistance
end

-- 목표와 같은 높이의 바닥을 찾아 안전하게 붙을 좌표를 고른다.
-- 발밑에 바닥이 없으면(공중/맵 밖) 목표 위치 +2 로 폴백 — 낙사 방지.
local function findSafePivot(targetRoot, distance)
	local origin = targetRoot.Position
	local excluded = {}
	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			excluded[#excluded + 1] = player.Character
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excluded
	local offsets = {
		Vector3.new(distance, 0, 0),
		Vector3.new(-distance, 0, 0),
		Vector3.new(0, 0, distance),
		Vector3.new(0, 0, -distance),
		Vector3.new(distance * 0.7, 0, distance * 0.7),
		Vector3.new(-distance * 0.7, 0, -distance * 0.7),
		Vector3.new(distance * 0.7, 0, -distance * 0.7),
		Vector3.new(-distance * 0.7, 0, distance * 0.7),
	}
	for _, offset in ipairs(offsets) do
		local probe = origin + offset + Vector3.new(0, 6, 0)
		local hit = workspace:Raycast(probe, Vector3.new(0, -14, 0), params)
		if hit then
			local instance = hit.Instance
			local solidFloor = instance ~= nil
				and (instance:IsA("Terrain") or (instance:IsA("BasePart") and instance.Anchored))
			if solidFloor and math.abs(hit.Position.Y - origin.Y) <= 6 then
				return hit.Position + Vector3.new(0, 3, 0)
			end
		end
	end
	return origin + Vector3.new(0, 2, 0)
end

-- Juice Party: 가장 가까운 상대 팀 생존자 옆(안전한 바닥)으로 PivotTo → 0.42초 대기 →
-- ShotReplicationHandler:SendShot(발사점, 조준 방향, 서버 시각). 0.34초 간격.
local function processAutoJuiceParty(ctx)
	if not automationState.autoJuiceParty then
		return
	end
	if not ctx or ctx.gameType ~= "JuiceParty" then
		return
	end
	local config = ctx.config
	if not config then
		setAutomationPhase("Juice Party: Configuration 없음")
		return
	end

	local started = getConfigValue(config, "IsGameStarted") == true
	local ended = getConfigValue(config, "IsGameEnded") == true
	if ended then
		-- 관전자(joined=No)는 PlayAgain 를 누르지 않는다 — 실측: 관전 상태에서 누르면
		-- 같은 관전 상태로 새 서버에 재배치되어 라운드에 합류하지 못한다. 관전자는 게임이
		-- 다음 라운드 시작 시 자동 합류시킨다.
		if not isJoinedGameAttribute() then
			automationState.jpEndToken = nil
			automationState.jpPlayAgainPending = false
			setAutomationPhase("Juice Party: 라운드 종료 — 관전자 대기")
			return
		end
		-- 라운드 종료: 참가자를 그대로 두면 클라이언트가 Home 으로 넘겨 툴킷이 언로드된다.
		-- 종료 메뉴의 PlayAgain 버튼과 같은 신호를 라운드당 1회 보내 다음 라운드에 남는다.
		-- (RemoteFunction:InvokeServer 는 서버가 응답하지 않으면 영원히 yield 하므로
		--  워커 루프를 막지 않도록 별도 스레드에서 호출한다.)
		local token = string.format(
			"%s|%s",
			tostring(getConfigValue(config, "GameEndTime")),
			tostring(getConfigValue(config, "GameStartTime"))
		)
		if automationState.jpEndToken ~= token then
			automationState.jpEndToken = token
			automationState.jpPlayAgainPending = true
			automationState.jpPlayAgainAt = os.clock() + 0.6
			automationState.jpPlayAgainTries = 0
		end
		if automationState.jpPlayAgainPending and os.clock() >= automationState.jpPlayAgainAt then
			automationState.jpPlayAgainPending = false
			automationState.jpPlayAgainTries = automationState.jpPlayAgainTries + 1
			local attempt = automationState.jpPlayAgainTries
			syncRejoinQueue()
			local playAgain = getContextRemote(ctx, "PlayAgain")
			if playAgain then
				task.spawn(function()
					local okInvoke, result = pcall(function()
						return playAgain:InvokeServer()
					end)
					automationState.jpPlayAgainCount = automationState.jpPlayAgainCount + 1
					automationLog(string.format(
						"라운드 종료 — PlayAgain #%d 호출: %s",
						attempt,
						okInvoke and tostring(result) or ("오류 " .. tostring(result):sub(1, 120))
					))
					if okInvoke and not result and attempt < 5 then
						automationState.jpPlayAgainAt = os.clock() + 4
						automationState.jpPlayAgainPending = true
					end
				end)
			else
				automationLog("라운드 종료 — PlayAgain 리모트 없음")
			end
		end
		setAutomationPhase("Juice Party: 라운드 종료 — 다음 라운드 대기")
		return
	end
	if not started then
		setAutomationPhase("Juice Party: 라운드 시작 대기")
		return
	end
	if not isJoinedGameAttribute() then
		setAutomationPhase("Juice Party: 관전 상태 — 다음 라운드 합류 대기")
		return
	end

	local rawTeamPoints = getConfigValue(config, "TeamPoints")
	local teamPointsText = type(rawTeamPoints) == "string" and rawTeamPoints or tostring(rawTeamPoints)
	if automationState.jpLastTeamPoints ~= nil and teamPointsText ~= automationState.jpLastTeamPoints then
		automationLog(string.format("팀 점수 갱신 — %s → %s", tostring(automationState.jpLastTeamPoints), teamPointsText))
	end
	automationState.jpLastTeamPoints = teamPointsText

	local char, root = getCharacter()
	if not char or not root then
		setAutomationPhase("Juice Party: 사망/리스폰 대기", true)
		return
	end

	local now = os.clock()
	if now < automationState.jpWaitUntil then
		return
	end

	local target, targetRoot, distance = findNearestEnemy()
	if not target or not targetRoot then
		setAutomationPhase("Juice Party: 적 없음 — 대기", true)
		return
	end

	if distance > 26 then
		local pivotPosition = findSafePivot(targetRoot, 10)
		pcall(function()
			char:PivotTo(CFrame.new(pivotPosition))
		end)
		automationState.jpWaitUntil = now + 0.42
		setAutomationPhase("Juice Party: 적 추격 — PivotTo", true)
		return
	end

	local strawHandler = getStrawHandlerModule()
	local shotReplication = getShotReplicationModule()
	if not strawHandler then
		setAutomationPhase("Juice Party: ShootJuiceStrawHandler 없음")
		return
	end
	if not shotReplication then
		setAutomationPhase("Juice Party: ShotReplicationHandler 없음")
		return
	end

	local okPoint, shootPoint = pcall(function()
		return strawHandler:GetShootPointOfStraw(char)
	end)
	if not okPoint or not shootPoint then
		return
	end

	local aim = targetRoot.Position + Vector3.new(0, 0.5, 0)
	local direction = aim - shootPoint
	if direction.Magnitude < 0.01 then
		return
	end
	direction = direction.Unit

	setAutomationPhase("Juice Party: 교전 — SendShot", true)
	pcall(function()
		shotReplication:SendShot(shootPoint, direction, workspace:GetServerTimeNow())
	end)
	automationState.jpWaitUntil = now + 0.34
end

local function updateAutomationStatus(ctx)
	if not automationStatusLabel then
		return
	end
	local lines = {}
	if ctx then
		local point = getModePoints(ctx.gameType)
		local joined = isJoinedGameAttribute()
		local teamText = ""
		if ctx.gameType == "JuiceParty" and LocalPlayer.Team then
			teamText = " · 팀 " .. LocalPlayer.Team.Name
		end
		lines[#lines + 1] = string.format(
			"모드 %s · place %d · 잔액 %s 포인트 · 참여 %s%s",
			ctx.gameType,
			game.PlaceId,
			type(point) == "number" and tostring(point) or "-",
			joined and "O" or "X",
			teamText
		)
	else
		lines[#lines + 1] = "현재 place에는 모드 시스템이 없습니다 (Hide and Seek / Juice Party place에서 동작)."
	end
	lines[#lines + 1] = string.format(
		"자동: 리워드 %s · Hide and Seek %s · Juice Party %s",
		automationState.autoReward and "ON" or "OFF",
		automationState.autoHideAndSeek and "ON" or "OFF",
		automationState.autoJuiceParty and "ON" or "OFF"
	)
	lines[#lines + 1] = string.format(
		"홈 텔레포트 방어: %s · 차단 %d회 · 재입장 큐: %s",
		homeGuard.active and "ON" or "OFF",
		homeGuard.blocks,
		automationState.rejoinQueued and "대기" or "없음"
	)
	lines[#lines + 1] = "상태: " .. tostring(automationState.status or "-")
	local text = table.concat(lines, "\n")
	if text ~= automationState.lastStatusText then
		automationState.lastStatusText = text
		pcall(function()
			automationStatusLabel:Set(text)
		end)
	end
end

local function setAutoReward(enabled)
	enabled = enabled == true
	automationState.autoReward = enabled
	automationState.rewardNextTry = 0
	automationState.rewardBlockedUntil = {}
	syncRejoinQueue()
	automationLog(enabled and "리워드 자동 구매 ON" or "리워드 자동 구매 OFF")
end

local function setAutoHideAndSeek(enabled)
	enabled = enabled == true
	automationState.autoHideAndSeek = enabled
	automationState.hsPending = nil
	automationState.hsLastFind = 0
	automationState.hsFailedUntil = {}
	automationState.lastPhase = nil
	if enabled then
		installHomeTeleportGuard()
	end
	refreshHomeGuardRemotes()
	syncRejoinQueue()
	automationLog(enabled and "Hide and Seek 자동 ON" or "Hide and Seek 자동 OFF")
end

local function setAutoJuiceParty(enabled)
	enabled = enabled == true
	automationState.autoJuiceParty = enabled
	automationState.jpWaitUntil = 0
	automationState.jpLastTeamPoints = nil
	automationState.jpEndToken = nil
	automationState.jpPlayAgainPending = false
	automationState.jpPlayAgainTries = 0
	automationState.lastPhase = nil
	if enabled then
		installHomeTeleportGuard()
	end
	refreshHomeGuardRemotes()
	syncRejoinQueue()
	automationLog(enabled and "Juice Party 자동 ON" or "Juice Party 자동 OFF")
end

local function startAutomationWorker()
	task.spawn(function()
		while automationState.alive do
			local ok, err = pcall(function()
				local ctx = getModeContext()
				local now = os.clock()
				if now - automationState.lastGuardRefresh >= 1 then
					automationState.lastGuardRefresh = now
					refreshHomeGuardRemotes()
					syncRejoinQueue()
					if homeGuard.blocks ~= automationState.homeBlockedSeen then
						automationState.homeBlockedSeen = homeGuard.blocks
						automationLog(string.format(
							"홈 텔레포트 차단 — 자동화 유지 (누적 %d회)",
							homeGuard.blocks
						))
					end
				end
				if automationState.autoReward then
					processAutoReward(ctx)
				end
				if automationState.autoHideAndSeek and ctx and ctx.gameType == "HideAndSeek" then
					processAutoHideAndSeek(ctx)
				end
				if automationState.autoJuiceParty and ctx and ctx.gameType == "JuiceParty" then
					processAutoJuiceParty(ctx)
				end
				if now - automationState.lastStatusUpdate >= 0.75 then
					automationState.lastStatusUpdate = now
					updateAutomationStatus(ctx)
				end
			end)
			if not ok then
				local now = os.clock()
				if now - automationState.lastErrorLog > 5 then
					automationState.lastErrorLog = now
					automationLog("자동화 워커 오류: " .. tostring(err):sub(1, 160))
				end
			end
			task.wait(0.08)
		end
	end)
end

-- ─────────────────────────────────────────────────────────────────────────────
-- GUI (Rayfield Gen2)
-- ─────────────────────────────────────────────────────────────────────────────
local Rayfield
for attempt = 1, 3 do
	local okLoad, result = pcall(function()
		return loadstring(game:HttpGet("https://sirius.menu/gen2"))()
	end)
	if okLoad and type(result) == "table" then
		Rayfield = result
		break
	end
	print("[staycation-toolkit] Rayfield Gen2 로드 실패 — 재시도 " .. tostring(attempt) .. "/3: " .. tostring(result))
	if attempt < 3 then
		task.wait(attempt * 2)
	end
end
if not Rayfield then
	-- Rayfield 를 받을 수 없어도 자동화는 계속한다: GUI 호출을 전부 no-op 하는 스텁으로 대체.
	-- 종전에는 assert 로 스크립트 전체가 죽어 자동 워커·재입장 큐·홈 방어까지 끊겼다(2026-12-23).
	warn("[staycation-toolkit] Rayfield Gen2 로드 실패 — GUI 스텁으로 자동화만 계속합니다")
	local guiStub
	guiStub = setmetatable({}, {
		__index = function()
			return function()
				return guiStub
			end
		end,
	})
	Rayfield = guiStub
end

local function wrapRayfieldTab(tab)
	if type(tab) ~= "table" then
		return tab
	end
	local wrapped = setmetatable({}, { __index = tab })
	local originals = {}
	for _, methodName in ipairs({ "CreateTab", "CreateText", "CreateDivider", "CreateToggle", "CreateSlider", "CreateButton", "CreateDropdown", "CreateInput", "CreateConsole", "CreateProgress", "CreateColorPicker", "CreateKeybind", "CreateParagraph" }) do
		if type(tab[methodName]) == "function" then
			originals[methodName] = tab[methodName]
			wrapped[methodName] = function(_, config)
				if type(config) == "table" then
					for _, field in ipairs({ "name", "description", "text", "title", "content" }) do
						if type(config[field]) == "string" then
							config[field] = t(config[field])
						end
					end
				end
				return originals[methodName](tab, config)
			end
		end
	end
	return wrapped
end

applyCjkFont()

local collectionFolder = getCollectionFolder()
local ownedCount = collectionFolder and collectionFolder:GetAttribute("Length") or 0

local rawWindow = Rayfield:CreateWindow({
	name = t("비밀 정착소 통합 도구"),
	subtitle = string.format("%s · %s%s%s", currentPlaceLabel(), t("보유 "), tostring(ownedCount), t("종")),
	sidebarLayout = true,
})
local Window = setmetatable({}, { __index = rawWindow })
if type(rawWindow.CreateTab) == "function" then
	local originalCreateTab = rawWindow.CreateTab
	Window.CreateTab = function(_, config)
		if type(config) == "table" and type(config.name) == "string" then
			config.name = t(config.name)
		end
		local created = originalCreateTab(rawWindow, config)
		return wrapRayfieldTab(created)
	end
end
if type(rawWindow.Notify) == "function" then
	local originalNotify = rawWindow.Notify
	Window.Notify = function(_, config)
		if type(config) == "table" then
			for _, field in ipairs({ "title", "content" }) do
				if type(config[field]) == "string" then
					config[field] = t(config[field])
				end
			end
		end
		return originalNotify(rawWindow, config)
	end
end
env.__StaycationToolkit = Window

-- GUI 언로드(Window:Unload) 시에도 cleanup 을 실행한다 — 재실행 때만 돌던 정리로는
-- 수동 언로드 후 속도 loop · 비행 · 연속 발사 반복이 그대로 남았다(2026-12-23).
pcall(function()
	local unloaded = Window.unloaded
	if typeof(unloaded) == "RBXScriptSignal" then
		unloaded:Connect(function()
			if env.__StaycationToolkitCleanup then
				pcall(env.__StaycationToolkitCleanup)
			end
		end)
	elseif typeof(unloaded) == "boolean" then
		task.spawn(function()
			while Window and automationState.alive and not Window.unloaded do
				task.wait(0.5)
			end
			if env.__StaycationToolkitCleanup then
				pcall(env.__StaycationToolkitCleanup)
			end
		end)
	end
end)

-- ── 탭 1: 스킨 수집 ──────────────────────────────────────────────────────────
local CollectTab = Window:CreateTab({ name = "스킨 수집" })

CollectTab:CreateText({ name = t("현재 위치"), text = t("현재 place: ") .. currentPlaceLabel() })

local Progress = CollectTab:CreateProgress({
	name = "진행률",
	range = { 0, 1 },
	value = 0,
})

CollectTab:CreateDivider({ text = "옵션" })

CollectTab:CreateToggle({
	name = "수집 후 원래 위치로 복귀",
	value = true,
	callback = function(value)
		state.restorePosition = value
	end,
})

CollectTab:CreateToggle({
	name = "넓은 맵 스트리밍 훑기",
	value = true,
	callback = function(value)
		state.sweepStreaming = value
	end,
})

CollectTab:CreateSlider({
	name = "항목당 추가 대기",
	range = { 0, 1000 },
	increment = 50,
	value = 150,
	suffix = " ms",
	callback = function(value)
		state.delayMs = value
	end,
})

CollectTab:CreateDivider({ text = "실행" })

local CollectButton
local CollectConsole

local function collectLog(text)
	pcall(function()
		CollectConsole:Append(text)
	end)
end

local function startCollect()
	if collectionRunning then
		Window:Notify({ title = "수집 중", content = "이미 수집이 진행 중입니다." })
		return
	end

	if not getCharacter() then
		Window:Notify({ title = "중단", content = "캐릭터가 없습니다. 스폰된 뒤 다시 시도하세요." })
		return
	end

	task.spawn(function()
		pcall(function()
			CollectButton:Lock("수집 중...")
		end)
		pcall(function()
			Progress:Set(0)
		end)

		local ok, message = runCollect({
			log = collectLog,
			progress = function(value)
				pcall(function()
					Progress:Set(value)
				end)
			end,
			restore = state.restorePosition,
			sweep = state.sweepStreaming,
			delayMs = state.delayMs,
		})

		pcall(function()
			CollectButton:Unlock()
		end)
		Window:Notify({ title = ok and "수집 완료" or "수집 안 함", content = message })
	end)
end

CollectButton = CollectTab:CreateButton({
	name = "미보유 스킨 전부 수집 (현재 맵)",
	description = "이 place 의 workspace.UncollectedSkins 중 아직 보유하지 않은 스킨을 전부 수집합니다.",
	callback = startCollect,
})

CollectTab:CreateButton({
	name = "대상 목록 갱신",
	description = "지금 이 place 에서 아직 안 가진 스킨 목록을 로그에 출력합니다.",
	callback = function()
		if collectionRunning then
			return
		end

		CollectConsole:Clear()

		local container = getUncollectedContainer(3)
		if not container then
			collectLog("이 place 에는 workspace.UncollectedSkins 가 없습니다.")
			return
		end

		local targets = buildTargets(container, true)
		if #targets == 0 then
			collectLog("미보유 스킨이 없습니다.")
			return
		end

		collectLog(string.format("미보유 스킨 %d개:", #targets))
		for index, item in ipairs(targets) do
			collectLog(string.format("  %d. %s", index, item.Name))
		end
	end,
})

CollectTab:CreateDivider({ text = "로그" })

CollectConsole = CollectTab:CreateConsole({
	name = "수집 로그",
	height = 170,
	follow = true,
	maxLines = 300,
})

-- ── 탭 2: 플레이어 (날리기 · 관전) ──────────────────────────────────────────
local FlingTab = Window:CreateTab({ name = "플레이어" })
local FlingConsole
local FlingDropdown

FlingConsole = nil
flingLog = function(text)
	pcall(function()
		FlingConsole:Append(text)
	end)
end

local function refreshPlayerList()
	local labels = {}
	local labelToName = {}
	local nameToLabel = {}
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer then
			local label = playerOptionLabel(player)
			local unique = label
			local suffix = 2
			while labelToName[unique] do
				unique = string.format("%s #%d", label, suffix)
				suffix = suffix + 1
			end
			labelToName[unique] = player.Name
			nameToLabel[player.Name] = unique
			labels[#labels + 1] = unique
		end
	end
	table.sort(labels, function(a, b)
		return string.lower(a) < string.lower(b)
	end)

	flingLabelToName = labelToName
	flingNameToLabel = nameToLabel

	if flingState.targetName and not nameToLabel[flingState.targetName] then
		flingState.targetName = nil
	end

	pcall(function()
		FlingDropdown:Refresh(labels)
	end)
	pcall(function()
		FlingConsole:Append(string.format("플레이어 %d명 갱신", #labels))
		for index, label in ipairs(labels) do
			FlingConsole:Append(string.format("  %d. %s", index, label))
		end
	end)
end

FlingTab:CreateDivider({ text = "대상" })

FlingDropdown = FlingTab:CreateDropdown({
	name = "대상 플레이어",
	description = "디스플레이 이름 (@계정 닉네임) 순으로 표시됩니다.",
	options = {},
	placeholder = "플레이어 선택",
	callback = function(value)
		local label = type(value) == "table" and value[1] or value
		local rawName = flingLabelToName[label] or label
		local previous = flingState.targetName
		flingState.targetName = rawName
		if rawName and rawName ~= previous then
			local player = Players:FindFirstChild(rawName)
			if player and player:IsA("Player") then
				pcall(function()
					FlingConsole:Append("대상 선택: " .. playerOptionLabel(player))
				end)
			end
		end
	end,
})

FlingTab:CreateButton({
	name = "플레이어 목록 새로고침",
	description = "지금 서버에 있는 플레이어 목록을 다시 읽습니다. (입·퇴장 시 자동 갱신)",
	callback = refreshPlayerList,
})

FlingTab:CreateDivider({ text = "관전" })

FlingTab:CreateButton({
	name = "선택한 대상 관전",
	description = "내 카메라를 대상 플레이어에게 붙입니다. 내 캐릭터는 그 자리에 그대로 있고 서버 호출은 없습니다.",
	callback = function()
		local target = resolveTargetPlayer()
		if not target then
			Window:Notify({ title = "대상 없음", content = "먼저 대상 플레이어를 선택하세요." })
			return
		end

		local ok, message = startSpectate(target)
		Window:Notify({ title = ok and "관전" or "실패", content = message })
	end,
})

FlingTab:CreateButton({
	name = "관전 종료 (내 캐릭터로 복귀)",
	description = "카메라를 다시 내 캐릭터에게 붙입니다.",
	callback = function()
		local ok, message = stopSpectate(false)
		Window:Notify({ title = ok and "관전 종료" or "안내", content = message })
	end,
})

-- 플레이어 입·퇴장 시 목록 자동 갱신
Players.PlayerAdded:Connect(function()
	task.defer(refreshPlayerList)
end)
Players.PlayerRemoving:Connect(function()
	task.defer(refreshPlayerList)
end)

FlingTab:CreateDivider({ text = "세기" })

FlingTab:CreateSlider({
	name = "발사 배율",
	range = { 1, 10 },
	increment = 0.5,
	value = 2,
	suffix = " x",
	callback = function(value)
		flingState.power = value
	end,
})

FlingTab:CreateSlider({
	name = "위로 띄우는 정도",
	range = { 0, 3 },
	increment = 0.1,
	value = 1.5,
	suffix = " x",
	callback = function(value)
		flingState.upBias = value
	end,
})

FlingTab:CreateDivider({ text = "발사" })

FlingTab:CreateButton({
	name = "한 번 날리기",
	description = "선택한 플레이어에게 게임의 Push 리모트를 한 번 발사합니다.",
	callback = function()
		local target = resolveTargetPlayer()
		if not target then
			Window:Notify({ title = "대상 없음", content = "먼저 대상 플레이어를 선택하세요." })
			return
		end

		local ok, message = flingOnce(target)
		pcall(function()
			FlingConsole:Append((ok and "[발사] " or "[실패] ") .. message)
		end)
		Window:Notify({ title = ok and "발사" or "실패", content = message })
	end,
})

FlingTab:CreateToggle({
	name = "연속으로 날리기 (0.18초 간격)",
	value = false,
	callback = function(value)
		setFlingRepeat(value)
	end,
})

FlingTab:CreateToggle({
	name = "날린 뒤 제자리로 복귀",
	description = "발사 후 원래 서 있던 자리로 되돌아옵니다. (접근 이동을 했을 때만)",
	value = true,
	callback = function(value)
		flingState.returnAfterFling = value ~= false
	end,
})

FlingTab:CreateDivider({ text = "로그" })

FlingConsole = FlingTab:CreateConsole({
	name = "발사 로그",
	height = 150,
	follow = true,
	maxLines = 200,
})

-- ── 탭 3: 이동 (이동 속도 · 점프력 · 비행) ───────────────────────────────────
local MoveTab = Window:CreateTab({ name = "이동" })
local MoveConsole
local WalkSpeedSlider
local WalkSpeedToggle
local JumpPowerSlider

moveLog = function(text)
	print("[move] " .. text)
	pcall(function()
		MoveConsole:Append(text)
	end)
end

MoveTab:CreateText({
	name = "게임 이동 방식",
	text = "이 게임은 Humanoid.WalkSpeed 가 아니라 자체 레그 앵커 컨트롤러(CharacterMovementHandler)로 걷습니다. 이 탭은 그 위에 속도·점프력·비행을 직접 겁니다.",
})

MoveTab:CreateDivider({ text = "속도 · 점프력" })

WalkSpeedToggle = MoveTab:CreateToggle({
	name = "이동 속도 적용 켜기",
	description = "끄면 게임 자연 이동 그대로 둡니다(약 10 studs/s). 켜면 아래 목표 속도로 PivotTo 누적 이동을 적용합니다.",
	value = moveState.speedEnabled,
	callback = function(value)
		moveState.speedEnabled = value == true
		speedState.trim = 0
		speedState.windowPosition = nil
		speedState.windowDirection = nil
	end,
})

WalkSpeedSlider = MoveTab:CreateSlider({
	name = "이동 속도",
	description = "걸을 때 목표 속도(studs/s). 게임 자연 이동은 약 10 studs/s. 위 토글을 켜야 적용됩니다.",
	range = { 8, 250 },
	increment = 1,
	value = moveState.walkSpeed,
	suffix = " studs/s",
	callback = function(value)
		moveState.walkSpeed = value
		speedState.trim = 0
	end,
})

JumpPowerSlider = MoveTab:CreateSlider({
	name = "점프력",
	description = "SkinModule.JumpPower (게임 기본 13). 점프 높이 ∝ 값² — 실측 13→5.9, 26→24.6, 39→54.7 스터드.",
	range = { 1, 50 },
	increment = 1,
	value = moveState.jumpPower,
	suffix = "",
	callback = function(value)
		moveState.jumpPower = value
		moveState.jumpDirty = true
		applyJumpPower()
	end,
})

MoveTab:CreateButton({
	name = "속도 · 점프력 기본값으로",
	description = "이동 속도 16 studs/s · 점프력 13 으로 되돌립니다.",
	callback = function()
		moveState.speedEnabled = false
		moveState.walkSpeed = 16
		moveState.jumpPower = 13
		speedState.trim = 0
		pcall(function()
			WalkSpeedToggle:Set(false, true)
		end)
		pcall(function()
			WalkSpeedSlider:Set(16, true)
		end)
		pcall(function()
			JumpPowerSlider:Set(13, true)
		end)
		moveState.jumpDirty = false
		applyJumpPower()
		moveLog("이동 속도 16 · 점프력 13 으로 되돌렸습니다.")
	end,
})

MoveTab:CreateDivider({ text = "비행 (Fly)" })

MoveTab:CreateSlider({
	name = "비행 속도",
	description = "비행 중 WASD 이동 속도(studs/s).",
	range = { 10, 400 },
	increment = 1,
	value = moveState.flySpeed,
	suffix = " studs/s",
	callback = function(value)
		moveState.flySpeed = value
	end,
})

moveState.flyToggle = MoveTab:CreateToggle({
	name = "비행 (Fly) 켜기",
	description = "WASD = 카메라 기준 이동 · Space = 상승 · LeftCtrl = 하강. 끄면 아래 지면으로 착지합니다.",
	value = false,
	callback = function(value)
		if value then
			local ok, message = startFly()
			if ok then
				moveLog(string.format("비행 시작 — WASD(카메라 기준) · Space 상승 · LeftCtrl 하강 · %.0f studs/s", moveState.flySpeed))
			else
				moveLog("비행 실패 — " .. tostring(message))
				pcall(function()
					moveState.flyToggle:Set(false, true)
				end)
			end
		else
			stopFly()
		end
	end,
})

MoveTab:CreateDivider({ text = "노클립 (Noclip)" })

moveState.noclipToggle = MoveTab:CreateToggle({
	name = "노클립 켜기",
	description = "캐릭터 전 파츠 CanCollide=false 로 벽을 통과합니다. 끄면 시작 전 충돌 상태로 복원합니다. 비행과 함께 켜도 됩니다.",
	value = false,
	callback = function(value)
		setNoclip(value == true)
	end,
})

MoveTab:CreateDivider({ text = "로그" })

MoveConsole = MoveTab:CreateConsole({
	name = "이동 로그",
	height = 150,
	follow = true,
	maxLines = 200,
})

MoveTab:CreateDivider({ text = t("언어") })

do
	local langOptions = {}
	for _, code in ipairs(LANG_ORDER) do
		table.insert(langOptions, LANGUAGES[code])
	end
	local currentLabel = LANGUAGES[CURRENT_LANG]
	local langDropdown
	langDropdown = MoveTab:CreateDropdown({
		name = t("언어 선택"),
		description = t("언어 변경 시 GUI가 새 언어로 다시 로드됩니다."),
		options = langOptions,
		currentOption = currentLabel,
		callback = function(selected)
			local code = nil
			for candidate, label in pairs(LANGUAGES) do
				if label == selected then
					code = candidate
					break
				end
			end
			if not code or code == CURRENT_LANG then
				return
			end
			setSavedLanguage(code)
			task.spawn(function()
				pcall(function()
					if env.__StaycationToolkitCleanup then
						pcall(env.__StaycationToolkitCleanup)
					end
				end)
				pcall(function()
					if env.__StaycationToolkit and env.__StaycationToolkit.Unload then
						env.__StaycationToolkit:Unload()
					end
				end)
				task.wait(0.5)
				local source = nil
				pcall(function()
					source = readfile("staycation-toolkit.luau")
				end)
				if type(source) == "string" and source ~= "" then
					local fn = loadstring(source)
					if fn then
						pcall(fn)
					end
				end
			end)
		end,
	})
end

-- ── 탭 4: 텔레포트 ───────────────────────────────────────────────────────────
local TeleportTab = Window:CreateTab({ name = "텔레포트" })
local TeleportConsole

local function teleportLog(text)
	pcall(function()
		TeleportConsole:Append(text)
	end)
end

local function doTeleport(action)
	local ok, message = action()
	teleportLog((ok and "[이동] " or "[이동 불가] ") .. tostring(message))
	Window:Notify({ title = ok and "이동" or "이동 불가", content = tostring(message) })
	return ok, message
end

TeleportTab:CreateText({ name = "현재 위치", text = "현재 place: " .. currentPlaceLabel() })

TeleportTab:CreateDivider({ text = "Home" })

TeleportTab:CreateButton({
	name = "Home 으로 복귀",
	description = "PlaceIDs.Home (15240723287) 로 TeleportService:Teleport 로 이동합니다.",
	callback = function()
		doTeleport(goHome)
	end,
})

TeleportTab:CreateDivider({ text = "Hide and Seek" })

TeleportTab:CreateButton({
	name = "Hide and Seek · Store",
	description = "Play:InvokeServer(\"Store\") — 서버가 PlaceIDs.HideAndSeek_Store 로 이동합니다.",
	callback = function()
		doTeleport(function()
			return enterHideAndSeek("Store", "Hide and Seek Store")
		end)
	end,
})

TeleportTab:CreateButton({
	name = "Hide and Seek · Playground",
	description = "Play:InvokeServer(\"Playground\") — 서버가 PlaceIDs.HideAndSeek_Playground 로 이동합니다.",
	callback = function()
		doTeleport(function()
			return enterHideAndSeek("Playground", "Hide and Seek Playground")
		end)
	end,
})

TeleportTab:CreateDivider({ text = "Juice Party" })

TeleportTab:CreateButton({
	name = "Juice Party",
	description = "Play:InvokeServer(nil) — 서버가 PlaceIDs.JuiceParty 로 이동합니다.",
	callback = function()
		doTeleport(enterJuiceParty)
	end,
})

TeleportTab:CreateDivider({ text = "환경 출입구" })

TeleportTab:CreateButton({
	name = "Toilet Boss · Edamame Mansion",
	description = "변기 Zone 안으로 들어갑니다. 약 10초 뒤 에도마메 보스전으로 이동합니다.",
	callback = function()
		doTeleport(enterToiletBoss)
	end,
})

TeleportTab:CreateButton({
	name = "Small Farm · 환풍구",
	description = "Ventilation.GoTeleportZone 안으로 들어갑니다. 약 4초 뒤 Small Farm 으로 이동합니다.",
	callback = function()
		doTeleport(enterSmallFarm)
	end,
})

TeleportTab:CreateButton({
	name = "Dark Places · 쿨러박스",
	description = "쿨러박스 안으로 들어갑니다. 최대 15초 뒤 Dark Places 로 이동합니다.",
	callback = function()
		doTeleport(enterDarkPlaces)
	end,
})

TeleportTab:CreateDivider({ text = "자동 수집" })

TeleportTab:CreateToggle({
	name = "이동 후 자동 수집 (queue_on_teleport)",
	value = true,
	callback = function(value)
		state.autoCollect = value
		if value then
			Window:Notify({ title = "자동 수집 켬", content = "다음 이동 시 도착하자마자 수집을 시작합니다." })
		else
			if type(clear_teleport_queue) == "function" then
				pcall(clear_teleport_queue)
			end
			Window:Notify({ title = "자동 수집 끔", content = "예약된 큐도 함께 지웠습니다." })
		end
	end,
})

TeleportTab:CreateDivider({ text = "로그" })

TeleportConsole = TeleportTab:CreateConsole({
	name = "텔레포트 로그",
	height = 150,
	follow = true,
	maxLines = 200,
})

-- ── 탭 5: 모드 자동화 (포인트 · 리워드) ──────────────────────────────────────
local AutoTab = Window:CreateTab({ name = "모드 자동화" })

AutoTab:CreateText({
	name = "Hide and Seek · Juice Party",
	text = "모드 place(Playground / Store / Juice Party)에서 포인트를 자동으로 모으고 리워드를 구매합니다. 리워드 구매는 PointData 폴더와 GetReward 리모트가 있으면 동작합니다.",
})

automationStatusLabel = AutoTab:CreateText({
	name = "현재 상태",
	text = "상태 확인 중...",
})

AutoTab:CreateDivider({ text = "리워드" })

AutoTab:CreateToggle({
	name = "리워드 자동 구매",
	description = "잔액이 되는 가장 싼 미보유 리워드부터 GetReward:InvokeServer(cost) 로 구매합니다. 호출 간격 2.3초, 서버 거부 시 30초 뒤 재시도.",
	value = false,
	callback = function(value)
		setAutoReward(value)
	end,
})

AutoTab:CreateButton({
	name = "리워드 목록 · 잔액 확인",
	description = "현재 모드의 RewardsData 와 잔액, 보유 여부를 로그에 출력합니다.",
	callback = function()
		refreshRewardReport(getModeContext())
	end,
})

AutoTab:CreateDivider({ text = "Hide and Seek" })

AutoTab:CreateToggle({
	name = "Hide and Seek 자동 (탐정 → 히더 찾기)",
	description = "AreDetectivesAwake 가 켜진 라운드에서 탐정이면 아직 못 찾은 히더 옆으로 PivotTo → FindHider:InvokeServer. 히더 역할이면 라운드 종료까지 대기. 라운드는 서버가 자동으로 재시작합니다.",
	value = false,
	callback = function(value)
		setAutoHideAndSeek(value)
	end,
})

AutoTab:CreateDivider({ text = "Juice Party" })

AutoTab:CreateToggle({
	name = "Juice Party 자동 (적 추적 사격)",
	description = "가장 가까운 상대 팀 생존자 옆으로 PivotTo → 0.4초 뒤 ShotReplicationHandler:SendShot. 사망 시 리스폰을 기다렸다가 재개합니다.",
	value = false,
	callback = function(value)
		setAutoJuiceParty(value)
	end,
})

AutoTab:CreateDivider({ text = "로그" })

AutoConsole = AutoTab:CreateConsole({
	name = "자동화 로그",
	height = 170,
	follow = true,
	maxLines = 200,
})
autoConsole = AutoConsole

-- ── 초기화 ───────────────────────────────────────────────────────────────────
refreshPlayerList()

pcall(function()
	TeleportConsole:Append(string.format("%s%s (%d)", t("현재 place: "), currentPlaceLabel(), game.PlaceId))
	TeleportConsole:Append(t("모드 입장 전 스킨 조건은 자동으로 맞춥니다."))
end)

startAutomationWorker()
updateAutomationStatus(getModeContext())

installHomeTeleportGuard()
refreshHomeGuardRemotes()
syncRejoinQueue()

-- 콘솔에서 검증할 수 있게 노출
env.__StaycationToolkitTest = {
	Window = Window,
	state = state,
	flingState = flingState,
	flingLabelToName = function()
		return flingLabelToName
	end,
	FlingDropdown = FlingDropdown,
	flingOnce = flingOnce,
	setFlingRepeat = setFlingRepeat,
	resolveTargetPlayer = resolveTargetPlayer,
	refreshPlayerList = refreshPlayerList,
	startSpectate = startSpectate,
	stopSpectate = stopSpectate,
	spectateState = spectateState,
	moveState = moveState,
	flyState = flyState,
	speedState = speedState,
	currentLang = CURRENT_LANG,
	translate = t,
	startFly = startFly,
	stopFly = stopFly,
	noclipState = noclipState,
	setNoclip = setNoclip,
	applyNoclip = applyNoclip,
	restoreNoclip = restoreNoclip,
	applyJumpPower = applyJumpPower,
	getMovementHandler = getMovementHandler,
	formatPlayer = formatPlayer,
	runCollect = runCollect,
	collectOne = collectOne,
	buildTargets = buildTargets,
	ensureValidSkin = ensureValidSkin,
	equipSkin = equipSkin,
	enterHideAndSeek = enterHideAndSeek,
	enterJuiceParty = enterJuiceParty,
	enterToiletBoss = enterToiletBoss,
	enterSmallFarm = enterSmallFarm,
	enterDarkPlaces = enterDarkPlaces,
	goHome = goHome,
	getPushEvent = getPushEvent,
	AUTO_COLLECT_SOURCE = AUTO_COLLECT_SOURCE,
	automationState = automationState,
	homeGuard = homeGuard,
	installHomeTeleportGuard = installHomeTeleportGuard,
	refreshHomeGuardRemotes = refreshHomeGuardRemotes,
	syncRejoinQueue = syncRejoinQueue,
	buildRejoinSource = buildRejoinSource,
	applyRestoredAutomation = applyRestoredAutomation,
	getModeContext = getModeContext,
	getModePoints = getModePoints,
	getRewardData = getRewardData,
	getRewardList = getRewardList,
	isSkinCollected = isSkinCollected,
	refreshRewardReport = refreshRewardReport,
	setAutoReward = setAutoReward,
	setAutoHideAndSeek = setAutoHideAndSeek,
	setAutoJuiceParty = setAutoJuiceParty,
	processAutoReward = processAutoReward,
	processAutoHideAndSeek = processAutoHideAndSeek,
	processAutoJuiceParty = processAutoJuiceParty,
	updateAutomationStatus = updateAutomationStatus,
}

Window:Notify({
	title = "비밀 정착소 통합 도구",
	content = string.format("%s · 보유 %s종 — 준비 완료", currentPlaceLabel(), tostring(ownedCount)),
})

print(string.format(
	"[staycation-toolkit] loaded — place %s (%s) · 홈 방어 %s",
	tostring(game.PlaceId),
	currentPlaceLabel(),
	homeGuard.installed and "설치" or "미설치"
))

