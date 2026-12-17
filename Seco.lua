local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

-- ============================================================================
-- 1. الإعدادات وحالة الجلسة (Settings & State Gate)
-- مرجع إعدادات اللاعب: DPI 250 | Roblox Sensitivity 1.67 | Sens Multiplier 0.17
-- مرجع FOV الخارجي: 84 (لا يتم تعديل Camera.FieldOfView داخل هذا السكربت)
-- تسلسل الماكرو المرجعي: p(21ms p / 1ms r) -> rc(10ms p / 10ms r) -> k(15ms p / 1ms r) -> lc(10ms p / 10ms r) -> rc(10ms p / 10ms r) -> p(10ms p / 1ms r)
-- ملاحظة: ضغط زر p موجود خارجياً ولا يؤدي أي وظيفة أو شرط أو تأثير داخل هذا السكربت.
-- ============================================================================
local Settings = {
	ToggleKey = Enum.KeyCode.K,        -- زر التبديل (تشغيل / إيقاف)
	MaxDuration = 0.20,                -- إيقاف تلقائي بعد 0.2 ثانية إذا لم يتم إطفاؤه مسبقاً
	FollowWindowAfterShot = 0.09,      -- متابعة قصيرة بعد الإطلاق لتقليل التأخر عند حركة الخصم
	PostShotBoostMultiplier = 1.14,    -- دعم خفيف بعد الإطلاق لمواكبة حركة الخصم
	RetriggerCooldown = 0.07,          -- منع التداخل اللحظي السريع عند التبديل
	RequireShootToPull = false,        -- السماح بالاستمرار بمجرد التفعيل دون اشتراط ضغطة إطلاق مسبقة
	NoShootGraceWindow = 0.20,         -- متوافق مع مدة التفعيل الكاملة 0.2 ثانية
	StopOnShoot = false,               -- الاستمرار طوال مدة التفعيل حتى 0.2 ثانية أو الإيقاف اليدوي

	-- موازنة سرعة اللحاق وتقليل التأخر عن موقع الخصم الحالي
	BaseAssist = 0.15,                 -- سحب أساسي أسرع قليلاً لملاحقة حركة الخصم قبل الإطلاق
	AssistStrength = 1.25,             -- استجابة أوضح مع حركة اليد
	CloseRangeMagnet = 0.025,          -- تثبيت خفيف جداً لتجنب السحب القسري أو الاهتزاز
	RampUpTime = 0.008,                -- وصول أسرع للاستجابة الفعالة عند بدء التتبع
	MinMouseMove = 0.02,               -- التقاط الحركات الدقيقة على حساسية منخفضة
	MaxHandMove = 11.5,                -- كبح طفرات اليد لمنع الهزات أو تجاوز الهدف
	HandSmoothness = 0.68,             -- تنعيم أسرع لتقليل التأخر خلف الخصم المتحرك
	SoftDeadzone = 0.45,               -- منطقة توقف ضيقة لمتابعة أدق عند تحرك الرأس
	ComfortRadius = 8,                 -- نطاق راحة مضبوط حول مركز الرأس
	ComfortFactor = 0.80,              -- إبقاء التوجيه متماسكاً قرب منتصف الرأس
	DirectionalAssistWeight = 0.35,    -- موازنة اتجاه حركة اليد مع السحب لتبدو الحركة طبيعية
	MaxTotalAlpha = 0.72,              -- سقف سحب مضبوط يواكب حركة الخصم دون قفزات مفرطة

	-- حالة البراشوت / الإطلاق من الأعلى نحو هدف على الأرض
	ParachuteHeightDiffThreshold = 14, -- فارق ارتفاع تقريبي يشير لكونك أعلى من الهدف (مثل البراشوت)
	ParachuteGroundLead = 0.012,       -- تعويض خفيف جداً ومضبوط لحركة الهدف على الأرض

	-- نقطة الإصابة والتنبؤ الخفيف المنضبط
	HeadHeightRatio = 0.05,            -- قريب جداً من منتصف الرأس لتفادي الخروج عنه
	PredictionFactor = 0.010,          -- توقع خفيف جداً لتقليل التأخر عند حركة الخصم

	-- البحث والرؤية
	FOVRadius = 130,                   -- نصف قطر الالتقاط حول موقع الماوس الفعلي
	MaxDistance = 600,                 -- أقصى مسافة للهدف
	TargetPart = "Head",               -- الجزء المستهدف
	TeamCheck = false,                 -- تجاهل لاعبي نفس الفريق
	ShowFOVCircle = false              -- إظهار دائرة بصرية حول الماوس تراعي IgnoreGuiInset
}

local State = {
	active = false,
	startTime = 0,
	lastEndTime = 0,
	shootTime = nil,
	targetPart = nil,
	targetCharacter = nil,
	smoothedHand = 0
}

-- ============================================================================
-- 2. المؤشر البصري الاختياري (Optional Cursor-Anchored FOV Visual)
-- ============================================================================
local fovFrame = nil
local fovStroke = nil

if Settings.ShowFOVCircle then
	local gui = Instance.new("ScreenGui")
	gui.Name = "MouseFOVOverlay"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.Parent = LocalPlayer:WaitForChild("PlayerGui")

	fovFrame = Instance.new("Frame")
	fovFrame.Size = UDim2.fromOffset(Settings.FOVRadius * 2, Settings.FOVRadius * 2)
	fovFrame.AnchorPoint = Vector2.new(0.5, 0.5)
	fovFrame.BackgroundTransparency = 1
	fovFrame.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = fovFrame

	fovStroke = Instance.new("UIStroke")
	fovStroke.Thickness = 1.5
	fovStroke.Color = Color3.fromRGB(255, 255, 255)
	fovStroke.Transparency = 0.55
	fovStroke.Parent = fovFrame
end

local function setVisualLock(isLocked)
	if not fovStroke then return end
	if isLocked then
		fovStroke.Color = Color3.fromRGB(0, 255, 120)
		fovStroke.Transparency = 0.2
	else
		fovStroke.Color = Color3.fromRGB(255, 255, 255)
		fovStroke.Transparency = 0.55
	end
end

local function clearState()
	if State.active then
		State.lastEndTime = os.clock()
	end
	State.active = false
	State.startTime = 0
	State.shootTime = nil
	State.targetPart = nil
	State.targetCharacter = nil
	State.smoothedHand = 0
	setVisualLock(false)
end

-- ============================================================================
-- 3. فحص الهدف والرؤية (Target & Raycast Visibility Check)
-- ============================================================================
local function isFromElevatedOrParachute(aimPos)
	local camPos = Camera.CFrame.Position
	local heightDiff = camPos.Y - aimPos.Y
	if heightDiff < Settings.ParachuteHeightDiffThreshold then
		return false
	end

	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum and (hum.FloorMaterial == Enum.Material.Air or hum:GetState() == Enum.HumanoidStateType.Freefall) then
		return true
	end

	return heightDiff >= (Settings.ParachuteHeightDiffThreshold + 12)
end

local function computeAimWorldPosition(part)
	local offset = Vector3.new(0, part.Size.Y * Settings.HeadHeightRatio, 0)
	local aimPos = part.Position + offset

	if Settings.PredictionFactor > 0 then
		local vel = part.AssemblyLinearVelocity
		local horizVel = Vector3.new(vel.X, 0, vel.Z)
		aimPos += horizVel * Settings.PredictionFactor
	end

	if isFromElevatedOrParachute(aimPos) and Settings.ParachuteGroundLead > 0 then
		local vel = part.AssemblyLinearVelocity
		local groundVel = Vector3.new(vel.X, 0, vel.Z)
		aimPos += groundVel * Settings.ParachuteGroundLead
	end

	return aimPos
end

local function hasLineOfSight(aimPos, character)
	local origin = Camera.CFrame.Position
	local delta = aimPos - origin
	if delta.Magnitude <= 0.001 then
		return true
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {LocalPlayer.Character, Camera}

	local hit = workspace:Raycast(origin, delta, params)
	return hit ~= nil and hit.Instance:IsDescendantOf(character)
end

local function findBestTargetNearMouse(mousePos)
	local bestPart = nil
	local bestChar = nil
	local bestScreenDist = Settings.FOVRadius

	for _, player in ipairs(Players:GetPlayers()) do
		if player == LocalPlayer then continue end
		if Settings.TeamCheck and player.Team ~= nil and player.Team == LocalPlayer.Team then continue end

		local char = player.Character
		local humanoid = char and char:FindFirstChildOfClass("Humanoid")
		local part = char and char:FindFirstChild(Settings.TargetPart)

		if humanoid and humanoid.Health > 0 and part then
			local worldDist = (part.Position - Camera.CFrame.Position).Magnitude
			if worldDist <= Settings.MaxDistance then
				local aimPos = computeAimWorldPosition(part)
				local screenPos, onScreen = Camera:WorldToViewportPoint(aimPos)
				if onScreen then
					local screenDist = (Vector2.new(screenPos.X, screenPos.Y) - mousePos).Magnitude
					if screenDist < bestScreenDist and hasLineOfSight(aimPos, char) then
						bestScreenDist = screenDist
						bestPart = part
						bestChar = char
					end
				end
			end
		end
	end

	return bestPart, bestChar
end

-- ============================================================================
-- 4. استقبال المدخلات وحماية التداخل (Input & Macro Guard)
-- زر p يُضغط خارجياً ولا يملك أي استجابة أو شرط هنا.
-- ============================================================================
UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end

	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		if State.active and not State.shootTime then
			State.shootTime = os.clock()
		end
		return
	end

	if input.KeyCode == Settings.ToggleKey then
		local now = os.clock()
		if State.active then
			if (now - State.startTime) >= Settings.RetriggerCooldown then
				clearState()
			end
		else
			if (now - State.lastEndTime) < Settings.RetriggerCooldown then
				return
			end

			local mousePos = UserInputService:GetMouseLocation()
			local part, char = findBestTargetNearMouse(mousePos)
			if part then
				State.active = true
				State.startTime = now
				State.shootTime = nil
				State.targetPart = part
				State.targetCharacter = char
				State.smoothedHand = 0
				setVisualLock(true)
			end
		end
	end
end)

-- ============================================================================
-- 5. حساب السحب الموحّد وتحديث الكاميرا (Unified Assist & Camera Update)
-- ============================================================================
local function computeAssistAlpha(dt, elapsed, now, mousePos, aimPos)
	local screenPos, onScreen = Camera:WorldToViewportPoint(aimPos)
	if not onScreen then
		return nil
	end

	local target2D = Vector2.new(screenPos.X, screenPos.Y)
	local delta2D = target2D - mousePos
	local dist2D = delta2D.Magnitude

	if dist2D <= Settings.SoftDeadzone then
		return 0
	end

	local mouseDelta = UserInputService:GetMouseDelta()
	local moveSpeed = mouseDelta.Magnitude
	local cappedSpeed = math.min(moveSpeed, Settings.MaxHandMove)

	local targetHand = 0
	if moveSpeed >= Settings.MinMouseMove and dist2D > 0.001 then
		local moveDir = mouseDelta / moveSpeed
		local aimDir = delta2D / dist2D
		local alignment = math.clamp(moveDir:Dot(aimDir), 0, 1)
		local dirWeight = (1 - Settings.DirectionalAssistWeight) + (alignment * Settings.DirectionalAssistWeight)
		targetHand = ((cappedSpeed * Settings.AssistStrength) / math.max(dist2D, 12)) * dirWeight
	end

	local smoothFactor = math.clamp(Settings.HandSmoothness * 60 * dt, 0, 1)
	State.smoothedHand += (targetHand - State.smoothedHand) * smoothFactor

	local comfortScale = 1
	if dist2D < Settings.ComfortRadius then
		local ratio = math.clamp(dist2D / math.max(Settings.ComfortRadius, 1), 0, 1)
		comfortScale = Settings.ComfortFactor + ((1 - Settings.ComfortFactor) * ratio)
	end

	local proximity = math.clamp(1 - (dist2D / math.max(Settings.FOVRadius, 1)), 0, 1)
	local magnet = (proximity ^ 1.5) * Settings.CloseRangeMagnet

	local ramp = math.clamp(elapsed / math.max(Settings.RampUpTime, 0.001), 0.65, 1)
	local base = (1 - math.exp(-Settings.BaseAssist * 60 * dt)) * comfortScale
	local hand = State.smoothedHand * math.max(comfortScale, 0.80)

	local postShotBoost = 1
	if State.shootTime and Settings.FollowWindowAfterShot > 0 then
		local sinceShot = now - State.shootTime
		if sinceShot >= 0 and sinceShot <= Settings.FollowWindowAfterShot then
			postShotBoost = Settings.PostShotBoostMultiplier
		end
	end

	return math.clamp((((base + hand + (magnet * comfortScale)) * ramp) * postShotBoost), 0, Settings.MaxTotalAlpha)
end

RunService:BindToRenderStep("RefactoredHandAimAssist", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local mousePos = UserInputService:GetMouseLocation()
	if fovFrame then
		fovFrame.Position = UDim2.fromOffset(mousePos.X, mousePos.Y)
	end

	if not State.active then
		return
	end

	local now = os.clock()
	local elapsed = now - State.startTime

	if elapsed >= Settings.MaxDuration then
		clearState()
		return
	end

	if Settings.RequireShootToPull and not State.shootTime and elapsed >= Settings.NoShootGraceWindow then
		clearState()
		return
	end

	if Settings.StopOnShoot and State.shootTime and (now - State.shootTime) >= 0.04 then
		clearState()
		return
	end

	local humanoid = State.targetCharacter and State.targetCharacter:FindFirstChildOfClass("Humanoid")
	if not State.targetPart or not State.targetPart.Parent or not humanoid or humanoid.Health <= 0 then
		clearState()
		return
	end

	local aimPos = computeAimWorldPosition(State.targetPart)
	if not hasLineOfSight(aimPos, State.targetCharacter) then
		clearState()
		return
	end

	local alpha = computeAssistAlpha(dt, elapsed, now, mousePos, aimPos)
	if alpha == nil then
		clearState()
		return
	end

	if alpha > 0 then
		local desiredCFrame = CFrame.lookAt(Camera.CFrame.Position, aimPos)
		Camera.CFrame = Camera.CFrame:Lerp(desiredCFrame, alpha)
	end
end)
