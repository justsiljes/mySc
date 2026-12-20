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

type SmoothingSettings = {
	Responsiveness: number,
	DeadzoneDeg: number,
	SoftZoneDeg: number,
	CurvePower: number,
	EdgeFalloff: number,
	MaxTurnRateDegPerSec: number,
}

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
	InputSuppression: number,
	MouseDeltaFull: number,
	EngageResponsiveness: number,
	MaxFrameDt: number,
	Smoothing: SmoothingSettings,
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
		AimPartNames = { "Head", "UpperTorso", "Torso", "HumanoidRootPart" },
		RequireAimHold = false,
		AimHoldInputs = { Enum.UserInputType.MouseButton2, Enum.KeyCode.ButtonL2 },
		InputSuppression = 0.55,
		MouseDeltaFull = 12,
		EngageResponsiveness = 16,
		MaxFrameDt = 1 / 15,
		Smoothing = {
			Responsiveness = 18,
			DeadzoneDeg = 0.35,
			SoftZoneDeg = 3.0,
			CurvePower = 1.5,
			EdgeFalloff = 0.3,
			MaxTurnRateDegPerSec = 300,
		},
	},
}

local SmoothingModule = {}

type SmoothConfig = {
	Responsiveness: number,
	DeadzoneRad: number,
	SoftZoneRad: number,
	CurvePower: number,
	EdgeFalloff: number,
	MaxTurnRateRad: number,
	MaxDt: number,
}

type PartialSmoothConfig = {
	Responsiveness: number?,
	DeadzoneRad: number?,
	SoftZoneRad: number?,
	CurvePower: number?,
	EdgeFalloff: number?,
	MaxTurnRateRad: number?,
	MaxDt: number?,
}

type Step = {
	Yaw: number,
	Pitch: number,
	Magnitude: number,
}

function SmoothingModule.newConfig(overrides: PartialSmoothConfig?): SmoothConfig
	local o: PartialSmoothConfig = overrides or {}
	return {
		Responsiveness = o.Responsiveness or 18,
		DeadzoneRad = o.DeadzoneRad or math.rad(0.35),
		SoftZoneRad = o.SoftZoneRad or math.rad(3.0),
		CurvePower = o.CurvePower or 1.5,
		EdgeFalloff = o.EdgeFalloff or 0.3,
		MaxTurnRateRad = o.MaxTurnRateRad or math.rad(300),
		MaxDt = o.MaxDt or (1 / 15),
	}
end

function SmoothingModule.clampDt(dt: number, maxDt: number): number
	if dt ~= dt or dt <= 0 then
		return 0
	end
	return math.min(dt, maxDt)
end

function SmoothingModule.damp(responsiveness: number, dt: number): number
	return 1 - math.exp(-math.max(responsiveness, 0) * math.max(dt, 0))
end

function SmoothingModule.ease(t: number, power: number): number
	return math.clamp(t, 0, 1) ^ math.max(power, 1)
end

function SmoothingModule.angularError(cameraCFrame: CFrame, worldPoint: Vector3): (number, number)
	local p = cameraCFrame:PointToObjectSpace(worldPoint)
	local horizontal = math.sqrt(p.X * p.X + p.Z * p.Z)
	if horizontal < 1e-6 and math.abs(p.Y) < 1e-6 then
		return 0, 0
	end
	return math.atan2(-p.X, -p.Z), math.atan2(p.Y, horizontal)
end

function SmoothingModule.computeStep(
	yawError: number,
	pitchError: number,
	dt: number,
	config: SmoothConfig,
	coneHalfAngleRad: number,
	strength: number
): Step
	local d = SmoothingModule.clampDt(dt, config.MaxDt)
	local mag = math.sqrt(yawError * yawError + pitchError * pitchError)

	if d <= 0 or mag ~= mag or mag <= config.DeadzoneRad or strength <= 0 then
		return { Yaw = 0, Pitch = 0, Magnitude = 0 }
	end

	local effective = mag - config.DeadzoneRad
	local ramp = SmoothingModule.ease(effective / math.max(config.SoftZoneRad, 1e-4), config.CurvePower)
	local edge = math.clamp(mag / math.max(coneHalfAngleRad, 1e-4), 0, 1)
	local falloff = 1 - config.EdgeFalloff * edge * edge

	local step = effective
		* SmoothingModule.damp(config.Responsiveness, d)
		* ramp
		* falloff
		* math.clamp(strength, 0, 1)

	step = math.min(step, config.MaxTurnRateRad * d, effective)

	local scale = step / mag
	return { Yaw = yawError * scale, Pitch = pitchError * scale, Magnitude = step }
end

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
local smoothing: SmoothConfig = SmoothingModule.newConfig()
local holdInputs: { [EnumItem]: boolean } = {}

local running = false
local currentTarget: Target? = nil
local currentAimPoint: Vector3? = nil
local lastVisibleTime = 0
local engagement = 0
local scanTimer = 0
local aimHeld = false
local assistToggled = false
local manualInput = 0
local touchActivity = 0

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
	engagement = 0
	syncAimPoint(nil)
end

local function resetState()
	clearTarget()
	lastVisibleTime = 0
	scanTimer = 0
	aimHeld = false
	assistToggled = cfg.StartToggledOn
	manualInput = 0
	touchActivity = 0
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

local function pollManualInput(dt: number): number
	local raw = UserInputService:GetMouseDelta().Magnitude / cfg.MouseDeltaFull

	for _, state in UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1) do
		if state.KeyCode == Enum.KeyCode.Thumbstick2 then
			raw = math.max(raw, state.Position.Magnitude)
		end
	end

	touchActivity *= math.exp(-8 * dt)
	raw = math.max(raw, touchActivity)

	manualInput = math.max(math.clamp(raw, 0, 1), manualInput * math.exp(-12 * dt))
	return manualInput
end

local function applyRotation(cam: Camera, yaw: number, pitch: number)
	local cf = cam.CFrame
	local rotated = CFrame.fromAxisAngle(Vector3.yAxis, yaw) * cf.Rotation
	rotated = CFrame.fromAxisAngle(rotated.RightVector, pitch) * rotated
	cam.CFrame = CFrame.new(cf.Position) * rotated
end

local function onRender(rawDt: number)
	local cam = camera
	if not running or cam == nil then
		syncAimPoint(nil)
		return
	end

	local dt = SmoothingModule.clampDt(rawDt, cfg.MaxFrameDt)
	if dt <= 0 then
		return
	end

	local now = os.clock()
	local input = pollManualInput(dt)

	local character = localPlayer.Character
	local myHumanoid = character and character:FindFirstChildOfClass("Humanoid")
	if myHumanoid == nil or myHumanoid.Health <= 0 or not isFeatureActive() then
		clearTarget()
		return
	end

	local muzzleOrigin = findMuzzlePosition(character)

	if currentTarget then
		local t = currentTarget
		if not isAlive(t.Model) or t.Part.Parent == nil then
			clearTarget()
		else
			local aimPos = getAimWorldPosition(t.Part)
			local _, isClear = isPartClear(cam.CFrame.Position, muzzleOrigin, aimPos, t.Model)
			if isClear then
				lastVisibleTime = now
			elseif (now - lastVisibleTime) > cfg.CoverGraceTime then
				clearTarget()
			end
		end
	end

	scanTimer += dt
	if scanTimer >= cfg.ScanInterval then
		scanTimer = 0
		local found = scanForTarget(cam, muzzleOrigin, now)
		if found == nil then
			clearTarget()
		elseif currentTarget == nil or currentTarget.Model ~= found.Model then
			currentTarget = found
			lastVisibleTime = now
			engagement = 0.25
		end
	end

	local target = currentTarget
	if target == nil then
		syncAimPoint(nil)
		return
	end

	local aimPos = getAimWorldPosition(target.Part)
	syncAimPoint(aimPos)

	engagement += (1 - engagement) * SmoothingModule.damp(cfg.EngageResponsiveness, dt)

	local yawErr, pitchErr = SmoothingModule.angularError(cam.CFrame, aimPos)
	local strength = engagement * (1 - cfg.InputSuppression * input)
	local step = SmoothingModule.computeStep(yawErr, pitchErr, dt, smoothing, halfCone, strength)

	if step.Magnitude > 0 then
		applyRotation(cam, step.Yaw, step.Pitch)
	end
end

function AimAssist.Init()
	halfCone = math.rad(cfg.ConeFullAngleDeg * 0.5)

	smoothing = SmoothingModule.newConfig({
		Responsiveness = cfg.Smoothing.Responsiveness,
		DeadzoneRad = math.rad(cfg.Smoothing.DeadzoneDeg),
		SoftZoneRad = math.rad(cfg.Smoothing.SoftZoneDeg),
		CurvePower = cfg.Smoothing.CurvePower,
		EdgeFalloff = cfg.Smoothing.EdgeFalloff,
		MaxTurnRateRad = math.rad(cfg.Smoothing.MaxTurnRateDegPerSec),
		MaxDt = cfg.MaxFrameDt,
	})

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
	track(UserInputService.InputChanged:Connect(function(input, gameProcessed)
		if input.UserInputType == Enum.UserInputType.Touch and not gameProcessed then
			touchActivity = 1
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
