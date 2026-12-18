local function bootstrapCompatibility()
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local fenv = getfenv(1)
    local missing = {}

    local function grab(name)
        for _, source in ipairs({ fenv, genv, _G }) do
            local found, value = pcall(function()
                return source[name]
            end)
            if found and type(value) == "function" then
                return value
            end
        end
        return nil
    end

    local function grabTable(name)
        local found, value = pcall(function()
            return fenv[name] or genv[name]
        end)
        if found and type(value) == "table" then
            return value
        end
        return nil
    end

    local function publish(name, value)
        if not value then
            table.insert(missing, name)
            return
        end
        pcall(function()
            genv[name] = value
        end)
        pcall(function()
            fenv[name] = value
        end)
    end

    local connectionsOf = grab("getconnections") or grab("get_signal_cons")
    publish("getconnections", connectionsOf)
    local writeable = grab("make_writeable")
    local readonly = grab("make_readonly")
    local debugMeta = debug and debug.getmetatable

    publish("getrawmetatable", grab("getrawmetatable") or grab("get_raw_metatable") or debugMeta)

    publish("setreadonly", grab("setreadonly") or grab("set_readonly") or (writeable and readonly and function(target, state)
        if state then
            readonly(target)
        else
            writeable(target)
        end
    end))

    publish("getnamecallmethod", grab("getnamecallmethod") or grab("get_namecall_method"))

    local setIdentity = grab("setthreadidentity") or grab("set_thread_identity")
    local readIdentity = grab("getthreadidentity") or grab("get_thread_identity")

    if setIdentity then
        publish("setthreadidentity", setIdentity)
    end
    if readIdentity then
        publish("getthreadidentity", readIdentity)
    end

    local native = grab("firesignal") or grab("fire_signal")
    local viaConnections = connectionsOf and function(signal, ...)
        for _, connection in ipairs(connectionsOf(signal)) do
            pcall(connection.Fire, connection, ...)
        end
    end

    if native and viaConnections then
        local probe = Instance.new("BindableEvent")
        local landed = false
        probe.Event:Connect(function()
            landed = true
        end)
        pcall(native, probe.Event, true)
        task.wait(0.1)
        probe:Destroy()
        if not landed then
            native = nil
        end
    end

    local fire = native or viaConnections
    publish("firesignal", fire and function(signal, ...)
        if not setIdentity then
            return fire(signal, ...)
        end
        local restore = readIdentity and readIdentity()
        pcall(setIdentity, 2)
        pcall(fire, signal, ...)
        if restore then
            pcall(setIdentity, restore)
        end
    end)

    publish("loadstring", grab("loadstring") or grab("load"))

    local send = grab("request") or grab("http_request")
    if not send then
        local syntax = grabTable("syn") or grabTable("http") or grabTable("fluxus")
        send = syntax and syntax.request
    end

    publish("httpGet", function(url)
        local reached, body = pcall(function()
            return game:HttpGet(url)
        end)
        if reached and type(body) == "string" and #body > 0 then
            return body
        end
        if send then
            local sent, response = pcall(send, { Url = url, Method = "GET" })
            if sent and type(response) == "table" and type(response.Body) == "string" then
                return response.Body
            end
        end
        error("SAGEBAIT: no working HTTP method for " .. tostring(url), 0)
    end)

    local hidden = grab("gethui") or grab("get_hidden_gui")
    local guard = grab("protect_gui")
    if not guard then
        local syntax = grabTable("syn")
        guard = syntax and syntax.protect_gui
    end
    publish("hidegui", function(gui)
        if guard then pcall(guard, gui) end
        if hidden then
            local reached, container = pcall(hidden)
            if reached and typeof(container) == "Instance" then
                gui.Parent = container
                return
            end
        end
        local pulled, core = pcall(game.GetService, game, "CoreGui")
        if pulled and core then
            local placed = pcall(function() gui.Parent = core end)
            if placed then return end
        end
        gui.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
    end)

    if #missing > 0 then
        warn("SAGEBAIT: this executor has no " .. table.concat(missing, ", ") .. " - features that need them stay off")
    end
end

bootstrapCompatibility()

do
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local prior = rawget(genv, "SAGEBAIT_SESSION") or genv.SAGEBAIT_SESSION
    local carried = type(prior) == "table" and prior.vault or nil
    if type(prior) == "table" and type(prior.unload) == "function" then
        pcall(prior.unload)
    end
    local mt = getrawmetatable and getrawmetatable(game)
    local pristine = mt and rawget(mt, "__namecall")
    local session = {}
    session.vault = carried
    session.unload = function()
        if session.releaseVault then
            pcall(session.releaseVault)
        end
        if session.releaseEmotes then
            pcall(session.releaseEmotes)
        end
        if session.ui and session.ui.Unload then
            pcall(function()
                session.ui:Unload()
            end)
        end
        for _, link in ipairs(session.links or {}) do
            pcall(function()
                link:Disconnect()
            end)
        end
        pcall(function()
            local tagged = {}
            for _, name in ipairs(session.tags or {}) do
                tagged[name] = true
            end
            if not next(tagged) then return end
            local holders = {}
            if type(gethui) == "function" then
                local reached, container = pcall(gethui)
                if reached and container then table.insert(holders, container) end
            end
            table.insert(holders, game:GetService("CoreGui"))
            if workspace.CurrentCamera then
                table.insert(holders, workspace.CurrentCamera)
            end
            local players = game:GetService("Players")
            if players.LocalPlayer then
                local pg = players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
                if pg then table.insert(holders, pg) end
            end
            for _, holder in ipairs(holders) do
                for _, child in ipairs(holder:GetChildren()) do
                    if tagged[child.Name] then
                        child:Destroy()
                    end
                end
            end
            for _, model in ipairs(workspace:GetChildren()) do
                if model:IsA("Model") and model.Name:match("^CLIENT_BALL_%d+$") then
                    for _, child in ipairs(model:GetChildren()) do
                        if tagged[child.Name] then
                            child:Destroy()
                        end
                    end
                end
            end
            for _, other in ipairs(players:GetPlayers()) do
                if other.Character then
                    for _, child in ipairs(other.Character:GetChildren()) do
                        if tagged[child.Name] then
                            child:Destroy()
                        end
                    end
                end
            end
        end)
        if mt and pristine then
            pcall(setreadonly, mt, false)
            mt.__namecall = pristine
            pcall(setreadonly, mt, true)
        end
    end
    session.links = {}
    session.tags = {}
    genv.SAGEBAIT_SESSION = session
end

local Library = (function()
    local Players = game:GetService("Players")
    local UserInputService = game:GetService("UserInputService")
    local TweenService = game:GetService("TweenService")
    local GuiService = game:GetService("GuiService")
    local HttpService = game:GetService("HttpService")
    local LocalPlayer = Players.LocalPlayer

    -- fontes: usa a primeira que existir, então um nome inválido nunca derruba o script
    local function pickFont(...)
        for _, name in ipairs({ ... }) do
            local ok, font = pcall(function()
                return Enum.Font[name]
            end)
            if ok and font then
                return font
            end
        end
        return Enum.Font.Gotham
    end
    local FONT_BODY = pickFont("Montserrat", "Ubuntu", "Gotham")
    local FONT_HEAD = pickFont("GothamBold", "Gotham")

    -- tema único: preto, com branco para o que está ativo. Troque Accent para mudar a identidade inteira.
    local Theme = {
        Accent = Color3.fromRGB(196, 200, 212),
        AccentHi = Color3.fromRGB(232, 235, 242),
        AccentDim = Color3.fromRGB(44, 46, 56),
        Shell = Color3.fromRGB(19, 19, 23),
        ShellTop = Color3.fromRGB(24, 24, 29),
        Panel = Color3.fromRGB(26, 26, 31),
        Raised = Color3.fromRGB(34, 35, 42),
        Sunken = Color3.fromRGB(14, 14, 17),
        Line = Color3.fromRGB(58, 60, 70),
        LineSoft = Color3.fromRGB(38, 40, 48),
        Text = Color3.fromRGB(230, 232, 238),
        SubText = Color3.fromRGB(146, 150, 162),
        Faint = Color3.fromRGB(96, 100, 112),
    }

    local PILL = UDim.new(1, 0)
    local WIN_W, WIN_H = 660, 430

    local Lib = {
        Options = {},
        Toggles = {},
        Theme = Theme,
        CornerRadius = 10,
        ForceCheckbox = false,
        ShowToggleFrameInKeybinds = true,
        NotifySide = "Right",
        Unloaded = false,
        ToggleKeybind = nil,
        DefaultToggleKey = "RightShift",
        DPI = 0.75,
    }

    local conns = {}
    local panels = {}
    local pickers = {}
    local pages = {}
    local configFolder = "SAGEBAIT"

    local Root, Shell, Scale, TabRail, PageHolder, ActiveTab
    local TipCard, TipText, NotifyHolder, KeybindFrame, KeybindList

    -- ===== helpers =====

    local function new(class, props, parent)
        local inst = Instance.new(class)
        for key, value in pairs(props or {}) do
            inst[key] = value
        end
        if parent then
            inst.Parent = parent
        end
        return inst
    end

    local function round(inst, radius, tracked)
        local corner = new("UICorner", { CornerRadius = radius or UDim.new(0, Lib.CornerRadius) }, inst)
        if tracked then
            table.insert(panels, corner)
        end
        return corner
    end

    local function stroke(inst, color, thickness, transparency)
        return new("UIStroke", {
            ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
            LineJoinMode = Enum.LineJoinMode.Round,
            Color = color or Theme.Line,
            Thickness = thickness or 1,
            Transparency = transparency or 0,
        }, inst)
    end

    local function pad(inst, left, right, top, bottom)
        return new("UIPadding", {
            PaddingLeft = UDim.new(0, left or 0),
            PaddingRight = UDim.new(0, right or 0),
            PaddingTop = UDim.new(0, top or 0),
            PaddingBottom = UDim.new(0, bottom or 0),
        }, inst)
    end

    local function stack(inst, gap, dir)
        return new("UIListLayout", {
            FillDirection = dir or Enum.FillDirection.Vertical,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Padding = UDim.new(0, gap or 0),
        }, inst)
    end

    local function tw(inst, props, time, style, direction)
        local anim = TweenService:Create(
            inst,
            TweenInfo.new(time or 0.28, style or Enum.EasingStyle.Quint, direction or Enum.EasingDirection.Out),
            props
        )
        anim:Play()
        return anim
    end

    local function glide(inst, props, time)
        return tw(inst, props, time or 0.2)
    end

    local function springy(inst, props, time)
        return tw(inst, props, time or 0.38, Enum.EasingStyle.Quint)
    end

    -- movimento: presets nomeados (tempos do painel de referencia); um tween por propriedade,
    -- o novo cancela o antigo. Motion.reduced encurta tudo (opcao no menu UI Settings)
    local Motion = { reduced = false }
    Lib.Motion = Motion
    local OUROBOROS_ASSET = nil -- rbxassetid de uma imagem para o botao; nil = desenho procedural
    local MOTION = {
        micro = { 0.12, Enum.EasingStyle.Quart, Enum.EasingDirection.Out },
        hover = { 0.18, Enum.EasingStyle.Quart, Enum.EasingDirection.Out },
        base = { 0.28, Enum.EasingStyle.Quint, Enum.EasingDirection.Out },
        enter = { 0.46, Enum.EasingStyle.Quint, Enum.EasingDirection.Out },
        swift = { 0.26, Enum.EasingStyle.Exponential, Enum.EasingDirection.Out },
        pop = { 0.36, Enum.EasingStyle.Back, Enum.EasingDirection.Out },
        soft = { 0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut },
    }
    local runningTweens = setmetatable({}, { __mode = "k" })

    local function cancelProp(inst, prop)
        local byProp = runningTweens[inst]
        local old = byProp and byProp[prop]
        if old then
            pcall(function()
                old:Cancel()
            end)
            byProp[prop] = nil
        end
    end

    function Motion.to(inst, props, preset, duration)
        if not inst then
            return nil
        end
        local spec = MOTION[preset or "base"] or MOTION.base
        local time = duration or spec[1]
        if Motion.reduced then
            time = math.min(time, 0.08)
        end
        local byProp = runningTweens[inst]
        if not byProp then
            byProp = {}
            runningTweens[inst] = byProp
        end
        for prop in pairs(props) do
            cancelProp(inst, prop)
        end
        local anim = TweenService:Create(inst, TweenInfo.new(time, spec[2], spec[3]), props)
        for prop in pairs(props) do
            byProp[prop] = anim
        end
        anim:Play()
        return anim
    end

    function Motion.set(inst, props)
        if not inst then
            return
        end
        for prop, value in pairs(props) do
            cancelProp(inst, prop)
            inst[prop] = value
        end
    end

    -- simbolos das abas: desenhados com frames (linhas e pontos) numa grade 24x24
    local Glyph = { parts = setmetatable({}, { __mode = "k" }) }

    local function ring(cx, cy, r, n)
        local pts = {}
        for i = 0, n do
            local a = (i / n) * math.pi * 2
            pts[#pts + 1] = { cx + r * math.cos(a), cy + r * math.sin(a) }
        end
        return pts
    end

    local function arc(cx, cy, r, a0, a1, n)
        local pts = {}
        for i = 0, n do
            local a = a0 + (a1 - a0) * (i / n)
            pts[#pts + 1] = { cx + r * math.cos(a), cy + r * math.sin(a) }
        end
        return pts
    end

    local function poly(...)
        local flat, pts = { ... }, {}
        for i = 1, #flat, 2 do
            pts[#pts + 1] = { flat[i], flat[i + 1] }
        end
        return pts
    end

    local GLYPHS = {
        crosshair = function()
            return { ring(12, 12, 7, 28), poly(12, 2, 12, 6), poly(12, 18, 12, 22), poly(2, 12, 6, 12), poly(18, 12, 22, 12) }, { { 12, 12, 1.6 } }
        end,
        user = function()
            return { ring(12, 8, 4, 20), arc(12, 21, 8, math.pi, math.pi * 2, 16) }, {}
        end,
        eye = function()
            return { ring(12, 12, 10, 28) }, { { 12, 12, 2.6 } }
        end,
        gem = function()
            return { poly(12, 2, 21, 9, 12, 22, 3, 9, 12, 2), poly(3, 9, 21, 9) }, {}
        end,
        ["refresh-cw"] = function()
            return { arc(12, 12, 8, -math.pi * 0.9, math.pi * 0.5, 16), poly(12, 20, 15, 17), poly(12, 20, 8.5, 18.5) }, {}
        end,
        zap = function()
            return { poly(13, 2, 5, 14, 11, 14, 9, 22, 19, 9, 13, 9, 13, 2) }, {}
        end,
        box = function()
            return { poly(3, 8, 21, 8, 21, 21, 3, 21, 3, 8), poly(2, 4, 22, 4), poly(10, 12, 14, 12) }, {}
        end,
        ["gamepad-2"] = function()
            return { poly(6, 7, 18, 7, 22, 12, 19, 18, 15, 15, 9, 15, 5, 18, 2, 12, 6, 7), poly(7, 10, 7, 14), poly(5, 12, 9, 12) }, { { 16, 11, 1.1 }, { 18.5, 13.5, 1.1 } }
        end,
        sliders = function()
            return { poly(3, 7, 21, 7), poly(3, 12, 21, 12), poly(3, 17, 21, 17) }, { { 8, 7, 2.2 }, { 16, 12, 2.2 }, { 11, 17, 2.2 } }
        end,
        settings = function()
            local s = { ring(12, 12, 7, 28), ring(12, 12, 3, 12) }
            for i = 0, 7 do
                local a = (i / 8) * math.pi * 2
                s[#s + 1] = poly(12 + 7 * math.cos(a), 12 + 7 * math.sin(a), 12 + 10 * math.cos(a), 12 + 10 * math.sin(a))
            end
            return s, {}
        end,
    }

    function Glyph.build(parent, name, color, size, zindex)
        local make = GLYPHS[name] or GLYPHS.crosshair
        local strokes, dots = make()
        local box = new("Frame", {
            Name = "Glyph",
            Size = UDim2.fromOffset(size, size),
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = zindex or 2,
        }, parent)
        local k = size / 24
        local thick = math.max(1, 1.6 * k)
        local parts = {}
        local function part(cx, cy, w, h, rot)
            local f = new("Frame", {
                AnchorPoint = Vector2.new(0.5, 0.5),
                Position = UDim2.fromOffset(cx * k, cy * k),
                Size = UDim2.fromOffset(w, h),
                Rotation = rot or 0,
                BackgroundColor3 = color,
                BorderSizePixel = 0,
                ZIndex = box.ZIndex,
            }, box)
            new("UICorner", { CornerRadius = UDim.new(1, 0) }, f)
            parts[#parts + 1] = f
        end
        for _, line in ipairs(strokes) do
            for i = 1, #line - 1 do
                local x1, y1 = line[i][1], line[i][2]
                local x2, y2 = line[i + 1][1], line[i + 1][2]
                local dx, dy = (x2 - x1) * k, (y2 - y1) * k
                local len = math.sqrt(dx * dx + dy * dy)
                part((x1 + x2) / 2, (y1 + y2) / 2, len + thick, thick, math.deg(math.atan2(dy, dx)))
            end
        end
        for _, d in ipairs(dots) do
            local r = d[3] * 2 * k
            part(d[1], d[2], r, r, 0)
        end
        Glyph.parts[box] = parts
        return box
    end

    function Glyph.paint(box, color, preset)
        local parts = box and Glyph.parts[box]
        if not parts then
            return
        end
        for _, f in ipairs(parts) do
            if preset then
                Motion.to(f, { BackgroundColor3 = color }, preset)
            else
                f.BackgroundColor3 = color
            end
        end
    end

    local function bind(signal, fn)
        local link = signal:Connect(fn)
        table.insert(conns, link)
        return link
    end

    local function tag()
        return string.char(math.random(97, 122), math.random(97, 122), math.random(97, 122), math.random(97, 122))
            .. tostring(math.random(100000, 999999))
    end

    local function dragify(handle, target)
        local holding, origin, base = false, nil, nil
        bind(handle.InputBegan, function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                holding = true
                origin = input.Position
                base = target.Position
            end
        end)
        bind(handle.InputEnded, function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                holding = false
            end
        end)
        bind(UserInputService.InputChanged, function(input)
            if not holding then
                return
            end
            if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
                local shift = input.Position - origin
                target.Position = UDim2.new(base.X.Scale, base.X.Offset + shift.X, base.Y.Scale, base.Y.Offset + shift.Y)
            end
        end)
    end

    local function pointer()
        return UserInputService:GetMouseLocation() + Vector2.new(0, GuiService:GetGuiInset().Y)
    end

    -- ===== raiz e elementos globais =====

    Root = new("ScreenGui", {
        Name = tag(),
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        AutoLocalize = false,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 9999,
    })

    do
        local placed = false
        if type(hidegui) == "function" then
            placed = pcall(hidegui, Root)
        end
        if not placed or not Root.Parent then
            Root.Parent = LocalPlayer:WaitForChild("PlayerGui")
        end
        pcall(function()
            UserInputService.MouseIconEnabled = true
        end)
    end

    TipCard = new("Frame", {
        BackgroundColor3 = Theme.Raised,
        BorderSizePixel = 0,
        AutomaticSize = Enum.AutomaticSize.XY,
        Size = UDim2.fromOffset(0, 0),
        Visible = false,
        ZIndex = 190,
    }, Root)
    round(TipCard, UDim.new(0, 8))
    stroke(TipCard, Theme.Line, 1)
    pad(TipCard, 10, 10, 6, 6)

    TipText = new("TextLabel", {
        BackgroundTransparency = 1,
        AutomaticSize = Enum.AutomaticSize.XY,
        Font = FONT_BODY,
        TextSize = 12,
        TextColor3 = Theme.Text,
        TextXAlignment = Enum.TextXAlignment.Left,
        Text = "",
        ZIndex = 191,
    }, TipCard)

    NotifyHolder = new("Frame", {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -18, 0, 18),
        Size = UDim2.fromOffset(290, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        ZIndex = 180,
    }, Root)
    stack(NotifyHolder, 8)

    KeybindFrame = new("Frame", {
        Position = UDim2.fromOffset(24, 120),
        Size = UDim2.fromOffset(180, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = Theme.Panel,
        BorderSizePixel = 0,
        Visible = false,
        ZIndex = 60,
    }, Root)
    round(KeybindFrame, UDim.new(0, 12), true)
    stroke(KeybindFrame, Theme.Line, 1)
    pad(KeybindFrame, 12, 12, 10, 12)
    stack(KeybindFrame, 8)

    new("TextLabel", {
        Size = UDim2.new(1, 0, 0, 16),
        BackgroundTransparency = 1,
        Font = FONT_HEAD,
        TextSize = 11,
        TextColor3 = Theme.Text,
        TextXAlignment = Enum.TextXAlignment.Left,
        Text = "KEYBINDS",
        LayoutOrder = 0,
        ZIndex = 61,
    }, KeybindFrame)

    KeybindList = new("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = 1,
        ZIndex = 61,
    }, KeybindFrame)
    stack(KeybindList, 5)

    dragify(KeybindFrame, KeybindFrame)

    Lib.KeybindFrame = KeybindFrame
    Lib.Root = Root

    local function attachTip(frame, text)
        if not text or text == "" then
            return
        end
        bind(frame.MouseEnter, function()
            TipText.Text = text
            local at = pointer()
            TipCard.Position = UDim2.fromOffset(at.X + 16, at.Y + 18)
            TipCard.Visible = true
        end)
        bind(frame.MouseMoved, function()
            if TipCard.Visible then
                local at = pointer()
                TipCard.Position = UDim2.fromOffset(at.X + 16, at.Y + 18)
            end
        end)
        bind(frame.MouseLeave, function()
            TipCard.Visible = false
        end)
    end

    function Lib:SetNotifySide(side)
        Lib.NotifySide = side
        if side == "Left" then
            NotifyHolder.AnchorPoint = Vector2.new(0, 0)
            NotifyHolder.Position = UDim2.new(0, 18, 0, 18)
        else
            NotifyHolder.AnchorPoint = Vector2.new(1, 0)
            NotifyHolder.Position = UDim2.new(1, -18, 0, 18)
        end
    end

    -- ===== notificações: entrada com scale, barra de progresso, saída suave =====

    function Lib:Notify(payload, seconds)
        local title, text = "", ""
        if type(payload) == "table" then
            title = payload.Title or title
            text = payload.Description or payload.Text or ""
            seconds = seconds or payload.Time
        else
            text = tostring(payload)
        end
        seconds = seconds or 4

        local card = new("Frame", {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundColor3 = Theme.Panel,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ZIndex = 181,
        }, NotifyHolder)
        round(card, UDim.new(0, 10))
        local edge = stroke(card, Theme.Accent, 1, 1)
        pad(card, 14, 14, 11, 11)
        stack(card, 5)
        local cardScale = new("UIScale", { Scale = 0.92 }, card)

        local head = new("TextLabel", {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            Font = FONT_HEAD,
            TextSize = 11,
            TextColor3 = Theme.AccentHi,
            TextTransparency = 1,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextWrapped = true,
            Text = string.upper(tostring(title)),
            LayoutOrder = 1,
            ZIndex = 182,
        }, card)

        local body = new("TextLabel", {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            Font = FONT_BODY,
            TextSize = 12,
            TextColor3 = Theme.Text,
            TextTransparency = 1,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextWrapped = true,
            Text = text,
            LayoutOrder = 2,
            ZIndex = 182,
        }, card)

        local track = new("Frame", {
            Size = UDim2.new(1, 0, 0, 2),
            BackgroundColor3 = Theme.Raised,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            LayoutOrder = 3,
            ZIndex = 182,
        }, card)
        round(track, PILL)
        local fill = new("Frame", {
            Size = UDim2.new(1, 0, 1, 0),
            BackgroundColor3 = Theme.Accent,
            BorderSizePixel = 0,
            ZIndex = 183,
        }, track)
        round(fill, PILL)

        glide(card, { BackgroundTransparency = 0 }, 0.25)
        glide(edge, { Transparency = 0.35 }, 0.25)
        glide(head, { TextTransparency = 0 }, 0.25)
        glide(body, { TextTransparency = 0 }, 0.25)
        glide(track, { BackgroundTransparency = 0 }, 0.25)
        springy(cardScale, { Scale = 1 }, 0.4)
        tw(fill, { Size = UDim2.new(0, 0, 1, 0) }, seconds, Enum.EasingStyle.Linear)

        task.delay(seconds, function()
            if not card.Parent then
                return
            end
            glide(card, { BackgroundTransparency = 1 }, 0.2)
            glide(edge, { Transparency = 1 }, 0.2)
            glide(head, { TextTransparency = 1 }, 0.2)
            glide(body, { TextTransparency = 1 }, 0.2)
            glide(track, { BackgroundTransparency = 1 }, 0.2)
            glide(fill, { BackgroundTransparency = 1 }, 0.2)
            glide(cardScale, { Scale = 0.92 }, 0.2)
            task.wait(0.22)
            card:Destroy()
        end)
    end

    -- ===== lista de keybinds =====

    local function refreshKeybindList()
        for _, child in ipairs(KeybindList:GetChildren()) do
            if child:IsA("Frame") then
                child:Destroy()
            end
        end
        local order = 0
        for _, picker in ipairs(pickers) do
            if not picker.NoUI and picker.Value and picker.Value ~= "" then
                order = order + 1
                local row = new("Frame", {
                    Size = UDim2.new(1, 0, 0, 18),
                    BackgroundTransparency = 1,
                    LayoutOrder = order,
                    ZIndex = 62,
                }, KeybindList)
                new("TextLabel", {
                    Size = UDim2.new(1, -60, 1, 0),
                    BackgroundTransparency = 1,
                    Font = FONT_BODY,
                    TextSize = 11,
                    TextColor3 = Theme.SubText,
                    TextXAlignment = Enum.TextXAlignment.Left,
                    TextTruncate = Enum.TextTruncate.AtEnd,
                    Text = picker.Label,
                    ZIndex = 62,
                }, row)
                local chip = new("Frame", {
                    AnchorPoint = Vector2.new(1, 0.5),
                    Position = UDim2.new(1, 0, 0.5, 0),
                    Size = UDim2.fromOffset(52, 16),
                    BackgroundColor3 = Theme.Sunken,
                    BorderSizePixel = 0,
                    ZIndex = 62,
                }, row)
                round(chip, PILL)
                stroke(chip, Theme.Line, 1)
                new("TextLabel", {
                    Size = UDim2.fromScale(1, 1),
                    BackgroundTransparency = 1,
                    Font = FONT_HEAD,
                    TextSize = 10,
                    TextColor3 = Theme.AccentHi,
                    TextTruncate = Enum.TextTruncate.AtEnd,
                    Text = picker.Value,
                    ZIndex = 63,
                }, chip)
            end
        end
    end

    -- ===== grupos: toggles, sliders, dropdowns, inputs, botões, labels =====

    local function makeGroup(holder)
        local Group = { Holder = holder, Order = 0 }

        local function slot(height, auto)
            Group.Order = Group.Order + 1
            local frame = new("Frame", {
                Size = UDim2.new(1, 0, 0, height or 0),
                BackgroundTransparency = 1,
                LayoutOrder = Group.Order,
            }, holder)
            if auto then
                frame.AutomaticSize = Enum.AutomaticSize.Y
            end
            return frame
        end

        local function caption(parent, text)
            return new("TextLabel", {
                Size = UDim2.new(1, 0, 0, 14),
                BackgroundTransparency = 1,
                Font = FONT_BODY,
                TextSize = 12,
                TextColor3 = Theme.SubText,
                TextXAlignment = Enum.TextXAlignment.Left,
                TextTruncate = Enum.TextTruncate.AtEnd,
                Text = text,
                LayoutOrder = 0,
            }, parent)
        end

        function Group:AddToggle(index, opts)
            opts = opts or {}
            local row = slot(28)

            local label = new("TextLabel", {
                Size = UDim2.new(1, -56, 1, 0),
                BackgroundTransparency = 1,
                Font = FONT_BODY,
                TextSize = 13,
                TextColor3 = Theme.SubText,
                TextXAlignment = Enum.TextXAlignment.Left,
                TextTruncate = Enum.TextTruncate.AtEnd,
                Text = opts.Text or index,
            }, row)

            local track = new("Frame", {
                AnchorPoint = Vector2.new(1, 0.5),
                Position = UDim2.new(1, 0, 0.5, 0),
                Size = UDim2.fromOffset(40, 22),
                BackgroundColor3 = Theme.Sunken,
                BorderSizePixel = 0,
            }, row)
            round(track, PILL)
            local edge = stroke(track, Theme.Line, 1)
            local glow = stroke(track, Theme.Accent, 2, 1)

            local knob = new("Frame", {
                AnchorPoint = Vector2.new(0, 0.5),
                Position = UDim2.new(0, 3, 0.5, 0),
                Size = UDim2.fromOffset(16, 16),
                BackgroundColor3 = Theme.Faint,
                BorderSizePixel = 0,
                ZIndex = 2,
            }, track)
            round(knob, PILL)

            local hit = new("TextButton", {
                Size = UDim2.fromScale(1, 1),
                BackgroundTransparency = 1,
                Text = "",
                AutoButtonColor = false,
                ZIndex = 3,
            }, row)
            attachTip(hit, opts.Tooltip)

            local Toggle = { Value = false, Type = "Toggle", Index = index, Callbacks = {} }

            -- instant=true só na criação; nas trocas o knob usa overshoot (Back)
            local function paint(instant)
                local on = Toggle.Value
                local knobPos = UDim2.new(0, on and 21 or 3, 0.5, 0)
                local knobColor = on and Theme.Shell or Color3.fromRGB(165, 165, 165)
                local trackColor = on and Theme.Accent or Color3.fromRGB(62, 62, 62)
                local edgeColor = on and Theme.Accent or Color3.fromRGB(62, 62, 62)
                local glowAlpha = on and 0.6 or 1
                local labelColor = on and Theme.Text or Theme.SubText
                if instant then
                    knob.Position = knobPos
                    knob.BackgroundColor3 = knobColor
                    track.BackgroundColor3 = trackColor
                    edge.Color = edgeColor
                    glow.Transparency = glowAlpha
                    label.TextColor3 = labelColor
                else
                    springy(knob, { Position = knobPos, BackgroundColor3 = knobColor }, 0.36)
                    glide(track, { BackgroundColor3 = trackColor }, 0.25)
                    glide(edge, { Color = edgeColor }, 0.25)
                    glide(glow, { Transparency = glowAlpha }, 0.3)
                    glide(label, { TextColor3 = labelColor }, 0.25)
                end
            end

            function Toggle:SetValue(value, silent)
                Toggle.Value = value and true or false
                paint(false)
                if silent then
                    return
                end
                if opts.Callback then
                    task.spawn(opts.Callback, Toggle.Value)
                end
                for _, fn in ipairs(Toggle.Callbacks) do
                    task.spawn(fn, Toggle.Value)
                end
            end

            function Toggle:OnChanged(fn)
                table.insert(Toggle.Callbacks, fn)
                task.spawn(fn, Toggle.Value)
                return Toggle
            end

            bind(hit.MouseButton1Click, function()
                -- squash curto no knob: dá peso ao clique antes do overshoot
                glide(knob, { Size = UDim2.fromOffset(19, 15) }, 0.08)
                task.delay(0.08, function()
                    springy(knob, { Size = UDim2.fromOffset(16, 16) }, 0.3)
                end)
                Toggle:SetValue(not Toggle.Value)
            end)

            Toggle.Value = opts.Default and true or false
            paint(true)
            if Toggle.Value and opts.Callback then
                task.spawn(opts.Callback, true)
            end

            Lib.Toggles[index] = Toggle
            return Toggle
        end

        function Group:AddSlider(index, opts)
            opts = opts or {}
            local wrap = slot(36)
            attachTip(wrap, opts.Tooltip)

            new("TextLabel", {
                Size = UDim2.new(1, -80, 0, 16),
                BackgroundTransparency = 1,
                Font = FONT_BODY,
                TextSize = 13,
                TextColor3 = Theme.SubText,
                TextXAlignment = Enum.TextXAlignment.Left,
                TextTruncate = Enum.TextTruncate.AtEnd,
                Text = opts.Text or index,
            }, wrap)

            local readout = new("TextLabel", {
                AnchorPoint = Vector2.new(1, 0),
                Position = UDim2.new(1, 0, 0, 0),
                Size = UDim2.fromOffset(80, 16),
                BackgroundTransparency = 1,
                Font = FONT_HEAD,
                TextSize = 12,
                TextColor3 = Theme.AccentHi,
                TextXAlignment = Enum.TextXAlignment.Right,
                Text = "0",
            }, wrap)

            local track = new("Frame", {
                Position = UDim2.new(0, 0, 0, 24),
                Size = UDim2.new(1, 0, 0, 4),
                BackgroundColor3 = Theme.Sunken,
                BorderSizePixel = 0,
            }, wrap)
            round(track, PILL)

            local fill = new("Frame", {
                Size = UDim2.new(0, 0, 1, 0),
                BackgroundColor3 = Theme.Accent,
                BorderSizePixel = 0,
            }, track)
            round(fill, PILL)

            local knob = new("Frame", {
                AnchorPoint = Vector2.new(0.5, 0.5),
                Position = UDim2.new(0, 0, 0.5, 0),
                Size = UDim2.fromOffset(12, 12),
                BackgroundColor3 = Theme.Text,
                BorderSizePixel = 0,
                ZIndex = 3,
            }, track)
            round(knob, PILL)

            -- área de clique maior que a barra de 4px
            local hitbox = new("TextButton", {
                AnchorPoint = Vector2.new(0, 0.5),
                Position = UDim2.new(0, 0, 0.5, 0),
                Size = UDim2.new(1, 0, 0, 18),
                BackgroundTransparency = 1,
                Text = "",
                AutoButtonColor = false,
                ZIndex = 4,
            }, track)

            local minimum = opts.Min or 0
            local maximum = opts.Max or 100
            local digits = opts.Rounding or 0
            local step = 10 ^ digits

            local Slider = { Value = opts.Default or minimum, Type = "Slider", Index = index, Min = minimum, Max = maximum, Callbacks = {} }

            local function paint()
                local span = maximum - minimum
                local ratio = span > 0 and math.clamp((Slider.Value - minimum) / span, 0, 1) or 0
                fill.Size = UDim2.new(ratio, 0, 1, 0)
                knob.Position = UDim2.new(ratio, 0, 0.5, 0)
                readout.Text = tostring(Slider.Value) .. (opts.Suffix or "")
            end

            function Slider:SetValue(value, silent)
                value = tonumber(value) or minimum
                value = math.clamp(value, minimum, maximum)
                value = math.floor(value * step + 0.5) / step
                Slider.Value = value
                paint()
                if silent then
                    return
                end
                if opts.Callback then
                    task.spawn(opts.Callback, value)
                end
                for _, fn in ipairs(Slider.Callbacks) do
                    task.spawn(fn, value)
                end
            end

            function Slider:OnChanged(fn)
                table.insert(Slider.Callbacks, fn)
                task.spawn(fn, Slider.Value)
                return Slider
            end

            local sliding = false

            local function seek(x)
                local width = track.AbsoluteSize.X
                if width <= 0 then
                    return
                end
                local ratio = math.clamp((x - track.AbsolutePosition.X) / width, 0, 1)
                Slider:SetValue(minimum + (maximum - minimum) * ratio)
            end

            bind(hitbox.InputBegan, function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                    sliding = true
                    glide(knob, { Size = UDim2.fromOffset(15, 15) }, 0.12)
                    seek(input.Position.X)
                end
            end)
            bind(UserInputService.InputEnded, function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                    if sliding then
                        sliding = false
                        springy(knob, { Size = UDim2.fromOffset(12, 12) }, 0.3)
                    end
                end
            end)
            bind(UserInputService.InputChanged, function(input)
                if sliding and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
                    seek(input.Position.X)
                end
            end)

            Slider:SetValue(opts.Default or minimum, true)
            if opts.Default ~= nil and opts.Callback then
                task.spawn(opts.Callback, Slider.Value)
            end

            Lib.Options[index] = Slider
            return Slider
        end

        function Group:AddDropdown(index, opts)
            opts = opts or {}
            local wrap = slot(0, true)
            stack(wrap, 6)
            attachTip(wrap, opts.Tooltip)

            caption(wrap, opts.Text or index)

            local button = new("TextButton", {
                Size = UDim2.new(1, 0, 0, 28),
                BackgroundColor3 = Theme.Sunken,
                BorderSizePixel = 0,
                Text = "",
                AutoButtonColor = false,
                LayoutOrder = 1,
            }, wrap)
            round(button, UDim.new(0, 8))
            local edge = stroke(button, Theme.Line, 1)

            local value = new("TextLabel", {
                Position = UDim2.fromOffset(12, 0),
                Size = UDim2.new(1, -40, 1, 0),
                BackgroundTransparency = 1,
                Font = FONT_BODY,
                TextSize = 13,
                TextColor3 = Theme.Text,
                TextXAlignment = Enum.TextXAlignment.Left,
                TextTruncate = Enum.TextTruncate.AtEnd,
                Text = "None",
            }, button)

            local arrow = new("TextLabel", {
                AnchorPoint = Vector2.new(1, 0.5),
                Position = UDim2.new(1, -12, 0.5, 0),
                Size = UDim2.fromOffset(12, 12),
                BackgroundTransparency = 1,
                Font = FONT_HEAD,
                TextSize = 12,
                TextColor3 = Theme.SubText,
                Text = ">",
            }, button)

            local panel = new("Frame", {
                Size = UDim2.new(1, 0, 0, 0),
                BackgroundColor3 = Theme.Sunken,
                BorderSizePixel = 0,
                ClipsDescendants = true,
                Visible = false,
                LayoutOrder = 2,
            }, wrap)
            round(panel, UDim.new(0, 8))
            stroke(panel, Theme.Line, 1)

            local list = new("ScrollingFrame", {
                Size = UDim2.fromScale(1, 1),
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                CanvasSize = UDim2.new(),
                AutomaticCanvasSize = Enum.AutomaticSize.Y,
                ScrollBarThickness = 2,
                ScrollBarImageColor3 = Theme.Line,
                ScrollingDirection = Enum.ScrollingDirection.Y,
            }, panel)
            stack(list, 2)
            pad(list, 4, 4, 4, 4)

            local Dropdown = { Value = nil, Values = {}, Open = false, Type = "Dropdown", Index = index, Callbacks = {} }
            local rows = {}

            local function paintValue()
                value.Text = Dropdown.Value ~= nil and tostring(Dropdown.Value) or "None"
                for key, row in pairs(rows) do
                    glide(row.Label, { TextColor3 = key == Dropdown.Value and Theme.AccentHi or Theme.SubText }, 0.2)
                end
            end

            local function collapse()
                Dropdown.Open = false
                glide(arrow, { Rotation = 0 }, 0.2)
                glide(edge, { Color = Theme.Line }, 0.2)
                glide(panel, { Size = UDim2.new(1, 0, 0, 0) }, 0.2)
                task.delay(0.21, function()
                    if not Dropdown.Open then
                        panel.Visible = false
                    end
                end)
            end

            function Dropdown:SetValues(values)
                Dropdown.Values = values or {}
                for _, child in ipairs(list:GetChildren()) do
                    if child:IsA("TextButton") then
                        child:Destroy()
                    end
                end
                rows = {}
                for order, item in ipairs(Dropdown.Values) do
                    local entry = new("TextButton", {
                        Size = UDim2.new(1, 0, 0, 26),
                        BackgroundColor3 = Theme.Raised,
                        BackgroundTransparency = 1,
                        BorderSizePixel = 0,
                        Text = "",
                        AutoButtonColor = false,
                        LayoutOrder = order,
                    }, list)
                    round(entry, UDim.new(0, 6))
                    local entryLabel = new("TextLabel", {
                        Size = UDim2.new(1, -20, 1, 0),
                        Position = UDim2.fromOffset(10, 0),
                        BackgroundTransparency = 1,
                        Font = FONT_BODY,
                        TextSize = 12,
                        TextColor3 = Theme.SubText,
                        TextXAlignment = Enum.TextXAlignment.Left,
                        TextTruncate = Enum.TextTruncate.AtEnd,
                        Text = tostring(item),
                    }, entry)
                    rows[item] = { Frame = entry, Label = entryLabel }
                    bind(entry.MouseEnter, function()
                        glide(entry, { BackgroundTransparency = 0.45 }, 0.15)
                    end)
                    bind(entry.MouseLeave, function()
                        glide(entry, { BackgroundTransparency = 1 }, 0.15)
                    end)
                    bind(entry.MouseButton1Click, function()
                        Dropdown:SetValue(item)
                        collapse()
                    end)
                end
                paintValue()
            end

            function Dropdown:SetValue(item, silent)
                Dropdown.Value = item
                paintValue()
                if silent then
                    return
                end
                if opts.Callback then
                    task.spawn(opts.Callback, item)
                end
                for _, fn in ipairs(Dropdown.Callbacks) do
                    task.spawn(fn, item)
                end
            end

            function Dropdown:OnChanged(fn)
                table.insert(Dropdown.Callbacks, fn)
                return Dropdown
            end

            bind(button.MouseEnter, function()
                glide(edge, { Color = Theme.Accent }, 0.2)
            end)
            bind(button.MouseLeave, function()
                if not Dropdown.Open then
                    glide(edge, { Color = Theme.Line }, 0.2)
                end
            end)
            bind(button.MouseButton1Click, function()
                if Dropdown.Open then
                    collapse()
                    return
                end
                Dropdown.Open = true
                local height = math.clamp(#Dropdown.Values * 28 + 8, 36, 176)
                panel.Visible = true
                panel.Size = UDim2.new(1, 0, 0, 0)
                glide(panel, { Size = UDim2.new(1, 0, 0, height) }, 0.24)
                glide(arrow, { Rotation = 90 }, 0.2)
                glide(edge, { Color = Theme.Accent }, 0.2)
            end)

            Dropdown:SetValues(opts.Values or {})
            Dropdown:SetValue(opts.Default, true)
            if opts.Default ~= nil and opts.Callback then
                task.spawn(opts.Callback, opts.Default)
            end

            Lib.Options[index] = Dropdown
            return Dropdown
        end

        function Group:AddInput(index, opts)
            opts = opts or {}
            local wrap = slot(0, true)
            stack(wrap, 6)
            attachTip(wrap, opts.Tooltip)

            caption(wrap, opts.Text or index)

            local field = new("TextBox", {
                Size = UDim2.new(1, 0, 0, 28),
                BackgroundColor3 = Theme.Sunken,
                BorderSizePixel = 0,
                Font = FONT_BODY,
                TextSize = 13,
                TextColor3 = Theme.Text,
                PlaceholderColor3 = Theme.Faint,
                PlaceholderText = opts.Placeholder or "",
                TextXAlignment = Enum.TextXAlignment.Left,
                ClearTextOnFocus = false,
                Text = opts.Default or "",
                LayoutOrder = 1,
            }, wrap)
            round(field, UDim.new(0, 8))
            pad(field, 12, 12, 0, 0)
            local edge = stroke(field, Theme.Line, 1)

            local Input = { Value = opts.Default or "", Type = "Input", Index = index, Callbacks = {} }

            local function push(value)
                Input.Value = value
                if opts.Callback then
                    task.spawn(opts.Callback, value)
                end
                for _, fn in ipairs(Input.Callbacks) do
                    task.spawn(fn, value)
                end
            end

            function Input:SetValue(value, silent)
                value = tostring(value or "")
                field.Text = value
                if silent then
                    Input.Value = value
                    return
                end
                push(value)
            end

            function Input:OnChanged(fn)
                table.insert(Input.Callbacks, fn)
                task.spawn(fn, Input.Value)
                return Input
            end

            bind(field.Focused, function()
                glide(edge, { Color = Theme.Accent }, 0.2)
            end)

            bind(field.FocusLost, function()
                glide(edge, { Color = Theme.Line }, 0.2)
                local value = field.Text
                if opts.Numeric and value ~= "" and not tonumber(value) then
                    field.Text = Input.Value
                    return
                end
                push(value)
            end)

            if not opts.Finished then
                bind(field:GetPropertyChangedSignal("Text"), function()
                    if field:IsFocused() then
                        local value = field.Text
                        if opts.Numeric and value ~= "" and not tonumber(value) then
                            return
                        end
                        push(value)
                    end
                end)
            end

            Lib.Options[index] = Input
            return Input
        end

        function Group:AddButton(a, b)
            local text, action
            if type(a) == "table" then
                text = a.Text
                action = a.Func or a.Callback
            else
                text = a
                action = b
            end

            local wrap = slot(30)
            local button = new("TextButton", {
                Size = UDim2.fromScale(1, 1),
                BackgroundColor3 = Theme.Raised,
                BorderSizePixel = 0,
                Font = FONT_HEAD,
                TextSize = 12,
                TextColor3 = Theme.Text,
                Text = text or "Button",
                AutoButtonColor = false,
            }, wrap)
            round(button, UDim.new(0, 8))
            local edge = stroke(button, Theme.Line, 1)

            bind(button.MouseEnter, function()
                glide(button, { BackgroundColor3 = Theme.AccentDim }, 0.2)
                glide(edge, { Color = Theme.Accent }, 0.2)
            end)
            bind(button.MouseLeave, function()
                glide(button, { BackgroundColor3 = Theme.Raised }, 0.2)
                glide(edge, { Color = Theme.Line }, 0.2)
            end)
            bind(button.MouseButton1Down, function()
                glide(button, { BackgroundColor3 = Theme.Accent }, 0.08)
            end)
            bind(button.MouseButton1Up, function()
                glide(button, { BackgroundColor3 = Theme.AccentDim }, 0.18)
            end)
            bind(button.MouseButton1Click, function()
                if action then
                    task.spawn(action)
                end
            end)

            local Button = { Instance = button }
            function Button:SetText(value)
                button.Text = value
            end
            return Button
        end

        function Group:AddDivider()
            local wrap = slot(10)
            local line = new("Frame", {
                AnchorPoint = Vector2.new(0, 0.5),
                Position = UDim2.new(0, 0, 0.5, 0),
                Size = UDim2.new(1, 0, 0, 1),
                BackgroundColor3 = Theme.LineSoft,
                BorderSizePixel = 0,
            }, wrap)
            return { Instance = line }
        end

        function Group:AddLabel(text, wrapped)
            local wrap = slot(0, true)

            local label = new("TextLabel", {
                Size = UDim2.new(1, 0, 0, 0),
                AutomaticSize = Enum.AutomaticSize.Y,
                BackgroundTransparency = 1,
                Font = FONT_BODY,
                TextSize = 12,
                TextColor3 = Theme.SubText,
                TextXAlignment = Enum.TextXAlignment.Left,
                TextWrapped = wrapped and true or false,
                Text = text or "",
            }, wrap)

            local Label = { Instance = label }

            function Label:SetText(value)
                label.Text = value
                return Label
            end

            function Label:AddKeyPicker(index, opts)
                opts = opts or {}
                -- linha fixa de 22px para o chip caber ao lado do texto
                wrap.AutomaticSize = Enum.AutomaticSize.None
                wrap.Size = UDim2.new(1, 0, 0, 22)
                label.AutomaticSize = Enum.AutomaticSize.None
                label.Size = UDim2.new(1, -72, 1, 0)

                local chip = new("TextButton", {
                    AnchorPoint = Vector2.new(1, 0.5),
                    Position = UDim2.new(1, 0, 0.5, 0),
                    Size = UDim2.fromOffset(64, 20),
                    BackgroundColor3 = Theme.Sunken,
                    BorderSizePixel = 0,
                    Font = FONT_HEAD,
                    TextSize = 10,
                    TextColor3 = Theme.AccentHi,
                    TextTruncate = Enum.TextTruncate.AtEnd,
                    Text = "",
                    AutoButtonColor = false,
                }, wrap)
                round(chip, PILL)
                local edge = stroke(chip, Theme.Line, 1)

                local Picker = {
                    Value = opts.Default or "",
                    Mode = opts.Mode or "Toggle",
                    Type = "KeyPicker",
                    Index = index,
                    Label = opts.Text or text or index,
                    NoUI = opts.NoUI and true or false,
                    Active = false,
                    Callbacks = {},
                    Listening = false,
                }

                local function paint()
                    chip.Text = Picker.Listening and "..." or (Picker.Value ~= "" and Picker.Value or "NONE")
                    glide(edge, { Color = Picker.Listening and Theme.Accent or Theme.Line }, 0.2)
                end

                function Picker:SetValue(value, silent)
                    if type(value) == "table" then
                        Picker.Mode = value[2] or Picker.Mode
                        value = value[1]
                    end
                    Picker.Value = tostring(value or "")
                    paint()
                    refreshKeybindList()
                    if not silent then
                        for _, fn in ipairs(Picker.Callbacks) do
                            task.spawn(fn, Picker.Value)
                        end
                    end
                end

                function Picker:OnChanged(fn)
                    table.insert(Picker.Callbacks, fn)
                    return Picker
                end

                function Picker:GetState()
                    return Picker.Active
                end

                bind(chip.MouseButton1Click, function()
                    Picker.Listening = true
                    paint()
                end)

                bind(UserInputService.InputBegan, function(input, processed)
                    if Picker.Listening then
                        if input.UserInputType == Enum.UserInputType.Keyboard then
                            Picker.Listening = false
                            if input.KeyCode == Enum.KeyCode.Backspace then
                                Picker:SetValue("")
                            else
                                Picker:SetValue(input.KeyCode.Name)
                            end
                        end
                        return
                    end
                    if processed or Picker.Value == "" then
                        return
                    end
                    if UserInputService:GetFocusedTextBox() then
                        return
                    end
                    if input.UserInputType ~= Enum.UserInputType.Keyboard then
                        return
                    end
                    if input.KeyCode.Name ~= Picker.Value then
                        return
                    end
                    if Picker.Mode == "Toggle" then
                        Picker.Active = not Picker.Active
                    else
                        Picker.Active = true
                    end
                    if opts.Callback then
                        task.spawn(opts.Callback, Picker.Active)
                    end
                end)

                bind(UserInputService.InputEnded, function(input)
                    if Picker.Mode == "Hold" and input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode.Name == Picker.Value then
                        Picker.Active = false
                        if opts.Callback then
                            task.spawn(opts.Callback, false)
                        end
                    end
                end)

                table.insert(pickers, Picker)
                Picker:SetValue(opts.Default or "", true)
                Lib.Options[index] = Picker
                return Picker
            end

            return Label
        end

        return Group
    end

    -- ===== janela =====

    local function fitScale()
        local view = Root.AbsoluteSize
        if view.X < 1 or view.Y < 1 then
            local camera = workspace.CurrentCamera
            view = camera and camera.ViewportSize or Vector2.new(1280, 720)
        end
        local fit = math.min((view.X * 0.92) / WIN_W, (view.Y * 0.90) / WIN_H)
        return math.clamp(math.min(Lib.DPI or 1, fit), 0.35, 2)
    end

    function Lib:CreateWindow(config)
        config = config or {}

        Shell = new("Frame", {
            Name = tag(),
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.fromOffset(WIN_W, WIN_H),
            BackgroundColor3 = Theme.Shell,
            BorderSizePixel = 0,
            ClipsDescendants = true,
            Visible = false,
        }, Root)
        round(Shell, UDim.new(0, Lib.CornerRadius), true)
        stroke(Shell, Theme.Line, 1)
        new("UIGradient", {
            Rotation = 90,
            Color = ColorSequence.new(Theme.ShellTop, Theme.Shell),
        }, Shell)
        Scale = new("UIScale", { Scale = 1 }, Shell)

        -- faixa de accent no topo: a única "assinatura" visual da janela
        local accentLine = new("Frame", {
            Size = UDim2.new(1, 0, 0, 2),
            BackgroundColor3 = Theme.Accent,
            BorderSizePixel = 0,
            ZIndex = 5,
        }, Shell)
        new("UIGradient", {
            Color = ColorSequence.new(Theme.Accent, Theme.AccentDim),
        }, accentLine)

        -- indicador de aba: uma pilula que desliza entre as abas (coordenadas do Shell, sem escala)
        local tabIndicator = new("Frame", {
            Name = "TabIndicator",
            BackgroundColor3 = Theme.Raised,
            BorderSizePixel = 0,
            Size = UDim2.fromOffset(0, 0),
            Position = UDim2.fromOffset(10, 62),
            ZIndex = 1,
        }, Shell)
        round(tabIndicator, UDim.new(0, 8))
        stroke(tabIndicator, Theme.Line, 1, 0.2)
        new("Frame", {
            AnchorPoint = Vector2.new(0, 0.5),
            Position = UDim2.new(0, 0, 0.5, 0),
            Size = UDim2.fromOffset(2, 14),
            BackgroundColor3 = Theme.Accent,
            BorderSizePixel = 0,
        }, tabIndicator)

        local function moveIndicator(button, instant)
            if not button or not button.Parent or not Shell then
                return
            end
            local factor = (Scale and Scale.Scale) or 1
            if factor <= 0 then
                factor = 1
            end
            local rel = button.AbsolutePosition - Shell.AbsolutePosition
            local props = {
                Position = UDim2.fromOffset(rel.X / factor, rel.Y / factor),
                Size = UDim2.fromOffset(button.AbsoluteSize.X / factor, button.AbsoluteSize.Y / factor),
            }
            if instant then
                Motion.set(tabIndicator, props)
            else
                Motion.to(tabIndicator, props, "swift")
            end
        end

        local scaleTween
        local function refit()
            if not Scale then
                return
            end
            if scaleTween then
                pcall(function()
                    scaleTween:Cancel()
                end)
                scaleTween = nil
            end
            Scale.Scale = fitScale()
            if ActiveTab then
                task.defer(moveIndicator, ActiveTab.Button, true)
            end
        end
        Lib.Refit = refit
        bind(Root:GetPropertyChangedSignal("AbsoluteSize"), refit)

        -- cabeçalho: marca, título, rodapé e botão de minimizar
        local header = new("Frame", {
            Size = UDim2.new(1, 0, 0, 52),
            BackgroundTransparency = 1,
        }, Shell)
        dragify(header, Shell)

        local badge = new("Frame", {
            Position = UDim2.fromOffset(16, 13),
            Size = UDim2.fromOffset(26, 26),
            BackgroundColor3 = Theme.Accent,
            BorderSizePixel = 0,
        }, header)
        round(badge, PILL)
        if config.Icon then
            new("ImageLabel", {
                AnchorPoint = Vector2.new(0.5, 0.5),
                Position = UDim2.fromScale(0.5, 0.5),
                Size = UDim2.fromOffset(16, 16),
                BackgroundTransparency = 1,
                ScaleType = Enum.ScaleType.Fit,
                Image = "rbxassetid://" .. tostring(config.Icon),
                ImageColor3 = Theme.Shell,
            }, badge)
        else
            new("TextLabel", {
                Size = UDim2.fromScale(1, 1),
                BackgroundTransparency = 1,
                Font = FONT_HEAD,
                TextSize = 13,
                TextColor3 = Theme.Shell,
                Text = string.sub(config.Title or "M", 1, 1),
            }, badge)
        end

        new("TextLabel", {
            Position = UDim2.fromOffset(50, 10),
            Size = UDim2.fromOffset(340, 18),
            BackgroundTransparency = 1,
            Font = FONT_HEAD,
            TextSize = 14,
            TextColor3 = Theme.Text,
            TextXAlignment = Enum.TextXAlignment.Left,
            Text = config.Title or "Menu",
        }, header)

        new("TextLabel", {
            Position = UDim2.fromOffset(50, 28),
            Size = UDim2.fromOffset(360, 14),
            BackgroundTransparency = 1,
            Font = FONT_BODY,
            TextSize = 11,
            TextColor3 = Theme.Faint,
            TextXAlignment = Enum.TextXAlignment.Left,
            Text = config.Footer or "",
        }, header)

        local floater
        local setMinimized

        local closeButton = new("TextButton", {
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -14, 0, 26),
            Size = UDim2.fromOffset(26, 26),
            BackgroundColor3 = Theme.Raised,
            BorderSizePixel = 0,
            Text = "",
            AutoButtonColor = false,
        }, header)
        round(closeButton, PILL)
        local closeEdge = stroke(closeButton, Theme.Line, 1)
        new("Frame", {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.fromOffset(10, 2),
            BackgroundColor3 = Theme.SubText,
            BorderSizePixel = 0,
        }, closeButton)
        bind(closeButton.MouseEnter, function()
            glide(closeButton, { BackgroundColor3 = Theme.AccentDim }, 0.2)
            glide(closeEdge, { Color = Theme.Accent }, 0.2)
        end)
        bind(closeButton.MouseLeave, function()
            glide(closeButton, { BackgroundColor3 = Theme.Raised }, 0.2)
            glide(closeEdge, { Color = Theme.Line }, 0.2)
        end)
        bind(closeButton.MouseButton1Click, function()
            setMinimized(true)
        end)

        new("Frame", {
            Position = UDim2.fromOffset(0, 52),
            Size = UDim2.new(1, 0, 0, 1),
            BackgroundColor3 = Theme.LineSoft,
            BorderSizePixel = 0,
        }, Shell)

        -- abas na lateral esquerda, em coluna
        TabRail = new("Frame", {
            Position = UDim2.fromOffset(10, 62),
            Size = UDim2.new(0, 118, 1, -72),
            BackgroundTransparency = 1,
        }, Shell)
        stack(TabRail, 4, Enum.FillDirection.Vertical)
        new("Frame", {
            Position = UDim2.fromOffset(136, 53),
            Size = UDim2.new(0, 1, 1, -53),
            BackgroundColor3 = Theme.LineSoft,
            BorderSizePixel = 0,
        }, Shell)

        PageHolder = new("Frame", {
            Position = UDim2.fromOffset(146, 62),
            Size = UDim2.new(1, -156, 1, -72),
            BackgroundTransparency = 1,
        }, Shell)

        -- minimizar: a janela colapsa para o botão flutuante; restaurar faz o caminho inverso
        local minimized = false

        local function floaterCenter()
            local fp = floater.Position
            return UDim2.new(fp.X.Scale, fp.X.Offset + 22, fp.Y.Scale, fp.Y.Offset)
        end

        setMinimized = function(state)
            local want = state and true or false
            if want == minimized then
                return
            end
            minimized = want
            if scaleTween then
                pcall(function()
                    scaleTween:Cancel()
                end)
                scaleTween = nil
            end
            if minimized then
                glide(Shell, { Position = floaterCenter() }, 0.24)
                scaleTween = glide(Scale, { Scale = 0.12 }, 0.24)
                task.delay(0.25, function()
                    if minimized then
                        Shell.Visible = false
                        scaleTween = nil
                        Shell.Position = UDim2.fromScale(0.5, 0.5)
                        Scale.Scale = fitScale()
                        floater.Visible = true
                    end
                end)
            else
                floater.Visible = false
                Shell.Visible = true
                local target = fitScale()
                Shell.Position = floaterCenter()
                Scale.Scale = 0.12
                tw(Shell, { Position = UDim2.fromScale(0.5, 0.5) }, 0.38, Enum.EasingStyle.Back)
                scaleTween = tw(Scale, { Scale = target }, 0.38, Enum.EasingStyle.Back)
            end
        end

        -- botao flutuante: ouroboros animado (a cobra gira e a cabeca avanca sobre a cauda)
        floater = new("TextButton", {
            Name = tag(),
            AnchorPoint = Vector2.new(0, 0.5),
            Position = UDim2.fromOffset(18, 120),
            Size = UDim2.fromOffset(54, 54),
            BackgroundColor3 = Theme.Shell,
            BorderSizePixel = 0,
            Text = "",
            AutoButtonColor = false,
            Visible = false,
            ZIndex = 50,
        }, Root)
        round(floater, PILL)
        local floaterScale = new("UIScale", { Scale = 1 }, floater)
        stroke(floater, Theme.Line, 1, 0.1)
        local floaterGlow = stroke(floater, Theme.Accent, 1.5, 0.7)
        local spinBoost = new("NumberValue", { Value = 1 }, floater)

        local SNAKE_SEGMENTS = 30
        local SNAKE_RADIUS = 19
        local SNAKE_BODY = Color3.fromRGB(70, 72, 82)
        local snakeHolder = new("Frame", {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.fromOffset(46, 46),
            BackgroundTransparency = 1,
            ZIndex = 51,
        }, floater)
        local segments = {}
        local symbolImage = nil
        if OUROBOROS_ASSET then
            symbolImage = new("ImageLabel", {
                AnchorPoint = Vector2.new(0.5, 0.5),
                Position = UDim2.fromScale(0.5, 0.5),
                Size = UDim2.fromOffset(44, 44),
                BackgroundTransparency = 1,
                Image = OUROBOROS_ASSET,
                ZIndex = 51,
            }, snakeHolder)
        else
            for i = 1, SNAKE_SEGMENTS do
                local seg = new("Frame", {
                    AnchorPoint = Vector2.new(0.5, 0.5),
                    BackgroundColor3 = SNAKE_BODY,
                    BorderSizePixel = 0,
                    ZIndex = 51,
                }, snakeHolder)
                new("UICorner", { CornerRadius = UDim.new(1, 0) }, seg)
                segments[i] = seg
            end
            new("Frame", {
                AnchorPoint = Vector2.new(0.5, 0.5),
                Position = UDim2.fromScale(0.3, 0.5),
                Size = UDim2.fromOffset(2, 2),
                BackgroundColor3 = Theme.Shell,
                BorderSizePixel = 0,
                ZIndex = 52,
            }, segments[SNAKE_SEGMENTS])
        end

        local TAU = math.pi * 2
        local function updateSnake(now)
            local calm = Motion.reduced and 0.35 or 1
            local spin = now * 0.55 * spinBoost.Value * calm
            if symbolImage then
                symbolImage.Rotation = math.deg(spin)
                return
            end
            -- 0..1: a cabeca avanca sobre a cauda e a cauda afina ao ser engolida
            local bite = 0.5 + 0.5 * math.sin(now * 1.7 * calm)
            local step = TAU / SNAKE_SEGMENTS
            for i = 1, SNAKE_SEGMENTS do
                local u = (i - 1) / (SNAKE_SEGMENTS - 1)
                local a = spin + (i - 1) * step
                local radius = SNAKE_RADIUS
                local thick = 2.4 + 3.2 * math.sin(math.pi * u) ^ 0.8
                if u > 0.9 then
                    radius = radius - 3.4 * bite * ((u - 0.9) / 0.1)
                end
                if u < 0.14 then
                    thick = thick * (1 - 0.6 * bite * (1 - u / 0.14))
                end
                if i == SNAKE_SEGMENTS then
                    thick = 4.8
                end
                local seg = segments[i]
                local shimmer = 0.5 + 0.5 * math.sin(a * 2 - now * 2.2)
                seg.Position = UDim2.new(0.5, radius * math.cos(a), 0.5, radius * math.sin(a))
                seg.Size = UDim2.fromOffset(step * SNAKE_RADIUS * 1.4, thick)
                seg.Rotation = math.deg(a) + 90
                if i == SNAKE_SEGMENTS then
                    seg.BackgroundColor3 = Theme.Text
                else
                    seg.BackgroundColor3 = SNAKE_BODY:Lerp(Theme.Text, 0.15 + 0.6 * shimmer)
                end
            end
        end
        bind(game:GetService("RunService").Heartbeat, function()
            if Lib.Unloaded or not floater.Visible then
                return
            end
            updateSnake(os.clock())
        end)

        task.spawn(function()
            while not Lib.Unloaded and floater.Parent do
                if floater.Visible then
                    Motion.to(floaterGlow, { Thickness = 2.4 }, "soft")
                    task.wait(0.9)
                    Motion.to(floaterGlow, { Thickness = 1 }, "soft")
                    task.wait(0.9)
                else
                    task.wait(0.3)
                end
            end
        end)

        bind(floater.MouseEnter, function()
            Motion.to(spinBoost, { Value = 2.6 }, "hover", 0.4)
            Motion.to(floaterScale, { Scale = 1.07 }, "pop")
            Motion.to(floaterGlow, { Transparency = 0.15 }, "hover")
        end)
        bind(floater.MouseLeave, function()
            Motion.to(spinBoost, { Value = 1 }, "base")
            Motion.to(floaterScale, { Scale = 1 }, "base")
            Motion.to(floaterGlow, { Transparency = 0.7 }, "hover")
        end)
        bind(floater.MouseButton1Down, function()
            Motion.to(floaterScale, { Scale = 0.9 }, "micro")
        end)
        bind(floater.MouseButton1Up, function()
            Motion.to(floaterScale, { Scale = 1.07 }, "pop")
        end)

        -- arrastar com limite: movimento curto conta como clique
        local holding, moved = false, false
        local dragStart, dragBase = nil, nil
        bind(floater.InputBegan, function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                holding, moved = true, false
                dragStart = input.Position
                dragBase = floater.Position
            end
        end)
        bind(floater.InputEnded, function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                holding = false
            end
        end)
        bind(UserInputService.InputChanged, function(input)
            if not holding then
                return
            end
            if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then
                return
            end
            local shift = input.Position - dragStart
            if not moved and Vector2.new(shift.X, shift.Y).Magnitude < 6 then
                return
            end
            moved = true
            floater.Position = UDim2.new(
                dragBase.X.Scale, dragBase.X.Offset + shift.X,
                dragBase.Y.Scale, dragBase.Y.Offset + shift.Y
            )
        end)
        bind(floater.MouseButton1Click, function()
            if not moved then
                setMinimized(false)
            end
        end)

        Lib.IsMinimized = function()
            return minimized
        end
        Lib.RestoreMinimized = function()
            setMinimized(false)
        end
        Lib.ToggleMinimized = function()
            setMinimized(not minimized)
        end

        local Window = { Instance = Shell }

        function Window:SetMinimized(state)
            setMinimized(state)
        end

        function Window:IsMinimized()
            return minimized
        end

        function Window:Toggle()
            setMinimized(not minimized)
        end

        function Window:SetCornerRadius(radius)
            Lib.CornerRadius = radius
            for _, corner in ipairs(panels) do
                corner.CornerRadius = UDim.new(0, radius)
            end
        end

        function Window:AddTab(name, icon)
            -- a aba é o próprio botão, com largura automática pelo texto
            local button = new("TextButton", {
                Size = UDim2.new(1, 0, 0, 30),
                TextXAlignment = Enum.TextXAlignment.Left,
                BackgroundColor3 = Theme.Raised,
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                Font = FONT_HEAD,
                TextSize = 12,
                TextColor3 = Theme.SubText,
                Text = name,
                AutoButtonColor = false,
                LayoutOrder = #pages + 1,
            }, TabRail)
            round(button, UDim.new(0, 8))
            pad(button, 34, 6, 0, 0)
            local edge = stroke(button, Theme.Accent, 1, 1)
            local glyph = Glyph.build(button, icon or "crosshair", Theme.SubText, 16, 3)
            glyph.AnchorPoint = Vector2.new(0, 0.5)
            glyph.Position = UDim2.new(0, 10, 0.5, 0)

            local page = new("Frame", {
                Size = UDim2.fromScale(1, 1),
                BackgroundTransparency = 1,
                Visible = false,
            }, PageHolder)
            local pageScale = new("UIScale", { Scale = 1 }, page)

            local left = new("ScrollingFrame", {
                Size = UDim2.new(0.5, -5, 1, 0),
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                CanvasSize = UDim2.new(),
                AutomaticCanvasSize = Enum.AutomaticSize.Y,
                ScrollBarThickness = 2,
                ScrollBarImageColor3 = Theme.Line,
                ScrollingDirection = Enum.ScrollingDirection.Y,
            }, page)
            stack(left, 10)
            pad(left, 0, 6, 0, 12)

            local right = new("ScrollingFrame", {
                Position = UDim2.new(0.5, 5, 0, 0),
                Size = UDim2.new(0.5, -5, 1, 0),
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                CanvasSize = UDim2.new(),
                AutomaticCanvasSize = Enum.AutomaticSize.Y,
                ScrollBarThickness = 2,
                ScrollBarImageColor3 = Theme.Line,
                ScrollingDirection = Enum.ScrollingDirection.Y,
            }, page)
            stack(right, 10)
            pad(right, 0, 6, 0, 12)

            local Tab = { Page = page, Left = left, Right = right, Button = button }

            function Tab:Select(instant)
                if ActiveTab == Tab then
                    return
                end
                local previous = ActiveTab
                local direction = 1
                if previous then
                    local fromIndex, toIndex = 0, 0
                    for i, entry in ipairs(pages) do
                        if entry.Tab == previous then
                            fromIndex = i
                        end
                        if entry.Tab == Tab then
                            toIndex = i
                        end
                    end
                    direction = (toIndex >= fromIndex) and 1 or -1
                end
                ActiveTab = Tab
                for _, other in ipairs(pages) do
                    if other.Tab ~= Tab then
                        other.Page.Visible = false
                        Motion.to(other.Button, { TextColor3 = Theme.SubText }, "hover")
                        Glyph.paint(other.Glyph, Theme.SubText, "hover")
                    end
                end
                -- o conteudo entra deslizando na direcao da navegacao, com escala leve
                page.Visible = true
                if instant or not previous then
                    page.Position = UDim2.fromOffset(0, 0)
                    pageScale.Scale = 1
                else
                    page.Position = UDim2.fromOffset(30 * direction, 0)
                    pageScale.Scale = 0.97
                    Motion.to(page, { Position = UDim2.fromOffset(0, 0) }, "enter")
                    Motion.to(pageScale, { Scale = 1 }, "enter")
                end
                Motion.to(button, { TextColor3 = Theme.Text }, "hover")
                Glyph.paint(glyph, Theme.Text, "hover")
                task.defer(moveIndicator, button, instant or not previous)
            end

            local function makeBox(column, title)
                local box = new("Frame", {
                    Size = UDim2.new(1, 0, 0, 0),
                    AutomaticSize = Enum.AutomaticSize.Y,
                    BackgroundColor3 = Theme.Panel,
                    BorderSizePixel = 0,
                    LayoutOrder = #column:GetChildren(),
                }, column)
                round(box, UDim.new(0, Lib.CornerRadius), true)
                stroke(box, Theme.LineSoft, 1)
                pad(box, 12, 12, 10, 12)
                stack(box, 8)

                local head = new("Frame", {
                    Size = UDim2.new(1, 0, 0, 18),
                    BackgroundTransparency = 1,
                    LayoutOrder = 0,
                }, box)
                local dot = new("Frame", {
                    AnchorPoint = Vector2.new(0, 0.5),
                    Position = UDim2.new(0, 0, 0.5, 0),
                    Size = UDim2.fromOffset(6, 6),
                    BackgroundColor3 = Theme.Accent,
                    BorderSizePixel = 0,
                }, head)
                round(dot, PILL)
                new("TextLabel", {
                    Position = UDim2.fromOffset(14, 0),
                    Size = UDim2.new(1, -14, 1, 0),
                    BackgroundTransparency = 1,
                    Font = FONT_HEAD,
                    TextSize = 11,
                    TextColor3 = Theme.Text,
                    TextXAlignment = Enum.TextXAlignment.Left,
                    TextTruncate = Enum.TextTruncate.AtEnd,
                    Text = string.upper(title or ""),
                }, head)

                local body = new("Frame", {
                    Size = UDim2.new(1, 0, 0, 0),
                    AutomaticSize = Enum.AutomaticSize.Y,
                    BackgroundTransparency = 1,
                    LayoutOrder = 1,
                }, box)
                stack(body, 9)

                return makeGroup(body)
            end

            function Tab:AddLeftGroupbox(title)
                return makeBox(left, title)
            end

            function Tab:AddRightGroupbox(title)
                return makeBox(right, title)
            end

            bind(button.MouseButton1Click, function()
                Tab:Select()
            end)
            bind(button.MouseEnter, function()
                if ActiveTab ~= Tab then
                    Motion.to(button, { TextColor3 = Theme.Text }, "hover")
                    Glyph.paint(glyph, Theme.Text, "hover")
                end
            end)
            bind(button.MouseLeave, function()
                if ActiveTab ~= Tab then
                    Motion.to(button, { TextColor3 = Theme.SubText }, "hover")
                    Glyph.paint(glyph, Theme.SubText, "hover")
                end
            end)

            table.insert(pages, { Tab = Tab, Page = page, Button = button, Edge = edge, Glyph = glyph })
            if #pages == 1 then
                Tab:Select(true)
            end
            return Tab
        end

        Lib.Window = Window
        Lib:SetNotifySide(config.NotifySide or "Right")

        -- abertura: entra com overshoot leve
        Shell.Visible = true
        local openScale = fitScale()
        Scale.Scale = openScale * 0.9
        scaleTween = tw(Scale, { Scale = openScale }, 0.42, Enum.EasingStyle.Back)

        return Window
    end

    bind(UserInputService.InputBegan, function(input, processed)
        if processed or Lib.Unloaded or not Shell then
            return
        end
        if input.UserInputType ~= Enum.UserInputType.Keyboard then
            return
        end
        if UserInputService:GetFocusedTextBox() then
            return
        end
        local wanted = Lib.ToggleKeybind and Lib.ToggleKeybind.Value or Lib.DefaultToggleKey
        if wanted ~= "" and input.KeyCode.Name == wanted then
            if Lib.IsMinimized and Lib.IsMinimized() then
                Lib.RestoreMinimized()
            else
                Lib.ToggleMinimized()
            end
        end
    end)

    function Lib:SetDPIScale(percent)
        Lib.DPI = math.clamp((tonumber(percent) or 100) / 100, 0.5, 2)
        if Lib.Refit then
            Lib.Refit()
        elseif Scale then
            Scale.Scale = Lib.DPI
        end
    end

    function Lib:Unload()
        Lib.Unloaded = true
        for _, link in ipairs(conns) do
            pcall(function()
                link:Disconnect()
            end)
        end
        conns = {}
        Root:Destroy()
    end

    -- ===== configs (mesma API de antes) =====

    local function fileApi()
        local write = rawget(_G, "writefile") or writefile
        local read = rawget(_G, "readfile") or readfile
        local list = rawget(_G, "listfiles") or listfiles
        local exists = rawget(_G, "isfile") or isfile
        local folder = rawget(_G, "isfolder") or isfolder
        local mkdir = rawget(_G, "makefolder") or makefolder
        local remove = rawget(_G, "delfile") or delfile
        if type(write) ~= "function" or type(read) ~= "function" or type(list) ~= "function" then
            return nil
        end
        return { write = write, read = read, list = list, exists = exists, folder = folder, mkdir = mkdir, remove = remove }
    end

    function Lib:SetConfigFolder(name)
        configFolder = name
    end

    local function ensureFolder(api)
        if api.folder and api.mkdir then
            if not api.folder(configFolder) then
                api.mkdir(configFolder)
            end
            if not api.folder(configFolder .. "/configs") then
                api.mkdir(configFolder .. "/configs")
            end
        end
    end

    local function collect()
        local dump = { toggles = {}, options = {} }
        for index, toggle in pairs(Lib.Toggles) do
            dump.toggles[index] = toggle.Value
        end
        for index, option in pairs(Lib.Options) do
            if option.Type == "KeyPicker" then
                dump.options[index] = { option.Value, option.Mode }
            else
                dump.options[index] = option.Value
            end
        end
        return dump
    end

    local function restore(dump)
        for index, value in pairs(dump.toggles or {}) do
            local toggle = Lib.Toggles[index]
            if toggle then
                toggle:SetValue(value)
            end
        end
        for index, value in pairs(dump.options or {}) do
            local option = Lib.Options[index]
            if option and option.SetValue then
                option:SetValue(value)
            end
        end
    end

    function Lib:SaveConfig(name)
        local api = fileApi()
        if not api or not name or name == "" then
            return false
        end
        ensureFolder(api)
        local ok, encoded = pcall(HttpService.JSONEncode, HttpService, collect())
        if not ok then
            return false
        end
        return pcall(api.write, configFolder .. "/configs/" .. name .. ".json", encoded)
    end

    function Lib:LoadConfig(name)
        local api = fileApi()
        if not api or not name or name == "" then
            return false
        end
        local ok, raw = pcall(api.read, configFolder .. "/configs/" .. name .. ".json")
        if not ok or type(raw) ~= "string" then
            return false
        end
        local parsed, dump = pcall(HttpService.JSONDecode, HttpService, raw)
        if not parsed or type(dump) ~= "table" then
            return false
        end
        restore(dump)
        return true
    end

    function Lib:ListConfigs()
        local api = fileApi()
        local found = {}
        if not api then
            return found
        end
        ensureFolder(api)
        local ok, entries = pcall(api.list, configFolder .. "/configs")
        if not ok or type(entries) ~= "table" then
            return found
        end
        for _, path in ipairs(entries) do
            local name = string.match(path, "([^/\\]+)%.json$")
            if name then
                table.insert(found, name)
            end
        end
        return found
    end

    function Lib:LoadAutoloadConfig()
        local api = fileApi()
        if not api then
            return
        end
        local ok, name = pcall(api.read, configFolder .. "/autoload.txt")
        if ok and type(name) == "string" and name ~= "" then
            Lib:LoadConfig(name)
        end
    end

    function Lib:BuildConfigSection(tab)
        local group = tab:AddRightGroupbox("Configuration")
        local api = fileApi()

        if not api then
            group:AddLabel("This executor has no file API, configs are off", true)
            return group
        end

        local nameBox = group:AddInput("ConfigName", {
            Default = "",
            Text = "Config name",
            Placeholder = "default",
        })

        local picker = group:AddDropdown("ConfigList", {
            Values = Lib:ListConfigs(),
            Default = nil,
            Text = "Saved configs",
        })

        group:AddButton({
            Text = "Create",
            Func = function()
                if Lib:SaveConfig(nameBox.Value) then
                    picker:SetValues(Lib:ListConfigs())
                    Lib:Notify("Saved config " .. nameBox.Value)
                end
            end,
        })

        group:AddButton({
            Text = "Load",
            Func = function()
                if picker.Value and Lib:LoadConfig(picker.Value) then
                    Lib:Notify("Loaded config " .. picker.Value)
                end
            end,
        })

        group:AddButton({
            Text = "Overwrite",
            Func = function()
                if picker.Value and Lib:SaveConfig(picker.Value) then
                    Lib:Notify("Overwrote config " .. picker.Value)
                end
            end,
        })

        group:AddButton({
            Text = "Delete",
            Func = function()
                if picker.Value and api.remove then
                    pcall(api.remove, configFolder .. "/configs/" .. picker.Value .. ".json")
                    picker:SetValues(Lib:ListConfigs())
                    picker:SetValue(nil, true)
                    Lib:Notify("Deleted config")
                end
            end,
        })

        group:AddButton({
            Text = "Refresh list",
            Func = function()
                picker:SetValues(Lib:ListConfigs())
            end,
        })

        local autoLabel = group:AddLabel("Autoload: none", true)

        group:AddButton({
            Text = "Set as autoload",
            Func = function()
                if picker.Value then
                    pcall(api.write, configFolder .. "/autoload.txt", picker.Value)
                    autoLabel:SetText("Autoload: " .. picker.Value)
                end
            end,
        })

        group:AddButton({
            Text = "Clear autoload",
            Func = function()
                pcall(api.write, configFolder .. "/autoload.txt", "")
                autoLabel:SetText("Autoload: none")
            end,
        })

        local ok, current = pcall(api.read, configFolder .. "/autoload.txt")
        if ok and type(current) == "string" and current ~= "" then
            autoLabel:SetText("Autoload: " .. current)
        end

        return group
    end

    return Lib
end)()

do
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local session = genv.SAGEBAIT_SESSION
    if type(session) == "table" then
        session.ui = Library
    end
end

local Options = Library.Options
local Toggles = Library.Toggles

Library.ForceCheckbox = false
Library.ShowToggleFrameInKeybinds = true

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local TeleportService = game:GetService("TeleportService")
local CollectionService = game:GetService("CollectionService")

local LocalPlayer = Players.LocalPlayer
local Camera = Workspace.CurrentCamera
local _AC = (function()
    local ok, mod = pcall(function()
        return require(game:GetService("ReplicatedFirst").Controllers.AnimationController)
    end)
    return ok and mod or nil
end)()

local MARK = string.char(math.random(97, 122), math.random(97, 122), math.random(97, 122)) .. tostring(math.random(100000, 999999))
local MARK2 = string.char(math.random(97, 122), math.random(97, 122), math.random(97, 122)) .. tostring(math.random(100000, 999999))

do
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local session = genv.SAGEBAIT_SESSION
    if type(session) == "table" and type(session.tags) == "table" then
        table.insert(session.tags, MARK)
        table.insert(session.tags, MARK2)
    end
end

local function track(connection)
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local session = genv.SAGEBAIT_SESSION
    if type(session) == "table" and type(session.links) == "table" then
        table.insert(session.links, connection)
    end
    return connection
end

local hitboxEnabled = false
local hitboxScale = 5.0
local hitboxReach = 5.0
local hitboxHooked = false
local hitboxFollow = nil
local hitboxColor = Color3.fromRGB(0, 0, 255)
local hitboxTransparency = 0.3
local hitboxBoxes = {}

local redirectSpikeEnabled = false
local redirectSpikeInstalled = false
local sanjuTiltEnabled = false
local sanjuTiltInstalled = false
local maxChargeEnabled = false
local maxChargeHookActive = false
local oldNamecallMaxCharge = nil
local mtMaxCharge = nil
local newSilentSpikeEnabled = false
local newSpikeButton = nil
local stopBallButton = nil
local aimButton = nil
local stopBallVisible = false
local aimVisible = false
local dashButton = nil
local akariDashEnabled = false
local leadFeetEnabled = false
local leadFeetButton = nil
local leadFeetLink = nil
local espJumpEnabled = false
local espHighlights = {}
local espConnections = {}
local desyncEnabled = false
local desyncConnection = nil
local autoReceiveEnabled = false
local Receive = { range = 10, lead = 0.35, stamp = 0, gap = 0.2 }
local maxServeEnabled = false
local maxServeHookActive = false
local oldNamecallMaxServe = nil
local mtMaxServe = nil
local airMovement = false
local airMovementSpeed = 16
local bodyVelocity = nil
local autoShiftLockEnabled = false
local shiftLockConnection = nil
local hitEffectEnabled = false
local selectedEffect = "SupernovaScoreEffect"
local hasFired = false
local isLocalHit = false
local hitConnection = nil
local hitConnection2 = nil
local hitRemovedConnection = nil
local effectList = {}
local playerCardEnabled = false
local selectedCard = "UltimateChampionPlayerCard"
local hasFiredCard = false
local isProcessing = false
local cardConnection = nil
local cardList = {}
local selectedJersey = "DragonTuxedoJersey"
local pickedTeam = nil
local jerseyList = {}
local selectedBallSkin = "ClassicBall"
local ballSkinList = {}
local autoSpin = false
local autoAbilitySpin = false
local desiredStyles = {}
local desiredAbilities = {}
local spinType = "Normal"
local abilitySpinType = "Normal"
local autoApplyJersey = false
local autoApplyBallSkin = false
local fakeSpikeEnabled = false
local protectEnabled = false
local tshAnimationEnabled = false
local hidariAnimationEnabled = false
local kazanaBlueEnabled = false
local kazanaWhiteEnabled = false

local originals = {}
local clones = {}
local seen = {}

local linesEnabled = false
local lineDistance = 50
local lines = {}
local lineColors = {
    Color3.fromRGB(255, 0, 0),
    Color3.fromRGB(0, 255, 0),
    Color3.fromRGB(0, 0, 255),
    Color3.fromRGB(255, 165, 0),
    Color3.fromRGB(128, 0, 128),
    Color3.fromRGB(255, 255, 0),
    Color3.fromRGB(139, 0, 0),
    Color3.fromRGB(0, 100, 0)
}

local changedProperties = {}
local oldQualityLevel
local oldSavedQualityLevel
local antilagConnections = {}

local BallService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.BallService
local Serve = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.GameService.RF.Serve
local EffectsRemote = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.BallService.RE.Effects
local doMove = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.BallService.RE.DoMove
local GameEffectRemote = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.GameService.RE.Effect
local InteractRemote = (function()
    local ok, remote = pcall(function()
        return BallService.RF.Interact
    end)
    return ok and remote or nil
end)()

local SAGEBAIT = {
    NameTag = "SAGEBAIT PROTECTION",
    Title = "<font color='#FF0000'><b>Pro</b></font>",
    NotifConn = nil,
    NotifConn2 = nil,
}

local function installSpikeEffectHook()
    local mt = getrawmetatable(game)
    local oldNamecall = mt.__namecall
    setreadonly(mt, false)
    mt.__namecall = function(self, ...)
        local method = getnamecallmethod()
        local args = {...}
        if self == InteractRemote and method == "InvokeServer" then
            local data = args[1]
            if type(data) == "table" and data.Move == "Spike" then
                if tshAnimationEnabled and firesignal and LocalPlayer and LocalPlayer.Character then
                    firesignal(EffectsRemote.OnClientEvent, {
                        ["Character"] = LocalPlayer.Character,
                        ["Sound"] = "PowerSpike",
                        ["Effect"] = "SpecialChargeSpikeVFX",
                    })
                elseif hidariAnimationEnabled and firesignal and LocalPlayer and LocalPlayer.Character then
                    firesignal(EffectsRemote.OnClientEvent, {
                        ["Character"] = LocalPlayer.Character,
                        ["Sound"] = "PowerSpike",
                        ["Effect"] = "HidariSpikeVFX",
                    })
                end
            end
            return oldNamecall(self, ...)
        end
        return oldNamecall(self, ...)
    end
    setreadonly(mt, true)
end

if getrawmetatable and setreadonly and getnamecallmethod then
    installSpikeEffectHook()
end

local function updateNametag()
    local player = LocalPlayer
    if player and player.Character then
        local nameTag = player.Character:FindFirstChild("Nametag")
        if nameTag then
            local label = nameTag:FindFirstChild("PlayerName")
            if label and label:IsA("TextLabel") then
                label.Text = SAGEBAIT.NameTag
            end
        end
    end
end

local function updateTitle()
    local player = LocalPlayer
    if player then
        player:SetAttribute("User_Title", SAGEBAIT.Title)
    end
end

local function processNotification(notification)
    if not notification then return end
    local player = LocalPlayer
    if not player then return end
    task.wait(0.2)
    local textLabel = notification:FindFirstChild("TextLabel")
    if not textLabel then
        for _, child in ipairs(notification:GetDescendants()) do
            if child:IsA("TextLabel") then
                textLabel = child
                break
            end
        end
    end
    if not textLabel then return end
    local text = textLabel.Text or ""
    if string.find(text, player.Name) then
        textLabel.Text = string.gsub(text, player.Name, SAGEBAIT.NameTag)
    end
end

local function setupNotifications()
    if SAGEBAIT.NotifConn then 
        SAGEBAIT.NotifConn:Disconnect() 
        SAGEBAIT.NotifConn = nil 
    end
    if SAGEBAIT.NotifConn2 then 
        SAGEBAIT.NotifConn2:Disconnect() 
        SAGEBAIT.NotifConn2 = nil 
    end
    local player = LocalPlayer
    if not player then return end
    local gui = player.PlayerGui:FindFirstChild("Interface")
    if gui then
        gui = gui:FindFirstChild("Persistent")
        if gui then
            gui = gui:FindFirstChild("Notifications")
        end
    end
    if not gui then return end
    for _, child in ipairs(gui:GetChildren()) do
        processNotification(child)
    end
    SAGEBAIT.NotifConn = gui.ChildAdded:Connect(function(child)
        task.wait(0.2)
        processNotification(child)
    end)
    SAGEBAIT.NotifConn2 = gui.DescendantAdded:Connect(function(child)
        if child:IsA("TextLabel") then
            task.wait(0.1)
            local player = LocalPlayer
            if not player then return end
            local text = child.Text or ""
            if string.find(text, player.Name) then
                child.Text = string.gsub(text, player.Name, SAGEBAIT.NameTag)
            end
        end
    end)
end

local function protectPlayerCard()
    if not protectEnabled then return end
    local playerName = string.upper(LocalPlayer.Name)
    local flashFrame = LocalPlayer.PlayerGui:FindFirstChild("Interface")
    if flashFrame then
        flashFrame = flashFrame:FindFirstChild("Persistent")
        if flashFrame then
            flashFrame = flashFrame:FindFirstChild("FlashPlayerCardFrame", true)
        end
    end
    if not flashFrame then return end
    local username = flashFrame:FindFirstChild("Username", true)
    if username and username:IsA("TextLabel") then
        local currentText = string.upper(username.Text or "")
        if string.find(currentText, playerName) then
            username.Text = SAGEBAIT.NameTag
        end
    end
end

-- Card no ponto (logica portada do script antigo):
-- quando o FlashPlayerCardFrame do jogo aparece para o jogador local, o frame do jogo e destruido
-- e o card escolhido e disparado. O frame que criamos e marcado como nosso e nao e trocado de novo.
local CardFlash = {
    enabled = false,
    listening = false,
    reconnecting = false,
    attachedTo = nil,
    conn = nil,
    conns = {},
    remote = nil,
    ours = setmetatable({}, { __mode = "k" }),
    expectUntil = 0,
    lateWindow = 2,
    firing = false,
    swapping = false,
    flag = "SAGEBAIT_LocalCard",
    wordChar = "[%w_\128-\255]",
    debug = true, -- true: imprime [card] no console; mude para false depois dos testes
}

function CardFlash.log(...)
    if CardFlash.debug then
        print("[card]", ...)
    end
end

function CardFlash.getRemote()
    if CardFlash.remote then return CardFlash.remote end
    local ok, remote = pcall(function()
        return ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PlayerCardService.RE.OnFlashCard
    end)
    if ok and remote then
        CardFlash.remote = remote
    end
    return CardFlash.remote
end

function CardFlash.findFrame()
    local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    local interface = playerGui and playerGui:FindFirstChild("Interface")
    local persistent = interface and interface:FindFirstChild("Persistent")
    return persistent and persistent:FindFirstChild("FlashPlayerCardFrame", true)
end

-- Procura `word` em `text` (sem diferenciar maiusculas) exigindo borda de palavra.
function CardFlash.hasWord(text, word)
    if type(text) ~= "string" or type(word) ~= "string" or word == "" then
        return false
    end
    local hay, needle = string.lower(text), string.lower(word)
    local init = 1
    while true do
        local first, last = string.find(hay, needle, init, true)
        if not first then return false end
        local before = first > 1 and string.sub(hay, first - 1, first - 1) or ""
        local after = last < #hay and string.sub(hay, last + 1, last + 1) or ""
        if not string.find(before, CardFlash.wordChar) and not string.find(after, CardFlash.wordChar) then
            return true
        end
        init = first + 1
    end
end

-- Decide uma vez, pelo texto real, se o Username e do jogador local. Guarda no proprio label.
-- Retorna true/false, ou nil enquanto o texto ainda nao foi preenchido.
function CardFlash.classify(label)
    local flag = label:GetAttribute(CardFlash.flag)
    if flag ~= nil then return flag end
    local text = label.Text or ""
    if text == "" then return nil end
    local result = CardFlash.hasWord(text, LocalPlayer.Name)
    local display = LocalPlayer.DisplayName or ""
    if display ~= "" and CardFlash.hasWord(text, display) then
        result = true
    end
    label:SetAttribute(CardFlash.flag, result)
    return result
end

function CardFlash.isDetermined(frame)
    for _, label in ipairs(frame:GetDescendants()) do
        if label.Name == "Username" and label:IsA("TextLabel") and CardFlash.classify(label) ~= nil then
            return true
        end
    end
    return false
end

function CardFlash.isLocal(frame)
    for _, label in ipairs(frame:GetDescendants()) do
        if label.Name == "Username" and label:IsA("TextLabel") and CardFlash.classify(label) == true then
            return true
        end
    end
    return false
end

-- Depois de disparar, marca o frame novo como nosso para nao trocá-lo de novo.
function CardFlash.markNewFrame(previous, timeout)
    local deadline = os.clock() + (timeout or 0.6)
    repeat
        local frame = CardFlash.findFrame()
        if frame and frame ~= previous then
            CardFlash.ours[frame] = true
            return frame
        end
        task.wait(0.05)
    until os.clock() > deadline
    return nil
end

-- Dispara o card escolhido (OnFlashCard com o nosso Player e o card da UI).
function CardFlash.fire()
    if CardFlash.firing then return false end
    local remote = CardFlash.getRemote()
    if not (remote and firesignal) then
        CardFlash.log("fire: remote ou firesignal indisponivel")
        return false
    end
    CardFlash.firing = true
    CardFlash.expectUntil = os.clock() + CardFlash.lateWindow
    local before = CardFlash.findFrame()
    local ok, err = pcall(firesignal, remote.OnClientEvent, {
        ["PlayerCardItemId"] = selectedCard,
        ["Context"] = {
            ["Custom"] = {},
            ["PlacementId"] = "ScoredPoint",
        },
        ["Player"] = LocalPlayer,
    })
    CardFlash.log("fire: card=", selectedCard, "| firesignal ok=", ok, err or "")
    local shown = CardFlash.markNewFrame(before, 0.6)
    CardFlash.log("fire: frame do nosso card encontrado=", shown ~= nil)
    CardFlash.expectUntil = 0
    task.wait(0.3)
    CardFlash.firing = false
    return ok
end

local function fireCardRemote()
    task.spawn(CardFlash.fire)
end

-- Trata um FlashPlayerCardFrame novo do jogo.
function CardFlash.onFrame(frame)
    if not CardFlash.enabled then return end
    if not frame or CardFlash.ours[frame] then return end

    -- Frame tardio gerado pelo nosso proprio disparo: reivindica e sai.
    if os.clock() < CardFlash.expectUntil then
        CardFlash.ours[frame] = true
        CardFlash.expectUntil = 0
        CardFlash.log("frame tardio do nosso disparo: ignorado")
        return
    end

    -- O jogo pode preencher o texto depois de criar o frame: espera ate 1.5s.
    local deadline = os.clock() + 1.5
    while not CardFlash.isDetermined(frame) and os.clock() < deadline do
        if not frame.Parent then return end
        task.wait(0.05)
    end

    while (CardFlash.firing or CardFlash.swapping) and frame.Parent do
        task.wait(0.05)
    end
    if not frame.Parent or CardFlash.ours[frame] then return end

    if not CardFlash.isLocal(frame) then
        CardFlash.log("frame de outro jogador: mantido")
        return
    end

    CardFlash.log("frame do jogo para voce detectado: trocando pelo card escolhido")
    CardFlash.swapping = true
    pcall(function()
        frame:Destroy()
        CardFlash.fire()
    end)
    CardFlash.swapping = false
end

function CardFlash.onChild(child)
    if child.Name ~= "FlashPlayerCardFrame" then return end
    task.spawn(CardFlash.onFrame, child)
end

function CardFlash.detach()
    if CardFlash.conn then
        pcall(function() CardFlash.conn:Disconnect() end)
        CardFlash.conn = nil
    end
    for i = #CardFlash.conns, 1, -1 do
        local link = CardFlash.conns[i]
        CardFlash.conns[i] = nil
        pcall(function() link:Disconnect() end)
    end
    CardFlash.attachedTo = nil
end

function CardFlash.attach()
    local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    local interface = playerGui and playerGui:FindFirstChild("Interface")
    local persistent = interface and interface:FindFirstChild("Persistent")
    if not persistent then return false end
    if CardFlash.attachedTo == persistent and CardFlash.conn and CardFlash.conn.Connected then
        return true
    end
    CardFlash.detach()
    CardFlash.attachedTo = persistent
    CardFlash.conn = persistent.DescendantAdded:Connect(CardFlash.onChild)
    table.insert(CardFlash.conns, persistent.AncestryChanged:Connect(function()
        if not CardFlash.listening then return end
        if not persistent:IsDescendantOf(LocalPlayer) then
            CardFlash.detach()
            CardFlash.reconnect()
        end
    end))
    CardFlash.log("ouvindo FlashPlayerCardFrame em", persistent:GetFullName())
    return true
end

-- Espera (ate 15s) a pasta Interface.Persistent existir e conecta nela.
function CardFlash.reconnect()
    if CardFlash.reconnecting or not CardFlash.listening then return end
    CardFlash.reconnecting = true
    task.spawn(function()
        local deadline = os.clock() + 15
        repeat
            if not CardFlash.listening then break end
            if CardFlash.attach() then break end
            task.wait(0.25)
        until os.clock() > deadline
        CardFlash.reconnecting = false
    end)
end

local function enablePlayerCard()
    CardFlash.enabled = true
    CardFlash.listening = true
    CardFlash.reconnect()
end

local function disablePlayerCard()
    CardFlash.enabled = false
    CardFlash.listening = false
    CardFlash.detach()
end

_G.PlayerCard = {
    Enable = enablePlayerCard,
    Disable = disablePlayerCard,
    SetCard = function(cardName)
        selectedCard = cardName
    end,
    GetCard = function()
        return selectedCard
    end
}

local function toggleProtection(state)
    protectEnabled = state
    if state then
        updateNametag()
        setupNotifications()
        protectPlayerCard()
    else
        if SAGEBAIT.NotifConn then SAGEBAIT.NotifConn:Disconnect() SAGEBAIT.NotifConn = nil end
        if SAGEBAIT.NotifConn2 then SAGEBAIT.NotifConn2:Disconnect() SAGEBAIT.NotifConn2 = nil end
        if LocalPlayer.Character then
            local char = LocalPlayer.Character
            local nameTag = char:FindFirstChild("Nametag")
            if nameTag then
                local label = nameTag:FindFirstChild("PlayerName")
                if label and label:IsA("TextLabel") then
                    label.Text = LocalPlayer.Name
                end
            end
        end
        local player = LocalPlayer
        if player then
            player:SetAttribute("User_Title", "")
        end
    end
end

local function getBallId()
    for _, model in ipairs(Workspace:GetChildren()) do
        if model:IsA("Model") and model.Name:match("^CLIENT_BALL_%d+$") then
            local id = model.Name:match("%d+")
            if id then
                return tonumber(id)
            end
        end
    end
    return nil
end

local function findFirstPart(model)
    if model.PrimaryPart then
        return model.PrimaryPart
    end
    for _, descendant in ipairs(model:GetDescendants()) do
        if descendant:IsA("BasePart") and descendant.Name ~= MARK and descendant.Name ~= MARK2 then
            return descendant
        end
    end
    return nil
end

local function ballModels()
    local found = CollectionService:GetTagged("Ball")
    if found[1] then
        return found
    end
    local list = {}
    for _, model in ipairs(Workspace:GetChildren()) do
        if model:IsA("Model") and model.Name:match("^CLIENT_BALL_%d+$") then
            list[#list + 1] = model
        end
    end
    return list
end

local function reachableBall(params, character)
    if not character then return nil end
    local closest, shortest = nil, hitboxReach
    for _, model in ipairs(params.FilterDescendantsInstances) do
        if model:IsA("Model") then
            local driver = model.PrimaryPart or findFirstPart(model)
            if driver then
                for _, piece in ipairs(character:GetChildren()) do
                    if piece:IsA("BasePart") then
                        local gap = (piece.Position - driver.Position).Magnitude
                        if gap <= shortest then
                            closest, shortest = driver, gap
                        end
                    end
                end
            end
        end
    end
    return closest
end

local function installHitboxHook()
    if hitboxHooked then return end
    if not (getrawmetatable and setreadonly and getnamecallmethod) then return end
    local mt = getrawmetatable(game)
    local oldNamecall = mt.__namecall
    setreadonly(mt, false)
    mt.__namecall = function(self, ...)
        if hitboxEnabled and self == Workspace and getnamecallmethod() == "GetPartsInPart" then
            local probe, params = ...
            if typeof(probe) == "Instance" and typeof(params) == "OverlapParams"
                and params.FilterType == Enum.RaycastFilterType.Include then
                local results = oldNamecall(self, probe, params)
                if type(results) == "table" and not results[1] then
                    local driver = reachableBall(params, LocalPlayer.Character)
                    if driver then
                        results[1] = driver
                    end
                end
                return results
            end
        end
        return oldNamecall(self, ...)
    end
    setreadonly(mt, true)
    hitboxHooked = true
end

local function adornHolder()
    local camera = Workspace.CurrentCamera or Camera
    local folder = camera:FindFirstChild(MARK)
    if not folder then
        folder = Instance.new("Folder")
        folder.Name = MARK
        folder.Parent = camera
    end
    return folder
end

local function installHitboxFollow()
    if hitboxFollow then return end
    hitboxFollow = track(RunService.RenderStepped:Connect(function()
        for driver, shell in pairs(hitboxBoxes) do
            if driver.Parent and shell.Parent then
                shell.CFrame = driver.CFrame
            end
        end
    end))
end

local function updateHitboxes(scale)
    if not hitboxEnabled then return end
    hitboxReach = scale or hitboxReach
    installHitboxHook()
    installHitboxFollow()
    local folder = adornHolder()
    local live = {}
    for _, model in ipairs(ballModels()) do
        local driver = model.PrimaryPart or findFirstPart(model)
        if driver then
            live[driver] = true
            local shell = hitboxBoxes[driver]
            if not shell or not shell.Parent then
                shell = Instance.new("Part")
                shell.Name = MARK
                shell.Shape = Enum.PartType.Ball
                shell.Material = Enum.Material.ForceField
                shell.Anchored = true
                shell.CanCollide = false
                shell.CanTouch = false
                shell.CanQuery = false
                shell.CastShadow = false
                shell.Massless = true
                shell.Reflectance = 0
                shell.Parent = folder
                hitboxBoxes[driver] = shell
            end
            shell.Size = Vector3.new(2, 2, 2) * hitboxReach
            shell.CFrame = driver.CFrame
            shell.Color = hitboxColor
            shell.Transparency = hitboxTransparency
        end
    end
    for driver, shell in pairs(hitboxBoxes) do
        if not live[driver] then
            if shell.Parent then
                shell:Destroy()
            end
            hitboxBoxes[driver] = nil
        end
    end
end

local function removeHitboxes()
    for driver, shell in pairs(hitboxBoxes) do
        if shell.Parent then
            shell:Destroy()
        end
        hitboxBoxes[driver] = nil
    end
    local camera = Workspace.CurrentCamera or Camera
    local folder = camera:FindFirstChild(MARK)
    if folder then
        folder:Destroy()
    end
end

track(Workspace.ChildAdded:Connect(function(child)
    if child:IsA("Model") and child.Name:match("^CLIENT_BALL_%d+$") then
        for _ = 1, 40 do
            if findFirstPart(child) then
                break
            end
            task.wait(0.05)
        end
        if hitboxEnabled and child.Parent then
            updateHitboxes(hitboxScale)
        end
    end
end))

if hitboxEnabled then
    updateHitboxes(hitboxScale)
end

local function removeLine(player)
    local data = lines[player]
    if data then
        if data.beam then data.beam:Destroy() end
        if data.target and data.target.Parent then data.target:Destroy() end
        if data.attachment and data.attachment.Parent then data.attachment:Destroy() end
        lines[player] = nil
    end
end

local function updateLine(player, index)
    if not linesEnabled then
        removeLine(player)
        return
    end
    local character = player.Character
    if not character or not character:FindFirstChild("Head") or not character:FindFirstChild("HumanoidRootPart") then
        removeLine(player)
        return
    end
    local head = character.Head
    local rootPart = character.HumanoidRootPart
    if not lines[player] then
        local attachment = Instance.new("Attachment", head)
        local target = Instance.new("Part")
        target.Anchored = true
        target.CanCollide = false
        target.Transparency = 1
        target.Size = Vector3.new(0.1, 0.1, 0.1)
        target.Parent = Workspace
        local targetAttachment = Instance.new("Attachment", target)
        local beam = Instance.new("Beam")
        beam.Attachment0 = attachment
        beam.Attachment1 = targetAttachment
        beam.Width0 = 0.25
        beam.Width1 = 0.25
        beam.FaceCamera = true
        beam.LightEmission = 1
        beam.Transparency = NumberSequence.new(0.3)
        beam.Color = ColorSequence.new(lineColors[(index - 1) % #lineColors + 1])
        beam.Parent = head
        lines[player] = { beam = beam, target = target, attachment = attachment }
    end
    local data = lines[player]
    data.target.Position = head.Position + rootPart.CFrame.LookVector * lineDistance
end

track(RunService.RenderStepped:Connect(function()
    if linesEnabled then
        for index, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer and player.Team ~= LocalPlayer.Team then
                updateLine(player, index)
            else
                removeLine(player)
            end
        end
    else
        for player in pairs(lines) do
            removeLine(player)
        end
    end
end))

track(Players.PlayerRemoving:Connect(removeLine))

_G.Lines = {
    SetEnabled = function(value)
        linesEnabled = value
        if not value then
            for player in pairs(lines) do
                removeLine(player)
            end
        end
    end,
    SetDistance = function(value)
        lineDistance = value
    end,
    IsEnabled = function()
        return linesEnabled
    end,
    GetDistance = function()
        return lineDistance
    end
}

local function isOnGround()
    local character = LocalPlayer.Character
    if not character then return false end
    local rootPart = character:FindFirstChild("HumanoidRootPart")
    if not rootPart then return false end
    local humanoid = character:FindFirstChild("Humanoid")
    if not humanoid then return false end
    return humanoid.FloorMaterial ~= Enum.Material.Air
end

local function getNearestBall()
    local nearestBall = nil
    local nearestDistance = math.huge
    local character = LocalPlayer.Character
    if not character then return nil, nil end
    local rootPart = character:FindFirstChild("HumanoidRootPart")
    if not rootPart then return nil, nil end
    for _, model in ipairs(Workspace:GetChildren()) do
        if model:IsA("Model") and model.Name:match("^CLIENT_BALL_%d+$") then
            for _, part in ipairs(model:GetDescendants()) do
                if part:IsA("BasePart") then
                    local distance = (part.Position - rootPart.Position).Magnitude
                    if distance < nearestDistance then
                        nearestDistance = distance
                        nearestBall = part
                    end
                    break
                end
            end
        end
    end
    return nearestBall, nearestDistance
end

local function ballDrift(part)
    local reached, Knit = pcall(require, ReplicatedStorage.Packages.Knit)
    if reached then
        local found, controller = pcall(Knit.GetController, "BallController")
        if found and type(controller) == "table" and type(controller.ActiveBalls) == "table" then
            for _, record in pairs(controller.ActiveBalls) do
                local model = record.Ball
                if model and model.Parent and model:IsAncestorOf(part) and typeof(record.Velocity) == "Vector3" then
                    return record.Velocity
                end
            end
        end
    end
    local now = os.clock()
    local spot, when = Receive.spot, Receive.when
    local same = Receive.part == part
    Receive.part, Receive.spot, Receive.when = part, part.Position, now
    if same and spot and now > when then
        return (part.Position - spot) / (now - when)
    end
    return Vector3.zero
end

local handlersCache = nil
local function getHandlers()
    if handlersCache == nil then
        local ok, handlers = pcall(function()
            return require(game:GetService("ReplicatedFirst").Controllers.GameController.Handlers)
        end)
        handlersCache = ok and handlers or false
    end
    return handlersCache or nil
end

local function autoReceive()
    if not autoReceiveEnabled then return end
    if not isOnGround() then return end
    local character = LocalPlayer.Character
    local rootPart = character and character:FindFirstChild("HumanoidRootPart")
    if not rootPart then return end

    local now = os.clock()
    if now - Receive.stamp < Receive.gap then return end

    local ball = getNearestBall()
    if not ball then return end

    local offset = ball.Position - rootPart.Position
    local drift = ballDrift(ball) - rootPart.AssemblyLinearVelocity
    local pull = Vector3.new(0, -Workspace.Gravity, 0)

    local closest = offset.Magnitude
    for step = 1, 12 do
        local moment = step / 12 * Receive.lead
        local reach = (offset + drift * moment + pull * (0.5 * moment * moment)).Magnitude
        if reach < closest then
            closest = reach
        end
    end

    if closest > Receive.range then return end

    local handlers = getHandlers()
    if handlers and type(handlers) == "table" and handlers.States then
        local states = handlers.States
        if states.IsBusy:get() or states.IsServing:get() then
            return
        end
    end

    if firesignal then
        firesignal(doMove.OnClientEvent, "Set", false, false)
        Receive.stamp = now
    end
end

track(RunService.Heartbeat:Connect(autoReceive))

track(LocalPlayer.CharacterAdded:Connect(function()
    Receive.stamp = 0
    Receive.part = nil
end))


local function enableRedirectSpike()
    redirectSpikeEnabled = true
    if redirectSpikeInstalled then return end
    if not (getrawmetatable and setreadonly and getnamecallmethod) then return end
    local mt = getrawmetatable(game)
    local oldNamecall = mt.__namecall
    setreadonly(mt, false)
    mt.__namecall = function(self, ...)
        local method = getnamecallmethod()
        local args = {...}
        if self == InteractRemote and method == "InvokeServer" then
            local data = args[1]
            if type(data) == "table" and data.Move == "Spike" and redirectSpikeEnabled then
                local dir = Camera.CFrame.LookVector
                data.LookVector = dir
                data.Direction = dir
                if data.MoveDirection then
                    data.MoveDirection = dir
                end
            end
            return oldNamecall(self, ...)
        end
        return oldNamecall(self, ...)
    end
    setreadonly(mt, true)
    redirectSpikeInstalled = true
end

local function disableRedirectSpike()
    redirectSpikeEnabled = false
end

local AutoCorner = {
    enabled = false,
    side = "Auto",
    reach = "All",
}

local function enableSanjuTilt()
    sanjuTiltEnabled = true
    if sanjuTiltInstalled then return end
    if not (getrawmetatable and setreadonly and getnamecallmethod) then return end
    local mt = getrawmetatable(game)
    local oldNamecall = mt.__namecall
    setreadonly(mt, false)
    mt.__namecall = function(self, ...)
        local method = getnamecallmethod()
        local args = {...}
        if self == InteractRemote and method == "InvokeServer" then
            local data = args[1]
            if type(data) == "table" and data.Move == "Spike" and sanjuTiltEnabled then
                if data.TiltDirection and data.LookVector then
                    local tiltDir = data.TiltDirection
                    if math.abs(tiltDir.X) > 0.01 or math.abs(tiltDir.Z) > 0.01 then
                        local lookVec = data.LookVector
                        local bend = Vector3.new(tiltDir.X, 0, tiltDir.Z)
                        data.LookVector = Vector3.new(
                            lookVec.X + bend.X * 0.3,
                            lookVec.Y,
                            lookVec.Z + bend.Z * 0.3
                        ).Unit
                        data.TiltDirection = Vector3.new(
                            tiltDir.X * 1.35,
                            tiltDir.Y,
                            tiltDir.Z * 1.35
                        )
                    end
                end
            end
            return oldNamecall(self, ...)
        end
        return oldNamecall(self, ...)
    end
    setreadonly(mt, true)
    sanjuTiltInstalled = true
end

local function disableSanjuTilt()
    sanjuTiltEnabled = false
end

AutoCorner.physics = function()
    local reached, module = pcall(require, ReplicatedStorage.Common.Physics)
    return reached and module or nil
end

AutoCorner.bounds = function()
    local physics = AutoCorner.physics()
    if physics and physics._getCourtlines then
        local found, lines = pcall(physics._getCourtlines)
        if found and lines and lines:IsA("BasePart") then
            return lines.Position, lines.Size * 0.5, lines.Position.Y
        end
    end
    local map = Workspace:FindFirstChild("Map")
    local court = map and map:FindFirstChild("Court")
    if court then
        return court.Position, court.Size * 0.5 - Vector3.new(1, 0, 1), court.Position.Y + court.Size.Y * 0.5
    end
    return nil
end

AutoCorner.trackBall = function(ball, before, elapsed)
    if elapsed <= 0 then return end
    local drift = ball.Position - before
    AutoCorner.drift = drift / elapsed
end

AutoCorner.origin = function()
    local ball = getNearestBall()
    local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not ball then
        return root and root.Position or Vector3.zero
    end

    local drift = AutoCorner.drift
    if not root or typeof(drift) ~= "Vector3" or drift.Magnitude < 1 then
        return ball.Position
    end

    local gap = ball.Position - root.Position
    local closing = drift - root.AssemblyLinearVelocity
    local speed = closing:Dot(closing)
    if speed < 1 then
        return ball.Position
    end

    local reach = math.clamp(-gap:Dot(closing) / speed, 0, 0.45)
    return ball.Position + drift * reach
end

local function cornerPoint()
    local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    local centre, half, surfaceY = AutoCorner.bounds()
    if not root or not centre then return nil end

    local halfX = math.max(half.X - 2, 1)
    local halfZ = math.max(half.Z - 2, 1)

    local map = Workspace:FindFirstChild("Map")
    local collide = map and map:FindFirstChild("BallCollideOnly")
    local net = collide and collide:FindFirstChild("Net")
    local netZ = net and net.Position.Z or centre.Z

    local index = LocalPlayer.Team and LocalPlayer.Team:GetAttribute("Index")
    local sign
    if index == 1 then
        sign = 1
    elseif index == 2 then
        sign = -1
    else
        sign = (root.Position.Z < netZ) and 1 or -1
    end

    local deepZ = centre.Z + sign * halfZ
    local leftX = centre.X + sign * halfX
    local rightX = centre.X - sign * halfX

    local pivot = AutoCorner.origin()
    local attackLine = half.Z / 3
    local standoff = math.abs(root.Position.Z - netZ)
    local hugging = 1 - math.clamp(standoff / attackLine, 0, 1)
    AutoCorner.lean = hugging

    local shortZ = centre.Z + sign * halfZ * 0.3
    local reach = AutoCorner.reach
    local wantsNear = reach == "Nearest" or (reach ~= "Back" and hugging > 0)

    local side = AutoCorner.side
    if side == "Left" then
        return Vector3.new(leftX, surfaceY, wantsNear and shortZ or deepZ)
    elseif side == "Right" then
        return Vector3.new(rightX, surfaceY, wantsNear and shortZ or deepZ)
    end

    local corners = {}
    if reach ~= "Nearest" then
        corners[#corners + 1] = { at = Vector3.new(leftX, surfaceY, deepZ), reward = 0 }
        corners[#corners + 1] = { at = Vector3.new(rightX, surfaceY, deepZ), reward = 0 }
    end
    if wantsNear then
        corners[#corners + 1] = { at = Vector3.new(leftX, surfaceY, shortZ), reward = 0.45 * hugging }
        corners[#corners + 1] = { at = Vector3.new(rightX, surfaceY, shortZ), reward = 0.45 * hugging }
    end

    local eye = Workspace.CurrentCamera or Camera
    local heading = eye and eye.CFrame.LookVector or root.CFrame.LookVector
    heading = Vector3.new(heading.X, 0, heading.Z)
    if heading.Magnitude < 0.01 then
        return corners[1].at
    end
    heading = heading.Unit

    local physics = AutoCorner.physics()
    local bounds = physics and physics._getCourtlines and physics._getCourtlines()

    local guards = {}
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and (not LocalPlayer.Team or player.Team ~= LocalPlayer.Team) then
            local guardRoot = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
            if guardRoot then
                guards[#guards + 1] = Vector3.new(guardRoot.Position.X, surfaceY, guardRoot.Position.Z)
            end
        end
    end

    local aligned = {}
    for _, corner in ipairs(corners) do
        local legal = true
        if bounds and physics.isPositionInCourt then
            local ok, inside = pcall(physics.isPositionInCourt, corner.at, bounds, 0, nil)
            legal = not ok or inside
        end
        if legal then
            local line = Vector3.new(corner.at.X - pivot.X, 0, corner.at.Z - pivot.Z)
            if line.Magnitude > 0.01 then
                local dot = line.Unit:Dot(heading)
                aligned[#aligned + 1] = { spot = corner.at, dot = dot, reward = corner.reward }
            end
        end
    end
    if #aligned == 0 then return corners[1].at end

    local pick
    for _, entry in ipairs(aligned) do
        if not pick or entry.dot > pick.dot then pick = entry end
    end
    local wanted = pick.spot.X >= centre.X

    local best, bestScore
    for _, entry in ipairs(aligned) do
        if (entry.spot.X >= centre.X) == wanted then
            local nearest = 60
            for _, guard in ipairs(guards) do
                local gap = (guard - entry.spot).Magnitude
                if gap < nearest then nearest = gap end
            end
            local score = math.min(nearest, 45) / 45 + entry.reward
            if not bestScore or score > bestScore then
                bestScore = score
                best = entry.spot
            end
        end
    end
    return best or pick.spot
end

AutoCorner.facing = function()
    local spot = cornerPoint()
    if not spot then return nil end
    local pivot = AutoCorner.origin()
    local flat = Vector3.new(spot.X - pivot.X, 0, spot.Z - pivot.Z)

    local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if root then
        local map = Workspace:FindFirstChild("Map")
        local collide = map and map:FindFirstChild("BallCollideOnly")
        local net = collide and collide:FindFirstChild("Net")
        local netZ = net and net.Position.Z
        if netZ then
            local ownSide = (root.Position.Z > netZ) and 1 or -1
            if flat.Z * ownSide >= 0 then
                flat = Vector3.new(spot.X - root.Position.X, 0, spot.Z - root.Position.Z)
            end
            if flat.Z * ownSide >= 0 then
                flat = Vector3.new(flat.X, 0, -ownSide * math.max(math.abs(flat.Z), 1))
            end
        end
    end

    if flat.Magnitude < 0.01 then return nil end
    return flat.Unit
end

AutoCorner.installAim = function()
    if AutoCorner.aimed then return end
    if not (getrawmetatable and setreadonly and getnamecallmethod) then return end
    local mt = getrawmetatable(game)
    local oldNamecall = mt.__namecall
    setreadonly(mt, false)
    mt.__namecall = function(self, ...)
        local method = getnamecallmethod()
        if self == InteractRemote and method == "InvokeServer" then
            local data = (...)
            if AutoCorner.enabled and type(data) == "table" and (data.Move == "Spike" or data.Move == "ServeSpike") then
                local steer = AutoCorner.steer
                if typeof(steer) == "Vector3" then
                    local flat = Vector3.new(steer.X, 0, steer.Z)
                    if flat.Magnitude > 0.01 then
                        flat = flat.Unit
                        local aim = (flat - Vector3.new(0, 0.35, 0)).Unit
                        data.LookVector = aim
                        data.Direction = aim
                    end
                end
            end
            return oldNamecall(self, ...)
        end
        return oldNamecall(self, ...)
    end
    setreadonly(mt, true)
    AutoCorner.aimed = true
end

local function enableMaxCharge()
    maxChargeEnabled = true
    if maxChargeHookActive then return end
    if not (getrawmetatable and setreadonly and getnamecallmethod) then return end
    mtMaxCharge = getrawmetatable(game)
    oldNamecallMaxCharge = mtMaxCharge.__namecall
    setreadonly(mtMaxCharge, false)
    mtMaxCharge.__namecall = function(self, ...)
        local method = getnamecallmethod()
        local args = {...}
        if self == InteractRemote and method == "InvokeServer" then
            local data = args[1]
            if type(data) == "table" and data.Move == "Spike" and maxChargeEnabled then
                data.Charge = 1.0
                data.SpecialCharge = 1.0
            end
            return oldNamecallMaxCharge(self, ...)
        end
        return oldNamecallMaxCharge(self, ...)
    end
    setreadonly(mtMaxCharge, true)
    maxChargeHookActive = true
end

local function disableMaxCharge()
    maxChargeEnabled = false
end

local Hush = {
    active = false,
    links = {},
    damped = {},
    paused = {},
    loud = {
        [Enum.AnimationPriority.Action] = true,
        [Enum.AnimationPriority.Action2] = true,
        [Enum.AnimationPriority.Action3] = true,
        [Enum.AnimationPriority.Action4] = true,
    },
}

Hush.gag = function(signal)
    if type(getconnections) ~= "function" then return end
    local listed, cons = pcall(getconnections, signal)
    if not listed or type(cons) ~= "table" then return end
    for _, con in ipairs(cons) do
        pcall(function()
            if con.Enabled ~= false then
                con:Disable()
                Hush.paused[#Hush.paused + 1] = con
            end
        end)
    end
end

Hush.quiet = function(inst)
    if not inst:IsA("Sound") then return end
    if inst.Volume == 0 then
        pcall(function() inst:Stop() end)
        return
    end
    Hush.damped[#Hush.damped + 1] = { inst = inst, level = inst.Volume }
    pcall(function()
        inst.Volume = 0
        inst:Stop()
    end)
end

Hush.start = function()
    if Hush.active then return end
    Hush.active = true

    Hush.gag(EffectsRemote.OnClientEvent)
    Hush.gag(GameEffectRemote.OnClientEvent)

    Hush.animUntil = os.clock() + 0.2
    local character = LocalPlayer.Character
    local animator = character and character:FindFirstChildWhichIsA("Animator", true)
    if animator then
        for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
            if Hush.loud[track.Priority] then
                pcall(track.Stop, track, 0)
            end
        end
        Hush.links[#Hush.links + 1] = animator.AnimationPlayed:Connect(function(track)
            if not Hush.active or os.clock() > Hush.animUntil then return end
            if Hush.loud[track.Priority] then
                pcall(track.Stop, track, 0)
            end
        end)
    end

    for _, root in ipairs({ Workspace, game:GetService("SoundService"), character }) do
        if root then
            Hush.links[#Hush.links + 1] = root.DescendantAdded:Connect(function(inst)
                if Hush.active then
                    Hush.quiet(inst)
                end
            end)
        end
    end
end

Hush.stop = function()
    if not Hush.active then return end
    Hush.active = false
    for _, link in ipairs(Hush.links) do
        pcall(function() link:Disconnect() end)
    end
    Hush.links = {}
    for _, con in ipairs(Hush.paused) do
        pcall(function() con:Enable() end)
    end
    Hush.paused = {}
    for _, record in ipairs(Hush.damped) do
        if record.inst.Parent then
            pcall(function() record.inst.Volume = record.level end)
        end
    end
    Hush.damped = {}
end

local function enemyAim()
    local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not root then return nil end
    local centre, half, surfaceY = AutoCorner.bounds()
    if not centre then return nil end

    local map = Workspace:FindFirstChild("Map")
    local collide = map and map:FindFirstChild("BallCollideOnly")
    local net = collide and collide:FindFirstChild("Net")
    local netZ = net and net.Position.Z or centre.Z
    local netTop = net and (net.Position.Y + net.Size.Y * 0.5) or surfaceY

    local index = LocalPlayer.Team and LocalPlayer.Team:GetAttribute("Index")
    local sign
    if index == 1 then
        sign = 1
    elseif index == 2 then
        sign = -1
    else
        sign = (root.Position.Z < netZ) and 1 or -1
    end

    local ball = getNearestBall()
    local origin = ball and ball.Position or (root.Position + Vector3.new(0, 6, 0))
    local headroom = origin.Y - netTop
    local standoff = math.max(math.abs(netZ - origin.Z), 2)
    local drop = math.clamp(0.45 * headroom / standoff, -0.05, 0.30)

    local halfZ = math.max(half.Z - 2, 1)
    local target = Vector3.new(centre.X + (origin.X - centre.X) * 0.25, surfaceY, centre.Z + sign * halfZ * 0.55)

    local flat = Vector3.new(target.X - origin.X, 0, target.Z - origin.Z)
    if flat.Magnitude < 0.01 then return nil end
    return (flat.Unit - Vector3.new(0, drop, 0)).Unit
end

local Silent = { steer = nil, expiry = 0, hooked = false }

Silent.install = function()
    if Silent.hooked then return end
    if not (getrawmetatable and setreadonly and getnamecallmethod) then return end
    local mt = getrawmetatable(game)
    local oldNamecall = mt.__namecall
    setreadonly(mt, false)
    mt.__namecall = function(self, ...)
        local method = getnamecallmethod()
        if self == InteractRemote and method == "InvokeServer" then
            local data = (...)
            local steer = Silent.steer
            if type(data) == "table" and typeof(steer) == "Vector3" and os.clock() < Silent.expiry then
                if data.Move == "Spike" or data.Move == "ServeSpike" then
                    data.LookVector = steer
                    data.Direction = steer
                    local ground = Vector3.new(steer.X, 0, steer.Z)
                    if typeof(data.TiltDirection) == "Vector3" and ground.Magnitude > 0.01 then
                        local power = Vector3.new(data.TiltDirection.X, 0, data.TiltDirection.Z).Magnitude
                        if power > 0.05 then
                            local lean = ground.Unit * power
                            data.TiltDirection = Vector3.new(lean.X, data.TiltDirection.Y, lean.Z)
                        end
                    end
                end
            end
            return oldNamecall(self, ...)
        end
        return oldNamecall(self, ...)
    end
    setreadonly(mt, true)
    Silent.hooked = true
end

local function fireNewSpike()
    if not newSilentSpikeEnabled then return end
    if not firesignal then return end
    local newRemote = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.BallService.RE.DoMove
    Hush.start()
    local hadHitbox = hitboxEnabled
    hitboxEnabled = true
    updateHitboxes(300.0)
    local dir = enemyAim() or Camera.CFrame.LookVector
    Silent.steer = dir
    Silent.expiry = os.clock() + 0.8
    Silent.install()
    firesignal(newRemote.OnClientEvent, "Spike", false, false, dir)
    task.spawn(function()
        task.wait(0.3)
        hitboxEnabled = hadHitbox
        if hadHitbox then
            updateHitboxes(hitboxScale)
        else
            removeHitboxes()
        end
        Hush.stop()
    end)
end

local function createNewSpikeButton()
    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = MARK
    hidegui(screenGui)
    screenGui.ResetOnSpawn = false
    newSpikeButton = Instance.new("TextButton")
    newSpikeButton.Size = UDim2.new(0, 50, 0, 50)
    newSpikeButton.Position = UDim2.new(0.5, -25, 0.85, -25)
    newSpikeButton.BackgroundColor3 = Color3.fromRGB(255, 165, 0)
    newSpikeButton.Text = "Spike"
    newSpikeButton.TextColor3 = Color3.fromRGB(255, 255, 255)
    newSpikeButton.TextScaled = true
    newSpikeButton.Font = Enum.Font.GothamMedium
    newSpikeButton.Parent = screenGui
    newSpikeButton.BackgroundTransparency = 0.2
    newSpikeButton.BorderSizePixel = 0
    newSpikeButton.Selectable = false
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = newSpikeButton
    local dragging = false
    local dragStart = nil
    local startPos = nil
    newSpikeButton.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = newSpikeButton.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                end
            end)
        end
    end)
    newSpikeButton.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            newSpikeButton.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end)
    newSpikeButton.MouseButton1Click:Connect(function()
        fireNewSpike()
    end)
    newSpikeButton.Visible = false
    return newSpikeButton
end

newSpikeButton = createNewSpikeButton()

local function enableDesync()
    if desyncConnection then return end
    local doMove = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.BallService.RE.DoMove
    desyncConnection = UserInputService.JumpRequest:Connect(function()
        if desyncEnabled then
            task.wait(0.03)
            if firesignal then
                firesignal(doMove.OnClientEvent, "Spike", false, false)
            end
        end
    end)
    desyncEnabled = true
end

local function disableDesync()
    if desyncConnection then
        desyncConnection:Disconnect()
        desyncConnection = nil
    end
    desyncEnabled = false
end

track(UserInputService.JumpRequest:Connect(function()
    if not kazanaBlueEnabled and not kazanaWhiteEnabled then
        return
    end
    local character = LocalPlayer.Character
    if not character or not character.PrimaryPart then
        return
    end
    if os.clock() - (seen.__kazanaAt or 0) < 0.35 then
        return
    end
    seen.__kazanaAt = os.clock()

    local white = kazanaWhiteEnabled
    local effectFolder = ReplicatedStorage.Assets:FindFirstChild("Effects")
    local module = effectFolder and effectFolder:FindFirstChild(white and "KazanaWhite" or "KazanaBlue")
    if not module then
        return
    end

    local restore = getthreadidentity and getthreadidentity()
    if setthreadidentity then
        pcall(setthreadidentity, 2)
    end
    pcall(function()
        require(module)(character)
        require(ReplicatedStorage.Tools.Sound).fromName(white and "Kazana_White" or "Kazana_Blue")({})
    end)
    if setthreadidentity and restore then
        pcall(setthreadidentity, restore)
    end
end))

local function playDashEffect(direction)
    local restore = getthreadidentity and getthreadidentity()
    if setthreadidentity then
        pcall(setthreadidentity, 2)
    end
    pcall(function()
        local Effect = require(ReplicatedStorage.Content.Effect)
        Effect:Play("KuraiDashFX")({
            Player = LocalPlayer,
            Direction = direction,
        })
    end)
    if setthreadidentity and restore then
        pcall(setthreadidentity, restore)
    end
end

local function akariDash()
    if not akariDashEnabled then return end
    local character = LocalPlayer.Character
    if not character then return end
    local hrp = character:FindFirstChild("HumanoidRootPart")
    if not hrp then return end
    local direction, distance = nil, 10
    local ball = getNearestBall()
    if ball then
        local flat = Vector3.new(ball.Position.X - hrp.Position.X, 0, ball.Position.Z - hrp.Position.Z)
        if flat.Magnitude > 0.01 then
            direction = flat.Unit
            distance = math.clamp(flat.Magnitude - 1, 0, 16)
        end
    end
    if not direction then
        local forward = Camera.CFrame.LookVector
        direction = Vector3.new(forward.X, 0, forward.Z).Unit
    end
    playDashEffect(direction)
    local tween = game:GetService("TweenService"):Create(hrp, TweenInfo.new(0.2, Enum.EasingStyle.Linear), {
        CFrame = CFrame.new(hrp.Position + (direction * distance)) * CFrame.Angles(0, math.rad(hrp.Orientation.Y), 0)
    })
    tween:Play()
end

local function createDashButton()
    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = MARK
    hidegui(screenGui)
    screenGui.ResetOnSpawn = false
    dashButton = Instance.new("TextButton")
    dashButton.Size = UDim2.new(0, 50, 0, 50)
    dashButton.Position = UDim2.new(0.15, -25, 0.8, -25)
    dashButton.BackgroundColor3 = Color3.fromRGB(255, 200, 0)
    dashButton.Text = "⚡"
    dashButton.TextColor3 = Color3.fromRGB(255, 255, 255)
    dashButton.TextScaled = true
    dashButton.Font = Enum.Font.GothamMedium
    dashButton.Parent = screenGui
    dashButton.BackgroundTransparency = 0.2
    dashButton.BorderSizePixel = 0
    dashButton.Selectable = false
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = dashButton
    local dragging = false
    local dragStart = nil
    local startPos = nil
    dashButton.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = dashButton.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                end
            end)
        end
    end)
    dashButton.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            dashButton.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end)
    dashButton.MouseButton1Click:Connect(akariDash)
    dashButton.Visible = false
    return dashButton
end

createDashButton()

local function stopBall()
    if not BallService then return end
    local ballId = getBallId()
    if not ballId then return end
    local lookVector = Vector3.new(0, -1, 0)
    local Interact = BallService.RF.Interact
    if Interact then
        Interact:InvokeServer({
            ["Charge"] = 1,
            ["Move"] = "Block",
            ["SpecialCharge"] = 0,
            ["TiltDirection"] = Vector3.new(-0.1260179579257965, 1, 0.992027997970581),
            ["LookVector"] = lookVector,
            ["MoveDirection"] = Vector3.new(0, 0, 0),
            ["ClientCanRunSpecial"] = false,
            ["From"] = "Client",
            ["BallId"] = ballId,
            ["Timestamp"] = tick(),
            ["CustomClient"] = {},
        })
    end
end

local function createStopBallButton()
    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = MARK
    hidegui(screenGui)
    screenGui.ResetOnSpawn = false
    stopBallButton = Instance.new("TextButton")
    stopBallButton.Size = UDim2.new(0, 50, 0, 50)
    stopBallButton.Position = UDim2.new(0.35, -25, 0.8, -25)
    stopBallButton.BackgroundColor3 = Color3.fromRGB(255, 50, 50)
    stopBallButton.Text = "Stop"
    stopBallButton.TextColor3 = Color3.fromRGB(255, 255, 255)
    stopBallButton.TextScaled = true
    stopBallButton.Font = Enum.Font.GothamMedium
    stopBallButton.Parent = screenGui
    stopBallButton.BackgroundTransparency = 0.2
    stopBallButton.BorderSizePixel = 0
    stopBallButton.Selectable = false
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = stopBallButton
    local dragging = false
    local dragStart = nil
    local startPos = nil
    stopBallButton.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = stopBallButton.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                end
            end)
        end
    end)
    stopBallButton.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            stopBallButton.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end)
    stopBallButton.MouseButton1Click:Connect(function()
        stopBall()
    end)
    stopBallButton.Visible = stopBallVisible
    return stopBallButton
end

local AutoCounter = (function()
    local ReplicatedFirst = game:GetService("ReplicatedFirst")

    local state = {
        enabled = false,
        move = "Auto",
        netRange = 9,
        lateral = 14,
        reach = 16,
        delay = 0.05,
        cooldown = 0.5,
        autoJump = true,
    }

    local handlers = nil
    local controller = nil
    local firing = false
    local lastFire = 0

    local function elevate(fn)
        local restore = getthreadidentity and getthreadidentity()
        if setthreadidentity then
            pcall(setthreadidentity, 2)
        end
        local ok = pcall(fn)
        if setthreadidentity and restore then
            pcall(setthreadidentity, restore)
        end
        return ok
    end

    local function bind()
        if handlers and controller then return true end
        elevate(function()
            handlers = require(ReplicatedFirst.Controllers.GameController.Handlers)
            controller = require(ReplicatedStorage.Packages.Knit).GetController("GameController")
        end)
        return handlers ~= nil and controller ~= nil
    end

    local function getNet()
        local tagged = CollectionService:GetTagged("Net")[1]
        if tagged and tagged:IsA("BasePart") then
            return tagged
        end
        local map = Workspace:FindFirstChild("Map")
        local collide = map and map:FindFirstChild("BallCollideOnly")
        return collide and collide:FindFirstChild("Net")
    end

    local function ownSide(root, netZ)
        local team = LocalPlayer.Team
        local index = team and team:GetAttribute("Index")
        if index == 1 then return -1 end
        if index == 2 then return 1 end
        return (root.Position.Z >= netZ) and 1 or -1
    end

    local function findThreat(root, net)
        local netZ = net.Position.Z
        local netTop = net.Position.Y + net.Size.Y * 0.5
        local side = ownSide(root, netZ)

        local myGap = (root.Position.Z - netZ) * side
        if myGap < 0 or myGap > state.netRange then return nil end

        local ball = getNearestBall()
        if not ball then return nil end
        if ball.Position.Y < netTop - 3 then return nil end
        if math.abs(ball.Position.Z - netZ) > state.netRange + 6 then return nil end
        if math.abs(ball.Position.X - root.Position.X) > state.lateral then return nil end

        local myTeam = LocalPlayer.Team
        for _, player in ipairs(Players:GetPlayers()) do
            local hostile = player ~= LocalPlayer and (myTeam == nil or player.Team ~= myTeam)
            if hostile then
                local character = player.Character
                local enemyRoot = character and character:FindFirstChild("HumanoidRootPart")
                if enemyRoot and character:GetAttribute("Jumping") then
                    local enemyGap = (enemyRoot.Position.Z - netZ) * side
                    if enemyGap < 0 and -enemyGap <= state.netRange + 4
                        and (ball.Position - enemyRoot.Position).Magnitude <= state.reach
                        and math.abs(enemyRoot.Position.X - root.Position.X) <= state.lateral then
                        return ball, netZ, side
                    end
                end
            end
        end
        return nil
    end

    local function pickMove(ball, netZ, side)
        if state.move ~= "Auto" then return state.move end
        if (ball.Position.Z - netZ) * side > 0 then return "Spike" end
        return "Block"
    end

    local function fire(move)
        if not bind() then return end
        local states = handlers.States
        if states.IsBusy:get() or states.IsStunned:get() or states.IsServing:get() then return end
        if not states.IsPlaying:get() then return end
        if ReplicatedStorage:GetAttribute("ServedByTeam") then return end

        firing = true
        task.spawn(function()
            pcall(function()
                if state.autoJump and not states.IsJumping:get() then
                    elevate(function() controller:PerformJump() end)
                end
                if state.delay > 0 then
                    task.wait(state.delay)
                end
                elevate(function()
                    controller:DoMove({
                        ActionName = move,
                        IsAerial = true,
                        InputState = Enum.UserInputState.Begin,
                        Metadata = {},
                    })
                end)
            end)
            lastFire = os.clock()
            firing = false
        end)
    end

    local function step()
        if not state.enabled or firing then return end
        if os.clock() - lastFire < state.cooldown then return end
        local character = LocalPlayer.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        if not root then return end
        local net = getNet()
        if not net then return end
        local ball, netZ, side = findThreat(root, net)
        if not ball then return end
        fire(pickMove(ball, netZ, side))
    end

    track(RunService.Heartbeat:Connect(step))

    return { state = state }
end)()

local function getNearestTeammate()
    local nearest = nil
    local shortestDistance = math.huge
    local playerRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not playerRoot then return nil end
    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer and player.Team == LocalPlayer.Team then
            local character = player.Character
            if character then
                local rootPart = character:FindFirstChild("HumanoidRootPart")
                if rootPart then
                    local distance = (rootPart.Position - playerRoot.Position).Magnitude
                    if distance < shortestDistance then
                        shortestDistance = distance
                        nearest = player
                    end
                end
            end
        end
    end
    return nearest
end

local function aim()
    if not BallService then return end
    local ballId = getBallId()
    if not ballId then return end
    local nearestTeammate = getNearestTeammate()
    if not nearestTeammate then return end
    local targetRoot = nearestTeammate.Character:FindFirstChild("HumanoidRootPart")
    local playerRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not targetRoot or not playerRoot then return end
    local direction = (targetRoot.Position - playerRoot.Position).Unit
    local tiltDir = Vector3.new(direction.X, 1, direction.Z)
    local lookVec = Vector3.new(direction.X, 0, direction.Z)
    if lookVec.Magnitude > 0 then
        lookVec = lookVec.Unit
    else
        lookVec = Vector3.new(0.17569558322429657, 9.214759444375886e-08, -0.9844445586204529)
    end
    local Interact = BallService.RF.Interact
    if Interact then
        Interact:InvokeServer({
            ["Charge"] = 1,
            ["Move"] = "JumpSet",
            ["SpecialCharge"] = 0.9999996364706223,
            ["TiltDirection"] = tiltDir,
            ["LookVector"] = lookVec,
            ["MoveDirection"] = Vector3.new(0, 0, 0),
            ["ClientCanRunSpecial"] = false,
            ["From"] = "Client",
            ["Timestamp"] = tick(),
            ["BallId"] = ballId,
            ["CustomClient"] = {},
        })
    end
end

local function createAimButton()
    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = MARK
    hidegui(screenGui)
    screenGui.ResetOnSpawn = false
    aimButton = Instance.new("TextButton")
    aimButton.Size = UDim2.new(0, 50, 0, 50)
    aimButton.Position = UDim2.new(0.65, -25, 0.8, -25)
    aimButton.BackgroundColor3 = Color3.fromRGB(50, 150, 255)
    aimButton.Text = "Aim"
    aimButton.TextColor3 = Color3.fromRGB(255, 255, 255)
    aimButton.TextScaled = true
    aimButton.Font = Enum.Font.GothamMedium
    aimButton.Parent = screenGui
    aimButton.BackgroundTransparency = 0.2
    aimButton.BorderSizePixel = 0
    aimButton.Selectable = false
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = aimButton
    local dragging = false
    local dragStart = nil
    local startPos = nil
    aimButton.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = aimButton.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                end
            end)
        end
    end)
    aimButton.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            aimButton.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end)
    aimButton.MouseButton1Click:Connect(function()
        aim()
    end)
    aimButton.Visible = aimVisible
    return aimButton
end

track(RunService.RenderStepped:Connect(function()
    if not airMovement then
        if bodyVelocity then
            bodyVelocity:Destroy()
            bodyVelocity = nil
        end
        return
    end

    local character = LocalPlayer.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if not humanoid or not root then
        return
    end

    if not bodyVelocity or bodyVelocity.Parent ~= root then
        if bodyVelocity then
            bodyVelocity:Destroy()
        end
        bodyVelocity = Instance.new("BodyVelocity")
        bodyVelocity.Name = MARK
        bodyVelocity.MaxForce = Vector3.zero
        bodyVelocity.Velocity = Vector3.zero
        bodyVelocity.P = 12500
        bodyVelocity.Parent = root
    end

    local direction = humanoid.MoveDirection
    if direction.Magnitude == 0 then
        if seen.__controls == nil then
            local reached, controls = pcall(function()
                return require(LocalPlayer.PlayerScripts.PlayerModule):GetControls()
            end)
            seen.__controls = (reached and controls) or false
        end
        if seen.__controls then
            local read, raw = pcall(seen.__controls.GetMoveVector, seen.__controls)
            if read and typeof(raw) == "Vector3" and raw.Magnitude > 0 then
                local camera = Workspace.CurrentCamera
                if camera then
                    raw = camera.CFrame:VectorToWorldSpace(raw)
                end
                direction = Vector3.new(raw.X, 0, raw.Z)
            end
        end
    end

    if humanoid.FloorMaterial == Enum.Material.Air and direction.Magnitude > 0 then
        bodyVelocity.MaxForce = Vector3.new(math.huge, 0, math.huge)
        bodyVelocity.Velocity = direction.Unit * airMovementSpeed
    else
        bodyVelocity.MaxForce = Vector3.zero
        bodyVelocity.Velocity = Vector3.zero
    end
end))
local function isEnemy(player)
    if player == LocalPlayer then return false end
    if not player.Team or not LocalPlayer.Team then return false end
    return player.Team ~= LocalPlayer.Team
end

local function applyESP(player)
    local existing = espHighlights[player]
    if existing and existing.Parent then return end
    if not player.Character then return end
    local tone = Color3.fromRGB(255, 72, 72)
    local highlight = Instance.new("Highlight")
    highlight.Name = MARK
    highlight.Adornee = player.Character
    highlight.FillColor = tone
    highlight.FillTransparency = 0.72
    highlight.OutlineTransparency = 0
    highlight.OutlineColor = tone
    highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    highlight.Parent = player.Character
    espHighlights[player] = highlight
end

local function removeESP(player)
    local current = espHighlights[player]
    if current then
        pcall(function() current:Destroy() end)
        espHighlights[player] = nil
    end
end

local function updateESPJump()
    for _, player in ipairs(Players:GetPlayers()) do
        local character = player.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if espJumpEnabled and player ~= LocalPlayer and humanoid and isEnemy(player) then
            local state = humanoid:GetState()
            if state == Enum.HumanoidStateType.Jumping or state == Enum.HumanoidStateType.Freefall then
                applyESP(player)
            else
                removeESP(player)
            end
        else
            removeESP(player)
        end
    end
end

track(RunService.Heartbeat:Connect(updateESPJump))
track(Players.PlayerRemoving:Connect(removeESP))

local function enableMaxServe()
    maxServeEnabled = true
    if maxServeHookActive then return end
    if not (getrawmetatable and setreadonly and getnamecallmethod) then return end
    mtMaxServe = getrawmetatable(game)
    oldNamecallMaxServe = mtMaxServe.__namecall
    setreadonly(mtMaxServe, false)
    mtMaxServe.__namecall = function(self, ...)
        local method = getnamecallmethod()
        local args = {...}
        if self == Serve and method == "InvokeServer" and maxServeEnabled then
            args[2] = 5
            return oldNamecallMaxServe(self, table.unpack(args))
        end
        return oldNamecallMaxServe(self, ...)
    end
    setreadonly(mtMaxServe, true)
    maxServeHookActive = true
end

local function disableMaxServe()
    maxServeEnabled = false
end

local function leadFeetSlam()
    if not leadFeetEnabled then return end
    local character = LocalPlayer.Character
    if not character or not character.PrimaryPart then return end
    local root = character.PrimaryPart
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    if not humanoid or humanoid.Health <= 0 then return end

    local tuning = { Acceleration = -10000, TerminalVelocity = -300, Duration = 2 }
    local controller = nil

    local restore = getthreadidentity and getthreadidentity()
    if setthreadidentity then
        pcall(setthreadidentity, 2)
    end
    pcall(function()
        local ability = require(ReplicatedStorage.Content.Ability.LeadFeet)
        if type(ability) == "table" and type(ability.Metadata) == "table" then
            tuning = ability.Metadata
        end
        controller = require(ReplicatedStorage.Packages.Knit).GetController("GameController")
        if controller then
            controller.IsBusy:set(false)
        end
        require(ReplicatedStorage.Content.Effect):Play("LeadFeetFX")({ Player = LocalPlayer })
        require(game:GetService("ReplicatedFirst").Controllers.GameController.Actions.Move.Jump).stop()
        if controller then
            controller.IsBusy:set(true)
        end
    end)
    if setthreadidentity and restore then
        pcall(setthreadidentity, restore)
    end

    if leadFeetLink then
        leadFeetLink:Disconnect()
        leadFeetLink = nil
    end

    local expiry = os.clock() + (tuning.Duration or 2)
    leadFeetLink = RunService.Heartbeat:Connect(function(delta)
        if not root.Parent or humanoid.FloorMaterial ~= Enum.Material.Air or os.clock() >= expiry then
            if controller then
                controller.IsBusy:set(false)
            end
            if leadFeetLink then
                leadFeetLink:Disconnect()
                leadFeetLink = nil
            end
            return
        end
        local velocity = root.AssemblyLinearVelocity
        local drop = math.max(velocity.Y + (tuning.Acceleration or -10000) * delta, tuning.TerminalVelocity or -300)
        root.AssemblyLinearVelocity = Vector3.new(velocity.X, drop, velocity.Z)
    end)
end

local function createLeadFeetButton()
    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = MARK
    hidegui(screenGui)
    screenGui.ResetOnSpawn = false
    leadFeetButton = Instance.new("TextButton")
    leadFeetButton.Size = UDim2.new(0, 50, 0, 50)
    leadFeetButton.Position = UDim2.new(0.25, -25, 0.8, -25)
    leadFeetButton.BackgroundColor3 = Color3.fromRGB(0, 255, 200)
    leadFeetButton.Text = "LF"
    leadFeetButton.TextColor3 = Color3.fromRGB(255, 255, 255)
    leadFeetButton.TextScaled = true
    leadFeetButton.Font = Enum.Font.GothamMedium
    leadFeetButton.Parent = screenGui
    leadFeetButton.BackgroundTransparency = 0.2
    leadFeetButton.BorderSizePixel = 0
    leadFeetButton.Selectable = false
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = leadFeetButton
    local dragging = false
    local dragStart = nil
    local startPos = nil
    leadFeetButton.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = leadFeetButton.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                end
            end)
        end
    end)
    leadFeetButton.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            leadFeetButton.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end)
    leadFeetButton.MouseButton1Click:Connect(leadFeetSlam)
    leadFeetButton.Visible = false
    return leadFeetButton
end

createLeadFeetButton()

-- Seletores de visuais: nomes reais do jogo e rotulos legiveis.
-- Um unico local (Visuals) para nao estourar o limite de 200 locals do chunk.
local Visuals = {
    jerseyValue = {},
    ballValue = {},
    titleValue = {},
    titleList = {},
    cardValue = {},
    cardList = {},
    selectedTitle = nil,
    titleEnabled = false,
    catalog = nil,
    LEADERBOARD_MODES = { "1v1", "2v2", "3v3", "4v4", "5v5", "6v6" },
    keepMiniAndChaos = false, -- true mantem "MINI 1v1" e "CHAOS 2v2"
}

function Visuals.getCatalog()
    if Visuals.catalog then return Visuals.catalog end
    local catalog = { Jersey = {}, Title = {}, PlayerCard = {}, byName = {} }
    Visuals.catalog = catalog

    local okItem, itemModule = pcall(require, ReplicatedStorage.Content.Item)
    local entities = ReplicatedStorage.Content.Item:FindFirstChild("Entities")
    if not (okItem and type(itemModule) == "table" and type(itemModule.Type) == "table" and entities) then
        return catalog
    end

    local kinds = {
        Jersey = itemModule.Type.Jersey,
        Title = itemModule.Type.Title,
        PlayerCard = itemModule.Type.PlayerCard,
    }
    for _, child in ipairs(entities:GetChildren()) do
        if child:IsA("ModuleScript") then
            local ok, data = pcall(require, child)
            if ok and type(data) == "table" then
                catalog.byName[child.Name] = data
                for kind, typeValue in pairs(kinds) do
                    if typeValue ~= nil and data.Type == typeValue then
                        table.insert(catalog[kind], child.Name)
                    end
                end
            end
        end
    end
    return catalog
end

function Visuals.labelOf(name)
    local catalog = Visuals.catalog
    local data = catalog and catalog.byName[name]
    return tostring((data and (data.DisplayName or data.Name)) or name)
end

-- Retorna a lista para o dropdown e o mapa rotulo -> nome real
function Visuals.buildPicker(names)
    local entries = {}
    for _, name in ipairs(names) do
        table.insert(entries, { value = name, label = Visuals.labelOf(name) })
    end
    table.sort(entries, function(a, b)
        local la, lb = string.lower(a.label), string.lower(b.label)
        if la ~= lb then return la < lb end
        return a.value < b.value
    end)

    local values, valueOf = {}, {}
    for _, entry in ipairs(entries) do
        local label = entry.label
        while valueOf[label] do
            label = label .. " (" .. entry.value .. ")"
        end
        table.insert(values, label)
        valueOf[label] = entry.value
    end
    return values, valueOf
end

function Visuals.labelFor(valueOf, id)
    for label, value in pairs(valueOf) do
        if value == id then return label end
    end
    return nil
end

-- Rankings "Top N" de modo XvX (1v1 a 6v6). Remove so do dropdown, nao do catalogo.
function Visuals.isLeaderboardTitle(label)
    if string.sub(label, 1, 4) ~= "Top " then return false end
    local padded = " " .. label .. " "
    for _, mode in ipairs(Visuals.LEADERBOARD_MODES) do
        if string.find(padded, " " .. mode .. " ", 1, true) then
            if not Visuals.keepMiniAndChaos
                or not (string.find(padded, " MINI ", 1, true) or string.find(padded, " CHAOS ", 1, true)) then
                return true
            end
            return false
        end
    end
    return false
end

function Visuals.loadTitles()
    local catalog = Visuals.getCatalog()
    local kept, removed = {}, 0
    for _, name in ipairs(catalog.Title) do
        if Visuals.isLeaderboardTitle(Visuals.labelOf(name)) then
            removed = removed + 1
        else
            table.insert(kept, name)
        end
    end
    print("SAGEBAIT: titulos de ranking removidos do dropdown: " .. removed)
    Visuals.titleList, Visuals.titleValue = Visuals.buildPicker(kept)
    if #kept > 0 then
        Visuals.selectedTitle = Visuals.titleValue[Visuals.titleList[1]]
    end
    return Visuals.titleList
end

-- Player cards: todos os cards do tipo PlayerCard (inclui os ocultos, a lista e a mesma do catalogo)
function Visuals.loadCards()
    local catalog = Visuals.getCatalog()
    Visuals.cardList, Visuals.cardValue = Visuals.buildPicker(catalog.PlayerCard)
    return Visuals.cardList
end

local function loadJerseys()
    local catalog = Visuals.getCatalog()
    local assets = ReplicatedStorage:FindFirstChild("Assets")
    local folder = assets and assets:FindFirstChild("Jersey")
    local usable, unmatched = {}, {}
    for _, name in ipairs(catalog.Jersey) do
        if folder and folder:FindFirstChild(name) then
            table.insert(usable, name)
        else
            table.insert(unmatched, name)
        end
    end
    if #unmatched > 0 then
        warn("SAGEBAIT: jerseys sem pasta em Assets.Jersey, fora da lista: " .. table.concat(unmatched, ", "))
    end
    if #usable == 0 and folder then
        for _, child in ipairs(folder:GetChildren()) do
            table.insert(usable, child.Name)
        end
    end
    jerseyList, Visuals.jerseyValue = Visuals.buildPicker(usable)
    return jerseyList
end

local function loadBallSkins()
    Visuals.getCatalog()
    local assets = ReplicatedStorage:FindFirstChild("Assets")
    local ballFolder = assets and assets:FindFirstChild("Ball")
    local names, seen = {}, {}
    if ballFolder then
        for _, child in ipairs(ballFolder:GetChildren()) do
            if child:IsA("Model") and not seen[child.Name] then
                seen[child.Name] = true
                table.insert(names, child.Name)
            end
        end
    end
    if #names == 0 then
        names = { "ClassicBall" }
    end
    ballSkinList, Visuals.ballValue = Visuals.buildPicker(names)
    return ballSkinList
end

loadJerseys()
loadBallSkins()
Visuals.loadTitles()
Visuals.loadCards()

local function applyJersey(id)
    local character = LocalPlayer.Character
    if not character or not character:FindFirstChild("UpperTorso") then
        return false
    end

    local jerseyFolder = ReplicatedStorage:FindFirstChild("Assets")
    jerseyFolder = jerseyFolder and jerseyFolder:FindFirstChild("Jersey")
    if not jerseyFolder then
        return false
    end

    if not seen.__jerseyHook then
        seen.__jerseyHook = LocalPlayer.CharacterAdded:Connect(function(character2)
            pickedTeam = nil
            if character2:WaitForChild("UpperTorso", 10) and autoApplyJersey then
                task.wait(1)
                applyJersey(selectedJersey)
            end
        end)
    end

    local function clearWorn()
        for _, child in ipairs(character:GetChildren()) do
            if child.Name == "JerseyFront" or child.Name == "JerseyBack"
                or child.Name == "_jerseyInstances"
                or child:IsA("Clothing") or child:IsA("ShirtGraphic") then
                child:Destroy()
            end
        end
    end

    if not autoApplyJersey then
        local backup = originals[character]
        if backup then
            clearWorn()
            for _, saved in ipairs(backup) do
                local restored = saved:Clone()
                if restored:IsA("SurfaceGui") then
                    restored.Adornee = character:FindFirstChild("UpperTorso")
                end
                restored.Parent = character
            end
            originals[character] = nil
        end
        pickedTeam = nil
        return true
    end

    if not originals[character] then
        local backup = {}
        for _, child in ipairs(character:GetChildren()) do
            if child.Name == "JerseyFront" or child.Name == "JerseyBack"
                or child:IsA("Clothing") or child:IsA("ShirtGraphic") then
                table.insert(backup, child:Clone())
            end
        end
        originals[character] = backup
    end

    local function resolveTeam()
        local worn = character:FindFirstChildOfClass("Shirt")
        if not worn then
            return nil
        end
        for _, asset in ipairs(jerseyFolder:GetChildren()) do
            for _, team in ipairs(asset:GetChildren()) do
                local shirt = team:FindFirstChild("Shirt")
                if shirt and shirt:IsA("Shirt") and shirt.ShirtTemplate == worn.ShirtTemplate then
                    return team.Name
                end
            end
        end
        return nil
    end

    local loaded, Jersey = pcall(require, ReplicatedStorage.Tools.Jersey)
    if not loaded or type(Jersey) ~= "table" or not Jersey.set then
        return false
    end

    pickedTeam = pickedTeam or resolveTeam()

    local applied, err = pcall(Jersey.set, {
        Player = LocalPlayer,
        Character = character,
        Id = id or selectedJersey,
        TeamName = pickedTeam,
    })
    if not applied then
        warn("[SAGEBAIT] jersey apply failed: " .. tostring(err))
        return false
    end

    pickedTeam = pickedTeam or resolveTeam()
    return true
end

local function sweep()
    local ballFolder = ReplicatedStorage:FindFirstChild("Assets")
    ballFolder = ballFolder and ballFolder:FindFirstChild("Ball")
    if not ballFolder then
        return
    end

    local function strip(model)
        local holder = clones[model]
        if holder then
            holder:Destroy()
            clones[model] = nil
        end
        local saved = originals[model]
        if saved then
            for piece, record in pairs(saved) do
                if piece.Parent then
                    pcall(function()
                        piece[record.field] = record.value
                    end)
                end
            end
            originals[model] = nil
        end
    end

    local function skin(model)
        local driver = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart")
        local source = ballFolder:FindFirstChild(selectedBallSkin)
        if not driver or not source then
            return
        end

        strip(model)

        local saved = {}
        local function stash(piece, field, value)
            saved[piece] = { field = field, value = piece[field] }
            piece[field] = value
        end
        for _, piece in ipairs(model:GetDescendants()) do
            if piece:IsA("BasePart") then
                if piece.Name ~= MARK then
                    stash(piece, "Transparency", 1)
                end
            elseif piece:IsA("Decal") or piece:IsA("Texture") then
                stash(piece, "Transparency", 1)
            elseif piece:IsA("Trail") or piece:IsA("ParticleEmitter") or piece:IsA("Beam") or piece:IsA("Light") or piece:IsA("Smoke") or piece:IsA("Fire") or piece:IsA("Sparkles") then
                stash(piece, "Enabled", false)
            end
        end
        originals[model] = saved

        local holder = source:Clone()
        holder.Name = MARK2
        holder.Parent = model
        local pieces = {}
        if holder:IsA("BasePart") then
            pieces[#pieces + 1] = holder
        end
        for _, candidate in ipairs(holder:GetDescendants()) do
            if candidate:IsA("BasePart") then
                pieces[#pieces + 1] = candidate
            end
        end

        local anchor = holder:IsA("Model") and holder.PrimaryPart or nil
        if not anchor then
            local bestScore
            for _, candidate in ipairs(pieces) do
                if candidate:IsA("BasePart") then
                    local vol = candidate.Size.X * candidate.Size.Y * candidate.Size.Z
                    local roundish = math.abs(candidate.Size.X - candidate.Size.Y) < 0.5 and math.abs(candidate.Size.Y - candidate.Size.Z) < 0.5
                    local score = vol
                    if candidate:IsA("Part") and candidate.Shape == Enum.PartType.Ball then
                        score = score * 6
                    elseif roundish then
                        score = score * 3
                    end
                    if not bestScore or score > bestScore then
                        bestScore = score
                        anchor = candidate
                    end
                end
            end
        end
        if anchor then
            local offset = holder:GetPivot():ToObjectSpace(anchor.CFrame)
            holder:PivotTo(driver.CFrame * offset:Inverse())
        else
            holder:PivotTo(driver.CFrame)
        end

        for _, part in ipairs(pieces) do
            part.Anchored = false
            part.CanCollide = false
            part.CanQuery = false
            part.CanTouch = false
            part.Massless = true
            local weld = Instance.new("WeldConstraint")
            weld.Part0 = driver
            weld.Part1 = part
            weld.Parent = part
        end

        clones[model] = holder
    end

    local tracked = {}
    for model in pairs(clones) do
        table.insert(tracked, model)
    end
    for _, model in ipairs(tracked) do
        strip(model)
    end

    if not autoApplyBallSkin then
        return
    end

    for _, model in ipairs(Workspace:GetChildren()) do
        if model:IsA("Model") and model.Name:match("^CLIENT_BALL_") then
            skin(model)
        end
    end

    if not seen.__ballHook then
        seen.__ballHook = Workspace.ChildAdded:Connect(function(child)
            if not autoApplyBallSkin or not child:IsA("Model") or not child.Name:match("^CLIENT_BALL_") then
                return
            end
            task.spawn(function()
                for _ = 1, 40 do
                    if child.PrimaryPart or child:FindFirstChildWhichIsA("BasePart") then
                        break
                    end
                    task.wait(0.05)
                end
                if autoApplyBallSkin and child.Parent then
                    sweep()
                end
            end)
        end)
    end
end

local Kisuki = { enabled = false, hooked = false, charge = 1 }

Kisuki.effect = function(strong)
    local character = LocalPlayer.Character
    if not character or not character.PrimaryPart then return end
    local assets = ReplicatedStorage:FindFirstChild("Assets")
    local effects = assets and assets:FindFirstChild("Effects")
    local module = effects and effects:FindFirstChild("SuperDive")
    if not module then return end

    local restore = getthreadidentity and getthreadidentity()
    if setthreadidentity then
        pcall(setthreadidentity, 2)
    end
    pcall(function()
        task.spawn(require(module), character, { IsStrong = strong })
    end)
    if setthreadidentity and restore then
        pcall(setthreadidentity, restore)
    end
end

Kisuki.install = function()
    if Kisuki.hooked then return end
    local reached, Knit = pcall(require, ReplicatedStorage.Packages.Knit)
    if not reached then return end
    local found, controller = pcall(Knit.GetController, "GameController")
    if not found or type(controller) ~= "table" or type(controller.Dive) ~= "function" then return end

    local passthrough = controller.Dive
    controller.Dive = function(self, params, ...)
        if not Kisuki.enabled then
            return passthrough(self, params, ...)
        end

        local blend = math.clamp(Kisuki.charge, 0, 1)
        local styled, special = pcall(require, ReplicatedStorage.Content.Style.Kimiro.Special)
        local tuning = styled and type(special) == "table" and special.Metadata
        if type(tuning) == "table" then
            params = type(params) == "table" and params or {}
            params.MaxForce = tuning.MaxForce
            params.TimeScale = tuning.TimeScale
            params.StretchSpeedFactor = tuning.StretchSpeedFactor
            params.EasingStyle = tuning.EasingStyle
            params.Debounce = tuning.Debounce
            if not params.Target and typeof(tuning.Power) == "NumberRange" then
                local character = LocalPlayer.Character
                local humanoid = character and character:FindFirstChildOfClass("Humanoid")
                local heading = humanoid and humanoid.MoveDirection or Vector3.zero
                if heading.Magnitude < 0.5 and character then
                    heading = character:GetPivot().LookVector
                end
                heading = Vector3.new(heading.X, 0, heading.Z)
                if heading.Magnitude > 0.01 then
                    local reach = tuning.Power.Min + (tuning.Power.Max - tuning.Power.Min) * blend
                    params.Target = heading.Unit * reach
                end
            end
        end

        local outcome = passthrough(self, params, ...)
        if outcome ~= nil then
            Kisuki.effect(blend >= 0.5)
        end
        return outcome
    end
    Kisuki.hooked = true
end

local Vault = { real = nil, want = {}, slots = {}, stocked = {}, active = false, debug = true }
-- estado do runtime de emotes (preenchido pelo bloco '===== emotes no inventario =====')
Vault.emote = { enabled = false, installed = false, installing = false, originals = {}, hooks = {}, active = {}, lastRunAt = {}, itemCache = {}, toggleId = nil, toggleUntil = 0, anim = nil, animations = nil, controller = nil, inventoryService = nil, persistentRoot = nil, characterConn = nil, jumpConn = nil }

function Vault.log(...)
    if Vault.debug then
        print("[vault]", ...)
    end
end

do
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local session = type(genv.SAGEBAIT_SESSION) == "table" and genv.SAGEBAIT_SESSION or nil
    if session then
        session.releaseVault = function()
            if Vault.restoreCell then pcall(Vault.restoreCell) end
            if Vault.inv then
                if Vault.origInventory then Vault.inv.Inventory = Vault.origInventory end
                if Vault.origEquipped then Vault.inv.Equipped = Vault.origEquipped end
                Vault.inv = nil
            end
            Vault.want = {}
            Vault.slots = {}
            Vault.active = false
        end
    end
end

Vault.refreshActive = function()
    Vault.active = next(Vault.want) ~= nil or next(Vault.slots) ~= nil
end

-- Versao atual do controlador: Inventory() e Equipped() sao funcoes de leitura.
-- Trocamos as duas por wrappers que devolvem copias com os itens injetados pelo Vault.
Vault.hook = function()
    if Vault.inv then return Vault.inv end
    local reached, Knit = pcall(require, ReplicatedStorage.Packages.Knit)
    if not reached then return nil end
    local found, inventory = pcall(Knit.GetController, "InventoryController")
    if not found or type(inventory) ~= "table" then return nil end
    if type(inventory.Inventory) ~= "function" or type(inventory.Equipped) ~= "function" then
        Vault.log("controlador sem Inventory()/Equipped() como funcao")
        return nil
    end

    Vault.inv = inventory
    Vault.origInventory = inventory.Inventory
    Vault.origEquipped = inventory.Equipped

    inventory.Inventory = function(...)
        local base = Vault.origInventory(...)
        if not Vault.active or type(base) ~= "table" then return base end
        local merged = {}
        for id, count in pairs(base) do
            merged[id] = count
        end
        for id in pairs(Vault.stocked) do
            merged[id] = merged[id] or 1
        end
        return merged
    end

    inventory.Equipped = function(...)
        local base = Vault.origEquipped(...)
        if not Vault.active or type(base) ~= "table" then return base end
        local merged = {}
        for slot, value in pairs(base) do
            merged[slot] = value
        end
        for slot, value in pairs(Vault.slots) do
            merged[slot] = value
        end
        return merged
    end

    Vault.log("sobreposicao do inventario instalada")
    return inventory
end

-- Escrita direta na celula State.inventory (a UI le esta celula, nao o controlador).
-- Efeitos de pontos (ScoreEffect) entram pelo mesmo caminho que os outros visuais.
local function invState()
    if Vault.stateModule ~= nil then return Vault.stateModule or nil end
    local ok, mod = pcall(function()
        return require(game:GetService("ReplicatedFirst").UI.Screens.Inventory.State)
    end)
    if ok and type(mod) == "table" and type(mod.inventory) == "function" then
        Vault.stateModule = mod
        return mod
    end
    Vault.stateModule = false
    return nil
end

Vault.applyCell = function()
    local state = invState()
    if not state or not Vault.cellBase then return false end

    local merged, injected = {}, 0
    for id, count in pairs(Vault.cellBase) do
        merged[id] = count
    end
    for id in pairs(Vault.stocked) do
        if merged[id] == nil then
            merged[id] = 1
            injected = injected + 1
        end
    end

    local wrote = pcall(state.inventory, merged)
    local okBack, back = pcall(state.inventory)
    local ok = wrote and okBack and type(back) == "table"
    if ok then
        for id in pairs(Vault.stocked) do
            if back[id] == nil then
                ok = false
                break
            end
        end
    end
    if not ok then
        pcall(state.inventory, Vault.cellBase)
    end
    Vault.log("escrita no State:", ok, "injetados:", injected)
    return ok
end

Vault.restoreCell = function()
    local state = invState()
    if state and Vault.cellBase then
        pcall(state.inventory, Vault.cellBase)
    end
    if state and Vault.realEquipped then
        pcall(state.equipped, Vault.realEquipped)
    end
    Vault.cellBase = nil
    Vault.stocked = {}
    Vault.real = nil
end

Vault.mark = function(kind, on)
    Vault.want[kind] = on or nil
    if on then
        Vault.wear()
    end

    if next(Vault.want) == nil then
        Vault.restoreCell()
        Vault.refreshActive()
        return
    end

    local state = invState()
    if not state then
        Vault.log("State de inventario indisponivel")
        Vault.refreshActive()
        return
    end

    if not Vault.cellBase then
        local okRead, current = pcall(state.inventory)
        if not okRead or type(current) ~= "table" then
            Vault.log("leitura do State falhou")
            Vault.refreshActive()
            return
        end
        local base = {}
        for id, count in pairs(current) do
            base[id] = count
        end
        Vault.cellBase = base
        Vault.real = base
        Vault.realTitle = LocalPlayer:GetAttribute("User_Title")
        local okEq, worn = pcall(state.equipped)
        local realEquipped = {}
        if okEq and type(worn) == "table" then
            for slot, value in pairs(worn) do
                realEquipped[slot] = value
            end
        end
        Vault.realEquipped = realEquipped
    end

    local catalogued, Item = pcall(require, ReplicatedStorage.Content.Item)
    local entities = ReplicatedStorage.Content.Item:FindFirstChild("Entities")
    if not catalogued or not entities then
        Vault.log("catalogo Content.Item.Entities indisponivel")
        Vault.refreshActive()
        return
    end

    local stocked, count = {}, 0
    for _, child in ipairs(entities:GetChildren()) do
        if child:IsA("ModuleScript") and not Vault.real[child.Name] then
            local read, entry = pcall(require, child)
            if read and type(entry) == "table" and entry.Type then
                for kindName in pairs(Vault.want) do
                    if entry.Type == (Item.Type[kindName] or kindName) then
                        stocked[child.Name] = 1
                        count = count + 1
                        break
                    end
                end
            end
        end
    end
    Vault.stocked = stocked
    Vault.refreshActive()
    Vault.applyCell()
end

Vault.typeOf = function(id)
    local module = ReplicatedStorage.Content.Item:FindFirstChild("Entities")
    module = module and module:FindFirstChild(id)
    if not module then return nil end
    local read, entry = pcall(require, module)
    if read and type(entry) == "table" and entry.Type then
        return entry.Type, entry
    end
    return nil
end

Vault.paint = function(kind, id, entry)
    local real = Vault.realEquipped or {}
    if kind == "Title" then
        pcall(function()
            local text = id and ((entry and entry.DisplayName) or id) or Vault.realTitle
            LocalPlayer:SetAttribute("User_Title", text)
        end)
    elseif kind == "ScoreEffect" then
        selectedEffect = id or real.ScoreEffect or "SupernovaScoreEffect"
    elseif kind == "Ball" then
        selectedBallSkin = id or real.Ball or "ClassicBall"
        task.spawn(function()
            pcall(sweep)
        end)
    elseif kind == "Jersey" then
        selectedJersey = id or real.Jersey or "DragonTuxedoJersey"
        pickedTeam = nil
        task.spawn(function()
            pcall(applyJersey, selectedJersey)
        end)
    elseif kind == "PlayerCard" then
        selectedCard = id or real.PlayerCard or "UltimateChampionPlayerCard"
        task.spawn(function()
            pcall(fireCardRemote)
        end)
    end
end

Vault.applyEquipped = function()
    local state = invState()
    if not state or not Vault.realEquipped then return false end

    local merged = {}
    for slot, value in pairs(Vault.realEquipped) do
        merged[slot] = value
    end
    for slot, value in pairs(Vault.slots) do
        merged[slot] = value
    end

    local wrote = pcall(state.equipped, merged)
    local okBack, back = pcall(state.equipped)
    local ok = wrote and okBack and type(back) == "table"
    if ok then
        for slot, value in pairs(Vault.slots) do
            if value ~= nil and type(value) ~= "table" and back[slot] ~= value then
                ok = false
                break
            end
        end
    end
    Vault.log("escrita em equipados:", ok)
    return ok
end

Vault.setSlot = function(kind, id)
    if not Vault.hook() then return end
    Vault.slots[kind] = id
    Vault.refreshActive()
    Vault.applyEquipped()
end

Vault.currentSlot = function(kind)
    if not Vault.hook() then return nil end
    local okWorn, worn = pcall(Vault.inv.Equipped)
    if okWorn and type(worn) == "table" then
        return worn[kind]
    end
    return nil
end

Vault.dress = function(id)
    local kind, entry = Vault.typeOf(id)
    if not kind then return false end
    if kind == "Title" or kind == "ScoreEffect" or kind == "Ball" or kind == "Jersey" or kind == "PlayerCard" then
        Vault.paint(kind, id, entry)
    elseif kind ~= "ProfileArt" then
        return false
    end
    Vault.setSlot(kind, id)
    return true
end

Vault.revert = function(kind)
    local realId = Vault.realEquipped and Vault.realEquipped[kind] or nil
    Vault.paint(kind, nil)
    Vault.setSlot(kind, realId)
end

Vault.wear = function()
    if Vault.worn then return end
    if not (getrawmetatable and setreadonly and getnamecallmethod) then return end
    local located, remote = pcall(function()
        return ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.InventoryService.RF.Equip
    end)
    if not located or not remote then return end

    local mt = getrawmetatable(game)
    local passthrough = mt.__namecall
    setreadonly(mt, false)
    mt.__namecall = function(self, ...)
        if self == remote and getnamecallmethod() == "InvokeServer" then
            local id = (...)
            if type(id) == "string" and Vault.real then
                local kind, entry = Vault.typeOf(id)
                if not Vault.real[id] then
                    if Vault.emote.enabled and Vault.emote.isEmoteEntry(entry) then
                        local _, slotArg = ...
                        Vault.emoteEquip(id, slotArg)
                        return true
                    end
                    if kind and Vault.currentSlot(kind) == id then
                        Vault.revert(kind)
                        return true
                    end
                    Vault.dress(id)
                    return true
                elseif kind then
                    Vault.paint(kind, id, entry)
                end
            end
        end
        return passthrough(self, ...)
    end
    setreadonly(mt, true)
    Vault.worn = true
end

-- ===== emotes no inventario =====
-- Portado do scriptzao (runtime de emotes). Vault.mark("Emote") injeta os emotes no inventario.
-- Equipar um emote pelo inventario grava o slot em Equipped.Emotes (4 slots) e atualiza a lista
-- do EmoteController. O runtime so intercepta PlayAnimation/StopAnimation/StopAllEmotes/Use
-- para emotes que o jogador nao possui de verdade; os demais passam direto.
(function()
    local E = Vault.emote
    local SLOTS = 4

    function E.knit()
        local ok, knit = pcall(require, ReplicatedStorage.Packages.Knit)
        return ok and knit or nil
    end

    function E.itemModule()
        local ok, item = pcall(require, ReplicatedStorage.Content.Item)
        return ok and item or nil
    end

    function E.disconnect(connection)
        if connection then
            pcall(function()
                connection:Disconnect()
            end)
        end
    end

    function E.arrayHas(list, value)
        if type(list) ~= "table" then
            return false
        end
        for i = 1, #list do
            if list[i] == value then
                return true
            end
        end
        return false
    end

    function E.baseId(id)
        if type(id) ~= "string" then
            return nil, false
        end
        local base = id:match("^(.-)Walk_$")
        if base then
            return base, true
        end
        base = id:match("^(.-)Start_$")
        if base then
            return base, true
        end
        return id, false
    end

    function E.isEmoteEntry(entry)
        if type(entry) ~= "table" then
            return false
        end
        local item = E.itemModule()
        if item and type(item.Type) == "table" and item.Type.Emote ~= nil and entry.Type == item.Type.Emote then
            return true
        end
        local kind = tostring(entry.Type or "")
        return kind == "Emote" or kind:find("Emote", 1, true) ~= nil
    end

    function E.dataOf(id)
        if type(id) ~= "string" or id == "" then
            return nil
        end
        local cached = E.itemCache[id]
        if cached ~= nil then
            return cached or nil
        end
        local item = E.itemModule()
        local ok, entry = false, nil
        if item and type(item.Get) == "function" then
            ok, entry = pcall(item.Get, item, id)
        end
        if ok and E.isEmoteEntry(entry) then
            E.itemCache[id] = entry
            return entry
        end
        E.itemCache[id] = false
        return nil
    end

    -- Possui de verdade (contagem do inventario real, capturada pelo Vault)
    function E.isOwned(id)
        local real = Vault.real
        return type(real) == "table" and type(real[id]) == "number" and real[id] > 0
    end

    function E.isFake(id)
        return E.enabled and E.dataOf(id) ~= nil and not E.isOwned(id)
    end

    function E.isWalkable(id, meta)
        if meta and (meta.IsWalkable == true or meta.WalkAsset ~= nil) then
            return true
        end
        local controller = E.anim
        return controller ~= nil and E.arrayHas(controller.WalkableEmotes, id)
    end

    function E.hasPlayingTrack(id)
        local controller = E.anim
        local loaded = controller and controller.LoadedAnimations
        if type(loaded) ~= "table" then
            return false
        end
        local keys = { id, id .. "Walk_", id .. "Start_" }
        for _, key in ipairs(keys) do
            local track = loaded[key]
            if track and track.IsPlaying then
                return true
            end
        end
        return false
    end

    -- Lista de emotes que a roda do jogo (EmoteController.Emotes) usa
    function E.controllerOf()
        if not E.controller then
            local knit = E.knit()
            if knit then
                local ok, controller = pcall(knit.GetController, "EmoteController")
                if ok then
                    E.controller = controller
                end
            end
        end
        return E.controller
    end

    function E.syncGame(list)
        local controller = E.controllerOf()
        if not controller or type(list) ~= "table" then
            return false
        end
        local state = controller.Emotes
        if type(state) == "function" then
            local okRead, current = pcall(state)
            if not okRead or type(current) ~= "table" then
                return false
            end
            return (pcall(state, list))
        end
        if type(state) == "table" and type(state.set) == "function" then
            return (pcall(function()
                state:set(list)
            end))
        end
        return false
    end

    function E.serverStop()
        local service = E.inventoryService
        if service and type(service.StopEmotes) == "function" then
            task.defer(function()
                pcall(service.StopEmotes, service)
            end)
        end
    end

    function E.persistentRootNow()
        local root = E.persistentRoot
        if root and root.Parent then
            return root
        end
        local holderName = MARK .. "_emotes"
        local holder = Workspace:FindFirstChild(holderName)
        if not holder then
            holder = Instance.new("Folder")
            holder.Name = holderName
            holder.Parent = Workspace
        end
        local name = "Player_" .. tostring(LocalPlayer.UserId)
        root = holder:FindFirstChild(name)
        if not root then
            root = Instance.new("Folder")
            root.Name = name
            root.Parent = holder
        end
        E.persistentRoot = root
        return root
    end

    -- Prepara as entradas de animacao do emote no controlador do jogo
    function E.prepare(id, data)
        local controller = E.anim
        local animations = E.animations
        if not id or not data or not controller or type(animations) ~= "table" then
            return false
        end
        local meta = data.Metadata or {}
        local walkable = E.isWalkable(id, meta)

        if data.Asset and data.Asset ~= "NONE" then
            local entry = animations[id]
            if type(entry) ~= "table" then
                entry = {}
                animations[id] = entry
            end
            entry.Id = data.Asset
            entry.Priority = entry.Priority or Enum.AnimationPriority.Movement
            entry.Looped = meta.Looped == true
            entry.IsEmote = true
            entry.IsWalkable = walkable
            entry.IgnoreDefaultWalkAnimation = meta.IgnoreDefaultWalkAnimation == true
            entry.AdjustSpeed = entry.AdjustSpeed or 1
            entry.FadeTime = entry.FadeTime or 0.1
            if type(controller.Emotes) == "table" and not E.arrayHas(controller.Emotes, id) then
                table.insert(controller.Emotes, id)
            end
        elseif controller.HandlerOnlyEmotes then
            controller.HandlerOnlyEmotes[id] = true
        end

        if meta.StartAsset then
            local startId = id .. "Start_"
            local entry = animations[startId]
            if type(entry) ~= "table" then
                entry = {}
                animations[startId] = entry
            end
            entry.Id = meta.StartAsset
            entry.Looped = false
            entry.IsEmote = true
            entry.Priority = entry.Priority or Enum.AnimationPriority.Action
            if type(controller.Emotes) == "table" and not E.arrayHas(controller.Emotes, startId) then
                table.insert(controller.Emotes, startId)
            end
        end

        if meta.WalkAsset then
            local walkId = id .. "Walk_"
            local entry = animations[walkId]
            if type(entry) ~= "table" then
                entry = {}
                animations[walkId] = entry
            end
            entry.Id = meta.WalkAsset
            entry.Looped = true
            entry.IsEmote = true
            entry.IsWalkable = true
            entry.Priority = entry.Priority or Enum.AnimationPriority.Action
            entry.Sound = meta.WalkSound or entry.Sound
            if type(controller.WalkableEmotes) == "table" and not E.arrayHas(controller.WalkableEmotes, id) then
                table.insert(controller.WalkableEmotes, id)
            end
            if type(controller.Emotes) == "table" and not E.arrayHas(controller.Emotes, walkId) then
                table.insert(controller.Emotes, walkId)
            end
        elseif walkable and type(controller.WalkableEmotes) == "table" and not E.arrayHas(controller.WalkableEmotes, id) then
            table.insert(controller.WalkableEmotes, id)
        end
        return true
    end

    function E.capture(character)
        local set = {}
        for _, child in ipairs(character:GetChildren()) do
            set[child] = true
        end
        return set
    end

    -- Move partes criadas pelo emote andavel para uma pasta persistente
    function E.persistWalkable(id, record, character, captured)
        if not record or record.Walkable ~= true or not character or type(captured) ~= "table" then
            return
        end
        if E.active[id] ~= record then
            return
        end
        local root = E.persistentRootNow()
        local folder = record.PersistentFolder
        if not folder or not folder.Parent then
            local stale = root:FindFirstChild(id)
            if stale then
                pcall(function()
                    stale:Destroy()
                end)
            end
            folder = Instance.new("Folder")
            folder.Name = id
            folder.Parent = root
            record.PersistentFolder = folder
        end
        for _, child in ipairs(character:GetChildren()) do
            if not captured[child]
                and child.Parent == character
                and child.Name ~= "AnimationAssetFolder"
                and child.Name ~= "HumanoidRootPart"
                and child.Name ~= "Humanoid"
                and (child:IsA("Folder") or child:IsA("Model") or child:IsA("BasePart")) then
                pcall(function()
                    child.Parent = folder
                end)
            end
        end
    end

    function E.createSound(data, character)
        local meta = data.Metadata or {}
        local spec = meta.Sound
        if not spec or not character then
            return nil
        end
        local assetId, volume, rolloff, speed
        if type(spec) == "string" or type(spec) == "number" then
            assetId = spec
        elseif type(spec) == "table" then
            assetId = spec.Id or spec.SoundId or spec.Asset
            volume = tonumber(spec.Volume)
            rolloff = tonumber(spec.RollOffMaxDistance)
            speed = tonumber(spec.PlaybackSpeed)
        end
        if not assetId then
            return nil
        end
        local text = tostring(assetId)
        if text == "" then
            return nil
        end
        if not text:find("rbxassetid://", 1, true) then
            local digits = text:match("(%d+)")
            if digits then
                text = "rbxassetid://" .. digits
            end
        end
        local sound = Instance.new("Sound")
        sound.Name = MARK .. "_sound"
        sound.SoundId = text
        sound.Volume = volume or 0.5
        sound.Looped = meta.Looped == true
        if rolloff then
            sound.RollOffMaxDistance = rolloff
        end
        if speed then
            sound.PlaybackSpeed = speed
        end
        sound.Parent = character:FindFirstChild("HumanoidRootPart") or character
        pcall(function()
            sound:Play()
        end)
        return sound
    end

    -- Roda o Handler.run do emote (animacao/efeito escrito pelo proprio jogo nos dados do item)
    function E.runHandler(id, force)
        if not E.isFake(id) then
            return false
        end
        local data = E.dataOf(id)
        local meta = (data and data.Metadata) or {}
        local handler = meta.Handler
        if type(handler) ~= "table" or type(handler.run) ~= "function" then
            return false
        end
        local existing = E.active[id]
        if existing then
            if not force then
                return true
            end
            E.cleanup(id, true)
        end
        local character = LocalPlayer.Character
        if not character or not character.Parent then
            return false
        end
        local now = os.clock()
        if not force and now - (E.lastRunAt[id] or 0) < 0.08 then
            return true
        end
        E.lastRunAt[id] = now

        local walkable = E.isWalkable(id, meta)
        local captured = nil
        if walkable then
            captured = E.capture(character)
        end
        local context = {
            Character = character,
            Player = LocalPlayer,
            StopEmote = function()
                E.stopViaContext(id)
            end,
        }
        local ok, result = pcall(handler.run, context)
        if not ok then
            warn("[SAGEBAIT/EMOTE] Handler.run falhou:", id, result)
            return false
        end

        local record = {
            Cleanup = type(result) == "function" and result or nil,
            Sound = nil,
            StopConnection = nil,
            Walkable = walkable,
            PersistentFolder = nil,
        }
        E.active[id] = record
        if walkable then
            E.persistWalkable(id, record, character, captured)
            task.delay(0.06, function()
                if E.active[id] == record then
                    E.persistWalkable(id, record, character, captured)
                end
            end)
            task.delay(0.2, function()
                if E.active[id] == record then
                    E.persistWalkable(id, record, character, captured)
                end
            end)
        end
        record.Sound = E.createSound(data, character)

        local controller = E.anim
        local loaded = controller and controller.LoadedAnimations and controller.LoadedAnimations[id]
        if loaded and not walkable then
            record.StopConnection = track(loaded.Stopped:Connect(function()
                if E.active[id] == record then
                    E.cleanup(id, true)
                end
            end))
        end
        return true
    end

    function E.ensureStarted(id)
        if not E.isFake(id) then
            return false
        end
        local data = E.dataOf(id)
        if not data then
            return false
        end
        E.prepare(id, data)
        if E.toggleId == id and os.clock() < E.toggleUntil then
            return false
        end
        local controller = E.anim
        if not controller then
            return false
        end
        if data.Asset and data.Asset ~= "NONE" and not E.hasPlayingTrack(id) and E.originals.PlayAnimation then
            pcall(E.originals.PlayAnimation, controller, id)
        end
        task.defer(function()
            if E.enabled and E.isFake(id) then
                E.runHandler(id, false)
            end
        end)
        return true
    end

    function E.cleanup(id, force)
        local record = E.active[id]
        if not record then
            return false
        end
        if record.Walkable == true and force ~= true then
            return false
        end
        E.active[id] = nil
        E.disconnect(record.StopConnection)
        record.StopConnection = nil
        if type(record.Cleanup) == "function" then
            pcall(record.Cleanup)
            record.Cleanup = nil
        end
        if record.PersistentFolder then
            pcall(function()
                record.PersistentFolder:Destroy()
            end)
            record.PersistentFolder = nil
        end
        if record.Sound then
            pcall(function()
                record.Sound:Stop()
            end)
            pcall(function()
                record.Sound:Destroy()
            end)
            record.Sound = nil
        end
        return true
    end

    function E.cleanupAll(except, force)
        local ids = {}
        for id in pairs(E.active) do
            if id ~= except then
                ids[#ids + 1] = id
            end
        end
        for _, id in ipairs(ids) do
            E.cleanup(id, force == true)
        end
    end

    function E.stopViaContext(id)
        local controller = E.anim
        local originals = E.originals
        if controller and originals.StopAllEmotes then
            pcall(originals.StopAllEmotes, controller, true)
        elseif controller and originals.StopAnimation then
            pcall(originals.StopAnimation, controller, id, { FadeTime = 0.08 })
        end
        E.cleanup(id, true)
        E.toggleId = id
        E.toggleUntil = os.clock() + 0.7
        E.serverStop()
    end

    function E.stopAll()
        local controller = E.anim
        if controller and E.originals.StopAllEmotes then
            pcall(E.originals.StopAllEmotes, controller, true)
        end
        E.cleanupAll(nil, true)
        E.toggleId = nil
        E.toggleUntil = 0
        E.serverStop()
    end

    function E.bindJumpStop(character)
        E.disconnect(E.jumpConn)
        E.jumpConn = nil
        if not character then
            return
        end
        local humanoid = character:FindFirstChildOfClass("Humanoid")
        if not humanoid then
            return
        end
        E.jumpConn = track(humanoid.Jumping:Connect(function(jumping)
            if jumping and next(E.active) ~= nil then
                E.stopAll()
            end
        end))
    end

    -- Instala os hooks no AnimationController e no InventoryService (Use)
    function E.install()
        if E.installed or E.installing then
            return E.installed
        end
        E.installing = true

        if not E.anim then
            local knit = E.knit()
            if knit then
                local ok, controller = pcall(knit.GetController, "AnimationController")
                if ok then
                    E.anim = controller
                end
            end
            if not E.anim and _AC then
                E.anim = _AC
            end
        end
        if E.animations == nil then
            local ok, animations = pcall(function()
                return require(ReplicatedStorage.Configuration.Animations)
            end)
            E.animations = ok and animations or false
        end

        local controller = E.anim
        if not controller then
            E.installing = false
            return false
        end
        local originals = E.originals
        local hooks = E.hooks

        if not originals.PlayAnimation and type(controller.PlayAnimation) == "function" then
            originals.PlayAnimation = controller.PlayAnimation
            local hook
            hook = function(self, animId, ...)
                local base, suffixed = E.baseId(animId)
                if base and E.toggleId == base then
                    if os.clock() < E.toggleUntil then
                        return
                    end
                    E.toggleId = nil
                    E.toggleUntil = 0
                end
                if base and not suffixed and E.isFake(base) then
                    E.prepare(base, E.dataOf(base))
                    local record = E.active[base]
                    if record and E.hasPlayingTrack(base) then
                        E.stopViaContext(base)
                        return
                    elseif record then
                        E.cleanup(base, true)
                    end
                    E.cleanupAll(base, true)
                    local packed = table.pack(originals.PlayAnimation(self, animId, ...))
                    task.defer(function()
                        E.ensureStarted(base)
                    end)
                    return table.unpack(packed, 1, packed.n)
                end
                local packed = table.pack(originals.PlayAnimation(self, animId, ...))
                return table.unpack(packed, 1, packed.n)
            end
            hooks.PlayAnimation = hook
            controller.PlayAnimation = hook
        end

        if not originals.StopAnimation and type(controller.StopAnimation) == "function" then
            originals.StopAnimation = controller.StopAnimation
            local hook
            hook = function(self, animId, ...)
                local base = E.baseId(animId)
                local record = base and E.active[base]
                local packed = table.pack(originals.StopAnimation(self, animId, ...))
                if record and record.Walkable ~= true then
                    task.defer(function()
                        if E.active[base] == record and not E.hasPlayingTrack(base) then
                            E.cleanup(base, true)
                        end
                    end)
                end
                return table.unpack(packed, 1, packed.n)
            end
            hooks.StopAnimation = hook
            controller.StopAnimation = hook
        end

        if not originals.StopAllEmotes and type(controller.StopAllEmotes) == "function" then
            originals.StopAllEmotes = controller.StopAllEmotes
            local hook
            hook = function(self, arg, ...)
                local packed = table.pack(originals.StopAllEmotes(self, arg, ...))
                if arg ~= false then
                    task.defer(function()
                        local ids = {}
                        for id in pairs(E.active) do
                            ids[#ids + 1] = id
                        end
                        for _, id in ipairs(ids) do
                            if not E.hasPlayingTrack(id) then
                                E.cleanup(id, true)
                            end
                        end
                    end)
                end
                return table.unpack(packed, 1, packed.n)
            end
            hooks.StopAllEmotes = hook
            controller.StopAllEmotes = hook
        end

        local knit = E.knit()
        local service = nil
        if knit then
            local ok, found = pcall(knit.GetService, "InventoryService")
            if ok then
                service = found
            end
        end
        E.inventoryService = service
        if service and not originals.InventoryUse and type(service.Use) == "function" then
            originals.InventoryUse = service.Use
            local hook
            hook = function(self, id, ...)
                if type(id) == "string" and E.toggleId == id and os.clock() < E.toggleUntil then
                    return nil
                end
                if type(id) == "string" and E.isFake(id) then
                    E.ensureStarted(id)
                end
                return originals.InventoryUse(self, id, ...)
            end
            hooks.InventoryUse = hook
            service.Use = hook
        end

        E.bindJumpStop(LocalPlayer.Character)
        if not E.characterConn then
            E.characterConn = track(LocalPlayer.CharacterAdded:Connect(function(character)
                E.cleanupAll(nil, true)
                if E.persistentRoot and E.persistentRoot.Parent then
                    pcall(function()
                        E.persistentRoot:Destroy()
                    end)
                end
                E.persistentRoot = nil
                task.defer(function()
                    E.bindJumpStop(character)
                end)
            end))
        end

        E.installed = originals.PlayAnimation ~= nil
        E.installing = false
        return E.installed
    end

    -- Remove apenas os hooks que ainda sao nossos e limpa os emotes ativos
    function E.stop()
        E.enabled = false
        E.cleanupAll(nil, true)
        E.disconnect(E.characterConn)
        E.characterConn = nil
        E.disconnect(E.jumpConn)
        E.jumpConn = nil
        E.toggleId = nil
        E.toggleUntil = 0

        local controller = E.anim
        local hooks = E.hooks
        if controller then
            for _, name in ipairs({ "PlayAnimation", "StopAnimation", "StopAllEmotes" }) do
                if hooks[name] and controller[name] == hooks[name] then
                    controller[name] = E.originals[name]
                end
            end
        end
        local service = E.inventoryService
        if service and hooks.InventoryUse and service.Use == hooks.InventoryUse then
            service.Use = E.originals.InventoryUse
        end
        if E.persistentRoot and E.persistentRoot.Parent then
            pcall(function()
                E.persistentRoot:Destroy()
            end)
        end
        E.persistentRoot = nil
        E.originals = {}
        E.hooks = {}
        E.installed = false
        E.installing = false
    end

    function E.start()
        E.enabled = true
        return E.install()
    end

    -- Slots de emote atuais: os que o jogador colocou pelo inventario, ou os reais
    function Vault.emoteSlots()
        local current = Vault.slots.Emotes
        if type(current) == "table" then
            return current
        end
        local copy = {}
        local real = Vault.realEquipped and Vault.realEquipped.Emotes
        if type(real) == "table" then
            for i = 1, SLOTS do
                copy[i] = real[i]
            end
        end
        return copy
    end

    -- Equipar pelo inventario: mesmo id de novo = remove; senao grava no slot pedido
    -- (ou no primeiro slot livre, ou no slot 1 se nao houver livre)
    function Vault.emoteEquip(id, slotArg)
        if not Vault.hook() then
            return false
        end
        local slots = Vault.emoteSlots()
        local index = nil
        for i = 1, SLOTS do
            if slots[i] == id then
                index = i
                break
            end
        end
        local placed = false
        if index then
            slots[index] = nil
        else
            local target = tonumber(slotArg)
            if not target or target < 1 or target > SLOTS then
                target = nil
                for i = 1, SLOTS do
                    if slots[i] == nil or slots[i] == "" then
                        target = i
                        break
                    end
                end
            end
            target = math.floor(target or 1)
            slots[target] = id
            placed = true
        end
        Vault.slots.Emotes = slots
        Vault.refreshActive()
        Vault.applyEquipped()
        E.syncGame(slots)
        if placed then
            local data = E.dataOf(id)
            if data then
                E.prepare(id, data)
            end
        end
        return true
    end

    -- Volta os slots de emote para os reais (usado ao desligar o toggle)
    function Vault.clearEmotes()
        Vault.slots.Emotes = nil
        Vault.refreshActive()
        Vault.applyEquipped()
        local copy = {}
        local real = Vault.realEquipped and Vault.realEquipped.Emotes
        for i = 1, SLOTS do
            copy[i] = type(real) == "table" and real[i] or nil
        end
        E.syncGame(copy)
    end

    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local session = genv.SAGEBAIT_SESSION
    if type(session) == "table" then
        session.releaseEmotes = function()
            E.stop()
        end
    end
end)()

local Landing = {
    enabled = false,
    marker = nil,
    label = nil,
    tracked = nil,
    last = nil,
    stamp = 0,
    drift = Vector3.zero,
}

Landing.clear = function()
    if Landing.marker then
        Landing.marker:Destroy()
        Landing.marker = nil
        Landing.label = nil
    end
    Landing.tracked = nil
    Landing.last = nil
    Landing.drift = Vector3.zero
end

Landing.build = function()
    local disc = Instance.new("Part")
    disc.Name = MARK
    disc.Shape = Enum.PartType.Cylinder
    disc.Size = Vector3.new(0.2, 7, 7)
    disc.Anchored = true
    disc.CanCollide = false
    disc.CanQuery = false
    disc.CanTouch = false
    disc.Material = Enum.Material.Neon
    disc.Transparency = 0.35
    disc.CastShadow = false
    disc.Parent = Camera

    local board = Instance.new("BillboardGui")
    board.Size = UDim2.new(0, 90, 0, 30)
    board.StudsOffset = Vector3.new(0, 4, 0)
    board.AlwaysOnTop = true
    board.Parent = disc

    local text = Instance.new("TextLabel")
    text.Size = UDim2.fromScale(1, 1)
    text.BackgroundTransparency = 1
    text.TextScaled = true
    text.Font = Enum.Font.GothamMedium
    text.TextStrokeTransparency = 0
    text.Parent = board

    Landing.marker = disc
    Landing.label = text
end

Landing.gravity = function()
    local pulled, value = pcall(function()
        local Game = require(ReplicatedStorage.Configuration.Game)
        local State = require(ReplicatedStorage.Common.State)
        return State.get(ReplicatedStorage, State.Id.Modifier, "BallGravity", Game.Physics.Gravity)
    end)
    if pulled and type(value) == "number" and value > 0 then
        return value
    end
    return 17
end

Landing.velocity = function(part)
    local reached, Knit = pcall(require, ReplicatedStorage.Packages.Knit)
    if reached then
        local found, controller = pcall(Knit.GetController, "BallController")
        if found and type(controller) == "table" and type(controller.ActiveBalls) == "table" then
            for _, record in pairs(controller.ActiveBalls) do
                local model = record.Ball
                if model and model.Parent and model:IsAncestorOf(part) and typeof(record.Velocity) == "Vector3" then
                    return record.Velocity
                end
            end
        end
    end
    return Landing.drift
end

Landing.solve = function(pos, vel, gravity, floorY)
    local drop = pos.Y - floorY
    if drop < 0 then return nil end
    local disc = vel.Y * vel.Y + 2 * gravity * drop
    if disc < 0 then return nil end
    local flight = (vel.Y + math.sqrt(disc)) / gravity
    if flight ~= flight or flight <= 0 or flight > 15 then return nil end
    return flight
end

Landing.netHit = function(pos, vel, gravity, flight)
    local map = Workspace:FindFirstChild("Map")
    local collide = map and map:FindFirstChild("BallCollideOnly")
    local net = collide and collide:FindFirstChild("Net")
    if not net then return false end
    local netZ = net.Position.Z
    local gap = netZ - pos.Z
    if math.abs(vel.Z) < 0.01 then return false end
    local moment = gap / vel.Z
    if moment <= 0 or moment >= flight then return false end
    local height = pos.Y + vel.Y * moment - 0.5 * gravity * moment * moment
    local across = pos.X + vel.X * moment
    local top = net.Position.Y + net.Size.Y * 0.5
    local base = net.Position.Y - net.Size.Y * 0.5
    if height > top or height < base then return false end
    return math.abs(across - net.Position.X) <= net.Size.X * 0.5
end

Landing.predict = function(ball)
    local reached, module = pcall(require, ReplicatedStorage.Common.Physics)
    if not reached then return nil end

    local gravity = Landing.gravity()
    local pos = ball.Position
    local vel = Landing.velocity(ball)
    if typeof(vel) ~= "Vector3" then return nil end

    local floorY = module.LastFloorHeight
    if not floorY then
        local found, height = pcall(module.calculateFloorHeight, pos, true)
        floorY = found and height or nil
    end
    if not floorY then return nil end

    local flight = Landing.solve(pos, vel, gravity, floorY)
    if not flight then return nil end

    local spot = Vector3.new(pos.X + vel.X * flight, floorY, pos.Z + vel.Z * flight)
    local probed, ground = pcall(module.calculateFloorHeight, Vector3.new(spot.X, pos.Y, spot.Z), true)
    if probed and type(ground) == "number" and math.abs(ground - floorY) > 0.05 then
        local refined = Landing.solve(pos, vel, gravity, ground)
        if refined then
            flight = refined
            spot = Vector3.new(pos.X + vel.X * flight, ground, pos.Z + vel.Z * flight)
        end
    end

    return spot, module, flight, Landing.netHit(pos, vel, gravity, flight)
end

track(RunService.RenderStepped:Connect(function()
    if not Landing.enabled then
        if Landing.marker then Landing.clear() end
        return
    end

    local ball = getNearestBall()
    if not ball then
        if Landing.marker then Landing.marker.Transparency = 1 end
        Landing.last = nil
        return
    end

    local now = os.clock()
    if Landing.tracked == ball and Landing.last and now > Landing.stamp then
        Landing.drift = (ball.Position - Landing.last) / (now - Landing.stamp)
    end
    Landing.tracked = ball
    Landing.last = ball.Position
    Landing.stamp = now

    local spot, physics, flight, netted = Landing.predict(ball)
    if not spot then
        if Landing.marker then Landing.marker.Transparency = 1 end
        return
    end

    if not Landing.marker then Landing.build() end
    local bounds = physics._getCourtlines and physics._getCourtlines()
    local inside = true
    if bounds and physics.isPositionInCourt then
        local ok, verdict = pcall(physics.isPositionInCourt, spot, nil, ball.Size.X * 0.5, nil)
        inside = not ok or verdict
    end

    local tone, verdictText
    if netted then
        tone = Color3.fromRGB(250, 180, 40)
        verdictText = "NET"
    elseif inside then
        tone = Color3.fromRGB(60, 220, 90)
        verdictText = "IN"
    else
        tone = Color3.fromRGB(235, 60, 60)
        verdictText = "OUT"
    end

    local urgency = math.clamp(1 - flight / 2, 0, 1)
    local span = 6 + urgency * 3
    Landing.marker.Size = Vector3.new(0.2, span, span)
    Landing.marker.Transparency = 0.35 - urgency * 0.15
    Landing.marker.Color = tone
    Landing.marker.CFrame = CFrame.new(spot + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90))
    Landing.label.Text = verdictText .. "  " .. string.format("%.1fs", flight)
    Landing.label.TextColor3 = tone
end))

local effectList = {}
local function loadEffects()
    effectList = {}
    local effectFolder = ReplicatedStorage.Assets:FindFirstChild("ScoreEffect")
    if effectFolder then
        for _, child in ipairs(effectFolder:GetChildren()) do
            if child:IsA("ModuleScript") then
                table.insert(effectList, child.Name)
            end
        end
    end
    local defaultFolder = ReplicatedStorage.Assets:FindFirstChild("Effects")
    if defaultFolder then
        for _, name in ipairs({ "GroundHit1", "GroundHit2" }) do
            if defaultFolder:FindFirstChild(name) then
                table.insert(effectList, name)
            end
        end
    end
    table.sort(effectList)
    if #effectList == 0 then
        table.insert(effectList, "SupernovaScoreEffect")
    end
    return effectList
end

effectList = loadEffects()

local cardList = {}
local function loadCards()
    cardList = {}
    local ItemEntities = ReplicatedStorage.Content.Item.Entities
    if ItemEntities then
        for _, child in ipairs(ItemEntities:GetChildren()) do
            if child:IsA("ModuleScript") then
                local name = child.Name
                if string.match(name, "Card") or string.match(name, "PlayerCard") then
                    table.insert(cardList, name)
                end
            end
        end
    end
    table.sort(cardList)
    if #cardList == 0 then
        table.insert(cardList, "ContentCreatorPlayerCard")
    end
    return cardList
end

cardList = loadCards()

local function enableHitEffect()
    if hitConnection then return end
    hasFired = false
    isLocalHit = false
    local Remote = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.BallService.RE.HitGround
    Remote.OnClientEvent:Connect(function(...)
        local args = {...}
        local myName = LocalPlayer.Name
        for _, val in pairs(args) do
            if tostring(val) == myName then
                isLocalHit = true
                break
            end
        end
    end)
    local function fireHitRemote(hitPos)
        if hasFired then return end
        if not isLocalHit then return end
        if not hitEffectEnabled then return end
        hasFired = true
        local myUsername = LocalPlayer.Name
        local targetObject = workspace:FindFirstChild(myUsername) or workspace:FindFirstChild("uwuwuwiiwuw6")
        local effectId = selectedEffect
        local hardHit = true
        if effectId == "GroundHit1" or effectId == "GroundHit2" then
            hardHit = effectId == "GroundHit2"
            effectId = nil
        end
        if firesignal then
            firesignal(Remote.OnClientEvent, table.unpack({
                hitPos,
                hardHit,
                false,
                5,
                effectId,
                targetObject,
                Vector3.new(-0.000002088591600113432, 1, -0.000004710930170404026)
            }, 1, 7))
        end
        task.wait(0.5)
        hasFired = false
        isLocalHit = false
    end
    hitConnection = workspace.ChildAdded:Connect(function(child)
        if child.Name == "HitIndicator" then
            if child.Color == Color3.fromRGB(0, 255, 0) then
                fireHitRemote(child.Position)
            end
        end
    end)
    hitConnection2 = workspace.DescendantAdded:Connect(function(child)
        if child.Name == "HitIndicator" and child:IsA("BasePart") then
            if child.Color == Color3.fromRGB(0, 255, 0) then
                fireHitRemote(child.Position)
            end
        end
    end)
    hitRemovedConnection = workspace.DescendantRemoving:Connect(function(child)
        if child.Name == "HitIndicator" then
            hasFired = false
            isLocalHit = false
        end
    end)
end

local function disableHitEffect()
    if hitConnection then
        hitConnection:Disconnect()
        hitConnection = nil
    end
    if hitConnection2 then
        hitConnection2:Disconnect()
        hitConnection2 = nil
    end
    if hitRemovedConnection then
        hitRemovedConnection:Disconnect()
        hitRemovedConnection = nil
    end
    hasFired = false
    isLocalHit = false
end

local function setupCharacter(character)
    local humanoid = character:WaitForChild("Humanoid")
    local rootPart = character:WaitForChild("HumanoidRootPart")
    
    if shiftLockConnection then
        shiftLockConnection:Disconnect()
        shiftLockConnection = nil
    end

    shiftLockConnection = humanoid:GetPropertyChangedSignal("Jump"):Connect(function()
        if humanoid.Jump and (autoShiftLockEnabled or AutoCorner.enabled) then
            task.defer(function()
                local tracked = AutoCorner.enabled and getNearestBall()
                local before = tracked and tracked.Position
                local stamp = os.clock()
                task.wait(0.03)
                if tracked and before and tracked.Parent then
                    AutoCorner.trackBall(tracked, before, os.clock() - stamp)
                end
                local lookVector = AutoCorner.enabled and AutoCorner.facing()
                if not lookVector and autoShiftLockEnabled then
                    lookVector = Vector3.new(Camera.CFrame.LookVector.X, 0, Camera.CFrame.LookVector.Z)
                end
                if lookVector and lookVector.Magnitude > 0 then
                    AutoCorner.steer = lookVector
                    if autoShiftLockEnabled or AutoCorner.enabled then
                        rootPart.CFrame = CFrame.lookAt(rootPart.Position, rootPart.Position + lookVector.Unit)
                        humanoid.AutoRotate = false
                    end
                end
            end)
        else
            humanoid.AutoRotate = false
        end
    end)
end

local function toggleShiftLock(state)
    autoShiftLockEnabled = state
    if not state then
        local char = LocalPlayer.Character
        if char then
            local humanoid = char:FindFirstChild("Humanoid")
            if humanoid then
                humanoid.AutoRotate = false
            end
        end
    end
end

if LocalPlayer.Character then
    setupCharacter(LocalPlayer.Character)
end
track(LocalPlayer.CharacterAdded:Connect(setupCharacter))

local function doFakeSpike()
    if not fakeSpikeEnabled then return end
    local char = LocalPlayer.Character
    if not char then return end
    
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return end

    if _AC and _AC.PlayAnimation then
        hum.Jump = true
        _AC:PlayAnimation("SpikeJump")

        task.delay(0.28, function()
            _AC:PlayAnimation("Spike")
        end)
    end
end

track(UserInputService.JumpRequest:Connect(function()
    if fakeSpikeEnabled then
        doFakeSpike()
    end
end))

local function startAutoSpin()
    coroutine.wrap(function()
        while autoSpin do
            local currentStyle = LocalPlayer.PlayerGui.Interface.Lobby.Styles.TopPanel.DisplayName.Text
            for _, style in ipairs(desiredStyles) do
                if currentStyle == style then
                    autoSpin = false
                    return
                end
            end
            local args = { [1] = (spinType == "Lucky") }
            local StyleService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.StyleService
            if StyleService then
                local RF = StyleService:FindFirstChild("RF")
                if RF then
                    local Roll = RF:FindFirstChild("Roll")
                    if Roll then
                        Roll:InvokeServer(unpack(args))
                    end
                end
            end
            task.wait(0)
        end
    end)()
end

local function startAutoAbilitySpin()
    coroutine.wrap(function()
        while autoAbilitySpin do
            local currentAbility = LocalPlayer.PlayerGui.Interface.Lobby.Abilities.TopPanel.DisplayName.Text
            for _, ability in ipairs(desiredAbilities) do
                if currentAbility == ability then
                    autoAbilitySpin = false
                    return
                end
            end
            local args = { [1] = (abilitySpinType == "Lucky") }
            local AbilityService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.AbilityService
            if AbilityService then
                local RF = AbilityService:FindFirstChild("RF")
                if RF then
                    local Roll = RF:FindFirstChild("Roll")
                    if Roll then
                        Roll:InvokeServer(unpack(args))
                    end
                end
            end
            task.wait(0)
        end
    end)()
end

local function enableAntiLag()
    local function safeGet(instance, propertyName)
        local reached, value = pcall(function()
            return instance[propertyName]
        end)
        if reached then
            return value
        end
        return nil
    end

    local function safeSet(instance, propertyName, value)
        instance[propertyName] = value
    end

    local function rememberProperty(instance, propertyName)
        if not instance then return end
        local data = changedProperties[instance]
        if not data then
            data = {}
            changedProperties[instance] = data
        end
        if data[propertyName] == nil then
            local current = safeGet(instance, propertyName)
            if current == nil then return false end
            data[propertyName] = current
        end
        return true
    end

    local function rememberAndSet(instance, propertyName, value)
        if not instance then return end
        if not rememberProperty(instance, propertyName) then return end
        safeSet(instance, propertyName, value)
    end

    local function shouldSkip(instance)
        if not instance then return true end
        local character = LocalPlayer.Character
        if character and instance:IsDescendantOf(character) then
            return true
        end
        return false
    end

    local function optimizeInstance(instance)
        if shouldSkip(instance) then return end
        
        if instance:IsA("BasePart") then
            rememberAndSet(instance, "Material", Enum.Material.SmoothPlastic)
            rememberAndSet(instance, "Reflectance", 0)
            rememberAndSet(instance, "CastShadow", false)
            if instance:IsA("MeshPart") then
                rememberAndSet(instance, "RenderFidelity", Enum.RenderFidelity.Performance)
                rememberAndSet(instance, "TextureID", "")
            end
        elseif instance:IsA("Decal") or instance:IsA("Texture") then
            rememberAndSet(instance, "Transparency", 1)
        elseif instance:IsA("ParticleEmitter") or instance:IsA("Trail") or instance:IsA("Beam") or instance:IsA("Smoke") or instance:IsA("Fire") or instance:IsA("Sparkles") then
            rememberAndSet(instance, "Enabled", false)
        elseif instance:IsA("PointLight") or instance:IsA("SpotLight") or instance:IsA("SurfaceLight") then
            rememberAndSet(instance, "Enabled", false)
        elseif instance:IsA("SpecialMesh") then
            rememberAndSet(instance, "TextureId", "")
        elseif instance:IsA("SurfaceAppearance") then
            rememberAndSet(instance, "ColorMap", "")
            rememberAndSet(instance, "MetalnessMap", "")
            rememberAndSet(instance, "NormalMap", "")
            rememberAndSet(instance, "RoughnessMap", "")
        end
    end

    local function optimizeLighting()
        rememberAndSet(Lighting, "Technology", Enum.Technology.Compatibility)
        rememberAndSet(Lighting, "GlobalShadows", false)
        rememberAndSet(Lighting, "FogEnd", 1e9)
        rememberAndSet(Lighting, "ShadowSoftness", 0)
        
        for _, effect in ipairs(Lighting:GetChildren()) do
            if effect:IsA("PostEffect") then
                rememberAndSet(effect, "Enabled", false)
            elseif effect:IsA("Atmosphere") then
                rememberAndSet(effect, "Density", 0)
                rememberAndSet(effect, "Haze", 0)
                rememberAndSet(effect, "Glare", 0)
            elseif effect:IsA("Sky") then
                rememberAndSet(effect, "CelestialBodiesShown", false)
                rememberAndSet(effect, "StarCount", 0)
            end
        end
    end

    local function optimizeTerrain()
        local terrain = workspace:FindFirstChildOfClass("Terrain")
        if not terrain then return end
        
        rememberAndSet(terrain, "Decoration", false)
        rememberAndSet(terrain, "WaterWaveSize", 0)
        rememberAndSet(terrain, "WaterWaveSpeed", 0)
        rememberAndSet(terrain, "WaterReflectance", 0)
        rememberAndSet(terrain, "WaterTransparency", 1)
    end

    local function setLowestQuality()
        local rendering = settings().Rendering
        if oldQualityLevel == nil then
            oldQualityLevel = rendering.QualityLevel
        end
        rendering.QualityLevel = Enum.QualityLevel.Level01
        
        local userGameSettings = UserSettings():GetService("UserGameSettings")
        if oldSavedQualityLevel == nil then
            oldSavedQualityLevel = userGameSettings.SavedQualityLevel
        end
        userGameSettings.SavedQualityLevel = Enum.SavedQualitySetting.QualityLevel1
    end

    setLowestQuality()
    optimizeLighting()
    optimizeTerrain()
    
    for _, instance in ipairs(workspace:GetDescendants()) do
        optimizeInstance(instance)
    end
    
    local conn = workspace.DescendantAdded:Connect(function(instance)
        optimizeInstance(instance)
    end)
    table.insert(antilagConnections, conn)
end

local function disableAntiLag()
    for instance, props in pairs(changedProperties) do
        for prop, value in pairs(props) do
            instance[prop] = value
        end
    end
    changedProperties = {}
    
    if oldQualityLevel ~= nil then
        settings().Rendering.QualityLevel = oldQualityLevel
        oldQualityLevel = nil
    end
    
    if oldSavedQualityLevel ~= nil then
        UserSettings():GetService("UserGameSettings").SavedQualityLevel = oldSavedQualityLevel
        oldSavedQualityLevel = nil
    end
    
    for _, conn in ipairs(antilagConnections) do
        conn:Disconnect()
    end
    antilagConnections = {}
end

local Window = Library:CreateWindow({
    Title = "",
    Footer = "",
    Icon = 76037421850699,
    NotifySide = "Right",
})

local Tabs = {
    Main = Window:AddTab("Main", "crosshair"),
    Character = Window:AddTab("Character", "user"),
    Visuals = Window:AddTab("Visuals", "eye"),
    Cosmetics = Window:AddTab("Cosmetics", "gem"),
    AutoStyle = Window:AddTab("Auto Style", "refresh-cw"),
    AutoAbility = Window:AddTab("Auto Ability", "zap"),
    Misc = Window:AddTab("Misc", "box"),
    GameJoin = Window:AddTab("Game Join", "gamepad-2"),
    ["UI Settings"] = Window:AddTab("UI Settings", "sliders"),
}

local UI = {}

UI.SpikeGroup = Tabs.Main:AddLeftGroupbox("Spike", "crosshair")
UI.AutoCornerGroup = Tabs.Main:AddLeftGroupbox("Auto Corner", "target")
UI.AutoCounterGroup = Tabs.Main:AddLeftGroupbox("Auto Counter", "shield")
UI.SpikeGroup:AddToggle("redirectspike", {
    Text = "Redirect Spike",
    Tooltip = "Redirect spike to camera direction",
    Default = false,
    Callback = function(Value)
        if Value then
            enableRedirectSpike()
        else
            disableRedirectSpike()
        end
    end,
})

UI.SpikeGroup:AddToggle("newspike", {
    Text = "Silent Spike",
    Tooltip = "Spike with no animation or sound",
    Default = false,
    Callback = function(Value)
        newSilentSpikeEnabled = Value
        if newSpikeButton then
            newSpikeButton.Visible = Value
        end
    end,
})

UI.SpikeGroup:AddLabel("Silent Spike bind"):AddKeyPicker("newspikebind", {
    Default = "R",
    Mode = "Press",
    Text = "Silent Spike",
    Callback = function()
        fireNewSpike()
    end,
})

UI.SpikeGroup:AddToggle("sanju", {
    Text = "Sanju Tilt",
    Tooltip = "Sanju tilt effect",
    Default = false,
    Callback = function(Value)
        if Value then
            enableSanjuTilt()
        else
            disableSanjuTilt()
        end
    end,
})

UI.SpikeGroup:AddToggle("maxcharge", {
    Text = "Max Charge Special",
    Tooltip = "Max charge your special",
    Default = false,
    Callback = function(Value)
        if Value then
            enableMaxCharge()
        else
            disableMaxCharge()
        end
    end,
})

UI.SpikeGroup:AddToggle("fakespike", {
    Text = "Fake Spike",
    Tooltip = "Auto fake spike when jumping",
    Default = false,
    Callback = function(Value)
        fakeSpikeEnabled = Value
    end,
})

UI.AutoCornerGroup:AddToggle("autocorner", {
    Text = "Auto Corner",
    Tooltip = "Aims to the corner sides of the enemy's goal",
    Default = false,
    Callback = function(Value)
        AutoCorner.enabled = Value
        if Value then
            AutoCorner.installAim()
        end
    end,
})

UI.AutoCornerGroup:AddDropdown("autocornerside", {
    Values = {"Auto", "Left", "Right"},
    Default = "Auto",
    Text = "Corner Side",
    Callback = function(Value)
        AutoCorner.side = Value
    end,
})

UI.AutoCornerGroup:AddDropdown("autocornerreach", {
    Values = {"All", "Back", "Nearest"},
    Default = "All",
    Text = "Corner Depth",
    Callback = function(Value)
        AutoCorner.reach = Value
    end,
})

UI.AutoCornerGroup:AddLabel("Auto Corner bind"):AddKeyPicker("autocornerbind", {
    Default = "C",
    Mode = "Press",
    Text = "Auto Corner",
    Callback = function()
        local toggle = Toggles.autocorner
        if toggle then
            toggle:SetValue(not toggle.Value)
        end
    end,
})

UI.AutoCounterGroup:AddToggle("autocounter", {
    Text = "Auto Counter",
    Tooltip = "Counters an enemy spike when both of you are at the net",
    Default = false,
    Callback = function(Value)
        AutoCounter.state.enabled = Value
    end,
})

UI.AutoCounterGroup:AddDropdown("autocountermove", {
    Values = {"Auto", "Block", "Spike"},
    Default = "Auto",
    Text = "Counter Move",
    Tooltip = "Auto: block while the ball is still on their half, spike once it crosses",
    Callback = function(Value)
        AutoCounter.state.move = Value
    end,
})

UI.AutoCounterGroup:AddSlider("autocounternetrange", {
    Text = "Counter Net Range",
    Default = 9,
    Min = 3,
    Max = 20,
    Rounding = 1,
    Callback = function(Value)
        AutoCounter.state.netRange = Value
    end,
})

UI.AutoCounterGroup:AddSlider("autocounterlateral", {
    Text = "Counter Width",
    Default = 14,
    Min = 4,
    Max = 30,
    Rounding = 1,
    Callback = function(Value)
        AutoCounter.state.lateral = Value
    end,
})

UI.AutoCounterGroup:AddSlider("autocounterdelay", {
    Text = "Counter Delay",
    Default = 0.05,
    Min = 0,
    Max = 0.5,
    Rounding = 2,
    Callback = function(Value)
        AutoCounter.state.delay = Value
    end,
})

UI.AutoCounterGroup:AddToggle("autocounterjump", {
    Text = "Counter Auto Jump",
    Tooltip = "Jump before the counter, the block hitbox dies the moment you land",
    Default = true,
    Callback = function(Value)
        AutoCounter.state.autoJump = Value
    end,
})

UI.AutoCounterGroup:AddLabel("Auto Counter bind"):AddKeyPicker("autocounterbind", {
    Default = "N",
    Mode = "Press",
    Text = "Auto Counter",
    Callback = function()
        local toggle = Toggles.autocounter
        if toggle then
            toggle:SetValue(not toggle.Value)
        end
    end,
})

UI.HitboxGroup = Tabs.Main:AddRightGroupbox("Hitbox Settings", "box")

UI.HitboxGroup:AddToggle("hitboxenable", {
    Text = "Enable Hitbox",
    Tooltip = "Turn Hitbox ON/OFF",
    Default = false,
    Callback = function(Value)
        hitboxEnabled = Value
        if Value then
            updateHitboxes(hitboxScale)
        else
            removeHitboxes()
        end
    end,
})

UI.HitboxGroup:AddSlider("hitboxsize", {
    Text = "Hitbox Size",
    Tooltip = "Reach in studs, the server refuses anything past 20",
    Default = 5,
    Min = 0,
    Max = 20,
    Rounding = 1,
    Callback = function(Value)
        hitboxScale = Value
        if hitboxEnabled then
            updateHitboxes(Value)
        end
    end,
})

UI.HitboxGroup:AddDropdown("hitboxcolor", {
    Values = {"Invisible", "White", "Green", "Blue", "Red", "Yellow", "Purple", "Orange", "Pink"},
    Default = "Blue",
    Text = "Hitbox Color",
    Callback = function(Value)
        local colors = {
            Invisible = Color3.fromRGB(255, 255, 255),
            White = Color3.fromRGB(255, 255, 255),
            Green = Color3.fromRGB(0, 255, 0),
            Blue = Color3.fromRGB(0, 0, 255),
            Red = Color3.fromRGB(255, 0, 0),
            Yellow = Color3.fromRGB(255, 255, 0),
            Purple = Color3.fromRGB(128, 0, 128),
            Orange = Color3.fromRGB(255, 165, 0),
            Pink = Color3.fromRGB(255, 105, 180)
        }
        local transparencies = {
            Invisible = 1,
            White = 0.3,
            Green = 0.3,
            Blue = 0.3,
            Red = 0.3,
            Yellow = 0.3,
            Purple = 0.3,
            Orange = 0.3,
            Pink = 0.3
        }
        hitboxColor = colors[Value] or Color3.fromRGB(0, 0, 255)
        hitboxTransparency = transparencies[Value] or 0.3
        if hitboxEnabled then
            updateHitboxes(hitboxScale)
        end
    end,
})

UI.HitboxGroup:AddButton({
    Text = "Remove Hitboxes",
    Func = function()
        removeHitboxes()
    end,
})

UI.HitboxGroup:AddButton({
    Text = "Show Stop Ball",
    Func = function()
        stopBallVisible = not stopBallVisible
        if stopBallButton then
            stopBallButton.Visible = stopBallVisible
        else
            stopBallButton = createStopBallButton()
        end
    end,
})

UI.HitboxGroup:AddButton({
    Text = "Show Aim",
    Func = function()
        aimVisible = not aimVisible
        if aimButton then
            aimButton.Visible = aimVisible
        else
            aimButton = createAimButton()
        end
    end,
})

UI.PerfGroup = Tabs.Main:AddRightGroupbox("Performance", "gauge")

UI.PerfGroup:AddToggle("antilag", {
    Text = "Anti-Lag",
    Tooltip = "Reduce graphics for better performance",
    Default = false,
    Callback = function(Value)
        if Value then
            enableAntiLag()
        else
            disableAntiLag()
        end
    end,
})

UI.MoveGroup = Tabs.Main:AddRightGroupbox("Movement", "move")

UI.MoveGroup:AddToggle("desync", {
    Text = "Desync",
    Tooltip = "Desync movement",
    Default = false,
    Callback = function(Value)
        if Value then
            enableDesync()
        else
            disableDesync()
        end
    end,
})

UI.MoveGroup:AddToggle("autoreceive", {
    Text = "Auto Receive",
    Tooltip = "Auto receive the ball",
    Default = false,
    Callback = function(Value)
        autoReceiveEnabled = Value
    end,
})

UI.MoveGroup:AddSlider("autoreceiverange", {
    Text = "Receive Range",
    Default = 10,
    Min = 3,
    Max = 20,
    Rounding = 1,
    Callback = function(Value)
        Receive.range = Value
    end,
})

UI.MoveGroup:AddSlider("autoreceivelead", {
    Text = "Receive Lead",
    Default = 0.35,
    Min = 0,
    Max = 1,
    Rounding = 2,
    Callback = function(Value)
        Receive.lead = Value
    end,
})

UI.MoveGroup:AddLabel("Auto Receive bind"):AddKeyPicker("autoreceivebind", {
    Default = "X",
    Mode = "Press",
    Text = "Auto Receive",
    Callback = function()
        local toggle = Toggles.autoreceive
        if toggle then
            toggle:SetValue(not toggle.Value)
        end
    end,
})

UI.MoveGroup:AddToggle("kisukidive", {
    Text = "Kisuki Dive",
    Tooltip = "Kisuki super dive",
    Default = false,
    Callback = function(Value)
        Kisuki.enabled = Value
        if Value then
            Kisuki.install()
        end
    end,
})

UI.MoveGroup:AddSlider("kisukicharge", {
    Text = "Dive Charge",
    Tooltip = "Lerps Kimiro's real 19.5-45 power range, past 0.5 the FX go strong",
    Default = 1,
    Min = 0,
    Max = 1,
    Rounding = 2,
    Callback = function(Value)
        Kisuki.charge = Value
    end,
})

UI.MoveGroup:AddToggle("akaridash", {
    Text = "Akari Dash",
    Tooltip = "Dash into the ball",
    Default = false,
    Callback = function(Value)
        akariDashEnabled = Value
        if dashButton then
            dashButton.Visible = Value
        end
    end,
})

UI.MoveGroup:AddLabel("Akari Dash bind"):AddKeyPicker("akaridashbind", {
    Default = "F",
    Mode = "Press",
    Text = "Akari Dash",
    Callback = function()
        akariDash()
    end,
})

UI.MoveGroup:AddToggle("leadfeet", {
    Text = "Lead Feet",
    Tooltip = "Slams you down at the ability's own -10000 acceleration",
    Default = false,
    Callback = function(Value)
        leadFeetEnabled = Value
        if leadFeetButton then
            leadFeetButton.Visible = Value
        end
    end,
})

UI.MoveGroup:AddLabel("Lead Feet bind"):AddKeyPicker("leadfeetbind", {
    Default = "G",
    Mode = "Press",
    Text = "Lead Feet",
    Callback = function()
        leadFeetSlam()
    end,
})

UI.MaxServeGroup = Tabs.Main:AddLeftGroupbox("Max Serve", "server")

UI.MaxServeGroup:AddToggle("maxserve", {
    Text = "Max Serve",
    Tooltip = "Max serve power",
    Default = false,
    Callback = function(Value)
        if Value then
            enableMaxServe()
        else
            disableMaxServe()
        end
    end,
})

UI.MaxServeGroup:AddToggle("esp", {
    Text = "Jump ESP",
    Tooltip = "Highlight enemies while they are jumping",
    Default = false,
    Callback = function(Value)
        espJumpEnabled = Value
        if not Value then
            for player in pairs(espHighlights) do
                removeESP(player)
            end
        end
    end,
})

UI.DataGroup = Tabs.Main:AddRightGroupbox("Data", "database")

UI.DataGroup:AddButton({
    Text = "Data Rollback",
    Func = function()
        local Remote = game:GetService("ReplicatedStorage")
            :WaitForChild("Packages")
            :WaitForChild("_Index")
            :WaitForChild("sleitnick_knit@1.7.0")
            :WaitForChild("knit")
            :WaitForChild("Services")
            :WaitForChild("SettingsService")
            :WaitForChild("RF")
            :WaitForChild("UpdateKeybind")
        Remote:InvokeServer("MouseButton1", true, "Spike\xE2\x80\x8B\x8F")
        game:GetService("TeleportService"):Teleport(game.PlaceId)
    end,
})

UI.CharAttrGroup = Tabs.Character:AddLeftGroupbox("Attributes", "sliders-horizontal")

UI.CharAttrGroup:AddInput("divespeed", {
    Default = "",
    Numeric = true,
    Finished = true,
    Text = "Dive Speed",
    Placeholder = "0.95",
    Callback = function(Value)
        local num = tonumber(Value)
        if num then
            LocalPlayer:SetAttribute("Multiplier_DiveSpeed", num)
        end
    end,
})

UI.CharAttrGroup:AddInput("jumppower", {
    Default = "",
    Numeric = true,
    Finished = true,
    Text = "Jump Power",
    Placeholder = "1.1",
    Callback = function(Value)
        local num = tonumber(Value)
        if num then
            LocalPlayer:SetAttribute("Multiplier_JumpPower", num)
        end
    end,
})

UI.CharAttrGroup:AddInput("speed", {
    Default = "",
    Numeric = true,
    Finished = true,
    Text = "Speed",
    Placeholder = "0.85",
    Callback = function(Value)
        local num = tonumber(Value)
        if num then
            LocalPlayer:SetAttribute("Multiplier_Speed", num)
        end
    end,
})

UI.CharMoveGroup = Tabs.Character:AddRightGroupbox("Movement", "move")

UI.CharMoveGroup:AddToggle("airmove", {
    Text = "Air Movement",
    Tooltip = "Move in the air",
    Default = false,
    Callback = function(Value)
        airMovement = Value
        if not Value and bodyVelocity then
            bodyVelocity:Destroy()
            bodyVelocity = nil
        end
    end,
})

UI.CharMoveGroup:AddSlider("airspeed", {
    Text = "Air Movement Speed",
    Default = 16,
    Min = 0,
    Max = 100,
    Rounding = 0,
    Callback = function(Value)
        airMovementSpeed = Value
    end,
})

UI.CharMoveGroup:AddToggle("autoshiftlock", {
    Text = "Auto Shift Lock",
    Tooltip = "Auto rotate to camera when jumping",
    Default = false,
    Callback = function(Value)
        toggleShiftLock(Value)
    end,
})

UI.CharMoveGroup:AddToggle("characterlines", {
    Text = "Character Enemy/Team Line",
    Tooltip = "Show colored beams to enemies",
    Default = false,
    Callback = function(Value)
        linesEnabled = Value
        if not Value then
            for player in pairs(lines) do
                removeLine(player)
            end
        end
    end,
})

UI.CharMoveGroup:AddSlider("linedistance", {
    Text = "Line Distance",
    Default = 50,
    Min = 10,
    Max = 200,
    Rounding = 1,
    Callback = function(Value)
        lineDistance = Value
    end,
})

Tabs.Visuals:AddRightGroupbox("Ball Prediction", "target"):AddToggle("ballmarker", {
    Text = "Landing Marker",
    Tooltip = "Predict where the ball land and say if it's out or not",
    Default = false,
    Callback = function(Value)
        Landing.enabled = Value
        if not Value then
            Landing.clear()
        end
    end,
})

UI.VisualScoreGroup = Tabs.Visuals:AddLeftGroupbox("Score Effect", "sparkles")

UI.VisualScoreGroup:AddToggle("scoreeffect", {
    Text = "ScoreEffect Changer",
    Tooltip = "Change score effect",
    Default = false,
    Callback = function(Value)
        hitEffectEnabled = Value
        if Value then
            enableHitEffect()
        else
            disableHitEffect()
        end
        Vault.mark("ScoreEffect", Value)
    end,
})

do
    local scoreEffectNames = {
        "2026ScoreEffect",
        "ArcticRallyScoreEffect",
        "AtomicExplosionScoreEffect",
        "AuroraScoreEffect",
        "BallPortalScoreEffect",
        "BananaSlipScoreEffect",
        "BeachSpiralScoreEffect",
        "BeachSplashScoreEffect",
        "BeatOfMadnessScoreEffect",
        "BinaryScoreEffect",
        "BlackHoleScoreEffect",
        "BloodMoonScoreEffect",
        "BlueHeartScoreEffect",
        "BotFaceEmojiScoreEffect",
        "BottleShootoutScoreEffect",
        "BubbleScoreEffect",
        "BunnyHopScoreEffect",
        "CampfireScoreEffect",
        "CandyCaneScoreEffect",
        "CandyCrunchScoreEffect",
        "CannonBallRainScoreEffect",
        "CauldronSplashScoreEffect",
        "ChickScoreEffect",
        "ChocolateBeamScoreEffect",
        "ChocolateEggHatchingScoreEffect",
        "ChocolateSpiralScoreEffect",
        "ChocolateSplashScoreEffect",
        "ClanBannerScoreEffect",
        "CloudburstScoreEffect",
        "ColonThreeScoreEffect",
        "ColorfulFireScoreEffect",
        "CombiningHeartsScoreEffect",
        "ConfettiBurstScoreEffect",
        "CookieSplashScoreEffect",
        "CoolBunnyScoreEffect",
        "CoralScoreEffect",
        "CosmicSpiralScoreEffect",
        "CrabBeamScoreEffect",
        "CrabScurryScoreEffect",
        "CryoFlareScoreEffect",
        "CursedCrateScoreEffect",
        "CursedScoreEffect",
        "CyberWaveScoreEffect",
        "DarkStarScoreEffect",
        "DecorationsScoreEffect",
        "DiamondScoreEffect",
        "DivineStrikeScoreEffect",
        "DustDevilScoreEffect",
        "DynamiteScoreEffect",
        "EasterBeamScoreEffect",
        "EasterEggBasketScoreEffect",
        "EasterSwirlScoreEffect",
        "EggHatchScoreEffect",
        "EggMeteorScoreEffect",
        "EggRainScoreEffect",
        "ElectricScoreEffect",
        "EverybodyDanceScoreEffect",
        "FallingAcornScoreEffect",
        "FallingAnchorScoreEffect",
        "FallingAnvilScoreEffect",
        "FallingPianoScoreEffect",
        "FirSawingScoreEffect",
        "FistSlamScoreEffect",
        "FlameScoreEffect",
        "FlamethrowerScoreEffect",
        "FloppyFishScoreEffect",
        "FountainScoreEffect",
        "FourLeafCloverSpiralScoreEffect",
        "GenieLampScoreEffect",
        "GhostVortexScoreEffect",
        "GiantEggDropScoreEffect",
        "GiantPlayerScoreEffect",
        "GiantSoccerKickScoreEffect",
        "GiantTongueScoreEffect",
        "GlowStickDanceScoreEffect",
        "GobbleStormScoreEffect",
        "GoldCoinPopScoreEffect",
        "GoldScoreEffect",
        "GoldenConfettiBurstScoreEffect",
        "GoldenEggPopScoreEffect",
        "GoldenWaveScoreEffect",
        "GravyWaveScoreEffect",
        "GreenEnergyScoreEffect",
        "GroundCrackScoreEffect",
        "HakkaScoreEffect",
        "HeartBeamScoreEffect",
        "HeartBubbleScoreEffect",
        "HeartScoreEffect",
        "HoneyScoreEffect",
        "IceCreamScoreEffect",
        "IceScoreEffect",
        "IceSculptureScoreEffect",
        "JohnDoeScoreEffect",
        "JohnHoodScoreEffect",
        "KittySpiralScoreEffect",
        "KrakenPullScoreEffect",
        "LaughingScoreEffect",
        "LavaSplashScoreEffect",
        "LeafExplosionScoreEffect",
        "Level100ScoreEffect",
        "Level200ScoreEffect",
        "LightShowScoreEffect",
        "LightningStrikeScoreEffect",
        "LuckyCloverScoreEffect",
        "LuckyStrikeScoreEffect",
        "MadBullScoreEffect",
        "MagicBurstScoreEffect",
        "MegaSunbeamScoreEffect",
        "MetaBlastScoreEffect",
        "MeteorScoreEffect",
        "MidnightScoreEffect",
        "MoneyExplosionScoreEffect",
        "MoonlightBeamScoreEffect",
        "MusicNoteStormScoreEffect",
        "NewYearsWrathScoreEffect",
        "NinjaStarScoreEffect",
        "NorthStarScoreEffect",
        "NukeScoreEffect",
        "OceanicSpiralScoreEffect",
        "PalmTreeHammockScoreEffect",
        "PastelRainbowScoreEffect",
        "PastelSwirlScoreEffect",
        "PineappleScoreEffect",
        "PinkCosmicSpiralScoreEffect",
        "PinkHeartScoreEffect",
        "PixelExplosionScoreEffect",
        "PlayerBubbleScoreEffect",
        "PlushieScoreEffect",
        "PotExplosionScoreEffect",
        "PotionSplashScoreEffect",
        "PumpkinPieBurstScoreEffect",
        "PumpkinSmashScoreEffect",
        "RainbowScoreEffect",
        "RainbowStrikeScoreEffect",
        "RandomFavoriteScoreEffect",
        "RankedWinsScoreEffect",
        "RedDragonScoreEffect",
        "RosePetalScoreEffect",
        "SantasWrathScoreEffect",
        "SeaCreatureExplosionScoreEffect",
        "Season0ProScoreEffect",
        "Season10ProScoreEffect",
        "Season11ProScoreEffect",
        "Season12ProScoreEffect",
        "Season13ProScoreEffect",
        "Season14ProScoreEffect",
        "Season15ProScoreEffect",
        "Season16ProScoreEffect",
        "Season17ProScoreEffect",
        "Season18ProScoreEffect",
        "Season19ProScoreEffect",
        "Season1ProScoreEffect",
        "Season21ProScoreEffect",
        "Season2ProScoreEffect",
        "Season3ProScoreEffect",
        "Season4ProScoreEffect",
        "Season5ProScoreEffect",
        "Season6ProScoreEffect",
        "Season7ProScoreEffect",
        "Season8ProScoreEffect",
        "Season9ProScoreEffect",
        "ShockwaveBlastScoreEffect",
        "SixSeven2ScoreEffect",
        "SixSevenScoreEffect",
        "SkeletonGrabScoreEffect",
        "SkullScoreEffect",
        "SlimeSplashScoreEffect",
        "SnowMeteorsScoreEffect",
        "SnowTornadoScoreEffect",
        "SnowTsunamiScoreEffect",
        "SnowmanBuildScoreEffect",
        "SpellCasterScoreEffect",
        "SpiderInfestationScoreEffect",
        "SpiritExplosionScoreEffect",
        "SpringSunScoreEffect",
        "StPatricksBurstScoreEffect",
        "StormyWaveScoreEffect",
        "StrobeLightScoreEffect",
        "SupernovaScoreEffect",
        "TapDancerScoreEffect",
        "ThunderstormScoreEffect",
        "TimeStopperEasterScoreEffect",
        "TimeStopperScoreEffect",
        "TongueScoreEffect",
        "TrampolineScoreEffect",
        "TreasureChestScoreEffect",
        "TsunamiScoreEffect",
        "TurkeyStampedeScoreEffect",
        "VioletBeamScoreEffect",
        "WaterSplashScoreEffect",
        "WatermelonSmashScoreEffect",
        "WhirlpoolScoreEffect",
        "WindBurstScoreEffect",
        "WolfEmojiScoreEffect",
        "XDScoreEffect",
        "XylophoneScoreEffect",
    }

    UI.ScoreEffectPicker = UI.VisualScoreGroup:AddDropdown("scoreeffectpick", {
        Text = "Effect",
        Values = scoreEffectNames,
        Default = selectedEffect,
        Callback = function(value)
            if value and value ~= "" then
                selectedEffect = value
            end
        end,
    })
end

UI.VisualProtectGroup = Tabs.Visuals:AddRightGroupbox("Protection", "shield")

UI.VisualProtectGroup:AddToggle("protect", {
    Text = "Protect",
    Tooltip = "Enable/Disable all protection features",
    Default = false,
    Callback = function(Value)
        toggleProtection(Value)
    end,
})

UI.VisualProtectGroup:AddToggle("tshanimation", {
    Text = "TSH Animation",
    Tooltip = "PowerSpike + SpecialChargeSpikeVFX on spike",
    Default = false,
    Callback = function(Value)
        tshAnimationEnabled = Value
    end,
})

UI.VisualProtectGroup:AddToggle("hidarianimation", {
    Text = "Hidari Animation",
    Tooltip = "PowerSpike + HidariSpikeVFX on spike",
    Default = false,
    Callback = function(Value)
        hidariAnimationEnabled = Value
    end,
})

UI.VisualProtectGroup:AddToggle("kazanabluejump", {
    Text = "Kazana Blue Jump",
    Tooltip = "Fires KazanaBlue on jump",
    Default = false,
    Callback = function(Value)
        kazanaBlueEnabled = Value
    end,
})

UI.VisualProtectGroup:AddToggle("kazanawhitejump", {
    Text = "Kazana White Jump",
    Tooltip = "Fires KazanaWhite on jump",
    Default = false,
    Callback = function(Value)
        kazanaWhiteEnabled = Value
    end,
})

UI.PlayerCardGroup = Tabs.Cosmetics:AddLeftGroupbox("Player Card", "id-card")

UI.PlayerCardGroup:AddToggle("playercard", {
    Text = "PlayerCard Changer",
    Tooltip = "Change player card",
    Default = false,
    Callback = function(Value)
        playerCardEnabled = Value
        Vault.mark("PlayerCard", Value)
        if Value then
            Vault.setSlot("PlayerCard", selectedCard)
            enablePlayerCard()
        else
            Vault.setSlot("PlayerCard", Vault.realEquipped and Vault.realEquipped.PlayerCard or nil)
            disablePlayerCard()
        end
    end,
})

UI.PlayerCardGroup:AddDropdown("playercardselect", {
    Values = #Visuals.cardList > 0 and Visuals.cardList or { "No Cards Found" },
    Default = Visuals.labelFor(Visuals.cardValue, selectedCard) or Visuals.cardList[1] or "No Cards Found",
    Text = "Select Card",
    Callback = function(Value)
        local id = Visuals.cardValue[Value]
        if not id then return end
        selectedCard = id
        if playerCardEnabled then
            Vault.setSlot("PlayerCard", id)
        end
    end,
})

UI.EmoteGroup = Tabs.Cosmetics:AddRightGroupbox("Emotes", "smile")

UI.EmoteGroup:AddToggle("emotechanger", {
    Text = "Emote Inventory",
    Tooltip = "Mostra os emotes no inventario; equipe direto por la (4 slots)",
    Default = false,
    Callback = function(Value)
        if Value then
            Vault.mark("Emote", true)
            if not Vault.emote.start() then
                Library:Notify("Emotes: animacao do jogo nao encontrada. Os emotes aparecem no inventario, mas nao tocam.")
            end
        else
            Vault.emote.stop()
            Vault.clearEmotes()
            Vault.mark("Emote", false)
        end
    end,
})

UI.TitleGroup = Tabs.Cosmetics:AddRightGroupbox("Title Changer", "tag")

UI.TitleGroup:AddToggle("titleunlock", {
    Text = "Title Changer",
    Tooltip = "Change title",
    Default = false,
    Callback = function(Value)
        Visuals.titleEnabled = Value
        if Value and Visuals.selectedTitle then
            Vault.paint("Title", Visuals.selectedTitle, { DisplayName = Visuals.labelOf(Visuals.selectedTitle) })
        end
        Vault.mark("Title", Value)
    end,
})

UI.TitleGroup:AddDropdown("titleselect", {
    Values = Visuals.titleList,
    Default = Visuals.titleList[1] or "No Titles Found",
    Text = "Select Title",
    Callback = function(Value)
        local id = Visuals.titleValue[Value]
        if not id then return end
        Visuals.selectedTitle = id
        if Visuals.titleEnabled then
            Vault.paint("Title", id, { DisplayName = Visuals.labelOf(id) })
        end
    end,
})

-- BALL SKIN UI
UI.BallSkinGroup = Tabs.Cosmetics:AddLeftGroupbox("Ball Changer", "circle")

UI.BallSkinGroup:AddToggle("autoapplyball", {
    Text = "Auto Apply Ball",
    Tooltip = "Automatically apply selected ball skin",
    Default = false,
    Callback = function(Value)
        autoApplyBallSkin = Value
        sweep()
        Vault.mark("Ball", Value)
    end,
})

UI.BallSkinGroup:AddDropdown("ballskinselect", {
    Values = ballSkinList,
    Default = Visuals.labelFor(Visuals.ballValue, selectedBallSkin) or ballSkinList[1],
    Text = "Select Ball",
    Callback = function(Value)
        local id = Visuals.ballValue[Value]
        if not id then return end
        selectedBallSkin = id
        if autoApplyBallSkin then
            task.spawn(function()
                pcall(sweep)
            end)
        end
    end,
})

-- JERSEY UI (FIXED - AUTO APPLY ENABLED BY DEFAULT)
UI.JerseyGroup = Tabs.Cosmetics:AddRightGroupbox("Jersey Changer", "shirt")

UI.JerseyGroup:AddToggle("autoapplyjersey", {
    Text = "Auto Apply Jersey",
    Tooltip = "Automatically apply selected jersey",
    Default = false,
    Callback = function(Value)
        autoApplyJersey = Value
        Vault.mark("Jersey", Value)
        applyJersey(selectedJersey)
    end,
})

UI.JerseyGroup:AddDropdown("jerseyselect", {
    Values = #jerseyList > 0 and jerseyList or { "No Jerseys Found" },
    Default = Visuals.labelFor(Visuals.jerseyValue, selectedJersey) or jerseyList[1] or "No Jerseys Found",
    Text = "Select Jersey",
    Callback = function(Value)
        local id = Visuals.jerseyValue[Value]
        if not id then return end
        selectedJersey = id
        pickedTeam = nil
        if autoApplyJersey then
            applyJersey(selectedJersey)
        end
    end,
})

UI.MiscStyleGroup = Tabs.AutoStyle:AddLeftGroupbox("Auto Style Spin", "refresh-cw")

UI.MiscStyleGroup:AddToggle("autostyle", {
    Text = "Auto Style Spin",
    Tooltip = "Auto spin until target style obtained",
    Default = false,
    Callback = function(Value)
        autoSpin = Value
        if Value then
            startAutoSpin()
        end
    end,
})

UI.MiscStyleGroup:AddDropdown("spintype", {
    Values = {"Normal", "Lucky"},
    Default = "Normal",
    Text = "Spin Type",
    Callback = function(Value)
        spinType = Value
    end,
})

UI.MiscStyleGroup:AddInput("targetstyle", {
    Default = "",
    Text = "Target Style (Type manually)",
    Placeholder = "Sanju",
    Callback = function(Value)
        desiredStyles = {Value}
    end,
})

UI.MiscStyleGroup:AddDropdown("stylelist", {
    Values = {
        "Ronin", "Hidari", "Jinko", "Timeskip Hinto", "Timeskip Kyamo",
        "Akuto", "Taichou", "Sanju", "Mikage", "Kazana", "Timeskip Okazu",
        "Kisuki", "Bakuri", "Kyamo", "Okazu", "Hirakumi",
        "Kozai", "Azmei", "Uchikai", "Yokai", "Yogan",
        "Sazuroku", "Kyoshin", "Yomosuke", "Oyatsu", "Tsuchiro",
        "Imaezi", "Tonkura", "Ninyoku", "Hinto", "Hakochi", "Yakisukai", "Sagumi", "Koshoti"
    },
    Default = "Ronin",
    Text = "Style List (Select to auto-fill)",
    Callback = function(Value)
        Options.targetstyle:SetValue(Value)
        desiredStyles = {Value}
    end,
})

UI.MiscAbilityGroup = Tabs.AutoAbility:AddLeftGroupbox("Auto Ability Spin", "zap")

UI.MiscAbilityGroup:AddToggle("autoabilityspin", {
    Text = "Auto Ability Spin",
    Tooltip = "Auto spin until target ability obtained",
    Default = false,
    Callback = function(Value)
        autoAbilitySpin = Value
        if Value then
            startAutoAbilitySpin()
        end
    end,
})

UI.MiscAbilityGroup:AddDropdown("abilityspintype", {
    Values = {"Normal", "Lucky"},
    Default = "Normal",
    Text = "Ability Spin Type",
    Callback = function(Value)
        abilitySpinType = Value
    end,
})

UI.MiscAbilityGroup:AddInput("targetability", {
    Default = "",
    Text = "Target Ability (Type manually)",
    Placeholder = "Shield Breaker",
    Callback = function(Value)
        desiredAbilities = {Value}
    end,
})

UI.MiscAbilityGroup:AddDropdown("abilitylist", {
    Values = {
        "Shield Breaker", "Magnetic Pull", "Lead Feet", "Extra Touch", "Godly",
        "Redirection Jump", "Curve Spike", "Divine Strength", "Legendary",
        "Steel Block", "Zero Gravity Set", "Rare", "Boom Jump", "Moonball",
        "Common", "Super Sprint", "Team Spirit", "Rolling Thunder"
    },
    Default = "Shield Breaker",
    Text = "Ability List (Select to auto-fill)",
    Callback = function(Value)
        Options.targetability:SetValue(Value)
        desiredAbilities = {Value}
    end,
})

UI.MiscShopGroup = Tabs.Misc:AddLeftGroupbox("Shop", "shopping-bag")

UI.MiscShopGroup:AddButton({
    Text = "Buy Emote",
    Func = function()
        local PackService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PackService.RF
        if PackService then
            local Open = PackService:FindFirstChild("Open")
            if Open then 
                Open:InvokeServer("Emote1")
            end
        end
    end,
})

UI.MiscShopGroup:AddButton({
    Text = "Buy Effect",
    Func = function()
        local PackService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PackService.RF
        if PackService then
            local Open = PackService:FindFirstChild("Open")
            if Open then 
                Open:InvokeServer("ScoreEffect1")
            end
        end
    end,
})

UI.MiscShopGroup:AddButton({
    Text = "Buy Extreme Ball",
    Func = function()
        local PackService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PackService.RF
        if PackService then
            local Open = PackService:FindFirstChild("Open")
            if Open then 
                Open:InvokeServer("Extreme")
            end
        end
    end,
})

UI.MiscShopGroup:AddButton({
    Text = "Buy Medium Ball",
    Func = function()
        local PackService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PackService.RF
        if PackService then
            local Open = PackService:FindFirstChild("Open")
            if Open then 
                Open:InvokeServer("Medium")
            end
        end
    end,
})

UI.MiscShopGroup:AddButton({
    Text = "Buy Basic Ball",
    Func = function()
        local PackService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PackService.RF
        if PackService then
            local Open = PackService:FindFirstChild("Open")
            if Open then 
                Open:InvokeServer("Basic")
            end
        end
    end,
})

UI.MiscClaimGroup = Tabs.Misc:AddRightGroupbox("Claim Rewards", "gift")

UI.MiscClaimGroup:AddButton({
    Text = "Claim Level Rewards",
    Func = function()
        local LevelService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.LevelService
        if LevelService then
            local RF = LevelService:FindFirstChild("RF")
            if RF then
                local ClaimLevelRewards = RF:FindFirstChild("ClaimLevelRewards")
                if ClaimLevelRewards then
                    ClaimLevelRewards:InvokeServer()
                end
            end
        end
    end,
})

UI.MiscClaimGroup:AddButton({
    Text = "Claim Quest Rewards",
    Func = function()
        local QuestService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.QuestService
        if QuestService then
            local RF = QuestService:FindFirstChild("RF")
            if RF then
                local ClaimAll = RF:FindFirstChild("ClaimAll")
                if ClaimAll then
                    ClaimAll:InvokeServer(true)
                end
            end
        end
    end,
})

UI.MiscClaimGroup:AddButton({
    Text = "Redeem All Codes",
    Func = function()
        local function fetchNewCodes()
            local success, data = pcall(function()
                return httpGet("https://beebom.com/haikyuu-legends-codes/")
            end)
            if not success or not data then
                return {}
            end
            local newCodes = {}
            local processed = {}
            for line in string.gmatch(data, "[^\n]+") do
                if string.find(line, "(NEW)") then
                    local code = string.match(line, "(%u+[%u%d_]+)")
                    if code and not processed[code] then
                        processed[code] = true
                        table.insert(newCodes, code)
                    end
                end
                if #newCodes >= 3 then
                    break
                end
            end
            return newCodes
        end
        local newCodes = fetchNewCodes()
        if #newCodes > 0 then
            for i, code in pairs(newCodes) do
                local CodeService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.CodeService
                if CodeService then
                    local RF = CodeService:FindFirstChild("RF")
                    if RF then
                        local Redeem = RF:FindFirstChild("Redeem")
                        if Redeem then
                            Redeem:InvokeServer(code)
                        end
                    end
                end
                task.wait(0.01)
            end
        end
    end,
})

UI.GameJoinGroup = Tabs.GameJoin:AddLeftGroupbox("Game Modes", "gamepad-2")

UI.GameJoinGroup:AddButton({
    Text = "Chaos Mode",
    Func = function()
        local PartyService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PartyService.RF
        if PartyService then
            local RequestTeleport = PartyService:FindFirstChild("RequestTeleport")
            if RequestTeleport then 
                RequestTeleport:InvokeServer("ChaosMode")
            end
        end
    end,
})

UI.GameJoinGroup:AddButton({
    Text = "1v1 Mini Map",
    Func = function()
        local PartyService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PartyService.RF
        if PartyService then
            local RequestTeleport = PartyService:FindFirstChild("RequestTeleport")
            if RequestTeleport then 
                RequestTeleport:InvokeServer("OnesMini")
            end
        end
    end,
})

UI.GameJoinGroup:AddButton({
    Text = "2v2 Ranked",
    Func = function()
        local PartyService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PartyService.RF
        if PartyService then
            local RequestTeleport = PartyService:FindFirstChild("RequestTeleport")
            if RequestTeleport then 
                RequestTeleport:InvokeServer("Twos")
            end
        end
    end,
})

UI.GameJoinGroup:AddButton({
    Text = "3v3 Ranked",
    Func = function()
        local PartyService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PartyService.RF
        if PartyService then
            local RequestTeleport = PartyService:FindFirstChild("RequestTeleport")
            if RequestTeleport then 
                RequestTeleport:InvokeServer("Threes")
            end
        end
    end,
})

UI.GameJoinGroup:AddButton({
    Text = "4v4 Ranked",
    Func = function()
        local PartyService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PartyService.RF
        if PartyService then
            local RequestTeleport = PartyService:FindFirstChild("RequestTeleport")
            if RequestTeleport then 
                RequestTeleport:InvokeServer("Fours")
            end
        end
    end,
})

UI.GameJoinGroup:AddButton({
    Text = "6v6 Ranked",
    Func = function()
        local PartyService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PartyService.RF
        if PartyService then
            local RequestTeleport = PartyService:FindFirstChild("RequestTeleport")
            if RequestTeleport then 
                RequestTeleport:InvokeServer("Sixes")
            end
        end
    end,
})

UI.GameJoinGroup:AddButton({
    Text = "Training",
    Func = function()
        local PartyService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.PartyService.RF
        if PartyService then
            local RequestTeleport = PartyService:FindFirstChild("RequestTeleport")
            if RequestTeleport then 
                RequestTeleport:InvokeServer("Training")
            end
        end
    end,
})

local MenuGroup = Tabs["UI Settings"]:AddLeftGroupbox("Menu", "wrench")

MenuGroup:AddToggle("KeybindMenuOpen", {
    Default = Library.KeybindFrame.Visible,
    Text = "Open Keybind Menu",
    Callback = function(value)
        Library.KeybindFrame.Visible = value
    end,
})

MenuGroup:AddDropdown("NotificationSide", {
    Values = { "Left", "Right" },
    Default = "Right",
    Text = "Notification Side",
    Callback = function(Value)
        Library:SetNotifySide(Value)
    end,
})

MenuGroup:AddDropdown("DPIDropdown", {
    Values = { "50%", "75%", "85%", "90%", "100%", "125%", "150%", "175%", "200%" },
    Default = "75%",
    Text = "DPI Scale",
    Callback = function(Value)
        Value = Value:gsub("%%", "")
        local DPI = tonumber(Value)
        Library:SetDPIScale(DPI)
    end,
})

MenuGroup:AddToggle("ReduceMotion", {
    Text = "Reduzir movimento",
    Tooltip = "Encurta as animacoes de abas e do botao flutuante",
    Default = false,
    Callback = function(value)
        Library.Motion.reduced = value
    end,
})

MenuGroup:AddSlider("UICornerSlider", {
    Text = "Corner Radius",
    Default = Library.CornerRadius,
    Min = 0,
    Max = 20,
    Rounding = 0,
    Callback = function(value)
        Window:SetCornerRadius(value)
    end
})

MenuGroup:AddDivider()
MenuGroup:AddLabel("Menu bind"):AddKeyPicker("MenuKeybind", { Default = "RightShift", NoUI = true, Text = "Menu keybind" })

MenuGroup:AddButton("Unload", function()
    Library:Unload()
end)

Library.ToggleKeybind = Options.MenuKeybind

Library:SetConfigFolder("SAGEBAIT")
Library:BuildConfigSection(Tabs["UI Settings"])
Library:LoadAutoloadConfig()