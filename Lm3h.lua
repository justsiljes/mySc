local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

-- التحكم في قوة اللمعة البيضاء الزجاجية (من 0 إلى 1)
-- القيمة المثالية بين 0.4 و 0.75 (تزيد اللمعة البيضاء دون بهتان الألوان)
local GLOSS_INTENSITY = 1

-- ضبط الإضاءة لإظهار الانعكاسات البيضاء الحادة
Lighting.Technology = Enum.Technology.Future
Lighting.EnvironmentSpecularScale = 1
Lighting.EnvironmentDiffuseScale = 0.85

-- تأثير وهج خفيف جداً يلتقط اللمعة البيضاء على الحواف فقط
local bloom = Lighting:FindFirstChild("CleanGlassBloom") or Instance.new("BloomEffect")
bloom.Name = "CleanGlassBloom"
bloom.Enabled = true
bloom.Intensity = 0.45
bloom.Size = 18
bloom.Threshold = 1.25
bloom.Parent = Lighting

-- دالة لتنظيف أي تأثيرات قديمة وتطبيق اللمعة الزجاجية الحقيقية
local function applyGlassGloss(target: Instance, intensity: number)
	if not target then return end
	intensity = math.clamp(intensity, 0, 1)

	-- حذف الـ Highlight القديم إن وجد
	local oldHighlight = target:FindFirstChild("AlwaysOnGlossHighlight")
	if oldHighlight then
		oldHighlight:Destroy()
	end

	-- تطبيق اللمعة على الأجزاء
	for _, part in ipairs(target:GetDescendants()) do
		if part:IsA("BasePart") and part.Transparency < 1 then
			-- نحافظ على SmoothPlastic لأنه يعطي نعومة زجاجية بدون تشويه الخامات (Textures)
			if part.Material ~= Enum.Material.Neon then
				part.Material = Enum.Material.SmoothPlastic
			end

			-- رفع الانعكاس بشكل موزون (الحد الأقصى 0.55 حتى لا يتحول الجسم إلى مرآة رمادية)
			part.Reflectance = intensity * 0.55
		end
	end

	-- إضافة مصدر ضوء أبيض خفي يخلق بريقاً أبيضاً على الحواف في النور والظلام
	local root = target:FindFirstChild("HumanoidRootPart") or target:FindFirstChild("Handle")
	if root and root:IsA("BasePart") then
		local light = root:FindFirstChild("WhiteGlossLight") or Instance.new("PointLight")
		light.Name = "WhiteGlossLight"
		light.Color = Color3.fromRGB(255, 255, 255) -- لمعة بيضاء نقية
		light.Brightness = intensity * 1.1
		light.Range = 7
		light.Shadows = false
		light.Parent = root
	end
end

-- دالة الفحص الشاملة
local function updateAll(intensity: number)
	for _, obj in ipairs(Workspace:GetDescendants()) do
		if obj:IsA("Tool") then
			applyGlassGloss(obj, intensity)
		elseif obj:IsA("Model") and obj:FindFirstChildWhichIsA("Humanoid") then
			applyGlassGloss(obj, intensity)
		end
	end
end

updateAll(GLOSS_INTENSITY)

-- المراقبة المستمرة للاعبين والأسلحة الجديدة (بما في ذلك أسلحة منظور الشخص الأول Viewmodel)
Workspace.DescendantAdded:Connect(function(obj)
	task.defer(function()
		if obj:IsA("Tool") then
			applyGlassGloss(obj, GLOSS_INTENSITY)
		elseif obj:IsA("Model") and obj:FindFirstChildWhichIsA("Humanoid") then
			applyGlassGloss(obj, GLOSS_INTENSITY)
		-- دعم أسلحة منظور الشخص الأول (Viewmodels) التي تظهر في الكاميرا
		elseif obj:IsA("BasePart") and obj:FindFirstAncestorWhichIsA("Camera") then
			if obj.Transparency < 1 then
				obj.Material = Enum.Material.SmoothPlastic
				obj.Reflectance = GLOSS_INTENSITY * 0.55
			end
		end
	end)
end)
