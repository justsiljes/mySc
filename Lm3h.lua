local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

-- التحكم في قوة اللمعة البيضاء الزجاجية (من 0 إلى 1)
local GLOSS_INTENSITY = 1

-- تهيئة الإضاءة لإظهار الانعكاس الأبيض بوضوح
Lighting.Technology = Enum.Technology.Future
Lighting.EnvironmentSpecularScale = 1
Lighting.EnvironmentDiffuseScale = 0.85

local bloom = Lighting:FindFirstChild("CleanGlassBloom") or Instance.new("BloomEffect")
bloom.Name = "CleanGlassBloom"
bloom.Enabled = true
bloom.Intensity = 0.45
bloom.Size = 18
bloom.Threshold = 1.25
bloom.Parent = Lighting

-- دالة تطبيق اللمعة على جزء واحد فقط
local function applyGlossToPart(part: Instance, intensity: number)
	if not part:IsA("BasePart") or part.Transparency >= 1 then return end

	if part.Material ~= Enum.Material.Neon then
		part.Material = Enum.Material.SmoothPlastic
	end
	part.Reflectance = math.clamp(intensity * 0.55, 0, 0.55)
end

-- دالة تطبيق اللمعة على (شخصية لاعب أو Tool وموديلاتها)
local function applyToContainer(container: Instance, intensity: number)
	if not container then return end
	intensity = math.clamp(intensity, 0, 1)

	for _, descendant in ipairs(container:GetDescendants()) do
		applyGlossToPart(descendant, intensity)
	end

	-- ضوء أبيض خفيف يضمن ظهور اللمعة حتى في الأماكن المظلمة
	local root = container:FindFirstChild("HumanoidRootPart") or container:FindFirstChild("Handle")
	if root and root:IsA("BasePart") then
		local light = root:FindFirstChild("WhiteGlossLight") or Instance.new("PointLight")
		light.Name = "WhiteGlossLight"
		light.Color = Color3.fromRGB(255, 255, 255)
		light.Brightness = intensity * 1.1
		light.Range = 7
		light.Shadows = false
		light.Parent = root
	end
end

-- دالة إعداد اللمعة لأي لاعب (سواء أنت أو لاعب آخر)
local function setupPlayer(player: Player)
	local function onCharacterAdded(character: Model)
		if not character then return end

		-- 1. تطبيق اللمعة على شخصية اللاعب وملابسه وإكسسواراته
		applyToContainer(character, GLOSS_INTENSITY)

		-- 2. مراقبة أي Tool يسحبها اللاعب ليده أو أي جزء جديد يظهر في شخصيته
		character.ChildAdded:Connect(function(child)
			task.defer(function()
				if child:IsA("Tool") or child:IsA("Accessory") then
					applyToContainer(child, GLOSS_INTENSITY)
				elseif child:IsA("BasePart") then
					applyGlossToPart(child, GLOSS_INTENSITY)
				end
			end)
		end)

		-- 3. مراقبة حقيبة اللاعب (Backpack) لتطبيق اللمعة على التولز وموديلاتها
		local backpack = player:FindFirstChild("Backpack")
		if backpack then
			for _, item in ipairs(backpack:GetChildren()) do
				if item:IsA("Tool") then
					applyToContainer(item, GLOSS_INTENSITY)
				end
			end

			backpack.ChildAdded:Connect(function(item)
				task.defer(function()
					if item:IsA("Tool") then
						applyToContainer(item, GLOSS_INTENSITY)
					end
				end)
			end)
		end
	end

	if player.Character then
		onCharacterAdded(player.Character)
	end
	player.CharacterAdded:Connect(onCharacterAdded)
end

-- تطبيق السكربت على جميع اللاعبين الحاليين في السيرفر
for _, player in ipairs(Players:GetPlayers()) do
	setupPlayer(player)
end

-- تطبيق السكربت على أي لاعب جديد يدخل السيرفر
Players.PlayerAdded:Connect(setupPlayer)

-- دعم أسلحة ويد منظور الشخص الأول (Viewmodels داخل الكاميرا فقط)
local camera = Workspace.CurrentCamera
if camera then
	for _, obj in ipairs(camera:GetDescendants()) do
		applyGlossToPart(obj, GLOSS_INTENSITY)
	end

	camera.DescendantAdded:Connect(function(obj)
		task.defer(function()
			applyGlossToPart(obj, GLOSS_INTENSITY)
		end)
	end)
end
