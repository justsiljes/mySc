local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

-- ============================================================================
-- إعدادات موحدة ومتناسقة (الحساسية: DPI 250 | Sens 1.67 | Mult 0.17 | FOV 84)
-- ملاحظة: زر P خارجي ولا يملك أي وظيفة أو شرط داخل هذا السكربت.
-- ============================================================================
local Config = {
	-- نظام التبديل والمدة
	ToggleKey = Enum.KeyCode.K,
	MaxActiveDuration = 0.20,          -- ينطفئ تلقائياً بعد 0.2 ثانية إذا لم يُطفأ يدوياً
	ToggleDebounce = 0.06,             -- منع التبديل المزدوج العرضي خلال أجزاء الألف من الثانية

	-- التوجيه نحو الرأس ومنع الهزات والارتداد
	TargetPartName = "Head",
	HeadCenterOffsetRatio = 0.10,      -- قريب من منتصف الرأس لتوجيه متوازن
	DeadzoneDegrees = 0.45,            -- إيقاف التوجيه الدقيق عند اقتراب الزاوية جداً لتفادي الارتداد
	MaxAngularSpeedDegPerSec = 145,    -- أقصى سرعة زاوية بالدرجات/ثانية للحفاظ على مظهر طبيعي
	SmoothnessResponsiveness = 11.5,   -- سرعة استجابة ناعمة ومستقرة بدون هزات قوية
	MouseInfluenceWeight = 0.35,       -- انسجام خفيف مع حركة اليد لتبدو الحركة طبيعية

	-- البحث والرؤية
	LockFOVPixels = 120,
	MaxTargetDistance = 550,
	IgnoreTeammates = false
}

local Session = {
	isEnabled = false,
	startedAt = 0,
	lastToggleAt = 0,
	currentAngularVel = 0,
	targetPart = nil,
	targetCharacter = nil
}

local function resetSession()
	Session.isEnabled = false
	Session.startedAt = 0
	Session.currentAngularVel = 0
	Session.targetPart = nil
	Session.targetCharacter = nil
end

local function getAimWorldPoint(part)
	return part.Position + Vector3.new(0, part.Size.Y * Config.HeadCenterOffsetRatio, 0)
end

local function isTargetVisible(aimPoint, character)
	local cam = workspace.CurrentCamera
	if not cam then return false end

	local origin = cam.CFrame.Position
	local direction = aimPoint - origin
	if direction.Magnitude <= 0.001 then
		return true
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = {LocalPlayer.Character, cam}

	local result = workspace:Raycast(origin, direction, rayParams)
	return result ~= nil and result.Instance:IsDescendantOf(character)
end

local function acquireTarget(cursorPos)
	local cam = workspace.CurrentCamera
	if not cam then return nil, nil end

	local chosenPart = nil
	local chosenChar = nil
	local closestDist = Config.LockFOVPixels

	for _, plr in ipairs(Players:GetPlayers()) do
		if plr == LocalPlayer then continue end
		if Config.IgnoreTeammates and plr.Team ~= nil and plr.Team == LocalPlayer.Team then continue end

		local char = plr.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local part = char and char:FindFirstChild(Config.TargetPartName)

		if hum and hum.Health > 0 and part and part:IsA("BasePart") then
			local distWorld = (part.Position - cam.CFrame.Position).Magnitude
			if distWorld <= Config.MaxTargetDistance then
				local aimPoint = getAimWorldPoint(part)
				local screenPt, visibleOnScreen = cam:WorldToViewportPoint(aimPoint)
				if visibleOnScreen then
					local screenDist = (Vector2.new(screenPt.X, screenPt.Y) - cursorPos).Magnitude
					if screenDist <= closestDist and isTargetVisible(aimPoint, char) then
						closestDist = screenDist
						chosenPart = part
						chosenChar = char
					end
				end
			end
		end
	end

	return chosenPart, chosenChar
end

-- حساب الزاوية الموقعة بين الاتجاه الحالي والاتجاه المطلوب حول محور معين
local function signedAngleBetween(fromVec, toVec, axisVec)
	local f = fromVec.Unit
	local t = toVec.Unit
	local dotVal = math.clamp(f:Dot(t), -1, 1)
	local angleDeg = math.deg(math.acos(dotVal))
	local crossVal = f:Cross(t)
	local sign = crossVal:Dot(axisVec) >= 0 and 1 or -1
	return angleDeg * sign, angleDeg
end

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end
	if input.KeyCode ~= Config.ToggleKey then return end

	local now = os.clock()
	if (now - Session.lastToggleAt) < Config.ToggleDebounce then
		return
	end
	Session.lastToggleAt = now

	if Session.isEnabled then
		resetSession()
		return
	end

	local cursorPos = UserInputService:GetMouseLocation()
	local part, char = acquireTarget(cursorPos)
	if part and char then
		Session.isEnabled = true
		Session.startedAt = now
		Session.currentAngularVel = 0
		Session.targetPart = part
		Session.targetCharacter = char
	end
end)

RunService:BindToRenderStep("CleanNaturalHeadAim", Enum.RenderPriority.Camera.Value + 1, function(dt)
	if not Session.isEnabled then
		return
	end

	local cam = workspace.CurrentCamera
	if not cam then
		resetSession()
		return
	end

	local now = os.clock()
	if (now - Session.startedAt) >= Config.MaxActiveDuration then
		resetSession()
		return
	end

	local char = Session.targetCharacter
	local part = Session.targetPart
	local hum = char and char:FindFirstChildOfClass("Humanoid")

	if not char or not part or not part.Parent or not hum or hum.Health <= 0 then
		resetSession()
		return
	end

	local aimPoint = getAimWorldPoint(part)
	if not isTargetVisible(aimPoint, char) then
		resetSession()
		return
	end

	local camPos = cam.CFrame.Position
	local desiredLook = aimPoint - camPos
	if desiredLook.Magnitude <= 0.001 then
		return
	end
	desiredLook = desiredLook.Unit

	local currentLook = cam.CFrame.LookVector
	local totalAngleDeg = math.deg(math.acos(math.clamp(currentLook:Dot(desiredLook), -1, 1)))

	if totalAngleDeg <= Config.DeadzoneDegrees then
		Session.currentAngularVel = 0
		return
	end

	local safeDt = math.min(dt, 0.05)

	-- تحريك أفقي حول المحور العلوي للعالم لتجنب دوران الكاميرا المائل والاهتزاز العمودي العنيف
	local horizFrom = Vector3.new(currentLook.X, 0, currentLook.Z)
	local horizTo = Vector3.new(desiredLook.X, 0, desiredLook.Z)

	local updatedCFrame = cam.CFrame

	if horizFrom.Magnitude > 0.0001 and horizTo.Magnitude > 0.0001 then
		local signedYaw, _ = signedAngleBetween(horizFrom, horizTo, Vector3.yAxis)
		local mouseDelta = UserInputService:GetMouseDelta()
		local handBias = math.clamp(-mouseDelta.X * Config.MouseInfluenceWeight, -12, 12)

		local desiredYawSpeed = math.clamp((signedYaw / math.max(safeDt, 0.001)) * 0.45 + handBias, -Config.MaxAngularSpeedDegPerSec, Config.MaxAngularSpeedDegPerSec)
		local blend = 1 - math.exp(-Config.SmoothnessResponsiveness * safeDt)
		Session.currentAngularVel += (desiredYawSpeed - Session.currentAngularVel) * blend

		local stepYawDeg = Session.currentAngularVel * safeDt
		if math.abs(stepYawDeg) > math.abs(signedYaw) then
			stepYawDeg = signedYaw
			Session.currentAngularVel = 0
		end

		updatedCFrame = CFrame.new(camPos) * CFrame.fromAxisAngle(Vector3.yAxis, math.rad(stepYawDeg)) * updatedCFrame.Rotation
	end

	-- تعديل ارتفاع ناعم ومحدود نحو مستوى الرأس دون قفزات
	local currentPitch = math.asin(math.clamp(updatedCFrame.LookVector.Y, -1, 1))
	local targetPitch = math.asin(math.clamp(desiredLook.Y, -1, 1))
	local pitchDiffDeg = math.deg(targetPitch - currentPitch)

	if math.abs(pitchDiffDeg) > Config.DeadzoneDegrees then
		local maxPitchStep = Config.MaxAngularSpeedDegPerSec * 0.55 * safeDt
		local pitchBlend = 1 - math.exp(-Config.SmoothnessResponsiveness * 0.8 * safeDt)
		local pitchStepDeg = math.clamp(pitchDiffDeg * pitchBlend, -maxPitchStep, maxPitchStep)

		local rightAxis = updatedCFrame.RightVector
		updatedCFrame = CFrame.new(camPos) * CFrame.fromAxisAngle(rightAxis, math.rad(pitchStepDeg)) * updatedCFrame.Rotation
	end

	cam.CFrame = updatedCFrame
end)
