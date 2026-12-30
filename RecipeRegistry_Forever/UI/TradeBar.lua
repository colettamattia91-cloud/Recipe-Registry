local Addon = _G.RecipeRegistry

-- La striscia sotto la finestra di scambio, quando con quella persona c'e' un
-- ordine: dice cosa ha messo l'addon (Orders/TradeFill.lua), cosa resta e cosa
-- c'e' da incantare, prima che il giocatore accetti. Con chiunque altro non c'e'.
local TradeBar = Addon:NewModule("TradeBar", "AceEvent-3.0")
Addon.TradeBar = TradeBar

local Style = Addon.Style

local WIDTH, HEIGHT = 336, 50

local function itemsText(state)
    local fill = Addon.TradeFill
    local left, missing = fill.ItemsText(state.left), fill.ItemsText(state.missing)
    if state.kind == "filling" and state.piece and not state.gives and not state.results then
        return "Adding your item...", Style.GOLD
    end
    if state.kind == "filling" then
        return state.results and "Adding the items..." or "Adding the materials...", Style.GOLD
    end
    if left == "" then
        if state.results then return "Everything you crafted is in. Check it, then click Trade.", Style.GOOD end
        if state.gives then return "All the materials are in. Check them, then click Trade.", Style.GOOD end
        return nil
    end
    if state.full then
        return "The window is full. For the next trade: " .. left .. ".", Style.GOLD
    end
    if state.kind == "failed" then return fill.REASONS[state.reason] or "Something went wrong.", Style.BAD, "Try again" end
    if state.kind == "off" then return "To give: " .. left .. ".", Style.GOLD, "Add" end
    if missing ~= "" then
        -- Il bottone solo se di quello che resta qualcosa in borsa c'e'.
        local some = false
        for itemID, count in pairs(state.left) do
            if count > (state.missing[itemID] or 0) then some = true end
        end
        return "You still miss " .. missing .. ".", Style.BAD, some and "Add the rest" or nil
    end
    return (state.results and "You have for them: " or "Not in the window: ") .. left .. ".", Style.GOLD, "Add"
end

-- Il mio pezzo da incantare, nel posto in basso.
local function pieceText(piece)
    if piece.inside and piece.mine then
        return string.format("%s is in the bottom slot for %s. Once it's enchanted, click Trade.",
            Addon.ShoppingList.ItemName(piece.itemID) or "Your item", piece.label), Style.GOOD
    end
    if piece.inside then return "Your item is in the bottom slot. Once it's enchanted, click Trade.", Style.GOOD end
    return string.format("Put the item for %s in the bottom slot.", piece.label), Style.GOLD, piece.itemID and "Add" or nil
end

-- Cosa dire, e il testo del bottone (nil: niente bottone). Gli incantamenti da
-- fare stanno in fondo: si lanciano dal mestiere, sull'oggetto che l'altro mette
-- nel posto in basso, e a scambio andato si contano da soli.
function TradeBar.Text(state)
    local text, color, button = itemsText(state)
    local lines = { text and Style.ColorText(text, color) or nil }
    if state.piece and state.kind ~= "filling" then
        local what, tint, add = pieceText(state.piece)
        lines[#lines + 1] = Style.ColorText(what, tint)
        button = button or add
    end
    local enchants = Addon.TradeFill.EnchantsText(state.enchants)
    if enchants ~= "" then lines[#lines + 1] = Style.ColorText("To enchant: " .. enchants .. ".", { 1, 1, 1 }) end
    return table.concat(lines, "\n"), button
end

function TradeBar.Title(state)
    local who = Style.MemberName(state.partner)
    if state.piece and not state.results and not state.gives then return "Enchants by " .. who end
    if state.results or not state.gives then return "Order for " .. who end
    return "Materials for " .. who
end

function TradeBar:CreateFrame()
    if self.frame then return self.frame end
    local parent = _G.TradeFrame or UIParent
    local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    self.frame = f
    f:SetSize(WIDTH, HEIGHT)
    f:SetPoint("TOPLEFT", parent, "BOTTOMLEFT", 0, -4)
    f:SetPoint("TOPRIGHT", parent, "BOTTOMRIGHT", 0, -4)
    f:EnableMouse(true)
    Style.Backdrop(f, Style.COLOR_BG, Style.COLOR_BORDER)

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.title:SetPoint("TOPLEFT", 10, -8)
    f.button = Style.CreateButton(f, "Add", 84, 20)
    f.button:SetPoint("RIGHT", -10, 0)
    f.button:SetScript("OnClick", function() Addon.TradeFill:Fill(true) end)
    Style.Tooltip(f.button, "Add the items",
        "Puts what you have for this order in the free slots. You still accept the trade yourself.")
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.text:SetPoint("TOPLEFT", 10, -23)
    f.text:SetJustifyH("LEFT")
    f.text:SetJustifyV("TOP")
    f:Hide()
    return f
end

function TradeBar:Refresh()
    local state = Addon.TradeFill:GetState()
    if not state then
        if self.frame then self.frame:Hide() end
        return
    end
    local f = self:CreateFrame()
    local text, button = TradeBar.Text(state)
    f.title:SetText(TradeBar.Title(state))
    f.text:SetWidth((f:GetWidth() or WIDTH) - (button and 114 or 20))
    f.text:SetText(text)
    f.button:SetText(button or "")
    if button then f.button:Show() else f.button:Hide() end
    f:SetHeight(math.max(HEIGHT, 33 + math.ceil(f.text:GetStringHeight() or 12)))
    f:Show()
end

function TradeBar:OnEnable()
    self:RegisterMessage(Addon.TradeFill.CHANGED_MESSAGE, "Refresh")
end
