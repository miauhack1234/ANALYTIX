--[[
    ANALYTIX v26.5.15.2
    Roblox Studio - LocalScript
    Analyseur local en lecture seule pour ton propre jeu.

    Fonctionnalites:
      - Dashboard et statistiques
      - Scan annulable et traite par lots
      - Filtres par classe + recherche instantanee
      - Liste de resultats consultable\n      - Explorateur de scripts en jeu avec tentative de lecture Source et panneau de code
      - Historique des scans
      - Console horodatee
      - Interface sombre / vert retravaillee, accents et retours au survol
      - Mise a l'echelle responsive pour ecrans plus petits
      - Explorateur avec selection visuelle et recherche par chemin
      - Exports JSON / TXT / CSV / OBJ / MD directement dans l’interface en jeu

    Limites volontaires de securite:
      - Tente Source uniquement via pcall ; affiche un message si Roblox refuse l’accès
      - N'utilise pas CoreGui, gethui, setclipboard ou APIs d'executor
      - N'inspecte que les descendants accessibles du client
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")

-- ANALYTIX updater : les versions du script distant et du JSON doivent toujours correspondre.
local ANALYTIX_VERSION = "26.5.15.2"
local VERSION_URL = "https://raw.githubusercontent.com/miauhack1234/ANALYTIX/refs/heads/main/CodeVersion.json"
local SCRIPT_URL = "https://raw.githubusercontent.com/miauhack1234/ANALYTIX/refs/heads/main/ANALYTIX.lua"

local function fetchText(url)
    -- game:HttpGet est disponible dans certains executors ; GetAsync est le fallback Roblox.
    local ok, result = pcall(function() return game:HttpGet(url) end)
    if ok and type(result) == "string" and result ~= "" then return result end
    ok, result = pcall(function() return HttpService:GetAsync(url) end)
    if ok and type(result) == "string" and result ~= "" then return result end
    return nil, tostring(result)
end

local function checkForUpdate()
    print("[UPDATE] Verification des versions GitHub...")

    local versionText, versionError = fetchText(VERSION_URL)
    if not versionText then
        warn("[UPDATE] Verification impossible : CodeVersion.json inaccessible - " .. tostring(versionError))
        return
    end

    local decodeOk, remoteInfo = pcall(function()
        return HttpService:JSONDecode(versionText)
    end)
    if not decodeOk or type(remoteInfo) ~= "table" or type(remoteInfo.version) ~= "string" or remoteInfo.version == "" then
        warn("[UPDATE] CodeVersion.json invalide ; lancement de la version locale sans mise a jour.")
        return
    end

    -- Toujours lire le Lua distant : cela permet de detecter une publication partielle
    -- meme lorsque le JSON annonce encore la version locale.
    local source, sourceError = fetchText(SCRIPT_URL)
    if not source then
        warn("[UPDATE] Verification incomplete : ANALYTIX.lua inaccessible - " .. tostring(sourceError))
        return
    end

    local sourceVersion = source:match('local%s+ANALYTIX_VERSION%s*=%s*"([^"]+)"')
    if not sourceVersion then
        warn("[UPDATE] ANALYTIX.lua ne declare pas de version valide. Mise a jour annulee.")
        return
    end

    if sourceVersion ~= remoteInfo.version then
        warn("[UPDATE] PUBLICATION EN COURS : les deux fichiers GitHub n'ont pas la meme version.")
        warn("[UPDATE] ANALYTIX.lua : " .. sourceVersion)
        warn("[UPDATE] CodeVersion.json : " .. remoteInfo.version)
        warn("[UPDATE] Aucune mise a jour lancee. Attends que les deux fichiers soient synchronises.")
        return false, true
    end

    print("[UPDATE] Fichiers synchronises : " .. sourceVersion)
    if sourceVersion == ANALYTIX_VERSION then
        print("[UPDATE] ANALYTIX est deja a jour : " .. ANALYTIX_VERSION)
        return
    end

    print(string.format("[UPDATE] Mise a jour disponible : %s -> %s", ANALYTIX_VERSION, sourceVersion))
    if type(loadstring) ~= "function" then
        warn("[UPDATE] Mise a jour detectee, mais loadstring est indisponible dans cet environnement.")
        return
    end

    local compileOk, compiled = pcall(loadstring, source, "ANALYTIX_v" .. sourceVersion)
    if not compileOk or type(compiled) ~= "function" then
        warn("[UPDATE] Compilation de la mise a jour impossible : " .. tostring(compiled))
        return
    end

    local runOk, runError = pcall(compiled)
    if not runOk then
        warn("[UPDATE] Echec du lancement de la mise a jour : " .. tostring(runError))
        return
    end

    -- Le nouveau script est lance ; on arrete l'ancienne instance.
    return true
end

local updateStarted, publicationPending = checkForUpdate()
if updateStarted or publicationPending then return end
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
if not player then return end
local playerGui = player:WaitForChild("PlayerGui")

local old = playerGui:FindFirstChild("XenoTerminalV5")
if old then old:Destroy() end

local CONFIG = {
    WindowSize = UDim2.fromOffset(900, 590),
    BatchSize = 250,
    RefreshInterval = 0.08,
    MaxDisplayedResults = 500,
    ScanTargets = {
        Workspace = true,
        ReplicatedStorage = true,
        ReplicatedFirst = true,
        PlayerGui = true,
        PlayerScripts = true,
        Backpack = true,
        Character = true,
    },
}

local COLORS = {
    Background = Color3.fromRGB(10, 12, 20),
    Panel = Color3.fromRGB(18, 21, 33),
    Panel2 = Color3.fromRGB(26, 30, 46),
    Border = Color3.fromRGB(51, 61, 82),
    Text = Color3.fromRGB(228, 235, 248),
    Muted = Color3.fromRGB(143, 156, 180),
    Accent = Color3.fromRGB(0, 225, 210),
    Blue = Color3.fromRGB(117, 153, 255),
    Red = Color3.fromRGB(255, 91, 128),
    Yellow = Color3.fromRGB(255, 202, 105),
}

local state = {
    scanning = false,
    stopRequested = false,
    mode = "Tout",
    query = "",
    results = {},
    partGeometry = {},
    history = {},
    counts = {},
    scanned = 0,
    matched = 0,
    startedAt = 0,
    dark = true,
    activePage = "Dashboard",
}

local function corner(parent, radius)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius or 6)
    c.Parent = parent
    return c
end

local function stroke(parent, color, thickness)
    local s = Instance.new("UIStroke")
    s.Color = color or COLORS.Border
    s.Thickness = thickness or 1
    s.Parent = parent
    return s
end

local function make(className, props, parent)
    local obj = Instance.new(className)
    for k, v in pairs(props or {}) do obj[k] = v end
    obj.Parent = parent
    return obj
end

local gui = make("ScreenGui", {
    Name = "XenoTerminalV5",
    ResetOnSpawn = false,
    IgnoreGuiInset = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, playerGui)

local main = make("Frame", {
    Name = "Main",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Size = CONFIG.WindowSize,
    Position = UDim2.fromScale(0.5, 0.5),
    BackgroundColor3 = COLORS.Background,
    BorderSizePixel = 0,
    Active = true,
}, gui)
corner(main, 12)
stroke(main, COLORS.Border, 1)

local mainScale = make("UIScale", {Scale = 1}, main)
local function updateResponsiveScale()
    local camera = workspace.CurrentCamera
    if not camera then return end
    local viewport = camera.ViewportSize
    local fitX = math.max(0.62, (viewport.X - 24) / 900)
    local fitY = math.max(0.62, (viewport.Y - 24) / 590)
    mainScale.Scale = math.min(1, fitX, fitY)
end
updateResponsiveScale()
if workspace.CurrentCamera then
    workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsiveScale)
end

local mainGradient = make("UIGradient", {
    Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromRGB(17, 22, 24)),
        ColorSequenceKeypoint.new(1, Color3.fromRGB(9, 12, 14)),
    }),
    Rotation = 35,
}, main)

local top = make("Frame", {
    Size = UDim2.new(1, 0, 0, 42),
    BackgroundColor3 = COLORS.Panel2,
    BorderSizePixel = 0,
}, main)
corner(top, 10)
make("Frame", {Position = UDim2.new(0, 0, 1, -10), Size = UDim2.new(1, 0, 0, 10), BackgroundColor3 = COLORS.Panel2, BorderSizePixel = 0}, top)
make("Frame", {
    Position = UDim2.new(0, 0, 1, -2), Size = UDim2.new(1, 0, 0, 2),
    BackgroundColor3 = COLORS.Accent, BorderSizePixel = 0,
}, top)
make("UIGradient", {
    Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromRGB(73, 91, 255)),
        ColorSequenceKeypoint.new(0.5, COLORS.Accent),
        ColorSequenceKeypoint.new(1, Color3.fromRGB(73, 91, 255)),
    }),
}, top)

local title = make("TextLabel", {
    Position = UDim2.fromOffset(16, 0), Size = UDim2.new(1, -150, 1, 0),
    BackgroundTransparency = 1, Text = "◆  ANALYTIX  /  v" .. ANALYTIX_VERSION .. "  •  CYBER EDITION",
    TextColor3 = COLORS.Accent, Font = Enum.Font.Code, TextSize = 15,
    TextXAlignment = Enum.TextXAlignment.Left,
}, top)

local minimized = false
local normalWindowSize = CONFIG.WindowSize
local sidebar, content
local minimize = make("TextButton", {
    Position = UDim2.new(1, -84, 0, 0), Size = UDim2.fromOffset(40, 42),
    BackgroundTransparency = 1, Text = "—", TextColor3 = COLORS.Accent,
    Font = Enum.Font.Code, TextSize = 20,
}, top)
minimize.MouseButton1Click:Connect(function()
    minimized = not minimized
    if sidebar then sidebar.Visible = not minimized end
    if content then content.Visible = not minimized end
    main.Size = minimized and UDim2.fromOffset(320, 42) or normalWindowSize
    minimize.Text = minimized and "□" or "—"
    updateResponsiveScale()
end)

local close = make("TextButton", {
    Position = UDim2.new(1, -43, 0, 0), Size = UDim2.fromOffset(43, 42),
    BackgroundTransparency = 1, Text = "×", TextColor3 = COLORS.Text,
    Font = Enum.Font.Code, TextSize = 24,
}, top)
close.MouseButton1Click:Connect(function() gui:Destroy() end)

-- Deplacement de la fenetre
local dragging, dragInput, dragStart, startPosition
 top.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        startPosition = main.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end)
top.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then dragInput = input end
end)
UserInputService.InputChanged:Connect(function(input)
    if dragging and (input == dragInput or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - dragStart
        main.Position = UDim2.new(startPosition.X.Scale, startPosition.X.Offset + delta.X, startPosition.Y.Scale, startPosition.Y.Offset + delta.Y)
    end
end)

sidebar = make("Frame", {
    Position = UDim2.fromOffset(0, 42), Size = UDim2.new(0, 175, 1, -42),
    BackgroundColor3 = COLORS.Panel, BorderSizePixel = 0,
}, main)
make("Frame", {Position = UDim2.new(1, -1, 0, 0), Size = UDim2.new(0, 1, 1, 0), BackgroundColor3 = COLORS.Border, BorderSizePixel = 0}, sidebar)

content = make("Frame", {
    Position = UDim2.fromOffset(176, 42), Size = UDim2.new(1, -176, 1, -42),
    BackgroundTransparency = 1,
}, main)

local pageHolder = make("Frame", {Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1}, content)

local function label(parent, text, pos, size, color, textSize)
    return make("TextLabel", {
        Position = pos, Size = size, BackgroundTransparency = 1,
        Text = text, TextColor3 = color or COLORS.Text,
        Font = Enum.Font.Code, TextSize = textSize or 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Center,
    }, parent)
end

local function button(parent, text, pos, size, callback, accent)
    local b = make("TextButton", {
        Position = pos, Size = size, BackgroundColor3 = accent and Color3.fromRGB(18, 58, 39) or COLORS.Panel2,
        BorderSizePixel = 0, Text = text, TextColor3 = accent and COLORS.Accent or COLORS.Text,
        Font = Enum.Font.Code, TextSize = 12, AutoButtonColor = true,
    }, parent)
    corner(b, 5)
    stroke(b, accent and Color3.fromRGB(0, 105, 58) or COLORS.Border)
    b.MouseButton1Click:Connect(callback)
    return b
end

local pages = {}
local function newPage(name)
    local p = make("Frame", {Name = name, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false}, pageHolder)
    pages[name] = p
    return p
end

local dashboard = newPage("Dashboard")
local resultsPage = newPage("Résultats")
local historyPage = newPage("Historique")
local settingsPage = newPage("Paramètres")

local navItems = {"Dashboard", "Résultats", "Historique", "Paramètres"}
local function showPage(name)
    state.activePage = name
    for pageName, page in pairs(pages) do page.Visible = pageName == name end
    for _, child in ipairs(sidebar:GetChildren()) do
        if child:IsA("TextButton") and child:GetAttribute("PageName") then
            local selected = child:GetAttribute("PageName") == name
            child.BackgroundColor3 = selected and Color3.fromRGB(20, 54, 39) or COLORS.Panel
            child.TextColor3 = selected and COLORS.Accent or COLORS.Muted
        end
    end
end

label(sidebar, "ESPACE DE TRAVAIL", UDim2.fromOffset(14, 16), UDim2.new(1, -24, 0, 20), COLORS.Muted, 10)
for i, name in ipairs(navItems) do
    local nav = make("TextButton", {
        Position = UDim2.fromOffset(9, 48 + (i - 1) * 39), Size = UDim2.new(1, -18, 0, 32),
        BackgroundColor3 = COLORS.Panel, BorderSizePixel = 0,
        Text = "   " .. name, TextColor3 = COLORS.Muted,
        Font = Enum.Font.Code, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left,
    }, sidebar)
    corner(nav, 5)
    nav:SetAttribute("PageName", name)
    nav.MouseButton1Click:Connect(function() showPage(name) end)
end

local statusLabel = label(sidebar, "● PRÊT", UDim2.fromOffset(14, 0), UDim2.new(1, -25, 0, 22), COLORS.Accent, 11)
statusLabel.Position = UDim2.new(0, 14, 1, -38)

-- Dashboard
label(dashboard, "TABLEAU DE BORD", UDim2.fromOffset(20, 18), UDim2.new(1, -40, 0, 28), COLORS.Text, 18)
label(dashboard, "Vue d'ensemble de l'analyse en jeu", UDim2.fromOffset(20, 47), UDim2.new(1, -40, 0, 20), COLORS.Muted, 11)

local cards = {}
local cardSpecs = {
    {"Objets analysés", "0"}, {"Résultats", "0"}, {"Scripts", "0"}, {"Remotes", "0"},
}
for i, spec in ipairs(cardSpecs) do
    local x = 20 + (i - 1) * 168
    local card = make("Frame", {Position = UDim2.fromOffset(x, 86), Size = UDim2.fromOffset(154, 82), BackgroundColor3 = COLORS.Panel, BorderSizePixel = 0}, dashboard)
    corner(card, 7); stroke(card)
    label(card, spec[1], UDim2.fromOffset(12, 10), UDim2.new(1, -20, 0, 18), COLORS.Muted, 10)
    local value = label(card, spec[2], UDim2.fromOffset(12, 32), UDim2.new(1, -20, 0, 35), COLORS.Accent, 24)
    cards[spec[1]] = value
end

local scanInfo = make("Frame", {Position = UDim2.fromOffset(20, 184), Size = UDim2.new(1, -40, 0, 110), BackgroundColor3 = COLORS.Panel, BorderSizePixel = 0}, dashboard)
corner(scanInfo, 7); stroke(scanInfo)
label(scanInfo, "PROGRESSION DU SCAN", UDim2.fromOffset(14, 10), UDim2.new(1, -28, 0, 18), COLORS.Muted, 10)
local progressText = label(scanInfo, "En attente d'une analyse", UDim2.fromOffset(14, 34), UDim2.new(1, -28, 0, 20), COLORS.Text, 12)
local progressBack = make("Frame", {Position = UDim2.fromOffset(14, 68), Size = UDim2.new(1, -28, 0, 8), BackgroundColor3 = COLORS.Panel2, BorderSizePixel = 0}, scanInfo)
corner(progressBack, 4)
local progressFill = make("Frame", {Size = UDim2.fromScale(0, 1), BackgroundColor3 = COLORS.Accent, BorderSizePixel = 0}, progressBack)
corner(progressFill, 4)

local scanButton = button(dashboard, "> LANCER LE SCAN", UDim2.fromOffset(20, 312), UDim2.fromOffset(170, 38), function() end, true)
local stopButton = button(dashboard, "■ ARRÊTER", UDim2.fromOffset(200, 312), UDim2.fromOffset(120, 38), function() end, false)
local exportButton = button(dashboard, "EXPORTER JSON", UDim2.fromOffset(330, 312), UDim2.fromOffset(140, 38), function() end, false)
local exportTxtButton = button(dashboard, "EXPORTER TXT", UDim2.fromOffset(480, 312), UDim2.fromOffset(125, 38), function() end, false)
local exportCsvButton = button(dashboard, "EXPORTER CSV", UDim2.fromOffset(615, 312), UDim2.fromOffset(125, 38), function() end, false)
local exportObjButton = button(dashboard, "EXPORT OBJ", UDim2.fromOffset(20, 356), UDim2.fromOffset(105, 34), function() end, false)
local exportMdButton = button(dashboard, "MD COMPLET", UDim2.fromOffset(135, 356), UDim2.fromOffset(115, 34), function() end, false)
local exportMdObjButton = button(dashboard, "MD OBJ", UDim2.fromOffset(260, 356), UDim2.fromOffset(90, 34), function() end, false)
local exportMdJsonButton = button(dashboard, "MD JSON", UDim2.fromOffset(360, 356), UDim2.fromOffset(95, 34), function() end, false)
local exportMdTxtButton = button(dashboard, "MD TXT/CSV", UDim2.fromOffset(465, 356), UDim2.fromOffset(115, 34), function() end, false)
local scriptBrowserButton = button(dashboard, "SCRIPTS", UDim2.fromOffset(590, 356), UDim2.fromOffset(110, 34), function() end, false)

local consoleFrame = make("Frame", {Position = UDim2.fromOffset(20, 400), Size = UDim2.new(1, -40, 1, -420), BackgroundColor3 = Color3.fromRGB(8, 10, 11), BorderSizePixel = 0}, dashboard)
corner(consoleFrame, 7); stroke(consoleFrame)
label(consoleFrame, "CONSOLE / JOURNAL EN DIRECT", UDim2.fromOffset(12, 6), UDim2.new(1, -120, 0, 18), COLORS.Muted, 10)
local consoleClear = button(consoleFrame, "EFFACER", UDim2.new(1, -78, 0, 4), UDim2.fromOffset(66, 22), function() end, false)
local console = make("TextLabel", {
    Position = UDim2.fromOffset(12, 28), Size = UDim2.new(1, -24, 1, -38),
    BackgroundTransparency = 1, Text = "[SYSTEM] ANALYTIX v" .. ANALYTIX_VERSION .. " initialisé.\n[VERSION] Version chargée : " .. ANALYTIX_VERSION .. "\n[INFO] Prêt à analyser les objets accessibles.",
    TextColor3 = COLORS.Text, Font = Enum.Font.Code, TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
    TextWrapped = true,
}, consoleFrame)

consoleClear.MouseButton1Click:Connect(function()
    console.Text = "[SYSTEM] Journal effacé."
end)

local function log(level, message)
    local stamp = os.date("%H:%M:%S")
    local line = string.format("[%s] [%s] %s", stamp, level, tostring(message))
    console.Text = console.Text .. "\n" .. line
    local lines = string.split(console.Text, "\n")
    while #lines > 80 do table.remove(lines, 1) end
    console.Text = table.concat(lines, "\n")
end

-- Resultats
label(resultsPage, "EXPLORATEUR DE RÉSULTATS", UDim2.fromOffset(20, 18), UDim2.new(1, -40, 0, 28), COLORS.Text, 17)
local searchBox = make("TextBox", {
    Position = UDim2.fromOffset(20, 58), Size = UDim2.new(1, -40, 0, 34),
    BackgroundColor3 = COLORS.Panel, BorderSizePixel = 0,
    PlaceholderText = "Rechercher par nom, chemin ou classe...", PlaceholderColor3 = COLORS.Muted,
    Text = "", TextColor3 = COLORS.Text, Font = Enum.Font.Code, TextSize = 12,
    ClearTextOnFocus = false,
}, resultsPage)
corner(searchBox, 5); stroke(searchBox)

local refreshResults
local filterNames = {"Tout", "Script", "LocalScript", "ModuleScript", "RemoteEvent", "RemoteFunction", "Folder", "Model", "Part", "GUI", "Tool"}
local filterButtons = {}
local filterScroll = make("ScrollingFrame", {
    Position = UDim2.fromOffset(20, 101), Size = UDim2.new(1, -40, 0, 34),
    BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 2,
    ScrollingDirection = Enum.ScrollingDirection.X, CanvasSize = UDim2.fromOffset(#filterNames * 92, 0),
}, resultsPage)
for i, name in ipairs(filterNames) do
    local b = button(filterScroll, name, UDim2.fromOffset((i - 1) * 92, 1), UDim2.fromOffset(86, 29), function()
        state.mode = name
        for filterName, filterButton in pairs(filterButtons) do
            filterButton.TextColor3 = filterName == name and COLORS.Accent or COLORS.Text
        end
        -- La liste est reconstruite par refreshResults.
        if refreshResults then refreshResults() end
    end, false)
    filterButtons[name] = b
end
filterButtons.Tout.TextColor3 = COLORS.Accent

local resultCount = label(resultsPage, "0 résultat(s)", UDim2.fromOffset(20, 142), UDim2.new(1, -40, 0, 20), COLORS.Muted, 10)
local resultList = make("ScrollingFrame", {
    Position = UDim2.fromOffset(20, 166), Size = UDim2.new(1, -40, 1, -186),
    BackgroundColor3 = COLORS.Panel, BorderSizePixel = 0, ScrollBarThickness = 5,
    ScrollBarImageColor3 = COLORS.Muted, CanvasSize = UDim2.fromOffset(0, 0),
}, resultsPage)
corner(resultList, 6); stroke(resultList)
local resultLayout = make("UIListLayout", {Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder}, resultList)
make("UIPadding", {PaddingTop = UDim.new(0, 7), PaddingLeft = UDim.new(0, 7), PaddingRight = UDim.new(0, 7)}, resultList)

local inspectOverlay = make("Frame", {
    Name = "ObjectInspector", Size = UDim2.fromScale(1, 1),
    BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.35,
    Visible = false, ZIndex = 40,
}, resultsPage)
local inspectPanel = make("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.new(1, -70, 1, -90), BackgroundColor3 = COLORS.Panel,
    BorderSizePixel = 0, ZIndex = 41,
}, inspectOverlay)
corner(inspectPanel, 10); stroke(inspectPanel, COLORS.Accent, 1.5)
local inspectTitle = label(inspectPanel, "OBJECT INSPECTOR", UDim2.fromOffset(14, 10),
    UDim2.new(1, -60, 0, 24), COLORS.Accent, 13)
inspectTitle.ZIndex = 42
local inspectClose = button(inspectPanel, "FERMER", UDim2.new(1, -82, 0, 8),
    UDim2.fromOffset(68, 26), function() inspectOverlay.Visible = false end, false)
inspectClose.ZIndex = 42
local inspectText = make("TextBox", {
    Position = UDim2.fromOffset(14, 44), Size = UDim2.new(1, -28, 1, -58),
    BackgroundColor3 = Color3.fromRGB(9, 12, 20), BorderSizePixel = 0,
    Text = "", TextColor3 = COLORS.Text, Font = Enum.Font.Code, TextSize = 12,
    TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
    TextWrapped = true, MultiLine = true, ClearTextOnFocus = false,
    TextEditable = true, ZIndex = 42,
}, inspectPanel)
corner(inspectText, 6); stroke(inspectText)

local function showObjectInspector(item)
    local lines = {
        "NAME       : " .. tostring(item.name),
        "CLASS      : " .. tostring(item.className),
        "CATEGORY   : " .. tostring(item.category),
        "FULL PATH  : " .. tostring(item.path),
    }
    local instance = item.instance
    if instance then
        local ok, extra = pcall(function()
            local children = instance:GetChildren()
            local attributes = instance:GetAttributes()
            local attributeCount = 0
            for _ in pairs(attributes) do attributeCount += 1 end
            return {
                childCount = #children,
                attributeCount = attributeCount,
                parent = instance.Parent and instance.Parent:GetFullName() or "(aucun)",
                attributes = attributes,
            }
        end)
        if ok then
            table.insert(lines, "PARENT     : " .. tostring(extra.parent))
            table.insert(lines, "CHILDREN   : " .. tostring(extra.childCount))
            table.insert(lines, "ATTRIBUTES : " .. tostring(extra.attributeCount))
            table.insert(lines, "")
            table.insert(lines, "ATTRIBUTS")
            for key, value in pairs(extra.attributes) do
                table.insert(lines, "  " .. tostring(key) .. " = " .. tostring(value))
            end
        else
            table.insert(lines, "DETAILS    : objet devenu inaccessible")
        end
    else
        table.insert(lines, "DETAILS    : instance non disponible")
    end
    table.insert(lines, "")
    table.insert(lines, "NOTE : inspection en lecture seule. Le code source des scripts peut être bloqué par Roblox.")
    inspectText.Text = table.concat(lines, "\n")
    inspectOverlay.Visible = true
end

refreshResults = function()
    for _, child in ipairs(resultList:GetChildren()) do if child:IsA("TextButton") or child:IsA("TextLabel") then child:Destroy() end end
    local shown = 0
    local query = string.lower(state.query)
    for _, item in ipairs(state.results) do
        local classMatch = state.mode == "Tout" or item.category == state.mode or (state.mode == "Part" and item.className:find("Part")) or (state.mode == "GUI" and item.isGui)
        local text = string.lower(item.name .. " " .. item.path .. " " .. item.className)
        if classMatch and (query == "" or text:find(query, 1, true)) and shown < CONFIG.MaxDisplayedResults then
            shown += 1
            local row = make("TextButton", {
                Size = UDim2.new(1, -4, 0, 38), BackgroundColor3 = COLORS.Panel2,
                BorderSizePixel = 0, Text = "  [" .. item.className .. "]  " .. item.path,
                TextColor3 = COLORS.Text, Font = Enum.Font.Code, TextSize = 10,
                TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
                LayoutOrder = shown,
            }, resultList)
            corner(row, 4)
            row.MouseButton1Click:Connect(function()
                log("INFO", "Objet sélectionné : " .. item.path)
                showObjectInspector(item)
            end)
        end
    end
    resultCount.Text = string.format("%d résultat(s) affiché(s) / %d trouvé(s)", shown, #state.results)
    task.defer(function() resultList.CanvasSize = UDim2.fromOffset(0, resultLayout.AbsoluteContentSize.Y + 14) end)
end

searchBox:GetPropertyChangedSignal("Text"):Connect(function()
    state.query = searchBox.Text
    refreshResults()
end)

-- Historique
label(historyPage, "HISTORIQUE DES ANALYSES", UDim2.fromOffset(20, 18), UDim2.new(1, -150, 0, 28), COLORS.Text, 17)
local historyClear = button(historyPage, "VIDER", UDim2.new(1, -92, 0, 17), UDim2.fromOffset(72, 27), function()
    table.clear(state.history)
    refreshHistory()
    log("INFO", "Historique vidé.")
end, false)
local historyList = make("ScrollingFrame", {Position = UDim2.fromOffset(20, 60), Size = UDim2.new(1, -40, 1, -80), BackgroundColor3 = COLORS.Panel, BorderSizePixel = 0, ScrollBarThickness = 5, CanvasSize = UDim2.fromOffset(0, 0)}, historyPage)
corner(historyList, 6); stroke(historyList)
local historyLayout = make("UIListLayout", {Padding = UDim.new(0, 5)}, historyList)
make("UIPadding", {PaddingTop = UDim.new(0, 8), PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8)}, historyList)
local function refreshHistory()
    for _, child in ipairs(historyList:GetChildren()) do if child:IsA("TextLabel") then child:Destroy() end end
    for i = #state.history, 1, -1 do
        local h = state.history[i]
        make("TextLabel", {Size = UDim2.new(1, -4, 0, 48), BackgroundColor3 = COLORS.Panel2, BorderSizePixel = 0, Text = string.format("  #%d  %s\n  %d objets analysés  •  %d résultats  •  %.2fs", i, h.date, h.scanned, h.matched, h.duration), TextColor3 = COLORS.Text, Font = Enum.Font.Code, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left}, historyList)
    end
    task.defer(function() historyList.CanvasSize = UDim2.fromOffset(0, historyLayout.AbsoluteContentSize.Y + 16) end)
end

-- Parametres
label(settingsPage, "PARAMÈTRES & OUTILS", UDim2.fromOffset(20, 18), UDim2.new(1, -40, 0, 28), COLORS.Text, 17)
label(settingsPage, "Interface cyber • inspection locale • actions en lecture seule", UDim2.fromOffset(20, 46), UDim2.new(1, -40, 0, 18), COLORS.Accent, 10)
label(settingsPage, "Zones accessibles au client", UDim2.fromOffset(20, 62), UDim2.new(1, -40, 0, 20), COLORS.Muted, 11)
local targetButtons = {}
local targetY = 92
for targetName, enabled in pairs(CONFIG.ScanTargets) do
    local b
    b = button(settingsPage, (enabled and "[✓] " or "[ ] ") .. targetName, UDim2.fromOffset(20, targetY), UDim2.fromOffset(210, 31), function()
        if state.scanning then return end
        CONFIG.ScanTargets[targetName] = not CONFIG.ScanTargets[targetName]
        b.Text = (CONFIG.ScanTargets[targetName] and "[✓] " or "[ ] ") .. targetName
        b.TextColor3 = CONFIG.ScanTargets[targetName] and COLORS.Accent or COLORS.Muted
    end, false)
    targetButtons[targetName] = b
    b.TextColor3 = enabled and COLORS.Accent or COLORS.Muted
    targetY += 38
end
label(settingsPage, [[Fonctionnement : lecture seule, sans accès au code source des scripts.

Raccourci : Ctrl droit pour afficher ou masquer la fenêtre.

Exports JSON / TXT / CSV / OBJ préparés dans une fenêtre en jeu.
Copie le texte puis enregistre-le avec la bonne extension.
OBJ : boîtes approximatives des BaseParts accessibles.
RBXM / RBXMX : non disponibles depuis un LocalScript standard.]], UDim2.fromOffset(260, 92), UDim2.new(1, -280, 0, 120), COLORS.Muted, 11)


-- Fenetre d'export en jeu : contenu selectionnable et copiable.
-- Un LocalScript Roblox standard ne peut pas enregistrer un fichier sur l'appareil.
local exportOverlay = make("Frame", {
    Name = "ExportOverlay", Size = UDim2.fromScale(1, 1),
    BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.28,
    Visible = false, ZIndex = 20,
}, main)
local exportPanel = make("Frame", {
    Position = UDim2.new(0.5, -360, 0.5, -245), Size = UDim2.fromOffset(720, 490),
    BackgroundColor3 = COLORS.Panel, BorderSizePixel = 0, ZIndex = 21,
}, exportOverlay)
corner(exportPanel, 8); stroke(exportPanel)
local exportTitle = label(exportPanel, "EXPORT — COPIER LE CONTENU", UDim2.fromOffset(14, 10), UDim2.new(1, -70, 0, 24), COLORS.Accent, 13)
exportTitle.ZIndex = 22
local exportClose = make("TextButton", {
    Position = UDim2.new(1, -42, 0, 5), Size = UDim2.fromOffset(34, 30),
    Text = "×", TextColor3 = COLORS.Text, BackgroundColor3 = COLORS.Panel2,
    BorderSizePixel = 0, Font = Enum.Font.Code, TextSize = 20, ZIndex = 22,
}, exportPanel)
corner(exportClose, 4)
exportClose.MouseButton1Click:Connect(function() exportOverlay.Visible = false end)
local exportHint = label(exportPanel, "Copie tout le texte puis colle-le dans un éditeur et enregistre avec l’extension affichée.", UDim2.fromOffset(14, 40), UDim2.new(1, -28, 0, 28), COLORS.Muted, 10)
exportHint.ZIndex = 22
local exportPageSize = 150000 -- limite prudente sous les 200 000 caractères Roblox
local exportFullText = ""
local exportPageIndex = 1
local exportPageCount = 1

local exportPrev = make("TextButton", {
    Position = UDim2.fromOffset(14, 68), Size = UDim2.fromOffset(92, 26),
    Text = "◀ PRECEDENT", TextColor3 = COLORS.Text, BackgroundColor3 = COLORS.Panel2,
    BorderSizePixel = 0, Font = Enum.Font.Code, TextSize = 10, ZIndex = 22,
}, exportPanel)
local exportPageLabel = label(exportPanel, "PAGE 1 / 1", UDim2.fromOffset(116, 68),
    UDim2.fromOffset(130, 26), COLORS.Accent, 10)
exportPageLabel.ZIndex = 22
local exportNext = make("TextButton", {
    Position = UDim2.fromOffset(254, 68), Size = UDim2.fromOffset(92, 26),
    Text = "SUIVANT ▶", TextColor3 = COLORS.Text, BackgroundColor3 = COLORS.Panel2,
    BorderSizePixel = 0, Font = Enum.Font.Code, TextSize = 10, ZIndex = 22,
}, exportPanel)
local exportCopyHint = label(exportPanel,
    "Copie chaque page séparément, dans l'ordre. Ne saute aucune page.",
    UDim2.fromOffset(360, 68), UDim2.new(1, -374, 0, 26), COLORS.Muted, 9)
exportCopyHint.ZIndex = 22

local exportTextBox = make("TextBox", {
    Position = UDim2.fromOffset(14, 102), Size = UDim2.new(1, -28, 1, -116),
    BackgroundColor3 = Color3.fromRGB(8, 10, 11), BorderSizePixel = 0,
    Text = "", TextColor3 = COLORS.Text, PlaceholderText = "Données exportées...",
    PlaceholderColor3 = COLORS.Muted, Font = Enum.Font.Code, TextSize = 10,
    TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
    TextWrapped = false, ClearTextOnFocus = false, MultiLine = true,
    TextEditable = true, ZIndex = 22,
}, exportPanel)
corner(exportTextBox, 5); stroke(exportTextBox)

local function renderExportPage()
    local first = (exportPageIndex - 1) * exportPageSize + 1
    local last = math.min(#exportFullText, first + exportPageSize - 1)
    exportTextBox.Text = exportFullText:sub(first, last)
    exportPageLabel.Text = string.format("PAGE %d / %d", exportPageIndex, exportPageCount)
    exportPrev.Active = exportPageIndex > 1
    exportPrev.AutoButtonColor = exportPageIndex > 1
    exportNext.Active = exportPageIndex < exportPageCount
    exportNext.AutoButtonColor = exportPageIndex < exportPageCount
    exportTextBox.CursorPosition = 1
end

exportPrev.MouseButton1Click:Connect(function()
    if exportPageIndex > 1 then
        exportPageIndex -= 1
        renderExportPage()
    end
end)
exportNext.MouseButton1Click:Connect(function()
    if exportPageIndex < exportPageCount then
        exportPageIndex += 1
        renderExportPage()
    end
end)

local function showExport(extension, contentText)
    exportFullText = tostring(contentText or "")
    exportPageIndex = 1
    exportPageCount = math.max(1, math.ceil(#exportFullText / exportPageSize))
    exportHint.Text = "CONTENU ." .. extension .. " : copie toutes les pages dans l'ordre, puis enregistre en ." .. extension
    exportOverlay.Visible = true
    renderExportPage()
    exportTextBox:CaptureFocus()
    log("SUCCESS", string.format(
        "Export .%s prêt : %d caractères sur %d page(s). Copie chaque page dans l'ordre.",
        extension, #exportFullText, exportPageCount
    ))
end

-- JSON lisible : transforme le JSON compact de HttpService en JSON indenté.
-- Respecte les chaînes et les caractères échappés.
local function prettyJson(raw)
    local out, indent, inString, escaped = {}, 0, false, false
    local function addIndent()
        table.insert(out, "\n" .. string.rep("  ", indent))
    end
    for i = 1, #raw do
        local ch = raw:sub(i, i)
        if inString then
            table.insert(out, ch)
            if escaped then
                escaped = false
            elseif ch == "\\" then
                escaped = true
            elseif ch == '"' then
                inString = false
            end
        else
            if ch == '"' then
                inString = true
                table.insert(out, ch)
            elseif ch == "{" or ch == "[" then
                table.insert(out, ch)
                indent += 1
                addIndent()
            elseif ch == "}" or ch == "]" then
                indent = math.max(0, indent - 1)
                addIndent()
                table.insert(out, ch)
            elseif ch == "," then
                table.insert(out, ch)
                addIndent()
            elseif ch == ":" then
                table.insert(out, ": ")
            else
                table.insert(out, ch)
            end
        end
    end
    return table.concat(out)
end

-- Classification et scan
local function categoryOf(item)
    local className = item.ClassName
    if className == "Script" or className == "LocalScript" or className == "ModuleScript" then return className end
    if className == "RemoteEvent" or className == "RemoteFunction" then return className end
    if item:IsA("GuiObject") or item:IsA("ScreenGui") or item:IsA("SurfaceGui") or item:IsA("BillboardGui") then return "GUI" end
    if item:IsA("BasePart") then return "Part" end
    if item:IsA("Tool") then return "Tool" end
    if item:IsA("Folder") then return "Folder" end
    if item:IsA("Model") then return "Model" end
    return className
end

local function getTargets()
    local targets = {}
    for name, enabled in pairs(CONFIG.ScanTargets) do
        if enabled then
            local ok, instance = pcall(function()
                if name == "PlayerGui" then return playerGui end
                if name == "PlayerScripts" then return player:FindFirstChild("PlayerScripts") end
                if name == "Backpack" then return player:FindFirstChildOfClass("Backpack") end
                if name == "Character" then return player.Character end
                return game:GetService(name)
            end)
            if ok and instance then table.insert(targets, {name = name, instance = instance}) end
        end
    end
    return targets
end

local function updateDashboard()
    cards["Objets analysés"].Text = tostring(state.scanned)
    cards["Résultats"].Text = tostring(state.matched)
    cards["Scripts"].Text = tostring((state.counts.Script or 0) + (state.counts.LocalScript or 0) + (state.counts.ModuleScript or 0))
    cards["Remotes"].Text = tostring((state.counts.RemoteEvent or 0) + (state.counts.RemoteFunction or 0))
end

local function startScan()
    if state.scanning then return end
    state.scanning = true
    state.stopRequested = false
    state.results = {}
    state.partGeometry = {}
    state.counts = {}
    state.scanned = 0
    state.matched = 0
    state.startedAt = os.clock()
    progressFill.Size = UDim2.fromScale(0, 1)
    progressText.Text = "Préparation des zones..."
    statusLabel.Text = "● ANALYSE"
    statusLabel.TextColor3 = COLORS.Yellow
    log("INFO", "Début du scan local.")
    showPage("Dashboard")

    task.spawn(function()
        local targets = getTargets()
        local snapshots = {}
        local total = 0
        for _, target in ipairs(targets) do
            local ok, descendants = pcall(function() return target.instance:GetDescendants() end)
            if ok then
                snapshots[#snapshots + 1] = {name = target.name, items = descendants}
                total += #descendants
            else
                log("WARNING", "Zone inaccessible : " .. target.name)
            end
        end
        if total == 0 then total = 1 end
        local lastUpdate = 0
        local seenInstances = {}
        for _, snapshot in ipairs(snapshots) do
            for _, item in ipairs(snapshot.items) do
                if state.stopRequested then break end
                if seenInstances[item] then continue end
                seenInstances[item] = true
                if item == gui or item:IsDescendantOf(gui) then continue end
                state.scanned += 1
                local ok, className = pcall(function() return item.ClassName end)
                if ok then
                    local category = categoryOf(item)
                    state.counts[category] = (state.counts[category] or 0) + 1
                    if item:IsA("BasePart") and #state.partGeometry < 1200 then
                        local geometryOk, geometry = pcall(function()
                            return {name = item.Name, path = item:GetFullName(), cf = item.CFrame, size = item.Size}
                        end)
                        if geometryOk then table.insert(state.partGeometry, geometry) end
                    end
                    local match = state.mode == "Tout" or category == state.mode or (state.mode == "GUI" and category == "GUI") or (state.mode == "Part" and category == "Part")
                    if match then
                        local pathOk, path = pcall(function() return item:GetFullName() end)
                        if pathOk then
                            state.matched += 1
                            table.insert(state.results, {
                                name = item.Name,
                                path = path,
                                className = className,
                                category = category,
                                isGui = category == "GUI",
                                instance = item,
                            })
                        end
                    end
                end
                if state.scanned % CONFIG.BatchSize == 0 then RunService.Heartbeat:Wait() end
                if os.clock() - lastUpdate >= CONFIG.RefreshInterval then
                    local percent = math.clamp(state.scanned / total, 0, 1)
                    progressFill.Size = UDim2.fromScale(percent, 1)
                    progressText.Text = string.format("%d / %d objets  •  %d%%  •  %.1fs", state.scanned, total, math.floor(percent * 100), os.clock() - state.startedAt)
                    updateDashboard()
                    lastUpdate = os.clock()
                    RunService.Heartbeat:Wait()
                end
            end
            if state.stopRequested then break end
        end

        local duration = os.clock() - state.startedAt
        local wasStopped = state.stopRequested
        table.insert(state.history, {date = os.date("%d/%m/%Y %H:%M:%S"), scanned = state.scanned, matched = state.matched, duration = duration})
        state.scanning = false
        state.stopRequested = false
        progressFill.Size = UDim2.fromScale(1, 1)
        progressText.Text = string.format("%s  •  %d objets  •  %.2fs", wasStopped and "Scan interrompu" or "Scan terminé", state.scanned, duration)
        statusLabel.Text = "● PRÊT"
        statusLabel.TextColor3 = COLORS.Accent
        updateDashboard()
        refreshResults()
        refreshHistory()
        log(wasStopped and "WARNING" or "SUCCESS", string.format("%s : %d objets, %d résultats en %.2fs.", wasStopped and "Scan interrompu" or "Scan terminé", state.scanned, state.matched, duration))
    end)
end

scanButton.MouseButton1Click:Connect(startScan)
stopButton.MouseButton1Click:Connect(function()
    if state.scanning then
        state.stopRequested = true
        progressText.Text = "Arrêt demandé..."
        log("WARNING", "Demande d'arrêt reçue.")
    end
end)

exportButton.MouseButton1Click:Connect(function()
    local safeResults = {}
    for _, item in ipairs(state.results) do
        table.insert(safeResults, {
            className = tostring(item.className or ""),
            name = tostring(item.name or ""),
            path = tostring(item.path or ""),
            category = tostring(item.category or ""),
            isGui = item.isGui == true,
        })
    end
    local safeCounts = {}
    for name, count in pairs(state.counts) do
        safeCounts[tostring(name)] = tonumber(count) or 0
    end
    local payload = {
        format = "XENO_JSON", version = "26.5.15",
        exportedAt = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        scanned = tonumber(state.scanned) or 0,
        matched = tonumber(state.matched) or 0,
        counts = safeCounts, results = safeResults,
    }
    local ok, encoded = pcall(function() return HttpService:JSONEncode(payload) end)
    if ok and type(encoded) == "string" then
        showExport("json", prettyJson(encoded))
    else
        log("ERROR", "JSON invalide : " .. tostring(encoded))
    end
end)

local function csvEscape(value)
    local textValue = tostring(value or "")
    return '"' .. textValue:gsub('"', '""') .. '"'
end

exportTxtButton.MouseButton1Click:Connect(function()
    local lines = {"XENO TERMINAL - RAPPORT D'ANALYSE",
        "Date : " .. os.date("%d/%m/%Y %H:%M:%S"),
        "Objets analyses : " .. tostring(state.scanned),
        "Resultats : " .. tostring(state.matched), "", "CLASSE | NOM | CHEMIN"}
    for _, item in ipairs(state.results) do
        table.insert(lines, string.format("%s | %s | %s", item.className, item.name, item.path))
    end
    showExport("txt", table.concat(lines, "\n"))
end)

exportCsvButton.MouseButton1Click:Connect(function()
    local lines = {"Class,Name,Path"}
    for _, item in ipairs(state.results) do
        table.insert(lines, table.concat({
            csvEscape(item.className), csvEscape(item.name), csvEscape(item.path)
        }, ","))
    end
    showExport("csv", table.concat(lines, "\n"))
end)

local function objSafeName(value)
    local result = tostring(value or "Part"):gsub("[^%w_%-]", "_")
    return result ~= "" and result or "Part"
end

exportObjButton.MouseButton1Click:Connect(function()
    if #state.partGeometry == 0 then
        log("WARNING", "Aucun volume BasePart. Lance un scan avant l'export OBJ.")
        return
    end
    local lines = {
        "# XENO TERMINAL OBJ export",
        "# Chaque BasePart est represente par une boite orientee approximative.",
        "# Les meshes originaux, textures et formes SpecialMesh ne sont pas extraits.",
    }
    local vertexOffset = 0
    for index, part in ipairs(state.partGeometry) do
        local half = part.size * 0.5
        local points = {
            Vector3.new(-half.X,-half.Y,-half.Z), Vector3.new(half.X,-half.Y,-half.Z),
            Vector3.new(half.X,half.Y,-half.Z), Vector3.new(-half.X,half.Y,-half.Z),
            Vector3.new(-half.X,-half.Y,half.Z), Vector3.new(half.X,-half.Y,half.Z),
            Vector3.new(half.X,half.Y,half.Z), Vector3.new(-half.X,half.Y,half.Z),
        }
        table.insert(lines, "o " .. objSafeName(part.name) .. "_" .. index)
        for _, point in ipairs(points) do
            local worldPoint = part.cf:PointToWorldSpace(point)
            table.insert(lines, string.format("v %.6f %.6f %.6f", worldPoint.X, worldPoint.Y, worldPoint.Z))
        end
        local faces = {{1,4,3,2},{5,6,7,8},{1,2,6,5},{2,3,7,6},{3,4,8,7},{4,1,5,8}}
        for _, face in ipairs(faces) do
            table.insert(lines, string.format("f %d %d %d %d",
                vertexOffset+face[1], vertexOffset+face[2], vertexOffset+face[3], vertexOffset+face[4]))
        end
        vertexOffset += 8
    end
    showExport("obj", table.concat(lines, "\n"))
end)


-- Export unique Markdown contenant les quatre formats.
exportMdButton.MouseButton1Click:Connect(function()
    local payload = {
        format = "XENO_JSON", version = "26.5.15",
        exportedAt = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        scanned = state.scanned, matched = state.matched,
        counts = state.counts, results = state.results,
    }
    local ok, jsonText = pcall(function() return HttpService:JSONEncode(payload) end)
    if not ok then
        log("ERROR", "Export MD impossible : JSON invalide - " .. tostring(jsonText))
        return
    end

    local txt = {"XENO TERMINAL - RAPPORT", "Date : " .. os.date("%d/%m/%Y %H:%M:%S"),
        "Objets uniques analyses : " .. tostring(state.scanned),
        "Resultats : " .. tostring(state.matched), "", "CLASSE | NOM | CHEMIN"}
    local csv = {"Class,Name,Category,Path"}
    for _, item in ipairs(state.results) do
        table.insert(txt, string.format("%s | %s | %s", item.className, item.name, item.path))
        table.insert(csv, table.concat({
            csvEscape(item.className), csvEscape(item.name),
            csvEscape(item.category), csvEscape(item.path)
        }, ","))
    end

    local obj = {"# XENO TERMINAL OBJ", "# Exemple de geometrie : sommets v, faces f, objet o.",
        "o Exemple_3D", "v 0.000000 0.000000 0.000000",
        "v 1.000000 0.000000 0.000000", "v 1.000000 1.000000 0.000000",
        "v 0.000000 1.000000 0.000000", "f 1 2 3 4"}
    local vertexOffset = 0
    for index, part in ipairs(state.partGeometry) do
        local half = part.size * 0.5
        local points = {
            Vector3.new(-half.X,-half.Y,-half.Z), Vector3.new(half.X,-half.Y,-half.Z),
            Vector3.new(half.X,half.Y,-half.Z), Vector3.new(-half.X,half.Y,-half.Z),
            Vector3.new(-half.X,-half.Y,half.Z), Vector3.new(half.X,-half.Y,half.Z),
            Vector3.new(half.X,half.Y,half.Z), Vector3.new(-half.X,half.Y,half.Z),
        }
        table.insert(obj, "o " .. objSafeName(part.name) .. "_" .. index)
        for _, point in ipairs(points) do
            local v = part.cf:PointToWorldSpace(point)
            table.insert(obj, string.format("v %.6f %.6f %.6f", v.X, v.Y, v.Z))
        end
        local faces = {{1,4,3,2},{5,6,7,8},{1,2,6,5},{2,3,7,6},{3,4,8,7},{4,1,5,8}}
        for _, f in ipairs(faces) do
            table.insert(obj, string.format("f %d %d %d %d",
                vertexOffset+f[1], vertexOffset+f[2], vertexOffset+f[3], vertexOffset+f[4]))
        end
        vertexOffset += 8
    end

    local md = {
        "# XENO TERMINAL - EXPORT COMPLET",
        "",
        "> Mode d'emploi : copie tout ce document dans un éditeur de texte, puis enregistre-le en UTF-8 avec le nom XENO_EXPORT.md.",
        "", "- Date : " .. os.date("%d/%m/%Y %H:%M:%S"),
        "- Objets uniques : " .. tostring(state.scanned),
        "- Resultats : " .. tostring(state.matched),
        "- Volumes 3D approx. : " .. tostring(#state.partGeometry),
        "", "## JSON", "````json", prettyJson(jsonText), "````",
        "", "## TXT", "```text", table.concat(txt, "\n"), "```",
        "", "## CSV", "```csv", table.concat(csv, "\n"), "```",
        "", "## OBJ - exemple", "```obj",
        "# Exemple d'un objet 3D",
        "o Exemple_3D",
        "v 0.000000 0.000000 0.000000",
        "v 1.000000 0.000000 0.000000",
        "v 1.000000 1.000000 0.000000",
        "v 0.000000 1.000000 0.000000",
        "f 1 2 3 4", "```",
        "", "## OBJ - geometriques accessibles",
        "```obj", table.concat(obj, "\n"), "```",
        "", "> OBJ represente des boites approximatives BasePart, pas les meshes originaux.",
        "> Pour obtenir un fichier JSON autonome : copie uniquement le contenu du bloc JSON dans un nouveau fichier et enregistre-le en UTF-8 sous XENO_EXPORT.json.",
        "> Le document Markdown doit etre enregistre sous XENO_EXPORT.md. Cette interface affiche le texte : elle ne cree pas directement de fichier sur ton appareil.",
    }
    showExport("md", table.concat(md, "\n"))
end)

-- Exports Markdown separes : un document autonome par type de donnees.
local function makeMarkdownTable(title, headers, rows)
    local out = {"# " .. title, "", "| " .. table.concat(headers, " | ") .. " |"}
    local separators = {}
    for _ = 1, #headers do table.insert(separators, "---") end
    table.insert(out, "| " .. table.concat(separators, " | ") .. " |")
    for _, row in ipairs(rows) do
        local cells = {}
        for i, value in ipairs(row) do
            local cell = tostring(value or ""):gsub("|", "\\|"):gsub("\r?\n", " ")
            cells[i] = cell
        end
        table.insert(out, "| " .. table.concat(cells, " | ") .. " |")
    end
    return table.concat(out, "\n")
end

local function buildJsonExport()
    local safeResults = {}
    for _, item in ipairs(state.results) do
        table.insert(safeResults, {
            className = tostring(item.className or ""), name = tostring(item.name or ""),
            path = tostring(item.path or ""), category = tostring(item.category or ""),
            isGui = item.isGui == true,
        })
    end
    local safeCounts = {}
    for name, count in pairs(state.counts) do safeCounts[tostring(name)] = tonumber(count) or 0 end
    local payload = {
        format = "XENO_JSON", version = "26.5.15", exportedAt = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        scanned = tonumber(state.scanned) or 0, matched = tonumber(state.matched) or 0,
        counts = safeCounts, results = safeResults,
    }
    return prettyJson(HttpService:JSONEncode(payload))
end

local function buildObjExport()
    local out = {"# XENO OBJ - volumes BasePart accessibles", "# Geometrie en boites approximees; meshes originaux non extraits."}
    local offset = 0
    for index, part in ipairs(state.partGeometry) do
        local half = part.size * 0.5
        local corners = {
            Vector3.new(-half.X,-half.Y,-half.Z), Vector3.new(half.X,-half.Y,-half.Z),
            Vector3.new(half.X,half.Y,-half.Z), Vector3.new(-half.X,half.Y,-half.Z),
            Vector3.new(-half.X,-half.Y,half.Z), Vector3.new(half.X,-half.Y,half.Z),
            Vector3.new(half.X,half.Y,half.Z), Vector3.new(-half.X,half.Y,half.Z),
        }
        table.insert(out, "o " .. objSafeName(part.name) .. "_" .. index)
        for _, cornerPoint in ipairs(corners) do
            local v = part.cf:PointToWorldSpace(cornerPoint)
            table.insert(out, string.format("v %.6f %.6f %.6f", v.X, v.Y, v.Z))
        end
        for _, face in ipairs({{1,4,3,2},{5,6,7,8},{1,2,6,5},{2,3,7,6},{3,4,8,7},{4,1,5,8}}) do
            table.insert(out, string.format("f %d %d %d %d", offset+face[1], offset+face[2], offset+face[3], offset+face[4]))
        end
        offset += 8
    end
    return table.concat(out, "\n")
end

exportMdJsonButton.MouseButton1Click:Connect(function()
    local ok, json = pcall(buildJsonExport)
    if not ok then log("ERROR", "Creation MD JSON impossible : " .. tostring(json)); return end
    showExport("md", "# XENO - DONNEES JSON\n\n```json\n" .. json .. "\n```\n")
end)

exportMdObjButton.MouseButton1Click:Connect(function()
    local obj = buildObjExport()
    local doc = "# XENO - GEOMETRIE 3D\n\n" ..
        "Nombre de volumes : " .. tostring(#state.partGeometry) .. "\n\n" ..
        "Format OBJ : `o` nom d'objet, `v` sommet, `f` face.\n\n```obj\n" .. obj .. "\n```\n"
    showExport("md", doc)
end)

exportMdTxtButton.MouseButton1Click:Connect(function()
    local rows = {}
    for _, item in ipairs(state.results) do
        table.insert(rows, {item.className, item.name, item.category, item.path})
    end
    local doc = "# XENO - RAPPORT TXT ET CSV\n\n" ..
        "Objets analyses : " .. tostring(state.scanned) .. "  \nResultats : " .. tostring(state.matched) .. "\n\n" ..
        makeMarkdownTable("Inventaire", {"Classe", "Nom", "Categorie", "Chemin"}, rows) .. "\n"
    showExport("md", doc)
end)

-- Explorateur de scripts : liste interactive et panneau de détails.
-- Roblox ne permet pas à un LocalScript de lire Script.Source en jeu.
local scriptBrowser = make("Frame", {
    Name = "ScriptBrowser", Size = UDim2.fromScale(1, 1),
    BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.25,
    Visible = false, ZIndex = 30,
}, main)
local scriptPanel = make("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.new(1, -34, 1, -34),
    BackgroundColor3 = COLORS.Panel, BorderSizePixel = 0, ZIndex = 31,
}, scriptBrowser)
corner(scriptPanel, 12); stroke(scriptPanel, COLORS.Accent, 1.5)
local browserTitle = label(scriptPanel, "◆  XENO  /  SCRIPT EXPLORER     •     LIVE INSPECTOR", UDim2.fromOffset(16, 10),
    UDim2.new(1, -70, 0, 26), COLORS.Accent, 15)
browserTitle.ZIndex = 32
local scriptClose = make("TextButton", {
    Position = UDim2.new(1, -42, 0, 5), Size = UDim2.fromOffset(34, 30),
    BackgroundColor3 = COLORS.Panel2, BorderSizePixel = 0,
    Text = "×", TextColor3 = COLORS.Text, Font = Enum.Font.Code,
    TextSize = 22, ZIndex = 32,
}, scriptPanel)
corner(scriptClose, 5)
scriptClose.MouseButton1Click:Connect(function() scriptBrowser.Visible = false end)

local scriptSearch = make("TextBox", {
    Position = UDim2.fromOffset(16, 48), Size = UDim2.new(1, -32, 0, 32),
    BackgroundColor3 = COLORS.Panel2, BorderSizePixel = 0,
    PlaceholderText = "⌕  Rechercher par nom, classe ou chemin...",
    PlaceholderColor3 = COLORS.Muted, Text = "", TextColor3 = COLORS.Text,
    Font = Enum.Font.Code, TextSize = 12, ClearTextOnFocus = false, ZIndex = 32,
}, scriptPanel)
corner(scriptSearch, 5); stroke(scriptSearch)

local scriptList = make("ScrollingFrame", {
    Position = UDim2.fromOffset(16, 90), Size = UDim2.new(0.48, -20, 1, -106),
    BackgroundColor3 = COLORS.Background, BorderSizePixel = 0,
    ScrollBarThickness = 4, CanvasSize = UDim2.fromOffset(0, 0), ZIndex = 32,
}, scriptPanel)
corner(scriptList, 5); stroke(scriptList)
local scriptLayout = make("UIListLayout", {
    Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder,
}, scriptList)
make("UIPadding", {PaddingTop = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6),
    PaddingRight = UDim.new(0, 6)}, scriptList)

local scriptDetails = make("Frame", {
    Position = UDim2.new(0.48, 4, 0, 90), Size = UDim2.new(0.52, -20, 1, -106),
    BackgroundColor3 = COLORS.Background, BorderSizePixel = 0, ZIndex = 32,
}, scriptPanel)
corner(scriptDetails, 5); stroke(scriptDetails)
local scriptDetailTitle = label(scriptDetails, "Sélectionne un script", UDim2.fromOffset(12, 12),
    UDim2.new(1, -24, 0, 28), COLORS.Accent, 13)
scriptDetailTitle.ZIndex = 33
local scriptDetailText = make("TextBox", {
    Position = UDim2.fromOffset(12, 48), Size = UDim2.new(1, -24, 1, -60),
    BackgroundTransparency = 1, ClearTextOnFocus = false, MultiLine = true,
    TextEditable = false, TextWrapped = false, TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top, Text = "Les scripts détectés apparaîtront à gauche.\n\nSélectionne un élément pour tenter d'afficher son code ici.",
    TextColor3 = Color3.fromRGB(190, 218, 204), Font = Enum.Font.Code, TextSize = 12,
    ZIndex = 33,
}, scriptDetails)

local browserFooter = label(scriptPanel,
    "READ-ONLY  •  SOURCE ACCESS: ENVIRONMENT-DEPENDENT  •  SERVER CODE MAY BE HIDDEN",
    UDim2.new(0, 16, 1, -20), UDim2.new(1, -32, 0, 14), COLORS.Muted, 9)
browserFooter.ZIndex = 33

local function openScriptInfo(item)
    scriptDetailTitle.Text = "[" .. item.className .. "] " .. item.name
    local readable, source = false, nil

    -- Essai de l'API Source (disponible uniquement dans certains contextes).
    if item.instance then
        readable, source = pcall(function() return item.instance.Source end)
    end

    -- Certains environnements d'exécution exposent un décompilateur.
    -- On ne l'appelle que s'il existe et on garde l'échec sous contrôle.
    if (not readable or type(source) ~= "string" or source == "") and item.instance then
        local decompiler = nil
        if type(decompile) == "function" then
            decompiler = decompile
        else
            local okEnv, execEnv = pcall(function()
                return type(getgenv) == "function" and getgenv() or nil
            end)
            if okEnv and type(execEnv) == "table" and type(execEnv.decompile) == "function" then
                decompiler = execEnv.decompile
            end
        end
        if decompiler then
            local okDump, dumped = pcall(decompiler, item.instance)
            if okDump and type(dumped) == "string" and dumped ~= "" then
                readable, source = true, dumped
            end
        end
    end

    if readable and type(source) == "string" and source ~= "" then
        scriptDetailText.Text = source
        log("SUCCESS", "Code récupéré : " .. (item.path or item.name))
    else
        local reason
        if item.className == "Script" then
            reason = "Script serveur : son code n'est généralement pas disponible côté client."
        else
            reason = "Lecture Source refusée ou décompilateur indisponible/non compatible dans cet environnement Xeno."
        end
        scriptDetailText.Text =
            "-- CODE SOURCE NON DISPONIBLE\n\n" ..
            "-- Nom : " .. item.name .. "\n" ..
            "-- Type : " .. item.className .. "\n" ..
            "-- Chemin : " .. (item.path or "indisponible") .. "\n\n" ..
            "-- " .. reason .. "\n\n" ..
            "-- Interface compatible avec les environnements Roblox executant ce LocalScript." ..
            "\n-- La lecture du code depend des permissions Roblox et des fonctions exposees par l'executant." ..
            "\n-- Aucun outil ne peut garantir la lecture de tous les scripts serveur ou proteges."
        log("WARNING", "Code indisponible : " .. (item.path or item.name))
    end
end

local function refreshScriptBrowser()
    for _, child in ipairs(scriptList:GetChildren()) do
        if child:IsA("TextButton") then child:Destroy() end
    end
    local query = string.lower(scriptSearch.Text)
    local count = 0
    for _, item in ipairs(state.results) do
        local isScript = item.className == "Script"
            or item.className == "LocalScript" or item.className == "ModuleScript"
        local haystack = string.lower((item.name or "") .. " " .. (item.path or "") .. " " .. item.className)
        if isScript and (query == "" or haystack:find(query, 1, true)) then
            count += 1
            local captured = item
            local row = make("TextButton", {
                Size = UDim2.new(1, -4, 0, 36),
                BackgroundColor3 = COLORS.Panel2, BorderSizePixel = 0,
                Text = "  " .. item.className .. "  |  " .. item.name,
                TextColor3 = COLORS.Text, Font = Enum.Font.Code, TextSize = 10,
                TextXAlignment = Enum.TextXAlignment.Left,
                TextTruncate = Enum.TextTruncate.AtEnd,
                LayoutOrder = count, ZIndex = 33,
            }, scriptList)
            corner(row, 5)
            local rowStroke = stroke(row, COLORS.Border, 1)
            row.MouseEnter:Connect(function()
                row.BackgroundColor3 = Color3.fromRGB(31, 42, 39)
                rowStroke.Color = COLORS.Accent
            end)
            row.MouseLeave:Connect(function()
                row.BackgroundColor3 = COLORS.Panel2
                rowStroke.Color = COLORS.Border
            end)
            row.MouseButton1Click:Connect(function()
                for _, other in ipairs(scriptList:GetChildren()) do
                    if other:IsA("TextButton") then
                        other.BackgroundColor3 = COLORS.Panel2
                    end
                end
                row.BackgroundColor3 = Color3.fromRGB(24, 55, 42)
                openScriptInfo(captured)
            end)
        end
    end
    task.defer(function()
        scriptList.CanvasSize = UDim2.fromOffset(0, scriptLayout.AbsoluteContentSize.Y + 12)
    end)
    if count == 0 then
        scriptDetailTitle.Text = "Aucun script trouvé"
        scriptDetailText.Text = state.scanned == 0
            and "Lance d'abord un scan depuis le tableau de bord."
            or "Aucun Script, LocalScript ou ModuleScript ne correspond à la recherche."
    end
end

scriptSearch:GetPropertyChangedSignal("Text"):Connect(refreshScriptBrowser)
scriptBrowserButton.MouseButton1Click:Connect(function()
    if state.scanned == 0 then
        log("WARNING", "Lance un scan avant d'ouvrir l'explorateur de scripts.")
    end
    scriptSearch.Text = ""
    refreshScriptBrowser()
    scriptBrowser.Visible = true
end)

-- Navigation clavier : RightControl affiche/masque l'interface
UserInputService.InputBegan:Connect(function(input, processed)
    if not processed and input.KeyCode == Enum.KeyCode.RightControl then
        main.Visible = not main.Visible
    end
end)

showPage("Dashboard")
updateDashboard()
refreshResults()
refreshHistory()
log("INFO", "Interface prête. Ctrl droit : afficher/masquer.")
