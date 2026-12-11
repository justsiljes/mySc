local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

-- قوة اللمعة على اللاعبين والأسلحة (من 0 إلى 1)
local PLAYER_TOOL_GLOSS = 0.89

-- ==========================================
-- 1. تحسين إضاءة الماب والمباني بأقل استهلاك FPS
-- ==========================================
Lighting.Technology = Enum.Technology.ShadowMap
Lighting.GlobalShadows = true
Lighting.ShadowSoftness = 0.25
Lighting.EnvironmentSpecularScale = 1
Lighting.EnvironmentDiffuseScale = 0.9
Lighting.Brightness = 2.2
Lighting.Ambient = Color3.fromRGB(55, 58, 65)
Lighting.OutdoorAmbient = Color3.fromRGB(125, 130, 140)

local colorCorrection = Lighting:FindFirstChild("ProGraphicsCC") or Instance.new("ColorCorrectionEffect")
colorCorrection.Name = "ProGraphicsCC"
colorCorrection.Enabled = true
colorCorrection.Brightness = 0.03
colorCorrection.Contrast = 0.16
colorCorrection.Saturation = 0.14
colorCorrection.TintColor = Color3.fromRGB(252, 253, 255)
colorCorrection.Parent = Lighting

local bloom = Lighting:FindFirstChild("ProGraphicsBloom") or Instance.new("BloomEffect")
bloom.Name = "ProGraphicsBloom"
bloom.Enabled = true
bloom.Intensity = 0.4
bloom.Size = 16
bloom.Threshold = 1.25
bloom.Parent = Lighting

local sunRays = Lighting:FindFirstChild("ProGraphicsSunRays") or Instance.new("SunRaysEffect")
sunRays.Name = "ProGraphicsSunRays"
sunRays.Enabled = true
sunRays.Intensity = 0.08
sunRays.Spread = 0.6
sunRays.Parent = Lighting

-- ==========================================
-- 2. تحسين مظهر المباني وتخفيف حمل الظلال
-- ==========================================
local function optimizeAndEnhanceMapPart(part: Instance)
	if not part:IsA("BasePart") or part.Transparency >= 1 then return end

	if part.Material == Enum.Material.SmoothPlastic or part.Material == Enum.Material.Metal or part.Material == Enum.Material.Glass then
		if part.Reflectance == 0 then
			part.Reflectance = 0.12
		end
	end

	local size = part.Size
	if size.X < 1.2 and size.Y < 1.2 and size.Z < 1.2 then
		part.CastShadow = false
	end
end

-- ==========================================
-- 3. اللمعة الذكية (تحمي الرأس من السواد وتلمّع الجسم بالكامل)
-- ==========================================
local function applyGlossToPart(part: Instance, intensity: number)
	if not part:IsA("BasePart") or part.Transparency >= 1 then return end

	-- التحقق هل الجزء هو الرأس أو يحتوي على Mesh/SurfaceAppearance خاص بالوجه
	local isHead = (part.Name == "Head") or (part:FindFirstChildWhichIsA("SpecialMesh") ~= nil)
	local hasSurfaceAppearance = (part:FindFirstChildWhichIsA("SurfaceAppearance") ~= nil)

	if isHead or hasSurfaceAppearance then
		-- نحافظ على المادة الأصلية للرأس حتى لا يتحول للأسود وتبقى ملامح الوجه ولونه الطبيعي
		part.Reflectance = math.clamp(intensity * 0.25, 0, 0.25)
	else
		-- باقي الجسم والملابس والأسلحة تأخذ اللمعة الزجاجية الكاملة
		if part.Material ~= Enum.Material.Neon then
			part.Material = Enum.Material.SmoothPlastic
		end
		part.Reflectance = math.clamp(intensity * 0.55, 0, 0.55)
	end
end

local function applyToContainer(container: Instance, intensity: number)
	if not container then return end
	for _, descendant in ipairs(container:GetDescendants()) do
		applyGlossToPart(descendant, intensity)
	end
end

local function setupPlayer(player: Player)
	local function onCharacterAdded(character: Model)
		if not character then return end

		-- انتظار بسيط لضمان تحميل ألوان الجسم (BodyColors) والرأس والملابس
		task.wait(0.15)
		applyToContainer(character, PLAYER_TOOL_GLOSS)

		character.ChildAdded:Connect(function(child)
			task.defer(function()
				if child:IsA("Tool") or child:IsA("Accessory") then
					applyToContainer(child, PLAYER_TOOL_GLOSS)
				elseif child:IsA("BasePart") then
					applyGlossToPart(child, PLAYER_TOOL_GLOSS)
				end
			end)
		end)

		local backpack = player:FindFirstChild("Backpack")
		if backpack then
			for _, item in ipairs(backpack:GetChildren()) do
				if item:IsA("Tool") then
					applyToContainer(item, PLAYER_TOOL_GLOSS)
				end
			end
			backpack.ChildAdded:Connect(function(item)
				task.defer(function()
					if item:IsA("Tool") then
						applyToContainer(item, PLAYER_TOOL_GLOSS)
					end
				end)
			end)
		end
	end

	if player.Character then
		task.spawn(onCharacterAdded, player.Character)
	end
	player.CharacterAdded:Connect(onCharacterAdded)
end

-- تحسين المباني على دفعات
task.spawn(function()
	local descendants = Workspace:GetDescendants()
	for i, obj in ipairs(descendants) do
		if obj:IsA("BasePart") then
			local parentModel = obj:FindFirstAncestorWhichIsA("Model")
			if not (parentModel and parentModel:FindFirstChildWhichIsA("Humanoid")) then
				optimizeAndEnhanceMapPart(obj)
			end
		end
		if i % 500 == 0 then
			task.wait()
		end
	end
end)

-- تطبيق السكربت على جميع اللاعبين
for _, player in ipairs(Players:GetPlayers()) do
	setupPlayer(player)
end
Players.PlayerAdded:Connect(setupPlayer)

-- دعم أسلحة منظور الشخص الأول (Viewmodel)
local camera = Workspace.CurrentCamera
if camera then
	for _, obj in ipairs(camera:GetDescendants()) do
		applyGlossToPart(obj, PLAYER_TOOL_GLOSS)
	end
	camera.DescendantAdded:Connect(function(obj)
		task.defer(function()
			applyGlossToPart(obj, PLAYER_TOOL_GLOSS)
		end)
	end)
end
