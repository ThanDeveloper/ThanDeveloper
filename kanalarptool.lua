--[[
    KANA LARP — Advanced Avatar Customization & Visual Preview Tool
    Language: Roblox Luau
    Target: PC, Tablet, and Mobile (Responsive UIScale + Touch-friendly controls)

    IMPORTANT API & PERSISTENCE NOTES:
    1. Local Visual Preview vs. Persistent Avatar Changes:
       - All equip, adjust, and body-swap operations in this script are LOCAL CLIENT-SIDE
         visual previews applied to the local player's character model. Other players in
         a standard FilteringEnabled server will NOT see client-only changes.
       - To save changes to the user's official Roblox avatar, the user must own the
         assets and trigger Roblox's AvatarEditorService (e.g., PromptSaveAvatar) inside
         a game that permits it. The "Save Official Avatar" button in Settings invokes
         AvatarEditorService:PromptSaveAvatar safely inside a pcall.
    2. Asset Loading Limitations:
       - MarketplaceService:GetProductInfo works on the client to fetch metadata (name,
         creator, asset type) and rbxthumb:// loads thumbnails without server code.
       - InsertService:LoadAsset is server-only in standard Roblox. On client environments
         that expose game:GetObjects, KANA LARP uses it to load Accessory/Clothing/BodyPart
         instances directly. In restricted client environments, it gracefully falls back to
         error reporting without crashing.
    3. Body Components (Headless Horseman & Korblox Deathspeaker):
       - Headless Head (Asset ID 134082579 / local transparency fallback): hides the Head
         mesh, face decal, and optional head attachments visually.
       - Korblox Right Leg (Asset ID 139607718 / local mesh fallback): attempts to load the
         official CharacterMesh / MeshPart; if unavailable on the client, applies the visual
         right-leg taper fallback cleanly.
       - Original avatar state is snapshotted at startup so Reset restores everything.
]]

--// Services
local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local CoreGui = game:GetService("CoreGui")

local AvatarEditorService = nil
pcall(function()
    AvatarEditorService = game:GetService("AvatarEditorService")
end)

local LocalPlayer = Players.LocalPlayer

--// Safe GUI parent (CoreGui if allowed, otherwise PlayerGui)
local function getGuiParent(): Instance
    local ok, parent = pcall(function()
        if gethui then
            return gethui()
        end
        return CoreGui
    end)
    if ok and parent then
        local testOk = pcall(function()
            local probe = Instance.new("Folder")
            probe.Parent = parent
            probe:Destroy()
        end)
        if testOk then
            return parent
        end
    end
    return LocalPlayer:WaitForChild("PlayerGui")
end

--// Destroy previous instance if re-executed
local GUI_NAME = "KANA_LARP_UI"
local guiParent = getGuiParent()
local existing = guiParent:FindFirstChild(GUI_NAME)
if existing then
    existing:Destroy()
end

--// Theme & Config
local Theme = {
    Bg = Color3.fromRGB(15, 7, 10),
    Surface = Color3.fromRGB(24, 11, 15),
    SurfaceAlt = Color3.fromRGB(36, 15, 21),
    Card = Color3.fromRGB(28, 12, 17),
    Border = Color3.fromRGB(96, 28, 42),
    Accent = Color3.fromRGB(210, 36, 62),
    AccentSoft = Color3.fromRGB(255, 92, 114),
    AccentDim = Color3.fromRGB(74, 14, 24),
    Text = Color3.fromRGB(248, 240, 242),
    TextMuted = Color3.fromRGB(178, 144, 152),
    Success = Color3.fromRGB(78, 212, 146),
    Warning = Color3.fromRGB(245, 178, 72),
    Danger = Color3.fromRGB(220, 48, 64),
    Font = Enum.Font.Gotham,
    FontMedium = Enum.Font.GothamMedium,
    FontBold = Enum.Font.GothamBold,
}

local AssetTypeNames = {
    [1] = "Image",
    [2] = "T-Shirt",
    [8] = "Hat",
    [11] = "Shirt",
    [12] = "Pants",
    [17] = "Head",
    [18] = "Face",
    [27] = "Torso",
    [28] = "Right Arm",
    [29] = "Left Arm",
    [30] = "Left Leg",
    [31] = "Right Leg",
    [41] = "Hair Accessory",
    [42] = "Face Accessory",
    [43] = "Neck Accessory",
    [44] = "Shoulder Accessory",
    [45] = "Front Accessory",
    [46] = "Back Accessory",
    [47] = "Waist Accessory",
    [64] = "T-Shirt Accessory",
    [65] = "Shirt Accessory",
    [66] = "Pants Accessory",
    [67] = "Jacket Accessory",
    [68] = "Sweater Accessory",
    [69] = "Shorts Accessory",
    [70] = "Left Shoe",
    [71] = "Right Shoe",
    [72] = "Dress/Skirt",
    [76] = "Eyebrow Accessory",
    [77] = "Eyelash Accessory",
    [79] = "Dynamic Head",
}

local LIMITS = {
    PosMin = -2,
    PosMax = 2,
    RotMin = -180,
    RotMax = 180,
    ScaleMin = 0.5,
    ScaleMax = 2.0,
}

local BODY_PRESETS = {
    Headless = {
        Name = "Headless Horseman Head",
        AssetId = 134082579,
        Slot = "Head",
        Thumb = "rbxthumb://type=Asset&id=134082579&w=150&h=150",
    },
    Korblox = {
        Name = "Korblox Deathspeaker Right Leg",
        AssetId = 139607718,
        Slot = "RightLeg",
        Thumb = "rbxthumb://type=Asset&id=139607718&w=150&h=150",
    },
}

local PRESET_FILE = "KANA_LARP_Outfits.json"

--// State
local State = {
    AnimationsEnabled = true,
    AutoReapplyOnSpawn = true,
    LastAppliedRig = nil,
    UIScale = 1.0,
    ActiveTab = "Dashboard",
    WindowOpen = true,
    EquippedAccessories = {}, -- [assetIdStr] = { id, name, category, instance, baseScale, baseC0, adjust = {px,py,pz,rx,ry,rz,sx,sy,sz} }
    SelectedAccessoryId = nil,
    BodySlots = {
        Head = nil,      -- { mode = "headless"|"asset", id = number, name = string }
        Torso = nil,
        LeftArm = nil,
        RightArm = nil,
        LeftLeg = nil,
        RightLeg = nil,  -- { mode = "korblox"|"asset", id = number, name = string }
    },
    OriginalSnapshot = nil,
    SavedOutfits = {},
    PreviewData = nil,   -- Last searched catalog item metadata
    Connections = {},
}

--// Utility: Tween
local function tween(obj: Instance, props: table, duration: number?, style: Enum.EasingStyle?, dir: Enum.EasingDirection?)
    if not State.AnimationsEnabled then
        for k, v in pairs(props) do
            obj[k] = v
        end
        return nil
    end
    local info = TweenInfo.new(
        duration or 0.2,
        style or Enum.EasingStyle.Quad,
        dir or Enum.EasingDirection.Out
    )
    local t = TweenService:Create(obj, info, props)
    t:Play()
    return t
end

--// Utility: Instance builder
local function create(className: string, props: table?, children: table?): Instance
    local inst = Instance.new(className)
    if props then
        for k, v in pairs(props) do
            inst[k] = v
        end
    end
    if children then
        for _, child in ipairs(children) do
            child.Parent = inst
        end
    end
    return inst
end

local function addCorner(parent: Instance, radius: number?): UICorner
    return create("UICorner", {
        CornerRadius = UDim.new(0, radius or 10),
        Parent = parent,
    }) :: UICorner
end

local function addStroke(parent: Instance, color: Color3?, thickness: number?, transparency: number?): UIStroke
    return create("UIStroke", {
        Color = color or Theme.Border,
        Thickness = thickness or 1,
        Transparency = transparency or 0.35,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
        Parent = parent,
    }) :: UIStroke
end

local function addPadding(parent: Instance, top: number, right: number?, bottom: number?, left: number?): UIPadding
    return create("UIPadding", {
        PaddingTop = UDim.new(0, top),
        PaddingRight = UDim.new(0, right or top),
        PaddingBottom = UDim.new(0, bottom or top),
        PaddingLeft = UDim.new(0, left or right or top),
        Parent = parent,
    }) :: UIPadding
end

local function addGradient(parent: Instance, c0: Color3, c1: Color3, rot: number?): UIGradient
    return create("UIGradient", {
        Color = ColorSequence.new(c0, c1),
        Rotation = rot or 135,
        Parent = parent,
    }) :: UIGradient
end

local AnimatedGradients = {}
local function addAnimatedBorder(parent: Instance, thickness: number?, transparency: number?): UIStroke
    local stroke = create("UIStroke", {
        Color = Color3.fromRGB(255, 255, 255),
        Thickness = thickness or 1.4,
        Transparency = transparency or 0.12,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
        Parent = parent,
    }) :: UIStroke
    local grad = create("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0.0, Color3.fromRGB(92, 10, 22)),
            ColorSequenceKeypoint.new(0.35, Color3.fromRGB(225, 34, 62)),
            ColorSequenceKeypoint.new(0.55, Color3.fromRGB(255, 120, 136)),
            ColorSequenceKeypoint.new(0.75, Color3.fromRGB(165, 20, 42)),
            ColorSequenceKeypoint.new(1.0, Color3.fromRGB(92, 10, 22)),
        }),
        Rotation = 0,
        Parent = stroke,
    }) :: UIGradient
    table.insert(AnimatedGradients, grad)
    return stroke
end

local function getThumbUrl(assetId: number): string
    return string.format("rbxthumb://type=Asset&id=%d&w=420&h=420", assetId)
end

local function roundNum(n: number, decimals: number?): number
    local mult = 10 ^ (decimals or 2)
    return math.floor(n * mult + 0.5) / mult
end

local function defaultAdjust()
    return {
        px = 0, py = 0, pz = 0,
        rx = 0, ry = 0, rz = 0,
        sx = 1, sy = 1, sz = 1,
    }
end

--// File persistence (optional executor APIs)
local function canUseFiles(): boolean
    return typeof(writefile) == "function" and typeof(readfile) == "function" and typeof(isfile) == "function"
end

local function saveOutfitsToDisk()
    if not canUseFiles() then return end
    pcall(function()
        writefile(PRESET_FILE, HttpService:JSONEncode(State.SavedOutfits))
    end)
end

local function loadOutfitsFromDisk()
    if not canUseFiles() then return end
    pcall(function()
        if isfile(PRESET_FILE) then
            local raw = readfile(PRESET_FILE)
            local decoded = HttpService:JSONDecode(raw)
            if typeof(decoded) == "table" then
                State.SavedOutfits = decoded
            end
        end
    end)
end

loadOutfitsFromDisk()

--// ScreenGui Root
local ScreenGui = create("ScreenGui", {
    Name = GUI_NAME,
    ResetOnSpawn = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    IgnoreGuiInset = true,
    Parent = guiParent,
})

--// Notification Container
local NotifyContainer = create("Frame", {
    Name = "Notifications",
    AnchorPoint = Vector2.new(1, 1),
    Position = UDim2.new(1, -18, 1, -18),
    Size = UDim2.new(0, 310, 1, -36),
    BackgroundTransparency = 1,
    ZIndex = 100,
    Parent = ScreenGui,
})

create("UIListLayout", {
    SortOrder = Enum.SortOrder.LayoutOrder,
    VerticalAlignment = Enum.VerticalAlignment.Bottom,
    HorizontalAlignment = Enum.HorizontalAlignment.Right,
    Padding = UDim.new(0, 8),
    Parent = NotifyContainer,
})

local function notify(title: string, message: string, kind: string?)
    local accent = Theme.Accent
    if kind == "success" then
        accent = Theme.Success
    elseif kind == "warning" then
        accent = Theme.Warning
    elseif kind == "error" then
        accent = Theme.Danger
    end

    local card = create("Frame", {
        Size = UDim2.new(1, 0, 0, 62),
        BackgroundColor3 = Theme.Surface,
        BackgroundTransparency = 1,
        ClipsDescendants = true,
        ZIndex = 101,
        Parent = NotifyContainer,
    })
    addCorner(card, 10)
    local stroke = addStroke(card, accent, 1, 1)

    local bar = create("Frame", {
        Size = UDim2.new(0, 3, 1, -16),
        Position = UDim2.new(0, 8, 0, 8),
        BackgroundColor3 = accent,
        BorderSizePixel = 0,
        ZIndex = 102,
        Parent = card,
    })
    addCorner(bar, 2)

    local titleLbl = create("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 20, 0, 9),
        Size = UDim2.new(1, -28, 0, 18),
        Font = Theme.FontBold,
        Text = title,
        TextColor3 = Theme.Text,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTransparency = 1,
        ZIndex = 102,
        Parent = card,
    })

    local msgLbl = create("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 20, 0, 28),
        Size = UDim2.new(1, -28, 0, 26),
        Font = Theme.Font,
        Text = message,
        TextColor3 = Theme.TextMuted,
        TextSize = 11,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        TextTransparency = 1,
        ZIndex = 102,
        Parent = card,
    })

    tween(card, { BackgroundTransparency = 0.08 }, 0.22)
    tween(stroke, { Transparency = 0.25 }, 0.22)
    tween(titleLbl, { TextTransparency = 0 }, 0.22)
    tween(msgLbl, { TextTransparency = 0 }, 0.22)

    task.delay(3.2, function()
        if not card.Parent then return end
        tween(card, { BackgroundTransparency = 1 }, 0.22)
        tween(stroke, { Transparency = 1 }, 0.22)
        tween(titleLbl, { TextTransparency = 1 }, 0.22)
        tween(msgLbl, { TextTransparency = 1 }, 0.22)
        task.wait(0.24)
        card:Destroy()
    end)
end

--// Floating Toggle Button (PC + Mobile)
local FloatingBtn = create("TextButton", {
    Name = "FloatingToggle",
    Position = UDim2.new(0, 16, 0.5, -22),
    Size = UDim2.new(0, 44, 0, 44),
    BackgroundColor3 = Theme.Surface,
    Text = "KL",
    Font = Theme.FontBold,
    TextSize = 14,
    TextColor3 = Theme.Text,
    AutoButtonColor = false,
    ZIndex = 90,
    Parent = ScreenGui,
})
addCorner(FloatingBtn, 22)
addAnimatedBorder(FloatingBtn, 1.8, 0.05)
addGradient(FloatingBtn, Color3.fromRGB(48, 12, 20), Color3.fromRGB(128, 18, 36), 135)

--// Main Window
local MainWindow = create("Frame", {
    Name = "MainWindow",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.new(0.5, 0, 0.5, 0),
    Size = UDim2.new(0, 860, 0, 540),
    BackgroundColor3 = Theme.Bg,
    BackgroundTransparency = 0.16,
    ClipsDescendants = true,
    Parent = ScreenGui,
})
addCorner(MainWindow, 16)
addAnimatedBorder(MainWindow, 1.6, 0.08)
addGradient(MainWindow, Color3.fromRGB(28, 10, 14), Color3.fromRGB(12, 5, 7), 135)

local MainScale = create("UIScale", {
    Scale = 1,
    Parent = MainWindow,
})

local function updateResponsiveScale()
    local cam = workspace.CurrentCamera
    if not cam then return end
    local vp = cam.ViewportSize
    local baseScale = math.min((vp.X - 24) / 860, (vp.Y - 24) / 540, 1.05)
    baseScale = math.clamp(baseScale, 0.52, 1.15)
    MainScale.Scale = math.clamp(baseScale * State.UIScale, 0.45, 1.25)
end
updateResponsiveScale()

if workspace.CurrentCamera then
    table.insert(State.Connections, workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsiveScale))
end

--// Draggable Window Helper
local function makeDraggable(dragHandle: GuiObject, target: GuiObject)
    local dragging = false
    local dragStart, startPos

    dragHandle.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = target.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                end
            end)
        end
    end)

    UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            target.Position = UDim2.new(
                startPos.X.Scale,
                startPos.X.Offset + delta.X,
                startPos.Y.Scale,
                startPos.Y.Offset + delta.Y
            )
        end
    end)
end

--// Top Bar
local TopBar = create("Frame", {
    Name = "TopBar",
    Size = UDim2.new(1, 0, 0, 48),
    BackgroundColor3 = Theme.Surface,
    BackgroundTransparency = 0.34,
    BorderSizePixel = 0,
    Parent = MainWindow,
})

create("Frame", {
    AnchorPoint = Vector2.new(0, 1),
    Position = UDim2.new(0, 0, 1, 0),
    Size = UDim2.new(1, 0, 0, 1),
    BackgroundColor3 = Theme.Border,
    BackgroundTransparency = 0.5,
    BorderSizePixel = 0,
    Parent = TopBar,
})

local BrandDot = create("Frame", {
    Position = UDim2.new(0, 16, 0.5, -6),
    Size = UDim2.new(0, 12, 0, 12),
    BackgroundColor3 = Theme.Accent,
    BorderSizePixel = 0,
    Parent = TopBar,
})
addCorner(BrandDot, 6)

create("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.new(0, 36, 0, 0),
    Size = UDim2.new(0, 180, 1, 0),
    Font = Theme.FontBold,
    Text = "KANA LARP",
    TextColor3 = Theme.Text,
    TextSize = 15,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = TopBar,
})

create("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.new(0, 132, 0, 0),
    Size = UDim2.new(0, 260, 1, 0),
    Font = Theme.Font,
    Text = "Local Preview Studio  •  v1.0",
    TextColor3 = Theme.TextMuted,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = TopBar,
})

local CloseBtn = create("TextButton", {
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -14, 0.5, 0),
    Size = UDim2.new(0, 30, 0, 30),
    BackgroundColor3 = Theme.SurfaceAlt,
    Text = "×",
    Font = Theme.FontBold,
    TextSize = 18,
    TextColor3 = Theme.TextMuted,
    AutoButtonColor = false,
    Parent = TopBar,
})
addCorner(CloseBtn, 8)

local MinBtn = create("TextButton", {
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -50, 0.5, 0),
    Size = UDim2.new(0, 30, 0, 30),
    BackgroundColor3 = Theme.SurfaceAlt,
    Text = "–",
    Font = Theme.FontBold,
    TextSize = 16,
    TextColor3 = Theme.TextMuted,
    AutoButtonColor = false,
    Parent = TopBar,
})
addCorner(MinBtn, 8)

makeDraggable(TopBar, MainWindow)
makeDraggable(FloatingBtn, FloatingBtn)

--// Sidebar Navigation
local Sidebar = create("Frame", {
    Name = "Sidebar",
    Position = UDim2.new(0, 0, 0, 48),
    Size = UDim2.new(0, 196, 1, -48),
    BackgroundColor3 = Theme.Surface,
    BackgroundTransparency = 0.48,
    BorderSizePixel = 0,
    Parent = MainWindow,
})

create("Frame", {
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, 0, 0, 0),
    Size = UDim2.new(0, 1, 1, 0),
    BackgroundColor3 = Theme.Border,
    BackgroundTransparency = 0.5,
    BorderSizePixel = 0,
    Parent = Sidebar,
})

local NavList = create("ScrollingFrame", {
    Size = UDim2.new(1, 0, 1, -64),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 2,
    ScrollBarImageColor3 = Theme.Accent,
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    Parent = Sidebar,
})
addPadding(NavList, 12, 10, 12, 10)
create("UIListLayout", {
    SortOrder = Enum.SortOrder.LayoutOrder,
    Padding = UDim.new(0, 6),
    Parent = NavList,
})

--// Mode badge at bottom of sidebar
local ModeBadge = create("Frame", {
    AnchorPoint = Vector2.new(0, 1),
    Position = UDim2.new(0, 10, 1, -10),
    Size = UDim2.new(1, -20, 0, 44),
    BackgroundColor3 = Theme.SurfaceAlt,
    BackgroundTransparency = 0.25,
    Parent = Sidebar,
})
addCorner(ModeBadge, 10)
addStroke(ModeBadge, Theme.Warning, 1, 0.55)

create("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.new(0, 10, 0, 6),
    Size = UDim2.new(1, -20, 0, 16),
    Font = Theme.FontBold,
    Text = "CLIENT PREVIEW MODE",
    TextColor3 = Theme.Warning,
    TextSize = 10,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = ModeBadge,
})

create("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.new(0, 10, 0, 22),
    Size = UDim2.new(1, -20, 0, 16),
    Font = Theme.Font,
    Text = "Visual changes stay local",
    TextColor3 = Theme.TextMuted,
    TextSize = 10,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = ModeBadge,
})

--// Content Area
local ContentArea = create("Frame", {
    Name = "ContentArea",
    Position = UDim2.new(0, 196, 0, 48),
    Size = UDim2.new(1, -196, 1, -48),
    BackgroundTransparency = 1,
    ClipsDescendants = true,
    Parent = MainWindow,
})

--// UI Factory Helpers
local function makeButton(parent: Instance, text: string, bg: Color3?, size: UDim2?): TextButton
    local btnColor = bg or Theme.Accent
    local btn = create("TextButton", {
        Size = size or UDim2.new(0, 120, 0, 34),
        BackgroundColor3 = btnColor,
        Text = text,
        Font = Theme.FontMedium,
        TextSize = 12,
        TextColor3 = Theme.Text,
        AutoButtonColor = false,
        Parent = parent,
    })
    addCorner(btn, 8)

    btn.MouseEnter:Connect(function()
        tween(btn, { BackgroundColor3 = btnColor:Lerp(Color3.new(1, 1, 1), 0.12) }, 0.14)
    end)
    btn.MouseLeave:Connect(function()
        tween(btn, { BackgroundColor3 = btnColor }, 0.14)
    end)
    btn.MouseButton1Down:Connect(function()
        tween(btn, { BackgroundTransparency = 0.2 }, 0.08)
    end)
    btn.MouseButton1Up:Connect(function()
        tween(btn, { BackgroundTransparency = 0 }, 0.12)
    end)
    return btn :: TextButton
end

local function makeCard(parent: Instance, size: UDim2?): Frame
    local card = create("Frame", {
        Size = size or UDim2.new(1, 0, 0, 80),
        BackgroundColor3 = Theme.Card,
        BackgroundTransparency = 0.30,
        Parent = parent,
    })
    addCorner(card, 12)
    addStroke(card, Theme.Border, 1, 0.45)
    return card :: Frame
end

local function makeSectionTitle(parent: Instance, text: string, subtitle: string?): Frame
    local holder = create("Frame", {
        Size = UDim2.new(1, 0, 0, subtitle and 40 or 24),
        BackgroundTransparency = 1,
        Parent = parent,
    })
    create("TextLabel", {
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 0, 22),
        Font = Theme.FontBold,
        Text = text,
        TextColor3 = Theme.Text,
        TextSize = 16,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = holder,
    })
    if subtitle then
        create("TextLabel", {
            BackgroundTransparency = 1,
            Position = UDim2.new(0, 0, 0, 22),
            Size = UDim2.new(1, 0, 0, 16),
            Font = Theme.Font,
            Text = subtitle,
            TextColor3 = Theme.TextMuted,
            TextSize = 11,
            TextXAlignment = Enum.TextXAlignment.Left,
            Parent = holder,
        })
    end
    return holder :: Frame
end

--// Tab Pages
local Pages = {}
local NavButtons = {}
local TAB_ORDER = {
    "Dashboard",
    "Catalog Search",
    "Accessories",
    "Adjustments",
    "Body Customization",
    "Saved Outfits",
    "Settings",
}

local function makePage(name: string): ScrollingFrame
    local page = create("ScrollingFrame", {
        Name = name,
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = Theme.Accent,
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        Visible = false,
        Parent = ContentArea,
    })
    addPadding(page, 16, 18, 18, 18)
    create("UIListLayout", {
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 12),
        Parent = page,
    })
    Pages[name] = page
    return page :: ScrollingFrame
end

local switchTab -- forward declaration

for idx, tabName in ipairs(TAB_ORDER) do
    makePage(tabName)

    local btn = create("TextButton", {
        Name = tabName,
        LayoutOrder = idx,
        Size = UDim2.new(1, 0, 0, 36),
        BackgroundColor3 = Theme.SurfaceAlt,
        BackgroundTransparency = 1,
        Text = "   " .. tabName,
        Font = Theme.FontMedium,
        TextSize = 12,
        TextColor3 = Theme.TextMuted,
        TextXAlignment = Enum.TextXAlignment.Left,
        AutoButtonColor = false,
        Parent = NavList,
    })
    addCorner(btn, 8)

    local indicator = create("Frame", {
        Name = "Indicator",
        Position = UDim2.new(0, 0, 0.5, -9),
        Size = UDim2.new(0, 3, 0, 18),
        BackgroundColor3 = Theme.Accent,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Parent = btn,
    })
    addCorner(indicator, 2)

    btn.MouseButton1Click:Connect(function()
        switchTab(tabName)
    end)

    NavButtons[tabName] = btn
end

--// =========================================================================
--// AVATAR SNAPSHOT, ACCESSORY & BODY ENGINE
--// =========================================================================

local function findAllLocalRigs(): { Model }
    local rigs = {}
    local seen = {}
    local targetName = LocalPlayer.Name

    local function isVisualRig(m: Instance): boolean
        -- Evade's Workspace.Players.<Name> is a physics hitbox with NO Head and NO Torso.
        -- Only target real visual rigs (Workspace.Rigs.<Name>) that have Head + Torso/UpperTorso.
        return m:FindFirstChild("Head") ~= nil and (m:FindFirstChild("Torso") ~= nil or m:FindFirstChild("UpperTorso") ~= nil)
    end

    local function push(m)
        if m and m:IsA("Model") and m.Parent and not seen[m] then
            if isVisualRig(m) then
                seen[m] = true
                table.insert(rigs, m)
            end
        end
    end

    local function scanFolder(folder: Instance?)
        if not folder then return end
        for _, child in ipairs(folder:GetChildren()) do
            if child.Name == targetName then
                push(child)
            end
        end
    end

    push(LocalPlayer.Character)
    scanFolder(workspace:FindFirstChild("Players"))
    scanFolder(workspace:FindFirstChild("Rigs"))

    local wsGame = workspace:FindFirstChild("Game")
    if wsGame then
        scanFolder(wsGame:FindFirstChild("Players"))
    end
    scanFolder(workspace:FindFirstChild("PlayerCache"))

    return rigs
end

local function getCharacter(): (Model?, Humanoid?)
    local rigs = findAllLocalRigs()
    if #rigs > 0 then
        return rigs[1], rigs[1]:FindFirstChildOfClass("Humanoid")
    end
    return nil, nil
end

local function getMenuFallbackRig(): Model?
    local rs = game:GetService("ReplicatedStorage")
    local assets = rs:FindFirstChild("Assets")
    if not assets then return nil end
    local charFolder = assets:FindFirstChild("Character")
    if charFolder then
        local r15 = charFolder:FindFirstChild("R15")
        if r15 and r15:IsA("Model") then return r15 end
        local r6 = charFolder:FindFirstChild("R6")
        if r6 and r6:IsA("Model") then return r6 end
    end
    local backup = assets:FindFirstChild("BackupRig")
    if backup and backup:IsA("Model") then return backup end
    return nil
end

local function snapshotOriginalAvatar()
    local char, hum = getCharacter()
    if not char or not hum then return end

    local snap = {
        HeadTransparency = 0,
        FaceTransparency = 0,
        FaceTexture = nil,
        HeadMeshId = nil,
        HeadScale = nil,
        RightLegTransparency = {},
        RightLegColor = nil,
        RightLegMesh = nil,
        OriginalAccessories = {},
        OriginalShirt = nil,
        OriginalPants = nil,
        OriginalTShirt = nil,
        BodyParts = {},
    }

    local head = char:FindFirstChild("Head")
    if head and head:IsA("BasePart") then
        snap.HeadTransparency = head.Transparency
        local face = head:FindFirstChild("face")
        if face and face:IsA("Decal") then
            snap.FaceTransparency = face.Transparency
            snap.FaceTexture = face.Texture
        end
        local hm = head:FindFirstChildOfClass("SpecialMesh")
        if hm then
            snap.HeadMeshId = hm.MeshId
            snap.HeadScale = hm.Scale
        end
    end

    for _, partName in ipairs({ "Right Leg", "RightUpperLeg", "RightLowerLeg", "RightFoot" }) do
        local p = char:FindFirstChild(partName)
        if p and p:IsA("BasePart") then
            snap.RightLegTransparency[partName] = p.Transparency
            if not snap.RightLegColor then
                snap.RightLegColor = p.Color
            end
        end
    end

    local charMesh = char:FindFirstChildOfClass("CharacterMesh")
    if charMesh and charMesh.BodyPart == Enum.BodyPart.RightLeg then
        snap.RightLegMesh = charMesh:Clone()
    end

    for _, child in ipairs(char:GetChildren()) do
        if child:IsA("Accessory") then
            table.insert(snap.OriginalAccessories, child.Name)
        elseif child:IsA("Shirt") then
            snap.OriginalShirt = child.ShirtTemplate
        elseif child:IsA("Pants") then
            snap.OriginalPants = child.PantsTemplate
        elseif child:IsA("ShirtGraphic") then
            snap.OriginalTShirt = child.Graphic
        end
    end

    State.OriginalSnapshot = snap
end

--// Forward UI refresh callbacks
local refreshDashboard
local refreshAccessoriesList
local refreshAdjustmentsUI
local refreshBodyUI
local refreshSavedOutfitsUI
local syncViewportPreview

--// Load asset safely on client
local function loadAssetObjects(assetId: number): (boolean, { Instance }?, string?)
    if typeof(game.GetObjects) == "function" then
        local ok, objs = pcall(function()
            return game:GetObjects("rbxassetid://" .. tostring(assetId))
        end)
        if ok and objs and #objs > 0 then
            return true, objs, nil
        end
        return false, nil, "Failed to load asset objects via GetObjects."
    end
    return false, nil, "Client GetObjects API is unavailable in this environment."
end

--// Find weld or attachment inside accessory handle (R6 + R15 + RigidConstraint)
local function findAccessoryWeld(acc: Accessory): Weld?
    local handle = acc:FindFirstChild("Handle")
    if not handle then return nil end
    local w = handle:FindFirstChild("AccessoryWeld")
    if w and w:IsA("Weld") then return w end
    for _, desc in ipairs(handle:GetDescendants()) do
        if desc:IsA("Weld") then
            return desc
        end
    end
    return nil
end

local function findAccessoryAttachment(acc: Accessory): Attachment?
    local handle = acc:FindFirstChild("Handle")
    if not handle then return nil end
    return handle:FindFirstChildOfClass("Attachment")
end

--// Apply adjustment transforms to a single equipped accessory
local function applyAccessoryAdjustment(entry)
    local key = tostring(entry.id)
    local targets = {}
    for _, rig in ipairs(findAllLocalRigs()) do
        local a = rig:FindFirstChild("KANA_ACC_" .. key)
        if a and a:IsA("Accessory") then
            table.insert(targets, a)
        end
    end
    if #targets == 0 and entry.instance and entry.instance.Parent then
        table.insert(targets, entry.instance)
    end
    for _, acc in ipairs(targets) do
    local handle = acc:FindFirstChild("Handle")
    if not handle or not handle:IsA("BasePart") then return end

    local adj = entry.adjust
    local offsetCF = CFrame.new(adj.px, adj.py, adj.pz)
        * CFrame.Angles(math.rad(adj.rx), math.rad(adj.ry), math.rad(adj.rz))

    local weld = findAccessoryWeld(acc)
    if weld and entry.baseC0 then
        weld.C0 = entry.baseC0 * offsetCF
    else
        local att = findAccessoryAttachment(acc)
        if att and entry.baseAttachmentCF then
            att.CFrame = entry.baseAttachmentCF * offsetCF
        end
    end

    local mesh = handle:FindFirstChildOfClass("SpecialMesh")
    if mesh and entry.baseMeshScale then
        mesh.Scale = Vector3.new(
            entry.baseMeshScale.X * adj.sx,
            entry.baseMeshScale.Y * adj.sy,
            entry.baseMeshScale.Z * adj.sz
        )
    elseif entry.basePartSize then
        handle.Size = Vector3.new(
            entry.basePartSize.X * adj.sx,
            entry.basePartSize.Y * adj.sy,
            entry.basePartSize.Z * adj.sz
        )
    end
    end
end

--// Manual client-side accessory welding (reliable on both R6 & R15 Evade rigs)
local function attachAccessoryManually(char: Model, acc: Accessory): (Weld?, Attachment?)
    local handle = acc:FindFirstChild("Handle")
    if not handle or not handle:IsA("BasePart") then
        acc.Parent = char
        return nil, nil
    end

    handle.CanCollide = false
    handle.Massless = true
    handle.Anchored = false

    -- Clear any stale welds left over from catalog asset
    for _, d in ipairs(handle:GetDescendants()) do
        if d:IsA("Weld") or d:IsA("WeldConstraint") or d:IsA("RigidConstraint") then
            d:Destroy()
        end
    end

    local handleAtt = handle:FindFirstChildOfClass("Attachment")
    local targetPart: BasePart? = nil
    local targetAtt: Attachment? = nil

    if handleAtt then
        for _, child in ipairs(char:GetChildren()) do
            if child:IsA("BasePart") then
                local att = child:FindFirstChild(handleAtt.Name)
                if att and att:IsA("Attachment") then
                    targetPart = child
                    targetAtt = att
                    break
                end
            end
        end
    end

    if not targetPart then
        targetPart = char:FindFirstChild("Head") or char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso")
    end

    acc.Parent = char

    if targetPart then
        local weld = Instance.new("Weld")
        weld.Name = "AccessoryWeld"
        weld.Part0 = handle
        weld.Part1 = targetPart
        if handleAtt and targetAtt then
            weld.C0 = handleAtt.CFrame
            weld.C1 = targetAtt.CFrame
        else
            weld.C0 = CFrame.new()
            weld.C1 = CFrame.new(0, 0.5, 0)
        end
        weld.Parent = handle
        return weld, handleAtt
    end

    return nil, handleAtt
end

--// Equip accessory or clothing by Asset ID
local function equipAssetById(assetId: number, presetAdjust: table?, forceReapply: boolean?)
    local key = tostring(assetId)
    if not forceReapply and State.EquippedAccessories[key] and State.EquippedAccessories[key].instance and State.EquippedAccessories[key].instance.Parent then
        notify("Already Equipped", "Asset " .. key .. " is already on your avatar.", "warning")
        return false
    end

    local infoOk, info = pcall(function()
        return MarketplaceService:GetProductInfo(assetId, Enum.InfoType.Asset)
    end)
    if not infoOk or not info then
        notify("Lookup Failed", "Invalid or unavailable Asset ID: " .. key, "error")
        return false
    end

    local category = AssetTypeNames[info.AssetTypeId] or ("Type " .. tostring(info.AssetTypeId))
    local char = getCharacter()

    -- Queue item if player is still in the menu/lobby so it applies when spawning into a round
    if not char then
        State.EquippedAccessories[key] = {
            id = assetId,
            name = info.Name,
            category = category,
            instance = nil,
            isAccessory = true,
            adjust = presetAdjust or defaultAdjust(),
            baseC0 = nil,
            baseAttachmentCF = nil,
            baseMeshScale = nil,
            basePartSize = nil,
        }
        State.SelectedAccessoryId = key
        notify("Queued for Round", info.Name .. " will attach when your character spawns.", "warning")
        if refreshAccessoriesList then refreshAccessoriesList() end
        if refreshAdjustmentsUI then refreshAdjustmentsUI() end
        if refreshDashboard then refreshDashboard() end
        return true
    end

    local ok, objs, err = loadAssetObjects(assetId)
    if not ok or not objs then
        notify("Load Limited", err or "Cannot load asset on this client.", "error")
        return false
    end

    local appliedInstance = nil
    local attachedWeld = nil
    local attachedAtt = nil

    for _, obj in ipairs(objs) do
        if obj:IsA("Accessory") then
            local allRigs = findAllLocalRigs()
            for rIdx, rig in ipairs(allRigs) do
                -- Skip physics-only hitbox rigs that have no Head or Torso
                if not rig:FindFirstChild("Head") and not rig:FindFirstChild("Torso") and not rig:FindFirstChild("UpperTorso") then
                    continue
                end
                local existingAcc = rig:FindFirstChild("KANA_ACC_" .. key)
                if existingAcc then existingAcc:Destroy() end
                local targetObj = (not appliedInstance) and obj or obj:Clone()
                targetObj.Name = "KANA_ACC_" .. key
                local w, a = attachAccessoryManually(rig, targetObj)
                if not appliedInstance then
                    attachedWeld, attachedAtt = w, a
                    appliedInstance = targetObj
                end
            end
            break
        elseif obj:IsA("Shirt") then
            local cur = char:FindFirstChildOfClass("Shirt") or Instance.new("Shirt", char)
            cur.ShirtTemplate = obj.ShirtTemplate
            appliedInstance = cur
            break
        elseif obj:IsA("Pants") then
            local cur = char:FindFirstChildOfClass("Pants") or Instance.new("Pants", char)
            cur.PantsTemplate = obj.PantsTemplate
            appliedInstance = cur
            break
        elseif obj:IsA("ShirtGraphic") then
            local cur = char:FindFirstChildOfClass("ShirtGraphic") or Instance.new("ShirtGraphic", char)
            cur.Graphic = obj.Graphic
            appliedInstance = cur
            break
        elseif obj:IsA("Decal") and info.AssetTypeId == 18 then
            local head = char:FindFirstChild("Head")
            if head then
                local face = head:FindFirstChild("face")
                if face and face:IsA("Decal") then
                    face.Texture = obj.Texture
                    appliedInstance = face
                    break
                end
            end
        end
    end

    if not appliedInstance then
        notify("Unsupported Asset", info.Name .. " (" .. category .. ") could not be mounted as an accessory/clothing.", "warning")
        return false
    end

    local entry = {
        id = assetId,
        name = info.Name,
        category = category,
        instance = appliedInstance,
        isAccessory = appliedInstance:IsA("Accessory"),
        adjust = presetAdjust or defaultAdjust(),
        baseC0 = attachedWeld and attachedWeld.C0 or nil,
        baseAttachmentCF = attachedAtt and attachedAtt.CFrame or nil,
        baseMeshScale = nil,
        basePartSize = nil,
    }

    if entry.isAccessory then
        local handle = appliedInstance:FindFirstChild("Handle")
        if handle and handle:IsA("BasePart") then
            entry.basePartSize = handle.Size
            local mesh = handle:FindFirstChildOfClass("SpecialMesh")
            if mesh then
                entry.baseMeshScale = mesh.Scale
            end
        end
        applyAccessoryAdjustment(entry)
    end

    State.EquippedAccessories[key] = entry
    State.SelectedAccessoryId = key

    if not forceReapply then
        notify("Equipped (Local)", info.Name, "success")
    end
    if refreshAccessoriesList then refreshAccessoriesList() end
    if refreshAdjustmentsUI then refreshAdjustmentsUI() end
    if refreshDashboard then refreshDashboard() end
    if syncViewportPreview then syncViewportPreview() end
    return true
end

--// Remove a single equipped accessory
local function removeAccessory(key: string)
    local entry = State.EquippedAccessories[key]
    if not entry then return end

    if entry.isAccessory then
        for _, rig in ipairs(findAllLocalRigs()) do
            local acc = rig:FindFirstChild("KANA_ACC_" .. key)
            if acc then acc:Destroy() end
        end
        if entry.instance and entry.instance.Parent then
            entry.instance:Destroy()
        end
    elseif entry.instance and entry.instance:IsA("Shirt") and State.OriginalSnapshot and State.OriginalSnapshot.OriginalShirt then
        entry.instance.ShirtTemplate = State.OriginalSnapshot.OriginalShirt
    elseif entry.instance and entry.instance:IsA("Pants") and State.OriginalSnapshot and State.OriginalSnapshot.OriginalPants then
        entry.instance.PantsTemplate = State.OriginalSnapshot.OriginalPants
    elseif entry.instance and entry.instance:IsA("ShirtGraphic") and State.OriginalSnapshot and State.OriginalSnapshot.OriginalTShirt then
        entry.instance.Graphic = State.OriginalSnapshot.OriginalTShirt
    elseif entry.instance and entry.instance:IsA("Decal") and State.OriginalSnapshot and State.OriginalSnapshot.FaceTexture then
        entry.instance.Texture = State.OriginalSnapshot.FaceTexture
    end

    State.EquippedAccessories[key] = nil
    if State.SelectedAccessoryId == key then
        State.SelectedAccessoryId = nil
        for k in pairs(State.EquippedAccessories) do
            if State.EquippedAccessories[k].isAccessory then
                State.SelectedAccessoryId = k
                break
            end
        end
    end

    notify("Removed", entry.name, "warning")
    if refreshAccessoriesList then refreshAccessoriesList() end
    if refreshAdjustmentsUI then refreshAdjustmentsUI() end
    if refreshDashboard then refreshDashboard() end
    if syncViewportPreview then syncViewportPreview() end
end

local function removeAllCustomAccessories()
    local keys = {}
    for k in pairs(State.EquippedAccessories) do
        table.insert(keys, k)
    end
    for _, k in ipairs(keys) do
        removeAccessory(k)
    end
end

--// Body Customization Engine
local function clearKorbloxDecor(char: Model)
    for _, child in ipairs(char:GetChildren()) do
        if child.Name == "KANA_KorbloxMesh" or child.Name == "KANA_KorbloxDecor" then
            child:Destroy()
        end
    end
end

local function applyHeadless(enable: boolean, silent: boolean?)
    local rigs = findAllLocalRigs()
    if enable then
        State.BodySlots.Head = { mode = "headless", id = BODY_PRESETS.Headless.AssetId, name = BODY_PRESETS.Headless.Name }
        if #rigs == 0 then
            if not silent then
                notify("Headless Queued", "Will apply as soon as you spawn into a round.", "warning")
            end
            if refreshBodyUI then refreshBodyUI() end
            if refreshDashboard then refreshDashboard() end
            return
        end
        for _, rig in ipairs(rigs) do
            local head = rig:FindFirstChild("Head")
            if head and head:IsA("BasePart") then
                head.Transparency = 1
                local face = head:FindFirstChild("face")
                if face and face:IsA("Decal") then
                    face.Transparency = 1
                end
            end
        end
        if not silent then
            notify("Headless Applied", "Applied to " .. tostring(#rigs) .. " rig(s).", "success")
        end
    else
        for _, rig in ipairs(rigs) do
            local head = rig:FindFirstChild("Head")
            if head and head:IsA("BasePart") then
                head.Transparency = State.OriginalSnapshot and State.OriginalSnapshot.HeadTransparency or 0
                local face = head:FindFirstChild("face")
                if face and face:IsA("Decal") then
                    face.Transparency = State.OriginalSnapshot and State.OriginalSnapshot.FaceTransparency or 0
                end
            end
        end
        State.BodySlots.Head = nil
        if not silent then
            notify("Head Restored", "Original head visibility restored.", "warning")
        end
    end

    if refreshBodyUI then refreshBodyUI() end
    if refreshDashboard then refreshDashboard() end
    if syncViewportPreview then syncViewportPreview() end
end

local function extractKorbloxAssetInfo(): (string, string, boolean, CharacterMesh?, string)
    local realMeshId = "rbxassetid://101851696"
    local realTexId = ""
    local extracted = false
    local rawCM: CharacterMesh? = nil
    local classes = {}

    local ok, objs = loadAssetObjects(BODY_PRESETS.Korblox.AssetId)
    if ok and objs then
        local function inspect(inst: Instance)
            table.insert(classes, inst.ClassName)
            if inst:IsA("CharacterMesh") and not rawCM then
                rawCM = inst
                if inst.MeshId and inst.MeshId ~= 0 then
                    realMeshId = "rbxassetid://" .. tostring(inst.MeshId)
                    extracted = true
                end
                local rawTex = (inst.OverlayTextureId and inst.OverlayTextureId ~= 0) and inst.OverlayTextureId
                    or ((inst.BaseTextureId and inst.BaseTextureId ~= 0) and inst.BaseTextureId or 0)
                if rawTex ~= 0 then
                    realTexId = "rbxassetid://" .. tostring(rawTex)
                end
            elseif inst:IsA("MeshPart") and not extracted then
                if inst.MeshId ~= "" then
                    realMeshId = inst.MeshId
                    extracted = true
                end
                if inst.TextureID ~= "" then
                    realTexId = inst.TextureID
                end
            elseif inst:IsA("SpecialMesh") and not extracted then
                if inst.MeshId ~= "" then
                    realMeshId = inst.MeshId
                    extracted = true
                end
                if inst.TextureId ~= "" then
                    realTexId = inst.TextureId
                end
            end
        end
        for _, root in ipairs(objs) do
            inspect(root)
            for _, desc in ipairs(root:GetDescendants()) do
                inspect(desc)
            end
        end
    end

    local dbg = string.format(
        "ok=%s classes=[%s] mesh=%s tex=%s",
        tostring(ok),
        table.concat(classes, ","),
        realMeshId,
        realTexId ~= "" and realTexId or "none"
    )
    return realMeshId, realTexId, extracted, rawCM, dbg
end

local function applyKorbloxToRig(rig: Model, realMeshId: string, realTexId: string, rawCM: CharacterMesh?)
    clearKorbloxDecor(rig)

    local rUpper = rig:FindFirstChild("RightUpperLeg")
    local rLower = rig:FindFirstChild("RightLowerLeg")
    local rFoot = rig:FindFirstChild("RightFoot")
    local rLegR6 = rig:FindFirstChild("Right Leg")

    if rawCM and rLegR6 then
        local clone = rawCM:Clone()
        clone.Name = "KANA_KorbloxMesh"
        clone.Parent = rig
    end

    local attachPart = rUpper or rLegR6
    if not attachPart or not attachPart:IsA("BasePart") then return end

    if rUpper and rLower and rFoot then
        rUpper.Transparency = 1
        rLower.Transparency = 1
        rFoot.Transparency = 1
    elseif rLegR6 then
        rLegR6.Transparency = 1
    end

    local legHolder = Instance.new("Part")
    legHolder.Name = "KANA_KorbloxDecor"
    legHolder.Size = Vector3.new(1, 2, 1)
    legHolder.Color = (realTexId ~= "") and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(20, 48, 52)
    legHolder.Material = Enum.Material.SmoothPlastic
    legHolder.CanCollide = false
    legHolder.Massless = true
    legHolder.Anchored = false
    legHolder.Parent = rig

    -- Normalize asset URLs to rbxassetid:// format for reliable SpecialMesh rendering
    local function normalizeAssetId(idStr: string): string
        if idStr == "" then return "" end
        local digits = string.match(idStr, "id=(%d+)") or string.match(idStr, "^(%d+)$")
        if digits then
            return "rbxassetid://" .. digits
        end
        return idStr
    end

    -- Use official classic Korblox R6 mesh & texture (dark slate base avoids white flash if texture streams slowly)
    local finalMesh = rLegR6 and "rbxassetid://101851696" or normalizeAssetId(realMeshId)
    local finalTex = rLegR6 and "rbxassetid://101851254" or normalizeAssetId(realTexId)
    if finalTex == "" then
        finalTex = "rbxassetid://902843398"
    end

    local sm = Instance.new("SpecialMesh")
    sm.MeshType = Enum.MeshType.FileMesh
    sm.MeshId = finalMesh
    sm.TextureId = finalTex
    sm.VertexColor = Vector3.new(1, 1, 1)
    sm.Scale = Vector3.new(1, 1, 1)
    sm.Parent = legHolder

    -- Neutral white so TextureId renders true colors without dark/white wash
    legHolder.Color = Color3.fromRGB(255, 255, 255)

    local weld = Instance.new("Weld")
    weld.Part0 = attachPart
    weld.Part1 = legHolder
    weld.C0 = rUpper and CFrame.new(0, -0.35, 0) or CFrame.new(0, 0.05, 0)
    weld.Parent = legHolder
end

local function applyKorblox(enable: boolean, silent: boolean?)
    local rigs = findAllLocalRigs()
    if enable then
        State.BodySlots.RightLeg = { mode = "korblox", id = BODY_PRESETS.Korblox.AssetId, name = BODY_PRESETS.Korblox.Name }
        if #rigs == 0 then
            if not silent then
                notify("Korblox Queued", "Will apply as soon as you spawn into a round.", "warning")
            end
            if refreshBodyUI then refreshBodyUI() end
            if refreshDashboard then refreshDashboard() end
            return
        end

        local realMeshId, realTexId, _, rawCM, dbg = extractKorbloxAssetInfo()
        State.LastKorbloxDebug = dbg
        -- Remove any stray Korblox mesh on physics-only hitbox (Workspace.Players.<Name>)
        local hitboxRig = LocalPlayer.Character
        if hitboxRig and not hitboxRig:FindFirstChild("Head") then
            clearKorbloxDecor(hitboxRig)
            for _, c in ipairs(hitboxRig:GetChildren()) do
                if string.sub(c.Name, 1, 9) == "KANA_ACC_" then
                    c:Destroy()
                end
            end
        end

        for _, rig in ipairs(rigs) do
            applyKorbloxToRig(rig, realMeshId, realTexId, rawCM)
        end

        if not silent then
            notify("Korblox Applied", "Applied to " .. tostring(#rigs) .. " rig(s).", "success")
        end
    else
        for _, rig in ipairs(rigs) do
            clearKorbloxDecor(rig)
            for _, partName in ipairs({ "Right Leg", "RightUpperLeg", "RightLowerLeg", "RightFoot" }) do
                local p = rig:FindFirstChild(partName)
                if p and p:IsA("BasePart") then
                    local orig = State.OriginalSnapshot and State.OriginalSnapshot.RightLegTransparency[partName]
                    p.Transparency = orig ~= nil and orig or 0
                end
            end
        end
        State.BodySlots.RightLeg = nil
        if not silent then
            notify("Right Leg Restored", "Original leg restored.", "warning")
        end
    end

    if refreshBodyUI then refreshBodyUI() end
    if refreshDashboard then refreshDashboard() end
    if syncViewportPreview then syncViewportPreview() end
end

local function applyCustomBodySlot(slotName: string, assetId: number)
    local char = getCharacter()
    if not char then return end

    local okInfo, info = pcall(function()
        return MarketplaceService:GetProductInfo(assetId, Enum.InfoType.Asset)
    end)
    if not okInfo or not info then
        notify("Invalid Asset", "Could not fetch body asset " .. tostring(assetId), "error")
        return
    end

    local okLoad, objs, err = loadAssetObjects(assetId)
    if not okLoad or not objs then
        notify("Body Load Limited", err or "Asset could not be applied locally.", "error")
        return
    end

    local applied = false
    for _, obj in ipairs(objs) do
        if obj:IsA("CharacterMesh") then
            obj.Name = "KANA_Body_" .. slotName
            local prev = char:FindFirstChild(obj.Name)
            if prev then prev:Destroy() end
            obj.Parent = char
            applied = true
        elseif obj:IsA("SpecialMesh") and slotName == "Head" then
            local head = char:FindFirstChild("Head")
            if head then
                local hm = head:FindFirstChildOfClass("SpecialMesh")
                if hm then
                    hm.MeshId = obj.MeshId
                    hm.Scale = obj.Scale
                    applied = true
                end
            end
        end
    end

    if not applied then
        notify("Unsupported Body Asset", info.Name .. " is not a CharacterMesh/Head mesh compatible with local swap.", "warning")
        return
    end

    State.BodySlots[slotName] = { mode = "asset", id = assetId, name = info.Name }
    notify("Body Updated", slotName .. " → " .. info.Name, "success")
    if refreshBodyUI then refreshBodyUI() end
    if refreshDashboard then refreshDashboard() end
    if syncViewportPreview then syncViewportPreview() end
end

local function resetEntireAvatar()
    removeAllCustomAccessories()
    applyHeadless(false)
    applyKorblox(false)

    local char = getCharacter()
    if char then
        for _, child in ipairs(char:GetChildren()) do
            if string.sub(child.Name, 1, 10) == "KANA_Body_" then
                child:Destroy()
            end
        end
        if State.OriginalSnapshot then
            local head = char:FindFirstChild("Head")
            if head and head:IsA("BasePart") then
                head.Transparency = State.OriginalSnapshot.HeadTransparency
                local face = head:FindFirstChild("face")
                if face and face:IsA("Decal") then
                    face.Transparency = State.OriginalSnapshot.FaceTransparency
                    if State.OriginalSnapshot.FaceTexture then
                        face.Texture = State.OriginalSnapshot.FaceTexture
                    end
                end
                local hm = head:FindFirstChildOfClass("SpecialMesh")
                if hm and State.OriginalSnapshot.HeadMeshId then
                    hm.MeshId = State.OriginalSnapshot.HeadMeshId
                    if State.OriginalSnapshot.HeadScale then
                        hm.Scale = State.OriginalSnapshot.HeadScale
                    end
                end
            end
        end
    end

    for slot in pairs(State.BodySlots) do
        State.BodySlots[slot] = nil
    end

    notify("Avatar Reset", "Restored original appearance snapshot.", "success")
    if refreshBodyUI then refreshBodyUI() end
    if refreshAccessoriesList then refreshAccessoriesList() end
    if refreshAdjustmentsUI then refreshAdjustmentsUI() end
    if refreshDashboard then refreshDashboard() end
    if syncViewportPreview then syncViewportPreview() end
end

--// =========================================================================
--// PAGE 1: DASHBOARD
--// =========================================================================
do
    local page = Pages["Dashboard"]
    makeSectionTitle(page, "Dashboard", "Overview of your current local avatar preview")

    local gridRow = create("Frame", {
        Size = UDim2.new(1, 0, 0, 260),
        BackgroundTransparency = 1,
        Parent = page,
    })

    -- Left: Player Profile Card (replaces 3D Viewport preview)
    local profileCard = makeCard(gridRow, UDim2.new(0.46, -6, 1, 0))
    addAnimatedBorder(profileCard, 1.2, 0.25)
    addGradient(profileCard, Color3.fromRGB(38, 12, 18), Color3.fromRGB(16, 7, 10), 145)

    local avatarFrame = create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0),
        Position = UDim2.new(0.5, 0, 0, 18),
        Size = UDim2.new(0, 86, 0, 86),
        BackgroundColor3 = Theme.Bg,
        BackgroundTransparency = 0.2,
        Parent = profileCard,
    })
    addCorner(avatarFrame, 43)
    addAnimatedBorder(avatarFrame, 1.8, 0.08)

    local avatarImg = create("ImageLabel", {
        Size = UDim2.new(1, -6, 1, -6),
        Position = UDim2.new(0, 3, 0, 3),
        BackgroundTransparency = 1,
        Image = string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=180&h=180", LocalPlayer.UserId),
        ScaleType = Enum.ScaleType.Crop,
        Parent = avatarFrame,
    })
    addCorner(avatarImg, 40)

    create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 114),
        Size = UDim2.new(1, -28, 0, 22),
        BackgroundTransparency = 1,
        Font = Theme.FontBold,
        Text = LocalPlayer.DisplayName,
        TextColor3 = Theme.Text,
        TextSize = 15,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Parent = profileCard,
    })

    create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 134),
        Size = UDim2.new(1, -28, 0, 16),
        BackgroundTransparency = 1,
        Font = Theme.Font,
        Text = "@" .. LocalPlayer.Name,
        TextColor3 = Theme.AccentSoft,
        TextSize = 11,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Parent = profileCard,
    })

    local divider = create("Frame", {
        Position = UDim2.new(0, 20, 0, 158),
        Size = UDim2.new(1, -40, 0, 1),
        BackgroundColor3 = Theme.Border,
        BackgroundTransparency = 0.4,
        BorderSizePixel = 0,
        Parent = profileCard,
    })
    _ = divider

    local infoLbl = create("TextLabel", {
        Position = UDim2.new(0, 18, 0, 168),
        Size = UDim2.new(1, -36, 0, 76),
        BackgroundTransparency = 1,
        Font = Theme.Font,
        Text = "",
        TextColor3 = Theme.TextMuted,
        TextSize = 11,
        LineHeight = 1.35,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Parent = profileCard,
    })

    syncViewportPreview = function()
        local rigs = findAllLocalRigs()
        local rigType = "Lobby"
        if #rigs > 0 then
            local hum = rigs[1]:FindFirstChildOfClass("Humanoid")
            rigType = hum and hum.RigType.Name or (rigs[1]:FindFirstChild("Right Leg") and "R6" or "R15")
        end
        infoLbl.Text = string.format(
            "User ID: %d\nAccount Age: %d days\nPlace ID: %d\nActive Rig: %s (%d visual)",
            LocalPlayer.UserId,
            LocalPlayer.AccountAge,
            game.PlaceId,
            rigType,
            #rigs
        )
    end

    -- Smooth rotating border gradients (stops automatically when window hidden)
    local gradAngle = 0
    table.insert(State.Connections, RunService.RenderStepped:Connect(function(dt)
        if not State.AnimationsEnabled then return end
        gradAngle = (gradAngle + dt * 55) % 360
        for _, g in ipairs(AnimatedGradients) do
            if g and g.Parent then
                if g.Parent.Parent == FloatingBtn or MainWindow.Visible then
                    g.Rotation = gradAngle
                end
            end
        end
    end))

    -- Right: Stats & Quick Actions
    local rightCol = create("Frame", {
        Position = UDim2.new(0.46, 6, 0, 0),
        Size = UDim2.new(0.54, -6, 1, 0),
        BackgroundTransparency = 1,
        Parent = gridRow,
    })
    create("UIListLayout", {
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 10),
        Parent = rightCol,
    })

    local accStat = makeCard(rightCol, UDim2.new(1, 0, 0, 72))
    create("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 14, 0, 10),
        Size = UDim2.new(1, -28, 0, 16),
        Font = Theme.FontMedium,
        Text = "EQUIPPED CUSTOM ITEMS",
        TextColor3 = Theme.TextMuted,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = accStat,
    })
    local accCountLbl = create("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 14, 0, 28),
        Size = UDim2.new(1, -28, 0, 32),
        Font = Theme.FontBold,
        Text = "0",
        TextColor3 = Theme.AccentSoft,
        TextSize = 26,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = accStat,
    })

    local bodyStat = makeCard(rightCol, UDim2.new(1, 0, 0, 96))
    create("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 14, 0, 10),
        Size = UDim2.new(1, -28, 0, 16),
        Font = Theme.FontMedium,
        Text = "ACTIVE BODY COMPONENTS",
        TextColor3 = Theme.TextMuted,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = bodyStat,
    })
    local bodySummaryLbl = create("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 14, 0, 30),
        Size = UDim2.new(1, -28, 0, 56),
        Font = Theme.Font,
        Text = "Default avatar body parts active.",
        TextColor3 = Theme.Text,
        TextSize = 12,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Parent = bodyStat,
    })

    local quickRow = create("Frame", {
        Size = UDim2.new(1, 0, 0, 42),
        BackgroundTransparency = 1,
        Parent = rightCol,
    })
    local quickSearch = makeButton(quickRow, "Open Catalog Search", Theme.Accent, UDim2.new(0.5, -5, 1, 0))
    local quickReset = makeButton(quickRow, "Quick Reset Avatar", Theme.Danger, UDim2.new(0.5, -5, 1, 0))
    quickReset.Position = UDim2.new(0.5, 5, 0, 0)

    quickSearch.MouseButton1Click:Connect(function()
        switchTab("Catalog Search")
    end)
    quickReset.MouseButton1Click:Connect(function()
        resetEntireAvatar()
    end)

    -- API Info Card
    local noteCard = makeCard(page, UDim2.new(1, 0, 0, 74))
    create("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 14, 0, 10),
        Size = UDim2.new(1, -28, 0, 18),
        Font = Theme.FontBold,
        Text = "Preview vs. Official Avatar",
        TextColor3 = Theme.Text,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = noteCard,
    })
    create("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 14, 0, 30),
        Size = UDim2.new(1, -28, 0, 36),
        Font = Theme.Font,
        Text = "Changes made here apply strictly to your local client character so you can test combos safely. Use Settings → Save Official Avatar to open Roblox's AvatarEditorService prompt when supported.",
        TextColor3 = Theme.TextMuted,
        TextSize = 11,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Parent = noteCard,
    })

    refreshDashboard = function()
        local count = 0
        for _ in pairs(State.EquippedAccessories) do
            count = count + 1
        end
        accCountLbl.Text = tostring(count)

        local parts = {}
        for slot, data in pairs(State.BodySlots) do
            if data then
                table.insert(parts, slot .. ": " .. data.name)
            end
        end
        if #parts == 0 then
            bodySummaryLbl.Text = "Default avatar body parts active."
        else
            bodySummaryLbl.Text = table.concat(parts, "\n")
        end
    end
end

--// =========================================================================
--// PAGE 2: CATALOG SEARCH (BY ASSET ID)
--// =========================================================================
do
    local page = Pages["Catalog Search"]
    makeSectionTitle(page, "Catalog Search", "Look up any Roblox catalog Asset ID using MarketplaceService")

    local searchBar = makeCard(page, UDim2.new(1, 0, 0, 56))
    local idInput = create("TextBox", {
        Position = UDim2.new(0, 12, 0.5, -18),
        Size = UDim2.new(1, -148, 0, 36),
        BackgroundColor3 = Theme.Bg,
        Text = "",
        PlaceholderText = "Enter Roblox Asset ID (e.g. 48474313, 134082579)",
        PlaceholderColor3 = Theme.TextMuted,
        Font = Theme.Font,
        TextSize = 12,
        TextColor3 = Theme.Text,
        ClearTextOnFocus = false,
        Parent = searchBar,
    })
    addCorner(idInput, 8)
    addStroke(idInput, Theme.Border, 1, 0.4)
    addPadding(idInput, 0, 10, 0, 10)

    local searchBtn = makeButton(searchBar, "Search", Theme.Accent, UDim2.new(0, 114, 0, 36))
    searchBtn.AnchorPoint = Vector2.new(1, 0.5)
    searchBtn.Position = UDim2.new(1, -12, 0.5, 0)

    local statusLbl = create("TextLabel", {
        Size = UDim2.new(1, 0, 0, 18),
        BackgroundTransparency = 1,
        Font = Theme.Font,
        Text = "Enter a numeric Asset ID to inspect metadata and preview.",
        TextColor3 = Theme.TextMuted,
        TextSize = 11,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = page,
    })

    local resultCard = makeCard(page, UDim2.new(1, 0, 0, 184))
    resultCard.Visible = false

    local thumbImg = create("ImageLabel", {
        Position = UDim2.new(0, 14, 0, 14),
        Size = UDim2.new(0, 156, 0, 156),
        BackgroundColor3 = Theme.Bg,
        ScaleType = Enum.ScaleType.Fit,
        Parent = resultCard,
    })
    addCorner(thumbImg, 10)
    addStroke(thumbImg, Theme.Border, 1, 0.4)

    local resName = create("TextLabel", {
        Position = UDim2.new(0, 186, 0, 16),
        Size = UDim2.new(1, -200, 0, 24),
        BackgroundTransparency = 1,
        Font = Theme.FontBold,
        Text = "",
        TextColor3 = Theme.Text,
        TextSize = 15,
        TextTruncate = Enum.TextTruncate.AtEnd,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = resultCard,
    })

    local resMeta = create("TextLabel", {
        Position = UDim2.new(0, 186, 0, 44),
        Size = UDim2.new(1, -200, 0, 74),
        BackgroundTransparency = 1,
        Font = Theme.Font,
        Text = "",
        TextColor3 = Theme.TextMuted,
        TextSize = 12,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Parent = resultCard,
    })

    local btnRow = create("Frame", {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 186, 1, -16),
        Size = UDim2.new(1, -202, 0, 36),
        BackgroundTransparency = 1,
        Parent = resultCard,
    })

    local previewBtn = makeButton(btnRow, "Preview", Theme.SurfaceAlt, UDim2.new(0.32, -4, 1, 0))
    local equipBtn = makeButton(btnRow, "Equip", Theme.Accent, UDim2.new(0.34, -4, 1, 0))
    equipBtn.Position = UDim2.new(0.33, 0, 0, 0)
    local removeBtn = makeButton(btnRow, "Remove", Theme.Danger, UDim2.new(0.33, -2, 1, 0))
    removeBtn.Position = UDim2.new(0.67, 2, 0, 0)

    local function runSearch()
        local raw = idInput.Text:gsub("%D", "")
        local id = tonumber(raw)
        if not id or id <= 0 then
            statusLbl.Text = "Please enter a valid numeric Roblox Asset ID."
            statusLbl.TextColor3 = Theme.Danger
            resultCard.Visible = false
            return
        end

        statusLbl.Text = "Loading asset metadata for " .. tostring(id) .. "..."
        statusLbl.TextColor3 = Theme.AccentSoft

        local ok, info = pcall(function()
            return MarketplaceService:GetProductInfo(id, Enum.InfoType.Asset)
        end)

        if not ok or not info then
            statusLbl.Text = "Asset not found or unavailable: " .. tostring(id)
            statusLbl.TextColor3 = Theme.Danger
            resultCard.Visible = false
            notify("Search Failed", "Could not retrieve Asset ID " .. tostring(id), "error")
            return
        end

        local category = AssetTypeNames[info.AssetTypeId] or ("Type " .. tostring(info.AssetTypeId))
        local creator = (info.Creator and info.Creator.Name) or "Unknown"

        State.PreviewData = {
            id = id,
            name = info.Name,
            category = category,
            creator = creator,
            assetTypeId = info.AssetTypeId,
        }

        thumbImg.Image = getThumbUrl(id)
        resName.Text = info.Name
        resMeta.Text = string.format(
            "Asset ID: %d\nCategory: %s\nCreator: %s\nStatus: %s",
            id,
            category,
            creator,
            State.EquippedAccessories[tostring(id)] and "Currently Equipped" or "Not Equipped"
        )
        resultCard.Visible = true
        statusLbl.Text = "Found: " .. info.Name
        statusLbl.TextColor3 = Theme.Success
    end

    searchBtn.MouseButton1Click:Connect(runSearch)
    idInput.FocusLost:Connect(function(enterPressed)
        if enterPressed then runSearch() end
    end)

    previewBtn.MouseButton1Click:Connect(function()
        if not State.PreviewData then return end
        equipAssetById(State.PreviewData.id)
        switchTab("Dashboard")
    end)

    equipBtn.MouseButton1Click:Connect(function()
        if not State.PreviewData then return end
        equipAssetById(State.PreviewData.id)
        resMeta.Text = string.format(
            "Asset ID: %d\nCategory: %s\nCreator: %s\nStatus: %s",
            State.PreviewData.id,
            State.PreviewData.category,
            State.PreviewData.creator,
            State.EquippedAccessories[tostring(State.PreviewData.id)] and "Currently Equipped" or "Not Equipped"
        )
    end)

    removeBtn.MouseButton1Click:Connect(function()
        if not State.PreviewData then return end
        removeAccessory(tostring(State.PreviewData.id))
        resMeta.Text = string.format(
            "Asset ID: %d\nCategory: %s\nCreator: %s\nStatus: Not Equipped",
            State.PreviewData.id,
            State.PreviewData.category,
            State.PreviewData.creator
        )
    end)
end

--// =========================================================================
--// PAGE 3: ACCESSORIES (EQUIPPED MANAGER)
--// =========================================================================
do
    local page = Pages["Accessories"]
    makeSectionTitle(page, "Equipped Accessories", "Manage all locally equipped accessories and clothing")

    local headerRow = create("Frame", {
        Size = UDim2.new(1, 0, 0, 34),
        BackgroundTransparency = 1,
        Parent = page,
    })

    local countLbl = create("TextLabel", {
        Size = UDim2.new(0.6, 0, 1, 0),
        BackgroundTransparency = 1,
        Font = Theme.FontMedium,
        Text = "0 items equipped",
        TextColor3 = Theme.TextMuted,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = headerRow,
    })

    local clearAllBtn = makeButton(headerRow, "Remove All Custom", Theme.Danger, UDim2.new(0, 150, 1, 0))
    clearAllBtn.AnchorPoint = Vector2.new(1, 0)
    clearAllBtn.Position = UDim2.new(1, 0, 0, 0)
    clearAllBtn.MouseButton1Click:Connect(removeAllCustomAccessories)

    local listHolder = create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Parent = page,
    })
    create("UIListLayout", {
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 8),
        Parent = listHolder,
    })

    refreshAccessoriesList = function()
        for _, child in ipairs(listHolder:GetChildren()) do
            if child:IsA("GuiObject") then
                child:Destroy()
            end
        end

        local count = 0
        for key, entry in pairs(State.EquippedAccessories) do
            count = count + 1
            local row = makeCard(listHolder, UDim2.new(1, 0, 0, 62))

            local thumb = create("ImageLabel", {
                Position = UDim2.new(0, 8, 0.5, -23),
                Size = UDim2.new(0, 46, 0, 46),
                BackgroundColor3 = Theme.Bg,
                Image = getThumbUrl(entry.id),
                ScaleType = Enum.ScaleType.Fit,
                Parent = row,
            })
            addCorner(thumb, 8)

            create("TextLabel", {
                Position = UDim2.new(0, 64, 0, 12),
                Size = UDim2.new(1, -246, 0, 18),
                BackgroundTransparency = 1,
                Font = Theme.FontBold,
                Text = entry.name,
                TextColor3 = Theme.Text,
                TextSize = 13,
                TextTruncate = Enum.TextTruncate.AtEnd,
                TextXAlignment = Enum.TextXAlignment.Left,
                Parent = row,
            })

            create("TextLabel", {
                Position = UDim2.new(0, 64, 0, 32),
                Size = UDim2.new(1, -246, 0, 16),
                BackgroundTransparency = 1,
                Font = Theme.Font,
                Text = string.format("%s  •  ID %d", entry.category, entry.id),
                TextColor3 = Theme.TextMuted,
                TextSize = 11,
                TextXAlignment = Enum.TextXAlignment.Left,
                Parent = row,
            })

            local adjBtn = makeButton(row, "Adjust", Theme.SurfaceAlt, UDim2.new(0, 76, 0, 30))
            adjBtn.AnchorPoint = Vector2.new(1, 0.5)
            adjBtn.Position = UDim2.new(1, -90, 0.5, 0)
            adjBtn.MouseButton1Click:Connect(function()
                State.SelectedAccessoryId = key
                if refreshAdjustmentsUI then refreshAdjustmentsUI() end
                switchTab("Adjustments")
            end)

            local rmBtn = makeButton(row, "Remove", Theme.Danger, UDim2.new(0, 74, 0, 30))
            rmBtn.AnchorPoint = Vector2.new(1, 0.5)
            rmBtn.Position = UDim2.new(1, -10, 0.5, 0)
            rmBtn.MouseButton1Click:Connect(function()
                removeAccessory(key)
            end)
        end

        countLbl.Text = string.format("%d item%s equipped", count, count == 1 and "" or "s")
        if count == 0 then
            local empty = makeCard(listHolder, UDim2.new(1, 0, 0, 64))
            create("TextLabel", {
                Size = UDim2.new(1, 0, 1, 0),
                BackgroundTransparency = 1,
                Font = Theme.Font,
                Text = "No custom items equipped yet. Use Catalog Search to add accessories.",
                TextColor3 = Theme.TextMuted,
                TextSize = 12,
                Parent = empty,
            })
        end
    end

    refreshAccessoriesList()
end

--// =========================================================================
--// PAGE 4: ADJUSTMENTS (POS / ROT / SCALE)
--// =========================================================================
do
    local page = Pages["Adjustments"]
    makeSectionTitle(page, "Accessory Adjustments", "Fine-tune position, rotation, and scale inside supported bounds")

    local topBarCard = makeCard(page, UDim2.new(1, 0, 0, 52))
    local selectedLbl = create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 0),
        Size = UDim2.new(1, -240, 1, 0),
        BackgroundTransparency = 1,
        Font = Theme.FontMedium,
        Text = "Selected: None",
        TextColor3 = Theme.Text,
        TextSize = 12,
        TextTruncate = Enum.TextTruncate.AtEnd,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = topBarCard,
    })

    local resetOneBtn = makeButton(topBarCard, "Reset Item", Theme.SurfaceAlt, UDim2.new(0, 96, 0, 32))
    resetOneBtn.AnchorPoint = Vector2.new(1, 0.5)
    resetOneBtn.Position = UDim2.new(1, -116, 0.5, 0)

    local resetAllBtn = makeButton(topBarCard, "Reset All", Theme.Danger, UDim2.new(0, 96, 0, 32))
    resetAllBtn.AnchorPoint = Vector2.new(1, 0.5)
    resetAllBtn.Position = UDim2.new(1, -12, 0.5, 0)

    -- Accessory selector chips
    local chipScroll = create("ScrollingFrame", {
        Size = UDim2.new(1, 0, 0, 38),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollingDirection = Enum.ScrollingDirection.X,
        ScrollBarThickness = 2,
        AutomaticCanvasSize = Enum.AutomaticSize.X,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        Parent = page,
    })
    create("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 6),
        Parent = chipScroll,
    })

    local slidersHolder = create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Parent = page,
    })
    create("UIListLayout", {
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 8),
        Parent = slidersHolder,
    })

    local function createSliderRow(parent: Instance, label: string, minVal: number, maxVal: number, initial: number, onChanged: (number) -> ())
        local row = makeCard(parent, UDim2.new(1, 0, 0, 48))

        create("TextLabel", {
            Position = UDim2.new(0, 12, 0, 0),
            Size = UDim2.new(0, 110, 1, 0),
            BackgroundTransparency = 1,
            Font = Theme.FontMedium,
            Text = label,
            TextColor3 = Theme.Text,
            TextSize = 12,
            TextXAlignment = Enum.TextXAlignment.Left,
            Parent = row,
        })

        local track = create("Frame", {
            AnchorPoint = Vector2.new(0, 0.5),
            Position = UDim2.new(0, 128, 0.5, 0),
            Size = UDim2.new(1, -220, 0, 8),
            BackgroundColor3 = Theme.Bg,
            Parent = row,
        })
        addCorner(track, 4)

        local fill = create("Frame", {
            Size = UDim2.new(math.clamp((initial - minVal) / (maxVal - minVal), 0, 1), 0, 1, 0),
            BackgroundColor3 = Theme.Accent,
            BorderSizePixel = 0,
            Parent = track,
        })
        addCorner(fill, 4)

        local knob = create("Frame", {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.new(math.clamp((initial - minVal) / (maxVal - minVal), 0, 1), 0, 0.5, 0),
            Size = UDim2.new(0, 16, 0, 16),
            BackgroundColor3 = Theme.Text,
            Parent = track,
        })
        addCorner(knob, 8)
        addStroke(knob, Theme.Accent, 2, 0)

        local numBox = create("TextBox", {
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -12, 0.5, 0),
            Size = UDim2.new(0, 68, 0, 28),
            BackgroundColor3 = Theme.Bg,
            Text = tostring(roundNum(initial, 2)),
            Font = Theme.FontMedium,
            TextSize = 11,
            TextColor3 = Theme.Text,
            ClearTextOnFocus = false,
            Parent = row,
        })
        addCorner(numBox, 6)
        addStroke(numBox, Theme.Border, 1, 0.4)

        local function setVal(v: number, fromBox: boolean?)
            local clamped = math.clamp(roundNum(v, 2), minVal, maxVal)
            local alpha = (clamped - minVal) / (maxVal - minVal)
            fill.Size = UDim2.new(alpha, 0, 1, 0)
            knob.Position = UDim2.new(alpha, 0, 0.5, 0)
            if not fromBox then
                numBox.Text = tostring(clamped)
            end
            onChanged(clamped)
        end

        local dragging = false
        local function updateFromX(x: number)
            local rel = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
            setVal(minVal + (maxVal - minVal) * rel, false)
        end

        track.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = true
                updateFromX(input.Position.X)
                input.Changed:Connect(function()
                    if input.UserInputState == Enum.UserInputState.End then
                        dragging = false
                    end
                end)
            end
        end)

        knob.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = true
                input.Changed:Connect(function()
                    if input.UserInputState == Enum.UserInputState.End then
                        dragging = false
                    end
                end)
            end
        end)

        UserInputService.InputChanged:Connect(function(input)
            if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
                updateFromX(input.Position.X)
            end
        end)

        numBox.FocusLost:Connect(function()
            local parsed = tonumber(numBox.Text)
            if parsed then
                setVal(parsed, false)
            end
        end)
    end

    resetOneBtn.MouseButton1Click:Connect(function()
        local key = State.SelectedAccessoryId
        if not key or not State.EquippedAccessories[key] then return end
        State.EquippedAccessories[key].adjust = defaultAdjust()
        applyAccessoryAdjustment(State.EquippedAccessories[key])
        refreshAdjustmentsUI()
        notify("Reset Item", "Adjustments cleared for selected accessory.", "success")
    end)

    resetAllBtn.MouseButton1Click:Connect(function()
        for _, entry in pairs(State.EquippedAccessories) do
            if entry.isAccessory then
                entry.adjust = defaultAdjust()
                applyAccessoryAdjustment(entry)
            end
        end
        refreshAdjustmentsUI()
        notify("Reset All", "All accessory adjustments restored to default.", "success")
    end)

    refreshAdjustmentsUI = function()
        for _, child in ipairs(chipScroll:GetChildren()) do
            if child:IsA("GuiObject") then child:Destroy() end
        end
        for _, child in ipairs(slidersHolder:GetChildren()) do
            if child:IsA("GuiObject") then child:Destroy() end
        end

        for key, entry in pairs(State.EquippedAccessories) do
            if entry.isAccessory then
                local isSel = (State.SelectedAccessoryId == key)
                local chip = makeButton(chipScroll, entry.name, isSel and Theme.Accent or Theme.SurfaceAlt, UDim2.new(0, 150, 0, 32))
                chip.TextTruncate = Enum.TextTruncate.AtEnd
                chip.MouseButton1Click:Connect(function()
                    State.SelectedAccessoryId = key
                    refreshAdjustmentsUI()
                end)
            end
        end

        local selKey = State.SelectedAccessoryId
        local selEntry = selKey and State.EquippedAccessories[selKey]
        if not selEntry or not selEntry.isAccessory then
            selectedLbl.Text = "Selected: None"
            local empty = makeCard(slidersHolder, UDim2.new(1, 0, 0, 64))
            create("TextLabel", {
                Size = UDim2.new(1, 0, 1, 0),
                BackgroundTransparency = 1,
                Font = Theme.Font,
                Text = "Equip and select an accessory to adjust its position, rotation, and scale.",
                TextColor3 = Theme.TextMuted,
                TextSize = 12,
                Parent = empty,
            })
            return
        end

        selectedLbl.Text = "Selected: " .. selEntry.name
        local adj = selEntry.adjust

        local defs = {
            { "X Position", "px", LIMITS.PosMin, LIMITS.PosMax },
            { "Y Position", "py", LIMITS.PosMin, LIMITS.PosMax },
            { "Z Position", "pz", LIMITS.PosMin, LIMITS.PosMax },
            { "X Rotation", "rx", LIMITS.RotMin, LIMITS.RotMax },
            { "Y Rotation", "ry", LIMITS.RotMin, LIMITS.RotMax },
            { "Z Rotation", "rz", LIMITS.RotMin, LIMITS.RotMax },
            { "X Scale", "sx", LIMITS.ScaleMin, LIMITS.ScaleMax },
            { "Y Scale", "sy", LIMITS.ScaleMin, LIMITS.ScaleMax },
            { "Z Scale", "sz", LIMITS.ScaleMin, LIMITS.ScaleMax },
        }

        for _, d in ipairs(defs) do
            createSliderRow(slidersHolder, d[1], d[3], d[4], adj[d[2]], function(val)
                adj[d[2]] = val
                applyAccessoryAdjustment(selEntry)
                if syncViewportPreview then syncViewportPreview() end
            end)
        end
    end

    refreshAdjustmentsUI()
end

--// =========================================================================
--// PAGE 5: BODY CUSTOMIZATION
--// =========================================================================
do
    local page = Pages["Body Customization"]
    makeSectionTitle(page, "Body Customization", "Preview Headless Horseman, Korblox Deathspeaker Right Leg, and custom body parts")

    local statusCards = {}

    local function makePresetBodyCard(title: string, desc: string, thumb: string, slotKey: string, onEquip: () -> (), onRemove: () -> ())
        local card = makeCard(page, UDim2.new(1, 0, 0, 86))

        local img = create("ImageLabel", {
            Position = UDim2.new(0, 12, 0.5, -31),
            Size = UDim2.new(0, 62, 0, 62),
            BackgroundColor3 = Theme.Bg,
            Image = thumb,
            ScaleType = Enum.ScaleType.Fit,
            Parent = card,
        })
        addCorner(img, 8)

        create("TextLabel", {
            Position = UDim2.new(0, 88, 0, 14),
            Size = UDim2.new(1, -280, 0, 20),
            BackgroundTransparency = 1,
            Font = Theme.FontBold,
            Text = title,
            TextColor3 = Theme.Text,
            TextSize = 14,
            TextXAlignment = Enum.TextXAlignment.Left,
            Parent = card,
        })

        local sub = create("TextLabel", {
            Position = UDim2.new(0, 88, 0, 36),
            Size = UDim2.new(1, -280, 0, 36),
            BackgroundTransparency = 1,
            Font = Theme.Font,
            Text = desc,
            TextColor3 = Theme.TextMuted,
            TextSize = 11,
            TextWrapped = true,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextYAlignment = Enum.TextYAlignment.Top,
            Parent = card,
        })

        local eqBtn = makeButton(card, "Equip", Theme.Accent, UDim2.new(0, 80, 0, 32))
        eqBtn.AnchorPoint = Vector2.new(1, 0.5)
        eqBtn.Position = UDim2.new(1, -98, 0.5, 0)
        eqBtn.MouseButton1Click:Connect(onEquip)

        local rmBtn = makeButton(card, "Remove", Theme.Danger, UDim2.new(0, 80, 0, 32))
        rmBtn.AnchorPoint = Vector2.new(1, 0.5)
        rmBtn.Position = UDim2.new(1, -12, 0.5, 0)
        rmBtn.MouseButton1Click:Connect(onRemove)

        statusCards[slotKey] = { sub = sub, defaultDesc = desc }
    end

    makePresetBodyCard(
        "Headless Horseman Head",
        "Asset ID 134082579  •  Local visual head/face transparency preview.",
        BODY_PRESETS.Headless.Thumb,
        "Head",
        function() applyHeadless(true) end,
        function() applyHeadless(false) end
    )

    makePresetBodyCard(
        "Korblox Deathspeaker Right Leg",
        "Asset ID 139607718  •  CharacterMesh load with local fallback.",
        BODY_PRESETS.Korblox.Thumb,
        "RightLeg",
        function() applyKorblox(true) end,
        function() applyKorblox(false) end
    )

    makeSectionTitle(page, "Custom Body Part IDs", "Apply a supported CharacterMesh or Head asset ID per slot")

    for _, slot in ipairs({ "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg" }) do
        local row = makeCard(page, UDim2.new(1, 0, 0, 50))
        create("TextLabel", {
            Position = UDim2.new(0, 14, 0, 0),
            Size = UDim2.new(0, 100, 1, 0),
            BackgroundTransparency = 1,
            Font = Theme.FontMedium,
            Text = slot,
            TextColor3 = Theme.Text,
            TextSize = 12,
            TextXAlignment = Enum.TextXAlignment.Left,
            Parent = row,
        })

        local box = create("TextBox", {
            AnchorPoint = Vector2.new(0, 0.5),
            Position = UDim2.new(0, 118, 0.5, 0),
            Size = UDim2.new(1, -228, 0, 30),
            BackgroundColor3 = Theme.Bg,
            Text = "",
            PlaceholderText = "Body part Asset ID...",
            PlaceholderColor3 = Theme.TextMuted,
            Font = Theme.Font,
            TextSize = 11,
            TextColor3 = Theme.Text,
            ClearTextOnFocus = false,
            Parent = row,
        })
        addCorner(box, 6)
        addStroke(box, Theme.Border, 1, 0.4)
        addPadding(box, 0, 8, 0, 8)

        local applyBtn = makeButton(row, "Apply", Theme.Accent, UDim2.new(0, 86, 0, 30))
        applyBtn.AnchorPoint = Vector2.new(1, 0.5)
        applyBtn.Position = UDim2.new(1, -12, 0.5, 0)
        applyBtn.MouseButton1Click:Connect(function()
            local id = tonumber(box.Text:gsub("%D", ""))
            if not id then
                notify("Invalid ID", "Enter a numeric Asset ID for " .. slot, "error")
                return
            end
            applyCustomBodySlot(slot, id)
        end)
    end

    refreshBodyUI = function()
        for slotKey, ref in pairs(statusCards) do
            if State.BodySlots[slotKey] then
                ref.sub.Text = "ACTIVE  •  " .. State.BodySlots[slotKey].name
                ref.sub.TextColor3 = Theme.Success
            else
                ref.sub.Text = ref.defaultDesc
                ref.sub.TextColor3 = Theme.TextMuted
            end
        end
    end

    refreshBodyUI()
end

--// =========================================================================
--// PAGE 6: SAVED OUTFITS
--// =========================================================================
do
    local page = Pages["Saved Outfits"]
    makeSectionTitle(page, "Saved Outfits", "Save and reload local appearance presets (auto-persists when file APIs exist)")

    local saveCard = makeCard(page, UDim2.new(1, 0, 0, 56))
    local nameBox = create("TextBox", {
        Position = UDim2.new(0, 12, 0.5, -18),
        Size = UDim2.new(1, -158, 0, 36),
        BackgroundColor3 = Theme.Bg,
        Text = "",
        PlaceholderText = "Preset name (e.g. Night Fit, Korblox Main)",
        PlaceholderColor3 = Theme.TextMuted,
        Font = Theme.Font,
        TextSize = 12,
        TextColor3 = Theme.Text,
        ClearTextOnFocus = false,
        Parent = saveCard,
    })
    addCorner(nameBox, 8)
    addStroke(nameBox, Theme.Border, 1, 0.4)
    addPadding(nameBox, 0, 10, 0, 10)

    local saveBtn = makeButton(saveCard, "Save Preset", Theme.Accent, UDim2.new(0, 124, 0, 36))
    saveBtn.AnchorPoint = Vector2.new(1, 0.5)
    saveBtn.Position = UDim2.new(1, -12, 0.5, 0)

    local listHolder = create("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Parent = page,
    })
    create("UIListLayout", {
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 8),
        Parent = listHolder,
    })

    saveBtn.MouseButton1Click:Connect(function()
        local name = nameBox.Text:gsub("^%s+", ""):gsub("%s+$", "")
        if name == "" then
            name = "Outfit " .. tostring(#State.SavedOutfits + 1)
        end

        local items = {}
        for _, entry in pairs(State.EquippedAccessories) do
            table.insert(items, {
                id = entry.id,
                adjust = entry.adjust,
            })
        end

        local body = {}
        for slot, data in pairs(State.BodySlots) do
            if data then
                body[slot] = data
            end
        end

        table.insert(State.SavedOutfits, {
            name = name,
            timestamp = os.date("%Y-%m-%d %H:%M"),
            items = items,
            body = body,
        })
        nameBox.Text = ""
        saveOutfitsToDisk()
        refreshSavedOutfitsUI()
        notify("Outfit Saved", name .. " saved locally.", "success")
    end)

    refreshSavedOutfitsUI = function()
        for _, child in ipairs(listHolder:GetChildren()) do
            if child:IsA("GuiObject") then child:Destroy() end
        end

        if #State.SavedOutfits == 0 then
            local empty = makeCard(listHolder, UDim2.new(1, 0, 0, 62))
            create("TextLabel", {
                Size = UDim2.new(1, 0, 1, 0),
                BackgroundTransparency = 1,
                Font = Theme.Font,
                Text = "No saved outfits yet. Build a look and save it above.",
                TextColor3 = Theme.TextMuted,
                TextSize = 12,
                Parent = empty,
            })
            return
        end

        for idx, outfit in ipairs(State.SavedOutfits) do
            local row = makeCard(listHolder, UDim2.new(1, 0, 0, 60))

            create("TextLabel", {
                Position = UDim2.new(0, 14, 0, 12),
                Size = UDim2.new(1, -200, 0, 18),
                BackgroundTransparency = 1,
                Font = Theme.FontBold,
                Text = outfit.name,
                TextColor3 = Theme.Text,
                TextSize = 13,
                TextXAlignment = Enum.TextXAlignment.Left,
                Parent = row,
            })

            create("TextLabel", {
                Position = UDim2.new(0, 14, 0, 32),
                Size = UDim2.new(1, -200, 0, 16),
                BackgroundTransparency = 1,
                Font = Theme.Font,
                Text = string.format("%d items  •  %s", #(outfit.items or {}), outfit.timestamp or ""),
                TextColor3 = Theme.TextMuted,
                TextSize = 11,
                TextXAlignment = Enum.TextXAlignment.Left,
                Parent = row,
            })

            local loadBtn = makeButton(row, "Load", Theme.Accent, UDim2.new(0, 74, 0, 30))
            loadBtn.AnchorPoint = Vector2.new(1, 0.5)
            loadBtn.Position = UDim2.new(1, -92, 0.5, 0)
            loadBtn.MouseButton1Click:Connect(function()
                resetEntireAvatar()
                for _, item in ipairs(outfit.items or {}) do
                    equipAssetById(item.id, item.adjust)
                end
                if outfit.body then
                    if outfit.body.Head and outfit.body.Head.mode == "headless" then
                        applyHeadless(true)
                    elseif outfit.body.Head and outfit.body.Head.id then
                        applyCustomBodySlot("Head", outfit.body.Head.id)
                    end
                    if outfit.body.RightLeg and outfit.body.RightLeg.mode == "korblox" then
                        applyKorblox(true)
                    end
                    for slot, data in pairs(outfit.body) do
                        if slot ~= "Head" and slot ~= "RightLeg" and data.id then
                            applyCustomBodySlot(slot, data.id)
                        end
                    end
                end
                notify("Outfit Loaded", outfit.name, "success")
            end)

            local delBtn = makeButton(row, "Delete", Theme.Danger, UDim2.new(0, 74, 0, 30))
            delBtn.AnchorPoint = Vector2.new(1, 0.5)
            delBtn.Position = UDim2.new(1, -12, 0.5, 0)
            delBtn.MouseButton1Click:Connect(function()
                table.remove(State.SavedOutfits, idx)
                saveOutfitsToDisk()
                refreshSavedOutfitsUI()
                notify("Outfit Deleted", outfit.name, "warning")
            end)
        end
    end

    refreshSavedOutfitsUI()
end

--// =========================================================================
--// PAGE 7: SETTINGS
--// =========================================================================
do
    local page = Pages["Settings"]
    makeSectionTitle(page, "Settings", "UI preferences, official avatar saving, and API notes")

    local animCard = makeCard(page, UDim2.new(1, 0, 0, 54))
    create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 0),
        Size = UDim2.new(0.65, 0, 1, 0),
        BackgroundTransparency = 1,
        Font = Theme.FontMedium,
        Text = "UI Transitions & Animations",
        TextColor3 = Theme.Text,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = animCard,
    })
    local animToggle = makeButton(animCard, "Enabled", Theme.Success, UDim2.new(0, 100, 0, 30))
    animToggle.AnchorPoint = Vector2.new(1, 0.5)
    animToggle.Position = UDim2.new(1, -12, 0.5, 0)
    animToggle.MouseButton1Click:Connect(function()
        State.AnimationsEnabled = not State.AnimationsEnabled
        animToggle.Text = State.AnimationsEnabled and "Enabled" or "Disabled"
        animToggle.BackgroundColor3 = State.AnimationsEnabled and Theme.Success or Theme.SurfaceAlt
    end)

    local scaleCard = makeCard(page, UDim2.new(1, 0, 0, 54))
    create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 0),
        Size = UDim2.new(0.55, 0, 1, 0),
        BackgroundTransparency = 1,
        Font = Theme.FontMedium,
        Text = "Interface Scale Multiplier",
        TextColor3 = Theme.Text,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = scaleCard,
    })

    local scaleValLbl = create("TextLabel", {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -96, 0.5, 0),
        Size = UDim2.new(0, 50, 0, 24),
        BackgroundTransparency = 1,
        Font = Theme.FontBold,
        Text = "1.0x",
        TextColor3 = Theme.AccentSoft,
        TextSize = 12,
        Parent = scaleCard,
    })

    local minusBtn = makeButton(scaleCard, "−", Theme.SurfaceAlt, UDim2.new(0, 34, 0, 30))
    minusBtn.AnchorPoint = Vector2.new(1, 0.5)
    minusBtn.Position = UDim2.new(1, -52, 0.5, 0)

    local plusBtn = makeButton(scaleCard, "+", Theme.SurfaceAlt, UDim2.new(0, 34, 0, 30))
    plusBtn.AnchorPoint = Vector2.new(1, 0.5)
    plusBtn.Position = UDim2.new(1, -12, 0.5, 0)

    minusBtn.MouseButton1Click:Connect(function()
        State.UIScale = math.clamp(roundNum(State.UIScale - 0.1, 1), 0.7, 1.3)
        scaleValLbl.Text = tostring(State.UIScale) .. "x"
        updateResponsiveScale()
    end)

    plusBtn.MouseButton1Click:Connect(function()
        State.UIScale = math.clamp(roundNum(State.UIScale + 0.1, 1), 0.7, 1.3)
        scaleValLbl.Text = tostring(State.UIScale) .. "x"
        updateResponsiveScale()
    end)

    -- Official Avatar Save Card
    local saveAvatarCard = makeCard(page, UDim2.new(1, 0, 0, 82))
    create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 10),
        Size = UDim2.new(1, -190, 0, 20),
        BackgroundTransparency = 1,
        Font = Theme.FontBold,
        Text = "Official Roblox Avatar Save",
        TextColor3 = Theme.Text,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = saveAvatarCard,
    })
    create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 32),
        Size = UDim2.new(1, -190, 0, 38),
        BackgroundTransparency = 1,
        Font = Theme.Font,
        Text = "Prompts Roblox's AvatarEditorService to save your current HumanoidDescription (only works for items you own inside permitted games).",
        TextColor3 = Theme.TextMuted,
        TextSize = 11,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Parent = saveAvatarCard,
    })
    local officialSaveBtn = makeButton(saveAvatarCard, "Save Official", Theme.Accent, UDim2.new(0, 148, 0, 34))
    officialSaveBtn.AnchorPoint = Vector2.new(1, 0.5)
    officialSaveBtn.Position = UDim2.new(1, -12, 0.5, 0)
    officialSaveBtn.MouseButton1Click:Connect(function()
        local _, hum = getCharacter()
        if not AvatarEditorService or not hum then
            notify("Unavailable", "AvatarEditorService or Humanoid is unavailable.", "error")
            return
        end
        local ok, err = pcall(function()
            local desc = hum:GetAppliedDescription()
            AvatarEditorService:PromptSaveAvatar(desc, hum.RigType)
        end)
        if not ok then
            notify("Save Blocked", "Game or platform blocked PromptSaveAvatar: " .. tostring(err), "error")
        end
    end)

    -- 1-Click Round Debug Button
    local dbgCard = makeCard(page, UDim2.new(1, 0, 0, 56))
    create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 0),
        Size = UDim2.new(0.6, 0, 1, 0),
        BackgroundTransparency = 1,
        Font = Theme.FontMedium,
        Text = "Round Rig & Korblox Debug Report",
        TextColor3 = Theme.Text,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = dbgCard,
    })
    local dbgBtn = makeButton(dbgCard, "Copy Debug", Theme.SurfaceAlt, UDim2.new(0, 128, 0, 32))
    dbgBtn.AnchorPoint = Vector2.new(1, 0.5)
    dbgBtn.Position = UDim2.new(1, -12, 0.5, 0)
    dbgBtn.MouseButton1Click:Connect(function()
        local out = { "=== KANA ROUND DEBUG ===" }
        table.insert(out, "PlaceId: " .. tostring(game.PlaceId))
        table.insert(out, "LocalPlayer.Character: " .. tostring(LocalPlayer.Character and LocalPlayer.Character:GetFullName() or "nil"))
        local rigs = findAllLocalRigs()
        table.insert(out, "Detected Local Rigs (" .. tostring(#rigs) .. "):")
        for _, r in ipairs(rigs) do
            table.insert(out, "  - " .. r:GetFullName() .. " | RightLeg=" .. tostring(r:FindFirstChild("Right Leg") ~= nil) .. " | KANA_Korblox=" .. tostring(r:FindFirstChild("KANA_KorbloxDecor") ~= nil))
        end
        table.insert(out, "Korblox Debug: " .. tostring(State.LastKorbloxDebug or "not applied yet"))
        local report = table.concat(out, "\n")
        if typeof(setclipboard) == "function" then
            setclipboard(report)
            notify("Debug Copied", "Paste the report in chat.", "success")
        else
            print(report)
            notify("Debug Printed", "Check console (F9).", "warning")
        end
    end)

    -- API Documentation Card
    local docCard = makeCard(page, UDim2.new(1, 0, 0, 96))
    create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 10),
        Size = UDim2.new(1, -28, 0, 18),
        Font = Theme.FontBold,
        Text = "Hotkey & Environment Notes",
        TextColor3 = Theme.Text,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = docCard,
    })
    create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 30),
        Size = UDim2.new(1, -28, 0, 56),
        Font = Theme.Font,
        Text = "• PC Toggle Hotkey: RightShift (or click the floating KL button).\n• Mobile Toggle: Tap & drag the floating KL button.\n• Persistence: Outfits save to KANA_LARP_Outfits.json when writefile/readfile are supported; otherwise kept in memory for the session.",
        TextColor3 = Theme.TextMuted,
        TextSize = 11,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Parent = docCard,
    })
end

--// =========================================================================
--// TAB SWITCHING & WINDOW OPEN/CLOSE
--// =========================================================================
switchTab = function(targetName: string)
    State.ActiveTab = targetName
    for name, page in pairs(Pages) do
        local isActive = (name == targetName)
        page.Visible = isActive
        local navBtn = NavButtons[name]
        if navBtn then
            local ind = navBtn:FindFirstChild("Indicator")
            tween(navBtn, {
                BackgroundTransparency = isActive and 0.15 or 1,
                TextColor3 = isActive and Theme.Text or Theme.TextMuted,
            }, 0.16)
            if ind then
                tween(ind, { BackgroundTransparency = isActive and 0 or 1 }, 0.16)
            end
        end
    end
    if targetName == "Dashboard" and syncViewportPreview then
        syncViewportPreview()
    end
end

local function setWindowOpen(open: boolean)
    State.WindowOpen = open
    if open then
        MainWindow.Visible = true
        MainWindow.BackgroundTransparency = 1
        tween(MainWindow, { BackgroundTransparency = 0.16 }, 0.2)
    else
        tween(MainWindow, { BackgroundTransparency = 1 }, 0.16)
        task.delay(0.17, function()
            if not State.WindowOpen then
                MainWindow.Visible = false
            end
        end)
    end
end

FloatingBtn.MouseButton1Click:Connect(function()
    setWindowOpen(not State.WindowOpen)
end)

MinBtn.MouseButton1Click:Connect(function()
    setWindowOpen(false)
end)

CloseBtn.MouseButton1Click:Connect(function()
    for _, conn in ipairs(State.Connections) do
        pcall(function() conn:Disconnect() end)
    end
    ScreenGui:Destroy()
end)

table.insert(State.Connections, UserInputService.InputBegan:Connect(function(input, gp)
    if gp then return end
    if input.KeyCode == Enum.KeyCode.RightShift then
        setWindowOpen(not State.WindowOpen)
    end
end))

--// Reapply current local customizations after respawn / entering an Evade round
local function reapplyActiveLook()
    if not State.AutoReapplyOnSpawn then return end
    local char = getCharacter()
    if not char then return end

    -- Wait briefly for rig body parts to finish replicating
    if not char:FindFirstChild("Head") then
        char:WaitForChild("Head", 4)
    end
    task.wait(0.35)

    local savedItems = {}
    for _, entry in pairs(State.EquippedAccessories) do
        table.insert(savedItems, { id = entry.id, adjust = entry.adjust })
    end
    local savedBody = {}
    for slot, data in pairs(State.BodySlots) do
        if data then savedBody[slot] = data end
    end

    for _, item in ipairs(savedItems) do
        equipAssetById(item.id, item.adjust, true)
    end
    if savedBody.Head and savedBody.Head.mode == "headless" then
        applyHeadless(true, true)
    elseif savedBody.Head and savedBody.Head.id then
        applyCustomBodySlot("Head", savedBody.Head.id)
    end
    if savedBody.RightLeg and savedBody.RightLeg.mode == "korblox" then
        applyKorblox(true, true)
    end
    for slot, data in pairs(savedBody) do
        if slot ~= "Head" and slot ~= "RightLeg" and data.id then
            applyCustomBodySlot(slot, data.id)
        end
    end
end

local function onRigSpawned(newRig: Model?)
    local target = newRig or getCharacter()
    if not target or target == State.LastAppliedRig then return end
    State.LastAppliedRig = target
    snapshotOriginalAvatar()
    reapplyActiveLook()
    if refreshDashboard then refreshDashboard() end
    if syncViewportPreview then syncViewportPreview() end
end

table.insert(State.Connections, LocalPlayer.CharacterAdded:Connect(function(c)
    onRigSpawned(c)
end))

for _, folderName in ipairs({ "Players", "Rigs" }) do
    local folder = workspace:FindFirstChild(folderName)
    if folder then
        table.insert(State.Connections, folder.ChildAdded:Connect(function(child)
            if child.Name == LocalPlayer.Name and child:IsA("Model") then
                task.wait(0.25)
                reapplyActiveLook()
            end
        end))
    end
end

-- Lightweight watcher (0.75s): detects round rig swap AND missing/stripped local items
local watchAcc = 0
local isReapplying = false
table.insert(State.Connections, RunService.Heartbeat:Connect(function(dt)
    watchAcc = watchAcc + dt
    if watchAcc < 0.75 or isReapplying then return end
    watchAcc = 0
    if not State.AutoReapplyOnSpawn then return end

    local cur = getCharacter()
    if not cur then return end

    if cur ~= State.LastAppliedRig then
        isReapplying = true
        task.spawn(function()
            onRigSpawned(cur)
            isReapplying = false
        end)
        return
    end

    -- Verify active local customizations are mounted on ALL local rigs (Players + Rigs)
    local allRigs = findAllLocalRigs()
    local needsHeadless = false
    local needsKorblox = false
    local needsReapply = false

    for _, rig in ipairs(allRigs) do
        if State.BodySlots.Head and State.BodySlots.Head.mode == "headless" then
            local h = rig:FindFirstChild("Head")
            if h and h:IsA("BasePart") and h.Transparency < 0.99 then
                needsHeadless = true
            end
        end
        if State.BodySlots.RightLeg and State.BodySlots.RightLeg.mode == "korblox" then
            if not rig:FindFirstChild("KANA_KorbloxDecor") then
                needsKorblox = true
            end
        end
        if rig:FindFirstChild("Head") or rig:FindFirstChild("Torso") or rig:FindFirstChild("UpperTorso") then
            for key, entry in pairs(State.EquippedAccessories) do
                if entry.isAccessory and not rig:FindFirstChild("KANA_ACC_" .. key) then
                    needsReapply = true
                end
            end
        end
    end

    if needsHeadless then applyHeadless(true, true) end
    if needsKorblox then applyKorblox(true, true) end
    if needsReapply then
        isReapplying = true
        task.spawn(function()
            for key, entry in pairs(State.EquippedAccessories) do
                if entry.isAccessory then
                    local missing = false
                    for _, r in ipairs(findAllLocalRigs()) do
                        if (r:FindFirstChild("Head") or r:FindFirstChild("Torso") or r:FindFirstChild("UpperTorso")) and not r:FindFirstChild("KANA_ACC_" .. key) then
                            missing = true
                            break
                        end
                    end
                    if missing then
                        equipAssetById(entry.id, entry.adjust, true)
                    end
                end
            end
            isReapplying = false
        end)
    end
end))

--// Initial Boot
snapshotOriginalAvatar()
switchTab("Dashboard")
if refreshDashboard then refreshDashboard() end
if syncViewportPreview then syncViewportPreview() end

notify("KANA LARP Ready", "Local preview studio loaded. Press RightShift or tap KL to toggle.", "success")
