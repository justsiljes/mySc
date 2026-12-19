-- Services
local lighting = game:GetService("Lighting")
local players = game:GetService("Players")

local localPlayer = players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

--------------------------------------------------------------------------------
-- 0. إعداد السماء المخصصة (Custom Sky)
--------------------------------------------------------------------------------
local CUSTOM_SKY_NAME = "MyCustomSky"

local skyTextures = {
    SkyboxBk = "rbxassetid://16573631102", -- الخلف (Back)
    SkyboxDn = "rbxassetid://16573631950", -- الأسفل (Down)
    SkyboxFt = "rbxassetid://16573632795", -- الأمام (Front)
    SkyboxLf = "rbxassetid://16573633258", -- اليسار (Left)
    SkyboxRt = "rbxassetid://16573633908", -- اليمين (Right)
    SkyboxUp = "rbxassetid://16573634370", -- الأعلى (Up)
}

local function applyCustomSky()
    -- التأكد من عدم تكرار السماء المخصصة
    if lighting:FindFirstChild(CUSTOM_SKY_NAME) then return end

    local sky = Instance.new("Sky")
    sky.Name = CUSTOM_SKY_NAME
    sky.SkyboxBk = skyTextures.SkyboxBk
    sky.SkyboxDn = skyTextures.SkyboxDn
    sky.SkyboxFt = skyTextures.SkyboxFt
    sky.SkyboxLf = skyTextures.SkyboxLf
    sky.SkyboxRt = skyTextures.SkyboxRt
    sky.SkyboxUp = skyTextures.SkyboxUp
    
    -- إظهار الشمس والقمر والنجوم كما في الصورة
    sky.CelestialBodiesShown = true 
    
    sky.Parent = lighting
end

--------------------------------------------------------------------------------
-- 1. حذف التأثيرات من Lighting + السماء القديمة
--------------------------------------------------------------------------------
local function removeLightingEffects(child)
    -- منع حذف سمائك المخصصة
    if child.Name == CUSTOM_SKY_NAME then return end

    if child:IsA("Sky") -- حذف أي سماء أخرى تضعها اللعبة
        or child:IsA("ColorCorrectionEffect")
        or child:IsA("BlurEffect")
        or child:IsA("Atmosphere")
        or child.Name:lower():find("colorcorrection")
        or child.Name:lower():find("blur")
        or child.Name:lower():find("atmosphere") then
        child:Destroy()
    end
end

-- حذف التأثيرات والسماء الموجودة حالياً
for _, child in ipairs(lighting:GetChildren()) do
    removeLightingEffects(child)
end

-- تطبيق السماء المخصصة
applyCustomSky()

-- مراقبة أي إضافة جديدة في Lighting
lighting.ChildAdded:Connect(function(child)
    removeLightingEffects(child)
    task.wait()
    applyCustomSky()
end)

--------------------------------------------------------------------------------
-- 2. حذف OxygenBar من PlayerGui
--------------------------------------------------------------------------------
local function checkAndDestroyOxygenBar(descendant)
    if descendant.Name == "OxygenBar" then
        descendant:Destroy()
    end
end

for _, descendant in ipairs(playerGui:GetDescendants()) do
    checkAndDestroyOxygenBar(descendant)
end

playerGui.DescendantAdded:Connect(checkAndDestroyOxygenBar)

