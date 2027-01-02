# Gathering tools: how a new gatherer gets the first one (2026-10-12)

Since this note, breaking a node by any damage gathers it
(`docs/design/designed-values.md`, "Gathering tools and group harvest"). The tool rule described below applies again to
pressing F on a node (1.2.2), and its tier to attacking a node as well (#2990): only nodes of tier 1 break without a tool.

`Harvest.Tools` (merged with crafting) requires a matching tool in the Tool slot
to gather Mining, Survivalist and Relic Hunter nodes. Nothing gave players a
tool, so a character who learned one of those could not gather.

## What retail did (from the client's data)

Not the trainer. The tradeskill's **first mission** hands the tool over. Source:
`Quest2.tbl` / `QuestObjective.tbl` / `Quest2Reward.tbl` (extracted into
`apps/bezgelor_data/priv/data/quests.json`, `quest_objectives.json`,
`quest_rewards.json`) and the en-US texts.

* Quests 9058 "Algoroc Mining Expedition", 9031 "Celestion Mining Expedition",
  9059 "Deradune ...", 9060 "Mining Expedition" (Ellevar), 9065 / 9066 / 9079 /
  9030 the Survivalist ones; the Relic Hunter ones are in the texts (en-US 483868, 492393, 492410; item
  17978). All are type 5 quests of level 10, given by the tradeskill trainer
  NPC in the zone's Tradeskill Hub ("Gallow", "Sylvan Glade", "Lightreach
  Mission").
* Objectives of 9058: (1) "Talk to <hub NPC> in Gallow to get your
  $(item=12631)" (objective type 3, Novice's Laser Pickaxe); (2) "Equip the
  $(item=12631)" (type 5); (3) "Collect 5 $(item=81821) from the iron node"
  (type 4). The quest text: "wants you to go on your first mining mission. Grab
  a [pickaxe] from [NPC] and get to work harvesting...". The completion texts of
  the Relic Hunter missions say "[NPC] gave you a shiny new [Novice's Relic
  Blaster], allowing you to extract omni-plasm". The Survivalist one: "Grab a
  [Novice's Laser Chainsaw] from [NPC]".
* The tools are ordinary items equipped in the Tool slot; the item tooltips say
  "Equip in your tool slot and right-click a mining node to use".
* The Trainer window's Lua (`TradeskillTrainer.lua`) only lists, learns and
  swaps tradeskills; it grants nothing. No vendor sells the Novice tools (none in
  `vendor_inventories.json`), and only one stray Quest2Reward gives one (quest
  5276, a level 10 test-zone quest rewarding the Novice's Laser Pickaxe).
* "Mining Basics" (5872, a flag 32768 tradeskill intro quest) asks the player to
  "harvest ore from iron nodes by attacking it"; a client text (en-US 222406)
  says "Unless you have a Laser Pickaxe, you're best off attacking the nodes
  for ore". These are leftovers of an earlier design and say nothing about
  requiring a tool for quest-only HarvestUnits.

So my first belief (the trainer grants it on learning) was only partly right: the
Tradeskill Hub's trainer NPC gives it as part of the first mission.

## What Bezgelor does (designed, see `docs/design/designed-values.md`, "Gathering tools")

* `BezgelorWorld.Harvest.StarterTools.grant/2`, called from
  `Tradeskills.learn/3`: learning Mining (13), Survivalist (15) or Relic Hunter
  (18) gives the Novice tool (12631, 16051, 17978) into the bags, unless the
  character already owns a tool for it (any tier, or the Multi-Tool, equipped,
  in the bags or the bank). The `ServerItemAdd` (reason Quest, as in retail's
  quest hand-over) is returned with the learn packets. A full bag mails it.
* `StarterTools.backfill/1`, called from `MapEntry.add_to_map/4` before the
  character's items are read: every *active* gathering tradeskill the character
  knows but has no tool for gets the same tool, once (idempotent).
* The player equips the tool (as the retail quest's "Equip the ..." objective
  says). Learning does not auto-equip.
* Nodes without TradeskillHarvestingInfo (the Fallen Trees of "A Fiery Escape", quest
  plants) need no tool: `Tools.check(nil, _)` is `:ok`. The zone quest test for the
  Fallen Tree and the day-one bot (which does not use tradeskill nodes) are
  unaffected.
* Telemetry `[:bezgelor, :tradeskill, :tool_granted]`, event
  `tradeskill.tool_granted`, log `[Tradeskill] granted the Novice tool`.

Open: the retail first-mission quests (talk to the hub NPC, equip, collect 5) are
not scripted; once the Tradeskill Hub quest chain is playable the grant could move
to the NPC and the learn-time grant become a fallback.

## Client test checklist

1. As Tester (any level), `!tradeskill learn 13`. The chat/inventory shows a Novice's
   Laser Pickaxe in the bags. Equip it in the Tool slot (Character window).
2. Right-click an iron node: the pickaxe's channel mines it until it breaks (#3226), and it is gathered. Without the pickaxe equipped the
   server says "You need a Laser Pickaxe equipped in your tool slot".
3. `!tradeskill learn 15` (swap with Mining if two are known) gives the chainsaw;
   `!tradeskill learn 18` the relic blaster.
4. Log out and in with a character that knew Mining before this change and has no
   pickaxe: the pickaxe is in the bags on arrival.
5. The Fallen Tree in "A Fiery Escape" can be activated without any tool.
