--[[
    Universal Script
    Developer: 0xKun1
    Game: Universal toolkit (live-verified in "[Up] It's Just a Baseplate")
    PlaceId: 123974602339071
    PlaceVersion: 1250
    Anticheat: none detected - DataModel __index/__namecall/__newindex are plain C closures (LikelyHooked=false), 0 injected connections, no kick/report/detect remote or loop; silent-aim __namecall broker passes every non-owned call through
    Executor: Real
    Last dumped: 2026-12-26

    [Anticheat - live check, place 123974602339071 / placeVersion 1250]
      - dump-anticheat-hooks (scanConnections: true): DataModel __index / __namecall / __newindex
        are all plain C closures, LikelyHooked=false, injected per-frame connections = 0.
      - The place is a public baseplate sandbox; its PlayerGui MainGui.LocalScript is a
        shop / tool / baseplate settings menu, not an anticheat. No hack / kick / report
        remote or client-side detection loop was found.
      - This script makes no attempt to defeat server-side validation. ESP, movement, fly,
        noclip and aimbot are client-side. Silent aim only rewrites raycast arguments on
        this client; whether a hit is accepted is still decided by the server.
      - A reversible __namecall broker is installed once per session for silent aim. Every
        other method call is passed straight through, and the broker owner is cleared on
        toggle-off / unload so no hook work remains active.

    [Universal design]
      - No game-specific remote or hard-coded place ID is used. Every tab works in any place.
      - Works with or without Teams; wall check, team check and FOV are optional.
      - Uses Camera:WorldToViewportPoint for Drawing because Real's Drawing surface is
        viewport-aligned (no topbar inset).
      - Duplicate run: the previous instance's cleanup is invoked through getgenv(), so loops,
        connections and Drawing handles never stack.

    [Known limits]
      - Silent aim rewrites Workspace:Raycast, FindPartOnRay, FindPartOnRayWithIgnoreList and
        FindPartOnRayWithWhitelist. Games that resolve shots entirely on the server cannot be
        affected by any client-side aimbot.
      - Camera aim and silent aim require the aim key to be held (default: E).
      - Fly uses BodyVelocity + BodyGyro on the HumanoidRootPart. Games with velocity checks
        may reject it.
      - Teleport Walk is client-side PivotTo per tick; server anti-teleport checks may pull
        the character back.
]]

-- Services and previous-instance cleanup

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local TeleportService = game:GetService("TeleportService")
local Rayfield = nil

local LocalPlayer = Players.LocalPlayer
local env = getgenv()

if env.__UniversalScriptCleanup then
	pcall(env.__UniversalScriptCleanup)
end

local state = {
	alive = true,
	-- Combat
	aimbot = false,
	aimMode = "Camera + Silent", -- "Camera", "Silent", "Camera + Silent"
	aimPart = "Head", -- "Head", "Torso"
	aimFov = 150,
	aimSmoothness = 1,
	aimPrediction = 0,
	aimWallCheck = false,
	aimTeamCheck = false,
	aimHeld = false,
	aimKey = Enum.KeyCode.E,
	-- Visuals
	esp = false,
	espTeamCheck = false,
	espTracers = true,
	espFovCircle = true,
	espColor = Color3.fromRGB(0, 200, 255),
	fullbright = false,
	-- Movement
	speedEnabled = false,
	walkSpeed = 32,
	jumpEnabled = false,
	jumpPower = 80,
	infJump = false,
	fly = false,
	flySpeed = 60,
	noclip = false,
	antiAfk = false,
	-- Teleport
	tpWalk = false,
	tpWalkHeld = false,
	aimTarget = nil,
}

local connections = {}
local drawings = {}
local cleaned = false
local Window = nil
local cleanup
local refreshPlayerList
local PlayerDropdown = nil
local FlyToggle = nil

local function connect(signal, callback)
	local connection = signal:Connect(callback)
	table.insert(connections, connection)
	return connection
end

local function disconnectAll()
	for _, connection in ipairs(connections) do
		pcall(function()
			connection:Disconnect()
		end)
	end
	table.clear(connections)
end

local function addDrawing(class, properties)
	local object = Drawing.new(class)
	for key, value in pairs(properties) do
		object[key] = value
	end
	drawings[object] = true
	return object
end

local function releaseDrawing(object)
	if object then
		drawings[object] = nil
		pcall(function()
			object:Remove()
		end)
	end
end

local function clearDrawings()
	for object in pairs(drawings) do
		pcall(function()
			object:Remove()
		end)
	end
	table.clear(drawings)
end

local function notify(title, content, duration)
	if not Window then
		return
	end
	pcall(function()
		Window:Notify({
			title = title,
			content = content,
			duration = duration or 5,
		})
	end)
end

-- Character and player helpers

local function getCharacter()
	local character = LocalPlayer.Character
	if character and character.Parent then
		return character
	end
	return nil
end

local function getHumanoid()
	local character = getCharacter()
	if not character then
		return nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return humanoid, character
end

local function getRoot()
	local character = getCharacter()
	if not character then
		return nil
	end
	return character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
end

local function isAliveCharacter(player)
	local character = player.Character
	if not character or not character.Parent then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
	if not humanoid or not root or humanoid.Health <= 0 then
		return nil, nil, nil
	end
	return character, humanoid, root
end

local function sameTeam(a, b)
	if not a or not b then
		return false
	end
	local ok, result = pcall(function()
		local teamA = a.Team
		return teamA ~= nil and teamA == b.Team
	end)
	return ok and result == true
end

local function isTeamBlocked(player, teamCheckEnabled)
	return teamCheckEnabled == true and sameTeam(LocalPlayer, player)
end

-- Aim state and internal Raycast bypass

-- Reversible __namecall broker shared through getgenv(); reset when the DataModel changes after rejoin.
if env.__UniversalScriptAimGame ~= game then
	env.__UniversalScriptAimGame = game
	env.__UniversalScriptAimHooked = false
	env.__UniversalScriptAimOriginal = nil
	env.__UniversalScriptAimHook = nil
end

local aimHookBus = env.__UniversalScriptAimHook
if type(aimHookBus) ~= "table" then
	aimHookBus = {
		owner = nil,
		original = nil,
		seen = 0,
	}
	env.__UniversalScriptAimHook = aimHookBus
end

local aimContext = {
	data = nil, -- { target, position, origin, direction, distance }
	redirect = nil,
}

local function internalRaycast(origin, direction, params)
	if aimHookBus and aimHookBus.owner == aimContext and type(aimHookBus.original) == "function" then
		local ok, result = pcall(aimHookBus.original, workspace, origin, direction, params)
		if ok then
			return result
		end
	end
	return workspace:Raycast(origin, direction, params)
end

local function isBrokerOwned()
	local owner = aimHookBus and aimHookBus.owner
	return owner ~= nil and owner == aimContext
end

local AIM_METHODS = {
	Raycast = true,
	FindPartOnRay = true,
	FindPartOnRayWithIgnoreList = true,
	FindPartOnRayWithWhitelist = true,
}

local function installAimHook()
	if env.__UniversalScriptAimHooked then
		return true, "already installed"
	end
	if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then
		return false, "executor has no hookmetamethod/getnamecallmethod"
	end

-- oldNamecall must be a local declared before the closure, or the hook captures nil and wedges the VM.
	local bus = aimHookBus
	local oldNamecall = nil
	local ok, result = pcall(function()
		return hookmetamethod(game, "__namecall", function(self, ...)
			local original = bus.original or oldNamecall

-- Reads owner from the shared bus each call (survives reload); prefilters workspace raycasts without namecalls to avoid hook recursion.
			local owner = bus.owner
			if owner ~= nil and self == workspace then
				local method = getnamecallmethod()
				if AIM_METHODS[method] == true and type(owner.redirect) == "function" then
					bus.seen = (bus.seen or 0) + 1
					local handled, replacement = pcall(owner.redirect, self, method, original, ...)
					if handled and replacement ~= nil then
						return replacement
					end
				end
			end

			return original(self, ...)
		end)
	end)

	if not ok then
		return false, tostring(result)
	end

	oldNamecall = result
	bus.original = result
	env.__UniversalScriptAimHooked = true
	env.__UniversalScriptAimOriginal = result
	return true, "installed"
end

-- Ray helpers (target selection, wall check, cursor teleport)

local function raycastParamsFor(excludeList, ignoreWater)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excludeList or {}
	params.IgnoreWater = ignoreWater ~= false
	return params
end

local function hasLineOfSight(origin, targetPosition, targetCharacter)
	local exclude = { getCharacter() }
	if targetCharacter then
		table.insert(exclude, targetCharacter)
	end
	local params = raycastParamsFor(exclude, true)
	local result = internalRaycast(origin, targetPosition - origin, params)
	return result == nil
end

local function aimPartPosition(character, root, wantedPart)
	local part = nil
	if wantedPart == "Torso" then
		part = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso") or root
	else
		part = character:FindFirstChild("Head") or root
	end
	return part.Position
end

local playerVelocity = {}

local function findAimTarget(camera)
	local myCharacter = getCharacter()
	local myHumanoid = getHumanoid()
	if not myCharacter or not myHumanoid or myHumanoid.Health <= 0 then
		return nil
	end

	local viewport = camera.ViewportSize
	local center = Vector2.new(viewport.X / 2, viewport.Y / 2)
	local bestPlayer = nil
	local bestPosition = nil
	local bestScore = math.huge

	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer and not isTeamBlocked(player, state.aimTeamCheck) then
			local character, humanoid, root = isAliveCharacter(player)
			if character and humanoid and root then
				local targetPosition = aimPartPosition(character, root, state.aimPart)
				local velocityData = playerVelocity[player]
				if velocityData and state.aimPrediction > 0 then
					targetPosition = targetPosition + velocityData.velocity * state.aimPrediction
				end

				local screenPosition, onScreen = camera:WorldToViewportPoint(targetPosition)
				if screenPosition.Z > 0 and onScreen then
					local distanceFromCenter = (Vector2.new(screenPosition.X, screenPosition.Y) - center).Magnitude
					if distanceFromCenter <= state.aimFov and distanceFromCenter < bestScore then
						if (not state.aimWallCheck) or hasLineOfSight(camera.CFrame.Position, targetPosition, character) then
							bestScore = distanceFromCenter
							bestPlayer = player
							bestPosition = targetPosition
						end
					end
				end
			end
		end
	end

	if not bestPlayer or not bestPosition then
		return nil
	end

	local origin = camera.CFrame.Position
	local delta = bestPosition - origin
	if delta.Magnitude < 0.01 then
		return nil
	end

	return {
		target = bestPlayer,
		position = bestPosition,
		origin = origin,
		direction = delta.Unit,
		distance = delta.Magnitude,
	}
end

-- Silent aim redirect

-- Runs inside __namecall: no instance namecalls here (would recurse); reuses caller params through originalNamecall so results stay genuine.
aimContext.redirect = function(self, method, originalNamecall, ...)
	local data = aimContext.data
	if not data then
		return nil
	end

	if method == "Raycast" then
		local origin, direction, params = ...
		if typeof(origin) ~= "Vector3" then
			return nil
		end
		local delta = data.position - origin
		if delta.Magnitude < 0.01 then
			return nil
		end
		if typeof(params) ~= "RaycastParams" then
			params = raycastParamsFor({ getCharacter() }, true)
		end
		return originalNamecall(self, origin, delta, params)
	end

	if method == "FindPartOnRay" then
		local ray, ignoreDescendants, terrainCells = ...
		if typeof(ray) ~= "Ray" then
			return nil
		end
		local delta = data.position - ray.Origin
		if delta.Magnitude < 0.01 then
			return nil
		end
		return originalNamecall(self, Ray.new(ray.Origin, delta), ignoreDescendants, terrainCells)
	end

	if method == "FindPartOnRayWithIgnoreList" then
		local ray, ignoreList, terrainCells, ignoreWater = ...
		if typeof(ray) ~= "Ray" then
			return nil
		end
		local delta = data.position - ray.Origin
		if delta.Magnitude < 0.01 then
			return nil
		end
		return originalNamecall(self, Ray.new(ray.Origin, delta), ignoreList, terrainCells, ignoreWater)
	end

	if method == "FindPartOnRayWithWhitelist" then
		local ray, whitelist, ignoreWater = ...
		if typeof(ray) ~= "Ray" then
			return nil
		end
		local delta = data.position - ray.Origin
		if delta.Magnitude < 0.01 then
			return nil
		end
		return originalNamecall(self, Ray.new(ray.Origin, delta), whitelist, ignoreWater)
	end

	return nil
end

-- ESP

local espEntries = {}
local fovCircle = nil

local function destroyEspEntry(player)
	local entry = espEntries[player]
	if not entry then
		return
	end
	espEntries[player] = nil
	releaseDrawing(entry.box)
	releaseDrawing(entry.hpBack)
	releaseDrawing(entry.hpFill)
	releaseDrawing(entry.tracer)
	releaseDrawing(entry.label)
end

local function clearEsp()
	for player in pairs(espEntries) do
		destroyEspEntry(player)
	end
end

local function createEspEntry()
	local color = state.espColor
	local entry = {}
	entry.box = addDrawing("Square", {
		Color = color,
		Thickness = 1,
		Filled = false,
		Transparency = 1,
		Visible = false,
	})
	entry.hpBack = addDrawing("Square", {
		Color = Color3.fromRGB(0, 0, 0),
		Thickness = 0,
		Filled = true,
		Transparency = 0.45,
		Visible = false,
	})
	entry.hpFill = addDrawing("Square", {
		Color = Color3.fromRGB(0, 220, 90),
		Thickness = 0,
		Filled = true,
		Transparency = 1,
		Visible = false,
	})
	entry.tracer = addDrawing("Line", {
		Color = color,
		Thickness = 1,
		Transparency = 1,
		Visible = false,
	})
	entry.label = addDrawing("Text", {
		Text = "",
		Size = 13,
		Font = 0,
		Color = Color3.fromRGB(255, 255, 255),
		Outline = true,
		OutlineColor = Color3.fromRGB(0, 0, 0),
		Center = false,
		Transparency = 1,
		Visible = false,
	})
	return entry
end

local function hideEspEntry(entry)
	entry.box.Visible = false
	entry.hpBack.Visible = false
	entry.hpFill.Visible = false
	entry.tracer.Visible = false
	entry.label.Visible = false
end

local function updateEsp(camera)
	local viewport = camera.ViewportSize

-- FOV circle belongs to aimbot: drawn whenever its own toggle is on, even with ESP off.
	if state.espFovCircle then
		if not fovCircle then
			fovCircle = addDrawing("Circle", {
				Thickness = 1,
				Filled = false,
				Transparency = 1,
				Visible = false,
			})
		end
		fovCircle.Color = state.espColor
		fovCircle.Position = Vector2.new(viewport.X / 2, viewport.Y / 2)
		fovCircle.Radius = state.aimFov
		fovCircle.Visible = true
	elseif fovCircle then
		fovCircle.Visible = false
	end

	if not state.esp then
		if next(espEntries) ~= nil then
			clearEsp()
		end
		return
	end
	local cameraPosition = camera.CFrame.Position
	local seen = {}

	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer and not isTeamBlocked(player, state.espTeamCheck) then
			local character, humanoid, root = isAliveCharacter(player)
			if character and humanoid and root then
				local boundingOk, _, boundingSize = pcall(function()
					return character:GetBoundingBox()
				end)
				local halfHeight = 3
				if boundingOk and typeof(boundingSize) == "Vector3" then
					halfHeight = math.clamp(boundingSize.Y / 2, 2.5, 20)
				end
				local topWorld = root.Position + Vector3.new(0, halfHeight, 0)
				local bottomWorld = root.Position - Vector3.new(0, halfHeight, 0)

				local topScreen, topOn = camera:WorldToViewportPoint(topWorld)
				local bottomScreen, bottomOn = camera:WorldToViewportPoint(bottomWorld)

				if topScreen.Z > 0 and bottomScreen.Z > 0 and topOn and bottomOn then
					local topY = topScreen.Y
					local bottomY = bottomScreen.Y
					local centerX = (topScreen.X + bottomScreen.X) / 2
					local boxHeight = math.max(bottomY - topY, 14)
					local boxWidth = math.clamp(boxHeight * 0.48, 18, 220)
					local left = centerX - boxWidth / 2

					local entry = espEntries[player]
					if not entry then
						entry = createEspEntry()
						espEntries[player] = entry
					end
					seen[player] = true

					local color = state.espColor
					entry.box.Color = color
					entry.box.Position = Vector2.new(left, topY)
					entry.box.Size = Vector2.new(boxWidth, boxHeight)
					entry.box.Visible = true

					local health = math.clamp(humanoid.Health / math.max(humanoid.MaxHealth, 1), 0, 1)
					local barWidth = 4
					local barLeft = left - 8
					local fillHeight = boxHeight * health
					entry.hpBack.Position = Vector2.new(barLeft, topY)
					entry.hpBack.Size = Vector2.new(barWidth, boxHeight)
					entry.hpBack.Visible = true
					entry.hpFill.Position = Vector2.new(barLeft, topY + boxHeight - fillHeight)
					entry.hpFill.Size = Vector2.new(barWidth, math.max(fillHeight, 1))
					entry.hpFill.Visible = true
					if health > 0.5 then
						entry.hpFill.Color = Color3.fromRGB(0, 220, 90)
					elseif health > 0.25 then
						entry.hpFill.Color = Color3.fromRGB(255, 200, 0)
					else
						entry.hpFill.Color = Color3.fromRGB(255, 60, 60)
					end

					if state.espTracers then
						entry.tracer.Color = color
						entry.tracer.From = Vector2.new(viewport.X / 2, viewport.Y)
						entry.tracer.To = Vector2.new(centerX, topY + boxHeight)
						entry.tracer.Visible = true
					else
						entry.tracer.Visible = false
					end

					local distance = (root.Position - cameraPosition).Magnitude
					local displayName = player.DisplayName
					if type(displayName) ~= "string" or displayName == "" then
						displayName = player.Name
					end
					local labelText = string.format(
						"%s [%d hp | %dm]",
						displayName,
						math.floor(humanoid.Health + 0.5),
						math.floor(distance + 0.5)
					)
					entry.label.Text = labelText
					local bounds = entry.label.TextBounds
					entry.label.Position = Vector2.new(centerX - bounds.X / 2, topY - 17)
					entry.label.Visible = true
				end
			end
		end
	end

	for player, entry in pairs(espEntries) do
		if not seen[player] then
			destroyEspEntry(player)
		end
	end
end

-- Fullbright

local originalLighting = nil

local function applyLighting()
	if state.fullbright then
		if not originalLighting then
			originalLighting = {
				ClockTime = Lighting.ClockTime,
				Brightness = Lighting.Brightness,
				GlobalShadows = Lighting.GlobalShadows,
				Ambient = Lighting.Ambient,
				OutdoorAmbient = Lighting.OutdoorAmbient,
				FogEnd = Lighting.FogEnd,
			}
		end
		Lighting.ClockTime = 14
		Lighting.Brightness = 2
		Lighting.GlobalShadows = false
		Lighting.Ambient = Color3.fromRGB(160, 160, 160)
		Lighting.OutdoorAmbient = Color3.fromRGB(160, 160, 160)
		Lighting.FogEnd = 100000
	elseif originalLighting then
		Lighting.ClockTime = originalLighting.ClockTime
		Lighting.Brightness = originalLighting.Brightness
		Lighting.GlobalShadows = originalLighting.GlobalShadows
		Lighting.Ambient = originalLighting.Ambient
		Lighting.OutdoorAmbient = originalLighting.OutdoorAmbient
		Lighting.FogEnd = originalLighting.FogEnd
		originalLighting = nil
	end
end

-- Movement: speed, jump, infinite jump, noclip

local speedTouched = false
local speedTouchedCharacter = nil
local originalWalkSpeed = 16
local jumpTouched = false
local jumpTouchedCharacter = nil
local originalJumpPower = 50
local originalUseJumpPower = true
local noclipSaved = {} -- [BasePart] = original CanCollide

local function lenientNumber(value, fallback)
	if type(value) == "number" and value == value then
		return value
	end
	return fallback
end

local function applyWalkSpeed()
	local humanoid, character = getHumanoid()
	if not humanoid or not character then
		return
	end

	if state.speedEnabled then
		if not speedTouched or speedTouchedCharacter ~= character then
			speedTouched = true
			speedTouchedCharacter = character
			originalWalkSpeed = lenientNumber(humanoid.WalkSpeed, 16)
		end
		humanoid.WalkSpeed = state.walkSpeed
	elseif speedTouched and speedTouchedCharacter == character then
		pcall(function()
			humanoid.WalkSpeed = originalWalkSpeed
		end)
		speedTouched = false
		speedTouchedCharacter = nil
	end
end

local function applyJumpPower()
	local humanoid, character = getHumanoid()
	if not humanoid or not character then
		return
	end

	if state.jumpEnabled then
		if not jumpTouched or jumpTouchedCharacter ~= character then
			jumpTouched = true
			jumpTouchedCharacter = character
			originalJumpPower = lenientNumber(humanoid.JumpPower, 50)
			originalUseJumpPower = humanoid.UseJumpPower
		end
		humanoid.UseJumpPower = true
		humanoid.JumpPower = state.jumpPower
	elseif jumpTouched and jumpTouchedCharacter == character then
		pcall(function()
			humanoid.UseJumpPower = originalUseJumpPower
			humanoid.JumpPower = originalJumpPower
		end)
		jumpTouched = false
		jumpTouchedCharacter = nil
	end
end

local function restoreNoclip()
	local character = getCharacter()
	if character then
		for _, descendant in ipairs(character:GetDescendants()) do
			if descendant:IsA("BasePart") and noclipSaved[descendant] ~= nil then
				pcall(function()
					descendant.CanCollide = noclipSaved[descendant]
				end)
			end
		end
	end
	for part in pairs(noclipSaved) do
		if part.Parent == nil then
			noclipSaved[part] = nil
		else
			pcall(function()
				part.CanCollide = noclipSaved[part]
			end)
			noclipSaved[part] = nil
		end
	end
end

local function applyNoclipStep()
	local character = getCharacter()
	if not character then
		return
	end
	for _, descendant in ipairs(character:GetDescendants()) do
		if descendant:IsA("BasePart") then
			if noclipSaved[descendant] == nil then
				noclipSaved[descendant] = descendant.CanCollide
			end
			if descendant.CanCollide then
				descendant.CanCollide = false
			end
		end
	end
end

-- Fly

local flyBodyVelocity = nil
local flyBodyGyro = nil
local flyVelocity = Vector3.zero
local flyCharacter = nil

local function stopFly(restoreHumanoid)
	local velocityMover = flyBodyVelocity
	local gyroMover = flyBodyGyro
	flyBodyVelocity = nil
	flyBodyGyro = nil
	flyVelocity = Vector3.zero
	flyCharacter = nil
	state.fly = false

-- Destroy movers immediately, or the character keeps drifting after Fly is turned off.
	if velocityMover then
		pcall(function()
			velocityMover:Destroy()
		end)
	end
	if gyroMover then
		pcall(function()
			gyroMover:Destroy()
		end)
	end

	if restoreHumanoid then
		local humanoid = getHumanoid()
		if humanoid then
			pcall(function()
				if humanoid.PlatformStand then
					humanoid.PlatformStand = false
				end
			end)
		end
	end
end

local function startFly()
	local humanoid, character = getHumanoid()
	if not character or not humanoid or humanoid.Health <= 0 then
		notify("Fly", "No live character.")
		return false
	end
	local root = character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
	if not root then
		notify("Fly", "Character has no root part.")
		return false
	end

	pcall(function()
		humanoid.Sit = false
		humanoid.PlatformStand = false
	end)

	local bodyVelocity = Instance.new("BodyVelocity")
	bodyVelocity.Name = "UniversalScriptFlyVelocity"
	bodyVelocity.MaxForce = Vector3.new(math.huge, math.huge, math.huge)
	bodyVelocity.Velocity = Vector3.zero
	bodyVelocity.P = 1250
	bodyVelocity.Parent = root

	local bodyGyro = Instance.new("BodyGyro")
	bodyGyro.Name = "UniversalScriptFlyGyro"
	bodyGyro.MaxTorque = Vector3.new(400000, 400000, 400000)
	bodyGyro.P = 1250
	bodyGyro.D = 50
	bodyGyro.CFrame = CFrame.new(root.Position, root.Position + workspace.CurrentCamera.CFrame.LookVector)
	bodyGyro.Parent = root

	flyBodyVelocity = bodyVelocity
	flyBodyGyro = bodyGyro
	flyVelocity = Vector3.zero
	flyCharacter = character
	state.fly = true
	return true
end

local function inputDown(key)
	if not key then
		return false
	end
	local ok, down = pcall(function()
		return UserInputService:IsKeyDown(key)
	end)
	if ok then
		return down == true
	end
	ok, down = pcall(function()
		return UserInputService:IsMouseButtonPressed(key)
	end)
	return ok and down == true
end

local function flyDirection()
	if UserInputService:GetFocusedTextBox() ~= nil then
		return Vector3.zero
	end
	local camera = workspace.CurrentCamera
	local look = camera.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.001 then
		flat = Vector3.new(0, 0, -1)
	end
	local forward = flat.Unit
	local right = forward:Cross(Vector3.new(0, 1, 0)).Unit

	local move = Vector3.zero
	if inputDown(Enum.KeyCode.W) then
		move += forward
	end
	if inputDown(Enum.KeyCode.S) then
		move -= forward
	end
	if inputDown(Enum.KeyCode.D) then
		move += right
	end
	if inputDown(Enum.KeyCode.A) then
		move -= right
	end
	if inputDown(Enum.KeyCode.Space) then
		move += Vector3.new(0, 1, 0)
	end
	if inputDown(Enum.KeyCode.LeftControl) then
		move -= Vector3.new(0, 1, 0)
	end
	if move.Magnitude > 1 then
		move = move.Unit
	end
	return move
end

local function updateFly(dt)
	if not state.fly then
		return
	end
	if not flyBodyVelocity or not flyBodyGyro or not flyCharacter or flyCharacter ~= getCharacter() then
		stopFly(true)
		if FlyToggle then
			pcall(function()
				FlyToggle:Set(false, true)
			end)
		end
		return
	end

	local character = flyCharacter
	local root = character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
	if not root or not root.Parent then
		stopFly(false)
		return
	end

	local camera = workspace.CurrentCamera
	local destination = flyDirection() * state.flySpeed
	local response = math.clamp(dt * 12, 0, 1)
	flyVelocity = flyVelocity:Lerp(destination, response)
	if destination.Magnitude < 0.001 and flyVelocity.Magnitude < 0.05 then
		flyVelocity = Vector3.zero
	end
	flyBodyVelocity.Velocity = flyVelocity
	flyBodyGyro.CFrame = CFrame.lookAt(root.Position, root.Position + camera.CFrame.LookVector)
end

-- Teleport helpers

local function teleportCharacterTo(position)
	local character = getCharacter()
	local humanoid = getHumanoid()
	if not character or not humanoid or humanoid.Health <= 0 then
		return false, "No live character."
	end
	local ok, err = pcall(function()
		character:PivotTo(CFrame.new(position))
	end)
	if ok then
		return true, "Teleported."
	end
	return false, tostring(err)
end

local function teleportToPlayer(target)
	if not target then
		return false, "No target selected."
	end
	if target == LocalPlayer then
		return false, "You cannot teleport to yourself."
	end
	local character, humanoid, root = isAliveCharacter(target)
	if not character or not humanoid or not root then
		return false, target.Name .. " has no live character."
	end
	local destination = root.Position + Vector3.new(0, 3.2, 0)
	return teleportCharacterTo(destination)
end

local function teleportToCursor()
	local camera = workspace.CurrentCamera
	local mouse = LocalPlayer:GetMouse()
	local origin = camera.CFrame.Position
	local direction = mouse.Hit.Position - origin
	if direction.Magnitude < 0.1 then
		return false, "Cursor is too close."
	end
	direction = direction.Unit * math.min(direction.Magnitude, 600)
	local params = raycastParamsFor({ getCharacter() }, true)
	local result = internalRaycast(origin, direction, params)
	local point = result and result.Position or (origin + direction)
	return teleportCharacterTo(point + Vector3.new(0, 3.2, 0))
end

local function copyToClipboard(text)
	local ok = pcall(function()
		setclipboard(text)
	end)
	if not ok then
		pcall(function()
			toclipboard(text)
		end)
	end
end

-- Rejoin / server hop

local function rejoinCurrentServer()
	if type(TeleportService.TeleportToPlaceInstance) ~= "function" then
		return false, "TeleportToPlaceInstance is unavailable."
	end
	local placeId = game.PlaceId
	local jobId = game.JobId
	if jobId == nil or jobId == "" then
		return false, "This is a reserved server; direct rejoin is unavailable."
	end
	local ok, err = pcall(function()
		TeleportService:TeleportToPlaceInstance(placeId, jobId, LocalPlayer)
	end)
	if ok then
		return true, "Rejoining the same server..."
	end
	return false, tostring(err)
end

local function parseNextCursor(body)
	local match = string.match(body, '"nextPageCursor":"([^"]+)"')
	if match and match ~= "" and match ~= "null" then
		return match
	end
	return nil
end

local function decodeJobList(body)
	local jobs = {}
	for jobId, playing in string.gmatch(body, '"id":"([^"]+)"[^}]-"playing":(%d+)') do
		table.insert(jobs, {
			id = jobId,
			playing = tonumber(playing) or 0,
		})
	end
	return jobs
end

local function fetchPublicServers(placeId, maxPages)
	local servers = {}
	local cursor = nil
	local pages = maxPages or 3

	for _ = 1, pages do
		local url = string.format(
			"https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100&excludeFullGames=true",
			placeId
		)
		if cursor then
			local okEncode, encoded = pcall(function()
				return game:GetService("HttpService"):UrlEncode(cursor)
			end)
			url ..= "&cursor=" .. (okEncode and type(encoded) == "string" and encoded or cursor)
		end

		local ok, response = pcall(function()
			return request({
				Url = url,
				Method = "GET",
			})
		end)
		if not ok or type(response) ~= "table" then
			break
		end
		local status = response.StatusCode or response.Status
		if status ~= 200 or type(response.Body) ~= "string" then
			break
		end

		for _, job in ipairs(decodeJobList(response.Body)) do
			table.insert(servers, job)
		end
		cursor = parseNextCursor(response.Body)
		if not cursor then
			break
		end
		task.wait(0.25)
	end

	return servers
end

local function serverHop()
	local currentJobId = game.JobId
	local placeId = game.PlaceId
	local maxPlayers = 0
	pcall(function()
		maxPlayers = Players.MaxPlayers
	end)

	local servers = fetchPublicServers(placeId, 3)
	local chosen = nil
	local bestScore = math.huge

	for _, server in ipairs(servers) do
		if server.id ~= currentJobId and (maxPlayers == 0 or server.playing < maxPlayers) then
			local distanceFromFull = maxPlayers > 0 and (maxPlayers - server.playing) or server.playing
			if distanceFromFull < bestScore then
				bestScore = distanceFromFull
				chosen = server
			end
		end
	end

	if not chosen then
		return false, "No open public server found."
	end

	local ok, err = pcall(function()
		TeleportService:TeleportToPlaceInstance(placeId, chosen.id, LocalPlayer)
	end)
	if ok then
		return true, string.format("Hopping to a server with %d/%d players...", chosen.playing, maxPlayers)
	end
	return false, tostring(err)
end

-- Rayfield Gen2

for attempt = 1, 3 do
	local okLoad, result = pcall(function()
		return loadstring(game:HttpGet("https://sirius.menu/gen2"))()
	end)
	if okLoad and type(result) == "table" then
		Rayfield = result
		break
	end
	warn("[universal-script] Rayfield Gen2 load failed (attempt " .. tostring(attempt) .. "/3): " .. tostring(result))
	if attempt < 3 then
		task.wait(attempt * 2)
	end
end

if not Rayfield then
	warn("[universal-script] Rayfield Gen2 could not be loaded; aborting.")
	return
end

-- Cleanup

cleanup = function()
	if cleaned then
		return
	end
	cleaned = true
	state.alive = false
	state.aimHeld = false

	if aimHookBus then
		aimHookBus.owner = nil
	end
	aimContext.data = nil

	disconnectAll()

	-- Restore player state touched by this script.
	state.fullbright = false
	state.speedEnabled = false
	state.jumpEnabled = false
	state.noclip = false
	pcall(applyWalkSpeed)
	pcall(applyJumpPower)
	pcall(restoreNoclip)
	pcall(function()
		stopFly(true)
	end)
	pcall(function()
		applyLighting()
	end)

	clearEsp()
	releaseDrawing(fovCircle)
	fovCircle = nil
	table.clear(playerVelocity)

	if Window then
		pcall(function()
			Window:Unload()
		end)
		Window = nil
	end

	if env.__UniversalScriptCleanup == cleanup then
		env.__UniversalScriptCleanup = nil
	end
	if env.__UniversalScriptAPI and env.__UniversalScriptAPI.cleanup == cleanup then
		env.__UniversalScriptAPI = nil
	end
end

env.__UniversalScriptCleanup = cleanup

-- Persistent runtime connections (created once, disconnected by cleanup)

connect(RunService.Heartbeat, function(dt)
	if not state.alive then
		return
	end

	if state.noclip then
		applyNoclipStep()
	elseif next(noclipSaved) ~= nil then
		restoreNoclip()
	end

-- Apply while on and restore once after off, so state stays the single source of truth even if a callback is skipped.
	if state.speedEnabled or speedTouched then
		applyWalkSpeed()
	end

	if state.jumpEnabled or jumpTouched then
		applyJumpPower()
	end

	if state.fly then
		updateFly(dt)
	end

	if state.aimbot and state.aimPrediction > 0 then
		for _, player in ipairs(Players:GetPlayers()) do
			local _, _, root = isAliveCharacter(player)
			if root then
				local previous = playerVelocity[player]
				if previous and (root.Position - previous.position).Magnitude < 60 then
					playerVelocity[player] = {
						position = root.Position,
						velocity = (root.Position - previous.position) / math.max(dt, 0.001),
					}
				else
					playerVelocity[player] = {
						position = root.Position,
						velocity = Vector3.zero,
					}
				end
			else
				playerVelocity[player] = nil
			end
		end
	elseif next(playerVelocity) ~= nil then
		table.clear(playerVelocity)
	end
end)

local function onCharacterAdded(character)
	speedTouched = false
	speedTouchedCharacter = nil
	jumpTouched = false
	jumpTouchedCharacter = nil
	noclipSaved = {}

	-- Let the default character scripts initialize first.
	task.wait(0.2)
	if not state.alive then
		return
	end

	if LocalPlayer.Character ~= character then
		return
	end

	if state.fly then
		stopFly(false)
		if FlyToggle then
			pcall(function()
				FlyToggle:Set(false, true)
			end)
		end
		notify("Fly", "Character respawned; fly was disabled.")
	end
	if state.speedEnabled then
		applyWalkSpeed()
	end
	if state.jumpEnabled then
		applyJumpPower()
	end
	if state.noclip then
		applyNoclipStep()
	end
end

connect(LocalPlayer.CharacterAdded, onCharacterAdded)
connect(LocalPlayer.CharacterRemoving, function()
	if state.fly then
		stopFly(false)
		if FlyToggle then
			pcall(function()
				FlyToggle:Set(false, true)
			end)
		end
	end
	noclipSaved = {}
	speedTouched = false
	speedTouchedCharacter = nil
	jumpTouched = false
	jumpTouchedCharacter = nil
end)

connect(LocalPlayer.Idled, function()
	if state.antiAfk then
		local VirtualUser = game:GetService("VirtualUser")
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new(0, 0))
		end)
	end
end)

connect(UserInputService.JumpRequest, function()
	if state.infJump then
		local humanoid = getHumanoid()
		if humanoid and humanoid.Health > 0 then
			humanoid.Jump = true
		end
	end
end)

local function trackPlayer(player)
	connect(player.CharacterRemoving, function()
		destroyEspEntry(player)
		playerVelocity[player] = nil
	end)
end

for _, player in ipairs(Players:GetPlayers()) do
	trackPlayer(player)
end
connect(Players.PlayerAdded, function(player)
	trackPlayer(player)
	pcall(function()
		if PlayerDropdown and state.alive then
			refreshPlayerList()
		end
	end)
end)
connect(Players.PlayerRemoving, function(player)
	destroyEspEntry(player)
	playerVelocity[player] = nil
	if state.aimTarget == player.Name then
		state.aimTarget = nil
	end
	pcall(function()
		if PlayerDropdown and state.alive then
			refreshPlayerList()
		end
	end)
end)

-- Install the silent aim hook once; it stays pass-through until the broker is owned during an active aim frame.
do
	local okHook, hookMessage = installAimHook()
	if not okHook then
		warn("[universal-script] silent aim hook unavailable: " .. tostring(hookMessage))
	else
		print("[universal-script] namecall broker ready (" .. tostring(hookMessage) .. ")")
	end
end

-- Render loop: Camera aim, silent aim data refresh, and ESP.
connect(RunService.RenderStepped, function(dt)
	if not state.alive then
		return
	end
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end

	local aimData = nil
	if state.aimbot and state.aimHeld then
		aimData = findAimTarget(camera)
	end
	aimContext.data = aimData

	local useSilent = aimData ~= nil and (state.aimMode == "Silent" or state.aimMode == "Camera + Silent")
	aimHookBus.owner = useSilent and aimContext or nil

	if aimData ~= nil and (state.aimMode == "Camera" or state.aimMode == "Camera + Silent") then
		local smoothness = math.max(state.aimSmoothness, 1)
		local alpha = math.clamp(dt * (18 / smoothness), 0, 1)
		if smoothness <= 1 then
			alpha = 1
		end
		local targetCFrame = CFrame.lookAt(aimData.origin, aimData.position)
		camera.CFrame = camera.CFrame:Lerp(targetCFrame, alpha)
	end

	updateEsp(camera)
end)

-- Window and tabs

Window = Rayfield:CreateWindow({
	name = "Universal Script",
	subtitle = string.format("Universal toolkit - %s", identifyexecutor and identifyexecutor() or "executor"),
	sidebarLayout = true,
})

-- Visuals tab

local VisualsTab = Window:CreateTab({ name = "Visuals" })
local EspColorPicker
local FovCircleToggle
local EspToggle
local FullbrightToggle

VisualsTab:CreateDivider({ text = "ESP" })

EspToggle = VisualsTab:CreateToggle({
	name = "Player ESP",
	description = "Box, health bar, name, distance and tracer for every visible player.",
	value = state.esp,
	callback = function(value)
		state.esp = value == true
		if not state.esp then
			clearEsp()
		end
	end,
})

VisualsTab:CreateToggle({
	name = "ESP team check",
	description = "Hide players on your own team. Has no effect in games without teams.",
	value = state.espTeamCheck,
	callback = function(value)
		state.espTeamCheck = value == true
	end,
})

VisualsTab:CreateToggle({
	name = "ESP tracers",
	description = "Draw a line from the bottom-center of the screen to each player box.",
	value = state.espTracers,
	callback = function(value)
		state.espTracers = value == true
	end,
})

EspColorPicker = VisualsTab:CreateColorPicker({
	name = "ESP color",
	color = state.espColor,
	callback = function(color)
		state.espColor = color
	end,
})

VisualsTab:CreateDivider({ text = "Aimbot FOV indicator" })

FovCircleToggle = VisualsTab:CreateToggle({
	name = "Show FOV circle",
	description = "Draw the aimbot field of view at the center of the screen.",
	value = state.espFovCircle,
	callback = function(value)
		state.espFovCircle = value == true
	end,
})

VisualsTab:CreateDivider({ text = "Lighting" })

FullbrightToggle = VisualsTab:CreateToggle({
	name = "Fullbright",
	description = "Sets time to 14:00, brightness 2, ambient 160 and disables global shadows. Restored when turned off.",
	value = state.fullbright,
	callback = function(value)
		state.fullbright = value == true
		pcall(applyLighting)
	end,
})

-- Combat tab

local CombatTab = Window:CreateTab({ name = "Combat" })
local AimKeybind

CombatTab:CreateText({
	name = "How aimbot works",
	text = "Enable Aimbot, choose a mode, then hold the aim key (default E). Camera rotates your view to the closest target in the FOV circle; Silent rewrites client raycasts so shots hit the target without moving your camera.",
})

CombatTab:CreateToggle({
	name = "Aimbot enabled",
	description = "Master switch for camera aim and silent aim.",
	value = state.aimbot,
	callback = function(value)
		state.aimbot = value == true
		if not state.aimbot then
			state.aimHeld = false
			aimHookBus.owner = nil
		end
	end,
})

AimKeybind = CombatTab:CreateKeybind({
	name = "Aim hold key",
	description = "Hold this key to aim. In Rayfield hold mode, a very quick tap under the threshold is ignored.",
	value = state.aimKey,
	hold = true,
	holdThreshold = 0.05,
	flag = "UniversalAimHoldKey",
	callback = function(held)
		state.aimHeld = held == true and state.aimbot and state.alive
		if not state.aimHeld then
			aimHookBus.owner = nil
		end
	end,
	onChanged = function(key)
		state.aimKey = key
	end,
})

CombatTab:CreateDropdown({
	name = "Aim mode",
	description = "Camera: lock your camera. Silent: redirect raycasts only. Camera + Silent: both.",
	options = { "Camera", "Silent", "Camera + Silent" },
	value = state.aimMode,
	callback = function(value)
		local selected = type(value) == "table" and value[1] or value
		if type(selected) == "string" then
			state.aimMode = selected
		end
	end,
})

CombatTab:CreateDropdown({
	name = "Aim part",
	description = "Head is the usual choice. Torso is larger and easier to hit.",
	options = { "Head", "Torso" },
	value = state.aimPart,
	callback = function(value)
		local selected = type(value) == "table" and value[1] or value
		if type(selected) == "string" then
			state.aimPart = selected
		end
	end,
})

CombatTab:CreateSlider({
	name = "Aimbot FOV",
	description = "Targets outside this radius from the screen center are ignored.",
	range = { 10, 600 },
	increment = 5,
	value = state.aimFov,
	suffix = " px",
	callback = function(value)
		state.aimFov = value
	end,
})

CombatTab:CreateSlider({
	name = "Aim smoothness",
	description = "1 = instant camera lock. Higher values rotate the camera more slowly.",
	range = { 1, 20 },
	increment = 1,
	value = state.aimSmoothness,
	suffix = "x",
	callback = function(value)
		state.aimSmoothness = value
	end,
})

CombatTab:CreateSlider({
	name = "Aim prediction",
	description = "Lead moving targets by this many seconds. 0 disables prediction.",
	range = { 0, 0.5 },
	increment = 0.01,
	value = state.aimPrediction,
	suffix = " s",
	callback = function(value)
		state.aimPrediction = value
	end,
})

CombatTab:CreateToggle({
	name = "Wall check",
	description = "Only target players with a clear line of sight from your camera.",
	value = state.aimWallCheck,
	callback = function(value)
		state.aimWallCheck = value == true
	end,
})

CombatTab:CreateToggle({
	name = "Aimbot team check",
	description = "Skip players on your own team.",
	value = state.aimTeamCheck,
	callback = function(value)
		state.aimTeamCheck = value == true
	end,
})

-- Movement tab

local MovementTab = Window:CreateTab({ name = "Movement" })
local WalkSpeedToggle
local WalkSpeedSlider
local JumpPowerToggle
local JumpPowerSlider
local FlyToggle
local NoclipToggle

MovementTab:CreateDivider({ text = "Walk speed" })

WalkSpeedToggle = MovementTab:CreateToggle({
	name = "Custom walk speed",
	description = "Re-applies every frame and after respawn. Restores the original speed when turned off.",
	value = state.speedEnabled,
	callback = function(value)
		state.speedEnabled = value == true
		pcall(applyWalkSpeed)
	end,
})

WalkSpeedSlider = MovementTab:CreateSlider({
	name = "Walk speed",
	description = "Studs per second. Default Roblox speed is 16.",
	range = { 8, 500 },
	increment = 1,
	value = state.walkSpeed,
	suffix = " studs/s",
	callback = function(value)
		state.walkSpeed = value
		if state.speedEnabled then
			pcall(applyWalkSpeed)
		end
	end,
})

MovementTab:CreateDivider({ text = "Jump" })

JumpPowerToggle = MovementTab:CreateToggle({
	name = "Custom jump power",
	description = "Forces UseJumpPower and re-applies JumpPower every frame. Restores the original values when turned off.",
	value = state.jumpEnabled,
	callback = function(value)
		state.jumpEnabled = value == true
		pcall(applyJumpPower)
	end,
})

JumpPowerSlider = MovementTab:CreateSlider({
	name = "Jump power",
	description = "Default Roblox jump power is 50.",
	range = { 10, 500 },
	increment = 1,
	value = state.jumpPower,
	suffix = "",
	callback = function(value)
		state.jumpPower = value
		if state.jumpEnabled then
			pcall(applyJumpPower)
		end
	end,
})

MovementTab:CreateToggle({
	name = "Infinite jump",
	description = "Every jump request while airborne adds another jump.",
	value = state.infJump,
	callback = function(value)
		state.infJump = value == true
	end,
})

MovementTab:CreateDivider({ text = "Fly" })

FlyToggle = MovementTab:CreateToggle({
	name = "Fly",
	description = "WASD moves relative to the camera, Space rises, LeftCtrl descends. Uses BodyVelocity + BodyGyro on HumanoidRootPart.",
	value = state.fly,
	callback = function(value)
		if value == true then
			if not startFly() then
				pcall(function()
					FlyToggle:Set(false, true)
				end)
			end
		else
			stopFly(true)
		end
	end,
})

MovementTab:CreateKeybind({
	name = "Fly speed -",
	description = "Decrease fly speed by 5.",
	value = Enum.KeyCode.Z,
	flag = "UniversalFlySpeedDown",
	callback = function()
		state.flySpeed = math.max(5, state.flySpeed - 5)
		notify("Fly speed", tostring(state.flySpeed) .. " studs/s", 2)
	end,
})

MovementTab:CreateKeybind({
	name = "Fly speed +",
	description = "Increase fly speed by 5.",
	value = Enum.KeyCode.X,
	flag = "UniversalFlySpeedUp",
	callback = function()
		state.flySpeed = math.min(300, state.flySpeed + 5)
		notify("Fly speed", tostring(state.flySpeed) .. " studs/s", 2)
	end,
})

MovementTab:CreateDivider({ text = "Collision" })

NoclipToggle = MovementTab:CreateToggle({
	name = "Noclip",
	description = "Disables CanCollide on every part of your character and restores original values when turned off.",
	value = state.noclip,
	callback = function(value)
		state.noclip = value == true
		if state.noclip then
			applyNoclipStep()
		else
			restoreNoclip()
		end
	end,
})

MovementTab:CreateDivider({ text = "Reset" })

MovementTab:CreateButton({
	name = "Reset movement settings",
	description = "Turns off speed, jump, infinite jump, fly and noclip and restores your original character values.",
	callback = function()
		state.speedEnabled = false
		state.jumpEnabled = false
		state.infJump = false
		state.noclip = false
		state.fly = false
		state.walkSpeed = 32
		state.jumpPower = 80
		pcall(function()
			WalkSpeedToggle:Set(false, true)
		end)
		pcall(function()
			JumpPowerToggle:Set(false, true)
		end)
		pcall(function()
			FlyToggle:Set(false, true)
		end)
		pcall(function()
			NoclipToggle:Set(false, true)
		end)
		pcall(function()
			WalkSpeedSlider:Set(32, true)
		end)
		pcall(function()
			JumpPowerSlider:Set(80, true)
		end)
		pcall(applyWalkSpeed)
		pcall(applyJumpPower)
		pcall(stopFly, true)
		pcall(restoreNoclip)
		notify("Movement", "Movement settings reset.")
	end,
})

-- Teleport tab

local TeleportTab = Window:CreateTab({ name = "Teleport" })
local PlayerLabels = {}
local PlayerLabelToName = {}
local TpWalkKeybind

local function playerOptionLabel(player)
	local displayName = player.DisplayName
	if type(displayName) ~= "string" or displayName == "" then
		displayName = player.Name
	end
	if displayName == player.Name then
		return displayName
	end
	return string.format("%s (@%s)", displayName, player.Name)
end

refreshPlayerList = function()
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
				suffix += 1
			end
			labelToName[unique] = player.Name
			nameToLabel[player.Name] = unique
			table.insert(labels, unique)
		end
	end

	if state.aimTarget and not nameToLabel[state.aimTarget] then
		state.aimTarget = nil
	end

	PlayerLabels = labels
	PlayerLabelToName = labelToName

	if PlayerDropdown then
		pcall(function()
			PlayerDropdown:Refresh(labels)
		end)
	end
end

local function resolveTargetPlayer()
	if type(state.aimTarget) ~= "string" then
		return nil
	end
	local player = Players:FindFirstChild(state.aimTarget)
	if player and player:IsA("Player") then
		return player
	end
	return nil
end

TeleportTab:CreateDivider({ text = "Player teleport" })

PlayerDropdown = TeleportTab:CreateDropdown({
	name = "Target player",
	description = "Player list refreshes automatically on join and leave. You can also click Refresh.",
	options = {},
	placeholder = "Select a player",
	callback = function(value)
		local label = type(value) == "table" and value[1] or value
		local name = PlayerLabelToName[label] or label
		if type(name) == "string" and name ~= "" then
			state.aimTarget = name
		end
	end,
})

TeleportTab:CreateButton({
	name = "Refresh player list",
	description = "Re-read the current server player list.",
	callback = function()
		refreshPlayerList()
		notify("Player list", string.format("%d other player(s) found.", #PlayerLabels))
	end,
})

TeleportTab:CreateButton({
	name = "Teleport to selected player",
	description = "PivotTo the selected player's current position (3.2 studs above their root).",
	callback = function()
		local target = resolveTargetPlayer()
		if not target then
			notify("Teleport", "Select a target player first.")
			return
		end
		local ok, message = teleportToPlayer(target)
		notify(ok and "Teleport" or "Teleport failed", message)
	end,
})

TeleportTab:CreateDivider({ text = "Cursor" })

TeleportTab:CreateButton({
	name = "Teleport to cursor",
	description = "Raycast from the camera through your mouse cursor and PivotTo the hit point.",
	callback = function()
		local ok, message = teleportToCursor()
		notify(ok and "Teleport" or "Teleport failed", message)
	end,
})

TeleportTab:CreateToggle({
	name = "Teleport Walk enabled",
	description = "While enabled, holding the Teleport Walk key moves your character to the cursor every 50 ms.",
	value = state.tpWalk,
	callback = function(value)
		state.tpWalk = value == true
	end,
})

TpWalkKeybind = TeleportTab:CreateKeybind({
	name = "Teleport Walk key",
	description = "Hold to follow your cursor. Default key: F.",
	value = Enum.KeyCode.F,
	hold = true,
	holdThreshold = 0.05,
	flag = "UniversalTeleportWalkKey",
	callback = function(held)
		if not held then
			state.tpWalkHeld = false
			return
		end
		if not state.tpWalk or state.tpWalkHeld then
			return
		end
		state.tpWalkHeld = true
		task.spawn(function()
			while state.alive and state.tpWalk and state.tpWalkHeld do
				local ok = pcall(teleportToCursor)
				if not ok then
					break
				end
				task.wait(0.05)
			end
			state.tpWalkHeld = false
		end)
	end,
})

TeleportTab:CreateDivider({ text = "Waypoints" })

TeleportTab:CreateButton({
	name = "Save current position to clipboard",
	description = "Copies your current X, Y, Z position to the clipboard.",
	callback = function()
		local root = getRoot()
		if not root then
			notify("Position", "No character root found.")
			return
		end
		local position = root.Position
		local text = string.format("%.2f, %.2f, %.2f", position.X, position.Y, position.Z)
		copyToClipboard(text)
		notify("Position copied", text)
	end,
})

-- Server tab

local ServerTab = Window:CreateTab({ name = "Server" })
local InfoConsole = nil

ServerTab:CreateDivider({ text = "Session" })

ServerTab:CreateToggle({
	name = "Anti-AFK",
	description = "When Roblox fires Idled (about 2 minutes before an idle kick), nudges VirtualUser to reset the idle timer.",
	value = state.antiAfk,
	callback = function(value)
		state.antiAfk = value == true
	end,
})

ServerTab:CreateDivider({ text = "Rejoin / hop" })

ServerTab:CreateButton({
	name = "Rejoin this server",
	description = "Teleport back into the same JobId. The UI closes on teleport; run the script again in the new client.",
	callback = function()
		local ok, message = rejoinCurrentServer()
		notify(ok and "Rejoin" or "Rejoin failed", message)
	end,
})

ServerTab:CreateButton({
	name = "Server hop",
	description = "Fetch up to 300 public servers for this place and join the least-full one that is not the current server.",
	callback = function()
		local ok, message = serverHop()
		notify(ok and "Server hop" or "Server hop failed", message)
	end,
})

ServerTab:CreateDivider({ text = "Session info" })

InfoConsole = ServerTab:CreateConsole({
	name = "Session info",
	height = 180,
	follow = true,
	maxLines = 100,
})

local function sessionLog(text)
	print("[universal-script] " .. text)
	if InfoConsole then
		pcall(function()
			InfoConsole:Append(text)
		end)
	end
end

sessionLog("Universal Script loaded")
sessionLog("Place: " .. tostring(game.PlaceId) .. " | JobId: " .. tostring(game.JobId))
sessionLog("Executor: " .. tostring(identifyexecutor and identifyexecutor() or "unknown"))
sessionLog("Players: " .. tostring(#Players:GetPlayers()) .. "/" .. tostring(Players.MaxPlayers))
sessionLog("Namecall broker: " .. (env.__UniversalScriptAimHooked and "installed" or "unavailable"))

ServerTab:CreateDivider({ text = "Unload" })

ServerTab:CreateButton({
	name = "Unload Universal Script",
	description = "Disconnects everything, removes all Drawing objects, restores movement/lighting, and closes the UI.",
	callback = function()
		task.spawn(function()
			if cleanup then
				cleanup()
			end
		end)
	end,
})

-- Initial refresh and startup notification

refreshPlayerList()

-- Small inspection surface for automated verification; not required by the UI.
env.__UniversalScriptAPI = {
	state = state,
	cleanup = cleanup,
	refreshPlayerList = function()
		refreshPlayerList()
	end,
	teleportTo = function(playerName)
		local player = Players:FindFirstChild(playerName)
		if not player or not player:IsA("Player") then
			return false, "no such player"
		end
		return teleportToPlayer(player)
	end,
	teleportToCursor = teleportToCursor,
	countEsp = function()
		local count = 0
		for _ in pairs(espEntries) do
			count += 1
		end
		return count
	end,
	countDrawings = function()
		local count = 0
		for _ in pairs(drawings) do
			count += 1
		end
		return count
	end,
	findAimTarget = function()
		local camera = workspace.CurrentCamera
		if not camera then
			return nil
		end
		local data = findAimTarget(camera)
		if not data then
			return nil
		end
		return {
			target = data.target.Name,
			position = data.position,
			distance = data.distance,
		}
	end,
	getHookState = function()
		return {
			hooked = env.__UniversalScriptAimHooked == true,
			ownerActive = isBrokerOwned(),
			anyOwner = aimHookBus.owner ~= nil,
			seen = aimHookBus.seen or 0,
			hasOriginal = type(aimHookBus.original) == "function",
		}
	end,
	getFlyState = function()
		local parts = 0
		local character = getCharacter()
		if character then
			for _, descendant in ipairs(character:GetDescendants()) do
				if descendant.Name == "UniversalScriptFlyVelocity" or descendant.Name == "UniversalScriptFlyGyro" then
					parts += 1
				end
			end
		end
		return {
			fly = state.fly,
			moverParts = parts,
			velocity = flyBodyVelocity and flyBodyVelocity.Velocity or nil,
		}
	end,
	handles = {
		FlyToggle = FlyToggle,
		EspToggle = EspToggle,
		FovCircleToggle = FovCircleToggle,
		FullbrightToggle = FullbrightToggle,
		WalkSpeedToggle = WalkSpeedToggle,
		JumpPowerToggle = JumpPowerToggle,
		NoclipToggle = NoclipToggle,
		AimKeybind = AimKeybind,
		PlayerDropdown = PlayerDropdown,
	},
}

notify("Universal Script", "Loaded. Toggle tabs with the Rayfield menu key.", 5)
print("[universal-script] ready")
