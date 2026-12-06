-- +==========================================================+
-- |                  BstlarGui  v1.1.0                       |
-- |        Modular Roblox UI Suite (Built from src/)         |
-- +==========================================================+

local __modules = {}
local __cache   = {}
local function __require(name)
    if __cache[name] ~= nil then return __cache[name] end
    local fn = assert(__modules[name], "BstlarGui module not found: " .. tostring(name))
    local res = fn()
    if res == nil then res = true end
    __cache[name] = res
    return res
end

__modules["core/env"] = function()
    -- Core environment, service access, and lifecycle cleanup registry

    local Env = {}

    Env.UIS        = game:GetService("UserInputService")
    Env.TS         = game:GetService("TweenService")
    Env.RUN        = game:GetService("RunService")
    Env.Players    = game:GetService("Players")
    Env.Lighting   = game:GetService("Lighting")
    Env.Stats      = game:GetService("Stats")
    Env.MPS        = game:GetService("MarketplaceService")
    Env.StarterGui = game:GetService("StarterGui")

    local unloadCallbacks = {}
    local trackedConns    = {}
    local trackedInsts    = {}
    local activeFeatures  = {}
    local activeListeners = {}
    local isUnloaded      = false

    -- Resolve GUI parent: gethui -> CoreGui (write test) -> PlayerGui
    local function resolveParent()
        if gethui then
            local ok, res = pcall(gethui)
            if ok and res then return res end
        end
        local cgParent
        pcall(function()
            local cg = game:GetService("CoreGui")
            local test = Instance.new("Frame")
            test.Parent = cg
            test:Destroy()
            cgParent = cg
        end)
        if cgParent then return cgParent end
        local lp = Env.Players.LocalPlayer
        return lp:WaitForChild("PlayerGui")
    end

    Env.GParent = resolveParent()

    -- Clean up any previously loaded instance before creating our ScreenGui
    if getgenv then
        local g = getgenv()
        if g.BstlarUnload then
            pcall(g.BstlarUnload)
        end
    end
    pcall(function()
        local existing = Env.GParent:FindFirstChild("BstlarGui")
        if existing then existing:Destroy() end
    end)

    local SG = Instance.new("ScreenGui")
    SG.Name = "BstlarGui"
    SG.ResetOnSpawn = false
    SG.IgnoreGuiInset = true
    SG.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    SG.Parent = Env.GParent
    Env.SG = SG

    function Env.IsUnloaded()
        return isUnloaded
    end

    function Env.OnUnload(fn)
        if type(fn) == "function" then
            table.insert(unloadCallbacks, fn)
        end
    end

    function Env.TrackConn(conn)
        if conn then
            table.insert(trackedConns, conn)
        end
        return conn
    end

    function Env.TrackInst(inst)
        if inst then
            table.insert(trackedInsts, inst)
        end
        return inst
    end

    function Env.SetActive(id, enabled)
        if enabled then
            activeFeatures[id] = true
        else
            activeFeatures[id] = nil
        end
        local count = 0
        for _ in pairs(activeFeatures) do
            count = count + 1
        end
        for _, listener in ipairs(activeListeners) do
            pcall(listener, count, activeFeatures)
        end
    end

    function Env.GetActiveCount()
        local count = 0
        for _ in pairs(activeFeatures) do
            count = count + 1
        end
        return count
    end

    function Env.OnActiveChanged(fn)
        table.insert(activeListeners, fn)
    end

    function Env.Unload()
        if isUnloaded then return end
        isUnloaded = true

        for _, fn in ipairs(unloadCallbacks) do
            pcall(fn)
        end
        for _, conn in ipairs(trackedConns) do
            pcall(function() conn:Disconnect() end)
        end
        for _, inst in ipairs(trackedInsts) do
            pcall(function()
                if inst and inst.Parent then inst:Destroy() end
            end)
        end
        pcall(function()
            if SG and SG.Parent then SG:Destroy() end
        end)
        table.clear(unloadCallbacks)
        table.clear(trackedConns)
        table.clear(trackedInsts)
        table.clear(activeFeatures)
    end

    if getgenv then
        getgenv().BstlarUnload = Env.Unload
    end

    return Env
end

__modules["core/waypoints"] = function()
    -- Shared Waypoints registry & 3D in-map AlwaysOnTop markers with live distance

    local Env        = __require("core/env")
    local Primitives = __require("ui/primitives")

    local RUN     = Env.RUN
    local Players = Env.Players
    local FK      = Primitives.FK
    local rnd     = Primitives.rnd

    local Waypoints = {}

    local list       = {} -- { id, shortName, letter, coords, name, cf, pos, color, marker }
    local wpCounter  = 0
    local nextId     = 0
    local mapVisible = true
    local distConn   = nil

    local WP_COLOR = Color3.fromRGB(250, 204, 21)

    -- Clean up any lingering waypoint folder from a previous load
    pcall(function()
        local old = Env.GParent:FindFirstChild("BstlarWaypoints")
        if old then old:Destroy() end
    end)

    local WPFolder = Instance.new("Folder")
    WPFolder.Name = "BstlarWaypoints"
    WPFolder.Parent = Env.GParent

    local function trim(s)
        return (tostring(s or ""):match("^%s*(.-)%s*$")) or ""
    end

    local function extractFirstLetter(text)
        local t = trim(text)
        if t == "" then return "W" end
        return string.upper(string.sub(t, 1, 1))
    end

    local function formatCoords(pos)
        return string.format("(%.0f, %.0f, %.0f)", pos.X, pos.Y, pos.Z)
    end

    local function getOriginPos()
        local lp = Players.LocalPlayer
        local char = lp and lp.Character
        local root = char and (char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart)
        if root then return root.Position end
        local cam = workspace.CurrentCamera
        return cam and cam.CFrame.Position or nil
    end

    local function createAnchor(wp)
        local att
        pcall(function()
            if workspace.Terrain then
                att = Instance.new("Attachment")
                att.Name = "BstlarWP_" .. tostring(wp.id)
                att.WorldPosition = wp.pos
                att.Parent = workspace.Terrain
            end
        end)
        if att then return att end

        local part = Instance.new("Part")
        part.Name = "BstlarWP_" .. tostring(wp.id)
        part.Size = Vector3.new(0.2, 0.2, 0.2)
        part.Position = wp.pos
        part.Anchored = true
        part.CanCollide = false
        part.CanTouch = false
        part.CanQuery = false
        part.Transparency = 1
        part.Parent = workspace.CurrentCamera or workspace
        return part
    end

    local function createMarker(wp)
        local anchor = createAnchor(wp)

        local bb = Instance.new("BillboardGui")
        bb.Name = "WP_" .. tostring(wp.id)
        bb.Adornee = anchor
        bb.AlwaysOnTop = true
        bb.MaxDistance = 0
        bb.LightInfluence = 0
        bb.ResetOnSpawn = false
        bb.StudsOffsetWorldSpace = Vector3.new(0, 2.5, 0)
        bb.Size = UDim2.new(0, 190, 0, 62)
        bb.Enabled = mapVisible
        bb.Parent = WPFolder

        -- First-letter pin badge
        local badge = Instance.new("Frame")
        badge.Name = "Badge"
        badge.Size = UDim2.new(0, 26, 0, 26)
        badge.Position = UDim2.new(0.5, -13, 0, 0)
        badge.BackgroundColor3 = Color3.fromRGB(16, 14, 24)
        badge.BackgroundTransparency = 0.12
        badge.BorderSizePixel = 0
        badge.Parent = bb
        rnd(badge, 13)

        local badgeStroke = Instance.new("UIStroke")
        badgeStroke.Thickness = 2
        badgeStroke.Color = wp.color
        badgeStroke.Parent = badge

        local letterLbl = Instance.new("TextLabel")
        letterLbl.Name = "Letter"
        letterLbl.Size = UDim2.new(1, 0, 1, 0)
        letterLbl.BackgroundTransparency = 1
        letterLbl.Text = wp.letter
        letterLbl.TextSize = 14
        letterLbl.Font = FK.Black
        letterLbl.TextColor3 = wp.color
        letterLbl.TextStrokeTransparency = 0.45
        letterLbl.Parent = badge

        -- Name + coords + live distance pill
        local info = Instance.new("Frame")
        info.Name = "Info"
        info.Size = UDim2.new(1, 0, 0, 32)
        info.Position = UDim2.new(0, 0, 0, 29)
        info.BackgroundColor3 = Color3.fromRGB(14, 12, 22)
        info.BackgroundTransparency = 0.22
        info.BorderSizePixel = 0
        info.Parent = bb
        rnd(info, 7)

        local infoStroke = Instance.new("UIStroke")
        infoStroke.Thickness = 1
        infoStroke.Color = wp.color
        infoStroke.Transparency = 0.45
        infoStroke.Parent = info

        local nameLbl = Instance.new("TextLabel")
        nameLbl.Name = "NameLbl"
        nameLbl.Size = UDim2.new(1, -10, 0, 15)
        nameLbl.Position = UDim2.new(0, 5, 0, 2)
        nameLbl.BackgroundTransparency = 1
        nameLbl.Text = wp.name
        nameLbl.TextSize = 11
        nameLbl.Font = FK.Bold
        nameLbl.TextColor3 = Color3.fromRGB(244, 244, 252)
        nameLbl.TextStrokeTransparency = 0.4
        nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
        nameLbl.Parent = info

        local distLbl = Instance.new("TextLabel")
        distLbl.Name = "DistLbl"
        distLbl.Size = UDim2.new(1, -10, 0, 13)
        distLbl.Position = UDim2.new(0, 5, 0, 17)
        distLbl.BackgroundTransparency = 1
        distLbl.Text = "0 studs"
        distLbl.TextSize = 10
        distLbl.Font = FK.Bold
        distLbl.TextColor3 = wp.color
        distLbl.TextStrokeTransparency = 0.45
        distLbl.Parent = info

        return {
            anchor    = anchor,
            bb        = bb,
            letterLbl = letterLbl,
            nameLbl   = nameLbl,
            distLbl   = distLbl,
        }
    end

    local function destroyMarker(marker)
        if not marker then return end
        pcall(function()
            if marker.bb and marker.bb.Parent then marker.bb:Destroy() end
        end)
        pcall(function()
            if marker.anchor and marker.anchor.Parent then marker.anchor:Destroy() end
        end)
    end

    local function syncLoop()
        local need = mapVisible and #list > 0
        if need then
            if not distConn then
                distConn = RUN.RenderStepped:Connect(function()
                    if Env.IsUnloaded() then return end
                    local origin = getOriginPos()
                    for _, wp in ipairs(list) do
                        local m = wp.marker
                        if m then
                            if not m.anchor or not m.anchor.Parent then
                                m.anchor = createAnchor(wp)
                                if m.bb then m.bb.Adornee = m.anchor end
                            end
                            if m.bb then m.bb.Enabled = mapVisible end
                            if origin and m.distLbl then
                                local d = (wp.pos - origin).Magnitude
                                m.distLbl.Text = string.format("%.0f studs", d)
                            end
                        end
                    end
                end)
            end
        else
            if distConn then
                distConn:Disconnect()
                distConn = nil
            end
            for _, wp in ipairs(list) do
                if wp.marker and wp.marker.bb then
                    wp.marker.bb.Enabled = false
                end
            end
        end
    end

    function Waypoints.Add(cf, customName)
        nextId = nextId + 1
        wpCounter = wpCounter + 1

        local clean = trim(customName)
        local shortName = clean ~= "" and clean or ("WP " .. tostring(wpCounter))
        local pos = cf.Position
        local coords = formatCoords(pos)
        local fullName = shortName .. " " .. coords

        local wp = {
            id        = nextId,
            shortName = shortName,
            letter    = extractFirstLetter(shortName),
            coords    = coords,
            name      = fullName,
            cf        = cf,
            pos       = pos,
            color     = WP_COLOR,
        }
        wp.marker = createMarker(wp)
        table.insert(list, wp)
        syncLoop()
        return wp
    end

    function Waypoints.Rename(targetName, newCustomName)
        local clean = trim(newCustomName)
        if clean == "" then return nil end
        for _, wp in ipairs(list) do
            if wp.name == targetName then
                wp.shortName = clean
                wp.letter    = extractFirstLetter(clean)
                wp.name      = clean .. " " .. wp.coords
                if wp.marker then
                    if wp.marker.letterLbl then wp.marker.letterLbl.Text = wp.letter end
                    if wp.marker.nameLbl then wp.marker.nameLbl.Text = wp.name end
                end
                return wp
            end
        end
        return nil
    end

    function Waypoints.Remove(targetName)
        for idx, wp in ipairs(list) do
            if wp.name == targetName then
                destroyMarker(wp.marker)
                table.remove(list, idx)
                syncLoop()
                return wp
            end
        end
        return nil
    end

    function Waypoints.Clear()
        for _, wp in ipairs(list) do
            destroyMarker(wp.marker)
        end
        table.clear(list)
        wpCounter = 0
        syncLoop()
    end

    function Waypoints.GetAll()
        return list
    end

    function Waypoints.FindByName(targetName)
        for _, wp in ipairs(list) do
            if wp.name == targetName then
                return wp
            end
        end
        return nil
    end

    function Waypoints.SetMapVisible(on)
        mapVisible = on == true
        for _, wp in ipairs(list) do
            if wp.marker and wp.marker.bb then
                wp.marker.bb.Enabled = mapVisible
            end
        end
        syncLoop()
    end

    function Waypoints.IsMapVisible()
        return mapVisible
    end

    Env.OnUnload(function()
        mapVisible = false
        Waypoints.Clear()
        pcall(function()
            if WPFolder and WPFolder.Parent then WPFolder:Destroy() end
        end)
    end)

    return Waypoints
end

__modules["features/camera"] = function()
    -- Camera, Target HUD, World Atmosphere FX, and Self Visuals

    local Env        = __require("core/env")
    local Themes     = __require("ui/themes")
    local Primitives = __require("ui/primitives")
    local Components = __require("ui/components")
    local Toast      = __require("ui/toast")

    local UIS      = Env.UIS
    local RUN      = Env.RUN
    local Players  = Env.Players
    local Lighting = Env.Lighting
    local SG       = Env.SG
    local C        = Themes.C
    local FK       = Primitives.FK
    local tw       = Primitives.tw
    local rnd      = Primitives.rnd
    local strk     = Primitives.strk
    local mkF      = Primitives.mkF
    local mkL      = Primitives.mkL

    local CameraFX = {}

    function CameraFX.Mount(scroll)
        -- ── Camera Controls ──────────────────────────────────────────
        Components.Section(scroll, "Camera Controls")

        local fovOn      = false
        local fovVal     = 70
        local fovConn    = nil
        local origFOV    = 70

        Components.Toggle(scroll, "Custom FOV", "Overrides camera Field of View continuously.", function(on)
            fovOn = on
            local cam = workspace.CurrentCamera
            if on then
                if cam then origFOV = cam.FieldOfView end
                if fovConn then fovConn:Disconnect() end
                fovConn = RUN.RenderStepped:Connect(function()
                    local c = workspace.CurrentCamera
                    if c and fovOn then c.FieldOfView = fovVal end
                end)
            else
                if fovConn then fovConn:Disconnect(); fovConn = nil end
                if cam then cam.FieldOfView = origFOV end
            end
        end)

        Components.Slider(scroll, "Camera FOV", "Field of View in degrees (Roblox default is 70).", 30, 120, 70, function(v)
            fovVal = v
            if fovOn and workspace.CurrentCamera then
                workspace.CurrentCamera.FieldOfView = v
            end
        end)

        local origMaxZoom, origMinZoom = nil, nil
        Components.Toggle(scroll, "Unlock Max Zoom", "Allows zooming camera out up to 1000 studs.", function(on)
            local lp = Players.LocalPlayer
            if not lp then return end
            if on then
                origMaxZoom = lp.CameraMaxZoomDistance
                origMinZoom = lp.CameraMinZoomDistance
                lp.CameraMaxZoomDistance = 1000
                lp.CameraMinZoomDistance = 0
            else
                lp.CameraMaxZoomDistance = origMaxZoom or 400
                lp.CameraMinZoomDistance = origMinZoom or 0.5
            end
        end)

        local origOccMode = nil
        Components.Toggle(scroll, "Invisicam (No Occlusion)", "Makes walls semi-transparent instead of pushing your camera in.", function(on)
            local lp = Players.LocalPlayer
            if not lp then return end
            if on then
                origOccMode = lp.DevCameraOcclusionMode
                lp.DevCameraOcclusionMode = Enum.DevCameraOcclusionMode.Invisicam
            else
                lp.DevCameraOcclusionMode = origOccMode or Enum.DevCameraOcclusionMode.Zoom
            end
        end)

        -- ── FreeCam ──────────────────────────────────────────────────
        local freecamOn    = false
        local freecamSpeed = 60
        local freecamConn  = nil
        local fcInputBeganConn = nil
        local fcInputEndedConn = nil
        local fcBindName   = "BstlarFreeCam"
        local fcBound      = false
        local fcYaw, fcPitch = 0, 0
        local fcPos        = Vector3.new()
        local fcWasAnchored = false
        local fcOrigMouseBehavior = Enum.MouseBehavior.Default
        local fcRmbDown    = false
        local fcWasLooking = false
        local fcLastMousePos = nil

        local function stopFreeCam()
            freecamOn = false
            if fcBound then
                fcBound = false
                pcall(function() RUN:UnbindFromRenderStep(fcBindName) end)
            end
            if freecamConn then freecamConn:Disconnect(); freecamConn = nil end
            if fcInputBeganConn then fcInputBeganConn:Disconnect(); fcInputBeganConn = nil end
            if fcInputEndedConn then fcInputEndedConn:Disconnect(); fcInputEndedConn = nil end
            fcRmbDown = false
            fcWasLooking = false
            fcLastMousePos = nil
            pcall(function() UIS.MouseBehavior = fcOrigMouseBehavior or Enum.MouseBehavior.Default end)

            local cam = workspace.CurrentCamera
            local lp = Players.LocalPlayer
            local char = lp and lp.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            if hrp then hrp.Anchored = fcWasAnchored end
            if cam then
                cam.CameraType = Enum.CameraType.Custom
                local hum = char and char:FindFirstChildOfClass("Humanoid")
                if hum then cam.CameraSubject = hum end
            end
        end

        Components.Toggle(scroll, "FreeCam", "Detach camera and fly freely (Hold Right-Click or Arrows to look, WASD + E/Q + Shift).", function(on)
            if on then
                local cam = workspace.CurrentCamera
                if not cam then return end
                freecamOn = true
                local lp = Players.LocalPlayer
                local char = lp and lp.Character
                local hrp = char and char:FindFirstChild("HumanoidRootPart")
                if hrp then
                    fcWasAnchored = hrp.Anchored
                    hrp.Anchored = true
                end

                fcOrigMouseBehavior = UIS.MouseBehavior
                pcall(function() UIS.MouseBehavior = Enum.MouseBehavior.Default end)

                local rx, ry, _ = cam.CFrame:ToOrientation()
                fcPitch = math.clamp(rx, -1.45, 1.45)
                fcYaw   = ry
                fcPos   = cam.CFrame.Position
                cam.CameraType = Enum.CameraType.Scriptable

                if fcInputBeganConn then fcInputBeganConn:Disconnect() end
                if fcInputEndedConn then fcInputEndedConn:Disconnect() end
                fcInputBeganConn = UIS.InputBegan:Connect(function(input)
                    if not freecamOn then return end
                    if input.UserInputType == Enum.UserInputType.MouseButton2 and not UIS:GetFocusedTextBox() then
                        fcRmbDown = true
                    end
                end)
                fcInputEndedConn = UIS.InputEnded:Connect(function(input)
                    if input.UserInputType == Enum.UserInputType.MouseButton2 then
                        fcRmbDown = false
                    end
                end)

                local function stepFreeCam(dt)
                    if not freecamOn or Env.IsUnloaded() then return end
                    local c = workspace.CurrentCamera
                    if not c then return end
                    if c.CameraType ~= Enum.CameraType.Scriptable then
                        c.CameraType = Enum.CameraType.Scriptable
                    end

                    local looking = (fcRmbDown or UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2))
                        and not UIS:GetFocusedTextBox()
                    if looking then
                        if UIS.MouseBehavior ~= Enum.MouseBehavior.LockCurrentPosition then
                            pcall(function() UIS.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition end)
                        end
                        local delta = UIS:GetMouseDelta()
                        local curLoc = UIS:GetMouseLocation()
                        if not fcWasLooking then
                            fcLastMousePos = curLoc
                            fcWasLooking = true
                        else
                            if delta.X == 0 and delta.Y == 0 and fcLastMousePos then
                                delta = curLoc - fcLastMousePos
                            end
                            fcLastMousePos = curLoc
                            fcYaw   = fcYaw - delta.X * 0.004
                            fcPitch = math.clamp(fcPitch - delta.Y * 0.004, -1.45, 1.45)
                        end
                    elseif fcWasLooking then
                        fcWasLooking = false
                        fcLastMousePos = nil
                        pcall(function() UIS.MouseBehavior = Enum.MouseBehavior.Default end)
                    end

                    local move = Vector3.new()
                    if not UIS:GetFocusedTextBox() then
                        local turn = 2.0 * (dt or 0.016)
                        if UIS:IsKeyDown(Enum.KeyCode.Left)  then fcYaw   = fcYaw + turn end
                        if UIS:IsKeyDown(Enum.KeyCode.Right) then fcYaw   = fcYaw - turn end
                        if UIS:IsKeyDown(Enum.KeyCode.Up)    then fcPitch = math.clamp(fcPitch + turn, -1.45, 1.45) end
                        if UIS:IsKeyDown(Enum.KeyCode.Down)  then fcPitch = math.clamp(fcPitch - turn, -1.45, 1.45) end

                        local rotMove = CFrame.fromOrientation(fcPitch, fcYaw, 0)
                        if UIS:IsKeyDown(Enum.KeyCode.W) then move = move + rotMove.LookVector end
                        if UIS:IsKeyDown(Enum.KeyCode.S) then move = move - rotMove.LookVector end
                        if UIS:IsKeyDown(Enum.KeyCode.D) then move = move + rotMove.RightVector end
                        if UIS:IsKeyDown(Enum.KeyCode.A) then move = move - rotMove.RightVector end
                        if UIS:IsKeyDown(Enum.KeyCode.E) or UIS:IsKeyDown(Enum.KeyCode.Space) then
                            move = move + Vector3.new(0, 1, 0)
                        end
                        if UIS:IsKeyDown(Enum.KeyCode.Q) or UIS:IsKeyDown(Enum.KeyCode.LeftControl) then
                            move = move - Vector3.new(0, 1, 0)
                        end
                    end

                    local rot = CFrame.fromOrientation(fcPitch, fcYaw, 0)
                    local spd = freecamSpeed
                    if UIS:IsKeyDown(Enum.KeyCode.LeftShift) then spd = spd * 2.2 end
                    if move.Magnitude > 0 then
                        fcPos = fcPos + move.Unit * spd * (dt or 0.016)
                    end
                    c.CFrame = CFrame.new(fcPos) * rot
                end

                if fcBound then
                    fcBound = false
                    pcall(function() RUN:UnbindFromRenderStep(fcBindName) end)
                end
                if freecamConn then freecamConn:Disconnect(); freecamConn = nil end

                local okBind = pcall(function()
                    RUN:BindToRenderStep(fcBindName, Enum.RenderPriority.Camera.Value + 5, stepFreeCam)
                end)
                if okBind then
                    fcBound = true
                else
                    freecamConn = RUN.RenderStepped:Connect(stepFreeCam)
                end
                Toast.Notify("FreeCam", "Hold Right-Click (or Arrow keys) to look, WASD + E/Q to move.", "info", 3)
            else
                stopFreeCam()
            end
        end)

        Components.Slider(scroll, "FreeCam Speed", "Flight speed of FreeCam (Shift boosts 2.2x).", 10, 200, 60, function(v)
            freecamSpeed = v
        end)

        -- ── Spectate Player ──────────────────────────────────────────
        Components.Dropdown(scroll, "Spectate Player", "Watch another player from their camera perspective.", function()
            local list = {}
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= Players.LocalPlayer then
                    table.insert(list, p.Name)
                end
            end
            table.sort(list)
            return list
        end, function(selectedName)
            local target = Players:FindFirstChild(selectedName)
            local cam = workspace.CurrentCamera
            if target and target.Character and cam then
                local hum = target.Character:FindFirstChildOfClass("Humanoid")
                if hum then
                    cam.CameraType = Enum.CameraType.Custom
                    cam.CameraSubject = hum
                    Toast.Notify("Spectate", "Now spectating " .. selectedName, "info", 2)
                end
            end
        end)

        Components.Button(scroll, "Reset Camera", "Return camera focus back to your own character.", "Reset", function()
            local cam = workspace.CurrentCamera
            local lp = Players.LocalPlayer
            local hum = lp and lp.Character and lp.Character:FindFirstChildOfClass("Humanoid")
            if cam and hum then
                cam.CameraType = Enum.CameraType.Custom
                cam.CameraSubject = hum
                Toast.Notify("Camera", "Camera restored to your character.", "success", 2)
            end
        end)

        -- ── Target HUD ───────────────────────────────────────────────
        Components.Section(scroll, "Target Inspector HUD")

        local thudOn   = false
        local thudConn = nil
        local thumbCache = {}

        local THud = mkF(SG, UDim2.new(0, 252, 0, 68), UDim2.new(0.5, -126, 1, -110), "OverlayBg", "BstlarTargetHUD", 44)
        THud.BackgroundTransparency = 0.14
        THud.Visible = false
        rnd(THud, 12)
        strk(THud, "WinEdge", 1.5)

        local AvatarImg = Instance.new("ImageLabel")
        AvatarImg.Name = "Avatar"
        AvatarImg.Size = UDim2.new(0, 48, 0, 48)
        AvatarImg.Position = UDim2.new(0, 10, 0.5, -24)
        AvatarImg.BackgroundColor3 = Color3.fromRGB(22, 18, 34)
        AvatarImg.BorderSizePixel = 0
        AvatarImg.Image = ""
        AvatarImg.ZIndex = 45
        AvatarImg.Parent = THud
        rnd(AvatarImg, 24)
        strk(AvatarImg, "AccentBrt", 1.2)

        local TName = mkL(THud, "No Target", UDim2.new(1, -76, 0, 18), UDim2.new(0, 66, 0, 10), "Text", 13, FK.Bold, "TName", Enum.TextXAlignment.Left, 45)
        TName.TextTruncate = Enum.TextTruncate.AtEnd
        local TDist = mkL(THud, "-- studs", UDim2.new(1, -76, 0, 14), UDim2.new(0, 66, 0, 28), "TextSub", 11, FK.Med, "TDist", Enum.TextXAlignment.Left, 45)

        local THPTrack = mkF(THud, UDim2.new(1, -76, 0, 7), UDim2.new(0, 66, 0, 48), "SldBg", "THPTrack", 45)
        rnd(THPTrack, 4)
        local THPFill = mkF(THPTrack, UDim2.new(1, 0, 1, 0), nil, "Success", "THPFill", 46)
        rnd(THPFill, 4)

        -- Draggable Target HUD
        local thD, thDS, thWS = false, nil, nil
        THud.InputBegan:Connect(function(i)
            if i.UserInputType == Enum.UserInputType.MouseButton1 then
                thD = true; thDS = i.Position; thWS = THud.Position
            end
        end)
        Env.TrackConn(UIS.InputChanged:Connect(function(i)
            if thD and i.UserInputType == Enum.UserInputType.MouseMovement then
                local d = i.Position - thDS
                THud.Position = UDim2.new(thWS.X.Scale, thWS.X.Offset + d.X, thWS.Y.Scale, thWS.Y.Offset + d.Y)
            end
        end))
        Env.TrackConn(UIS.InputEnded:Connect(function(i)
            if i.UserInputType == Enum.UserInputType.MouseButton1 then thD = false end
        end))

        local lastThumbUserId = nil
        local function updateTargetHUD()
            if not thudOn or Env.IsUnloaded() then return end
            local lp = Players.LocalPlayer
            local lChar = lp and lp.Character
            local lRoot = lChar and (lChar:FindFirstChild("HumanoidRootPart") or lChar.PrimaryPart)
            local cam = workspace.CurrentCamera
            if not cam then THud.Visible = false; return end

            local bestPlr, bestScore = nil, math.huge
            local mousePos = UIS:GetMouseLocation()
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= lp and p.Character then
                    local hrp = p.Character:FindFirstChild("HumanoidRootPart") or p.Character.PrimaryPart
                    local hum = p.Character:FindFirstChildOfClass("Humanoid")
                    if hrp and (not hum or hum.Health > 0) then
                        local scr, onScr = cam:WorldToViewportPoint(hrp.Position)
                        local score
                        if onScr then
                            score = (Vector2.new(scr.X, scr.Y) - mousePos).Magnitude
                        else
                            local d = lRoot and (hrp.Position - lRoot.Position).Magnitude or 9999
                            score = 2000 + d
                        end
                        if score < bestScore then
                            bestScore = score
                            bestPlr = p
                        end
                    end
                end
            end

            if not bestPlr or not bestPlr.Character then
                THud.Visible = false
                return
            end

            THud.Visible = true
            local hrp = bestPlr.Character:FindFirstChild("HumanoidRootPart") or bestPlr.Character.PrimaryPart
            local hum = bestPlr.Character:FindFirstChildOfClass("Humanoid")
            local dist = (lRoot and hrp) and (hrp.Position - lRoot.Position).Magnitude or 0

            TName.Text = bestPlr.DisplayName .. " (@" .. bestPlr.Name .. ")"
            local hpVal = hum and math.floor(hum.Health + 0.5) or 0
            local maxHp = hum and math.max(math.floor(hum.MaxHealth + 0.5), 1) or 100
            TDist.Text = string.format("%.0f studs  |  %d / %d HP", dist, hpVal, maxHp)

            local ratio = math.clamp(hpVal / maxHp, 0, 1)
            THPFill.Size = UDim2.new(ratio, 0, 1, 0)
            THPFill.BackgroundColor3 = Color3.fromHSV(ratio * 0.33, 0.85, 0.95)

            if lastThumbUserId ~= bestPlr.UserId then
                lastThumbUserId = bestPlr.UserId
                if thumbCache[bestPlr.UserId] then
                    AvatarImg.Image = thumbCache[bestPlr.UserId]
                else
                    local uid = bestPlr.UserId
                    task.spawn(function()
                        local ok, content = pcall(function()
                            return Players:GetUserThumbnailAsync(uid, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
                        end)
                        if ok and content then
                            thumbCache[uid] = content
                            if lastThumbUserId == uid and AvatarImg and AvatarImg.Parent then
                                AvatarImg.Image = content
                            end
                        end
                    end)
                end
            end
        end

        Components.Toggle(scroll, "Target Inspector HUD", "Draggable card showing nearest/aimed player's avatar, HP, and distance.", function(on)
            thudOn = on
            THud.Visible = on
            if on then
                if thudConn then thudConn:Disconnect() end
                local nextUpd = 0
                thudConn = RUN.RenderStepped:Connect(function()
                    if tick() < nextUpd then return end
                    nextUpd = tick() + 0.08
                    updateTargetHUD()
                end)
            else
                if thudConn then thudConn:Disconnect(); thudConn = nil end
                THud.Visible = false
            end
        end)

        -- ── World & Atmosphere FX ────────────────────────────────────
        Components.Section(scroll, "World & Atmosphere FX")

        local timeLockOn = false
        local clockVal   = 14
        local timeConn   = nil
        local origClock  = Lighting.ClockTime

        Components.Toggle(scroll, "Lock Time of Day", "Continuously forces the world sky time.", function(on)
            timeLockOn = on
            if on then
                origClock = Lighting.ClockTime
                if timeConn then timeConn:Disconnect() end
                timeConn = RUN.RenderStepped:Connect(function()
                    if timeLockOn then Lighting.ClockTime = clockVal end
                end)
            else
                if timeConn then timeConn:Disconnect(); timeConn = nil end
                Lighting.ClockTime = origClock
            end
        end)

        Components.Slider(scroll, "Time of Day (Hours)", "0 = Midnight, 6 = Dawn, 12 = Noon, 18 = Sunset.", 0, 24, 14, 0.5, function(v)
            clockVal = v
            Lighting.ClockTime = v
        end)

        local origFogStart, origFogEnd = nil, nil
        local fogConn = nil
        Components.Toggle(scroll, "Remove Fog", "Clears distance fog so you can see across the entire map.", function(on)
            if on then
                origFogStart = Lighting.FogStart
                origFogEnd   = Lighting.FogEnd
                if fogConn then fogConn:Disconnect() end
                fogConn = RUN.RenderStepped:Connect(function()
                    Lighting.FogStart = 100000
                    Lighting.FogEnd   = 100000
                end)
            else
                if fogConn then fogConn:Disconnect(); fogConn = nil end
                Lighting.FogStart = origFogStart or 0
                Lighting.FogEnd   = origFogEnd or 100000
            end
        end)

        local bloomInst = nil
        local ccInst    = nil

        local function ensureCC()
            if not ccInst or not ccInst.Parent then
                ccInst = Instance.new("ColorCorrectionEffect")
                ccInst.Name = "BstlarColorFX"
                ccInst.Parent = Lighting
            end
            return ccInst
        end

        local nightVisionOn = false
        Components.Toggle(scroll, "Night Vision", "Applies crisp green-cyan contrast lift for dark maps.", function(on)
            nightVisionOn = on
            local cc = ensureCC()
            if on then
                cc.Enabled    = true
                cc.Brightness = 0.22
                cc.Contrast   = 0.28
                cc.Saturation = -0.25
                cc.TintColor  = Color3.fromRGB(165, 255, 200)
            else
                cc.Brightness = 0
                cc.Contrast   = 0
                cc.Saturation = 0
                cc.TintColor  = Color3.fromRGB(255, 255, 255)
                cc.Enabled    = false
            end
        end)

        local bloomIntensity = 0.6
        Components.Toggle(scroll, "Vibrant Bloom FX", "Adds cinematic glow and boosted color vibrancy.", function(on)
            if on then
                if not bloomInst or not bloomInst.Parent then
                    bloomInst = Instance.new("BloomEffect")
                    bloomInst.Name = "BstlarBloomFX"
                    bloomInst.Parent = Lighting
                end
                bloomInst.Enabled   = true
                bloomInst.Intensity = bloomIntensity
                bloomInst.Size      = 24
                bloomInst.Threshold = 0.85

                if not nightVisionOn then
                    local cc = ensureCC()
                    cc.Enabled    = true
                    cc.Saturation = 0.32
                    cc.Contrast   = 0.1
                end
            else
                if bloomInst then bloomInst.Enabled = false end
                if not nightVisionOn and ccInst then
                    ccInst.Saturation = 0
                    ccInst.Contrast   = 0
                    ccInst.Enabled    = false
                end
            end
        end)

        Components.Slider(scroll, "Bloom Intensity", "Strength of the Vibrant Bloom glow.", 0.1, 2.0, 0.6, 0.1, function(v)
            bloomIntensity = v
            if bloomInst and bloomInst.Enabled then
                bloomInst.Intensity = v
            end
        end)

        local colorGradePresets = {
            ["Off"]         = { Sat = 0,     Con = 0,    Bri = 0,    Tint = Color3.fromRGB(255, 255, 255) },
            ["Cyber Cyan"]  = { Sat = 0.25,  Con = 0.15, Bri = 0.02, Tint = Color3.fromRGB(190, 235, 255) },
            ["Golden Hour"] = { Sat = 0.28,  Con = 0.12, Bri = 0.04, Tint = Color3.fromRGB(255, 225, 185) },
            ["Crimson"]     = { Sat = 0.20,  Con = 0.18, Bri = 0,    Tint = Color3.fromRGB(255, 195, 210) },
            ["Violet Neon"] = { Sat = 0.35,  Con = 0.16, Bri = 0.02, Tint = Color3.fromRGB(225, 195, 255) },
            ["Noir B&W"]    = { Sat = -1.0,  Con = 0.25, Bri = 0,    Tint = Color3.fromRGB(255, 255, 255) },
        }
        Components.Dropdown(scroll, "Color Grade Filter", "Apply a visual color-grading LUT to the world.", function()
            return { "Off", "Cyber Cyan", "Golden Hour", "Crimson", "Violet Neon", "Noir B&W" }
        end, function(sel)
            local p = colorGradePresets[sel]
            if not p then return end
            local cc = ensureCC()
            if sel == "Off" then
                cc.Enabled    = false
                cc.Saturation = 0
                cc.Contrast   = 0
                cc.Brightness = 0
                cc.TintColor  = Color3.fromRGB(255, 255, 255)
            else
                cc.Enabled    = true
                cc.Saturation = p.Sat
                cc.Contrast   = p.Con
                cc.Brightness = p.Bri
                cc.TintColor  = p.Tint
            end
        end, { Default = "Off" })

        -- ── Self Visuals ─────────────────────────────────────────────
        Components.Section(scroll, "Self Visuals")

        local trailOn   = false
        local trailObj  = nil
        local trailAtt0, trailAtt1 = nil, nil
        local trailCharConn = nil

        local function clearTrail()
            if trailObj  then pcall(function() trailObj:Destroy()  end); trailObj  = nil end
            if trailAtt0 then pcall(function() trailAtt0:Destroy() end); trailAtt0 = nil end
            if trailAtt1 then pcall(function() trailAtt1:Destroy() end); trailAtt1 = nil end
        end

        local function attachTrail(char)
            clearTrail()
            if not trailOn or not char then return end
            local hrp  = char:WaitForChild("HumanoidRootPart", 5)
            local head = char:FindFirstChild("Head") or hrp
            if not hrp then return end

            trailAtt0 = Instance.new("Attachment", head)
            trailAtt0.Name = "BstlarTrailA0"
            trailAtt0.Position = Vector3.new(0, 0.5, 0)

            trailAtt1 = Instance.new("Attachment", hrp)
            trailAtt1.Name = "BstlarTrailA1"
            trailAtt1.Position = Vector3.new(0, -1.8, 0)

            trailObj = Instance.new("Trail", hrp)
            trailObj.Name        = "BstlarSelfTrail"
            trailObj.Attachment0 = trailAtt0
            trailObj.Attachment1 = trailAtt1
            trailObj.Lifetime    = 0.75
            trailObj.MinLength   = 0.1
            trailObj.FaceCamera  = true
            trailObj.LightEmission = 0.8
            trailObj.Color = ColorSequence.new({
                ColorSequenceKeypoint.new(0, C.AccentBrt),
                ColorSequenceKeypoint.new(0.5, C.Accent),
                ColorSequenceKeypoint.new(1, C.AccentGlow),
            })
            trailObj.Transparency = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 0.15),
                NumberSequenceKeypoint.new(1, 1),
            })
        end

        Components.Toggle(scroll, "Character Ribbon Trail", "Attaches a glowing theme-colored trail behind you as you move.", function(on)
            trailOn = on
            local lp = Players.LocalPlayer
            if on then
                if lp and lp.Character then task.spawn(attachTrail, lp.Character) end
                if trailCharConn then trailCharConn:Disconnect() end
                if lp then
                    trailCharConn = lp.CharacterAdded:Connect(function(char)
                        task.spawn(attachTrail, char)
                    end)
                end
            else
                if trailCharConn then trailCharConn:Disconnect(); trailCharConn = nil end
                clearTrail()
            end
        end)

        local selfChamsMode = "Off"
        local origSelfProps = {}
        local selfChamsConn = nil

        local function restoreSelfChams()
            for part, dat in pairs(origSelfProps) do
                if part and part.Parent then
                    pcall(function()
                        part.Material = dat.Material
                        part.Color    = dat.Color
                    end)
                end
            end
            origSelfProps = {}
        end

        local function applySelfChams(mode)
            local lp = Players.LocalPlayer
            local char = lp and lp.Character
            if not char then return end
            if mode == "Off" then
                restoreSelfChams()
                return
            end
            for _, p in ipairs(char:GetDescendants()) do
                if p:IsA("BasePart") and p.Name ~= "HumanoidRootPart" then
                    if not origSelfProps[p] then
                        origSelfProps[p] = { Material = p.Material, Color = p.Color }
                    end
                    if mode == "ForceField" then
                        p.Material = Enum.Material.ForceField
                        p.Color    = C.AccentBrt
                    elseif mode == "Neon" then
                        p.Material = Enum.Material.Neon
                        p.Color    = C.AccentBrt
                    elseif mode == "Glass" then
                        p.Material = Enum.Material.Glass
                        p.Color    = C.AccentGlow
                    elseif mode == "Rainbow Neon" then
                        p.Material = Enum.Material.Neon
                    end
                end
            end
        end

        Components.Dropdown(scroll, "Self Material Chams", "Locally restyle your character's body material.", function()
            return { "Off", "ForceField", "Neon", "Glass", "Rainbow Neon" }
        end, function(sel)
            selfChamsMode = sel
            if selfChamsConn then selfChamsConn:Disconnect(); selfChamsConn = nil end
            if sel == "Off" then
                restoreSelfChams()
            else
                applySelfChams(sel)
                if sel == "Rainbow Neon" then
                    local h = 0
                    selfChamsConn = RUN.RenderStepped:Connect(function(dt)
                        h = (h + (dt or 0.016) * 0.35) % 1
                        local col = Color3.fromHSV(h, 0.9, 1)
                        local lp = Players.LocalPlayer
                        local char = lp and lp.Character
                        if char then
                            for _, p in ipairs(char:GetDescendants()) do
                                if p:IsA("BasePart") and p.Name ~= "HumanoidRootPart" then
                                    p.Material = Enum.Material.Neon
                                    p.Color    = col
                                end
                            end
                        end
                    end)
                end
            end
        end, { Default = "Off" })

        local ghostAlpha = 0
        local origGhostTrans = {}
        Components.Slider(scroll, "Ghost Body Transparency", "Locally make your character translucent (0 to 90%).", 0, 90, 0, function(v)
            ghostAlpha = v / 100
            local lp = Players.LocalPlayer
            local char = lp and lp.Character
            if not char then return end
            for _, p in ipairs(char:GetDescendants()) do
                if p:IsA("BasePart") and p.Name ~= "HumanoidRootPart" then
                    if origGhostTrans[p] == nil then
                        origGhostTrans[p] = p.Transparency
                    end
                    p.Transparency = v == 0 and origGhostTrans[p] or math.max(origGhostTrans[p], ghostAlpha)
                end
            end
        end)

        Themes.OnChange(function()
            if trailObj and trailObj.Parent then
                trailObj.Color = ColorSequence.new({
                    ColorSequenceKeypoint.new(0, C.AccentBrt),
                    ColorSequenceKeypoint.new(0.5, C.Accent),
                    ColorSequenceKeypoint.new(1, C.AccentGlow),
                })
            end
            if selfChamsMode ~= "Off" and selfChamsMode ~= "Rainbow Neon" then
                applySelfChams(selfChamsMode)
            end
        end)

        Env.OnUnload(function()
            if fovConn       then fovConn:Disconnect();       fovConn       = nil end
            if freecamOn or freecamConn or fcBound then stopFreeCam() end
            if thudConn      then thudConn:Disconnect();      thudConn      = nil end
            if timeConn      then timeConn:Disconnect();      timeConn      = nil end
            if fogConn       then fogConn:Disconnect();       fogConn       = nil end
            if trailCharConn then trailCharConn:Disconnect(); trailCharConn = nil end
            if selfChamsConn then selfChamsConn:Disconnect(); selfChamsConn = nil end
            clearTrail()
            restoreSelfChams()
            pcall(function() if bloomInst and bloomInst.Parent then bloomInst:Destroy() end end)
            pcall(function() if ccInst and ccInst.Parent then ccInst:Destroy() end end)
            pcall(function() if THud and THud.Parent then THud:Destroy() end end)
        end)
    end

    return CameraFX
end

__modules["features/character"] = function()
    -- Character features: Size scaling (R15 & R6) and Lighting utilities

    local Env        = __require("core/env")
    local Components = __require("ui/components")

    local RUN      = Env.RUN
    local Players  = Env.Players
    local Lighting = Env.Lighting

    local Character = {}

    local function getHum()
        local plr  = Players.LocalPlayer
        local char = plr and plr.Character
        return char and char:FindFirstChildOfClass("Humanoid")
    end

    function Character.Mount(scroll)
        -- ── Character Size ───────────────────────────────────────────
        Components.Section(scroll, "Character Size")

        local sizeOn   = false
        local sizeVal  = 1
        local sizeConn = nil
        local r6Cache  = setmetatable({}, { __mode = "k" })

        local function applySize()
            local hum = getHum()
            if not hum then return end
            local char = hum.Parent
            if not char then return end

            local targetScale = sizeOn and sizeVal or 1
            if hum.RigType == Enum.HumanoidRigType.R15 then
                for _, scaleName in ipairs({ "BodyDepthScale", "BodyHeightScale", "BodyWidthScale", "HeadScale" }) do
                    local scaleObj = hum:FindFirstChild(scaleName)
                    if scaleObj and scaleObj:IsA("NumberValue") then
                        scaleObj.Value = targetScale
                    end
                end
            else
                local cache = r6Cache[char]
                if not cache then
                    cache = {}
                    r6Cache[char] = cache
                end
                for _, v in ipairs(char:GetDescendants()) do
                    local dat = cache[v]
                    if not dat then
                        if v:IsA("BasePart") then
                            dat = { Type = "Part", Size = v.Size }
                            cache[v] = dat
                        elseif v:IsA("Motor6D") then
                            dat = { Type = "Motor6D", C0 = v.C0, C1 = v.C1 }
                            cache[v] = dat
                        elseif v:IsA("Attachment") then
                            dat = { Type = "Attachment", Position = v.Position }
                            cache[v] = dat
                        elseif v:IsA("SpecialMesh") or v:IsA("BlockMesh") or v:IsA("CylinderMesh") then
                            dat = { Type = "Mesh", Scale = v.Scale }
                            cache[v] = dat
                        end
                    end
                    if dat then
                        if dat.Type == "Part" then
                            v.Size = dat.Size * targetScale
                        elseif dat.Type == "Motor6D" then
                            v.C0 = CFrame.new(dat.C0.Position * targetScale) * (dat.C0 - dat.C0.Position)
                            v.C1 = CFrame.new(dat.C1.Position * targetScale) * (dat.C1 - dat.C1.Position)
                        elseif dat.Type == "Attachment" then
                            v.Position = dat.Position * targetScale
                        elseif dat.Type == "Mesh" then
                            v.Scale = dat.Scale * targetScale
                        end
                    end
                end
            end
        end

        Components.Toggle(scroll, "Toggle Size", "Force your character's scale. Works for R15 and R6.", function(on)
            sizeOn = on
            if on then
                if sizeConn then sizeConn:Disconnect() end
                sizeConn = RUN.Heartbeat:Connect(applySize)
            else
                if sizeConn then sizeConn:Disconnect(); sizeConn = nil end
                applySize()
            end
        end)

        Components.Slider(scroll, "Size Multiplier", "0.5 = Tiny, 1 = Normal, 3 = Giant.", 0.5, 3, 1, 0.1, function(v)
            sizeVal = v
            if sizeOn then applySize() end
        end)

        -- ── Lighting ─────────────────────────────────────────────────
        Components.Section(scroll, "Lighting")

        local fbConn = nil
        local origLighting = nil

        Components.Toggle(scroll, "Fullbright", "Removes shadows and forces ambient lighting to maximum.", function(on)
            if on then
                origLighting = {
                    Ambient        = Lighting.Ambient,
                    OutdoorAmbient = Lighting.OutdoorAmbient,
                    Brightness     = Lighting.Brightness,
                    GlobalShadows  = Lighting.GlobalShadows,
                }
                if fbConn then fbConn:Disconnect() end
                fbConn = RUN.RenderStepped:Connect(function()
                    Lighting.Ambient        = Color3.new(1, 1, 1)
                    Lighting.OutdoorAmbient = Color3.new(1, 1, 1)
                    Lighting.Brightness     = 2
                    Lighting.GlobalShadows  = false
                end)
            else
                if fbConn then fbConn:Disconnect(); fbConn = nil end
                if origLighting then
                    Lighting.Ambient        = origLighting.Ambient
                    Lighting.OutdoorAmbient = origLighting.OutdoorAmbient
                    Lighting.Brightness     = origLighting.Brightness
                    Lighting.GlobalShadows  = origLighting.GlobalShadows
                    origLighting = nil
                else
                    Lighting.GlobalShadows = true
                end
            end
        end)

        local charLightConn = nil
        local currentLight  = nil

        Components.Toggle(scroll, "Character Light", "Adds a PointLight to your character to illuminate dark areas.", function(on)
            local plr = Players.LocalPlayer
            if on then
                local function addL(char)
                    if currentLight then currentLight:Destroy() end
                    local hrp = char:WaitForChild("HumanoidRootPart", 5)
                    if hrp then
                        currentLight = Instance.new("PointLight")
                        currentLight.Range = 40
                        currentLight.Brightness = 1
                        currentLight.Shadows = false
                        currentLight.Parent = hrp
                    end
                end
                if plr.Character then addL(plr.Character) end
                charLightConn = plr.CharacterAdded:Connect(addL)
            else
                if charLightConn then charLightConn:Disconnect(); charLightConn = nil end
                if currentLight then currentLight:Destroy(); currentLight = nil end
            end
        end)

        Env.OnUnload(function()
            if sizeConn      then sizeConn:Disconnect();      sizeConn      = nil end
            if fbConn        then fbConn:Disconnect();        fbConn        = nil end
            if charLightConn then charLightConn:Disconnect(); charLightConn = nil end
            if currentLight  then pcall(function() currentLight:Destroy() end); currentLight = nil end
        end)
    end

    return Character
end

__modules["features/combat"] = function()
    -- External-style Combat suite: Mouse/Camera Aimbot, Velocity Prediction, FOV & Snapline, Triggerbot, and Hitbox Expander

    local Env        = __require("core/env")
    local Themes     = __require("ui/themes")
    local Primitives = __require("ui/primitives")
    local Components = __require("ui/components")
    local Toast      = __require("ui/toast")
    local Visuals    = __require("features/visuals")

    local UIS     = Env.UIS
    local RUN     = Env.RUN
    local Players = Env.Players
    local SG      = Env.SG
    local C       = Themes.C
    local mkF     = Primitives.mkF
    local rnd     = Primitives.rnd
    local strk    = Primitives.strk

    local Combat = {}

    function Combat.Mount(scroll)
        local aimbotOn           = false
        local aimMethod          = "Camera CFrame"
        local aimKeyMode         = "Right Mouse"
        local aimTargetPlayers   = true
        local aimTargetMonsters  = false
        local aimPart            = "Head"
        local aimPriority        = "Crosshair"
        local stickyTarget       = true
        local aimSmoothness      = 1
        local predictionOn       = false
        local predictionFactor   = 0.12

        local aimUseFOV          = true
        local aimFOVRadius       = 150
        local aimShowFOV         = false
        local targetSnaplineOn   = false
        local aimWallCheck       = false
        local aimTeamCheck       = false

        local triggerbotOn       = false
        local triggerMode        = "Crosshair Raycast"
        local triggerDelaySec    = 0.08
        local lastShotTime       = 0
        local lastAmmoWarnTime   = 0
        local warnedMouseMove    = false

        local hitboxOn           = false
        local hitboxPartName     = "HumanoidRootPart"
        local hitboxSize         = 6
        local hitboxTrans        = 0.6
        local hitboxCache        = {} -- [BasePart] = { Size, Transparency, CanCollide, Massless }

        local autoEscapeOnDamage = false
        local currentTarget      = nil
        local combatLoopConn     = nil
        local hitboxLoopConn     = nil
        local lpHealthConn       = nil

        -- ── FOV Circle & Target Snapline HUD ─────────────────────────
        local fovGuiCircle = mkF(SG, UDim2.new(0, 300, 0, 300), UDim2.new(0.5, -150, 0.5, -150), "Accent", "FOVCircleGui", 80)
        fovGuiCircle.BackgroundTransparency = 1
        fovGuiCircle.Visible = false
        rnd(fovGuiCircle, 150)
        local fovStrk = strk(fovGuiCircle, "AccentBrt", 1.5)
        fovStrk.Transparency = 0.25

        local snapLine = Instance.new("Frame")
        snapLine.Name = "BstlarTargetSnapline"
        snapLine.AnchorPoint = Vector2.new(0.5, 0.5)
        snapLine.BorderSizePixel = 0
        snapLine.BackgroundColor3 = C.AccentBrt
        snapLine.BackgroundTransparency = 0.15
        snapLine.Visible = false
        snapLine.ZIndex = 79
        snapLine.Parent = SG

        Themes.OnChange(function()
            if snapLine and snapLine.Parent then
                snapLine.BackgroundColor3 = C.AccentBrt
            end
        end)

        local function updateFOVCircle()
            if aimShowFOV then
                fovGuiCircle.Size = UDim2.new(0, aimFOVRadius * 2, 0, aimFOVRadius * 2)
                rnd(fovGuiCircle, aimFOVRadius)
                local mousePos = UIS:GetMouseLocation()
                fovGuiCircle.Position = UDim2.new(0, mousePos.X - aimFOVRadius, 0, mousePos.Y - aimFOVRadius)
                fovGuiCircle.Visible = true
            else
                fovGuiCircle.Visible = false
            end
        end

        local function isAimKeyDown()
            if aimKeyMode == "Always On" then
                return true
            elseif aimKeyMode == "Right Mouse" then
                return UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
            elseif aimKeyMode == "Left Alt" then
                return UIS:IsKeyDown(Enum.KeyCode.LeftAlt)
            elseif aimKeyMode == "Left Shift" then
                return UIS:IsKeyDown(Enum.KeyCode.LeftShift)
            elseif aimKeyMode == "E" then
                return UIS:IsKeyDown(Enum.KeyCode.E)
            elseif aimKeyMode == "Q" then
                return UIS:IsKeyDown(Enum.KeyCode.Q)
            elseif aimKeyMode == "X" then
                return UIS:IsKeyDown(Enum.KeyCode.X)
            end
            return false
        end

        local function getPredictedPosition(targetPart)
            local pos = targetPart.Position
            if not predictionOn then return pos end
            local char = targetPart.Parent
            local root = (char and (char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart)) or targetPart
            local vel = Vector3.new()
            pcall(function() vel = root.AssemblyLinearVelocity end)
            if vel.Magnitude == 0 then
                pcall(function() vel = root.Velocity end)
            end
            return pos + vel * predictionFactor
        end

        local function resolveAimPart(char)
            return char:FindFirstChild(aimPart)
                or (aimPart == "Torso" and char:FindFirstChild("UpperTorso"))
                or char:FindFirstChild("Head")
                or char:FindFirstChild("HumanoidRootPart")
                or char.PrimaryPart
                or char:FindFirstChildWhichIsA("BasePart")
        end

        local function hasLineOfSight(camera, targetPart, char)
            local origin = camera.CFrame.Position
            local dir = targetPart.Position - origin
            local params = RaycastParams.new()
            params.FilterType = Enum.RaycastFilterType.Exclude
            local lp = Players.LocalPlayer
            params.FilterDescendantsInstances = lp and lp.Character and { lp.Character } or {}
            local res = workspace:Raycast(origin, dir, params)
            return not res or res.Instance:IsDescendantOf(char)
        end

        local function isTargetValid(targetPart)
            if not targetPart or not targetPart.Parent then return false end
            local char = targetPart.Parent
            local hum = char:FindFirstChildOfClass("Humanoid")
            if hum and hum.Health <= 0 then return false end

            local lp = Players.LocalPlayer
            local plr = Players:GetPlayerFromCharacter(char)
            if plr then
                if plr == lp then return false end
                if not aimTargetPlayers then return false end
                if aimTeamCheck and lp and lp.Team and plr.Team and lp.Team == plr.Team then return false end
            elseif not aimTargetMonsters then
                return false
            end

            local camera = workspace.CurrentCamera
            if not camera then return false end
            local screenPos, onScreen = camera:WorldToViewportPoint(targetPart.Position)
            if not onScreen then return false end

            if aimUseFOV then
                local mousePos = UIS:GetMouseLocation()
                local dist = (Vector2.new(screenPos.X, screenPos.Y) - mousePos).Magnitude
                if dist > aimFOVRadius then return false end
            end

            if aimWallCheck and not hasLineOfSight(camera, targetPart, char) then
                return false
            end

            return true
        end

        local function getBestTarget()
            if stickyTarget and currentTarget and isTargetValid(currentTarget) then
                return currentTarget
            end

            local camera = workspace.CurrentCamera
            if not camera then return nil end

            local mousePos = UIS:GetMouseLocation()
            local lp = Players.LocalPlayer
            local lChar = lp and lp.Character
            local lRoot = lChar and (lChar:FindFirstChild("HumanoidRootPart") or lChar.PrimaryPart)

            local candidates = {}
            if aimTargetPlayers then
                for _, p in ipairs(Players:GetPlayers()) do
                    if p ~= lp and p.Character then
                        if not (aimTeamCheck and lp and lp.Team and p.Team and lp.Team == p.Team) then
                            table.insert(candidates, p.Character)
                        end
                    end
                end
            end

            if aimTargetMonsters then
                for _, v in ipairs(workspace:GetDescendants()) do
                    if v:IsA("Model") and not Players:GetPlayerFromCharacter(v) and Visuals.IsMonster(v) then
                        table.insert(candidates, v)
                    end
                end
            end

            local bestPart  = nil
            local bestScore = math.huge

            for _, char in ipairs(candidates) do
                local hum = char:FindFirstChildOfClass("Humanoid")
                if hum and hum.Health <= 0 then continue end

                local targetPart = resolveAimPart(char)
                if not targetPart then continue end

                local screenPos, onScreen = camera:WorldToViewportPoint(targetPart.Position)
                if not onScreen then continue end

                local fovDist = (Vector2.new(screenPos.X, screenPos.Y) - mousePos).Magnitude
                if aimUseFOV and fovDist > aimFOVRadius then continue end

                if aimWallCheck and not hasLineOfSight(camera, targetPart, char) then
                    continue
                end

                local score = fovDist
                if aimPriority == "Distance" then
                    score = lRoot and (targetPart.Position - lRoot.Position).Magnitude or (targetPart.Position - camera.CFrame.Position).Magnitude
                elseif aimPriority == "Lowest HP" then
                    score = hum and hum.Health or 999999
                end

                if score < bestScore then
                    bestScore = score
                    bestPart = targetPart
                end
            end

            return bestPart
        end

        local function triggerShoot()
            local now = tick()
            if now - lastShotTime < triggerDelaySec then return end
            lastShotTime = now

            local lp = Players.LocalPlayer
            local char = lp and lp.Character

            if mouse1click then
                pcall(function() mouse1click() end)
            elseif mouse1press and mouse1release then
                pcall(function() mouse1press(); task.wait(0.01); mouse1release() end)
            end

            if char then
                local tool = char:FindFirstChildOfClass("Tool")
                if tool then
                    local ammo = tool:FindFirstChild("Ammo") or tool:FindFirstChild("Clip") or tool:FindFirstChild("CurrentAmmo")
                    if ammo and type(ammo.Value) == "number" and ammo.Value <= 0 then
                        if now - lastAmmoWarnTime > 5 then
                            lastAmmoWarnTime = now
                            Toast.Notify("Combat", "Equipped tool is out of ammo!", "warning", 3)
                        end
                    end
                    pcall(function() tool:Activate() end)
                end
            end

            pcall(function()
                local vu = game:GetService("VirtualUser")
                vu:Button1Down(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
                task.wait(0.02)
                vu:Button1Up(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
            end)
        end

        local function updateSnapline(targetPos)
            if not targetSnaplineOn or not targetPos then
                snapLine.Visible = false
                return
            end
            local camera = workspace.CurrentCamera
            if not camera then snapLine.Visible = false; return end
            local scr, onScr = camera:WorldToViewportPoint(targetPos)
            if not onScr then snapLine.Visible = false; return end

            local origin = UIS:GetMouseLocation()
            local dest   = Vector2.new(scr.X, scr.Y)
            local delta  = dest - origin
            local mid    = (origin + dest) * 0.5
            snapLine.Visible  = true
            snapLine.Size     = UDim2.new(0, delta.Magnitude, 0, 1.5)
            snapLine.Position = UDim2.new(0, mid.X, 0, mid.Y)
            snapLine.Rotation = math.deg(math.atan2(delta.Y, delta.X))
        end

        local function updateCombatLoop(dt)
            updateFOVCircle()

            local aimPos = nil
            if aimbotOn then
                if not isAimKeyDown() then
                    currentTarget = nil
                else
                    currentTarget = getBestTarget()
                    if currentTarget then
                        local camera = workspace.CurrentCamera
                        if camera then
                            aimPos = getPredictedPosition(currentTarget)
                            if aimMethod == "Mouse (mousemoverel)" then
                                if mousemoverel then
                                    local scr, onScr = camera:WorldToViewportPoint(aimPos)
                                    if onScr then
                                        local mousePos = UIS:GetMouseLocation()
                                        local smoothDiv = math.max(1, aimSmoothness * 0.25)
                                        local dx = (scr.X - mousePos.X) / smoothDiv
                                        local dy = (scr.Y - mousePos.Y) / smoothDiv
                                        pcall(mousemoverel, dx, dy)
                                    end
                                else
                                    if not warnedMouseMove then
                                        warnedMouseMove = true
                                        Toast.Notify("Combat", "mousemoverel unavailable — falling back to Camera CFrame.", "warning", 3)
                                    end
                                    local targetCF = CFrame.new(camera.CFrame.Position, aimPos)
                                    camera.CFrame = aimSmoothness <= 1 and targetCF or camera.CFrame:Lerp(targetCF, math.clamp((dt or 0.016) * (101 - aimSmoothness) * 0.5, 0.01, 1))
                                end
                            else
                                local targetCF = CFrame.new(camera.CFrame.Position, aimPos)
                                if aimSmoothness <= 1 then
                                    camera.CFrame = targetCF
                                else
                                    local alpha = math.clamp((dt or 0.016) * (101 - aimSmoothness) * 0.5, 0.01, 1)
                                    camera.CFrame = camera.CFrame:Lerp(targetCF, alpha)
                                end
                            end
                        end
                    end
                end
            else
                currentTarget = nil
            end

            updateSnapline(aimPos)

            if triggerbotOn then
                if triggerMode == "Aimbot Lock" then
                    if currentTarget then
                        triggerShoot()
                    end
                else
                    local camera = workspace.CurrentCamera
                    if camera then
                        local mousePos = UIS:GetMouseLocation()
                        local unitRay = camera:ViewportPointToRay(mousePos.X, mousePos.Y)
                        local params = RaycastParams.new()
                        params.FilterType = Enum.RaycastFilterType.Exclude
                        local lp = Players.LocalPlayer
                        if lp and lp.Character then
                            params.FilterDescendantsInstances = { lp.Character }
                        end
                        local res = workspace:Raycast(unitRay.Origin, unitRay.Direction * 1000, params)
                        if res and res.Instance then
                            local hitModel = res.Instance:FindFirstAncestorOfClass("Model")
                            if hitModel then
                                local hum = hitModel:FindFirstChildOfClass("Humanoid")
                                if not hum or hum.Health > 0 then
                                    local isPlr = Players:GetPlayerFromCharacter(hitModel)
                                    local teamOk = not (aimTeamCheck and isPlr and lp and lp.Team and isPlr.Team and lp.Team == isPlr.Team)
                                    if (isPlr and aimTargetPlayers and isPlr ~= lp and teamOk) or (not isPlr and aimTargetMonsters and Visuals.IsMonster(hitModel)) then
                                        triggerShoot()
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        -- ── Hitbox Expander Loop ─────────────────────────────────────
        local function restoreAllHitboxes()
            for part, orig in pairs(hitboxCache) do
                if part and part.Parent then
                    pcall(function()
                        part.Size         = orig.Size
                        part.Transparency = orig.Transparency
                        part.CanCollide   = orig.CanCollide
                        part.Massless     = orig.Massless
                    end)
                end
            end
            table.clear(hitboxCache)
        end

        local function updateHitboxes()
            if not hitboxOn or Env.IsUnloaded() then return end
            local lp = Players.LocalPlayer
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= lp and p.Character then
                    local skipTeam = aimTeamCheck and lp and lp.Team and p.Team and lp.Team == p.Team
                    local part = p.Character:FindFirstChild(hitboxPartName) or p.Character:FindFirstChild("HumanoidRootPart")
                    if part and part:IsA("BasePart") then
                        if skipTeam then
                            local orig = hitboxCache[part]
                            if orig then
                                pcall(function()
                                    part.Size         = orig.Size
                                    part.Transparency = orig.Transparency
                                    part.CanCollide   = orig.CanCollide
                                    part.Massless     = orig.Massless
                                end)
                                hitboxCache[part] = nil
                            end
                        else
                            if not hitboxCache[part] then
                                hitboxCache[part] = {
                                    Size         = part.Size,
                                    Transparency = part.Transparency,
                                    CanCollide   = part.CanCollide,
                                    Massless     = part.Massless,
                                }
                            end
                            pcall(function()
                                part.Size         = Vector3.new(hitboxSize, hitboxSize, hitboxSize)
                                part.Transparency = hitboxTrans
                                part.CanCollide   = false
                                part.Massless     = true
                            end)
                        end
                    end
                end
            end
        end

        local function hookHealth()
            if lpHealthConn then lpHealthConn:Disconnect(); lpHealthConn = nil end
            local lp = Players.LocalPlayer
            local char = lp and lp.Character
            if not char then return end
            local hum = char:WaitForChild("Humanoid", 3)
            if not hum then return end

            local lastHealth = hum.Health
            lpHealthConn = hum.HealthChanged:Connect(function(newH)
                if newH < lastHealth and autoEscapeOnDamage then
                    local dest = char:GetPivot() * CFrame.new(math.random(-50, 50), 100, math.random(-50, 50))
                    pcall(function() char:PivotTo(dest) end)
                end
                lastHealth = newH
            end)
        end

        if Players.LocalPlayer then
            Env.TrackConn(Players.LocalPlayer.CharacterAdded:Connect(hookHealth))
            task.spawn(hookHealth)
        end

        local function toggleCombatLoop()
            if aimbotOn or triggerbotOn or aimShowFOV then
                if not combatLoopConn then
                    combatLoopConn = RUN.RenderStepped:Connect(updateCombatLoop)
                end
            else
                if combatLoopConn then combatLoopConn:Disconnect(); combatLoopConn = nil end
                if fovGuiCircle then fovGuiCircle.Visible = false end
                if snapLine then snapLine.Visible = false end
            end
        end

        Env.OnUnload(function()
            if combatLoopConn then combatLoopConn:Disconnect(); combatLoopConn = nil end
            if hitboxLoopConn then hitboxLoopConn:Disconnect(); hitboxLoopConn = nil end
            if lpHealthConn   then lpHealthConn:Disconnect();   lpHealthConn   = nil end
            restoreAllHitboxes()
            if fovGuiCircle   then pcall(function() fovGuiCircle:Destroy() end) end
            if snapLine       then pcall(function() snapLine:Destroy() end) end
        end)

        -- ── Aimbot Controls ──────────────────────────────────────────
        Components.Section(scroll, "Aimbot")
        Components.Toggle(scroll, "Aimbot", "External-style aim assist locking onto valid targets.", function(on)
            aimbotOn = on; toggleCombatLoop()
        end)
        Components.Dropdown(scroll, "Aim Method", "Mouse (mousemoverel) simulates external cursor aim; Camera CFrame locks camera.", function()
            return { "Camera CFrame", "Mouse (mousemoverel)" }
        end, function(sel)
            aimMethod = sel
            warnedMouseMove = false
        end, { Default = "Camera CFrame" })
        Components.Dropdown(scroll, "Aim Key", "Hold key required for Aimbot activation.", function()
            return { "Right Mouse", "Always On", "Left Alt", "Left Shift", "E", "Q", "X" }
        end, function(sel)
            aimKeyMode = sel
        end, { Default = "Right Mouse" })
        Components.Dropdown(scroll, "Aim Part", "Target bone/part to track.", function()
            return { "Head", "HumanoidRootPart", "UpperTorso", "Torso" }
        end, function(sel)
            aimPart = sel
        end, { Default = "Head" })
        Components.Dropdown(scroll, "Target Priority", "How Aimbot ranks targets inside FOV.", function()
            return { "Crosshair", "Distance", "Lowest HP" }
        end, function(sel)
            aimPriority = sel
        end, { Default = "Crosshair" })
        Components.Toggle(scroll, "Sticky Target", "Stay locked on current target until dead or out of FOV.", function(on)
            stickyTarget = on
        end, { Default = true })
        Components.Slider(scroll, "Smoothness", "Aim smoothing. 1 = Instant snap, higher = smoother tracking.", 1, 100, 1, function(v)
            aimSmoothness = v
        end)
        Components.Toggle(scroll, "Velocity Prediction", "Leads moving targets using AssemblyLinearVelocity.", function(on)
            predictionOn = on
        end)
        Components.Slider(scroll, "Prediction Factor", "Lead multiplier in seconds (0.12 = 120ms lead).", 0.01, 0.30, 0.12, 0.01, function(v)
            predictionFactor = v
        end)

        -- ── Targeting & FOV ──────────────────────────────────────────
        Components.Section(scroll, "Targeting & FOV")
        Components.Toggle(scroll, "Target Players", "Allow Aimbot and Triggerbot to target players.", function(on)
            aimTargetPlayers = on
        end, { Default = true })
        Components.Toggle(scroll, "Target Monsters", "Allow Aimbot and Triggerbot to target moving NPCs/monsters.", function(on)
            aimTargetMonsters = on
        end)
        Components.Toggle(scroll, "Use FOV", "Restrict target acquisition inside the FOV radius.", function(on)
            aimUseFOV = on
        end, { Default = true })
        Components.Slider(scroll, "FOV Radius", "Radius of the FOV circle in pixels.", 20, 500, 150, function(v)
            aimFOVRadius = v
            updateFOVCircle()
        end)
        Components.Toggle(scroll, "Show FOV Circle", "Draws the FOV ring around your cursor.", function(on)
            aimShowFOV = on; toggleCombatLoop()
        end)
        Components.Toggle(scroll, "Target Snapline", "Draws a line from your cursor to the locked target.", function(on)
            targetSnaplineOn = on
            if not on and snapLine then snapLine.Visible = false end
        end)
        Components.Toggle(scroll, "Wall Check", "Only target entities with clear line of sight.", function(on)
            aimWallCheck = on
        end)
        Components.Toggle(scroll, "Team Check", "Ignore players on your team across Aimbot, Triggerbot, and Hitboxes.", function(on)
            aimTeamCheck = on
        end)

        -- ── Triggerbot ───────────────────────────────────────────────
        Components.Section(scroll, "Triggerbot")
        Components.Toggle(scroll, "Triggerbot", "Automatically fires when crosshair hovers a valid target.", function(on)
            triggerbotOn = on; toggleCombatLoop()
        end)
        Components.Dropdown(scroll, "Trigger Mode", "Crosshair Raycast fires on cursor hover; Aimbot Lock fires while locked.", function()
            return { "Crosshair Raycast", "Aimbot Lock" }
        end, function(sel)
            triggerMode = sel
        end, { Default = "Crosshair Raycast" })
        Components.Slider(scroll, "Trigger Delay (ms)", "Minimum reaction delay between shots in milliseconds.", 10, 500, 80, 5, function(v)
            triggerDelaySec = v / 1000
        end)

        -- ── Hitbox Expander ──────────────────────────────────────────
        Components.Section(scroll, "Hitbox Expander")
        Components.Toggle(scroll, "Hitbox Expander", "Locally expands enemy hitboxes for easier hits (restores on disable).", function(on)
            hitboxOn = on
            if on then
                if hitboxLoopConn then hitboxLoopConn:Disconnect() end
                local nextUpd = 0
                hitboxLoopConn = RUN.Heartbeat:Connect(function()
                    if tick() < nextUpd then return end
                    nextUpd = tick() + 0.15
                    updateHitboxes()
                end)
                updateHitboxes()
            else
                if hitboxLoopConn then hitboxLoopConn:Disconnect(); hitboxLoopConn = nil end
                restoreAllHitboxes()
            end
        end)
        Components.Dropdown(scroll, "Hitbox Part", "Which enemy body part to expand.", function()
            return { "HumanoidRootPart", "Head" }
        end, function(sel)
            restoreAllHitboxes()
            hitboxPartName = sel
        end, { Default = "HumanoidRootPart" })
        Components.Slider(scroll, "Hitbox Size", "Expanded hitbox dimensions in studs.", 2, 20, 6, 0.5, function(v)
            hitboxSize = v
        end)
        Components.Slider(scroll, "Hitbox Transparency", "Visual transparency of expanded hitboxes (0 = solid, 100 = invisible).", 0, 100, 60, 5, function(v)
            hitboxTrans = v / 100
        end)

        -- ── Survivability ────────────────────────────────────────────
        Components.Section(scroll, "Survivability")
        Components.Toggle(scroll, "Auto Escape on Damage", "Warps you away randomly when taking health damage.", function(on)
            autoEscapeOnDamage = on
        end)
    end

    return Combat
end

__modules["features/extras"] = function()
    -- System tabs: Overlays, Themes, and Settings/Utilities

    local Env        = __require("core/env")
    local Themes     = __require("ui/themes")
    local Components = __require("ui/components")
    local Overlay    = __require("ui/overlay")
    local Toast      = __require("ui/toast")
    local Window     = __require("ui/window")

    local Players = Env.Players

    local Extras = {}

    function Extras.MountOverlays(scroll)
        Components.Section(scroll, "Floating HUD Counters")
        Components.Toggle(scroll, "Show FPS", "Display live frame rate in the floating HUD.", function(v)
            Overlay.SetVisible("fps", v)
        end)
        Components.Toggle(scroll, "Show Ping", "Display network latency in the floating HUD.", function(v)
            Overlay.SetVisible("ping", v)
        end)
        Components.Toggle(scroll, "Show Players", "Display player count in the floating HUD.", function(v)
            Overlay.SetVisible("plrs", v)
        end)
        Components.Toggle(scroll, "Show Game Name", "Display current experience title in the HUD.", function(v)
            Overlay.SetVisible("game", v)
        end)
        Components.Toggle(scroll, "Show Coordinates", "Display live XYZ world coordinates in the HUD.", function(v)
            Overlay.SetVisible("pos", v)
        end)
        Components.Toggle(scroll, "Show Velocity", "Display live character speed (studs/sec) in the HUD.", function(v)
            Overlay.SetVisible("spd", v)
        end)
        Components.Toggle(scroll, "Show Session Uptime", "Display elapsed session timer in the HUD.", function(v)
            Overlay.SetVisible("time", v)
        end)

        Components.Section(scroll, "HUD Widgets")
        Components.Toggle(scroll, "Watermark HUD", "Displays an external-style top bar with version, FPS, ping, and clock.", function(v)
            Overlay.SetWatermarkEnabled(v)
        end)
        Components.Toggle(scroll, "Keystrokes HUD", "Shows a draggable live WASD + Space key press visualizer.", function(v)
            Overlay.SetKeystrokesEnabled(v)
        end)

        local cornerNames = { "Top-Left", "Top-Right", "Bottom-Left", "Bottom-Right" }
        Components.Button(scroll, "Overlay Corner", "Cycle the floating HUD through screen corners.", "Cycle", function()
            local idx = Overlay.CycleCorner()
            Toast.Notify("Overlay", "Moved HUD to " .. (cornerNames[idx] or "corner"), "info", 1.8)
        end)

        Components.Section(scroll, "Live Metrics")
        Components.StatsCard(scroll)
    end

    function Extras.MountThemes(scroll)
        Components.Section(scroll, "Theme Presets")

        local setThemeHue, setGlassSlider

        Components.Dropdown(scroll, "Theme Preset", "Switch between curated dark and glass themes.", function()
            return Themes.PresetOrder
        end, function(sel)
            Themes.ApplyPreset(sel)
            if setThemeHue then setThemeHue(Themes.GetDefaultHueDeg()) end
            if setGlassSlider then
                setGlassSlider(math.floor(Themes.GetGlassAlpha() * 100 + 0.5))
            end
            Toast.Notify("Theme", "Applied " .. sel, "success", 2)
        end, { Default = Themes.GetPresetName() })

        Components.Section(scroll, "Fine Tuning")

        local defaultHue = Themes.GetDefaultHueDeg()
        _, setThemeHue = Components.Slider(scroll, "Theme Hue", "Shift the active theme's hue across the spectrum.", 0, 360, defaultHue, function(v)
            Themes.ApplyHue(v / 360)
        end)

        _, setGlassSlider = Components.Slider(scroll, "Glass Transparency", "Adjust window translucency (0 = solid, 45 = frosted).", 0, 45, 0, function(v)
            Themes.SetGlassAlpha(v / 100)
        end)

        Components.Button(scroll, "Randomize Hue", "Pick a random accent hue on the current preset.", "Random", function()
            local rndHue = math.random()
            Themes.ApplyHue(rndHue)
            setThemeHue(math.floor(rndHue * 360 + 0.5))
        end)

        local rainbowThemeConn = nil
        local themeHuePos = 0
        Components.Toggle(scroll, "Rainbow Accent Cycle", "Continuously shifts the UI accent hue across the spectrum.", function(on)
            if on then
                if rainbowThemeConn then rainbowThemeConn:Disconnect() end
                local nextTick = 0
                rainbowThemeConn = Env.RUN.RenderStepped:Connect(function(dt)
                    themeHuePos = (themeHuePos + (dt or 0.016) * 0.12) % 1
                    if tick() >= nextTick then
                        nextTick = tick() + 0.05
                        Themes.ApplyHue(themeHuePos)
                    end
                end)
            else
                if rainbowThemeConn then rainbowThemeConn:Disconnect(); rainbowThemeConn = nil end
            end
        end)

        Env.OnUnload(function()
            if rainbowThemeConn then rainbowThemeConn:Disconnect(); rainbowThemeConn = nil end
        end)

        Components.Button(scroll, "Reset Theme", "Restore the default Obsidian Violet theme.", "Reset", function()
            Themes.ApplyPreset("Obsidian Violet")
            Themes.SetGlassAlpha(0)
            setThemeHue(Themes.GetDefaultHueDeg())
            setGlassSlider(0)
            Toast.Notify("Theme", "Restored Obsidian Violet.", "info", 2)
        end)
    end

    function Extras.MountSettings(scroll)
        Components.Section(scroll, "Interface & Controls")

        Components.Keybind(scroll, "Toggle GUI Key", "Press this key anytime to hide or show BstlarGui.", Enum.KeyCode.RightShift, function(keyCode)
            Window.SetToggleKey(keyCode)
            Toast.Notify("Settings", "Toggle key set to " .. keyCode.Name, "info", 2)
        end)

        Components.Toggle(scroll, "Disable Window Drag", "Lock the main window in its current position.", function(v)
            Window.SetDragGUI(not v)
        end)

        Components.Toggle(scroll, "Disable Pill Drag", "Lock the minimized floating pill in place.", function(v)
            Window.SetDragPill(not v)
        end)

        Components.Button(scroll, "Reset Positions", "Center the window, reset size, and reset pill spot.", "Reset", function()
            Window.ResetPositions()
            Toast.Notify("Interface", "Window size and positions reset.", "info", 2)
        end)

        local panicEnabled = false
        local panicKey     = Enum.KeyCode.End
        Components.Toggle(scroll, "Enable Panic Unload Key", "Pressing the Panic Key immediately strips all ESP/loops and unloads BstlarGui.", function(v)
            panicEnabled = v
        end)
        Components.Keybind(scroll, "Panic Unload Key", "Key used when Panic Unload is enabled (default: End).", Enum.KeyCode.End, function(keyCode)
            panicKey = keyCode
            Toast.Notify("Settings", "Panic key set to " .. keyCode.Name, "info", 2)
        end)
        Env.TrackConn(Env.UIS.InputBegan:Connect(function(input, gpe)
            if not panicEnabled or gpe or Env.IsUnloaded() then return end
            if input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode == panicKey then
                Env.Unload()
            end
        end))

        Components.Section(scroll, "External & Client Performance")

        Components.Slider(scroll, "FPS Cap", "Set client frame rate cap using setfpscap (0 = Unlimited).", 0, 360, 0, 15, function(v)
            if setfpscap then
                pcall(setfpscap, v)
            end
        end)

        Components.Button(scroll, "Uncap FPS", "Removes the Roblox 60 FPS limit via setfpscap(0).", "Uncap", function()
            if setfpscap then
                pcall(setfpscap, 0)
                Toast.Notify("Performance", "FPS cap removed (setfpscap(0)).", "success", 2)
            else
                Toast.Notify("Performance", "setfpscap not available in this context.", "warning", 2.5)
            end
        end)

        Components.Section(scroll, "Session Utilities")

        local antiKickConn = nil
        Components.Toggle(scroll, "Anti Kick", "Prevents the 20-minute idle disconnect.", function(on)
            local plr = Players.LocalPlayer
            if on then
                if antiKickConn then antiKickConn:Disconnect() end
                local vu = game:GetService("VirtualUser")
                antiKickConn = plr.Idled:Connect(function()
                    vu:Button2Down(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
                    task.wait(1)
                    vu:Button2Up(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
                end)
            else
                if antiKickConn then antiKickConn:Disconnect(); antiKickConn = nil end
            end
        end)

        local origLagSettings = {}
        Components.Toggle(scroll, "Anti Lag", "Strips decals, textures, and part materials for FPS.", function(on)
            if on then
                origLagSettings = {}
                for _, v in ipairs(workspace:GetDescendants()) do
                    if v:IsA("Decal") or v:IsA("Texture") then
                        origLagSettings[v] = v.Transparency
                        v.Transparency = 1
                    elseif v:IsA("BasePart") and v.Parent and not v.Parent:FindFirstChildOfClass("Humanoid") then
                        origLagSettings[v] = v.Material
                        v.Material = Enum.Material.SmoothPlastic
                    end
                end
                Toast.Notify("Performance", "Applied Anti-Lag pass.", "success", 2)
            else
                for v, val in pairs(origLagSettings) do
                    if v and v.Parent then
                        if v:IsA("BasePart") then
                            v.Material = val
                        else
                            v.Transparency = val
                        end
                    end
                end
                origLagSettings = {}
            end
        end)

        Components.Button(scroll, "Copy Discord Link", "Copy the Bstlar community invite to your clipboard.", "Copy", function()
            if setclipboard then
                setclipboard("https://discord.gg/XafCedTnp")
                Toast.Notify("Clipboard", "Copied Discord link!", "success", 2.5)
            else
                Toast.Notify("Clipboard", "setclipboard not available in this context.", "warning", 2.5)
            end
        end)

        Components.Section(scroll, "Danger Zone")

        Components.Button(scroll, "Kill Character", "Force resets your character.", "Kill", function()
            local lp = Players.LocalPlayer
            local char = lp and lp.Character
            if char then
                local hum = char:FindFirstChildOfClass("Humanoid")
                if hum then hum.Health = 0 else char:BreakJoints() end
            end
        end, { Confirm = true, Danger = true })

        Components.Button(scroll, "Kick Yourself", "Instantly disconnects you from the current server.", "Kick", function()
            local lp = Players.LocalPlayer
            if lp then lp:Kick("You have kicked yourself from the game.") end
        end, { Confirm = true, Danger = true })

        Components.Button(scroll, "Unload BstlarGui", "Cleanly disables all loops and destroys the GUI.", "Unload", function()
            Env.Unload()
        end, { Confirm = true, Danger = true })

        Env.OnUnload(function()
            if antiKickConn then antiKickConn:Disconnect(); antiKickConn = nil end
        end)
    end

    return Extras
end

__modules["features/movement"] = function()
    -- Movement features: Speed, Jump, Fly, Noclip

    local Env        = __require("core/env")
    local Components = __require("ui/components")
    local Toast      = __require("ui/toast")

    local UIS     = Env.UIS
    local RUN     = Env.RUN
    local Players = Env.Players

    local Movement = {}

    local function getHum()
        local plr  = Players.LocalPlayer
        local char = plr and plr.Character
        return char and char:FindFirstChildOfClass("Humanoid")
    end

    function Movement.Mount(scroll)
        local loopSpeedConn       = nil
        local loopSpeedBypassConn = nil
        local fixSpeedConn        = nil
        local loopSpeed           = 50

        local infJumpConn         = nil
        local loopJumpConn        = nil
        local loopJump            = 50

        local flySpeed            = 50
        local flying              = false
        local flyBg, flyBv

        local noclipConn          = nil
        local airPlatConn         = nil
        local airPlatPart         = nil
        local bhopConn            = nil
        local spinConn            = nil
        local spinSpeed           = 20
        local dashPower           = 65
        local origGravity         = workspace.Gravity
        local freezeConn          = nil
        local voidProtConn        = nil
        local antiFlingConn       = nil
        local lastSafeCFrame      = nil

        Env.OnUnload(function()
            if loopSpeedConn       then loopSpeedConn:Disconnect();       loopSpeedConn       = nil end
            if loopSpeedBypassConn then loopSpeedBypassConn:Disconnect(); loopSpeedBypassConn = nil end
            if fixSpeedConn        then fixSpeedConn:Disconnect();        fixSpeedConn        = nil end
            if infJumpConn         then infJumpConn:Disconnect();         infJumpConn         = nil end
            if loopJumpConn        then loopJumpConn:Disconnect();        loopJumpConn        = nil end
            if noclipConn          then noclipConn:Disconnect();          noclipConn          = nil end
            if airPlatConn         then airPlatConn:Disconnect();         airPlatConn         = nil end
            if bhopConn            then bhopConn:Disconnect();            bhopConn            = nil end
            if spinConn            then spinConn:Disconnect();            spinConn            = nil end
            if freezeConn          then freezeConn:Disconnect();          freezeConn          = nil end
            if voidProtConn        then voidProtConn:Disconnect();        voidProtConn        = nil end
            if antiFlingConn       then antiFlingConn:Disconnect();       antiFlingConn       = nil end
            pcall(function()
                local lp = Players.LocalPlayer
                local hrp = lp and lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
                if hrp then hrp.Anchored = false end
            end)
            if airPlatPart         then pcall(function() airPlatPart:Destroy() end); airPlatPart = nil end
            pcall(function() workspace.Gravity = origGravity end)
            flying = false
            if flyBg then pcall(function() flyBg:Destroy() end); flyBg = nil end
            if flyBv then pcall(function() flyBv:Destroy() end); flyBv = nil end
        end)

        -- ── Speed ────────────────────────────────────────────────────
        Components.Section(scroll, "Speed")

        Components.Toggle(scroll, "Loop Speed", "Bypasses server WalkSpeed resets by re-applying every frame.", function(on)
            if on then
                if fixSpeedConn then fixSpeedConn:Disconnect(); fixSpeedConn = nil end
                if loopSpeedConn then loopSpeedConn:Disconnect() end
                loopSpeedConn = RUN.Heartbeat:Connect(function()
                    local hum = getHum()
                    if hum then hum.WalkSpeed = loopSpeed end
                end)
            else
                if loopSpeedConn then loopSpeedConn:Disconnect(); loopSpeedConn = nil end
                pcall(function()
                    local hum = getHum()
                    if hum then hum.WalkSpeed = 16 end
                end)
            end
        end)

        Components.Toggle(scroll, "Loop Speed Bypass", "CFrame-based speed bypass for strict anti-cheats.", function(on)
            if on then
                if loopSpeedBypassConn then loopSpeedBypassConn:Disconnect() end
                local lp = Players.LocalPlayer
                loopSpeedBypassConn = RUN.RenderStepped:Connect(function(dt)
                    local char = lp.Character
                    if char then
                        local hum  = char:FindFirstChildOfClass("Humanoid")
                        local root = char:FindFirstChild("HumanoidRootPart")
                        if hum and root and hum.Health > 0 and hum.MoveDirection.Magnitude > 0 then
                            local targetSpeed = loopSpeed == 0 and 16 or loopSpeed
                            local mult = (targetSpeed - 16) * dt
                            if mult > 0 then
                                root.CFrame = root.CFrame + (hum.MoveDirection * mult)
                            end
                        end
                    end
                end)
            else
                if loopSpeedBypassConn then loopSpeedBypassConn:Disconnect(); loopSpeedBypassConn = nil end
            end
        end)

        local _, setWalkSpeed = Components.Slider(scroll, "Walk Speed", "Target WalkSpeed applied by the loop. Roblox default is 16.", 0, 100, 50, function(v)
            loopSpeed = v
            if loopSpeedConn then
                pcall(function()
                    local hum = getHum()
                    if hum then hum.WalkSpeed = loopSpeed end
                end)
            end
        end)

        Components.Button(scroll, "Reset Speed", "Instantly restores your WalkSpeed to the Roblox default (16).", "Reset", function()
            setWalkSpeed(16)
            pcall(function()
                local hum = getHum()
                if hum then hum.WalkSpeed = 16 end
            end)
            Toast.Notify("Movement", "WalkSpeed reset to 16.", "info", 2)
        end)

        Components.Button(scroll, "Fix Reloaded Speed", "Fixes stuck speed from a reloaded script by forcing it to 16.", "Fix", function()
            if fixSpeedConn then fixSpeedConn:Disconnect() end
            fixSpeedConn = RUN.Heartbeat:Connect(function()
                task.defer(function()
                    local hum = getHum()
                    if hum then hum.WalkSpeed = 16 end
                end)
            end)
            Toast.Notify("Movement", "Forced WalkSpeed lock to 16.", "success", 2)
        end)

        -- ── Jump ─────────────────────────────────────────────────────
        Components.Section(scroll, "Jump")

        Components.Toggle(scroll, "Infinite Jump", "Allows you to jump infinitely in mid-air.", function(on)
            if on then
                if infJumpConn then infJumpConn:Disconnect() end
                infJumpConn = UIS.InputBegan:Connect(function(input, gpe)
                    if gpe then return end
                    if input.KeyCode == Enum.KeyCode.Space then
                        local hum = getHum()
                        if hum then
                            hum:ChangeState(Enum.HumanoidStateType.Jumping)
                        end
                    end
                end)
            else
                if infJumpConn then infJumpConn:Disconnect(); infJumpConn = nil end
            end
        end)

        Components.Toggle(scroll, "Loop Jump Power", "Bypasses server JumpPower resets by re-applying every frame.", function(on)
            if on then
                if loopJumpConn then loopJumpConn:Disconnect() end
                loopJumpConn = RUN.Heartbeat:Connect(function()
                    local hum = getHum()
                    if hum then
                        hum.UseJumpPower = true
                        hum.JumpPower = loopJump
                    end
                end)
            else
                if loopJumpConn then loopJumpConn:Disconnect(); loopJumpConn = nil end
                pcall(function()
                    local hum = getHum()
                    if hum then hum.JumpPower = 50 end
                end)
            end
        end)

        local _, setJumpPower = Components.Slider(scroll, "Jump Boost", "Target JumpPower applied by the loop. Roblox default is 50.", 0, 200, 50, function(v)
            loopJump = v
            if loopJumpConn then
                pcall(function()
                    local hum = getHum()
                    if hum then
                        hum.UseJumpPower = true
                        hum.JumpPower = loopJump
                    end
                end)
            end
        end)

        Components.Button(scroll, "Reset Jump", "Instantly restores your JumpPower to the Roblox default (50).", "Reset", function()
            setJumpPower(50)
            pcall(function()
                local hum = getHum()
                if hum then hum.JumpPower = 50 end
            end)
            Toast.Notify("Movement", "JumpPower reset to 50.", "info", 2)
        end)

        -- ── Flight & Collision ───────────────────────────────────────
        Components.Section(scroll, "Flight & Collision")

        Components.Toggle(scroll, "Fly", "Allows you to fly freely with WASD + Space/E (up) & Ctrl/Q (down).", function(on)
            local plr = Players.LocalPlayer
            flying = on
            if flying then
                local char = plr.Character
                if char and char:FindFirstChild("HumanoidRootPart") then
                    local hrp = char.HumanoidRootPart
                    local hum = char:FindFirstChildOfClass("Humanoid")
                    if hum then hum.PlatformStand = true end

                    flyBg = Instance.new("BodyGyro", hrp)
                    flyBg.P = 9e4
                    flyBg.MaxTorque = Vector3.new(9e9, 9e9, 9e9)
                    flyBg.CFrame = hrp.CFrame

                    flyBv = Instance.new("BodyVelocity", hrp)
                    flyBv.Velocity = Vector3.new(0, 0.1, 0)
                    flyBv.MaxForce = Vector3.new(9e9, 9e9, 9e9)

                    task.spawn(function()
                        local camera = workspace.CurrentCamera
                        while flying and hrp and hrp.Parent and not Env.IsUnloaded() do
                            local moveDir = Vector3.new()
                            if UIS:IsKeyDown(Enum.KeyCode.W) then moveDir = moveDir + camera.CFrame.LookVector end
                            if UIS:IsKeyDown(Enum.KeyCode.S) then moveDir = moveDir - camera.CFrame.LookVector end
                            if UIS:IsKeyDown(Enum.KeyCode.A) then moveDir = moveDir - camera.CFrame.RightVector end
                            if UIS:IsKeyDown(Enum.KeyCode.D) then moveDir = moveDir + camera.CFrame.RightVector end
                            if UIS:IsKeyDown(Enum.KeyCode.Space) or UIS:IsKeyDown(Enum.KeyCode.E) then
                                moveDir = moveDir + Vector3.new(0, 1, 0)
                            end
                            if UIS:IsKeyDown(Enum.KeyCode.LeftControl) or UIS:IsKeyDown(Enum.KeyCode.Q) then
                                moveDir = moveDir - Vector3.new(0, 1, 0)
                            end

                            if moveDir.Magnitude > 0 then
                                flyBv.Velocity = moveDir.Unit * flySpeed
                            else
                                flyBv.Velocity = Vector3.new(0, 0, 0)
                            end
                            flyBg.CFrame = camera.CFrame
                            task.wait()
                        end
                    end)
                end
            else
                if flyBg then flyBg:Destroy(); flyBg = nil end
                if flyBv then flyBv:Destroy(); flyBv = nil end
                local char = plr.Character
                if char then
                    local hum = char:FindFirstChildOfClass("Humanoid")
                    if hum then hum.PlatformStand = false end
                end
            end
        end)

        Components.Slider(scroll, "Fly Speed", "Speed of flying. Range: 16 to 100.", 16, 100, 50, function(v)
            flySpeed = v
        end)

        Components.Toggle(scroll, "Noclip", "Allows you to walk straight through solid walls.", function(on)
            local plr = Players.LocalPlayer
            if on then
                if noclipConn then noclipConn:Disconnect() end
                noclipConn = RUN.Stepped:Connect(function()
                    if plr.Character then
                        for _, v in ipairs(plr.Character:GetDescendants()) do
                            if v:IsA("BasePart") and v.CanCollide then
                                v.CanCollide = false
                            end
                        end
                    end
                end)
            else
                if noclipConn then noclipConn:Disconnect(); noclipConn = nil end
                if plr.Character then
                    for _, v in ipairs(plr.Character:GetDescendants()) do
                        if v:IsA("BasePart") then
                            if v.Name == "HumanoidRootPart" or v.Name == "Torso" or v.Name == "UpperTorso" or v.Name == "LowerTorso" or v.Name == "Head" then
                                v.CanCollide = true
                            end
                        end
                    end
                end
            end
        end)

        -- ── Extra Movement & Physics ─────────────────────────────────
        Components.Section(scroll, "Extra Movement & Physics")

        Components.Toggle(scroll, "Air Walk Platform", "Spawns a translucent platform under your feet to walk on air.", function(on)
            if on then
                if airPlatPart then pcall(function() airPlatPart:Destroy() end) end
                airPlatPart = Instance.new("Part")
                airPlatPart.Name = "BstlarAirPlatform"
                airPlatPart.Anchored = true
                airPlatPart.CanCollide = true
                airPlatPart.Size = Vector3.new(8, 0.6, 8)
                airPlatPart.Material = Enum.Material.ForceField
                airPlatPart.Transparency = 0.65
                airPlatPart.Color = Color3.fromRGB(140, 110, 255)
                airPlatPart.Parent = workspace

                local fixedY = nil
                if airPlatConn then airPlatConn:Disconnect() end
                airPlatConn = RUN.Heartbeat:Connect(function()
                    local lp = Players.LocalPlayer
                    local char = lp and lp.Character
                    local hrp = char and char:FindFirstChild("HumanoidRootPart")
                    local hum = char and char:FindFirstChildOfClass("Humanoid")
                    if not hrp or not airPlatPart then return end

                    local hipH = hum and (hum.HipHeight + 2.2) or 3.4
                    if not fixedY or UIS:IsKeyDown(Enum.KeyCode.Space) then
                        fixedY = hrp.Position.Y - hipH
                    elseif UIS:IsKeyDown(Enum.KeyCode.LeftControl) then
                        fixedY = fixedY - 0.35
                    end
                    airPlatPart.CFrame = CFrame.new(hrp.Position.X, fixedY, hrp.Position.Z)
                end)
            else
                if airPlatConn then airPlatConn:Disconnect(); airPlatConn = nil end
                if airPlatPart then pcall(function() airPlatPart:Destroy() end); airPlatPart = nil end
            end
        end)

        Components.Toggle(scroll, "Bunny Hop", "Automatically jumps while moving on the ground.", function(on)
            if on then
                if bhopConn then bhopConn:Disconnect() end
                bhopConn = RUN.Heartbeat:Connect(function()
                    local hum = getHum()
                    if hum and hum.MoveDirection.Magnitude > 0.1 and hum.FloorMaterial ~= Enum.Material.Air then
                        hum:ChangeState(Enum.HumanoidStateType.Jumping)
                    end
                end)
            else
                if bhopConn then bhopConn:Disconnect(); bhopConn = nil end
            end
        end)

        Components.Toggle(scroll, "Spinbot", "Spins your character smoothly around the Y axis.", function(on)
            if on then
                if spinConn then spinConn:Disconnect() end
                spinConn = RUN.Heartbeat:Connect(function(dt)
                    local lp = Players.LocalPlayer
                    local char = lp and lp.Character
                    local hrp = char and char:FindFirstChild("HumanoidRootPart")
                    if hrp then
                        hrp.CFrame = hrp.CFrame * CFrame.Angles(0, math.rad(spinSpeed * 18 * (dt or 0.016)), 0)
                    end
                end)
            else
                if spinConn then spinConn:Disconnect(); spinConn = nil end
            end
        end)

        Components.Slider(scroll, "Spin Speed", "Rotation speed for Spinbot.", 5, 100, 20, function(v)
            spinSpeed = v
        end)

        local _, setGravSlider = Components.Slider(scroll, "World Gravity", "Adjust workspace gravity (Roblox default is 196).", 10, 400, math.floor(origGravity + 0.5), function(v)
            workspace.Gravity = v
        end)

        Components.Button(scroll, "Reset Gravity", "Restores workspace gravity back to normal.", "Reset", function()
            workspace.Gravity = origGravity
            setGravSlider(math.floor(origGravity + 0.5))
            Toast.Notify("Physics", "Gravity restored to " .. tostring(math.floor(origGravity + 0.5)), "info", 2)
        end)

        Components.Slider(scroll, "Dash Distance", "Impulse distance for Forward Dash.", 20, 150, 65, function(v)
            dashPower = v
        end)

        Components.Button(scroll, "Forward Dash", "Launches your character forward in the camera direction.", "Dash", function()
            local lp = Players.LocalPlayer
            local char = lp and lp.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            local cam = workspace.CurrentCamera
            if hrp and cam then
                local dir = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
                if dir.Magnitude > 0.01 then
                    hrp.AssemblyLinearVelocity = dir.Unit * dashPower + Vector3.new(0, 18, 0)
                end
            end
        end)

        -- ── External Character Utilities ─────────────────────────────
        Components.Section(scroll, "External Utilities")

        Components.Toggle(scroll, "Freeze Character", "Anchors your HumanoidRootPart in mid-air (great with a keybind).", function(on)
            local lp = Players.LocalPlayer
            if on then
                if freezeConn then freezeConn:Disconnect() end
                freezeConn = RUN.Heartbeat:Connect(function()
                    local hrp = lp and lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
                    if hrp then hrp.Anchored = true end
                end)
            else
                if freezeConn then freezeConn:Disconnect(); freezeConn = nil end
                pcall(function()
                    local hrp = lp and lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
                    if hrp then hrp.Anchored = false end
                end)
            end
        end)

        Components.Toggle(scroll, "Void Protection", "Saves last grounded position and warps back before falling into the void.", function(on)
            if on then
                if voidProtConn then voidProtConn:Disconnect() end
                voidProtConn = RUN.Heartbeat:Connect(function()
                    local lp = Players.LocalPlayer
                    local char = lp and lp.Character
                    local hrp = char and char:FindFirstChild("HumanoidRootPart")
                    local hum = char and char:FindFirstChildOfClass("Humanoid")
                    if not hrp or not hum or hum.Health <= 0 then return end

                    if hum.FloorMaterial ~= Enum.Material.Air then
                        lastSafeCFrame = hrp.CFrame
                    elseif lastSafeCFrame and hrp.Position.Y <= (workspace.FallenPartsDestroyHeight + 25) then
                        hrp.AssemblyLinearVelocity = Vector3.new()
                        pcall(function() char:PivotTo(lastSafeCFrame + Vector3.new(0, 4, 0)) end)
                    end
                end)
            else
                if voidProtConn then voidProtConn:Disconnect(); voidProtConn = nil end
                lastSafeCFrame = nil
            end
        end)

        Components.Toggle(scroll, "Anti-Fling", "Disables local collision with other players' characters to prevent flinging.", function(on)
            if on then
                if antiFlingConn then antiFlingConn:Disconnect() end
                antiFlingConn = RUN.Stepped:Connect(function()
                    local lp = Players.LocalPlayer
                    for _, p in ipairs(Players:GetPlayers()) do
                        if p ~= lp and p.Character then
                            for _, part in ipairs(p.Character:GetDescendants()) do
                                if part:IsA("BasePart") and part.CanCollide then
                                    part.CanCollide = false
                                end
                            end
                        end
                    end
                end)
            else
                if antiFlingConn then antiFlingConn:Disconnect(); antiFlingConn = nil end
            end
        end)
    end

    return Movement
end

__modules["features/teleport"] = function()
    -- Teleport features: Player Teleport, Behind/Orbit, Waypoints, Click-TP Tool, and Server Hop

    local Env        = __require("core/env")
    local Waypoints  = __require("core/waypoints")
    local Components = __require("ui/components")
    local Toast      = __require("ui/toast")

    local UIS     = Env.UIS
    local RUN     = Env.RUN
    local Players = Env.Players

    local Teleport = {}

    function Teleport.Mount(scroll)
        local function safePivot(destCFrame)
            local lp    = Players.LocalPlayer
            local lChar = lp and lp.Character
            if not lChar then return false end
            local lHRP  = lChar:FindFirstChild("HumanoidRootPart")
            if not lHRP then return false end

            task.spawn(function()
                pcall(function() lp:RequestStreamAroundAsync(destCFrame.Position, 5) end)
            end)

            local ok = pcall(function() lChar:PivotTo(destCFrame) end)
            if not ok then ok = pcall(function() lChar:SetPrimaryPartCFrame(destCFrame) end) end
            if not ok then pcall(function() lHRP.CFrame = destCFrame end) end
            return true
        end

        -- ── Player Teleport ──────────────────────────────────────────
        Components.Section(scroll, "Player Teleport")

        Components.Dropdown(scroll, "Teleport to Player", "Select a player to teleport directly to them.", function()
            local list = {}
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= Players.LocalPlayer then
                    table.insert(list, p.Name)
                end
            end
            table.sort(list)
            return list
        end, function(selectedName)
            task.spawn(function()
                local target = Players:FindFirstChild(selectedName)
                if not target then return end
                if not target.Character then
                    local t = tick()
                    repeat task.wait(0.1) until target.Character or tick() - t > 5
                end
                if not target.Character then
                    Toast.Notify("Teleport", "Could not find character for " .. selectedName, "warning", 2.5)
                    return
                end
                local dest = target.Character:GetPivot() * CFrame.new(0, 0, 3)
                if safePivot(dest) then
                    Toast.Notify("Teleport", "Teleported to " .. selectedName, "success", 2)
                end
            end)
        end)

        Components.Dropdown(scroll, "Teleport Behind Player", "Instantly warps 4 studs behind a player's back.", function()
            local list = {}
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= Players.LocalPlayer then
                    table.insert(list, p.Name)
                end
            end
            table.sort(list)
            return list
        end, function(selectedName)
            local target = Players:FindFirstChild(selectedName)
            if target and target.Character then
                local hrp = target.Character:FindFirstChild("HumanoidRootPart") or target.Character.PrimaryPart
                if hrp then
                    local dest = hrp.CFrame * CFrame.new(0, 0, 4)
                    if safePivot(dest) then
                        Toast.Notify("Teleport", "Warped behind " .. selectedName, "success", 2)
                    end
                end
            end
        end)

        -- ── Orbit Player ─────────────────────────────────────────────
        local orbitTarget  = nil
        local orbitConn    = nil
        local orbitRadius  = 10
        local orbitSpeed   = 4
        local orbitAngle   = 0

        local function stopOrbit()
            orbitTarget = nil
            if orbitConn then orbitConn:Disconnect(); orbitConn = nil end
        end

        Components.Dropdown(scroll, "Orbit Player", "Continuously orbits your character around a selected player.", function()
            local list = {}
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= Players.LocalPlayer then
                    table.insert(list, p.Name)
                end
            end
            table.sort(list)
            return list
        end, function(selectedName)
            local target = Players:FindFirstChild(selectedName)
            if not target then return end
            orbitTarget = target
            if orbitConn then orbitConn:Disconnect() end
            orbitConn = RUN.Heartbeat:Connect(function(dt)
                if not orbitTarget or not orbitTarget.Parent or Env.IsUnloaded() then
                    stopOrbit()
                    return
                end
                local tChar = orbitTarget.Character
                local tRoot = tChar and (tChar:FindFirstChild("HumanoidRootPart") or tChar.PrimaryPart)
                local lp    = Players.LocalPlayer
                local lChar = lp and lp.Character
                local lRoot = lChar and lChar:FindFirstChild("HumanoidRootPart")
                if tRoot and lRoot then
                    orbitAngle = orbitAngle + (dt or 0.016) * orbitSpeed
                    local offset = Vector3.new(math.cos(orbitAngle) * orbitRadius, 0, math.sin(orbitAngle) * orbitRadius)
                    local pos = tRoot.Position + offset
                    lRoot.CFrame = CFrame.lookAt(pos, tRoot.Position)
                end
            end)
            Toast.Notify("Orbit", "Orbiting " .. selectedName, "info", 2)
        end)

        Components.Slider(scroll, "Orbit Radius", "Distance from the orbited player in studs.", 4, 40, 10, function(v)
            orbitRadius = v
        end)

        Components.Slider(scroll, "Orbit Speed", "Angular velocity of the orbit.", 1, 15, 4, function(v)
            orbitSpeed = v
        end)

        Components.Button(scroll, "Stop Orbiting", "Stops orbiting the target player.", "Stop", function()
            stopOrbit()
            Toast.Notify("Orbit", "Stopped orbiting.", "info", 1.8)
        end)

        -- ── Saved Waypoints ──────────────────────────────────────────
        Components.Section(scroll, "Saved Waypoints")

        local _, getWpName, setWpName = Components.TextBox(
            scroll,
            "Waypoint Name",
            "Optional custom name when saving or renaming a waypoint (coordinates always stay).",
            "e.g. Base, Shop, Boss..."
        )

        local setTpDrop, setRenameDrop, setDeleteDrop

        Components.Button(scroll, "Save Current Waypoint", "Saves your current position with the custom name (or WP #) + coordinates.", "Save", function()
            local lp = Players.LocalPlayer
            local char = lp and lp.Character
            local hrp = char and (char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart)
            if not hrp then
                Toast.Notify("Waypoints", "Character root not found.", "warning", 2)
                return
            end
            local wp = Waypoints.Add(hrp.CFrame, getWpName())
            setWpName("")
            Toast.Notify("Waypoints", "Saved " .. wp.name, "success", 2.2)
        end)

        _, setTpDrop = Components.Dropdown(scroll, "Teleport to Waypoint", "Pick a saved waypoint to warp back to.", function()
            local list = {}
            for _, wp in ipairs(Waypoints.GetAll()) do
                table.insert(list, wp.name)
            end
            return list
        end, function(sel)
            local wp = Waypoints.FindByName(sel)
            if wp then
                safePivot(wp.cf)
                Toast.Notify("Waypoints", "Teleported to " .. sel, "success", 2)
            end
        end)

        _, setRenameDrop = Components.Dropdown(scroll, "Rename Waypoint", "Pick a waypoint to rename it to 'Waypoint Name' above (keeps coords).", function()
            local list = {}
            for _, wp in ipairs(Waypoints.GetAll()) do
                table.insert(list, wp.name)
            end
            return list
        end, function(sel)
            local wp = Waypoints.Rename(sel, getWpName())
            if wp then
                setWpName("")
                if setRenameDrop then setRenameDrop(nil) end
                if setTpDrop then setTpDrop(nil) end
                Toast.Notify("Waypoints", "Renamed to " .. wp.name, "success", 2.2)
            else
                if setRenameDrop then setRenameDrop(nil) end
                Toast.Notify("Waypoints", "Enter a name in 'Waypoint Name' first.", "warning", 2.2)
            end
        end)

        _, setDeleteDrop = Components.Dropdown(scroll, "Delete Waypoint", "Pick a saved waypoint to delete.", function()
            local list = {}
            for _, wp in ipairs(Waypoints.GetAll()) do
                table.insert(list, wp.name)
            end
            return list
        end, function(sel)
            local removed = Waypoints.Remove(sel)
            if setDeleteDrop then setDeleteDrop(nil) end
            if setTpDrop then setTpDrop(nil) end
            if removed then
                Toast.Notify("Waypoints", "Deleted " .. removed.name, "info", 2)
            end
        end)

        Components.Toggle(scroll, "Show Waypoints on Map", "Displays saved waypoints in the 3D world with first letter, coords, and distance.", function(on)
            Waypoints.SetMapVisible(on)
        end, { Default = true })

        Components.Button(scroll, "Clear Waypoints", "Deletes all saved waypoints from this session.", "Clear", function()
            Waypoints.Clear()
            if setTpDrop then setTpDrop(nil) end
            if setRenameDrop then setRenameDrop(nil) end
            if setDeleteDrop then setDeleteDrop(nil) end
            Toast.Notify("Waypoints", "Cleared all waypoints.", "info", 2)
        end)

        -- ── Tools & Server ───────────────────────────────────────────
        Components.Section(scroll, "Tools & Server")

        local tpTools = setmetatable({}, { __mode = "k" })
        Env.OnUnload(function()
            stopOrbit()
            for t in pairs(tpTools) do
                if t and t.Parent then pcall(function() t:Destroy() end) end
            end
        end)

        Components.Button(scroll, "Click-Teleport Tool", "Equip and click anywhere in the world to teleport.", "Give", function()
            local lp = Players.LocalPlayer
            if not lp then return end
            local bp = lp:FindFirstChildOfClass("Backpack")
            if not bp then return end

            local tool = Instance.new("Tool")
            tool.Name = "Teleport"
            tool.RequiresHandle = false
            tool.CanBeDropped = false

            local clickConn = nil
            local mouse = lp:GetMouse()

            tool.Equipped:Connect(function()
                if clickConn then clickConn:Disconnect() end
                clickConn = UIS.InputBegan:Connect(function(input, gpe)
                    if gpe then return end
                    if input.UserInputType == Enum.UserInputType.MouseButton1 then
                        local char = lp.Character
                        if not char then return end
                        local hrp = char:FindFirstChild("HumanoidRootPart")
                        if not hrp then return end

                        local targetPos = mouse.Hit.Position
                        local dest = CFrame.new(targetPos + Vector3.new(0, 3.5, 0))
                        safePivot(dest)
                    end
                end)
            end)

            tool.Unequipped:Connect(function()
                if clickConn then clickConn:Disconnect(); clickConn = nil end
            end)
            tool.AncestryChanged:Connect(function()
                if not tool:IsDescendantOf(game) and clickConn then
                    clickConn:Disconnect(); clickConn = nil
                end
            end)

            tpTools[tool] = true
            tool.Parent = bp
            Toast.Notify("Teleport", "Added Teleport tool to your Backpack.", "success", 2.5)
        end)

        Components.Button(scroll, "Rejoin Server", "Reconnects you to the current server instance.", "Rejoin", function()
            local lp = Players.LocalPlayer
            local ts = game:GetService("TeleportService")
            local ok, err = pcall(function()
                ts:TeleportToPlaceInstance(game.PlaceId, game.JobId, lp)
            end)
            if not ok then
                Toast.Notify("Teleport", "Rejoin failed: " .. tostring(err), "error", 3)
            end
        end, { Confirm = true })

        Components.Button(scroll, "Server Hop", "Finds and joins a different public server for this game.", "Hop", function()
            task.spawn(function()
                local ts = game:GetService("TeleportService")
                local hs = game:GetService("HttpService")
                local lp = Players.LocalPlayer
                local ok, res = pcall(function()
                    local url = string.format("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100", game.PlaceId)
                    return hs:JSONDecode(game:HttpGet(url))
                end)
                if ok and res and res.data then
                    for _, srv in ipairs(res.data) do
                        if srv.id ~= game.JobId and srv.playing < srv.maxPlayers then
                            Toast.Notify("Server Hop", "Joining new server...", "success", 2.5)
                            ts:TeleportToPlaceInstance(game.PlaceId, srv.id, lp)
                            return
                        end
                    end
                end
                Toast.Notify("Server Hop", "No available alternate server found (or HttpGet blocked).", "warning", 3)
            end)
        end, { Confirm = true })
    end

    return Teleport
end

__modules["features/visuals"] = function()
    -- Visuals & ESP: Highlights, Billboards, 2D Screen ESP (Boxes, Health, Tracers, Offscreen), Radar, and Custom Crosshair

    local Env        = __require("core/env")
    local Themes     = __require("ui/themes")
    local Primitives = __require("ui/primitives")
    local Components = __require("ui/components")
    local Radar      = __require("ui/radar")
    local Toast      = __require("ui/toast")

    local UIS     = Env.UIS
    local RUN     = Env.RUN
    local Players = Env.Players
    local SG      = Env.SG
    local C       = Themes.C
    local rnd     = Primitives.rnd
    local strk    = Primitives.strk

    local Visuals = {}

    local ESP_COLOR_PLAYER  = Color3.fromRGB(0, 145, 255)
    local ESP_COLOR_MONSTER = Color3.fromRGB(255, 55, 75)

    function Visuals.IsMonster(v)
        if not v:IsA("Model") then return false end
        if Players:GetPlayerFromCharacter(v) then return false end

        if v.Parent and v.Parent:IsA("Model") and Players:GetPlayerFromCharacter(v.Parent) then return false end
        if v.Parent and v.Parent:IsA("Accessory") then return false end

        local nameLower = string.lower(v.Name)
        if string.find(nameLower, "door") then return false end
        if nameLower == "model" then return false end

        local rootPart = v.PrimaryPart or v:FindFirstChild("HumanoidRootPart") or v:FindFirstChildWhichIsA("BasePart")
        local isAnchored = rootPart and rootPart.Anchored

        local hum = v:FindFirstChildOfClass("Humanoid")
        if hum then
            if hum.Health <= 0 then return false end
            if isAnchored then return false end
            return true
        end

        local horrorNames = { "monster", "killer", "zombie", "enemy", "bot", "piggy", "nextbot", "npc", "boss" }
        for _, hn in ipairs(horrorNames) do
            if string.find(nameLower, hn) then
                if isAnchored then return false end
                return true
            end
        end

        if isAnchored then return false end
        if v:FindFirstChildOfClass("AnimationController") then return true end

        local numParts = 0
        for _, c in ipairs(v:GetChildren()) do
            if c:IsA("BasePart") then numParts = numParts + 1 end
        end
        if numParts > 0 and numParts <= 3 then
            for _, desc in ipairs(v:GetDescendants()) do
                if desc:IsA("Decal") or desc:IsA("Texture") or (desc:IsA("BillboardGui") and desc:FindFirstChildWhichIsA("ImageLabel", true)) then
                    return true
                end
            end
        end

        return false
    end

    Radar.SetMonsterCheck(Visuals.IsMonster)

    function Visuals.Mount(scroll)
        -- ── Shared ESP Settings ──────────────────────────────────────
        local espTeamColors  = false
        local espRainbow     = false
        local espFillTrans   = 0.5
        local espOutTrans    = 0
        local espMaxDist     = 0 -- 0 = unlimited
        local extraESPOn     = false
        local activeESPInfos = {}
        local espInfoConn    = nil
        local rainbowHue     = 0

        local function getRoot(model)
            return model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
        end

        local function getModelColor(model, isMonster)
            if espRainbow then
                return Color3.fromHSV(rainbowHue, 0.85, 1)
            end
            if isMonster then
                return ESP_COLOR_MONSTER
            end
            if espTeamColors then
                local p = Players:GetPlayerFromCharacter(model)
                if p and p.Team and p.TeamColor then
                    return p.TeamColor.Color
                end
            end
            return ESP_COLOR_PLAYER
        end

        local function createESPInfo(model)
            local hrp = getRoot(model)
            if not hrp or hrp:FindFirstChild("BstlarESPInfo") then return end

            local bb = Instance.new("BillboardGui")
            bb.Name        = "BstlarESPInfo"
            bb.AlwaysOnTop = true
            bb.Size        = UDim2.new(0, 210, 0, 74)
            bb.StudsOffset = Vector3.new(0, 3.4, 0)
            bb.MaxDistance = 0
            bb.Parent      = hrp

            local bg = Instance.new("Frame", bb)
            bg.Name                   = "Bg"
            bg.Size                   = UDim2.new(1, 0, 1, 0)
            bg.BackgroundColor3       = Color3.fromRGB(12, 10, 20)
            bg.BackgroundTransparency = 0.2
            bg.BorderSizePixel        = 0
            local bgC = Instance.new("UICorner", bg)
            bgC.CornerRadius = UDim.new(0, 7)

            local strip = Instance.new("Frame", bg)
            strip.Name             = "Strip"
            strip.Size             = UDim2.new(0, 3, 0.72, 0)
            strip.Position         = UDim2.new(0, 0, 0.14, 0)
            strip.BackgroundColor3 = C.AccentBrt
            strip.BorderSizePixel  = 0
            local sC = Instance.new("UICorner", strip)
            sC.CornerRadius = UDim.new(0, 2)

            local function mkIL(name, yOff, fs, col, bold)
                local l = Instance.new("TextLabel", bg)
                l.Name                   = name
                l.Size                   = UDim2.new(1, -14, 0, fs + 3)
                l.Position               = UDim2.new(0, 10, 0, yOff)
                l.BackgroundTransparency = 1
                l.Text                   = ""
                l.TextColor3             = col
                l.TextSize               = fs
                l.Font                   = bold and Enum.Font.GothamBold or Enum.Font.Gotham
                l.TextXAlignment         = Enum.TextXAlignment.Left
                l.TextTruncate           = Enum.TextTruncate.AtEnd
                return l
            end
            mkIL("NameLbl", 4,  13, Color3.fromRGB(242, 239, 255), true)
            mkIL("PosLbl",  21, 11, Color3.fromRGB(165, 158, 190), false)
            mkIL("SpdLbl",  36, 11, Color3.fromRGB(165, 158, 190), false)

            local hpTrack = Instance.new("Frame", bg)
            hpTrack.Name             = "HPTrack"
            hpTrack.Size             = UDim2.new(1, -18, 0, 5)
            hpTrack.Position         = UDim2.new(0, 10, 0, 54)
            hpTrack.BackgroundColor3 = Color3.fromRGB(32, 28, 46)
            hpTrack.BorderSizePixel  = 0
            local hpTC = Instance.new("UICorner", hpTrack)
            hpTC.CornerRadius = UDim.new(0, 3)

            local hpFill = Instance.new("Frame", hpTrack)
            hpFill.Name             = "HPFill"
            hpFill.Size             = UDim2.new(1, 0, 1, 0)
            hpFill.BackgroundColor3 = Color3.fromRGB(52, 211, 153)
            hpFill.BorderSizePixel  = 0
            local hpFC = Instance.new("UICorner", hpFill)
            hpFC.CornerRadius = UDim.new(0, 3)

            local hpTxt = mkIL("HPLbl", 60, 9, Color3.fromRGB(190, 225, 205), true)
            hpTxt.Text = "HP --"

            activeESPInfos[model] = true
        end

        local function removeESPInfo(model)
            for _, desc in ipairs(model:GetDescendants()) do
                if desc:IsA("BillboardGui") and desc.Name == "BstlarESPInfo" then
                    desc:Destroy()
                end
            end
            activeESPInfos[model] = nil
        end

        local function updateESPInfo(model)
            if not model.Parent then
                activeESPInfos[model] = nil
                return
            end
            local hrp = getRoot(model)
            if not hrp then return end
            local bb = hrp:FindFirstChild("BstlarESPInfo")
            if not bb then return end
            local bg = bb:FindFirstChild("Bg")
            if not bg then return end

            local nl      = bg:FindFirstChild("NameLbl")
            local pl      = bg:FindFirstChild("PosLbl")
            local sl      = bg:FindFirstChild("SpdLbl")
            local hpTrack = bg:FindFirstChild("HPTrack")
            local hpFill  = hpTrack and hpTrack:FindFirstChild("HPFill")
            local hpLbl   = bg:FindFirstChild("HPLbl")

            local p = hrp.Position
            local dist = 0
            local lp = Players.LocalPlayer
            if lp and lp.Character then
                local lroot = lp.Character:FindFirstChild("HumanoidRootPart") or lp.Character.PrimaryPart
                if lroot then dist = (p - lroot.Position).Magnitude end
            end

            if espMaxDist > 0 and dist > espMaxDist then
                bb.Enabled = false
                return
            end
            bb.Enabled = true

            if nl then nl.Text = model.Name end
            if pl then pl.Text = string.format("Dist  %.0f studs", dist) end
            if sl then
                local spd = 0
                pcall(function() spd = hrp.AssemblyLinearVelocity.Magnitude end)
                if spd == 0 then pcall(function() spd = hrp.Velocity.Magnitude end) end
                sl.Text = string.format("Speed  %.1f st/s", spd)
            end
            local hum = model:FindFirstChildOfClass("Humanoid")
            if hum and hpFill and hpLbl then
                local maxH = math.max(hum.MaxHealth, 1)
                local ratio = math.clamp(hum.Health / maxH, 0, 1)
                hpFill.Size = UDim2.new(ratio, 0, 1, 0)
                hpFill.BackgroundColor3 = Color3.fromHSV(ratio * 0.33, 0.85, 0.95)
                hpLbl.Text = string.format("HP  %.0f / %.0f", hum.Health, maxH)
            end
        end

        local function createESP(model, color)
            local existing = model:FindFirstChild("BstlarESP")
            if existing then
                existing.FillColor           = color
                existing.OutlineColor        = color
                existing.FillTransparency    = espFillTrans
                existing.OutlineTransparency = espOutTrans
                if extraESPOn then createESPInfo(model) end
                return
            end
            local h = Instance.new("Highlight")
            h.Name                = "BstlarESP"
            h.FillColor           = color
            h.OutlineColor        = color
            h.FillTransparency    = espFillTrans
            h.OutlineTransparency = espOutTrans
            h.DepthMode           = Enum.HighlightDepthMode.AlwaysOnTop
            h.Enabled             = true
            h.Parent              = model

            if extraESPOn then createESPInfo(model) end
        end

        local function removeESP(model)
            local h = model:FindFirstChild("BstlarESP")
            if h then h:Destroy() end
            removeESPInfo(model)
        end

        -- ── Entity Highlight ESP ─────────────────────────────────────
        Components.Section(scroll, "Highlight ESP")

        local playerESPOn     = false
        local pespConns       = {}
        local pespAddedConn   = nil
        local pespRemovedConn = nil
        local pespStreamConn  = nil
        local pespSweepConn   = nil

        local function pespApply(char)
            if not playerESPOn then return end
            if not char:FindFirstChild("HumanoidRootPart") then
                char:WaitForChild("HumanoidRootPart", 10)
            end
            if playerESPOn and char.Parent then
                createESP(char, getModelColor(char, false))
            end
        end

        local function pespTrackPlayer(p)
            if p == Players.LocalPlayer or pespConns[p] then return end
            if p.Character then task.spawn(pespApply, p.Character) end
            pespConns[p] = p.CharacterAdded:Connect(function(char)
                task.spawn(pespApply, char)
            end)
        end

        local function pespUntrackPlayer(p)
            local conn = pespConns[p]
            if conn then conn:Disconnect(); pespConns[p] = nil end
            if p.Character then removeESP(p.Character) end
        end

        Components.Toggle(scroll, "Player ESP", "Highlights other players through walls.", function(on)
            playerESPOn = on
            if on then
                for _, p in ipairs(Players:GetPlayers()) do pespTrackPlayer(p) end
                pespAddedConn   = Players.PlayerAdded:Connect(pespTrackPlayer)
                pespRemovedConn = Players.PlayerRemoving:Connect(pespUntrackPlayer)
                pespStreamConn  = workspace.DescendantAdded:Connect(function(desc)
                    if not playerESPOn then return end
                    if desc:IsA("Model") then
                        local p = Players:GetPlayerFromCharacter(desc)
                        if p and p ~= Players.LocalPlayer then
                            task.spawn(pespApply, desc)
                        end
                    end
                end)
                local pespNextSweep = tick() + 1.5
                pespSweepConn = RUN.Heartbeat:Connect(function()
                    if tick() < pespNextSweep then return end
                    pespNextSweep = tick() + 1.5
                    for _, p in ipairs(Players:GetPlayers()) do
                        if p ~= Players.LocalPlayer and p.Character then
                            createESP(p.Character, getModelColor(p.Character, false))
                        end
                    end
                end)
            else
                if pespAddedConn   then pespAddedConn:Disconnect();   pespAddedConn   = nil end
                if pespRemovedConn then pespRemovedConn:Disconnect(); pespRemovedConn = nil end
                if pespStreamConn  then pespStreamConn:Disconnect();  pespStreamConn  = nil end
                if pespSweepConn   then pespSweepConn:Disconnect();   pespSweepConn   = nil end
                for p, _ in pairs(pespConns) do pespUntrackPlayer(p) end
                pespConns = {}
            end
        end)

        local monsterESPOn  = false
        local mespDescConn  = nil
        local mespSweepConn = nil

        Components.Toggle(scroll, "Monster ESP", "Highlights non-player Humanoids and monsters in red.", function(on)
            monsterESPOn = on
            if on then
                for _, v in ipairs(workspace:GetDescendants()) do
                    if Visuals.IsMonster(v) then createESP(v, getModelColor(v, true)) end
                end
                mespDescConn = workspace.DescendantAdded:Connect(function(desc)
                    if desc:IsA("Model") then
                        task.wait(0.1)
                        if monsterESPOn and Visuals.IsMonster(desc) then
                            createESP(desc, getModelColor(desc, true))
                        end
                    elseif desc:IsA("Humanoid") or desc:IsA("AnimationController") or desc:IsA("Decal") or desc:IsA("Texture") or desc:IsA("BillboardGui") then
                        local model = desc:FindFirstAncestorOfClass("Model")
                        if model then
                            task.wait(0.1)
                            if monsterESPOn and Visuals.IsMonster(model) then
                                createESP(model, getModelColor(model, true))
                            end
                        end
                    end
                end)
                local mespNextSweep = tick() + 2.5
                mespSweepConn = RUN.Heartbeat:Connect(function()
                    if tick() < mespNextSweep then return end
                    mespNextSweep = tick() + 2.5
                    for _, v in ipairs(workspace:GetDescendants()) do
                        if v:IsA("Model") and not Players:GetPlayerFromCharacter(v) then
                            if Visuals.IsMonster(v) then
                                createESP(v, getModelColor(v, true))
                            else
                                removeESP(v)
                            end
                        end
                    end
                end)
            else
                if mespDescConn  then mespDescConn:Disconnect();  mespDescConn  = nil end
                if mespSweepConn then mespSweepConn:Disconnect(); mespSweepConn = nil end
                for _, v in ipairs(workspace:GetDescendants()) do
                    if v:IsA("Model") and not Players:GetPlayerFromCharacter(v) then
                        removeESP(v)
                    end
                end
            end
        end)

        Components.Toggle(scroll, "Extra ESP Info", "Shows entity name, distance, speed, and HP bar billboards.", function(on)
            extraESPOn = on
            if on then
                for _, p in ipairs(Players:GetPlayers()) do
                    if p ~= Players.LocalPlayer and p.Character and p.Character:FindFirstChild("BstlarESP") then
                        createESPInfo(p.Character)
                    end
                end
                for _, v in ipairs(workspace:GetDescendants()) do
                    if v:IsA("Model") and not Players:GetPlayerFromCharacter(v) and v:FindFirstChild("BstlarESP") then
                        createESPInfo(v)
                    end
                end
                local espInfoNext = tick()
                espInfoConn = RUN.Heartbeat:Connect(function()
                    if tick() - espInfoNext < 0.1 then return end
                    espInfoNext = tick()
                    for model in pairs(activeESPInfos) do
                        updateESPInfo(model)
                    end
                end)
            else
                if espInfoConn then espInfoConn:Disconnect(); espInfoConn = nil end
                for _, p in ipairs(Players:GetPlayers()) do
                    if p.Character then removeESPInfo(p.Character) end
                end
                for _, v in ipairs(workspace:GetDescendants()) do
                    if v:IsA("Model") then removeESPInfo(v) end
                end
            end
        end)

        Components.Toggle(scroll, "Team Color ESP", "Colors player highlights, boxes, and tracers by team.", function(on)
            espTeamColors = on
        end)

        local rainbowConn = nil
        Components.Toggle(scroll, "Rainbow Highlights", "Smoothly cycles all ESP highlight colors.", function(on)
            espRainbow = on
            if on then
                if rainbowConn then rainbowConn:Disconnect() end
                rainbowConn = RUN.RenderStepped:Connect(function(dt)
                    rainbowHue = (rainbowHue + (dt or 0.016) * 0.25) % 1
                    local col = Color3.fromHSV(rainbowHue, 0.85, 1)
                    if playerESPOn then
                        for _, p in ipairs(Players:GetPlayers()) do
                            if p ~= Players.LocalPlayer and p.Character then
                                local h = p.Character:FindFirstChild("BstlarESP")
                                if h then h.FillColor = col; h.OutlineColor = col end
                            end
                        end
                    end
                    if monsterESPOn then
                        for _, v in ipairs(workspace:GetDescendants()) do
                            if v:IsA("Model") and not Players:GetPlayerFromCharacter(v) then
                                local h = v:FindFirstChild("BstlarESP")
                                if h then h.FillColor = col; h.OutlineColor = col end
                            end
                        end
                    end
                end)
            else
                if rainbowConn then rainbowConn:Disconnect(); rainbowConn = nil end
            end
        end)

        Components.Slider(scroll, "Highlight Fill Alpha", "Transparency of ESP highlight fill (0 = opaque, 100 = hollow).", 0, 100, 50, function(v)
            espFillTrans = v / 100
            for _, p in ipairs(Players:GetPlayers()) do
                if p.Character then
                    local h = p.Character:FindFirstChild("BstlarESP")
                    if h then h.FillTransparency = espFillTrans end
                end
            end
        end)

        Components.Slider(scroll, "Highlight Outline Alpha", "Transparency of ESP highlight border.", 0, 100, 0, function(v)
            espOutTrans = v / 100
            for _, p in ipairs(Players:GetPlayers()) do
                if p.Character then
                    local h = p.Character:FindFirstChild("BstlarESP")
                    if h then h.OutlineTransparency = espOutTrans end
                end
            end
        end)

        Components.Slider(scroll, "ESP Max Distance", "Limit ESP rendering distance in studs (0 = Unlimited).", 0, 2000, 0, 50, function(v)
            espMaxDist = v
        end)

        -- ── 2D Screen-Space & 3D Overlay ESP ─────────────────────────
        Components.Section(scroll, "2D Overlay ESP")

        local box2DOn        = false
        local boxStyle       = "Corner Box" -- Full Box, Corner Box
        local boxFillOn      = false
        local box3DOn        = false
        local box3DStyle     = "Full 3D" -- Full 3D, 3D Corners
        local box3DFit       = "Dynamic (Model)" -- Dynamic (Model), Static (Root)
        local box3DOutlineOn = true
        local box3DThick     = 1.5
        local box3DTrans     = 0
        local healthBarOn    = false
        local nameTag2DOn    = false
        local toolTag2DOn    = false
        local tracersOn      = false
        local headDotOn      = false
        local offscreenOn    = false
        local esp2dPlrs      = true
        local esp2dMobs      = false
        local esp2dTeamCheck = false
        local tracerOrigin   = "Bottom" -- Bottom, Center, Mouse

        local Overlay2D = Instance.new("Frame")
        Overlay2D.Name = "Bstlar2DESP"
        Overlay2D.Size = UDim2.new(1, 0, 1, 0)
        Overlay2D.BackgroundTransparency = 1
        Overlay2D.ZIndex = 35
        Overlay2D.Parent = SG

        local pool2D = {}
        local esp2DConn = nil
        local mob2DCache = {}
        local nextMob2DScan = 0

        local function get2DSlot(idx)
            local slot = pool2D[idx]
            if slot then return slot end

            local box = Instance.new("Frame")
            box.Name = "Box_" .. idx
            box.BackgroundColor3 = ESP_COLOR_PLAYER
            box.BackgroundTransparency = 1
            box.BorderSizePixel = 0
            box.Visible = false
            box.ZIndex = 36
            box.Parent = Overlay2D
            local boxStrk = Instance.new("UIStroke", box)
            boxStrk.Thickness = 1.4
            boxStrk.Color = ESP_COLOR_PLAYER

            local corners = {}
            for c = 1, 8 do
                local seg = Instance.new("Frame")
                seg.Name = "Corner_" .. idx .. "_" .. c
                seg.BorderSizePixel = 0
                seg.BackgroundColor3 = ESP_COLOR_PLAYER
                seg.Visible = false
                seg.ZIndex = 37
                seg.Parent = Overlay2D
                corners[c] = seg
            end

            local hpBg = Instance.new("Frame")
            hpBg.Name = "HPBg_" .. idx
            hpBg.BackgroundColor3 = Color3.fromRGB(16, 16, 24)
            hpBg.BorderSizePixel = 0
            hpBg.Visible = false
            hpBg.ZIndex = 36
            hpBg.Parent = Overlay2D

            local hpFill = Instance.new("Frame")
            hpFill.Name = "HPFill"
            hpFill.AnchorPoint = Vector2.new(0, 1)
            hpFill.Position = UDim2.new(0, 0, 1, 0)
            hpFill.Size = UDim2.new(1, 0, 1, 0)
            hpFill.BackgroundColor3 = Color3.fromRGB(52, 211, 153)
            hpFill.BorderSizePixel = 0
            hpFill.ZIndex = 37
            hpFill.Parent = hpBg

            local nameTag = Instance.new("TextLabel")
            nameTag.Name = "Name2D_" .. idx
            nameTag.BackgroundTransparency = 1
            nameTag.Size = UDim2.new(0, 180, 0, 14)
            nameTag.Text = ""
            nameTag.TextSize = 11
            nameTag.Font = Enum.Font.GothamBold
            nameTag.TextColor3 = Color3.fromRGB(245, 245, 255)
            nameTag.TextStrokeTransparency = 0.25
            nameTag.TextXAlignment = Enum.TextXAlignment.Center
            nameTag.Visible = false
            nameTag.ZIndex = 38
            nameTag.Parent = Overlay2D

            local toolTag = Instance.new("TextLabel")
            toolTag.Name = "Tool2D_" .. idx
            toolTag.BackgroundTransparency = 1
            toolTag.Size = UDim2.new(0, 180, 0, 12)
            toolTag.Text = ""
            toolTag.TextSize = 10
            toolTag.Font = Enum.Font.GothamMedium
            toolTag.TextColor3 = Color3.fromRGB(190, 210, 255)
            toolTag.TextStrokeTransparency = 0.25
            toolTag.TextXAlignment = Enum.TextXAlignment.Center
            toolTag.Visible = false
            toolTag.ZIndex = 38
            toolTag.Parent = Overlay2D

            local tracer = Instance.new("Frame")
            tracer.Name = "Tracer_" .. idx
            tracer.AnchorPoint = Vector2.new(0.5, 0.5)
            tracer.BorderSizePixel = 0
            tracer.BackgroundTransparency = 0.25
            tracer.Visible = false
            tracer.ZIndex = 35
            tracer.Parent = Overlay2D

            local headDot = Instance.new("Frame")
            headDot.Name = "HeadDot_" .. idx
            headDot.AnchorPoint = Vector2.new(0.5, 0.5)
            headDot.Size = UDim2.new(0, 6, 0, 6)
            headDot.BorderSizePixel = 0
            headDot.Visible = false
            headDot.ZIndex = 37
            headDot.Parent = Overlay2D
            rnd(headDot, 4)
            local hdStrk = Instance.new("UIStroke", headDot)
            hdStrk.Thickness = 1
            hdStrk.Color = Color3.fromRGB(10, 10, 18)

            local arrow = Instance.new("TextLabel")
            arrow.Name = "Arrow_" .. idx
            arrow.AnchorPoint = Vector2.new(0.5, 0.5)
            arrow.Size = UDim2.new(0, 22, 0, 22)
            arrow.BackgroundColor3 = Color3.fromRGB(16, 14, 24)
            arrow.BackgroundTransparency = 0.25
            arrow.Text = "^"
            arrow.TextSize = 14
            arrow.Font = Enum.Font.GothamBlack
            arrow.Visible = false
            arrow.ZIndex = 38
            arrow.Parent = Overlay2D
            rnd(arrow, 11)
            local arrStrk = Instance.new("UIStroke", arrow)
            arrStrk.Thickness = 1.4
            arrStrk.Color = ESP_COLOR_PLAYER

            slot = {
                box     = box,
                boxStrk = boxStrk,
                corners = corners,
                hpBg    = hpBg,
                hpFill  = hpFill,
                nameTag = nameTag,
                toolTag = toolTag,
                tracer  = tracer,
                headDot = headDot,
                arrow   = arrow,
                arrStrk = arrStrk,
            }
            pool2D[idx] = slot
            return slot
        end

        local function hide3DLines(slot)
            if not slot.lines3D then return end
            for _, l in ipairs(slot.lines3D) do
                l.Visible = false
            end
        end

        local function ensure3DLines(slot, idx)
            if slot.lines3D then return slot.lines3D, slot.strokes3D end
            local lines = {}
            local strokes = {}
            for e = 1, 24 do
                local line = Instance.new("Frame")
                line.Name = "Box3D_" .. idx .. "_" .. e
                line.AnchorPoint = Vector2.new(0.5, 0.5)
                line.BorderSizePixel = 0
                line.BackgroundColor3 = ESP_COLOR_PLAYER
                line.BackgroundTransparency = box3DTrans
                line.Visible = false
                line.ZIndex = 36
                line.Parent = Overlay2D

                local ls = Instance.new("UIStroke")
                ls.Thickness = 0.9
                ls.Color = Color3.fromRGB(0, 0, 0)
                ls.Transparency = box3DOutlineOn and 0.35 or 1
                ls.Parent = line

                lines[e] = line
                strokes[e] = ls
            end
            slot.lines3D = lines
            slot.strokes3D = strokes
            return lines, strokes
        end

        local function hide2DSlot(slot)
            slot.box.Visible     = false
            for _, c in ipairs(slot.corners) do c.Visible = false end
            hide3DLines(slot)
            slot.hpBg.Visible    = false
            slot.nameTag.Visible = false
            slot.toolTag.Visible = false
            slot.tracer.Visible  = false
            slot.headDot.Visible = false
            slot.arrow.Visible   = false
        end

        local BOX3D_EDGES = {
            { 1, 2 }, { 2, 3 }, { 3, 4 }, { 4, 1 },
            { 5, 6 }, { 6, 7 }, { 7, 8 }, { 8, 5 },
            { 1, 5 }, { 2, 6 }, { 3, 7 }, { 4, 8 },
        }
        local NEAR_CLIP_Z = -0.1
        local camCornersBuf = {}

        local function clip2DSegment(x1, y1, x2, y2, minX, minY, maxX, maxY)
            local dx = x2 - x1
            local dy = y2 - y1
            local t0, t1 = 0, 1

            local function clipEdge(p, q)
                if p == 0 then return q >= 0 end
                local r = q / p
                if p < 0 then
                    if r > t1 then return false end
                    if r > t0 then t0 = r end
                else
                    if r < t0 then return false end
                    if r < t1 then t1 = r end
                end
                return true
            end

            if not clipEdge(-dx, x1 - minX) then return nil end
            if not clipEdge( dx, maxX - x1) then return nil end
            if not clipEdge(-dy, y1 - minY) then return nil end
            if not clipEdge( dy, maxY - y1) then return nil end

            return x1 + t0 * dx, y1 + t0 * dy, x1 + t1 * dx, y1 + t1 * dy
        end

        local function draw3DSegment(cam, camCF, vp, aCam, bCam, line, stroke, col, outlineTrans)
            local az, bz = aCam.Z, bCam.Z
            if az > NEAR_CLIP_Z and bz > NEAR_CLIP_Z then
                line.Visible = false
                return
            end
            if az > NEAR_CLIP_Z then
                local t = (NEAR_CLIP_Z - az) / (bz - az)
                aCam = aCam + (bCam - aCam) * t
            elseif bz > NEAR_CLIP_Z then
                local t = (NEAR_CLIP_Z - bz) / (az - bz)
                bCam = bCam + (aCam - bCam) * t
            end

            local p1 = cam:WorldToViewportPoint(camCF:PointToWorldSpace(aCam))
            local p2 = cam:WorldToViewportPoint(camCF:PointToWorldSpace(bCam))

            local cx1, cy1, cx2, cy2 = clip2DSegment(p1.X, p1.Y, p2.X, p2.Y, -12, -12, vp.X + 12, vp.Y + 12)
            if not cx1 then
                line.Visible = false
                return
            end

            local dx = cx2 - cx1
            local dy = cy2 - cy1
            local len = math.sqrt(dx * dx + dy * dy)
            if len < 0.5 then
                line.Visible = false
                return
            end

            line.Visible = true
            line.Size = UDim2.new(0, len + box3DThick * 0.35, 0, box3DThick)
            line.Position = UDim2.new(0, (cx1 + cx2) * 0.5, 0, (cy1 + cy2) * 0.5)
            line.Rotation = math.deg(math.atan2(dy, dx))
            line.BackgroundColor3 = col
            line.BackgroundTransparency = box3DTrans
            stroke.Transparency = outlineTrans
        end

        local function get3DBoxTransform(model, hrp, hum, head, isMonster)
            if box3DFit == "Static (Root)" and not isMonster then
                local pos = hrp.Position
                local look = hrp.CFrame.LookVector
                local flatLook = Vector3.new(look.X, 0, look.Z)
                local topOffset = head and (head.Position.Y + head.Size.Y * 0.5 - pos.Y + 0.15) or 2.6
                local botOffset = (hum and hum.HipHeight > 0) and -(hrp.Size.Y * 0.5 + hum.HipHeight) or -3.0
                local centerY = (topOffset + botOffset) * 0.5
                local height = math.max(topOffset - botOffset, 2.5)
                local centerPos = pos + Vector3.new(0, centerY, 0)
                local cf
                if flatLook.Magnitude > 1e-3 then
                    cf = CFrame.lookAt(centerPos, centerPos + flatLook.Unit)
                else
                    cf = CFrame.new(centerPos) * hrp.CFrame.Rotation
                end
                return cf, Vector3.new(3.8, height, 2.2)
            end
            local ok, cf, size = pcall(function()
                return model:GetBoundingBox()
            end)
            if ok and cf and size then
                return cf, size
            end
            return hrp.CFrame, Vector3.new(4, 5.5, 2.5)
        end

        local function render3DBox(cam, camCF, vp, model, hrp, hum, head, isMonster, slot, slotIdx, col)
            local lines, strokes = ensure3DLines(slot, slotIdx)
            local cf, size = get3DBoxTransform(model, hrp, hum, head, isMonster)
            local hx, hy, hz = size.X * 0.5, size.Y * 0.5, size.Z * 0.5
            local relCF = camCF:ToObjectSpace(cf)

            camCornersBuf[1] = relCF * Vector3.new(-hx, -hy, -hz)
            camCornersBuf[2] = relCF * Vector3.new( hx, -hy, -hz)
            camCornersBuf[3] = relCF * Vector3.new( hx, -hy,  hz)
            camCornersBuf[4] = relCF * Vector3.new(-hx, -hy,  hz)
            camCornersBuf[5] = relCF * Vector3.new(-hx,  hy, -hz)
            camCornersBuf[6] = relCF * Vector3.new( hx,  hy, -hz)
            camCornersBuf[7] = relCF * Vector3.new( hx,  hy,  hz)
            camCornersBuf[8] = relCF * Vector3.new(-hx,  hy,  hz)

            local anyInFront = false
            for i = 1, 8 do
                if camCornersBuf[i].Z <= NEAR_CLIP_Z then
                    anyInFront = true
                    break
                end
            end
            if not anyInFront then
                hide3DLines(slot)
                return
            end

            local outlineTrans = box3DOutlineOn and math.clamp(0.35 + box3DTrans * 0.65, 0, 1) or 1
            if box3DStyle == "3D Corners" then
                local k = 0.25
                local segIdx = 0
                for i = 1, 12 do
                    local e = BOX3D_EDGES[i]
                    local a = camCornersBuf[e[1]]
                    local b = camCornersBuf[e[2]]
                    segIdx = segIdx + 1
                    draw3DSegment(cam, camCF, vp, a, a:Lerp(b, k), lines[segIdx], strokes[segIdx], col, outlineTrans)
                    segIdx = segIdx + 1
                    draw3DSegment(cam, camCF, vp, b, b:Lerp(a, k), lines[segIdx], strokes[segIdx], col, outlineTrans)
                end
            else
                for i = 1, 12 do
                    local e = BOX3D_EDGES[i]
                    draw3DSegment(cam, camCF, vp, camCornersBuf[e[1]], camCornersBuf[e[2]], lines[i], strokes[i], col, outlineTrans)
                end
                for i = 13, 24 do
                    lines[i].Visible = false
                end
            end
        end

        local function update2DESP()
            if Env.IsUnloaded() then return end
            local any2D = box2DOn or box3DOn or healthBarOn or tracersOn or headDotOn or offscreenOn or nameTag2DOn or toolTag2DOn
            if not any2D then
                for _, s in ipairs(pool2D) do hide2DSlot(s) end
                return
            end

            local cam = workspace.CurrentCamera
            if not cam then return end
            local camCF = cam.CFrame
            local vp = cam.ViewportSize
            local lp = Players.LocalPlayer
            local lChar = lp and lp.Character
            local lRoot = lChar and (lChar:FindFirstChild("HumanoidRootPart") or lChar.PrimaryPart)

            local originPt
            if tracerOrigin == "Center" then
                originPt = Vector2.new(vp.X * 0.5, vp.Y * 0.5)
            elseif tracerOrigin == "Mouse" then
                originPt = UIS:GetMouseLocation()
            else
                originPt = Vector2.new(vp.X * 0.5, vp.Y - 12)
            end

            local targets = {}
            if esp2dPlrs then
                for _, p in ipairs(Players:GetPlayers()) do
                    if p ~= lp and p.Character then
                        if not (esp2dTeamCheck and lp and lp.Team and p.Team and lp.Team == p.Team) then
                            table.insert(targets, { model = p.Character, isMonster = false, plr = p })
                        end
                    end
                end
            end
            if esp2dMobs then
                local now = tick()
                if now >= nextMob2DScan then
                    nextMob2DScan = now + 1.5
                    table.clear(mob2DCache)
                    for _, v in ipairs(workspace:GetDescendants()) do
                        if v:IsA("Model") and not Players:GetPlayerFromCharacter(v) and Visuals.IsMonster(v) then
                            table.insert(mob2DCache, v)
                        end
                    end
                end
                for _, m in ipairs(mob2DCache) do
                    if m and m.Parent then
                        table.insert(targets, { model = m, isMonster = true })
                    end
                end
            end

            local used = 0
            for _, entry in ipairs(targets) do
                local model = entry.model
                local hum = model:FindFirstChildOfClass("Humanoid")
                if hum and hum.Health <= 0 then continue end
                local hrp = getRoot(model)
                if not hrp then continue end

                local dist = lRoot and (hrp.Position - lRoot.Position).Magnitude or (hrp.Position - cam.CFrame.Position).Magnitude
                if espMaxDist > 0 and dist > espMaxDist then continue end

                local col = getModelColor(model, entry.isMonster)
                local head = model:FindFirstChild("Head")
                local topPos = (head and head.Position or hrp.Position) + Vector3.new(0, 1.4, 0)
                local botPos = hrp.Position - Vector3.new(0, 3.0, 0)

                local rootScr, onScr = cam:WorldToViewportPoint(hrp.Position)
                local topScr = cam:WorldToViewportPoint(topPos)
                local botScr = cam:WorldToViewportPoint(botPos)

                used = used + 1
                local slot = get2DSlot(used)

                local inBounds = onScr and rootScr.X >= 0 and rootScr.X <= vp.X and rootScr.Y >= 0 and rootScr.Y <= vp.Y
                if inBounds then
                    slot.arrow.Visible = false
                    local boxH = math.clamp(math.abs(botScr.Y - topScr.Y), 16, vp.Y * 0.9)
                    local boxW = math.clamp(boxH * 0.58, 10, vp.X * 0.6)
                    local bx = rootScr.X - boxW * 0.5
                    local by = topScr.Y

                    if box2DOn then
                        if boxStyle == "Corner Box" then
                            slot.box.Visible = boxFillOn
                            slot.box.Position = UDim2.new(0, bx, 0, by)
                            slot.box.Size = UDim2.new(0, boxW, 0, boxH)
                            slot.box.BackgroundColor3 = col
                            slot.box.BackgroundTransparency = boxFillOn and 0.86 or 1
                            slot.boxStrk.Transparency = 1

                            local cLenW = math.max(4, math.floor(boxW * 0.28))
                            local cLenH = math.max(4, math.floor(boxH * 0.22))
                            local t = 1.6
                            local cs = slot.corners
                            -- Top-left
                            cs[1].Size = UDim2.new(0, cLenW, 0, t); cs[1].Position = UDim2.new(0, bx, 0, by)
                            cs[2].Size = UDim2.new(0, t, 0, cLenH); cs[2].Position = UDim2.new(0, bx, 0, by)
                            -- Top-right
                            cs[3].Size = UDim2.new(0, cLenW, 0, t); cs[3].Position = UDim2.new(0, bx + boxW - cLenW, 0, by)
                            cs[4].Size = UDim2.new(0, t, 0, cLenH); cs[4].Position = UDim2.new(0, bx + boxW - t, 0, by)
                            -- Bottom-left
                            cs[5].Size = UDim2.new(0, cLenW, 0, t); cs[5].Position = UDim2.new(0, bx, 0, by + boxH - t)
                            cs[6].Size = UDim2.new(0, t, 0, cLenH); cs[6].Position = UDim2.new(0, bx, 0, by + boxH - cLenH)
                            -- Bottom-right
                            cs[7].Size = UDim2.new(0, cLenW, 0, t); cs[7].Position = UDim2.new(0, bx + boxW - cLenW, 0, by + boxH - t)
                            cs[8].Size = UDim2.new(0, t, 0, cLenH); cs[8].Position = UDim2.new(0, bx + boxW - t, 0, by + boxH - cLenH)
                            for _, c in ipairs(cs) do
                                c.BackgroundColor3 = col
                                c.Visible = true
                            end
                        else
                            for _, c in ipairs(slot.corners) do c.Visible = false end
                            slot.box.Visible = true
                            slot.box.Position = UDim2.new(0, bx, 0, by)
                            slot.box.Size = UDim2.new(0, boxW, 0, boxH)
                            slot.box.BackgroundColor3 = col
                            slot.box.BackgroundTransparency = boxFillOn and 0.86 or 1
                            slot.boxStrk.Transparency = 0
                            slot.boxStrk.Color = col
                        end
                    else
                        slot.box.Visible = false
                        for _, c in ipairs(slot.corners) do c.Visible = false end
                    end

                    if healthBarOn and hum then
                        local maxH = math.max(hum.MaxHealth, 1)
                        local ratio = math.clamp(hum.Health / maxH, 0, 1)
                        slot.hpBg.Visible = true
                        slot.hpBg.Position = UDim2.new(0, bx - 6, 0, by)
                        slot.hpBg.Size = UDim2.new(0, 3, 0, boxH)
                        slot.hpFill.Size = UDim2.new(1, 0, ratio, 0)
                        slot.hpFill.BackgroundColor3 = Color3.fromHSV(ratio * 0.33, 0.85, 0.95)
                    else
                        slot.hpBg.Visible = false
                    end

                    if nameTag2DOn then
                        local disp = entry.plr and entry.plr.DisplayName or model.Name
                        slot.nameTag.Visible = true
                        slot.nameTag.Text = string.format("%s [%.0fst]", disp, dist)
                        slot.nameTag.Position = UDim2.new(0, rootScr.X - 90, 0, by - 16)
                        slot.nameTag.TextColor3 = col
                    else
                        slot.nameTag.Visible = false
                    end

                    if toolTag2DOn then
                        local held = model:FindFirstChildOfClass("Tool")
                        if held then
                            slot.toolTag.Visible = true
                            slot.toolTag.Text = "[" .. held.Name .. "]"
                            slot.toolTag.Position = UDim2.new(0, rootScr.X - 90, 0, by + boxH + 2)
                        else
                            slot.toolTag.Visible = false
                        end
                    else
                        slot.toolTag.Visible = false
                    end

                    if tracersOn then
                        local targetPt = Vector2.new(rootScr.X, botScr.Y)
                        local delta = targetPt - originPt
                        local len = delta.Magnitude
                        local mid = (originPt + targetPt) * 0.5
                        slot.tracer.Visible = true
                        slot.tracer.Size = UDim2.new(0, len, 0, 1.5)
                        slot.tracer.Position = UDim2.new(0, mid.X, 0, mid.Y)
                        slot.tracer.Rotation = math.deg(math.atan2(delta.Y, delta.X))
                        slot.tracer.BackgroundColor3 = col
                    else
                        slot.tracer.Visible = false
                    end

                    if headDotOn and head then
                        local hScr, hOn = cam:WorldToViewportPoint(head.Position)
                        if hOn then
                            slot.headDot.Visible = true
                            slot.headDot.Position = UDim2.new(0, hScr.X, 0, hScr.Y)
                            slot.headDot.BackgroundColor3 = col
                        else
                            slot.headDot.Visible = false
                        end
                    else
                        slot.headDot.Visible = false
                    end
                else
                    slot.box.Visible     = false
                    for _, c in ipairs(slot.corners) do c.Visible = false end
                    slot.hpBg.Visible    = false
                    slot.nameTag.Visible = false
                    slot.toolTag.Visible = false
                    slot.tracer.Visible  = false
                    slot.headDot.Visible = false

                    if offscreenOn then
                        local rel = cam.CFrame:PointToObjectSpace(hrp.Position)
                        local angle = math.atan2(rel.X, -rel.Z)
                        local radiusX = vp.X * 0.42
                        local radiusY = vp.Y * 0.40
                        local ax = vp.X * 0.5 + math.sin(angle) * radiusX
                        local ay = vp.Y * 0.5 - math.cos(angle) * radiusY
                        slot.arrow.Visible = true
                        slot.arrow.Position = UDim2.new(0, ax, 0, ay)
                        slot.arrow.Rotation = math.deg(angle)
                        slot.arrow.TextColor3 = col
                        slot.arrStrk.Color = col
                    else
                        slot.arrow.Visible = false
                    end
                end

                if box3DOn then
                    render3DBox(cam, camCF, vp, model, hrp, hum, head, entry.isMonster, slot, used, col)
                else
                    hide3DLines(slot)
                end
            end

            for i = used + 1, #pool2D do
                hide2DSlot(pool2D[i])
            end
        end

        local function sync2DLoop()
            local any2D = box2DOn or box3DOn or healthBarOn or tracersOn or headDotOn or offscreenOn or nameTag2DOn or toolTag2DOn
            if any2D then
                if not esp2DConn then
                    esp2DConn = RUN.RenderStepped:Connect(update2DESP)
                end
            else
                if esp2DConn then
                    esp2DConn:Disconnect()
                    esp2DConn = nil
                end
                for _, s in ipairs(pool2D) do hide2DSlot(s) end
            end
        end

        Components.Toggle(scroll, "2D Bounding Boxes", "Draws clean 2D boxes around visible entities.", function(on)
            box2DOn = on; sync2DLoop()
        end)
        Components.Dropdown(scroll, "2D Box Style", "Switch between classic Corner brackets or Full outline box.", function()
            return { "Corner Box", "Full Box" }
        end, function(sel)
            boxStyle = sel
        end, { Default = "Corner Box" })
        Components.Toggle(scroll, "2D Box Fill", "Adds a subtle translucent tint inside 2D boxes.", function(on)
            boxFillOn = on
        end)
        Components.Toggle(scroll, "2D Name & Distance", "Draws entity name and distance tag above 2D boxes.", function(on)
            nameTag2DOn = on; sync2DLoop()
        end)
        Components.Toggle(scroll, "2D Held Tool", "Displays the target's currently equipped tool beneath 2D boxes.", function(on)
            toolTag2DOn = on; sync2DLoop()
        end)
        Components.Toggle(scroll, "2D Health Bars", "Draws live vertical health bars next to 2D boxes.", function(on)
            healthBarOn = on; sync2DLoop()
        end)
        Components.Toggle(scroll, "Tracers / Snaplines", "Draws lines from screen edge or cursor to targets.", function(on)
            tracersOn = on; sync2DLoop()
        end)
        Components.Dropdown(scroll, "Tracer Origin", "Starting point for 2D tracer snaplines.", function()
            return { "Bottom", "Center", "Mouse" }
        end, function(sel)
            tracerOrigin = sel
        end, { Default = "Bottom" })
        Components.Toggle(scroll, "Head Dots", "Marks target heads with a crisp glowing dot.", function(on)
            headDotOn = on; sync2DLoop()
        end)
        Components.Toggle(scroll, "Off-Screen Arrows", "Shows directional arrows when targets are behind you.", function(on)
            offscreenOn = on; sync2DLoop()
        end)
        Components.Toggle(scroll, "2D Team Check", "Hide teammates from 2D & 3D Overlay ESP.", function(on)
            esp2dTeamCheck = on
        end)
        Components.Toggle(scroll, "2D ESP Include Players", "Include players in 2D/3D Boxes, Tracers, and Arrows.", function(on)
            esp2dPlrs = on
        end, { Default = true })
        Components.Toggle(scroll, "2D ESP Include Monsters", "Include monsters/NPCs in 2D/3D Boxes, Tracers, and Arrows.", function(on)
            esp2dMobs = on
        end)

        -- ── 3D Bounding Boxes (External Wireframe Style) ─────────────
        Components.Section(scroll, "3D Bounding Boxes")

        Components.Toggle(scroll, "3D Bounding Boxes", "Projects external-style 3D wireframe boxes around entities.", function(on)
            box3DOn = on; sync2DLoop()
        end)
        Components.Dropdown(scroll, "3D Box Style", "Switch between full 12-edge wireframe or 3D corner ticks.", function()
            return { "Full 3D", "3D Corners" }
        end, function(sel)
            box3DStyle = sel
        end, { Default = "Full 3D" })
        Components.Dropdown(scroll, "3D Box Fit", "Dynamic wraps model bounds; Static locks to upright root size.", function()
            return { "Dynamic (Model)", "Static (Root)" }
        end, function(sel)
            box3DFit = sel
        end, { Default = "Dynamic (Model)" })
        Components.Toggle(scroll, "3D Box Outline", "Adds a subtle dark outline behind 3D edges for readability.", function(on)
            box3DOutlineOn = on
        end, { Default = true })
        Components.Slider(scroll, "3D Box Thickness", "Stroke thickness of 3D bounding box edges in pixels.", 1, 3, 1.5, 0.5, function(v)
            box3DThick = v
        end)
        Components.Slider(scroll, "3D Box Transparency", "Transparency of 3D box edges (0 = opaque, 90 = faint).", 0, 90, 0, 5, function(v)
            box3DTrans = v / 100
        end)

        -- ── 2D Minimap Radar ─────────────────────────────────────────
        Components.Section(scroll, "2D Minimap Radar")

        Components.Toggle(scroll, "Enable Radar", "Shows a draggable live minimap HUD of players & monsters.", function(on)
            Radar.SetEnabled(on)
        end)
        Components.Toggle(scroll, "Radar Show Players", "Plot players on the 2D radar.", function(on)
            Radar.SetShowPlayers(on)
        end, { Default = true })
        Components.Toggle(scroll, "Radar Show Monsters", "Plot detected monsters and NPCs on the 2D radar.", function(on)
            Radar.SetShowMonsters(on)
        end, { Default = true })
        Components.Toggle(scroll, "Radar Show Waypoints", "Plot saved waypoints on the 2D radar with distance.", function(on)
            Radar.SetShowWaypoints(on)
        end, { Default = true })
        Components.Toggle(scroll, "Radar Player Names", "Display short name tags beneath radar blips.", function(on)
            Radar.SetShowNames(on)
        end, { Default = true })
        Components.Toggle(scroll, "Radar Team Colors", "Use player team colors for radar blips.", function(on)
            Radar.SetTeamColors(on)
        end, { Default = true })
        Components.Toggle(scroll, "Rotate With Camera", "Rotate the radar map so UP matches where you look.", function(on)
            Radar.SetRotateWithCam(on)
        end, { Default = true })
        Components.Toggle(scroll, "Square Radar", "Switch radar between circular and rounded-square layout.", function(on)
            Radar.SetSquareMode(on)
        end)
        Components.Toggle(scroll, "Radar Sweep Beam", "Enable the rotating sonar sweep line on the radar.", function(on)
            Radar.SetSweepEnabled(on)
        end, { Default = true })
        Components.Slider(scroll, "Radar Range", "Max scan radius in studs.", 50, 1000, 250, 10, function(v)
            Radar.SetRange(v)
        end)
        Components.Slider(scroll, "Radar Size", "Size of the radar widget in pixels.", 120, 300, 184, 4, function(v)
            Radar.SetSize(v)
        end)
        Components.Slider(scroll, "Radar Blip Scale", "Scale multiplier for radar blips.", 0.6, 2.0, 1.0, 0.1, function(v)
            Radar.SetBlipScale(v)
        end)
        Components.Button(scroll, "Reset Radar Position", "Snap the radar HUD back to the top-right corner.", "Reset", function()
            Radar.ResetPosition()
            Toast.Notify("Radar", "Reset radar position.", "info", 1.8)
        end)

        -- ── Custom Crosshair ─────────────────────────────────────────
        Components.Section(scroll, "Custom Crosshair")

        local chOn      = false
        local chDotOn   = true
        local chSpinOn  = false
        local chRainbow = false
        local chSize    = 10
        local chGap     = 5
        local chThick   = 2
        local chAngle   = 0
        local chHue     = 0
        local chConn    = nil

        local CHRoot = Instance.new("Frame")
        CHRoot.Name = "BstlarCrosshair"
        CHRoot.Size = UDim2.new(0, 0, 0, 0)
        CHRoot.Position = UDim2.new(0.5, 0, 0.5, 0)
        CHRoot.BackgroundTransparency = 1
        CHRoot.Visible = false
        CHRoot.ZIndex = 75
        CHRoot.Parent = SG

        local function mkArm(name)
            local arm = Instance.new("Frame")
            arm.Name = name
            arm.BorderSizePixel = 0
            arm.BackgroundColor3 = C.AccentBrt
            arm.ZIndex = 76
            arm.Parent = CHRoot
            local s = Instance.new("UIStroke", arm)
            s.Thickness = 1
            s.Color = Color3.fromRGB(0, 0, 0)
            s.Transparency = 0.4
            return arm
        end

        local chTop   = mkArm("Top")
        local chBot   = mkArm("Bot")
        local chLeft  = mkArm("Left")
        local chRight = mkArm("Right")
        local chDot   = mkArm("Dot")
        rnd(chDot, 6)

        local function refreshCrosshairGeom()
            chTop.Size       = UDim2.new(0, chThick, 0, chSize)
            chTop.Position   = UDim2.new(0, -chThick * 0.5, 0, -(chGap + chSize))
            chBot.Size       = UDim2.new(0, chThick, 0, chSize)
            chBot.Position   = UDim2.new(0, -chThick * 0.5, 0, chGap)
            chLeft.Size      = UDim2.new(0, chSize, 0, chThick)
            chLeft.Position  = UDim2.new(0, -(chGap + chSize), 0, -chThick * 0.5)
            chRight.Size     = UDim2.new(0, chSize, 0, chThick)
            chRight.Position = UDim2.new(0, chGap, 0, -chThick * 0.5)

            local dSz = math.max(3, chThick + 1)
            chDot.Size     = UDim2.new(0, dSz, 0, dSz)
            chDot.Position = UDim2.new(0, -dSz * 0.5, 0, -dSz * 0.5)
            chDot.Visible  = chDotOn

            local col = chRainbow and Color3.fromHSV(chHue, 0.9, 1) or C.AccentBrt
            chTop.BackgroundColor3   = col
            chBot.BackgroundColor3   = col
            chLeft.BackgroundColor3  = col
            chRight.BackgroundColor3 = col
            chDot.BackgroundColor3   = col
        end

        local function syncCrosshairLoop()
            if chOn and (chSpinOn or chRainbow) then
                if not chConn then
                    chConn = RUN.RenderStepped:Connect(function(dt)
                        if chSpinOn then
                            chAngle = (chAngle + (dt or 0.016) * 120) % 360
                            CHRoot.Rotation = chAngle
                        else
                            CHRoot.Rotation = 0
                        end
                        if chRainbow then
                            chHue = (chHue + (dt or 0.016) * 0.35) % 1
                            local col = Color3.fromHSV(chHue, 0.9, 1)
                            chTop.BackgroundColor3   = col
                            chBot.BackgroundColor3   = col
                            chLeft.BackgroundColor3  = col
                            chRight.BackgroundColor3 = col
                            chDot.BackgroundColor3   = col
                        end
                    end)
                end
            else
                if chConn then chConn:Disconnect(); chConn = nil end
                if not chSpinOn then CHRoot.Rotation = 0 end
            end
        end

        Components.Toggle(scroll, "Custom Crosshair", "Displays a crisp themed crosshair at screen center.", function(on)
            chOn = on
            CHRoot.Visible = on
            refreshCrosshairGeom()
            syncCrosshairLoop()
        end)
        Components.Toggle(scroll, "Crosshair Center Dot", "Show or hide the center dot.", function(on)
            chDotOn = on; refreshCrosshairGeom()
        end, { Default = true })
        Components.Toggle(scroll, "Spin Crosshair", "Smoothly rotates the crosshair arms.", function(on)
            chSpinOn = on; syncCrosshairLoop()
        end)
        Components.Toggle(scroll, "Rainbow Crosshair", "Cycles crosshair color through the spectrum.", function(on)
            chRainbow = on; refreshCrosshairGeom(); syncCrosshairLoop()
        end)
        Components.Slider(scroll, "Crosshair Arm Length", "Length of each crosshair line in pixels.", 4, 28, 10, function(v)
            chSize = v; refreshCrosshairGeom()
        end)
        Components.Slider(scroll, "Crosshair Gap", "Center gap distance in pixels.", 0, 20, 5, function(v)
            chGap = v; refreshCrosshairGeom()
        end)
        Components.Slider(scroll, "Crosshair Thickness", "Thickness of crosshair lines in pixels.", 1, 5, 2, function(v)
            chThick = v; refreshCrosshairGeom()
        end)

        Themes.OnChange(function()
            if not chRainbow then refreshCrosshairGeom() end
        end)

        Env.OnUnload(function()
            if pespAddedConn   then pespAddedConn:Disconnect();   pespAddedConn   = nil end
            if pespRemovedConn then pespRemovedConn:Disconnect(); pespRemovedConn = nil end
            if pespStreamConn  then pespStreamConn:Disconnect();  pespStreamConn  = nil end
            if pespSweepConn   then pespSweepConn:Disconnect();   pespSweepConn   = nil end
            if mespDescConn    then mespDescConn:Disconnect();    mespDescConn    = nil end
            if mespSweepConn   then mespSweepConn:Disconnect();   mespSweepConn   = nil end
            if espInfoConn     then espInfoConn:Disconnect();     espInfoConn     = nil end
            if rainbowConn     then rainbowConn:Disconnect();     rainbowConn     = nil end
            if esp2DConn       then esp2DConn:Disconnect();       esp2DConn       = nil end
            if chConn          then chConn:Disconnect();          chConn          = nil end
            for _, p in ipairs(Players:GetPlayers()) do
                if p.Character then removeESP(p.Character) end
            end
            pcall(function() if Overlay2D and Overlay2D.Parent then Overlay2D:Destroy() end end)
            pcall(function() if CHRoot and CHRoot.Parent then CHRoot:Destroy() end end)
        end)
    end

    return Visuals
end

__modules["ui/components"] = function()
    -- Upgraded interactive UI components with search indexing, keybind chips, editable sliders, and confirm buttons

    local Env        = __require("core/env")
    local Themes     = __require("ui/themes")
    local Primitives = __require("ui/primitives")
    local Icons      = __require("ui/icons")
    local Overlay    = __require("ui/overlay")

    local UIS  = Env.UIS
    local RUN  = Env.RUN
    local C    = Themes.C
    local FK   = Primitives.FK
    local tw   = Primitives.tw
    local rnd  = Primitives.rnd
    local strk = Primitives.strk
    local mkF  = Primitives.mkF
    local mkL  = Primitives.mkL
    local mkB  = Primitives.mkB

    local Components = {}

    local orderCounters = setmetatable({}, { __mode = "k" })
    local searchItems   = {}
    local toggleCounter = 0

    local function nextOrder(scroll, step)
        local cur = orderCounters[scroll] or 0
        cur = cur + (step or 10)
        orderCounters[scroll] = cur
        return cur
    end

    local function registerSearchItem(scroll, card, title, desc, extra)
        local tabName = scroll:GetAttribute("TabName") or "General"
        table.insert(searchItems, {
            card       = card,
            extra      = extra,
            origParent = scroll,
            origOrder  = card.LayoutOrder,
            extraOrder = extra and extra.LayoutOrder or nil,
            tab        = tabName,
            title      = string.lower(tostring(title or "")),
            desc       = string.lower(tostring(desc or "")),
        })
    end

    function Components.GetSearchItems()
        return searchItems
    end

    local function formatNumber(v, step)
        if step >= 1 then
            return tostring(math.floor(v + 0.5))
        end
        local decimals = 1
        local s = tostring(step)
        local dot = string.find(s, "%.")
        if dot then
            decimals = math.min(3, #s - dot)
        end
        return string.format("%." .. decimals .. "f", v)
    end

    local function keyNameShort(keyCode)
        if not keyCode then return "-" end
        local n = keyCode.Name
        if n == "RightShift" then return "RShift"
        elseif n == "LeftShift" then return "LShift"
        elseif n == "RightControl" then return "RCtrl"
        elseif n == "LeftControl" then return "LCtrl"
        elseif n == "RightAlt" then return "RAlt"
        elseif n == "LeftAlt" then return "LAlt"
        end
        return n
    end

    -- ── Section Header ───────────────────────────────────────────────
    function Components.Section(scroll, text)
        local F = mkF(scroll, UDim2.new(1, 0, 0, 28), nil, "BodyBg", "Sec_" .. text, 15)
        F.BackgroundTransparency = 1
        F.LayoutOrder = nextOrder(scroll)

        local Dot = mkF(F, UDim2.new(0, 6, 0, 6), UDim2.new(0, 2, 0.5, -2), "AccentBrt", "Dot", 16)
        rnd(Dot, 3)

        local lbl = mkL(F, string.upper(text),
            UDim2.new(1, -20, 1, 0), UDim2.new(0, 14, 0, 1),
            "AccentBrt", 11, FK.Black, "SLbl", Enum.TextXAlignment.Left, 16)

        local line = mkF(F, UDim2.new(1, 0, 0, 1), UDim2.new(0, 0, 1, -1), "Sep", "SLine", 15)
        line.BackgroundTransparency = 0.25
        return F, lbl
    end

    -- ── Info Banner ──────────────────────────────────────────────────
    function Components.Banner(scroll, title, body, opts)
        opts = opts or {}
        local toneKey = opts.Tone or "Accent"
        local Card = mkF(scroll, UDim2.new(1, 0, 0, 68), nil, "Card", "Banner", 15)
        Card.LayoutOrder = nextOrder(scroll)
        rnd(Card, 10)
        strk(Card, toneKey, 1)
        Themes.RegisterAeroTarget(Card, "Card")

        local Strip = mkF(Card, UDim2.new(0, 4, 1, -16), UDim2.new(0, 8, 0, 8), toneKey, "Strip", 16)
        rnd(Strip, 2)

        mkL(Card, title, UDim2.new(1, -28, 0, 20), UDim2.new(0, 22, 0, 10),
            "Text", 13, FK.Bold, "BTitle", Enum.TextXAlignment.Left, 16)

        local bLbl = mkL(Card, body, UDim2.new(1, -28, 0, 30), UDim2.new(0, 22, 0, 30),
            "TextSub", 11, FK.Reg, "BBody", Enum.TextXAlignment.Left, 16)
        bLbl.TextWrapped = true
        return Card
    end

    -- ── Toggle (with inline Keybind chip & live active counter) ──────
    function Components.Toggle(scroll, title, desc, cb, opts)
        opts = opts or {}
        local h = desc and 66 or 50
        local Card = mkF(scroll, UDim2.new(1, 0, 0, h), nil, "Card", "Tog_" .. title, 15)
        Card.LayoutOrder = nextOrder(scroll)
        rnd(Card, 10)
        local cardStroke = strk(Card, "Border", 1)
        Themes.RegisterAeroTarget(Card, "Card")

        local LStrip = mkF(Card, UDim2.new(0, 3, 0.54, 0), UDim2.new(0, 0, 0.23, 0), "AccentDim", "Strip", 16)
        rnd(LStrip, 2)

        mkL(Card, title,
            UDim2.new(1, -126, 0, 20), UDim2.new(0, 16, 0, desc and 10 or 15),
            "Text", 13, FK.Bold, "T", Enum.TextXAlignment.Left, 16)
        if desc then
            local dLbl = mkL(Card, desc,
                UDim2.new(1, -126, 0, 26), UDim2.new(0, 16, 0, 31),
                "TextSub", 11, FK.Reg, "D", Enum.TextXAlignment.Left, 16)
            dLbl.TextWrapped = true
            dLbl.TextTruncate = Enum.TextTruncate.AtEnd
        end

        -- Inline Keybind Chip
        local boundKey = opts.DefaultKey or nil
        local listening = false
        local KeyChip = mkB(Card, keyNameShort(boundKey),
            UDim2.new(0, 44, 0, 22), UDim2.new(1, -110, 0.5, -11),
            "InputBg", "KeyChip", 19)
        KeyChip.TextSize = 10
        KeyChip.Font = FK.Bold
        Themes.Bind(KeyChip, "TextColor3", "TextDim")
        rnd(KeyChip, 6)
        local keyStroke = strk(KeyChip, "Border", 1)

        -- Switch Pill
        local Pill = mkF(Card, UDim2.new(0, 44, 0, 24), UDim2.new(1, -58, 0.5, -12), "TogOff", "Pill", 16)
        rnd(Pill, 12)
        local PillStroke = strk(Pill, "Border", 1)
        local Knob = mkF(Pill, UDim2.new(0, 18, 0, 18), UDim2.new(0, 3, 0.5, -9), "TogKnob", "Knob", 17)
        rnd(Knob, 9)

        toggleCounter = toggleCounter + 1
        local featureId = title .. "_" .. tostring(toggleCounter)
        local on = opts.Default == true
        local hovered = false

        local function applyVisuals(animate)
            local dur = animate and 0.18 or 0
            if animate then
                tw(Pill, { BackgroundColor3 = on and C.TogOn or C.TogOff }, dur)
                tw(PillStroke, { Color = on and C.AccentBrt or C.Border }, dur)
                tw(Knob, { Position = on and UDim2.new(1, -21, 0.5, -9) or UDim2.new(0, 3, 0.5, -9) }, 0.22, Enum.EasingStyle.Back)
                tw(LStrip, {
                    BackgroundColor3 = on and C.AccentBrt or C.AccentDim,
                    Size = on and UDim2.new(0, 3, 0.7, 0) or UDim2.new(0, 3, 0.54, 0),
                    Position = on and UDim2.new(0, 0, 0.15, 0) or UDim2.new(0, 0, 0.23, 0),
                }, dur)
                tw(Card, { BackgroundColor3 = hovered and C.CardHov or (on and C.CardActive or C.Card) }, dur)
            else
                Pill.BackgroundColor3 = on and C.TogOn or C.TogOff
                PillStroke.Color = on and C.AccentBrt or C.Border
                Knob.Position = on and UDim2.new(1, -21, 0.5, -9) or UDim2.new(0, 3, 0.5, -9)
                LStrip.BackgroundColor3 = on and C.AccentBrt or C.AccentDim
                Card.BackgroundColor3 = hovered and C.CardHov or (on and C.CardActive or C.Card)
            end
        end

        local function setState(val, silent)
            local nextVal = val == true
            if nextVal == on and silent then return end
            on = nextVal
            Env.SetActive(featureId, on)
            applyVisuals(true)
            if not silent and cb then pcall(cb, on) end
        end

        Themes.OnChange(function()
            applyVisuals(false)
            KeyChip.TextColor3 = boundKey and C.AccentBrt or C.TextDim
            cardStroke.Color = hovered and C.BorderHov or C.Border
            keyStroke.Color = listening and C.AccentBrt or C.Border
        end)

        Env.OnUnload(function()
            if on then
                on = false
                Env.SetActive(featureId, false)
                if cb then pcall(cb, false) end
            end
        end)

        local Hit = mkB(Card, "", UDim2.new(1, 0, 1, 0), nil, C.Black, "Hit", 18)
        Hit.BackgroundTransparency = 1

        Hit.MouseButton1Click:Connect(function()
            setState(not on, false)
        end)
        Hit.MouseEnter:Connect(function()
            hovered = true
            tw(Card, { BackgroundColor3 = C.CardHov }, 0.14)
            tw(cardStroke, { Color = C.BorderHov }, 0.14)
        end)
        Hit.MouseLeave:Connect(function()
            hovered = false
            tw(Card, { BackgroundColor3 = on and C.CardActive or C.Card }, 0.14)
            tw(cardStroke, { Color = C.Border }, 0.14)
        end)

        KeyChip.MouseButton1Click:Connect(function()
            if listening then return end
            listening = true
            KeyChip.Text = "..."
            KeyChip.TextColor3 = C.AccentBrt
            tw(keyStroke, { Color = C.AccentBrt }, 0.12)
        end)

        Env.TrackConn(UIS.InputBegan:Connect(function(input, gpe)
            if Env.IsUnloaded() then return end
            if listening then
                if input.UserInputType == Enum.UserInputType.Keyboard then
                    listening = false
                    if input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.Backspace then
                        boundKey = nil
                    else
                        boundKey = input.KeyCode
                    end
                    KeyChip.Text = keyNameShort(boundKey)
                    KeyChip.TextColor3 = boundKey and C.AccentBrt or C.TextDim
                    tw(keyStroke, { Color = C.Border }, 0.12)
                end
                return
            end
            if not gpe and boundKey and input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode == boundKey then
                setState(not on, false)
            end
        end))

        if on then
            Env.SetActive(featureId, true)
            applyVisuals(false)
        end

        registerSearchItem(scroll, Card, title, desc)
        return Card, setState, function() return on end
    end

    -- ── Slider (with editable numeric value badge & decimal step fix) ──
    function Components.Slider(scroll, title, desc, mn, mx, def, arg1, arg2)
        local step, cb
        if type(arg1) == "number" then
            step = arg1
            cb = arg2
        else
            step = 1
            cb = arg1
        end
        mn  = mn or 0
        mx  = mx or 100
        def = def or mn

        local h = desc and 80 or 66
        local Card = mkF(scroll, UDim2.new(1, 0, 0, h), nil, "Card", "Sld_" .. title, 15)
        Card.LayoutOrder = nextOrder(scroll)
        rnd(Card, 10)
        local cardStroke = strk(Card, "Border", 1)
        Themes.RegisterAeroTarget(Card, "Card")

        local LStrip = mkF(Card, UDim2.new(0, 3, 0.56, 0), UDim2.new(0, 0, 0.22, 0), "AccentDim", "Strip", 16)
        rnd(LStrip, 2)

        mkL(Card, title,
            UDim2.new(1, -90, 0, 20), UDim2.new(0, 16, 0, 9),
            "Text", 13, FK.Bold, "T", Enum.TextXAlignment.Left, 16)
        if desc then
            local dLbl = mkL(Card, desc,
                UDim2.new(1, -90, 0, 20), UDim2.new(0, 16, 0, 29),
                "TextSub", 11, FK.Reg, "D", Enum.TextXAlignment.Left, 16)
            dLbl.TextTruncate = Enum.TextTruncate.AtEnd
        end

        -- Editable numeric badge
        local ValBox = Instance.new("TextBox")
        ValBox.Name = "ValBox"
        ValBox.Size = UDim2.new(0, 56, 0, 22)
        ValBox.Position = UDim2.new(1, -70, 0, 9)
        ValBox.BackgroundTransparency = 0
        ValBox.BorderSizePixel = 0
        ValBox.ClearTextOnFocus = false
        ValBox.Text = formatNumber(def, step)
        ValBox.TextSize = 12
        ValBox.Font = FK.Bold
        ValBox.ZIndex = 18
        ValBox.Parent = Card
        Themes.Bind(ValBox, "BackgroundColor3", "InputBg")
        Themes.Bind(ValBox, "TextColor3", "AccentBrt")
        rnd(ValBox, 6)
        local valStroke = strk(ValBox, "Border", 1)

        local tY = desc and 58 or 44
        local Track = mkF(Card, UDim2.new(1, -32, 0, 6), UDim2.new(0, 16, 0, tY), "SldBg", "Track", 16)
        rnd(Track, 3)

        local currentVal = def
        local pct = math.clamp((def - mn) / math.max(mx - mn, 1e-6), 0, 1)
        local Fill = mkF(Track, UDim2.new(pct, 0, 1, 0), nil, "SldFill", "Fill", 17)
        rnd(Fill, 3)

        local Hnd = mkF(Track, UDim2.new(0, 14, 0, 14), UDim2.new(pct, -7, 0.5, -7), "TogKnob", "Hnd", 18)
        rnd(Hnd, 7)
        strk(Hnd, "AccentMid", 1.5)

        local function snapValue(raw)
            local clamped = math.clamp(raw, mn, mx)
            local snapped = mn + math.floor((clamped - mn) / step + 0.5) * step
            snapped = math.clamp(math.floor(snapped * 1000 + 0.5) / 1000, mn, mx)
            return snapped
        end

        local function applyValue(v, animate, triggerCb)
            local snapped = snapValue(v)
            currentVal = snapped
            local p = math.clamp((snapped - mn) / math.max(mx - mn, 1e-6), 0, 1)
            if animate then
                tw(Fill, { Size = UDim2.new(p, 0, 1, 0) }, 0.12)
                tw(Hnd, { Position = UDim2.new(p, -7, 0.5, -7) }, 0.12)
            else
                Fill.Size = UDim2.new(p, 0, 1, 0)
                Hnd.Position = UDim2.new(p, -7, 0.5, -7)
            end
            ValBox.Text = formatNumber(snapped, step)
            if triggerCb and cb then pcall(cb, snapped) end
        end

        local sldDrag = false
        local function updateFromX(ax, animate)
            local width = math.max(Track.AbsoluteSize.X, 1)
            local p = math.clamp((ax - Track.AbsolutePosition.X) / width, 0, 1)
            applyValue(mn + p * (mx - mn), animate, true)
        end

        local SHit = mkB(Track, "", UDim2.new(1, 0, 0, 24), UDim2.new(0, 0, 0.5, -12), C.Black, "SHit", 19)
        SHit.BackgroundTransparency = 1
        SHit.InputBegan:Connect(function(i)
            if i.UserInputType == Enum.UserInputType.MouseButton1 then
                sldDrag = true
                tw(Hnd, { Size = UDim2.new(0, 16, 0, 16) }, 0.1)
                updateFromX(i.Position.X, true)
            end
        end)

        Env.TrackConn(UIS.InputChanged:Connect(function(i)
            if sldDrag and i.UserInputType == Enum.UserInputType.MouseMovement then
                updateFromX(i.Position.X, false)
            end
        end))
        Env.TrackConn(UIS.InputEnded:Connect(function(i)
            if sldDrag and i.UserInputType == Enum.UserInputType.MouseButton1 then
                sldDrag = false
                tw(Hnd, { Size = UDim2.new(0, 14, 0, 14) }, 0.12)
            end
        end))

        ValBox.Focused:Connect(function()
            tw(valStroke, { Color = C.AccentBrt }, 0.12)
        end)
        ValBox.FocusLost:Connect(function()
            tw(valStroke, { Color = C.Border }, 0.12)
            local num = tonumber(ValBox.Text)
            if num then
                applyValue(num, true, true)
            else
                ValBox.Text = formatNumber(currentVal, step)
            end
        end)

        Card.MouseEnter:Connect(function()
            tw(Card, { BackgroundColor3 = C.CardHov }, 0.14)
            tw(cardStroke, { Color = C.BorderHov }, 0.14)
        end)
        Card.MouseLeave:Connect(function()
            tw(Card, { BackgroundColor3 = C.Card }, 0.14)
            tw(cardStroke, { Color = C.Border }, 0.14)
        end)

        local function setValue(v)
            applyValue(v, true, true)
        end

        registerSearchItem(scroll, Card, title, desc)
        return Card, setValue
    end

    -- ── Button (with hover lift & optional 2-click confirm) ──────────
    function Components.Button(scroll, title, desc, btnTxt, cb, opts)
        opts = opts or {}
        local h = desc and 66 or 50
        local Card = mkF(scroll, UDim2.new(1, 0, 0, h), nil, "Card", "Btn_" .. title, 15)
        Card.LayoutOrder = nextOrder(scroll)
        rnd(Card, 10)
        local cardStroke = strk(Card, "Border", 1)
        Themes.RegisterAeroTarget(Card, "Card")

        local LStrip = mkF(Card, UDim2.new(0, 3, 0.56, 0), UDim2.new(0, 0, 0.22, 0), "AccentDim", "Strip", 16)
        rnd(LStrip, 2)

        mkL(Card, title,
            UDim2.new(1, -124, 0, 20), UDim2.new(0, 16, 0, desc and 10 or 15),
            "Text", 13, FK.Bold, "T", Enum.TextXAlignment.Left, 16)
        if desc then
            local dLbl = mkL(Card, desc,
                UDim2.new(1, -124, 0, 26), UDim2.new(0, 16, 0, 31),
                "TextSub", 11, FK.Reg, "D", Enum.TextXAlignment.Left, 16)
            dLbl.TextWrapped = true
            dLbl.TextTruncate = Enum.TextTruncate.AtEnd
        end

        local baseColKey = opts.Danger and "Danger" or "Accent"
        local baseLabel  = btnTxt or "Run"
        local Ab = mkB(Card, baseLabel,
            UDim2.new(0, 92, 0, 30), UDim2.new(1, -106, 0.5, -15),
            baseColKey, "Ab", 17)
        rnd(Ab, 8)
        Ab.TextColor3 = C.White
        Ab.TextSize = 12
        Ab.Font = FK.Bold
        local abStroke = strk(Ab, opts.Danger and "Danger" or "AccentBrt", 1)

        local armed = false
        local armToken = 0

        Ab.MouseEnter:Connect(function()
            tw(Ab, { BackgroundColor3 = armed and C.Danger or (opts.Danger and C.Danger or C.AccentBrt) }, 0.14)
        end)
        Ab.MouseLeave:Connect(function()
            tw(Ab, { BackgroundColor3 = armed and C.Danger or C[baseColKey] }, 0.14)
        end)

        Ab.MouseButton1Click:Connect(function()
            if opts.Confirm and not armed then
                armed = true
                armToken = armToken + 1
                local myTok = armToken
                Ab.Text = "Confirm?"
                tw(Ab, { BackgroundColor3 = C.Danger }, 0.14)
                tw(abStroke, { Color = C.Danger }, 0.14)
                task.delay(3, function()
                    if armed and armToken == myTok and Ab and Ab.Parent then
                        armed = false
                        Ab.Text = baseLabel
                        tw(Ab, { BackgroundColor3 = C[baseColKey] }, 0.14)
                        tw(abStroke, { Color = opts.Danger and C.Danger or C.AccentBrt }, 0.14)
                    end
                end)
                return
            end

            armed = false
            Ab.Text = baseLabel
            tw(Ab, { BackgroundColor3 = C.AccentGlow, Size = UDim2.new(0, 88, 0, 28), Position = UDim2.new(1, -104, 0.5, -14) }, 0.06)
            task.delay(0.08, function()
                if Ab and Ab.Parent then
                    tw(Ab, { BackgroundColor3 = C[baseColKey], Size = UDim2.new(0, 92, 0, 30), Position = UDim2.new(1, -106, 0.5, -15) }, 0.14)
                end
            end)
            if cb then pcall(cb) end
        end)

        Card.MouseEnter:Connect(function()
            tw(Card, { BackgroundColor3 = C.CardHov }, 0.14)
            tw(cardStroke, { Color = C.BorderHov }, 0.14)
        end)
        Card.MouseLeave:Connect(function()
            tw(Card, { BackgroundColor3 = C.Card }, 0.14)
            tw(cardStroke, { Color = C.Border }, 0.14)
        end)

        Themes.OnChange(function()
            Ab.TextColor3 = C.White
        end)

        registerSearchItem(scroll, Card, title, desc)
        return Card
    end

    -- ── TextBox Input Card ───────────────────────────────────────────
    function Components.TextBox(scroll, title, desc, placeholder, cb, opts)
        opts = opts or {}
        local h = desc and 66 or 50
        local Card = mkF(scroll, UDim2.new(1, 0, 0, h), nil, "Card", "Txt_" .. title, 15)
        Card.LayoutOrder = nextOrder(scroll)
        rnd(Card, 10)
        local cardStroke = strk(Card, "Border", 1)
        Themes.RegisterAeroTarget(Card, "Card")

        local LStrip = mkF(Card, UDim2.new(0, 3, 0.56, 0), UDim2.new(0, 0, 0.22, 0), "AccentDim", "Strip", 16)
        rnd(LStrip, 2)

        mkL(Card, title,
            UDim2.new(1, -186, 0, 20), UDim2.new(0, 16, 0, desc and 10 or 15),
            "Text", 13, FK.Bold, "T", Enum.TextXAlignment.Left, 16)
        if desc then
            local dLbl = mkL(Card, desc,
                UDim2.new(1, -186, 0, 24), UDim2.new(0, 16, 0, 31),
                "TextSub", 11, FK.Reg, "D", Enum.TextXAlignment.Left, 16)
            dLbl.TextWrapped = true
            dLbl.TextTruncate = Enum.TextTruncate.AtEnd
        end

        local InputWrap = mkF(Card, UDim2.new(0, 152, 0, 30), UDim2.new(1, -166, 0.5, -15), "InputBg", "InputWrap", 16)
        InputWrap.ClipsDescendants = true
        rnd(InputWrap, 7)
        local inStroke = strk(InputWrap, "Border", 1)

        local Box = Instance.new("TextBox")
        Box.Name = "Box"
        Box.Size = UDim2.new(1, -14, 1, 0)
        Box.Position = UDim2.new(0, 7, 0, 0)
        Box.BackgroundTransparency = 1
        Box.PlaceholderText = placeholder or "Enter text..."
        Box.Text = opts.Default or ""
        Box.TextSize = 11
        Box.Font = FK.Med
        Box.TextXAlignment = Enum.TextXAlignment.Left
        Box.ClearTextOnFocus = opts.ClearOnFocus == true
        Box.ZIndex = 17
        Box.Parent = InputWrap
        Themes.Bind(Box, "TextColor3", "Text")
        Themes.Bind(Box, "PlaceholderColor3", "TextDim")

        Box.Focused:Connect(function()
            tw(inStroke, { Color = C.AccentBrt }, 0.12)
        end)
        Box.FocusLost:Connect(function(enterPressed)
            tw(inStroke, { Color = C.Border }, 0.12)
            if cb then pcall(cb, Box.Text, enterPressed) end
        end)
        if opts.OnChanged then
            Box:GetPropertyChangedSignal("Text"):Connect(function()
                pcall(opts.OnChanged, Box.Text)
            end)
        end

        Card.MouseEnter:Connect(function()
            tw(Card, { BackgroundColor3 = C.CardHov }, 0.14)
            tw(cardStroke, { Color = C.BorderHov }, 0.14)
        end)
        Card.MouseLeave:Connect(function()
            tw(Card, { BackgroundColor3 = C.Card }, 0.14)
            tw(cardStroke, { Color = C.Border }, 0.14)
        end)

        registerSearchItem(scroll, Card, title, desc)
        return Card, function() return Box.Text end, function(val) Box.Text = tostring(val or "") end
    end

    -- ── Dropdown (with selected pill, search filter, and scrollable tray) ──
    function Components.Dropdown(scroll, title, desc, getOptionsFn, cb, opts)
        opts = opts or {}
        local h = desc and 66 or 50
        local Card = mkF(scroll, UDim2.new(1, 0, 0, h), nil, "Card", "Drop_" .. title, 15)
        Card.LayoutOrder = nextOrder(scroll)
        rnd(Card, 10)
        local cardStroke = strk(Card, "Border", 1)
        Themes.RegisterAeroTarget(Card, "Card")

        local LStrip = mkF(Card, UDim2.new(0, 3, 0.56, 0), UDim2.new(0, 0, 0.22, 0), "AccentDim", "Strip", 16)
        rnd(LStrip, 2)

        mkL(Card, title,
            UDim2.new(1, -170, 0, 20), UDim2.new(0, 16, 0, desc and 10 or 15),
            "Text", 13, FK.Bold, "T", Enum.TextXAlignment.Left, 16)
        if desc then
            local dLbl = mkL(Card, desc,
                UDim2.new(1, -170, 0, 24), UDim2.new(0, 16, 0, 31),
                "TextSub", 11, FK.Reg, "D", Enum.TextXAlignment.Left, 16)
            dLbl.TextWrapped = true
            dLbl.TextTruncate = Enum.TextTruncate.AtEnd
        end

        local selectedVal = opts.Default
        local SelPill = mkF(Card, UDim2.new(0, 136, 0, 28), UDim2.new(1, -150, 0.5, -14), "InputBg", "SelPill", 16)
        rnd(SelPill, 7)
        local selStroke = strk(SelPill, "Border", 1)

        local SelLbl = mkL(SelPill, selectedVal or "Select...",
            UDim2.new(1, -24, 1, 0), UDim2.new(0, 9, 0, 0),
            selectedVal and "Text" or "TextSub", 11, FK.Bold, "SelLbl", Enum.TextXAlignment.Left, 17)
        SelLbl.TextTruncate = Enum.TextTruncate.AtEnd

        local Arrow = Icons.Create(SelPill, "chevron_down", 10, UDim2.new(1, -16, 0.5, -5), "AccentBrt", 17)

        -- Tray container placed right after Card
        local DropTray = mkF(scroll, UDim2.new(1, 0, 0, 0), nil, "SideBG", "DropCont_" .. title, 15)
        DropTray.LayoutOrder = Card.LayoutOrder + 1
        DropTray.Visible = false
        DropTray.ClipsDescendants = true
        rnd(DropTray, 10)
        local trayStroke = strk(DropTray, "BorderHov", 1)

        local isOpen = false
        local closeToken = 0

        local function closeTray()
            if not isOpen then return end
            isOpen = false
            Arrow.setIcon("chevron_down")
            closeToken = closeToken + 1
            local myTok = closeToken
            tw(selStroke, { Color = C.Border }, 0.14)
            tw(DropTray, { Size = UDim2.new(1, 0, 0, 0) }, 0.18, Enum.EasingStyle.Quint)
            task.delay(0.19, function()
                if not isOpen and closeToken == myTok and DropTray and DropTray.Parent then
                    DropTray.Visible = false
                end
            end)
        end

        local function rebuildTray()
            for _, ch in ipairs(DropTray:GetChildren()) do
                if not ch:IsA("UICorner") and not ch:IsA("UIStroke") then
                    ch:Destroy()
                end
            end

            local rawOpts = getOptionsFn and getOptionsFn() or {}
            local useSearch = #rawOpts > 6
            local topOffset = 6

            local filterBox
            if useSearch then
                local SearchWrap = mkF(DropTray, UDim2.new(1, -12, 0, 28), UDim2.new(0, 6, 0, 6), "InputBg", "DropSearch", 16)
                rnd(SearchWrap, 6)
                strk(SearchWrap, "Border", 1)

                filterBox = Instance.new("TextBox")
                filterBox.Size = UDim2.new(1, -16, 1, 0)
                filterBox.Position = UDim2.new(0, 8, 0, 0)
                filterBox.BackgroundTransparency = 1
                filterBox.PlaceholderText = "Filter options..."
                filterBox.Text = ""
                filterBox.TextSize = 11
                filterBox.Font = FK.Reg
                filterBox.TextXAlignment = Enum.TextXAlignment.Left
                filterBox.ClearTextOnFocus = false
                filterBox.ZIndex = 17
                filterBox.Parent = SearchWrap
                Themes.Bind(filterBox, "TextColor3", "Text")
                Themes.Bind(filterBox, "PlaceholderColor3", "TextDim")
                topOffset = 40
            end

            local ListScroll = Instance.new("ScrollingFrame")
            ListScroll.Name = "OptScroll"
            ListScroll.Size = UDim2.new(1, -8, 1, -(topOffset + 6))
            ListScroll.Position = UDim2.new(0, 4, 0, topOffset)
            ListScroll.BackgroundTransparency = 1
            ListScroll.BorderSizePixel = 0
            ListScroll.ScrollBarThickness = 3
            ListScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
            ListScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
            ListScroll.ZIndex = 16
            ListScroll.Parent = DropTray
            Themes.Bind(ListScroll, "ScrollBarImageColor3", "AccentMid")

            local pad = Instance.new("UIPadding", ListScroll)
            pad.PaddingLeft = UDim.new(0, 2)
            pad.PaddingRight = UDim.new(0, 4)

            local ll = Instance.new("UIListLayout", ListScroll)
            ll.Padding = UDim.new(0, 4)
            ll.SortOrder = Enum.SortOrder.LayoutOrder

            local function renderOptions(q)
                for _, ch in ipairs(ListScroll:GetChildren()) do
                    if ch:IsA("TextButton") or ch:IsA("TextLabel") then ch:Destroy() end
                end
                q = string.lower(q or "")
                local shown = 0
                for idx, opt in ipairs(rawOpts) do
                    if q == "" or string.find(string.lower(tostring(opt)), q, 1, true) then
                        shown = shown + 1
                        local isSel = (selectedVal == opt)
                        local b = mkB(ListScroll, "", UDim2.new(1, 0, 0, 28), nil, isSel and "TabActive" or "Card", "Opt", 17)
                        b.LayoutOrder = idx
                        rnd(b, 6)
                        local bStrk = strk(b, isSel and "AccentBrt" or "Border", 1)

                        local dot = mkF(b, UDim2.new(0, 5, 0, 5), UDim2.new(0, 10, 0.5, -2), isSel and "AccentBrt" or "TextDim", "Dot", 18)
                        rnd(dot, 3)

                        mkL(b, tostring(opt), UDim2.new(1, -26, 1, 0), UDim2.new(0, 22, 0, 0),
                            isSel and "Text" or "TextSub", 12, isSel and FK.Bold or FK.Reg, "Lbl", Enum.TextXAlignment.Left, 18)

                        b.MouseEnter:Connect(function()
                            tw(b, { BackgroundColor3 = C.CardHov }, 0.1)
                        end)
                        b.MouseLeave:Connect(function()
                            tw(b, { BackgroundColor3 = (selectedVal == opt) and C.TabActive or C.Card }, 0.1)
                        end)
                        b.MouseButton1Click:Connect(function()
                            selectedVal = opt
                            SelLbl.Text = tostring(opt)
                            SelLbl.TextColor3 = C.Text
                            if cb then pcall(cb, opt) end
                            closeTray()
                        end)
                    end
                end

                if shown == 0 then
                    mkL(ListScroll, "No matches found", UDim2.new(1, 0, 0, 28), nil,
                        "TextDim", 11, FK.Reg, "Empty", Enum.TextXAlignment.Center, 17)
                    shown = 1
                end

                local listH = math.min(shown * 32 - 4, 160)
                local targetH = topOffset + listH + 8
                tw(DropTray, { Size = UDim2.new(1, 0, 0, targetH) }, 0.2, Enum.EasingStyle.Quint)
            end

            if filterBox then
                filterBox:GetPropertyChangedSignal("Text"):Connect(function()
                    renderOptions(filterBox.Text)
                end)
            end
            renderOptions("")
        end

        local Hit = mkB(Card, "", UDim2.new(1, 0, 1, 0), nil, C.Black, "Hit", 18)
        Hit.BackgroundTransparency = 1
        Hit.MouseButton1Click:Connect(function()
            if isOpen then
                closeTray()
            else
                isOpen = true
                closeToken = closeToken + 1
                Arrow.setIcon("chevron_up")
                tw(selStroke, { Color = C.AccentBrt }, 0.14)
                DropTray.Size = UDim2.new(1, 0, 0, 0)
                DropTray.Visible = true
                rebuildTray()
            end
        end)

        Card.MouseEnter:Connect(function()
            tw(Card, { BackgroundColor3 = C.CardHov }, 0.14)
            tw(cardStroke, { Color = C.BorderHov }, 0.14)
        end)
        Card.MouseLeave:Connect(function()
            tw(Card, { BackgroundColor3 = C.Card }, 0.14)
            tw(cardStroke, { Color = C.Border }, 0.14)
        end)

        Themes.OnChange(function()
            SelLbl.TextColor3 = selectedVal and C.Text or C.TextSub
            trayStroke.Color = C.BorderHov
        end)

        local function setSelected(val)
            selectedVal = val
            SelLbl.Text = val and tostring(val) or "Select..."
            SelLbl.TextColor3 = val and C.Text or C.TextSub
        end

        registerSearchItem(scroll, Card, title, desc, DropTray)
        return Card, setSelected
    end

    -- ── Keybind Picker Card ──────────────────────────────────────────
    function Components.Keybind(scroll, title, desc, defaultKey, cb)
        local h = desc and 66 or 50
        local Card = mkF(scroll, UDim2.new(1, 0, 0, h), nil, "Card", "Key_" .. title, 15)
        Card.LayoutOrder = nextOrder(scroll)
        rnd(Card, 10)
        local cardStroke = strk(Card, "Border", 1)
        Themes.RegisterAeroTarget(Card, "Card")

        local LStrip = mkF(Card, UDim2.new(0, 3, 0.56, 0), UDim2.new(0, 0, 0.22, 0), "AccentDim", "Strip", 16)
        rnd(LStrip, 2)

        mkL(Card, title,
            UDim2.new(1, -120, 0, 20), UDim2.new(0, 16, 0, desc and 10 or 15),
            "Text", 13, FK.Bold, "T", Enum.TextXAlignment.Left, 16)
        if desc then
            mkL(Card, desc,
                UDim2.new(1, -120, 0, 24), UDim2.new(0, 16, 0, 31),
                "TextSub", 11, FK.Reg, "D", Enum.TextXAlignment.Left, 16)
        end

        local currentKey = defaultKey
        local listening = false
        local KBtn = mkB(Card, keyNameShort(currentKey),
            UDim2.new(0, 88, 0, 28), UDim2.new(1, -102, 0.5, -14),
            "InputBg", "KBtn", 17)
        KBtn.TextSize = 11
        KBtn.Font = FK.Bold
        Themes.Bind(KBtn, "TextColor3", "AccentBrt")
        rnd(KBtn, 7)
        local kStroke = strk(KBtn, "Border", 1)

        KBtn.MouseButton1Click:Connect(function()
            listening = true
            KBtn.Text = "Press key..."
            tw(kStroke, { Color = C.AccentBrt }, 0.12)
        end)

        Env.TrackConn(UIS.InputBegan:Connect(function(input)
            if not listening then return end
            if input.UserInputType == Enum.UserInputType.Keyboard then
                listening = false
                if input.KeyCode == Enum.KeyCode.Escape then
                    -- cancel without changing
                else
                    currentKey = input.KeyCode
                    if cb then pcall(cb, currentKey) end
                end
                KBtn.Text = keyNameShort(currentKey)
                tw(kStroke, { Color = C.Border }, 0.12)
            end
        end))

        Card.MouseEnter:Connect(function()
            tw(Card, { BackgroundColor3 = C.CardHov }, 0.14)
            tw(cardStroke, { Color = C.BorderHov }, 0.14)
        end)
        Card.MouseLeave:Connect(function()
            tw(Card, { BackgroundColor3 = C.Card }, 0.14)
            tw(cardStroke, { Color = C.Border }, 0.14)
        end)

        registerSearchItem(scroll, Card, title, desc)
        return Card
    end

    -- ── 2x2 Live Statistics Grid Card ────────────────────────────────
    function Components.StatsCard(scroll)
        local Card = mkF(scroll, UDim2.new(1, 0, 0, 128), nil, "Card", "StatsCard", 15)
        Card.LayoutOrder = nextOrder(scroll)
        rnd(Card, 10)
        strk(Card, "Border", 1)
        Themes.RegisterAeroTarget(Card, "Card")

        local Grid = Instance.new("Frame")
        Grid.Size = UDim2.new(1, -20, 1, -20)
        Grid.Position = UDim2.new(0, 10, 0, 10)
        Grid.BackgroundTransparency = 1
        Grid.ZIndex = 16
        Grid.Parent = Card

        local gl = Instance.new("UIGridLayout", Grid)
        gl.CellSize = UDim2.new(0.5, -5, 0.5, -5)
        gl.CellPadding = UDim2.new(0, 10, 0, 10)
        gl.SortOrder = Enum.SortOrder.LayoutOrder

        local function mkMetricTile(order, labelText, initialVal)
            local Tile = mkF(Grid, UDim2.new(1, 0, 1, 0), nil, "InputBg", "Tile_" .. labelText, 17)
            Tile.LayoutOrder = order
            rnd(Tile, 8)
            strk(Tile, "Sep", 1)

            local Dot = mkF(Tile, UDim2.new(0, 6, 0, 6), UDim2.new(0, 10, 0, 11), "AccentBrt", "Dot", 18)
            rnd(Dot, 3)

            mkL(Tile, string.upper(labelText), UDim2.new(1, -24, 0, 14), UDim2.new(0, 21, 0, 7),
                "TextDim", 9, FK.Black, "Cap", Enum.TextXAlignment.Left, 18)

            local Val = mkL(Tile, initialVal, UDim2.new(1, -20, 0, 20), UDim2.new(0, 10, 0, 24),
                "Text", 13, FK.Bold, "Val", Enum.TextXAlignment.Left, 18)
            Val.TextTruncate = Enum.TextTruncate.AtEnd
            return Val, Dot
        end

        local valGame, _      = mkMetricTile(1, "Experience", "Loading...")
        local valPlrs, _      = mkMetricTile(2, "Players",    "0 / 0")
        local valFPS,  dotFPS = mkMetricTile(3, "Frame Rate", "-- FPS")
        local valPing, dotPng = mkMetricTile(4, "Latency",    "-- ms")

        task.spawn(function()
            pcall(function()
                local info = Env.MPS:GetProductInfo(game.PlaceId)
                local name = info and info.Name or tostring(game.PlaceId)
                valGame.Text = name
                Overlay.UpdateText("game", "GAME  " .. name)
            end)
        end)

        local fps = 0
        local lastTick = tick()
        local conn
        conn = RUN.RenderStepped:Connect(function()
            if Env.IsUnloaded() or not Card.Parent then
                if conn then conn:Disconnect() end
                return
            end
            fps = fps + 1
            local now = tick()
            if now - lastTick >= 1 then
                local curFps = fps
                fps = 0
                lastTick = now

                valFPS.Text = tostring(curFps) .. " FPS"
                Overlay.UpdateText("fps", "FPS   " .. tostring(curFps))
                dotFPS.BackgroundColor3 = curFps >= 50 and C.Success or (curFps >= 30 and C.Warning or C.Danger)

                local pingMs = 0
                pcall(function()
                    pingMs = math.floor(Env.Stats.Network.ServerStatsItem["Data Ping"]:GetValue())
                end)
                valPing.Text = tostring(pingMs) .. " ms"
                Overlay.UpdateText("ping", "PING  " .. tostring(pingMs) .. " ms")
                dotPng.BackgroundColor3 = pingMs <= 90 and C.Success or (pingMs <= 160 and C.Warning or C.Danger)

                local plrs = Env.Players
                local pText = tostring(#plrs:GetPlayers()) .. " / " .. tostring(plrs.MaxPlayers)
                valPlrs.Text = pText
                Overlay.UpdateText("plrs", "PLRS  " .. pText)
            end
        end)
        Env.TrackConn(conn)

        return Card
    end

    return Components
end

__modules["ui/icons"] = function()
    -- Roblox-native vector icon builder using Frame, UICorner, and UIStroke primitives (100% theme-reactive, zero external asset dependencies)

    local Themes = __require("ui/themes")
    local C      = Themes.C

    local Icons = {}

    local function resolveColor(colorKeyOrColor)
        if type(colorKeyOrColor) == "string" then
            return C[colorKeyOrColor] or C.TextSub
        end
        return colorKeyOrColor or C.TextSub
    end

    local function makeBox(parent, size, pos, rot, radius, color, zIndex, fillTargets)
        local f = Instance.new("Frame")
        f.Size = size
        f.Position = pos or UDim2.new(0, 0, 0, 0)
        f.Rotation = rot or 0
        f.BorderSizePixel = 0
        f.BackgroundColor3 = color
        f.ZIndex = zIndex or 15
        f.Parent = parent
        if radius and radius > 0 then
            local c = Instance.new("UICorner")
            c.CornerRadius = UDim.new(0, radius)
            c.Parent = f
        end
        table.insert(fillTargets, f)
        return f
    end

    local function makeRing(parent, size, pos, radius, thickness, color, zIndex, strokeTargets, rot)
        local f = Instance.new("Frame")
        f.Size = size
        f.Position = pos or UDim2.new(0, 0, 0, 0)
        f.Rotation = rot or 0
        f.BackgroundTransparency = 1
        f.BorderSizePixel = 0
        f.ZIndex = zIndex or 15
        f.Parent = parent
        if radius and radius > 0 then
            local c = Instance.new("UICorner")
            c.CornerRadius = UDim.new(0, radius)
            c.Parent = f
        end
        local s = Instance.new("UIStroke")
        s.Thickness = thickness or 1.6
        s.Color = color
        s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
        s.Parent = f
        table.insert(strokeTargets, s)
        return f, s
    end

    local builders = {}

    function builders.home(root, col, zi, fills, strokes)
        -- Pitched roof + base frame
        makeBox(root, UDim2.new(0, 8, 0, 2), UDim2.new(0.5, -7, 0, 4), -38, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 8, 0, 2), UDim2.new(0.5, -1, 0, 4), 38, 1, col, zi, fills)
        makeRing(root, UDim2.new(0, 10, 0, 8), UDim2.new(0.5, -5, 0, 7), 2, 1.5, col, zi, strokes)
        makeBox(root, UDim2.new(0, 3, 0, 4), UDim2.new(0.5, -1.5, 0, 11), 0, 1, col, zi, fills)
    end

    function builders.movement(root, col, zi, fills)
        -- Double forward speed chevrons (>>)
        makeBox(root, UDim2.new(0, 6, 0, 2), UDim2.new(0, 2, 0, 5), 42, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 6, 0, 2), UDim2.new(0, 2, 0, 9), -42, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 6, 0, 2), UDim2.new(0, 8, 0, 5), 42, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 6, 0, 2), UDim2.new(0, 8, 0, 9), -42, 1, col, zi, fills)
    end

    function builders.character(root, col, zi, fills, strokes)
        -- User silhouette: head circle + rounded shoulder arc
        makeRing(root, UDim2.new(0, 6, 0, 6), UDim2.new(0.5, -3, 0, 1), 99, 1.5, col, zi, strokes)
        makeRing(root, UDim2.new(0, 12, 0, 6), UDim2.new(0.5, -6, 0, 9), 5, 1.5, col, zi, strokes)
    end

    function builders.visuals(root, col, zi, fills, strokes)
        -- Eye outline + iris dot
        makeRing(root, UDim2.new(0, 14, 0, 9), UDim2.new(0.5, -7, 0.5, -4), 9, 1.5, col, zi, strokes)
        makeBox(root, UDim2.new(0, 4, 0, 4), UDim2.new(0.5, -2, 0.5, -2), 0, 99, col, zi, fills)
    end

    function builders.camera(root, col, zi, fills, strokes)
        -- Viewfinder frame + lens ring + top flash
        makeBox(root, UDim2.new(0, 6, 0, 2), UDim2.new(0.5, -3, 0, 2), 0, 1, col, zi, fills)
        makeRing(root, UDim2.new(0, 14, 0, 10), UDim2.new(0.5, -7, 0, 4), 3, 1.5, col, zi, strokes)
        makeRing(root, UDim2.new(0, 5, 0, 5), UDim2.new(0.5, -2.5, 0, 6.5), 99, 1.4, col, zi, strokes)
    end

    function builders.combat(root, col, zi, fills, strokes)
        -- Precision reticle: ring + 4 cardinal ticks + center dot
        makeRing(root, UDim2.new(0, 10, 0, 10), UDim2.new(0.5, -5, 0.5, -5), 99, 1.5, col, zi, strokes)
        makeBox(root, UDim2.new(0, 2, 0, 4), UDim2.new(0.5, -1, 0, 0), 0, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 2, 0, 4), UDim2.new(0.5, -1, 1, -4), 0, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 4, 0, 2), UDim2.new(0, 0, 0.5, -1), 0, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 4, 0, 2), UDim2.new(1, -4, 0.5, -1), 0, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 2, 0, 2), UDim2.new(0.5, -1, 0.5, -1), 0, 99, col, zi, fills)
    end

    function builders.teleport(root, col, zi, fills, strokes)
        -- Waypoint pin / warp diamond
        makeRing(root, UDim2.new(0, 9, 0, 9), UDim2.new(0.5, -4.5, 0, 1), 99, 1.6, col, zi, strokes)
        makeBox(root, UDim2.new(0, 3, 0, 3), UDim2.new(0.5, -1.5, 0, 4), 0, 99, col, zi, fills)
        makeBox(root, UDim2.new(0, 2, 0, 5), UDim2.new(0.5, -1, 0, 10), 0, 1, col, zi, fills)
    end

    function builders.overlays(root, col, zi, fills)
        -- 3-bar telemetry chart
        makeBox(root, UDim2.new(0, 3, 0, 6),  UDim2.new(0, 2,  1, -7),  0, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 3, 0, 12), UDim2.new(0, 6.5, 1, -13), 0, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 3, 0, 9),  UDim2.new(0, 11, 1, -10), 0, 1, col, zi, fills)
    end

    function builders.themes(root, col, zi, fills, strokes)
        -- 2x2 swatch grid
        makeBox(root, UDim2.new(0, 5, 0, 5), UDim2.new(0, 2, 0, 2), 0, 2, col, zi, fills)
        makeRing(root, UDim2.new(0, 5, 0, 5), UDim2.new(0, 9, 0, 2), 2, 1.4, col, zi, strokes)
        makeRing(root, UDim2.new(0, 5, 0, 5), UDim2.new(0, 2, 0, 9), 2, 1.4, col, zi, strokes)
        makeBox(root, UDim2.new(0, 5, 0, 5), UDim2.new(0, 9, 0, 9), 0, 2, col, zi, fills)
    end

    function builders.settings(root, col, zi, fills)
        -- 3 horizontal slider bars with offset knobs
        makeBox(root, UDim2.new(0, 12, 0, 1.6), UDim2.new(0.5, -6, 0, 3),  0, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 4,  0, 4),   UDim2.new(0, 3,   0, 1.8), 0, 99, col, zi, fills)
        makeBox(root, UDim2.new(0, 12, 0, 1.6), UDim2.new(0.5, -6, 0, 8),  0, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 4,  0, 4),   UDim2.new(0, 9,   0, 6.8), 0, 99, col, zi, fills)
        makeBox(root, UDim2.new(0, 12, 0, 1.6), UDim2.new(0.5, -6, 0, 13), 0, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 4,  0, 4),   UDim2.new(0, 5,   0, 11.8), 0, 99, col, zi, fills)
    end

    function builders.search(root, col, zi, fills, strokes)
        makeRing(root, UDim2.new(0, 9, 0, 9), UDim2.new(0, 1, 0, 1), 99, 1.6, col, zi, strokes)
        makeBox(root, UDim2.new(0, 5, 0, 2), UDim2.new(0, 8, 0, 10), 45, 1, col, zi, fills)
    end

    function builders.close(root, col, zi, fills)
        makeBox(root, UDim2.new(0, 11, 0, 1.8), UDim2.new(0.5, -5.5, 0.5, -0.9), 45, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 11, 0, 1.8), UDim2.new(0.5, -5.5, 0.5, -0.9), -45, 1, col, zi, fills)
    end

    function builders.minimize(root, col, zi, fills)
        makeBox(root, UDim2.new(0, 10, 0, 1.8), UDim2.new(0.5, -5, 0.5, -0.9), 0, 1, col, zi, fills)
    end

    function builders.resize(root, col, zi, fills)
        makeBox(root, UDim2.new(0, 9, 0, 1.6), UDim2.new(0, 2, 0, 6), -45, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 5, 0, 1.6), UDim2.new(0, 6, 0, 8), -45, 1, col, zi, fills)
    end

    function builders.chevron_down(root, col, zi, fills)
        makeBox(root, UDim2.new(0, 6, 0, 1.8), UDim2.new(0.5, -5, 0.5, -1), 40, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 6, 0, 1.8), UDim2.new(0.5, -1, 0.5, -1), -40, 1, col, zi, fills)
    end

    function builders.chevron_up(root, col, zi, fills)
        makeBox(root, UDim2.new(0, 6, 0, 1.8), UDim2.new(0.5, -5, 0.5, -1), -40, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 6, 0, 1.8), UDim2.new(0.5, -1, 0.5, -1), 40, 1, col, zi, fills)
    end

    function builders.chevron_right(root, col, zi, fills)
        makeBox(root, UDim2.new(0, 6, 0, 1.8), UDim2.new(0.5, -3, 0.5, -2.6), 40, 1, col, zi, fills)
        makeBox(root, UDim2.new(0, 6, 0, 1.8), UDim2.new(0.5, -3, 0.5, 0.8), -40, 1, col, zi, fills)
    end

    function builders.default(root, col, zi, fills)
        makeBox(root, UDim2.new(0, 7, 0, 7), UDim2.new(0.5, -3.5, 0.5, -3.5), 45, 1, col, zi, fills)
    end

    function Icons.Has(name)
        return type(name) == "string" and builders[name] ~= nil
    end

    function Icons.Create(parent, iconName, sizePx, pos, colorKeyOrColor, zi)
        sizePx = sizePx or 16
        local zIndex = zi or 15
        local colorKey = type(colorKeyOrColor) == "string" and colorKeyOrColor or nil
        local curColor = resolveColor(colorKeyOrColor)

        local Root = Instance.new("Frame")
        Root.Name = "Ico_" .. tostring(iconName or "default")
        Root.Size = UDim2.new(0, sizePx, 0, sizePx)
        Root.Position = pos or UDim2.new(0, 0, 0, 0)
        Root.BackgroundTransparency = 1
        Root.BorderSizePixel = 0
        Root.ZIndex = zIndex
        Root.Parent = parent

        local fills   = {}
        local strokes = {}

        local function build(name)
            for _, ch in ipairs(Root:GetChildren()) do
                ch:Destroy()
            end
            table.clear(fills)
            table.clear(strokes)
            local fn = builders[name] or builders.default
            fn(Root, curColor, zIndex, fills, strokes)
        end

        build(iconName)

        local handle = {
            root = Root,
        }

        function handle.setColor(newColorOrKey)
            if type(newColorOrKey) == "string" then
                colorKey = newColorOrKey
                curColor = C[newColorOrKey] or curColor
            else
                colorKey = nil
                curColor = newColorOrKey or curColor
            end
            for _, f in ipairs(fills) do
                if f and f.Parent then f.BackgroundColor3 = curColor end
            end
            for _, s in ipairs(strokes) do
                if s and s.Parent then s.Color = curColor end
            end
        end

        function handle.setIcon(newName)
            iconName = newName
            build(newName)
        end

        Themes.OnChange(function()
            if colorKey and C[colorKey] then
                curColor = C[colorKey]
                for _, f in ipairs(fills) do
                    if f and f.Parent then f.BackgroundColor3 = curColor end
                end
                for _, s in ipairs(strokes) do
                    if s and s.Parent then s.Color = curColor end
                end
            end
        end)

        return handle
    end

    return Icons
end

__modules["ui/overlay"] = function()
    -- Upgraded frosted-glass floating HUD stats overlay + Keystrokes visualizer

    local Env        = __require("core/env")
    local Themes     = __require("ui/themes")
    local Primitives = __require("ui/primitives")

    local UIS     = Env.UIS
    local RUN     = Env.RUN
    local Players = Env.Players
    local C       = Themes.C
    local FK      = Primitives.FK
    local tw      = Primitives.tw
    local rnd     = Primitives.rnd
    local strk    = Primitives.strk
    local mkF     = Primitives.mkF
    local mkL     = Primitives.mkL

    local Overlay = {}

    local Root = mkF(Env.SG, UDim2.new(0, 220, 0, 0), UDim2.new(0, 16, 0, 16), "OverlayBg", "StatsOverlay", 40)
    Root.BackgroundTransparency = 0.14
    Root.AutomaticSize = Enum.AutomaticSize.XY
    Root.Visible = false
    rnd(Root, 10)
    strk(Root, "BorderHov", 1)

    local AccentBar = mkF(Root, UDim2.new(0, 3, 1, -14), UDim2.new(0, 6, 0, 7), "AccentBrt", "AccentBar", 41)
    rnd(AccentBar, 2)

    local ListWrap = Instance.new("Frame")
    ListWrap.Name = "ListWrap"
    ListWrap.BackgroundTransparency = 1
    ListWrap.AutomaticSize = Enum.AutomaticSize.XY
    ListWrap.Position = UDim2.new(0, 0, 0, 0)
    ListWrap.ZIndex = 41
    ListWrap.Parent = Root

    local pad = Instance.new("UIPadding")
    pad.PaddingTop    = UDim.new(0, 7)
    pad.PaddingBottom = UDim.new(0, 7)
    pad.PaddingLeft   = UDim.new(0, 16)
    pad.PaddingRight  = UDim.new(0, 14)
    pad.Parent = ListWrap

    local olList = Instance.new("UIListLayout")
    olList.SortOrder = Enum.SortOrder.LayoutOrder
    olList.Padding = UDim.new(0, 3)
    olList.Parent = ListWrap

    local function mkOverlayRow(order, name, text)
        local l = mkL(ListWrap, text, UDim2.new(0, 0, 0, 17), nil, "Text", 12, FK.Bold, name, Enum.TextXAlignment.Left, 42)
        l.AutomaticSize = Enum.AutomaticSize.X
        l.LayoutOrder = order
        l.Visible = false
        return l
    end

    local labels = {
        fps  = mkOverlayRow(1, "olFPS",  "FPS   --"),
        ping = mkOverlayRow(2, "olPing", "PING  --"),
        plrs = mkOverlayRow(3, "olPlrs", "PLRS  --"),
        game = mkOverlayRow(4, "olGame", "GAME  Loading..."),
        pos  = mkOverlayRow(5, "olPos",  "POS   0, 0, 0"),
        spd  = mkOverlayRow(6, "olSpd",  "SPD   0.0 st/s"),
        time = mkOverlayRow(7, "olTime", "TIME  00:00"),
    }

    local flags = {
        fps  = false,
        ping = false,
        plrs = false,
        game = false,
        pos  = false,
        spd  = false,
        time = false,
    }

    local corner = 1 -- 1 TL, 2 TR, 3 BL, 4 BR
    local startTick = tick()
    local telemConn = nil

    local function refreshLayout()
        local anyVisible = false
        for k, lbl in pairs(labels) do
            lbl.Visible = flags[k] == true
            if flags[k] then anyVisible = true end
        end
        Root.Visible = anyVisible

        local align = Enum.TextXAlignment.Left
        local hAlign = Enum.HorizontalAlignment.Left
        local anchor = Vector2.new(0, 0)
        local pos = UDim2.new(0, 16, 0, 16)

        if corner == 2 then
            align = Enum.TextXAlignment.Right
            hAlign = Enum.HorizontalAlignment.Right
            anchor = Vector2.new(1, 0)
            pos = UDim2.new(1, -16, 0, 16)
        elseif corner == 3 then
            anchor = Vector2.new(0, 1)
            pos = UDim2.new(0, 16, 1, -16)
        elseif corner == 4 then
            align = Enum.TextXAlignment.Right
            hAlign = Enum.HorizontalAlignment.Right
            anchor = Vector2.new(1, 1)
            pos = UDim2.new(1, -16, 1, -16)
        end

        Root.AnchorPoint = anchor
        tw(Root, { Position = pos }, 0.22, Enum.EasingStyle.Quint)
        olList.HorizontalAlignment = hAlign
        for _, lbl in pairs(labels) do
            lbl.TextXAlignment = align
        end

        local needTelem = flags.pos or flags.spd or flags.time
        if needTelem and not telemConn then
            local nextUpd = 0
            telemConn = RUN.Heartbeat:Connect(function()
                if Env.IsUnloaded() then return end
                local now = tick()
                if now < nextUpd then return end
                nextUpd = now + 0.1

                if flags.pos or flags.spd then
                    local lp = Players.LocalPlayer
                    local char = lp and lp.Character
                    local hrp = char and (char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart)
                    if hrp then
                        if flags.pos then
                            local p = hrp.Position
                            labels.pos.Text = string.format("POS   %.0f, %.0f, %.0f", p.X, p.Y, p.Z)
                        end
                        if flags.spd then
                            local v = 0
                            pcall(function() v = hrp.AssemblyLinearVelocity.Magnitude end)
                            if v == 0 then pcall(function() v = hrp.Velocity.Magnitude end) end
                            labels.spd.Text = string.format("SPD   %.1f st/s", v)
                        end
                    end
                end

                if flags.time then
                    local elapsed = math.floor(now - startTick)
                    local mins = math.floor(elapsed / 60)
                    local secs = elapsed % 60
                    labels.time.Text = string.format("TIME  %02d:%02d", mins, secs)
                end
            end)
        elseif not needTelem and telemConn then
            telemConn:Disconnect()
            telemConn = nil
        end
    end

    function Overlay.SetVisible(key, enabled)
        if flags[key] == nil then return end
        flags[key] = enabled == true
        refreshLayout()
    end

    function Overlay.CycleCorner()
        corner = (corner % 4) + 1
        refreshLayout()
        return corner
    end

    function Overlay.UpdateText(key, text)
        local lbl = labels[key]
        if lbl then
            lbl.Text = text
        end
    end

    -- ── Keystrokes HUD ───────────────────────────────────────────────
    local KSRoot = mkF(Env.SG, UDim2.new(0, 144, 0, 118), UDim2.new(0, 18, 1, -142), "OverlayBg", "BstlarKeystrokes", 41)
    KSRoot.BackgroundTransparency = 0.22
    KSRoot.Visible = false
    rnd(KSRoot, 10)
    strk(KSRoot, "BorderHov", 1)

    local function mkKeyTile(txt, sz, pos)
        local k = mkF(KSRoot, sz, pos, "Card", "Key_" .. txt, 42)
        rnd(k, 7)
        local st = strk(k, "Border", 1)
        local lb = mkL(k, txt, UDim2.new(1, 0, 1, 0), nil, "Text", 12, FK.Black, "Lbl", Enum.TextXAlignment.Center, 43)
        return { frame = k, stroke = st, label = lb }
    end

    local ksTiles = {
        [Enum.KeyCode.W]     = mkKeyTile("W", UDim2.new(0, 40, 0, 34), UDim2.new(0, 52, 0, 8)),
        [Enum.KeyCode.A]     = mkKeyTile("A", UDim2.new(0, 40, 0, 34), UDim2.new(0, 8,  0, 46)),
        [Enum.KeyCode.S]     = mkKeyTile("S", UDim2.new(0, 40, 0, 34), UDim2.new(0, 52, 0, 46)),
        [Enum.KeyCode.D]     = mkKeyTile("D", UDim2.new(0, 40, 0, 34), UDim2.new(0, 96, 0, 46)),
        [Enum.KeyCode.Space] = mkKeyTile("SPACE", UDim2.new(0, 128, 0, 26), UDim2.new(0, 8, 0, 84)),
    }

    local ksEnabled = false
    local ksConn = nil

    local ksD, ksDS, ksWS = false, nil, nil
    KSRoot.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 then
            ksD = true; ksDS = i.Position; ksWS = KSRoot.Position
        end
    end)
    Env.TrackConn(UIS.InputChanged:Connect(function(i)
        if ksD and i.UserInputType == Enum.UserInputType.MouseMovement then
            local d = i.Position - ksDS
            KSRoot.Position = UDim2.new(ksWS.X.Scale, ksWS.X.Offset + d.X, ksWS.Y.Scale, ksWS.Y.Offset + d.Y)
        end
    end))
    Env.TrackConn(UIS.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 then ksD = false end
    end))

    function Overlay.SetKeystrokesEnabled(on)
        ksEnabled = on == true
        KSRoot.Visible = ksEnabled
        if ksEnabled and not ksConn then
            ksConn = RUN.RenderStepped:Connect(function()
                if not ksEnabled or Env.IsUnloaded() then return end
                for code, tile in pairs(ksTiles) do
                    local down = UIS:IsKeyDown(code)
                    tile.frame.BackgroundColor3 = down and C.AccentBrt or C.Card
                    tile.stroke.Color = down and C.AccentGlow or C.Border
                    tile.label.TextColor3 = down and C.White or C.Text
                end
            end)
        elseif not ksEnabled and ksConn then
            ksConn:Disconnect()
            ksConn = nil
        end
    end

    -- ── Watermark Bar (External Style HUD) ───────────────────────────
    local WMRoot = mkF(Env.SG, UDim2.new(0, 0, 0, 28), UDim2.new(0, 16, 0, 14), "OverlayBg", "BstlarWatermark", 43)
    WMRoot.BackgroundTransparency = 0.14
    WMRoot.AutomaticSize = Enum.AutomaticSize.X
    WMRoot.Visible = false
    rnd(WMRoot, 8)
    strk(WMRoot, "WinEdge", 1.2)

    local WMStrip = mkF(WMRoot, UDim2.new(1, 0, 0, 2), UDim2.new(0, 0, 0, 0), "AccentBrt", "WMStrip", 44)
    local WMLbl = mkL(WMRoot, "BstlarGui v1.2  |  -- FPS  |  -- ms", UDim2.new(0, 0, 1, 0), UDim2.new(0, 0, 0, 1), "Text", 11, FK.Bold, "WMLbl", Enum.TextXAlignment.Center, 44)
    WMLbl.AutomaticSize = Enum.AutomaticSize.X
    local wmPad = Instance.new("UIPadding", WMLbl)
    wmPad.PaddingLeft = UDim.new(0, 12)
    wmPad.PaddingRight = UDim.new(0, 12)

    local wmEnabled = false
    local wmConn = nil
    local wmFpsCount = 0
    local wmLastTick = tick()

    function Overlay.SetWatermarkEnabled(on)
        wmEnabled = on == true
        WMRoot.Visible = wmEnabled
        if wmEnabled and not wmConn then
            wmFpsCount = 0
            wmLastTick = tick()
            wmConn = RUN.RenderStepped:Connect(function()
                if not wmEnabled or Env.IsUnloaded() then return end
                wmFpsCount = wmFpsCount + 1
                local now = tick()
                if now - wmLastTick >= 0.5 then
                    local fps = math.floor(wmFpsCount / (now - wmLastTick) + 0.5)
                    wmFpsCount = 0
                    wmLastTick = now
                    local pingMs = 0
                    pcall(function()
                        pingMs = math.floor(Env.Stats.Network.ServerStatsItem["Data Ping"]:GetValue())
                    end)
                    local clock = os.date("%H:%M:%S")
                    WMLbl.Text = string.format("BstlarGui v1.2  |  %d FPS  |  %d ms  |  %s", fps, pingMs, clock)
                end
            end)
        elseif not wmEnabled and wmConn then
            wmConn:Disconnect()
            wmConn = nil
        end
    end

    Themes.OnChange(function(_, glassAlpha)
        Root.BackgroundTransparency   = math.clamp(0.14 + (glassAlpha or 0) * 0.4, 0.08, 0.45)
        KSRoot.BackgroundTransparency = math.clamp(0.22 + (glassAlpha or 0) * 0.35, 0.1, 0.5)
        WMRoot.BackgroundTransparency = math.clamp(0.14 + (glassAlpha or 0) * 0.4, 0.08, 0.45)
    end)

    Env.OnUnload(function()
        if telemConn then telemConn:Disconnect(); telemConn = nil end
        if ksConn    then ksConn:Disconnect();    ksConn    = nil end
        if wmConn    then wmConn:Disconnect();    wmConn    = nil end
    end)

    return Overlay
end

__modules["ui/primitives"] = function()
    -- Low-level UI primitives, typography, tween helpers, and subtle surface polish

    local Env    = __require("core/env")
    local Themes = __require("ui/themes")

    local TS = Env.TS
    local C  = Themes.C

    local Primitives = {}

    Primitives.FK = {
        Black = Enum.Font.GothamBlack,
        Bold  = Enum.Font.GothamBold,
        Med   = Enum.Font.GothamMedium,
        Reg   = Enum.Font.Gotham,
    }

    function Primitives.tw(obj, props, dur, style, dir)
        if not obj or not obj.Parent then return nil end
        local t = TS:Create(
            obj,
            TweenInfo.new(dur or 0.18, style or Enum.EasingStyle.Quart, dir or Enum.EasingDirection.Out),
            props
        )
        t:Play()
        return t
    end

    function Primitives.rnd(obj, radius)
        local c = Instance.new("UICorner")
        c.CornerRadius = UDim.new(0, radius or 8)
        c.Parent = obj
        return c
    end

    function Primitives.strk(obj, colorKeyOrColor, px, mode)
        local s = Instance.new("UIStroke")
        s.Thickness = px or 1
        s.ApplyStrokeMode = mode or Enum.ApplyStrokeMode.Border
        if type(colorKeyOrColor) == "string" then
            Themes.Bind(s, "Color", colorKeyOrColor)
        else
            s.Color = colorKeyOrColor or C.Border
        end
        s.Parent = obj
        return s
    end

    function Primitives.mkF(par, sz, pos, colorKeyOrColor, nm, zi)
        local f = Instance.new("Frame")
        f.Size = sz
        f.Position = pos or UDim2.new(0, 0, 0, 0)
        f.BackgroundTransparency = 0
        f.BorderSizePixel = 0
        f.Name = nm or "F"
        if zi then f.ZIndex = zi end
        if type(colorKeyOrColor) == "string" then
            Themes.Bind(f, "BackgroundColor3", colorKeyOrColor)
        else
            f.BackgroundColor3 = colorKeyOrColor or C.Card
        end
        f.Parent = par
        return f
    end

    function Primitives.mkL(par, txt, sz, pos, colorKeyOrColor, fs, fnt, nm, xa, zi)
        local l = Instance.new("TextLabel")
        l.Size = sz
        l.Position = pos or UDim2.new(0, 0, 0, 0)
        l.BackgroundTransparency = 1
        l.Text = txt or ""
        l.TextSize = fs or 13
        l.Font = fnt or Primitives.FK.Reg
        l.TextXAlignment = xa or Enum.TextXAlignment.Left
        l.RichText = false
        l.Name = nm or "L"
        if zi then l.ZIndex = zi end
        if type(colorKeyOrColor) == "string" then
            Themes.Bind(l, "TextColor3", colorKeyOrColor)
        else
            l.TextColor3 = colorKeyOrColor or C.Text
        end
        l.Parent = par
        return l
    end

    function Primitives.mkB(par, txt, sz, pos, colorKeyOrColor, nm, zi)
        local b = Instance.new("TextButton")
        b.Size = sz
        b.Position = pos or UDim2.new(0, 0, 0, 0)
        b.BackgroundTransparency = 0
        b.Text = txt or ""
        b.TextSize = 13
        b.Font = Primitives.FK.Med
        b.BorderSizePixel = 0
        b.AutoButtonColor = false
        b.Name = nm or "B"
        if zi then b.ZIndex = zi end
        Themes.Bind(b, "TextColor3", "Text")
        if type(colorKeyOrColor) == "string" then
            Themes.Bind(b, "BackgroundColor3", colorKeyOrColor)
        else
            b.BackgroundColor3 = colorKeyOrColor or C.Card
        end
        b.Parent = par
        return b
    end

    function Primitives.mkList(par, gap)
        local l = Instance.new("UIListLayout")
        l.Padding = UDim.new(0, gap or 6)
        l.FillDirection = Enum.FillDirection.Vertical
        l.SortOrder = Enum.SortOrder.LayoutOrder
        l.Parent = par
        return l
    end

    function Primitives.mkPad(par, t, l2, r, b2)
        local p = Instance.new("UIPadding")
        p.PaddingTop    = UDim.new(0, t  or 0)
        p.PaddingLeft   = UDim.new(0, l2 or 0)
        p.PaddingRight  = UDim.new(0, r  or 0)
        p.PaddingBottom = UDim.new(0, b2 or 0)
        p.Parent = par
        return p
    end

    -- Subtle vertical sheen on dark cards so surfaces have depth without noise
    function Primitives.addSheen(obj)
        local g = Instance.new("UIGradient")
        g.Rotation = 90
        g.Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
            ColorSequenceKeypoint.new(1, Color3.fromRGB(235, 235, 242)),
        })
        g.Parent = obj
        return g
    end

    return Primitives
end

__modules["ui/radar"] = function()
    -- Live draggable 2D Minimap Radar HUD for Players & Monsters

    local Env        = __require("core/env")
    local Waypoints  = __require("core/waypoints")
    local Themes     = __require("ui/themes")
    local Primitives = __require("ui/primitives")

    local UIS     = Env.UIS
    local RUN     = Env.RUN
    local Players = Env.Players
    local SG      = Env.SG
    local C       = Themes.C
    local FK      = Primitives.FK
    local tw      = Primitives.tw
    local rnd     = Primitives.rnd
    local strk    = Primitives.strk
    local mkF     = Primitives.mkF
    local mkL     = Primitives.mkL

    local Radar = {}

    local cfg = {
        enabled       = false,
        size          = 184,
        range         = 250,
        blipScale     = 1.0,
        showPlayers   = true,
        showMonsters  = true,
        showWaypoints = true,
        showNames     = true,
        teamColors    = true,
        rotateWithCam = true,
        squareMode    = false,
        sweepEnabled  = true,
    }

    local monsterCheckFn = nil
    local radarConn      = nil
    local sweepAngle     = 0

    -- ── Root Container ───────────────────────────────────────────────
    local Root = mkF(SG, UDim2.new(0, cfg.size, 0, cfg.size), UDim2.new(1, -(cfg.size + 20), 0, 18), "OverlayBg", "BstlarRadar", 42)
    Root.BackgroundTransparency = 0.16
    Root.ClipsDescendants = true
    Root.Visible = false
    local rootCorner = rnd(Root, cfg.size / 2)
    local rootStroke = strk(Root, "WinEdge", 1.8)

    -- Inner ring (50% range)
    local InnerRing = mkF(Root, UDim2.new(0.5, 0, 0.5, 0), UDim2.new(0.25, 0, 0.25, 0), "Sep", "InnerRing", 43)
    InnerRing.BackgroundTransparency = 1
    local innerCorner = rnd(InnerRing, cfg.size / 4)
    local innerStroke = strk(InnerRing, "Border", 1)
    innerStroke.Transparency = 0.45

    -- Outer ring (85% range)
    local OuterRing = mkF(Root, UDim2.new(0.84, 0, 0.84, 0), UDim2.new(0.08, 0, 0.08, 0), "Sep", "OuterRing", 43)
    OuterRing.BackgroundTransparency = 1
    local outerCorner = rnd(OuterRing, cfg.size / 2)
    local outerStroke = strk(OuterRing, "Border", 1)
    outerStroke.Transparency = 0.6

    -- Crosshair axes
    local AxisH = mkF(Root, UDim2.new(1, -16, 0, 1), UDim2.new(0, 8, 0.5, 0), "Sep", "AxisH", 43)
    AxisH.BackgroundTransparency = 0.55
    local AxisV = mkF(Root, UDim2.new(0, 1, 1, -16), UDim2.new(0.5, 0, 0, 8), "Sep", "AxisV", 43)
    AxisV.BackgroundTransparency = 0.55

    -- Rotating sweep line (pivoted at center)
    local SweepPivot = Instance.new("Frame")
    SweepPivot.Name = "SweepPivot"
    SweepPivot.Size = UDim2.new(0, 0, 0, 0)
    SweepPivot.Position = UDim2.new(0.5, 0, 0.5, 0)
    SweepPivot.BackgroundTransparency = 1
    SweepPivot.ZIndex = 44
    SweepPivot.Parent = Root

    local SweepArm = mkF(SweepPivot, UDim2.new(0, 2, 0, cfg.size * 0.48), UDim2.new(0, -1, 0, -(cfg.size * 0.48)), "AccentBrt", "SweepArm", 44)
    SweepArm.BackgroundTransparency = 0.45
    local sweepGrad = Instance.new("UIGradient", SweepArm)
    sweepGrad.Rotation = 90
    sweepGrad.Transparency = NumberSequence.new({
        NumberSequenceKeypoint.new(0, 0.85),
        NumberSequenceKeypoint.new(1, 0.15),
    })

    -- View cone lines (two subtle rays from center indicating FOV)
    local ConePivot = Instance.new("Frame")
    ConePivot.Name = "ConePivot"
    ConePivot.Size = UDim2.new(0, 0, 0, 0)
    ConePivot.Position = UDim2.new(0.5, 0, 0.5, 0)
    ConePivot.BackgroundTransparency = 1
    ConePivot.ZIndex = 44
    ConePivot.Parent = Root

    local function mkConeRay(rotDeg, name)
        local holder = Instance.new("Frame")
        holder.Name = name
        holder.Size = UDim2.new(0, 0, 0, 0)
        holder.Position = UDim2.new(0, 0, 0, 0)
        holder.Rotation = rotDeg
        holder.BackgroundTransparency = 1
        holder.ZIndex = 44
        holder.Parent = ConePivot

        local line = mkF(holder, UDim2.new(0, 1, 0, cfg.size * 0.44), UDim2.new(0, 0, 0, -(cfg.size * 0.44)), "AccentGlow", "Ray", 44)
        line.BackgroundTransparency = 0.55
        return line
    end

    local coneRayL = mkConeRay(-32, "ConeL")
    local coneRayR = mkConeRay(32, "ConeR")

    -- LocalPlayer center dot
    local SelfDot = mkF(Root, UDim2.new(0, 8, 0, 8), UDim2.new(0.5, -4, 0.5, -4), "White", "SelfDot", 47)
    rnd(SelfDot, 4)
    strk(SelfDot, "AccentBrt", 1.5)

    -- Cardinal N indicator
    local NorthLbl = mkL(Root, "N", UDim2.new(0, 16, 0, 14), UDim2.new(0.5, -8, 0, 4), "AccentBrt", 10, FK.Black, "NorthLbl", Enum.TextXAlignment.Center, 48)

    -- Bottom readout pill (Range & Entity count)
    local InfoLbl = mkL(Root, "250st", UDim2.new(0, 86, 0, 14), UDim2.new(0.5, -43, 1, -18), "TextSub", 9, FK.Bold, "InfoLbl", Enum.TextXAlignment.Center, 48)

    -- Blip layer
    local BlipLayer = Instance.new("Frame")
    BlipLayer.Name = "BlipLayer"
    BlipLayer.Size = UDim2.new(1, 0, 1, 0)
    BlipLayer.BackgroundTransparency = 1
    BlipLayer.ZIndex = 46
    BlipLayer.Parent = Root

    local blipPool = {}
    local activeBlips = 0

    local function getBlip(index)
        local entry = blipPool[index]
        if entry then
            entry.root.Visible = true
            return entry
        end

        local holder = Instance.new("Frame")
        holder.Name = "Blip_" .. tostring(index)
        holder.Size = UDim2.new(0, 8, 0, 8)
        holder.AnchorPoint = Vector2.new(0.5, 0.5)
        holder.BackgroundColor3 = Color3.fromRGB(0, 145, 255)
        holder.BorderSizePixel = 0
        holder.ZIndex = 46
        holder.Parent = BlipLayer
        local corner = rnd(holder, 8)
        local hStroke = Instance.new("UIStroke")
        hStroke.Thickness = 1
        hStroke.Color = Color3.fromRGB(10, 10, 18)
        hStroke.Parent = holder

        local letterLbl = Instance.new("TextLabel")
        letterLbl.Name = "Letter"
        letterLbl.Size = UDim2.new(1, 0, 1, 0)
        letterLbl.BackgroundTransparency = 1
        letterLbl.Text = ""
        letterLbl.TextSize = 9
        letterLbl.Font = FK.Black
        letterLbl.TextColor3 = Color3.fromRGB(14, 12, 22)
        letterLbl.TextXAlignment = Enum.TextXAlignment.Center
        letterLbl.TextYAlignment = Enum.TextYAlignment.Center
        letterLbl.Visible = false
        letterLbl.ZIndex = 47
        letterLbl.Parent = holder

        local nameLbl = Instance.new("TextLabel")
        nameLbl.Name = "Lbl"
        nameLbl.Size = UDim2.new(0, 116, 0, 12)
        nameLbl.Position = UDim2.new(0.5, -58, 1, 1)
        nameLbl.BackgroundTransparency = 1
        nameLbl.Text = ""
        nameLbl.TextSize = 9
        nameLbl.Font = FK.Bold
        nameLbl.TextColor3 = Color3.fromRGB(238, 238, 250)
        nameLbl.TextStrokeTransparency = 0.35
        nameLbl.TextXAlignment = Enum.TextXAlignment.Center
        nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
        nameLbl.ZIndex = 47
        nameLbl.Parent = holder

        local elevLbl = Instance.new("TextLabel")
        elevLbl.Name = "Elev"
        elevLbl.Size = UDim2.new(0, 14, 0, 10)
        elevLbl.Position = UDim2.new(1, 1, 0.5, -5)
        elevLbl.BackgroundTransparency = 1
        elevLbl.Text = ""
        elevLbl.TextSize = 9
        elevLbl.Font = FK.Black
        elevLbl.TextColor3 = Color3.fromRGB(255, 255, 255)
        elevLbl.TextStrokeTransparency = 0.3
        elevLbl.ZIndex = 47
        elevLbl.Parent = holder

        entry = {
            root      = holder,
            corner    = corner,
            stroke    = hStroke,
            letterLbl = letterLbl,
            nameLbl   = nameLbl,
            elevLbl   = elevLbl,
        }
        blipPool[index] = entry
        return entry
    end

    local function hideUnusedBlips(usedCount)
        for i = usedCount + 1, #blipPool do
            blipPool[i].root.Visible = false
        end
    end

    -- ── Drag Support ─────────────────────────────────────────────────
    local dragging, dragStart, startPos = false, nil, nil
    Root.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging = true
            dragStart = i.Position
            startPos = Root.Position
        end
    end)
    Env.TrackConn(UIS.InputChanged:Connect(function(i)
        if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then
            local d = i.Position - dragStart
            Root.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end))
    Env.TrackConn(UIS.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging = false
        end
    end))

    -- ── Geometry Refresh ─────────────────────────────────────────────
    local function applyShapeAndSize()
        local s = cfg.size
        Root.Size = UDim2.new(0, s, 0, s)
        local r = cfg.squareMode and 14 or math.floor(s / 2)
        rootCorner.CornerRadius = UDim.new(0, r)
        innerCorner.CornerRadius = UDim.new(0, cfg.squareMode and 8 or math.floor(s / 4))
        outerCorner.CornerRadius = UDim.new(0, cfg.squareMode and 12 or math.floor(s / 2))

        local armLen = math.floor(s * 0.46)
        SweepArm.Size = UDim2.new(0, 2, 0, armLen)
        SweepArm.Position = UDim2.new(0, -1, 0, -armLen)

        local rayLen = math.floor(s * 0.42)
        coneRayL.Size = UDim2.new(0, 1, 0, rayLen)
        coneRayL.Position = UDim2.new(0, 0, 0, -rayLen)
        coneRayR.Size = UDim2.new(0, 1, 0, rayLen)
        coneRayR.Position = UDim2.new(0, 0, 0, -rayLen)
    end

    -- ── Render Loop ──────────────────────────────────────────────────
    local monsterCache = {}
    local nextMonsterScan = 0

    local function updateRadar(dt)
        if not cfg.enabled or Env.IsUnloaded() then return end

        local cam = workspace.CurrentCamera
        local lp = Players.LocalPlayer
        local lChar = lp and lp.Character
        local lRoot = lChar and (lChar:FindFirstChild("HumanoidRootPart") or lChar.PrimaryPart)

        local centerPos
        local camYaw = 0

        if cam then
            local lv = cam.CFrame.LookVector
            camYaw = math.atan2(lv.X, -lv.Z) -- 0 when looking -Z (North)
            if lRoot then
                centerPos = lRoot.Position
            else
                centerPos = cam.CFrame.Position
            end
        end

        if not centerPos then
            hideUnusedBlips(0)
            return
        end

        -- Sweep animation
        SweepPivot.Visible = cfg.sweepEnabled
        if cfg.sweepEnabled then
            sweepAngle = (sweepAngle + (dt or 0.016) * 140) % 360
            SweepPivot.Rotation = sweepAngle
        end

        local half = cfg.size * 0.5
        local maxPx = half - 10
        local cosA, sinA

        if cfg.rotateWithCam then
            -- Rotate world relative to camera yaw so camera LookVector points UP
            cosA = math.cos(-camYaw)
            sinA = math.sin(-camYaw)
            ConePivot.Rotation = 0
            -- Position N label on the perimeter pointing world North (-Z)
            local nAngle = -camYaw
            local nR = half - 12
            local nx = half + math.sin(nAngle) * nR
            local ny = half - math.cos(nAngle) * nR
            NorthLbl.Position = UDim2.new(0, nx - 8, 0, ny - 7)
        else
            cosA = 1
            sinA = 0
            ConePivot.Rotation = math.deg(camYaw)
            NorthLbl.Position = UDim2.new(0.5, -8, 0, 4)
        end

        local used = 0
        local blipPx = math.floor(7 * cfg.blipScale + 0.5)

        local function plotPoint(worldPos, color, labelText, opts)
            opts = opts or {}
            local isWaypoint = opts.isWaypoint == true
            local dx = worldPos.X - centerPos.X
            local dz = worldPos.Z - centerPos.Z
            local dy = worldPos.Y - centerPos.Y

            -- Map world (dx, dz) where -Z is North (up) and +X is East (right)
            local rx, rz
            if cfg.rotateWithCam then
                rx = dx * cosA - dz * sinA
                rz = dx * sinA + dz * cosA
            else
                rx = dx
                rz = dz
            end

            local flatDist = math.sqrt(rx * rx + rz * rz)
            local norm = flatDist / math.max(cfg.range, 1)
            local clamped = false
            if norm > 1 then
                norm = 1
                clamped = true
            end

            local pxX = half + (rx / math.max(flatDist, 0.001)) * norm * maxPx
            local pxY = half + (rz / math.max(flatDist, 0.001)) * norm * maxPx
            if flatDist < 0.001 then
                pxX, pxY = half, half
            end

            used = used + 1
            local b = getBlip(used)
            local sz
            if isWaypoint then
                sz = math.max(12, math.floor(13 * cfg.blipScale + 0.5))
                b.corner.CornerRadius = UDim.new(0, 4)
                b.root.BackgroundTransparency = clamped and 0.16 or 0
                b.letterLbl.Visible = true
                b.letterLbl.Text = opts.letter or "W"
                b.letterLbl.TextSize = math.max(8, math.floor(sz * 0.68))
            else
                sz = clamped and math.max(5, blipPx - 2) or blipPx
                b.corner.CornerRadius = UDim.new(0, 8)
                b.root.BackgroundTransparency = clamped and 0.35 or 0
                b.letterLbl.Visible = false
            end
            b.root.Size = UDim2.new(0, sz, 0, sz)
            b.root.Position = UDim2.new(0, pxX, 0, pxY)
            b.root.BackgroundColor3 = color

            if cfg.showNames and labelText and (isWaypoint or not clamped) then
                b.nameLbl.Visible = true
                b.nameLbl.Text = labelText
            else
                b.nameLbl.Visible = false
            end

            if math.abs(dy) > 10 then
                b.elevLbl.Visible = true
                b.elevLbl.Text = dy > 0 and "+" or "-"
                b.elevLbl.TextColor3 = dy > 0 and Color3.fromRGB(140, 240, 175) or Color3.fromRGB(255, 160, 130)
            else
                b.elevLbl.Visible = false
            end
        end

        -- Plot players
        if cfg.showPlayers then
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= lp and p.Character then
                    local hrp = p.Character:FindFirstChild("HumanoidRootPart") or p.Character.PrimaryPart
                    local hum = p.Character:FindFirstChildOfClass("Humanoid")
                    if hrp and (not hum or hum.Health > 0) then
                        local col = Color3.fromRGB(56, 189, 248)
                        if cfg.teamColors and p.Team and p.TeamColor then
                            col = p.TeamColor.Color
                        end
                        plotPoint(hrp.Position, col, p.DisplayName or p.Name)
                    end
                end
            end
        end

        -- Plot monsters (scan workspace periodically to stay fast)
        if cfg.showMonsters and monsterCheckFn then
            local now = tick()
            if now >= nextMonsterScan then
                nextMonsterScan = now + 1.5
                table.clear(monsterCache)
                for _, v in ipairs(workspace:GetDescendants()) do
                    if v:IsA("Model") and not Players:GetPlayerFromCharacter(v) and monsterCheckFn(v) then
                        table.insert(monsterCache, v)
                    end
                end
            end
            for _, m in ipairs(monsterCache) do
                if m and m.Parent then
                    local hrp = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart or m:FindFirstChildWhichIsA("BasePart")
                    local hum = m:FindFirstChildOfClass("Humanoid")
                    if hrp and (not hum or hum.Health > 0) then
                        plotPoint(hrp.Position, Color3.fromRGB(244, 63, 94), m.Name)
                    end
                end
            end
        end

        -- Plot saved waypoints
        if cfg.showWaypoints then
            for _, wp in ipairs(Waypoints.GetAll()) do
                local dist = (wp.pos - centerPos).Magnitude
                local wpLabel = string.format("%s · %.0fst", wp.shortName, dist)
                plotPoint(wp.pos, wp.color, wpLabel, {
                    isWaypoint = true,
                    letter     = wp.letter,
                })
            end
        end

        activeBlips = used
        hideUnusedBlips(used)
        InfoLbl.Text = string.format("%dst  (%d)", cfg.range, activeBlips)
    end

    -- ── Public API ───────────────────────────────────────────────────
    function Radar.SetEnabled(on)
        cfg.enabled = on == true
        Root.Visible = cfg.enabled
        if cfg.enabled then
            applyShapeAndSize()
            if not radarConn then
                radarConn = RUN.RenderStepped:Connect(updateRadar)
            end
        else
            if radarConn then
                radarConn:Disconnect()
                radarConn = nil
            end
            hideUnusedBlips(0)
        end
    end

    function Radar.SetSize(px)
        cfg.size = math.clamp(math.floor(px or 184), 120, 320)
        applyShapeAndSize()
    end

    function Radar.SetRange(studs)
        cfg.range = math.clamp(math.floor(studs or 250), 40, 1500)
    end

    function Radar.SetBlipScale(scale)
        cfg.blipScale = math.clamp(scale or 1, 0.5, 2.2)
    end

    function Radar.SetShowPlayers(on)
        cfg.showPlayers = on == true
    end

    function Radar.SetShowMonsters(on)
        cfg.showMonsters = on == true
    end

    function Radar.SetShowWaypoints(on)
        cfg.showWaypoints = on == true
    end

    function Radar.SetShowNames(on)
        cfg.showNames = on == true
    end

    function Radar.SetTeamColors(on)
        cfg.teamColors = on == true
    end

    function Radar.SetRotateWithCam(on)
        cfg.rotateWithCam = on == true
    end

    function Radar.SetSquareMode(on)
        cfg.squareMode = on == true
        applyShapeAndSize()
    end

    function Radar.SetSweepEnabled(on)
        cfg.sweepEnabled = on == true
    end

    function Radar.SetMonsterCheck(fn)
        monsterCheckFn = fn
    end

    function Radar.ResetPosition()
        tw(Root, { Position = UDim2.new(1, -(cfg.size + 20), 0, 18) }, 0.25, Enum.EasingStyle.Quint)
    end

    Themes.OnChange(function(_, glassAlpha)
        Root.BackgroundTransparency = math.clamp(0.16 + (glassAlpha or 0) * 0.35, 0.08, 0.48)
    end)

    Env.OnUnload(function()
        cfg.enabled = false
        if radarConn then
            radarConn:Disconnect()
            radarConn = nil
        end
        pcall(function()
            if Root and Root.Parent then Root:Destroy() end
        end)
    end)

    return Radar
end

__modules["ui/themes"] = function()
    -- Reactive Theme Engine with curated presets, live hue shifting, and glass mode

    local Env = __require("core/env")
    local TS  = Env.TS

    local Themes = {}

    Themes.Presets = {
        ["Obsidian Violet"] = {
            WinBg      = Color3.fromRGB(13,  11,  20),
            TitleBg    = Color3.fromRGB(18,  15,  28),
            SideBG     = Color3.fromRGB(16,  13,  25),
            BodyBg     = Color3.fromRGB(20,  17,  32),
            Card       = Color3.fromRGB(27,  23,  43),
            CardHov    = Color3.fromRGB(36,  31,  56),
            CardActive = Color3.fromRGB(34,  27,  58),
            TabActive  = Color3.fromRGB(35,  27,  58),
            InputBg    = Color3.fromRGB(15,  12,  24),
            Accent     = Color3.fromRGB(124,  77, 255),
            AccentBrt  = Color3.fromRGB(168, 130, 255),
            AccentMid  = Color3.fromRGB(142,  98, 255),
            AccentDim  = Color3.fromRGB( 68,  45, 130),
            AccentGlow = Color3.fromRGB(194, 165, 255),
            Text       = Color3.fromRGB(242, 239, 255),
            TextSub    = Color3.fromRGB(154, 145, 178),
            TextDim    = Color3.fromRGB( 96,  88, 118),
            TogOn      = Color3.fromRGB(124,  77, 255),
            TogOff     = Color3.fromRGB( 45,  39,  66),
            TogKnob    = Color3.fromRGB(255, 255, 255),
            SldFill    = Color3.fromRGB(134,  88, 255),
            SldBg      = Color3.fromRGB( 17,  14,  28),
            Border     = Color3.fromRGB( 48,  40,  76),
            BorderHov  = Color3.fromRGB( 84,  66, 136),
            WinEdge    = Color3.fromRGB( 88,  58, 165),
            Sep        = Color3.fromRGB( 34,  28,  54),
            PillBg     = Color3.fromRGB( 16,  13,  26),
            OverlayBg  = Color3.fromRGB( 14,  12,  22),
            Success    = Color3.fromRGB( 52, 211, 153),
            Warning    = Color3.fromRGB(251, 191,  36),
            Danger     = Color3.fromRGB(244,  63,  94),
            Info       = Color3.fromRGB( 96, 165, 250),
            White      = Color3.fromRGB(255, 255, 255),
            Black      = Color3.fromRGB(  0,   0,   0),
            IsLight    = false,
            IsAero     = false,
        },
        ["Cyber Cyan"] = {
            WinBg      = Color3.fromRGB( 9,  14,  23),
            TitleBg    = Color3.fromRGB(13,  20,  32),
            SideBG     = Color3.fromRGB(11,  17,  28),
            BodyBg     = Color3.fromRGB(14,  21,  34),
            Card       = Color3.fromRGB(20,  30,  48),
            CardHov    = Color3.fromRGB(28,  41,  64),
            CardActive = Color3.fromRGB(22,  38,  62),
            TabActive  = Color3.fromRGB(21,  38,  62),
            InputBg    = Color3.fromRGB(10,  16,  27),
            Accent     = Color3.fromRGB( 14, 165, 233),
            AccentBrt  = Color3.fromRGB( 56, 189, 248),
            AccentMid  = Color3.fromRGB( 32, 178, 242),
            AccentDim  = Color3.fromRGB( 22,  82, 122),
            AccentGlow = Color3.fromRGB(125, 211, 252),
            Text       = Color3.fromRGB(236, 245, 255),
            TextSub    = Color3.fromRGB(142, 165, 192),
            TextDim    = Color3.fromRGB( 84, 105, 130),
            TogOn      = Color3.fromRGB( 14, 165, 233),
            TogOff     = Color3.fromRGB( 34,  48,  72),
            TogKnob    = Color3.fromRGB(255, 255, 255),
            SldFill    = Color3.fromRGB( 28, 174, 240),
            SldBg      = Color3.fromRGB( 12,  19,  32),
            Border     = Color3.fromRGB( 34,  50,  76),
            BorderHov  = Color3.fromRGB( 52,  92, 136),
            WinEdge    = Color3.fromRGB( 38, 120, 180),
            Sep        = Color3.fromRGB( 25,  37,  58),
            PillBg     = Color3.fromRGB( 11,  18,  29),
            OverlayBg  = Color3.fromRGB( 10,  16,  26),
            Success    = Color3.fromRGB( 52, 211, 153),
            Warning    = Color3.fromRGB(251, 191,  36),
            Danger     = Color3.fromRGB(244,  63,  94),
            Info       = Color3.fromRGB( 56, 189, 248),
            White      = Color3.fromRGB(255, 255, 255),
            Black      = Color3.fromRGB(  0,   0,   0),
            IsLight    = false,
            IsAero     = false,
        },
        ["Crimson Dusk"] = {
            WinBg      = Color3.fromRGB(18,  11,  14),
            TitleBg    = Color3.fromRGB(25,  15,  20),
            SideBG     = Color3.fromRGB(22,  13,  17),
            BodyBg     = Color3.fromRGB(27,  17,  22),
            Card       = Color3.fromRGB(36,  23,  30),
            CardHov    = Color3.fromRGB(48,  31,  40),
            CardActive = Color3.fromRGB(52,  24,  36),
            TabActive  = Color3.fromRGB(50,  24,  35),
            InputBg    = Color3.fromRGB(20,  12,  16),
            Accent     = Color3.fromRGB(225,  29,  72),
            AccentBrt  = Color3.fromRGB(251, 113, 133),
            AccentMid  = Color3.fromRGB(244,  63,  94),
            AccentDim  = Color3.fromRGB(122,  32,  56),
            AccentGlow = Color3.fromRGB(253, 164, 175),
            Text       = Color3.fromRGB(255, 240, 244),
            TextSub    = Color3.fromRGB(184, 146, 156),
            TextDim    = Color3.fromRGB(120,  86,  96),
            TogOn      = Color3.fromRGB(225,  29,  72),
            TogOff     = Color3.fromRGB( 58,  38,  48),
            TogKnob    = Color3.fromRGB(255, 255, 255),
            SldFill    = Color3.fromRGB(235,  48,  88),
            SldBg      = Color3.fromRGB( 22,  14,  18),
            Border     = Color3.fromRGB( 64,  38,  50),
            BorderHov  = Color3.fromRGB(124,  54,  78),
            WinEdge    = Color3.fromRGB(165,  42,  76),
            Sep        = Color3.fromRGB( 46,  28,  36),
            PillBg     = Color3.fromRGB( 22,  13,  17),
            OverlayBg  = Color3.fromRGB( 20,  12,  16),
            Success    = Color3.fromRGB( 52, 211, 153),
            Warning    = Color3.fromRGB(251, 191,  36),
            Danger     = Color3.fromRGB(251, 113, 133),
            Info       = Color3.fromRGB( 96, 165, 250),
            White      = Color3.fromRGB(255, 255, 255),
            Black      = Color3.fromRGB(  0,   0,   0),
            IsLight    = false,
            IsAero     = false,
        },
        ["Emerald Matrix"] = {
            WinBg      = Color3.fromRGB( 9,  16,  14),
            TitleBg    = Color3.fromRGB(13,  23,  20),
            SideBG     = Color3.fromRGB(11,  20,  17),
            BodyBg     = Color3.fromRGB(14,  25,  21),
            Card       = Color3.fromRGB(20,  36,  30),
            CardHov    = Color3.fromRGB(28,  48,  40),
            CardActive = Color3.fromRGB(20,  46,  36),
            TabActive  = Color3.fromRGB(20,  46,  36),
            InputBg    = Color3.fromRGB(10,  19,  16),
            Accent     = Color3.fromRGB( 16, 185, 129),
            AccentBrt  = Color3.fromRGB( 52, 211, 153),
            AccentMid  = Color3.fromRGB( 32, 198, 142),
            AccentDim  = Color3.fromRGB( 22,  94,  68),
            AccentGlow = Color3.fromRGB(110, 231, 183),
            Text       = Color3.fromRGB(236, 253, 245),
            TextSub    = Color3.fromRGB(142, 182, 165),
            TextDim    = Color3.fromRGB( 82, 118, 102),
            TogOn      = Color3.fromRGB( 16, 185, 129),
            TogOff     = Color3.fromRGB( 34,  56,  48),
            TogKnob    = Color3.fromRGB(255, 255, 255),
            SldFill    = Color3.fromRGB( 24, 194, 138),
            SldBg      = Color3.fromRGB( 12,  22,  18),
            Border     = Color3.fromRGB( 34,  58,  48),
            BorderHov  = Color3.fromRGB( 48, 108,  84),
            WinEdge    = Color3.fromRGB( 34, 136,  98),
            Sep        = Color3.fromRGB( 24,  44,  36),
            PillBg     = Color3.fromRGB( 11,  20,  17),
            OverlayBg  = Color3.fromRGB( 10,  18,  15),
            Success    = Color3.fromRGB( 52, 211, 153),
            Warning    = Color3.fromRGB(251, 191,  36),
            Danger     = Color3.fromRGB(244,  63,  94),
            Info       = Color3.fromRGB( 96, 165, 250),
            White      = Color3.fromRGB(255, 255, 255),
            Black      = Color3.fromRGB(  0,   0,   0),
            IsLight    = false,
            IsAero     = false,
        },
        ["Midnight Slate"] = {
            WinBg      = Color3.fromRGB(15,  17,  23),
            TitleBg    = Color3.fromRGB(20,  23,  31),
            SideBG     = Color3.fromRGB(18,  20,  27),
            BodyBg     = Color3.fromRGB(22,  25,  34),
            Card       = Color3.fromRGB(29,  33,  45),
            CardHov    = Color3.fromRGB(38,  43,  58),
            CardActive = Color3.fromRGB(36,  41,  64),
            TabActive  = Color3.fromRGB(37,  42,  65),
            InputBg    = Color3.fromRGB(16,  18,  25),
            Accent     = Color3.fromRGB( 99, 102, 241),
            AccentBrt  = Color3.fromRGB(129, 140, 248),
            AccentMid  = Color3.fromRGB(112, 120, 245),
            AccentDim  = Color3.fromRGB( 58,  62, 132),
            AccentGlow = Color3.fromRGB(165, 180, 252),
            Text       = Color3.fromRGB(241, 245, 249),
            TextSub    = Color3.fromRGB(148, 163, 184),
            TextDim    = Color3.fromRGB( 92, 104, 124),
            TogOn      = Color3.fromRGB( 99, 102, 241),
            TogOff     = Color3.fromRGB( 48,  54,  72),
            TogKnob    = Color3.fromRGB(255, 255, 255),
            SldFill    = Color3.fromRGB(110, 114, 244),
            SldBg      = Color3.fromRGB( 18,  20,  28),
            Border     = Color3.fromRGB( 46,  52,  70),
            BorderHov  = Color3.fromRGB( 84,  92, 136),
            WinEdge    = Color3.fromRGB( 76,  82, 165),
            Sep        = Color3.fromRGB( 35,  40,  54),
            PillBg     = Color3.fromRGB( 18,  20,  27),
            OverlayBg  = Color3.fromRGB( 15,  17,  24),
            Success    = Color3.fromRGB( 52, 211, 153),
            Warning    = Color3.fromRGB(251, 191,  36),
            Danger     = Color3.fromRGB(244,  63,  94),
            Info       = Color3.fromRGB( 96, 165, 250),
            White      = Color3.fromRGB(255, 255, 255),
            Black      = Color3.fromRGB(  0,   0,   0),
            IsLight    = false,
            IsAero     = false,
        },
        ["Frutiger Aero"] = {
            WinBg      = Color3.fromRGB(224, 240, 255),
            TitleBg    = Color3.fromRGB(238, 248, 255),
            SideBG     = Color3.fromRGB(218, 236, 252),
            BodyBg     = Color3.fromRGB(232, 244, 255),
            Card       = Color3.fromRGB(246, 251, 255),
            CardHov    = Color3.fromRGB(225, 240, 255),
            CardActive = Color3.fromRGB(205, 230, 255),
            TabActive  = Color3.fromRGB(198, 226, 255),
            InputBg    = Color3.fromRGB(255, 255, 255),
            Accent     = Color3.fromRGB( 37, 137, 245),
            AccentBrt  = Color3.fromRGB( 72, 168, 255),
            AccentMid  = Color3.fromRGB( 52, 152, 250),
            AccentDim  = Color3.fromRGB( 92, 148, 210),
            AccentGlow = Color3.fromRGB(135, 206, 255),
            Text       = Color3.fromRGB( 18,  38,  64),
            TextSub    = Color3.fromRGB( 68, 102, 138),
            TextDim    = Color3.fromRGB(115, 145, 175),
            TogOn      = Color3.fromRGB( 34, 197,  94),
            TogOff     = Color3.fromRGB(185, 206, 228),
            TogKnob    = Color3.fromRGB(255, 255, 255),
            SldFill    = Color3.fromRGB( 37, 137, 245),
            SldBg      = Color3.fromRGB(194, 216, 238),
            Border     = Color3.fromRGB(168, 200, 230),
            BorderHov  = Color3.fromRGB( 88, 158, 232),
            WinEdge    = Color3.fromRGB(110, 175, 240),
            Sep        = Color3.fromRGB(186, 214, 238),
            PillBg     = Color3.fromRGB(232, 244, 255),
            OverlayBg  = Color3.fromRGB(236, 247, 255),
            Success    = Color3.fromRGB( 22, 163,  74),
            Warning    = Color3.fromRGB(217, 119,   6),
            Danger     = Color3.fromRGB(220,  38,  38),
            Info       = Color3.fromRGB( 37,  99, 235),
            White      = Color3.fromRGB(255, 255, 255),
            Black      = Color3.fromRGB(  0,   0,   0),
            IsLight    = true,
            IsAero     = true,
        },
        ["Solar Amber"] = {
            WinBg      = Color3.fromRGB(19,  14,  10),
            TitleBg    = Color3.fromRGB(27,  20,  14),
            SideBG     = Color3.fromRGB(23,  17,  12),
            BodyBg     = Color3.fromRGB(28,  21,  15),
            Card       = Color3.fromRGB(38,  29,  20),
            CardHov    = Color3.fromRGB(50,  38,  26),
            CardActive = Color3.fromRGB(56,  40,  22),
            TabActive  = Color3.fromRGB(54,  38,  21),
            InputBg    = Color3.fromRGB(21,  16,  11),
            Accent     = Color3.fromRGB(245, 158,  11),
            AccentBrt  = Color3.fromRGB(251, 191,  36),
            AccentMid  = Color3.fromRGB(249, 174,  22),
            AccentDim  = Color3.fromRGB(132,  82,  14),
            AccentGlow = Color3.fromRGB(253, 224,  71),
            Text       = Color3.fromRGB(255, 248, 235),
            TextSub    = Color3.fromRGB(196, 174, 142),
            TextDim    = Color3.fromRGB(132, 112,  86),
            TogOn      = Color3.fromRGB(245, 158,  11),
            TogOff     = Color3.fromRGB( 60,  46,  32),
            TogKnob    = Color3.fromRGB(255, 255, 255),
            SldFill    = Color3.fromRGB(249, 174,  22),
            SldBg      = Color3.fromRGB( 24,  18,  13),
            Border     = Color3.fromRGB( 68,  52,  34),
            BorderHov  = Color3.fromRGB(148, 102,  38),
            WinEdge    = Color3.fromRGB(180, 118,  24),
            Sep        = Color3.fromRGB( 48,  36,  24),
            PillBg     = Color3.fromRGB( 24,  18,  12),
            OverlayBg  = Color3.fromRGB( 22,  16,  11),
            Success    = Color3.fromRGB( 52, 211, 153),
            Warning    = Color3.fromRGB(251, 191,  36),
            Danger     = Color3.fromRGB(244,  63,  94),
            Info       = Color3.fromRGB( 96, 165, 250),
            White      = Color3.fromRGB(255, 255, 255),
            Black      = Color3.fromRGB(  0,   0,   0),
            IsLight    = false,
            IsAero     = false,
        },
        ["Neon Synth"] = {
            WinBg      = Color3.fromRGB(14,  10,  24),
            TitleBg    = Color3.fromRGB(21,  14,  36),
            SideBG     = Color3.fromRGB(17,  12,  30),
            BodyBg     = Color3.fromRGB(22,  15,  38),
            Card       = Color3.fromRGB(32,  21,  54),
            CardHov    = Color3.fromRGB(44,  29,  72),
            CardActive = Color3.fromRGB(52,  26,  76),
            TabActive  = Color3.fromRGB(50,  25,  74),
            InputBg    = Color3.fromRGB(16,  11,  28),
            Accent     = Color3.fromRGB(236,  72, 153),
            AccentBrt  = Color3.fromRGB(244, 114, 182),
            AccentMid  = Color3.fromRGB(240,  92, 168),
            AccentDim  = Color3.fromRGB(124,  34,  86),
            AccentGlow = Color3.fromRGB(249, 168, 212),
            Text       = Color3.fromRGB(253, 242, 248),
            TextSub    = Color3.fromRGB(190, 154, 196),
            TextDim    = Color3.fromRGB(122,  90, 134),
            TogOn      = Color3.fromRGB(236,  72, 153),
            TogOff     = Color3.fromRGB( 58,  36,  78),
            TogKnob    = Color3.fromRGB(255, 255, 255),
            SldFill    = Color3.fromRGB(240,  92, 168),
            SldBg      = Color3.fromRGB( 20,  14,  34),
            Border     = Color3.fromRGB( 68,  42,  96),
            BorderHov  = Color3.fromRGB(154,  64, 146),
            WinEdge    = Color3.fromRGB(186,  62, 142),
            Sep        = Color3.fromRGB( 46,  28,  68),
            PillBg     = Color3.fromRGB( 18,  12,  32),
            OverlayBg  = Color3.fromRGB( 16,  11,  28),
            Success    = Color3.fromRGB( 52, 211, 153),
            Warning    = Color3.fromRGB(251, 191,  36),
            Danger     = Color3.fromRGB(244,  63,  94),
            Info       = Color3.fromRGB( 56, 189, 248),
            White      = Color3.fromRGB(255, 255, 255),
            Black      = Color3.fromRGB(  0,   0,   0),
            IsLight    = false,
            IsAero     = false,
        },
    }

    Themes.PresetOrder = {
        "Obsidian Violet",
        "Cyber Cyan",
        "Crimson Dusk",
        "Emerald Matrix",
        "Midnight Slate",
        "Solar Amber",
        "Neon Synth",
        "Frutiger Aero",
    }

    local currentPresetName = "Obsidian Violet"
    local currentGlassAlpha = 0

    -- Active mutable palette table
    local C = {}
    local basePreset = {}
    local function copyPresetToActive(name)
        local p = Themes.Presets[name] or Themes.Presets["Obsidian Violet"]
        currentPresetName = name
        for k, v in pairs(p) do
            C[k] = v
            basePreset[k] = v
        end
    end
    copyPresetToActive("Obsidian Violet")

    Themes.C = C

    local bindings  = {} -- { { obj = Instance, prop = string, key = string } }
    local listeners = {}
    local aeroGrads = {} -- tracked UIGradients created for Frutiger Aero

    function Themes.Bind(obj, prop, key)
        if not obj or not prop or not key then return end
        if C[key] ~= nil then
            pcall(function() obj[prop] = C[key] end)
        end
        table.insert(bindings, { obj = obj, prop = prop, key = key })
        return obj
    end

    function Themes.OnChange(fn)
        if type(fn) == "function" then
            table.insert(listeners, fn)
        end
    end

    function Themes.GetPresetName()
        return currentPresetName
    end

    function Themes.GetGlassAlpha()
        return currentGlassAlpha
    end

    local function clearAeroGradients()
        for _, g in ipairs(aeroGrads) do
            pcall(function() if g and g.Parent then g:Destroy() end end)
        end
        table.clear(aeroGrads)
    end

    local function addAeroGrad(target, kind)
        if not target or not target.Parent then return end
        local g = Instance.new("UIGradient")
        g.Name = "AeroGlossGradient"
        g.Rotation = 90
        if kind == "Title" then
            g.Color = ColorSequence.new({
                ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 255, 255)),
                ColorSequenceKeypoint.new(0.49, Color3.fromRGB(220, 238, 255)),
                ColorSequenceKeypoint.new(0.50, Color3.fromRGB(178, 214, 250)),
                ColorSequenceKeypoint.new(1.00, Color3.fromRGB(205, 230, 255)),
            })
        elseif kind == "Card" then
            g.Color = ColorSequence.new({
                ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 255, 255)),
                ColorSequenceKeypoint.new(0.48, Color3.fromRGB(242, 249, 255)),
                ColorSequenceKeypoint.new(0.50, Color3.fromRGB(226, 240, 255)),
                ColorSequenceKeypoint.new(1.00, Color3.fromRGB(240, 248, 255)),
            })
        else
            g.Color = ColorSequence.new({
                ColorSequenceKeypoint.new(0.00, Color3.fromRGB(234, 246, 255)),
                ColorSequenceKeypoint.new(1.00, Color3.fromRGB(196, 224, 250)),
            })
        end
        g.Parent = target
        table.insert(aeroGrads, g)
    end

    local aeroTargets = {}
    function Themes.RegisterAeroTarget(inst, kind)
        table.insert(aeroTargets, { inst = inst, kind = kind })
        if C.IsAero then
            addAeroGrad(inst, kind)
        end
    end

    local function flushBindings(animate)
        local alive = {}
        local ti = TweenInfo.new(0.22, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
        for _, b in ipairs(bindings) do
            if b.obj and b.obj.Parent then
                local targetCol = C[b.key]
                if targetCol ~= nil then
                    if animate and (b.prop == "BackgroundColor3" or b.prop == "Color" or b.prop == "TextColor3" or b.prop == "ImageColor3") then
                        pcall(function()
                            TS:Create(b.obj, ti, { [b.prop] = targetCol }):Play()
                        end)
                    else
                        pcall(function() b.obj[b.prop] = targetCol end)
                    end
                end
                table.insert(alive, b)
            end
        end
        bindings = alive

        clearAeroGradients()
        if C.IsAero then
            local aliveAero = {}
            for _, t in ipairs(aeroTargets) do
                if t.inst and t.inst.Parent then
                    addAeroGrad(t.inst, t.kind)
                    table.insert(aliveAero, t)
                end
            end
            aeroTargets = aliveAero
        end

        for _, fn in ipairs(listeners) do
            pcall(fn, C, currentGlassAlpha)
        end
    end

    function Themes.ApplyPreset(name)
        copyPresetToActive(name)
        if C.IsAero and currentGlassAlpha < 0.14 then
            currentGlassAlpha = 0.14
        elseif not C.IsAero and name ~= currentPresetName then
            -- keep user glass alpha unless aero forced it
        end
        flushBindings(true)
    end

    function Themes.ApplyHue(targetHue)
        local origAccent = basePreset.Accent
        local origHue = select(1, origAccent:ToHSV())
        local hueShift = targetHue - origHue

        for k, v in pairs(basePreset) do
            if typeof(v) == "Color3" and k ~= "White" and k ~= "Black" and k ~= "Success" and k ~= "Warning" and k ~= "Danger" and k ~= "Info" then
                local h, s, val = v:ToHSV()
                if s > 0.05 then
                    C[k] = Color3.fromHSV((h + hueShift) % 1, s, val)
                else
                    C[k] = v
                end
            end
        end
        flushBindings(false)
    end

    function Themes.SetGlassAlpha(alpha)
        currentGlassAlpha = math.clamp(alpha or 0, 0, 0.45)
        for _, fn in ipairs(listeners) do
            pcall(fn, C, currentGlassAlpha)
        end
    end

    function Themes.GetDefaultHueDeg()
        local h = select(1, basePreset.Accent:ToHSV())
        return math.floor(h * 360 + 0.5)
    end

    return Themes
end

__modules["ui/toast"] = function()
    -- Stacked in-GUI toast notification system

    local Env        = __require("core/env")
    local Themes     = __require("ui/themes")
    local Primitives = __require("ui/primitives")

    local C   = Themes.C
    local FK  = Primitives.FK
    local tw  = Primitives.tw
    local rnd = Primitives.rnd
    local strk = Primitives.strk
    local mkF = Primitives.mkF
    local mkL = Primitives.mkL

    local Toast = {}

    local Container = Instance.new("Frame")
    Container.Name = "ToastContainer"
    Container.Size = UDim2.new(0, 310, 1, -36)
    Container.Position = UDim2.new(1, -18, 1, -18)
    Container.AnchorPoint = Vector2.new(1, 1)
    Container.BackgroundTransparency = 1
    Container.ZIndex = 90
    Container.Parent = Env.SG

    local layout = Instance.new("UIListLayout")
    layout.FillDirection = Enum.FillDirection.Vertical
    layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
    layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
    layout.Padding = UDim.new(0, 8)
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Parent = Container

    local typeColors = {
        info    = "Info",
        success = "Success",
        warning = "Warning",
        error   = "Danger",
    }

    local toastOrder = 0

    function Toast.Notify(optsOrTitle, msg, kind, dur)
        if Env.IsUnloaded() then return end

        local opts
        if type(optsOrTitle) == "table" then
            opts = optsOrTitle
        else
            opts = {
                Title    = optsOrTitle,
                Message  = msg,
                Type     = kind,
                Duration = dur,
            }
        end

        local title    = tostring(opts.Title or "BstlarGui")
        local message  = opts.Message and tostring(opts.Message) or ""
        local kindKey  = typeColors[string.lower(tostring(opts.Type or "info"))] or "AccentBrt"
        local duration = tonumber(opts.Duration) or 3.2

        toastOrder = toastOrder + 1
        local cardH = message ~= "" and 66 or 44

        local Wrapper = Instance.new("Frame")
        Wrapper.Name = "ToastWrap"
        Wrapper.Size = UDim2.new(1, 0, 0, cardH)
        Wrapper.BackgroundTransparency = 1
        Wrapper.ClipsDescendants = false
        Wrapper.LayoutOrder = toastOrder
        Wrapper.Parent = Container

        local Card = mkF(Wrapper, UDim2.new(1, 0, 1, 0), UDim2.new(0, 340, 0, 0), "Card", "ToastCard", 91)
        Card.BackgroundTransparency = 0.04
        Card.ClipsDescendants = true
        rnd(Card, 10)
        strk(Card, "BorderHov", 1)

        -- Left semantic accent bar
        local Bar = mkF(Card, UDim2.new(0, 4, 1, -14), UDim2.new(0, 6, 0, 7), kindKey, "Accent", 92)
        rnd(Bar, 2)

        -- Status dot + Title
        mkL(Card, title,
            UDim2.new(1, -28, 0, 20), UDim2.new(0, 18, 0, message ~= "" and 8 or 11),
            "Text", 13, FK.Bold, "Title", Enum.TextXAlignment.Left, 92)

        if message ~= "" then
            local mLbl = mkL(Card, message,
                UDim2.new(1, -28, 0, 28), UDim2.new(0, 18, 0, 28),
                "TextSub", 11, FK.Reg, "Msg", Enum.TextXAlignment.Left, 92)
            mLbl.TextWrapped = true
            mLbl.TextTruncate = Enum.TextTruncate.AtEnd
        end

        -- Progress bar
        local ProgTrack = mkF(Card, UDim2.new(1, 0, 0, 2), UDim2.new(0, 0, 1, -2), "Sep", "ProgTrack", 92)
        local ProgFill  = mkF(ProgTrack, UDim2.new(1, 0, 1, 0), nil, kindKey, "ProgFill", 93)

        local Hit = Instance.new("TextButton")
        Hit.Size = UDim2.new(1, 0, 1, 0)
        Hit.BackgroundTransparency = 1
        Hit.Text = ""
        Hit.ZIndex = 94
        Hit.Parent = Card

        local dismissed = false
        local function dismiss()
            if dismissed then return end
            dismissed = true
            tw(Card, { Position = UDim2.new(0, 350, 0, 0), BackgroundTransparency = 1 }, 0.22, Enum.EasingStyle.Quint)
            tw(Wrapper, { Size = UDim2.new(1, 0, 0, 0) }, 0.24, Enum.EasingStyle.Quint)
            task.delay(0.25, function()
                if Wrapper and Wrapper.Parent then Wrapper:Destroy() end
            end)
        end

        Hit.MouseButton1Click:Connect(dismiss)

        -- Slide in
        tw(Card, { Position = UDim2.new(0, 0, 0, 0) }, 0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
        -- Progress shrink
        local pTween = Env.TS:Create(ProgFill, TweenInfo.new(duration, Enum.EasingStyle.Linear), { Size = UDim2.new(0, 0, 1, 0) })
        pTween:Play()

        task.delay(duration, dismiss)
    end

    return Toast
end

__modules["ui/window"] = function()
    -- Main Window chrome, collapsible sidebar, cross-tab live search, resize grip, floating pill, and keybind toggle

    local Env        = __require("core/env")
    local Themes     = __require("ui/themes")
    local Primitives = __require("ui/primitives")
    local Icons      = __require("ui/icons")
    local Components = __require("ui/components")

    local UIS  = Env.UIS
    local RUN  = Env.RUN
    local SG   = Env.SG
    local C    = Themes.C
    local FK   = Primitives.FK
    local tw   = Primitives.tw
    local rnd  = Primitives.rnd
    local strk = Primitives.strk
    local mkF  = Primitives.mkF
    local mkL  = Primitives.mkL
    local mkB  = Primitives.mkB
    local mkList = Primitives.mkList
    local mkPad  = Primitives.mkPad

    local Window = {}

    local WIN_W, WIN_H = 720, 480
    local MIN_W, MIN_H = 560, 380
    local MAX_W, MAX_H = 960, 720
    local TITLE_H      = 54
    local SIDE_W       = 176
    local FOOTER_H     = 40

    local CanDragGUI  = true
    local CanDragPill = true
    local toggleKey   = Enum.KeyCode.RightShift
    local isHidden    = false
    local minimized   = false
    local isSearching = false

    -- ── Drop Shadow ──────────────────────────────────────────────────
    local Shad = mkF(SG,
        UDim2.new(0, WIN_W + 36, 0, WIN_H + 36),
        UDim2.new(0.5, 0, 0.5, 4),
        Color3.fromRGB(4, 3, 10), "Shadow", 10)
    Shad.AnchorPoint = Vector2.new(0.5, 0.5)
    Shad.BackgroundTransparency = 0.42
    rnd(Shad, 20)

    -- ── Main Window ──────────────────────────────────────────────────
    local Win = mkF(SG,
        UDim2.new(0, WIN_W, 0, WIN_H),
        UDim2.new(0.5, 0, 0.5, 0),
        "WinBg", "Window", 11)
    Win.AnchorPoint = Vector2.new(0.5, 0.5)
    Win.ClipsDescendants = true
    rnd(Win, 14)
    local WinStroke = strk(Win, "WinEdge", 1.5)
    Themes.RegisterAeroTarget(Win, "Body")

    -- Top accent gradient bar
    local TopStrip = mkF(Win, UDim2.new(1, 0, 0, 2), UDim2.new(0, 0, 0, 0), "AccentBrt", "TopStrip", 25)
    local stripGrad = Instance.new("UIGradient", TopStrip)
    stripGrad.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromRGB(160, 160, 160)),
        ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 255, 255)),
        ColorSequenceKeypoint.new(1, Color3.fromRGB(160, 160, 160)),
    })

    -- ── Title Bar ────────────────────────────────────────────────────
    local TBar = mkF(Win,
        UDim2.new(1, 0, 0, TITLE_H),
        UDim2.new(0, 0, 0, 0),
        "TitleBg", "TitleBar", 12)
    Themes.RegisterAeroTarget(TBar, "Title")

    mkF(Win, UDim2.new(1, 0, 0, 1), UDim2.new(0, 0, 0, TITLE_H), "Sep", "TitleSep", 12)

    -- Geometric Logo Emblem
    local LogoBox = mkF(TBar, UDim2.new(0, 32, 0, 32), UDim2.new(0, 14, 0.5, -16), "Accent", "LogoBox", 13)
    rnd(LogoBox, 9)
    strk(LogoBox, "AccentBrt", 1)
    mkL(LogoBox, "B", UDim2.new(1, 0, 1, 0), nil, "White", 16, FK.Black, "LogoChar", Enum.TextXAlignment.Center, 14)

    mkL(TBar, "BstlarGui",
        UDim2.new(0, 110, 0, 22), UDim2.new(0, 56, 0, 9),
        "Text", 16, FK.Black, "TTitle", Enum.TextXAlignment.Left, 13)
    mkL(TBar, "@bstlarscript",
        UDim2.new(0, 110, 0, 14), UDim2.new(0, 56, 0, 31),
        "TextDim", 10, FK.Med, "TSub", Enum.TextXAlignment.Left, 13)

    -- Version Pill
    local Bdg = mkF(TBar, UDim2.new(0, 52, 0, 22), UDim2.new(0, 152, 0.5, -11), "TabActive", "Badge", 13)
    rnd(Bdg, 11)
    strk(Bdg, "AccentMid", 1)
    mkL(Bdg, "v1.2", UDim2.new(1, 0, 1, 0), nil, "AccentBrt", 11, FK.Black, "BdgTxt", Enum.TextXAlignment.Center, 14)

    -- ── Search Bar in Title Bar ──────────────────────────────────────
    local SearchWrap = mkF(TBar, UDim2.new(0, 210, 0, 30), UDim2.new(1, -296, 0.5, -15), "InputBg", "SearchWrap", 13)
    rnd(SearchWrap, 8)
    local searchStroke = strk(SearchWrap, "Border", 1)

    Icons.Create(SearchWrap, "search", 14, UDim2.new(0, 8, 0.5, -7), "TextDim", 14)

    local SearchBox = Instance.new("TextBox")
    SearchBox.Name = "SearchBox"
    SearchBox.Size = UDim2.new(1, -54, 1, 0)
    SearchBox.Position = UDim2.new(0, 28, 0, 0)
    SearchBox.BackgroundTransparency = 1
    SearchBox.PlaceholderText = "Search features... (Ctrl+F)"
    SearchBox.Text = ""
    SearchBox.TextSize = 11
    SearchBox.Font = FK.Reg
    SearchBox.TextXAlignment = Enum.TextXAlignment.Left
    SearchBox.ClearTextOnFocus = false
    SearchBox.ZIndex = 14
    SearchBox.Parent = SearchWrap
    Themes.Bind(SearchBox, "TextColor3", "Text")
    Themes.Bind(SearchBox, "PlaceholderColor3", "TextDim")

    local ClearSearchBtn = mkB(SearchWrap, "", UDim2.new(0, 22, 0, 22), UDim2.new(1, -25, 0.5, -11), "Card", "ClearSearch", 15)
    ClearSearchBtn.BackgroundTransparency = 1
    ClearSearchBtn.Visible = false
    Icons.Create(ClearSearchBtn, "close", 10, UDim2.new(0.5, -5, 0.5, -5), "TextSub", 16)

    -- Window Control Buttons
    local function ctrlBtn(iconName, rOff, isClose)
        local b = mkB(TBar, "",
            UDim2.new(0, 28, 0, 28),
            UDim2.new(1, -rOff, 0.5, -14),
            "Card", isClose and "BClose" or "BMin", 13)
        rnd(b, 8)
        strk(b, "Border", 1)
        local ico = Icons.Create(b, iconName, 11, UDim2.new(0.5, -5.5, 0.5, -5.5), "TextSub", 14)

        b.MouseEnter:Connect(function()
            tw(b, { BackgroundColor3 = isClose and C.Danger or C.CardHov }, 0.12)
            ico.setColor(isClose and C.White or C.Text)
        end)
        b.MouseLeave:Connect(function()
            tw(b, { BackgroundColor3 = C.Card }, 0.12)
            ico.setColor("TextSub")
        end)
        return b
    end
    local BClose = ctrlBtn("close", 40, true)
    local BMin   = ctrlBtn("minimize", 74, false)

    -- ── Sidebar ──────────────────────────────────────────────────────
    local Sidebar = mkF(Win,
        UDim2.new(0, SIDE_W, 1, -TITLE_H - 1),
        UDim2.new(0, 0, 0, TITLE_H + 1),
        "SideBG", "Sidebar", 12)
    Themes.RegisterAeroTarget(Sidebar, "Body")

    mkF(Win, UDim2.new(0, 1, 1, -TITLE_H - 1), UDim2.new(0, SIDE_W, 0, TITLE_H + 1), "Sep", "SideSep", 12)

    local TabCont = Instance.new("ScrollingFrame")
    TabCont.Name = "TabCont"
    TabCont.Size = UDim2.new(1, 0, 1, -FOOTER_H - 1)
    TabCont.Position = UDim2.new(0, 0, 0, 0)
    TabCont.BackgroundTransparency = 1
    TabCont.BorderSizePixel = 0
    TabCont.ScrollBarThickness = 2
    TabCont.CanvasSize = UDim2.new(0, 0, 0, 0)
    TabCont.AutomaticCanvasSize = Enum.AutomaticSize.Y
    TabCont.ZIndex = 13
    TabCont.Parent = Sidebar
    Themes.Bind(TabCont, "ScrollBarImageColor3", "AccentDim")
    mkList(TabCont, 4)
    mkPad(TabCont, 10, 8, 8, 8)

    -- Sidebar Footer
    mkF(Sidebar, UDim2.new(1, -16, 0, 1), UDim2.new(0, 8, 1, -FOOTER_H), "Sep", "SBarLine", 13)
    local SBar = mkF(Sidebar, UDim2.new(1, 0, 0, FOOTER_H), UDim2.new(0, 0, 1, -FOOTER_H), "SideBG", "SBar", 13)
    SBar.BackgroundTransparency = 1

    local StatusDot = mkF(SBar, UDim2.new(0, 8, 0, 8), UDim2.new(0, 12, 0.5, -4), "TextDim", "StatusDot", 14)
    rnd(StatusDot, 4)

    local StatusLbl = mkL(SBar, "Ready",
        UDim2.new(1, -78, 1, 0), UDim2.new(0, 26, 0, 0),
        "TextSub", 11, FK.Bold, "StatusLbl", Enum.TextXAlignment.Left, 14)

    local KeyHintPill = mkF(SBar, UDim2.new(0, 48, 0, 20), UDim2.new(1, -58, 0.5, -10), "InputBg", "KeyHint", 14)
    rnd(KeyHintPill, 5)
    strk(KeyHintPill, "Border", 1)
    local KeyHintLbl = mkL(KeyHintPill, "RShift", UDim2.new(1, 0, 1, 0), nil, "TextDim", 9, FK.Bold, "KeyLbl", Enum.TextXAlignment.Center, 15)

    -- ── Content Area ─────────────────────────────────────────────────
    local Content = mkF(Win,
        UDim2.new(1, -SIDE_W - 1, 1, -TITLE_H - 1),
        UDim2.new(0, SIDE_W + 1, 0, TITLE_H + 1),
        "BodyBg", "Content", 12)
    Themes.RegisterAeroTarget(Content, "Body")

    -- Search Results Page
    local SearchPage = mkF(Content, UDim2.new(1, 0, 1, 0), nil, "BodyBg", "Page_Search", 13)
    SearchPage.BackgroundTransparency = 1
    SearchPage.Visible = false
    SearchPage.ClipsDescendants = true

    local SearchHeader = mkL(SearchPage, "Search Results", UDim2.new(1, -28, 0, 24), UDim2.new(0, 14, 0, 10),
        "AccentBrt", 12, FK.Black, "SearchHdr", Enum.TextXAlignment.Left, 14)

    local SearchScroll = Instance.new("ScrollingFrame")
    SearchScroll.Name = "SearchScroll"
    SearchScroll.Size = UDim2.new(1, 0, 1, -36)
    SearchScroll.Position = UDim2.new(0, 0, 0, 36)
    SearchScroll.BackgroundTransparency = 1
    SearchScroll.BorderSizePixel = 0
    SearchScroll.ScrollBarThickness = 3
    SearchScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
    SearchScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
    SearchScroll.ZIndex = 14
    SearchScroll.Parent = SearchPage
    Themes.Bind(SearchScroll, "ScrollBarImageColor3", "AccentMid")
    mkList(SearchScroll, 8)
    mkPad(SearchScroll, 4, 14, 14, 16)

    local SearchEmpty = mkL(SearchPage, "No matching features found.", UDim2.new(1, -28, 0, 40), UDim2.new(0, 14, 0, 60),
        "TextDim", 13, FK.Med, "SearchEmpty", Enum.TextXAlignment.Center, 15)
    SearchEmpty.Visible = false

    -- ── Resize Grip (Bottom-Right) ───────────────────────────────────
    local ResizeGrip = mkB(Win, "", UDim2.new(0, 18, 0, 18), UDim2.new(1, -18, 1, -18), "BodyBg", "ResizeGrip", 30)
    ResizeGrip.BackgroundTransparency = 1
    Icons.Create(ResizeGrip, "resize", 12, UDim2.new(0.5, -6, 0.5, -6), "TextDim", 31)

    -- ── Tab & Group System ───────────────────────────────────────────
    local Pages        = {}
    local activeTabRef = nil
    local tabOrder     = 0

    local function clearSearchIfActive()
        if isSearching or SearchBox.Text ~= "" then
            SearchBox.Text = ""
        end
    end

    function Window.MakeTab(iconTxt, labelTxt, parentCont)
        tabOrder = tabOrder + 1
        local targetParent = parentCont or TabCont

        local TBtn = mkB(targetParent, "",
            UDim2.new(1, 0, 0, 34), nil, "TabActive", "Tab_" .. labelTxt, 14)
        TBtn.BackgroundTransparency = 1
        TBtn.LayoutOrder = tabOrder
        rnd(TBtn, 8)
        local btnStroke = strk(TBtn, "Border", 1)
        btnStroke.Transparency = 1

        local AccBar = mkF(TBtn, UDim2.new(0, 3, 0.56, 0), UDim2.new(0, 2, 0.22, 0), "AccentBrt", "AccBar", 15)
        rnd(AccBar, 2)
        AccBar.BackgroundTransparency = 1

        local setIconColor
        if not iconTxt or Icons.Has(iconTxt) then
            local vecIco = Icons.Create(TBtn, iconTxt or "default", 15, UDim2.new(0, 13, 0.5, -7.5), "TextSub", 15)
            setIconColor = vecIco.setColor
        else
            local TIco = mkL(TBtn, iconTxt,
                UDim2.new(0, 24, 1, 0), UDim2.new(0, 10, 0, 0),
                "TextSub", 14, FK.Bold, "TIco", Enum.TextXAlignment.Center, 15)
            setIconColor = function(colKeyOrCol)
                TIco.TextColor3 = type(colKeyOrCol) == "string" and (C[colKeyOrCol] or C.TextSub) or colKeyOrCol
            end
        end
        local TLbl = mkL(TBtn, labelTxt,
            UDim2.new(1, -40, 1, 0), UDim2.new(0, 36, 0, 0),
            "TextSub", 12, FK.Bold, "TLbl", Enum.TextXAlignment.Left, 15)
        TLbl.TextTruncate = Enum.TextTruncate.AtEnd

        local Page = mkF(Content, UDim2.new(1, 0, 1, 0), nil, "BodyBg", "Page_" .. labelTxt, 13)
        Page.BackgroundTransparency = 1
        Page.Visible = false
        Page.ClipsDescendants = true

        local Scroll = Instance.new("ScrollingFrame")
        Scroll.Name = "Scroll_" .. labelTxt
        Scroll.Size = UDim2.new(1, 0, 1, 0)
        Scroll.Position = UDim2.new(0, 0, 0, 0)
        Scroll.BackgroundTransparency = 1
        Scroll.BorderSizePixel = 0
        Scroll.ScrollBarThickness = 3
        Scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
        Scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
        Scroll.ZIndex = 14
        Scroll.Parent = Page
        Scroll:SetAttribute("TabName", labelTxt)
        Themes.Bind(Scroll, "ScrollBarImageColor3", "AccentMid")
        mkList(Scroll, 8)
        mkPad(Scroll, 12, 14, 14, 16)

        local function activate()
            clearSearchIfActive()
            if activeTabRef then
                tw(activeTabRef.btn, { BackgroundTransparency = 1 }, 0.14)
                tw(activeTabRef.stroke, { Transparency = 1 }, 0.14)
                activeTabRef.setIconColor("TextSub")
                activeTabRef.lbl.TextColor3 = C.TextSub
                tw(activeTabRef.bar, { BackgroundTransparency = 1 }, 0.12)
                activeTabRef.page.Visible = false
            end
            tw(TBtn, { BackgroundColor3 = C.TabActive, BackgroundTransparency = 0 }, 0.16)
            tw(btnStroke, { Color = C.BorderHov, Transparency = 0.2 }, 0.16)
            setIconColor("AccentBrt")
            TLbl.TextColor3 = C.Text
            tw(AccBar, { BackgroundTransparency = 0 }, 0.16)
            Page.Visible = true
            activeTabRef = { btn = TBtn, stroke = btnStroke, setIconColor = setIconColor, lbl = TLbl, bar = AccBar, page = Page }
        end

        TBtn.MouseButton1Click:Connect(activate)
        TBtn.MouseEnter:Connect(function()
            if not activeTabRef or activeTabRef.btn ~= TBtn then
                tw(TBtn, { BackgroundColor3 = C.CardHov, BackgroundTransparency = 0.35 }, 0.12)
            end
        end)
        TBtn.MouseLeave:Connect(function()
            if not activeTabRef or activeTabRef.btn ~= TBtn then
                tw(TBtn, { BackgroundTransparency = 1 }, 0.12)
            end
        end)

        Pages[labelTxt] = Scroll
        return activate, Scroll
    end

    function Window.MakeGroup(label)
        tabOrder = tabOrder + 1
        local GHead = mkB(TabCont, "", UDim2.new(1, 0, 0, 26), nil, "SideBG", "Grp_" .. label, 14)
        GHead.BackgroundTransparency = 1
        GHead.LayoutOrder = tabOrder
        rnd(GHead, 6)

        local GLbl = mkL(GHead, string.upper(label),
            UDim2.new(1, -24, 1, 0), UDim2.new(0, 8, 0, 0),
            "TextDim", 10, FK.Black, "GLbl", Enum.TextXAlignment.Left, 15)

        local GChev = Icons.Create(GHead, "chevron_down", 10, UDim2.new(1, -18, 0.5, -5), "TextDim", 15)

        tabOrder = tabOrder + 1
        local GBody = mkF(TabCont, UDim2.new(1, 0, 0, 0), nil, "SideBG", "GBody_" .. label, 14)
        GBody.BackgroundTransparency = 1
        GBody.ClipsDescendants = true
        GBody.LayoutOrder = tabOrder
        mkList(GBody, 3)
        mkPad(GBody, 1, 0, 0, 4)

        local isOpen = true
        local fullH  = 0

        local function recalcHeight()
            local count = 0
            for _, ch in ipairs(GBody:GetChildren()) do
                if ch:IsA("GuiObject") then count = count + 1 end
            end
            fullH = count * 37 + 5
            if isOpen then
                GBody.Size = UDim2.new(1, 0, 0, fullH)
            end
        end

        GHead.MouseButton1Click:Connect(function()
            isOpen = not isOpen
            if isOpen then
                GChev.setIcon("chevron_down")
                GBody.Visible = true
                tw(GBody, { Size = UDim2.new(1, 0, 0, fullH) }, 0.22, Enum.EasingStyle.Quint)
                tw(GLbl, { TextColor3 = C.TextSub }, 0.14)
            else
                GChev.setIcon("chevron_right")
                tw(GBody, { Size = UDim2.new(1, 0, 0, 0) }, 0.2, Enum.EasingStyle.Quint)
                tw(GLbl, { TextColor3 = C.TextDim }, 0.14)
                task.delay(0.21, function()
                    if not isOpen and GBody and GBody.Parent then GBody.Visible = false end
                end)
            end
        end)

        local function addTab(ico, lbl)
            local act, scr = Window.MakeTab(ico, lbl, GBody)
            recalcHeight()
            return act, scr
        end

        return addTab, recalcHeight
    end

    -- ── Search Engine ────────────────────────────────────────────────
    local function updateSearch(query)
        query = string.lower((query or ""):gsub("^%s+", ""):gsub("%s+$", ""))
        ClearSearchBtn.Visible = (query ~= "")

        local items = Components.GetSearchItems()
        if query == "" then
            if isSearching then
                isSearching = false
                for _, item in ipairs(items) do
                    if item.card and item.card.Parent then
                        item.card.LayoutOrder = item.origOrder
                        item.card.Parent = item.origParent
                    end
                    if item.extra and item.extra.Parent then
                        item.extra.LayoutOrder = item.extraOrder
                        item.extra.Parent = item.origParent
                    end
                end
                SearchPage.Visible = false
                if activeTabRef then
                    activeTabRef.page.Visible = true
                end
            end
            return
        end

        isSearching = true
        if activeTabRef then
            activeTabRef.page.Visible = false
        end
        SearchPage.Visible = true

        local matches = 0
        local sOrder = 0
        for _, item in ipairs(items) do
            local isMatch = string.find(item.title, query, 1, true)
                or string.find(item.desc, query, 1, true)
                or string.find(string.lower(item.tab), query, 1, true)
            if isMatch then
                matches = matches + 1
                sOrder = sOrder + 10
                if item.card then
                    item.card.LayoutOrder = sOrder
                    item.card.Parent = SearchScroll
                end
                if item.extra then
                    item.extra.LayoutOrder = sOrder + 1
                    item.extra.Parent = SearchScroll
                end
            else
                if item.card then
                    item.card.LayoutOrder = item.origOrder
                    item.card.Parent = item.origParent
                end
                if item.extra then
                    item.extra.LayoutOrder = item.extraOrder
                    item.extra.Parent = item.origParent
                end
            end
        end

        SearchHeader.Text = string.format("Search Results  (%d)", matches)
        SearchEmpty.Visible = (matches == 0)
    end

    SearchBox:GetPropertyChangedSignal("Text"):Connect(function()
        updateSearch(SearchBox.Text)
    end)
    SearchBox.Focused:Connect(function()
        tw(searchStroke, { Color = C.AccentBrt }, 0.14)
    end)
    SearchBox.FocusLost:Connect(function()
        tw(searchStroke, { Color = C.Border }, 0.14)
    end)
    ClearSearchBtn.MouseButton1Click:Connect(function()
        SearchBox.Text = ""
    end)

    -- ── Floating Pill ────────────────────────────────────────────────
    local PW, PH = 216, 42
    local Pill = mkB(SG, "",
        UDim2.new(0, PW, 0, PH),
        UDim2.new(0.5, -PW / 2, 0, 22),
        "PillBg", "PillBtn", 25)
    Pill.Visible = false
    rnd(Pill, PH / 2)
    local PStroke = strk(Pill, "WinEdge", 1.5)

    local PillDot = mkF(Pill, UDim2.new(0, 8, 0, 8), UDim2.new(0, 14, 0.5, -4), "TextDim", "PDot", 26)
    rnd(PillDot, 4)

    mkL(Pill, "BstlarGui",
        UDim2.new(1, -92, 1, 0), UDim2.new(0, 28, 0, 0),
        "Text", 13, FK.Black, "PTxt", Enum.TextXAlignment.Left, 26)

    local PillBadge = mkF(Pill, UDim2.new(0, 52, 0, 22), UDim2.new(1, -60, 0.5, -11), "TabActive", "PBadge", 26)
    rnd(PillBadge, 11)
    local PillBadgeLbl = mkL(PillBadge, "0 on", UDim2.new(1, 0, 1, 0), nil, "AccentBrt", 10, FK.Black, "PBL", Enum.TextXAlignment.Center, 27)

    Pill.MouseEnter:Connect(function()
        tw(Pill, { BackgroundColor3 = C.CardHov }, 0.14)
        tw(PStroke, { Color = C.AccentGlow }, 0.14)
    end)
    Pill.MouseLeave:Connect(function()
        tw(Pill, { BackgroundColor3 = C.PillBg }, 0.14)
        tw(PStroke, { Color = C.WinEdge }, 0.14)
    end)

    -- Pill drag
    local pD, pDS, pWS, pMoved = false, nil, nil, false
    Pill.InputBegan:Connect(function(i)
        if not CanDragPill then return end
        if i.UserInputType == Enum.UserInputType.MouseButton1 then
            pD = true; pDS = i.Position; pWS = Pill.Position; pMoved = false
        end
    end)
    Env.TrackConn(UIS.InputChanged:Connect(function(i)
        if pD and i.UserInputType == Enum.UserInputType.MouseMovement then
            local d = i.Position - pDS
            if d.Magnitude > 3 then pMoved = true end
            Pill.Position = UDim2.new(pWS.X.Scale, pWS.X.Offset + d.X, pWS.Y.Scale, pWS.Y.Offset + d.Y)
        end
    end))
    Env.TrackConn(UIS.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 then pD = false end
    end))

    -- ── Show / Hide / Minimize ───────────────────────────────────────
    local function hideToPill()
        isHidden = true
        Win.Visible  = false
        Shad.Visible = false
        Pill.Visible = true
    end

    local function showFromPill()
        isHidden = false
        Pill.Visible = false
        Win.Visible  = true
        Shad.Visible = true
    end

    BClose.MouseButton1Click:Connect(hideToPill)
    Pill.MouseButton1Click:Connect(function()
        if not pMoved then showFromPill() end
    end)

    BMin.MouseButton1Click:Connect(function()
        minimized = not minimized
        if minimized then
            Sidebar.Visible = false
            Content.Visible = false
            ResizeGrip.Visible = false
            tw(Win,  { Size = UDim2.new(0, WIN_W, 0, TITLE_H) }, 0.24, Enum.EasingStyle.Quint)
            tw(Shad, { Size = UDim2.new(0, WIN_W + 36, 0, TITLE_H + 36) }, 0.24, Enum.EasingStyle.Quint)
        else
            tw(Win,  { Size = UDim2.new(0, WIN_W, 0, WIN_H) }, 0.26, Enum.EasingStyle.Quint)
            tw(Shad, { Size = UDim2.new(0, WIN_W + 36, 0, WIN_H + 36) }, 0.26, Enum.EasingStyle.Quint)
            task.delay(0.18, function()
                if not minimized and Win and Win.Parent then
                    Sidebar.Visible = true
                    Content.Visible = true
                    ResizeGrip.Visible = true
                end
            end)
        end
    end)

    -- ── Window Drag & Resize ─────────────────────────────────────────
    local wD, wDS, wWS = false, nil, nil
    TBar.InputBegan:Connect(function(i)
        if not CanDragGUI then return end
        if i.UserInputType == Enum.UserInputType.MouseButton1 then
            wD = true; wDS = i.Position; wWS = Win.Position
        end
    end)

    local rD, rDS, rW0, rH0 = false, nil, WIN_W, WIN_H
    ResizeGrip.InputBegan:Connect(function(i)
        if minimized then return end
        if i.UserInputType == Enum.UserInputType.MouseButton1 then
            rD = true; rDS = i.Position; rW0 = WIN_W; rH0 = WIN_H
        end
    end)

    Env.TrackConn(UIS.InputChanged:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseMovement then
            if wD then
                local d = i.Position - wDS
                local np = UDim2.new(wWS.X.Scale, wWS.X.Offset + d.X, wWS.Y.Scale, wWS.Y.Offset + d.Y)
                Win.Position  = np
                Shad.Position = UDim2.new(np.X.Scale, np.X.Offset, np.Y.Scale, np.Y.Offset + 4)
            elseif rD then
                local d = i.Position - rDS
                WIN_W = math.clamp(math.floor(rW0 + d.X), MIN_W, MAX_W)
                WIN_H = math.clamp(math.floor(rH0 + d.Y), MIN_H, MAX_H)
                Win.Size  = UDim2.new(0, WIN_W, 0, WIN_H)
                Shad.Size = UDim2.new(0, WIN_W + 36, 0, WIN_H + 36)
            end
        end
    end))
    Env.TrackConn(UIS.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 then
            wD = false
            rD = false
        end
    end))

    -- ── Global Keybinds (Toggle GUI & Ctrl+F Search) ──────────────────
    Env.TrackConn(UIS.InputBegan:Connect(function(input, gpe)
        if Env.IsUnloaded() then return end
        if input.UserInputType ~= Enum.UserInputType.Keyboard then return end

        if input.KeyCode == toggleKey and not UIS:GetFocusedTextBox() then
            if isHidden then
                showFromPill()
            else
                hideToPill()
            end
            return
        end

        if not gpe and not isHidden and not minimized then
            local ctrl = UIS:IsKeyDown(Enum.KeyCode.LeftControl) or UIS:IsKeyDown(Enum.KeyCode.RightControl)
            if ctrl and input.KeyCode == Enum.KeyCode.F then
                SearchBox:CaptureFocus()
            end
        end
    end))

    -- ── Live Active Feature Counter & Theme Sync ─────────────────────
    Env.OnActiveChanged(function(count)
        if count > 0 then
            StatusDot.BackgroundColor3 = C.Success
            StatusLbl.Text = tostring(count) .. " Active"
            StatusLbl.TextColor3 = C.Text
            PillDot.BackgroundColor3 = C.Success
            PillBadgeLbl.Text = tostring(count) .. " on"
        else
            StatusDot.BackgroundColor3 = C.TextDim
            StatusLbl.Text = "Ready"
            StatusLbl.TextColor3 = C.TextSub
            PillDot.BackgroundColor3 = C.TextDim
            PillBadgeLbl.Text = "0 on"
        end
    end)

    Themes.OnChange(function(col, glassAlpha)
        local a = glassAlpha or 0
        Win.BackgroundTransparency     = a
        TBar.BackgroundTransparency    = a * 0.65
        Sidebar.BackgroundTransparency = a * 0.65
        Content.BackgroundTransparency = a * 0.8
        Pill.BackgroundTransparency    = a * 0.6

        if activeTabRef then
            activeTabRef.btn.BackgroundColor3 = col.TabActive
            activeTabRef.setIconColor("AccentBrt")
            activeTabRef.lbl.TextColor3 = col.Text
            activeTabRef.stroke.Color = col.BorderHov
        end
        for _, ch in ipairs(TabCont:GetDescendants()) do
            if ch:IsA("TextButton") and ch.Name:sub(1, 4) == "Tab_" then
                if not activeTabRef or activeTabRef.btn ~= ch then
                    local ico = ch:FindFirstChild("TIco")
                    local lbl = ch:FindFirstChild("TLbl")
                    if ico then ico.TextColor3 = col.TextSub end
                    if lbl then lbl.TextColor3 = col.TextSub end
                end
            end
        end
    end)

    -- ── Window Control API ───────────────────────────────────────────
    Window.Pages = Pages

    function Window.SetDragGUI(can)
        CanDragGUI = can
    end

    function Window.SetDragPill(can)
        CanDragPill = can
    end

    function Window.SetToggleKey(keyCode)
        toggleKey = keyCode
        local n = keyCode.Name
        if n == "RightShift" then n = "RShift"
        elseif n == "LeftShift" then n = "LShift"
        elseif n == "RightControl" then n = "RCtrl"
        elseif n == "LeftControl" then n = "LCtrl"
        end
        KeyHintLbl.Text = n
    end

    function Window.ResetPositions()
        WIN_W, WIN_H = 720, 480
        if not minimized then
            tw(Win,  { Size = UDim2.new(0, WIN_W, 0, WIN_H), Position = UDim2.new(0.5, 0, 0.5, 0) }, 0.34, Enum.EasingStyle.Quint)
            tw(Shad, { Size = UDim2.new(0, WIN_W + 36, 0, WIN_H + 36), Position = UDim2.new(0.5, 0, 0.5, 4) }, 0.34, Enum.EasingStyle.Quint)
        else
            tw(Win,  { Position = UDim2.new(0.5, 0, 0.5, 0) }, 0.34, Enum.EasingStyle.Quint)
            tw(Shad, { Position = UDim2.new(0.5, 0, 0.5, 4) }, 0.34, Enum.EasingStyle.Quint)
        end
        tw(Pill, { Position = UDim2.new(0.5, -PW / 2, 0, 22) }, 0.34, Enum.EasingStyle.Quint)
    end

    -- ── Entrance Animation ───────────────────────────────────────────
    Win.BackgroundTransparency  = 1
    Shad.BackgroundTransparency = 1
    Win.Position  = UDim2.new(0.5, 0, 0.5, 22)
    Shad.Position = UDim2.new(0.5, 0, 0.5, 26)
    tw(Win,  { Position = UDim2.new(0.5, 0, 0.5, 0), BackgroundTransparency = Themes.GetGlassAlpha() }, 0.36, Enum.EasingStyle.Quint)
    tw(Shad, { Position = UDim2.new(0.5, 0, 0.5, 4), BackgroundTransparency = 0.42 }, 0.36, Enum.EasingStyle.Quint)

    return Window
end

__modules["main"] = function()
    -- Entry point: constructs navigation, mounts feature modules, and exposes BstlarGui API

    local Env        = __require("core/env")
    local Themes     = __require("ui/themes")
    local Components = __require("ui/components")
    local Toast      = __require("ui/toast")
    local Window     = __require("ui/window")

    local Movement   = __require("features/movement")
    local Character  = __require("features/character")
    local Visuals    = __require("features/visuals")
    local CameraFX   = __require("features/camera")
    local Combat     = __require("features/combat")
    local Teleport   = __require("features/teleport")
    local Extras     = __require("features/extras")

    -- Sidebar Groups & Tabs (Roblox-native vector icons)
    local addGeneral  = Window.MakeGroup("General")
    local actHome,      homeScroll      = addGeneral("home", "Home")
    local actMovement,  movementScroll  = addGeneral("movement", "Movement")
    local actCharacter, characterScroll = addGeneral("character", "Character")

    local addCombat   = Window.MakeGroup("Combat & Visuals")
    local actVisuals,   visualsScroll   = addCombat("visuals", "Visuals")
    local actCamera,    cameraScroll    = addCombat("camera", "Camera & FX")
    local actCombat,    combatScroll    = addCombat("combat", "Combat")
    local actTeleport,  teleportScroll  = addCombat("teleport", "Teleport")

    local addSystem   = Window.MakeGroup("System")
    local actOverlays,  overlaysScroll  = addSystem("overlays", "Overlays")
    local actThemes,    themesScroll    = addSystem("themes", "Themes")
    local actSettings,  settingsScroll  = addSystem("settings", "Settings")

    -- Activate Home tab by default
    actHome()

    -- Home / Overview Page
    Components.Banner(homeScroll,
        "BstlarGui v1.2",
        "Press RightShift to toggle visibility, Ctrl+F to search any feature, or click any [-] chip to bind a toggle hotkey.",
        { Tone = "AccentBrt" })

    Components.Section(homeScroll, "Live Telemetry")
    Components.StatsCard(homeScroll)

    Components.Section(homeScroll, "Quick Navigation")
    Components.Button(homeScroll, "Visuals & 2D Overlay", "Open Corner/Full 2D Boxes, Health Bars, Held Tool tags, Radar HUD, and Crosshair.", "Visuals", function()
        actVisuals()
    end)
    Components.Button(homeScroll, "Aimbot, Triggerbot & Hitbox", "Open Mouse/Camera Aimbot, Velocity Prediction, Triggerbot, and Hitbox Expander.", "Combat", function()
        actCombat()
    end)
    Components.Button(homeScroll, "Camera, Target HUD & FX", "Open FreeCam, FOV Changer, Target Inspector, Bloom, and Self Chams.", "Camera", function()
        actCamera()
    end)
    Components.Button(homeScroll, "Customize Appearance", "Browse 8 curated themes, Rainbow mode, hue shift, and glass opacity.", "Themes", function()
        actThemes()
    end)
    Components.Button(homeScroll, "Configure HUD Overlays", "Enable floating FPS, Ping, Coords, Velocity, and Keystrokes HUD.", "Overlays", function()
        actOverlays()
    end)
    Components.Button(homeScroll, "Movement & Physics", "Jump straight to WalkSpeed, Fly, Air Platform, Bunny Hop, and Dash.", "Movement", function()
        actMovement()
    end)

    -- Mount Feature Tabs
    Movement.Mount(movementScroll)
    Character.Mount(characterScroll)
    Visuals.Mount(visualsScroll)
    CameraFX.Mount(cameraScroll)
    Combat.Mount(combatScroll)
    Teleport.Mount(teleportScroll)

    Extras.MountOverlays(overlaysScroll)
    Extras.MountThemes(themesScroll)
    Extras.MountSettings(settingsScroll)

    -- Backwards-compatible page aliases for external scripts using v0.3r tab names
    Window.Pages["Main"]   = homeScroll
    Window.Pages["Extras"] = settingsScroll

    -- Startup toast
    task.defer(function()
        Toast.Notify("BstlarGui v1.2", "Loaded cleanly. Press RightShift to toggle.", "success", 3.5)
    end)

    -- Public API
    local BstlarGui = {}

    function BstlarGui.AddTab(ico, lb)
        local act = Window.MakeTab(ico, lb)
        return act
    end

    function BstlarGui.AddGroup(label)
        return Window.MakeGroup(label)
    end

    function BstlarGui.AddSection(tab, ...)
        return Components.Section(Window.Pages[tab] or homeScroll, ...)
    end

    function BstlarGui.AddToggle(tab, ...)
        return Components.Toggle(Window.Pages[tab] or homeScroll, ...)
    end

    function BstlarGui.AddSlider(tab, ...)
        return Components.Slider(Window.Pages[tab] or homeScroll, ...)
    end

    function BstlarGui.AddButton(tab, ...)
        return Components.Button(Window.Pages[tab] or homeScroll, ...)
    end

    function BstlarGui.AddDropdown(tab, ...)
        return Components.Dropdown(Window.Pages[tab] or homeScroll, ...)
    end

    function BstlarGui.AddKeybind(tab, ...)
        return Components.Keybind(Window.Pages[tab] or homeScroll, ...)
    end

    function BstlarGui.AddTextBox(tab, ...)
        return Components.TextBox(Window.Pages[tab] or homeScroll, ...)
    end

    function BstlarGui.AddStatsCard(tab)
        return Components.StatsCard(Window.Pages[tab] or homeScroll)
    end

    function BstlarGui.Notify(...)
        return Toast.Notify(...)
    end

    function BstlarGui.ApplyTheme(nameOrHue)
        if type(nameOrHue) == "string" then
            Themes.ApplyPreset(nameOrHue)
        elseif type(nameOrHue) == "number" then
            Themes.ApplyHue(nameOrHue)
        end
    end

    function BstlarGui.Unload()
        Env.Unload()
    end

    return BstlarGui
end

return __require("main")
