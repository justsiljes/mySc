local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local camera = Workspace.CurrentCamera

local CONFIG = {
	Enabled = false,              -- يعمل بشكل دائم بدون مفتاح تبديل

	-- الدائرة والمؤشر
	ShowFOV = true,
	ShowStatus = true,           -- مؤشر "AIM ASSIST: ON/OFF"
	FOVRadius = 150,
	FOVColor = Color3.fromRGB(255, 255, 255),
	FOVLockedColor = Color3.fromRGB(255, 70, 70),
	FOVThickness = 1.5,

	-- التصويب
	RequireAim = true,
	AimLatch = 0.25,
	MaxDistance = 200,
	TargetPart = "Head",
	TeamCheck = true,
	WallCheck = true,

	-- الإحساس
	DPI = 250,
	RobloxSens = 1.67,
	AccelMultiplier = 0.17,
	DegPerCount = 0.25,          -- قيمة تقديرية، عايرها
	HandSpeed = 16,              -- أقصى سرعة قفل بالإنش/الثانية
	Strength = 1,
	AcquireDelay = 0.08,         -- تأخير قبل القفل على هدف جديد (ثواني)
	SlowZoneDeg = 6,             -- داخل هذي الزاوية يبطّئ تدريجياً قبل ما يوصل الراس
	MinSpeedFactor = 0.25,       -- أقل سرعة نسبية قرب الهدف
	Deadzone = 0.15,             -- لو الفرق أقل من هذي الدرجات ما يحرك
}

local degPerInch = CONFIG.DPI * CONFIG.AccelMultiplier * CONFIG.RobloxSens * CONFIG.DegPerCount
local maxDegPerSec = degPerInch * CONFIG.HandSpeed

local rmbDown = false
local lastRmbTime = -math.huge

local currentTarget = nil
local acquireTime = 0

-- ===== الواجهة =====
local gui = Instance.new("ScreenGui")
gui.Name = "AimAssistUI"
gui.IgnoreGuiInset = true
gui.ResetOnSpawn = false
gui.DisplayOrder = 100
gui.Parent = player:WaitForChild("PlayerGui")

local circle = Instance.new("Frame")
circle.AnchorPoint = Vector2.new(0.5, 0.5)
circle.Position = UDim2.fromScale(0.5, 0.5)
circle.Size = UDim2.fromOffset(CONFIG.FOVRadius * 2, CONFIG.FOVRadius * 2)
circle.BackgroundTransparency = 1
circle.Parent = gui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(1, 0)
corner.Parent = circle

local stroke = Instance.new("UIStroke")
stroke.Color = CONFIG.FOVColor
stroke.Thickness = CONFIG.FOVThickness
stroke.Parent = circle

local status = Instance.new("TextLabel")
status.AnchorPoint = Vector2.new(0.5, 0)
status.Position = UDim2.new(0.5, 0, 0, 12)
status.Size = UDim2.fromOffset(200, 24)
status.BackgroundTransparency = 0.5
status.BackgroundColor3 = Color3.new(0, 0, 0)
status.TextColor3 = Color3.new(1, 1, 1)
status.Font = Enum.Font.GothamBold
status.TextSize = 14
status.Parent = gui
Instance.new("UICorner", status).CornerRadius = UDim.new(0, 6)

local function refreshUI()
	circle.Visible = CONFIG.ShowFOV and CONFIG.Enabled
	status.Visible = CONFIG.ShowStatus
	status.Text = CONFIG.Enabled and "AIM ASSIST: ON" or "AIM ASSIST: OFF"
	status.TextColor3 = CONFIG.Enabled and Color3.fromRGB(90, 255, 140) or Color3.fromRGB(200, 200, 200)
end
refreshUI()

-- ===== المنطق =====
local function allowedByServer()
	return Workspace:GetAttribute("AimAssistAllowed") ~= false
end

local function isAiming()
	if not CONFIG.RequireAim then return true end
	if rmbDown or (os.clock() - lastRmbTime) < CONFIG.AimLatch then return true end
	return UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonL2)
end

local function isVisible(targetPart, targetCharacter)
	if not CONFIG.WallCheck then return true end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character, targetCharacter }
	local origin = camera.CFrame.Position
	return Workspace:Raycast(origin, targetPart.Position - origin, params) == nil
end

local function validTarget(part)
	if not part or not part.Parent then return false end
	local char = part.Parent
	local hum = char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then return false end
	if (part.Position - camera.CFrame.Position).Magnitude > CONFIG.MaxDistance then return false end
	local sp, onScreen = camera:WorldToViewportPoint(part.Position)
	if not onScreen then return false end
	local center = camera.ViewportSize / 2
	if (Vector2.new(sp.X, sp.Y) - center).Magnitude > CONFIG.FOVRadius then return false end
	return isVisible(part, char)
end

local function findTarget()
	local bestPart, bestDist = nil, CONFIG.FOVRadius
	local center = camera.ViewportSize / 2

	for _, other in ipairs(Players:GetPlayers()) do
		if other ~= player and not (CONFIG.TeamCheck and other.Team ~= nil and other.Team == player.Team) then
			local char = other.Character
			local part = char and char:FindFirstChild(CONFIG.TargetPart)
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if part and hum and hum.Health > 0
				and (part.Position - camera.CFrame.Position).Magnitude <= CONFIG.MaxDistance then
				local sp, onScreen = camera:WorldToViewportPoint(part.Position)
				if onScreen then
					local d = (Vector2.new(sp.X, sp.Y) - center).Magnitude
					if d < bestDist and isVisible(part, char) then
						bestDist = d
						bestPart = part
					end
				end
			end
		end
	end
	return bestPart
end

UserInputService.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton2 then
		rmbDown = true
		lastRmbTime = os.clock()
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton2 then
		rmbDown = false
		lastRmbTime = os.clock()
	end
end)

RunService:BindToRenderStep("AimAssist", Enum.RenderPriority.Camera.Value + 1, function(dt)
	circle.Visible = CONFIG.ShowFOV and CONFIG.Enabled
	circle.Size = UDim2.fromOffset(CONFIG.FOVRadius * 2, CONFIG.FOVRadius * 2)
	stroke.Color = CONFIG.FOVColor

	if not CONFIG.Enabled or not allowedByServer() or not isAiming() or not player.Character then
		currentTarget = nil
		return
	end

	-- ثبات على الهدف الحالي، وهدف جديد فقط لما يطلع من الدائرة
	if not validTarget(currentTarget) then
		currentTarget = findTarget()
		acquireTime = os.clock()
	end
	if not currentTarget then return end

	stroke.Color = CONFIG.FOVLockedColor

	if (os.clock() - acquireTime) < CONFIG.AcquireDelay then return end

	local camCF = camera.CFrame
	local goal = CFrame.lookAt(camCF.Position, currentTarget.Position)
	local angle = math.deg(math.acos(math.clamp(camCF.LookVector:Dot(goal.LookVector), -1, 1)))
	if angle < CONFIG.Deadzone then return end

	-- يبطّئ تدريجياً قرب الهدف (ease-out)
	local factor = 1
	if angle < CONFIG.SlowZoneDeg then
		local t = angle / CONFIG.SlowZoneDeg
		factor = CONFIG.MinSpeedFactor + (1 - CONFIG.MinSpeedFactor) * (t * t * (3 - 2 * t))
	end

	local maxStep = maxDegPerSec * dt * CONFIG.Strength * factor
	camera.CFrame = camCF:Lerp(goal, math.min(1, maxStep / angle))
end)
