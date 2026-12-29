-- Le scorciatoie: i tasti di Bindings.xml e i link in chat (UI/Style.lua).
--
-- Bindings.xml lo legge il client da solo e nessuno lo compila prima: qui si
-- controlla che ogni tasto abbia un nome, un corpo che gira e un comando vero.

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

print("== i tasti ==")
local xml = read("Bindings.xml"):gsub("<!%-%-.-%-%->", "")
local core, toc = read("Core/Core.lua"), read("RecipeRegistry_Forever.toc")
local called = {}
_G.RecipeRegistry = { SlashHandler = function(_, input) called[#called + 1] = input end }
local count = 0
for attributes, body in xml:gmatch("<Binding (.-)>(.-)</Binding>") do
  count = count + 1
  local name = attributes:match('name="([^"]+)"')
  t(name .. " ha un nome nelle opzioni", core:find("_G.BINDING_NAME_" .. name .. " = \"", 1, true) ~= nil, true)
  t("sta sotto il nome dell'addon", attributes:match('category="([^"]+)"'), "Recipe Registry")
  t("scatta una volta, alla pressione", attributes:find("runOnUp", 1, true), nil)
  local fn, why = loadstring(body)
  t("il corpo e' Lua buono", fn ~= nil or why, true)
  fn()
  local command = called[#called]
  t("e chiama un comando che esiste: " .. tostring(command), core:find('cmd == "' .. tostring(command) .. '"', 1, true) ~= nil, true)
end
t("sono due", count, 2)
t("nel TOC non c'e': il client lo caricherebbe due volte", toc:find("Bindings.xml", 1, true), nil)
t("il deploy di prova lo copia", read("local-tests/deploy-beta.ps1"):find('"Bindings.xml"', 1, true) ~= nil, true)

print("\n== i link ==")
_G.RecipeRegistry = {}
_G.EventRegistry = nil
dofile("UI/Style.lua")
local Link = _G.RecipeRegistry.ChatLink
t("senza EventRegistry resta il comando", Link.Text("others") .. " " .. Link.Text("mine"), "/rr orders /rr list")
_G.EventRegistry = { RegisterCallback = function() end }
dofile("UI/Style.lua")
Link = _G.RecipeRegistry.ChatLink
t("con, un link del tipo addon", Link.Text("others"), "|cffffd100|Haddon:RecipeRegistry:others|h[Open orders]|h|r")
local opened = {}
_G.RecipeRegistry.ShoppingListFrame = { Show = function(_, tab) opened[#opened + 1] = tab end }
t("il suo si apre", tostring(Link.OnClick("addon:RecipeRegistry:mine")) .. table.concat(opened), "truemine")
t("quello di un altro no", tostring(Link.OnClick("addon:DBM:mine")) .. #opened, "false1")
t("ne' un link rotto", tostring(Link.OnClick(nil)) .. #opened, "false1")

print(fails == 0 and "\nTUTTO OK" or ("\nFALLITI: " .. fails))
os.exit(fails == 0 and 0 or 1)
