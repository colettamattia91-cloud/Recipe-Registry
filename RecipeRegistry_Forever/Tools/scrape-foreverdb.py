"""Trainer, venditori e NPC visti su Forever, dai dati pubblici di foreverdb.net.

Il sito serve JSON statici: `data/professions.json` elenca i mestieri,
`data/profguides/learn-<mestiere>.json` porta per ogni ricetta (chiave: lo
spellId) chi la insegna, chi la vende, chi la droppa, e una tabella degli NPC
con mappa e coordinate. `data/maps/zones.json` da' il nome di ogni mappa.

Il sito dichiara che trainer e venditori sono dati Classic (CMaNGOS) salvo
quelli "visti su Forever" dal suo addon companion, e lo segna campo per campo:

    fv   i nomi dei trainer visti insegnare la ricetta su Forever
    vo   i venditori visti venderla su Forever, per id NPC
    npcs[id][6]   1 se l'NPC e' stato visto su Forever

**Si prende solo quella parte.** La parte Classic l'abbiamo gia' da
foreverchanges e dal dataset TBC, e i drop dalle stesse fonti e da Wowhead
(contro il quale quelli di foreverdb concordano su due terzi, 18/11). Scelta
dell'utente del 18/11: foreverdb entra per ultimo, a riempire le righe vuote e
le coordinate mancanti.

**I drop (`d`), dal 07/12**, per le ricette che nessun'altra fonte riempie:
60 delle 233 vuote li hanno qui, quasi tutte ricette nuove di Forever, e fra
queste la Bottomless Reagent Bag che l'utente ha droppato a Stratholme. Il
builder li usa solo su una ricetta ancora vuota. I mob dei drop non sono nella
tabella NPC del sito, quindi la zona si cerca cosi': il boss in
`data/bosses.json` (chiave "<mappa>|<nome>"), la mappa nominata da
`data/dungeons.json`; per un mob qualsiasi la mappa dove cMaNGOS lo fa
nascere, se e' una sola ed e' un'istanza. E' anagrafica, come il livello del
mob che il builder prende dallo stesso DB. Fuori dalle istanze cMaNGOS da'
solo il continente, e la zona resta vuota.

**Dal 11/12 i drop visti su Forever** vengono dai file `sources/`, che dicono
voce per voce se e' Classic o osservata (vedi in fondo a main()); i "d" restano
in foreverdb-drops.tsv, e il builder li usa solo dopo, sulle ricette che
nemmeno i drop visti riempiono. E un venditore segnato "cl" non e' visto: e'
il dato Classic (Qia e la Major Stamina, 11/12).

Scrive quattro file in captures/:
    foreverdb-recipes.tsv     una riga per ricetta con un trainer o un venditore visti
    foreverdb-drops.tsv       una riga per ricetta con un drop "d", mob e zone
    foreverdb-seen-drops.tsv  una riga per ricetta e mob visto farla cadere su Forever
    foreverdb-npcs.tsv        gli NPC visti su Forever con mappa e coordinate

    python Tools/scrape-foreverdb.py
    python Tools/scrape-foreverdb.py --from <cartella con gli snapshot salvati>
"""
import argparse, json, os, re, sqlite3, subprocess, sys
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_RECIPES = os.path.join(HERE, "captures", "foreverdb-recipes.tsv")
OUT_DROPS = os.path.join(HERE, "captures", "foreverdb-drops.tsv")
OUT_NPCS = os.path.join(HERE, "captures", "foreverdb-npcs.tsv")
OUT_SEEN_DROPS = os.path.join(HERE, "captures", "foreverdb-seen-drops.tsv")
BASE = "https://foreverdb.net/data/"
# Lo stesso DB che build-acquisition-worksheet.py apre per il livello dei mob.
CMANGOS = os.path.join(os.path.dirname(os.path.dirname(HERE)), "RecipeRegistry", "tools",
                       "recipe-metadata", "snapshots", "tbc-2.5.5", ".cmangos", "tbcmangos.sqlite")

RECIPE_COLS = ["spellId", "recipeItemId", "profession", "sourceKind", "npcName", "zone",
               "x", "y", "faction", "notes"]
DROP_COLS = ["spellId", "recipeItemId", "profession", "sourceKind", "npcName", "zone",
             "bossDrop", "notes"]
NPC_COLS = ["npcId", "name", "title", "zone", "x", "y", "faction"]
SEEN_DROP_COLS = ["spellId", "recipeItemId", "npcId", "npcName", "count", "zone", "instance",
                  "bossDrop", "notes"]

SIDE = {"Alliance": "alliance", "Horde": "horde"}
# Il nome che il sito mette a un mob di cui non sa il nome ("NPC 250484", i
# mob nuovi di Forever). Al giocatore non dice niente: il mob resta senza nome.
PLACEHOLDER = re.compile(r"^NPC \d+$")


def loader(source_dir, save_dir):
    """Una funzione che da' il JSON di un percorso relativo a data/.

    Con --from legge i file salvati, con il nome piatto che il download da'
    (profguides/learn-x.json -> learn-x.json, maps/zones.json -> maps-zones.json).
    """
    def flat(path):
        return path.replace("profguides/", "").replace("/", "-")

    def load(path):
        if source_dir:
            with open(os.path.join(source_dir, flat(path)), encoding="utf-8") as f:
                return json.load(f)
        got = subprocess.run(["curl", "-sSL", "--max-time", "60", BASE + path],
                             capture_output=True, text=True, encoding="utf-8", errors="replace")
        if got.returncode != 0 or not got.stdout:
            raise SystemExit("download fallito: %s (%s)" % (path, got.stderr.strip()))
        if save_dir:
            with open(os.path.join(save_dir, flat(path)), "w", encoding="utf-8") as f:
                f.write(got.stdout)
        return json.loads(got.stdout)
    return load


def write_tsv(path, cols, rows):
    tmp = path + ".tmp"
    with open(tmp, "w", newline="", encoding="utf-8") as f:
        f.write("\t".join(cols) + "\n")
        for row in rows:
            f.write("\t".join(str(row.get(c, "")) for c in cols) + "\n")
    os.replace(tmp, path)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--from", dest="source", help="cartella con gli snapshot gia' scaricati")
    parser.add_argument("--save", help="cartella dove salvare gli snapshot scaricati")
    args = parser.parse_args()
    load = loader(args.source, args.save)

    zones = {z["m"]: z["n"] for z in load("maps/zones.json")["zones"] if "m" in z}
    index = load("professions.json")

    # Dove sta il mob di un drop: vedi la docstring.
    instances = {d["id"]: d["n"] for d in load("dungeons.json")}
    boss_map, boss_by_name = {}, {}
    for key, boss in load("bosses.json")["bosses"].items():
        map_id, _, boss_name = key.partition("|")
        for npc_id in boss.get("npc") or []:
            boss_map[npc_id] = int(map_id)
        boss_by_name.setdefault(boss_name.lower(), set()).add(int(map_id))
    spawn = sqlite3.connect(CMANGOS).cursor() if os.path.exists(CMANGOS) else None
    if spawn is None:
        print("attenzione: manca %s, i mob che non sono boss restano senza zona" % CMANGOS)

    def drop_place(npc_id, name):
        """(zona, e' un boss) del mob di un drop; zona vuota se non si sa."""
        if boss_map.get(npc_id) in instances:
            return instances[boss_map[npc_id]], True
        # Lo stesso boss con un altro id (le versioni dell'incontro): il nome
        # basta se porta a un'istanza sola.
        maps = boss_by_name.get(name.lower(), set())
        if len(maps) == 1 and next(iter(maps)) in instances:
            return instances[next(iter(maps))], True
        if spawn is not None:
            got = {m for (m,) in spawn.execute("select distinct map from creature where id=?",
                                               (npc_id,))}
            if len(got) == 1 and next(iter(got)) in instances:
                return instances[next(iter(got))], False
        return "", False

    recipes, drops, npcs, books, seen_drops = [], [], {}, [], []
    for prof in index["professions"]:
        data = load("profguides/learn-%s.json" % prof["slug"])
        if len(data["r"]) != prof["count"]:
            raise SystemExit("snapshot incompleto: %s" % prof["slug"])

        def place(npc_id):
            """Nome, zona, coordinate e fazione di un NPC, se la mappa ha un nome.

            Le mappe senza nome sono il continente (1414) e lo 0: coordinate su
            una mappa che non sappiamo nominare non dicono niente al giocatore.
            """
            npc = data["npcs"].get(str(npc_id))
            if not npc:
                return None
            name, title, side, map_id, x, y, seen = npc[:7]
            zone = zones.get(map_id, "")
            spot = {"npcId": npc_id, "name": name, "title": title or "",
                    "faction": SIDE.get(side, ""), "zone": zone, "x": "", "y": ""}
            if zone and (x or y):
                spot["x"], spot["y"] = "%.1f" % x, "%.1f" % y
            if seen and spot["x"]:
                npcs[npc_id] = spot
            return spot

        # Ogni NPC visto su Forever, anche quelli che nessuno ha ancora visto
        # vendere una ricetta precisa: la posizione e' comunque un'osservazione,
        # ed e' quella che serve a chi va a cercarlo.
        for npc_id in data["npcs"]:
            place(int(npc_id))

        for spell, r in data["r"].items():
            if r.get("book"):
                books.append((spell, int(r["book"])))
            # Solo le voci "drop": "world" e "object" stanno solo negli elenchi
            # lunghi delle ricette vanilla, e non si e' verificato cosa dicano.
            mobs = [e for e in r.get("d") or [] if e[0] == "drop" and e[1]]
            if mobs:
                where = [drop_place(e[3], e[1]) for e in mobs]
                # I mob senza nome escono dalla lista; se non ne resta
                # nessuno, la ricetta resta un drop, con le zone che si sanno.
                named = [(e, w) for e, w in zip(mobs, where) if not PLACEHOLDER.match(e[1])]
                if named:
                    names = " | ".join(e[1] for e, _ in named)
                    zone = " | ".join(w[0] for _, w in named) if any(w[0] for _, w in named) else ""
                else:
                    names, zone = "", " | ".join(sorted({w[0] for w in where if w[0]}))
                drops.append({
                    "spellId": spell, "recipeItemId": r.get("book") or "",
                    "profession": prof["slug"], "sourceKind": "drop",
                    "npcName": names, "zone": zone,
                    "bossDrop": "true" if all(b for _, b in where) else "",
                    "notes": "foreverdb, drop",
                })

            kind, spots = "", []
            if r.get("fv"):
                # fv da' i nomi; la posizione sta negli NPC trainer della
                # ricetta (tr, e trI dove il sito li ha dedotti), per nome.
                ids = [i for lst in (r.get("tr") or {}).values() for i in lst]
                ids += [i for lst in (r.get("trI") or {}).values() for i in lst]
                by_name = {}
                for i in ids:
                    spot = place(i)
                    if spot:
                        by_name.setdefault(spot["name"].lower(), spot)
                # Un nome che non e' fra i trainer della ricetta non si
                # tiene: e' il nome che ha letto un giocatore col client in
                # un'altra lingua ("Bengus Forjahonda" e' Bengus Deepforge in
                # spagnolo, 18/11), e non si saprebbe ne' scriverlo ne'
                # posizionarlo. Nessuna ricetta resta senza trainer per questo.
                kind = "trainer"
                spots = [by_name[n.lower()] for n in r["fv"] if n.lower() in by_name]
            elif r.get("vo"):
                # "cl" e' il segno che il sito mette al dato Classic che tiene
                # accanto a quelli visti; sulle quest lo scrive per esteso,
                # "Classic quest: nessuno l'ha ancora confermata su Forever".
                # Sta solo su ricette a scorta limitata (31 venditori, 11/12),
                # e fra loro Qia con la Major Stamina, che su Forever cade da
                # un mob: il venditore l'hanno visto, la ricetta in vendita no.
                kind = "vendor"
                for npc_id, offer in r["vo"].items():
                    if not offer.get("cl"):
                        spots.append(place(int(npc_id)) or {"name": ""})
                spots = [s for s in spots if s.get("name")]
            if not kind or not spots:
                continue

            def column(field):
                values = [str(s.get(field, "")) for s in spots]
                return " | ".join(values) if any(values) else ""

            recipes.append({
                "spellId": spell, "recipeItemId": r.get("book") or "",
                "profession": prof["slug"], "sourceKind": kind,
                "npcName": column("name"), "zone": column("zone"),
                "x": column("x"), "y": column("y"), "faction": column("faction"),
                "notes": "foreverdb, %s visto su Forever" % ("trainer" if kind == "trainer" else "venditore"),
            })

    # I drop VISTI su Forever, dal 11/12. Il campo "d" delle pagine-mestiere
    # mescola Classic e osservato (delle 668 righe: 309 solo viste, 191 solo
    # Classic, 168 tutte e due), e il sito lo etichetta "Classic data"; i file
    # sources/<oggetto % 64>.json dicono voce per voce da dove viene ("src"),
    # e quante volte l'hanno vista cadere ("seen"). Si prende "forever" e
    # basta: "community" sono i conteggi di un altro progetto, che l'utente
    # non ha scelto come fonte. Una riga per mob, come eglink-drops.tsv: le
    # due fonti le somma il builder.
    shards, unnamed = {}, 0
    for spell, book in books:
        shard = book % 64
        if shard not in shards:
            shards[shard] = load("sources/%d.json" % shard)
        for e in shards[shard].get(str(book)) or []:
            if e.get("src") != "forever" or e.get("t") != "drop" or not e.get("n"):
                continue
            # Un mob senza nome resta, senza nome: conta per dire quanti mob
            # la fanno cadere, e la zona puo' saperla lo stesso.
            name = "" if PLACEHOLDER.match(e["n"]) else e["n"]
            unnamed += not name
            # zones.json ha anche una zona senza mappa (Gates of Ahn'Qiraj, la
            # chiave None): una voce senza "m" non deve finire li'.
            world = zones.get(e["m"], "") if e.get("m") else ""
            zone, boss = drop_place(int(e["npc"]), e["n"])
            seen_drops.append({
                "spellId": spell, "recipeItemId": book, "npcId": e["npc"], "npcName": name,
                "count": e.get("seen") or 1, "zone": world or zone,
                "instance": "true" if zone and not world else "",
                "bossDrop": "true" if boss else "", "notes": "foreverdb, drop visto su Forever",
            })

    recipes.sort(key=lambda r: int(r["spellId"]))
    drops.sort(key=lambda r: int(r["spellId"]))
    seen_drops.sort(key=lambda r: (int(r["spellId"]), -int(r["count"]), r["npcName"]))
    write_tsv(OUT_RECIPES, RECIPE_COLS, recipes)
    write_tsv(OUT_DROPS, DROP_COLS, drops)
    write_tsv(OUT_SEEN_DROPS, SEEN_DROP_COLS, seen_drops)
    write_tsv(OUT_NPCS, NPC_COLS, sorted(npcs.values(), key=lambda n: (n["name"], n["npcId"])))

    print("ricette con trainer o venditore visti: %d -> %s" % (len(recipes), OUT_RECIPES))
    for kind, n in Counter(r["sourceKind"] for r in recipes).most_common():
        print("   %-8s %d" % (kind, n))
    mobs = sum(len(d["npcName"].split(" | ")) for d in drops)
    placed = sum(1 for d in drops for z in d["zone"].split(" | ") if z)
    print("ricette con un drop: %d -> %s (mob con la zona: %d su %d)"
          % (len(drops), OUT_DROPS, placed, mobs))
    print("drop visti su Forever: %d righe, %d ricette (mob senza nome: %d) -> %s"
          % (len(seen_drops), len({d["spellId"] for d in seen_drops}), unnamed, OUT_SEEN_DROPS))
    print("NPC visti con coordinate: %d -> %s" % (len(npcs), OUT_NPCS))


if __name__ == "__main__":
    main()
