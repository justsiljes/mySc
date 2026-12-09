local playersService = game:GetService("Players")
local runService = game:GetService("RunService")
local userInputService = game:GetService("UserInputService")
local workspaceService = game:GetService("Workspace")

local localPlayer = playersService.LocalPlayer
local camera = workspaceService.CurrentCamera
local mouse = localPlayer:GetMouse()

-- الإعدادات الأساسية
local silentAimEnabled = false
local fovRadius = 28.2 -- حجم الـ FOV الظاهر
local hitChance = 83 -- نسبة الإصابة
local targetPartName = "Head"
local toggleKey = Enum.KeyCode.P

-- تحديد الهدف الأقرب داخل الـ FOV
local function getClosestTarget()
    local closestPart = nil
    local shortestDistance = fovRadius
    local mousePos = userInputService:GetMouseLocation()

    for _, player in ipairs(playersService:GetPlayers()) do
        if player ~= localPlayer and player.Team ~= localPlayer.Team then
            local character = player.Character
            if character and character:FindFirstChild("Humanoid") and character.Humanoid.Health > 0 then
                local targetPart = character:FindFirstChild(targetPartName)
                if targetPart then
                    local screenPos, onScreen = camera:WorldToViewportPoint(targetPart.Position)
                    if onScreen then
                        local distance = (Vector2.new(screenPos.X, screenPos.Y) - mousePos).Magnitude
                        if distance < shortestDistance then
                            -- التحقق من نسبة الحظ (50%)
                            if math.random(1, 100) <= hitChance then
                                shortestDistance = distance
                                closestPart = targetPart
                            end
                        end
                    end
                end
            end
        end
    end

    return closestPart
end

local currentTarget = nil

runService.RenderStepped:Connect(function()
    if silentAimEnabled then
        currentTarget = getClosestTarget()
    else
        currentTarget = nil
    end
end)

-- اختراق الماوس والـ Raycast لتوجيه الطلقات تلقائياً
local oldIndex
oldIndex = hookmetamethod(game, "__index", newcclosure(function(self, key)
    if silentAimEnabled and currentTarget and not checkcaller() then
        if self == mouse then
            if key == "Hit" then
                return currentTarget.CFrame
            elseif key == "Target" then
                return currentTarget
            end
        end
    end
    return oldIndex(self, key)
end))

local oldNamecall
oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
    local method = getnamecallmethod()
    local args = {...}

    if silentAimEnabled and currentTarget and not checkcaller() then
        if method == "Raycast" and self == workspaceService then
            if typeof(args[1]) == "Vector3" and typeof(args[2]) == "Vector3" then
                args[2] = (currentTarget.Position - args[1]).Unit * args[2].Magnitude
                return oldNamecall(self, unpack(args))
            end
        elseif method == "FindPartOnRayWithIgnoreList" or method == "FindPartOnRay" or method == "FindPartOnRayWithWhitelist" then
            if typeof(args[1]) == "Ray" then
                local origin = args[1].Origin
                local mag = args[1].Direction.Magnitude
                args[1] = Ray.new(origin, (currentTarget.Position - origin).Unit * mag)
                return oldNamecall(self, unpack(args))
            end
        end
    end

    return oldNamecall(self, ...)
end))

-- التبديل باستخدام toggleKey (F2) مع إطفاء تلقائي بعد 1.8 ثانية
local autoDisableThread: thread? = nil

userInputService.InputBegan:Connect(function(input, gameProcessed)
	if not gameProcessed and input.KeyCode == toggleKey then
		-- إلغاء أي مؤقت سابق قيد التشغيل لمنع التداخل
		if autoDisableThread then
			task.cancel(autoDisableThread)
			autoDisableThread = nil
		end

		silentAimEnabled = not silentAimEnabled

		-- إذا اشتغل، نبدأ مؤقت الـ 1.8 ثانية لإعادته إلى false
		if silentAimEnabled then
			autoDisableThread = task.delay(1.3, function()
				silentAimEnabled = false
				autoDisableThread = nil
			end)
		end
	end
end)
