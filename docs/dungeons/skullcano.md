# Skullcano

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). Method in
`README.md`. Data: `apps/bezgelor_data/priv/data/instances/skullcano.json`.

## Sources

| Key | Source | Quality |
|---|---|---|
| [SCW] | https://wildstaronline-archive.fandom.com/wiki/Skullcano (snapshot https://web.archive.org/web/20250816223941/https://wildstaronline-archive.fandom.com/wiki/Skullcano) | Full walkthrough: trash, bosses, veteran notes, medals |
| [JH] | https://web.archive.org/web/20160409050007/http://www.jabbithole.com/public-events/no-merrier-place-than-hell-148, https://www.jabbithole.com/zones/skullcano-island-20 | Data-mined objectives, NPC names |
| [WF] | https://wildstar.fandom.com/wiki/Skullcano and the boss pages `/Stew-Shaman_Tugga`, `/Thunderfoot`, `/Bosun_Octog`, `/Mordechai_Redmoon_(Skullcano)` | Stubs: HP, ability names, quotes |
| [ACH] | https://wildstar.fandom.com/wiki/List_of_Skullcano_achievements | Achievements and titles |

No Dulfy guide exists for Skullcano, and no veteran HP or interrupt-armor numbers
were found. Videos: developer commentary https://www.youtube.com/watch?v=xlpdY24WjfM;
"Dev Plays Skullcano" https://www.youtube.com/watch?v=y7O-eCouQIc; veteran guide
https://www.youtube.com/watch?v=kyVluKeG4io; veteran silver guide
https://www.youtube.com/watch?v=Om4KvjGMxeo; veteran optionals/challenges run
https://www.youtube.com/watch?v=sUCkeZWbREQ; Mordechai explained
https://www.youtube.com/watch?v=9hILCb0H1s8.

## Overview

**Client identity (derived):**

- World.tbl row 1263: asset `Map\Skullcano`, name "Skullcano", type 11, flags 320, primeLevelMax 15, veteranTierScalingType 1, rewardRotationContentId 13.
- Chunk bounds [900, 900, 1100, 1100] (32-unit cells, origin cell 1024), so the playable box is roughly x -3968..2432, z -3968..2432 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 120 `.area` files under `Map/Skullcano/`; the ones with real geometry (>20 KB) are: 3b3d (130 KB), 3b3e (152 KB), 3b3f (76 KB), 3b40 (62 KB), 3b41 (26 KB), 3c3c (567 KB), 3c3d (297 KB), 3c3e (375 KB), 3c3f (601 KB), 3c40 (582 KB), 3c41 (445 KB), 3c42 (329 KB), 3c43 (69 KB), 3d3c (990 KB), 3d3d (2008 KB), 3d3e (3096 KB), 3d3f (2826 KB), 3d40 (2243 KB), 3d41 (553 KB), 3d42 (242 KB), 3d43 (128 KB), 3e3c (2083 KB), 3e3d (3937 KB), 3e3e (3791 KB), 3e3f (3563 KB), 3e40 (3776 KB), 3e41 (2679 KB), 3e42 (319 KB), 3e43 (29 KB), 3f3b (80 KB), 3f3c (1819 KB), 3f3d (3085 KB), 3f3e (2438 KB), 3f3f (2569 KB), 3f40 (4016 KB), 3f41 (3659 KB), 3f42 (945 KB), 3f43 (38 KB), 403c (1453 KB), 403d (2567 KB), 403e (2700 KB), 403f (3097 KB), 4040 (3537 KB), 4041 (2775 KB), 4042 (736 KB), 4043 (101 KB), 413c (377 KB), 413d (1035 KB), 413e (1041 KB), 413f (1702 KB), 4140 (824 KB), 4141 (976 KB), 4142 (157 KB), 4143 (211 KB), 423c (360 KB), 423f (30 KB), 4240 (747 KB), 4241 (669 KB), 4242 (71 KB), 4243 (400 KB), 4244 (40 KB), 433c (463 KB), 433d (246 KB), 433e (303 KB), 433f (417 KB), 4340 (384 KB), 4341 (330 KB), 4342 (506 KB), 4343 (508 KB), 4344 (40 KB), 443c (31 KB), 443d (72 KB), 443e (72 KB), 443f (58 KB), 4440 (31 KB), 4441 (72 KB), 4442 (22 KB), 0707 (154 KB), 0708 (111 KB), 0807 (106 KB), 0808 (115 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 1220 "Skullcano"; 1267 "Molten Chasm" (parent 4814); 1270 "Molten Cavern" (parent 4814); 1271 "Redmoon Central Shipping" (parent 1220); 1272 "Redmoon Entrenchment" (parent 1220); 1692 "Golden Cavern Storehouse" (parent 1272); 1912 "Redmoon Terraformer" (parent 1272); 4793 "Skullcano" (parent 4814); 4794 "Redmoon Central Shipping" (parent 1271).
- MatchingGameMap 8: "Skullcano", game type 11 "Dungeons - Level 35+" (team 5, level 35-50), recommended item level 35, achievement category 66.
- MatchingGameMap 14: "Prime: Skullcano", game type 87 "PRIME 0 Scaled Dungeons - Level 50+" (team 5, level 50-50), recommended item level 70, achievement category 66.
- MatchingGameMap 124: "Prime: Skullcano", game type 81 "PRIME Dungeons - Level 50+" (team 5, level 50-50), recommended item level 80, achievement category 66.
- InstancePortal 27: "Leave Skullcano", level 0-0, expected completion 0 min, portal type 3; portal creature(s) c32419.
- InstancePortal 28: "Travel to Skullcano", level 32-35, expected completion 45 min, portal type 1; portal creature(s) c32444.
- InstancePortal 43: "Leave Skullcano", level 0-0, expected completion 0 min, portal type 3; portal creature(s) c40772.

- Level: normal creatures 35, portal 32-35, queue 35 (derived, Creature2 24475,
  InstancePortal 28, MatchingGameType 11). The entrance must be discovered to
  unlock it in group finder (reference, [SCW]). Veteran creatures level 50 tier 5;
  Prime reuses them (derived); Skullcano joined the Prime rotation in patch 1.7.1,
  2017-05-03 (reference,
  https://web.archive.org/web/2017/https://massivelyop.com/2017/05/02/wildstar-patch-1-7-1-arrives-tomorrow-complete-with-expert-skullcano/).
- Open-world entrance: hover boat creature 32444 "Travel to Skullcano" at
  (3383.8, -949.6, -390.7) in Whitevale (world 51, area 227), rotation -1.08 rad
  (derived: NF world DB capture, `nf-worlddb/repo/Alizar/Whitevale.sql` line
  42258). West of Wigwalli Village (reference,
  https://www.elijaa.org/gaming_subdomain/2015/03/skullcano-dungeon-guide.html).
- Instance start: WorldLocation2 17870 (632.2, -997.6, -219.5), the quest
  location "Skullcano Island" (guess: the boat landing).
- Exit: 40772 (InstancePortal 43) and the boat 32419 (InstancePortal 27) (derived).
- Expected time 45 minutes (derived, InstancePortal 28); timer bonus 45 minutes
  (derived, objective 3203); silver needed 45 minutes at launch (reference, [SCW]).
- The world is large (chunk bounds 6,400 units square) because the volcano is
  modelled in full; only the zones listed are used.

## Layout and progression

Zones (derived, WorldZone): 1220 Skullcano (outer island), 4793 (Thunderfoot),
1270 Molten Cavern / 1267 Molten Chasm (the two branch paths), 1271 / 4794
Redmoon Central Shipping (Octog), 1272 Redmoon Entrenchment, 1692 Golden Cavern
Storehouse (Gruh'ar), 1912 Redmoon Terraformer (Mordechai).

1. **Lopp village and Tugga** (x 500-650, z -220 to -370). Stew-Shaman Tugga at
   WL18090 (508.5, -978.9, -367.9) (derived, objective 321): optional, always
   spawns (reference, [SCW]). Free 8 Lopp from Grim-Grim Foe Sacks (objective 335,
   derived).
2. **Thunderfoot** at WL18091 (153.9, -922.3, -519.8) (derived, objective 322:
   "Defeat Thunderfoot to open the way up to the volcano").
3. **Branch** (derived): objective 339 opens the Chasm Branch Door (24695, WL18143)
   or objective 340 the Cave Branch Door (24694, WL18153); TargetGroup 2616/2617 are
   labelled "e340 Path Selector". One of two paths opens (reference, [SCW]):
   - **Molten Cavern**: find and escort Chief Kaskalak (objectives 362/820/328,
     WL18273 and WL18110 r160, derived). A Molten Heat meter fills outside his
     bubble (Heat Dissipation Field 31223, 10 m, derived); vent flames (Heat Vent
     41293), Flame-Crazed Grim-Grim trails (Flame Trail 41315) and cave-ins
     (Collapse 41339) (derived spells; reference [SCW]); mine 10 lava cores
     (objective 338).
   - **Molten Chasm / Lava Field**: cross it (objective 329, Turnstile, WL18109
     r250, derived); moving fire telegraphs plus Laveka's circles at players' feet
     (reference, [SCW]; Dark Fireball 31067, Lava Spike 41332, Flame Wall 41285,
     Molten Wave 52347, derived); jump through 7 Primal Fire Essences (objective
     337).
4. **Redmoon Central Shipping**: free prisoners by killing Jailors (objective 336,
   WL18127 r160); Bosun Octog at WL18092 (-670.8, -877.2, -1003.2) (derived,
   objective 323: "Defeat Bosun Octog to reach the volcano's summit"). Then gather
   on the Redmoon Hauling Platform (objective 372, WL18879, derived).
5. **Redmoon Entrenchment** (WL18120 r160): 35 Redmoon kills (objective 334),
   cluster missile consoles (365, 3), the Golden Cavern Storehouse with
   Quartermaster Gruh'ar (440, WL19718) and his stash (441), and shiny objects
   (333, 5) (derived). QuestDirectionEntry 3958-3965 mark a path through the golden
   cavern (WL50953-50960, derived).
6. **Redmoon Terraformer**: "Fight your way through the cave that leads to the
   Eldan Terraformer" (objective 376), then Mordechai at WL18093 (-787.3, -692.7,
   -457.9) (derived, objective 324).

Order: Tugga (optional) -> Thunderfoot -> Molten Cavern or Lava Field -> Octog ->
Gruh'ar (optional) -> Mordechai (reference, [SCW]).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 148 "No Merrier Place Than Hell" (type 1, zone 1220):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 321 | KillTargetGroup | 1 | TG2599: 24493, 24898 | WL18090 (508.5, -978.9, -367.9) | 500 | optional | Defeat Stew-Shaman Tugga: Defeat Stew-Shaman Tugga before he destroys the Lopp |
| 322 | KillTargetGroup | 1 | TG2600: 24475, 24893 | WL18091 (153.9, -922.3, -519.8) | 500 | main | Defeat Thunderfoot: Defeat Thunderfoot to open the way up to the volcano |
| 323 | KillTargetGroup | 1 | TG2601: 24486, 24894 | WL18092 (-670.8, -877.2, -1003.2) | 500 | main | Defeat Bosun Octog : Defeat Bosun Octog to reach the volcano's summit |
| 324 | Script | 1 |  | WL18093 (-787.3, -692.7, -457.9) | 500 | main | Defeat Mordechai Redmoon |
| 328 | ParticipantsInTriggerVolume | 1 | TG2821: 26325 | WL18110 (-224.7, -869.5, -517.9) r160 | 0 | main | Escort Chief Kaskalak: Escort Chief Kaskalak through the Molten Cavern |
| 329 | Turnstile | 1 | TG2821 | WL18109 (35.0, -841.9, -920.7) r250 | 0 | main | Cross the Lava-Filled Chasm: Make your way across the Lava-Flooded Chasm |
| 333 | ActivateTargetGroupChecklist | 5 | TG2610: 24675 | WL50961 (-1133.0, -693.6, -350.6) | 300 | optional | Gather Shiny Objects of pure gold: Gather Shiny Objects of pure gold for the Lopp in the golden Redmoon cavern |
| 334 | KillTargetGroup | 35 | TG3947: 37751, 24578, 24579, 24580, 24581, 24618, 37752, 24913 ... | WL18120 (-1242.8, -706.0, -522.5) r160 | 300 | optional | Rid Skullcano of Redmoon Marauders: Rid Skullcano Island of the space pirate scourge, the Redmoon Marauders |
| 335 | ActivateTargetGroupChecklist | 8 | TG2627: 24679 |  | 300 | optional | Free captured Lopp: Free the Lopp captured by the Grim-Grim |
| 336 | Script | 13 |  | WL18127 (-418.9, -845.4, -960.3) r160 | 300 | optional | Free the Redmoon Prisoners: Defeat Redmoon Jailors to free the Redmoon Prisoners |
| 337 | Script | 7 | TG46: 2449 | WL18128 (63.6, -890.2, -890.8) r160 | 300 | optional | Gather Primal Fire Essences: Gather the Primal Fire Essences by jumping through them |
| 338 | KillTargetGroup | 10 | TG7766: 24680, 24921 | WL18129 (-229.1, -869.5, -518.5) r160 | 300 | optional | Mine Gold-Infused Lava Cores: Mine Gold-Infused Lava Cores in the Molten Cavern |
| 339 | Script | 1 | TG2616: 24695 | WL18143 (106.2, -921.7, -550.4) | 0 | main | Scriptee |
| 340 | Script | 1 | TG2617: 24694 | WL18153 (76.7, -920.7, -533.8) | 0 | main | Scriptee |
| 362 | ParticipantsInTriggerVolume | 0 | TG3953 | WL18273 (-42.0, -904.2, -460.5) | 0 | main | Find Chief Kaskalak: Find Chief Kaskalak at the entrance to the Molten Cavern |
| 364 | ActivateTargetGroup | 1 | TG2673 |  | 0 | path? | Find a better way across the Lava: Find a more efficient way across the Lava-Flooded Chasm |
| 365 | ActivateTargetGroupChecklist | 3 | TG2674: 25230 | WL18728 (-1274.1, -707.2, -649.6) r160 | 300 | optional | Hack the Redmoon's Cluster Missile Consoles: Hack the Redmoon's Cluster Missile Consoles to launch the Cluster Missiles |
| 372 | ParticipantsInTriggerVolume | 0 | TG2909 | WL18879 (-712.0, -879.7, -1001.0) | 0 | main | Everyone on the Redmoon Hauling Platform: Gather your party on the Redmoon Hauling Platform |
| 376 | ParticipantsInTriggerVolume | 1 | TG8218: 48189, 48187, 48186, 49883, 49884, 38086, 48478 | WL18093 (-787.3, -692.7, -457.9) | 0 | main | Reach the Eldan Terraformer: Fight your way through the cave that leads to the Eldan Terraformer |
| 440 | KillTargetGroup | 1 | TG2869: 24490, 24896 | WL19718 (-1187.2, -692.0, -360.5) | 500 | optional | Find Quartermaster Gruh'ar and take his stash: Find Quartermaster Gruh'ar and relieve him of his stash |
| 820 | TalkTo | 1 | TG3944 | WL18273 (-42.0, -904.2, -460.5) | 0 | main | Speak to Chief Kaskalak: Speak to Chief Kaskalak to escort him through the Molten Cavern |
| 838 | Script | 0 |  | WL18110 (-224.7, -869.5, -517.9) r160 | 300 | challenge | Survive the Molten Cavern's heat: Make your way through the Molten Cavern without anyone in the party dying from the extreme heat |
| 839 | Script | 0 |  | WL18109 (35.0, -841.9, -920.7) r250 | 300 | challenge | Avoid Laveka's attacks: Make your way across the Molten Chasm without any in the party being struck by Laveka |
| 840 | Script | 0 |  |  | 0 | challenge | Deathless in the Dungeon: Complete the Skullcano dungeon without any party members dying |
| 841 | Script | 1 |  | WL18093 (-787.3, -692.7, -457.9) | 300 | challenge, 600s limit | Mordechai Redmoon and the Terraformer: Stop Mordechai Redmoon before he activates the Terraformer |
| 941 | Script | 0 |  |  | 300 | challenge | Stew-Shaman Tugga's Diet: Stew-Shaman Tugga's Diet - Defeat Stew-Shaman Tugga without allowing him to eat any meat |
| 942 | Script | 0 |  |  | 300 | challenge | Jump... Jump Around: Jump... Jump Around - Defeat Thunderfoot without anyone in the group getting hit by Seismic Tremor |
| 943 | Script | 0 |  |  | 300 | challenge | Bury the Bosun: Bury the Bosun - Defeat Bosun Octog when he has 10 or more stacks of Broken Armor. |
| 944 | Script | 0 |  |  | 300 | challenge | Like Starin' at the Sun: Like Starin' at the Sun - Blind Mordechai with every terraformer overload without anyone in your party being blinded |
| 1989 | TalkTo | - | TG7028 |  | 0 | optional |  |
| 3203 | ScriptWithoutMax | 0 |  |  | 2500 | main | Timer Bonus: Complete Skullcano within 45 minutes for bonus points towards a medal. |
| 5179 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the dungeon: Guide the rookie through the dungeon for extra rewards! |
| 5345 | Script | 19 | TG14476: 75736 |  | 2000 | optional | Kill Enemies: Kill Enemies within Skullcano |

Objective 376's target group lists Grimvault creatures (Crazed Medic etc.); it
looks like a reused trigger-volume group (guess).

## Encounters

### Stew-Shaman Tugga (optional, objective 321)

- 24493 / 24898 (derived). 349,600 HP normal (reference, [WF]).
- **Caster phase**: Molten Rain (41016: thirteen 3 m circles); Magma Totems
  (summon 32664; the totem casts X-shaped Magma Plume 36005, 25k HP); **Into the
  Stew** (63303 -> 63304: a player rooted in the pot for 20 s until a quick-time
  break); interrupt (reference, [SCW], [WF]; derived spells).
- **Feeding Frenzy** below 75% ("Stew-Shaman Tugga enters a feeding frenzy!"):
  knockdown and disarm (Blast Force 36172: Subdue 7.5 s, derived), meat spills
  (Meat Wave 40981 summons Flesh of the Fallen 32616); **Devour Flesh** (41010)
  heals him and adds +10% damage per piece (derived; [WF] says +1%). Players eat
  meat to deny him (reference, [SCW], [WF]).
- Interrupt armor: the client sets it to 1 (43557), removes it (43556) and raises
  it by 1 on each interrupt (74841) (derived), matching "starts at 0 and gains +1
  per interrupt" in the frenzy (reference, [SCW]).
- Challenge 941 "Stew-Shaman Tugga's Diet": he eats no meat (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Magma Plume | 36005 | TD936+13 (square 3w x 3l; square 4w x 3l x6; square 3w x 4l x6; cross 3w x 26l) | cast 2.3s | dmg magic 3, Knockdown 2s, forced move, ->s63270, npc delay 1000ms, despawn | `e321 - Tugga - Magma Totem - Proxy` | derived |
| Magma Totem | 36012 |   | chan 60s | ->s36005, forced move | `e321 - Tugga - Magma Plume Totem - Base n Channel` | derived |
| Eating... Something | 36024 |   | cast 2s, chan 2.1s | ->s80371, despawn | `e321 - Tugga - Eat Meat - Player` | derived |
| Magma Totem | 36025 |   | cast 1.5s | summon c32664 | `e321 - Tugga - Magma Totem - Base - Summon` | derived |
| Summon Magma Totems | 36033 |   | cast 2s | summon c32664, npc delay 1500ms | `e321 - Tugga - Magma Plume Totems X 4 - Base n` | derived |
| Meat Cast | 36034 |   |  | forced move | `e321 - Tugga - Meat Cast - Base` | derived |
| Meat Summon (One) | 36035 |   |  | summon c32616 | `e321 - Tugga - Meat Summon - Base` | derived |
| Fiery Bolt | 36097 |   | cast 0.333s | dmg magic 0.65N/1.9V | `e321 - Tugga - Fire Bolt - Skullcano` | derived |
| Summon Magma Totem | 36119 |   | cast 2s | summon c32664, npc delay 1500ms, summon c38592 | `e321 - Tugga - Magma Plume Totem - All Players- Base n` | derived |
| Blast Force | 36172 |   | cast 2s, chan 2.5s | dmg magic 1.5N/2V, Knockdown 1.5s, forced move, Subdue 7.5sV | `e321 - Tugga - Blast Force - Base` | derived |
| Eating Signal - Busy | 36188 |   | chan 5s |  | `Stew-Shaman Tugga - Eat Meat Signal - Cast Start` | derived |
| Meat Wave | 40981 |   |  | summon c32616 | `e321 - Tugga - Meat Wave - Base` | derived |
| Magma Totem Pair | 40988 |   | cast 1.5s | summon c32664 | `e321 - Tugga - Magma Totem Pair - Base` | derived |
| Magma Totem Trio | 40989 |   | cast 1.5s | summon c32664 | `e321 - Tugga - Magma Totem Trio - Base` | derived |
| Devour Flesh | 41010 |   | cast 2s, chan 2.1s | heal, despawn, DmgDealtPhys=1.1, DmgDealtTech=1.1, DmgDealtMagic=1.1 | `e321 - Tugga - Devour Flesh - Base` | derived |
| Molten Rain | 41016 | TD2722+12 (circle r3 x13) | cast 2s, chan 2.5s | dmg magic 2.75, ->s39283, npc delay 1500ms, ->s63270 | `e321 - Tugga - Molten Rain - Base` | derived |
| Feeding Frenzy Buff | 41531 |   |  |  | `e321 - Tugga - Feeding Frenzy Buff - Base` | derived |
| Remove Tugga's IA | 43556 |   |  | InterruptArmor=0 | `e321 - Tugga - Remove Tugga's IA - Base` | derived |
| Reset Tugga's IA | 43557 |   |  | InterruptArmor=1 | `e321 - Tugga - Reset Tugga's IA - Base` | derived |
| Granok Stew | 50009 |   |  | dmg phys DoT 0.05N/0.1V | `e321 - Tugga - Granok Stew - Base` | derived |
| Burning | 63270 |   |  | dmg magic DoT 0.3N | `e321 - Tugga - Burning - Base` | derived |
| Into the Stew | 63303 |   | cast 1.5s |  | `e321 - Tugga - Into the Stew - Base` | derived |
| Into the Stew | 63304 |   |  | forced move, AbilityRestriction 20s, Root 20s, prop163=0, ->s70841 | `e321 - Tugga - Into the Stew - CC` | derived |
| Into the Stew | 63308 |   |  |  | `e321 - Tugga - Into the Stew - CSI` | derived |
| Into the Stew | 63327 |   |  |  | `e321 - Tugga - Into the Stew - CSI Controller` | derived |
| Into the Stew | 63353 |   |  | forced move | `e321 - Tugga - Into the Stew - Eject Player` | derived |
| Into the Stew | 63356 |   |  |  | `e321 - Tugga - Into the Stew - Eject Signal` | derived |
| Magma Totem | 70836 |   |  | Tether | `e321 - Tugga - Magma Totem - Tether` | derived |
| Into the Stew | 70841 |   |  |  | `e321 - Tugga - Into the Stew - CC Removal` | derived |
| [HIDDEN] OnInterrupt Proc | 74840 |   |  | proc | `e321 - Tugga - OnInterrupt Proc - Base` | derived |
| [HIDDEN] Increase Interrupt Armor | 74841 |   |  | InterruptArmor=1 | `e321 - Tugga - Increase Interrupt Armor - Base` | derived |
| [HIDDEN] Remove Increased Interrupt Armor | 74842 |   |  | ->s43557 | `e321 - Tugga - Remove Increased Interrupt Armor - Base` | derived |
| [HIDDEN] Skip LoS Fluff Ranged Auto-Attack | 74843 |   |  |  | `e321 - Tugga - Skip LoS Fluff Ranged Auto-Attack - Base` | derived |
| Feeling... full? | 80371 |   | chan 2.1s | prop162=0.15, DmgDealtPhys=0.15, DmgDealtMagic=0.15, DmgDealtTech=0.15 | `e321 - Tugga - Eat Meat - Player - Buff` | derived |

### Thunderfoot (objective 322)

- 24475 / 24893 (derived). 355,700 HP normal (reference, [WF]).
- Players cannot interrupt him. Destroying a **Colossal Mushroom** (33071) with
  one of his attacks stuns him into a Moment of Opportunity (reference, [SCW];
  Moment of Opportunity 31147, 5 s, derived).
- Swipe: 20 m, 95 degree frontal cleave (36309/36310, derived).
- **Thunder Pound** (36341: two 8 m circles in front, derived): dodge, then jump
  on impact, because it triggers **Seismic Tremor** (36437, a 100 m circle,
  derived) (reference, [SCW]).
- **Pulverize** (36283: a 15 m circle he leaps into, also followed by Seismic
  Tremor, derived): get out and jump (reference, [SCW]).
- **Enraging Fury** (36324: +20% per cast, derived): stacking soft enrage; veteran
  spawns no new mushrooms (reference, [SCW]).
- Adds and hazards: Spore Clouds (33079), Grim-Grim Doomcaller hazard (33084),
  Grim-Grim Sacrificers (33164/33172) (derived).
- Challenge 942 "Jump... Jump Around": nobody hit by Seismic Tremor (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Moment of Opportunity | 31147 |   |  | Vulnerability 5s | `e322 - Thunderfoot - Interrupt MOO - 5s - Skullcano` | derived |
| Pulverize | 36283 | TD1065 (circle r15) | cast 1.5s | dmg phys 3/4, forced move, ->s36437, npc delay 2800ms | `e322 - Thunderfoot - Pulverize - Base N` | derived |
| Swipe | 36309 | TD1081 (cone 20l 95deg) | cast 1.4s | dmg phys 0.9/1.8 | `e322 - Thunderfoot - Auto-Attack #1 L2R` | derived |
| Swipe | 36310 | TD1081 (cone 20l 95deg) | cast 1.5s | dmg phys 1.2/1.8 | `e322 - Thunderfoot - Auto-Attack #2 R2L` | derived |
| Spore Cloud | 36320 | TD1098+1 (circle r4 x2) | cast 3s, chan 5s | dmg magic DoT 0.5N/1.5V, despawn | `e322 - Thunderfoot - Spore Cloud` | derived |
| Enraging Fury | 36324 |   | cast 2s | prop138=0.2N, npc delay 1500ms, prop139=0.2N, prop140=0.2N | `e322 - Thunderfoot - Enraging Fury (N/V)` | derived |
| Summon Spore | 36332 |   | cast 1s | summon c33079, summon c59974 | `e322 - Thunderfoot - Summon Spore Cloud` | derived |
| Fire Storm | 36339 | TD1584+1 (circle r4 x2) | cast 1.5s, chan 2.5s | dmg magic 0.88N/1.25V | `e322 - Thunderfoot - Moodie - Fire Storm` | derived |
| Thunder Pound | 36341 | TD1100+1 (circle r8 x2) | cast 1.5s | dmg phys 3/4, ->s36437 | `e322 - Thunderfoot - Thunder Pound - Primary Grow Shroom` | derived |
| Summon Mushroom | 36380 |   | cast 1s | summon c33071 | `e322 - Thunderfoot - Summon Mushroom` | derived |
| Antigen Rupture | 36386 | TD1135 (circle r20) | cast 0.25s | dmg magic 1.35N/4.25V | `e322 - Thunderfoot - Mushroom - Antigen` | derived |
| Summon Moodie | 36387 |   |  | summon c33172 | `e322 - Thunderfoot - Summons Moodies (Veteran)` | derived |
| Seismic Tremor | 36437 | TD1137 (circle r100) |  | dmg phys 0.55/1.5, forced move | `e322 - Thunderfoot - Seismic Tremor` | derived |
| Scale Mushroom | 40849 |   |  | scale | `e322 - Thunderfoot - Scale Mushroom` | derived |
| Thunder Pound | 40909 | TD9522+1 (circle r8 x2) | cast 1s | dmg phys 3/3.75, ->s36437 | `e322 - Thunderfoot - Thunder Pound - Secondary No Grow Shroom` | derived |
| [SK] Thunderfoot - Challenge - Failure Signal | 63355 |   |  |  | `e322 - Thunderfoot - Challenge - Failure Signal` | derived |
| [SK] Thunderfoot - Challenge - Failure Signal | 69343 |   |  |  | `Thunderfoot - Challenge - Failure Signal` | derived |
| Momentum | 69748 |   |  | proc | `e322 - Thunderfoot - Momentum Removal Proc - Base` | derived |
| Momentum | 69749 |   |  |  | `e322 - Thunderfoot - Momentum Removal - Base` | derived |
| Momentum | 69750 |   |  | MoveSpeed=1.1 | `e322 - Thunderfoot - Momentum - Buff Proxy` | derived |
| Momentum | 69751 |   |  | ->s69750, ->s69748 | `e322 - Thunderfoot - Momentum - Base` | derived |
| Player Spores - DNT | 80253 |   | chan 10s | summon c33079 | `e322 - Thunderfoot - Player Spores - DNT` | derived |

### Laveka and the Molten Chasm, Molten Cavern escort

Not boss fights: environmental gauntlets on the two branch paths (reference,
[SCW]). Laveka (24488 / 34551) casts from the chasm; challenge 839 is "without
any in the party being struck by Laveka" and 838 is surviving the cavern heat
(derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Dark Fireball | 31067 | TD1612 (circle r3.5) | cast 0.5s | ->s39422 | `e329 - Molten Chasm - Dark Fireball - Laveka` | derived |
| Dark Fireball | 39422 | TD2198 (circle r3.5) |  | dmg magic 1N/3V, Knockdown 2.5sV, ->s75846 | `e329 - Molten Chasm - Dark Fireball - Damage Proxy` | derived |
| Flame Wall | 41285 | TD2790 (square 30w x 6l) | chan 60s | dmg phys 1N/3V, ->s52947 | `e329 - Molten Chasm - Flame Wall` | derived |
| Lava Spike | 41332 | TD2817 (circle r2.5) | cd 3s | dmg magic 0.4N/1.25V, Knockback, ->s40192 | `e329 - Molten Chasm - Lava Spike` | derived |
| Magma Totems | 41344 |   | cast 1.5s | summon c51380, summon c51382 | `e329 - Molten Chasm - Magma Totem Pair` | derived |
| Magma Totem | 51944 |   | chan 60s | ->s51946, forced move | `e329 - Molten Chasm - Magma Totem - Base n` | derived |
| Magma Plume | 51946 | TD933+13 (cross 3w x 26l; square 3w x 3l; square 4w x 3l x6; square 3w x 4l x6) | cast 1.5s | dmg magic 10N/30V, Knockdown 2s, forced move | `e329 - Molten Chasm - Magma Totem - Proxy` | derived |
| Molten Tide | 52093 | TD7139 (square 2.8w x 25l) | chan 180s | dmg magic 1N/3V, ->s52947 | `e329 - Molten Chasm - Molten Tide - Channel Proxy` | derived |
| Molten Tide | 52098 |   | cast 180s | forced move, ->s52093 | `e329 - Molten Chasm - Molten Tide - Base` | derived |
| Molten Wave | 52347 | TD7149+5 (square 5w x 4l x6) | chan 60s | dmg magic 1N/3V, ->s52947 | `e329 - Molten Chasm - Molten Wave` | derived |
| Melted Armor | 52940 |   |  | dmg magic DoT 0.3, prop42=0.5 | `e329 - Molten Chasm - Melted Armor` | derived |
| Fluff Buffer | 52947 |   |  |  | `e329 - Molten Chasm - Fluff Buffer` | derived |
| Scorching Embers | 53442 | TD7555 (circle r5) | chan 180s | dmg magic 2N/6V | `e329 - Molten Chasm - Scorching Embers` | derived |
| Blazing Slag | 53451 | TD7560 (circle r2) |  | ->s53452 | `e329 - Molten Chasm - Blazing Slag - Targeted (NPC)` | derived |
| Blazing Slag | 53452 | TD7561 (circle r2) |  | dmg magic 1N/3V | `e329 - Molten Chasm - Blazing Slag - AE Proxy` | derived |
| Blazing Slag | 53456 |   | chan 180s | ->s53509 | `e329 - Molten Chasm - Blazing Slag - Base` | derived |
| Blazing Slag | 53509 | TD7560 (circle r2) | cast 1s | ->s53452 | `e329 - Molten Chasm - Blazing Slag - Targeted (Player)` | derived |
| Molten Wave - Base | 54570 |   |  | ->s52347 | `e329 - Molten Chasm - Molten Wave` | derived |
| Scorching Embers - Base | 54586 |   |  | ->s53442 | `e329 - Molten Chasm - Scorching Embers` | derived |
| Fireball Fluff | 75846 |   |  |  | `e329 - Molten Chasm - Fireball KD Immunity` | derived |
| Despawn Target | 77541 |   |  | despawn | `e329 - Molten Chasm - Despawn Target - DNT` | derived |

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Propulsion Drive | 30973 |   |  | MoveSpeed=2 | `e328 - Propulsion Drive - Skullcano - Lava Tube` | derived |
| Molten Heat | 31222 |   |  | dmg magic DoT 0N/0V | `e328 - Lava Tube - Molten Heat - Skullcano` | derived |
| Heat Dissipation Field | 31223 | TD9635 (circle r10) |  |  | `e328 - Lava Tube - Heat Dissipation Field - Skullcano` | derived |
| Heat Vent | 41293 | TD2793 (rect 5w x 15l) | chan 5.5s | dmg phys 1.8 | `e328 - Lava Tube - Heat Vent - Base` | derived |
| Flame Trail | 41315 |   |  | ->s41316 | `e328 - Lava Tube - Flame Trail - Base` | derived |
| Flame Trail | 41316 | TD2805+1 (circle r2; circle r3) | chan 30s | dmg tech 2.5N/2.5V | `e328 - Lava Tube - Flame Trail - Proxy Field` | derived |
| Collapse | 41339 | TD2821 (circle r3.2) | cast 3s | dmg phys 3, Knockdown 3s | `e328 - Lava Tube - Collapse - Base` | derived |
| Heat Dissipation Field | 52729 |   | chan 180s | ->s52739 | `e328 - Lava Tube - Heat Dissipation Field - Skullcano - Proxy Channel` | derived |
| Heat Dissipation Field | 52739 |   | chan 180s |  | `e328 - Lava Tube - Heat Dissipation Field - Skullcano - Proxy Fluff` | derived |
| Explosive Shot | 63701 |   | cast 180s | Root | `e328 - Lava Tube - Explosive Shot - Base` | derived |
| Explosive Shot | 63708 |   |  |  | `e328 - Lava Tube - Explosive Shot - Signal Proxy` | derived |
| Explosive Shot | 63805 | TD9645 (circle r10) |  | dmg phys 3N/3V | `e328 - Lava Tube - Explosive Shot - Damage Proxy` | derived |
| Heat Nullification | 69747 |   |  |  | `e328 - Lava Tube - Heat Nullification` | derived |

### Bosun Octog (objective 323)

- 24486 / 24894 (derived). 327,000 HP normal; Ink Shield below 70% (reference,
  [WF]).
- **Phase 1** (reference, [SCW]): **Hookshot** (31283: 60 m line grip, 2 s stun,
  derived) always followed by **Shred** (41850, interruptible); **Bird Swoop /
  Aerial Bombardment** (Scab Stab 41443: 10 m x 100 m lines, knockdown, derived;
  Scab is the parrot 39152); **Razooki** the monkey drops in a pod (Monkey Drop Pod
  41455: 12.5 m circle, derived), cleaves, then flings excrement unless killed.
  Veteran **Monkey Mines** (63339 -> 33556): each detonation gives Octog Broken
  Armor (63273: +5% damage taken, derived).
- **Phase 2, ink** (reference, [SCW]): Ink Shield (41503: damage reduction);
  Noxious Ink trail (36613/36614, blind 10 s on veteran, derived); Squirg adds grow
  and explode (Squirgsplosion 44380: 10 m, 10 s cast, derived).
- Challenge 943 "Bury the Bosun": kill him with 10+ Broken Armor stacks (derived),
  done by kiting him through the mines that spawn after phase 2 (reference,
  https://wildstar.fandom.com/wiki/Bury_the_Bosun: a veteran achievement). The mines are veteran only, in
  both phases; normal has none (reference: "Phase 1" above, written from the same wiki, has them as
  veteran's; achievement 2235 is a veteran one; a 2015 normal run read frame by frame shows no mine, #3201.
  Derived: the client has the mine once, 33556 at level 50, and Octog at level 35 and at level 50). So 943
  is veteran's too: on normal it does not open (designed).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Hookshot | 31283 | TD9447+1 (cone 60l 25deg; circle r2.5) | cast 1.5s | dmg tech 0.5N/1V, ->s63298, Pull | `e323 - Bosun Octog - Harpoon - Skullcano - Base` | derived |
| [DEPRECATE] Hookshot | 31288 | TD1306+5 (circle r4 x6) | chan 3s | dmg phys 0.25/0.5/0.75, Knockdown 3s, npc delay 1500ms | `Bosun Octog - Harpoon - Skullcano - Leg Attack Proxy` | derived |
| Ink Bomb | 36613 | TD1349 (circle r2.5) |  | ->s36614, Blind 10sV | `e323 - Bosun Octog - Ink Bomb - Base N` | derived |
| Noxious Ink | 36614 | TD1226 (circle r2.5) | chan 10s | dmg tech 0.4N/0.45V | `e323 - Bosun Octog - Ink Bomb N` | derived |
| Swipe | 36628 |   |  | dmg phys 0.8N/1.9V | `e323 - Bosun Octog- Auto-Attack #1` | derived |
| Swipe | 36650 |   |  | dmg phys 0.8N/1.9V | `e323 - Bosun Octog- Auto-Attack #2` | derived |
| Scab Stab | 41443 | TD2860 (square 10w x 100l) |  | dmg phys 2.75, Knockdown 1.5s, forced move | `e323 - Bosun Octog - Scab Stab - Base` | derived |
| Radio Dispatch | 41454 |   |  | ->s41455 | `e323 - Bosun Octog - Radio Dispatch - Base N` | derived |
| Monkey Drop Pod | 41455 | TD1328 (circle r12.5) | chan 11.2s | dmg tech 5.5, forced move, Knockdown 1.5s, summon c39419, summon c56779 | `e323 - Bosun Octog - Drop Pod Proxy - Monkey` | derived |
| [DEPRECATE] Ink Shield | 41456 |   | chan 45s | ->s41503, ->s36613 | `- Bosun Octog - Ink Shield - Dance 1 - Base` | derived |
| Expel Squirg | 41466 |   |  | forced move | `e323 - Bosun Octog - Expell Squirg` | derived |
| Ink Shield | 41503 |   |  | DmgTakenPhys=0.1, DmgTakenTech=0.1, DmgTakenMagic=0.1 | `e323 - Bosun Octog - Ink Shield - Damage Reduction Proxy` | derived |
| [DEPRECATE] Squirg Blind | 41673 |   |  | Blind 6s, despawn | `- Bosun Octog - Squirg Blind` | derived |
| Squirg Summon | 41784 |   |  |  | `e323 - Bosun Octog - Squirg Summon` | derived |
| Squirg Phase | 41831 |   |  |  | `e323 - Bosun Octog - Squirg Phase - Bosun Octog` | derived |
| Shred | 41850 | TD11305+1 (circle r4 x2) | cast 2.5s (Multiphase: 3 phases; the chan 3s columns are not read, #293) | dmg phys 2/4/6 | `e323 - Bosun Octog - Melee Progressive` | derived |
| Razooki Slash | 41851 |   | cast 1s | forced move, ->s41854 | `e323 - Bosun Octog - Razooki Slash - Base n - Bosun Octog` | derived |
| Razooki Slash | 41854 | TD2990 (cone 10l 90deg) | cast 2.3s, chan 3.166s | dmg phys 2.5/2.5/2.5/2.5/2.5, Knockdown 2.75s, forced move, npc delay 3000ms | `e323 - Bosun Octog - Razooki - Clawing Frenzy - Proxy n` | derived |
| Ink Shield | 41872 |   | chan 45s | ->s36613 | `e323 - Bosun Octog - Ink Shield - Dance 2 - Base` | derived |
| [DEPRECATE] Squirgsplosion | 41889 | TD3052 (circle r6) | cast 2s | dmg tech 6/10 | `- Bosun Octog - Squirgsplosion - Skullcano` | derived |
| Get Scab Stab Target | 44357 |   |  | ->s41443 | `e323 - Bosun Octog - Get Scab Stab Target - Boss - Skullcano` | derived |
| Squirgsplosion | 44380 | TD3926 (circle r10) | cast 10s | dmg tech 10, dmg magic 22.5 | `e323 - Bosun Octog - Squirgling Offspring - Squirgsplosion Proxy - Skullcano` | derived |
| Squirgsplosion | 44387 |   |  | ->s44380, ->s44403 | `e323 - Bosun Octog - Growing Squirgsplosion - Skullcano` | derived |
| Slow Grow | 44403 |   | chan 10s | scale | `e323 - Bosun Octog - Squirgling Offspring - Explosion Slow Grow` | derived |
| Scab Stab Proxy | 44421 |   |  | ->s44357 | `e323 - Bosun Octog - Scab Stabs Proxy - Boss - Skullcano` | derived |
| Scab Stab Fast Proxy | 44425 |   |  | ->s44357 | `e323 - Bosun Octog - Chain Scab Stabs - Boss - Skullcano` | derived |
| Wipe Threat | 50094 |   |  |  | `e323 - Bosun Octog - Wipe Threat - Base` | derived |
| [Dungeon Boss] Bosun Octog - Ink - Two Targets | 52790 |   | chan 40s | ->s36613 | `e323 - Bosun Octog - Ink - Two Targets` | derived |
| Aerial Bombardment | 52949 |   | cast 4s | InterruptArmor=-1, ->s74914, npc delay 1000ms, forced move | `e323 - Razooki - Poop-copter` | derived |
| Proximity Explosion | 63272 | TD9448 (circle r3.5) | cast 0.5s | dmg tech 1/2 | `e323 - Bosun Octog - Monkey Mine - Explosion` | derived |
| Broken Armor | 63273 |   |  | DmgTakenPhys=0.05, DmgTakenTech=0.05, DmgTakenMagic=0.05 | `e323 - Bosun Octog - Monkey Mine Debuff` | derived |
| Hookshot Stun | 63298 |   |  | Stun 2s | `e323 - Bosun Octog - Harpoon Stun` | derived |
| Monkey Mine Throw | 63339 |   | cast 10s, chan 180s | ->s74586 | `e323 - Bosun Octog - Razooki Throw Mine - Base` | derived |
| Monkey Mine Throw | 74586 |   | chan 180s | summon c33556 | `e323 - Bosun Octog - Razooki Throw Mine - Proxy` | derived |
| Hookshot | 74606 |   |  | forced move | `e323 - Bosun Octog - Pull Proxy` | derived |
| Aerial Bombardment | 74913 | TD11521 (circle r3) |  | dmg phys 4 | `e323 - Razooki - Poop-copter (Proxy Damage)` | derived |
| Aerial Bombardment | 74914 | TD11521 (circle r3) |  | ->s74913 | `e323 - Razooki - Poop-copter (Proxy Base)` | derived |
| Moment of Opportunity | 83306 |   |  | Vulnerability 5s, proc | `e323 - Bosun Octog - Long MOO` | derived |
| $(spell=41872) | 83307 |   | cast 4s |  | `e323 - Bosun Octog - Ink Shield End - DNT` | derived |

### Quartermaster Gruh'ar (optional, objective 440)

- 24490 / 24896 (derived). 3 interrupt armor (reference, [SCW]).
- Kneecap (80251: 7 s snare, derived) followed by Dead Eye (a line); veteran
  **Fatal Shot** (63677: 3 s cast, derived) disarms everyone and kills
  the target unless interrupted (reference, [SCW]). The spell carries channel
  columns (1 / 6 / 1 s, the "chan 6s" below), but it is a Normal cast and the
  client builds channel data only for Channeled spells, so the cast, the
  interrupt window and the shot end at 3 s (#293).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Roundhouse | 63673 | TD9625 (circle r10) | cast 0.4s | dmg phys 1N/2.5V, Knockback, Subdue 5s | `Miniboss - Quartermaster Gruh - Roundhouse` | derived |
| Fatal Shot | 63677 |   | cast 3s (Normal: the chan 6s columns are not read, #293) | dmg tech 1.2 | `Miniboss - Quartermaster Gruh - Fatal Shot - Base` | derived |
| Fatal Shot | 63682 |   | chan 6s |  | `Miniboss - Quartermaster Gruh - Fatal Shot - Target Selection` | derived |
| Shot | 70210 |   |  | dmg tech 1.4N/2.75V | `Miniboss - Gruh - Pistols - Auto-Attack #2` | derived |
| Blast | 70211 |   |  | dmg tech 1.4N/2.75V | `Miniboss - Gruh - Pistols - Auto-Attack #1` | derived |
| Debilitating Barrage | 70217 | TD2987 (cone 14l 60deg) | cast 4.1s | dmg tech 1.15N/1.15V, ->s41853, npc delay 1500ms | `Miniboss - Quartermaster Gruh - Debilitating Barrage - Base` | derived |
| Kneecap | 80251 |   | cast 1s | dmg tech 2.5V/1.5N, Snare 7s | `Miniboss - Gruh - Kneecap` | derived |

### Mordechai Redmoon (objective 324)

- 24489 / 24895 (derived). 354,700 HP normal; 2 interrupt armor (reference, [WF],
  [SCW]). He opens with a conversation with Laveka, who leaves with the Mask of
  Mog-Mog (reference, [WF]).
- **Laser phase** ("The Terraformer begins to rumble"; the fight starts with it, he
  leaves): 4 large beams in an X from the central Terraformer, rotating; instant
  death on veteran, about 80% HP on normal; Gold Swells throughout; a centre lava
  pit kills; about 3 times, faster each time; veteran small beams counter-rotate
  (reference, [SCW]). Client: **Molten Torrent** (39391: a cross 7 m wide and 175 m
  long, 4 s cast, 15 s channel; 39394 the damage) and **Molten Gold** (38560 ->
  38567: 3.8 m pools, snare 3 s normal, stun 4 s veteran) (derived).
- **Boss phase** (reference, [SCW]): front and back line auto-attack (Cross Shot
  38532/38536: 4 m x 37 m, derived); **Terraformer overcharge**: look away, and if
  he faces it he is blinded and stunned into a MoO (Combustion 39501: 125 m,
  Vulnerability 6 s, Seared Eyes blind 63397, derived); **Turret Grenade**
  (39477 -> 39478/39493); **Big Bang** (Pin 39481 -> 39491: 6 m x 65 m, derived):
  jumps on and stuns a player, interrupt; after the 2nd laser phase **Vicious
  Barrage** (38465: rotating X of 40 m cones, 7 s channel, derived), interrupt.
- Challenge 841: stop him within 600 s, before he activates the Terraformer
  (derived); 944 "Like Starin' at the Sun": blind him with every overload, nobody
  blinded (derived).

**Implementation (F3, guess).** Arena script owns the Terraformer (34647): laser
phases on a timer (shrinking interval), Molten Gold spawns; boss script runs the
boss phase and hands over to the arena at each laser phase. Facing check for
Combustion uses the boss's yaw relative to the Terraformer.

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Cross Shot | 38458 | TD1714 (square 4w x 37l) |  | dmg phys 1.23N/1.9V | `e324 - Mordechai - Auto Attack #1 Proxy` | derived |
| Cross Shot | 38459 | TD1715 (square 4w x 37l) |  | dmg phys 1.23N/1.9V | `e324 - Mordechai - Auto Attack #2 Proxy` | derived |
| Vicious Barrage | 38461 | TD1716+3 (cone 40l 40deg x2; cone 40l 30deg x2) | chan 1.5s | dmg phys 0.75N/1.25V | `e324 - Mordechai - Vicious Barrage - Proxy` | derived |
| Vicious Barrage | 38465 | TD1830+3 (cone 40l 40deg x2; cone 40l 30deg x2) | chan 7s | ->s38461, forced move, npc delay 1500ms, npc delay 2000ms | `e324 - Mordechai - Vicious Barrage - Base` | derived |
| Cross Shot | 38532 |   | cast 1s | ->s38458 | `e324 - Mordechai - Auto Attack #1 Base` | derived |
| Cross Shot | 38536 |   | cast 1s | ->s38459 | `e324 - Mordechai - Auto Attack #2 Base` | derived |
| Molten Gold | 38560 | TD1802 (circle r3.8) |  | ->s38567 | `e324 - Mordechai - Molten Gold - Missile Proxy - Skullcano` | derived |
| Molten Gold | 38567 | TD1804 (circle r3.8) | chan 20s | dmg tech DoT 0.75N/1V, ->s42228 | `e324 - Mordechai - Molten Gold - Field Proxy` | derived |
| Self-Destruct | 38579 |   |  | dmg phys 0.25N/0.3V, forced move, despawn | `e324 - Mordechai - Self Destruct` | derived |
| Molten Gold | 38725 |   |  | ->s38560 | `e324 - Mordechai - Telegraph - Base - Skullcano` | derived |
| Molten Torrent | 39391 | TD1722 (cross 7w x 175l) | cast 4s, chan 15s | dmg tech 2, ->s39394 | `e324 - Mordechai - Terraformer - Molten Torrent - Base` | derived |
| Molten Torrent | 39394 |   | chan 15s | dmg tech 6N/9.3V | `e324 - Mordechai - Terraformer - Molten Torrent - Proxy` | derived |
| Disperse Grenades | 39477 |   | cast 2s, chan 1.501s | ->s39478 | `e324 - Mordechai - Disperse Grenades - Base - Skullcano` | derived |
| Turret Grenade | 39478 | TD1773 (circle r3) | cast 2s, chan 1.501s | ->s39493 | `e324 - Mordechai - Turret Grenade- Disperse Proxy - Skullcano` | derived |
| Pin | 39481 |   |  | dmg phys 1N/1.5V, forced move, Disable 0.666s, ->s39491, npc delay 6500ms, Stun 4sN, Stun 6sV | `e324 - Mordechai - Pin` | derived |
| Big Bang | 39491 | TD2224 (square 6w x 65l) | cast 3s | dmg phys 6N/9V | `e324 - Mordechai - Big Bang - Pin Proxy` | derived |
| Turret Grenade | 39492 | TD1773 (circle r3) | cast 1s, chan 1.501s | ->s39493 | `e324 - Mordechai - Turret Grenade- Auto Attack - Base - Skullcano` | derived |
| Turret Grenade | 39493 | TD1773 (circle r3) | chan 1.501s | dmg tech 2.5N/3V | `e324 - Mordechai - Turret Grenade- Damage/Summon Proxy` | derived |
| Combustion | 39501 | TD2230 (circle r125) |  | dmg phys 1.65N/1.2V, Vulnerability 6s, Knockback, ->s63397 | `e324 - Mordechai - Terraformer - Combustion` | derived |
| Evasive Maneuver | 39531 |   |  | ->s52881 | `e324 - Mordechai - Evasive Maneuver - Jump to Player - Base` | derived |
| Blast | 39564 |   |  | dmg tech 2N/3V | `e324 - Mordechai - Turret - Auto-Attack` | derived |
| Camera Shake | 39570 |   | chan 15s |  | `e324 - Mordechai - Camera Shake` | derived |
| Molten Gold | 42228 |   |  | Snare 3sN, Stun 4sV | `e324 - Mordechai - Molten Gold - Stun Proxy` | derived |
| Evasive Maneuver - Check for players | 52824 |   | cast 0.5s |  | `e324 - Mordechai - Evasive Maneuver - Check for players` | derived |
| Evasive Maneuver - Signal Self | 52826 |   |  |  | `e324 - Mordechai - Evasive Maneuver - Signal Self` | derived |
| Evasive Maneuver | 52855 |   |  | ->s52954 | `e324 - Mordechai - Evasive Maneuver - Jump Up to Location - Base` | derived |
| Evasive Maneuver | 52881 |   |  | ->s52954 | `e324 - Mordechai - Evasive Maneuver - Targeted AOE` | derived |
| Evasive Maneuver | 52954 |   |  | forced move | `e324 - Mordechai - Evasive Maneuver - Proxy Jump to Location - No Check` | derived |
| Evasive Maneuver | 52955 |   |  | ->s52954 | `e324 - Mordechai - Evasive Maneuver - Jump Down to Location` | derived |
| Plasma Ball | 63357 | TD9499 (circle r3) | cast 2s | summon c56890 | `e324 - Mordechai - Plasma Ball - Base` | derived |
| Plasma Ball | 63358 | TD9500 (circle r3) |  |  | `e324 - Mordechai - Plasma Ball - Aura` | derived |
| Plasma Ball | 63359 | TD9500 (circle r3) |  | dmg tech 9, despawn, Knockback | `e324 - Mordechai - Plasma Ball - AE Proxy` | derived |
| Molten Slag | 63367 |   | chan 15s | dmg tech DoT 1, Snare 6s | `e324 - Mordechai - Terraformer - Molten Torrent - Slag Proxy` | derived |
| Seared Eyes | 63397 |   |  | Vulnerability 5s, Blind 5s | `e324 - Mordechai - Seared Eyes - Base` | derived |

## Trash

Composition **derived** (Creature2), abilities **reference** ([SCW]), placement
**guess** (JSON spawns with a `pack` field). Veteran trash rows exist (for example
Redmoon Cannoneer 24913, Sniper 24914) and are listed in the creature table.

| Mob | Notes |
|---|---|
| Grim-Grim Blightmask 24499 (1 IA) + Curseblade 24498 (1 IA) | Blightbrush: 3 circles, stun. Umbral Strike: teleport to a random player, large frontal cleave |
| Ravenous Razorbeak 25564 + Grim-Grim Hexweaver 24495 (1 IA) | Ravenous Rush (line charge, knockdown), Berserk; Essence Drain |
| Grim-Grim Doomcaller 24494 (2 IA) | Condemnation: a cross that tracks a player, then knockdown; Conjure Spirits |
| Redmoon Jailor 24510 (2 IA) + 3 Prisoners 24507-24509 | Enslave tether makes the prisoners attack; they turn friendly when he dies (objective 336) |
| Redmoon Gold Guardian 24512 (1 IA) + Gold Hoarder 24514 (1 IA) | Marauder Cleave (270 degree frontal); Debilitating Barrage (stacking snare to a root, 17 s) |
| Redmoon Cannoneer 24578 (1 IA) + 2 Razortails 25561 | Marauder Mortar; Clawing Frenzy |
| Redmoon Wrestler 37751 (0 IA) | Fixation -> Trample -> Pile Driver on the tank; stun it |
| Redmoon Crusher 24618 (1 IA) | Leap (disorient), Twinkle Toes (series of frontals) |
| Redmoon Furyspitter 24580 (1 IA) | Gold Swell: 3 circles that become stun pools; Missile |
| Redmoon Necromancer 24581 (2 IA) | Vitae Siphon: pull plus a large circle |
| Redmoon Sniper 24579 (1 IA) | Dead Eye: long narrow line, near one-shot on light armor |

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 24475 | Thunderfoot | `[SK] e322 - Thunderfoot - Normal Boss` | 35 | Group Prime | 17 (Vehicle) | 242 |
| 24486 | Bosun Octog | `[SK] e323 - Bosun Octog - Normal` | 35 | Group Prime | 17 (Vehicle) | 390 |
| 24488 | Laveka the Dark-Hearted | `[SK] e329 - Laveka the Dark-Hearted - Flavor - Normal` | 35 | Group Prime | 13 (RangedDPS) | 390 |
| 24489 | Mordechai Redmoon | `[SK] e324 - Mordechai Redmoon - Boss - Normal` | 35 | Group Prime | 17 (Vehicle) | 390 |
| 24493 | Stew-Shaman Tugga | `[SK] e321 - Stew-Shaman Tugga - Normal` | 35 | Group Prime | 17 (Vehicle) | 868 |
| 24893 | Thunderfoot | `[SK] e322 - Thunderfoot - Veteran Boss` | 50 | Group Prime | 17 (Vehicle) | 242 |
| 24894 | Bosun Octog | `[SK] e323 - Bosun Octog - Veteran` | 50 | Group Prime | 17 (Vehicle) | 390 |
| 24895 | Mordechai Redmoon | `[SK] e324 - Mordechai Redmoon - Boss - Veteran` | 50 | Group Prime | 17 (Vehicle) | 390 |
| 24898 | Stew-Shaman Tugga | `[SK] e321 - Stew-Shaman Tugga - Veteran` | 50 | Group Prime | 17 (Vehicle) | 868 |
| 25698 | Laveka the Dark-Hearted | `[SK] e376 - Laveka the Dark-Hearted - Vignette` | 35 | Group Prime | 13 (RangedDPS) | 390 |
| 32664 | Magma Totem | `[SK] e321 - Tugga - Magma Totem - Normal` | 35 | Group Prime | 17 (Vehicle) | 868 |
| 32751 | Stew Pot | `[SK] e321 - Tugga - Stew Pot - Invis Unit` | 50 | Group Prime | 17 (Vehicle) | 868 |
| 33556 | Monkey Mine | `[SK] e323 - Bosun Octog - Monkey Mine` | 50 | Group Prime | 17 (Vehicle) | 856 |
| 34551 | Laveka the Dark-Hearted | `[SK] e329 - Laveka the Dark-Hearted - Flavor - Veteran` | 50 | Group Prime | 17 (Vehicle) | 390 |
| 38592 | Magma Totem | `[SK] e321 - Tugga - Magma Totem - Veteran` | 50 | Group Prime | 17 (Vehicle) | 868 |
| 51380 | Magma Totem | `[SK] e329 - Magma Totem - Chasm - Normal` | 35 | Group Prime | 1 (Bruiser) | 868 |
| 51382 | Magma Totem | `[SK] e329 - Magma Totem - Chasm - Veteran` | 35 | Group Prime | 1 (Bruiser) | 868 |
| 51470 | Magma Wave | `[SK] e329 - Molten Chasm - Magma Wave- Normal` | 35 | Group Prime | 1 (Bruiser) | 868 |
| 51940 | e328 - Invisible Unit - Aggro Players - Skullcano | `[SK] e328 - Invisible Unit - Aggro Players` | 35 | Group Prime | 13 (RangedDPS) | 390 |
| 57188 | Magma Wave | `[SK] e329 - Molten Chasm - Magma Wave- Veteran` | 50 | Group Prime | 1 (Bruiser) | 868 |
| 60317 | Magma Totem | `[SK] e321 - Tugga - Magma Totem - Invis Tether Unit - Veteran` | 50 | Group Prime | 17 (Vehicle) | 868 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 24490 | Quartermaster Gruh'ar | `[SK] Miniboss - e440 - Quartermaster Gruh -  Normal` | 35 | Group Superior | 17 (Vehicle) | 390 |
| 24896 | Quartermaster Gruh'ar | `[SK] Miniboss - e440 - Quartermaster Gruh - Veteran` | 50 | Group Superior | 22 (Summoner) | 390 |
| 32945 | Terraformer | `[SK] e324 - Mordechai Redmoon - Terraformer - Normal` | 35 | Group Superior | 10 (MeleeDPS) | 390 |
| 33348 | Mushroom | `[SK] Trash - Mushroom - Environmental Hazard - Act 1 - Normal` | 35 | Group Superior | 27 (Townie) | 988 |
| 33350 | Mushroom | `[SK] Trash - Mushroom - Environmental Hazard - Act 1 - Veteran` | 50 | Group Superior | 27 (Townie) | 988 |
| 34457 | Ammunition Deposit | `[SK] Trash - Environmental Hazard - Act 3 -  Normal` | 35 | Group Superior | 27 (Townie) | 988 |
| 34458 | Ammunition Deposit | `[SK] Trash - Environmental Hazard - Act 3 -  Veteran` | 50 | Group Superior | 27 (Townie) | 988 |
| 34629 | Terraformer | `[SK] e324 - Mordechai Redmoon - Lava Spout - Normal` | 35 | Group Superior | 13 (RangedDPS) | 390 |
| 34670 | Terraformer | `[SK] e324 - Mordechai Redmoon - Molten Gold Target - Normal` | 35 | Group Superior | 13 (RangedDPS) | 988 |
| 39190 | Lava Orb | `[SK] e329 - Lava Orb - Hazard - Normal` | 35 | Group Superior | 1 (Bruiser) | 390 |
| 56756 | Terraformer | `[SK] e324 - Mordechai Redmoon - Terraformer - Veteran` | 50 | Group Superior | 10 (MeleeDPS) | 390 |
| 56757 | Terraformer | `[SK] e324 - Mordechai Redmoon - Lava Spout - Veteran` | 50 | Group Superior | 13 (RangedDPS) | 390 |
| 56758 | Terraformer | `[SK] e324 - Mordechai Redmoon - Molten Gold Target - Veteran` | 50 | Group Superior | 13 (RangedDPS) | 988 |
| 56890 | Plasma Ball | `[SK] e324 - Mordechai Redmoon - Plasma Ball - Veteran` | 50 | Group Superior | 10 (MeleeDPS) | 390 |
| 56919 | Terraformer | `[SK] e324 - Mordechai Redmoon - Lower Terraformer - Veteran` | 50 | Group Superior | 10 (MeleeDPS) | 390 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 24494 | Grim-Grim Doomcaller | `[SK] Trash - Grim-Grim Doomcaller - Normal` | 35 | Group Challenger | 14 (RangedDPS) | 868 |
| 24495 | Grim-Grim Hexweaver | `[SK] Trash - Grim-Grim Hexweaver - Normal` | 35 | Group Grunt | 14 (RangedDPS) | 868 |
| 24498 | Grim-Grim Curseblade | `[SK] Trash - Grim-Grim Curseblade - Normal` | 35 | Group Grunt | 10 (MeleeDPS) | 868 |
| 24499 | Grim-Grim Blightmask | `[SK] Trash - Grim-Grim Blightmask - Normal` | 35 | Group Grunt | 10 (MeleeDPS) | 868 |
| 24507 | Redmoon Prisoner | `[SK] Trash - Redmoon Prisoner 01 - Normal` | 35 | Group Fodder | 10 (MeleeDPS) | 987 |
| 24508 | Redmoon Prisoner | `[SK] Trash - Redmoon Prisoner 02 - Normal` | 35 | Group Fodder | 10 (MeleeDPS) | 987 |
| 24509 | Redmoon Prisoner | `[SK] Trash - Redmoon Prisoner 03 - Normal` | 35 | Group Fodder | 10 (MeleeDPS) | 987 |
| 24510 | Redmoon Jailor | `[SK] Trash - Redmoon Jailor - Normal` | 35 | Group Grunt | 14 (RangedDPS) | 390 |
| 24512 | Redmoon Gold Guardian | `[SK] Trash - Redmoon Gold Guardian - Normal` | 35 | Group Grunt | 10 (MeleeDPS) | 390 |
| 24514 | Redmoon Gold Hoarder | `[SK] Trash - Redmoon Gold Hoarder - Normal` | 35 | Group Grunt | 14 (RangedDPS) | 390 |
| 24578 | Redmoon Cannoneer | `[SK] Trash - Redmoon Cannoneer- Normal` | 35 | Group Grunt | 14 (RangedDPS) | 390 |
| 24579 | Redmoon Sniper | `[SK] Trash - Redmoon Sniper - Normal` | 35 | Group Grunt | 14 (RangedDPS) | 390 |
| 24580 | Redmoon Furyspitter | `[SK] Trash - Redmoon Furyspitter - Normal` | 35 | Group Grunt | 14 (RangedDPS) | 390 |
| 24581 | Redmoon Necromancer | `[SK] Trash - Redmoon Necromancer - Normal` | 35 | Group Challenger | 8 (DefensiveHealer) | 390 |
| 24618 | Redmoon Crusher | `[SK] Trash - Redmoon Crusher - Normal` | 35 | Group Grunt | 20 (Tank) | 390 |
| 24899 | Grim-Grim Doomcaller | `[SK] Trash - Grim-Grim Doomcaller - Veteran` | 50 | Group Challenger | 14 (RangedDPS) | 868 |
| 24900 | Grim-Grim Hexweaver | `[SK] Trash - Grim-Grim Hexweaver - Veteran` | 50 | Group Grunt | 14 (RangedDPS) | 868 |
| 24901 | Grim-Grim Curseblade | `[SK] Trash - Grim-Grim Curseblade - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 868 |
| 24902 | Grim-Grim Blightmask | `[SK] Trash - Grim-Grim Blightmask - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 868 |
| 24905 | Redmoon Prisoner | `[SK] Trash - Redmoon Prisoner 01 - Veteran` | 50 | Group Fodder | 10 (MeleeDPS) | 987 |
| 24906 | Redmoon Prisoner | `[SK] Trash - Redmoon Prisoner 02 - Veteran` | 50 | Group Fodder | 10 (MeleeDPS) | 987 |
| 24907 | Redmoon Prisoner | `[SK] Trash - Redmoon Prisoner 03 - Veteran` | 50 | Group Fodder | 10 (MeleeDPS) | 987 |
| 24908 | Redmoon Jailor | `[SK] Trash - Redmoon Jailor 01 - Veteran` | 50 | Group Grunt | 13 (RangedDPS) | 390 |
| 24910 | Redmoon Gold Guardian | `[SK] Trash - Redmoon Gold Guardian - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 390 |
| 24911 | Redmoon Gold Hoarder | `[SK] Trash - Redmoon Gold Hoarder - Veteran` | 50 | Group Grunt | 13 (RangedDPS) | 390 |
| 24913 | Redmoon Cannoneer | `[SK] Trash - Redmoon Cannoneer- Veteran` | 50 | Group Grunt | 14 (RangedDPS) | 390 |
| 24914 | Redmoon Sniper | `[SK] Trash - Redmoon Sniper - Veteran` | 50 | Group Grunt | 14 (RangedDPS) | 390 |
| 24916 | Redmoon Furyspitter | `[SK] Trash - Redmoon Furyspitter - Veteran` | 50 | Group Grunt | 13 (RangedDPS) | 390 |
| 24919 | Redmoon Necromancer | `[SK] Trash - Redmoon Necromancer - Veteran` | 50 | Group Challenger | 7 (DefensiveHealer) | 390 |
| 24920 | Redmoon Crusher | `[SK] Trash - Redmoon Crusher - Veteran` | 50 | Group Grunt | 21 (Tank) | 390 |
| 25561 | Redmoon Razortail | `[SK] Trash - Redmoon Razortail - Normal` | 35 | Group Minion | 10 (MeleeDPS) | 390 |
| 25562 | Redmoon Razortail | `[SK] Trash - Redmoon Razortail - Veteran` | 50 | Group Minion | 11 (MeleeDPS) | 390 |
| 25564 | Ravenous Razorbeak | `[SK] Trash - Ravenous Razorbeak - Normal` | 35 | Group Grunt | 20 (Tank) | 868 |
| 25565 | Ravenous Razorbeak | `[SK] Trash - Ravenous Razorbeak - Veteran` | 50 | Group Grunt | 20 (Tank) | 868 |
| 25568 |  | `[SK] Redmoon Patroller - Veteran` | 50 | Group Challenger | 13 (RangedDPS) | 390 |
| 26238 | Redmoon Chaingun | `[SK] e324 - Mordechai Redmoon - Chaingun - Veteran` | 50 | Group Minion | 14 (RangedDPS) | 390 |
| 33084 | Grim-Grim Doomcaller | `[SK] e322 - Grim-Grim Doomcaller - Environmental Hazard - Thunderfoot` | 35 | Group Challenger | 14 (RangedDPS) | 868 |
| 33140 | Grim-Grim Doomcaller | `[SK] e322 - Grim-Grim Doomcaller - Environmental Hazard - Thunderfoot (Veteran)` | 50 | Group Challenger | 14 (RangedDPS) | 868 |
| 33164 | Grim-Grim Sacrificer | `[SK] e322 - Grim-Grim Sacrificer - Veteran - Summoned Unit for Thunderfoot` | 35 | Group Grunt | 14 (RangedDPS) | 868 |
| 33172 | Grim-Grim Sacrificer | `[SK] e322 - Grim-Grim Sacrificer- Veteran - Summoned Unit for Thunderfoot` | 50 | Group Grunt | 10 (MeleeDPS) | 868 |
| 37751 | Redmoon Wrestler | `[SK] Trash - Redmoon Wrestler - Normal` | 35 | Group Minion | 20 (Tank) | 390 |
| 37752 | Redmoon Wrestler | `[SK] Trash - Redmoon Wrestler - Veteran` | 50 | Group Minion | 20 (Tank) | 390 |
| 39152 | Scab | `[SK] e323 -  Bosun Octog - Parrot` | 35-50 | Group Minion | 10 (MeleeDPS) | 390 |
| 39161 | Heat Vent | `[SK] e328 - Heat Vent - Lava Tube - Normal` | 50 | Group Grunt | 10 (MeleeDPS) | 868 |
| 39211 | Cave In | `[SK] e328 - Cave In - Lava Tube - Normal` | 50 | Group Grunt | 10 (MeleeDPS) | 868 |
| 39336 | Flame-Crazed Grim-Grim | `[SK] e328 - Lava Tube - Flame-Crazed Grim-Grim - Normal` | 35 | Group Fodder | 10 (MeleeDPS) | 868 |
| 39419 | Razooki | `[SK] e323 - Razooki - Bosun Octog - Normal` | 35 | Group Minion | 10 (MeleeDPS) | 390 |
| 51028 | Redmoon Bandit | `[SK] e323 - Bosun Octog - Intro Vignette Bandit` | 35-50 | Group Grunt | 1 (Bruiser) | 390 |
| 56779 | Razooki | `[SK] e323 - Razooki - Bosun Octog - Veteran` | 50 | Group Minion | 10 (MeleeDPS) | 390 |
| 57125 | Blazing Grim-Grim | `[SK] e328 - Lava Tube - Blazing Grim-Grim - Veteran` | 50 | Group Fodder | 10 (MeleeDPS) | 868 |
| 57126 | Flame-Crazed Grim-Grim | `[SK] e328 - Lava Tube - Flame-Crazed Grim-Grim - Veteran` | 50 | Group Fodder | 10 (MeleeDPS) | 868 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 2449 |  | `[PH] Moonfrenzy Matriarch - Dynamic Event - Named Creature` | 12 | Minion | 10 (MeleeDPS) | 245 |
| 24285 | Bounty Board | `[SK] Hazardous Jobs Terminal` | 1 |  | 29 (Townie) | 219 |
| 24675 | Gold-Covered Treasure | `[SK] e333 - Gold-covered Treasure` | 1 |  | 29 (Townie) | 219 |
| 24679 | Grim-Grim Foe Sack | `[SK] e335 - Grim-Grim Foe Sack` | 1 |  | 29 (Townie) | 219 |
| 24680 | Gold-Infused Lava Node | `[SK] e338 - Gold-infused Lava Node - Normal` | 1 | Fodder | 29 (Townie) | 546 |
| 24694 | Cave Branch Door | `[SK] e340 - Cave Branch Door ` | 1 |  | 29 (Townie) | 219 |
| 24695 | Chasm Branch Door | `[SK] e339 - Chasm Branch Door ` | 1 |  | 29 (Townie) | 219 |
| 24788 | Chief Kaskalak | `[SK] e328 - Lava Tube - Chief Kaskalak - Veteran` | 50 | Group Superior | 25 (Townie) | 885 |
| 24921 | Gold-Infused Lava Node | `[SK] e338 - Gold-infused Lava Node - Veteran` | 48 | Fodder | 29 (Townie) | 546 |
| 25168 | Molten Chasm Monitoring Station | `[SK] e364 - Molten Chasm Monitoring Station` | 1 |  | 29 (Townie) | 219 |
| 25173 | Redmoon Cluster Missile Launcher | `[SK] e365 - Redmoon Cluster-Missile Launcher - Normal` | 35 | Group Superior | 29 (Townie) | 886 |
| 25226 | Redmoon Cluster Missile Launcher | `[SK] e365 - Redmoon Cluster-Missile Launcher - Veteran` | 50 | Group Superior | 29 (Townie) | 886 |
| 25230 | Redmoon Cluster Missile Launch Panel | `[SK] e365 - Redmoon Cluster Missile Launch Panel` | 1 |  | 29 (Townie) | 219 |
| 25283 | Jungle Lopp | `[SK] e335 - Male Jungle Lopp` | 35 | Challenger | 25 (Townie) | 363 |
| 25285 | Jungle Lopp | `[SK] e335 - Female Jungle Lopp` | 35 | Challenger | 25 (Townie) | 363 |
| 25365 | Redmoon Hauling Platform | `[SK] e372 - Redmoon Hauling Platform` | 1 |  | 29 (Townie) | 219 |
| 25368 | Hauling Platform Console | `[SK] Hauling Platform Console` | 1 |  | 29 (Townie) | 219 |
| 25411 | [OLD] Invis Unit - Thunderfoot Facility | `[OLD][SK] Invis Unit - Thunderfoot Facility` | 1 | Minion | 1 (Bruiser) | 889 |
| 25621 | Invis Unit - Work Node - Skullcano facility | `[SK] Invis Unit - Work Node - facility` | 1 |  | 29 (Townie) | 0 |
| 25779 | Dorian Walker | `[SK] Dorian Walker - Comm Calls` | 50 | Raid Superior (40 Man) | 23 (Townie) | 171 |
| 25781 | Artemis Zin | `[SK] Artemis Zin - Comm Calls` | 50 | Raid Superior (40 Man) | 23 (Townie) | 170 |
| 25815 | Chief Kaskalak | `[SK] Chief Kaskalak - Lopp Flavor - Comm Calls` | 35 | Group Grunt | 25 (Townie) | 0 |
| 25893 | Gold-Laden Redmoon Lev-Barrow | `[SK] Gold-laden Redmoon Lev-barrow 01 - Flavor` | 1 | Minion | 29 (Townie) | 219 |
| 25894 | Loot-Laden Redmoon Lev-Barrow | `[SK] Loot-laden Redmoon Lev-barrow 01 - Flavor` | 1 | Minion | 29 (Townie) | 219 |
| 26185 | Health Station | `[SK] e382 - Health Station (Dominion)` | 1 |  | 29 (Townie) | 219 |
| 26236 | Redmoon Chaingun | `[SK] e324 - Mordechai Redmoon - Chaingun - Normal` | 35 | Challenger | 14 (RangedDPS) | 390 |
| 26458 | Secret Redmoon Stash | `[SK] e441 - Secret Redmoon Stash` | 1 |  | 29 (Townie) | 219 |
| 28114 | Gold-Laden Redmoon Lev-Barrow | `[SK] Gold-laden Redmoon Lev-barrow 02 - Flavor` | 1 | Minion | 29 (Townie) | 219 |
| 28115 | Loot-Laden Redmoon Lev-Barrow | `[SK] Loot-laden Redmoon Lev-barrow 02 - Flavor` | 1 | Minion | 29 (Townie) | 219 |
| 28953 | Chasm Pillar | `[SK] e364 - Chasm Pillar` | 1 |  | 29 (Townie) | 219 |
| 32419 | Leave Skullcano | `[SK] Leave Skullcano - Exit Unit Boat` | 1 |  | 29 (Townie) | 219 |
| 32444 | Travel to Skullcano | `[SK] Travel to Skullcano - Entrance Unit Boat` | 35 |  | 29 (Townie) | 219 |
| 32616 | Flesh of the Fallen | `[SK] e321 - Flesh of the Fallen - Stew Shaman Tugga - Boss` | 1 | Minion | 29 (Townie) | 219 |
| 32942 | e340 - Cave Door | `[SK] e340 - Cave Door` | 1 |  | 29 (Townie) | 219 |
| 32943 | Mordechai Door | `[SK] e324 - Mordechai Redmoon - Door` | 1 |  | 29 (Townie) | 219 |
| 33068 | Thunder Stomp Detector - Spore | `[SK] e322 - Thunderfoot - Spore Cloud` | 1-99 | Group Superior | 29 (Townie) | 242 |
| 33071 | Colossal Mushroom | `[SK] e322 - Thunderfoot - Mushroom Unit` | 35 | Group Superior | 29 (Townie) | 856 |
| 33079 | Spore Cloud | `[SK] e322 - Thunderfoot - Invisible Unit - Normal` | 35 | Group Superior | 29 (Townie) | 242 |
| 33138 | Thunder Stomp Detector - Mushroom | `[SK] e322 - Thunderfoot - Detector - Mushroom` | 1-99 | Group Superior | 29 (Townie) | 218 |
| 33165 | Invisible Unit for Thunderfoot Adds | `[SK] e322 - Invisible Unit for Thunderfoot Adds` | 35 | Minion | 29 (Townie) | 219 |
| 33452 | Chief Kaskalak | `[SK] e328 - Lava Tube - Chief Kaskalak - Normal` | 35 | Group Superior | 25 (Townie) | 885 |
| 33860 | DATACUBE: Frivolous Diversion | `[SK] DATACUBE: Frivolous Diversion` | 35 |  | 29 (Townie) | 219 |
| 33862 | DATACUBE: Mysterious Delivery | `[SK] DATACUBE: Mysterious Delivery` | 35 |  | 29 (Townie) | 219 |
| 33863 | DATACUBE: Covert Investigation | `[SK] DATACUBE: Covert Investigation` | 35 |  | 29 (Townie) | 219 |
| 33865 | DATACUBE: Hellish Excavations | `[SK] DATACUBE: Hellish Excavations` | 35 |  | 29 (Townie) | 219 |
| 33866 | DATACUBE: Skullcano Island | `[SK] DATACUBE: Skullcano Island` | 35 |  | 29 (Townie) | 219 |
| 33867 | The Mask of Mog-Mog | `[SK] JOURNAL: Mask of Mog-Mog` | 1 |  | 29 (Townie) | 219 |
| 34575 | Terraformer Control Panel | `[SK] e960 - Terraformer Control Panel` | 1 |  | 29 (Townie) | 219 |
| 34647 | Skullcano Terraformer | `[SK] e324 - Skullcano Terraformer` | 1 |  | 29 (Townie) | 219 |
| 35112 | Chief Kaskalak - Skullcano Set-up | `[SK] Chieftain Skullcano - Lopp Male - Community Teleporter` | 6 | Group Prime | 25 (Townie) | 363 |
| 35835 | Jump Up Location | `[SK] e324 - Mordechai - Jump Up Location` | 35 |  | 13 (RangedDPS) | 1187 |
| 37525 | e329 - Laveka Platform | `[SK] e329 - Laveka Platform - Flavor` | 1 |  | 29 (Townie) | 219 |
| 38426 | Squirgling Offspring | `[SK] e323 - Bosun Octog - Squirgling - Normal` | 35 | Fodder | 3 (Commander) | 390 |
| 39137 | Flame Wall | `[SK] e329 - Flame Wall - Hazard - Normal` | 35 | Group Superior | 29 (Townie) | 219 |
| 39191 | Flame Wall | `[SK] e329 - Flame Wall - Hazard - Veteran` | 50 | Group Superior | 29 (Townie) | 219 |
| 39833 | Grim-Grim Spirit | `[SK] Trash - Grim-Grim Spirit - Normal` | 1-99 | Challenger | 10 (MeleeDPS) | 518 |
| 40772 | Leave Skullcano | `[SK] e148 - Leave Skullcano - Portal` | 1 | Fodder | 29 (Townie) | 219 |
| 47727 |  | `e??? - Holocrypt - Event - Skullcano` | 1 | Fodder | 25 (Townie) | 219 |
| 48847 | Dominion General | `[SK] Dominion General Hologram - Flavor` | 35 | Superior | 25 (Townie) | 219 |
| 48848 | Exile Commander | `[SK] Exile Commander Hologram - Flavor` | 35 | Group Prime | 25 (Townie) | 171 |
| 49696 | Artemis Zin | `[SK] Flavor - Artemis Zin Hologram` | 35 | Superior | 25 (Townie) | 219 |
| 49697 | Dorian Walker | `[SK] Flavor - Dorian Walker Hologram` | 20 | Raid Superior (40 Man) | 23 (Townie) | 219 |
| 50984 | Lopp Stew | `[SK] e321 - Tugga - Lopp Stew` | 1 | Fodder | 1 (Bruiser) | 219 |
| 51754 | Jump Down Location | `[SK] e324 - Mordechai - Jump Down Location` | 35 |  | 13 (RangedDPS) | 1187 |
| 51861 | Primal Fire Essence | `[SK] e337 - Hearts of Fire` | 35 | Fodder | 29 (Townie) | 219 |
| 51943 | Volcanic Fissure | `[SK] e329 - Molten Chasm - Fissure - Normal` | 35 |  | 1 (Bruiser) | 691 |
| 51962 | Fissure Invis Target | `[SK] e329 - Molten Chasm - Fissure Invis Target - Normal` | 50 |  | 1 (Bruiser) | 691 |
| 56952 | Squirgling Offspring | `[SK] e323 - Bosun Octog - Squirgling - Veteran` | 50 | Fodder | 3 (Commander) | 390 |
| 57189 | Volcanic Fissure | `[SK] e329 - Molten Chasm - Fissure - Veteran` | 50 |  | 1 (Bruiser) | 691 |
| 59974 | Spore Cloud | `[SK] Thunderfoot - Invisible Unit - Veteran` | 50 | Group Superior | 29 (Townie) | 242 |
| 75736 | Soulfrost Canister | `[CBC] e5319 - Soulfrost Canister` | 50 |  | 29 (Townie) | 219 |

## Rewards and medals

- Launch: bronze = all optional objectives; silver = within 45 minutes; gold =
  plus all challenges and no deaths (reference, [SCW]). Points era: bosses 500,
  optionals 300-500, challenges 300, timer bonus 2500 (45 minutes), Kill Enemies
  2000 (derived).
- Achievements: veteran challenges Tugga's Diet (2234), Bury the Bosun (2235),
  Jump... Jump Around (2236), Like Starin' at the Sun (2237); boss kills 2221,
  2223, 2225, 2227; titles "Privateer" (normal completionist), "Ruin of the
  Redmoon" (veteran) (reference, [ACH] and the wildstaronline-archive achievement
  pages). Achievement category 66 (derived).
- Normal loot named: Thunderfoot's Panzershockers, Thunderzooka; Ink-Covered
  Chestplate, Overclocked Ink Needlers (reference, [WF]).

## Implementation status (2026-10-12)

Built to **Level 2** (`docs/research/2026-10-12-skullcano.md`; data and
generator: `skullcano.json`, `tools/research/skullcano.py`; the choices:
`docs/design/designed-values.md`, "Skullcano").

| Part | Built as |
|---|---|
| Entry and exit | the Whitevale boat 32444 (InstancePortal 28) and `!instance enter 1263 [veteran]`; exit portal 40772 behind Mordechai and the boat 32419 at the landing; no lockout (reference) |
| Event 148 | `public_event_dungeons.json`: sequence 322 -> 323 -> 324 (Thunderfoot, Octog, Mordechai), the optional objectives credited by kills, activations and scripts, medal rule "points" (bronze 6300 all bosses and optionals, silver 8800 with the 45-minute bonus, gold 10600 with the challenges; on normal, where 943 does not open, gold 10300) |
| The branch | at Thunderfoot's death the Molten Chasm (339) or the Molten Cavern (340) opens at random (guess; a GM can force it); the path's creatures arrive as the event's phase 1 or 2 |
| Tugga (optional) | encounter script + module: Molten Rain, Magma Totems (25,000 health), Into the Stew (root unless interrupted), Feeding Frenzy at 75% (armor 0, +1 per interrupt), Blast Force, Meat Wave and Devour Flesh (the meat; challenge 941) |
| Thunderfoot | encounter script + module: Swipe autos, Thunder Pound, Pulverize, Seismic Tremor (challenge 942 from the height), mushrooms that give the Moment of Opportunity when destroyed, Enraging Fury, spores, veteran Moodies and no new mushrooms |
| Octog | Hookshot then Shred (interruptible), Scab Stab lines, Radio Dispatch (the pod, Razooki), Monkey Mines and Broken Armor (challenge 943), the Ink Shield with Squirgs below 70%, ink trails |
| Gruh'ar (optional) | 3 interrupt armor, Kneecap, Dead Eye, Debilitating Barrage, Roundhouse, veteran Fatal Shot (kills unless interrupted) |
| Mordechai | three laser phases (crosses cast in turn from the Terraformer, the lava pit, Molten Gold), on veteran the small beams (Molten Torrent tier 2 63328: snare and burn) from the first boss phase on, turning the other way from the big beams, and three boss phases (Cross Shot, Turret Grenade, Big Bang, the overcharge with facing and blinding, Vicious Barrage after the second laser phase); challenges 841 (600 s) and 944 |
| Molten Cavern | Chief Kaskalak walks a route of the lava tube's anchors with the group, the heat outside his field, vents, cave-ins, Flame-Crazed Grim-Grim, ten lava nodes (338), challenge 838 |
| Molten Chasm | Laveka's Dark Fireballs on players' feet (challenge 839), fissures, totems, Flame Walls, Magma Waves, seven essences (337), the far end finishes 329 |
| Trash | 29 kits (`trash[]`) for the packs, adds and hazards; interrupt armor from the walkthrough; five Jailor packs (the prisoners turn on the group and are freed, 336); Redmoon in the Entrenchment for 334; objects for 333, 335, 365 |
| Challenges | 838 / 839 per path, 840 any death, 841, 941-944; timer bonus 3203; Kill Enemies 5345 from trash |

A Redmoon Chaingun stays when Mordechai leaves for the lasers (reference: one still stands 5 s after he
left in a 2015 veteran run, https://www.youtube.com/watch?v=Q9fNxG9IK1Q, 20:48 to 20:53, its name over
it) and the first big beam that reaches it destroys it (derived: Molten Torrent 39391 has a damage row for
the Chaingun alone, prerequisite 13853; the small beams' 63328 has none).

The veteran Redmoon Chaingun shoots Plasma Balls (63357, Creature2 56890) that travel in a straight
line through where the player stood and burst (63359, knockback) on the first player within 3 m: the
wiki's "energy orb bullets [...] always travel in a straight line" (reference); rate, speed and reach
are a guess (`Scripts.Skullcano.Chaingun`, `Scripts.Skullcano.PlasmaBall`).

Mordechai's Evasive Maneuver: he jumps up and is out of sight (untargetable) while the lasers run,
then comes down beside a living player picked at random and fights from there; his platform is in
no table and the Targeted AOE (52881) is a forced move only, so there is no landing damage
(reference: the wiki's "leaves the room [...] will appear again"; where he lands is a guess).

Not built (labelled in the data, filed as enhancement issues): the quick-time
break of Into the Stew, a jump-aware Seismic Tremor and essences, a rotating
laser, jumping over the
veteran small beams, the chasm's Molten Tide, Scorching Embers and Blazing
Slag, the Environmental Hazard mushrooms and Ammunition Deposits, Kaskalak's
talk-to (820) and the objectives without points (362, 372, 376, 364, 1989,
5179), the Comm Call holograms, the datacubes, veteran health and interrupt
armor (the numbers are guesses), and any position that is not an anchor of
the tables.

## Open questions

1. Veteran HP and interrupt armor for every boss.
2. How the branch is chosen (objectives 339/340 are scripts: random, or the
   group's choice?). Built as random at Thunderfoot's death (guess).
3. Trash placement throughout; the 8 Foe Sacks, 5 treasures, 3 missile consoles,
   10 lava cores, 7 fire essences.
4. Laser-phase rotation speeds and the interval schedule.
5. "Redmoon Chaingun" (26236/26238, tagged e324): answered, it is the turret a Turret Grenade leaves (the name over it in the 2015 veteran run).

## Appendix: other derived abilities


#### Trash

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Ravenous Rush | 41378 | TD117+4 (square 3w x 3.5l x4; square 3w x 13l) | cast 0.75s | dmg phys 4N/6.5V, forced move, Knockdown 2.5s, npc delay 1500ms | `Trash - e148 - Ravenous Rush` | derived |
| Ravenous Frenzy | 41390 |   |  | DmgDealtPhys=1.2, scale, DmgDealtTech=1.2, DmgDealtMagic=1.2 | `Trash - e148 - Ravenous Frenzy - Ravenok - Skullcano` | derived |
| Essence Drain | 41394 | TD7416 (circle r5) | chan 5.5s | ->s53070 | `Trash - e148 - Essence Drain (Ravenok) - Grim-Grim` | derived |
| Essence Drain | 41424 | TD7238 (circle r7.5) | chan 5.5s | ->s53070 | `Trash - e148 - Essence Drain (Player) - Grim-Grim` | derived |
| Umbra Slash | 41605 | TD2909 (cone 9l 115deg) | cast 1s | forced move, ->s41613 | `Trash - Umbra Slash - Base n` | derived |
| Umbra Slash | 41613 | TD3897 (cone 9l 115deg) | cast 0.3s | dmg phys 4.5N/7V, Knockback | `Trash - Umbra Slash - Proxy n` | derived |
| Blightbrush | 41617 |   | cast 2s | ->s41621 | `Trash - Blightbrush - Base` | derived |
| Blightbrush | 41621 | TD2913 (circle r4) | cast 2s | dmg magic 5N/7V, Stun 4s | `Trash - Blightbrush - GTAE Proxy n` | derived |
| Condemnation | 41657 | TD2920 (cross 2.5w x 18l) | cast 2s | dmg magic DoT 1N/1.5V, npc delay 1000ms, Knockdown 2s | `Trash - Condemnation - Base n` | derived |
| Vitae Siphon | 41713 |   |  | dmg magic 1N/1.6V, forced move, Snare 4s | `Trash - Vitae Siphon - Leash Proxy n` | derived |
| Vitae Siphon | 41715 | TD2940+1 (cross 5w x 35l; circle r10) | chan 5s |  | `Trash - Vitae Siphon - Base n` | derived |
| Clawing Frenzy | 41717 | TD2942 (cone 6l 60deg) | cast 2.3s, chan 3.166s | dmg phys 2.5N/4V, Knockdown 2.75s, forced move | `Trash - Pounce - Clawing Frenzy - Proxy n` | derived |
| Mortar | 41719 | TD2943 (circle r5) | cast 1.5s | ->s41724 | `Trash - Mortar - Base n` | derived |
| Pounce | 41720 |   |  | forced move, ->s41717, npc delay 3250ms, Stun 3sV | `Trash - Pounce- Clawing Frenzy - Base n` | derived |
| Mortar | 41724 | TD2943 (circle r5) |  | dmg phys 2N/3.5V | `Trash - Mortar - Damage Proxy n` | derived |
| Gold Swell | 41738 |   | cast 2s | ->s41739, npc delay 1000ms | `Trash - Gold Swell - (for cast bar) Base n` | derived |
| Gold Swell | 41739 | TD2954+2 (circle r4.7; circle r4 x2) | cast 2s, chan 45s | dmg magic 0.5N/1V, Stun 3s, ->s41763 | `Trash - Gold Swell - Field Proxy n` | derived |
| Deadeye | 41752 | TD2951 (rect 0.5w x 40l) | cast 1s | dmg tech 6N/9.5V | `Trash - Dead Eye (Rifle) - Veteran` | derived |
| Concussion Blitz | 41753 | TD2980 (circle r3) |  | dmg phys 4N/7.75V, forced move, Disorient 5sV | `Trash - Concussion Blitz - Base n` | derived |
| Gold Crust | 41763 |   |  |  | `Trash - Gold Swell Immunity` | derived |
| Pile Driver | 41767 |   | cast 0.75s | dmg phys 6N/10.25V, forced move, Knockdown 2s | `Trash - Pile Driver - Fixation -Base n` | derived |
| Fixation | 41769 |   | cast 7s, chan 1.5s | ->s44312, ->s41770, proc | `Trash - Fixation - Base n` | derived |
| Trample | 41770 | TD2959 (cone 5.5l 180deg) | cast 5s, chan 6s | dmg phys 4.5N/7V, Knockback | `Trash - Fixation - Trample - Base  n` | derived |
| Clear Fixation | 41796 |   | chan 10s |  | `Trash - Clear Fixation` | derived |
| Debilitating Barrage | 41847 | TD2987 (cone 14l 60deg) | cast 4.1s | dmg tech 1.25N/1.75V, ->s41853, npc delay 1500ms | `Trash - Debilitating Barrage - Base` | derived |
| Debilitating Barrage | 41853 |   |  | prop16=-0, prop39=-0.01, Snare 15s | `Trash - Debilitating Barrage - Debuff Proxy` | derived |
| Marauder Cleave | 41874 | TD3029 (pie r7 90deg) | cast 2s | dmg phys 5N/7.75V, npc delay 1200ms | `Trash - Marauder Cleave` | derived |
| Molten Whip | 41885 |   |  | dmg tech 2N/3.5V, Pull, ->s41874 | `Trash - Molten Whip` | derived |
| Deadeye | 41899 | TD2951 (rect 0.5w x 40l) | cast 2s | dmg tech 4N | `Trash - Dead Eye (Pistols)` | derived |
| Kneecap | 41901 |   | cast 1s | dmg tech 1.5N/2.5V, Snare 7s | `Trash - Kneecap` | derived |
| Swipe | 44200 | TD3890 (cone 3l 120deg) | cast 1s | dmg phys 7.5N/12V | `Trash - Unarmed Melee Telegraph - Prisoners` | derived |
| Fixation | 44312 |   | chan 1.5s |  | `Trash - Fixation Proxy - Base n` | derived |
| Marauder Mortar | 46782 | TD4875+1 (circle r5 x2) | cast 2s | ->s52767, npc delay 5000ms | `Trash - Marauder Mortar - Base` | derived |
| Necrotic Bolt | 52572 |   | cast 0.266s | dmg magic 0.62N/2V | `Trash - Ranged Auto-Attack` | derived |
| Twinkle Toes | 52661 | TD7249+2 (cone 7l 50deg x2; cone 14l 50deg) | cast 1.8s | dmg phys 4N/4.5N/6V/7V, forced move, npc delay 1000ms | `Trash - Twinkle Toes Combo - Base n` | derived |
| Firebolt | 52704 |   | cast 0.266s | dmg magic 1.4N/2.75V | `Trash - Ranged Auto-Attack` | derived |
| Meteor | 52705 | TD7253 (circle r5) |  | dmg magic 6N/9.5V | `Trash - Furyspitter Meteor - Base n` | derived |
| Plasma Shot | 52742 |   |  | dmg tech 1N/2.75V | `Trash - All Humanoids - Rifle - Auto Attack` | derived |
| Marauder Mortar | 52767 | TD4876 (circle r5) |  | dmg tech 5.5N/8.5V | `Trash - Marauder Mortar - Damage Proxy` | derived |
| Mystical Bolt | 52852 |   | cast 0.333s | dmg magic 0.75N/2.25V | `Trash - Moodie 2HL - Arcane Bolt` | derived |
| Stolen Power | 53070 |   |  | DmgDealtPhys=1.03, DmgDealtTech=1.03, DmgDealtMagic=1.03 | `Trash - Hexweaver - Essence Drain Buff per Tick` | derived |
| Booming Screech | 53188 | TD7417+2 (circle r2; ring 6-7.5; ring 11.5-13) | cast 1.85s | dmg phys 4.5N/6.5V, npc delay 1000ms, Knockback | `Trash - Ravenous Razorbeak - Booming Screech - n Base` | derived |
| Debilitating Fusillade | 63589 |   | cast 4.1s | npc delay 1500ms, ->s63592, ->s63593, ->s63594, ->s63595 | `Trash - Debilitating Fusillade (V) - Base` | derived |
| Debilitating Fusillade | 63592 | TD9620 (circle r5) |  | dmg tech 0.5N/0.75V, ->s63791 | `Trash - Debilitating Fusillade (V) - Proxy 1` | derived |
| Debilitating Fusillade | 63593 | TD9620 (circle r5) |  | dmg tech 0.5N/0.75V, ->s63791 | `Trash - Debilitating Fusillade (V) - Proxy 2` | derived |
| Debilitating Fusillade | 63594 | TD9620 (circle r5) |  | dmg tech 0.5N/0.75V, ->s63791 | `Trash - Debilitating Fusillade (V) - Proxy 3` | derived |
| Debilitating Fusillade | 63595 | TD9620 (circle r5) |  | ->s63658 | `Trash - Debilitating Fusillade (V) - Proxy 4` | derived |
| Debilitating Fusillade | 63658 | TD9623 (circle r5) |  | dmg tech 1.5N/2.5V, ->s63791, Knockdown 1.5s | `Trash - Debilitating Fusillade (V) - Proxy 4a - Dmg` | derived |
| Debilitating Fusillade | 63791 |   |  | prop16=-0, prop39=-0.01, Snare 20s | `Trash - Debilitating Fusillade - Debuff Proxy` | derived |
| Slice | 70190 |   |  | dmg phys 1.4N/2.25V | `Trash - Moodie - Sword - Auto-Attack #1` | derived |
| Slash | 70191 |   |  | dmg phys 1.4N/2.25V | `Trash - Moodie - Sword - Auto-Attack #2` | derived |
| Tear | 70192 |   |  | dmg phys 1.32N/2.25V | `Trash - Ravenok - Auto-Attack #1` | derived |
| Swipe | 70193 |   |  | dmg phys 1.32N/2.25V | `Trash - Ravenok - Auto-Attack #2` | derived |
| Slice | 70194 |   |  | dmg phys 1.4N/2.25V | `Trash - Redmoon Gold Guardian - 2H Sword - Auto-Attack #1` | derived |
| Slash | 70195 |   |  | dmg phys 1.4N/2.25V | `Trash - Redmoon Gold Guardian - 2H Sword - Auto-Attack #2` | derived |
| Arcane Bolt | 70196 |   |  | dmg magic 1.4N/2.25V | `Trash - Redmoon Jailer - 2H Staff - Auto-Attack` | derived |
| Punch | 70197 |   |  | dmg phys 1.75N/2V | `Trash - Redmoon Prisoner - Unarmed - Auto Attack #1` | derived |
| Jab | 70198 |   |  | dmg phys 1.75N/2V | `Trash - Redmoon Prisoner - Unarmed - Auto Attack #2` | derived |
| Swipe | 70199 |   |  | dmg phys 1.32N/2.25V | `Trash - Redmoon Razortail - Auto-Attack #1` | derived |
| Tail Whip | 70200 |   |  | dmg phys 1.32N/2.25V | `Trash - Redmoon Razortail - Auto-Attack #2` | derived |
| Shot | 70201 |   |  | dmg tech 1.4N/2.25V | `Trash - Redmoon Gold Hoarder - Pistols - Auto-Attack #2` | derived |
| Blast | 70203 |   |  | dmg tech 1.4N/2.25V | `Trash - Redmoon Gold Hoarder - Pistols - Auto-Attack #1` | derived |
| Punch | 70204 |   |  | dmg phys 1.8N/2.88V | `Trash - Redmoon Wrestler - Unarmed - Auto Attack #1` | derived |
| Jab | 70205 |   |  | dmg phys 1.8N/2.88V | `Trash - Redmoon Wrestler - Unarmed - Auto Attack #2` | derived |
| Plasma Shot | 70207 |   |  | dmg tech 1.35N/2.75V | `Trash - Redmoon Sniper - Rifle - Auto Attack` | derived |
| Clobber | 70208 |   |  | dmg phys 1.53N/2.75V | `Trash - Redmoon Crusher - 2H Hammer - Auto-Attack #1` | derived |
| Smash | 70209 |   |  | dmg phys 1.7N/2.75V | `Trash - Redmoon Crusher - 2H Hammer - Auto-Attack #2` | derived |
| Plasma Shot | 70213 |   |  | dmg tech 1.5N/2.5V | `Trash - Redmoon Cannoneer - Rifle - Auto Attack` | derived |
| Deadeye | 80250 | TD2951 (rect 0.5w x 40l) | cast 2s | dmg tech 6N/9.5V | `Trash - Dead Eye (Rifle) - Normal` | derived |

#### Environment and events

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Redmoon Stinger Missiles | 31103 |   |  | dmg magic 0.1, Vulnerability 5s, proc | `e365 - Redmoon Stinger Missiles - Skullcano` | derived |
| Bewitchment | 31110 |   | cast 1.5s, chan 2.5s | dmg phys 2, Knockdown 5s, forced move, Silence 5s | `Moodie - 2HL PBAE Telegraph - Skullcano` | derived |
| Bane | 31111 |   | cast 1.5s | ->s31112, npc delay 2000ms | `Moodie - 2HL Line Attack - Skullcano - Base` | derived |
| Bane | 31112 |   |  | dmg magic 1, Knockdown 2s, forced move | `Moodie - 2HL Line Attack - Skullcano - Proxy AE` | derived |
| Delirium | 31113 |   | chan 2s | MoveSpeed=0.4 | `Moodie - 2HL PPAE - Skullcano - Base` | derived |
| Delirium | 31114 |   | chan 2.5s | dmg magic 2, forced move | `Moodie - 2HL - PPAE - Skullcano - Proxy` | derived |
| Hex | 31115 |   |  | dmg magic 1 | `Moodie 2HL - Caster - Auto-Attack - Skullcano` | derived |
| Hack and Slash | 31125 |   | chan 3.333s | ->s31126 | `Moodie 1H Sword - Progressive Telegr #1 - Skullcano - Base` | derived |
| Hack and Slash | 31126 |   |  | dmg phys 0.75 | `Moodie 1H Sword - Progressive Telegr #1 - Skullcano - Attack 1` | derived |
| Hack and Slash | 31128 |   |  | dmg phys 0.85 | `Moodie 1H Sword - Progressive Telegr #1 - Skullcano - Attack 2` | derived |
| Hack and Slash | 31129 |   |  | dmg phys 0.95 | `Moodie 1H Sword - Progressive Telegr #1 - Skullcano - Attack 3` | derived |
| Hack and Slash | 31130 |   |  | dmg phys 1.05, forced move | `Moodie 1H Sword - Progressive Telegr #1 - Skullcano - Attack 4` | derived |
| Shockwave | 31133 |   | cast 1.5s | ->s27493, ->s27504, ->s27505, ->s27507, ->s27508, MoveSpeed=0 | `Moodie 1H Sword - Telegraph Attack #2 - Skullcano - Base` | derived |
| Arcane Bolt | 31169 |   |  | dmg magic 1 | `Eeklu 2HL - Arcane Bolt - Skullcano` | derived |
| Health Burst | 31170 |   | cast 1.5s, chan 2.5s | Knockdown 2s, forced move | `Eeklu 2HStaff - Microburst - Skullcano - Base` | derived |
| Lightning Field | 31171 |   | cast 1.5s | ->s31172, npc delay 2000ms | `Eeklu 2H Staff -  Lightning Field - Skullcano - Base` | derived |
| Lightning Field | 31172 |   |  | dmg magic 1, Knockdown 2s, forced move | `Eeklu 2H Staff - Lightning Field - Skullcano - Proxy AE` | derived |
| Conjure Twister | 31173 |   | chan 1.5s | MoveSpeed=0.4 | `Eeklu 2H Staff - Conjure Twister - Skullcano - Base` | derived |
| Conjure Twister | 31174 |   | chan 2.5s | dmg magic 1, forced move | `Eeklu 2H Staff - Conjure Twister - Skullcano - PPAE` | derived |
| Longshot | 31175 |   | cast 1.5s | dmg phys 1, ->s31176, Knockdown 1.5s | `Humanoid 2H Rifle - Telegraph - Base - Skullcano` | derived |
| Longshot | 31176 |   |  |  | `Humanoid 2H Rifle - Telegraph - Proxy- Skullcano` | derived |
| Flak Shot | 31177 |   |  | npc delay 100ms, ->s31178, ->s31179, ->s31180, ->s31181, ->s31182 | `Humanoid Pistols - Telegraph - Base- Skullcano` | derived |
| Flak Shot | 31178 |   | cast 2.5s | dmg phys 2, forced move, Knockdown 2s | `Humanoid Pistols - Telegraph - Proxy 1- Skullcano` | derived |
| Flak Shot | 31179 |   | cast 2.5s | dmg phys 2, forced move, Knockdown 2s | `Humanoid Pistols - Telegraph - Proxy 2- Skullcano` | derived |
| Flak Shot | 31180 |   | cast 2.5s | dmg phys 2, Knockdown 2s, forced move | `Humanoid Pistols - Telegraph - Proxy 3- Skullcano` | derived |
| Flak Shot | 31181 |   | cast 2.5s | dmg magic 2, Knockdown 2s, forced move | `Humanoid Pistols - Telegraph - Proxy 4- Skullcano` | derived |
| Flak Shot | 31182 |   | cast 2.5s | dmg phys 2, Knockdown 2s, forced move | `Humanoid Pistols - Telegraph - Proxy 5- Skullcano` | derived |
| Wild Barrage | 31187 |   | chan 5.833s | ->s31188 | `Humanoid Pistols - Progressive Telegraph - Base- Skullcano` | derived |
| Wild Barrage | 31188 |   |  | dmg phys 0.25/0.25/0.25 | `Humanoid Pistols - Progressive Telegraph - Attack 1- Skullcano` | derived |
| Wild Barrage | 31189 |   |  | dmg phys 0.35/0.35/0.35 | `Humanoid Pistols - Progressive Telegraph - Attack 2- Skullcano` | derived |
| Wild Barrage | 31190 |   |  | dmg phys 0.45/0.45/0.45 | `Humanoid Pistols - Progressive Telegraph - Attack 3- Skullcano` | derived |
| Wild Barrage | 31191 |   |  | dmg phys 1, Knockdown 2s | `Humanoid Pistols - Progressive Telegraph - Attack 4- Skullcano` | derived |
| Wild Barrage | 31192 |   |  |  | `Humanoid Pistols - Progressive Telegraph - Fluff- Skullcano` | derived |
| Mortar | 31195 |   | chan 5s | ->s31196, npc delay 1000ms | `Humanoid 2H Rifle - Telegraph - Base  - Skullcano` | derived |
| Mortar | 31196 |   | chan 2.001s | dmg phys 1.5 | `Humanoid 2H Rifle - Telegraph - Proxy - Skullcano` | derived |
| Sweeping Blow | 31206 |   | cast 1.5s, chan 2s | dmg phys 1, Knockdown 12s, ->s31207, npc delay 3000ms | `Humanoid 2H Sword - Attack 1 - Skullcano` | derived |
| Sweeping Blow Impale | 31207 |   | cast 1.25s, chan 2s | dmg phys 2 | `Humanoid 2H Sword - Attack 1 - Skullcano` | derived |
| Shockwave | 31210 |   | cast 1.5s | ->s31211, ->s31212, ->s31213, ->s31214, ->s31215, MoveSpeed=0 | `Humanoid 2H Sword - Telegraph Attack #2 Base - Skullcano` | derived |
| Shockwave | 31211 |   | chan 0.084s | dmg phys 2, Knockdown 2s | `Humanoid 2H Sword - Telegraph Attack #1 (AE1) - Skullcano` | derived |
| Shockwave | 31212 |   | chan 0.084s | dmg phys 2, Knockdown 2s | `Humanoid 2H Sword - Telegraph Attack #1 (AE2) - Skullcano` | derived |
| Shockwave | 31213 |   | chan 0.084s | dmg phys 2, Knockdown 2s | `Humanoid 2H Sword - Telegraph Attack #1 (AE3) - Skullcano` | derived |
| Shockwave | 31214 |   | chan 0.084s | dmg phys 2, Knockdown 2s | `Humanoid 2H Sword - Telegraph Attack #1 (AE4) - Skullcano` | derived |
| Shockwave | 31215 |   | chan 0.084s | dmg phys 2, Knockdown 2s | `Humanoid 2H Sword - Telegraph Attack #1 (AE5) - Skullcano` | derived |
| Clawing Frenzy | 31227 |   | chan 3.166s | ->s31228 | `Razortail - Progressive Telegraph - Base - Skullcano` | derived |
| Clawing Frenzy | 31228 |   |  | dmg phys 1 | `Razortail - Progressive Telegraph - Attack 1 - Skullcano` | derived |
| Clawing Frenzy | 31229 |   |  | dmg phys 1 | `Razortail - Progressive Telegraph - Attack 2 - Skullcano` | derived |
| Clawing Frenzy | 31230 |   |  | dmg phys 1 | `Razortail - Progressive Telegraph - Attack 3 - Skullcano` | derived |
| Clawing Frenzy | 31231 |   |  | dmg phys 1 | `Razortail - Progressive Telegraph - Attack 4 - Skullcano` | derived |
| Clawing Frenzy | 31232 |   |  | dmg phys 2, Knockdown 2.75s, forced move | `Razortail - Progressive Telegraph - Attack 5 - Skullcano` | derived |
| Shredding Talons | 31233 |   | cast 0.416s, chan 3.6s | ->s31234, npc delay 500ms | `Ravenok - Progressive Telegraph - Base - Skullcano` | derived |
| Shredding Talons | 31234 |   |  | dmg phys 1 | `Ravenok - Progressive Telegraph - Attack 1 - Skullcano` | derived |
| Shredding Talons | 31235 |   |  | dmg phys 1 | `Ravenok - Progressive Telegraph - Attack 2 - Skullcano` | derived |
| Shredding Talons | 31236 |   |  | dmg phys 1 | `Ravenok - Progressive Telegraph - Attack 3 - Skullcano` | derived |
| Launcher PBAE | 31369 |   |  | ->s31103 | `e365 - Launcher PBAE 01 - Skullcano` | derived |
| ? | 31777 |   |  | DmgTakenPhys=0.95, DmgTakenTech=0.95, DmgTakenMagic=0.95 | `DEPRECATE e382 - Survivalist's Aura - Skullcano` | derived |
| Fluff Auto-Attack | 32747 |   |  |  | `c24788 - Skullcano - Fluff Auto-Attack` | derived |
| Antigen Rupture | 36499 | TD1207 (circle r15) | cast 1.5s | dmg magic 100, ->s74531 | `Skullcano - Mushroom - Environmental Hazard - Act 1` | derived |
| Enslaving Shot | 38290 | TD1621 (circle r5) |  | dmg tech 2.5, npc delay 0ms, Tether 15s | `Grund - Enslaving Shot` | derived |
| Fireball | 41317 | TD2806 (circle r5) | cast 1.5s | ->s41318 | `Skullcano - Lava Tube - Fireball - Base n` | derived |
| Fireball | 41318 | TD2806 (circle r5) |  | dmg magic 3 | `Skullcano - Lava Tube - Fireball - Proxy n` | derived |
| Bombshell | 41327 | TD2807 (circle r5) | cast 1s | dmg magic 3/1.5, Knockback, ->s40192 | `Skullcano - Lava Tube - Bombshell - Base` | derived |
| Molten Tide | 52132 |   | cast 180s | forced move, ->s52093 | `e329 - Molten Chasm - Molten Tide - Base` | derived |
| Molten Wave | 52579 | TD7149+5 (square 5w x 4l x6) | chan 60s | dmg magic 1N/3V, ->s52940, ->s52947 | `e329 - Molten Chasm - Molten Wave` | derived |
| e365 - Redmoon Stinger Missiles (Control Panel) - Skullcano | 53038 |   | chan 12s |  | `e365 - Redmoon Stinger Missiles (Control Panel) - Skullcano` | derived |
| e365 - Redmoon Stinger Missiles (Targeting FX) - Skullcano | 53242 |   | chan 12s | ->s31103 | `e365 - Redmoon Stinger Missiles (Targeting FX) - Skullcano` | derived |
| Molten Wave - Base | 54571 |   |  | ->s52579 | `e329 - Molten Chasm - Molten Wave` | derived |
| Magma Totem | 63292 |   | cast 1.5s |  | `e321 - Tugga - Magma Totem - Base - Summon` | derived |
| Magma Totem Pair | 63294 |   | cast 1.5s |  | `e321 - Tugga - Magma Totem Pair - Base` | derived |
| Magma Totem Trio | 63295 |   | cast 1.5s |  | `e321 - Tugga - Magma Totem Trio - Base` | derived |
| Molten Torrent | 63328 | TD2193 (cross 2.8w x 175l) | cast 4s, chan 15s | ->s63367 | `e324 - Mordechai - Terraformer - Molten Torrent - Base` | derived |
| Molten Rain | 63344 | TD9473+12 (circle r4.5 x13) | cast 1.5s, chan 2.5s | dmg magic 3.5, npc delay 1500ms, ->s39283, ->s72508 | `e321 - Tugga - Molten Rain - Base` | derived |
| Magma Plume | 63345 | TD9486+13 (square 4w x 3l x6; square 3w x 4l x6; square 2.8w x 2.8l; cross 3w x 26l) | cast 1.8s | dmg magic 4, Knockdown 2s, forced move, ->s72508, npc delay 1000ms | `e321 - Tugga - Magma Totem - Proxy` | derived |
| Magma Totem | 63346 |   | chan 60s | ->s63345, forced move | `e321 - Tugga - Magma Plume Totem - Base n Channel` | derived |
| Meat Wave | 63352 |   |  | summon c32616 | `e321 - Tugga - Meat Wave - Base` | derived |
| Disperse Grenades | 63370 |   | cast 1.5s, chan 1.501s | ->s63371 | `e324 - Mordechai - Disperse Grenades - Base - Skullcano` | derived |
| Turret Grenade | 63371 | TD1773 (circle r3) | cast 1.5s, chan 1.501s | ->s39493 | `e324 - Mordechai - Turret Grenade- Disperse Proxy - Skullcano` | derived |
| Molten Heat | 63687 |   |  | dmg magic DoT 0N/0V | `e328 - Lava Tube - Molten Heat - Skullcano` | derived |
| Heat Vent | 63697 | TD2793 (rect 5w x 15l) | chan 5.5s | dmg phys 6 | `e328 - Lava Tube - Heat Vent - Base` | derived |
| Collapse | 63698 | TD9659 (circle r3.2) | cast 3s | dmg phys 4.5, Knockdown 3s | `e328 - Lava Tube - Collapse - Base` | derived |
| Enraging Fury | 70631 |   | cast 2s | npc delay 1500ms, prop138=0.35V, prop139=0.35V, prop140=0.35V | `e322 - Thunderfoot - Enraging Fury (N/V)` | derived |
| Burning | 72508 |   |  | dmg magic DoT 0.5V | `e321 - Tugga - Burning - Base` | derived |
| Antigen Rupture | 74531 |   |  | dmg magic 0.2, Blind 3s, Knockdown 2s | `Skullcano - Mushroom - Environmental Hazard - Act 1 - Proxy - BEAX` | derived |

## Appendix: anchors

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 17726 | (627.9, -998.3, -199.6) | -10 | 1 | 1220 |  |
| 17870 | (632.2, -997.6, -219.5) | 168 | 1 | 1220 | Quest27598.WorldLocation2IdReceiver'Inspecting Skullcano Island' |
| 18090 | (508.5, -978.9, -367.9) | 0 | 1 | 1220 | objective 321: 'Defeat Stew-Shaman Tugga before he destroys the Lopp' |
| 18091 | (153.9, -922.3, -519.8) | 0 | 1 | 4793 | objective 322: 'Defeat Thunderfoot to open the way up to the volcano' |
| 18092 | (-670.8, -877.2, -1003.2) | 0 | 1 | 4794 | objective 323: 'Defeat Bosun Octog to reach the volcano's summit' |
| 18093 | (-787.3, -692.7, -457.9) | 68 | 1 | 1912 | objective 324: 'Defeat Mordechai Redmoon'; objective 376: 'Fight your way through the cave that leads to the Eldan Terr'; objective 841: 'St |
| 18109 | (35.0, -841.9, -920.7) | 0 | 250 | 1267 | objective 329: 'Make your way across the Lava-Flooded Chasm'; objective 839: 'Make your way across the Molten Chasm without any in the par' |
| 18110 | (-224.7, -869.5, -517.9) | 0 | 160 | 1220 | objective 328: 'Escort Chief Kaskalak through the Molten Cavern'; objective 838: 'Make your way through the Molten Cavern without anyone in  |
| 18113 | (-1025.0, -690.6, -440.4) | 0 | 120 | 1692 | objective 441: 'Find and loot Quartermaster Gruh'ar's secret stash' |
| 18120 | (-1242.8, -706.0, -522.5) | 0 | 160 | 1272 | objective 334: 'Rid Skullcano Island of the space pirate scourge, the Redmoo' |
| 18124 | (377.4, -952.7, -426.3) | 0 | 160 | 1220 |  |
| 18127 | (-418.9, -845.4, -960.3) | 0 | 160 | 1271 | objective 336: 'Defeat Redmoon Jailors to free the Redmoon Prisoners' |
| 18128 | (63.6, -890.2, -890.8) | 0 | 160 | 1267 | objective 337: 'Gather the Primal Fire Essences by jumping through them' |
| 18129 | (-229.1, -869.5, -518.5) | 0 | 160 | 1220 | objective 338: 'Mine Gold-Infused Lava Cores in the Molten Cavern' |
| 18143 | (106.2, -921.7, -550.4) | 206 | 1 | 4793 | objective 339: 'Scriptee' |
| 18153 | (76.7, -920.7, -533.8) | 0 | 1 | 4793 | objective 340: 'Scriptee' |
| 18273 | (-42.0, -904.2, -460.5) | 0 | 1 | 1270 | objective 362: 'Find Chief Kaskalak at the entrance to the Molten Cavern'; objective 820: 'Speak to Chief Kaskalak to escort him through the |
| 18553 | (71.0, -877.1, -866.4) | -111 | 1 | 1267 |  |
| 18554 | (-27.2, -843.5, -931.8) | 0 | 1 | 1267 |  |
| 18669 | (-1118.2, -693.6, -354.0) | 0 | 1 | 1220 |  |
| 18692 | (649.0, -994.8, -288.5) | 110 | 1 | 1220 | objective 382: '' |
| 18693 | (-188.1, -830.1, -827.9) | 59 | 1 | 1271 |  |
| 18694 | (-1277.9, -732.7, -787.1) | 162 | 1 | 1272 |  |
| 18728 | (-1274.1, -707.2, -649.6) | -13 | 160 | 1272 | objective 365: 'Hack the Redmoon's Cluster Missile Consoles to launch the Cl' |
| 18854 | (-40.6, -904.1, -459.1) | 58 | 1 | 1270 |  |
| 18855 | (-284.5, -869.7, -434.3) | 0 | 1 | 1270 |  |
| 18856 | (-300.6, -851.3, -558.4) | 0 | 1 | 1220 |  |
| 18857 | (-292.2, -833.6, -641.4) | 0 | 1 | 1220 |  |
| 18879 | (-712.0, -879.7, -1001.0) | 78 | 1 | 4794 | objective 372: 'Gather your party on the Redmoon Hauling Platform' |
| 19071 | (-172.0, -830.6, -866.2) | 59 | 1 | 1271 |  |
| 19150 | (-584.0, -871.4, -1036.2) | 0 | 1 | 1271 |  |
| 19562 | (-255.7, -869.6, -534.1) | 127 | 1 | 1270 |  |
| 19563 | (-143.4, -868.3, -453.5) | 12 | 1 | 1270 |  |
| 19564 | (-171.0, -867.3, -511.9) | 153 | 1 | 1270 |  |
| 19565 | (-258.8, -869.5, -537.5) | 226 | 1 | 1270 |  |
| 19566 | (-243.2, -868.7, -488.5) | 199 | 1 | 1270 |  |
| 19567 | (-268.0, -869.8, -413.4) | -32 | 1 | 1270 |  |
| 19568 | (-254.3, -869.1, -410.8) | 16 | 1 | 1270 |  |
| 19569 | (-245.2, -872.0, -412.6) | -48 | 1 | 1270 |  |
| 19570 | (-197.5, -872.4, -413.2) | 78 | 1 | 1270 |  |
| 19571 | (-312.7, -856.5, -468.3) | 79 | 1 | 1270 |  |
| 19572 | (-324.7, -849.5, -511.6) | 221 | 1 | 1270 |  |
| 19573 | (-296.2, -850.7, -538.5) | 85 | 1 | 1270 |  |
| 19574 | (-309.9, -850.3, -620.9) | 129 | 1 | 1270 |  |
| 19575 | (-341.2, -850.5, -612.5) | -93 | 1 | 1270 |  |
| 19576 | (-231.2, -850.1, -569.6) | 0 | 1 | 1270 |  |
| 19577 | (-197.5, -849.8, -588.0) | 62 | 1 | 1270 |  |
| 19578 | (-223.2, -850.0, -614.0) | 184 | 1 | 1270 |  |
| 19579 | (-260.3, -830.2, -668.9) | 10 | 1 | 1270 |  |
| 19580 | (-250.2, -830.2, -687.0) | 70 | 1 | 1270 |  |
| 19581 | (-298.7, -831.1, -672.5) | -65 | 1 | 1270 |  |
| 19582 | (-295.2, -835.8, -734.1) | 180 | 1 | 1270 |  |
| 19583 | (-253.0, -831.7, -735.5) | 0 | 1 | 1270 |  |
| 19584 | (-205.3, -832.2, -765.1) | 111 | 1 | 1270 |  |
| 19718 | (-1187.2, -692.0, -360.5) | -41 | 1 | 1272 | objective 440: 'Find Quartermaster Gruh'ar and relieve him of his stash' |
| 25271 | (-1163.4, -688.8, -354.7) | 0 | 1 | 1272 |  |
| 25273 | (-1268.2, -721.6, -775.8) | 196 | 1 | 1272 |  |
| 25713 | (-794.3, -692.7, -456.8) | 0 | 1 | 1912 |  |
| 25837 | (-744.6, -893.4, -1027.2) | 230 | 1 | 4794 |  |
| 25949 | (-635.6, -874.1, -1039.9) | -14 | 1 | 4794 |  |
| 26951 | (-722.7, -682.5, -444.6) | 88 | 128 | 1912 |  |
| 26952 | (-753.4, -690.6, -445.5) | 0 | 1 | 1912 |  |
| 28063 | (-752.8, -702.7, -445.0) | 0 | 1 | 1912 |  |
| 30190 | (150.0, -926.0, -450.9) | 0 | 1 | 4793 |  |
| 30191 | (153.4, -925.5, -462.3) | 0 | 1 | 4793 |  |
| 30192 | (147.3, -925.1, -477.3) | 0 | 1 | 4793 |  |
| 30193 | (135.8, -924.4, -454.6) | 0 | 1 | 4793 |  |
| 30202 | (140.2, -923.8, -467.1) | 0 | 1 | 4793 |  |
| 30203 | (127.7, -921.9, -463.8) | 0 | 1 | 4793 |  |
| 30210 | (96.2, -920.0, -479.6) | 0 | 1 | 4793 |  |
| 30211 | (82.8, -920.8, -484.7) | 0 | 1 | 4793 |  |
| 30212 | (107.4, -921.9, -474.7) | 0 | 1 | 4793 |  |
| 30213 | (94.7, -921.6, -494.0) | 0 | 1 | 4793 |  |
| 30214 | (81.2, -921.4, -500.0) | 0 | 1 | 4793 |  |
| 30219 | (92.1, -923.2, -512.6) | 0 | 1 | 4793 |  |
| 30220 | (105.4, -923.1, -519.2) | 0 | 1 | 4793 |  |
| 30221 | (103.3, -923.4, -505.5) | 0 | 1 | 4793 |  |
| 30222 | (113.5, -923.1, -526.9) | 0 | 1 | 4793 |  |
| 30223 | (107.4, -921.3, -488.9) | 0 | 1 | 4793 |  |
| 30224 | (145.2, -922.8, -496.9) | -19 | 1 | 4793 |  |
| 30227 | (129.6, -923.6, -504.9) | -19 | 1 | 4793 |  |
| 30228 | (116.8, -923.7, -507.6) | -19 | 1 | 4793 |  |
| 30229 | (146.3, -923.4, -511.9) | -19 | 1 | 4793 |  |
| 30231 | (135.9, -923.0, -520.6) | -19 | 1 | 4793 |  |
| 30232 | (123.4, -923.3, -520.5) | -19 | 1 | 4793 |  |
| 30326 | (115.1, -922.5, -463.4) | 0 | 1 | 4793 |  |
| 30327 | (120.3, -923.4, -491.3) | 0 | 1 | 4793 |  |
| 30328 | (133.3, -923.8, -492.5) | 0 | 1 | 4793 |  |
| 30329 | (120.5, -923.0, -475.0) | 0 | 1 | 4793 |  |
| 30330 | (131.3, -924.6, -477.8) | 0 | 1 | 4793 |  |
| 30365 | (121.0, -923.5, -487.3) | 36 | 1 | 4793 |  |
| 30428 | (120.3, -922.3, -518.8) | 0 | 1 | 4793 |  |
| 30429 | (141.4, -922.6, -497.0) | 0 | 1 | 4793 |  |
| 30430 | (140.1, -925.0, -464.2) | 0 | 1 | 4793 |  |
| 30431 | (104.9, -921.5, -475.1) | 0 | 1 | 4793 |  |
| 30432 | (90.3, -922.8, -502.1) | 0 | 1 | 4793 |  |
| 31914 | (-652.2, -877.5, -999.2) | -65 | 1 | 4794 |  |
| 32287 | (-704.9, -490.6, -584.7) | 0 | 1 | 1220 |  |
| 40469 | (509.7, -974.1, -373.9) | -90 | 1 | 1220 |  |
| 40815 | (58.7, -905.3, -752.4) | 0 | 1 | 1267 |  |
| 40816 | (58.0, -904.4, -777.8) | 0 | 1 | 1267 |  |
| 40817 | (85.1, -902.7, -772.8) | 0 | 1 | 1267 |  |
| 40818 | (81.4, -908.2, -790.7) | 0 | 1 | 1267 |  |
| 40819 | (95.2, -903.9, -800.9) | 0 | 1 | 1267 |  |
| 40820 | (91.1, -903.6, -820.8) | 0 | 1 | 1267 |  |
| 40821 | (64.0, -913.6, -821.3) | 0 | 1 | 1267 |  |
| 40822 | (-79.0, -849.5, -954.7) | 0 | 1 | 1267 |  |
| 40873 | (131.0, -893.9, -816.0) | 0 | 1 | 1267 |  |
| 40874 | (141.7, -891.4, -835.2) | 0 | 1 | 1267 |  |
| 40875 | (-104.8, -849.2, -904.1) | 0 | 1 | 1267 |  |
| 40876 | (-53.4, -847.8, -933.7) | 0 | 1 | 1267 |  |
| 40877 | (-51.8, -848.0, -933.8) | 0 | 1 | 1267 |  |
| 40878 | (-52.4, -847.7, -935.6) | 0 | 1 | 1267 |  |
| 40883 | (-55.6, -847.3, -935.7) | 0 | 1 | 1267 |  |
| 40884 | (-53.2, -848.1, -930.9) | 0 | 1 | 1267 |  |
| 40963 | (56.1, -884.0, -930.5) | 238 | 1 | 1267 |  |
| 40969 | (-149.5, -851.1, -974.5) | -92 | 1 | 1267 |  |
| 40971 | (50.9, -883.4, -964.2) | 0 | 1 | 1267 |  |
| 40972 | (15.8, -877.5, -972.8) | 0 | 1 | 1267 |  |
| 40973 | (-9.0, -871.4, -996.3) | 0 | 1 | 1267 |  |
| 40974 | (-41.3, -869.7, -965.7) | 0 | 1 | 1267 |  |
| 40979 | (-61.0, -860.0, -992.7) | 0 | 1 | 1267 |  |
| 40984 | (-104.1, -848.8, -975.0) | 0 | 1 | 1267 |  |
| 40985 | (-49.5, -848.2, -936.7) | 0 | 1 | 1267 |  |
| 41033 | (84.8, -892.9, -721.5) | 127 | 1 | 1267 |  |
| 41084 | (63.0, -909.7, -650.3) | 219 | 1 | 1267 |  |
| 41179 | (133.2, -897.3, -797.8) | 0 | 1 | 1267 |  |
| 41180 | (152.3, -892.1, -819.6) | 0 | 1 | 1267 |  |
| 41181 | (124.8, -890.9, -839.8) | 0 | 1 | 1267 |  |
| 41182 | (-114.9, -849.0, -923.3) | 0 | 1 | 1267 |  |
| 41183 | (-127.8, -848.8, -899.3) | 0 | 1 | 1267 |  |
| 41184 | (-139.0, -848.0, -918.7) | 0 | 1 | 1267 |  |
| 41414 | (-14.2, -904.6, -452.1) | 83 | 1 | 1220 |  |
| 43950 | (-655.0, -852.2, -1060.4) | 184 | 1 | 4794 |  |
| 43953 | (-753.4, -695.0, -445.5) | 0 | 1 | 1912 |  |
| 46807 | (86.5, -913.1, -607.0) | 29 | 1 | 1267 |  |
| 47207 | (357.4, -953.5, -418.8) | 0 | 1 | 1220 |  |
| 47208 | (482.3, -977.6, -372.4) | 0 | 1 | 1220 |  |
| 47209 | (434.1, -968.1, -440.6) | 0 | 1 | 1220 |  |
| 48013 | (319.5, -947.0, -425.0) | 0 | 1 | 1220 |  |
| 48014 | (162.4, -911.3, -486.1) | -126 | 1 | 1220 |  |
| 48015 | (-52.8, -847.9, -933.5) | 162 | 1 | 1267 |  |
| 48016 | (-325.4, -850.6, -617.5) | -108 | 1 | 1270 |  |
| 48017 | (-1007.2, -692.4, -498.6) | 0 | 1 | 1692 |  |
| 48261 | (-852.3, -693.5, -460.3) | -37 | 1 | 1220 |  |
| 50130 | (177.4, -920.9, -453.6) | 0 | 1 | 1220 |  |
| 50138 | (-586.3, -870.3, -1030.3) | 88 | 1 | 4794 |  |
| 50952 | (-363.0, -843.7, -932.2) | 0 | 159 | 1271 |  |
| 50953 | (-1323.9, -726.4, -797.6) | 0 | 11 | 1272 | QuestDirectionEntry3963: '' |
| 50954 | (-1244.4, -704.2, -459.5) | 0 | 10 | 1272 | QuestDirectionEntry3964: '' |
| 50955 | (-1273.5, -689.8, -375.2) | 0 | 10 | 1272 | QuestDirectionEntry3965: '' |
| 50956 | (-1105.3, -690.6, -425.7) | 0 | 8 | 1692 | QuestDirectionEntry3958: '' |
| 50957 | (-1022.7, -690.3, -384.8) | 0 | 8 | 1692 | QuestDirectionEntry3959: '' |
| 50958 | (-974.1, -690.8, -384.5) | 0 | 8 | 1692 | QuestDirectionEntry3960: '' |
| 50959 | (-896.2, -692.2, -453.0) | 0 | 8 | 1692 | QuestDirectionEntry3961: '' |
| 50960 | (-868.5, -690.1, -478.8) | 0 | 8 | 1692 | QuestDirectionEntry3962: '' |
| 50961 | (-1133.0, -693.6, -350.6) | 0 | 1 | 1692 | objective 333: 'Gather Shiny Objects of pure gold for the Lopp in the golden' |
| 51101 | (-704.6, -692.7, -411.3) | 67 | 1 | 1912 |  |

