--!strict
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer

-- =========================
-- الإعدادات
-- =========================
local MAX_DISTANCE = 600
local FOV_RADIUS_PIXELS = 160
local TRACKING_SPEED = 15           -- سرعة هادئة وموزونة لتقليل المظهر الميكانيكي
local MANUAL_OVERRIDE_WEIGHT = 0.25 -- تخفيف تدخل السكربت أثناء تحريكك القوي للماوس
local IGNORE_TEAMMATES = false
local TARGET_PART_NAME = "Head"
local HEAD_Y_OFFSET = 0.14
local PREDICTION_FACTOR = 0.05

-- معايرة الحساسية و DPI و Raw Accel
local MOUSE_DPI = 250
local REFERENCE_DPI = 800
local ROBLOX_SENSITIVITY = 1.67
local RAW_ACCEL_MULTIPLIER = 0.17

-- تنعيم ومنع الهزة
local DEADZONE_DEG = 0.75           -- تجاهل الاهتزازات الصغيرة لتفادي المظهر المصطنع
local MAX_STEP_DEG = 8.0            -- حد أقصى للانتقال في الفريم الواحد لتجنب القفزات المفضوحة
local MAX_DT = 0.05

-- الأزرار
local TOGGLE_KEY = Enum.KeyCode.K
local RESERVED_NOOP_KEY = Enum.KeyCode.P -- مسجل بدون أي وظيفة

-- الحالة
local isTrackingEnabled = false
local manualMouseDelta = Vector2.zero
local lastManualMoveTime = 0

local function getCamera(): Camera?
	return Workspace.CurrentCamera
end

local function isPlayerKnocked(character: Model, humanoid: Humanoid): boolean
	if humanoid.Health <= 0 then
		return true
	end

	if character:GetAttribute("Knocked") == true
		or character:GetAttribute("Downed") == true
		or character:GetAttribute("IsDown") == true then
		return true
	end

	local knockedValue = character:FindFirstChild("Knocked")
		or character:FindFirstChild("Downed")
		or character:FindFirstChild("IsDown")
	if knockedValue and knockedValue:IsA("BoolValue") and knockedValue.Value == true then
		return true
	end

	if humanoid.PlatformStand then
		return true
	end

	return false
end

local function getSensitivityFactor(): number
	local dpiRatio = MOUSE_DPI / REFERENCE_DPI
	local rawFactor = dpiRatio * ROBLOX_SENSITIVITY * RAW_ACCEL_MULTIPLIER
	return math.clamp(rawFactor * 2.5, 0.55, 1.5)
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
		if targetPart.Name == "Head" then
			pos += Vector3.new(0, HEAD_Y_OFFSET, 0)
		end

		local velocity = targetPart.AssemblyLinearVelocity
		if velocity.Magnitude > 1.0 then
			pos += velocity * PREDICTION_FACTOR
		end

		local distance = (pos - camPos).Magnitude
		if distance <= MAX_DISTANCE and distance > 0.05 then
			local screenPoint, onScreen = camera:WorldToViewportPoint(pos)
			if onScreen and screenPoint.Z > 0 then
				local screenPos2D = Vector2.new(screenPoint.X, screenPoint.Y)
				local fovDist = (screenPos2D - screenCenter).Magnitude

				if fovDist <= FOV_RADIUS_PIXELS and hasLineOfSight(camPos, pos, character) then
					local score = fovDist + (distance * 0.2)
					if score < bestScore then
						bestScore = score
						bestTarget = { character = character, position = pos }
					end
				end
			end
		end
	end

	return bestTarget
end

UserInputService.InputChanged:Connect(function(input: InputObject, gameProcessedEvent: boolean)
	if gameProcessedEvent then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseMovement then
		manualMouseDelta = input.Delta
		lastManualMoveTime = os.clock()
	end
end)

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessedEvent: boolean)
	if gameProcessedEvent then
		return
	end

	if input.KeyCode == TOGGLE_KEY then
		isTrackingEnabled = not isTrackingEnabled
	elseif input.KeyCode == RESERVED_NOOP_KEY then
		return
	end
end)

RunService:BindToRenderStep("NaturalBalancedAim", Enum.RenderPriority.Camera.Value + 2, function(dt: number)
	local camera = getCamera()
	if not camera or not isTrackingEnabled then
		return
	end

	local best = findBestTarget(camera)
	if not best then
		return
	end

	local currentCF = camera.CFrame
	local camPos = currentCF.Position
	local desiredCF = CFrame.lookAt(camPos, best.position)

	local dot = math.clamp(currentCF.LookVector:Dot(desiredCF.LookVector), -1, 1)
	local angleDeg = math.deg(math.acos(dot))

	if angleDeg <= DEADZONE_DEG or angleDeg < 1e-4 then
		return
	end

	local safeDt = math.min(dt, MAX_DT)
	local speedMultiplier = getSensitivityFactor()

	-- إذا كان اللاعب يحرك الماوس بقوة حالياً، نخفف شد السكربت لتجنب الهزة المتضاربة
	local recentManualMove = (os.clock() - lastManualMoveTime) < 0.08 and manualMouseDelta.Magnitude > 1.5
	if recentManualMove then
		speedMultiplier *= MANUAL_OVERRIDE_WEIGHT
	end

	local alpha = math.clamp(1 - math.exp(-TRACKING_SPEED * speedMultiplier * safeDt), 0, 1)
	local maxAlphaByAngle = math.clamp(MAX_STEP_DEG / math.max(angleDeg, 0.001), 0, 1)
	local finalAlpha = math.min(alpha, maxAlphaByAngle)

	-- Slerp يحافظ على استقرار الدوران دون تشويه أو اهتزاز حاد
	local nextRot = currentCF.Rotation:Slerp(desiredCF.Rotation, finalAlpha)
	camera.CFrame = CFrame.new(camPos) * nextRot
	manualMouseDelta = Vector2.zero
end)
