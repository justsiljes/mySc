--!strict
--[[
	HandMimicHeadAimAssist (LocalScript -> StarterPlayer/StarterPlayerScripts)

	- Instant macro-ready toggle via Config.toggleKey (K)
	- Hidden FOV gating (110px) + Head-only targeting (no teamCheck, no wallCheck)
	- Mimics hand/mouse speed while boosting pull against fast-moving targets
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

----------------------------------------------------------------------
-- Types
----------------------------------------------------------------------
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
	strength: number,
	mouseDeadzone: number, -- px/s ignored as micro-jitter
	referenceSpeed: number, -- px/s that maps to full (1.0) hand-speed pull
	minHandPull: number, -- baseline pull so fast targets don't slip away
	maxHandPull: number, -- cap on hand-driven pull multiplier
	leadFactor: number, -- seconds of target head velocity compensation
	smoothingAlpha: number, -- EMA smoothing per 1/60s (0..1)
	directLock: boolean, -- keep false to mimic hand speed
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
	strength = 16, -- stronger catch-up while still scaled by hand movement
	mouseDeadzone = 12,
	referenceSpeed = 600,
	minHandPull = 0.22,
	maxHandPull = 1.85,
	leadFactor = 0.08, -- light head-velocity lead to reduce strafe lag
	smoothingAlpha = 0.4,
	directLock = false,
}

----------------------------------------------------------------------
-- Internal constants
----------------------------------------------------------------------
local BIND_NAME = "HandMimicHeadAimAssist"
local TOGGLE_DEBOUNCE = 0
local STICKINESS = 0.8
local MAX_FOCUS_OFFSET = 200
local EPSILON = 1e-4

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
local lastHeadPos: Vector3? = nil
local smoothedHeadVel = Vector3.zero
local smoothedSpeed = 0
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

local function emaWeight(dt: number): number
	local alpha = math.clamp(Config.smoothingAlpha, 0.01, 1)
	return 1 - (1 - alpha) ^ (dt * 60)
end

----------------------------------------------------------------------
-- 1. Hand / mouse speed computation
----------------------------------------------------------------------
local function computeHandPullScale(dt: number): number
	local delta = UserInputService:GetMouseDelta()
	local rawSpeed = delta.Magnitude / dt
	local effectiveSpeed = 0

	if isFinite(rawSpeed) and rawSpeed > math.max(Config.mouseDeadzone, EPSILON) then
		effectiveSpeed = rawSpeed - Config.mouseDeadzone
	end

	smoothedSpeed += (effectiveSpeed - smoothedSpeed) * emaWeight(dt)

	local denom = math.max(Config.referenceSpeed, 1)
	local ratio = smoothedSpeed / denom
	local minPull = math.max(Config.minHandPull, 0)
	local maxPull = math.max(minPull, Config.maxHandPull)

	return math.clamp(minPull + ratio * (1 - minPull), minPull, maxPull)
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
-- 3. CFrame.lookAt blending scaled by hand movement
----------------------------------------------------------------------
local function pullCamera(camera: Camera, anchor: Vector3, handScale: number, dt: number)
	local cameraCFrame = camera.CFrame
	local origin = cameraCFrame.Position
	local toAnchor = anchor - origin
	if handScale <= EPSILON or not isFiniteVector3(toAnchor) or toAnchor.Magnitude < 0.25 then
		return
	end

	local desiredLook = CFrame.lookAt(origin, anchor)
	local finalRotation: CFrame

	if Config.directLock then
		finalRotation = CFrame.lookAt(Vector3.zero, desiredLook.LookVector)
	else
		local alpha = math.clamp(1 - math.exp(-Config.strength * handScale * dt), 0, 1)
		local blended = cameraCFrame.Rotation:Lerp(desiredLook.Rotation, alpha)
		finalRotation = CFrame.lookAt(Vector3.zero, blended.LookVector)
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
	lastHeadPos = nil
	smoothedHeadVel = Vector3.zero
	updateOverlay(false)
end

local function onRenderStep(rawDt: number)
	local dt = math.clamp(rawDt, 1 / 1000, 1 / 10)
	local handScale = computeHandPullScale(dt)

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

	if target.character ~= currentCharacter then
		currentCharacter = target.character
		lastHeadPos = target.head.Position
		smoothedHeadVel = Vector3.zero
	end

	local headPos = target.head.Position
	if lastHeadPos then
		local rawVel = (headPos - lastHeadPos) / dt
		if isFiniteVector3(rawVel) and rawVel.Magnitude < 250 then
			smoothedHeadVel = smoothedHeadVel:Lerp(rawVel, emaWeight(dt))
		end
	end
	lastHeadPos = headPos

	local anchor = headPos + smoothedHeadVel * math.max(Config.leadFactor, 0)

	updateOverlay(true)
	pullCamera(camera, anchor, handScale, dt)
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
