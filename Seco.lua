local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local Settings = {
	ToggleKey = Enum.KeyCode.K, -- زر التشغيل
	MaxDuration = 0.55,         -- أقصى مدة تشغيل
	StopOnShoot = true,         -- إطفاء تلقائي بعد الإطلاق
	ShootReleaseDelay = 0.05,   -- مهلة خروج الطلقة قبل الإطفاء
	
	-- إعدادات الدقة والنعومة
	BaseAssist = 0.34,          -- سحب أساسي قوي ومتماسك
	AssistStrength = 0.85,      -- استجابة عالية لحركة يدك بالماوس
	CloseRangeMagnet = 0.24,    -- تثبيت قوي قرب الرأس لمنع نزول الطلقات للرقبة
	RampUpTime = 0.05,          -- تدرج سريع وسلس في البداية
	MinMouseMove = 0.10,        -- أقل حركة ماوس لتفعيل المساعدة الإضافية
	HeadHeightRatio = 0.26,     -- أعلى من منتصف الرأس بقليل لتفادي الرقبة ودمج 39
	PredictionFactor = 0.0,     -- 0 للأسلحة الفورية (Raycast)
	
	-- إعدادات البحث والفلترة
	FOVRadius = 105,            -- نصف قطر دائرة الالتقاط حول الماوس بالبكسل
	MaxDistance = 552,
	TargetPart = "Head",
	TeamCheck = false,
	IgnoreSeated = true,        -- تجاهل اللاعبين الجالسين حتى لا يشبك عليهم بالغلط
	
	ShowFOVCircle = false       -- إظهار دائرة الـ FOV اللي تتحرك مع الماوس
}

local isActive = false
local activationTime = 0
local shootStopTime = nil
local lockedTarget = nil
local lockedCharacter = nil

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
	shootStopTime = nil
	lockedTarget = nil
	lockedCharacter = nil
	updateVisualState(false)
end

local function isCharacterSeated(humanoid)
	if not humanoid then return false end
	if humanoid.Sit then return true end
	local state = humanoid:GetState()
	return state == Enum.HumanoidStateType.Seated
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
	local bestScore = math.huge
	local mousePos = UserInputService:GetMouseLocation()
	local camLook = Camera.CFrame.LookVector
	local camPos = Camera.CFrame.Position

	for _, player in ipairs(Players:GetPlayers()) do
		if player == LocalPlayer then continue end
		if Settings.TeamCheck and player.Team == LocalPlayer.Team and player.Team ~= nil then continue end

		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local targetPart = character and character:FindFirstChild(Settings.TargetPart)

		if humanoid and humanoid.Health > 0 and targetPart then
			if Settings.IgnoreSeated and isCharacterSeated(humanoid) then
				continue
			end

			local toTarget = targetPart.Position - camPos
			local worldDist = toTarget.Magnitude
			if worldDist <= Settings.MaxDistance and worldDist > 0.1 then
				-- استبعاد الأهداف الموجودة خلف اتجاه الكاميرا
				local forwardDot = camLook:Dot(toTarget.Unit)
				if forwardDot <= 0.15 then
					continue
				end

				local aimPos = getAimPosition(targetPart)
				local screenPos, onScreen = Camera:WorldToViewportPoint(aimPos)
				if onScreen then
					local distFromMouse = (Vector2.new(screenPos.X, screenPos.Y) - mousePos).Magnitude
					if distFromMouse < Settings.FOVRadius and isVisible(targetPart, character) then
						-- إعطاء أفضلية للهدف الأقرب للماوس والأكثر توافقاً مع خط النظر
						local score = distFromMouse * (1.25 - (forwardDot * 0.25))
						if score < bestScore then
							bestScore = score
							closestPart = targetPart
							closestChar = character
						end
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
	if not lockedTarget or not lockedTarget.Parent or not humanoid or humanoid.Health <= 0 then
		stopAssist()
		return
	end

	if Settings.IgnoreSeated and isCharacterSeated(humanoid) then
		stopAssist()
		return
	end

	if not isVisible(lockedTarget, lockedCharacter) then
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
	local distFromMouse = (target2D - mousePos).Magnitude

	local worldDist = (aimPos - Camera.CFrame.Position).Magnitude
	local dynamicDeadzone = math.clamp(85 / math.max(worldDist, 1), 0.6, 2.2)

	if distFromMouse <= dynamicDeadzone then
		stopAssist()
		return
	end

	local mouseDelta = UserInputService:GetMouseDelta()
	local moveSpeed = mouseDelta.Magnitude
	
	local handAlpha = 0
	if moveSpeed >= Settings.MinMouseMove then
		handAlpha = (moveSpeed * Settings.AssistStrength) / math.max(distFromMouse, 8)
	end

	local proximityFactor = math.clamp(1 - (distFromMouse / Settings.FOVRadius), 0, 1)
	local magnetAlpha = (proximityFactor ^ 1.35) * Settings.CloseRangeMagnet

	local elapsed = now - activationTime
	local ramp = math.clamp(elapsed / math.max(Settings.RampUpTime, 0.001), 0.55, 1)

	local baseAlpha = 1 - math.exp(-Settings.BaseAssist * 60 * dt)
	local totalAlpha = math.clamp((baseAlpha + handAlpha + magnetAlpha) * ramp, 0, 0.80)

	local targetCFrame = CFrame.lookAt(Camera.CFrame.Position, aimPos)
	Camera.CFrame = Camera.CFrame:Lerp(targetCFrame, totalAlpha)
end)
