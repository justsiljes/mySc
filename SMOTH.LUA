-- AntiJitter_LocalScript
-- Place: StarterPlayer > StarterPlayerScripts (LocalScript)
--
-- Camera micro-shake smoother. Runs with the aim script in this order:
--   AntiJitter_Restore  -> Camera - 1
--   AimAssist_Main      -> Camera + 1
--   AntiJitter_Apply    -> Camera + 2
--
-- Fixes for "breaks after a while":
--   * Slerp (shortest-arc rotation) instead of plain CFrame Lerp, so the basis
--     never loses orthonormal shape over long sessions.
--   * Lag recovery: if the smoothed rotation falls too far behind the real one,
--     it re-syncs instead of accumulating drift.
--   * Position-jump reset on respawn / teleport.
-- It writes rotation only, never changes CameraType, and binds no keys.

local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace  = game:GetService("Workspace")

local player = Players.LocalPlayer

-- ============================== CONFIG ==============================
local Settings = {
	Enabled           = true,
	BaseSmooth        = 18,      -- small-angle smoothing (lower = heavier/softer)
	FastSmooth        = 220,      -- large-angle response; high so flicks/aim pass untouched
	JitterThreshold   = 4,        -- degrees where the curve reaches FastSmooth
	MaxLagDegrees     = 12,       -- recovery: resync when lag exceeds this angle
	PositionResetStuds = 8,       -- teleport/respawn position jump that resets state
	FirstPersonDist   = 0.75,
	MaxDt             = 0.05,
}
-- ====================================================================

local realCFrame: CFrame? = nil
local smoothedRotation: CFrame? = nil
local lastCameraType: Enum.CameraType? = nil
local lastAppliedPos: Vector3? = nil

local function currentCamera(): Camera?
	return Workspace.CurrentCamera
end

local function isPlayerAlive(): boolean
	local character = player.Character
	if not character then return false end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then return false end
	return humanoid.Health > 0 and humanoid:GetState() ~= Enum.HumanoidStateType.Dead
end

local function resetState()
	realCFrame = nil
	smoothedRotation = nil
	lastAppliedPos = nil
end

local function hookCharacter(character: Model)
	resetState()
	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid then
		humanoid.Died:Connect(resetState)
	end
end

if player.Character then
	hookCharacter(player.Character)
end
player.CharacterAdded:Connect(hookCharacter)

-- 1. Restore the saved rotation before Roblox rebuilds the camera frame.
RunService:BindToRenderStep("AntiJitter_Restore", Enum.RenderPriority.Camera.Value - 1, function()
	local camera = currentCamera()
	if not Settings.Enabled or not camera or not realCFrame then return end

	if not isPlayerAlive() or camera.CameraType == Enum.CameraType.Scriptable then
		resetState()
		return
	end

	local dist = (camera.CFrame.Position - camera.Focus.Position).Magnitude
	if dist < Settings.FirstPersonDist then
		camera.CFrame = CFrame.new(camera.CFrame.Position) * realCFrame.Rotation
	else
		camera.CFrame = CFrame.new(camera.Focus.Position) * realCFrame.Rotation
			* CFrame.new(0, 0, dist)
	end
end)

-- 2. Apply smoothed rotation after the AimAssist pass (Camera + 1).
RunService:BindToRenderStep("AntiJitter_Apply", Enum.RenderPriority.Camera.Value + 2, function(dt)
	local camera = currentCamera()
	if not Settings.Enabled or not camera then return end

	if not isPlayerAlive() or camera.CameraType == Enum.CameraType.Scriptable then
		resetState()
		lastCameraType = camera.CameraType
		return
	end

	-- Camera-type change starts fresh, no sudden pull.
	if lastCameraType ~= camera.CameraType then
		lastCameraType = camera.CameraType
		realCFrame = camera.CFrame
		smoothedRotation = realCFrame.Rotation
		lastAppliedPos = realCFrame.Position
		return
	end

	realCFrame = camera.CFrame

	if not smoothedRotation then
		smoothedRotation = realCFrame.Rotation
		lastAppliedPos = realCFrame.Position
		return
	end

	-- Respawn / teleport: the position jumped, so re-sync the rotation reference.
	if lastAppliedPos and (realCFrame.Position - lastAppliedPos).Magnitude > Settings.PositionResetStuds then
		smoothedRotation = realCFrame.Rotation
		lastAppliedPos = realCFrame.Position
	end

	local safeDt = math.min(dt, Settings.MaxDt)

	local dot = math.clamp(
		smoothedRotation.LookVector:Dot(realCFrame.LookVector), -1, 1
	)
	local angleDeg = math.deg(math.acos(dot))

	-- Lag recovery: stop accumulated drift before it becomes visible wobble.
	if angleDeg > Settings.MaxLagDegrees then
		smoothedRotation = realCFrame.Rotation
	end

	-- Smoothstep: heavy smoothing on tiny shakes, fast response on real turns.
	local rawT = math.clamp(angleDeg / Settings.JitterThreshold, 0, 1)
	local smoothT = rawT * rawT * (3 - 2 * rawT)

	local currentSpeed = Settings.BaseSmooth
		+ (Settings.FastSmooth - Settings.BaseSmooth) * smoothT
	local alpha = 1 - math.exp(-currentSpeed * safeDt)

	-- Slerp keeps the rotation orthonormal (plain Lerp can slowly degrade it).
	smoothedRotation = smoothedRotation:Slerp(realCFrame.Rotation, alpha)

	local dist = (realCFrame.Position - camera.Focus.Position).Magnitude
	if dist < Settings.FirstPersonDist then
		camera.CFrame = CFrame.new(camera.CFrame.Position) * smoothedRotation
	else
		camera.CFrame = CFrame.new(camera.Focus.Position) * smoothedRotation
			* CFrame.new(0, 0, dist)
	end

	lastAppliedPos = camera.CFrame.Position
end)
