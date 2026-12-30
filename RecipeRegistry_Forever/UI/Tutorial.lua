local ADDON_FOLDER = ...
local Addon = _G.RecipeRegistry

-- Il tutorial: fumetti con la freccia sul bottone giusto (l'utente, 29/12).
--
-- Due, perche' servono a persone diverse. "base" e' un giro in fila, alla prima
-- apertura della finestra di chi installa l'addon la prima volta. Quello degli
-- ordini vale per tutti e non e' una fila: ogni fumetto esce da solo la prima
-- volta che serve, e fatta la cosa non torna. Il "?" della finestra principale
-- li ripassa tutti e due, e li' anche gli ordini sono in fila.
--
-- Mai in combattimento, mai due insieme (il fumetto e' uno solo). Cosa e' gia'
-- stato visto e' dell'account, non del personaggio.
--
-- Non HelpTip di Blizzard, che ha la stessa forma: i suoi fumetti sono un
-- mucchio condiviso con il resto dell'interfaccia, e prenderne uno da un addon
-- lascia la nostra traccia su quello che il gioco riusa dopo. E con il gamepad
-- non si mostrano.
local Tutorial = Addon:NewModule("Tutorial", "AceEvent-3.0", "AceTimer-3.0")
Addon.Tutorial = Tutorial

local Style = Addon.Style

local WIDTH = 250
local PAD = 12
local GAP = 12
local ARROW_LONG, ARROW_SHORT = 20, 10
local BUTTON_HEIGHT = 20
local BG = { 0.10, 0.09, 0.07, 1 }
local BORDER = { 1, 0.82, 0, 1 }
local ARROW_TEXTURE = "Interface\\AddOns\\" .. (ADDON_FOLDER or "RecipeRegistry_Forever") .. "\\UI\\Assets\\tip-arrow"
-- Le finestre si ridisegnano a raffica: si guarda una volta sola, dopo.
local DELAY = 0.1

-- ---------------------------------------------------------------- cosa si vede

local function visible(frame)
    return frame ~= nil and frame:IsVisible() == true
end

-- Una riga scorsa fuori dal suo riquadro risulta visibile lo stesso.
local function inside(frame, area)
    local _, y = frame:GetCenter()
    local top, bottom = area:GetTop(), area:GetBottom()
    if not (y and top and bottom) then return true end
    return y <= top and y >= bottom
end

local function main() return Addon.UI and Addon.UI.frame end
local function craftList() return Addon.ShoppingListFrame and Addon.ShoppingListFrame.frame end

local function showRecipes()
    if Addon.UI:GetMainView() ~= "recipes" then Addon.UI:SetMainView("recipes") end
end

-- Il bottone Order del primo compagno che si vede nei dettagli.
local function orderButton()
    local f = main()
    if not (visible(f) and visible(f.detailClip)) then return nil end
    for _, line in ipairs(f.detailLines) do
        local button = line.orderButton
        if line.memberKey and not line.isSelf and visible(button) and inside(button, f.detailClip) then return button end
    end
    return nil
end

-- La prima riga della Craft list il cui bottone fa quella cosa, adesso.
local function rowButton(kind)
    local f = craftList()
    if not visible(f) then return nil end
    for _, row in ipairs(f.recipeScroll.rows or {}) do
        local action = row.guildAction
        if action and action.kind == kind and action.enabled and visible(row.send) and inside(row.send, f.recipeScroll) then
            return row.send
        end
    end
    return nil
end

-- Il Craft di un ordine preso; da un'altra scheda, la scheda dove sta.
local function craftButton()
    local f = craftList()
    if not visible(f) then return nil end
    local orders = Addon.OrdersFrame
    if Addon.ShoppingListFrame.tab == "others" then
        for _, row in ipairs(orders.frame and orders.frame.rows or {}) do
            if visible(row.craft) and inside(row.craft, orders.frame.scroll) then return row.craft end
        end
        return nil
    end
    for _, order in ipairs(Addon.OrderStore:List(Addon.OrderStates.IN, true)) do
        if orders.IsWorking(order) then return f.tabs.others end
    end
    return nil
end

-- ---------------------------------------------------------------- i fumetti

-- window: la finestra in cui sta. target: dove punta in un giro. live: dove
-- punta adesso, o nil se non e' il momento; un giro la preferisce a target.
-- before: cosa aprire prima, in un giro. available: se c'e' ancora. sides: da
-- che parte metterlo, in ordine; il primo che sta nello schermo.
local BESIDE = { "RIGHT", "LEFT", "TOP", "BOTTOM" }
local ABOVE = { "TOP", "BOTTOM", "LEFT", "RIGHT" }
local BELOW = { "BOTTOM", "TOP", "LEFT", "RIGHT" }

local STEPS = {
    professions = { window = main, target = main, center = true, before = showRecipes,
        text = "Open each of your professions once: your recipes are added and shared with the guild." },
    search = { window = main, before = showRecipes, sides = BESIDE,
        target = function() return main().searchBox end,
        text = "Type the name of a recipe. With + Materials on, type a material you have and see what it makes." },
    crafters = { window = main, before = showRecipes, sides = { "LEFT", "RIGHT", "TOP", "BOTTOM" },
        target = function() return main().right end,
        text = "Pick a recipe and here is who can craft it, online first. Ask sends them a whisper." },
    favorites = { window = main, before = showRecipes, sides = BELOW,
        target = function() return main().detailFavoriteButton end,
        text = "Star the crafts you look for most: they are all under Favorites, on the left." },
    collection = { window = main, sides = BELOW,
        available = function() return Addon.UI:IsMainTabEnabled("collection") end,
        target = function() return main().mainTabs.collection end,
        text = "The recipes you're still missing, and where to get them." },

    order = { window = main, before = showRecipes, live = orderButton, sides = { "RIGHT", "TOP", "BOTTOM", "LEFT" },
        target = function() return main().right end, targetSides = { "LEFT", "RIGHT", "TOP", "BOTTOM" },
        text = "Want this made? Click Order next to a crafter. It works with everyone listed here, even without "
            .. "the latest version of the addon." },
    request = { window = craftList, live = function() return rowButton("ask") end, sides = ABOVE,
        before = function() Addon.ShoppingListFrame:Show("mine") end,
        target = function() return craftList().recipeScroll end,
        text = "While the crafter is online, Request sends them everything you want from them. When you meet, "
            .. "open a trade: your materials go in by themselves." },
    send = { window = craftList, live = function() return rowButton("send") end, sides = ABOVE,
        before = function() Addon.ShoppingListFrame:Show("mine") end,
        target = function() return craftList().recipeScroll end,
        text = "At a mailbox, Send mails the request and the materials together. The crafter doesn't have to be online." },
    craft = { window = craftList, live = craftButton, sides = BELOW,
        before = function() Addon.ShoppingListFrame:Show("others") end,
        target = function() return craftList().tabs.others end,
        text = "Orders from guildmates wait here, in For others. Click Craft when you have the materials. When you "
            .. "trade, the finished items go in by themselves." },
}

local TOURS = {
    base = { "professions", "search", "crafters", "favorites", "collection" },
    orders = { "order", "request", "send", "craft" },
}
local HINTS = TOURS.orders

-- ---------------------------------------------------------------- cosa e' gia' visto

-- saved.fresh lo mette Data:OnInitialize, quando i dati salvati non c'erano.
local function saved()
    local global = Addon.db and Addon.db.global
    if not global then return nil end
    if type(global.tutorial) ~= "table" then global.tutorial = {} end
    if type(global.tutorial.seen) ~= "table" then global.tutorial.seen = {} end
    return global.tutorial
end

function Tutorial:Seen(name)
    local data = saved()
    return data == nil or data.seen[name] == true
end

function Tutorial:MarkSeen(name)
    local data = saved()
    if data then data.seen[name] = true end
end

-- Il giro di base: solo a chi ha installato l'addon adesso.
function Tutorial:BaseDue()
    local data = saved()
    return data ~= nil and data.fresh == true and not data.seen.base
end

function Tutorial:HasWork()
    if self.tour or self:BaseDue() then return true end
    for _, name in ipairs(HINTS) do
        if not self:Seen(name) then return true end
    end
    return false
end

-- ---------------------------------------------------------------- il fumetto

local ARROW = {
    -- side: dove sta il fumetto. La texture punta in su; gli otto numeri la girano.
    RIGHT = { point = "LEFT", to = "RIGHT", x = GAP, y = 0, arrow = "RIGHT", edge = "LEFT", ax = 1, ay = 0,
        coords = { 1, 0, 0, 0, 1, 1, 0, 1 } },
    LEFT = { point = "RIGHT", to = "LEFT", x = -GAP, y = 0, arrow = "LEFT", edge = "RIGHT", ax = -1, ay = 0,
        coords = { 0, 1, 1, 1, 0, 0, 1, 0 } },
    BOTTOM = { point = "TOP", to = "BOTTOM", x = 0, y = -GAP, arrow = "BOTTOM", edge = "TOP", ax = 0, ay = -1, flat = true,
        coords = { 0, 0, 0, 1, 1, 0, 1, 1 } },
    TOP = { point = "BOTTOM", to = "TOP", x = 0, y = GAP, arrow = "TOP", edge = "BOTTOM", ax = 0, ay = 1, flat = true,
        coords = { 0, 1, 0, 0, 1, 1, 1, 0 } },
}

-- Da che parte del bersaglio, e di quanto spostarlo perche' stia nello schermo
-- (la freccia resta sul bersaglio). Tutto nella stessa scala, dall'angolo in
-- basso a sinistra.
function Tutorial.Placement(left, bottom, width, height, screenWidth, screenHeight, tipWidth, tipHeight, sides)
    local fits = {
        RIGHT = left + width + GAP + tipWidth <= screenWidth,
        LEFT = left - GAP - tipWidth >= 0,
        TOP = bottom + height + GAP + tipHeight <= screenHeight,
        BOTTOM = bottom - GAP - tipHeight >= 0,
    }
    local side = sides[1]
    for _, candidate in ipairs(sides) do
        if fits[candidate] then side = candidate break end
    end
    local middle, half, limit = bottom + height / 2, tipHeight / 2, screenHeight
    if ARROW[side].flat then middle, half, limit = left + width / 2, tipWidth / 2, screenWidth end
    local shift = 0
    if middle - half < 0 then shift = half - middle
    elseif middle + half > limit then shift = limit - middle - half end
    local most = math.max(0, half - ARROW_LONG)
    return side, math.max(-most, math.min(most, shift))
end

function Tutorial:CreateBubble()
    if self.bubble then return self.bubble end
    local f = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    self.bubble = f
    f:SetSize(WIDTH, 80)
    f:EnableMouse(true)
    Style.Backdrop(f, BG, BORDER)
    f:Hide()

    f.arrow = f:CreateTexture(nil, "OVERLAY")
    f.arrow:SetTexture(ARROW_TEXTURE)
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.text:SetPoint("TOPLEFT", PAD, -PAD)
    f.text:SetWidth(WIDTH - 2 * PAD)
    f.text:SetJustifyH("LEFT")

    f.next = Style.CreateButton(f, "Got it", 64, BUTTON_HEIGHT)
    f.next:SetPoint("BOTTOMRIGHT", -PAD, PAD - 2)
    f.next:SetScript("OnClick", function() Tutorial:Next() end)
    f.skip = Style.CreateButton(f, "Skip", 48, BUTTON_HEIGHT)
    f.skip:SetPoint("BOTTOMLEFT", PAD, PAD - 2)
    f.skip:SetScript("OnClick", function() Tutorial:EndTour(false) end)
    f.count = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.count:SetPoint("BOTTOM", 0, PAD + 3)

    -- Chiusa la finestra che lo tiene: alla prossima si guarda da capo se serve
    -- ancora. Un ripasso chiesto dal "?" finisce li'.
    f:SetScript("OnHide", function()
        if not f:IsShown() then return end
        f:Hide()
        if self.tour and self.tour.replay then self.tour = nil end
    end)
    return f
end

function Tutorial:HideBubble()
    self.current = nil
    if self.bubble then self.bubble:Hide() end
end

function Tutorial:Place(f, window, target, sides)
    f:ClearAllPoints()
    f.arrow:ClearAllPoints()
    if not sides then
        f:SetPoint("CENTER", window, "CENTER", 0, 0)
        f.arrow:Hide()
        return
    end
    local side, shift = sides[1], 0
    local left, bottom, width, height = target:GetRect()
    if left then
        local scale = UIParent:GetEffectiveScale() / window:GetEffectiveScale()
        side, shift = Tutorial.Placement(left, bottom, width, height, UIParent:GetWidth() * scale,
            UIParent:GetHeight() * scale, WIDTH, f:GetHeight(), sides)
    end
    local at = ARROW[side]
    local shiftX, shiftY = at.flat and shift or 0, at.flat and 0 or shift
    f:SetPoint(at.point, target, at.to, at.x + shiftX, at.y + shiftY)
    f.arrow:SetSize(at.flat and ARROW_LONG or ARROW_SHORT, at.flat and ARROW_SHORT or ARROW_LONG)
    f.arrow:SetTexCoord(unpack(at.coords))
    f.arrow:SetPoint(at.arrow, f, at.edge, at.ax - shiftX, at.ay - shiftY)
    f.arrow:Show()
end

-- A che punto e' il giro, contando solo i fumetti che ci sono: "2 of 5".
local function progress(tour)
    local at, total = 0, 0
    for index, name in ipairs(TOURS[tour.key]) do
        if not STEPS[name].available or STEPS[name].available() then
            total = total + 1
            if index <= tour.index then at = at + 1 end
        end
    end
    return at, total
end

function Tutorial:ShowBubble(name, window, target, sides, tour)
    local f = self:CreateBubble()
    if f.window ~= window then
        f.window = window
        f:SetParent(window)
        -- Sopra le finestre, sotto la finestrella delle richieste e i menu.
        f:SetFrameStrata("HIGH")
    end
    self.current = name
    f.text:SetText(STEPS[name].text)
    local at, total = 0, 0
    if tour then at, total = progress(tour) end
    f.next:SetText(at < total and "Next" or "Got it")
    f.count:SetText(tour and string.format("%d of %d", at, total) or "")
    if at < total then f.skip:Show() else f.skip:Hide() end
    f:SetHeight(PAD + math.ceil(f.text:GetStringHeight() or 24) + 10 + BUTTON_HEIGHT + PAD - 2)
    self:Place(f, window, target, sides)
    f:Show()
end

-- ---------------------------------------------------------------- quando

-- Lo chiamano le finestre quando si ridisegnano. Visto tutto, non fa niente.
function Tutorial:Check()
    if self.pending or not self:HasWork() then return end
    self.pending = true
    self:ScheduleTimer("Run", DELAY)
end

function Tutorial:Run()
    self.pending = nil
    if self.combat then return self:HideBubble() end
    if not self.tour and self:BaseDue() and visible(main()) then self.tour = { key = "base", index = 1 } end
    local tour = self.tour
    if tour then
        local name = TOURS[tour.key][tour.index]
        local step = STEPS[name]
        local window = step.window()
        if visible(window) then
            local target, sides = step.live and step.live(), step.sides
            if not target then target, sides = step.target(), step.targetSides or step.sides end
            if visible(target) then return self:ShowBubble(name, window, target, sides, tour) end
            return self:HideBubble()
        end
        -- Un ripasso con la finestra chiusa e' finito; il primo giro la aspetta.
        if tour.replay then self.tour = nil end
    end
    for _, name in ipairs(HINTS) do
        local step = STEPS[name]
        local target = not self:Seen(name) and step.live()
        if target then return self:ShowBubble(name, step.window(), target, step.sides) end
    end
    self:HideBubble()
end

-- ---------------------------------------------------------------- avanti

function Tutorial:Enter(index)
    local list = TOURS[self.tour.key]
    while list[index] and STEPS[list[index]].available and not STEPS[list[index]].available() do index = index + 1 end
    if not list[index] then return self:EndTour(true) end
    self.tour.index = index
    if STEPS[list[index]].before then STEPS[list[index]].before() end
    self:Run()
end

function Tutorial:EndTour(finished)
    local tour = self.tour
    self.tour = nil
    if tour and tour.key == "base" then self:MarkSeen("base") end
    if tour and tour.key == "orders" and finished then
        for _, name in ipairs(HINTS) do self:MarkSeen(name) end
    end
    self:HideBubble()
    self:Check()
end

-- "Next" o "Got it".
function Tutorial:Next()
    if self.tour then return self:Enter(self.tour.index + 1) end
    if self.current then self:MarkSeen(self.current) end
    self:Run()
end

-- Il giocatore l'ha fatto: il suo fumetto non serve piu', e un giro va avanti.
function Tutorial:Did(name)
    local tour = self.tour
    if not tour and self:Seen(name) then return end
    self:MarkSeen(name)
    if tour and TOURS[tour.key][tour.index] == name then return self:Enter(tour.index + 1) end
    if self.current == name then self:HideBubble() end
    self:Check()
end

-- Ha appena accettato una richiesta dalla finestrella: la prima volta si apre
-- For others, che altrimenti non saprebbe dove trovarla.
function Tutorial:OnAccepted()
    if self.combat or self.tour or self:Seen("craft") then return end
    Addon.ShoppingListFrame:Show("others")
    self:Check()
end

-- Dal "?": key e' "base" o "orders".
function Tutorial:Replay(key)
    if self.combat then
        Addon:Print("The tutorial can't open in combat: try again after the fight.")
        return
    end
    self.tour = { key = key, index = 1, replay = true }
    self:Enter(1)
end

function Tutorial:ShowMenu(anchor)
    Style.ShowMenu(anchor, {
        { text = "The basics", func = function() Tutorial:Replay("base") end },
        { text = "Craft orders", func = function() Tutorial:Replay("orders") end },
    }, 130)
end

function Tutorial:OnCombatStart()
    self.combat = true
    self:HideBubble()
end

function Tutorial:OnCombatEnd()
    self.combat = false
    self:Check()
end

function Tutorial:OnEnable()
    self.combat = _G.InCombatLockdown ~= nil and _G.InCombatLockdown() == true
    self:RegisterEvent("PLAYER_REGEN_DISABLED", "OnCombatStart")
    self:RegisterEvent("PLAYER_REGEN_ENABLED", "OnCombatEnd")
end
