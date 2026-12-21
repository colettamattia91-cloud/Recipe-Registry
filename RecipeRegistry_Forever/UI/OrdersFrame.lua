local Addon = _G.RecipeRegistry

-- La finestra degli ordini: quelli che ho chiesto io (Sent), con lo stato scritto
-- come frase e le azioni che quello stato permette. I Ricevuti, il lato
-- dell'artigiano, arrivano con la lettura della cassetta.
--
-- Una finestra libera come la lista della spesa, per gli stessi motivi: la
-- finestra principale e' gia' fitta, e questa serve anche alla cassetta.
local OrdersFrame = Addon:NewModule("OrdersFrame", "AceEvent-3.0", "AceTimer-3.0")
Addon.OrdersFrame = OrdersFrame

local Style = Addon.Style
local States = Addon.OrderStates
local WIDTH, HEIGHT = 620, 430
local ROW_HEIGHT = 40
local VISIBLE_ROWS = 8

local function store() return Addon.OrderStore end

local function settings()
    local profile = Addon.db and Addon.db.profile
    if not profile then return nil end
    profile.orders = type(profile.orders) == "table" and profile.orders or {}
    return profile.orders
end

local function recipeLabel(recipeKey)
    local data = Addon.Data
    if not (data and data.GetRecipeDisplayInfo) then return tostring(recipeKey) end
    local ok, info = pcall(data.GetRecipeDisplayInfo, data, recipeKey)
    return ok and info and info.label or ("recipe " .. tostring(recipeKey))
end

local function linesText(order)
    local parts = {}
    for i, line in ipairs(order.lines) do
        parts[i] = string.format("%dx %s", line.qty, recipeLabel(line.recipeKey))
    end
    return table.concat(parts, ", ")
end

local function age(at)
    if not at then return "" end
    local seconds = math.max(0, ((_G.time and _G.time()) or os.time()) - at)
    if seconds < 60 then return "just now" end
    if seconds < 3600 then return string.format("%d min ago", math.floor(seconds / 60)) end
    if seconds < 86400 then return string.format("%d h ago", math.floor(seconds / 3600)) end
    return string.format("%d days ago", math.floor(seconds / 86400))
end

-- Lo stato, e quanto e' avanzata la spedizione: "Waiting to be sent: 1 of 2
-- mails sent".
local function statusText(order)
    local label = States.Label(order.side, order.status)
    if order.side ~= States.OUT then return label end
    local sent, total, waiting = 0, 0, false
    for _, job in ipairs(store():JobsFor(order.key)) do
        if job.envelopes then
            for _, envelope in ipairs(job.envelopes) do
                total = total + 1
                if envelope.sentAt then sent = sent + 1 end
            end
        elseif not job.sent then
            waiting = true
        end
    end
    if order.status == "queued" then
        if sent > 0 then return string.format("%s: %d of %d mails sent", label, sent, total) end
        return label .. " at the next mailbox"
    end
    if order.status == "onhold" and waiting then
        return label .. " (Send materials when the crafter says yes)"
    end
    return label
end

local STATUS_COLOR = {
    queued = Style.GOLD, onhold = Style.GOLD, sent = { 0.6, 0.8, 1 },
    delivered = Style.GOOD, returned = Style.BAD, closed = Style.MUTED, cancelled = Style.MUTED,
}

-- Le azioni di una riga: { text, tooltip, func }.
function OrdersFrame:ActionsFor(order)
    local actions = {}
    local S = store()
    if order.side == States.OUT then
        if order.status == "onhold" then
            actions[#actions + 1] = { text = "Send materials", width = 110,
                tooltip = "The materials leave from the next mailbox you open.",
                func = function() S:ReleaseMaterials(order.key) end }
        end
        if S:CanCancel(order) then
            actions[#actions + 1] = { text = "Cancel", width = 64,
                tooltip = "Nothing with items has left yet: the order is dropped from the queue.",
                func = function() S:Cancel(order.key) end }
        end
        if order.status == "sent" then
            actions[#actions + 1] = { text = "Received", width = 76,
                tooltip = "Mark it done yourself, for example after a trade.",
                func = function() S:Close(order.key, "Marked as received") end }
        elseif order.status == "delivered" or order.status == "returned" then
            actions[#actions + 1] = { text = "Close", width = 64, func = function() S:Close(order.key) end }
        end
    end
    return actions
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

    row.buttons = {}
    for i = 1, 2 do
        local button = Style.CreateButton(row, "", 70, 20)
        row.buttons[i] = button
    end
    row.title = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.title:SetPoint("TOPLEFT", 8, -5)
    row.title:SetJustifyH("LEFT")
    if row.title.SetWordWrap then row.title:SetWordWrap(false) end
    row.status = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.status:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -3)
    row.status:SetJustifyH("LEFT")
    if row.status.SetWordWrap then row.status:SetWordWrap(false) end

    row:SetScript("OnEnter", function(self) OrdersFrame:ShowOrderTooltip(self) end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

function OrdersFrame:CreateFrame()
    if self.frame then return self.frame end
    local f = Style.CreateWindow({
        name = "RecipeRegistryOrdersFrame", width = WIDTH, height = HEIGHT,
        title = "Craft orders",
        subtitle = "Recipe Registry - the orders you asked for by mail",
        settings = settings,
        onShow = function() OrdersFrame:Refresh() end,
    })
    self.frame = f

    local header = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header:SetPoint("TOPLEFT", 14, -54)
    header:SetText("Sent")

    f.showClosed = Style.CreateCheck(f, "Show closed", function() OrdersFrame:Refresh() end)
    f.showClosed:SetPoint("TOPRIGHT", -96, -48)

    local listPanel = CreateFrame("Frame", nil, f, "BackdropTemplate")
    listPanel:SetPoint("TOPLEFT", 10, -74)
    listPanel:SetPoint("TOPRIGHT", -10, -74)
    listPanel:SetHeight(VISIBLE_ROWS * ROW_HEIGHT + 8)
    Style.Backdrop(listPanel, Style.COLOR_PANEL, Style.COLOR_BORDER)

    local scroll = CreateFrame("ScrollFrame", nil, listPanel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 4, -4)
    scroll:SetPoint("BOTTOMRIGHT", -26, 4)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(WIDTH - 20 - 30, VISIBLE_ROWS * ROW_HEIGHT)
    scroll:SetScrollChild(content)
    f.content = content
    f.rows = {}

    f.empty = listPanel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    f.empty:SetPoint("CENTER")
    f.empty:SetText("No orders yet. Open a recipe and click Order next to a crafter.")

    f.footer = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.footer:SetPoint("BOTTOMLEFT", 14, 16)
    f.footer:SetPoint("RIGHT", f, "RIGHT", -14, 0)
    f.footer:SetJustifyH("LEFT")
    return f
end

function OrdersFrame:Show()
    self:CreateFrame():Show()
end

function OrdersFrame:Toggle()
    local f = self:CreateFrame()
    if f:IsShown() then f:Hide() else f:Show() end
end

function OrdersFrame:Refresh()
    local f = self.frame
    if not (f and f:IsShown()) then return end
    local orders = store():List(States.OUT, not f.showClosed:GetChecked())

    for i, order in ipairs(orders) do
        local row = f.rows[i] or createRow(f.content, i)
        f.rows[i] = row
        row.order = order
        row.title:SetText(string.format("%s  %s  %s", order.crafter, Style.ColorText("·", Style.MUTED), linesText(order)))
        local color = STATUS_COLOR[order.status] or Style.MUTED
        row.status:SetText(Style.ColorText(statusText(order), color) .. Style.ColorText("  ·  " .. age(order.updatedAt), Style.MUTED))

        local actions = self:ActionsFor(order)
        local right = -6
        for b, button in ipairs(row.buttons) do
            local action = actions[b]
            button:ClearAllPoints()
            if action then
                button:SetText(action.text)
                button:SetWidth(action.width or 70)
                button:SetPoint("RIGHT", right, 0)
                right = right - (action.width or 70) - 6
                button:SetScript("OnClick", action.func)
                if action.tooltip then Style.Tooltip(button, action.text, action.tooltip)
                else button:SetScript("OnEnter", nil); button:SetScript("OnLeave", nil) end
                button:Show()
            else
                button:Hide()
            end
        end
        row.title:SetPoint("RIGHT", row, "RIGHT", right - 6, 0)
        row.status:SetPoint("RIGHT", row, "RIGHT", right - 6, 0)
        row:Show()
    end
    for i = #orders + 1, #f.rows do f.rows[i]:Hide() end
    f.content:SetHeight(math.max(1, #orders * ROW_HEIGHT))
    if #orders == 0 then f.empty:Show() else f.empty:Hide() end

    local pending = #store():PendingJobs()
    if pending > 0 then
        f.footer:SetText(string.format("%d to send: open a mailbox and click Send.", pending))
    else
        f.footer:SetText(Style.ColorText("Nothing waiting to be sent.", Style.MUTED))
    end
end

function OrdersFrame:ShowOrderTooltip(row)
    local order = row.order
    if not order then return end
    GameTooltip:SetOwner(row, "ANCHOR_CURSOR")
    GameTooltip:AddLine(string.format("Order %s", order.id))
    GameTooltip:AddLine(linesText(order), 1, 1, 1, true)
    local supplies = {}
    for itemID in pairs(order.crafterSupplies or {}) do
        supplies[#supplies + 1] = Addon.ShoppingList.ItemName(itemID) or ("item " .. itemID)
    end
    if #supplies > 0 then
        table.sort(supplies)
        GameTooltip:AddLine("The crafter provides: " .. table.concat(supplies, ", "), 0.85, 0.85, 0.85, true)
    end
    GameTooltip:AddLine(" ")
    for i = math.max(1, #order.history - 5), #order.history do
        local entry = order.history[i]
        GameTooltip:AddDoubleLine(entry.what, age(entry.at), 0.85, 0.85, 0.85, 0.6, 0.6, 0.6)
    end
    GameTooltip:Show()
end

function OrdersFrame:OnEnable()
    self:RegisterMessage(Addon.OrderStore.CHANGED_MESSAGE, "OnChanged")
    self:RegisterMessage(Addon.MailSend.CHANGED_MESSAGE, "OnChanged")
end

function OrdersFrame:OnChanged()
    if self.refreshTimer then return end
    self.refreshTimer = self:ScheduleTimer(function()
        self.refreshTimer = nil
        self:Refresh()
    end, 0.05)
end
