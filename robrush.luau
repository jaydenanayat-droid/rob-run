-- ROB RUSH | ESP + Aimbot
-- PlaceId: 134478737307892
-- Build data from: discovery dump (Dec 2026)
-- Game data: RRHitHead, Hitbox_Chest, Hitbox_Belly, Hitbox_Legs
--            RRPlacedItem (loot), RRCargo (cargo), Cars (vehicles), RRNpcs (NPCs)
--            No Teams — cop detection via PoliceBody cosmetic, criminal via Mask parts
--            Custom weapon system (no Tool objects), Combat remote, RRAimSights GUI
-- Anti-cheat: RRACGuardEvent, RRCheatTest exist — ESP uses Drawing API (no game instances modified)

assert(mousemoverel, "Your executor doesn't support mousemoverel — needed for aimbot~")

----------------------------------------------------------------
-- cleanup on re-execute
----------------------------------------------------------------
if getgenv().__ROBRUSH_CLEANUP then
    pcall(getgenv().__ROBRUSH_CLEANUP)
end

local running = true
local connections = {}
local drawings = {}

local function connect(signal, fn)
    local conn = signal:Connect(fn)
    table.insert(connections, conn)
    return conn
end

getgenv().__ROBRUSH_CLEANUP = function()
    running = false
    for _, conn in ipairs(connections) do
        pcall(function() conn:Disconnect() end)
    end
    for _, tbl in pairs(drawings) do
        if type(tbl) == "table" then
            for _, d in pairs(tbl) do
                pcall(function() d:Remove() end)
            end
        end
    end
    if getgenv().__ROBRUSH_RENDER then
        pcall(function()
            game:GetService("RunService"):UnbindFromRenderStep("RobRushESP")
        end)
    end
    if getgenv().__ROBRUSH_GUI then
        pcall(function() getgenv().__ROBRUSH_GUI:Destroy() end)
    end
    connections = {}
    drawings = {}
end

----------------------------------------------------------------
-- services
----------------------------------------------------------------
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local lp = Players.LocalPlayer
local cam = Workspace.CurrentCamera

----------------------------------------------------------------
-- config
----------------------------------------------------------------
local Config = {
    -- ESP
    EspPlayers     = true,
    EspItems       = true,
    EspCargo       = true,
    EspCars        = false,
    EspNpcs        = false,

    -- ESP settings
    EspBoxes       = true,
    EspNames       = true,
    EspHealth      = true,
    EspTracers     = true,
    EspDistance     = true,
    EspSkeleton    = true,
    MaxEspDist     = 800,

    -- Aimbot
    AimbotEnabled  = false,
    AimbotKey      = Enum.UserInputType.MouseButton2, -- RMB to lock on while aiming
    AimbotBone     = "Hitbox_Chest", -- bigger hitbox, more forgiving. change to "RRHitHead" for headshots
    Smoothing      = 1.0, -- 1.0 = instant snap
    AimbotFOV      = 300,
    ShowFOV        = true,
    WallCheck      = false, -- OFF = lock through walls
    TargetInCars   = true, -- lock onto players sitting in vehicles
    RecoilControl  = true,
    RecoilAmount   = 1.5, -- pixels/frame downward pull — UNCALIBRATED, tune in-game

    -- Colors
    ColorCop       = Color3.fromRGB(80, 140, 255),   -- blue
    ColorCriminal  = Color3.fromRGB(255, 80, 80),    -- red
    ColorCivilian  = Color3.fromRGB(220, 220, 220),  -- white/gray
    ColorItem      = Color3.fromRGB(255, 220, 50),   -- gold
    ColorCargo     = Color3.fromRGB(255, 160, 40),   -- orange
    ColorCar       = Color3.fromRGB(50, 220, 220),   -- cyan
    ColorNpc       = Color3.fromRGB(160, 160, 160),  -- gray
}

----------------------------------------------------------------
-- helpers
----------------------------------------------------------------
local function screenCenter()
    local vp = cam.ViewportSize
    return Vector2.new(vp.X / 2, vp.Y / 2)
end

local function worldToScreen(pos)
    local sp, onScreen = cam:WorldToViewportPoint(pos)
    return Vector2.new(sp.X, sp.Y), onScreen, sp.Z
end

-- detect role by scanning character parts
local function getPlayerRole(character)
    if not character then return "civilian" end
    for _, part in ipairs(character:GetChildren()) do
        local name = part.Name:lower()
        if name == "policebody" or name:find("police") then
            return "cop"
        end
    end
    -- check for mask (criminal)
    for _, part in ipairs(character:GetChildren()) do
        local name = part.Name
        if name == "Mask" or name:match("^Mask%d") then
            return "criminal"
        end
    end
    return "civilian"
end

local function getRoleColor(role)
    if role == "cop" then return Config.ColorCop
    elseif role == "criminal" then return Config.ColorCriminal
    else return Config.ColorCivilian end
end

local function getTargetBone(character)
    -- prefer custom hitbox
    local bone = character:FindFirstChild(Config.AimbotBone)
    if bone then return bone end
    -- fallback: Head, then UpperTorso (better than HRP for crouched players),
    -- then HumanoidRootPart
    bone = character:FindFirstChild("Head")
    if bone then return bone end
    bone = character:FindFirstChild("UpperTorso")
    if bone then return bone end
    bone = character:FindFirstChild("HumanoidRootPart")
    return bone
end

local function isAlive(character)
    if not character then return false end
    local hum = character:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then return false end
    -- skip if they have respawn immunity
    if character:FindFirstChild("RRRespawnImmune") then return false end
    return true
end

local function isInVehicle(character)
    if not character then return false end
    local hum = character:FindFirstChildOfClass("Humanoid")
    if hum and hum.SeatPart then return true end
    return false
end

local function isVisible(origin, target)
    if not Config.WallCheck then return true end -- wall check OFF = always visible
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = {lp.Character, cam}
    local dir = (target - origin)
    local result = Workspace:Raycast(origin, dir, params)
    if not result then return true end
    -- check if hit is part of target's character
    return false
end

----------------------------------------------------------------
-- skeleton bone connections (R15)
----------------------------------------------------------------
local SKELETON_BONES = {
    {"Head", "UpperTorso"},
    {"UpperTorso", "LowerTorso"},
    {"UpperTorso", "LeftUpperArm"},
    {"LeftUpperArm", "LeftLowerArm"},
    {"LeftLowerArm", "LeftHand"},
    {"UpperTorso", "RightUpperArm"},
    {"RightUpperArm", "RightLowerArm"},
    {"RightLowerArm", "RightHand"},
    {"LowerTorso", "LeftUpperLeg"},
    {"LeftUpperLeg", "LeftLowerLeg"},
    {"LeftLowerLeg", "LeftFoot"},
    {"LowerTorso", "RightUpperLeg"},
    {"RightUpperLeg", "RightLowerLeg"},
    {"RightLowerLeg", "RightFoot"},
}
local NUM_BONES = #SKELETON_BONES

----------------------------------------------------------------
-- item value reader
-- tries: NumberValue "Value", attribute "Value", attribute "Price",
-- attribute "RRValue", or parse from name (e.g. "RRPlacedItem_gold_500")
----------------------------------------------------------------
local function getItemValue(item)
    -- check for a Value child
    local valObj = item:FindFirstChild("Value")
    if valObj and valObj:IsA("NumberValue") then
        return valObj.Value
    end
    -- check attributes
    local attrs = {"Value", "Price", "RRValue", "RRPrice"}
    for _, attr in ipairs(attrs) do
        local v = item:GetAttribute(attr)
        if v and type(v) == "number" then return v end
    end
    -- try parsing from name
    local numStr = item.Name:match("(%d+)$")
    if numStr then return tonumber(numStr) end
    -- check Loot module prices if available
    return nil
end

local function getItemLabel(item)
    -- build a friendly name
    local name = item.Name:gsub("RRPlacedItem", ""):gsub("_", " "):match("^%s*(.-)%s*$")
    if name == "" then name = "LOOT" end
    name = name:upper()
    local val = getItemValue(item)
    if val and val > 0 then
        name = name .. " $" .. tostring(math.floor(val))
    end
    return name
end

----------------------------------------------------------------
-- drawing factory
----------------------------------------------------------------
local function makeEspSet()
    local box = Drawing.new("Square")
    box.Thickness = 1
    box.Filled = false
    box.Visible = false

    local name = Drawing.new("Text")
    name.Size = 13
    name.Center = true
    name.Outline = true
    name.Visible = false

    local healthBar = Drawing.new("Line")
    healthBar.Thickness = 2
    healthBar.Visible = false

    local healthBarBg = Drawing.new("Line")
    healthBarBg.Thickness = 2
    healthBarBg.Color = Color3.fromRGB(40, 40, 40)
    healthBarBg.Visible = false

    local tracer = Drawing.new("Line")
    tracer.Thickness = 1
    tracer.Visible = false

    local distText = Drawing.new("Text")
    distText.Size = 11
    distText.Center = true
    distText.Outline = true
    distText.Visible = false

    -- skeleton lines
    local skeleton = {}
    for i = 1, NUM_BONES do
        local line = Drawing.new("Line")
        line.Thickness = 1
        line.Visible = false
        skeleton[i] = line
    end

    return {
        box = box,
        name = name,
        healthBar = healthBar,
        healthBarBg = healthBarBg,
        tracer = tracer,
        distText = distText,
        skeleton = skeleton,
    }
end

local function makeSimpleEsp()
    local name = Drawing.new("Text")
    name.Size = 12
    name.Center = true
    name.Outline = true
    name.Visible = false

    local tracer = Drawing.new("Line")
    tracer.Thickness = 1
    tracer.Visible = false

    return { name = name, tracer = tracer }
end

local function hideEspSet(esp)
    for k, d in pairs(esp) do
        if k == "skeleton" then
            for _, line in ipairs(d) do
                line.Visible = false
            end
        else
            d.Visible = false
        end
    end
end

----------------------------------------------------------------
-- player ESP storage
----------------------------------------------------------------
local playerEsp = {} -- [player] = espSet

local function ensurePlayerEsp(player)
    if not playerEsp[player] then
        local esp = makeEspSet()
        playerEsp[player] = esp
        drawings["player_" .. player.UserId] = esp
    end
    return playerEsp[player]
end

local function cleanPlayerEsp(player)
    local esp = playerEsp[player]
    if esp then
        hideEspSet(esp)
        for k, d in pairs(esp) do
            if k == "skeleton" then
                for _, line in ipairs(d) do
                    pcall(function() line:Remove() end)
                end
            else
                pcall(function() d:Remove() end)
            end
        end
        playerEsp[player] = nil
        drawings["player_" .. player.UserId] = nil
    end
end

----------------------------------------------------------------
-- item/cargo/car/npc ESP storage
----------------------------------------------------------------
local worldEsp = {} -- [instance] = simpleEsp

local function ensureWorldEsp(inst)
    if not worldEsp[inst] then
        local esp = makeSimpleEsp()
        worldEsp[inst] = esp
        drawings["world_" .. tostring(inst:GetDebugId())] = esp
    end
    return worldEsp[inst]
end

local function cleanWorldEsp(inst)
    local esp = worldEsp[inst]
    if esp then
        hideEspSet(esp)
        for _, d in pairs(esp) do
            pcall(function() d:Remove() end)
        end
        worldEsp[inst] = nil
    end
end

----------------------------------------------------------------
-- aimbot FOV circle
----------------------------------------------------------------
local fovCircle = Drawing.new("Circle")
fovCircle.Thickness = 1
fovCircle.Color = Color3.fromRGB(255, 255, 255)
fovCircle.Transparency = 0.4
fovCircle.Filled = false
fovCircle.NumSides = 60
fovCircle.Visible = false

----------------------------------------------------------------
-- aimbot state
----------------------------------------------------------------
local aimTarget = nil
local aiming = false
local shooting = false -- track LMB for recoil comp

----------------------------------------------------------------
-- render loop
----------------------------------------------------------------
local function renderStep()
    if not running then return end

    local myChar = lp.Character
    local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
    local myPos = myRoot and myRoot.Position
    local center = screenCenter()

    -- FOV circle
    fovCircle.Position = center
    fovCircle.Radius = Config.AimbotFOV
    fovCircle.Visible = Config.ShowFOV and Config.AimbotEnabled

    ----------------------------------------------------------------
    -- player ESP
    ----------------------------------------------------------------
    for _, player in ipairs(Players:GetPlayers()) do
        if player == lp then continue end

        local esp = ensurePlayerEsp(player)
        local character = player.Character

        if not Config.EspPlayers or not isAlive(character) or not myPos then
            hideEspSet(esp)
            continue
        end

        local root = character:FindFirstChild("HumanoidRootPart")
        local head = character:FindFirstChild("Head")
        if not root or not head then
            hideEspSet(esp)
            continue
        end

        local dist = (root.Position - myPos).Magnitude
        if dist > Config.MaxEspDist then
            hideEspSet(esp)
            continue
        end

        local rootScreen, rootOnScreen, rootZ = worldToScreen(root.Position)
        local headScreen = worldToScreen(head.Position + Vector3.new(0, 1, 0))
        local feetScreen = worldToScreen(root.Position - Vector3.new(0, 3, 0))

        if not rootOnScreen and rootZ <= 0 then
            hideEspSet(esp)
            continue
        end

        local role = getPlayerRole(character)
        local color = getRoleColor(role)
        local hum = character:FindFirstChildOfClass("Humanoid")
        local hp = hum and hum.Health or 0
        local maxHp = hum and hum.MaxHealth or 100

        -- box
        local boxH = math.abs(feetScreen.Y - headScreen.Y)
        local boxW = boxH * 0.55

        if Config.EspBoxes and rootOnScreen then
            esp.box.Size = Vector2.new(boxW, boxH)
            esp.box.Position = Vector2.new(rootScreen.X - boxW / 2, headScreen.Y)
            esp.box.Color = color
            esp.box.Visible = true
        else
            esp.box.Visible = false
        end

        -- name + role tag
        local roleTag = role == "cop" and " [COP]" or (role == "criminal" and " [CRIM]" or "")
        if Config.EspNames then
            esp.name.Text = player.DisplayName .. roleTag
            esp.name.Position = Vector2.new(rootScreen.X, headScreen.Y - 16)
            esp.name.Color = color
            esp.name.Visible = rootOnScreen
        else
            esp.name.Visible = false
        end

        -- health bar (left side of box)
        if Config.EspHealth and rootOnScreen then
            local barX = rootScreen.X - boxW / 2 - 4
            local barTop = headScreen.Y
            local barBot = headScreen.Y + boxH
            local hpFrac = math.clamp(hp / maxHp, 0, 1)
            local barFilled = barBot - (boxH * hpFrac)

            esp.healthBarBg.From = Vector2.new(barX, barTop)
            esp.healthBarBg.To = Vector2.new(barX, barBot)
            esp.healthBarBg.Visible = true

            local hpColor = Color3.fromRGB(
                255 * (1 - hpFrac),
                255 * hpFrac,
                0
            )
            esp.healthBar.From = Vector2.new(barX, barFilled)
            esp.healthBar.To = Vector2.new(barX, barBot)
            esp.healthBar.Color = hpColor
            esp.healthBar.Visible = true
        else
            esp.healthBar.Visible = false
            esp.healthBarBg.Visible = false
        end

        -- tracer
        if Config.EspTracers then
            esp.tracer.From = Vector2.new(center.X, cam.ViewportSize.Y)
            esp.tracer.To = rootScreen
            esp.tracer.Color = color
            esp.tracer.Visible = rootOnScreen
        else
            esp.tracer.Visible = false
        end

        -- distance
        if Config.EspDistance and rootOnScreen then
            esp.distText.Text = math.floor(dist) .. "m"
            esp.distText.Position = Vector2.new(rootScreen.X, headScreen.Y + boxH + 2)
            esp.distText.Color = color
            esp.distText.Visible = true
        else
            esp.distText.Visible = false
        end

        -- skeleton
        if Config.EspSkeleton and rootOnScreen then
            for i, bonePair in ipairs(SKELETON_BONES) do
                local partA = character:FindFirstChild(bonePair[1])
                local partB = character:FindFirstChild(bonePair[2])
                local line = esp.skeleton[i]
                if partA and partB then
                    local spA, onA = worldToScreen(partA.Position)
                    local spB, onB = worldToScreen(partB.Position)
                    if onA and onB then
                        line.From = spA
                        line.To = spB
                        line.Color = color
                        line.Visible = true
                    else
                        line.Visible = false
                    end
                else
                    line.Visible = false
                end
            end
        else
            for i = 1, NUM_BONES do
                esp.skeleton[i].Visible = false
            end
        end
    end

    ----------------------------------------------------------------
    -- item ESP (RRPlacedItem in Workspace)
    ----------------------------------------------------------------
    if Config.EspItems and myPos then
        for _, child in ipairs(Workspace:GetChildren()) do
            if child.Name == "RRPlacedItem" and child:IsA("BasePart") then
                local dist = (child.Position - myPos).Magnitude
                if dist <= Config.MaxEspDist then
                    local esp = ensureWorldEsp(child)
                    local sp, onScreen = worldToScreen(child.Position)
                    if onScreen then
                        esp.name.Text = getItemLabel(child) .. " [" .. math.floor(dist) .. "m]"
                        esp.name.Position = sp
                        esp.name.Color = Config.ColorItem
                        esp.name.Visible = true

                        if Config.EspTracers then
                            esp.tracer.From = Vector2.new(center.X, cam.ViewportSize.Y)
                            esp.tracer.To = sp
                            esp.tracer.Color = Config.ColorItem
                            esp.tracer.Visible = true
                        else
                            esp.tracer.Visible = false
                        end
                    else
                        hideEspSet(esp)
                    end
                else
                    local esp = worldEsp[child]
                    if esp then hideEspSet(esp) end
                end
            end
        end
    else
        -- hide all item ESP
        for inst, esp in pairs(worldEsp) do
            if inst.Name == "RRPlacedItem" then
                hideEspSet(esp)
            end
        end
    end

    ----------------------------------------------------------------
    -- cargo ESP
    ----------------------------------------------------------------
    local cargoFolder = Workspace:FindFirstChild("RRCargo")
    if Config.EspCargo and cargoFolder and myPos then
        for _, cargo in ipairs(cargoFolder:GetChildren()) do
            if cargo:IsA("Model") then
                local primary = cargo.PrimaryPart or cargo:FindFirstChildWhichIsA("BasePart")
                if primary then
                    local dist = (primary.Position - myPos).Magnitude
                    if dist <= Config.MaxEspDist then
                        local esp = ensureWorldEsp(cargo)
                        local sp, onScreen = worldToScreen(primary.Position)
                        -- friendly name from model name
                        local label = cargo.Name:gsub("Cargo_", ""):gsub("_", " "):upper()
                        if onScreen then
                            esp.name.Text = label .. " [" .. math.floor(dist) .. "m]"
                            esp.name.Position = sp
                            esp.name.Color = Config.ColorCargo
                            esp.name.Visible = true

                            if Config.EspTracers then
                                esp.tracer.From = Vector2.new(center.X, cam.ViewportSize.Y)
                                esp.tracer.To = sp
                                esp.tracer.Color = Config.ColorCargo
                                esp.tracer.Visible = true
                            else
                                esp.tracer.Visible = false
                            end
                        else
                            hideEspSet(esp)
                        end
                    else
                        local esp = worldEsp[cargo]
                        if esp then hideEspSet(esp) end
                    end
                end
            end
        end
    else
        -- hide all cargo ESP
        if cargoFolder then
            for _, cargo in ipairs(cargoFolder:GetChildren()) do
                local esp = worldEsp[cargo]
                if esp then hideEspSet(esp) end
            end
        end
    end

    ----------------------------------------------------------------
    -- car ESP
    ----------------------------------------------------------------
    local carsFolder = Workspace:FindFirstChild("Cars")
    if Config.EspCars and carsFolder and myPos then
        for _, car in ipairs(carsFolder:GetChildren()) do
            if car:IsA("Model") then
                local primary = car.PrimaryPart or car:FindFirstChildWhichIsA("BasePart")
                if primary then
                    local dist = (primary.Position - myPos).Magnitude
                    if dist <= Config.MaxEspDist then
                        local esp = ensureWorldEsp(car)
                        local sp, onScreen = worldToScreen(primary.Position)
                        if onScreen then
                            esp.name.Text = car.Name .. " [" .. math.floor(dist) .. "m]"
                            esp.name.Position = sp
                            esp.name.Color = Config.ColorCar
                            esp.name.Visible = true

                            if Config.EspTracers then
                                esp.tracer.From = Vector2.new(center.X, cam.ViewportSize.Y)
                                esp.tracer.To = sp
                                esp.tracer.Color = Config.ColorCar
                                esp.tracer.Visible = true
                            else
                                esp.tracer.Visible = false
                            end
                        else
                            hideEspSet(esp)
                        end
                    else
                        local esp = worldEsp[car]
                        if esp then hideEspSet(esp) end
                    end
                end
            end
        end
    else
        -- hide all car ESP
        if carsFolder then
            for _, car in ipairs(carsFolder:GetChildren()) do
                local esp = worldEsp[car]
                if esp then hideEspSet(esp) end
            end
        end
    end

    ----------------------------------------------------------------
    -- NPC ESP
    ----------------------------------------------------------------
    local npcFolder = Workspace:FindFirstChild("RRNpcs")
    if Config.EspNpcs and npcFolder and myPos then
        for _, npc in ipairs(npcFolder:GetChildren()) do
            if npc:IsA("Model") then
                local primary = npc.PrimaryPart or npc:FindFirstChild("HumanoidRootPart") or npc:FindFirstChildWhichIsA("BasePart")
                if primary then
                    local dist = (primary.Position - myPos).Magnitude
                    if dist <= Config.MaxEspDist then
                        local esp = ensureWorldEsp(npc)
                        local sp, onScreen = worldToScreen(primary.Position)
                        if onScreen then
                            esp.name.Text = npc.Name .. " [" .. math.floor(dist) .. "m]"
                            esp.name.Position = sp
                            esp.name.Color = Config.ColorNpc
                            esp.name.Visible = true
                            esp.tracer.Visible = false -- no tracers for NPCs
                        else
                            hideEspSet(esp)
                        end
                    else
                        local esp = worldEsp[npc]
                        if esp then hideEspSet(esp) end
                    end
                end
            end
        end
    else
        -- hide all NPC ESP
        if npcFolder then
            for _, npc in ipairs(npcFolder:GetChildren()) do
                local esp = worldEsp[npc]
                if esp then hideEspSet(esp) end
            end
        end
    end

    ----------------------------------------------------------------
    -- aimbot
    ----------------------------------------------------------------
    if Config.AimbotEnabled and aiming and myPos then
        -- find best target
        local bestPlayer = nil
        local bestDist = Config.AimbotFOV

        for _, player in ipairs(Players:GetPlayers()) do
            if player == lp then continue end
            local character = player.Character
            if not isAlive(character) then continue end

            -- skip players in vehicles if setting is off
            if not Config.TargetInCars and isInVehicle(character) then continue end

            local bone = getTargetBone(character)
            if not bone then continue end

            local sp, onScreen = worldToScreen(bone.Position)
            if not onScreen then continue end

            local screenDist = (sp - center).Magnitude
            if screenDist > Config.AimbotFOV then continue end

            if Config.WallCheck and not isVisible(cam.CFrame.Position, bone.Position) then
                continue
            end

            if screenDist < bestDist then
                bestDist = screenDist
                bestPlayer = player
            end
        end

        aimTarget = bestPlayer

        if aimTarget and aimTarget.Character then
            local bone = getTargetBone(aimTarget.Character)
            if bone then
                local sp, onScreen = worldToScreen(bone.Position)
                if onScreen then
                    local dx = sp.X - center.X
                    local dy = sp.Y - center.Y
                    local alpha = math.clamp(Config.Smoothing, 0.01, 1.0)
                    dx = dx * alpha
                    dy = dy * alpha

                    -- recoil compensation: only pull down when actually shooting (LMB held)
                    local recoilY = 0
                    if Config.RecoilControl and shooting then
                        recoilY = -Config.RecoilAmount -- negative = pull down to counter upward recoil
                    end

                    local finalDx = math.floor(dx)
                    local finalDy = math.floor(dy + recoilY)
                    if math.abs(finalDx) > 0 or math.abs(finalDy) > 0 then
                        mousemoverel(finalDx, finalDy)
                    end
                end
            end
        end
    end
end

getgenv().__ROBRUSH_RENDER = true
RunService:BindToRenderStep("RobRushESP", Enum.RenderPriority.Camera.Value + 1, renderStep)

----------------------------------------------------------------
-- aimbot input
----------------------------------------------------------------
connect(UserInputService.InputBegan, function(input, gpe)
    -- aimbot key: ignore gpe so it works even when the weapon system eats the click
    if input.UserInputType == Config.AimbotKey then
        aiming = true
    end
    -- track LMB for recoil comp
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        shooting = true
    end
    -- F1 to toggle GUI (also ignore gpe)
    if input.KeyCode == Enum.KeyCode.F1 then
        if getgenv().__ROBRUSH_GUI then
            getgenv().__ROBRUSH_GUI.Enabled = not getgenv().__ROBRUSH_GUI.Enabled
        end
    end
end)

connect(UserInputService.InputEnded, function(input)
    if input.UserInputType == Config.AimbotKey then
        aiming = false
        aimTarget = nil
    end
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        shooting = false
    end
end)

-- cleanup on player leave
connect(Players.PlayerRemoving, function(player)
    cleanPlayerEsp(player)
end)

----------------------------------------------------------------
-- GUI
----------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "RobRushCheat"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
pcall(function() gui.Parent = game:GetService("CoreGui") end)
if not gui.Parent then gui.Parent = lp.PlayerGui end
getgenv().__ROBRUSH_GUI = gui

-- main frame
local mainFrame = Instance.new("Frame")
mainFrame.Name = "Main"
mainFrame.Size = UDim2.new(0, 260, 0, 460)
mainFrame.Position = UDim2.new(0, 20, 0.5, -230)
mainFrame.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
mainFrame.BorderSizePixel = 0
mainFrame.Parent = gui
Instance.new("UICorner", mainFrame).CornerRadius = UDim.new(0, 8)

-- title bar
local titleBar = Instance.new("Frame")
titleBar.Name = "TitleBar"
titleBar.Size = UDim2.new(1, 0, 0, 36)
titleBar.BackgroundColor3 = Color3.fromRGB(40, 180, 80)
titleBar.BorderSizePixel = 0
titleBar.Parent = mainFrame
Instance.new("UICorner", titleBar).CornerRadius = UDim.new(0, 8)
-- bottom corners fix
local titleFix = Instance.new("Frame")
titleFix.Size = UDim2.new(1, 0, 0, 10)
titleFix.Position = UDim2.new(0, 0, 1, -10)
titleFix.BackgroundColor3 = Color3.fromRGB(40, 180, 80)
titleFix.BorderSizePixel = 0
titleFix.Parent = titleBar

local titleText = Instance.new("TextLabel")
titleText.Size = UDim2.new(1, -10, 1, 0)
titleText.Position = UDim2.new(0, 10, 0, 0)
titleText.BackgroundTransparency = 1
titleText.Text = "ROB RUSH  |  F1 Toggle"
titleText.TextColor3 = Color3.new(1, 1, 1)
titleText.TextSize = 14
titleText.Font = Enum.Font.GothamBold
titleText.TextXAlignment = Enum.TextXAlignment.Left
titleText.Parent = titleBar

-- drag
local dragging, dragStart, startPos = false, nil, nil
connect(titleBar.InputBegan, function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true
        dragStart = input.Position
        startPos = mainFrame.Position
    end
end)
connect(UserInputService.InputChanged, function(input)
    if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
        local delta = input.Position - dragStart
        mainFrame.Position = UDim2.new(
            startPos.X.Scale, startPos.X.Offset + delta.X,
            startPos.Y.Scale, startPos.Y.Offset + delta.Y
        )
    end
end)
connect(UserInputService.InputEnded, function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = false
    end
end)

-- scroll frame for controls
local scrollFrame = Instance.new("ScrollingFrame")
scrollFrame.Name = "Controls"
scrollFrame.Size = UDim2.new(1, -10, 1, -42)
scrollFrame.Position = UDim2.new(0, 5, 0, 38)
scrollFrame.BackgroundTransparency = 1
scrollFrame.ScrollBarThickness = 3
scrollFrame.ScrollBarImageColor3 = Color3.fromRGB(40, 180, 80)
scrollFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
scrollFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
scrollFrame.Parent = mainFrame

local listLayout = Instance.new("UIListLayout")
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.Padding = UDim.new(0, 4)
listLayout.Parent = scrollFrame

local layoutOrder = 0

-- section header
local function addSection(text)
    layoutOrder = layoutOrder + 1
    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(1, 0, 0, 24)
    lbl.BackgroundTransparency = 1
    lbl.Text = "— " .. text .. " —"
    lbl.TextColor3 = Color3.fromRGB(40, 180, 80)
    lbl.TextSize = 12
    lbl.Font = Enum.Font.GothamBold
    lbl.LayoutOrder = layoutOrder
    lbl.Parent = scrollFrame
end

-- toggle button
local function addToggle(text, default, callback)
    layoutOrder = layoutOrder + 1
    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(1, 0, 0, 28)
    frame.BackgroundColor3 = Color3.fromRGB(28, 28, 34)
    frame.BorderSizePixel = 0
    frame.LayoutOrder = layoutOrder
    frame.Parent = scrollFrame
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 6)

    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(1, -50, 1, 0)
    label.Position = UDim2.new(0, 8, 0, 0)
    label.BackgroundTransparency = 1
    label.Text = text
    label.TextColor3 = Color3.fromRGB(200, 200, 200)
    label.TextSize = 12
    label.Font = Enum.Font.Gotham
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Parent = frame

    local toggleBg = Instance.new("Frame")
    toggleBg.Size = UDim2.new(0, 36, 0, 18)
    toggleBg.Position = UDim2.new(1, -44, 0.5, -9)
    toggleBg.BorderSizePixel = 0
    toggleBg.Parent = frame
    Instance.new("UICorner", toggleBg).CornerRadius = UDim.new(1, 0)

    local toggleDot = Instance.new("Frame")
    toggleDot.Size = UDim2.new(0, 14, 0, 14)
    toggleDot.BorderSizePixel = 0
    toggleDot.BackgroundColor3 = Color3.new(1, 1, 1)
    toggleDot.Parent = toggleBg
    Instance.new("UICorner", toggleDot).CornerRadius = UDim.new(1, 0)

    local state = default
    local function update()
        if state then
            toggleBg.BackgroundColor3 = Color3.fromRGB(40, 180, 80)
            toggleDot.Position = UDim2.new(1, -16, 0.5, -7)
        else
            toggleBg.BackgroundColor3 = Color3.fromRGB(60, 60, 70)
            toggleDot.Position = UDim2.new(0, 2, 0.5, -7)
        end
    end
    update()

    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 1, 0)
    btn.BackgroundTransparency = 1
    btn.Text = ""
    btn.Parent = frame
    connect(btn.MouseButton1Click, function()
        state = not state
        update()
        callback(state)
    end)

    return frame
end

-- slider
local function addSlider(text, min, max, default, callback)
    layoutOrder = layoutOrder + 1
    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(1, 0, 0, 40)
    frame.BackgroundColor3 = Color3.fromRGB(28, 28, 34)
    frame.BorderSizePixel = 0
    frame.LayoutOrder = layoutOrder
    frame.Parent = scrollFrame
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 6)

    local valLabel = Instance.new("TextLabel")
    valLabel.Size = UDim2.new(1, -10, 0, 16)
    valLabel.Position = UDim2.new(0, 8, 0, 2)
    valLabel.BackgroundTransparency = 1
    valLabel.TextColor3 = Color3.fromRGB(200, 200, 200)
    valLabel.TextSize = 11
    valLabel.Font = Enum.Font.Gotham
    valLabel.TextXAlignment = Enum.TextXAlignment.Left
    valLabel.Parent = frame

    local sliderBg = Instance.new("Frame")
    sliderBg.Size = UDim2.new(1, -16, 0, 6)
    sliderBg.Position = UDim2.new(0, 8, 0, 26)
    sliderBg.BackgroundColor3 = Color3.fromRGB(50, 50, 60)
    sliderBg.BorderSizePixel = 0
    sliderBg.Parent = frame
    Instance.new("UICorner", sliderBg).CornerRadius = UDim.new(1, 0)

    local sliderFill = Instance.new("Frame")
    sliderFill.BackgroundColor3 = Color3.fromRGB(40, 180, 80)
    sliderFill.BorderSizePixel = 0
    sliderFill.Parent = sliderBg
    Instance.new("UICorner", sliderFill).CornerRadius = UDim.new(1, 0)

    local function setValue(val)
        val = math.clamp(val, min, max)
        local frac = (val - min) / (max - min)
        sliderFill.Size = UDim2.new(frac, 0, 1, 0)
        valLabel.Text = text .. ": " .. string.format("%.2f", val)
        callback(val)
    end
    setValue(default)

    local slideDragging = false
    local sliderBtn = Instance.new("TextButton")
    sliderBtn.Size = UDim2.new(1, 0, 1, 0)
    sliderBtn.BackgroundTransparency = 1
    sliderBtn.Text = ""
    sliderBtn.Parent = sliderBg

    connect(sliderBtn.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 then
            slideDragging = true
        end
    end)
    connect(UserInputService.InputEnded, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 then
            slideDragging = false
        end
    end)
    connect(UserInputService.InputChanged, function(input)
        if slideDragging and input.UserInputType == Enum.UserInputType.MouseMovement then
            local absPos = sliderBg.AbsolutePosition.X
            local absSize = sliderBg.AbsoluteSize.X
            local mouseX = input.Position.X
            local frac = math.clamp((mouseX - absPos) / absSize, 0, 1)
            local val = min + (max - min) * frac
            setValue(val)
        end
    end)

    return frame
end

----------------------------------------------------------------
-- build GUI controls
----------------------------------------------------------------
addSection("ESP")
addToggle("Player ESP", Config.EspPlayers, function(v) Config.EspPlayers = v end)
addToggle("Item ESP (Loot)", Config.EspItems, function(v) Config.EspItems = v end)
addToggle("Cargo ESP", Config.EspCargo, function(v) Config.EspCargo = v end)
addToggle("Car ESP", Config.EspCars, function(v) Config.EspCars = v end)
addToggle("NPC ESP", Config.EspNpcs, function(v) Config.EspNpcs = v end)
addToggle("Boxes", Config.EspBoxes, function(v) Config.EspBoxes = v end)
addToggle("Names", Config.EspNames, function(v) Config.EspNames = v end)
addToggle("Health Bars", Config.EspHealth, function(v) Config.EspHealth = v end)
addToggle("Tracers", Config.EspTracers, function(v) Config.EspTracers = v end)
addToggle("Distance", Config.EspDistance, function(v) Config.EspDistance = v end)
addToggle("Skeleton", Config.EspSkeleton, function(v) Config.EspSkeleton = v end)
addSlider("Max ESP Distance", 100, 2000, Config.MaxEspDist, function(v) Config.MaxEspDist = v end)

addSection("AIMBOT")
addToggle("Aimbot (RMB)", Config.AimbotEnabled, function(v) Config.AimbotEnabled = v end)
addToggle("Show FOV Circle", Config.ShowFOV, function(v) Config.ShowFOV = v end)
addToggle("Wall Check", Config.WallCheck, function(v) Config.WallCheck = v end)
addToggle("Target In Cars", Config.TargetInCars, function(v) Config.TargetInCars = v end)
addToggle("Recoil Control", Config.RecoilControl, function(v) Config.RecoilControl = v end)
addSlider("Smoothing", 0.05, 1.0, Config.Smoothing, function(v) Config.Smoothing = v end)
addSlider("FOV Radius", 50, 600, Config.AimbotFOV, function(v) Config.AimbotFOV = v end)
addSlider("Recoil Amount", 0.1, 8.0, Config.RecoilAmount, function(v) Config.RecoilAmount = v end)

addSection("INFO")
local infoLabel = Instance.new("TextLabel")
infoLabel.Size = UDim2.new(1, 0, 0, 50)
infoLabel.BackgroundTransparency = 1
infoLabel.Text = "Colors: Blue=Cop  Red=Criminal\nWhite=Civilian  Gold=Loot\nOrange=Cargo  Cyan=Cars"
infoLabel.TextColor3 = Color3.fromRGB(140, 140, 140)
infoLabel.TextSize = 10
infoLabel.Font = Enum.Font.Gotham
infoLabel.TextWrapped = true
infoLabel.LayoutOrder = 999
infoLabel.Parent = scrollFrame

print("[ROB RUSH] Loaded~ ESP + Aimbot active! F1 to toggle GUI :3")
