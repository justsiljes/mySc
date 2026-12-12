local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local Settings = {
	ToggleKey = Enum.KeyCode.K, -- زر التشغيل والإطفاء
	MaxDuration = 0.3,          -- أقصى مدة تشغيل (0.3 ثانية)
	
	-- إعدادات الحركة البشرية (عدّل هنا لو احتجت)
	TurnSpeed = 160,            -- سرعة الدوران الثابتة (درجة/ثانية) - جرّب بين 130 و 200
	EaseInTime = 0.035,         -- مدة البداية الناعمة بالثواني لتفادي القفزة المفاجئة
	Deadzone = 12,              -- مسافة التوقف بالبكسل حول الرأس (تمنع الـ Lock تماماً)
	StopOnShoot = true,         -- إطفاء تلقائي فور ضغط زر إطلاق النار الأيسر
	
	-- إعدادات البحث
	FOVRadius = 64,            -- نطاق الالتقاط بالبكسل
	MaxDistance = 552,          -- أقصى مسافة للهدف
	TargetPart = "Head",        -- "Head" أو "HumanoidRootPart"
	TeamCheck = false           -- تجاهل فريقك
}

local isActive = false
local activationTime = 0
local lockedTarget = nil
local lockedCharacter = nil

local function stopAssist()
	isActive = false
	lockedTarget = nil
	lockedCharacter = nil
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
				local screenPos, onScreen = Camera:WorldToViewportPoint(targetPart.Position)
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
	
	-- إطفاء تلقائي عند إطلاق النار (يتناسق مع الماكرو)
	if Settings.StopOnShoot and input.UserInputType == Enum.UserInputType.MouseButton1 then
		if isActive then
			stopAssist()
		end
		return
	end
	
	if input.KeyCode == Settings.ToggleKey then
		if isActive then
			stopAssist()
		else
			-- اختيار الهدف مرة واحدة فقط عند الضغط
			local target, char = getClosestPlayer()
			if target then
				lockedTarget = target
				lockedCharacter = char
				isActive = true
				activationTime = os.clock()
			end
		end
	end
end)

RunService.RenderStepped:Connect(function(dt)
	if not isActive then return end

	local elapsed = os.clock() - activationTime
	if elapsed >= Settings.MaxDuration then
		stopAssist()
		return
	end

	-- التأكد أن الهدف المثبت لا يزال حياً ومرئياً
	local humanoid = lockedCharacter and lockedCharacter:FindFirstChildOfClass("Humanoid")
	if not lockedTarget or not lockedTarget.Parent or not humanoid or humanoid.Health <= 0 or not isVisible(lockedTarget, lockedCharacter) then
		stopAssist()
		return
	end

	-- فحص منطقة التوقف (Deadzone) لمنع الـ Lock
	local screenPos, onScreen = Camera:WorldToViewportPoint(lockedTarget.Position)
	if not onScreen then
		stopAssist()
		return
	end

	local screenCenter = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y / 2)
	local distFromCenter = (Vector2.new(screenPos.X, screenPos.Y) - screenCenter).Magnitude
	if distFromCenter <= Settings.Deadzone then
		stopAssist()
		return
	end

	-- حساب الدوران بسرعة زاوية ثابتة + بداية ناعمة (Ease-In)
	local camPos = Camera.CFrame.Position
	local currentLook = Camera.CFrame.LookVector
	local desiredLook = (lockedTarget.Position - camPos).Unit

	local angle = math.acos(math.clamp(currentLook:Dot(desiredLook), -1, 1))
	if angle > 0.0001 then
		local easeIn = math.clamp(elapsed / Settings.EaseInTime, 0.15, 1)
		local maxStep = math.rad(Settings.TurnSpeed) * easeIn * dt
		local alpha = math.min(1, maxStep / angle)

		local targetCFrame = CFrame.lookAt(camPos, lockedTarget.Position)
		Camera.CFrame = Camera.CFrame:Lerp(targetCFrame, alpha)
	end
end)
