local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local Settings = {
	ToggleKey = Enum.KeyCode.K, -- زر التشغيل
	MaxDuration = 0.65,         -- مدة أطول شوي عشان تلحق تكمل السحبة بيدك
	StopOnShoot = true,         -- إطفاء تلقائي بعد الإطلاق
	ShootReleaseDelay = 0.08,   -- مهلة خروج الطلقة قبل الإطفاء
	
	-- إعدادات السحب والنعومة (محسوسة وتماثل حركة اليد)
	BaseAssist = 0.22,          -- سحب أساسي واضح وناعم (كان 0.10 وضعيف)
	AssistStrength = 0.55,      -- استجابة أسرع مع تحريك يدك للماوس
	MinMouseMove = 0.15,        -- حساسية أعلى لأقل حركة من يدك
	HeadHeightRatio = 0.08,     -- فوق منتصف الرأس بقليل جداً (منتصف الجبهة)
	PredictionFactor = 0.045,   -- تنبؤ خفيف ما يطلع برا جسم الخصم
	
	-- إعدادات البحث
	FOVRadius = 97,            -- دائرة التقاط أوسع وأسهل باللعب الفعلي
	MaxDistance = 552,
	TargetPart = "Head",
	TeamCheck = false,
	
	ShowLockIndicator = true    -- نقطة صغيرة بالمنتصف يتغير لونها إذا مسك هدف (للتجربة)
}

local isActive = false
local activationTime = 0
local shootStopTime = nil
local lockedTarget = nil
local lockedCharacter = nil

-- مؤشر بسيط يوضح لك إذا السكربت شغال وماسك هدف فعلاً
local indicatorDot = nil
if Settings.ShowLockIndicator then
	local gui = Instance.new("ScreenGui")
	gui.Name = "AssistDebugDot"
	gui.ResetOnSpawn = false
	gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
	
	indicatorDot = Instance.new("Frame")
	indicatorDot.Size = UDim2.fromOffset(6, 6)
	indicatorDot.AnchorPoint = Vector2.new(0.5, 0.5)
	indicatorDot.Position = UDim2.new(0.5, 0, 0.5, 14) -- تحت الكروس هير بشوي
	indicatorDot.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	indicatorDot.BackgroundTransparency = 0.7
	indicatorDot.BorderSizePixel = 0
	indicatorDot.Parent = gui
	
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = indicatorDot
end

local function updateIndicator(locked)
	if not indicatorDot then return end
	if locked then
		indicatorDot.BackgroundColor3 = Color3.fromRGB(0, 255, 120) -- أخضر = ماسك هدف الآن
		indicatorDot.BackgroundTransparency = 0.1
	else
		indicatorDot.BackgroundColor3 = Color3.fromRGB(255, 255, 255) -- أبيض شفاف = طافي
		indicatorDot.BackgroundTransparency = 0.75
	end
end

local function stopAssist()
	isActive = false
	shootStopTime = nil
	lockedTarget = nil
	lockedCharacter = nil
	updateIndicator(false)
end

local function getAimPosition(targetPart)
	local verticalOffset = Vector3.new(0, targetPart.Size.Y * Settings.HeadHeightRatio, 0)
	local velocity = targetPart.AssemblyLinearVelocity
	local horizontalVel = Vector3.new(velocity.X, velocity.Y * 0.25, velocity.Z)
	return targetPart.Position + verticalOffset + (horizontalVel * Settings.PredictionFactor)
end

local function isVisible(targetPart, targetCharacter)
	local origin = Camera.CFrame.Position
	-- نفحص الرؤية على مركز الرأس الفعلي مو النقطة المتوقعة عشان الجدران ما تطفي السكربت
	local direction = targetPart.Position - origin

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = {LocalPlayer.Character, Camera}

	local result = workspace:Raycast(origin, direction, rayParams)
	return result and result.Instance:IsDescendantOf(targetCharacter)
end

local function getClosestPlayer()
	local closestPart = nil
	local closestChar = nil
	local shortestDistance = Settings.FOVRadius
	local screenCenter = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y / 2)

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
					local distFromCenter = (Vector2.new(screenPos.X, screenPos.Y) - screenCenter).Magnitude
					if distFromCenter < shortestDistance and isVisible(targetPart, character) then
						shortestDistance = distFromCenter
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
			local target, char = getClosestPlayer()
			if target then
				lockedTarget = target
				lockedCharacter = char
				isActive = true
				shootStopTime = nil
				activationTime = os.clock()
				updateIndicator(true)
			end
		end
	end
end)

-- استخدام BindToRenderStep بأولوية بعد كاميرا روبلوكس مباشرة حتى ما يلغي سحبتك
RunService:BindToRenderStep("SmoothHandAimAssist", Enum.RenderPriority.Camera.Value + 1, function(dt)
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

	local screenCenter = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y / 2)
	local distFromCenter = (Vector2.new(screenPos.X, screenPos.Y) - screenCenter).Magnitude

	local worldDist = (aimPos - Camera.CFrame.Position).Magnitude
	local dynamicDeadzone = math.clamp(95 / math.max(worldDist, 1), 0.8, 3.0)

	if distFromCenter <= dynamicDeadzone then
		stopAssist()
		return
	end

	local mouseDelta = UserInputService:GetMouseDelta()
	local moveSpeed = mouseDelta.Magnitude
	
	local handAlpha = 0
	if moveSpeed >= Settings.MinMouseMove then
		handAlpha = (moveSpeed * Settings.AssistStrength) / math.max(distFromCenter, 10)
	end

	local baseAlpha = 1 - math.exp(-Settings.BaseAssist * 60 * dt)
	local totalAlpha = math.clamp(baseAlpha + handAlpha, 0, 0.55)

	local targetCFrame = CFrame.lookAt(Camera.CFrame.Position, aimPos)
	Camera.CFrame = Camera.CFrame:Lerp(targetCFrame, totalAlpha)
end)
