local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local Settings = {
	ToggleKey = Enum.KeyCode.K, -- زر التشغيل
	MaxDuration = 0.37,         -- أقصى مدة تشغيل
	StopOnShoot = true,         -- إطفاء تلقائي بعد لحظة الإطلاق
	ShootReleaseDelay = 0.06,   -- مهلة قصيرة جداً (بالثانية) لضمان خروج الطلقة على الهدف قبل الإطفاء
	
	-- إعدادات الدقة والنعومة (مطابقة لحركة اليد)
	BaseAssist = 0.10,          -- مساعدة أساسية خفيفة
	AssistStrength = 0.42,      -- قوة المساعدة الإضافية مع حركة يدك
	MinMouseMove = 0.25,        -- أقل حركة ماوس لتفعيل المساعدة الإضافية
	HeadHeightRatio = 0.12,     -- 0 = منتصف الرأس تماماً، 0.12 = فوق منتصف الرأس بقليل
	PredictionFactor = 0.065,   -- تنبؤ خفيف بحركة الهدف لتعويض الركض والبنق
	
	-- إعدادات البحث
	FOVRadius = 75,             -- نطاق الالتقاط بالبكسل
	MaxDistance = 552,          -- أقصى مسافة للهدف
	TargetPart = "Head",        -- "Head" أو "HumanoidRootPart"
	TeamCheck = false           -- تجاهل فريقك
}

local isActive = false
local activationTime = 0
local shootStopTime = nil
local lockedTarget = nil
local lockedCharacter = nil

local function stopAssist()
	isActive = false
	shootStopTime = nil
	lockedTarget = nil
	lockedCharacter = nil
end

-- حساب نقطة التصويب (منتصف الرأس أو فوقه بقليل + توقع حركة الهدف)
local function getAimPosition(targetPart)
	local verticalOffset = Vector3.new(0, targetPart.Size.Y * Settings.HeadHeightRatio, 0)
	local velocity = targetPart.AssemblyLinearVelocity
	-- تجاهل الحركة العمودية المبالغ فيها أثناء القفز حتى لا يرتفع الإيم فوق الرأس
	local horizontalVel = Vector3.new(velocity.X, velocity.Y * 0.35, velocity.Z)
	local predictionOffset = horizontalVel * Settings.PredictionFactor
	
	return targetPart.Position + verticalOffset + predictionOffset
end

local function isVisible(targetPart, targetCharacter, aimPoint)
	local origin = Camera.CFrame.Position
	local direction = (aimPoint or targetPart.Position) - origin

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
					if distFromCenter < shortestDistance and isVisible(targetPart, character, aimPos) then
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
			-- جدولة الإيقاف بعد جزء بسيط من الثانية حتى تخرج الطلقة بدقة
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
			end
		end
	end
end)

RunService.RenderStepped:Connect(function(dt)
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
	if not lockedTarget or not lockedTarget.Parent or not humanoid or humanoid.Health <= 0 then
		stopAssist()
		return
	end

	local aimPos = getAimPosition(lockedTarget)
	if not isVisible(lockedTarget, lockedCharacter, aimPos) then
		stopAssist()
		return
	end

	local screenPos, onScreen = Camera:WorldToViewportPoint(aimPos)
	if not onScreen then
		stopAssist()
		return
	end

	local screenCenter = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y / 2)
	local distFromCenter = (Vector2.new(screenPos.X, screenPos.Y) - screenCenter).Magnitude

	-- منطقة توقف أدق لزاوية رؤية 107 بحيث تتوقف داخل منتصف الرأس وليس على حافته
	local worldDist = (aimPos - Camera.CFrame.Position).Magnitude
	local dynamicDeadzone = math.clamp(110 / math.max(worldDist, 1), 0.8, 3.5)

	if distFromCenter <= dynamicDeadzone then
		stopAssist()
		return
	end

	local mouseDelta = UserInputService:GetMouseDelta()
	local moveSpeed = mouseDelta.Magnitude
	
	local handAlpha = 0
	if moveSpeed >= Settings.MinMouseMove then
		handAlpha = (moveSpeed * Settings.AssistStrength) / math.max(distFromCenter, 8)
	end

	local baseAlpha = 1 - math.exp(-Settings.BaseAssist * 60 * dt)
	local totalAlpha = math.clamp(baseAlpha + handAlpha, 0, 0.38)

	local targetCFrame = CFrame.lookAt(Camera.CFrame.Position, aimPos)
	Camera.CFrame = Camera.CFrame:Lerp(targetCFrame, totalAlpha)
end)
