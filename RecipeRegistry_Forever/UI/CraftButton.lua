local Addon = _G.RecipeRegistry

-- Il bottone "Craft next" delle finestre lista e ordini. Quando il mestiere da
-- usare e' chiuso, sopra il bottone compare il suo gemello protetto, "Open
-- <mestiere>", che lancia lo spell del mestiere: su Forever e' l'unico modo di
-- aprirlo da un addon, ed e' quello che usa TSM.
--
-- Il gemello non e' figlio della finestra e non e' ancorato a lei. Un bottone
-- protetto rende protetto chi lo contiene e chi gli fa da ancora, e una finestra
-- protetta non si chiude piu' in combattimento (Esc compreso). Sta su UIParent,
-- messo alle coordinate del bottone, e si nasconde all'inizio di ogni
-- combattimento, quando ancora si puo'.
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
            return string.format("%s is selected in the profession window: cast it on the item from there.", plan.label)
        end
        return string.format("Crafting %d %s.", plan.count, plan.label)
    end
    if reason == C.OPEN and plan then
        return string.format("Open %s first.", tostring(plan.profession))
    end
    if reason == C.MATERIALS and plan then
        return string.format("Not enough materials for %s.", plan.label), Style.BAD
    end
    return MESSAGES[reason] or tostring(reason), Style.BAD
end

local function place(button)
    local secure = button.secure
    local left, bottom, width, height = button:GetRect()
    if not left then return false end
    local scale = button:GetEffectiveScale() / UIParent:GetEffectiveScale()
    secure:ClearAllPoints()
    secure:SetSize(width * scale, height * scale)
    secure:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * scale, bottom * scale)
    return true
end

function CraftButton.HideSecure(button)
    if button.secure and not inCombat() then button.secure:Hide() end
end

-- window: la finestra che contiene il bottone (per seguirla quando si muove o
-- si chiude). scope: "list", "orders" o la chiave di un ordine. onMessage(text,
-- color): dove scrivere l'esito di un clic.
function CraftButton.Create(window, scope, width, onMessage)
    local button = Style.CreateButton(window, "Craft next", width, 22)
    button.scope, button.window, button.onMessage = scope, window, onMessage
    button:SetScript("OnClick", function(self) CraftButton.OnClick(self) end)
    Style.Tooltip(button, "Craft next",
        "Starts the next craft you have the materials for, as many times as needed, without looking for the recipe "
        .. "in the profession window. One click per recipe. When the right profession is closed, the button opens it.")

    local secure = Style.CreateButton(UIParent, "", width, 22, "SecureActionButtonTemplate")
    secure:SetFrameStrata(window:GetFrameStrata() or "HIGH")
    secure:SetFrameLevel((window:GetFrameLevel() or 1) + 20)
    -- La finestra sale davanti alle altre quando si apre o si clicca
    -- (Style.KeepOnTop): il gemello, che non e' suo figlio, la segue, o
    -- finirebbe sotto di lei e non si cliccherebbe piu'. Gira solo mentre si
    -- vede, e in combattimento e' nascosto.
    secure:SetScript("OnUpdate", function(self)
        if inCombat() then return end
        local want = (window:GetFrameLevel() or 1) + 20
        if self:GetFrameLevel() ~= want then self:SetFrameLevel(want) end
    end)
    local keyDown = _G.GetCVarBool and _G.GetCVarBool("ActionButtonUseKeyDown")
    secure:RegisterForClicks(keyDown and "LeftButtonDown" or "LeftButtonUp")
    secure:Hide()
    button.secure = secure

    window:HookScript("OnShow", function() CraftButton.Update(button) end)
    window:HookScript("OnHide", function() CraftButton.HideSecure(button) end)
    window:HookScript("OnDragStart", function() CraftButton.HideSecure(button) end)
    window:HookScript("OnDragStop", function() CraftButton.Update(button) end)
    button:HookScript("OnHide", function() CraftButton.HideSecure(button) end)
    buttons[#buttons + 1] = button
    return button
end

function CraftButton.OnClick(button)
    local ok, reason, plan = crafting():CraftNext(button.scope)
    if button.onMessage then button.onMessage(CraftButton.Describe(ok, reason, plan)) end
    CraftButton.Update(button)
end

local function shorten(text, max)
    if #text <= max then return text end
    return text:sub(1, max - 3) .. "..."
end

function CraftButton.Update(button)
    if not button:IsVisible() then
        CraftButton.HideSecure(button)
        return
    end
    local C = crafting()
    local plan = C:Plan(button.scope)
    button.plan = plan
    local secureText
    if plan.state == C.READY then
        button:SetText(shorten(string.format("Craft %d %s", plan.count, plan.label), 34))
        button:Enable()
    elseif plan.state == C.OPEN then
        secureText = "Open " .. tostring(plan.profession)
        button:SetText(plan.openSpell and secureText or (secureText .. " first"))
        button:Disable()
    else
        button:SetText("Craft next")
        button:Disable()
    end
    if inCombat() then return end
    local secure = button.secure
    if secureText and plan.openSpell then
        secure:SetAttribute("type", "spell")
        secure:SetAttribute("spell", plan.openSpell)
        secure:SetText(secureText)
        if place(button) then
            CraftButton.retries = 0
            secure:Show()
        else
            -- Una finestra appena aperta non ha ancora una posizione sullo
            -- schermo: il gemello non sa dove mettersi, e restava nascosto
            -- sopra un bottone spento, "Open First Aid" che non si cliccava
            -- (visto in gioco il 23/12). Si riprova fra un attimo.
            secure:Hide()
            CraftButton:RetryLater()
        end
    else
        secure:Hide()
    end
end

function CraftButton:RetryLater()
    if self.retryTimer or (self.retries or 0) >= 20 then return end
    self.retries = (self.retries or 0) + 1
    self.retryTimer = self:ScheduleTimer(function()
        self.retryTimer = nil
        self:UpdateAll()
    end, 0.05)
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
    CraftButton.combat = true
    for _, button in ipairs(buttons) do
        if button.secure then button.secure:Hide() end
    end
    self:UpdateAll()
end

function CraftButton:OnCombatEnd()
    CraftButton.combat = false
    self:UpdateAll()
end

function CraftButton:OnChanged()
    if self.updateTimer then return end
    self.updateTimer = self:ScheduleTimer(function()
        self.updateTimer = nil
        self:UpdateAll()
    end, 0.1)
end
