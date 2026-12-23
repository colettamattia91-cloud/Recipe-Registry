local Addon = _G.RecipeRegistry

-- La finestra della lista della spesa.
--
-- Una finestra a se', non una scheda della finestra principale, per due motivi.
-- Si usa all'asta, dove la finestra principale (1200x750) copre quello che si
-- sta comprando. E TSM sposta fuori dallo schermo le finestre di Blizzard e
-- mostra le sue: qualunque cosa agganciata a quelle sparirebbe con loro. Una
-- finestra libera si vede con qualunque asta, e non ha agganci da rivedere a
-- ogni versione del client.
local ShoppingListFrame = Addon:NewModule("ShoppingListFrame", "AceEvent-3.0", "AceTimer-3.0")
Addon.ShoppingListFrame = ShoppingListFrame

-- Il piede, dal basso: la fila dei bottoni (10-32), la riga di stato (40-52),
-- il totale sotto i materiali (54-68). Con "Craft next" in basso a sinistra il
-- totale non ha piu' la fila per se': a 560 finiva dietro il bottone.
local WIDTH, HEIGHT = 680, 592
local ROW_HEIGHT = 20
local RECIPE_ROWS = 6
local MATERIAL_ROWS = 12
local SCROLLBAR_LANE = 22
local STATUS_SECONDS = 8

local GOLD = { 1, 0.82, 0 }
local MUTED = { 0.62, 0.62, 0.62 }
local GOOD = { 0.45, 0.85, 0.45 }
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

    row.remove = createButton(row, "x", 20, 18)
    row.remove:SetPoint("RIGHT", -2, 0)
    setTooltip(row.remove, "Remove from the list")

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

    -- Ordinarla a qualcuno: il dialogo con questa ricetta e questi craft, e
    -- l'artigiano da scegliere (propone il primo online).
    row.order = createButton(row, "Order", 48, 18)
    row.order:SetPoint("RIGHT", row.minus, "LEFT", -10, 0)
    row.order:SetScript("OnClick", function()
        local entry = row.entry
        if not (entry and Addon.OrderDialog) then return end
        Addon.OrderDialog:Open({ lines = { { recipeKey = entry.recipeKey, qty = entry.qty, profession = entry.profession } } })
    end)
    setTooltip(row.order, "Order by mail", "Ask a crafter in the guild for these crafts; the request and your materials leave from the next mailbox you open. "
        .. "Once they have left, the crafts ordered come off the list.")

    row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.label:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.label:SetPoint("RIGHT", row.order, "LEFT", -8, 0)
    row.label:SetJustifyH("LEFT")
    if row.label.SetWordWrap then row.label:SetWordWrap(false) end

    row.minus:SetScript("OnClick", function()
        if row.entry then list():SetQuantity(row.entry, row.entry.qty - 1) end
    end)
    row.plus:SetScript("OnClick", function()
        if row.entry then list():SetQuantity(row.entry, row.entry.qty + 1) end
    end)
    row.remove:SetScript("OnClick", function()
        if row.entry then list():Remove(row.entry) end
    end)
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
    row:SetScript("OnEnter", function(self) ShoppingListFrame:ShowRecipeTooltip(self) end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local MATERIAL_COLUMNS = {
    { key = "need", label = "Need", width = 52 },
    { key = "have", label = "Have", width = 52 },
    { key = "alts", label = "Alts", width = 52 },
    { key = "missing", label = "To get", width = 56 },
    { key = "cost", label = "Cost", width = 130 },
}

local function createMaterialRow(content, index)
    local row = CreateFrame("Button", nil, content)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW_HEIGHT)
    row:RegisterForClicks("LeftButtonUp")
    row.highlight = row:CreateTexture(nil, "HIGHLIGHT")
    row.highlight:SetAllPoints()
    row.highlight:SetColorTexture(1, 1, 1, 0.05)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", 4, 0)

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
    row.name:SetPoint("RIGHT", row.cells.need, "LEFT", -8, 0)
    row.name:SetJustifyH("LEFT")
    if row.name.SetWordWrap then row.name:SetWordWrap(false) end

    row:SetScript("OnClick", function(self) ShoppingListFrame:OnMaterialClick(self) end)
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

function ShoppingListFrame:CreateFrame()
    if self.frame then return self.frame end
    local f = CreateFrame("Frame", "RecipeRegistryShoppingListFrame", UIParent, "BackdropTemplate")
    self.frame = f
    f:SetSize(WIDTH, HEIGHT)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function() f:StartMoving() end)
    f:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        ShoppingListFrame:SavePosition()
    end)
    f:SetScript("OnShow", function() ShoppingListFrame:Refresh() end)
    f:SetScript("OnHide", function()
        if f.copyPopup then f.copyPopup:Hide() end
        ShoppingListFrame.openedByAuction = false
    end)
    Addon.Style.KeepOnTop(f)
    createBackdrop(f, COLOR_BG, COLOR_BORDER)
    f:Hide()
    -- Esc chiude la finestra come le finestre del gioco.
    if type(UISpecialFrames) == "table" then
        table.insert(UISpecialFrames, "RecipeRegistryShoppingListFrame")
    end
    self:RestorePosition()

    local titleBar = CreateFrame("Frame", nil, f, "BackdropTemplate")
    titleBar:SetPoint("TOPLEFT", 1, -1)
    titleBar:SetPoint("TOPRIGHT", -1, -1)
    titleBar:SetHeight(40)
    createBackdrop(titleBar, COLOR_TITLE_BG, COLOR_BORDER)

    local title = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 12, -6)
    title:SetText("Shopping list")
    title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    local subtitle = titleBar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -1)
    subtitle:SetText("Recipe Registry - what your planned crafts need, and what is still missing")

    local close = CreateFrame("Button", nil, titleBar, "UIPanelCloseButton")
    close:SetPoint("RIGHT", -2, 0)
    close:SetScript("OnClick", function() f:Hide() end)

    -- Ricette
    local recipesHeader = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    recipesHeader:SetPoint("TOPLEFT", 14, -54)
    recipesHeader:SetText("Recipes")

    local clear = createButton(f, "Clear", 64)
    clear:SetPoint("TOPRIGHT", -12, -48)
    clear:SetScript("OnClick", function() ShoppingListFrame:OnClearClick() end)
    setTooltip(clear, "Clear the list", "Removes every recipe. Click twice to confirm.")
    f.clearButton = clear

    local importTSM = createButton(f, "Import TSM queue", 124)
    importTSM:SetPoint("RIGHT", clear, "LEFT", -6, 0)
    importTSM:SetScript("OnClick", function() ShoppingListFrame:OnImportTSM() end)
    setTooltip(importTSM, "Import TSM's crafting queue",
        "Adds the recipes queued in TSM with their quantities. A recipe already in the list keeps the higher quantity.")
    f.importTSMButton = importTSM

    local importTracked = createButton(f, "Import tracked", 110)
    importTracked:SetPoint("RIGHT", importTSM, "LEFT", -6, 0)
    importTracked:SetScript("OnClick", function() ShoppingListFrame:OnImportTracked() end)
    setTooltip(importTracked, "Import tracked recipes",
        "Adds the recipes you track in the profession window, once each.")
    f.importTrackedButton = importTracked

    local recipesPanel = CreateFrame("Frame", nil, f, "BackdropTemplate")
    recipesPanel:SetPoint("TOPLEFT", 10, -74)
    recipesPanel:SetPoint("TOPRIGHT", -10, -74)
    recipesPanel:SetHeight(RECIPE_ROWS * ROW_HEIGHT + 24)
    createBackdrop(recipesPanel, COLOR_PANEL, COLOR_BORDER)

    local craftsHeader = recipesPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    craftsHeader:SetPoint("TOPRIGHT", -(SCROLLBAR_LANE + 36), -6)
    craftsHeader:SetText("Crafts")
    local recipeHeader = recipesPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    recipeHeader:SetPoint("TOPLEFT", 8, -6)
    recipeHeader:SetText("Recipe")

    local recipeScroll = createScrollArea(recipesPanel, RECIPE_ROWS)
    recipeScroll:SetPoint("TOPLEFT", 2, -20)
    recipeScroll:SetPoint("TOPRIGHT", -SCROLLBAR_LANE, -20)
    f.recipeScroll = recipeScroll

    local empty = recipesPanel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    empty:SetPoint("TOPLEFT", 16, -34)
    empty:SetPoint("TOPRIGHT", -16, -34)
    empty:SetJustifyH("LEFT")
    empty:SetText("The list is empty. Add a recipe with the \"+ List\" button in the Recipe Registry window, "
        .. "or import the recipes you track.")
    f.emptyText = empty

    -- Materiali
    local materialsHeader = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    materialsHeader:SetPoint("TOPLEFT", recipesPanel, "BOTTOMLEFT", 4, -12)
    materialsHeader:SetText("Materials")

    local materialsSummary = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    materialsSummary:SetPoint("LEFT", materialsHeader, "RIGHT", 10, 0)
    materialsSummary:SetPoint("RIGHT", f, "RIGHT", -14, 0)
    materialsSummary:SetJustifyH("LEFT")
    f.materialsSummary = materialsSummary

    local materialsPanel = CreateFrame("Frame", nil, f, "BackdropTemplate")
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
        local header = materialsPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        header:SetWidth(column.width)
        header:SetPoint("TOPRIGHT", right, -6)
        header:SetJustifyH("RIGHT")
        header:SetText(column.label)
        f.columnHeaders[column.key] = header
        right = right - column.width
    end

    local materialScroll = createScrollArea(materialsPanel, MATERIAL_ROWS)
    materialScroll:SetPoint("TOPLEFT", 2, -20)
    materialScroll:SetPoint("TOPRIGHT", -SCROLLBAR_LANE, -20)
    f.materialScroll = materialScroll

    -- Piede
    local total = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    total:SetPoint("TOPLEFT", materialsPanel, "BOTTOMLEFT", 4, -10)
    total:SetPoint("TOPRIGHT", materialsPanel, "BOTTOMRIGHT", -4, -10)
    total:SetJustifyH("LEFT")
    f.totalText = total

    local status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("BOTTOMLEFT", 14, 40)
    status:SetPoint("BOTTOMRIGHT", -14, 40)
    status:SetJustifyH("LEFT")
    status:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    f.statusText = status

    local searchAll = createButton(f, "Search all", 100)
    searchAll:SetPoint("BOTTOMRIGHT", -12, 10)
    searchAll:SetScript("OnClick", function() ShoppingListFrame:OnSearchAll() end)
    setTooltip(searchAll, "Search everything still missing",
        "With the auction house open, Auctionator searches every missing material with the quantity you still need. "
        .. "Items a vendor sells for less, and bound items, are left out.")
    f.searchAllButton = searchAll

    local saveList = createButton(f, "Auctionator list", 120)
    saveList:SetPoint("RIGHT", searchAll, "LEFT", -6, 0)
    saveList:SetScript("OnClick", function() ShoppingListFrame:OnSaveAuctionatorList() end)
    setTooltip(saveList, "Save as an Auctionator list",
        "Writes the missing materials, with quantities, to the Auctionator shopping list \"Recipe Registry\". "
        .. "Works away from the auction house too.")
    f.saveListButton = saveList

    local copyTSM = createButton(f, "Copy for TSM", 110)
    copyTSM:SetPoint("RIGHT", saveList, "LEFT", -6, 0)
    copyTSM:SetScript("OnClick", function() ShoppingListFrame:OnCopyForTSM() end)
    setTooltip(copyTSM, "Search string for TSM",
        "A search with every missing material and its quantity, to paste into TSM's Shopping tab.")
    f.copyTSMButton = copyTSM

    -- Il craft della lista stessa: quando i materiali ci sono, un clic per
    -- ricetta, senza cercarla nella finestra del mestiere.
    local craft = Addon.CraftButton.Create(f, "list", 200, function(text, color)
        ShoppingListFrame:SetStatus(color and Addon.Style.ColorText(text, color) or text)
    end)
    craft:SetPoint("BOTTOMLEFT", 12, 10)
    f.craftButton = craft

    f.copyPopup = createCopyPopup(f)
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

function ShoppingListFrame:Show()
    local f = self:CreateFrame()
    self.openedByAuction = false
    f:Show()
    f:Raise()
end

function ShoppingListFrame:Toggle()
    local f = self:CreateFrame()
    if f:IsShown() then f:Hide() else self:Show() end
end

-- Aperta dall'asta, si richiude con l'asta; aperta a mano, resta.
function ShoppingListFrame:ShowAtAuction()
    local f = self:CreateFrame()
    if f:IsShown() then return end
    f:Show()
    self.openedByAuction = true
end

function ShoppingListFrame:HideAfterAuction()
    if self.frame and self.frame:IsShown() and self.openedByAuction then
        self.frame:Hide()
    end
    self.openedByAuction = false
end

function ShoppingListFrame:OnEnable()
    self:RegisterMessage(Addon.ShoppingList.CHANGED_MESSAGE, "OnListChanged")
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
        if self.frame then self.frame.statusText:SetText("") end
    end, STATUS_SECONDS) or nil
end

-- ---------------------------------------------------------------- disegno

local function recipeIcon(info)
    return info and (info.createdItemIcon or info.recipeItemIcon or info.spellIcon) or "Interface\\Icons\\INV_Misc_QuestionMark"
end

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

function ShoppingListFrame:Refresh()
    local f = self.frame
    if not (f and f:IsShown()) then return end
    local SL = list()
    local entries = SL:GetEntries()
    local materials, unresolved, altSource = SL:GetMaterials()
    table.sort(materials, materialSort)

    local unitCostById = {}
    for _, material in ipairs(materials) do unitCostById[material.itemID] = material.unitCost end

    -- Ricette
    local scroll = f.recipeScroll
    local Market = Addon.Market
    for index, entry in ipairs(entries) do
        local row = scroll.rows[index] or createRecipeRow(scroll.content, index)
        scroll.rows[index] = row
        local info = SL:ResolveRecipe(entry)
        row.entry, row.info = entry, info
        row.icon:SetTexture(recipeIcon(info))
        local label = info and info.label or ("Unknown recipe " .. tostring(entry.recipeKey))
        if not info then label = colorText(label .. " - no materials known", MUTED) end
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
        if not row.qty:HasFocus() then row.qty:SetText(tostring(entry.qty)) end
        row:Show()
    end
    for index = #entries + 1, #scroll.rows do scroll.rows[index]:Hide() end
    scroll.content:SetHeight(math.max(1, #entries) * ROW_HEIGHT)
    setShown(f.emptyText, #entries == 0)

    -- Materiali
    local mscroll = f.materialScroll
    f.columnHeaders.alts:SetText(altSource and "Alts" or "")
    for index, material in ipairs(materials) do
        local row = mscroll.rows[index] or createMaterialRow(mscroll.content, index)
        mscroll.rows[index] = row
        row.material = material
        row.icon:SetTexture(material.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
        local name = material.name or ("item:" .. material.itemID)
        local quality = material.quality and _G.ITEM_QUALITY_COLORS and _G.ITEM_QUALITY_COLORS[material.quality]
        if quality and quality.hex then name = quality.hex .. name .. "|r" end
        row.name:SetText(name)
        row.cells.need:SetText(tostring(material.need))
        row.cells.have:SetText(tostring(material.have or 0))
        row.cells.alts:SetText(material.alts and tostring(material.alts) or "")
        local missing = material.missing or 0
        row.cells.missing:SetText(missing > 0 and tostring(missing) or colorText("ok", GOOD))
        local cost
        if material.bound then
            cost = colorText("bound", MUTED)
        elseif missing == 0 then
            cost = ""
        elseif material.unitCost then
            cost = formatMoney(material.unitCost * missing)
            if material.vendor then cost = colorText("vendor ", MUTED) .. cost end
        else
            cost = colorText("no price", MUTED)
        end
        row.cells.cost:SetText(cost)
        row:Show()
    end
    for index = #materials + 1, #mscroll.rows do mscroll.rows[index]:Hide() end
    mscroll.content:SetHeight(math.max(1, #materials) * ROW_HEIGHT)

    -- Riepilogo
    local toGet = 0
    for _, material in ipairs(materials) do
        if (material.missing or 0) > 0 then toGet = toGet + 1 end
    end
    local summary = {}
    if #materials > 0 then
        summary[#summary + 1] = toGet > 0 and string.format("%d of %d still to get", toGet, #materials)
            or "everything is in hand"
    end
    summary[#summary + 1] = altSource and ("alts counted by " .. altSource) or "alts not counted (needs Syndicator or TSM)"
    if #unresolved > 0 then
        summary[#summary + 1] = string.format("%d recipe(s) without known materials", #unresolved)
    end
    f.materialsSummary:SetText(table.concat(summary, "  -  "))

    local missingCost, unpriced = SL:GetMissingCost(materials)
    if toGet == 0 then
        f.totalText:SetText(#materials > 0 and colorText("Nothing left to buy.", GOOD) or "")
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
    setEnabled(f.searchAllButton, toGet > 0)
    setEnabled(f.saveListButton, toGet > 0)
    setEnabled(f.copyTSMButton, toGet > 0)
    setEnabled(f.clearButton, #entries > 0)
    self._materials = materials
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
    if row.craftPrice then
        GameTooltip:AddDoubleLine("Materials per craft", formatMoney(row.craftPrice), 0.85, 0.85, 0.85, 1, 1, 1)
    end
    if row.readyPrice then
        GameTooltip:AddDoubleLine("Ready-made at the auction house", formatMoney(row.readyPrice), 0.85, 0.85, 0.85, 1, 1, 1)
    end
    GameTooltip:Show()
end

function ShoppingListFrame:ShowMaterialTooltip(row)
    local material = row.material
    if not material then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink(material.link or ("item:" .. material.itemID))
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Needed for", GOLD[1], GOLD[2], GOLD[3])
    local SL = list()
    for _, use in ipairs(material.uses or {}) do
        local info = SL:ResolveRecipe(use.entry)
        local label = info and info.label or tostring(use.entry.recipeKey)
        GameTooltip:AddDoubleLine(string.format("%s x%d", label, use.entry.qty), tostring(use.amount),
            0.85, 0.85, 0.85, 1, 1, 1)
    end
    if material.vendor then
        GameTooltip:AddLine("A vendor sells it for less: left out of the auction searches.", 0.7, 0.7, 0.7, true)
    elseif material.bound then
        GameTooltip:AddLine("Bound: it cannot be bought or mailed.", 0.7, 0.7, 0.7, true)
    end
    GameTooltip:AddLine("Click: search at the auction house. Shift-click: link in chat.", 0.6, 0.6, 0.6, true)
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

function ShoppingListFrame:OnMaterialClick(row)
    local material = row.material
    if not material then return end
    if IsModifiedClick and IsModifiedClick("CHATLINK") then
        if material.link and ChatEdit_InsertLink then ChatEdit_InsertLink(material.link) end
        return
    end
    -- Una riga sola, anche se non manca niente: cercarla e' chiederne il prezzo.
    local single = { {
        itemID = material.itemID, missing = math.max(1, material.missing or 0),
        bound = material.bound, vendor = false,
    } }
    local ok, reason = list():SearchAtAuction(single, function(done, why, skipped)
        if not done then self:SetStatus((SEARCH_REASONS[why] or SEARCH_REASONS.failed) .. skippedNote(skipped)) end
    end)
    if not ok then self:SetStatus(SEARCH_REASONS[reason] or SEARCH_REASONS.failed) end
end

function ShoppingListFrame:OnSearchAll()
    local ok, reason = list():SearchAtAuction(self._materials or {}, function(done, why, skipped)
        if done then
            self:SetStatus("Searching in Auctionator." .. skippedNote(skipped))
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
