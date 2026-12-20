--!strict
--[[
	AimAssist (single-file LocalScript)
	Paste into: StarterPlayer > StarterPlayerScripts > LocalScript

	GENERATED FILE: edit the files under src/ and run tools/build.py.
]]

---------------------------------------------------------------------
-- Config
---------------------------------------------------------------------
--[[
	Config
	Central feature flags and settings for all client modules.
	Lives in ReplicatedStorage so every script reads the same values.

	Runtime overrides (per player, no code change needed):
	  Player attribute "Enable_<ModuleName>" (bool) starts/stops that module live,
	  e.g. localPlayer:SetAttribute("Enable_AimAssist", false) from a settings menu.
]]

type SmoothingSettings = {
	Responsiveness: number,       -- 1/seconds. Higher = snappier (typ. 6-14)
	DeadzoneDeg: number,          -- Error below this produces no movement
	SoftZoneDeg: number,          -- Error range above deadzone over which pull ramps in
	CurvePower: number,           -- >= 1. Shapes the ramp-in
	EdgeFalloff: number,          -- 0..1. Weaker pull near the cone edge
	MaxTurnRateDegPerSec: number, -- Hard cap on rotation speed
}

type AimAssistSettings = {
	ToggleKey: Enum.KeyCode,       -- Press to toggle the assist on/off
	StartToggledOn: boolean,       -- Initial toggle state when the module starts
	ConeFullAngleDeg: number,      -- Full selection cone angle
	MaxRange: number,              -- Studs
	ScanInterval: number,          -- Seconds between target re-evaluations
	AngleWeight: number,           -- Score weights (lower score = better)
	DistanceWeight: number,
	StickyMultiplier: number,      -- Current target's score multiplier (hysteresis)
	RequireOnScreen: boolean,      -- Only target what is visible in the viewport
	TeamCheck: boolean,            -- Ignore teammates
	TargetTag: string,             -- CollectionService tag for NPC targets
	AimPartNames: { string },      -- Aim part priority
	RequireAimHold: boolean,       -- true = ALSO require a hold input (or AimAssistActive) while toggled on
	AimHoldInputs: { EnumItem },   -- Inputs counted as "aim held"
	InputSuppression: number,      -- 0..1: how much manual input reduces assist
	MouseDeltaFull: number,        -- Pixels/frame treated as "full" input
	EngageResponsiveness: number,  -- Ramp-in speed after acquiring a target
	MaxFrameDt: number,            -- Largest dt accepted (hitch protection)
	Smoothing: SmoothingSettings,
}

type LoaderSettings = {
	DebugLogging: boolean,
	ModulesFolderName: string,
	ModulesFolderTimeout: number,
}

type ConfigTable = {
	Loader: LoaderSettings,
	Features: { [string]: boolean }, -- keyed by module Name; missing = enabled
	AimAssist: AimAssistSettings,
}

local Config: ConfigTable = {
	Loader = {
		DebugLogging = false,
		ModulesFolderName = "Modules",
		ModulesFolderTimeout = 10,
	},

	Features = {
		AimAssist = true,
	},

	AimAssist = {
		ToggleKey = Enum.KeyCode.K,
		StartToggledOn = false,
		ConeFullAngleDeg = 140,
		MaxRange = 600,
		MaxRange = 601,
		ScanInterval = 1 / 30,
		AngleWeight = 0.65,
		DistanceWeight = 0.35,
		StickyMultiplier = 0.75,
		RequireOnScreen = false,
		TeamCheck = false, -- Free-For-All
		TargetTag = "AimAssistTarget",
		AimPartNames = { "UpperTorso", "Torso", "HumanoidRootPart" },
		RequireAimHold = false,
		AimHoldInputs = { Enum.UserInputType.MouseButton2, Enum.KeyCode.ButtonL2 },
		InputSuppression = 0.85,
		MouseDeltaFull = 12,
		EngageResponsiveness = 8,
		MaxFrameDt = 1 / 15,
		Smoothing = {
			Responsiveness = 9,
			DeadzoneDeg = 0.6,
			SoftZoneDeg = 4,
			CurvePower = 1.6,
			EdgeFalloff = 0.6,
			MaxTurnRateDegPerSec = 110,
		},
	},
}

---------------------------------------------------------------------
-- SmoothingModule
---------------------------------------------------------------------
--[[
	Frame-rate independent angular smoothing for camera aim assist.

	Math assumptions:
	  * Errors are TRUE ANGLES (radians) in camera space, not screen pixels.
	    Screen-space error is distorted by tan(θ) at wide FOV; angular error is not.
	  * Camera looks down its local -Z axis. Positive yaw turns left (about +Y),
	    positive pitch looks up (about the camera's right vector).
	  * Smoothing is exponential: alpha = 1 - exp(-responsiveness * dt),
	    so 1 step at 30 FPS == 2 steps at 60 FPS.
]]

local SmoothingModule = {}

type Config = {
	Responsiveness: number, -- 1/seconds. Higher = snappier (typ. 6–14)
	DeadzoneRad: number,    -- Error below this produces no movement
	SoftZoneRad: number,    -- Error range above deadzone over which pull ramps in
	CurvePower: number,     -- >= 1. Shapes the ramp-in (1 = linear, 2 = quadratic)
	EdgeFalloff: number,    -- 0..1. Reduces pull for targets near the cone edge
	MaxTurnRateRad: number, -- Hard cap in radians/second
	MaxDt: number,          -- Largest dt accepted (hitch protection)
}

type PartialConfig = {
	Responsiveness: number?,
	DeadzoneRad: number?,
	SoftZoneRad: number?,
	CurvePower: number?,
	EdgeFalloff: number?,
	MaxTurnRateRad: number?,
	MaxDt: number?,
}

type Step = {
	Yaw: number,       -- radians to rotate this frame (positive = left)
	Pitch: number,     -- radians to rotate this frame (positive = up)
	Magnitude: number, -- total angular step in radians
}

--- Builds a full Config, using defaults for any omitted field.
function SmoothingModule.newConfig(overrides: PartialConfig?): Config
	local o: PartialConfig = overrides or {}
	return {
		Responsiveness = o.Responsiveness or 9,
		DeadzoneRad = o.DeadzoneRad or math.rad(0.6),
		SoftZoneRad = o.SoftZoneRad or math.rad(4),
		CurvePower = o.CurvePower or 1.6,
		EdgeFalloff = o.EdgeFalloff or 0.6,
		MaxTurnRateRad = o.MaxTurnRateRad or math.rad(110),
		MaxDt = o.MaxDt or (1 / 15),
	}
end

--- Sanitizes dt: returns 0 for NaN/zero/negative, clamps large values.
function SmoothingModule.clampDt(dt: number, maxDt: number): number
	if dt ~= dt or dt <= 0 then
		return 0
	end
	return math.min(dt, maxDt)
end

--- Frame-rate independent smoothing factor in [0, 1).
function SmoothingModule.damp(responsiveness: number, dt: number): number
	return 1 - math.exp(-math.max(responsiveness, 0) * math.max(dt, 0))
end

--- Power ease-in curve. t is clamped to [0, 1].
function SmoothingModule.ease(t: number, power: number): number
	return math.clamp(t, 0, 1) ^ math.max(power, 1)
end

--- Angular error (yaw, pitch in radians) from a camera CFrame to a world point.
--- Uses atan2 on camera-space coordinates, so it stays accurate out to ±90°.
function SmoothingModule.angularError(cameraCFrame: CFrame, worldPoint: Vector3): (number, number)
	local p = cameraCFrame:PointToObjectSpace(worldPoint)
	local horizontal = math.sqrt(p.X * p.X + p.Z * p.Z)
	if horizontal < 1e-6 and math.abs(p.Y) < 1e-6 then
		return 0, 0
	end
	return math.atan2(-p.X, -p.Z), math.atan2(p.Y, horizontal)
end

--- Horizontal NDC position (-1..1 inside the screen) of a yaw angle.
--- Shows why screen-space distances are distorted at wide FOV (tan growth).
function SmoothingModule.horizontalAngleToNdc(angleRad: number, verticalFovRad: number, aspect: number): number
	local a = math.clamp(angleRad, -math.rad(89), math.rad(89))
	return math.tan(a) / (math.tan(verticalFovRad * 0.5) * aspect)
end

--- Screen-space stretch factor at an angle off-axis (rectilinear projection: 1/cos²).
function SmoothingModule.peripheralStretch(angleRad: number): number
	local c = math.cos(math.clamp(angleRad, -math.rad(89), math.rad(89)))
	return 1 / (c * c)
end

--- Computes this frame's smoothed angular step toward a target.
--- @param yawError number          Angular yaw error (rad)
--- @param pitchError number        Angular pitch error (rad)
--- @param dt number                Frame delta time (seconds)
--- @param config Config
--- @param coneHalfAngleRad number  Half-angle of the selection cone (for edge falloff)
--- @param strength number          0..1 external multiplier (engagement ramp, input suppression)
--- @return Step
function SmoothingModule.computeStep(
	yawError: number,
	pitchError: number,
	dt: number,
	config: Config,
	coneHalfAngleRad: number,
	strength: number
): Step
	local d = SmoothingModule.clampDt(dt, config.MaxDt)
	local mag = math.sqrt(yawError * yawError + pitchError * pitchError)

	if d <= 0 or mag ~= mag or mag <= config.DeadzoneRad or strength <= 0 then
		return { Yaw = 0, Pitch = 0, Magnitude = 0 }
	end

	-- Soft deadzone: error is measured beyond the deadzone so there is no pop.
	local effective = mag - config.DeadzoneRad

	-- Gentle ramp-in near the center prevents jitter/hunting around the target.
	local ramp = SmoothingModule.ease(effective / math.max(config.SoftZoneRad, 1e-4), config.CurvePower)

	-- Weaker pull toward targets near the cone edge (peripheral, less intentional).
	local edge = math.clamp(mag / math.max(coneHalfAngleRad, 1e-4), 0, 1)
	local falloff = 1 - config.EdgeFalloff * edge * edge

	local step = effective
		* SmoothingModule.damp(config.Responsiveness, d)
		* ramp
		* falloff
		* math.clamp(strength, 0, 1)

	-- Never overshoot and never exceed the max turn rate.
	step = math.min(step, config.MaxTurnRateRad * d, effective)

	local scale = step / mag
	return { Yaw = yawError * scale, Pitch = pitchError * scale, Magnitude = step }
end

---------------------------------------------------------------------
-- AimAssist
---------------------------------------------------------------------
--[[
	AimAssist (ModuleScript, managed by Loader)
	Client-side aim assist for your own game. Applies small, rate-limited
	rotations to the camera and backs off when the player moves the camera.

	Lifecycle: Init() once -> Start() / Stop() any number of times.
	Stop() disconnects everything and resets state (toggle returns to
	Config.AimAssist.StartToggledOn on the next Start).

	Press Config.AimAssist.ToggleKey (K) to turn the assist on/off.
	Player attributes:
	  AimAssistEnabled (bool, default true)  -- accessibility master switch
	  AimAssistActive  (bool)                -- only used when RequireAimHold = true
	All tunables live in ReplicatedStorage/Config.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")


local cfg = Config.AimAssist

local AimAssist = {}
AimAssist.Name = "AimAssist"
AimAssist.Order = 100

local RENDER_STEP_NAME = "AimAssist"

---------------------------------------------------------------------
-- State
---------------------------------------------------------------------
type Target = { Model: Model, Part: BasePart }

local localPlayer = Players.LocalPlayer
local camera: Camera? = nil
local connections: { RBXScriptConnection } = {}
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = true

-- Derived in Init()
local halfCone = math.rad(cfg.ConeFullAngleDeg * 0.5)
local smoothing: any = nil -- SmoothingModule.Config (modules loaded by Instance are untyped)
local holdInputs: { [EnumItem]: boolean } = {}

-- Runtime state (reset in resetState)
local running = false
local currentTarget: Target? = nil
local engagement = 0 -- 0..1 ramp after acquisition
local scanTimer = 0
local aimHeld = false
local assistToggled = false
local manualInput = 0 -- 0..1 smoothed player camera input
local touchActivity = 0

---------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------
local function track(conn: RBXScriptConnection)
	table.insert(connections, conn)
end

local function clearTarget()
	currentTarget = nil
	engagement = 0
end

local function resetState()
	clearTarget()
	scanTimer = 0
	aimHeld = false
	assistToggled = cfg.StartToggledOn
	manualInput = 0
	touchActivity = 0
end

local function updateRayFilter()
	local character = localPlayer.Character
	rayParams.FilterDescendantsInstances = if character then { character } else {}
end

local function getAimPart(model: Model): BasePart?
	for _, name in cfg.AimPartNames do
		local part = model:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			return part
		end
	end
	return nil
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

local function hasLineOfSight(origin: Vector3, part: BasePart, model: Model): boolean
	local result = Workspace:Raycast(origin, part.Position - origin, rayParams)
	return result == nil or result.Instance:IsDescendantOf(model)
end

local function isOnScreen(cam: Camera, position: Vector3): boolean
	local _, onScreen = cam:WorldToViewportPoint(position)
	return onScreen
end

--- Picks the best target in the cone. Lower score is better.
local function scanForTarget(cam: Camera): Target?
	local camCFrame = cam.CFrame
	local origin = camCFrame.Position
	local look = camCFrame.LookVector

	local best: Target? = nil
	local bestScore = math.huge
	local current = currentTarget -- snapshot so the sticky check can't see a nil mid-scan

	for _, model in gatherCandidateModels() do
		local part = if isAlive(model) then getAimPart(model) else nil
		if part then
			local offset = part.Position - origin
			local distance = offset.Magnitude
			if distance > 1e-3 and distance <= cfg.MaxRange then
				local angle = math.acos(math.clamp(look:Dot(offset / distance), -1, 1))
				if angle <= halfCone
					and (not cfg.RequireOnScreen or isOnScreen(cam, part.Position))
					and hasLineOfSight(origin, part, model)
				then
					local score = cfg.AngleWeight * (angle / halfCone) + cfg.DistanceWeight * (distance / cfg.MaxRange)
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
	return best
end

--- Reads how much the player is currently steering the camera (0..1).
local function pollManualInput(dt: number): number
	local raw = UserInputService:GetMouseDelta().Magnitude / cfg.MouseDeltaFull

	for _, state in UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1) do
		if state.KeyCode == Enum.KeyCode.Thumbstick2 then
			raw = math.max(raw, state.Position.Magnitude)
		end
	end

	touchActivity *= math.exp(-8 * dt)
	raw = math.max(raw, touchActivity)

	manualInput = math.max(math.clamp(raw, 0, 1), manualInput * math.exp(-6 * dt))
	return manualInput
end

--- Rotates the camera in place: yaw about world up (no roll), pitch about its right vector.
local function applyRotation(cam: Camera, yaw: number, pitch: number)
	local cf = cam.CFrame
	local rotated = CFrame.fromAxisAngle(Vector3.yAxis, yaw) * cf.Rotation
	rotated = CFrame.fromAxisAngle(rotated.RightVector, pitch) * rotated
	cam.CFrame = CFrame.new(cf.Position) * rotated
end

---------------------------------------------------------------------
-- Per-frame update (runs right after the default camera scripts)
---------------------------------------------------------------------
local function onRender(rawDt: number)
	local cam = camera
	if not running or cam == nil then
		return
	end

	local dt = SmoothingModule.clampDt(rawDt, cfg.MaxFrameDt)
	if dt <= 0 then
		return
	end

	local input = pollManualInput(dt)

	-- Character state: no assist while dead / respawning.
	local character = localPlayer.Character
	local myHumanoid = character and character:FindFirstChildOfClass("Humanoid")
	if myHumanoid == nil or myHumanoid.Health <= 0 or not isFeatureActive() then
		clearTarget()
		return
	end

	-- Validate current target every frame (cheap).
	if currentTarget then
		local t = currentTarget
		if not isAlive(t.Model) or t.Part.Parent == nil then
			clearTarget()
		end
	end

	-- Periodic (re)acquisition with FOV cone + LOS + scoring.
	scanTimer += dt
	if scanTimer >= cfg.ScanInterval then
		scanTimer = 0
		local found = scanForTarget(cam)
		if found == nil then
			clearTarget()
		elseif currentTarget == nil or currentTarget.Model ~= found.Model then
			currentTarget = found
			engagement = 0 -- soft start on a new target; never snap
		end
	end

	local target = currentTarget
	if target == nil then
		return
	end

	engagement += (1 - engagement) * SmoothingModule.damp(cfg.EngageResponsiveness, dt)

	local yawErr, pitchErr = SmoothingModule.angularError(cam.CFrame, target.Part.Position)
	local strength = engagement * (1 - cfg.InputSuppression * input)
	local step = SmoothingModule.computeStep(yawErr, pitchErr, dt, smoothing, halfCone, strength)

	if step.Magnitude > 0 then
		applyRotation(cam, step.Yaw, step.Pitch)
	end
end

---------------------------------------------------------------------
-- Lifecycle (called by Loader)
---------------------------------------------------------------------

--- One-time setup. Derives values from Config; connects nothing.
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

--- Binds the render step and input connections. Safe to call after Stop().
function AimAssist.Start()
	if running then
		return
	end
	running = true
	resetState()

	camera = Workspace.CurrentCamera
	updateRayFilter()

	-- Run just after the default camera so we adjust the final frame camera.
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
		-- Toggle fires on key-down only: no hold time and no debounce, so rapid
		-- presses are never dropped. Ignores keystrokes consumed by the UI/chat.
		if not gameProcessed and input.KeyCode == cfg.ToggleKey then
			assistToggled = not assistToggled
			if assistToggled then
				-- Scan on the very next frame instead of waiting out ScanInterval.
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
	-- Releasing focus can swallow InputEnded; don't get stuck "aiming".
	track(UserInputService.WindowFocusReleased:Connect(function()
		aimHeld = false
	end))
end

--- Unbinds everything and resets state. Safe to call when not running.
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

---------------------------------------------------------------------
-- Runner
---------------------------------------------------------------------
AimAssist.Init()
AimAssist.Start()

script.Destroying:Connect(AimAssist.Stop)
