# Ruins of Kel Voreth

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). Method in
`README.md`. Data: `apps/bezgelor_data/priv/data/instances/ruins-of-kel-voreth.json`.

## Sources

| Key | Source | Quality |
|---|---|---|
| [KVW] | https://wildstaronline-archive.fandom.com/wiki/Ruins_of_Kel_Voreth (snapshot https://web.archive.org/web/20230427120642/https://wildstaronline-archive.fandom.com/wiki/Ruins_of_Kel_Voreth) | Full walkthrough: trash, bosses, veteran notes, medals |
| [DU] | https://web.archive.org/web/2015/http://dulfy.net/2014/07/13/wildstar-veteran-kel-voreth-dungeon-guide/ | Veteran guide with HP, interrupt armor and phases; the best numbers |
| [JH] | https://web.archive.org/web/2016/http://www.jabbithole.com/public-events/forging-an-armageddon-161 and `/zones/ruins-of-kel-voreth-21` | Data-mined objectives and object names |
| [ACH] | https://wildstar.fandom.com/wiki/List_of_Ruins_of_Kel_Voreth_achievements | Achievements and titles |

Videos: Dulfy veteran Grond https://www.youtube.com/watch?v=JJtxySqCr34, Gurka
https://www.youtube.com/watch?v=0HbuYaRufgQ, Drokk
https://www.youtube.com/watch?v=-llbYI0pTlo, Trogun
https://www.youtube.com/watch?v=bRC17Hepq5k; full veteran run (SywoGG)
https://www.youtube.com/watch?v=VCM6cmoxlXg; official "WildStar Weekly" walkthrough
https://www.youtube.com/watch?v=Z7a3ijKCp8k.

## Overview

**Client identity (derived):**

- World.tbl row 1336: asset `Map\OsunDungeon`, name "Ruins of Kel Voreth", type 11, flags 320, primeLevelMax 15, veteranTierScalingType 1, rewardRotationContentId 15.
- Chunk bounds [1010, 1010, 1070, 1070] (32-unit cells, origin cell 1024), so the playable box is roughly x -448..1472, z -448..1472 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 44 `.area` files under `Map/OsunDungeon/`; the ones with real geometry (>20 KB) are: 3d3d (27 KB), 3d3e (271 KB), 3d3f (318 KB), 3d40 (212 KB), 3e3d (927 KB), 3e3e (1329 KB), 3e3f (1338 KB), 3e40 (1213 KB), 3e41 (303 KB), 3f3d (1224 KB), 3f3e (1339 KB), 3f3f (1525 KB), 3f40 (1930 KB), 3f41 (1149 KB), 3f42 (852 KB), 403d (1214 KB), 403e (1383 KB), 403f (2106 KB), 4040 (3402 KB), 4041 (2956 KB), 4042 (1936 KB), 413d (896 KB), 413e (1079 KB), 413f (2102 KB), 4140 (3848 KB), 4141 (3389 KB), 4142 (2321 KB), 4143 (399 KB), 423d (48 KB), 423e (216 KB), 423f (1371 KB), 4240 (2127 KB), 4241 (2130 KB), 4242 (1892 KB), 4243 (856 KB), 4340 (22 KB), 4341 (75 KB), 4342 (231 KB), 0707 (55 KB), 0708 (47 KB), 0807 (68 KB), 0808 (89 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 1329 "Ruins of Kel Voreth"; 1660 "Digsite: Scar" (parent 1329); 1661 "The Exanite Forges" (parent 1329); 1662 "The Blood Pit" (parent 1329); 4789 "Digsite: Scar" (parent 1660); 4790 "The Exanite Forge" (parent 1661).
- MatchingGameMap 11: "Ruins of Kel Voreth", game type 68 "Dungeons - Level 25+" (team 5, level 25-50), recommended item level 25, achievement category 172.
- MatchingGameMap 16: "Prime: Ruins of Kel Voreth", game type 87 "PRIME 0 Scaled Dungeons - Level 50+" (team 5, level 50-50), recommended item level 70, achievement category 172.
- MatchingGameMap 113: "Prime: Ruins of Kel Voreth", game type 81 "PRIME Dungeons - Level 50+" (team 5, level 50-50), recommended item level 80, achievement category 172.
- InstancePortal 25: "Leave the Ruins of Kel Voreth", level 0-0, expected completion 0 min, portal type 2; portal creature(s) c33525.
- InstancePortal 26: "Enter the Ruins of Kel Voreth", level 22-25, expected completion 35 min, portal type 0; portal creature(s) c33528.
- InstancePortal 42: "Leave the Ruins of Kel Voreth", level 0-0, expected completion 0 min, portal type 3; portal creature(s) c40771.

- Level: normal creatures are level 25 (derived, Creature2 32531/32534/32536);
  portal 22-25 (derived, InstancePortal 26), queue 25 (derived, MatchingGameType 68).
  [KVW] says level 20 with a minimum of 17, from launch, when it was one of the
  first two dungeons (reference); the client is later. Veteran creatures are level
  50, tier 5; Prime reuses them (derived, no Prime rows).
- Open-world entrance: creature 33528 "Enter the Ruins of Kel Voreth" at
  (-756.6, -795.0, -435.7) in Auroria (world 22, area 1551), rotation 1.02 rad
  (derived: NF world DB capture, `nf-worlddb/repo/Olyssia/Auroria.sql` line 34443).
  South-east Auroria (reference, [KVW]).
- Instance start: WorldLocation2 40297 (116.5, -873.8, 64.9) (guess: next to the
  quest receiver 45073 and the public event anchor 18557).
- Exit: creature 40771 (derived, InstancePortal 42); in-world exit 33525 "Exit to
  Auroria" (derived, InstancePortal 25).
- Expected time 35 minutes (derived, InstancePortal 26); timer bonus 40 minutes
  (derived, objective 3202). Silver needed under 40 minutes at launch (reference,
  [DU], [KVW]).

## Layout and progression

Three zones (derived, WorldZone 1662 "The Blood Pit", 1660 "Digsite: Scar"
containing 4789 for Drokk, 1661 "The Exanite Forges" containing 4790 for Trogun),
matching [KVW]'s "The Arena", "Eldan Ruins" and "The Exanite Forge" (reference).

1. **The Blood Pit** (y -874 to -899, z 58-303). Players drop in, so there is no
   retreat (reference, [KVW]); door 32777 "Blood Pit Gate" (derived). The arena
   is ringed by Bone Cage traps that root players and most NPCs and respawn over
   time; kill 3 packs, the rest leave, and Grond enters (reference, [KVW];
   objective 445 "Fight your way through the Blood Pit" counts 3, derived). Grond's
   anchor WL25145 (195.4, -899.4, 225.7) (derived, objective 444). Door 32779 "To
   Act 2 Gate" (derived) opens after him. It has no model: it is bound
   (ActivePropId) to the map's door prop 1382663, PRP_Door_Osun_A_000 at
   (268.8, -915.3, 296.4), the north-east of the arena's three Osun doors, where
   the stairs to the rest of the dungeon start (derived prop; guess which door).
2. **Eldan ruins / Digsite: Scar** (objective area WL25607 (612.3, -862.5, 684.5)
   r160, derived). Slow sweeping lasers, disabled by using satellite dishes,
   climbing the green platforms they spawn and switching off the panel at the top
   (reference, [KVW]); objectives 459 (5 Eldan Phase Monitors 33768) and 869
   (hidden: 4 Monitoring Stations 33764 turn on the jump puzzles) (derived).
   Challenge 847 "Dodging the Defense" (derived) completes as Drokk dies (reference:
   https://youtu.be/BrL6ftfuGhM?t=1442). Optional
   Darkwitch Gurka, anchor WL25403 (718.5, -858.7, 719.6) r39 (derived, objective
   453), "might not spawn on every run" (reference, [KVW]); her spoils, objective
   454, WL25460 (derived).
3. **Drokk's room** (zone 4789) at WL25324 (596.4, -882.8, 976.5) (derived,
   objective 446). About 30 unassigned anchors cover the floor from x 538 to 657
   and z 891 to 1006 (derived positions; guess: construct spawn and missile
   points). Door 34155 and the "Post Drokk Forcefield" 54221 (derived).
4. **The Exanite Forges** (objective area WL25603 (192.5, -799.5, 776.2) r160,
   derived): forges to destroy (461, 6), war supplies to burn (451, 10)
   (derived).
5. **Trogun's forge** (zone 4790) at WL25325 (-24.8, -736.5, 990.3) (derived,
   objective 449), with another grid of about 30 anchors (guess: spheres and
   fireball targets). The steps in front of the forge do massive damage
   (reference, [KVW]).

Boss order: Grond -> (Gurka, optional, needed for silver) -> Drokk -> Trogun
(reference, [DU]).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 161 "Forging an Armageddon" (type 1, zone 1329):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 444 | KillTargetGroup | 1 | TG3841: 32534, 32535 | WL25145 (195.4, -899.4, 225.7) | 500 | main | Defeat Grond the Corpsemaker |
| 445 | KillTargetGroup | 3 | TG3972 | WL25145 (195.4, -899.4, 225.7) | 0 | main | Fight your way through the Blood Pit: You must fight your way through the Blood Pit before you can progress |
| 446 | KillTargetGroup | 1 | TG3842: 32536, 32539 | WL25324 (596.4, -882.8, 976.5) | 500 | main | Defeat Slavemaster Drokk |
| 447 | KillTargetGroup | 5 | TG3909: 32555, 32556, 32618, 32619 | WL25603 (192.5, -799.5, 776.2) r160 | 375 | optional | Kill Battlesworn and Darkwitch Osun: Kill powerful Battlesworn and Darkwitch Osun |
| 448 | KillTargetGroup | 11 | TG4973: 32547, 32549, 37110, 37111, 37113, 37114 | WL25607 (612.3, -862.5, 684.5) r160 | 375 | optional | Kill Mechano Slavers and Eldan constructs: Kill Osun Mechano Slavers and the Eldan constructs they control |
| 449 | ScriptWithoutCount | 0 |  | WL25325 (-24.8, -736.5, 990.3) | 500 | main | Defeat Forgemaster Trogun  |
| 450 | KillTargetGroup | 18 | TG3905: 32621, 32623, 32626, 32628, 32714, 32622, 32624, 32627 ... | WL25607 (612.3, -862.5, 684.5) r160 | 375 | optional | End the suffering of Slaves: Put the Kel Voreth Slaves out of their misery |
| 451 | ActivateTargetGroupChecklist | 10 | TG3916: 33334 | WL25603 (192.5, -799.5, 776.2) r160 | 375 | optional | Burn War Supplies: Burn Kel Voreth War Supplies  |
| 453 | KillTargetGroup | 1 | TG3850: 33049, 33050 | WL25403 (718.5, -858.7, 719.6) r39 | 500 | optional | Find and defeat Darkwitch Gurka |
| 456 | ActivateTargetGroupChecklist | 6 | TG4422: 33155 | WL25607 (612.3, -862.5, 684.5) r160 | 375 | optional | Access hidden Eldan Data Storage: Access the hidden Eldan Data Storage devices |
| 457 | ActivateTargetGroupChecklist | 1 | TG3908: 33305 |  | 0 | path? | Install a local health station |
| 459 | ActivateTargetGroupChecklist | 5 | TG4022: 33768 | WL25607 (612.3, -862.5, 684.5) r160 | 0 | optional | Disable the Exo-Lab defenses: Disable the activated Exo-Lab defenses |
| 461 | ActivateTargetGroupChecklist | 6 | TG3903: 33302 | WL25603 (192.5, -799.5, 776.2) r160 | 375 | optional | Destroy Kel Voreth forges: Destroy the forges of Kel Voreth |
| 845 | Script | 0 |  |  | 0 | challenge | Deathless in the Dungeon: Finish the entire Dungeon without anyone dying |
| 846 | KillTargetGroup | 15 | TG3972 | WL25325 (-24.8, -736.5, 990.3) | 400 | challenge, 600s limit | Osun elimination: Kill as many Voreth Osun as you can before time expires |
| 847 | Script | 0 |  | WL25324 (596.4, -882.8, 976.5) | 400 | challenge | Dodging the Defense: Defeat Slavemaster Drokk without anyone being hit by the exo-lab defense systems |
| 869 | ActivateTargetGroupChecklist | 4 | TG4028: 33764 |  | 0 | optional | [Hidden] these turn on the jump puzzles leading up to the phase blaster monitors |
| 975 | Script | 0 |  |  | 400 | challenge | Bone-Dancing With Grond: Kill Grond, but do not let anyone get trapped in a bone cage |
| 976 | Script | 0 |  |  | 400 | challenge | The Sky Is Falling: Defeat Slavemaster Drokk without any players being hit by Homing Barrage |
| 977 | Script | 0 |  |  | 400 | challenge | Trogun Man!: Defeat Forgemaster Trogun, but do not let him gain any stacks of Essence of Primal Fire |
| 1695 | TalkTo | - | TG6534 | WL25145 (195.4, -899.4, 225.7) | 0 | main |  |
| 3202 | ScriptWithoutMax | 0 |  |  | 2500 | main | Timer Bonus: Complete the Ruins of Kel Voreth within 40 minutes for bonus points towards a medal. |
| 5178 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the dungeon: Guide the rookie through the dungeon for extra rewards! |
| 5344 | Script | 18 | TG14476: 75736 |  | 2000 | optional | Kill Enemies: Kill Enemies within the Ruins of Kel Voreth |

## Encounters

Ability tables are derived from Spell4 rows tagged with the boss's objective id
(coefficients normal/veteran; `->s` = proxy).

### Grond the Corpsemaker (objective 444)

- 32534 / 32535 (derived). Veteran 1M HP, 4 interrupt armor (reference, [DU]).
- Frontal **and** rear cleave (Bite/Chomp 18 m cones, Buck a 55 degree rear cone,
  derived), so DPS stand at the sides; fight mid-arena so knockbacks don't throw
  players into cages (reference, [KVW], [DU]).
- **Thrash** (37315 -> 40109, Sand Blast 48829: an 8 m x 45 m line, derived):
  normal, a line rotating counter-clockwise, appearing behind him each time he
  bucks; knockback and disarm (reference, [KVW]). Veteran: 1 s cast then a 5.5 s
  interruptible channel needing 5 interrupts (reference, [DU]; derived cast 5.5 s,
  channel 5.8 s on 40109).
- **Scratch Itch / Bellow** ("Grond has a nasty itch!"): Bloodsucker Fleas (33837
  / 56485) fixate random players, 3 normal ([KVW]), 4 veteran never on the tank
  ([DU]); kite them into Bone Cages (Bone Clamp 60618, Stun 3.5 s, derived).
  Veteran fleas (440k HP) that are not caged before Bloodlust ends explode and
  split (reference, [DU]; Bloodburst 63099: 20 s cast, 7.5 m, summons Bloodspawn
  Flea 56575, derived). Bellow (37585: 20 m circle, then Subdue 8 s and knockback
  via 50232, derived) is the veteran knockback and disarm before the fleas
  ([DU]).
- **Mutilate** ("Grond goes into a murderous frenzy!"; 37223: a 10 m circle then
  45 and 90 degree cones, 4.25 s cast, derived): jumps to a random player,
  knockdown, cleaves; below about 40% on normal ([KVW]); no fixed percentage on
  veteran, where it replaces Thrash ([DU]).
- Soft enrage on veteran: cages stop respawning (reference, [KVW]). Blood Frenzy
  (38051: +15% damage, derived) is a likely enrage buff (guess).
- Challenge 975 "Bone-Dancing With Grond": nobody trapped in a cage (derived).

**Implementation (F3, guess).** Arena script spawns the 3 packs in sequence
(objective 445), then Grond; Bone Cages are hazard creatures (54294) that root
on contact and respawn on a timer (stop on veteran). Flea adds use a fixate
target; caging them is a collision check with a cage unit.

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Mutilate | 37223 | TD1469+2 (circle r10; cone 23l 45deg; cone 23l 90deg) | cast 4.25s | dmg phys 3.5N/1.5N/1.75V/4.5V, forced move, Knockdown 1.5s, Knockback, npc delay 800ms | `e444 - Grond - Mutilate - Base` | derived |
| Bite | 37281 | TD1406 (cone 18l 40deg) |  | dmg phys 0.8N/1.5V, npc delay 1500ms | `e444 - Grond - Auto-Attack #1 - Base` | derived |
| Chomp | 37282 | TD1406 (cone 18l 40deg) |  | dmg phys 0.8N/1.5V, npc delay 1500ms | `e444 - Grond - Auto-Attack #2 - Base` | derived |
| Thrash | 37315 |   | cast 2s, chan 3.5s | ->s40109, forced move, ->s48829, npc delay 1000ms | `e444 - Grond - Thrash - Base` | derived |
| Bellow | 37585 | TD2613 (circle r20) | cast 2s | dmg phys 4, ->s50232, npc delay 1500ms | `e444 - Grond - Bellow - Base` | derived |
| Blood Frenzy | 38051 |   |  | DmgDealtPhys=1.15, npc delay 1500ms, DmgDealtTech=1.15, DmgDealtMagic=1.15 | `e444 - Grond - Blood Frenzy - Base` | derived |
| Sudden Pushback | 38264 |   |  | forced move, AbilityRestriction 1s | `e444 - Sudden Pushback - Kel Voreth` | derived |
| Thrash | 40109 | TD1425 (circle r10) | cast 5.5s, chan 5.8s | dmg phys 2, forced move | `e444 - Grond - Thrash - Damage Proxy` | derived |
| Headbutt | 40117 |   | cast 0.667s | dmg phys 2N/2.5V, forced move, Knockback | `e444 - Grond - Headbutt - Base` | derived |
| Buck | 40118 | TD2455 (cone 18l 55deg) | cast 0.4s | dmg phys 2N/2.5V, Knockback | `e444 - Grond - Buck - Base` | derived |
| Expel Flea | 40354 |   |  | forced move | `e444 - Grond - Expell Flea - Normal - Base` | derived |
| Gorge | 40361 |   | cast 1s | dmg phys 1N/1.7V | `e444 - Grond - Flea - Auto-Attack - Base` | derived |
| Bone Clamp | 40784 |   |  | dmg phys 10/0.2N/0.35V, Stun 3.5s | `e444 - Grond - Bone Trap - CC Proxy` | derived |
| Bone Trap Suicide | 40786 |   |  | dmg phys 2 | `e444 - Grond - Bone Trap - Suicide` | derived |
| Sand Blast | 48829 | TD5742 (square 8w x 45l) | cast 0.4s | dmg phys 2N/2.5V, Knockback | `e444 - Grond - Thrash - Sand Blast - LAE Damage Proxy` | derived |
| Bellow | 50232 |   |  | Subdue 8s, Knockback | `e444 - Grond - Bellow - CC Proxy` | derived |
| Shame the Cravenhearted | 51384 |   |  | forced move, AbilityRestriction 2.5s, prop134=0 | `e444 - Blood Pit - Shame the Cravenhearted- Base` | derived |
| Scratch Itch | 58769 |   | cast 10.134s, chan 3.5s | ->s80303, summon c33837 | `e444 - Grond - Scratch Itch - Base n` | derived |
| Bone Clamp | 60618 | TD8942 (shape6 [2.5, 0.2, 2.5, 10.0]) | cast 2s | ->s40784, ->s72258 | `e444 - Grond - Bone Trap - Base` | derived |
| Bloodburst | 63099 | TD9394 (circle r7.5) | cast 20s | dmg phys 15/2, scale, forced move, summon c56575 | `e444 - Grond - Bloodburst - Veteran - Base` | derived |
| Mutilate | 63209 |   |  | ->s37223 | `e444 - Grond - Mutilate - Find Random Target` | derived |
| [HIDDEN] Hate Target | 71036 |   |  |  | `e444 - Grond - Hate Target - Base` | derived |
| [HIDDEN] Scratch Itch - Mark Primary Target | 71037 |   |  | ->s58769, ->s63129 | `e444 - Grond - Mark Primary Target - Scratch Itch` | derived |
| Bone Clamp | 72258 |   |  | forced move | `e444 - Grond - Bone Trap - CC Proxy` | derived |
| Itch Scratching | 80303 |   |  | DmgTakenPhys=0.1, DmgTakenMagic=0.1, DmgTakenTech=0.1 | `e444 - Grond - Itch Scratching - Normal` | derived |

### Darkwitch Gurka (optional, objective 453)

- 33049 / 33050 (derived). Veteran 626k HP; interrupt armor 2 normal, 4 veteran
  (reference, [KVW], [DU]).
- **Deadly Defilement** (44305 -> 44304: 2.5 m circles; veteran 63507 -> 63510, 4 m,
  derived): a circle under each player every 2 s, 5 per player, leaving shadow
  pools that turn into spikes; not interruptible ([KVW], [DU]).
- **Afflicted Ground**: 4 lines of pools radiating from her, usually followed by
  Deadly Defilement ([KVW], [DU]). No matching client spell was found (open
  question).
- **Blinding Dark** (44315: 4 s cast, 60 m, Blind 5 s; veteran adds Subdue 10 s,
  derived): interrupt or face away; veteran below about 30% ([KVW], [DU]).
- Bug at launch: interrupting during Deadly Defilement froze her with no loot
  (reference, [KVW]).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Deadly Defilement | 44304 | TD844 (circle r2.5) | cast 1.5s | dmg magic 2N/3V | `Miniboss - e453 - Darkwitch Gurka - Deadly Defilement - Proxy` | derived |
| Deadly Defilement | 44305 |   | cast 2s | ->s44304, npc delay 1000ms | `Miniboss - e453 - Darkwitch Gurka - Deadly Defilement - Base n` | derived |
| Blinding Dark | 44315 | TD9599 (circle r60) | cast 4s | dmg magic 2N/4.5V, ->s51974 | `Miniboss - e453 - Darkwitch Gurka - Blinding Flash - Base n` | derived |
| Blinding Dark | 51974 |   |  | Blind 5s | `Miniboss - e453 - Darkwitch Gurka - Blinding Flash - Proxy` | derived |
| Arcane Bolt | 63505 |   | cast 0.55s | dmg magic 1.2N/3V | `Miniboss - e453 - (V) Darkwitch Gurka -  Ranged Auto-Attack` | derived |
| Afflicted Soil | 63506 | TD4689+16 (circle r4 x17) | cast 1.5s, chan 2.5s | Snare | `Miniboss - e453 - (V) Darkwitch Gurka - Afflicted Soil` | derived |
| Deadly Defilement | 63507 |   | cast 1.5s | ->s63510, npc delay 1000ms | `Miniboss - e453 - (V) Darkwitch Gurka - Deadly Defilement - Base` | derived |
| Blinding Dark | 63508 | TD9599 (circle r60) | cast 4s | dmg magic 3N/4.5V, ->s63511 | `Miniboss - e453 - (V) Darkwitch Gurka - Blinding Dark - Base` | derived |
| Deadly Defilement | 63510 | TD9598 (circle r4) | cast 1s | dmg magic 3N/4.5V | `Miniboss - e453 - (V) Darkwitch Gurka - Deadly Defilement - Proxy` | derived |
| Blinding Dark | 63511 |   |  | Blind 5s, Subdue 10s | `Miniboss - e453 - (V) Darkwitch Gurka - Blinding Flash - Proxy` | derived |
| Gurka's Wrath | 81564 |   |  |  | `e453 - Gurka's Non Combat Fluff Visuals` | derived |

### Slavemaster Drokk (objective 446)

- 32536 / 32539 (derived). Veteran 1.2M HP (reference, [DU]). Interrupt armor 2
  (derived: Spell4 39292 "Drokk - Sets Interrupt Armor" = 2; 39290 removes it and
  applies a 7 s Moment of Opportunity).
- Normal phases (reference, [KVW]):
  1. 100-80%: **Deplete Silo** (39156 -> Homing Barrage 39342: 3 m circles,
     derived), small circle on a player then a falling missile, plus melee.
  2. 80%: he vanishes and **Bombshell Constructs** (35538) pour out of the green
     portal; each explodes as a large circle (Detonate 39303: 16 m, 6 s,
     derived).
  3. 80-40%: **Enslave** about 10 s in (39201 -> 39274: everyone teleported to the
     edge and tethered 45 s, derived) to Enslavement Units (35418, 35535); break
     with a CC break or by killing the pylon. **Suppression Wave** (59041 -> 51563:
     expanding rings from 10 m to 45 m, derived) continues for the rest of the
     fight.
  4. 40%: chase. **Destructo Constructs** (35424) follow the holder of the
     Tracking Beacon (63237 -> 39293, derived), which re-targets about every 15 s
     via Reorient (74965, 3 s cast, derived), 2-3 times; Self-Destruct (39202:
     7 m, derived).
  5. 40-0%: Deplete Silo, Suppression Wave and 3 Bombshells at intervals.
- Veteran has 8 phases (100-83, Bombshells, 83-63, chase with a 3-beacon DoT,
  63-43 with Lockdown tethers 63143, 43-25 tethered while he casts 6 s room-wide
  shockwaves and then Suppression Wave, chase with Bombshells, Suppression Wave
  spam) (reference, [DU]). The names "Deplete Silo" and "Homing Barrage" are used
  inconsistently between [KVW] and [DU]; the client confirms Deplete Silo proxies
  into Homing Barrage (derived).
- Challenges: 847 (nobody hit by the exo-lab defenses), 976 "The Sky Is Falling"
  (nobody hit by Homing Barrage) (derived).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Deplete Silo | 39156 |   | chan 6s | ->s39342 | `e446 - Drokk - Deplete Silo` | derived |
| Smash | 39183 |   |  | dmg phys 0.9N/1.7V | `e446 - Drokk - Auto-Attack #1` | derived |
| Bash | 39184 |   |  | dmg phys 0.9N/1.7V | `e446 - Drokk - Auto-Attack #2` | derived |
| Enslave | 39201 | TD2098 (circle r100) | cast 2s | dmg phys 1.75N/2.2V | `e446 - Drokk - Tether CC PBAE - Kel Voreth - Normal - Base` | derived |
| Self-Destruct | 39202 | TD2096 (circle r7) | cast 0.1s | dmg tech 25N/10/40V | `e446 - Drokk - Destructo Bot - Self Destruct` | derived |
| Tracking Target | 39203 | TD13577 (circle r5) |  | ->s74790 | `e446 - Drokk - Destructo Bot - Tracking Target` | derived |
| Enslave | 39274 |   |  | Tether 45sN, Tether 45sV, despawn, Disable 0.7s | `e446 - Drokk - Tether CC PBAE - Kel Voreth - Normal - Proxy` | derived |
| Drokk - Removes Interrupt Armor - Triggers MoO | 39290 |   |  | Vulnerability 7s | `e446 - Drokk - Removes Interrupt Armor - Triggers MoO` | derived |
| Drokk - Sets Interrupt Armor | 39292 |   |  | InterruptArmor=2 | `e446 - Drokk - Interrupt Armor - Sets Interrupt Armor to 2` | derived |
| Tracking Beacon | 39293 |   |  | dmg tech DoT 0.23N/0.6V | `e446 - Drokk - Tracking Beacon - Buff Proxy` | derived |
| Detonate | 39303 | TD2153 (circle r16) | cast 6s | dmg tech 25N/40V, despawn | `e446 - Drokk - Bombshell Bot - Detonate` | derived |
| Homing Barrage | 39342 | TD2072 (circle r3) |  | dmg tech 1.75N/2.25V | `e446 - Drokk - Homing Barrage - Auto Attack Base` | derived |
| Enhance Speed | 39344 |   |  | MoveSpeed=0.7 | `e446 - Drokk - Destructo Bot - Enhance Speed` | derived |
| Construct Name Change | 50084 |   |  |  | `e446 - Drokk - Construct Name Change` | derived |
| Construct Name Revert | 50104 |   |  |  | `e446 - Drokk - Construct Name Revert` | derived |
| Suppression Wave | 51563 | TD2066+5 (circle r10; ring 12-17; ring 19-24; ring 26-31; ring 33-38; ring 40-45) |  | dmg tech 3N/4V, Knockdown 3sV | `e446 - Drokk - Suppression Wave - Proxy` | derived |
| Bombshell Target | 51587 |   |  |  | `e446 - Drokk - Select Bombshell Targets - Phase 4` | derived |
| Grants Schematic: Drokk's Slavebreaking Trophy | 57923 |   |  |  | `e446 - Drokk - Drokk's Slavebreaking Trophy - Armorer` | derived |
| Grant Schematic: Drokk's Willbreaking Boots | 58278 |   |  |  | `e446 - Drokk - Drokk's Willbreaking Boots - Outfitter` | derived |
| Suppression Wave | 59041 | TD9388 (circle r10) | cast 3s | ->s51563, npc delay 700ms | `e446 - Drokk - Suppression Wave - Base` | derived |
| Suppression Field | 63131 | TD9388 (circle r10) |  | dmg tech DoT 1N/1.5V, Snare | `e446 - Drokk - Suppression Field - Base` | derived |
| Lockdown | 63143 |   |  | dmg tech DoT 0.4N/0.55V, Tether 15s, ->s63145 | `e446 - Drokk - Lockdown - Base` | derived |
| Tracking Beacon | 63237 |   |  | ->s39293 | `e446 - Drokk - Tracking Beacon - Base n` | derived |
| Tracking Beacon | 63241 |   |  |  | `e446 - Drokk - Tracking Beacon - Effect End Proxy` | derived |
| [HIDDEN] Homing Barrage | 70857 |   |  | ->s39342 | `e446 - Drokk - Homing Barrage - Find Random Target` | derived |
| [HIDDEN] Lockdown | 70858 |   |  | ->s63143 | `e446 - Drokk - Lockdown - Find Random Target` | derived |
| [HIDDEN] Find Beacon | 74790 |   |  | ->s74791 | `e446 - Drokk - Find Beacon - AE Proxy` | derived |
| [HIDDEN] Chase Threat | 74791 |   |  |  | `e446 - Drokk - Modify Threat` | derived |
| [HIDDEN] Chase Fluff | 74796 |   |  |  | `e446 - Drokk - Chase Fluff` | derived |
| Reorient | 74965 |   | cast 3s |  | `e446 - Drokk - Destructobot - Reorient` | derived |

### Forgemaster Trogun (objective 449)

- 32531 / 32533 (derived). Veteran 1.2M HP, 4 interrupt armor on Volcanic Strike
  (reference, [DU]).
- **Opening**: "The air becomes charged with Exanite." Invulnerable at the forge
  for about 17 s channeling Exanite Weapon (38802: 17.6 s cast, derived); dodge
  red circles ([KVW], [DU]).
- **Phase 1** (100-60% per [KVW], 100-50% per [DU]): **Volcanic Strike** (51970;
  63106 veteran: 5 m circle on the tank, 2 s knockdown, derived) leaving lingering
  rocks and fire (Inferno 51991 -> 52014, derived); **Forgemaster's Call** (52512:
  7 s cast, derived): orbs (Spheres of Primal Fire 53854) roll in from all sides;
  a player who catches one gets an Assault/Support buff, each orb that reaches him
  stacks Essence of Primal Fire (58770: +5%, derived) up to 4 ([KVW], [DU]).
- **Phase 2** (60% or 50%): back at the forge, invulnerable; Exanite Weapon throws
  blades down the stairs (Exanite Shards 51860, derived); strafe behind the
  forcefield ([KVW], [DU]).
- **Phase 3**: phase 1 plus outward blades on Forgemaster's Call ([KVW], [DU]).
- Veteran: Volcanic Strike more often and longer-lasting; every orb must be
  caught ([KVW]). Challenge 977 "Trogun Man!": no Essence of Primal Fire stacks
  (derived).
- Fissure (51431/67360), Flame Monument (52572/67362), Lava Spout (52573/67364)
  are Prime-flagged helpers (derived names; [JH] lists them).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| [DEPRECATE] Foehunter | 38772 | TD1848 (circle r18) | chan 6s | dmg phys 0.4, ->s58727 | `Forgemaster Trogun - Foehunter - Special 1 -  Proxy` | derived |
| [DEPRECATE] Foehunter | 38785 |   | chan 10s | ->s51596 | `Forgemaster Trogun - Foehunter - Special 1 -  Clear Foe` | derived |
| Clobber | 38793 |   |  | dmg phys 0.84N/1.45V, ->s58767 | `e449 - Forgemaster Trogun - Auto-Attack #1` | derived |
| Smash | 38794 |   |  | dmg phys 0.84N/1.45V, ->s58767 | `e449 - Forgemaster Trogun - Auto-Attack #2` | derived |
| Exanite Weapon | 38802 |   | cast 17.6s | ->s51859, npc delay 13200ms, ->s52521, ->s52507, ->s40052, ->s40053 | `e449 - Forgemaster Trogun - Exanite Weapon - Base` | derived |
| ? | 40570 | TD2603 (square 6w x 60l) | cast 1.5s, chan 15s | dmg magic 0.3 | `Forgemaster Trogun - Field Proxy - Seismic Stomp` | derived |
| ? | 40700 |   | cast 1s | ->s51740, ->s40705, forced move, npc delay 10000ms, Snare 10s | `[KV] Forgemaster Trogun - Telegraph #4 - Shout - Tier 1` | derived |
| ? | 40705 | TD2627+4 (circle r10; circle r15; circle r20; circle r25; circle r30) | cast 10.5s, chan 10.5s | dmg magic 1 | `Trash - Forgemaster Trogun - Exanite Blast` | derived |
| Exanite Weapon | 45012 |   | cast 2s |  | `e449 - Forgemaster Trogun - Exanite Weapon - NCB` | derived |
| [DEPRECATE] Momentum | 48770 |   |  | DmgDealtPhys=1.03, DmgDealtTech=1.03, DmgDealtMagic=1.03 | `Forgemaster Trogun - e449 - Momentum - Kel Voreth` | derived |
| [DEPRECATE] Remove Momentum | 48790 |   |  |  | `Forgemaster Trogun - e449 - Remove Momentum` | derived |
| [DEPRECATE] Foehunter | 51583 | TD1904 (circle r18) | cast 2s | ->s38772, proc, ->s39288 | `Forgemaster Trogun - Foehunter - Base` | derived |
| Moment of Opportunity | 51596 |   |  | Vulnerability 3.5s, proc, ->s39288 | `e449 - MoO - 3.5s - Trogun` | derived |
| [DEPRECATE] AoE Spell Force Remove | 51686 |   |  |  | `Forgemaster Trogun - AoE Spell Force Remove - Base` | derived |
| [DEPRECATE] Exanite Vortex | 51740 |   |  | Disorient 10.5s, Snare 10.5s | `Forgemaster Trogun - Exanite Vortex - Base` | derived |
| Exanite Shards | 51859 |   | chan 15s |  | `e449 - Forgemaster Trogun - Exanite Shards - Base` | derived |
| Exanite Shards | 51860 | TD7096+4 (square 1w x 2.5l x4; shape6 [2.0, 14.0, 2.0, 0.0]) | chan 15s | dmg phys DoT 1.3N/2.75V | `e449 - Forgemaster Trogun - Exanite Shards - Damage` | derived |
| [DEPRECATE] Devastate | 51969 |   |  | dmg phys 4 | `Trash - Kel Voreth - Forgemaster Trogun - Devastate - Base` | derived |
| Volcanic Strike | 51970 | TD7198 (circle r5) | cast 2s | dmg phys 4N/5V, ->s52507, Knockdown 2s, npc delay 1000ms, ->s58767 | `e449 - Forgemaster Trogun - Volcanic Strike - Base` | derived |
| [DEPRECATE] Volcanic Strike | 51971 | TD7114+1 (circle r5 x2) | cast 0.75s | dmg phys 1, Knockback | `[KV] - Kel Voreth - Forgemaster Trogun - Volcanic Strike - GTAE` | derived |
| [DEPRECATE] Volcanic Strike | 51972 | TD7114+1 (circle r5 x2) | chan 180s | dmg phys 0.25 | `[KV] - Kel Voreth - Forgemaster Trogun - Volcanic Strike - PBAE Channeled` | derived |
| [DEPRECATE] Meteor | 51973 | TD7113 (circle r12.5) | cast 1s | dmg phys 2, Knockdown 2.5s | `[KV] Kel Voreth - Forgemaster Trogun - Meteor - Base` | derived |
| Fireball | 51976 | TD7130+1 (circle r2; circle r3.2) | cast 0.5s, chan 120s | ->s53110, despawn | `e449 - Forgemaster Trogun - Fireball - Base` | derived |
| Inferno | 51991 | TD7116 (circle r5) | cast 1.5s | dmg phys 4N/5V, ->s52014 | `e449 - Forgemaster Trogun - Inferno - Base` | derived |
| [DEPRECATE] Inferno | 51992 | TD7128 (circle r7.5) | cast 1.5s, chan 180s | dmg phys 2, Knockback | `[KV] - Kel Voreth - Forgemaster Trogun - Inferno - Burst` | derived |
| [DEPRECATE] Inferno | 51994 | TD7129 (circle r5) | cast 1s, chan 180s | dmg phys 0.25, despawn | `- Kel Voreth - Forgemaster Trogun - Inferno - Targeted AE` | derived |
| Inferno | 52014 | TD7116 (circle r5) | chan 180s | dmg phys DoT 3.5N/4.5V | `e449 - Forgemaster Trogun - Inferno - Channel` | derived |
| Exanite Weapon | 52302 |   |  | prop42=1.15, prop0=1.05 | `e449 - Forgemaster Trogun - Exanite Weapon - Boss Buff` | derived |
| Exanite Power | 52303 |   |  | prop39=100 | `e449 - Forgemaster Trogun - Exanite Weapon - Dash Regen Buff` | derived |
| Exanite Hammer | 52418 |   |  |  | `e449 -  Forgemaster Trogun - Exanite Hammer - Base` | derived |
| Forgemaster's Call | 52512 | TD8772 (circle r8) | cast 7s | dmg phys 1N/2V, ->s58751, ->s59762, npc delay 1500ms | `e449 - Kel Voreth - Forgemaster Trogun - Forgemaster's Call - Base` | derived |
| Cataclysm Eruption | 52513 |   |  |  | `e449 - Forgemaster Trogun - Eruption - Fluff` | derived |
| Exanite Weapon | 52521 | TD7448 (circle r32.1) | chan 14s | dmg phys 2N/3V, Knockback | `e449 - Forgemaster Trogun - Rock Show - Damage AE Proxy` | derived |
| [DEPRECATE] Interrupt Armor Check | 52522 |   |  |  | `[KV] - Kel Voreth - Forgemaster Trogun - Interrupt Armor Check - Base` | derived |
| Molten Breath | 53077 | TD7413 (cone 24l 30deg) | cast 2s, chan 17.6s | dmg magic 2N/3V | `e449 - Trogun - Rock Show - Molten Breath` | derived |
| Fireball | 53110 | TD7415+1 (circle r2; circle r3.2) |  | dmg magic 3N/6.5V, despawn | `e449 - Forgemaster Trogun - Fireball - AE Proxy` | derived |
| Molten Gusher | 54819 | TD7809 (square 31w x 26l) |  | dmg magic DoT 2N/4V | `e449 - Forgemaster Trogun - Molten Gusher - Base` | derived |
| Foehunter | 58727 |   | chan 6s | forced move | `Forgemaster Trogun - Foehunter - Pull Proxy` | derived |
| Summon Spheres of Primal Fire | 58751 |   |  |  | `e449 - Forgemaster Trogun - Summon Spheres` | derived |
| Aura of Primal Fire | 58764 | TD8773 (circle r2) |  | ->s60387 | `e449  - Forgemaster Trogun - Flame Sphere Aura` | derived |
| Surge of Primal Fire | 58767 |   |  | dmg phys 0.75N/1.25V | `e449 - Forgemaster Trogun - Flame Sphere Explosion` | derived |
| Essence of Primal Fire | 58770 |   |  | prop163=1.05, AssaultRating=1.05, SupportRating=1.05 | `e449 - Forgemaster Trogun - Flame Sphere Aura Buff` | derived |
| Bad Aura of Primal Fire | 58777 | TD8782 (circle r5) |  | ->s60387 | `e449 -  Forgemaster Trogun - Flame Sphere Aura` | derived |
| Essence of Primal Fire | 60501 |   |  |  | `e449 -  Forgemaster Trogun - Flame Sphere Aura Buff` | derived |
| Volcanic Strike | 63106 | TD7198 (circle r5) | cast 2s | dmg phys 5.6, ->s52507, Knockdown 2s, npc delay 1000ms, ->s58767 | `e449 - Forgemaster Trogun - Volcanic Strike - Veteran Base` | derived |
| Exanite Cuts | 63107 |   |  | dmg phys DoT 0.25N/0.2V, DmgTakenPhys=1.2, DmgTakenTech=1.2, DmgTakenMagic=1.2 | `e449 -  Forgemaster Trogun - Flame Sphere Aura Buff` | derived |
| Essence of Primal Fire | 80331 |   |  |  | `e449 - Trogun - Essence of Primal Fire Beam` | derived |

## Trash

Composition **derived** (Creature2), abilities **reference** ([KVW], [DU]),
placement **reference** (JSON spawns with a `pack` field): each pack stands at a
dense spot of its creatures' retail sightings in the Jabbithole archive, the
members on the most-seen places of their kind within 15 m
(`tools/research/kel_voreth_jabbithole.py`, PACKS). Members per pack follow
[KVW]. Beastmaster packs were seen along whole corridors (x 400-440 and
x 240-290): they probably patrolled in retail; here they stand at their
most-seen spot.

Kits checked against the spells the Jabbithole archive saw each mob cast
(reference): every active spell is in a kit except Empowered Hammer (51957 buff,
procs 51958/51959 on hits; seen on Beastmasters and Battlesworn, labelled e461,
the forge objective): when it is cast is not known.

| Mob (normal / veteran) | Area | Notes |
|---|---|---|
| Blood Pit Gladiator 51068 / 51069 + 4 Blood Pit Slaves (37119-37128) | Arena | 2 IA. Mighty Swing (frontal cone, long cast, interruptible); Gladiator Rampage (leap, then 2 more) |
| Blood Pit Necromancer 50991 / 50992 | Arena | 3 IA. Raise the Dead (3 Blood Pit Skeletons 50998); Wail of the Darkwitch (pull, then 3 expanding rings) |
| Voreth Gladiator 51453 / 51454 + 4 Kel Voreth Slaves (32621-32715) | Ruins | Slaves cast Break the Chains (AoE snare); objective 450 counts 18 slaves (derived) |
| Enslaved Augmentor 37113 / 37114 + Voreth Mechano Slaver 32547 / 32549 | Ruins | Augmentor 2 IA, Dual Saw (44468, line), Rejuvenate (heals the Slaver). Slaver: Mighty Swing, Hammer Down, Stomp (49943) |
| Enslaved Protector 37110 / 37111 + 2 Enslaved Probes 37791 / 37792 | Ruins | 4 IA. Lockdown (40712, guess: just before the beam), Exterminate beam (one-shot on veteran); probes re-summoned; Self Destruct on death |
| Voreth Beastmaster 32606 / 32607 + 2 Warhounds 32727 / 32726 | Forge | 2 IA. Pulverize (knockback circle), Release the Hounds (40689), Delicious Meat Snacks; hounds Mutilate |
| Voreth Blinded Slaver 32614 / 32613 + 4 slaves | Forge | 2 IA. Motivation (40629: buffs slaves in the circle, then Gutsplosion 8 m), Magma Plume (three-line frontal), Conflagrate |
| Voreth Darkwitch 32618 / 32619 | Forge | 3 IA. Impending Doom (40702 -> 40703: trailing circles on a random player), Rupture (cone, knockback), 15 s ramping DoT (Dread 40708) |
| Voreth Battlesworn 32555 / 32556 | Forge | Seismic Trample (40693/40695: 5 m x 27.5 m lines), Hammer of Wrath (40692: group damage + Subdue 10 s, uninterruptible) |
| Voreth Necromancer 51432 / 51433 + skeletons 51478 | Ruins and Forge (three, reference) | Raise Dead 51975 summons the skeletons; Wail of the Darkwitch 50304, Arcane Bolt 51965 (reference, Jabbithole) |

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 32531 | Forgemaster Trogun | `[KV] e449 - Forgemaster Trogun - Normal` | 25 | Group Prime | 17 (Vehicle) | 691 |
| 32533 | Forgemaster Trogun | `[KV] e449 - Forgemaster Trogun - Veteran` | 50 | Group Prime | 17 (Vehicle) | 691 |
| 32534 | Grond the Corpsemaker | `[KV] e444 - Grond the Corpsemaker - Boss - Normal` | 25 | Group Prime | 17 (Vehicle) | 691 |
| 32535 | Grond the Corpsemaker | `[KV] e444 - Grond the Corpsemaker - Boss - Veteran` | 50 | Group Prime | 17 (Vehicle) | 691 |
| 32536 | Slavemaster Drokk | `[KV] e446 - Drokk - Boss - Normal` | 25 | Group Prime | 17 (Vehicle) | 691 |
| 32539 | Slavemaster Drokk | `[KV] e446 - Drokk - Boss - Veteran` | 50 | Group Prime | 17 (Vehicle) | 691 |
| 51422 | Fissure | `[KV] e449 - Forgemaster Trogun - Volcanic Strike Fissure` | 25 | Group Prime | 22 (Summoner) | 691 |
| 51431 | Fissure | `[KV] e449 - Forgemaster Trogun - Fissure` | 20 | Group Prime | 17 (Vehicle) | 691 |
| 52572 | Flame Monument | `[KV] e449 - Forgemaster Trogun - Flame Monument` | 20 | Group Prime | 17 (Vehicle) | 691 |
| 52573 | Lava Spout | `[KV] e449 - Forgemaster Trogun - Lava Spout` | 20 | Group Prime | 22 (Summoner) | 691 |
| 53854 | Sphere of Primal Fire | `[KV] e449 - Forgemaster Trogun - Flame Sphere` | 20 | Group Prime | 17 (Vehicle) | 691 |
| 67360 | Fissure | `[KV] e449 - Forgemaster Trogun - Fissure Veteran` | 50 | Group Prime | 17 (Vehicle) | 691 |
| 67362 | Flame Monument | `[KV] e449 - Forgemaster Trogun - Flame Monument Veteran` | 50 | Group Prime | 17 (Vehicle) | 691 |
| 67364 | Lava Spout | `[KV] e449 - Forgemaster Trogun - Lava Spout Veteran` | 50 | Group Prime | 22 (Summoner) | 691 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 33049 | Darkwitch Gurka | `[KV] Miniboss - e453 - Darkwitch Gurka - Normal` | 25 | Group Superior | 17 (Vehicle) | 691 |
| 33050 | Darkwitch Gurka | `[KV] Miniboss - e453 - Darkwitch Gurka - Veteran` | 50 | Group Superior | 17 (Vehicle) | 691 |
| 33091 | Eldan Phase Blaster | `[KV] e459 - Eldan Phase Blaster - Hazard - Veteran ` | 50 | Group Superior | 17 (Vehicle) | 219 |
| 33789 | Blood Pit Corpse | `e444 - Kel Voreth - Blood Pit Corpse` | 1 | Group Superior | 10 (MeleeDPS) | 0 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 32547 | Voreth Mechano Slaver | `[KV] Trash - Kel Voreth Mechano Slaver - Normal` | 25 | Group Grunt | 10 (MeleeDPS) | 691 |
| 32549 | Voreth Mechano Slaver | `[KV] Trash - Kel Voreth Mechano Slaver - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 691 |
| 32555 | Voreth Battlesworn | `[KV] Trash - Kel Voreth Battlesworn - Normal` | 25 | Group Challenger | 10 (MeleeDPS) | 691 |
| 32556 | Voreth Battlesworn | `[KV] Trash - Kel Voreth Battlesworn - Veteran` | 50 | Group Challenger | 10 (MeleeDPS) | 691 |
| 32606 | Voreth Beastmaster | `[KV] Trash - Kel Voreth Beastmaster - Normal` | 25 | Group Grunt | 1 (Bruiser) | 691 |
| 32607 | Voreth Beastmaster | `[KV] Trash - Kel Voreth Beastmaster - Veteran` | 50 | Group Grunt | 1 (Bruiser) | 691 |
| 32613 | Voreth Blinded Slaver | `[KV] Trash - Kel Voreth Blinded Slaver - Veteran` | 50 | Group Grunt | 14 (RangedDPS) | 691 |
| 32614 | Voreth Blinded Slaver | `[KV] Trash - Kel Voreth Blinded Slaver - Normal` | 25 | Group Grunt | 14 (RangedDPS) | 691 |
| 32618 | Voreth Darkwitch | `[KV] Trash - Kel Voreth Darkwitch - Normal` | 25 | Group Challenger | 14 (RangedDPS) | 691 |
| 32619 | Voreth Darkwitch | `[KV] Trash - Kel Voreth Darkwitch - Veteran` | 50 | Group Challenger | 14 (RangedDPS) | 691 |
| 32621 | Kel Voreth Slave | `Kel Voreth Slave - D8 Chua - Normal - Kel Voreth` | 25 | Group Fodder | 1 (Bruiser) | 691 |
| 32622 | Kel Voreth Slave | `[KV] Trash - Kel Voreth Slave - Chua - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 32623 | Kel Voreth Slave | `Kel Voreth Slave - D8 Draken_F - Normal - Kel Voreth` | 25 | Group Fodder | 1 (Bruiser) | 691 |
| 32624 | Kel Voreth Slave | `[KV] Trash - Kel Voreth Slave - Draken Female - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 32626 | Kel Voreth Slave | `Kel Voreth Slave - D8 Draken_M - Normal - Kel Voreth` | 25 | Group Fodder | 1 (Bruiser) | 691 |
| 32627 | Kel Voreth Slave | `[KV] Trash - Kel Voreth Slave - Draken Male - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 32628 | Kel Voreth Slave | `Kel Voreth Slave - D8 - Human_M - Normal - Kel Voreth` | 25 | Group Fodder | 1 (Bruiser) | 691 |
| 32629 | Kel Voreth Slave | `[KV] Trash - Kel Voreth Slave - Human Male - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 32714 | Kel Voreth Slave | `Kel Voreth Slave - D8 Human_F - Normal - Kel Voreth` | 25 | Group Fodder | 1 (Bruiser) | 691 |
| 32715 | Kel Voreth Slave | `[KV] Trash - Kel Voreth Slave - Human Female - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 32726 | Voreth Warhound | `[KV] Trash - Kel Voreth Warhound - Veteran` | 50 | Group Minion | 10 (MeleeDPS) | 691 |
| 32727 | Voreth Warhound | `[KV] Trash - Kel Voreth Warhound - Normal` | 25 | Group Minion | 10 (MeleeDPS) | 691 |
| 33837 | Bloodsucker Flea | `[KV] e444 - Grond - Bloodsucker Flea- Normal` | 25 | Group Fodder | 20 (Tank) | 691 |
| 35424 | Destructo Construct | `[KV] e446 - Drokk - Desctructo Construct - Normal` | 25 | Group Fodder | 1 (Bruiser) | 691 |
| 35538 | Bombshell Construct | `[KV] e446 - Drokk - Bombshell Construct - Normal` | 25 | Group Minion | 1 (Bruiser) | 691 |
| 37110 | Enslaved Protector | `[KV] Trash - Enslaved Protector - Normal` | 25 | Group Challenger | 21 (Tank) | 691 |
| 37111 | Enslaved Protector | `[KV] Trash - Enslaved Protector - Veteran` | 50 | Group Challenger | 21 (Tank) | 691 |
| 37113 | Enslaved Augmentor | `[KV] Trash - Enslaved Augmentor - Normal` | 25 | Group Grunt | 2 (Bruiser) | 691 |
| 37114 | Enslaved Augmentor | `[KV] Trash - Enslaved Augmentor - Veteran` | 50 | Group Grunt | 2 (Bruiser) | 691 |
| 37119 | Blood Pit Slave | `[KV] Trash - Blood Pit Slave - Normal` | 25 | Group Fodder | 1 (Bruiser) | 691 |
| 37120 | Blood Pit Slave | `[KV] Trash - Blood Pit Slave - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 37121 | Blood Pit Slave | `[KV] Trash - Blood Pit Slave - Normal` | 25 | Group Fodder | 1 (Bruiser) | 691 |
| 37122 | Blood Pit Slave | `[KV] Trash - Blood Pit Slave - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 37123 | Blood Pit Slave | `[KV] Trash - Blood Pit Slave - Normal` | 25 | Group Fodder | 1 (Bruiser) | 691 |
| 37124 | Blood Pit Slave | `[KV] Trash - Blood Pit Slave - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 37125 | Blood Pit Slave | `[KV] Trash - Blood Pit Slave - Normal` | 25 | Group Fodder | 1 (Bruiser) | 691 |
| 37126 | Blood Pit Slave | `[KV] Trash - Blood Pit Slave - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 37127 | Blood Pit Slave | `[KV] Trash - Blood Pit Slave - Normal` | 25 | Group Fodder | 1 (Bruiser) | 691 |
| 37128 | Blood Pit Slave | `[KV] Trash - Blood Pit Slave - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 37200 | Bloodspawn Flea | `[KV] e444 - Grond - Bloodspawn Flea - Normal` | 25 | Group Fodder | 10 (MeleeDPS) | 691 |
| 37791 | Enslaved Probe | `[KV] Trash - Enslaved Probe - Normal` | 25 | Group Fodder | 13 (RangedDPS) | 691 |
| 37792 | Enslaved Probe | `[KV] Trash - Enslaved Probe - Veteran` | 50 | Group Fodder | 13 (RangedDPS) | 691 |
| 50991 | Blood Pit Necromancer | `[KV] Trash - Blood Pit Necromancer - Normal` | 25 | Group Grunt | 14 (RangedDPS) | 691 |
| 50992 | Blood Pit Necromancer | `[KV] Trash - Blood Pit Necromancer - Veteran` | 50 | Group Grunt | 14 (RangedDPS) | 691 |
| 50998 | Blood Pit Skeleton | `[KV] Trash - Blood Pit Skeleton - Veteran` | 20-50 | Group Fodder | 1 (Bruiser) | 691 |
| 51068 | Blood Pit Gladiator | `[KV] Trash - Blood Pit Gladiator - Normal` | 25 | Group Grunt | 10 (MeleeDPS) | 691 |
| 51069 | Blood Pit Gladiator | `[KV] Trash - Blood Pit Gladiator - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 691 |
| 51432 | Voreth Necromancer | `[KV] Trash -  Kel Voreth Necromancer- Normal` | 25 | Group Grunt | 14 (RangedDPS) | 691 |
| 51433 | Voreth Necromancer | `[KV] Trash -  Kel Voreth Necromancer- Veteran` | 50 | Group Grunt | 14 (RangedDPS) | 691 |
| 51453 | Voreth Gladiator | `[KV] Trash - Kel Voreth Gladiator - Normal` | 25 | Group Grunt | 10 (MeleeDPS) | 691 |
| 51454 | Voreth Gladiator | `[KV] Trash - Kel Voreth Gladiator - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 691 |
| 51478 | Kel Voreth Skeleton | `[KV] Trash - Necromancer Summon Skeleton - Veteran` | 25-50 | Group Fodder | 1 (Bruiser) | 691 |
| 56485 | Bloodsucker Flea | `[KV] e444 - Grond - Bloodsucker Flea - Veteran` | 50 | Group Grunt | 20 (Tank) | 691 |
| 56496 | Destructo Construct | `[KV] e446 - Drokk - Desctructo Construct - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 56497 | Bombshell Construct | `[KV] e446 - Drokk - Bombshell Construct - Veteran` | 50 | Group Fodder | 1 (Bruiser) | 691 |
| 56575 | Bloodspawn Flea | `[KV] e444 - Grond - Bloodspawn Flea - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 691 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 32777 | e444 - Blood Pit Gate - Door - Kel Voreth | `e444 - Blood Pit Gate - Door - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 32778 | e444 - Grond's Gate - Door - Kel Voreth | `e444 - Grond's Gate - Door - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 32779 | e444 - To Act 2 Gate - Door - Kel Voreth | `e444 - To Act 2 Gate - Door - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 33090 | Eldan Phase Blaster | `e459 - Eldan Phase Blaster - Normal Hazard - Act 2 - Kel Voreth` | 25 | Group Challenger | 25 (Townie) | 219 |
| 33135 | Darkwitch Gurka's Spoils of War | `e454 - Darkwitch Quartermaster's Spoils of War - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 33155 | Eldan Schematic Data Storage | `[KV] e456 - Eldan Schematic Data Storage` | 1 |  | 29 (Townie) | 219 |
| 33302 | Kel Voreth Forge | `e461 - Kel Voreth Forge - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 33304 | Health Station | `e457 - Health Station (Dominion) - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 33305 | Improvement Construction Platform | `e457 - Improvement Construction Platform - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 33306 | Holo-Crypt | `e457 - Holo-Crypt - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 33334 | Kel Voreth War Supplies | `e451 - Kel Voreth War Supplies - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 33528 | Enter the Ruins of Kel Voreth | `e161 -Enter the Ruins of Kel Voreth - Kel Voreth` | 1 | Fodder | 29 (Townie) | 219 |
| 33667 | Kel Voreth Cockroach | `e459 - Kel Voreth Cockroach - Hazard - Kel Voreth` | 20 | Group Fodder | 29 (Townie) | 219 |
| 33763 | Eldan Energy Platform | `e459 - Eldan Energy Platform - Kel Voreth` | 1 |  | 30 (Guard) | 219 |
| 33764 | Kel Voreth Monitoring Station | `e459 - Kel Voreth Monitoring Station - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 33768 | Eldan Phase Monitor | `e459 - Eldan Phase Monitor - Normal Hazard - Act 2 - Kel Voreth` | 20 |  | 29 (Townie) | 219 |
| 33844 | [DEP] Bone Cage | `[Kel Voreth] Grond - Bone Cage - Environmental Hazard - Normal` | 20 |  | 27 (Townie) | 219 |
| 33852 | [DEP] Bone Cage | `[Kel Voreth] Grond - Bone Cage - Normal - Cage` | 20 | Fodder | 27 (Townie) | 840 |
| 33853 | [DEP] Bone Cage | `[Kel Voreth] Grond - Bone Cage - Veteran - Cage` | 50 | Fodder | 27 (Townie) | 840 |
| 34155 | Drokk Door | `[KV] e446 - Drokk - Door` | 1 |  | 29 (Townie) | 219 |
| 34320 | Gate Guard | `e444 - Gate Guard - The Blood Pit - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 35418 | Enslavement Unit | `[KV] e446 - Drokk - Tether Unit - Normal` | 25 | Fodder | 29 (Townie) | 691 |
| 35419 | Enslavement Unit | `[KV] e446 - Drokk - Tether Unit - Veteran` | 50 | Fodder | 29 (Townie) | 691 |
| 35535 | Enslavement Unit | `[KV] e446 - Drokk - Enslave Invis Unit - Normal` | 25 | Group Grunt | 29 (Townie) | 691 |
| 35536 | Enslavement Unit | `[KV] e446 - Drokk - Enslave Invis Unit - Veteran` | 50 | Group Grunt | 29 (Townie) | 691 |
| 39809 | Avra Darkos | `Avra Darkos - Kel Voreth - Comm Call NPC` | 20 |  | 25 (Townie) | 171 |
| 39831 | Toric Antevian | `Toric Antevian - Kel Voreth - Comm Call NPC` | 20 |  | 25 (Townie) | 170 |
| 39945 | Blood Pit Announcer | `[KV] e444 - Grond the Corpsemaker - Blood Pit Announcer` | 20 |  | 1 (Bruiser) | 691 |
| 40771 | Leave the Ruins of Kel Voreth | `e161 - Leave the Ruins of Kel Voreth - Portal` | 1 | Fodder | 29 (Townie) | 219 |
| 40780 | Flaming Chains | `e444 - Flaming Chains - Blood Pit - Kel Voreth` | 1 |  | 29 (Townie) | 219 |
| 41248 | Sharna's Diary | `JRNL - Kel Voreth - 1 - Sharna's Diary` | 1 |  | 29 (Townie) | 219 |
| 41249 | Preferred Subjects | `JRNL - Kel Voreth - 1 - Preferred Subjects` | 1 |  | 29 (Townie) | 219 |
| 41250 | Explorer's Log | `JRNL - Kel Voreth - 1 - Explorer's Log` | 1 |  | 29 (Townie) | 219 |
| 41251 | Forging the Slavemaster | `JRNL - Kel Voreth - 1 - Forging the Slavemaster` | 1 |  | 29 (Townie) | 219 |
| 41252 | The Power of Exanite | `JRNL - Kel Voreth - 1 - Power of Exanite` | 1 |  | 29 (Townie) | 219 |
| 46165 | Blood Pit Announcer | `[KV] e444 - Grond the Corpsemaker - Blood Pit Spectator (Male)` | 20 |  | 1 (Bruiser) | 693 |
| 46166 | Blood Pit Announcer | `[KV] e444 - Grond the Corpsemaker - Blood Pit Spectator (Female)` | 20 |  | 1 (Bruiser) | 693 |
| 47082 | Toric Antevian | `Kel Voreth - Flavor - Dominion Toric Antevian Hologram` | 17-23 | Group Prime | 25 (Townie) | 170 |
| 47083 | Avra Darkos | `Kel Voreth - Flavor - Exile Avra Darkos Hologram` | 20 | Superior | 25 (Townie) | 171 |
| 47272 | Blood Pit Spectator | `[KV] e444 - Kel Voreth Spectator - Female - 1 - Kel Voreth` | 20 |  | 14 (RangedDPS) | 691 |
| 47273 | Blood Pit Spectator | `[KV] e444 - Kel Voreth Spectator - Male - 1 - Kel Voreth` | 20 |  | 20 (Tank) | 691 |
| 51058 | Eldan Console | `[KV] e446 - Drokk - Eldan Console` | 1 |  | 29 (Townie) | 219 |
| 51133 | Blood Pit Spectator | `[KV] e444 - Kel Voreth Spectator - Female - 2 - Kel Voreth` | 25 |  | 14 (RangedDPS) | 691 |
| 51134 | Blood Pit Spectator | `[KV] e444 - Kel Voreth Spectator - Male - 2 - Kel Voreth` | 20 |  | 20 (Tank) | 691 |
| 51135 | Blood Pit Spectator | `[KV] e444 - Kel Voreth Spectator - Male - 3 - Kel Voreth` | 20 |  | 20 (Tank) | 691 |
| 51334 | Blood Pit Slave Corpse | `[KV] e444 - Blood Pit Slave Corpse - Kel Voreth` | 20 |  | 1 (Bruiser) | 691 |
| 51370 | Exanite Shard | `[KV] e449 - Forgemaster Trogun - Exanite Shard - Kel Voreth` | 20-50 |  | 17 (Vehicle) | 691 |
| 51485 | Invisible Fireball Target | `[KV] e449 - Kel Voreth - Forgemaster Trogun - Invisible Fireball Target` | 50 |  | 1 (Bruiser) | 1230 |
| 54221 | Post-Drokk Force Field | `[KV] e446 - Drokk - Post Drokk Forcefield` | 1 |  | 29 (Townie) | 219 |
| 54294 | Bone Cage | `[KV] e444 - Grond - Bone Cage` | 50 | Fodder | 20 (Tank) | 856 |
| 56572 | Suppression Field | `[KV] e446 - Drokk - Suppression Field Invis Unit` | 1 |  | 29 (Townie) | 682 |
| 58270 | DATACUBE: Ruthless Games | `DCUBE - Kel Voreth - 1 - DATACUBE: Ruthless Games` | 20 |  | 29 (Townie) | 219 |
| 58271 | DATACUBE: Concealed Knowledge | `DCUBE - Kel Voreth - 2 - DATACUBE: Concealed Knowledge` | 20 |  | 29 (Townie) | 219 |
| 58272 | DATACUBE: Dangerous Advancement | `DCUBE - Kel Voreth - 3 - DATACUBE: Dangerous Advancement` | 20 |  | 29 (Townie) | 219 |
| 75736 | Soulfrost Canister | `[CBC] e5319 - Soulfrost Canister` | 50 |  | 29 (Townie) | 219 |

## Rewards and medals

- Launch medals: bronze = clear plus all optional objectives; silver = the same
  within 40 minutes (needed for raid attunement); gold = silver plus all
  challenges and no deaths (reference, [DU], [KVW]). Points era: bosses 500,
  optionals 375-500, challenges 400, timer bonus 2500 (40 minutes), Kill Enemies
  2000 (derived, PublicEventObjective).
- Achievements: veteran challenges Bone-Dancing With Grond (2256), The Sky is
  Falling (2257), Trogun Man! (2258); boss kills 2243/2245/2247; titles "The
  Battleforged" (normal completionist), "The Forgebreaker" (veteran), "The
  Ruinsmasher" (rallied veteran gold) (reference, [ACH],
  https://wildstaronline-archive.fandom.com/wiki/Bone-Dancing_With_Grond).
  Achievement category 172 (derived).
- Loot tables are not in the client.

## Implementation status (2026-10-12)

Built to **Level 2** (`docs/research/2026-10-12-kel-voreth.md`; data and
generator: `ruins-of-kel-voreth.json`, `tools/research/kel_voreth.py`; the
choices: `docs/design/designed-values.md`, "Ruins of Kel Voreth").

| Part | Built as |
|---|---|
| Entry and exit | portal 33528 (Auroria) and `!instance enter 1336 [veteran]`; exit portal 40771 beside Trogun; no lockout (reference) |
| Event 161 | `public_event_dungeons.json`: sequence 445 -> 444 -> 446 -> 449, optional objectives credited by kills and activations, medals by points (thresholds 4250 / 6750 / 8350, guess: bronze bosses + optionals, silver + the 40-minute timer bonus, gold + the challenges) |
| Grond | encounter script (normal 2 phases, veteran 1; veteran 4 interrupt armor, Bellow, four fleas, soft enrage 7 min = guess); Bone Cages by the map script (clamp 40784 on players and fleas, spent 25 s, challenge 975) |
| Gurka | hazard circles under each player x5, Afflicted Soil lines, Blinding Dark (veteran below 30%); interrupt armor 2 / 4 |
| Drokk | interrupt armor 2 and his own Moment of Opportunity 39290; Homing Barrage circles; 80% / 83% Bombshell interlude; Enslave with units; Suppression Wave; the 40% / 63% / 25% chases with Destructo Constructs and Reorient; veteran Lockdown |
| Trogun | invulnerable opening (17.6 s), Volcanic Strike (63106 veteran), Inferno, Forgemaster's Call with six spheres (challenge 977), forge phase at 60% (50% veteran), Exanite Shards, Molten Breath; Moment of Opportunity 51596 |
| Trash | 17 kits (`trash[]`), interrupt armor from the guides, optional-objective creatures added to reach the counts |
| Challenges | 845 death, 847 exo-lab blast, 975 cage, 976 Homing Barrage, 977 sphere on Trogun; timer bonus 3202 |

Not built (labelled in the data, filed as enhancement issues): Bloodburst
splitting of veteran fleas, Drokk's veteran room-wide shockwave, Gurka's launch
bug, the Osun elimination challenge (846), the Comm Call holograms, the Blood
Pit entry gate, and any position that is not an anchor of the tables (rings in
the objective areas are guesses).

## Open questions

1. Normal vs veteran thresholds (Grond's Mutilate, Trogun's forge phase at 60 or
   50%, Drokk's 5 vs 8 phases).
2. Positions of the Bone Cages, the satellite dishes and platforms, the forges
   (6), war supplies (10), data storage (6) and all trash.
3. Gurka's Afflicted Ground spell id (mapped to Afflicted Soil 44303 / 63506, whose 17 circles match four lines: guess).
4. Which anchors in the Drokk and Trogun grids are construct spawns, missile
   targets or sphere lanes.
5. Where the second Blood Pit zone (2429, WL25150) leads.

## Appendix: other derived abilities


#### Trash

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Motivation | 40629 |   |  | ->s40635, ->s40630 | `Trash - Blinded Slaver - Motivation - Base N` | derived |
| Motivational Gutsplosion | 40630 | TD2578 (circle r8) | cast 2.5s | dmg magic 4N/7V | `Trash - Blinded Slaver - Motivation - Damage Proxy n` | derived |
| Motivation | 40635 |   | cast 2.5s | dmg magic 1.5, DmgDealtPhys=1.2, heal, Vulnerability 3s, scale, DmgDealtTech=1.2, DmgDealtMagic=1.2 | `Trash - Blinded Slaver - Motivation - Buff Proxy N` | derived |
| Release the Hounds | 40689 |   | cast 2s | ->s52349 | `Trash - Beastmaster - Release the Hounds - Base n` | derived |
| Maul | 40690 | TD2615 (rect 6w x 10l) | cast 2.567s, chan 3.667s | dmg phys 1.5N/2.5N/3N/4N/1V/1.5V/2V/2.5V, Knockdown 2.5s | `Trash - Warhound  - Maul - Proxy n` | derived |
| Maul | 40691 |   |  | forced move, ->s40690 | `Trash - Warhound - Maul - Base n` | derived |
| Hammer of Wrath | 40692 |   | cast 3s | dmg phys 4N/7V, Subdue 10s, npc delay 2000ms | `Trash - Battlesworn Osun - Hammer of Wrath - Base N` | derived |
| Seismic Trample | 40693 |   | cast 3s, chan 10s | InterruptArmor=-1V | `Trash - Battlesworn Osun - Seismic Trample - Base n` | derived |
| Seismic Stomp | 40694 | TD2616 (rect 5w x 27.5l) | cast 1.5s | dmg phys 4N/6V, Knockdown 3s, forced move | `Trash - Battlesworn Osun - Seismic Stomp - Base n` | derived |
| Seismic Trample | 40695 | TD2616+1 (rect 5w x 27.5l; circle r4) | cast 0.8s | dmg phys 3N/5V, Knockback, forced move, npc delay 200ms | `Trash - Battlesworn Osun - Seismic Trample - Proxy n` | derived |
| Impending Doom | 40702 |   | chan 8s | ->s40703 | `Trash - Darkwitch Osun F - Impending Doom - Base n` | derived |
| Impending Doom | 40703 | TD2624+3 (circle r2 x4) | cast 2.5s, chan 7.4s | dmg magic 2N/3.5V | `Trash - Darkwitch Osun F - Impending Doom - GTAE Proxy` | derived |
| Impending Doom | 40704 |   | chan 7.4s | Stun 8s | `Trash - Darkwitch Osun F - Impending Doom - Stun Proxy` | derived |
| Dread | 40708 |   | cast 1.5s | dmg magic DoT 0.6N/1.2V | `Trash - Darkwitch Osun F - Dread - Base n` | derived |
| Lockdown | 40712 |   |  | dmg tech 2N/3.5V | `Trash - Enslaved Protector - Lockdown` | derived |
| Resupply | 40713 | TD2633+1 (circle r5 x2) | cast 2s | dmg tech 4N/6.5V, ->s40729, npc delay 500ms | `Trash - Enslaved Protector - Resupply - Base n` | derived |
| Self-Destruct | 40718 | TD2636 (circle r6) | cast 4s | dmg tech 10N/35V, despawn, forced move | `Trash - Enslaved Probe - Self Destruct` | derived |
| Time Bomb | 40720 | TD2650 (circle r6) |  | MoveSpeed=3 | `Trash - Probe Construct - Time Bomb` | derived |
| Exterminate | 40727 |   |  | ->s40728 | `Trash - Enslaved Protector - Exterminate - Base n` | derived |
| Exterminate | 40728 | TD2638 (circle r4) | cast 5.75s | dmg tech 2N/7V, npc delay 1000ms | `Trash - Enslaved Protector - Exterminate - Proxy n` | derived |
| Resupply | 40729 |   |  | summon c37791, summon c37792 | `Trash - Enslaved Protector - Resupply - Proxy n` | derived |
| ? | 40735 | TD2640+4 (circle r11; circle r17; circle r23; circle r29; circle r35) | cast 9s, chan 9s | dmg magic 1 | `Trash - Forgemaster Trogun - Exanite Blast` | derived |
| Rejuvenate | 40740 |   | chan 7s | heal | `Trash - Augmentor - Rejuvenate` | derived |
| Break the Chains | 44220 | TD3891 (circle r5) | cast 1.5s | dmg phys 2N/9.5V, ->s44221, ->s44222 | `Trash - Slave - Break the Chains - Base` | derived |
| Break the Chains | 44221 |   |  | DmgDealtPhys=1, DmgDealtTech=1, DmgDealtMagic=1 | `Trash - Slave - Break the Chains - Damage Buff` | derived |
| Break the Chains | 44222 |   |  | Snare 4s | `Trash - Slave - Break the Chains - Snare` | derived |
| Afflicted Soil | 44303 | TD4689+16 (circle r4 x17) | cast 1.5s, chan 2.5s | Snare | `Trash - Osun F - Afflicted Soil - Base n` | derived |
| Conflagrate | 45606 | TD4449+4 (circle r4; circle r1 x4) | cast 1.5s | dmg magic 2N/4V, ->s45612, Knockdown 2s | `Trash - Blinded Slaver - Osun F - Conflagrate - Base` | derived |
| Conflagrate | 45612 | TD4450+4 (circle r4; circle r1 x4) | chan 10s | ->s45623 | `Trash - Blinded Slaver - Osun F - Conflagrate - Field Proxy` | derived |
| Burning | 45623 |   |  | dmg magic DoT 0.75N/1.5V | `Trash - Blinded Slaver - Conflagrate - Burning Proxy` | derived |
| Thump | 49911 |   |  | dmg phys 0.8N/1.75V | `Trash - Osun 2H Hammer - Auto-Attack #1 - R2L` | derived |
| Crush | 49912 |   |  | dmg phys 0.8N/1.75V | `Trash - Osun 2H Hammer - Auto-Attack #2 - U2D` | derived |
| Mighty Swing | 49913 | TD5840+3 (cone 13l 150deg; cone 13l 50deg x3) | cast 2s | dmg phys 4N/6/12V, forced move, npc delay 2000ms, Knockdown 2s | `Trash - Osun_M 2HL - Crushing Swing - Base n` | derived |
| Hammer Down | 49915 | TD5830 (circle r3.3) | cast 3s | dmg phys 10N/20V, Knockdown 3s, forced move, npc delay 2500ms | `Trash - Mechano Slaver - 2H Hammer - Telegraph 1 - Hammer Down - Base n` | derived |
| Stomp | 49943 | TD5839 (rect 3w x 8l) |  | dmg phys 1N/2V, Knockdown 3s | `Trash - Mechano Slaver - Hammer Down SRE - Base` | derived |
| Raise Dead | 50253 |   | cast 3s, cd 15s | ->s50254 | `Trash - Blood Pit Necromancer - Summon Skeletons Base - Blood Pit` | derived |
| Raise Dead | 50254 | TD7161 (circle r2.5) | cast 3s | dmg magic 2, summon c50998 | `Trash - Necromancer - Summon Skeletons Proxy` | derived |
| Rupture | 50281 |   | cast 7.5s | ->s50282, ->s50283, ->s50293, npc delay 2500ms | `Trash - Darkwitch - Rupture (Base)` | derived |
| Rupture | 50282 | TD5916+1 (cone 14l 43deg; cone 20l 45deg) |  | dmg phys 2N/3.5V, Knockback | `Trash - Darkwitch - Rupture (Left)` | derived |
| Rupture | 50283 | TD5917+2 (cone 17l 43deg; cone 26l 45deg; cone 35l 47deg) |  | dmg phys 2N/3.5V, Knockback | `Trash - Darkwitch - Rupture (Right)` | derived |
| Rupture | 50285 |   |  | DmgDealtPhys=0.1, DmgDealtTech=0.1, DmgDealtMagic=0.1 | `Trash - Darkwitch - Rupture (Buff)` | derived |
| Rupture (Rotate Left) | 50293 |   |  | forced move | `Trash - Darkwitch - Rupture (Rotate Left)` | derived |
| Rupture (Rotate Right) | 50296 |   |  | forced move | `Trash - Darkwitch - Rupture (Rotate Right)` | derived |
| Wail of the Darkwitch | 50304 | TD7216+4 (circle r5; circle r10; circle r15; circle r20; circle r25) | cast 7s | dmg magic 4N/6.5V, forced move, npc delay 1500ms | `Trash - Necromancer - Wail - AE Subdue` | derived |
| Gladiator Rampage | 50318 | TD5953 (circle r5) | cast 1.7s | dmg phys 3.5N/5.5V, forced move, Knockdown 2s, npc delay 600ms | `Trash - Blood Pit Gladiator - Gladiator Rampage - Base n` | derived |
| Pulverize | 51335 | TD6962+3 (circle r3; ring 5.5-8; ring 10.5-13; ring 15.5-18) |  | dmg phys 2N/5V, forced move, despawn | `Trash - Beastmaster - Smash (AOE)` | derived |
| Battle Bellow | 51337 |   | cast 2s |  | `Trash - Blood Pit Gladiator - Battle Bellow - Taunt` | derived |
| Pulverize | 51338 | TD6962+4 (circle r3; ring 5.5-8; ring 10.5-13; ring 15.5-18; ring 20.5-23) | cast 3s | dmg phys 2.25N/8V, npc delay 2000ms, Knockback | `Trash - Beastmaster - Pulverize (Base)` | derived |
| Punch | 51345 |   |  | dmg phys 1N/1.75V | `Trash - Blood Pit Slaves - Unarmed - Auto Attack #2` | derived |
| Punch | 51346 |   |  | dmg phys 1N/1.75V | `Trash - Blood Pit Slaves - Unarmed - Auto Attack #1` | derived |
| Empowered Hammer | 51957 |   | cast 2s, chan 5s | proc | `Trash - Osun - Empowered Hammer - Buff - e461` | derived |
| Empowered Hammer | 51958 |   | chan 3.5s | dmg phys 0.25N/0.5V, ->s51959 | `Trash - Osun - Empowered Hammer - Damage Proxy - e461` | derived |
| Empowered Hammer | 51959 |   | chan 3.5s | Snare 2s | `Trash - Osun - Empowered Hammer - Snare Proxy - e461` | derived |
| Arcane Bolt | 51965 |   | cast 0.75s | dmg magic 0.6N/1.54V | `Trash - Osun_F 2HL - Caster - Ranged Auto-Attack - Arcane Bolt` | derived |
| Firebolt | 51967 |   | cast 0.75s | dmg magic 1N/2V | `Trash - Osun_F 2HL - Caster - Ranged Auto-Attack - Fire Bolt` | derived |
| Magma Plume | 51968 | TD54+14 (square 3w x 3.5l x4; rect 3w x 15.5l; square 1.5w x 3.5l x8; rect 2w x 15.5l x2) | cast 2s | dmg magic 2N/7V, ->s45623, npc delay 1000ms, forced move | `Trash - Osun_F 2HL - Fire Telegraph -  Magma Plume` | derived |
| Raise Dead | 51975 | TD7162+2 (circle r2.5 x3) | cast 3s, cd 15s | dmg magic 4N/7V, summon c51478 | `Trash - Necromancer - Summon Skeletons Base` | derived |
| Release the Hounds | 52349 |   |  |  | `Trash - Beastmaster - Release the Hounds - Facility` | derived |
| Feed the Beast | 60561 |   |  | ->s60602, forced move | `Trash - Beastmaster - Meat Toss - Base` | derived |
| Feed the Beast | 60602 | TD8940 (circle r4) | cast 0.433s |  | `Trash - Beastmaster - Meat Toss - Missile Proxy` | derived |
| Delicious Meat Snacks | 60625 |   | cast 3s | despawn, DmgDealtPhys=1.15, heal, npc delay 500ms, DmgDealtTech=1.15, DmgDealtMagic=1.15 | `Trash - Warhound - Eat Meat` | derived |
| Swing | 71002 |   |  | dmg phys 0.8N/1.64V | `Trash - Enslaved Protector - Auto-Attack #2 - R2L` | derived |
| Swipe | 71003 |   |  | dmg phys 0.8N/1.64V | `Trash - Enslaved Protector - Auto-Attack #1 - L2R` | derived |
| Barrage | 71004 |   |  | dmg phys 2.5V, dmg tech 1N | `Trash - Enslaved Probe - Ranged - Attack #1 - R2L` | derived |
| Barrage | 71005 |   |  | dmg phys 2.5V, dmg tech 1N | `Trash - Enslaved Probe - Ranged - Attack #1 - R2L` | derived |
| Slice | 71006 |   |  | dmg phys 1N/2.5V | `Trash - Enslaved Augmentor - Auto-Attack #1 - L2R` | derived |
| Gouge | 71007 |   |  | dmg phys 1N/2.5V | `Trash - Enslaved Augmentor - Auto-Attack #2 - R2L` | derived |
| Bite | 71008 |   |  | dmg phys 1N/2.5V | `Trash - Osun Warhound - Auto-Attack #1 - L2R` | derived |
| Chomp | 71009 |   |  | dmg phys 1N/2.5V | `Trash - Osun Warhound - Auto-Attack #2 - D2U` | derived |

#### Environment and events

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Elemental Charge | 35384 |   | chan 15s | ->s35387 | `[CBC] e562 - e456 - Elemental Charge - Stat Buff` | derived |
| Elemental Empowerment | 35387 |   | chan 1.1s | MoveSpeed=1.05, AssaultRating=1.04, SupportRating=1.04 | `e562 - e456 - Elemental Empowerment - Stat Buff` | derived |
| Deep Freeze Grenade | 36464 |   | cast 2.5s |  | `e461 Forges - Deep Freeze Grenade` | derived |
| Phase Blast | 36864 | TD1395 (circle r4) | cast 20s, chan 20s | dmg tech 0.25N/2V/0.25N/2V | `e459 - Phase Blast Base - Hazard - Kel Voreth` | derived |
| Burn the Supplies | 38990 |   | cast 2.5s |  | `e451 - Burn the Supplies - Kel Voreth` | derived |
| [DEPRECATE] Phase Blast | 39468 | TD2211 (circle r4) |  | dmg magic 0.5 | `e459 - Phase Blast Proxy - Hazard - Kel Voreth` | derived |
| Flames | 40749 |   |  | dmg phys DoT 0 | `e161 - Flames - Kel Voreth` | derived |
| Begin Assault on Kel Voreth | 42454 |   | cd 0.1s |  | `TBegin Assault on Kel Voreth - Yes/No - CSI` | derived |

## Appendix: anchors

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 18557 | (61.2, -854.3, 84.6) | 225 | 1 | 1662 | PublicEvent161: 'Forging an Armageddon' |
| 25145 | (195.4, -899.4, 225.7) | 0 | 1 | 1662 | objective 444: 'Defeat Grond the Corpsemaker'; objective 445: 'You must fight your way through the Blood Pit before you can'; objective 1695 |
| 25150 | (122.0, -899.2, 302.9) | -48 | 1 | 2429 |  |
| 25324 | (596.4, -882.8, 976.5) | 0 | 1 | 4789 | objective 446: 'Defeat Slavemaster Drokk'; objective 847: 'Defeat Slavemaster Drokk without anyone being hit by the exo' |
| 25325 | (-24.8, -736.5, 990.3) | -56 | 1 | 4790 | objective 449: 'Defeat Forgemaster Trogun '; objective 846: 'Kill as many Voreth Osun as you can before time expires' |
| 25403 | (718.5, -858.7, 719.6) | 0 | 39 | 1660 | objective 453: 'Find and defeat Darkwitch Gurka' |
| 25460 | (337.0, -775.1, 712.2) | -8 | 160 | 1661 | objective 454: 'Find the Darkwitch Gurka's spoils of war' |
| 25603 | (192.5, -799.5, 776.2) | 0 | 160 | 1661 | objective 447: 'Kill powerful Battlesworn and Darkwitch Osun'; objective 451: 'Burn Kel Voreth War Supplies '; objective 461: 'Destroy the f |
| 25604 | (401.9, -814.0, 609.1) | 112 | 1 | 1661 |  |
| 25607 | (612.3, -862.5, 684.5) | 0 | 160 | 1660 | objective 448: 'Kill Osun Mechano Slavers and the Eldan constructs they cont'; objective 450: 'Put the Kel Voreth Slaves out of their misery |
| 25940 | (189.0, -815.0, 695.0) | 133 | 1 | 1661 |  |
| 27821 | (596.1, -882.8, 982.9) | 0 | 1 | 4789 |  |
| 27869 | (599.0, -882.3, 1006.4) | 0 | 1 | 1660 |  |
| 27892 | (592.4, -882.8, 984.7) | 0 | 1 | 4789 |  |
| 27893 | (600.1, -882.8, 984.5) | 0 | 1 | 4789 |  |
| 27902 | (614.9, -882.8, 917.2) | 0 | 1 | 4789 |  |
| 27903 | (627.6, -882.8, 927.1) | 0 | 1 | 4789 |  |
| 27904 | (597.6, -882.8, 911.0) | 0 | 1 | 4789 |  |
| 27905 | (567.0, -882.8, 922.3) | 0 | 1 | 4789 |  |
| 27906 | (582.7, -882.8, 913.1) | 0 | 1 | 4789 |  |
| 27911 | (621.0, -881.7, 969.3) | 0 | 1 | 4789 |  |
| 27912 | (595.9, -882.8, 972.3) | 0 | 1 | 4789 |  |
| 27913 | (573.2, -882.0, 973.7) | 0 | 1 | 4789 |  |
| 27914 | (651.0, -882.8, 954.7) | 0 | 1 | 4789 |  |
| 27915 | (628.8, -882.8, 943.9) | 0 | 1 | 4789 |  |
| 27916 | (601.6, -882.8, 943.4) | 0 | 1 | 4789 |  |
| 27917 | (578.4, -882.8, 946.0) | 0 | 1 | 4789 |  |
| 27918 | (553.3, -880.6, 951.1) | 0 | 1 | 4789 |  |
| 27919 | (657.4, -882.8, 930.2) | 0 | 1 | 4789 |  |
| 27920 | (637.0, -882.8, 918.3) | 0 | 1 | 4789 |  |
| 27945 | (595.0, -882.2, 955.5) | 0 | 1 | 4789 |  |
| 27954 | (612.2, -882.8, 917.7) | 0 | 1 | 4789 |  |
| 27955 | (586.3, -882.8, 917.3) | 0 | 1 | 4789 |  |
| 27956 | (564.0, -882.8, 922.0) | 0 | 1 | 4789 |  |
| 27957 | (538.4, -882.3, 932.1) | 0 | 1 | 4789 |  |
| 27958 | (648.3, -882.5, 901.3) | 0 | 1 | 4789 |  |
| 27959 | (620.2, -882.8, 891.3) | 0 | 1 | 4789 |  |
| 27960 | (571.5, -882.2, 891.6) | 0 | 1 | 4789 |  |
| 27961 | (544.3, -876.9, 906.5) | 0 | 1 | 4789 |  |
| 27962 | (595.8, -882.8, 893.4) | 0 | 1 | 4789 |  |
| 28078 | (475.0, -833.0, 383.5) | -89 | 1 | 1660 |  |
| 40297 | (116.5, -873.8, 64.9) | 182 | 1 | 1662 |  |
| 40370 | (582.6, -882.8, 971.6) | 210 | 1 | 4789 |  |
| 40680 | (335.7, -834.4, 361.1) | 0 | 1 | 1662 |  |
| 40751 | (253.4, -896.8, 279.8) | 219 | 1 | 1662 |  |
| 40804 | (-14.7, -740.3, 989.8) | 226 | 1 | 4790 |  |
| 40806 | (4.8, -741.5, 990.6) | 0 | 1 | 4790 |  |
| 40807 | (-13.2, -741.5, 972.2) | 0 | 1 | 4790 |  |
| 40808 | (49.0, -741.5, 973.6) | 0 | 1 | 4790 |  |
| 40809 | (-1.5, -741.5, 921.5) | 0 | 1 | 4790 |  |
| 40823 | (32.3, -741.5, 1004.1) | 0 | 1 | 4790 |  |
| 40824 | (28.0, -741.5, 981.7) | 0 | 1 | 4790 |  |
| 40825 | (-6.5, -741.5, 946.4) | 0 | 1 | 4790 |  |
| 40826 | (-28.5, -741.5, 943.2) | 0 | 1 | 4790 |  |
| 40908 | (-28.5, -737.8, 977.3) | -9 | 1 | 4790 |  |
| 40909 | (-0.3, -737.8, 1006.0) | -84 | 1 | 4790 |  |
| 40910 | (17.2, -741.5, 956.6) | 0 | 1 | 4790 |  |
| 40911 | (33.3, -741.5, 940.2) | 0 | 1 | 4790 |  |
| 40912 | (-19.8, -743.8, 892.3) | 0 | 1 | 4790 |  |
| 40913 | (86.3, -743.3, 994.2) | 0 | 1 | 4790 |  |
| 40925 | (-38.6, -737.1, 1001.6) | -42 | 1 | 4790 |  |
| 40928 | (8.1, -739.7, 1021.4) | -45 | 1 | 4790 |  |
| 40929 | (4.8, -741.5, 1024.2) | 0 | 1 | 4790 |  |
| 40930 | (57.6, -738.8, 1007.8) | 16 | 1 | 4790 |  |
| 40931 | (59.8, -741.5, 980.4) | 31 | 1 | 4790 |  |
| 40932 | (-46.7, -740.7, 967.4) | -44 | 1 | 4790 |  |
| 40933 | (-51.8, -741.5, 970.3) | -40 | 1 | 4790 |  |
| 40934 | (-36.8, -738.9, 916.3) | -100 | 1 | 4790 |  |
| 40935 | (-4.5, -741.5, 912.5) | 189 | 1 | 4790 |  |
| 40936 | (-25.3, -736.2, 1001.1) | -41 | 1 | 4790 |  |
| 41131 | (-17.9, -736.9, 998.9) | 104 | 1 | 4790 |  |
| 45073 | (112.0, -873.8, 58.2) | 0 | 5 | 1662 | Quest29446.WorldLocation2IdReceiver'[Dungeon] Into the Flames' |
| 46283 | (807.4, -860.8, 426.0) | 0 | 1 | 1660 | QuestObjective18148.worldLocationsIdIndicator00'' |
| 48144 | (128.1, -880.9, 152.2) | 46 | 1 | 1662 |  |
| 48145 | (615.9, -881.0, 977.0) | -3 | 1 | 4789 |  |
| 48146 | (-33.6, -732.9, 1009.7) | 137 | 1 | 4790 |  |
| 50122 | (483.7, -872.7, 930.4) | -17 | 1 | 1660 |  |
| 50123 | (112.4, -757.3, 872.2) | 136 | 1 | 4790 |  |
| 51102 | (-10.8, -737.1, 1006.9) | -14 | 1 | 4790 |  |

