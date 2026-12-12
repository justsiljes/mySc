local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local Settings = {
	ToggleKey = Enum.KeyCode.K, -- زر التشغيل
	MaxDuration = 0.3,          -- أقصى مدة تشغيل
	StopOnShoot = true,         -- إطفاء تلقائي عند الضغط على زر الإطلاق الأيسر
	
	-- إعدادات الدقة والنعومة
	BaseAssist = 0.08,          -- مساعدة أساسية خفيفة
	AssistStrength = 0.40,      -- قوة المساعدة الإضافية مع حركة يدك
	MinMouseMove = 0.3,         -- أقل حركة ماوس لتفعيل المساعدة الإضافية
	HeadOffset = Vector3.new(0, 0.25, 0), -- رفع نقطة الاستهداف لأعلى الرأس قليلاً لضمان الهيدشوت
	
	-- إعدادات البحث
	FOVRadius = 64,             -- نطاق الالتقاط بالبكسل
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
				local aimPos = targetPart.Position + Settings.HeadOffset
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
		if isActive then
			stopAssist()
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
				activationTime = os.clock()
			end
		end
	end
end)

RunService.RenderStepped:Connect(function(dt)
	if not isActive then return end

	if os.clock() - activationTime >= Settings.MaxDuration then
		stopAssist()
		return
	end

	local humanoid = lockedCharacter and lockedCharacter:FindFirstChildOfClass("Humanoid")
	if not lockedTarget or not lockedTarget.Parent or not humanoid or humanoid.Health <= 0 or not isVisible(lockedTarget, lockedCharacter) then
		stopAssist()
		return
	end

	local aimPos = lockedTarget.Position + Settings.HeadOffset
	local screenPos, onScreen = Camera:WorldToViewportPoint(aimPos)
	if not onScreen then
		stopAssist()
		return
	end

	local screenCenter = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y / 2)
	local distFromCenter = (Vector2.new(screenPos.X, screenPos.Y) - screenCenter).Magnitude

	-- منطقة توقف ديناميكية مضبوطة لزاوية رؤية 107
	local worldDist = (aimPos - Camera.CFrame.Position).Magnitude
	local dynamicDeadzone = math.clamp(250 / math.max(worldDist, 1), 1.5, 7)

	if distFromCenter <= dynamicDeadzone then
		stopAssist()
		return
	end

	local mouseDelta = UserInputService:GetMouseDelta()
	local moveSpeed = mouseDelta.Magnitude
	
	local handAlpha = 0
	if moveSpeed >= Settings.MinMouseMove then
		handAlpha = (moveSpeed * Settings.AssistStrength) / distFromCenter
	end

	local baseAlpha = 1 - math.exp(-Settings.BaseAssist * 60 * dt)
	local totalAlpha = math.clamp(baseAlpha + handAlpha, 0, 0.35)

	local targetCFrame = CFrame.lookAt(Camera.CFrame.Position, aimPos)
	Camera.CFrame = Camera.CFrame:Lerp(targetCFrame, totalAlpha)
end)
