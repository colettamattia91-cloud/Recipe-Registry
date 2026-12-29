-- Il tutorial (UI/Tutorial.lua): i due giri, chi li vede, dove si mettono i
-- fumetti. I fumetti degli ordini con le finestre vere sono in
-- orders_ask_ui_spec.lua; qui la finestra principale e' finta, e si controlla
-- a parte che i pezzi a cui punta ci siano davvero in UI/MainFrame.lua.

local fails = 0
local function t(label, got, want)
  local ok = (got == want)
  if not ok then fails = fails + 1 end
  print(string.format("%-4s %-60s %s", ok and "ok" or "FAIL", label, tostring(got)))
end
local function read(path)
  local file = assert(io.open(path, "rb"))
  local text = file:read("*a"); file:close()
  return (text:gsub("\r\n", "\n"))
end

-- ------------------------------------------------------------ frame finti

local methods = {
  SetText = function(self, text) self._text = tostring(text or "") end, GetText = function(self) return self._text end,
  GetStringHeight = function() return 24 end, GetHeight = function() return 80 end, GetWidth = function() return 1000 end,
  Show = function(self) self._shown = true end, Hide = function(self) self._shown = false end,
  IsShown = function(self) return self._shown end,
  IsVisible = function(self) return self._shown and (self._parent == nil or self._parent:IsVisible()) end,
  IsEnabled = function() return true end, GetEffectiveScale = function() return 1 end,
  SetParent = function(self, parent) self._parent = parent end,
  SetScript = function(self, name, fn) self._scripts[name] = fn end, HookScript = function() end,
  SetPoint = function(self, _, to) self._to = to end,
}
local Widget = {}
local function widget(parent) return setmetatable({ _parent = parent, _shown = true, _scripts = {} }, Widget) end
methods.CreateFontString, methods.CreateTexture, methods.GetHighlightTexture = widget, widget, widget
Widget.__index = function(_, key)
  if methods[key] then return methods[key] end
  if type(key) == "string" and key:find("^%u%l") then return function() end end
  return nil
end
_G.UIParent = widget()
_G.CreateFrame = function(_, _, parent) return widget(parent) end
_G.GameTooltip = widget()
_G.UISpecialFrames = {}

-- ------------------------------------------------------------ l'addon

local timers, printed, combat
_G.InCombatLockdown = function() return combat end
local function fireTimers()
  while #timers > 0 do table.remove(timers, 1)() end
end
local function click(button) button._scripts.OnClick(button, "LeftButton") end

local function addon(tutorial, combatNow)
  timers, printed, combat = {}, {}, combatNow == true
  local main, list = widget(), widget()
  main:Hide(); list:Hide()
  for _, key in ipairs({ "searchBox", "right", "detailFavoriteButton" }) do main[key] = widget(main) end
  main.detailClip, main.detailLines = widget(main.right), {}
  main.mainTabs = { collection = widget(main) }
  list.recipeScroll, list.tabs = widget(list), { others = widget(list) }
  list.recipeScroll.rows = {}
  local A = { view = "recipes", collection = true }
  A.NewModule = function()
    return { RegisterEvent = function() end,
      ScheduleTimer = function(self, method) timers[#timers + 1] = function() self[method](self) end end }
  end
  A.Print = function(_, text) printed[#printed + 1] = text end
  A.db = { global = { tutorial = tutorial }, profile = {} }
  A.UI = { frame = main, GetMainView = function() return A.view end,
    SetMainView = function(_, view) A.view = view; main.right._shown = view == "recipes" end,
    IsMainTabEnabled = function() return A.collection end }
  A.ShoppingListFrame = { frame = list, tab = "mine",
    Show = function(self, tab) self.tab = tab; list:Show() end }
  A.OrdersFrame = { frame = { rows = {}, scroll = widget() }, IsWorking = function() return true end }
  A.OrderStates = { IN = "in" }
  A.OrderStore = { List = function() return {} end }
  _G.RecipeRegistry = A
  dofile("UI/Style.lua"); dofile("UI/Tutorial.lua")
  A.Tutorial:OnEnable()
  return A, A.Tutorial, main, list
end
local function tip(T) return T.bubble and T.bubble:IsVisible() and T.current or nil end
local function open(T, frame) frame:Show(); T:Check(); fireTimers() end
local function line(main, memberKey, isSelf)
  local row = widget(main.detailClip)
  row.memberKey, row.isSelf, row.orderButton = memberKey, isSelf, widget(row)
  main.detailLines[#main.detailLines + 1] = row
  return row
end

print("== il giro di base ==")
local A, T, main, list = addon({ fresh = true, seen = {} })
T:Check(); fireTimers()
t("a finestra chiusa niente", tip(T), nil)
open(T, main)
t("alla prima apertura parte", tip(T), "professions")
t("il primo sta in mezzo, senza freccia", T.bubble.arrow:IsShown(), false)
t("si puo' saltare", T.bubble.skip:IsShown(), true)
local seen = {}
for _ = 1, 5 do
  seen[#seen + 1] = T.current .. " " .. T.bubble.count:GetText() .. " " .. T.bubble.next:GetText()
  if T.current == "search" then main:Hide(); T:Check(); fireTimers(); t("chiusa a meta' aspetta", tip(T), nil); open(T, main) end
  click(T.bubble.next); fireTimers()
end
t("cinque in fila, preferiti compresi", table.concat(seen, ", "), "professions 1 of 5 Next, search 2 of 5 Next, "
  .. "crafters 3 of 5 Next, favorites 4 of 5 Next, collection 5 of 5 Got it")
t("poi basta", tip(T), nil)
t("salvato", A.db.global.tutorial.seen.base, true)
main:Hide(); open(T, main)
t("riaperta non torna", tip(T), nil)

A, T, main = addon({ fresh = true, seen = {} })
open(T, main); click(T.bubble.skip); fireTimers()
t("Skip lo chiude per sempre", tostring(tip(T)) .. tostring(T:BaseDue()), "nilfalse")
A, T, main = addon(nil)
open(T, main)
t("chi ha gia' l'addon non lo vede", tip(T), nil)

A, T, main = addon({ fresh = true, seen = {} }, true)
open(T, main)
t("in combattimento niente", tip(T), nil)
combat = false; T:OnCombatEnd(); fireTimers()
t("finito il combattimento parte", tip(T), "professions")
line(main, "Tizio Rossi")
T:Check(); fireTimers()
t("mai due insieme: Order aspetta", tip(T), "professions")
click(T.bubble.skip); fireTimers()
t("e poi arriva", tip(T), "order")

print("\n== Order, da solo ==")
A, T, main, list = addon({ seen = {} })
line(main, "Caio Bianchi", true)
open(T, main)
t("sulla propria riga no: e' + List", tip(T), nil)
local other = line(main, "Tizio Rossi")
T:Check(); fireTimers()
t("su quella di un compagno si'", tostring(tip(T)) .. tostring(T.bubble._to == other.orderButton), "ordertrue")
other:Hide(); T:Check(); fireTimers()
t("sparita la riga sparisce", tip(T), nil)
other:Show(); T:Check(); fireTimers()
t("e non era visto: torna", tip(T), "order")
T:Did("order"); fireTimers()
t("cliccato Order, visto", tostring(tip(T)) .. tostring(T:Seen("order")), "niltrue")

print("\n== il ? ==")
A, T, main, list = addon({ seen = { base = true, order = true, request = true, send = true, craft = true } })
open(T, main)
t("visto tutto, non lavora", T:HasWork(), false)
A.collection, A.view = false, "collection"
main.right:Hide()
T:Replay("base"); fireTimers()
t("The basics riparte, sulla scheda giusta", tip(T) .. " " .. A.view, "professions recipes")
t("senza la scheda Collection sono quattro", T.bubble.count:GetText(), "1 of 4")
for _ = 1, 4 do click(T.bubble.next); fireTimers() end
t("e finisce", tip(T), nil)
T:Replay("orders"); fireTimers()
t("Craft orders comincia dalla ricetta", tostring(tip(T)) .. tostring(list:IsShown()), "orderfalse")
click(T.bubble.next); fireTimers()
t("poi apre la Craft list", tip(T) .. " " .. A.ShoppingListFrame.tab, "request mine")
t("e il fumetto si sposta li'", T.bubble._parent == list, true)
click(T.bubble.next); click(T.bubble.next); fireTimers()
t("e For others", tip(T) .. " " .. A.ShoppingListFrame.tab, "craft others")
list:Hide(); T:Check(); fireTimers()
t("chiusa la finestra il ripasso finisce", tostring(tip(T)) .. tostring(T.tour), "nilnil")
T:OnCombatStart(); T:Replay("orders")
t("in combattimento lo dice", printed[1], "The tutorial can't open in combat: try again after the fight.")

print("\n== dove si mette ==")
local sides = { "RIGHT", "LEFT", "TOP", "BOTTOM" }
local function place(...) local side, shift = T.Placement(...) return side .. shift end
t("a destra se c'e' posto", place(400, 400, 100, 20, 1000, 800, 250, 100, sides), "RIGHT0")
t("se no a sinistra", place(800, 400, 100, 20, 1000, 800, 250, 100, sides), "LEFT0")
t("se no sopra", place(200, 400, 600, 20, 1000, 800, 250, 100, sides), "TOP0")
t("vicino al fondo sale, la freccia resta sul bersaglio", place(400, 10, 100, 20, 1000, 800, 250, 100, sides), "RIGHT30")
t("vicino alla cima scende", place(400, 760, 100, 20, 1000, 800, 250, 100, sides), "RIGHT-20")
t("sotto, contro il bordo destro", place(900, 400, 40, 20, 1000, 800, 250, 100, { "BOTTOM" }), "BOTTOM-45")

print("\n== i pezzi veri ==")
local source = read("UI/MainFrame.lua")
for _, piece in ipairs({ "f.searchBox = ", "f.right = ", "f.detailFavoriteButton = ", "f.detailClip = ", "f.detailLines = ",
  "f.mainTabs = ", "line.orderButton = ", "f.helpButton = " }) do
  t(piece .. "...", source:find(piece, 1, true) ~= nil, true)
end
t("la scheda Collection", source:find('key = "collection"', 1, true) ~= nil, true)
t("+ Materials si chiama cosi'", source:find('SetLabel("+ Materials")', 1, true) ~= nil, true)
local data = read("Data/Data.lua")
local before, after = data:find('type(_G.RecipeRegistryDB) ~= "table"', 1, true), data:find('New("RecipeRegistryDB"', 1, true)
t("nuovo si decide prima di AceDB", before ~= nil and before < after, true)
local arrow = read("UI/Assets/tip-arrow.tga")
t("la freccia c'e', 32x16", arrow:byte(13) .. "x" .. arrow:byte(15), "32x16")

print(fails == 0 and "\nTUTTO OK" or ("\nFALLITI: " .. fails))
os.exit(fails == 0 and 0 or 1)
