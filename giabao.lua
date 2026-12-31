--[[
    Gia Bảo Hub — Blox Fruits Remote Sync & Dynamic Island
    API Base: https://kkka-azure.vercel.app/api.php
]]

local API_BASE = "https://kkka-azure.vercel.app/api.php"
local DEFAULT_PLACE_ID = 2753915549
local HEARTBEAT_INTERVAL = 5       -- giây gửi trạng thái online
local POLL_COMMAND_INTERVAL = 2    -- giây kiểm tra lệnh join từ web
local JOIN_COOLDOWN = 3            -- sau 3s mới join server mới nếu đầy/lỗi

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer
local requestFn = (syn and syn.request) or http_request or request or (fluxus and fluxus.request)

if not requestFn then
    warn("[Gia Bảo Hub] Executor không hỗ trợ HTTP request!")
    return
end

-- Helper HTTP
local function httpRequest(method, url, bodyTbl)
    local headers = {
        ["Content-Type"] = "application/json",
        ["Accept"] = "application/json"
    }
    local opts = {
        Url = url,
        Method = method,
        Headers = headers
    }
    if bodyTbl then
        opts.Body = HttpService:JSONEncode(bodyTbl)
    end
    local ok, res = pcall(function()
        return requestFn(opts)
    end)
    if not ok or not res then
        return nil, "HTTP error"
    end
    local decoded = nil
    pcall(function()
        decoded = HttpService:JSONDecode(res.Body or "")
    end)
    return {
        status = res.StatusCode or res.status or 0,
        body = res.Body or "",
        json = decoded
    }, nil
end

local function verifyKey(key)
    local res, err = httpRequest("POST", API_BASE .. "?action=verify", { key = key })
    if err or not res then
        return false, "Không kết nối được API. Vui lòng thử lại."
    end
    local data = res.json or {}
    if res.status >= 200 and res.status < 300 and data.valid ~= false and data.ok ~= false then
        return true, data
    end
    return false, (data.error or ("Key không hợp lệ (HTTP " .. tostring(res.status) .. ")"))
end

local function sendHeartbeat(key, statusText)
    pcall(function()
        httpRequest("POST", API_BASE .. "?action=heartbeat", {
            key = key,
            account = LocalPlayer.Name,
            user_id = LocalPlayer.UserId,
            job_id = game.JobId,
            place_id = game.PlaceId,
            status = statusText or "online",
            timestamp = os.time()
        })
    end)
end

local function reportJoinResult(key, jobId, resultStatus, message)
    pcall(function()
        httpRequest("POST", API_BASE .. "?action=join_result", {
            key = key,
            account = LocalPlayer.Name,
            job_id = jobId,
            status = resultStatus,
            message = message or "",
            timestamp = os.time()
        })
    end)
end

local function pollJoinCommand(key)
    local url = API_BASE .. "?action=get_command&key=" .. HttpService:UrlEncode(key) .. "&account=" .. HttpService:UrlEncode(LocalPlayer.Name)
    local res = httpRequest("GET", url, nil)
    if not res or not res.json then return nil end
    local data = res.json
    if data.command and data.command.job_id and data.command.job_id ~= "" then
        return data.command
    end
    if data.job_id and data.job_id ~= "" then
        return data
    end
    return nil
end

-- Lấy Gui parent an toàn
local function getGuiParent()
    local ok, parent = pcall(function()
        return gethui and gethui() or CoreGui
    end)
    if ok and parent then return parent end
    return LocalPlayer:WaitForChild("PlayerGui")
end

-- ================= UI: DYNAMIC ISLAND =================
local function createDynamicIsland()
    local old = getGuiParent():FindFirstChild("GiaBaoDynamicIsland")
    if old then old:Destroy() end

    local sg = Instance.new("ScreenGui")
    sg.Name = "GiaBaoDynamicIsland"
    sg.ResetOnSpawn = false
    sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    sg.Parent = getGuiParent()

    local pill = Instance.new("Frame")
    pill.Name = "IslandPill"
    pill.AnchorPoint = Vector2.new(0.5, 0)
    pill.Position = UDim2.new(0.5, 0, 0, 10)
    pill.Size = UDim2.new(0, 230, 0, 36)
    pill.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
    pill.BorderSizePixel = 0
    pill.Parent = sg

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = pill

    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 2
    stroke.Color = Color3.fromRGB(255, 200, 0)
    stroke.Parent = pill

    local dot = Instance.new("Frame")
    dot.Size = UDim2.new(0, 8, 0, 8)
    dot.AnchorPoint = Vector2.new(0, 0.5)
    dot.Position = UDim2.new(0, 12, 0.5, 0)
    dot.BackgroundColor3 = Color3.fromRGB(34, 197, 94)
    dot.BorderSizePixel = 0
    dot.Parent = pill

    local dotCorner = Instance.new("UICorner")
    dotCorner.CornerRadius = UDim.new(1, 0)
    dotCorner.Parent = dot

    local timeLabel = Instance.new("TextLabel")
    timeLabel.Name = "TimeLabel"
    timeLabel.BackgroundTransparency = 1
    timeLabel.Position = UDim2.new(0, 26, 0, 0)
    timeLabel.Size = UDim2.new(1, -38, 1, 0)
    timeLabel.Font = Enum.Font.GothamBold
    timeLabel.TextSize = 13
    timeLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
    timeLabel.TextXAlignment = Enum.TextXAlignment.Center
    timeLabel.Text = os.date("%H:%M:%S")
    timeLabel.Parent = pill

    -- Đổi màu liên tục + cập nhật giờ phút giây
    local currentOverrideText = nil
    local overrideUntil = 0

    local hue = 0
    RunService.RenderStepped:Connect(function(dt)
        hue = (hue + dt * 0.25) % 1
        local color = Color3.fromHSV(hue, 0.9, 1)
        stroke.Color = color
        timeLabel.TextColor3 = color

        local now = tick()
        if currentOverrideText and now < overrideUntil then
            timeLabel.Text = currentOverrideText
        else
            currentOverrideText = nil
            timeLabel.Text = "🕒 " .. os.date("%H:%M:%S") .. " • " .. LocalPlayer.Name
        end
    end)

    local function showStatus(text, duration)
        currentOverrideText = text
        overrideUntil = tick() + (duration or 4)
        local targetWidth = math.clamp(#text * 8.2 + 44, 230, 420)
        TweenService:Create(pill, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
            Size = UDim2.new(0, targetWidth, 0, 36)
        }):Play()
        task.delay(duration or 4, function()
            if tick() >= overrideUntil then
                TweenService:Create(pill, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
                    Size = UDim2.new(0, 250, 0, 36)
                }):Play()
            end
        end)
    end

    return {
        Gui = sg,
        ShowStatus = showStatus
    }
end

-- ================= LOGIC CHÍNH SAU KHI XÁC MINH =================
local function startHub(apiKey)
    local island = createDynamicIsland()
    island.ShowStatus("Đã xác minh • " .. LocalPlayer.Name, 3)

    -- Theo dõi lỗi Teleport (ví dụ server đầy)
    local isJoining = false
    local lastJoinTime = 0
    local currentTargetJobId = nil

    TeleportService.TeleportInitFailed:Connect(function(player, teleportResult, errorMessage)
        if player ~= LocalPlayer then return end
        local msg = tostring(errorMessage or teleportResult or "Unknown error")
        local isFull = string.find(string.lower(msg), "full") ~= nil
            or teleportResult == Enum.TeleportResult.GameFull
        local status = isFull and "full" or "failed"
        island.ShowStatus((isFull and "Server đầy! " or "Lỗi join! ") .. "Chờ 3s...", 3)
        if currentTargetJobId then
            reportJoinResult(apiKey, currentTargetJobId, status, msg)
        end
        lastJoinTime = tick()
        isJoining = false
    end)

    -- Vòng lặp gửi Heartbeat Online
    task.spawn(function()
        while true do
            sendHeartbeat(apiKey, isJoining and "joining" or "online")
            task.wait(HEARTBEAT_INTERVAL)
        end
    end)

    -- Vòng lặp nhận lệnh Join từ Web (Hop / Dispatch)
    task.spawn(function()
        local lastCmdId = nil
        while true do
            local cmd = pollJoinCommand(apiKey)
            if cmd and cmd.job_id and cmd.job_id ~= "" then
                local cmdId = tostring(cmd.id or cmd.timestamp or cmd.job_id)
                local canJoin = (tick() - lastJoinTime) >= JOIN_COOLDOWN
                if cmdId ~= lastCmdId and not isJoining and canJoin then
                    lastCmdId = cmdId
                    isJoining = true
                    currentTargetJobId = tostring(cmd.job_id)
                    local placeId = tonumber(cmd.place_id) or game.PlaceId or DEFAULT_PLACE_ID
                    local targetName = tostring(cmd.name or cmd.mode or currentTargetJobId)

                    island.ShowStatus("Join " .. targetName .. "...", 6)
                    reportJoinResult(apiKey, currentTargetJobId, "joining", "Đang join " .. targetName)

                    local ok, err = pcall(function()
                        TeleportService:TeleportToPlaceInstance(placeId, currentTargetJobId, LocalPlayer)
                    end)
                    if not ok then
                        reportJoinResult(apiKey, currentTargetJobId, "failed", tostring(err))
                        island.ShowStatus("Join lỗi! Chờ 3s...", 3)
                        lastJoinTime = tick()
                        isJoining = false
                    else
                        -- Đợi 3s cooldown nếu chưa chuyển server
                        task.wait(JOIN_COOLDOWN)
                        lastJoinTime = tick()
                        isJoining = false
                    end
                end
            end
            task.wait(POLL_COMMAND_INTERVAL)
        end
    end)
end

-- ================= UI: MÀN HÌNH NHẬP KEY =================
local function showKeyGate(initialError)
    local old = getGuiParent():FindFirstChild("GiaBaoKeyGate")
    if old then old:Destroy() end

    local sg = Instance.new("ScreenGui")
    sg.Name = "GiaBaoKeyGate"
    sg.ResetOnSpawn = false
    sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    sg.Parent = getGuiParent()

    -- Nền mờ phía sau
    local backdrop = Instance.new("Frame")
    backdrop.Size = UDim2.new(1, 0, 1, 0)
    backdrop.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
    backdrop.BackgroundTransparency = 0.45
    backdrop.BorderSizePixel = 0
    backdrop.Parent = sg

    -- Khung chính
    local frame = Instance.new("Frame")
    frame.Name = "MainCard"
    frame.AnchorPoint = Vector2.new(0.5, 0.5)
    frame.Position = UDim2.new(0.5, 0, 0.5, 0)
    frame.Size = UDim2.new(0, 390, 0, 260)
    frame.BackgroundColor3 = Color3.fromRGB(17, 18, 24)
    frame.BorderSizePixel = 0
    frame.Parent = sg

    local fCorner = Instance.new("UICorner")
    fCorner.CornerRadius = UDim.new(0, 16)
    fCorner.Parent = frame

    local fStroke = Instance.new("UIStroke")
    fStroke.Thickness = 2
    fStroke.Color = Color3.fromRGB(59, 130, 246)
    fStroke.Transparency = 0.25
    fStroke.Parent = frame

    -- Dải màu trên cùng
    local topAccent = Instance.new("Frame")
    topAccent.Size = UDim2.new(1, 0, 0, 4)
    topAccent.BackgroundColor3 = Color3.fromRGB(59, 130, 246)
    topAccent.BorderSizePixel = 0
    topAccent.Parent = frame

    local accentCorner = Instance.new("UICorner")
    accentCorner.CornerRadius = UDim.new(0, 16)
    accentCorner.Parent = topAccent

    -- Badge nhỏ
    local badge = Instance.new("TextLabel")
    badge.BackgroundColor3 = Color3.fromRGB(30, 41, 59)
    badge.Position = UDim2.new(0, 20, 0, 18)
    badge.Size = UDim2.new(0, 118, 0, 22)
    badge.Font = Enum.Font.GothamBold
    badge.TextSize = 11
    badge.TextColor3 = Color3.fromRGB(96, 165, 250)
    badge.Text = "API KEY REQUIRED"
    badge.BorderSizePixel = 0
    badge.Parent = frame

    local badgeCorner = Instance.new("UICorner")
    badgeCorner.CornerRadius = UDim.new(1, 0)
    badgeCorner.Parent = badge

    local title = Instance.new("TextLabel")
    title.BackgroundTransparency = 1
    title.Position = UDim2.new(0, 20, 0, 46)
    title.Size = UDim2.new(1, -40, 0, 28)
    title.Font = Enum.Font.GothamBlack
    title.TextSize = 21
    title.TextColor3 = Color3.fromRGB(248, 250, 252)
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Text = "Gia Bảo Hub"
    title.Parent = frame

    local subtitle = Instance.new("TextLabel")
    subtitle.BackgroundTransparency = 1
    subtitle.Position = UDim2.new(0, 20, 0, 72)
    subtitle.Size = UDim2.new(1, -40, 0, 18)
    subtitle.Font = Enum.Font.Gotham
    subtitle.TextSize = 12
    subtitle.TextColor3 = Color3.fromRGB(148, 163, 184)
    subtitle.TextXAlignment = Enum.TextXAlignment.Left
    subtitle.Text = "Nhập API Key (bắt đầu bằng gb...) để xác minh và đồng bộ."
    subtitle.Parent = frame

    -- Ô nhập Key
    local inputWrap = Instance.new("Frame")
    inputWrap.Position = UDim2.new(0, 20, 0, 102)
    inputWrap.Size = UDim2.new(1, -40, 0, 44)
    inputWrap.BackgroundColor3 = Color3.fromRGB(27, 29, 38)
    inputWrap.BorderSizePixel = 0
    inputWrap.Parent = frame

    local iCorner = Instance.new("UICorner")
    iCorner.CornerRadius = UDim.new(0, 10)
    iCorner.Parent = inputWrap

    local iStroke = Instance.new("UIStroke")
    iStroke.Thickness = 1.5
    iStroke.Color = Color3.fromRGB(51, 65, 85)
    iStroke.Parent = inputWrap

    local input = Instance.new("TextBox")
    input.BackgroundTransparency = 1
    input.Position = UDim2.new(0, 12, 0, 0)
    input.Size = UDim2.new(1, -24, 1, 0)
    input.Font = Enum.Font.Code
    input.TextSize = 14
    input.TextColor3 = Color3.fromRGB(241, 245, 249)
    input.PlaceholderColor3 = Color3.fromRGB(100, 116, 139)
    input.PlaceholderText = "Dán key gb... vào đây"
    input.TextXAlignment = Enum.TextXAlignment.Left
    input.Text = (getgenv and type(getgenv().GiaBaoKey) == "string") and getgenv().GiaBaoKey or ""
    input.ClearTextOnFocus = false
    input.Parent = inputWrap

    input.Focused:Connect(function()
        TweenService:Create(iStroke, TweenInfo.new(0.15), { Color = Color3.fromRGB(59, 130, 246) }):Play()
    end)
    input.FocusLost:Connect(function()
        TweenService:Create(iStroke, TweenInfo.new(0.15), { Color = Color3.fromRGB(51, 65, 85) }):Play()
    end)

    -- Nút Xác minh
    local btn = Instance.new("TextButton")
    btn.Position = UDim2.new(0, 20, 0, 158)
    btn.Size = UDim2.new(1, -40, 0, 44)
    btn.BackgroundColor3 = Color3.fromRGB(37, 99, 235)
    btn.Font = Enum.Font.GothamBold
    btn.TextSize = 14
    btn.TextColor3 = Color3.fromRGB(255, 255, 255)
    btn.Text = "Xác minh & Vào Hub"
    btn.AutoButtonColor = true
    btn.BorderSizePixel = 0
    btn.Parent = frame

    local bCorner = Instance.new("UICorner")
    bCorner.CornerRadius = UDim.new(0, 10)
    bCorner.Parent = btn

    -- Hộp trạng thái / báo lỗi (không tắt UI khi lỗi)
    local msgBox = Instance.new("Frame")
    msgBox.Position = UDim2.new(0, 20, 0, 212)
    msgBox.Size = UDim2.new(1, -40, 0, 34)
    msgBox.BackgroundColor3 = Color3.fromRGB(24, 26, 34)
    msgBox.BorderSizePixel = 0
    msgBox.Parent = frame

    local mCorner = Instance.new("UICorner")
    mCorner.CornerRadius = UDim.new(0, 8)
    mCorner.Parent = msgBox

    local msg = Instance.new("TextLabel")
    msg.BackgroundTransparency = 1
    msg.Position = UDim2.new(0, 10, 0, 0)
    msg.Size = UDim2.new(1, -20, 1, 0)
    msg.Font = Enum.Font.GothamMedium
    msg.TextSize = 12
    msg.TextColor3 = Color3.fromRGB(148, 163, 184)
    msg.TextXAlignment = Enum.TextXAlignment.Left
    msg.TextWrapped = true
    msg.Text = initialError and tostring(initialError) or "Sẵn sàng xác minh key."
    msg.Parent = msgBox

    if initialError then
        msg.TextColor3 = Color3.fromRGB(248, 113, 113)
        msgBox.BackgroundColor3 = Color3.fromRGB(45, 20, 24)
    end

    local function setStatus(text, kind)
        msg.Text = tostring(text or "")
        if kind == "error" then
            msg.TextColor3 = Color3.fromRGB(248, 113, 113)
            msgBox.BackgroundColor3 = Color3.fromRGB(45, 20, 24)
            iStroke.Color = Color3.fromRGB(239, 68, 68)
        elseif kind == "loading" then
            msg.TextColor3 = Color3.fromRGB(96, 165, 250)
            msgBox.BackgroundColor3 = Color3.fromRGB(20, 30, 48)
            iStroke.Color = Color3.fromRGB(59, 130, 246)
        elseif kind == "success" then
            msg.TextColor3 = Color3.fromRGB(74, 222, 128)
            msgBox.BackgroundColor3 = Color3.fromRGB(18, 42, 28)
            iStroke.Color = Color3.fromRGB(34, 197, 94)
        else
            msg.TextColor3 = Color3.fromRGB(148, 163, 184)
            msgBox.BackgroundColor3 = Color3.fromRGB(24, 26, 34)
        end
    end

    local isChecking = false
    btn.MouseButton1Click:Connect(function()
        if isChecking then return end
        local key = input.Text:gsub("^%s+", ""):gsub("%s+$", "")
        if key == "" then
            setStatus("Vui lòng nhập API Key trước.", "error")
            return
        end

        isChecking = true
        btn.Text = "Đang xác minh..."
        btn.BackgroundColor3 = Color3.fromRGB(51, 65, 85)
        setStatus("Đang kiểm tra key qua API...", "loading")

        local ok, res = verifyKey(key)
        if not ok then
            isChecking = false
            btn.Text = "Xác minh & Vào Hub"
            btn.BackgroundColor3 = Color3.fromRGB(37, 99, 235)
            setStatus(tostring(res), "error")
            return
        end

        setStatus("Xác minh thành công! Đang vào Hub...", "success")
        task.wait(0.35)
        sg:Destroy()
        startHub(key)
    end)
end

-- Tự động dùng key nếu đã set sẵn trong getgenv().GiaBaoKey
if getgenv and type(getgenv().GiaBaoKey) == "string" and getgenv().GiaBaoKey ~= "" then
    local ok, err = verifyKey(getgenv().GiaBaoKey)
    if ok then
        startHub(getgenv().GiaBaoKey)
    else
        showKeyGate(err)
    end
else
    showKeyGate()
end
