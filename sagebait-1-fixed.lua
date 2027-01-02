-- ===== teardown base (Etapa A) =====
local SESSION_ID = game:GetService("HttpService"):GenerateGUID(false)
local SESSION_TAG = "sb" .. string.sub((SESSION_ID:gsub("-", "")), 1, 12)
local SESSION_KEY = "SAGEBAIT_SESSION_" .. tostring(game.PlaceId)

local Maid = {}
Maid.__index = Maid

function Maid.release(item)
    local kind = typeof(item)
    if kind == "RBXScriptConnection" then
        pcall(item.Disconnect, item)
    elseif kind == "Instance" then
        pcall(item.Destroy, item)
    elseif type(item) == "function" then
        pcall(item)
    elseif type(item) == "table" then
        if type(item.Destroy) == "function" then
            pcall(item.Destroy, item)
        elseif type(item.Unload) == "function" then
            pcall(item.Unload, item)
        end
    end
end

function Maid.new()
    return setmetatable({ _items = {}, _dead = false }, Maid)
end

function Maid:Give(item)
    if item == nil then
        return item
    end
    if self._dead then
        Maid.release(item)
        return item
    end
    table.insert(self._items, item)
    return item
end

function Maid:Forget(item)
    local items = self._items
    for i = #items, 1, -1 do
        if items[i] == item then
            table.remove(items, i)
            break
        end
    end
    Maid.release(item) -- sempre desfaz, mesmo se nao estava na lista
end

function Maid:Clean()
    local items = self._items
    while #items > 0 do
        Maid.release(table.remove(items))
    end
end

function Maid:Destroy()
    self._dead = true
    self:Clean()
end

local SESSION_MAID = Maid.new() -- cada execucao usa o proprio Maid (upvalue)

local function track(item)
    return SESSION_MAID:Give(item)
end

local function untrack(item)
    SESSION_MAID:Forget(item)
end

-- ===== utilitarios (Etapa B) =====
local Compat = {}

-- roda fn com a identidade elevada; restaura sempre que conseguiu ler a anterior.
-- sem leitura nao ha como restaurar: nao eleva.
function Compat.withIdentity(level, fn, ...)
    local okRead, restore = false, nil
    if type(Compat.getthreadidentity) == "function" and type(Compat.setthreadidentity) == "function" then
        okRead, restore = pcall(Compat.getthreadidentity)
    end
    if not (okRead and type(restore) == "number") then
        return pcall(fn, ...)
    end
    pcall(Compat.setthreadidentity, level)
    local out = table.pack(pcall(fn, ...))
    pcall(Compat.setthreadidentity, restore)
    return table.unpack(out, 1, out.n)
end

-- espera uma condicao por no maximo timeout segundos
function Compat.waitUntil(predicate, timeout, step)
    local deadline = os.clock() + (timeout or 2)
    step = step or 0.05
    while true do
        if predicate() then return true end
        if os.clock() >= deadline then return false end
        task.wait(step)
    end
end

-- ===== hub de __namecall (Etapa C): um dispatcher, instalado so enquanto ha regra ativa =====
-- byTarget[alvo] = regras desse alvo, na ordem de registro. O dispatcher so olha essa lista.
Compat.hub = { rules = {}, byTarget = {}, state = nil, mt = nil, dispatcher = nil }

function Compat.hub.makeDispatcher(original, state)
    return function(self, ...)
        local hub = Compat.hub
        local targetRules = hub.byTarget[self]
        if not state.active or not targetRules then
            return original(self, ...) -- caminho quente: sem tabela e sem getnamecallmethod
        end
        local method = Compat.getnamecallmethod()
        for _, rule in ipairs(targetRules) do
            if rule.target == self and rule.method == method and rule.enabled() then
                if rule.override then
                    -- o original roda no maximo uma vez: se a regra falhar depois dele, devolvemos o resultado dele
                    local originalStarted, originalOut = false, nil
                    local function callOriginal(...)
                        originalStarted = true
                        originalOut = table.pack(original(...))
                        return table.unpack(originalOut, 1, originalOut.n)
                    end
                    -- ... nao pode ser usado dentro do closure do pcall (Luau: "Cannot use '...' outside of a vararg function")
                    local args = table.pack(...)
                    local okRule, out = pcall(function()
                        return table.pack(rule.override(self, callOriginal, table.unpack(args, 1, args.n)))
                    end)
                    if okRule then
                        if out[1] == true then
                            return table.unpack(out, 2, out.n)
                        end
                        if originalOut then
                            -- regra chamou o original e nao marcou como tratado: nao roda o original de novo
                            return table.unpack(originalOut, 1, originalOut.n)
                        end
                    else
                        if originalStarted and not originalOut then
                            error(out, 0) -- erro veio do jogo, nao da regra: propaga como antes
                        end
                        warn("SAGEBAIT: hook error: " .. tostring(out))
                        if originalOut then
                            return table.unpack(originalOut, 1, originalOut.n)
                        end
                        -- erro antes do original: cai no passthrough abaixo, que roda o original uma vez
                    end
                elseif rule.before then
                    local data = ...
                    if type(data) == "table" then
                        local okBefore, err = pcall(rule.before, data)
                        if not okBefore then
                            warn("SAGEBAIT: hook error: " .. tostring(err))
                        end
                    end
                end
            end
        end
        return original(self, ...)
    end
end

function Compat.hub.add(rule)
    if rule.target == nil then return end -- alvo nao encontrado: regra inerte
    table.insert(Compat.hub.rules, rule)
    local targetRules = Compat.hub.byTarget[rule.target]
    if not targetRules then
        targetRules = {}
        Compat.hub.byTarget[rule.target] = targetRules
    end
    table.insert(targetRules, rule)
end

function Compat.hub.install()
    local hub = Compat.hub
    if hub.state then return true end
    if not (Compat.getrawmetatable and Compat.setreadonly and Compat.getnamecallmethod) then return false end
    local mt = Compat.getrawmetatable(game)
    if type(mt) ~= "table" or type(mt.__namecall) ~= "function" then return false end
    local state = { active = true, original = mt.__namecall }
    local dispatcher = hub.makeDispatcher(state.original, state)
    if not pcall(Compat.setreadonly, mt, false) then return false end
    local ok = pcall(function() mt.__namecall = dispatcher end)
    local locked = pcall(Compat.setreadonly, mt, true)
    if not ok then return false end
    if not locked then
        -- o hook ja esta ativo; so a metatable ficou gravavel. Segue instalado e avisa.
        warn("SAGEBAIT: could not re-lock game metatable after installing the namecall hook")
    end
    hub.state, hub.mt, hub.dispatcher = state, mt, dispatcher
    return true
end

function Compat.hub.uninstall()
    local hub = Compat.hub
    local state = hub.state
    if not state then return end
    state.active = false
    hub.state = nil
    local mt = hub.mt
    -- so desfaz se ainda formos o topo; senao ficamos como passagem
    if mt and rawget(mt, "__namecall") == hub.dispatcher then
        if pcall(Compat.setreadonly, mt, false) then
            mt.__namecall = state.original
            pcall(Compat.setreadonly, mt, true)
        end
    end
end

-- chamado em cada toggle que muda uma regra
function Compat.hub.refresh()
    for _, rule in ipairs(Compat.hub.rules) do
        if rule.enabled() then
            return Compat.hub.install()
        end
    end
    Compat.hub.uninstall()
    return true
end

function Compat.hub.destroy()
    Compat.hub.uninstall()
    Compat.hub.rules = {}
    Compat.hub.byTarget = {}
end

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
        Compat[name] = value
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

    -- Etapa B: sem probe (BindableEvent + espera) e sem fallback que dispara conexoes de terceiros.
    local native = grab("firesignal") or grab("fire_signal")
    publish("firesignal", native and function(signal, ...)
        return Compat.withIdentity(2, native, signal, ...)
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
    local prior = rawget(genv, SESSION_KEY) or genv[SESSION_KEY]
    local carried = type(prior) == "table" and prior.vault or nil
    if type(prior) == "table" and type(prior.unload) == "function" then
        pcall(prior.unload)
    end

    local function sweepTags(tags)
        if not tags or #tags == 0 then return end
        local tagged = {}
        for _, name in ipairs(tags) do
            tagged[name] = true
        end
        local players = game:GetService("Players")
        local holders = {}
        if type(gethui) == "function" then
            local reached, container = pcall(gethui)
            if reached and container then table.insert(holders, container) end
        end
        table.insert(holders, game:GetService("CoreGui"))
        if workspace.CurrentCamera then
            table.insert(holders, workspace.CurrentCamera)
        end
        local pg = players.LocalPlayer and players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if pg then table.insert(holders, pg) end
        for _, holder in ipairs(holders) do
            for _, child in ipairs(holder:GetChildren()) do
                if tagged[child.Name] then child:Destroy() end
            end
        end
        -- CLIENT_BALL_%d+ e nome do jogo: so filtra os modelos, nao e tag nossa
        for _, model in ipairs(workspace:GetChildren()) do
            if model:IsA("Model") and model.Name:match("^CLIENT_BALL_%d+$") then
                for _, child in ipairs(model:GetChildren()) do
                    if tagged[child.Name] then child:Destroy() end
                end
            end
        end
        for _, other in ipairs(players:GetPlayers()) do
            if other.Character then
                for _, child in ipairs(other.Character:GetChildren()) do
                    if tagged[child.Name] then child:Destroy() end
                end
            end
        end
    end

    local session = {}
    session.vault = carried
    session.id = SESSION_ID
    session.maid = SESSION_MAID
    session.namecall = Compat.hub
    session.tags = {}
    session.unload = function()
        for _, key in ipairs({ "releaseVault", "releaseEmotes", "releaseHush", "releaseCardFlash", "releaseLines", "releaseAntiLag" }) do
            local fn = session[key]
            if type(fn) == "function" then pcall(fn) end
        end
        if session.ui and type(session.ui.Unload) == "function" then
            pcall(function() session.ui:Unload() end)
        end
        -- namecall antes do Maid: o hook pode chamar regras que referenciam instancias do Maid
        if session.namecall then pcall(session.namecall.destroy) end
        SESSION_MAID:Destroy()
        pcall(sweepTags, session.tags)
    end
    genv[SESSION_KEY] = session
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
    -- imagem de fundo da janela: cole aqui o asset do Roblox (rbxassetid://ID) da imagem enviada. Vazio = sem imagem.
    local WINDOW_BG_IMAGE = "rbxassetid://90476474549650"

    local Lib = {
        Options = {},
        Toggles = {},
        Theme = Theme,
        FontBody = FONT_BODY,
        FontHead = FONT_HEAD,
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
    -- quadros do GIF do botao flutuante (JPEG 108 px em base64), na ordem do GIF.
    -- Cada quadro vira um arquivo no workspace do executor e um asset (getcustomasset).
    local FLOATER_FRAMES = {
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMEAQUGBwL/xAAoEAEAAgEEAQMDBQEAAAAAAAAAAQIDBAURIRIGQXETMWEUI1FSgbH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABPfS5seCM2SnhSZ4r5dTPxAIASY8VssT4d2jvx/AIxm0TWeLRxLAAAAAAAAAN76a22uqvfNkrzFeoj8rHrjT/ptdpqVmZx/Rjj557RemtfiwZqxk6t8/d0+76LT77o4rOaK5qd47T7fj4B59bVZrYa4ZvzjrWaRHjHUTby/wCrexc5N001Ld0iZiY49u2M+za/DlnHbT2tMT96zzEt3sW3U2/y1GstWMsxxFf6wD49T7Xjrxl01YjrmYhzFqzWZiYmJh0u97vizY/pY5jmPeGhyajyx2p4xzaeZngFcAAAAAAAGYnieYWsO46vDERTNbiPaVQBs8u/a/LjpjtmnwpHFa/wp5tXnzz+5ltP+oAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAQFAgMGBwH/xAArEAACAgEDAgUCBwAAAAAAAAAAAQIDEQQFMRIhBhNBUWEHIhUyM1KRscH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGUIynJRgm5PhIsr9ns0WhWq1slDqajCpP7pPGf4AqwZdXwuME7S6OvW1S8hON0eY5ysAV4Nl9NlFjrti4yXozWAAAAAAAAAAAHW+CdrhdOzUaiKwsKKY+o2VuemjH9JUfbjjOe/+EXw1ucKrIwsfS184ydLvGi02/aNLzoxvh3rk/T4A8+lq7pUQok4uuEHCK6I5ScurnGefXn04LDw1bP8X0yfeEVJPt6d3/Zpu2TcKrXW9O5NPmLTTL/Ytuq22M79ZOKuaxj9q9gMvFmlrujGdcV1Jcrk5CdcoNprg6Tfd2qur8qtrK7ZRRT1SdM61FNzeW8cY9gIoAAAAAAAAAA+p44JNW4aqrtG2WPZsigCyt3zX21wrne3CH5Y+xEu1movbdts5Z5y+TQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAQBAgMFBgf/xAAqEAACAgIBAwMDBAMAAAAAAAAAAQIDBBEFITFBBhITIlFhByMygaGxwf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDw0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSbaSW2/CJ13GXYuIsnK1WpP2whv6pdP9AQAVJOPirJrl8TfyR7xfbQEUF1lcq5uM4tSXhloAAAAAAAAAAAdR6O4qOTOeRcukdKOy79QofHymPCC1UqF7dfffX/hg9NcjXVbGE37ZL/J0nM4GPz2ItXRjkQ61yfj8P8AAHn8su6VEKJOHxwg4R/bjtJy93fW+/nv47E/05ZJ8tjRenCKkn08dX/fUw3cNyFVrrljybXmPVM3/BcbXx0Z35k4q1rWu+kBT1ZhVzStpgk0uuvJycoSi9ST6HSc9ylV1aqra2n32aOeSnTOCim5tNtrtr7ARQAAAAAAAAABVNp7T0SqeSyqtKNstL7kQAbS3ns+2uFcrfoh/Fa7EO/Nyb23bdKW++33I4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAQGAgMFAQf/xAArEAEAAgEDAgQEBwAAAAAAAAAAAQIDBAURITEGEhNBIjJRcQdSYYGRscH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A+GgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2tZtaK1iZme0Qn6ja8uj0kajVTFJvPlpjifinp3+wOePUnTaWNVjmMXPq17xM9JgEUZ5Md8V5pkrMWj2lgAAAAAAAAC0+DtspntfPniOI4iIk/EGnp7pgrSOMXoR5fvz1/wAaPDe5Uw5a0yT5bR+3mWTdtHpd90cVnLFc9euO8+0/T7AoFtZnvgpgtk5x0pNK14jpWbebj+eqf4byXtu2nraZmlYtExx2r1n+5a82x7hiyzjnB5uvzVtHEu9su3YdspfLq719aY4mPy/oDHxXpMeWIyYqxExHWY7yqdqWrPEwsO+7rjz09LHMcx7w41tVM4b44iPjnm08AigAAAAAAAduyTi1+pxdKZbcfTlGAdHJvevyY64757Tjp8tfoiZtVnzTM5ctrc9+ZaQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAMBAQEBAAAAAAAAAAAAAAMEBgUCAQf/xAAoEAEAAgIBAgQHAQEAAAAAAAAAAQIDBBEFMQYSIUETIjJRYXGBI8H/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A/DQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB9rWbWitYmZntEJM+C+C/kyceb3iPYEQlza+fBPGfDkx9vrpMd4iY7/iYn9St6vTcm7rzk162m1e8cegOePeTHfFeaZKzW0d4l4AAAAAAAABp/BvTabOXJmyxE8cRWJc/xVgnX63sV44rPE1/McLPhvqdNbNFcnyz9+eOWm6vo6HXdatpzRj2Kx8t/+SDB5uo7mfBTBm2cuTFSlcda2tzEVrMzWP5zPH7aPwTbLF7eebTj8vFfXtH2Uq+FtmuT/XLj+Hz9UT3aTWto9J1fJN6+eI9ZgHK8VaNMt/i1iIv7snfHakzzHaeJl3uu9artzFcftPs419q1sNsURHFrczPHrIK4AAAAAAACfFt7GL6Mto/qABdv1XdvSKW2LzSO1efSFbJmyZJ5yXtb9yjAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAf/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAIFAwQGB//EACYQAAICAgECBgMBAAAAAAAAAAABAgMEEQUSIQYxQWFxgSIyQlL/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAnTVO+6umtJzskox3JJbb0u77L7AgDbycDJwr4V5dPRJzceltPvGWmu3uX+d4RujiRyMdfsupLe/oDlQTuqnTY4WRakvNMgAAAAAAAAAAAF/wCGeIXJV5ak0pdGo789lHdVOm2dVkXGcHpp+jLvw3yscO1Qt0l/p+p1mZhcJzThdkJQta05xem/kDhOFwbM/kKqq4tpSTk16I9ejU44MappPpjo0ONwOJ4WpTolBKX9t72Y+U8R4VFe1am9fywOX8R4NFnXLspLyfqjkJ1yg2n6PW15FxzPMLMsfQ218FXblTnRGjsq4vekvN+4GAAAAAAAAAAADLXkXVv8LJL7MQA2HmZL3u6ff3MMpSl+0m/lkQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAf//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAMBAQEBAAAAAAAAAAAAAAMEBQYHAQL/xAApEAEAAQMDAwIGAwAAAAAAAAAAAQIDBAURIQYSMRNBIjJRYXGBBySx/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APDQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAS42Pdyr0WbFPdcmJmI3iPETM+ftEgiHV9D6ROoarVhZFrea7MXaN4344n29tnSdT9CWKLU3MObduqfi58A8wFjNwr+Fc7L9E0/SZjiVcAAAAAAAAGpg6bVk6Zm34+e1FNVNPvMe7LbvTmrRhXYou7dv1n/HTY+h9PZ+TF+J9PunebfftTuD5/FWn5FvKvap8VuiKPTomOO76u41mqZjurnjt3ifMQhxsvC07C9KzNuLNM7cTxDD1nqHEotVxF+PtEcgxuparOVizbuRRE7/DXMeP24a9j3LVMV1UV+lVMxRXNPFW07cS0NW1KnKubUTM0xO+ypkahkX8Oxh11/17G/ZRHjeZ3mfyCoAAAAAAAAltZF61MTbuVR+0QCxObk1b73q+fuhqrqq+aqZ/MvyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAMBAQEAAAAAAAAAAAAAAAMEBQYHAv/EACwQAQABBAECBAQHAQAAAAAAAAABAgMEEQUSIQYTMUFRYXGBBxUiJDIzkbH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABLjY93KvRZsUddyYmYjcR2iJmfX5RIIh1vgTifzDla8LIt96rMXqImN9u0/wCadL4n8CY9NrzMSbVqqY6p37T9geWiznYN/Bu9F+iY+E67SrAAAAAAAAA1MLjZyOKzciP7LUU1U0x7x7stu+HOWpw7sW72uj4z/wAdNj8F4ezsmL8TNuKp3Nvr1TsD8KcC/ayr3KR1UUxR5dEx26vi7bmqurdVc9tbid7iEWPlYXH4UW7M0U2Ke3b02wuZ8RYlNqqIvxr2iO4MjxJVZy8byrk0b3+mufb7uFvY9y1TFc0V+VVVMUVzTMRVqfaV/luSjKuaomemJ9FW/wAhkX8Kxh11/t7G5ooj03M7mfqCoAAAAAAAAltZF61O7dyqPuiAWKs3Jq3u9X3+aGquqr+VUz9ZfIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAMBAQEAAAAAAAAAAAAAAAMEBQYCB//EACoQAQACAgEDAwIGAwAAAAAAAAABAgMEEQUGIRIiMUFxBxMyUYGRFSNh/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJdfXy7OSceGnqtFLXmOePFYmZn+okEQ7LsDpP+Q6hm09jH7q465q8xz4nif644lvd1di6+PHN9O2PHMx6vP0kHy8Wd3Sz6WX0Z6TX9pmPEqwAAAAAAAANTW6bObo+1tR+vFasxWPma/Vlt7tzq1dTJGLPx6J8efiY/aXR6nb/b+5sxmraaVmefy5vxUE/wCFGlsa+TY6n7qRav5dOPHqj6y6/rduZtN7ccRzEz5iHjDuaehpRTFOOuGvtjz4iWB1ruHUritWM/2j5Bj9zTi3MEYsnoi3Pi8+OP5cPl18uKtclsd4x3mfReazEW4njxP1+F7q3UI2snstPpj4V9nqGxsamvq3v/o14mMeOPiOZ5mfvMgqAAAAAAAAJcWzmxTzjyWj+UQCxO7szzzmv5/6hte1v1WmfvLyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAMEAgUGB//EACwQAQACAgECBQEIAwAAAAAAAAABAgMEEQUhBhITIkExByMyUWFxgZEVUqH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABLr6+XZvamGk3tWlrzEfFaxMzP9RIIh2n2f9I/yHUM+nsYvfSlcsRMc9p79/044lu/FXgXXxY5vpTjxzx5u/x/QPMBY3NPPp5PJnpNZ+JmPqrgAAAAAAAA2eDp05ejbO1H48V6z5Y/1+Zaxv8Aw51amreMWxxNJjjv9Jj8pdFqeHvD+3s+tW80rM8+lN+Kgs/ZRpbGtOz1P3Ui9fTpx280fLrOt25m1r2iOO8TM8xDHFuaejpVpS1K4Y9sd+zn+teIdSuK1Yz8/wDQafxN6W5hjHk8lbRPa09uP5cRlwZMda3tjvGO/PkvNZiLcTx2/P6L3VeoRtZfZa3lie0K+z1DY2dXX1cl/uNes1x0j6RzPMz+8yCoAAAAAAAAlxbObFP3eS0fyiAWJ3dm0TE5rzz+qG1rW/FaZ/eWIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAMBAQEAAAAAAAAAAAAAAAMEBQYHAf/EACwQAQACAgECAwYHAQAAAAAAAAABAgMEEQUhBhIxBxMUIjJBFSNRYXGBkWL/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABLr6+XZvamGk3tWlrzEfatYmZn/IkEQ7X2fdI/EN/PqZ8X5mOlcsRNeflnv/nHDY8VeBcOGlr6U46dvN3B5kLG5p59PJ5M+O1Z+0zHqrgAAAAAAAA0sHTpydG2dqPrxXrPl/5n1lmt3w91amreMWxETjntPPpMfpLotPoPh7b2IzRkmtZnn3U34rALfso09jV+I6nE2xxkj3dOO3mr93V9av3tbJbjjvEzPMRCPHvaWjpVx47UjDHyxxPaHP8AW/EepGK1a5+f29QZHiacO7hjHeaVtE9rz9v7cTkwZMda3tjvGO/PkvNZiLd+O36+i71Tf+KyfLa3lj0QbPUNjZ1tfWyXn3GvXy48celeZ5mf5mZBVAAAAAAAASY8+XH9F7R/aMBNO3sTzzlvPP7optNvqmZ/l8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAf/Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAQADAQEAAAAAAAAAAAAAAAMEBQcGAf/EACkQAQACAgECAwkBAQAAAAAAAAABAgMEEQUGEiExBxMUIjJBUWFxYoH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACuvrZtmbxgxzeceO2S3H2rWOZkEh0P2ddr363GzTNqRa2t4ZtFqRPFbRE15ZPeHYdNOL/CxjxzXz+bymJ/HAOZi+3qZtPLOPPjtS37jjlAAAAAAAAAGbTRtfpmXaiPPHevMf5n7sJu+g9Tx4OcG1WLYrR4ZifSY/Et/wBO7f6Fm2YzRsW936xivaOAb72TYNnp2lk3IvfFOxf5eOYnwx5N71vNa2S98uTm3PPN5SjqWlq6lcdMlIx0iIjifR53rncWrOK0RmieftwDV90+53aRF/DW8T9U+rxN8OSlK5LY7xjtMxW81ni3H4lm9T3/AIrLzW08R6I7PUdrZ1dfUy5ZnX1omMWPnypzPM8f2QYgAAAAAAACmPNlx/Re0f8AUwFp2s8xMTlvxP7Sm029Zmf6+AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAQADAQEAAAAAAAAAAAAAAAMEBQYHAf/EACsQAAICAQIDCAEFAAAAAAAAAAABAgMEBREGIUEHEhMxMlFxgSJCYZGhsf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDw0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACuPjXZPieBXKfh1uyfdXpivNgSB6R2ecLPWqL3kYsXLGaU1OC5JpSi/srxhwHDCUlixrrcef5fjJP226geZAvl4t2Ja674ShJe623IAAAAAAAAAAABmRwpvTp5SXomk1+z6/yYZutD1KqpPGy4qVMl3Wn5NexvdM4e0S3KVzypOtPdVza2+N+oHSdlNGRp+myyG5QeRPePR93bb+zc61fJ2SlbPeW/65f4SWp4WNjRhG2Krgtk10Oc13iHFnU0rov65gazirwM2K76ipJ+rqcTKqyNascJKuTajNx5Nr2Zm6nnPKt3UnsvIlk6jk5OJj4lljePjJqqvpHd7t/LYGIAAAAAAAAAABSF1lfonJfZMAWeVe007Z7Pz5knJy8238nwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAMCBAUGBwH/xAArEAEAAgIBAwIFAwUAAAAAAAAAAQIDBBEFEiEGMQcyQVGBE0JxFBVhoeH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACXBrZtiMs4cc3jFjnJfj9tY45n/cAiHTPh56Ut1nWzW2Natra14pkrakTxzHNfyesfQlNLujUrjpNZ+vi3P24j3BzMT7erm1Ms48+O1LR9445QAAAAAAAAAvP6K/8Abp2uPlvEWj7RMeJWbN9D6lix1nW3KxbDeO2Yn2mPsz3S+gdCvsxmnZtakeYx3tHH/QbN8LMGfp3Sf1rTbHbZtNo48T2+zJ9Zz2/VtbLfm3d+6ff+Ec9W0sGtWtclYpTxEx9Gt9d9Rat8cxGaLfjyDGeqpwbvb39tbRPzfVpl8OWmOmW2O8Y7zMVvNZiLce/ErrqW7O1lm0WtMfRRtdQ2drX19fNltODWr24cfPikT5nj+ZBaAAAAAAAAK6ZslPkvaPyoASzsZpiYnLfif8o5mZ95mXgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAIDBAYHBQH/xAArEAACAgECBQIFBQAAAAAAAAAAAQIDBAURBhIhMVETQQciQmFxFDKBodH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABbTj23V3WVxTjTDnm+ZLZbpe/fq12AqB1b4ecKvV8G2y+mErKLHTZFqMvmXbbz3MXjLgevFlJYnpwcXtFfVv46AczBfl4l2Hc6siuUJLyigAAAAAAAAAAAM2eDKOmxytu1nLJeE10Zho9rRdTqhF42bFTpkuVp+6Nh0fR+H1kLId0pbPeMLJdF/oG1fDXGv0zRa/U5oTyG5tdtk+y/pGRq1/JY5zn82/wBXv+CNutYdVCfqx5I9E17Gr65xHjWVtK3m+2wHncUyozNnPljJJvdLqajbjX01VW202QrtTdcpRaU0u+3kv1DL/U2ue7f5IZedk5kKYX2ylCmChVBvpCPheAMYAAAAAAAAAACcLZw/bNr+SAAsd1jTTnLZ/cg233Z8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAIEAwYHBf/EACgQAQACAgEDAwQCAwAAAAAAAAABAgMEEQUhMQYSQQcTUWEUIjKBof/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMuHXyZqZr44rNcNPffm0RxHMR25895jtAMQ6t9OfTE9W0sts+OlsmDJOK8c1t3+OPz58sHrT0Ri1rWrq/bpNJ4rXj+3PzHbyDmAsbunn0s04tjHalo/MeVcAAAAAAAAF22jaOmRtcT2ye236iY7Kb2ei9Tx4YnX3KxfDaPbMT4mGw9H6X6ejZjYnJM8TzWmS3MQDavptq5ul9GpOX3UtsTN5jxxE+I/4s9Wz+y82vfi0T5t35Y8vXNLFgjjLX2V7RMfDWOuepdbJjmtcvPPxwDz/VOTBtzH3OImOZ547y1LLq7GHDhzZsOSmLNEzivasxF4jzx+WXf2/wCVl9/M/pDa3djapipny2tTDSKY6zPalfxEfAK4AAAAAAACVcl6f42mP9ogJzlyTHE3t3/aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAIEAwYHBf/EACoQAQACAQIFAwMFAQAAAAAAAAABAgMEEQUGEiExE0FhBxQiFVFxkbHR/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AOGgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAy4NPl1EZZxRWfSxzkvvaI2rHnzPfz4juDEOo/Tnlr9V0uW2orSb4LRjtEzW3mItX+UudOSMOn6q6b08c1ntEx+UT7x2BywWddotRoc04tTjtS3tvHlWAAAAAAAABd+ytPDbamInet4ifisx5/tSexwXidMG+DVVi2G0dMxPiY/aWwcK4Xy9bUxntkttE71x3tvEf9Bs/0z0mXh3CK5Mu9Lai0328bR7f49Hi+fpva97x1dXm3uwX43osOmrFcteinaNp8Na43zLpr45rXL1fGwKPNGTBrOn1emJiZ3nbu0/Jpc+PT49RfDkrgyzMY8k1mK2mPO0+7PxDWfdZerefhi1Gs1GoxYcOXLa2LDXpx037Vj4gFcAAAAAAABKt7UnetphEBP1cnf8AO3f5Q33AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAQCAwUGBwH/xAAnEAEAAgIBAwQCAgMAAAAAAAAAAQIDBBEFITEGEhNBImEHcRRCkf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAL2vrZdj5PhrE/HjnJbm0RxWPPnz/QLI6b/HHpueq4Ms7FKTbBNa2iZrPa0Rav8Aa/609D4db3V1/jxzX6mPyi33HYHKxJ3tHY0M04tjHak/XMeUYAAAAAAAAE2uja3Tb7MRMzS8c9v9Z+/+oTMdF6nTX5wbNYthtHExPiYn6ln+mdI6Bk2Yzzlt7YnmMd7doBsn8X6ubp/S/nyc0nYv7oie3FfEMt1nNMZLWyX/ACifNp55R56zpYNaIpkr8dO0cfTXOt+pdW+Oa1y+79cAgeqMuHcrWMvtiYnz9y02+tmpgrsWxXjBe01pkms+20x5iJSOo7n+Vl90TPbxytZ93Yz4MOvkyWnDhjjHj5/GvPeeI/YI4AAAAAAACquS9J5raYUgK5zZJ55vbv8AtTMzPmXgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMEBQYHAgH/xAAsEAEAAgIBAQYFBAMAAAAAAAAAAQIDBBEFBhITITFBBxQiUYEjMnGRQmGh/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AOGgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAl19bNszeMFJvNKWyW49q1jmZ/oEQ6R8O+zc9Xw5Z2MNecHdi0XrE/TaO9WfytdsuwuLUi8a0Y8cx5z3o4tWftxAOWixu6WfRzTi2Mdqz7cx6q4AAAAAAAALldK9un5NnifotHP8AE+/9qbMdE6ljwfobVYthtHExPpMT7SzvTuhdCzbMZZ2beHzzGK0+X8cg2L4Wa+bR6dbZtzX5i/Nfae76f982b61sTOS982Tm0T/nPPKCOqaOtrVpTJXw6RxHHs13rnaPVvjtWuaJ/HqDH9qcmHdpEZe7Fot5292lWw5K4ozeHfwptNYvNZ4mftytdS3fmsvMWniPRFn3tjNqYNS+Sfl8HPh4+fKsz5zPH3kFYAAAAAAAB7pkvT9tpj8vACWdjNPPOS3n/tHMzPrMy+AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP/Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMEBQYHAgH/xAAsEAACAgECBAMIAwAAAAAAAAAAAQIDBAURBiExQRITUQcUFSIyYYGRQnGh/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AOGgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAS4+Ndk+Z5Fcp+XW7J7fxiurAiB0v2ecM/F8e2WTjrxUOMJqcFyTSlF/nkS8Y8DVYqmsZV1uPP5uUk/TZAcvBYzMO/CtdeRXKL7brbcrgAAAAAAAAAABcWFJ6dPK2+maTX2ff9lMzOiajXUnj5cVKma8LT6NehnNM0DRLclXSyZOtPdVza2/fcDZfZZRdgaZK+TlB5E949n4dtv9MvrV8nZKdtm8vFzc2RfFMLHxYwjZFVwWyafQ1zXOIsadTirk1/XUDG8UzpzUvMUVJPnLuaZKmyNStdc1VJuMZuPJtdty1qWb71b4lJtLoR5Gfk5GLRi2WP3ehNVV78o7829vVgVQAAAAAAAAAAPcLbIfRNr8ngASvIuaa82ez+5G231bZ8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAMCBAUGBwH/xAAoEAACAQMDBAEEAwAAAAAAAAAAAQIDBBEFBiESEzFBYSIyUXFCUqH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABNb0oVe5116dLopuS68/W1/FYT5fzwBEk34QaaxlPk6XsDa8K9qride3ue5KModifU4NpPpaa8rOGTbp2nZVZSVtGUai4i08JActBfarplxpdx2q64f2yXhliAAAAAAAAAAAGWstHqXmmV69JOVam1KMF5lH3gtLDTru/uo21tRnKpJ48eP2ZDb2svT60VUf0J8HQ9I3HpUX3ZOMZv8Jf6Bsm2dGp6FpFtbKTlKKzN49vyWO4KsYSlOLTjnKafKKLjdNmqTmrqOF6T5NV1jdVi6bUFGpN+36AxW5Lqjcrt15cxTa+fwatXsLu3taF1Xt6lOhXz2qklhTx5x+SXUL5XVVyw8ENzeV7mNOFWbcKcVGEPUV8IC3AAAAAAAAAAA9jKUXmLa/R4AKuuX9nz8lIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAECAwUGBwT/xAApEAACAgECBQMEAwAAAAAAAAAAAQIDBAURBiEiMVESE0EHMmFxFEKh/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AOGgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAXsequxWuy+FThW5QUot+5LddK2XJ8335cgKIV2WNKuEpNvZbLcm6i2iXpurlB+Gjpn094apnjzusux8qM5RlXOmT6eS3XNLZpvZ/o9HE3DOBkuUaaFW9+Ut9tgOTgyOs6TdpWT7dvVB/bPyY4AAAAAAAAAAAM7p+hWZ+j3W46UsmE1KMPmUduxZ0nh3UtTzY41WNZDntKc4tKJf4c1t6ddFWPo8nRtJ4s06PU5L1S/PYDadD0nH0TSsbFo3ftR6m+7fyYbiTIrTlKMk0/69nEoyuLsBVetZK/SZquscY4sq3CtKxvs38AYniDLouhOvIlLeNcnWkt938J+P2arkYmRjQqnfVKEbYqUG19ya3T/wBL+oZ38u1z9PLwWcvMvy3H3p7qKSjFclFfhAecAAAAAAAAAACVKUezaIAE+qXlkAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAECAwQGBwX/xAAnEAACAgEDAwMFAQAAAAAAAAAAAQIDBAURMQYhQRITYRQVIlGBUv/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAF6mmuym6c8iFc4KPorkpb2bvZ7bLZbc9wKa6bbWlXXKTfGy3Jvotx5em6uUH8o6r0B01T9vlO10ZW9knC2qTalFeVvs/32aMfqXpnBypyVFKqk32mnx/AOWgzdV067TMqVFy38xl+0YQAAAAAAAAAAAe9VoNuXoiycSPuZFc364R5cfgp0DpjUdYzYUwosrr3/Oycdtl/fJf6Z1/7dao3P8ADg6JpXVmmQr7ySlLl7rsBtmnafj6Rg0Y1Cbrqgo889jWuociEJtxkpL4feJOZ1dgRr9X1K7+EzU9Z6wxrIOFaU5f6A8bqPKovrtjdKXvRgvbSW6b3XL8djXcvDyMOUY5VUq5SW6UlyivMzPqL/c2877Pgt5mZfmW+5kTcn4XhfC/SAsAAAAAAAAAAASpSXDaIAE+qTW27IAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP/Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAYBAgMEBQf/xAAqEAACAgEDAwIFBQAAAAAAAAAAAQIDEQQFIQYSMSJxBzJBUWEUQoGRwf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDw0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSbTaXC8mTS6e3VXKmiHfY02llLhJt+fwmBZGuc1JxhJqPMml4LSQ9IUd2+VaTUwajdDu9uO5MmnUXSO3XUKdUlRNrLlGOeQPKgbm47fdoLe21NwfyzxwzTAAAAAAAAAAACQ7dtD1HTuttjiWoUlKMVy8Ln/AFkeJD03vK0diha8Lxn7kmhtvTm46lXzhCEpcyXdhMDl/DraLr9fLcHFxqpi1Fv6tk/3RKVKlLn0/Qtr1eh2rTRqqdddePTxhNHA3nqXRQhKKsbyv2MDjb4qtVUqLrYVwb4smniPvjkhdlNkIRslXONc89kmsKXt/RvbtuP6yz0Z7M55NW/WW30U0SeKqViEF4X3YGuAAAAAAAAAABkhdZX8k5L+TGAM0tVfJYlbNr8sxNt+W2UAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMFBAYHAQL/xAAqEAACAgECBQMDBQAAAAAAAAAAAQIDEQQFEhMhQVEGMTJhcYEUIkNSof/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA+6qpWtqKeEst+EKarL7oU0wlOyySjCMVlybeEkB8pN+yPDN0UrNBrqZX1yjFvEoyWMxzh/6n+UdA3L0lotZo+ZXLl2tZ4vr5A5kDM3Lb7tvvlVZiSTwpx9mYYAAAAAAAAAAAbZ6Z2pajaNwy48+2DjBeOnQ1SSlCTUk1JPDT7Mv/AE7vC0c1C14S9n5L/Xbbsm8WLUc10XS+Tg+kvuBpm1aOzX6+nT1Jtyks/Rd2demn+j4JLpFeexWbTtu1bFWrK5x4p/yTeWyLdfUejoi+Gf7n/VgUu9VV3QnU5QSk8KUuii+zb7L6ml31cm2yClGahJx44PMZY7p+Cx3fdZa2clBvhfvnuV87nKqFWIqMcvourflgRAAAAAAAAAAASV321/Ccl+SMATy1eoksSum14bIZScvk2/ueAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMGBAUHAQL/xAAoEAEAAgEDAwMDBQAAAAAAAAAAAQIDBAUREiFRBjEyQWFxEyJSgbH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJcGDJnv04454jmZ8Q+cOLJnzUw4aTfJktFaVrHM2mZ4iIB8DM1eg1m2ZqxrMNsVotMRzx3mPdbY9L4Nw26mopP6WS9eerj3+4KMMrcNDl0Ge2LLxPE/KPaWKAAAAAAAAC5+kdupfbdXa3TOXJE1iPEcdv9VHVYL6bPfDkiYtWeG89N7zGjyRTL7eefdaNZp9k3qK5M/Fcn8qzxIOeaXT5NVnphxVm17zxERDrG26XJpdtpht2msMXbdq2baIjNimnXPte9uZebt6k0enrasWi1vtINDv8Agx5JvSen931t24nzyp+owTgy5KddMkUt09dJ5rP4n6tjvG721t56JmKz5a/JqLXwUwxStaV7z0x3tPmQQgAAAAAAAJMefLj+F7R/aMBPbV6i0cTmvMeOUM2m3ymZ/LwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMFAgQGBwH/xAAtEAEAAgEDAgMGBwEAAAAAAAAAAQIDBAUREiEGMVETFDJBQnEHYWKBkbHB8f/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDw0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAT6PS5tZnrhwUm159PktN/2umzY8OmvHVqctYyWvP0x6RH3/AKBSCe2kz0wUz2xzGK9JvW3Md6xbpmf57Jdv0nvOox4LxMe1iZpaPy/5INMbu57dl2/LFbzFqz3raGkAAAAAAAADuvAWnx6WmXUZeLZbzEViO/Eef+sfxG0WTNmw7hir1Y609nkmv09+yn8ObxXR5aVzccV8pl3el3PQ6nDNLXpNbRxNLeUg8kX3hPQ5c2t96rWYpijtb9TqsnhzYb5fbzTopNuOOuYrM+kMs+77XteCcOminFY44qCq8Taat9PF78czHn6OPzYpxTEcxPMc9vl3W+877bXTNccdNPRUWzWnHNePinm0+oIgAAAAAAAElM2XH8F7R+6MBPbWam0dM5rzHp1dkNrWtPNpmfu+AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMFBAYHAQL/xAAsEAEAAgEDAgQDCQAAAAAAAAAAAQIDBAUREiEGMUFRE2FxBxQyQoGRofDx/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AOGgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACfRaTNrc9cOnpNrT7eiy3/bMezfC0lo6tResZL3n0j0iP5BTCe+j1GPDTNfFaMd6fErb3r1TXn94mEu36P7znpgvE1nJXqpb+/SQYYy9x0GXQZujJxMT3raPViAAAAAAAAA33wHgxaTDkzZIic2S0RHHfiI/1j/aNosmTVYtwx16sfRGO8x+WY8lZ4b3mujy1rm47domfZvOn3LQarDOPJek0tHFqX8pByRf+E9FlyaudVFZimOJiLfOW0X8NbFbJGbpmlLTPETeYrM/J9ajeds2zB8HTRTiscRFQU/ifTRfDF7RETMdpajlxWx24njy57Lfed7trp6aR0058lVbNNsXRxxzPNp95BEAAAAAAAAkx58uP8F7R+qMBPbWam1em2a8x7dXZDa02nm0zP1eAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAMEBQYHAf/EACkQAQACAgECBAUFAAAAAAAAAAABAgMEEQUSBiExQQcTUWGRFDJxgaH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAALOjpZ9/PGHXpNrT68R6L/iDp2PpF8elx3Z+3vyXmfafSI/0GHFjJp7GLDTLfFMY70i9bcx51mZiJ/NZ/Cbp+l+qzxgvzSb17qSCiLfUdHLoZ/l5eJifS0e6oAAAAAAAADoHgTBi09a2TJ22zZL+0+kQo/ETRyW3qdRpWbYrUil5iPKtoUPDfW66eWtc3Hl5cz9G8YOpaG3gnHktSaWjiaX9JByRsXhLQzX2LbcVmKUiYrM+8tlt4c6D8yM9qdlLTPbE2mKzP2e7XXOm9OwfK14rxEcRFQYfxTq1tSLzERNojiYj0alkxzjtMT7Mr1frV963FImtOeeGMvmtbFGPjiOebfeQRAAAAAAAAJKZsuP9l7R/aMBPbb2LRxbNeY+k2QzMzPMzM/y8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAf//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAMBAQEAAAAAAAAAAAAAAAMEBQYHAf/EACkQAAICAgEDAwIHAAAAAAAAAAABAgMEEQUhMUEGEhNhgQcVIjJRcZH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFjCw7s2+NOPByk34XY0Oe42vh/ixH+rJkvfOTfZeEl/oGOCezEyaqoW2UWRrnBTjJxenFtpP+tpr7E2BhvLuVEtwlKPug2u6ApAs52Fbg3fHcl9JLsysAAAAAAAAAAAHoHoTHqxMadtqTusn466SM78RcSz8yrzlFuqyCg2uykvBU9N81DFsUbtdOnU7WGZx+fium6Vc65rThMDyfb/AJNz0ri2zy3kqL9laaTfls6GXpTh3YrFbZGuTeouWk/omT3cpxfFY/w46jpdNRAxvVGMpQU5JKTXRnLWVyg9M1eX5mWbL2wWoJ70Zk7nKpVpJLe5Py2BEAAAAAAAAAABLXkW1/sskvuRACxLNypx9sr7HFdk5PSIJSlJ7k239T4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAQCAwUGBwH/xAApEAEAAgIBAwMDBAMAAAAAAAAAAQIDEQQFITEGEkETImEUUXGBMpHR/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AOGgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACTwODn5+eMXHpNrT5nXht3J9H4uk9Fy87nT770mYiP6/6DSBKjgc3Lx45VOJntgtaaxlrimazNY3Mb1rtHdG1Ot6nX7g8FeTFfH7ZtHa0bif3UAAAAAAAAA6H6Dw4OFxZzZ9fUvbf+vDYPW179T9PZseCv3RHu1Hzpz7091enHyVryO8R8TPaW9cbqvEyx2y1rGvEg5PXNlx19lcl6193u9sWmI343/KmsWtMVrudz2hvnX/T/TORyPq0yTxst/umIjUW/OmIpxem9IvNr5Pq5a9u/wASCFzeNavT6UvXVqxGpYnNhyYZrGSs1m1YtG48xPiWR6n1X9TbWOuq/P5ROVz83Kx0pk9v21iu4jUzEeNgigAAAAAAALuPkZcf+GS0f2tAJF+bybxq+a8x+Z8LE2m3mZn+XgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMEAQYHAgX/xAAqEAACAgIBAwEHBQAAAAAAAAAAAQIDBBESBSExFAYiQUJRYXEHExUygf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAs4ODkZ96qxq3OXx0vB0DpH6epYsr8/iuD3KUm9KOtvsBzYH0Oo3PJtn6SuSxan+3Fxj5XfW/u9FDT8gYB6cGoqTXZ+GeQAAAAAAAAAAA6H7AY9OHQ773HnOTb7/BeDe+rdR9b0bKox+zsplBNfg5B0HqsKZRryG+K+XekzesbquLYo8LYxWvDYHLY3ZONzphbbUualOEZNLlHem19Vt6+myHk+Ljt6b21vyb37T9Ewsuz1NNix77O/de7P7ms/xuPiz5ZWRGSXyxQEMa2unalHu/eTKLhKMVJxaT8P6l/P6hG7UaYqMUtFWeTKdEaeMUk220u7/IEAAAAAAAAAAAEteRbX/SyS/0iAFiebk2LU7ptLwnJ9iCUpSe5Nt/cwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAQGAgMHAQX/xAAnEAEAAgIBAwMEAwEAAAAAAAAAAQIDEQQFEjEGIVETFCJBBxVhMv/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAzx475bxTHWbWnxELP0r0VzeZTuyxkp+URqlN63H7kFVF7636Mw+n+lcfn9VxZseLNTVJm2pyW/yFHyzS17TjrNab9omd+wMAAAAAAAAAAXH0V0vdvu81Y9raiJ/WnY+BzOJhiZnsrM6n8flwvoXVbYpjFN4r7xvf7Xbhc7H9OL/AHFrWjzFgR/5W9T9RjqH9fxs814OXi9mTHasWraJtudbidT7R7xqXNbZbWyd8xTfb26ikRHjXj5/3591+9V8KnVsNclL1jkYv+PiY+FCvx81LzS2K0Wjz7A1Pe2db1OvllbH2RHdMb+G63MyW4OPiarGOlrW3EamZnXn58AjAAAAAAAAePCTi5/JxRquWdfEowD6WbrnUM3b9XPa3bGq7/SJm5efNM/UyWnbQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAICAwAAAAAAAAAAAAAAAAEFAgYDBAf/xAAlEAEBAAICAQMDBQAAAAAAAAAAAQIRAwQFEiExBkFRFFJhcZH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABlhhlndYy2rTpeD7Hay3LJh82/d1/H56yvp1vWrPy2nxfbnFhhZjfbHVutApr4HHr8N5+3y2Y4Wzkxk+P4UV16rrfp37bbn9Uc15vGctxs3lnjlnr7yNLAEyW/EQAAAAAAAACZbLuXVWHW8tz8OvVjhySfunyrgFx2fM4c8s/T44SzVxxt1f92rbnw73jxX+rl7OEBnlyXKa9pPxGAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAIEAQYHAwX/xAAkEAEAAgICAQMFAQAAAAAAAAAAAQIDEQQFMRIhUQZBQmFxYv/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAzWtr2itazMzOoiI8yllx5MOS2PLS1L1ma2raNTEx5iYBAAAAAAAAAAHrx+Pk5FvTjjevLbOk+muNyoxzl9U2msxMfv5a91OeMees7iLR4/wBR8Ny6rsLYsdK1iNxO/eNaBay9DxuuwcnLNYilaxm3P6j3aD2/ZZe05luTn1N7fl5tP9n7y6D2/Mnm9VyME2iL5Mc1hzG0TW01tGpj2mAZvNZtulfTHxvaLMVmfEETMbiJ8+0/sGAAAAAAAAF3jdnyePqK2i0R4i0bUgH2cn1BmyVrE4sdZr96Rrf9Uc/Mrmt6pwY/V86VAE75LW8+0fEeEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAMAAwEAAAAAAAAAAAAAAAIEBwEFBgP/xAAnEAEAAgEDAwMEAwAAAAAAAAAAAQIDBAUREiExBkFRExRhcSIzkf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDDQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAASpS954pWbTPtEcgiO3j01u306ZJ0sxS8RNZm0d1fddn1u0ZYxa/FOG9o6q1t5tE+Jj8AoAAAAAAAAAAtaDR31mXop8f60v0rtGlrhxTkxV5jmJmY9md7TrPt89Zm3ExP8Z9v09ttm65eiIi8V5nmeZ7A9lrds0mmwWy346IwxExz46WM75vOq3fUdWoyTelLT9Lq81r7Rz+oho+o3Ocumy4cmTmbVmGWa3T20upvivHie35gHxtMTMcREduOxw5rSbRzEdvkrbp549wRAAAAAAAAWdPrtRp/wCvJMR8KwDtbb9q7Y60t0TFfE8cK+fcs2eIi9advHNeeFIBK97Xnm08ogAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQHAgMGBf/EACsQAQACAgECBAQHAQAAAAAAAAABAgMRBAUSBiExQRNCUXEVIiMzQ1Jhsf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCjQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAATun9J5vUL0rxsNpi067teUAgjsON4Hz2rW2fJeIvim9IiutzE6n1+iD4k8O4+hYsFs+TL38infjx2rqZr/b7b2DnQAAAAAAAAAT+k8G3M5VK6ntnep9pmFteEeJi4OHHTJjrPbbu3b1jSo+m8yeNljczEb3Fo+WXcdM6ne8d1+TFO7X5qb/AOAtXLn4kYazWaxasTOvuoDxV1PNzut9Qm0/p2zdsVmsTMRWZiNT6x6z6LCjqPZ/L37je5lwPingTHNvzMGrUyzu0V9re4PBm24iNR5R7QREz6Qy+Hf5o7Y/3yMeScczNdTuNecAwCfOQAAAAAABtw8nNh/byWr9pagHo/jXO+HGOcszWPTfs15OqcvJXtnLMV+kIQDK1rXndpmZ/wBYgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAIEAQYHBQP/xAAoEAEAAgIBAwQABwEAAAAAAAAAAQIDBBEFBjESIUFRIjNhcYGR4fH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB5AHp63QOq7Wjm3sGjlvrYctcWXJER+C0xzET8/wAqOzr5dXLOLPSaXjzEg+QAAAAAAAAALOjqX288Y6fvLoPbXQNXLTBbLgpzEzE+qOWhdL2o189ZtMxxPtP03rpfU7xSvpyVrWPjkFvunbr2z0+a6cc22/TWcdpmaTx5mY+f+OaZ9iubHjicNYyxNpyZfVabZOZ9ueZ4jj9G5d8Wt1HVw5sczecPmIj4lowJXmJvaa19NZn2jnnhjhmuO1o58R9yUtNJnif9BEAAAAAAABYwbmfX/LyTEfSuA9evcG1GGcVq47VnzzWOf7Ub7NZmZrgx1n74VgEr3teebTyiAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP/Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAICAwAAAAAAAAAAAAAAAAQGAQIDBQf/xAAnEAEAAgIBAwMDBQAAAAAAAAAAAQIDEQQFEiEGMUFRcYETFSMyYf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDw0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAATcHSeo5+Jfl4eFnvx8eSMV8tcc9tbzG4iZ+JRs2HJgvNMtJpas6mJBxgAAAAAAAAAk8HiX5mbsp8eZlffT3pvhZ64cmTBExq0TFlI6Vyo4+au7TEx7T9156V1W0VrEWiKxP1+APVPUremuNPC4c98c2K3yYrzPbPbGtzrW53qfvDz3Jlpktjtalu6I/kmbzM3nczv/PGo/C0+ve7mZcHMpPdWtf07TEe3ncKgDM6m09sajfiGG1aWtG48RHzJS80tMxPxrx8g19gAAAAAAAEnBzc+DxS+4+kowDtv33LbDOLJix3rPvuPd19suPczTDWPvMy4QG172v8A2n8NQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAMBAgQFBgf/xAAnEAEAAgIBAwMDBQAAAAAAAAAAAQIDEQQFEiExQVEGE6EUImGB4f/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDw0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFYibTqImZ/hm8XpfI5XbGKI7rTrU+yDiWiMkRMxE78TLp+l55xW1NdzExbYNXm6BfjVy35WWKVx07o8evz+Woyzjm8/arNa+0TO5dd9Y57cjp+K1dai/7tfE/644F15rNt1r2x8b2tViJmdQrFppPidT6AtAAAAAAAAZvE6ln42o8XrHtZhAOh5HXuLy+POPNwqUtMeZxRMb/remlt+m7pmv3Zj2jwgASXyR6Y6xSPyjAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAEFAwQGAgf/xAAnEAEAAQMCBQMFAAAAAAAAAAAAAQIDEQQSBRMhMUEGUWEiMnGRof/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwD4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACYjPZs2NBqL+3lUbpq8Q8aaY3xHTPz2l0vCb8Wqvt+qmuJzgFNc4NdsUXrl+5TRTbiJ+as+yur2755edvjd3dT6yuzdsaaumIxmYqmPPmHKAmcZ6dIQmImeyaaqqM7ZmMxifmAeQAAAAAAAG7pOJXdPMRMRXEe7SAXuq4totXp+XXpZtz52VTMfqeyomLETOKq5j8MIDJVcjtRTtj+sYAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAIEAwUGAQf/xAAoEAEAAgIBAwMCBwAAAAAAAAAAAQIDEQQFEkETITEGgSIyUWFxkbH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A+GgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA9rWbTqsTMr/D6TyOX2enrdp1O/CvxLRGSI9otv2mf8dR0vPOPcRG5i0W3+4NXyuhV4OLLk5mW1e2kTSIj80/Ex/bT5slck17cVceo1+GZ9/5dZ9Y5Z5PAwXrqYpfc/dx4JZOzvn04tFfEWncovYibTqI3KVbXxzOpmNxqdT8wCAAAAAAAAC3xuoZuPrUxaI8SqANzfrdMuCceTjV3b5ms6+2mstbj90zXHfXiJswgMlsszGqxFK/pDGAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAIFAwQGAQf/xAAmEAEAAgIBAwQBBQAAAAAAAAAAAQIDEQQFEiETMUFhBiJRkaGx/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJUpa9orSJmZ+IWnA6Hm5nZ227ZtbVomPZpcK8VyR5is78TP+Os6TyvSjxG5i0W39greZ0DD03Flyc28zEU3jiJ13TE6mP5UfKz0zzSaYMeHtr26x7/V595+/P8ATrPzXNbldPwWrMTFMm7RH3DjATy9k3n0otFPiLTuUHtYm06iNylW18cz22mszGp1PvAIAAAAAAAANvjdQz8fWp7oj4lqALnJ1uubBOLJxq+feazMb+tKybYO6ZrS+viJlhAZLZJmNViKx+0MYAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAECAwQFBgf/xAAmEAEAAgIBAwMEAwAAAAAAAAAAAQIDEQQFITEGElEiQWFxMkKR/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APDQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAATMTHmJj9ggAAAAAAAAAFWOlslorSNzLc9N6DPNrj3eazN/baNePhruDkimWveKzE9p+fw6zpXKtirqK7nfu3+QW83pri8CmXJyu9IxTaJn7TXz/rmupc+efalrYaUtSPbFq73NYiIrE/btEO19R8i3N6NlpW2763qJ+J3p56Cq81m30VmsajtM7+3dERM+CtZtOojaYtakzq0xuNTqfMApAAAAAAAAZfG6hn48x7bbiJ8T3YgDeX9RXyY4rfj4q2j+2Ovtmf21uTPx7Wm0cfvM7/lLFAXL5ZtGqxFa/FVsAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAf/Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAECBAUGBwP/xAAoEAEAAgIBAwMDBQEAAAAAAAAAAQIDEQQFEiEGEzFBUWEyQoGRwdH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABa1bVnVqzEzET5j6SCoAAAAAAAAAL4sdst4pSNzLoOkenacytJyXtFu/tvEfn4afp+aMeWu5isxO4n/HYdI53tVmK1iZm3d9tSD7X9McXp8ZMmWK2x+1O7XiJ7e3/sOS631e/VsmK2THWLYqxipeJnc46xEVrP08ef7/ABDtvUPMtzeh8jHW0RktT4j5nzvTzUEzrfjf8oTETM6iNymJtSZ1MxMxqdSCoAAAAAAADK43Pz8eY7bbiPiJ8sUBu7eob3xxW3Hx1tH7qRqZazJlwXtNvZmJmd/qY4C9skz4rEVj7QoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAIFAQQGAwf/xAAmEAEAAgIBAQgDAQAAAAAAAAAAAQIDEQQFBhITISIxUWFBQnGR/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJY6WyWitImZn8Lfp3QsnMim792Zt3bRr2+FfwskUy13MVne4s6/pPL8P2jc7i2waPM7P8bpWLJl5k96vh+jz/aJ1P8Aqk6n1GOfTjxPHpjvhp4fepM+qu/TEx9e38/jpu2/Ityun4LRPlW+7RH24oEsncm8+FFop+ItO5RZiJmdRG5Imaz9gwAAAAAAAA2uNz8/H8q23HxLVAXOTrdc2CcWbjUncama+W1ZNsG5mtL6+Jl4gJ2ybjVaxWPiEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAIFAQQGAwf/xAAmEAEAAgIBAwMEAwAAAAAAAAAAAQIDEQQFEiETImEGMUFRQoHh/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJY6WyWitImZn8Qtun9CycuKe/tmbatGvt/qv4d4rkiJmKzvxaXXdJ5fpbiI87idgruodD4/SMV8nN93dTWKImfdaJ1Kl53Lry4w64+PFbHTsmafyjfjfzEeP6h0n1zntycXEvWd0rNtx8zpyAJ5fTnJb0otFN+2LTudfKDNazadVjcs1tbHbdZmJ1rwCIAAAAAAADa4/Oz4NRW24/UtUBbX6vTNx7Yc/Hi0TrzEq6Zw90zWt9fiJl5AJ2ybjVYisfqEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAMBAAMAAAAAAAAAAAAAAAIEBQYBAwf/xAAmEAEAAgIBAwMEAwAAAAAAAAAAAQIDEQQFEiETQVEGMWFxFCLB/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJUpa9orSJmZ9oa3T+h5OXFd37Z7tWjX2UOFeK5IiZis78Wdb0nlelMxrc+J2Cnzfp/jdKxXzc6e6nZMU1M+bxP+sPqPPjm4+NX+PjxWwUnHFqeO6u9xv8xufP6+HT/XHItyuBx7Vn+tckzaP3H3cUCeX0/Un0YtFPbumNoPMRMzqI3KVL3xW3WdTrQIAAAAAAAALfG5+fj+K23HxKoA2L9ZpmwWxZsETFviWZacHdM1rfXtEy9QCdsntSsVj8IAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAIFAQQGAwf/xAAmEAEAAgIBAwMEAwAAAAAAAAAAAQIDEQQFEiETQWEGIjFRMnGR/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJY8d8t4rSszM+0Lrpv0/fm+nvJNZtfttGvx8K3gZIplr5is78T+/h2HSOZ6UfbG5id7Bo87oPF6RgyZuZ98TSJx/MxOtf3Ln+pc6effFe+KmO2PHGOOyNRNY/j/AJHjbqvrnNbldP49qzE1pk3bXzH5cSCeXs9S3pRaKb8d07lBmImZ1EbZra2OZ7Z1MxqQRAAAAAAAAbfG6hn4+u23dEe0tQBc5Otxlwzjy4I8/nU+ystbBuZrS+vaJl4gJ2yb8ViKx+oQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMFAQQGAgf/xAAqEAEAAgECBAUDBQAAAAAAAAAAAQIDBBEFEiFRBhMxQWEHIiMyM4Ghwf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwD4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAALvR+GNfrK1nBbBabUresRk9YmYj/UXFeAazhkROWIvHpM19p7AqQAAAAAAAAAZiszWZ9oe9Pmtp81MuOKTas7xF6RaP5iekp9DOG0Xw5uk3jat+zXy4r4rzS9dpj+wd39M9RXJfNgyb74oiaz8T7Oo8UaTSav9NK+ZyxE7T9sz3nZx/gfBfR4s2rvPLbJtWsT2he8S4hTy5mMlZ95rPcHGce4LGl/Lhtv3j5UExMTMT6wvuMcQyZo2ratevpMqW16+Xy8sTeZmZt3BEAAAAAAAAnxavLj2iLc0R7WjdAAtsXiDXYf2rVp023iOrTza/U5ulsk7fDVAZmZmd5ndgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAf/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQFAQMGB//EACcQAQEAAgECBgEFAQAAAAAAAAABAgMRBAUGEiExQVGhBxMiI2Jx/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APDQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABd9J4Y7h1eMui6crlhM8ZNnvLZOfy0907B1vbZLuxmWPtbh8UFUAAAAAAAAADMxtxt+I2dNuy6ffhuwxwyywvMmzCZY3/svpW7obpzmend6XOcY5fSPt15as7hnOLPyDvP0z6jHbnu0befNqkuN/wA34dT4p6PpOrl8uEuzyzGyX+Nv3eHG+BdOfR6t3V5Xy3ZxjjL9Rf8Acu4YeS2Z45Tj1l+wcV3/ALLOl/t03n7kUFllsvvF/wB57hs3TjC44zn2tUmWeP7fl8sudtuWfPuDUAAAAAAAAkaur26+JzMpPjKco4C31eIet0zjVccfT4iFu7h1O3mZbLJfpFAZttvNvLAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAMBAQEAAAAAAAAAAAAAAAQFBgMBB//EACgQAQACAQMDAwMFAAAAAAAAAAABAgMEESEFBhIxQVEHE4EiMjNhsf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwD4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAL7R9q67V1rOHJp7TbHXJWIvvvWZiPx6uPVu3db0uInL4ZK+kzTfifjkFOAAAAAAAAAD2KzNZn2h002e+mz0zY4pNqTvEXpF6/mJ4l30NsNovhzcTeNq3+EbLivivNLxtP+g3/ANMdTTJOfDliZth2ms/NZ9mn7o0uk1n7aRN/GKzz+mf7nZjuxsF9Dp82rvPjbLtERPxC96n1CnhMxkrbjms/IMZ3B0Wum3y4bbz7wz1omszE+scSv+s9RyZo2ratefeVJa9ftePjE3mZm19/UHIAAAAAAABIxavNi2iLeUR7WjdHAW2LuHXYf4rVpxtxCHm1+py7xbJO0/CKA9mZn1nd4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMGAQQFBwL/xAAkEAACAgEDBAMBAQAAAAAAAAAAAQIDEQQFIQYSQVETMXFhI//EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDw0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB2Nq6c3DdcrRKqbVbtadiWIppNv1jPkbx07rNqklY67lhd0qs4i/XKQHHAAAAAAAAAAAAAfcK3NSa+orLM6e10X13RjCThJSUbIKUXjw0+Gv4bG3zp7pV3rCmsKXogvpnRY4TX4/DAtvQ26WPX2adqFddk3Y41wUU8+PxeF4Lr1BpNJq6F3QXd24eOE/0886P081qZal8RXCbLjrdwj8T/ANIt45TApe+7KqFK2lrj7iivtNPD4ZYt53GVkXGDiufZwZWR+NpxTsk8uefHoCIAAAAAAAAAACevVW1pRypRXiSyQADrVb/rKYdlXZFfyKyal246m3PdY1n0agAy239tswAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAQBAgUGBwP/xAAlEAEAAgIBAwQDAQEAAAAAAAAAAQIDEQQFEjETIUFRBiJhFSP/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACRxuHyOTaa4MVrTHn+AjjZY/B+t/5vD6hbDjrxuXW047zfxMb/AFt9T7b1LAcnjW41+zJak2jzFZ3oHiAAAAAAAAADJdF4M8zPMzXdaRvU/LrXQej8P0oi+Km5rWdWiPO/dyjonOjjZtTbttPtE7+PpvnT+rZJrWZyxERHj5Bd+cdZt+P4I6f07t7c0ZImt476xFvM6n5jftPmHNM/J9fLTJfDj3ERF9Tb/pPza078zv402v8AOaW53p8vHu/pxq33EfbTAVnz7Ro1Ot69vtd6du3ut+sf35Ui0xWaxM6nzALQAAAAAAAErBz+TgjWPJOvqUUBlrdf5dsMYrdk0j47YQb8u0zM1x46TPzFUcBW1rWndpmZ/qgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAUHAgQGAf/EACYQAAIBBAICAgEFAAAAAAAAAAABAgMEBREhMQYSQVETB0JhgbH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8Ao0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACQx2GvcjJq2pbS1tt60BHg7CP6e5RU7OVWrRjK6g5RhB+7jy1p66e1rRE5bxu9xUZO7dOEovTi3pgQoAAAAAAAAAAAACWwOOleV/Zp6jp618FxePYqxlbwi6aUvWK5+GmU9g8g7SstPUuk2+zvMZnK/44qElwv3PnYHY+QSscDiLm9afrSbnGKlz7PpJ98so/yHO33kOQd7kqinWaSbS1vXX96+f4O68uvamVwVW3VRymmp+u+9PorEDKbi5ycI+sW+FvekeJNptLhdhRbW/j7Ck0mk2k+1vsDwAAAAAAAAAADaoZC5oLUKj19M1QBKyzt1NJNR4WuFr/DSqXPvL2/FTT+9GuAMpSlJ7k9mIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAf/Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQHAQUGAv/EACUQAAIBAwQBBQEBAAAAAAAAAAABAgMEEQUSITEGExRBUWFxsf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCjQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJlhpl3qE9ltS3fbbwkgIYOrj4Fq6trWvXdGmrlyUI7t0kk8ZaXXPwzXap4zf6Wp+89OnKDw4yeGBpQAAAAAAAAAAAAGx0awle3HTxHD67Le8a0iydtThOmlJw2v+57Kk0W+9pXi84kum/wDDvNM12tsiotcc84zkDt9XoWGkafd3lXKp006rWflLHD/SkPJfIr7yO9V1fyUpRW2OO9vxn7aXGTvPJdQqapoNxa+rmco5Uc9tPOCrGmnh9gZqOLm3CLjH4TeTCTabSeF3+BRbWV19hScc4bWVh/oGAAAAAAAAAAAJVvf3NukoVHhfD5IoA2stduZRSaisLHCwQqt16knJ0obn28EcAepScnyzyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQHAQUGAv/EACYQAQACAQMDBAMBAQAAAAAAAAABAhEDBAUSITEGE0FRFCKBM7H/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8Ao0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEvY8dut9qdG20ptOMz3xiARB1dPQXLfibfc61tDTrr3tWtOvqtGJxmYjx/UDlvS+/4n3I33t6VqTjptMxMg0YAAAAAAAAANhw+wtvdx0xE4iM+PK2vTPE7OdrSmppxEzSazmPMz8qn4be/i69ZziYntM/8d5xfN63RWK2j7/aYz/PsHc8nteP4vY7veakdOnSvuXiJ+YjzCkPUnqLfeod3XX395t7cdOnnzFfiJ+8O+57kb8lwm52k6ub6lMRGfnyqq0TW01tGJicTEgzqTW1s0r0x27ZyxFZmJmImYiMzj4IrMxn4+ytprnE+YwDAAAAAAAACTt99uNv/AJ6k4+p7owDazzm6tWtZivb5iMIetu51Zm1tLT6vvHdGAerXtef2l5AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAMBAQEAAAAAAAAAAAAAAAEEBwYCBf/EACgQAAIBAwMDAgcAAAAAAAAAAAABAgMEEQUSIQYxURRBIjNCYXGB8P/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDDQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAALNnY3N7UVO3puUmsrnAFYHVU+g9VdjG7q1LeEJVXTjDfmfCzuwuy8Z7lXVuktQ0nf6x06aSynLK3J8p/tAc+CWsPBAAAAAAAAAAAAXdKspXtzGCTw+3Hdmr9K6XaRt6ca1NZ5TbSw8oyvSbxWteLbw08xl4Z3WmazWUUlJcvLy+H+ANBuNOsLK2rV5pRgqS34fdR9zEOqOpLzX7iPqKjdvQbjbwf0Q9l/eTQL/VZ3mm3FrUrPdVpyg0vujJqtOVKpKnUWJReGgIm4trbHbhJPnOX5IUXLO1N4WXgKLfYJuLymBAAAAAAAAAAAFm3vri2+VUaXgrAD6r126cFF7Xj3xgq1r2VZ5lTpt+WssqAD1Ocpv4meQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAMBAQEAAAAAAAAAAAAAAAQGBwECBf/EACgQAQACAgEDBAEEAwAAAAAAAAABAgQRAwUhQQYSMVFhFDNCcYGhsf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDDQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAATMHpuVnX9mPx7nW9zOgQxbq+gOpRhcOVzZGNSOXktSOOtvdesR5tHiJ8fhB6z6TzujTeM6/HxzX4i+43Hj/AECvgAAAAAAAAAn9IwLZuTFYida3Hb5a36X6biVxqU5eONzWa23Hadsl6RmfpeeszPtnfa30vfTOs80VrEXjv3nc/P8AQNAzsTA6fiZOVyVivHXji3Jqe0+2PlhvqT1Fm+oMmt8vkm3Hw7rwVn+FPEb/AMf9X/qnU75/SsnDvyzM8vHNZ7+dMp5KW472peJi1Z1MSBeYtO61isaiNRP4+XK1tbftiZ1G514giszG/H2RM1ntIOAAAAAAAAJGPm5GP+1yTEfSOA+pbruXala29s+347aRebOvyzu1Kb+5ruUUB6ve153advIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQHAQIGBf/EACkQAQACAgIABQQBBQAAAAAAAAABAgQRAwUGEiExQRMiQlGBFGGxwfD/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8Ao0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEvC67KzuTyY/H5p1v1nXoCIOsr4C7OMLiyubmxqRy8lqRxxfzXiI/KYj2ifjfuhdx4Uz+n+pGbanHNfaLbjf8A0A8AAAAAAAAAAE/qcG2bkRWInWtx6e62fC/WYkY3HTl4o3NbRO4jU7VP1GZ/S89ZmdTE/bb9O76vuuaK1iLxG/WZtP8AgHf52F1/X4eTlclYrx144vyan0+2PdRviTxDm+IMmt8zkm3HxbrwVn8KfFf4/wBrA7Xs79h1OTiX5t25eOa/yqm9Lcd7UvGrVnUxIF5rad1r5Y1Ea3v492K1tbfliZ1G518QRWZ9fj9kTNZnU/2BgAAAAAAABIx83Ix9fS5JjXwjgPUnvMuaRWfLOvb00i8ubblmbWpTzT8zG5RQG172vO7S1AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQHAQIGBf/EACYQAQACAQMEAgEFAAAAAAAAAAABAgQDBREGEiFBMWFRFCIzUqH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8Ao0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEzB23KztTsx9PunjnzPHgEMdbXoHc4w9HK1tbHpXV1LUikX7r1iPdo9fXPpB3jpTO2edSM22npzT1bmJkHgAAAAAAAAAAn7RgWzciKxE8RHMePlbXTG2YcY2nTV0o5ms1tzHieVTbRm/pdeszPExP7bfh3m173rRSsReI9zzMf4Dvs/D2/bsLKyrxFdOtO/U4n+sfKjepOoc3qDKrqZupNqaUTXRrPzSnqPvhYG77nfcNoycO+tzbV05rx9qpvS1LzS8TFoniYkC81tbmte2OI8c8+mK1tbntiZ4jmePUEVmfPr8kWmszxP0DAAAAAAAACRj5uRj/xakx9I4D053vKmlaz2+PiYjhG1sy2rabW06d0+5jmUUBte9rzzaWoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQHAQIFBv/EACYQAAIBBAEEAgIDAAAAAAAAAAABAgMEBRESBiExQRNRFHEiYbH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8Ao0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACZYYy7v6nC2pcvbbekkBDB62PQOUVtbV61W3h+RKSUFPlKKT1uSXj9HOy/S99iPkV86dKcHpxk9MDhgAAAAAAAAAAAAOjh7CV7ca09JbXbz3Lb6axdm7WFOpSSbg4va7b35Klw19+LXi98Wn2b/AMPeYvNVuEVGaXv+TXkD3WWtsfisfd3lRcacI/LJJ+0tbX7KN6iz991BeK4v6jm4LjDfmMfS370WBncjUyeEubSVXc6kNa/tdyqpJxk4yWmuzTAzUcZTbhHivrezCi2m0m0u716MqLa36+2FJx3p+VoDUAAAAAAAAAACTb39zb9qdRpfTIwA6jzl04xi1Ht9LRFq3jqScnSp8n5bW2RQBtOcpvcns1AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQHAQIGBf/EACcQAAIBAwMDAwUAAAAAAAAAAAABAgMEEQUhQQYSMRMUIlFhcaGx/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKNAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAlWWn3V9U7Lak5vGfwgIoOph0Jq3tLe4qyt6ca85RjD1O6aw8ZaXhfTJB1bpjUNIdSN8qdKUHhxk8MDxAAAAAAAAAAAAAE/SbGV7cdqzssrbyWz0zpNm7anCpSSk4OL22bfJVGj3vta8W3hp7N/wAO80vWqyhFRklz8mv0B3Wo2dhpljd3dRdlOMPUmk+YryUh1J1FfdQ3Ua19Uc1TTjST8xjwm+cFga1qVTUdFubOVX51INJfcqicZQk4yTUk8NPgDM3GUsxj2rC2zkwk3nCbxuzKi2spbLkKTjnD8rGwGoAAAAAAAAAAEm3vri3x6dRpLhkYAeq9dunFRajtylgiVrx1ZOUqVPufLWWRQBtOcpvMmagAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQHAQIGBf/EACoQAQACAgEDAwMDBQAAAAAAAAABAgMEEQUhMQYSURRBYRMVIjNCgbHw/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKNAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABK09DZ3cns1sU3njn47AijqqehOqfR4tnLk1qVyZJpGP9Tm8cf3TEeI+OfKH1j0r1Do1sld+ceK1PteeJn/oB4IAAAAAAAAAJ3SdG27sxSInxzHbytf0t0vUjWx0y445mtotzHaefCqek7n0ueszPHE9p+HedL6zlikRW8d+88z/oHfbuj0/p2ntbWSsUpXHF78T2n2x5Ud6k9Q7vqDZrk3Mk2x4ua4az5pT7Rz91g9U6nfqHSNnTyZZm2XHNf8qoyUtjval4mLVniYkC8xaea1iscRHET+PLERM+ImeI57MxWZ7x4+WImaz2n8dgYAAAAAAAASNfd2Nf+lkmPwjgPU/fNqaRWfb28Txwi5t2+WfdbHjm3zNeZRQG172vP8pagAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAMHAgQGBf/EACkQAQACAgEDAgUFAQAAAAAAAAABAgMEEQUhMRJRBhNBYXEHIjIzkbH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8Ao0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGzq6O1t29ODDa3Mc8/TgGsOv1f0+6vsdEydUnLrUpTN8qME35y38d61jz5czv6ebQ2b6+xWa3rPExMTH/QawAAAAAAAAAN7pOlO7tRT6cc/lanwxo6+LXxRlrXxaJ7eeVV9K241s8Tbt37W9nd9K6jE0rHzf8AJ7A6L4yyY+l9Gy7mnPy81ZrMWxzxNbR/GYmPEqg3ep7u/jrTd2L5/Te14tkn1W5mIie89+O0dll9Sy16l03NrZbTNb1459p91YbOnm181sd6TM1+sR2kEEzzPPER+CKzbniJniOZ4SRhtEc3/bH3Y1vOP1emfMccgwAAAAAAAAS4dnNh/qyWr+JRAPSjrm9FIpGXtH2Q5epbOXn1X8+0NMBla1rTzaZmfuxAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAQHAwUGAQL/xAAnEAEAAgECBQQDAQEAAAAAAAAAAQIDBBEFBhIhMRMUQVEyYZFigf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCjQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABk0+C+pz0w4o3vedoWhyryJhpp8eo1taZb237Wjfbt2BVkxMeYmHjZ6+lM3HNXTVZo09Ivkjq6Jtt0xPTXaPvaI/61961i21bxaOmJ32mO+3j+9gfAkafSX1GHLfH3nHtMx9wjgAAAAAAAA6Pk7FiprfdZZiZrG1a/vdavDdflthibVmKzG1a+FIaHWX0mSLR3rv3h23CucsFMdaZ4nePmZ7gx87cpan3OTifD6erTNPVkx181n5mHHYOHazPljHi02WbT/mY2WdPOPD7YrR6u1tu0fbW6vnXQ48c+hi6rz8gg6XgNuHaCLZvzt3ts5jWcOvFsuTDWbY628x4jf9/wB/kpvEuZ9ZrZmInorPxDUe7z9N6xktFb/lEfIMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAQHAQIGAwX/xAAsEAEAAgIBAwMCBAcAAAAAAAAAAQIDBBEFEiETMUEicQYHUYEUFSMyYaHB/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKNAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABN0ulbm9NY18Npifa3wCEOv1vy/6pm6Rt9RnJgrXXmselN/rvz+lfefdzPUNLPobOTBsYr0tjvNJi9ZrPMe8efmARgAAAAAAAAATukaU725THPis+fPzwtf8AC2HBqa+KLxWe2Z/3Cpunbf8ADZomeYjnnmPeHc9H6nhtFe7L+8T4B1X40y11uiZdrUntyYqRMWp7xx7TH7qa2eo7m3GWNrPfNObN62S2Se61r+fPM+flambZxbOrkwZbd+O1Zrbn9JVl1TpWXT2Lxj/qYufptH/QfPmeW2PHfJ3dlZt21m08fER8s+laPN/p+7OPPfFW9cdvF44t/kHkAAAAAAAA3x5cmOfovNftLQBN/mu729vr24+7xybmfJ/dkl4AMzMzPMzywAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAEFAgQGB//EACYQAQACAgEDAwQDAAAAAAAAAAABAgMRBAUSIQYTQTFCUaFhcdH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABljx2yWitI3M/C76Z6fnm2pW2SaTNu2fHyquHkimWvdbt1O4l1vSeZOKsaruYt3b/AMBNfSuDj+9OWNxWkZIm3nUR9f7cr1PkYM/Kvbi4YxYpnxEfP8u86zzZ5XR+RSltZLYprGp/TzcE2mJnxGvCExEzPiEAAAAAAAAANnjc7kcaY9q86/EtYBc29QZ8mOK5cWObR91axWf0rr58VrWt7FdzO/rLXAZ3yTbxqIj8RDAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAf//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAICAwAAAAAAAAAAAAAAAAMGAQUCBAf/xAApEAEAAgEEAQIGAgMAAAAAAAAAAQIDBAURIRIxQQYTIzJRcRRhIpGh/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APDQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAZiJmYiI5mfSIBgbXbth1m4Y5vgmnUT1M+8e0/iU27fDOv2ylbZorbmO/H27/AOg0gzMTE8T1LAAAAAAAAAOePH5+X9Vmf9GLJfDlplx2mt6Wi1Zj2mPRPt+amHN9WsTW3U/046rTWw3nx/yxz9to94BZ/gredRk3r+Nqb1ti1OW+a0eERxkmO56/Xp6L/vuLBqtNWt6xNq14/bzb4N0lo10aq8cRT7ZXHW7lT5feSPKsdgqW+7JjpjnLhmItHfEe6r2rNZ4tHEwsO87pOWLUpesd9TDR/O+janjWbWtzN+O/1+gQgAAAAAAAJcefLi6peYj8IgGxxbzrcUcY8njHHHUOvm12pz8/MyzMT7OsAeoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQFAgMHBv/EACkQAQACAgIBAgUEAwAAAAAAAAABAgMEBREhEhMGMTJBUQdhcYEVIpH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADZr4MmzsYtfBX15ct4pSvfXczPUQDWOgfpvwk8rGWdnFX2dfJ6O7enqe48x+fu9Z8ZfAOli065NXLrd5I7t469M/aYBxMWHLcTscbk6y0t7c/TeY67V4AAAAAAAAJWpqW2KZbVj6KTMfvMIqdxO9OlnibfRM+f2X2vw3EchsVy12bYaWnu2OPl/X4Bd/pLq5Md9vems+3brHHj59fN7rms09/728RHcdz4hVcZs8fx+lXV1r09useKxKs5X4k1K0vX3+46/HYIHxLmw7OrbFkinf2mYc+zat+9jJgx3vr4bRFskR4r3PUdysuY5Wm1M1pM+mJ8IH+R2K8fbQx5bRr3ye5ekT4tb5dz/QIYAAAAAAADKt7Unutpj+JYgN07WeZ7nLb/AK12va092tM/zLEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAMFAgQHBv/EACkQAAICAgECBQMFAAAAAAAAAAABAgMEEQUhMQYSUWFxBxMyFCIjUpH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABJRTZkX100x81lklCEfVt6SAjB7LwTwmVdzteDmYzipznUo2eVanFpSXX02e58WfT3Hpx/41Srmv3JJRS9NMDigLHluJyONtcbI7hvpJdiuAAAAAAAAAAACw4jB/WTtUuyrk4+8tGg+jN7ic94V6b/Bvr7F9LiuK5SxX1ZLx5Te5xS3F+69AIPAOLZdzddsN+Wrq2dZ5O9zrW21HXqed4HG43h8ZwosjJ63KW9tmHJeJMOquSjcn7AV/PTptxbKrFBrXfuc/vxLE7rKa5zoqaUrFFuMd9tstOY5mOW5RrbSb66K2PI5EOOswK7GqLLFZOP9pJaW/jbA0wAAAAAAAAAAMozlD8ZNfDMQBM8q9vf3Zf6RynKT3KTfyzEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAQFAgYHAQP/xAAoEAEAAgIBAQcFAQEAAAAAAAAAAQIDBBEFBhIhMUFRYRMUIjJxU+H/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2tbXtFaxNrTPEREczMg8F92a0Yv1jFpdR1prGa1scRmxzHF48Jjx9Y8vhunXewGKNT62phrW8+daRMcT7A5aJXUNDPoZ7Ys9JrMTwigAAAAAAAAs+iaMbuXNW08cYbzX5tx4K2Jms8xzEwn9I350tiJn9Znz9lzs9H0up3+40tqmC1/G+O0eHPwCv7MUz7XaDT4m15rl+paZmZ49Zl2Pe2ZvrVrEzFff/AK1Psz0rR6JjtltnpkzWj8rz6R8JfUu0Opgx2iM1bxx5cgqeu4dfNrZKZcdeZjz59WgZ9e2K94rE2rTjvWiPCOVz1jrUbPfpht3Yt58KuN/JXSvq147t7969vWfDjj+AiAAAAAAAAM6Zb4/0vaP5LABI+92f9r8e3L43yXvP5Wmf7LEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQFAgYHA//EACgQAQACAgIBAgYCAwAAAAAAAAABAgMEBREhBkESExQxMlFhcSJTof/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAvfT/H98xj0+S1bUjJkti6zY5j4ckR5r5947jx7dw3Lm/QGKml87VwxW3X41mfEwDmAlb+jn0c0489JrMT7ooAAAAAAAALHhNKN3bnHaeo+Xfqf3PXhXzExPU+JhN4rdnTzxM/jM+f4W23xepyV/qdPYpitfzelvt3+4BX8FOxtc5px8y97znjJM2tM+e+5n/jtG5uWvrRWLdR7tJ9L8PqcTM7ObPTJmmv39qwsuQ9QaeDHMRlrf8AjsFbzmDXy4ctcuOJmYn/ACloGfXtjveKxNq1iJtMR4jv9rjl+b+p+OuGeosqabuXHq5devXw5LRNrTHnx7AjAAAAAAAAMqZL0/C0x/UsQEj6zZ/3X6/Xbxvkvee7Wmf7liAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAMFAQQGB//EACoQAQACAQIFAwMFAQAAAAAAAAABAgMEBRESITFRBhNBFDJhFSIzQnHB/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APDQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAZ7AwL/0ztWj3rUfS2nJjzRSZ6Tx5p+JiP+LfffQ/0WPn018kxPWs27THj/QcSJM+G+DJOPJHC0IwAAAAAAAAb206WNVmyVt/XDe0fmYhpRM1mJjvHVYbNrK6XUfv+23z4Z3DbbUyTk0kTkwX615es1/ANnZ941n6/pNTkyza9tVOS3CIjjN5jm7eeEPYtw1tMui9q+OLVnpy9+jyb0ttF7a2mq1VeSmPrWLfMuz1m44MeGYtl4THaeIOe3/bNNqKZMteFb9ZiK/H4cZkx2x35bd3Q7zvM5YvTFaOvSJ7KH359vJWY5rX72nwCEAAAAAAABNi1WbD/HktEeOKEBY13rXVpNK5Zik948tXLq8+X78kzCAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAQGAwUHAv/EACsQAQACAQMCBQEJAAAAAAAAAAABAgMEBREhMQYSQVFhMhMUIiMzQlKB0f/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAsHhnaNHvWadPa2THlrjmZ4nnmfeIbPffBU6Gk3017zWetZv2mP9BTB7y47Ysk0vHEw8AAAAAAAAAnbXpY1Ns/P7MF71+ZiEPHe2O9b0ni1ZiYnj1T9m1ldNn8uT6bepuG23xZJvponJgt1rNesx8SCZsG7ayPEGizXyza06iZtEREczefxdvd13ctZTLo4xZMcXr/AB45cr8KbTf77TV6qvkrj60rbpzPut+s3HDjwzF8nE19eQV3f9s0+emTNSYrfrMeX0+FOyUtjt5bd2/3jd5yxemO8cT2ns0n2/5d6zETa89bSDCAAAAAAAAzYtVmw/p5LRHtywgNjG9a6Mc44zTFJ71RMuqz5fryWn+2EAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAMEBQYHAv/EACwQAQACAgECBAQGAwAAAAAAAAABAgMEEQUSEyExQQYUMlEVIjNSYXGB0eH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMt0DQw72/wDJ7Vb0teLRSY8vzR7M31v4MtqYPH1vE7OO6O6efL/YNOHvLjtivNLxxMPAAAAAAAAAMj0bTjbyZ4tPHZhvav8AM8KFL2x3relprasxMTHtK/0fdjUzx3/TM+v2Wd/pHiXnP0+a3x38+znzr/wEGjvbufq+rly7GXLl+Y8Tm9ptza1ubT/c+7sO3t9+pFOKy538MdCtr7Mbm7NazT6a8+k/eWy73VNbBhtFslbRH7Qa91/p2vnrlyzHGTznuadkpbHaa29YZzq/VvG764r+U+nPnww0558G2PiJm082tPrIIQAAAAAAAEuLYzYv08lq/wBSiAXvxfeik0jPaKT619lbLsZcv15LT/lEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGQABAAMBAQAAAAAAAAAAAAAAAAMFBgQH/8QAKhABAAICAQMCBQQDAAAAAAAAAAECAwQRBRIhMVEGExRhcRUyM0FCYoH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACPPoAC26DqYNvqNNPdx2j5nNazzNZi3s0PWvgr6fV+o1K3isx3REzzxEesAxAkz4b4Mk0yVmJ+8eqMAAAAAAAAFn0PSjdz5q2njtw2tX7zwrYmYnmPEwsOjb0amxHf4rM+vs7uodHjYyfUdOvS1Mnmcc247Z+32BW4Nva2Oo4cmTPly5Zz/M5vebTN5mJmfzP9y9mz7lp1IrExMz7+Hnvwz8PzrbNdvetSOzzWsTzxPvLS7vU9bXw3ib1tX/XjwCg69o4Nj52TJXjL5nuYvJjnHeaz6wvesdWjN3Vw34iffzwpfnzGG2PiJm08zafX8AhAAAAAAAAS4tjNi/jyWr+JRAO79X3uyaRsW7J/x/pzZNjLl/fktP8A1EAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAMFAQQGB//EACkQAAICAgECBQMFAAAAAAAAAAABAgMEEQUSIQYUMUFREzJxIiNCYYH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGUtvSCTk0optvskvcDALzw5h0ZPIxwuQx9OxSjBy3F9S9joee8ERoxvMYlbin+pJPel8aA4IEuRRZj2OFsXF+21rZEAAAAAAAAAAAFrweFHLWW5PUo48nBfLKyMpQkpQk4yi9pp6aZYcNnrEuSn9jfr8G5n8NDIn5jjrK+ifd1ylrpf9P4A0OPvybuVxZStsss+upJyk29uW2/99T2TKzZPFSjLe37nBeGOBWFcszOnDqj2jp9ov8/JfZ3LY1FMl1xlHfs0gKLn8Oi6Fs7Iase31v1bOLsrdcnF99eui55flVf1xqlpS9vXRVPIl9B0rWnLblruwIAAAAAAAAAAAJK77an+3ZJfhkYA3Xyma4OHmJ9D/jvsa1l1ln3zk/yyMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAMBAgQFBgf/xAArEAACAgIABAQFBQAAAAAAAAAAAQIDBBEFEiExBjJBYRMiUVJxBxSRobH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAqlvsVhCVklGEXKT7JG6s4D+z4bLOz7NJcqhXHvJv0A0YLpba5lHUey0ifGqhkJ1curX5JJ9H7AYwJb6LKJctsdMiAAAAAAAAAAADo/BuLVZmztua+WPyp+vU3H6jbeLgutaqUpbXvpaOX4LxBYd8efyb3v6Ha2W4HGMGVORP5Zro9+V+jQHn0MzJhjrHhkWxpUpSVam+XclyyevdJJ+xfw6VjzMaEZS0rU1HfTfTb/hGfm+Hcyix/C5Lqd6VkZaRmcJwKeHy+Pm2R+Il0in2AzvEePXfjxcYrm/s5K/GtojCVkHGM03Fv1Sev8ATecW4zXbW6qtd+6NHLIm4yX3LW/b6AQgAAAAAAAAAASV3WV+Sco/hkYAynxDKa5XdPl+3fQgnbZPzzb/ACywAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAIGAwQFBwH/xAArEAACAgEDAQcDBQAAAAAAAAAAAQIDEQQFEiEGIjFBUWFxBxMUMoGRobH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEq652zUK4uUpPCS8y16PstXpttt3Ddpca66+ajnxecJfLAqQNq3UznJuitVVRl3Yxj4emWZtFZVqZqjU1wzLuxsSxh+4HPBu7htt+hlmyPcfhI0gAAAAAAAAAAAsfYvS1T3FX6hrjGL4p+b8C0fUC129nIfZTUI2x549OuP7KLtG4fh2pT61t9fYvNG4aHcdLKq+UXXOPFrPTAHnlGr1Ong66NRbXBzjNxhNpOUc8X8rLw/dkKpWZVcJSxKSfFPo35f6drcuzd1Ns56KcbtPnpLOGvZn3bNur0dq1GusinHrGCef3A7+7KN23KLUc4w8+uCkXaWda5Y7uceKz/B3dz3yuVc6qcNPzOF+TNcuLxmPHPsBgAAAAAAAAAAAnCycHmEmvhkABsfm6nHH70+PpnozFOyc/1Sb+WQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGQABAAMBAQAAAAAAAAAAAAAAAAIFBgMH/8QAKBAAAgICAQEIAgMAAAAAAAAAAAECAwQRBRIGEyEiMUFRcRQyYZHx/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/APDQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABOqud1ka64uU5PSS9zbcP2Rqx8CzkeYcVTCqVj37a9Fr3bYGHSb9E2GmnposcrkLr52fh1OnHUk1CEfT2W38nbA5D8izueQhGyEvKrHHxi38/wBTgueY4O7Cj39ceqh/D3opgAAAAAAAAAAA0PY3GqfJ15F7XRDfSn8m07cZMsjspbChajGUG0l6xT/wAPOOLznhW+K3XL9kbrC5fCzMfu7pRcJR6XF+mvoDzynJyKIzjRfbXGeupQm0pae1vXrp+JFTsfVFSl535lv9vsv+U7NyjZO3jbI24ye3t+MPtnPjuMrxbYX59kPL5owT2BpcmfVxEIS05qCUt/RhsrFlW3Ja11a6d+Je8jz1fROqjTTM88me209bTX9gcQAAAAAAAAAAJRlKL3FtfREAdvyr9a72WvjZzlZOf7SbIgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAMBAQEAAAAAAAAAAAAAAAIDBgcFBP/EACwQAAICAgEBBwQBBQAAAAAAAAABAgMEEQUhBhIUMVFhcRMiMkFCYoGR0fH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAALsXHty8iFFEe9ZN6SOk8J2QxuJ4uzkuXdXchVKcpSXVeyXr/sDmteNfYt11Tkt66R/ZGdVlb1ZXOL/qWj2OR57Jyr7JYNfhsdT3GEI7a9Nv1Pp4rmvGWLG5aEbYz+1XNacW/JP2AzYNDz3Z2zCh4nGSlQ/OKfWJngAAAAAAAAAAA1HYaqmHIrKumtxTUU15M2Hb/Nsy+y1kat91Tg5pL+Kf/DmnGZssO7b6wb+5G6w+Wws3G+lkSUoSj3XHfTQHP6MvJxoyhj321Rm4ykoTaTcXuLfw+qK4zs6wjOWptbSfm/0e7ynZudU528fZG7G35t6cPZkeN42vEuhfyFkF3fujBPf9wNVl2ufFQjLXfUEpN/Bg8vElGTlDXV/ivP516Hucj2grdc6qFtP2M88qzbaetpr/ACBQAAAAAAAAAABKMpRe4tr4IgC7xV+tfVnr02VynKX5SbIgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGgABAAIDAQAAAAAAAAAAAAAAAAMGAQIHBf/EACsQAAICAgECBQMEAwAAAAAAAAABAgMEEQUGMRIhIjJxExRBQlFSYZGh4f/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAlxce3LyK6KI+Kyb1FHTenukMfieOlyXLSqUYVyslOS34VoDmleHkWxbrpnJJ68kYtxb6W1bTZDX8otHscp1Bk5mRbLAq+2xlJNRhHbX4TbJ+J5+d9ixuXirqpelXNalBv9/6ArQLP1B03LGreXiadf6oLuvgrAAAAAAAAAAAAWXomqmHIwyrppOG1FNdn5f9Lr1znWZfSd8Km9bg5a/imcx47Nlh3b7wfuResDmcLKx/p3Si4OPhcX2a+AOfU5N9EZxovsrjPXjUJtKWntb1300n8mqssfiSnL1+5b93z+573K9O+Gyd3GWxtxu/m9OH9Mi47jqsW6F+fZDUfVGCe9/IFsnfKXD11yfrjBJ7X50UXNxJKblDXnL2p+bPa5DqCvwTro80/IrssmxybT13/wBgQgAAAAAAAAAAZUnF7i2vgwAJfuLta+pL/JpKUpd22agAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAYHAQMFAgT/xAArEAACAgECBQMDBQEAAAAAAAAAAQIDBAURBhIhIjFBYXEUUaEHEzJCgbH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8Ao0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADKTk9opt/ZG/Aw7s/KhjY8d5z/BaOl8NYfDei26jqkq9q6nKT5e5t/1Xv6AVhVp+XdHmrx5tb8q6eWa7sTIob/epsht55onW1DX9Qzr7LsWLx6FZvGFMekW/G7+/T8H26NrssuaxdWhG6E3yxva2cW/Cf3QEWBJeIuHHhx+qxO6p9XD1iRoAAAAAAAAAAAJbwJGijM+rtn3bOKTXgkv6iZtubw2uRvlV0ZTSXp4K70vPeHb3da2+qJxi6tg52M6shxlXOPK17fAFfVZF9MXGq6yEXKMmoyaTkt9n8rd7fJ5qc21CDfdJdE/L9P8Ap3tT4bnXKd+BbG3F5tt5PZx9mY03AowLY351sHNLeMIvdICUahe7dOjHfuS2bfwQTIwpc29STbb7F1fz8HY1LX4TrlVT1TOB9RYuble262/wDSAAAAAAAAAABmMpRe8W0/YwANryLn5sl09zxKUpfybZ5AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAIGAwUHAQT/xAApEAACAgIBAgQGAwAAAAAAAAAAAQIDBBEFBiIhMVFhEhMUMkFxUoHx/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AOGgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAepNvSMuHjW5mTXj0R+Kyx6SOocB0njcJxc+S5aVSjCqU5zcdte2vUDmNWDlWrddE2t68vyRuxcihtW02Q1/KLNzynUWXm5Fs8Gv6XHUk1CEdtfhbfqfRxHPyybFjcvGNtcu1XNacG/LfsBWAWfqHpt4tby8PTqf3QXmisAAAAAAAAAAABaOh66a+Qjl2zScU1FNeCZcOvs6zM6WtjU+1Tg5JflJ/4c04zOeHdt+NcvuResLlsLMxvl3SjKuUdOO/Br3QHPqcnIojKNF9tcZuLkoTaUmntb16PxRCM7O6MZS1NraT82b/lOmpwnO7jZq7F35t6cPZmPjuMrxLo359kO3ujBPf8AYFqvyJT4qFcn3qCTb/RRcnDm7G60m3LXwp7b90jdcjz1XwTqo00yvfU2KTlF6bTW/TfmBgAAAAAAAAAAAlGUovcZNP2IgDM8q9rXzZa/ZjlOUvuk2RAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMGAQIHBQT/xAApEAACAgIBAgYCAgMAAAAAAAAAAQIDBBEFBiESMTJBUXETFBVhIpGx/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AOGgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACTHpsyb4U0xcrJyUYpe7OndMdHU8dgvkeVdSjCMrJymvSkgOaVYmRapOumbUfPsYuxMih6tpsh9xPb5fqO7Kybf42pY2MtaUY7k0uybZJxXUMrbFj8vFXUy7fl1qUN/P8AQFaBaOf6bdVTzMLTh5ygn/z+ir+QAAAAAAAAAAAWLoumlcnXk3TS/G34U17/ADv/AGXzrPkLMnpPLroelqO/D7xTWzlnHZksO7xecH6kXrjuZxMmhV2yTg1pp+/2gOf1ZF1EbI02zrViUZqMmvEk00n890n9pGrtsk5t2Sbs9b36u++/z37lg5Xpxxssu4yatx13ab7wPmwOLjRbC7PnCMV/koJ72BaqsiT4SqufrjXFPfzopOXiylbJwScnLXhXm9/CPaz+dqjCVdHfa0V79mxWeOLaffT+NgQtNPT80YAAAAAAAAAAGYylF7i2vowAJv2r9a/LLX2RysnL1SbNQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAf/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAYBAgMFBwT/xAAtEAACAgIBAgQFAwUAAAAAAAAAAQIDBBEFBiESEzFBIjJRYXFCcoGRobHR4f/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAurhK2yNdacpSaSS92dG6S6J8FUc3k4VKKbk3N9opL3A53XRbam665S0tvSFlNtb1ZXOP7otEg5zqGuWVbVxFMKsZaipuO5T17/Ypx3UXm2Ro5euFtLelalqUP9oCOAk/O9NyqqeXhalX6yin/gjAAAAAAAAAAAAb3pGiqfK033TSjVLaT+vsdH6o5GdvSudVjvT8rXw+633/ALHJePy5Yl3iXeL7SRO+M5jFyMdVTknDWmt+v5AgFGTdjq1UWSgrq3XZr9UW02n/AERSV9sp2zdkvFbvxvfzbe3v+Tecx07KFs7uMkrsf1cU+8P+HkwuJlGyNmc411b3rfeQEswciT4Cmub+NVJdyGZ2LJ3WSgl83dfXb9je5nNY9MHXTp9tEbeVPzvMi9ST2vswMDTTaa00UKtuTbb236soAAAAAAAAALozlF7jJr8FoA9CzclR8MbppP11LWzHO6yfzTb/AJMYAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP/2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAYBAgMFBwT/xAAqEAACAgEDAgUDBQAAAAAAAAAAAQIDEQQFIQYSEzEyQXFCYaEUUVKBsf/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwDhoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAuhCVk4wgm5SeEl7s6F0n0S3UtbucK+xZk+98RSXuBz6FVlmeyEpYWXheQnXOHE4Sj8rBv9636r9TZVs9MKtOsR73HLnj3+w2/fo32Ro3auFlb4VqilKGf9QEdBJN86cnRXLVaPEqvqin5fBGwAAAAAAAAAAA3nSWnrs3Wm66SUa5Zw/39jpHVO4Ss6U11Wm4fhdr7fdZ5/ByXb9XLSXd3nF8NE72zd9LqdOq7JpwxhrPn8gQCjU3adWqmxwV1brsx9UW08fhFJX2ynbNzfdbnvf8svL/ACbveOnpVWyt26Su075wnzA8ui2mSsjZrmq6k84zzICW6K+T6fohZ61UlyQrXaWXjWTil6uUvu/Y32t3qimuVdOJcYI29XZ4viReGn3L7MDA002msNFCsm5NuTy35tlAAAAAAAAABdGcoPMZNfDLQB6VrtVGLjG+aTWHiT5MU7rJ+qbf9mMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAIGAQMHBAX/xAArEAACAgIBAgUEAQUAAAAAAAAAAQIDBBEFEiEGEzFBUSIyYXEjM1KBsfD/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4aAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJ1VzusjXVFynJ6SXuzofhnwVGrEefy8K1XGEpuU39MYpe4HPIVzmm4QlJL10t6MShKD1KLT/K0fe5Tn4PIshxOPCnG2ulyjuUte/wCDfx3NU8hbHG5amvc/phdGKWm/Zr4ArALBzvh23Cg8nHXXQ33SfeJXwAAAAAAAAAAAsXgrHrfLV5Fs4pV76U/n/tl88c8jO3wjk143ZPojLp/t2tnLeNzHiXbe+h+uvYveFyWJnYjovknVKPTKO+zA5/j5d+NC2FM+mNqiprpT3qSkvX8pEPOs/k+r+p92l699/wCz6/LeHrsa6UsNrIx39sovuv2Q43inG6Fue1XWu/S33kBcJZErOErjPXmeXFPfzooeViTVkpQj26ta/ZYeQ5uiuuVdWntaK2syyNvmQepLbT+GwPMDLbbbfdswAAAAAAAAAJwsnW9wk1+mQAHqXIZag4K+ai/VKT0/2aZ322ffZJ/5NYAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAP//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAUGAQIHAwT/xAApEAACAgIBAgUEAwEAAAAAAAAAAQIDBBEFBiESIkFhcRMxUZEUQlKx/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AOGgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADaEJWTjCCcpSekl6svvS/RLnR/N5WEFUlKbc5eWMUvUChKLe9JvX30YaaemmvknOU5qlZFtXEUQqxtpKTj5pa9fbZtg8vTm2xo5WmpqXaNsYpOLf59gIAE9zXT12FF30RcqPXT3ogQAAAAAAAAAAAnekMeuzlqbrZRUa5bSfqzovWHIOfSOZVjeXcFFqP+drZyfj8t4l3i/q/vovvH8ri5eKqbZJ1yj4ZL0l8gc+oybseNsaZ+FXQ8E1peaO1LX7iv0YlfZKVsnLvbvx9vv33/ANRM8v07Zj3SngSWRjvutPvH2Z48fxEldCzO1XUnvwt95AW+i+VnAUws72fSinv4KNmYk422ShHspd18ssWfzePTXKurUu2isvMs+srIvzJ+JezA+ZrT0zBmUnKTlJ7be2zAAAAAAAAAA2hZOD3CTXwzUAfVHkcuMHCN9ijLtJKT7/J5TyLZ9pWSa/GzyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB/9k=]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAEFAQAAAAAAAAAAAAAAAAYBAgMFBwT/xAApEAACAgIBAgQGAwAAAAAAAAAAAQIDBBEFBjESIUFRExQiMmFxUrHR/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AOGgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAC6EJWTjCCcpSekl6snnTHRXxMf53lYRVSjKbc5aiopeoECUW96Teu+ihvuS5rHhkWV8RjVwx9rUpx85a9fwZ+P5PF5S1Y3J49MLJ7ULYR0m36P/QI0Dec309fx8XdXFyo9++jRgAAAAAAAAAABvuj8euzl6brpLw1ttJ+rOgdbchJ9I5NWL9KfhjJR/jtbOWcdlvEu2/tfcneFyOJn4Tx757qlHwyW+4EAoyrseFsKpKMbUlNOKe0pKS7/AJSLPjWbsfi07Pu0kt+e/wCza8rwF+Jc3jP5ihv6ZQfmv2W8ZxM3dG3NXw6oven3kBNnkO7hK42JObrj4t++iA5eDYpW2Vw+mDXiW0u70tL18/YkWfzePTXKqvUvLRGPnZq1WR+5NtP2YHma09MoVk3KTk3tt7ZQAAAAAAAAAXwtnW9wm4/plgA9i5PMjBwjkTUX3Sfcw2ZV9i1OyTXtswgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//Z]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAQFAgMGBwH/xAArEAACAgEDAgUCBwAAAAAAAAAAAQIDEQQFMRIhBhNBUWEHIhUyM1KRscH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGUIynJRgm5PhIsr9ns0WhWq1slDqajCpP7pPGf4AqwZdXwuME7S6OvW1S8hON0eY5ysAV4Nl9NlFjrti4yXozWAAAAAAAAAAAHW+CdrhdOzUaiKwsKKY+o2VuemjH9JUfbjjOe/+EXw1ucKrIwsfS184ydLvGi02/aNLzoxvh3rk/T4A8+lq7pUQok4uuEHCK6I5ScurnGefXn04LDw1bP8X0yfeEVJPt6d3/Zpu2TcKrXW9O5NPmLTTL/Ytuq22M79ZOKuaxj9q9gMvFmlrujGdcV1Jcrk5CdcoNprg6Tfd2qur8qtrK7ZRRT1SdM61FNzeW8cY9gIoAAAAAAAAAA+p44JNW4aqrtG2WPZsigCyt3zX21wrne3CH5Y+xEu1movbdts5Z5y+TQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//2Q==]],
        [[/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAkGBwgHBgkIBwgKCgkLDRYPDQwMDRsUFRAWIB0iIiAdHx8kKDQsJCYxJx8fLT0tMTU3Ojo6Iys/RD84QzQ5Ojf/2wBDAQoKCg0MDRoPDxo3JR8lNzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzc3Nzf/wAARCABsAGwDASIAAhEBAxEB/8QAGwABAAIDAQEAAAAAAAAAAAAAAAMEAQUGBwL/xAAoEAEAAgEEAQMDBQEAAAAAAAAAAQIDBAURIRIGQXETMWEUI1FSgbH/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A8NAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABPfS5seCM2SnhSZ4r5dTPxAIASY8VssT4d2jvx/AIxm0TWeLRxLAAAAAAAAAN76a22uqvfNkrzFeoj8rHrjT/ptdpqVmZx/Rjj557RemtfiwZqxk6t8/d0+76LT77o4rOaK5qd47T7fj4B59bVZrYa4ZvzjrWaRHjHUTby/wCrexc5N001Ld0iZiY49u2M+za/DlnHbT2tMT96zzEt3sW3U2/y1GstWMsxxFf6wD49T7Xjrxl01YjrmYhzFqzWZiYmJh0u97vizY/pY5jmPeGhyajyx2p4xzaeZngFcAAAAAAAGYnieYWsO46vDERTNbiPaVQBs8u/a/LjpjtmnwpHFa/wp5tXnzz+5ltP+oAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAH//2Q==]],
    }
    local function decodeBase64(data)
        local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        local map = {}
        for i = 1, 64 do
            map[string.byte(alphabet, i)] = i - 1
        end
        local out, count = {}, 0
        local bits, nbits = 0, 0
        for i = 1, #data do
            local v = map[string.byte(data, i)]
            if v then
                bits = bits * 64 + v
                nbits = nbits + 6
                if nbits >= 8 then
                    nbits = nbits - 8
                    count = count + 1
                    out[count] = string.char(math.floor(bits / 2 ^ nbits))
                    bits = bits % 2 ^ nbits
                end
            end
        end
        return table.concat(out)
    end
    -- devolve a lista de assets dos quadros, ou nil quando o executor nao grava/carrega arquivos
    local function floaterFrames()
        if type(writefile) ~= "function" or type(getcustomasset) ~= "function" then
            return nil
        end
        local ok, ids = pcall(function()
            if type(isfolder) == "function" and type(makefolder) == "function" and not isfolder("sagebait") then
                makefolder("sagebait")
            end
            local out = {}
            for i, b64 in ipairs(FLOATER_FRAMES) do
                local path = string.format("sagebait/floater_%03d.jpg", i)
                writefile(path, decodeBase64(b64))
                out[i] = getcustomasset(path)
            end
            return out
        end)
        if ok and type(ids) == "table" and #ids == #FLOATER_FRAMES then
            return ids
        end
        return nil
    end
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
        if type(Compat.hidegui) == "function" then
            placed = pcall(Compat.hidegui, Root)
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

        -- imagem de fundo: 60% visivel, 40% transparente (ImageTransparency = 0.4)
        if WINDOW_BG_IMAGE ~= "" then
            local backdrop = new("ImageLabel", {
                Name = "WindowBackground",
                Size = UDim2.fromScale(1, 1),
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                Image = WINDOW_BG_IMAGE,
                ImageTransparency = 0.4,
                ScaleType = Enum.ScaleType.Crop,
                ZIndex = 0,
            }, Shell)
            round(backdrop, UDim.new(0, Lib.CornerRadius), true)
        end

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

new("TextLabel", {
            Position = UDim2.fromOffset(16, 10),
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

        -- botao flutuante: a imagem enviada, parada, num circulo com borda discreta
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
        local frameIds = floaterFrames()
        if frameIds then
            local picture = new("ImageLabel", {
                Size = UDim2.fromScale(1, 1),
                BackgroundTransparency = 1,
                Image = frameIds[1],
                ScaleType = Enum.ScaleType.Crop,
                ZIndex = 51,
            }, floater)
            round(picture, PILL)
            -- o GIF original tem 40 ms por quadro; o loop para quando a janela esta fechada ou o script descarregado
            task.spawn(function()
                local i = 1
                while not Lib.Unloaded and floater.Parent do
                    if floater.Visible then
                        i = i % #frameIds + 1
                        picture.Image = frameIds[i]
                    end
                    task.wait(0.04)
                end
            end)
        else
            new("TextLabel", {
                Size = UDim2.fromScale(1, 1),
                BackgroundTransparency = 1,
                Font = FONT_HEAD,
                TextSize = 14,
                TextColor3 = Theme.Text,
                Text = "SB",
                ZIndex = 51,
            }, floater)
        end
        bind(floater.MouseButton1Down, function()
            Motion.to(floaterScale, { Scale = 0.9 }, "micro")
        end)
        bind(floater.MouseButton1Up, function()
            Motion.to(floaterScale, { Scale = 1 }, "pop")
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
                Text = "",
                AutoButtonColor = false,
                LayoutOrder = #pages + 1,
            }, TabRail)
            round(button, UDim.new(0, 8))
            local edge = stroke(button, Theme.Accent, 1, 1)
            local glyph = Glyph.build(button, icon or "crosshair", Theme.SubText, 18, 3)
            glyph.Position = UDim2.fromOffset(10, 6)
            local label = new("TextLabel", {
                Position = UDim2.fromOffset(38, 0),
                Size = UDim2.new(1, -44, 1, 0),
                BackgroundTransparency = 1,
                Font = FONT_HEAD,
                TextSize = 12,
                TextColor3 = Theme.SubText,
                TextXAlignment = Enum.TextXAlignment.Left,
                Text = name,
                ZIndex = 3,
            }, button)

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
                        Motion.to(other.Label, { TextColor3 = Theme.SubText }, "hover")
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
                Motion.to(label, { TextColor3 = Theme.Text }, "hover")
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
                    Motion.to(label, { TextColor3 = Theme.Text }, "hover")
                    Glyph.paint(glyph, Theme.Text, "hover")
                end
            end)
            bind(button.MouseLeave, function()
                if ActiveTab ~= Tab then
                    Motion.to(label, { TextColor3 = Theme.SubText }, "hover")
                    Glyph.paint(glyph, Theme.SubText, "hover")
                end
            end)

            table.insert(pages, { Tab = Tab, Page = page, Button = button, Label = label, Edge = edge, Glyph = glyph })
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
    local session = genv[SESSION_KEY]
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

local MARK = SESSION_TAG .. "_root"
local MARK2 = SESSION_TAG .. "_holder"

do
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local session = genv[SESSION_KEY]
    if type(session) == "table" and type(session.tags) == "table" then
        table.insert(session.tags, MARK)
        table.insert(session.tags, MARK2)
    end
end


-- estado do hitbox (antes eram locais soltos; agrupados para liberar locais do bloco principal)
local Hitbox = {
    enabled = false,
    scale = 5.0,
    reach = 5.0,
    hooked = false,
    follow = nil,
    color = Color3.fromRGB(0, 0, 255),
    transparency = 0.3,
    boxes = {},
}

-- unico ponto que liga/desliga o hitbox: sempre reavalia a regra do hub
function Hitbox.setEnabled(value)
    Hitbox.enabled = value == true
    Compat.hub.refresh()
end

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
local hitRemoteLink = nil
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

local originals = setmetatable({}, { __mode = "k" })
local clones = setmetatable({}, { __mode = "k" })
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

Compat.hub.add({
    target = InteractRemote, method = "InvokeServer",
    enabled = function() return tshAnimationEnabled or hidariAnimationEnabled end,
    before = function(data)
        if data.Move ~= "Spike" then return end
        local character = LocalPlayer and LocalPlayer.Character
        if not (character and Compat.firesignal) then return end
        if tshAnimationEnabled then
            Compat.firesignal(EffectsRemote.OnClientEvent, {
                ["Character"] = character, ["Sound"] = "PowerSpike", ["Effect"] = "SpecialChargeSpikeVFX",
            })
        elseif hidariAnimationEnabled then
            Compat.firesignal(EffectsRemote.OnClientEvent, {
                ["Character"] = character, ["Sound"] = "PowerSpike", ["Effect"] = "HidariSpikeVFX",
            })
        end
    end,
})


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
    Compat.waitUntil(function() return notification:FindFirstChildWhichIsA("TextLabel", true) ~= nil end, 1)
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
        untrack(SAGEBAIT.NotifConn) 
        SAGEBAIT.NotifConn = nil 
    end
    if SAGEBAIT.NotifConn2 then 
        untrack(SAGEBAIT.NotifConn2) 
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
    SAGEBAIT.NotifConn = track(gui.ChildAdded:Connect(function(child)
        processNotification(child)
    end))
    SAGEBAIT.NotifConn2 = track(gui.DescendantAdded:Connect(function(child)
        if child:IsA("TextLabel") then
            Compat.waitUntil(function() return child.Text ~= "" end, 1)
            local player = LocalPlayer
            if not player then return end
            local text = child.Text or ""
            if string.find(text, player.Name) then
                child.Text = string.gsub(text, player.Name, SAGEBAIT.NameTag)
            end
        end
    end))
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
    if not (remote and Compat.firesignal) then
        CardFlash.log("fire: remote ou firesignal indisponivel")
        return false
    end
    CardFlash.firing = true
    CardFlash.expectUntil = os.clock() + CardFlash.lateWindow
    local before = CardFlash.findFrame()
    local ok, err = pcall(Compat.firesignal, remote.OnClientEvent, {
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
        untrack(CardFlash.conn)
        CardFlash.conn = nil
    end
    for i = #CardFlash.conns, 1, -1 do
        local link = CardFlash.conns[i]
        CardFlash.conns[i] = nil
        pcall(function() link:Disconnect() end)
        untrack(link)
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
    CardFlash.conn = track(persistent.DescendantAdded:Connect(CardFlash.onChild))
    table.insert(CardFlash.conns, track(persistent.AncestryChanged:Connect(function()
        if not CardFlash.listening then return end
        if not persistent:IsDescendantOf(LocalPlayer) then
            CardFlash.detach()
            CardFlash.reconnect()
        end
    end)))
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

-- release no unload: zera listening (senao reconnect religa por ate 15s) e depois faz detach
do
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local session = genv[SESSION_KEY]
    if type(session) == "table" then session.releaseCardFlash = disablePlayerCard end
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
        if SAGEBAIT.NotifConn then untrack(SAGEBAIT.NotifConn) SAGEBAIT.NotifConn = nil end
        if SAGEBAIT.NotifConn2 then untrack(SAGEBAIT.NotifConn2) SAGEBAIT.NotifConn2 = nil end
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
    local closest, shortest = nil, Hitbox.reach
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

Compat.hub.add({
    target = Workspace, method = "GetPartsInPart",
    enabled = function() return Hitbox.enabled end,
    override = function(self, callOriginal, probe, params)
        if typeof(probe) ~= "Instance" or typeof(params) ~= "OverlapParams" then return false end
        if params.FilterType ~= Enum.RaycastFilterType.Include then return false end
        local results = callOriginal(self, probe, params)
        if type(results) == "table" and not results[1] then
            local driver = reachableBall(params, LocalPlayer.Character)
            if driver then results[1] = driver end
        end
        return true, results
    end,
})

local function installHitboxHook()
    Compat.hub.refresh()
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
    if Hitbox.follow then return end
    Hitbox.follow = track(RunService.RenderStepped:Connect(function()
        for driver, shell in pairs(Hitbox.boxes) do
            if driver.Parent and shell.Parent then
                shell.CFrame = driver.CFrame
            end
        end
    end))
end

local function updateHitboxes(scale)
    if not Hitbox.enabled then return end
    Hitbox.reach = scale or Hitbox.reach
    installHitboxHook()
    installHitboxFollow()
    local folder = adornHolder()
    local live = {}
    for _, model in ipairs(ballModels()) do
        local driver = model.PrimaryPart or findFirstPart(model)
        if driver then
            live[driver] = true
            local shell = Hitbox.boxes[driver]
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
                Hitbox.boxes[driver] = shell
            end
            shell.Size = Vector3.new(2, 2, 2) * Hitbox.reach
            shell.CFrame = driver.CFrame
            shell.Color = Hitbox.color
            shell.Transparency = Hitbox.transparency
        end
    end
    for driver, shell in pairs(Hitbox.boxes) do
        if not live[driver] then
            if shell.Parent then
                shell:Destroy()
            end
            Hitbox.boxes[driver] = nil
        end
    end
end

local function removeHitboxes()
    for driver, shell in pairs(Hitbox.boxes) do
        if shell.Parent then
            shell:Destroy()
        end
        Hitbox.boxes[driver] = nil
    end
    local camera = Workspace.CurrentCamera or Camera
    local folder = camera:FindFirstChild(MARK)
    if folder then
        folder:Destroy()
    end
end

track(Workspace.ChildAdded:Connect(function(child)
    if child:IsA("Model") and child.Name:match("^CLIENT_BALL_%d+$") then
        Compat.waitUntil(function() return findFirstPart(child) end, 2, 0.05)
        if Hitbox.enabled and child.Parent then
            updateHitboxes(Hitbox.scale)
        end
    end
end))

if Hitbox.enabled then
    updateHitboxes(Hitbox.scale)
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
        target.Name = MARK -- identifica a parte como nossa; o sweepTags NAO varre o Workspace, quem remove e o releaseLines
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

-- release no unload: desliga as linhas e remove todos os beams (o unload nao passava por removeLine)
local function releaseLines()
    linesEnabled = false
    local players = {}
    for player in pairs(lines) do
        players[#players + 1] = player
    end
    for _, player in ipairs(players) do
        removeLine(player)
    end
end

do
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local session = genv[SESSION_KEY]
    if type(session) == "table" then session.releaseLines = releaseLines end
end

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

    if Compat.firesignal then
        Compat.firesignal(doMove.OnClientEvent, "Set", false, false)
        Receive.stamp = now
    end
end

track(RunService.Heartbeat:Connect(autoReceive))

track(LocalPlayer.CharacterAdded:Connect(function()
    Receive.stamp = 0
    Receive.part = nil
end))


Compat.hub.add({
    target = InteractRemote, method = "InvokeServer",
    enabled = function() return redirectSpikeEnabled end,
    before = function(data)
        if data.Move ~= "Spike" then return end
        local cam = Workspace.CurrentCamera
        if not cam then return end
        local dir = cam.CFrame.LookVector
        data.LookVector = dir
        data.Direction = dir
        if data.MoveDirection then data.MoveDirection = dir end
    end,
})

local function enableRedirectSpike()
    redirectSpikeEnabled = true
    Compat.hub.refresh()
end

local function disableRedirectSpike()
    redirectSpikeEnabled = false
    Compat.hub.refresh()
end

local AutoCorner = {
    enabled = false,
    side = "Auto",
    reach = "All",
}

Compat.hub.add({
    target = InteractRemote, method = "InvokeServer",
    enabled = function() return sanjuTiltEnabled end,
    before = function(data)
        if data.Move ~= "Spike" or not (data.TiltDirection and data.LookVector) then return end
        local tiltDir = data.TiltDirection
        if math.abs(tiltDir.X) > 0.01 or math.abs(tiltDir.Z) > 0.01 then
            local lookVec = data.LookVector
            local bend = Vector3.new(tiltDir.X, 0, tiltDir.Z)
            data.LookVector = Vector3.new(lookVec.X + bend.X * 0.3, lookVec.Y, lookVec.Z + bend.Z * 0.3).Unit
            data.TiltDirection = Vector3.new(tiltDir.X * 1.35, tiltDir.Y, tiltDir.Z * 1.35)
        end
    end,
})

local function enableSanjuTilt()
    sanjuTiltEnabled = true
    Compat.hub.refresh()
end

local function disableSanjuTilt()
    sanjuTiltEnabled = false
    Compat.hub.refresh()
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

    -- Auto: sempre um dos dois cantos de fundo, o mais proximo do personagem no momento do spike
    do
        local physicsDeep = AutoCorner.physics()
        local candidates = {
            Vector3.new(leftX, surfaceY, deepZ),
            Vector3.new(rightX, surfaceY, deepZ),
        }
        local best, bestDist
        for _, spot in ipairs(candidates) do
            local legal = true
            if physicsDeep and physicsDeep.isPositionInCourt then
                local ok, inside = pcall(physicsDeep.isPositionInCourt, spot, nil, nil, nil)
                legal = not ok or inside == true
            end
            if legal then
                local d = (Vector3.new(spot.X, 0, spot.Z) - Vector3.new(root.Position.X, 0, root.Position.Z)).Magnitude
                if not bestDist or d < bestDist then
                    best, bestDist = spot, d
                end
            end
        end
        if best then return best end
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

-- ===== Auto Corner: mira com rede + tilt aprendido em campo =====
AutoCorner.tiltScale = 1       -- multiplicador do tilt de profundidade (1 = sem correcao)
AutoCorner.tiltPending = nil   -- spike em observacao, aguardando a bola tocar a quadra

local function autoCornerDrop(origin)
    local map = Workspace:FindFirstChild("Map")
    local collide = map and map:FindFirstChild("BallCollideOnly")
    local net = collide and collide:FindFirstChild("Net")
    if not net then return 0.35 end -- sem rede encontrada: mantem o valor antigo
    local netTop = net.Position.Y + net.Size.Y * 0.5
    local headroom = origin.Y - netTop
    local standoff = math.max(math.abs(net.Position.Z - origin.Z), 2)
    return math.clamp(0.45 * headroom / standoff, -0.05, 0.30)
end

Compat.hub.add({
    target = InteractRemote, method = "InvokeServer",
    enabled = function() return AutoCorner.enabled end,
    before = function(data)
        if data.Move ~= "Spike" and data.Move ~= "ServeSpike" then return end
        local steer = AutoCorner.steer
        if typeof(steer) ~= "Vector3" then return end
        local flat = Vector3.new(steer.X, 0, steer.Z)
        if flat.Magnitude <= 0.01 then return end
        flat = flat.Unit

        local ball = getNearestBall()
        local origin = ball and ball.Position or Vector3.zero
        local aim = (flat - Vector3.new(0, autoCornerDrop(origin), 0)).Unit
        data.LookVector = aim
        data.Direction = aim

        if typeof(data.TiltDirection) == "Vector3" then
            local t = data.TiltDirection
            data.TiltDirection = Vector3.new(t.X, t.Y, t.Z * AutoCorner.tiltScale)
        end

        if data.Move == "Spike" and ball then
            local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
            local spot = cornerPoint()
            local _, _, surfaceY = AutoCorner.bounds()
            if root and spot and surfaceY then
                AutoCorner.tiltPending = {
                    start = ball.Position,
                    t0 = os.clock(),
                    spot = spot,
                    rootZ = root.Position.Z,
                    surfaceY = surfaceY,
                }
            end
        end
    end,
})

-- observa a bola depois do spike e ajusta o multiplicador do tilt
track(RunService.Heartbeat:Connect(function()
    local p = AutoCorner.tiltPending
    if not p then return end
    if os.clock() - p.t0 > 3 then
        AutoCorner.tiltPending = nil
        return
    end
    local ball = getNearestBall()
    if not ball or not ball.Parent then return end
    local pos = ball.Position
    if (pos - p.start).Magnitude < 6 or pos.Y > p.surfaceY + 1.5 then return end
    AutoCorner.tiltPending = nil

    local physics = AutoCorner.physics()
    local inside = true
    if physics and physics.isPositionInCourt then
        local ok, res = pcall(physics.isPositionInCourt, pos, nil, nil, nil)
        inside = not ok or res == true
    end

    local reachTarget = math.abs(p.spot.Z - p.rootZ)
    local reachLand = math.abs(pos.Z - p.rootZ)
    if reachTarget < 1 or reachLand < 1 then return end

    local ratio = reachTarget / reachLand
    if (not inside) or (reachLand < reachTarget - 3) then
        AutoCorner.tiltScale = math.clamp(AutoCorner.tiltScale * (1 + 0.5 * (ratio - 1)), 0.25, 1.2)
    end
    print(("AutoCorner: caiu em Z=%.1f (alvo %.1f), dentro=%s, tiltScale=%.3f")
        :format(pos.Z, p.spot.Z, tostring(inside), AutoCorner.tiltScale))
end))

AutoCorner.installAim = function()
    Compat.hub.refresh()
end

Compat.hub.add({
    target = InteractRemote, method = "InvokeServer",
    enabled = function() return maxChargeEnabled end,
    before = function(data)
        if data.Move == "Spike" then
            data.Charge = 1.0
            data.SpecialCharge = 1.0
        end
    end,
})

local function enableMaxCharge()
    maxChargeEnabled = true
    Compat.hub.refresh()
end

local function disableMaxCharge()
    maxChargeEnabled = false
    Compat.hub.refresh()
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
    if type(Compat.getconnections) ~= "function" then return end
    local listed, cons = pcall(Compat.getconnections, signal)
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
        Hush.links[#Hush.links + 1] = track(animator.AnimationPlayed:Connect(function(track)
            if not Hush.active or os.clock() > Hush.animUntil then return end
            if Hush.loud[track.Priority] then
                pcall(track.Stop, track, 0)
            end
        end))
    end

    for _, root in ipairs({ Workspace, game:GetService("SoundService"), character }) do
        if root then
            Hush.links[#Hush.links + 1] = track(root.DescendantAdded:Connect(function(inst)
                if Hush.active then
                    Hush.quiet(inst)
                end
            end))
        end
    end
end

Hush.stop = function()
    if not Hush.active then return end
    Hush.active = false
    for _, link in ipairs(Hush.links) do
        pcall(function() link:Disconnect() end)
        untrack(link) -- tira do Maid: sem isso a lista cresce a cada ativacao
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

do
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local session = genv[SESSION_KEY]
    if type(session) == "table" then session.releaseHush = Hush.stop end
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

Compat.hub.add({
    target = InteractRemote, method = "InvokeServer",
    enabled = function() return typeof(Silent.steer) == "Vector3" and os.clock() < Silent.expiry end,
    before = function(data)
        local steer = Silent.steer
        if typeof(steer) ~= "Vector3" or os.clock() >= Silent.expiry then return end
        if data.Move ~= "Spike" and data.Move ~= "ServeSpike" then return end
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
    end,
})

Silent.install = function()
    Silent.hooked = true
    Compat.hub.refresh()
end

local function fireNewSpike()
    if not newSilentSpikeEnabled then return end
    if not Compat.firesignal then return end
    local newRemote = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.BallService.RE.DoMove
    Hush.start()
    local hadHitbox = Hitbox.enabled
    Hitbox.setEnabled(true)
    updateHitboxes(300.0)
    local dir = enemyAim() or Camera.CFrame.LookVector
    Silent.steer = dir
    Silent.expiry = os.clock() + 0.8
    Silent.install()
    Compat.firesignal(newRemote.OnClientEvent, "Spike", false, false, dir)
    task.spawn(function()
        task.wait(0.3)
        Hitbox.setEnabled(hadHitbox)
        if hadHitbox then
            updateHitboxes(Hitbox.scale)
        else
            removeHitboxes()
        end
        Hush.stop()
    end)
end

local function createNewSpikeButton()
    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = MARK
    Compat.hidegui(screenGui)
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
    desyncConnection = track(UserInputService.JumpRequest:Connect(function()
        if desyncEnabled then
            task.wait(0.03)
            if Compat.firesignal then
                Compat.firesignal(doMove.OnClientEvent, "Spike", false, false)
            end
        end
    end))
    desyncEnabled = true
end

local function disableDesync()
    if desyncConnection then
        untrack(desyncConnection)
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

    Compat.withIdentity(2, function()
        require(module)(character)
        require(ReplicatedStorage.Tools.Sound).fromName(white and "Kazana_White" or "Kazana_Blue")({})
    end)
end))

local function playDashEffect(direction)
    Compat.withIdentity(2, function()
        local Effect = require(ReplicatedStorage.Content.Effect)
        Effect:Play("KuraiDashFX")({
            Player = LocalPlayer,
            Direction = direction,
        })
    end)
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
    Compat.hidegui(screenGui)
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
    Compat.hidegui(screenGui)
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
        local ok = Compat.withIdentity(2, fn)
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
    Compat.hidegui(screenGui)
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

Compat.hub.add({
    target = Serve, method = "InvokeServer",
    enabled = function() return maxServeEnabled end,
    override = function(self, callOriginal, a1, _, ...)
        local out = table.pack(callOriginal(self, a1, 5, ...))
        return true, table.unpack(out, 1, out.n)
    end,
})

local function enableMaxServe()
    maxServeEnabled = true
    Compat.hub.refresh()
end

local function disableMaxServe()
    maxServeEnabled = false
    Compat.hub.refresh()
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

    Compat.withIdentity(2, function()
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

    if leadFeetLink then
        untrack(leadFeetLink)
        leadFeetLink = nil
    end

    local expiry = os.clock() + (tuning.Duration or 2)
    leadFeetLink = track(RunService.Heartbeat:Connect(function(delta)
        if not root.Parent or humanoid.FloorMaterial ~= Enum.Material.Air or os.clock() >= expiry then
            if controller then
                controller.IsBusy:set(false)
            end
            if leadFeetLink then
                untrack(leadFeetLink)
                leadFeetLink = nil
            end
            return
        end
        local velocity = root.AssemblyLinearVelocity
        local drop = math.max(velocity.Y + (tuning.Acceleration or -10000) * delta, tuning.TerminalVelocity or -300)
        root.AssemblyLinearVelocity = Vector3.new(velocity.X, drop, velocity.Z)
    end))
end

local function createLeadFeetButton()
    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = MARK
    Compat.hidegui(screenGui)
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
        seen.__jerseyHook = track(LocalPlayer.CharacterAdded:Connect(function(character2)
            pickedTeam = nil
            if character2:WaitForChild("UpperTorso", 10) and autoApplyJersey then
                task.wait(1)
                applyJersey(selectedJersey)
            end
        end))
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
        seen.__ballHook = track(Workspace.ChildAdded:Connect(function(child)
            if not autoApplyBallSkin or not child:IsA("Model") or not child.Name:match("^CLIENT_BALL_") then
                return
            end
            task.spawn(function()
                Compat.waitUntil(function() return child.PrimaryPart or child:FindFirstChildWhichIsA("BasePart") end, 2, 0.05)
                if autoApplyBallSkin and child.Parent then
                    sweep()
                end
            end)
        end))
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

    Compat.withIdentity(2, function()
        task.spawn(require(module), character, { IsStrong = strong })
    end)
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
    local session = type(genv[SESSION_KEY]) == "table" and genv[SESSION_KEY] or nil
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
    if not (Compat.getrawmetatable and Compat.setreadonly and Compat.getnamecallmethod) then return end
    local located, remote = pcall(function()
        return ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.InventoryService.RF.Equip
    end)
    if not located or not remote then return end

    Vault.worn = true
    Compat.hub.add({
        target = remote, method = "InvokeServer",
        enabled = function() return Vault.worn == true end,
        override = function(self, callOriginal, id, slotArg)
            if type(id) ~= "string" or not Vault.real then return false end
            local kind, entry = Vault.typeOf(id)
            if not Vault.real[id] then
                if Vault.emote.enabled and Vault.emote.isEmoteEntry(entry) then
                    Vault.emoteEquip(id, slotArg)
                    return true, true
                end
                if kind and Vault.currentSlot(kind) == id then
                    Vault.revert(kind)
                    return true, true
                end
                Vault.dress(id)
                return true, true
            elseif kind then
                Vault.paint(kind, id, entry)
            end
            return false
        end,
    })
    Compat.hub.refresh()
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
            pcall(untrack, connection)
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
        -- a pasta MARK_emotes nao esta em session.tags: sem isso sobra no Workspace apos o unload
        local emoteHolder = Workspace:FindFirstChild(MARK .. "_emotes")
        if emoteHolder then
            pcall(function()
                emoteHolder:Destroy()
            end)
        end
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
    local session = genv[SESSION_KEY]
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
    hitRemoteLink = hitRemoteLink or track(Remote.OnClientEvent:Connect(function(...)
        local args = {...}
        local myName = LocalPlayer.Name
        for _, val in pairs(args) do
            if tostring(val) == myName then
                isLocalHit = true
                break
            end
        end
    end))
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
        if Compat.firesignal then
            Compat.firesignal(Remote.OnClientEvent, table.unpack({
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
    hitConnection = track(workspace.ChildAdded:Connect(function(child)
        if child.Name == "HitIndicator" then
            if child.Color == Color3.fromRGB(0, 255, 0) then
                fireHitRemote(child.Position)
            end
        end
    end))
    hitConnection2 = track(workspace.DescendantAdded:Connect(function(child)
        if child.Name == "HitIndicator" and child:IsA("BasePart") then
            if child.Color == Color3.fromRGB(0, 255, 0) then
                fireHitRemote(child.Position)
            end
        end
    end))
    hitRemovedConnection = track(workspace.DescendantRemoving:Connect(function(child)
        if child.Name == "HitIndicator" then
            hasFired = false
            isLocalHit = false
        end
    end))
end

local function disableHitEffect()
    if hitConnection then
        untrack(hitConnection)
        hitConnection = nil
    end
    if hitConnection2 then
        untrack(hitConnection2)
        hitConnection2 = nil
    end
    if hitRemovedConnection then
        untrack(hitRemovedConnection)
        hitRemovedConnection = nil
    end
    if hitRemoteLink then
        untrack(hitRemoteLink)
        hitRemoteLink = nil
    end
    hasFired = false
    isLocalHit = false
end

local function setupCharacter(character)
    local humanoid = character:WaitForChild("Humanoid")
    local rootPart = character:WaitForChild("HumanoidRootPart")
    
    if shiftLockConnection then
        untrack(shiftLockConnection)
        shiftLockConnection = nil
    end

    shiftLockConnection = track(humanoid:GetPropertyChangedSignal("Jump"):Connect(function()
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
    end))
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

-- Auto Style: alvos multiplos (set normalizado), limite de spins e rollback automatico
local StyleAuto = { targetNames = {}, targetOrder = {}, restoring = false, loaded = nil, running = false, cycle = false, limit = 0, readDelay = 0.3, path = "SAGEBAIT/style_auto.json" }

function StyleAuto.normalize(text)
    if type(text) ~= "string" then return "" end
    local t = string.lower(text)
    t = string.gsub(t, "%s+", " ")
    t = string.gsub(t, "^ ", "")
    t = string.gsub(t, " $", "")
    return t
end

function StyleAuto.hasTarget(name)
    return StyleAuto.targetNames[StyleAuto.normalize(name)] ~= nil
end

function StyleAuto.hasAnyTarget()
    return #StyleAuto.targetOrder > 0
end

function StyleAuto.addTarget(name)
    local key = StyleAuto.normalize(name)
    if key == "" or StyleAuto.targetNames[key] then return false end
    StyleAuto.targetNames[key] = name
    table.insert(StyleAuto.targetOrder, key)
    return true
end

function StyleAuto.clearTargets()
    StyleAuto.targetNames = {}
    StyleAuto.targetOrder = {}
end

function StyleAuto.targetList()
    local out = {}
    for i, key in ipairs(StyleAuto.targetOrder) do
        out[i] = StyleAuto.targetNames[key]
    end
    return out
end

function StyleAuto.readCurrent()
    local ok, text = pcall(function()
        return LocalPlayer.PlayerGui.Interface.Lobby.Styles.TopPanel.DisplayName.Text
    end)
    if ok and type(text) == "string" and text ~= "" then
        return text
    end
    return nil
end

function StyleAuto.save()
    if StyleAuto.restoring or type(writefile) ~= "function" then return end
    pcall(function()
        if type(isfolder) == "function" and type(makefolder) == "function" and not isfolder("SAGEBAIT") then
            makefolder("SAGEBAIT")
        end
        local HttpService = game:GetService("HttpService")
        local ok, encoded = pcall(HttpService.JSONEncode, HttpService, {
            enabled = autoSpin == true,
            resume = StyleAuto.cycle == true,
            spintype = spinType,
            limit = StyleAuto.limit,
            targets = StyleAuto.targetList(),
        })
        if ok then
            writefile(StyleAuto.path, encoded)
        end
    end)
end

function StyleAuto.load()
    if type(readfile) ~= "function" or type(isfile) ~= "function" then return nil end
    local ok, data = pcall(function()
        if not isfile(StyleAuto.path) then return nil end
        local HttpService = game:GetService("HttpService")
        return HttpService:JSONDecode(readfile(StyleAuto.path))
    end)
    if ok and type(data) == "table" then
        return data
    end
    return nil
end

StyleAuto.loaded = StyleAuto.load()
if type(StyleAuto.loaded) == "table" then
    if type(StyleAuto.loaded.targets) == "table" then
        for _, name in ipairs(StyleAuto.loaded.targets) do
            StyleAuto.addTarget(name)
        end
    end
    StyleAuto.limit = tonumber(StyleAuto.loaded.limit) or 0
end

function StyleAuto.collectGroup(gui, groupName)
    local okRoot, groups = pcall(function() return gui.Interface.Lobby.Styles.RaritiesPanel.Groups end)
    if not okRoot or not groups then return {} end
    local dropdown = groups:FindFirstChild(groupName .. "_Dropdown")
    local group = groups:FindFirstChild(groupName .. "_Group")
    local dropdownHidden = false
    if dropdown and dropdown:IsA("GuiObject") then
        dropdownHidden = not dropdown.Visible
    end
    if group and (not dropdown or dropdownHidden) and type(firesignal) == "function" then
        pcall(function() firesignal(group.Activated) end)
        pcall(function() firesignal(group.MouseButton1Click) end)
        task.wait(0.4)
        dropdown = groups:FindFirstChild(groupName .. "_Dropdown")
    end
    local out = {}
    if dropdown then
        for _, obj in ipairs(dropdown:GetDescendants()) do
            if obj:IsA("TextLabel") and obj.Name == "DisplayName" and obj.Text ~= "" then
                table.insert(out, obj.Text)
            end
        end
    end
    return out
end

function StyleAuto.refreshList()
    local okGui, gui = pcall(function() return LocalPlayer.PlayerGui end)
    if not okGui or not gui then return end
    -- so le a lista quando o usuario aperta o botao e o lobby ja esta aberto; nunca toca na tela
    if not StyleAuto.lobbyExists() then
        Library:Notify("Ler lista: entre no lobby primeiro.")
        return
    end
    if not StyleAuto.ensurePanel() then
        Library:Notify("Ler lista: a aba Styles nao abriu.")
        return
    end
    local found = {}
    for _, groupName in ipairs(StyleAuto.groupNames) do
        for _, name in ipairs(StyleAuto.collectGroup(gui, groupName)) do
            table.insert(found, name)
        end
    end
    if #found == 0 then return end
    local merged, seen = {}, {}
    local function push(name)
        local key = StyleAuto.normalize(name)
        if key ~= "" and not seen[key] then
            seen[key] = true
            table.insert(merged, name)
        end
    end
    for _, name in ipairs(StyleAuto.baseList) do push(name) end
    for _, name in ipairs(found) do push(name) end
    Options.stylelist:SetValues(merged)
    Library:Notify("Lista de estilos atualizada: " .. #found .. " lidos dos grupos Secret/Evo/Ultra.")
end

function StyleAuto.rollback()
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
end

-- true: ao entrar, religa o giro se ele estava ligado ao sair
StyleAuto.resumeOnJoin = true

function StyleAuto.restore()
    pcall(function()
        local data = StyleAuto.loaded
        if type(data) ~= "table" then return end
        if data.spintype == "Normal" or data.spintype == "Lucky" then
            spinType = data.spintype
            Options.spintype:SetValue(data.spintype, true)
        end
        Options.spinlimit:SetValue(tostring(StyleAuto.limit), true)
        -- so retoma o giro quando o teleporte veio do rollback; sair do jogo deixa desligado
        local enable = data.enabled == true and StyleAuto.hasAnyTarget()
            and (data.resume == true or StyleAuto.resumeOnJoin)
        autoSpin = enable
        Toggles.autostyle:SetValue(enable, true)
        if enable then
            StyleAuto.start()
        end
    end)
    StyleAuto.cycle = false
    StyleAuto.restoring = false
    StyleAuto.save()
end

-- nomes do botao de Styles em ingles e portugues (comparacao em minusculas)

StyleAuto.panelNames = { ["styles"] = true, ["estilos"] = true }
StyleAuto.dumped = false
StyleAuto.baseList = {}
StyleAuto.groupNames = { "Secret", "Evo", "Ultra" }


StyleAuto.lastClick = 0

function StyleAuto.lobbyExists()
    local ok, lobby = pcall(function()
        return LocalPlayer.PlayerGui.Interface.Lobby
    end)
    if not ok or not lobby then return false end
    if lobby:IsA("GuiObject") and not lobby.Visible then return false end
    return true
end

-- toque no titulo: no maximo 5 toques por execucao, um a cada 3 s, so ate o lobby aparecer
StyleAuto.lastTap = 0
StyleAuto.titleTaps = 0
StyleAuto.titleDone = false

-- tela de titulo = sem lobby e sem personagem carregado (dentro da partida o personagem existe)
function StyleAuto.onTitleScreen()
    if StyleAuto.lobbyExists() then return false end
    return LocalPlayer.Character == nil
end

-- toque no centro da tela (tela de titulo "pressione qualquer botao"); so usado antes do lobby existir
function StyleAuto.tapTitle()
    local okVim, vim = pcall(function()
        return game:GetService("VirtualInputManager")
    end)
    if not okVim or not vim then return false end
    local okSize, size = pcall(function()
        return workspace.CurrentCamera.ViewportSize
    end)
    if not okSize or not size then
        size = Vector2.new(800, 600)
    end
    local x, y = size.X / 2, size.Y / 2
    return (pcall(function()
        vim:SendMouseButtonEvent(x, y, 0, true, game, 0)
        task.wait(0.05)
        vim:SendMouseButtonEvent(x, y, 0, false, game, 0)
    end))
end

-- so mexe na UI quando o lobby ja existe e o botao Styles esta visivel; nunca clica na tela de titulo
function StyleAuto.ensurePanel()
    local okGui, gui = pcall(function() return LocalPlayer.PlayerGui end)
    if not okGui or not gui then return false end
    local okLobby, lobby = pcall(function() return gui.Interface.Lobby end)
    if not okLobby or not lobby then return false end
    local okFrame, frame = pcall(function() return lobby.Styles end)
    if okFrame and frame and frame.Visible then
        return true
    end
    if type(firesignal) ~= "function" then return false end
    local okBtn, button = pcall(function() return lobby.Buttons.Styles end)
    if not okBtn or not button or not button:IsA("GuiButton") then return false end
    if not button.Visible or button.AbsoluteSize.X <= 0 then return false end
    if os.clock() - StyleAuto.lastClick < 2 then return false end
    StyleAuto.lastClick = os.clock()
    pcall(function() firesignal(button.Activated) end)
    pcall(function() firesignal(button.MouseButton1Click) end)
    task.wait(0.5)
    local okAfter, after = pcall(function() return lobby.Styles.Visible end)
    return okAfter and after == true
end

StyleAuto.spins = 0
StyleAuto.overlay = nil
StyleAuto.overlayLabel = nil

-- painel de status no canto: aparece com o giro ligado e mostra o estilo atual / "pegou"
function StyleAuto.ensureOverlay()
    if StyleAuto.overlay and StyleAuto.overlay.Parent then
        return StyleAuto.overlayLabel
    end
    local T = Library.Theme
    local gui = Instance.new("ScreenGui")
    gui.Name = "SageAutoStyleStatus"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 10000
    gui.Enabled = false
    local frame = Instance.new("Frame")
    frame.Name = "Status"
    frame.Size = UDim2.new(0, 240, 0, 28)
    frame.Position = UDim2.new(0, 10, 0, 8)
    frame.BackgroundColor3 = T.Shell
    frame.BorderSizePixel = 0
    frame.Parent = gui
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 8)
    corner.Parent = frame
    local edge = Instance.new("UIStroke")
    edge.Color = T.Line
    edge.Thickness = 1
    edge.Parent = frame
    local label = Instance.new("TextLabel")
    label.Name = "Text"
    label.Size = UDim2.new(1, -20, 1, 0)
    label.Position = UDim2.new(0, 10, 0, 0)
    label.BackgroundTransparency = 1
    label.TextColor3 = T.Text
    label.Font = Library.FontBody or Enum.Font.Gotham
    label.TextSize = 12
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.TextYAlignment = Enum.TextYAlignment.Center
    label.TextTruncate = Enum.TextTruncate.AtEnd
    label.Text = ""
    label.Parent = frame
    pcall(function()
        gui.Parent = LocalPlayer.PlayerGui
    end)
    track(gui)
    StyleAuto.overlay = gui
    StyleAuto.overlayLabel = label
    return label
end

function StyleAuto.setStatus(styleText, found)
    local label = StyleAuto.ensureOverlay()
    local T = Library.Theme
    local limitText = StyleAuto.limit > 0 and ("/" .. tostring(StyleAuto.limit)) or ""
    label.Text = "Giros: " .. tostring(StyleAuto.spins) .. limitText .. "  \u{2022}  Style: " .. tostring(styleText or "...") .. (found and " (pegou)" or "")
    label.TextColor3 = found and T.AccentHi or T.Text
    StyleAuto.overlay.Enabled = true
end

function StyleAuto.minimizeUi(state)
    pcall(function()
        if Library.Window and Library.Window.SetMinimized then
            Library.Window:SetMinimized(state)
        end
    end)
end

-- desligado pelo usuario: esconde o painel e devolve a janela
function StyleAuto.stopUi()
    if StyleAuto.overlay then
        StyleAuto.overlay.Enabled = false
    end
    StyleAuto.minimizeUi(false)
end

local function startAutoSpin()
    if StyleAuto.running then return end
    if not StyleAuto.hasAnyTarget() then
        autoSpin = false
        Library:Notify("Auto Style: adicione pelo menos um estilo alvo pelo dropdown.")
        Toggles.autostyle:SetValue(false, true)
        return
    end
    StyleAuto.running = true
    StyleAuto.spins = 0
    StyleAuto.minimizeUi(true)
    StyleAuto.setStatus("...", false)
    coroutine.wrap(function()
        local foundTarget = false
        local foundName = nil
        local notifiedMissing = false
        while autoSpin do
            task.wait(StyleAuto.readDelay)
            if not autoSpin then break end
            if not StyleAuto.lobbyExists() then
                if not StyleAuto.titleDone and StyleAuto.onTitleScreen()
                    and StyleAuto.titleTaps < 5 and os.clock() - StyleAuto.lastTap >= 3 then
                    StyleAuto.titleTaps = StyleAuto.titleTaps + 1
                    StyleAuto.lastTap = os.clock()
                    StyleAuto.setStatus("tocando na tela de titulo", false)
                    StyleAuto.tapTitle()
                else
                    StyleAuto.setStatus("fora do lobby", false)
                end
                task.wait(1)
            else
                StyleAuto.titleDone = true
                local panelOpen = StyleAuto.ensurePanel()
                local current = panelOpen and StyleAuto.readCurrent() or nil
                if current and StyleAuto.hasTarget(current) then
                    foundTarget = true
                    foundName = current
                    StyleAuto.setStatus(current, true)
                    break
                end
                StyleAuto.setStatus(current or (panelOpen and "..." or "aba Styles fechada"), false)
                if StyleAuto.limit > 0 and StyleAuto.spins >= StyleAuto.limit then
                    -- sem alvo no limite: salva estado (continua ligado) e faz rollback; o autoload religa
                    StyleAuto.cycle = true
                    StyleAuto.save()
                    StyleAuto.rollback()
                    break
                end
                local Roll = nil
                pcall(function()
                    Roll = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.StyleService.RF.Roll
                end)
                if Roll and panelOpen then
                    pcall(function()
                        Roll:InvokeServer(spinType == "Lucky")
                    end)
                    StyleAuto.spins = StyleAuto.spins + 1
                else
                    -- o remote pode ainda nao existir (carregado sob demanda pela UI de Styles): espera e tenta de novo
                    if not notifiedMissing then
                        notifiedMissing = true
                        Library:Notify("Auto Style: aguardando a aba Styles abrir (botao Styles nao achado ou remote Roll ausente).")
                    end
                    task.wait(0.5)
                end
            end
        end
        StyleAuto.running = false
        if foundTarget then
            autoSpin = false
            StyleAuto.cycle = false
            Toggles.autostyle:SetValue(false, true)
            StyleAuto.save()
            Library:Notify("Auto Style: alvo obtido: " .. tostring(foundName))
        end
    end)()
end

StyleAuto.start = startAutoSpin

-- Auto Ability Spin: mesma logica do Auto Style (alvos multiplos, limite com rollback, save/restore)
local AbilityAuto = {
    targetNames = {}, targetOrder = {}, restoring = true, loaded = nil, running = false,
    cycle = false, limit = 0, readDelay = 0.3, spins = 0,
    path = "SAGEBAIT/ability_auto.json", resumeOnJoin = false,
    overlay = nil, overlayLabel = nil, lastClick = 0,
    baseList = {
        "Shield Breaker", "Magnetic Pull", "Lead Feet", "Extra Touch", "Godly",
        "Redirection Jump", "Curve Spike", "Divine Strength", "Legendary",
        "Steel Block", "Zero Gravity Set", "Rare", "Boom Jump", "Moonball",
        "Common", "Super Sprint", "Team Spirit", "Rolling Thunder",
    },
}

function AbilityAuto.hasTarget(name)
    return AbilityAuto.targetNames[StyleAuto.normalize(name)] ~= nil
end

function AbilityAuto.hasAnyTarget()
    return #AbilityAuto.targetOrder > 0
end

function AbilityAuto.addTarget(name)
    local key = StyleAuto.normalize(name)
    if key == "" or AbilityAuto.targetNames[key] then return false end
    AbilityAuto.targetNames[key] = name
    table.insert(AbilityAuto.targetOrder, key)
    return true
end

function AbilityAuto.clearTargets()
    AbilityAuto.targetNames = {}
    AbilityAuto.targetOrder = {}
end

function AbilityAuto.targetList()
    local out = {}
    for i, key in ipairs(AbilityAuto.targetOrder) do
        out[i] = AbilityAuto.targetNames[key]
    end
    return out
end

function AbilityAuto.readCurrent()
    local okRoot, root = pcall(function()
        return LocalPlayer.PlayerGui.Interface.Lobby.Abilities
    end)
    if not okRoot or not root then return nil end
    -- procura TopPanel e DisplayName em qualquer nivel (evita depender do caminho exato)
    local top = root:FindFirstChild("TopPanel", true)
    local label = top and top:FindFirstChild("DisplayName", true)
    if label and label:IsA("TextLabel") and label.Text ~= "" then
        return label.Text
    end
    return nil
end

-- abre o painel Abilities se estiver fechado (cooldown de 2 s; so clica no lobby)
function AbilityAuto.ensurePanel()
    local okLobby, lobby = pcall(function()
        return LocalPlayer.PlayerGui.Interface.Lobby
    end)
    if not okLobby or not lobby then return false end
    local frame = lobby:FindFirstChild("Abilities")
    if frame and frame:IsA("GuiObject") and frame.Visible then return true end
    if type(firesignal) ~= "function" then return false end
    local okBtn, button = pcall(function()
        return lobby.Buttons.Abilities
    end)
    if not okBtn or not button or not button:IsA("GuiButton") then return false end
    if not button.Visible or button.AbsoluteSize.X <= 0 then return false end
    if os.clock() - AbilityAuto.lastClick < 2 then return false end
    AbilityAuto.lastClick = os.clock()
    pcall(function() firesignal(button.Activated) end)
    pcall(function() firesignal(button.MouseButton1Click) end)
    task.wait(0.5)
    return frame ~= nil and frame:IsA("GuiObject") and frame.Visible
end

-- imprime a arvore de um painel no console (para ajustar nomes quando algo nao for achado)
function AbilityAuto.dumpTree(obj, indent, depth)
    if depth > 5 then return end
    for _, child in ipairs(obj:GetChildren()) do
        local extra = ""
        if child:IsA("TextLabel") or child:IsA("TextButton") then
            extra = " text='" .. tostring(child.Text) .. "'"
        end
        print(indent .. child.Name .. " [" .. child.ClassName .. "]" .. extra)
        AbilityAuto.dumpTree(child, indent .. "  ", depth + 1)
    end
end

-- "Ler lista de habilidades": junta os nomes do painel Abilities com a lista base
function AbilityAuto.refreshList()
    local okLobby, lobby = pcall(function()
        return LocalPlayer.PlayerGui.Interface.Lobby
    end)
    if not okLobby or not lobby then
        Library:Notify("Ler habilidades: entre no lobby primeiro.")
        return
    end
    local root = lobby:FindFirstChild("Abilities")
    if not root then
        Library:Notify("Ler habilidades: painel Abilities nao encontrado (veja o console).")
        print("[abilities] filhos do Lobby:")
        AbilityAuto.dumpTree(lobby, "  ", 0)
        return
    end
    AbilityAuto.ensurePanel()
    local found, seen = {}, {}
    for _, obj in ipairs(root:GetDescendants()) do
        if obj:IsA("TextLabel") and obj.Name == "DisplayName" and obj.Text ~= ""
            and not obj:FindFirstAncestor("TopPanel") then
            local key = StyleAuto.normalize(obj.Text)
            if key ~= "" and not seen[key] then
                seen[key] = true
                table.insert(found, obj.Text)
            end
        end
    end
    if #found == 0 then
        Library:Notify("Ler habilidades: nenhum nome achado (veja o console).")
        print("[abilities] arvore de Lobby.Abilities:")
        AbilityAuto.dumpTree(root, "  ", 0)
        return
    end
    local merged, mseen = {}, {}
    local function push(name)
        local key = StyleAuto.normalize(name)
        if key ~= "" and not mseen[key] then
            mseen[key] = true
            table.insert(merged, name)
        end
    end
    for _, name in ipairs(AbilityAuto.baseList) do push(name) end
    for _, name in ipairs(found) do push(name) end
    Options.abilitylist:SetValues(merged)
    Library:Notify("Lista de habilidades: " .. #found .. " lidas do painel.")
end

function AbilityAuto.save()
    if AbilityAuto.restoring or type(writefile) ~= "function" then return end
    pcall(function()
        if type(isfolder) == "function" and type(makefolder) == "function" and not isfolder("SAGEBAIT") then
            makefolder("SAGEBAIT")
        end
        local HttpService = game:GetService("HttpService")
        local ok, encoded = pcall(HttpService.JSONEncode, HttpService, {
            enabled = autoAbilitySpin == true,
            resume = AbilityAuto.cycle == true,
            spintype = abilitySpinType,
            limit = AbilityAuto.limit,
            targets = AbilityAuto.targetList(),
        })
        if ok then
            writefile(AbilityAuto.path, encoded)
        end
    end)
end

function AbilityAuto.load()
    if type(readfile) ~= "function" or type(isfile) ~= "function" then return nil end
    local ok, data = pcall(function()
        if not isfile(AbilityAuto.path) then return nil end
        local HttpService = game:GetService("HttpService")
        return HttpService:JSONDecode(readfile(AbilityAuto.path))
    end)
    if ok and type(data) == "table" then
        return data
    end
    return nil
end

AbilityAuto.loaded = AbilityAuto.load()
if type(AbilityAuto.loaded) == "table" then
    if type(AbilityAuto.loaded.targets) == "table" then
        for _, name in ipairs(AbilityAuto.loaded.targets) do
            AbilityAuto.addTarget(name)
        end
    end
    AbilityAuto.limit = tonumber(AbilityAuto.loaded.limit) or 0
end

-- painel de status proprio (abaixo do painel do Auto Style)
function AbilityAuto.setStatus(text, found)
    if not AbilityAuto.overlay or not AbilityAuto.overlay.Parent then
        local T = Library.Theme
        local gui = Instance.new("ScreenGui")
        gui.Name = "SageAutoAbilityStatus"
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 10000
        gui.Enabled = false
        local frame = Instance.new("Frame")
        frame.Name = "Status"
        frame.Size = UDim2.new(0, 260, 0, 28)
        frame.Position = UDim2.new(0, 10, 0, 40)
        frame.BackgroundColor3 = T.Shell
        frame.BorderSizePixel = 0
        frame.Parent = gui
        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 8)
        corner.Parent = frame
        local edge = Instance.new("UIStroke")
        edge.Color = T.Line
        edge.Thickness = 1
        edge.Parent = frame
        local label = Instance.new("TextLabel")
        label.Name = "Text"
        label.Size = UDim2.new(1, -20, 1, 0)
        label.Position = UDim2.new(0, 10, 0, 0)
        label.BackgroundTransparency = 1
        label.TextColor3 = T.Text
        label.Font = Library.FontBody or Enum.Font.Gotham
        label.TextSize = 12
        label.TextXAlignment = Enum.TextXAlignment.Left
        label.TextYAlignment = Enum.TextYAlignment.Center
        label.TextTruncate = Enum.TextTruncate.AtEnd
        label.Text = ""
        label.Parent = frame
        pcall(function()
            gui.Parent = LocalPlayer.PlayerGui
        end)
        track(gui)
        AbilityAuto.overlay = gui
        AbilityAuto.overlayLabel = label
    end
    local T = Library.Theme
    local limitText = AbilityAuto.limit > 0 and ("/" .. tostring(AbilityAuto.limit)) or ""
    AbilityAuto.overlayLabel.Text = "Rolagens: " .. tostring(AbilityAuto.spins) .. limitText
        .. "  \u{2022}  Habilidade: " .. tostring(text or "...") .. (found and " (pegou)" or "")
    AbilityAuto.overlayLabel.TextColor3 = found and T.AccentHi or T.Text
    AbilityAuto.overlay.Enabled = true
end

function AbilityAuto.stopUi()
    if AbilityAuto.overlay then
        AbilityAuto.overlay.Enabled = false
    end
    StyleAuto.minimizeUi(false)
end

local function startAutoAbilitySpin()
    if AbilityAuto.running then return end
    if not AbilityAuto.hasAnyTarget() then
        autoAbilitySpin = false
        Library:Notify("Auto Ability: adicione pelo menos uma habilidade alvo.")
        Toggles.autoabilityspin:SetValue(false, true)
        return
    end
    AbilityAuto.running = true
    AbilityAuto.spins = 0
    StyleAuto.minimizeUi(true)
    AbilityAuto.setStatus("...", false)
    coroutine.wrap(function()
        local foundTarget = false
        local foundName = nil
        local notifiedMissing = false
        while autoAbilitySpin do
            task.wait(AbilityAuto.readDelay)
            if not autoAbilitySpin then break end
            if not StyleAuto.lobbyExists() then
                -- fora do lobby: so toca no titulo (uma vez por execucao, com limite); nunca gira
                if not StyleAuto.titleDone and StyleAuto.onTitleScreen()
                    and StyleAuto.titleTaps < 5 and os.clock() - StyleAuto.lastTap >= 3 then
                    StyleAuto.titleTaps = StyleAuto.titleTaps + 1
                    StyleAuto.lastTap = os.clock()
                    AbilityAuto.setStatus("tocando na tela de titulo", false)
                    StyleAuto.tapTitle()
                else
                    AbilityAuto.setStatus("fora do lobby", false)
                end
                task.wait(1)
            else
                StyleAuto.titleDone = true
                AbilityAuto.ensurePanel()
                local current = AbilityAuto.readCurrent()
                if current and AbilityAuto.hasTarget(current) then
                    foundTarget = true
                    foundName = current
                    AbilityAuto.setStatus(current, true)
                    break
                end
                AbilityAuto.setStatus(current or "...", false)
                if AbilityAuto.limit > 0 and AbilityAuto.spins >= AbilityAuto.limit then
                    -- sem alvo no limite: salva estado (continua ligado) e faz rollback; o autoload religa
                    AbilityAuto.cycle = true
                    AbilityAuto.save()
                    StyleAuto.rollback()
                    break
                end
                local Roll = nil
                pcall(function()
                    local AbilityService = ReplicatedStorage.Packages._Index["sleitnick_knit@1.7.0"].knit.Services.AbilityService
                    local RF = AbilityService:FindFirstChild("RF")
                    Roll = RF and RF:FindFirstChild("Roll")
                end)
                if Roll then
                    pcall(function()
                        Roll:InvokeServer(abilitySpinType == "Lucky")
                    end)
                    AbilityAuto.spins = AbilityAuto.spins + 1
                else
                    if not notifiedMissing then
                        notifiedMissing = true
                        Library:Notify("Auto Ability: remote Roll ausente (AbilityService.RF.Roll).")
                    end
                    task.wait(0.5)
                end
            end
        end
        AbilityAuto.running = false
        if foundTarget then
            autoAbilitySpin = false
            AbilityAuto.cycle = false
            Toggles.autoabilityspin:SetValue(false, true)
            AbilityAuto.save()
            Library:Notify("Auto Ability: habilidade obtida: " .. tostring(foundName))
        end
    end)()
end

AbilityAuto.start = startAutoAbilitySpin

function AbilityAuto.restore()
    pcall(function()
        local data = AbilityAuto.loaded
        if type(data) ~= "table" then return end
        if data.spintype == "Normal" or data.spintype == "Lucky" then
            abilitySpinType = data.spintype
            Options.abilityspintype:SetValue(data.spintype, true)
        end
        Options.abilitylimit:SetValue(tostring(AbilityAuto.limit), true)
        local enable = data.enabled == true and AbilityAuto.hasAnyTarget()
            and (data.resume == true or AbilityAuto.resumeOnJoin)
        autoAbilitySpin = enable
        Toggles.autoabilityspin:SetValue(enable, true)
        if enable then
            AbilityAuto.start()
        end
    end)
    AbilityAuto.cycle = false
    AbilityAuto.restoring = false
    AbilityAuto.save()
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

-- release no unload: restaura propriedades e desconecta o DescendantAdded (antes so o toggle chamava)
do
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local session = genv[SESSION_KEY]
    if type(session) == "table" then session.releaseAntiLag = disableAntiLag end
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
        Compat.hub.refresh()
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
        Hitbox.setEnabled(Value)
        if Value then
            updateHitboxes(Hitbox.scale)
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
        Hitbox.scale = Value
        if Hitbox.enabled then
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
        Hitbox.color = colors[Value] or Color3.fromRGB(0, 0, 255)
        Hitbox.transparency = transparencies[Value] or 0.3
        if Hitbox.enabled then
            updateHitboxes(Hitbox.scale)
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
        StyleAuto.rollback()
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
        Compat.hub.refresh()
    end,
})

UI.VisualProtectGroup:AddToggle("hidarianimation", {
    Text = "Hidari Animation",
    Tooltip = "PowerSpike + HidariSpikeVFX on spike",
    Default = false,
    Callback = function(Value)
        hidariAnimationEnabled = Value
        Compat.hub.refresh()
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
    Tooltip = "Gira ate pegar um dos alvos; com limite, faz rollback e o autoload religa o ciclo",
    Default = false,
    Callback = function(Value)
        if StyleAuto.restoring then return end
        autoSpin = Value
        StyleAuto.cycle = false
        StyleAuto.save()
        if Value then
            startAutoSpin()
        else
            StyleAuto.stopUi()
        end
    end,
})

UI.MiscStyleGroup:AddDropdown("spintype", {
    Values = {"Normal", "Lucky"},
    Default = "Normal",
    Text = "Spin Type",
    Callback = function(Value)
        spinType = Value
        StyleAuto.save()
    end,
})

UI.MiscStyleGroup:AddInput("spinlimit", {
    Default = "0",
    Numeric = true,
    Finished = true,
    Text = "Spins por ciclo (0 = sem limite)",
    Placeholder = "20",
    Callback = function(Value)
        local num = tonumber(Value)
        StyleAuto.limit = (num and num >= 0) and math.floor(num) or 0
        StyleAuto.save()
    end,
})

UI.MiscStyleGroup:AddDropdown("stylelist", {
    Values = StyleAuto.baseList,
    Text = "Style List (Select to add target)",
    Callback = function(Value)
        if type(Value) ~= "string" or Value == "" then return end
        if StyleAuto.addTarget(Value) then
            Library:Notify("Alvos: " .. table.concat(StyleAuto.targetList(), ", "))
        else
            Library:Notify("Ja esta na lista: " .. Value)
        end
        Options.stylelist:SetValue(nil, true)
        StyleAuto.save()
    end,
})

UI.MiscStyleGroup:AddButton({
    Text = "Ler lista de estilos",
    Func = function()
        task.spawn(StyleAuto.refreshList)
    end,
})

UI.MiscStyleGroup:AddButton({
    Text = "Limpar alvos",
    Func = function()
        StyleAuto.clearTargets()
        StyleAuto.save()
        Library:Notify("Lista de alvos limpa.")
    end,
})

UI.MiscAbilityGroup = Tabs.AutoAbility:AddLeftGroupbox("Auto Ability Spin", "zap")

UI.MiscAbilityGroup:AddToggle("autoabilityspin", {
    Text = "Auto Ability Spin",
    Tooltip = "Gira ate pegar uma das habilidades alvo; com limite, faz rollback e o autoload religa o ciclo",
    Default = false,
    Callback = function(Value)
        if AbilityAuto.restoring then return end
        autoAbilitySpin = Value
        AbilityAuto.cycle = false
        AbilityAuto.save()
        if Value then
            startAutoAbilitySpin()
        else
            AbilityAuto.stopUi()
        end
    end,
})

UI.MiscAbilityGroup:AddDropdown("abilityspintype", {
    Values = {"Normal", "Lucky"},
    Default = "Normal",
    Text = "Ability Spin Type",
    Callback = function(Value)
        abilitySpinType = Value
        AbilityAuto.save()
    end,
})

UI.MiscAbilityGroup:AddInput("abilitylimit", {
    Default = "0",
    Numeric = true,
    Finished = true,
    Text = "Rolagens por ciclo (0 = sem limite)",
    Placeholder = "20",
    Callback = function(Value)
        local num = tonumber(Value)
        AbilityAuto.limit = (num and num >= 0) and math.floor(num) or 0
        AbilityAuto.save()
    end,
})

UI.MiscAbilityGroup:AddDropdown("abilitylist", {
    Values = AbilityAuto.baseList,
    Text = "Ability List (Select to add target)",
    Callback = function(Value)
        if type(Value) ~= "string" or Value == "" then return end
        if AbilityAuto.addTarget(Value) then
            Library:Notify("Alvos: " .. table.concat(AbilityAuto.targetList(), ", "))
        else
            Library:Notify("Ja esta na lista: " .. Value)
        end
        Options.abilitylist:SetValue(nil, true)
        AbilityAuto.save()
    end,
})

UI.MiscAbilityGroup:AddInput("targetability", {
    Default = "",
    Finished = true,
    Text = "Target Ability (digite e confirme)",
    Placeholder = "Shield Breaker",
    Callback = function(Value)
        if AbilityAuto.addTarget(Value) then
            Library:Notify("Alvos: " .. table.concat(AbilityAuto.targetList(), ", "))
            AbilityAuto.save()
        end
    end,
})

UI.MiscAbilityGroup:AddButton({
    Text = "Ler lista de habilidades",
    Func = function()
        task.spawn(AbilityAuto.refreshList)
    end,
})

UI.MiscAbilityGroup:AddButton({
    Text = "Limpar alvos",
    Func = function()
        AbilityAuto.clearTargets()
        AbilityAuto.save()
        Library:Notify("Lista de habilidades alvo limpa.")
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
                return Compat.httpGet("https://beebom.com/haikyuu-legends-codes/")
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
    local genv = (type(getgenv) == "function" and getgenv()) or _G
    local session = genv[SESSION_KEY]
    if type(session) == "table" and type(session.unload) == "function" then
        session.unload()
    else
        Library:Unload()
    end
end)

Library.ToggleKeybind = Options.MenuKeybind

Library:SetConfigFolder("SAGEBAIT")
Library:BuildConfigSection(Tabs["UI Settings"])
StyleAuto.restoring = true
AbilityAuto.restoring = true
Library:LoadAutoloadConfig()
StyleAuto.restore()
AbilityAuto.restore()
-- lista de estilos: use o botao "Ler lista de estilos" no grupo Auto Style
