local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local Settings = {
	ToggleKey = Enum.KeyCode.K, -- زر التشغيل والإطفاء
	MaxDuration = 0.3,          -- أقصى مدة تشغيل بالثواني
	Smoothness = 0.15,          -- القيمة المبدئية (تُعدّل بالأسهم أثناء اللعب)
	FOVRadius = 150,            -- نطاق الالتقاط بالبكسل من منتصف الشاشة
	MaxDistance = 200,          -- أقصى مسافة للهدف
	TargetPart = "Head",        -- "Head" أو "HumanoidRootPart"
	TeamCheck = true            -- تجاهل فريقك
}

local isActive = false
local activationTime = 0

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end
	
	if input.KeyCode == Settings.ToggleKey then
		if isActive then
			-- إطفاء يدوي إذا ضغطت K وهو شغال
			isActive = false
		else
			-- تشغيل وبدء حساب الـ 0.3 ثانية
			isActive = true
			activationTime = os.clock()
		end
	elseif input.KeyCode == Enum.KeyCode.Up then
		Settings.Smoothness = math.clamp(Settings.Smoothness + 0.02, 0.01, 1)
		print("Smoothness الحالي:", string.format("%.2f", Settings.Smoothness))
	elseif input.KeyCode == Enum.KeyCode.Down then
		Settings.Smoothness = math.clamp(Settings.Smoothness - 0.02, 0.01, 1)
		print("Smoothness الحالي:", string.format("%.2f", Settings.Smoothness))
	end
end)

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
					end
				end
			end
		end
	end

	return closestPart
end

RunService.RenderStepped:Connect(function(dt)
	if not isActive then return end

	-- إطفاء تلقائي فور تجاوز 0.3 ثانية
	if os.clock() - activationTime >= Settings.MaxDuration then
		isActive = false
		return
	end

	local target = getClosestPlayer()
	if target then
		local targetCFrame = CFrame.lookAt(Camera.CFrame.Position, target.Position)
		local alpha = 1 - math.exp(-Settings.Smoothness * 60 * dt)
		Camera.CFrame = Camera.CFrame:Lerp(targetCFrame, alpha)
	end
end)
