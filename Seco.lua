local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local Settings = {
	ToggleKey = Enum.KeyCode.K, -- زر التشغيل
	MaxDuration = 0.45,         -- أقصى مدة تشغيل
	StopOnShoot = true,         -- إطفاء تلقائي بعد الإطلاق
	ShootReleaseDelay = 0.08,   -- مهلة قصيرة لضمان خروج الطلقة على الهدف
	
	-- إعدادات الدقة والنعومة (مطابقة لحركة اليد)
	BaseAssist = 0.22,          -- سحب أساسي خفيف وناعم
	AssistStrength = 0.55,      -- قوة المساعدة الإضافية مع حركة يدك
	MinMouseMove = 0.15,        -- أقل حركة ماوس لتفعيل المساعدة الإضافية
	HeadHeightRatio = 0.17,     -- فوق منتصف الرأس بقليل
	PredictionFactor = 0.038,   -- تنبؤ خفيف بحركة الهدف
	
	-- إعدادات البحث
	FOVRadius = 105,            -- نصف قطر دائرة الالتقاط حول الماوس بالبكسل
	MaxDistance = 552,
	TargetPart = "Head",
	TeamCheck = false,
	
	ShowFOVCircle = false        -- إظهار دائرة الـ FOV اللي تتحرك مع الماوس للتجربة
}

local isActive = false
local activationTime = 0
local shootStopTime = nil
local lockedTarget = nil
local lockedCharacter = nil

-- دائرة بصرية تتحرك مع الماوس توضح لك نطاق الالتقاط الفعلي
local fovCircle = nil
local fovStroke = nil
if Settings.ShowFOVCircle then
	local gui = Instance.new("ScreenGui")
	gui.Name = "MouseFOVVisual"
	gui.IgnoreGuiInset = true -- مهم جداً عشان يتطابق 100% مع GetMouseLocation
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
		fovStroke.Color = Color3.fromRGB(0, 255, 120) -- أخضر عند الإمساك بهدف
		fovStroke.Transparency = 0.2
	else
		fovStroke.Color = Color3.fromRGB(255, 255, 255) -- أبيض في الوضع العادي
		fovStroke.Transparency = 0.55
	end
end

local function stopAssist()
	isActive = false
	shootStopTime = nil
	lockedTarget = nil
	lockedCharacter = nil
	updateVisualState(false)
end

local function getAimPosition(targetPart)
	local verticalOffset = Vector3.new(0, targetPart.Size.Y * Settings.HeadHeightRatio, 0)
	local velocity = targetPart.AssemblyLinearVelocity
	local horizontalVel = Vector3.new(velocity.X, velocity.Y * 0.25, velocity.Z)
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

-- البحث عن أقرب لاعب لموقع الماوس الحالي (وليس منتصف الشاشة)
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
				-- WorldToViewportPoint يطابق إحداثيات GetMouseLocation بدقة حتى مع تغيير Camera.FieldOfView إلى 84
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
	
	if Settings.StopOnShoot and input.UserInputType == Enum.UserInputType.MouseButton1 then
		if isActive and not shootStopTime then
			shootStopTime = os.clock() + Settings.ShootReleaseDelay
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
				shootStopTime = nil
				activationTime = os.clock()
				updateVisualState(true)
			end
		end
	end
end)

RunService:BindToRenderStep("MouseFOVHandAimAssist", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local mousePos = UserInputService:GetMouseLocation()
	
	-- تحريك دائرة الـ FOV مع الماوس في كل إطار
	if fovCircle then
		fovCircle.Position = UDim2.fromOffset(mousePos.X, mousePos.Y)
	end

	if not isActive then return end

	local now = os.clock()
	if now - activationTime >= Settings.MaxDuration then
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

	-- حساب المسافة بين الرأس وموقع الماوس الفعلي
	local distFromMouse = (Vector2.new(screenPos.X, screenPos.Y) - mousePos).Magnitude

	-- منطقة توقف مضبوطة لـ FOV 84
	local worldDist = (aimPos - Camera.CFrame.Position).Magnitude
	local dynamicDeadzone = math.clamp(115 / math.max(worldDist, 1), 0.8, 3.2)

	if distFromMouse <= dynamicDeadzone then
		stopAssist()
		return
	end

	local mouseDelta = UserInputService:GetMouseDelta()
	local moveSpeed = mouseDelta.Magnitude
	
	local handAlpha = 0
	if moveSpeed >= Settings.MinMouseMove then
		handAlpha = (moveSpeed * Settings.AssistStrength) / math.max(distFromMouse, 10)
	end

	local baseAlpha = 1 - math.exp(-Settings.BaseAssist * 60 * dt)
	local totalAlpha = math.clamp(baseAlpha + handAlpha, 0, 0.55)

	local targetCFrame = CFrame.lookAt(Camera.CFrame.Position, aimPos)
	Camera.CFrame = Camera.CFrame:Lerp(targetCFrame, totalAlpha)
end)
