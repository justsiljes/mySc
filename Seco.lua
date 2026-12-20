--!strict
--[[
	AimAssist (single-file LocalScript)
	Paste into: StarterPlayer > StarterPlayerScripts > LocalScript
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")

type AimAssistSettings = {
	ToggleKey: Enum.KeyCode,
	StartToggledOn: boolean,
	ConeFullAngleDeg: number,
	MaxRange: number,
	ScanInterval: number,
	AngleWeight: number,
	DistanceWeight: number,
	StickyMultiplier: number,
	RequireOnScreen: boolean,
	CoverGraceTime: number,
	HeadOffsetY: number,
	CheckMuzzlePath: boolean,
	MuzzleNames: { string },
	TeamCheck: boolean,
	TargetTag: string,
	AimPartNames: { string },
	RequireAimHold: boolean,
	AimHoldInputs: { EnumItem },
	MaxFrameDt: number,
}

type ConfigTable = {
	Features: { [string]: boolean },
	AimAssist: AimAssistSettings,
}

local Config: ConfigTable = {
	Features = {
		AimAssist = true,
	},

	AimAssist = {
		ToggleKey = Enum.KeyCode.K,
		StartToggledOn = true,
		ConeFullAngleDeg = 150,
		MaxRange = 800,
		ScanInterval = 1 / 60,
		AngleWeight = 0.72,
		DistanceWeight = 0.28,
		StickyMultiplier = 0.65,
		RequireOnScreen = false,
		CoverGraceTime = 0.55,
		HeadOffsetY = 0.35,
		CheckMuzzlePath = true,
		MuzzleNames = { "Muzzle", "Barrel", "FirePoint", "GunMuzzle", "Tip", "Handle" },
		TeamCheck = false,
		TargetTag = "AimAssistTarget",
		AimPartNames = { "Head" },
		RequireAimHold = false,
		AimHoldInputs = { Enum.UserInputType.MouseButton2, Enum.KeyCode.ButtonL2 },
		MaxFrameDt = 1 / 15,
	},
}

local cfg = Config.AimAssist
local AimAssist = {}
AimAssist.Name = "AimAssist"
AimAssist.Order = 100

local RENDER_STEP_NAME = "AimAssist"

type Target = { Model: Model, Part: BasePart }

local localPlayer = Players.LocalPlayer
local camera: Camera? = nil
local connections: { RBXScriptConnection } = {}
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = true

local halfCone = math.rad(cfg.ConeFullAngleDeg * 0.5)
local holdInputs: { [EnumItem]: boolean } = {}

local running = false
local currentTarget: Target? = nil
local currentAimPoint: Vector3? = nil
local lastVisibleTime = 0
local scanTimer = 0
local aimHeld = false
local assistToggled = false

local function syncAimPoint(point: Vector3?)
	currentAimPoint = point
	_G.AimAssistAimPoint = point
end

function AimAssist.GetAimPoint(): Vector3?
	return currentAimPoint
end

local function track(conn: RBXScriptConnection)
	table.insert(connections, conn)
end

local function clearTarget()
	currentTarget = nil
	syncAimPoint(nil)
end

local function resetState()
	clearTarget()
	lastVisibleTime = 0
	scanTimer = 0
	aimHeld = false
	assistToggled = cfg.StartToggledOn
end

local function findMuzzlePosition(character: Model?): Vector3?
	if not character then
		return nil
	end
	local tool = character:FindFirstChildOfClass("Tool")
	if not tool then
		return nil
	end
	for _, name in cfg.MuzzleNames do
		local found = tool:FindFirstChild(name, true)
		if found then
			if found:IsA("Attachment") then
				return found.WorldPosition
			elseif found:IsA("BasePart") then
				return found.Position
			end
		end
	end
	return nil
end

local function updateRayFilter()
	local character = localPlayer.Character
	rayParams.FilterDescendantsInstances = if character then { character } else {}
end

local function getAimWorldPosition(part: BasePart): Vector3
	if part.Name == "Head" then
		return part.Position + Vector3.new(0, cfg.HeadOffsetY, 0)
	end
	return part.Position
end

local function rayClearToModel(origin: Vector3, worldPos: Vector3, model: Model): boolean
	local dir = worldPos - origin
	if dir.Magnitude <= 1e-4 then
		return true
	end
	local result = Workspace:Raycast(origin, dir, rayParams)
	return result == nil or result.Instance:IsDescendantOf(model)
end

local function isPartClear(camOrigin: Vector3, muzzleOrigin: Vector3?, worldPos: Vector3, model: Model): (boolean, boolean)
	local camClear = rayClearToModel(camOrigin, worldPos, model)
	if not cfg.CheckMuzzlePath or muzzleOrigin == nil then
		return camClear, camClear
	end
	local muzzleClear = rayClearToModel(muzzleOrigin, worldPos, model)
	return camClear, camClear and muzzleClear
end

local function pickBestAimPart(model: Model, camOrigin: Vector3, muzzleOrigin: Vector3?): (BasePart?, boolean)
	local fallbackPart: BasePart? = nil
	local fallbackAnyClear = false

	for _, name in cfg.AimPartNames do
		local part = model:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			local pos = getAimWorldPosition(part)
			local camClear, bothClear = isPartClear(camOrigin, muzzleOrigin, pos, model)
			if bothClear then
				return part, true
			end
			if camClear and fallbackPart == nil then
				fallbackPart = part
				fallbackAnyClear = true
			elseif fallbackPart == nil then
				fallbackPart = part
			end
		end
	end

	return fallbackPart, fallbackAnyClear
end

local function isAlive(model: Model): boolean
	if not model:IsDescendantOf(Workspace) then
		return false
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	return humanoid == nil or humanoid.Health > 0
end

local function isFeatureActive(): boolean
	if Config.Features.AimAssist == false then
		return false
	end
	if localPlayer:GetAttribute("AimAssistEnabled") == false then
		return false
	end
	if not assistToggled then
		return false
	end
	if not cfg.RequireAimHold then
		return true
	end
	return aimHeld or localPlayer:GetAttribute("AimAssistActive") == true
end

local function gatherCandidateModels(): { Model }
	local models: { Model } = {}
	local seen: { [Model]: boolean } = {}

	local function add(model: Model)
		if not seen[model] and model ~= localPlayer.Character then
			seen[model] = true
			table.insert(models, model)
		end
	end

	for _, player in Players:GetPlayers() do
		if player ~= localPlayer and player.Character then
			if not (cfg.TeamCheck and player.Team ~= nil and player.Team == localPlayer.Team) then
				add(player.Character)
			end
		end
	end
	for _, instance in CollectionService:GetTagged(cfg.TargetTag) do
		if instance:IsA("Model") then
			add(instance)
		end
	end
	return models
end

local function isOnScreen(cam: Camera, position: Vector3): boolean
	local _, onScreen = cam:WorldToViewportPoint(position)
	return onScreen
end

local function scanForTarget(cam: Camera, muzzleOrigin: Vector3?, now: number): Target?
	local camCFrame = cam.CFrame
	local origin = camCFrame.Position
	local look = camCFrame.LookVector

	local best: Target? = nil
	local bestScore = math.huge
	local current = currentTarget

	for _, model in gatherCandidateModels() do
		if isAlive(model) then
			local part, isClear = pickBestAimPart(model, origin, muzzleOrigin)
			if part then
				local aimPos = getAimWorldPosition(part)
				local offset = aimPos - origin
				local distance = offset.Magnitude
				if distance > 1e-3 and distance <= cfg.MaxRange then
					local angle = math.acos(math.clamp(look:Dot(offset / distance), -1, 1))
					local withinGrace = (current ~= nil and current.Model == model)
						and ((now - lastVisibleTime) <= cfg.CoverGraceTime)

					if angle <= halfCone
						and (not cfg.RequireOnScreen or isOnScreen(cam, aimPos))
						and (isClear or withinGrace)
					then
						local score = cfg.AngleWeight * (angle / halfCone) + cfg.DistanceWeight * (distance / cfg.MaxRange)
						if not isClear then
							score += 0.25
						end
						if current and current.Model == model then
							score *= cfg.StickyMultiplier
						end
						if score < bestScore then
							bestScore = score
							best = { Model = model, Part = part }
						end
					end
				end
			end
		end
	end
	return best
end

local function onRender(rawDt: number)
	local cam = camera
	if not running or cam == nil then
		syncAimPoint(nil)
		return
	end

	local dt = if rawDt ~= rawDt or rawDt <= 0 then 0 else math.min(rawDt, cfg.MaxFrameDt)
	if dt <= 0 then
		return
	end

	local now = os.clock()
	local character = localPlayer.Character
	local myHumanoid = character and character:FindFirstChildOfClass("Humanoid")
	if myHumanoid == nil or myHumanoid.Health <= 0 or not isFeatureActive() then
		clearTarget()
		return
	end

	if currentTarget then
		local t = currentTarget
		if not isAlive(t.Model) or t.Part.Parent == nil then
			clearTarget()
		else
			local aimPos = getAimWorldPosition(t.Part)
			local _, isClear = isPartClear(cam.CFrame.Position, findMuzzlePosition(character), aimPos, t.Model)
			if isClear then
				lastVisibleTime = now
			elseif (now - lastVisibleTime) > cfg.CoverGraceTime then
				clearTarget()
			end
		end
	end

	scanTimer += dt
	if currentTarget == nil and scanTimer >= cfg.ScanInterval then
		scanTimer = 0
		local found = scanForTarget(cam, findMuzzlePosition(character), now)
		if found ~= nil then
			currentTarget = found
			lastVisibleTime = now
		end
	end

	local target = currentTarget
	if target == nil then
		syncAimPoint(nil)
		return
	end

	local aimPos = getAimWorldPosition(target.Part)
	syncAimPoint(aimPos)

	cam.CFrame = CFrame.lookAt(cam.CFrame.Position, aimPos)
end

function AimAssist.Init()
	halfCone = math.rad(cfg.ConeFullAngleDeg * 0.5)
	table.clear(holdInputs)
	for _, item in cfg.AimHoldInputs do
		holdInputs[item] = true
	end
end

function AimAssist.Start()
	if running then
		return
	end
	running = true
	resetState()

	camera = Workspace.CurrentCamera
	updateRayFilter()

	RunService:BindToRenderStep(RENDER_STEP_NAME, Enum.RenderPriority.Camera.Value + 1, onRender)

	track(localPlayer.CharacterAdded:Connect(function()
		clearTarget()
		updateRayFilter()
	end))
	track(localPlayer.CharacterRemoving:Connect(clearTarget))

	track(Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		camera = Workspace.CurrentCamera
		clearTarget()
	end))

	track(UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not gameProcessed and input.KeyCode == cfg.ToggleKey then
			assistToggled = not assistToggled
			if assistToggled then
				scanTimer = cfg.ScanInterval
			else
				clearTarget()
			end
			return
		end
		if holdInputs[input.UserInputType] or holdInputs[input.KeyCode] then
			aimHeld = true
		end
	end))
	track(UserInputService.InputEnded:Connect(function(input)
		if holdInputs[input.UserInputType] or holdInputs[input.KeyCode] then
			aimHeld = false
		end
	end))
	track(UserInputService.WindowFocusReleased:Connect(function()
		aimHeld = false
	end))
end

function AimAssist.Stop()
	if not running then
		return
	end
	running = false

	pcall(function()
		RunService:UnbindFromRenderStep(RENDER_STEP_NAME)
	end)
	for _, conn in connections do
		conn:Disconnect()
	end
	table.clear(connections)

	camera = nil
	resetState()
end

AimAssist.Init()
AimAssist.Start()

script.Destroying:Connect(AimAssist.Stop)
