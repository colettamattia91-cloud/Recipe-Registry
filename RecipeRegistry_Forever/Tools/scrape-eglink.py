"""Venditori, trainer e drop visti su Forever, dai dati pubblici di EG Link.

EG Link e' un addon: registra quello che il giocatore vede -- le finestre dei
venditori e dei trainer che apre, i corpi che saccheggia -- e Efficient Games
pubblica il raccolto di tutti i giocatori in un repository, un JSON per
dataset e per build del client:

    data/index.json                              prodotti, build e dataset
    data/wowf/<build>/vendors.json               cosa vende ogni venditore aperto
    data/wowf/<build>/trainers.json              cosa insegna ogni trainer aperto
    data/wowf/<build>/loot.json                  cosa e' caduto da ogni mob
    data/wowf/<build>/npcs.json                  la fazione degli NPC
    data/wowf/<build>/creature_details.enUS.json il nome dei mob

**E' solo cio' che qualcuno ha visto**, e per questo vale piu' di ogni fonte
che ripete Classic: Formula: Enchant Chest - Major Stamina tutte le fonti la
davano da Qia, e su Forever cade da un mob (11/12).

E vale anche al contrario: un venditore di cui EG Link ha visto l'inventario,
e che la ricetta non l'aveva mai, non la vende. Pix Xizzix, che Wowhead dava
per le cinque fiale, e' stato aperto 13 volte in 7 build e non ha mai avuto una
ricetta. Il dubbio era la scorta limitata, che sparisce dalla lista quando e'
esaurita; misurato l'11/12, non pesa: dei 414 venditori-ricetta che foreverdb
ha visto per conto suo e di cui EG Link ha l'inventario, ne smentisce uno. Per questo
scrive anche l'elenco di tutti i venditori aperti, non solo di quelli che
vendono ricette, e il builder toglie a ogni fonte il venditore che vi e'
smentito.

Una build ha solo cio' che e' stato registrato su quella build: si sommano
tutte quelle del gioco live (`wowf`), non la beta (`wow_classic_beta`).

Le zone sono quelle di foreverdb (`maps/zones.json` per le mappe del mondo,
`dungeons.json` per le istanze, `bosses.json` per i boss), la stessa anagrafica
che usa scrape-foreverdb.py: EG Link da' solo gli id delle mappe, e dentro le
istanze nemmeno quelli (instance_of).

Scrive in captures/, una riga per NPC e ricetta:
    eglink-vendors.tsv    recipeItemId, il venditore, dove sta, fazione, scorta limitata
    eglink-trainers.tsv   spellId, il trainer, dove sta, fazione
    eglink-drops.tsv      recipeItemId, il mob, quante volte e' caduta, zona, se la zona e'
                          un'istanza, se e' un boss
    eglink-seen-vendors.tsv  ogni venditore di cui si e' visto l'inventario, con quante
                          volte, in quante build e l'ultima data: anche chi non vende
                          ricette
    eglink-mob-names.tsv  il nome dei mob che foreverdb-seen-drops.tsv lascia senza:
                          foreverdb non conosce i mob nuovi di Forever, EG Link si'
                          (15/12). Per averli tutti, scrape-foreverdb.py va lanciato
                          prima di questo

    python Tools/scrape-eglink.py
    python Tools/scrape-eglink.py --save <cartella>   tiene i JSON scaricati
    python Tools/scrape-eglink.py --from <cartella>   rilegge quelli salvati
"""
import argparse, csv, importlib.util, json, os, sqlite3, subprocess, statistics
from collections import Counter, defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
WORKSHEET = os.path.join(HERE, "acquisition-worksheet.tsv")
OUT_VENDORS = os.path.join(HERE, "captures", "eglink-vendors.tsv")
OUT_TRAINERS = os.path.join(HERE, "captures", "eglink-trainers.tsv")
OUT_DROPS = os.path.join(HERE, "captures", "eglink-drops.tsv")
OUT_SEEN_VENDORS = os.path.join(HERE, "captures", "eglink-seen-vendors.tsv")
OUT_MOB_NAMES = os.path.join(HERE, "captures", "eglink-mob-names.tsv")
FDB_SEEN_DROPS = os.path.join(HERE, "captures", "foreverdb-seen-drops.tsv")
BASE = "https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/main/data/"
FDB = "https://foreverdb.net/data/"
PRODUCT = "wowf"
# Lo stesso DB che build-acquisition-worksheet.py apre per il livello dei mob:
# qui da' il nome di un mob che nessun creature_details nomina.
CMANGOS = os.path.join(os.path.dirname(os.path.dirname(HERE)), "RecipeRegistry", "tools",
                       "recipe-metadata", "snapshots", "tbc-2.5.5", ".cmangos", "tbcmangos.sqlite")

NPC_COLS = ["npcId", "npcName", "zone", "x", "y", "faction"]
VENDOR_COLS = ["recipeItemId"] + NPC_COLS + ["limited", "notes"]
TRAINER_COLS = ["spellId"] + NPC_COLS + ["notes"]
DROP_COLS = ["recipeItemId", "npcId", "npcName", "count", "zone", "instance", "bossDrop", "notes"]
SEEN_VENDOR_COLS = ["npcId", "npcName", "visits", "builds", "lastSeen", "notes"]
MOB_NAME_COLS = ["npcId", "npcName"]
SIDE = {"Alliance": "alliance", "Horde": "horde"}


def loader(source_dir, save_dir):
    """Una funzione che da' il JSON di un URL, o None se il file non c'e'.

    Con --from legge i file salvati, col percorso appiattito
    (wowf/1.60.1.71346/vendors.json -> wowf-1.60.1.71346-vendors.json).
    """
    def flat(url):
        return url.replace(BASE, "").replace(FDB, "foreverdb-").replace("/", "-")

    def load(url):
        if source_dir:
            path = os.path.join(source_dir, flat(url))
            if not os.path.exists(path):
                return None
            with open(path, encoding="utf-8") as f:
                return json.load(f)
        got = subprocess.run(["curl", "-sSL", "--max-time", "120", "-w", "\n%{http_code}", url],
                             capture_output=True, text=True, encoding="utf-8", errors="replace")
        body, _, code = got.stdout.rpartition("\n")
        if got.returncode != 0:
            raise SystemExit("download fallito: %s (%s)" % (url, got.stderr.strip()))
        if code == "404":
            return None
        if code != "200" or not body:
            raise SystemExit("download fallito: %s (HTTP %s)" % (url, code))
        if save_dir:
            with open(os.path.join(save_dir, flat(url)), "w", encoding="utf-8") as f:
                f.write(body)
        return json.loads(body)
    return load


def write_tsv(path, cols, rows):
    tmp = path + ".tmp"
    with open(tmp, "w", newline="", encoding="utf-8") as f:
        f.write("\t".join(cols) + "\n")
        for row in rows:
            f.write("\t".join(str(row.get(c, "")) for c in cols) + "\n")
    os.replace(tmp, path)


def build_key(build):
    return tuple(int(p) for p in build.split("."))


def teaching_items(item_of_spell):
    """Oggetto visto -> oggetto-ricetta del foglio, per ogni oggetto che insegna
    una ricetta del foglio.

    Una ricetta puo' averne piu' d'uno: 40 sul client della 71346. Pattern:
    Stormcloth Gloves e' 10304 per il foglio, ma Gorhak e Molkar vendono
    254682, che insegna lo stesso spell; senza questa mappa li si dava per
    venditori aperti senza la ricetta (12/12). Il legame e' nel client:
    ItemEffect con TriggerType 6 (impara lo spell), legato all'oggetto da
    ItemXItemEffect. Il dataset e' quello del builder, MINING_REF, letto da li'
    perche' sia uno solo."""
    spec = importlib.util.spec_from_file_location(
        "builder", os.path.join(HERE, "build-acquisition-worksheet.py"))
    builder = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(builder)
    data = os.path.join(builder.MINING, "cache", "datasets", builder.MINING_REF)
    learns = {}
    with open(os.path.join(data, "ItemEffect.csv"), encoding="utf-8") as f:
        for r in csv.DictReader(f):
            if r["TriggerType"] == "6" and r["SpellID"] in item_of_spell:
                learns[r["ID"]] = r["SpellID"]
    canonical = {item: item for item in item_of_spell.values()}
    with open(os.path.join(data, "ItemXItemEffect.csv"), encoding="utf-8") as f:
        for r in csv.DictReader(f):
            if r["ItemEffectID"] in learns:
                canonical.setdefault(r["ItemID"], item_of_spell[learns[r["ItemEffectID"]]])
    return canonical


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--from", dest="source", help="cartella con i JSON gia' scaricati")
    parser.add_argument("--save", help="cartella dove salvare i JSON scaricati")
    args = parser.parse_args()
    load = loader(args.source, args.save)

    # Le ricette di cui ci importa, dal foglio: le stesse con o senza fonti.
    # Gli oggetti sono tutti quelli che le insegnano, scritti come l'oggetto
    # del foglio (teaching_items).
    item_of_spell, recipe_spells = {}, set()
    for r in csv.DictReader(open(WORKSHEET, encoding="utf-8"), delimiter="\t"):
        recipe_spells.add(r["spellId"])
        if r["recipeItemId"]:
            item_of_spell[r["spellId"]] = r["recipeItemId"]
    canonical = teaching_items(item_of_spell)

    zones = {z["m"]: z["n"] for z in load(FDB + "maps/zones.json")["zones"] if "m" in z}
    instances = {d["id"]: d["n"] for d in load(FDB + "dungeons.json")}
    boss_map = {}
    for key, boss in load(FDB + "bosses.json")["bosses"].items():
        for npc_id in boss.get("npc") or []:
            boss_map[int(npc_id)] = int(key.partition("|")[0])
    spawn = sqlite3.connect(CMANGOS).cursor() if os.path.exists(CMANGOS) else None

    def instance_of(npc_id):
        """L'istanza di un mob che EG Link ha visto cadere senza posizione.

        Dentro le istanze il gioco non dice dove sta il giocatore, e loot.json
        ha i corpi senza posizioni. Come in scrape-foreverdb.py: la mappa del
        boss secondo foreverdb, se no quella dove cMaNGOS fa nascere il mob,
        se e' una sola ed e' un'istanza. Fuori dalle istanze resta vuota."""
        if boss_map.get(npc_id) in instances:
            return instances[boss_map[npc_id]]
        if spawn is not None:
            got = {m for (m,) in spawn.execute("select distinct map from creature where id=?",
                                               (npc_id,))}
            if len(got) == 1 and next(iter(got)) in instances:
                return instances[next(iter(got))]
        return ""

    index = load(BASE + "index.json")
    builds = sorted(index["products"].get(PRODUCT, {}), key=build_key)
    if not builds:
        raise SystemExit("nessuna build %s nell'indice" % PRODUCT)

    unknown_maps = Counter()

    def where(positions):
        """(zona, x, y) dalle posizioni: la zona dove ce ne sono di piu', e le
        coordinate come mediana su quella mappa. Dentro un'istanza la mappa e'
        l'istanza e le coordinate non si danno: il giocatore ci entra e basta.
        Un'istanza si riconosce perche' x resta vuota."""
        votes = Counter()
        for p in positions:
            inst, ui = p.get("instance"), p.get("uiMap")
            if inst not in (None, 0, 1) and inst in instances:
                votes[("i", inst)] += 1
            elif ui in zones:
                votes[("m", ui)] += 1
            elif ui:
                unknown_maps[ui] += 1
        if not votes:
            return "", "", ""
        (kind, key), _ = votes.most_common(1)[0]
        if kind == "i":
            return instances[key], "", ""
        on = [p for p in positions if p.get("uiMap") == key and p.get("mapX") is not None]
        x = statistics.median(p["mapX"] for p in on) * 100
        y = statistics.median(p["mapY"] for p in on) * 100
        return zones[key], "%.1f" % x, "%.1f" % y

    # Tutte le build live, dalla piu' vecchia: per un NPC vincono le posizioni
    # e il nome della build piu' recente che lo ha visto.
    npc_info = {}                     # npcId -> {name, positions, faction}
    sold = defaultdict(dict)          # itemId -> {npcId: limited}
    opened = defaultdict(lambda: [0, set(), ""])   # npcId -> [visite, build, ultima data]
    taught = defaultdict(set)         # spellId -> {npcId}
    dropped = defaultdict(Counter)    # itemId -> {npcId: corpi in cui e' caduta}
    mob_pos = defaultdict(list)       # npcId -> posizioni dei corpi
    used = []
    for build in builds:
        datasets = index["products"][PRODUCT][build]
        if not any(d in datasets for d in ("vendors", "trainers", "loot")):
            continue
        used.append(build)
        path = BASE + "%s/%s/" % (PRODUCT, build)

        def remember(npc_id, name, positions):
            info = npc_info.setdefault(npc_id, {"name": "", "positions": [], "faction": ""})
            if name:
                info["name"] = name
            if positions:
                info["positions"] = positions

        if "vendors" in datasets:
            for npc_id, v in (load(path + "vendors.json") or {}).get("vendors", {}).items():
                remember(npc_id, v.get("name"), v.get("positions"))
                # Un inventario vuoto non e' un inventario visto: 11 delle 1503
                # aperture non hanno nemmeno un oggetto, e Werg Thickblade, che
                # vende due pattern di Leatherworking, c'e' solo cosi' (12/12).
                if v.get("entries"):
                    seen = opened[npc_id]
                    seen[0] += v.get("visits") or 1
                    seen[1].add(build)
                    seen[2] = max(seen[2], v.get("lastSeen") or "")
                for e in (v.get("entries") or {}).values():
                    item = canonical.get(str(e.get("itemId") or ""))
                    if item:
                        sold[item][npc_id] = sold[item].get(npc_id, False) or bool(e.get("limited"))
        if "trainers" in datasets:
            for npc_id, t in (load(path + "trainers.json") or {}).get("trainers", {}).items():
                remember(npc_id, t.get("name"), t.get("positions"))
                for spell in (t.get("services") or {}):
                    if spell in recipe_spells:
                        taught[spell].add(npc_id)
        if "npcs" in datasets:
            for npc_id, n in (load(path + "npcs.json") or {}).get("npcs", {}).items():
                if n.get("side") in SIDE:
                    npc_info.setdefault(npc_id, {"name": "", "positions": [], "faction": ""})
                    npc_info[npc_id]["faction"] = SIDE[n["side"]]
        if "loot" in datasets:
            for key, src in (load(path + "loot.json") or {}).get("sources", {}).items():
                # Solo i corpi: "npc:<id>" con |quest e |group, non |spell:
                # (scuoiatura, borseggio), non nodi, forzieri o contenitori.
                if not key.startswith("npc:") or "|spell:" in key:
                    continue
                npc_id = key.split("|")[0][4:]
                got = False
                for item, e in (src.get("items") or {}).items():
                    item = canonical.get(item)
                    if item and e.get("drops"):
                        dropped[item][npc_id] += e["drops"]
                        got = True
                if got:
                    mob_pos[npc_id].extend(src.get("positions") or [])

    # I nomi. loot.json non li ha, e vendors.json e trainers.json li hanno
    # nella lingua del client di chi li ha visti: Borya e Kithas arrivavano in
    # coreano (11/12). Quindi prima creature_details.enUS, la cache inglese del
    # client, dalla build piu' recente indietro finche' tutti hanno un nome;
    # poi il nome visto, se e' in caratteri latini; poi cMaNGOS. Chi resta
    # senza nome non si scrive.
    wanted = {npc for counts in dropped.values() for npc in counts}
    wanted |= {npc for sellers in sold.values() for npc in sellers}
    wanted |= {npc for teachers in taught.values() for npc in teachers}
    wanted |= set(opened)
    # I mob che foreverdb ha visto far cadere una ricetta ma non sa nominare:
    # 100 il 15/12, tutti nuovi di Forever, nessuno in cMaNGOS.
    fdb_unnamed = set()
    if os.path.exists(FDB_SEEN_DROPS):
        fdb_unnamed = {r["npcId"] for r in csv.DictReader(open(FDB_SEEN_DROPS, encoding="utf-8"),
                                                          delimiter="\t") if not r["npcName"]}
    wanted |= fdb_unnamed
    name_of = {}
    for build in reversed(used):
        missing = wanted - set(name_of)
        if not missing:
            break
        if "creature_details.enUS" not in index["products"][PRODUCT][build]:
            continue
        details = load(BASE + "%s/%s/creature_details.enUS.json" % (PRODUCT, build)) or {}
        for npc_id, c in (details.get("creatures") or {}).items():
            if npc_id in missing and c.get("name"):
                name_of[npc_id] = c["name"]
    for npc_id in wanted - set(name_of):
        seen = (npc_info.get(npc_id) or {}).get("name") or ""
        if seen and all(ord(ch) < 0x250 for ch in seen):
            name_of[npc_id] = seen
    if spawn is not None:
        for npc_id in wanted - set(name_of):
            got = spawn.execute("select name from creature_template where entry=?",
                                (int(npc_id),)).fetchone()
            if got:
                name_of[npc_id] = got[0]
    mob_name = name_of

    def npc_row(npc_id):
        info = npc_info.get(npc_id) or {"name": "", "positions": [], "faction": ""}
        zone, x, y = where(info["positions"])
        return {"npcId": npc_id, "npcName": name_of.get(npc_id, ""), "zone": zone, "x": x, "y": y,
                "faction": info["faction"]}

    vendors = []
    for item in sorted(sold, key=int):
        for npc_id, limited in sorted(sold[item].items(), key=lambda kv: int(kv[0])):
            row = npc_row(npc_id)
            if row["npcName"]:
                vendors.append(dict(row, recipeItemId=item, limited="true" if limited else "",
                                    notes="eglink, venditore visto"))
    trainers = []
    for spell in sorted(taught, key=int):
        for npc_id in sorted(taught[spell], key=int):
            row = npc_row(npc_id)
            if row["npcName"]:
                trainers.append(dict(row, spellId=spell, notes="eglink, trainer visto"))
    drops, unnamed = [], 0
    for item in sorted(dropped, key=int):
        for npc_id, count in dropped[item].most_common():
            if npc_id not in mob_name:
                unnamed += 1
                continue
            zone, x, _ = where(mob_pos[npc_id])
            if not zone:
                zone = instance_of(int(npc_id))
            drops.append({"recipeItemId": item, "npcId": npc_id, "npcName": mob_name[npc_id],
                          "count": count, "zone": zone,
                          "instance": "true" if zone and not x else "",
                          "bossDrop": "true" if int(npc_id) in boss_map else "",
                          "notes": "eglink, drop visto"})

    seen_vendors = [{"npcId": npc_id, "npcName": name_of[npc_id], "visits": visits,
                     "builds": len(builds_seen), "lastSeen": last, "notes": "eglink, inventario visto"}
                    for npc_id, (visits, builds_seen, last) in sorted(opened.items(), key=lambda kv: int(kv[0]))
                    if npc_id in name_of]

    write_tsv(OUT_VENDORS, VENDOR_COLS, vendors)
    write_tsv(OUT_TRAINERS, TRAINER_COLS, trainers)
    write_tsv(OUT_DROPS, DROP_COLS, drops)
    write_tsv(OUT_SEEN_VENDORS, SEEN_VENDOR_COLS, seen_vendors)
    mob_names = [{"npcId": npc_id, "npcName": name_of[npc_id]}
                 for npc_id in sorted(fdb_unnamed, key=int) if npc_id in name_of]
    write_tsv(OUT_MOB_NAMES, MOB_NAME_COLS, mob_names)
    print("build %s lette: %d (%s .. %s)" % (PRODUCT, len(used), used[0], used[-1]))
    print("venditori visti vendere una ricetta: %d righe, %d ricette -> %s"
          % (len(vendors), len({v["recipeItemId"] for v in vendors}), OUT_VENDORS))
    print("trainer visti insegnarla: %d righe, %d ricette -> %s"
          % (len(trainers), len({t["spellId"] for t in trainers}), OUT_TRAINERS))
    print("drop visti: %d righe, %d ricette (mob senza nome, saltati: %d) -> %s"
          % (len(drops), len({d["recipeItemId"] for d in drops}), unnamed, OUT_DROPS))
    print("venditori di cui si e' visto l'inventario: %d (senza nome, saltati: %d) -> %s"
          % (len(seen_vendors), len(opened) - len(seen_vendors), OUT_SEEN_VENDORS))
    print("mob che foreverdb non nomina: %d, con un nome qui: %d -> %s"
          % (len(fdb_unnamed), len(mob_names), OUT_MOB_NAMES))
    if unknown_maps:
        print("mappe che foreverdb non nomina (posizioni ignorate): %s"
              % ", ".join("%s x%d" % kv for kv in unknown_maps.most_common(10)))


if __name__ == "__main__":
    main()
