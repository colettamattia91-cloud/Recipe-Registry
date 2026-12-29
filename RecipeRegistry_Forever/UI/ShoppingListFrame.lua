local Addon = _G.RecipeRegistry

-- La finestra "Craft list": quello che voglio craftare, da me o dalla gilda.
--
-- Due schede. "My list" ha una riga per ricetta con chi la fa: io, un
-- compagno (o un mio alt), o nessuno ancora; lo stato della riga dice cosa
-- manca. Sotto, i materiali che servono a me, da comprare all'asta. Le righe
-- dei compagni diventano ordini quando premo Send alla cassetta, uno per
-- artigiano, e restano qui come righe d'ordine finche' non si chiudono.
-- "For others" ha gli ordini che mi arrivano per posta (UI/OrdersFrame.lua).
--
-- Fino al 23/12 erano tre posti: la lista della spesa, il dialogo dell'ordine
-- e la finestra "Craft orders", e in prova confondevano.
--
-- Una finestra a se', non una scheda della finestra principale, per due motivi.
-- Si usa all'asta e alla cassetta, dove la finestra principale (1200x750)
-- copre quello che si sta facendo. E TSM sposta fuori dallo schermo le
-- finestre di Blizzard e mostra le sue: qualunque cosa agganciata a quelle
-- sparirebbe con loro. Una finestra libera si vede con qualunque asta e
-- cassetta, e non ha agganci da rivedere a ogni versione del client.
local ShoppingListFrame = Addon:NewModule("ShoppingListFrame", "AceEvent-3.0", "AceTimer-3.0")
Addon.ShoppingListFrame = ShoppingListFrame

-- Il piede, dal basso: la fila dei bottoni (10-32), la riga di stato (40-52),
-- il totale sotto i materiali.
local WIDTH, HEIGHT = 820, 600
local ROW_HEIGHT = 20
-- Il rientro dei materiali sotto l'intestazione di una ricetta, che ha + / - e icona.
local GROUP_INDENT = 30
local RECIPE_ROWS = 8
local MATERIAL_ROWS = 8
local SCROLLBAR_LANE = 22
local STATUS_SECONDS = 8
-- Le colonne delle righe, da destra: i controlli (quantita', Craft o le azioni
-- di un ordine), lo stato, l'artigiano; il nome prende il resto.
local CONTROLS_WIDTH = 196
local STATUS_WIDTH = 160
local CRAFTER_WIDTH = 130

local GOLD = { 1, 0.82, 0 }
local MUTED = { 0.62, 0.62, 0.62 }
local GOOD = { 0.45, 0.85, 0.45 }
-- Le righe di un materiale che manca in borsa ma che si prende senza comprarlo:
-- giallo se banca e alt bastano, arancione se ne coprono solo una parte. La
-- scala dei colori delle ricette di WoW, verde, giallo, arancione: piu' si e'
-- lontani dal verde, piu' c'e' da fare (l'utente, 26/12).
local FETCH = { 1, 1, 0 }
local PARTIAL = { 1, 0.5, 0.25 }
local COLOR_BG = { 0.05, 0.05, 0.05, 0.95 }
local COLOR_TITLE_BG = { 0.12, 0.12, 0.12, 1 }
local COLOR_PANEL = { 0.065, 0.065, 0.065, 0.96 }
local COLOR_BORDER = { 0.30, 0.30, 0.30, 0.85 }

local function colorText(text, color)
    return string.format("|cff%02x%02x%02x%s|r",
        math.floor(color[1] * 255), math.floor(color[2] * 255), math.floor(color[3] * 255), tostring(text))
end

-- La stessa scrittura dei soldi della finestra principale: le monete allineate
-- in colonna, una denominazione con tutte quelle piu' piccole.
local function formatMoney(copper)
    if type(copper) ~= "number" then return "" end
    copper = math.floor(copper + 0.5)
    local g, s, c = math.floor(copper / 10000), math.floor((copper % 10000) / 100), copper % 100
    local gold = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:0:-1|t"
    local silver = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:0:-1|t"
    local cop = "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:0:-1|t"
    if g > 0 then return string.format("%d %s %02d %s %02d %s", g, gold, s, silver, c, cop) end
    if s > 0 then return string.format("%d %s %02d %s", s, silver, c, cop) end
    return string.format("%d %s", c, cop)
end

local function createBackdrop(frame, bg, border)
    if not frame.SetBackdrop then return end
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
    frame:SetBackdropBorderColor(border[1], border[2], border[3], border[4])
end

-- Lo stile scuro dell'addon (UI/Style.lua), come ogni altro bottone.
local function createButton(parent, text, width, height)
    return Addon.Style.CreateButton(parent, text, width, height or 22)
end

local function setTooltip(widget, title, body)
    widget:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(title)
        if body then GameTooltip:AddLine(body, 0.85, 0.85, 0.85, true) end
        GameTooltip:Show()
    end)
    widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function list()
    return Addon.ShoppingList
end

-- Show/Hide ed Enable/Disable scritti per esteso, come nel resto dell'addon:
-- non tutti i client hanno SetShown e SetEnabled.
local function setShown(widget, shown)
    if shown then widget:Show() else widget:Hide() end
end

local function setEnabled(button, enabled)
    if enabled then button:Enable() else button:Disable() end
end

local function settings()
    return Addon.db and Addon.db.profile and Addon.db.profile.shopping or nil
end

-- ---------------------------------------------------------------- costruzione

local function createScrollArea(parent, rows)
    local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
    scroll:SetHeight(rows * ROW_HEIGHT)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(WIDTH - 24 - SCROLLBAR_LANE, rows * ROW_HEIGHT)
    scroll:SetScrollChild(content)
    scroll.content = content
    scroll.rows = {}
    return scroll
end

local function createRecipeRow(content, index)
    local row = CreateFrame("Button", nil, content)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW_HEIGHT)
    row.highlight = row:CreateTexture(nil, "HIGHLIGHT")
    row.highlight:SetAllPoints()
    row.highlight:SetColorTexture(1, 1, 1, 0.05)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", 4, 0)

    -- Una riga della lista: quantita' e, se la faccio io, Craft.
    row.remove = createButton(row, "x", 20, 18)
    row.remove:SetPoint("RIGHT", -2, 0)
    row.remove:SetScript("OnEnter", function(self) ShoppingListFrame:ShowRemoveTooltip(self, row) end)
    row.remove:SetScript("OnLeave", function() GameTooltip:Hide() end)

    row.plus = createButton(row, "+", 20, 18)
    row.plus:SetPoint("RIGHT", row.remove, "LEFT", -8, 0)

    row.qty = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
    row.qty:SetSize(40, 18)
    row.qty:SetPoint("RIGHT", row.plus, "LEFT", -4, 0)
    row.qty:SetAutoFocus(false)
    row.qty:SetNumeric(true)
    row.qty:SetMaxLetters(4)
    row.qty:SetJustifyH("CENTER")

    row.minus = createButton(row, "-", 20, 18)
    row.minus:SetPoint("RIGHT", row.qty, "LEFT", -8, 0)

    row.craft = Addon.CraftButton.Create(row, nil, 64, function(text, color)
        ShoppingListFrame:SetStatus(color and Addon.Style.ColorText(text, color) or text)
    end, { compact = true, height = 18 })
    row.craft:SetPoint("RIGHT", row.minus, "LEFT", -10, 0)

    -- Una riga di un compagno parte da qui, lei sola: con il Send in fondo
    -- partivano tutte le righe pronte, anche quella non ancora voluta. Lo stesso
    -- posto tiene Request, e dopo il si' Given (guildAction).
    row.send = createButton(row, "Send", 72, 18)
    row.send:SetPoint("RIGHT", row.minus, "LEFT", -10, 0)
    row.send:SetScript("OnClick", function() ShoppingListFrame:OnGuildAction(row) end)
    row.send:SetScript("OnEnter", function(self) ShoppingListFrame:ShowGuildActionTooltip(self, row) end)
    row.send:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- Una riga d'ordine: le sue azioni (Cancel, Received, Close).
    row.actions = {}
    for i = 1, 2 do row.actions[i] = createButton(row, "", 64, 18) end

    row.status = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.status:SetPoint("RIGHT", row, "RIGHT", -(CONTROLS_WIDTH + 8), 0)
    row.status:SetWidth(STATUS_WIDTH)
    row.status:SetJustifyH("LEFT")
    if row.status.SetWordWrap then row.status:SetWordWrap(false) end

    row.crafter = createButton(row, "", CRAFTER_WIDTH, 18)
    row.crafter:SetPoint("RIGHT", row, "RIGHT", -(CONTROLS_WIDTH + STATUS_WIDTH + 16), 0)
    row.crafter:SetScript("OnClick", function() ShoppingListFrame:ShowCrafterMenu(row) end)
    setTooltip(row.crafter, "Who crafts it",
        "You, a guildmate or nobody yet: click to search among everyone who knows the recipe. A guildmate's row "
        .. "is asked for with Request while they are online, or leaves when you click Send at a mailbox. Who provides each "
        .. "material: the By column of the materials by recipe. Deliver to..., at the bottom of the list of crafters, sets who gets the result.")
    row.crafterText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.crafterText:SetPoint("LEFT", row.crafter, "LEFT", 6, 0)
    row.crafterText:SetPoint("RIGHT", row.crafter, "RIGHT", -4, 0)
    row.crafterText:SetJustifyH("LEFT")
    if row.crafterText.SetWordWrap then row.crafterText:SetWordWrap(false) end

    row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.label:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.label:SetPoint("RIGHT", row.crafter, "LEFT", -8, 0)
    row.label:SetJustifyH("LEFT")
    if row.label.SetWordWrap then row.label:SetWordWrap(false) end

    row.minus:SetScript("OnClick", function()
        if row.entry then list():SetQuantity(row.entry, row.entry.qty - 1) end
    end)
    row.plus:SetScript("OnClick", function()
        if row.entry then list():SetQuantity(row.entry, row.entry.qty + 1) end
    end)
    row.remove:SetScript("OnClick", function() ShoppingListFrame:OnRemoveRow(row) end)
    row.qty:SetScript("OnEnterPressed", function(self)
        if row.entry then list():SetQuantity(row.entry, tonumber(self:GetText()) or 0) end
        self:ClearFocus()
    end)
    row.qty:SetScript("OnEscapePressed", function(self)
        if row.entry then self:SetText(tostring(row.entry.qty)) end
        self:ClearFocus()
    end)
    row.qty:SetScript("OnEditFocusLost", function(self)
        if row.entry then self:SetText(tostring(row.entry.qty)) end
    end)
    row:SetScript("OnEnter", function(self)
        if self.order then
            Addon.OrdersFrame:ShowOrderTooltip(self)
        else
            ShoppingListFrame:ShowRecipeTooltip(self)
        end
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- Un clic sulla riga scrive a chi la crafta, come sul suo nome nella scheda
    -- della ricetta.
    row:SetScript("OnMouseUp", function(self, button)
        if button ~= "LeftButton" then return end
        local crafter = self.order and self.order.crafter
            or self.state and self.state.kind == "guild" and self.entry and self.entry.crafter
        if crafter then Addon.OrdersFrame.WriteTo(crafter) end
    end)
    return row
end

-- Quale parte della riga si vede: "entry" (una riga della lista) o "order".
local function setRowKind(row, kind)
    local entry = kind == "entry"
    for _, widget in ipairs({ row.remove, row.plus, row.qty, row.minus, row.crafter }) do
        setShown(widget, entry)
    end
    setShown(row.crafterText, not entry)
    if not entry then row.craft:Hide(); row.send:Hide() end
    for _, button in ipairs(row.actions) do
        if entry then button:Hide() end
    end
end

-- Conta solo Bags; Bank e Alts dicono dove prenderne altri senza comprarli.
-- By c'e' solo nella tabella per ricetta, sulle ricette di un compagno: chi
-- mette il materiale, io o l'artigiano, e si cambia con un clic.
local MATERIAL_COLUMNS = {
    { key = "by", label = "By", width = 64 },
    { key = "need", label = "Need", width = 52 },
    { key = "have", label = "Bags", width = 52 },
    { key = "bank", label = "Bank", width = 52 },
    { key = "alts", label = "Alts", width = 52 },
    { key = "missing", label = "To get", width = 56 },
    { key = "cost", label = "Cost", width = 130 },
}

local function createMaterialRow(content, index)
    local row = CreateFrame("Button", nil, content)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW_HEIGHT)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.highlight = row:CreateTexture(nil, "HIGHLIGHT")
    row.highlight:SetAllPoints()
    row.highlight:SetColorTexture(1, 1, 1, 0.05)
    -- Tutta la riga colorata secondo dove sta il materiale (stockState): "ok"
    -- in fondo a destra non si vedeva a colpo d'occhio.
    row.okFill = row:CreateTexture(nil, "BACKGROUND")
    row.okFill:SetAllPoints()
    row.okFill:Hide()
    -- La riga che apre il gruppo di una ricetta, quando i materiali sono divisi
    -- per ricetta.
    row.headerFill = row:CreateTexture(nil, "BACKGROUND")
    row.headerFill:SetAllPoints()
    row.headerFill:SetColorTexture(1, 1, 1, 0.06)
    row.headerFill:Hide()

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", 4, 0)
    -- Il + / - dell'intestazione di una ricetta: i suoi materiali chiusi o aperti.
    row.toggle = row:CreateTexture(nil, "ARTWORK")
    row.toggle:SetSize(12, 12)
    row.toggle:SetPoint("LEFT", 4, 0)
    row.toggle:Hide()

    row.cells = {}
    local right = -4
    for i = #MATERIAL_COLUMNS, 1, -1 do
        local column = MATERIAL_COLUMNS[i]
        local cell = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cell:SetWidth(column.width)
        cell:SetPoint("RIGHT", right, 0)
        cell:SetJustifyH("RIGHT")
        row.cells[column.key] = cell
        right = right - column.width
    end
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetPoint("RIGHT", row.cells[MATERIAL_COLUMNS[1].key], "LEFT", -8, 0)
    row.name:SetJustifyH("LEFT")
    if row.name.SetWordWrap then row.name:SetWordWrap(false) end

    row.by = createButton(row, "", 58, 16)
    row.by:SetPoint("RIGHT", row.cells.by, "RIGHT", 0, 0)
    -- La freccetta dei bottoni con un menu: il reagente ha tre scelte, perche'
    -- l'artigiano lo sa anche fare (ShoppingListFrame:ShowSourceMenu).
    row.by.arrow = row.by:CreateTexture(nil, "ARTWORK")
    row.by.arrow:SetSize(10, 10)
    row.by.arrow:SetPoint("RIGHT", -3, 0)
    row.by.arrow:SetTexture(Addon.Style.MENU_ARROW_TEXTURE)
    if row.by.arrow.SetVertexColor then row.by.arrow:SetVertexColor(1, 0.82, 0, 1) end
    row.by.arrow:Hide()
    row.by:SetScript("OnClick", function()
        GameTooltip:Hide()
        ShoppingListFrame:OnSupplyClick(row)
    end)
    row.by:SetScript("OnEnter", function(self) ShoppingListFrame:ShowSupplyTooltip(self, row) end)
    row.by:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row.by:Hide()

    row:SetScript("OnClick", function(self, button) ShoppingListFrame:OnMaterialClick(self, button) end)
    row:SetScript("OnEnter", function(self) ShoppingListFrame:ShowMaterialTooltip(self) end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local function createCopyPopup(parent)
    local popup = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    popup:SetSize(WIDTH - 80, 92)
    popup:SetPoint("CENTER", parent, "CENTER", 0, 0)
    popup:SetFrameStrata("DIALOG")
    createBackdrop(popup, COLOR_TITLE_BG, { 1, 0.82, 0, 0.8 })
    popup:EnableMouse(true)
    popup:Hide()

    popup.text = popup:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    popup.text:SetPoint("TOPLEFT", 12, -10)
    popup.text:SetPoint("TOPRIGHT", -12, -10)
    popup.text:SetJustifyH("LEFT")
    popup.text:SetText("Press Ctrl+C to copy, then paste it into the search box of TSM's Shopping tab.")

    popup.edit = CreateFrame("EditBox", nil, popup, "InputBoxTemplate")
    popup.edit:SetPoint("TOPLEFT", 18, -32)
    popup.edit:SetPoint("TOPRIGHT", -14, -32)
    popup.edit:SetHeight(20)
    popup.edit:SetAutoFocus(false)
    popup.edit:SetScript("OnEscapePressed", function() popup:Hide() end)
    popup.edit:SetScript("OnEnterPressed", function() popup:Hide() end)
    -- Il testo non si modifica: ogni carattere scritto rimette la stringa.
    popup.edit:SetScript("OnTextChanged", function(self, userInput)
        if userInput and popup.value then
            self:SetText(popup.value)
            self:HighlightText()
        end
    end)

    local close = createButton(popup, "Close", 80)
    close:SetPoint("BOTTOMRIGHT", -10, 8)
    close:SetScript("OnClick", function() popup:Hide() end)

    function popup:Open(value)
        self.value = value
        self.edit:SetText(value)
        self:Show()
        self.edit:SetFocus()
        self.edit:HighlightText()
    end
    return popup
end

local function recipeIcon(info)
    return info and (info.createdItemIcon or info.recipeItemIcon or info.spellIcon) or "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- ---------------------------------------------------------------- liste salvate

-- Le liste che si rifanno spesso (l'utente, 27/12): una finestrella sopra My
-- list, perche' ogni lista ha tre azioni (Add, Update, Delete) e il menu a
-- tendina dell'addon non ha sottomenu. In cima il nome e Save; sotto, una riga
-- per lista con Add e Delete.
--
-- Niente Update: faceva quello che fa Save con lo stesso nome (l'utente,
-- 27/12). Un clic sul nome di una lista lo mette nella casella, e Save la
-- aggiorna; sopra un nome che c'e' gia' Save vuole un secondo clic, come
-- Delete e come Clear, perche' toglie quello che era salvato. I testi dicono
-- "Craft list", il nome della finestra: "My list" e' solo la sua scheda.
-- Righe alte e bottoni distanziati: a 22 e 4 erano attaccati (l'utente, 27/12).
--
-- Cosa c'e' dentro una lista si apre sotto la sua riga, col + o col clic
-- destro, come i materiali di una ricetta nella Craft list ("click destro e
-- si esplode la lista", l'utente, 27/12); prima stava solo nel tooltip. Aperte,
-- le liste possono non starci: l'elenco scorre.
local SAVED_ROW_HEIGHT = 28
local SAVED_DETAIL_HEIGHT = 18
local SAVED_DETAIL_INDENT = 30
local SAVED_CONTENT_WIDTH = 510
local SAVED_BUTTON_GAP = 8
local PLUS_TEXTURE = "Interface\\Buttons\\UI-PlusButton-Up"
local MINUS_TEXTURE = "Interface\\Buttons\\UI-MinusButton-Up"
local CONFIRM_SECONDS = 4
local SAVE_TEXT = "Save this list"
-- Quando e' stato armato un bottone a due clic: a parte, non sul bottone.
local armedAt = setmetatable({}, { __mode = "k" })

-- Due clic: il primo arma il bottone per qualche secondo e ne cambia la
-- scritta, il secondo vale.
local function armed(button, question)
    local now = GetTime and GetTime() or 0
    if armedAt[button] and now - armedAt[button] < CONFIRM_SECONDS then
        armedAt[button] = nil
        return true
    end
    armedAt[button] = now
    button:SetText(question or "Sure?")
    return false
end

local function disarm(button, text)
    armedAt[button] = nil
    button:SetText(text)
end

function ShoppingListFrame:CreateSavedListsPopup(parent)
    local maxLists = list().MAX_SAVED
    local popup = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    popup:SetSize(560, 104 + maxLists * SAVED_ROW_HEIGHT)
    popup:SetPoint("CENTER", parent, "CENTER", 0, 10)
    popup:SetFrameStrata("DIALOG")
    createBackdrop(popup, COLOR_TITLE_BG, { 1, 0.82, 0, 0.8 })
    popup:EnableMouse(true)
    popup:Hide()

    local title = popup:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -10)
    title:SetText("Saved lists")
    local hint = popup:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("LEFT", title, "RIGHT", 10, 0)
    hint:SetPoint("RIGHT", popup, "RIGHT", -12, 0)
    hint:SetJustifyH("LEFT")
    if hint.SetWordWrap then hint:SetWordWrap(false) end
    hint:SetText("Right-click a list to see what it holds, click its name to update it.")

    local close = createButton(popup, "Close", 64, 20)
    close:SetPoint("BOTTOMRIGHT", -10, 8)
    close:SetScript("OnClick", function() popup:Hide() end)

    local nameBox = CreateFrame("EditBox", nil, popup, "InputBoxTemplate")
    nameBox:SetPoint("TOPLEFT", 18, -34)
    nameBox:SetSize(240, 20)
    nameBox:SetAutoFocus(false)
    if nameBox.SetMaxLetters then nameBox:SetMaxLetters(list().SAVED_NAME_MAX) end
    nameBox:SetScript("OnEscapePressed", function() popup:Hide() end)
    nameBox:SetScript("OnEnterPressed", function() ShoppingListFrame:OnSaveList() end)
    popup.nameBox = nameBox

    local save = createButton(popup, SAVE_TEXT, 110, 20)
    save:SetPoint("LEFT", nameBox, "RIGHT", 8, 0)
    save:SetScript("OnClick", function() ShoppingListFrame:OnSaveList() end)
    setTooltip(save, "Save this list",
        "Saves the rows of your Craft list with this name. To update a saved list, click its name below and "
        .. "Save: it asks for a second click before replacing it.")
    popup.save = save
    -- Un nome cambiato non e' piu' quello a cui si diceva di si'.
    nameBox:SetScript("OnTextChanged", function(_, userInput)
        if userInput then disarm(save, SAVE_TEXT) end
    end)

    local panel = CreateFrame("Frame", nil, popup, "BackdropTemplate")
    panel:SetPoint("TOPLEFT", 10, -62)
    panel:SetPoint("BOTTOMRIGHT", -10, 34)
    createBackdrop(panel, COLOR_PANEL, COLOR_BORDER)

    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 4, -4)
    scroll:SetPoint("BOTTOMRIGHT", -26, 4)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(SAVED_CONTENT_WIDTH, maxLists * SAVED_ROW_HEIGHT)
    scroll:SetScrollChild(content)
    popup.scroll, popup.content = scroll, content
    popup.viewHeight = maxLists * SAVED_ROW_HEIGHT
    -- Le liste aperte, per nome; solo finche' la finestra e' in piedi.
    popup.expanded = {}
    popup.details = {}

    popup.empty = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    popup.empty:SetPoint("TOPLEFT", 10, -10)
    popup.empty:SetPoint("TOPRIGHT", -10, -10)
    popup.empty:SetJustifyH("LEFT")
    popup.empty:SetText("No saved list yet: put what you need in your Craft list, write a name above and Save.")

    popup.rows = {}
    for index = 1, maxLists do
        local row = CreateFrame("Button", nil, content)
        row:SetHeight(SAVED_ROW_HEIGHT)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetHighlightTexture("Interface\\Buttons\\WHITE8X8", "ADD")
        local highlight = row:GetHighlightTexture()
        if highlight and highlight.SetVertexColor then highlight:SetVertexColor(1, 1, 1, 0.06) end
        row:EnableMouse(true)
        -- Il + / -: un bottone suo, perche' il clic sul resto della riga sceglie il nome.
        row.toggle = CreateFrame("Button", nil, row)
        row.toggle:SetSize(18, 18)
        row.toggle:SetPoint("LEFT", 4, 0)
        row.toggle.icon = row.toggle:CreateTexture(nil, "ARTWORK")
        row.toggle.icon:SetSize(12, 12)
        row.toggle.icon:SetPoint("CENTER")
        row.toggle.icon:SetTexture(PLUS_TEXTURE)
        row.toggle:SetScript("OnClick", function() ShoppingListFrame:ToggleSavedList(row) end)
        setTooltip(row.toggle, "What it holds", "Shows or hides its recipes. A right-click on the row does the same.")
        row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.name:SetPoint("LEFT", row.toggle, "RIGHT", 4, 0)
        row.name:SetWidth(156)
        row.name:SetJustifyH("LEFT")
        if row.name.SetWordWrap then row.name:SetWordWrap(false) end
        row.delete = createButton(row, "Delete", 64, 20)
        row.delete:SetPoint("RIGHT", -6, 0)
        row.add = createButton(row, "Add", 64, 20)
        row.add:SetPoint("RIGHT", row.delete, "LEFT", -SAVED_BUTTON_GAP, 0)
        row.info = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        row.info:SetPoint("LEFT", row.name, "RIGHT", 6, 0)
        row.info:SetPoint("RIGHT", row.add, "LEFT", -12, 0)
        row.info:SetJustifyH("LEFT")
        if row.info.SetWordWrap then row.info:SetWordWrap(false) end
        row.separator = Addon.Style.CreateMenuSeparator(row)
        row.separator:SetPoint("BOTTOMLEFT", 2, 0)
        row.separator:SetPoint("BOTTOMRIGHT", -2, 0)
        row.add:SetScript("OnClick", function() ShoppingListFrame:OnAddSavedList(row.list) end)
        row.delete:SetScript("OnClick", function() ShoppingListFrame:OnDeleteSavedList(row) end)
        row:SetScript("OnClick", function(_, button)
            if button == "RightButton" then
                ShoppingListFrame:ToggleSavedList(row)
            else
                ShoppingListFrame:OnPickSavedList(row)
            end
        end)
        setTooltip(row.add, "Add", "Puts this list in your Craft list, replacing nothing. A recipe already there "
            .. "with the same crafter gets the quantity added. Nothing is sent.")
        setTooltip(row.delete, "Delete", "Removes the saved list. Your Craft list doesn't change. Click twice.")
        row:SetScript("OnEnter", function(self) ShoppingListFrame:ShowSavedListTooltip(self) end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:Hide()
        popup.rows[index] = row
    end
    return popup
end

-- Una riga di quello che c'e' in una lista aperta: icona, quante, chi la fa.
local function savedDetailLine(popup, index)
    local line = popup.details[index]
    if line then return line end
    line = CreateFrame("Frame", nil, popup.content)
    line:SetHeight(SAVED_DETAIL_HEIGHT)
    line.icon = line:CreateTexture(nil, "ARTWORK")
    line.icon:SetSize(14, 14)
    line.icon:SetPoint("LEFT", SAVED_DETAIL_INDENT, 0)
    line.who = line:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    line.who:SetPoint("RIGHT", -8, 0)
    line.who:SetWidth(CRAFTER_WIDTH)
    line.who:SetJustifyH("RIGHT")
    if line.who.SetWordWrap then line.who:SetWordWrap(false) end
    line.label = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    line.label:SetPoint("LEFT", line.icon, "RIGHT", 6, 0)
    line.label:SetPoint("RIGHT", line.who, "LEFT", -8, 0)
    line.label:SetJustifyH("LEFT")
    if line.label.SetWordWrap then line.label:SetWordWrap(false) end
    -- Chiude il gruppo: sotto l'ultima riga, non sotto il nome della lista.
    line.separator = Addon.Style.CreateMenuSeparator(line)
    line.separator:SetPoint("BOTTOMLEFT", 2, 0)
    line.separator:SetPoint("BOTTOMRIGHT", -2, 0)
    popup.details[index] = line
    return line
end

local function renderSavedDetail(line, entry, SL)
    local info = SL:ResolveRecipe(entry)
    line.icon:SetTexture(recipeIcon(info))
    line.label:SetText(string.format("%dx %s", entry.qty or 1,
        info and info.label or ("Recipe " .. tostring(entry.recipeKey))))
    local who = not entry.crafter and "Nobody yet" or (entry.crafter == SL:PlayerKey() and "You")
        or Addon.Style.MemberName(entry.crafter)
    line.who:SetText(who)
end

function ShoppingListFrame:ToggleSavedList(row)
    local popup = self.frame and self.frame.savedPopup
    if not (popup and row.list) then return end
    local key = row.list.name:lower()
    popup.expanded[key] = not popup.expanded[key] or nil
    GameTooltip:Hide()
    self:RefreshSavedLists()
end

function ShoppingListFrame:ToggleSavedLists()
    local popup = self.frame and self.frame.savedPopup
    if not popup then return end
    if popup:IsShown() then popup:Hide() return end
    self:RefreshSavedLists()
    popup:Show()
    popup.nameBox:SetFocus()
end

local function savedDate(at)
    at = tonumber(at) or 0
    if at <= 0 or not date then return "" end
    return "  -  saved " .. date("%d/%m", at)
end

function ShoppingListFrame:RefreshSavedLists()
    local popup = self.frame and self.frame.savedPopup
    if not popup then return end
    local SL = list()
    local saved = SL:GetSavedLists()
    local y, used, present = 0, 0, {}
    local function place(frame, height)
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", 0, -y)
        frame:SetPoint("TOPRIGHT", 0, -y)
        frame:Show()
        y = y + height
    end
    for index, row in ipairs(popup.rows) do
        local entry = saved[index]
        row.list = entry
        disarm(row.delete, "Delete")
        if entry then
            local key = entry.name:lower()
            present[key] = true
            local open = popup.expanded[key] == true and #entry.entries > 0
            row.toggle.icon:SetTexture(open and MINUS_TEXTURE or PLUS_TEXTURE)
            setShown(row.separator, not open)
            row.name:SetText(entry.name)
            row.info:SetText(string.format("%d recipe%s%s", #entry.entries, #entry.entries == 1 and "" or "s",
                savedDate(entry.savedAt)))
            place(row, SAVED_ROW_HEIGHT)
            if open then
                for position, item in ipairs(entry.entries) do
                    used = used + 1
                    local line = savedDetailLine(popup, used)
                    renderSavedDetail(line, item, SL)
                    setShown(line.separator, position == #entry.entries)
                    place(line, SAVED_DETAIL_HEIGHT)
                end
                y = y + 4
            end
        else
            row:Hide()
        end
    end
    for index = used + 1, #popup.details do popup.details[index]:Hide() end
    -- Una lista eliminata non resta aperta per quando se ne salva una col suo nome.
    for key in pairs(popup.expanded) do
        if not present[key] then popup.expanded[key] = nil end
    end
    popup.content:SetHeight(math.max(1, y))
    local bar = popup.scroll.ScrollBar
    if type(bar) == "table" and bar.Show then setShown(bar, y > popup.viewHeight) end
    if y <= popup.viewHeight then popup.scroll:SetVerticalScroll(0) end
    if #saved == 0 then popup.empty:Show() else popup.empty:Hide() end
    disarm(popup.save, SAVE_TEXT)
    local empty = #list():GetEntries() == 0
    if empty then popup.save:Disable() else popup.save:Enable() end
end

-- Cosa fanno i clic sulla riga; il contenuto si apre sotto (ToggleSavedList).
function ShoppingListFrame:ShowSavedListTooltip(row)
    local saved = row.list
    if not saved then return end
    local popup = self.frame and self.frame.savedPopup
    local open = popup and popup.expanded[saved.name:lower()] == true
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:AddLine(saved.name)
    GameTooltip:AddLine(open and "Right-click: hide what it holds." or "Right-click: show what it holds.",
        0.62, 0.62, 0.62)
    GameTooltip:AddLine("Click: its name goes above, and Save updates it with your Craft list.", 0.62, 0.62, 0.62,
        true)
    GameTooltip:Show()
end

local SAVE_PROBLEMS = {
    name = "Write a name for the list first.",
    empty = "Your Craft list is empty: there is nothing to save.",
    full = "You already have the most saved lists there can be: delete one, or update one.",
}

-- Un clic sul nome: nella casella, pronto per Save.
function ShoppingListFrame:OnPickSavedList(row)
    local popup = self.frame and self.frame.savedPopup
    if not (popup and row.list) then return end
    popup.nameBox:SetText(row.list.name)
    popup.nameBox:SetFocus()
    disarm(popup.save, SAVE_TEXT)
    self:SetStatus(string.format("Save now replaces \"%s\" with your Craft list.", row.list.name))
end

function ShoppingListFrame:OnSaveList()
    local popup = self.frame and self.frame.savedPopup
    if not popup then return end
    local SL = list()
    local name = popup.nameBox:GetText()
    local existing = SL:FindSavedList(name)
    if existing and #SL:GetEntries() > 0 and not armed(popup.save, "Replace?") then
        self:SetStatus(string.format("\"%s\" is already saved: click Replace? to save your Craft list over it.",
            existing.name))
        return
    end
    local saved, how = SL:SaveList(name)
    if not saved then
        self:SetStatus(SAVE_PROBLEMS[how] or "The list could not be saved.")
        return
    end
    popup.nameBox:SetText("")
    popup.nameBox:ClearFocus()
    self:SetStatus(string.format(how == "updated" and "Updated the list \"%s\"." or "Saved the list \"%s\".", saved.name))
    disarm(popup.save, SAVE_TEXT)
    self:RefreshSavedLists()
end

function ShoppingListFrame:OnAddSavedList(saved)
    if not saved then return end
    local result = list():AddSavedList(saved.name)
    if not result then return end
    local parts = {}
    if result.added > 0 then parts[#parts + 1] = string.format("%d new row(s)", result.added) end
    if result.merged > 0 then parts[#parts + 1] = string.format("%d already there, quantity added", result.merged) end
    local text = string.format("Added \"%s\": %s.", saved.name, table.concat(parts, ", "))
    if result.unassigned > 0 then
        text = text .. string.format(" %d crafter(s) no longer know the recipe: choose again.", result.unassigned)
    end
    self.frame.savedPopup:Hide()
    self:SetStatus(text)
end

function ShoppingListFrame:OnDeleteSavedList(row)
    if not row.list or not armed(row.delete) then return end
    local name = row.list.name
    list():DeleteSavedList(name)
    self:SetStatus(string.format("Deleted the list \"%s\".", name))
    self:RefreshSavedLists()
end

-- For others, sotto gli ordini: i materiali che metto io
-- (ShoppingList:GetCrafterMaterials), con le colonne di My list. Prima
-- l'artigiano lo scopriva solo da Deliver, a craft finiti (l'utente, 26/12).
local CRAFTER_ROWS = 6
local CRAFTER_PANEL_HEIGHT = CRAFTER_ROWS * ROW_HEIGHT + 24
local CRAFTER_LIST_BOTTOM = 60 + CRAFTER_PANEL_HEIGHT + 30

function ShoppingListFrame:BuildCrafterMaterials(parent)
    local f = self.frame
    local panel = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    panel:SetPoint("BOTTOMLEFT", 10, 60)
    panel:SetPoint("BOTTOMRIGHT", -10, 60)
    panel:SetHeight(CRAFTER_PANEL_HEIGHT)
    createBackdrop(panel, COLOR_PANEL, COLOR_BORDER)

    local title = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("BOTTOMLEFT", panel, "TOPLEFT", 4, 9)
    title:SetText("Materials you provide")
    -- Tutti insieme all'asta, come Search all di My list (l'utente, 27/12).
    local searchAll = createButton(parent, "Search all", 90, 18)
    searchAll:SetPoint("BOTTOMRIGHT", panel, "TOPRIGHT", 0, 4)
    searchAll:SetScript("OnClick", function() ShoppingListFrame:OnSearchCrafterMaterials() end)
    setTooltip(searchAll, "Search everything you still need",
        "With the auction house open, searches every material you provide that is still missing, with the quantity. "
        .. "Bound items, and items a vendor sells for less, are left out. With TSM's auction window it gives you "
        .. "the string to paste into its Shopping search.")
    f.crafterSearchButton = searchAll

    local summary = parent:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    summary:SetPoint("LEFT", title, "RIGHT", 10, 0)
    summary:SetPoint("RIGHT", searchAll, "LEFT", -6, 0)
    summary:SetJustifyH("LEFT")
    if summary.SetWordWrap then summary:SetWordWrap(false) end
    f.crafterSummary = summary

    local itemHeader = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    itemHeader:SetPoint("TOPLEFT", 8, -6)
    itemHeader:SetText("Item  (click: search at the auction house)")
    local right = -(SCROLLBAR_LANE + 6)
    for i = #MATERIAL_COLUMNS, 1, -1 do
        local column = MATERIAL_COLUMNS[i]
        local header = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        header:SetWidth(column.width)
        header:SetPoint("TOPRIGHT", right, -6)
        header:SetJustifyH("RIGHT")
        -- Niente By (li metto tutti io) e niente Alts (qui non si contano).
        header:SetText((column.key == "by" or column.key == "alts") and "" or column.label)
        right = right - column.width
    end

    local scroll = createScrollArea(panel, CRAFTER_ROWS)
    scroll:SetPoint("TOPLEFT", 2, -20)
    scroll:SetPoint("TOPRIGHT", -SCROLLBAR_LANE, -20)
    f.crafterScroll = scroll

    local empty = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    empty:SetPoint("TOPLEFT", 16, -34)
    empty:SetPoint("TOPRIGHT", -16, -34)
    empty:SetJustifyH("LEFT")
    f.crafterEmpty = empty
end

function ShoppingListFrame:CreateFrame()
    if self.frame then return self.frame end
    local f = CreateFrame("Frame", "RecipeRegistryShoppingListFrame", UIParent, "BackdropTemplate")
    self.frame = f
    self.tab = self.tab or "mine"
    f:SetSize(WIDTH, HEIGHT)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function()
        Addon.CraftButton.HideTwin()
        f:StartMoving()
    end)
    f:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        ShoppingListFrame:SavePosition()
    end)
    f:SetScript("OnShow", function() ShoppingListFrame:Refresh() end)
    f:SetScript("OnHide", function()
        if f.copyPopup then f.copyPopup:Hide() end
        if f.savedPopup then f.savedPopup:Hide() end
        ShoppingListFrame:HideCrafterPicker()
        ShoppingListFrame.openedByAuction = false
        ShoppingListFrame.openedByMailbox = false
    end)
    -- Strato, primo piano, Esc: la regola di tutte le finestre.
    Addon.Style.SetupWindow(f)
    createBackdrop(f, COLOR_BG, COLOR_BORDER)
    f:Hide()
    self:RestorePosition()

    local titleBar = CreateFrame("Frame", nil, f, "BackdropTemplate")
    titleBar:SetPoint("TOPLEFT", 1, -1)
    titleBar:SetPoint("TOPRIGHT", -1, -1)
    titleBar:SetHeight(40)
    createBackdrop(titleBar, COLOR_TITLE_BG, COLOR_BORDER)

    local title = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 12, -6)
    title:SetText("Craft list")
    title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    local subtitle = titleBar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -1)
    subtitle:SetText("Recipe Registry - what you want crafted, by you or by the guild")

    local close = CreateFrame("Button", nil, titleBar, "UIPanelCloseButton")
    close:SetPoint("RIGHT", -2, 0)
    close:SetScript("OnClick", function() f:Hide() end)

    f.tabs = {}
    f.tabs.history = createButton(titleBar, "History", 80, 22)
    f.tabs.history:SetPoint("RIGHT", close, "LEFT", -8, 0)
    f.tabs.others = createButton(titleBar, "For others", 120, 22)
    f.tabs.others:SetPoint("RIGHT", f.tabs.history, "LEFT", -6, 0)
    f.tabs.mine = createButton(titleBar, "My list", 100, 22)
    f.tabs.mine:SetPoint("RIGHT", f.tabs.others, "LEFT", -6, 0)
    for key, tab in pairs(f.tabs) do
        tab:SetScript("OnClick", function() ShoppingListFrame:SetTab(key) end)
    end
    setTooltip(f.tabs.mine, "My list", "What you want crafted: by you, or by a guildmate with an order.")
    setTooltip(f.tabs.others, "For others", "The orders guildmates sent you by mail.")
    setTooltip(f.tabs.history, "History", string.format(
        "The last %d orders that were closed or cancelled: the ones you asked for and the ones you crafted, "
        .. "with what was sent and what arrived. Read only.", Addon.OrderStore.MAX_CLOSED))

    -- My list
    local mine = CreateFrame("Frame", nil, f)
    mine:SetAllPoints()
    f.mine = mine

    local recipesHeader = mine:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    recipesHeader:SetPoint("TOPLEFT", 14, -54)
    recipesHeader:SetText("Crafts")

    local clear = createButton(mine, "Clear", 64)
    clear:SetPoint("TOPRIGHT", -12, -48)
    clear:SetScript("OnClick", function() ShoppingListFrame:OnClearClick() end)
    setTooltip(clear, "Clear the list",
        "Removes every row. Orders already sent, and what you already asked for, stay. Click twice to confirm.")
    f.clearButton = clear

    local importTSM = createButton(mine, "Import TSM queue", 124)
    importTSM:SetPoint("RIGHT", clear, "LEFT", -6, 0)
    importTSM:SetScript("OnClick", function() ShoppingListFrame:OnImportTSM() end)
    setTooltip(importTSM, "Import TSM's crafting queue",
        "Adds the recipes queued in TSM with their quantities. A recipe already in the list keeps the higher quantity.")
    f.importTSMButton = importTSM

    local importTracked = createButton(mine, "Import tracked", 110)
    importTracked:SetPoint("RIGHT", importTSM, "LEFT", -6, 0)
    importTracked:SetScript("OnClick", function() ShoppingListFrame:OnImportTracked() end)
    setTooltip(importTracked, "Import tracked recipes",
        "Adds the recipes you track in the profession window, once each.")
    f.importTrackedButton = importTracked

    local lists = createButton(mine, "Lists", 64)
    lists:SetPoint("RIGHT", importTracked, "LEFT", -6, 0)
    lists:SetScript("OnClick", function() ShoppingListFrame:ToggleSavedLists() end)
    setTooltip(lists, "Saved lists",
        "Save this list with a name, like the raid potions or the weekly restock, and add it again later in one "
        .. "click: recipes, quantities, crafters and choices. What is missing is counted again each time. Every "
        .. "character of the account sees them.")
    f.listsButton = lists

    local recipesPanel = CreateFrame("Frame", nil, mine, "BackdropTemplate")
    recipesPanel:SetPoint("TOPLEFT", 10, -74)
    recipesPanel:SetPoint("TOPRIGHT", -10, -74)
    recipesPanel:SetHeight(RECIPE_ROWS * ROW_HEIGHT + 24)
    createBackdrop(recipesPanel, COLOR_PANEL, COLOR_BORDER)

    local function header(text, rightOffset, width)
        local label = recipesPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        label:SetPoint("TOPLEFT", recipesPanel, "TOPRIGHT", -(SCROLLBAR_LANE + rightOffset + width), -6)
        label:SetWidth(width)
        label:SetJustifyH("LEFT")
        label:SetText(text)
        return label
    end
    local recipeHeader = recipesPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    recipeHeader:SetPoint("TOPLEFT", 8, -6)
    recipeHeader:SetText("Recipe")
    header("Crafter", CONTROLS_WIDTH + STATUS_WIDTH + 16, CRAFTER_WIDTH)
    header("Status", CONTROLS_WIDTH + 8, STATUS_WIDTH)
    local craftsHeader = recipesPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    craftsHeader:SetPoint("TOPRIGHT", -(SCROLLBAR_LANE + 36), -6)
    craftsHeader:SetText("Crafts")

    local recipeScroll = createScrollArea(recipesPanel, RECIPE_ROWS)
    recipeScroll:SetPoint("TOPLEFT", 2, -20)
    recipeScroll:SetPoint("TOPRIGHT", -SCROLLBAR_LANE, -20)
    -- Le righe scorrono: il gemello del bottone Craft non deve restare dov'era.
    recipeScroll:HookScript("OnVerticalScroll", function()
        Addon.CraftButton.HideTwin()
        ShoppingListFrame:HideCrafterPicker()
        if Addon.Tutorial then Addon.Tutorial:Check() end
    end)
    f.recipeScroll = recipeScroll

    local empty = recipesPanel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    empty:SetPoint("TOPLEFT", 16, -34)
    empty:SetPoint("TOPRIGHT", -16, -34)
    empty:SetJustifyH("LEFT")
    empty:SetText("The list is empty. In the recipe details of the Recipe Registry window, \"+ List\" next to "
        .. "your name adds a recipe for you to craft, and \"Order\" next to a guildmate adds it for them.")
    f.emptyText = empty

    -- Materiali
    local materialsHeader = mine:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    materialsHeader:SetPoint("TOPLEFT", recipesPanel, "BOTTOMLEFT", 4, -12)
    materialsHeader:SetText("Materials you need")

    local groupToggle = createButton(mine, "", 110, 18)
    groupToggle:SetPoint("RIGHT", mine, "RIGHT", -12, 0)
    groupToggle:SetPoint("TOP", materialsHeader, "TOP", 0, 2)
    groupToggle:SetScript("OnClick", function()
        local settings = ShoppingListFrame:Settings()
        if settings then settings.groupMaterials = not ShoppingListFrame:GroupsMaterials() end
        ShoppingListFrame:Refresh()
    end)
    setTooltip(groupToggle, "Materials by recipe or in total",
        "By recipe: each recipe in the list with its own materials, so you know what you are getting for what. "
        .. "Your bags, bank and alts go to the recipes in list order. In total: one line per item.")
    f.groupToggle = groupToggle

    local materialsSummary = mine:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    materialsSummary:SetPoint("LEFT", materialsHeader, "RIGHT", 10, 0)
    materialsSummary:SetPoint("RIGHT", groupToggle, "LEFT", -8, 0)
    materialsSummary:SetJustifyH("LEFT")
    f.materialsSummary = materialsSummary

    local materialsPanel = CreateFrame("Frame", nil, mine, "BackdropTemplate")
    materialsPanel:SetPoint("TOPLEFT", recipesPanel, "BOTTOMLEFT", 0, -32)
    materialsPanel:SetPoint("TOPRIGHT", recipesPanel, "BOTTOMRIGHT", 0, -32)
    materialsPanel:SetHeight(MATERIAL_ROWS * ROW_HEIGHT + 24)
    createBackdrop(materialsPanel, COLOR_PANEL, COLOR_BORDER)

    local itemHeader = materialsPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    itemHeader:SetPoint("TOPLEFT", 8, -6)
    itemHeader:SetText("Item  (click: search at the auction house)")
    f.columnHeaders = {}
    local right = -(SCROLLBAR_LANE + 6)
    for i = #MATERIAL_COLUMNS, 1, -1 do
        local column = MATERIAL_COLUMNS[i]
        local columnHeader = materialsPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        columnHeader:SetWidth(column.width)
        columnHeader:SetPoint("TOPRIGHT", right, -6)
        columnHeader:SetJustifyH("RIGHT")
        columnHeader:SetText(column.label)
        f.columnHeaders[column.key] = columnHeader
        right = right - column.width
    end

    local materialScroll = createScrollArea(materialsPanel, MATERIAL_ROWS)
    materialScroll:SetPoint("TOPLEFT", 2, -20)
    materialScroll:SetPoint("TOPRIGHT", -SCROLLBAR_LANE, -20)
    f.materialScroll = materialScroll

    -- Piede
    local total = mine:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    total:SetPoint("TOPLEFT", materialsPanel, "BOTTOMLEFT", 4, -10)
    total:SetPoint("TOPRIGHT", materialsPanel, "BOTTOMRIGHT", -4, -10)
    total:SetJustifyH("LEFT")
    f.totalText = total

    local status = mine:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("BOTTOMLEFT", 14, 40)
    status:SetPoint("BOTTOMRIGHT", -14, 40)
    status:SetJustifyH("LEFT")
    status:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    if status.SetWordWrap then status:SetWordWrap(false) end
    f.statusText = status

    f.send = Addon.OrdersFrame.CreateSendButton(mine)
    f.send:SetPoint("BOTTOMRIGHT", -12, 10)

    local searchAll = createButton(mine, "Search all", 100)
    searchAll:SetPoint("RIGHT", f.send, "LEFT", -6, 0)
    searchAll:SetScript("OnClick", function() ShoppingListFrame:OnSearchAll() end)
    setTooltip(searchAll, "Search everything still missing",
        "With the auction house open, Auctionator searches every missing material with the quantity you still need. "
        .. "Items a vendor sells for less, and bound items, are left out.")
    f.searchAllButton = searchAll

    local saveList = createButton(mine, "Auctionator list", 120)
    saveList:SetPoint("RIGHT", searchAll, "LEFT", -6, 0)
    saveList:SetScript("OnClick", function() ShoppingListFrame:OnSaveAuctionatorList() end)
    setTooltip(saveList, "Save as an Auctionator list",
        "Writes the missing materials, with quantities, to the Auctionator shopping list \"Recipe Registry\". "
        .. "Works away from the auction house too.")
    f.saveListButton = saveList

    local copyTSM = createButton(mine, "Copy for TSM", 110)
    copyTSM:SetPoint("RIGHT", saveList, "LEFT", -6, 0)
    copyTSM:SetScript("OnClick", function() ShoppingListFrame:OnCopyForTSM() end)
    setTooltip(copyTSM, "Search string for TSM",
        "A search with every missing material and its quantity, to paste into TSM's Shopping tab.")
    f.copyTSMButton = copyTSM

    -- Il Craft in fondo ("Craft next") non c'e' piu': ogni riga ha il suo, e due
    -- bottoni con la stessa scritta, "Open Tailoring", confondevano (l'utente,
    -- 26/12).

    -- For others
    local others = CreateFrame("Frame", nil, f)
    others:SetAllPoints()
    f.others = others
    Addon.OrdersFrame:BuildPanel(others, WIDTH, { listBottom = CRAFTER_LIST_BOTTOM })
    self:BuildCrafterMaterials(others)

    -- History
    local history = CreateFrame("Frame", nil, f)
    history:SetAllPoints()
    f.history = history
    Addon.OrderHistory:BuildPanel(history, WIDTH)

    f.copyPopup = createCopyPopup(f)
    f.savedPopup = self:CreateSavedListsPopup(f)
    self:SetTab(self.tab)
    return f
end

-- ---------------------------------------------------------------- posizione

function ShoppingListFrame:SavePosition()
    local s = settings()
    if not (s and self.frame) then return end
    local point, _, relativePoint, x, y = self.frame:GetPoint(1)
    s.frame = { point = point or "CENTER", relativePoint = relativePoint or "CENTER", x = x or 0, y = y or 0 }
end

function ShoppingListFrame:RestorePosition()
    local f = self.frame
    if not f then return end
    local s = settings()
    local p = s and s.frame or nil
    f:ClearAllPoints()
    if type(p) == "table" and p.point then
        f:SetPoint(p.point, UIParent, p.relativePoint or p.point, tonumber(p.x) or 0, tonumber(p.y) or 0)
    else
        f:SetPoint("CENTER")
    end
end

-- ---------------------------------------------------------------- apertura

-- tab: "mine", "others" o "history".
function ShoppingListFrame:SetTab(tab)
    if tab ~= "others" and tab ~= "history" then tab = "mine" end
    self.tab = tab
    local f = self.frame
    if not f then return end
    Addon.CraftButton.HideTwin()
    setShown(f.mine, tab == "mine")
    setShown(f.others, tab == "others")
    setShown(f.history, tab == "history")
    self:Refresh()
end

function ShoppingListFrame:Show(tab)
    local f = self:CreateFrame()
    self.openedByAuction = false
    self.openedByMailbox = false
    if tab then self:SetTab(tab) end
    f:Show()
    f:Raise()
    Addon.OrdersFrame.FreshenZones()
end

-- Lo stesso bottone apre e chiude; con un'altra scheda, passa a quella.
function ShoppingListFrame:Toggle(tab)
    local f = self:CreateFrame()
    if f:IsShown() and (tab == nil or tab == self.tab) then f:Hide() else self:Show(tab) end
end

-- Aperta dall'asta, si richiude con l'asta; aperta a mano, resta.
function ShoppingListFrame:ShowAtAuction()
    local f = self:CreateFrame()
    if f:IsShown() then return end
    self:SetTab("mine")
    f:Show()
    self.openedByAuction = true
end

function ShoppingListFrame:HideAfterAuction()
    if self.frame and self.frame:IsShown() and self.openedByAuction then
        self.frame:Hide()
    end
    self.openedByAuction = false
end

-- Aperta dalla cassetta, si richiude con lei; se era gia' aperta, resta com'e'
-- e cambia solo scheda.
function ShoppingListFrame:ShowForMailbox(tab)
    local f = self:CreateFrame()
    if f:IsShown() then
        if tab then self:SetTab(tab) end
        return
    end
    if tab then self:SetTab(tab) end
    f:Show()
    self.openedByMailbox = true
end

local function ordersSettings()
    local db = Addon.db
    return db and db.profile and db.profile.orders or {}
end

local function opensAtMailbox()
    return ordersSettings().openAtMailbox ~= false
end

function ShoppingListFrame:OnEnable()
    self:RegisterMessage(Addon.ShoppingList.CHANGED_MESSAGE, "OnListChanged")
    self:RegisterMessage(Addon.MailScan.SCANNED_MESSAGE, "OnScanned")
    self:RegisterMessage(Addon.MailScan.TAKEN_MESSAGE, "OnTaken")
    pcall(self.RegisterEvent, self, "MAIL_SHOW", "OnMailShow")
    pcall(self.RegisterEvent, self, "MAIL_CLOSED", "OnMailClosed")
    pcall(self.RegisterEvent, self, "GET_ITEM_INFO_RECEIVED", "OnListChanged")
    if Addon.Crafting then self:RegisterMessage(Addon.Crafting.CHANGED_MESSAGE, "OnCraftingChanged") end
end

-- Il mestiere aperto o chiuso, un Loom raggiunto: lo stato delle righe cambia.
function ShoppingListFrame:OnCraftingChanged(_, reason)
    if reason == "requirement" or reason == "trade-skill" then self:OnListChanged() end
end

-- Alla cassetta si apre se c'e' qualcosa da spedire: righe pronte o buste in
-- coda.
--
-- Su quale scheda: My list per gli ordini miei e le righe pronte, For others
-- quando in coda ci sono solo consegne e restituzioni. Gia' aperta su For
-- others con una consegna in coda ci resta: prima saltava su My list, e chi
-- consegnava non vedeva piu' cosa stava partendo (27/12).
local function mailboxTab(current, ready)
    local mine, others = ready, false
    local store = Addon.OrderStore
    for _, job in ipairs(store:PendingJobs()) do
        local order = store:GetOrder(job.orderKey)
        if order and order.side == Addon.OrderStates.IN then others = true else mine = true end
    end
    if others and (not mine or current == "others") then return "others" end
    return "mine"
end
ShoppingListFrame.MailboxTab = mailboxTab

function ShoppingListFrame:OnMailShow()
    -- Anche per le righe pronte: il loro Send e' sulla riga. E per quelle
    -- chieste con Ask e accettate, i cui materiali si possono spedire.
    local ready = list().ReadyOrderRows and #list():ReadyOrderRows() > 0
        or (Addon.OrderAsk ~= nil and #Addon.OrderAsk:Mailable() > 0)
    if opensAtMailbox() and (Addon.MailSend:HasWork() or ready) then
        local shown = self.frame and self.frame:IsShown()
        self:ShowForMailbox(mailboxTab(shown and self.tab or nil, ready))
    end
    -- La coda sa della cassetta nello stesso evento: Send si accende al giro dopo.
    self:OnListChanged()
end

function ShoppingListFrame:OnMailClosed()
    if self.openedByMailbox and self.frame then self.frame:Hide() end
    self.openedByMailbox = false
    self:OnListChanged()
end

-- Un ordine arrivato per me: la finestra si apre su For others, o lo dice.
function ShoppingListFrame:OnScanned(_, events)
    local incoming = 0
    for _, event in ipairs(events or {}) do
        if Addon.MailScan.IsIncoming(event) then incoming = incoming + 1 end
    end
    if incoming == 0 then return end
    local shown = self.frame and self.frame:IsShown()
    if not shown and opensAtMailbox() and Addon.MailSend:IsMailboxOpen() then
        self:ShowForMailbox("others")
    end
    local text = incoming == 1 and "A mail for an order you craft arrived: see For others."
        or string.format("%d mails for orders you craft arrived: see For others.", incoming)
    Addon.OrdersFrame:SetMessage(text, Addon.Style.GOLD)
    if self.tab == "mine" then self:SetStatus(text) end
end

function ShoppingListFrame:OnTaken(_, result)
    if result and (result.taken or 0) > 0 then
        Addon.OrdersFrame:SetMessage(string.format("Took %d item(s) from craft order mails.", result.taken), Addon.Style.GOOD)
    end
    self:OnListChanged()
end

-- I segnali arrivano a grappoli (un acquisto cambia le borse, i nomi arrivano
-- uno alla volta): una ricostruzione sola per giro.
function ShoppingListFrame:OnListChanged()
    if not (self.frame and self.frame:IsShown()) or self._refreshTimer then return end
    self._refreshTimer = self:ScheduleTimer(function()
        self._refreshTimer = nil
        self:Refresh()
    end, 0.1)
end

function ShoppingListFrame:SetStatus(text)
    local f = self.frame
    if not f then return end
    f.statusText:SetText(text or "")
    if self._statusTimer then self:CancelTimer(self._statusTimer, true) end
    self._statusTimer = text and self:ScheduleTimer(function()
        self._statusTimer = nil
        if self.frame then
            self.frame.statusText:SetText("")
            self:Refresh()
        end
    end, STATUS_SECONDS) or nil
end

-- ---------------------------------------------------------------- disegno

local function materialSort(a, b)
    local am, bm = (a.missing or 0) > 0, (b.missing or 0) > 0
    if am ~= bm then return am end
    local an = a.name and a.name:lower() or ""
    local bn = b.name and b.name:lower() or ""
    if an ~= bn then
        if an == "" then return false end
        if bn == "" then return true end
        return an < bn
    end
    return a.itemID < b.itemID
end

-- Il costo dei materiali di UN craft, ai prezzi della lista. Serve a dire
-- quando l'oggetto gia' fatto all'asta costa meno.
local function craftCost(info, unitCostById)
    local total = 0
    for _, reagent in ipairs(info.reagents or {}) do
        local price = unitCostById[reagent.itemID]
        if not price then return nil end
        total = total + price * (tonumber(reagent.count) or 1)
    end
    return total
end

local Style = Addon.Style

local function itemName(itemID)
    return list().ItemName(itemID) or ("item " .. tostring(itemID))
end

-- Il bottone dell'artigiano: "You", il nome nel colore della classe, o la
-- richiesta di sceglierlo. "You" ovunque, mai "me" (l'utente, 26/12).
local function crafterLabel(entry)
    local SL = list()
    local kind = SL:CrafterKind(entry)
    if kind == "me" then return "You" end
    if kind == "none" then return Style.ColorText("Choose...", Style.MUTED) end
    return Style.MemberName(entry.crafter)
end

-- Dove va il risultato di una riga di un compagno, se non a me per posta:
-- "to <alt>" o "in person"; nil per la posta a me.
local function deliveryText(entry)
    if entry.trade or list():NeedsTrade(entry) then return "in person" end
    if entry.recipient then return "to " .. Style.MemberName(entry.recipient) end
    return nil
end

-- Loom, Anvil e simili per una riga che faccio io: { names, unmet, live }, o
-- nil. Dal piano del suo Craft, cosi' la riga e il bottone dicono la stessa
-- cosa: prima la riga cercava il mestiere a modo suo, non lo trovava aperto e
-- diceva "Ready to craft" accanto al bottone spento (27/12).
local function rowRequirements(state, entry)
    local crafting = Addon.Crafting
    if state.kind ~= "me" or not crafting or type(crafting.Plan) ~= "function" then return nil end
    local ok, plan = pcall(crafting.Plan, crafting, entry)
    if not ok or type(plan) ~= "table" or plan.state == crafting.READY then return nil end
    if plan.state == crafting.REQUIRES and type(plan.requires) == "table" then
        return { names = plan.requires, unmet = plan.requires, live = true }
    end
    local target = plan.target
    if type(target) ~= "table" or type(crafting.KnownRequirements) ~= "function" then return nil end
    local found, names = pcall(crafting.KnownRequirements, crafting, target.spellID)
    if found and type(names) == "table" and #names > 0 then return { names = names, unmet = {}, live = false } end
    return nil
end

local function crafterOnline(entry)
    local d = Addon.Data
    return d ~= nil and d.IsMemberOnline ~= nil and d:IsMemberOnline(entry.crafter) or false
end

-- Lo stato di una riga della lista in poche parole; il tooltip dice il resto.
-- requires: rowRequirements. Senza il Loom il gioco non crafta e non lo dice.
local function rowStatus(state, requires)
    local kind, reason = state.kind, state.reason
    if kind == "none" then return "Choose a crafter", Style.MUTED end
    -- Chiesta con Ask: a che punto e' la risposta. Accettata, conta cosa manca.
    if state.phase == "asked" then
        if Addon.OrderAsk:IsSilent(state.order) then return "Asked in chat only", Style.MUTED end
        return state.order.heard and "Requested: no answer yet" or "Sending the request...", Style.GOLD
    elseif state.phase == "declined" then
        return "Declined: ask someone else", Style.BAD
    end
    if reason == "unknown-recipe" then return "No materials known", Style.MUTED end
    if reason == "not-orderable" then return "Can't be mailed: bound", Style.BAD end
    if reason == "checking" then return "Checking materials...", Style.MUTED end
    if reason == "missing" then
        local kinds, onlyID, onlyCount = 0, nil, 0
        for itemID, count in pairs(state.missing or {}) do
            kinds = kinds + 1
            onlyID, onlyCount = itemID, count
        end
        if state.phase == "accepted" then return string.format("Accepted: %d to get", kinds), Style.GOLD end
        if kinds == 1 then return string.format("Missing %d %s", onlyCount, itemName(onlyID)), Style.BAD end
        return string.format("Missing %d materials", kinds), Style.BAD
    end
    if kind == "me" and requires then
        if requires.live and #requires.unmet > 0 then
            return "Requires " .. table.concat(requires.unmet, ", "), Style.BAD
        elseif not requires.live then
            return "Ready: requires " .. table.concat(requires.names, ", "), Style.GOLD
        end
    end
    if kind == "me" and state.parts and #state.parts > 0 then
        return "Ready: " .. itemName(state.parts[1].itemID) .. " first", Style.GOOD
    end
    if kind == "me" then return "Ready to craft", Style.GOOD end
    if state.phase == "accepted" then return "Accepted: bring materials", Style.GOOD end
    if crafterOnline(state.entry) then return state.inPerson and "Ready: Request" or "Ready: Request, or mail it", Style.GOLD end
    return "Ready: Send at a mailbox", Style.GOLD
end

-- ---------------------------------------------------------------- il bottone di una riga di un compagno

-- Con l'artigiano online si chiede con Request, tutte le sue righe in una volta
-- (Orders/OrderAsk.lua; Ask e' il sussurro della scheda della ricetta), e
-- accettato diventa Given, o Send alla cassetta con i materiali in borsa. Alla
-- cassetta, con i materiali di un oggetto in borsa, resta Send: chi e' li' con
-- tutto pronto spedisce, senza aspettare un si'. Con l'artigiano offline un
-- sussurro non arriva, e c'e' solo Send.
--
-- asks: quante righe chiede ogni artigiano, contate una volta per disegno.
-- Restituisce { kind, text, enabled, title, body }.
local function guildAction(state, asks)
    local send, Ask, entry = Addon.MailSend, Addon.OrderAsk, state.entry
    local mailbox = send:IsMailboxOpen() and not send:IsRunning()
    local who = Style.MemberName(entry.crafter)
    if Ask then
        local order, plan = state.order, state.plan or {}
        if state.phase == "asked" and not Ask:IsSilent(order) then
            return { kind = "wait", text = "Requested", enabled = false }
        end
        if state.phase == "asked" or state.phase == "accepted" then
            local rows = #list():AskedRows(order.key)
            local all = rows > 1 and string.format(" It covers the %d rows you asked together.", rows) or ""
            if mailbox and Ask:CanMail(order) then
                return { kind = "send", text = "Send", enabled = true, title = "Mail the materials",
                    body = "Mails the materials to " .. who .. ", so you only meet for the result." .. all
                        .. " Mail can't be recalled." }
            end
            return { kind = "given", text = "Given", enabled = true, title = "You gave the materials",
                body = "Trade with " .. who .. ": the materials go in the window by themselves, and this is done for you. "
                    .. "Click it only if you gave them some other way: they leave your list." .. all
                    .. (order.noMail and "" or " At a mailbox, with everything in your bags, you can mail them instead.") }
        end
        local count = asks[entry.crafter] or 0
        local askable = not (plan.unresolved or plan.blocked or plan.bindUnknown)
        local mailNow = state.ready == true and mailbox and not state.inPerson
        if count > 0 and askable and not mailNow and crafterOnline(entry) then
            return { kind = "ask", text = count > 1 and string.format("Request (%d)", count) or "Request", enabled = true,
                title = count > 1 and string.format("Request all %d from %s at once", count, who)
                    or ("Request it from " .. who) }
        end
    end
    return { kind = "send", text = "Send", enabled = state.ready == true and mailbox, title = "Send this order",
        body = "At a mailbox, the request and your materials for this row leave now, to its crafter. Only this row: "
            .. "the rest of the list stays where it is. Mail can't be recalled." }
end

local ASK_PROBLEMS = {
    offline = "They just went offline: ask when they are back, or mail the materials.",
    nothing = "Nothing to ask: the materials of these rows are not known yet.",
}

function ShoppingListFrame:OnGuildAction(row)
    local entry, action = row.entry, row.guildAction
    if not (entry and action and action.enabled) then return end
    GameTooltip:Hide()
    local who = Style.MemberName(entry.crafter)
    if action.kind == "ask" then
        local created, reason = Addon.OrderAsk:Ask(entry.crafter)
        if not created then
            self:SetStatus(colorText(ASK_PROBLEMS[reason] or "The request could not be written.", Style.BAD))
            return
        end
        self:SetStatus(string.format("Request sent to %s. The rows stay here with their materials: you'll be told the answer.", who))
        if Addon.Tutorial then Addon.Tutorial:Did("request") end
    elseif action.kind == "given" then
        if Addon.OrderAsk:Given(entry.asked) then
            self:SetStatus(string.format("Materials given to %s: the order stays here until it's done.", who))
        end
    elseif action.kind == "send" then
        local ok, reason = Addon.MailSend:SendRow(entry)
        if not ok then
            self:SetStatus(colorText(Addon.MailSend.REASONS[reason] or tostring(reason), Style.BAD))
        elseif Addon.Tutorial then
            Addon.Tutorial:Did("send")
        end
    end
end

function ShoppingListFrame:ShowGuildActionTooltip(button, row)
    local entry, action = row.entry, row.guildAction
    if not (entry and action and action.title) then return end
    GameTooltip:SetOwner(button, "ANCHOR_TOP")
    GameTooltip:AddLine(action.title)
    if action.kind == "ask" then
        for _, ask in ipairs(list():AskRows(entry.crafter)) do
            local info = list():ResolveRecipe(ask.entry)
            GameTooltip:AddLine(string.format("%dx %s", ask.qty, info and info.label or tostring(ask.recipeKey)), 1, 1, 1)
        end
        GameTooltip:AddLine("One whisper for everything. With Recipe Registry they get the whole list and can accept or "
            .. "decline it. You don't need the materials yet.", 0.85, 0.85, 0.85, true)
    else
        GameTooltip:AddLine(action.body, 0.85, 0.85, 0.85, true)
    end
    GameTooltip:Show()
end

-- La x di una riga chiesta con Ask ritira la richiesta, e le righe restano:
-- toglierne una sola lascerebbe l'artigiano con un accordo che non c'e' piu'.
function ShoppingListFrame:OnRemoveRow(row)
    local entry = row.entry
    if not entry then return end
    GameTooltip:Hide()
    if not list():IsAsked(entry) then
        list():Remove(entry)
        return
    end
    local who = Style.MemberName(entry.crafter)
    local order = Addon.OrderStore:GetOrder(entry.asked)
    local gave = order ~= nil and next(order.given or {}) ~= nil
    if Addon.OrderStore:Cancel(entry.asked) then
        self:SetStatus(string.format(gave and "Took back your request to %s. Ask them for the materials you already gave."
            or "Took back your request to %s. The rows are still in your list.", who))
    end
end

function ShoppingListFrame:ShowRemoveTooltip(button, row)
    local entry = row.entry
    if not entry then return end
    GameTooltip:SetOwner(button, "ANCHOR_TOP")
    if list():IsAsked(entry) then
        GameTooltip:AddLine("Take back the request")
        GameTooltip:AddLine(string.format("Tells %s you don't need it any more. The rows you asked together stay in your "
            .. "list, free to change or remove.", Style.MemberName(entry.crafter)), 0.85, 0.85, 0.85, true)
    else
        GameTooltip:AddLine("Remove from the list")
    end
    GameTooltip:Show()
end

-- La colonna By: by = { entry, itemID, crafter, locked }, o nil dove non
-- c'e'. Un vincolato (locked) lo mette l'artigiano e non si cambia.
local function renderBy(row, by)
    row.byInfo = by or false
    row.cells.by:SetText("")
    if not by then
        row.by:Hide()
    elseif by.locked then
        row.by:Hide()
        row.cells.by:SetText(colorText("crafter", MUTED))
    else
        local text
        if by.self then
            text = by.converted and colorText("craft", GOLD) or "buy"
        else
            text = by.converted and colorText("crafts", GOLD) or by.crafter and colorText("crafter", GOLD) or "you"
        end
        row.by:SetText(text)
        setShown(row.by.arrow, by.choices == true)
        if row.by.label then row.by.label:SetPoint("RIGHT", by.choices and -12 or -4, 0) end
        row.by:Show()
    end
end

-- Il nome arriva fino alla prima colonna; sull'intestazione di una ricetta,
-- che ha vuote le colonne dei numeri, fino a To get.
local function anchorName(row, header)
    row.name:SetPoint("RIGHT", header and row.cells.missing or row.cells[MATERIAL_COLUMNS[1].key], "LEFT", -8, 0)
end

-- Una riga di materiale. share: i numeri da mostrare, quelli di tutta la lista
-- o la parte di una ricetta; material: l'oggetto, per nome, prezzo, tooltip e
-- ricerca (che cerca sempre quanto manca a tutta la lista). indent: sotto
-- l'intestazione di una ricetta. by: la colonna By (renderBy).
-- Dove sta quello che serve: "ok" in borsa, "fetch" in banca o sugli alt,
-- "partial" in parte li' e il resto da comprare, nil da comprare tutto.
local STOCK_COLORS = { ok = GOOD, fetch = FETCH, partial = PARTIAL }

local function stockState(share)
    local missing = share.missing or 0
    if missing == 0 then return "ok" end
    local buy = Addon.ShoppingPlanner.ToBuy(share)
    if buy == 0 then return "fetch" end
    if buy < missing then return "partial" end
    return nil
end

local function setStockFill(row, state)
    local color = state and STOCK_COLORS[state]
    if color then row.okFill:SetColorTexture(color[1], color[2], color[3], 0.14) end
    setShown(row.okFill, color ~= nil)
end

local function renderMaterialRow(row, material, share, indent, by)
    row.material, row.share, row.group, row.supplied = material, share, false, false
    setShown(row.headerFill, false)
    setShown(row.toggle, false)
    anchorName(row, false)
    renderBy(row, by)
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", indent and GROUP_INDENT or 4, 0)
    row.icon:SetTexture(material.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    local name = material.name or ("item:" .. material.itemID)
    local quality = material.quality and _G.ITEM_QUALITY_COLORS and _G.ITEM_QUALITY_COLORS[material.quality]
    if quality and quality.hex then name = quality.hex .. name .. "|r" end
    row.name:SetText(name)
    row.cells.need:SetText(tostring(share.need))
    row.cells.have:SetText(tostring(share.have or 0))
    row.cells.bank:SetText(share.bank and share.bank > 0 and tostring(share.bank) or "")
    row.cells.alts:SetText(share.alts and share.alts > 0 and tostring(share.alts) or "")
    local missing = share.missing or 0
    local buy = Addon.ShoppingPlanner.ToBuy(share)
    local state = stockState(share)
    if state == "ok" then
        row.cells.missing:SetText(colorText("ok", GOOD))
    elseif state then
        row.cells.missing:SetText(colorText(tostring(missing), STOCK_COLORS[state]))
    else
        row.cells.missing:SetText(tostring(missing))
    end
    setStockFill(row, state)
    -- Il costo e' di quello da comprare: quello in banca o sugli alt c'e' gia'.
    local cost
    if material.bound then
        cost = colorText("bound", MUTED)
    elseif buy == 0 then
        cost = ""
    elseif material.unitCost then
        cost = formatMoney(material.unitCost * buy)
        if material.vendor then cost = colorText("vendor ", MUTED) .. cost end
    else
        cost = colorText("no price", MUTED)
    end
    row.cells.cost:SetText(cost)
end

-- L'intestazione di una ricetta: + o -, icona, nome, quanti craft e per chi,
-- e a destra "ok" o quanto costa quello che le manca. Chiusa, dice anche lo
-- stato della riga (status: testo e colore, come nella tabella delle ricette).
local function renderGroupRow(row, group, cost, status)
    row.material, row.share, row.group, row.supplied = nil, nil, group, false
    setStockFill(row, nil)
    setShown(row.headerFill, true)
    local collapsed = group.entry.collapsed == true
    row.toggle:SetTexture(collapsed and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up")
    row.toggle:Show()
    local SL = list()
    local info = SL:ResolveRecipe(group.entry)
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", 20, 0)
    row.icon:SetTexture(recipeIcon(info))
    local label = string.format("%s x%d", info and info.label or ("Recipe " .. tostring(group.entry.recipeKey)),
        group.entry.qty or 1)
    local text = colorText(label, GOLD)
    if SL:CrafterKind(group.entry) ~= "me" and group.entry.crafter then
        text = text .. colorText("  made by ", MUTED) .. Style.MemberName(group.entry.crafter)
        -- Dove va il risultato, se non a me per posta: un clic lo cambia
        -- (ShowDeliveryMenu).
        local where = deliveryText(group.entry)
        if where then text = text .. colorText(", " .. where, MUTED) end
    end
    if collapsed and status then text = text .. "   " .. Style.ColorText(status.text, status.color) end
    row.name:SetText(text)
    for key, cell in pairs(row.cells) do
        if key ~= "missing" and key ~= "cost" then cell:SetText("") end
    end
    row.cells.missing:SetText(group.covered and colorText("ok", GOOD) or "")
    row.cells.cost:SetText((not group.covered and cost and cost > 0) and formatMoney(cost) or "")
    renderBy(row, nil)
    anchorName(row, true)
end

-- Un materiale che mette l'artigiano, in fondo alla sua ricetta: quanto ne
-- serve e chi lo mette. Non conta per me e non si cerca all'asta.
local function renderSuppliedRow(row, item)
    local info, share = item.supplied, item.share
    row.material, row.share, row.group, row.supplied = nil, nil, false, item
    setShown(row.headerFill, false)
    setShown(row.toggle, false)
    setStockFill(row, nil)
    anchorName(row, false)
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", GROUP_INDENT, 0)
    row.icon:SetTexture(info.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    row.name:SetText(colorText(info.name or ("item:" .. info.itemID), MUTED))
    for _, cell in pairs(row.cells) do cell:SetText("") end
    row.cells.need:SetText(colorText(tostring(share.need), MUTED))
    -- Un reagente che fa l'artigiano: i suoi craft, nella colonna del costo.
    if item.part then
        row.cells.cost:SetText(colorText(string.format(item.part.self and "craft x%d" or "crafted x%d", item.part.qty), MUTED))
    end
    renderBy(row, item.by)
end

function ShoppingListFrame:Settings()
    local profile = Addon.db and Addon.db.profile
    return profile and profile.shopping or nil
end

function ShoppingListFrame:GroupsMaterials()
    local settings = self:Settings()
    return not (settings and settings.groupMaterials == false)
end

-- Le righe della tabella dei materiali: i materiali di tutta la lista, o per
-- ricetta un'intestazione e sotto i suoi. Dentro un gruppo, prima quello che
-- manca, poi per nome, come nella tabella intera.
function ShoppingListFrame:MaterialDisplayRows(materials, grouped)
    local display = {}
    if not grouped then
        for _, material in ipairs(materials) do
            display[#display + 1] = { material = material, share = material }
        end
        return display
    end
    local byItem = {}
    for _, material in ipairs(materials) do byItem[material.itemID] = material end
    local SL = list()
    for _, group in ipairs(SL:GetMaterialGroups()) do
        local guild = SL:CrafterKind(group.entry) == "guild"
        local mine = SL:CrafterKind(group.entry) == "me"
        -- Tre scelte invece di due per un reagente della ricetta che
        -- l'artigiano sa fare; i materiali di base di un reagente che fa lui
        -- restano a due (un livello solo).
        local direct = {}
        if guild then
            local info = SL:ResolveRecipe(group.entry)
            for _, reagent in ipairs(info and info.reagents or {}) do
                local itemID = tonumber(reagent.itemID)
                if itemID then direct[itemID] = true end
            end
        end
        local function choices(itemID)
            return direct[itemID] == true and SL:ReagentRecipe(group.entry, itemID) ~= nil
        end
        -- Su una riga mia: un reagente che so fare ed escluso dalla
        -- scomposizione dice "buy", e un clic la riaccende.
        local function selfBy(itemID)
            if not (mine and group.entry.buy and group.entry.buy[itemID]) then return nil end
            if not SL:ReagentRecipe(group.entry, itemID) then return nil end
            return { entry = group.entry, itemID = itemID, self = true }
        end
        local rows, cost = {}, 0
        for _, share in ipairs(group.materials) do
            local material = byItem[share.itemID]
            if material then
                rows[#rows + 1] = { material = material, share = share,
                    missing = share.missing, name = material.name, itemID = share.itemID,
                    by = guild and { entry = group.entry, itemID = share.itemID, locked = material.bound,
                        choices = not material.bound and choices(share.itemID) } or selfBy(share.itemID) }
                local buy = Addon.ShoppingPlanner.ToBuy(share)
                if buy > 0 and material.unitCost and not material.bound then
                    cost = cost + material.unitCost * buy
                end
            end
        end
        table.sort(rows, materialSort)
        -- Quello che mette l'artigiano, in fondo al gruppo.
        local supplied = {}
        for _, share in ipairs(group.supplied or {}) do
            local info = SL:DescribeItem(share.itemID)
            supplied[#supplied + 1] = { supplied = info, share = share, entry = group.entry,
                name = info.name, itemID = share.itemID,
                by = { entry = group.entry, itemID = share.itemID, crafter = true, locked = info.bound,
                    choices = not info.bound and choices(share.itemID) } }
        end
        table.sort(supplied, materialSort)
        -- I reagenti che fa l'artigiano: in grigio come quelli che mette lui,
        -- fuori dai conti; i loro materiali di base sono fra quelli sopra.
        for _, part in ipairs(group.parts or {}) do
            local info = SL:DescribeItem(part.itemID)
            supplied[#supplied + 1] = { supplied = info, share = { need = part.need }, entry = group.entry,
                part = part, name = info.name, itemID = part.itemID,
                by = part.self and { entry = group.entry, itemID = part.itemID, converted = true, self = true }
                    or { entry = group.entry, itemID = part.itemID, converted = true, choices = true } }
        end
        display[#display + 1] = { group = group, cost = cost }
        if not group.entry.collapsed then
            for _, row in ipairs(rows) do display[#display + 1] = row end
            for _, row in ipairs(supplied) do display[#display + 1] = row end
        end
    end
    return display
end

function ShoppingListFrame:Refresh()
    local f = self.frame
    if not (f and f:IsShown()) then return end
    local open = Addon.OrdersFrame:OpenCount()
    f.tabs.others:SetText(open > 0 and string.format("For others (%d)", open) or "For others")
    Style.SetSelected(f.tabs.mine, self.tab == "mine")
    Style.SetSelected(f.tabs.others, self.tab == "others")
    Style.SetSelected(f.tabs.history, self.tab == "history")
    if Addon.Tutorial then Addon.Tutorial:Check() end
    if self.tab == "history" then
        Addon.OrderHistory:Refresh()
        return
    end
    if self.tab == "others" then
        Addon.OrdersFrame:Refresh()
        self:RefreshCrafterMaterials()
        return
    end
    local SL = list()
    local entries = SL:GetEntries()
    local materials, unresolved, altSource = SL:GetMaterials()
    table.sort(materials, materialSort)

    local unitCostById = {}
    for _, material in ipairs(materials) do unitCostById[material.itemID] = material.unitCost end

    -- Righe: la lista, poi gli ordini partiti ancora aperti.
    local scroll = f.recipeScroll
    local Market = Addon.Market
    local count = 0
    local statusByEntry = {}
    local asks = {}
    for _, entry in ipairs(entries) do
        if entry.crafter and asks[entry.crafter] == nil then asks[entry.crafter] = #SL:AskRows(entry.crafter) end
    end
    for _, state in ipairs(SL:RowStates()) do
        local entry = state.entry
        count = count + 1
        local row = scroll.rows[count] or createRecipeRow(scroll.content, count)
        scroll.rows[count] = row
        row.order = nil
        setRowKind(row, "entry")
        local info = SL:ResolveRecipe(entry)
        row.entry, row.info, row.state = entry, info, state
        row.icon:SetTexture(recipeIcon(info))
        local label = info and info.label or ("Unknown recipe " .. tostring(entry.recipeKey))
        if not info then label = colorText(label, MUTED) end
        local produced = info and tonumber(info.numCreated) or 1
        if info and produced > 1 then
            label = label .. colorText(string.format("  makes %d", produced * entry.qty), MUTED)
        end
        -- Il confronto con l'oggetto gia' fatto: solo quando conviene comprarlo.
        row.readyPrice, row.craftPrice = nil, nil
        if info and info.createdItemID and Market and Market.GetMarketPrice then
            local ok, unit = pcall(Market.GetMarketPrice, Market, info.createdItemID)
            local cost = craftCost(info, unitCostById)
            if ok and unit and cost then
                row.readyPrice, row.craftPrice = unit * produced, cost
                if unit * produced < cost then
                    label = label .. colorText("  cheaper ready-made", GOLD)
                end
            end
        end
        row.label:SetText(label)
        row.crafter:SetText(crafterLabel(entry))
        local requires = rowRequirements(state, entry)
        row.requires = requires or false
        local text, color = rowStatus(state, requires)
        row.status:SetText(Style.ColorText(text, color))
        statusByEntry[entry] = { text = text, color = color }
        if state.kind == "me" then
            row.craft.scope = entry
            row.craft:Show()
            Addon.CraftButton.Update(row.craft)
        else
            row.craft:Hide()
        end
        if state.kind == "guild" then
            local action = guildAction(state, asks)
            row.guildAction = action
            row.send:SetText(action.text)
            row.send:Show()
            setEnabled(row.send, action.enabled)
        else
            row.guildAction = nil
            row.send:Hide()
        end
        -- Chiesta, e' un accordo: quantita' e artigiano non si toccano piu'.
        local free = not SL:IsAsked(entry)
        for _, button in ipairs({ row.minus, row.plus }) do setEnabled(button, free) end
        setEnabled(row.qty, free)
        if not row.qty:HasFocus() then row.qty:SetText(tostring(entry.qty)) end
        row:Show()
    end
    -- Uno chiesto con Ask sta gia' nelle sue righe, finche' i materiali non partono.
    local departed = {}
    for _, order in ipairs(Addon.OrderStore:List("out", true)) do
        if not ((order.status == "asked" or order.status == "accepted") and #SL:AskedRows(order.key) > 0) then
            departed[#departed + 1] = order
        end
    end
    for _, order in ipairs(departed) do
        count = count + 1
        local row = scroll.rows[count] or createRecipeRow(scroll.content, count)
        scroll.rows[count] = row
        row.entry, row.info, row.state = nil, nil, nil
        row.order = order
        setRowKind(row, "order")
        local first = order.lines[1]
        local info = first and SL:ResolveRecipe({ recipeKey = first.recipeKey })
        row.icon:SetTexture(recipeIcon(info))
        row.label:SetText(Addon.OrdersFrame.LinesText(order))
        row.crafterText:SetText(Style.MemberName(order.crafter))
        row.status:SetText(Style.ColorText(Addon.OrdersFrame.StatusText(order), Addon.OrdersFrame.StatusColor(order)))
        Addon.OrdersFrame:LayoutActions(row, order, row.actions, -2)
        row:Show()
    end
    for index = count + 1, #scroll.rows do scroll.rows[index]:Hide() end
    scroll.content:SetHeight(math.max(1, count) * ROW_HEIGHT)
    setShown(f.emptyText, count == 0)
    -- Il selettore dell'artigiano resta solo se la sua riga e' ancora la sua.
    local picker = self.picker
    if picker and picker:IsShown() then
        local anchorRow = picker.anchor and picker.anchor:GetParent()
        if not (anchorRow and anchorRow:IsShown() and anchorRow.entry == picker.entry) then picker:Hide() end
    end

    -- Materiali
    local mscroll = f.materialScroll
    f.columnHeaders.alts:SetText(altSource and "Alts" or "")
    local grouped = self:GroupsMaterials()
    f.groupToggle:SetText(grouped and "Show totals" or "Group by recipe")
    local display = self:MaterialDisplayRows(materials, grouped)
    local anyBy = false
    for index, item in ipairs(display) do
        local row = mscroll.rows[index] or createMaterialRow(mscroll.content, index)
        mscroll.rows[index] = row
        if item.group then
            renderGroupRow(row, item.group, item.cost, statusByEntry[item.group.entry])
        elseif item.supplied then
            renderSuppliedRow(row, item)
        else
            renderMaterialRow(row, item.material, item.share, grouped, item.by)
        end
        if item.by then anyBy = true end
        row:Show()
    end
    f.columnHeaders.by:SetText(anyBy and "By" or "")
    for index = #display + 1, #mscroll.rows do mscroll.rows[index]:Hide() end
    mscroll.content:SetHeight(math.max(1, #display) * ROW_HEIGHT)

    -- Riepilogo
    local toGet, toFetch, toBuy = 0, 0, 0
    for _, material in ipairs(materials) do
        if (material.missing or 0) > 0 then toGet = toGet + 1 end
        local buy = Addon.ShoppingPlanner.ToBuy(material)
        if buy > 0 then toBuy = toBuy + 1 end
        if (material.missing or 0) > buy then toFetch = toFetch + 1 end
    end
    local summary = {}
    if #materials > 0 then
        summary[#summary + 1] = toGet > 0 and string.format("%d of %d still to get", toGet, #materials)
            or "everything is in hand"
    end
    if toFetch > 0 then
        summary[#summary + 1] = colorText(string.format("%d in your bank or on alts", toFetch), FETCH)
    end
    summary[#summary + 1] = "only your bags count"
    summary[#summary + 1] = altSource and ("alts from " .. altSource) or "alts not shown (needs Syndicator or TSM)"
    if #unresolved > 0 then
        summary[#summary + 1] = string.format("%d recipe(s) without known materials", #unresolved)
    end
    f.materialsSummary:SetText(table.concat(summary, "  -  "))

    local missingCost, unpriced = SL:GetMissingCost(materials)
    if toGet == 0 then
        f.totalText:SetText(#materials > 0 and colorText("Nothing left to buy.", GOOD) or "")
    elseif toBuy == 0 then
        f.totalText:SetText(colorText("Nothing to buy: the rest is in your bank or on alts.", FETCH))
    else
        local text = "Still to buy: " .. formatMoney(missingCost)
        if unpriced > 0 then
            text = text .. colorText(string.format("  (%d item(s) without a price)", unpriced), MUTED)
        end
        f.totalText:SetText(text)
    end

    -- Bottoni: quelli di un addon che non c'e' non si mostrano.
    setShown(f.saveListButton, SL:HasAuctionator())
    setShown(f.copyTSMButton, SL:HasTSM())
    setShown(f.importTSMButton, type(_G.TSM_API) == "table" and type(_G.TSM_API.CraftingQueueIterator) == "function")
    setEnabled(f.searchAllButton, toBuy > 0)
    setEnabled(f.saveListButton, toBuy > 0)
    setEnabled(f.copyTSMButton, toBuy > 0)
    setEnabled(f.clearButton, #entries > 0)
    self._materials = materials

    Addon.OrdersFrame.UpdateSendButton(f.send)
    -- Senza un esito da leggere, la riga in fondo dice cosa aspetta la cassetta.
    if not self._statusTimer then
        local send = Addon.MailSend
        local progress = send:GetProgress() or {}
        if send:IsMailboxOpen() or send:IsRunning() or progress.done or send:HasWork() then
            local text, color = Addon.OrdersFrame.MailStatus()
            f.statusText:SetText(color and Style.ColorText(text, color) or text)
        else
            f.statusText:SetText("")
        end
    end
end

-- I materiali che metto io negli ordini ricevuti: una riga per oggetto, verde
-- quando in borsa ce n'e' abbastanza.
function ShoppingListFrame:RefreshCrafterMaterials()
    local f = self.frame
    if not (f and f.crafterScroll) then return end
    local SL = list()
    local materials, unresolved = SL:GetCrafterMaterials()
    table.sort(materials, materialSort)
    self._crafterMaterials = materials
    local scroll = f.crafterScroll
    for index, material in ipairs(materials) do
        local row = scroll.rows[index] or createMaterialRow(scroll.content, index)
        scroll.rows[index] = row
        renderMaterialRow(row, material, material, false, nil)
        row:Show()
    end
    for index = #materials + 1, #scroll.rows do scroll.rows[index]:Hide() end
    scroll.content:SetHeight(math.max(1, #materials) * ROW_HEIGHT)

    local toGet = 0
    for _, material in ipairs(materials) do
        if (material.missing or 0) > 0 then toGet = toGet + 1 end
    end
    local summary = {}
    if #materials > 0 then
        summary[#summary + 1] = toGet > 0 and string.format("%d of %d still to get", toGet, #materials)
            or "everything is in hand"
        summary[#summary + 1] = "for the crafts still to do"
        summary[#summary + 1] = "only your bags count"
    end
    if #unresolved > 0 then
        summary[#summary + 1] = string.format("%d recipe(s) without known materials", #unresolved)
    end
    f.crafterSummary:SetText(table.concat(summary, "  -  "))
    if toGet > 0 then f.crafterSearchButton:Enable() else f.crafterSearchButton:Disable() end
    if #materials > 0 then
        f.crafterEmpty:Hide()
    else
        f.crafterEmpty:SetText(SL:HasWorkingOrders()
            and "Nothing: the guildmates send every material of the open orders."
            or "Nothing: no open orders to craft.")
        f.crafterEmpty:Show()
    end
end

-- ---------------------------------------------------------------- tooltip

function ShoppingListFrame:ShowRecipeTooltip(row)
    local info, entry = row.info, row.entry
    if not entry then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    if info and info.createdItemID then
        GameTooltip:SetHyperlink("item:" .. info.createdItemID)
    elseif info and info.spellID then
        GameTooltip:SetHyperlink("spell:" .. info.spellID)
    else
        GameTooltip:AddLine(info and info.label or tostring(entry.recipeKey))
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(string.format("In list: %d craft(s)", entry.qty), GOLD[1], GOLD[2], GOLD[3])
    local state = row.state
    if state then
        local who = state.kind == "me" and "You" or state.kind == "guild" and Style.MemberName(entry.crafter) or "Nobody yet"
        GameTooltip:AddDoubleLine("Crafter", who, 0.85, 0.85, 0.85, 1, 1, 1)
        if state.kind == "guild" then Addon.OrdersFrame.AddPartnerLine(entry.crafter) end
        local missing = {}
        for itemID, count in pairs(state.missing or {}) do
            missing[#missing + 1] = string.format("%d %s", count, itemName(itemID))
        end
        if #missing > 0 then
            table.sort(missing)
            GameTooltip:AddLine((state.kind == "guild" and "Not in your bags yet, to send: " or "Not in your bags yet: ")
                .. table.concat(missing, ", "), Style.BAD[1], Style.BAD[2], Style.BAD[3], true)
        end
        local requires = row.requires
        if type(requires) == "table" then
            local color = requires.live and #requires.unmet > 0 and Style.BAD or GOLD
            GameTooltip:AddLine("Requires " .. table.concat(requires.names, ", ")
                .. (requires.live and "" or ": craft it there, the button turns on when the game sees it."),
                color[1], color[2], color[3], true)
        end
        if state.kind == "guild" and state.plan then
            local supplies = {}
            for itemID in pairs(state.plan.supplies or {}) do supplies[#supplies + 1] = itemName(itemID) end
            if #supplies > 0 then
                table.sort(supplies)
                GameTooltip:AddLine("The crafter provides: " .. table.concat(supplies, ", "), 0.85, 0.85, 0.85, true)
            end
            if state.plan.mode == "trade" then
                GameTooltip:AddLine("Delivery: in person, with a trade", 0.85, 0.85, 0.85, true)
            elseif state.plan.recipient then
                GameTooltip:AddLine("Delivery: by mail to " .. state.plan.recipient, 0.85, 0.85, 0.85, true)
            end
            local note
            if state.phase == "asked" and Addon.OrderAsk:IsSilent(state.order) then
                note = "Their Recipe Registry didn't answer: they don't have it, or it's an older version. They got your "
                    .. "whisper, so agree in chat, then click Given once they have the materials."
            elseif state.phase == "asked" then
                note = "Requested: they can accept or decline. The x takes the request back."
            elseif state.phase == "accepted" then
                note = "They accepted. Trade with them and the materials go in by themselves; or Send them at a mailbox."
                if state.plan.given then
                    GameTooltip:AddLine("Already given: " .. Addon.TradeFill.ItemsText(state.plan.given), 0.45, 0.85, 0.45, true)
                end
            elseif state.phase == "declined" then
                note = "They declined. Choose someone else, or ask again."
            elseif state.inPerson then
                note = "It makes no item to mail: Request it while they are online, or Send the materials at a mailbox."
            else
                note = "Request it while they are online, or click Send at a mailbox: it leaves with your materials."
            end
            GameTooltip:AddLine(note, 0.6, 0.6, 0.6, true)
        elseif state.kind == "none" then
            GameTooltip:AddLine("Choose who crafts it with the button on the row. Until then it only counts for shopping.",
                0.6, 0.6, 0.6, true)
        end
    end
    if row.craftPrice then
        GameTooltip:AddDoubleLine("Materials per craft", formatMoney(row.craftPrice), 0.85, 0.85, 0.85, 1, 1, 1)
    end
    if row.readyPrice then
        GameTooltip:AddDoubleLine("Ready-made at the auction house", formatMoney(row.readyPrice), 0.85, 0.85, 0.85, 1, 1, 1)
    end
    GameTooltip:Show()
end

function ShoppingListFrame:ShowMaterialTooltip(row)
    if row.supplied then return self:ShowSuppliedTooltip(row) end
    if row.group then
        local entry = row.group.entry
        GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
        local guild = list():CrafterKind(entry) == "guild"
        if guild then
            GameTooltip:AddLine("Made by " .. Style.MemberName(entry.crafter), GOLD[1], GOLD[2], GOLD[3])
            local where = deliveryText(entry)
            GameTooltip:AddLine(where == "in person" and "You get the result in person, with a trade."
                or ("The result comes by mail " .. (where or "to you") .. "."), 0.85, 0.85, 0.85, true)
        end
        GameTooltip:AddLine(entry.collapsed and "Click: show its materials." or "Click: hide its materials.",
            0.6, 0.6, 0.6, true)
        if guild then GameTooltip:AddLine("Right-click: change where the result goes.", 0.6, 0.6, 0.6, true) end
        GameTooltip:Show()
        return
    end
    local material = row.material
    if not material then return end
    local share = row.share
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink(material.link or ("item:" .. material.itemID))
    GameTooltip:AddLine(" ")
    -- Nella tabella per ricetta la riga dice la parte di una ricetta: qui il
    -- totale, che e' anche quello che la ricerca all'asta chiede.
    if share and share ~= material then
        GameTooltip:AddLine("Whole list", GOLD[1], GOLD[2], GOLD[3])
        GameTooltip:AddDoubleLine("Needed", tostring(material.need), 0.85, 0.85, 0.85, 1, 1, 1)
        GameTooltip:AddDoubleLine("In your bags", tostring(material.have or 0), 0.85, 0.85, 0.85, 1, 1, 1)
        if material.bank and material.bank > 0 then
            GameTooltip:AddDoubleLine("In your bank", tostring(material.bank), 0.85, 0.85, 0.85, 1, 1, 1)
        end
        if material.alts and material.alts > 0 then
            GameTooltip:AddDoubleLine("On your alts", tostring(material.alts), 0.85, 0.85, 0.85, 1, 1, 1)
        end
        GameTooltip:AddDoubleLine("To get", tostring(material.missing or 0), 0.85, 0.85, 0.85, 1, 1, 1)
        GameTooltip:AddDoubleLine("To buy", tostring(Addon.ShoppingPlanner.ToBuy(material)), 0.85, 0.85, 0.85, 1, 1, 1)
        GameTooltip:AddLine(" ")
    end
    -- Dove prenderlo senza comprarlo: la riga gialla o arancione lo dice qui.
    if share and (share.missing or 0) > 0 then
        -- Nel totale bank e alts sono tutte le scorte, non solo la parte che serve.
        local missing = share.missing
        local fromBank = math.min(share.bank or 0, missing)
        local fromAlts = math.min(share.alts or 0, missing - fromBank)
        local where = {}
        if fromBank > 0 then where[#where + 1] = string.format("%d from your bank", fromBank) end
        if fromAlts > 0 then where[#where + 1] = string.format("%d from your alts", fromAlts) end
        if #where > 0 then
            local buy = Addon.ShoppingPlanner.ToBuy(share)
            local text = "Get " .. table.concat(where, " and ")
                .. (buy > 0 and string.format(", buy %d.", buy) or ": nothing to buy.")
            local color = buy > 0 and PARTIAL or FETCH
            GameTooltip:AddLine(text, color[1], color[2], color[3], true)
            GameTooltip:AddLine(" ")
        end
    end
    GameTooltip:AddLine("Needed for", GOLD[1], GOLD[2], GOLD[3])
    local SL = list()
    for _, use in ipairs(material.uses or {}) do
        local info = SL:ResolveRecipe(use.entry)
        local label = string.format("%s x%d", info and info.label or tostring(use.entry.recipeKey), use.entry.qty)
        -- Nella scheda For others la voce e' un ordine ricevuto: per chi.
        if use.entry.order then label = label .. " for " .. Style.MemberName(use.entry.order.requester) end
        -- Il materiale di un reagente che fa l'artigiano: quale.
        if use.via then label = label .. ", as " .. tostring(itemName(use.via)) end
        GameTooltip:AddDoubleLine(label, tostring(use.amount), 0.85, 0.85, 0.85, 1, 1, 1)
    end
    if material.vendor then
        GameTooltip:AddLine("A vendor sells it for less: left out of the auction searches.", 0.7, 0.7, 0.7, true)
    elseif material.bound then
        GameTooltip:AddLine("Bound: it cannot be bought or mailed.", 0.7, 0.7, 0.7, true)
    end
    GameTooltip:AddLine("Click: search at the auction house. Shift-click: link in chat.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end

function ShoppingListFrame:ShowSuppliedTooltip(row)
    local item = row.supplied
    local info = item.supplied
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink(info.link or ("item:" .. info.itemID))
    GameTooltip:AddLine(" ")
    if item.part then
        local base = {}
        for _, piece in ipairs(item.part.base or {}) do
            base[#base + 1] = string.format("%d %s", piece.amount, tostring(itemName(piece.itemID)))
        end
        GameTooltip:AddDoubleLine(Style.MemberName(item.entry.crafter) .. " crafts it", tostring(item.share.need),
            GOLD[1], GOLD[2], GOLD[3], 1, 1, 1)
        GameTooltip:AddLine(string.format("%d craft(s), from what you send: %s.", item.part.qty,
            table.concat(base, ", ")), 0.85, 0.85, 0.85, true)
        GameTooltip:AddLine("It is out of your materials and of the order mail: its materials are in, "
            .. "for the whole amount. The order asks for it first, and the crafter's Craft makes it first.",
            0.7, 0.7, 0.7, true)
        GameTooltip:AddLine("Shift-click: link in chat.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
        return
    end
    GameTooltip:AddDoubleLine(Style.MemberName(item.entry.crafter) .. " provides it", tostring(item.share.need),
        GOLD[1], GOLD[2], GOLD[3], 1, 1, 1)
    if info.bound then
        GameTooltip:AddLine("Bound: it cannot be mailed, so the crafter uses their own.", 0.7, 0.7, 0.7, true)
    else
        GameTooltip:AddLine("Out of your materials and of the order mail. \"crafter\" in the By column: "
            .. "click it to send it yourself.", 0.7, 0.7, 0.7, true)
    end
    GameTooltip:AddLine("Shift-click: link in chat.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end

-- Il bottone della colonna By.
function ShoppingListFrame:ShowSupplyTooltip(button, row)
    local by = row.byInfo
    if not (by and by.entry) then return end
    local crafter = Style.MemberName(by.entry.crafter)
    GameTooltip:SetOwner(button, "ANCHOR_TOP")
    if by.self then
        GameTooltip:AddLine(by.converted and "You craft it" or "You buy it")
        GameTooltip:AddLine(by.converted
            and "You know the recipe: what is missing from your bags is crafted first, and its materials are in the list."
            or "You know the recipe, but this row takes it as a material.", 0.85, 0.85, 0.85, true)
        GameTooltip:AddLine(by.converted and "Click: buy or bring it instead." or "Click: craft what is missing.",
            0.6, 0.6, 0.6, true)
        GameTooltip:Show()
        return
    end
    GameTooltip:AddLine("Who provides it")
    if by.choices then
        local now = by.converted and (crafter .. " crafts it from materials you send.")
            or by.crafter and (crafter .. " uses their own.") or "You send it with the order."
        GameTooltip:AddLine(now, 0.85, 0.85, 0.85, true)
        GameTooltip:AddLine("Click: choose. " .. crafter .. " can also craft it, if you send its materials.",
            0.6, 0.6, 0.6, true)
    elseif by.crafter then
        GameTooltip:AddLine(crafter .. " uses their own: it is out of your materials and of the order mail.",
            0.85, 0.85, 0.85, true)
        GameTooltip:AddLine("Click: you send it with the order.", 0.6, 0.6, 0.6, true)
    else
        GameTooltip:AddLine("You send it with the order: it counts in your materials.", 0.85, 0.85, 0.85, true)
        GameTooltip:AddLine("Click: " .. crafter .. " provides it.", 0.6, 0.6, 0.6, true)
    end
    GameTooltip:Show()
end

-- ---------------------------------------------------------------- azioni

local SEARCH_REASONS = {
    closed = "Open the auction house first.",
    ["tsm-ui"] = "TSM's auction window is open: use \"Copy for TSM\" and paste the string into its Shopping search.",
    nothing = "Nothing to search: what is missing is bound, or a vendor sells it for less.",
    ["no-auctionator"] = "Without Auctionator, click one material at a time to search for it.",
    failed = "The search could not start.",
}

local function skippedNote(skipped)
    if type(skipped) == "table" and #skipped > 0 then
        return string.format(" %d item name(s) not loaded yet: try again in a moment.", #skipped)
    end
    return ""
end

-- Dove va il risultato di una riga di un compagno: a me, a un mio alt, o di
-- persona con uno scambio. Si apre dal selettore dell'artigiano e
-- dall'intestazione della ricetta nei materiali per ricetta.
function ShoppingListFrame:ShowDeliveryMenu(anchor, entry)
    local SL = list()
    if not (anchor and entry) or SL:CrafterKind(entry) ~= "guild" then return end
    local forced = SL:NeedsTrade(entry)
    local trade = forced or entry.trade == true
    local function mark(text, current)
        return current and (colorText("> ", GOLD) .. text) or text
    end
    local function choose(recipient, inPerson, done)
        return function()
            if SL:SetDelivery(entry, recipient, inPerson) then self:SetStatus(done) end
        end
    end
    local crafter = Style.MemberName(entry.crafter)
    local items = {}
    if forced then
        items[1] = { text = mark("You, in person, with a trade", true), disabled = true,
            tooltip = "It makes no item to mail: " .. crafter .. " hands it over in a trade." }
    else
        local me = Addon.Data and Addon.Data.GetPlayerKey and Addon.Data:GetPlayerKey() or nil
        items[#items + 1] = { text = mark("You" .. (me and (" (" .. Style.MemberName(me) .. ")") or ""),
            not trade and entry.recipient == nil), func = choose(nil, false, "The result comes to you by mail."),
            tooltip = crafter .. " mails the result to you." }
        local alts = SL:DeliveryAlts(entry)
        for _, alt in ipairs(alts) do
            local name = Style.MemberName(alt)
            items[#items + 1] = { text = mark(name, not trade and entry.recipient == alt),
                func = choose(alt, false, "The result goes to " .. name .. " by mail."),
                tooltip = crafter .. " mails the result to " .. name .. "." }
        end
        if #alts == 0 then
            -- L'unico altro personaggio puo' essere proprio l'artigiano: a se'
            -- stesso non spedisce, e "show up here" sembrava un bug (27/12).
            local isCrafter = #SL:DeliveryAlts(nil) > 0
            items[#items + 1] = { text = isCrafter and ("No other character: " .. crafter .. " crafts it")
                    or "Your other characters show up here", disabled = true,
                tooltip = isCrafter and ("The crafter can't mail the result to itself. Your other characters show up "
                    .. "here once they log in with the addon, on this realm and faction.")
                    or "A character shows up once it has logged in with the addon, on this realm and faction." }
        end
        items[#items + 1] = { text = mark("You, in person, with a trade", trade),
            func = choose(nil, true, crafter .. " hands the result over in a trade."),
            tooltip = crafter .. " hands the result over in a trade instead of mailing it." }
    end
    Style.ShowMenu(anchor, items, 240)
end

local function isLinkClick()
    if type(IsModifiedClick) ~= "function" then return false end
    local ok, down = pcall(IsModifiedClick, "CHATLINK")
    return ok and down == true
end

-- Lo shift-clic su un oggetto, come sui bottoni di Blizzard:
-- HandleModifiedItemClick lo mette nella chat aperta o nella ricerca
-- dell'asta, e TSM vi si aggancia per la sua. Se nessuno lo prende, apre la
-- chat con il link dentro, cosi' per linkarlo in gilda non serve aprirla
-- prima. Non ChatEdit_InsertLink: su Forever e' un alias di
-- ChatFrameUtil.InsertLink che c'e' solo con loadDeprecationFallbacks acceso.
--
-- All'asta la chat non si apre da sola: Auctionator cerca con un
-- hooksecurefunc su InsertLink, che non cambia il risultato, e il clic che ha
-- gia' fatto la ricerca sembrava non preso da nessuno (l'utente, 27/12). Per
-- linkarlo all'asta si apre prima la chat, come sui bottoni di Blizzard.
local function auctionOpen()
    if list():IsAuctionHouseOpen() then return true end
    local frame = _G.AuctionHouseFrame
    return type(frame) == "table" and frame.IsShown ~= nil and frame:IsShown() == true
end

function ShoppingListFrame:LinkItem(link, itemID)
    if not link and itemID then link = list():DescribeItem(itemID).link end
    if not link then
        self:SetStatus("The item is not loaded yet: try again in a moment.")
        return false
    end
    if type(HandleModifiedItemClick) == "function" then
        local ok, done = pcall(HandleModifiedItemClick, link)
        if ok and done then return true end
    end
    if auctionOpen() then return false end
    return Addon.ChatBox.Open(link)
end

function ShoppingListFrame:OnMaterialClick(row, button)
    -- L'intestazione di una ricetta: un clic chiude o riapre i suoi
    -- materiali; il destro, su quella di un compagno, dove va il risultato.
    if row.group then
        local entry = row.group.entry
        GameTooltip:Hide()
        if button == "RightButton" then
            if list():CrafterKind(entry) == "guild" then self:ShowDeliveryMenu(row, entry) end
            return
        end
        list():ToggleCollapsed(entry)
        return
    end
    if button == "RightButton" then return end
    -- Quello che mette l'artigiano non si cerca: si puo' solo linkare.
    if row.supplied then
        local info = row.supplied.supplied
        if isLinkClick() then self:LinkItem(info.link, info.itemID) end
        return
    end
    local material = row.material
    if not material then return end
    if isLinkClick() then
        self:LinkItem(material.link, material.itemID)
        return
    end
    -- Una riga sola, anche se non manca niente: cercarla e' chiederne il prezzo.
    local single = { {
        itemID = material.itemID, missing = math.max(1, Addon.ShoppingPlanner.ToBuy(material)),
        bound = material.bound, vendor = false,
    } }
    local ok, reason = list():SearchAtAuction(single, function(done, why, skipped)
        if not done then self:SetStatus((SEARCH_REASONS[why] or SEARCH_REASONS.failed) .. skippedNote(skipped)) end
    end)
    if not ok then self:SetStatus(SEARCH_REASONS[reason] or SEARCH_REASONS.failed) end
end

-- Il prezzo di un oggetto per il confronto del menu, o nil.
local function unitPrice(itemID)
    local Market = Addon.Market
    if not (Market and Market.GetMaterialCost) then return nil end
    local ok, price = pcall(Market.GetMaterialCost, Market, itemID)
    return ok and type(price) == "number" and price or nil
end

-- Le tre scelte di un reagente che l'artigiano sa fare: lo mando io, lo mette
-- lui, o lo fa lui con i materiali di base che gli mando. La terza dice quali
-- e quanti, e il confronto dei prezzi fra il reagente pronto e i suoi
-- materiali (l'utente, 26/12: forse conviene mandare la stoffa grezza).
function ShoppingListFrame:ShowSourceMenu(row)
    local by = row.byInfo
    local SL = list()
    local entry, itemID = by.entry, by.itemID
    local sub = SL:ReagentRecipe(entry, itemID)
    if not sub then return end
    local crafter = Style.MemberName(entry.crafter)
    local current = SL:ReagentSource(entry, itemID)
    local amount = 0
    local recipe = SL:ResolveRecipe(entry)
    for _, reagent in ipairs(recipe and recipe.reagents or {}) do
        if tonumber(reagent.itemID) == itemID then
            amount = amount + Addon.ShoppingPlanner.PositiveInteger(reagent.count or 1) * entry.qty
        end
    end
    local crafts, base = Addon.ShoppingPlanner.ConvertReagent(amount, sub)
    local baseText, baseCost = {}, 0
    for _, piece in ipairs(base) do
        baseText[#baseText + 1] = string.format("%d %s", piece.amount, tostring(itemName(piece.itemID)))
        local price = unitPrice(piece.itemID)
        baseCost = (baseCost and price) and baseCost + price * piece.amount or nil
    end
    local readyPrice = unitPrice(itemID)
    local readyCost = readyPrice and readyPrice * amount or nil

    local craftsText = string.format("%s crafts it from %s", crafter, table.concat(baseText, ", "))
    local compare
    if readyCost and baseCost then
        local diff = readyCost - baseCost
        if diff > 0 then
            craftsText = craftsText .. colorText("  saves " .. formatMoney(diff), GOOD)
        elseif diff < 0 then
            craftsText = craftsText .. colorText("  costs " .. formatMoney(-diff) .. " more", Style.BAD)
        end
        compare = string.format("%d %s ready: %s. Their materials: %s.", amount, tostring(itemName(itemID)),
            formatMoney(readyCost), formatMoney(baseCost))
    else
        compare = "No price to compare for the item or for its materials."
    end
    local function mark(text, who)
        return who == current and (colorText("> ", GOLD) .. text) or text
    end
    local function choose(who)
        return function()
            local ok, why = SL:SetReagentSource(entry, itemID, who)
            if not ok then
                if why == "asked" then
                    self:SetStatus("You already asked for it like this: take the request back with the x to change it.")
                end
                return
            end
            local name = tostring(itemName(itemID))
            if who == "crafts" then
                self:SetStatus(string.format("%s crafts %d %s: you send %s instead.", crafter, amount, name,
                    table.concat(baseText, ", ")))
            elseif who == "crafter" then
                self:SetStatus(string.format("%s provides %s: it is out of your materials and of the order.",
                    crafter, name))
            else
                self:SetStatus(string.format("You send %s with the order.", name))
            end
        end
    end
    Style.ShowMenu(row.by, {
        { text = mark("You send it", "me"), func = choose("me"),
          tooltip = "It counts in your materials and goes in the order mail." },
        { text = mark(crafter .. " provides it", "crafter"), func = choose("crafter"),
          tooltip = "Out of your materials and of the order mail: the crafter uses their own." },
        { text = mark(craftsText, "crafts"), func = choose("crafts"),
          tooltip = string.format("You send its materials instead, for the whole amount: %d craft(s). The order "
              .. "asks for it as an extra line, and the crafter's Craft makes it first. %s", crafts, compare) },
    }, 340)
end

function ShoppingListFrame:OnSupplyClick(row)
    local by = row.byInfo
    if not (by and by.entry) then return end
    if by.self then
        local ok, now = list():ToggleSelfCraft(by.entry, by.itemID)
        if ok then
            local name = itemName(by.itemID)
            self:SetStatus(now == "craft"
                and string.format("You craft the %s you are missing: its materials are in the list.", name)
                or string.format("%s stays a material: buy it or bring it.", name))
        end
        return
    end
    if by.choices then return self:ShowSourceMenu(row) end
    local ok, who = list():ToggleSupply(by.entry, by.itemID)
    if not ok then
        if who == "bound" then self:SetStatus("Bound: it can't be mailed, so the crafter provides it.") end
        if who == "asked" then self:SetStatus("You already asked for it like this: take the request back with the x to change it.") end
        return
    end
    local name = itemName(by.itemID)
    if who == "crafter" then
        self:SetStatus(string.format("%s provides %s: it is out of your materials and of the order.",
            Style.MemberName(by.entry.crafter), name))
    else
        self:SetStatus(string.format("You send %s with the order.", name))
    end
end

-- Quello che Search all lascia fuori perche' e' in banca o sugli alt
-- (Planner.ToBuy): detto, se no "x2" quando ne servono 4 sembra un errore
-- (27/12, due Oily Blackmouth tornati a un alt).
local function elsewhereNote(materials)
    local parts = {}
    for _, material in ipairs(materials or {}) do
        local held = math.min(material.missing or 0, (material.bank or 0) + (material.alts or 0))
        if held > 0 then
            local name = material.name or list().ItemName(material.itemID) or ("item " .. tostring(material.itemID))
            parts[#parts + 1] = string.format("%d %s", held, name)
        end
    end
    if #parts == 0 then return "" end
    table.sort(parts)
    return " Not searched, in your bank or on alts: " .. table.concat(parts, ", ") .. "."
end
ShoppingListFrame.ElsewhereNote = elsewhereNote

function ShoppingListFrame:OnSearchAll()
    local materials = self._materials or {}
    local ok, reason = list():SearchAtAuction(materials, function(done, why, skipped)
        if done then
            self:SetStatus("Searching in Auctionator." .. elsewhereNote(materials) .. skippedNote(skipped))
        else
            self:SetStatus((SEARCH_REASONS[why] or SEARCH_REASONS.failed) .. skippedNote(skipped))
        end
    end)
    if not ok then self:SetStatus(SEARCH_REASONS[reason] or SEARCH_REASONS.failed) end
end

function ShoppingListFrame:OnSaveAuctionatorList()
    local ok, reason = list():SaveAuctionatorList(self._materials or {}, function(done, _, skipped, count)
        if done then
            self:SetStatus(string.format("Saved %d item(s) to the Auctionator list \"Recipe Registry\".", count or 0)
                .. skippedNote(skipped))
        else
            self:SetStatus("Auctionator did not take the list." .. skippedNote(skipped))
        end
    end)
    if not ok then self:SetStatus(SEARCH_REASONS[reason] or SEARCH_REASONS.failed) end
end

function ShoppingListFrame:OnCopyForTSM()
    local text = list():GetTSMString(self._materials or {})
    if text == "" then
        self:SetStatus(SEARCH_REASONS.nothing)
        return
    end
    self.frame.copyPopup:Open(text)
end

-- Search all di For others: i materiali che metto io. L'esito va in fondo alla
-- scheda (OrdersFrame), perche' la riga di stato di My list qui non si vede.
-- Con l'asta di TSM, che una lista non la cerca, apre subito la stringa: in
-- For others non c'e' un "Copy for TSM" a cui rimandare.
function ShoppingListFrame:OnSearchCrafterMaterials()
    local materials = self._crafterMaterials or {}
    local function say(text) Addon.OrdersFrame:SetMessage(text) end
    local ok, reason = list():SearchAtAuction(materials, function(done, why, skipped)
        if done then
            say("Searching in Auctionator." .. elsewhereNote(materials) .. skippedNote(skipped))
        else
            say((SEARCH_REASONS[why] or SEARCH_REASONS.failed) .. skippedNote(skipped))
        end
    end)
    if ok then return end
    if reason == "tsm-ui" then
        local text = list():GetTSMString(materials)
        if text ~= "" then
            self.frame.copyPopup:Open(text)
            return
        end
        reason = "nothing"
    end
    say(SEARCH_REASONS[reason] or SEARCH_REASONS.failed)
end

function ShoppingListFrame:OnImportTracked()
    local added, unknown = list():ImportTracked()
    local text = string.format("Imported %d tracked recipe(s).", added)
    if unknown > 0 then text = text .. string.format(" %d unknown to Recipe Registry.", unknown) end
    self:SetStatus(text)
end

function ShoppingListFrame:OnImportTSM()
    local added, unknown = list():ImportTSMQueue()
    local text = string.format("Imported %d recipe(s) from the TSM queue.", added)
    if unknown > 0 then text = text .. string.format(" %d unknown to Recipe Registry.", unknown) end
    self:SetStatus(text)
end

-- Svuotare la lista non si annulla: il primo clic chiede, il secondo fa.
function ShoppingListFrame:OnClearClick()
    local now = GetTime and GetTime() or 0
    if self._clearArmedAt and now - self._clearArmedAt < 4 then
        self._clearArmedAt = nil
        list():Clear()
        self:SetStatus("List cleared.")
        return
    end
    self._clearArmedAt = now
    self:SetStatus("Click Clear again to remove every recipe from the list.")
end

-- ---------------------------------------------------------------- l'artigiano

-- Chi puo' fare la riga: io se la conosco, chi la conosce in gilda (prima chi e'
-- online), nessuno; e, per una riga di un compagno, Deliver to...
--
-- Fino al 26/12 era un menu con al massimo 12 nomi, e gli altri non si
-- potevano scegliere. Una ricetta la possono sapere in 40, e l'utente vuole
-- quello con cui si e' accordato o che gliela fa di solito: ora ci sono tutti,
-- in una lista che scorre, con una ricerca per nome in cima che prende il
-- fuoco appena il selettore si apre. Invio sceglie il primo della lista.
local PICKER_WIDTH = 250
local PICKER_ROWS = 10
local PICKER_ROW_HEIGHT = 20

local function crafterMatches(memberKey, query)
    if query == "" then return true end
    return tostring(memberKey):lower():find(query, 1, true) ~= nil
end

function ShoppingListFrame:HideCrafterPicker()
    if self.picker then self.picker:Hide() end
end

function ShoppingListFrame:CrafterPicker()
    if self.picker then return self.picker end
    local picker = CreateFrame("Frame", "RecipeRegistryCrafterPicker", UIParent, "BackdropTemplate")
    picker:SetFrameStrata("FULLSCREEN_DIALOG")
    picker:SetClampedToScreen(true)
    picker:EnableMouse(true)
    picker:SetWidth(PICKER_WIDTH)
    Style.Backdrop(picker, Style.COLOR_TITLE_BG, { 1, 0.82, 0, 0.6 })
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "RecipeRegistryCrafterPicker") end
    picker:Hide()

    local search = CreateFrame("EditBox", nil, picker, "InputBoxTemplate")
    search:SetHeight(20)
    search:SetPoint("TOPLEFT", 12, -6)
    search:SetPoint("TOPRIGHT", -8, -6)
    search:SetAutoFocus(false)
    search:SetMaxLetters(40)
    local hint = search:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("LEFT", 2, 0)
    search.hint = hint
    search:SetScript("OnTextChanged", function(self)
        setShown(hint, (self:GetText() or "") == "")
        ShoppingListFrame:FilterCrafterPicker()
    end)
    search:SetScript("OnEnterPressed", function() ShoppingListFrame:PickFirstCrafter() end)
    search:SetScript("OnEscapePressed", function() picker:Hide() end)
    picker.search = search

    local scroll = CreateFrame("ScrollFrame", nil, picker, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 4, -32)
    scroll:SetWidth(PICKER_WIDTH - 30)
    scroll:SetHeight(PICKER_ROW_HEIGHT)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(PICKER_WIDTH - 30, PICKER_ROW_HEIGHT)
    scroll:SetScrollChild(content)
    scroll.content = content
    picker.scroll = scroll
    picker.rows = {}

    -- Il piede: una riga lo separa dalla lista, e le sue due voci sono voci
    -- come le altre, senza cornice (Style.CreateMenuRow).
    local footerLine = Style.CreateMenuSeparator(picker)
    footerLine:SetPoint("BOTTOMLEFT", 6, 4 + PICKER_ROW_HEIGHT + 3)
    footerLine:SetPoint("BOTTOMRIGHT", -6, 4 + PICKER_ROW_HEIGHT + 3)

    picker.nobody = Style.CreateMenuRow(picker, PICKER_WIDTH - 8, PICKER_ROW_HEIGHT)
    picker.nobody.separator:Hide()
    picker.nobody.label:SetJustifyH("CENTER")
    picker.nobody:SetPoint("BOTTOMLEFT", 4, 4)
    picker.nobody:SetScript("OnClick", function()
        local entry = picker.entry
        picker:Hide()
        if entry then list():SetCrafter(entry, nil) end
    end)
    setTooltip(picker.nobody, "Nobody yet", "The row only counts for shopping, and Send leaves it in the list.")

    -- Dove va il risultato: era il bottone Details, la finestra tolta il 26/12.
    picker.details = Style.CreateMenuRow(picker, (PICKER_WIDTH - 12) / 2, PICKER_ROW_HEIGHT)
    picker.details:SetText("Deliver to...")
    picker.details.separator:Hide()
    picker.details.label:SetJustifyH("CENTER")
    picker.details:SetPoint("BOTTOMRIGHT", -4, 4)
    picker.details:SetScript("OnClick", function()
        local entry, anchor = picker.entry, picker.anchor
        picker:Hide()
        if entry and anchor then ShoppingListFrame:ShowDeliveryMenu(anchor, entry) end
    end)
    setTooltip(picker.details, "Deliver to...", "Who gets the result: you, one of your characters, or you in "
        .. "person, with a trade. Also from the recipe's line in the materials by recipe.")

    -- Un clic fuori lo chiude, come un menu del gioco; il clic sul bottone
    -- dell'artigiano lo chiude da se' (ShowCrafterMenu).
    picker:SetScript("OnHide", function(self)
        self.search:ClearFocus()
        self.anchor, self.entry = nil, nil
    end)
    Style.CloseOnClickOutside(picker, function(self) return self.anchor end)
    self.picker = picker
    return picker
end

function ShoppingListFrame:ShowCrafterMenu(row)
    local entry = row.entry
    if not entry then return end
    if list():IsAsked(entry) then
        self:SetStatus("You already asked " .. Style.MemberName(entry.crafter)
            .. ": take the request back with the x to choose someone else.")
        return
    end
    local picker = self:CrafterPicker()
    if picker:IsShown() and picker.anchor == row.crafter then
        picker:Hide()
        return
    end
    Style.HideMenu()
    local SL = list()
    local me = SL:PlayerKey()
    local others, seen, knowsMe = {}, {}, false
    for _, crafter in ipairs(SL:Crafters(entry.recipeKey)) do
        local key = crafter.memberKey
        if key == me then
            knowsMe = true
        elseif key and not seen[key] then
            seen[key] = true
            others[#others + 1] = { memberKey = key, online = crafter.online == true }
        elseif key and crafter.online then
            for _, other in ipairs(others) do
                if other.memberKey == key then other.online = true end
            end
        end
    end
    table.sort(others, function(a, b)
        if a.online ~= b.online then return a.online end
        return a.memberKey < b.memberKey
    end)
    picker.entry, picker.anchor = entry, row.crafter
    picker.me = knowsMe and me or nil
    picker.crafters = others
    picker.search.hint:SetText(#others > 0 and string.format("Search %d crafter(s)...", #others + (knowsMe and 1 or 0))
        or "Search a name...")
    picker:ClearAllPoints()
    picker:SetPoint("TOPLEFT", row.crafter, "BOTTOMLEFT", 0, -2)
    picker:Show()
    picker.search:SetText("")
    self:FilterCrafterPicker()
    picker.search:SetFocus()
end

-- Le righe del selettore per quello che c'e' nella ricerca.
function ShoppingListFrame:FilterCrafterPicker()
    local picker = self.picker
    local entry = picker and picker.entry
    if not entry then return end
    local query = (picker.search:GetText() or ""):lower():match("^%s*(.-)%s*$") or ""
    local function mark(text, current)
        return current and (Style.ColorText("> ", Style.GOLD) .. text) or text
    end
    local items = {}
    if picker.me and (crafterMatches(picker.me, query) or ("you"):find(query, 1, true)
        or ("me"):find(query, 1, true)) then
        items[#items + 1] = { text = mark("You", entry.crafter == picker.me), memberKey = picker.me }
    end
    for _, crafter in ipairs(picker.crafters or {}) do
        if crafterMatches(crafter.memberKey, query) then
            local text = Style.MemberName(crafter.memberKey)
            if crafter.online then text = text .. "  " .. Style.ColorText("(online)", Style.GOOD) end
            items[#items + 1] = { text = mark(text, entry.crafter == crafter.memberKey), memberKey = crafter.memberKey }
        end
    end
    if #items == 0 then
        items[1] = { text = Style.ColorText(query == "" and "Nobody in the guild knows it" or "No crafter matches",
            Style.MUTED), disabled = true }
    end
    picker.items = items

    local content = picker.scroll.content
    for index, item in ipairs(items) do
        local button = picker.rows[index]
        if not button then
            button = Style.CreateMenuRow(content, PICKER_WIDTH - 32, PICKER_ROW_HEIGHT)
            button:SetPoint("TOPLEFT", 0, -(index - 1) * PICKER_ROW_HEIGHT)
            button:SetScript("OnClick", function(self)
                local key = self.memberKey
                local entry = picker.entry
                picker:Hide()
                if entry and key then list():SetCrafter(entry, key) end
            end)
            picker.rows[index] = button
        end
        button.memberKey = item.memberKey
        button:SetText(item.text)
        setEnabled(button, not item.disabled)
        setShown(button.separator, index < #items)
        button:Show()
    end
    for index = #items + 1, #picker.rows do picker.rows[index]:Hide() end

    local visible = math.min(#items, PICKER_ROWS)
    local listHeight = visible * PICKER_ROW_HEIGHT
    content:SetHeight(math.max(1, #items * PICKER_ROW_HEIGHT))
    picker.scroll:SetHeight(listHeight)
    picker.scroll:SetVerticalScroll(0)
    -- La barra solo quando la lista non sta tutta; il template la chiama
    -- ScrollBar, e se un client non l'avesse il selettore va lo stesso.
    local bar = picker.scroll.ScrollBar
    if type(bar) == "table" and bar.Show then setShown(bar, #items > PICKER_ROWS) end

    local guild = list():CrafterKind(entry) == "guild"
    picker.nobody:SetText(mark("Nobody yet", entry.crafter == nil))
    picker.nobody:SetWidth(guild and (PICKER_WIDTH - 12) / 2 or PICKER_WIDTH - 8)
    setShown(picker.details, guild)
    picker:SetHeight(32 + listHeight + 6 + PICKER_ROW_HEIGHT + 6)
end

-- Invio nella ricerca: il primo della lista, se ce n'e' uno.
function ShoppingListFrame:PickFirstCrafter()
    local picker = self.picker
    local first = picker and picker.items and picker.items[1]
    local entry = picker and picker.entry
    if not (first and first.memberKey and entry) then return end
    picker:Hide()
    list():SetCrafter(entry, first.memberKey)
end
