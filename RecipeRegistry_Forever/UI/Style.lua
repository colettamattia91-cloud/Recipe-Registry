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

-- "in Orgrimmar", o nil se non e' in linea o il gioco non l'ha detto. Viene dal
-- roster di gilda, che il gioco rinfresca solo a chiederglielo: lo chiede
-- OrdersFrame.FreshenZones, qui si legge e basta.
function Style.MemberPlace(memberKey)
    local d = Addon.Data
    if not (d and d.IsMemberOnline and d.GetGuildMemberMeta and d:IsMemberOnline(memberKey)) then return nil end
    local meta = d:GetGuildMemberMeta(memberKey)
    local zone = meta and meta.zone
    if type(zone) ~= "string" or zone == "" then return nil end
    return "in " .. zone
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

-- La regola delle finestre dell'addon, una per tutte, e lo strato non si
-- sceglie (l'utente, 26/12: ogni finestra decideva da se', e Order details in
-- DIALOG restava sopra tutto anche cliccando altro).
--
-- Strato MEDIUM, quello di borse, asta (anche di TSM) e posta: allo stesso
-- strato va davanti la finestra cliccata, mentre in HIGH la Craft list stava
-- sempre sopra di loro (visto in gioco il 26/12). Menu e popup stanno sopra,
-- in DIALOG e oltre; le finestre no.
--
-- Toplevel e Raise all'apertura: due finestre aperte insieme si intrecciavano,
-- i pezzi di una sopra l'altra, perche' i livelli dei figli si mescolano
-- (visto in gioco il 23/12). Dentro lo schermo, ed Esc la chiude come le
-- finestre del gioco, se ha un nome. Va chiamata dopo il SetScript di OnShow,
-- che sostituirebbe l'aggancio.
function Style.SetupWindow(frame)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    if frame.SetToplevel then frame:SetToplevel(true) end
    frame:HookScript("OnShow", function(self)
        if self.Raise then self:Raise() end
    end)
    local name = frame.GetName and frame:GetName()
    if name and type(UISpecialFrames) == "table" then
        table.insert(UISpecialFrames, name)
    end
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

-- Aprire la casella della chat senza sporcarla.
--
-- ChatFrameUtil.OpenChat e SendTell, chiamate da un addon, scrivono
-- ACTIVE_CHAT_EDIT_BOX e LAST_ACTIVE_CHAT_EDIT_BOX a nome dell'addon. Da li'
-- in poi ogni Invio del giocatore le rilegge e gira a nome nostro, fino al
-- /reload. Di solito non si vede niente; ma se l'intestazione della casella
-- porta un nome segreto (la risposta a un sussurro arrivato in un dungeon),
-- UpdateHeader ne misura la larghezza, e a chi e' sporco il client lo vieta:
-- "attempt to perform arithmetic on a secret number value (execution tainted
-- by 'RecipeRegistry_Forever')", segnalato sulla 0.3.0 il 28/12.
--
-- Qui si mostra la casella e le si da' il focus, e basta. Il resto lo fanno i
-- suoi script (OnShow, OnEditFocusGained, OnTextChanged), che sono di Blizzard
-- e girano a nome di Blizzard anche quando a svegliarli siamo noi. Per lo
-- stesso motivo non si toccano i suoi attributi (chatType, tellTarget): un
-- sussurro si apre scrivendo "/w Nome " e lasciandolo leggere a lei.
local ChatBox = {}
Addon.ChatBox = ChatBox

-- La casella in cui il gioco scriverebbe adesso. ChooseBoxForSend legge e
-- basta, quindi chiamarla non sporca.
local function currentBox()
    local util = _G.ChatFrameUtil
    if type(util) == "table" and type(util.ChooseBoxForSend) == "function" then
        local ok, box = pcall(util.ChooseBoxForSend)
        if ok and box then return box end
    end
    local frame = _G.DEFAULT_CHAT_FRAME
    return frame and frame.editBox or nil
end

-- Apre la chat, con text gia' scritto se c'e'. Senza testo, quello che il
-- giocatore stava scrivendo resta dov'e'. false se la casella non si apre.
function ChatBox.Open(text)
    local box = currentBox()
    if not box or box.disableActivate then return false end
    box:Show()
    box:SetFocus()
    if text and text ~= "" then box:SetText(text) end
    return true
end

-- Apre un sussurro a name, vuoto.
function ChatBox.Whisper(name)
    if not name or name == "" then return false end
    return ChatBox.Open((_G.SLASH_WHISPER1 or "/w") .. " " .. tostring(name) .. " ")
end

-- ---------------------------------------------------------------- i link in chat

-- Un link nelle righe di chat dell'addon che apre la sua finestra. Prima c'era
-- scritto "/rr orders", da battere a mano (l'utente, 29/12); e un comando di un
-- addon battuto in chat puo' lasciare sulla casella la traccia spiegata sopra,
-- un clic no.
--
-- Il tipo "addon" e' del gioco: SetItemRef lo passa a EventRegistry e chi lo
-- riconosce risponde. Vale solo per chi legge la riga, non si manda ad altri.
-- Senza EventRegistry resta il comando scritto.
local ChatLink = {}
Addon.ChatLink = ChatLink

local LINK_OWNER = "RecipeRegistry"
local LINKS = {
    mine = { label = "Open craft list", typed = "/rr list" },
    others = { label = "Open orders", typed = "/rr orders" },
}

local function linkEvents()
    local events = _G.EventRegistry
    return type(events) == "table" and type(events.RegisterCallback) == "function" and events or nil
end

function ChatLink.Text(tab)
    local link = LINKS[tab]
    if not linkEvents() then return link.typed end
    return string.format("|cffffd100|Haddon:%s:%s|h[%s]|h|r", LINK_OWNER, tab, link.label)
end

-- Apre, e non chiude: chi clicca due volte la vuole vedere.
function ChatLink.OnClick(link)
    local owner, tab = tostring(link or ""):match("^addon:([^:]+):([^:]+)$")
    if owner ~= LINK_OWNER or not LINKS[tab] then return false end
    local window = Addon.ShoppingListFrame
    if window then window:Show(tab) end
    return true
end

if linkEvents() then
    linkEvents():RegisterCallback("SetItemRef", function(_, link) ChatLink.OnClick(link) end, ChatLink)
end
