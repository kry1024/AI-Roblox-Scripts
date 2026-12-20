-- Secret Staycation (비밀 정착소) — 통합 도구
--   · 스킨 수집 (현재 place 전용)
--   · 플레이어 날리기 (게임 정식 Push 리모트 + 근접 PivotTo) · 관전 (로컬 카메라)
--   · 모드/맵 텔레포트 (Play 리모트 / 출입구 Zone 진입 / Home TeleportAsync)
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

env.__StaycationToolkitCleanup = function()
	if spectateState.active then
		stopSpectate(true)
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
-- GUI (Rayfield Gen2)
-- ─────────────────────────────────────────────────────────────────────────────
local okLoad, Rayfield = pcall(function()
	return loadstring(game:HttpGet("https://sirius.menu/gen2"))()
end)
assert(okLoad and Rayfield, "Rayfield Gen2 로드 실패: " .. tostring(Rayfield))

local collectionFolder = getCollectionFolder()
local ownedCount = collectionFolder and collectionFolder:GetAttribute("Length") or 0

local Window = Rayfield:CreateWindow({
	name = "비밀 정착소 통합 도구",
	subtitle = string.format("%s · 보유 %s종", currentPlaceLabel(), tostring(ownedCount)),
	sidebarLayout = true,
})
env.__StaycationToolkit = Window

-- ── 탭 1: 스킨 수집 ──────────────────────────────────────────────────────────
local CollectTab = Window:CreateTab({ name = "스킨 수집" })

CollectTab:CreateText({ name = "현재 위치", text = "현재 place: " .. currentPlaceLabel() })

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

-- ── 탭 3: 텔레포트 ───────────────────────────────────────────────────────────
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

-- ── 초기화 ───────────────────────────────────────────────────────────────────
refreshPlayerList()

pcall(function()
	TeleportConsole:Append(string.format("현재 place: %s (%d)", currentPlaceLabel(), game.PlaceId))
	TeleportConsole:Append("모드 입장 전 스킨 조건은 자동으로 맞춥니다.")
end)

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
}

Window:Notify({
	title = "비밀 정착소 통합 도구",
	content = string.format("%s · 보유 %s종 — 준비 완료", currentPlaceLabel(), tostring(ownedCount)),
})

print("[staycation-toolkit] loaded — place " .. tostring(game.PlaceId) .. " (" .. currentPlaceLabel() .. ")")

