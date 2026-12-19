--!strict
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer

-- =========================
-- الإعدادات العامة والتتبع
-- =========================
local MAX_DISTANCE = 600
local FOV_RADIUS_PIXELS = 135
local BASE_SMOOTHNESS = 12
local IGNORE_TEAMMATES = false
local TARGET_PART_NAME = "Head" -- يمكنك تغييرها إلى "HumanoidRootPart" أو "UpperTorso"

-- =========================
-- معايرة الحساسية و DPI و Raw Accel
-- =========================
local MOUSE_DPI = 250
local REFERENCE_DPI = 800
local ROBLOX_SENSITIVITY = 1.67
local RAW_ACCEL_MULTIPLIER = 0.17

-- =========================
-- إعدادات التنعيم الطبيعي (Anti-Jitter / Slerp)
-- =========================
local JITTER_BASE_SMOOTH = 18
local JITTER_FAST_SMOOTH = 220
local JITTER_THRESHOLD_DEG = 4
local MAX_LAG_DEGREES = 12
local POSITION_RESET_STUDS = 8
local FIRST_PERSON_DIST = 0.75
local MAX_DT = 0.05

-- =========================
-- الأزرار
-- =========================
local TOGGLE_KEY = Enum.KeyCode.K
local RESERVED_NOOP_KEY = Enum.KeyCode.P -- مسجل بدون أي وظيفة

-- =========================
-- الحالة الداخلية
-- =========================
local isTrackingEnabled = false
local smoothedRotation: CFrame? = nil
local lastCameraType: Enum.CameraType? = nil
local lastAppliedPos: Vector3? = nil

local function getCamera(): Camera?
	return Workspace.CurrentCamera
end

local function isPlayerAlive(targetPlayer: Player): boolean
	local character = targetPlayer.Character
	if not character then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return false
	end
	return humanoid.Health > 0 and humanoid:GetState() ~= Enum.HumanoidStateType.Dead
end

local function isPlayerKnocked(character: Model, humanoid: Humanoid): boolean
	if humanoid.Health <= 0 then
		return true
	end

	-- التحقق عبر Attributes الشائعة لحالة النوك
	if character:GetAttribute("Knocked") == true
		or character:GetAttribute("Downed") == true
		or character:GetAttribute("IsDown") == true then
		return true
	end

	-- التحقق عبر BoolValue داخل الشخصية
	local knockedValue = character:FindFirstChild("Knocked")
		or character:FindFirstChild("Downed")
		or character:FindFirstChild("IsDown")
	if knockedValue and knockedValue:IsA("BoolValue") and knockedValue.Value == true then
		return true
	end

	-- التحقق من السقوط الفيزيائي
	if humanoid.PlatformStand then
		return true
	end

	return false
end

local function resetCameraSmoothingState()
	smoothedRotation = nil
	lastAppliedPos = nil
end

local function getSensitivityScale(): number
	local dpiFactor = MOUSE_DPI / REFERENCE_DPI
	return math.clamp(dpiFactor * ROBLOX_SENSITIVITY * RAW_ACCEL_MULTIPLIER, 0.05, 2.0)
end

local function hasLineOfSight(origin: Vector3, targetPos: Vector3, targetCharacter: Model): boolean
	local direction = targetPos - origin
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude

	local ignoreList: { Instance } = { targetCharacter }
	if player.Character then
		table.insert(ignoreList, player.Character)
	end
	params.FilterDescendantsInstances = ignoreList

	local result = Workspace:Raycast(origin, direction, params)
	return result == nil
end

local function findBestTarget(camera: Camera): { character: Model, position: Vector3 }?
	local viewportSize = camera.ViewportSize
	local screenCenter = Vector2.new(viewportSize.X * 0.5, viewportSize.Y * 0.5)
	local camPos = camera.CFrame.Position

	local bestTarget: { character: Model, position: Vector3 }? = nil
	local bestScore = math.huge

	for _, otherPlayer in ipairs(Players:GetPlayers()) do
		if otherPlayer == player then
			continue
		end

		if IGNORE_TEAMMATES and player.Team ~= nil and otherPlayer.Team == player.Team then
			continue
		end

		local character = otherPlayer.Character
		if not character then
			continue
		end

		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid or isPlayerKnocked(character, humanoid) then
			continue
		end

		local targetPart = character:FindFirstChild(TARGET_PART_NAME)
			or character:FindFirstChild("HumanoidRootPart")
			or character.PrimaryPart

		if not (targetPart and targetPart:IsA("BasePart")) then
			continue
		end

		local pos = targetPart.Position
		local distance = (pos - camPos).Magnitude

		if distance <= MAX_DISTANCE and distance > 0.01 then
			local screenPoint, onScreen = camera:WorldToViewportPoint(pos)
			if onScreen and screenPoint.Z > 0 then
				local screenPos2D = Vector2.new(screenPoint.X, screenPoint.Y)
				local fovDist = (screenPos2D - screenCenter).Magnitude

				if fovDist <= FOV_RADIUS_PIXELS then
					if hasLineOfSight(camPos, pos, character) then
						local score = fovDist + (distance * 0.35)
						if score < bestScore then
							bestScore = score
							bestTarget = { character = character, position = pos }
						end
					end
				end
			end
		end
	end

	return bestTarget
end

local function applyCameraRotation(camera: Camera, targetRotation: CFrame)
	local dist = (camera.CFrame.Position - camera.Focus.Position).Magnitude
	if dist < FIRST_PERSON_DIST then
		camera.CFrame = CFrame.new(camera.CFrame.Position) * targetRotation.Rotation
	else
		camera.CFrame = CFrame.new(camera.Focus.Position) * targetRotation.Rotation * CFrame.new(0, 0, dist)
	end
end

-- إعادة ضبط حالة التنعيم عند تغيير الشخصية أو موتها
local function hookCharacter(character: Model)
	resetCameraSmoothingState()
	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid then
		humanoid.Died:Connect(resetCameraSmoothingState)
	end
end

if player.Character then
	hookCharacter(player.Character)
end
player.CharacterAdded:Connect(hookCharacter)

-- التحكم بالأزرار: K للتبديل، P مقروء بدون أي وظيفة
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessedEvent: boolean)
	if gameProcessedEvent then
		return
	end

	if input.KeyCode == TOGGLE_KEY then
		isTrackingEnabled = not isTrackingEnabled
		if not isTrackingEnabled then
			resetCameraSmoothingState()
		end
	elseif input.KeyCode == RESERVED_NOOP_KEY then
		return
	end
end)

-- حلقة التتبع والتنعيم الموحدة في فريم واحد دون تعارض
RunService:BindToRenderStep("UnifiedTargetTracker", Enum.RenderPriority.Camera.Value + 1, function(dt: number)
	local camera = getCamera()
	if not camera then
		return
	end

	if not isTrackingEnabled or not isPlayerAlive(player) or camera.CameraType == Enum.CameraType.Scriptable then
		resetCameraSmoothingState()
		lastCameraType = camera.CameraType
		return
	end

	if lastCameraType ~= camera.CameraType then
		lastCameraType = camera.CameraType
		smoothedRotation = camera.CFrame.Rotation
		lastAppliedPos = camera.CFrame.Position
		return
	end

	local currentCFrame = camera.CFrame
	if not smoothedRotation then
		smoothedRotation = currentCFrame.Rotation
		lastAppliedPos = currentCFrame.Position
		return
	end

	-- إعادة مزامنة عند الانتقال المفاجئ أو الـ Respawn
	if lastAppliedPos and (currentCFrame.Position - lastAppliedPos).Magnitude > POSITION_RESET_STUDS then
		smoothedRotation = currentCFrame.Rotation
		lastAppliedPos = currentCFrame.Position
	end

	local best = findBestTarget(camera)
	if not best then
		smoothedRotation = currentCFrame.Rotation
		lastAppliedPos = currentCFrame.Position
		return
	end

	local safeDt = math.min(dt, MAX_DT)
	local sensScale = getSensitivityScale()

	-- حساب اتجاه الهدف مع مراعاة الحساسية
	local desiredLook = CFrame.lookAt(currentCFrame.Position, best.position)
	local aimAlpha = math.clamp(1 - math.exp(-BASE_SMOOTHNESS * sensScale * safeDt), 0, 1)
	local aimedRotation = currentCFrame.Rotation:Slerp(desiredLook.Rotation, aimAlpha)

	-- حساب زاوية الفرق لتطبيق Smoothstep وتفادي الاهتزاز والانحراف
	local dot = math.clamp(smoothedRotation.LookVector:Dot(aimedRotation.LookVector), -1, 1)
	local angleDeg = math.deg(math.acos(dot))

	if angleDeg > MAX_LAG_DEGREES then
		smoothedRotation = aimedRotation
	end

	local rawT = math.clamp(angleDeg / JITTER_THRESHOLD_DEG, 0, 1)
	local smoothT = rawT * rawT * (3 - 2 * rawT)
	local jitterSpeed = JITTER_BASE_SMOOTH + (JITTER_FAST_SMOOTH - JITTER_BASE_SMOOTH) * smoothT
	local jitterAlpha = math.clamp(1 - math.exp(-jitterSpeed * safeDt), 0, 1)

	smoothedRotation = smoothedRotation:Slerp(aimedRotation, jitterAlpha)
	applyCameraRotation(camera, smoothedRotation)
	lastAppliedPos = camera.CFrame.Position
end)
