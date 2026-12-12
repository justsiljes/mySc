local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local Settings = {
	ToggleKey = Enum.KeyCode.K, -- ضغطة للتشغيل، وضغطة ثانية للإطفاء
	Smoothness = 0.19,          -- متناسب مع eDPI 71 والتشغيل المستمر (يمكنك إرجاعه لـ 0.215 إذا تبيه أسرع)
	FOVRadius = 67,            -- نطاق الالتقاط بالبكسل من منتصف الشاشة
	MaxDistance = 552,          -- أقصى مسافة للهدف
	TargetPart = "Head",        -- "Head" أو "HumanoidRootPart"
	TeamCheck = false           -- تجاهل فريقك
}

local isActive = false

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end
	
	if input.KeyCode == Settings.ToggleKey then
		isActive = not isActive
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

	local target = getClosestPlayer()
	if target then
		local targetCFrame = CFrame.lookAt(Camera.CFrame.Position, target.Position)
		local alpha = 1 - math.exp(-Settings.Smoothness * 60 * dt)
		Camera.CFrame = Camera.CFrame:Lerp(targetCFrame, alpha)
	end
end)
