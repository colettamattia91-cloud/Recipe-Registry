# Recipe Registry

**Your guild already knows how to make it. Recipe Registry tells you who.**

Stop asking "can anyone craft this?" in guild chat and waiting. Recipe Registry
builds a searchable directory of every recipe your guildmates know, keeps it up
to date by itself, and tells you who to whisper — who is online right now, and
who can help when they log back in. On Forever you can skip the waiting
altogether: order the craft by mail, and the result comes back by itself.

Available for **WoW: The Burning Crusade Classic Anniversary** and **WoW:
Forever**.

<!-- Demo GIF of a craft order: add it here once it has a public URL. -->

### At a glance

- **Find a crafter in seconds** — search a recipe, or a material you are
  holding, and see who in the guild can make it, online ones first.
- **Order crafts by mail** *(Forever)* — send the request and your materials
  from any mailbox. The crafter finds the order waiting, and the result finds
  its way back. Nobody has to be online at the same time.
- **Plan a crafting session** *(Forever)* — the Craft list adds up every
  material, counts what you already own, and shops for the rest at the auction
  house.
- **Zero upkeep** — open your professions once; the directory fills and syncs
  itself between everyone running the addon.
- **Your whole book in one table** — every recipe your professions can learn,
  what you already know, and where to go for the rest.
- **Tooltips that answer the question** — hover almost any craftable item and
  see who can make it.
- **Know the margin** — material cost, sale price and profit, with
  TradeSkillMaster or Auctionator.

---

## Search it like you think about it

Type the name of what you want. Or type a material you are sitting on and see
what it turns into. Filter to one profession, sort by rarity — or, on Forever,
by the skill level a recipe is learned at — star the crafts you ask about most
and keep them on top. Categories and subcategories drill
down through big professions without scrolling through hundreds of rows.

## Know who to ask, and when

Every recipe lists the guildmates who know it, online ones first. One button
whispers them. Another links the recipe to guild, party, raid or say — and hover
almost any craftable item in the game and the tooltip quietly tells you who can
make it, without opening anything.

## Order it by mail *(Forever)*

The one crafter who knows the recipe is offline again. Order it anyway.

Click **Order** next to their name in the recipe details, and the craft goes into
your Craft list. Choose how many, and for each material who provides it: you
send it, the crafter supplies it, or the crafter makes it from what you send. Then, at
any mailbox, click **Send**. The request and your materials leave together,
split over as many mails as they need, and a line in chat confirms what went
where.

On the other side, the crafter opens their mailbox and the order is simply
there, under **For others**, with your materials already out of the mail and in
their bags. One **Craft** button makes the next one: it opens the profession if
it is closed and counts each craft as it finishes. When everything is made,
**Mail result** sends it back. When it reaches you, the addon takes it out of
the mail and closes the order by itself.

The awkward cases are covered too:

- **Want it on an alt?** *Deliver to...* sends the result to another of your
  characters. Or have it handed over in person, with a trade — enchantments
  always are.
- **The crafter is online?** Put everything you want from them in the list,
  enchants included, and click **Ask**: they get the whole request at once, in a
  small window, and accept or decline it. Then trade with them: your materials go
  in the window by themselves, and later so do the finished items. Or mail them.
- **Not all of it can be made?** *Mail what's done* sends the crafts finished so
  far, with the materials left over.
- **None of it can be made?** *Refuse* sends your materials back.
- **A mail came back unopened?** The materials return to your bags, and the
  order says so.
- **Easy to forget?** Orders waiting for you get a reminder at login, and a
  count on the Craft list button.
- **What happened to that order?** The History tab keeps the last 50, sent and
  received.

Order mails read like an ordinary letter: the addon keeps its bookkeeping out of
sight.

## Plan a crafting session *(Forever)*

The Craft list is where a crafting session starts. Add recipes with **+ List**
next to your own name, or **Order** next to a guildmate's. Or import the recipes
you track, or TSM's crafting queue. It adds up everything they need and lays it
out: what is in your bags, what is in the bank, what is on your alts, what you
still have to get, and what that costs. **Search all** looks the missing
materials up at the auction house with Auctionator, or gives you a search string
for TSM. And when a craft costs more to make than to buy, the list tells you:
*cheaper ready-made*.

Raid potions every week? Save the list with a name and add it back in one click,
with its recipes, quantities and crafters. What is missing gets counted again
every time.

Open it with Shift-click on the minimap button, or with `/rr list`. At a mailbox
it opens by itself, next to your mail, whenever something is waiting to leave or
to arrive.

## See the whole book, not just what you know

The Collection tab is your own professions laid out end to end: every recipe
they can learn, the ones you already know ticked off, and the rest showing the
skill they ask against the skill you have. Each profession is headed with how
far along you are — "Blacksmithing (185/385)" — so you can see the holes at a
glance, and narrow the list to what you could go and learn today.

For the ones you are missing it tells you where to go: the trainer, the vendor,
the drop or the quest, the zone, and on Forever the map coordinates too.

## Know what a craft is worth before you make it

With TradeSkillMaster or Auctionator installed, the details panel adds what the
materials cost, what the result sells for, and what is left over. Vendor prices
are learned from merchants you visit, so vials, thread and spices are priced at
what you actually pay instead of whatever the auction house is asking. On
Forever, sort the recipes by profit and the best earners come first; on TBC, one
switch hides everything that comes out at a loss.

## It keeps itself current

Open a profession once and it is recorded. From then on the addon shares with
guildmates running it and takes their data in return, quietly, pacing itself so
the game stays smooth and holding off during combat and instances. Learn a new
recipe and it is in the directory within seconds — on Forever, without even
opening the profession window.

A Guild members tab shows who else is running the addon and on which version, so
you can tell someone out of date from someone who simply has not installed it.

---

## Getting started

1. Install it, and open each of your profession windows once.
2. Open the window from the minimap button or with `/rr`.
3. Ask a couple of guildmates to install it too — that is when it gets good.
4. On Forever, to order a craft: **Order** next to a crafter, then **Send** at a
   mailbox. That is all there is to it.

The first sync takes a moment in a large guild. After that you can forget it is
there.

## Commands

Most people only ever need `/rr`. The rest is there when you want it:

| Command | What it does |
|---|---|
| `/rr` | Opens the main window |
| `/rr list` | Opens the Craft list *(Forever)* — also Shift-click on the minimap button |
| `/rr orders` | Opens the orders guildmates sent you *(Forever)* |
| `/rr options` | Settings |
| `/rr rescan` | Queues a fresh profession scan |
| `/rr share guild` | Shares the selected recipe (also `party`, `raid`, `say`, `reply`) |
| `/rr prices <item>` | Checks market data for an item |
| `/rr adoption` | Prints who in the guild is running the addon |

## Which game you are on

**The Burning Crusade Classic Anniversary (2.5.x).** The full set, including
where every recipe is taught or sold — naming the trainer, vendor, drop or quest
and the zone it is in — which content phase brings it, and the specializations
that matter for picking the right crafter: Transmute Master, Armorsmith,
Spellfire Tailor, Dragonscale Leatherworker and the rest.

**WoW: Forever.** Its own recipe database, built from that game's content rather
than carried over from TBC: 2521 recipes across all twelve professions, with
Fishing, Herbalism and Skinning included because on Forever they have recipes of
their own. Where to learn each recipe, with map coordinates, is there and
growing: Forever does not ship that information in its game files, so it is
being collected in game, and the Collection tab says plainly that some of it is
still missing. The Craft list and craft orders are Forever-only. Content phases
and specializations are TBC-only for now.

Pick it up from CurseForge and the right build installs itself. Installing by
hand, extract the zip into `Interface/AddOns/` and keep the folder name the zip
came with.

## Optional, not required

Everything above works on its own. TradeSkillMaster or Auctionator add pricing
and the Craft list's auction house search — how good the prices are depends on
how fresh your market data is. With Syndicator or TSM, the Craft list also counts
what is on your alts.

Item names and icons can take a moment to appear the first time, while the game
fills its own item cache.

## Support the project

If Recipe Registry makes guild crafting smoother for you and your friends, you
can help keep it maintained:

[paypal.me/Kaedros](https://paypal.me/Kaedros)

Thank you — it genuinely helps.

## Feedback

Issues and ideas: [GitHub Issues](https://github.com/colettamattia91-cloud/Recipe-Registry/issues)

## Acknowledgments

Recipe Registry was originally inspired by GuildCrafts by dkruenbo. No
GuildCrafts code is included in this project.
