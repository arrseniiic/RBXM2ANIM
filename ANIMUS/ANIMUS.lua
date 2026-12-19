--[[
    ANIMUS
    Roblox Animation & Audio Logger
    Engineering: arsenic (@arrseniiic) & J.A.R.V.I.S.

    Executor-side client utility. Uses only client-visible Roblox instances and
    standard executor file APIs. Animation export is attempted only when the
    client can retrieve the KeyframeSequence through KeyframeSequenceProvider.

    Export format: the same binary KeyframeSequence format emitted by the
    RBXM2ANIM converter. A detected AnimationId alone does not contain keyframes.
]]

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local KeyframeSequenceProvider = game:GetService("KeyframeSequenceProvider")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local ENV = (type(getgenv) == "function" and getgenv()) or _G
local INSTANCE_KEY = "__ANIMUS_RUNTIME_V1"

if type(ENV[INSTANCE_KEY]) == "table" then
    local previous = ENV[INSTANCE_KEY]
    if previous.Connections then
        for _, connection in ipairs(previous.Connections) do
            pcall(function() connection:Disconnect() end)
        end
    end
    if previous.Gui then
        pcall(function() previous.Gui:Destroy() end)
    end
end

local Runtime = {
    Connections = {},
    CharacterConnections = {},
    Gui = nil,
    Destroyed = false,
}
ENV[INSTANCE_KEY] = Runtime

local function track(connection, bucket)
    if connection then
        table.insert(bucket or Runtime.Connections, connection)
    end
    return connection
end

local function disconnectAll(bucket)
    for _, connection in ipairs(bucket) do
        pcall(function() connection:Disconnect() end)
    end
    table.clear(bucket)
end

local function safeCall(callback, ...)
    local ok, result = pcall(callback, ...)
    if not ok then
        return false, tostring(result)
    end
    return true, result
end

local function normalizeAssetId(value)
    if type(value) ~= "string" then
        return nil
    end
    local digits = value:match("%d+")
    if not digits or #digits < 3 then
        return nil
    end
    return digits
end

local function assetUri(value)
    local id = normalizeAssetId(value)
    return id and ("rbxassetid://" .. id) or nil
end

local function safeName(value, fallback)
    value = tostring(value or "")
    value = value:gsub("[%c]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if value == "" then
        return fallback or "Untitled"
    end
    return value
end

local function fileSafe(value)
    value = safeName(value, "Animation")
    value = value:gsub("[^%w%-%_ ]", "_"):gsub("%s+", "_")
    value = value:gsub("_+", "_"):sub(1, 64)
    if value == "" then value = "Animation" end
    return value
end

local function notify(message, isError)
    Runtime.StatusText = tostring(message)
    Runtime.StatusError = isError == true
    if Runtime.StatusLabel and Runtime.StatusLabel.Parent then
        Runtime.StatusLabel.Text = tostring(message)
        Runtime.StatusLabel.TextColor3 = isError and Color3.fromRGB(255, 130, 140)
            or Color3.fromRGB(150, 220, 180)
    end
end

local palette = {
    background = Color3.fromRGB(13, 15, 20),
    panel = Color3.fromRGB(20, 23, 30),
    panel2 = Color3.fromRGB(26, 30, 39),
    panel3 = Color3.fromRGB(32, 37, 47),
    border = Color3.fromRGB(54, 61, 73),
    text = Color3.fromRGB(239, 241, 245),
    muted = Color3.fromRGB(145, 153, 167),
    accent = Color3.fromRGB(174, 48, 67),
    accentHover = Color3.fromRGB(205, 59, 80),
    accentDark = Color3.fromRGB(83, 29, 42),
    success = Color3.fromRGB(104, 201, 153),
    danger = Color3.fromRGB(220, 91, 103),
}

local state = {
    animations = {},
    animationById = {},
    audio = {},
    audioById = {},
    selectedAnimation = nil,
    selectedAudio = nil,
    displayMode = "name",
    looped = false,
    autoAnimation = true,
    autoAudio = true,
    playingTrack = nil,
    page = "animations",
    query = "",
    exportLog = {},
    exportBusy = false,
    soundConnections = setmetatable({}, { __mode = "k" }),
    animator = nil,
}

local function make(className, properties, parent)
    local object = Instance.new(className)
    for key, value in pairs(properties or {}) do
        object[key] = value
    end
    object.Parent = parent
    return object
end

local function round(parent, radius)
    return make("UICorner", {
        CornerRadius = UDim.new(0, radius or 8),
    }, parent)
end

local function outline(parent, color, transparency, thickness)
    return make("UIStroke", {
        Color = color or palette.border,
        Transparency = transparency or 0,
        Thickness = thickness or 1,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, parent)
end

local function label(parent, text, size, position, fontSize, color, font, alignment)
    return make("TextLabel", {
        BackgroundTransparency = 1,
        Size = size,
        Position = position or UDim2.new(),
        Text = text or "",
        TextColor3 = color or palette.text,
        TextSize = fontSize or 13,
        Font = font or Enum.Font.Gotham,
        TextXAlignment = alignment or Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Center,
        TextTruncate = Enum.TextTruncate.AtEnd,
        RichText = false,
    }, parent)
end

local function button(parent, text, size, position, primary)
    local object = make("TextButton", {
        AutoButtonColor = false,
        Size = size,
        Position = position or UDim2.new(),
        BackgroundColor3 = primary and palette.accent or palette.panel3,
        BorderSizePixel = 0,
        Text = text,
        TextColor3 = palette.text,
        TextSize = 12,
        Font = Enum.Font.GothamSemibold,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, parent)
    round(object, 7)
    outline(object, primary and palette.accentHover or palette.border, 0.35, 1)
    track(object.MouseEnter:Connect(function()
        if object.Parent then
            TweenService:Create(object, TweenInfo.new(0.12), {
                BackgroundColor3 = primary and palette.accentHover or Color3.fromRGB(42, 48, 60)
            }):Play()
        end
    end))
    track(object.MouseLeave:Connect(function()
        if object.Parent then
            TweenService:Create(object, TweenInfo.new(0.12), {
                BackgroundColor3 = primary and palette.accent or palette.panel3
            }):Play()
        end
    end))
    return object
end

local function textBox(parent, placeholder, size, position)
    local object = make("TextBox", {
        Size = size,
        Position = position or UDim2.new(),
        BackgroundColor3 = palette.panel2,
        BorderSizePixel = 0,
        Text = "",
        PlaceholderText = placeholder,
        PlaceholderColor3 = palette.muted,
        TextColor3 = palette.text,
        TextSize = 12,
        Font = Enum.Font.Gotham,
        ClearTextOnFocus = false,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, parent)
    round(object, 7)
    outline(object, palette.border, 0.25, 1)
    make("UIPadding", {
        PaddingLeft = UDim.new(0, 10),
        PaddingRight = UDim.new(0, 10),
    }, object)
    return object
end

local function card(parent, size, position)
    local object = make("Frame", {
        Size = size,
        Position = position or UDim2.new(),
        BackgroundColor3 = palette.panel,
        BorderSizePixel = 0,
    }, parent)
    round(object, 10)
    outline(object, palette.border, 0.35, 1)
    return object
end

local function addAnimation(rawId, rawName, source)
    local id = normalizeAssetId(rawId)
    if not id then return nil end

    local existing = state.animationById[id]
    if existing then
        if existing.name == "" and rawName and rawName ~= "" then
            existing.name = safeName(rawName, "")
        end
        return existing, false
    end

    local entry = {
        id = id,
        uri = "rbxassetid://" .. id,
        name = safeName(rawName, ""),
        source = source or "Animator",
        firstSeen = os.date("%H:%M:%S"),
        kind = "Animation",
    }
    if entry.name == "" then
        entry.name = "Animation " .. id
    end

    table.insert(state.animations, entry)
    state.animationById[id] = entry
    return entry, true
end

local function addAudio(rawId, rawName, source)
    local id = normalizeAssetId(rawId)
    if not id then return nil end

    local existing = state.audioById[id]
    if existing then
        if existing.name == "" and rawName and rawName ~= "" then
            existing.name = safeName(rawName, "")
        end
        return existing, false
    end

    local entry = {
        id = id,
        uri = "rbxassetid://" .. id,
        name = safeName(rawName, ""),
        source = source or "Sound",
        firstSeen = os.date("%H:%M:%S"),
        kind = "Audio",
    }
    if entry.name == "" then
        entry.name = "Audio " .. id
    end

    table.insert(state.audio, entry)
    state.audioById[id] = entry
    return entry, true
end

local function currentDisplay(entry)
    if state.displayMode == "id" then
        return entry.id
    end
    return entry.name
end

local function setSelected(kind, entry)
    if kind == "animation" then
        state.selectedAnimation = entry and entry.id or nil
    else
        state.selectedAudio = entry and entry.id or nil
    end
end

local function selectedEntry(kind)
    if kind == "animation" then
        return state.selectedAnimation and state.animationById[state.selectedAnimation] or nil
    end
    return state.selectedAudio and state.audioById[state.selectedAudio] or nil
end

local function copyText(value)
    if type(setclipboard) ~= "function" then
        notify("Clipboard API is unavailable in this executor.", true)
        return false
    end
    local ok, err = pcall(setclipboard, tostring(value))
    if not ok then
        notify("Clipboard failed: " .. tostring(err), true)
        return false
    end
    notify("Copied to clipboard.")
    return true
end

-- RBXM2ANIM binary writer -----------------------------------------------------

local function packU16(value)
    value = math.floor(tonumber(value) or 0)
    return string.char(value % 256, math.floor(value / 256) % 256)
end

local function packU32(value)
    value = math.floor(tonumber(value) or 0)
    return string.char(
        value % 256,
        math.floor(value / 256) % 256,
        math.floor(value / 65536) % 256,
        math.floor(value / 16777216) % 256
    )
end

local function packF32(value)
    value = tonumber(value) or 0
    if not string.pack then
        error("This executor does not provide string.pack; safe float32 encoding is unavailable.")
    end
    return string.pack("<f", value)
end

local function packString(value)
    value = tostring(value or "")
    if #value > 65535 then
        error("A string in this animation exceeds the format's 65535-byte limit.")
    end
    return packU16(#value) .. value
end

local function enumName(value, fallback)
    local ok, name = pcall(function()
        return value.Name
    end)
    if ok and type(name) == "string" and name ~= "" then
        return name
    end
    return fallback
end

local function encodeKeyframeSequence(sequence)
    assert(sequence and sequence:IsA("KeyframeSequence"), "Expected a KeyframeSequence.")

    local keyframes = {}
    for _, child in ipairs(sequence:GetChildren()) do
        if child:IsA("Keyframe") then
            table.insert(keyframes, child)
        end
    end
    table.sort(keyframes, function(a, b)
        return a.Time < b.Time
    end)

    local chunks = {
        packString(sequence.Name),
        packU32(#keyframes),
    }

    for _, keyframe in ipairs(keyframes) do
        chunks[#chunks + 1] = packF32(keyframe.Time)

        local poses = {}
        for _, descendant in ipairs(keyframe:GetDescendants()) do
            if descendant:IsA("Pose") then
                table.insert(poses, descendant)
            end
        end
        chunks[#chunks + 1] = packU32(#poses)

        for _, pose in ipairs(poses) do
            chunks[#chunks + 1] = packString(pose.Name)
            chunks[#chunks + 1] = packF32(pose.Weight)

            local easingStyle = enumName(pose.EasingStyle, "Linear")
            local easingDirection = enumName(pose.EasingDirection, "In")
            chunks[#chunks + 1] = packString(easingStyle)
            chunks[#chunks + 1] = packString(easingDirection)

            local components = { pose.CFrame:GetComponents() }
            for index = 1, 12 do
                chunks[#chunks + 1] = packF32(components[index] or 0)
            end
        end
    end

    return table.concat(chunks), #keyframes
end

local function ensureExportFolder()
    if type(writefile) ~= "function" then
        return false, "This executor does not expose writefile."
    end

    if type(makefolder) == "function" then
        local exists = false
        if type(isfolder) == "function" then
            local checked, result = pcall(isfolder, "ANIMUS")
            exists = checked and result == true
        end
        if not exists then
            local made, err = pcall(makefolder, "ANIMUS")
            if not made then
                return false, "Could not create ANIMUS folder: " .. tostring(err)
            end
        end
        return true, "ANIMUS"
    end

    -- Some executors expose writefile without directory helpers.
    return true, ""
end

local function exportAnimation(entry)
    if not entry then
        return false, "Select an animation first."
    end

    local folderOk, folderPath = ensureExportFolder()
    if not folderOk then
        return false, folderPath
    end

    local uri = assetUri(entry.id)
    if not uri then
        return false, "The selected entry has an invalid asset ID."
    end

    notify("Retrieving accessible keyframe data for " .. entry.id .. "...")
    local fetched, sequenceOrError = pcall(function()
        return KeyframeSequenceProvider:GetKeyframeSequenceAsync(uri)
    end)
    if not fetched or not sequenceOrError then
        return false,
            "Keyframes unavailable for " .. entry.id ..
            ". The client may not have permission to retrieve this asset. " ..
            tostring(sequenceOrError)
    end

    local sequence = sequenceOrError
    if not sequence:IsA("KeyframeSequence") then
        pcall(function() sequence:Destroy() end)
        return false, "The retrieved asset was not a KeyframeSequence."
    end

    local encoded, keyframeCount
    local encodedOk, encodedResult, countResult = pcall(function()
        local data, count = encodeKeyframeSequence(sequence)
        return data, count
    end)
    pcall(function() sequence:Destroy() end)

    if not encodedOk then
        return false, "Conversion failed: " .. tostring(encodedResult)
    end
    encoded = encodedResult
    keyframeCount = countResult

    local baseName = fileSafe(entry.name)
    local leafName = baseName .. "_" .. entry.id .. ".anim"
    local filename = folderPath ~= "" and (folderPath .. "/" .. leafName) or leafName
    local saved, saveError = pcall(writefile, filename, encoded)
    if not saved then
        return false, "File write failed: " .. tostring(saveError)
    end

    table.insert(state.exportLog, 1, {
        id = entry.id,
        name = entry.name,
        filename = filename,
        keyframes = keyframeCount,
        time = os.date("%H:%M:%S"),
    })
    return true, filename .. " (" .. tostring(keyframeCount) .. " keyframes)"
end

-- UI -------------------------------------------------------------------------

local gui = make("ScreenGui", {
    Name = "ANIMUS",
    ResetOnSpawn = false,
    IgnoreGuiInset = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    DisplayOrder = 70,
}, PlayerGui)
Runtime.Gui = gui

local root = make("Frame", {
    Name = "Window",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.new(0.92, 0, 0.82, 0),
    BackgroundColor3 = palette.background,
    BorderSizePixel = 0,
    ClipsDescendants = true,
}, gui)
round(root, 13)
outline(root, palette.accent, 0.2, 1.25)
make("UISizeConstraint", {
    MinSize = Vector2.new(340, 320),
    MaxSize = Vector2.new(1040, 720),
}, root)

local header = make("Frame", {
    Name = "Header",
    Size = UDim2.new(1, 0, 0, 58),
    BackgroundColor3 = palette.panel,
    BorderSizePixel = 0,
}, root)
make("Frame", {
    Size = UDim2.new(1, 0, 0, 1),
    Position = UDim2.new(0, 0, 1, -1),
    BackgroundColor3 = palette.border,
    BorderSizePixel = 0,
}, header)

local brandMark = make("Frame", {
    Size = UDim2.fromOffset(34, 34),
    Position = UDim2.fromOffset(16, 12),
    BackgroundColor3 = palette.accent,
    BorderSizePixel = 0,
}, header)
round(brandMark, 9)
label(brandMark, "A", UDim2.fromScale(1, 1), UDim2.new(), 19, palette.text, Enum.Font.GothamBlack, Enum.TextXAlignment.Center)

label(header, "ANIMUS", UDim2.new(0, 150, 0, 23), UDim2.fromOffset(60, 9), 16, palette.text, Enum.Font.GothamBlack)
label(header, "ANIMATION & AUDIO LOGGER", UDim2.new(0, 220, 0, 16), UDim2.fromOffset(61, 31), 9, palette.muted, Enum.Font.GothamSemibold)

local statusDot = make("Frame", {
    Size = UDim2.fromOffset(7, 7),
    Position = UDim2.new(1, -166, 0.5, -3),
    BackgroundColor3 = palette.success,
    BorderSizePixel = 0,
}, header)
round(statusDot, 8)
label(header, "CLIENT MONITORING", UDim2.fromOffset(145, 24), UDim2.new(1, -153, 0.5, -12), 9, palette.muted, Enum.Font.GothamBold)

local closeButton = button(header, "×", UDim2.fromOffset(32, 30), UDim2.new(1, -43, 0.5, -15), false)
closeButton.TextSize = 20
closeButton.TextColor3 = palette.muted

local body = make("Frame", {
    Position = UDim2.fromOffset(0, 59),
    Size = UDim2.new(1, 0, 1, -59),
    BackgroundTransparency = 1,
}, root)

local sidebar = make("Frame", {
    Size = UDim2.new(0, 142, 1, 0),
    BackgroundColor3 = palette.panel,
    BorderSizePixel = 0,
}, body)
make("Frame", {
    Size = UDim2.new(0, 1, 1, 0),
    Position = UDim2.new(1, -1, 0, 0),
    BackgroundColor3 = palette.border,
    BorderSizePixel = 0,
}, sidebar)

label(sidebar, "WORKSPACE", UDim2.new(1, -24, 0, 22), UDim2.fromOffset(12, 13), 9, palette.muted, Enum.Font.GothamBold)

local navHolder = make("Frame", {
    Position = UDim2.fromOffset(8, 42),
    Size = UDim2.new(1, -16, 0, 164),
    BackgroundTransparency = 1,
}, sidebar)
make("UIListLayout", {
    Padding = UDim.new(0, 6),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, navHolder)

local content = make("Frame", {
    Position = UDim2.new(0, 143, 0, 0),
    Size = UDim2.new(1, -143, 1, 0),
    BackgroundTransparency = 1,
}, body)

local pageFrames = {}
local navButtons = {}

local function makePage(name)
    local page = make("Frame", {
        Name = name,
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        Visible = false,
    }, content)
    pageFrames[name] = page
    return page
end

local function pageHeader(parent, titleText, subtitle)
    label(parent, titleText, UDim2.new(1, -30, 0, 28), UDim2.fromOffset(18, 13), 19, palette.text, Enum.Font.GothamBold)
    label(parent, subtitle, UDim2.new(1, -30, 0, 18), UDim2.fromOffset(19, 41), 10, palette.muted, Enum.Font.Gotham)
end

local function createListPage(pageName, kind, titleText, subtitle)
    local page = makePage(pageName)
    pageHeader(page, titleText, subtitle)

    local search = textBox(page, "Search by name or asset ID...", UDim2.new(1, -250, 0, 34), UDim2.fromOffset(18, 73))
    local clearButton = button(page, "CLEAR", UDim2.fromOffset(62, 34), UDim2.new(1, -220, 0, 73), false)
    local modeButton = button(page, "SHOW: NAME", UDim2.fromOffset(132, 34), UDim2.new(1, -150, 0, 73), false)

    local listCard = card(page, UDim2.new(0.56, -23, 1, -132), UDim2.fromOffset(18, 119))
    local countLabel = label(listCard, "0 DETECTED", UDim2.new(1, -24, 0, 24), UDim2.fromOffset(12, 7), 9, palette.muted, Enum.Font.GothamBold)
    local scroll = make("ScrollingFrame", {
        Position = UDim2.fromOffset(8, 35),
        Size = UDim2.new(1, -16, 1, -43),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = palette.accent,
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        CanvasSize = UDim2.new(),
    }, listCard)
    make("UIListLayout", {
        Padding = UDim.new(0, 5),
        SortOrder = Enum.SortOrder.LayoutOrder,
    }, scroll)
    make("UIPadding", {
        PaddingBottom = UDim.new(0, 5),
    }, scroll)

    local detail = card(page, UDim2.new(0.44, -13, 1, -132), UDim2.new(0.56, 5, 0, 119))
    label(detail, "SELECTED ENTRY", UDim2.new(1, -24, 0, 22), UDim2.fromOffset(12, 8), 9, palette.muted, Enum.Font.GothamBold)
    local selectedName = label(detail, "Nothing selected", UDim2.new(1, -24, 0, 34), UDim2.fromOffset(12, 34), 14, palette.text, Enum.Font.GothamBold)
    local selectedId = label(detail, "Asset ID —", UDim2.new(1, -24, 0, 23), UDim2.fromOffset(12, 70), 10, palette.muted, Enum.Font.Code)
    local sourceLabel = label(detail, "Source —", UDim2.new(1, -24, 0, 20), UDim2.fromOffset(12, 94), 9, palette.muted, Enum.Font.Gotham)

    local actionY = 127
    local copyButton = button(detail, "COPY ID", UDim2.new(1, -24, 0, 32), UDim2.fromOffset(12, actionY), false)
    local playButton
    local stopButton
    local loopButton
    local exportButton

    if kind == "animation" then
        playButton = button(detail, "PLAY SELECTED", UDim2.new(1, -24, 0, 32), UDim2.fromOffset(12, actionY + 39), true)
        stopButton = button(detail, "STOP PLAYBACK", UDim2.new(0.48, -15, 0, 30), UDim2.fromOffset(12, actionY + 78), false)
        loopButton = button(detail, "LOOP: OFF", UDim2.new(0.48, -15, 0, 30), UDim2.new(0.52, 3, 0, actionY + 78), false)
        exportButton = button(detail, "EXPORT .ANIM", UDim2.new(1, -24, 0, 34), UDim2.fromOffset(12, actionY + 117), true)
    end

    local manualBox
    local manualButton
    if kind == "animation" then
        manualBox = textBox(detail, "Enter animation asset ID...", UDim2.new(1, -78, 0, 31), UDim2.fromOffset(12, actionY + 160))
        manualButton = button(detail, "LOAD", UDim2.fromOffset(54, 31), UDim2.new(1, -66, 0, actionY + 160), true)
    end

    local function renderDetail()
        local entry = selectedEntry(kind)
        if not entry then
            selectedName.Text = "Nothing selected"
            selectedId.Text = "Asset ID —"
            sourceLabel.Text = "Source —"
            return
        end
        selectedName.Text = entry.name
        selectedId.Text = "ID  " .. entry.id
        sourceLabel.Text = "Source  " .. entry.source .. "  •  " .. entry.firstSeen
    end

    local function refresh()
        modeButton.Text = "SHOW: " .. string.upper(state.displayMode)
        for _, child in ipairs(scroll:GetChildren()) do
            if child:IsA("Frame") then child:Destroy() end
        end

        local items = kind == "animation" and state.animations or state.audio
        countLabel.Text = tostring(#items) .. " DETECTED"
        local visibleCount = 0
        local query = string.lower(search.Text or "")

        for _, entry in ipairs(items) do
            local searchable = string.lower(entry.id .. " " .. entry.name)
            if query == "" or searchable:find(query, 1, true) then
                visibleCount += 1
                local selected = (kind == "animation" and state.selectedAnimation == entry.id)
                    or (kind == "audio" and state.selectedAudio == entry.id)

                local row = make("Frame", {
                    Name = "Entry_" .. entry.id,
                    Size = UDim2.new(1, -2, 0, 43),
                    BackgroundColor3 = selected and palette.accentDark or palette.panel2,
                    BorderSizePixel = 0,
                    LayoutOrder = visibleCount,
                }, scroll)
                round(row, 7)
                if selected then outline(row, palette.accent, 0.25, 1) end

                label(row, string.format("%02d", visibleCount), UDim2.fromOffset(25, 43), UDim2.fromOffset(7, 0), 9, palette.muted, Enum.Font.GothamBold)
                local display = currentDisplay(entry)
                label(row, display, UDim2.new(1, -78, 1, 0), UDim2.fromOffset(34, 0), 10,
                    selected and palette.text or palette.muted,
                    state.displayMode == "id" and Enum.Font.Code or Enum.Font.GothamSemibold)

                local pick = make("TextButton", {
                    Size = UDim2.fromScale(1, 1),
                    BackgroundTransparency = 1,
                    Text = "",
                    AutoButtonColor = false,
                }, row)
                pick.MouseButton1Click:Connect(function()
                    setSelected(kind, entry)
                    renderDetail()
                    refresh()
                end)
            end
        end

        if visibleCount == 0 then
            local empty = make("Frame", {
                Size = UDim2.new(1, -2, 0, 58),
                BackgroundTransparency = 1,
            }, scroll)
            label(empty, #items == 0 and "Waiting for detections..." or "No matching entries.",
                UDim2.new(1, -10, 1, 0), UDim2.fromOffset(5, 0), 10, palette.muted, Enum.Font.Gotham)
        end
        renderDetail()
    end

    track(search:GetPropertyChangedSignal("Text"):Connect(refresh))

    track(modeButton.MouseButton1Click:Connect(function()
        state.displayMode = state.displayMode == "name" and "id" or "name"
        refresh()
    end))

    track(clearButton.MouseButton1Click:Connect(function()
        if kind == "animation" then
            state.animations = {}
            state.animationById = {}
            state.selectedAnimation = nil
        else
            state.audio = {}
            state.audioById = {}
            state.selectedAudio = nil
        end
        refresh()
        notify(kind == "animation" and "Animation log cleared." or "Audio log cleared.")
    end))

    track(copyButton.MouseButton1Click:Connect(function()
        local entry = selectedEntry(kind)
        if not entry then
            notify("Select an entry first.", true)
            return
        end
        copyText(entry.id)
    end))

    if kind == "animation" then
        track(playButton.MouseButton1Click:Connect(function()
            local entry = selectedEntry("animation")
            if not entry then
                notify("Select an animation first.", true)
                return
            end
            local character = LocalPlayer.Character
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
            if not animator then
                notify("Your character has no Animator.", true)
                return
            end

            if state.playingTrack then
                pcall(function() state.playingTrack:Stop(0.1) end)
                state.playingTrack = nil
            end

            local animation = Instance.new("Animation")
            animation.AnimationId = entry.uri
            local loaded, trackOrError = pcall(function()
                return animator:LoadAnimation(animation)
            end)
            if not loaded or not trackOrError then
                animation:Destroy()
                notify("Playback failed: " .. tostring(trackOrError), true)
                return
            end

            local animationTrack = trackOrError
            animationTrack.Looped = state.looped
            animationTrack:Play(0.1)
            state.playingTrack = animationTrack
            notify("Playing " .. entry.name .. ".")
            animationTrack.Stopped:Once(function()
                if state.playingTrack == animationTrack then
                    state.playingTrack = nil
                end
            end)
        end))

        track(stopButton.MouseButton1Click:Connect(function()
            if not state.playingTrack then
                notify("Nothing is playing.", true)
                return
            end
            pcall(function() state.playingTrack:Stop(0.1) end)
            state.playingTrack = nil
            notify("Playback stopped.")
        end))

        track(loopButton.MouseButton1Click:Connect(function()
            state.looped = not state.looped
            loopButton.Text = state.looped and "LOOP: ON" or "LOOP: OFF"
            loopButton.BackgroundColor3 = state.looped and palette.accentDark or palette.panel3
        end))

        track(exportButton.MouseButton1Click:Connect(function()
            local entry = selectedEntry("animation")
            if not entry then
                notify("Select an animation to export.", true)
                return
            end
            if state.exportBusy then
                notify("An export is already running.", true)
                return
            end
            state.exportBusy = true
            task.spawn(function()
                local ok, result = exportAnimation(entry)
                state.exportBusy = false
                notify(ok and ("Exported: " .. result) or result, not ok)
            end)
        end))

        track(manualButton.MouseButton1Click:Connect(function()
            local id = normalizeAssetId(manualBox.Text)
            if not id then
                notify("Enter a valid numeric animation ID.", true)
                return
            end
            local entry = addAnimation(id, "Animation " .. id, "Manual")
            setSelected("animation", entry)
            refresh()
            notify("Added manual animation " .. id .. ".")
        end))
    end

    track(Runtime.RefreshSignal.Event:Connect(function(refreshKind)
        if refreshKind == kind then refresh() end
    end))

    refresh()
    return page, refresh
end

Runtime.RefreshSignal = Instance.new("BindableEvent")

local animationPage, refreshAnimations = createListPage(
    "animations", "animation", "Animation Logger",
    "Live animation detections from your local character."
)

local audioPage, refreshAudio = createListPage(
    "audio", "audio", "Audio Logger",
    "Client-visible sound playback events and detected asset IDs."
)

local exportPage = makePage("exports")
pageHeader(exportPage, "Export Center", "Saved files and conversion activity.")
local exportInfo = card(exportPage, UDim2.new(1, -36, 0, 105), UDim2.fromOffset(18, 78))
label(exportInfo, "RBXM2ANIM FORMAT", UDim2.new(1, -24, 0, 20), UDim2.fromOffset(12, 10), 9, palette.accentHover, Enum.Font.GothamBold)
label(exportInfo,
    "ANIMUS writes the same binary KeyframeSequence format produced by your repaired RBXM2ANIM converter. Files are saved through the executor's writefile API.",
    UDim2.new(1, -24, 0, 54), UDim2.fromOffset(12, 34), 11, palette.text, Enum.Font.Gotham)
local exportHint = label(exportPage, "Output folder: ANIMUS/", UDim2.new(1, -190, 0, 22), UDim2.fromOffset(19, 194), 10, palette.muted, Enum.Font.Code)
local exportAllButton = button(exportPage, "EXPORT ALL", UDim2.fromOffset(132, 30), UDim2.new(1, -150, 0, 190), true)
local exportScrollCard = card(exportPage, UDim2.new(1, -36, 1, -244), UDim2.fromOffset(18, 225))
label(exportScrollCard, "RECENT EXPORTS", UDim2.new(1, -24, 0, 24), UDim2.fromOffset(12, 7), 9, palette.muted, Enum.Font.GothamBold)
local exportScroll = make("ScrollingFrame", {
    Position = UDim2.fromOffset(8, 34),
    Size = UDim2.new(1, -16, 1, -42),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    ScrollBarImageColor3 = palette.accent,
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    CanvasSize = UDim2.new(),
}, exportScrollCard)
make("UIListLayout", {
    Padding = UDim.new(0, 5),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, exportScroll)

local function refreshExports()
    for _, child in ipairs(exportScroll:GetChildren()) do
        if child:IsA("Frame") then child:Destroy() end
    end
    if #state.exportLog == 0 then
        local empty = make("Frame", {Size = UDim2.new(1, -2, 0, 52), BackgroundTransparency = 1}, exportScroll)
        label(empty, "No exports yet. Select an accessible animation and choose EXPORT .ANIM.",
            UDim2.new(1, -12, 1, 0), UDim2.fromOffset(6, 0), 10, palette.muted, Enum.Font.Gotham)
        return
    end
    for index, item in ipairs(state.exportLog) do
        local row = card(exportScroll, UDim2.new(1, -2, 0, 52), UDim2.new())
        row.LayoutOrder = index
        label(row, item.name, UDim2.new(1, -16, 0, 19), UDim2.fromOffset(9, 5), 10, palette.text, Enum.Font.GothamSemibold)
        label(row, item.filename .. "  •  " .. tostring(item.keyframes) .. " keyframes  •  " .. item.time,
            UDim2.new(1, -16, 0, 17), UDim2.fromOffset(9, 26), 8, palette.muted, Enum.Font.Code)
    end
end

track(exportAllButton.MouseButton1Click:Connect(function()
    if state.exportBusy then
        notify("An export is already running.", true)
        return
    end
    if #state.animations == 0 then
        notify("There are no logged animations to export.", true)
        return
    end
    state.exportBusy = true
    task.spawn(function()
        local completed, failed = 0, 0
        local total = #state.animations
        for index, entry in ipairs(state.animations) do
            if Runtime.Destroyed then break end
            notify("Bulk export " .. tostring(index) .. "/" .. tostring(total) .. ": " .. entry.id)
            local ok = exportAnimation(entry)
            if ok then completed += 1 else failed += 1 end
            task.wait(0.12)
        end
        state.exportBusy = false
        if Runtime.Destroyed then return end
        refreshExports()
        notify("Bulk export finished. Saved: " .. completed .. " • Failed: " .. failed, failed > 0)
    end)
end))

local settingsPage = makePage("settings")
pageHeader(settingsPage, "Settings", "Control capture behaviour and interface preferences.")
local settingsCard = card(settingsPage, UDim2.new(1, -36, 0, 230), UDim2.fromOffset(18, 78))

local function settingRow(parent, y, titleText, description, initial, callback)
    label(parent, titleText, UDim2.new(1, -110, 0, 20), UDim2.fromOffset(13, y), 11, palette.text, Enum.Font.GothamSemibold)
    label(parent, description, UDim2.new(1, -110, 0, 18), UDim2.fromOffset(13, y + 19), 9, palette.muted, Enum.Font.Gotham)
    local toggle = button(parent, initial and "ON" or "OFF", UDim2.fromOffset(62, 28), UDim2.new(1, -76, 0, y + 5), initial)
    toggle.BackgroundColor3 = initial and palette.accentDark or palette.panel3
    track(toggle.MouseButton1Click:Connect(function()
        local newValue = callback()
        toggle.Text = newValue and "ON" or "OFF"
        toggle.BackgroundColor3 = newValue and palette.accentDark or palette.panel3
    end))
end

settingRow(settingsCard, 13, "Animation logging", "Capture local-character Animator events.", state.autoAnimation, function()
    state.autoAnimation = not state.autoAnimation
    return state.autoAnimation
end)
settingRow(settingsCard, 68, "Audio logging", "Capture client-visible Sound playback events.", state.autoAudio, function()
    state.autoAudio = not state.autoAudio
    return state.autoAudio
end)
settingRow(settingsCard, 123, "Display names by default", "Switch the list display between names and IDs.", state.displayMode == "name", function()
    state.displayMode = state.displayMode == "name" and "id" or "name"
    Runtime.RefreshSignal:Fire("animation")
    Runtime.RefreshSignal:Fire("audio")
    return state.displayMode == "name"
end)

label(settingsPage, "ANIMUS • arsenic (@arrseniiic) & J.A.R.V.I.S.", UDim2.new(1, -36, 0, 22), UDim2.new(0, 19, 1, -31), 9, palette.muted, Enum.Font.GothamSemibold)

local navDefinitions = {
    { id = "animations", text = "ANIMATIONS", glyph = "A" },
    { id = "audio", text = "AUDIO", glyph = "S" },
    { id = "exports", text = "EXPORTS", glyph = "E" },
    { id = "settings", text = "SETTINGS", glyph = "⚙" },
}

local function showPage(id)
    state.page = id
    for name, page in pairs(pageFrames) do
        page.Visible = name == id
    end
    for name, nav in pairs(navButtons) do
        local active = name == id
        nav.BackgroundColor3 = active and palette.accentDark or palette.panel
        nav.TextColor3 = active and palette.text or palette.muted
    end
    if id == "exports" then refreshExports() end
end

for index, definition in ipairs(navDefinitions) do
    local nav = button(navHolder, definition.glyph .. "   " .. definition.text, UDim2.new(1, 0, 0, 34), UDim2.new(), false)
    nav.LayoutOrder = index
    nav.TextXAlignment = Enum.TextXAlignment.Left
    nav.TextSize = 10
    make("UIPadding", { PaddingLeft = UDim.new(0, 10) }, nav)
    navButtons[definition.id] = nav
    track(nav.MouseButton1Click:Connect(function()
        showPage(definition.id)
    end))
end

local statusBar = make("Frame", {
    Size = UDim2.new(1, -16, 0, 28),
    Position = UDim2.new(0, 8, 1, -36),
    BackgroundColor3 = palette.panel2,
    BorderSizePixel = 0,
}, sidebar)
round(statusBar, 6)
Runtime.StatusLabel = label(statusBar, "Ready.", UDim2.new(1, -12, 1, 0), UDim2.fromOffset(6, 0), 8, palette.success, Enum.Font.Gotham)

-- Window dragging (modern input-based implementation) ------------------------

local dragging = false
local dragInput
local dragStart
local startPosition

track(header.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        startPosition = root.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                dragging = false
            end
        end)
    end
end))

track(header.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch then
        dragInput = input
    end
end))

track(UserInputService.InputChanged:Connect(function(input)
    if dragging and input == dragInput then
        local delta = input.Position - dragStart
        root.Position = UDim2.new(
            startPosition.X.Scale, startPosition.X.Offset + delta.X,
            startPosition.Y.Scale, startPosition.Y.Offset + delta.Y
        )
    end
end))

track(closeButton.MouseButton1Click:Connect(function()
    Runtime.Destroyed = true
    disconnectAll(Runtime.Connections)
    disconnectAll(Runtime.CharacterConnections)
    if state.playingTrack then
        pcall(function() state.playingTrack:Stop(0.1) end)
    end
    pcall(function() Runtime.RefreshSignal:Destroy() end)
    gui:Destroy()
    if ENV[INSTANCE_KEY] == Runtime then
        ENV[INSTANCE_KEY] = nil
    end
end))

-- Animation capture ----------------------------------------------------------

local function connectAnimator(character)
    disconnectAll(Runtime.CharacterConnections)
    if not state.autoAnimation or not character then return end

    local humanoid = character:FindFirstChildOfClass("Humanoid")
        or character:WaitForChild("Humanoid", 6)
    if not humanoid then return end

    local animator = humanoid:FindFirstChildOfClass("Animator")
        or humanoid:WaitForChild("Animator", 6)
    if not animator then return end

    state.animator = animator

    local function recordTrack(animationTrack)
        if not state.autoAnimation or not animationTrack then return end
        local animation = animationTrack.Animation
        if not animation then return end
        local entry, added = addAnimation(animation.AnimationId, animation.Name, "Local Animator")
        if entry and added then
            Runtime.RefreshSignal:Fire("animation")
            notify("Animation detected: " .. entry.name)
        end
    end

    track(animator.AnimationPlayed:Connect(recordTrack), Runtime.CharacterConnections)
    for _, animationTrack in ipairs(animator:GetPlayingAnimationTracks()) do
        recordTrack(animationTrack)
    end
end

track(LocalPlayer.CharacterAdded:Connect(function(character)
    task.spawn(connectAnimator, character)
end))
track(LocalPlayer.CharacterRemoving:Connect(function()
    disconnectAll(Runtime.CharacterConnections)
    state.animator = nil
end))

if LocalPlayer.Character then
    task.spawn(connectAnimator, LocalPlayer.Character)
end

-- Audio capture --------------------------------------------------------------

local function attachSound(sound)
    if not state.autoAudio or not sound or not sound:IsA("Sound") then return end
    if state.soundConnections[sound] then return end

    local connection = sound.Played:Connect(function()
        if not state.autoAudio then return end
        local entry, added = addAudio(sound.SoundId, sound.Name, "Client Sound")
        if entry and added then
            Runtime.RefreshSignal:Fire("audio")
            notify("Audio detected: " .. entry.name)
        end
    end)
    state.soundConnections[sound] = connection
    track(connection)

    if sound.IsPlaying then
        local entry, added = addAudio(sound.SoundId, sound.Name, "Already Playing")
        if entry and added then
            Runtime.RefreshSignal:Fire("audio")
        end
    end
end

for _, descendant in ipairs(game:GetDescendants()) do
    if descendant:IsA("Sound") then
        attachSound(descendant)
    end
end

track(game.DescendantAdded:Connect(function(descendant)
    if descendant:IsA("Sound") then
        attachSound(descendant)
    end
end))

-- Keep the detection toggles effective without accumulating listeners.
track(RunService.Heartbeat:Connect(function()
    if Runtime.Destroyed then return end
    if state.autoAudio then
        -- Newly created sounds are connected by DescendantAdded.
    end
end))

showPage("animations")
notify("ANIMUS initialized. Waiting for detections.")

-- Small visual entrance.
root.BackgroundTransparency = 1
TweenService:Create(root, TweenInfo.new(0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
    BackgroundTransparency = 0,
}):Play()
