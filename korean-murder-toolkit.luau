-- 한국 머더 (Korean Murder) — 통합 툴킷
--   • ESP — 역할 · 닉네임 · 로비 제외 · 트레이서 · 박스 / 스켈레톤 / 하이라이트 동시 표시 · 총기 ESP
--   • 이동 — 이동 속도 · 점프력 슬라이더 · 비행(Fly)
--   • 은신 — 투명 · 코인 파밍 · 갓모드
--   • 스킨 — 리볼버 · 나이프 스킨 체인저
--   • 플레이어 — 날리기 (다중 선택 · 전체 · 한 번 / 계속)
--   • 킬 — 자동 사격 · 즉시 사격 · 즉시 처형 · 자동 처형
-- executor: Real · place 5720801512 (한국 머더) · placeVersion 13880 라이브 덤프 기준
--
-- [안티치트 — ReplicatedStorage.WeaponConfigData 라이브 확인]
--   AntiCheatEnabled=false · EnforceMassKill=false · EnforceKnifeBudget=false
--   ClientFirstRevolver=true · ClientFirstKnife=true · ProjectileHitRadius=0
--   → 서버가 클라이언트가 보고한 명중(HitUserId / UserId)을 그대로 받는 설정이다.
--   무기 명중은 정식 클라이언트와 같은 리모트 · 같은 페이로드로 보낸다.
--     · 리볼버 Tool.RequestFire:FireServer({ MousePosition, HitUserId, HitPosition, TargetRootPosition, Seed })
--       (Modules.ClientFirstRevolver 709행 → Revolver.Client 315-320행)
--     · 나이프 Tool.RequestStab:FireServer() → Tool.RequestHit:FireServer({ UserId, HitPosition, Seed })
--       (Knife.Client 1530행 ClientFirstKnife 콜백 — 근접은 Throwing 필드 없음. 던지기는 618행)
--     · Seed = Tool:GetAttribute("Seed") — 서버가 무기 인스턴스에 붙인 토큰. 매 발사마다 현재 값.
--
-- [역할 — 라이브 확인]
--   내 역할  : LocalPlayer.PlayerGui:GetAttribute("LiveRole")  ("Murderer" / "Sheriff" / ...)
--   남의 역할: 게임이 복제하지 않는다. Backpack / Character 의 Tool 로 추정한다.
--              Knife → Murderer · Revolver → Sheriff · HeroRevolver → Hero · DetectiveRevolver → Detective
--              (라이브: Murderer 는 Knife, Sheriff 는 Revolver 를 Backpack 에 들고 있었다)
--   로비 판별: Player.Session.InLobby.Value (다른 플레이어 Session 도 복제된다 — 라이브 확인)
--
-- [기능 — 라이브 확인]
--   · 코인: workspace.Game.Coins 의 MeshPart "Coin" 은 TouchTransmitter(서버 Touched)로 수집된다.
--           클라이언트 Touched 연결 0개 → 서버 판정. 캐릭터를 코인 위로 옮겨 서버 Touched 를 발생시킨다.
--   · 스킨: Network.FireServer("InventoryEquipItem", category, ReplicatedStorage.<category>.<스킨>,
--           Inventory.<category>.<스킨>) — Inventory.V1 1598행과 같은 3인자. 서버가 보유 여부를
--           검사한다(미보유 스킨은 거부 — 라이브 확인). 보유 스킨만 목록에 나온다.
--           서버가 처리하면 Settings.Equipped 값이 바뀌고 전원에게 복제된다 → 타인에게도 보인다.
--   · 속도: 게임은 ReplicatedStorage.Modules.WalkSpeed 로 상태별 WalkSpeed 를 관리한다(기본 17).
--           그 모듈이 매 Heartbeat 에 Humanoid.WalkSpeed · JumpPower 를 덮어쓴다(같은 Heartbeat 연결도 17 로 돌아감 — 라이브 확인).
--           RenderStepped(물리 스텝 직전)에 쓰면 그 프레임 이동에 슬라이더 값이 적용된다(라이브: 17, 80, 80, 80, 80).
--   · 비행: Humanoid.PlatformStand + RenderStepped CFrame 누적. BodyVelocity / BodyGyro 없음.
--   · 투명: 서버가 발동하는 투명인간 퍽(PerkSetInvisibility → 모든 클라이언트가 그 캐릭터를 숨김)만
--           타인에게 통한다. 퍽 미보유 시에는 로컬 Transparency 만 적용된다(타인에게는 그대로 보임).
--           remote_PerkSetInvisibility 를 클라이언트에서 직접 쏘는 것은 무효(라이브 확인).
--
-- [미검증 · 서버 판정 의존]
--   · 갓모드: 서버가 Humanoid.Health 를 직접 내리면 클라이언트 회복은 표시용에 그친다
--   · 날리기: 내 HRP 를 대상에게 붙이고 속도 · 각속도를 크게 준다(물리 충돌 전달)
--   · 퍽 발동(PerkScript.PerkFeedback:InvokeServer) — 퍽 미보유 계정이라 라이브 확인 불가

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local VERSION = "1.0.0"
local DEFAULT_WALK_SPEED = 17
local DEFAULT_JUMP_POWER = 50

local Window = nil

local env = (typeof(getgenv) == "function" and getgenv()) or _G
local previous = env.__KoreanMurderToolkit
if type(previous) == "table" and type(previous.cleanup) == "function" then
	pcall(previous.cleanup)
end

local state = {
	esp = false,
	espBox = true,
	espSkeleton = false,
	espHighlight = false,
	espTracer = true,
	espGun = true,
	espIgnoreLobby = true,

	speedOn = false,
	speed = DEFAULT_WALK_SPEED,
	jumpOn = false,
	jumpPower = DEFAULT_JUMP_POWER,

	fly = false,
	flySpeed = 60,

	invisible = false,
	godMode = false,

	coinFarm = false,
	coinRange = 150,
	coinInvisible = true,
	coinGod = true,

	autoShoot = false,
	autoKill = false,
}

local function notify(title, content)
	if Window then
		pcall(function()
			Window:Notify({ title = title, content = content })
		end)
	end
end

local function getHumanoid()
	local char = LocalPlayer.Character
	return char and char:FindFirstChildOfClass("Humanoid")
end

local function getRoot()
	local char = LocalPlayer.Character
	return char and char:FindFirstChild("HumanoidRootPart")
end

local function isAlive(player)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return char ~= nil and hum ~= nil and hum.Health > 0
end

local ROLE_COLORS = {
	Murderer = Color3.fromRGB(255, 76, 76),
	Sheriff = Color3.fromRGB(76, 153, 255),
	Hero = Color3.fromRGB(255, 196, 64),
	Detective = Color3.fromRGB(186, 110, 255),
	Innocent = Color3.fromRGB(232, 232, 232),
}

local ROLE_BY_TOOL = {
	Knife = "Murderer",
	Revolver = "Sheriff",
	HeroRevolver = "Hero",
	DetectiveRevolver = "Detective",
}

local GUN_TOOL_NAMES = {
	Revolver = true,
	HeroRevolver = true,
	DetectiveRevolver = true,
}

local KNIFE_TOOL_NAMES = {
	Knife = true,
}

local function findToolIn(player, names)
	local containers = { player.Character, player:FindFirstChild("Backpack") }
	for _, container in ipairs(containers) do
		if container then
			for _, item in ipairs(container:GetChildren()) do
				if item:IsA("Tool") and names[item.Name] then
					return item
				end
			end
		end
	end
	return nil
end

local function toolRole(player)
	local containers = { player.Character, player:FindFirstChild("Backpack") }
	for _, container in ipairs(containers) do
		if container then
			for _, item in ipairs(container:GetChildren()) do
				if item:IsA("Tool") then
					local role = ROLE_BY_TOOL[item.Name]
					if role then
						return role
					end
				end
			end
		end
	end
	return nil
end

-- TraitorVision 은 게임이 역할을 공개할 때(트레이터 시야 등) 서버 → 클라이언트로 내려온다.
--   Network.OnClientEvent("TraitorVision", userId, { { userId, roleName }, ... })
local revealedRoles = {}

local function installTraitorVisionListener()
	local container = ReplicatedStorage:FindFirstChild("networkContainer")
	local remote = container and container:FindFirstChild("remote_TraitorVision")
	if not (remote and remote:IsA("RemoteEvent")) then
		return false
	end
	local ok = pcall(function()
		remote.OnClientEvent:Connect(function(...)
			for _, value in ipairs({ ... }) do
				if type(value) == "table" then
					for _, entry in ipairs(value) do
						if type(entry) == "table" then
							local userId = tonumber(entry[1])
							local role = entry[2]
							if userId and type(role) == "string" and role ~= "" then
								revealedRoles[userId] = role
							end
						end
					end
				end
			end
		end)
	end)
	return ok
end

local function getRole(player)
	if player == LocalPlayer then
		local liveRole = PlayerGui:GetAttribute("LiveRole")
		if type(liveRole) == "string" and liveRole ~= "" then
			return liveRole
		end
	end

	local revealed = revealedRoles[player.UserId]
	if type(revealed) == "string" and revealed ~= "" then
		return revealed
	end

	local fromPlayer = player:GetAttribute("LiveRole") or player:GetAttribute("Role")
	if type(fromPlayer) == "string" and fromPlayer ~= "" then
		return fromPlayer
	end

	local char = player.Character
	if char then
		local fromChar = char:GetAttribute("LiveRole") or char:GetAttribute("Role")
		if type(fromChar) == "string" and fromChar ~= "" then
			return fromChar
		end
	end

	return toolRole(player) or "Innocent"
end

local function isInLobby(player)
	local session = player:FindFirstChild("Session")
	local flag = session and session:FindFirstChild("InLobby")
	if flag and flag:IsA("BoolValue") then
		return flag.Value
	end
	return nil
end

local function roleColor(role)
	return ROLE_COLORS[role] or ROLE_COLORS.Innocent
end

local function playerLabel(player)
	return string.format("%s [%s]", player.DisplayName, getRole(player))
end

-- LocalPlayer.Inventory.<category> — 보유 아이템 폴더 (스킨 · 퍽 등). 항목마다 StringValue Name + NumberValue Amount.
local function getInventoryCategory(category)
	local inventory = LocalPlayer:FindFirstChild("Inventory")
	return inventory and inventory:FindFirstChild(category)
end

-- ─────────────────────────────────────────────────────────────
-- 네트워크 · 역할 공개
-- ─────────────────────────────────────────────────────────────
local NetworkModule = nil
do
	local net = ReplicatedStorage:FindFirstChild("Network")
	if net and net:IsA("ModuleScript") then
		local ok, result = pcall(require, net)
		if ok and type(result) == "table" then
			NetworkModule = result
		end
	end
end

local function networkFire(name, ...)
	if NetworkModule and type(NetworkModule.FireServer) == "function" then
		local ok = pcall(NetworkModule.FireServer, name, ...)
		if ok then
			return true
		end
	end
	local container = ReplicatedStorage:FindFirstChild("networkContainer")
	local remote = container and container:FindFirstChild("remote_" .. name)
	if remote and remote:IsA("RemoteEvent") then
		remote:FireServer(...)
		return true
	end
	return false
end

-- ─────────────────────────────────────────────────────────────
-- ESP (Drawing)
-- ─────────────────────────────────────────────────────────────
local DrawingLib = Drawing
local espEntries = {}
local espLastError = nil
local SKELETON_MAX_LINES = 16

local SKELETON_R15 = {
	{ "Head", "UpperTorso" },
	{ "UpperTorso", "LowerTorso" },
	{ "UpperTorso", "LeftUpperArm" },
	{ "LeftUpperArm", "LeftLowerArm" },
	{ "LeftLowerArm", "LeftHand" },
	{ "UpperTorso", "RightUpperArm" },
	{ "RightUpperArm", "RightLowerArm" },
	{ "RightLowerArm", "RightHand" },
	{ "LowerTorso", "LeftUpperLeg" },
	{ "LeftUpperLeg", "LeftLowerLeg" },
	{ "LeftLowerLeg", "LeftFoot" },
	{ "LowerTorso", "RightUpperLeg" },
	{ "RightUpperLeg", "RightLowerLeg" },
	{ "RightLowerLeg", "RightFoot" },
}

local SKELETON_R6 = {
	{ "Head", "Torso" },
	{ "Torso", "Left Arm" },
	{ "Torso", "Right Arm" },
	{ "Torso", "Left Leg" },
	{ "Torso", "Right Leg" },
}

local function newDrawingObject(kind)
	if DrawingLib == nil then
		return nil
	end
	local ok, object = pcall(function()
		return DrawingLib.new(kind)
	end)
	if ok then
		return object
	end
	return nil
end

local function destroyDrawingObject(object)
	if object then
		pcall(function()
			object:Remove()
		end)
	end
end

local function createESPEntry()
	local entry = {
		box = newDrawingObject("Square"),
		nameText = newDrawingObject("Text"),
		roleText = newDrawingObject("Text"),
		gunText = newDrawingObject("Text"),
		tracer = newDrawingObject("Line"),
		lines = {},
		highlight = nil,
	}
	for index = 1, SKELETON_MAX_LINES do
		entry.lines[index] = newDrawingObject("Line")
	end
	return entry
end

local function hideESPEntry(entry)
	if entry.box then
		entry.box.Visible = false
	end
	if entry.nameText then
		entry.nameText.Visible = false
	end
	if entry.roleText then
		entry.roleText.Visible = false
	end
	if entry.gunText then
		entry.gunText.Visible = false
	end
	if entry.tracer then
		entry.tracer.Visible = false
	end
	for _, line in ipairs(entry.lines) do
		if line then
			line.Visible = false
		end
	end
	if entry.highlight then
		entry.highlight.Enabled = false
	end
end

local function destroyESPEntry(entry)
	hideESPEntry(entry)
	destroyDrawingObject(entry.box)
	destroyDrawingObject(entry.nameText)
	destroyDrawingObject(entry.roleText)
	destroyDrawingObject(entry.gunText)
	destroyDrawingObject(entry.tracer)
	for _, line in ipairs(entry.lines) do
		destroyDrawingObject(line)
	end
	if entry.highlight then
		pcall(function()
			entry.highlight:Destroy()
		end)
		entry.highlight = nil
	end
end

local function computeScreenBounds(char, camera)
	local cf, size = char:GetBoundingBox()
	local minX, minY = math.huge, math.huge
	local maxX, maxY = -math.huge, -math.huge
	local any = false
	for _, ox in ipairs({ -0.5, 0.5 }) do
		for _, oy in ipairs({ -0.5, 0.5 }) do
			for _, oz in ipairs({ -0.5, 0.5 }) do
				local world = cf * Vector3.new(ox * size.X, oy * size.Y, oz * size.Z)
				local screen = camera:WorldToViewportPoint(world)
				if screen.Z > 0 then
					any = true
					minX = math.min(minX, screen.X)
					minY = math.min(minY, screen.Y)
					maxX = math.max(maxX, screen.X)
					maxY = math.max(maxY, screen.Y)
				end
			end
		end
	end
	if not any then
		return nil
	end
	return minX, minY, maxX, maxY
end

local function updateESPEntry(player, entry)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local head = char and char:FindFirstChild("Head")
	if not (char and hum and root and head) or hum.Health <= 0 then
		hideESPEntry(entry)
		return
	end
	if state.espIgnoreLobby and isInLobby(player) == true then
		hideESPEntry(entry)
		return
	end

	local camera = Workspace.CurrentCamera
	if not camera then
		hideESPEntry(entry)
		return
	end

	local minX, minY, maxX, maxY = computeScreenBounds(char, camera)
	if not minX then
		hideESPEntry(entry)
		return
	end

	local role = getRole(player)
	local color = roleColor(role)
	local centerX = (minX + maxX) * 0.5

	if entry.box then
		entry.box.Visible = state.espBox
		entry.box.Position = Vector2.new(minX, minY)
		entry.box.Size = Vector2.new(math.max(maxX - minX, 2), math.max(maxY - minY, 2))
		entry.box.Color = color
		entry.box.Thickness = 1
		entry.box.Filled = false
		entry.box.Transparency = 1
	end

	if entry.nameText then
		entry.nameText.Visible = true
		entry.nameText.Text = player.DisplayName
		entry.nameText.Position = Vector2.new(centerX, minY - 30)
		entry.nameText.Size = 14
		entry.nameText.Center = true
		entry.nameText.Outline = true
		entry.nameText.OutlineColor = Color3.new(0, 0, 0)
		entry.nameText.Color = color
		entry.nameText.Transparency = 1
	end

	if entry.roleText then
		entry.roleText.Visible = true
		entry.roleText.Text = role
		entry.roleText.Position = Vector2.new(centerX, minY - 15)
		entry.roleText.Size = 13
		entry.roleText.Center = true
		entry.roleText.Outline = true
		entry.roleText.OutlineColor = Color3.new(0, 0, 0)
		entry.roleText.Color = color
		entry.roleText.Transparency = 1
	end

	if entry.gunText then
		local gun = state.espGun and findToolIn(player, GUN_TOOL_NAMES)
		if gun then
			entry.gunText.Visible = true
			entry.gunText.Text = "GUN"
			entry.gunText.Position = Vector2.new(centerX, maxY + 2)
			entry.gunText.Size = 13
			entry.gunText.Center = true
			entry.gunText.Outline = true
			entry.gunText.OutlineColor = Color3.new(0, 0, 0)
			entry.gunText.Color = Color3.fromRGB(255, 220, 80)
			entry.gunText.Transparency = 1
		else
			entry.gunText.Visible = false
		end
	end

	if entry.tracer then
		local viewport = camera.ViewportSize
		local headScreen = camera:WorldToViewportPoint(head.Position)
		entry.tracer.Visible = state.espTracer and headScreen.Z > 0
		entry.tracer.From = Vector2.new(viewport.X * 0.5, viewport.Y)
		entry.tracer.To = Vector2.new(headScreen.X, headScreen.Y)
		entry.tracer.Color = color
		entry.tracer.Thickness = 1
		entry.tracer.Transparency = 1
	end

	local usedLines = 0
	if state.espSkeleton then
		local edges = char:FindFirstChild("UpperTorso") and SKELETON_R15 or SKELETON_R6
		for _, edge in ipairs(edges) do
			local partA = char:FindFirstChild(edge[1])
			local partB = char:FindFirstChild(edge[2])
			if partA and partB and partA:IsA("BasePart") and partB:IsA("BasePart") then
				local screenA = camera:WorldToViewportPoint(partA.Position)
				local screenB = camera:WorldToViewportPoint(partB.Position)
				if screenA.Z > 0 and screenB.Z > 0 and usedLines < SKELETON_MAX_LINES then
					usedLines += 1
					local line = entry.lines[usedLines]
					if line then
						line.Visible = true
						line.From = Vector2.new(screenA.X, screenA.Y)
						line.To = Vector2.new(screenB.X, screenB.Y)
						line.Color = color
						line.Thickness = 1
						line.Transparency = 1
					end
				end
			end
		end
	end
	for index = usedLines + 1, SKELETON_MAX_LINES do
		local line = entry.lines[index]
		if line then
			line.Visible = false
		end
	end

	if state.espHighlight then
		if not entry.highlight or entry.highlight.Parent ~= char then
			if entry.highlight then
				pcall(function()
					entry.highlight:Destroy()
				end)
			end
			local ok, highlight = pcall(function()
				local h = Instance.new("Highlight")
				h.Adornee = char
				h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
				h.FillTransparency = 0.65
				h.OutlineTransparency = 0
				h.Parent = char
				return h
			end)
			entry.highlight = ok and highlight or nil
		end
		if entry.highlight then
			entry.highlight.Enabled = true
			entry.highlight.FillColor = color
			entry.highlight.OutlineColor = color
		end
	elseif entry.highlight then
		entry.highlight.Enabled = false
	end
end

local function updateESP()
	if not state.esp then
		for _, entry in pairs(espEntries) do
			hideESPEntry(entry)
		end
		return
	end
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer then
			local entry = espEntries[player]
			if not entry then
				entry = createESPEntry()
				espEntries[player] = entry
			end
			updateESPEntry(player, entry)
		end
	end
end

local function clearESP()
	for player, entry in pairs(espEntries) do
		destroyESPEntry(entry)
		espEntries[player] = nil
	end
end

Players.PlayerRemoving:Connect(function(player)
	local entry = espEntries[player]
	if entry then
		destroyESPEntry(entry)
		espEntries[player] = nil
	end
	revealedRoles[player.UserId] = nil
end)

-- ─────────────────────────────────────────────────────────────
-- 이동 — 속도 · 점프력 · 비행(Fly)
-- ─────────────────────────────────────────────────────────────
local uiRefs = {}

local function applyMovement()
	local hum = getHumanoid()
	if not hum then
		return
	end
	if state.speedOn then
		hum.WalkSpeed = state.speed
	end
	if state.jumpOn then
		hum.UseJumpPower = true
		hum.JumpPower = state.jumpPower
	end
end

-- 게임 WalkSpeed 모듈(ReplicatedStorage.Modules.WalkSpeed 199행)이 매 Heartbeat 마다 Humanoid.WalkSpeed 와
-- JumpPower 를 상태에서 다시 계산해 덮어쓴다. 같은 Heartbeat 에 연결해도 17 로 돌아간다(라이브 확인).
-- 물리 스텝 직전인 RenderStepped 에서 쓰면 그 프레임의 이동에는 슬라이더 값이 적용된다.
local movementConnection = RunService.RenderStepped:Connect(applyMovement)

local flyState = {
	connection = nil,
	position = nil,
}

local function stopFly(silent)
	if flyState.connection then
		flyState.connection:Disconnect()
		flyState.connection = nil
	end
	flyState.position = nil
	local hum = getHumanoid()
	if hum then
		pcall(function()
			hum.PlatformStand = false
		end)
	end
	state.fly = false
	if not silent and uiRefs.flyToggle then
		pcall(function()
			uiRefs.flyToggle:Set(false, true)
		end)
	end
end

local function startFly()
	local root = getRoot()
	local hum = getHumanoid()
	if not (root and hum) then
		return false, "캐릭터가 없습니다"
	end
	if flyState.connection then
		return true
	end
	state.fly = true
	flyState.position = root.Position
	hum.PlatformStand = true
	flyState.connection = RunService.RenderStepped:Connect(function(dt)
		local currentRoot = getRoot()
		local currentHum = getHumanoid()
		local camera = Workspace.CurrentCamera
		if not currentRoot or not currentHum or not camera or currentHum.Health <= 0 then
			stopFly()
			return
		end
		local direction = Vector3.zero
		if UserInputService:IsKeyDown(Enum.KeyCode.W) then
			direction += camera.CFrame.LookVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) then
			direction -= camera.CFrame.LookVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) then
			direction -= camera.CFrame.RightVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) then
			direction += camera.CFrame.RightVector
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.Space) then
			direction += Vector3.yAxis
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then
			direction -= Vector3.yAxis
		end
		if direction.Magnitude > 0 then
			flyState.position += direction.Unit * state.flySpeed * dt
		end
		local rotation = currentRoot.CFrame - currentRoot.CFrame.Position
		currentRoot.CFrame = CFrame.new(flyState.position) * rotation
		currentRoot.AssemblyLinearVelocity = Vector3.zero
		currentRoot.AssemblyAngularVelocity = Vector3.zero
	end)
	return true
end

-- ─────────────────────────────────────────────────────────────
-- 은신 — 투명 · 갓모드 · 코인 파밍
-- ─────────────────────────────────────────────────────────────
local invisibleSaved = {}

local function applyLocalInvisible(on)
	local char = LocalPlayer.Character
	if not char then
		return
	end
	if on then
		for _, item in ipairs(char:GetDescendants()) do
			if item:IsA("BasePart") then
				if invisibleSaved[item] == nil then
					invisibleSaved[item] = item.Transparency
				end
				item.Transparency = 1
			elseif item:IsA("Decal") or item:IsA("Texture") then
				if invisibleSaved[item] == nil then
					invisibleSaved[item] = item.Transparency
				end
				item.Transparency = 1
			elseif item:IsA("ParticleEmitter") or item:IsA("Trail") or item:IsA("Beam") then
				if invisibleSaved[item] == nil then
					invisibleSaved[item] = item.Enabled
				end
				item.Enabled = false
			end
		end
	else
		for item, value in pairs(invisibleSaved) do
			if item and item.Parent then
				if item:IsA("BasePart") or item:IsA("Decal") or item:IsA("Texture") then
					item.Transparency = value
				elseif item:IsA("ParticleEmitter") or item:IsA("Trail") or item:IsA("Beam") then
					item.Enabled = value
				end
			end
		end
		table.clear(invisibleSaved)
	end
end

-- 게임 정식 투명 경로 — 투명인간 퍽.
--   · 퍽 보유: LocalPlayer.Inventory.Perks["투명인간"]
--   · 장착: InventoryEquipItem("Perks", ReplicatedStorage.Perks["투명인간"], Inventory.Perks["투명인간"])
--   · 발동: 라운드 Character.PerkScript.PerkFeedback:InvokeServer()  (Game 창 6681행 triggerPerkScript)
--   · 서버가 발동하면 모든 클라이언트의 Perks.Invisibility 가 PerkSetInvisibility(player, alpha) 를 받아
--     그 플레이어의 캐릭터를 숨긴다(ReplicatedFirst.ClientReplicator.Perks.Invisibility 293행).
--   · 미보유 퍽은 InventoryEquipItem 이 서버에서 거부된다(라이브: Settings.Equipped.Perk 변화 없음).
--   · 클라이언트가 remote_PerkSetInvisibility 를 직접 쏘는 것은 무효(라이브: 캐릭터 변화 0).
local INVIS_PERK_NAME = "투명인간"

local function activateInvisibilityPerk()
	local perkItem = getInventoryCategory("Perks")
	perkItem = perkItem and perkItem:FindFirstChild(INVIS_PERK_NAME)
	local perkDataFolder = ReplicatedStorage:FindFirstChild("Perks")
	local perkData = perkDataFolder and perkDataFolder:FindFirstChild(INVIS_PERK_NAME)
	if not (perkItem and perkData) then
		return false, "투명인간 퍽 미보유 — 타인에게 숨겨지는 것은 퍽 발동 시에만 된다(로컬 투명만 적용)"
	end
	local settings = LocalPlayer:FindFirstChild("Settings")
	local equipped = settings and settings:FindFirstChild("Equipped")
	local perkValue = equipped and equipped:FindFirstChild("Perk")
	if perkValue and perkValue:IsA("StringValue") and perkValue.Value ~= INVIS_PERK_NAME then
		networkFire("InventoryEquipItem", "Perks", perkData, perkItem)
		task.wait(0.3)
	end
	if perkValue and perkValue:IsA("StringValue") and perkValue.Value ~= INVIS_PERK_NAME then
		return false, "투명인간 퍽 장착 실패"
	end
	local char = LocalPlayer.Character
	local perkScript = char and char:FindFirstChild("PerkScript")
	local feedback = perkScript and perkScript:FindFirstChild("PerkFeedback")
	if feedback and feedback:IsA("RemoteFunction") then
		local ok = pcall(function()
			feedback:InvokeServer()
		end)
		if ok then
			return true, "투명인간 퍽 발동"
		end
		return false, "PerkFeedback 호출 실패"
	end
	return false, "PerkScript 없음 — 라운드 중에만 퍽이 발동된다"
end

local invisibilityWarned = false

local function setInvisible(on)
	state.invisible = on
	if on then
		applyLocalInvisible(true)
		local ok, reason = activateInvisibilityPerk()
		if not ok and not invisibilityWarned then
			invisibilityWarned = true
			notify("투명", reason)
		end
	else
		applyLocalInvisible(false)
	end
end

local GOD_MAX_HEALTH = 1000000
local godApplied = false

local function applyGodMode()
	if not state.godMode then
		return
	end
	local hum = getHumanoid()
	if not hum then
		return
	end
	if hum.MaxHealth < GOD_MAX_HEALTH then
		hum.MaxHealth = GOD_MAX_HEALTH
		godApplied = true
	end
	if hum.Health < hum.MaxHealth then
		hum.Health = hum.MaxHealth
	end
end

local function restoreGodMode()
	local hum = getHumanoid()
	if hum and godApplied then
		godApplied = false
		pcall(function()
			if hum.MaxHealth > 100 then
				hum.MaxHealth = 100
			end
			if hum.Health > hum.MaxHealth then
				hum.Health = hum.MaxHealth
			end
		end)
	end
end

local coinState = {
	collected = 0,
	pending = nil,
	autoInvisible = false,
	autoGod = false,
}

local function getCoinContainer()
	local gameFolder = Workspace:FindFirstChild("Game")
	return gameFolder and gameFolder:FindFirstChild("Coins")
end

local function findNearestCoin(root, maxDistance)
	local container = getCoinContainer()
	if not container then
		return nil
	end
	local best, bestDistance = nil, maxDistance
	for _, item in ipairs(container:GetDescendants()) do
		if item:IsA("BasePart") and item.Name == "Coin" and item.CanTouch then
			local distance = (item.Position - root.Position).Magnitude
			if distance <= bestDistance then
				best = item
				bestDistance = distance
			end
		end
	end
	return best
end

local function updateCoinStatus()
	if uiRefs.coinStatus then
		pcall(function()
			uiRefs.coinStatus:Set(string.format("모은 코인: %d개", coinState.collected))
		end)
	end
end

local function coinFarmTick()
	if coinState.pending then
		if coinState.pending.Parent == nil then
			coinState.collected += 1
			updateCoinStatus()
		end
		coinState.pending = nil
	end
	if not state.coinFarm then
		return
	end
	local root = getRoot()
	if not root then
		return
	end
	local coin = findNearestCoin(root, state.coinRange)
	if coin then
		root.CFrame = CFrame.new(coin.Position)
		root.AssemblyLinearVelocity = Vector3.zero
		coinState.pending = coin
	end
end

local function startCoinFarm()
	state.coinFarm = true
	coinState.collected = 0
	updateCoinStatus()
	if state.coinInvisible and not state.invisible then
		coinState.autoInvisible = true
		setInvisible(true)
		if uiRefs.invisibleToggle then
			pcall(function()
				uiRefs.invisibleToggle:Set(true, true)
			end)
		end
	end
	if state.coinGod and not state.godMode then
		coinState.autoGod = true
		state.godMode = true
		if uiRefs.godToggle then
			pcall(function()
				uiRefs.godToggle:Set(true, true)
			end)
		end
	end
end

local function stopCoinFarm()
	state.coinFarm = false
	coinState.pending = nil
	if coinState.autoInvisible then
		coinState.autoInvisible = false
		setInvisible(false)
		if uiRefs.invisibleToggle then
			pcall(function()
				uiRefs.invisibleToggle:Set(false, true)
			end)
		end
	end
	if coinState.autoGod then
		coinState.autoGod = false
		state.godMode = false
		restoreGodMode()
		if uiRefs.godToggle then
			pcall(function()
				uiRefs.godToggle:Set(false, true)
			end)
		end
	end
end

-- ─────────────────────────────────────────────────────────────
-- 스킨 체인저 — 리볼버 · 나이프
-- ─────────────────────────────────────────────────────────────
local SKIN_KINDS = {
	Revolver = { category = "RevolverSkins", key = "RevolverSkin" },
	Knife = { category = "KnifeSkins", key = "KnifeSkin" },
}

local function getEquippedFolder()
	local settings = LocalPlayer:FindFirstChild("Settings")
	local equipped = settings and settings:FindFirstChild("Equipped")
	if equipped then
		return equipped
	end
	return LocalPlayer:FindFirstChild("Equipped", true)
end

local function getEquippedValue(key)
	local equipped = getEquippedFolder()
	local value = equipped and equipped:FindFirstChild(key)
	if value and value:IsA("StringValue") then
		return value.Value
	end
	return nil
end

-- 보유 스킨만 나온다 — LocalPlayer.Inventory.<category>.<스킨> (StringValue Name + NumberValue Amount).
-- 라이브: Inventory.RevolverSkins → Default 하나. 서버가 미보유 스킨 장착을 거부한다.
local function listSkins(kind)
	local info = SKIN_KINDS[kind]
	local names = {}
	if not info then
		return names
	end
	local folder = getInventoryCategory(info.category)
	if folder then
		for _, child in ipairs(folder:GetChildren()) do
			table.insert(names, child.Name)
		end
	end
	table.sort(names)
	return names
end

local function equipSkin(kind, skinName)
	local info = SKIN_KINDS[kind]
	if not info then
		return false, "알 수 없는 스킨 종류"
	end
	local dataFolder = ReplicatedStorage:FindFirstChild(info.category)
	local dataItem = dataFolder and dataFolder:FindFirstChild(skinName)
	if not dataItem then
		return false, "스킨을 찾을 수 없음: " .. tostring(skinName)
	end
	local inventoryFolder = getInventoryCategory(info.category)
	local inventoryItem = inventoryFolder and inventoryFolder:FindFirstChild(skinName)
	if not inventoryItem then
		return false, string.format("미보유 스킨 — 서버가 거부한다 (Inventory.%s.%s 없음)", info.category, tostring(skinName))
	end
	local before = getEquippedValue(info.key)
	if before == skinName then
		return true, "이미 장착됨"
	end
	-- Inventory.V1 1598행: Network.FireServer("InventoryEquipItem", a1_2.Name, u5_2, a1_3)
	--   a1_2.Name = Inventory.<category> 폴더 이름 (문자열)
	--   u5_2      = ItemDatas[category][skinName] = ReplicatedStorage.<category>.<skinName> 인스턴스
	--   a1_3      = Inventory.<category>.<skinName> 인스턴스
	-- 서버가 처리하면 Settings.Equipped.<key> 가 바뀐다 — 전원에게 복제되므로 타인에게도 보인다.
	networkFire("InventoryEquipItem", info.category, dataItem, inventoryItem)
	task.wait(0.35)
	local now = getEquippedValue(info.key)
	if now == skinName then
		return true, "장착됨"
	end
	return false, string.format("서버가 거부함 (Settings.Equipped.%s = %s)", info.key, tostring(now))
end

-- ─────────────────────────────────────────────────────────────
-- 날리기 (Fling)
-- ─────────────────────────────────────────────────────────────
local flingState = {
	keep = false,
	all = false,
	selected = {},
	labelToUserId = {},
	lastTick = 0,
}

local function resolveFlingTargets()
	local targets = {}
	if flingState.all then
		for _, player in ipairs(Players:GetPlayers()) do
			if player ~= LocalPlayer and isAlive(player) then
				table.insert(targets, player)
			end
		end
	else
		for userId in pairs(flingState.selected) do
			local player = Players:GetPlayerByUserId(userId)
			if player and player ~= LocalPlayer and isAlive(player) then
				table.insert(targets, player)
			end
		end
	end
	return targets
end

local function flingOnce(target)
	local root = getRoot()
	local targetChar = target.Character
	local targetRoot = targetChar and targetChar:FindFirstChild("HumanoidRootPart")
	if not (root and targetRoot) then
		return false
	end
	local targetCFrame = targetRoot.CFrame
	root.CFrame = targetCFrame
	root.AssemblyLinearVelocity = targetCFrame.LookVector * 4000 + Vector3.new(0, 4000, 0)
	root.AssemblyAngularVelocity = Vector3.new(9000, 9000, 9000)
	return true
end

local function flingOnceAll()
	local targets = resolveFlingTargets()
	if #targets == 0 then
		return 0
	end
	for _, target in ipairs(targets) do
		flingOnce(target)
	end
	return #targets
end

local function flingKeepTick()
	if not flingState.keep then
		return
	end
	local now = os.clock()
	if now - flingState.lastTick < 0.1 then
		return
	end
	flingState.lastTick = now
	local targets = resolveFlingTargets()
	if #targets == 0 then
		flingState.keep = false
		if uiRefs.flingKeepToggle then
			pcall(function()
				uiRefs.flingKeepToggle:Set(false, true)
			end)
		end
		return
	end
	for _, target in ipairs(targets) do
		flingOnce(target)
	end
end

-- ─────────────────────────────────────────────────────────────
-- 킬 — 자동 사격 · 즉시 사격 · 즉시 처형 · 자동 처형
-- ─────────────────────────────────────────────────────────────
local killState = {
	selected = {},
	labelToUserId = {},
}

local function getMyTool(names)
	local containers = { LocalPlayer.Character, LocalPlayer:FindFirstChild("Backpack") }
	for _, container in ipairs(containers) do
		if container then
			for _, item in ipairs(container:GetChildren()) do
				if item:IsA("Tool") and names[item.Name] then
					return item
				end
			end
		end
	end
	return nil
end

local function ensureEquipped(tool)
	local char = LocalPlayer.Character
	if not (tool and char) then
		return false
	end
	if tool.Parent == char then
		return true
	end
	local hum = getHumanoid()
	if not hum then
		return false
	end
	pcall(function()
		hum:EquipTool(tool)
	end)
	return tool.Parent == char
end

-- ReplicatedStorage.Modules.ClientFirstRevolver:fire 가 만드는 페이로드와 같은 모양.
-- 서버는 ClientFirstRevolver=true 설정에서 HitUserId 를 그대로 받는다 → 벽 뒤 대상도 명중한다.
local function fireGunAt(target)
	local tool = getMyTool(GUN_TOOL_NAMES)
	if not tool then
		return false, "총기가 없습니다"
	end
	ensureEquipped(tool)
	local remote = tool:FindFirstChild("RequestFire")
	if not (remote and remote:IsA("RemoteEvent")) then
		return false, "RequestFire 리모트가 없습니다"
	end
	local targetChar = target.Character
	local targetRoot = targetChar and targetChar:FindFirstChild("HumanoidRootPart")
	if not targetRoot then
		return false, "대상이 없습니다"
	end
	local head = targetChar:FindFirstChild("Head")
	local hitPosition = head and head.Position or targetRoot.Position
	local camera = Workspace.CurrentCamera
	local screen = camera and camera:WorldToViewportPoint(hitPosition) or Vector3.zero
	remote:FireServer({
		MousePosition = Vector2.new(screen.X, screen.Y),
		HitUserId = target.UserId,
		HitPosition = hitPosition,
		TargetRootPosition = targetRoot.Position,
		Seed = tool:GetAttribute("Seed"),
	})
	return true
end

-- Knife.Client 1530행 (ClientFirstKnife 콜백) · 618행 (던지기) 과 같은 필드.
--   근접: { UserId, HitPosition, Seed }            — Throwing 필드 없음 (라이브 덤프)
--   던지기: { Throwing = true, UserId, HitPosition, Seed }
-- RequestStab 은 쿨다운 · 애니메이션 트리거다.
local function stabKnifeAt(target)
	local tool = getMyTool(KNIFE_TOOL_NAMES)
	if not tool then
		return false, "나이프가 없습니다"
	end
	ensureEquipped(tool)
	local hitRemote = tool:FindFirstChild("RequestHit")
	if not (hitRemote and hitRemote:IsA("RemoteEvent")) then
		return false, "RequestHit 리모트가 없습니다"
	end
	local targetChar = target.Character
	local targetRoot = targetChar and targetChar:FindFirstChild("HumanoidRootPart")
	if not targetRoot then
		return false, "대상이 없습니다"
	end
	local head = targetChar:FindFirstChild("Head")
	local hitPosition = head and head.Position or targetRoot.Position
	local stabRemote = tool:FindFirstChild("RequestStab")
	if stabRemote and stabRemote:IsA("RemoteEvent") then
		stabRemote:FireServer()
	end
	hitRemote:FireServer({
		UserId = target.UserId,
		HitPosition = hitPosition,
		Seed = tool:GetAttribute("Seed"),
	})
	return true
end

local function killTarget(target)
	if not isAlive(target) then
		return false, "대상이 살아있지 않습니다"
	end
	if getMyTool(GUN_TOOL_NAMES) then
		return fireGunAt(target)
	end
	if getMyTool(KNIFE_TOOL_NAMES) then
		return stabKnifeAt(target)
	end
	return false, "킬 권한이 없습니다 (총기 · 나이프 없음)"
end

local function findMurderers()
	local list = {}
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer and isAlive(player) then
			if not (state.espIgnoreLobby and isInLobby(player) == true) and getRole(player) == "Murderer" then
				table.insert(list, player)
			end
		end
	end
	return list
end

local autoShootLastTick = 0
local autoKillLastTick = 0

local function autoShootTick()
	if not state.autoShoot then
		return
	end
	local gun = getMyTool(GUN_TOOL_NAMES)
	if not gun then
		return
	end
	local now = os.clock()
	if now - autoShootLastTick < 0.15 then
		return
	end
	local murderers = findMurderers()
	if #murderers == 0 then
		return
	end
	autoShootLastTick = now
	fireGunAt(murderers[1])
end

local function autoKillTick()
	if not state.autoKill then
		return
	end
	if getRole(LocalPlayer) ~= "Murderer" then
		return
	end
	local knife = getMyTool(KNIFE_TOOL_NAMES)
	if not knife then
		return
	end
	local now = os.clock()
	if now - autoKillLastTick < 0.2 then
		return
	end
	autoKillLastTick = now
	ensureEquipped(knife)
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer and isAlive(player) then
			if not (state.espIgnoreLobby and isInLobby(player) == true) then
				stabKnifeAt(player)
			end
		end
	end
end

local function instantShot()
	local murderers = findMurderers()
	local target = murderers[1]
	if not target then
		for userId in pairs(killState.selected) do
			local player = Players:GetPlayerByUserId(userId)
			if player and player ~= LocalPlayer and isAlive(player) then
				target = player
				break
			end
		end
	end
	if not target then
		return false, "대상이 없습니다 (살아있는 머더 · 선택 플레이어 없음)"
	end
	return fireGunAt(target)
end

local function instantKillSelected()
	local killed = 0
	local lastError = nil
	for userId in pairs(killState.selected) do
		local player = Players:GetPlayerByUserId(userId)
		if player and player ~= LocalPlayer and isAlive(player) then
			local ok, reason = killTarget(player)
			if ok then
				killed += 1
			else
				lastError = reason
			end
			task.wait(0.05)
		end
	end
	if killed == 0 then
		return false, lastError or "선택한 플레이어가 없습니다"
	end
	return true, string.format("%d명 처형", killed)
end

-- ─────────────────────────────────────────────────────────────
-- GUI (Rayfield Gen2)
-- ─────────────────────────────────────────────────────────────
local okLoad, Rayfield = pcall(function()
	return loadstring(game:HttpGet("https://sirius.menu/gen2"))()
end)
assert(okLoad and Rayfield, "Rayfield Gen2 로드 실패: " .. tostring(Rayfield))

Window = Rayfield:CreateWindow({
	name = "한국 머더 툴킷",
	subtitle = string.format("v%s · place %s", VERSION, tostring(game.PlaceId)),
	sidebarLayout = true,
})

-- ── ESP ──────────────────────────────────────────────────────
local EspTab = Window:CreateTab({ name = "ESP" })

EspTab:CreateToggle({
	name = "ESP 켜기",
	-- 기본 플래그는 이름에서 ASCII 만 남겨 만든다("ESP 켜기" · "총기 ESP" → 둘 다 "ESP" → 충돌 경고).
	flag = "espEnabled",
	description = "역할 · 닉네임 · 선택한 표시 항목을 그립니다.",
	value = false,
	callback = function(value)
		state.esp = value
		if not value then
			clearESP()
		end
	end,
})

EspTab:CreateDivider({ text = "표시 항목 (동시에 켜서 겹칠 수 있음)" })

EspTab:CreateToggle({
	name = "박스",
	value = true,
	callback = function(value)
		state.espBox = value
	end,
})

EspTab:CreateToggle({
	name = "스켈레톤",
	value = false,
	callback = function(value)
		state.espSkeleton = value
	end,
})

EspTab:CreateToggle({
	name = "하이라이트",
	value = false,
	callback = function(value)
		state.espHighlight = value
	end,
})

EspTab:CreateToggle({
	name = "트레이서",
	value = true,
	callback = function(value)
		state.espTracer = value
	end,
})

EspTab:CreateToggle({
	name = "총기 ESP",
	flag = "espGun",
	description = "총기를 가진 플레이어 아래에 GUN 표시를 그립니다.",
	value = true,
	callback = function(value)
		state.espGun = value
	end,
})

EspTab:CreateToggle({
	name = "로비 플레이어 제외",
	description = "Session.InLobby 가 true 인 플레이어는 표시하지 않습니다.",
	value = true,
	callback = function(value)
		state.espIgnoreLobby = value
	end,
})

-- ── 이동 ─────────────────────────────────────────────────────
local MoveTab = Window:CreateTab({ name = "이동" })

MoveTab:CreateToggle({
	name = "이동 속도 변경",
	value = false,
	callback = function(value)
		state.speedOn = value
		if not value then
			local hum = getHumanoid()
			if hum then
				hum.WalkSpeed = DEFAULT_WALK_SPEED
			end
		end
	end,
})

MoveTab:CreateSlider({
	name = "이동 속도",
	range = { 10, 400 },
	increment = 1,
	value = DEFAULT_WALK_SPEED,
	suffix = " studs/s",
	callback = function(value)
		state.speed = value
	end,
})

MoveTab:CreateToggle({
	name = "점프력 변경",
	value = false,
	callback = function(value)
		state.jumpOn = value
		if not value then
			local hum = getHumanoid()
			if hum then
				hum.UseJumpPower = true
				hum.JumpPower = DEFAULT_JUMP_POWER
			end
		end
	end,
})

MoveTab:CreateSlider({
	name = "점프력",
	range = { 50, 1000 },
	increment = 5,
	value = DEFAULT_JUMP_POWER,
	callback = function(value)
		state.jumpPower = value
	end,
})

MoveTab:CreateDivider({ text = "비행 (Fly)" })

MoveTab:CreateSlider({
	name = "비행 속도",
	range = { 10, 500 },
	increment = 5,
	value = 60,
	suffix = " studs/s",
	callback = function(value)
		state.flySpeed = value
	end,
})

uiRefs.flyToggle = MoveTab:CreateToggle({
	name = "비행 (Fly)",
	description = "WASD = 카메라 방향 이동 · Space = 상승 · LeftCtrl = 하강",
	value = false,
	callback = function(value)
		if value then
			local ok, reason = startFly()
			if not ok then
				notify("비행 시작 실패", tostring(reason))
				if uiRefs.flyToggle then
					pcall(function()
						uiRefs.flyToggle:Set(false, true)
					end)
				end
			end
		else
			stopFly(true)
		end
	end,
})

-- ── 은신 ─────────────────────────────────────────────────────
local StealthTab = Window:CreateTab({ name = "은신" })

uiRefs.invisibleToggle = StealthTab:CreateToggle({
	name = "투명 (Invisible)",
	description = "보유한 투명인간 퍽을 장착·발동한다(서버가 모든 클라이언트의 캐릭터를 숨김). 퍽이 없으면 로컬 투명만 적용된다.",
	value = false,
	callback = function(value)
		setInvisible(value)
	end,
})

uiRefs.godToggle = StealthTab:CreateToggle({
	name = "갓모드 (체력 고정)",
	description = "MaxHealth · Health 를 매 틱 최대로 되돌린다. 서버가 Health 를 직접 내리면 무력 — 클라이언트 표시용.",
	value = false,
	callback = function(value)
		state.godMode = value
		if not value then
			restoreGodMode()
		end
	end,
})

StealthTab:CreateDivider({ text = "코인 파밍" })

uiRefs.coinStatus = StealthTab:CreateText({ name = "상태", text = "모은 코인: 0개" })

StealthTab:CreateToggle({
	name = "코인 파밍",
	description = "탐색 반경 안의 Coin 파트로 캐릭터를 옮겨 서버 Touched 를 발생시킨다.",
	value = false,
	callback = function(value)
		if value then
			startCoinFarm()
		else
			stopCoinFarm()
		end
	end,
})

StealthTab:CreateSlider({
	name = "탐색 반경",
	range = { 20, 500 },
	increment = 10,
	value = 150,
	suffix = " studs",
	callback = function(value)
		state.coinRange = value
	end,
})

StealthTab:CreateToggle({
	name = "파밍 중 투명",
	value = true,
	callback = function(value)
		state.coinInvisible = value
	end,
})

StealthTab:CreateToggle({
	name = "파밍 중 갓모드",
	value = true,
	callback = function(value)
		state.coinGod = value
	end,
})

-- ── 스킨 ─────────────────────────────────────────────────────
local SkinTab = Window:CreateTab({ name = "스킨" })

local skinKind = "Revolver"
local skinSelected = nil
local skinDropdown = nil
local skinEquippedText = nil

local function refreshSkinList()
	local names = listSkins(skinKind)
	if skinDropdown then
		pcall(function()
			skinDropdown:Refresh(names)
		end)
	end
	if skinEquippedText then
		local info = SKIN_KINDS[skinKind]
		local current = info and getEquippedValue(info.key) or nil
		pcall(function()
			skinEquippedText:Set(string.format("현재 장착: %s (%d개 보유)", tostring(current), #names))
		end)
	end
end

SkinTab:CreateDropdown({
	name = "무기",
	options = { "Revolver", "Knife" },
	placeholder = "무기 선택",
	callback = function(value)
		skinKind = type(value) == "table" and value[1] or value
		skinSelected = nil
		refreshSkinList()
	end,
})

skinDropdown = SkinTab:CreateDropdown({
	name = "스킨",
	options = {},
	placeholder = "스킨 선택",
	callback = function(value)
		skinSelected = type(value) == "table" and value[1] or value
	end,
})

skinEquippedText = SkinTab:CreateText({ name = "현재 장착", text = "현재 장착: —" })

SkinTab:CreateButton({
	name = "스킨 목록 새로고침",
	callback = function()
		refreshSkinList()
		notify("스킨", string.format("%s 스킨 %d개", skinKind, #listSkins(skinKind)))
	end,
})

SkinTab:CreateButton({
	name = "선택 스킨 장착",
	description = "InventoryEquipItem 리모트로 장착한다. Settings.Equipped 값이 바뀌면 성공.",
	callback = function()
		if not skinSelected then
			notify("스킨", "먼저 스킨을 선택하세요.")
			return
		end
		local ok, message = equipSkin(skinKind, skinSelected)
		notify(ok and "스킨 장착" or "스킨 장착 실패", tostring(message))
		refreshSkinList()
	end,
})

-- ── 플레이어 (날리기) ────────────────────────────────────────
local PlayersTab = Window:CreateTab({ name = "플레이어" })

local flingDropdown = nil

local function refreshFlingList()
	local labels = {}
	flingState.labelToUserId = {}
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer then
			local label = playerLabel(player)
			if flingState.labelToUserId[label] then
				label = label .. " #" .. tostring(player.UserId)
			end
			flingState.labelToUserId[label] = player.UserId
			table.insert(labels, label)
		end
	end
	table.sort(labels)
	table.insert(labels, 1, "전체 (All)")
	if flingDropdown then
		pcall(function()
			flingDropdown:Refresh(labels)
		end)
	end
end

flingDropdown = PlayersTab:CreateDropdown({
	name = "날릴 플레이어 (다중 선택)",
	description = "역할이 함께 표시됩니다. '전체 (All)' 을 고르면 로비 제외 전원.",
	options = {},
	multiSelect = true,
	placeholder = "플레이어 선택",
	callback = function(values)
		local list = type(values) == "table" and values or { values }
		table.clear(flingState.selected)
		flingState.all = false
		for _, label in ipairs(list) do
			if label == "전체 (All)" then
				flingState.all = true
			else
				local userId = flingState.labelToUserId[label]
				if userId then
					flingState.selected[userId] = true
				end
			end
		end
	end,
})

PlayersTab:CreateButton({
	name = "플레이어 목록 새로고침",
	flag = "flingRefresh",
	callback = function()
		refreshFlingList()
		notify("플레이어", string.format("플레이어 %d명", #Players:GetPlayers()))
	end,
})

PlayersTab:CreateButton({
	name = "한 번 날리기 (Fling Once)",
	description = "선택한 플레이어에게 내 캐릭터를 붙이고 큰 속도를 준다.",
	callback = function()
		local count = flingOnceAll()
		notify("날리기", count > 0 and string.format("%d명 날림", count) or "대상이 없습니다.")
	end,
})

uiRefs.flingKeepToggle = PlayersTab:CreateToggle({
	name = "계속 날리기 (Keep Fling)",
	description = "선택한 플레이어가 서버에서 사라질 때까지 반복한다.",
	value = false,
	callback = function(value)
		flingState.keep = value
		flingState.lastTick = 0
	end,
})

-- ── 킬 ───────────────────────────────────────────────────────
local KillTab = Window:CreateTab({ name = "킬" })

KillTab:CreateToggle({
	name = "자동 사격 (Auto Shoot)",
	description = "총기를 들고 있을 때 머더를 즉시 사격한다. HitUserId 로 보내므로 벽은 무시된다.",
	value = false,
	callback = function(value)
		state.autoShoot = value
	end,
})

KillTab:CreateButton({
	name = "즉시 사격 (Instant Shot)",
	description = "지금 바로 머더(없으면 선택한 플레이어)에게 총을 한 발 쏜다.",
	callback = function()
		local ok, reason = instantShot()
		notify(ok and "즉시 사격" or "즉시 사격 실패", ok and "발사" or tostring(reason))
	end,
})

KillTab:CreateDivider({ text = "즉시 처형 (Instant Kill)" })

local killDropdown = nil

local function refreshKillList()
	local labels = {}
	killState.labelToUserId = {}
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer then
			local label = playerLabel(player)
			if killState.labelToUserId[label] then
				label = label .. " #" .. tostring(player.UserId)
			end
			killState.labelToUserId[label] = player.UserId
			table.insert(labels, label)
		end
	end
	table.sort(labels)
	if killDropdown then
		pcall(function()
			killDropdown:Refresh(labels)
		end)
	end
end

killDropdown = KillTab:CreateDropdown({
	name = "처형 대상 (다중 선택)",
	options = {},
	multiSelect = true,
	placeholder = "플레이어 선택",
	callback = function(values)
		local list = type(values) == "table" and values or { values }
		table.clear(killState.selected)
		for _, label in ipairs(list) do
			local userId = killState.labelToUserId[label]
			if userId then
				killState.selected[userId] = true
			end
		end
	end,
})

KillTab:CreateButton({
	name = "플레이어 목록 새로고침",
	flag = "killRefresh",
	callback = function()
		refreshKillList()
	end,
})

KillTab:CreateButton({
	name = "선택 플레이어 즉시 처형",
	description = "총기 · 나이프(킬 권한)가 있을 때만 동작한다.",
	callback = function()
		local ok, message = instantKillSelected()
		notify(ok and "즉시 처형" or "즉시 처형 실패", tostring(message))
	end,
})

KillTab:CreateToggle({
	name = "자동 처형 (Auto Kill)",
	description = "내가 머더(나이프 보유)일 때 라운드 참가자 전원을 즉시 처형한다.",
	value = false,
	callback = function(value)
		state.autoKill = value
	end,
})

-- ─────────────────────────────────────────────────────────────
-- 워커 · 초기화 · 정리
-- ─────────────────────────────────────────────────────────────
local workerRunning = true
local workerLastError = nil

task.spawn(function()
	while workerRunning do
		local ok, err = pcall(function()
			coinFarmTick()
			autoShootTick()
			autoKillTick()
			flingKeepTick()
			if state.invisible then
				applyLocalInvisible(true)
			end
			applyGodMode()
		end)
		if not ok and err ~= workerLastError then
			workerLastError = err
			notify("워커 오류", tostring(err))
		end
		task.wait(0.08)
	end
end)

local espConnection = RunService.RenderStepped:Connect(function()
	if not state.esp then
		return
	end
	local ok, err = pcall(updateESP)
	if not ok and err ~= espLastError then
		espLastError = err
		notify("ESP 오류", tostring(err))
	end
end)

installTraitorVisionListener()
refreshFlingList()
refreshKillList()
refreshSkinList()
updateCoinStatus()

if DrawingLib == nil then
	notify("ESP 사용 불가", "이 실행기에서 Drawing API 를 찾을 수 없습니다.")
end

local function cleanup()
	workerRunning = false
	if espConnection then
		pcall(function()
			espConnection:Disconnect()
		end)
		espConnection = nil
	end
	if movementConnection then
		pcall(function()
			movementConnection:Disconnect()
		end)
		movementConnection = nil
	end
	pcall(stopFly, true)
	pcall(restoreGodMode)
	pcall(clearESP)
	if Window then
		pcall(function()
			Window:Unload()
		end)
	end
end

env.__KoreanMurderToolkit = {
	cleanup = cleanup,
	window = Window,
	state = state,
	espEntries = espEntries,
	getRole = getRole,
	findMurderers = findMurderers,
	fireGunAt = fireGunAt,
	stabKnifeAt = stabKnifeAt,
	killTarget = killTarget,
	flingOnce = flingOnce,
	equipSkin = equipSkin,
	listSkins = listSkins,
	setInvisible = setInvisible,
	startFly = startFly,
	stopFly = stopFly,
	refreshFlingList = refreshFlingList,
	refreshKillList = refreshKillList,
	refreshSkinList = refreshSkinList,
	coinState = coinState,
	flingState = flingState,
}

Window:Notify({
	title = "한국 머더 툴킷 v" .. VERSION,
	content = "로드 완료 · ESP / 이동 / 은신 / 스킨 / 플레이어 / 킬",
})

print(string.format("[korean-murder-toolkit] v%s loaded · place %s", VERSION, tostring(game.PlaceId)))
