local Addon = _G.RecipeRegistry

-- Un solo stile di bottone per le finestre dell'addon.
--
-- Ce n'erano due: quelli scuri con il bordo oro, fatti a mano (Share, "+ List",
-- le schede), e quelli rossi del modello di Blizzard (UIPanelButtonTemplate:
-- Options, Roster Cleanup, tutta la lista della spesa). Messi uno accanto
-- all'altro sembravano due addon. Resta quello scuro, che e' lo stile delle
-- finestre: ogni bottone d'azione passa da qui.
--
-- Il pannello delle opzioni non passa da qui: sta dentro la finestra delle
-- impostazioni del gioco, dove i bottoni sono quelli di Blizzard.
local Style = {}
Addon.Style = Style

local WHITE = "Interface\\Buttons\\WHITE8x8"
local BG = { 0.13, 0.11, 0.08, 0.95 }
local BG_PRESSED = { 0.10, 0.09, 0.07, 1 }
local BORDER = { 1, 0.82, 0, 0.75 }
local TEXT = { 1.0, 0.92, 0.75 }
local HIGHLIGHT = { 1, 0.82, 0, 0.18 }
local DISABLED_ALPHA = 0.45

Style.BUTTON_BG = BG
Style.BUTTON_BORDER = BORDER
Style.BUTTON_TEXT = TEXT

-- I bordi da 1 unita' non si allineano ai pixel dello schermo. Con la scala
-- dell'interfaccia un'unita' non e' un pixel intero, e l'allineamento a volte
-- riduce a zero un lato intero, angoli compresi: visto in gioco il 23/12, il
-- bordo superiore di Order e Ask spariva. Senza allineamento il bordo c'e'
-- sempre, al piu' un filo meno netto. Blizzard fa lo stesso
-- (NineSliceUtil.DisableSharpening).
local BACKDROP_PIECES = {
    "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
    "TopEdge", "BottomEdge", "LeftEdge", "RightEdge", "Center",
}

function Style.CrispEdges(frame)
    for _, name in ipairs(BACKDROP_PIECES) do
        local piece = frame[name]
        if type(piece) == "table" and piece.SetSnapToPixelGrid then
            piece:SetTexelSnappingBias(0)
            piece:SetSnapToPixelGrid(false)
        end
    end
end

local function paint(frame, bg)
    if not frame.SetBackdropColor then return end
    frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
end

-- Un bottone con il testo al centro. SetText, Enable e Disable funzionano come
-- su un bottone di Blizzard; disabilitato si spegne invece di cambiare colore.
-- template: un secondo template, per un bottone protetto (UI/CraftButton.lua).
function Style.CreateButton(parent, text, width, height, template)
    local button = CreateFrame("Button", nil, parent, template and ("BackdropTemplate, " .. template) or "BackdropTemplate")
    button:SetSize(width or 80, height or 22)
    if button.SetBackdrop then
        button:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        paint(button, BG)
        button:SetBackdropBorderColor(BORDER[1], BORDER[2], BORDER[3], BORDER[4])
        Style.CrispEdges(button)
    end

    local label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", 4, 0)
    label:SetPoint("RIGHT", -4, 0)
    label:SetJustifyH("CENTER")
    if label.SetWordWrap then label:SetWordWrap(false) end
    label:SetTextColor(TEXT[1], TEXT[2], TEXT[3])
    button:SetFontString(label)
    button.label = label
    button:SetText(text or "")

    button:SetHighlightTexture(WHITE, "ADD")
    local highlight = button:GetHighlightTexture()
    if highlight and highlight.SetVertexColor then
        highlight:SetVertexColor(HIGHLIGHT[1], HIGHLIGHT[2], HIGHLIGHT[3], HIGHLIGHT[4])
    end

    button:SetScript("OnMouseDown", function(self)
        if self:IsEnabled() then paint(self, BG_PRESSED) end
    end)
    button:SetScript("OnMouseUp", function(self) paint(self, BG) end)
    button:SetScript("OnDisable", function(self) self:SetAlpha(DISABLED_ALPHA) end)
    button:SetScript("OnEnable", function(self) self:SetAlpha(1) end)
    return button
end

-- Un bottone che fa da scheda: quello scelto ha la scritta oro e resta acceso.
function Style.SetSelected(button, selected)
    button.selected = selected and true or false
    local color = selected and Style.GOLD or TEXT
    button.label:SetTextColor(color[1], color[2], color[3])
    if selected and button.LockHighlight then
        button:LockHighlight()
    elseif not selected and button.UnlockHighlight then
        button:UnlockHighlight()
    end
end

-- ---------------------------------------------------------------- finestre

-- Le finestre libere dell'addon (lista della spesa, ordini, cassetta) hanno la
-- stessa cornice: fondo scuro, barra del titolo, X, trascinabili, chiuse da Esc,
-- con la posizione salvata nel profilo. Le prime righe sono qui una volta sola.
Style.GOLD = { 1, 0.82, 0 }

-- La freccetta di chi apre un menu: Share, il sort, le intestazioni delle
-- colonne, la colonna By della lista. Una sola texture per tutti.
Style.MENU_ARROW_TEXTURE = "Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up"
Style.MUTED = { 0.62, 0.62, 0.62 }
Style.GOOD = { 0.45, 0.85, 0.45 }
Style.BAD = { 1, 0.42, 0.35 }
Style.COLOR_BG = { 0.05, 0.05, 0.05, 0.95 }
Style.COLOR_TITLE_BG = { 0.12, 0.12, 0.12, 1 }
Style.COLOR_PANEL = { 0.065, 0.065, 0.065, 0.96 }
Style.COLOR_BORDER = { 0.30, 0.30, 0.30, 0.85 }

function Style.ColorText(text, color)
    return string.format("|cff%02x%02x%02x%s|r",
        math.floor(color[1] * 255), math.floor(color[2] * 255), math.floor(color[3] * 255), tostring(text))
end

-- Il nome di un personaggio nel colore della sua classe, come nella finestra
-- principale. Senza classe nota (fuori dal roster di gilda) resta del colore
-- del testo intorno.
function Style.MemberName(memberKey)
    local d = Addon.Data
    local name = d and d.GetMemberKeyName and d:GetMemberKeyName(memberKey) or memberKey
    local meta = d and d.GetGuildMemberMeta and d:GetGuildMemberMeta(memberKey)
    local color = meta and meta.classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[meta.classFile]
    if not color then return tostring(name) end
    return Style.ColorText(name, { color.r, color.g, color.b })
end

function Style.Backdrop(frame, bg, border)
    if not frame.SetBackdrop then return end
    frame:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
    frame:SetBackdropBorderColor(border[1], border[2], border[3], border[4])
    Style.CrispEdges(frame)
end

function Style.Tooltip(widget, title, body)
    widget:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(title)
        if body then GameTooltip:AddLine(body, 0.85, 0.85, 0.85, true) end
        GameTooltip:Show()
    end)
    widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

function Style.CreateCheck(parent, label, onClick)
    local check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    check:SetSize(22, 22)
    check.text = check:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    check.text:SetPoint("LEFT", check, "RIGHT", 2, 0)
    check.text:SetText(label or "")
    check:SetScript("OnClick", onClick)
    return check
end

-- Le finestre libere stanno nello strato MEDIUM, con quelle del gioco, e due
-- aperte insieme si intrecciavano: i pezzi di una passavano sopra l'altra,
-- perche' i livelli dei loro figli si mescolano (visto in gioco il 23/12).
-- Portata davanti quando si apre o si clicca, una finestra sta tutta sopra le
-- altre. Va chiamata dopo il SetScript di OnShow, che sostituirebbe l'aggancio.
function Style.KeepOnTop(frame)
    if frame.SetToplevel then frame:SetToplevel(true) end
    frame:HookScript("OnShow", function(self)
        if self.Raise then self:Raise() end
    end)
end

-- spec: { name, width, height, title, subtitle, settings = fn -> tabella con
-- .frame (point, relativePoint, x, y), onShow, onHide, strata }
function Style.CreateWindow(spec)
    local f = CreateFrame("Frame", spec.name, UIParent, "BackdropTemplate")
    f:SetSize(spec.width, spec.height)
    f:SetFrameStrata(spec.strata or "MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    Style.Backdrop(f, Style.COLOR_BG, Style.COLOR_BORDER)
    f:Hide()

    local function position()
        local settings = spec.settings and spec.settings()
        if not settings then return nil end
        settings.frame = type(settings.frame) == "table" and settings.frame or {}
        return settings.frame
    end
    f:SetScript("OnDragStart", function() f:StartMoving() end)
    f:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        local saved = position()
        if not saved then return end
        local point, _, relativePoint, x, y = f:GetPoint(1)
        saved.point, saved.relativePoint = point or "CENTER", relativePoint or "CENTER"
        saved.x, saved.y = math.floor((x or 0) + 0.5), math.floor((y or 0) + 0.5)
    end)
    function f:RestorePosition()
        local saved = position() or {}
        self:ClearAllPoints()
        self:SetPoint(saved.point or "CENTER", UIParent, saved.relativePoint or "CENTER", saved.x or 0, saved.y or 0)
    end
    f:RestorePosition()
    if spec.onShow then f:SetScript("OnShow", spec.onShow) end
    if spec.onHide then f:SetScript("OnHide", spec.onHide) end
    Style.KeepOnTop(f)
    if spec.name and type(UISpecialFrames) == "table" then
        table.insert(UISpecialFrames, spec.name)
    end

    local titleBar = CreateFrame("Frame", nil, f, "BackdropTemplate")
    titleBar:SetPoint("TOPLEFT", 1, -1)
    titleBar:SetPoint("TOPRIGHT", -1, -1)
    titleBar:SetHeight(spec.subtitle and 40 or 28)
    Style.Backdrop(titleBar, Style.COLOR_TITLE_BG, Style.COLOR_BORDER)
    f.titleBar = titleBar

    local title = titleBar:CreateFontString(nil, "OVERLAY", spec.subtitle and "GameFontNormalLarge" or "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, spec.subtitle and -6 or -7)
    title:SetText(spec.title or "")
    title:SetTextColor(Style.GOLD[1], Style.GOLD[2], Style.GOLD[3])
    f.title = title
    if spec.subtitle then
        local subtitle = titleBar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -1)
        subtitle:SetText(spec.subtitle)
        f.subtitle = subtitle
    end

    local close = CreateFrame("Button", nil, titleBar, "UIPanelCloseButton")
    close:SetPoint("RIGHT", -2, 0)
    close:SetScript("OnClick", function() f:Hide() end)
    f.closeButton = close
    return f
end

-- ---------------------------------------------------------------- menu

-- Un clic fuori dal menu lo chiude, come le tendine del gioco: prima restava
-- aperto sopra quello che si cliccava dopo (visto in gioco il 26/12).
-- GLOBAL_MOUSE_DOWN arriva alla pressione, prima del clic: sull'ancora non fa
-- niente, perche' il clic dell'ancora richiude il menu da se', e chiuderlo
-- prima lo farebbe riaprire. anchorOf(frame) da' l'ancora del momento. Va
-- chiamata dopo i SetScript di OnShow e OnHide, che sostituirebbero gli agganci.
function Style.CloseOnClickOutside(frame, anchorOf)
    frame:HookScript("OnShow", function(self) pcall(self.RegisterEvent, self, "GLOBAL_MOUSE_DOWN") end)
    frame:HookScript("OnHide", function(self) pcall(self.UnregisterEvent, self, "GLOBAL_MOUSE_DOWN") end)
    frame:HookScript("OnEvent", function(self, event)
        if event ~= "GLOBAL_MOUSE_DOWN" or not self:IsShown() then return end
        if self:IsMouseOver() then return end
        local anchor = anchorOf and anchorOf(self)
        if anchor and anchor.IsMouseOver and anchor:IsMouseOver() then return end
        self:Hide()
    end)
end

-- Una voce di menu: il testo su fondo libero, acceso sotto il mouse, e una riga
-- sottile che la separa dalla voce dopo. Le voci erano bottoni con la cornice,
-- e un menu di dieci voci era dieci cornici gialle una sull'altra (l'utente,
-- 26/12): la cornice resta al menu, fra le voci basta una riga, come nelle
-- tendine della finestra principale. row.separator si nasconde sull'ultima.
local MENU_SEPARATOR = { 0.35, 0.30, 0.16, 0.8 }
local MENU_HIGHLIGHT = { 1, 0.82, 0, 0.14 }

-- La linea sottile fra le voci; da sola separa un gruppo di voci da quelle
-- sotto (il piede dell'elenco degli artigiani).
function Style.CreateMenuSeparator(parent)
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetColorTexture(MENU_SEPARATOR[1], MENU_SEPARATOR[2], MENU_SEPARATOR[3], MENU_SEPARATOR[4])
    return line
end

function Style.CreateMenuRow(parent, width, height)
    local row = CreateFrame("Button", nil, parent)
    row:SetSize(width or 160, height or 20)
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", 6, 0)
    label:SetPoint("RIGHT", -6, 0)
    label:SetJustifyH("LEFT")
    if label.SetWordWrap then label:SetWordWrap(false) end
    label:SetTextColor(TEXT[1], TEXT[2], TEXT[3])
    row:SetFontString(label)
    row.label = label
    row:SetHighlightTexture(WHITE, "ADD")
    local highlight = row:GetHighlightTexture()
    if highlight and highlight.SetVertexColor then
        highlight:SetVertexColor(MENU_HIGHLIGHT[1], MENU_HIGHLIGHT[2], MENU_HIGHLIGHT[3], MENU_HIGHLIGHT[4])
    end
    local separator = Style.CreateMenuSeparator(row)
    separator:SetPoint("BOTTOMLEFT", 2, 0)
    separator:SetPoint("BOTTOMRIGHT", -2, 0)
    row.separator = separator
    row:SetScript("OnDisable", function(self)
        self.label:SetTextColor(Style.MUTED[1], Style.MUTED[2], Style.MUTED[3])
    end)
    row:SetScript("OnEnable", function(self) self.label:SetTextColor(TEXT[1], TEXT[2], TEXT[3]) end)
    return row
end

-- Un menu a tendina semplice, uno per tutto l'addon: una colonna di voci sotto
-- l'ancora. items: { { text, func, disabled, tooltip } }. Si chiude con un clic
-- su una voce o fuori, su Esc, riaprendolo o quando sparisce l'ancora.
--
-- Sta sopra le finestre, come le tendine di Blizzard: allo strato DIALOG del
-- dialogo d'ordine i bottoni e le scritte sotto l'ancora gli passavano sopra.
function Style.ShowMenu(anchor, items, width)
    local menu = Style.menu
    if not menu then
        menu = CreateFrame("Frame", "RecipeRegistryStyleMenu", UIParent, "BackdropTemplate")
        menu:SetFrameStrata("FULLSCREEN_DIALOG")
        menu:SetClampedToScreen(true)
        menu:EnableMouse(true)
        Style.Backdrop(menu, Style.COLOR_TITLE_BG, { 1, 0.82, 0, 0.6 })
        menu.rows = {}
        Style.CloseOnClickOutside(menu, function(self) return self.anchor end)
        if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "RecipeRegistryStyleMenu") end
        Style.menu = menu
    end
    if menu:IsShown() and menu.anchor == anchor then
        menu:Hide()
        return
    end
    width = width or 180
    local rowHeight = 20
    for index, item in ipairs(items) do
        local row = menu.rows[index]
        if not row then
            row = Style.CreateMenuRow(menu, width - 8, rowHeight)
            menu.rows[index] = row
        end
        row:SetWidth(width - 8)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 4, -4 - (index - 1) * rowHeight)
        row:SetText(item.text or "")
        if index < #items then row.separator:Show() else row.separator:Hide() end
        if item.disabled then row:Disable() else row:Enable() end
        local func = item.func
        row:SetScript("OnClick", function()
            menu:Hide()
            if func then func() end
        end)
        if item.tooltip then
            Style.Tooltip(row, item.text or "", item.tooltip)
        else
            row:SetScript("OnEnter", nil)
            row:SetScript("OnLeave", nil)
        end
        row:Show()
    end
    for index = #items + 1, #menu.rows do menu.rows[index]:Hide() end
    menu:SetSize(width, #items * rowHeight + 8)
    menu:ClearAllPoints()
    menu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    menu.anchor = anchor
    if not anchor.rrMenuHooked and anchor.HookScript then
        anchor.rrMenuHooked = true
        anchor:HookScript("OnHide", function(self)
            if Style.menu and Style.menu.anchor == self then Style.menu:Hide() end
        end)
    end
    menu:Show()
end

function Style.HideMenu()
    if Style.menu then Style.menu:Hide() end
end
