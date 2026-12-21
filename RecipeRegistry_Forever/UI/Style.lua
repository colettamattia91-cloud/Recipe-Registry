local Addon = _G.RecipeRegistry

-- Un solo stile di bottone per le finestre dell'addon.
--
-- Ce n'erano due: quelli scuri con il bordo oro, fatti a mano (Share, "+ List",
-- le schede), e quelli rossi del modello di Blizzard (UIPanelButtonTemplate:
-- Options, Roster Cleanup, tutta la lista della spesa). Messi uno accanto
-- all'altro sembravano due addon. Resta quello scuro, che e' lo stile delle
-- finestre: ogni bottone d'azione passa da qui.
--
-- Il pannello delle opzioni non passa da qui: sta dentro la finestra delle
-- impostazioni del gioco, dove i bottoni sono quelli di Blizzard.
local Style = {}
Addon.Style = Style

local WHITE = "Interface\\Buttons\\WHITE8x8"
local BG = { 0.13, 0.11, 0.08, 0.95 }
local BG_PRESSED = { 0.10, 0.09, 0.07, 1 }
local BORDER = { 1, 0.82, 0, 0.75 }
local TEXT = { 1.0, 0.92, 0.75 }
local HIGHLIGHT = { 1, 0.82, 0, 0.18 }
local DISABLED_ALPHA = 0.45

Style.BUTTON_BG = BG
Style.BUTTON_BORDER = BORDER
Style.BUTTON_TEXT = TEXT

local function paint(frame, bg)
    if not frame.SetBackdropColor then return end
    frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
end

-- Un bottone con il testo al centro. SetText, Enable e Disable funzionano come
-- su un bottone di Blizzard; disabilitato si spegne invece di cambiare colore.
function Style.CreateButton(parent, text, width, height)
    local button = CreateFrame("Button", nil, parent, "BackdropTemplate")
    button:SetSize(width or 80, height or 22)
    if button.SetBackdrop then
        button:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
        paint(button, BG)
        button:SetBackdropBorderColor(BORDER[1], BORDER[2], BORDER[3], BORDER[4])
    end

    local label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", 4, 0)
    label:SetPoint("RIGHT", -4, 0)
    label:SetJustifyH("CENTER")
    if label.SetWordWrap then label:SetWordWrap(false) end
    label:SetTextColor(TEXT[1], TEXT[2], TEXT[3])
    button:SetFontString(label)
    button.label = label
    button:SetText(text or "")

    button:SetHighlightTexture(WHITE, "ADD")
    local highlight = button:GetHighlightTexture()
    if highlight and highlight.SetVertexColor then
        highlight:SetVertexColor(HIGHLIGHT[1], HIGHLIGHT[2], HIGHLIGHT[3], HIGHLIGHT[4])
    end

    button:SetScript("OnMouseDown", function(self)
        if self:IsEnabled() then paint(self, BG_PRESSED) end
    end)
    button:SetScript("OnMouseUp", function(self) paint(self, BG) end)
    button:SetScript("OnDisable", function(self) self:SetAlpha(DISABLED_ALPHA) end)
    button:SetScript("OnEnable", function(self) self:SetAlpha(1) end)
    return button
end
