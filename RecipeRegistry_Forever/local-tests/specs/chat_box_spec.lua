-- La casella della chat si apre senza chiamare le funzioni del gioco che la
-- segnano come attiva: chiamate da noi la sporcano fino al /reload, e il
-- prossimo Invio del giocatore finisce in errore se l'intestazione porta un
-- nome segreto (segnalato sulla 0.3.0, vedi ChatBox in UI/Style.lua).
--
-- Lo sporco qui non si puo' misurare, lo tiene il client. Si controlla quello
-- da cui dipende: che cosa tocchiamo, e che nessun file torni a chiamarle.

local passed, failed = 0, 0
local function t(name, got, want)
  if got == want then
    passed = passed + 1
    print("  ok  " .. name)
  else
    failed = failed + 1
    print(string.format("  FAIL %s: got %s, want %s", name, tostring(got), tostring(want)))
  end
end

local calls
local function makeBox(name)
  local box = { name = name }
  function box:Show() calls[#calls + 1] = name .. ":Show" end
  function box:SetFocus() calls[#calls + 1] = name .. ":SetFocus" end
  function box:SetText(text) calls[#calls + 1] = name .. ":SetText(" .. text .. ")" end
  -- Qualunque altra cosa e' un errore: gli attributi restano suoi.
  return setmetatable(box, { __index = function(_, key)
    if key == "disableActivate" then return nil end
    error("la casella non si tocca con " .. tostring(key))
  end })
end

local function forbidden(name)
  return function() error(name .. " sporca la casella") end
end

local active
local function fresh()
  calls = {}
  active = makeBox("attiva")
  _G.RecipeRegistry = {}
  _G.SLASH_WHISPER1 = "/w"
  _G.ChatFrameUtil = {
    ChooseBoxForSend = function() return active end,
    OpenChat = forbidden("OpenChat"),
    SendTell = forbidden("SendTell"),
    ActivateChat = forbidden("ActivateChat"),
  }
  _G.ChatFrame_OpenChat = _G.ChatFrameUtil.OpenChat
  _G.ChatFrame_SendTell = _G.ChatFrameUtil.SendTell
  _G.DEFAULT_CHAT_FRAME = { editBox = makeBox("generale") }
  dofile("UI/Style.lua")
  return _G.RecipeRegistry.ChatBox
end
local function done() return table.concat(calls, " ") end

print("== aprire la chat ==")
local ChatBox = fresh()
t("si apre", ChatBox.Open(), true)
t("mostrata e con il focus, senza toccare il testo", done(), "attiva:Show attiva:SetFocus")

ChatBox = fresh()
ChatBox.Open("")
t("un testo vuoto non cancella quello che c'e'", done(), "attiva:Show attiva:SetFocus")

ChatBox = fresh()
ChatBox.Open("[Dreamfoil]")
t("con un link, dopo il focus", done(), "attiva:Show attiva:SetFocus attiva:SetText([Dreamfoil])")

print("\n== un sussurro ==")
ChatBox = fresh()
t("si apre", ChatBox.Whisper("Nome Cognome"), true)
t("scritto come lo scriverebbe il giocatore", done(),
  "attiva:Show attiva:SetFocus attiva:SetText(/w Nome Cognome )")
ChatBox = fresh()
t("senza nome no", ChatBox.Whisper(nil), false)
t("e non succede niente", done(), "")

print("\n== quale casella ==")
ChatBox = fresh()
_G.ChatFrameUtil = nil
ChatBox.Open()
t("senza ChatFrameUtil, quella generale", done(), "generale:Show generale:SetFocus")
ChatBox = fresh()
_G.ChatFrameUtil.ChooseBoxForSend = function() error("rotta") end
ChatBox.Open()
t("e anche se la scelta si rompe", done(), "generale:Show generale:SetFocus")
ChatBox = fresh()
active = { disableActivate = true }
t("una casella spenta non si apre", ChatBox.Open("x"), false)
ChatBox = fresh()
_G.ChatFrameUtil, _G.DEFAULT_CHAT_FRAME = nil, nil
t("nessuna casella, nessun errore", ChatBox.Open("x"), false)

print("\n== nessuno le chiama piu' ==")
local BANNED = { "OpenChat", "SendTell", "SendTellWithMessage", "SendBNetTell", "ReplyTell",
  "ActivateChat", "DeactivateChat", "SetLastActiveWindow" }
local files, found = 0, {}
for line in io.lines("RecipeRegistry_Forever.toc") do
  local path = line:gsub("\r", ""):match("^([^#].+%.lua)$")
  if path and not path:find("_Generated", 1, true) then
    files = files + 1
    local number = 0
    for code in io.lines((path:gsub("\\", "/"))) do
      number = number + 1
      code = code:gsub("%-%-.*$", "")
      for _, name in ipairs(BANNED) do
        if code:find("ChatFrameUtil%." .. name .. "%f[%W]") or code:find("util%." .. name .. "%f[%W]")
            or code:find("ChatFrame_" .. name .. "%f[%W]") or code:find("ChatEdit_" .. name .. "%f[%W]") then
          found[#found + 1] = path .. ":" .. number
        end
      end
    end
  end
end
t("i file dell'addon sono stati letti", files > 40, true)
t("nessuna chiamata", table.concat(found, " "), "")

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
