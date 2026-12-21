local Addon = _G.RecipeRegistry

-- La finestra degli ordini, in due schede: quelli che ho chiesto io (Sent) e
-- quelli che mi sono arrivati per posta (Received). Ogni riga ha lo stato
-- scritto come frase e le azioni che quello stato permette.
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
local MAX_ACTIONS = 3
local CONFIRM_SECONDS = 4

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

local function itemName(itemID)
    return Addon.ShoppingList and Addon.ShoppingList.ItemName(itemID) or ("item " .. tostring(itemID))
end

local function hasUnsentJob(order)
    for _, job in ipairs(store():JobsFor(order.key)) do
        if not job.sent then return true end
    end
    return false
end

local function isWorking(order)
    return order.status == "received" or order.status == "materials" or order.status == "crafting"
end

-- Il lato dell'artigiano: a che punto sono i materiali. Il secondo valore, se
-- c'e', e' il colore che prende il posto di quello dello stato.
local function incomingStatusText(order)
    local label = States.Label(order.side, order.status)
    if order.warning and isWorking(order) then
        return label .. ": a mail did not hold what it promised", Style.BAD
    end
    if order.status == "received" then
        local of, seen = tonumber(order.of) or 0, 0
        for n = 1, of do
            if order.batches[n] then seen = seen + 1 end
        end
        if of > 0 then return string.format("%s: %d of %d mails with materials", label, seen, of) end
        if order.materialsMode == "l" then return label .. ": the materials come when you say yes" end
        return label .. ": you provide all the materials"
    end
    if order.status == "refused" and hasUnsentJob(order) then
        return label .. ": it goes back from the next mailbox you open"
    end
    return label
end

-- Lo stato, e quanto e' avanzata la spedizione: "Waiting to be sent: 1 of 2
-- mails sent".
local function statusText(order)
    if order.side ~= States.OUT then return incomingStatusText(order) end
    local label = States.Label(order.side, order.status)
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
    out = {
        queued = Style.GOLD, onhold = Style.GOLD, sent = { 0.6, 0.8, 1 },
        delivered = Style.GOOD, returned = Style.BAD, closed = Style.MUTED, cancelled = Style.MUTED,
    },
    ["in"] = {
        received = Style.GOLD, materials = Style.GOOD, crafting = { 0.6, 0.8, 1 }, shipped = Style.GOOD,
        refused = Style.BAD, returned = Style.MUTED, closed = Style.MUTED,
    },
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
        return actions
    end

    local working = isWorking(order)
    if order.warning and working then
        actions[#actions + 1] = { text = "Accept", width = 64,
            tooltip = "Go ahead with what arrived. The tooltip of the row says what is different.",
            func = function() S:AcceptMaterials(order.key) end }
    end
    if working then
        actions[#actions + 1] = { text = "Refuse", width = 64, confirm = true,
            tooltip = "Mails back what arrived, with a line saying you can't craft it. Take the materials from the mailbox first: they leave from your bags.",
            func = function() S:Refuse(order.key) end }
        actions[#actions + 1] = { text = "Done", width = 56,
            tooltip = "Mark it done yourself, for example after handing it over with a trade.",
            func = function() S:Close(order.key, "Marked as done") end }
    elseif order.status == "returned" or order.status == "shipped" then
        actions[#actions + 1] = { text = "Close", width = 64, func = function() S:Close(order.key) end }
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
    for i = 1, MAX_ACTIONS do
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
        subtitle = "Recipe Registry - craft orders by mail",
        settings = settings,
        onShow = function() OrdersFrame:Refresh() end,
    })
    self.frame = f
    self.side = self.side or States.OUT

    f.tabs = {}
    local previous
    for _, side in ipairs({ States.OUT, States.IN }) do
        local tab = Style.CreateButton(f, "", 110, 22)
        if previous then tab:SetPoint("LEFT", previous, "RIGHT", 6, 0) else tab:SetPoint("TOPLEFT", 12, -48) end
        tab:SetScript("OnClick", function()
            OrdersFrame.side = side
            OrdersFrame.armed = nil
            OrdersFrame:Refresh()
        end)
        f.tabs[side] = tab
        previous = tab
    end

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
    f.empty:SetWidth(WIDTH - 80)

    f.footer = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.footer:SetPoint("BOTTOMLEFT", 14, 16)
    f.footer:SetPoint("RIGHT", f, "RIGHT", -14, 0)
    f.footer:SetJustifyH("LEFT")
    return f
end

-- side: "out" o "in"; senza, resta la scheda di prima.
function OrdersFrame:Show(side)
    if side then self.side = side end
    local f = self:CreateFrame()
    f:Show()
    self:Refresh()
end

function OrdersFrame:Toggle()
    local f = self:CreateFrame()
    if f:IsShown() then f:Hide() else f:Show() end
end

local function clock()
    return (_G.GetTime and _G.GetTime()) or os.time()
end

-- Rifiutare manda indietro una busta: il primo clic chiede conferma.
function OrdersFrame:IsArmed(order, action)
    local armed = self.armed
    return armed and armed.key == order.key and armed.text == action.text and clock() - armed.at <= CONFIRM_SECONDS
end

function OrdersFrame:RunAction(order, action)
    if action.confirm and not self:IsArmed(order, action) then
        self.armed = { key = order.key, text = action.text, at = clock() }
        if self.ScheduleTimer then
            self:ScheduleTimer(function() self.armed = nil; self:Refresh() end, CONFIRM_SECONDS + 0.1)
        end
        self:Refresh()
        return
    end
    self.armed = nil
    action.func()
end

function OrdersFrame:Refresh()
    local f = self.frame
    if not (f and f:IsShown()) then return end
    local S = store()
    local side = self.side or States.OUT
    for tabSide, tab in pairs(f.tabs) do
        local open = #S:List(tabSide, true)
        local name = tabSide == States.OUT and "Sent" or "Received"
        tab:SetText(open > 0 and string.format("%s (%d)", name, open) or name)
        Style.SetSelected(tab, tabSide == side)
    end
    local orders = S:List(side, not f.showClosed:GetChecked())

    for i, order in ipairs(orders) do
        local row = f.rows[i] or createRow(f.content, i)
        f.rows[i] = row
        row.order = order
        local who = side == States.OUT and order.crafter or order.requester
        row.title:SetText(string.format("%s  %s  %s", tostring(who), Style.ColorText("·", Style.MUTED), linesText(order)))
        local text, override = statusText(order)
        local color = override or (STATUS_COLOR[order.side] or {})[order.status] or Style.MUTED
        row.status:SetText(Style.ColorText(text, color) .. Style.ColorText("  ·  " .. age(order.updatedAt), Style.MUTED))

        local actions = self:ActionsFor(order)
        local right = -6
        for b, button in ipairs(row.buttons) do
            local action = actions[b]
            button:ClearAllPoints()
            if action then
                button:SetText(self:IsArmed(order, action) and "Sure?" or action.text)
                button:SetWidth(action.width or 70)
                button:SetPoint("RIGHT", right, 0)
                right = right - (action.width or 70) - 6
                button:SetScript("OnClick", function() OrdersFrame:RunAction(order, action) end)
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
    if #orders == 0 then
        f.empty:SetText(side == States.OUT
            and "No orders yet. Open a recipe and click Order next to a crafter."
            or "No orders received. They show up here when you open a mailbox that has one.")
        f.empty:Show()
    else
        f.empty:Hide()
    end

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
        supplies[#supplies + 1] = itemName(itemID)
    end
    if #supplies > 0 then
        table.sort(supplies)
        local who = order.side == States.OUT and "The crafter provides: " or "You provide: "
        GameTooltip:AddLine(who .. table.concat(supplies, ", "), 0.85, 0.85, 0.85, true)
    end
    if order.side == States.IN and next(order.arrived or {}) then
        local arrived = {}
        for itemID, count in pairs(order.arrived) do
            arrived[#arrived + 1] = string.format("%dx %s", count, itemName(itemID))
        end
        table.sort(arrived)
        GameTooltip:AddLine("Arrived: " .. table.concat(arrived, ", "), 0.85, 0.85, 0.85, true)
    end
    if order.warning then
        local diff = {}
        for itemID, delta in pairs(order.warning.diff or {}) do
            diff[#diff + 1] = string.format("%s %d %s", delta < 0 and "missing" or "extra", math.abs(delta), itemName(itemID))
        end
        table.sort(diff)
        GameTooltip:AddLine(string.format("Mail %d: %s", order.warning.batch or 0, table.concat(diff, ", ")),
            Style.BAD[1], Style.BAD[2], Style.BAD[3], true)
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
