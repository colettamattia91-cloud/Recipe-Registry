local Addon = _G.RecipeRegistry

-- La scheda "History" della finestra della lista (UI/ShoppingListFrame.lua): gli
-- ordini finiti, chiusi o annullati, dei due lati insieme, gli ultimi per primi.
-- Solo da leggere: chi, cosa, cosa e' partito e cosa e' arrivato, com'e' finita.
-- L'archivio ne tiene cinquanta (OrderStore.MAX_CLOSED).
--
-- Prende il posto della casella "Show closed" di For others e della finestra
-- Details, tolta il 26/12: quello che restava da leggere di un ordine sta qui.
local History = {}
Addon.OrderHistory = History

local Style = Addon.Style
local States = Addon.OrderStates
local ROW_HEIGHT = 40

local function store() return Addon.OrderStore end

local function itemName(itemID)
    return Addon.ShoppingList and Addon.ShoppingList.ItemName(itemID) or ("item " .. tostring(itemID))
end

local function itemsText(items)
    local parts = {}
    for itemID, count in pairs(items or {}) do parts[#parts + 1] = string.format("%d %s", count, itemName(itemID)) end
    table.sort(parts)
    return table.concat(parts, ", ")
end

local function linesText(order)
    return Addon.OrdersFrame.LinesText(order)
end

local function stamp(at)
    local date = _G.date or os.date
    return at and date("%d %b, %H:%M", at) or ""
end

-- Cosa e' arrivato a chi ha ordinato: le buste di consegna o di ritorno.
local function deliveredItems(order)
    local out = {}
    for _, delivery in pairs(order.deliveries or {}) do
        for itemID, count in pairs(delivery.items or {}) do out[itemID] = (out[itemID] or 0) + count end
    end
    return out
end

-- Quello che e' partito e quello che e' arrivato, visti da me.
local function exchanged(order)
    if order.side == States.OUT then return order.materials, deliveredItems(order) end
    return order.shipped, order.arrived
end

-- Com'e' finita, e il colore. closedFrom e' lo stato da cui si e' chiuso; gli
-- ordini chiusi prima che ci fosse dicono solo "Closed".
function History.Outcome(order)
    if order.status == "cancelled" then return "Cancelled", Style.MUTED end
    -- Una busta tornata indietro senza che nessuno la aprisse (OrderStore:RecordBounce).
    if type(order.bounced) == "table" and next(order.bounced) then return "Came back unopened", Style.BAD end
    local from = order.closedFrom
    if order.side == States.OUT then
        if from == "delivered" then return order.partial and "Delivered in part" or "Delivered", Style.GOOD end
        if from == "returned" then return "Returned by the crafter", Style.BAD end
        if from == "sent" then return "Marked as received", Style.GOOD end
        if from == "declined" then return "Declined by the crafter", Style.BAD end
        return "Closed", Style.MUTED
    end
    if from == "shipped" then
        if order.handedOver then return "Handed over in a trade", Style.GOOD end
        local how = order.partial and "Delivered in part by mail" or "Delivered by mail"
        if order.recipient then return how .. " to " .. Style.MemberName(order.recipient), Style.GOOD end
        return how, Style.GOOD
    end
    if from == "declined" then return "You declined it", Style.MUTED end
    if from == "withdrawn" then return "They took the request back", Style.MUTED end
    if from == "returned" then return "Refused, materials sent back", Style.BAD end
    if from == "refused" then return "Refused", Style.BAD end
    return "Closed", Style.MUTED
end

-- "You asked Tizio" o "Tizio asked you".
function History.Who(order)
    if order.side == States.OUT then return "You asked " .. Style.MemberName(order.crafter) end
    return Style.MemberName(order.requester) .. " asked you"
end

local function createRow(parent, index)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW_HEIGHT)
    row:EnableMouse(true)
    row.highlight = row:CreateTexture(nil, "HIGHLIGHT")
    row.highlight:SetAllPoints()
    row.highlight:SetColorTexture(1, 1, 1, 0.04)
    row.separator = row:CreateTexture(nil, "BORDER")
    row.separator:SetPoint("BOTTOMLEFT", 4, 0)
    row.separator:SetPoint("BOTTOMRIGHT", -4, 0)
    row.separator:SetHeight(1)
    row.separator:SetColorTexture(1, 1, 1, 0.06)

    row.when = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.when:SetPoint("TOPRIGHT", -8, -6)
    row.when:SetJustifyH("RIGHT")
    row.title = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.title:SetPoint("TOPLEFT", 8, -5)
    row.title:SetPoint("RIGHT", row.when, "LEFT", -10, 0)
    row.title:SetJustifyH("LEFT")
    if row.title.SetWordWrap then row.title:SetWordWrap(false) end
    row.status = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.status:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -3)
    row.status:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    row.status:SetJustifyH("LEFT")
    if row.status.SetWordWrap then row.status:SetWordWrap(false) end

    row:SetScript("OnEnter", function(self) History:ShowTooltip(self) end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

-- Il pannello, costruito dentro parent come For others: sotto la barra del
-- titolo, fino in fondo, senza bottoni.
function History:BuildPanel(parent, width)
    if self.frame then return self.frame end
    local f = parent
    self.frame = f

    local header = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header:SetPoint("TOPLEFT", 14, -54)
    header:SetText("Closed orders")
    local note = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    note:SetPoint("TOPRIGHT", -14, -56)
    note:SetText(string.format("The last %d, the ones you asked for and the ones you crafted. Read only.",
        store().MAX_CLOSED))

    local listPanel = CreateFrame("Frame", nil, f, "BackdropTemplate")
    listPanel:SetPoint("TOPLEFT", 10, -74)
    listPanel:SetPoint("BOTTOMRIGHT", -10, 12)
    Style.Backdrop(listPanel, Style.COLOR_PANEL, Style.COLOR_BORDER)

    local scroll = CreateFrame("ScrollFrame", nil, listPanel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 4, -4)
    scroll:SetPoint("BOTTOMRIGHT", -26, 4)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize((width or 760) - 20 - 30, ROW_HEIGHT)
    scroll:SetScrollChild(content)
    f.content = content
    f.rows = {}

    f.empty = listPanel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    f.empty:SetPoint("CENTER")
    f.empty:SetWidth((width or 760) - 80)
    return f
end

-- Lo stato e gli oggetti in una riga: "Delivered  ·  Sent 60 Black Lotus  ·
-- Got 2 Flask of the Titans".
function History.Summary(order)
    local text, color = History.Outcome(order)
    local parts = { Style.ColorText(text, color) }
    local sent, got = exchanged(order)
    if sent and next(sent) then parts[#parts + 1] = "Sent " .. itemsText(sent) end
    if got and next(got) then parts[#parts + 1] = "Got " .. itemsText(got) end
    return table.concat(parts, Style.ColorText("  ·  ", Style.MUTED))
end

function History:Refresh()
    local f = self.frame
    if not (f and f:IsVisible()) then return end
    local orders = store():History()
    for i, order in ipairs(orders) do
        local row = f.rows[i] or createRow(f.content, i)
        f.rows[i] = row
        row.order = order
        row.title:SetText(string.format("%s  %s  %s", History.Who(order), Style.ColorText("·", Style.MUTED),
            linesText(order)))
        row.when:SetText(stamp(order.closedAt or order.updatedAt))
        row.status:SetText(History.Summary(order))
        row:Show()
    end
    for i = #orders + 1, #f.rows do f.rows[i]:Hide() end
    f.content:SetHeight(math.max(1, #orders * ROW_HEIGHT))
    if #orders == 0 then
        f.empty:SetText("No closed orders yet. An order shows up here once it is closed or cancelled.")
        f.empty:Show()
    else
        f.empty:Hide()
    end
end

local function addWrapped(text, color)
    color = color or { 0.85, 0.85, 0.85 }
    GameTooltip:AddLine(text, color[1], color[2], color[3], true)
end

function History:ShowTooltip(row)
    local order = row.order
    if not order then return end
    GameTooltip:SetOwner(row, "ANCHOR_CURSOR")
    GameTooltip:AddLine("Order " .. Addon.OrdersMailCodec.DisplayId(order.id))
    addWrapped(History.Who(order) .. ": " .. linesText(order), { 1, 1, 1 })
    local text, color = History.Outcome(order)
    addWrapped(text, color)
    if order.mode == "trade" then
        addWrapped("Delivery: in person, with a trade")
    elseif order.recipient then
        addWrapped("Delivery: by mail to " .. Style.MemberName(order.recipient))
    end
    local sent, got = exchanged(order)
    if sent and next(sent) then addWrapped("You sent: " .. itemsText(sent)) end
    if got and next(got) then addWrapped("You got: " .. itemsText(got)) end
    local supplies = {}
    for itemID in pairs(order.crafterSupplies or {}) do supplies[#supplies + 1] = itemName(itemID) end
    if #supplies > 0 then
        table.sort(supplies)
        addWrapped((order.side == States.OUT and "The crafter provided: " or "You provided: ")
            .. table.concat(supplies, ", "))
    end
    local history = order.history or {}
    if #history > 0 then
        GameTooltip:AddLine(" ")
        for i = math.max(1, #history - 9), #history do
            local entry = history[i]
            GameTooltip:AddDoubleLine(entry.what, stamp(entry.at), 0.85, 0.85, 0.85, 0.6, 0.6, 0.6)
        end
    end
    GameTooltip:Show()
end
