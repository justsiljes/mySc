--!strict
--[[
	HandMimicHeadAimAssist (LocalScript -> StarterPlayer/StarterPlayerScripts)

	- Instant macro-ready toggle via Config.toggleKey (K)
	- Hidden FOV gating (110px) + Head-only targeting (no teamCheck, no wallCheck)
	- Calibrated to DPI 250, in-game sensitivity 1.67, Raw Accel multiplier 0.17
	- Reduced micro-jitter + better tracking against erratic head movement
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

----------------------------------------------------------------------
-- Types
----------------------------------------------------------------------
type SensitivityConfig = {
	dpi: number,
	inGameSens: number,
	accelMultiplier: number,
}

type AssistConfig = {
	enabledByDefault: boolean,
	toggleKey: Enum.KeyCode,
	showFov: boolean,
	fovRadiusPx: number,
	fovColor: Color3,
	fovActiveColor: Color3,
	fovTransparency: number,
	fovThickness: number,
	maxDistance: number,
	sensitivity: SensitivityConfig,
	baseStrength: number,
	mouseDeadzone: number, -- px/s ignored as micro-jitter
	baseReferenceSpeed: number, -- px/s reference before sensitivity calibration
	minHandPull: number, -- baseline pull to track erratic movement
	maxHandPull: number, -- cap on hand-driven pull multiplier
	mouseSmoothingAlpha: number, -- EMA smoothing for mouse speed (lower = less jitter)
	anchorSmoothingAlpha: number, -- EMA smoothing for head position jitter
	maxAngularSpeedDeg: number, -- soft cap to prevent snapping/ringing
	directLock: boolean,
}

type Target = {
	character: Model,
	head: BasePart,
	headScreen: Vector2,
}

----------------------------------------------------------------------
-- Configuration
----------------------------------------------------------------------
local Config: AssistConfig = {
	enabledByDefault = false,
	toggleKey = Enum.KeyCode.K,

	showFov = false,
	fovRadiusPx = 110,
	fovColor = Color3.fromRGB(235, 235, 235),
	fovActiveColor = Color3.fromRGB(80, 220, 130),
	fovTransparency = 0.35,
	fovThickness = 1.5,

	maxDistance = 600,

	sensitivity = {
		dpi = 250,
		inGameSens = 1.67,
		accelMultiplier = 0.17,
	},

	baseStrength = 14.5,
	mouseDeadzone = 14,
	baseReferenceSpeed = 240,
	minHandPull = 0.42,
	maxHandPull = 1.65,
	mouseSmoothingAlpha = 0.22,
	anchorSmoothingAlpha = 0.65,
	maxAngularSpeedDeg = 420,
	directLock = false,
}

----------------------------------------------------------------------
-- Internal constants
----------------------------------------------------------------------
local BIND_NAME = "HandMimicHeadAimAssist"
local TOGGLE_DEBOUNCE = 0
local STICKINESS = 0.95
local MAX_FOCUS_OFFSET = 200
local EPSILON = 1e-4

-- Reference calibration baseline: DPI 250 * 1.67 * 0.17 ≈ 70.975
local CALIBRATION_BASELINE = 250 * 1.67 * 0.17

----------------------------------------------------------------------
-- State
----------------------------------------------------------------------
local localPlayer = Players.LocalPlayer :: Player
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

local enabled = Config.enabledByDefault
local bound = false
local destroyed = false
local lastToggleTime = -math.huge

local currentCharacter: Model? = nil
local smoothedSpeed = 0
local smoothedAnchor: Vector3? = nil
local connections: { RBXScriptConnection } = {}

----------------------------------------------------------------------
-- FOV overlay
----------------------------------------------------------------------
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "AimAssistFov"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.DisplayOrder = 10
screenGui.Enabled = false

local circle = Instance.new("Frame")
circle.Name = "Circle"
circle.AnchorPoint = Vector2.new(0.5, 0.5)
circle.Position = UDim2.fromScale(0.5, 0.5)
circle.Size = UDim2.fromOffset(Config.fovRadiusPx * 2, Config.fovRadiusPx * 2)
circle.BackgroundTransparency = 1
circle.BorderSizePixel = 0
circle.Active = false
circle.Parent = screenGui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(1, 0)
corner.Parent = circle

local stroke = Instance.new("UIStroke")
stroke.Color = Config.fovColor
stroke.Transparency = Config.fovTransparency
stroke.Thickness = Config.fovThickness
stroke.Parent = circle

screenGui.Parent = playerGui

local function updateOverlay(hasTarget: boolean)
	screenGui.Enabled = bound and Config.showFov
	stroke.Color = if hasTarget then Config.fovActiveColor else Config.fovColor
end

----------------------------------------------------------------------
-- Math helpers
----------------------------------------------------------------------
local function isFinite(n: number): boolean
	return n == n and math.abs(n) < math.huge
end

local function isFiniteVector3(v: Vector3): boolean
	return isFinite(v.X) and isFinite(v.Y) and isFinite(v.Z)
end

local function emaWeight(dt: number, alpha: number): number
	local clamped = math.clamp(alpha, 0.01, 1)
	return 1 - (1 - clamped) ^ (dt * 60)
end

local function getEffectiveSensScale(): number
	local dpi = math.max(Config.sensitivity.dpi, 1)
	local sens = math.max(Config.sensitivity.inGameSens, 0.01)
	local accel = math.max(Config.sensitivity.accelMultiplier, 0.01)
	local effective = dpi * sens * accel
	return math.clamp(effective / CALIBRATION_BASELINE, 0.35, 2.2)
end

----------------------------------------------------------------------
-- 1. Hand / mouse speed computation (anti-jitter)
----------------------------------------------------------------------
local function computeHandPullScale(dt: number): (number, number)
	local delta = UserInputService:GetMouseDelta()
	local rawSpeed = delta.Magnitude / dt
	local effectiveSpeed = 0

	if isFinite(rawSpeed) and rawSpeed > math.max(Config.mouseDeadzone, EPSILON) then
		effectiveSpeed = rawSpeed - Config.mouseDeadzone
	end

	smoothedSpeed += (effectiveSpeed - smoothedSpeed) * emaWeight(dt, Config.mouseSmoothingAlpha)

	local sensScale = getEffectiveSensScale()
	local calibratedRefSpeed = math.max(Config.baseReferenceSpeed * sensScale, 1)
	local ratio = smoothedSpeed / calibratedRefSpeed

	local minPull = math.max(Config.minHandPull, 0)
	local maxPull = math.max(minPull, Config.maxHandPull)
	local handScale = math.clamp(minPull + ratio * (1 - minPull), minPull, maxPull)

	return handScale, sensScale
end

----------------------------------------------------------------------
-- 2. Target selection (Head inside FOV, no teamCheck, no wallCheck)
----------------------------------------------------------------------
local function findPart(character: Model, name: string): BasePart?
	local part = character:FindFirstChild(name)
	if part and part:IsA("BasePart") then
		return part
	end
	return nil
end

local function project(camera: Camera, position: Vector3, center: Vector2): (Vector2, number)
	local point = camera:WorldToViewportPoint(position)
	local screen = Vector2.new(point.X, point.Y)
	if point.Z <= 0 then
		return screen, math.huge
	end
	local distance = (screen - center).Magnitude
	return screen, if isFinite(distance) then distance else math.huge
end

local function findTarget(camera: Camera, myRoot: BasePart, center: Vector2): Target?
	local best: Target? = nil
	local bestScore = math.huge

	for _, player in Players:GetPlayers() do
		if player == localPlayer then
			continue
		end

		local character = player.Character
		if not character then
			continue
		end

		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local head = findPart(character, "Head")
		local anchorPart = findPart(character, "HumanoidRootPart") or head
		if not humanoid or humanoid.Health <= 0 or not head or not anchorPart then
			continue
		end
		if not isFiniteVector3(head.Position) or not isFiniteVector3(anchorPart.Position) then
			continue
		end
		if (anchorPart.Position - myRoot.Position).Magnitude > Config.maxDistance then
			continue
		end

		local headScreen, headDistance = project(camera, head.Position, center)
		if headDistance > Config.fovRadiusPx then
			continue
		end

		local score = headDistance
		if character == currentCharacter then
			score *= STICKINESS
		end
		if score >= bestScore then
			continue
		end

		bestScore = score
		best = {
			character = character,
			head = head,
			headScreen = headScreen,
		}
	end

	return best
end

----------------------------------------------------------------------
-- 3. CFrame.lookAt blending with angular rate guard
----------------------------------------------------------------------
local function pullCamera(camera: Camera, anchor: Vector3, strength: number, handScale: number, dt: number)
	local cameraCFrame = camera.CFrame
	local origin = cameraCFrame.Position
	local toAnchor = anchor - origin
	if handScale <= EPSILON or not isFiniteVector3(toAnchor) or toAnchor.Magnitude < 0.25 then
		return
	end

	local desiredLook = CFrame.lookAt(origin, anchor)
	local currentLook = cameraCFrame.LookVector.Unit
	local targetLook = desiredLook.LookVector.Unit
	local dot = math.clamp(currentLook:Dot(targetLook), -1, 1)
	local angleRad = math.acos(dot)

	local finalRotation: CFrame
	if Config.directLock then
		finalRotation = CFrame.lookAt(Vector3.zero, targetLook)
	else
		local alpha = math.clamp(1 - math.exp(-strength * handScale * dt), 0, 1)
		local maxStepRad = math.rad(math.max(Config.maxAngularSpeedDeg, 1)) * dt
		if angleRad > EPSILON and angleRad > maxStepRad then
			alpha = math.min(alpha, maxStepRad / angleRad)
		end
		local blendedLook = currentLook:Lerp(targetLook, alpha)
		if blendedLook.Magnitude < EPSILON then
			blendedLook = targetLook
		else
			blendedLook = blendedLook.Unit
		end
		finalRotation = CFrame.lookAt(Vector3.zero, blendedLook)
	end

	local focusPosition = camera.Focus.Position
	local focusOffset = cameraCFrame:PointToObjectSpace(focusPosition)
	local position = origin
	if isFiniteVector3(focusOffset) and focusOffset.Magnitude < MAX_FOCUS_OFFSET then
		position = focusPosition - finalRotation:VectorToWorldSpace(focusOffset)
	end

	if isFiniteVector3(position) then
		camera.CFrame = CFrame.new(position) * finalRotation
	end
end

----------------------------------------------------------------------
-- Frame step
----------------------------------------------------------------------
local function clearTarget()
	currentCharacter = nil
	smoothedAnchor = nil
	updateOverlay(false)
end

local function onRenderStep(rawDt: number)
	local dt = math.clamp(rawDt, 1 / 1000, 1 / 10)
	local handScale, sensScale = computeHandPullScale(dt)

	local camera = Workspace.CurrentCamera
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and findPart(character, "HumanoidRootPart")

	if
		not camera
		or camera.CameraType == Enum.CameraType.Scriptable
		or not humanoid
		or humanoid.Health <= 0
		or not root
	then
		clearTarget()
		return
	end

	local center = camera.ViewportSize / 2
	local target = findTarget(camera, root, center)
	if not target then
		clearTarget()
		return
	end

	if target.character ~= currentCharacter or smoothedAnchor == nil then
		currentCharacter = target.character
		smoothedAnchor = target.head.Position
	else
		local anchorAlpha = emaWeight(dt, Config.anchorSmoothingAlpha)
		smoothedAnchor = smoothedAnchor:Lerp(target.head.Position, anchorAlpha)
	end

	updateOverlay(true)

	local calibratedStrength = Config.baseStrength * math.sqrt(sensScale)
	pullCamera(camera, smoothedAnchor :: Vector3, calibratedStrength, handScale, dt)
end

----------------------------------------------------------------------
-- Toggle state machine and lifecycle
----------------------------------------------------------------------
local function stop()
	if bound then
		RunService:UnbindFromRenderStep(BIND_NAME)
		bound = false
	end
	smoothedSpeed = 0
	clearTarget()
end

local function start()
	if bound or destroyed or not enabled or not localPlayer.Character then
		return
	end
	bound = true
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 1, onRenderStep)
	updateOverlay(false)
end

local function setEnabled(value: boolean)
	enabled = value
	if enabled then
		start()
	else
		stop()
	end
end

local function onCharacterAdded(_character: Model)
	stop()
	start()
end

local function teardown()
	if destroyed then
		return
	end
	destroyed = true
	stop()
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
	screenGui:Destroy()
end

table.insert(
	connections,
	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if gameProcessed or input.KeyCode ~= Config.toggleKey then
			return
		end
		if UserInputService:GetFocusedTextBox() then
			return
		end
		local now = os.clock()
		if TOGGLE_DEBOUNCE > 0 and now - lastToggleTime < TOGGLE_DEBOUNCE then
			return
		end
		lastToggleTime = now
		setEnabled(not enabled)
	end)
)
table.insert(connections, localPlayer.CharacterAdded:Connect(onCharacterAdded))
table.insert(connections, localPlayer.CharacterRemoving:Connect(stop))
table.insert(connections, script.Destroying:Connect(teardown))

if localPlayer.Character then
	onCharacterAdded(localPlayer.Character)
end
