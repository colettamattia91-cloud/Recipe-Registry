local Addon = _G.RecipeRegistry

-- I bottoni di craft: "Craft next" in fondo alle finestre, e "Craft" su ogni
-- riga da craftare. Con il mestiere aperto un clic mette in coda tutti i craft
-- della riga che i materiali permettono (C_TradeSkillUI.CraftRecipe con il
-- numero, come fa TSM). Con il mestiere chiuso il bottone dice "Open
-- <mestiere>": su Forever lo apre solo un bottone protetto che lancia lo spell
-- del mestiere, ed e' quello che usa TSM.
--
-- Il bottone protetto e' uno solo, il gemello, e si mette sopra il bottone su
-- cui passa il mouse. Non e' figlio della finestra e non e' ancorato a lei: un
-- bottone protetto rende protetto chi lo contiene e chi gli fa da ancora, e una
-- finestra protetta non si chiude piu' in combattimento (Esc compreso). Sta su
-- UIParent, alle coordinate del bottone sotto il mouse, e sparisce quando il
-- mouse esce o comincia un combattimento.
--
-- Fino al 23/12 ogni bottone aveva il suo gemello, messo in posizione quando
-- la finestra si apriva: una finestra appena aperta non ha ancora una
-- posizione, il gemello restava nascosto e "Open First Aid" non si cliccava.
-- Sotto il mouse il bottone c'e' sempre, e una riga che scorre non si porta
-- dietro un gemello fuori posto.
local CraftButton = Addon:NewModule("CraftButton", "AceEvent-3.0", "AceTimer-3.0")
Addon.CraftButton = CraftButton

local Style = Addon.Style
local buttons = {}

local function crafting() return Addon.Crafting end

-- In combattimento da PLAYER_REGEN_DISABLED, anche se il blocco scatta solo
-- dopo: il gemello, nascosto li', non deve ricomparire.
local function inCombat()
    return CraftButton.combat == true or (_G.InCombatLockdown and _G.InCombatLockdown()) or false
end

local MESSAGES = {
    combat = "Not during combat.",
    casting = "Wait for the current cast to finish.",
    empty = "Nothing to craft.",
    nothing = "Nothing here that this character can craft.",
    failed = "The game refused the craft.",
}

-- Il testo che spiega un clic: cosa e' partito, o perche' no.
function CraftButton.Describe(ok, reason, plan)
    local C = crafting()
    if ok then
        if reason == "enchant" then
            return string.format("Click the item to enchant with %s.", plan.label)
        end
        return string.format("Crafting %d %s.", plan.count, plan.label)
    end
    if reason == C.OPEN and plan then
        if inCombat() then return MESSAGES.combat, Style.BAD end
        return string.format("Open %s first: click the button again, or open it from the spellbook.",
            tostring(plan.profession)), Style.BAD
    end
    if reason == C.MATERIALS and plan then
        if plan.held then
            return string.format("Not enough materials for %s: %s", plan.label, CraftButton.HeldText(plan)), Style.BAD
        end
        return string.format("Not enough materials for %s.", plan.label), Style.BAD
    end
    if reason == C.REQUIRES and plan then
        return string.format("%s requires %s.", plan.label, table.concat(plan.requires or {}, ", ")), Style.BAD
    end
    return MESSAGES[reason] or tostring(reason), Style.BAD
end

-- Il craft lanciato non e' partito (Crafting:CheckStarted).
function CraftButton.DescribeRefusal(refusal)
    local label = refusal and refusal.label or "the recipe"
    if refusal and refusal.requires then
        return string.format("The game did not craft %s: it requires %s.", label,
            table.concat(refusal.requires, ", ")), Style.BAD
    end
    return string.format("The game did not craft %s. Try again from the profession window to see why.", label), Style.BAD
end

local function shorten(text, max)
    if #text <= max then return text end
    return text:sub(1, max - 3) .. "..."
end

-- Il primo testo che sta nel bottone. Il gioco taglia da solo quello che non
-- ci sta, e "Requires..." su un bottone spento sembrava un bug (27/12).
local function setFitting(button, texts)
    for index, text in ipairs(texts) do
        button:SetText(text)
        if index == #texts then return end
        local ok, fits = pcall(function()
            local width = button:GetFontString():GetStringWidth()
            return type(width) ~= "number" or width <= button:GetWidth() - 12
        end)
        if not ok or fits then return end
    end
end

-- Il materiale c'e', ma e' arrivato per un altro ordine (Crafting:Plan).
function CraftButton.HeldText(plan)
    local name = Addon.ShoppingList and Addon.ShoppingList.ItemName(plan.held) or "it"
    return string.format("the %s in your bags is for another order.", name)
end

-- Cosa manca oltre ai materiali, in chiaro: per il tooltip e la riga.
function CraftButton.RequiresText(plan)
    return "Requires " .. table.concat(plan and plan.requires or {}, ", ")
end

-- ---------------------------------------------------------------- il gemello

local function twin()
    if CraftButton.twin then return CraftButton.twin end
    local secure = Style.CreateButton(UIParent, "", 100, 22, "SecureActionButtonTemplate")
    secure:Hide()
    secure:HookScript("OnEnter", function(self)
        local owner = CraftButton.twinOwner
        local plan = owner and owner.plan
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Open " .. tostring(plan and plan.profession or "the profession"))
        GameTooltip:AddLine("The game crafts only with the profession open. After this click the same button crafts.",
            0.85, 0.85, 0.85, true)
        GameTooltip:Show()
    end)
    secure:HookScript("OnLeave", function()
        GameTooltip:Hide()
        CraftButton.HideTwin()
    end)
    -- Aperto da qui: a serie finita il mestiere si richiude (Orders/Crafting.lua).
    -- Prima del clic, non dopo: il mestiere si apre dentro il lancio dello
    -- spell, e TRADE_SKILL_SHOW puo' arrivare prima di PostClick. Segnato li',
    -- arrivava tardi e la finestra restava aperta (prova del 27/12).
    secure:HookScript("PreClick", function()
        local owner = CraftButton.twinOwner
        local plan = owner and owner.plan
        if plan and plan.profession and crafting() then crafting():NoteOpening(plan.profession) end
    end)
    secure:HookScript("PostClick", function()
        CraftButton.HideTwin()
        -- Il mestiere si apre fra un attimo: i bottoni passano a "Craft".
        CraftButton:ScheduleTimer("UpdateAll", 0.3)
    end)
    CraftButton.twin = secure
    return secure
end

function CraftButton.HideTwin()
    local secure = CraftButton.twin
    if not secure or inCombat() then return end
    secure:Hide()
    CraftButton.twinOwner = nil
end

-- Lo strato sopra quello del bottone. Allo stesso strato, dieci livelli sopra,
-- in gioco il gemello c'era, con lo spell giusto, ma il mouse restava al
-- bottone: tooltip "Craft" e clic al bottone (26/12). Uno strato sopra non lo
-- copre nessun livello della finestra; il gemello sparisce appena il mouse
-- esce, quindi non resta sopra niente.
local STRATA_ABOVE = {
    BACKGROUND = "LOW", LOW = "MEDIUM", MEDIUM = "HIGH", HIGH = "DIALOG",
    DIALOG = "FULLSCREEN", FULLSCREEN = "FULLSCREEN_DIALOG", FULLSCREEN_DIALOG = "TOOLTIP",
}

-- Il gemello sopra il bottone, se il bottone apre un mestiere.
function CraftButton.ShowTwin(button)
    if inCombat() then return false end
    local plan = button.plan
    if not (plan and plan.state == crafting().OPEN and plan.openSpell) then return false end
    local left, bottom, width, height = button:GetRect()
    if not left then return false end
    local secure = twin()
    local scale = button:GetEffectiveScale() / UIParent:GetEffectiveScale()
    secure:ClearAllPoints()
    secure:SetSize(width * scale, height * scale)
    secure:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * scale, bottom * scale)
    secure:SetFrameStrata(STRATA_ABOVE[button:GetFrameStrata() or "MEDIUM"] or "DIALOG")
    secure:SetFrameLevel((button:GetFrameLevel() or 1) + 10)
    local keyDown = _G.GetCVarBool and _G.GetCVarBool("ActionButtonUseKeyDown")
    secure:RegisterForClicks(keyDown and "LeftButtonDown" or "LeftButtonUp")
    secure:SetAttribute("type", "spell")
    secure:SetAttribute("spell", plan.openSpell)
    secure:SetText(button:GetText() or "")
    CraftButton.twinOwner = button
    secure:Show()
    return true
end

-- ---------------------------------------------------------------- i bottoni

-- parent: dove sta il bottone. scope: cosa crafta, "list", "orders", la chiave
-- di un ordine o una riga della lista; si puo' cambiare (button.scope) e poi
-- chiamare Update, come fanno le righe. onMessage(text, color): dove scrivere
-- l'esito di un clic. opts.compact: il testo corto delle righe ("Craft 4").
function CraftButton.Create(parent, scope, width, onMessage, opts)
    opts = opts or {}
    local button = Style.CreateButton(parent, opts.compact and "Craft" or "Craft next", width, opts.height or 22)
    button.scope, button.onMessage, button.compact = scope, onMessage, opts.compact == true
    button:SetScript("OnClick", function(self) CraftButton.OnClick(self) end)
    if opts.compact then
        Style.Tooltip(button, "Craft",
            "Crafts this row as many times as needed and the materials allow, in one click. "
            .. "When its profession is closed, the button opens it first.")
    else
        Style.Tooltip(button, "Craft next",
            "Starts the next craft you have the materials for, as many times as needed, without looking for the recipe "
            .. "in the profession window. One click per recipe. When the right profession is closed, the button opens it.")
    end
    -- Spento dice lo stesso perche': senza, il tooltip di un bottone spento
    -- non compare.
    if button.SetMotionScriptsWhileDisabled then pcall(button.SetMotionScriptsWhileDisabled, button, true) end
    button:HookScript("OnEnter", function(self)
        CraftButton.Update(self)
        CraftButton.ShowTwin(self)
        local plan = self.plan
        if plan and plan.state == crafting().REQUIRES and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
            GameTooltip:AddLine(CraftButton.RequiresText(plan) .. ": the game crafts it only there. The button turns on "
                .. "by itself when you get close.", Style.BAD[1], Style.BAD[2], Style.BAD[3], true)
            GameTooltip:Show()
        elseif plan and plan.state == crafting().MATERIALS and plan.held and GameTooltip.IsOwned
            and GameTooltip:IsOwned(self) then
            local text = CraftButton.HeldText(plan)
            GameTooltip:AddLine(text:sub(1, 1):upper() .. text:sub(2) .. " Get more to craft this one.",
                Style.BAD[1], Style.BAD[2], Style.BAD[3], true)
            GameTooltip:Show()
        end
    end)
    button:HookScript("OnHide", function(self)
        if CraftButton.twinOwner == self then CraftButton.HideTwin() end
    end)
    buttons[#buttons + 1] = button
    return button
end

function CraftButton.OnClick(button)
    CraftButton.lastClicked = button
    local ok, reason, plan = crafting():CraftNext(button.scope)
    -- Un ordine ha per scope la sua chiave, una riga della lista la riga.
    if ok and type(button.scope) == "string" and Addon.Tutorial then Addon.Tutorial:Did("craft") end
    if button.onMessage then button.onMessage(CraftButton.Describe(ok, reason, plan)) end
    CraftButton.Update(button)
end

function CraftButton.Update(button)
    if not button:IsVisible() then
        if CraftButton.twinOwner == button then CraftButton.HideTwin() end
        return
    end
    local C = crafting()
    local plan = C:Plan(button.scope)
    button.plan = plan
    if plan.state == C.READY then
        if button.compact then
            button:SetText(string.format("Craft %d", plan.count))
        else
            button:SetText(shorten(string.format("Craft %d %s", plan.count, plan.label), 34))
        end
        button:Enable()
    elseif plan.state == C.OPEN then
        -- Acceso: il clic vero lo prende il gemello, che compare sotto il mouse.
        local text = "Open " .. tostring(plan.profession)
        button:SetText(button.compact and shorten(text, 16) or text)
        button:Enable()
    elseif plan.state == C.REQUIRES then
        -- Spento: senza il Loom (o l'Anvil) il gioco non crafta e non dice niente.
        -- Dove "Requires Loom" non ci sta resta "Craft": il motivo lo dicono lo
        -- stato della riga e il tooltip.
        local text = CraftButton.RequiresText(plan)
        setFitting(button, { shorten(text, 34), button.compact and "Craft" or "Craft next" })
        button:Disable()
    else
        button:SetText(button.compact and "Craft" or "Craft next")
        button:Disable()
    end
    if plan.state == C.OPEN then
        -- Il bottone diventa "Open" sotto il mouse: finita una serie, la ricetta
        -- dopo e' di un altro mestiere. Il gemello compare subito, senza
        -- aspettare che il mouse esca e rientri; prima il primo clic andava al
        -- bottone, che rispondeva col messaggio, e apriva solo il secondo (27/12).
        if button.IsMouseOver and button:IsMouseOver() then CraftButton.ShowTwin(button) end
    elseif CraftButton.twinOwner == button then
        CraftButton.HideTwin()
    end
end

function CraftButton:UpdateAll()
    for _, button in ipairs(buttons) do CraftButton.Update(button) end
end

function CraftButton:OnEnable()
    -- Appena dopo l'evento scatta il blocco: nel gestore si puo' ancora
    -- nascondere un bottone protetto, dopo non piu'.
    self:RegisterEvent("PLAYER_REGEN_DISABLED", "OnCombatStart")
    self:RegisterEvent("PLAYER_REGEN_ENABLED", "OnCombatEnd")
    self:RegisterMessage(Addon.Crafting.CHANGED_MESSAGE, "OnChanged")
end

function CraftButton:OnCombatStart()
    if CraftButton.twin then CraftButton.twin:Hide() end
    CraftButton.twinOwner = nil
    CraftButton.combat = true
    self:UpdateAll()
end

function CraftButton:OnCombatEnd()
    CraftButton.combat = false
    self:UpdateAll()
end

function CraftButton:OnChanged(_, reason)
    if reason == "no-cast" then
        local button = CraftButton.lastClicked
        if button and button.onMessage then
            button.onMessage(CraftButton.DescribeRefusal(crafting().refusal))
        end
    end
    if self.updateTimer then return end
    self.updateTimer = self:ScheduleTimer(function()
        self.updateTimer = nil
        self:UpdateAll()
    end, 0.1)
end
