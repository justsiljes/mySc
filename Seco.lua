--!strict
--[[
	HeadBiasAimAssist (LocalScript -> StarterPlayer/StarterPlayerScripts)

	Per-frame pipeline (runs just after the default camera update):
	  1. Mouse delta -> px/s -> radial deadzone -> EMA -> intent
	  2. Best target inside the FOV circle (alive, range, team, line of sight)
	  3. Anchor = torso lerped toward head by speed * alignment * headBiasWeight
	  4. Exponential camera pull, capped at maxPullSpeed degrees/second
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

----------------------------------------------------------------------
-- Types
----------------------------------------------------------------------
type Intent = "Stationary" | "Tracking" | "Flicking"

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
	headBiasWeight: number,
	mouseDeadzone: number,
	velocityThreshold: number,
	smoothingAlpha: number,
	maxPullSpeed: number,
	teamCheck: boolean,
	wallCheck: boolean,
}

type Target = {
	character: Model,
	torso: BasePart,
	head: BasePart,
	torsoVisible: boolean,
	headVisible: boolean,
	headScreen: Vector2,
}

----------------------------------------------------------------------
-- Configuration
----------------------------------------------------------------------
local Config: AssistConfig = {
	enabledByDefault = false,
	toggleKey = Enum.KeyCode.K,

	showFov = true,
	fovRadiusPx = 140,
	fovColor = Color3.fromRGB(235, 235, 235), -- enabled, no target
	fovActiveColor = Color3.fromRGB(80, 220, 130), -- enabled, target acquired
	fovTransparency = 0.35, -- 0 = opaque, 1 = invisible
	fovThickness = 1.5,

	maxDistance = 600, -- studs
	strength = 6, -- pull response rate (1/s); higher closes the gap faster
	headBiasWeight = 0.7, -- 0 = torso only, 1 = can shift fully to the head
	mouseDeadzone = 15, -- px/s ignored as hand jitter
	velocityThreshold = 900, -- px/s at which movement counts as a flick
	smoothingAlpha = 0.35, -- EMA weight per 1/60 s (0..1); higher = less smoothing
	maxPullSpeed = 45, -- degrees/second hard cap

	teamCheck = false,
	wallCheck = true,
}

----------------------------------------------------------------------
-- Internal constants
----------------------------------------------------------------------
local BIND_NAME = "HeadBiasAimAssist"
local TOGGLE_DEBOUNCE = 0.2 -- seconds
local PITCH_LIMIT = math.rad(80) -- same limit as the default camera
local STATIONARY_SPEED = 5 -- px/s after deadzone and smoothing
local STICKINESS = 0.8 -- current target's score multiplier; prevents flicker
local MAX_FOCUS_OFFSET = 200 -- studs; beyond this Focus is treated as unusable
local EPSILON = 1e-4

-- Pull multiplier per intent. A flick is damped so it doesn't fight the player.
local INTENT_PULL: { [Intent]: number } = {
	Stationary = 0,
	Tracking = 1,
	Flicking = 0.5,
}

----------------------------------------------------------------------
-- State
----------------------------------------------------------------------
local localPlayer = Players.LocalPlayer :: Player
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

local enabled = Config.enabledByDefault
local bound = false
local destroyed = false
local lastToggleTime = -math.huge

local smoothedVelocity = Vector2.zero
local headBias = 0
local pullScale = 0
local currentCharacter: Model? = nil

local connections: { RBXScriptConnection } = {}

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

----------------------------------------------------------------------
-- FOV overlay
----------------------------------------------------------------------
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "AimAssistFov"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true -- aligns the GUI center with the viewport center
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

-- Converts a per-1/60s EMA weight into the equivalent weight for this dt.
local function emaWeight(dt: number): number
	local alpha = math.clamp(Config.smoothingAlpha, 0.01, 1)
	return 1 - (1 - alpha) ^ (dt * 60)
end

-- Wraps an angle to [-pi, pi) so yaw always takes the short way round.
local function wrapAngle(angle: number): number
	return (angle + math.pi) % (2 * math.pi) - math.pi
end

----------------------------------------------------------------------
-- 1. Mouse movement
----------------------------------------------------------------------
local function updateMouse(dt: number): (number, Intent)
	local velocity = UserInputService:GetMouseDelta() / dt
	local rawSpeed = velocity.Magnitude

	-- Radial deadzone, rescaled so output ramps up from zero at its edge.
	if not isFinite(rawSpeed) or rawSpeed <= math.max(Config.mouseDeadzone, EPSILON) then
		velocity = Vector2.zero
	else
		velocity = velocity.Unit * (rawSpeed - Config.mouseDeadzone)
	end

	smoothedVelocity = smoothedVelocity:Lerp(velocity, emaWeight(dt))

	local speed = smoothedVelocity.Magnitude
	if speed < STATIONARY_SPEED then
		return speed, "Stationary"
	elseif speed < Config.velocityThreshold then
		return speed, "Tracking"
	end
	return speed, "Flicking"
end

----------------------------------------------------------------------
-- 2. Target selection
----------------------------------------------------------------------
local function findPart(character: Model, name: string): BasePart?
	local part = character:FindFirstChild(name)
	if part and part:IsA("BasePart") then
		return part
	end
	return nil
end

local function isVisible(origin: Vector3, part: BasePart, character: Model): boolean
	if not Config.wallCheck then
		return true
	end
	local result = Workspace:Raycast(origin, part.Position - origin, rayParams)
	return result == nil or result.Instance:IsDescendantOf(character)
end

-- Returns the screen position and its distance in pixels from the center.
-- The distance is math.huge when the point is behind the camera.
local function project(camera: Camera, position: Vector3, center: Vector2): (Vector2, number)
	local point = camera:WorldToViewportPoint(position)
	local screen = Vector2.new(point.X, point.Y)
	if point.Z <= 0 then
		return screen, math.huge
	end
	local distance = (screen - center).Magnitude
	return screen, if isFinite(distance) then distance else math.huge
end

local function isOpponent(player: Player): boolean
	if player == localPlayer then
		return false
	end
	if Config.teamCheck and player.Team ~= nil and player.Team == localPlayer.Team then
		return false
	end
	return true
end

local function findTarget(camera: Camera, myRoot: BasePart, center: Vector2): Target?
	local origin = camera.CFrame.Position
	local best: Target? = nil
	local bestScore = math.huge

	for _, player in Players:GetPlayers() do
		local character = player.Character
		if not character or not isOpponent(player) then
			continue
		end

		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local head = findPart(character, "Head")
		local torso = findPart(character, "UpperTorso") or findPart(character, "HumanoidRootPart")
		if not humanoid or humanoid.Health <= 0 or not head or not torso then
			continue
		end
		if not isFiniteVector3(head.Position) or not isFiniteVector3(torso.Position) then
			continue
		end
		if (torso.Position - myRoot.Position).Magnitude > Config.maxDistance then
			continue
		end

		local headScreen, headDistance = project(camera, head.Position, center)
		local _, torsoDistance = project(camera, torso.Position, center)
		local screenDistance = math.min(headDistance, torsoDistance)
		if screenDistance > Config.fovRadiusPx then
			continue
		end

		local score = screenDistance
		if character == currentCharacter then
			score *= STICKINESS
		end
		if score >= bestScore then
			continue
		end

		-- Raycasts run last, and only for candidates that could win.
		local torsoVisible = isVisible(origin, torso, character)
		local headVisible = isVisible(origin, head, character)
		if not torsoVisible and not headVisible then
			continue
		end

		bestScore = score
		best = {
			character = character,
			torso = torso,
			head = head,
			torsoVisible = torsoVisible,
			headVisible = headVisible,
			headScreen = headScreen,
		}
	end

	return best
end

----------------------------------------------------------------------
-- 3. Head bias
----------------------------------------------------------------------
local function computeAnchor(target: Target, speed: number, center: Vector2, dt: number): Vector3
	local speedFactor = math.clamp(speed / math.max(Config.velocityThreshold, 1), 0, 1)

	-- 1 = mouse moving straight at the head, 0 = sideways or away from it.
	local alignment = 0
	local toHead = target.headScreen - center
	if speed > EPSILON then
		if toHead.Magnitude > 1 then
			alignment = math.max(0, smoothedVelocity.Unit:Dot(toHead.Unit))
		else
			alignment = 1 -- crosshair is already on the head
		end
	end

	local desiredBias = math.clamp(speedFactor * alignment * Config.headBiasWeight, 0, 1)
	headBias += (desiredBias - headBias) * emaWeight(dt)

	-- If only one of the two parts is exposed, aim at that one.
	local bias = headBias
	if not target.headVisible then
		bias = 0
	elseif not target.torsoVisible then
		bias = 1
	end

	return target.torso.Position:Lerp(target.head.Position, bias)
end

----------------------------------------------------------------------
-- 4. Camera pull
----------------------------------------------------------------------
local function pullCamera(camera: Camera, anchor: Vector3, scale: number, dt: number)
	local cameraCFrame = camera.CFrame
	local toAnchor = anchor - cameraCFrame.Position
	if scale <= EPSILON or not isFiniteVector3(toAnchor) or toAnchor.Magnitude < 0.5 then
		return
	end

	local direction = toAnchor.Unit
	local pitch, yaw, roll = cameraCFrame:ToOrientation()
	local pitchError = math.asin(math.clamp(direction.Y, -1, 1)) - pitch
	local yawError = 0
	if math.abs(direction.X) + math.abs(direction.Z) > EPSILON then
		yawError = wrapAngle(math.atan2(-direction.X, -direction.Z) - yaw)
	end

	-- Yaw covers less real angle as pitch steepens, hence the cosine.
	local yawArc = yawError * math.cos(pitch)
	local angle = math.sqrt(yawArc * yawArc + pitchError * pitchError)
	if not isFinite(angle) or angle < EPSILON then
		return
	end

	-- Exponential approach (frame-rate independent), then a hard speed cap.
	local step = angle * (1 - math.exp(-Config.strength * scale * dt))
	step = math.min(step, math.rad(Config.maxPullSpeed) * dt)
	local fraction = math.clamp(step / angle, 0, 1)

	-- Never push past the pitch limit, but don't yank a camera already beyond it.
	local pitchLimit = math.max(PITCH_LIMIT, math.abs(pitch))
	local newPitch = math.clamp(pitch + pitchError * fraction, -pitchLimit, pitchLimit)
	local rotation = CFrame.fromOrientation(newPitch, yaw + yawError * fraction, roll)

	-- Orbit around Focus so third person doesn't lag by a frame.
	local position = cameraCFrame.Position
	local focusPosition = camera.Focus.Position
	local focusOffset = cameraCFrame:PointToObjectSpace(focusPosition)
	if isFiniteVector3(focusOffset) and focusOffset.Magnitude < MAX_FOCUS_OFFSET then
		position = focusPosition - rotation:VectorToWorldSpace(focusOffset)
	end

	if isFiniteVector3(position) then
		camera.CFrame = CFrame.new(position) * rotation
	end
end

----------------------------------------------------------------------
-- Frame step
----------------------------------------------------------------------
local function clearTarget()
	currentCharacter = nil
	headBias = 0
	pullScale = 0
	updateOverlay(false)
end

local function onRenderStep(rawDt: number)
	local dt = math.clamp(rawDt, 1 / 1000, 1 / 10)
	local speed, intent = updateMouse(dt)

	local camera = Workspace.CurrentCamera
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and findPart(character, "HumanoidRootPart")

	if
		not camera
		or camera.CameraType == Enum.CameraType.Scriptable -- leave cutscenes alone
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
		headBias = 0
	end
	updateOverlay(true)

	-- Ease between intents so the pull never switches on or off abruptly.
	pullScale += (INTENT_PULL[intent] - pullScale) * emaWeight(dt)

	local anchor = computeAnchor(target, speed, center, dt)
	pullCamera(camera, anchor, pullScale, dt)
end

----------------------------------------------------------------------
-- Toggle state machine and lifecycle
----------------------------------------------------------------------
local function stop()
	if bound then
		RunService:UnbindFromRenderStep(BIND_NAME)
		bound = false
	end
	smoothedVelocity = Vector2.zero
	clearTarget() -- also hides the circle, since bound is now false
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

local function onCharacterAdded(character: Model)
	rayParams.FilterDescendantsInstances = { character }
	stop()
	start() -- only binds if the toggle is still on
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
		if now - lastToggleTime < TOGGLE_DEBOUNCE then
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
