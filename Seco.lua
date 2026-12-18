local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

-- ============================================================================
-- إعدادات السكربت (متوافقة مع الحساسية المرجعية والماكرو الظاهر)
-- الحساسية المرجعية: DPI 250 | Roblox Sensitivity 1.67 | Sens Multiplier 0.17
-- ملاحظة: زر P خارجي ولا يؤدي أي وظيفة أو شرط داخل هذا السكربت.
-- ============================================================================
local Settings = {
	Enabled = true,
	TeamCheck = false,
	TargetPart = "Head",                 -- رأس الخصم (أو UpperTorso للجسم)

	-- خيار إظهار أو إخفاء دائرة مجال الالتقاط (FOV) على الشاشة
	ShowFOV = true,                      -- true لإظهار الدائرة | false لإخفائها
	FOVRadius = 130,                     -- نصف قطر دائرة الالتقاط بالبكسل
	MaxDistance = 600,                   -- المسافة القصوى على الشاشة لالتقاط الأهداف

	-- التبديل والتوقيتات المتوافقة مع الماكرو (K لمدة قصوى 0.20s بدون رايت كلك)
	ToggleKey = Enum.KeyCode.K,
	MaxActiveDuration = 0.20,            -- إيقاف تلقائي بعد 0.2 ثانية إذا لم يُطفأ
	ToggleDebounce = 0.04,               -- يلائم الفواصل الزمنية السريعة لنبضات K في الماكرو
	ShotFollowWindow = 0.08,             -- متابعة خفيفة بعد ضغطة الإطلاق (Left Button)

	-- نعومة واتساق الحركة مع اليد والهدف
	Smoothness = 12,                     -- كل ما زاد الرقم صار التوجيه أهدأ وأكثر نعومة
	MaxFrameBlend = 0.35,                -- سقف دمج مضبوط للحفاظ على مظهر طبيعي بدون هزات
	HandAlignmentWeight = 0.45           -- انسجام التوجيه مع اتجاه حركة الماوس
}

-- تنبيه التشغيل من Dola (يظهر مرة واحدة عند التشغيل)
game:GetService("StarterGui"):SetCore("SendNotification", {
	Title = "Dola: STEALTH AIM 🌑",
	Text = "الايم المخفي شغال (بدون رايت كلك)! استمتع بالمواجهة",
	Duration = 4
})

-- ============================================================================
-- دائرة الـ FOV الاختيارية (تتبع موقع الماوس ويمكن إظهارها أو إخفاؤها)
-- ============================================================================
local fovGui = Instance.new("ScreenGui")
fovGui.Name = "StealthAimFOVGui"
fovGui.IgnoreGuiInset = true
fovGui.ResetOnSpawn = false
fovGui.DisplayOrder = 10
fovGui.Parent = LocalPlayer:WaitForChild("PlayerGui")

local fovCircle = Instance.new("Frame")
fovCircle.Name = "FOVCircle"
fovCircle.Size = UDim2.fromOffset(Settings.FOVRadius * 2, Settings.FOVRadius * 2)
fovCircle.AnchorPoint = Vector2.new(0.5, 0.5)
fovCircle.BackgroundTransparency = 1
fovCircle.Visible = Settings.Enabled and Settings.ShowFOV
fovCircle.Parent = fovGui

local fovCorner = Instance.new("UICorner")
fovCorner.CornerRadius = UDim.new(1, 0)
fovCorner.Parent = fovCircle

local fovStroke = Instance.new("UIStroke")
fovStroke.Thickness = 1.5
fovStroke.Color = Color3.fromRGB(255, 255, 255)
fovStroke.Transparency = 0.45
fovStroke.Parent = fovCircle

local function refreshFOVVisual(isTracking)
	fovCircle.Size = UDim2.fromOffset(Settings.FOVRadius * 2, Settings.FOVRadius * 2)
	fovCircle.Visible = Settings.Enabled and Settings.ShowFOV
	if not fovCircle.Visible then return end

	if isTracking then
		fovStroke.Color = Color3.fromRGB(0, 255, 130)
		fovStroke.Transparency = 0.2
	else
		fovStroke.Color = Color3.fromRGB(255, 255, 255)
		fovStroke.Transparency = 0.45
	end
end

-- ============================================================================
-- حالة الجلسة والبحث عن الهدف
-- ============================================================================
local Session = {
	active = false,
	startedAt = 0,
	lastToggleAt = 0,
	lastShotAt = nil
}

local function stopSession()
	Session.active = false
	Session.startedAt = 0
	Session.lastShotAt = nil
	refreshFOVVisual(false)
end

local function GetClosestTarget(mousePos)
	local cam = workspace.CurrentCamera
	if not cam then return nil end

	local target = nil
	local maxScreenLimit = math.min(Settings.FOVRadius, Settings.MaxDistance)
	local shortestDist = maxScreenLimit

	for _, v in ipairs(Players:GetPlayers()) do
		if v ~= LocalPlayer and v.Character then
			local humanoid = v.Character:FindFirstChildOfClass("Humanoid")
			local part = v.Character:FindFirstChild(Settings.TargetPart)

			if humanoid and humanoid.Health > 0 and part and part:IsA("BasePart") then
				if Settings.TeamCheck and v.Team ~= nil and v.Team == LocalPlayer.Team then
					continue
				end

				local screenPos, onScreen = cam:WorldToViewportPoint(part.Position)
				if onScreen then
					local targetPos = Vector2.new(screenPos.X, screenPos.Y)
					local dist = (mousePos - targetPos).Magnitude

					if dist < shortestDist then
						target = part
						shortestDist = dist
					end
				end
			end
		end
	end

	return target
end

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed or not Settings.Enabled then return end

	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		if Session.active then
			Session.lastShotAt = os.clock()
		end
		return
	end

	if input.KeyCode == Settings.ToggleKey then
		local now = os.clock()
		if (now - Session.lastToggleAt) < Settings.ToggleDebounce then
			return
		end
		Session.lastToggleAt = now

		if Session.active then
			stopSession()
		else
			Session.active = true
			Session.startedAt = now
			Session.lastShotAt = nil
			refreshFOVVisual(true)
		end
	end
end)

-- ============================================================================
-- تحديث الكاميرا والـ FOV في كل إطار (بدون الاعتماد على الرايت كلك)
-- ============================================================================
RunService.RenderStepped:Connect(function(dt)
	local cam = workspace.CurrentCamera
	local mousePos = UserInputService:GetMouseLocation()

	refreshFOVVisual(Session.active)
	if fovCircle.Visible then
		fovCircle.Position = UDim2.fromOffset(mousePos.X, mousePos.Y)
	end

	if not Settings.Enabled or not cam or not Session.active then
		return
	end

	local now = os.clock()
	if (now - Session.startedAt) >= Settings.MaxActiveDuration then
		stopSession()
		return
	end

	local target = GetClosestTarget(mousePos)
	if target then
		local safeDt = math.min(dt, 0.05)
		local screenPos = cam:WorldToViewportPoint(target.Position)
		local toTarget2D = Vector2.new(screenPos.X, screenPos.Y) - mousePos

		local mouseDelta = UserInputService:GetMouseDelta()
		local handFactor = 1
		if mouseDelta.Magnitude > 0.02 and toTarget2D.Magnitude > 0.001 then
			local align = math.clamp(mouseDelta.Unit:Dot(toTarget2D.Unit), 0, 1)
			handFactor = (1 - Settings.HandAlignmentWeight) + (align * Settings.HandAlignmentWeight)
		end

		local shotBoost = 1
		if Session.lastShotAt and (now - Session.lastShotAt) <= Settings.ShotFollowWindow then
			shotBoost = 1.06
		end

		local baseAlpha = 1 - math.exp(-math.max(Settings.Smoothness, 0.1) * safeDt)
		local alpha = math.clamp(baseAlpha * (0.6 + 0.4 * handFactor) * shotBoost, 0, Settings.MaxFrameBlend)

		if alpha > 0 then
			local lookAt = CFrame.lookAt(cam.CFrame.Position, target.Position)
			cam.CFrame = cam.CFrame:Lerp(lookAt, alpha)
		end
	end
end)
