local Addon = _G.RecipeRegistry

-- Il dialogo che crea un ordine: a chi, quante, chi mette quali materiali. Non
-- spedisce niente: mette l'ordine in coda, e la coda parte dalla prossima
-- cassetta (la riga della coda in UI/OrdersFrame.lua).
local OrderDialog = Addon:NewModule("OrderDialog", "AceEvent-3.0")
Addon.OrderDialog = OrderDialog

local Style = Addon.Style
local WIDTH, HEIGHT = 540, 476
local SHIFT = 26          -- la riga "Deliver to" sotto quella dell'artigiano
local FIELD_X = 96        -- dove partono i bottoni delle due righe, dopo l'etichetta piu' lunga
local ROW_HEIGHT = 20
local LINE_ROWS = 4
local MATERIAL_ROWS = 9

local REASONS = {
    ["no-crafter"] = "Choose a crafter.",
    ["self"] = "You can't order from yourself.",
    ["no-lines"] = "Nothing to order.",
    ["too-many-lines"] = "Too many recipes for one order: split it in two.",
    ["too-long"] = "This order does not fit in a mail: split it in two.",
    ["no-id"] = "Could not create the order.",
    ["invalid-recipient"] = "That character can't receive this order.",
}

local function shopping() return Addon.ShoppingList end
local function data() return Addon.Data end

local function setShown(widget, shown)
    if shown then widget:Show() else widget:Hide() end
end

local function playerKey()
    local d = data()
    return d and d.GetPlayerKey and d:GetPlayerKey() or nil
end

local function recipeLabel(recipeKey, profession)
    local d = data()
    if not (d and d.GetRecipeDisplayInfo) then return tostring(recipeKey) end
    local ok, info = pcall(d.GetRecipeDisplayInfo, d, recipeKey, profession)
    return ok and info and info.label or ("Recipe " .. tostring(recipeKey))
end

local function recipeIcon(recipeKey, profession)
    local d = data()
    if not (d and d.GetRecipeDisplayInfo) then return nil end
    local ok, info = pcall(d.GetRecipeDisplayInfo, d, recipeKey, profession)
    return ok and info and (info.createdItemIcon or info.recipeItemIcon or info.spellIcon) or nil
end

-- Chi sa fare tutte le ricette dell'ordine, prima gli online, senza di me.
function OrderDialog:CraftersFor(lines)
    local d = data()
    if not (d and d.GetRecipeCrafters) then return {} end
    local me = playerKey()
    local counts, online, order = {}, {}, {}
    for _, line in ipairs(lines) do
        local seen = {}
        for _, crafter in ipairs(d:GetRecipeCrafters(line.recipeKey) or {}) do
            local key = crafter.memberKey
            if key and key ~= me and not seen[key] then
                seen[key] = true
                if not counts[key] then order[#order + 1] = key end
                counts[key] = (counts[key] or 0) + 1
                online[key] = online[key] or crafter.online
            end
        end
    end
    local out = {}
    for _, key in ipairs(order) do
        if counts[key] == #lines then out[#out + 1] = { memberKey = key, online = online[key] == true } end
    end
    table.sort(out, function(a, b)
        if a.online ~= b.online then return a.online end
        return a.memberKey < b.memberKey
    end)
    return out
end

-- Una ricetta il cui risultato e' vincolato non torna per posta: il registro lo
-- sa gia' (GetRecipeRequestability, lo stesso controllo del bottone "Ask").
local function requestable(lines)
    local d = data()
    if not (d and d.GetRecipeRequestability) then return true end
    for _, line in ipairs(lines) do
        local ok, can, reason = pcall(d.GetRecipeRequestability, d, line.recipeKey, nil)
        if ok and can == false and reason ~= "current-player" then return false, line end
    end
    return true
end

-- Una ricetta che non produce un oggetto (un incantamento) non viaggia per
-- posta: si consegna di persona, con uno scambio.
local function needsTrade(lines)
    local d = data()
    if not (d and d.GetRecipeDisplayInfo) then return false end
    for _, line in ipairs(lines) do
        local ok, info = pcall(d.GetRecipeDisplayInfo, d, line.recipeKey, line.profession)
        if ok and info and (not info.createdItemID or info.directEnchant) then return true, line end
    end
    return false
end

-- Gli altri miei personaggi a cui puo' andare il risultato: quelli dello
-- stesso reame e fazione che hanno aperto il gioco con l'addon.
local function alts()
    local realm = _G.GetRealmName and _G.GetRealmName() or ""
    local faction = _G.UnitFactionGroup and _G.UnitFactionGroup("player") or ""
    return Addon.OrderStore:Alts(playerKey(), realm, faction)
end

-- ---------------------------------------------------------------- il conto

local function requestItemData(itemID)
    local item = _G.C_Item
    if item and type(item.RequestLoadItemDataByID) == "function" then
        pcall(item.RequestLoadItemDataByID, itemID)
    end
end

-- I materiali dell'ordine e chi li mette. supply[id] = "crafter" | "requester";
-- gli oggetti vincolati li mette sempre l'artigiano. Di un oggetto che il client
-- non conosce ancora non si sa se e' vincolato: lo si chiede al server, e il
-- dialogo si rifa' quando arriva (GET_ITEM_INFO_RECEIVED).
function OrderDialog:ComputeMaterials()
    local state = self.state
    local materials, unresolved = Addon.ShoppingPlanner.Aggregate(state.lines, function(entry)
        return shopping():ResolveRecipe(entry)
    end)
    for _, material in ipairs(materials) do
        local id = material.itemID
        material.name = shopping().ItemName(id)
        material.icon = shopping().ItemIcon(id)
        material.bound, material.bindKnown = shopping().IsBoundItem(id)
        if not material.bindKnown then requestItemData(id) end
        if material.bound then
            material.supply = "crafter"
        else
            material.supply = state.supply[id] or "requester"
        end
    end
    self.materials, self.unresolved = materials, unresolved
    return materials, unresolved
end

-- ---------------------------------------------------------------- apertura

-- spec: { lines = { { recipeKey, qty, profession } }, crafter = memberKey o nil }
function OrderDialog:Open(spec)
    local lines = {}
    for _, line in ipairs(spec and spec.lines or {}) do
        local qty = Addon.ShoppingPlanner.PositiveInteger(line.qty)
        if line.recipeKey and qty > 0 then
            lines[#lines + 1] = { recipeKey = line.recipeKey, qty = qty, profession = line.profession }
        end
    end
    if #lines == 0 then return false end
    local ok, line = requestable(lines)
    if not ok then
        Addon:Print(string.format("%s can't be ordered by mail: what it makes is bound to whoever crafts it.",
            recipeLabel(line.recipeKey, line.profession)))
        return false
    end
    local crafters = self:CraftersFor(lines)
    local crafter = spec.crafter
    if not crafter and crafters[1] then crafter = crafters[1].memberKey end
    if not crafter then
        Addon:Print("Nobody in the registry can craft that.")
        return false
    end
    self.state = { lines = lines, crafter = crafter, supply = {}, recipient = nil, trade = false }
    local f = self:CreateFrame()
    f.status:SetText("")
    f:Show()
    self:Refresh()
    return true
end

-- ---------------------------------------------------------------- costruzione

local function createLineRow(parent, index)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW_HEIGHT)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", 4, 0)
    row.remove = Style.CreateButton(row, "x", 20, 18)
    row.remove:SetPoint("RIGHT", -2, 0)
    row.qty = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
    row.qty:SetSize(40, 18)
    row.qty:SetPoint("RIGHT", row.remove, "LEFT", -8, 0)
    row.qty:SetAutoFocus(false)
    row.qty:SetNumeric(true)
    row.qty:SetMaxLetters(4)
    row.qty:SetJustifyH("CENTER")
    row.crafts = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.crafts:SetPoint("RIGHT", row.qty, "LEFT", -8, 0)
    row.crafts:SetText("crafts")
    row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.label:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.label:SetPoint("RIGHT", row.crafts, "LEFT", -8, 0)
    row.label:SetJustifyH("LEFT")
    if row.label.SetWordWrap then row.label:SetWordWrap(false) end

    local function commit(box)
        local line = row.line
        if not line then return end
        local qty = Addon.ShoppingPlanner.PositiveInteger(box:GetText())
        if qty > 0 then line.qty = math.min(qty, 9999) end
        box:SetText(tostring(line.qty))
        OrderDialog:Refresh()
    end
    row.qty:SetScript("OnEnterPressed", function(self) commit(self); self:ClearFocus() end)
    row.qty:SetScript("OnEditFocusLost", function(self) commit(self) end)
    row.qty:SetScript("OnEscapePressed", function(self)
        if row.line then self:SetText(tostring(row.line.qty)) end
        self:ClearFocus()
    end)
    row.remove:SetScript("OnClick", function()
        local lines = OrderDialog.state.lines
        for i, line in ipairs(lines) do
            if line == row.line then table.remove(lines, i) break end
        end
        OrderDialog:Refresh()
    end)
    Style.Tooltip(row.remove, "Remove this recipe from the order")
    return row
end

local function createMaterialRow(parent, index)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW_HEIGHT)
    row:EnableMouse(true)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", 4, 0)
    row.toggle = Style.CreateButton(row, "", 116, 18)
    row.toggle:SetPoint("RIGHT", -2, 0)
    row.count = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.count:SetPoint("RIGHT", row.toggle, "LEFT", -10, 0)
    row.count:SetWidth(48)
    row.count:SetJustifyH("RIGHT")
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetPoint("RIGHT", row.count, "LEFT", -8, 0)
    row.name:SetJustifyH("LEFT")
    if row.name.SetWordWrap then row.name:SetWordWrap(false) end

    row.toggle:SetScript("OnClick", function()
        local material = row.material
        if not material or material.bound then return end
        local supply = OrderDialog.state.supply
        supply[material.itemID] = material.supply == "crafter" and "requester" or "crafter"
        OrderDialog:Refresh()
    end)
    row.toggle:SetScript("OnEnter", function(self)
        local material = row.material
        if not material then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Who provides it")
        if material.bound then
            GameTooltip:AddLine("Bound items can't be mailed: the crafter provides them.", 0.85, 0.85, 0.85, true)
        else
            GameTooltip:AddLine("Click to switch between you and the crafter.", 0.85, 0.85, 0.85, true)
        end
        GameTooltip:Show()
    end)
    row.toggle:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row:SetScript("OnEnter", function(self)
        if not self.material then return end
        GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
        GameTooltip:SetItemByID(self.material.itemID)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local function panel(parent, top, height)
    local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    p:SetPoint("TOPLEFT", 10, top)
    p:SetPoint("TOPRIGHT", -10, top)
    p:SetHeight(height)
    Style.Backdrop(p, Style.COLOR_PANEL, Style.COLOR_BORDER)
    return p
end

function OrderDialog:CreateFrame()
    if self.frame then return self.frame end
    local f = Style.CreateWindow({
        name = "RecipeRegistryOrderDialog", width = WIDTH, height = HEIGHT, strata = "DIALOG",
        title = "New craft order",
        subtitle = "Recipe Registry - it leaves by mail from the next mailbox you open",
    })
    self.frame = f

    local crafterLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    crafterLabel:SetPoint("TOPLEFT", 14, -56)
    crafterLabel:SetText("Crafter")
    f.crafterButton = Style.CreateButton(f, "", 220, 22)
    f.crafterButton:SetPoint("LEFT", crafterLabel, "LEFT", FIELD_X - 14, 0)
    f.crafterButton:SetScript("OnClick", function(self) OrderDialog:ShowCrafterMenu(self) end)
    Style.Tooltip(f.crafterButton, "Choose the crafter", "Everyone in the registry who knows every recipe of this order; online first.")
    f.crafterOnline = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.crafterOnline:SetPoint("LEFT", f.crafterButton, "RIGHT", 8, 0)

    local deliverLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    deliverLabel:SetPoint("TOPLEFT", 14, -56 - SHIFT)
    deliverLabel:SetText("Deliver to")
    f.recipientButton = Style.CreateButton(f, "", 160, 22)
    f.recipientButton:SetPoint("LEFT", deliverLabel, "LEFT", FIELD_X - 14, 0)
    f.recipientButton:SetScript("OnClick", function(self) OrderDialog:ShowRecipientMenu(self) end)
    Style.Tooltip(f.recipientButton, "Who gets the result",
        "You, or another of your characters on this realm. A character shows up here once it has logged in with the addon.")
    f.tradeCheck = Style.CreateCheck(f, "In person, with a trade", function(check)
        OrderDialog.state.trade = check:GetChecked() and true or false
        OrderDialog:Refresh()
    end)
    f.tradeCheck:SetPoint("LEFT", f.recipientButton, "RIGHT", 12, 0)
    Style.Tooltip(f.tradeCheck, "Delivery in person",
        "The crafter hands the result over in a trade instead of mailing it. Enchantments always go this way: "
        .. "they go on your item, in the trade window.")

    local recipesHeader = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    recipesHeader:SetPoint("TOPLEFT", 14, -88 - SHIFT)
    recipesHeader:SetText("Recipes")
    local linesPanel = panel(f, -106 - SHIFT, LINE_ROWS * ROW_HEIGHT + 8)
    f.lineRows = {}
    for i = 1, LINE_ROWS do
        local row = createLineRow(linesPanel, i)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 4, -4 - (i - 1) * ROW_HEIGHT)
        row:SetPoint("TOPRIGHT", -4, -4 - (i - 1) * ROW_HEIGHT)
        f.lineRows[i] = row
    end

    local materialsTop = -106 - SHIFT - (LINE_ROWS * ROW_HEIGHT + 8) - 10
    local materialsHeader = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    materialsHeader:SetPoint("TOPLEFT", 14, materialsTop)
    materialsHeader:SetText("Materials")
    local whoHeader = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    whoHeader:SetPoint("TOPRIGHT", -24, materialsTop - 2)
    whoHeader:SetText("Who provides it")
    local materialsPanel = panel(f, materialsTop - 18, MATERIAL_ROWS * ROW_HEIGHT + 8)
    f.materialRows = {}
    for i = 1, MATERIAL_ROWS do
        local row = createMaterialRow(materialsPanel, i)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 4, -4 - (i - 1) * ROW_HEIGHT)
        row:SetPoint("TOPRIGHT", -4, -4 - (i - 1) * ROW_HEIGHT)
        f.materialRows[i] = row
    end
    f.moreMaterials = materialsPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.moreMaterials:SetPoint("BOTTOMRIGHT", -8, 4)

    f.status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.status:SetPoint("BOTTOMLEFT", 14, 16)
    f.status:SetPoint("RIGHT", f, "RIGHT", -210, 0)
    f.status:SetJustifyH("LEFT")

    f.cancel = Style.CreateButton(f, "Cancel", 80, 22)
    f.cancel:SetPoint("BOTTOMRIGHT", -12, 10)
    f.cancel:SetScript("OnClick", function() f:Hide() end)
    f.queue = Style.CreateButton(f, "Queue order", 110, 22)
    f.queue:SetPoint("RIGHT", f.cancel, "LEFT", -6, 0)
    f.queue:SetScript("OnClick", function() OrderDialog:OnQueue() end)
    Style.Tooltip(f.queue, "Queue the order",
        "Nothing leaves yet: the request and your materials go out from the next mailbox you open, when you click Send there.")
    return f
end

function OrderDialog:ShowCrafterMenu(anchor)
    local items = {}
    for _, crafter in ipairs(self:CraftersFor(self.state.lines)) do
        local key = crafter.memberKey
        items[#items + 1] = {
            text = Style.MemberName(key) .. (crafter.online and ("  " .. Style.ColorText("(online)", Style.GOOD)) or ""),
            func = function()
                self.state.crafter = key
                self:Refresh()
            end,
        }
    end
    if #items == 0 then
        items[1] = { text = "Nobody knows all these recipes", disabled = true }
    end
    Style.ShowMenu(anchor, items, 240)
end

function OrderDialog:ShowRecipientMenu(anchor)
    local items = {
        { text = "Me (" .. tostring(playerKey()) .. ")", func = function()
            self.state.recipient = nil
            self:Refresh()
        end },
    }
    for _, key in ipairs(alts()) do
        if key ~= self.state.crafter then
            items[#items + 1] = { text = key, func = function()
                self.state.recipient = key
                self:Refresh()
            end }
        end
    end
    if #items == 1 then
        items[2] = { text = "Your other characters show up here", disabled = true }
    end
    Style.ShowMenu(anchor, items, 200)
end

-- ---------------------------------------------------------------- disegno

function OrderDialog:Refresh()
    local f, state = self.frame, self.state
    if not (f and state) then return end
    f.crafterButton:SetText(state.crafter and Style.MemberName(state.crafter) or "Choose...")
    local online = false
    for _, crafter in ipairs(self:CraftersFor(state.lines)) do
        if crafter.memberKey == state.crafter then online = crafter.online end
    end
    f.crafterOnline:SetText(online and Style.ColorText("online", Style.GOOD) or "offline")

    local forced = needsTrade(state.lines)
    local trade = forced or state.trade
    f.tradeCheck:SetChecked(trade)
    if forced then f.tradeCheck:Disable() else f.tradeCheck:Enable() end
    if trade then
        f.recipientButton:SetText("You, in the trade")
        f.recipientButton:Disable()
    else
        f.recipientButton:SetText(state.recipient or ("Me (" .. tostring(playerKey()) .. ")"))
        f.recipientButton:Enable()
    end

    for i, row in ipairs(f.lineRows) do
        local line = state.lines[i]
        row.line = line
        if line then
            row.icon:SetTexture(recipeIcon(line.recipeKey, line.profession) or "Interface\\Icons\\INV_Misc_QuestionMark")
            row.label:SetText(recipeLabel(line.recipeKey, line.profession))
            if not row.qty:HasFocus() then row.qty:SetText(tostring(line.qty)) end
            setShown(row.remove, #state.lines > 1)
            row:Show()
        else
            row:Hide()
        end
    end

    local materials, unresolved = self:ComputeMaterials()
    for i, row in ipairs(f.materialRows) do
        local material = materials[i]
        row.material = material
        if material then
            row.icon:SetTexture(material.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            row.name:SetText(material.name or ("item:" .. material.itemID))
            row.count:SetText(tostring(material.need))
            if material.bound then
                row.toggle:SetText("Crafter (bound)")
            elseif material.supply == "crafter" then
                row.toggle:SetText(state.crafter and state.crafter:match("^(%S+)") or "Crafter")
            else
                row.toggle:SetText("You")
            end
            row:Show()
        else
            row:Hide()
        end
    end
    local hidden = #materials - #f.materialRows
    f.moreMaterials:SetText(hidden > 0 and string.format("and %d more", hidden) or "")

    local loading = false
    for _, material in ipairs(materials) do
        if not material.bindKnown then loading = true end
    end

    local problem
    if #unresolved > 0 then
        problem = string.format("The reagents of %s are unknown to the registry.",
            recipeLabel(unresolved[1].recipeKey, unresolved[1].profession))
    elseif not state.crafter then
        problem = REASONS["no-crafter"]
    end
    if problem then
        f.status:SetText(Style.ColorText(problem, Style.BAD))
        f.queue:Disable()
    elseif loading then
        -- Finche' non si sa se un materiale e' vincolato, non si sa chi lo mette.
        f.status:SetText(Style.ColorText("Loading item information...", Style.MUTED))
        f.queue:Disable()
    else
        local mine, theirs = 0, 0
        for _, material in ipairs(materials) do
            if material.supply == "crafter" then theirs = theirs + 1 else mine = mine + 1 end
        end
        f.status:SetText(string.format("You send %d material(s), the crafter provides %d.", mine, theirs))
        f.queue:Enable()
    end
end

function OrderDialog:OnEnable()
    pcall(self.RegisterEvent, self, "GET_ITEM_INFO_RECEIVED", "OnItemInfo")
end

-- Un oggetto e' arrivato dal server: nome, icona e vincolo dei materiali.
function OrderDialog:OnItemInfo()
    if self.frame and self.frame:IsShown() and self.state then self:Refresh() end
end

function OrderDialog:OnQueue()
    local state = self.state
    if not state then return end
    local materials = self:ComputeMaterials()
    for _, material in ipairs(materials) do
        if not material.bindKnown then return end
    end
    local send, supplies = {}, {}
    for _, material in ipairs(materials) do
        if material.supply == "crafter" then
            supplies[material.itemID] = true
        else
            send[material.itemID] = material.need
        end
    end
    local lines = {}
    for i, line in ipairs(state.lines) do lines[i] = { recipeKey = line.recipeKey, qty = line.qty } end
    local trade = state.trade or needsTrade(state.lines)
    local order, reason = Addon.OrderStore:CreateOutgoing({
        crafter = state.crafter, lines = lines, materials = send,
        crafterSupplies = supplies,
        mode = trade and "trade" or "mail",
        recipient = not trade and state.recipient or nil,
    })
    if not order then
        self.frame.status:SetText(Style.ColorText(REASONS[reason] or tostring(reason), Style.BAD))
        return
    end
    self.frame:Hide()
    Addon:Print(string.format("Order %s for %s queued: it leaves from the next mailbox you open.",
        order.id, order.crafter))
    if Addon.OrdersFrame and Addon.MailSend and Addon.MailSend:IsMailboxOpen() then
        Addon.OrdersFrame:ShowForMailbox(Addon.OrderStates.OUT)
    end
end
