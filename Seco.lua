--!strict
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer

-- =========================
-- الإعدادات (حركة أهدأ وأكثر طبيعية)
-- =========================
local MAX_DISTANCE = 600
local FOV_RADIUS_PIXELS = 150
local TRACKING_SPEED = 14           -- سرعة متوسطة وهادئة لتجنب القفز المفاجئ
local IGNORE_TEAMMATES = true
local TARGET_PART_NAME = "Head"
local HEAD_Y_OFFSET = 0.16

-- معايرة الحساسية و DPI و Raw Accel
local MOUSE_DPI = 250
local REFERENCE_DPI = 800
local ROBLOX_SENSITIVITY = 1.67
local RAW_ACCEL_MULTIPLIER = 0.17

-- تنعيم ومنع الهزة قرب الهدف
local JITTER_DEADZONE_DEG = 0.65    -- تجاهل الاهتزازات الصغيرة جداً لمنع الرجفة
local SETTLE_ANGLE_DEG = 4.0        -- تهدئة الحركة عندما يصبح الفرق قريباً من الهدف
local MAX_DT = 0.05

-- الأزرار
local TOGGLE_KEY = Enum.KeyCode.K
local RESERVED_NOOP_KEY = Enum.KeyCode.P -- مسجل بدون أي وظيفة

-- الحالة
local isTrackingEnabled = false
local smoothedLook: Vector3? = nil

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
	return math.clamp(rawFactor * 2.4, 0.45, 1.35)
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

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessedEvent: boolean)
	if gameProcessedEvent then
		return
	end

	if input.KeyCode == TOGGLE_KEY then
		isTrackingEnabled = not isTrackingEnabled
		if not isTrackingEnabled then
			smoothedLook = nil
		end
	elseif input.KeyCode == RESERVED_NOOP_KEY then
		return
	end
end)

RunService:BindToRenderStep("SmoothHandLikeAim", Enum.RenderPriority.Camera.Value + 2, function(dt: number)
	local camera = getCamera()
	if not camera or not isTrackingEnabled then
		smoothedLook = nil
		return
	end

	local best = findBestTarget(camera)
	if not best then
		smoothedLook = nil
		return
	end

	local camPos = camera.CFrame.Position
	local desiredLook = (best.position - camPos).Unit
	local currentLook = smoothedLook or camera.CFrame.LookVector

	local dot = math.clamp(currentLook:Dot(desiredLook), -1, 1)
	local angleDeg = math.deg(math.acos(dot))

	-- تجاهل الاهتزازات الصغيرة جداً للحفاظ على استقرار الصورة
	if angleDeg <= JITTER_DEADZONE_DEG then
		camera.CFrame = CFrame.lookAt(camPos, camPos + currentLook)
		return
	end

	local safeDt = math.min(dt, MAX_DT)
	local speedMultiplier = getSensitivityFactor()

	-- تهدئة تدريجية عند الاقتراب من الهدف لتفادي التجاوز والهزة
	local settleFactor = 1.0
	if angleDeg < SETTLE_ANGLE_DEG then
		settleFactor = math.clamp(angleDeg / SETTLE_ANGLE_DEG, 0.25, 1.0)
	end

	local effectiveSpeed = TRACKING_SPEED * speedMultiplier * settleFactor
	local alpha = math.clamp(1 - math.exp(-effectiveSpeed * safeDt), 0, 1)

	local currentCF = CFrame.lookAt(camPos, camPos + currentLook)
	local targetCF = CFrame.lookAt(camPos, camPos + desiredLook)
	local nextLook = currentCF:Lerp(targetCF, alpha).LookVector.Unit

	smoothedLook = nextLook
	camera.CFrame = CFrame.lookAt(camPos, camPos + nextLook)
end)
