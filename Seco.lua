--!strict
--[[
================================================================================
  AimAssist  —  SINGLE FILE (two labeled blocks, zero RemoteEvents)
================================================================================
  BLOCK A  →  LocalScript in StarterPlayer > StarterPlayerScripts
  BLOCK B  →  normal Script in ServerScriptService

  Compatible with an external AntiJitter smoother:
    AntiJitter_Restore  runs at Camera - 1
    THIS ASSIST         runs at Camera + 1   (rotation-only write)
    AntiJitter_Apply    runs at Camera + 2

  Keys: K = toggle ON/OFF ; P = reserved (no function)
================================================================================
]]


--##############################################################################
--#  BLOCK A  —  LOCALSCRIPT  (client: StarterPlayerScripts)                  #
--##############################################################################

local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace        = game:GetService("Workspace")

local localPlayer = Players.LocalPlayer

-- ============================== CONFIG ==============================
local CONFIG = {
	TargetFolderName = "Targets",

	-- Visible FOV ring / selection (pixels around screen center)
	ShowFovRing     = false,
	FOVRadiusPx      = 130,
	RingColor        = Color3.fromRGB(255, 255, 255),

	-- Range
	MaxDistance      = 565,        -- studs

	-- Motion prediction (medium / long fights while you strafe)
	EnablePrediction = true,
	ProjectileSpeed  = 180,        -- studs/second; pure hitscan -> set 10000
	MaxLeadTime      = 0.45,
	MaxLeadStuds     = 10,
	HeadBiasY        = 0.15,       -- upward bias toward Head center (avoids Neck shots)

	-- Rotation feel: fast for real turns, smooth for tiny corrections
	BaseSpeed        = 9,           -- small-angle smoothing (anti-jitter)
	FastSpeed        = 70,          -- large-angle response (fights / tracking)
	JitterThresholdDeg = 5,         -- angle where the curve reaches FastSpeed
	AssistStrength   = 0.65,
	BlendDegPerSec   = 560,         -- الدمج: hard cap on correction speed (degrees/second)
	PointSmooth      = 7.0,         -- low-pass filter on the aim point
	AttackTime       = 0.10,
	ReleaseTime      = 0.06,
	DeadzoneDegrees  = 0.6,
	SwitchHysteresis = 1.25,

	-- Fire behavior: keep assisting while shooting instead of fully dropping
	PauseWhileFiring = true,
	FireAssistScale  = 0.8,

	-- Parts
	LockPartName     = "Head",
	FallbackPartName = "HumanoidRootPart",

	-- Input
	ToggleKey        = Enum.KeyCode.K,
	ReservedKey      = Enum.KeyCode.P, -- intentionally unused

	RequireLineOfSight = true,
	ShowGuiToggle      = true,
}
-- ====================================================================

local enabled       = false
local firing        = false
local currentTarget: Model? = nil
local lockedPart: BasePart? = nil
local smoothedPoint: Vector3? = nil
local prevPartPos: Vector3? = nil
local velSmooth     = Vector3.zero
local graceTimer    = 0
local strength      = 0

-- ------------------------- helpers -------------------------

local function getCamera(): Camera?
	return Workspace.CurrentCamera
end

local function getAimPart(model: Model): BasePart?
	local direct = model:FindFirstChild(CONFIG.LockPartName)
	if direct and direct:IsA("BasePart") then return direct end
	if model.PrimaryPart then return model.PrimaryPart end
	local root = model:FindFirstChild(CONFIG.FallbackPartName)
	if root and root:IsA("BasePart") then return root end
	return nil
end

local function targetAlive(model: Model): boolean
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

local function screenOffset(camera: Camera, worldPos: Vector3): number?
	local screenPos, onScreen = camera:WorldToViewportPoint(worldPos)
	if not onScreen or screenPos.Z <= 0 then return nil end
	local center = Vector2.new(camera.ViewportSize.X / 2, camera.ViewportSize.Y / 2)
	return (Vector2.new(screenPos.X, screenPos.Y) - center).Magnitude
end

-- ------------------------- line of sight -------------------------

local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude

local function hasLineOfSight(targetModel: Model, aimPart: BasePart): boolean
	local character = localPlayer.Character
	losParams.FilterDescendantsInstances = { character, targetModel }

	local camera = getCamera()
	if not camera then return false end
	local origin    = camera.CFrame.Position
	local direction = aimPart.Position - origin

	local result = Workspace:Raycast(origin, direction, losParams)
	return result == nil
end

-- ------------------------- scoring -------------------------

local function scoreTarget(camera: Camera, model: Model, part: BasePart): number?
	local camPos = camera.CFrame.Position
	local distance = (part.Position - camPos).Magnitude
	if distance > CONFIG.MaxDistance then return nil end

	local offsetPx = screenOffset(camera, part.Position)
	if not offsetPx or offsetPx > CONFIG.FOVRadiusPx then return nil end

	if CONFIG.RequireLineOfSight and not hasLineOfSight(model, part) then return nil end

	return offsetPx * 1000 + distance
end

local function lockTarget(model: Model, part: BasePart)
	currentTarget = model
	lockedPart    = part
	smoothedPoint = part.Position
	prevPartPos   = part.Position
	velSmooth     = Vector3.zero
	graceTimer    = CONFIG.ReleaseTime
end

local function clearLock()
	currentTarget = nil
	lockedPart    = nil
	smoothedPoint = nil
	prevPartPos   = nil
	velSmooth     = Vector3.zero
end

local function lockedStillValid(camera: Camera): boolean
	if not currentTarget or not lockedPart then return false end
	if not targetAlive(currentTarget) then return false end
	if not lockedPart.Parent then return false end
	if not scoreTarget(camera, currentTarget, lockedPart) then return false end
	return true
end

local function chooseTarget(camera: Camera)
	local folder = Workspace:FindFirstChild(CONFIG.TargetFolderName)
	if not folder then return end

	local bestModel: Model? = nil
	local bestPart: BasePart? = nil
	local bestScore = math.huge

	for _, model in folder:GetChildren() do
		if not model:IsA("Model") then continue end
		if not targetAlive(model) then continue end
		local part = getAimPart(model)
		if not part then continue end

		local score = scoreTarget(camera, model, part)
		if score and score < bestScore then
			bestScore = score
			bestModel = model
			bestPart  = part
		end
	end

	-- Keep current lock unless a candidate is clearly better (anti-flap).
	if currentTarget and lockedPart then
		local currentScore = scoreTarget(camera, currentTarget, lockedPart)
		if currentScore and bestScore >= currentScore * CONFIG.SwitchHysteresis then
			return
		end
	end

	if bestModel and bestPart then lockTarget(bestModel, bestPart) end
end

-- ------------------------- FOV ring UI -------------------------

local ring: Frame? = nil

do
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	local ringGui = Instance.new("ScreenGui")
	ringGui.Name = "AimAssist_FOVRing"
	ringGui.ResetOnSpawn = false
	ringGui.IgnoreGuiInset = true

	ring = Instance.new("Frame")
	ring.Name = "Ring"
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.Position = UDim2.fromScale(0.5, 0.5)
	ring.BackgroundTransparency = 1
	ring.BorderSizePixel = 0

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = ring

	local stroke = Instance.new("UIStroke")
	stroke.Color = CONFIG.RingColor
	stroke.Thickness = 1.5
	stroke.Transparency = 0.35
	stroke.Parent = ring

	ring.Parent = ringGui
	ringGui.Parent = playerGui
end

-- ------------------------- camera update -------------------------

local function onRenderStep(dt: number)
	local camera = getCamera()
	if not camera then return end

	local character = localPlayer.Character
	local myHumanoid = character and character:FindFirstChildOfClass("Humanoid")
	local alive = myHumanoid ~= nil and myHumanoid.Health > 0

	-- 1) Strength: keep strong assist while firing, even while strafing.
	local fireScale = (CONFIG.PauseWhileFiring and firing) and CONFIG.FireAssistScale or 1
	local wantsOn = enabled and alive
	local desiredStrength = wantsOn and fireScale or 0
	local rampTime = desiredStrength > strength and CONFIG.AttackTime or CONFIG.ReleaseTime
	strength += (desiredStrength - strength) * math.clamp(dt / math.max(rampTime, 1e-4), 0, 1)

	-- 2) Lock maintenance with short grace and hysteresis.
	if wantsOn then
		if currentTarget and lockedPart then
			if lockedStillValid(camera) then
				graceTimer = CONFIG.ReleaseTime
			else
				graceTimer -= dt
				if graceTimer <= 0 then clearLock() end
			end
		end
		if not currentTarget then chooseTarget(camera) end
	end

	if strength <= 0.001 then
		if ring then ring.Visible = false end
		return
	end
	if ring then
		ring.Visible = CONFIG.ShowFovRing
		ring.Size = UDim2.fromOffset(CONFIG.FOVRadiusPx * 2, CONFIG.FOVRadiusPx * 2)
	end

	if not lockedPart then return end

	-- 3) Prediction using RELATIVE velocity (target motion minus your strafe motion).
	local nowPos = lockedPart.Position
	local predicted = nowPos + Vector3.new(0, CONFIG.HeadBiasY, 0)

	if CONFIG.EnablePrediction then
		if prevPartPos then
			local rawVel = (nowPos - prevPartPos) / math.max(dt, 1e-4)
			velSmooth = velSmooth:Lerp(rawVel, 1 - math.exp(-10 * dt))
		end
		prevPartPos = nowPos

		local ownVel = Vector3.zero
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root then ownVel = root.AssemblyLinearVelocity end

		local camPos = camera.CFrame.Position
		local distance = (nowPos - camPos).Magnitude
		local leadTime = math.min(distance / CONFIG.ProjectileSpeed, CONFIG.MaxLeadTime)
		local relVel = velSmooth - ownVel
		local lead = relVel * leadTime
		if lead.Magnitude > CONFIG.MaxLeadStuds then
			lead = lead.Unit * CONFIG.MaxLeadStuds
		end
		predicted = nowPos + lead + Vector3.new(0, CONFIG.HeadBiasY, 0)
	end

	-- Low-pass the aim point before any camera motion.
	local pointAlpha = 1 - math.exp(-CONFIG.PointSmooth * dt)
	smoothedPoint = (smoothedPoint or predicted):Lerp(predicted, pointAlpha)

	local camPos     = camera.CFrame.Position
	local currentDir = camera.CFrame.LookVector
	local desiredDir = (smoothedPoint - camPos).Unit

	local angleDeg = math.deg(math.acos(math.clamp(currentDir:Dot(desiredDir), -1, 1)))

	-- 4) Adaptive speed: smooth near the lock, fast on a real turn (fights / tracking).
	local t = math.clamp(angleDeg / CONFIG.JitterThresholdDeg, 0, 1)
	local smoothT = t * t * (3 - 2 * t)
	local adaptiveSpeed = CONFIG.BaseSpeed + (CONFIG.FastSpeed - CONFIG.BaseSpeed) * smoothT
	local alpha = (1 - math.exp(-adaptiveSpeed * dt)) * strength * CONFIG.AssistStrength

	-- Deadzone curve: micro corrections fade instead of freezing / bouncing back.
	local z = math.clamp(angleDeg / CONFIG.DeadzoneDegrees, 0, 1)
	local deadZoneCurve = 0.12 + 0.88 * (z * z * (3 - 2 * z))

	local desiredCF = CFrame.lookAt(camPos, smoothedPoint)

	-- 5) الدمج: cap per-frame rotation at BlendDegPerSec.
	local deltaAngle = math.acos(math.clamp(currentDir:Dot(desiredDir), -1, 1))
	local maxStepRad = math.rad(CONFIG.BlendDegPerSec * dt)
	local fraction   = alpha * deadZoneCurve
	if deltaAngle > 1e-6 then
		fraction = math.min(fraction, maxStepRad / deltaAngle)
	end

	-- Rotation-only write; position untouched for the AntiJitter pass at Camera + 2.
	local blended = camera.CFrame:Lerp(desiredCF, fraction)
	camera.CFrame = CFrame.lookAt(camPos, camPos + blended.LookVector)
end

-- ------------------------- input -------------------------

local function setEnabled(state: boolean)
	enabled = state
	if not state then clearLock() end
end

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if input.KeyCode == CONFIG.ToggleKey and not gameProcessed then
		setEnabled(not enabled)
	elseif input.KeyCode == CONFIG.ReservedKey then
		-- Reserved by request: deliberately no action.
	elseif input.UserInputType == Enum.UserInputType.MouseButton1 and not gameProcessed then
		firing = true
	end
end)

UserInputService.InputEnded:Connect(function(input: InputObject)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		firing = false
	end
end)

if CONFIG.ShowGuiToggle then
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name         = "AimAssist_ToggleButton"
	gui.ResetOnSpawn = false

	local button = Instance.new("TextButton")
	button.Size             = UDim2.fromOffset(140, 36)
	button.Position         = UDim2.new(0, 12, 0, 120)
	button.BackgroundColor3 = Color3.fromRGB(35, 35, 40)
	button.TextColor3       = Color3.new(1, 1, 1)
	button.TextSize         = 14
	button.Font             = Enum.Font.Gotham
	button.BorderSizePixel  = 0
	button.Text             = "Assist: OFF"
	button.Parent           = gui
	gui.Parent               = playerGui

	button.MouseButton1Click:Connect(function()
		setEnabled(not enabled)
	end)

	RunService.RenderStepped:Connect(function()
		button.Text = enabled and "Assist: ON" or "Assist: OFF"
	end)
end

RunService:BindToRenderStep("AimAssist_Main", Enum.RenderPriority.Camera.Value + 1, onRenderStep)


--##############################################################################
--#  BLOCK B  —  SERVER SCRIPT  (ServerScriptService)                         #
--#  Authoritative damage. No client damage numbers, no RemoteEvents.          #
--##############################################################################

do
	local Players   = game:GetService("Players")
	local Workspace = game:GetService("Workspace")

	local WEAPON_STATS = {
		TargetFolderName = "Targets",
		Damage           = 18,
		MaxRange         = 565,
		FireRate         = 0.45,
		ServerConeDeg    = 10,        -- fallback tolerance when the body faces off-camera
	}

	local PART_MULT = {
		Head       = 1.6,
		Neck       = 1.35,
		UpperTorso = 1.10,
		Torso      = 1.10,
	}

	local cooldowns: { [Player]: number } = {}

	local function findHumanoid(instance: Instance): Humanoid?
		local model = instance:FindFirstAncestorOfClass("Model")
		if not model then return nil end
		return model:FindFirstChildOfClass("Humanoid")
	end

	local function partFor(model: Model): BasePart?
		local head = model:FindFirstChild("Head")
		if head and head:IsA("BasePart") then return head end
		if model.PrimaryPart then return model.PrimaryPart end
		return model:FindFirstChild("HumanoidRootPart") :: BasePart?
	end

	-- Fallback: nearest valid target inside a server-side cone, so strafing
	-- (character body facing away from camera) still registers a hit.
	local function findTargetNear(origin: Vector3, lookDir: Vector3, character: Model): (Model?, BasePart?)
		local folder = Workspace:FindFirstChild(WEAPON_STATS.TargetFolderName)
		if not folder then return nil, nil end

		local los = RaycastParams.new()
		los.FilterType = Enum.RaycastFilterType.Exclude
		los.FilterDescendantsInstances = { character }

		local bestModel: Model?, bestPart: BasePart?, bestScore = nil, nil, math.huge
		for _, model in folder:GetChildren() do
			if not model:IsA("Model") then continue end
			local hum = model:FindFirstChildOfClass("Humanoid")
			if not hum or hum.Health <= 0 then continue end

			local part = partFor(model)
			if not part then continue end

			local to = part.Position - origin
			local dist = to.Magnitude
			if dist > WEAPON_STATS.MaxRange then continue end

			local angle = math.deg(math.acos(math.clamp(lookDir:Dot(to.Unit), -1, 1)))
			if angle > WEAPON_STATS.ServerConeDeg then continue end

			los.FilterDescendantsInstances = { character, model }
			local blocked = Workspace:Raycast(origin, to, los)
			if blocked then continue end

			local score = angle * 1000 + dist
			if score < bestScore then
				bestScore, bestModel, bestPart = score, model, part
			end
		end
		return bestModel, bestPart
	end

	local function applyDamage(part: BasePart)
		local humanoid = findHumanoid(part)
		if not humanoid or humanoid.Health <= 0 then return end
		local multiplier = PART_MULT[part.Name] or 1
		humanoid:TakeDamage(math.clamp(WEAPON_STATS.Damage * multiplier, 0, 100))
	end

	local function hookTool(tool: Tool)
		if tool:GetAttribute("DamageHooked") then return end
		tool:SetAttribute("DamageHooked", true)

		tool.Activated:Connect(function()
			local character = tool.Parent
			if not character or not character:IsA("Model") then return end

			local humanoid = character:FindFirstChildOfClass("Humanoid")
			if not humanoid or humanoid.Health <= 0 then return end

			local player = Players:GetPlayerFromCharacter(character)
			if not player then return end

			local now = os.clock()
			if cooldowns[player] and now - cooldowns[player] < WEAPON_STATS.FireRate then return end
			cooldowns[player] = now

			local originPart = tool:FindFirstChild("Handle")
				or character:FindFirstChild("Head")
				or character:FindFirstChild("HumanoidRootPart")
			if not originPart then return end

			local origin  = originPart.Position
			local lookDir = originPart.CFrame.LookVector

			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { character }

			local result = Workspace:Raycast(origin, lookDir * WEAPON_STATS.MaxRange, params)
			if result then
				local targetHumanoid = findHumanoid(result.Instance)
				if targetHumanoid then
					applyDamage(result.Instance :: BasePart)
					return
				end
			end

			-- Body/strafe fallback: pick the nearest valid target inside the cone.
			local _, part = findTargetNear(origin, lookDir, character)
			if part then applyDamage(part) end
		end)
	end

	local function watchContainer(container: Instance)
		for _, child in container:GetChildren() do
			if child:IsA("Tool") then hookTool(child) end
		end
		container.ChildAdded:Connect(function(child)
			if child:IsA("Tool") then hookTool(child) end
		end)
	end

	local function hookPlayer(player: Player)
		local backpack = player:FindFirstChildOfClass("Backpack")
		if backpack then watchContainer(backpack) end
		player.ChildAdded:Connect(function(child)
			if child:IsA("Backpack") then watchContainer(child) end
		end)
		player.CharacterAdded:Connect(function(character)
			watchContainer(character)
		end)
	end

	Players.PlayerAdded:Connect(hookPlayer)
	for _, existing in Players:GetPlayers() do hookPlayer(existing) end

	if script.Parent and script.Parent:IsA("Tool") then
		hookTool(script.Parent)
	end

	-- Security checklist:
	--   1. No damage value comes from the client.
	--   2. Stats live on the server (damage, range, fire rate, cone, part multipliers).
	--   3. Server re-validates: alive target, range, own raycast, LOS, cooldown.
	--   4. TakeDamage runs server-side; health replicates automatically.
end
