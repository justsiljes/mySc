local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

-- مرجع إعدادات اللاعب (للتوضيح والموازنة مع استجابة اليد)
-- DPI: 250 | Roblox Sensitivity: 1.67 | Sens Multiplier: 0.17
local Settings = {
	ToggleKey = Enum.KeyCode.K,        -- زر التشغيل
	MaxDuration = 0.48,                -- أقصى مدة تشغيل
	RequireShootToPull = true,         -- منع السحب إذا تم تفعيل الماكرو ولم يحدث إطلاق
	NoShootGraceWindow = 0.12,         -- مهلة قصيرة جداً لانتظار الإطلاق بعد K
	StopOnShoot = true,                -- إطفاء تلقائي بعد الإطلاق
	ShootReleaseDelay = 0.04,          -- مهلة خروج الطلقة قبل الإطفاء

	-- إعدادات الدقة والنعومة (توازن بين قوة الوصول للرأس في القريب ومنع الشد القسري داخله)
	BaseAssist = 0.135,                -- سحب أساسي متوازن
	AssistStrength = 0.80,             -- استجابة متوازنة مع حركة اليد
	CloseRangeMagnet = 0.055,          -- جذب خفيف يمنع عودة السحب المفاجئ في القريب
	NearDistanceThreshold = 20,        -- مسافة بداية موازنة القريب (بالستود)
	NearDistanceScale = 0.62,          -- يحافظ على قوة الوصول للرأس دون مبالغة
	RampUpTime = 0.085,                -- تدرج بداية ناعم
	MinMouseMove = 0.04,               -- حساسية مناسبة للحركات الدقيقة على حساسية منخفضة
	HandSmoothness = 0.42,             -- تنعيم عالٍ لمنع الارتعاش في الطلقات السريعة
	BaseComfortRadius = 15,            -- نصف قطر الراحة الأساسي في المسافات المتوسطة والبعيدة
	MaxCloseComfortRadius = 34,        -- توسع منطقة الراحة في القريب لتغطي حجم الرأس الكبير على الشاشة
	ComfortFactor = 0.24,              -- تهدئة الشد القسري بمجرد دخول المؤشر على الرأس
	DirectionalAssistWeight = 0.58,    -- الاعتماد على اتجاه حركة اليد الفعلية

	-- إعدادات نقطة الإصابة وتفادي ضياع الطلقات
	HeadHeightRatio = 0.21,            -- منتصف الرأس أو فوقه بقليل نسبةً لارتفاع الرأس
	PredictionFactor = 0.0,            -- 0 للأسلحة الفورية (Raycast)

	-- إعدادات البحث والتوافق مع FOV 84 وحركة الماوس
	FOVRadius = 115,                   -- نصف قطر دائرة الالتقاط حول الماوس بالبكسل
	MaxDistance = 552,                 -- أقصى مسافة للهدف
	TargetPart = "Head",               -- الجزء المستهدف
	TeamCheck = false,                 -- تجاهل لاعبي نفس الفريق
	ShowFOVCircle = false              -- إظهار دائرة بصرية تتحرك مع الماوس وتراعي IgnoreGuiInset
}

local isActive = false
local activationTime = 0
local shootPressedTime = nil
local shootStopTime = nil
local lockedTarget = nil
local lockedCharacter = nil
local smoothedHandAlpha = 0

local fovCircle = nil
local fovStroke = nil
if Settings.ShowFOVCircle then
	local gui = Instance.new("ScreenGui")
	gui.Name = "MouseFOVVisual"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.Parent = LocalPlayer:WaitForChild("PlayerGui")

	fovCircle = Instance.new("Frame")
	fovCircle.Size = UDim2.fromOffset(Settings.FOVRadius * 2, Settings.FOVRadius * 2)
	fovCircle.AnchorPoint = Vector2.new(0.5, 0.5)
	fovCircle.BackgroundTransparency = 1
	fovCircle.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = fovCircle

	fovStroke = Instance.new("UIStroke")
	fovStroke.Thickness = 1.5
	fovStroke.Color = Color3.fromRGB(255, 255, 255)
	fovStroke.Transparency = 0.55
	fovStroke.Parent = fovCircle
end

local function updateVisualState(locked)
	if not fovStroke then return end
	if locked then
		fovStroke.Color = Color3.fromRGB(0, 255, 120)
		fovStroke.Transparency = 0.2
	else
		fovStroke.Color = Color3.fromRGB(255, 255, 255)
		fovStroke.Transparency = 0.55
	end
end

local function stopAssist()
	isActive = false
	shootPressedTime = nil
	shootStopTime = nil
	lockedTarget = nil
	lockedCharacter = nil
	smoothedHandAlpha = 0
	updateVisualState(false)
end

local function getAimPosition(targetPart)
	local verticalOffset = Vector3.new(0, targetPart.Size.Y * Settings.HeadHeightRatio, 0)
	if Settings.PredictionFactor <= 0 then
		return targetPart.Position + verticalOffset
	end
	local velocity = targetPart.AssemblyLinearVelocity
	local horizontalVel = Vector3.new(velocity.X, velocity.Y * 0.2, velocity.Z)
	return targetPart.Position + verticalOffset + (horizontalVel * Settings.PredictionFactor)
end

local function isVisible(targetPart, targetCharacter)
	local origin = Camera.CFrame.Position
	local direction = targetPart.Position - origin

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = {LocalPlayer.Character, Camera}

	local result = workspace:Raycast(origin, direction, rayParams)
	return result and result.Instance:IsDescendantOf(targetCharacter)
end

local function getClosestPlayerToMouse()
	local closestPart = nil
	local closestChar = nil
	local shortestDistance = Settings.FOVRadius
	local mousePos = UserInputService:GetMouseLocation()

	for _, player in ipairs(Players:GetPlayers()) do
		if player == LocalPlayer then continue end
		if Settings.TeamCheck and player.Team == LocalPlayer.Team and player.Team ~= nil then continue end

		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local targetPart = character and character:FindFirstChild(Settings.TargetPart)

		if humanoid and humanoid.Health > 0 and targetPart then
			local worldDist = (targetPart.Position - Camera.CFrame.Position).Magnitude
			if worldDist <= Settings.MaxDistance then
				local aimPos = getAimPosition(targetPart)
				local screenPos, onScreen = Camera:WorldToViewportPoint(aimPos)
				if onScreen then
					local distFromMouse = (Vector2.new(screenPos.X, screenPos.Y) - mousePos).Magnitude
					if distFromMouse < shortestDistance and isVisible(targetPart, character) then
						shortestDistance = distFromMouse
						closestPart = targetPart
						closestChar = character
					end
				end
			end
		end
	end

	return closestPart, closestChar
end

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end

	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		if isActive then
			local now = os.clock()
			if not shootPressedTime then
				shootPressedTime = now
			end
			if Settings.StopOnShoot and not shootStopTime then
				shootStopTime = now + Settings.ShootReleaseDelay
			end
		end
		return
	end

	if input.KeyCode == Settings.ToggleKey then
		if isActive then
			stopAssist()
		else
			local target, char = getClosestPlayerToMouse()
			if target then
				lockedTarget = target
				lockedCharacter = char
				isActive = true
				shootPressedTime = nil
				shootStopTime = nil
				smoothedHandAlpha = 0
				activationTime = os.clock()
				updateVisualState(true)
			end
		end
	end
end)

RunService:BindToRenderStep("HandFlowAimAssist", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local mousePos = UserInputService:GetMouseLocation()

	if fovCircle then
		fovCircle.Position = UDim2.fromOffset(mousePos.X, mousePos.Y)
	end

	if not isActive then return end

	local now = os.clock()
	local elapsed = now - activationTime

	if elapsed >= Settings.MaxDuration then
		stopAssist()
		return
	end

	if Settings.RequireShootToPull and not shootPressedTime and elapsed >= Settings.NoShootGraceWindow then
		stopAssist()
		return
	end

	if shootStopTime and now >= shootStopTime then
		stopAssist()
		return
	end

	local humanoid = lockedCharacter and lockedCharacter:FindFirstChildOfClass("Humanoid")
	if not lockedTarget or not lockedTarget.Parent or not humanoid or humanoid.Health <= 0 or not isVisible(lockedTarget, lockedCharacter) then
		stopAssist()
		return
	end

	local aimPos = getAimPosition(lockedTarget)
	local screenPos, onScreen = Camera:WorldToViewportPoint(aimPos)
	if not onScreen then
		stopAssist()
		return
	end

	local target2D = Vector2.new(screenPos.X, screenPos.Y)
	local toTarget2D = target2D - mousePos
	local distFromMouse = toTarget2D.Magnitude

	local worldDist = (aimPos - Camera.CFrame.Position).Magnitude
	local dynamicDeadzone = math.clamp(95 / math.max(worldDist, 1), 1.0, 2.6)

	if distFromMouse <= dynamicDeadzone then
		stopAssist()
		return
	end

	local mouseDelta = UserInputService:GetMouseDelta()
	local moveSpeed = mouseDelta.Magnitude

	local rawHandAlpha = 0
	if moveSpeed >= Settings.MinMouseMove and distFromMouse > 0.001 then
		local moveDir = mouseDelta / moveSpeed
		local targetDir = toTarget2D / distFromMouse
		local directionalAlignment = math.clamp(moveDir:Dot(targetDir), 0, 1)
		local dirFactor = (1 - Settings.DirectionalAssistWeight) + (directionalAlignment * Settings.DirectionalAssistWeight)
		rawHandAlpha = ((moveSpeed * Settings.AssistStrength) / math.max(distFromMouse, 12)) * dirFactor
	end

	local smoothStep = math.clamp(Settings.HandSmoothness * 60 * dt, 0, 1)
	smoothedHandAlpha = smoothedHandAlpha + (rawHandAlpha - smoothedHandAlpha) * smoothStep

	local proximityFactor = math.clamp(1 - (distFromMouse / Settings.FOVRadius), 0, 1)
	local magnetAlpha = (proximityFactor ^ 1.35) * Settings.CloseRangeMagnet

	-- منطقة راحة ديناميكية: تتسع في القريب لتغطي حجم الرأس الكبير على الشاشة دون شد قسري للمنتصف
	local dynamicComfortRadius = math.clamp(420 / math.max(worldDist, 1), Settings.BaseComfortRadius, Settings.MaxCloseComfortRadius)
	local comfortScale = 1
	if distFromMouse <= dynamicComfortRadius then
		local t = math.clamp(distFromMouse / math.max(dynamicComfortRadius, 1), 0, 1)
		comfortScale = Settings.ComfortFactor + (1 - Settings.ComfortFactor) * t
	end

	local nearScale = 1
	if worldDist < Settings.NearDistanceThreshold then
		local distRatio = math.clamp(worldDist / math.max(Settings.NearDistanceThreshold, 1), 0, 1)
		nearScale = Settings.NearDistanceScale + (1 - Settings.NearDistanceScale) * distRatio
	end

	local ramp = math.clamp(elapsed / math.max(Settings.RampUpTime, 0.001), 0.25, 1)

	local combinedScale = comfortScale * nearScale
	local baseAlpha = (1 - math.exp(-Settings.BaseAssist * 60 * dt)) * combinedScale
	local totalAlpha = math.clamp((baseAlpha + smoothedHandAlpha * math.max(comfortScale, 0.45) + magnetAlpha * combinedScale) * ramp, 0, 0.48)

	local targetCFrame = CFrame.lookAt(Camera.CFrame.Position, aimPos)
	Camera.CFrame = Camera.CFrame:Lerp(targetCFrame, totalAlpha)
end)
