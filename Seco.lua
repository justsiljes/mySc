local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local Settings = {
	ToggleKey = Enum.KeyCode.K, -- زر التشغيل والإطفاء
	MaxDuration = 0.4,          -- أقصى مدة تشغيل (0.4 ثانية)
	Smoothness = 0.24,          -- متوازن: سريع بالبداية وناعم عند الوصول للهدف
	FOVRadius = 150,            -- نطاق الالتقاط بالبكسل من منتصف الشاشة
	FOVTransparency = 0.5,      -- شفافية دائرة الـ FOV (0 واضح تماماً | 1 مخفي تماماً)
	FOVColor = Color3.fromRGB(255, 255, 255), -- لون الدائرة
	MaxDistance = 552,          -- أقصى مسافة للهدف
	TargetPart = "Head",        -- "Head" أو "HumanoidRootPart"
	TeamCheck = false           -- تجاهل فريقك
}

-- إنشاء دائرة الـ FOV على الشاشة
local fovGui = Instance.new("ScreenGui")
fovGui.Name = "FOVCircleGui"
fovGui.IgnoreGuiInset = true
fovGui.ResetOnSpawn = false
fovGui.Parent = LocalPlayer:WaitForChild("PlayerGui")

local fovCircle = Instance.new("Frame")
fovCircle.AnchorPoint = Vector2.new(0.5, 0.5)
fovCircle.Position = UDim2.fromScale(0.5, 0.5)
fovCircle.Size = UDim2.fromOffset(Settings.FOVRadius * 2, Settings.FOVRadius * 2)
fovCircle.BackgroundTransparency = 1
fovCircle.Parent = fovGui

local uiCorner = Instance.new("UICorner")
uiCorner.CornerRadius = UDim.new(1, 0)
uiCorner.Parent = fovCircle

local uiStroke = Instance.new("UIStroke")
uiStroke.Color = Settings.FOVColor
uiStroke.Thickness = 1.5
uiStroke.Transparency = Settings.FOVTransparency
uiStroke.Parent = fovCircle

local isActive = false
local activationTime = 0

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end
	
	if input.KeyCode == Settings.ToggleKey then
		if isActive then
			isActive = false
		else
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
	-- تحديث حجم وشفافية الدائرة إذا تم تغييرها من الإعدادات
	fovCircle.Size = UDim2.fromOffset(Settings.FOVRadius * 2, Settings.FOVRadius * 2)
	uiStroke.Transparency = Settings.FOVTransparency

	if not isActive then return end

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
