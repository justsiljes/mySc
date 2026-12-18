-- AntiJitter_LocalScript
-- Place: StarterPlayer > StarterPlayerScripts (LocalScript)
--
-- Purpose: smooths camera rotation to remove tiny walking/idle jitter.
-- It works alongside AimAssist_Main without conflict:
--   AntiJitter_Restore  -> Camera - 1
--   AimAssist_Main      -> Camera + 1   (target correction)
--   AntiJitter_Apply    -> Camera + 2   (smooth the final rotation)
--
-- It only writes rotation; it never changes CameraType and never binds K/P.

local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace  = game:GetService("Workspace")

local player = Players.LocalPlayer

-- ============================== CONFIG ==============================
local Settings = {
	Enabled          = true,
	BaseSmooth       = 26,    -- small-angle smoothing (lower = heavier/softer, higher = snappier)
	FastSmooth       = 140,    -- large-angle / real-turn response
	JitterThreshold  = 4,      -- degrees where the curve reaches FastSmooth
	FirstPersonDist  = 0.75,   -- below this focus distance, treat as first person
	MaxDt            = 0.05,   -- guard against frame spikes
}
-- ====================================================================

local realCFrame: CFrame? = nil
local smoothedRotation: CFrame? = nil
local lastCameraType: Enum.CameraType? = nil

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

-- 2. Apply the smoothed rotation after the AimAssist pass (Camera + 1).
RunService:BindToRenderStep("AntiJitter_Apply", Enum.RenderPriority.Camera.Value + 2, function(dt)
	local camera = currentCamera()
	if not Settings.Enabled or not camera then return end

	if not isPlayerAlive() or camera.CameraType == Enum.CameraType.Scriptable then
		resetState()
		lastCameraType = camera.CameraType
		return
	end

	-- A camera-type change starts fresh with no sudden pull.
	if lastCameraType ~= camera.CameraType then
		lastCameraType = camera.CameraType
		realCFrame = camera.CFrame
		smoothedRotation = realCFrame.Rotation
		return
	end

	realCFrame = camera.CFrame
	if not smoothedRotation then
		smoothedRotation = realCFrame.Rotation
		return
	end

	local safeDt = math.min(dt, Settings.MaxDt)

	-- Angle between the smoothed rotation and the real rotation this frame.
	local dot = math.clamp(
		smoothedRotation.LookVector:Dot(realCFrame.LookVector), -1, 1
	)
	local angleDeg = math.deg(math.acos(dot))

	-- Smoothstep: heavy smoothing on tiny shakes, fast response on real turns.
	local rawT = math.clamp(angleDeg / Settings.JitterThreshold, 0, 1)
	local smoothT = rawT * rawT * (3 - 2 * rawT)

	local currentSpeed = Settings.BaseSmooth
		+ (Settings.FastSmooth - Settings.BaseSmooth) * smoothT
	local alpha = 1 - math.exp(-currentSpeed * safeDt)

	smoothedRotation = smoothedRotation:Lerp(realCFrame.Rotation, alpha)

	-- Re-apply around the Focus point so walking/ Riding does not drift position.
	local dist = (realCFrame.Position - camera.Focus.Position).Magnitude
	if dist < Settings.FirstPersonDist then
		camera.CFrame = CFrame.new(camera.CFrame.Position) * smoothedRotation
	else
		camera.CFrame = CFrame.new(camera.Focus.Position) * smoothedRotation
			* CFrame.new(0, 0, dist)
	end
end)
