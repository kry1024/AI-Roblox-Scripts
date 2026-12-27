--[[
    Tower of Hell Toolkit
    Developer: 0xKun1
    Game: Tower of Hell / Pro Tower of Hell
    PlaceId: 1962086868 / 3582763398
    PlaceVersion: 2467 / 952
    Anticheat: Server-side moderation - Remotes.Moderation.kickUser -> PlayerScripts.LocalScript kick() -> LocalPlayer:Kick(); dump-anticheat-hooks found no DataModel metatable hooks or injected frame listeners. Guard hooks the kick closure with hookfunction and blocks Kick namecalls (client-side only; a server-issued kick cannot be undone). Server-owned data.localban cannot be cleared from the client and turned true after teleport use; with localban=true the ordered Finish run (highestSection 1->finish) fired playerWonEvent and paid the full max reward at round end, and Moderation.getBans() returned []. Autofarm climbs sections 2..finish in order and stops on the finish section safe platform without entering the Finish zone, then waits for the round-end coin payout; server hop uses TeleportService plus queue_on_teleport.
    Executor: Real
    Last dumped: 2026-12-27
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")

local LocalPlayer = Players.LocalPlayer
local env = getgenv()
local DEFAULT_SPEED = 16
local DEFAULT_JUMP = 50
local INFINITE_JUMP_INTERVAL = 0.06
local FINISH_CONFIRM_TIMEOUT = 10.0
local AUTOFARM_STEP_DELAY = 0.2
local AUTOFARM_POLL_INTERVAL = 0.25
local AUTOFARM_SETTLE_TIME = 2.5
local AUTOFARM_READY_TIMEOUT = 20.0
local AUTOFARM_UI_INTERVAL = 0.5
local AUTOFARM_ROUND_GRACE = 60.0
local AUTOFARM_DEFAULT_ROUND_TIMEOUT = 600.0
local AUTOFARM_PAYOUT_WAIT = 15.0
local AUTOFARM_TELEPORT_WAIT = 10.0
local AUTOFARM_RETRY_DELAY = 1.0
local AUTOFARM_MAX_FAILURES = 3
local AUTOFARM_BOOTSTRAP_URL = "https://raw.githubusercontent.com/kry1024/AI-Roblox-Scripts/main/tower-of-hell-toolkit.luau"

if env.__TowerOfHellToolkit and type(env.__TowerOfHellToolkit.Cleanup) == "function" then
    pcall(env.__TowerOfHellToolkit.Cleanup)
end
env.__TowerOfHellToolkit = nil

local state = {
    walkSpeed = DEFAULT_SPEED,
    jumpPower = DEFAULT_JUMP,
    infiniteJump = false,
    killbrickImmunity = true,
    alive = true,
    finishing = false,
    finishWinCreatedAt = nil,
    autofarm = {
        enabled = false,
        running = false,
        autoHop = true,
        hopping = false,
        phase = "idle",
        message = "idle",
        thread = nil,
        roundCreatedAt = nil,
        finishIndex = nil,
        roundsCompleted = 0,
        coinsEarned = 0,
        lastPayout = 0,
        hops = 0,
        lastError = nil,
        lastHopJobId = nil,
    },
}

local Guard = {
    kickClosureHooked = false,
    hookedKickFn = nil,
    originalKick = nil,
    namecallBlocked = false,
    namecallMetatable = nil,
    originalNamecall = nil,
    wrappedNamecall = nil,
}

local UI: { [string]: any } = {}
local connections: { RBXScriptConnection } = {}
local killbrickFlag = nil
local sectionLabels = {}
local sectionIndexByLabel = {}
local selectedSectionIndex = 1
local selectedSectionLabel = nil

local function warnLog(message)
    print("[Tower of Hell Toolkit] " .. tostring(message))
end

local function getTower()
    return workspace:FindFirstChild("tower")
end

local function getSections()
    local tower = getTower()
    if not tower then return nil end
    return tower:FindFirstChild("sections")
end

local function getHumanoid()
    local char = LocalPlayer.Character
    if not char then return nil end
    return char:FindFirstChildOfClass("Humanoid")
end

local function getSectionIndex(section)
    local i = section:FindFirstChild("i")
    if i and i:IsA("ValueBase") then
        return tonumber(i.Value)
    end
    return nil
end

local function getSectionCount()
    local sections = getSections()
    if not sections then return 0 end
    local count = 0
    for _, s in ipairs(sections:GetChildren()) do
        local index = getSectionIndex(s)
        if index and index > count then count = index end
    end
    return count
end

local function getFinishSection()
    local sections = getSections()
    if not sections then return nil end
    local named = sections:FindFirstChild("finish")
    if named then return named end
    local best, bestIndex = nil, -1
    for _, s in ipairs(sections:GetChildren()) do
        local index = getSectionIndex(s)
        if index and index > bestIndex then
            best = s
            bestIndex = index
        end
    end
    return best
end

local function getFinishIndex()
    local finishSection = getFinishSection()
    if not finishSection then return nil end
    return getSectionIndex(finishSection) or getSectionCount()
end

local function getPlayerData()
    local dataFolder = ReplicatedStorage:FindFirstChild("data")
    if not dataFolder then return nil end
    return dataFolder:FindFirstChild(tostring(LocalPlayer.UserId))
end

local function getTowerCreatedAt()
    local tower = getTower()
    if not tower then return nil end
    return tower:GetAttribute("CreatedAt")
end

local function waitForHighestSection(target, timeout)
    local dataFolder = getPlayerData()
    local hsValue = dataFolder and dataFolder:FindFirstChild("highestSection")
    if not hsValue then return false end
    local started = os.clock()
    while os.clock() - started < timeout do
        local value = tonumber(hsValue.Value)
        if value and value >= target then return true end
        task.wait(0.05)
    end
    local value = tonumber(hsValue.Value)
    return value ~= nil and value >= target
end

local function findKickClosure()
    local playerScripts = LocalPlayer:FindFirstChild("PlayerScripts")
    if not playerScripts then return nil end
    local localScript = playerScripts:FindFirstChild("LocalScript")
    if not localScript then return nil end
    local ok, scriptEnv = pcall(getsenv, localScript)
    if not ok or type(scriptEnv) ~= "table" then return nil end
    local kickFn = scriptEnv.kick
    if type(kickFn) ~= "function" then return nil end
    return kickFn
end

local function installGuard()
    local kickFn = findKickClosure()
    if kickFn and Guard.hookedKickFn ~= kickFn then
        local ok, original = pcall(hookfunction, kickFn, function()
            warnLog("blocked moderation kick closure")
        end)
        if ok then
            Guard.kickClosureHooked = true
            Guard.originalKick = original
            Guard.hookedKickFn = kickFn
        end
    end
    if not Guard.namecallBlocked then
        local ok = pcall(function()
            local mt = getrawmetatable(game)
            if not mt then error("game metatable unavailable") end
            local oldNamecall = mt.__namecall
            local wrapped = newcclosure(function(self, ...)
                if getnamecallmethod() == "Kick" and not checkcaller() and self == LocalPlayer then
                    warnLog("blocked Kick namecall")
                    return nil
                end
                return oldNamecall(self, ...)
            end)
            setreadonly(mt, false)
            mt.__namecall = wrapped
            setreadonly(mt, true)
            Guard.namecallMetatable = mt
            Guard.originalNamecall = oldNamecall
            Guard.wrappedNamecall = wrapped
            Guard.namecallBlocked = true
        end)
        if not ok then
            Guard.namecallBlocked = false
        end
    end
    return Guard.kickClosureHooked and Guard.namecallBlocked
end

local function guardStatusText()
    return string.format(
        "Kick closure: %s | Kick namecall: %s",
        Guard.kickClosureHooked and "HOOKED" or "NOT HOOKED",
        Guard.namecallBlocked and "BLOCKED" or "NOT BLOCKED"
    )
end

local function refreshGuardStatus()
    if UI.guardText then
        pcall(function()
            UI.guardText:Set(guardStatusText())
        end)
    end
end

local function setKillbrickImmunity(on)
    state.killbrickImmunity = on and true or false
    if state.killbrickImmunity then
        if killbrickFlag and killbrickFlag.Parent ~= nil then return true end
        if workspace:FindFirstChild("KillbrickFlag") then return true end
        local flag = Instance.new("Folder")
        flag.Name = "KillbrickFlag"
        flag.Parent = workspace
        killbrickFlag = flag
        return true
    end
    if killbrickFlag then
        killbrickFlag:Destroy()
        killbrickFlag = nil
    end
    return false
end

local function setWalkSpeed(value)
    value = tonumber(value) or DEFAULT_SPEED
    value = math.clamp(value, 16, 200)
    state.walkSpeed = value
    local hum = getHumanoid()
    if hum then
        hum.WalkSpeed = value
    end
end

local function setJumpPower(value)
    value = tonumber(value) or DEFAULT_JUMP
    value = math.clamp(value, 50, 300)
    state.jumpPower = value
    local hum = getHumanoid()
    if hum then
        hum.UseJumpPower = true
        hum.JumpPower = value
    end
end

local function setInfiniteJump(on)
    state.infiniteJump = on and true or false
end

local function applyMovement()
    local hum = getHumanoid()
    if not hum or hum.Health <= 0 then return end
    if state.walkSpeed ~= DEFAULT_SPEED and hum.WalkSpeed ~= state.walkSpeed then
        hum.WalkSpeed = state.walkSpeed
    end
    if state.jumpPower ~= DEFAULT_JUMP then
        if hum.UseJumpPower ~= true then
            hum.UseJumpPower = true
        end
        if hum.JumpPower ~= state.jumpPower then
            hum.JumpPower = state.jumpPower
        end
    end
end

local function isKillbrick(part)
    for _, tag in ipairs(CollectionService:GetTags(part)) do
        if tag == "KillBrick" then return true end
    end
    return false
end

local function worldExtents(part)
    local cf = part.CFrame
    local s = part.Size
    local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
    local x = math.abs(r.X) * s.X + math.abs(u.X) * s.Y + math.abs(l.X) * s.Z
    local y = math.abs(r.Y) * s.X + math.abs(u.Y) * s.Y + math.abs(l.Y) * s.Z
    local z = math.abs(r.Z) * s.X + math.abs(u.Z) * s.Y + math.abs(l.Z) * s.Z
    return x, y, z
end

local function overlapExclusions(ignoreList)
    local exclude = {}
    local char = LocalPlayer.Character
    if char then exclude[#exclude + 1] = char end
    if ignoreList then
        for _, inst in ipairs(ignoreList) do
            if inst then exclude[#exclude + 1] = inst end
        end
    end
    return exclude
end

local function overlapClear(center, ignoreList)
    local params = OverlapParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.RespectCanCollide = true
    params.FilterDescendantsInstances = overlapExclusions(ignoreList)
    local hits = workspace:GetPartBoundsInBox(CFrame.new(center), Vector3.new(2.0, 5.0, 2.0), params)
    local char = LocalPlayer.Character
    for _, hit in ipairs(hits) do
        if not (char and hit:IsDescendantOf(char)) then
            return false
        end
    end
    return true
end

local function findClearSpotOnPart(part, top)
    local cf = part.CFrame
    local size = part.Size
    local axes = {
        { v = cf.RightVector, len = size.X },
        { v = cf.UpVector, len = size.Y },
        { v = cf.LookVector, len = size.Z },
    }
    local footprint = {}
    for _, axis in ipairs(axes) do
        local flat = Vector3.new(axis.v.X, 0, axis.v.Z)
        local mag = flat.Magnitude
        if mag >= 0.7 then
            footprint[#footprint + 1] = { dir = flat / mag, len = axis.len }
        end
    end
    if #footprint < 2 then
        local ex, _, ez = worldExtents(part)
        footprint = {
            { dir = Vector3.new(1, 0, 0), len = ex },
            { dir = Vector3.new(0, 0, 1), len = ez },
        }
    end
    local a = footprint[1]
    local b = footprint[2]
    local limitA = math.max(0, a.len * 0.5 - 0.4)
    local limitB = math.max(0, b.len * 0.5 - 0.3)
    local as = { 0 }
    local stepsA = math.max(1, math.ceil(limitA / 0.45))
    for i = 1, stepsA do
        local d = limitA * i / stepsA
        as[#as + 1] = d
        as[#as + 1] = -d
    end
    local bs = { 0 }
    local stepsB = math.max(1, math.ceil(limitB / 0.35))
    for i = 1, stepsB do
        local d = limitB * i / stepsB
        bs[#bs + 1] = d
        bs[#bs + 1] = -d
    end
    local offsets = {}
    for _, oa in ipairs(as) do
        for _, ob in ipairs(bs) do
            offsets[#offsets + 1] = { a = oa, b = ob, dist = math.abs(oa) + math.abs(ob) }
        end
    end
    table.sort(offsets, function(x, y) return x.dist < y.dist end)
    for _, off in ipairs(offsets) do
        local feet = top + a.dir * off.a + b.dir * off.b
        if overlapClear(feet + Vector3.new(0, 2.7, 0), { part }) then
            return feet
        end
    end
    return nil
end

local function findSectionSpot(section)
    local candidates = {}
    for _, d in ipairs(section:GetDescendants()) do
        if d:IsA("BasePart") and d.CanCollide and d.Transparency < 1 and not isKillbrick(d) then
            local cf = d.CFrame
            local axisY = math.max(math.abs(cf.RightVector.Y), math.abs(cf.UpVector.Y), math.abs(cf.LookVector.Y))
            local ex, ey, ez = worldExtents(d)
            if ey <= 2.5 and ex * ez >= 6 and axisY >= 0.95 then
                local top = Vector3.new(d.Position.X, d.Position.Y + ey * 0.5, d.Position.Z)
                candidates[#candidates + 1] = { part = d, top = top, area = ex * ez, anchored = d.Anchored }
            end
        end
    end
    table.sort(candidates, function(a, b)
        if math.abs(a.top.Y - b.top.Y) > 0.05 then return a.top.Y < b.top.Y end
        if a.anchored ~= b.anchored then return a.anchored end
        return a.area > b.area
    end)
    for _, candidate in ipairs(candidates) do
        local spot = findClearSpotOnPart(candidate.part, candidate.top)
        if spot then return spot end
    end
    return nil
end

local function insidePart(part, position, margin)
    local localPos = part.CFrame:PointToObjectSpace(position)
    local half = part.Size * 0.5
    margin = margin or 0.1
    return math.abs(localPos.X) <= half.X - margin
        and math.abs(localPos.Z) <= half.Z - margin
end

local function floorBelowFinish(x, z, zone, glow)
    local _, zoneExtY = worldExtents(zone)
    local origin = Vector3.new(x, zone.Position.Y - zoneExtY * 0.5 + 1.0, z)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.RespectCanCollide = true
    params.IgnoreWater = true
    params.FilterDescendantsInstances = overlapExclusions({ zone, glow })
    local result = workspace:Raycast(origin, Vector3.new(0, -6.0, 0), params)
    if not result or result.Normal.Y < 0.9 then return nil end
    return result.Position
end

local function probeFinishFloor(x, z, zone, glow)
    local feet = floorBelowFinish(x, z, zone, glow)
    if not feet then return nil end
    if not insidePart(zone, Vector3.new(feet.X, zone.Position.Y, feet.Z), 0.15) then return nil end
    if not overlapClear(feet + Vector3.new(0, 2.7, 0), { zone, glow }) then return nil end
    return feet
end

local function findFinishApproach(spot, zone, glow)
    local localSpot = zone.CFrame:PointToObjectSpace(spot)
    local localGlow = zone.CFrame:PointToObjectSpace(glow.Position)
    local dx = localSpot.X - localGlow.X
    local dz = localSpot.Z - localGlow.Z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 0.01 then
        dx, dz = localSpot.X, localSpot.Z
        len = math.sqrt(dx * dx + dz * dz)
    end
    if len < 0.01 then dx, dz, len = 1, 0, 1 end
    local dir = Vector3.new(dx / len, 0, dz / len)
    local half = zone.Size * 0.5
    local tExit = math.huge
    if math.abs(dir.X) > 0.001 then
        local boundX = dir.X > 0 and half.X or -half.X
        local t = (boundX - localSpot.X) / dir.X
        if t >= 0 and t < tExit then tExit = t end
    end
    if math.abs(dir.Z) > 0.001 then
        local boundZ = dir.Z > 0 and half.Z or -half.Z
        local t = (boundZ - localSpot.Z) / dir.Z
        if t >= 0 and t < tExit then tExit = t end
    end
    if tExit == math.huge then return nil end
    local outLocal = localSpot + dir * (tExit + 1.6)
    local world = zone.CFrame:PointToWorldSpace(Vector3.new(outLocal.X, 0, outLocal.Z))
    return floorBelowFinish(world.X, world.Z, zone, glow)
end

local function findFinishZoneSpot(zone, glow)
    local dir = Vector3.new(glow.Position.X - zone.Position.X, 0, glow.Position.Z - zone.Position.Z)
    if dir.Magnitude < 0.01 then
        dir = Vector3.new(zone.Position.X, 0, zone.Position.Z)
        if dir.Magnitude < 0.01 then dir = Vector3.new(1, 0, 0) end
        dir = -dir.Unit
    else
        dir = dir.Unit
    end
    local glowCF = glow.CFrame
    local glowHalf = 0.5 * (
        math.abs(glowCF.RightVector:Dot(dir)) * glow.Size.X
        + math.abs(glowCF.UpVector:Dot(dir)) * glow.Size.Y
        + math.abs(glowCF.LookVector:Dot(dir)) * glow.Size.Z
    )
    local zoneExtX, _, zoneExtZ = worldExtents(zone)
    local zoneHalf = math.max(zoneExtX, zoneExtZ) * 0.5
    local lateral = Vector3.new(-dir.Z, 0, dir.X)
    local baseDistance = glowHalf + 1.4
    local maxDistance = math.max(baseDistance, zoneHalf - 0.3)
    local distances = {}
    local dist = baseDistance
    while dist <= maxDistance + 0.001 do
        distances[#distances + 1] = dist
        dist = dist + 0.8
    end
    local sides = { 0, 1, -1, 2, -2, 3, -3 }
    for _, d in ipairs(distances) do
        for _, side in ipairs(sides) do
            local point = glow.Position - dir * d + lateral * side
            local spot = probeFinishFloor(point.X, point.Z, zone, glow)
            if spot then return spot end
        end
    end
    return nil
end

local function findFinishFallbackSpot(finishSection)
    local exitModel = finishSection:FindFirstChild("exit")
    if not exitModel then return nil end
    local candidates = {}
    for _, d in ipairs(exitModel:GetDescendants()) do
        if d:IsA("BasePart") and d.Anchored and d.CanCollide then
            local ex, ey, ez = worldExtents(d)
            if ey <= 1.5 and ex * ez >= 20 then
                candidates[#candidates + 1] = { top = Vector3.new(d.Position.X, d.Position.Y + ey * 0.5, d.Position.Z) }
            end
        end
    end
    table.sort(candidates, function(a, b) return a.top.Y > b.top.Y end)
    for _, c in ipairs(candidates) do
        for _, offset in ipairs({ 0, 2, -2, 4, -4, 6, -6 }) do
            local px = c.top.X + offset
            local pz = c.top.Z
            local params = RaycastParams.new()
            params.FilterType = Enum.RaycastFilterType.Exclude
            params.RespectCanCollide = true
            params.FilterDescendantsInstances = overlapExclusions({})
            local hit = workspace:Raycast(Vector3.new(px, c.top.Y + 1.5, pz), Vector3.new(0, -3, 0), params)
            if hit and hit.Normal.Y >= 0.9 then
                local feet = hit.Position
                if overlapClear(feet + Vector3.new(0, 2.7, 0), { hit.Instance }) then
                    return feet
                end
            end
        end
    end
    return nil
end

local function findFinishSpot()
    local tower = getTower()
    local finishSection = getFinishSection()
    if not finishSection then return nil end
    local glow = finishSection:FindFirstChild("FinishGlow", true)
    local zones = tower and tower:FindFirstChild("finishes")
    if glow and glow:IsA("BasePart") and zones then
        local zone = nil
        local bestDist = math.huge
        for _, z in ipairs(zones:GetChildren()) do
            if z:IsA("BasePart") and z.CanTouch then
                local dx = z.Position.X - glow.Position.X
                local dz = z.Position.Z - glow.Position.Z
                local dist = math.sqrt(dx * dx + dz * dz)
                if dist < bestDist then
                    bestDist = dist
                    zone = z
                end
            end
        end
        if zone then
            local spot = findFinishZoneSpot(zone, glow)
            if spot then return spot, zone, glow end
        end
    end
    return findFinishFallbackSpot(finishSection), nil, nil
end

local function findSpawnSpot()
    local sections = getSections()
    local lobby = sections and sections:FindFirstChild("lobby")
    local spawnLocation = lobby and lobby:FindFirstChild("SpawnLocation", true)
    if spawnLocation and spawnLocation:IsA("BasePart") then
        return spawnLocation.CFrame:PointToWorldSpace(Vector3.new(0, spawnLocation.Size.Y * 0.5, 0))
    end
    for _, s in ipairs(sections and sections:GetChildren() or {}) do
        if getSectionIndex(s) == 1 then
            local center = s:FindFirstChild("center")
            if center and center:IsA("BasePart") then
                return center.Position + Vector3.new(0, 8, 0)
            end
        end
    end
    return nil
end

local function teleportToSpot(spot, approachSpot)
    if not spot then return false, "target not found" end
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not char or not hum or hum.Health <= 0 or not root then
        return false, "character not ready"
    end
    local function place(target)
        char:PivotTo(CFrame.new(target + Vector3.new(0, 3.2, 0)))
        local r = char:FindFirstChild("HumanoidRootPart") or root
        pcall(function()
            r.AssemblyLinearVelocity = Vector3.zero
            r.AssemblyAngularVelocity = Vector3.zero
        end)
    end
    if approachSpot then
        place(approachSpot)
        task.wait(0.15)
        local h = char:FindFirstChildOfClass("Humanoid")
        if not char.Parent or not h or h.Health <= 0 then
            return false, "character lost during approach"
        end
    end
    place(spot)
    return true
end

local function enterFinishZone()
    local spot, zone, glow = findFinishSpot()
    if not spot then return false, "no finish trigger found" end
    local approach = zone and glow and findFinishApproach(spot, zone, glow) or nil
    local okPlace, msgPlace = teleportToSpot(approach or spot)
    if not okPlace then return false, msgPlace end
    if not approach then return true end
    task.wait(0.5)
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not char or not hum or hum.Health <= 0 or not root then
        return false, "character lost before entering finish"
    end
    local from = root.Position
    local target = spot + Vector3.new(0, 3.2, 0)
    for step = 1, 10 do
        char:PivotTo(CFrame.new(from:Lerp(target, step / 10)))
        task.wait(0.03)
    end
    local placement = char:FindFirstChild("HumanoidRootPart")
    if placement then
        pcall(function()
            placement.AssemblyLinearVelocity = Vector3.zero
            placement.AssemblyAngularVelocity = Vector3.zero
        end)
    end
    return true
end

local function resolveSectionByIndex(index)
    local sections = getSections()
    if not sections then return nil end
    for _, s in ipairs(sections:GetChildren()) do
        if getSectionIndex(s) == index then return s end
    end
    return nil
end

local function isFinishIndex(index)
    local finishIndex = getFinishIndex()
    return finishIndex ~= nil and index == finishIndex
end

local function climbToFinishSection(stageCallback, shouldStop, stepDelay)
    local tower = getTower()
    local finishSection = getFinishSection()
    local dataFolder = getPlayerData()
    local hsValue = dataFolder and dataFolder:FindFirstChild("highestSection")
    if not (tower and finishSection and dataFolder and hsValue) then
        return false, "tower or player data not found"
    end
    local finishIndex = getSectionIndex(finishSection) or getSectionCount()
    if finishIndex < 2 then return false, "unexpected tower layout" end
    local runCreatedAt = tower:GetAttribute("CreatedAt")
    local delay = stepDelay or 0.15
    local function stage(text)
        if stageCallback then pcall(stageCallback, text) end
    end
    local function sameRound()
        return getTowerCreatedAt() == runCreatedAt and getFinishIndex() == finishIndex
    end
    local function stopped()
        return shouldStop ~= nil and shouldStop() and true or false
    end
    local hs = tonumber(hsValue.Value) or 0
    if hs < 1 then
        if stopped() then return false, "stopped" end
        stage("Lobby 1/" .. finishIndex)
        local okLobby, msgLobby = teleportToSpot(findSpawnSpot())
        if not okLobby then return false, msgLobby end
        if not waitForHighestSection(1, 8.0) then
            return false, "progress not confirmed at lobby"
        end
        task.wait(delay)
        hs = tonumber(hsValue.Value) or 0
    end
    for index = math.max(2, hs + 1), finishIndex - 1 do
        if stopped() then return false, "stopped" end
        if not sameRound() then return false, "round changed - run stopped" end
        local section = resolveSectionByIndex(index)
        if not section then return false, "section " .. index .. " not found" end
        stage(string.format("Section %d/%d: %s", index, finishIndex, section.Name))
        local spot = findSectionSpot(section)
        if not spot then return false, "no safe platform in section " .. index end
        local okStep, msgStep = teleportToSpot(spot)
        if not okStep then return false, msgStep end
        if not waitForHighestSection(index, 4.0) then
            return false, "progress not confirmed at section " .. index
        end
        task.wait(delay)
    end
    if stopped() then return false, "stopped" end
    if not sameRound() then return false, "round changed - run stopped" end
    stage("Finish section " .. finishIndex .. "/" .. finishIndex)
    local finishSpot = findSectionSpot(finishSection)
    if not finishSpot then return false, "no safe platform in finish section" end
    local okFinish, msgFinish = teleportToSpot(finishSpot)
    if not okFinish then return false, msgFinish end
    if not waitForHighestSection(finishIndex, 4.0) then
        return false, "progress not confirmed at finish section"
    end
    task.wait(delay)
    if stopped() then return false, "stopped" end
    if not sameRound() then return false, "round changed - run stopped" end
    return true, runCreatedAt, finishIndex
end

local function runToFinish(stageCallback)
    if state.finishing then return false, "finish run already in progress" end
    if state.autofarm.running and state.autofarm.enabled then
        return false, "autofarm is active - stop it first"
    end
    local tower = getTower()
    local finishSection = getFinishSection()
    local dataFolder = getPlayerData()
    local hsValue = dataFolder and dataFolder:FindFirstChild("highestSection")
    if not (tower and finishSection and dataFolder and hsValue) then
        return false, "tower or player data not found"
    end
    local finishIndex = getSectionIndex(finishSection) or getSectionCount()
    if finishIndex < 2 then return false, "unexpected tower layout" end
    local runCreatedAt = tower:GetAttribute("CreatedAt")
    if state.finishWinCreatedAt == runCreatedAt then
        return false, "finish already confirmed this round"
    end
    state.finishing = true
    local wonByLocal = false
    local winConnection = nil
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    local gameRemotes = remotes and remotes:FindFirstChild("Game")
    local wonEvent = gameRemotes and gameRemotes:FindFirstChild("playerWonEvent")
    if wonEvent and wonEvent:IsA("RemoteEvent") then
        winConnection = wonEvent.OnClientEvent:Connect(function(arg)
            if arg == LocalPlayer
                or arg == LocalPlayer.Name
                or tostring(arg) == tostring(LocalPlayer.UserId) then
                wonByLocal = true
            end
        end)
    end
    local function stage(text)
        warnLog(text)
        if stageCallback then pcall(stageCallback, text) end
    end
    local function sameRound()
        return getTowerCreatedAt() == runCreatedAt and getFinishIndex() == finishIndex
    end
    local function currentCoins()
        local folder = getPlayerData()
        local value = folder and folder:FindFirstChild("coins")
        return value and tonumber(value.Value) or nil
    end
    local function currentWinner()
        local gameValues = ReplicatedStorage:FindFirstChild("GameValues")
        local value = gameValues and gameValues:FindFirstChild("lastWinner")
        return value and tostring(value.Value) or ""
    end
    local ok, done, message = pcall(function()
        local climbOk, climbErr = climbToFinishSection(stage, nil, 0.15)
        if not climbOk then return false, climbErr end
        if not sameRound() then return false, "round changed - run stopped" end
        stage("Entering Finish zone")
        local coinsBefore = currentCoins()
        local okEnter, msgEnter = enterFinishZone()
        if not okEnter then return false, msgEnter end
        local enteredAt = os.clock()
        local confirmed = false
        local confirmSource = ""
        local roundChanged = false
        while os.clock() - enteredAt < FINISH_CONFIRM_TIMEOUT do
            if wonByLocal then
                confirmed = true
                confirmSource = "playerWonEvent"
                break
            end
            local nowCoins = currentCoins()
            local winner = currentWinner()
            if (coinsBefore and nowCoins and nowCoins > coinsBefore)
                or winner == LocalPlayer.Name
                or winner == tostring(LocalPlayer.UserId) then
                confirmed = true
                confirmSource = "coins/winner"
                break
            end
            if getTowerCreatedAt() ~= runCreatedAt then
                roundChanged = true
                local finalCoins = currentCoins()
                winner = currentWinner()
                if (coinsBefore and finalCoins and finalCoins > coinsBefore)
                    or winner == LocalPlayer.Name
                    or winner == tostring(LocalPlayer.UserId) then
                    confirmed = true
                    confirmSource = "next round"
                end
                break
            end
            task.wait(0.05)
        end
        if confirmed then
            state.finishWinCreatedAt = runCreatedAt
            if confirmSource == "playerWonEvent" then
                return true, "Finish confirmed - win event received (coins credited at round end)"
            end
            return true, "Finish confirmed - reward credited (" .. confirmSource .. ")"
        end
        if roundChanged then
            return false, "round ended before reward confirmation"
        end
        return false, "finish zone entered - win not confirmed"
    end)
    if winConnection then winConnection:Disconnect() end
    state.finishing = false
    if not ok then return false, tostring(done) end
    return done, message
end

local function teleportToIndex(index)
    index = tonumber(index)
    if not index then return false, "invalid section" end
    if index == 1 then
        return teleportToSpot(findSpawnSpot())
    end
    local section = resolveSectionByIndex(index)
    if not section then return false, "section not in this tower" end
    if isFinishIndex(index) then
        return runToFinish()
    end
    local spot = findSectionSpot(section)
    if not spot then return false, "no platform found in section" end
    return teleportToSpot(spot)
end

local function buildSectionOptions()
    local labels = { "Lobby (Spawn)" }
    local byLabel = { ["Lobby (Spawn)"] = 1 }
    local sections = getSections()
    if sections then
        local entries = {}
        for _, s in ipairs(sections:GetChildren()) do
            local finish = isFinishIndex(getSectionIndex(s) or -1) or s.Name == "finish"
            local index = getSectionIndex(s)
            if not index and finish then index = getSectionCount() end
            if index and index >= 2 then
                entries[#entries + 1] = { index = index, name = s.Name, finish = finish }
            end
        end
        table.sort(entries, function(a, b) return a.index < b.index end)
        for _, entry in ipairs(entries) do
            local label
            if entry.finish then
                label = string.format("%d. Finish (Exit)", entry.index)
            else
                label = string.format("%d. %s", entry.index, entry.name)
            end
            labels[#labels + 1] = label
            byLabel[label] = entry.index
        end
    end
    return labels, byLabel
end

local function computeTowerSignature()
    local parts = {}
    local sections = getSections()
    if sections then
        for _, s in ipairs(sections:GetChildren()) do
            local index = getSectionIndex(s)
            if index then
                parts[#parts + 1] = tostring(index) .. "=" .. s.Name
            end
        end
    end
    table.sort(parts)
    return table.concat(parts, ",")
end

local function refreshSectionOptions(notify)
    local labels, byLabel = buildSectionOptions()
    sectionLabels = labels
    sectionIndexByLabel = byLabel
    local matchedLabel = nil
    for label, index in pairs(byLabel) do
        if index == selectedSectionIndex then
            matchedLabel = label
            break
        end
    end
    if matchedLabel then
        selectedSectionLabel = matchedLabel
    else
        selectedSectionIndex = 1
        selectedSectionLabel = labels[1]
    end
    if UI.sectionDropdown then
        pcall(function() UI.sectionDropdown:Refresh(labels) end)
        if selectedSectionLabel then
            pcall(function() UI.sectionDropdown:Set(selectedSectionLabel, true) end)
        end
    end
    if UI.towerText then
        local desc = {}
        for _, label in ipairs(labels) do
            local index = byLabel[label]
            if index and index >= 2 then
                desc[#desc + 1] = label
            end
        end
        local text = "Current tower: " .. (#desc > 0 and table.concat(desc, " | ") or "tower not found")
        pcall(function() UI.towerText:Set(text) end)
    end
    if notify and UI.window then
        UI.window:Notify({ title = "Tower of Hell Toolkit", content = "Section list refreshed" })
    end
end

installGuard()
setKillbrickImmunity(true)

local Rayfield = (function()
-- 0xKun1 UI v1.0.0 — self-contained fork of Rayfield Gen2 v1.3.2 (9cfdd0aa)
-- Based on Rayfield Gen2, Copyright (c) 2026 Corridon Capital
-- Original: https://github.com/SiriusSoftwareLtd/rayfield-gen2
-- Modified by 0xKun1: bundled offline, telemetry removed, custom chrome, squared corners, JetBrains Mono default font.
-- Not affiliated with or endorsed by the original authors.
--
-- This Source Code Form is subject to the terms of the Mozilla Public
-- License, v. 2.0. If a copy of the MPL was not distributed with this
-- file, You can obtain one at https://mozilla.org/MPL/2.0/.
--
-- Embedded JetBrains Mono Latin subset (Regular, Medium, SemiBold, Bold) is redistributed under the SIL Open Font License 1.1:
-- Copyright 2020 The JetBrains Mono Project Authors (https://github.com/JetBrains/JetBrainsMono)
--
-- This Font Software is licensed under the SIL Open Font License, Version 1.1.
-- This license is copied below, and is also available with a FAQ at:
-- https://openfontlicense.org
--
--
-- -----------------------------------------------------------
-- SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007
-- -----------------------------------------------------------
--
-- PREAMBLE
-- The goals of the Open Font License (OFL) are to stimulate worldwide
-- development of collaborative font projects, to support the font creation
-- efforts of academic and linguistic communities, and to provide a free and
-- open framework in which fonts may be shared and improved in partnership
-- with others.
--
-- The OFL allows the licensed fonts to be used, studied, modified and
-- redistributed freely as long as they are not sold by themselves. The
-- fonts, including any derivative works, can be bundled, embedded, 
-- redistributed and/or sold with any software provided that any reserved
-- names are not used by derivative works. The fonts and derivatives,
-- however, cannot be released under any other type of license. The
-- requirement for fonts to remain under this license does not apply
-- to any document created using the fonts or their derivatives.
--
-- DEFINITIONS
-- "Font Software" refers to the set of files released by the Copyright
-- Holder(s) under this license and clearly marked as such. This may
-- include source files, build scripts and documentation.
--
-- "Reserved Font Name" refers to any names specified as such after the
-- copyright statement(s).
--
-- "Original Version" refers to the collection of Font Software components as
-- distributed by the Copyright Holder(s).
--
-- "Modified Version" refers to any derivative made by adding to, deleting,
-- or substituting -- in part or in whole -- any of the components of the
-- Original Version, by changing formats or by porting the Font Software to a
-- new environment.
--
-- "Author" refers to any designer, engineer, programmer, technical
-- writer or other person who contributed to the Font Software.
--
-- PERMISSION & CONDITIONS
-- Permission is hereby granted, free of charge, to any person obtaining
-- a copy of the Font Software, to use, study, copy, merge, embed, modify,
-- redistribute, and sell modified and unmodified copies of the Font
-- Software, subject to the following conditions:
--
-- 1) Neither the Font Software nor any of its individual components,
-- in Original or Modified Versions, may be sold by itself.
--
-- 2) Original or Modified Versions of the Font Software may be bundled,
-- redistributed and/or sold with any software, provided that each copy
-- contains the above copyright notice and this license. These can be
-- included either as stand-alone text files, human-readable headers or
-- in the appropriate machine-readable metadata fields within text or
-- binary files as long as those fields can be easily viewed by the user.
--
-- 3) No Modified Version of the Font Software may use the Reserved Font
-- Name(s) unless explicit written permission is granted by the corresponding
-- Copyright Holder. This restriction only applies to the primary font name as
-- presented to the users.
--
-- 4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
-- Software shall not be used to promote, endorse or advertise any
-- Modified Version, except to acknowledge the contribution(s) of the
-- Copyright Holder(s) and the Author(s) or with their explicit written
-- permission.
--
-- 5) The Font Software, modified or unmodified, in part or in whole,
-- must be distributed entirely under this license, and must not be
-- distributed under any other license. The requirement for fonts to
-- remain under this license does not apply to any document created
-- using the Font Software.
--
-- TERMINATION
-- This license becomes null and void if any of the above conditions are
-- not met.
--
-- DISCLAIMER
-- THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
-- EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
-- MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
-- OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL THE
-- COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
-- INCLUDING ANY GENERAL, SPECIAL, INDIRECT, INCIDENTAL, OR CONSEQUENTIAL
-- DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
-- FROM, OUT OF THE USE OR INABILITY TO USE THE FONT SOFTWARE OR FROM
-- OTHER DEALINGS IN THE FONT SOFTWARE.
--
-- JetBrains Mono is embedded so the GUI never needs to download a font.
local __kun1FontAlphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local __kun1FontLookup = {}
for __kun1Index = 1, #__kun1FontAlphabet do __kun1FontLookup[string.byte(__kun1FontAlphabet, __kun1Index)] = __kun1Index - 1 end
__kun1FontLookup[string.byte('=')] = -1
local __kun1FontData = {
	Regular = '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dDF0dHSMdLV0znT2dQ51HXUvdUB1ZnV9dZ11tnXFddV17HYCdhl2KHY8dkx2cHaGdqR2unb5dyN3QHddd4J3xXgheEF4e3i2eM946HkJeTZ5dXnNeel58nn7egR6DXoWeh96KHoxejp6OgAAAAEAAAACThSDfX8rXw889QAPA+gAAAAA4Aq36gAAAADi2mOh+Tn+cAL9BI0AAAAGAAIAAAAAAAACWABaAlgAMgJYADICWAAyAlgAMgJYADICWAAyAlgAMgJYADICWAAeAlgAXQJYAFwCWABcAlgAXAJYAAoCWABkAlgAZAJYAGQCWABkAlgAZAJYAF8CWABYAlgAXQJYAGkCWABpAlgAaQJYAGkCWABpAlgALQJYAFwCWACCAlgASAJYAFoCWABaAlgAWAJYAFgCWABYAlgAWAJYAFgCWAAjAlgAWAJYAFwCWABaAlgAUAJYAF0CWABIAlgAXAJYADcCWABaAlgAWgJYAFoCWABaAlgAWgJYADICWAAUAlgAKAJYACMCWAAjAlgAVQJYABkCWABdAlgAWAJYAEMCWABDAlgAQwJYAEMCWABDAlgAQwJYAEMCWAAfAlgAXAJYAFgCWABYAlgAVwJYAEYCWABUAlgAVAJYAFQCWABUAlgAVAJYADcCWABYAlgAXAJYAFUCWABVAlgAVQJYAFUCWABVAlgAVQJYAFUCWABVAlgAVQJYAGECWAAeAlgAPAJYAFwCWABcAlgAVAJYAFQCWABUAlgAVAJYAFQCWAAjAlgAVAJYAFwCWABXAlgAVwJYAHACWABVAlgAXAJYAC8CWABaAlgAWgJYAFoCWABaAlgAWgJYADYCWAAfAlgAMgJYADYCWAA2AlgANgJYAFoCWABcAlgAQQJYACMCWAAyAlgAWgJYAFoCWP/7AlgAPAJYACICWABkAlgAQQJYAEYCWAA2AlgANgJYADYCWABaAlgAWgJYAFoCWABaAlgAWgJYACMCWAA3AlgAQQJYAK8CWAC5AlgAXQJYAFACWABaAlgATAJYAEYCWABGAlgASwJYAEACWABSAlgAQgJYAEACWABQAlgAWAJYAFUCWABJAlgAQgJYAFUCWACJAlgAlgJYAJMCWACLAlgAjwJYAI0CWACGAlgAlAJYAIcCWACLAlgAiQJYAJYCWACTAlgAiwJYAI8CWACNAlgAhgJYAJQCWACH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AAAAAAAAAZgAAAGaAaABpAAAAAAAAAAAAa4B4gAAAAAA5QE0AWEBQAHPAeEBvwFiAU4BTwE6AdUBMAFJAS8BQwExATIB2wHZAdoBNgG+AAEACgALAA0ADwAUABUAFgAXABwAHQAeAB8AIAAiACkAKwAsAC0ALwAwADUANgA3ADgAOgFSAUQBUwHfAU0CIQA+AEYARwBJAEsAUABRAFIAUwBaAFwAXQBeAF8AYQBoAGoAawBsAG4AbwB0AHUAdgB3AHoBUAHHAVEB3gDmATUBzQHQAc4B0QHIAcECIAHCAJIBXAHdAcMCIwHEAdwA0wDUAiIB4AHAATgCJADSAJMBXQC7ALoAvAE3AAYAAgAEAAgABQAHAAkADAATABAAEQASABsAGAAZABoADgAhACYAIwAkACgAJQHXACcANAAxADIAMwA5ACoAbQBCAD8AQABEAEEAQwBFAEgATwBMAE0ATgBZAFUAVgBXAEoAYABlAGIAYwBnAGQB2ABmAHMAcABxAHIAeABpAHkBWAFZAVQBWgFWAVcBVQFbAckBygE5AcUBxgFgAT4BPwFCAUUAuQE7ATwB6gHkAeYB6AHsAe0B6wHlAecB6QH7Af8CBwILAfwCAAIIAgwCAwIFAf0CAQIJAg0B/gICAgoCDgIEAgYB8wH0AfUB8QH2Ae8B8AHyAe6wACwgsABVWEVZICBLuAAOUUuwBlNaWLA0G7AoWWBmIIpVWLACJWG5CAAIAGNjI2IbISGwAFmwAEMjRLIAAQBDYEItsAEssCBgZi2wAiwjISMhLbADLCBkswMUFQBCQ7ATQyBgYEKxAhRDQrElA0OwAkNUeCCwDCOwAkNDYWSwBFB4sgICAkNgQrAhZRwhsAJDQ7IOFQFCHCCwAkMjQrITARNDYEIjsABQWGVZshYBAkNgQi2wBCywAyuwFUNYIyEjIbAWQ0MjsABQWGVZGyBkILDAULAEJlqyKAENQ0VjRbAGRVghsAMlWVJbWCEjIRuKWCCwUFBYIbBAWRsgsDhQWCGwOFlZILEBDUNFY0VhZLAoUFghsQENQ0VjRSCwMFBYIbAwWRsgsMBQWCBmIIqKYSCwClBYYBsgsCBQWCGwCmAbILA2UFghsDZgG2BZWVkbsAIlsAxDY7AAUliwAEuwClBYIbAMQxtLsB5QWCGwHkthuBAAY7AMQ2O4BQBiWVlkYVmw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AAEECQAAALwAAAADAAEECQABABwAvAADAAEECQACAA4A2AADAAEECQADADwA5gADAAEECQAEACwBIgADAAEECQAFAFQBTgADAAEECQAGACoBogADAAEECQAHAGIBzAADAAEECQAIABICLgADAAEECQAJAEoCQAADAAEECQALADICigADAAEECQAMADICigADAAEECQANASICvAADAAEECQAOADYD3gADAAEECQEAACgEFAADAAEECQEBACYEPAADAAEECQECAC4EYgADAAEECQEDABgEkABDAG8AcAB5AHIAaQBnAGgAdAAgADIAMAAyADAAIABUAGgAZQAgAEoAZQB0AEIAcgBhAGkAbgBzACAATQBvAG4AbwAgAFAAcgBvAGoAZQBjAHQAIABBAHUAdABoAG8AcgBzACAAKABoAHQAdABwAHMAOgAvAC8AZwBpAHQAaAB1AGIALgBjAG8AbQAvAEoAZQB0AEIAcgBhAGkAbgBzAC8ASgBlAHQAQgByAGEAaQBuAHMATQBvAG4AbwApAEoAZQB0AEIAcgBhAGkAbgBzACAATQBvAG4AbwBSAGUAZwB1AGwAYQByADIALgAzADAANQA7AEoAQgA7AEoAZQB0AEIAcgBhAGkAbgBzAE0AbwBuAG8ALQBSAGUAZwB1AGwAYQByAEoAZQB0AEIAcgBhAGkAbgBzACAATQBvAG4AbwAgAFIAZQBnAHUAbABhAHIAVgBlAHIAcwBpAG8AbgAgADIALgAzADAANQA7ACAAdAB0AGYAYQB1AHQAbwBoAGkAbgB0ACAAKAB2ADEALgA4AC4ANAAuADcALQA1AGQANQBiACkASgBlAHQAQgByAGEAaQBuAHMATQBvAG4AbwAtAFIAZQBnAHUAbABhAHIASgBlAHQAQgByAGEAaQBuAHMAIABNAG8AbgBvACAAaQBzACAAYQAgAHQAcgBhAGQAZQBtAGEAcgBrACAAbwBmACAASgBlAHQAQgByAGEAaQBuAHMAIABzAC4AcgAuAG8ALgBKAGUAdABCAHIAYQBpAG4AcwBQAGgAaQBsAGkAcABwACAATgB1AHIAdQBsAGwAaQBuACwAIABLAG8AbgBzAHQAYQBuAHQAaQBuACAAQgB1AGwAZQBuAGsAbwB2AGgAdAB0AHAAcwA6AC8ALwB3AHcAdwAuAGoAZQB0AGIAcgBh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AAQACgAYACYANgABATQAAQACAVEBUQAAAAEBNAABAAIBNAFRAAAAAQIpAAEAAQFRAAEAAAAWAAAAAQACATQBUQABAAAAFgABAAQAAgIpAikAAQAAAAEAAAAWAAEAAAABAAgAAgAKAAICKQEKAAEAAgE0AVEABgAAAAEACAABAIoAAwAMACIATAABAAQAAQIpAAEAAgFJAUkAAQAAABgAAgAGABgAAwIpAikCKQABAAAAAQAAABgAAgIpAikAAQABAUkAAQAAABkAAwAIDJoAGAABAVAAAQADATQBSQFJAAAAAAABAAMBNAFJAUkAAQAAABgAAQAAAAEACAACAAwAAwIpAPMCKQABAAMBNAFJAVAABgAAAAEACAABInIAAgAKABwAAQAEAAECKQABAAAAAQAAABsABAAKQvwo2gAWAAEB2QABAAEBMQAAAAAAAQABATEAAQAAABsAAQAAAAEACAACIioAAgF3AikABgAAAAEACAABAFAAAgAKABwAAQAEAAECKQABAAAAAQAAAB0AAwAIQawAFAABAb4AAQABAU0AAAAAAAEAAQFNAAEAAAAdAAEAAAABAAgAAgAKAAIBYwIpAAEAAgFNAb4ABgAAAAEACAABAWAAAQAIAAQACkO8ABYAJAABAUAAAQABAUAAAAABAikAAQAAAAEAAAAfAAAAAQABAUAAAQAAACAAAQAAAAEACAABAR7/2wAGAAAAAQAIAAEBEAABAAgABQAMABoAKAA4AEgAAQFAAAEAAgFAAUAAAAAAAAEAAwFAAUABQAAAAAICKQIpAAEAAAABAAAAIgABAikAAQABAUAAAQAAACMAAAABAAIBQAFAAAEAAAAjAAEAAAABAAgAAQCo/9wABgAAAAEACAABAJoAAQAIAAYADgAeAC4AQABSAGQAAQFAAAEAAwFAAUABQAAAAAAAAQAEAUABQAFAAUAAAAADAikCKQIpAAEAAAABAAAAJQACAikCKQABAAEBQAABAAAAJgABAikAAQACAUABQAABAAAAJgAAAAEAAwFAAUABQAABAAAAJgABAAAAAQAIAAEAFP/dAAEAAAABAAgAAQAGAOkAAQABAUAABgAAAAEACAABAFwAAgAKABwAAQAEAAECKQABAAAAAQAAACgAAwAIABQAIAABAccAAQABAVEAAAAAAAEAAgHHAVEAAAAAAAEAAQFRAAEAAAAoAAEAAAABAAgAAgAKAAIBaQIpAAEAAgFRAccABgAAAAEACAABAEIAAgAKAB4AAiNgAAYAAAABAAEBxwABAAAAKgABAAQAAQIpAAEAAAABAAAAKgABAAAAAQAIAAIACgACAikA9wABAAIBUgHHAAYAAAABAAgAAQBCAAIACgAcAAEABAABAikAAQAAAAEAAAAsAAIUVgAGAAAAAQABAVMAAQAAACwAAQAAAAEACAACAAoAAgFqAikAAQACAVMBxwAGAAAAAQAIAAEAigACAAoAZgAIABIwtgAeACoANgBCDMIATgABAVIAAQABAdsAAAAAAAEAAgHbAdUAAAAAAAEAAgHbAToAAAAAAAEAAgHbAc8AAAAAAAEAAgHbAUMAAAAAAAEAAQHbAAEAAAAuAAEABAABAikAAQAAAAEAAAAuAAEAAAABAAgAAgAKAAICKQD4AAEAAgFSAdsABgAAAAEACAABAFAAAgAKACwAAwAIIhYAFAABAVAAAQABAccAAAAAAAEAAQHHAAEAAAAwAAEABAABAikAAQAAAAEAAAAwAAEAAAABAAgAAgAKAAICKQD1AAEAAgFQAccABgAAAAIACgAgAAMAAgmWAHoAAUHIAAEAegABAAAAMgADAAEAZAABAF4AAkGyAGQAAQAAADIAAQAAAAEACAACAGQAAgEqAikABgAAAAIACgAgAAMAAglOADIAAQAsAAEAMgABAAAANAADAAEAHAABQWoAAgAWABwAAQAAADQAAQABAUQAAQAEAOUBLwE4ATkAAQAAAAEACAACAAoAAgIpASkAAQACAUMBRAAGAAAAAQAIAAFBIAABAAgABQNCOsYADAAYACYAAAABAAIBQwHZAAAAAQIpAAEAAAABAAAANgAAAAEAAQFDAAEAAAA3AAEAAAABAAgAAUDc/+MABgAAAAEACAABQM4AAQAIAAUADAAaACgAOABIAAEBQwABAAIBQwFDAAAAAAABAAMBQwFDAUMAAAACAikCKQABAAAAAQAAADkAAQIpAAEAAQFDAAEAAAA6AAAAAQACAUMBQwABAAAAOgABAAAAAQAIAAFAZv/lAAEAAAABAAgAAUBYAOYABgAAAAEACAABJ0QAAgAKAC4ABAAKGHY9tgAWAAEBQwABAAEB2QAAAAAAAQABAdkAAQAAADwAAQAEAAECKQABAAAAAQAAADwAAQAAAAEACAACJvwAAgIpASMABgAAAAEACAABJuoAAgAKAEQABQAMJoImoAAaACoAAQFDAAEAAgFDAdkAAAABAikAAQABAdkAAQAAAD4AAAABAAIBQwHZAAEAAAA+AAEABAACAikCKQABAAAAAQAAAD4AAQAAAAEACAACJooAAgIpAScABgAAAAEACAABJngAAgAKADAAAwAIFrIAFgABAUMAAQACAdkB2QAAAAAAAQACAdkB2QABAAAAQAACAAYAFgACAikCKQABAAAAAQAAAEAAAQIpAAEAAQHZAAEAAABBAAEAAAABAAgAAiYaAAICKQEkAAYAAAABAAgAAQGOAAIACgAcAAEABAABAikAAQAAAAEAAABDAAYADgAaN0YAJgAyAD4AAQFDAAEAAQE6AAAAAQE6AAEAAQE6AAAAAAABAAIBOgFDAAAAAAABAAIBOgEvAAAAAAABAAEBOgABAAAAQwABAAAAAQAIAAIBHgACASECKQAGAAAAAQAIAAEBDAACAAoAMAACAAYAFgACAikCKQABAAAAAQAAAEUAAQIpAAEAAQE6AAEAAABGAAYADgEAAQ4AHAAqADgAAQFDAAEAAgE6AToAAAAAAAEAAwE6AToBQwAAAAAAAQADAToBOgEvAAAAAAABAAIBOgE6AAEAAABFAAEAAAABAAgAAgCMAAIBIgIpAAYAAAABAAgAAQB6AAIACgBWAAYADgAaACY3ngAyAD4AAQE6AAEAAQFDAAAAAQFDAAEAAQFDAAAAAQEvAAEAAQFDAAAAAAABAAIBQwE6AAAAAAABAAEBQwABAAAASAABAAQAAQIpAAEAAAABAAAASAABAAAAAQAIAAIACgACAikBFAABAAIBOgFDAAYAAAABAAgAAQB8AAEACAAFAAwAGgAoADgASAABAToAAQACAToBOgAAAAAAAQADAToBOgE6AAAAAgIpAikAAQAAAAEAAABKAAECKQABAAEBOgABAAAASwAAAAEAAgE6AToAAQAAAEsAAQAAAAEACAABABT/2AABAAAAAQAIAAEABgDvAAEAAQE6AAYAAAABAAgAAQDoAAEACAAGAA4AGjPYACYAMgBAAAEB1QABAAEB1QAAAAEBMQABAAEB1QAAAAAAAQACAdUBMQAAAAECKQABAAAAAQAAAE0AAAABAAEB1QABAAAATgABAAAAAQAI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AAAAcQABAikAAQABAdsAAQAAAHIAAAABAAIB2wHbAAEAAAByAAEAAAABAAgAASSs/80ABgAAAAEACAABJ3wAAgAKAFAABAAKABgAJgA2AAEB2wABAAIB2wHeAAAAAAABAAMB2wHeAd4AAAABAikAAQABAd4AAQAAAHQAAAABAAIB2wHeAAEAAAB0AAEABAACAikCKQABAAAAAQAAAHQAAQAAAAEACAACJxAAAgIpAakABgAAAAEACAABHaAAAwAMACAANAABAAQAAQIpAAEAAQHaAAEAAAB2AAEABAACAikCKQABAAAAAQAAAHYABAAKHcYlSgAYAAEB2wABAAIB2QHaAAAAAAABAAIB2QHaAAEAAAB2AAEAAAABAAgAAh08AAMCKQGiAikABgAAAAEACAABAG4AAwAMACAANAABAAQAAQIpAAEAAQHaAAEAAAB4AAEABAACAikCKQABAAAAAQAAAHgAAwAIJXQAFgABAdsAAQACAUkB2gAAAAAAAQACAUkB2gABAAAAeAABAAAAAQAIAAIADAADAikBjgIpAAEAAwFJAdoB2wAGAAAAAQAIAAEBfAACAAoASAADAAgAGgAsAAMCKQIpAikAAQAAAAEAAAB6AAICKQIpAAEAAQHHAAEAAAB7AAECKQABAAIBxwHHAAEAAAB7AAMACAAYACgAAQHbAAEAAwHHAccBxwAAAAAAAQAEAccBxwHHAccAAAAAAAEAAwHHAccBxwABAAAAegABAAAAAQAIAAIA8gACAZcCKQAGAAAAAQAIAAEA4AACAAoAMAACAAYAFgACAikCKQABAAAAAQAAAH0AAQIpAAEAAQHHAAEAAAB+AAQACgB2ABgAJgABAdsAAQACAccBxwAAAAAAAQADAccBxwHaAAAAAAABAAIBxwHHAAEAAAB9AAEAAAABAAgAAgByAAIBlgIpAAYAAAABAAgAAQBgAAIACgAcAAEABAABAikAAQAAAAEAAACAAAQAdAAKABgAJAAAAAEAAwHHAccBxwAAAAAAAQACAccB2gAAAAAAAQABAccAAQAAAIAAAQAAAAEACAACAAoAAgGVAikAAQACAccB2wAGAAAAAQAIAAERpgACAAoAOgAEAAoAFhIwACIAAQFJAAEAAQHHAAAAAQHbAAEAAQHHAAAAAAABAAEBxwABAAAAggABAAQAAQIpAAEAAAABAAAAggABAAAAAQAIAAIRUgACAikA6wAGAAAAAQAIAAEeTgACAAoAMAADAAgblgAWAAEBSQABAAIB2gHaAAAAAAABAAIB2gHaAAEAAACEAAIABgAWAAICKQIpAAEAAAABAAAAhAABAikAAQABAdoAAQAAAIUAAQAAAAEACAACHfAAAgIpAO0ABgAAAAEACAABHd4AAgAKAEQABRHcAAwivAAaACoAAQFJAAEAAgFJAdoAAAABAikAAQABAdoAAQAAAIcAAAABAAIBSQHaAAEAAACHAAEABAACAikCKQABAAAAAQAAAIcAAQAAAAEACAACHX4AAgIpAOoABgAAAAEACAABHWwAAgAKADQABwb6ABAHEg60KvooOgAcAAEBSQABAAEB2gAAAAAAAQABAdoAAQAAAIkAAQAEAAECKQABAAAAAQAAAIkAAQAAAAEACAACHR4AAgIpAOwABgAAAAEACAABHSIAAQAIAAkGtCqcBt4AFAaoKpAAIAAsADoAAAABAAIB2gFJAAAAAQHbAAEAAQHaAAAAAQIpAAEAAAABAAAAiwAAAAEAAQHaAAEAAACMAAEAAAABAAgAARzK/60ABgAAAAEACAABHLwAAQAIAAUADBnwABoAKgA6AAEB2gABAAIB2gHaAAAAAgIpAikAAQAAAAEAAACOAAECKQABAAEB2gABAAAAjwAAAAEAAgHaAdoAAQAAAI8AAQAAAAEACAABHGL/sAAGAAAAAQAIAAEa1AACAAoAHAABAAQAAQIpAAEAAAABAAAAkQAFAAwtKBSIAXQAGAABAdoAAQABAdkAAAAAAAEAAQHZAAEAAACRAAEAAAABAAgAAhqKAAIBhQIpAAYAAAABAAgAAQhKAAIACgAcAAEABAABAikAAQAAAAEAAACTAAMACCxyABQAAQHaAAEAAQExAAAAAAABAAEBMQABAAAAkwABAAAAAQAIAAIIBAACAYQCKQAGAAAAAQAIAAEAogACAAoAHAABAAQAAQIpAAEAAAABAAAAlQAIABIAHgAqADYAQgBOAFoAZgABAdoAAQABAVMAAAABAdUAAQABAVMAAAABAToAAQABAVMAAAABAc8AAQABAVMAAAABAUMAAQABAVMAAAABAdkAAQABAVMAAAAAAAEAAgFTAVMAAAAAAAEAAQFTAAEAAACVAAEAAAABAAgAAgAKAAIBgwIpAAEAAgFTAdoABgAAAAEACAABHaoAAgAKABwAAQAEAAECKQABAAAAAQAAAJcABgAOABoAJgUEK8IAMgAAAAEAAgHZAdsAAAAAAAEAAgHZAccAAAABAdsAAQABAdkAAAAAAAEAAQHZAAEAAACXAAEAAAABAAgAAh1GAAIBngIpAAYAAAABAAgAAR00AAIACgAcAAEABAABAikAAQAAAAEAAACZAAQACgAYACYANgAAAAEAAwHbAdkB2QAAAAEB2wABAAIB2wHZAAAAAQIpAAEAAQHZAAEAAACZAAAAAQACAdsB2QABAAAAmQABAAAAAQAIAAIcygACAacCKQAGAAAAAQAIAAEcuAACAAoAMAACAAYAFgACAikCKQABAAAAAQAAAJsAAQIpAAEAAQHZAAEAAACcAAUEdgRmBIQEkgAMAAAAAQACAdkB2QABAAAAmwABAAAAAQAIAAIcZAACAaACKQAGAAAAAQAIAAEAYAADAAwAIAA0AAEABAABAikAAQABAdoAAQAAAJ4AAQAEAAICKQIpAAEAAAABAAAAngADCiIKMAAIAAAAAQACAccB2gABAAAAngABAAAAAQAIAAIADAADAikBmAIpAAEAAwHHAdoB2wAGAAAAAQAIAAEAdgACAAoAUAAEAAoAGAAmADYAAQFNAAEAAgHHAU0AAAAAAAEAAwHHAU0BTQAAAAICKQIpAAEAAAABAAAAoAAAAAEAAgHHAU0AAQAAAKEAAQAEAAECKQABAAEBTQABAAAAoAABAAAAAQAIAAIACgACASsCKQABAAIBTQHHAAYAAAABAAgAAQHyAAIACgAyAAYADgLGArYERCmEABoAAQE0AAEAAQHZAAAAAAABAAEB2QABAAAAowABAAQAAQIpAAEAAAABAAAAowABAAAAAQAIAAIBpgACAikBCwAGAAAAAQAIAAEAeAABAAgABgAOABoAKChiADgARgABATQAAQABATQAAAACATYBTgABAAEBNAAAAAMB2wE2AU4AAQABATQAAAABAikAAQAAAAEAAAClAAAAAQABATQAAQAAAKYAAQAAAAEACAABABT/1QABAAAAAQAIAAEABgD1AAEAAQE0AAYAAAABAAgAAQEOAAIACgBGAAUADAJKABoCaAAsAAEBNAABAAIB2QHZAAAAAwHbATYBTgABAAIB2QHZAAAAAAABAAIB2QHZAAEAAACoAAIABgAWAAICKQIpAAEAAAABAAAAqAABAikAAQABAdkAAQAAAKkAAQAAAAEACAACAJoAAgIpAQwABgAAAAEACAABAIgAAgAKAB4AAQAEAAECKQABAAEB2QABAAAAqwAFAAwAGgAqADgASAABAdkAAQACATQB2QAAAAIBNgFOAAEAAgE0AdkAAAAAAAEAAwE0AdkB2QAAAAICKQIpAAEAAAABAAAAqwAAAAEAAgE0AdkAAQAAAKwAAQAAAAEACAACAAoAAgIpAXkAAQACATQB2QAGAAAAAQAIAAEVHAACAAoAegAJABQAIAAsB84AOABIAFYkFABiAAEBUgABAAEB2gAAAAEB2QABAAEB2gAAAAEB2gABAAEB2gAAAAMB2wE2AU4AAQABAdoAAAACATYBTgABAAEB2gAAAAAAAQACAdoB2QAAAAAAAQABAdoAAQAAAK4AAQAEAAECKQABAAAAAQAAAK4AAQAAAAEACAACFIgAAgIpAX0ABgAAAAEACAABEIAAAQAIAAcBngAQACAm3g4+AC4APAADAdsBNgFOAAEAAQHZAAAAAgE2AU4AAQABAdkAAAABAikAAQAAAAEAAACwAAAAAQABAdkAAQAAALEAAQAAAAEACAABECb/oQAGAAAAAQAIAAEQGAABAAgACAASACAAMAA+AEwAWgBqAHoAAQHZAAEAAgHZAdkAAAACATYBTgABAAIB2QHZAAAAAQHbAAEAAgHZAdkAAAAAAAEAAwHZAdkB2QAAAAAAAQADAdkB2QHaAAAAAgIpAikAAQAAAAEAAACzAAECKQABAAEB2QABAAAAtAAAAAEAAgHZAdkAAQAAALQAAQAAAAEACAABD37/ogAGAAAAAQAIAAEE1gACAAoAHgABAAQAAQIpAAEAAQHZAAEAAAC2AAUADAAaBGQAKgA6AAEB2QABAAIBMQHZAAAAAgE2AU4AAQACATEB2QAAAAICKQIpAAEAAAABAAAAtgAAAAEAAgExAdkAAQAAALcAAQAAAAEACAACBGYAAgIpAXgABgAAAAEACAABBFQAAgAKADoABAAKABYlSgAiAAEB2QABAAEB2QAAAAEBMQABAAEB2QAAAAAAAQABAdkAAQAAALkAAQAEAAECKQABAAAAAQAAALkAAQAAAAEACAACBAAAAgIpAQQABgAAAAEACAABAFAAAgAKACwAAwAIIXYAFAABATEAAQABAdoAAAAAAAEAAQHaAAEAAAC7AAEABAABAikAAQAAAAEAAAC7AAEAAAABAAgAAgAKAAICKQEFAAEAAgExAdoABgAAAAEACAABAFIAAgAKAC4ABAAKFPIVCgAWAAEBMQABAAEB2wAAAAAAAQABAdsAAQAAAL0AAQAEAAECKQABAAAAAQAAAL0AAQAAAAEACAACAAoAAgIpAQYAAQACATEB2wAGAAAAAQAIAAEBtAABAAgABQAMI8oJqAAYACYAAQExAAEAAQExAAAAAQIpAAEAAAABAAAAvwAAAAEAAQExAAEAAADAAAEAAAABAAgAAQFw/84ABgAAAAEACAABANgAAQAIAAQACgAWACIAMAABATIAAQABATIAAAAAAAEAAgEyATIAAAABAikAAQAAAAEAAADCAAAAAQABATIAAQAAAMMAAQAAAAEACAABAIr/1QAGAAAAAQAIAAEAfAABAAgABQAMABoAKAA4AEgAAQEyAAEAAgEyATIAAAAAAAEAAwEyATIBMgAAAAICKQIpAAEAAAABAAAAxQABAikAAQABATIAAQAAAMYAAAABAAIBMgEyAAEAAADGAAEAAAABAAgAAQAU/9YAAQAAAAEACAABAAYA9wABAAEBMgAGAAAAAQAIAAEAfAABAAgABQAMABoAKAA4AEgAAQExAAEAAgExATEAAAAAAAEAAwExATEBMQAAAAICKQIpAAEAAAABAAAAyAABAikAAQABATEAAQAAAMkAAAABAAIBMQExAAEAAADJAAEAAAABAAgAAQAU/88AAQAAAAEACAABAAYA+AABAAEBMQAGAAAAAQAIAAEIGgACAAoAOgAEAAogtAAWACIAAQExAAEAAQE2AAAAAAABAAIBNgHaAAAAAAABAAEBNgABAAAAywABAAQAAQIpAAEAAAABAAAAywABAAAAAQAIAAIHxgACAikBAgAGAAAAAQAIAAEAfAADAAwAQABUAAMACAAWACQAAQExAAEAAgE2AdoAAAAAAAEAAwE2AdoB2gAAAAAAAQACATYB2gABAAAAzQABAAQAAQIpAAEAAQHaAAEAAADNAAEABAACAikCKQABAAAAAQAAAM0AAQAAAAEACAACAAwAAwIpAikBAwABAAMBMQE2AdoABgAAAAEACAABAHYAAgAKAFAABAAKABgAJgA2AAEBMQABAAIBMQHZAAAAAAABAAMBMQHZAdkAAAABAikAAQABAdkAAQAAAM8AAAABAAIBMQHZAAEAAADPAAEABAACAikCKQABAAAAAQAAAM8AAQAAAAEACAACAAoAAgIpAQEAAQACATEB2QAGAAAAAQAIAAEBegACAAoAbAAFAAwAHAAsAD4AUAABAccAAQADAccBxwHaAAAAAAABAAQBxwHHAdoB2gAAAAICKQIpAAEAAQHaAAEAAADRAAECKQABAAIBxwHaAAEAAADRAAAAAQADAccBxwHaAAEAAADRAAEABAADAikCKQIpAAEAAAABAAAA0QABAAAAAQAIAAIA8AACAikBbQAGAAAAAQAIAAEA3gACAAoAYAAFAAwAGgAoADYARgABAccAAQACAccB2gAAAAEB2wABAAIBxwHaAAAAAAABAAMBxwHaAdoAAAABAikAAQABAdoAAQAAANMAAAABAAIBxwHaAAEAAADTAAEABAACAikCKQABAAAAAQAAANMAAQAAAAEACAACAGIAAgIpAW8ABgAAAAEACAABAFAAAgAKACwAAwAIHE4AFAABAccAAQABAdoAAAAAAAEAAQHaAAEAAADVAAEABAABAikAAQAAAAEAAADVAAEAAAABAAgAAgAKAAICKQFyAAEAAgHHAdoABgAAAAEACAABAVIAAgAKAB4AAQAEAAICKQIpAAEAAAABAAAA1wAEAAoAGgAoADgAAQHHAAEAAwHHAUkBSQAAAAAAAQADAccBxwFJAAAAAQIpAAEAAQFJAAEAAADXAAAAAQACAccBSQABAAAA1wABAAAAAQAIAAIA5AACAWwCKQAGAAAAAQAIAAEBNAACAAoAUgAEAAoAGgAoADgAAQHHAAEAAwHHAdkB2QAAAAAAAQADAccBxwHZAAAAAQIpAAEAAQHZAAEAAADZAAAAAQACAccB2QABAAAA2QABAAQAAgIpAikAAQAAAAEAAADZAAEAAAABAAgAAgDGAAICKQFuAAYAAAABAAgAAQBSAAIACgAcAAEABAABAikAAQAAAAEAAADbAAQAChSuDJwAFgABAccAAQABAUkAAAAAAAEAAQFJAAEAAADbAAEAAAABAAgAAgAKAAIBZwIpAAEAAgFJAccABgAAAAEACAABAFIAAgAKAC4ABAAKBVod+gAWAAEBxwABAAEB2QAAAAAAAQABAdkAAQAAAN0AAQAEAAECKQABAAAAAQAAAN0AAQAAAAEACAACAAoAAgIpAXAAAQACAccB2QAGAAAAAQAIAAEAfgABAAgABgAOABoAJgAyAD4ATAABAccAAQABAccAAAAAAAEAAgHHAccAAAABAVIAAQABAccAAAAAAAEAAgHHAVMAAAABAikAAQAAAAEAAADfAAAAAQABAccAAQAAAOAAAQAAAAEACAABABT/pAABAAAAAQAIAAEABgBiAAEAAQHHAAYAAAABAAgAAQGAAAEACAAHABAAHgAwADwTcgBIAFYAAQFSAAEAAgFJAdoAAAAEATQB2wE2AU4AAQABAUkAAAABAUkAAQABAUkAAAABAdsAAQABAUkAAAABAikAAQAAAAEAAADiAAAAAQABAUkAAQAAAOMAAQAAAAEACAABAQz/ngAGAAAAAQAIAAENyAACAAoAMAACAAYAFgACAikCKQABAAAAAQAAAOUAAQIpAAEAAQFJAAEAAADmAAMACAB0ABYAAQHbAAEAAgFJAUkAAAAAAAEAAgFJAUkAAQAAAOUAAQAAAAEACAACDWoAAgGMAikABgAAAAEACAABAI4AAQAIAAYADgAeACwAOgBKAFoAAQFSAAEAAwFJAUkB2gAAAAEBSQABAAIBSQFJAAAAAAABAAMBSQFJAUkAAAACAikCKQABAAAAAQAAAOgAAQIpAAEAAQFJAAEAAADpAAAAAQACAUkBSQABAAAA6QABAAAAAQAIAAEAFP+fAAEAAAABAAgAAQAGAOAAAQABAUkABgAAAAEACAABAMwAAQAIAAQAChnUABYAJAABATYAAQABATYAAAABAikAAQAAAAEAAADrAAAAAQABATYAAQAAAOwAAQAAAAEACAABAIr/2QAGAAAAAQAIAAEAfAABAAgABQAMABoAKAA4AEgAAQE2AAEAAgE2ATYAAAAAAAEAAwE2ATYBNgAAAAICKQIpAAEAAAABAAAA7gABAikAAQABATYAAQAAAO8AAAABAAIBNgE2AAEAAADvAAEAAAABAAgAAQAU/9oAAQAAAAEACAABAAYA8wABAAEBNgAGAAAAAQAIAAEAXgACAAoAHAABAAQAAQIpAAEAAAABAAAA8QAEAAoaOAAWACIAAQE2AAEAAQExAAAAAAABAAIBMQHZAAAAAAABAAEBMQABAAAA8QABAAAAAQAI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AAIACgAeAAEABAABAikAAQABAdoAAQAAARQABAAKBngAGAAoAAEB2gABAAIB2QHaAAAAAgIpAikAAQAAAAEAAAEUAAAAAQACAdkB2gABAAABFQABAAAAAQAIAAIAiAACAikBhgAGAAAAAQAIAAEAdgACAAoAHgABAAQAAgIpAikAAQAAAAEAAAEXAAQACgAYACYANgABAdoAAQACAdoB2QAAAAAAAQADAdoB2QHZAAAAAQIpAAEAAQHZAAEAAAEXAAAAAQACAdoB2QABAAABFwABAAAAAQAIAAIACgACAYkCKQABAAIB2QHaAAYAAAABAAgAAQFaAAIACgAeAAEABAACAikCKQABAAAAAQAAARkABAAKABgAJgA2AAEB2gABAAIB2gFJAAAAAAABAAMB2gFJAUkAAAABAikAAQABAUkAAQAAARkAAAABAAIB2gFJAAEAAAEZAAEAAAABAAgAAgDuAAIBiAIpAAYAAAABAAgAAQDcAAIACgAcAAEABAABAikAAQAAAAEAAAEbAAUADAgqABgAJAAwAAEB2gABAAEBSQAAAAAAAQACAUkB2gAAAAAAAQACAUkB2wAAAAAAAQABAUkAAQAAARsAAQAAAAEACAACAHoAAgGBAikABgAAAAEACAABAGgAAgAKAB4AAQAEAAECKQABAAEB2gABAAABHQAEAAoFMgAYACgAAQHaAAEAAgFJAdoAAAACAikCKQABAAAAAQAAAR0AAAABAAIBSQHaAAEAAAEeAAEAAAABAAgAAgAKAAICKQGCAAEAAgFJAdoAAQAAAAEACAABAAYATwABAAEB2gAGAAAAAQAIAAEFogACAAoAIgAEAGYF3AXoAAoAAAABAAEB3gABAAABIAABAAQAAQIpAAEAAAABAAABIAABAAAAAQAIAAIFZgACAikBqgAGAAAAAQAIAAEFagABAAgABgAOABoFkAWcACYANAABAd4AAQABAd4AAAABAdsAAQABAd4AAAABAikAAQAAAAEAAAEiAAAAAQABAd4AAQAAASMAAQAAAAEACAABBRj/1AAGAAAAAQAIAAEAbgADAAwAIABGAAEABAACAikCKQABAAAAAQAAASUAAwAIBaAAFgABAdsAAQACAd4B2gAAAAAAAQACAd4B2gABAAABJQABAAQAAQIpAAEAAQHaAAEAAAElAAEAAAABAAgAAgAMAAMBqwIpAikAAQADAdoB2wHeAAYAAAABAAgAAQDoAAIACgBUAAUADAAYACQAMAA8AAEBSQABAAEB2wAAAAEB2wABAAEB2wAAAAEB2gABAAEB2wAAAAAAAQACAdsB2wAAAAAAAQABAdsAAQAAAScAAQAEAAECKQABAAAAAQAAAScAAQAAAAEACAACAHoAAgIpAO4ABgAAAAEACAABAGgAAgAKADAAAwAIAKAAFgABAUkAAQACAdsB2wAAAAAAAQACAdsB2wABAAABKQACAAYAFgACAikCKQABAAAAAQAAASkAAQIpAAEAAQHbAAEAAAEqAAEAAAABAAgAAgAKAAICKQDvAAEAAgFJAdsABgAAAAEACAABAIgAAgAKAFAABAAKABgAKAA2AAEB2QABAAIB2wHbAAAAAgE2AU4AAQACAdsB2wAAAAAAAQADAdsB2wHbAAAAAAABAAIB2wHbAAEAAAEsAAIABgAWAAICKQIpAAEAAAABAAABLAABAikAAQABAdsAAQAAAS0AAQAAAAEACAACAAoAAgIpAX8AAQACAdkB2wABAAAAAQAIAAEABgBOAAEAAQHbAAYAAAABAAgAAQB8AAMADAAgADQAAQAEAAECKQABAAEBxwABAAABLwABAAQAAgIpAikAAQAAAAEAAAEvAAMACAAWACQAAQHbAAEAAgFJAccAAAAAAAEAAwFJAccBxwAAAAAAAQACAUkBxwABAAABLwABAAAAAQAIAAIADAADAikBjQIpAAEAAwFJAccB2wAGAAAAAQAIAAEAjgADAAwAIAA0AAEABAACAikCKQABAAAAAQAAATEAAQAEAAECKQABAAEBxwABAAABMQAEAAoAGAAoADYAAQHbAAEAAgHZAccAAAACATYBTgABAAIB2QHHAAAAAAABAAMB2QHHAccAAAAAAAEAAgHZAccAAQAAATEAAQAAAAEACAACAAwAAwGfAikCKQABAAMBxwHZAdsABgAAAAEACAABAHwAAwAMAEAAVAADAAgAFgAkAAEBxwABAAIB2QHaAAAAAAABAAMB2QHaAdoAAAAAAAEAAgHZAdoAAQAAATMAAQAEAAECKQABAAEB2gABAAABMwABAAQAAgIpAikAAQAAAAEAAAEzAAEAAAABAAgAAgAMAAMCKQIpAXEAAQADAccB2QHaAAYAAAABAAgAAQB8AAMADAAgAFQAAQAEAAECKQABAAEB2gABAAABNQADAAgAFgAkAAEBxwABAAIBSQHaAAAAAAABAAMBSQHaAdoAAAAAAAEAAgFJAdoAAQAAATUAAQAEAAICKQIpAAEAAAABAAABNQABAAAAAQAIAAIADAADAikCKQFoAAEAAwFJAccB2gAGAAAAAQAIAAEAhgACAAoATgAEAAoAGAAmADQAAQHbAAEAAgHeAd4AAAAAAAEAAwHeAd4B3gAAAAAAAQADAd4B3gHaAAAAAAABAAIB3gHeAAEAAAE3AAIABgAWAAICKQIpAAEAAAABAAABNwABAikAAQABAd4AAQAAATgAAQAAAAEACAACAAoAAgIpAawAAQACAdsB3gABAAAAAQAIAAEABgBLAAEAAQHeAAYAAAABAAgAAQGsAAIACgBGAAQACgAWACIALgABAUkAAQABAd4AAAAAAAEAAgHeAd4AAAAAAAEAAgHeAdoAAAAAAAEAAQHeAAEAAAE6AAEABAABAikAAQAAAAEAAAE6AAEAAAABAAgAAgFMAAICKQDwAAYAAAABAAgAAQDOAAIACgAeAAEABAACAikCKQABAAAAAQAAATwABAAKABgAJgA2AAEB3gABAAIB3gHaAAAAAAABAAMB3gHaAdoAAAABAikAAQABAdoAAQAAATwAAAABAAIB3gHaAAEAAAE8AAEAAAABAAgAAgBiAAIBswIpAAYAAAABAAgAAQBQAAIACgAcAAEABAABAikAAQAAAAEAAAE+AAMACAaiABQAAQHeAAEAAQHaAAAAAAABAAEB2gABAAABPgABAAAAAQAIAAIACgACAbECKQABAAIB2gHeAAYAAAABAAgAAQBcAAIACgAcAAEABAABAikAAQAAAAEAAAFAAAMACAAUACAAAQHeAAEAAQFJAAAAAAABAAIBSQFJAAAAAAABAAEBSQABAAABQAABAAAAAQAIAAIACgACAa8CKQABAAIBSQHeAAYAAAABAAgAAQBcAAIACgAcAAEABAABAikAAQAAAAEAAAFCAAMACAAUACAAAQHeAAEAAQG+AAAAAAABAAIBvgG+AAAAAAABAAEBvgABAAABQgABAAAAAQAIAAIACgACAbACKQABAAIBvgHeAAYAAAABAAgAAQBQAAIACgAcAAEABAABAikAAQAAAAEAAAFEAAMACAjYABQAAQHfAAEAAQHZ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AAgAFAAgAAEBQAABAAEBNgAAAAAAAQACATYBNgAAAAAAAQABATYAAQAAAWQAAQAAAAEACAACAAoAAgEaAikAAQACATYBQAAGAAAAAQAIAAEAagACAAoARgAEAAoAFgAiAC4AAQFAAAEAAQFNAAAAAAABAAIBTQFNAAAAAAABAAIBTQFOAAAAAAABAAEBTQABAAABZgABAAQAAQIpAAEAAAABAAABZgABAAAAAQAIAAIACgACAikBHwABAAIBQAFNAAYAAAABAAgAAQBcAAIACgAcAAEABAABAikAAQAAAAEAAAFoAAMACAAUACAAAQFAAAEAAQE0AAAAAAABAAIBNAE0AAAAAAABAAEBNAABAAABaAABAAAAAQAIAAIACgACARkCKQABAAIBNAFAAAYAAAABAAgAAQBcAAIACgAcAAEABAABAikAAQAAAAEAAAFqAAMACAAUACAAAQFAAAEAAQExAAAAAAABAAIBMQExAAAAAAABAAEBMQABAAABagABAAAAAQAIAAIACgACARgCKQABAAIBMQFAAAYAAAABAAgAAQBcAAIACgA4AAMACAAUACAAAQFAAAEAAQHZAAAAAAABAAIB2QHZAAAAAAABAAEB2QABAAABbAABAAQAAQIpAAEAAAABAAABbAABAAAAAQAIAAIACgACAikBHgABAAIBQAHZAAYAAAABAAgAAQB8AAMADABAAFQAAwAIABYAJAABAUAAAQACAU0BTgAAAAAAAQADAU0BTgFOAAAAAAABAAIBTQFOAAEAAAFuAAEABAABAikAAQABAU4AAQAAAW4AAQAEAAICKQIpAAEAAAABAAABbgABAAAAAQAIAAIADAADAikCKQEgAAEAAwFAAU0BTgAGAAAAAQAIAAEAXAACAAoAHAABAAQAAQIpAAEAAAABAAABcAADAAgAFAAgAAEBUwABAAEBQAAAAAAAAQACAUABQAAAAAAAAQABAUAAAQAAAXAAAQAAAAEACAACAAoAAgD5AikAAQACAUABUwAGAAAAAgAKABwAAwABAHoAAQB6AAAAAQAAAXIAAwABABIAAQBoAAAAAQAAAXIAAgACAAEALQAAAC8APQAtAAYAAAACAAoAHAADAAAAAQA8AAEAJAABAAABdAADAAEAEgABACoAAAABAAABdAACAAECJQIoAAAAAQAAAAEACAABAAYABQACAAECIAIjAAAAAQAAAAEACAABAAYABQABAAEAUwAGAAAAAQAIAAEASgABAAgAAgAGABYAAQBdAAEAAQBdAAEAAAF7AAEAHgABAAEAHgABAAABfAABAAAAAQAIAAEAFAAPAAEAAAABAAgAAQAGABAAAQABATgAAQAAAAEACAABAOgAMgABAAAAAQAIAAIAHAALANEA0gDTANQA1QDWANcA2ADZANoB4wACAAIAlQCeAAAB1QHVAAoAAQAAAAEACAABAAb/dgABAAEBQwABAAAAAQAIAAEAkgAaAAYAAAACAAoAIgADAAEAEgABAEIAAAABAAABgwABAAEAuQADAAEAEgABACoAAAABAAABgwACAAEApQCuAAAAAQAAAAEACAABAAb/9gACAAEArwC4AAAABgAAAAIACgAkAAMAAQAsAAEAEgAAAAEAAAGFAAEAAgABAD4AAwABABIAAQAcAAAAAQAAAYUAAgABAJUAngAAAAEAAgAiAGEAAQAAAAEACAACAA4ABACSAJMAkgCTAAEABAABACIAPgBhAAQAAAABAAgAAQAUAAEACAABAAQBywADAGEBLwABAAEAIAABAAAAAQAIAAIAEgAGAUYBSAIlAiYCJwIoAAEABgExAUcCIAIhAiICIwABAAAAAQAIAAEABgAKAAEAAQCVAAEAAAABAAgAAgAgAA0APACFAIQAfACGAIoAiwCMAI0AjgCHAIgAiQABAA0AHQBQAFwAXQBrAG8AcABxAHIAcwB3AHgAeQABAAAAAQAIAAIAGAAJADsAjwCBAIIAfQCDAIcAiACJAAEACQA2AFAAXQBeAG4AdQB3AHgAeQABAAAAAQAIAAIADgAEAS0BLgG7AbwAAQAEAQsBDAF6AXsAAQAAAAEACAACAAoAAgCQAJEAAQACAFAAhQABAAAAAQAIAAEAUAAfAAEAAAABAAgAAQAGAA8AAQABAG4AAQAAAAEACAABAAYALQABAAEAUQABAAAAAQAIAAEABgAlAAEAAQBaAAEAAAABAAgAAQAGACQAAQABAF0AAQAAAAEACAABAAYAJAABAAEAXgABAAAAAQAIAAIACgACADsAgwABAAIANgB1AAEAAAABAAgAAgAKAAIAPACEAAEAAgAdAFwAAQAAAAEACAABALQANQABAAAAAQAIAAEABgAbAAEAAQBrAAEAAAABAAgAAQAGABAAAQADAHcAeAB5AAEAAAABAAgAAQAGABsAAgABAG8AcwAAAAEAAAABAAgAAgAQAAUBtQG2AbcB0gHTAAEABQFzAZkBmgHNAc8AAQAAAAEACAACAA4ABAG4AbkBugHMAAEABAFkAWUBZgG/AAEAAAABAAgAAQAGABIAAQABACsAAQAAAAEACAABAAYAPwABAAEAUAABAAAAAQAIAAIAJAAPAKAAoQCiAL0AvgC/AMAAwQDCANsA3ADdAN4A3wDgAAEADwCXAJsAngCnAKsArgCxALUAuADJAM0A0ADTANcA2gABAAAAAQAIAAIAEAAFAKMAwwDEAOEA4gABAAUAnQCtALcAzwDZAAEAAAABAAgAAgAQAAUApADFAMYA4wDkAAEABQCaAKoAtADMANYAAA==',
	Medium = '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SfFKNUqTSuRLNEt3S8JMBEx/TMlNJU1tTdpOZU7QTvtPNU+QT+tQR1CVUNJRBlFOUV9RcFGYUepR/FI7UoZSllLMUwJTNVNtU6RTtVPKVDlURVRVVJZU5VVCVZZWF1aqVy1XdlfYWAlYS1idWQBZY1mrWdpZ5lolWnBagFtCW9xcnF16Xa9d/V5jXzVfz2BTYUthj2ICYndi+mOEZENkp2TpZUFlVmXHZltmi2cWZ6JoJmhpaHhoj2inaNNo/2k6acdqG2p0auhrU2uwa/tsTmytbLVs72z3bRNtYG2LbaltyG4Kbjxul27Gbs5vdXBMcHdwn3DUcQdxOXFgcZZxxnH4cjtyaXKRcttzdXPhdGd0enSWdLp0/XUVdT51V3V/dZd1pnW4dcl173YGdiZ2P3ZOdl52dXaLdqJ2sXbFdtV2+XcPdy13Q3eCd6x3yXfmeAt4TniqeMp5BHk/eVh5cXmSeb95/npWenJ6e3qEeo16lnqfeqh6sXq6esN6wwAAAAEAAAACThQF5EflXw889QAPA+gAAAAA4Aq36gAAAADi2mOl+Tz+cAL9BI8AAAAGAAIAAAAAAAACWABaAlgALgJYAC4CWAAuAlgALgJYAC4CWAAuAlgALgJYAC4CWAAaAlgAWQJYAFgCWABYAlgAWAJYAAoCWABhAlgAYQJYAGECWABhAlgAYQJYAFsCWABUAlgAWQJYAGUCWABlAlgAZQJYAGUCWABlAlgAKQJYAFgCWACAAlgARAJYAFYCWABWAlgAVAJYAFQCWABUAlgAVAJYAFQCWAAgAlgAVAJYAFgCWABXAlgATQJYAFkCWABEAlgAVwJYADUCWABWAlgAVgJYAFYCWABWAlgAVgJYAC4CWAATAlgAJQJYACACWAAgAlgAVAJYABcCWABZAlgAVAJYAEECWABBAlgAQQJYAEECWABBAlgAQQJYAEECWAAfAlgAWAJYAFUCWABVAlgAUwJYAEICWABQAlgAUAJYAFACWABQAlgAUAJYADUCWABUAlgAWAJYAFMCWABTAlgAUwJYAFMCWABTAlgAUwJYAFMCWABTAlgAUwJYAF0CWAAdAlgAOQJYAFgCWABYAlgAUAJYAFACWABQAlgAUAJYAFACWAAiAlgAUAJYAFgCWABUAlgAUwJYAGwCWABQAlgAVwJYACwCWABWAlgAVgJYAFYCWABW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AESxJAGIUViwQIhYuQADAGREsSgBiFFYuAgAiFi5AAMAAERZG7EnAYhRWLoIgAABBECIY1RYuQADAABEWVlZWVlADFACSAI4BigGGgUFDiq4Af+FsASNsQIARLMFZAYAREQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGMAYwBXAFcC2gAAAiYAAP9MAuT/9gIw//j/TABjAGMAVwBXAtoAAALaAiYAAP9MAuT/9gLkAi7/+P9MAGMAYwBXAFcC2gAAAtoCJgAA/0wC5P/2AwsCMP/4/0wASwBLAEMAQwE7/3sBQP92AEsASwBDAEMDPgF+A0MBeQAAABQA9gADAAEECQAAALwAAAADAAEECQABACoAvAADAAEECQACAA4A5gADAAEECQADADoA9AADAAEECQAEACoAvAADAAEECQAFAFQBLgADAAEECQAGACgBggADAAEECQAHAGIBqgADAAEECQAIABICDAADAAEECQAJAEoCHgADAAEECQALADICaAADAAEECQAMADICaAADAAEECQANASICmgADAAEECQAOADYDvAADAAEECQAQABwD8gADAAEECQARAAwEDgADAAEECQEAACgEGgADAAEECQEBACYEQgADAAEECQECAC4EaAADAAEECQEDABgElgBDAG8AcAB5AHIAaQBnAGgAdAAgADIAMAAyADAAIABUAGgAZQAgAEoAZQB0AEIAcgBhAGkAbgBzACAATQBvAG4AbwAgAFAAcgBvAGoAZQBjAHQAIABBAHUAdABoAG8AcgBzACAAKABoAHQAdABwAHMAOgAvAC8AZwBpAHQAaAB1AGIALgBjAG8AbQAvAEoAZQB0AEIAcgBhAGkAbgBzAC8ASgBlAHQAQgByAGEAaQBuAHMATQBvAG4AbwApAEoAZQB0AEIAcgBhAGkAbgBzACAATQBvAG4AbwAgAE0AZQBkAGkAdQBtAFIAZQBnAHUAbABhAHIAMgAuADMAMAA1ADsASgBCADsASgBlAHQAQgByAGEAaQBuAHMATQBvAG4AbwAtAE0AZQBkAGkAdQBtAFYAZQByAHMAaQBvAG4AIAAyAC4AMwAwADUAOwAgAHQAdABmAGEAdQB0AG8AaABpAG4AdAAgACgAdgAxAC4AOAAuADQALgA3AC0ANQBkADUAYgApAEoAZQB0AEIAcgBhAGkAbgBzAE0AbwBuAG8ALQBNAGUAZABpAHUAbQBKAGUAdABCAHIAYQBpAG4AcwAgAE0AbwBuAG8AIABpAHMAIABhACAAdAByAGEAZABlAG0AYQByAGsAIABvAGYAIABKAGUAdABCAHIAYQBpAG4AcwAgAHMALgByAC4AbwAuAEoAZQB0AEIAcgBhAGkAbgBzAFAAaABpAGwAaQBwAHAAIABOAHUAcgB1AGwAbABpAG4ALAAgAEsAbwBuAHMAdABhAG4AdABpAG4AIABCAHUAbABlAG4AawBvAHYAaAB0AHQAcABzADoALwAvAHcAdwB3AC4AagBlAHQAYgByAGEAaQBuAHMALgBjAG8AbQBUAGgAaQBzACAARgBvAG4AdAAgAFMAbwBmAHQAdwBhAHIAZQAgAGkAcwAgAGwAaQBjAGUAbgBzAGUAZAAgAHUAbgBkAGUAcgAgAHQAaABlACAAUwBJAEwAIABPAHAAZQBuACAARgBvAG4AdAAgAEwAaQBjAGUAbgBzAGUALAAgAFYAZQByAHMAaQBvAG4AIAAxAC4AMQAuACAAVABoAGkAcwAgAGwAaQBjAGUAbgBzAGUAIABpAHMAIABhAHYAYQBpAGwAYQBiAGwAZQAgAHcAaQB0AGgAIABhACAARgBBAFEAIABhAHQAOgAgAGgAdAB0AHAAcwA6AC8ALwBvAHAAZQBuAGYAbwBuAHQAbABpAGMAZQBuAHMAZQAuAG8AcgBnAGgAdAB0AHAAcwA6AC8ALwBvAHAAZQBuAGYAbwBuAHQAbABpAGMAZQBuAHMAZQAuAG8AcgBnAEoAZQB0AEIAcgBhAGkAbgBzACAATQBvAG4AbwBNAGUAZABpAHUAbQBDAGwAYQBzAHMAaQBjACAAYwBvAG4AcwB0AHIAdQBjAHQAaQBvAG4AQwBsAG8AcwBlAGQAIABjAG8AbgBzAHQAcgB1AGMAdABpAG8AbgBCAHIAbwBrAGUAbgAgAGUAcQB1AGEAbABzACAAbABpAGcAYQB0AHUAcgBlAHMAUgBhAGkAcwBlAGQAIABiAGEAcgAgAGYAAwAAAAAAAP9lADIAAAABAAAAAAAAAAAAAAAAAAAAAAABAAH//wAPAAEAAAAMAAAAAAAAAAIADgABACkAAQArAC0AAQAvAEkAAQBLAFMAAQBVAFoAAQBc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AAEAAwFJAVEBUQAAAAAAAQAEAUkBUQFRAVEAAAABAikAAQACAVEBUQABAAAAEAAAAAEAAwFJAVEBUQABAAAAEAACAAYAGAADAikCKQIpAAEAAAABAAAAEAACAikCKQABAAEBUQABAAAAEQABAAAAAQAIAAIACgACAikA6QABAAIBSQFRAAEAAAABAAgAAQAGANgAAQABAVEABgAAAAEACAABAHYAAgAKADAAAgAGABYAAgIpAikAAQAAAAEAAAATAAECKQABAAEBNAABAAAAFAADAAgAFgAkAAEBUAABAAIBNAE0AAAAAAABAAMBNAE0ATQAAAAAAAEAAgE0ATQAAQAAABMAAQAAAAEACAACAAoAAgD0AikAAQACATQBUAAGAAAAAQAIAAEAdgACAAoAUAAEAAoAGAAmADYAAQE0AAEAAgFRAVEAAAABATQAAQACATQBUQAAAAECKQABAAEBUQABAAAAFgAAAAEAAgE0AVEAAQAAABYAAQAEAAICKQIpAAEAAAABAAAAFgABAAAAAQAIAAIACgACAikBCgABAAIBNAFRAAYAAAABAAgAAQCKAAMADAAiAEwAAQAEAAECKQABAAIBSQFJAAEAAAAYAAIABgAYAAMCKQIpAikAAQAAAAEAAAAYAAICKQIpAAEAAQFJAAEAAAAZAAMACAyaABgAAQFQAAEAAwE0AUkBSQAAAAAAAQADATQBSQFJAAEAAAAYAAEAAAABAAgAAgAMAAMCKQDzAikAAQADATQBSQFQAAYAAAABAAgAASJyAAIACgAcAAEABAABAikAAQAAAAEAAAAbAAQACkL8KNoAFgABAdkAAQABATEAAAAAAAEAAQExAAEAAAAbAAEAAAABAAgAAiIqAAIBdwIpAAYAAAABAAgAAQBQAAIACgAcAAEABAABAikAAQAAAAEAAAAdAAMACEGsABQAAQG+AAEAAQFNAAAAAAABAAEBTQABAAAAHQABAAAAAQAIAAIACgACAWMCKQABAAIBTQG+AAYAAAABAAgAAQFgAAEACAAEAApDvAAWACQAAQFAAAEAAQFAAAAAAQIpAAEAAAABAAAAHwAAAAEAAQFAAAEAAAAgAAEAAAABAAgAAQEe/9sABgAAAAEACAABARAAAQAIAAUADAAaACgAOABIAAEBQAABAAIBQAFAAAAAAAABAAMBQAFAAUAAAAACAikCKQABAAAAAQAAACIAAQIpAAEAAQFAAAEAAAAjAAAAAQACAUABQAABAAAAIwABAAAAAQAIAAEAqP/cAAYAAAABAAgAAQCaAAEACAAGAA4AHgAuAEAAUgBkAAEBQAABAAMBQAFAAUAAAAAAAAEABAFAAUABQAFAAAAAAwIpAikCKQABAAAAAQAAACUAAgIpAikAAQABAUAAAQAAACYAAQIpAAEAAgFAAUAAAQAAACYAAAABAAMBQAFAAUAAAQAAACYAAQAAAAEACAABABT/3QABAAAAAQAIAAEABgDpAAEAAQFAAAYAAAABAAgAAQBcAAIACgAcAAEABAABAikAAQAAAAEAAAAoAAMACAAUACAAAQHHAAEAAQFRAAAAAAABAAIBxwFRAAAAAAABAAEBUQABAAAAKAABAAAAAQAIAAIACgACAWkCKQABAAIBUQHHAAYAAAABAAgAAQBCAAIACgAeAAIjYAAGAAAAAQABAccAAQAAACoAAQAEAAECKQABAAAAAQAAACoAAQAAAAEACAACAAoAAgIpAPcAAQACAVIBxwAGAAAAAQAIAAEAQgACAAoAHAABAAQAAQIpAAEAAAABAAAALAACFFYABgAAAAEAAQFTAAEAAAAsAAEAAAABAAgAAgAKAAIBagIpAAEAAgFTAccABgAAAAEACAABAIoAAgAKAGYACAASMLYAHgAqADYAQgzCAE4AAQFSAAEAAQHbAAAAAAABAAIB2wHVAAAAAAABAAIB2wE6AAAAAAABAAIB2wHPAAAAAAABAAIB2wFDAAAAAAABAAEB2wABAAAALgABAAQAAQIpAAEAAAABAAAALgABAAAAAQAIAAIACgACAikA+AABAAIBUgHbAAYAAAABAAgAAQBQAAIACgAsAAMACCIWABQAAQFQAAEAAQHHAAAAAAABAAEBxwABAAAAMAABAAQAAQIpAAEAAAABAAAAMAABAAAAAQAIAAIACgACAikA9QABAAIBUAHHAAYAAAACAAoAIAADAAIJlgB6AAFByAABAHoAAQAAADIAAwABAGQAAQBeAAJBsgBkAAEAAAAyAAEAAAABAAgAAgBkAAIBKgIpAAYAAAACAAoAIAADAAIJTgAyAAEALAABADIAAQAAADQAAwABABwAAUFqAAIAFgAcAAEAAAA0AAEAAQFEAAEABADlAS8BOAE5AAEAAAABAAgAAgAKAAICKQEpAAEAAgFDAUQABgAAAAEACAABQSAAAQAIAAUDQjrGAAwAGAAmAAAAAQACAUMB2QAAAAECKQABAAAAAQAAADYAAAABAAEBQwABAAAANwABAAAAAQAIAAFA3P/jAAYAAAABAAgAAUDOAAEACAAFAAwAGgAoADgASAABAUMAAQACAUMBQwAAAAAAAQADAUMBQwFDAAAAAgIpAikAAQAAAAEAAAA5AAECKQABAAEBQwABAAAAOgAAAAEAAgFDAUMAAQAAADoAAQAAAAEACAABQGb/5QABAAAAAQAIAAFAWADmAAYAAAABAAgAASdEAAIACgAuAAQAChh2PbYAFgABAUMAAQABAdkAAAAAAAEAAQHZAAEAAAA8AAEABAABAikAAQAAAAEAAAA8AAEAAAABAAgAAib8AAICKQEjAAYAAAABAAgAASbqAAIACgBEAAUADCaCJqAAGgAqAAEBQwABAAIBQwHZAAAAAQIpAAEAAQHZAAEAAAA+AAAAAQACAUMB2QABAAAAPgABAAQAAgIpAikAAQAAAAEAAAA+AAEAAAABAAgAAiaKAAICKQEnAAYAAAABAAgAASZ4AAIACgAwAAMACBayABYAAQFDAAEAAgHZAdkAAAAAAAEAAgHZAdkAAQAAAEAAAgAGABYAAgIpAikAAQAAAAEAAABAAAECKQABAAEB2QABAAAAQQABAAAAAQAIAAImGgACAikBJAAGAAAAAQAIAAEBjgACAAoAHAABAAQAAQIpAAEAAAABAAAAQwAGAA4AGjdGACYAMgA+AAEBQwABAAEBOgAAAAEBOgABAAEBOgAAAAAAAQACAToBQwAAAAAAAQACAToBLwAAAAAAAQABAToAAQAAAEMAAQAAAAEACAACAR4AAgEhAikABgAAAAEACAABAQwAAgAKADAAAgAGABYAAgIpAikAAQAAAAEAAABFAAECKQABAAEBOgABAAAARgAGAA4BAAEOABwAKgA4AAEBQwABAAIBOgE6AAAAAAABAAMBOgE6AUMAAAAAAAEAAwE6AToBLwAAAAAAAQACAToBOgABAAAARQABAAAAAQAIAAIAjAACASICKQAGAAAAAQAIAAEAegACAAoAVgAGAA4AGgAmN54AMgA+AAEBOgABAAEBQwAAAAEBQwABAAEBQwAAAAEBLwABAAEBQwAAAAAAAQACAUMBOgAAAAAAAQABAUMAAQAAAEgAAQAEAAECKQABAAAAAQAAAEgAAQAAAAEACAACAAoAAgIpARQAAQACAToBQwAGAAAAAQAIAAEAfAABAAgABQAMABoAKAA4AEgAAQE6AAEAAgE6AToAAAAAAAEAAwE6AToBOgAAAAICKQIpAAEAAAABAAAASgABAikAAQABAToAAQAAAEsAAAABAAIBOgE6AAEAAABLAAEAAAABAAgAAQAU/9gAAQAAAAEACAABAAYA7wABAAEBOgAGAAAAAQAIAAEA6AABAAgABgAOABoz2AAmADIAQAABAdUAAQABAdUAAAABATEAAQABAdUAAAAAAAEAAgHVATEAAAABAikAAQAAAAEAAABNAAAAAQABAdUAAQAAAE4AAQAAAAEACAABAIr/nwAGAAAAAQAIAAEAfAABAAgABQAMABoAKAA4AEgAAQHVAAEAAgHVAdUAAAAAAAEAAwHVAdUB1QAAAAICKQIpAAEAAAABAAAAUAABAikAAQABAdUAAQAAAFEAAAABAAIB1QHVAAEAAABRAAEAAAABAAgAAQAU/6AAAQAAAAEACAABAAYAVAABAAEB1QAGAAAAAQAIAAEgOgACAAoALAADAAg3sAAUAAEBLwABAAEBNgAAAAAAAQABATYAAQAAAFMAAQAEAAECKQABAAAAAQAAAFMAAQAAAAEACAACH/QAAgIpAP0ABgAAAAEACAABANoAAQAIAAUADB+uABgAJAAyAAEBLwABAAEBLwAAAAAAAQACAS8B2wAAAAECKQABAAAAAQAAAFUAAAABAAEBLwABAAAAVgABAAAAAQAIAAEAiv/LAAYAAAABAAgAAQB8AAEACAAFAAwAGgAoADgASAABAS8AAQACAS8BLwAAAAAAAQADAS8BLwEvAAAAAgIpAikAAQAAAAEAAABYAAECKQABAAEBLwABAAAAWQAAAAEAAgEvAS8AAQAAAFkAAQAAAAEACAABABT/zAABAAAAAQAIAAEABgD6AAEAAQEvAAYAAAABAAgAAQB2AAIACgBQAAQACgAYACYANgABAS8AAQACAS8B2wAAAAAAAQADAS8B2wHbAAAAAQIpAAEAAQHbAAEAAABbAAAAAQACAS8B2wABAAAAWwABAAQAAgIpAikAAQAAAAEAAABbAAEAAAABAAgAAgAKAAICKQD8AAEAAgEvAdsABgAAAAEACAABAK4AAwAMACIATAABAAQAAQIpAAEAAgFJAUkAAQAAAF0AAgAGABgAAwIpAikCKQABAAAAAQAAAF0AAgIpAikAAQABAUkAAQAAAF4ABAAKABoALAA8AAEB2wABAAMBNAFJAUkAAAACATYBTgABAAMBNAFJAUkAAAAAAAEABAE0AUkBSQFJAAAAAAABAAMBNAFJAUkAAQAAAF0AAQAAAAEACAACAAwAAwIpAZICKQABAAMBNAFJAdsABgAAAAEACAABKBQAAgAKAB4AAQAEAAICKQIpAAEAAAABAAAAYAAEAAoAGAAmADYAAQHbAAEAAgHbAUkAAAAAAAEAAwHbAUkBSQAAAAECKQABAAEBSQABAAAAYAAAAAEAAgHbAUkAAQAAAGAAAQAAAAEACAACJ6gAAgGmAikABgAAAAoAGgAqADoATABgAIAAkACgALAAyAADAAEoMgABKDIAARq6AAAAAwAAAAEoIgACGqoaqgAAAAMAAAABKBIAAxqaADwlQAAAAAMAAAABKAAABBqIACoAKiUuAAAAAwAAAAEn7AAFGnQAFgAWABYlGgAAAAIAAQCVAJ8AAAADAAAAASfMAAIaVCfMAAAAAwAAAAEnvAACGkQYtgAAAAMAAAABJ6wAAho0JNoAAAADAAEAEgABGiQAAAABAAAAYgABAAECKQADAAAAASeEAAEaDAABAAAAYgABAAAAAQAIAAImvAACAYsCKQAGAAAAAQAIAAEAmgADAAwAIgBMAAEABAABAikAAQACAUkBSQABAAAAZAACAAYAGAADAikCKQIpAAEAAAABAAAAZAACAikCKQABAAEBSQABAAAAZQADAAgAGAAoAAEB2wABAAMBQAFJAUkAAAAAAAEABAFAAUkBSQFJAAAAAAABAAMBQAFJAUkAAQAAAGQAAQAAAAEACAACAAwAAwIpAZsCKQABAAMBQAFJAdsABgAAAAEACAABAEIAAgAKABwAAQAEAAECKQABAAAAAQAAAGcAAgbEAAYAAAABAAEB2gABAAAAZwABAAAAAQAIAAIACgACAaQCKQABAAIB2gHbAAYAAAABAAgAARA8AAIACgAcAAEABAABAikAAQAAAAEAAABpAAQACgAWNAIAIgABAdsAAQABATEAAAAAAAEAAgExAdsAAAAAAAEAAQExAAEAAABpAAEAAAABAAgAAg/oAAIBkAIpAAYAAAABAAgAAQ/WAAIACgAeAAEABAABAikAAQABAdsAAQAAAGsABAAKABgAJgA2AAEB2wABAAIBMQHbAAAAAAABAAMBMQHbAdsAAAACAikCKQABAAAAAQAAAGsAAAABAAIBMQHbAAEAAABsAAEAAAABAAgAAg9qAAICKQGRAAYAAAABAAgAASV2AAEACAAII/oj7gASJBIAHgAqADYARAABAdkAAQABAdsAAAAAAAEAAgHbAdkAAAAAAAEAAgHbAd4AAAABAikAAQAAAAEAAABuAAAAAQABAdsAAQAAAG8AAQAAAAEACAABJRT/ygAGAAAAAQAIAAElBgABAAgABQAMJJIAGgAqADoAAQHbAAEAAgHbAdsAAAACAikCKQABAAAAAQAAAHEAAQIpAAEAAQHbAAEAAAByAAAAAQACAdsB2wABAAAAcgABAAAAAQAIAAEkrP/NAAYAAAABAAgAASd8AAIACgBQAAQACgAYACYANgABAdsAAQACAdsB3gAAAAAAAQADAdsB3gHeAAAAAQIpAAEAAQHeAAEAAAB0AAAAAQACAdsB3gABAAAAdAABAAQAAgIpAikAAQAAAAEAAAB0AAEAAAABAAgAAicQAAICKQGpAAYAAAABAAgAAR2gAAMADAAgADQAAQAEAAECKQABAAEB2gABAAAAdgABAAQAAgIpAikAAQAAAAEAAAB2AAQACh3GJUoAGAABAdsAAQACAdkB2gAAAAAAAQACAdkB2gABAAAAdgABAAAAAQAIAAIdPAADAikBogIpAAYAAAABAAgAAQBuAAMADAAgADQAAQAEAAECKQABAAEB2gABAAAAeAABAAQAAgIpAikAAQAAAAEAAAB4AAMACCV0ABYAAQHbAAEAAgFJAdoAAAAAAAEAAgFJAdoAAQAAAHgAAQAAAAEACAACAAwAAwIpAY4CKQABAAMBSQHaAdsABgAAAAEACAABAXwAAgAKAEgAAwAIABoALAADAikCKQIpAAEAAAABAAAAegACAikCKQABAAEBxwABAAAAewABAikAAQACAccBxwABAAAAewADAAgAGAAoAAEB2wABAAMBxwHHAccAAAAAAAEABAHHAccBxwHHAAAAAAABAAMBxwHHAccAAQAAAHoAAQAAAAEACAACAPIAAgGXAikABgAAAAEACAABAOAAAgAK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AAEAAAABAAAAswABAikAAQABAdkAAQAAALQAAAABAAIB2QHZAAEAAAC0AAEAAAABAAgAAQ9+/6IABgAAAAEACAABBNYAAgAKAB4AAQAEAAECKQABAAEB2QABAAAAtgAFAAwAGgRkACoAOgABAdkAAQACATEB2QAAAAIBNgFOAAEAAgExAdkAAAACAikCKQABAAAAAQAAALYAAAABAAIBMQHZAAEAAAC3AAEAAAABAAgAAgRmAAICKQF4AAYAAAABAAgAAQRUAAIACgA6AAQACgAWJUoAIgABAdkAAQABAdkAAAABATEAAQABAdkAAAAAAAEAAQHZAAEAAAC5AAEABAABAikAAQAAAAEAAAC5AAEAAAABAAgAAgQAAAICKQEEAAYAAAABAAgAAQBQAAIACgAsAAMACCF2ABQAAQExAAEAAQHaAAAAAAABAAEB2gABAAAAuwABAAQAAQIpAAEAAAABAAAAuwABAAAAAQAIAAIACgACAikBBQABAAIBMQHaAAYAAAABAAgAAQBSAAIACgAuAAQAChTyFQoAFgABATEAAQABAdsAAAAAAAEAAQHbAAEAAAC9AAEABAABAikAAQAAAAEAAAC9AAEAAAABAAgAAgAKAAICKQEGAAEAAgExAdsABgAAAAEACAABAbQAAQAIAAUADCPKCagAGAAmAAEBMQABAAEBMQAAAAECKQABAAAAAQAAAL8AAAABAAEBMQABAAAAwAABAAAAAQAIAAEBcP/OAAYAAAABAAgAAQDYAAEACAAEAAoAFgAiADAAAQEyAAEAAQEyAAAAAAABAAIBMgEyAAAAAQIpAAEAAAABAAAAwgAAAAEAAQEyAAEAAADDAAEAAAABAAgAAQCK/9UABgAAAAEACAABAHwAAQAIAAUADAAaACgAOABIAAEBMgABAAIBMgEyAAAAAAABAAMBMgEyATIAAAACAikCKQABAAAAAQAAAMUAAQIpAAEAAQEyAAEAAADGAAAAAQACATIBMgABAAAAxgABAAAAAQAIAAEAFP/WAAEAAAABAAgAAQAGAPcAAQABATIABgAAAAEACAABAHwAAQAIAAUADAAaACgAOABIAAEBMQABAAIBMQExAAAAAAABAAMBMQExATEAAAACAikCKQABAAAAAQAAAMgAAQIpAAEAAQExAAEAAADJAAAAAQACATEBMQABAAAAyQABAAAAAQAIAAEAFP/PAAEAAAABAAgAAQAGAPgAAQABATEABgAAAAEACAABCBoAAgAKADoABAAKILQAFgAiAAEBMQABAAEBNgAAAAAAAQACATYB2gAAAAAAAQABATYAAQAAAMsAAQAEAAECKQABAAAAAQAAAMsAAQAAAAEACAACB8YAAgIpAQIABgAAAAEACAABAHwAAwAMAEAAVAADAAgAFgAkAAEBMQABAAIBNgHaAAAAAAABAAMBNgHaAdoAAAAAAAEAAgE2AdoAAQAAAM0AAQAEAAECKQABAAEB2gABAAAAzQABAAQAAgIpAikAAQAAAAEAAADNAAEAAAABAAgAAgAMAAMCKQIpAQMAAQADATEBNgHaAAYAAAABAAgAAQB2AAIACgBQAAQACgAYACYANgABATEAAQACATEB2QAAAAAAAQADATEB2QHZAAAAAQIpAAEAAQHZAAEAAADPAAAAAQACATEB2QABAAAAzwABAAQAAgIpAikAAQAAAAEAAADPAAEAAAABAAgAAgAKAAICKQEBAAEAAgExAdkABgAAAAEACAABAXoAAgAKAGwABQAMABwALAA+AFAAAQHHAAEAAwHHAccB2gAAAAAAAQAEAccBxwHaAdoAAAACAikCKQABAAEB2gABAAAA0QABAikAAQACAccB2gABAAAA0QAAAAEAAwHHAccB2gABAAAA0QABAAQAAwIpAikCKQABAAAAAQAAANEAAQAAAAEACAACAPAAAgIpAW0ABgAAAAEACAABAN4AAgAKAGAABQAMABoAKAA2AEYAAQHHAAEAAgHHAdoAAAABAdsAAQACAccB2gAAAAAAAQADAccB2gHaAAAAAQIpAAEAAQHaAAEAAADTAAAAAQACAccB2gABAAAA0wABAAQAAgIpAikAAQAAAAEAAADTAAEAAAABAAgAAgBiAAICKQFvAAYAAAABAAgAAQBQAAIACgAsAAMACBxOABQAAQHHAAEAAQHaAAAAAAABAAEB2gABAAAA1QABAAQAAQIpAAEAAAABAAAA1QABAAAAAQAIAAIACgACAikBcgABAAIBxwHaAAYAAAABAAgAAQFSAAIACgAeAAEABAACAikCKQABAAAAAQAAANcABAAKABoAKAA4AAEBxwABAAMBxwFJAUkAAAAAAAEAAwHHAccBSQAAAAECKQABAAEBSQABAAAA1wAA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AAEAAAABAAgAAQAGAE8AAQABAdoABgAAAAEACAABBaIAAgAKACIABABmBdwF6AAKAAAAAQABAd4AAQAAASAAAQAEAAECKQABAAAAAQAAASAAAQAAAAEACAACBWYAAgIpAaoABgAAAAEACAABBWoAAQAIAAYADgAaBZAFnAAmADQAAQHeAAEAAQHeAAAAAQHbAAEAAQHeAAAAAQIpAAEAAAABAAABIgAAAAEAAQHeAAEAAAEjAAEAAAABAAgAAQUY/9QABgAAAAEACAABAG4AAwAMACAARgABAAQAAgIpAikAAQAAAAEAAAElAAMACAWgABYAAQHbAAEAAgHeAdoAAAAAAAEAAgHeAdoAAQAAASUAAQAEAAECKQABAAEB2gABAAABJQABAAAAAQAIAAIADAADAasCKQIpAAEAAwHaAdsB3gAGAAAAAQAIAAEA6AACAAoAVAAFAAwAGAAkADAAPAABAUkAAQABAdsAAAABAdsAAQABAdsAAAABAdoAAQABAdsAAAAAAAEAAgHbAdsAAAAAAAEAAQHbAAEAAAEnAAEABAABAikAAQAAAAEAAAEnAAEAAAABAAgAAgB6AAICKQDuAAYAAAABAAgAAQBoAAIACgAwAAMACACgABYAAQFJAAEAAgHbAdsAAAAAAAEAAgHbAdsAAQAAASkAAgAGABYAAgIpAikAAQAAAAEAAAEpAAECKQABAAEB2wABAAABKgABAAAAAQAIAAIACgACAikA7wABAAIBSQHbAAYAAAABAAgAAQCIAAIACgBQAAQACgAYACgANgABAdkAAQACAdsB2wAAAAIBNgFOAAEAAgHbAdsAAAAAAAEAAwHbAdsB2wAAAAAAAQACAdsB2wABAAABLAACAAYAFgACAikCKQABAAAAAQAAASwAAQIpAAEAAQHbAAEAAAEtAAEAAAABAAgAAgAKAAICKQF/AAEAAgHZAdsAAQAAAAEACAABAAYATgABAAEB2wAGAAAAAQAIAAEAfAADAAwAIAA0AAEABAABAikAAQABAccAAQAAAS8AAQAEAAICKQIpAAEAAAABAAABLwADAAgAFgAkAAEB2wABAAIBSQHHAAAAAAABAAMBSQHHAccAAAAAAAEAAgFJAccAAQAAAS8AAQAAAAEACAACAAwAAwIpAY0CKQABAAMBSQHHAdsABgAAAAEACAABAI4AAwAMACAANAABAAQAAgIpAikAAQAAAAEAAAExAAEABAABAikAAQABAccAAQAAATEABAAKABgAKAA2AAEB2wABAAIB2QHHAAAAAgE2AU4AAQACAdkBxwAAAAAAAQADAdkBxwHHAAAAAAABAAIB2QHHAAEAAAExAAEAAAABAAgAAgAMAAMBnwIpAikAAQADAccB2QHbAAYAAAABAAgAAQB8AAMADABAAFQAAwAIABYAJAABAccAAQACAdkB2gAAAAAAAQADAdkB2gHaAAAAAAABAAIB2QHaAAEAAAEzAAEABAABAikAAQABAdoAAQAAATMAAQAEAAICKQIpAAEAAAABAAABMwABAAAAAQAIAAIADAADAikCKQFxAAEAAwHHAdkB2gAGAAAAAQAIAAEAfAADAAwAIABUAAEABAABAikAAQABAdoAAQAAATUAAwAIABYAJAABAccAAQACAUkB2gAAAAAAAQADAUkB2gHaAAAAAAABAAIBSQHaAAEAAAE1AAEABAACAikCKQABAAAAAQAAATUAAQAAAAEACAACAAwAAwIpAikBaAABAAMBSQHHAdoABgAAAAEACAABAIYAAgAKAE4ABAAKABgAJgA0AAEB2wABAAIB3gHeAAAAAAABAAMB3gHeAd4AAAAAAAEAAwHeAd4B2gAAAAAAAQACAd4B3gABAAABNwACAAYAFgACAikCKQABAAAAAQAAATcAAQIpAAEAAQHeAAEAAAE4AAEAAAABAAgAAgAKAAICKQGsAAEAAgHbAd4AAQAAAAEACAABAAYASwABAAEB3gAGAAAAAQAIAAEBrAACAAoARgAEAAoAFgAiAC4AAQFJAAEAAQHeAAAAAAABAAIB3gHeAAAAAAABAAIB3gHaAAAAAAABAAEB3gABAAABOgABAAQAAQIpAAEAAAABAAABOgABAAAAAQAIAAIBTAACAikA8AAGAAAAAQAIAAEAzgACAAoAHgABAAQAAgIpAikAAQAAAAEAAAE8AAQACgAYACYANgABAd4AAQACAd4B2gAAAAAAAQADAd4B2gHaAAAAAQIpAAEAAQHaAAEAAAE8AAAAAQACAd4B2gABAAABPAABAAAAAQAIAAIAYgACAbMCKQAGAAAAAQAIAAEAUAACAAoAHAABAAQAAQIpAAEAAAABAAABPgADAAgGogAUAAEB3gABAAEB2gAAAAAAAQABAdoAAQAAAT4AAQAAAAEACAACAAoAAgGxAikAAQACAdoB3gAGAAAAAQAIAAEAXAACAAoAHAABAAQAAQIpAAEAAAABAAABQAADAAgAFAAgAAEB3gABAAEBSQAAAAAAAQACAUkBSQAAAAAAAQABAUkAAQAAAUAAAQAAAAEACAACAAoAAgGvAikAAQACAUkB3gAGAAAAAQAIAAEAXAACAAoAHAABAAQAAQIpAAEAAAABAAABQgADAAgAFAAgAAEB3gABAAEBvgAAAAAAAQACAb4BvgAAAAAAAQABAb4AAQAAAUIAAQAAAAEACAACAAoAAgGwAikAAQACAb4B3gAGAAAAAQAIAAEAUAACAAoAHAABAAQAAQIpAAEAAAABAAABRAADAAgI2AAUAAEB3wABAAEB2QAAAAAAAQABAdkAAQAAAUQAAQAAAAEACAACAAoAAgG0AikAAQACAdkB3wAGAAAAAQAIAAEAfAADAAwAIAA0AAEABAABAikAAQABAdoAAQAAAUYAAQAEAAICKQIpAAEAAAABAAABRgADAAgAFgAkAAEB2wABAAIBzwHaAAAAAAABAAMBzwHaAdoAAAAAAAEAAgHPAdoAAQAAAUYAAQAAAAEACAACAAwAAwIpAZoCKQABAAMBzwHaAdsABgAAAAEACAABAFwAAgAKABwAAQAEAAECKQABAAAAAQAAAUgAAwAIABQAIAABAdsAAQABAc8AAAAAAAEAAgHPAc8AAAAAAAEAAQHPAAEAAAFIAAEAAAABAAgAAgAKAAIBmQIpAAEAAgHPAdsABgAAAAEACAABAFAAAgAKACwAAwAIBCIAFAABAc8AAQABAdoAAAAAAAEAAQHaAAEAAAFKAAEABAABAikAAQAAAAEAAAFKAAEAAAABAAgAAgAKAAICKQFzAAEAAgHPAdoABgAAAAEACAABAHwAAwAMACAANAABAAQAAQIpAAEAAQHaAAEAAAFMAAEABAACAikCKQABAAAAAQAAAUwAAwAIABYAJAABAdsAAQACAdUB2gAAAAAAAQADAdUB2gHaAAAAAAABAAIB1QHaAAEAAAFMAAEAAAABAAgAAgAMAAMCKQGdAikAAQADAdUB2gHbAAYAAAABAAgAAQBcAAIACgAcAAEABAABAikAAQAAAAEAAAFOAAMACAAUACAAAQHbAAEAAQHVAAAAAAABAAIB1QHVAAAAAAABAAEB1QABAAABTgABAAAAAQAIAAIACgACAZwCKQABAAIB1QHbAAYAAAABAAgAAQBQAAIACgAsAAMACALIABQAAQHVAAEAAQHaAAAAAAABAAEB2gABAAABUAABAAQAAQIpAAEAAAABAAABUAABAAAAAQAIAAIACgACAikBdgABAAIB1QHaAAYAAAABAAgAAQB8AAMADAAgADQAAQAEAAECKQABAAEB2gABAAABUgABAAQAAgIpAikAAQAAAAEAAAFSAAMACAAWACQAAQHbAAEAAgE6AdoAAAAAAAEAAwE6AdoB2gAAAAAAAQACAToB2gABAAABUgABAAAAAQAIAAIADAADAikBlAIpAAEAAwE6AdoB2wAGAAAAAQAIAAEAXAACAAoAHAABAAQAAQIpAAEAAAABAAABVAADAAgAFAAgAAEB2wABAAEBOgAAAAAAAQACAToBOgAAAAAAAQABAToAAQAAAVQAAQAAAAEACAACAAoAAgGTAikAAQACAToB2wAGAAAAAQAIAAEAUAACAAoALAADAAgBbgAUAAEBOgABAAEB2gAAAAAAAQABAdoAAQAAAVYAAQAEAAECKQABAAAAAQAAAVYAAQAAAAEACAACAAoAAgIpARMAAQACAToB2gAGAAAAAQAIAAEAfAADAAwAIAA0AAEABAABAikAAQABAdoAAQAAAVgAAQAEAAICKQIpAAEAAAABAAABWAADAAgAFgAkAAEB2wABAAIBQwHaAAAAAAABAAMBQwHaAdoAAAAAAAEAAgFDAdoAAQAAAVgAAQAAAAEACAACAAwAAwIpAa4CKQABAAMBQwHaAdsABgAAAAEACAABAFwAAgAKABwAAQAEAAECKQABAAAAAQAAAVoAAwAIABQAIAABAdsAAQABAUMAAAAAAAEAAgFDAUMAAAAAAAEAAQFDAAEAAAFaAAEAAAABAAgAAgAKAAIBrQIpAAEAAgFDAdsABgAAAAEACAABAFwAAgAKADgAAwAIABQAIAABAUMAAQABAdoAAAAAAAEAAgHaAdoAAAAAAAEAAQHaAAEAAAFcAAEABAABAikAAQAAAAEAAAFcAAEAAAABAAgAAgAKAAICKQElAAEAAgFDAdoABgAAAAEACAABAFwAAgAKADgAAwAIABQAIAABAUAAAQABAVAAAAAAAAEAAgFQAVAAAAAAAAEAAQFQAAEAAAFeAAEABAABAikAAQAAAAEAAAFeAAEAAAABAAgAAgAKAAICKQEWAAEAAgFAAVAABgAAAAEACAABAFwAAgAKADgAAwAIABQAIAABAUAAAQABAVIAAAAAAAEAAgFSAVIAAAAAAAEAAQFSAAEAAAFgAAEABAABAikAAQAAAAEAAAFgAAEAAAABAAgAAgAKAAICKQEXAAEAAgFAAVIABgAAAAEACAABAFwAAgAKADgAAwAIABQAIAABAUAAAQABAU4AAAAAAAEAAgFOAU4AAAAAAAEAAQFOAAEAAAFiAAEABAABAikAAQAAAAEAAAFiAAEAAAABAAgAAgAKAAICKQEVAAEAAgFAAU4ABgAAAAEACAABAFwAAgAKABwAAQAEAAECKQABAAAAAQAAAWQAAwAIABQAIAABAUAAAQABATYAAAAAAAEAAgE2ATYAAAAAAAEAAQE2AAEAAAFkAAEAAAABAAgAAgAKAAIBGgIpAAEAAgE2AUAABgAAAAEACAABAGoAAgAKAEYABAAKABYAIgAuAAEBQAABAAEBTQAAAAAAAQACAU0BTQAAAAAAAQACAU0BTgAAAAAAAQABAU0AAQAAAWYAAQAEAAECKQABAAAAAQAAAWYAAQAAAAEACAACAAoAAgIpAR8AAQACAUABTQAGAAAAAQAIAAEAXAACAAoAHAABAAQAAQIpAAEAAAABAAABaAADAAgAFAAgAAEBQAABAAEBNAAAAAAAAQACATQBNAAAAAAAAQABATQAAQAAAWgAAQAAAAEACAACAAoAAgEZAikAAQACATQBQAAGAAAAAQAIAAEAXAACAAoAHAABAAQAAQIpAAEAAAABAAABagADAAgAFAAgAAEBQAABAAEBMQAAAAAAAQACATEBMQAAAAAAAQABATEAAQAAAWoAAQAAAAEACAACAAoAAgEYAikAAQACATEBQAAGAAAAAQAIAAEAXAACAAoAOAADAAgAFAAgAAEBQAABAAEB2QAAAAAAAQACAdkB2QAAAAAAAQABAdkAAQAAAWwAAQAEAAECKQABAAAAAQAAAWwAAQAAAAEACAACAAoAAgIpAR4AAQACAUAB2QAGAAAAAQAIAAEAfAADAAwAQABUAAMACAAWACQAAQFAAAEAAgFNAU4AAAAAAAEAAwFNAU4BTgAAAAAAAQACAU0BTgABAAABbgABAAQAAQIpAAEAAQFOAAEAAAFuAAEABAACAikCKQABAAAAAQAAAW4AAQAAAAEACAACAAwAAwIpAikBIAABAAMBQAFNAU4ABgAAAAEACAABAFwAAgAKABwAAQAEAAECKQABAAAAAQAAAXAAAwAIABQAIAABAVMAAQABAUAAAAAAAAEAAgFAAUAAAAAAAAEAAQFAAAEAAAFwAAEAAAABAAgAAgAKAAIA+QIpAAEAAgFAAVMABgAAAAIACgAcAAMAAQB6AAEAegAAAAEAAAFyAAMAAQASAAEAaAAAAAEAAAFyAAIAAgABAC0AAAAvAD0ALQAGAAAAAgAKABwAAwAAAAEAPAABACQAAQAAAXQAAwABABIAAQAqAAAAAQAAAXQAAgABAiUCKAAAAAEAAAABAAgAAQAGAAUAAgABAiACIwAAAAEAAAABAAgAAQAGAAUAAQABAFMABgAAAAEACAABAEoAAQAIAAIABgAWAAEAXQABAAEAXQABAAABewABAB4AAQABAB4AAQAAAXwAAQAAAAEACAABABQADwABAAAAAQAIAAEABgAQAAEAAQE4AAEAAAABAAgAAQDoADIAAQAAAAEACAACABwACwDRANIA0wDUANUA1gDXANgA2QDaAeMAAgACAJUAngAAAdUB1QAKAAEAAAABAAgAAQAG/3YAAQABAUMAAQAAAAEACAABAJIAGgAGAAAAAgAKACIAAwABABIAAQBCAAAAAQAAAYMAAQABALkAAwABABIAAQAqAAAAAQAAAYMAAgABAKUArgAAAAEAAAABAAgAAQAG//YAAgABAK8AuAAAAAYAAAACAAoAJAADAAEALAABABIAAAABAAABhQABAAIAAQA+AAMAAQASAAEAHAAAAAEAAAGFAAIAAQCVAJ4AAAABAAIAIgBhAAEAAAABAAgAAgAOAAQAkgCTAJIAkwABAAQAAQAiAD4AYQAEAAAAAQAIAAEAFAABAAgAAQAEAcsAAwBhAS8AAQABACAAAQAAAAEACAACABIABgFGAUgCJQImAicCKAABAAYBMQFHAiACIQIiAiMAAQAAAAEACAABAAYACgABAAEAlQABAAAAAQAIAAIAIAANADwAhQCEAHwAhgCKAIsAjACNAI4AhwCIAIkAAQANAB0AUABcAF0AawBvAHAAcQByAHMAdwB4AHkAAQAAAAEACAACABgACQA7AI8AgQCCAH0AgwCHAIgAiQABAAkANgBQAF0AXgBuAHUAdwB4AHkAAQAAAAEACAACAA4ABAEtAS4BuwG8AAEABAELAQwBegF7AAEAAAABAAgAAgAKAAIAkACRAAEAAgBQAIUAAQAAAAEACAABAFAAHwABAAAAAQAIAAEABgAPAAEAAQBuAAEAAAABAAgAAQAGAC0AAQABAFEAAQAAAAEACAABAAYAJQABAAEAWgABAAAAAQAIAAEABgAkAAEAAQBdAAEAAAABAAgAAQAGACQAAQABAF4AAQAAAAEACAACAAoAAgA7AIMAAQACADYAdQABAAAAAQAIAAIACgACADwAhAABAAIAHQBcAAEAAAABAAgAAQC0ADUAAQAAAAEACAABAAYAGwABAAEAawABAAAAAQAIAAEABgAQAAEAAwB3AHgAeQABAAAAAQAIAAEABgAbAAIAAQBvAHMAAAABAAAAAQAIAAIAEAAFAbUBtgG3AdIB0wABAAUBcwGZAZoBzQHPAAEAAAABAAgAAgAOAAQBuAG5AboBzAABAAQBZAFlAWYBvwABAAAAAQAIAAEABgASAAEAAQArAAEAAAABAAgAAQAGAD8AAQABAFAAAQAAAAEACAACACQADwCgAKEAogC9AL4AvwDAAMEAwgDbANwA3QDeAN8A4AABAA8AlwCbAJ4ApwCrAK4AsQC1ALgAyQDNANAA0wDXANoAAQAAAAEACAACABAABQCjAMMAxADhAOIAAQAFAJ0ArQC3AM8A2QABAAAAAQAIAAIAEAAFAKQAxQDGAOMA5AABAAUAmgCqALQAzADWAAA=',
	SemiBold = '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fxR/HX8mfy9/OH9Bf0p/U39TAAAAAQAAAAJOFBIMfKNfDzz1AA8D6AAAAADgCrfqAAAAAOLaY6z5P/5wAv0EkQAAAAYAAgAAAAAAAAJYAFoCWAArAlgAKwJYACsCWAArAlgAKwJYACsCWAArAlgAKwJYABUCWABVAlgAVAJYAFQCWABTAlgACgJYAF4CWABeAlgAXgJYAF4CWABeAlgAWAJYAFACWABVAlgAYgJYAGICWABiAlgAYgJYAGICWAAmAlgAVAJYAH4CWAA/AlgAUQJYAFECWABQAlgAUAJYAFACWABQAlgAUAJYAB0CWABQAlgAVAJYAFQCWABKAlgAVQJYAEECWABSAlgAMwJYAFECWABRAlgAUQJYAFECWABRAlgAKwJYABECWAAiAlgAHQJYAB0CWABSAlgAFQJYAFUCWABQAlgAPgJYAD4CWAA+AlgAPgJYAD4CWAA+AlgAPgJYAB4CWABUAlgAUQJYAFECWABPAlgAPQJYAE0CWABNAlgATQJYAE0CWABNAlgANAJYAFACWABUAlgAUQJYAFECWABRAlgAUQJYAFECWABRAlgAUQJYAFECWABRAlgAWQJYAB0CWAA1AlgAVAJYAFQCWABNAlgATQJYAE0CWABNAlgATQJYACACWABNAlgAVAJYAFECWABPAlgAaAJYAEsCWABSAlgAKQJYAFICWABSAlgAUgJYAFICWABSAlgALQJYABcCWAArAlgALQJYAC0CWAAtAlgAVAJYAFICWAA9AlgAHQJYAC8CWABQAlgAUAJY//sCWAA1AlgAGwJYAF0CWAA9AlgARQJYAC0CWAAtAlgALQJYAFICWABSAlgAUgJYAFICWABSAlgAHQJYADQCWAA9AlgArAJYALMCWABVAlgASgJYAFYCWABFAlgAQQJYAEECWABEAlgAOgJYAEsCWAA7AlgAOgJYAEoCWABSAlgATgJYAEQCWAA8AlgATgJYAIUCWACUAlgAkQJYAIcCWACNAlgAiQJYAIMCWACQAlgAgwJYAIcCWACFAlgAlAJYAJECWACHAlgAjQJYAIkCWACDAlgAkAJYAIMCWACHAlgAAQJYAAECWAABAlgAAQJYAJgCWACNAlgAfwJYAJgCWACNAlgAfwJYAIMCWACDAlgAhgJYAIYCWACFAlgAlAJYAJECWACHAlgAjQJYAIkCWACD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ABQAFQAWABcAHAAdAB4AHwAgACIAKQArACwALQAvADAANQA2ADcAOAA6AVIBRAFTAd8BTQIhAD4ARgBHAEkASwBQAFEAUgBTAFoAXABdAF4AXwBhAGgAagBrAGwAbgBvAHQAdQB2AHcAegFQAccBUQHeAOYBNQHNAdABzgHRAcgBwQIgAcIAkgFcAd0BwwIjAcQB3ADTANQCIgHgAcABOAIkANIAkwFdALsAugC8ATcABgACAAQACAAFAAcACQAMABMAEAARABIAGwAYABkAGgAOACEAJgAjACQAKAAlAdcAJwA0ADEAMgAzADkAKgBtAEIAPwBAAEQAQQBDAEUASABPAEwATQBOAFkAVQBWAFcASgBgAGUAYgBjAGcAZAHYAGYAcwBwAHEAcgB4AGkAeQFYAVkBVAFaAVYBVwFVAVsByQHKATkBxQHGAWABPgE/AUIBRQC5ATsBPAHqAeQB5gHoAewB7QHrAeUB5wHpAfsB/wIHAgsB/AIAAggCDAIDAgUB/QIBAgkCDQH+AgICCgIOAgQCBgHzAfQB9QHxAfYB7wHwAfIB7rAALCCwAFVYRVkgIEu4AA5RS7AGU1pYsDQbsChZYGYgilVYsAIlYbkIAAgAY2MjYhshIbAAWbAAQyNEsgABAENgQi2wASywIGBmLbACLCMhIyEtsAMsIGSzAxQVAEJDsBNDIGBgQrECFENCsSUDQ7ACQ1R4ILAMI7ACQ0NhZLAEUHiyAgICQ2BCsCFlHCGwAkNDsg4VAUIcILACQyNCshMBE0NgQiOwAFBYZVmyFgECQ2BCLbAELLADK7AVQ1gjISMhsBZDQyOwAFBYZVkbIGQgsMBQsAQmWrIoAQ1DRWNFsAZFWCGwAyVZUltYISMhG4pYILBQUFghsEBZGyCwOFBYIbA4WVkgsQENQ0VjRWFksChQWCGxAQ1DRWNFILAwUFghsDBZGyCwwFBYIGYgiophILAKUFhgGyCwIFBYIbAKYBsgsDZQWCGwNmAbYFlZWRuwAiWwDENjsABSWLAAS7AKUFghsAxDG0uwHlBYIbAeS2G4EABjsAxDY7gFAGJZWWRhWbABK1lZI7AAUFhlWVkgZLAWQyNCWS2wBSwgRSCwBCVhZCCwB0NQWLAHI0KwCCNCGyEhWbABYC2wBiwjISMhsAMrIGSxB2JCILAII0KwBkVYG7EBDUNFY7EBDUOwBWBFY7AFKiEgsAhDIIogirABK7EwBSWwBCZRWGBQG2FSWVgjWSFZILBAU1iwASsbIbBAWSOwAFBYZVktsAcssAlDK7IAAgBDYEItsAgssAkjQiMgsAAjQmGwAmJmsAFjsAFgsAcqLbAJLCAgRSCwDkNjuAQAYiCwAFBYsEBgWWawAWNgRLABYC2wCiyyCQ4AQ0VCKiGyAAEAQ2BCLbALLLAAQyNEsgABAENgQi2wDCwgIEUgsAErI7AAQ7AEJWAgRYojYSBkILAgUFghsAAbsDBQWLAgG7BAWVkjsABQWGVZsAMlI2FERLABYC2wDSwgIEUgsAErI7AAQ7AEJWAgRYojYSBksCRQWLAAG7BAWSOwAFBYZVmwAyUjYUREsAFgLbAOLCCwACNCsw0MAANFUFghGyMhWSohLbAPLLECAkWwZGFELbAQLLABYCAgsA9DSrAAUFggsA8jQlmwEENKsABSWCCwECNCWS2wESwgsBBiZrABYyC4BABjiiNhsBFDYCCKYCCwESNCIy2wEixLVFixBGREWSSwDWUjeC2wEyxLUVhLU1ixBGREWRshWSSwE2UjeC2wFCyxABJDVVixEhJDsAFhQrARK1mwAEOwAiVCsQ8CJUKxEAIlQrABFiMgsAMlUFixAQBDYLAEJUKKiiCKI2GwECohI7ABYSCKI2GwECohG7EBAENgsAIlQrACJWGwECohWbAPQ0ewEENHYLACYiCwAFBYsEBgWWawAWMgsA5DY7gEAGIgsABQWLBAYFlmsAFjYLEAABMjRLABQ7AAPrIBAQFDYEItsBUsALEAAkVUWLASI0IgRbAOI0KwDSOwBWBCIGC3GBgBABEAEwBCQkKKYCCwFCNCsAFhsRQIK7CLKxsiWS2wFiyxABUrLbAXLLEBFSstsBgssQIVKy2wGSyxAxUrLbAaLLEEFSstsBsssQUVKy2wHCyxBhUrLbAdLLEHFSstsB4ssQgVKy2wHyyxCRUrLbArLCMgsBBiZrABY7AGYEtUWCMgLrABXRshIVktsCwsIyCwEGJmsAFjsBZgS1RYIyAusAFxGyEhWS2wLSwjILAQYmawAWOwJmBLVFgjIC6wAXIbISFZLbAgLACwDyuxAAJFVFiwEiNCIEWwDiNCsA0jsAVgQiBgsAFhtRgYAQARAEJCimCxFAgrsIsrGyJZLbAhLLEAICstsCIssQEgKy2wIyyxAiArLbAkLLEDICstsCUssQQgKy2wJiyxBSArLbAnLLEGICstsCgssQcgKy2wKSyxCCArLbAqLLEJICstsC4sIDywAWAtsC8sIGCwGGAgQyOwAWBDsAIlYbABYLAuKiEtsDAssC8rsC8qLbAxLCAgRyAgsA5DY7gEAGIgsABQWLBAYFlmsAFjYCNhOCMgilVYIEcgILAOQ2O4BABiILAAUFiwQGBZZrABY2AjYTgbIVktsDIsALEAAkVUWLEOBkVCsAEWsDEqsQUBFUVYMFkbIlktsDMsALAPK7EAAkVUWLEOBkVCsAEWsDEqsQUBFUVYMFkbIlktsDQsIDWwAWAtsDUsALEOBkVCsAFFY7gEAGIgsABQWLBAYFlmsAFjsAErsA5DY7gEAGIgsABQWLBAYFlmsAFjsAErsAAWtAAAAAAARD4jOLE0ARUqIS2wNiwgPCBHILAOQ2O4BABiILAAUFiwQGBZZrABY2CwAENhOC2wNywuFzwtsDgsIDwgRyCwDkNjuAQAYiCwAFBYsEBgWWawAWNgsABDYbABQ2M4LbA5LLECABYlIC4gR7AAI0KwAiVJiopHI0cjYSBYYhshWbABI0KyOAEBFRQqLbA6LLAAFrAXI0KwBCWwBCVHI0cjYbEMAEKwC0MrZYouIyAgPIo4LbA7LLAAFrAXI0KwBCWwBCUgLkcjRyNhILAGI0KxDABCsAtDKyCwYFBYILBAUVizBCAFIBuzBCYFGllCQiMgsApDIIojRyNHI2EjRmCwBkOwAmIgsABQWLBAYFlmsAFjYCCwASsgiophILAEQ2BkI7AFQ2FkUFiwBENhG7AFQ2BZsAMlsAJiILAAUFiwQGBZZrABY2EjICCwBCYjRmE4GyOwCkNGsAIlsApDRyNHI2FgILAGQ7ACYiCwAFBYsEBgWWawAWNgIyCwASsjsAZDYLABK7AFJWGwBSWwAmIgsABQWLBAYFlmsAFjsAQmYSCwBCVgZCOwAyVgZFBYIRsjIVkjICCwBCYjRmE4WS2wPCywABawFyNCICAgsAUmIC5HI0cjYSM8OC2wPSywABawFyNCILAKI0IgICBGI0ewASsjYTgtsD4ssAAWsBcjQrADJbACJUcjRyNhsABUWC4gPCMhG7ACJbACJUcjRyNhILAFJbAEJUcjRyNhsAYlsAUlSbACJWG5CAAIAGNjIyBYYhshWWO4BABiILAAUFiwQGBZZrABY2AjLiMgIDyKOCMhWS2wPyywABawFyNCILAKQyAuRyNHI2EgYLAgYGawAmIgsABQWLBAYFlmsAFjIyAgPIo4LbBALCMgLkawAiVGsBdDWFAbUllYIDxZLrEwARQrLbBBLCMgLkawAiVGsBdDWFIbUFlYIDxZLrEwARQrLbBCLCMgLkawAiVGsBdDWFAbUllYIDxZIyAuRrACJUawF0NYUhtQWVggPFkusTABFCstsEMssDorIyAuRrACJUawF0NYUBtSWVggPFkusTABFCstsEQssDsriiAgPLAGI0KKOCMgLkawAiVGsBdDWFAbUllYIDxZLrEwARQrsAZDLrAwKy2wRSywABawBCWwBCYgICBGI0dhsAwjQi5HI0cjYbALQysjIDwgLiM4sTABFCstsEYssQoEJUKwABawBCWwBCUgLkcjRyNhILAGI0KxDABCsAtDKyCwYFBYILBAUVizBCAFIBuzBCYFGllCQiMgR7AGQ7ACYiCwAFBYsEBgWWawAWNgILABKyCKimEgsARDYGQjsAVDYWRQWLAEQ2EbsAVDYFmwAyWwAmIgsABQWLBAYFlmsAFjYbACJUZhOCMgPCM4GyEgIEYjR7ABKyNhOCFZsTABFCstsEcssQA6Ky6xMAEUKy2wSCyxADsrISMgIDywBiNCIzixMAEUK7AGQy6wMCstsEkssAAVIEewACNCsgABARUUEy6wNiotsEossAAVIEewACNCsgABARUUEy6wNiotsEsssQABFBOwNyotsEwssDkqLbBNLLAAFkUjIC4gRoojYTixMAEUKy2wTiywCiNCsE0rLbBPLLIAAEYrLbBQLLIAAUYrLbBRLLIBAEYrLbBSLLIBAUYrLbBTLLIAAEcrLbBULLIAAUcrLbBVLLIBAEcrLbBWLLIBAUcrLbBXLLMAAABDKy2wWCyzAAEAQystsFksswEAAEMrLbBaLLMBAQBDKy2wWyyzAAABQystsFwsswABAUMrLbBdLLMBAAFDKy2wXiyzAQEBQystsF8ssgAARSstsGAssgABRSstsGEssgEARSstsGIssgEBRSstsGMssgAASCstsGQssgABSCstsGUssgEASCstsGYssgEBSCstsGcsswAAAEQrLbBoLLMAAQBEKy2waSyzAQAARCstsGosswEBAEQrLbBrLLMAAAFEKy2wbCyzAAEBRCstsG0sswEAAUQrLbBuLLMBAQFEKy2wbyyxADwrLrEwARQrLbBwLLEAPCuwQCstsHEssQA8K7BBKy2wciywABaxADwrsEIrLbBzLLEBPCuwQCstsHQssQE8K7BBKy2wdSywABaxATwrsEIrLbB2LLEAPSsusTABFCstsHcssQA9K7BAKy2weCyxAD0rsEErLbB5LLEAPSuwQistsHossQE9K7BAKy2weyyxAT0rsEErLbB8LLEBPSuwQistsH0ssQA+Ky6xMAEUKy2wfiyxAD4rsEArLbB/LLEAPiuwQSstsIAssQA+K7BCKy2wgSyxAT4rsEArLbCCLLEBPiuwQSstsIMssQE+K7BCKy2whCyxAD8rLrEwARQrLbCFLLEAPyuwQCstsIYssQA/K7BBKy2whyyxAD8rsEIrLbCILLEBPyuwQCstsIkssQE/K7BBKy2wiiyxAT8rsEIrLbCLLLILAANFUFiwBhuyBAIDRVgjIRshWVlCK7AIZbADJFB4sQUBFUVYMFktAEu4AMhSWLEBAY5ZsAG5CAAIAGNwsQAHQrYAAEExIQUAKrEAB0JADE4ERgQ2CCYIGAcFCiqxAAdCQAxSAkoCPgYuBh8FBQoqsQAMQr4TwBHADcAJwAZAAAUACyqxABFCvgBAAEAAQABAAEAABQALKrkAAwAARLEkAYhRWLBAiFi5AAMAZESxKAGIUVi4CACIWLkAAwAARFkbsScBiFFYugiAAAEEQIhjVFi5AAMAAERZWVlZWUAMUAJIAjgGKAYaBQUOKrgB/4WwBI2xAgBEswVkBgBERAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAbABsAF8AXwLaAAACJgAA/0wC5P/2AjD/9/9MAGwAbABfAF8C2gAAAtoCJgAA/0wC5P/2AuQCL//3/0wAbABsAF8AXwLaAAAC2gImAAD/TALk//YDDgIw//f/TABPAE8ARwBHATv/ewFA/3YATwBPAEcARwM+AX4DQwF5AAAAFAD2AAMAAQQJAAAAvAAAAAMAAQQJAAEALgC8AAMAAQQJAAIADgDqAAMAAQQJAAMAPgD4AAMAAQQJAAQALgC8AAMAAQQJAAUAVAE2AAMAAQQJAAYALAGKAAMAAQQJAAcAYgG2AAMAAQQJAAgAEgIYAAMAAQQJAAkASgIqAAMAAQQJAAsAMgJ0AAMAAQQJAAwAMgJ0AAMAAQQJAA0BIgKmAAMAAQQJAA4ANgPIAAMAAQQJABAAHAP+AAMAAQQJABEAEAQaAAMAAQQJAQAAKAQqAAMAAQQJAQEAJgRSAAMAAQQJAQIALgR4AAMAAQQJAQMAGASmAEMAbwBwAHkAcgBpAGcAaAB0ACAAMgAwADIAMAAgAFQAaABlACAASgBlAHQAQgByAGEAaQBuAHMAIABNAG8AbgBvACAAUAByAG8AagBlAGMAdAAgAEEAdQB0AGgAbwByAHMAIAAoAGgAdAB0AHAAcwA6AC8ALwBnAGkAdABoAHUAYgAuAGMAbwBtAC8ASgBlAHQAQgByAGEAaQBuAHMALwBKAGUAdABCAHIAYQBpAG4AcwBNAG8AbgBvACkASgBlAHQAQgByAGEAaQBuAHMAIABNAG8AbgBvACAAUwBlAG0AaQBCAG8AbABkAFIAZQBnAHUAbABhAHIAMgAuADMAMAA1ADsASgBCADsASgBlAHQAQgByAGEAaQBuAHMATQBvAG4AbwAtAFMAZQBtAGkAQgBvAGwAZABWAGUAcgBzAGkAbwBuACAAMgAuADMAMAA1ADsAIAB0AHQAZgBhAHUAdABvAGgAaQBuAHQAIAAoAHYAMQAuADgALgA0AC4ANwAtADUAZAA1AGIAKQBKAGUAdABCAHIAYQBpAG4AcwBNAG8AbgBvAC0AUwBlAG0AaQBCAG8AbABkAEoAZQB0AEIAcgBhAGkAbgBzACAATQBvAG4AbwAgAGkAcwAgAGEAIAB0AHIAYQBkAGUAbQBhAHIAawAgAG8AZgAgAEoAZQB0AEIAcgBhAGkAbgBzACAAcwAuAHIALgBvAC4ASgBlAHQAQgByAGEAaQBuAHMAUABoAGkAbABpAHAAcAAgAE4AdQByAHUAbABsAGkAbgAsACAASwBvAG4AcwB0AGEAbgB0AGkAbgAgAEIAdQBsAGUAbgBrAG8AdgBoAHQAdABwAHMAOgAvAC8AdwB3AHcALgBqAGUAdABiAHIAYQBpAG4AcwAuAGMAbwBtAFQAaABpAHMAIABGAG8AbgB0ACAAUwBvAGYAdAB3AGEAcgBlACAAaQBzACAAbABpAGMAZQBuAHMAZQBkACAAdQBuAGQAZQBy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AAIACgAeAAIjYAAGAAAAAQABAccAAQAAACoAAQAEAAECKQABAAAAAQAAACoAAQAAAAEACAACAAoAAgIpAPcAAQACAVIBxwAGAAAAAQAIAAEAQgACAAoAHAABAAQAAQIpAAEAAAABAAAALAACFFYABgAAAAEAAQFTAAEAAAAsAAEAAAABAAgAAgAKAAIBagIpAAEAAgFTAccABgAAAAEACAABAIoAAgAKAGYACAASMLYAHgAqADYAQgzCAE4AAQFSAAEAAQHbAAAAAAABAAIB2wHVAAAAAAABAAIB2wE6AAAAAAABAAIB2wHPAAAAAAABAAIB2wFDAAAAAAABAAEB2wABAAAALgABAAQAAQIpAAEAAAABAAAALgABAAAAAQAIAAIACgACAikA+AABAAIBUgHbAAYAAAABAAgAAQBQAAIACgAsAAMACCIWABQAAQFQAAEAAQHHAAAAAAABAAEBxwABAAAAMAABAAQAAQIpAAEAAAABAAAAMAABAAAAAQAIAAIACgACAikA9QABAAIBUAHHAAYAAAACAAoAIAADAAIJlgB6AAFByAABAHoAAQAAADIAAwABAGQAAQBeAAJBsgBkAAEAAAAyAAEAAAABAAgAAgBkAAIBKgIpAAYAAAACAAoAIAADAAIJTgAyAAEALAABADIAAQAAADQAAwABABwAAUFqAAIAFgAcAAEAAAA0AAEAAQFEAAEABADlAS8BOAE5AAEAAAABAAgAAgAKAAICKQEpAAEAAgFDAUQABgAAAAEACAABQSAAAQAIAAUDQjrGAAwAGAAmAAAAAQACAUMB2QAAAAECKQABAAAAAQAAADYAAAABAAEBQwABAAAANwABAAAAAQAIAAFA3P/jAAYAAAABAAgAAUDOAAEACAAFAAwAGgAoADgASAABAUMAAQACAUMBQwAAAAAAAQADAUMBQwFDAAAAAgIpAikAAQAAAAEAAAA5AAECKQABAAEBQwABAAAAOgAAAAEAAgFDAUMAAQAAADoAAQAAAAEACAABQGb/5QABAAAAAQAIAAFAWADmAAYAAAABAAgAASdEAAIACgAuAAQAChh2PbYAFgABAUMAAQABAdkAAAAAAAEAAQHZAAEAAAA8AAEABAABAikAAQAAAAEAAAA8AAEAAAABAAgAAib8AAICKQEjAAYAAAABAAgAASbqAAIACgBEAAUADCaCJqAAGgAqAAEBQwABAAIBQwHZAAAAAQIpAAEAAQHZAAEAAAA+AAAAAQACAUMB2QABAAAAPgABAAQAAgIpAikAAQAAAAEAAAA+AAEAAAABAAgAAiaKAAICKQEnAAYAAAABAAgAASZ4AAIACgAwAAMACBayABYAAQFDAAEAAgHZAdkAAAAAAAEAAgHZAdkAAQAAAEAAAgAGABYAAgIpAikAAQAAAAEAAABAAAECKQABAAEB2QABAAAAQQABAAAAAQAIAAImGgACAikBJAAGAAAAAQAIAAEBjgACAAoAHAABAAQAAQIpAAEAAAABAAAAQwAGAA4AGjdGACYAMgA+AAEBQwABAAEBOgAAAAEBOgABAAEBOgAAAAAAAQACAToBQwAAAAAAAQACAToBLwAAAAAAAQABAToAAQAAAEMAAQAAAAEACAACAR4AAgEhAikABgAAAAEACAABAQwAAgAKADAAAgAGABYAAgIpAikAAQAAAAEAAABFAAECKQABAAEBOgABAAAARgAGAA4BAAEOABwAKgA4AAEBQwABAAIBOgE6AAAAAAABAAMBOgE6AUMAAAAAAAEAAwE6AToBLwAAAAAAAQACAToBOgABAAAARQABAAAAAQAIAAIAjAACASICKQAGAAAAAQAIAAEAegACAAoAVgAGAA4AGgAmN54AMgA+AAEBOgABAAEBQwAAAAEBQwABAAEBQwAAAAEBLwABAAEBQwAAAAAAAQACAUMBOgAAAAAAAQABAUMAAQAAAEgAAQAEAAECKQABAAAAAQAAAEgAAQAAAAEACAACAAoAAgIpARQAAQACAToBQwAGAAAAAQAIAAEAfAABAAgABQAMABoAKAA4AEgAAQE6AAEAAgE6AToAAAAAAAEAAwE6AToBOgAAAAICKQIpAAEAAAABAAAASgABAikAAQABAToAAQAAAEsAAAABAAIBOgE6AAEAAABLAAEAAAABAAgAAQAU/9gAAQAAAAEACAABAAYA7wABAAEBOgAGAAAAAQAIAAEA6AABAAgABgAOABoz2AAmADIAQAABAdUAAQABAdUAAAABATEAAQABAdUAAAAAAAEAAgHVATEAAAABAikAAQAAAAEAAABNAAAAAQABAdUAAQAAAE4AAQAAAAEACAABAIr/nwAGAAAAAQAIAAEAfAABAAgABQAMABoAKAA4AEgAAQHVAAEAAgHVAdUAAAAAAAEAAwHVAdUB1QAAAAICKQIpAAEAAAABAAAAUAABAikAAQABAdUAAQAAAFEAAAABAAIB1QHVAAEAAABRAAEAAAABAAgAAQAU/6AAAQAAAAEACAABAAYAVAABAAEB1QAGAAAAAQAIAAEgOgACAAoALAADAAg3sAAUAAEBLwABAAEBNgAAAAAAAQABATYAAQAAAFMAAQAEAAECKQABAAAAAQAAAFMAAQAAAAEACAACH/QAAgIpAP0ABgAAAAEACAABANoAAQAIAAUADB+uABgAJAAyAAEBLwABAAEBLwAAAAAAAQACAS8B2wAAAAECKQABAAAAAQAAAFUAAAABAAEBLwABAAAAVgABAAAAAQAIAAEAiv/LAAYAAAABAAgAAQB8AAEACAAFAAwAGgAoADgASAABAS8AAQACAS8BLwAAAAAAAQADAS8BLwEvAAAAAgIpAikAAQAAAAEAAABYAAECKQABAAEBLwABAAAAWQAAAAEAAgEvAS8AAQAAAFkAAQAAAAEACAABABT/zAABAAAAAQAIAAEABgD6AAEAAQEvAAYAAAABAAgAAQB2AAIACgBQAAQACgAYACYANgABAS8AAQACAS8B2wAAAAAAAQADAS8B2wHbAAAAAQIpAAEAAQHbAAEAAABbAAAAAQACAS8B2wABAAAAWwABAAQAAgIpAikAAQAAAAEAAABbAAEAAAABAAgAAgAKAAICKQD8AAEAAgEvAdsABgAAAAEACAABAK4AAwAMACIATAABAAQAAQIpAAEAAgFJAUkAAQAAAF0AAgAGABgAAwIpAikCKQABAAAAAQAAAF0AAgIpAikAAQABAUkAAQAAAF4ABAAKABoALAA8AAEB2wABAAMBNAFJAUkAAAACATYBTgABAAMBNAFJAUkAAAAAAAEABAE0AUkBSQFJAAAAAAABAAMBNAFJAUkAAQAAAF0AAQAAAAEACAACAAwAAwIpAZICKQABAAMBNAFJAdsABgAAAAEACAABKBQAAgAKAB4AAQAEAAICKQIpAAEAAAABAAAAYAAEAAoAGAAmADYAAQHbAAEAAgHbAUkAAAAAAAEAAwHbAUkBSQAAAAECKQABAAEBSQABAAAAYAAAAAEAAgHbAUkAAQAAAGAAAQAAAAEACAACJ6gAAgGmAikABgAAAAoAGgAqADoATABgAIAAkACgALAAyAADAAEoMgABKDIAARq6AAAAAwAAAAEoIgACGqoaqgAAAAMAAAABKBIAAxqaADwlQAAAAAMAAAABKAAABBqIACoAKiUuAAAAAwAAAAEn7AAFGnQAFgAWABYlGgAAAAIAAQCVAJ8AAAADAAAAASfMAAIaVCfMAAAAAwAAAAEnvAACGkQYtgAAAAMAAAABJ6wAAho0JNoAAAADAAEAEgABGiQAAAABAAAAYgABAAECKQADAAAAASeEAAEaDAABAAAAYgABAAAAAQAIAAImvAACAYsCKQAGAAAAAQAIAAEAmgADAAwAIgBMAAEABAABAikAAQACAUkBSQABAAAAZAACAAYAGAADAikCKQIpAAEAAAABAAAAZAACAikCKQABAAEBSQABAAAAZQADAAgAGAAoAAEB2wABAAMBQAFJAUkAAAAAAAEABAFAAUkBSQFJAAAAAAABAAMBQAFJAUkAAQAAAGQAAQAAAAEACAACAAwAAwIpAZsCKQABAAMBQAFJAdsABgAAAAEACAABAEIAAgAKABwAAQAEAAECKQABAAAAAQAAAGcAAgbEAAYAAAABAAEB2gABAAAAZwABAAAAAQAIAAIACgACAaQCKQABAAIB2gHbAAYAAAABAAgAARA8AAIACgAcAAEABAABAikAAQAAAAEAAABpAAQACgAWNAIAIgABAdsAAQABATEAAAAAAAEAAgExAdsAAAAAAAEAAQExAAEAAABpAAEAAAABAAgAAg/oAAIBkAIpAAYAAAABAAgAAQ/WAAIACgAeAAEABAABAikAAQABAdsAAQAAAGsABAAKABgAJgA2AAEB2wABAAIBMQHbAAAAAAABAAMBMQHbAdsAAAACAikCKQABAAAAAQAAAGsAAAABAAIBMQHbAAEAAABsAAEAAAABAAgAAg9qAAICKQGRAAYAAAABAAgAASV2AAEACAAII/oj7gASJBIAHgAqADYARAABAdkAAQABAdsAAAAAAAEAAgHbAdkAAAAAAAEAAgHbAd4AAAABAikAAQAAAAEAAABuAAAAAQABAdsAAQAAAG8AAQAAAAEACAABJRT/ygAGAAAAAQAIAAElBgABAAgABQAMJJIAGgAqADoAAQHbAAEAAgHbAdsAAAACAikCKQABAAAAAQAAAHEAAQIpAAEAAQHbAAEAAAByAAAAAQACAdsB2wABAAAAcgABAAAAAQAIAAEkrP/NAAYAAAABAAgAASd8AAIACgBQAAQACgAYACYANgABAdsAAQACAdsB3gAAAAAAAQADAdsB3gHeAAAAAQIpAAEAAQHeAAEAAAB0AAAAAQACAdsB3gABAAAAdAABAAQAAgIpAikAAQAAAAEAAAB0AAEAAAABAAgAAicQAAICKQGpAAYAAAABAAgAAR2gAAMADAAgADQAAQAEAAECKQABAAEB2gABAAAAdgABAAQAAgIpAikAAQAAAAEAAAB2AAQACh3GJUoAGAABAdsAAQACAdkB2gAAAAAAAQACAdkB2gABAAAAdgABAAAAAQAIAAIdPAADAikBogIpAAYAAAABAAgAAQBuAAMADAAgADQAAQAEAAECKQABAAEB2gABAAAAeAABAAQAAgIpAikAAQAAAAEAAAB4AAMACCV0ABYAAQHbAAEAAgFJAdoAAAAAAAEAAgFJAdoAAQAAAHgAAQAAAAEACAACAAwAAwIpAY4CKQABAAMBSQHaAdsABgAAAAEACAABAXwAAgAKAEgAAwAIABoALAADAikCKQIpAAEAAAABAAAAegACAikCKQABAAEBxwABAAAAewABAikAAQACAccBxwABAAAAewADAAgAGAAoAAEB2wABAAMBxwHHAccAAAAAAAEABAHHAccBxwHHAAAAAAABAAMBxwHHAccAAQAAAHoAAQAAAAEACAACAPIAAgGXAikABgAAAAEACAABAOAAAgAKADAAAgAGABYAAgIpAikAAQAAAAEAAAB9AAECKQABAAEBxwABAAAAfgAEAAoAdgAYACYAAQHbAAEAAgHHAccAAAAAAAEAAwHHAccB2gAAAAAAAQACAccBxwABAAAAfQABAAAAAQAIAAIAcgACAZYCKQAGAAAAAQAIAAEAYAACAAoAHAABAAQAAQIpAAEAAAABAAAAgAAEAHQACgAYACQAAAABAAMBxwHHAccAAAAAAAEAAgHHAdoAAAAAAAEAAQHHAAEAAACAAAEAAAABAAgAAgAKAAIBlQIpAAEAAgHHAdsABgAAAAEACAABEaYAAgAKADoABAAKABYSMAAiAAEBSQABAAEBxwAAAAEB2wABAAEBxwAAAAAAAQABAccAAQAAAIIAAQAEAAECKQABAAAAAQAAAIIAAQAAAAEACAACEVIAAgIpAOsABgAAAAEACAABHk4AAgAKADAAAwAIG5YAFgABAUkAAQACAdoB2gAAAAAAAQACAdoB2gABAAAAhAACAAYAFgACAikCKQABAAAAAQAAAIQAAQIpAAEAAQHaAAEAAACFAAEAAAABAAgAAh3wAAICKQDtAAYAAAABAAgAAR3eAAIACgBEAAUR3AAMIrwAGgAqAAEBSQABAAIBSQHaAAAAAQIpAAEAAQHaAAEAAACHAAAAAQACAUkB2gABAAAAhwABAAQAAgIpAikAAQAAAAEAAACHAAEAAAABAAgAAh1+AAICKQDqAAYAAAABAAgAAR1sAAIACgA0AAcG+gAQBxIOtCr6KDoAHAABAUkAAQABAdoAAAAAAAEAAQHaAAEAAACJAAEABAABAikAAQAAAAEAAACJAAEAAAABAAgAAh0eAAICKQDsAAYAAAABAAgAAR0iAAEACAAJBrQqnAbeABQGqCqQACAALAA6AAAAAQACAdoBSQAAAAEB2wABAAEB2gAAAAECKQABAAAAAQAAAIsAAAABAAEB2gABAAAAjAABAAAAAQAIAAEcyv+tAAYAAAABAAgAARy8AAEACAAFAAwZ8AAaACoAOgABAdoAAQACAdoB2gAAAAICKQIpAAEAAAABAAAAjgABAikAAQABAdoAAQAAAI8AAAABAAIB2gHaAAEAAACPAAEAAAABAAgAARxi/7AABgAAAAEACAABGtQAAgAKABwAAQAEAAECKQABAAAAAQAAAJEABQAMLSgUiAF0ABgAAQHaAAEAAQHZAAAAAAABAAEB2QABAAAAkQABAAAAAQAIAAIaigACAYUCKQAGAAAAAQAIAAEISgACAAoAHAABAAQAAQIpAAEAAAABAAAAkwADAAgscgAUAAEB2gABAAEBMQAAAAAAAQABATEAAQAAAJMAAQAAAAEACAACCAQAAgGEAikABgAAAAEACAABAKIAAgAKABwAAQAEAAECKQABAAAAAQAAAJUACAASAB4AKgA2AEIATgBaAGYAAQHaAAEAAQFTAAAAAQHVAAEAAQFTAAAAAQE6AAEAAQFTAAAAAQHPAAEAAQFTAAAAAQFDAAEAAQFTAAAAAQHZAAEAAQFTAAAAAAABAAIBUwFTAAAAAAABAAEBUwABAAAAlQABAAAAAQAIAAIACgACAYMCKQABAAIBUwHaAAYAAAABAAgAAR2qAAIACgAcAAEABAABAikAAQAAAAEAAACXAAYADgAaACYFBCvCADIAAAABAAIB2QHbAAAAAAABAAIB2QHHAAAAAQHbAAEAAQHZAAAAAAABAAEB2QABAAAAlwABAAAAAQAIAAIdRgACAZ4CKQAGAAAAAQAIAAEdNAACAAoAHAABAAQAAQIpAAEAAAABAAAAmQAEAAoAGAAmADYAAAABAAMB2wHZAdkAAAABAdsAAQACAdsB2QAAAAECKQABAAEB2QABAAAAmQAAAAEAAgHbAdkAAQAAAJkAAQAAAAEACAACHMoAAgGnAikABgAAAAEACAABHLgAAgAKADAAAgAGABYAAgIpAikAAQAAAAEAAACbAAECKQABAAEB2QABAAAAnAAFBHYEZgSEBJIADAAAAAEAAgHZAdkAAQAAAJsAAQAAAAEACAACHGQAAgGgAikABgAAAAEACAABAGAAAwAMACAANAABAAQAAQIpAAEAAQHaAAEAAACeAAEABAACAikCKQABAAAAAQAAAJ4AAwoiCjAACAAAAAEAAgHHAdoAAQAAAJ4AAQAAAAEACAACAAwAAwIpAZgCKQABAAMBxwHaAdsABgAAAAEACAABAHYAAgAKAFAABAAKABgAJgA2AAEBTQABAAIBxwFNAAAAAAABAAMBxwFNAU0AAAACAikCKQABAAAAAQAAAKAAAAABAAIBxwFNAAEAAAChAAEABAABAikAAQABAU0AAQAAAKAAAQAAAAEACAACAAoAAgErAikAAQACAU0BxwAGAAAAAQAIAAEB8gACAAoAMgAGAA4CxgK2BEQphAAaAAEBNAABAAEB2QAAAAAAAQABAdkAAQAAAKMAAQAEAAECKQABAAAAAQAAAKMAAQAAAAEACAACAaYAAgIpAQsABgAAAAEACAABAHgAAQAIAAYADgAaACgoYgA4AEYAAQE0AAEAAQE0AAAAAgE2AU4AAQABATQAAAADAdsBNgFOAAEAAQE0AAAAAQIpAAEAAAABAAAApQAAAAEAAQE0AAEAAACmAAEAAAABAAgAAQAU/9UAAQAAAAEACAABAAYA9QABAAEBNAAGAAAAAQAIAAEBDgACAAoARgAFAAwCSgAaAmgALAABATQAAQACAdkB2QAAAAMB2wE2AU4AAQACAdkB2QAAAAAAAQACAdkB2QABAAAAqAACAAYAFgACAikCKQABAAAAAQAAAKgAAQIpAAEAAQHZAAEAAACpAAEAAAABAAgAAgCaAAICKQEMAAYAAAABAAgAAQCIAAIACgAeAAEABAABAikAAQABAdkAAQAAAKsABQAMABoAKgA4AEgAAQHZAAEAAgE0AdkAAAACATYBTgABAAIBNAHZAAAAAAABAAMBNAHZAdkAAAACAikCKQABAAAAAQAAAKsAAAABAAIBNAHZAAEAAACsAAEAAAABAAgAAgAKAAICKQF5AAEAAgE0AdkABgAAAAEACAABFRwAAgAKAHoACQAUACAALAfOADgASABWJBQAYgABAVIAAQABAdoAAAABAdkAAQABAdoAAAABAdoAAQABAdoAAAADAdsBNgFOAAEAAQHaAAAAAgE2AU4AAQABAdoAAAAAAAEAAgHaAdkAAAAAAAEAAQHaAAEAAACuAAEABAABAikAAQAAAAEAAACuAAEAAAABAAgAAhSIAAICKQF9AAYAAAABAAgAARCAAAEACAAHAZ4AEAAgJt4OPgAuADwAAwHbATYBTgABAAEB2QAAAAIBNgFOAAEAAQHZAAAAAQIpAAEAAAABAAAAsAAAAAEAAQHZAAEAAACxAAEAAAABAAgAARAm/6EABgAAAAEACAABEBgAAQAIAAgAEgAgADAAPgBMAFoAagB6AAEB2QABAAIB2QHZAAAAAgE2AU4AAQACAdkB2QAAAAEB2wABAAIB2QHZAAAAAAABAAMB2QHZAdkAAAAAAAEAAwHZAdkB2gAAAAICKQIpAAEAAAABAAAAswABAikAAQABAdkAAQAAALQAAAABAAIB2QHZAAEAAAC0AAEAAAABAAgAAQ9+/6IABgAAAAEACAABBNYAAgAKAB4AAQAEAAECKQABAAEB2QABAAAAtgAFAAwAGgRkACoAOgABAdkAAQACATEB2QAAAAIBNgFOAAEAAgExAdkAAAACAikCKQABAAAAAQAAALYAAAABAAIBMQHZAAEAAAC3AAEAAAABAAgAAgRmAAICKQF4AAYAAAABAAgAAQRUAAIACgA6AAQACgAWJUoAIgABAdkAAQABAdkAAAABATEAAQABAdkAAAAAAAEAAQHZAAEAAAC5AAEABAABAikAAQAAAAEAAAC5AAEAAAABAAgAAgQAAAICKQEEAAYAAAABAAgAAQBQAAIACgAsAAMACCF2ABQAAQExAAEAAQHaAAAAAAABAAEB2gABAAAAuwABAAQAAQIpAAEAAAABAAAAuwABAAAAAQAIAAIACgACAikBBQABAAIBMQHaAAYAAAABAAgAAQBSAAIACgAuAAQAChTyFQoAFgABATEAAQABAdsAAAAAAAEAAQHbAAEAAAC9AAEABAABAikAAQAAAAEAAAC9AAEAAAABAAgAAgAKAAICKQEGAAEAAgExAdsABgAAAAEACAABAbQAAQAIAAUADCPKCagAGAAmAAEBMQABAAEBMQAAAAECKQABAAAAAQAAAL8AAAABAAEBMQABAAAAwAABAAAAAQAIAAEBcP/OAAYAAAABAAgAAQDYAAEACAAEAAoAFgAiADAAAQEyAAEAAQEyAAAAAAABAAIBMgEyAAAAAQIpAAEAAAABAAAAwgAAAAEAAQEyAAEAAADDAAEAAAABAAgAAQCK/9UABgAAAAEACAABAHwAAQAIAAUADAAaACgAOABIAAEBMgABAAIBMgEyAAAAAAABAAMBMgEyATIAAAACAikCKQABAAAAAQAAAMUAAQIpAAEAAQEyAAEAAADGAAAAAQACATIBMgABAAAAxgABAAAAAQAIAAEAFP/WAAEAAAABAAgAAQAGAPcAAQABATIABgAAAAEACAABAHwAAQAIAAUADAAaACgAOABIAAEBMQABAAIBMQExAAAAAAABAAMBMQExATEAAAACAikCKQABAAAAAQAAAMgAAQIpAAEAAQExAAEAAADJAAAAAQACATEBMQABAAAAyQABAAAAAQAIAAEAFP/PAAEAAAABAAgAAQAGAPgAAQABATEABgAAAAEACAABCBoAAgAKADoABAAKILQAFgAiAAEBMQABAAEBNgAAAAAAAQACATYB2gAAAAAAAQABATYAAQAAAMsAAQAEAAECKQABAAAAAQAAAMsAAQAAAAEACAACB8YAAgIpAQIABgAAAAEACAABAHwAAwAMAEAAVAADAAgAFgAkAAEBMQABAAIBNgHaAAAAAAABAAMBNgHaAdoAAAAAAAEAAgE2AdoAAQAAAM0AAQAEAAECKQABAAEB2gABAAAAzQABAAQAAgIpAikAAQAAAAEAAADNAAEAAAABAAgAAgAMAAMCKQIpAQMAAQADATEBNgHaAAYAAAABAAgAAQB2AAIACgBQAAQACgAYACYANgABATEAAQACATEB2QAAAAAAAQADATEB2QHZAAAAAQIpAAEAAQHZAAEAAADPAAAAAQACATEB2QABAAAAzwABAAQAAgIpAikAAQAAAAEAAADPAAEAAAABAAgAAgAKAAICKQEBAAEAAgExAdkABgAAAAEACAABAXoAAgAKAGwABQAMABwALAA+AFAAAQHHAAEAAwHHAccB2gAAAAAAAQAEAccBxwHaAdoAAAACAikCKQABAAEB2gABAAAA0QABAikAAQACAccB2gABAAAA0QAAAAEAAwHHAccB2gABAAAA0QABAAQAAwIpAikCKQABAAAAAQAAANEAAQAAAAEACAACAPAAAgIpAW0ABgAAAAEACAABAN4AAgAKAGAABQAMABoAKAA2AEYAAQHHAAEAAgHHAdoAAAABAdsAAQACAccB2gAAAAAAAQADAccB2gHaAAAAAQIpAAEAAQHaAAEAAADTAAAAAQACAccB2gABAAAA0wABAAQAAgIpAikAAQAAAAEAAADTAAEAAAABAAgAAgBiAAICKQFvAAYAAAABAAgAAQBQAAIACgAsAAMACBxOABQAAQHHAAEAAQHaAAAAAAABAAEB2gABAAAA1QABAAQAAQIpAAEAAAABAAAA1QABAAAAAQAIAAIACgACAikBcgABAAIBxwHaAAYAAAABAAgAAQFSAAIACgAeAAEABAACAikCKQABAAAAAQAAANcABAAKABoAKAA4AAEBxwABAAMBxwFJAUkAAAAAAAEAAwHHAccBSQAAAAECKQABAAEBSQABAAAA1wAAAAEAAgHHAUkAAQAAANcAAQAAAAEACAACAOQAAgFsAikABgAAAAEACAABATQAAgAKAFIABAAKABoAKAA4AAEBxwABAAMBxwHZAdkAAAAAAAEAAwHHAccB2QAAAAECKQABAAEB2QABAAAA2QAAAAEAAgHHAdkAAQAAANkAAQAEAAICKQIpAAEAAAABAAAA2QABAAAAAQAIAAIAxgACAikBbgAGAAAAAQAIAAEAUgACAAoAHAABAAQAAQIpAAEAAAABAAAA2wAEAAoUrgycABYAAQHHAAEAAQFJAAAAAAABAAEBSQABAAAA2wABAAAAAQAIAAIACgACAWcCKQABAAIBSQHHAAYAAAABAAgAAQBSAAIACgAuAAQACgVaHfoAFgABAccAAQABAdkAAAAAAAEAAQHZAAEAAADdAAEABAABAikAAQAAAAEAAADdAAEAAAABAAgAAgAKAAICKQFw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ADAAPAABAUkAAQABAdsAAAABAdsAAQABAdsAAAABAdoAAQABAdsAAAAAAAEAAgHbAdsAAAAAAAEAAQHbAAEAAAEnAAEABAABAikAAQAAAAEAAAEnAAEAAAABAAgAAgB6AAICKQDuAAYAAAABAAgAAQBoAAIACgAwAAMACACgABYAAQFJAAEAAgHbAdsAAAAAAAEAAgHbAdsAAQAAASkAAgAGABYAAgIpAikAAQAAAAEAAAEpAAECKQABAAEB2wABAAABKgABAAAAAQAIAAIACgACAikA7wABAAIBSQHbAAYAAAABAAgAAQCIAAIACgBQAAQACgAYACgANgABAdkAAQACAdsB2wAAAAIBNgFOAAEAAgHbAdsAAAAAAAEAAwHbAdsB2wAAAAAAAQACAdsB2wABAAABLAACAAYAFgACAikCKQABAAAAAQAAASwAAQIpAAEAAQHbAAEAAAEtAAEAAAABAAgAAgAKAAICKQF/AAEAAgHZAdsAAQAAAAEACAABAAYATgABAAEB2wAGAAAAAQAIAAEAfAADAAwAIAA0AAEABAABAikAAQABAccAAQAAAS8AAQAEAAICKQIpAAEAAAABAAABLwADAAgAFgAkAAEB2wABAAIBSQHHAAAAAAABAAMBSQHHAccAAAAAAAEAAgFJAccAAQAAAS8AAQAAAAEACAACAAwAAwIpAY0CKQABAAMBSQHHAdsABgAAAAEACAABAI4AAwAMACAANAABAAQAAgIpAikAAQAAAAEAAAExAAEABAABAikAAQABAccAAQAAATEABAAKABgAKAA2AAEB2wABAAIB2QHHAAAAAgE2AU4AAQACAdkBxwAAAAAAAQADAdkBxwHHAAAAAAABAAIB2QHHAAEAAAExAAEAAAABAAgAAgAMAAMBnwIpAikAAQADAccB2QHbAAYAAAABAAgAAQB8AAMADABAAFQAAwAIABYAJAABAccAAQACAdkB2gAAAAAAAQADAdkB2gHaAAAAAAABAAIB2QHaAAEAAAEzAAEABAABAikAAQABAdoAAQAAATMAAQAEAAICKQIpAAEAAAABAAABMwABAAAAAQAIAAIADAADAikCKQFxAAEAAwHHAdkB2gAGAAAAAQAIAAEAfAADAAwAIABUAAEABAABAikAAQABAdoAAQAAATUAAwAIABYAJAABAccAAQACAUkB2gAAAAAAAQADAUkB2gHaAAAAAAABAAIBSQHaAAEAAAE1AAEABAACAikCKQABAAAAAQAAATUAAQAAAAEACAACAAwAAwIpAikBaAABAAMBSQHHAdoABgAAAAEACAABAIYAAgAKAE4ABAAKABgAJgA0AAEB2wABAAIB3gHeAAAAAAABAAMB3gHeAd4AAAAAAAEAAwHeAd4B2gAAAAAAAQACAd4B3gABAAABNwACAAYAFgACAikCKQABAAAAAQAAATcAAQIpAAEAAQHeAAEAAAE4AAEAAAABAAgAAgAKAAICKQGsAAEAAgHbAd4AAQAAAAEACAABAAYASwABAAEB3gAGAAAAAQAIAAEBrAACAAoARgAEAAoAFgAiAC4AAQFJAAEAAQHeAAAAAAABAAIB3gHeAAAAAAABAAIB3gHaAAAAAAABAAEB3gABAAABOgABAAQAAQIpAAEAAAABAAABOgABAAAAAQAIAAIBTAACAikA8AAGAAAAAQAIAAEAzgACAAoAHgABAAQAAgIpAikAAQAAAAEAAAE8AAQACgAYACYANgABAd4AAQACAd4B2gAAAAAAAQADAd4B2gHaAAAAAQIpAAEAAQHaAAEAAAE8AAAAAQACAd4B2gABAAABPAABAAAAAQAIAAIAYgACAbMCKQAGAAAAAQAIAAEAUAACAAoAHAABAAQAAQIpAAEAAAABAAABPgADAAgGogAUAAEB3gABAAEB2gAAAAAAAQABAdoAAQAAAT4AAQAAAAEACAACAAoAAgGxAikAAQACAdoB3gAGAAAAAQAIAAEAXAACAAoAHAABAAQAAQIpAAEAAAABAAABQAADAAgAFAAgAAEB3gABAAEBSQAAAAAAAQACAUkBSQAAAAAAAQABAUkAAQAAAUAAAQAAAAEACAACAAoAAgGvAikAAQACAUkB3gAGAAAAAQAIAAEAXAACAAoAHAABAAQAAQIpAAEAAAABAAABQgADAAgAFAAgAAEB3gABAAEBvgAAAAAAAQACAb4BvgAAAAAAAQABAb4AAQAAAUIAAQAAAAEACAACAAoAAgGwAikAAQACAb4B3gAGAAAAAQAIAAEAUAACAAoAHAABAAQAAQIpAAEAAAABAAABRAADAAgI2AAUAAEB3wABAAEB2QAAAAAAAQABAdkAAQAAAUQAAQAAAAEACAACAAoAAgG0AikAAQACAdkB3wAGAAAAAQAIAAEAfAADAAwAIAA0AAEABAABAikAAQABAdoAAQAAAUYAAQAEAAICKQIpAAEAAAABAAABRgADAAgAFgAkAAEB2wABAAIBzwHaAAAAAAABAAMBzwHaAdoAAAAAAAEAAgHPAdoAAQAAAUYAAQAAAAEACAACAAwAAwIpAZoCKQABAAMBzwHaAdsABgAAAAEACAABAFwAAgAKABwAAQAEAAECKQABAAAAAQAAAUgAAwAIABQAIAABAdsAAQABAc8AAAAAAAEAAgHPAc8AAAAAAAEAAQHPAAEAAAFIAAEAAAABAAgAAgAKAAIBmQIpAAEAAgHPAdsABgAAAAEACAABAFAAAgAKACwAAwAIBCIAFAABAc8AAQABAdoAAAAAAAEAAQHaAAEAAAFKAAEABAABAikAAQAAAAEAAAFKAAEAAAABAAgAAgAKAAICKQFzAAEAAgHPAdoABgAAAAEACAABAHwAAwAMACAANAABAAQAAQIpAAEAAQHaAAEAAAFMAAEABAACAikCKQABAAAAAQAAAUwAAwAIABYAJAABAdsAAQACAdUB2gAAAAAAAQADAdUB2gHaAAAAAAABAAIB1QHaAAEAAAFMAAEAAAABAAgAAgAMAAMCKQGdAikAAQADAdUB2gHbAAYAAAABAAgAAQBcAAIACgAcAAEABAABAikAAQAAAAEAAAFOAAMACAAUACAAAQHbAAEAAQHVAAAAAAABAAIB1QHVAAAAAAABAAEB1QABAAABTgABAAAAAQAIAAIACgACAZwCKQABAAIB1QHbAAYAAAABAAgAAQBQAAIACgAsAAMACALIABQAAQHVAAEAAQHaAAAAAAABAAEB2gABAAABUAABAAQAAQIpAAEAAAABAAABUAABAAAAAQAIAAIACgACAikBdgABAAIB1QHaAAYAAAABAAgAAQB8AAMADAAgADQAAQAEAAECKQABAAEB2gABAAABUgABAAQAAgIpAikAAQAAAAEAAAFSAAMACAAWACQAAQHbAAEAAgE6AdoAAAAAAAEAAwE6AdoB2gAAAAAAAQACAToB2gABAAABUgABAAAAAQAIAAIADAADAikBlAIpAAEAAwE6AdoB2wAGAAAAAQAIAAEAXAACAAoAHAABAAQAAQIpAAEAAAABAAABVAADAAgAFAAgAAEB2wABAAEBOgAAAAAAAQACAToBOgAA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AAIABgAWAAEAXQABAAEAXQABAAABewABAB4AAQABAB4AAQAAAXwAAQAAAAEACAABABQADwABAAAAAQAIAAEABgAQAAEAAQE4AAEAAAABAAgAAQDoADIAAQAAAAEACAACABwACwDRANIA0wDUANUA1gDXANgA2QDaAeMAAgACAJUAngAAAdUB1QAKAAEAAAABAAgAAQAG/3YAAQABAUMAAQAAAAEACAABAJIAGgAGAAAAAgAKACIAAwABABIAAQBCAAAAAQAAAYMAAQABALkAAwABABIAAQAqAAAAAQAAAYMAAgABAKUArgAAAAEAAAABAAgAAQAG//YAAgABAK8AuAAAAAYAAAACAAoAJAADAAEALAABABIAAAABAAABhQABAAIAAQA+AAMAAQASAAEAHAAAAAEAAAGFAAIAAQCVAJ4AAAABAAIAIgBhAAEAAAABAAgAAgAOAAQAkgCTAJIAkwABAAQAAQAiAD4AYQAEAAAAAQAIAAEAFAABAAgAAQAEAcsAAwBhAS8AAQABACAAAQAAAAEACAACABIABgFGAUgCJQImAicCKAABAAYBMQFHAiACIQIiAiMAAQAAAAEACAABAAYACgABAAEAlQABAAAAAQAIAAIAIAANADwAhQCEAHwAhgCKAIsAjACNAI4AhwCIAIkAAQANAB0AUABcAF0AawBvAHAAcQByAHMAdwB4AHkAAQAAAAEACAACABgACQA7AI8AgQCCAH0AgwCHAIgAiQABAAkANgBQAF0AXgBuAHUAdwB4AHkAAQAAAAEACAACAA4ABAEtAS4BuwG8AAEABAELAQwBegF7AAEAAAABAAgAAgAKAAIAkACRAAEAAgBQAIUAAQAAAAEACAABAFAAHwABAAAAAQAIAAEABgAPAAEAAQBuAAEAAAABAAgAAQAGAC0AAQABAFEAAQAAAAEACAABAAYAJQABAAEAWgABAAAAAQAIAAEABgAkAAEAAQBdAAEAAAABAAgAAQAGACQAAQABAF4AAQAAAAEACAACAAoAAgA7AIMAAQACADYAdQABAAAAAQAIAAIACgACADwAhAABAAIAHQBcAAEAAAABAAgAAQC0ADUAAQAAAAEACAABAAYAGwABAAEAawABAAAAAQAIAAEABgAQAAEAAwB3AHgAeQABAAAAAQAIAAEABgAbAAIAAQBvAHMAAAABAAAAAQAIAAIAEAAFAbUBtgG3AdIB0wABAAUBcwGZAZoBzQHPAAEAAAABAAgAAgAOAAQBuAG5AboBzAABAAQBZAFlAWYBvwABAAAAAQAIAAEABgASAAEAAQArAAEAAAABAAgAAQAGAD8AAQABAFAAAQAAAAEACAACACQADwCgAKEAogC9AL4AvwDAAMEAwgDbANwA3QDeAN8A4AABAA8AlwCbAJ4ApwCrAK4AsQC1ALgAyQDNANAA0wDXANoAAQAAAAEACAACABAABQCjAMMAxADhAOIAAQAFAJ0ArQC3AM8A2QABAAAAAQAIAAIAEAAFAKQAxQDGAOMA5AABAAUAmgCqALQAzADWAAA=',
	Bold = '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dkt2fHardvF3IndKd5R4LniaeSB5M3lPeXN5tnnOefd6EHo4elB6X3pxeoJ6qHq/et96+HsHexd7LntEe1t7ant+e457snvIe+Z7/Hw7fGV8hnynfMx9D31rfYt9xX4Afh1+On5bfoh+x38ffzt/RH9Nf1Z/X39of3F/en+Df4x/jAAAAAEAAAACThSJNw1NXw889QAPA+gAAAAA4Aq36gAAAADi2mOs+UD+cAL9BJUAAQAGAAIAAAAAAAACWABaAlgAIwJYACMCWAAjAlgAIwJYACMCWAAjAlgAIwJYACMCWAAMAlgATQJYAEwCWABMAlgASwJYAAoCWABYAlgAWAJYAFgCWABYAlgAWAJYAFACWABIAlgATQJYAFoCWABaAlgAWgJYAFoCWABaAlgAHgJYAEwCWAB5AlgANgJYAEgCWABIAlgASAJYAEgCWABIAlgASAJYAEgCWAAXAlgASAJYAE0CWABOAlgARAJYAE0CWAA5AlgASQJYAC4CWABIAlgASAJYAEgCWABIAlgASAJYACMCWAAOAlgAHAJYABcCWAAXAlgATwJYABACWABNAlgASAJYADoCWAA6AlgAOgJYADoCWAA6AlgAOgJYADoCWAAdAlgATQJYAEsCWABLAlgARwJYADQCWABGAlgARgJYAEYCWABGAlgARgJYADECWABIAlgATQJYAEwCWABMAlgATAJYAEwCWABMAlgATAJYAEwCWABMAlgATAJYAFICWAAbAlgALwJYAE0CWABNAlgARgJYAEYCWABGAlgARgJYAEYCWAAdAlgARgJYAE0CWABLAlgARwJYAGECWABBAlgASQJYACMCWABLAlgASwJYAEsCWABLAlgASwJYACQCWAAQAlgAJAJYACQCWAAkAlgAJAJYAE4CWABJAlgAOAJYABcCWAAsAlgARgJYAEYCWP/7AlgALwJYABQCWABVAlgAOAJYAEMCWAAkAlgAJAJYACQCWABLAlgASwJYAEsCWABLAlgASwJYABcCWAAxAlgAOAJYAKkCWACtAlgATQJYAEQCWABTAlgAPwJYADsCWAA7AlgAPgJYADUCWABDAlgANQJYADUCWABEAlgATAJYAEYCWAA/AlgANgJYAEYCWACCAlgAkgJYAI8CWACEAlgAigJYAIUCWACAAlgAiwJYAH8CWACDAlgAggJYAJICWACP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AADaqgABADIAAABOANYA7gAAAAAAAAGKAAAAAAAAAZgAAAGaAaABpAAAAAAAAAAAAa4B4gAAAAAA5QE0AWEBQAHPAeEBvwFiAU4BTwE6AdUBMAFJAS8BQwExATIB2wHZAdoBNgG+AAEACgALAA0ADwAUABUAFgAXABwAHQAeAB8AIAAiACkAKwAsAC0ALwAwADUANgA3ADgAOgFSAUQBUwHfAU0CIQA+AEYARwBJAEsAUABRAFIAUwBaAFwAXQBeAF8AYQBoAGoAawBsAG4AbwB0AHUAdgB3AHoBUAHHAVEB3gDmATUBzQHQAc4B0QHIAcECIAHCAJIBXAHdAcMCIwHEAdwA0wDUAiIB4AHAATgCJADSAJMBXQC7ALoAvAE3AAYAAgAEAAgABQAHAAkADAATABAAEQASABsAGAAZABoADgAhACYAIwAkACgAJQHXACcANAAxADIAMwA5ACoAbQBCAD8AQABEAEEAQwBFAEgATwBMAE0ATgBZAFUAVgBXAEoAYABlAGIAYwBnAGQB2ABmAHMAcABxAHIAeABpAHkBWAFZAVQBWgFWAVcBVQFbAckBygE5AcUBxgFgAT4BPwFCAUUAuQE7ATwB6gHkAeYB6AHsAe0B6wHlAecB6QH7Af8CBwILAfwCAAIIAgwCAwIFAf0CAQIJAg0B/gICAgoCDgIEAgYB8wH0AfUB8QH2Ae8B8AHyAe6wACwgsABVWEVZICBLuAAOUUuwBlNaWLA0G7AoWWBmIIpVWLACJWG5CAAIAGNjI2IbISGwAFmwAEMjRLIAAQBDYEItsAEssCBgZi2wAiwjISMhLbADLCBkswMUFQBCQ7ATQyBgYEKxAhRDQrElA0OwAkNUeCCwDCOwAkNDYWSwBFB4sgICAkNgQrAhZRwhsAJDQ7IOFQFCHCCwAkMjQrITARNDYEIjsABQWGVZshYBAkNgQi2wBCywAyuwFUNYIyEjIbAWQ0MjsABQWGVZGyBkILDAULAEJlqyKAENQ0VjRbAGRVghsAMlWVJbWCEjIRuKWCCwUFBYIbBAWRsgsDhQWCGwOFlZILEBDUNFY0VhZLAoUFghsQENQ0VjRSCwMFBYIbAwWRsgsMBQWCBmIIqKYSCwClBYYBsgsCBQWCGwCmAbILA2UFghsDZgG2BZWVkbsAIlsAxDY7AAUliwAEuwClBYIbAMQxtLsB5Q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AFcAVwBNAE0DPgF+A0MBeQAAABIA3gADAAEECQAAALwAAAADAAEECQABABwAvAADAAEECQACAAgA2AADAAEECQADADYA4AADAAEECQAEACYBFgADAAEECQAFAFQBPAADAAEECQAGACQBkAADAAEECQAHAGIBtAADAAEECQAIABICFgADAAEECQAJAEoCKAADAAEECQALADICcgADAAEECQAMADICcgADAAEECQANASICpAADAAEECQAOADYDxgADAAEECQEAACgD/AADAAEECQEBACYEJAADAAEECQECAC4ESgADAAEECQEDABgEeABDAG8AcAB5AHIAaQBnAGgAdAAgADIAMAAyADAAIABUAGgAZQAgAEoAZQB0AEIAcgBhAGkAbgBzACAATQBvAG4AbwAgAFAAcgBvAGoAZQBjAHQAIABBAHUAdABoAG8AcgBzACAAKABoAHQAdABwAHMAOgAvAC8AZwBpAHQAaAB1AGIALgBjAG8AbQAvAEoAZQB0AEIAcgBhAGkAbgBzAC8ASgBlAHQAQgByAGEAaQBuAHMATQBvAG4AbwApAEoAZQB0AEIAcgBhAGkAbgBzACAATQBvAG4AbwBCAG8AbABkADIALgAzADAANQA7AEoAQgA7AEoAZQB0AEIAcgBhAGkAbgBzAE0AbwBuAG8ALQBCAG8AbABkAEoAZQB0AEIAcgBhAGkAbgBzACAATQBvAG4AbwAgAEIAbwBsAGQAVgBlAHIAcwBpAG8AbgAgADIALgAzADAANQA7ACAAdAB0AGYAYQB1AHQAbwBoAGkAbgB0ACAAKAB2ADEALgA4AC4ANAAuADcALQA1AGQANQBiACkASgBlAHQAQgByAGEAaQBuAHMATQBvAG4AbwAtAEIAbwBsAGQASgBlAHQAQgByAGEAaQBuAHMAIABNAG8AbgBvACAAaQBzACAAYQAgAHQAcgBhAGQAZQBtAGEAcgBrACAAbwBmACAASgBlAHQAQgByAGEAaQBuAHMAIABzAC4AcgAuAG8ALgBKAGUAdABCAHIAYQBpAG4AcwBQAGgAaQBsAGkAcABwACAATgB1AHIAdQBsAGwAaQBuACwAIABLAG8AbgBzAHQAYQBuAHQAaQBuACAAQgB1AGwAZQBuAGsAbwB2AGgAdAB0AHAAcwA6AC8ALwB3AHcAdwAuAGoAZQB0AGIAcgBhAGkAbgBzAC4AYwBvAG0AVABoAGkAcwAgAEYAbwBuAHQAIABTAG8AZgB0AHcAYQByAGUAIABpAHMAIABsAGkAYwBlAG4AcwBlAGQAIAB1AG4AZABlAHIAIAB0AGgAZQAgAFMASQBMACAATwBwAGUAbgAgAEYAbwBuAHQAIABMAGkAYwBlAG4AcwBlACwAIABWAGUAcgBzAGkAbwBuACAAMQAuADEALgAgAFQAaABpAHMAIABsAGkAYwBlAG4AcwBlACAAaQBzACAAYQB2AGEAaQBsAGEAYgBsAGUAIAB3AGkAdABoACAAYQAgAEYAQQBRACAAYQB0ADoAIABoAHQAdABwAHMAOgAvAC8AbwBwAGUAbgBmAG8AbgB0AGwAaQBjAGUAbgBzAGUALgBvAHIAZwBoAHQAdABwAHMAOgAvAC8AbwBwAGUAbgBmAG8AbgB0AGwAaQBjAGUAbgBzAGUALgBvAHIAZwBDAGwAYQBzAHMAaQBjACAAYwBvAG4AcwB0AHIAdQBjAHQAaQBvAG4AQwBsAG8AcwBlAGQAIABjAG8AbgBzAHQAcgB1AGMAdABpAG8AbgBCAHIAbwBrAGUAbgAgAGUAcQB1AGEAbABzACAAbABpAGcAYQB0AHUAcgBlAHMAUgBhAGkAcwBlAGQAIABiAGEAcgAgAGYAAAADAAAAAAAA/2UAMgAAAAEAAAAAAAAAAAAAAAAAAAAAAAEAAf//AA8AAQAAAAwAAAAAAAAAAgAOAAEAKQABACsALQABAC8ASQABAEsAUwABAFUAWgABAFwAbAABAG4AegABAHwAfwABAIEAjgABAJAAkQABAbUBtgACAc0BzQABAdEB0wABAfAB8AABAAEAAAAKABwAHgABREZMVAAIAAQAAAAA//8AAAAAAAAAAQAAAAoCSAVqAAJERkxUAA5sYXRuABIALAAAACgABkFaRSAAcENBVCAAukNSVCABBEtBWiABTlRBVCABmFRSSyAB4gAA//8AIQAAAAEAAgADAAQABQAGAAcACAAJAAoACwAMAA0ADgAPABAAEQASABMAFAAVABYAFwAeAB8AIAAhACIAIwAkACUAJgAA//8AIgAAAAEAAgADAAQABQAGAAcACAAJAAoACwAMAA0ADgAPABAAEQASABMAFAAVABYAFwAYAB4AHwAgACEAIgAjACQAJQAmAAD//wAiAAAAAQACAAMABAAFAAYABwAIAAkACgALAAwADQAOAA8AEAARABIAEwAUABUAFgAXABkAHgAfACAAIQAiACMAJAAlACYAAP//ACIAAAABAAIAAwAEAAUABgAHAAgACQAKAAsADAANAA4ADwAQABEAEgATABQAFQAWABcAGgAeAB8AIAAhACIAIwAkACUAJgAA//8AIgAAAAEAAgADAAQABQAGAAcACAAJAAoACwAMAA0ADgAPABAAEQASABMAFAAVABYAFwAbAB4AHwAgACEAIgAjACQAJQAmAAD//wAiAAAAAQACAAMABAAFAAYABwAIAAkACgALAAwADQAOAA8AEAARABIAEwAUABUAFgAXABwAHgAfACAAIQAiACMAJAAlACYAAP//ACIAAAABAAIAAwAEAAUABgAHAAgACQAKAAsADAANAA4ADwAQABEAEgATABQAFQAWABcAHQAeAB8AIAAhACIAIwAkACUAJgAnYWFsdADsY2FsdAD0Y2FzZQIsY2NtcAIyY3YwMQI6Y3YwMgJAY3YwMwJGY3YwNAJMY3YwNQJSY3YwNgJYY3YwNwJeY3YwOAJkY3YwOQJqY3YxMAJwY3YxMQJ2Y3YxMgJ8Y3YxNAKCY3YxNQKIY3YxNgKOY3YxNwKUY3YxOAKaY3YxOQKgY3YyMAKmZnJhYwKsbG9jbAK2bG9jbAK8bG9jbALCbG9jbALIbG9jbALObG9jbALUb3JkbgLac2luZgLic3MwMQLoc3MwMgLyc3MxOQL8c3MyMAMGc3VicwMQc3VwcwMWemVybwMcAAAAAgAAAAEAAACaAAIABAAGAAkADAAPABIAFQAXABoAHAAeACEAJAAnACkAKwAtAC8AMQAzADUAOAA7AD0APwBCAEQARwBJAEwATwBSAFQAVwBaAFwAXwBhAGMAZgBoAGoAbQBwAHMAdQB3AHkAfAB/AIEAgwCGAIgAigCNAJAAkgCUAJYAmACaAJ0AnwCiAKQApwCqAK0ArwCyALUAuAC6ALwAvgDBAMQAxwDKAMwAzgDQANIA1ADWANgA2gDcAN4A4QDkAOcA6gDtAPAA8gD0APYA+QD7AP4BAAEDAQYBCQEMAQ4BEAETARYBGAEaARwBHwEhASQBJgEoASsBLgEwATIBNAE2ATkBOwE9AT8BQQFDAUUBRwFJAUsBTQFPAVEBUwFVAVcBWQFbAV0BXwFhAWMBZQFnAWkBawFtAW8AAAABAYcAAAACAXEBcwAAAAEBjQAAAAEBjgAAAAEBjwAAAAEBkAAAAAEBkQAAAAEBkgAAAAEBkwAAAAEBlAAAAAEBlQAAAAEBlgAAAAEBlwAAAAEBmAAAAAEBmQAAAAEBmgAAAAEBmwAAAAEBnAAAAAEBnQAAAAEBngAAAAEBnwAAAAMBgAGBAYIAAAABAXUAAAABAXoAAAABAXYAAAABAXcAAAABAXgAAAABAXkAAAACAYQBhgAAAAEBfgAGAAEBiQAAAQAABgABAYoAAAEBAAYAAQGLAAABAgAGAAEBjAAAAQMAAAABAX0AAAABAX8AAAABAYgBoANCA6wGPgZwBn4GrgbCBxAHHgcyB4AI1geOCBgyaAgyCLwI1gjqCVYlRglwCdwJ9gp0MmgKkgraCuwLMgtMC44MpgucDAQMpgwSDJgMpgy6DQwNJg1eDXgNsA3KDkoOZA6qDsQO+g8MD1QPbg+yEDYPwBAoEDYQRBCMEJ4Q/hEQEW43mBGAEfASAhKCE5QSlBMEEx4ThhOUE6gUBhSKFBQUfBSKFJ4U5BT2FUYVyhVUFbwVyhXeFkoWZBcGMmgXJBeQF6IYfBiOGRwyaBk6GXIZjBngGfIaXj/gGnAa0j/gGuAbOj/gG0gbtBvGHCocPhygHL4dSDDaHVodyDDaHdoeMB5KHp4esB8OPQ4fIB+AH5If4B/yIEo9DiBYILI9DiDAIQohHCFiIXQiDCImIooinCMGIxgjbDeYI34j0iPwJFw27CR2JMIk1CU4JUYlWiXON5gl4CZeN5gmeCcMJx4neDeYJ4YoIDeYKC4onjeYKLApBCkWKVwpdim+KdgqHCuGKioqeCr8KoYq7ir8KxAreCuGK5or7iwALHAsjiz6LRQtni2wLiwuPi6ELp4vDC8eL4wvni/mMAAwSDBiMMww2jDuMWIyaDFwMc4yaDHgMloyaDJ8Mr4zQjLMMzQzQjNWM6ozxDRiNHw0zjToNTY2KDVENZg1sjYaNig2PDaCNpw23jbsNwA3fjeYN6w4GD/gOCo4qD/gOLo5Wjl4Ogw6HjqcPQ46rjsMPQ47HjuKO6Q8EDwiPIQ8ljz0PQ49Ij1ePXA9wkLUPdA+Mj5QPr4+0D8uP+A/SD/GP+A/9EBkQIJBBEEiQZJBsEIgQj5CukLUQuhDSENaQ8ZD2EQeRDhEikSkRPZFEEVWRXBF4EX+RlBGakawRspHOkdYR6pHxEgKSCRIlEiySQRJHklkSX5J7koMSl5KeErKSuRLNktQS6JLvEwOTChMekyUTPRNDk1gTXpNzE3mTjhOUk7CTuBPMk9MT8JPik/CT9pP2k/aT9pP2k/uUCRQMlBGUEZQVFCIUJxQqlDoUQBRSFFqUYxRtlHKUhBSRlJoUoJSkFKkUrhSzFLgUvRTDlMoUzZTSlNiU3pToFPCU9ZT6lQ4VF4AAQAAAAEACAACADIAFgCSAJMAkgBYAJMAewClAKYApwCoAKkAqgCrAKwArQCuAUgCKQIlAiYCJwIoAAEAFgABACIAPgBTAGEAbQCvALAAsQCyALMAtAC1ALYAtwC4AUcB3wIgAiECIgIjAAMAAAABAAgAAQI+ACQATgBYAGAAaABwAHgAgACIAJAAmACgAKoAvgDGANAA3gDkAPAA/AEMARIBMgE+AUQBTAFYAV4BZgFsAXQBigGQAZwB0AIWAjAABADHANEArwCfAAMAyADSALAAAwDJANMAsQADAMoA1ACyAAMAywDVALMAAwDMANYAtAADAM0A1wC1AAMAzgDYALYAAwDPANkAtwADANAA2gC4AAQCKQD6APsBDQAJAUYBdwGQAikBhAD/AQABDgEYAAMBBwIpAQgABAD0AikBCQEZAAYA/QECAikBDwEQARoAAgFHAUgABQEhASICKQESAZMABQEbAikBHAEdAPkABwEqAikBJgEoARQBrQC5AAICKQEpAA8A8gIpAPMBkgGmAYsBmwFsAWcA5wGMAOgBiAGBAa8ABQFjASsCKQEsAR8AAgEVASAAAwDxAikBFgAFAPYCKQDpAQoBaQACAikBFwADAWoBgwIpAAICKQGwAAMBZAIpAWUACgIpAPcA9QGXAZYBlQDrAWsBjQGfAAICKQGZAAUBdAIpAXUBnAHjABkCKQEjAScBJAGFAZ4BpwGgAQsBDAF5AXoBewF4AQQBAQFuAXABEQFmAP4BgAGJAbQBHgAiAaQBogGOAO0CKQDqAOwBhwGKAZgBfQEFAQMBbQFvAXIBoQF8AX4BhgGCAasBcQFoAbMBsQGaAXMBnQF2AZQBEwGuASUADAD4APwCKQGRAaUBqAEGAY8BowDuAO8BfwAGAakBqgGyAikBrADwAAEAJACVAJYAlwCYAJkAmgCbAJwAnQCeAS8BMQEyATQBNgE4AToBQAFDAUQBSQFNAU4BUAFRAVIBUwG+Ab8BxwHPAdUB2QHaAdsB3gAGAAAAAQAIAAMAAQAUAAElTgABABQAAQAAAAMAAgADAAEALQAAAC8APQAtAJUAnwA8AAEAAAABAAgAASUcABUABgAAAAIACgAeAAMAAkjySPIAAQA0AAAAAQAAAAUAAwAAAAEAIAABSN4AAQAAAAUAAQAAAAEACAABAAYADgABAAEAbQAGAAAAAQAIAAEAYgABAAgABAAKABYAIgAwAAEBUAABAAEBUAAAAAAAAQACAVABSQAAAAECKQABAAAAAQAAAAcAAAABAAEBUAABAAAACAABAAAAAQAIAAEAFP+hAAEAAAABAAgAAQAGANkAAQABAVAABgAAAAEACAABAaoAAQAIAAQACgAWACIAMAABAVEAAQABAVEAAAABAUkAAQABAVEAAAABAikAAQAAAAEAAAAKAAAAAQABAVEAAQAAAAsAAQAAAAEACAABAVz/pQAGAAAAAQAIAAEAlAACAAoARgADAAgAGAAqAAMBSQFQAVAAAQABAUkAAAADAikCKQIpAAEAAAABAAAADQACAikCKQABAAEBSQABAAAADgADAAgAGAAqAAEBUAABAAMBUAFJAUkAAAABAikAAQACAUkBSQABAAAADQAAAAEAAwFQAUkBSQABAAAADQABAAAAAQAIAAIACgACAPICKQABAAIBSQFQAAYAAAABAAgAAQCUAAIACgBYAAQACgAaACoAPAABAUkAAQADAUkBUQFRAAAAAAABAAQBSQFRAVEBUQAAAAECKQABAAIBUQFRAAEAAAAQAAAAAQADAUkBUQFRAAEAAAAQAAIABgAYAAMCKQIpAikAAQAAAAEAAAAQAAICKQIpAAEAAQFRAAEAAAARAAEAAAABAAgAAgAKAAICKQDpAAEAAgFJAVEAAQAAAAEACAABAAYA2AABAAEBUQAGAAAAAQAIAAEAdgACAAoAMAACAAYAFgACAikCKQABAAAAAQAAABMAAQIpAAEAAQE0AAEAAAAUAAMACAAWACQAAQFQAAEAAgE0ATQAAAAAAAEAAwE0ATQBNAAAAAAAAQACATQBNAABAAAAEwABAAAAAQAIAAIACgACAPQCKQABAAIBNAFQAAYAAAABAAgAAQB2AAIACgBQAAQACgAYACYANgABATQAAQACAVEBUQAAAAEBNAABAAIBNAFRAAAAAQIpAAEAAQFRAAEAAAAWAAAAAQACATQBUQABAAAAFgABAAQAAgIpAikAAQAAAAEAAAAWAAEAAAABAAgAAgAKAAICKQEKAAEAAgE0AVEABgAAAAEACAABAIoAAwAMACIATAABAAQAAQIpAAEAAgFJAUkAAQAAABgAAgAGABgAAwIpAikCKQABAAAAAQAAABgAAgIpAikAAQABAUkAAQAAABkAAwAIDJoAGAABAVAAAQADATQBSQFJAAAAAAABAAMBNAFJAUkAAQAAABgAAQAAAAEACAACAAwAAwIpAPMCKQABAAMBNAFJAVAABgAAAAEACAABInIAAgAKABwAAQAEAAECKQABAAAAAQAAABsABAAKQvwo2gAWAAEB2QABAAEBMQAAAAAAAQABATEAAQAAABsAAQAAAAEACAACIioAAgF3AikABgAAAAEACAABAFAAAgAKABwAAQAEAAECKQABAAAAAQAAAB0AAwAIQawAFAABAb4AAQABAU0AAAAAAAEAAQFNAAEAAAAdAAEAAAABAAgAAgAKAAIBYwIpAAEAAgFNAb4ABgAAAAEACAABAWAAAQAIAAQACkO8ABYAJAABAUAAAQABAUAAAAABAikAAQAAAAEAAAAfAAAAAQABAUAAAQAAACAAAQAAAAEACAABAR7/2wAGAAAAAQAIAAEBEAABAAgABQAMABoAKAA4AEgAAQFAAAEAAgFAAUAAAAAAAAEAAwFAAUABQAAAAAICKQIpAAEAAAABAAAAIgABAikAAQABAUAAAQAAACMAAAABAAIBQAFAAAEAAAAjAAEAAAABAAgAAQCo/9wABgAAAAEACAABAJoAAQAIAAYADgAeAC4AQABSAGQAAQFAAAEAAwFAAUABQAAAAAAAAQAEAUABQAFAAUAAAAADAikCKQIpAAEAAAABAAAAJQACAikCKQABAAEBQAABAAAAJgABAikAAQACAUABQAABAAAAJgAAAAEAAwFAAUABQAABAAAAJgABAAAAAQAIAAEAFP/dAAEAAAABAAgAAQAGAOkAAQABAUAABgAAAAEACAABAFwAAgAKABwAAQAEAAECKQABAAAAAQAAACgAAwAIABQAIAABAccAAQABAVEAAAAAAAEAAgHHAVEAAAAAAAEAAQFRAAEAAAAoAAEAAAABAAgAAgAKAAIBaQIpAAEAAgFRAccABgAAAAEACAABAEIAAgAKAB4AAiNgAAYAAAABAAEBxwABAAAAKgABAAQAAQIpAAEAAAABAAAAKgABAAAAAQAIAAIACgACAikA9wABAAIBUgHHAAYAAAABAAgAAQBCAAIACgAcAAEABAABAikAAQAAAAEAAAAsAAIUVgAGAAAAAQABAVMAAQAAACwAAQAAAAEACAACAAoAAgFqAikAAQACAVMBxwAGAAAAAQAIAAEAigACAAoAZgAIABIwtgAeACoANgBCDMIATgABAVIAAQABAdsAAAAAAAEAAgHbAdUAAAAAAAEAAgHbAToAAAAAAAEAAgHbAc8AAAAAAAEAAgHbAUMAAAAAAAEAAQHbAAEAAAAuAAEABAABAikAAQAAAAEAAAAuAAEAAAABAAgAAgAKAAICKQD4AAEAAgFSAdsABgAAAAEACAABAFAAAgAKACwAAwAIIhYAFAABAVAAAQABAccAAAAAAAEAAQHHAAEAAAAwAAEABAABAikAAQAAAAEAAAAwAAEAAAABAAgAAgAKAAICKQD1AAEAAgFQAccABgAAAAIACgAgAAMAAgmWAHoAAUHIAAEAegABAAAAMgADAAEAZAABAF4AAkGyAGQAAQAAADIAAQAAAAEACAACAGQAAgEqAikABgAAAAIACgAgAAMAAglOADIAAQAsAAEAMgABAAAANAADAAEAHAABQWoAAgAWABwAAQAAADQAAQABAUQAAQAEAOUBLwE4ATkAAQAAAAEACAACAAoAAgIpASkAAQACAUMBRAAGAAAAAQAIAAFBIAABAAgABQNCOsYADAAYACYAAAABAAIBQwHZAAAAAQIpAAEAAAABAAAANgAAAAEAAQFDAAEAAAA3AAEAAAABAAgAAUDc/+MABgAAAAEACAABQM4AAQAIAAUADAAaACgAOABIAAEBQwABAAIBQwFDAAAAAAABAAMBQwFDAUMAAAACAikCKQABAAAAAQAAADkAAQIpAAEAAQFDAAEAAAA6AAAAAQACAUMBQwABAAAAOgABAAAAAQAIAAFAZv/lAAEAAAABAAgAAUBYAOYABgAAAAEACAABJ0QAAgAKAC4ABAAKGHY9tgAWAAEBQwABAAEB2QAAAAAAAQABAdkAAQAAADwAAQAEAAECKQABAAAAAQAAADwAAQAAAAEACAACJvwAAgIpASMABgAAAAEACAABJuoAAgAKAEQABQAMJoImoAAaACoAAQFDAAEAAgFDAdkAAAABAikAAQABAdkAAQAAAD4AAAABAAIBQwHZAAEAAAA+AAEABAACAikCKQABAAAAAQAAAD4AAQAAAAEACAACJooAAgIpAScABgAAAAEACAABJngAAgAKADAAAwAIFrIAFgABAUMAAQACAdkB2QAAAAAAAQACAdkB2QABAAAAQAACAAYAFgACAikCKQABAAAAAQAAAEAAAQIpAAEAAQHZAAEAAABBAAEAAAABAAgAAiYaAAICKQEkAAYAAAABAAgAAQGOAAIACgAcAAEABAABAikAAQAAAAEAAABDAAYADgAaN0YAJgAyAD4AAQFDAAEAAQE6AAAAAQE6AAEAAQE6AAAAAAABAAIBOgFDAAAAAAABAAIBOgEvAAAAAAABAAEBOgABAAAAQwABAAAAAQAIAAIBHgACASECKQAGAAAAAQAIAAEBDAACAAoAMAACAAYAFgACAikCKQABAAAAAQAAAEUAAQIpAAEAAQE6AAEAAABGAAYADgEAAQ4AHAAqADgAAQFDAAEAAgE6AToAAAAAAAEAAwE6AToBQwAAAAAAAQADAToBOgEvAAAAAAABAAIBOgE6AAEAAABFAAEAAAABAAgAAgCMAAIBIgIpAAYAAAABAAgAAQB6AAIACgBWAAYADgAaACY3ngAyAD4AAQE6AAEAAQFDAAAAAQFDAAEAAQFDAAAAAQEvAAEAAQFDAAAAAAABAAIBQwE6AAAAAAABAAEBQwABAAAASAABAAQAAQIpAAEAAAABAAAASAABAAAAAQAIAAIACgACAikBFAABAAIBOgFDAAYAAAABAAgAAQB8AAEACAAFAAwAGgAoADgASAABAToAAQACAToBOgAAAAAAAQADAToBOgE6AAAAAgIpAikAAQAAAAEAAABKAAECKQABAAEBOgABAAAASwAAAAEAAgE6AToAAQAAAEsAAQAAAAEACAABABT/2AABAAAAAQAIAAEABgDvAAEAAQE6AAYAAAABAAgAAQDoAAEACAAGAA4AGjPYACYAMgBAAAEB1QABAAEB1QAAAAEBMQABAAEB1QAAAAAAAQACAdUBMQAAAAECKQABAAAAAQAAAE0AAAABAAEB1QABAAAATgABAAAAAQAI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AAAAcQABAikAAQABAdsAAQAAAHIAAAABAAIB2wHbAAEAAAByAAEAAAABAAgAASSs/80ABgAAAAEACAABJ3wAAgAKAFAABAAKABgAJgA2AAEB2wABAAIB2wHeAAAAAAABAAMB2wHeAd4AAAABAikAAQABAd4AAQAAAHQAAAABAAIB2wHeAAEAAAB0AAEABAACAikCKQABAAAAAQAAAHQAAQAAAAEACAACJxAAAgIpAakABgAAAAEACAABHaAAAwAMACAANAABAAQAAQIpAAEAAQHaAAEAAAB2AAEABAACAikCKQABAAAAAQAAAHYABAAKHcYlSgAYAAEB2wABAAIB2QHaAAAAAAABAAIB2QHaAAEAAAB2AAEAAAABAAgAAh08AAMCKQGiAikABgAAAAEACAABAG4AAwAMACAANAABAAQAAQIpAAEAAQHaAAEAAAB4AAEABAACAikCKQABAAAAAQAAAHgAAwAIJXQAFgABAdsAAQACAUkB2gAAAAAAAQACAUkB2gABAAAAeAABAAAAAQAIAAIADAADAikBjgIpAAEAAwFJAdoB2wAGAAAAAQAIAAEBfAACAAoASAADAAgAGgAsAAMCKQIpAikAAQAAAAEAAAB6AAICKQIpAAEAAQHHAAEAAAB7AAECKQABAAIBxwHHAAEAAAB7AAMACAAYACgAAQHbAAEAAwHHAccBxwAAAAAAAQAEAccBxwHHAccAAAAAAAEAAwHHAccBxwABAAAAegABAAAAAQAIAAIA8gACAZcCKQAGAAAAAQAIAAEA4AACAAoAMAACAAYAFgACAikCKQABAAAAAQAAAH0AAQIpAAEAAQHHAAEAAAB+AAQACgB2ABgAJgABAdsAAQACAccBxwAAAAAAAQADAccBxwHaAAAAAAABAAIBxwHHAAEAAAB9AAEAAAABAAgAAgByAAIBlgIpAAYAAAABAAgAAQBgAAIACgAcAAEABAABAikAAQAAAAEAAACAAAQAdAAKABgAJAAAAAEAAwHHAccBxwAAAAAAAQACAccB2gAAAAAAAQABAccAAQAAAIAAAQAAAAEACAACAAoAAgGVAikAAQACAccB2wAGAAAAAQAIAAERpgACAAoAOgAEAAoAFhIwACIAAQFJAAEAAQHHAAAAAQHbAAEAAQHHAAAAAAABAAEBxwABAAAAggABAAQAAQIpAAEAAAABAAAAggABAAAAAQAIAAIRUgACAikA6wAGAAAAAQAIAAEeTgACAAoAMAADAAgblgAWAAEBSQABAAIB2gHaAAAAAAABAAIB2gHaAAEAAACEAAIABgAWAAICKQIpAAEAAAABAAAAhAABAikAAQABAdoAAQAAAIUAAQAAAAEACAACHfAAAgIpAO0ABgAAAAEACAABHd4AAgAKAEQABRHcAAwivAAaACoAAQFJAAEAAgFJAdoAAAABAikAAQABAdoAAQAAAIcAAAABAAIBSQHaAAEAAACHAAEABAACAikCKQABAAAAAQAAAIcAAQAAAAEACAACHX4AAgIpAOoABgAAAAEACAABHWwAAgAKADQABwb6ABAHEg60KvooOgAcAAEBSQABAAEB2gAAAAAAAQABAdoAAQAAAIkAAQAEAAECKQABAAAAAQAAAIkAAQAAAAEACAACHR4AAgIpAOwABgAAAAEACAABHSIAAQAIAAkGtCqcBt4AFAaoKpAAIAAsADoAAAABAAIB2gFJAAAAAQHbAAEAAQHaAAAAAQIpAAEAAAABAAAAiwAAAAEAAQHaAAEAAACMAAEAAAABAAgAARzK/60ABgAAAAEACAABHLwAAQAIAAUADBnwABoAKgA6AAEB2gABAAIB2gHaAAAAAgIpAikAAQAAAAEAAACOAAECKQABAAEB2gABAAAAjwAAAAEAAgHaAdoAAQAAAI8AAQAAAAEACAABHGL/sAAGAAAAAQAIAAEa1AACAAoAHAABAAQAAQIpAAEAAAABAAAAkQAFAAwtKBSIAXQAGAABAdoAAQABAdkAAAAAAAEAAQHZAAEAAACRAAEAAAABAAgAAhqKAAIBhQIpAAYAAAABAAgAAQhKAAIACgAcAAEABAABAikAAQAAAAEAAACTAAMACCxyABQAAQHaAAEAAQExAAAAAAABAAEBMQABAAAAkwABAAAAAQAIAAIIBAACAYQCKQAGAAAAAQAIAAEAogACAAoAHAABAAQAAQIpAAEAAAABAAAAlQAIABIAHgAqADYAQgBOAFoAZgABAdoAAQABAVMAAAABAdUAAQABAVMAAAABAToAAQABAVMAAAABAc8AAQABAVMAAAABAUMAAQABAVMAAAABAdkAAQABAVMAAAAAAAEAAgFTAVMAAAAAAAEAAQFTAAEAAACVAAEAAAABAAgAAgAKAAIBgwIpAAEAAgFTAdoABgAAAAEACAABHaoAAgAKABwAAQAEAAECKQABAAAAAQAAAJcABgAOABoAJgUEK8IAMgAAAAEAAgHZAdsAAAAAAAEAAgHZAccAAAABAdsAAQABAdkAAAAAAAEAAQHZAAEAAACXAAEAAAABAAgAAh1GAAIBngIpAAYAAAABAAgAAR00AAIACgAcAAEABAABAikAAQAAAAEAAACZAAQACgAYACYANgAAAAEAAwHbAdkB2QAAAAEB2wABAAIB2wHZAAAAAQIpAAEAAQHZAAEAAACZAAAAAQACAdsB2QABAAAAmQABAAAAAQAIAAIcygACAacCKQAGAAAAAQAIAAEcuAACAAoAMAACAAYAFgACAikCKQABAAAAAQAAAJsAAQIpAAEAAQHZAAEAAACcAAUEdgRmBIQEkgAMAAAAAQACAdkB2QABAAAAmwABAAAAAQAIAAIcZAACAaACKQAGAAAAAQAIAAEAYAADAAwAIAA0AAEABAABAikAAQABAdoAAQAAAJ4AAQAEAAICKQIpAAEAAAABAAAAngADCiIKMAAIAAAAAQACAccB2gABAAAAngABAAAAAQAIAAIADAADAikBmAIpAAEAAwHHAdoB2wAGAAAAAQAIAAEAdgACAAoAUAAEAAoAGAAmADYAAQFNAAEAAgHHAU0AAAAAAAEAAwHHAU0BTQAAAAICKQIpAAEAAAABAAAAoAAAAAEAAgHHAU0AAQAAAKEAAQAEAAECKQABAAEBTQABAAAAoAABAAAAAQAIAAIACgACASsCKQABAAIBTQHHAAYAAAABAAgAAQHyAAIACgAyAAYADgLGArYERCmEABoAAQE0AAEAAQHZAAAAAAABAAEB2QABAAAAowABAAQAAQIpAAEAAAABAAAAowABAAAAAQAIAAIBpgACAikBCwAGAAAAAQAIAAEAeAABAAgABgAOABoAKChiADgARgABATQAAQABATQAAAACATYBTgABAAEBNAAAAAMB2wE2AU4AAQABATQAAAABAikAAQAAAAEAAAClAAAAAQABATQAAQAAAKYAAQAAAAEACAABABT/1QABAAAAAQAIAAEABgD1AAEAAQE0AAYAAAABAAgAAQEOAAIACgBGAAUADAJKABoCaAAsAAEBNAABAAIB2QHZAAAAAwHbATYBTgABAAIB2QHZAAAAAAABAAIB2QHZAAEAAACoAAIABgAWAAICKQIpAAEAAAABAAAAqAABAikAAQABAdkAAQAAAKkAAQAAAAEACAACAJoAAgIpAQwABgAAAAEACAABAIgAAgAKAB4AAQAEAAECKQABAAEB2QABAAAAqwAFAAwAGgAqADgASAABAdkAAQACATQB2QAAAAIBNgFOAAEAAgE0AdkAAAAAAAEAAwE0AdkB2QAAAAICKQIpAAEAAAABAAAAqwAAAAEAAgE0AdkAAQAAAKwAAQAAAAEACAACAAoAAgIpAXkAAQACATQB2QAGAAAAAQAIAAEVHAACAAoAegAJABQAIAAsB84AOABIAFYkFABiAAEBUgABAAEB2gAAAAEB2QABAAEB2gAAAAEB2gABAAEB2gAAAAMB2wE2AU4AAQABAdoAAAACATYBTgABAAEB2gAAAAAAAQACAdoB2QAAAAAAAQABAdoAAQAAAK4AAQAEAAECKQABAAAAAQAAAK4AAQAAAAEACAACFIgAAgIpAX0ABgAAAAEACAABEIAAAQAIAAcBngAQACAm3g4+AC4APAADAdsBNgFOAAEAAQHZAAAAAgE2AU4AAQABAdkAAAABAikAAQAAAAEAAACwAAAAAQABAdkAAQAAALEAAQAAAAEACAABECb/oQAGAAAAAQAIAAEQGAABAAgACAASACAAMAA+AEwAWgBqAHoAAQHZAAEAAgHZAdkAAAACATYBTgABAAIB2QHZAAAAAQHbAAEAAgHZAdkAAAAAAAEAAwHZAdkB2QAAAAAAAQADAdkB2QHaAAAAAgIpAikAAQAAAAEAAACzAAECKQABAAEB2QABAAAAtAAAAAEAAgHZAdkAAQAAALQAAQAAAAEACAABD37/ogAGAAAAAQAIAAEE1gACAAoAHgABAAQAAQIpAAEAAQHZAAEAAAC2AAUADAAaBGQAKgA6AAEB2QABAAIBMQHZAAAAAgE2AU4AAQACATEB2QAAAAICKQIpAAEAAAABAAAAtgAAAAEAAgExAdkAAQAAALcAAQAAAAEACAACBGYAAgIpAXgABgAAAAEACAABBFQAAgAKADoABAAKABYlSgAiAAEB2QABAAEB2QAAAAEBMQABAAEB2QAAAAAAAQABAdkAAQAAALkAAQAEAAECKQABAAAAAQAAALkAAQAAAAEACAACBAAAAgIpAQQABgAAAAEACAABAFAAAgAKACwAAwAIIXYAFAABATEAAQABAdoAAAAAAAEAAQHaAAEAAAC7AAEABAABAikAAQAAAAEAAAC7AAEAAAABAAgAAgAKAAICKQEFAAEAAgExAdoABgAAAAEACAABAFIAAgAKAC4ABAAKFPIVCgAWAAEBMQABAAEB2wAAAAAAAQABAdsAAQAAAL0AAQAEAAECKQABAAAAAQAAAL0AAQAAAAEACAACAAoAAgIpAQYAAQACATEB2wAGAAAAAQAIAAEBtAABAAgABQAMI8oJqAAYACYAAQExAAEAAQExAAAAAQIpAAEAAAABAAAAvwAAAAEAAQExAAEAAADAAAEAAAABAAgAAQFw/84ABgAAAAEACAABANgAAQAIAAQACgAWACIAMAABATIAAQABATIAAAAAAAEAAgEyATIAAAABAikAAQAAAAEAAADCAAAAAQABATIAAQAAAMMAAQAAAAEACAABAIr/1QAGAAAAAQAIAAEAfAABAAgABQAMABoAKAA4AEgAAQEyAAEAAgEyATIAAAAAAAEAAwEyATIBMgAAAAICKQIpAAEAAAABAAAAxQABAikAAQABATIAAQAAAMYAAAABAAIBMgEyAAEAAADGAAEAAAABAAgAAQAU/9YAAQAAAAEACAABAAYA9wABAAEBMgAGAAAAAQAIAAEAfAABAAgABQAMABoAKAA4AEgAAQExAAEAAgExATEAAAAAAAEAAwExATEBMQAAAAICKQIpAAEAAAABAAAAyAABAikAAQABATEAAQAAAMkAAAABAAIBMQExAAEAAADJAAEAAAABAAgAAQAU/88AAQAAAAEACAABAAYA+AABAAEBMQAGAAAAAQAIAAEIGgACAAoAOgAEAAogtAAWACIAAQExAAEAAQE2AAAAAAABAAIBNgHaAAAAAAABAAEBNgABAAAAywABAAQAAQIpAAEAAAABAAAAywABAAAAAQAIAAIHxgACAikBAgAGAAAAAQAIAAEAfAADAAwAQABUAAMACAAWACQAAQExAAEAAgE2AdoAAAAAAAEAAwE2AdoB2gAAAAAAAQACATYB2gABAAAAzQABAAQAAQIpAAEAAQHaAAEAAADNAAEABAACAikCKQABAAAAAQAAAM0AAQAAAAEACAACAAwAAwIpAikBAwABAAMBMQE2AdoABgAAAAEACAABAHYAAgAKAFAABAAKABgAJgA2AAEBMQABAAIBMQHZAAAAAAABAAMBMQHZAdkAAAABAikAAQABAdkAAQAAAM8AAAABAAIBMQHZAAEAAADPAAEABAACAikCKQABAAAAAQAAAM8AAQAAAAEACAACAAoAAgIpAQEAAQACATEB2QAGAAAAAQAIAAEBegACAAoAbAAFAAwAHAAsAD4AUAABAccAAQADAccBxwHaAAAAAAABAAQBxwHHAdoB2gAAAAICKQIpAAEAAQHaAAEAAADRAAECKQABAAIBxwHaAAEAAADRAAAAAQADAccBxwHaAAEAAADRAAEABAADAikCKQIpAAEAAAABAAAA0QABAAAAAQAIAAIA8AACAikBbQAGAAAAAQAIAAEA3gACAAoAYAAFAAwAGgAoADYARgABAccAAQACAccB2gAAAAEB2wABAAIBxwHaAAAAAAABAAMBxwHaAdoAAAABAikAAQABAdoAAQAAANMAAAABAAIBxwHaAAEAAADTAAEABAACAikCKQABAAAAAQAAANMAAQAAAAEACAACAGIAAgIpAW8ABgAAAAEACAABAFAAAgAKACwAAwAIHE4AFAABAccAAQABAdoAAAAAAAEAAQHaAAEAAADVAAEABAABAikAAQAAAAEAAADVAAEAAAABAAgAAgAKAAICKQFyAAEAAgHHAdoABgAAAAEACAABAVIAAgAKAB4AAQAEAAICKQIpAAEAAAABAAAA1wAEAAoAGgAoADgAAQHHAAEAAwHHAUkBSQAAAAAAAQADAccBxwFJAAAAAQIpAAEAAQFJAAEAAADXAAAAAQACAccBSQABAAAA1wABAAAAAQAIAAIA5AACAWwCKQAGAAAAAQAIAAEBNAACAAoAUgAEAAoAGgAoADgAAQHHAAEAAwHHAdkB2QAAAAAAAQADAccBxwHZAAAAAQIpAAEAAQHZAAEAAADZAAAAAQACAccB2QABAAAA2QABAAQAAgIpAikAAQAAAAEAAADZAAEAAAABAAgAAgDGAAICKQFuAAYAAAABAAgAAQBSAAIACgAcAAEABAABAikAAQAAAAEAAADbAAQAChSuDJwAFgABAccAAQABAUkAAAAAAAEAAQFJAAEAAADbAAEAAAABAAgAAgAKAAIBZwIpAAEAAgFJAccABgAAAAEACAABAFIAAgAKAC4ABAAKBVod+gAWAAEBxwABAAEB2QAAAAAAAQABAdkAAQAAAN0AAQAEAAECKQABAAAAAQAAAN0AAQAAAAEACAACAAoAAgIpAXAAAQACAccB2QAGAAAAAQAIAAEAfgABAAgABgAOABoAJgAyAD4ATAABAccAAQABAccAAAAAAAEAAgHHAccAAAABAVIAAQABAccAAAAAAAEAAgHHAVMAAAABAikAAQAAAAEAAADfAAAAAQABAccAAQAAAOAAAQAAAAEACAABABT/pAABAAAAAQAIAAEABgBiAAEAAQHHAAYAAAABAAgAAQGAAAEACAAHABAAHgAwADwTcgBIAFYAAQFSAAEAAgFJAdoAAAAEATQB2wE2AU4AAQABAUkAAAABAUkAAQABAUkAAAABAdsAAQABAUkAAAABAikAAQAAAAEAAADiAAAAAQABAUkAAQAAAOMAAQAAAAEACAABAQz/ngAGAAAAAQAIAAENyAACAAoAMAACAAYAFgACAikCKQABAAAAAQAAAOUAAQIpAAEAAQFJAAEAAADmAAMACAB0ABYAAQHbAAEAAgFJAUkAAAAAAAEAAgFJAUkAAQAAAOUAAQAAAAEACAACDWoAAgGMAikABgAAAAEACAABAI4AAQAIAAYADgAeACwAOgBKAFoAAQFSAAEAAwFJAUkB2gAAAAEBSQABAAIBSQFJAAAAAAABAAMBSQFJAUkAAAACAikCKQABAAAAAQAAAOgAAQIpAAEAAQFJAAEAAADpAAAAAQACAUkBSQABAAAA6QABAAAAAQAIAAEAFP+fAAEAAAABAAgAAQAGAOAAAQABAUkABgAAAAEACAABAMwAAQAIAAQAChnUABYAJAABATYAAQABATYAAAABAikAAQAAAAEAAADrAAAAAQABATYAAQAAAOwAAQAAAAEACAABAIr/2QAGAAAAAQAIAAEAfAABAAgABQAMABoAKAA4AEgAAQE2AAEAAgE2ATYAAAAAAAEAAwE2ATYBNgAAAAICKQIpAAEAAAABAAAA7gABAikAAQABATYAAQAAAO8AAAABAAIBNgE2AAEAAADvAAEAAAABAAgAAQAU/9oAAQAAAAEACAABAAYA8wABAAEBNgAGAAAAAQAIAAEAXgACAAoAHAABAAQAAQIpAAEAAAABAAAA8QAEAAoaOAAWACIAAQE2AAEAAQExAAAAAAABAAIBMQHZAAAAAAABAAEBMQABAAAA8QABAAAAAQAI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AAIACgAeAAEABAABAikAAQABAdoAAQAAARQABAAKBngAGAAoAAEB2gABAAIB2QHaAAAAAgIpAikAAQAAAAEAAAEUAAAAAQACAdkB2gABAAABFQABAAAAAQAIAAIAiAACAikBhgAGAAAAAQAIAAEAdgACAAoAHgABAAQAAgIpAikAAQAAAAEAAAEXAAQACgAYACYANgABAdoAAQACAdoB2QAAAAAAAQADAdoB2QHZAAAAAQIpAAEAAQHZAAEAAAEXAAAAAQACAdoB2QABAAABFwABAAAAAQAIAAIACgACAYkCKQABAAIB2QHaAAYAAAABAAgAAQFaAAIACgAeAAEABAACAikCKQABAAAAAQAAARkABAAKABgAJgA2AAEB2gABAAIB2gFJAAAAAAABAAMB2gFJAUkAAAABAikAAQABAUkAAQAAARkAAAABAAIB2gFJAAEAAAEZAAEAAAABAAgAAgDuAAIBiAIpAAYAAAABAAgAAQDcAAIACgAcAAEABAABAikAAQAAAAEAAAEbAAUADAgqABgAJAAwAAEB2gABAAEBSQAAAAAAAQACAUkB2gAAAAAAAQACAUkB2wAAAAAAAQABAUkAAQAAARsAAQAAAAEACAACAHoAAgGBAikABgAAAAEACAABAGgAAgAKAB4AAQAEAAECKQABAAEB2gABAAABHQAEAAoFMgAYACgAAQHaAAEAAgFJAdoAAAACAikCKQABAAAAAQAAAR0AAAABAAIBSQHaAAEAAAEeAAEAAAABAAgAAgAKAAICKQGCAAEAAgFJAdoAAQAAAAEACAABAAYATwABAAEB2gAGAAAAAQAIAAEFogACAAoAIgAEAGYF3AXoAAoAAAABAAEB3gABAAABIAABAAQAAQIpAAEAAAABAAABIAABAAAAAQAIAAIFZgACAikBqgAGAAAAAQAIAAEFagABAAgABgAOABoFkAWcACYANAABAd4AAQABAd4AAAABAdsAAQABAd4AAAABAikAAQAAAAEAAAEiAAAAAQABAd4AAQAAASMAAQAAAAEACAABBRj/1AAGAAAAAQAIAAEAbgADAAwAIABGAAEABAACAikCKQABAAAAAQAAASUAAwAIBaAAFgABAdsAAQACAd4B2gAAAAAAAQACAd4B2gABAAABJQABAAQAAQIpAAEAAQHaAAEAAAElAAEAAAABAAgAAgAMAAMBqwIpAikAAQADAdoB2wHeAAYAAAABAAgAAQDoAAIACgBUAAUADAAYACQAMAA8AAEBSQABAAEB2wAAAAEB2wABAAEB2wAAAAEB2gABAAEB2wAAAAAAAQACAdsB2wAAAAAAAQABAdsAAQAAAScAAQAEAAECKQABAAAAAQAAAScAAQAAAAEACAACAHoAAgIpAO4ABgAAAAEACAABAGgAAgAKADAAAwAIAKAAFgABAUkAAQACAdsB2wAAAAAAAQACAdsB2wABAAABKQACAAYAFgACAikCKQABAAAAAQAAASkAAQIpAAEAAQHbAAEAAAEqAAEAAAABAAgAAgAKAAICKQDvAAEAAgFJAdsABgAAAAEACAABAIgAAgAKAFAABAAKABgAKAA2AAEB2QABAAIB2wHbAAAAAgE2AU4AAQACAdsB2wAAAAAAAQADAdsB2wHbAAAAAAABAAIB2wHbAAEAAAEsAAIABgAWAAICKQIpAAEAAAABAAABLAABAikAAQABAdsAAQAAAS0AAQAAAAEACAACAAoAAgIpAX8AAQACAdkB2wABAAAAAQAIAAEABgBOAAEAAQHbAAYAAAABAAgAAQB8AAMADAAgADQAAQAEAAECKQABAAEBxwABAAABLwABAAQAAgIpAikAAQAAAAEAAAEvAAMACAAWACQAAQHbAAEAAgFJAccAAAAAAAEAAwFJAccBxwAAAAAAAQACAUkBxwABAAABLwABAAAAAQAIAAIADAADAikBjQIpAAEAAwFJAccB2wAGAAAAAQAIAAEAjgADAAwAIAA0AAEABAACAikCKQABAAAAAQAAATEAAQAEAAECKQABAAEBxwABAAABMQAEAAoAGAAoADYAAQHbAAEAAgHZAccAAAACATYBTgABAAIB2QHHAAAAAAABAAMB2QHHAccAAAAAAAEAAgHZAccAAQAAATEAAQAAAAEACAACAAwAAwGfAikCKQABAAMBxwHZAdsABgAAAAEACAABAHwAAwAMAEAAVAADAAgAFgAkAAEBxwABAAIB2QHaAAAAAAABAAMB2QHaAdoAAAAAAAEAAgHZAdoAAQAAATMAAQAEAAECKQABAAEB2gABAAABMwABAAQAAgIpAikAAQAAAAEAAAEzAAEAAAABAAgAAgAMAAMCKQIpAXEAAQADAccB2QHaAAYAAAABAAgAAQB8AAMADAAgAFQAAQAEAAECKQABAAEB2gABAAABNQADAAgAFgAkAAEBxwABAAIBSQHaAAAAAAABAAMBSQHaAdoAAAAAAAEAAgFJAdoAAQAAATUAAQAEAAICKQIpAAEAAAABAAABNQABAAAAAQAIAAIADAADAikCKQFoAAEAAwFJAccB2gAGAAAAAQAIAAEAhgACAAoATgAEAAoAGAAmADQAAQHbAAEAAgHeAd4AAAAAAAEAAwHeAd4B3gAAAAAAAQADAd4B3gHaAAAAAAABAAIB3gHeAAEAAAE3AAIABgAWAAICKQIpAAEAAAABAAABNwABAikAAQABAd4AAQAAATgAAQAAAAEACAACAAoAAgIpAawAAQACAdsB3gABAAAAAQAIAAEABgBLAAEAAQHeAAYAAAABAAgAAQGsAAIACgBGAAQACgAWACIALgABAUkAAQABAd4AAAAAAAEAAgHeAd4AAAAAAAEAAgHeAdoAAAAAAAEAAQHeAAEAAAE6AAEABAABAikAAQAAAAEAAAE6AAEAAAABAAgAAgFMAAICKQDwAAYAAAABAAgAAQDOAAIACgAeAAEABAACAikCKQABAAAAAQAAATwABAAKABgAJgA2AAEB3gABAAIB3gHaAAAAAAABAAMB3gHaAdoAAAABAikAAQABAdoAAQAAATwAAAABAAIB3gHaAAEAAAE8AAEAAAABAAgAAgBiAAIBswIpAAYAAAABAAgAAQBQAAIACgAcAAEABAABAikAAQAAAAEAAAE+AAMACAaiABQAAQHeAAEAAQHaAAAAAAABAAEB2gABAAABPgABAAAAAQAIAAIACgACAbECKQABAAIB2gHeAAYAAAABAAgAAQBcAAIACgAcAAEABAABAikAAQAAAAEAAAFAAAMACAAUACAAAQHeAAEAAQFJAAAAAAABAAIBSQFJAAAAAAABAAEBSQABAAABQAABAAAAAQAIAAIACgACAa8CKQABAAIBSQHeAAYAAAABAAgAAQBcAAIACgAcAAEABAABAikAAQAAAAEAAAFCAAMACAAUACAAAQHeAAEAAQG+AAAAAAABAAIBvgG+AAAAAAABAAEBvgABAAABQgABAAAAAQAIAAIACgACAbACKQABAAIBvgHeAAYAAAABAAgAAQBQAAIACgAcAAEABAABAikAAQAAAAEAAAFEAAMACAjYABQAAQHfAAEAAQHZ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AAgAFAAgAAEBQAABAAEBNgAAAAAAAQACATYBNgAAAAAAAQABATYAAQAAAWQAAQAAAAEACAACAAoAAgEaAikAAQACATYBQAAGAAAAAQAIAAEAagACAAoARgAEAAoAFgAiAC4AAQFAAAEAAQFNAAAAAAABAAIBTQFNAAAAAAABAAIBTQFOAAAAAAABAAEBTQABAAABZgABAAQAAQIpAAEAAAABAAABZgABAAAAAQAIAAIACgACAikBHwABAAIBQAFNAAYAAAABAAgAAQBcAAIACgAcAAEABAABAikAAQAAAAEAAAFoAAMACAAUACAAAQFAAAEAAQE0AAAAAAABAAIBNAE0AAAAAAABAAEBNAABAAABaAABAAAAAQAIAAIACgACARkCKQABAAIBNAFAAAYAAAABAAgAAQBcAAIACgAcAAEABAABAikAAQAAAAEAAAFqAAMACAAUACAAAQFAAAEAAQExAAAAAAABAAIBMQExAAAAAAABAAEBMQABAAABagABAAAAAQAIAAIACgACARgCKQABAAIBMQFAAAYAAAABAAgAAQBcAAIACgA4AAMACAAUACAAAQFAAAEAAQHZAAAAAAABAAIB2QHZAAAAAAABAAEB2QABAAABbAABAAQAAQIpAAEAAAABAAABbAABAAAAAQAIAAIACgACAikBHgABAAIBQAHZAAYAAAABAAgAAQB8AAMADABAAFQAAwAIABYAJAABAUAAAQACAU0BTgAAAAAAAQADAU0BTgFOAAAAAAABAAIBTQFOAAEAAAFuAAEABAABAikAAQABAU4AAQAAAW4AAQAEAAICKQIpAAEAAAABAAABbgABAAAAAQAIAAIADAADAikCKQEgAAEAAwFAAU0BTgAGAAAAAQAIAAEAXAACAAoAHAABAAQAAQIpAAEAAAABAAABcAADAAgAFAAgAAEBUwABAAEBQAAAAAAAAQACAUABQAAAAAAAAQABAUAAAQAAAXAAAQAAAAEACAACAAoAAgD5AikAAQACAUABUwAGAAAAAgAKABwAAwABAHoAAQB6AAAAAQAAAXIAAwABABIAAQBoAAAAAQAAAXIAAgACAAEALQAAAC8APQAtAAYAAAACAAoAHAADAAAAAQA8AAEAJAABAAABdAADAAEAEgABACoAAAABAAABdAACAAECJQIoAAAAAQAAAAEACAABAAYABQACAAECIAIjAAAAAQAAAAEACAABAAYABQABAAEAUwAGAAAAAQAIAAEASgABAAgAAgAGABYAAQBdAAEAAQBdAAEAAAF7AAEAHgABAAEAHgABAAABfAABAAAAAQAIAAEAFAAPAAEAAAABAAgAAQAGABAAAQABATgAAQAAAAEACAABAOgAMgABAAAAAQAIAAIAHAALANEA0gDTANQA1QDWANcA2ADZANoB4wACAAIAlQCeAAAB1QHVAAoAAQAAAAEACAABAAb/dgABAAEBQwABAAAAAQAIAAEAkgAaAAYAAAACAAoAIgADAAEAEgABAEIAAAABAAABgwABAAEAuQADAAEAEgABACoAAAABAAABgwACAAEApQCuAAAAAQAAAAEACAABAAb/9gACAAEArwC4AAAABgAAAAIACgAkAAMAAQAsAAEAEgAAAAEAAAGFAAEAAgABAD4AAwABABIAAQAcAAAAAQAAAYUAAgABAJUAngAAAAEAAgAiAGEAAQAAAAEACAACAA4ABACSAJMAkgCTAAEABAABACIAPgBhAAQAAAABAAgAAQAUAAEACAABAAQBywADAGEBLwABAAEAIAABAAAAAQAIAAIAEgAGAUYBSAIlAiYCJwIoAAEABgExAUcCIAIhAiICIwABAAAAAQAIAAEABgAKAAEAAQCVAAEAAAABAAgAAgAgAA0APACFAIQAfACGAIoAiwCMAI0AjgCHAIgAiQABAA0AHQBQAFwAXQBrAG8AcABxAHIAcwB3AHgAeQABAAAAAQAIAAIAGAAJADsAjwCBAIIAfQCDAIcAiACJAAEACQA2AFAAXQBeAG4AdQB3AHgAeQABAAAAAQAIAAIADgAEAS0BLgG7AbwAAQAEAQsBDAF6AXsAAQAAAAEACAACAAoAAgCQAJEAAQACAFAAhQABAAAAAQAIAAEAUAAfAAEAAAABAAgAAQAGAA8AAQABAG4AAQAAAAEACAABAAYALQABAAEAUQABAAAAAQAIAAEABgAlAAEAAQBaAAEAAAABAAgAAQAGACQAAQABAF0AAQAAAAEACAABAAYAJAABAAEAXgABAAAAAQAIAAIACgACADsAgwABAAIANgB1AAEAAAABAAgAAgAKAAIAPACEAAEAAgAdAFwAAQAAAAEACAABALQANQABAAAAAQAIAAEABgAbAAEAAQBrAAEAAAABAAgAAQAGABAAAQADAHcAeAB5AAEAAAABAAgAAQAGABsAAgABAG8AcwAAAAEAAAABAAgAAgAQAAUBtQG2AbcB0gHTAAEABQFzAZkBmgHNAc8AAQAAAAEACAACAA4ABAG4AbkBugHMAAEABAFkAWUBZgG/AAEAAAABAAgAAQAGABIAAQABACsAAQAAAAEACAABAAYAPwABAAEAUAABAAAAAQAIAAIAJAAPAKAAoQCiAL0AvgC/AMAAwQDCANsA3ADdAN4A3wDgAAEADwCXAJsAngCnAKsArgCxALUAuADJAM0A0ADTANcA2gABAAAAAQAIAAIAEAAFAKMAwwDEAOEA4gABAAUAnQCtALcAzwDZAAEAAAABAAgAAgAQAAUApADFAMYA4wDkAAEABQCaAKoAtADMANYAAA==',
}
local function __kun1DecodeBase64(data)
	local okEnv, env = pcall(getfenv)
	local lib = okEnv and type(env) == 'table' and rawget(env, 'base64') or nil
	if type(lib) == 'table' and type(lib.decode) == 'function' then
		local ok, res = pcall(lib.decode, data)
		if ok and type(res) == 'string' and #res > 0 then return res end
	end
	local n = #data
	if n % 4 ~= 0 then return '' end
	local size = n // 4 * 3
	if string.sub(data, -2) == '==' then size -= 2 elseif string.sub(data, -1) == '=' then size -= 1 end
	local out = buffer.create(size)
	local pos = 0
	for i = 1, n, 4 do
		local a = __kun1FontLookup[string.byte(data, i)]
		local b = __kun1FontLookup[string.byte(data, i + 1)]
		local c = __kun1FontLookup[string.byte(data, i + 2)]
		local d = __kun1FontLookup[string.byte(data, i + 3)]
		if not a or not b or not c or not d then return '' end
		local triple = a * 262144 + b * 4096 + (c >= 0 and c or 0) * 64 + (d >= 0 and d or 0)
		if pos < size then buffer.writeu8(out, pos, triple // 65536); pos += 1 end
		if pos < size then buffer.writeu8(out, pos, triple // 256 % 256); pos += 1 end
		if pos < size then buffer.writeu8(out, pos, triple % 256); pos += 1 end
	end
	return buffer.tostring(out)
end
local function __kun1MountFont()
	if type(writefile) ~= 'function' or type(getcustomasset) ~= 'function' then return nil end
	local folder = '0xKun1/fonts'
	local weights = { { 'Regular', 400 }, { 'Medium', 500 }, { 'SemiBold', 600 }, { 'Bold', 700 } }
	local faces = {}
	for _, entry in ipairs(weights) do
		local file = folder .. '/JetBrainsMono-' .. entry[1] .. '.ttf'
		local bytes = __kun1DecodeBase64(__kun1FontData[entry[1]])
		if #bytes == 0 or not pcall(writefile, file, bytes) then return nil end
		if type(isfile) == 'function' and not isfile(file) then return nil end
		local okAsset, asset = pcall(getcustomasset, file)
		if not okAsset or type(asset) ~= 'string' or asset == '' then return nil end
		faces[#faces + 1] = { name = entry[1], weight = entry[2], style = 'normal', assetId = asset }
	end
	local okEncode, body = pcall(function() return game:GetService('HttpService'):JSONEncode({ name = 'JetBrains Mono', faces = faces }) end)
	if not okEncode then return nil end
	local familyFile = folder .. '/JetBrainsMono-family.json'
	if not pcall(writefile, familyFile, body) then return nil end
	if type(isfile) == 'function' and not isfile(familyFile) then return nil end
	local okFamily, family = pcall(getcustomasset, familyFile)
	if okFamily and type(family) == 'string' and family ~= '' then return family end
	return nil
end

-- Soft radial blob sprite (128x128 RGBA) is embedded and mounted offline like the fonts.
local __kun1BlobData = 'iVBORw0KGgoAAAANSUhEUgAAAIAAAACACAMAAAD04JH5AAABgFBMVEX///////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////8P5Yj7AAAAgHRSTlMAAgQGCAoMDhASFBYYGhweICIkJigqLC4wMjQ2ODo8PkBCREZISkxOUFJUVlhaXF5gYmRmaGpsbnBydHZ4enx+gIKEhoiKjI6QkpSWmJqcnqCipKaoqqyusLK0tri6vL7AwsTGyMrMztDS1NbY2tze4OLk5ujq7O7w8vT2+Pr8/qRo4+4AAAr7SURBVHja7ZvnW1pdFsVfZ+JEY9QoqDQbNqQoKAJSpChFQRQQQQV7F1SMLWUm//qsfe4FxMQkqHkPzzyzPyCPX9bvrL32vgr3/vXX/+u5VVdRf7/0Px7V34UhSP8T9aai6DcCxp9VZ+Jv3tTX1/8L9VYseo9fEQaD+HPqgjgpNzQ0ot6xoncNDcRRhPgDDEwe6qRNwk1N79+/bxYLb5uaCIQoiOHVEUrqJA7p5paW1tYPHz60scKb1taWFnA0MYgiw+vKM3WINze3tEK4XSKRSqUdrPBGImkHSGsL3AAEY3g1BJhflH/PxNslEO7s6pLJ5GLJZF1dnQABBUG8LyG8QiNK8jg8qUO8s0smVyiVKlV3d3cPCj9UKqVSIZeBQiohBtjwSghl+eYWnF3awcRV3T29ff39atTAAL329/f19nSrGESHFD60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'
local function __kun1MountBlob()
	if type(writefile) ~= 'function' or type(getcustomasset) ~= 'function' then return nil end
	local file = '0xKun1/bg/blob.png'
	local bytes = __kun1DecodeBase64(__kun1BlobData)
	if #bytes == 0 or not pcall(writefile, file, bytes) then return nil end
	if type(isfile) == 'function' and not isfile(file) then return nil end
	local okAsset, asset = pcall(getcustomasset, file)
	if okAsset and type(asset) == 'string' and asset ~= '' then return asset end
	return nil
end
local __kun1BlobAsset = __kun1MountBlob()

-- Radial vignette sprite (96x96 RGBA, black with baked alpha), mounted the same way.
local __kun1VigData = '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'
local function __kun1MountVig()
	if type(writefile) ~= 'function' or type(getcustomasset) ~= 'function' then return nil end
	local file = '0xKun1/bg/vignette.png'
	local bytes = __kun1DecodeBase64(__kun1VigData)
	if #bytes == 0 or not pcall(writefile, file, bytes) then return nil end
	if type(isfile) == 'function' and not isfile(file) then return nil end
	local okAsset, asset = pcall(getcustomasset, file)
	if okAsset and type(asset) == 'string' and asset ~= '' then return asset end
	return nil
end
local __kun1VigAsset = __kun1MountVig()

-- 64x64 transparent 4-point white sparkle sprite, mounted through the same custom-asset path as the background.
local __kun1SparkleData = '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'
local function __kun1MountSparkle()
	if type(writefile) ~= 'function' or type(getcustomasset) ~= 'function' then return nil end
	local file = '0xKun1/bg/sparkle.png'
	local bytes = __kun1DecodeBase64(__kun1SparkleData)
	if #bytes == 0 or not pcall(writefile, file, bytes) then return nil end
	if type(isfile) == 'function' and not isfile(file) then return nil end
	local okAsset, asset = pcall(getcustomasset, file)
	if okAsset and type(asset) == 'string' and asset ~= '' then return asset end
	return nil
end
local __kun1SparkleAsset = __kun1MountSparkle()
local a local aa,ab,ac,ad,ae,af,ag,ah,ai,aj,ak,al,b,c,d,e,f,g,h,i,j={function()local b,c,d=a(1)local e return(function(
...)local f,g,h,i,j,k,l=d(c.utility.variables),d(c.utility.image),d(c.utility.locale),d(c.utility.constants),d(c.utility
.heartbeat),d(c.utility.liveWindows),d(c.types)export type Theme=l.Theme export type Custom=l.Custom export type
CustomProps=l.CustomProps export type ChangeConnection=l.ChangeConnection export type Condition=l.Condition export type
Translator=l.Translator export type Translations=l.Translations export type WindowConfiguration=l.WindowConfiguration
export type WindowProps=l.WindowProps export type TabProps=l.TabProps export type TagProps=l.TagProps export type
SectionProps=l.SectionProps export type GroupProps=l.GroupProps export type ButtonProps=l.ButtonProps export type
ToggleProps=l.ToggleProps export type SliderProps=l.SliderProps export type DropdownProps=l.DropdownProps export type
InputProps=l.InputProps export type KeybindProps=l.KeybindProps export type ColorPickerProps=l.ColorPickerProps export
type StatProps=l.StatProps export type ProgressProps=l.ProgressProps export type ConsoleProps=l.ConsoleProps export type
TextProps=l.TextProps export type DividerProps=l.DividerProps export type NotifyProps=l.NotifyProps export type
ToastProps=l.ToastProps export type PopupBox=l.PopupBox export type PopupOption=l.PopupOption export type PopupProps=l.
PopupProps export type Moveable=l.Moveable export type Lockable=l.Lockable export type Window=l.Window export type Tab=l
.Tab export type Group=l.Group export type Button=l.Button export type Toggle=l.Toggle export type Slider=l.Slider
export type Dropdown=l.Dropdown export type Input=l.Input export type Keybind=l.Keybind export type ColorPicker=l.
ColorPicker export type Stat=l.Stat export type Progress=l.Progress export type Console=l.Console export type Section=l.
Section export type TabSection=l.TabSection export type Text=l.Text export type Divider=l.Divider export type Tag=l.Tag
export type Popup=l.Popup export type Rayfield=l.Rayfield type WindowModule={new:(l.WindowProps)->l.Window}local m={}::
Rayfield function m.RegisterIcons(n,o,p)g.registerIcons(o,p)end local function n()local o=Instance.new'ScreenGui'o.Name=f.httpService:GenerateGUID(false)o.ClipToDeviceSafeArea=false o.DisplayOrder=i.displayOrder.banner o.IgnoreGuiInset=true o.ResetOnSpawn=false o.Enabled=true o.SafeAreaCompatibility=Enum.SafeAreaCompatibility.None o.ScreenInsets=Enum.ScreenInsets.DeviceSafeInsets o.ZIndexBehavior=Enum.ZIndexBehavior.Sibling o.Parent=f.guiContainer local p=Instance.new'Frame'p.Name='Kun1Splash'p.AnchorPoint=Vector2.new(0.5,0.5)p.BackgroundColor3=Color3.fromRGB(6,15,16)p.BackgroundTransparency=0.03 p.BorderSizePixel=0 p.Position=UDim2.fromScale(0.5,0.5)p.Size=UDim2.fromOffset(212,58)p.Parent=o local q=Instance.new'UICorner'q.CornerRadius=UDim.new(0,0)q.Parent=p local r=Instance.new'UIStroke'r.Color=Color3.fromRGB(79,209,176)r.Transparency=0.55 r.Thickness=1 r.Parent=p local u=Instance.new'TextLabel'u.Name='SplashTitle'u.Text='0xKun1 UI'u.Size=UDim2.fromScale(1,1)u.BackgroundTransparency=1 u.BorderSizePixel=0 u.FontFace=f.brandFont(Enum.FontWeight.Bold)u.TextSize=22 u.TextColor3=Color3.fromRGB(238,247,242)u.Parent=p local v=Instance.new'Frame'v.Name='SplashBar'v.AnchorPoint=Vector2.new(0.5,1)v.Position=UDim2.new(0.5,0,1,-7)v.Size=UDim2.fromOffset(36,3)v.BackgroundColor3=Color3.fromRGB(79,209,176)v.BorderSizePixel=0 v.Parent=p local w=Instance.new'UICorner'w.CornerRadius=UDim.new(0,0)w.Parent=v return o end function m.CreateWindow(o,p:l.
WindowProps):l.Window local q:l.Window?,r:(()->())?if f.secureMode then g.preload(function(s)if s<=0 then return end
local function t()if not q or q.unloaded then return end q:Notify{title=h.resolve'Secure mode',content=if s==1 then h.
resolve"An asset couldn't be cached and won't appear."else h.resolve"Some assets couldn't be cached and won't appear."}
end if q then t()else r=t end end)end local s,t,u=n(),pcall(function()return(d(c.components.window)::WindowModule).new(p
)end)if not t then s:Destroy()error(u,0)end local v=u::l.Window q=v local w,x=if typeof(p)=='table'then p.name or(p::any
).Name else nil,(v::any).configuration if typeof(w)=='string'and(x.autoSave or x.autoLoad)then local y,z=v:GetPath()if z
then k.claim(m,w,z,v)end end local y=if typeof(p)=='table'then p.heartbeat or(p::any).Heartbeat else nil if y~=nil then
j.start(y,function()local z=(v::any).screenGui return not v.unloaded and(z==nil or z.Parent~=nil)end)end if r then task.
spawn(r)r=nil end if f.secureMode then task.spawn(function()local z,A=f.fontManager:loadFont(i.fontAsset,Enum.FontWeight
.Medium),f.fontManager:loadFont(i.fontAsset,Enum.FontWeight.SemiBold)if not v.unloaded and z and A and z~=f.fallbackFont
and A~=f.fallbackFont then v:ChangeTheme{Font=z,TitleFont=A}end end)end task.spawn(function()task.wait(0.5)s:Destroy()
task.wait(0.5)if not v.unloaded then v:Show()end end)return v end return m end)()end,[3]=function()local b,c,d=a(3)local
e return(function(...)local f={}f.__index=f f.__type='Action'local g=c.Parent.Parent.utility local h,i,j=d(g.variables),
d(g.log),d(g.HapticEngine)function f.new(k,l)l=if typeof(l)=='table'then l else{}local m=setmetatable({window=assert(k,
'Missing argument #1 (Window expected)'),name=l.name or l.Name or'Action',icon=assert(l.icon or l.Icon,
'Missing argument (Icon expected)'),callback=assert(l.callback or l.Callback,'Missing argument (Function expected)'),
linkedTab=l.linkedTab or l.LinkedTab},f)m.action=m.window:Create('Frame',{Name=m.name,BorderSizePixel=0,LayoutOrder=-(l.
order or 0),Size=UDim2.fromOffset(24,24),BackgroundTransparency=1,Parent=m.window.actionContainer})m.iconLabel=m.window:
Create('ImageLabel',{Image=m.icon,Size=UDim2.fromOffset(20,20),BorderSizePixel=0,AnchorPoint=Vector2.new(0.5,0.5),
Position=UDim2.fromScale(0.5,0.5),BackgroundTransparency=1,ImageTransparency=1,Parent=m.action},{ImageColor3=
'ActionColor'})m.interact=m.window:Create('TextButton',{BackgroundTransparency=1,Size=UDim2.fromScale(1,1),
BorderSizePixel=0,Position=UDim2.fromScale(0.5,0.5),AnchorPoint=Vector2.new(0.5,0.5),TextTransparency=1,Parent=m.action}
)local function n()if not m.window:_settled()then return end if m.linkedTab and m.window.selectedTab==m.linkedTab then
return end if m.isLit and m:isLit()then return end h.tweenService:Create(m.iconLabel,TweenInfo.new(0.25,Enum.EasingStyle
.Quint,Enum.EasingDirection.Out),{ImageTransparency=0.6}):Play()end m.window:Connect(m.interact.MouseButton1Click,
function()j.click()task.spawn(function()local o,p=pcall(m.callback)if not o then i.warn(`0xKun1 UI encountered an error, with the callback for a {
m.__type} component named '{m.name}':`)i.print(p)end n()end)end)m.window:Connect(m.interact.MouseEnter,function()if not
m.window:_interactive()then return end h.tweenService:Create(m.iconLabel,TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.
EasingDirection.Out),{ImageTransparency=0.2}):Play()end)m.window:Connect(m.interact.MouseLeave,n)return m end return f
end)()end,[4]=function()local b,c,d=a(4)local e return(function(...)local f={}f.__index=f f.__type='Button'local g=c.
Parent.Parent.utility local h,i,j,k,l,m=d(g.variables),d(g.functions),d(g.moveable),d(g.lockable),d(g.locale),d(g.
HapticEngine)function f.new(n,o)o=if typeof(o)=='table'then o else{}local p=setmetatable({tab=assert(n,
'Missing argument #1 (Tab expected)'),window=n.window,name=o.name or o.Name or'Button',icon=o.icon or o.Icon,description
=o.description or o.Description,compact=n.compact or false,callback=o.callback or o.Callback or function()end},f)if p.
compact then p:_buildCompact()else p:_buildFull()end if p.description and not p.compact then p.descriptor=d(c.Parent.
descriptor).new(p.tab,{description=p.description})end return p end function f._runCallback(n)n.window:_siaUsed(n,'press'
)n.window:_runGuarded(n,n.callback)end function f._buildFull(n)n.main=n.window:Create('Frame',{Size=UDim2.new(1,-20,0,43
),BorderSizePixel=0,Name=n.name,BackgroundColor3=Color3.fromRGB(255,255,255),BackgroundTransparency=1,Parent=n.tab.
tabPage},{BackgroundTransparency='ElementTransparency'})n.stroke=n.window:StyleElementBody(n.main)n.hoverOverlay=n.
window:CreateHoverOverlay(n.main)n.container=n.window:Create('Frame',{BorderSizePixel=0,Parent=n.main,Size=UDim2.new(0,
170,0,16),Position=UDim2.new(0,20,0.5,0),AnchorPoint=Vector2.new(0,0.5),BackgroundTransparency=1})n.containerLayout=n.
window:Create('UIListLayout',{Padding=UDim.new(0,5),FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.
VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Left,Parent=n.container})if n.icon then n.
iconLabel=n.window:Create('ImageLabel',{ZIndex=5,Image=n.icon,Size=UDim2.fromOffset(16,16),BorderSizePixel=0,
BackgroundTransparency=1,ImageTransparency=1,Parent=n.container},{ImageColor3='ContentColor'})end n.title=n.window:
Create('TextLabel',{ZIndex=5,Text=l.t(n.name),Size=UDim2.fromOffset(250,16),BorderSizePixel=0,BackgroundTransparency=1,TextSize=
16,AutomaticSize=Enum.AutomaticSize.X,TextXAlignment=Enum.TextXAlignment.Left,TextWrapped=true,LayoutOrder=1,
TextTransparency=1,Parent=n.container},{TextColor3='ContentColor',FontFace='Font'})n.interact=n.window:Create(
'TextButton',{BackgroundTransparency=1,Size=UDim2.fromScale(1,1),BorderSizePixel=0,Position=UDim2.fromScale(0.5,0.5),
AnchorPoint=Vector2.new(0.5,0.5),TextTransparency=1,Parent=n.main})n.window:_wireElementHover(n)n.window:ConnectFor(n,n.
interact.MouseButton1Click,function()m.click()h.tweenService:Create(n.stroke,TweenInfo.new(0.25,Enum.EasingStyle.Quint,
Enum.EasingDirection.Out),{Transparency=1}):Play()h.tweenService:Create(n.main,TweenInfo.new(0.6,Enum.EasingStyle.
Exponential,Enum.EasingDirection.Out),{Size=UDim2.new(1,-26,0,43)}):Play()n:_runCallback()task.wait(0.11)h.tweenService:
Create(n.main,TweenInfo.new(0.25,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),{Size=UDim2.new(1,-20,0,43)}):
Play()h.tweenService:Create(n.stroke,TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{Transparency=n
.window.theme.ElementStrokeTransparency}):Play()end)end function f._buildCompact(n)local o=n.window n.main,n.stroke,n.
interact=o:_buildCompactRow(n.tab,n.name)n.hoverOverlay=n.interact o:Create('UIPadding',{PaddingLeft=UDim.new(0,16),
PaddingRight=UDim.new(0,16),Parent=n.interact})o:Create('UIListLayout',{FillDirection=Enum.FillDirection.Horizontal,
VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Center,Padding=UDim.new(0,6
),Parent=n.interact})if n.icon then n.iconLabel=o:Create('ImageLabel',{ZIndex=5,Image=n.icon,Size=UDim2.fromOffset(16,16),
BorderSizePixel=0,BackgroundTransparency=1,LayoutOrder=0,ImageTransparency=1,Parent=n.interact},{ImageColor3=
'ContentColor'})end n.title=o:Create('TextLabel',{ZIndex=5,Text=l.t(n.name),Size=UDim2.fromOffset(0,16),AutomaticSize=Enum.
AutomaticSize.X,BorderSizePixel=0,BackgroundTransparency=1,TextSize=16,TextXAlignment=Enum.TextXAlignment.Left,
TextTruncate=Enum.TextTruncate.AtEnd,LayoutOrder=1,TextTransparency=1,Parent=n.interact},{TextColor3='ContentColor',
FontFace='Font'})o:Create('UIFlexItem',{FlexMode=Enum.UIFlexMode.Shrink,Parent=n.title})n.window:_wireElementHover(n)n.
window:ConnectFor(n,n.interact.MouseButton1Click,function()m.click()h.tweenService:Create(n.stroke,TweenInfo.new(0.25,
Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{Transparency=1}):Play()n:_runCallback()task.wait(0.11)h.tweenService:
Create(n.stroke,TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{Transparency=n.window.theme.
ElementStrokeTransparency}):Play()end)end function f._setShown(n,o,p)if o then n.window:_revealCommon(n,p)else n.window:
_hideCommon(n,p)end end function f._minWidth(n)local o=32 if n.icon then o+=22 end o+=i.textWidth(n.window.theme.Font,16
,l.resolve(n.name))return o end j(f)k(f)return f end)()end,[5]=function()local b,c,d=a(5)local e return(function(...)
local f=c.Parent.Parent.utility local g,h,i,j,k,l,m,n=d(f.variables),d(f.filesystem),d(f.constants),d(f.locale),d(f.
pointer),d(f.HapticEngine),{},5 function m.buildCollapsedFace(o)local p=o.showIconOnly o.collapsedIcon=o:Create(
'ImageLabel',{Name='CollapsedIcon',AnchorPoint=if p then Vector2.new(0.5,0.5)else Vector2.new(0,0.5),Position=if p then
UDim2.fromScale(0.5,0.5)else UDim2.new(0,16,0.5,0),Size=UDim2.fromOffset(24,24),BackgroundTransparency=1,Image=o.
showIcon,ZIndex=i.zIndex.restoreContent,ImageTransparency=1,Parent=o.main},{ImageColor3='TitlingColor'})o:Create(
'UICorner',{Parent=o.collapsedIcon},{CornerRadius='PillCornerRadius'})local q=o:Create('Frame',{Name='CollapsedText',
Visible=not p,AnchorPoint=Vector2.new(0,0.5),Position=UDim2.new(0,50,0.5,0),Size=UDim2.new(1,-60,0,32),
BackgroundTransparency=1,ZIndex=i.zIndex.restoreContent,Parent=o.main})o:Create('UIListLayout',{Padding=UDim.new(0,1),
VerticalAlignment=Enum.VerticalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent=q})o.collapsedTitle=o:
Create('TextLabel',{Name='Title',Text=o.showName,Size=UDim2.new(1,0,0,16),BackgroundTransparency=1,FontFace=g.brandFont(
Enum.FontWeight.Medium),RichText=true,TextSize=16,TextWrapped=true,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=1
,ZIndex=i.zIndex.restoreContent,TextTransparency=1,Parent=q},{TextColor3='TitlingColor'})o.collapsedSubtitle=o:Create(
'TextLabel',{Name='Subtitle',Text=j.t'Tap to show',Size=UDim2.new(1,0,0,14),BackgroundTransparency=1,FontFace=g.
brandFont(Enum.FontWeight.Medium),TextSize=14,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=2,ZIndex=i.zIndex.
restoreContent,TextTransparency=1,Parent=q},{TextColor3='TitlingColor'})o.collapsedInteract=o:Create('TextButton',{Name=
'CollapsedInteract',BackgroundTransparency=1,Size=UDim2.fromScale(1,1),Text='',TextTransparency=1,Visible=false,ZIndex=i
.zIndex.restoreInteract,Parent=o.main})m.bindCollapsedDrag(o)end function m.bindCollapsedDrag(o)local p,q,r,s,t=g.
userInputService,false,Vector2.zero,(Vector2.zero)local function u()if o.screenGui and o.screenGui.IgnoreGuiInset then
return g.guiService:GetGuiInset()end return Vector2.zero end o:Connect(o.collapsedInteract.InputBegan,function(v,w)if w
or not o.hidden or o.animating or k.held(t)then return end local x=v.UserInputType.Name if x~='MouseButton1'and x~=
'Touch'then return end t,q=v,false s=k.position(v)r=o.main.AbsolutePosition+o.main.AbsoluteSize*o.main.AnchorPoint-s end
)o:Connect(p.InputEnded,function(v)if not t or not k.releases(t,v)then return end t=nil if q then o._collapsedPosition=o
.main.Position return end l.click()o:ToggleHide()end)o:Connect(p.WindowFocusReleased,function()t=nil end)o:Connect(g.
runService.RenderStepped,function()if not t then return end if not o.hidden or o.animating then t=nil return end local v
=k.position(t)if not q and(v-s).Magnitude<n then return end q=true local w=v+r+u()o.main.Position=UDim2.fromOffset(w.X,w
.Y)end)end function m.isNewUser()local o=g.localPlayer if not o then return false end if typeof(h.isfile)~='function'or
typeof(h.writefile)~='function'then return true end local p,q,r=g.fileSystemManager:getPath'lastuser.txt',tostring(o.
UserId),true pcall(function()if h.isfile(p)then r=h.readfile(p)~=q end end)pcall(function()h.writefile(p,q)end)return r
end function m.setCollapsedShown(o,p,q)local r={[o.collapsedIcon]={ImageTransparency=if p then 0 else 1}}if not o.
showIconOnly then r[o.collapsedTitle]={TextTransparency=if p then 0 else 1}r[o.collapsedSubtitle]={TextTransparency=if p
then 0.5 else 1}end for s,t in r do if q then g.tweenService:Create(s,q,t):Play()else for u,v in t do s[u]=v end end end
end return m end)()end,[6]=function()local b,c,d=a(6)local e return(function(...)local f={}f.__index=f f.__type=
'ColorPicker'local g=c.Parent.Parent.utility local h,i,j,k,l,m,n,o,p,q,r,s,t,u,v,w,x,y,z,A,B=d(g.valueEvents),d(g.
variables),d(g.pointerDrag),d(g.functions),d(g.moveable),d(g.lockable),d(g.constants),d(g.locale),d(g.HapticEngine),
ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(255,0,0)),ColorSequenceKeypoint.new(0.17,Color3.fromRGB(255
,255,0)),ColorSequenceKeypoint.new(0.33,Color3.fromRGB(0,255,0)),ColorSequenceKeypoint.new(0.5,Color3.fromRGB(0,255,255)
),ColorSequenceKeypoint.new(0.67,Color3.fromRGB(0,0,255)),ColorSequenceKeypoint.new(0.83,Color3.fromRGB(255,0,255)),
ColorSequenceKeypoint.new(1,Color3.fromRGB(255,0,0))},41,52,Vector2.new(150,120),184,10,214,10,240,62,8,400 local C,D,E,
F,G,H,I,J={wide={height=190,previewPos=UDim2.new(1,-20,0,s+39),previewSize=UDim2.new(1,-(y+20),0,78),hexPos=UDim2.new(0,
y,0,s+90),hexSize=UDim2.new(1,-(y+20+z+A),0,30),alphaFieldPos=UDim2.new(1,-(20+z),0,s+90),alphaFieldSize=UDim2.new(0,z,0
,30)},narrow={height=296,previewPos=UDim2.new(1,-20,0,s+t.Y+40),previewSize=UDim2.new(1,-40,0,56),hexPos=UDim2.new(0,20,
0,s+t.Y+78),hexSize=UDim2.new(1,-(40+z+A),0,30),alphaFieldPos=UDim2.new(1,-(20+z),0,s+t.Y+78),alphaFieldSize=UDim2.new(0
,z,0,30)}},UDim2.new(1,-16,0,r/2),UDim2.fromOffset(40,22),TweenInfo.new(0.5,Enum.EasingStyle.Exponential,Enum.
EasingDirection.Out),TweenInfo.new(0.4,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),TweenInfo.new(0.3,Enum.
EasingStyle.Quint,Enum.EasingDirection.Out),TweenInfo.new(0.12,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),
TweenInfo.new(0.2,Enum.EasingStyle.Quint,Enum.EasingDirection.Out)local function K(L)return math.clamp(L,0,1)end
local function L(M)return math.clamp(math.round(M),0,255)end local M={black=Color3.fromRGB(0,0,0),white=Color3.fromRGB(
255,255,255),red=Color3.fromRGB(255,0,0),green=Color3.fromRGB(0,255,0),blue=Color3.fromRGB(0,0,255),yellow=Color3.
fromRGB(255,255,0),cyan=Color3.fromRGB(0,255,255),magenta=Color3.fromRGB(255,0,255),orange=Color3.fromRGB(255,165,0),
purple=Color3.fromRGB(128,0,128),pink=Color3.fromRGB(255,105,180),brown=Color3.fromRGB(139,69,19),gray=Color3.fromRGB(
128,128,128),grey=Color3.fromRGB(128,128,128)}local function N(O,P,Q)if P<=0 then return Color3.new(Q,Q,Q)end
local function R(S,T,U)U=U%1 if U<0.16666666666666666 then return S+(T-S)*6*U elseif U<0.5 then return T elseif U<
0.6666666666666666 then return S+(T-S)*(0.6666666666666666-U)*6 end return S end local S=if Q<0.5 then Q*(1+P)else Q+P-Q
*P local T=2*Q-S return Color3.new(R(T,S,O+0.3333333333333333),R(T,S,O),R(T,S,O-0.3333333333333333))end local function O
(P)local Q={}for R in P:gmatch'[%d%.]+'do table.insert(Q,tonumber(R))end return Q end local function P(Q)if typeof(Q)~=
'string'then return nil end local R=(Q:lower():match'^%s*(.-)%s*$')or''if R==''then return nil end if M[R]then return M[
R]end local S,T=R:match'^(%a+)',O(R)if(S=='hsv'or S=='hsb')and#T>=3 then local U,V,W=(T[1]%360)/360,if T[2]>1 then T[2]/
100 else T[2],if T[3]>1 then T[3]/100 else T[3]return Color3.fromHSV(U,K(V),K(W))end if S=='hsl'and#T>=3 then local U,V,
W=(T[1]%360)/360,if T[2]>1 then T[2]/100 else T[2],if T[3]>1 then T[3]/100 else T[3]return N(U,K(V),K(W))end if(S=='rgb'
or S=='rgba')and#T>=3 then return Color3.fromRGB(L(T[1]),L(T[2]),L(T[3]))end local U=R:match'^#?(%x%x%x%x%x%x)$'or R:
match'^#?(%x%x%x)$'or R:match'^0x(%x%x%x%x%x%x)$'if U then local V,W=pcall(Color3.fromHex,U)if V then return W end end
if#T>=3 and not S then if T[1]<=1 and T[2]<=1 and T[3]<=1 then return Color3.new(K(T[1]),K(T[2]),K(T[3]))end return
Color3.fromRGB(L(T[1]),L(T[2]),L(T[3]))end return nil end local function Q(R,S)if typeof(R)=='Color3'then return R end
if typeof(R)=='string'then return P(R)or S end return S end function f.new(R,S)S=if typeof(S)=='table'then S else{}local
T=setmetatable({tab=assert(R,'Missing argument #1 (Tab expected)'),window=R.window,name=S.name or S.Name or
'Color Picker',icon=S.icon or S.Icon,description=S.description or S.Description,forgetState=S.forgetState or S.
ForgetState or R.forgetState,callback=S.callback or S.Callback or function()end,_isOpen=false},f)T.value=Q(S.color or S.
Color or S.value or S.Value or S.default,Color3.fromRGB(255,255,255))T.hue,T.sat,T.val=T.value:ToHSV()local U=S.alpha or
S.Alpha T.alpha=if type(U)=='number'then K(U)else 1 T.flag=S.flag or S.Flag or(not T.forgetState and k.
deriveFlagFromName(T.name)or nil)T.window:_registerControl(T)T.main=T.window:Create('Frame',{Size=UDim2.new(1,-20,0,r),
BorderSizePixel=0,Name=T.name,BackgroundColor3=Color3.fromRGB(255,255,255),BackgroundTransparency=1,Parent=T.tab.tabPage
},{BackgroundTransparency='ElementTransparency'})T.stroke=T.window:StyleElementBody(T.main)T.hoverOverlay=T.window:
CreateHoverOverlay(T.main)T:_buildHeader()T:_buildPicker()T.window:ConnectFor(T,T.interact.MouseButton1Click,function()p
.click()if T._isOpen then T:_close()else T:_open()end end)T.window:ConnectFor(T,T.main.MouseEnter,function()if T._isOpen
or not T.window:_interactive()then return end local V=T.window.theme i.tweenService:Create(T.stroke,G,{Transparency=V.
ElementStrokeHoverTransparency,Color=V.ElementStrokeHover}):Play()i.tweenService:Create(T.title,G,{TextColor3=V.
ElementTextHoverColor}):Play()i.tweenService:Create(T.hoverOverlay,G,{BackgroundTransparency=0.97}):Play()end)T.window:
ConnectFor(T,T.main.MouseLeave,function()local V=T.window.theme i.tweenService:Create(T.stroke,G,{Transparency=V.
ElementStrokeTransparency,Color=V.ElementStroke}):Play()i.tweenService:Create(T.title,G,{TextColor3=V.ContentColor}):
Play()i.tweenService:Create(T.hoverOverlay,G,{BackgroundTransparency=1}):Play()end)if T.description then T.descriptor=d(
c.Parent.descriptor).new(T.tab,{description=T.description})end T:_applyPickerVisibility(false,false)T:
_setControlsVisible(false)T.window:ConnectFor(T,T.main:GetPropertyChangedSignal'AbsoluteSize',function()if T.window.
animating or(T.window.hidden and T.window.hasShownOnce)then return end T:_applyLayout()end)T:_applyLayout()T:_render
'instant'return T end function f._buildHeader(R)R.container=R.window:Create('Frame',{Size=UDim2.new(0,170,0,16),Position
=UDim2.new(0,20,0,r/2),AnchorPoint=Vector2.new(0,0.5),BackgroundTransparency=1,BorderSizePixel=0,ZIndex=5,Parent=R.main}
)R.window:Create('UIListLayout',{Padding=UDim.new(0,5),FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=
Enum.VerticalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent=R.container})if R.icon then R.iconLabel=R.
window:Create('ImageLabel',{Image=R.icon,Size=UDim2.fromOffset(16,16),BorderSizePixel=0,BackgroundTransparency=1,ZIndex=
5,ImageTransparency=1,Parent=R.container},{ImageColor3='ContentColor'})end R.title=R.window:Create('TextLabel',{Text=o.
t(R.name),Size=UDim2.fromOffset(150,16),AutomaticSize=Enum.AutomaticSize.X,BorderSizePixel=0,BackgroundTransparency=1,
TextSize=16,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=1,ZIndex=5,TextTransparency=1,Parent=R.container},{
TextColor3='ContentColor',FontFace='Font'})R.preview=R.window:Create('Frame',{AnchorPoint=Vector2.new(1,0.5),Position=D,
Size=E,BackgroundColor3=R.value,BorderSizePixel=0,ZIndex=3,BackgroundTransparency=1,Parent=R.main})R.window:Create(
'UICorner',{CornerRadius=UDim.new(0,0),Parent=R.preview})R.previewShadow=R.window:CreateGlow(R.preview,R.value,20,1)R.
invisibleGroup=R.window:Create('Frame',{Size=UDim2.fromScale(1,1),Position=UDim2.fromScale(0.5,0.5),AnchorPoint=Vector2.
new(0.5,0.5),BackgroundTransparency=1,BorderSizePixel=0,ZIndex=5,Parent=R.preview})R.window:Create('UIListLayout',{
FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.
HorizontalAlignment.Center,Padding=UDim.new(0,6),SortOrder=Enum.SortOrder.LayoutOrder,Parent=R.invisibleGroup})R.
invisibleIcon=R.window:Create('ImageLabel',{Image=n.icons.colorpicker,Size=UDim2.fromOffset(16,16),
BackgroundTransparency=1,BorderSizePixel=0,ZIndex=5,ImageTransparency=1,Parent=R.invisibleGroup},{ImageColor3=
'ContentColor'})R.invisibleText=R.window:Create('TextLabel',{Text=o.t'Invisible',Size=UDim2.fromOffset(0,16),
AutomaticSize=Enum.AutomaticSize.X,BackgroundTransparency=1,BorderSizePixel=0,TextSize=15,LayoutOrder=1,ZIndex=5,
TextTransparency=1,Parent=R.invisibleGroup},{TextColor3='ContentColor',FontFace='Font'})R.interact=R.window:Create(
'TextButton',{BackgroundTransparency=1,Size=UDim2.new(1,0,0,r),Position=UDim2.fromScale(0,0),BorderSizePixel=0,Text='',
TextTransparency=1,AutoButtonColor=false,ZIndex=10,Parent=R.main})end function f._buildMap(R)R.map=R.window:Create(
'Frame',{Position=UDim2.fromOffset(20,s),Size=UDim2.fromOffset(t.X,t.Y),BackgroundColor3=Color3.fromHSV(R.hue,1,1),
BorderSizePixel=0,ZIndex=2,BackgroundTransparency=1,Parent=R.main})R.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=R.map})R.mapStroke=R.window:Create('UIStroke',{Color=Color3.fromRGB(255,255,255),Transparency=1,Parent=R.map})R
.satOverlay=R.window:Create('Frame',{Size=UDim2.fromScale(1,1),BackgroundColor3=Color3.fromRGB(255,255,255),
BorderSizePixel=0,ZIndex=3,BackgroundTransparency=1,Parent=R.map})R.window:Create('UICorner',{CornerRadius=UDim.new(0,0)
,Parent=R.satOverlay})R.window:Create('UIGradient',{Transparency=NumberSequence.new{NumberSequenceKeypoint.new(0,0),
NumberSequenceKeypoint.new(1,1)},Parent=R.satOverlay})R.valOverlay=R.window:Create('Frame',{Size=UDim2.fromScale(1,1),
BackgroundColor3=Color3.fromRGB(0,0,0),BorderSizePixel=0,ZIndex=4,BackgroundTransparency=1,Parent=R.map})R.window:
Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=R.valOverlay})R.window:Create('UIGradient',{Rotation=90,
Transparency=NumberSequence.new{NumberSequenceKeypoint.new(0,1),NumberSequenceKeypoint.new(1,0)},Parent=R.valOverlay})
end function f._buildPicker(R)R:_buildMap()R.satCursor=R.window:Create('Frame',{AnchorPoint=Vector2.new(0.5,0.5),Size=
UDim2.fromOffset(12,12),BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=0,ZIndex=6,BackgroundTransparency=1
,Parent=R.map})R.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=R.satCursor})R.satCursorStroke=R.window:
Create('UIStroke',{Color=Color3.fromRGB(255,255,255),Thickness=2,Transparency=1,Parent=R.satCursor})R.mapInteract=R.
window:Create('TextButton',{BackgroundTransparency=1,Size=UDim2.fromScale(1,1),Text='',TextTransparency=1,
AutoButtonColor=false,ZIndex=7,Parent=R.map})R.hueBar=R.window:Create('Frame',{Position=UDim2.fromOffset(u,s),Size=UDim2
.fromOffset(v,t.Y),BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=0,ZIndex=2,BackgroundTransparency=1,
Parent=R.main})R.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=R.hueBar})R.window:Create('UIGradient',{
Color=q,Rotation=90,Parent=R.hueBar})R.hueHandle=R.window:Create('Frame',{AnchorPoint=Vector2.new(0.5,0.5),Position=
UDim2.new(0.5,0,0,0),Size=UDim2.fromOffset(v+8,8),BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=0,ZIndex=
4,BackgroundTransparency=1,Parent=R.hueBar})R.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=R.hueHandle})R
.hueHandleStroke=R.window:Create('UIStroke',{Color=Color3.fromRGB(255,255,255),Thickness=2,Transparency=1,Parent=R.
hueHandle})R.hueInteract=R.window:Create('TextButton',{BackgroundTransparency=1,Size=UDim2.new(1,16,1,8),Position=UDim2.
fromScale(0.5,0.5),AnchorPoint=Vector2.new(0.5,0.5),Text='',TextTransparency=1,AutoButtonColor=false,ZIndex=6,Parent=R.
hueBar})R.alphaBar=R.window:Create('Frame',{Position=UDim2.fromOffset(w,s),Size=UDim2.fromOffset(x,t.Y),BackgroundColor3
=R.value,BorderSizePixel=0,ZIndex=2,BackgroundTransparency=1,Parent=R.main})R.window:Create('UICorner',{CornerRadius=
UDim.new(1,0),Parent=R.alphaBar})R.alphaGradient=R.window:Create('UIGradient',{Rotation=90,Transparency=NumberSequence.
new{NumberSequenceKeypoint.new(0,0),NumberSequenceKeypoint.new(1,1)},Parent=R.alphaBar})R.alphaHandle=R.window:Create(
'Frame',{AnchorPoint=Vector2.new(0.5,0.5),Position=UDim2.new(0.5,0,0,0),Size=UDim2.fromOffset(x+8,8),BackgroundColor3=
Color3.fromRGB(255,255,255),BorderSizePixel=0,ZIndex=4,BackgroundTransparency=1,Parent=R.alphaBar})R.window:Create(
'UICorner',{CornerRadius=UDim.new(0,0),Parent=R.alphaHandle})R.alphaHandleStroke=R.window:Create('UIStroke',{Color=
Color3.fromRGB(255,255,255),Thickness=2,Transparency=1,Parent=R.alphaHandle})R.alphaInteract=R.window:Create(
'TextButton',{BackgroundTransparency=1,Size=UDim2.new(1,16,1,8),Position=UDim2.fromScale(0.5,0.5),AnchorPoint=Vector2.
new(0.5,0.5),Text='',TextTransparency=1,AutoButtonColor=false,ZIndex=6,Parent=R.alphaBar})R.hexBox=R.window:Create(
'Frame',{Position=UDim2.new(0,y,0,s+90),Size=UDim2.new(1,-(y+20),0,30),BackgroundColor3=Color3.fromRGB(255,255,255),
BorderSizePixel=0,ZIndex=2,BackgroundTransparency=1,Parent=R.main})R.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=R.hexBox})R.hexBoxStroke=R.window:Create('UIStroke',{Color=Color3.fromRGB(255,255,255),Transparency=1,Parent=R.
hexBox})R.hexInput=R.window:Create('TextBox',{Text='#'..R.value:ToHex():upper(),PlaceholderText=o.t'Smart Input',Size=
UDim2.new(1,-14,1,0),Position=UDim2.fromScale(0.5,0.5),AnchorPoint=Vector2.new(0.5,0.5),BackgroundTransparency=1,
BorderSizePixel=0,TextSize=15,TextXAlignment=Enum.TextXAlignment.Center,ClearTextOnFocus=false,ZIndex=3,TextTransparency
=1,Parent=R.hexBox},{TextColor3='ContentColor',FontFace='Font',PlaceholderColor3='PlaceholderColor'})R.alphaBox=R.window
:Create('Frame',{Position=UDim2.new(0,y,0,s+90),Size=UDim2.fromOffset(z,30),BackgroundColor3=Color3.fromRGB(255,255,255)
,BorderSizePixel=0,ZIndex=2,BackgroundTransparency=1,Parent=R.main})R.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=R.alphaBox})R.alphaBoxStroke=R.window:Create('UIStroke',{Color=Color3.fromRGB(255,255,255),Transparency=1,
Parent=R.alphaBox})R.alphaInput=R.window:Create('TextBox',{Text=tostring(math.round(R.alpha*100))..'%',PlaceholderText=
'100%',Size=UDim2.new(1,-10,1,0),Position=UDim2.fromScale(0.5,0.5),AnchorPoint=Vector2.new(0.5,0.5),
BackgroundTransparency=1,BorderSizePixel=0,TextSize=15,TextXAlignment=Enum.TextXAlignment.Center,ClearTextOnFocus=false,
ZIndex=3,TextTransparency=1,Parent=R.alphaBox},{TextColor3='ContentColor',FontFace='Font',PlaceholderColor3=
'PlaceholderColor'})for S,T in{sat=R.mapInteract,hue=R.hueInteract,alpha=R.alphaInteract}do R.window:ConnectFor(R,T.
InputBegan,function(U)if not R._isOpen or R._drag then return end if U.UserInputType==Enum.UserInputType.MouseButton1 or
U.UserInputType==Enum.UserInputType.Touch then R._drag=S R:_setHeld(S)j(R,U,f._pump,true)end end)end R.window:
ConnectFor(R,R.hexInput.FocusLost,function()local S=P(R.hexInput.Text)if S then R:Set(S)else R.hexInput.Text='#'..R.
value:ToHex():upper()end end)R.window:ConnectFor(R,R.alphaInput.FocusLost,function()local S=tonumber((R.alphaInput.Text:
gsub('[^%d%.]','')))if S then R:SetAlpha(K(S/100))else R.alphaInput.Text=tostring(math.round(R.alpha*100))..'%'end end)
end function f._endDrag(R)R._drag=nil R:_setHeld(nil)if R._dragConnection then R._dragConnection:Disconnect()R.
_dragConnection=nil end R.window:_siaUsed(R,'set')R.window:_persist(R)end function f._setHeld(R,S)local T,U,V=if S==
'sat'then UDim2.fromOffset(16,16)else UDim2.fromOffset(12,12),if S=='hue'then UDim2.fromOffset(v+12,10)else UDim2.
fromOffset(v+8,8),if S=='alpha'then UDim2.fromOffset(x+12,10)else UDim2.fromOffset(x+8,8)i.tweenService:Create(R.
satCursor,J,{Size=T}):Play()i.tweenService:Create(R.hueHandle,J,{Size=U}):Play()i.tweenService:Create(R.alphaHandle,J,{
Size=V}):Play()end function f._mouseLocation(R)local S,T=i.userInputService:GetMouseLocation(),R.window.screenGui if T
and T.IgnoreGuiInset then return S-i.guiService:GetGuiInset()end return S end function f._pump(R,S)local T,U,V,W=R.hue,R
.sat,R.val,R.alpha if R._drag=='sat'then local X=R.map.AbsoluteSize if X.X<=0 or X.Y<=0 then return end local Y=S or R:
_mouseLocation()R.sat=K((Y.X-R.map.AbsolutePosition.X)/X.X)R.val=1-K((Y.Y-R.map.AbsolutePosition.Y)/X.Y)elseif R._drag==
'hue'then local X=R.hueBar.AbsoluteSize.Y if X<=0 then return end local Y=S or R:_mouseLocation()R.hue=K((Y.Y-R.hueBar.
AbsolutePosition.Y)/X)elseif R._drag=='alpha'then local X=R.alphaBar.AbsoluteSize.Y if X<=0 then return end local Y=S or
R:_mouseLocation()R.alpha=1-K((Y.Y-R.alphaBar.AbsolutePosition.Y)/X)else return end if R.hue==T and R.sat==U and R.val==
V and R.alpha==W then return end R.value=Color3.fromHSV(R.hue,R.sat,R.val)R:_render'drag'h.changed(R)R:_fireCallback()
end function f._render(R,S)local T,U,V,W,X,Y=Color3.fromHSV(R.hue,1,1),UDim2.new(R.sat,0,1-R.val,0),UDim2.new(0.5,0,R.
hue,0),UDim2.new(0.5,0,1-R.alpha,0),1-R.alpha,1-0.4*R.alpha if S=='instant'then R.map.BackgroundColor3=T R.satCursor.
Position,R.satCursor.BackgroundColor3=U,R.value R.hueHandle.Position,R.hueHandle.BackgroundColor3=V,T R.alphaBar.
BackgroundColor3=R.value R.alphaHandle.Position,R.alphaHandle.BackgroundColor3=W,R.value R.preview.BackgroundColor3=R.
value R.previewShadow.Color=R.value if not R.window.hidden then R.preview.BackgroundTransparency=X R.previewShadow.
Transparency=Y end else local Z=if S=='drag'then I else H i.tweenService:Create(R.map,Z,{BackgroundColor3=T}):Play()i.
tweenService:Create(R.satCursor,Z,{Position=U,BackgroundColor3=R.value}):Play()i.tweenService:Create(R.hueHandle,Z,{
Position=V,BackgroundColor3=T}):Play()i.tweenService:Create(R.alphaHandle,Z,{Position=W,BackgroundColor3=R.value}):Play(
)i.tweenService:Create(R.alphaBar,H,{BackgroundColor3=R.value}):Play()local _,aa={BackgroundColor3=R.value},{Color=R.
value}if not R.window.hidden then _.BackgroundTransparency=X aa.Transparency=Y end i.tweenService:Create(R.preview,H,_):
Play()i.tweenService:Create(R.previewShadow,H,aa):Play()end if not R.hexInput:IsFocused()then R.hexInput.Text='#'..R.
value:ToHex():upper()end if not R.alphaInput:IsFocused()then R.alphaInput.Text=tostring(math.round(R.alpha*100))..'%'end
R:_renderInvisible(S~='instant')end function f._renderInvisible(aa,R)local S=0 if aa._isOpen and not aa.window.hidden
then S=K((0.12-aa.alpha)/0.12)end local T=1-S if R then i.tweenService:Create(aa.invisibleIcon,G,{ImageTransparency=T}):
Play()i.tweenService:Create(aa.invisibleText,G,{TextTransparency=T}):Play()else aa.invisibleIcon.ImageTransparency=T aa.
invisibleText.TextTransparency=T end end function f._fireCallback(aa)aa.window:_runGuarded(aa,aa.callback,aa.value,aa.
alpha)end function f._open(aa)if aa._isOpen then return end aa._isOpen=true aa:_setControlsVisible(true)if aa.
_outsideClickConn then aa.window:Disconnect(aa._outsideClickConn)end aa._outsideClickConn=aa.window:Connect(i.
userInputService.InputBegan,function(R)if R.UserInputType~=Enum.UserInputType.MouseButton1 and R.UserInputType~=Enum.
UserInputType.Touch then return end local S,T,U=R.Position,aa.main.AbsolutePosition,aa.main.AbsoluteSize if S.X<T.X or S
.X>T.X+U.X or S.Y<T.Y or S.Y>T.Y+U.Y then aa:_close()end end)i.tweenService:Create(aa.main,F,{Size=UDim2.new(1,-20,0,aa.
_openHeight)}):Play()i.tweenService:Create(aa.preview,F,{Position=aa._previewOpenPos,Size=aa._previewOpenSize}):Play()aa
:_applyPickerVisibility(true,true)aa:_renderInvisible(true)end function f._close(aa)if not aa._isOpen then return end aa
._isOpen=false if aa._outsideClickConn then aa.window:Disconnect(aa._outsideClickConn)aa._outsideClickConn=nil end if aa
._drag then aa:_endDrag()end if aa.hexInput:IsFocused()then aa.hexInput:ReleaseFocus()end if aa.alphaInput:IsFocused()
then aa.alphaInput:ReleaseFocus()end aa:_applyPickerVisibility(false,true)aa:_renderInvisible(true)i.tweenService:
Create(aa.preview,F,{Position=D,Size=E}):Play()i.tweenService:Create(aa.main,F,{Size=UDim2.new(1,-20,0,r)}):Play()task.
delay(G.Time,function()if not aa._isOpen then aa:_setControlsVisible(false)end end)end function f._applyPickerVisibility
(aa,R,S)local T={[aa.map]={BackgroundTransparency=if R then 0 else 1},[aa.satOverlay]={BackgroundTransparency=if R then
0 else 1},[aa.valOverlay]={BackgroundTransparency=if R then 0 else 1},[aa.mapStroke]={Transparency=if R then 0.9 else 1}
,[aa.satCursor]={BackgroundTransparency=if R then 0 else 1},[aa.satCursorStroke]={Transparency=if R then 0 else 1},[aa.
hueBar]={BackgroundTransparency=if R then 0 else 1},[aa.hueHandle]={BackgroundTransparency=if R then 0 else 1},[aa.
hueHandleStroke]={Transparency=if R then 0 else 1},[aa.alphaBar]={BackgroundTransparency=if R then 0 else 1},[aa.
alphaHandle]={BackgroundTransparency=if R then 0 else 1},[aa.alphaHandleStroke]={Transparency=if R then 0 else 1},[aa.
hexBox]={BackgroundTransparency=if R then 0.9 else 1},[aa.hexBoxStroke]={Transparency=if R then 0.85 else 1},[aa.
hexInput]={TextTransparency=if R then 0.4 else 1},[aa.alphaBox]={BackgroundTransparency=if R then 0.9 else 1},[aa.
alphaBoxStroke]={Transparency=if R then 0.85 else 1},[aa.alphaInput]={TextTransparency=if R then 0.4 else 1}}for U,V in
T do if S then i.tweenService:Create(U,G,V):Play()else for W,X in V do U[W]=X end end end end function f.
_setControlsVisible(aa,R)for S,T in{aa.map,aa.hueBar,aa.alphaBar,aa.hexBox,aa.alphaBox}do T.Visible=R end end function f
._applyLayout(aa)local R=aa.main.AbsoluteSize.X local S=if R>0 and R<B then'narrow'else'wide'if S==aa._layoutMode then
return end aa._layoutMode=S local T=C[S]aa._openHeight=T.height aa._previewOpenPos=T.previewPos aa._previewOpenSize=T.
previewSize aa.hexBox.Position=T.hexPos aa.hexBox.Size=T.hexSize aa.alphaBox.Position=T.alphaFieldPos aa.alphaBox.Size=T
.alphaFieldSize if aa._isOpen then i.tweenService:Create(aa.main,F,{Size=UDim2.new(1,-20,0,aa._openHeight)}):Play()i.
tweenService:Create(aa.preview,F,{Position=aa._previewOpenPos,Size=aa._previewOpenSize}):Play()end end function f.Set(aa
,R,S)aa.value=Q(R,aa.value)aa.hue,aa.sat,aa.val=aa.value:ToHSV()aa:_render(if aa._isOpen then'animate'else'instant')h.
changed(aa,S)if not S then aa:_fireCallback()aa.window:_persist(aa)end end function f.SetAlpha(aa,R,S)aa.alpha=K(if
type(R)=='number'then R else aa.alpha)aa:_render(if aa._isOpen then'animate'else'instant')h.changed(aa,S)if not S then
aa:_fireCallback()aa.window:_persist(aa)end end function f._serialize(aa)return aa.value:ToHex()..string.format('%02x',
math.clamp(math.round((aa.alpha or 1)*255),0,255))end function f._deserialize(aa,R)local S,T=(tostring(R))if#S>=8 then T
=(tonumber(S:sub(7,8),16)or 255)/255 S=S:sub(1,6)end local U,V=pcall(Color3.fromHex,S)if not U then return end if T then
aa:SetAlpha(T,true)end aa:Set(V)end function f._setShown(aa,R,S)local T=aa.window if R then T:_revealCommon(aa,S)T:
_reveal(aa.preview,{BackgroundTransparency=1-aa.alpha},S)T:_reveal(aa.previewShadow,{Transparency=1-0.4*aa.alpha},S)else
T:_hideCommon(aa,S)T:_reveal(aa.preview,{BackgroundTransparency=1},S)T:_reveal(aa.previewShadow,{Transparency=1},S)if aa
._isOpen then aa:_close()end end end l(f)m(f)return f end)()end,[7]=function()local aa,b,c=a(7)local d return(function(
...)local e={}e.__index=e e.__type='Console'local f=b.Parent.Parent.utility local g,h,i,j,k,l,m,n,o,p,q=c(f.moveable),c(
f.locale),120,48,24,17,12,12,1.25,200,Font.fromEnum(Enum.Font.Code)function e.new(r,s)s=if typeof(s)=='table'then s else
{}local t=setmetatable({tab=assert(r,'Missing argument #1 (Tab expected)'),window=r.window,name=s.name or s.Name,
description=s.description or s.Description,height=math.max(tonumber(s.height or s.Height)or i,j),follow=s.follow or s.
Follow or false,maxLines=math.max(tonumber(s.maxLines or s.MaxLines)or p,1),lines={},lineLabels={},head=1,nextOrder=1,
textDirty=true},e)t:_build()t:_setLines(s.text or s.Text or'')if t.description then t.descriptor=c(b.Parent.descriptor).
new(t.tab,{description=t.description})end return t end function e.Get(r):string if r.textDirty then r.text=table.concat(
r.lines,'\n')r.textDirty=false end return r.text end function e._setLines(r,s)s=if type(s)=='string'then s else
tostring(s)table.clear(r.lines)if s~=''then for t in string.gmatch(s..'\n','([^\n]*)\n')do table.insert(r.lines,t)end
end r:_trim()r:_flush()end function e._trim(r)local s=#r.lines-r.maxLines if s<=0 then return end table.move(r.lines,s+1
,#r.lines,1)for t=#r.lines,#r.lines-s+1,-1 do r.lines[t]=nil end end function e._makeLabel(r)return r.window:Create(
'TextLabel',{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,BackgroundTransparency=1,BorderSizePixel=0,
FontFace=q,TextSize=n,TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,TextWrapped=true,
LineHeight=o,RichText=false,TextTransparency=r._textTransparency or 1,Parent=r.scroll},{TextColor3='ContentColor'})end
local function r(s:string):string return if s==''then' 'else s end function e._flush(s)s.textDirty=true for t,u in s.
lines do local v=s.lineLabels[t]if not v then v=s:_makeLabel()s.lineLabels[t]=v end v.LayoutOrder=t v.Text=r(u)v.Visible
=true end for t=#s.lines+1,#s.lineLabels do s.lineLabels[t].Visible=false end s.head=1 s.nextOrder=#s.lines+1 s:_follow(
)end function e._pushLine(s,t:string)s.textDirty=true if#s.lines<s.maxLines then table.insert(s.lines,t)local u=#s.lines
local v=s.lineLabels[u]if not v then v=s:_makeLabel()s.lineLabels[u]=v end v.LayoutOrder=s.nextOrder v.Text=r(t)v.
Visible=true s.nextOrder+=1 return end table.move(s.lines,2,#s.lines,1)s.lines[#s.lines]=t local u=s.lineLabels[s.head]u
.LayoutOrder=s.nextOrder u.Text=r(t)u.Visible=true s.nextOrder+=1 s.head=(s.head%#s.lineLabels)+1 end function e._build(
s)local t=if s.name then k else 0 s.main=s.window:Create('Frame',{Size=UDim2.new(1,-20,0,s.height+t+l*2),BorderSizePixel
=0,Name=s.name or'Console',BackgroundColor3=Color3.fromRGB(255,255,255),BackgroundTransparency=1,Parent=s.tab.tabPage},{
BackgroundTransparency='ElementTransparency'})s.stroke=s.window:StyleElementBody(s.main)if s.name then s.container=s.
window:Create('Frame',{Size=UDim2.new(1,-l*2,0,16),Position=UDim2.new(0,l,0,l),BackgroundTransparency=1,BorderSizePixel=
0,Parent=s.main})s.title=s.window:Create('TextLabel',{ZIndex=5,Text=h.t(s.name),Size=UDim2.fromScale(1,1),BorderSizePixel=0,
BackgroundTransparency=1,TextSize=16,TextXAlignment=Enum.TextXAlignment.Left,TextTransparency=1,Parent=s.container},{
TextColor3='ContentColor',FontFace='Font'})end s.panel=s.window:Create('Frame',{AnchorPoint=Vector2.new(0.5,1),Position=
UDim2.new(0.5,0,1,-l),Size=UDim2.new(1,-l*2,0,s.height),BorderSizePixel=0,ClipsDescendants=true,BackgroundTransparency=1
,Parent=s.main},{BackgroundColor3='StatBackground'})s.window:Create('UICorner',{Parent=s.panel},{CornerRadius=
'ElementCornerRadius'})s.panelStroke=s.window:Create('UIStroke',{ApplyStrokeMode=Enum.ApplyStrokeMode.Border,
Transparency=1,Parent=s.panel},{Color='SurfaceStroke'})s.scroll=s.window:Create('ScrollingFrame',{Size=UDim2.new(1,-m*2,
1,-m*2),Position=UDim2.fromScale(0.5,0.5),AnchorPoint=Vector2.new(0.5,0.5),BackgroundTransparency=1,BorderSizePixel=0,
AutomaticCanvasSize=Enum.AutomaticSize.Y,CanvasSize=UDim2.new(0,0,0,0),ScrollBarThickness=0,ScrollingDirection=Enum.
ScrollingDirection.Y,Parent=s.panel})s.scrollLayout=s.window:Create('UIListLayout',{FillDirection=Enum.FillDirection.
Vertical,HorizontalAlignment=Enum.HorizontalAlignment.Left,VerticalAlignment=Enum.VerticalAlignment.Top,SortOrder=Enum.
SortOrder.LayoutOrder,Parent=s.scroll})s:_watchCanvas()end function e._pin(s)local t=s.scroll if not t or not t.Parent
then return end t.CanvasPosition=Vector2.new(0,t.AbsoluteCanvasSize.Y)end function e._follow(s)if not s.follow then
return end s:_pin()task.defer(function()s:_pin()end)end function e._watchCanvas(s)s.window:ConnectFor(s,s.scrollLayout:
GetPropertyChangedSignal'AbsoluteContentSize',function()if s.follow then s:_pin()end end)end function e.Set(s,t)s:
_setLines(t)end function e.Append(s,t)t=if type(t)=='string'then t else tostring(t)for u in string.gmatch(t..'\n',
'([^\n]*)\n')do s:_pushLine(u)end s:_follow()end function e.Clear(s)table.clear(s.lines)s:_flush()end function e.Copy(s)
:boolean local t=(getgenv and getgenv().setclipboard)or setclipboard if typeof(t)~='function'then return false end
return(pcall(t,s:Get()))end function e.SetHeight(s,t)s.height=math.max(tonumber(t)or i,j)local u=if s.name then k else 0
s.panel.Size=UDim2.new(1,-l*2,0,s.height)s.main.Size=UDim2.new(1,-20,0,s.height+u+l*2)end function e._setShown(s,t,u)
local v=s.window v:_reveal(s.main,{BackgroundTransparency=if t then v.theme.ElementTransparency or 0 else 1},u)local _cb=s.main:FindFirstChild('CardBlur',true)if _cb then v:_reveal(_cb,{BackgroundTransparency=if t then 0.60 else 1},u)end v:
_reveal(s.stroke,{Transparency=if t then v.theme.ElementStrokeTransparency else 1},u)v:_reveal(s.panel,{
BackgroundTransparency=if t then 0 else 1},u)v:_reveal(s.panelStroke,{Transparency=if t then 0.9 else 1},u)s.
_textTransparency=if t then 0.15 else 1 for w,x in s.lineLabels do v:_reveal(x,{TextTransparency=s._textTransparency},u)
end if s.title then v:_reveal(s.title,{TextTransparency=if t then 0 else 1},u)end if s.descriptor then v:_reveal(s.
descriptor.titleLabel,{TextTransparency=if t then 0.7 else 1},u)end end function e.Remove(s)if s.Destroy then s:Destroy(
)return end if s.descriptor then s.descriptor:Remove()end s.main:Destroy()end g(e)return e end)()end,[8]=function()local
aa,b,c=a(8)local d return(function(...)local e=b.Parent.Parent.utility local f,g,h=c(e.valueEvents),c(b.Parent.element),
{}h.__index=h h.__type='Custom'function h.new(i,j)assert(type(j.render)=='function','Custom.render is required')local k=
type(j.value)assert(k=='boolean'or k=='number'or k=='string','Expected a boolean, number or string')local l=
setmetatable({tab=i,window=i.window,name=j.name or'Custom',flag=j.flag,forgetState=j.forgetState or i.forgetState,value=
j.value,callback=j.callback,update=j.update,_customShown=not i.window.hidden},h)l.main=l.window:Create('Frame',{Name=l.
name,BackgroundTransparency=1,Size=UDim2.new(1,-20,0,j.height or 40),Visible=not l.window.hidden,Parent=i.tabPage})local
m,n=pcall(function()local m=j.render(l.main,l,l.window.theme)assert(m==nil or type(m)=='function',
'Expected a cleanup function or nil')l._cleanup=m l:_refreshTheme()end)if not m then g.teardown(l.window,{l})l.window:
DestroySubtree(l.main)error(n,2)end l.window:_registerControl(l)return l end function h.Connect(i,j,k)return i.window:
ConnectFor(i,j,function(...)if not i.locked and not i.tab.locked and not i._destroyed then k(...)end end)end function h.
_refreshTheme(i)if i.update then i.update(i.main,i.value,i.window.theme)end end function h.Set(i,j,k)if i._destroyed or
type(j)~=type(i.value)or j==i.value then return end i.value=j i:_refreshTheme()f.changed(i,k)if not k and i.callback
then i.window:_runGuarded(i,i.callback,j)end if not k then i.window:_persist(i)end end function h._setShown(i,j)i.
_customShown=j i.main.Visible=j and i._effectiveVisible~=false end c(e.lockable)(h)c(e.moveable)(h)return h end)()end,[9
]=function()local aa,b,c=a(9)local d return(function(...)local e={}e.__index=e e.__type='Descriptor'local f=c(b.Parent.
Parent.utility.locale)function e.new(g,h)h=if typeof(h)=='table'then h else{}local i=setmetatable({tab=assert(g,
'Missing argument #1 (Tab expected)'),window=g.window,description=h.description or h.Description or''},e)i.main=i.window
:Create('Frame',{AutomaticSize=Enum.AutomaticSize.Y,BackgroundTransparency=1,Size=UDim2.new(1,-30,0,0),Parent=i.tab.
tabPage})i.window:Create('UIListLayout',{SortOrder=Enum.SortOrder.LayoutOrder,Parent=i.main})i.titleLabel=i.window:
Create('TextLabel',{AutomaticSize=Enum.AutomaticSize.Y,BackgroundTransparency=1,RichText=true,Size=UDim2.new(1,-90,0,0),
Text=f.t(i.description),TextSize=12,TextWrapped=true,TextXAlignment=Enum.TextXAlignment.Left,TextTransparency=1,Parent=i
.main},{TextColor3='ContentColor',FontFace='Font'})i.window:Create('Frame',{BackgroundTransparency=1,BorderSizePixel=0,
LayoutOrder=1,Size=UDim2.fromOffset(0,15),Parent=i.main})return i end return e end)()end,[10]=function()local aa,b,c=a(
10)local d return(function(...)local e={}e.__index=e e.__type='Divider'local f,g,h,i,j,k,l,m,n=c(b.Parent.Parent.utility
.moveable),c(b.Parent.Parent.utility.locale),1,12,10,14,12,0.88,0.55 function e.new(o,p)p=if typeof(p)=='table'then p
else{}local q,r=p.spacing or p.Spacing,p.text or p.Text local s=setmetatable({tab=assert(o,
'Missing argument #1 (Tab expected)'),window=o.window,text=if r~=nil then tostring(r)else'',spacing=if type(q)=='number'
then math.max(q,0)else i,line=p.line~=false and p.Line~=false},e)s.main=s.window:Create('Frame',{Size=UDim2.new(1,-40,0,
0),BorderSizePixel=0,Name='Divider',BackgroundTransparency=1,Parent=s.tab.tabPage})s.window:Create('UIListLayout',{
FillDirection=Enum.FillDirection.Horizontal,Padding=UDim.new(0,j),SortOrder=Enum.SortOrder.LayoutOrder,VerticalAlignment
=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Center,Parent=s.main})if s.line then s.left=
s:_buildHalf(1)end if s.text~=''then s:_buildLabel()end s:_applyHeight()return s end function e._buildHalf(o,p)local q=o
.window:Create('Frame',{Size=UDim2.new(0,0,0,h),BorderSizePixel=0,LayoutOrder=p,BackgroundTransparency=1,Parent=o.main},
{BackgroundColor3='ContentColor'})o.window:Create('UIFlexItem',{FlexMode=Enum.UIFlexMode.Fill,Parent=q})return q end
function e._buildLabel(o)o.title=o.window:Create('TextLabel',{Text=g.t(o.text),Size=UDim2.fromOffset(0,k),AutomaticSize=
Enum.AutomaticSize.X,BorderSizePixel=0,BackgroundTransparency=1,TextSize=l,TextXAlignment=Enum.TextXAlignment.Center,
LayoutOrder=2,TextTransparency=1,Parent=o.main},{TextColor3='ContentColor',FontFace='Font'})if o.line then o.right=o:
_buildHalf(3)end end function e._applyHeight(o)local p=if o.text~=''then k elseif o.line then h else 0 o.main.Size=UDim2
.new(1,-40,0,o.spacing*2+p)end function e.Set(o,p)o.text=if p~=nil then tostring(p)else''if o.text~=''and not o.title
then o:_buildLabel()if not o.window.hidden then o:_setShown(true,true)end end if o.title then o.window:_bindLocale(o.
title,'Text',o.text)local q=o.text~=''o.title.Visible=q if o.right then o.right.Visible=q end end o:_applyHeight()end
function e._setShown(o,p,q)local r,s=o.window,if p then m else 1 r:_reveal(o.left,{BackgroundTransparency=s},q)r:
_reveal(o.right,{BackgroundTransparency=s},q)r:_reveal(o.title,{TextTransparency=if p then n else 1},q)end f(e)return e
end)()end,[11]=function()local aa,b,c=a(11)local d return(function(...)local e={}e.__index=e e.__type='Drag'local f=b.
Parent.Parent.utility local g,h=c(f.variables),c(f.constants)function e.new(i,j)j=if typeof(j)=='table'then j else{}
local k=setmetatable({window=assert(i,'Missing argument #1 (Window expected)')},e)k.drag=k.window:Create('Frame',{
BackgroundTransparency=1,Size=UDim2.fromOffset(150,20),AnchorPoint=Vector2.new(0.5,0.5),Position=UDim2.new(0.5,0,0.5,k.
window.size.Y.Offset/2+15),ZIndex=h.zIndex.drag,Visible=false,Parent=k.window.screenGui})k.dragCosmetic=k.window:Create(
'Frame',{BackgroundColor3=Color3.fromRGB(255,255,255),AnchorPoint=Vector2.new(0.5,0.5),Position=UDim2.fromScale(0.5,0.3)
,ZIndex=h.zIndex.drag,BackgroundTransparency=1,Size=UDim2.fromOffset(0,4),Parent=k.drag})k.window:Create('UICorner',{
CornerRadius=UDim.new(0,0),Parent=k.dragCosmetic})k.window:CreateGlow(k.dragCosmetic,Color3.fromRGB(255,255,255),10,0.5
)k.dragInteract=k.window:Create('TextButton',{BackgroundTransparency=1,Size=UDim2.fromScale(1,1),TextTransparency=1,
ZIndex=h.zIndex.drag,Parent=k.drag})local l,m,n,o=Vector2.zero,(k.window.screenGui)if m and m.IgnoreGuiInset then l=g.
guiService:GetGuiInset()end local function p()if n.UserInputType==Enum.UserInputType.Touch then local q=n.Position
return Vector2.new(q.X,q.Y)end return g.userInputService:GetMouseLocation()end local function q()local r=p()+o+l local s
,t=r.X,r.Y if k.window.settings and k.window.settings.keepOnScreen then local u,v,w=k.window.main.AbsoluteSize,k.window.
screenGui.AbsoluteSize,8 local x,y=u.X/2,u.Y/2 s=math.clamp(s,x+w,math.max(x+w,v.X-x-w))t=math.clamp(t,y+w,math.max(y+w,
v.Y-y-w))end local u,v=UDim2.fromOffset(s,t),UDim2.fromOffset(s,t+(k.window.main.Size.Y.Offset/2+15))return u,v end k.
window:Connect(k.drag.MouseEnter,function()if not n and not k.window.hidden then k.window:_transition(k.dragCosmetic,
TweenInfo.new(0.25,Enum.EasingStyle.Back,Enum.EasingDirection.Out),{BackgroundTransparency=0.5,Size=UDim2.new(0,120,0,4)
})end end)k.window:Connect(k.drag.MouseLeave,function()if not n and not k.window.hidden then k.window:_transition(k.
dragCosmetic,TweenInfo.new(0.25,Enum.EasingStyle.Back,Enum.EasingDirection.Out),{BackgroundTransparency=0.7,Size=UDim2.
new(0,100,0,4)})end end)local function r()if not n then return end if not k.window:_interactive()then n=nil return end k
.window:_transition(k.dragCosmetic,TweenInfo.new(0.35,Enum.EasingStyle.Back,Enum.EasingDirection.Out),{Size=UDim2.new(0,
100,0,4),BackgroundTransparency=0.7})local s,t,u=TweenInfo.new(0.3,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),q()n
=nil k.window:_transition(k.window.main,s,{Position=t})k.window:_transition(k.drag,s,{Position=u})end k.window:Connect(k
.dragInteract.InputBegan,function(s,t)if t or n then return end local u=s.UserInputType.Name if u=='MouseButton1'or u==
'Touch'then if not k.window:_interactive()then return end n=s if m and m.IgnoreGuiInset then l=g.guiService:GetGuiInset(
)end o=k.window.main.AbsolutePosition+k.window.main.AbsoluteSize*k.window.main.AnchorPoint-p()if not k.window.hidden
then k.window:_transition(k.dragCosmetic,TweenInfo.new(0.35,Enum.EasingStyle.Back,Enum.EasingDirection.Out),{Size=UDim2.
new(0,110,0,4),BackgroundTransparency=0})end end end)k.window:Connect(g.userInputService.InputEnded,function(s)if n and(
s==n or(n.UserInputType==Enum.UserInputType.MouseButton1 and s.UserInputType==Enum.UserInputType.MouseButton1))then r()
end end)k.window:Connect(g.userInputService.WindowFocusReleased,r)local s,t=1e-7,1e-60 k.window:Connect(g.runService.
RenderStepped,function(u)if not n then return end if n.UserInputState==Enum.UserInputState.Cancel or n.UserInputState==
Enum.UserInputState.End then r()return end if not k.window:_interactive()then r()return end local v,w=q()if k.window.
settings.reducedMotion then k.window.main.Position=v k.drag.Position=w return end k.window.main.Position=k.window.main.
Position:Lerp(v,1-s^u)k.drag.Position=k.drag.Position:Lerp(w,1-t^u)end)return k end return e end)()end,[12]=function()
local aa,b,c=a(12)local d return(function(...)local e={}e.__index=e e.__type='Dropdown'local f=b.Parent.Parent.utility
local g,h,i,j,k,l,m,n,o=c(f.valueEvents),c(f.variables),c(f.functions),c(f.image),c(f.constants),c(f.locale),c(f.
HapticEngine),c(f.windowSizing),c(f.lockable)local p,q,r,s,t,u,v,w,x,y,z,A,B,C,D=k.icons.chevron,k.icons.check,k.icons.
dot,k.icons.search,UDim.new(0,12),UDim.new(0,7),30,38,38,5,2,41,6,7,6 local E,F,G,H,I,J,K,L=C+D,4,32,22,TweenInfo.new(
0.2,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out)
,0.4,TweenInfo.new(0.35,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out)local function M(N)local O,P={},{}for Q,R
in N do if typeof(R)=='string'and not O[R]then O[R]=true table.insert(P,R)end end return P end local function N(O,P)if O
==nil then return{}end if typeof(O)=='string'then return{O}end if typeof(O)=='table'then local Q=M(O)if not P and#Q>1
then return{Q[1]}end return Q end return{}end local function O(P,Q)local R={}for S,T in P do if table.find(Q,T)then
table.insert(R,T)end end return R end local function P(Q,R)if#Q~=#R then return false end for S,T in Q do if not table.
find(R,T)then return false end end return true end function e.new(Q,R)R=if typeof(R)=='table'then R else{}local S,T=R.
options or R.Options or{},R.multiSelect or R.MultiSelect or R.MultipleOptions or false local U=setmetatable({tab=assert(
Q,'Missing argument #1 (Tab expected)'),window=Q.window,name=R.name or R.Name or'Dropdown',icon=R.icon or R.Icon,
description=R.description or R.Description,forgetState=R.forgetState or R.ForgetState or Q.forgetState,flag=R.flag or R.
Flag or(not(R.forgetState or R.ForgetState or Q.forgetState)and i.deriveFlagFromName(R.name or R.Name or'Dropdown')or
nil),callback=R.callback or R.Callback or function()end,options=M(S),multiSelect=T,placeholderText=l.resolve(R.
placeholder or R.Placeholder or'None'),value=N(R.value or R.Value or R.currentOption or R.CurrentOption,T),_isOpen=false
,_optionFrames={}},e)U._desiredValue=U.value U.value=O(U.value,U.options)U.window:_registerControl(U)U.main=U.window:
Create('Frame',{Size=UDim2.new(1,-20,0,41),BorderSizePixel=0,Name=U.name,BackgroundTransparency=1,Parent=U.tab.tabPage})
U.top=U.window:Create('Frame',{Size=UDim2.new(1,0,0,41),Position=UDim2.fromScale(0,0),BorderSizePixel=0,BackgroundColor3
=Color3.fromRGB(255,255,255),BackgroundTransparency=1,ZIndex=1,Parent=U.main},{BackgroundTransparency=
'ElementTransparency'})U.stroke=U.window:StyleElementBody(U.top)U.hoverOverlay=U.window:CreateHoverOverlay(U.top)U.
flashTarget=U.top U.container=U.window:Create('Frame',{BorderSizePixel=0,Parent=U.top,Size=UDim2.new(0,170,0,16),
Position=UDim2.new(0,20,0.5,0),AnchorPoint=Vector2.new(0,0.5),BackgroundTransparency=1,ZIndex=5})U.containerLayout=U.
window:Create('UIListLayout',{Padding=UDim.new(0,5),FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.
VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Left,Parent=U.container})if U.icon then U.
iconLabel=U.window:Create('ImageLabel',{Image=U.icon,Size=UDim2.fromOffset(16,16),BorderSizePixel=0,
BackgroundTransparency=1,ImageTransparency=1,ZIndex=5,Parent=U.container},{ImageColor3='ContentColor'})end U.title=U.
window:Create('TextLabel',{Text=l.t(U.name),Size=UDim2.fromOffset(150,16),BorderSizePixel=0,BackgroundTransparency=1,
TextSize=16,AutomaticSize=Enum.AutomaticSize.X,TextXAlignment=Enum.TextXAlignment.Left,TextWrapped=true,LayoutOrder=1,
TextTransparency=1,ZIndex=5,Parent=U.container},{TextColor3='ContentColor',FontFace='Font'})U.selectedLabel=U.window:
Create('TextLabel',{AnchorPoint=Vector2.new(1,0.5),Position=UDim2.new(1,-41,0.5,0),Size=UDim2.fromOffset(168,15),
BorderSizePixel=0,BackgroundTransparency=1,TextSize=15,TextXAlignment=Enum.TextXAlignment.Right,TextWrapped=true,
TextTransparency=1,ZIndex=5,Parent=U.top},{TextColor3='ContentColor',FontFace='Font'})U.chevron=U.window:Create(
'ImageLabel',{AnchorPoint=Vector2.new(1,0.5),Position=UDim2.new(1,-18,0.5,0),Size=UDim2.fromOffset(16,16),
BorderSizePixel=0,BackgroundTransparency=1,Image='rbxassetid://'..tostring(p),Rotation=180,ImageTransparency=1,ZIndex=5,
Parent=U.top},{ImageColor3='ContentColor'})U.interact=U.window:Create('TextButton',{BackgroundTransparency=1,Size=UDim2.
new(1,0,0,41),Position=UDim2.fromScale(0,0),BorderSizePixel=0,Text='',TextTransparency=1,ZIndex=10,AutoButtonColor=false
,Parent=U.main})U.panel=U.window:Create('Frame',{AnchorPoint=Vector2.new(1,1),Position=UDim2.new(1,0,1,0),Size=UDim2.
new(1,0,1,-(A+B)),BorderSizePixel=0,ClipsDescendants=true,BackgroundColor3=Color3.fromRGB(255,255,255),ZIndex=1,
BackgroundTransparency=1,Parent=U.main})U.panelStroke=U.window:StyleElementPanel(U.panel)U.window:Create('UIListLayout',
{Padding=UDim.new(0,5),FillDirection=Enum.FillDirection.Vertical,VerticalAlignment=Enum.VerticalAlignment.Top,
HorizontalAlignment=Enum.HorizontalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent=U.panel})U.window:
Create('UIPadding',{PaddingTop=UDim.new(0,C),PaddingBottom=UDim.new(0,D),Parent=U.panel})U:_buildSearch()U:
_buildActions()U.list=U.window:Create('ScrollingFrame',{Active=true,Size=UDim2.new(1,0,0,0),BorderSizePixel=0,
BackgroundTransparency=1,ClipsDescendants=true,AutomaticCanvasSize=Enum.AutomaticSize.Y,CanvasSize=UDim2.new(),
ScrollBarImageColor3=Color3.fromRGB(240,240,240),ScrollBarThickness=3,ScrollBarImageTransparency=1,ScrollingDirection=
Enum.ScrollingDirection.Y,LayoutOrder=3,ZIndex=1,Parent=U.panel})U.window:Create('UIFlexItem',{FlexMode=Enum.UIFlexMode.
Fill,Parent=U.list})U.window:ConnectFor(U,U.list:GetPropertyChangedSignal'CanvasPosition',function()U:_syncScrollHint()
end)U.window:ConnectFor(U,U.list:GetPropertyChangedSignal'AbsoluteCanvasSize',function()U:_syncScrollHint()end)U.window:
ConnectFor(U,U.list:GetPropertyChangedSignal'AbsoluteWindowSize',function()U:_syncScrollHint()end)U.listLayout=U.window:
Create('UIListLayout',{Padding=UDim.new(0,5),SortOrder=Enum.SortOrder.LayoutOrder,HorizontalAlignment=Enum.
HorizontalAlignment.Center,Parent=U.list})U.window:Create('UIPadding',{PaddingTop=UDim.new(0,z),PaddingBottom=UDim.new(0
,z),Parent=U.list})U.emptyLabel=U.window:Create('TextLabel',{Name='Empty',Size=UDim2.new(1,-12,0,x),
BackgroundTransparency=1,Text=l.t'No matches',TextSize=14,TextTransparency=0.55,Visible=false,LayoutOrder=1,Parent=U.
list},{TextColor3='ContentColor',FontFace='Font'})local function V(W)return table.find(U.value,W)~=nil end
local function W(X,Y)local Z=V(X.name)local _,ab,ac,ad=if U._isOpen then(Z and 0.9 or 0.95)else 1,if U._isOpen then(Z
and 0 or 0.3)else 1,if U._isOpen then(Z and 0 or 0.7)else 1,if U._isOpen then(Z and 0.85 or 0.93)else 1 j.assign(X.
checkIcon,'Image',if Z then q else r)if Y then local ae=TweenInfo.new(0.3,Enum.EasingStyle.Exponential,Enum.
EasingDirection.Out)h.tweenService:Create(X.frame,ae,{BackgroundTransparency=_}):Play()h.tweenService:Create(X.title,ae,
{TextTransparency=ab}):Play()h.tweenService:Create(X.checkIcon,ae,{ImageTransparency=ac}):Play()h.tweenService:Create(X.
stroke,ae,{Transparency=ad}):Play()else X.frame.BackgroundTransparency=_ X.title.TextTransparency=ab X.checkIcon.
ImageTransparency=ac X.stroke.Transparency=ad end end local function ab()if U.multiSelect then local ac=#U.value if ac==
0 then U.selectedLabel.Text=U.placeholderText elseif ac==1 then U.selectedLabel.Text=U.value[1]else U.selectedLabel.Text
=l.resolve'Various'end else U.selectedLabel.Text=U.value[1]or U.placeholderText end end U._renderOptionState=W U.
_updateSelectedLabel=ab local function ac(ad)local ae=U.window:Create('Frame',{Size=UDim2.new(1,-12,0,x),BorderSizePixel
=0,LayoutOrder=#U._optionFrames+1,BackgroundTransparency=1,Parent=U.list},{BackgroundColor3='DropdownHighlight'})local X
,Y,Z,_=U.window:Create('UICorner',{CornerRadius=u,Parent=ae}),U.window:Create('UIStroke',{Color=Color3.fromRGB(255,255,
255),Transparency=1,Parent=ae}),U.window:Create('TextButton',{BackgroundTransparency=1,Size=UDim2.fromScale(1,1),Text=''
,TextTransparency=1,ZIndex=50,Parent=ae}),U.window:Create('Frame',{AnchorPoint=Vector2.new(0,0.5),Position=UDim2.new(0,
14,0.5,0),Size=UDim2.fromOffset(170,16),BorderSizePixel=0,BackgroundTransparency=1,ZIndex=5,Parent=ae})U.window:Create(
'UIListLayout',{Padding=UDim.new(0,5),FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.
VerticalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent=_})local af,ag=U.window:Create('ImageLabel',{Image=
'rbxassetid://'..tostring(q),Size=UDim2.fromOffset(16,16),BorderSizePixel=0,BackgroundTransparency=1,ImageTransparency=1
,ZIndex=5,Parent=_},{ImageColor3='ContentColor'}),U.window:Create('TextLabel',{Text=ad,Size=UDim2.fromOffset(170,16),
BorderSizePixel=0,BackgroundTransparency=1,TextSize=16,TextXAlignment=Enum.TextXAlignment.Left,TextWrapped=true,
LayoutOrder=1,TextTransparency=1,ZIndex=5,Parent=_},{TextColor3='ContentColor',FontFace='Font'})local ah={name=ad,frame=
ae,interact=Z,title=ag,checkIcon=af,container=_,stroke=Y,corner=X,connections={}}table.insert(ah.connections,U.window:
ConnectFor(U,ae.MouseEnter,function()if not U._isOpen or not U.window:_interactive()then return end if V(ah.name)then
return end h.tweenService:Create(ae,TweenInfo.new(0.2,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{
BackgroundTransparency=0.9}):Play()h.tweenService:Create(ag,TweenInfo.new(0.2,Enum.EasingStyle.Quint,Enum.
EasingDirection.Out),{TextTransparency=0.15}):Play()end))table.insert(ah.connections,U.window:ConnectFor(U,ae.MouseLeave
,function()if not U._isOpen then return end if V(ah.name)then return end h.tweenService:Create(ae,TweenInfo.new(0.2,Enum
.EasingStyle.Quint,Enum.EasingDirection.Out),{BackgroundTransparency=0.95}):Play()h.tweenService:Create(ag,TweenInfo.
new(0.2,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{TextTransparency=0.3}):Play()end))table.insert(ah.connections,
U.window:ConnectFor(U,Z.MouseButton1Click,function()if not U._isOpen then return end m.click()local ai=V(ah.name)if not
U.multiSelect then if ai then U:_close()return end table.clear(U.value)table.insert(U.value,ah.name)else if ai then
local aj=table.find(U.value,ah.name)if aj then table.remove(U.value,aj)end else table.insert(U.value,ah.name)end end U.
_desiredValue=table.clone(U.value)for aj,ak in U._optionFrames do W(ak,true)end ab()local aj=table.find(U.options,ad)U.
window:_siaUsed(U,'pick',if aj and#U.options>1 then(aj-1)/(#U.options-1)else 0)g.changed(U)U.window:_runGuarded(U,U.
callback,U:_callbackValue())U.window:_persist(U)if not U.multiSelect then task.wait(0.1)U:_close()end end))return ah end
U._buildOption=ac U:_ensureRows()ab()U:_updateCorners()U.window:ConnectFor(U,U.interact.MouseButton1Click,function()m.
click()if U._isOpen then U:_close()else U:_open()end end)U.window:ConnectFor(U,U.main.MouseEnter,function()if U._isOpen
or not U.window:_interactive()then return end h.tweenService:Create(U.title,J,{TextColor3=U.window.theme.
ElementTextHoverColor}):Play()h.tweenService:Create(U.hoverOverlay,J,{BackgroundTransparency=0.97}):Play()h.tweenService
:Create(U.stroke,J,{Transparency=U.window.theme.ElementStrokeHoverTransparency,Color=U.window.theme.ElementStrokeHover})
:Play()end)U.window:ConnectFor(U,U.main.MouseLeave,function()h.tweenService:Create(U.title,J,{TextColor3=U.window.theme.
ContentColor}):Play()h.tweenService:Create(U.hoverOverlay,J,{BackgroundTransparency=1}):Play()h.tweenService:Create(U.
stroke,J,{Transparency=U.window.theme.ElementStrokeTransparency,Color=U.window.theme.ElementStroke}):Play()end)if U.
description then U.descriptor=c(b.Parent.descriptor).new(U.tab,{description=U.description})end return U end function e.
_callbackValue(ab)if ab.multiSelect then return table.clone(ab.value)end return ab.value[1]end function e._buildSearch(
ab)ab._searchOpen=false ab.searchbar=ab.window:Create('Frame',{Name='Search',Size=UDim2.new(1,-12,0,v),BorderSizePixel=0
,BackgroundColor3=Color3.fromRGB(255,255,255),BackgroundTransparency=1,LayoutOrder=1,ClipsDescendants=false,ZIndex=1,
Parent=ab.panel})ab.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=ab.searchbar})ab.searchStroke=ab.window
:Create('UIStroke',{Color=Color3.fromRGB(255,255,255),Transparency=1,Parent=ab.searchbar})ab.searchShadow=ab.window:
CreateGlow(ab.searchbar,Color3.fromRGB(255,255,255),20,1)ab.searchToggle=ab.window:Create('TextButton',{
BackgroundTransparency=1,Size=UDim2.fromScale(1,1),Text='',TextTransparency=1,ZIndex=51,Parent=ab.searchbar})ab.
searchInput=ab.window:Create('TextBox',{Text='',PlaceholderText=l.t'Search...',Size=UDim2.new(1,-58,0,16),Position=UDim2
.new(0,44,0.5,0),AnchorPoint=Vector2.new(0,0.5),BackgroundTransparency=1,TextSize=16,TextXAlignment=Enum.TextXAlignment.
Left,ClearTextOnFocus=false,TextEditable=false,Interactable=false,ZIndex=52,TextTransparency=1,Parent=ab.searchbar},{
TextColor3='ContentColor',FontFace='Font',PlaceholderColor3='PlaceholderColor'})ab.searchIcon=ab.window:Create(
'ImageButton',{Image='rbxassetid://'..tostring(s),Size=UDim2.fromOffset(20,20),Position=UDim2.new(0,24,0.5,0),
AnchorPoint=Vector2.new(0.5,0.5),BackgroundTransparency=1,ScaleType=Enum.ScaleType.Fit,AutoButtonColor=false,ZIndex=53,
ImageTransparency=1,Parent=ab.searchbar},{ImageColor3='ContentColor'})ab.window:ConnectFor(ab,ab.searchToggle.
MouseButton1Click,function()if not ab._searchOpen then ab:_expandSearch()end end)ab.window:ConnectFor(ab,ab.searchIcon.
MouseButton1Click,function()if ab._searchOpen then ab:_collapseSearch()else ab:_expandSearch()end end)ab.window:
ConnectFor(ab,ab.searchInput:GetPropertyChangedSignal'Text',function()ab:_applyFilter(ab.searchInput.Text)end)ab.window:
ConnectFor(ab,ab.searchInput.FocusLost,function()if ab.searchInput.Text==''then ab:_collapseSearch()end end)end function
e._expandSearch(ab)if ab._searchOpen then return end ab._searchOpen=true ab.searchInput.TextEditable=true ab.searchInput
.Interactable=true h.tweenService:Create(ab.searchbar,L,{Size=UDim2.new(1,-12,0,w),BackgroundTransparency=0.92}):Play()h
.tweenService:Create(ab.searchStroke,L,{Transparency=0.86}):Play()h.tweenService:Create(ab.searchShadow,L,{Transparency=
0.92}):Play()h.tweenService:Create(ab.searchInput,L,{TextTransparency=0.3}):Play()ab:_resizeToOptions()ab.searchInput:
CaptureFocus()end function e._collapseSearch(ab)if not ab._searchOpen then return end ab._searchOpen=false ab.
searchInput.TextEditable=false ab.searchInput.Interactable=false ab.searchInput:ReleaseFocus()ab.searchInput.Text=''h.
tweenService:Create(ab.searchbar,L,{Size=UDim2.new(1,-12,0,v),BackgroundTransparency=1}):Play()h.tweenService:Create(ab.
searchStroke,L,{Transparency=1}):Play()h.tweenService:Create(ab.searchShadow,L,{Transparency=1}):Play()h.tweenService:
Create(ab.searchInput,L,{TextTransparency=1}):Play()ab:_resizeToOptions()end local function ab(ac,ad)return ad==''or
string.find(string.lower(ac),ad,1,true)~=nil end function e._applyFilter(ac,ad)ad=string.lower(ad or'')ac._filter=ad if#
ac._optionFrames==0 and not ac._isOpen then ac.emptyLabel.Visible=ad~=''and#ac:_visibleOptions()==0 return end local ae=
0 for af,ag in ac._optionFrames do local ah=ab(ag.name,ad)ag.frame.Visible=ah if ah then ae+=1 end end ac.emptyLabel.
Visible=ae==0 and ad~=''ac:_updateCorners()ac:_resizeToOptions()ac:_syncScrollHint()end function e._syncScrollHint(ac)
local ad,ae,af=ac.list.AbsoluteCanvasSize,ac.list.AbsoluteWindowSize,ac.list.CanvasPosition if not ad or not ae or not
af then return end local ag=ac._isOpen and ae.Y>0 and ad.Y-(af.Y+ae.Y)>1 h.tweenService:Create(ac.list,I,{
ScrollBarImageTransparency=if ag then K else 1}):Play()end function e._visibleOptions(ac):{string}local ad={}for ae,af
in ac.options do if ab(af,ac._filter or'')then table.insert(ad,af)end end return ad end function e._buildActions(ac)if
not ac.multiSelect then return end ac.actions=ac.window:Create('Frame',{Name='Actions',Size=UDim2.new(1,-12,0,H),
BackgroundTransparency=1,LayoutOrder=2,Parent=ac.panel})ac.window:Create('UIListLayout',{Padding=UDim.new(0,12),
FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,SortOrder=Enum.SortOrder.
LayoutOrder,Parent=ac.actions})local function ad(ae:string,af:number,ag:()->())local ah=ac.window:Create('TextButton',{
AutomaticSize=Enum.AutomaticSize.X,Size=UDim2.fromOffset(0,H),BackgroundTransparency=1,Text=l.t(ae),TextSize=13,
TextTransparency=0.45,LayoutOrder=af,Parent=ac.actions},{TextColor3='ContentColor',FontFace='Font'})ac.window:
ConnectFor(ac,ah.MouseEnter,function()h.tweenService:Create(ah,I,{TextTransparency=0.15}):Play()end)ac.window:
ConnectFor(ac,ah.MouseLeave,function()h.tweenService:Create(ah,I,{TextTransparency=0.45}):Play()end)ac.window:
ConnectFor(ac,ah.MouseButton1Click,function()ag()ac:_afterBulkChange()end)return ah end ad('Select all',1,function()
local ae=ac:_visibleOptions()for af,ag in ae do if not table.find(ac.value,ag)then table.insert(ac.value,ag)end end end)
ad('Clear',2,function()local ae=ac:_visibleOptions()for af=#ac.value,1,-1 do if table.find(ae,ac.value[af])then table.
remove(ac.value,af)end end end)end function e._afterBulkChange(ac)ac._desiredValue=table.clone(ac.value)for ad,ae in ac.
_optionFrames do ac._renderOptionState(ae,true)end ac:_updateSelectedLabel()ac:_updateCorners()g.changed(ac)ac.window:
_runGuarded(ac,ac.callback,ac:_callbackValue())ac.window:_persist(ac)m.click()end function e._resizeToOptions(ac)if not
ac._isOpen then return end h.tweenService:Create(ac.main,L,{Size=UDim2.new(1,-20,0,ac:_openHeight())}):Play()end
function e._updateCorners(ac)local ad={}for ae,af in ac._optionFrames do if af.frame.Visible then table.insert(ad,af)end
end for ae,af in ad do af.corner.TopLeftRadius=UDim.new(0,0) af.corner.TopRightRadius=UDim.new(0,0) af.corner.BottomLeftRadius=UDim.new(0,0) af.corner.BottomRightRadius=UDim.new(0,0) end end local function ac(ad:number):
number return ad*x+math.max(0,ad-1)*y+z*2 end local function ad(ae:number):number return math.max(math.floor((ae-z*2+y)/
(x+y)),1)end function e._pageHeight(ae):number local af=ae.window.size return n.pageHeight(af and af.Y.Offset,ae.window.
layout.mode)end function e._openHeight(ae)local af=0 for ag,ah in ae._optionFrames do if ah.frame.Visible then af+=1 end
end local ag=if ae._searchOpen then w else v local ah,ai=A+B+E+ag+y+(if ae.actions then H+y else 0),ae:_pageHeight()
local aj=math.min(math.max(af,1),F,ad(ai-ah))return math.min(ah+ac(aj),ai)end function e._ensureRows(ae)if not ae.
_hasOpened and#ae.options>G then if#ae._optionFrames>0 then ae:_destroyOptionsFrom(1)end return end for af=#ae.
_optionFrames+1,#ae.options do table.insert(ae._optionFrames,ae._buildOption(ae.options[af]))end end function e._open(ae
)if ae._isOpen then return end ae._hasOpened=true if#ae._optionFrames<#ae.options then ae:_ensureRows()ae:_applyFilter(
ae._filter)end ae._isOpen=true if ae._outsideClickConn then ae.window:Disconnect(ae._outsideClickConn)end ae.
_outsideClickConn=ae.window:Connect(h.userInputService.InputBegan,function(af)if af.UserInputType~=Enum.UserInputType.
MouseButton1 and af.UserInputType~=Enum.UserInputType.Touch then return end local ag,ah,ai=af.Position,ae.main.
AbsolutePosition,ae.main.AbsoluteSize if ag.X<ah.X or ag.X>ah.X+ai.X or ag.Y<ah.Y or ag.Y>ah.Y+ai.Y then ae:_close()end
end)h.tweenService:Create(ae.main,TweenInfo.new(0.5,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),{Size=UDim2.
new(1,-20,0,ae:_openHeight())}):Play()h.tweenService:Create(ae.chevron,TweenInfo.new(0.7,Enum.EasingStyle.Exponential,
Enum.EasingDirection.Out),{Rotation=0}):Play()h.tweenService:Create(ae.panel,TweenInfo.new(0.4,Enum.EasingStyle.Quint,
Enum.EasingDirection.Out),{BackgroundTransparency=ae.window.theme.ElementTransparency or 0}):Play()h.tweenService:
Create(ae.panelStroke,TweenInfo.new(0.4,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{Transparency=ae.window.theme.
ElementStrokeTransparency}):Play()h.tweenService:Create(ae.searchIcon,TweenInfo.new(0.4,Enum.EasingStyle.Quint,Enum.
EasingDirection.Out),{ImageTransparency=0.5}):Play()for af,ag in ae._optionFrames do ae._renderOptionState(ag,true)end
ae:_syncScrollHint()ae:_bringIntoView()end function e._bringIntoView(ae)local af=ae.tab and ae.tab.tabPage if not af
then return end local ag,ah,ai,aj=af.AbsoluteWindowSize,af.CanvasPosition,af.AbsolutePosition,ae.main.AbsolutePosition
if not ag or not ah or not ai or not aj or ag.Y<=0 then return end local ak=aj.Y-ai.Y+ah.Y local Q=ak+ae:_openHeight()
local R=Q-(ah.Y+ag.Y)if R<=0 then return end local S=math.min(ah.Y+R+8,ak)h.tweenService:Create(af,TweenInfo.new(0.4,
Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{CanvasPosition=Vector2.new(ah.X,S)}):Play()end function e._close(ae)if
not ae._isOpen then return end ae._isOpen=false if ae._outsideClickConn then ae.window:Disconnect(ae._outsideClickConn)
ae._outsideClickConn=nil end ae:_collapseSearch()ae:_syncScrollHint()h.tweenService:Create(ae.chevron,TweenInfo.new(0.7,
Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),{Rotation=180}):Play()h.tweenService:Create(ae.panel,TweenInfo.
new(0.4,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{BackgroundTransparency=1}):Play()h.tweenService:Create(ae.
panelStroke,TweenInfo.new(0.4,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{Transparency=1}):Play()h.tweenService:
Create(ae.searchIcon,TweenInfo.new(0.4,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{ImageTransparency=1}):Play()for
af,ag in ae._optionFrames do ae._renderOptionState(ag,true)end h.tweenService:Create(ae.main,TweenInfo.new(0.5,Enum.
EasingStyle.Exponential,Enum.EasingDirection.Out),{Size=UDim2.new(1,-20,0,41)}):Play()end function e._destroyOption(ae,
af)if af.connections then for ag,ah in af.connections do local ai=table.find(ae.connections,ah)if ai then table.remove(
ae.connections,ai)end ae.window:Disconnect(ah)end af.connections=nil end ae.window:DestroySubtree(af.frame)end function
e._deriveSelection(ae)local af=ae.value ae.value=O(ae._desiredValue or ae.value,ae.options)return not P(ae.value,af)end
function e._reindexOptions(ae)for af,ag in ae._optionFrames do ag.frame.LayoutOrder=af end end function e._rebindOption(
ae,af,ag,ah)af.name=ag af.title.Text=ag af.frame.LayoutOrder=ah end function e._destroyOptionsFrom(ae,af)local ag,ah={},
{}for ai=#ae._optionFrames,af,-1 do local aj=ae._optionFrames[ai]table.insert(ag,aj.frame)if aj.connections then table.
move(aj.connections,1,#aj.connections,#ah+1,ah)aj.connections=nil end ae._optionFrames[ai]=nil end ae.window:
DisconnectMany(ae,ah)ae.window:DestroySubtrees(ag)end function e.Refresh(ae,af)ae.options=M(af or{})local ag,ah,ai=ae:
_deriveSelection(),#ae._optionFrames,#ae.options for aj=1,math.min(ah,ai)do ae:_rebindOption(ae._optionFrames[aj],ae.
options[aj],aj)end if ai<ah then ae:_destroyOptionsFrom(ai+1)else ae:_ensureRows()end for aj,ak in ae._optionFrames do
ae._renderOptionState(ak,false)end ae._updateSelectedLabel()ae:_applyFilter(if ae._searchOpen then ae.searchInput.Text
else ae._filter)if ag then g.changed(ae)ae.window:_runGuarded(ae,ae.callback,ae:_callbackValue())ae.window:_persist(ae)
end end function e.Add(ae,af)if typeof(af)~='string'or af==''then return end if table.find(ae.options,af)then return end
table.insert(ae.options,af)ae:_ensureRows()local ag=ae:_deriveSelection()if ae._isOpen then ae._renderOptionState(ae.
_optionFrames[#ae.options],true)end ae:_applyFilter(if ae._searchOpen then ae.searchInput.Text else ae._filter)if ag
then ae._updateSelectedLabel()g.changed(ae)ae.window:_runGuarded(ae,ae.callback,ae:_callbackValue())ae.window:_persist(
ae)end end function e.Remove(ae,af)local ag=table.find(ae.options,af)if not ag then return end table.remove(ae.options,
ag)for ah,ai in ae._optionFrames do if ai.name==af then ae:_destroyOption(ai)table.remove(ae._optionFrames,ah)ae:
_reindexOptions()break end end if ae._desiredValue then local ah=table.find(ae._desiredValue,af)if ah then table.remove(
ae._desiredValue,ah)end end local ah=table.find(ae.value,af)if ah then table.remove(ae.value,ah)ae._updateSelectedLabel(
)g.changed(ae)ae.window:_runGuarded(ae,ae.callback,ae:_callbackValue())ae.window:_persist(ae)end ae:_applyFilter(if ae.
_searchOpen then ae.searchInput.Text else ae._filter)end function e.Set(ae,af,ag)local ah=N(af,ae.multiSelect)ae.
_desiredValue=ah ae.value=O(ah,ae.options)for ai,aj in ae._optionFrames do ae._renderOptionState(aj,true)end ae.
_updateSelectedLabel()g.changed(ae,ag)if not ag then ae.window:_runGuarded(ae,ae.callback,ae:_callbackValue())ae.window:
_persist(ae)end end function e._serialize(ae)return table.clone(ae._desiredValue)end function e._setShown(ae,af,ag)local
ah=ae.window ah:_reveal(ae.stroke,{Transparency=if af then ah.theme.ElementStrokeTransparency else 1},ag)ah:_reveal(ae.
title,{TextTransparency=if af then 0 else 1},ag)ah:_reveal(ae.top,{BackgroundTransparency=if af then(ah.theme.
ElementTransparency or 0)else 1},ag)local _cb=ae.top:FindFirstChild('CardBlur',true)if _cb then ah:_reveal(_cb,{BackgroundTransparency=if af then 0.60 else 1},ag)end if ae.iconLabel then ah:_reveal(ae.iconLabel,{ImageTransparency=if af then 0 else 1}
,ag)end if ae.descriptor then ah:_reveal(ae.descriptor.titleLabel,{TextTransparency=if af then 0.7 else 1},ag)end ah:
_reveal(ae.selectedLabel,{TextTransparency=if af then 0.5 else 1},ag)ah:_reveal(ae.chevron,{ImageTransparency=if af then
0.5 else 1},ag)if not af and ae._isOpen then ae:_close()end end function e.MoveTo(ae,af)ae.tab:_moveElement(ae,af)end
function e.MoveToTop(ae)ae.tab:_moveElement(ae,1)end function e.MoveToBottom(ae)ae.tab:_moveElement(ae,#ae.tab.elements)
end function e.MoveUp(ae)local af=table.find(ae.tab.elements,ae)if af then ae.tab:_moveElement(ae,af-1)end end function
e.MoveDown(ae)local af=table.find(ae.tab.elements,ae)if af then ae.tab:_moveElement(ae,af+1)end end o(e)return e end)()
end,[13]=function()local aa,ab,ac=a(13)local ad return(function(...)local ae=ab.Parent.Parent.utility local af,ag,ah,ai,
aj,ak=ac(ae.valueEvents),ac(ae.image),ac(ae.ordering),ac(ab.Parent.search),ac(ab.Parent.descriptor),{}local function b(c
)if c._folding then c._folding:_finishFold()end end local function c(d,e)d._folded=e local f=not e and d._visible~=false
and d._conditionVisible~=false d._effectiveVisible=f d.main.Visible=f and d._customShown~=false if d.descriptor then d.
descriptor.main.Visible=f end end function ak.refreshVisibility(d)b(d)local e=false for f,g in d.elements do if g.__type
=='Section'then c(g,false)e=g.collapsed==true else c(g,e)end end d._foldedTail=e ai.refresh(d.window)end local function
d(e,f)b(e.tab)e._visible=f c(e,e._folded)ai.refresh(e.window)end local function e(f,g)f._enabled=g f.window:
_setElementLocked(f,f._manualLock or g==false or f._conditionEnabled==false,f._lockReason)end local function f(g,h,i)if
h==nil then return end local j=h.source or h local function k()local l=j.value if j.__type=='Dropdown'then l=if j.
multiSelect then table.clone(l)else l[1]end if h.test then local m,n=pcall(h.test,l)l=m and n end g[i]=not not l if i==
'_conditionEnabled'then e(g,g._enabled)else d(g,g._visible)end end g._dependencies=g._dependencies or{}table.insert(g.
_dependencies,af.observe(j,k))k()end local function g(h)if h.tab.compact and h._minWidth then h.tab:_wrapChild(h)end end
local function h(i,j)if i.SetTitle then i:SetTitle(j)else i.name=j if i.title then i.window:_bindLocale(i.title,'Text',j
)end end g(i)ai.refresh(i.window)end local function i(j,k)j.icon=k if not j.title then return end if not j.iconLabel and
k then j.iconLabel=j.window:Create('ImageLabel',{BackgroundTransparency=1,Size=UDim2.fromOffset(16,16),LayoutOrder=j.
title.LayoutOrder-1,ImageTransparency=if j.window.hidden then 1 elseif j.__type=='Section'then 0.65 else 0,Parent=j.
title.Parent},{ImageColor3='ContentColor'})end if j.iconLabel then j.iconLabel.Visible=k~=nil ag.assign(j.iconLabel,
'Image',k or'')end if j.__type=='Text'then j.title.Size=UDim2.new(1,if k then-22 else 0,0,0)j:_applyPresence()end g(j)
end local function j(k,l)b(k.tab)k.description=l local m=k.window ai.refresh(m)if k.tab.compact or k.minimal then return
end if not l or l==''then if k.descriptor then m:DestroySubtree(k.descriptor.main)k.descriptor=nil end return end if not
k.descriptor then k.descriptor=aj.new(k.tab,{description=l})k.descriptor.main.Parent=k.main.Parent k.descriptor.main.
LayoutOrder=k.main.LayoutOrder+1 k.descriptor.main.Visible=k.main.Visible k.descriptor.titleLabel.TextTransparency=if m.
hidden then 1 else 0.7 end k.descriptor.description=l if k.locked then m:_setElementLocked(k,true,k._lockReason or
'This element is locked.')else m:_bindLocale(k.descriptor.titleLabel,'Text',l)end end function ak.teardown(k,l)for m,n
in l do if n._destroyed then continue end if n._fold then n:_finishFold()end n._destroyed=true if n.__type=='Group'then
ak.teardown(k,n.elements)table.clear(n.elements)else k:_unregisterControl(n)end if n._stopSweep then n:_stopSweep()end
if n._cleanup then local o,p=pcall(n._cleanup)if not o then warn(p)end n._cleanup=nil end for o,p in n._dependencies or{
}do p:Disconnect()end af.detach(n)n._holdPress=nil if n.connections then for o,p in n.connections do k:Disconnect(p)end
n.connections=nil end if n._dragConnection then n._dragConnection:Disconnect()n._dragConnection=nil end if k.
_recordingKeybind==n then k._recordingKeybind=nil end if n._outsideClickConn then k:Disconnect(n._outsideClickConn)n.
_outsideClickConn=nil end end end local function k(l)if l._destroyed then return end local m,n=l.tab,l.window local o=
table.find(m.elements,l)if not o then return end if n._searching then ai.close(n)end b(m)table.remove(m.elements,o)ak.
teardown(n,{l})if l.descriptor then n:DestroySubtree(l.descriptor.main)end n:DestroySubtree(l.main)for p=o,#m.elements
do ah(m.elements[p],p*10)end if m._reflowRow then m:_reflowRow()end m:_refreshVisibility()end function ak.attach(l,m)b(l
.tab)m=if type(m)=='table'then m else{}l.aliases=m.aliases or m.Aliases l.Destroy=k l.SetVisible=d if l.title or l.
__type=='Slider'then l.SetName=h l.SetIcon=i end if l.Lock or l.__type=='Statistic'or l.__type=='Progress'or l.__type==
'Console'then l.SetDescription=j end af.attach(l)local n=l.tab if l.__type=='Section'then n._foldedTail=l.collapsed==
true end if n._foldedTail and l.__type~='Section'then c(l,true)end f(l,m.visibleWhen,'_conditionVisible')if l.Lock then
l.SetEnabled=e local o=m.locked or m.Locked if o then l:Lock(if type(o)=='string'then o else nil)end f(l,m.enabledWhen,
'_conditionEnabled')end end return ak end)()end,[14]=function()local aa,ab,ac=a(14)local ad return(function(...)local ae
={}ae.__index=ae ae.__type='Group'local af,ag,ah,ai=ac(ab.Parent.Parent.utility.moveable),ac(ab.Parent.Parent.utility.
log),ac(ab.Parent.Parent.utility.ordering),ac(ab.Parent.element)ae._refreshVisibility=ai.refreshVisibility local aj,ak=8
,{button=true,toggle=true,stat=true,slider=true}function ae.new(b,c)c=if typeof(c)=='table'then c else{}local d=string.
lower(c.direction or c.Direction or'row')local e=d=='column'or d=='vertical'local f=not e local g=if f then Enum.
FillDirection.Horizontal else Enum.FillDirection.Vertical local h,i=setmetatable({tab=assert(b,
'Missing argument #1 (Tab expected)'),window=b.window,direction=g,compact=f,forgetState=b.forgetState,elements={}},ae),b
.direction==Enum.FillDirection.Horizontal h.main=h.window:Create('Frame',{Name='Group',BackgroundTransparency=1,
BorderSizePixel=0,AutomaticSize=Enum.AutomaticSize.Y,Size=if f then UDim2.new(1,-20,0,0)else UDim2.new(1,0,0,0),Parent=h
.tab.tabPage})if i then h.main.Size=UDim2.new(0,0,0,0)h.window:Create('UIFlexItem',{FlexMode=Enum.UIFlexMode.Fill,Parent
=h.main})end h.tabPage=h.main h.layout=h.window:Create('UIListLayout',{FillDirection=g,SortOrder=Enum.SortOrder.
LayoutOrder,Padding=UDim.new(0,aj),VerticalAlignment=if f then Enum.VerticalAlignment.Center else Enum.VerticalAlignment
.Top,HorizontalAlignment=if f then Enum.HorizontalAlignment.Left else Enum.HorizontalAlignment.Center,Parent=h.main})
return h end function ae._add(b,c,d)if b.compact and not ak[c]then ag.warn(`0xKun1 UI: a row only holds compact elements (button/toggle/stat/slider), ignoring '{
c}'. Use a column for it.`)return nil end local e=ac(ab.Parent[c]).new(b,d)table.insert(b.elements,e)ah(e,#b.elements*10
)ai.attach(e,d)b.window:_restoreLate(e)if b.compact then b:_wrapChild(e)end b:_reflowRow()if not b.window.hidden then e:
_setShown(true,true)end return e end function ae._reflowRow(b)if b.direction~=Enum.FillDirection.Horizontal then return
end local c=#b.elements>0 for d,e in b.elements do if e.__type~='Group'then c=false break end end b.layout.Padding=if c
then UDim.new(0,-10)else UDim.new(0,aj)end function ae._wrapChild(b,c)b.layout.Wraps=true b.layout.HorizontalFlex=Enum.
UIFlexAlignment.Fill c._widthManaged=true local d=if c._minWidth then c:_minWidth()else 0 if d>0 then c.main.
AutomaticSize=Enum.AutomaticSize.None c.main.Size=UDim2.new(0,d,c.main.Size.Y.Scale,c.main.Size.Y.Offset)end end
function ae.CreateButton(b,c)return b:_add('button',c)end function ae.CreateToggle(b,c)return b:_add('toggle',c)end
function ae.CreateSwitch(b,c)return b:_add('toggle',c)end function ae.CreateStat(b,c)return b:_add('stat',c)end function
ae.CreateSlider(b,c)return b:_add('slider',c)end function ae.CreateDropdown(b,c)return b:_add('dropdown',c)end function
ae.CreateSection(b,c)return b:_add('section',c)end function ae.CreateText(b,c)return b:_add('text',c)end function ae.
CreateDivider(b,c)return b:_add('divider',c)end function ae._addGroup(b,c)c=if typeof(c)=='table'then table.clone(c)else
{}if b.direction==Enum.FillDirection.Horizontal then b.layout.VerticalAlignment=Enum.VerticalAlignment.Top if b.tab.
direction~=Enum.FillDirection.Horizontal then b.main.Size=UDim2.new(1,0,0,0)end end local d=ae.new(b,c)table.insert(b.
elements,d)ai.attach(d,c)d.main.LayoutOrder=#b.elements*10 b:_reflowRow()return d end function ae.CreateGroup(b,c)return
b:_addGroup(c)end function ae._moveElement(b,c,d)local e=table.find(b.elements,c)if not e then return end table.remove(b
.elements,e)d=math.clamp(d,1,#b.elements+1)table.insert(b.elements,d,c)for f,g in b.elements do ah(g,f*10)end b:
_refreshVisibility()end function ae._setShown(b,c,d)for e,f in b.elements do f:_setShown(c,d)end end function ae.
_refreshTheme(b)for c,d in b.elements do if d._refreshTheme then d:_refreshTheme()end end end af(ae)return ae end)()end,
[15]=function()local aa,ab,ac=a(15)local ad return(function(...)local ae={}ae.__index=ae ae.__type='Input'local af=ab.
Parent.Parent.utility local ag,ah,ai,aj,ak,b,c,d=ac(af.variables),ac(af.valueEvents),ac(af.functions),ac(af.moveable),
ac(af.lockable),ac(af.locale),ac(af.constants),ac(af.HapticEngine)local e,f=c.pillResizeInfo,TweenInfo.new(0.15,Enum.
EasingStyle.Quint,Enum.EasingDirection.Out)local function g(h)local i,j=h:match'^([%d%.%-]+)%^([%d%.%-]+)$'if i and j
then local k,l=tonumber(i),tonumber(j)if k and l then return k^l end end return tonumber(h)end function ae.new(h,i)i=if
typeof(i)=='table'then i else{}local j=setmetatable({tab=assert(h,'Missing argument #1 (Tab expected)'),window=h.window,
name=i.name or i.Name or'Input',icon=i.icon or i.Icon,description=i.description or i.Description,forgetState=i.
forgetState or i.ForgetState or h.forgetState,placeholder=i.placeholder or i.Placeholder or'',numeric=i.numeric or i.
Numeric or false,min=i.min or i.Min,max=i.max or i.Max,maxLength=i.maxLength or i.MaxLength,pattern=i.pattern or i.
Pattern,validate=i.validate or i.Validate,clearOnFocus=i.clearOnFocus or i.ClearOnFocus or false,callback=i.callback or
i.Callback or function()end},ae)j.value=tostring(i.value or i.Value or i.currentValue or i.CurrentValue or'')if j.min or
j.max then j.numeric=true end j.flag=i.flag or i.Flag or(not j.forgetState and ai.deriveFlagFromName(j.name)or nil)j.
window:_registerControl(j)j.main=j.window:Create('Frame',{Size=UDim2.new(1,-20,0,41),BorderSizePixel=0,Name=j.name,
BackgroundColor3=Color3.fromRGB(255,255,255),BackgroundTransparency=1,Parent=j.tab.tabPage},{BackgroundTransparency=
'ElementTransparency'})j.stroke=j.window:StyleElementBody(j.main)j.hoverOverlay=j.window:CreateHoverOverlay(j.main)j.
container=j.window:Create('Frame',{Size=UDim2.new(0,170,0,16),Position=UDim2.new(0,20,0.5,0),AnchorPoint=Vector2.new(0,
0.5),BackgroundTransparency=1,BorderSizePixel=0,ZIndex=5,Parent=j.main})j.window:Create('UIListLayout',{Padding=UDim.
new(0,5),FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,Parent=j.container}
)if j.icon then j.iconLabel=j.window:Create('ImageLabel',{Image=j.icon,Size=UDim2.fromOffset(16,16),BorderSizePixel=0,
BackgroundTransparency=1,ZIndex=5,ImageTransparency=1,Parent=j.container},{ImageColor3='ContentColor'})end j.title=j.
window:Create('TextLabel',{Text=b.t(j.name),Size=UDim2.fromOffset(150,16),AutomaticSize=Enum.AutomaticSize.X,
BorderSizePixel=0,BackgroundTransparency=1,TextSize=16,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=1,ZIndex=5,
TextTransparency=1,Parent=j.container},{TextColor3='ContentColor',FontFace='Font'})j.box=j.window:Create('Frame',{
AnchorPoint=Vector2.new(1,0.5),Position=UDim2.new(1,-7,0,20),Size=UDim2.fromOffset(85,30),BorderSizePixel=0,
BackgroundTransparency=1,Parent=j.main},{BackgroundColor3='FieldBackground'})j.window:Create('UICorner',{CornerRadius=
UDim.new(1,0),Parent=j.box})j.boxStroke=j.window:Create('UIStroke',{Transparency=1,Parent=j.box},{Color='SurfaceStroke'}
)j.glow=j.window:CreateGlow(j.box,'FieldGlow',20,1)j._glowIdle=1 j.input=j.window:Create('TextBox',{Text=j.value,
PlaceholderText=b.t(j.placeholder),Size=UDim2.new(1,-15,0,15),Position=UDim2.new(0.5,0,0.5,0),AnchorPoint=Vector2.new(
0.5,0.5),BackgroundTransparency=1,BorderSizePixel=0,TextSize=15,TextXAlignment=Enum.TextXAlignment.Center,TextTruncate=
Enum.TextTruncate.AtEnd,ClearTextOnFocus=j.clearOnFocus,TextTransparency=1,Parent=j.box},{TextColor3='ContentColor',
FontFace='Font',PlaceholderColor3='PlaceholderColor'})j.window:ConnectFor(j,j.input:GetPropertyChangedSignal'Text',
function()if j.numeric then local k=(j.input.Text:gsub('[^%d%.%-eE%^]',''))if k~=j.input.Text then j.input.Text=k return
end end j:_sizeBox(true)end)j.window:ConnectFor(j,j.input.Focused,function()j:_showError(nil)ag.tweenService:Create(j.
input,f,{TextTransparency=0}):Play()end)j.window:ConnectFor(j,j.input.FocusLost,function()ag.tweenService:Create(j.input
,f,{TextTransparency=0.6}):Play()if j.clearOnFocus and j.input.Text==''and j.value~=''then j.input.Text=j.value return
end if j.input.Text==j.value then return end j.window:_siaUsed(j,'submit')j:_commit(j.input.Text)end)j.window:
_wireElementHover(j)if j.description then j.descriptor=ac(ab.Parent.descriptor).new(j.tab,{description=j.description})
end j:_sizeBox(false)return j end function ae._sizeBox(h,i)local j=h.input.Text~=''and h.input.Text or h.placeholder
local k=math.clamp(ai.textWidth(h.window.theme.Font,15,j)+30,70,220)if i then ag.tweenService:Create(h.box,e,{Size=UDim2
.fromOffset(k,30)}):Play()else h.box.Size=UDim2.fromOffset(k,30)end end function ae._sizeError(h)local i=if h.errorLabel
.Visible then 48+math.max(14,h.errorLabel.AbsoluteSize.Y)else 41 h.main.Size=UDim2.new(1,-20,0,i)h.container.Position=
UDim2.fromOffset(20,20.5)end function ae._showError(h,i)if not i then if h.errorLabel then h.errorLabel.Visible=false h:
_sizeError()end return end if not h.errorLabel then h.errorLabel=h.window:Create('TextLabel',{AutomaticSize=Enum.
AutomaticSize.Y,BackgroundTransparency=1,Position=UDim2.fromOffset(20,40),Size=UDim2.new(1,-40,0,0),Text='',TextSize=12,
TextWrapped=true,TextXAlignment=Enum.TextXAlignment.Left,ZIndex=5,Parent=h.main},{TextColor3='ErrorColor',FontFace=
'Font'})h.window:ConnectFor(h,h.errorLabel:GetPropertyChangedSignal'AbsoluteSize',function()h:_sizeError()end)end h.
errorLabel.Text=i h.errorLabel.Visible=true h:_sizeError()end function ae._validate(h,i)if h.numeric then local j=g(i)if
not j or j~=j or math.abs(j)==math.huge then return nil,'Enter a number.'end if h.min and j<h.min then return nil,
'Minimum value is '..h.min..'.'end if h.max and j>h.max then return nil,'Maximum value is '..h.max..'.'end i=tostring(j)
end if h.maxLength then local j=utf8.len(i)if not j or j>h.maxLength then return nil,'Maximum length is '..h.maxLength..
(h.maxLength==1 and' character.'or' characters.')end end if h.pattern then local j,k=pcall(string.find,i,h.pattern)if
not j or not k then return nil,'Invalid format.'end end if h.validate then local j,k,l=pcall(h.validate,i)if not j or k
~=true then return nil,if type(l)=='string'and l~=''then l else'Invalid value.'end end return i end function ae._commit(
h,i,j)local k,l=h:_validate(tostring(i))if not k then if h.input.Text~=h.value then h.input.Text=h.value end if not j
and not h.window._loading and(h.min or h.max or h.validate or h.pattern or h.maxLength)then h:_showError(l)end return
false,l end return h:_resetValue(k,j)end function ae._resetValue(h,i,j)h:_showError(nil)local k=i~=h.value h.value=i if
h.input.Text~=i then h.input.Text=i end ah.changed(h,j)if not j then h.window:_runGuarded(h,h.callback,i)h.window:
_persist(h)if k and not h.window._loading then d.click()h.window:_flashResult(h,true)end end return true,nil end
function ae.Set(h,i,j)return h:_commit(i,j)end function ae._setShown(h,i,j)local k=h.window if h.errorLabel then k:
_reveal(h.errorLabel,{TextTransparency=if i then 0 else 1},j)end if i then k:_revealCommon(h,j)k:_reveal(h.box,{
BackgroundTransparency=k.theme.FieldTransparency},j)k:_reveal(h.boxStroke,{Transparency=0.85},j)k:_reveal(h.input,{
TextTransparency=0.6},j)else k:_hideCommon(h,j)k:_reveal(h.box,{BackgroundTransparency=1},j)k:_reveal(h.boxStroke,{
Transparency=1},j)k:_reveal(h.input,{TextTransparency=1},j)end end function ae._refreshTheme(h)ag.tweenService:Create(h.
box,TweenInfo.new(0.5,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{BackgroundTransparency=h.window.theme.
FieldTransparency}):Play()end aj(ae)ak(ae)return ae end)()end,[16]=function()local aa,ab,ac=a(16)local ad return(
function(...)local ae={}ae.__index=ae ae.__type='Keybind'local af=ab.Parent.Parent.utility local ag,ah,ai,aj,ak,b,c,d,e,
f=ac(af.valueEvents),ac(af.variables),ac(af.functions),ac(af.moveable),ac(af.lockable),ac(af.locale),ac(af.constants),
ac(af.HapticEngine),ac(af.enums),ac(af.log)local g,h,i=c.pillResizeInfo,TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.
EasingDirection.Out),{[Enum.UserInputType.MouseButton1]='MB1',[Enum.UserInputType.MouseButton2]='MB2',[Enum.
UserInputType.MouseButton3]='MB3'}local function j(k)if typeof(k)~='EnumItem'or k==Enum.KeyCode.Unknown then return
'None'end return i[k]or k.Name end local function k(l)if typeof(l)=='EnumItem'then return l end if type(l)=='string'then
local m,n=pcall(function()return Enum.KeyCode[l]end)if m and n then return n end local o,p=pcall(function()return Enum.
UserInputType[l]end)if o and p and i[p]then return p end end return Enum.KeyCode.Unknown end function ae.new(l,m)m=if
typeof(m)=='table'then m else{}local n=setmetatable({tab=assert(l,'Missing argument #1 (Tab expected)'),window=l.window,
name=m.name or m.Name or'Keybind',icon=m.icon or m.Icon,description=m.description or m.Description,forgetState=m.
forgetState or m.ForgetState or l.forgetState,isMenuToggle=m.isMenuToggle or m.IsMenuToggle or false,callback=m.callback
or m.Callback or function()end,onChanged=m.onChanged or m.OnChanged or function()end,hold=m.hold or m.Hold or false,
holdThreshold=m.holdThreshold or m.HoldThreshold or 0.2,recording=false},ae)n.value=k(m.value or m.Value or m.default or
m.Default)if not n.isMenuToggle and n.value==n.window.settings.toggleKeybind then n.value=Enum.KeyCode.Unknown end n.
flag=m.flag or m.Flag or(not n.forgetState and ai.deriveFlagFromName(n.name)or nil)n.window:_registerControl(n)n.main=n.
window:Create('Frame',{Size=UDim2.new(1,-20,0,41),BorderSizePixel=0,Name=n.name,BackgroundColor3=Color3.fromRGB(255,255,
255),BackgroundTransparency=1,Parent=n.tab.tabPage},{BackgroundTransparency='ElementTransparency'})n.stroke=n.window:
StyleElementBody(n.main)n.hoverOverlay=n.window:CreateHoverOverlay(n.main)n.container=n.window:Create('Frame',{Size=
UDim2.new(0,170,0,16),Position=UDim2.new(0,20,0.5,0),AnchorPoint=Vector2.new(0,0.5),BackgroundTransparency=1,
BorderSizePixel=0,ZIndex=5,Parent=n.main})n.window:Create('UIListLayout',{Padding=UDim.new(0,5),FillDirection=Enum.
FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,Parent=n.container})if n.icon then n.iconLabel=
n.window:Create('ImageLabel',{Image=n.icon,Size=UDim2.fromOffset(16,16),BorderSizePixel=0,BackgroundTransparency=1,
ZIndex=5,ImageTransparency=1,Parent=n.container},{ImageColor3='ContentColor'})end n.title=n.window:Create('TextLabel',{
Text=b.t(n.name),Size=UDim2.fromOffset(150,16),AutomaticSize=Enum.AutomaticSize.X,BorderSizePixel=0,
BackgroundTransparency=1,TextSize=16,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=1,ZIndex=5,TextTransparency=1,
Parent=n.container},{TextColor3='ContentColor',FontFace='Font'})n.box=n.window:Create('TextButton',{AnchorPoint=Vector2.
new(1,0.5),Position=UDim2.new(1,-7,0,20),Size=UDim2.fromOffset(40,30),AutoButtonColor=false,Text='',BorderSizePixel=0,
BackgroundTransparency=1,Parent=n.main},{BackgroundColor3='FieldBackground'})n.window:Create('UICorner',{CornerRadius=
UDim.new(1,0),Parent=n.box})n.boxStroke=n.window:Create('UIStroke',{Transparency=1,Parent=n.box},{Color='SurfaceStroke'}
)n.glow=n.window:CreateGlow(n.box,'FieldGlow',20,1)n._glowIdle=0.9 n.keyLabel=n.window:Create('TextLabel',{Text=j(n.
value),Size=UDim2.fromScale(1,1),BackgroundTransparency=1,BorderSizePixel=0,TextSize=15,TextXAlignment=Enum.
TextXAlignment.Center,ZIndex=2,TextTransparency=1,Parent=n.box},{TextColor3='ContentColor',FontFace='Font'})n.window:
ConnectFor(n,n.box.MouseButton1Click,function()d.click()if n.recording then n:_stopRecording()else n:_startRecording()
end end)n.window:ConnectFor(n,ah.userInputService.InputBegan,function(o,p)if p or n.locked or n.tab.locked then return
end if n.recording then n:_capture(o)return end if n.window._recordingKeybind then return end if n:_matches(o)then if n.
hold then n.window:_siaUsed(n,'press')n:_beginHold(o)else n.window:_runGuarded(n,n.callback,n.value)end end end)n.window
:_wireElementHover(n)if n.description then n.descriptor=ac(ab.Parent.descriptor).new(n.tab,{description=n.description})
end n:_sizeBox(false)return n end function ae._sizeBox(l,m)local n=math.clamp(ai.textWidth(l.window.theme.Font,15,l.
keyLabel.Text)+28,40,200)if m then ah.tweenService:Create(l.box,g,{Size=UDim2.fromOffset(n,30)}):Play()else l.box.Size=
UDim2.fromOffset(n,30)end end function ae._startRecording(l)local m=l.window._recordingKeybind if m and m~=l then m:
_stopRecording()end l.recording=true l.window._recordingKeybind=l l.keyLabel.Text=b.resolve'Recording'l:_sizeBox(true)ah
.tweenService:Create(l.glow,h,{Transparency=0.7}):Play()ah.tweenService:Create(l.keyLabel,h,{TextTransparency=0}):Play()
end function ae._stopRecording(l)l.recording=false if l.window._recordingKeybind==l then local m=l.window task.defer(
function()if m._recordingKeybind==l then m._recordingKeybind=nil end end)end l.keyLabel.Text=j(l.value)l:_sizeBox(true)
ah.tweenService:Create(l.glow,h,{Transparency=0.9}):Play()ah.tweenService:Create(l.keyLabel,h,{TextTransparency=0.6}):
Play()end function ae._capture(l,m)local n if m.UserInputType==Enum.UserInputType.Keyboard then if m.KeyCode==Enum.
KeyCode.Escape then l:_stopRecording()return end if m.KeyCode==Enum.KeyCode.Backspace then l:_bind(Enum.KeyCode.Unknown)
return end n=m.KeyCode elseif m.UserInputType==Enum.UserInputType.MouseButton2 or m.UserInputType==Enum.UserInputType.
MouseButton3 then n=m.UserInputType end if not n then return end local o if not l.isMenuToggle and n==l.window.settings.
toggleKeybind then o=string.format(b.resolve'%s is the menu toggle key. Kept %s.',j(n),j(l.value))else local p=l.window:
_keybindUsing(n,l)if p then o=string.format(b.resolve'%s is bound to %s. Kept %s.',j(n),b.resolve(p.name),j(l.value))end
end if o then l.window:Notify{title=b.resolve'Keybind unavailable',content=o}l:_stopRecording()l.window:_flashResult(l,
false)return end l:_bind(n)end function ae._bind(l,m)l.window:_siaUsed(l,'bind')l.value=m l:_stopRecording()ag.changed(l
)l.window:_runGuarded(l,l.onChanged,m)l.window:_persist(l)l.window:_flashResult(l,true)end function ae._matches(l,m)
local n=l.value if typeof(n)~='EnumItem'or n==Enum.KeyCode.Unknown then return false end if n.EnumType==Enum.KeyCode
then return m.KeyCode==n elseif n.EnumType==Enum.UserInputType then return m.UserInputType==n end return false end
function ae._beginHold(l,m)if l._holding or l._holdPress then return end local n={}l._holdPress=n local o,p=m.KeyCode,m.
UserInputType task.delay(l.holdThreshold,function()if l.window.unloaded or l._holdPress~=n then return end l._holding=
true l.window:_runGuarded(l,l.callback,true)end)local q q=l.window:ConnectFor(l,ah.userInputService.InputEnded,function(
r)local s=if o~=Enum.KeyCode.Unknown then r.KeyCode==o else r.UserInputType==p if not s then return end if l.connections
then local t=table.find(l.connections,q)if t then table.remove(l.connections,t)end end l.window:Disconnect(q)if l.
_holdPress==n then l._holdPress=nil end if l._holding then l._holding=false l.window:_runGuarded(l,l.callback,false)end
end)end function ae.Set(l,m,n)local o=k(m)if o~=Enum.KeyCode.Unknown then if l.isMenuToggle then local p=l.window:
_keybindUsing(o,l)if p then f.warn('0xKun1 UI: '..j(o).." is bound to '"..tostring(p.name).."'; kept "..j(l.value))return
end elseif o==l.window.settings.toggleKeybind then f.warn('0xKun1 UI: '..j(o)..' is the menu toggle key; kept '..j(l.
value))return end end l.value=o if l.recording then l:_stopRecording()else l.keyLabel.Text=j(l.value)l:_sizeBox(true)end
ag.changed(l,n)if not n then l.window:_runGuarded(l,l.onChanged,l.value)l.window:_persist(l)end end function ae.
_serialize(l)return{tostring(l.value.EnumType),l.value.Value}end function ae._deserialize(l,m)local n=tostring(m[1]):
gsub('^Enum%.','')local o,p=pcall(function()return Enum[n]end)if not o or not p then return end local q=e.itemFromValue(
p,m[2])if q then l:Set(q)end end function ae._setShown(l,m,n)local o=l.window if m then o:_revealCommon(l,n)o:_reveal(l.
box,{BackgroundTransparency=o.theme.FieldTransparency},n)o:_reveal(l.boxStroke,{Transparency=0.85},n)o:_reveal(l.
keyLabel,{TextTransparency=0.6},n)o:_reveal(l.glow,{Transparency=0.9},n)else o:_hideCommon(l,n)o:_reveal(l.box,{
BackgroundTransparency=1},n)o:_reveal(l.boxStroke,{Transparency=1},n)o:_reveal(l.keyLabel,{TextTransparency=1},n)o:
_reveal(l.glow,{Transparency=1},n)end end function ae._refreshTheme(l)ah.tweenService:Create(l.box,TweenInfo.new(0.5,
Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{BackgroundTransparency=l.window.theme.FieldTransparency}):Play()end
aj(ae)ak(ae)return ae end)()end,[17]=function()local aa,ab,ac=a(17)local ad return(function(...)local ae={}ae.__index=ae
ae.__type='Notification'local af=ab.Parent.Parent.utility local ag,ah,ai,aj,ak,b,c,d,e,f,g,h,i=ac(af.variables),ac(af.
functions),ac(af.constants),ac(af.HapticEngine),TweenInfo.new(0.6,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out)
,TweenInfo.new(0.4,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),TweenInfo.new(0.3,Enum.EasingStyle.Exponential
,Enum.EasingDirection.Out),TweenInfo.new(0.6,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),TweenInfo.new(0.9,
Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),UDim2.new(0.5,360,0.5,0),UDim2.new(0.5,0,0.5,0),6,8
local function j(k)return math.clamp(#k*0.06+3,3,9)end function ae.new(k,l)l=if typeof(l)=='table'then l else{}local m=
setmetatable({window=assert(k,'Missing argument #1 (Window expected)'),title=l.title or l.Title or'Notification',content
=l.content or l.Content or'',icon=l.icon or l.Icon,_hovered=false,_dismissed=false},ae)m.duration=l.duration or l.
Duration or j(m.content)local n=m.icon~=nil and m.icon~=0 and m.icon~=''m.main=m.window:Create('Frame',{Name=
'Notification',BackgroundTransparency=1,Size=UDim2.new(1,0,0,0),BorderSizePixel=0,ZIndex=ai.zIndex.notification,Parent=m
.window.notifications})m.window:Create('UIPadding',{PaddingTop=UDim.new(0,i),Parent=m.main})m.body=m.window:Create(
'Frame',{BackgroundColor3=Color3.fromRGB(255,255,255),Size=UDim2.new(1,0,1,0),Position=f,AnchorPoint=Vector2.new(0.5,0.5
),Active=true,BorderSizePixel=0,ZIndex=ai.zIndex.notification,BackgroundTransparency=1,Parent=m.main})m.window:Create(
'UIGradient',{Rotation=270,Offset=Vector2.new(0,-0.1),Parent=m.body},{Color={'WindowColor',ah.toColorSequence}})m.window
:Create('UICorner',{Parent=m.body},{CornerRadius='CornerRoundness'})m.stroke=m.window:Create('UIStroke',{Transparency=1,
Parent=m.body},{Color='SurfaceStroke'})m.shadow=m.window:CreateGlow(m.body,'ShadowColor',20,1)m.window:Create(
'UIPadding',{PaddingLeft=UDim.new(0,20),PaddingRight=UDim.new(0,20),Parent=m.body})m.window:Create('UIListLayout',{
FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.
HorizontalAlignment.Left,SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,14),Parent=m.body})if n then m.
iconLabel=m.window:Create('ImageLabel',{Image=m.icon,Size=UDim2.fromOffset(24,24),BackgroundTransparency=1,
BorderSizePixel=0,LayoutOrder=1,ZIndex=ai.zIndex.notification,ImageTransparency=1,Parent=m.body},{ImageColor3=
'ContentColor'})end m.container=m.window:Create('Frame',{Size=UDim2.fromOffset(n and 222 or 260,0),AutomaticSize=Enum.
AutomaticSize.Y,BackgroundTransparency=1,BorderSizePixel=0,LayoutOrder=2,ZIndex=ai.zIndex.notification,Parent=m.body})m.
window:Create('UIListLayout',{FillDirection=Enum.FillDirection.Vertical,SortOrder=Enum.SortOrder.LayoutOrder,Padding=
UDim.new(0,4),Parent=m.container})m.titleLabel=m.window:Create('TextLabel',{Text=m.title,Size=UDim2.new(1,0,0,0),
AutomaticSize=Enum.AutomaticSize.Y,BackgroundTransparency=1,TextSize=16,TextWrapped=true,TextXAlignment=Enum.
TextXAlignment.Left,LayoutOrder=1,ZIndex=ai.zIndex.notification,TextTransparency=1,Parent=m.container},{TextColor3=
'ContentColor',FontFace='TitleFont'})if m.content~=''then m.descriptionLabel=m.window:Create('TextLabel',{Text=m.content
,Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,BackgroundTransparency=1,TextSize=15,TextWrapped=true,
TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,LayoutOrder=2,ZIndex=ai.zIndex.
notification,TextTransparency=1,Parent=m.container},{TextColor3='ContentColor',FontFace='Font'})end m.window.
_notificationCount=(m.window._notificationCount or 0)+1 m.main.LayoutOrder=m.window._notificationCount local o=m.window.
_liveNotifications if not o then o={}m.window._liveNotifications=o end table.insert(o,m)while#o>h do local p=table.
remove(o,1)if p and p~=m then task.spawn(p._dismiss,p)end end m._connections={m.window:Connect(m.body.MouseEnter,
function()m._hovered=true end),m.window:Connect(m.body.MouseLeave,function()m._hovered=false end),m.window:Connect(m.
body.InputBegan,function(p)if p.UserInputType==Enum.UserInputType.MouseButton1 or p.UserInputType==Enum.UserInputType.
Touch then m:_dismiss()end end)}task.spawn(function()m:_show()end)return m end function ae._measure(k)local l=k.
iconLabel and 222 or 260 local m=ah.textHeight(k.window.theme.TitleFont,16,k.title,l)if k.descriptionLabel then m=m+4+ah
.textHeight(k.window.theme.Font,15,k.content,l)end return math.max(m,k.iconLabel and 24 or 0)+28 end function ae._show(k
)local l=k:_measure()+i if k._dismissed or not k.main.Parent then return end aj.notify()ag.tweenService:Create(k.main,ak
,{Size=UDim2.new(1,0,0,l)}):Play()ag.tweenService:Create(k.body,d,{Position=g}):Play()ag.tweenService:Create(k.body,b,{
BackgroundTransparency=0}):Play()ag.tweenService:Create(k.titleLabel,c,{TextTransparency=0}):Play()ag.tweenService:
Create(k.stroke,b,{Transparency=0.95}):Play()ag.tweenService:Create(k.shadow,c,{Transparency=0.6}):Play()task.wait(0.05)
if k._dismissed or not k.main.Parent then return end if k.iconLabel then ag.tweenService:Create(k.iconLabel,c,{
ImageTransparency=0}):Play()end task.wait(0.05)if k._dismissed or not k.main.Parent then return end if k.
descriptionLabel then ag.tweenService:Create(k.descriptionLabel,c,{TextTransparency=0.35}):Play()end local m=0 while m<k
.duration and not k._dismissed and k.main.Parent do local n=task.wait()if not k._hovered then m+=n end end k:_dismiss()
end function ae._dismiss(k)if k._dismissed then return end k._dismissed=true local l=k.window._liveNotifications local m
=l and table.find(l,k)if l and m then table.remove(l,m)end if not k.main.Parent then return end ag.tweenService:Create(k
.body,b,{BackgroundTransparency=1}):Play()ag.tweenService:Create(k.stroke,b,{Transparency=1}):Play()ag.tweenService:
Create(k.shadow,c,{Transparency=1}):Play()ag.tweenService:Create(k.titleLabel,c,{TextTransparency=1}):Play()if k.
descriptionLabel then ag.tweenService:Create(k.descriptionLabel,c,{TextTransparency=1}):Play()end if k.iconLabel then ag
.tweenService:Create(k.iconLabel,c,{ImageTransparency=1}):Play()end ag.tweenService:Create(k.body,e,{Size=UDim2.new(1,-
90,1,0)}):Play()local n=ag.tweenService:Create(k.main,e,{Size=UDim2.new(1,0,0,0)})n:Play()n.Completed:Wait()if not k.
main.Parent then return end for o,p in k._connections do k.window:Disconnect(p)end k.window:DestroySubtree(k.main)end
return ae end)()end,[18]=function()local aa,ab,ac=a(18)local ad return(function(...)local ae={}ae.__index=ae ae.__type=
'Popup'local af=ab.Parent.Parent.utility local ag,ah,ai,aj,ak,b,c,d,e,f,g,h,i,j,k=ac(af.variables),ac(af.functions),ac(
af.constants),ac(af.locale),ac(af.log),ac(af.HapticEngine),TweenInfo.new(0.5,Enum.EasingStyle.Exponential,Enum.
EasingDirection.Out),TweenInfo.new(0.4,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),TweenInfo.new(0.3,Enum.
EasingStyle.Exponential,Enum.EasingDirection.Out),TweenInfo.new(0.35,Enum.EasingStyle.Exponential,Enum.EasingDirection.
Out),400,22,24,22,16 local l,m,n,o,p,q,r,s=g-h*2,18,14,15,16,12,300,4 local t,u,v,w,x,y,z,A,B,C,D,E,F,G,H,I=l,16,13,20,
10,15,14,8,10,40,8,UDim.new(1,0),16,0.5,{}local function J()for K=#H,1,-1 do local L=H[K]if L._closed or not L.screenGui
.Parent then table.remove(H,K)end end end local function K(L)J()return H[#H]==L end function ae.new(L,M)M=if typeof(M)==
'table'then M else{}local N=setmetatable({window=assert(L,'Missing argument #1 (Window expected)'),title=M.title or M.
Title or'Popup',subtitle=M.subtitle or M.Subtitle,content=M.content or M.Content,icon=M.icon or M.Icon,boxes=M.boxes or
M.Boxes,options=M.options or M.Options,dismissable=if M.dismissable~=nil then M.dismissable elseif M.Dismissable~=nil
then M.Dismissable else true,_reveal={},_connections={},_closed=false},ae)if not N.options or#N.options==0 then N.
options={{text='Okay'}}end N:_build()J()table.insert(H,N)task.spawn(function()N:_show()end)return N end function ae.
_fade(L,M,N,O)table.insert(L._reveal,{instance=M,prop=N,to=O})return M end function ae._build(L)local M,N=L.window,L.
icon~=nil and L.icon~=0 and L.icon~=''L.screenGui=M:Create('ScreenGui',{Name=ag.httpService:GenerateGUID(false),
IgnoreGuiInset=true,ResetOnSpawn=false,Enabled=true,DisplayOrder=ai.displayOrder.popup,ZIndexBehavior=Enum.
ZIndexBehavior.Global,Parent=ag.guiContainer})L.backdrop=M:Create('Frame',{Name='Backdrop',BackgroundColor3=Color3.
fromRGB(0,0,0),BorderSizePixel=0,Size=UDim2.fromScale(1,1),Active=true,BackgroundTransparency=1,Parent=L.screenGui})L:
_fade(L.backdrop,'BackgroundTransparency',G)L.card=M:Create('Frame',{Name='Card',BackgroundColor3=Color3.fromRGB(255,255
,255),AnchorPoint=Vector2.new(0.5,0.5),Position=UDim2.new(0.5,0,0.5,14),Size=UDim2.fromOffset(g,0),AutomaticSize=Enum.
AutomaticSize.Y,Active=true,BorderSizePixel=0,BackgroundTransparency=1,Parent=L.screenGui})L:_fade(L.card,
'BackgroundTransparency',0)M:Create('UIGradient',{Rotation=270,Offset=Vector2.new(0,-0.1),Parent=L.card},{Color={
'WindowColor',ah.toColorSequence}})M:Create('UICorner',{Parent=L.card},{CornerRadius='CornerRoundness'})L.cardStroke=M:
Create('UIStroke',{Transparency=1,Parent=L.card},{Color='SurfaceStroke'})L:_fade(L.cardStroke,'Transparency',0.95)L.
cardShadow=M:CreateGlow(L.card,'ShadowColor',26,1)L:_fade(L.cardShadow,'Transparency',0.55)M:Create('UIPadding',{
PaddingLeft=UDim.new(0,h),PaddingRight=UDim.new(0,h),PaddingTop=UDim.new(0,i),PaddingBottom=UDim.new(0,j),Parent=L.card}
)M:Create('UIListLayout',{FillDirection=Enum.FillDirection.Vertical,HorizontalAlignment=Enum.HorizontalAlignment.Center,
SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,k),Parent=L.card})local O=L:_measureHeader(N)L:_buildHeader(N,O)
local P=L:_buildContent()L:_buildFooter()local Q=2+(P>0 and 1 or 0)local R=i+O+P+C+j+k*(Q-1)L.card.Size=UDim2.
fromOffset(g,R)L.card.AutomaticSize=Enum.AutomaticSize.None if L.dismissable then table.insert(L._connections,M:Connect(
L.backdrop.InputBegan,function(S)if S.UserInputType==Enum.UserInputType.MouseButton1 or S.UserInputType==Enum.
UserInputType.Touch then L:Close()end end))table.insert(L._connections,M:Connect(ag.userInputService.InputBegan,function
(S,T)if not T and S.KeyCode==Enum.KeyCode.Escape and K(L)then if S==I then return end I=S L:Close()end end))end end
function ae._buildHeader(L,M,N)local O=L.window local P=O:Create('Frame',{Name='Header',BackgroundTransparency=1,Size=
UDim2.new(1,0,0,N),LayoutOrder=1,Parent=L.card})O:Create('UIListLayout',{FillDirection=Enum.FillDirection.Horizontal,
VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Left,SortOrder=Enum.
SortOrder.LayoutOrder,Padding=UDim.new(0,q),Parent=P})if M then L:_fade(O:Create('ImageLabel',{Image=L.icon,Size=UDim2.
fromOffset(p,p),BackgroundTransparency=1,BorderSizePixel=0,LayoutOrder=1,ImageTransparency=1,Parent=P},{ImageColor3=
'TitlingColor'}),'ImageTransparency',0)end local Q=O:Create('Frame',{Name='Text',BackgroundTransparency=1,Size=UDim2.
new(1,M and-(p+q)or 0,0,L._columnH),LayoutOrder=2,Parent=P})O:Create('UIListLayout',{FillDirection=Enum.FillDirection.
Vertical,SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,3),Parent=Q})L:_fade(O:Create('TextLabel',{Text=aj.t(L.
title),Size=UDim2.new(1,0,0,L._titleH),BackgroundTransparency=1,TextSize=m,TextXAlignment=Enum.TextXAlignment.Left,
TextWrapped=true,LayoutOrder=1,TextTransparency=1,Parent=Q},{TextColor3='TitlingColor',FontFace='Font'}),
'TextTransparency',0)if L.subtitle and L.subtitle~=''then L:_fade(O:Create('TextLabel',{Text=aj.t(L.subtitle),Size=UDim2
.new(1,0,0,L._subH),BackgroundTransparency=1,TextSize=n,TextXAlignment=Enum.TextXAlignment.Left,TextWrapped=true,
LayoutOrder=2,TextTransparency=1,Parent=Q},{TextColor3='TitlingColor',FontFace='Font'}),'TextTransparency',0.55)end end
function ae._buildContent(L)if(not L.content or L.content=='')and(not L.boxes or#L.boxes==0)then return 0 end local M,N=
L.window,L.boxes and#L.boxes>0 local O=if N then L:_measureBoxes()else L:_measureText()if not N and O<=r then L:
_buildParagraph(L.card,UDim2.new(1,0,0,O)).LayoutOrder=2 return O end local P=math.min(O,r)+s*2 local Q=M:Create(
'ScrollingFrame',{Name='Content',BackgroundTransparency=1,BorderSizePixel=0,Size=UDim2.new(1,s*2,0,P),CanvasSize=UDim2.
new(0,0,0,0),AutomaticCanvasSize=Enum.AutomaticSize.Y,ScrollBarThickness=4,ScrollBarImageColor3=Color3.fromRGB(255,255,
255),ScrollingDirection=Enum.ScrollingDirection.Y,LayoutOrder=2,ScrollBarImageTransparency=1,Parent=L.card})L:_fade(Q,
'ScrollBarImageTransparency',0.8)M:Create('UIPadding',{PaddingLeft=UDim.new(0,s),PaddingRight=UDim.new(0,s),PaddingTop=
UDim.new(0,s),PaddingBottom=UDim.new(0,s),Parent=Q})if N then M:Create('UIListLayout',{FillDirection=Enum.FillDirection.
Vertical,HorizontalAlignment=Enum.HorizontalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,A),
Parent=Q})for R,S in L.boxes do L:_buildBox(Q,S,R)end else L:_buildParagraph(Q,UDim2.fromOffset(t,O))end return P end
function ae._buildParagraph(L,M,N)return L:_fade(L.window:Create('TextLabel',{Text=aj.t(L.content),Size=N,
BackgroundTransparency=1,TextSize=o,TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,
TextWrapped=true,TextTransparency=1,Parent=M},{TextColor3='ContentColor',FontFace='Font'}),'TextTransparency',0.5)end
function ae._buildBox(L,M,N,O)local P=L.window N=if typeof(N)=='table'then N else{title=tostring(N)}local Q,R,S,T,U=N.
icon~=nil and N.icon~=0 and N.icon~='',L:_measureBox(N)local V=P:Create('Frame',{Name='Box',BackgroundColor3=Color3.
fromRGB(255,255,255),BorderSizePixel=0,Size=UDim2.new(1,-B,0,R),LayoutOrder=O,BackgroundTransparency=1,Parent=M})L:
_fade(V,'BackgroundTransparency',0)local W=P:StyleElementPanel(V)L:_fade(W,'Transparency',P.theme.
ElementStrokeTransparency)P:Create('UIPadding',{PaddingLeft=UDim.new(0,u),PaddingRight=UDim.new(0,u),PaddingTop=UDim.
new(0,v),PaddingBottom=UDim.new(0,v),Parent=V})P:Create('UIListLayout',{FillDirection=Enum.FillDirection.Horizontal,
VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Left,SortOrder=Enum.
SortOrder.LayoutOrder,Padding=UDim.new(0,x),Parent=V})if Q then L:_fade(P:Create('ImageLabel',{Image=N.icon,Size=UDim2.
fromOffset(w,w),BackgroundTransparency=1,BorderSizePixel=0,LayoutOrder=1,ImageTransparency=1,Parent=V},{ImageColor3=
'ContentColor'}),'ImageTransparency',0)end local X=P:Create('Frame',{BackgroundTransparency=1,Size=UDim2.new(1,Q and-(w+
x)or 0,0,U),LayoutOrder=2,Parent=V})P:Create('UIListLayout',{FillDirection=Enum.FillDirection.Vertical,SortOrder=Enum.
SortOrder.LayoutOrder,Padding=UDim.new(0,3),Parent=X})L:_fade(P:Create('TextLabel',{Text=aj.t(N.title or N.Title or''),
Size=UDim2.new(1,0,0,S),BackgroundTransparency=1,TextSize=y,TextXAlignment=Enum.TextXAlignment.Left,TextWrapped=true,
LayoutOrder=1,TextTransparency=1,Parent=X},{TextColor3='ContentColor',FontFace='TitleFont'}),'TextTransparency',0)local
Y=N.description or N.Description if Y and Y~=''then L:_fade(P:Create('TextLabel',{Text=aj.t(Y),Size=UDim2.new(1,0,0,T),
BackgroundTransparency=1,TextSize=z,TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,
TextWrapped=true,LayoutOrder=2,TextTransparency=1,Parent=X},{TextColor3='ContentColor',FontFace='Font'}),
'TextTransparency',0.65)end end function ae._buildFooter(L)local M=L.window local N=M:Create('Frame',{Name='Footer',
BackgroundTransparency=1,Size=UDim2.new(1,0,0,C),LayoutOrder=3,Parent=L.card})M:Create('UIListLayout',{FillDirection=
Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.
HorizontalAlignment.Center,HorizontalFlex=Enum.UIFlexAlignment.Fill,SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.
new(0,D),Parent=N})for O,P in L.options do L:_buildButton(N,P,O)end end function ae._buildButton(L,M,N,O)local P=L.
window N=if typeof(N)=='table'then N else{text=tostring(N)}local Q,R,S,T,U,V,W=N.style or N.Style or'neutral',N.text or
N.Text or N.name or N.Name or'Okay',N.callback or N.Callback if Q=='primary'then T,U,V,W=P.theme.AccentColor,P.theme.
AccentStroke,P.theme.AccentStroke,0.1 elseif Q=='danger'then T,U,V,W=P.theme.ErrorColor,P.theme.ErrorStrokeColor,P.theme
.ErrorStrokeColor,0 else T,U,V,W=P.theme.NeutralButton,P.theme.NeutralButtonHover,P.theme.NeutralButtonStroke,0.85 end
local X=P:Create('Frame',{Name='Button',BackgroundColor3=T,BorderSizePixel=0,Size=UDim2.new(0,0,0,C),LayoutOrder=O,
BackgroundTransparency=1,Parent=M})L:_fade(X,'BackgroundTransparency',0)P:Create('UIFlexItem',{FlexMode=Enum.UIFlexMode.
Fill,Parent=X})P:Create('UICorner',{CornerRadius=E,Parent=X})local Y=P:Create('UIStroke',{Color=V,Transparency=1,Parent=
X})L:_fade(Y,'Transparency',W)L:_fade(P:Create('TextLabel',{Text=aj.t(R),Size=UDim2.fromScale(1,1),
BackgroundTransparency=1,TextSize=F,TextXAlignment=Enum.TextXAlignment.Center,TextTruncate=Enum.TextTruncate.AtEnd,
TextColor3=ah.contrastText(T),TextTransparency=1,Parent=X},{FontFace='Font'}),'TextTransparency',0)local Z,_=P:Create(
'TextButton',{Text='',BackgroundTransparency=1,Size=UDim2.fromScale(1,1),BorderSizePixel=0,ZIndex=2,Parent=X}),TweenInfo
.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out)table.insert(L._connections,P:Connect(Z.MouseEnter,function()
if L._closed then return end ag.tweenService:Create(X,_,{BackgroundColor3=U}):Play()end))table.insert(L._connections,P:
Connect(Z.MouseLeave,function()ag.tweenService:Create(X,_,{BackgroundColor3=T}):Play()end))table.insert(L._connections,P
:Connect(Z.MouseButton1Click,function()if L._closed then return end b.click()ag.tweenService:Create(Y,_,{Transparency=1}
):Play()if S then task.spawn(function()local al,am=pcall(S)if not al then ak.warn("0xKun1 UI: popup button '"..R..
"' callback errored:")ak.print(am)end end)end L:Close()end))end function ae._measureHeader(al,am)local L=l-(if am then p
+q else 0)al._titleH=ah.textHeight(al.window.theme.Font,m,aj.resolve(al.title),L)al._subH=if al.subtitle and al.subtitle
~=''then ah.textHeight(al.window.theme.Font,n,aj.resolve(al.subtitle),L)else 0 al._columnH=al._titleH+(if al._subH>0
then 3+al._subH else 0)return math.max(al._columnH,if am then p else 0)end function ae._measureText(al)return ah.
textHeight(al.window.theme.Font,o,aj.resolve(al.content),t)end function ae._measureBox(al,am)am=if typeof(am)=='table'
then am else{title=tostring(am)}local L=am.icon~=nil and am.icon~=0 and am.icon~=''local M=t-B-u*2-(if L then w+x else 0
)local N,O,P=ah.textHeight(al.window.theme.TitleFont,y,aj.resolve(am.title or am.Title or''),M),0,am.description or am.
Description if P and P~=''then O=ah.textHeight(al.window.theme.Font,z,aj.resolve(P),M)end local Q=N+(if O>0 then 3+O
else 0)local R=math.max(Q,if L then w else 0)+v*2 return R,N,O,Q end function ae._measureBoxes(al)local am=0 for L,M in
al.boxes do am+=(al:_measureBox(M))if L<#al.boxes then am+=A end end return am end function ae._show(al)if not al.
screenGui.Parent then return end b.notify()ag.tweenService:Create(al.card,c,{Position=UDim2.new(0.5,0,0.5,0)}):Play()for
am,L in al._reveal do local M=if L.instance==al.backdrop then f else d ag.tweenService:Create(L.instance,M,{[L.prop]=L.
to}):Play()end end function ae.Close(al)if al._closed then return end al._closed=true local am=table.find(H,al)if am
then table.remove(H,am)end for L,M in al._connections do al.window:Disconnect(M)end al._connections={}if not al.
screenGui.Parent then return end ag.tweenService:Create(al.card,e,{Position=UDim2.new(0.5,0,0.5,10)}):Play()for L,M in
al._reveal do ag.tweenService:Create(M.instance,e,{[M.prop]=1}):Play()end task.delay(e.Time,function()al.window:
DestroySubtree(al.screenGui)end)end return ae end)()end,[19]=function()local aa,ab,ac=a(19)local ad return(function(...)
local ae={}ae.__index=ae ae.__type='Progress'local af=ab.Parent.Parent.utility local ag,ah,ai,aj,ak,al,am,b,c,d,e,f,g,h,
i=ac(af.variables),ac(af.functions),ac(af.moveable),ac(af.locale),60,8,20,6,6,16,14,0.4,TweenInfo.new(0.45,Enum.
EasingStyle.Quint,Enum.EasingDirection.Out),NumberSequence.new{NumberSequenceKeypoint.new(0,0.85),NumberSequenceKeypoint
.new(1,0)},0.9 local j=TweenInfo.new(i,Enum.EasingStyle.Quint,Enum.EasingDirection.InOut,-1,true)local function k(l:
unknown):number?local m=tonumber(l)if m==nil or m~=m or math.abs(m)==math.huge then return nil end return m end function
ae.new(l,m)m=if typeof(m)=='table'then m else{}local n=k(m.steps or m.Steps)n=if n and n>=2 then math.floor(n)else nil
local o=m.range or m.Range local p,q=k(o and o[1])or 0,k(o and o[2])or n or 1 if p>q then p,q=q,p end local r=
setmetatable({tab=assert(l,'Missing argument #1 (Tab expected)'),window=l.window,name=m.name or m.Name or'Progress',icon
=m.icon or m.Icon,description=m.description or m.Description,min=p,max=q,steps=n,value=0,text=m.text or m.Text,format=m.
format or m.Format,showValue=if m.showValue==nil then true else m.showValue==true,indeterminate=m.indeterminate or m.
Indeterminate or false},ae)r.value=r:_clamp(k(m.value or m.Value)or p)r:_build()if r.description then r.descriptor=ac(ab
.Parent.descriptor).new(r.tab,{description=r.description})end return r end function ae._clamp(l,m:number):number return
math.clamp(k(m)or l.min,l.min,l.max)end function ae._ratio(l):number local m=l.max-l.min if m<=0 then return 1 end
return(l.value-l.min)/m end function ae._filledSteps(l):number local m=l.steps::number return math.clamp(math.round(l:
_ratio()*m),0,m)end function ae._readout(l):string if l.text then return aj.resolve(l.text)end if l.format then local m,
n=pcall(l.format,l.value,l.min,l.max)if m and type(n)=='string'then return n end end if l.steps then return string.
format('%d/%d',l:_filledSteps(),l.steps)end return string.format('%d%%',math.round(l:_ratio()*100))end function ae.
_build(l)l.main=l.window:Create('Frame',{Size=UDim2.new(1,-20,0,ak),BorderSizePixel=0,Name=l.name,BackgroundColor3=
Color3.fromRGB(255,255,255),BackgroundTransparency=1,Parent=l.tab.tabPage},{BackgroundTransparency='ElementTransparency'
})l.stroke=l.window:StyleElementBody(l.main)l.container=l.window:Create('Frame',{Size=UDim2.new(0,170,0,d),Position=
UDim2.new(0,am,0,20),AnchorPoint=Vector2.new(0,0.5),BackgroundTransparency=1,BorderSizePixel=0,Parent=l.main})l.window:
Create('UIListLayout',{Padding=UDim.new(0,6),FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.
VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Left,SortOrder=Enum.SortOrder.LayoutOrder,Parent=l
.container})if l.icon then l.iconLabel=l.window:Create('ImageLabel',{ZIndex=5,Image=l.icon,Size=UDim2.fromOffset(16,16),
BorderSizePixel=0,BackgroundTransparency=1,ImageTransparency=1,Parent=l.container},{ImageColor3='ContentColor'})end l.
title=l.window:Create('TextLabel',{ZIndex=5,Text=aj.t(l.name),Size=UDim2.fromOffset(250,d),BorderSizePixel=0,
BackgroundTransparency=1,TextSize=d,AutomaticSize=Enum.AutomaticSize.X,TextXAlignment=Enum.TextXAlignment.Left,
TextWrapped=true,LayoutOrder=1,TextTransparency=1,Parent=l.container},{TextColor3='ContentColor',FontFace='Font'})l.
readout=l.window:Create('TextLabel',{ZIndex=5,Text=l:_readout(),AnchorPoint=Vector2.new(1,0.5),Position=UDim2.new(1,-am,0,20),
Size=UDim2.fromOffset(50,e),AutomaticSize=Enum.AutomaticSize.X,BorderSizePixel=0,BackgroundTransparency=1,TextSize=e,
TextXAlignment=Enum.TextXAlignment.Right,Visible=l.showValue,TextTransparency=1,Parent=l.main},{TextColor3=
'ContentColor',FontFace='Font'})if l.steps then l:_buildSteps()return end l.track=l.window:Create('Frame',{AnchorPoint=
Vector2.new(0.5,1),Position=UDim2.new(0.5,0,1,-16),Size=UDim2.new(1,-am*2,0,al),BorderSizePixel=0,BackgroundTransparency
=1,Parent=l.main},{BackgroundColor3='SliderBackground'})l.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=l.
track})l.fill=l.window:Create('Frame',{AnchorPoint=Vector2.new(0,0.5),Position=UDim2.fromScale(0,0.5),Size=UDim2.
fromScale(if l.indeterminate then 0 else l:_ratio(),1),BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=0,
ZIndex=2,BackgroundTransparency=1,Parent=l.track})l.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=l.fill})
l.window:Create('UIGradient',{Offset=Vector2.new(0,0.5),Rotation=2,Transparency=h,Parent=l.fill},{Color={
'SliderProgress',ah.toColorSequence}})l.fillGlow=l.window:CreateGlow(l.fill,'AccentColor',20,1)if l.indeterminate then l
:_startSweep()end end function ae._buildSteps(l)local m=l.steps::number l.track=l.window:Create('Frame',{AnchorPoint=
Vector2.new(0.5,1),Position=UDim2.new(0.5,0,1,-17),Size=UDim2.new(1,-am*2,0,b),BackgroundTransparency=1,BorderSizePixel=
0,Parent=l.main})l.window:Create('UIListLayout',{Padding=UDim.new(0,c),FillDirection=Enum.FillDirection.Horizontal,
VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Left,SortOrder=Enum.
SortOrder.LayoutOrder,Parent=l.track})l.stepFrames={}for n=1,m do local o=l.window:Create('Frame',{Size=UDim2.new(1/m,-(
c*(m-1))/m,1,0),BorderSizePixel=0,LayoutOrder=n,BackgroundTransparency=1,Parent=l.track},{BackgroundColor3=
'SliderBackground'})l.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=o})local p=l.window:Create('Frame',{
Size=UDim2.fromScale(1,1),BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=0,ZIndex=2,BackgroundTransparency
=1,Parent=o})l.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=p})l.window:Create('UIGradient',{Rotation=90,
Parent=p},{Color={'SliderProgress',ah.toColorSequence}})table.insert(l.stepFrames,{segment=o,fill=p})end end function ae
._startSweep(l)if l._sweep or l.steps then return end l.fill.AnchorPoint=Vector2.new(0,0.5)l.fill.Position=UDim2.
fromScale(0,0.5)l.fill.Size=UDim2.fromScale(0,1)l._sweep=ag.tweenService:Create(l.fill,j,{Size=UDim2.fromScale(1,1)})l.
_sweep:Play()end function ae._stopSweep(l)if not l._sweep then return end l._sweep:Cancel()l._sweep=nil l.fill.
AnchorPoint=Vector2.new(0,0.5)l.fill.Position=UDim2.fromScale(0,0.5)end function ae._render(l,m:boolean?)l.readout.Text=
l:_readout()if l.steps then if not l._shown then return end local n=l:_filledSteps()for o,p in l.stepFrames do local q=
if o<=n then 0 else 1 if m==false then p.fill.BackgroundTransparency=q else ag.tweenService:Create(p.fill,g,{
BackgroundTransparency=q}):Play()end end return end local n=UDim2.fromScale(l:_ratio(),1)if m==false then l.fill.Size=n
else ag.tweenService:Create(l.fill,g,{Size=n}):Play()end end function ae.Set(l,m)l.value=l:_clamp(m)if l.indeterminate
then l.indeterminate=false l:_stopSweep()end l:_render()end function ae.Get(l):number return l.value end function ae.
GetPercentage(l):number return l:_ratio()end function ae.SetRange(l,m,n)m=k(m)or l.min n=k(n)or l.max if m>n then m,n=n,
m end l.min,l.max=m,n l.value=l:_clamp(l.value)l:_render()end function ae.SetText(l,m)l.text=m l.readout.Text=l:
_readout()end function ae.SetIndeterminate(l,m)m=m==true if m==l.indeterminate then return end l.indeterminate=m if m
then l:_startSweep()else l:_stopSweep()l:_render(false)end end function ae._setShown(l,m,n)local o=l.window l._shown=m o
:_reveal(l.readout,{TextTransparency=if m then f else 1},n)if m then o:_revealCommon(l,n)else o:_hideCommon(l,n)end if l
.steps then local p=l:_filledSteps()for q,r in l.stepFrames do o:_reveal(r.segment,{BackgroundTransparency=if m then 0
else 1},n)o:_reveal(r.fill,{BackgroundTransparency=if m and q<=p then 0 else 1},n)end return end o:_reveal(l.track,{
BackgroundTransparency=if m then 0 else 1},n)o:_reveal(l.fill,{BackgroundTransparency=if m then 0 else 1},n)o:_reveal(l.
fillGlow,{Transparency=if m then o.theme.AccentGlow else 1},n)end function ae.Remove(l)if l.Destroy then l:Destroy()
return end l:_stopSweep()if l.descriptor then l.descriptor:Remove()end l.main:Destroy()end ai(ae)return ae end)()end,[20
]=function()local aa,ab,ac=a(20)local ad return(function(...)local ae=ab.Parent.Parent.utility local af,ag,ah,ai,aj,ak,
al=ac(ae.variables),ac(ae.network),ac(ae.constants),ac(ab.Parent.action),ac(ae.imageCache),{},
'93a15484026fa46151d5ad9003c734fcff9303f3'ak.URL=''local am,b,c,d,e='0xkun1-ui','lucide:scroll-text','IconScript.png',
'da17436fe4cb121703d7be5f9624133d24fc02c8',0.6 function ak.bucket(f)local g,h=0,'rs-search:'..tostring(f)for i=1,#h do g
=(g*31+string.byte(h,i))%4294967296 end return(g%10000)/10000 end function ak.gate(f)if f.disabled or f.flag==false then
return'off'end if f.secure or f.studio or not f.hasRequest then return'off'end if f.flag==true then return'on'end return
'ab'end function ak.load(f)local g,h=pcall(f,{Url=ak.URL,Method='GET'})local i=g and type(h)=='table'and tonumber(h.
StatusCode)==200 and h.Body if type(i)~='string'or i==''then return nil end local j=getfenv().loadstring or loadstring
local k,l=pcall(function()return assert(j(i))()end)if k and type(l)=='table'and type(l.new)=='function'then return l end
return nil end local function f(g)if g._scriptsHandle then return g._scriptsHandle end local h=ak.load(g._scriptsRequest
)if not h or g.unloaded then return nil end local i,j=pcall(h.new,{client=am,parent=g.screenGui.Parent,displayOrder=ah.
displayOrder.window+1,notify=function(i,j)g:Notify{title=i,content=j}end,track=function(i)if g._sia then g._sia:track(i)
end end})if not i or type(j)~='table'then return nil end g._scriptsHandle=j return j end function ak.toggle(g)if g.
unloaded or g._scriptsLoading then return end if g._scriptsHandle then g._scriptsHandle:toggle()return end g.
_scriptsLoading=true task.spawn(function()local h=f(g)g._scriptsLoading=false if h then h:toggle()elseif not g.unloaded
then g:Notify{title='RoScripts',content='Unable to load script search'}end end)end function ak.close(g)local h=g.
_scriptsHandle if h and h:isOpen()then pcall(h.close,h)end end function ak.destroy(g)local h=g._scriptsHandle g.
_scriptsHandle=nil if h then pcall(h.destroy,h)end end function ak.attach(g,h)if g.scriptsAction or g.unloaded then
return end g._scriptSearch=ak g._scriptsRequest=h g.scriptsAction=ai.new(g,{name='Scripts',icon=b,order=5,callback=
function()ak.toggle(g)end})g.scriptsAction.isLit=function()local i=g._scriptsHandle return i~=nil and i:isOpen()end task
.spawn(function()local i,j=aj.pinned(c,d),g.scriptsAction if i and j and not g.unloaded and j.iconLabel.Parent then j.
iconLabel.Image=i end end)if g._sia then g._sia:track'roscripts_shown'end if g:_settled()then g.scriptsAction.iconLabel.
ImageTransparency=e end end function ak.start(g,h)h=h or{}local i pcall(function()i=getgenv().KUN1_SCRIPT_SEARCH end
)local j=ag.getRequestFn(getfenv())local k=ak.gate{disabled=h.disableScriptSearch==true or h.DisableScriptSearch==true,
flag=i,secure=af.secureMode,studio=af.runService:IsStudio(),hasRequest=j~=nil}if k=='off'then return end if k=='on'then
ak.attach(g,j)return end local l=g._sia if not l then return end task.spawn(function()local m pcall(function()m=game:
GetService'Players'.LocalPlayer.UserId end)if not m then return end for n=1,60 do if g.unloaded then return end local o,
p=l:config()if o then if ak.bucket(m)<(tonumber(o.scripts)or 0)then ak.attach(g,j)end return elseif p then return end
task.wait(0.25)end end)end return ak end)()end,[21]=function()local aa,ab,ac=a(21)local ad return(function(...)local ae=
ab.Parent.Parent.utility local af,ag,ah,ai,aj,ak,al,am=ac(ae.variables),ac(ae.constants),ac(ae.locale),ac(ab.Parent.
action),{},TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),0.6,0.2 local function b(c)local d={}
local function e(f)if type(f)=='string'and f~=''then table.insert(d,string.lower(f))end end local function f(g)e(g)local
h=ah.resolve(g)if h~=g then e(h)end end local function g(h)if h._effectiveVisible==false then return end f(h.name)f(h.
description)if type(h.aliases)=='table'then for i,j in h.aliases do e(j)end end if h.__type=='Group'then for i,j in h.
elements do g(j)end end end f(c.tab.name)g(c)return d end local function c(d,e)local f=#d-#e if math.abs(f)>1 then
return false end for g=1,#e do if string.byte(d,g)~=string.byte(e,g)then if f==1 then return string.sub(d,g+1)==string.
sub(e,g)elseif f==-1 then return string.sub(d,g)==string.sub(e,g+1)end return string.sub(d,g+1)==string.sub(e,g+1)or(
string.byte(d,g)==string.byte(e,g+1)and string.byte(d,g+1)==string.byte(e,g)and string.sub(d,g+2)==string.sub(e,g+2))end
end return true end local function d(e,f,g,h)for i,j in e do if string.find(j,f,1,true)then return true end if h then
for k in string.gmatch(j,'%a+')do if c(k,f)then return true end end end local k=1 for l,m in g do local n,o=string.find(
j,m,k,true)if not o then break end if l==#g then return true end k=o+1 end end return false end local function e(f)local
g={}for h,i in f.tabs do if i.neglectSelector or i.locked then continue end for j,k in i.elements do if k.__type~=
'Section'then table.insert(g,k)end end end return g end local function f(g,h,i)af.tweenService:Create(g.searchPill,i,{
BackgroundTransparency=if h then 0.9 else 1}):Play()af.tweenService:Create(g.searchStroke,i,{Transparency=if h then 0.85
else 1}):Play()af.tweenService:Create(g.searchShadow,i,{Transparency=if h then 0.92 else 1}):Play()af.tweenService:
Create(g.searchIcon,i,{ImageTransparency=if h then 0.65 else 1}):Play()af.tweenService:Create(g.searchInput,i,{
TextTransparency=if h then 0.2 else 1}):Play()end local function g(h,i,j)if h.layout.mode=='sidebar'then return end for
k,l in h.tabs do if not l.neglectSelector and l.topbarItem then l:_applyVisual(if i then(if h.selectedTab==l then
'selected'else'unselected')else'hidden',j)end end end local function h(i,j)j=string.lower(j or'')local k={}for l in
string.gmatch(j,utf8.charpattern)do table.insert(k,l)end local l,m=#j>=5 and string.match(j,'^%a+$')~=nil,false for n,o
in i._searchUnits do local p=o.unit._effectiveVisible~=false and(j==''or d(o.fields,j,k,l))o.unit.main.Visible=p if o.
unit.descriptor then o.unit.descriptor.main.Visible=p end m=m or p end i.searchEmpty.Visible=not m and j~=''end
local function i(j)j._searchUnits={}local k=0 for l,m in e(j)do k+=1 local n=m.main table.insert(j._searchUnits,{unit=m,
fields=b(m),homeParent=n.Parent,homeOrder=n.LayoutOrder})n.LayoutOrder=k*10 n.Parent=j.searchPage n.Visible=true if m.
descriptor then m.descriptor.main.LayoutOrder=k*10+1 m.descriptor.main.Parent=j.searchPage m.descriptor.main.Visible=m.
_effectiveVisible~=false end end end local function j(k)for l,m in k._searchUnits do local n=m.unit if n.main and n.main
.Parent then n.main.LayoutOrder=m.homeOrder n.main.Parent=m.homeParent n.main.Visible=n._effectiveVisible~=false end if
n.descriptor and n.descriptor.main and n.descriptor.main.Parent then n.descriptor.main.LayoutOrder=m.homeOrder+1 n.
descriptor.main.Parent=m.homeParent n.descriptor.main.Visible=n._effectiveVisible~=false end end k._searchUnits={}end
function aj.regroup(k)if k._searching then j(k)i(k)h(k,k.searchInput.Text)end end function aj.refresh(k)if not k.
_searching then return end for l,m in k._searchUnits do m.fields=b(m.unit)end h(k,k.searchInput.Text)end function aj.
open(k)if k._searching or k.minimised or not k:_interactive()then return end for l,m in k.tabs do if m._folding then m.
_folding:_finishFold()end end k._searching=true i(k)h(k,'')k:_jumpTo(k.searchPage)g(k,false,ak)task.delay(ak.Time,
function()if k._searching and k.layout.mode~='sidebar'then k.tabList.Visible=false end end)k.searchPill.Visible=true f(k
,true,ak)k.searchInput:CaptureFocus()af.tweenService:Create(k.searchAction.iconLabel,ak,{ImageTransparency=am}):Play()
end function aj.close(k,l)if not k._searching then return end l=l or{}k._searching=false k.searchInput.Text=''k.
searchInput:ReleaseFocus()k.searchEmpty.Visible=false j(k)local m=if l.jumpTo==nil then k.selectedTab and k.selectedTab.
tabPage else l.jumpTo if m then k:_jumpTo(m)end f(k,false,ak)task.delay(ak.Time,function()if not k._searching then k.
searchPill.Visible=false end end)if l.showTabs then k.tabList.Visible=true g(k,true,ak)end af.tweenService:Create(k.
searchAction.iconLabel,ak,{ImageTransparency=al}):Play()end function aj.toggle(k)if k._searching then aj.close(k,{
showTabs=true})else aj.open(k)end end function aj.railWidth(k,l)if k.searchPill then k.searchPill.Size=UDim2.new(1,-(l+
30),0,35)end end function aj.build(k)k._searching=false k.searchPage=k:Create('ScrollingFrame',{Name='Search',Size=UDim2
.new(1,-20,1,0),Position=UDim2.new(0.5,0,0,68),AnchorPoint=Vector2.new(0.5,0.5),BorderSizePixel=0,BackgroundTransparency
=1,AutomaticCanvasSize=Enum.AutomaticSize.Y,CanvasSize=UDim2.new(0,0,0,0),ScrollBarThickness=0,ScrollingDirection=Enum.
ScrollingDirection.Y,LayoutOrder=2000,Parent=k.elements})k:Create('UIListLayout',{Padding=UDim.new(0,7),FillDirection=
Enum.FillDirection.Vertical,VerticalAlignment=Enum.VerticalAlignment.Top,HorizontalAlignment=Enum.HorizontalAlignment.
Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent=k.searchPage})k:Create('UIPadding',{PaddingTop=UDim.new(0,if k.layout
.mode=='sidebar'then 53 else 10),PaddingBottom=UDim.new(0,33),Parent=k.searchPage})k.searchEmpty=k:Create('TextLabel',{
Name='NoResults',Text=ah.t'No results',FontFace=af.brandFont(Enum.FontWeight.Medium),TextSize=15,TextTransparency=0.6,
BackgroundTransparency=1,AnchorPoint=Vector2.new(0.5,0.5),Position=UDim2.new(0.5,0,0.55,0),Size=UDim2.fromOffset(200,20)
,Visible=false,ZIndex=3,Parent=k.main},{TextColor3='ContentColor',FontFace='Font'})local l=k.layout.mode=='sidebar'local
m=if l then k.layout.chromeHeight+8 else k.layout.tabStripTop+1 k.searchPill=k:Create('Frame',{Name='SearchBar',
AnchorPoint=Vector2.new(if l then 1 else 0.5,0),Position=UDim2.new(if l then 1 else 0.5,if l then-15 else 0,0,m),Size=
UDim2.new(1,if l then-(k.layout.railWidth+30)else-35,0,35),BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=
0,ZIndex=10,BackgroundTransparency=1,Visible=false,Parent=k.main})k:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent
=k.searchPill})k.searchStroke=k:Create('UIStroke',{Color=Color3.fromRGB(255,255,255),Thickness=1,Transparency=1,Parent=k
.searchPill})k.searchShadow=k:Create('UIShadow',{BlurRadius=UDim.new(0,20),Color=Color3.fromRGB(255,255,255),ZIndex=-1,
Transparency=1,Parent=k.searchPill})k.searchIcon=k:Create('ImageLabel',{Image='rbxassetid://'..tostring(ag.icons.search)
,AnchorPoint=Vector2.new(0,0.5),Position=UDim2.new(0,15,0.5,1),Size=UDim2.fromOffset(16,16),BackgroundTransparency=1,
ZIndex=10,ImageTransparency=1,Parent=k.searchPill},{ImageColor3='ContentColor'})k.searchInput=k:Create('TextBox',{Text=
'',PlaceholderText=ah.t'Search all pages',AnchorPoint=Vector2.new(0,0.5),Position=UDim2.new(0,40,0.5,0),Size=UDim2.new(1
,-110,0,18),BackgroundTransparency=1,TextSize=16,TextXAlignment=Enum.TextXAlignment.Left,ClearTextOnFocus=false,
ClipsDescendants=true,ZIndex=10,TextTransparency=1,Parent=k.searchPill},{TextColor3='ContentColor',FontFace='Font',
PlaceholderColor3='PlaceholderColor'})k:Connect(k.searchInput:GetPropertyChangedSignal'Text',function()if k._searching
then h(k,k.searchInput.Text)end end)k.searchAction=ai.new(k,{name='Search',icon=ag.icons.search,order=4,callback=
function()aj.toggle(k)end})k.searchAction.isLit=function()return k._searching end end return aj end)()end,[22]=function(
)local aa,ab,ac=a(22)local ad return(function(...)local ae={}ae.__index=ae ae.__type='Section'local af,ag,ah,ai,aj,ak=
ac(ab.Parent.Parent.utility.variables),TweenInfo.new(0.32,Enum.EasingStyle.Quart,Enum.EasingDirection.Out),ac(ab.Parent.
Parent.utility.constants),ac(ab.Parent.Parent.utility.flagNames),ac(ab.Parent.Parent.utility.moveable),ac(ab.Parent.
Parent.utility.locale)function ae.new(al,am)am=if typeof(am)=='table'then am else{}local b=(am.collapsed or am.Collapsed
)==true local c=setmetatable({tab=assert(al,'Missing argument #1 (Tab expected)'),window=al.window,collapsed=b,
collapsible=b or(am.collapsible or am.Collapsible)==true,name=am.name or am.Name or'Section',icon=am.icon or am.Icon},ae
)local d=if#c.tab.elements==0 then 0 else 13 c.main=c.window:Create(if c.collapsible then'TextButton'else'Frame',{Size=
UDim2.new(1,-40,0,20+d),BorderSizePixel=0,Name=c.name,BackgroundTransparency=1,Parent=c.tab.tabPage})if c.collapsible
then c.main.Text=''c.main.AutoButtonColor=false c._defaultCollapsed=c.collapsed c.value=c.collapsed c.forgetState=am.
forgetState or am.ForgetState or al.forgetState c.flag=am.flag or am.Flag or('section_'..ai.deriveFlagFromName(c.name))c
.window:_registerControl(c)local e=c.window:Create('Frame',{BackgroundTransparency=1,Size=UDim2.fromOffset(16,16),
LayoutOrder=2,Parent=c.main})c.chevron=c.window:Create('ImageLabel',{Size=UDim2.fromOffset(16,16),BackgroundTransparency
=1,Image='rbxassetid://'..tostring(ah.icons.chevron),ImageTransparency=1,Rotation=if c.collapsed then 0 else 180,Parent=
e},{ImageColor3='ContentColor'})c.window:ConnectFor(c,c.main.MouseButton1Click,function()c:Toggle()end)end if d>0 then c
.window:Create('UIPadding',{PaddingTop=UDim.new(0,d),Parent=c.main})end c.window:Create('UIListLayout',{FillDirection=
Enum.FillDirection.Horizontal,Padding=UDim.new(0,6),SortOrder=Enum.SortOrder.LayoutOrder,VerticalAlignment=Enum.
VerticalAlignment.Top,Parent=c.main})if c.icon then c.iconLabel=c.window:Create('ImageLabel',{Image=c.icon,Size=UDim2.
fromOffset(16,16),BorderSizePixel=0,BackgroundTransparency=1,ImageTransparency=1,Parent=c.main},{ImageColor3=
'ContentColor'})end c.title=c.window:Create('TextLabel',{Text=ak.t(c.name),Size=UDim2.fromOffset(0,16),BorderSizePixel=0
,BackgroundTransparency=1,TextSize=15,AutomaticSize=Enum.AutomaticSize.X,TextXAlignment=Enum.TextXAlignment.Left,
TextWrapped=true,LayoutOrder=1,TextTransparency=1,Parent=c.main},{TextColor3='ContentColor',FontFace='Font'})return c
end function ae._beginFold(al)local am=al.tab local b,c,d=(am.tabPageLayout or am.layout).Padding,{al.main},al.main.Size
.Y.Offset local e=d local function f(g)if g.Visible then table.insert(c,g)e+=b.Offset+g.AbsoluteSize.Y end end local g=
assert(table.find(am.elements,al),'Section is no longer in its container')for h=g+1,#am.elements do local i=am.elements[
h]if i.__type=='Section'then break end f(i.main)if i.descriptor then f(i.descriptor.main)end end local h=Instance.new
'Frame'h.Name='SectionFold'h.BackgroundTransparency=1 h.ClipsDescendants=true h.LayoutOrder=al.main.LayoutOrder h.Size=
UDim2.new(1,0,0,if al.collapsed then e else d)local i=Instance.new'UIListLayout'i.SortOrder=Enum.SortOrder.LayoutOrder i
.HorizontalAlignment=Enum.HorizontalAlignment.Center i.Padding=b i.Parent=h h.Parent=am.tabPage for j,k in c do k.Parent
=h end al._fold={clip=h,rows=c,closed=d,height=e}am._folding=al end function ae._finishFold(al)local am=al._fold if not
am then return end al._fold=nil al.tab._folding=nil am.connection:Disconnect()am.tween:Cancel()am.arrow:Cancel()al.
chevron.Rotation=if al.collapsed then 0 else 180 for b,c in am.rows do if c.Parent==am.clip then c.Parent=al.tab.tabPage
end end am.clip:Destroy()al.tab:_refreshVisibility()end function ae._animateFold(al)local am=al.tab if not al._fold then
if not al.collapsed then am:_refreshVisibility()end al:_beginFold()else al._fold.connection:Disconnect()al._fold.tween:
Cancel()al._fold.arrow:Cancel()end local b=al._fold local c=if al.collapsed then b.closed else b.height local d=af.
tweenService:Create(b.clip,ag,{Size=UDim2.new(1,0,0,c)})b.tween=d b.arrow=af.tweenService:Create(al.chevron,ag,{Rotation
=if al.collapsed then 0 else 180})b.connection=d.Completed:Connect(function()if al._fold==b and b.tween==d then al:
_finishFold()end end)b.arrow:Play()d:Play()end function ae.SetCollapsed(al,am)if al._destroyed or not al.collapsible or
typeof(am)~='boolean'or al.collapsed==am then return end local b=al.tab._folding if b and b~=al then b:_finishFold()end
al.collapsed=am al.value=am if al.window.settings.reducedMotion or al.window.hidden or al.window._loading or al.window.
_searching or not al.main.Visible then al:_finishFold()al.chevron.Rotation=if am then 0 else 180 al.tab:
_refreshVisibility()else al:_animateFold()end al.window:_persist(al)end ae.Set=ae.SetCollapsed function ae.IsCollapsed(
al)return al.collapsed end function ae.Collapse(al)al:SetCollapsed(true)end function ae.Expand(al)al:SetCollapsed(false)
end function ae.Toggle(al)al:SetCollapsed(not al.collapsed)end function ae._setShown(al,am,b)local c=al.window c:
_reveal(al.title,{TextTransparency=if am then 0.6 else 1},b)if al.chevron then c:_reveal(al.chevron,{ImageTransparency=
if am then 0.6 else 1},b)end if al.iconLabel then c:_reveal(al.iconLabel,{ImageTransparency=if am then 0.65 else 1},b)
end end aj(ae)return ae end)()end,[23]=function()local aa,ab,ac=a(23)local ad return(function(...)local ae=ab.Parent.
Parent.utility local af,ag,ah,ai,aj,ak,al,am,b,c=ac(ae.variables),ac(ae.image),ac(ae.locale),ac(ab.Parent.tabSelector),
ac(ab.Parent.search),{},0,0.7,0.95,TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out)local function d(e
)return e.layout.mode=='sidebar'and e.profile~=nil and e.settings.showProfile and af.localPlayer~=nil end local function
e(f,g)local h=af.localPlayer if not h then return end f.profile=f:Create('Frame',{Name='Profile',AnchorPoint=Vector2.
new(0.5,1),Position=UDim2.fromScale(0.5,1),Size=UDim2.new(1,0,0,g.footerHeight),BackgroundTransparency=1,Parent=f.
sidebar})f.profileContainer=f:Create('Frame',{AnchorPoint=Vector2.new(0,0.5),Position=UDim2.new(0,g.rowInset,0.5,0),Size
=UDim2.new(1,-g.rowInset,1,0),BackgroundTransparency=1,Parent=f.profile})f.profileLayout=f:Create('UIListLayout',{
Padding=UDim.new(0,10),FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,
HorizontalAlignment=Enum.HorizontalAlignment.Left,SortOrder=Enum.SortOrder.LayoutOrder,Parent=f.profileContainer})f.
profileAvatar=f:Create('ImageLabel',{Name='Avatar',Image=ag.avatar(h.UserId,function(i)if f.profileAvatar and not f.
unloaded then ag.assign(f.profileAvatar,'Image',i)end end),Size=UDim2.fromOffset(g.avatarSize,g.avatarSize),
BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=0,BackgroundTransparency=1,ImageTransparency=1,Parent=f.
profileContainer})f:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=f.profileAvatar})f.profileLabels=f:Create(
'Frame',{Size=UDim2.fromOffset(50,g.avatarSize),AutomaticSize=Enum.AutomaticSize.X,BackgroundTransparency=1,LayoutOrder=
1,Parent=f.profileContainer})f:Create('UIListLayout',{Padding=UDim.new(0,2),FillDirection=Enum.FillDirection.Vertical,
VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Left,SortOrder=Enum.
SortOrder.LayoutOrder,Parent=f.profileLabels})f.profileName=f:Create('TextLabel',{Text=h.DisplayName,Size=UDim2.
fromOffset(50,16),AutomaticSize=Enum.AutomaticSize.X,BackgroundTransparency=1,TextSize=16,TextXAlignment=Enum.
TextXAlignment.Left,TextTransparency=1,Parent=f.profileLabels},{TextColor3='TitlingColor',FontFace='Font'})f.
profileSubtitle=f:Create('TextLabel',{Text='',Size=UDim2.fromOffset(50,14),AutomaticSize=Enum.AutomaticSize.X,
BackgroundTransparency=1,TextSize=14,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=1,Visible=false,
TextTransparency=1,Parent=f.profileLabels},{TextColor3='TitlingColor',FontFace='Font'})end function ak.build(f,g)f.
sidebar=f:Create('Frame',{Name='Sidebar',AnchorPoint=Vector2.new(0,1),Position=UDim2.fromScale(0,1),Size=UDim2.new(0,g.
railWidth,1,-g.chromeHeight),BackgroundTransparency=1,Visible=false,Parent=f.main})f.tabList=f:Create('ScrollingFrame',{
Name='Tabs',Active=true,Size=UDim2.new(1,0,1,0),BackgroundTransparency=1,BorderSizePixel=0,AutomaticCanvasSize=Enum.
AutomaticSize.Y,CanvasSize=UDim2.new(0,0,0,0),ScrollBarThickness=0,ScrollBarImageTransparency=1,ScrollingDirection=Enum.
ScrollingDirection.Y,ClipsDescendants=true,Parent=f.sidebar})f:Create('UIPadding',{PaddingTop=UDim.new(0,g.railPadding),
PaddingBottom=UDim.new(0,g.railPadding),Parent=f.tabList})f.tabListLayout=f:Create('UIListLayout',{Padding=UDim.new(0,g.
rowSpacing),FillDirection=Enum.FillDirection.Vertical,VerticalAlignment=Enum.VerticalAlignment.Top,HorizontalAlignment=
Enum.HorizontalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent=f.tabList})e(f,g)ak.reflowProfile(f)end
function ak.reflowProfile(f)local g,h=f.layout,d(f)if f.profile then f.profile.Visible=h end f.tabList.Size=UDim2.new(1,
0,1,if h then-g.footerHeight else 0)end function ak.applyWidth(f,g)local h=f.layout f.sidebar.Size=UDim2.new(0,g,1,-h.
chromeHeight)f.elements.Size=UDim2.new(1,-g,1,-h.chromeHeight)f.bottomFade.Size=UDim2.new(1,-g,h.fadeSize.Y.Scale,h.
fadeSize.Y.Offset)aj.railWidth(f,g)local i=g<(h.railWidth::number)for j,k in f.tabs do if not k.neglectSelector then ai.
setRowCollapsed(k,i,h)end end if f.profileContainer then f.profileContainer.Position=UDim2.new(0,if i then 0 else h.
rowInset,0.5,0)f.profileContainer.Size=UDim2.new(1,if i then 0 else-h.rowInset,1,0)f.profileLayout.HorizontalAlignment=
if i then Enum.HorizontalAlignment.Center else Enum.HorizontalAlignment.Left f.profileLabels.Visible=not i end end
function ak.setProfileShown(f,g,h)if not f.profile or not f.profile.Visible then return end local i={[f.profileAvatar]={
ImageTransparency=if g then 0 else 1,BackgroundTransparency=if g then b else 1},[f.profileName]={TextTransparency=if g
then al else 1},[f.profileSubtitle]={TextTransparency=if g then am else 1}}for j,k in i do if h then af.tweenService:
Create(j,h,k):Play()else for l,m in k do j[l]=m end end end end function ak.setProfileEnabled(f,g)if not f.profile then
f.settings.showProfile=g return end if g then f.settings.showProfile=true ak.reflowProfile(f)ak.setProfileShown(f,true,c
)return end ak.setProfileShown(f,false,c)task.delay(c.Time,function()if f.unloaded or f.settings.showProfile then return
end ak.reflowProfile(f)end)f.settings.showProfile=false end function ak.setSubtitle(f,g)if not f.profileSubtitle then
return end local h=if type(g)=='string'and g~=''then ah.resolve(g)else nil f.profileSubtitle.Text=h or''f.
profileSubtitle.Visible=h~=nil end return ak end)()end,[24]=function()local aa,ab,ac=a(24)local ad return(function(...)
local ae={}ae.__index=ae ae.__type='Slider'local af=ab.Parent.Parent.utility local ag,ah,ai,aj,ak,al,am,b,c=ac(af.
valueEvents),ac(af.variables),ac(af.pointerDrag),ac(af.functions),ac(af.odometer),ac(af.moveable),ac(af.lockable),ac(af.
locale),ac(af.HapticEngine)local function d(e)local f=0 while f<6 do local g=e*10^f if math.abs(g-math.round(g))<1e-9
then break end f+=1 end return f end local function e(f,g,h)local i=f[1]+math.round((h-f[1])/g)*g return math.clamp(i,f[
1],f[2])end local f,g,h,i,j,k=TweenInfo.new(0.45,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),TweenInfo.new(
0.3,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),TweenInfo.new(0.3,Enum.EasingStyle.Quint,Enum.EasingDirection
.Out),300,Vector2.new(10,10),Vector2.new(14,14)local function l(m:number):UDim2 return UDim2.new(m,0,1,0)end
local function m():UDim2 return UDim2.new(1,0,0.5,0)end local function n(o:number,p:number,q:number):number return math.
clamp((o-p)/q,0,1)end function ae.new(o,p)p=if typeof(p)=='table'then p else{}local q=setmetatable({tab=assert(o,
'Missing argument #1 (Tab expected)'),window=o.window,name=p.name or p.Name or'Slider',icon=p.icon or p.Icon,description
=p.description or p.Description,forgetState=p.forgetState or p.ForgetState or o.forgetState,range=p.range or p.Range or{
0,100},increment=p.increment or p.Increment or 1,suffix=p.suffix or p.Suffix or'',callback=p.callback or p.Callback or
function()end,dragging=false,minimal=p.minimal or p.Minimal or false,_handleWidth=j.X},ae)assert(typeof(q.range)==
'table'and typeof(q.range[1])=='number'and typeof(q.range[2])=='number',
'A slider range needs two numbers, like { 0, 100 }.')if q.range[1]>q.range[2]then q.range={q.range[2],q.range[1]}end if
q.increment<=0 then q.increment=1 end q.value=if(p.value or p.Value)~=nil then(p.value or p.Value)elseif(p.currentValue
or p.CurrentValue)~=nil then(p.currentValue or p.CurrentValue)else q.range[1]q.value=e(q.range,q.increment,q.value)q.
_decimals=d(q.increment)q.flag=p.flag or p.Flag or(not q.forgetState and aj.deriveFlagFromName(q.name)or nil)q.window:
_registerControl(q)q.main=q.window:Create('Frame',{Size=UDim2.new(1,-20,0,65),BorderSizePixel=0,Name=q.name,
BackgroundColor3=Color3.fromRGB(255,255,255),BackgroundTransparency=1,Parent=q.tab.tabPage},{BackgroundTransparency=
'ElementTransparency'})q.stroke=q.window:StyleElementBody(q.main)q._lastValue=q.value if not q.minimal then q:
_buildLabel()end q.track=q.window:Create('Frame',{AnchorPoint=Vector2.new(1,0.5),Position=UDim2.new(1,-15,0.5,0),Size=
UDim2.fromOffset(222,14),BorderSizePixel=0,BackgroundTransparency=1,Parent=q.main},{BackgroundColor3='SliderBackground'}
)q.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=q.track})q.progress=q.window:Create('Frame',{AnchorPoint
=Vector2.new(0,0.5),Position=UDim2.fromScale(0,0.5),Size=UDim2.fromScale(0,1),BackgroundColor3=Color3.fromRGB(255,255,
255),BorderSizePixel=0,ZIndex=2,BackgroundTransparency=1,Parent=q.track})q.window:Create('UICorner',{CornerRadius=UDim.
new(0,13),Parent=q.progress})q.window:Create('UIGradient',{Offset=Vector2.new(0,0.5),Rotation=2,Transparency=
NumberSequence.new{NumberSequenceKeypoint.new(0,0.85),NumberSequenceKeypoint.new(1,0)},Parent=q.progress},{Color={
'SliderProgress',aj.toColorSequence}})q.progressGlow=q.window:CreateGlow(q.progress,'AccentColor',20,1)q.handle=q.window
:Create('Frame',{AnchorPoint=Vector2.new(0.5,0.5),Position=m(),Size=UDim2.fromOffset(j.X,j.Y),BorderSizePixel=0,ZIndex=
50,BackgroundTransparency=1,Parent=q.progress},{BackgroundColor3='SliderHandle'})q.window:Create('UICorner',{
CornerRadius=UDim.new(0,0),Parent=q.handle})q.handleGlow=q.window:CreateGlow(q.handle,Color3.fromRGB(255,255,255),10,1)q
.handleStroke=q.window:Create('UIStroke',{Transparency=1,Parent=q.handle},{Color='SliderStroke'})q.interact=q.window:
Create('TextButton',{BackgroundTransparency=1,Size=UDim2.fromScale(1,1),Text='',TextTransparency=1,ZIndex=10,Parent=q.
track})q.window:ConnectFor(q,q.main.MouseEnter,function()if not q.window:_interactive()then return end ah.tweenService:
Create(q.track,f,{BackgroundColor3=q.window.theme.SliderBackgroundHover}):Play()end)q.window:ConnectFor(q,q.main.
MouseLeave,function()ah.tweenService:Create(q.track,f,{BackgroundColor3=q.window.theme.SliderBackground}):Play()end)q.
window:ConnectFor(q,q.interact.InputBegan,function(r)if q.dragging then return end if r.UserInputType==Enum.
UserInputType.MouseButton1 or r.UserInputType==Enum.UserInputType.Touch then c.click()q.dragging=true q:_setHeld(true)
ai(q,r,ae._updateFromPointer)end end)if q.description and not q.minimal then q.descriptor=ac(ab.Parent.descriptor).new(q
.tab,{description=q.description})end q.window:ConnectFor(q,q.main:GetPropertyChangedSignal'AbsoluteSize',function()if q.
window.animating or(q.window.hidden and q.window.hasShownOnce)then return end q:_applyLayout()end)q:_applyLayout()if q.
minimal then q.main.Size=UDim2.new(1,-20,0,41)q.track.AnchorPoint=Vector2.new(0.5,0.5)q.track.Position=UDim2.new(0.5,0,
0.5,0)q.track.Size=UDim2.new(1,-30,0,14)end q:_renderProgress()return q end function ae._buildLabel(o)o.container=o.
window:Create('Frame',{AnchorPoint=Vector2.new(0,0.5),Position=UDim2.new(0,20,0.5,0),Size=UDim2.fromOffset(170,33),
BackgroundTransparency=1,BorderSizePixel=0,ZIndex=5,Parent=o.main})o.containerLayout=o.window:Create('UIListLayout',{
Padding=UDim.new(0,2),VerticalAlignment=Enum.VerticalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent=o.
container})o.titleContainer=o.window:Create('Frame',{Size=UDim2.new(1,0,0,16),BackgroundTransparency=1,BorderSizePixel=0
,ZIndex=5,Parent=o.container})o.window:Create('UIListLayout',{Padding=UDim.new(0,5),FillDirection=Enum.FillDirection.
Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent=o.titleContainer}
)o.titleFlex=o.window:Create('UIFlexItem',{FlexMode=Enum.UIFlexMode.None,Parent=o.titleContainer})if o.icon then o.
iconLabel=o.window:Create('ImageLabel',{Image=o.icon,Size=UDim2.fromOffset(16,16),BorderSizePixel=0,
BackgroundTransparency=1,ZIndex=5,ImageTransparency=1,Parent=o.titleContainer},{ImageColor3='ContentColor'})end o.title=
o.window:Create('TextLabel',{Text=b.t(o.name),Size=UDim2.new(1,0,0,16),BorderSizePixel=0,BackgroundTransparency=1,
TextSize=16,TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,RichText=true,LayoutOrder=1,
ZIndex=5,TextTransparency=1,Parent=o.titleContainer},{TextColor3='ContentColor',FontFace='Font'})o.window:Create(
'UIFlexItem',{FlexMode=Enum.UIFlexMode.Shrink,Parent=o.title})o.valueHost=o.window:Create('Frame',{Size=UDim2.new(1,0,0,
16),BackgroundTransparency=1,BorderSizePixel=0,ZIndex=6,LayoutOrder=1,Parent=o.container})o.valueOdo=ak.new(o.window,o.
valueHost,{textSize=15,alignment=Enum.HorizontalAlignment.Left,transparency=1,duration=0.28})o.valueOdo:snap(o:_format(o
.value))end function ae._setMainHeight(o,p)if o._widthManaged then o.main.Size=UDim2.new(o.main.Size.X.Scale,o.main.Size
.X.Offset,0,p)else o.main.Size=UDim2.new(1,-20,0,p)end end function ae._applyLayout(o)if o.minimal then return end local
p=o.main.AbsoluteSize.X local q=if p>0 and p<i then'narrow'else'wide'if o._layoutMode==q then return end o._layoutMode=q
if q=='narrow'then o:_setMainHeight(70)o.container.AnchorPoint=Vector2.new(0,0)o.container.Position=UDim2.new(0,20,0,14)
o.container.Size=UDim2.new(1,-40,0,16)o.containerLayout.FillDirection=Enum.FillDirection.Horizontal o.titleFlex.FlexMode
=Enum.UIFlexMode.Fill o.valueHost.AutomaticSize=Enum.AutomaticSize.X o.valueHost.Size=UDim2.new(0,0,0,16)o.track.
AnchorPoint=Vector2.new(0.5,1)o.track.Position=UDim2.new(0.5,0,1,-14)o.track.Size=UDim2.new(1,-30,0,14)else o:
_setMainHeight(65)o.container.AnchorPoint=Vector2.new(0,0.5)o.container.Position=UDim2.new(0,20,0.5,0)o.container.Size=
UDim2.new(0,170,0,33)o.containerLayout.FillDirection=Enum.FillDirection.Vertical o.titleFlex.FlexMode=Enum.UIFlexMode.
None o.valueHost.AutomaticSize=Enum.AutomaticSize.None o.valueHost.Size=UDim2.new(1,0,0,16)o.track.AnchorPoint=Vector2.
new(1,0.5)o.track.Position=UDim2.new(1,-15,0.5,0)o.track.Size=UDim2.new(0,222,0,14)end end function ae._format(o,p)local
q=string.format('%.'..o._decimals..'f',p)if o.suffix~=''then return q..' '..o.suffix end return q end function ae.
_pillTravel(o)return math.max(o.track.AbsoluteSize.X-(o._handleWidth or j.X),0)end function ae._renderProgress(o,p)local q=o.range[2]-o.range[1]
local r=if q~=0 then math.clamp((o.value-o.range[1])/q,0,1)else 0 local s=l(r)local h=o._handleWidth or j.X local u=UDim2.new(1,h*(0.5-r),0.5,0)if p then ah.tweenService:Create(o.
progress,p,{Size=s}):Play()ah.tweenService:Create(o.handle,p,{Position=u}):Play()else o.progress.Size=s o.handle.Position=u end end function ae._updateFromPointer(o,p)local q=o:_pillTravel()if q
<=0 then return end local r=p or ah.userInputService:GetMouseLocation()local s=n(r.X,o.track.AbsolutePosition.X+o._handleWidth*0.5,q)local
t=e(o.range,o.increment,o.range[1]+s*(o.range[2]-o.range[1]))if t~=o.value then o.value=t if o.valueOdo then o.valueOdo:
snap(o:_format(t))end o._lastValue=t o:_renderProgress(h)ag.changed(o)o:_fireCallback(t)end end function ae._endDrag(o)
if not o.dragging then return end o.dragging=false o:_setHeld(false)if o._dragConnection then o._dragConnection:
Disconnect()o._dragConnection=nil end local p=o.range[2]-o.range[1]o.window:_siaUsed(o,'set',if p>0 then(o.value-o.range
[1])/p else 0)o.window:_persist(o)end function ae._setHeld(o,p)if not p then o:_fireCallback(o.value)end local q=if p
then k else j o._handleWidth=q.X ah.tweenService:Create(o.handle,g,{Size=UDim2.fromOffset(q.X,q.Y),
BackgroundTransparency=0}):Play()ah.tweenService:Create(o.handleStroke,g,{Transparency=if p then 0.3
else 1}):Play()o:_renderProgress(g)end function ae._fireCallback(o,p)o.window:_runGuarded(o,o.callback,p,o.dragging==
true)end function ae.Set(o,p,q)p=e(o.range,o.increment,p)o.value=p if o.valueOdo then o.valueOdo:to(o:_format(p),p>=(o.
_lastValue or p))end o._lastValue=p o:_renderProgress(f)ag.changed(o,q)if not q then o:_fireCallback(p)o.window:
_persist(o)end end local o=TweenInfo.new(0.4,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out,0,false,0.35)function
ae._setShown(p,q,r)local s=p.window if q then s:_revealCommon(p,r)s:_reveal(p.track,{BackgroundTransparency=0},r)s:
_reveal(p.progress,{BackgroundTransparency=0},r)s:_reveal(p.handle,{BackgroundTransparency=0},r)if p.valueOdo then p.
valueOdo:reveal(0.3,r)end s:_reveal(p.progressGlow,{Transparency=math.max(0.55,s.theme.AccentGlow)},r,o)s:_reveal(p.
handleGlow,{Transparency=0.8},r,o)else s:_hideCommon(p,r)s:_reveal(p.track,{BackgroundTransparency=1},r)s:_reveal(p.
progress,{BackgroundTransparency=1},r)s:_reveal(p.handle,{BackgroundTransparency=1},r)if p.valueOdo then p.valueOdo:
reveal(1,r)end s:_reveal(p.progressGlow,{Transparency=1},r,o)s:_reveal(p.handleGlow,{Transparency=1},r,o)end end
function ae._refreshTheme(p)ah.tweenService:Create(p.progressGlow,TweenInfo.new(0.5,Enum.EasingStyle.Quint,Enum.
EasingDirection.Out),{Transparency=math.max(0.55,p.window.theme.AccentGlow)}):Play()end function ae._minWidth(p)if p.
minimal then return 100 end local q=40 if p.icon then q+=22 end q+=aj.textWidth(p.window.theme.Font,16,b.resolve(p.name)
)q+=12 q+=aj.textWidth(p.window.theme.Font,15,p:_format(p.value))return math.max(q,160)end al(ae)am(ae)return ae end)()
end,[25]=function()local aa,ab,ac=a(25)local ad return(function(...)local ae={}ae.__index=ae ae.__type='Statistic'local
af=ab.Parent.Parent.utility local ag,ah,ai,aj,ak,al,am=ac(af.variables),ac(af.functions),ac(af.odometer),ac(af.moveable)
,ac(af.constants),ac(af.locale),ac(af.log)local b,c,d,e=ak.statAccents,NumberSequence.new{NumberSequenceKeypoint.new(0,
0.85),NumberSequenceKeypoint.new(1,0)},41,TweenInfo.new(0.6,Enum.EasingStyle.Exponential)local function f(g)return g.
fill.Keypoints[1].Value end local function g(h)if h>0 then return string.format('+%.1f%%',h)elseif h<0 then return
string.format('%.1f%%',h)else return'0%'end end local function h(i)if typeof(i)~='number'then return tostring(i)end
local j=math.round(math.abs(i))local k=string.format('%.0f',j)local l=k:reverse():gsub('%d%d%d','%0,'):reverse()if l:
sub(1,1)==','then l=l:sub(2)end return if i<0 and j~=0 then'-'..l else l end local function i(j)local k=math.round(j)if
k>0 then return'+'..h(k)elseif k<0 then return h(k)else return'0'end end function ae.new(j,k)k=if typeof(k)=='table'then
k else{}local l=setmetatable({tab=assert(j,'Missing argument #1 (Tab expected)'),window=j.window,name=k.name or k.Name
or'Statistic',icon=k.icon or k.Icon,description=k.description or k.Description,value=if(k.value or k.Value)~=nil then(k.
value or k.Value)else 0,_hasValue=(k.value or k.Value)~=nil,numberEasing=if(k.numberEasing~=nil)then k.numberEasing
elseif k.NumberEasing~=nil then k.NumberEasing else true,changeMode=k.changeMode or k.ChangeMode or'percentage',
changeBaseline=k.changeBaseline or k.ChangeBaseline or'previous',prefix=k.prefix or k.Prefix or'',suffix=k.suffix or k.
Suffix or'',compact=k.compact or k.Compact or j.compact or false,display=(k.display or k.Display or'value'),
_initialValue=if(k.value or k.Value)~=nil then(k.value or k.Value)else nil,_lastChange=0},ae)if l.compact then l:
_buildCompact()else l:_buildFull()end if l.description then if l.compact then am.warn(`0xKun1 UI: a compact stat has no room for a description, ignoring it on '{
l.name}'.`)else l.descriptor=ac(ab.Parent.descriptor).new(l.tab,{description=l.description})end end return l end
function ae._buildFull(j)local k=j.window j.main=k:Create('Frame',{Size=UDim2.new(1,-20,0,90),BorderSizePixel=0,Name=j.
name,ZIndex=5,BackgroundTransparency=1,Parent=j.tab.tabPage},{BackgroundColor3='StatBackground',BackgroundTransparency=
'ElementTransparency'})k:Create('UICorner',{Parent=j.main},{CornerRadius='ElementCornerRadius'})j.stroke=k:Create(
'UIStroke',{Transparency=1,Color=Color3.fromRGB(255,255,255),Parent=j.main},{Transparency='ElementStrokeTransparency'})j
.strokeGradient=k:Create('UIGradient',{Rotation=2,Offset=Vector2.new(0,0.5),Color=b.neutral.stroke,Transparency=c,Parent
=j.stroke})j.titleContainer=k:Create('Frame',{Size=UDim2.new(1,-40,0,32),Position=UDim2.fromOffset(20,15),
BorderSizePixel=0,LayoutOrder=-1,BackgroundTransparency=1,ZIndex=5,Parent=j.main})j.gradientContainer=k:Create('Frame',{
Size=UDim2.fromScale(1,1),Position=UDim2.fromOffset(0,0),BorderSizePixel=0,BackgroundTransparency=1,BackgroundColor3=
Color3.fromRGB(255,255,255),ZIndex=5,Parent=j.main})j.glow=k:CreateGlow(j.main,f(b.neutral),13,1)j.title=k:Create(
'TextLabel',{Text=al.t(j.name),Size=UDim2.fromOffset(300,19),BorderSizePixel=0,BackgroundTransparency=1,TextSize=19,
TextXAlignment=Enum.TextXAlignment.Left,TextWrapped=true,LayoutOrder=1,ZIndex=10,TextTransparency=1,Parent=j.
titleContainer},{TextColor3='ContentColor',FontFace='TitleFont'})j.mainGradient=k:Create('UIGradient',{Rotation=2,Offset
=Vector2.new(0,0.5),Color=b.neutral.fill,Transparency=c,Parent=j.gradientContainer})k:Create('UICorner',{Parent=j.
gradientContainer},{CornerRadius='ElementCornerRadius'})if j.icon then j.iconLabel=k:Create('ImageLabel',{Image=j.icon,
Size=UDim2.fromOffset(32,32),BorderSizePixel=0,BackgroundTransparency=1,ZIndex=10,ImageTransparency=1,Parent=j.
titleContainer},{ImageColor3='ContentColor'})end j.containerLayout=k:Create('UIListLayout',{Padding=UDim.new(0,8),
FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.
HorizontalAlignment.Left,SortOrder=Enum.SortOrder.LayoutOrder,Parent=j.titleContainer})j.valueHost=k:Create('Frame',{
AnchorPoint=Vector2.new(0,1),Position=UDim2.new(0,20,1,-15),Size=UDim2.fromOffset(200,20),BackgroundTransparency=1,
BorderSizePixel=0,ZIndex=10,Parent=j.main})j.changeHost=k:Create('Frame',{AnchorPoint=Vector2.new(1,1),Position=UDim2.
new(1,-20,1,-15),Size=UDim2.fromOffset(200,15),BackgroundTransparency=1,BorderSizePixel=0,ZIndex=10,Parent=j.main})j.
valueOdo=ai.new(k,j.valueHost,{textSize=20,alignment=Enum.HorizontalAlignment.Left,transparency=1})j.valueOdo:snap(j:
_formatValue(j.value))j.changeOdo=ai.new(k,j.changeHost,{textSize=15,alignment=Enum.HorizontalAlignment.Right,
transparency=1})j.changeOdo:snap(j:_formatChange(0))j._accentGradients={j.strokeGradient,j.mainGradient}end function ae.
_buildCompact(j)local k,l=j.window,j.tab.compact or false j.main=k:Create('Frame',{Name=j.name,Size=if l then UDim2.
fromOffset(0,d)else UDim2.new(1,-20,0,d),AutomaticSize=if l then Enum.AutomaticSize.X else Enum.AutomaticSize.None,
ClipsDescendants=true,BorderSizePixel=0,ZIndex=5,BackgroundTransparency=1,Parent=j.tab.tabPage},{BackgroundColor3=
'StatBackground',BackgroundTransparency='ElementTransparency'})k:Create('UICorner',{Parent=j.main},{CornerRadius=
'ElementCornerRadius'})j.stroke=k:Create('UIStroke',{Transparency=1,Color=Color3.fromRGB(255,255,255),Parent=j.main},{
Transparency='ElementStrokeTransparency'})j.strokeGradient=k:Create('UIGradient',{Rotation=2,Offset=Vector2.new(0,0.5),
Color=b.neutral.stroke,Transparency=c,Parent=j.stroke})if l then k:Create('UIFlexItem',{FlexMode=Enum.UIFlexMode.Fill,
Parent=j.main})end k:Create('UIListLayout',{FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.
VerticalAlignment.Center,HorizontalFlex=Enum.UIFlexAlignment.Fill,Parent=j.main})j.card=k:Create('Frame',{AutomaticSize=
Enum.AutomaticSize.X,Size=UDim2.fromOffset(0,d),BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=0,ZIndex=5,
BackgroundTransparency=1,Parent=j.main})k:Create('UICorner',{Parent=j.card},{CornerRadius='ElementCornerRadius'})j.
mainGradient=k:Create('UIGradient',{Rotation=2,Offset=Vector2.new(0,0.5),Color=b.neutral.fill,Transparency=c,Parent=j.
card})k:Create('UIPadding',{PaddingLeft=UDim.new(0,15),PaddingRight=UDim.new(0,15),Parent=j.card})k:Create(
'UIListLayout',{FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,
HorizontalFlex=Enum.UIFlexAlignment.SpaceBetween,Padding=UDim.new(0,10),Parent=j.card})j.titleContainer=k:Create('Frame'
,{AutomaticSize=Enum.AutomaticSize.X,Size=UDim2.fromOffset(0,16),BackgroundTransparency=1,BorderSizePixel=0,LayoutOrder=
0,ZIndex=6,Parent=j.card})k:Create('UIFlexItem',{FlexMode=Enum.UIFlexMode.Shrink,Parent=j.titleContainer})k:Create(
'UIListLayout',{Padding=UDim.new(0,6),FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.
VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Left,SortOrder=Enum.SortOrder.LayoutOrder,Parent=j
.titleContainer})if j.icon then j.iconLabel=k:Create('ImageLabel',{Image=j.icon,Size=UDim2.fromOffset(20,20),
BorderSizePixel=0,BackgroundTransparency=1,LayoutOrder=0,ZIndex=6,ImageTransparency=1,Parent=j.titleContainer},{
ImageColor3='ContentColor'})end j.title=k:Create('TextLabel',{Text=al.t(j.name),Size=UDim2.fromOffset(0,16),
AutomaticSize=Enum.AutomaticSize.X,BorderSizePixel=0,BackgroundTransparency=1,TextSize=16,TextXAlignment=Enum.
TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,LayoutOrder=1,ZIndex=6,TextTransparency=1,Parent=j.
titleContainer},{TextColor3='ContentColor',FontFace='Font'})k:Create('UIFlexItem',{FlexMode=Enum.UIFlexMode.Shrink,
Parent=j.title})j.readoutHost=k:Create('Frame',{AutomaticSize=Enum.AutomaticSize.X,Size=UDim2.fromOffset(0,18),
BackgroundTransparency=1,BorderSizePixel=0,LayoutOrder=1,ZIndex=6,Parent=j.card})j.readoutOdo=ai.new(k,j.readoutHost,{
textSize=17,alignment=Enum.HorizontalAlignment.Right,transparency=1})j.readoutOdo:snap(j.display=='change'and j:
_formatChange(0)or j:_formatValue(j.value))j._accentGradients={j.strokeGradient,j.mainGradient}end function ae.
_setAccent(j,k,l)local m=b[k]j.strokeGradient.Color=m.stroke j.mainGradient.Color=m.fill if j.glow then j.glow.Color=f(m
)end local n,o=if l==1 then 14 elseif l==-1 then-10 else 2,if l==1 then Vector2.new(0.04,0.5)elseif l==-1 then Vector2.
new(-4E-2,0.5)else Vector2.new(0,0.5)for p,q in j._accentGradients do ag.tweenService:Create(q,e,{Rotation=n,Offset=o}):
Play()end end function ae._formatValue(j,k)return j.prefix..h(k)..j.suffix end function ae._formatChange(j,k)if j.
changeMode=='absolute'then return i(k)else return g(k)end end function ae._showValue(j,k,l,m,n)if j.numberEasing and not
n then k:to(j:_formatValue(l),l>=m)else k:snap(j:_formatValue(l))end end function ae._updateFullReadouts(j,k,l,m,n,o,p)j
:_showValue(j.valueOdo,k,l,p)if o then j.changeOdo:snap(o)j._lastChange=0 elseif j.numberEasing and not n then j.
changeOdo:to(j:_formatChange(m),m>=j._lastChange)j._lastChange=m else j.changeOdo:snap(j:_formatChange(m or 0))j.
_lastChange=m or 0 end end function ae._updateCompactReadout(j,k,l,m,n,o,p)if j.display=='change'then if o then j.
readoutOdo:snap(o)j._lastChange=0 elseif j.numberEasing and not n then j.readoutOdo:to(j:_formatChange(m),m>=j.
_lastChange)j._lastChange=m else j.readoutOdo:snap(j:_formatChange(m or 0))j._lastChange=m or 0 end else j:_showValue(j.
readoutOdo,k,l,p)end end function ae.Set(j,k)assert(typeof(k)=='number','Statistic:Set() - value must be a number, got '
..typeof(k))local l,m=j.value,not j._hasValue j.value=k j._hasValue=true if m then j._initialValue=k end local n=if j.
changeBaseline=='initial'then j._initialValue else l local o,p,q,r,s=m or n==k if o then p=0 r='neutral's=0 elseif n==0
then local t,u=if k>0 then'+'else'-',if j.changeMode=='percentage'then'\u{221e}%'else'\u{221e}'q=t..u r=if k>0 then
'positive'else'negative's=if k>0 then 1 else-1 elseif j.changeMode=='percentage'then p=((k-n)/math.abs(n))*100 s=if p>0
then 1 elseif p<0 then-1 else 0 r=if s==1 then'positive'elseif s==-1 then'negative'else'neutral'else p=k-n s=if p>0 then
1 elseif p<0 then-1 else 0 r=if s==1 then'positive'elseif s==-1 then'negative'else'neutral'end j:_setAccent(r,s)if j.
compact then j:_updateCompactReadout(k,l,p,o,q,m)else j:_updateFullReadouts(k,l,p,o,q,m)end end function ae.
ResetBaseline(j,k)local l,m,n=j.value,not j._hasValue,if typeof(k)=='number'then k else j.value j._initialValue=n j.
value=n j._hasValue=true j._lastChange=0 if j.compact then if j.display=='change'then j.readoutOdo:snap(j:_formatChange(
0))else j:_showValue(j.readoutOdo,n,l,m)end else j.changeOdo:snap(j:_formatChange(0))j:_showValue(j.valueOdo,n,l,m)end j
:_setAccent('neutral',0)end function ae._setShown(j,k,l)local m=j.window if j.compact then m:_reveal(j.main,{
BackgroundTransparency=if k then(j.window.theme.ElementTransparency or 0)else 1},l)m:_reveal(j.stroke,{Transparency=if k
then j.window.theme.ElementStrokeTransparency else 1},l)m:_reveal(j.card,{BackgroundTransparency=if k then 0 else 1},l)m
:_reveal(j.title,{TextTransparency=if k then 0 else 1},l)if j.iconLabel then m:_reveal(j.iconLabel,{ImageTransparency=if
k then 0 else 1},l)end j.readoutOdo:reveal(if k then 0 else 1,l)return end if k then m:_revealCommon(j,l)m:_reveal(j.
gradientContainer,{BackgroundTransparency=0},l)m:_reveal(j.glow,{Transparency=0.82},l)j.valueOdo:reveal(0,l)j.changeOdo:
reveal(0,l)else m:_hideCommon(j,l)m:_reveal(j.gradientContainer,{BackgroundTransparency=1},l)m:_reveal(j.glow,{
Transparency=1},l)j.valueOdo:reveal(1,l)j.changeOdo:reveal(1,l)end end function ae._minWidth(j)local k=40 if j.icon then
k+=26 end k+=ah.textWidth(j.window.theme.Font,16,al.resolve(j.name))local l=if j.display=='change'then j:_formatChange(0
)else j:_formatValue(j.value)k+=ah.textWidth(j.window.theme.Font,17,l)return k end aj(ae)return ae end)()end,[26]=
function()local aa,ab,ac=a(26)local ad return(function(...)local ae={}ae.__index=ae ae.__type='Tab'local af=ab.Parent.
Parent.utility local ag,ah,ai,aj,ak,al=ac(af.variables),ac(af.ordering),ac(af.HapticEngine),ac(ab.Parent.search),ac(ab.
Parent.tabSelector),ac(ab.Parent.element)ae._refreshVisibility=al.refreshVisibility local am,b=TweenInfo.new(0.4,Enum.
EasingStyle.Quint,Enum.EasingDirection.Out),TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out)function
ae.new(c,d)d=if typeof(d)=='table'then d else{}local e=d.locked or d.Locked local f=setmetatable({locked=not not e,
_manualLock=not not e,_lockReason=if type(e)=='string'then e else nil,window=assert(c,
'Missing argument #1 (Window expected)'),name=d.name or d.Name,icon=d.icon or d.Icon,neglectSelector=d.neglectSelector
or d.NeglectSelector or false,customOrder=d.customOrder or d.CustomOrder or 0,forgetState=d.forgetState or d.ForgetState
or false,elements={},connections={}},ae)assert(f.name or f.icon,'A tab needs a name or an icon.')if not f.
neglectSelector then ak.build(f,f.window.layout)end f.tabPage=f.window:Create('ScrollingFrame',{Name=f.name,Size=UDim2.
new(1,-20,1,0),Position=UDim2.new(0.5,0,0,68),AnchorPoint=Vector2.new(0.5,0.5),BorderSizePixel=0,BackgroundTransparency=
1,AutomaticCanvasSize=Enum.AutomaticSize.Y,CanvasSize=UDim2.new(0,0,0,0),ScrollBarThickness=0,ScrollingDirection=Enum.
ScrollingDirection.Y,LayoutOrder=f.customOrder or 0,Visible=not f.locked and f.window.elementsLayout~=nil,Parent=f.
window.elements})f.tabPageLayout=f.window:Create('UIListLayout',{Padding=UDim.new(0,7),FillDirection=Enum.FillDirection.
Vertical,VerticalAlignment=Enum.VerticalAlignment.Top,HorizontalAlignment=Enum.HorizontalAlignment.Center,SortOrder=Enum
.SortOrder.LayoutOrder,Parent=f.tabPage})f.window:Create('UIPadding',{PaddingTop=UDim.new(0,10),PaddingBottom=UDim.new(0
,33),Parent=f.tabPage})if not f.neglectSelector then table.insert(f.connections,f.window:Connect(f.topbarItemInteract.
MouseButton1Click,function()if f.locked then if f._lockReason then f.window:Toast{title=f._lockReason}end return end ai.
click()f:Select()end))table.insert(f.connections,f.window:Connect(f.topbarItemInteract.MouseEnter,function()if not f.
window:_interactive()then return end if f.window.selectedTab~=f then f:_applyVisual('hover',b)f:_spinGradients()end end)
)table.insert(f.connections,f.window:Connect(f.topbarItemInteract.MouseLeave,function()if f.window.selectedTab~=f then f
:_applyVisual('unselected',b)end end))end return f end function ae._applyVisual(c,d,e)if c.neglectSelector or not c.
topbarItem then return end if c.locked and d~='hidden'then d='locked'end local f=ak.states[c.window.layout.mode][d]if
not f then return end ak.applyVisual(c,f,if c.window.settings.reducedMotion then nil else e)end function ae.
_spinGradients(c)if c.neglectSelector or c.locked or c.window.settings.reducedMotion then return end local d=TweenInfo.
new(0.7,Enum.EasingStyle.Quint,Enum.EasingDirection.Out)for e,f in{c.topbarItemGradient,c.topbarItemStrokeGradient}do f.
Rotation=-270 ag.tweenService:Create(f,d,{Rotation=90}):Play()end end local function c(d)d.selectedTab=nil for e,f in d.
tabs do if not f.neglectSelector and not f.locked then f:Select()return end end d:_jumpTo(d.searchPage)end function ae.
_refreshLock(d)local e=d._manualLock or d._enabled==false if d.locked==e or not d.tabPage then return end d.locked=e
local f=d.window d.tabPage.Visible=not e and f.elementsLayout~=nil local g=f._recordingKeybind if e and g and g.tab==d
then g:_stopRecording()end if e and f.selectedTab==d then c(f)elseif not e and not f.selectedTab and not d.
neglectSelector then d:Select()end aj.regroup(f)if f:_interactive()and not(f._searching and f.layout.mode=='top')then d:
_applyVisual(if f.selectedTab==d then'selected'else'unselected',am)end end function ae.Lock(d,e)d._manualLock=true d.
_lockReason=e d:_refreshLock()end function ae.Unlock(d)d._manualLock=false d._lockReason=nil d:_refreshLock()end
function ae.SetEnabled(d,e)d._enabled=e d:_refreshLock()end function ae.IsLocked(d)return d.locked end function ae.
Select(d,e)if d.locked or not d.tabPage then return end if d.window._sia then d.window._sia:tab(table.find(d.window.tabs
,d)or 0)end if d.window._searching then aj.close(d.window,{showTabs=true,jumpTo=false})end d.window.selectedTab=d d.
window:_jumpTo(d.tabPage)local f=e or not d.window:_interactive()if not d.neglectSelector and not f then d:_applyVisual(
'selected',am)end for g,h in d.window.tabs do if h~=d.window.selectedTab then h:Deselect(f)end end if d~=d.window.
rfSettings and d.window.settingsAction and not f then ag.tweenService:Create(d.window.settingsAction.iconLabel,TweenInfo
.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{ImageTransparency=0.6}):Play()end end function ae.Deselect(d
,e)if not d.neglectSelector and not e then d:_applyVisual('unselected',am)end end function ae._register(d,e,f,g)table.
insert(d.elements,e)if g then d.window:_siaElement(e,g)end ah(e,#d.elements*10)al.attach(e,f)d.window:_restoreLate(e)if
not d.window.hidden then e:_setShown(true,not d.window.settings.reducedMotion)end return e end function ae.CreateButton(
d,e)return d:_register(ac(ab.Parent.button).new(d,e),e,'button')end function ae.CreateToggle(d,e)return d:_register(ac(
ab.Parent.toggle).new(d,e),e,'toggle')end function ae.CreateSwitch(d,e)return d:CreateToggle(e)end function ae.
CreateSection(d,e)local f=d:_register(ac(ab.Parent.section).new(d,e),e)if d.window._sia then d.window._sia:section(d.
window:_siaTab(d),e and(e.name or e.Name))end return f end function ae.CreateText(d,e)return d:_register(ac(ab.Parent.
text).new(d,e),e)end function ae.CreateDivider(d,e)return d:_register(ac(ab.Parent.divider).new(d,e),e)end function ae.
CreateProgress(d,e)return d:_register(ac(ab.Parent.progress).new(d,e),e)end function ae.CreateConsole(d,e)return d:
_register(ac(ab.Parent.console).new(d,e),e)end function ae.CreateStat(d,e)return d:_register(ac(ab.Parent.stat).new(d,e)
,e)end function ae.CreateSlider(d,e)return d:_register(ac(ab.Parent.slider).new(d,e),e,'slider')end function ae.
CreateDropdown(d,e)return d:_register(ac(ab.Parent.dropdown).new(d,e),e,'dropdown')end function ae.CreateInput(d,e)
return d:_register(ac(ab.Parent.input).new(d,e),e,'input')end function ae.CreateKeybind(d,e)return d:_register(ac(ab.
Parent.keybind).new(d,e),e,'keybind')end function ae.CreateColorPicker(d,e)return d:_register(ac(ab.Parent.colorpicker).
new(d,e),e,'colorpicker')end function ae.CreateGroup(d,e)return d:_register(ac(ab.Parent.group).new(d,e),e)end function
ae.CreateCustom(d,e)return d:_register(ac(ab.Parent.custom).new(d,e),e)end function ae._moveElement(d,e,f)if d.window.
_searching then aj.close(d.window)end local g=table.find(d.elements,e)if not g then return end table.remove(d.elements,g
)f=math.clamp(f,1,#d.elements+1)table.insert(d.elements,f,e)for h,i in d.elements do ah(i,h*10)end d:_refreshVisibility(
)end function ae.Remove(d)local e=d.window if e._searching then aj.close(e,{showTabs=true,jumpTo=e.selectedTab and e.
selectedTab.tabPage})end local f=table.find(e.tabs,d)if f then table.remove(e.tabs,f)end if e.selectedTab==d then c(e)
end al.teardown(e,d.elements)for g,h in d.connections do e:Disconnect(h)end d.connections={}if d.topbarItem then e:
DestroySubtree(d.topbarItem)end if d.tabPage then e:DestroySubtree(d.tabPage)end d.topbarItem=nil d.tabPage=nil d.
elements={}end return ae end)()end,[27]=function()local aa,ab,ac=a(27)local ad return(function(...)local ae={}ae.__index
=ae ae.__type='TabSection'local af,ag,ah,ai,aj=ac(ab.Parent.Parent.utility.locale),ac(ab.Parent.Parent.utility.log),20,6
,3 local function ak(al)for am,b in al.tabs do if not b.neglectSelector then return true end end return#al.tabSections>0
end function ae.new(al,am)am=if typeof(am)=='table'then am else{}local b=setmetatable({window=assert(al,
'Missing argument #1 (Window expected)'),name=am.name or am.Name or'Section',icon=am.icon or am.Icon},ae)if al.layout.
mode~='sidebar'then if not al._warnedTabSection then al._warnedTabSection=true ag.warn
[[0xKun1 UI: Window:CreateSection needs the sidebar layout; it does nothing on the top strip.]]end b.inert=true return b
end b.main=al:Create('Frame',{Name=b.name,Size=UDim2.new(1,-ah*2,0,0),AutomaticSize=Enum.AutomaticSize.Y,
BackgroundTransparency=1,BorderSizePixel=0,Visible=false,Parent=al.tabList})b.padding=al:Create('UIPadding',{PaddingTop=
UDim.new(0,if ak(al)then ai else 0),PaddingBottom=UDim.new(0,aj),Parent=b.main})al:Create('UIListLayout',{FillDirection=
Enum.FillDirection.Horizontal,Padding=UDim.new(0,6),SortOrder=Enum.SortOrder.LayoutOrder,HorizontalAlignment=Enum.
HorizontalAlignment.Left,VerticalAlignment=Enum.VerticalAlignment.Top,Parent=b.main})if b.icon then b.iconLabel=al:
Create('ImageLabel',{Image=b.icon,Size=UDim2.fromOffset(16,16),BackgroundTransparency=1,BorderSizePixel=0,LayoutOrder=0,
ImageTransparency=1,Parent=b.main},{ImageColor3='ContentColor'})end b.title=al:Create('TextLabel',{Text=af.t(b.name),
Size=UDim2.fromOffset(0,15),AutomaticSize=Enum.AutomaticSize.X,BackgroundTransparency=1,BorderSizePixel=0,TextSize=15,
TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Bottom,TextWrapped=true,LayoutOrder=1,
TextTransparency=1,Parent=b.main},{TextColor3='ContentColor',FontFace='Font'})return b end function ae._setShown(al,am,b
)if not al.main then return end local c=al.window c:_reveal(al.title,{TextTransparency=if am then 0.6 else 1},b)if al.
iconLabel then c:_reveal(al.iconLabel,{ImageTransparency=if am then 0.65 else 1},b)end end function ae._setVisible(al,am
)if al.main then al.main.Visible=am end end function ae.Remove(al)local am=table.find(al.window.tabSections,al)if am
then table.remove(al.window.tabSections,am)end al.window:DestroySubtree(al.main)al.main=nil end return ae end)()end,[28]
=function()local aa,ab,ac=a(28)local ad return(function(...)local ae=ab.Parent.Parent.utility local af,ag,ah,ai=ac(ae.
variables),ac(ae.functions),ac(ae.locale),{}local function aj(ak:string?):string if type(ak)~='string'or ak==''then
return'?'end local al=utf8.offset(ak,2)local am=if al then string.sub(ak,1,al-1)else ak return string.upper(am)end ai.
states={top={selected={background=0,stroke=0,content=0},hover={background=0.4,stroke=0.3,content=0.3},unselected={
background=0.8,stroke=0.65,content=0.5},locked={background=0.92,stroke=0.85,content=0.75},hidden={background=1,stroke=1,
content=1}},sidebar={selected={background=0.9,stroke=0.5,content=0,shadow=0.8,overlay=0.60},hover={background=0.9,stroke=0.8,content=0.3,shadow=1,overlay=0.60},unselected={background=1,stroke=1,content=0.5,shadow=1,overlay=0.68},locked={background=1,stroke=1,content=0.75,shadow=1,overlay=1},hidden={background=1,stroke=1,content=1,shadow=1,overlay=1}}}local function ak(al,am,b)al.topbarItemGradient=al.window:Create(
'UIGradient',{Rotation=90,Parent=am},{Color={'TabBackground',ag.toColorSequence}})al.topbarItemStrokeGradient=al.window:
Create('UIGradient',{Rotation=90,Parent=b},{Color={'TabStroke',ag.toColorSequence}})end local function al(am,b,c)if c
and not am.icon then am.topbarItemInitial=am.window:Create('TextLabel',{ZIndex=5,Text=aj(am.name),Size=UDim2.fromOffset(b,b),
BorderSizePixel=0,BackgroundTransparency=1,TextSize=b-4,TextXAlignment=Enum.TextXAlignment.Center,TextYAlignment=Enum.
TextYAlignment.Center,Visible=false,TextTransparency=1,Parent=am.topbarItemContainer},{TextColor3='TabColor',FontFace=
'Font'})end if am.icon then am.topbarItemIcon=am.window:Create('ImageLabel',{ZIndex=5,Image=am.icon,Size=UDim2.fromOffset(b,b),
BorderSizePixel=0,BackgroundTransparency=1,ImageTransparency=1,Parent=am.topbarItemContainer},{ImageColor3='TabColor'})
end if am.name then am.topbarItemTitle=am.window:Create('TextLabel',{ZIndex=5,Text=ah.t(am.name),Size=UDim2.fromOffset(0,16),
BorderSizePixel=0,BackgroundTransparency=1,TextSize=16,AutomaticSize=Enum.AutomaticSize.XY,TextXAlignment=Enum.
TextXAlignment.Left,TextWrapped=true,LayoutOrder=1,TextTransparency=1,Parent=am.topbarItemContainer},{TextColor3=
'TabColor',FontFace='Font'})end end local function am(b)b.topbarItem=b.window:Create('Frame',{Name=b.name,Size=UDim2.
fromOffset(0,34),AutomaticSize=Enum.AutomaticSize.X,BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=0,
BackgroundTransparency=1,Visible=false,LayoutOrder=b.customOrder or 0,Parent=b.window.tabList})b.topbarItemInteract=b.
window:Create('TextButton',{Active=false,BackgroundTransparency=1,Size=UDim2.fromScale(1,1),BorderSizePixel=0,Text='',
TextTransparency=1,Parent=b.topbarItem})b.window:Create('UICorner',{Parent=b.topbarItem},{CornerRadius=
'PillCornerRadius'})b.topbarItemStroke=b.window:Create('UIStroke',{ApplyStrokeMode=Enum.ApplyStrokeMode.Border,Color=
Color3.fromRGB(255,255,255),Transparency=1,Parent=b.topbarItem})ak(b,b.topbarItem,b.topbarItemStroke)b.
topbarItemContainer=b.window:Create('Frame',{Size=UDim2.fromOffset(0,34),AutomaticSize=Enum.AutomaticSize.X,
BackgroundTransparency=1,BorderSizePixel=0,Parent=b.topbarItem})b.window:Create('UIPadding',{PaddingLeft=UDim.new(0,13),
PaddingRight=UDim.new(0,14),Parent=b.topbarItemContainer})b.topbarItemLayout=b.window:Create('UIListLayout',{Padding=
UDim.new(0,6),FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,
HorizontalAlignment=Enum.HorizontalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent=b.topbarItemContainer})
al(b,16,false)end local function b(c,d)c.topbarItem=c.window:Create('Frame',{Name=c.name,Size=UDim2.new(1,-d.rowInset*2,
0,d.rowHeight),BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=0,BackgroundTransparency=1,Visible=false,
LayoutOrder=c.customOrder or 0,Parent=c.window.tabList})c.topbarItemInteract=c.window:Create('TextButton',{Active=false,
BackgroundTransparency=1,Size=UDim2.fromScale(1,1),BorderSizePixel=0,Text='',TextTransparency=1,Parent=c.topbarItem})c.
window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=c.topbarItem})c.topbarItemStroke=c.window:
Create('UIStroke',{ApplyStrokeMode=Enum.ApplyStrokeMode.Border,Color=Color3.fromRGB(255,255,255),Transparency=1,Parent=c
.topbarItem})ak(c,c.topbarItem,c.topbarItemStroke)if type(__kun1BlobAsset)=='string' and not c.topbarItem:FindFirstChild('CardBlur',true) then local _twrap=c.window:Create('Frame',{Name='CardBlurWrap',Size=UDim2.fromOffset(0,0),BackgroundTransparency=1,BorderSizePixel=0,LayoutOrder=-1000000,Parent=c.topbarItem})local _tcb=c.window:Create('ImageLabel',{Name='CardBlur',Image='',BackgroundColor3=Color3.fromRGB(3,8,9),BackgroundTransparency=1,BorderSizePixel=0,Size=UDim2.fromOffset(0,0),Position=UDim2.fromOffset(0,0),AnchorPoint=Vector2.new(0,0),ZIndex=1,Parent=_twrap})c.window:Create('UICorner',{Parent=_tcb},{CornerRadius='ElementCornerRadius'})local _tsync=function()local _td=c.topbarItem.AbsolutePosition-_twrap.AbsolutePosition _tcb.Size=UDim2.fromOffset(c.topbarItem.AbsoluteSize.X,c.topbarItem.AbsoluteSize.Y)_tcb.Position=UDim2.fromOffset(_td.X,_td.Y)end c.window:Connect(c.topbarItem:GetPropertyChangedSignal('AbsoluteSize'),_tsync)c.window:Connect(c.topbarItem:GetPropertyChangedSignal('AbsolutePosition'),_tsync)c.window:Connect(_twrap:GetPropertyChangedSignal('AbsolutePosition'),_tsync)_tsync()end c.topbarItemShadow=c.window:Create('UIShadow',{BlurRadius=UDim.new(0,
20),Color=Color3.fromRGB(255,255,255),Offset=UDim2.new(0,0,0,-15),Spread=UDim2.new(0,10,0,-30),ZIndex=-1,Transparency=1,
Parent=c.topbarItem})c.topbarItemContainer=c.window:Create('Frame',{Size=UDim2.new(1,-d.rowPadding,0,24),Position=UDim2.
new(0,d.rowPadding,0.5,0),AnchorPoint=Vector2.new(0,0.5),BackgroundTransparency=1,BorderSizePixel=0,Parent=c.topbarItem}
)c.topbarItemLayout=c.window:Create('UIListLayout',{Padding=UDim.new(0,d.rowContentSpacing),FillDirection=Enum.
FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.
Left,SortOrder=Enum.SortOrder.LayoutOrder,Parent=c.topbarItemContainer})al(c,d.rowIconSize,true)end function ai.build(c,
d)if d.mode=='sidebar'then b(c,d)else am(c)end end function ai.setRowCollapsed(c,d,e)if e.mode~='sidebar'or not c.
topbarItem then return end if c.topbarItemTitle then c.topbarItemTitle.Visible=not d end if c.topbarItemInitial then c.
topbarItemInitial.Visible=d end local f=if d then 0 else e.rowPadding c.topbarItemContainer.Size=UDim2.new(1,-f,0,24)c.
topbarItemContainer.Position=UDim2.new(0,f,0.5,0)c.topbarItemLayout.HorizontalAlignment=if d then Enum.
HorizontalAlignment.Center else Enum.HorizontalAlignment.Left end function ai.applyVisual(c,d,e)local f={[c.topbarItem]=
{BackgroundTransparency=d.background},[c.topbarItemStroke]={Transparency=d.stroke}}if c.topbarItemIcon then f[c.
topbarItemIcon]={ImageTransparency=d.content}end if c.topbarItemTitle then f[c.topbarItemTitle]={TextTransparency=d.
content}end if c.topbarItemInitial then f[c.topbarItemInitial]={TextTransparency=d.content}end if c.topbarItemShadow and
d.shadow then f[c.topbarItemShadow]={Transparency=d.shadow}end local _tc=c.topbarItem:FindFirstChild('CardBlur',true)if _tc then f[_tc]={BackgroundTransparency=d.overlay or 1}end for g,h in f do if e then af.tweenService:Create(g,e,h):
Play()else for i,j in h do g[i]=j end end end end return ai end)()end,[29]=function()local aa,ab,ac=a(29)local ad return
(function(...)local ae={}ae.__index=ae ae.__type='Tag'local af=ab.Parent.Parent.utility local ag,ah,ai,aj,ak=ac(af.
variables),ac(af.functions),ac(af.image),Color3.fromRGB(255,175,15),TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.
EasingDirection.Out)function ae.new(al,am)am=if typeof(am)=='table'then am else{}local b=setmetatable({window=assert(al,
'Missing argument #1 (Window expected)'),text=am.text or am.Text or am.title or am.Title,icon=am.icon or am.Icon,color=
am.color or am.Color or aj},ae)assert(b.icon or(b.text and b.text~=''),'A Tag requires an icon, text, or both.')b.main=b
.window:Create('Frame',{Name='Tag',Size=UDim2.fromOffset(10,24),AutomaticSize=Enum.AutomaticSize.X,BackgroundColor3=b.
color,BorderSizePixel=0,LayoutOrder=am.order or am.Order or 0,BackgroundTransparency=1,Parent=b.window.tagContainer})b.
window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=b.main})b.window:Create('UIPadding',{PaddingLeft=UDim.new(0,
10),PaddingRight=UDim.new(0,10),Parent=b.main})b.window:Create('UIListLayout',{Padding=UDim.new(0,5),FillDirection=Enum.
FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent=b.
main})local c=ah.contrastColor(b.color)b.iconLabel=b.window:Create('ImageLabel',{Name='Icon',Image=b.icon or'',
ImageColor3=c,Size=UDim2.fromOffset(16,16),BackgroundTransparency=1,Visible=b.icon~=nil,ZIndex=5,ImageTransparency=1,
Parent=b.main})b.title=b.window:Create('TextLabel',{Name='Title',AnchorPoint=Vector2.new(0,0.5),Size=UDim2.fromOffset(10
,15),AutomaticSize=Enum.AutomaticSize.X,BackgroundTransparency=1,Text=b.text or'',TextColor3=c,TextSize=15,
TextXAlignment=Enum.TextXAlignment.Left,TextWrapped=true,RichText=true,Visible=b.text~=nil and b.text~='',LayoutOrder=1,
ZIndex=5,TextTransparency=1,Parent=b.main},{FontFace='Font'})b.window.tagContainer.Visible=true if not b.window.hidden
then b:_setShown(true,ak)end return b end function ae._setShown(al,am,b)local c,d=if am then 0 else 1,if typeof(b)==
'TweenInfo'then b elseif b then ak else nil if d then ag.tweenService:Create(al.main,d,{BackgroundTransparency=c}):Play(
)ag.tweenService:Create(al.iconLabel,d,{ImageTransparency=c}):Play()ag.tweenService:Create(al.title,d,{TextTransparency=
c}):Play()else al.main.BackgroundTransparency=c al.iconLabel.ImageTransparency=c al.title.TextTransparency=c end end
function ae.SetColor(al,am)al.color=am local b=ah.contrastColor(am)ag.tweenService:Create(al.main,ak,{BackgroundColor3=
am}):Play()ag.tweenService:Create(al.iconLabel,ak,{ImageColor3=b}):Play()ag.tweenService:Create(al.title,ak,{TextColor3=
b}):Play()end function ae.SetText(al,am)al.text=am al.title.Text=am or''al.title.Visible=am~=nil and am~=''end function
ae.SetIcon(al,am)al.icon=am ai.assign(al.iconLabel,'Image',am)al.iconLabel.Visible=am~=nil end function ae.Set(al,am)if
am.color or am.Color then al:SetColor(am.color or am.Color)end if am.text or am.Text or am.title or am.Title then al:
SetText(am.text or am.Text or am.title or am.Title)end if am.icon~=nil or am.Icon~=nil then al:SetIcon(am.icon or am.
Icon)end end function ae.Remove(al)al.window:DestroySubtree(al.main)local am=table.find(al.window.tags,al)if am then
table.remove(al.window.tags,am)end if#al.window.tags==0 then al.window.tagContainer.Visible=false end end return ae end
)()end,[30]=function()local aa,ab,ac=a(30)local ad return(function(...)local ae={}ae.__index=ae ae.__type='Text'local af
,ag,ah,ai,aj=ac(ab.Parent.Parent.utility.moveable),ac(ab.Parent.Parent.utility.locale),16,14,0.45 function ae.new(ak,al)
al=if typeof(al)=='table'then al else{}local am=setmetatable({tab=assert(ak,'Missing argument #1 (Tab expected)'),window
=ak.window,name=tostring(al.name or al.Name or''),text=tostring(al.text or al.Text or''),icon=al.icon or al.Icon},ae)am.
main=am.window:Create('Frame',{Size=UDim2.new(1,-20,0,0),AutomaticSize=Enum.AutomaticSize.Y,BorderSizePixel=0,Name=if am
.name~=''then am.name else'Text',BackgroundColor3=Color3.fromRGB(255,255,255),BackgroundTransparency=1,Parent=am.tab.
tabPage},{BackgroundTransparency='ElementTransparency'})am.stroke=am.window:StyleElementBody(am.main)am.window:Create(
'UIPadding',{PaddingTop=UDim.new(0,14),PaddingBottom=UDim.new(0,14),PaddingLeft=UDim.new(0,20),PaddingRight=UDim.new(0,
20),Parent=am.main})am.window:Create('UIListLayout',{Padding=UDim.new(0,6),SortOrder=Enum.SortOrder.LayoutOrder,Parent=
am.main})am.titleRow=am.window:Create('Frame',{Name='Title',Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,
BorderSizePixel=0,BackgroundTransparency=1,LayoutOrder=1,Parent=am.main})am.window:Create('UIListLayout',{FillDirection=
Enum.FillDirection.Horizontal,Padding=UDim.new(0,6),SortOrder=Enum.SortOrder.LayoutOrder,VerticalAlignment=Enum.
VerticalAlignment.Top,Parent=am.titleRow})if am.icon then am.iconLabel=am.window:Create('ImageLabel',{ZIndex=5,Image=am.icon,Size
=UDim2.fromOffset(16,16),BorderSizePixel=0,BackgroundTransparency=1,ImageTransparency=1,Parent=am.titleRow},{ImageColor3
='ContentColor'})end am.title=am.window:Create('TextLabel',{ZIndex=5,Text=ag.t(am.name),Size=UDim2.new(1,if am.icon then-22 else
0,0,0),AutomaticSize=Enum.AutomaticSize.Y,BorderSizePixel=0,BackgroundTransparency=1,RichText=true,TextSize=ah,
TextWrapped=true,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=1,TextTransparency=1,Parent=am.titleRow},{
TextColor3='TitlingColor',FontFace='Font'})am.body=am.window:Create('TextLabel',{ZIndex=5,Text=ag.t(am.text),Size=UDim2.new(1,0,0
,0),AutomaticSize=Enum.AutomaticSize.Y,BorderSizePixel=0,BackgroundTransparency=1,RichText=true,TextSize=ai,TextWrapped=
true,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=2,TextTransparency=1,Parent=am.main},{TextColor3='ContentColor'
,FontFace='Font'})am:_applyPresence()return am end function ae._applyPresence(ak)ak.titleRow.Visible=ak.name~=''or ak.
icon~=nil ak.body.Visible=ak.text~=''end function ae.Set(ak,al)ak.text=tostring(al)ak.window:_bindLocale(ak.body,'Text',
ak.text)ak:_applyPresence()end function ae.SetTitle(ak,al)ak.name=tostring(al)ak.window:_bindLocale(ak.title,'Text',ak.
name)ak:_applyPresence()end function ae._setShown(ak,al,am)if al then ak.window:_revealCommon(ak,am)else ak.window:
_hideCommon(ak,am)end ak.window:_reveal(ak.body,{TextTransparency=if al then aj else 1},am)end af(ae)return ae end)()end
,[31]=function()local aa,ab,ac=a(31)local ad return(function(...)local ae={}ae.__index=ae ae.__type='Toast'local af=ab.
Parent.Parent.utility local ag,ah,ai,aj,ak,al,am,b,c,d,e,f,g,h,i,j,k,l,m,n,o,p,q,r=ac(af.variables),ac(af.functions),ac(
af.constants),ac(af.image),ac(af.HapticEngine),TweenInfo.new(0.6,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),
TweenInfo.new(0.6,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),TweenInfo.new(0.4,Enum.EasingStyle.Exponential,
Enum.EasingDirection.Out),TweenInfo.new(0.3,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),TweenInfo.new(0.6,
Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),24,32,18,18,10,28,12,8,140,320,6,UDim2.new(0.5,0,0.5,-180),UDim2.
new(0.5,0,0.5,180),UDim2.new(0.5,0,0.5,0)local function s(t)return math.clamp(#t*0.06+3,3,9)end local function t(u)if
type(u)=='number'then return'rbxassetid://'..tostring(u)end return u end function ae.new(u,v,w)v=if typeof(v)=='table'
then v else{}local x=setmetatable({window=assert(u,'Missing argument #1 (Window expected)'),title=v.title or v.Title or
'',subtitle=v.subtitle or v.Subtitle,icon=v.icon or v.Icon,avatar=v.avatar or v.Avatar,minWidth=v.minWidth or v.MinWidth
,subtitleAbove=v.subtitleAbove or v.SubtitleAbove or false,position=v.position or'Top',_hovered=false,_dismissed=false},
ae)x.duration=v.duration or v.Duration or s(x.title..(x.subtitle or''))local y=x.avatar~=nil and x.avatar~=0 local z=y
or(x.icon~=nil and x.icon~=0 and x.icon~='')x._iconImage=if y then aj.avatar(x.avatar,function(A)if x.iconLabel and not
x._dismissed and x.main.Parent then aj.assign(x.iconLabel,'Image',A)end end)elseif z then t(x.icon)else nil x._iconSize=
if y then f else e x._leftPad=if y then i else g x._rightPad=if y then j else h x._minWidth=math.clamp(x.minWidth or 0,m
,n)local A=x.subtitle~=nil and x.subtitle~=''x.main=x.window:Create('Frame',{Name='Toast',BackgroundTransparency=1,Size=
UDim2.new(0,0,0,0),BorderSizePixel=0,ZIndex=ai.zIndex.toast,Parent=w or x.window.toasts})x.window:Create('UIPadding',{
PaddingTop=UDim.new(0,l),Parent=x.main})x.body=x.window:Create('Frame',{BackgroundColor3=Color3.fromRGB(255,255,255),
Size=UDim2.new(1,0,1,0),Position=if x.position=='Bottom'then q else p,AnchorPoint=Vector2.new(0.5,0.5),Active=true,
BorderSizePixel=0,ZIndex=ai.zIndex.toast,BackgroundTransparency=1,Parent=x.main})x.window:Create('UIGradient',{Rotation=
270,Offset=Vector2.new(0,-0.1),Parent=x.body},{Color={'WindowColor',ah.toColorSequence}})x.window:Create('UICorner',{
CornerRadius=UDim.new(0,0),Parent=x.body})x.stroke=x.window:Create('UIStroke',{Transparency=1,Parent=x.body},{Color=
'SurfaceStroke'})x.shadow=x.window:CreateGlow(x.body,'ShadowColor',20,1)x.window:Create('UIPadding',{PaddingLeft=UDim.
new(0,x._leftPad),PaddingRight=UDim.new(0,x._rightPad),Parent=x.body})x.window:Create('UIListLayout',{FillDirection=Enum
.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.
Left,SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,k),Parent=x.body})if z then x.iconLabel=x.window:Create(
'ImageLabel',{Image=x._iconImage,Size=UDim2.fromOffset(x._iconSize,x._iconSize),BackgroundColor3=Color3.fromRGB(255,255,
255),BorderSizePixel=0,LayoutOrder=1,ZIndex=ai.zIndex.toastContent,BackgroundTransparency=1,ImageTransparency=1,Parent=x
.body},if y then nil else{ImageColor3='ContentColor'})x.window:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=x.
iconLabel})end x.container=x.window:Create('Frame',{AutomaticSize=Enum.AutomaticSize.X,Size=UDim2.fromOffset(0,A and 32
or 16),BackgroundTransparency=1,BorderSizePixel=0,LayoutOrder=2,ZIndex=ai.zIndex.toastContent,Parent=x.body})x.window:
Create('UIListLayout',{FillDirection=Enum.FillDirection.Vertical,VerticalAlignment=Enum.VerticalAlignment.Center,
SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,1),Parent=x.container})x.titleLabel=x.window:Create('TextLabel',
{Text=x.title,AutomaticSize=Enum.AutomaticSize.X,Size=UDim2.fromOffset(0,16),BackgroundTransparency=1,TextSize=16,
TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=if x.subtitleAbove then 2 else 1,ZIndex=ai.zIndex.toastContent,
TextTransparency=1,Parent=x.container},{TextColor3='ContentColor',FontFace='TitleFont'})if A then x.subtitleLabel=x.
window:Create('TextLabel',{Text=x.subtitle,AutomaticSize=Enum.AutomaticSize.X,Size=UDim2.fromOffset(0,14),
BackgroundTransparency=1,TextSize=14,TextXAlignment=Enum.TextXAlignment.Left,LayoutOrder=if x.subtitleAbove then 1 else
2,ZIndex=ai.zIndex.toastContent,TextTransparency=1,Parent=x.container},{TextColor3='ContentColor',FontFace='Font'})end x
.window._toastCount=(x.window._toastCount or 0)+1 x.main.LayoutOrder=-x.window._toastCount local B=x.window._liveToasts
if not B then B={}x.window._liveToasts=B end local C=B[x.main.Parent]if not C then C={}B[x.main.Parent]=C end x._live=C
table.insert(C,x)while#C>o do local D=table.remove(C,1)if D and D~=x then task.spawn(D._dismiss,D)end end x._connections
={x.window:Connect(x.body.MouseEnter,function()x._hovered=true end),x.window:Connect(x.body.MouseLeave,function()x.
_hovered=false end),x.window:Connect(x.body.InputBegan,function(D)if D.UserInputType==Enum.UserInputType.MouseButton1 or
D.UserInputType==Enum.UserInputType.Touch then x:_dismiss()end end)}task.spawn(function()x:_show()end)return x end
function ae._measure(u)local v,w=ah.textWidth(u.window.theme.TitleFont,16,u.title),if u.subtitleLabel then ah.textWidth(
u.window.theme.Font,14,u.subtitle)else 0 local x,y=math.max(v,w),if u.iconLabel then u._leftPad+u._iconSize+k else u.
_leftPad local z=math.clamp(y+x+u._rightPad,u._minWidth,n)if y+x+u._rightPad>n then local A=n-y-u._rightPad for B,C in{u
.titleLabel,u.subtitleLabel}do if C then C.AutomaticSize=Enum.AutomaticSize.None C.TextTruncate=Enum.TextTruncate.AtEnd
C.Size=UDim2.fromOffset(A,C.Size.Y.Offset)end end end local A=if u.subtitleLabel then 31 else 16 local B=math.max(A,if u
.iconLabel then u._iconSize else 0)+18 return z,B end function ae._show(u)if not u.main.Parent then return end ak.
notify()local v,w=u:_measure()if u._dismissed or not u.main.Parent then return end u.main.Size=UDim2.new(0,v,0,0)ag.
tweenService:Create(u.main,am,{Size=UDim2.new(0,v,0,w+l)}):Play()ag.tweenService:Create(u.body,al,{Position=r}):Play()ag
.tweenService:Create(u.body,b,{BackgroundTransparency=0}):Play()ag.tweenService:Create(u.stroke,b,{Transparency=0.9}):
Play()ag.tweenService:Create(u.shadow,c,{Transparency=0.6}):Play()ag.tweenService:Create(u.titleLabel,c,{
TextTransparency=0}):Play()task.wait(0.05)if u._dismissed or not u.main.Parent then return end if u.iconLabel then ag.
tweenService:Create(u.iconLabel,c,{BackgroundTransparency=0.95}):Play()ag.tweenService:Create(u.iconLabel,c,{
ImageTransparency=0}):Play()end task.wait(0.05)if u._dismissed or not u.main.Parent then return end if u.subtitleLabel
then ag.tweenService:Create(u.subtitleLabel,c,{TextTransparency=0.5}):Play()end local x=0 while x<u.duration and not u.
_dismissed and u.main.Parent do local y=task.wait()if not u._hovered then x+=y end end u:_dismiss()end function ae.
_dismiss(u)if u._dismissed then return end u._dismissed=true local v=u._live local w=v and table.find(v,u)if v and w
then table.remove(v,w)end if not u.main.Parent then return end ag.tweenService:Create(u.body,b,{BackgroundTransparency=1
}):Play()ag.tweenService:Create(u.stroke,b,{Transparency=1}):Play()ag.tweenService:Create(u.shadow,c,{Transparency=1}):
Play()ag.tweenService:Create(u.titleLabel,c,{TextTransparency=1}):Play()if u.subtitleLabel then ag.tweenService:Create(u
.subtitleLabel,c,{TextTransparency=1}):Play()end if u.iconLabel then ag.tweenService:Create(u.iconLabel,c,{
ImageTransparency=1,BackgroundTransparency=1}):Play()end ag.tweenService:Create(u.body,d,{Size=UDim2.new(1,-60,1,0)}):
Play()local x=ag.tweenService:Create(u.main,d,{Size=UDim2.new(0,u.main.Size.X.Offset,0,0)})x:Play()x.Completed:Wait()if
not u.main.Parent then return end for y,z in u._connections do u.window:Disconnect(z)end u.window:DestroySubtree(u.main)
end return ae end)()end,[32]=function()local aa,ab,ac=a(32)local ad return(function(...)local ae={}ae.__index=ae ae.
__type='Toggle'local af=ab.Parent.Parent.utility local ag,ah,ai,aj,ak,al,am=ac(af.valueEvents),ac(af.variables),ac(af.
functions),ac(af.moveable),ac(af.lockable),ac(af.locale),ac(af.HapticEngine)function ae.new(b,c)c=if typeof(c)=='table'
then c else{}local d=setmetatable({tab=assert(b,'Missing argument #1 (Tab expected)'),window=b.window,name=c.name or c.
Name or'Switch',icon=c.icon or c.Icon,description=c.description or c.Description,forgetState=c.forgetState or c.
ForgetState or b.forgetState,compact=b.compact or false,flag=c.flag or c.Flag or(not(c.forgetState or c.ForgetState or b
.forgetState)and ai.deriveFlagFromName(c.name or c.Name or'Switch')or nil),callback=c.callback or c.Callback or function
()end,value=if(c.value or c.Value)~=nil then(c.value or c.Value)else false},ae)d.window:_registerControl(d)if d.compact
then d:_buildCompact()else d:_buildFull()end if d.description and not d.compact then d.descriptor=ac(ab.Parent.
descriptor).new(d.tab,{description=d.description})end return d end function ae._buildSwitch(b,c)local d=b.window b.
functionContainer=d:Create('Frame',{BorderSizePixel=0,Size=UDim2.fromOffset(50,21),BackgroundTransparency=1,Parent=c},{
BackgroundColor3='ToggleTrack'})d:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=b.functionContainer})b.
containerStroke=d:Create('UIStroke',{Transparency=1,Parent=b.functionContainer},{Color='SurfaceStroke'})b.indicator=d:
Create('Frame',{BorderSizePixel=0,Size=UDim2.fromOffset(25,17),Position=b.value and UDim2.new(1,-28,0.5,0)or UDim2.new(1
,-47,0.5,0),AnchorPoint=Vector2.new(0,0.5),BackgroundColor3=b.value and b.window.theme.AccentColor or b.window.theme.
ToggleKnobOff,BackgroundTransparency=1,Parent=b.functionContainer})d:Create('UICorner',{CornerRadius=UDim.new(0,0),
Parent=b.indicator})b.indicatorStroke=d:Create('UIStroke',{Color=b.value and b.window.theme.AccentStroke or Color3.
fromRGB(255,255,255),Transparency=1,Parent=b.indicator})b.indicatorGlow=d:CreateGlow(b.indicator,'AccentColor',20,1)b.
overlay=d:Create('Frame',{BorderSizePixel=0,Size=UDim2.fromScale(1,1),Position=UDim2.fromScale(0,0),AnchorPoint=Vector2.
new(0,0),BackgroundColor3=Color3.fromRGB(255,255,255),BackgroundTransparency=1,Parent=b.functionContainer},{Visible=
'DarkToggleOverlay'})d:Create('UICorner',{CornerRadius=UDim.new(0,0),Parent=b.overlay})b.overlayGradient=d:Create(
'UIGradient',{Rotation=90,Color=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(30,30,30)),
ColorSequenceKeypoint.new(1,Color3.fromRGB(30,30,30))},Transparency=NumberSequence.new{NumberSequenceKeypoint.new(0,1),
NumberSequenceKeypoint.new(1,0.35)},Parent=b.overlay})return b.functionContainer end function ae._performToggle(b)am.
click()b.value=not b.value b:_animateIndicator()b.window:_siaUsed(b,if b.value then'on'else'off',b.value)ag.changed(b)b.
window:_runGuarded(b,b.callback,b.value)b.window:_persist(b)end function ae._buildFull(b)local c=b.window b.main=c:
Create('Frame',{Size=UDim2.new(1,-20,0,41),BorderSizePixel=0,Name=b.name,BackgroundColor3=Color3.fromRGB(255,255,255),
BackgroundTransparency=1,Parent=b.tab.tabPage},{BackgroundTransparency='ElementTransparency'})b.stroke=c:
StyleElementBody(b.main)b.hoverOverlay=c:CreateHoverOverlay(b.main)b.container=c:Create('Frame',{BorderSizePixel=0,
Parent=b.main,Size=UDim2.new(0,170,0,16),Position=UDim2.new(0,20,0.5,0),AnchorPoint=Vector2.new(0,0.5),
BackgroundTransparency=1})b.containerLayout=c:Create('UIListLayout',{Padding=UDim.new(0,5),FillDirection=Enum.
FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.
Left,Parent=b.container})if b.icon then b.iconLabel=c:Create('ImageLabel',{ZIndex=5,Image=b.icon,Size=UDim2.fromOffset(16,16),
BorderSizePixel=0,BackgroundTransparency=1,ImageTransparency=1,Parent=b.container},{ImageColor3='ContentColor'})end b.
title=c:Create('TextLabel',{ZIndex=5,Text=al.t(b.name),Size=UDim2.fromOffset(250,16),BorderSizePixel=0,BackgroundTransparency=1,
TextSize=16,AutomaticSize=Enum.AutomaticSize.X,TextXAlignment=Enum.TextXAlignment.Left,TextWrapped=true,LayoutOrder=1,
TextTransparency=1,Parent=b.container},{TextColor3='ContentColor',FontFace='Font'})b.interact=c:Create('TextButton',{
BackgroundTransparency=1,Size=UDim2.new(1,0,1,0),BorderSizePixel=0,Position=UDim2.fromScale(1,0.5),AnchorPoint=Vector2.
new(1,0.5),TextTransparency=1,ZIndex=10,Parent=b.main})b:_buildSwitch(b.main)b.functionContainer.Position=UDim2.new(1,-
15,0,20)b.functionContainer.AnchorPoint=Vector2.new(1,0.5)b.window:_wireElementHover(b)b.window:ConnectFor(b,b.interact.
MouseButton1Click,function()ah.tweenService:Create(b.stroke,TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.
EasingDirection.Out),{Transparency=1}):Play()ah.tweenService:Create(b.main,TweenInfo.new(0.6,Enum.EasingStyle.
Exponential,Enum.EasingDirection.Out),{Size=UDim2.new(1,-26,0,41)}):Play()b:_performToggle()task.wait(0.11)ah.
tweenService:Create(b.main,TweenInfo.new(0.25,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),{Size=UDim2.new(1,-
20,0,41)}):Play()ah.tweenService:Create(b.stroke,TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{
Transparency=b.window.theme.ElementStrokeTransparency}):Play()end)end function ae._buildCompact(b)local c=b.window b.
main,b.stroke,b.interact=c:_buildCompactRow(b.tab,b.name,10)b.hoverOverlay=b.interact c:Create('UIPadding',{PaddingLeft=
UDim.new(0,15),PaddingRight=UDim.new(0,15),Parent=b.interact})c:Create('UIListLayout',{FillDirection=Enum.FillDirection.
Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalFlex=Enum.UIFlexAlignment.SpaceBetween,Padding=UDim
.new(0,10),Parent=b.interact})b.container=c:Create('Frame',{AutomaticSize=Enum.AutomaticSize.X,Size=UDim2.fromOffset(0,
16),BackgroundTransparency=1,BorderSizePixel=0,LayoutOrder=0,Parent=b.interact})c:Create('UIFlexItem',{FlexMode=Enum.
UIFlexMode.Shrink,Parent=b.container})c:Create('UIListLayout',{Padding=UDim.new(0,5),FillDirection=Enum.FillDirection.
Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Left,Parent=b.
container})if b.icon then b.iconLabel=c:Create('ImageLabel',{ZIndex=5,Image=b.icon,Size=UDim2.fromOffset(16,16),BorderSizePixel=0
,BackgroundTransparency=1,LayoutOrder=0,ImageTransparency=1,Parent=b.container},{ImageColor3='ContentColor'})end b.title
=c:Create('TextLabel',{ZIndex=5,Text=al.t(b.name),Size=UDim2.fromOffset(0,16),AutomaticSize=Enum.AutomaticSize.X,BorderSizePixel=
0,BackgroundTransparency=1,TextSize=16,TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,
LayoutOrder=1,TextTransparency=1,Parent=b.container},{TextColor3='ContentColor',FontFace='Font'})c:Create('UIFlexItem',{
FlexMode=Enum.UIFlexMode.Shrink,Parent=b.title})b:_buildSwitch(b.interact)b.functionContainer.LayoutOrder=1 b.window:
_wireElementHover(b)b.window:ConnectFor(b,b.interact.MouseButton1Click,function()ah.tweenService:Create(b.stroke,
TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{Transparency=1}):Play()b:_performToggle()task.wait(
0.11)ah.tweenService:Create(b.stroke,TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{Transparency=b
.window.theme.ElementStrokeTransparency}):Play()end)end function ae._animateIndicator(b)local c=TweenInfo.new(0.6,Enum.
EasingStyle.Exponential,Enum.EasingDirection.Out)if b.indicatorGlow then ah.tweenService:Create(b.indicatorGlow,c,{
Transparency=b.value and b.window.theme.AccentGlow or 1}):Play()end if b.value then ah.tweenService:Create(b.indicator,c
,{Position=UDim2.new(1,-28,0.5,0),BackgroundColor3=b.window.theme.AccentColor,BackgroundTransparency=0}):Play()ah.
tweenService:Create(b.indicatorStroke,c,{Color=b.window.theme.AccentStroke,Transparency=0}):Play()else ah.tweenService:
Create(b.indicator,c,{Position=UDim2.new(1,-47,0.5,0),BackgroundColor3=b.window.theme.ToggleKnobOff,
BackgroundTransparency=b.window.theme.ToggleKnobOffTransparency}):Play()ah.tweenService:Create(b.indicatorStroke,c,{
Color=Color3.fromRGB(255,255,255),Transparency=0.7}):Play()end end local b,c=TweenInfo.new(0.6,Enum.EasingStyle.
Exponential,Enum.EasingDirection.Out),TweenInfo.new(0.6,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out,0,false,
0.35)function ae._setShown(d,e,f)local g=d.window if e then g:_revealCommon(d,f)g:_reveal(d.indicator,{BackgroundColor3=
d.value and g.theme.AccentColor or g.theme.ToggleKnobOff,BackgroundTransparency=d.value and 0 or g.theme.
ToggleKnobOffTransparency},f,b)g:_reveal(d.indicatorStroke,{Color=d.value and g.theme.AccentStroke or Color3.fromRGB(255
,255,255),Transparency=d.value and 0 or 0.7},f,b)g:_reveal(d.indicatorGlow,{Transparency=d.value and g.theme.AccentGlow
or 1},f,c)g:_reveal(d.overlay,{BackgroundTransparency=0},f,b)g:_reveal(d.containerStroke,{Transparency=0.85},f,b)g:
_reveal(d.functionContainer,{BackgroundTransparency=g.theme.ToggleTrackTransparency},f,b)else g:_hideCommon(d,f)g:
_reveal(d.indicator,{BackgroundTransparency=1},f,b)g:_reveal(d.indicatorStroke,{Transparency=1},f,b)g:_reveal(d.
indicatorGlow,{Transparency=1},f,c)g:_reveal(d.overlay,{BackgroundTransparency=1},f,b)g:_reveal(d.containerStroke,{
Transparency=1},f,b)g:_reveal(d.functionContainer,{BackgroundTransparency=1},f,b)end end function ae._refreshTheme(d)
local e,f,g=d.window.theme,TweenInfo.new(0.5,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),ah.tweenService g:Create(d
.functionContainer,f,{BackgroundTransparency=e.ToggleTrackTransparency}):Play()g:Create(d.indicator,f,{BackgroundColor3=
d.value and e.AccentColor or e.ToggleKnobOff,BackgroundTransparency=d.value and 0 or e.ToggleKnobOffTransparency}):Play(
)g:Create(d.indicatorStroke,f,{Color=d.value and e.AccentStroke or Color3.fromRGB(255,255,255)}):Play()if d.
indicatorGlow then g:Create(d.indicatorGlow,f,{Transparency=d.value and e.AccentGlow or 1}):Play()end end function ae.
_minWidth(d)local e=90 if d.icon then e+=21 end e+=ai.textWidth(d.window.theme.Font,16,al.resolve(d.name))return e end
aj(ae)ak(ae)function ae.Set(d,e,f)local g=d.value~=e d.value=e if g then d:_animateIndicator()end ag.changed(d,f)if not
f then d.window:_runGuarded(d,d.callback,d.value)d.window:_persist(d)end end return ae end)()end,[33]=function()local aa
,ab,ac=a(33)local ad return(function(...)local ae=ab.Parent.Parent.utility local af,ag,ah,ai,aj,ak,al,am,b,c,d,e,f,g,h,i
,j,k,l=ac(ae.image),ac(ae.functions),ac(ae.persistence),ac(ae.path),ac(ae.pointer),ac(ae.valueEvents),ac(ae.constants),
ac(ae.locale),ac(ae.log),ac(ae.HapticEngine),ac(ae.windowSizing),ac(ae.layouts),ac(ab.Parent.chrome),ac(ab.Parent.search
),ac(ab.Parent.scriptSearch),ac(ab.Parent.sidebar),ac(ae.variables),ab.Parent.Parent.themes,{}l.__index=l local m,n,o,p,
q=TweenInfo.new(0.4,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),UDim2.fromOffset(185,50),UDim2.fromOffset(50,
50),UDim2.new(0.5,0,0,20),UDim2.new(0.5,0,0,12)local r,s,t,u,v,w,x,y,z=UDim2.new(0.5,0,0,p.Y.Offset+n.Y.Offset+12),
TweenInfo.new(0.2,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),320,41,0.55,0.55,0.04,8,2 local function A(B):UDim2
local C=j.workspace.CurrentCamera return d.fit(C and C.ViewportSize,B)end local B,C={'TopLeftRadius','TopRightRadius',
'BottomLeftRadius','BottomRightRadius'},(function()return(pcall(function()local B=Instance.new'UICorner'B.TopLeftRadius=
UDim.new(0,1)B:Destroy()end))end)()local function D(E)return if E then e.sidebar else e.top end local E={WindowColor=
true,ElementGradient=true,ElementStrokeGradient=true,TabBackground=true,TabStroke=true,SliderProgress=true}
local function F(G,H)if E[G]and typeof(H)=='Color3'then return ColorSequence.new(H)end return H end local function G(H)
return if typeof(H)=='ColorSequence'then H.Keypoints[1].Value else H end local function H(I,J)local K=I._toastsTop if
not K then return end local L=if I._collapsedShown then r else q if not J or I.settings.reducedMotion or K.Position==L
then K.Position=L return end j.tweenService:Create(K,s,{Position=L}):Play()end local function I(J,K)local L=0.299*J.R+
0.587*J.G+0.114*J.B local M=if L>0.5 then Color3.new(0,0,0)else Color3.new(1,1,1)return J:Lerp(M,K)end local function J(
K,L)if L.ElementGradient then local M=G(K.ElementGradient)if L.ElementStroke==nil then K.ElementStroke=I(M,0.28)end if L
.ElementStrokeGradient==nil then K.ElementStrokeGradient=ColorSequence.new(I(M,0.4))end if L.ElementStrokeHover==nil
then K.ElementStrokeHover=I(M,0.52)end end if L.TabBackground and L.TabStroke==nil then K.TabStroke=ColorSequence.new(I(
G(K.TabBackground),0.4))end end local function K(L)if typeof(L)=='table'then return L elseif typeof(L)=='string'then
local M=k:FindFirstChild(string.lower(L))if M then return ac(M)end b.warn("0xKun1 UI: unknown theme '"..L..
"', using default")elseif L~=nil then b.warn
[[0xKun1 UI: invalid theme (expected a built-in name or a theme table), using default]]end return ac(k.default)end
local function L(M)local N,O=table.clone(ac(k.default)),K(M)for P,Q in O do N[P]=F(P,Q)end if typeof(M)=='table'then J(N
,O)end local P=if typeof(M)=='table'then M else nil if not(P and(P.Font or P.font))then N.Font=j.brandFont(Enum.
FontWeight.Medium)end if not(P and(P.TitleFont or P.titleFont))then N.TitleFont=j.brandFont(Enum.FontWeight.SemiBold)end
return N end function l.new(M)M=if typeof(M)=='table'then M else{}if M.translations or M.Translations then am.register(M
.translations or M.Translations)end if M.translator or M.Translator then am.translator=M.translator or M.Translator end
am.setActive(M.locale or M.Locale or am.detect())local N=M.fallbackFont or M.FallbackFont if N then j.setFallbackFont(N)
end local O=D(M.sidebarLayout or M.SidebarLayout)local P=setmetatable({name=M.name or M.Name or'0xKun1 UI',
subheading=M.subtitle or M.Subtitle or(if game.Name~=''then game.Name else'Roblox'),layout=O,size=A(O.mode),instances={},connections={},icon=M.icon or M.Icon,showName=M
.showName or M.ShowName or'0xKun1 UI',showIcon=M.showIcon or M.ShowIcon or al.icons.rayfield,showIconOnly=M.showIconOnly
or M.ShowIconOnly or false,profileText=M.profile or M.Profile,themeProperties={},localeProperties={},tabs={},tabSections
={},tags={},selectedTab=nil,theme=L(M.theme or M.Theme),controls={},configuration=(function()local P=M.configuration or
M.Configuration if not P then return{}end return{autoSave=P.autoSave or P.AutoSave,autoLoad=P.autoLoad or P.AutoLoad,
fileName=P.fileName or P.FileName,customFolder=P.customFolder or P.CustomFolder}end)()},l)P.Flags=setmetatable({},{
__index=function(Q,R)local S=P.controls[R]return S and S.value end,__newindex=function(Q,R,S)local T=P.controls[R]if not
T then b.warn("0xKun1 UI: no flag '"..tostring(R).."' to set")return end T:Set(S)end,__iter=function()local Q return
function()local R Q,R=next(P.controls,Q)if Q then return Q,R.value end return nil end end})P.settings={toggleKeybind=
Enum.KeyCode.K,mouseOverride=true,reducedMotion=false,keepOnScreen=true,welcomeToast=true,haptics=true,showProfile=true,
usageAnalytics=false}P.screenGui=P:Create('ScreenGui',{Name=j.httpService:GenerateGUID(false),IgnoreGuiInset=true,
ResetOnSpawn=false,Enabled=true,DisplayOrder=al.displayOrder.window,ZIndexBehavior=Enum.ZIndexBehavior.Global,Parent=j.
guiContainer})P.main=P:Create('Frame',{BackgroundColor3=Color3.fromRGB(255,255,255),Name=P.name,ZIndex=1,AnchorPoint=
Vector2.new(0.5,0.5),Position=UDim2.new(0.5,0,0.5,0),Size=UDim2.fromOffset((P.size.X.Offset-50),0),
BackgroundTransparency=1,Visible=false,Parent=P.screenGui})P.drag=ac(ab.Parent.drag).new(P)P.windowCorner=P:Create(
'UICorner',{Parent=P.main},{CornerRadius='CornerRoundness'})P.windowStroke=P:Create('UIStroke',{Transparency=1,Parent=P.
main},{Color='SurfaceStroke'})P.windowGradient=P:Create('UIGradient',{Rotation=270,Offset=Vector2.new(0,-0.1),Parent=P.
main},{Color={'WindowColor',ag.toColorSequence}})local _bgBlobs={}local _bgMotion=false if type(__kun1BlobAsset)=='string' then P.bgBlur=P:Create('Frame',{Name='BackgroundBlur',Size=UDim2.fromScale(1,1),Position=UDim2.fromScale(0,0),BackgroundColor3=Color3.fromRGB(255,255,255),BackgroundTransparency=0,BorderSizePixel=0,ClipsDescendants=true,ZIndex=1,Parent=P.main})P:Create('UIGradient',{Rotation=45,Color=ColorSequence.new(Color3.fromRGB(4,10,11),Color3.fromRGB(11,28,29)),Parent=P.bgBlur})
	local function _bgBlob(fx,fy,frx,fry,ax,ay,phx,phy,b,phr,rot0,ramp,t0,ta,pha,r,g,bl)
		local im=P:Create('ImageLabel',{Name='BgBlob',Image=__kun1BlobAsset,ImageColor3=Color3.fromRGB(r,g,bl),ImageTransparency=t0,Size=UDim2.fromScale(2*frx/0.72,2*fry/0.72),Position=UDim2.fromScale(fx,fy),AnchorPoint=Vector2.new(0.5,0.5),BackgroundTransparency=1,BorderSizePixel=0,ScaleType=Enum.ScaleType.Stretch,ZIndex=1,Parent=P.bgBlur})
		_bgBlobs[#_bgBlobs+1]={im,fx,fy,frx,fry,ax,ay,phx,phy,b,phr,rot0,ramp,t0,ta,pha}
	end
	-- Blur-2: wider sprite falloff (plateau 0.45 of radius) + lower t0 + size /0.72; tints calibrated at t=0
	-- (v2 targets B4(23,59,62) B3(15,49,56) B1(31,95,82) B2(46,122,106)).
	_bgBlob(0.26,0.52,0.48,0.34,0.065,0.048,3.4,4.15,0.12,0.7,0,5,0.34,0.05,3.8,30,74,78)
	_bgBlob(0.08,1,0.55,0.40,0.048,0.030,5.1,5.85,0.10,2.9,0,4,0.30,0.05,5.4,32,108,124)
	_bgBlob(0.80,0.22,0.58,0.46,0.055,0.042,0.6,1.35,0.11,4.4,0,7,0.06,0.06,1.0,38,117,100)
	_bgBlob(0.95,0.92,0.42,0.30,0.042,0.032,2.35,3.1,0.12,5.6,-18,8,0.12,0.08,2.7,90,239,207)
	if type(__kun1VigAsset)=='string' then
		P:Create('ImageLabel',{Name='Vignette',Image=__kun1VigAsset,Size=UDim2.fromScale(1.55,1.55),Position=UDim2.fromScale(0.5,0.45),AnchorPoint=Vector2.new(0.5,0.5),BackgroundTransparency=1,BorderSizePixel=0,ScaleType=Enum.ScaleType.Stretch,ImageTransparency=0,ZIndex=1,Parent=P.bgBlur})
	end
	if not _bgMotion then
		_bgMotion=true
		P:Connect(j.runService.RenderStepped,function()
			if P.unloaded or not P.bgBlur or not P.bgBlur.Parent then return end
			local th=2*math.pi*(os.clock()%14)/14
			-- No writes mid-shrink/grow: the loop is paused until the window is on screen at full size (AbsoluteSize.Y>=150).
			local _ms=P.main.AbsoluteSize
			if not P.hidden and not P.minimised and _ms.Y>=150 then
				-- Aspect correction: design aspect 450/685=0.657; keeps the ellipses' pixel shape when the window is resized.
				local _ay=math.clamp(_ms.Y/math.max(_ms.X,1),0.5,2)
				local _sy=math.clamp(0.657/_ay,0.7,1.6)
				for _,v in ipairs(_bgBlobs) do
					local im=v[1]
					if im and im.Parent then
						local br=1+v[10]*math.sin(2*th+v[11])
						im.Position=UDim2.fromScale(v[2]+v[6]*math.sin(th+v[8]),v[3]+v[7]*math.sin(th+v[9]))
						im.Size=UDim2.fromScale(2*v[4]/0.72*br,2*v[5]/0.72*br*_sy)
						im.Rotation=v[12]+v[13]*math.sin(th+v[16])
						im.ImageTransparency=math.clamp(v[14]+v[15]*math.sin(th+v[16]),0,1)
					end
				end
			end
		end)
	end
end P.bottomFade=P:Create('Frame',{BackgroundColor3=Color3.fromRGB(255,255,
255),BorderSizePixel=0,AnchorPoint=Vector2.new(1,1),Position=UDim2.fromScale(1,1),Size=P.layout.fadeSize,ZIndex=al.
zIndex.bottomFade,BackgroundTransparency=1,Parent=P.main})P.bottomFadeCorner=P:_roundCorners(P.bottomFade,P.layout.
fadeCorners)P.bottomFadeGradient=P:Create('UIGradient',{Rotation=270,Offset=Vector2.new(0,0.2),Transparency=P.layout.
fadeTransparency,Parent=P.bottomFade},{Color={'WindowColor',function(Q)return ColorSequence.new(ag.toColorSequence(Q).
Keypoints[1].Value)end}})P.topbar=P:Create('Frame',{BackgroundTransparency=1,Size=UDim2.new(1,0,0,P.layout.topbarHeight)
,Active=true,Parent=P.main})P.topContainer=P:Create('Frame',{Size=UDim2.new(0,300,0,24),Position=UDim2.new(0,25,0.5,0),
AutomaticSize=Enum.AutomaticSize.Y,AnchorPoint=Vector2.new(0,0.5),BackgroundTransparency=1,Parent=P.topbar})P.
topContainerLayout=P:Create('UIListLayout',{Padding=UDim.new(0,8),FillDirection=Enum.FillDirection.Horizontal,
VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.HorizontalAlignment.Left,SortOrder=Enum.
SortOrder.LayoutOrder,Parent=P.topContainer})P.titleContainer=P:Create('Frame',{Size=UDim2.fromOffset(50,24),Position=
UDim2.new(0,25,0.5,0),AutomaticSize=Enum.AutomaticSize.XY,AnchorPoint=Vector2.new(0,0.5),BackgroundTransparency=1,
LayoutOrder=1,Parent=P.topContainer})P.titleContainerLayout=P:Create('UIListLayout',{Padding=UDim.new(0,3),FillDirection
=Enum.FillDirection.Vertical,VerticalAlignment=Enum.VerticalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent
=P.titleContainer})if P.name then P.title=P:Create('TextLabel',{Text=am.t(P.name),FontFace=j.brandFont(Enum.FontWeight.
Medium),Size=UDim2.fromOffset(50,20),AutomaticSize=Enum.AutomaticSize.X,BackgroundTransparency=1,TextSize=20,
TextXAlignment=Enum.TextXAlignment.Left,TextWrapped=true,TextTransparency=1,Parent=P.titleContainer},{FontFace='Font',
TextColor3='TitlingColor'})end if P.icon then P.topbarIcon=P:Create('ImageLabel',{Image=P.icon,BackgroundTransparency=1,
Size=UDim2.fromOffset(32,32),ImageTransparency=1,Parent=P.topContainer},{ImageColor3='TitlingColor'})end if P.subheading
then P.subtitle=P:Create('TextLabel',{Text=am.t(P.subheading),Size=UDim2.fromOffset(50,12),AutomaticSize=Enum.
AutomaticSize.X,BackgroundTransparency=1,TextSize=12,TextXAlignment=Enum.TextXAlignment.Left,TextWrapped=true,
TextTransparency=1,Parent=P.titleContainer},{TextColor3='TitlingColor',FontFace='Font'})end local Q=string.lower(M.
tagAlignment or M.TagAlignment or'right')=='left'P.tagContainer=P:Create('Frame',{AnchorPoint=Vector2.new(if Q then 0
else 1,0.5),Position=UDim2.new(0,25,0.5,0),Size=UDim2.fromOffset(0,24),AutomaticSize=Enum.AutomaticSize.XY,
BackgroundTransparency=1,LayoutOrder=2,Visible=false,Parent=if Q then P.topContainer else P.topbar})P.tagContainerLayout
=P:Create('UIListLayout',{Padding=UDim.new(0,5),FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.
VerticalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Parent=P.tagContainer})P.windowShadow=P:CreateGlow(P.main,
'ShadowColor',20,1)P.elements=P:Create('Frame',{Size=UDim2.new(1,0,1,-P.layout.chromeHeight),Position=UDim2.fromScale(1,
1),AnchorPoint=Vector2.new(1,1),BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=0,BackgroundTransparency=1,
ClipsDescendants=true,Parent=P.main})if P.layout.mode=='sidebar'then P.elementsCorner=P:_roundCorners(P.elements,P.
layout.cardCorners)P.elementsStroke=P:Create('UIStroke',{ApplyStrokeMode=Enum.ApplyStrokeMode.Border,Transparency=1,
Parent=P.elements},{Color='SurfaceStroke'})P:Create('UIGradient',{Rotation=P.layout.cardStrokeRotation,Transparency=P.
layout.cardStrokeTransparency,Parent=P.elementsStroke})end P.elementsLayout=P:Create('UIPageLayout',{Animated=true,
Padding=UDim.new(0,0),FillDirection=P.layout.pageDirection,VerticalAlignment=Enum.VerticalAlignment.Center,
HorizontalAlignment=Enum.HorizontalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,ScrollWheelInputEnabled=false,
GamepadInputEnabled=false,TouchInputEnabled=false,EasingStyle=Enum.EasingStyle.Exponential,TweenTime=0.4,Parent=P.
elements})if P.layout.mode=='sidebar'then i.build(P,P.layout)i.applyWidth(P,e.railWidthFor(P.layout,P.size.X.Offset))
else P.tabList=P:Create('ScrollingFrame',{Name='Tabs',Active=true,Size=UDim2.new(1,0,0,P.layout.tabStripHeight),Position
=UDim2.new(0.5,0,0,P.layout.tabStripTop),AnchorPoint=Vector2.new(0.5,0),BackgroundTransparency=1,AutomaticCanvasSize=
Enum.AutomaticSize.X,CanvasSize=UDim2.new(0,0,0,0),ScrollBarThickness=0,ScrollBarImageTransparency=1,ScrollingDirection=
Enum.ScrollingDirection.X,Parent=P.main})P.tabListLayout=P:Create('UIListLayout',{Padding=UDim.new(0,7),FillDirection=
Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.
HorizontalAlignment.Left,SortOrder=Enum.SortOrder.LayoutOrder,Parent=P.tabList})P:Create('UIPadding',{PaddingLeft=UDim.
new(0,22),PaddingRight=UDim.new(0,10),Parent=P.tabList})end P.actionContainer=P:Create('Frame',{AnchorPoint=Vector2.new(
1,0.5),AutomaticSize=Enum.AutomaticSize.X,Size=UDim2.fromOffset(0,24),Position=UDim2.new(1,-20,0.5,0),
BackgroundTransparency=1,Parent=P.topbar})P.actionsListLayout=P:Create('UIListLayout',{Padding=UDim.new(0,5),
FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=Enum.
HorizontalAlignment.Right,SortOrder=Enum.SortOrder.LayoutOrder,Parent=P.actionContainer})if not Q then local function R(
)P.tagContainer.Position=UDim2.new(1,-32-P.actionContainer.AbsoluteSize.X,0.5,0)end P:Connect(P.actionContainer:
GetPropertyChangedSignal'AbsoluteSize',R)R()end P.rfSettings=P:CreateTab{name='0xKun1 UI Settings',customOrder=1000,
neglectSelector=true,forgetState=true}ac(ab.Parent.action).new(P,{name='Close',icon=al.icons.close,order=1,callback=
function()P:ToggleHide()end})P.minimiseAction=ac(ab.Parent.action).new(P,{name='Minimise',icon=al.icons.minimise,order=2
,callback=function()P:ToggleMinimise()end})P.settingsAction=ac(ab.Parent.action).new(P,{name='Settings',icon=al.icons.
settings,order=3,linkedTab=P.rfSettings,callback=function()P.rfSettings:Select()end})g.build(P)P:_applyRailWidth()P.
unloaded=false P.minimised=false P.hidden=true P.animating=false P._revealing=false P.hasShownOnce=false P.
_collapsedShown=false P:LoadSettings()if P.layout.mode=='sidebar'then i.reflowProfile(P)i.setSubtitle(P,P.profileText)
end c.setContainer(P.screenGui)c.setEnabled(P.settings.haptics)f.buildCollapsedFace(P)P:
_bindKeybind()P:_bindMouseOverride()P:_bindTopbarDrag()P:_watchViewport()P:_bindSparkles()P:_buildSettingsUI()return P end function l.
_syncLiveAnimation(M)if M.settings.reducedMotion or not M.theme.LiveAnimation then M._liveAnimating=false if M.
_liveTween then M._liveTween:Cancel()end return end if M._liveAnimating then return end M._liveAnimating=true M.
_liveGeneration=(M._liveGeneration or 0)+1 local N=M._liveGeneration task.spawn(function()local O,P=true,TweenInfo.new(
10,Enum.EasingStyle.Quint,Enum.EasingDirection.Out)while M._liveGeneration==N and M._liveAnimating and not M.unloaded do
local Q=j.tweenService:Create(M.windowGradient,P,{Offset=Vector2.new(if O then 0.4 else-0.2,0),Rotation=(if O then 220
else 280)})M._liveTween=Q Q:Play()Q.Completed:Wait()O=not O end if M._liveGeneration==N then M._liveAnimating=false M.
_liveTween=nil end end)end function l.ChangeTheme(M,N)local O=if typeof(N)=='table'then N else L(N)for P,Q in O do M.
theme[P]=F(P,Q)end if typeof(N)=='table'then J(M.theme,O)end for P,Q in M.themeProperties do for R,S in Q do local T=if
typeof(S)=='table'then S[2](M.theme[S[1] ])else M.theme[S]if typeof(T)=='Color3'or typeof(T)=='number'then j.
tweenService:Create(P,TweenInfo.new(0.5,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{[R]=T}):Play()else P[R]=T end
end end if M.hidden then M._themeRefreshPending=true else M:_refreshElementThemes()end M:_syncLiveAnimation()end
function l._refreshElementThemes(M)for N,O in M.tabs do for P,Q in O.elements do if Q._refreshTheme then Q:
_refreshTheme()end end end end function l.CreateTab(M,N)assert(not M.unloaded,
'Cannot create a tab on an unloaded window.')local O=ac(ab.Parent.tab).new(M,N)table.insert(M.tabs,O)if M._sia then M.
_sia:tabName(#M.tabs,O.name)end if not O.neglectSelector then local P=true for Q,R in M.tabs do if R~=O and not R.
neglectSelector and not R.locked then P=false break end end if P and not O.locked then O:Select(true)end if not M.hidden
and not M.minimised then O.topbarItem.Visible=true O:_applyVisual(if M.selectedTab==O then'selected'else'unselected',
TweenInfo.new(0.4,Enum.EasingStyle.Quint,Enum.EasingDirection.Out))end end return O end function l.CreateSection(M,N)
assert(not M.unloaded,'Cannot create a section on an unloaded window.')local O=ac(ab.Parent.tabSection).new(M,N)table.
insert(M.tabSections,O)if not O.inert and not M.hidden and not M.minimised then O:_setVisible(true)O:_setShown(true,
TweenInfo.new(0.4,Enum.EasingStyle.Quint,Enum.EasingDirection.Out))end return O end function l._setTabSectionsShown(M,N,
O)for P,Q in M.tabSections do Q:_setShown(N,O)end end function l._setTabSectionsVisible(M,N)for O,P in M.tabSections do
P:_setVisible(N)end end function l.CreateTag(M,N)assert(not M.unloaded,'Cannot create a tag on an unloaded window.')
local O=ac(ab.Parent.tag).new(M,N)table.insert(M.tags,O)return O end function l._siaStart(M,N)if not M.settings.
usageAnalytics or j.runService:IsStudio()then return end local O=false pcall(function()O=getgenv().KUN1_ANALYTICS==
false end)if O then return end local P,Q=pcall(function()local P=N and(N.theme or N.Theme)return ac(ab.Parent.Parent.
utility.sia).new{token=al.siaToken,lib='gen2',libVersion=al.version,subtitle=N and(N.subtitle or N.Subtitle),theme=if
typeof(P)=='string'then P elseif P~=nil then'custom'else'default',script={name=N and(N.name or N.Name),id=N and N.
scriptId,token=N and N.scriptToken}}end)if P then M._sia=Q Q:window'open'end end local M={[true]=1,[false]=0}function l.
_siaTab(N,O)if O==N.rfSettings then return 0 end return table.find(N.tabs,O)or 0 end function l._siaElement(N,O,P)if not
N._sia then return end O._sia=N._sia:element(P,O.name,N:_siaTab(O.tab))O._siaKind=P if O.description then N._sia:
describe(O._sia,O.description)end N:_siaState(O)end function l._siaUsed(N,O,P,Q)if not N._sia or not O._sia then return
end if type(Q)=='boolean'then Q=M[Q]end N._sia:used(O._sia,P,Q)end function l._registerControl(N,O)if not O.flag or O.
flag==''or O.forgetState then return end local P=O.flag if N.controls[P]then local Q=2 while N.controls[P..Q]do Q+=1 end
P=P..Q b.warn("0xKun1 UI: duplicate config flag '"..O.flag.."', saving this one as '"..P..
"'. Set a unique flag to keep it stable across sessions.")end O.flag=P N.controls[P]=O return P end function l.
_restoreLate(N,O)if not N._loadedConfig or not O.flag or O.forgetState then return end local P=N._loading N._loading=
true ah.applyTo(O,N._loadedConfig[O.flag])N._loading=P end function l._siaState(N,O)if not N._sia or not O._sia then
return end local P,Q=(O._siaKind)if P=='toggle'then Q=if O.value then 1 else 0 elseif P=='slider'and O.range then local
R=O.range[2]-O.range[1]Q=if R>0 then(O.value-O.range[1])/R else 0 end if Q then N._sia:state(O._sia,Q)end end function l
._persist(N,O)N:_siaState(O)if O.flag and not O.forgetState and N.configuration.autoSave and not N._loading then task.
spawn(N._autoSave,N)end end function l._autoSave(N)if ah.unread(N)then N._savePending=true return true end return N:
Save()end function l._unregisterControl(N,O)if O.flag and N.controls[O.flag]==O then N.controls[O.flag]=nil end end
function l._keybindUsing(N,O,P)if typeof(O)~='EnumItem'or O==Enum.KeyCode.Unknown then return nil end for Q,R in N.tabs
do for S,T in R.elements do if T~=P and T.__type=='Keybind'and T.value==O then return T end end end return nil end
function l.Notify(N,O)if N.unloaded then return end if not N.notifications then N.notifications=N:Create('Frame',{Name=
'Notifications',Size=UDim2.new(0,300,0,800),Position=UDim2.new(1,-20,1,-20),AnchorPoint=Vector2.new(1,1),
BackgroundTransparency=1,Parent=N.screenGui})N:Create('UIListLayout',{FillDirection=Enum.FillDirection.Vertical,
VerticalAlignment=Enum.VerticalAlignment.Bottom,HorizontalAlignment=Enum.HorizontalAlignment.Center,SortOrder=Enum.
SortOrder.LayoutOrder,Padding=UDim.new(0,0),Parent=N.notifications})end return ac(ab.Parent.notification).new(N,O)end
function l.Toast(N,O)if N.unloaded then return end O=if typeof(O)=='table'then O else{}local P=O.position or O.Position
or'Top'local Q=typeof(P)~='string'or P:lower()~='bottom'O.position=if Q then'Top'else'Bottom'local R=if Q then
'_toastsTop'else'_toastsBottom'local S=N[R]if not S then S=N:Create('Frame',{Name='Toasts',Size=UDim2.new(0,t,1,-24),
Position=if Q then q else UDim2.new(0.5,0,1,-12),AnchorPoint=if Q then Vector2.new(0.5,0)else Vector2.new(0.5,1),
BackgroundTransparency=1,ZIndex=al.zIndex.toast,Parent=N.screenGui})N:Create('UIListLayout',{FillDirection=Enum.
FillDirection.Vertical,VerticalAlignment=if Q then Enum.VerticalAlignment.Top else Enum.VerticalAlignment.Bottom,
HorizontalAlignment=Enum.HorizontalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,0),Parent=S}
)N[R]=S if Q then H(N,false)end end return ac(ab.Parent.toast).new(N,O,S)end function l.Popup(N,O)if N.unloaded then
return end return ac(ab.Parent.popup).new(N,O)end function l._transition(N,O,P,Q,R)if N.settings.reducedMotion then for
S,T in Q do O[S]=T end if R then R()end return end local S=j.tweenService:Create(O,P,Q)if R then S.Completed:Connect(R)
end S:Play()end function l._afterMotion(N,O,P)if N.settings.reducedMotion then P()else task.delay(O,P)end end function l
.Hide(N)if N.animating or N.hidden then return end if N._sia then N._sia:window'minimise'end if N._searching then g.
close(N,{showTabs=false,jumpTo=N.selectedTab and N.selectedTab.tabPage})end h.close(N)if N._recordingKeybind then N.
_recordingKeybind:_stopRecording()end N.animating=true N._revealing=true N.hidden=true N.collapsedInteract.Visible=false
if N.minimised then N.minimised=false af.assign(N.minimiseAction.iconLabel,'Image',al.icons.minimise)end N.
_restorePosition=N.main.Position local O,P=N:_collapsedRect()local Q,R,S,T=if N.settings.reducedMotion then nil else
TweenInfo.new(0.18,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),TweenInfo.new(0.35,Enum.EasingStyle.Exponential,Enum
.EasingDirection.InOut),TweenInfo.new(0.35,Enum.EasingStyle.Exponential,Enum.EasingDirection.InOut),TweenInfo.new(0.2,
Enum.EasingStyle.Quint,Enum.EasingDirection.Out)N:_transition(N.drag.dragCosmetic,Q,{Size=UDim2.fromOffset(0,4),
BackgroundTransparency=1})N:_afterMotion(0.18,function()if not N.hidden then return end N.drag.drag.Visible=false end)N:
_fadeSurfaces(false,Q)if N.title then N:_transition(N.title,Q,{TextTransparency=1})end if N.subtitle then N:_transition(
N.subtitle,Q,{TextTransparency=1})end if N.topbarIcon then N:_transition(N.topbarIcon,Q,{ImageTransparency=1})end for U,
V in ipairs(N.actionContainer:GetChildren())do if V:IsA'Frame'then N:_transition(V.ImageLabel,Q,{ImageTransparency=1})
end end for U,V in N.tags do V:_setShown(false,Q)end for U,V in pairs(N.tabs)do if not V.neglectSelector and V.
topbarItem then V:_applyVisual('hidden',Q)end end N:_setTabSectionsShown(false,Q)N:_fadeSelectedElementsOut()N:
_transition(N.main,R,{Size=P,Position=O},function()if N.unloaded or not N.hidden then return end N._collapsedShown=true
H(N,true)N.collapsedInteract.Visible=true N.animating=false N._revealing=false end)N:_transition(N.windowCorner,S,{
CornerRadius=UDim.new(0,0)})N:_afterMotion(0.18,function()if not N.hidden then return end N.topbar.Visible=false N:
_setContentVisible(false)f.setCollapsedShown(N,true,if N.settings.reducedMotion then nil else T)end)end function l.
ToggleHide(N)if N.animating then return end if N.hidden then N:Show()else N:Hide()end end function l.ToggleMinimise(N)if
N.animating or N.hidden then return end if N._sia then N._sia:window(if N.minimised then'restore'else'minimise')end if N
._searching then g.close(N,{showTabs=true})end h.close(N)N.animating=true local O,P=TweenInfo.new(0.5,Enum.EasingStyle.
Exponential,Enum.EasingDirection.Out),if N.settings.reducedMotion then nil else TweenInfo.new(0.4,Enum.EasingStyle.
Exponential,Enum.EasingDirection.Out)if N.minimised then N.minimised=false af.assign(N.minimiseAction.iconLabel,'Image',
al.icons.minimise)N:_transition(N.main,O,{Size=N.size})N:_fadeSurfaces(true,P)N:_transition(N.drag.drag,O,{Position=
UDim2.new(N.main.Position.X.Scale,N.main.Position.X.Offset,N.main.Position.Y.Scale,N.main.Position.Y.Offset+N.size.Y.
Offset/2+15)})N:_afterMotion(0.2,function()if N.minimised or N.hidden then return end N:_setContentVisible(true)for Q,R
in pairs(N.tabs)do if not R.neglectSelector and R.topbarItem then R.topbarItem.Visible=true R:_applyVisual(if N.
selectedTab==R then'selected'else'unselected',P)end end N:_setTabSectionsVisible(true)N:_setTabSectionsShown(true,P)N:
_revealElements(0.035,0.4)end)N:_afterMotion(0.5,function()N.animating=false end)else N.minimised=true af.assign(N.
minimiseAction.iconLabel,'Image',al.icons.maximise)N:_fadeSelectedElementsOut()for Q,R in pairs(N.tabs)do if not R.
neglectSelector and R.topbarItem then R:_applyVisual('hidden',P)end end N:_setTabSectionsShown(false,P)N:_afterMotion(
0.3,function()if not N.minimised then return end N:_setContentVisible(false)for Q,R in pairs(N.tabs)do if not R.
neglectSelector and R.topbarItem then R.topbarItem.Visible=false end end N:_setTabSectionsVisible(false)end)N:
_fadeSurfaces(false,P)N:_transition(N.main,O,{Size=UDim2.fromOffset(N.size.X.Offset,N.layout.topbarHeight)})N:
_transition(N.drag.drag,O,{Position=UDim2.new(N.main.Position.X.Scale,N.main.Position.X.Offset,N.main.Position.Y.Scale,N
.main.Position.Y.Offset+N.layout.topbarHeight/2+15)})N:_afterMotion(0.5,function()N.animating=false end)end end function
l._syncDragBar(N)local O=N.drag and N.drag.drag if not O then return end local P,Q=N.main.Position,N.size.Y.Offset/2+15
O.Position=UDim2.new(P.X.Scale,P.X.Offset,P.Y.Scale,P.Y.Offset+Q)end function l._clampedPosition(N,O:UDim2):UDim2 if not
N.settings or not N.settings.keepOnScreen then return O end if O.X.Scale~=0 or O.Y.Scale~=0 then return O end local P,Q,
R,S=N.screenGui.AbsoluteSize,N.size.X.Offset/2,N.size.Y.Offset/2,8 local T,U=math.clamp(O.X.Offset,Q+S,math.max(Q+S,P.X-
Q-S)),math.clamp(O.Y.Offset,R+S,math.max(R+S,P.Y-R-S))if T==O.X.Offset and U==O.Y.Offset then return O end return UDim2.
fromOffset(T,U)end function l._clampToScreen(N)N.main.Position=N:_clampedPosition(N.main.Position)end function l.
_applyWindowSize(N)if N.unloaded then return end local O=A(N.layout.mode)local P=O~=N.size N.size=O N:_applyRailWidth()
if N.hidden or N.minimised or N.animating or N._revealing then N._pendingResize=N._pendingResize or P return end if not
P and not N._pendingResize then return end N._pendingResize=false N.main.Size=O N:_clampToScreen()N:_syncDragBar()end
function l._applyRailWidth(N)if N.layout.mode~='sidebar'then return end i.applyWidth(N,e.railWidthFor(N.layout,N.size.X.
Offset))end function l._watchViewport(N)local O,P:RBXScriptConnection?=false local function Q()if O then return end O=
true task.defer(function()O=false N:_applyWindowSize()end)end local function R()if P then N:Disconnect(P)P=nil end local
S=j.workspace.CurrentCamera if S then P=N:Connect(S:GetPropertyChangedSignal'ViewportSize',Q)end Q()end N:Connect(j.
workspace:GetPropertyChangedSignal'CurrentCamera',R)R()local S=0 N:Connect(j.runService.Heartbeat,function(T:number)S+=T
if S<z then return end S=0 N:_applyWindowSize()end)end function l._bindKeybind(N)N:Connect(j.userInputService.InputBegan
,function(O,P)if P or N._recordingKeybind then return end local Q=N.settings.toggleKeybind if Q~=Enum.KeyCode.Unknown
and(O.KeyCode==Q or O.UserInputType==Q)then N:ToggleHide()end end)end function l._bindMouseOverride(N)local O=j.
userInputService local function P()return N.settings.mouseOverride and not j.secureMode and not N.hidden and not N.
minimised end local function Q()if not P()then return end if O:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)then
return end if O.MouseBehavior~=Enum.MouseBehavior.Default then O.MouseBehavior=Enum.MouseBehavior.Default end if not O.
MouseIconEnabled then O.MouseIconEnabled=true end end N:Connect(O:GetPropertyChangedSignal'MouseBehavior',Q)N:Connect(O:
GetPropertyChangedSignal'MouseIconEnabled',Q)N:Connect(O.InputEnded,function(R)if R.UserInputType==Enum.UserInputType.
MouseButton2 then Q()end end)N._freeMouse=Q end function l._bindSparkles(N)
	if type(__kun1SparkleAsset) ~= 'string' then return end
	local _spLastAt, _spLastX, _spLastY = -math.huge, 0, 0
	local _spAlive = 0
	N:Connect(j.userInputService.InputChanged, function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseMovement then return end
		if N.hidden or N.minimised or N.settings.reducedMotion or not N:_interactive() then return end
		local main = N.main
		local size = main.AbsoluteSize
		if size.Y <= 120 then return end
		local m = j.userInputService:GetMouseLocation()
		if N.screenGui and N.screenGui.IgnoreGuiInset then m -= j.guiService:GetGuiInset() end
		local abs = main.AbsolutePosition
		local relX, relY = m.X - abs.X, m.Y - abs.Y
		if relX < 0 or relY < 0 or relX > size.X or relY > size.Y then return end
		local now = os.clock()
		if now - _spLastAt < 0.04 then return end
		local ddx, ddy = m.X - _spLastX, m.Y - _spLastY
		if ddx * ddx + ddy * ddy < 144 then return end
		if _spAlive >= 28 then return end
		_spLastAt, _spLastX, _spLastY = now, m.X, m.Y
		_spAlive += 1
		local s = math.random(8, 14)
		local spark = Instance.new('ImageLabel')
		spark.Name = 'Sparkle'
		spark.AnchorPoint = Vector2.new(0.5, 0.5)
		spark.Position = UDim2.fromOffset(relX, relY)
		spark.Size = UDim2.fromOffset(s, s)
		spark.BackgroundTransparency = 1
		spark.BorderSizePixel = 0
		spark.Image = __kun1SparkleAsset
		spark.ImageTransparency = 0.15
		spark.Rotation = math.random(0, 180)
		spark.ImageColor3 = if math.random() < 0.35 then Color3.fromRGB(244, 252, 248) else Color3.fromRGB(94, 234, 212)
		spark.ZIndex = 900
		spark.Parent = main
		local tw = j.tweenService:Create(spark, TweenInfo.new(math.random(55, 90) / 100, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = UDim2.fromOffset(s * 2, s * 2),
			ImageTransparency = 1,
			Rotation = spark.Rotation + 120,
			Position = UDim2.fromOffset(relX, relY - 12),
		})
		tw.Completed:Once(function()
			_spAlive -= 1
			spark:Destroy()
		end)
		tw:Play()
	end)
end function l._bindTopbarDrag(N)local O,P,Q,R=j.userInputService,Vector2.
zero,(Vector2.zero)if N.screenGui and N.screenGui.IgnoreGuiInset then Q=j.guiService:GetGuiInset()end local function S()
local T=aj.position(R)+P+Q local U,V=T.X,T.Y if N.settings and N.settings.keepOnScreen then local W,X,Y=N.main.
AbsoluteSize,N.screenGui.AbsoluteSize,8 local Z,_=W.X/2,W.Y/2 U=math.clamp(U,Z+Y,math.max(Z+Y,X.X-Z-Y))V=math.clamp(V,_+
Y,math.max(_+Y,X.Y-_-Y))end return UDim2.fromOffset(U,V)end local function T(U,V)for W,X in{N.tabList,N.actionContainer}
do local Y,Z=X.AbsolutePosition,X.AbsoluteSize if U>=Y.X and U<=Y.X+Z.X and V>=Y.Y and V<=Y.Y+Z.Y then return true end
end return false end N:Connect(N.topbar.InputBegan,function(U,V)if V or aj.held(R)then return end local W=U.
UserInputType.Name if W~='MouseButton1'and W~='Touch'then return end if T(U.Position.X,U.Position.Y)then return end if
not N:_interactive()then return end R=U if N.screenGui and N.screenGui.IgnoreGuiInset then Q=j.guiService:GetGuiInset()
end P=N.main.AbsolutePosition+N.main.AbsoluteSize*N.main.AnchorPoint-aj.position(U)end)N:Connect(O.InputEnded,function(U
)if R and aj.releases(R,U)then R=nil end end)N:Connect(O.WindowFocusReleased,function()R=nil end)N:Connect(j.runService.
RenderStepped,function()if not R then return end if not N:_interactive()or not aj.held(R)then R=nil return end N.main.
Position=S()if N.drag and N.drag.drag then local U=N.main.Position N.drag.drag.Position=UDim2.new(U.X.Scale,U.X.Offset,U
.Y.Scale,U.Y.Offset+(N.main.Size.Y.Offset/2+15))end end)end function l._buildSettingsUI(N)N.rfSettings:CreateSection{
name='General'}N.rfSettings:CreateKeybind{name='Toggle Keybind',icon=al.icons.search,value=N.settings.toggleKeybind,
isMenuToggle=true,onChanged=function(O)N.settings.toggleKeybind=O N:SaveSettings()end}local O=N.rfSettings:CreateToggle{
name='Unlock cursor while open',description=
[[Unlocks the cursor while the menu is open so you can configure in FPS games that lock it.]],value=N.settings.
mouseOverride and not j.secureMode,callback=function(O)N.settings.mouseOverride=O N:SaveSettings()end}if j.secureMode
then O:Lock[[Off in secure mode, since a game can see the cursor being unlocked.]]end N.rfSettings:CreateToggle{name=
'Welcome toast',description=[[Shows a 'Signed in as' toast the first time you open the menu on a new account.]],value=N.
settings.welcomeToast,callback=function(P)N.settings.welcomeToast=P N:SaveSettings()end}N.rfSettings:CreateToggle{name=
'Haptics',description=[[A subtle tap as you interact, on devices that support haptics.]],value=N.settings.haptics,
callback=function(P)N.settings.haptics=P c.setEnabled(P)N:SaveSettings()end}N.rfSettings:CreateSection{name='Window'}N.rfSettings:CreateToggle{name=
'Reduced motion',description='Skips window, tab and section animations.',value=N.settings.reducedMotion,callback=
function(P)N.settings.reducedMotion=P N:_applyMotion()N:SaveSettings()end}if N.layout.mode=='sidebar'and N.profile then
N.rfSettings:CreateToggle{name='Show profile',description=
[[Shows your avatar and name at the base of the sidebar. Turn it off to keep them out of a stream or a screenshot.]],
value=N.settings.showProfile,callback=function(P)i.setProfileEnabled(N,P)N:SaveSettings()end}end N.rfSettings:
CreateToggle{name='Keep window on screen',description=
[[Stops the window being dragged off the edge of the screen and lost.]],value=N.settings.keepOnScreen,callback=function(
P)N.settings.keepOnScreen=P N:SaveSettings()end}N.rfSettings:CreateButton{name='Reset Window Position',callback=function
()N:_transition(N.main,TweenInfo.new(0.5,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),{Position=UDim2.new(0.5,
0,0.5,0)})N:_transition(N.drag.drag,TweenInfo.new(0.5,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),{Position=
UDim2.new(0.5,0,0.5,N.size.Y.Offset/2+15)})end}if next(N.configuration)~=nil then N.rfSettings:CreateSection{name=
'Configurations'}local P,Q,R=(N:ListConfigs()[1])local function S()local T=N:ListConfigs()Q:Refresh(T)if P and not table
.find(T,P)then P=T[1]end if P then Q:Set(P,true)end end Q=N.rfSettings:CreateDropdown{name='Saved Configurations',icon=
al.icons.config,options=N:ListConfigs(),value=P,placeholder='No saved configurations',callback=function(T)P=T end}R=N.
rfSettings:CreateInput{name='Configuration Name',description=
[[Name a new configuration, or leave blank to overwrite the selected one.]],placeholder='e.g. PvP Loadout',clearOnFocus=
false}local T=N.rfSettings:CreateGroup()T:CreateButton{name='Save',icon=al.icons.config,callback=function()local U=R.
value if U==''then U=P end if not U or U==''then N:Toast{title=am.resolve'Name your configuration first'}return end U=ai
.sanitizeFile(U)if U==''then N:Toast{title=am.resolve'Invalid configuration name'}return end local function V()if N.
unloaded then return end if N:Save(U)then R:Set''P=U S()N:Toast{title=am.resolve'Saved configuration',subtitle=U,icon=al
.icons.config}else N:Toast{title=am.resolve"Couldn't save configuration",subtitle=U}end end if ah.exists(N,U)==false
then V()return end N:Popup{title='Overwrite configuration',subtitle=U,content=
'Saving replaces the values in this configuration.',options={{text='Cancel'},{text='Overwrite',style='danger',callback=V
}}}end}T:CreateButton{name='Load',callback=function()if not P or P==''then N:Toast{title=am.resolve
'Pick a configuration to load'}return end local U,V=N:_applyNamedConfig(P)if U then N:Toast{title=am.resolve
'Loaded configuration',subtitle=P}elseif V=='save'then N:Toast{title=am.resolve"Couldn't save the default configuration"
,subtitle=P}else N:Toast{title=am.resolve"Couldn't load configuration",subtitle=P}end end}T:CreateButton{name='Delete',
callback=function()local U=P if not U or U==''then N:Toast{title=am.resolve'Pick a configuration to delete'}return end
if N:DeleteConfig(U)then S()N:Toast{title=am.resolve'Deleted configuration',subtitle=U}else N:Toast{title=am.resolve
"Couldn't delete configuration",subtitle=U}end end}end N.rfSettings:CreateButton{name='Reset to defaults',callback=
function()N:Popup{title='Reset to defaults',content=if N.configuration.autoSave then
'This resets the script\u{2019}s controls and saves the new values in your default configuration.'else
'This resets the script\u{2019}s controls to their original values.',options={{text='Cancel'},{text='Reset controls',
style='danger',callback=function()local P,Q=N:ResetDefaults()if not P and not N.unloaded then N:Toast{title=am.resolve(
if Q=='save'then"Couldn't save the default configuration"else"Some controls couldn't be reset")}end end}}}end}end
function l.SetProfile(N,O)N.profileText=O i.setSubtitle(N,O)end function l.SaveSettings(N)return ah.saveSettings(N)end
function l._applyMotion(N)if N.elementsLayout then N.elementsLayout.Animated=not N.settings.reducedMotion end N:
_syncLiveAnimation()end function l.LoadSettings(N)local O=ah.loadSettings(N)N:_applyMotion()return O end function l.
_roundCorners(N,O,P)if not P or not C then return N:Create('UICorner',{Parent=O},{CornerRadius='CornerRoundness'})end
local Q,R={Parent=O},{}for S,T in B do Q[T]=UDim.new(0,0)end for S,T in P do Q[T]=nil R[T]='CornerRoundness'end return N
:Create('UICorner',Q,R)end function l._setElementLocked(N,O,P,Q)P=P==true local R=O.locked==true if R==P and not(P and Q
)then return end O.locked=P if P and O.recording then O:_stopRecording()end if not O.lockScrim then N:_buildLockScrim(O)
end local S=TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out)if P then O.lockScrim.Visible=true end j.
tweenService:Create(O.lockScrim,S,{BackgroundTransparency=if P then v else 1}):Play()if not P then task.delay(S.Time,
function()if not O.locked and O.lockScrim then O.lockScrim.Visible=false end end)end local T=O.descriptor if not T then
return end local U=if P then Q or'This element is locked.'else T.description N:_bindLocale(T.titleLabel,'Text',U)j.
tweenService:Create(T.titleLabel,S,{TextTransparency=if P then w else 0.7}):Play()end function l._buildLockScrim(N,O)O.
lockScrim=N:Create('TextButton',{Name='ElementLock',Active=true,AutoButtonColor=false,Size=UDim2.fromScale(1,1),
BorderSizePixel=0,Text='',TextTransparency=1,ZIndex=al.zIndex.elementLock,Visible=false,BackgroundTransparency=1,Parent=
O.main},{BackgroundColor3={'WindowColor',G}})N:Create('UICorner',{Parent=O.lockScrim},{CornerRadius=
'ElementCornerRadius'})end function l._setContentVisible(N,O)N.elements.Visible=O N.tabList.Visible=O if O then N:
_jumpTo(if N.selectedTab then N.selectedTab.tabPage else N.searchPage)end if N.sidebar then N.sidebar.Visible=O end end
function l._fadeSurfaces(N,O,P)local Q={[N.windowShadow]={Transparency=if O then 0.6 else 1},[N.windowStroke]={
Transparency=if O then 0.95 else 1},[N.bottomFade]={BackgroundTransparency=if O then 0 else 1}}if N.elementsStroke then
Q[N.elements]={BackgroundTransparency=if O then N.layout.cardTransparency else 1}Q[N.elementsStroke]={Transparency=if O
then 0 else 1}end if N.bgBlur then local _bv=N.bgBlur local _bgen=(N._bgGen or 0)+1 N._bgGen=_bgen if O then _bv.Visible=true else task.delay((P and P.Time or 0.4)+0.17,function()if N._bgGen==_bgen and _bv.Parent then _bv.Visible=false end end)end end for R,S in Q do if P then j.tweenService:Create(R,P,S):Play()else for T,U in S do R[T]=U end end end i
.setProfileShown(N,O,P)end function l._fadeSelectedElementsOut(N)if N.selectedTab then local O=N.selectedTab.tabPage
local P=O.AbsolutePosition.Y local Q=P+O.AbsoluteWindowSize.Y for R,S in ipairs(N.selectedTab.elements)do local T=S.main
local U=not N.settings.reducedMotion and T.Visible and T.AbsolutePosition.Y<Q and T.AbsolutePosition.Y+T.AbsoluteSize.Y>
P S:_setShown(false,U)end end end function l._revealElements(N,O,P)for Q,R in pairs(N.tabs)do if R~=N.selectedTab then
for S,T in ipairs(R.elements)do T:_setShown(true,false)end end end local Q=N.selectedTab if not Q then return end if N.
settings.reducedMotion then for R,S in ipairs(Q.elements)do S:_setShown(true,false)end return end local R=Q.tabPage
local S=R.AbsolutePosition.Y local T,U,V=S+R.AbsoluteWindowSize.Y,math.floor(P/O),0 for W,X in ipairs(Q.elements)do
local Y=X.main.AbsolutePosition.Y local Z=X.main.Visible and(Y+X.main.AbsoluteSize.Y)>S and Y<T if Z then X:_setShown(
true,true)V+=1 if V<=U then task.wait(O)end else X:_setShown(true,false)end end end function l.Show(N)if N.animating or
not N.hidden then return end N.animating=true N._revealing=true if N._sia then N._sia:window(if N._siaShown then
'restore'else'open')end N._siaShown=true if N.configuration.autoLoad and not N._autoLoaded then N._autoLoaded=true local
O,P=pcall(N.Load,N)if not O then b.warn('0xKun1 UI: Failed to load configuration - '..tostring(P))end end N.hidden=false
N.minimised=false if N._themeRefreshPending then N._themeRefreshPending=false N:_refreshElementThemes()end N.
collapsedInteract.Visible=false if N._freeMouse then N._freeMouse()end if N.hasShownOnce then N:_quickRestore()else N.
hasShownOnce=true N:_firstShow()end end function l._quickRestore(N)local O=N:_clampedPosition(N._restorePosition or
UDim2.new(0.5,0,0.5,0))N._restorePosition=O local P,Q,R=TweenInfo.new(0.35,Enum.EasingStyle.Exponential,Enum.
EasingDirection.InOut),TweenInfo.new(0.35,Enum.EasingStyle.Exponential,Enum.EasingDirection.InOut),if N.settings.
reducedMotion then nil else TweenInfo.new(0.28,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out)f.
setCollapsedShown(N,false,if N.settings.reducedMotion then nil else TweenInfo.new(0.15,Enum.EasingStyle.Quint,Enum.
EasingDirection.Out))N:_transition(N.main,P,{Size=N.size,Position=O},function()if N.hidden or N.unloaded then return end
N._collapsedShown=false H(N,true)end)N:_transition(N.windowCorner,Q,{CornerRadius=N.theme.CornerRoundness})N:
_afterMotion(0.22,function()N.topbar.Visible=true N:_setContentVisible(true)N:_fadeSurfaces(true,R)if N.topbarIcon then
N:_transition(N.topbarIcon,R,{ImageTransparency=0})end if N.title then N:_transition(N.title,R,{TextTransparency=0})end
if N.subtitle then N:_transition(N.subtitle,R,{TextTransparency=0.7})end for S,T in ipairs(N.actionContainer:
GetChildren())do if T:IsA'Frame'then N:_transition(T.ImageLabel,R,{ImageTransparency=0.6})end end if N.settingsAction
and N.selectedTab==N.rfSettings then N:_transition(N.settingsAction.iconLabel,R,{ImageTransparency=0.2})end for S,T in N
.tags do T:_setShown(true,R)end for S,T in pairs(N.tabs)do if not T.neglectSelector and T.topbarItem then T.topbarItem.
Visible=true T:_applyVisual(if N.selectedTab==T then'selected'else'unselected',R)end end N:_setTabSectionsVisible(true)N
:_setTabSectionsShown(true,R)N:_revealElements(0.035,0.4)end)N:_afterMotion(0.22,function()N.drag.drag.Position=UDim2.
new(O.X.Scale,O.X.Offset,O.Y.Scale,O.Y.Offset+N.size.Y.Offset/2+15)N.drag.dragCosmetic.Size=UDim2.fromOffset(0,4)N.drag.
dragCosmetic.BackgroundTransparency=1 N.drag.drag.Visible=true N:_transition(N.drag.dragCosmetic,P,{Size=UDim2.
fromOffset(100,4),BackgroundTransparency=0.7})end)N:_afterMotion(0.6,function()N.animating=false N._revealing=false end)
end function l._firstShow(N)if N.settings.reducedMotion then N.main.Visible=true N.main.BackgroundTransparency=0 N:
_quickRestore()else N:_introAnimation()end local O=j.localPlayer if O and N.settings.welcomeToast and f.isNewUser()then
N:Toast{title=O.DisplayName,subtitle=am.resolve'Signed in as',subtitleAbove=true,avatar=O.UserId,minWidth=220}end end
function l._introAnimation(N)N:_setContentVisible(true)N.drag.drag.Visible=false N.main.Visible=true j.tweenService:
Create(N.main,TweenInfo.new(1,Enum.EasingStyle.Exponential,Enum.EasingDirection.InOut),{BackgroundTransparency=0,Size=N.
size}):Play()task.wait(0.85)N:_fadeSurfaces(true,TweenInfo.new(0.6,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out
))task.wait(0.3)if N.icon then j.tweenService:Create(N.topbarIcon,TweenInfo.new(0.6,Enum.EasingStyle.Exponential,Enum.
EasingDirection.Out),{ImageTransparency=0}):Play()end if N.title then j.tweenService:Create(N.title,TweenInfo.new(0.4,
Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),{TextTransparency=0}):Play()end task.wait(0.1)if N.subtitle then
j.tweenService:Create(N.subtitle,TweenInfo.new(0.4,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),{
TextTransparency=0.7}):Play()end for O,P in ipairs(N.actionContainer:GetChildren())do if P:IsA'Frame'then task.wait(0.02
)j.tweenService:Create(P.ImageLabel,TweenInfo.new(0.4,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),{
ImageTransparency=0.6}):Play()end end for O,P in N.tags do P:_setShown(true,TweenInfo.new(0.4,Enum.EasingStyle.
Exponential,Enum.EasingDirection.Out))end task.wait(0.2)task.spawn(function()local O=TweenInfo.new(0.4,Enum.EasingStyle.
Quint,Enum.EasingDirection.Out)N:_setTabSectionsVisible(true)N:_setTabSectionsShown(true,O)local P=0 for Q,R in pairs(N.
tabs)do if not R.neglectSelector then R.topbarItem.Visible=true R:_applyVisual(if N.selectedTab==R then'selected'else
'unselected',O)R:_spinGradients()P+=1 if P<=y then task.wait(x)end end end end)N:_revealElements(0.03,2)task.wait(1)N:
_syncDragBar()N.drag.drag.Visible=true j.tweenService:Create(N.drag.dragCosmetic,TweenInfo.new(0.6,Enum.EasingStyle.
Exponential,Enum.EasingDirection.Out),{BackgroundTransparency=0.7}):Play()j.tweenService:Create(N.drag.dragCosmetic,
TweenInfo.new(1,Enum.EasingStyle.Exponential,Enum.EasingDirection.Out),{Size=UDim2.fromOffset(100,4)}):Play()N.animating
=false N._revealing=false end function l.GetPath(N)return ah.getPath(N)end function l.Save(N,O)if O~=nil and(type(O)~=
'string'or O=='')then return false end return ah.save(N,O)end function l.Load(N,O)if O~=nil and(type(O)~='string'or O==
'')then return false end local P=ah.load(N,O)if N._savePending and not ah.unread(N)then N._savePending=false N:Save()end
return P end function l._applyNamedConfig(N,O)if not N:Load(O)then return false end local P,Q=ah.getPath(N)local R=N.
_loadedConfigPath N._loadedConfigPath=Q if not N:Save()then N._loadedConfigPath=R return false,'save'end return true end
local function N(O,P)for Q,R in O.elements do if R.__type=='Group'then N(R,P)elseif R._valueEvents or R.collapsible then
table.insert(P,R)end end end local function O(P)if P.collapsible then P:SetCollapsed(P._defaultCollapsed)elseif not ak.
isDefault(P)then P:Reset()end end function l.ResetDefaults(P)if P.unloaded or P._loading then return false,'busy'end
local Q={}for R,S in P.tabs do if S~=P.rfSettings then N(S,Q)end end local R=true P._loading=true for S,T in Q do if not
T._destroyed then local U=pcall(O,T)if not U then R=false end end end P._loading=false for S,T in Q do if not T.
_destroyed then local U=if T.collapsible then T.collapsed==T._defaultCollapsed else ak.isDefault(T)if not U then R=false
break end end end if not R or P.unloaded then return false,'control'end if P.configuration.autoSave and not P:_autoSave(
)then return false,'save'end return true,nil end function l.ListConfigs(P)return ah.list(P)end function l.DeleteConfig(P
,Q)return ah.delete(P,Q)end function l.Get(P,Q)local R=P.controls[Q]return R and R.value end function l.Set(P,Q,R)local
S=P.controls[Q]if not S then return false end S:Set(R)return true end function l._jumpTo(P,Q)if not Q then return end
local function R()for S,T in P.elements:GetChildren()do if T:IsA'ScrollingFrame'then T.Position=UDim2.fromScale(0.5,0.5)
T.Visible=T==Q end end end local S=P.elementsLayout if not S then R()return end local T=(P._pageRequest or 0)+1 P.
_pageRequest=T local function U()return not P.unloaded and P._pageRequest==T and Q.Parent==P.elements and P.elements.
Visible and not P.hidden end local function V()if S.CurrentPage~=Q then return false end local W,X=P.elements.
AbsolutePosition+P.elements.AbsoluteSize/2,Q.AbsolutePosition+Q.AbsoluteSize/2 return(X-W).Magnitude<=2 end pcall(S.
JumpTo,S,Q)if not U()then return end task.delay(S.TweenTime+0.1,function()if not U()or V()then return end local W=S.
Animated S.Animated=false pcall(S.JumpTo,S,Q)S.Animated=W task.delay(0.1,function()if not U()or V()then return end P:
DestroySubtree(S)P.elementsLayout=nil R()end)end)end function l.Navigate(P,Q)if Q==nil then return end local R for S,T
in P.tabs do if T==Q or T.name==Q or T.tabPage==Q then R=T break end end if not R then return end R:Select()end function
l.Create(P,Q,R,S)assert(typeof(Q)=='string','Invalid argument #1 (string expected)')local T=Instance.new(Q)if S and P.
theme then for U,V in S do T[U]=(if typeof(V)=='table'then V[2](P.theme[V[1] ])else P.theme[V])end P.themeProperties[T]=
S end if R then for U,V in R do if am.isToken(V)then P:_bindLocale(T,U,am.sourceOf(V))else af.assign(T,U,V)end end end
if Q=='UICorner'then T.CornerRadius=UDim.new(0,0)end table.insert(P.instances,T)return T end function l._bindLocale(P,Q,R,S)Q[R]=am.resolve(S)local T=P.localeProperties[Q]if
not T then T={}P.localeProperties[Q]=T end T[R]=S end function l.SetLocale(P,Q)am.setActive(Q)for R,S in P.
localeProperties do for T,U in S do R[T]=am.resolve(U)end end g.refresh(P)end function l.SetTranslator(P,Q)am.translator
=Q end function l.RegisterTranslations(P,Q)am.register(Q)P:SetLocale(am.current)end function l.CreateGlow(P,Q,R,S,T)
local U={BlurRadius=UDim.new(0,S),Transparency=T,ZIndex=-1,Parent=Q}if typeof(R)=='string'then return P:Create(
'UIShadow',U,{Color={R,function(V)return if typeof(V)=='ColorSequence'then V.Keypoints[1].Value else V end}})end U.Color
=R return P:Create('UIShadow',U)end function l._flashResult(P,Q,R)local S=Q.box if not S then return end local T,U,V,W,X
,Y=Q.glow,Q.boxStroke,R and al.accent.on or P.theme.ErrorColor,R and al.accent.onStroke or P.theme.ErrorStrokeColor,
TweenInfo.new(0.1,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),TweenInfo.new(0.45,Enum.EasingStyle.Quint,Enum.
EasingDirection.Out)j.tweenService:Create(S,X,{BackgroundColor3=V}):Play()if U then j.tweenService:Create(U,X,{Color=W,
Transparency=0.4}):Play()end if T then j.tweenService:Create(T,X,{Color=W,Transparency=0.6}):Play()end Q._flashToken=(Q.
_flashToken or 0)+1 local Z=Q._flashToken task.delay(0.22,function()if Q._flashToken~=Z then return end j.tweenService:
Create(S,Y,{BackgroundColor3=P.theme.FieldBackground}):Play()if U then j.tweenService:Create(U,Y,{Color=P.theme.
SurfaceStroke,Transparency=0.85}):Play()end if T then j.tweenService:Create(T,Y,{Color=P.theme.FieldGlow,Transparency=Q.
_glowIdle or 1}):Play()end end)end function l.CreateHoverOverlay(P,Q)local R=P:Create('Frame',{BackgroundColor3=Color3.
fromRGB(255,255,255),BackgroundTransparency=1,Size=UDim2.fromScale(1,1),BorderSizePixel=0,ZIndex=1,Parent=Q})P:Create(
'UICorner',{Parent=R},{CornerRadius='ElementCornerRadius'})return R end function l._wireElementHover(P,Q)local R,S=
TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),P.theme P:ConnectFor(Q,Q.main.MouseEnter,function()
if not P:_interactive()then return end j.tweenService:Create(Q.stroke,R,{Transparency=S.ElementStrokeHoverTransparency,
Color=S.ElementStrokeHover}):Play()j.tweenService:Create(Q.title,R,{TextColor3=S.ElementTextHoverColor}):Play()if Q.
hoverOverlay then j.tweenService:Create(Q.hoverOverlay,R,{BackgroundTransparency=0.97}):Play()end end)P:ConnectFor(Q,Q.
main.MouseLeave,function()j.tweenService:Create(Q.stroke,R,{Transparency=S.ElementStrokeTransparency,Color=S.
ElementStroke}):Play()j.tweenService:Create(Q.title,R,{TextColor3=S.ContentColor}):Play()if Q.hoverOverlay then j.
tweenService:Create(Q.hoverOverlay,R,{BackgroundTransparency=1}):Play()end end)end function l._runGuarded(P,Q,R,...)
local S=Q.tab while S and S.tab do S=S.tab end if Q.locked or(S and S.locked)then P:_siaUsed(Q,'dead')return end local T
=table.pack(...)task.spawn(function()local U,V=pcall(function()return R(table.unpack(T,1,T.n))end)if not U and P._sia
then P._sia:error(Q._sia)end if U or Q._errored then return end Q._errored=true local W=Q.flashTarget or Q.main local X,
Y=W.BackgroundColor3,TweenInfo.new(0.25,Enum.EasingStyle.Quint,Enum.EasingDirection.Out)j.tweenService:Create(W,Y,{
BackgroundColor3=P.theme.ErrorColor}):Play()if Q.stroke then j.tweenService:Create(Q.stroke,Y,{Color=P.theme.
ErrorStrokeColor}):Play()end if Q.title then Q.title.Text=am.resolve'Error, log recorded in console.'end b.warn(`0xKun1 UI encountered an error, with the callback for a {
Q.__type} component named '{Q.name}':`)b.print(V)task.wait(1)if Q.title then Q.title.Text=am.resolve(Q.name)end j.
tweenService:Create(W,TweenInfo.new(0.4,Enum.EasingStyle.Quint,Enum.EasingDirection.In),{BackgroundColor3=if Q.__type==
'Custom'then X else Color3.fromRGB(255,255,255)}):Play()if Q.stroke then j.tweenService:Create(Q.stroke,TweenInfo.new(
0.6,Enum.EasingStyle.Quint,Enum.EasingDirection.Out),{Color=P.theme.ElementStroke}):Play()end Q._errored=false end)end
function l.StyleElementBody(P,Q)P:Create('UIGradient',{Rotation=270,Parent=Q},{Color='ElementGradient'})P:Create(
'UICorner',{Parent=Q},{CornerRadius='ElementCornerRadius'})if type(__kun1BlobAsset)=='string' and Q.ClassName~='TextButton' and not Q:FindFirstChild('CardBlur',true) then
	local _cbWrap=P:Create('Frame',{Name='CardBlurWrap',Size=UDim2.fromOffset(0,0),BackgroundTransparency=1,BorderSizePixel=0,LayoutOrder=-1000000,Parent=Q})
	local _cb=P:Create('ImageLabel',{Name='CardBlur',Image='',BackgroundColor3=Color3.fromRGB(3,8,9),BackgroundTransparency=0.60,BorderSizePixel=0,Size=UDim2.fromOffset(0,0),Position=UDim2.fromOffset(0,0),AnchorPoint=Vector2.new(0,0),ZIndex=1,Parent=_cbWrap})
	local _cbSync=function()local _d=Q.AbsolutePosition-_cbWrap.AbsolutePosition _cb.Size=UDim2.fromOffset(Q.AbsoluteSize.X,Q.AbsoluteSize.Y)_cb.Position=UDim2.fromOffset(_d.X,_d.Y)end
	P:Connect(Q:GetPropertyChangedSignal('AbsoluteSize'),_cbSync)
	P:Connect(Q:GetPropertyChangedSignal('AbsolutePosition'),_cbSync)
	P:Connect(_cbWrap:GetPropertyChangedSignal('AbsolutePosition'),_cbSync)
	_cbSync()
	P:Create('UICorner',{Parent=_cb},{CornerRadius='ElementCornerRadius'})
end return P:Create('UIStroke',{Transparency=1,Parent=Q},{Color=
'ElementStroke',Transparency='ElementStrokeTransparency'})end function l._buildCompactRow(P,Q,R,S)local T=P:Create(
'Frame',{Name=R,Size=UDim2.fromOffset(0,u),AutomaticSize=Enum.AutomaticSize.X,ClipsDescendants=true,BackgroundColor3=
Color3.fromRGB(255,255,255),BorderSizePixel=0,BackgroundTransparency=1,Parent=Q.tabPage},{BackgroundTransparency=
'ElementTransparency'})local U=P:StyleElementBody(T)P:Create('UIFlexItem',{FlexMode=Enum.UIFlexMode.Fill,Parent=T})P:
Create('UIListLayout',{FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,
HorizontalFlex=Enum.UIFlexAlignment.Fill,Parent=T})local V=P:Create('TextButton',{Text='',BackgroundColor3=Color3.
fromRGB(255,255,255),BackgroundTransparency=1,AutomaticSize=Enum.AutomaticSize.X,Size=UDim2.fromOffset(0,u),
BorderSizePixel=0,TextTransparency=1,ZIndex=S or 1,Parent=T})P:Create('UICorner',{Parent=V},{CornerRadius=
'ElementCornerRadius'})return T,U,V end function l.StyleElementPanel(P,Q)P:Create('UIGradient',{Rotation=270,Parent=Q},{
Color='ElementGradient'})P:Create('UICorner',{Parent=Q},{CornerRadius='ElementCornerRadius'})local R=P:Create('UIStroke'
,{Color=Color3.fromRGB(255,255,255),Transparency=1,Parent=Q})P:Create('UIGradient',{Rotation=270,Parent=R},{Color=
'ElementStrokeGradient'})return R end function l._reveal(P,Q,R,S,T)if not Q then return end if S and not P.settings.
reducedMotion then j.tweenService:Create(Q,T or m,R):Play()else for U,V in R do Q[U]=V end end end function l.
_revealCommon(P,Q,R)P:_reveal(Q.stroke,{Transparency=P.theme.ElementStrokeTransparency},R)P:_reveal(Q.title,{
TextTransparency=0},R)P:_reveal(Q.main,{BackgroundTransparency=P.theme.ElementTransparency or 0},R)local _cb=Q.main:FindFirstChild('CardBlur',true)if _cb then P:_reveal(_cb,{BackgroundTransparency=0.60},R)end if Q.iconLabel then P
:_reveal(Q.iconLabel,{ImageTransparency=0},R)end if Q.descriptor then local S=if Q.locked then w else 0.7 P:_reveal(Q.
descriptor.titleLabel,{TextTransparency=S},R)end end function l._hideCommon(P,Q,R)P:_reveal(Q.stroke,{Transparency=1},R)
P:_reveal(Q.title,{TextTransparency=1},R)P:_reveal(Q.main,{BackgroundTransparency=1},R)local _cb=Q.main:FindFirstChild('CardBlur',true)if _cb then P:_reveal(_cb,{BackgroundTransparency=1},R)end if Q.iconLabel then P:_reveal(Q.
iconLabel,{ImageTransparency=1},R)end if Q.descriptor then P:_reveal(Q.descriptor.titleLabel,{TextTransparency=1},R)end
end function l._collapsedRect(P)local Q=if P.showIconOnly then o else n if P._collapsedPosition then return P.
_collapsedPosition,Q end local R=UDim2.new(p.X.Scale,p.X.Offset,p.Y.Scale,p.Y.Offset+Q.Y.Offset/2)return R,Q end
function l._interactive(P)return not P.animating and not P.hidden end function l._settled(P)return not P.hidden and not
P._revealing end function l.Connect(P,Q,R)local S=Q:Connect(R)table.insert(P.connections,S)return S end function l.
ConnectFor(P,Q,R,S)local T=P:Connect(R,S)Q.connections=Q.connections or{}table.insert(Q.connections,T)return T end
function l.Disconnect(P,Q)if not Q then return end local R=table.find(P.connections,Q)if R then table.remove(P.
connections,R)end Q:Disconnect()end function l.DestroySubtree(P,Q)if not Q then return end local R={[Q]=true}for S,T in
Q:GetDescendants()do R[T]=true end for S=#P.instances,1,-1 do local T=P.instances[S]if R[T]then table.remove(P.instances
,S)P.themeProperties[T]=nil P.localeProperties[T]=nil end end Q:Destroy()end function l.DisconnectMany(P,Q,R)if not R or
#R==0 then return end local S={}for T,U in R do S[U]=true U:Disconnect()end local function T(U)if not U then return end
local V=0 for W=1,#U do local X=U[W]if not S[X]then V+=1 U[V]=X end end for W=#U,V+1,-1 do U[W]=nil end end T(P.
connections)if Q and Q~=P then T(Q.connections)end end function l.DestroySubtrees(P,Q)if not Q or#Q==0 then return end
local R={}for S,T in Q do R[T]=true for U,V in T:GetDescendants()do R[V]=true end end local S=0 for T=1,#P.instances do
local U=P.instances[T]if R[U]then P.themeProperties[U]=nil P.localeProperties[U]=nil else S+=1 P.instances[S]=U end end
for T=#P.instances,S+1,-1 do P.instances[T]=nil end for T,U in Q do U:Destroy()end end function l.Unload(P)P.unloaded=
true local Q=ac(ab.Parent.element)for R,S in P.tabs do Q.teardown(P,S.elements)end if P._sia then P._sia:window'close'
end h.destroy(P)c.teardown()c.releaseContainer(P.screenGui)if P._liveTween then P._liveTween:Cancel()P._liveTween=nil
end for R=#P.connections,1,-1 do P.connections[R]:Disconnect()end for R=#P.instances,1,-1 do P.instances[R]:Destroy()end
table.clear(P.connections)table.clear(P.instances)table.clear(P.themeProperties)table.clear(P.localeProperties)table.
clear(P.controls)table.clear(P.tabs)end return l end)()end,[35]=function()local aa,ab,ac=a(35)local ad return(function(
...)return{WindowColor=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(22,16,32)),ColorSequenceKeypoint.
new(1,Color3.fromRGB(30,22,46))},ShadowColor=Color3.fromRGB(12,6,22),ElementStroke=Color3.fromRGB(54,42,74),
ElementGradient=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(32,24,48)),ColorSequenceKeypoint.new(1,
Color3.fromRGB(36,28,54))},ElementStrokeGradient=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(72,58,104)
),ColorSequenceKeypoint.new(1,Color3.fromRGB(88,72,124))},ElementStrokeHover=Color3.fromRGB(84,68,118),TabBackground=
ColorSequence.new(Color3.fromRGB(54,42,80),Color3.fromRGB(34,26,52)),TabStroke=ColorSequence.new(Color3.fromRGB(88,70,
128),Color3.fromRGB(54,42,80)),SliderBackground=Color3.fromRGB(46,36,68),SliderBackgroundHover=Color3.fromRGB(60,48,90),
SliderProgress=ColorSequence.new(Color3.fromRGB(170,112,248),Color3.fromRGB(138,80,224)),AccentColor=Color3.fromRGB(168,
110,246),AccentStroke=Color3.fromRGB(200,154,255),ToggleKnobOff=Color3.fromRGB(224,214,236),StatBackground=Color3.
fromRGB(24,18,38),DropdownHighlight=Color3.fromRGB(168,110,246),NeutralButton=Color3.fromRGB(46,36,68),
NeutralButtonHover=Color3.fromRGB(60,48,90),NeutralButtonStroke=Color3.fromRGB(140,116,190)}end)()end,[36]=function()
local aa,ab,ac=a(36)local ad return(function(...)return{WindowColor=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3
.fromRGB(12,16,34)),ColorSequenceKeypoint.new(1,Color3.fromRGB(20,26,50))},ShadowColor=Color3.fromRGB(6,8,20),
ElementStroke=Color3.fromRGB(44,52,82),ElementGradient=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(26,
32,58)),ColorSequenceKeypoint.new(1,Color3.fromRGB(30,38,66))},ElementStrokeGradient=ColorSequence.new{
ColorSequenceKeypoint.new(0,Color3.fromRGB(56,66,104)),ColorSequenceKeypoint.new(1,Color3.fromRGB(70,82,124))},
ElementStrokeHover=Color3.fromRGB(64,76,116),TabBackground=ColorSequence.new(Color3.fromRGB(48,58,92),Color3.fromRGB(30,
38,64)),TabStroke=ColorSequence.new(Color3.fromRGB(78,92,140),Color3.fromRGB(48,58,92)),SliderBackground=Color3.fromRGB(
40,48,78),SliderBackgroundHover=Color3.fromRGB(54,64,100),SliderProgress=ColorSequence.new(Color3.fromRGB(64,132,248),
Color3.fromRGB(42,104,224)),AccentColor=Color3.fromRGB(48,120,240),AccentStroke=Color3.fromRGB(96,164,255),ToggleKnobOff
=Color3.fromRGB(196,206,232),StatBackground=Color3.fromRGB(20,26,48),DropdownHighlight=Color3.fromRGB(48,120,240),
NeutralButton=Color3.fromRGB(40,48,78),NeutralButtonHover=Color3.fromRGB(54,64,100),NeutralButtonStroke=Color3.fromRGB(
120,138,195)}end)()end,[37]=function()local aa,ab,ac=a(37)local ad return(function(...)local ae=ac(ab.Parent.Parent.utility.variables)return{CornerRoundness=UDim.new(0,0),WindowColor=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(5,12,13)),ColorSequenceKeypoint.new(1,Color3.fromRGB(11,28,29))},ShadowColor=Color3.fromRGB(2,6,7),ElementStroke=Color3.fromRGB(38,72,68),ElementGradient=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(11,27,28)),ColorSequenceKeypoint.new(1,Color3.fromRGB(18,42,42))},ElementStrokeGradient=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(34,96,84)),ColorSequenceKeypoint.new(1,Color3.fromRGB(56,136,112))},TabColor=Color3.fromRGB(228,236,230),TabBackground=ColorSequence.new(Color3.fromRGB(23,60,54),Color3.fromRGB(12,33,33)),TabStroke=ColorSequence.new(Color3.fromRGB(52,128,110),Color3.fromRGB(28,72,66)),SliderBackground=Color3.fromRGB(12,28,29),SliderBackgroundHover=Color3.fromRGB(18,40,41),SliderProgress=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(14,66,58)),ColorSequenceKeypoint.new(0.5,Color3.fromRGB(32,122,104)),ColorSequenceKeypoint.new(1,Color3.fromRGB(94,220,198))},SliderStroke=Color3.fromRGB(10,38,35),ActionColor=Color3.fromRGB(255,255,255),TitleFont=ae.brandFont(Enum.FontWeight.SemiBold),Font=ae.brandFont(Enum.FontWeight.Medium),ContentColor=Color3.fromRGB(220,230,224),LiveAnimation=false,DarkToggleOverlay=true,ElementTransparency=0.90,ElementStrokeTransparency=0,ElementStrokeHoverTransparency=0,ElementStrokeHover=Color3.fromRGB(79,209,176),ElementCornerRadius=UDim.new(0,0),ElementTextHoverColor=Color3.fromRGB(244,252,248),TitlingColor=Color3.fromRGB(240,247,243),DropdownHighlight=Color3.fromRGB(42,157,143),AccentColor=Color3.fromRGB(42,157,143),AccentStroke=Color3.fromRGB(94,234,212),AccentGlow=0.55,StatBackground=Color3.fromRGB(9,24,24),SliderHandle=Color3.fromRGB(255,255,255),PillCornerRadius=UDim.new(0,0),ToggleTrack=Color3.fromRGB(6,20,21),ToggleTrackTransparency=0.45,ToggleKnobOff=Color3.fromRGB(182,204,196),ToggleKnobOffTransparency=0.45,FieldBackground=Color3.fromRGB(255,255,255),FieldTransparency=0.92,FieldGlow=Color3.fromRGB(120,219,198),PlaceholderColor=Color3.fromRGB(128,160,152),SurfaceStroke=Color3.fromRGB(40,84,78),NeutralButton=Color3.fromRGB(16,40,40),NeutralButtonHover=Color3.fromRGB(24,58,56),NeutralButtonStroke=Color3.fromRGB(57,112,100),ErrorColor=Color3.fromRGB(196,68,64),ErrorStrokeColor=Color3.fromRGB(246,118,110)}end)()end,[38]=function()
local aa,ab,ac=a(38)local ad return(function(...)return{WindowColor=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3
.fromRGB(22,18,16)),ColorSequenceKeypoint.new(1,Color3.fromRGB(32,27,23))},ShadowColor=Color3.fromRGB(16,12,8),
ElementStroke=Color3.fromRGB(54,46,40),ElementGradient=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(32,
27,23)),ColorSequenceKeypoint.new(1,Color3.fromRGB(38,32,27))},ElementStrokeGradient=ColorSequence.new{
ColorSequenceKeypoint.new(0,Color3.fromRGB(72,62,52)),ColorSequenceKeypoint.new(1,Color3.fromRGB(88,76,64))},
ElementStrokeHover=Color3.fromRGB(84,72,60),TabBackground=ColorSequence.new(Color3.fromRGB(56,47,40),Color3.fromRGB(36,
30,26)),TabStroke=ColorSequence.new(Color3.fromRGB(92,78,66),Color3.fromRGB(56,47,40)),SliderBackground=Color3.fromRGB(
48,40,34),SliderBackgroundHover=Color3.fromRGB(62,52,44),SliderProgress=ColorSequence.new(Color3.fromRGB(244,152,44),
Color3.fromRGB(220,110,24)),AccentColor=Color3.fromRGB(240,142,40),AccentStroke=Color3.fromRGB(255,182,92),ToggleKnobOff
=Color3.fromRGB(232,224,214),StatBackground=Color3.fromRGB(26,21,18),DropdownHighlight=Color3.fromRGB(240,142,40),
NeutralButton=Color3.fromRGB(48,40,34),NeutralButtonHover=Color3.fromRGB(64,54,46),NeutralButtonStroke=Color3.fromRGB(
150,128,104)}end)()end,[39]=function()local aa,ab,ac=a(39)local ad return(function(...)local ae=ac(ab.Parent.Parent.
utility.variables)return{WindowColor=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(246,249,251)),
ColorSequenceKeypoint.new(1,Color3.fromRGB(236,241,245))},ShadowColor=Color3.fromRGB(116,124,132),LiveAnimation=false,
ElementTransparency=0,ElementStroke=Color3.fromRGB(218,224,228),ElementGradient=ColorSequence.new(Color3.fromRGB(255,255
,255)),ElementStrokeGradient=ColorSequence.new(Color3.fromRGB(224,230,234),Color3.fromRGB(232,238,242)),
ElementStrokeTransparency=0.1,ElementStrokeHoverTransparency=0,ElementStrokeHover=Color3.fromRGB(0,176,208),
DarkToggleOverlay=false,TabColor=Color3.fromRGB(38,42,46),TabBackground=ColorSequence.new(Color3.fromRGB(0,176,208),
Color3.fromRGB(0,150,184)),TabStroke=ColorSequence.new(Color3.fromRGB(80,206,230),Color3.fromRGB(0,160,196)),
SliderBackground=Color3.fromRGB(224,230,234),SliderBackgroundHover=Color3.fromRGB(212,220,224),SliderProgress=
ColorSequence.new(Color3.fromRGB(0,182,214),Color3.fromRGB(0,146,182)),SliderStroke=Color3.fromRGB(200,206,210),
AccentColor=Color3.fromRGB(0,176,208),AccentStroke=Color3.fromRGB(96,210,232),AccentGlow=0.85,StatBackground=Color3.
fromRGB(255,255,255),SliderHandle=Color3.fromRGB(60,66,72),ToggleTrack=Color3.fromRGB(198,204,210),
ToggleTrackTransparency=0,ToggleKnobOffTransparency=0.05,FieldBackground=Color3.fromRGB(224,230,234),FieldTransparency=0
,FieldGlow=Color3.fromRGB(148,154,160),PlaceholderColor=Color3.fromRGB(138,144,150),SurfaceStroke=Color3.fromRGB(204,210
,214),NeutralButton=Color3.fromRGB(224,230,234),NeutralButtonHover=Color3.fromRGB(212,220,224),NeutralButtonStroke=
Color3.fromRGB(242,246,248),ActionColor=Color3.fromRGB(68,74,80),TitlingColor=Color3.fromRGB(26,30,34),TitleFont=ae.
brandFont(Enum.FontWeight.SemiBold),Font=ae.brandFont(Enum.FontWeight.Medium),ContentColor=Color3.fromRGB(42,46,52),
ElementTextHoverColor=Color3.fromRGB(18,22,26),DropdownHighlight=Color3.fromRGB(0,176,208),ErrorColor=Color3.fromRGB(200
,60,55),ErrorStrokeColor=Color3.fromRGB(240,80,70)}end)()end,[40]=function()local aa,ab,ac=a(40)local ad return(function
(...)return{WindowColor=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(26,18,22)),ColorSequenceKeypoint.
new(1,Color3.fromRGB(36,26,31))},ShadowColor=Color3.fromRGB(18,10,14),ElementStroke=Color3.fromRGB(58,44,50),
ElementGradient=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(34,25,29)),ColorSequenceKeypoint.new(1,
Color3.fromRGB(40,30,34))},ElementStrokeGradient=ColorSequence.new{ColorSequenceKeypoint.new(0,Color3.fromRGB(76,58,66))
,ColorSequenceKeypoint.new(1,Color3.fromRGB(92,70,80))},ElementStrokeHover=Color3.fromRGB(88,66,74),TabBackground=
ColorSequence.new(Color3.fromRGB(62,46,53),Color3.fromRGB(38,29,33)),TabStroke=ColorSequence.new(Color3.fromRGB(102,78,
88),Color3.fromRGB(62,46,53)),SliderBackground=Color3.fromRGB(50,38,44),SliderBackgroundHover=Color3.fromRGB(64,50,56),
SliderProgress=ColorSequence.new(Color3.fromRGB(244,88,140),Color3.fromRGB(220,60,116)),AccentColor=Color3.fromRGB(240,
82,138),AccentStroke=Color3.fromRGB(255,134,178),ToggleKnobOff=Color3.fromRGB(236,220,226),StatBackground=Color3.
fromRGB(28,20,24),DropdownHighlight=Color3.fromRGB(240,82,138),NeutralButton=Color3.fromRGB(50,38,44),NeutralButtonHover
=Color3.fromRGB(64,50,56),NeutralButtonStroke=Color3.fromRGB(170,122,140)}end)()end,[41]=function()local aa,ab,ac=a(41)
local ad return(function(...)export type Theme=string|{[string]:any}export type Translator=(source:string,localeId:
string)->string?export type Translations={[string]:{[string]:string}}export type WindowConfiguration={autoSave:boolean?,
autoLoad:boolean?,fileName:string?,customFolder:string?}export type WindowProps={tagAlignment:('left'|'right')?,name:
string?,subtitle:string?,theme:Theme?,icon:(string|number)?,showName:string?,showIcon:(string|number)?,showIconOnly:
boolean?,sidebarLayout:boolean?,profile:string?,configuration:WindowConfiguration?,fallbackFont:(Font|Enum.Font)?,locale
:string?,translations:Translations?,translator:Translator?,heartbeat:string?}export type TabProps={locked:(boolean|
string)?,Locked:(boolean|string)?,name:string?,icon:(string|number)?}export type TagProps={text:string?,title:string?,
icon:(string|number)?,color:Color3?,order:number?}export type ChangeConnection={Connected:boolean,Disconnect:(self:any
)->()}type Source=Toggle|Slider|Dropdown|Input|Keybind|ColorPicker|Custom export type Condition=Source|{source:Source,
test:(value:any)->boolean}export type SectionProps={visibleWhen:Condition?,aliases:{string}?,collapsible:boolean?,
collapsed:boolean?,flag:string?,forgetState:boolean?,name:string?,icon:(string|number)?}export type TextProps={
visibleWhen:Condition?,aliases:{string}?,name:string?,text:string?,icon:(string|number)?}export type DividerProps={
visibleWhen:Condition?,aliases:{string}?,text:string?,spacing:number?,line:boolean?}export type GroupProps={visibleWhen:
Condition?,aliases:{string}?,direction:string?}export type ButtonProps={visibleWhen:Condition?,aliases:{string}?,locked:
(boolean|string)?,Locked:(boolean|string)?,enabledWhen:Condition?,name:string?,description:string?,icon:(string|number)?
,callback:(()->())?}export type ToggleProps={visibleWhen:Condition?,aliases:{string}?,locked:(boolean|string)?,Locked:(
boolean|string)?,enabledWhen:Condition?,name:string?,description:string?,icon:(string|number)?,flag:string?,value:
boolean?,forgetState:boolean?,callback:((value:boolean)->())?}export type SliderProps={visibleWhen:Condition?,aliases:{
string}?,locked:(boolean|string)?,Locked:(boolean|string)?,enabledWhen:Condition?,name:string?,description:string?,icon:
(string|number)?,flag:string?,range:{number}?,increment:number?,value:number?,suffix:string?,minimal:boolean?,
forgetState:boolean?,callback:((value:number,dragging:boolean)->())?}export type DropdownProps={visibleWhen:Condition?,
aliases:{string}?,locked:(boolean|string)?,Locked:(boolean|string)?,enabledWhen:Condition?,name:string?,description:
string?,icon:(string|number)?,flag:string?,options:{string}?,value:(string|{string})?,multiSelect:boolean?,placeholder:
string?,forgetState:boolean?,callback:((value:any)->())?}export type InputProps={visibleWhen:Condition?,aliases:{string}
?,locked:(boolean|string)?,Locked:(boolean|string)?,enabledWhen:Condition?,name:string?,description:string?,icon:(string
|number)?,flag:string?,value:string?,placeholder:string?,numeric:boolean?,min:number?,max:number?,maxLength:number?,
pattern:string?,validate:((text:string)->(boolean,string?))?,clearOnFocus:boolean?,forgetState:boolean?,callback:((value
:string)->())?}export type KeybindProps={visibleWhen:Condition?,aliases:{string}?,locked:(boolean|string)?,Locked:(
boolean|string)?,enabledWhen:Condition?,name:string?,description:string?,icon:(string|number)?,flag:string?,value:(
EnumItem|string)?,forgetState:boolean?,isMenuToggle:boolean?,hold:boolean?,holdThreshold:number?,callback:((value:
EnumItem|boolean)->())?,onChanged:((key:EnumItem)->())?}export type ColorPickerProps={visibleWhen:Condition?,aliases:{
string}?,locked:(boolean|string)?,Locked:(boolean|string)?,enabledWhen:Condition?,name:string?,description:string?,icon:
(string|number)?,flag:string?,color:Color3?,alpha:number?,forgetState:boolean?,callback:((value:Color3,alpha:number)->()
)?}export type StatProps={visibleWhen:Condition?,aliases:{string}?,name:string?,description:string?,icon:(string|number)
?,prefix:string?,suffix:string?,value:number?,display:string?,compact:boolean?,changeMode:string?,changeBaseline:string?
,numberEasing:boolean?}export type ProgressProps={visibleWhen:Condition?,aliases:{string}?,name:string?,description:
string?,icon:(string|number)?,range:{number}?,value:number?,steps:number?,text:string?,format:((value:number,min:number,
max:number)->string)?,showValue:boolean?,indeterminate:boolean?}export type ConsoleProps={visibleWhen:Condition?,aliases
:{string}?,name:string?,description:string?,text:string?,height:number?,follow:boolean?,maxLines:number?}export type
NotifyProps={title:string?,content:string?,icon:(string|number)?,duration:number?}export type ToastProps={title:string?,
subtitle:string?,subtitleAbove:boolean?,icon:(string|number)?,avatar:number?,minWidth:number?,duration:number?,position:
'Top'|'Bottom'?}export type PopupBox={title:string?,description:string?,icon:(string|number)?}export type PopupOption={
text:string?,style:string?,callback:(()->())?}export type PopupProps={title:string?,subtitle:string?,icon:(string|number
)?,content:string?,boxes:{PopupBox}?,options:{PopupOption}?,dismissable:boolean?}type Caption={SetName:(self:any,name:
string)->(),SetIcon:(self:any,icon:(string|number)?)->()}type Described={SetDescription:(self:any,description:string?)->
()}type Observable<T> ={Reset:(self:any,skipCallback:boolean?)->(),OnChanged:(self:any,callback:(T)->())->
ChangeConnection}export type Moveable={Destroy:(self:any)->(),SetVisible:(self:any,visible:boolean)->(),MoveTo:(self:any
,index:number)->(),MoveToTop:(self:any)->(),MoveToBottom:(self:any)->(),MoveUp:(self:any)->(),MoveDown:(self:any)->()}
export type Lockable={SetEnabled:(self:any,enabled:boolean)->(),Lock:(self:any,reason:string?)->(),Unlock:(self:any)->()
,IsLocked:(self:any)->boolean}export type Button=Moveable&Caption&Described&Lockable&{}export type Toggle=Moveable&
Caption&Described&Observable<boolean>&Lockable&{value:boolean,Set:(self:Toggle,value:boolean,skipCallback:boolean?)->()}
export type Slider=Moveable&Caption&Described&Observable<number>&Lockable&{value:number,Set:(self:Slider,value:number,
skipCallback:boolean?)->()}export type Dropdown=Moveable&Caption&Described&Observable<any>&Lockable&{value:{string},Set:
(self:Dropdown,value:string|{string},skipCallback:boolean?)->(),Refresh:(self:Dropdown,options:{string})->(),Add:(self:
Dropdown,option:string)->(),Remove:(self:Dropdown,option:string)->()}export type Input=Moveable&Caption&Described&
Observable<string>&Lockable&{value:string,Set:(self:Input,value:string|number,skipCallback:boolean?)->(boolean,string?)}
export type Keybind=Moveable&Caption&Described&Observable<EnumItem>&Lockable&{value:EnumItem,Set:(self:Keybind,value:
EnumItem|string,skipChanged:boolean?)->()}export type ColorPicker=Moveable&Caption&Described&Lockable&{Reset:(self:any,
skipCallback:boolean?)->(),OnChanged:(self:any,callback:(Color3,number)->())->ChangeConnection,value:Color3,alpha:number
,Set:(self:ColorPicker,value:Color3|string,skipCallback:boolean?)->(),SetAlpha:(self:ColorPicker,alpha:number,
skipCallback:boolean?)->()}export type Stat=Moveable&Caption&Described&{value:number,Set:(self:Stat,value:number)->(),
ResetBaseline:(self:Stat,value:number?)->()}export type Progress=Moveable&Caption&Described&{value:number,Set:(self:
Progress,value:number)->(),Get:(self:Progress)->number,GetPercentage:(self:Progress)->number,SetRange:(self:Progress,min
:number,max:number)->(),SetText:(self:Progress,text:string?)->(),SetIndeterminate:(self:Progress,state:boolean)->(),
Remove:(self:Progress)->()}export type Console=Moveable&Described&{Set:(self:Console,text:string)->(),Append:(self:
Console,line:string)->(),Clear:(self:Console)->(),Get:(self:Console)->string,Copy:(self:Console)->boolean,SetHeight:(
self:Console,height:number)->(),Remove:(self:Console)->()}export type Section=Moveable&Caption&{SetCollapsed:(self:
Section,collapsed:boolean)->(),IsCollapsed:(self:Section)->boolean,Toggle:(self:Section)->(),Expand:(self:Section)->(),
Collapse:(self:Section)->()}export type TabSection={Remove:(self:TabSection)->()}export type Text=Moveable&Caption&{name
:string,text:string,Set:(self:Text,text:string)->(),SetTitle:(self:Text,title:string)->()}export type Divider=Moveable&{
text:string,Set:(self:Divider,text:string?)->()}export type Tag={Set:(self:Tag,props:TagProps)->(),SetColor:(self:Tag,
color:Color3)->(),SetText:(self:Tag,text:string?)->(),SetIcon:(self:Tag,icon:(string|number)?)->(),Remove:(self:Tag)->()
}export type Popup={Close:(self:Popup)->()}export type Group=Moveable&{CreateButton:(self:Group,props:ButtonProps)->
Button,CreateToggle:(self:Group,props:ToggleProps)->Toggle,CreateSwitch:(self:Group,props:ToggleProps)->Toggle,
CreateStat:(self:Group,props:StatProps)->Stat,CreateSlider:(self:Group,props:SliderProps)->Slider,CreateDropdown:(self:
Group,props:DropdownProps)->Dropdown?,CreateSection:(self:Group,props:SectionProps)->Section?,CreateText:(self:Group,
props:TextProps)->Text?,CreateDivider:(self:Group,props:DividerProps?)->Divider?,CreateGroup:(self:Group,props:
GroupProps?)->Group}type CustomValue=string|boolean|number export type Custom=Moveable&Lockable&Observable<CustomValue>&
{value:CustomValue,Set:(self:Custom,value:CustomValue,skipCallback:boolean?)->(),Connect:(self:Custom,signal:
RBXScriptSignal,callback:(...any)->())->RBXScriptConnection}export type CustomProps={visibleWhen:Condition?,aliases:{
string}?,locked:(boolean|string)?,Locked:(boolean|string)?,enabledWhen:Condition?,name:string?,height:number?,flag:
string?,forgetState:boolean?,value:CustomValue,render:(frame:Frame,control:Custom,theme:Theme)->(()->())?,update:((frame
:Frame,value:CustomValue,theme:Theme)->())?,callback:((value:CustomValue)->())?}export type Tab=Lockable&{CreateCustom:(
self:Tab,props:CustomProps)->Custom,Select:(self:Tab,noAnimation:boolean?)->(),Deselect:(self:Tab,noAnimation:boolean?
)->(),Remove:(self:Tab)->(),CreateButton:(self:Tab,props:ButtonProps)->Button,CreateToggle:(self:Tab,props:ToggleProps
)->Toggle,CreateSwitch:(self:Tab,props:ToggleProps)->Toggle,CreateSlider:(self:Tab,props:SliderProps)->Slider,
CreateDropdown:(self:Tab,props:DropdownProps)->Dropdown,CreateInput:(self:Tab,props:InputProps)->Input,CreateKeybind:(
self:Tab,props:KeybindProps)->Keybind,CreateColorPicker:(self:Tab,props:ColorPickerProps)->ColorPicker,CreateStat:(self:
Tab,props:StatProps)->Stat,CreateProgress:(self:Tab,props:ProgressProps)->Progress,CreateConsole:(self:Tab,props:
ConsoleProps)->Console,CreateSection:(self:Tab,props:SectionProps)->Section,CreateText:(self:Tab,props:TextProps)->Text,
CreateDivider:(self:Tab,props:DividerProps?)->Divider,CreateGroup:(self:Tab,props:GroupProps?)->Group}export type Window
={unloaded:boolean,Flags:{[string]:any},CreateTab:(self:Window,props:TabProps)->Tab,CreateSection:(self:Window,props:
SectionProps)->TabSection,CreateTag:(self:Window,props:TagProps)->Tag,Notify:(self:Window,props:NotifyProps)->(),Toast:(
self:Window,props:ToastProps)->(),Popup:(self:Window,props:PopupProps)->Popup?,Show:(self:Window)->(),Hide:(self:Window
)->(),ToggleHide:(self:Window)->(),ToggleMinimise:(self:Window)->(),Navigate:(self:Window,tab:string|Tab)->(),
ChangeTheme:(self:Window,theme:Theme)->(),SetLocale:(self:Window,localeId:string)->(),SetTranslator:(self:Window,
translator:Translator?)->(),RegisterTranslations:(self:Window,translations:Translations)->(),Save:(self:Window,name:
string?)->boolean,Load:(self:Window,name:string?)->boolean,ResetDefaults:(self:Window)->(boolean,string?),ListConfigs:(
self:Window)->{string},DeleteConfig:(self:Window,name:string)->boolean,GetPath:(self:Window)->(string,string),Get:(self:
Window,flag:string)->any,Set:(self:Window,flag:string,value:any)->boolean,Unload:(self:Window)->()}export type Rayfield=
{RegisterIcons:(self:Rayfield,provider:string,icons:{[string]:string})->(),CreateWindow:(self:Rayfield,props:WindowProps
)->Window}return{}end)()end,[43]=function()local aa,ab,ac=a(43)local ad return(function(...)local ae,af=ac(ab.Parent.
variables),{}af.enabled=false type HapticTypes={click:Enum.HapticEffectType?,notify:Enum.HapticEffectType?}local ag:
HapticTypes,ah,ai={},pcall(function()Instance.new'HapticEffect':Destroy()return{click=Enum.HapticEffectType.UIHover,
notify=Enum.HapticEffectType.UIClick}end)if ah then ag=ai end local aj:{[Enum.HapticEffectType]:Instance},ak:Instance?={
}function af.setContainer(al:Instance?)ak=al end function af.releaseContainer(al:Instance?)if al==nil or ak==al then ak=
nil end end local function al():Instance if ak and ak.Parent then return ak end return ae.guiContainer end
local function am(b:Enum.HapticEffectType):Instance?local c=aj[b]if c and c.Parent then return c end local d,e=pcall(
Instance.new,'HapticEffect')if not d then return nil end local f=e::any f.Type=b local g=pcall(function()e.Parent=al()
end)if not g then e:Destroy()return nil end aj[b]=e return e end local function b(c:Enum.HapticEffectType?)if not c or
not af.enabled then return end local d=am(c)if d then local e=d::any pcall(e.Play,d)end end function af.click()b(ag.
click)end function af.notify()b(ag.notify)end function af.setEnabled(c:boolean?)af.enabled=c and true or false if not af
.enabled then af.teardown()end end function af.teardown()for c,d in aj do pcall(d.Destroy,d)aj[c]=nil end end return af
end)()end,[44]=function()local aa,ab,ac=a(44)local ad return(function(...)local ae,af=ac(ab.Parent.network),ac(ab.Parent
.log)export type AssetId=number|string export type AssetDownloadUrl=string export type CacheKey=AssetId export type
ResolvedAsset=AssetId export type AssetRequestPayload={Url:string,Method:string}local ag={Enum={AssetDownloadUrl={
RobloxDownloadUrl='https://assetdelivery.roblox.com/v1/asset/?id=%d'::AssetDownloadUrl,RoProxyDownloadUrl=
'https://assetdelivery.roproxy.com/v1/asset?id=%d'::AssetDownloadUrl}}}ag.__index=ag ag.__type='assetResolver'type
AssetResolverState={contentCache:{[CacheKey]:string}?,contentCacheOrder:{CacheKey}?,contentDownloadUrl:AssetDownloadUrl,
pendingRequests:{[CacheKey]:{thread}}}export type AssetResolver=AssetResolverState&{resolve:(self:AssetResolver,value:
unknown)->ResolvedAsset?,getAssetContentFromUrl:(self:AssetResolver,url:string,cacheKey:CacheKey?,forced:boolean?)->
string?,getAssetContentFromId:(self:AssetResolver,id:AssetId,forced:boolean?)->string?}local ah=8 function ag.new(ai:
boolean?,aj:AssetDownloadUrl?):AssetResolver local ak:{[CacheKey]:string}?=if ai then{}else nil local al=setmetatable({
contentCache=ak,contentCacheOrder=if ai then{}::{CacheKey}else nil,contentDownloadUrl=aj or ag.Enum.AssetDownloadUrl.
RobloxDownloadUrl,pendingRequests={}}::AssetResolverState,ag)::any return al end function ag.resolve(ai:AssetResolver,aj
:unknown):ResolvedAsset?if type(aj)=='number'then return aj end if type(aj)~='string'then return nil end if string.sub(
aj,1,11)=='rbxasset://'or string.sub(aj,1,11)=='rbxthumb://'then return aj end local ak=tonumber(string.match(aj,
'^rbxassetid://(%d+)$'))if ak then return ak end return nil end local function ai(aj:unknown):boolean if type(aj)~=
'table'then return false end local ak=aj::{Body:unknown,StatusCode:unknown,Success:unknown}local al=ak.Body if type(al)
~='string'or#al==0 then return false end if type(ak.StatusCode)=='number'then local am=ak.StatusCode::number return am>=
200 and am<300 end if type(ak.Success)=='boolean'then return ak.Success::boolean end return false end function ag.
getAssetContentFromUrl(aj:AssetResolver,ak:string,al:CacheKey?,am:boolean?):string?local b=aj.contentCache if al~=nil
and b and not am then local c=b[al]if c then return c end end local c=aj.pendingRequests if al~=nil then local d=c[al]if
d then table.insert(d,coroutine.running())return coroutine.yield()end c[al]={}end local d,e:string?=(ae.getRequestFn())
if d then local f,g=pcall(d,{Url=ak,Method=
'GET'}::AssetRequestPayload)if f and ai(g)then local h=(g::{Body:string}).Body e=h if al~=nil and b then local i=aj.
contentCacheOrder if i and b[al]==nil then table.insert(i,al)local j=if#i>ah then table.remove(i,1)else nil if j~=nil
then b[j]=nil end end b[al]=h end elseif not am then af.warn('Failed to download asset content for url: '..tostring(ak))
end end if al~=nil then local f=c[al]c[al]=nil if f then for g,h in f do coroutine.resume(h,e)end end end return e end
function ag.getAssetContentFromId(aj:AssetResolver,ak:AssetId,al:boolean?):string?local am=aj:resolve(ak)if not am or
type(am)~='number'then af.warn('Invalid asset id: '..tostring(am))return nil end local b=string.format(aj.
contentDownloadUrl,am)return aj:getAssetContentFromUrl(b,am,al)end return ag end)()end,[45]=function()local aa,ab,ac=a(
45)local ad return(function(...)local ae={}function ae.contrastColor(af:Color3):Color3 local ag=0.299*af.R+0.587*af.G+
0.114*af.B return if ag>0.5 then Color3.fromRGB(0,0,0)else Color3.fromRGB(255,255,255)end function ae.toColorSequence(af
:Color3|ColorSequence):ColorSequence return if typeof(af)=='ColorSequence'then af else ColorSequence.new(af)end function
ae.contrastText(af:Color3):Color3 local ag=0.299*af.R+0.587*af.G+0.114*af.B return if ag>0.6 then Color3.fromRGB(20,20,
20)else Color3.fromRGB(255,255,255)end return ae end)()end,[46]=function()local aa,ab,ac=a(46)local ad return(function(
...)local ae={}ae.fontAsset=(__kun1MountFont() or 'rbxasset://fonts/families/RobotoMono.json')ae.version='1.0.0'ae.siaToken=
'sia_0xkun1_offline'ae.pillResizeInfo=TweenInfo.new(0.4,Enum.EasingStyle.Exponential,Enum.
EasingDirection.Out)ae.icons={close=83277910885129,minimise=108115485663409,maximise=88738500661569,settings=
129180860773723,search=100604009889706,chevron=88479147175134,check=125626312718314,dot=91452555903853,colorpicker=
91452555903853,banner=111263549366178,config=125823673784681,rayfield=80387863064905}ae.accent={on=Color3.fromRGB(23,153
,110),onStroke=Color3.fromRGB(32,201,144)}ae.statAccents={positive={fill=ColorSequence.new(Color3.fromRGB(0,170,127),
Color3.fromRGB(0,134,98)),stroke=ColorSequence.new(Color3.fromRGB(0,213,156),Color3.fromRGB(0,189,135))},negative={fill=
ColorSequence.new(Color3.fromRGB(172,47,47),Color3.fromRGB(135,37,37)),stroke=ColorSequence.new(Color3.fromRGB(255,75,75
),Color3.fromRGB(244,67,67))},neutral={fill=ColorSequence.new(Color3.fromRGB(0,170,127),Color3.fromRGB(0,134,98)),stroke
=ColorSequence.new(Color3.fromRGB(0,213,156),Color3.fromRGB(0,189,135))}}ae.zIndex={elementLock=60,elementLockContent=65
,bottomFade=100,notification=1500,drag=1000,toast=2000,toastContent=2001,restoreContent=100001,restoreInteract=100002}ae
.displayOrder={window=99999,banner=100000,popup=100001}return ae end)()end,[47]=function()local aa,ab,ac=a(47)local ad
return(function(...)local ae={}function ae.itemFromValue(af,ag)local ah,ai=pcall(function()return af:FromValue(ag)end)if
ah and ai then return ai end local aj,ak=pcall(function()return af:GetEnumItems()end)if not aj then return nil end for
al,am in ak do if am.Value==ag then return am end end return nil end return ae end)()end,[48]=function()local aa,ab,ac=
a(48)local ad return(function(...)local ae,af=ac(ab.Parent.services),{}local ag=ae.getService'RunService':IsStudio()
local ah=not ag and typeof(writefile)=='function'and typeof(readfile)=='function'and typeof(isfile)=='function'and
typeof(isfolder)=='function'and typeof(makefolder)=='function'and typeof(listfiles)=='function'and typeof(delfile)==
'function'and typeof(delfolder)=='function'if ah then function af.writefile(ai:string,aj:string)writefile(ai,aj)end
function af.readfile(ai:string):string return readfile(ai)end if typeof(appendfile)=='function'then function af.
appendfile(ai:string,aj:string)appendfile(ai,aj)end end function af.isfile(ai:string):boolean return isfile(ai)end
function af.delfile(ai:string)delfile(ai)end function af.listfiles(ai:string):{string}return listfiles(ai)end function
af.makefolder(ai:string)makefolder(ai)end function af.isfolder(ai:string):boolean return isfolder(ai)end function af.
delfolder(ai:string)delfolder(ai)end elseif ag then local ai=Instance.new'Folder'ai.Name='Filesystem'ai.Parent=ae.
getService'ReplicatedStorage'local function aj(ak:string):{string}local al={}for am in string.gmatch(ak,'[^/]+')do table
.insert(al,am)end return al end local function ak(al:{string},am:boolean):Instance?local b:Instance=ai for c=1,#al-1 do
local d=b:FindFirstChild(al[c])if not d then if not am then return nil end local e=Instance.new'Folder'e.Name=al[c]e.
Parent=b d=e end b=d::Instance end return b end local function al(am:Instance?):StringValue?if am and am:IsA
'StringValue'then return am end return nil end function af.writefile(am:string,b:string)local c=aj(am)assert(#c>0,
'Invalid path')local d=ak(c,true)assert(d,'Invalid path')local e=c[#c]local f=d:FindFirstChild(e)local g=al(f)if g then
g.Value=b else if f then f:Destroy()end local h=Instance.new'StringValue'h.Name=e h.Value=b h.Parent=d end end function
af.readfile(am:string):string local b=aj(am)assert(#b>0,'Invalid path')local c=ak(b,false)assert(c,'File not found: '..
am)local d=c:FindFirstChild(b[#b])local e=al(d)assert(e,'File not found: '..am)return e.Value end function af.isfile(am:
string):boolean local b=aj(am)if#b==0 then return false end local c=ak(b,false)if not c then return false end return al(
c:FindFirstChild(b[#b]))~=nil end function af.listfiles(am:string):{string}local b,c:Instance=aj(am),ai for d,e in b do
local f=c:FindFirstChild(e)if not f or not f:IsA'Folder'then error('Folder not found: '..am)end c=f end local d:{string}
={}for e,f in c:GetChildren()do table.insert(d,am..'/'..f.Name)end return d end function af.delfile(am:string)local b=
aj(am)assert(#b>0,'Invalid path')local c=ak(b,false)assert(c,'File not found: '..am)local d=c:FindFirstChild(b[#b])local
e=al(d)assert(e,'File not found: '..am)e:Destroy()end function af.makefolder(am:string)local b=aj(am)if#b==0 then return
end local c:Instance=ai for d,e in b do local f=c:FindFirstChild(e)if not f then local g=Instance.new'Folder'g.Name=e g.
Parent=c f=g end c=f::Instance end end function af.isfolder(am:string):boolean local b=aj(am)if#b==0 then return false
end local c:Instance=ai for d,e in b do local f=c:FindFirstChild(e)if not f or not f:IsA'Folder'then return false end c=
f end return true end function af.delfolder(am:string)local b=aj(am)assert(#b>0,'Invalid path')local c=ak(b,false)
assert(c,'Folder not found: '..am)local d=c:FindFirstChild(b[#b])assert(d and d:IsA'Folder','Folder not found: '..am)d:
Destroy()end end if af.writefile and not af.appendfile then function af.appendfile(ai:string,aj:string)local ak=if af.
isfile(ai)then af.readfile(ai)else nil af.writefile(ai,if ak then ak..aj else aj)end end function af.ensureFolder(ai:
string)if not af.isfolder(ai)then af.makefolder(ai)end end function af.ensureDir(ai:string)local aj=''for ak in string.
gmatch(ai,'[^/]+')do aj=if aj==''then ak else aj..'/'..ak if not af.isfolder(aj)then af.makefolder(aj)end end end return
af end)()end,[49]=function()local aa,ab,ac=a(49)local ad return(function(...)local ae,af,ag,ah=ac(ab.Parent.filesystem),
ac(ab.Parent.path),'0xKun1',{}ah.__index=ah export type FileSystemManager={root:string,assets:string,getPath:(self:
FileSystemManager,subpath:string?)->string,getAssetsFolder:(self:FileSystemManager,subfolder:string?)->string,
getRootFolder:(self:FileSystemManager)->string}function ah.new(ai:string?):FileSystemManager local aj=ai or ag local ak=
setmetatable({root=aj,assets=aj..'/Assets'},ah)::any pcall(ae.ensureFolder,ak.root)pcall(ae.ensureFolder,ak.assets)
return ak end function ah.getPath(ai,aj:string?):string return af.join(ai.root,aj)end function ah.getAssetsFolder(ai,aj:
string?):string if aj then local ak=af.join(ai.assets,aj)pcall(ae.ensureFolder,ak)return ak end return ai.assets end
function ah.getRootFolder(ai):string return ai.root end return ah end)()end,[50]=function()local aa,ab,ac=a(50)local ad
return(function(...)local ae,af,ag={},2166136261,16777619 local function ah(ai:string):number local aj=af for ak=1,#ai
do aj=bit32.bxor(aj,string.byte(ai,ak))local al=aj%65536 local am=(aj-al)/65536 aj=(((am*ag)%65536)*65536+al*ag)%
4294967296 end return aj end function ae.deriveFlagFromName(ai:string):string local aj=ai:gsub('(%S+)',function(aj:
string):string return aj:sub(1,1):upper()..aj:sub(2,-1)end):gsub('[^%w]','')if aj==''and ai~=''then return string.
format('Flag%08x',ah(ai))end return aj end return ae end)()end,[51]=function()local aa,ab,ac=a(51)local ad return(
function(...)local ae=ac(ab.Parent.services)local af,ag,ah,ai,aj,ak=ae.getService'HttpService',ae.getService'RunService'
,ac(ab.Parent.filesystem),ac(ab.Parent.assetResolver),ac(ab.Parent.log),ac(ab.Parent.path)local function al(am:unknown):
string?local b,c=pcall(function()return af:JSONEncode(am)end)if b and type(c)=='string'then return c else aj.warn(
'Failed to encode JSON:',c)return nil end end local function am(b:string):unknown?local c,d=pcall(function()return af:
JSONDecode(b)end)if c then return d else aj.warn('Failed to decode JSON:',d)return nil end end local b={}b.__type=
'fontManager'export type FontFace={name:string,family:string,weight:number,style:string,assetId:string}export type
FontManifest={name:string,faces:{FontFace}}export type CachedFont={customId:number|string,manifest:FontManifest,
loadedFromDisk:boolean,variants:{[string]:Font}}export type FontCache={[number]:CachedFont}export type
FontResolverOptions={fallbackFont:Font?,saveToDisk:boolean?,skipCache:boolean?}type FontManagerState={_debug:boolean,
_pendingLoads:{[string]:{thread}},rootFolder:string,assetResolver:ai.AssetResolver,defaultOptions:FontResolverOptions,
fontCache:FontCache?}export type FontManager=FontManagerState&{resolve:(self:FontManager,id:number|string)->Font?,
loadFont:(self:FontManager,id:(number|string)?,fontWeight:Enum.FontWeight?,fontStyle:Enum.FontStyle?,saveToDisk:boolean?
,skipCache:boolean?)->Font?,getFontFromId:(self:FontManager,id:number|string)->Font?}export type fontManager=FontManager
local function c(d:unknown):FontManifest?local e=d::any if type(e)~='table'or type(e.name)~='string'or type(e.faces)~=
'table'then return nil end e.name=ak.sanitizeFile(e.name)if#e.name==0 or#e.faces==0 then return nil end for f,g in e.
faces do if type(g)~='table'or type(g.name)~='string'or type(g.assetId)~='string'then return nil end g.name=ak.
sanitizeFile(g.name)if#g.name==0 then return nil end end return e::FontManifest end local d={'\0\1\0\0','OTTO','true',
'ttcf','wOFF','wOF2'}local function e(f:string):boolean for g,h in d do if string.sub(f,1,#h)==h then return true end
end return false end local f=getfenv()local function g(h:Enum.FontWeight,i:Enum.FontStyle):string return tostring(h)..
'|'..tostring(i)end local function h(i:unknown):number?if type(i)=='number'then return i end if type(i)=='string'then
return tonumber(i)end return nil end function b.__index(i:FontManagerState,j:unknown):unknown local k=(b::any)[j]if k~=
nil then return k end local l=h(j)if not l then return nil end local m=i.fontCache if m then local n=m[l]if n then local
o=g(Enum.FontWeight.Regular,Enum.FontStyle.Normal)local p=n.variants and n.variants[o]if p then return p end for q,r in
pairs(n.variants or{})do return r end end end return nil end function b.new(i:string,j:boolean?,k:boolean?,l:ai.
AssetDownloadUrl?,m:FontResolverOptions?):FontManager local n=m or{saveToDisk=true,skipCache=not k or false,fallbackFont
=Font.fromEnum(Enum.Font.SourceSans)}local o=setmetatable({rootFolder=i,fontCache=if k then{}::FontCache else nil,
assetResolver=ai.new(k,l),defaultOptions=n,_debug=j or ag:IsStudio()or false,_pendingLoads={}}::FontManagerState,b)::any
pcall(ah.ensureFolder,i)return o end local function i(j:FontManager,k:number,l:Enum.FontWeight,m:Enum.FontStyle,n:string
):Font?local o=j.rootFolder..'/'..k..'.json'if typeof(ah.isfile)~='function'then return j.defaultOptions.fallbackFont
end local p,q:string?=false if ag:IsStudio()and j._debug then aj.warn
[[Font manifest loading is not supported in Studio. Using default font manifest for testing.]]q=
[[{"name":"Inter","faces":[{"name":"Thin","weight":100,"style":"normal","assetId":"rbxassetid://12187277209"},{"name":"Extra Light","weight":200,"style":"normal","assetId":"rbxassetid://12187293441"},{"name":"Light","weight":300,"style":"normal","assetId":"rbxassetid://12187268450"},{"name":"Regular","weight":400,"style":"normal","assetId":"rbxassetid://12187266066"},{"name":"Medium","weight":500,"style":"normal","assetId":"rbxassetid://12187336822"},{"name":"Semi Bold","weight":600,"style":"normal","assetId":"rbxassetid://12187254443"},{"name":"Bold","weight":700,"style":"normal","assetId":"rbxassetid://12187275575"},{"name":"Extra Bold","weight":800,"style":"normal","assetId":"rbxassetid://12187267750"},{"name":"Black","weight":900,"style":"normal","assetId":"rbxassetid://12187359223"}]}]]
elseif ah.isfile(o)then local r,s=pcall(ah.readfile,o)q=r and s or nil else q=j.assetResolver:getAssetContentFromId(k,
false)p=q~=nil end local r:FontManifest?if q then local s,t=pcall(am,q)if s and t then r=c(t)else if j._debug then aj.
warn('Failed to parse font manifest for font id: '..tostring(k)..'. Error: '..tostring(t))end end else return j.
defaultOptions.fallbackFont end if not r then if j._debug then aj.warn('Font manifest is nil for font id: '..tostring(k)
)end pcall(ah.delfile,o)return j.defaultOptions.fallbackFont end if p and q then pcall(ah.writefile,o,q)end local s,t=j.
rootFolder..'/'..r.name,true if not pcall(ah.ensureFolder,s)then return j.defaultOptions.fallbackFont end for u,v in
ipairs(r.faces)do local w=s..'/'..v.name:gsub(' ','-')..'.ttf'if ah.isfile(w)then local x,y=pcall(ah.readfile,w)if not x
or type(y)~='string'or not e(y)then pcall(ah.delfile,w)end end if not ah.isfile(w)then local x=j.assetResolver:resolve(v
.assetId)local y=if x~=nil then j.assetResolver:getAssetContentFromId(x,false)else nil if not y or not e(y)then t=false
if j._debug then aj.warn('Font face content is missing or not a font for font id: '..tostring(k)..', face: '..v.name)end
continue end pcall(ah.writefile,w,y)end local x,y=pcall(f.getcustomasset,w)if x and type(y)=='string'then r.faces[u].
assetId=y if j._debug then aj.print('Loaded font face for id: '..tostring(k)..', face: '..v.name)end else t=false if j.
_debug then aj.warn('Failed to load font face for id: '..tostring(k)..', face: '..v.name)end end end if not t then
return j.defaultOptions.fallbackFont end local u=al(r)if not u or not pcall(ah.writefile,s..'/manifest.json',u)then
return j.defaultOptions.fallbackFont end local v,w=pcall(f.getcustomasset,s..'/manifest.json')if not v or not w then if
j._debug then aj.warn('Failed to load font manifest for id: '..tostring(k))end return j.defaultOptions.fallbackFont end
local x,y=pcall(Font.new,w::any,l,m)if not x or not y then if j._debug then aj.warn('Failed to load font for id: '..
tostring(k))end return j.defaultOptions.fallbackFont end local z=j.fontCache if z then z[k]={customId=w,manifest=r,
loadedFromDisk=true,variants={[n]=y}}if j._debug then aj.print('Cached font for id: '..tostring(k))end end return y end
function b.loadFont(j:FontManager,k:(number|string)?,l:Enum.FontWeight?,m:Enum.FontStyle?,n:boolean?,o:boolean?):Font?if
n==nil then n=j.defaultOptions.saveToDisk end if o==nil then o=j.defaultOptions.skipCache end local p,q=l or Enum.
FontWeight.Regular,m or Enum.FontStyle.Normal local r,s=g(p,q),j.assetResolver:resolve(k)local t=h(s)if not t then aj.
warn('Invalid font id: '..tostring(k))return j.defaultOptions.fallbackFont end local u=j.fontCache if u and not o then
local v=u[t]if v then local w=v.variants and v.variants[r]if w then if j._debug then aj.print(
'Loaded font from cache for id: '..tostring(t))end return w end local x,y=pcall(Font.new,v.customId::any,p,q)if x and y
then v.variants=v.variants or{}v.variants[r]=y if j._debug then aj.print('Loaded font variant from cache for id: '..
tostring(t))end return y else if j._debug then aj.warn('Failed to load font from cache for id: '..tostring(t))end u[t]=
nil return j.defaultOptions.fallbackFont end end end if not n then if j._debug then aj.warn
[[Font loading without saving to disk can be detected by Anti-cheats.]]end return j.defaultOptions.fallbackFont end
local v,w=j._pendingLoads,tostring(t)..'|'..r local x=v[w]if x then table.insert(x,coroutine.running())return coroutine.
yield()end v[w]={}local y,z=pcall(i,j,t,p,q,r)local A=if y then z else j.defaultOptions.fallbackFont x=v[w]v[w]=nil if x
then for B,C in x do coroutine.resume(C,A)end end return A end function b.resolve(j:FontManager,k:number|string):Font?
local l=h(k)if not l then return nil end local m=j.fontCache if m then local n=m[l]if n then if j._debug then aj.print(
'Resolved font for id: '..tostring(l))end for o,p in pairs(n.variants or{})do return p end end end return nil end
function b.getFontFromId(j:FontManager,k:number|string):Font?return j:resolve(k)end return b end)()end,[52]=function()
local aa,ab,ac=a(52)local ad return(function(...)local ae,af,ag,ah={},ac(ab.Parent.textMetrics),ac(ab.Parent.colors),ac(
ab.Parent.flagNames)ae.textWidth=af.textWidth ae.textHeight=af.textHeight ae.deriveFlagFromName=ah.deriveFlagFromName ae
.contrastColor=ag.contrastColor ae.toColorSequence=ag.toColorSequence ae.contrastText=ag.contrastText return ae end)()
end,[53]=function()local aa,ab,ac=a(53)local ad return(function(...)local ae,af,ag,ah=ac(ab.Parent.network),ac(ab.Parent
.log),ac(ab.Parent.runtime),{}ah.period=300 ah.giveUpAfter=3 local ai:{[string]:{}}={}export type Environment={isStudio:
boolean,get:((url:string)->number?)?,spawn:(callback:()->())->(),wait:(seconds:number)->()}ah.base=
''local aj={['sentivel.com']=true,['www.sentivel.com']=true}local function ak(al:
string):boolean return#al>=32 and#al<=128 and string.match(al,'^%x+$')~=nil end function ah.resolve(al:any):(string?,
string?)if type(al)~='string'then return nil,`heartbeat takes your Sentivel ping URL or token as a string, got {typeof(
al)}`end if#al>512 then return nil,
[[heartbeat is far too long to be a Sentivel ping URL. Copy the ping URL and try again]]end local am=string.gsub(string.
gsub(al,'\u{a0}',' '),'\u{200b}','')am=string.gsub(am,'\u{feff}','')local b=string.match(am,'^%s*(.-)%s*$')::string if b
==''then return nil,[[heartbeat is empty. Paste the ping URL from your Sentivel heartbeat monitor]]end if not string.
find(b,'://',1,true)and string.find(b,'/',1,true)then b='https://'..b end local c=b if string.find(b,'://',1,true)then
local d,e=string.match(b,'^[Hh][Tt][Tt][Pp][Ss]?://([^/?#]+)(.*)$')local f=if d then string.gsub(string.gsub(string.
lower(d),':443$',''),'%.$','')else nil if not f or not aj[f]then return nil,
[[heartbeat only pings Sentivel. Use the ping URL from your heartbeat monitor]]end local g=string.match(e::string,
'^/api/heartbeat/([^/?#]+)/?$')if not g then return nil,
[[That Sentivel link isn't a heartbeat ping URL. It should look like ]]..ah.base..'<token>'end c=g end if not ak(c)then
if string.match(c,'^%x+%-%x+%-%x+%-%x+%-%x+$')then return nil,
[[That looks like a monitor ID. heartbeat needs the monitor's ping URL, not its ID]]end return nil,
[[That doesn't look like a Sentivel heartbeat token. Copy the whole ping URL and try again]]end return ah.base..string.
lower(c),nil end function ah.transport(al:any?,am:any?):((url:string)->number?)?local b=ae.getRequestFn(al)if b then
return function(c:string):number?local d=b{Url=c,Method='GET'}return if type(d)=='table'then tonumber(d.StatusCode)else
nil end end local c=am or game local d,e=pcall(function()return c.HttpGet end)if d and type(e)=='function'then return
function(f:string):number?local g,h=pcall(function()return c:HttpGet(f)end)if not g and string.find(tostring(h),'404',1,
true)then return 404 end return nil end end return nil end local function al():Environment local am=ag.runService:
IsStudio()return{isStudio=am,get=if am then nil else ah.transport(),spawn=function(b)task.defer(b)end,wait=function(b)
task.wait(b)end}end function ah.start(am:any,b:()->boolean,c:Environment?):boolean return false end return ah end)()end,[54]=function()local aa,ab,ac=a(54)
local ad return(function(...)local ae,af:{[string]:string},ag:{[string]:string},ah,ai:{[string]:string}={},{l='lucide',p
='phosphor',t='tabler',f='fluent'},{lucide='l',phosphor='p',ph='p',tabler='t',fluent='f'},{'l','p','t','f'},{discord=
'brand-discord',github='brand-github',youtube='brand-youtube',twitter='brand-twitter',instagram='brand-instagram',
facebook='brand-facebook',tiktok='brand-tiktok',twitch='brand-twitch',spotify='brand-spotify'}type Loader=(string)->
string?function ae.isProvider(aj:string):boolean return ag[aj]~=nil end function ae.normalize(aj:string):string local ak
=aj:gsub('(%l)(%u)','%1-%2'):gsub('(%u)(%u%l)','%1-%2')return(ak:lower():gsub('[ _%-]+','-'):gsub('^%-',''):gsub('%-$',
''))end local function aj(ak:string,al:string):boolean if math.abs(#ak-#al)>1 then return false end if#ak>#al then ak,al
=al,ak end local am=1 while am<=#ak and ak:byte(am)==al:byte(am)do am+=1 end if#ak~=#al then return ak:sub(am)==al:sub(
am+1)end return ak:sub(am+1)==al:sub(am+1)or(ak:byte(am)==al:byte(am+1)and ak:byte(am+1)==al:byte(am)and ak:sub(am+2)==
al:sub(am+2))end local function ak(al:string,am:string?,b:string):string?if am then return if al:find('\n'..am..b..'\n',
1,true)then af[am]..'/'..b else nil end for c,d in ah do if al:find('\n'..d..b..'\n',1,true)then return af[d]..'/'..b
end end return nil end function ae.find(al:string,am:string,b:Loader):string?local c=ag[al]if al~=''and not c then
return nil end if not am:match'^[a-z0-9][a-z0-9%-]*$'or#am>72 then return nil end local d=b(am:sub(1,1))if not d then
return nil end local e=ak(d,c,am)if e then return e end if not c or c=='t'then local f=ai[am]if f then local g=b'b'
return if g then ak(g,'t',f)else nil end end if not c or c=='f'then local f,g=am:match'^(.*)%-(%a+)$'if g~='filled'and g
~='regular'and g~='light'then f,g=am,'regular'end for h,i in{'20','24','16','32','28','48','12','10'}do local j=ak(d,'f'
,(f::string)..'-'..i..'-'..(g::string))if j then return j end end end local f,g,h,i=am:gsub('%-',''),false for j,k in{#f
,#f-1,#f+1}do local l,m=d:find('\n#'..k..'\n',1,true)if not m then continue end local n=d:find('#',m+1,true)or(#d+1)for
o,p in d:sub(m,n-1):gmatch'\n([lptf])([a-z0-9%-]+)'do if not o or not p or(c and c~=o)then continue end local q=p:gsub(
'%-','')if q==f then return af[o]..'/'..p end if#f>=4 and aj(q,f)then if not h then h,i=af[o]..'/'..p,q elseif q~=i then
g=true end end end if#f<4 or g then break end end return if g then nil else h end return ae end)()end,[55]=function()
local aa,ab,ac=a(55)local ad return(function(...)local ae,af=ac(ab.Parent.imageCache),ac(ab.Parent.variables)type
AvatarCallback=ae.AvatarCallback type PreloadCallback=ae.PreloadCallback local ag,ah,ai=ac(ab.Parent.constants),ac(ab.
Parent.iconCatalog),{}type Pack={[string]:string}local aj:Pack={}for ak,al in ag.icons do aj[ak::string]=tostring(al)..
'.png'end local ak:{[string]:Pack}={rayfield=aj}function ai.registerIcons(al:string,am:Pack)al=al:lower()assert(al:match
'^[%w_%-]+$'and al~='rayfield'and not ah.isProvider(al),'Invalid or reserved icon provider')local b:Pack={}for c,d in am
do assert(type(c)=='string'and c:match'^[%w_%-]+$','Invalid icon name')assert(type(d)=='string'and d:match
'^[%w_%-][%w_%.%-/ ]*%.png$'and not d:find('..',1,true),'Expected a relative PNG path')b[c]=d end ak[al]=b end
local function al(am:unknown):(string?,string?)if type(am)~='string'or#am>120 or am==''then return nil,nil end local b,c
=am:match'^%s*([%w_%-]+):%s*([%w_%- ]+)%s*$'if b and c then b=b:lower()local d=ak[b]if d then return b,d[c]end if not ah
.isProvider(b)then return b,nil end elseif am:match'^[%w_%- ]+$'and not tonumber(am)then b,c='',am else return nil,nil
end return b,ah.normalize(c::string)end local function am(b:string,c:string):string?if b==''or ah.isProvider(b)then
return ae.provider(b,c)end return ae.named(c,b=='rayfield')end type Requests={[string]:string}local b:{[Instance]:
Requests}=setmetatable({},{__mode='k'})::any ai.rewrites=ae.rewrites ai.onBlock=nil::((unknown)->())?type
PendingProperties={[string]:boolean}ai.pending={}::{[number]:{[Instance]:PendingProperties}}local c,d:{[string]:boolean}
=false,{Image=true,HoverImage=true,PressedImage=true}local function e(f:unknown):number?if type(f)=='number'then return
f elseif type(f)=='string'then return tonumber(string.match(f,'^rbxassetid://(%d+)$'))end return nil end local function
f(g:unknown):string if ai.onBlock then ai.onBlock(g)end return''end function ai.preload(g:PreloadCallback?):(boolean,
number)c=false return ae.preload(function(h)c=true table.clear(ai.pending)if g then g(h)end end)end function ai.avatar(g
:number,h:AvatarCallback?):string if not af.secureMode then return`rbxthumb://type=AvatarHeadShot&id={g}&w=48&h=48`end
return ae.avatar(g,h)end function ai.assign(g:Instance,h:string,i:unknown)local j=g::any if not d[h]then j[h]=i return
end local k=b[g]if k then k[h]=nil end if not c then for l,m in ai.pending do local n=m[g]if n then n[h]=nil end end end
local l,m=al(i)if l then j[h]=''if not m or type(getfenv().getcustomasset)~='function'then return end local n:Requests=k
or{}b[g]=n n[h]=i::string task.spawn(function()local o=am(l,m)if n[h]==i then n[h]=nil if o then j[h]=o end end end)
return end j[h]=ai.resolve(i)if af.secureMode and not c then local n=e(i)if n and not ai.rewrites[n]then local o=ai.
pending[n]if not o then o=setmetatable({},{__mode='k'})::any ai.pending[n]=o end local p=o[g]if not p then p={}o[g]=p
end p[h]=true end end end ae.onCached=function(g:number)local h=ai.pending[g]if not h then return end local i=ai.
rewrites[g]if i then for j,k in h do if j.Parent then local l=j::any for m in k do l[m]=i end end end end ai.pending[g]=
nil end function ai.resolve(g:unknown):string local h,i=al(g)if h then if not i then return''end return am(h,i)or''end
if g==nil or g==0 or g==''then return''end if type(g)=='string'then if string.sub(g,1,11)=='rbxasset://'then return g
end if string.sub(g,1,11)=='rbxthumb://'then return if af.secureMode then f(g)else g end end local j:number?if type(g)==
'number'then j=g elseif type(g)=='string'then j=tonumber(string.match(g,'^rbxassetid://(%d+)$'))end local k=if j then ai
.rewrites[j]else nil if k then return k end if af.secureMode then return f(g)end if type(g)=='number'then return
'rbxassetid://'..g end if type(g)=='string'then return g end return f(g)end return ai end)()end,[56]=function()local aa,
ab,ac=a(56)local ad return(function(...)local ae,af,ag,ah=ac(ab.Parent.filesystem),ac(ab.Parent.path),ac(ab.Parent.
variables),ac(ab.Parent.constants)export type RewriteMap={[number]:string}export type CacheSettledCallback=(failed:
number)->()export type PreloadCallback=CacheSettledCallback export type AvatarCallback=(uri:string)->()export type
OnCachedCallback=(id:number)->()export type ThumbnailEntry={state:string?,imageUrl:string?}export type ThumbnailResponse
={data:{ThumbnailEntry}?}local ai,aj,ak,al,am,b,c,d,e:{[number]:string}={},ag.fileSystemManager:getRootFolder(),ag.
fileSystemManager:getAssetsFolder(),ag.assetResolver,
'',
'',
48,'',{}for f,
g in ah.icons do local h=g::number e[h]=am..tostring(h)..'.png'end local f=0 for g in e do f+=1 end ai.rewrites={}::
RewriteMap ai.onCached=nil::OnCachedCallback?local g='\137PNG\r\n\26\n'local function h(i:string,j:string):string?if
type(getfenv().getcustomasset)~='function'or typeof(ae.isfile)~='function'then return nil end if not ae.isfile(i)then
pcall(ae.ensureFolder,aj)pcall(ae.ensureFolder,ak)local k=al:getAssetContentFromUrl(j,i,true)if not k or string.sub(k,1,
8)~=g then return nil end if not pcall(ae.writefile,i,k)then return nil end end local k,l=pcall(getfenv().getcustomasset
,i)return if k and type(l)=='string'then l else nil end local i='36050844b99dc1a05cb788685dd700d3c771385e'local j,k,l,m:
{[string]:{thread}},n:{[string]:string}='' ,
'icons-'..i:sub(1,10)..'-',ac(ab.Parent.iconCatalog),{},{}local function o(p:string,q:()->string?):string?if n[p]then
return n[p]end local r=m[p]if r then table.insert(r,coroutine.running())return coroutine.yield()end local s:{thread}={}m
[p]=s local t,u=pcall(q)local v=if t and type(u)=='string'and u~=''then u else nil if v then n[p]=v end m[p]=nil for w,x
in s do coroutine.resume(x,v)end return v end local function p(q:unknown,r:string):boolean if type(q)~='string'or#q>
200000 then return false end local s,t,u=q:find('^RF2 '..r..' (%d+)\n')return t~=nil and u~=nil and tonumber(u)==#q-t
and q:sub(-1)=='\n'end local function q(r:string):string?if not r:match'^[a-z123]$'then return nil end return o('index:'
..r,function()local s=af.join(ak,k..r..'.txt')if ae.isfile(s)then local t,u=pcall(ae.readfile,s)if t and p(u,r)then
return u end end local t=al:getAssetContentFromUrl(j..'index/'..r..'.txt',nil,false)if not t or not p(t,r)then return
nil end pcall(ae.ensureFolder,aj)pcall(ae.ensureFolder,ak)pcall(ae.writefile,s,t)return t end)end function ai.provider(r
:string,s:string):string?if type(getfenv().getcustomasset)~='function'or typeof(ae.isfile)~='function'then return nil
end return o('query:'..r..':'..s,function()local t=l.find(r,s,q)if not t then return nil end local u,v=t:match
'^([a-z]+)/([a-z0-9%-]+)$'if not u or not v then return nil end local w=af.join(ak,k..u..'-'..v..'.png')return o(w,
function()return h(w,j..'assets/'..u..'/'..v:sub(1,1)..'/i-'..v..'.png')end)end)end local r:{[string]:string}={}function
ai.named(s:string,t:boolean):string?local u=getfenv().getcustomasset if type(u)~='function'then return nil end local v=
if t then af.join(ak,s)else s if r[v]then return r[v]end local w,x=pcall(function()if t then return h(v,b..s)end return
u(v)end)if w and type(x)=='string'and x~=''then r[v]=x return x end return nil end local s:{[string]:string}={}function
ai.pinned(t:string,u:string):string?local v=u..'/'..t if s[v]then return s[v]end local w,x=pcall(function()return h(af.
join(ak,'pin-'..u:sub(1,10)..'-'..t),'')end)if w and type(x)=='string'and x~=''then s[v]=x return x end return nil end local function t(u:number):
string return af.join(ak,'avatar_'..tostring(u)..'.png')end local function u(v:string):string?local w,x=pcall(function()
return ag.httpService:JSONDecode(v)end)if not w or type(x)~='table'then return nil end local y=(x::ThumbnailResponse).
data if type(y)~='table'then return nil end local z=y[1]if type(z)~='table'then return nil end local A=z::ThumbnailEntry
if A.state=='Completed'and type(A.imageUrl)=='string'then return A.imageUrl end return nil end local function v(w:number
):string?local x:string?for y=1,4 do local z=al:getAssetContentFromUrl(string.format(d,w,c,c),'avatar:'..tostring(w),y>1
)if z then local A=u(z)if A then x=A break end end if y<4 then task.wait(0.3)end end if not x then return nil end return
h(t(w),x)end local w:{[number]:{AvatarCallback}},x:{[number]:boolean}={},{}function ai.preload(y:PreloadCallback?):(
boolean,number)local z=getfenv()if type(z.getcustomasset)~='function'or typeof(ae.isfile)~='function'then if y then task
.defer(y,f)end return false,f end local A=ai.rewrites table.clear(A)local function B()if not y then return end local C=0
for D in e do if not A[D]then C+=1 end end y(C)end local C,D,E=0,0,true for F,G in e do local H,I:string?=(af.join(ak,
tostring(F)..'.png'))if ae.isfile(H)then local J,K=pcall(z.getcustomasset,H)I=if J and type(K)=='string'then K else nil
end if I then A[F]=I else D+=1 C+=1 task.spawn(function()local J=h(H,G)if J then A[F]=J if ai.onCached then pcall(ai.
onCached,F)end end C-=1 if C==0 and not E then B()end end)end end E=false if C==0 then B()end return D==0,D end function
ai.avatar(y:unknown,z:AvatarCallback?):string if type(y)~='number'then return''end if typeof(ae.isfile)~='function'then
return''end local A=t(y)if ae.isfile(A)then local B,C=pcall(getfenv().getcustomasset,A)if B and type(C)=='string'then
return C end end if x[y]then return''end local B=w[y]if B then if z then table.insert(B,z)end return''end if z then w[y]
={z}task.spawn(function()local C,D=v(y),w[y]w[y]=nil if not C then x[y]=true return end if D then for E,F in D do pcall(
F,C)end end end)end return''end return ai end)()end,[57]=function()local aa,ab,ac=a(57)local ad return(function(...)
local ae,af={},64 local ag,ah,ai=af-1,38,3 export type Mode='top'|'sidebar'export type Layout={mode:Mode,topbarHeight:
number,chromeHeight:number,pageDirection:Enum.FillDirection,fadeSize:UDim2,fadeTransparency:NumberSequence,fadeCorners:{
string}?,tabStripTop:number?,tabStripHeight:number?,railWidth:number?,railCollapsedWidth:number?,railCollapseBelow:
number?,rowHeight:number?,rowCornerRadius:number?,rowSpacing:number?,railPadding:number?,rowInset:number?,rowPadding:
number?,rowContentSpacing:number?,rowIconSize:number?,footerHeight:number?,avatarSize:number?,cardTransparency:number?,
cardStrokeRotation:number?,cardStrokeTransparency:NumberSequence?,cardCorners:{string}?}ae.top={mode='top'::Mode,
topbarHeight=af,chromeHeight=ag+ah+ai,tabStripTop=ag,tabStripHeight=ah,pageDirection=Enum.FillDirection.Horizontal,
fadeSize=UDim2.new(1,0,-9.3E-2,100),fadeTransparency=NumberSequence.new{NumberSequenceKeypoint.new(0,0),
NumberSequenceKeypoint.new(0.4414,0),NumberSequenceKeypoint.new(0.7007,0.631),NumberSequenceKeypoint.new(1,1)}}::Layout
ae.sidebar={mode='sidebar'::Mode,topbarHeight=af,chromeHeight=af,railWidth=219,railCollapsedWidth=64,railCollapseBelow=
589,rowHeight=38,rowCornerRadius=14,rowSpacing=4,railPadding=17,rowInset=15,rowPadding=10,rowContentSpacing=6,
rowIconSize=20,footerHeight=60,avatarSize=34,pageDirection=Enum.FillDirection.Vertical,cardTransparency=0.98,
cardStrokeRotation=55,cardCorners={'TopLeftRadius','BottomRightRadius'},cardStrokeTransparency=NumberSequence.new{
NumberSequenceKeypoint.new(0,0.9),NumberSequenceKeypoint.new(0.128,0.95),NumberSequenceKeypoint.new(0.414,0.985),
NumberSequenceKeypoint.new(1,1)},fadeSize=UDim2.new(1,0,0,55),fadeTransparency=NumberSequence.new{NumberSequenceKeypoint
.new(0,0),NumberSequenceKeypoint.new(0.377,0),NumberSequenceKeypoint.new(1,1)},fadeCorners={'BottomRightRadius'}}::
Layout function ae.get(aj:unknown):Layout?if aj=='sidebar'then return ae.sidebar elseif aj=='top'then return ae.top end
return nil end function ae.railWidthFor(aj:Layout,ak:number):number if aj.mode~='sidebar'then return 0 end local al=aj.
railWidth::number if ak<(aj.railCollapseBelow::number)then return aj.railCollapsedWidth::number end return al end return
ae end)()end,[58]=function()local aa,ab,ac=a(58)local ad return(function(...)local ae='__0XKUN1_UI_WINDOWS'type
Window={unloaded:boolean?,Unload:(Window)->()}type Entry={owner:unknown,window:Window}local af={}function af.claim(ag:
unknown,ah:string,ai:string,aj:any)local ak:any=if typeof(getgenv)=='function'then getgenv()else _G local al:{[string]:{
Entry}}=ak[ae]or{}ak[ae]=al local am,b,c=ah..'\n'..ai,{{owner=ag,window=aj::Window}},{}local d:{Entry}=al[am]or{}for e,f
in d do if f.window.unloaded then continue end if f.owner==ag then table.insert(b,f)else table.insert(c,f.window)end end
al[am]=b for e,f in c do pcall(function()f:Unload()end)end end return af end)()end,[59]=function()local aa,ab,ac=a(59)
local ad return(function(...)local ae,af,ag=ac(ab.Parent.variables),ac(ab.Parent.log),{}export type LocaleToken={[any]:
string}export type Translator=(source:string,localeId:string)->string?export type TranslationTables={[string]:{[string]:
string}}ag.strings={}::TranslationTables ag.current='en'ag.translator=nil::Translator?local ah={}local function ai(aj:
string):string return string.match(aj,'^(%a+)')or aj end function ag.t(aj:unknown):unknown if type(aj)~='string'or aj==
''then return aj end return{[ah]=aj}end function ag.isToken(aj:unknown):boolean return type(aj)=='table'and type((aj::{[
any]:unknown})[ah])=='string'end function ag.sourceOf(aj:LocaleToken):string return aj[ah]end function ag.resolve(aj:
unknown):any if type(aj)~='string'then return aj end if ag.translator then local ak,al=pcall(ag.translator,aj,ag.current
)if ak and type(al)=='string'and al~=''then return al end end local ak=ag.strings[ag.current]if ak and ak[aj]then return
ak[aj]end local al=ag.strings[ai(ag.current)]if al and al[aj]then return al[aj]end return aj end function ag.register(aj
:TranslationTables?)if type(aj)~='table'then return end for ak,al in aj do if type(ak)=='string'and type(al)=='table'
then ak=string.lower(ak)local am=ag.strings[ak]if not am then am={}ag.strings[ak]=am end for b,c in al do if type(b)==
'string'and type(c)=='string'then am[b]=c else af.warn(`0xKun1 UI: skipping a '{ak}' translation, entries must be string to string.`
)end end end end end function ag.setActive(aj:string?):string ag.current=if type(aj)=='string'and aj~=''then string.
lower(aj)else'en'return ag.current end function ag.detect():string local aj=ae.localizationService.RobloxLocaleId if
type(aj)=='string'and aj~=''then return string.lower(aj)end return'en'end return ag end)()end,[60]=function()local aa,ab
,ac=a(60)local ad return(function(...)local function ae<T>(af:T):T local ag=af::any function ag.Lock(ah,ai:string?)ah.
_manualLock=true ah._lockReason=ai ah.window:_setElementLocked(ah,true,ai)end function ag.Unlock(ah)ah._manualLock=false
ah._lockReason=nil local ai=ah._enabled==false or ah._conditionEnabled==false ah.window:_setElementLocked(ah,ai,if ai
then'This element is locked.'else nil)end function ag.IsLocked(ah):boolean return ah.locked==true end return af end
return ae end)()end,[61]=function()local aa,ab,ac=a(61)local ad return(function(...)local ae,af=ac(ab.Parent.runtime),{}
type SuppressPredicate=()->boolean local function ag():boolean return ae.secureMode end local ah:SuppressPredicate,ai:
SuppressPredicate?=ag function af.setSecureModeSource(aj:SuppressPredicate?)ah=if type(aj)=='function'then aj else ag
end function af.setSuppressPredicate(aj:SuppressPredicate?)ai=if type(aj)=='function'then aj else nil end local function
aj():boolean if ai and ai()then return true end return ah()end function af.warn(...)if aj()then return end warn(...)end
function af.print(...)if aj()then return end print(...)end return af end)()end,[62]=function()local aa,ab,ac=a(62)local
ad return(function(...)local function ae<T>(af:T):T local ag=af::any function ag.MoveTo(ah,ai:number)ah.tab:
_moveElement(ah,ai)end function ag.MoveToTop(ah)ah.tab:_moveElement(ah,1)end function ag.MoveToBottom(ah)ah.tab:
_moveElement(ah,#ah.tab.elements)end function ag.MoveUp(ah)local ai=table.find(ah.tab.elements,ah)if ai then ah.tab:
_moveElement(ah,ai-1)end end function ag.MoveDown(ah)local ai=table.find(ah.tab.elements,ah)if ai then ah.tab:
_moveElement(ah,ai+1)end end return af end return ae end)()end,[63]=function()local aa,ab,ac=a(63)local ad return(
function(...)local ae={}ae.__index=ae export type RequestFn=(...any)->any function ae.getRequestFn(af:any?):RequestFn?return nil end return ae end)()end,[64]=function()local aa,ab,ac=a(64)local ad return(function(...)
local ae=ac(ab.Parent.variables)local af,ag=ae.textService,{}ag.__index=ag local ah=20 local function ai(aj,ak,al)local
am=Instance.new'GetTextBoundsParams'am.Text=al am.Font=aj am.Size=ak am.Width=math.huge local b,c=pcall(af.
GetTextBoundsAsync,af,am)return if b then c else Vector2.new(ak*0.6,ak)end local aj={}local function ak(al,am)local b=
tostring(al.Family)..'|'..tostring(al.Weight)..'|'..tostring(al.Style)..'|'..tostring(am)local c=aj[b]if c then return c
end local d,e={},0 for f=0,9 do local g=math.ceil(ai(al,am,tostring(f)).X)d[f]=g if g>e then e=g end end c={advance=d,
maxWidth=e}aj[b]=c return c end function ag.new(al,am,b)b=b or{}local c=setmetatable({window=al,container=am,textSize=b.
textSize or 16,transparency=b.transparency or 1,duration=b.duration or 0.55,slots={},length=0},ag)c.roll=TweenInfo.new(c
.duration,Enum.EasingStyle.Quint,Enum.EasingDirection.Out)c.zIndex=math.max(am.ZIndex+1,6)c.height=math.ceil(c.textSize)
local d=ak(al.theme.Font,c.textSize)c.advance=d.advance c.maxWidth=d.maxWidth al:Create('UIListLayout',{FillDirection=
Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,HorizontalAlignment=b.alignment or Enum.
HorizontalAlignment.Left,SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,0),Parent=am})return c end function ag.
_reel(al,am)local b=al.slots[am]if b.reel then return b.reel end local c=al.window:Create('Frame',{Name='Reel',Size=
UDim2.fromOffset(al.maxWidth,al.height),BackgroundTransparency=1,BorderSizePixel=0,ClipsDescendants=true,ZIndex=al.
zIndex,Parent=al.container})local d=al.window:Create('Frame',{Size=UDim2.fromOffset(al.maxWidth,al.height),AnchorPoint=
Vector2.new(0.5,0),Position=UDim2.new(0.5,0,0,0),BackgroundTransparency=1,BorderSizePixel=0,ZIndex=al.zIndex,Parent=c})
for e=0,ah-1 do al.window:Create('TextLabel',{Text=tostring(e%10),Position=UDim2.fromOffset(0,e*al.height),Size=UDim2.
fromOffset(al.maxWidth,al.height),BackgroundTransparency=1,BorderSizePixel=0,TextSize=al.textSize,TextXAlignment=Enum.
TextXAlignment.Center,TextYAlignment=Enum.TextYAlignment.Center,TextTransparency=al.transparency,ZIndex=al.zIndex,Parent
=d},{TextColor3='ContentColor',FontFace='Font'})end local e={cell=c,strip=d,digit=0,target=0,stripTween=nil,sizeTween=
nil}b.reel=e return e end function ag._static(al,am)local b=al.slots[am]if b.static then return b.static end local c=al.
window:Create('TextLabel',{Name='Static',Size=UDim2.fromOffset(0,al.height),AutomaticSize=Enum.AutomaticSize.X,
BackgroundTransparency=1,BorderSizePixel=0,TextSize=al.textSize,TextXAlignment=Enum.TextXAlignment.Center,TextYAlignment
=Enum.TextYAlignment.Center,TextTransparency=al.transparency,ZIndex=al.zIndex,Parent=al.container},{TextColor3=
'ContentColor',FontFace='Font'})b.static=c return c end local function al(am)if am.stripTween then am.stripTween:Cancel(
)am.stripTween=nil end if am.sizeTween then am.sizeTween:Cancel()am.sizeTween=nil end end function ag._reelSnap(am,b,c)
al(b)b.cell.Size=UDim2.fromOffset(am.advance[c],am.height)b.strip.Position=UDim2.new(0.5,0,0,-c*am.height)b.digit=c b.
target=c end function ag._reelRoll(am,b,c,d)if b.stripTween or b.sizeTween then am:_reelSnap(b,b.target)end local e=b.
digit if e==c then return end local f,g if d then f=e g=e+(c-e)%10 else f=e+10 g=f-(e-c)%10 end b.strip.Position=UDim2.
new(0.5,0,0,-f*am.height)b.target=c local h,i=ae.tweenService:Create(b.strip,am.roll,{Position=UDim2.new(0.5,0,0,-g*am.
height)}),ae.tweenService:Create(b.cell,am.roll,{Size=UDim2.fromOffset(am.advance[c],am.height)})b.stripTween=h b.
sizeTween=i h.Completed:Connect(function(j)if j==Enum.PlaybackState.Completed and b.stripTween==h then am:_reelSnap(b,c)
end end)h:Play()i:Play()b.digit=c end function ag._putDigit(am,b,c,d,e)local f=am:_reel(b)local g=not f.cell.Visible f.
cell.Visible=true f.cell.LayoutOrder=-b if am.slots[b].static then am.slots[b].static.Visible=false end if e and not g
then am:_reelRoll(f,c,d)else am:_reelSnap(f,c)end end function ag._putStatic(am,b,c)local d=am:_static(b)if not d.
Visible then d.TextTransparency=am.transparency end d.Text=c d.Visible=true d.LayoutOrder=-b if am.slots[b].reel then am
.slots[b].reel.cell.Visible=false end end function ag._hide(am,b)local c=am.slots[b]if not c then return end if c.reel
then c.reel.cell.Visible=false end if c.static then c.static.Visible=false end end function ag._render(am,b,c,d)b=
tostring(b)if b==am._lastText then return end am._lastText=b local e={}for f,g in utf8.codes(b)do table.insert(e,utf8.
char(g))end local f=#e for g=0,math.max(f,am.length)-1 do am.slots[g]=am.slots[g]or{}if g<f then local h=e[f-g]if h:
match'%d'then am:_putDigit(g,tonumber(h),d,c)else am:_putStatic(g,h)end else am:_hide(g)end end am.length=f end function
ag.to(am,b,c)am:_render(b,true,c)end function ag.snap(am,b)am:_render(b,false,true)end function ag.reveal(am,b,c,d)am.
transparency=b for e,f in am.slots do if f.static and f.static.Visible then am.window:_reveal(f.static,{TextTransparency
=b},c,d)end if f.reel then for g,h in f.reel.strip:GetChildren()do if h:IsA'TextLabel'then am.window:_reveal(h,{
TextTransparency=b},c,d)end end end end end return ag end)()end,[65]=function()local aa,ab,ac=a(65)local ad return(
function(...)type OrderedElement={main:GuiObject,descriptor:{main:GuiObject}?}local function ae(af:OrderedElement,ag:
number)af.main.LayoutOrder=ag if af.descriptor then af.descriptor.main.LayoutOrder=ag+1 end end return ae end)()end,[66]
=function()local aa,ab,ac=a(66)local ad return(function(...)local ae={}function ae.join(af:string,ag:string?):string if
not ag or ag==''then return af end return af..'/'..ag end local function af(ag:string):string local ah repeat ah=ag ag=
ag:gsub('%.%.','')until ag==ah return ag end function ae.sanitizeFolder(ag:unknown):string local ah=tostring(ag):gsub(
'\\','/'):gsub('[:<>"|?*%c]','')ah=af(ah):gsub('/+','/')return(ah:gsub('^/+',''))end function ae.sanitizeFile(ag:unknown
):string local ah=tostring(ag):gsub('[/\\]',''):gsub('[:<>"|?*%c]','')return af(ah)end function ae.basename(ag:unknown):
string return tostring(ag):match'[^/\\]+$'or tostring(ag)end function ae.stripExtension(ag:unknown,ah:string?):string if
ah and ah~=''then local ai=tostring(ag)if ai:sub(-#ah)==ah then return ai:sub(1,-#ah-1)end return ai end local ai=
tostring(ag):match'^(.+)%.%w+$'return ai or tostring(ag)end return ae end)()end,[67]=function()local aa,ab,ac=a(67)local
ad return(function(...)local ae,af,ag={},ac(ab.Parent.persistenceConfig),ac(ab.Parent.persistenceSettings)ae.getPath=af.
getPath ae.exists=af.exists ae.save=af.save ae.load=af.load ae.unread=af.unread ae.applyTo=af.applyTo ae.list=af.list ae
.delete=af.delete ae.getSettingsPath=ag.getSettingsPath ae.saveSettings=ag.saveSettings ae.loadSettings=ag.loadSettings
return ae end)()end,[68]=function()local aa,ab,ac=a(68)local ad return(function(...)local ae,af,ag,ah,ai,aj,ak=ac(ab.
Parent.variables),ac(ab.Parent.filesystem),ac(ab.Parent.log),ac(ab.Parent.path),ac(ab.Parent.persistencePaths),ac(ab.
Parent.persistenceWrite),{}type PersistedControl={value:unknown,flag:string?,_canBeNil:boolean?,_serialize:((
PersistedControl)->unknown)?,_deserialize:((PersistedControl,unknown)->())?,Set:(PersistedControl,unknown)->()}type
ConfigWindow={controls:{[string]:PersistedControl},configuration:{fileName:string?,customFolder:string?},name:string,
_loading:boolean?,_loadedConfig:{[string]:unknown}?,_loadedConfigPath:string?,_seenConfigPaths:{[string]:boolean}?}
local function al(am:ConfigWindow,b:string)local c=am._seenConfigPaths or{}c[b]=true am._seenConfigPaths=c end function
ak.getPath(am:ConfigWindow,b:unknown?):(string?,string?)return ai.getConfigPath(am,b)end function ak.exists(am:
ConfigWindow,b:string?):boolean?local c,d=ak.getPath(am,b)if not d or typeof(af.isfile)~='function'then return nil end
for e,f in{d,aj.tempPathFor(d)}do local g,h=pcall(af.isfile,f)if not g or type(h)~='boolean'then return nil end if h
then return true end end return false end function ak.unread(am:ConfigWindow):boolean local b,c=ak.getPath(am)if not c
or(am._seenConfigPaths and am._seenConfigPaths[c])then return false end return ak.exists(am)==true end function ak.save(
am:ConfigWindow,b:unknown?):boolean local c,d=ak.getPath(am,b)if not c or not d then ag.warn(
"0xKun1 UI: configuration name '"..tostring(b).."' has no usable characters")return false end if typeof(af.writefile)~=
'function'then return false end local e:{[string]:unknown}={}for f,g in am.controls do local h,i=pcall(function()local h
=g._serialize if h then return h(g)end return g.value end)if h then e[f]=i else ag.warn(
"0xKun1 UI: Failed to serialize flag '"..tostring(f).."' - "..tostring(i))end end local f=am._loadedConfig if f and am.
_loadedConfigPath==d then for g,h in f do if am.controls[g]==nil then e[g]=h end end end local g,h=pcall(ae.httpService.
JSONEncode,ae.httpService,e)if not g then ag.warn('0xKun1 UI: Failed to encode configuration - '..tostring(h))return
false end local i,j=pcall(function()aj.write(c,d,h)end)if not i then ag.warn('0xKun1 UI: Failed to save configuration - '
..tostring(j))return false end al(am,d)if am._loadedConfigPath==nil or am._loadedConfigPath==d then am._loadedConfig=e
am._loadedConfigPath=d end return true end local function am(b:string):({[string]:unknown}?,string?)if not af.isfile(b)
then return nil,nil end local c,d=pcall(af.readfile,b)if not c or type(d)~='string'then ag.warn
'0xKun1 UI: Failed to read configuration file'return nil,nil end local e,f=pcall(ae.httpService.JSONDecode,ae.httpService
,d)if not e or type(f)~='table'then return nil,d end return f::{[string]:unknown},d end local function b(c:string):
string local d=ah.stripExtension(c,'.rfld')local e,f=d..' (Incorrect Format).rfld',2 while af.isfile(e)do if f>100 then
error'no free backup name'end e=d..' (Incorrect Format '..f..').rfld'f+=1 end return e end function ak.load(c:
ConfigWindow,d:unknown?):boolean local e,f=ak.getPath(c,d)if not e or not f then ag.warn(
"0xKun1 UI: configuration name '"..tostring(d).."' has no usable characters")return false end if typeof(af.isfile)~=
'function'then return false end al(c,f)local g,h=am(f)if not g and h then local i,j=am(aj.tempPathFor(f))if i and j then
g=i pcall(aj.restore,f,j)end end if not g then if h then ag.warn
[[0xKun1 UI: Configuration file has an invalid format, backing up and resetting]]pcall(function()local i=b(f)af.
ensureDir(e)aj.writeVerified(i,h)af.delfile(f)end)end return false end local i,j=g::{[string]:unknown},c._loading c.
_loading=true local k,l=pcall(function()for k,l in c.controls do ak.applyTo(l,i[k])end end)c._loading=j if not k then ag
.warn('0xKun1 UI: Failed to apply configuration - '..tostring(l))end c._loadedConfig=i c._loadedConfigPath=f return true
end function ak.applyTo(c:PersistedControl,d:unknown)if d==nil and not c._canBeNil then return end local e,f=pcall(
function()local e=c._deserialize if e then e(c,d)else c:Set(d)end end)if not e then ag.warn(
"0xKun1 UI: Failed to restore flag '"..tostring(c.flag).."' - "..tostring(f))end end function ak.list(c:ConfigWindow):{
string}local d,e:{string}=ak.getPath(c),{}if not d then return e end local f,g=pcall(af.listfiles,d)if not f or type(g)
~='table'then return e end for h,i in g do local j=ah.basename(i)if j:sub(-5)=='.rfld'then local k=ah.stripExtension(j,
'.rfld')if k and k~=''and not k:find' %(Incorrect Format[^%)]*%)$'then table.insert(e,k)end end end table.sort(e)return
e end function ak.delete(c:ConfigWindow,d:unknown):boolean if type(d)~='string'or d==''then return false end local e,f=
ak.getPath(c,d)if not f then return false end if typeof(af.isfile)~='function'or not af.isfile(f)then return false end
pcall(af.delfile,aj.tempPathFor(f))return(pcall(af.delfile,f))end return ak end)()end,[69]=function()local aa,ab,ac=a(69
)local ad return(function(...)local ae,af,ag=ac(ab.Parent.variables),ac(ab.Parent.path),{}type ConfigWindow={
configuration:{fileName:string?,customFolder:string?},name:string}function ag.getConfigPath(ah:ConfigWindow,ai:unknown?)
:(string?,string?)local aj=ae.fileSystemManager:getPath'Configurations'if ah.configuration.customFolder then aj=af.join(
aj,af.sanitizeFolder(ah.configuration.customFolder))end if ai~=nil then local ak=af.sanitizeFile(ai)if ak==''then return
nil,nil end return aj,af.join(aj,ak..'.rfld')end local ak=af.sanitizeFile(ah.configuration.fileName or ah.name)if ak==''
then ak=af.sanitizeFile(ah.name)end if ak==''then ak='Configuration'end return aj,af.join(aj,ak..'.rfld')end function ag
.getSettingsPath():(string,string)local ah=ae.fileSystemManager:getPath'Settings'return ah,af.join(ah,'0xKun1.rfld')
end return ag end)()end,[70]=function()local aa,ab,ac=a(70)local ad return(function(...)local ae,af,ag,ah,ai,aj=ac(ab.
Parent.variables),ac(ab.Parent.filesystem),ac(ab.Parent.persistencePaths),ac(ab.Parent.persistenceWrite),ac(ab.Parent.
enums),{}type SettingsWindow={settings:{toggleKeybind:EnumItem,mouseOverride:boolean,keepOnScreen:boolean,welcomeToast:
boolean,haptics:boolean,reducedMotion:boolean,showProfile:boolean,usageAnalytics:boolean}}type DecodedSettings={
toggleKeybind:{[number]:unknown}?,mouseOverride:unknown?,keepOnScreen:unknown?,welcomeToast:unknown?,haptics:unknown?,
reducedMotion:unknown?,showProfile:unknown?,usageAnalytics:unknown?}function aj.getSettingsPath():(string,string)return
ag.getSettingsPath()end function aj.saveSettings(ak:SettingsWindow):boolean local al,am=aj.getSettingsPath()local b:{[
string]:unknown}={toggleKeybind={tostring(ak.settings.toggleKeybind.EnumType),ak.settings.toggleKeybind.Value}::{unknown
},mouseOverride=ak.settings.mouseOverride,keepOnScreen=ak.settings.keepOnScreen,welcomeToast=ak.settings.welcomeToast,
haptics=ak.settings.haptics,reducedMotion=ak.settings.reducedMotion,showProfile=ak.settings.showProfile,usageAnalytics=
ak.settings.usageAnalytics}local c,d=pcall(ae.httpService.JSONEncode,ae.httpService,b)if not c then return false end
local e=pcall(ah.write,al,am,d)if not e then return false end return true end local function ak(al:string):(
DecodedSettings?,string?,boolean)local am=false local b=pcall(function()am=af.isfile(al)end)if not am then return nil,
nil,b end local c,d=pcall(af.readfile,al)if not c or type(d)~='string'then return nil,nil,false end local e,f=pcall(ae.
httpService.JSONDecode,ae.httpService,d)if not e or type(f)~='table'then return nil,d,true end return f::DecodedSettings
,d,true end function aj.loadSettings(al:SettingsWindow):boolean local am,b=aj.getSettingsPath()local c,d,e=ak(b)if not c
and e then local f,g=ak(ah.tempPathFor(b))if f and g then c=f pcall(ah.restore,b,g)end end if not c then return false
end if c.toggleKeybind then pcall(function()local f=tostring(c.toggleKeybind[1]):gsub('^Enum%.','')local g=(Enum::any)[f
]if g then local h=ai.itemFromValue(g,c.toggleKeybind[2])if h then al.settings.toggleKeybind=h end end end)end if type(c
.mouseOverride)=='boolean'then al.settings.mouseOverride=c.mouseOverride end if type(c.keepOnScreen)=='boolean'then al.
settings.keepOnScreen=c.keepOnScreen end if type(c.welcomeToast)=='boolean'then al.settings.welcomeToast=c.welcomeToast
end if type(c.reducedMotion)=='boolean'then al.settings.reducedMotion=c.reducedMotion end if type(c.haptics)=='boolean'
then al.settings.haptics=c.haptics end if type(c.showProfile)=='boolean'then al.settings.showProfile=c.showProfile end
if type(c.usageAnalytics)=='boolean'then al.settings.usageAnalytics=c.usageAnalytics end return true end return aj end)(
)end,[71]=function()local aa,ab,ac=a(71)local ad return(function(...)local ae,af,ag=ac(ab.Parent.filesystem),{},
'.saving'function af.tempPathFor(ah:string):string return ah..ag end function af.writeVerified(ah:string,ai:string)ae.
writefile(ah,ai)if ae.readfile(ah)~=ai then error'file did not write cleanly'end end function af.restore(ah:string,ai:
string)af.writeVerified(ah,ai)pcall(ae.delfile,af.tempPathFor(ah))end function af.write(ah:string,ai:string,aj:string)ae
.ensureDir(ah)af.writeVerified(af.tempPathFor(ai),aj)af.restore(ai,aj)end return af end)()end,[72]=function()local aa,ab
,ac=a(72)local ad return(function(...)local ae=ac(ab.Parent.variables)local af,ag=ae.userInputService,{}function ag.
position(ah):Vector2 if ah.UserInputType.Name=='Touch'then return Vector2.new(ah.Position.X,ah.Position.Y)end return af:
GetMouseLocation()end function ag.releases(ah,ai):boolean return ai==ah or(ah.UserInputType.Name=='MouseButton1'and ai.
UserInputType.Name=='MouseButton1')end function ag.held(ah):boolean return ah~=nil and ah.UserInputState~=Enum.
UserInputState.Cancel end return ag end)()end,[73]=function()local aa,ab,ac=a(73)local ad return(function(...)local ae=
ac(ab.Parent.variables)local af=ae.userInputService return function(ag,ah,ai,aj)local ak,al,b=ah.UserInputType==Enum.
UserInputType.Touch,{},{}function b.Disconnect(c)for d,e in al do e:Disconnect()end table.clear(al)end ag.
_dragConnection=b local function c()if ag._dragConnection~=b then return end if ag.window.unloaded then b:Disconnect()ag
._dragConnection=nil return end ag:_endDrag()end al[1]=af.InputEnded:Connect(function(d)if d==ah or(not ak and d.
UserInputType==Enum.UserInputType.MouseButton1)then c()end end)al[2]=af.WindowFocusReleased:Connect(c)al[3]=ae.
runService.RenderStepped:Connect(function()if ag.window.unloaded or ah.UserInputState==Enum.UserInputState.Cancel or ah.
UserInputState==Enum.UserInputState.End or(aj and not ak and not af:IsMouseButtonPressed(Enum.UserInputType.MouseButton1
))then c()return end ai(ag,if ak then ah.Position else nil)end)ai(ag,if ak then ah.Position else nil)end end)()end,[74]=
function()local aa,ab,ac=a(74)local ad return(function(...)local ae=ac(ab.Parent.services)export type RuntimeState={
secureMode:boolean,coreGui:CoreGui,workspace:Workspace,runService:RunService,userInputService:UserInputService,
guiService:GuiService,localPlayer:Player?,tweenService:TweenService,httpService:HttpService,textService:TextService,
replicatedStorage:ReplicatedStorage,localizationService:LocalizationService,guiContainer:Instance}local af={}::
RuntimeState af.secureMode=false af.coreGui=ae.getService'CoreGui'::CoreGui af.
workspace=ae.getService'Workspace'::Workspace af.runService=ae.getService'RunService'::RunService af.userInputService=ae
.getService'UserInputService'::UserInputService af.guiService=ae.getService'GuiService'::GuiService af.localPlayer=(ae.
getService'Players'::Players).LocalPlayer af.tweenService=ae.getService'TweenService'::TweenService af.httpService=ae.
getService'HttpService'::HttpService af.textService=ae.getService'TextService'::TextService af.replicatedStorage=ae.
getService'ReplicatedStorage'::ReplicatedStorage af.localizationService=ae.getService'LocalizationService'::
LocalizationService af.guiContainer=(function():Instance if af.runService:IsStudio()then local ag=af.localPlayer if ag
then return ag.PlayerGui end return af.coreGui end if typeof(gethui)=='function'then local ag,ah=pcall(gethui)if ag and
ah then return ah end end return af.coreGui end)()return af end)()end,[75]=function()local aa,ab,ac=a(75)local ad return
(function(...)local ae={}function ae.getService(af)local ag=game:GetService(af)return if cloneref then cloneref(ag)else
ag end return ae end)()end,[76]=function()local aa,ab,ac=a(76)local ad return(function(...)local ae,af,ag=
'',1,50 local function ah(ai)local aj=game:GetService(ai)return if cloneref then cloneref(aj)else
aj end local ai,aj,ak,al,b,c=ah'Players',ah'UserInputService',ah'GuiService',ah'HttpService',ah'RunService',ah
'Workspace'local function d(e)return if cloneref and e then cloneref(e)else e end local function e()return d(ai.
LocalPlayer)end local function f(g,h)return g:Connect(function(...)pcall(h,...)end)end local g=(syn and syn.request)or(
fluxus and fluxus.request)or(http and http.request)or http_request or request local function h(i,j)local k=j or
0x811c9dc5 for l=1,#i do k=bit32.bxor(k,string.byte(i,l))k=(k*0x1000193)%0x100000000 end return k end local function i(j
)return string.format('%08x%08x',h(j),h(j,0x50c5d1f))end local function j(k)local l,m,n=h(k),'',
'0123456789abcdefghijklmnopqrstuvwxyz'repeat local o=l%36 m=string.sub(n,o+1,o+1)..m l=(l-o)/36 until l==0 return m end
local k={{'silentaim',{'silent aim','silentaim'}},{'aimbot',{'aimbot','aim bot','aimlock','aim lock','lock on','lockon',
'triggerbot'}},{'esp',{'esp','chams','tracer','highlight','wallhack','box esp','name esp'}},{'killaura',{'kill aura',
'killaura','kill all','auto kill','autokill'}},{'autofarm',{'auto farm','autofarm','farm','auto collect','autocollect',
'auto grind','auto quest','auto level'}},{'autobuy',{'auto buy','autobuy','auto purchase','auto hatch','auto roll',
'auto spin'}},{'autosell',{'auto sell','autosell','sell all'}},{'autoequip',{'auto equip','equip best','autoequip'}},{
'fly',{'fly','flight'}},{'speed',{'speed','walkspeed','walk speed','jump power','jumppower'}},{'noclip',{'noclip',
'no clip'}},{'teleport',{'teleport','tp to',' tp','goto','go to'}},{'godmode',{'god mode','godmode','invincib',
'no damage','infinite health'}},{'infinitejump',{'infinite jump','inf jump','infjump'}},{'dupe',{'dupe','duplicate'}},{
'trade',{'trade','freeze trade'}},{'visual',{'fov','fullbright','full bright','no fog','nofog','xray','x-ray'}},{
'settings',{'setting','config','keybind','save','load','theme','destroy ui','unload','menu'}}}local function l(m)local n
=' '..string.lower(tostring(m or''))..' 'for o,p in k do for q,r in p[2]do if string.find(n,r,1,true)then return p[1]end
end end return'misc'end local function m()local n,o='computer','keyboard'pcall(function()if ak:IsTenFootInterface()then
n,o='console','gamepad'elseif aj.VREnabled then n,o='vr','vr'elseif aj.TouchEnabled and not aj.KeyboardEnabled then
local p=d(c.CurrentCamera).ViewportSize n=if math.min(p.X,p.Y)>=600 then'tablet'else'phone'o='touch'end end)local p,q,r,
s='unknown',0,'unknown',0 pcall(function()local t=d(c.CurrentCamera).ViewportSize local u=math.max(t.X,t.Y)p=if u<900
then's'elseif u<1400 then'm'elseif u<2000 then'l'else'xl'end)pcall(function()q=d(UserSettings():GetService
'UserGameSettings').SavedQualityLevel.Value end)pcall(function()r=string.sub(tostring(e().LocaleId),1,16)end)pcall(
function()local t=os.time()local u,v=os.date('!*t',t),os.date('*t',t)s=math.floor((os.time(v)-os.time(u))/60+0.5)end)
return{n,o,p,q,r,s}end local function n(o)pcall(function()local p={}for q,r in ai:GetPlayers()do table.insert(p,r.Name)
table.insert(p,r.DisplayName)end table.sort(p,function(q,r)return#q>#r end)for q,r in p do if#r>=3 then o=string.gsub(o,
string.gsub(r,'%p','%%%0'),'<player>')end end end)return o end local function o(p,q)local r=string.gsub(tostring(p or'')
,'<[^>]*>','')r=n(r)r=string.gsub(r,'%d+','#')r=string.gsub(r,'%s+',' ')r=string.match(r,'^%s*(.-)%s*$')or''return
string.sub(r,1,q or 60)end local function p(q)local r=n(tostring(q or''))r=string.gsub(r,'%d+','#')r=string.gsub(r,'%s+'
,' ')r=string.sub(r,1,160)local s,t=string.lower(r),'game'if string.find(s,'ban')then t='ban'elseif string.find(s,
'exploit')or string.find(s,'cheat')or string.find(s,'hack')or string.find(s,'detect')or string.find(s,'suspicious')or
string.find(s,'unusual')or string.find(s,'anti')then t='anticheat'elseif string.find(s,'idle')or string.find(s,'afk')or
string.find(s,'inactiv')then t='idle'elseif string.find(s,'shut')or string.find(s,'restart')or string.find(s,'server')or
string.find(s,'update')then t='server'end return r,t,i(s)end local q={}q.__index=q local function r(s)local t={}for u=1,
s do t[u]=string.format('%x',math.random(0,15))end return table.concat(t)end function q.new(s)local t=setmetatable({},q)
t._token=s.token t._lib={tostring(s.lib or'other'),tostring(s.libVersion or'')}t._theme=if s.theme~=nil then string.sub(
tostring(s.theme),1,32)else nil t._tabs={}t._sections={}t._subtitle=if s.subtitle~=nil then s.subtitle else nil t.
_script=s.script or{}t._run=r(16)t._seq=0 t._start=os.clock()t._elements={}t._order={}t._ordered={}t._session={inView=0,
viewSince=os.clock(),minimised=0,reopened=0,closed=false,idle=0}t._lastInput=os.clock()t._lastUsed=nil t._lastUsedAt=0 t
._errors=0 t._events={}t._key={0,0,0,0,0}t._keyAwaySince=nil t._request=s.request or g t._disabled=t._request==nil t.
_config=nil t._detail=false t._fps=0 pcall(function()t._device=m()end)if s.config then t:_apply(s.config)end if not t.
_disabled and not s.manual then task.spawn(function()t:_start_()end)end return t end function q._apply(s,t)if type(t)~=
'table'or t.on==false then s._disabled=true return false end s._config=t s._detail=math.random()<(tonumber(t.detail)or
0.1)return true end function q._start_(s)if not s._config then local t pcall(function()local u=s._request{Url=ae..
'/v1/config?k='..s._token,Method='GET'}t=al:JSONDecode(u.Body)end)if not s:_apply(t)then return end end local t=s.
_config if not s:_inSample()then s:_startBatch()s._disabled=true return end pcall(function()f(aj.InputBegan,function()
local u=os.clock()if u-s._lastInput>60 then s._session.idle+=u-s._lastInput end s._lastInput=u end)f(aj.
WindowFocusReleased,function()s:_viewStop()if s._keyAwaySince==nil and s._key[2]==1 and s._key[5]==0 then s.
_keyAwaySince=os.clock()end end)f(aj.WindowFocused,function()s._session.viewSince=os.clock()if s._keyAwaySince then s.
_key[3]+=os.clock()-s._keyAwaySince s._keyAwaySince=nil end end)end)pcall(function()f(e().OnTeleport,function(u)if u==
Enum.TeleportState.Started then s:_flush(true)end end)end)s:_watchKicks()s:_startBatch()s:_waitFor(tonumber(t.firstBatch
)or 60)while not s._disabled and not s._session.closed do s:_sampleFrames()s:_flush(false)s:_waitFor(tonumber(t.every)or
300)end end function q._inSample(s)local t=tonumber(s._config and s._config.sample)or 1 s._countOnly=math.random()>=t if
s._countOnly then s._detail=false end return not s._countOnly end function q._startBatch(s)if s._config and s._config.
start~=false then s:_flush(false)end end function q._waitFor(s,t)local u=t while u>0 and not s._disabled and not s.
_session.closed do local v=math.min(u,5)task.wait(v)u-=v end end function q._viewStop(s)if s._session.viewSince then s.
_session.inView+=os.clock()-s._session.viewSince s._session.viewSince=nil end end function q._sampleFrames(s)pcall(
function()local t,u=0,0 local v=f(b.RenderStepped,function(v)t+=1 u+=v end)task.wait(5)v:Disconnect()if u>0 then s._fps=
math.floor(t/u+0.5)end end)end function q.section(s,t,u)pcall(function()s._sections[tonumber(t)or 0]=u end)end function
q.describe(s,t,u)pcall(function()local v=s._elements[t]if v and u and u~=''and v.description~=u then v.description=u v.
labelSent=false end end)end function q.element(s,t,u,v)local w,x=pcall(function()local w=tostring(t)..'|'..tostring(u)..
'|'..tostring(v or 0)local x=j(w)if not s._elements[x]then s._elements[x]={type=tostring(t),tab=tonumber(v)or 0,category
=l(u),label=u,labelSent=false,section=s._sections[tonumber(v)or 0],uses=0,onSince=nil,onSeconds=0,value=0,seen=false,
rage=0,presses={}}table.insert(s._order,x)end return x end)return if w then x else nil end function q.used(s,t,u,v)
pcall(function()local w=t and s._elements[t]if not w then return end local x=os.clock()w.uses+=1 w.seen=true if v~=nil
then s:state(t,v)end table.insert(w.presses,x)if#w.presses>3 then table.remove(w.presses,1)end if#w.presses==3 and w.
presses[3]-w.presses[1]<=1 then w.rage+=1 w.presses={}end s._lastUsed,s._lastUsedAt=t,x if s._detail and#s._ordered<ag
then table.insert(s._ordered,{math.floor(x-s._start),t,tostring(u or'use')})end end)end function q.state(s,t,u)pcall(
function()local v=t and s._elements[t]if not v then return end local w=math.clamp(tonumber(u)or 0,0,1)if v.type==
'toggle'then if w>=1 and not v.onSince then v.onSince=os.clock()elseif w<1 and v.onSince then v.onSeconds+=os.clock()-v.
onSince v.onSince=nil end end v.value=w end)end function q.tabName(s,t,u)pcall(function()local v=tonumber(t)if v and not
s._tabs[v]then s._tabs[v]={name=u,sent=false}end end)end function q.tab(s,t)pcall(function()for u,v in s._elements do if
v.tab==t then v.seen=true end end end)end function q.window(s,t)pcall(function()local u=s._session if t=='minimise'then
u.minimised+=1 s:_viewStop()elseif t=='restore'or t=='open'then if t=='restore'then u.reopened+=1 end u.viewSince=u.
viewSince or os.clock()elseif t=='close'then s:_viewStop()u.closed=true task.spawn(function()s:_flush(true)end)end end)
end function q.keyScreen(s,t)pcall(function()local u=s._key if t=='shown'then u[1]=1 elseif t=='copied'then u[2]=1
elseif t=='attempt'then u[4]+=1 elseif t=='accepted'then u[5]=1 end end)end function q.error(s,t)s._errors+=1 end
function q.track(s,t)pcall(function()local u=string.lower(string.sub(tostring(t),1,32))u=string.gsub(u,'[^%w_.-]','_')s.
_events[u]=(s._events[u]or 0)+1 end)end function q.disable(s)s._disabled=true end function q.config(s)return s._config,s
._config~=nil or s._disabled end function q._watchKicks(s)task.spawn(function()local t=ah'CoreGui'for u=1,7200 do task.
wait(1)if s._disabled then return end local v pcall(function()v=t.RobloxPromptGui.promptOverlay:FindFirstChild
'ErrorPrompt'end)if v then local w=''pcall(function()w=v.MessageArea.ErrorFrame.ErrorMessage.Text end)local x,y,z,A=
tonumber(string.match(w,'(%d%d%d+)%)?%s*$'))or tonumber(string.match(w,'[Cc]ode%s*:?%s*(%d+)'))or 0,p(w)local B={}for C,
D in s._elements do if D.onSince then table.insert(B,C)end end s._kick={c=x,k=z,h=A,w=y,l=s._lastUsed,a=if s._lastUsed
then math.floor(os.clock()-s._lastUsedAt)else 0,n=B,s=math.floor(os.clock()-s._start)}s:_flush(true)return end end end)
end function q._title(s)return n(tostring(s._script.name or''))end function q._fingerprint(s)local t=table.clone(s.
_order)table.sort(t)return i(s:_title()..'|'..table.concat(t,','))end function q._flush(s,t)if s._disabled or not s.
_config then return end pcall(function()local u,v=os.clock(),s._session local w,x,y,z=v.inView+(if v.viewSince then u-v.
viewSince else 0),u-s._lastInput,{},{}for A,B in s._elements do local C=B.onSeconds+(if B.onSince then u-B.onSince else
0)if B.uses>0 or B.seen or s._seq==0 or not B.labelSent then table.insert(y,{A,B.type,B.tab,B.category,B.uses,math.
floor(C),B.value,if B.seen then 1 else 0,B.rage})end if t and s._detail then table.insert(z,{A,B.value})end B.uses,B.
rage,B.onSeconds=0,0,0 if B.onSince then B.onSince=u end end local A,B,C={},{},{}for D,E in s._elements do if not E.
labelSent and#A<300 then E.labelSent=true table.insert(A,{D,o(E.label)})if E.section or E.description then table.insert(
C,{D,if E.section then o(E.section)else'',if E.description then o(E.description,140)else''})end end end for D,E in s.
_tabs do if not E.sent then E.sent=true table.insert(B,{D,o(E.name)})end end local D={}for E,F in s._events do table.
insert(D,{E,F})end s._events={}local E={game.PlaceId,game.GameId,0}pcall(function()E[3]=game.PlaceVersion end)local F=0
pcall(function()F=e().UserId end)local G,H='unknown',''pcall(function()local I,J=identifyexecutor()G,H=tostring(I or
'unknown'),tostring(J or'')end)local I={v=af,k=s._token,s=s._run,q=s._seq,u=if F>0 then F else nil,g=E,x={G,H},l=s._lib,
c={i=s._script.id,t=s._script.token,f=s:_fingerprint(),n=s:_title()},d=s._device,f=if s._detail then 1 else 0,co=if s.
_countOnly then 1 else nil,e={math.floor(u-s._start),math.floor(w),v.minimised,v.reopened,if v.closed then 1 else 0,math
.floor(v.idle+(if x>60 then x else 0)),if x>7200 then 1 else 0},t=y,o=if s._detail then s._ordered else nil,z=if#z>0
then z else nil,kk=s._kick,ks=if s._key[1]==1 then s._key else nil,h={s._errors,s._fps or 0},ev=if#D>0 then D else nil,
lb=if#A>0 then A else nil,tn=if#B>0 then B else nil,th=if s._seq==0 then s._theme else nil,sb=if s._seq==0 and s.
_subtitle then o(s._subtitle)else nil,ex=if#C>0 then C else nil}s._seq+=1 s._ordered={}s._errors=0 s._kick=nil local J=
al:JSONEncode(I)task.spawn(function()pcall(function()local K=s._request{Url=ae..'/v1/batch',Method='POST',Headers={[
'Content-Type']='application/json'},Body=J}if K and K.StatusCode==403 then s._disabled=true end end)end)end)end q.
_kickTemplate=p q._categoryOf=l return q end)()end,[77]=function()local aa,ab,ac=a(77)local ad return(function(...)local
ae=ac(ab.Parent.variables)local af,ag,ah:{[string]:number},ai,aj=ae.textService,{},{},0,1024 local function ak(al:
GetTextBoundsParams):unknown local b,c=pcall(function()return af:GetTextBoundsAsync(al)end)return if b then c else nil
end local function al(b:unknown,c:'X'|'Y'):number?if typeof(b)=='Vector2'then return if c=='X'then b.X else b.Y end if
type(b)=='table'and type((b::any)[c])=='number'then return(b::any)[c]end return nil end function ag.textWidth(b:Font,c:
number,d:any):number d=tostring(d)local e=tostring(b.Family)..'|'..tostring(b.Weight)..'|'..tostring(b.Style)..'|'..
tostring(c)..'|'..d local f=ah[e]if f then return f end local g=Instance.new'GetTextBoundsParams'g.Text=d g.Font=b g.
Size=c g.Width=math.huge local h=al(ak(g),'X')if not h then local i=utf8.len(d)or#d return math.ceil(c*0.55*i)end local
i=math.ceil(h)if ai>=aj then ah={}ai=0 end ah[e]=i ai+=1 return i end function ag.textHeight(b:Font,c:number,d:any,e:
number):number local f=Instance.new'GetTextBoundsParams'f.Text=tostring(d)f.Font=b f.Size=c f.Width=e local g=al(ak(f),
'Y')return if g then math.ceil(g)else c end return ag end)()end,[78]=function()local aa,ab,ac=a(78)local ad return(
function(...)local ae,af={},{Toggle=true,Slider=true,Dropdown=true,Input=true,Keybind=true,ColorPicker=true,Custom=true}
local function ag(ah)return if typeof(ah)=='table'then table.clone(ah)else ah end local function ah(ai,aj)if typeof(ai)
~='table'or typeof(aj)~='table'then return ai==aj end if#ai~=#aj then return false end for ak,al in ai do if aj[ak]~=al
then return false end end return true end local function ai(aj,ak)assert(type(ak)=='function',
'Expected a change callback')local al={Connected=aj~=nil}function al.Disconnect(b)if b.Connected then b.Connected=false
table.remove(aj,table.find(aj,b))b.callback=nil aj=nil end end if aj then al.callback=ak table.insert(aj,al)end return
al end local function aj(ak,al)local b=ak._valueEvents return ai(b and b.listeners,al)end function ae.observe(ak,al)
local b=ak._valueEvents return ai(b and b.observers,al)end function ae.isDefault(ak)local al=ak._valueEvents return al
and al.defaultAlpha==ak.alpha and ah(al.default,ak._desiredValue or ak.value)end local function ak(al,b)local c=al.
_valueEvents if not c then return end if al.__type=='ColorPicker'then al.alpha=c.defaultAlpha end local d=al._resetValue
or al.Set d(al,ag(c.default),b)end function ae.attach(al)if not af[al.__type]or al._valueEvents then return end al.
_valueEvents={default=ag(al._desiredValue or al.value),defaultAlpha=al.alpha,previous=ag(al.value),alpha=al.alpha,
listeners={},observers={}}al.Reset=ak al.OnChanged=aj end function ae.changed(al,b)local c=al._valueEvents if not c or(c
.alpha==al.alpha and ah(c.previous,al.value))then return end c.previous=ag(al.value)c.alpha=al.alpha local d=c.previous
if al.__type=='Dropdown'and not al.multiSelect then d=d[1]end local e=c.alpha if#c.observers>0 then for f,g in table.
clone(c.observers)do if g.Connected then g.callback(ag(d),e)end end end if not b and#c.listeners>0 then for f,g in table
.clone(c.listeners)do if g.Connected then if al.__type=='ColorPicker'then al.window:_runGuarded(al,g.callback,d,e)else
al.window:_runGuarded(al,g.callback,ag(d))end end end end end function ae.detach(al)local b=al._valueEvents if not b
then return end al._valueEvents=nil for c,d in{b.observers,b.listeners}do while#d>0 do d[#d]:Disconnect()end end end
return ae end)()end,[79]=function()local aa,ab,ac=a(79)local ad return(function(...)local ae,af,ag,ah,ai,aj=ac(ab.Parent
.runtime),ac(ab.Parent.constants),ac(ab.Parent.log),ac(ab.Parent.filesystemManager),ac(ab.Parent.assetResolver),ac(ab.
Parent.fontManager)type RuntimeState=ae.RuntimeState type FileSystemManager=ah.FileSystemManager type AssetResolver=ai.
AssetResolver type FontManager=aj.FontManager export type VariablesState=RuntimeState&{fallbackFont:Font,
fileSystemManager:FileSystemManager,assetResolver:AssetResolver,fontManager:FontManager,setFallbackFont:(font:Enum.Font|
Font)->(),brandFont:(weight:Enum.FontWeight?)->Font}local ak=table.clone(ae)::VariablesState ag.setSecureModeSource(
function()return ak.secureMode end)ak.fallbackFont=Font.fromEnum(Enum.Font.BuilderSans)ak.fileSystemManager=ah.new()ak.
assetResolver=ai.new(true,ai.Enum.AssetDownloadUrl.RoProxyDownloadUrl)::AssetResolver ak.fontManager=aj.new(ak.
fileSystemManager:getAssetsFolder'fonts',false,true,ai.Enum.AssetDownloadUrl.RoProxyDownloadUrl,{saveToDisk=true,
skipCache=false,fallbackFont=ak.fallbackFont})::FontManager function ak.setFallbackFont(al:Enum.Font|Font)if typeof(al)
=='EnumItem'then al=Font.fromEnum(al)end if typeof(al)=='Font'then ak.fallbackFont=al ak.fontManager.defaultOptions.
fallbackFont=al end end function ak.brandFont(al:Enum.FontWeight?):Font if ak.secureMode then return Font.new(ak.
fallbackFont.Family,al)end return Font.new(af.fontAsset,al)end return ak end)()end,[80]=function()local aa,ab,ac=a(80)
local ad return(function(...)local ae,af=ac(ab.Parent.layouts),{}export type Profile={defaultSize:Vector2,minSize:
Vector2,maxOccupancyX:number,maxOccupancyY:number?,marginFloorX:number,marginFloorY:number,topbarClearance:number?,
maxAspectRatio:number,minAspectRatio:number?,widthCompensation:number?,chromeHeight:number}local ag,ah=200,{top={
defaultSize=Vector2.new(475,500),minSize=Vector2.new(300,285),maxOccupancyX=0.86,topbarClearance=36,marginFloorX=24,
marginFloorY=28,maxAspectRatio=2.3,widthCompensation=130,chromeHeight=ae.top.chromeHeight}::Profile,sidebar={defaultSize
=Vector2.new(685,450),minSize=Vector2.new(560,350),maxOccupancyX=0.92,maxOccupancyY=0.8,marginFloorX=24,marginFloorY=28,
maxAspectRatio=2.6,minAspectRatio=1.2,chromeHeight=ae.sidebar.chromeHeight}::Profile}function af.profile(ai:ae.Mode?):
Profile if ai=='sidebar'then return ah.sidebar end return ah.top end function af.pageHeight(ai:number?,aj:ae.Mode?):
number local ak=af.profile(aj)local al=if ai and ai>0 then ai else ak.minSize.Y return math.max(al-ak.chromeHeight,0)end
local function ai(aj:Profile,ak:number):number local al=ak-aj.marginFloorY if aj.topbarClearance then al=math.min(al,ak-
aj.topbarClearance*2)end if aj.maxOccupancyY then al=math.min(al,ak*aj.maxOccupancyY)end return al end local function aj
(ak:number,al:number,b:number):number return math.clamp((al-ak)/(al-b),0,1)end local function ak(al:Profile,b:number,c:
number):UDim2 local d=math.floor(math.min(math.clamp(c,al.minSize.Y,al.defaultSize.Y),c))local e=aj(d,al.defaultSize.Y,
al.minSize.Y)local f=math.max(al.defaultSize.X+(al.widthCompensation::number)*e,al.minSize.X)return UDim2.fromOffset(
math.floor(math.min(f,b,d*al.maxAspectRatio)),d)end local function al(b:Profile,c:number,d:number):UDim2 local e,f=math.
min(math.clamp(c,b.minSize.X,b.defaultSize.X),c),math.min(math.clamp(d,b.minSize.Y,b.defaultSize.Y),d)f=math.floor(math.
min(f,e/(b.minAspectRatio::number)))e=math.floor(math.min(e,f*b.maxAspectRatio))return UDim2.fromOffset(e,f)end function
af.fit(b:Vector2?,c:ae.Mode?):UDim2 local d=af.profile(c)if not b or b.X<ag or b.Y<ag then return UDim2.fromOffset(d.
defaultSize.X,d.defaultSize.Y)end local e,f=math.min(b.X*d.maxOccupancyX,b.X-d.marginFloorX),ai(d,b.Y)if d.
minAspectRatio then return al(d,e,f)end return ak(d,e,f)end return af end)()end},{{1,2,{'Rayfield'},{{42,1,{'utility'},{
{44,2,{'assetResolver'}},{72,2,{'pointer'}},{60,2,{'lockable'}},{52,2,{'functions'}},{68,2,{'persistenceConfig'}},{76,2,
{'sia'}},{47,2,{'enums'}},{78,2,{'valueEvents'}},{77,2,{'textMetrics'}},{55,2,{'image'}},{61,2,{'log'}},{46,2,{
'constants'}},{45,2,{'colors'}},{43,2,{'HapticEngine'}},{73,2,{'pointerDrag'}},{51,2,{'fontManager'}},{70,2,{
'persistenceSettings'}},{63,2,{'network'}},{64,2,{'odometer'}},{80,2,{'windowSizing'}},{62,2,{'moveable'}},{79,2,{
'variables'}},{65,2,{'ordering'}},{75,2,{'services'}},{74,2,{'runtime'}},{71,2,{'persistenceWrite'}},{57,2,{'layouts'}},
{59,2,{'locale'}},{48,2,{'filesystem'}},{66,2,{'path'}},{54,2,{'iconCatalog'}},{69,2,{'persistencePaths'}},{67,2,{
'persistence'}},{58,2,{'liveWindows'}},{56,2,{'imageCache'}},{50,2,{'flagNames'}},{49,2,{'filesystemManager'}},{53,2,{
'heartbeat'}}}},{2,1,{'components'},{{7,2,{'console'}},{26,2,{'tab'}},{6,2,{'colorpicker'}},{18,2,{'popup'}},{31,2,{
'toast'}},{29,2,{'tag'}},{30,2,{'text'}},{17,2,{'notification'}},{25,2,{'stat'}},{21,2,{'search'}},{27,2,{'tabSection'}}
,{28,2,{'tabSelector'}},{22,2,{'section'}},{15,2,{'input'}},{33,2,{'window'}},{5,2,{'chrome'}},{11,2,{'drag'}},{24,2,{
'slider'}},{14,2,{'group'}},{8,2,{'custom'}},{32,2,{'toggle'}},{16,2,{'keybind'}},{19,2,{'progress'}},{20,2,{
'scriptSearch'}},{23,2,{'sidebar'}},{10,2,{'divider'}},{9,2,{'descriptor'}},{4,2,{'button'}},{12,2,{'dropdown'}},{13,2,{
'element'}},{3,2,{'action'}}}},{34,1,{'themes'},{{38,2,{'ember'}},{40,2,{'rose'}},{39,2,{'frost'}},{37,2,{'default'}},{
35,2,{'amethyst'}},{36,2,{'cobalt'}}}},{41,2,{'types'}}}}},'0.4.1','Rayfield',string,task,setmetatable,error,next,table,
unpack,coroutine,script,type,require,pcall,xpcall,tostring,tonumber,_VERSION local k,l,m,n,o,p,q=aj.insert,aj.remove,aj.
freeze or function(k)return k end,al.wrap,ae.sub,ae.match,ae.gmatch if i and o(i,1,4)=='Lune'then local r,s=e(d,
'@lune/task')if r and s then af=s end end local r=af and af.defer local s,t,u,v,w,x,y,z,A=r or function(s,...)n(s)(...)
end,{[1]='Folder',[2]='ModuleScript',[3]='Script',[4]='LocalScript',[5]='StringValue'},{},{},{},{},{},{},{}local B,C={
GetFullName={{},function(B)local C,D=B.Name,B.Parent while D do C=D.Name..'.'..C D=D.Parent end return C end},
GetChildren={{},function(B)local C={}for D in ai,A[B]do k(C,D)end return C end},GetDescendants={{},function(B)local C={}
for D in ai,A[B]do k(C,D)for E,F in ai,D:GetDescendants()do k(C,F)end end return C end},FindFirstChild={{'string',
'boolean?'},function(B,C,D)local E=A[B]for F in ai,E do if F.Name==C then return F end end if D then for F in ai,E do
return F:FindFirstChild(C,true)end end end},FindFirstAncestor={{'string'},function(B,C)local D=B.Parent while D do if D.
Name==C then return D end D=D.Parent end end},WaitForChild={{'string','number?'},function(B,C)return B:FindFirstChild(C)
end}},{}for D,E in ai,B do local F,G,H=E[1],E[2],{}for I,J in ai,F do local K,L=p(J,'^([^%?]+)(%??)')H[I]={K,L}end C[D]=
function(I,...)if not A[I]then ah("Expected ':' not '.' calling member function "..D,2)end local J={...}for K,L in ai,H
do local M=J[K]local N,O,P=c(M),L[1],L[2]if M==nil and not P then ah('Argument '..M..' missing or nil',3)end if O~='any'
and N~=O and not(N=='nil'and P)then ah('Argument '..K..' expects type "'..O..'", got "'..N..'"',2)end end return G(I,...
)end end local function D(E,F,G)local H,I=(ag({},{__mode='k'}))local function J(K)ah(K..
' is not a valid (virtual) member of '..E..' "'..F..'"',3)end local function K(L)ah(
'Unable to assign (virtual) property '..L..'. Property is read only',3)end local L,M={},{}M.__metatable=false M.__index=
function(N,O)if O=='ClassName'then return E elseif O=='Name'then return F elseif O=='Parent'then return G elseif E==
'StringValue'and O=='Value'then return I else local P=C[O]if P then return P end end for P in ai,H do if P.Name==O then
return P end end J(O)end M.__newindex=function(N,O,P)if O=='ClassName'then K(O)elseif O=='Name'then F=P elseif O==
'Parent'then if P==L then return end if G~=nil then A[G][L]=nil end G=P if P~=nil then A[P][L]=true end elseif E==
'StringValue'and O=='Value'then I=P else J(O)end end M.__tostring=function()return F end ag(L,M)A[L]=H if G~=nil then A[
G][L]=true end return L end local function E(F,G)local H,I,J,K=F[1],F[2],F[3],F[4]local L=t[I]local M=J and l(J,1)or L
local N=D(L,M,G)u[H]=N if J then for O,P in ai,J do N[O]=P end end if K then for O,P in ai,K do E(P,N)end end return N
end local F=D('Folder','['..ad..']')for G,H in ai,ab do E(H,F)end for G,H in ai,aa do local I=u[G]v[I]=H w[I]=G local J=
I.ClassName if J=='LocalScript'or J=='Script'then k(y,I)end end local function G(H)local I,J=H.ClassName,x[H]if J and I
=='ModuleScript'then return ak(J)end local K=v[H]local function L(M)local N,O,P=nil,e(function()return debug.traceback(
nil,2)end)if O then N=P end return{Message=M,Traceback=N}end local function M(N)local O,P=g(N.Message),H:GetFullName()
local Q,R=p(O,'[^:]+:(%d+): (.+)')local S if not Q or not j then S=P..':*: '..(R or O)else Q=h(Q)local T=w[H]local U=j[T
]local V=Q-U+1 if V<0 then V='?'end S=P..':'..V..': '..R end local T=N.Traceback if T and T~=''then S=S..'\n'..T end
return S end if I=='LocalScript'or I=='Script'then local N,O=f(K,L)if not N then ah(M(O),0)end else local N={f(K,L)}
local O=l(N,1)if not O then local P=l(N,1)ah(M(P),0)end x[H]=N return ak(N)end end function a(H)local I=u[H]
local function J(K,...)local L={e(K,...)}local M=l(L,1)if not M then ah(L[1],3)end return ak(L)end local K=m(ag({},{
__index=z,__newindex=function(K,L,M)z[L]=M end,__len=function()return#z end,__iter=function()return ai,z end}))local L,M
=m{version=ac,envname=ad,shared=K,script=b,require=d},I local function N(O,...)local P,Q,R=c(O),
'Attempted to call require with a non-ModuleScript','Attempted to call require with self'if P=='table'and A[O]then if O.
ClassName~='ModuleScript'then ah(Q,2)elseif O==I then ah(R,2)end return G(O)elseif P=='string'and o(O,1,1)~='@'then if#O
==0 then ah('Attempted to call require with empty string',2)end local S=I if o(O,1,1)=='/'then S=F elseif o(O,1,2)=='./'
then O=o(O,3)end local T for U in q(O,'([^/]*)/?')do local V=U if U=='..'then V='Parent'end if V~=''then local W=S:
FindFirstChild(V)if not W then local X=S.Parent if X then W=X:FindFirstChild(V)end end if W then S=W elseif U~=T and U~=
'init'and U~='init.server'and U~='init.client'then ah('Virtual script path "'..O..'" not found',2)end end T=U end if S.
ClassName~='ModuleScript'then ah(Q,2)elseif S==I then ah(R,2)end return G(S)end return J(d,O,...)end return L,M,N end
for H,I in ai,y do s(G,I)end return G(F:GetChildren()[1])
end)()

local Window = Rayfield:CreateWindow({
    name = "Tower of Hell Toolkit",
    subtitle = "by 0xKun1",
    sidebarLayout = true,
})
UI.window = Window
Window:Show()

local movementTab = Window:CreateTab({ name = "Movement" })
movementTab:CreateSection({ name = "Speed" })
UI.speedSlider = movementTab:CreateSlider({
    name = "Walk Speed",
    description = "Overrides Humanoid.WalkSpeed while above the default 16.",
    range = { 16, 200 },
    increment = 1,
    value = DEFAULT_SPEED,
    suffix = " studs/s",
    callback = function(value)
        setWalkSpeed(value)
    end,
})
movementTab:CreateSection({ name = "Jump" })
UI.jumpSlider = movementTab:CreateSlider({
    name = "Jump Power",
    description = "Sets Humanoid.JumpPower (default 50).",
    range = { 50, 300 },
    increment = 5,
    value = DEFAULT_JUMP,
    callback = function(value)
        setJumpPower(value)
    end,
})
UI.infiniteJumpToggle = movementTab:CreateToggle({
    name = "Infinite Jump",
    description = "Fires Humanoid ChangeState(Jumping) every 0.06 s while enabled.",
    value = false,
    callback = function(value)
        setInfiniteJump(value)
    end,
})
movementTab:CreateSection({ name = "Reset" })
movementTab:CreateButton({
    name = "Reset Movement",
    description = "Restore WalkSpeed 16 and JumpPower 50.",
    callback = function()
        setWalkSpeed(DEFAULT_SPEED)
        setJumpPower(DEFAULT_JUMP)
        setInfiniteJump(false)
        pcall(function() UI.speedSlider:Set(DEFAULT_SPEED, true) end)
        pcall(function() UI.jumpSlider:Set(DEFAULT_JUMP, true) end)
        pcall(function() UI.infiniteJumpToggle:Set(false, true) end)
        Window:Notify({ title = "Movement", content = "Reset to default movement" })
    end,
})

local protectionTab = Window:CreateTab({ name = "Protection" })
protectionTab:CreateSection({ name = "Anticheat bypass" })
UI.guardText = protectionTab:CreateText({
    name = "Anticheat status",
    text = guardStatusText(),
})
protectionTab:CreateText({
    name = "How it works",
    text = "Hooks the LocalScript kick closure used by Remotes.Moderation.kickUser and blocks Player:Kick namecalls from game scripts. Client-side only - a kick issued by the server directly cannot be undone. Installed automatically on load.",
})
protectionTab:CreateButton({
    name = "Reinstall Bypass",
    description = "Re-applies the kick closure hook and the Kick namecall block.",
    callback = function()
        local ok = installGuard()
        refreshGuardStatus()
        Window:Notify({ title = "Anticheat bypass", content = ok and "Active" or "Partially installed - check console" })
    end,
})
protectionTab:CreateSection({ name = "Kill bricks" })
UI.killbrickToggle = protectionTab:CreateToggle({
    name = "KillBrick Immunity",
    description = "Creates a local workspace.KillbrickFlag folder so KillBrick tagged parts cannot set Humanoid.Health to 0.",
    value = true,
    callback = function(value)
        setKillbrickImmunity(value)
        Window:Notify({ title = "KillBrick Immunity", content = value and "Enabled" or "Disabled" })
    end,
})

local startFinishRun
local updateAutofarmStatus, startAutofarm, stopAutofarm
local teleportTab = Window:CreateTab({ name = "Teleport" })
teleportTab:CreateSection({ name = "Sections" })
sectionLabels, sectionIndexByLabel = buildSectionOptions()
selectedSectionLabel = sectionLabels[1]
UI.sectionDropdown = teleportTab:CreateDropdown({
    name = "Section",
    description = "Read live from workspace.tower.sections and refreshed when the tower changes.",
    options = sectionLabels,
    value = sectionLabels[1],
    callback = function(value)
        local label = type(value) == "table" and value[1] or value
        if type(label) == "string" and sectionIndexByLabel[label] then
            selectedSectionLabel = label
            selectedSectionIndex = sectionIndexByLabel[label]
        end
    end,
})
teleportTab:CreateButton({
    name = "Teleport to Selected Section",
    description = "Teleports to the lowest safe platform of the chosen section; Finish runs the full ordered finish flow.",
    callback = function()
        local index = selectedSectionIndex
        local label = selectedSectionLabel
        if not index then
            Window:Notify({ title = "Teleport", content = "Select a section first" })
            return
        end
        if isFinishIndex(index) then
            startFinishRun()
            return
        end
        local ok, message = teleportToIndex(index)
        Window:Notify({ title = "Teleport", content = ok and ("Teleported to " .. tostring(label or index)) or tostring(message) })
    end,
})
teleportTab:CreateButton({
    name = "Run to Finish (Full Coins)",
    description = "Steps the remaining sections in order, confirms highestSection, enters Finish from outside and confirms playerWonEvent. Coins are credited when the round ends.",
    callback = function()
        startFinishRun()
    end,
})
teleportTab:CreateButton({
    name = "Teleport to Lobby Spawn",
    description = "Returns to the lobby SpawnLocation.",
    callback = function()
        local ok, message = teleportToIndex(1)
        Window:Notify({ title = "Teleport", content = ok and "Teleported to lobby spawn" or tostring(message) })
    end,
})
teleportTab:CreateButton({
    name = "Refresh Section List",
    description = "Re-reads workspace.tower.sections and rebuilds the dropdown options.",
    callback = function()
        refreshSectionOptions(true)
    end,
})
UI.towerText = teleportTab:CreateText({ name = "Current tower", text = "Current tower: ..." })
UI.progressText = teleportTab:CreateText({ name = "Server progress", text = "Server progress: ..." })
UI.finishStatus = teleportTab:CreateText({ name = "Finish run", text = "Finish run: idle" })
refreshSectionOptions(false)

local autofarmTab = Window:CreateTab({ name = "Autofarm" })
autofarmTab:CreateSection({ name = "Coin autofarm (no Finish)" })
autofarmTab:CreateText({
    name = "How it works",
    text = "Climbs sections 2 to the finish section in order and stops on the finish section safe platform without touching the Finish zone. Waits for the round to end so the server pays the highestSection coin reward, then optionally hops to another public server of this place and resumes. Finish win and chat announcement are never triggered.",
})
UI.autofarmHopToggle = autofarmTab:CreateToggle({
    name = "Auto Server Hop",
    description = "After a round-end coin payout, teleport to another public server of this place and resume Autofarm.",
    value = true,
    callback = function(value)
        state.autofarm.autoHop = value and true or false
        if updateAutofarmStatus then updateAutofarmStatus() end
    end,
})
autofarmTab:CreateButton({
    name = "Start Autofarm",
    description = "Runs coin-only rounds until stopped. Does not enter the Finish zone.",
    callback = function()
        if startAutofarm then startAutofarm() end
    end,
})
autofarmTab:CreateButton({
    name = "Stop Autofarm",
    description = "Stops the Autofarm loop at the next check.",
    callback = function()
        if stopAutofarm then stopAutofarm("stopped") end
    end,
})
UI.autofarmStatus = autofarmTab:CreateText({ name = "Autofarm status", text = "Autofarm: idle" })
UI.autofarmDetail = autofarmTab:CreateText({ name = "Autofarm detail", text = "Autofarm detail: waiting" })

local function updateProgressText()
    if not UI.progressText then return end
    local dataFolder = getPlayerData()
    local hsValue = dataFolder and dataFolder:FindFirstChild("highestSection")
    local coinsValue = dataFolder and dataFolder:FindFirstChild("coins")
    local banValue = dataFolder and dataFolder:FindFirstChild("localban")
    local finishIndex = getFinishIndex()
    local text = string.format(
        "Server progress: highestSection %s / %s | coins %s | localban %s",
        tostring(hsValue and hsValue.Value or "?"),
        tostring(finishIndex or "?"),
        tostring(coinsValue and coinsValue.Value or "?"),
        tostring(banValue and banValue.Value or "?")
    )
    pcall(function() UI.progressText:Set(text) end)
end

local function setFinishStatus(text)
    if UI.finishStatus then
        pcall(function() UI.finishStatus:Set(text) end)
    end
end

startFinishRun = function()
    if state.finishing then
        Window:Notify({ title = "Finish", content = "A finish run is already in progress" })
        return false
    end
    task.spawn(function()
        local ok, message = runToFinish(function(stageText)
            setFinishStatus("Finish run: " .. tostring(stageText))
        end)
        local finalText = ok and tostring(message) or ("stopped - " .. tostring(message))
        setFinishStatus("Finish run: " .. finalText)
        updateProgressText()
        Window:Notify({ title = "Finish", content = finalText })
    end)
    return true
end

local function getGameNumber(name)
    local gameValues = ReplicatedStorage:FindFirstChild("GameValues")
    if not gameValues then return nil end
    local value = gameValues:FindFirstChild(name)
    if value and value:IsA("ValueBase") then
        return tonumber(value.Value)
    end
    return tonumber(gameValues:GetAttribute(name))
end

local function getPlayerStat(name)
    local dataFolder = getPlayerData()
    local value = dataFolder and dataFolder:FindFirstChild(name)
    if value and value:IsA("ValueBase") then
        return tonumber(value.Value)
    end
    return nil
end

local function getCoins()
    return getPlayerStat("coins")
end

local function getHighestSection()
    return getPlayerStat("highestSection")
end

local function autofarmStopped()
    return not state.alive or not state.autofarm.enabled
end

local function setAutofarmPhase(phase, message)
    local af = state.autofarm
    af.phase = phase
    af.message = message or phase
    updateAutofarmStatus()
end

updateAutofarmStatus = function()
    local af = state.autofarm
    local statusText = string.format(
        "Autofarm: %s - %s | rounds %d | earned %d coins | hops %d",
        tostring(af.phase or "idle"),
        tostring(af.message or "idle"),
        af.roundsCompleted or 0,
        af.coinsEarned or 0,
        af.hops or 0
    )
    local hs = getHighestSection()
    local coins = getCoins()
    local finishIndex = getFinishIndex()
    local roundTimeout = getGameNumber("roundTimeout")
    local roundTime = getGameNumber("roundTime")
    local remaining = nil
    if roundTimeout and roundTime then
        remaining = math.max(0, roundTimeout - roundTime)
    end
    local detailText = string.format(
        "Autofarm detail: highestSection %s / %s | coins %s | round left %s | last payout +%s",
        hs and string.format("%d", math.floor(hs)) or "?",
        tostring(finishIndex or "?"),
        coins and string.format("%d", math.floor(coins)) or "?",
        remaining and string.format("%.0fs", remaining) or "?",
        tostring(af.lastPayout or 0)
    )
    if UI.autofarmStatus then pcall(function() UI.autofarmStatus:Set(statusText) end) end
    if UI.autofarmDetail then pcall(function() UI.autofarmDetail:Set(detailText) end) end
end

stopAutofarm = function(reason)
    local af = state.autofarm
    local wasRunning = af.running or af.enabled
    af.enabled = false
    af.hopping = false
    if af.running then
        af.phase = "stopped"
        af.message = tostring(reason or "stopped")
    else
        af.phase = "idle"
        af.message = "idle"
    end
    updateAutofarmStatus()
    if wasRunning then
        Window:Notify({ title = "Autofarm", content = "Stopping..." })
    end
    return true
end

local function waitForAutofarmReady(timeout)
    local deadline = os.clock() + (timeout or AUTOFARM_READY_TIMEOUT)
    local settledChar, settledAt = nil, nil
    while os.clock() < deadline do
        if autofarmStopped() then return false, "stopped" end
        local tower = getTower()
        local finishIndex = getFinishIndex()
        local createdAt = getTowerCreatedAt()
        local coins = getCoins()
        local hs = getHighestSection()
        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if tower and finishIndex and finishIndex >= 2 and createdAt ~= nil
            and coins ~= nil and hs ~= nil and char and hum and hum.Health > 0 and root and root.Parent then
            if settledChar ~= char then
                settledChar = char
                settledAt = os.clock()
                setAutofarmPhase("waiting_character", "waiting for character to stabilize")
            elseif os.clock() - settledAt >= AUTOFARM_SETTLE_TIME then
                return true
            end
        else
            settledChar, settledAt = nil, nil
        end
        task.wait(AUTOFARM_POLL_INTERVAL)
    end
    return false, "character or tower data not ready"
end

local function waitForAutofarmRoundEnd(runCreatedAt)
    local roundTimeout = getGameNumber("roundTimeout") or AUTOFARM_DEFAULT_ROUND_TIMEOUT
    local roundTime = getGameNumber("roundTime") or 0
    local remaining = math.max(0, roundTimeout - roundTime)
    local deadline = os.clock() + remaining + AUTOFARM_ROUND_GRACE
    while os.clock() < deadline do
        if autofarmStopped() then return false, "stopped" end
        local current = getTowerCreatedAt()
        if current ~= nil and current ~= runCreatedAt then
            return true, current
        end
        if getCoins() == nil then return false, "player data lost" end
        task.wait(AUTOFARM_POLL_INTERVAL)
    end
    return false, "round end timeout"
end

local function waitForAutofarmPayout(coinsBefore)
    if coinsBefore == nil then return false, "coins value missing", nil end
    local deadline = os.clock() + AUTOFARM_PAYOUT_WAIT
    while os.clock() < deadline do
        local coins = getCoins()
        if coins and coins > coinsBefore then
            return true, coins - coinsBefore, coins
        end
        if autofarmStopped() then return false, "stopped", coins end
        task.wait(AUTOFARM_POLL_INTERVAL)
    end
    return false, "payout not confirmed", getCoins()
end

local function fetchAutofarmServers()
    local url = string.format(
        "https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100&excludeFullGames=true",
        game.PlaceId
    )
    local httpFn = request or http_request
    if type(httpFn) ~= "function" then
        return nil, "HTTP request API unavailable"
    end
    local ok, result = pcall(httpFn, { Url = url, Method = "GET" })
    if not ok then return nil, "request failed: " .. tostring(result) end
    if type(result) == "string" then return nil, "request error: " .. result end
    if type(result) ~= "table" then return nil, "request returned no response" end
    local status = tonumber(result.StatusCode)
    if result.Success == false or (status and (status < 200 or status >= 300)) then
        return nil, "server list HTTP " .. tostring(result.StatusCode or result.StatusMessage or "error")
    end
    local body = result.Body
    if type(body) ~= "string" or body == "" then return nil, "empty server list response" end
    local decodeOk, decoded = pcall(function()
        return HttpService:JSONDecode(body)
    end)
    if not decodeOk or type(decoded) ~= "table" then return nil, "invalid server list JSON" end
    local list = decoded.data
    if type(list) ~= "table" then return nil, "server list missing data" end
    return list
end

local function pickAutofarmServer(servers, currentJobId)
    local best = nil
    for _, entry in ipairs(servers) do
        if type(entry) == "table" and type(entry.id) == "string" and entry.id ~= "" and entry.id ~= currentJobId then
            local playing = tonumber(entry.playing) or 0
            local maxPlayers = tonumber(entry.maxPlayers) or 0
            local fps = tonumber(entry.fps) or 0
            if maxPlayers <= 0 or playing < maxPlayers then
                if not best
                    or playing < best.playing
                    or (playing == best.playing and fps > best.fps) then
                    best = { id = entry.id, playing = playing, maxPlayers = maxPlayers, fps = fps }
                end
            end
        end
    end
    return best
end

local function buildAutofarmBootstrap()
    return table.concat({
        "local toolkit = nil",
        "for attempt = 1, 3 do",
        "    local ok = pcall(function()",
        string.format('        loadstring(game:HttpGet("%s"))()', AUTOFARM_BOOTSTRAP_URL),
        "    end)",
        "    if ok and getgenv().__TowerOfHellToolkit then toolkit = getgenv().__TowerOfHellToolkit break end",
        "    task.wait(2)",
        "end",
        "if not toolkit then return end",
        "task.wait(4)",
        "toolkit = getgenv().__TowerOfHellToolkit",
        "if toolkit and toolkit.StartAutofarm then toolkit.StartAutofarm() end",
    }, "\n")
end

local function hopToAutofarmServer()
    local servers, err = fetchAutofarmServers()
    if not servers then return false, err end
    local target = pickAutofarmServer(servers, game.JobId)
    if not target then return false, "no other public server found" end
    local queued, queueErr = pcall(queue_on_teleport, buildAutofarmBootstrap())
    if not queued then return false, "queue_on_teleport failed: " .. tostring(queueErr) end
    local teleportOk, teleportErr = pcall(function()
        TeleportService:TeleportToPlaceInstance(game.PlaceId, target.id, LocalPlayer)
    end)
    if not teleportOk then return false, "teleport failed: " .. tostring(teleportErr) end
    return true, target
end

local function runAutofarmLoop()
    local af = state.autofarm
    local failures = 0
    local function fail(message, resetFailures)
        if resetFailures then
            failures = 0
        else
            failures = failures + 1
        end
        local text = tostring(message)
        warnLog("autofarm: " .. text)
        if failures >= AUTOFARM_MAX_FAILURES then
            af.enabled = false
            af.running = false
            af.hopping = false
            af.phase = "error"
            af.message = text
            af.lastError = text
            updateAutofarmStatus()
            Window:Notify({ title = "Autofarm", content = "Stopped after errors: " .. text })
            return false
        end
        af.phase = "retrying"
        af.message = string.format("%s (retry %d/%d)", text, failures, AUTOFARM_MAX_FAILURES)
        updateAutofarmStatus()
        task.wait(AUTOFARM_RETRY_DELAY)
        return true
    end
    while state.alive and af.enabled do
        af.hopping = false
        local ready, readyErr = waitForAutofarmReady(AUTOFARM_READY_TIMEOUT)
        if not ready then
            if autofarmStopped() then break end
            if not fail(readyErr) then return end
        else
            local runCreatedAt = getTowerCreatedAt()
            local finishIndex = getFinishIndex()
            local coinsBefore = getCoins()
            if not runCreatedAt or not finishIndex or finishIndex < 2 or coinsBefore == nil then
                if not fail("tower state incomplete") then return end
            else
                setAutofarmPhase("climbing", string.format("climbing sections 2..%d", finishIndex))
                local charBefore = LocalPlayer.Character
                local climbOk, climbA, climbB = climbToFinishSection(function(stageText)
                    if af.enabled then
                        af.phase = "climbing"
                        af.message = tostring(stageText)
                        updateAutofarmStatus()
                    end
                end, autofarmStopped, AUTOFARM_STEP_DELAY)
                if not climbOk then
                    if autofarmStopped() then break end
                    local climbErr = tostring(climbA or "climb failed")
                    if climbErr == "stopped" then break end
                    if LocalPlayer.Character ~= charBefore or string.find(climbErr, "character", 1, true) then
                        failures = 0
                        setAutofarmPhase("waiting_character", "character changed during climb - waiting for stable character")
                        task.wait(0.5)
                    elseif string.find(climbErr, "round changed", 1, true) then
                        failures = 0
                        setAutofarmPhase("waiting_round", "round changed - waiting for next round")
                        task.wait(0.5)
                    elseif not fail(climbErr) then
                        return
                    end
                elseif getTowerCreatedAt() ~= climbA then
                    failures = 0
                    setAutofarmPhase("waiting_round", "round changed after climb - waiting for next round")
                    task.wait(0.5)
                else
                    local reachedIndex = tonumber(climbB) or finishIndex
                    local hs = getHighestSection()
                    if hs == nil or hs < reachedIndex then
                        if not fail("highestSection not confirmed at " .. tostring(reachedIndex)) then return end
                    else
                        coinsBefore = getCoins()
                        setAutofarmPhase("waiting_round", string.format("highestSection %d/%d confirmed - waiting for round end", reachedIndex, finishIndex))
                        local roundEnded, roundInfo = waitForAutofarmRoundEnd(climbA)
                        if not roundEnded then
                            if autofarmStopped() then break end
                            if not fail(roundInfo) then return end
                        else
                            local paid, payoutOrErr, coinsAfter = waitForAutofarmPayout(coinsBefore)
                            if not paid then
                                if autofarmStopped() then break end
                                if not fail(payoutOrErr) then return end
                            else
                                local payout = tonumber(payoutOrErr) or 0
                                failures = 0
                                af.roundsCompleted = af.roundsCompleted + 1
                                af.coinsEarned = af.coinsEarned + payout
                                af.lastPayout = payout
                                af.lastError = nil
                                warnLog(string.format("autofarm: round %s ended - payout +%d coins (balance %d)", tostring(climbA), payout, tonumber(coinsAfter) or -1))
                                updateAutofarmStatus()
                                local shouldHop = af.autoHop and af.enabled
                                if shouldHop then
                                    af.hopping = true
                                    setAutofarmPhase("hopping", "payout +" .. tostring(payout) .. " confirmed - choosing another public server")
                                    local hopOk, hopInfo = hopToAutofarmServer()
                                    af.hopping = false
                                    if not hopOk then
                                        if not fail("hop failed: " .. tostring(hopInfo)) then return end
                                    else
                                        local target = hopInfo
                                        af.hops = af.hops + 1
                                        af.lastHopJobId = target.id
                                        setAutofarmPhase("teleporting", string.format("teleporting to %s (%d/%d players)", tostring(target.id), target.playing or 0, target.maxPlayers or 0))
                                        warnLog("autofarm: teleport queued for " .. tostring(target.id))
                                        local teleportDeadline = os.clock() + AUTOFARM_TELEPORT_WAIT
                                        while state.alive and os.clock() < teleportDeadline do
                                            task.wait(AUTOFARM_POLL_INTERVAL)
                                            if game.JobId == target.id then break end
                                        end
                                        if state.alive and game.JobId ~= target.id then
                                            if not fail("teleport did not complete") then return end
                                        end
                                    end
                                else
                                    setAutofarmPhase("next_round", "payout +" .. tostring(payout) .. " confirmed - waiting for next round")
                                    task.wait(0.5)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    af.hopping = false
    af.running = false
    if af.enabled then
        af.enabled = false
    end
    if af.phase ~= "error" then
        af.phase = "stopped"
        af.message = "stopped"
    end
    updateAutofarmStatus()
end

startAutofarm = function()
    local af = state.autofarm
    if not state.alive then return false end
    if state.finishing then
        Window:Notify({ title = "Autofarm", content = "Finish run is active - stop it first" })
        return false
    end
    if af.running or af.enabled then
        Window:Notify({ title = "Autofarm", content = "Autofarm is already running" })
        return false
    end
    af.enabled = true
    af.running = true
    af.hopping = false
    af.lastError = nil
    af.phase = "starting"
    af.message = "starting"
    updateAutofarmStatus()
    af.thread = task.spawn(function()
        local ok, err = pcall(runAutofarmLoop)
        if not ok then
            af.enabled = false
            af.running = false
            af.hopping = false
            af.phase = "error"
            af.message = "script error: " .. tostring(err)
            af.lastError = af.message
            warnLog("autofarm error: " .. tostring(err))
            updateAutofarmStatus()
            Window:Notify({ title = "Autofarm", content = "Stopped after script error - check console" })
        end
    end)
    updateAutofarmStatus()
    Window:Notify({ title = "Autofarm", content = af.autoHop and "Started (auto server hop on)" or "Started (auto server hop off)" })
    return true
end

updateProgressText()
updateAutofarmStatus()
local lastTowerSignature = computeTowerSignature()

local lastTowerCheck = 0
local lastAutofarmStatus = 0
local lastInfiniteJump = 0
local function onHeartbeat()
    if not state.alive then return end
    applyMovement()
    local now = os.clock()
    if state.infiniteJump and now - lastInfiniteJump >= INFINITE_JUMP_INTERVAL then
        local hum = getHumanoid()
        if hum and hum.Health > 0 then
            lastInfiniteJump = now
            pcall(function()
                hum:ChangeState(Enum.HumanoidStateType.Jumping)
            end)
        end
    end
    if now - lastTowerCheck >= 1.5 then
        lastTowerCheck = now
        local signature = computeTowerSignature()
        if signature ~= lastTowerSignature then
            lastTowerSignature = signature
            refreshSectionOptions(false)
        end
        updateProgressText()
    end
    if now - lastAutofarmStatus >= AUTOFARM_UI_INTERVAL then
        lastAutofarmStatus = now
        updateAutofarmStatus()
    end
end
connections[#connections + 1] = RunService.Heartbeat:Connect(onHeartbeat)
connections[#connections + 1] = LocalPlayer.CharacterAdded:Connect(function()
    task.defer(function()
        applyMovement()
        local wasHooked = Guard.kickClosureHooked
        installGuard()
        if Guard.kickClosureHooked ~= wasHooked then
            refreshGuardStatus()
        end
    end)
end)

local function cleanup()
    if not state.alive then return end
    state.alive = false
    state.finishing = false
    state.finishWinCreatedAt = nil
    state.autofarm.enabled = false
    state.autofarm.running = false
    state.autofarm.hopping = false
    state.autofarm.phase = "stopped"
    state.autofarm.message = "unloaded"
    for _, conn in ipairs(connections) do
        pcall(function() conn:Disconnect() end)
    end
    table.clear(connections)
    if Guard.kickClosureHooked and Guard.originalKick then
        pcall(restorefunction, Guard.originalKick)
    end
    Guard.kickClosureHooked = false
    Guard.hookedKickFn = nil
    Guard.originalKick = nil
    if Guard.namecallBlocked and Guard.namecallMetatable then
        pcall(function()
            setreadonly(Guard.namecallMetatable, false)
            if Guard.namecallMetatable.__namecall == Guard.wrappedNamecall then
                Guard.namecallMetatable.__namecall = Guard.originalNamecall
            end
            setreadonly(Guard.namecallMetatable, true)
        end)
    end
    Guard.namecallBlocked = false
    Guard.namecallMetatable = nil
    Guard.originalNamecall = nil
    Guard.wrappedNamecall = nil
    local hum = getHumanoid()
    if hum then
        pcall(function()
            local gameValues = ReplicatedStorage:FindFirstChild("GameValues")
            local globalSpeed = gameValues and gameValues:FindFirstChild("globalSpeed")
            hum.WalkSpeed = globalSpeed and globalSpeed.Value or DEFAULT_SPEED
            hum.JumpPower = DEFAULT_JUMP
        end)
    end
    if killbrickFlag then
        pcall(function() killbrickFlag:Destroy() end)
        killbrickFlag = nil
    end
    if UI.window then
        pcall(function() UI.window:Unload() end)
    end
    if env.__TowerOfHellToolkit and env.__TowerOfHellToolkit.Cleanup == cleanup then
        env.__TowerOfHellToolkit = nil
    end
end

env.__TowerOfHellToolkit = {
    Version = "2.2.1",
    Cleanup = cleanup,
    Status = function()
        local hum = getHumanoid()
        local dataFolder = getPlayerData()
        local hsValue = dataFolder and dataFolder:FindFirstChild("highestSection")
        local coinsValue = dataFolder and dataFolder:FindFirstChild("coins")
        local banValue = dataFolder and dataFolder:FindFirstChild("localban")
        return {
            kickClosureHooked = Guard.kickClosureHooked,
            namecallBlocked = Guard.namecallBlocked,
            walkSpeed = hum and hum.WalkSpeed or nil,
            jumpPower = hum and hum.JumpPower or nil,
            infiniteJump = state.infiniteJump,
            killbrickImmunity = state.killbrickImmunity,
            killbrickFlagCreated = killbrickFlag ~= nil,
            speedSetting = state.walkSpeed,
            jumpSetting = state.jumpPower,
            selectedSectionIndex = selectedSectionIndex,
            finishIndex = getFinishIndex(),
            finishing = state.finishing,
            finishWinRound = state.finishWinCreatedAt,
            highestSection = hsValue and hsValue.Value or nil,
            coins = coinsValue and coinsValue.Value or nil,
            localban = banValue and banValue.Value or nil,
            autofarm = {
                enabled = state.autofarm.enabled,
                running = state.autofarm.running,
                autoHop = state.autofarm.autoHop,
                phase = state.autofarm.phase,
                message = state.autofarm.message,
                roundsCompleted = state.autofarm.roundsCompleted,
                coinsEarned = state.autofarm.coinsEarned,
                lastPayout = state.autofarm.lastPayout,
                hops = state.autofarm.hops,
                lastHopJobId = state.autofarm.lastHopJobId,
                lastError = state.autofarm.lastError,
            },
        }
    end,
    SetWalkSpeed = setWalkSpeed,
    SetJumpPower = setJumpPower,
    SetInfiniteJump = setInfiniteJump,
    SetKillbrickImmunity = setKillbrickImmunity,
    StartAutofarm = startAutofarm,
    StopAutofarm = stopAutofarm,
    TeleportToIndex = teleportToIndex,
    TeleportToFinish = runToFinish,
    EnterFinishZone = enterFinishZone,
    TeleportToSpawn = function() return teleportToIndex(1) end,
    FindSectionSpot = function(name)
        local sections = getSections()
        local section = sections and sections:FindFirstChild(name)
        if not section then return nil end
        return findSectionSpot(section)
    end,
    FindFinishSpot = findFinishSpot,
    RefreshSections = function() refreshSectionOptions(false) end,
    State = state,
    Guard = Guard,
}

warnLog("loaded - " .. guardStatusText())
Window:Notify({ title = "Tower of Hell Toolkit", content = "Loaded - kick guard active (client-side)" })
