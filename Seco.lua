local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

-- ============================================================================
-- إعدادات موحدة ومتناسقة (الحساسية: DPI 250 | Sens 1.67 | Mult 0.17)
-- ملاحظة: زر P خارجي ولا يملك أي وظيفة أو شرط داخل هذا السكربت.
-- ============================================================================
local Config = {
	-- نظام التبديل والمدة
	ToggleKey = Enum.KeyCode.K,
	MaxActiveDuration = 0.20,          -- ينطفئ تلقائياً بعد 0.2 ثانية إذا لم يُطفأ يدوياً
	ToggleDebounce = 0.06,             -- منع التبديل المزدوج العرضي

	-- تتبع مستمر ومنسجم مع حركة اليد والهدف
	TargetPartName = "Head",
	HeadCenterOffsetRatio = 0.12,      -- قريب من منتصف الرأس
	FollowStrength = 0.22,             -- قوة متابعة مستمرة وناعمة دون توقف مفاجئ
	HandAlignmentWeight = 0.65,        -- انسجام قوي مع حركة يدك لتبدو الحركة طبيعية
	MaxFrameBlend = 0.34,              -- سقف دمج مضبوط لتفادي الهزة المبالغ فيها
	MinMouseDelta = 0.01,              -- التقاط حركة الماوس الدقيقة

	-- البحث والرؤية
	LockFOVPixels = 120,
	MaxTargetDistance = 550,
	IgnoreTeammates = false
}

local Session = {
	isEnabled = false,
	startedAt = 0,
	lastToggleAt = 0,
	targetPart = nil,
	targetCharacter = nil
}

local function resetSession()
	Session.isEnabled = false
	Session.startedAt = 0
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
		Session.targetPart = part
		Session.targetCharacter = char
	end
end)

RunService:BindToRenderStep("SmoothHandSyncedHeadTrack", Enum.RenderPriority.Camera.Value + 1, function(dt)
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
	local toTarget = aimPoint - camPos
	if toTarget.Magnitude <= 0.001 then
		return
	end

	local safeDt = math.min(dt, 0.05)
	local mouseDelta = UserInputService:GetMouseDelta()
	local moveMag = mouseDelta.Magnitude

	-- قياس مدى توافق حركة الماوس مع اتجاه الهدف على الشاشة
	local screenPt, onScreen = cam:WorldToViewportPoint(aimPoint)
	local handFactor = 1.0
	if onScreen and moveMag >= Config.MinMouseDelta then
		local mousePos = UserInputService:GetMouseLocation()
		local toTarget2D = Vector2.new(screenPt.X, screenPt.Y) - mousePos
		if toTarget2D.Magnitude > 0.001 then
			local alignment = math.clamp((mouseDelta.Unit):Dot(toTarget2D.Unit), 0, 1)
			handFactor = (1 - Config.HandAlignmentWeight) + (alignment * Config.HandAlignmentWeight)
		end
	end

	local blend = 1 - math.exp(-Config.FollowStrength * 60 * safeDt)
	local alpha = math.clamp(blend * (0.55 + 0.45 * handFactor), 0, Config.MaxFrameBlend)

	if alpha > 0 then
		local goalCFrame = CFrame.lookAt(camPos, aimPoint)
		cam.CFrame = cam.CFrame:Lerp(goalCFrame, alpha)
	end
end)
