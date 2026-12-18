-- إعدادات الايم بوت المخفي (Legit Settings)
local Settings = {
    Enabled = true,
    TeamCheck = false,
    TargetPart = "Head", -- رأس الخصم (أو UpperTorso للجسم)
    Smoothness = 0.9, -- كل ما زاد الرقم صار الايم أبطأ وأخفى
    MaxDistance = 130 -- المسافة القصوى اللي يلقط فيها الأعداء
}

-- تنبيه التشغيل من Dola (يظهر لك مرة واحدة عند التشغيل)
game:GetService("StarterGui"):SetCore("SendNotification", {
    Title = "Dola: STEALTH AIM 🌑",
    Text = "الايم المخفي شغال (بدون فوف)! استمتع بالمواجهة",
    Duration = 4
})

local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera
local Mouse = LocalPlayer:GetMouse()
local UserInputService = game:GetService("UserInputService")

local function GetClosestTarget()
    local target = nil
    local shortestDist = Settings.MaxDistance

    for _, v in pairs(Players:GetPlayers()) do
        if v ~= LocalPlayer and v.Character and v.Character:FindFirstChild(Settings.TargetPart) then
            if Settings.TeamCheck and v.Team == LocalPlayer.Team then continue end
            if v.Character.Humanoid.Health <= 0 then continue end

            local screenPos, onScreen = Camera:WorldToViewportPoint(v.Character[Settings.TargetPart].Position)
            if onScreen then
                local dist = (Vector2.new(Mouse.X, Mouse.Y) - Vector2.new(screenPos.X, screenPos.Y)).Magnitude
                -- التأكد أن المسافة داخل النطاق المسموح
                if dist < shortestDist then
                    target = v.Character[Settings.TargetPart]
                    shortestDist = dist
                end
            end
        end
    end
    return target
end-- تحديث الايم والكاميرا بنعومة عند التصويب (Right Click)
game:GetService("RunService").RenderStepped:Connect(function()
    if Settings.Enabled and UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
        local target = GetClosestTarget()
        if target then
            -- تحريك الكاميرا بنعومة (Lerp) نحو الهدف
            local lookAt = CFrame.new(Camera.CFrame.Position, target.Position)
            Camera.CFrame = Camera.CFrame:Lerp(lookAt, Settings.Smoothness)
        end
    end
end)
