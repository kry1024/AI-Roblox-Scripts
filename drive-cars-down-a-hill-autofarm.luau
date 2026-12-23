--[[
    Drive Cars Down A Hill — 오토팜 (자동 코인 · 자동 구매)
    Developer: 0xKun1
    Game: 🐮🚗 Drive Cars Down A Hill!
    PlaceId: 15200690018
    PlaceVersion: 112
    Anticheat: 클라이언트 안티치트 없음(라이브 스캔) — __namecall 가드 + PivotTo 전용 이동으로 대응
    Executor: Real
    Last dumped: 2026-12-23

    [안티치트 — 라이브 확인]
      · dump-anticheat-hooks (scanConnections: true): DataModel __index/__namecall/__newindex 모두
        평범한 C 클로저, LikelyHooked=false, 출처를 알 수 없는 per-frame 연결 0개.
      · 424개 클라이언트 스크립트 script-grep: "HackDetected" 0건, kick/ban 검사 0건.
      · Remotes 하위(RemoteEvent/RemoteFunction) 이름 중 kick/ban/report/detect/hack/cheat 를
        포함하는 리모트 0건.
      → 클라이언트에서 도는 안티치트는 없다. 남은 건 서버 측 판정뿐이므로 클라이언트가 우회할
        훅 대상이 없고, 대신 "탐지될 흔적을 만들지 않는다":
        BodyGyro / BodyVelocity 를 전혀 만들지 않고, 차량 이동은 전부 car:PivotTo(CFrame) 로만 한다.
      · 그래도 세션당 1회 __namecall 훅을 설치해 둔다(추후 추가되는 kick/ban/report 류 이름의
        리모트를 자동 차단). 현재 차단 대상 0개.

    [자동 코인 — 체크포인트 텔레포트 파밍, 라이브 검증]
      · 체크포인트 진행은 서버가 "운전석(CarSeatDriver)에 앉은 차량이 체크포인트 안에 있는가"로
        판정한다. 승객석(Seat)에 앉으면 Cash 는 들어와도 cp 가 오르지 않는다(Cheeseroll 실측).
        → 반드시 CarSeatDriver 좌석에 앉는다.
      · 절차(실측):
        1) ReplicatedStorage.Remotes.DispenseVehicle:FireServer("Beater", camera.CFrame)
           → workspace[LocalPlayer.Name .. "sCar"] 모델이 Beater 로 교체·장착된다
             (모델 attribute CarType="Beater"). 다른 차량을 보유/장착 중이어도 Beater 로 되돌아온다.
        2) 차량의 CarSeats.CarSeatDriver 에 Seat:Sit(Humanoid) 로 탑승.
        3) car:PivotTo(CFrame.new(체크포인트 좌표)) → 약 0.2~0.7초 안에 cp 증가,
           약 1초 안에 Cash 지급. 체크포인트당 2.2초 체류(지급이 cp 진행보다 늦게 오는 경우 있음).
      · 이동 정리(2026-12-23 수정): 토글 OFF · 언로드 · 사이클 실패/중단 시 standUp()으로
        운전석에서 확실히 내려오게 했다. 종전에는 착석한 채로 남아 걷기/점프가 막혔다.
      · CP 텔레포트는 차량 현재 회전을 유지하고 속도를 0으로 settle 한다(identity 스냅 방지).
        4) CP6 다음의 피니시 패드로 넘어가면 서버가 클라이언트를 텔레포트시켜 파밍이 끊긴다(실측)
           → 피니시는 건드리지 않는다.
        5) TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
           → 같은 JobId 로 재입장, cp 는 1 로 초기화, Cash 는 유지(실측).
      · 체크포인트 좌표 (Workspace.StaticIgnore.CheckpointBounds, attribute CheckpointIndex,
        CollectionService tag "Checkpoint" 라이브 덤프, 2026-12-22):
          CP2 (-81.8, 560, 208.6)   CP3 (-81.8, -1094, 6277.6)   CP4 (-65.8, -2336, 9420.6)
          CP5 (-65.8, -3070, 13177.6)   CP6 (-65.0, -2743, 16128)
      · 실측 지급(판마다 변동): CP2 +9,584~10,006 / CP3 +7,565~12,736 / CP4 +4,042~6,188
        CP5 +9,188 / CP6 +9,498

    [자동 구매 — 라이브 검증]
      · 카탈로그: require(ReplicatedStorage.ClientServices.ClientLiveOpsService):waitForDataReady().Vehicles
        (82종, Name / DisplayName / Price / ChassisVersion / Unavailable / Stats)
      · 보유: Remotes.VehicleOwnership.getOwnedVehicles:InvokeServer() → { [Name] = true }
      · 구매: 보유하지 않은 차량 이름으로 DispenseVehicle:FireServer(Name, camera.CFrame)
        → 서버가 Cash 차감 후 carPurchaseAttempted:FireClient(true) (실패 false)
        → 장착 차량이 새 차량으로 바뀌고 새 차량 모델이 워크스페이스에 스폰된다(실측: Cheeseroll $5,000).
      · 구매 대상: Unavailable ~= true, ChassisVersion ~= 1 (현재 V2 상점에서 숨기는 구형 섀시),
        Price > 0, 미보유, 잔액 >= 가격. 싼 차부터 구매.
      · 직전 소환/구매 직후(0.4초 뒤) 보낸 DispenseVehicle 은 서버가 응답 없이 버린다(실측:
        25초 무응답, 약 1초 뒤 재요청은 통과). 버려진 요청은 차감도 없다 → 응답이 없으면
        1.5초 뒤 같은 차량으로 재시도하고, 구매 성공 후 다음 차량까지 1.5초 쉰다.
      · 서버가 carPurchaseAttempted(false) 로 거부한 차량은 10분간 건너뛰고 다음 후보를
        계속 시도한다. 실측: Lance 는 잔액 $162,618 로도 거부됨(같은 가격대 RustBucket
        $100,000 은 구매 성공) — 차량별 해금 조건이 있는 것으로 보인다.

    [재입장 부트스트랩 — queue_on_teleport, 실측 함정 반영]
      · 큐 스크립트는 (1) LocalPlayer 등장 + game:IsLoaded() 대기, (2) raw GitHub 에서 본문 HttpGet,
        실패 시 readfile("drive-cars-down-a-hill-autofarm.luau") 폴백, (3) loadstring 후
        { resume = true, autoCoin, autoBuy } 를 인자로 실행 → 토글 복원.
      · 큐 실행 안에서는 queue_on_teleport 를 부르지 않는다(연쇄 실행 방지).
        재입장 복원 후 REJOIN_SETTLE 초가 지나야 재큐잉한다.
      · 큐는 clear_teleport_queue + queue_on_teleport 로 항상 1개만 유지한다.
      · 재입장 직후 leaderstats.Cash 는 서버 데이터가 도착하기 전까지 -1 로 읽힌다(실측).
        음수는 "로딩 중"으로 표시하고, 준비될 때까지 첫 사이클을 미룬다.
      · 게임 로딩 화면(pInit)이 끝나기 전에는 체크포인트 진행이 서버에 반영되지 않는다
        (실측: 로딩 중 CP2 텔레포트 3회 연속 무반응). 첫 사이클은 로딩 화면 TextLabel 이
        "READY, SET, GO!!!" 로 바뀔 때까지(최대 30초) 기다렸다 시작한다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes", 30)
local leaderstats = LocalPlayer:WaitForChild("leaderstats", 30)
local CashValue = leaderstats and leaderstats:WaitForChild("Cash", 30)
assert(Remotes, "Remotes를 찾지 못했습니다")
assert(CashValue, "leaderstats.Cash를 찾지 못했습니다")

local SCRIPT_FILE = "drive-cars-down-a-hill-autofarm.luau"
local SCRIPT_URL = "https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/drive-cars-down-a-hill-autofarm.luau"
local RAYFIELD_URL = "https://sirius.menu/gen2"

local FARM_CAR = "Beater"
local LAST_CHECKPOINT = 6
local CHECKPOINT_DWELL = 2.2
local CHECKPOINT_WAIT = 3.2
local CHECKPOINT_ATTEMPTS = 3
local REJOIN_SETTLE = 20
local REJOIN_RETRY_WAIT = 5
local BUY_POLL_INTERVAL = 2
local BUY_EVENT_TIMEOUT = 6
local BUY_REJECT_COOLDOWN = 600

local CHECKPOINT_TARGETS = {
	[2] = Vector3.new(-81.8, 560, 208.6),
	[3] = Vector3.new(-81.8, -1094, 6277.6),
	[4] = Vector3.new(-65.8, -2336, 9420.6),
	[5] = Vector3.new(-65.8, -3070, 13177.6),
	[6] = Vector3.new(-65.0, -2743, 16128),
}

local GUARD_NAME_PATTERNS = { "kick", "ban", "report", "detect", "hack", "cheat" }

-- ─────────────────────────────────────────────────────────────────────────────
-- 초기화 · 이전 인스턴스 정리
-- ─────────────────────────────────────────────────────────────────────────────
local opts = ...
local hasOpts = type(opts) == "table"
local resumed = hasOpts and opts.resume == true

local env = getgenv()
if env.__DriveCarsAutoFarm then
	pcall(function()
		env.__DriveCarsAutoFarm.unload()
	end)
	env.__DriveCarsAutoFarm = nil
end

local state = {
	alive = true,
	autoCoin = hasOpts and opts.autoCoin == true,
	autoBuy = hasOpts and opts.autoBuy == true,
	busy = false,
	failStreak = 0,
	purchases = 0,
	blocked = {},
	cp = nil,
	equipped = nil,
	status = "대기 중",
}

local rejoin = {
	source = nil,
	queued = false,
	notBefore = resumed and (os.clock() + REJOIN_SETTLE) or 0,
	queuedAt = 0,
}

local guard = env.__DriveCarsGuard
if type(guard) ~= "table" then
	guard = { installed = false, active = false, targets = {}, blocks = 0, original = nil }
	env.__DriveCarsGuard = guard
end
guard.active = true

-- ─────────────────────────────────────────────────────────────────────────────
-- 공통 유틸
-- ─────────────────────────────────────────────────────────────────────────────
local console = nil
local statusText = nil
local Window = nil
local handle = nil

local function log(message)
	local line = tostring(message)
	print("[drive-cars-autofarm] " .. line)
	if console then
		pcall(function()
			console:Append(string.format("[%s] %s", os.date("%H:%M:%S"), line))
		end)
	end
end

local function formatNumber(value)
	local number = tonumber(value) or 0
	local text = string.format("%d", math.floor(number))
	local sign = ""
	if string.sub(text, 1, 1) == "-" then
		sign = "-"
		text = string.sub(text, 2)
	end
	local grouped = string.gsub(string.reverse(text), "(%d%d%d)", "%1,")
	if string.sub(grouped, -1) == "," then
		grouped = string.sub(grouped, 1, -2)
	end
	return sign .. string.reverse(grouped)
end

local function countKeys(tbl)
	local count = 0
	for _ in pairs(tbl) do
		count += 1
	end
	return count
end

-- 재입장 직후 leaderstats.Cash 는 서버 데이터가 오기 전까지 -1 로 읽힌다(실측).
-- 음수는 "아직 로드되지 않음"으로 취급하고 0 으로 잘못 쓰지 않는다.
local function readCash()
	local value = CashValue.Value
	if type(value) ~= "number" or value < 0 then
		return nil
	end
	return value
end

local function cashLabel()
	local cash = readCash()
	if cash then
		return "$" .. formatNumber(cash)
	end
	return "로딩 중"
end

local function waitWhileAlive(seconds)
	local deadline = os.clock() + seconds
	while state.alive and os.clock() < deadline do
		task.wait(math.min(0.1, math.max(deadline - os.clock(), 0)))
	end
end

local function getCharacter()
	local character = LocalPlayer.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not rootPart or humanoid.Health <= 0 then
		return nil
	end
	return character, humanoid
end

local function waitForCharacter(timeout)
	local deadline = os.clock() + timeout
	while state.alive do
		local character, humanoid = getCharacter()
		if character then
			return character, humanoid
		end
		if os.clock() >= deadline then
			break
		end
		task.wait(0.1)
	end
	return nil
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 안티치트 가드 (세션당 1회 설치, kick/ban/report 류 이름의 리모트만 차단)
-- ─────────────────────────────────────────────────────────────────────────────
-- 착석 해제: Sit=false 후 SeatPart 가 실제로 비워질 때까지 확인한다.
-- 토글 OFF · 언로드 · 사이클 실패 시 이걸 안 거치면 캐릭터가 운전석에 앉은 채로 남아
-- 걷기/점프가 막히고 이동이 어색해진다(2026-12-23 수정).
local function standUp()
	local character, humanoid = getCharacter()
	if not character or not humanoid.SeatPart then
		return true
	end
	local ok = pcall(function()
		humanoid.Sit = false
	end)
	if not ok then
		return false
	end
	local deadline = os.clock() + 2
	while os.clock() < deadline and humanoid.SeatPart do
		task.wait(0.05)
	end
	return humanoid.SeatPart == nil
end

local function refreshGuardTargets()
	local targets = {}
	for _, descendant in ipairs(Remotes:GetDescendants()) do
		if descendant:IsA("RemoteEvent") or descendant:IsA("RemoteFunction") then
			local lower = string.lower(descendant.Name)
			for _, pattern in ipairs(GUARD_NAME_PATTERNS) do
				if string.find(lower, pattern, 1, true) then
					targets[descendant] = true
					break
				end
			end
		end
	end
	guard.targets = targets
	return targets
end

local function installGuard()
	if guard.installed then
		return true
	end
	if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then
		return false
	end
	local ok = pcall(function()
		local original
		original = hookmetamethod(game, "__namecall", function(self, ...)
			if guard.active and guard.targets[self] then
				local method = getnamecallmethod()
				if method == "FireServer" or method == "InvokeServer" then
					guard.blocks = guard.blocks + 1
					guard.lastBlockAt = os.clock()
					return nil
				end
			end
			return original(self, ...)
		end)
		guard.original = original
	end)
	guard.installed = ok and guard.original ~= nil
	return guard.installed
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 게임 리모트 · 차량
-- ─────────────────────────────────────────────────────────────────────────────
local function fetchCheckpoint()
	local ok, cp = pcall(function()
		return Remotes.getCurrentCheckpoint:InvokeServer()
	end)
	if ok and type(cp) == "number" then
		return cp
	end
	return nil
end

local function fetchEquipped()
	local ok, name = pcall(function()
		return Remotes.getEquippedVehicle:InvokeServer()
	end)
	if ok and type(name) == "string" then
		return name
	end
	return nil
end

local function fetchOwned()
	local folder = Remotes:FindFirstChild("VehicleOwnership")
	local remote = folder and folder:FindFirstChild("getOwnedVehicles")
	if not remote then
		remote = Remotes:FindFirstChild("getOwnedVehicles")
	end
	if not remote then
		return nil
	end
	local ok, owned = pcall(function()
		return remote:InvokeServer()
	end)
	if ok and type(owned) == "table" then
		return owned
	end
	return nil
end

local function getCar()
	return Workspace:FindFirstChild(LocalPlayer.Name .. "sCar")
end

local function findDriverSeat(car)
	local seats = car and car:FindFirstChild("CarSeats")
	if not seats then
		return nil
	end
	for _, child in ipairs(seats:GetChildren()) do
		if (child:IsA("Seat") or child:IsA("VehicleSeat")) and string.find(string.lower(child.Name), "driver", 1, true) then
			return child
		end
	end
	return nil
end

local function sitDriver(car)
	local character, humanoid = getCharacter()
	if not character then
		return false, "캐릭터 없음"
	end
	local seat = findDriverSeat(car)
	if not seat then
		return false, "운전석(CarSeatDriver) 없음"
	end
	if humanoid.SeatPart ~= seat then
		local ok = pcall(function()
			seat:Sit(humanoid)
		end)
		if not ok then
			return false, "Seat:Sit 실패"
		end
		local deadline = os.clock() + 2
		while os.clock() < deadline and humanoid.SeatPart ~= seat do
			task.wait(0.05)
		end
	end
	if humanoid.SeatPart ~= seat then
		return false, "운전석 탑승 실패 (SeatPart=" .. tostring(humanoid.SeatPart and humanoid.SeatPart.Name) .. ")"
	end
	return true
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 재입장 큐 (queue_on_teleport)
-- ─────────────────────────────────────────────────────────────────────────────
local function buildRejoinSource()
	local flags = string.format(
		"{ resume = true, autoCoin = %s, autoBuy = %s }",
		state.autoCoin and "true" or "false",
		state.autoBuy and "true" or "false"
	)
	return string.format([[
local Players = game:GetService("Players")
local genv = getgenv()
if genv.__DriveCarsRejoinHandled then
	return
end
local playerDeadline = os.clock() + 45
while not Players.LocalPlayer do
	if os.clock() >= playerDeadline then
		warn("[drive-cars-rejoin] LocalPlayer timeout")
		return
	end
	task.wait(0.05)
end
local loadDeadline = os.clock() + 30
while not game:IsLoaded() and os.clock() < loadDeadline do
	task.wait(0.1)
end
if genv.__DriveCarsRejoinHandled then
	return
end
genv.__DriveCarsRejoinHandled = true
local chunk = nil
local compileErr = nil
local httpOk, httpResult = pcall(game.HttpGet, game, %q)
if httpOk and type(httpResult) == "string" and #httpResult > 0 then
	chunk, compileErr = loadstring(httpResult, "@drive-cars-autofarm-rejoin")
end
if not chunk then
	local fileOk, fileResult = pcall(readfile, %q)
	if fileOk and type(fileResult) == "string" and #fileResult > 0 then
		chunk, compileErr = loadstring(fileResult, "@drive-cars-autofarm-rejoin")
	end
end
if not chunk then
	warn("[drive-cars-rejoin] source unavailable or compile failed: " .. tostring(compileErr))
	return
end
local runOk, runErr = pcall(chunk, %s)
if not runOk then
	warn("[drive-cars-rejoin] run failed: " .. tostring(runErr))
end
]], SCRIPT_URL, SCRIPT_FILE, flags)
end

local function syncRejoinQueue()
	if not state.autoCoin then
		if rejoin.queued and type(clear_teleport_queue) == "function" then
			pcall(clear_teleport_queue)
		end
		rejoin.queued = false
		rejoin.source = nil
		return true
	end
	if os.clock() < rejoin.notBefore then
		return false
	end
	local source = buildRejoinSource()
	if rejoin.queued and rejoin.source == source then
		return true
	end
	if type(queue_on_teleport) ~= "function" then
		return false
	end
	if type(clear_teleport_queue) == "function" then
		pcall(clear_teleport_queue)
	end
	local ok, err = pcall(queue_on_teleport, source)
	if not ok then
		log("재입장 큐 실패: " .. tostring(err):sub(1, 160))
		rejoin.queued = false
		rejoin.source = nil
		return false
	end
	rejoin.queued = true
	rejoin.source = source
	rejoin.queuedAt = os.clock()
	return true
end

local function rejoinSameServer()
	if os.clock() < rejoin.notBefore then
		local remain = rejoin.notBefore - os.clock()
		state.status = string.format("재입장 대기 %.0f초", remain)
		waitWhileAlive(remain)
	end
	if not (state.alive and state.autoCoin) then
		return false, "사용자 중지"
	end
	if not syncRejoinQueue() then
		return false, "재입장 큐 설정 실패"
	end
	state.status = "같은 서버 재입장"
	local ok, err = pcall(function()
		TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
	end)
	if not ok then
		return false, "TeleportToPlaceInstance 실패: " .. tostring(err)
	end
	return true, "요청됨"
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 자동 구매
-- ─────────────────────────────────────────────────────────────────────────────
local function getVehicleCatalog()
	local ok, service = pcall(function()
		local clientServices = ReplicatedStorage:WaitForChild("ClientServices", 15)
		local moduleName = "ClientLiveOpsService"
		local moduleScript = clientServices and clientServices:WaitForChild(moduleName, 15)
		if not moduleScript then
			return nil
		end
		return require(moduleScript)
	end)
	if not ok or type(service) ~= "table" or type(service.waitForDataReady) ~= "function" then
		return nil, "ClientLiveOpsService 로드 실패"
	end
	local okReady, data = pcall(function()
		return service:waitForDataReady()
	end)
	if not okReady or type(data) ~= "table" or type(data.Vehicles) ~= "table" then
		return nil, "Vehicles 데이터 로드 실패"
	end
	return data.Vehicles
end

local function spawnPosition()
	local camera = Workspace.CurrentCamera
	return camera and camera.CFrame or CFrame.new(0, 200, 0)
end

-- 직전 소환/구매가 끝나기 전에 보낸 DispenseVehicle 은 서버가 응답 없이 버린다(실측:
-- 구매 이벤트 0.4초 뒤 재요청 → 25초간 무응답, 1초 뒤 재요청 → 통과). 그래서
-- 응답이 없으면 1.5초 뒤 같은 차량으로 한 번 더 시도한다. 버려진 요청은 차감도 없다.
local function purchaseVehicle(name)
	for attempt = 1, 2 do
		if not (state.alive and state.autoBuy) then
			return false, "사용자 중지"
		end
		local confirmed = nil
		local connection = Remotes.carPurchaseAttempted.OnClientEvent:Connect(function(success)
			confirmed = success == true
		end)

		if attempt == 1 then
			standUp()
		end

		local okFire = pcall(function()
			Remotes.DispenseVehicle:FireServer(name, spawnPosition())
		end)
		if not okFire then
			connection:Disconnect()
			return false, "DispenseVehicle 호출 실패"
		end

		local deadline = os.clock() + BUY_EVENT_TIMEOUT
		while confirmed == nil and os.clock() < deadline and state.alive do
			task.wait(0.05)
		end
		connection:Disconnect()

		if confirmed == true then
			return true, "구매 확인"
		end
		if confirmed == false then
			return false, "잔액 부족 또는 구매 조건 미충족", true
		end

		task.wait(0.5)
		local owned = fetchOwned()
		if owned and owned[name] == true then
			return true, "보유 목록으로 확인"
		end
		if attempt < 2 then
			waitWhileAlive(1.5)
		end
	end
	return false, "carPurchaseAttempted 응답 없음"
end

local function runAutoBuy()
	local balance = readCash()
	if not balance then
		return true, 0
	end
	local vehicles, catalogError = getVehicleCatalog()
	if not vehicles then
		return false, catalogError
	end
	local owned = fetchOwned()
	if not owned then
		return false, "보유 차량 목록 조회 실패"
	end

	local candidates = {}
	for name, info in pairs(vehicles) do
		if type(name) == "string" and type(info) == "table" then
			local price = tonumber(info.Price)
			if price
				and price > 0
				and info.Unavailable ~= true
				and info.ChassisVersion ~= 1
				and owned[name] ~= true
			then
				candidates[#candidates + 1] = {
					name = name,
					price = price,
					display = tostring(info.DisplayName or name),
				}
			end
		end
	end
	table.sort(candidates, function(a, b)
		return a.price < b.price
	end)

	local bought = 0
	for _, candidate in ipairs(candidates) do
		if not (state.alive and state.autoBuy) then
			break
		end
		local currentBalance = readCash()
		if not currentBalance or candidate.price > currentBalance then
			break
		end
		local blockedUntil = state.blocked[candidate.name]
		if blockedUntil and os.clock() < blockedUntil then
			continue
		end
		state.status = "자동 구매: " .. candidate.display
		local okBuy, buyDetail, rejected = purchaseVehicle(candidate.name)
		if okBuy then
			bought += 1
			state.purchases += 1
			state.equipped = fetchEquipped() or state.equipped
			log(string.format(
				"자동 구매 완료: %s ($%s) — 잔액 %s",
				candidate.display,
				formatNumber(candidate.price),
				cashLabel()
			))
			task.wait(1.5)
		elseif rejected then
			-- 서버가 거부한 차량(잠금 조건 등)은 다시 시도해도 같은 결과이므로 잠시 건너뛰고
			-- 다음 후보를 계속 본다. 잔액 부족으로 거부된 경우에도 쿨다운 뒤 다시 시도된다.
			state.blocked[candidate.name] = os.clock() + BUY_REJECT_COOLDOWN
			log(string.format(
				"자동 구매 거부: %s — %s · %d분간 건너뜀",
				candidate.display,
				tostring(buyDetail),
				math.floor(BUY_REJECT_COOLDOWN / 60)
			))
		else
			log(string.format("자동 구매 실패: %s — %s", candidate.display, tostring(buyDetail)))
			break
		end
	end
	return true, bought
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 자동 코인 (체크포인트 텔레포트 파밍)
-- ─────────────────────────────────────────────────────────────────────────────
local function ensureFarmCar()
	local character, humanoid = waitForCharacter(30)
	if not character then
		return false, "캐릭터 스폰 대기 시간 초과"
	end

	local car = getCar()
	local carType = car and car:GetAttribute("CarType") or nil
	local equipped = fetchEquipped()
	state.equipped = equipped

	if carType ~= FARM_CAR or equipped ~= FARM_CAR then
		state.status = "Beater 소환"
		standUp()
		-- 재입장 직후에는 게임이 마지막 장착 차량을 아직 소환하는 중이라 첫 요청이 버려질 수 있다.
		-- 버려진 요청은 응답도 차감도 없으므로 4초 대기 후 최대 3번 재요청한다.
		for attempt = 1, 3 do
			if not (state.alive and state.autoCoin) then
				standUp()
				return false, "사용자 중지"
			end
			Remotes.DispenseVehicle:FireServer(FARM_CAR, spawnPosition())
			local deadline = os.clock() + 4
			while os.clock() < deadline do
				task.wait(0.15)
				car = getCar()
				carType = car and car:GetAttribute("CarType") or nil
				if carType == FARM_CAR then
					break
				end
			end
			if carType == FARM_CAR then
				break
			end
			equipped = fetchEquipped() or equipped
			if attempt < 3 then
				waitWhileAlive(1.5)
			end
		end
		if carType ~= FARM_CAR then
			return false, "Beater 소환 실패 (equipped=" .. tostring(equipped) .. ", CarType=" .. tostring(carType) .. ")"
		end
		state.equipped = FARM_CAR
	end

	local seatDeadline = os.clock() + 3
	while os.clock() < seatDeadline and state.autoCoin and not findDriverSeat(car) do
		task.wait(0.1)
	end
	if not (state.alive and state.autoCoin) then
		standUp()
		return false, "사용자 중지"
	end
	local sitOk, sitError = sitDriver(car)
	if not sitOk then
		return false, tostring(sitError)
	end
	return true, car
end

local function runCheckpoints(car)
	local cp = fetchCheckpoint()
	if not cp then
		return false, "getCurrentCheckpoint 응답 없음"
	end
	state.cp = cp
	if cp >= LAST_CHECKPOINT then
		return true, cp
	end
	log(string.format("체크포인트 파밍 시작 (cp=%d)", cp))

	for index = cp + 1, LAST_CHECKPOINT do
		if index > cp then
			local target = CHECKPOINT_TARGETS[index]
			local passed = false
			local lastError = string.format("CP%d 진행 없음", index)

			for attempt = 1, CHECKPOINT_ATTEMPTS do
				if not (state.alive and state.autoCoin) then
					return false, "사용자 중지"
				end
				local currentCar = getCar()
				if currentCar == nil or currentCar ~= car then
					return false, "차량 인스턴스가 교체됨"
				end
				local sitOk, sitError = sitDriver(car)
				if not sitOk then
					lastError = tostring(sitError)
					task.wait(0.3)
					continue
				end

				state.status = string.format("CP%d 이동", index)
				local startedAt = os.clock()
				-- 현재 회전 유지 + 속도 0 settle: identity 스냅의 기울어짐/미끄러짐 방지
				car:PivotTo(CFrame.new(target) * car:GetPivot().Rotation)
				for _, descendant in ipairs(car:GetDescendants()) do
					if descendant:IsA("BasePart") then
						descendant.AssemblyLinearVelocity = Vector3.zero
						descendant.AssemblyAngularVelocity = Vector3.zero
					end
				end

				local reached = nil
				local waitDeadline = startedAt + CHECKPOINT_WAIT
				while state.alive and state.autoCoin and os.clock() < waitDeadline do
					local nowCp = fetchCheckpoint()
					if nowCp then
						state.cp = nowCp
						if nowCp >= index then
							reached = nowCp
							break
						end
					end
					task.wait(0.15)
				end

				if reached then
					local remaining = CHECKPOINT_DWELL - (os.clock() - startedAt)
					if remaining > 0 then
						task.wait(remaining)
					end
					cp = fetchCheckpoint() or reached
					state.cp = cp
					log(string.format("CP%d 도달 (cp=%d, 현금 %s)", index, cp, cashLabel()))
					passed = true
					break
				end
				if not (state.alive and state.autoCoin) then
					return false, "사용자 중지"
				end
				lastError = string.format("CP%d 진행 없음 (%d/%d)", index, attempt, CHECKPOINT_ATTEMPTS)
				log(lastError)
			end

			if not passed then
				return false, lastError
			end
		end
	end
	return true, cp
end

local function farmCycle()
	state.status = "차량 준비"
	local okCar, carOrError = ensureFarmCar()
	if not okCar then
		standUp()
		return false, carOrError
	end
	local car = carOrError

	state.status = "체크포인트 파밍"
	local okCheckpoints, checkpointResult = runCheckpoints(car)
	if not okCheckpoints then
		standUp()
		return false, checkpointResult
	end

	if state.autoBuy and state.alive then
		state.status = "자동 구매"
		local okBuy, buyResult = runAutoBuy()
		if okBuy then
			if type(buyResult) == "number" and buyResult > 0 then
				log(string.format("자동 구매 %d대 완료 (이번 세션 누적 %d대)", buyResult, state.purchases))
			end
		else
			log("자동 구매 오류: " .. tostring(buyResult))
		end
	end

	if not (state.alive and state.autoCoin) then
		standUp()
		return true, "사용자 중지"
	end

	state.status = "같은 서버 재입장 준비"
	local okRejoin, rejoinDetail = rejoinSameServer()
	if not okRejoin then
		standUp()
		return false, rejoinDetail
	end
	return true, "재입장 요청"
end

local function statusLine()
	local parts = {
		"현금 " .. cashLabel(),
		"CP " .. tostring(state.cp or "?"),
		"차량 " .. tostring(state.equipped or "?"),
		"자동코인 " .. (state.autoCoin and "ON" or "OFF"),
		"자동구매 " .. (state.autoBuy and "ON" or "OFF"),
	}
	if guard.blocks > 0 then
		parts[#parts + 1] = "차단 " .. tostring(guard.blocks)
	end
	return table.concat(parts, " · ")
end

-- ─────────────────────────────────────────────────────────────────────────────
-- GUI (Rayfield Gen2) — 로드 실패 시 GUI 없이 백그라운드로 계속
-- ─────────────────────────────────────────────────────────────────────────────
local function unload()
	if not state.alive then
		return
	end
	state.alive = false
	state.autoCoin = false
	state.autoBuy = false
	guard.active = false
	standUp()
	if rejoin.queued and type(clear_teleport_queue) == "function" then
		pcall(clear_teleport_queue)
	end
	rejoin.queued = false
	rejoin.source = nil
	if Window then
		pcall(function()
			Window:Unload()
		end)
		Window = nil
	end
	statusText = nil
	console = nil
	if handle then
		handle.gui = nil
	end
	if handle and env.__DriveCarsAutoFarm == handle then
		env.__DriveCarsAutoFarm = nil
	end
end

local function buildGui()
	local Rayfield
	local lastError
	for attempt = 1, 3 do
		local okLoad, result = pcall(function()
			return loadstring(game:HttpGet(RAYFIELD_URL))()
		end)
		if okLoad and type(result) == "table" then
			Rayfield = result
			break
		end
		lastError = result
		if attempt < 3 and state.alive then
			task.wait(attempt * 1.5)
		end
	end
	if not Rayfield then
		log("Rayfield Gen2 로드 실패(3회 재시도) — GUI 없이 백그라운드로 계속: " .. tostring(lastError))
		return false
	end

	local okBuild, buildError = pcall(function()
		local window = Rayfield:CreateWindow({
			name = "Drive Cars Down A Hill 오토팜",
			subtitle = "Developer 0xKun1 · Place 15200690018 · v112",
			sidebarLayout = true,
		})
		local tab = window:CreateTab({ name = "자동화" })

		statusText = tab:CreateText({
			name = "상태",
			text = "대기 중",
		})

		tab:CreateDivider({ text = "자동화" })

		local autoCoinToggle = tab:CreateToggle({
			name = "자동 코인 — 체크포인트 파밍",
			description = "Beater 소환 → 운전석 탑승 → CP2~CP6 텔레포트 → 같은 서버 재입장 반복",
			value = state.autoCoin,
			callback = function(value)
				state.autoCoin = value == true
				state.failStreak = 0
				state.status = state.autoCoin and "자동 코인 시작" or "대기 중"
				log(state.autoCoin and "자동 코인 ON" or "자동 코인 OFF")
				if not state.autoCoin then
					standUp()
				end
				syncRejoinQueue()
			end,
		})

		local autoBuyToggle = tab:CreateToggle({
			name = "자동 구매 — 미보유 차량 구매",
			description = "잔액이 충분해지면 상점 표시 차량(V2 섀시, Unavailable 제외)을 싼 순서로 구매",
			value = state.autoBuy,
			callback = function(value)
				state.autoBuy = value == true
				log(state.autoBuy and "자동 구매 ON" or "자동 구매 OFF")
				if not state.autoBuy and not state.autoCoin then
					standUp()
				end
				syncRejoinQueue()
			end,
		})

		tab:CreateDivider({ text = "로그" })

		console = tab:CreateConsole({
			name = "오토팜 로그",
			height = 220,
			follow = true,
			maxLines = 400,
		})

		tab:CreateDivider({ text = "제어" })

		tab:CreateButton({
			name = "스크립트 언로드",
			description = "자동화 중지 · GUI 제거 · 대기 중인 재입장 큐 삭제",
			callback = function()
				unload()
			end,
		})

		Window = window
		if handle then
			handle.gui = {
				window = window,
				autoCoinToggle = autoCoinToggle,
				autoBuyToggle = autoBuyToggle,
			}
		end
	end)

	if not okBuild then
		log("Rayfield GUI 생성 실패: " .. tostring(buildError))
		Window = nil
		statusText = nil
		console = nil
		return false
	end
	return true
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 워커 루프
-- ─────────────────────────────────────────────────────────────────────────────
-- 재입장 직후에는 게임 자체 로딩 화면(pInit)이 끝나기 전까지 체크포인트 진행이 서버에
-- 반영되지 않는다(실측: 로딩 중 CP2 텔레포트 3회 연속 무반응, 로딩 종료 후 정상).
-- pInit 은 로딩을 마치면 LoadingSplashscreen.BoxImageGhost.DCDAH.TextLabel 에
-- "READY, SET, GO!!!" 를 띄운다. 게임의 shared 테이블은 실행기 컨텍스트에서 보이지 않아
-- (shared.loaded 가 nil) 이 화면 문구를 신호로 쓴다. 문구가 바뀌면 타임아웃 후 진행한다.
local function isGameReady()
	if readCash() == nil then
		return false
	end
	if not getCharacter() then
		return false
	end
	local playerGui = LocalPlayer:FindFirstChild("PlayerGui")
	local splash = playerGui and playerGui:FindFirstChild("LoadingSplashscreen")
	if splash then
		local ghost = splash:FindFirstChild("BoxImageGhost")
		local dcdah = ghost and ghost:FindFirstChild("DCDAH")
		local label = dcdah and dcdah:FindFirstChild("TextLabel")
		local text = ""
		if label and label:IsA("TextLabel") then
			text = label.Text
		end
		if text ~= "READY, SET, GO!!!" then
			return false
		end
	end
	return true
end

local function waitForGameReady(timeout)
	local deadline = os.clock() + timeout
	while state.alive and os.clock() < deadline do
		if isGameReady() then
			return true
		end
		task.wait(0.25)
	end
	return isGameReady()
end

local function watchAutomation()
	task.spawn(function()
		if resumed then
			state.status = "게임 로드 대기"
			if waitForGameReady(30) then
				waitWhileAlive(1.5)
			end
		end
		local lastGuardRefresh = 0
		while state.alive do
			guard.active = state.alive
			if os.clock() - lastGuardRefresh >= 2 then
				lastGuardRefresh = os.clock()
				refreshGuardTargets()
			end

			if not (state.autoCoin or state.autoBuy) then
				if state.status ~= "대기 중" then
					state.status = "대기 중"
				end
				task.wait(0.25)
				continue
			end

			if state.autoCoin then
				state.busy = true
				local ok, result, detail = xpcall(farmCycle, debug.traceback)
				state.busy = false
				if not ok then
					log("사이클 오류: " .. tostring(result))
					standUp()
					state.failStreak += 1
				elseif not result then
					log("사이클 중단: " .. tostring(detail))
					state.failStreak += 1
				else
					state.failStreak = 0
				end

				if state.alive and state.autoCoin and state.failStreak >= 3 then
					log("연속 실패 — 같은 서버 재입장으로 초기화")
					state.failStreak = 0
					local okRejoin, rejoinDetail = rejoinSameServer()
					if not okRejoin then
						log("재입장 실패: " .. tostring(rejoinDetail))
					end
				end
				waitWhileAlive(REJOIN_RETRY_WAIT)
			else
				local ok, buyResult, buyError = xpcall(runAutoBuy, debug.traceback)
				if not ok then
					log("자동 구매 오류: " .. tostring(buyResult))
				elseif not buyResult then
					log("자동 구매 중단: " .. tostring(buyError))
				end
				waitWhileAlive(BUY_POLL_INTERVAL)
			end
		end
	end)

	task.spawn(function()
		while state.alive do
			pcall(function()
				if statusText then
					statusText:Set((state.status or "") .. "\n" .. statusLine())
				end
			end)
			task.wait(0.5)
		end
	end)
end

-- ─────────────────────────────────────────────────────────────────────────────
-- 시작
-- ─────────────────────────────────────────────────────────────────────────────
refreshGuardTargets()
local guardInstalled = installGuard()

handle = { unload = unload, state = state }
env.__DriveCarsAutoFarm = handle

buildGui()

if resumed then
	log(string.format(
		"재입장 복원 — 자동 코인 %s · 자동 구매 %s",
		state.autoCoin and "ON" or "OFF",
		state.autoBuy and "ON" or "OFF"
	))
end
log(string.format(
	"오토팜 로드 완료 — 현금 %s · 안티치트 가드 %s · 차단 대상 리모트 %d개",
	cashLabel(),
	guardInstalled and "설치" or "미설치",
	countKeys(guard.targets)
))

watchAutomation()
