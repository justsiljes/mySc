local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer

local Settings = {
	Enabled = true,
	BaseSmooth = 26,     -- تنعيم أقوى للاهتزازات والارتعاشات الدقيقة (أقل = أنعم)
	FastSmooth = 140,    -- استجابة شبه فورية للّف السريع للحفاظ على الحساسية الطبيعية
	JitterThreshold = 4, -- حد الزاوية بالدرجات للفصل بين الارتعاش الخفيف والدوران المقصود
	FirstPersonDist = 0.75
}

local realCFrame = nil
local smoothedRotation = nil
local lastCameraType = nil

local function isPlayerAlive()
	local character = player.Character
	if not character then
		return false
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return false
	end

	if humanoid.Health <= 0 or humanoid:GetState() == Enum.HumanoidStateType.Dead then
		return false
	end

	return true
end

local function resetSmoothingState()
	realCFrame = nil
	smoothedRotation = nil
end

-- إعادة ضبط الحالة تلقائياً عند موت اللاعب أو ظهور شخصية جديدة
local function hookCharacter(character)
	resetSmoothingState()
	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid then
		humanoid.Died:Connect(function()
			resetSmoothingState()
		end)
	end
end

if player.Character then
	hookCharacter(player.Character)
end
player.CharacterAdded:Connect(hookCharacter)

-- 1. إعادة الزاوية الحقيقية قبل حساب كاميرا روبلوكس
RunService:BindToRenderStep("AntiJitter_Restore", Enum.RenderPriority.Camera.Value - 1, function()
	local camera = workspace.CurrentCamera
	if not Settings.Enabled or not camera or not realCFrame then
		return
	end

	if not isPlayerAlive() or camera.CameraType == Enum.CameraType.Scriptable then
		resetSmoothingState()
		return
	end

	local dist = (camera.CFrame.Position - camera.Focus.Position).Magnitude
	if dist < Settings.FirstPersonDist then
		camera.CFrame = CFrame.new(camera.CFrame.Position) * realCFrame.Rotation
	else
		camera.CFrame = CFrame.new(camera.Focus.Position) * realCFrame.Rotation * CFrame.new(0, 0, dist)
	end
end)

-- 2. تطبيق التنعيم الذكي مع الحفاظ على الحساسية وثبات الموقع أثناء المشي والركوب
RunService:BindToRenderStep("AntiJitter_Apply", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local camera = workspace.CurrentCamera
	if not Settings.Enabled or not camera then
		return
	end

	-- إيقاف التنعيم بالكامل في شاشة الموت أو عند غياب شخصية حية
	if not isPlayerAlive() or camera.CameraType == Enum.CameraType.Scriptable then
		resetSmoothingState()
		lastCameraType = camera.CameraType
		return
	end

	-- إذا تغير نوع الكاميرا (مثلاً بعد الموت أو الانتقال)، نبدأ من جديد بدون سحب مفاجئ
	if lastCameraType ~= camera.CameraType then
		lastCameraType = camera.CameraType
		realCFrame = camera.CFrame
		smoothedRotation = realCFrame.Rotation
		return
	end

	realCFrame = camera.CFrame

	if not smoothedRotation then
		smoothedRotation = realCFrame.Rotation
		return
	end

	-- حماية إضافية من قيم dt الكبيرة في حال هبوط الفريمات
	local safeDt = math.min(dt, 0.05)

	-- حساب فرق الزاوية بين الدوران المنعّم والدوران الحقيقي
	local dot = math.clamp(smoothedRotation.LookVector:Dot(realCFrame.LookVector), -1, 1)
	local angleDeg = math.deg(math.acos(dot))

	-- منحنى ناعم (Smoothstep) لزيادة قوة التنعيم في الحركات الصغيرة وتسريعه في الدوران الواضح
	local rawT = math.clamp(angleDeg / Settings.JitterThreshold, 0, 1)
	local smoothT = rawT * rawT * (3 - 2 * rawT)

	local currentSpeed = Settings.BaseSmooth + (Settings.FastSmooth - Settings.BaseSmooth) * smoothT
	local alpha = 1 - math.exp(-currentSpeed * safeDt)

	smoothedRotation = smoothedRotation:Lerp(realCFrame.Rotation, alpha)

	-- تطبيق الدوران حول نقطة التركيز (Focus) لمنع الهزّة أثناء المشي أو الركوب
	local dist = (realCFrame.Position - camera.Focus.Position).Magnitude
	if dist < Settings.FirstPersonDist then
		camera.CFrame = CFrame.new(camera.CFrame.Position) * smoothedRotation
	else
		camera.CFrame = CFrame.new(camera.Focus.Position) * smoothedRotation * CFrame.new(0, 0, dist)
	end
end)
