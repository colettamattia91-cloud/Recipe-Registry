# Changelog

All notable changes to this addon are documented in this file.

## [Unreleased]

## [0.4.0] - 2026-12-30

### Added

- **Request from the Craft list.** Add everything you want from a crafter,
  enchants included: one Request sends it all together, and they accept or
  decline once. No mailbox needed.
- **Craft requests pop up.** When a guildmate asks you, a small window with
  Accept and Decline shows up, with a sound. After 30 seconds it shrinks to a
  small label. In combat, dungeons, battlegrounds and raids it waits until you
  are out. You can turn it off in the options.
- **Trades fill themselves.** Your materials when you trade with a crafter who
  accepted, the finished items when you trade with who ordered them, six stacks
  at a time. For an enchant, the item you are wearing goes in the bottom slot.
  You always accept the trade yourself.
- **Orders handed over in a trade close by themselves,** and the enchants you do
  in a trade are counted.
- **Links in chat.** Order messages open the right window with a click, with no
  command to type.
- **Find each other faster.** Point at a row to see where the other player is,
  click it to whisper them.
- **A short tutorial.** Five tips the first time you install the addon, and one
  tip at a time for craft orders, the first time you need it. The "?" in the main
  window shows them again.
- **Two key bindings,** for the main window and the craft list. Set them in the
  game's Keybindings.

### Changed

- **48 recipes show updated information on where to get them.**
- **Syncing with the guild uses much less memory,** which could cause short
  stutters with many guildmates online.
- **Guildmates who haven't played for more than 14 days stay set aside**
  instead of being downloaded again after every reload.

## [0.3.1] - 2026-12-29

### Fixed

- **Lua error when opening the chat** ("attempt to perform arithmetic on a
  secret number value"), after the addon had opened it.

## [0.3.0] - 2026-12-27

### Added

- **Craft orders by mail.** "Order" next to a crafter puts the craft in your
  Craft list; Send at a mailbox mails the request with your materials. Choose
  who provides each material, and who gets the result.
- **Orders guildmates send you** wait under For others, with their materials
  already taken from the mail. Craft, then Mail result or Mark as traded, or
  Refuse and the materials go back.
- **Craft list.** It adds up the materials of the crafts you plan, counts your
  bags, bank and alts, and searches what is missing at the auction house. Open
  it with Shift-click on the minimap button or /rr list.
- **Craft button.** One click makes the next craft you have the materials for,
  opening the profession if needed, and counts the crafts as they finish.
- **Saved lists.** Save a Craft list with a name and add it back in one click.
- **Import tracked recipes and TSM's crafting queue** into the Craft list.
- **History** of the last 50 finished orders, sent and received.
- **A reminder at login** of the orders waiting for you, and their count on the
  Craft list button.

### Changed

- **Every button in the addon windows has the same dark style.**

### Fixed

- **Reagents sold by vendors are priced at what the vendor charges** once you
  have opened a vendor that sells them.

## [0.2.10] - 2026-12-27

### Fixed

- **Recipes you learned no longer go missing.** If some are, opening the
  profession once adds them.
- **Recipes bought together at a trainer are all recorded,** not only the last
  one.

## [0.2.9] - 2026-12-26

### Added

- **Sort recipes by profit.** The sort button opens a menu, and Profit puts
  the crafts that earn the most first. Crafts with no price go last.

### Changed

- **50 recipes show updated information on where to get them.**
- **A recipe found in a container names it.** It used to say only "Found in
  an instance".

### Removed

- **The "Profitable crafts only" filter.** Sorting by profit replaces it.

### Fixed

- **Window borders no longer lose a side at some interface scales.**

## [0.2.8] - 2026-12-19

### Added

- **34 more recipes show where to get them.**

## [0.2.7] - 2026-12-18

### Added

- **3 more recipes show where to get them.**
- **Coordinates for the vendors and trainers of 11 more recipes.**

### Changed

- **42 recipes show updated information on where to get them.**
- **Recipe data from game build 1.60.1.71542.** 1 recipe moves to a different
  category.

## [0.2.6] - 2026-12-15

### Added

- **21 more recipes show where to get them.**
- **Coordinates for the vendors and trainers of 9 more recipes.**

### Changed

- **78 recipes show updated information on where to get them.**
- **Recipe data from game build 1.60.1.71427.** 26 recipes need different
  reagents.

## [0.2.5] - 2026-12-12

### Added

- **2 more recipes show where to get them.**
- **Coordinates for the vendors and trainers of 87 more recipes.**

### Changed

- **72 recipes show updated information on where to get them.**
- **22 recipes no longer list vendors that don't sell them.**

## [0.2.4] - 2026-12-10

### Added

- **3 more recipes show where to get them.**
- **Coordinates for the vendors and trainers of 33 more recipes.**

### Changed

- **42 recipes show updated information on where to get them.**
- **Recipe data from game build 1.60.1.71346.** 191 recipes need different
  reagents.

## [0.2.3] - 2026-12-07

### Added

- **65 more recipes show where to get them.**
- **Coordinates for the vendors and trainers of 27 more recipes.**

### Changed

- **32 recipes show updated information on where to get them.**

## [0.2.2] - 2026-12-03

### Added

- **3 more recipes show where to get them.**
- **Coordinates for the vendors and trainers of 17 more recipes.**

### Changed

- **18 recipes show updated information on where to get them.**

## [0.2.1] - 2026-11-29

### Added

- **Column menus on the table headers.** Click the arrow next to a column
  name to sort by it or filter it, in the Collection and in Guild members.
  The arrow turns gold while that column's filter is on.
- **Options button in the main window.**
- **8 more recipes show where to get them.**
- **Coordinates for the vendors and trainers of 6 more recipes.**

### Changed

- **Right-click the minimap icon to open the options.** Shift-right-click
  shows the sync status.
- **21 recipes show updated information on where to get them.**

## [0.2.0] - 2026-11-26

### Added

- **Recipes you can get in more than one way show every way.** 165 recipes
  list each source on its own line, coloured by type, and the source filter
  finds a recipe under any of them.
- **Shift-click a recipe in the Collection to link it in chat.**
- **13 more recipes show where to get them.**
- **Coordinates for the vendors and trainers of 117 more recipes.**

### Changed

- **98 recipes show updated information on where to get them.**
- **Recipe data from game build 1.60.1.71139.** 4 recipes need different
  reagents.

## [0.1.10] - 2026-11-21

### Added

- **1 new recipe.**
- **15 more recipes show where to get them.**
- **Coordinates for the vendors and trainers of 27 more recipes.**

### Changed

- **15 recipes show updated information on where to get them.**
- **Recipe data from game build 1.60.1.71037.** 7 recipes changed: 6 moved to
  another category and 1 needs a lower skill to learn.

## [0.1.9] - 2026-11-18

### Added

- **76 more recipes show where to get them.**
- **Coordinates for the vendors and trainers of 301 more recipes.**

### Changed

- **11 recipes show updated information on where to get them.**

### Fixed

- **The Blueprint filter lists the 39 camp recipes and nothing else.** They
  also show the trainer, boss or vendor that gives them, where known.
- **Coordinates and factions stay with the right vendor.** On 57 recipes sold
  by several vendors, one vendor could show another's coordinates or faction.

## [0.1.8] - 2026-11-14

### Added

- **28 more recipes show where to get them.**

### Changed

- **16 recipes show updated information on where to get them.**
- **Recipe data from game build 1.60.1.70938.** 35 recipes changed, among them
  new difficulty thresholds on 28 and updated reagents on 5.
- **The recipe database takes less than half the memory it did.**
- **Your guildmates' recipes download about a third faster** when you join the
  guild or come back after a long break.
- **Downloads no longer get stuck on a guildmate who can't send them.**

## [0.1.7] - 2026-11-09

### Fixed

- **No more "No player named … is currently playing" lines in chat** when a
  guildmate logs out or reloads while recipes are being shared with them.

## [0.1.6] - 2026-11-08

### Added

- **47 more recipes show where to get them.**

### Changed

- **13 recipes show updated information on where to get them.**
- **Your guildmates' recipes show up again.** Unlike TBC's, Forever's servers
  were losing part of what the addon shares between guildmates. Everyone needs
  this version for it to work both ways.
- **Recipe updates from guildmates arrive faster**, and keep arriving while
  you level.

## [0.1.5] - 2026-11-06

### Changed

- **A guildmate who drops a profession stops showing it.** Both of you need
  this version.

## [0.1.4] - 2026-11-05

### Added

- **1 new recipe.**
- **74 more recipes show where to get them.**
- **An icon in the AddOns list.**

### Changed

- **Recipe data from game build 1.60.1.70790.** 60 recipes changed: 37 now
  show the skill needed to learn them, 19 moved to another category and 4 have
  updated reagents.
- **73 recipes are no longer hidden from Collection.**

### Fixed

- **Vendor names with quotation marks show correctly.**
- **Recipe difficulty colours follow the game's thresholds** on 2490 recipes.
- **190 recipes show the skill level Forever teaches them at**, and 36 show
  one for the first time.

## [0.1.3] - 2026-10-25

### Added

- **141 more recipes show where to get them.**

### Changed

- **65 recipes show updated information on where to get them.**
- **Recipe data from game build 1.60.1.70532.** 43 recipes changed, and 5
  that are no longer in the game are no longer listed as missing.
- **Each guild keeps its own crafters.** An alt outside your guild, or in
  another guild, no longer sees your guildmates' recipes, and a character with
  no guild sees only itself. Existing data moves to its guild the first time
  one of your characters logs in there.

## [0.1.2] - 2026-10-04

### Added

- **The window tells you when you are out of date.** When a guildmate runs a
  newer Recipe Registry, a yellow "Update available" appears next to the Sync
  light, and stays there until you update. Before, the only hint was one line
  in chat that was easy to miss. Thanks to Juliette for the idea.

### Changed

- **Recipe data from the latest beta build (1.60.1.70205).** Ten more recipes
  now tell you where they drop, among them the Filigreed tailoring patterns
  from Deadmines, Wailing Caverns and Blackfathom Deeps, Royal Tea, Bear
  Brisket and Sterling Silver Boots. Fifteen camp crafts no longer show a
  difficulty range, because this build no longer gives them one.

## [0.1.1] - 2026-09-26

### Fixed

- **The favourites star is back.** It was looked up in the folder of the TBC
  addon, which a Forever install does not have, so it showed nowhere.

### Changed

- **Sorting by skill level goes both ways.** The sort button now cycles through
  alphabetical, rarity, skill from lowest and skill from highest -- the last one
  being what you want when you are looking for something worth crafting now.
  Recipes with no known level stay at the bottom either way.
- **Your character is read the way the game names it.** First name and surname
  now come from the game's own name API instead of being pieced together, so a
  client update that changes how names are reported can no longer split you
  into two crafters.
- **Settings stay with your character.** The bundled AceDB library is updated to
  its WoW: Forever release, which files your settings under your full name
  rather than under the ruleset.

## [0.1.0] - 2026-09-25

The first release of Recipe Registry for WoW: Forever.

### Added

- **A recipe directory for the whole guild.** Search any recipe and see which of
  your guildmates can make it, without asking in chat. Everyone running the
  addon shares what their characters know, so the directory fills itself in and
  keeps up as people learn things.
- **Your professions are read and shared on their own.** Open a profession once
  and it is recorded. You never have to press a button to publish anything.
- **A recipe you learn appears by itself.** Learn a pattern in a dungeon and it
  is in the directory within seconds, wherever you are -- there is no need to go
  back to town and open the profession window for it to count.
- **All twelve professions, gathering ones included.** Alchemy, Blacksmithing,
  Cooking, Enchanting, Engineering, First Aid, Fishing, Herbalism,
  Leatherworking, Mining, Skinning and Tailoring. Fishing, Herbalism and
  Skinning have recipes of their own on this game, so they get a tab like
  everything else instead of being treated as professions with nothing in them.
- **A recipe database for this game's content.** 2519 recipes with their
  materials, what they produce, the skill level they are learned at and the
  point where they stop giving skill-ups. It is built from the game itself, so
  recipes added by a patch are in it rather than missing until someone updates
  the addon.
- **A Collection tab: your own professions' book.** Every recipe your
  professions can learn, with the ones you already know ticked off and the rest
  showing the skill they ask for against the skill you have. Each profession is
  a section you can fold away, headed with how far along you are.
- **Where to learn it.** The Collection tells you who teaches or sells each
  recipe, or where it drops -- with the zone, the map coordinates in a column of
  their own, and an Alliance or Horde mark on vendors only one side can reach.
  The Merchant's Favor quartermasters of both factions are in it.
- **Sort and filter the Collection by any column.** Left-click a header to sort
  by it, right-click to narrow the table: what you can learn today, what is
  still out of reach, only vendor recipes, only the ones needing a
  specialization.
- **Three ways to order the recipe list.** Alphabetical, by rarity, or by the
  skill level a recipe is learned at, lowest first.
- **Recipe details in one panel.** What it makes, what it takes, and every
  guildmate who can craft it, so you know who to whisper.
- **Crafters on item tooltips.** Hovering an item you cannot make says who in
  the guild can, in the tooltip, without opening the addon.
- **What a craft is worth.** With TradeSkillMaster or Auctionator installed, the
  details panel adds what the materials cost, what the result sells for and what
  is left over, and a switch keeps only the crafts that come out ahead.
- **Favourites.** Star the recipes you keep coming back to; they gather at the
  top of the profession list, above Alchemy.
- **A Guild members tab.** Who else is running the addon, and which version, so
  you can tell an out-of-date guildmate from one who simply has not installed it.
- **Stays out of the way when it matters.** The addon stops talking to other
  players while you are in an instance and picks up again when you leave.
- **A minimap button and `/rr`**, either of which opens the window.

### Known limitations

- **Where-to-learn data is partial.** Forever does not ship it in the game
  files, so it is being collected by hand, a vendor and a trainer at a time. Some
  recipes have no source yet, some have no coordinates, and a few entries may be
  wrong. The Collection says so at the top.
- **Some recipes have no skill level.** Where neither the recipe item nor the
  original game says what level a recipe is learned at, the column shows a dash
  instead of guessing.
