local Addon = _G.RecipeRegistry

-- Il marcatore degli ordini nella posta: una riga in fondo al testo della busta,
-- che l'addon dall'altra parte legge per sapere a quale ordine appartiene.
--
--   RR1;o=k3f9;k=mat;r=13510x2;b=1/2;i=8846x60,13423x20;c=8925;h=5c1e
--
-- Una riga sola e corta perche' il testo di una busta ha 500 caratteri, e sopra
-- ci va quello che leggono le persone. Fra le due un'etichetta (FOOTER) dice
-- cos'e' quella riga: una busta non ha campi nascosti, e il gioco ne mostra il
-- testo cosi' com'e' (OpenMailBodyText:SetText(testo, true), senza markup), quindi
-- chi non ha l'addon la vede; chi ce l'ha no, la toglie MailScan:CleanOpenMail.
-- Prima del 26/12 la riga stava sotto il testo e basta, e a chi non sa cos'e'
-- sembrava un errore (l'utente). Si legge con find e gmatch, mai con
-- loadstring: arriva da chiunque possa mandare una lettera.
--
-- Il separatore e' il punto e virgola e non la barra verticale: nei testi di WoW
-- la barra e' il carattere di escape, e "|h" apre un link. Una busta con
-- "|h=5c1e" nel testo si vedrebbe storta, o il server la rifiuterebbe come link
-- malformato. Nessun campo puo' contenere una barra.
--
--   RR1   versione del formato
--   o     id dell'ordine, corto, scelto da chi lo crea: sei lettere e cifre
--         maiuscole, che le persone leggono come #K7Q2MD (DisplayId)
--   k     req richiesta, mat materiali, dlv consegna, ret restituzione
--   r     ricette e quantita' (chiave del registro x craft); chi riceve ricava i
--         reagenti dal proprio database
--   b     busta n di N fra quelle con oggetti dell'ordine; 0/0 su una richiesta
--   i     oggetti allegati a questa busta (id x quantita')
--   c     reagenti che mette l'artigiano (id), se ce ne sono
--   t     a chi va il risultato, se non a chi ordina (un suo alt)
--   d     t = il risultato si consegna di persona, con lo scambio
--   s     consegna in parte: i craft fatti per riga, per posizione (3,0); con
--         i pezzi tornano i materiali non usati. Solo su una consegna
--   h     controllo contro un testo rovinato; non e' una firma
--
-- Tutto qui e' puro: niente chiamate al gioco, si prova da solo.
local Codec = {}
Addon.OrdersMailCodec = Codec

Codec.VERSION = 1
Codec.BODY_MAX = 500      -- caratteri del testo di una busta
Codec.SUBJECT_MAX = 64    -- caratteri dell'oggetto
Codec.ID_LENGTH = 6
-- L'etichetta fra il testo e il marcatore: una riga sola, sempre uguale, perche'
-- HumanText la riconosca e la tolga.
Codec.FOOTER = "(Recipe Registry reads the line below. You can ignore it.)"

Codec.KIND_REQUEST = "req"
Codec.KIND_MATERIALS = "mat"
Codec.KIND_DELIVERY = "dlv"
Codec.KIND_RETURN = "ret"

local KINDS = { req = true, mat = true, dlv = true, ret = true }

local floor, format, concat, sort = math.floor, string.format, table.concat, table.sort

local function integer(value)
    local n = tonumber(value)
    if not n or n ~= n or n ~= floor(n) then return nil end
    return n
end

-- Adler-32 ridotto a 16 bit: basta per accorgersi di un testo tagliato o
-- toccato a mano, ed e' aritmetica che Lua 5.1 fa senza operatori sui bit.
local function checksum(text)
    local a, b = 1, 0
    for index = 1, #text do
        a = (a + text:byte(index)) % 65521
        b = (b + a) % 65521
    end
    return format("%04x", (b % 256) * 256 + (a % 256))
end
Codec.Checksum = checksum

-- Lettere e cifre, fino a otto. Valgono anche gli id di prima, quattro
-- minuscole: un ordine gia' salvato non si perde.
function Codec.IsValidId(id)
    return type(id) == "string" and #id >= 1 and #id <= 8 and id:find("^%w+$") ~= nil
end

-- Come le persone leggono un id, nell'oggetto della busta e nella finestra.
function Codec.DisplayId(id)
    return "#" .. tostring(id or "?")
end

-- Un id nuovo che non collide con quelli in `taken` (una tabella id -> qualcosa).
-- random(n) restituisce un intero da 1 a n; nel gioco e' math.random.
-- Maiuscole e cifre senza I, L, O, 0 e 1, che si leggono male: 31^6, quasi
-- novecento milioni di id.
local ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
Codec.ID_ALPHABET = ALPHABET
function Codec.NewId(taken, random)
    random = random or math.random
    taken = taken or {}
    for _ = 1, 1000 do
        local chars = {}
        for i = 1, Codec.ID_LENGTH do
            local at = random(#ALPHABET)
            chars[i] = ALPHABET:sub(at, at)
        end
        local id = concat(chars)
        if not taken[id] then return id end
    end
    return nil
end

-- items: id -> quantita'. Restituisce "id x n" ordinati per id, o "" se vuota.
local function encodeItems(items)
    local ids = {}
    for itemID, count in pairs(items or {}) do
        if integer(itemID) and (integer(count) or 0) > 0 then ids[#ids + 1] = itemID end
    end
    sort(ids)
    local parts = {}
    for i, itemID in ipairs(ids) do
        parts[i] = format("%dx%d", itemID, items[itemID])
    end
    return concat(parts, ",")
end

local function encodeIds(set)
    local ids = {}
    for itemID, on in pairs(set or {}) do
        if on and integer(itemID) then ids[#ids + 1] = itemID end
    end
    sort(ids)
    for i, itemID in ipairs(ids) do ids[i] = tostring(itemID) end
    return concat(ids, ",")
end

-- spec: { orderId, kind, lines = { { recipeKey, qty, part } }, batch, of,
--         items = { [id] = n }, crafterSupplies = { [id] = true },
--         recipient = "Nome Cognome" o nil, mode = "mail" | "trade" }
-- Restituisce la riga, o nil e il motivo.
function Codec.Encode(spec)
    if type(spec) ~= "table" then return nil, "invalid-spec" end
    if not Codec.IsValidId(spec.orderId) then return nil, "invalid-id" end
    if not KINDS[spec.kind] then return nil, "invalid-kind" end

    local lineParts, partLines = {}, {}
    for index, line in ipairs(spec.lines or {}) do
        local key, qty = integer(line.recipeKey), integer(line.qty)
        if not key or key == 0 or not qty or qty < 1 then return nil, "invalid-line" end
        lineParts[#lineParts + 1] = format("%dx%d", key, qty)
        if line.part then partLines[#partLines + 1] = tostring(index) end
    end
    if #lineParts == 0 then return nil, "no-lines" end

    local batch, of = integer(spec.batch or 0), integer(spec.of or 0)
    if not batch or not of or batch < 0 or of < 0 or batch > of then return nil, "invalid-batch" end

    local fields = {
        "RR" .. Codec.VERSION,
        "o=" .. spec.orderId,
        "k=" .. spec.kind,
        "r=" .. concat(lineParts, ","),
        format("b=%d/%d", batch, of),
        "i=" .. encodeItems(spec.items),
    }
    -- p=: le posizioni delle righe "part", i reagenti che l'artigiano fa per
    -- le altre e non consegna. Per posizione, non per ricetta: la stessa
    -- ricetta puo' esserci anche ordinata per se'. Un lettore che non conosce
    -- il campo lo salta, come ogni campo.
    if #partLines > 0 then fields[#fields + 1] = "p=" .. concat(partLines, ",") end
    local supplies = encodeIds(spec.crafterSupplies)
    if supplies ~= "" then fields[#fields + 1] = "c=" .. supplies end
    if spec.recipient ~= nil then
        if not Codec.IsValidName(spec.recipient) then return nil, "invalid-recipient" end
        fields[#fields + 1] = "t=" .. spec.recipient
    end
    if spec.mode == "trade" then fields[#fields + 1] = "d=t" end
    -- s=: una consegna in parte, i craft fatti riga per riga. Un lettore che
    -- non conosce il campo vede una consegna e basta.
    if spec.kind == Codec.KIND_DELIVERY and type(spec.done) == "table" then
        if #spec.done ~= #lineParts then return nil, "invalid-done" end
        local done = {}
        for index, value in ipairs(spec.done) do
            local n = integer(value)
            if not n or n < 0 then return nil, "invalid-done" end
            done[index] = tostring(n)
        end
        fields[#fields + 1] = "s=" .. concat(done, ",")
    end
    local text = concat(fields, ";")
    return text .. ";h=" .. checksum(text)
end

local function decodePairs(value, allowNegative)
    local out = {}
    if value == "" then return out end
    for part in (value .. ","):gmatch("([^,]*),") do
        local id, n = part:match("^(%-?%d+)x(%d+)$")
        id, n = tonumber(id), tonumber(n)
        if not id or not n or n < 1 or id == 0 or (id < 0 and not allowNegative) then return nil end
        out[#out + 1] = { id, n }
    end
    return out
end

-- La riga del marcatore dentro un testo qualunque: l'ultima che comincia con RR
-- e un numero. Le righe sopra sono per le persone e possono dire qualunque cosa.
local function findMarkerLine(body)
    local found
    for line in (body .. "\n"):gmatch("([^\n]*)\n") do
        line = line:gsub("\r", ""):gsub("^%s+", ""):gsub("%s+$", "")
        if line:find("^RR%d+;") then found = line end
    end
    return found
end

-- Un nome di personaggio dentro il marcatore: niente separatori, niente barre
-- (l'escape di WoW), niente a capo. Gli spazi si', per "Nome Cognome".
Codec.NAME_MAX = 48
function Codec.IsValidName(name)
    return type(name) == "string" and name ~= "" and #name <= Codec.NAME_MAX
        and not name:find("[;=|,\r\n]")
end

-- Restituisce il marcatore letto, o nil e il motivo: no-marker (una lettera
-- normale), unknown-version, damaged, invalid.
function Codec.Decode(body)
    if type(body) ~= "string" or body == "" then return nil, "no-marker" end
    local line = findMarkerLine(body)
    if not line then return nil, "no-marker" end

    local version = tonumber(line:match("^RR(%d+);"))
    if version ~= Codec.VERSION then return nil, "unknown-version" end

    local text, hash = line:match("^(.*);h=(%x%x%x%x)$")
    if not text or checksum(text) ~= hash then return nil, "damaged" end

    local fields = {}
    for key, value in (text .. ";"):gmatch("(%a)=([^;]*);") do
        fields[key] = value
    end

    local marker = {
        version = version,
        orderId = fields.o,
        kind = fields.k,
    }
    if not Codec.IsValidId(marker.orderId) or not KINDS[marker.kind] then return nil, "invalid" end

    local lines = decodePairs(fields.r or "", true)
    if not lines or #lines == 0 then return nil, "invalid" end
    marker.lines = {}
    for i, pair in ipairs(lines) do
        marker.lines[i] = { recipeKey = pair[1], qty = pair[2] }
    end
    for index in (fields.p or ""):gmatch("(%d+)") do
        local line = marker.lines[tonumber(index)]
        if line then line.part = true end
    end

    local batch, of = (fields.b or ""):match("^(%d+)/(%d+)$")
    batch, of = tonumber(batch), tonumber(of)
    if not batch or not of or batch > of then return nil, "invalid" end
    marker.batch, marker.of = batch, of

    local items = decodePairs(fields.i or "", false)
    if not items then return nil, "invalid" end
    marker.items = {}
    for _, pair in ipairs(items) do
        marker.items[pair[1]] = (marker.items[pair[1]] or 0) + pair[2]
    end

    marker.crafterSupplies = {}
    for id in (fields.c or ""):gmatch("(%d+)") do
        marker.crafterSupplies[tonumber(id)] = true
    end
    if fields.t and Codec.IsValidName(fields.t) then marker.recipient = fields.t end
    marker.mode = fields.d == "t" and "trade" or "mail"
    if marker.kind == Codec.KIND_DELIVERY and fields.s then
        local done = {}
        for value in (fields.s .. ","):gmatch("([^,]*),") do done[#done + 1] = tonumber(value) end
        if #done == #marker.lines then marker.done = done end
    end
    return marker
end

-- Due insiemi di oggetti (id -> quantita') a confronto. Restituisce se
-- coincidono, e per ciascun id la differenza (arrivati - promessi) dove non e' 0.
function Codec.CompareItems(promised, arrived)
    local diff, same = {}, true
    for itemID, count in pairs(promised or {}) do
        local delta = (arrived and arrived[itemID] or 0) - count
        if delta ~= 0 then diff[itemID] = delta; same = false end
    end
    for itemID, count in pairs(arrived or {}) do
        if not (promised and promised[itemID]) and count ~= 0 then
            diff[itemID] = count; same = false
        end
    end
    return same, diff
end

-- I limiti del gioco sono in byte, e un nome con una lettera accentata ne
-- prende due: il taglio torna indietro fino all'inizio di un carattere, cosi'
-- non lascia mezzo carattere in fondo.
local function cutUtf8(text, bytes)
    if #text <= bytes then return text end
    local cut = math.max(0, bytes)
    while cut > 0 do
        local nextByte = text:byte(cut + 1)
        if not nextByte or nextByte < 0x80 or nextByte >= 0xC0 then break end
        cut = cut - 1
    end
    return text:sub(1, cut)
end
Codec.CutUtf8 = cutUtf8

local function shorten(text, bytes)
    if #text <= bytes then return text end
    local cut = cutUtf8(text, bytes - 3):gsub("%s+$", "")
    return cut .. "..."
end

-- Quanto resta per il testo delle persone accanto a questo marcatore, tolte
-- l'etichetta e la riga vuota: il conto di FitBody, per chi scrive il testo e
-- vuole sapere prima se ci sta (MailCompose).
function Codec.TextRoom(marker)
    if type(marker) ~= "string" then return 0 end
    return Codec.BODY_MAX - #(Codec.FOOTER .. "\n" .. marker) - 2
end

-- Il testo intero: le righe per le persone, una riga vuota, l'etichetta e il
-- marcatore. Se non ci sta, si accorcia il testo, mai il marcatore; se non ci
-- sta nemmeno l'etichetta, resta il marcatore da solo. nil se il marcatore da
-- solo e' troppo lungo: l'ordine ha troppe righe per una busta.
function Codec.FitBody(text, marker)
    if type(marker) ~= "string" or #marker > Codec.BODY_MAX then return nil end
    text = type(text) == "string" and text:gsub("|", "/") or ""
    local tail = Codec.FOOTER .. "\n" .. marker
    if #tail > Codec.BODY_MAX then return marker end
    local room = Codec.TextRoom(marker)
    if room < 4 then return tail end
    text = shorten(text, room)
    if text == "" then return tail end
    return text .. "\n\n" .. tail
end

-- Il testo per le persone: la busta senza l'etichetta e senza il marcatore,
-- per mostrarla a chi ha l'addon. found dice se c'erano; una lettera normale
-- torna com'e'.
function Codec.HumanText(body)
    if type(body) ~= "string" then return "", false end
    local kept, found = {}, false
    for line in (body .. "\n"):gmatch("([^\n]*)\n") do
        local bare = line:gsub("\r", ""):gsub("^%s+", ""):gsub("%s+$", "")
        if bare:find("^RR%d+;") or bare == Codec.FOOTER then
            found = true
        else
            kept[#kept + 1] = line
        end
    end
    if not found then return body, false end
    while #kept > 0 and kept[#kept]:find("^%s*$") do kept[#kept] = nil end
    return concat(kept, "\n"), true
end

function Codec.FitSubject(subject)
    subject = type(subject) == "string" and subject:gsub("|", "/") or ""
    return shorten(subject, Codec.SUBJECT_MAX)
end
