local RunService = game:GetService("RunService")

local Settings = {
	Enabled = true,
	BaseSmooth = 35, -- تنعيم الارتعاشات الدقيقة (كل ما قل زاد التنعيم)
	FastSmooth = 90  -- استجابة فورية عند اللف السريع عشان ما تتغير سرعتك
}

local realCFrame = nil
local smoothedRotation = nil

-- 1. إعادة الزاوية الحقيقية قبل حساب كاميرا روبلوكس
RunService:BindToRenderStep("AntiJitter_Restore", Enum.RenderPriority.Camera.Value - 1, function()
	local camera = workspace.CurrentCamera
	if not Settings.Enabled or not camera or not realCFrame then return end

	local dist = (camera.CFrame.Position - camera.Focus.Position).Magnitude
	if dist < 0.75 then
		camera.CFrame = CFrame.new(camera.CFrame.Position) * realCFrame.Rotation
	else
		camera.CFrame = CFrame.new(camera.Focus.Position) * realCFrame.Rotation * CFrame.new(0, 0, dist)
	end
end)

-- 2. تطبيق التنعيم الذكي مع الحفاظ على ثبات الموقع أثناء المشي والركوب
RunService:BindToRenderStep("AntiJitter_Apply", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local camera = workspace.CurrentCamera
	if not Settings.Enabled or not camera then return end

	realCFrame = camera.CFrame

	if not smoothedRotation then
		smoothedRotation = realCFrame.Rotation
		return
	end

	-- حساب فرق الزاوية لتحديد هل الحركة ارتعاش خفيف أم لف سريع
	local angleDiff = math.acos(math.clamp(smoothedRotation.LookVector:Dot(realCFrame.LookVector), -1, 1))
	local t = math.clamp(math.deg(angleDiff) / 5, 0, 1)
	local currentSpeed = Settings.BaseSmooth + (Settings.FastSmooth - Settings.BaseSmooth) * t

	local alpha = 1 - math.exp(-currentSpeed * dt)
	smoothedRotation = smoothedRotation:Lerp(realCFrame.Rotation, alpha)

	-- تطبيق الدوران حول نقطة التركيز (Focus) لمنع الهزّة أثناء المشي أو الركوب
	local dist = (realCFrame.Position - camera.Focus.Position).Magnitude
	if dist < 0.75 then
		camera.CFrame = CFrame.new(realCFrame.Position) * smoothedRotation
	else
		camera.CFrame = CFrame.new(camera.Focus.Position) * smoothedRotation * CFrame.new(0, 0, dist)
	end
end)