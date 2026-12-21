local Addon = _G.RecipeRegistry

-- La finestrella che si apre con la cassetta, quando ci sono ordini da spedire
-- o quando nella cassetta ne e' arrivato uno.
--
-- Libera, come la lista della spesa: TSM sposta la finestra della posta di
-- Blizzard fuori dallo schermo e mostra la sua, e una finestrella agganciata a
-- quella di Blizzard sparirebbe con lei. Dice cosa parte, per chi, e perche' la
-- coda si e' fermata; il bottone Send la fa partire (Orders/MailSend.lua).
local OrdersMailWindow = Addon:NewModule("OrdersMailWindow", "AceEvent-3.0", "AceTimer-3.0")
Addon.OrdersMailWindow = OrdersMailWindow

local Style = Addon.Style
local WIDTH, HEIGHT = 360, 250
local VISIBLE_JOBS = 6

local function store() return Addon.OrderStore end
local function sender() return Addon.MailSend end

local function settings()
    local profile = Addon.db and Addon.db.profile
    if not profile then return nil end
    profile.orders = type(profile.orders) == "table" and profile.orders or {}
    return profile.orders
end

local function windowSettings()
    local orders = settings()
    if not orders then return nil end
    orders.mailWindow = type(orders.mailWindow) == "table" and orders.mailWindow or {}
    return orders.mailWindow
end

local function recipeLabel(recipeKey)
    local data = Addon.Data
    if not (data and data.GetRecipeDisplayInfo) then return tostring(recipeKey) end
    local ok, info = pcall(data.GetRecipeDisplayInfo, data, recipeKey)
    return ok and info and info.label or ("recipe " .. tostring(recipeKey))
end

-- "Tizio Rossi: materials for 2x Flask of the Titans"
local function describeJob(job)
    local order = store():GetOrder(job.orderKey)
    if not order then return job.to end
    local what
    if #order.lines == 1 then
        what = string.format("%dx %s", order.lines[1].qty, recipeLabel(order.lines[1].recipeKey))
    else
        what = string.format("%d recipes", #order.lines)
    end
    local kinds = { req = "request for", mat = "materials for", dlv = "delivery of", ret = "return of" }
    return string.format("%s: %s %s", job.to, kinds[job.kind] or job.kind, what)
end

function OrdersMailWindow:CreateFrame()
    if self.frame then return self.frame end
    local f = Style.CreateWindow({
        name = "RecipeRegistryOrdersMailWindow", width = WIDTH, height = HEIGHT,
        title = "Craft orders at the mailbox",
        settings = windowSettings,
        onShow = function() OrdersMailWindow:Refresh() end,
    })
    self.frame = f

    f.lines = {}
    for i = 1, VISIBLE_JOBS + 1 do
        local line = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        line:SetPoint("TOPLEFT", 14, -36 - (i - 1) * 16)
        line:SetPoint("RIGHT", f, "RIGHT", -14, 0)
        line:SetJustifyH("LEFT")
        if line.SetWordWrap then line:SetWordWrap(false) end
        f.lines[i] = line
    end

    f.received = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.received:SetPoint("BOTTOMLEFT", 14, 86)
    f.received:SetPoint("RIGHT", f, "RIGHT", -14, 0)
    f.received:SetJustifyH("LEFT")

    f.status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.status:SetPoint("BOTTOMLEFT", 14, 66)
    f.status:SetPoint("RIGHT", f, "RIGHT", -14, 0)
    f.status:SetJustifyH("LEFT")
    f.status:SetJustifyV("BOTTOM")

    f.sendOnOpen = Style.CreateCheck(f, "Send as soon as I open a mailbox", function(self)
        local orders = settings()
        if orders then orders.sendOnOpen = self:GetChecked() and true or false end
    end)
    f.sendOnOpen:SetPoint("BOTTOMLEFT", 10, 36)
    Style.Tooltip(f.sendOnOpen, "Send on open",
        "The queue leaves as soon as a mailbox opens, without clicking Send. Mail can't be recalled.")

    f.send = Style.CreateButton(f, "Send", 80, 22)
    f.send:SetPoint("BOTTOMRIGHT", -12, 10)
    f.send:SetScript("OnClick", function()
        if sender():IsRunning() then sender():Stop("stopped") else sender():Start() end
    end)

    f.orders = Style.CreateButton(f, "Orders", 70, 22)
    f.orders:SetPoint("RIGHT", f.send, "LEFT", -6, 0)
    f.orders:SetScript("OnClick", function()
        if Addon.OrdersFrame then Addon.OrdersFrame:Show((OrdersMailWindow.received or 0) > 0 and "in" or nil) end
    end)
    Style.Tooltip(f.orders, "Open the craft orders window")
    return f
end

function OrdersMailWindow:Show()
    self:CreateFrame():Show()
    self:Refresh()
end

function OrdersMailWindow:Hide()
    if self.frame then self.frame:Hide() end
end

function OrdersMailWindow:Refresh()
    local f = self.frame
    if not (f and f:IsShown()) then return end
    local jobs = store():PendingJobs()
    for i, line in ipairs(f.lines) do
        if i <= VISIBLE_JOBS and jobs[i] then
            line:SetText(describeJob(jobs[i]))
        elseif i == VISIBLE_JOBS + 1 and #jobs > VISIBLE_JOBS then
            line:SetText(Style.ColorText(string.format("and %d more", #jobs - VISIBLE_JOBS), Style.MUTED))
        else
            line:SetText("")
        end
    end
    if #jobs == 0 then
        f.lines[1]:SetText(Style.ColorText("Nothing to send.", Style.MUTED))
    end
    local received = self.received or 0
    if received > 0 then
        f.received:SetText(Style.ColorText(received == 1 and "1 mail for an order you craft arrived: see Orders."
            or string.format("%d mails for orders you craft arrived: see Orders.", received), Style.GOLD))
    else
        f.received:SetText("")
    end

    local progress = sender():GetProgress()
    local text = ""
    if progress.running and progress.confirming then
        text = Style.ColorText("The game asks you to confirm this mail: answer its window.", Style.GOLD)
    elseif progress.running then
        if progress.batch and progress.of then
            text = string.format("Sending to %s: mail %d of %d...", tostring(progress.to), progress.batch, progress.of)
        else
            text = string.format("Sending to %s...", tostring(progress.to or "?"))
        end
    elseif progress.done and progress.reason == "done" then
        text = Style.ColorText(string.format("Sent %d mail(s).", progress.sent or 0), Style.GOOD)
    elseif progress.done and progress.reason and progress.reason ~= "nothing" then
        local reason = sender().REASONS[progress.reason] or tostring(progress.reason)
        if progress.reason == "missing" and type(progress.detail) == "table" then
            local parts = {}
            for itemID, count in pairs(progress.detail) do
                parts[#parts + 1] = string.format("%d %s", count, Addon.ShoppingList.ItemName(itemID) or ("item " .. itemID))
            end
            table.sort(parts)
            reason = reason .. " Missing: " .. table.concat(parts, ", ") .. "."
        elseif progress.reason == "recipient" and progress.detail then
            reason = reason .. " (" .. tostring(progress.detail) .. ")"
        end
        text = Style.ColorText(reason, Style.BAD)
    elseif not sender():IsMailboxOpen() then
        text = Style.ColorText("Open a mailbox to send.", Style.MUTED)
    end
    f.status:SetText(text)

    local orders = settings() or {}
    f.sendOnOpen:SetChecked(orders.sendOnOpen == true)
    if sender():IsRunning() then
        f.send:SetText("Stop")
        f.send:Enable()
    else
        f.send:SetText("Send")
        if #jobs > 0 and sender():IsMailboxOpen() then f.send:Enable() else f.send:Disable() end
    end
end

-- ---------------------------------------------------------------- eventi

function OrdersMailWindow:OnEnable()
    pcall(self.RegisterEvent, self, "MAIL_SHOW", "OnMailShow")
    pcall(self.RegisterEvent, self, "MAIL_CLOSED", "OnMailClosed")
    self:RegisterMessage(Addon.MailSend.CHANGED_MESSAGE, "OnChanged")
    self:RegisterMessage(Addon.OrderStore.CHANGED_MESSAGE, "OnChanged")
    self:RegisterMessage(Addon.MailScan.SCANNED_MESSAGE, "OnScanned")
end

function OrdersMailWindow:OnScanned(_, events)
    local incoming = 0
    for _, event in ipairs(events or {}) do
        if Addon.MailScan.IsIncoming(event) then incoming = incoming + 1 end
    end
    if incoming == 0 then return end
    self.received = (self.received or 0) + incoming
    local orders = settings() or {}
    if orders.openAtMailbox ~= false and sender():IsMailboxOpen() and not (self.frame and self.frame:IsShown()) then
        self.openedByMailbox = true
        self:Show()
    else
        self:Refresh()
    end
end

function OrdersMailWindow:OnMailShow()
    self.received = 0
    local orders = settings() or {}
    if orders.openAtMailbox ~= false and #store():PendingJobs() > 0 then
        self.openedByMailbox = true
        self:Show()
    end
end

function OrdersMailWindow:OnMailClosed()
    if self.openedByMailbox then self:Hide() end
    self.openedByMailbox = false
    self:Refresh()
end

function OrdersMailWindow:OnChanged()
    if self.refreshTimer then return end
    self.refreshTimer = self:ScheduleTimer(function()
        self.refreshTimer = nil
        self:Refresh()
    end, 0.05)
end
