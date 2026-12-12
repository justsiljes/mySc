local RunService = game:GetService("RunService")
local TARGET_FOV = 76.2

local fovConnection

local function lockCamera(camera)
	if not camera then return end
	if fovConnection then
		fovConnection:Disconnect()
	end

	camera.FieldOfView = TARGET_FOV

	-- يعيد القيمة فوراً في نفس اللحظة إذا حاول أي سكربت تغييرها
	fovConnection = camera:GetPropertyChangedSignal("FieldOfView"):Connect(function()
		if camera.FieldOfView ~= TARGET_FOV then
			camera.FieldOfView = TARGET_FOV
		end
	end)
end

lockCamera(workspace.CurrentCamera)

-- يعيد التثبيت إذا تم استبدال الكاميرا بالكامل
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	lockCamera(workspace.CurrentCamera)
end)

-- يعمل كآخر خطوة قبل عرض كل فريم (يتغلب على سكربتات الأسلحة والحركة)
RunService:BindToRenderStep("ForceFOV_87", Enum.RenderPriority.Last.Value + 100, function()
	local camera = workspace.CurrentCamera
	if camera and camera.FieldOfView ~= TARGET_FOV then
		camera.FieldOfView = TARGET_FOV
	end
end)
