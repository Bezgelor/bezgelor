# Stormtalon's Lair

Research doc, 2026-10-10. Labels: **derived** (client tables, with table and row),
**reference** (public record, with URL), **guess** (with reasoning). See
`README.md` for the method. Machine-readable data:
`apps/bezgelor_data/priv/data/instances/stormtalons-lair.json`.

This is the planned first dungeon, so it gets the most depth.

## Sources

| Key | Source | Quality |
|---|---|---|
| [SL] | https://wildstaronline-archive.fandom.com/wiki/Stormtalon%27s_Lair | Full walkthrough with veteran notes, written at launch in 2014. Readable through the MediaWiki API (`api.php?action=parse&page=...&prop=wikitext`) |
| [BW] [AE] [ST] | https://wildstaronline-archive.fandom.com/wiki/Blade_Wind_the_Invoker, .../wiki/Aethros, .../wiki/Stormtalon | Boss pages on the same wiki |
| [LORE] | https://wildstaronline-archive.fandom.com/wiki/Stormtalon%27s_Lair_(cave) | Official description text |
| [DU] | https://web.archive.org/web/2015/http://dulfy.net/2014/07/07/wildstar-veteran-stormtalons-lair-dungeon-guide/ | Veteran guide: HP, interrupt armor, cast times, thresholds. The best source for numbers |
| [JH] | https://web.archive.org/web/2016/http://www.jabbithole.com/public-events/the-birth-of-a-corrupted-god-145 (also `/npcs/blade-wind-the-invoker-19`, `aethros-19`, `stormtalon-19`, `overseer-drift-catcher-19`, `arcanist-breeze-binder-19`) | Data-mined from the client by an addon: NPC HP, ability lists, objectives |
| [RL] | https://wildstar.fandom.com/wiki/Patch_09/29/2015 | WildStar: Reloaded patch notes, a large rework of this dungeon |
| [GS] | https://www.gameskinny.com/tips/wildstar-dungeon-guide-stormtalons-lair/ | Beta-era guide; some errors |
| [WF] | https://wildstar.fandom.com/wiki/Blade-Wind_the_Invoker (and `/Aethros`, `/Stormtalon`, `/Overseer_Drift-Catcher`, `/Skyborn_Gust`) | Stub pages, but useful for HP, quotes and patch notes |

Videos: Dulfy veteran full run https://www.youtube.com/watch?v=_Qf5B4yn1c4;
normal guide (TinyBlueGames) https://www.youtube.com/watch?v=_Y0MWGDS8QU;
normal level-20 run https://www.youtube.com/watch?v=nnN2YfnwG-8; Dulfy veteran
bosses: Blade-Wind https://www.youtube.com/watch?v=48OmhGFbjV8, Aethros
https://www.youtube.com/watch?v=LpTkOQOFnsM, Stormtalon
https://www.youtube.com/watch?v=9QEyA41N-tQ; Drift-Catcher
https://www.youtube.com/watch?v=6TOQnPM1_rA; Prime 13 gold
https://www.youtube.com/watch?v=sce6ZV82HG8. These are the best way to place
trash and check positions before an implementation is accepted.

**Tuning baseline.** The client tables are from the last live build (2017-18:
Prime queues, Coldblood Citadel). Guides from 2014 describe launch tuning;
WildStar: Reloaded (2015, [RL]) changed interrupt armor, pack placement and
timers. Where they disagree, the client wins, then [RL], then the 2014 guides.

## Overview

**Client identity (derived):**

- World.tbl row 382: asset `Map\EthnDunon`, name "Stormtalon's Lair", type 11, flags 320, primeLevelMax 15, veteranTierScalingType 1, rewardRotationContentId 12.
- Chunk bounds [1010, 1014, 1033, 1038] (32-unit cells, origin cell 1024), so the playable box is roughly x -448..288, z -320..448 (derived, World.tbl; the cell size and origin are a guess that matches every anchor below).
- `ClientData_listing.txt` has 13 `.area` files under `Map/EthnDunon/`; the ones with real geometry (>20 KB) are: 3f3f (364 KB), 3f40 (309 KB), 403f (741 KB), 4040 (514 KB), 4041 (59 KB). Each area is a 512-unit square; the hex name is the area grid index (0x40 is the origin).
- Zones (WorldZone.tbl): 271 "Stormtalon's Lair".
- MatchingGameMap 10: "Stormtalon's Lair", game type 7 "Dungeons - Level 20+" (team 5, level 20-50), recommended item level 20, achievement category 166.
- MatchingGameMap 15: "Prime: Stormtalon's Lair", game type 87 "PRIME 0 Scaled Dungeons - Level 50+" (team 5, level 50-50), recommended item level 70, achievement category 166.
- MatchingGameMap 123: "Prime: Stormtalon's Lair", game type 81 "PRIME Dungeons - Level 50+" (team 5, level 50-50), recommended item level 80, achievement category 166.
- InstancePortal 13: "Enter Stormtalon's Lair", level 17-20, expected completion 35 min, portal type 0; portal creature(s) c23700.
- InstancePortal 14: "Leave Stormtalon's Lair", level 0-0, expected completion 0 min, portal type 2; portal creature(s) c23701.
- InstancePortal 41: "Leave Stormtalon's Lair", level 0-0, expected completion 0 min, portal type 3; portal creature(s) c40770.

- Level: normal creatures are level 20 (derived, Creature2 17160/17163/17166);
  the portal allows 17-20 (derived, InstancePortal 13) and the queue needs 20
  (derived, MatchingGameType 7). Veteran creatures are level 50, tier 5 (derived,
  Creature2 33405/32703/33406). **Prime has no creatures of its own**: the Prime
  queues (MatchingGameMap 15 and 123) reuse the veteran rows and scale them with
  `World.primeLevelMax` 15 (derived, World 382). Prime went live on 2017-03-08 and
  its cap was raised from 12 to 15 on 2017-11-01 (reference,
  https://wildstar.fandom.com/wiki/Patch_03/08/2017,
  https://wildstar.fandom.com/wiki/Patch_11/01/2017).
- Open-world entrance: creature 23700 at (5597.3, -997.7, -1787.3) in Galeras
  (world 51, area 937), rotation -0.58 rad (derived: NF world DB retail capture,
  `nf-worlddb/repo/Alizar/Galeras.sql` line 26870). It is in southern Galeras
  past Thundercall Village (reference, [SL]).
- Instance start: WorldLocation2 17697 (15.8, 8.9, -5.3), shared with 1275
  (guess: two coincident, otherwise unreferenced rows at the south end of the
  map, the same pattern as NF's two-team `map_entrance` rows; progression runs
  north from there).
- Exit: creature 40770 "Leave Stormtalon's Lair" (derived, InstancePortal 41,
  type 3), shown after Stormtalon (guess: placed at WorldLocation2 50168, the
  unassigned anchor past the arena).
- Expected time: 35 minutes (derived, InstancePortal 13); the medal timer bonus
  is 40 minutes (derived, PublicEventObjective 3201).
- Quests: 9733/9734 "[Dungeon] Stop the Ritual" (Exile/Dominion, level 20) and
  9843/9844 "Dungeon: Prime Stormtalon's Lair" (derived, Quest2).

**Yaw convention (guess).** The four anchors around Blade-Wind (28625-28628)
all face him if yaw 180 means facing +z; the start anchor (yaw 161) then faces
into the dungeon. The JSON keeps the raw yaw from the quaternion.

## Layout and progression

The dungeon is linear: "The boss order is linear" (reference, [SL]). Areas,
south to north, with anchors (positions are derived from WorldLocation2; the
reading of what each anchor is for is a guess unless an objective references it):

1. **Entrance and intro** (z -7 to 70, y 9 to 17). Start at WL17697. A short
   cinematic, then a rush of Thundercall Acolytes (reference, [SL]): objective 539
   "Survive the rush of Thundercall Pell Zealots!", 12 kills, anchored at WL20524
   (-1.9, 10.2, 63.7) (derived). The intro High Priest (Creature2 24315, tagged
   e539) teleports out with Spell4 72198 "[STL] Intro Vignette - Teleport"
   (derived); the anchor cluster WL38051-38056 around (0, 9-17, 22-70) is the
   likely stage (guess).
2. **The Conduit, Blade-Wind's chamber** ("the second major chamber... immediately
   after rounding the first bend", reference [SL]; "the Conduit", reference [LORE]).
   Boss anchor WL12733 (-88.5, -11.5, 123.6) (derived, objective 312). Four
   anchors ring him at 16-20 m (WL28625-28628), the Channeler posts (guess). Data
   Altar at WL17904 (-95.9, -9.2, 157.3) (derived, objective 555). The front of
   the chamber must be cleared first (reference, [SL]). Door: Creature2 35180
   "e312 - Stone wall - Blade-Wind Door" (derived), opened by the kill. It has
   no model: it is bound (ActivePropId) to the layout's boss wall on the
   chamber's west side, prop 5485 at (-120.6, 5.8, 104.0), the way on (derived;
   the four Stone Walls take the layout's four
   PRP_Walls_Generic_BossIndicator_Hexagon_001 props, one per boss room).
3. **The ledge room** after Blade-Wind: a ledge reached by a bouncy pad, where
   Drift-Catcher patrols (reference, [SL]). Objective 559 "Reach hidden areas with
   the Launch Pads!" is anchored at WL20747 (-259.5, 0.3, 137.2) r80, Drift-Catcher
   at WL25667 (-337.2, -3.7, 90.1) and the Improvement Construction Platform
   (Holo-Crypt) at WL20740 (-298.8, 9.4, 232.9) (derived). Launch pads use
   Spell4 32414 "Fire Grappling Hook" and 35347 "Storm Leap" (derived).
   [DU] puts both minibosses "in the area right before Stormtalon"; the client
   anchors put Drift-Catcher 400 m west of Stormtalon, so [SL] is followed here.
4. **The prisoner cave** (y -32): objective 464, five Thundercall Cages inside
   WL17911 (-191.6, -32.2, 153.1) r80 (derived); eight unassigned anchors lie in
   that circle (WL12681-12683, 12957, 48768-48772), two pairs coincide (guess:
   cage plus prisoner). The first Skyborn Tempests are here (reference, [SL]).
5. **Aethros's arena** ("the fourth major chamber", reference [SL]): an oblong
   room with tornadoes along both side walls (reference, [AE]), x -127 to 19,
   z 177 to 256, y -38 to -49 (derived from the anchors). Boss anchor WL12734
   (-52.7, -48.7, 220.8) (derived, objective 313). Players are pulled back to
   WL28443 (-124.8, -38.9, 224.5) at the west entrance (derived, Spell4 45341
   Teleport), with four spare targets WL29164-29167 (derived, Spell4 83319-83322).
   A regular grid of about 60 unassigned anchors at 12 m spacing covers the floor
   (WL28343-29663) (guess: Air Shift destinations or tornado nodes). Doors:
   40735 "Stone Wall Entrance - Aethros Door" and 36078 "Stone Wall - Aethros Door"
   (derived), the latter opened by the kill (guess). The east edge (WL45700,
   19.1, -48.2, 211.5) faces the way on (guess).
6. **The incubator, Stormtalon's arena**, reached "via a large circular ramp...
   right after killing Aethros"; Breeze-Binder stands halfway up the ramp in front
   of a "computer-type device" (reference, [SL]). Arena volume WL12736 (54.3,
   -11.6, 257.2) r25 (derived, objectives 314 and 540: entering it starts the
   summoning). Stormtalon drops from an egg on the ceiling (reference, [ST]);
   WL12730, 8 m above the arena centre, is the likely perch (guess).
   Breeze-Binder's anchor is WL17903 (202.4, -29.9, 224.3) (derived, objective
   556), 150 m east of the arena, consistent with a long ramp (guess). The
   ramp's floor climbs north and back west to the layout's fourth boss wall,
   prop 5507 at (102.3, 0.5, 305.3), the way into the arena; its door 36079
   "e314 - Stone Wall - Stormtalon Door" stands open (derived; closed, nobody
   could reach the summoning volume; whether retail shut it during the fight is
   not known).

Holo-Crypts (respawn points): Reloaded auto-activates the one between Invoker
and Aethros when the Aethros fight starts and adds holo-crypts before the Invoker
and before Stormtalon (reference, [RL]). Objective 4867 "Enable the Invoker's
Holocrypt" and 558 sit on WL20740 (derived).

**Public event objectives (derived, PublicEvent / PublicEventObjective / TargetGroup):**

Public event 145 "The Birth of a Corrupted God" (type 1, zone 271):

| Obj | Type | Count | Target (TargetGroup -> creatures) | Anchor | Medal pts | Kind | Text |
|---|---|---|---|---|---|---|---|
| 312 | KillTargetGroup | 1 | TG2585: 17160, 33405 | WL12733 (-88.5, -11.5, 123.6) | 500 | main | Defeat Blade-Wind the Invoker: Defeat Blade-Wind the Invoker to stop him from channeling primal energy into the summoning device |
| 313 | KillTargetGroup | 1 | TG2586: 17166, 32703 | WL12734 (-52.7, -48.7, 220.8) | 500 | main | Eliminate Aethros: Eliminate Aethros to gain access to the summoning area |
| 314 | Script | 1 |  | WL12736 (54.3, -11.6, 257.2) r25 | 500 | main | Destroy Stormtalon: Destroy Stormtalon before he is unleashed upon Nexus |
| 464 | ActivateTargetGroupChecklist | 5 | TG1661: 17191 | WL17911 (-191.6, -32.2, 153.1) r80 | 375 | optional | Free the Thundercall Sacrificial Prisoners: Rescue the Thundercall Sacrificial Prisoners trapped in cages |
| 539 | KillTargetGroup | 12 | TG2977 | WL20524 (-1.9, 10.2, 63.7) | 0 | main | Survive the Thundercall Pell Zealots!: Survive the rush of Thundercall Pell Zealots! |
| 540 | ParticipantsInTriggerVolume | 0 | TG1831: 18524 | WL12736 (54.3, -11.6, 257.2) r25 | 0 | main | Stop the Thundercall High Priest: Battle your way through Stormtalon's Lair to put a stop to the Thundercall High Priest's summoning ritual |
| 554 | ActivateTargetGroupChecklist | 15 | TG2548: 24307 |  | 375 | optional | Gather Tainted Stem samples: Gather Tainted Stem samples from Tainted Flower Stems |
| 555 | ActivateTargetGroupChecklist | 1 | TG2978: 24314 | WL17904 (-95.9, -9.2, 157.3) | 0 | optional | Obtain data from the Thundercall Data Altar: Obtain the data stored in the Thundercall Data Altar |
| 556 | KillTargetGroup | 1 | TG3030: 24474, 34711 | WL17903 (202.4, -29.9, 224.3) | 500 | optional | Defeat Arcanist Breeze-Binder for the encryption key: Defeat Arcanist Breeze-Binder to acquire the encryption key to unlock the data stored on the Thundercall Integrated Network |
| 557 | KillTargetGroup | 19 | TG11121: 24474, 33361, 17160, 36796, 36862, 37140, 37141, 33362 ... |  | 375 | optional | Eliminate Thundercall Pell |
| 558 | Script | 1 |  | WL20740 (-298.8, 9.4, 232.9) | 0 | optional | Build a Holo-Crypt on the Improvement Construction Platform: Activate the Improvement Construction Platform to install an additional Holo-Crypt |
| 559 | ActivateTargetGroupChecklist | 2 | TG3679: 31587 | WL20747 (-259.5, 0.3, 137.2) r80 | 0 | optional | Reach hidden areas with the Launch Pads!: Activate the Launch Pads to reach hidden areas! |
| 561 | Script | 6 | TG3474 |  | 375 | optional | Disable the Thundercall Pell with Grenades: Use your Grenades to disable the Thundercall Pell |
| 562 | ActivateTargetGroupChecklist | 8 | TG4419: 27262 |  | 375 | optional | Hijack power from the Thundercall Storm Totems: Use the Thundercall Storm Totems to steal their power |
| 828 | KillTargetGroup | 1 | TG3921: 33361, 33362 | WL25667 (-337.2, -3.7, 90.1) | 500 | optional | Kill Overseer Drift-Catcher: Find and kill Overseer Drift-Catcher |
| 842 | Script | 0 |  |  | 0 | challenge | Deathless in the Dungeon: Finish the entire Dungeon without anyone dying |
| 843 | KillTargetGroup | 27 | TG11121: 24474, 33361, 17160, 36796, 36862, 37140, 37141, 33362 ... |  | 400 | challenge, 900s limit | Kill as many Thundercall Pell as you can before time expires |
| 844 | Script | 0 |  | WL12734 (-52.7, -48.7, 220.8) | 400 | challenge | Tornado Chasing: Defeat Aethros without anyone being caught by a tornado |
| 1692 | TalkTo | - | TG6522 |  | 0 | optional |  |
| 2380 | Script | 0 | TG2585: 17160, 33405 |  | 400 | challenge | Stormchaser: Stormchaser - Defeat Blade-Wind the Invoker after causing every one of his Lightning Strikes to strike a Thundercall Channeler |
| 2381 | Script | 0 |  |  | 400 | challenge | Swift Sweeper: Swift Sweeper - Defeat Aethros without letting any Gusts of Aethros survive for more than 15 seconds |
| 2382 | Script | 0 |  |  | 400 | challenge | Lightning Reflexes: Lightning Reflexes - Defeat Stormtalon without anyone in your party getting hit by Lightning Strike |
| 2487 | Script | 0 |  |  | 0 | challenge, 15s limit | Swift Sweeper: Swift Sweeper - Defeat the Gusts of Aethros within 15 seconds |
| 3201 | ScriptWithoutMax | 0 |  |  | 2500 | main | Timer Bonus: Complete Stormtalon's Lair within 40 minutes for bonus points towards a medal. |
| 4867 | Script | 1 |  | WL20740 (-298.8, 9.4, 232.9) | 0 | optional | Enable the Invoker's Holocrypt |
| 5177 | Script | 1 |  |  | 0 | challenge | Guide the rookie through the dungeon: Guide the rookie through the dungeon for extra rewards! |
| 5343 | Script | 18 | TG14476: 75736 |  | 2000 | optional | Kill Enemies: Kill Enemies within Stormtalon's Lair |

Notes on the objectives:

- Type 0 objectives complete themselves when the target group dies; type 4
  completes on interaction with each member; type 5 (Script) must be completed by
  the instance script (derived meaning from NF `PublicEventObjectiveType`).
- Only one of Breeze-Binder (556) and Drift-Catcher (828) spawns per run, chosen at
  random and revealed after Blade-Wind; otherwise a regular mob stands in its place
  (reference, [SL]). The Data Altar (555) needs Breeze-Binder's encryption key
  (derived, objective 556 text).
- Optional objectives are random and revealed progressively, and cannot be
  completed after the final boss (reference, [SL]).
- Objective 1692 (TalkTo, TG6522 = Belle Walker 47063 / Axis Pheydra 47062
  holograms) is the faction contact (derived).
- Objective 5343 "Kill Enemies" points at TargetGroup 14476 (Soulfrost Canister,
  a Coldblood Citadel object); it looks like a late generic objective whose
  target group is reused (guess). The 2017 Prime patch added base-population kills
  as a bar objective (reference, https://wildstar.fandom.com/wiki/Patch_03/08/2017).

## Encounters

Ability tables are generated from Spell4 rows tagged with the boss's objective
id. Every row is **derived**; "Effects" gives damage coefficients as
normal/veteran pairs (Difficulty prerequisite), CC with durations, proxies
(`->s<id>`, the spells the base spell fires) and summons. Spells whose name is
the same as a later row are variants (proxies, veteran versions or per-target
copies); the base spell is the one to cast.

### Blade-Wind the Invoker (objective 312)

- Creatures: 17160 normal / 33405 veteran, Group Prime, faction 586 (derived).
  HP 117,600 normal (reference, [WF]; 117,590 per [JH]); 1M veteran (reference,
  [BW], [DU]).
- He never moves; leaving his range resets the fight (reference, [BW]).
- Interrupt armor 2 (reference, [BW]). No enrage timer documented.
- Adds: 4 Thundercall Channelers (17173 / 34702; 70,956 HP normal per [JH], 378k
  veteran per [DU]) and Static Wisps (36598 / 67379) (derived ids; reference
  counts).

**Phases** (reference, [BW] and [DU]; thresholds disagree):

1. 100% to the phase-2 trigger. The Channelers are invulnerable and channel into
   him (Sonic Barrier 26613 is an absorb on them, derived).
   - **Thunder Cross** (38786 normal, 63231 veteran): a huge X across the room
     (derived: cross telegraphs 10 m wide, 34 and 103 m long, plus 12 squares);
     heavy damage and a 2 s knockdown; interruptible, which gives a Moment of
     Opportunity (reference, [BW]). Cast 2 s normal, 1.5 s veteran (derived);
     [DU] plans 3 sets of 3 interrupts on veteran.
   - **Lightning Strike** (38751): a 5 m circle follows a player for about 2 s,
     then strikes after 1.5 s (reference, [WF]; derived: cast 2 s, channel 2.5 s,
     circle r5). It knocks down players and Channelers (reference, [BW]).
2. At **60%** ([BW]), **55%** ([DU]) or **50%** ([GS]): he disarms the group
   (Static Discharge 26633, Subdue 10 s, derived; Reloaded removed the Subdue on
   normal, reference [RL]) and becomes invulnerable (Sonic Barrier 36601, a 5.5 s
   cast applying a unit state, derived; uninterruptible since patch 2014-08-13,
   reference https://wildstar.fandom.com/wiki/Patch_08/13/2014).
   - Kill the Channelers one by one by leading Lightning Strikes onto them. On the
     NPC the strike (63331) removes their barrier and applies Vulnerability for
     8.5 s (derived: SpellForceRemove 26613, proxy 63171).
   - Rotation: 2 Lightning Strikes then 1 Thunder Cross, uninterruptible in this
     phase (reference, [BW]).
   - Each Channeler death spawns Static Wisps in fixed rings: 2 just outside the
     Channeler ring, then 5 in the outer ring, then 1 nearest the boss, then 1 just
     inside the Channeler ring; inner wisps are slower; a hit damages and stuns
     (reference, [BW], [DU]). Jolt (39915/39916: four 3.5 m circles at 35 m
     offsets, 3 s stun, then Grounded 39946) fits a wisp hit (guess).
   - Veteran: Channelers occasionally fire an uninterruptible knockdown circle
     (reference, [BW]): Shockwave 63233 "Channeler - PBAE", circle r12 (derived).
3. After the last Channeler: a second disarm and a threat reset (reference, [JH]
   comment). Lightning Strike continues; **Electrostatic Pulse** (39074) replaces
   Thunder Cross: a room-wide channel with 8 safe blind spots, interruptible for a
   MoO; veteran casts it 3 times in a row (reference, [BW], [DU]). Its telegraph
   is a 15 m circle, five 26 m and five 40 m cones of 40 degrees offset by 36
   degrees, and a 40-55 m ring (derived, TelegraphDamage 2026-2036, 2354), which
   leaves gaps between the cones.

**Timings (guess):** Lightning Strike about every 8 s, Thunder Cross about every
20 s in phase 1 (no guide gives cooldowns; the client spells have no cooldown, so
the AI schedules them).

**Challenge 2380 "Stormchaser":** every Lightning Strike must hit a Channeler
(derived, objective text). Spell4 63336 "Lightning Strike - Challenge" (RavelSignal)
is the counter (derived).

**Implementation (F3).** Creature script on 17160 (guess at the shape): on aggro,
schedule Lightning Strike and Thunder Cross; health trigger at the chosen
threshold casts 26633 then 36601 and makes the Channelers attackable; each
Channeler death spawns the next wisp ring; four deaths -> phase 3 (26633 again,
threat reset, Electrostatic Pulse). The Channelers are a second creature script
(channel visual, Sonic Barrier aura, veteran Shockwave). Leash: reset when no
player is within range.

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Sonic Barrier | 26613 |   |  | absorb | `e312 - Invoker - Static Barrier - Channeler` | derived |
| Static Discharge | 26633 |   |  | Subdue 10sV | `e312 - Invoker - Static Discharge` | derived |
| Sonic Barrier | 36601 |   | cast 5.5s |  | `e312 - Invoker - Sonic Barrier - Invoker` | derived |
| Lightning Strike | 38751 | TD1829 (circle r5) | cast 2s, chan 2.5s | ->s39935, ->s63331 | `e312 - Invoker - Lightning Strike - Base` | derived |
| Thunder Cross | 38786 | TD1854+14 (cross 10w x 34l; square 10w x 10l x12; cross 10w x 103l x2) | cast 2s | dmg magic 3N/4V, Knockdown 2s, forced move, npc delay 2000ms | `e312 - Invoker - Thunder Cross` | derived |
| Arcane Bolt | 38818 |   |  | dmg magic 1.1N/2.17V | `e312 - Invoker - Auto-Attack` | derived |
| Electrostatic Pulse | 39074 | TD2026+11 (circle r15; cone 26l 40deg x5; cone 40l 40deg x5; ring 40-55) | cast 2.5s, chan 2.5s | dmg magic 2.5N/3.75V, npc delay 700ms, Knockdown 2s, forced move | `e312 - Invoker - Electrostatic Pulse` | derived |
| Jolt | 39915 | TD2320+3 (circle r3.5 x4) | cast 1.5s | ->s39916 | `e312 - Invoker - Jolt - Base n` | derived |
| Jolt | 39916 | TD2321+3 (circle r3.5 x4) |  | dmg magic DoT 0.25/0.35, Stun 3s, ->s39946 | `e312 - Invoker - Jolt - Proxy` | derived |
| Lightning Strike | 39935 | TD2332 (circle r5) | cast 1.5s, chan 2.5s | dmg magic 2N/3V, Knockdown 1.5s | `e312 - Invoker - Lightning Strike - Proxy (Player)` | derived |
| Grounded | 39946 |   |  |  | `e312 - Invoker - Grounded - Base` | derived |
| Static Field | 40598 |   |  | ->s40599 | `e312 - Invoker - Static Field - Base` | derived |
| Shock | 40599 |   |  | dmg magic 0.2/0.4/0.6/0.8, DmgTakenPhys=1.02V, DmgTakenTech=1.02V, DmgTakenMagic=1.02V | `e312 - Invoker - Static Field - Proxy` | derived |
| Sonic Barrier | 45481 |   | cast 6s |  | `e312 - Invoker - Sonic Barrier - Fluff Intro` | derived |
| [STL] e312 - Invoker - Static Barrier - MOO | 63171 |   |  | Vulnerability 8.5s, proc | `e312 - Invoker - Static Barrier - MOO` | derived |
| [STL] e312 - Invoker - Static Barrier - Absorb Proxy | 63183 |   |  | ->s26613 | `e312 - Invoker - Static Barrier - Absorb Proxy` | derived |
| Thunder Cross | 63231 | TD1854+14 (cross 10w x 34l; square 10w x 10l x12; cross 10w x 103l x2) | cast 1.5s | dmg magic 3N/3.75V, Knockdown 2s, forced move, npc delay 2000ms | `e312 - Invoker - Thunder Cross - Veteran` | derived |
| Shockwave | 63233 | TD9431 (circle r12) | cast 1.5s | dmg magic 3.5 | `e312 - Invoker - Channeler - PBAE` | derived |
| Lightning Strike | 63331 | TD9467 (circle r5) | cast 1.5s, chan 2.5s | dmg magic 0.1, ->s63171 | `e312 - Invoker - Lightning Strike - Proxy (NPC)` | derived |
| Invoking | 63336 |   |  |  | `e312 - Invoker - Lightning Strike - Challenge` | derived |
| Thunder Cross | 63525 | TD1854+14 (cross 10w x 34l; square 10w x 10l x12; cross 10w x 103l x2) | cast 1.5s | dmg magic 3, Knockdown 2s, forced move, npc delay 2000ms | `e312 - Invoker - Thunder Cross (No Anim)` | derived |

### Aethros (objective 313)

- Creatures: 17166 normal / 32703 veteran; non-combat stand-ins 32937 / 34034;
  Invisible Pull Unit 46689 (derived).
- HP 137,300 normal (reference, [WF]; 137,250 per [JH]); 1M veteran (reference,
  [AE]). The hardest-hitting tank damage in the dungeon (reference, [AE]).
- Interrupt armor effectively infinite outside Tempest (reference, [AE]).

**Phases** (reference, [AE], [DU]):

1. **100-75%**: Swing/Swipe autos (70404/70405, derived); **Thunderbolt** (39730,
   three 4.25 m x 4.5 m lines at 0/120/240 degrees, 2 s knockdown, derived) on a
   random player, only after a Gust phase (10 s after it ends, then about every 32 s; retail
   combat logs, wildstarlogs.com); **Torrent** (36028 -> 36042: a 6.5 m circle under every player,
   coefficients 3 normal / 5 veteran, derived; about 20k on veteran, one dodge
   clears it, reference [DU]).
2. **Air Shift at 75% and 35%** (35% from retail combat logs on wildstarlogs.com:
   in four kills the Gusts arrive at 34-38%; the guides said 25%): he vanishes ("Aethros starts to dissipate!") and
   **3 Gusts of Aethros** (17316 / 34707) appear (reference, [AE]; 4 per [GS]).
   Gust HP 60,759 normal ([JH]), 160k veteran ([DU]). Veteran Gusts have infinite
   interrupt armor, cannot be taunted, and cast **Static Field**: a lingering
   snare/damage pool (63142, circle r5) at the targeted player for the rest of the
   fight; drop pools at the edges (reference, [AE], [DU]). Static Shock 63141 ->
   63251 -> 63260 summons the pool unit 56577 (derived).
3. **Tempest**: he reappears at the back of the room, ports everyone to the
   entrance (Pull to Location 45341 -> WorldLocation2 28443, derived) and channels
   **Tempest**, a wipe if it completes: 30 s normal (39682), 15 s veteran (63114)
   (derived; matches [AE]). Interrupt armor 2 normal, 3 veteran (4 interrupts), no
   regeneration in this phase (reference, [AE], [DU]). Meanwhile the side
   tornadoes (Aethros Twister 31592 / 34712, Twister 39649: a 4 m circle aura on a
   45 s channel, derived) sweep back and forth, and bolts walk out from him along
   set paths (reference, [AE]; Thunderbolt (Gauntlet) 39662 knocks back and
   despawns its caster, derived, so the bolts are probably moving units, guess).
   Progress text: "Aethros has reached X% power" (reference, [DU]). Interrupting
   gives a Moment of Opportunity (39683, Vulnerability 5 s, derived), then a Torrent.
4. The cycle runs twice; after the second Tempest the tornadoes keep sweeping
   until he dies, and he teleports around the room (reference, [AE], [DU]; Air
   Shift - Teleport Random 70570, derived).

Zephyr (39684: Disable 5 s plus forced move, derived) and Roaring Winds (34969:
a 5 m x 40 m strip with forced move, derived) are not named in any guide (guess:
being caught by a tornado, and wind lanes; challenge 844 "Defeat Aethros without
anyone being caught by a tornado", derived).

Reloaded: his Lightning Strike gets a distinct telegraph; on normal the
Tempest-phase bolt rate is lower, Gust damage down about 10% and his auto-attack
about 20% (reference, [RL]).

**Implementation (F3).** Creature script on 17166: thresholds 75% and 35% cast
Air Shift (26621), hide the boss and spawn 3 Gusts; when they die, cast 45341
(pull), move him to the back and start Tempest; Twisters patrol the side-wall
lanes (guess: the anchor grid rows at z 183 and z 246 are the lanes). Challenges
2381 and 2487 (Swift Sweeper: Gusts dead within 15 s, derived) and 844 are script
objectives.

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Air Shift | 26621 |   | cast 2s |  | `e313 - Aethros - Phase Transition` | derived |
| Roaring Winds | 34969 | TD358 (square 5w x 40l) |  | dmg magic 2, forced move | `e313 - Roaring Winds - Stormtalon` | derived |
| Torrent | 36028 |   | cast 2s, chan 1.5s | ->s36042 | `e313 - Aethros - Torrent - Special 4 - Base` | derived |
| Torrent | 36042 | TD967 (circle r6.5) | cast 2s, chan 1.5s | dmg magic 3N/5V | `e313 - Aethros - Torrent - Special 4 - Proxy` | derived |
| Twister | 39648 |   | chan 45s | dmg magic 1/2.5, forced move | `e313 - Aethros - Twister - Proxy` | derived |
| Twister | 39649 | TD2592 (circle r4) | chan 45s | ->s39648 | `e313 - Aethros - Twister - Base` | derived |
| Thunderbolt | 39662 | TD15152+2 (square 4.2w x 4.5l x3) | cast 0.5s, chan 1.5s | dmg magic 2.5N/3.5V, Knockback, despawn | `e313 - Aethros - Thunderbolt (Gauntlet)` | derived |
| Tempest | 39682 |   | cast 30s | dmg magic 2/2, Knockdown 2s | `e313 - Aethros - Tempest` | derived |
| Moment of Opportunity | 39683 |   |  | Vulnerability 5s, proc | `e313 - Aethros - MOO Tempest Interrupted ` | derived |
| Zephyr | 39684 |   |  | Disable 5s, forced move | `e313 - Aethros - Zephyr` | derived |
| Thunderbolt | 39730 | TD15152+2 (square 4.2w x 4.5l x3) | chan 1.5s | dmg magic 2.5N/3.5V, Knockdown 2s | `e313 - Aethros - Thunderbolt (Aethros)` | derived |
| Pull to Location | 45341 |   | chan 2.5s | teleport WL28443 | `e313 - Aethros - Pull to Location from Invis Unit` | derived |
| Static Shock | 63141 | TD9397 (circle r5) | cast 2.5s | ->s63251 | `e313 - Aethros - Gust of Aethros - Static Shock - Base` | derived |
| Static Field | 63142 | TD9398 (circle r5) | cast 1s | dmg magic DoT 2.5, Snare | `e313 - Aethros - Gust of Aethros - Static Field` | derived |
| Static Shock | 63251 | TD9441 (circle r5) | cast 0.5s | ->s63260 | `e313 - Aethros - Gust of Aethros - Static Shock - Missile Proxy` | derived |
| Static Shock | 63260 | TD9446 (circle r5) |  | dmg magic 1.8, summon c56577 | `e313 - Aethros - Gust of Aethros - Static Shock - Damage Proxy` | derived |
| Swing | 70404 |   |  | dmg phys 1.2N/2.15V | `e313 - Aethros - Auto-Attack #1 - R2L` | derived |
| Swipe | 70405 |   |  | dmg phys 1.2N/2.15V | `e313 - Aethros - Auto-Attack #2 - L2R` | derived |
| Air Shift | 70570 |   | cast 2s |  | `e313 - Aethros - Air Shift - Teleport Random` | derived |

### Stormtalon (objective 314)

- Creatures: 17163 normal / 33406 veteran (derived); action set 211
  "Stormtalon's Lair - Stormtalon FX" (derived, Creature2ActionSet).
- HP 170,500 per [WF] or 225,000 per [JH] (the sources disagree); 1.1M veteran
  (reference, [ST], [DU]).
- Interrupt armor infinite except during Static Wave. Spell4 40016 "Sets Interrupt
  Armor to 3 for 16 seconds" applies InterruptArmorThreshold 3.0 normal / 5.0
  veteran (derived). Guides give 2 IA (3 interrupts) normal and 4 IA (5
  interrupts) veteran (reference, [ST], [GS], [DU]); the client value is the
  number of interrupts needed (guess).
- Soft enrage: Static Charge stacks are permanent on veteran (reference, [ST]).

**Phases:**

1. **Intro**: entering the arena (objective 540, WorldLocation2 12736 r25,
   derived) starts the summoning; he drops from an egg on the ceiling (reference,
   [ST]).
2. **Main kit, 100-50%:**
   - Swipe and Chomp (39579/39580: 23 m cones of 45 and 30 degrees with a 3 s
     snare, derived); a frontal arc with a snare (reference, [ST]). Veteran adds
     **Electric Charge** (70501 -> 70504: +10% damage taken, derived), probably the
     tank debuff that "needs to be dispelled" in [GS] (guess).
   - **Lightning Strike** (39596: 3 m circle, 1.5 s, 2 s knockdown, derived) on
     random players (reference, [ST]); veteran strikes land ahead of the player's
     facing (reference, [DU]).
   - **Static Charge** (39613; 63127 veteran: 2 s cast, +5% damage per stack,
     derived; +5% after Reloaded, was 10%, reference [RL]): at 5 stacks he casts
     **Lightning Storm** (39825 -> 39826: 3 m pools for 10 s, derived), which
     removes the stacks (derived: SpellForceRemove 39613) (reference, [ST]).
3. **Static Wave every ~35 s** (retail combat logs on wildstarlogs.com, four
   kills: first at 13-15 s, then every 33-39 s for the whole fight; [DU]'s ~87% and
   ~61% on veteran are where the first two fell):
   he walks to the centre and casts **Thunder Call** (39633: knockback, then stun
   77340 2.5 s and knockdown 77339 1.5 s, derived); **Static Wave** (39681) is a
   10 s channel whose ring closes from 63-70 m to 0-70 m in 1 s steps (derived,
   TelegraphDamage 2285-2567) (reference: "a ring closes in from the room edge
   toward him", [ST]). Completing it wipes the group (40014: 70 m PBAE with
   knockback, derived). Interrupting stuns him for the rest of the channel as a
   Moment of Opportunity (reference, [DU]). Veteran adds a rotating wave (63124 ->
   63125, a 27 m, 12 degree cone, derived).
4. **Eye of the Storm, 50%** ([ST]; 55%, 30% and 5% on veteran per [DU]): after
   Thunder Call, one player becomes the safe zone and the rest of the room is
   lethal; Lightning Storm chases that player and he does not auto-attack
   (reference, [ST]). In the client this is **Lightning Rod** (39793: the target is
   snared 15 s; 39796 is a 15 s ring from 14 m to 100 m around the target, so
   anyone more than 14 m away takes damage; 39891 strikes the target every second
   from 6 to 13 s; veteran disorients the target, 63801) (derived spells; the
   mapping to the guide's name is a guess from shape and duration). "Static Wave
   is replaced by Eye of the Storm" ([DU]): in the Eye the timed call is the Eye's
   own **Thunder Call** (39800: damage and a 1.5 s knockdown, no wave, derived),
   each followed by a Lightning Rod 5 s later (retail combat logs: 4-7 s).

**Implementation (F3).** Creature script on 17163: on aggro start the Static
Charge cycle; a timer for Thunder Call (Static Wave outside the Eye, the Eye's call in
it) and a health trigger for the Eye of the Storm.
During Static Wave apply 40016 and break the channel when interrupt armor reaches
zero (requires F2 interrupt armor). Challenge 2382 "Lightning Reflexes" (nobody
hit by Lightning Strike) is a script objective.

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Swipe | 39579 | TD2245 (cone 23l 45deg) |  | dmg phys 1.1N/1.6V, Snare 3s, ->s70501 | `e314 - (N/V) Stormtalon - Auto-Attack #1` | derived |
| Chomp | 39580 | TD2303 (cone 23l 30deg) | cast 0.483s | dmg phys 1.1N/1.6V, Snare 3s, ->s70501 | `e314 - (N/V) Stormtalon - Auto-Attack #2` | derived |
| Lightning Strike | 39596 | TD2258 (circle r3) | cast 1.5s, chan 1.51s | dmg magic 3N/4V, Knockdown 2s | `e314 - (N/V) Stormtalon - Lightning Strikes` | derived |
| Static Charge | 39613 |   |  |  | `e314 - (N/V) Stormtalon - Static Charge` | derived |
| Thunder Call | 39633 |   | chan 2.5s | dmg magic 4, forced move, ->s39681, npc delay 3000ms, ->s77340, ->s77339 | `e314 - (N/V) Stormtalon - Static Wave - Base` | derived |
| Thunder Call | 39639 | TD2272 (circle r2.5) | cast 1s, chan 2.5s | dmg magic 2 | `e314 - (V) Stormtalon - Thunder Call - Lightning Proxy ` | derived |
| Thunder Call | 39640 |   | chan 2.5s | ->s39641, ->s39639 | `e314 - (N/V) Stormtalon - Thunder Call - Proxy Holder` | derived |
| Thunder Call | 39641 | TD2376 (circle r2.5) | cast 1.5s, chan 2.5s | dmg magic 4.4 | `e314 - (N) Stormtalon - Thunder Call - Lightning Proxy` | derived |
| Static Wave | 39681 | TD2285+9 (ring 63-70; ring 56-70; ring 49-70; ring 42-70; ring 35-70; ring 28-70; ring 21-70; ring 14-70; ring 7-70; ring 0-70) | cast 10s, chan 10s | dmg magic 1.5N/1.2V, screen fx | `e314 - (N/V) Stormtalon - Static Wave - Base` | derived |
| Lightning Rod | 39793 |   | chan 1.51s | ->s39796, ->s39891, Snare 15s, screen fx, ->s63110 | `e314 - (N/V) Stormtalon - Lightning Rod - Base` | derived |
| Lightning Rod | 39796 | TD2295 (ring 14-100) | cast 15s, chan 1.51s | dmg magic 1N/1.5V | `e314 - (N/V) Stormtalon - Lightning Rod - Proxy` | derived |
| Thunder Call | 39800 |   | chan 2.5s | dmg magic 4, Knockdown 1.5s | `e314 - (N/V) Stormtalon - Thunder Call - Base` | derived |
| Lightning Storm | 39825 |   | cast 2.25s, chan 2.5s | ->s39826, npc delay 3500ms | `e314 - (N/V) Stormtalon - Lightning Storm - Base` | derived |
| Lightning Storm | 39826 | TD2301+1 (circle r3 x2) | cast 1.5s, chan 10s | dmg magic 0.65N/0.85V | `e314 - (N/V) Stormtalon - Lighting Storm - Proxy` | derived |
| Thunder Call | 39891 |   | chan 2.5s | ->s39641 | `e314 - (N/V) Stormtalon - Thunder Call 2 - Proxy Holder` | derived |
| Static Wave | 40014 | TD2284 (circle r70) | cast 0.5s, chan 2.5s | dmg magic 4N/1.5V, Knockback, npc delay 3000ms | `e314 - (N/V) Stormtalon - Static Wave - PBAE Explosion Proxy` | derived |
| Interrupt Armor | 40016 |   |  | InterruptArmor=3N, InterruptArmor=5V | `e314 - (N/V) Stormtalon - Sets Interrupt Armor to 3 for 16 seconds` | derived |
| Lightning Strike | 40647 |   | chan 1.51s | ->s39596 | `e314 - (N/V) Stormtalon - Lightning Strike` | derived |
| Static Wave | 63124 |   | chan 20s | ->s63125, MoveSpeed=0.3 | `e314 - (V) Stormtalon - Static Wave Damage` | derived |
| Static Wave | 63125 | TD9391 (cone 27l 12deg) | chan 20s | dmg magic 1.5 | `e314 - (V) Stormtalon - Static Wave - Wave Proxy` | derived |
| Lightning Strike | 63157 |   | chan 1.51s | ->s39596 | `e314 - (V) Stormtalon - Lighting Strike Target Selector` | derived |
| Lightning Strike | 63267 |   | chan 1.51s | ->s39596, ->s63252, ->s63257, ->s63258, ->s63259 | `e314 - (V) Stormtalon - Static Charge Transition` | derived |
| Lightning Rod | 63801 |   | chan 1.51s | Disorient 15s | `e314 - (V) Stormtalon - Lightning Rod - Proxy Disorient` | derived |
| Electric Charge | 70501 |   |  | dmg magic 0.5, ->s70504 | `e314 - (V) Stormtalon - Electric Charge - Auto-Attack Proxy` | derived |
| Electric Charge | 70504 |   |  | DmgTakenPhys=0.1, DmgTakenTech=0.1, DmgTakenMagic=0.1 | `e314 - (V) Stormtalon - Electric Charge - Debuff` | derived |
| Lightning Rod | 75872 |   |  |  | `e314 - (N/V) Stormtalon - Lighting Rod - Target Selection` | derived |
| $(spell=39633) | 77339 |   |  | Knockdown 1.5s | `e314 - (N/V) Stormtalon - Static Wave - Knockdown [DNT]` | derived |
| $(spell=39633) | 77340 |   |  | Stun 2.5s | `e314 - (N/V) Stormtalon - Static Wave - Stun [DNT]` | derived |

### Minibosses (one per run, random)

**Overseer Drift-Catcher** (objective 828; 33361 / 33362): Group Superior,
128,375 HP ([JH]; 128,400 per [WF]). Patrols a large circle on the ledge with a
big aggro radius (reference, [SL]). Kit: **Gust Convergence** (stun plus 3 Skyborn
Gusts; 2 s cast, 3 s after Reloaded), Static Paroxysm, a blue Electro Pulse
explosion and **Electro Storm** (knockback then random rectangles; veteran has
a 100k Storm Shield absorb that must break before he can be interrupted)
(reference, [SL], [DU], [RL]). Interrupt armor 3 ([SL]) or 2 ([WF], [DU]); 1 on
normal after Reloaded ([RL]). Drift-Catcher's Treasure (33364, e829) is a
separate lootable objective (derived, Creature2; reference [JH]). Quote: "Feel
the power of the Storm!" ([WF]).

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Electro Storm | 39966 |   | chan 10s | ->s39969 | `Miniboss - Overseer Drift-Catcher - Electro Storm - Base n` | derived |
| Electro Pulse | 39967 |   |  | dmg magic 1.5N/2V, forced move | `Miniboss - Electro Pulse - Primer Proxy n` | derived |
| Electro Storm | 39969 | TD2362+5 (square 5w x 5l x5; square 5w x 25l) |  | dmg magic 1.75N/2.35V | `Miniboss - Overseer Drift-Catcher - Electro Storm - Damage Proxy n` | derived |
| Storm Shield | 63627 |   |  | absorb, InterruptArmor=-1 | `Miniboss - Overseer Drift-Catcher - Electro Storm Shield` | derived |
| Storm Shield Buffer Proxy | 72868 |   |  |  | `Miniboss - Overseer Drift-Catcher - Electro Storm Shield` | derived |
| Arcane Bolt | 74651 |   |  | dmg phys 1N/1.55V | `Miniboss - Overseer Drift-Catcher - 2HL Staff - Auto-Attack` | derived |

**Arcanist Breeze-Binder** (objective 556; 24474 / 34711): Group Superior,
128,375 HP ([JH]). Manifest Cyclone on 2 players (2 IA); Gust Convergence (2 IA);
Cyclone, Slash, Slice (reference, [SL], [JH]). Reloaded: normal interrupt armor 1,
Gust Convergence cooldown 20 s, Cyclone aura 15 s (reference, [RL]). Spell4
44555 "e556 - Despawn Nearby Units" (derived) suggests his death clears his adds.

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Gust Convergence | 39979 |   | cast 3s, chan 10s | dmg magic 2.5N, summon c36854, npc delay 500ms | `Miniboss - Gust Convergence - Base` | derived |
| Gust Convergence | 39980 |   | chan 10s | Stun 4.5s | `Miniboss - Gust Convergence - Proxy - Stun` | derived |
| Manifest Cyclone | 39984 | TD2373 (circle r7) | chan 2s | dmg magic DoT 0.5N/0.75V, Snare | `Miniboss - Manifest Cyclone - Aura` | derived |
| Cyclone | 39985 | TD2374 (circle r3) | chan 20s | dmg magic 1N/3.8V, forced move | `Miniboss - Manifest Cyclone - Cyclone Proxy` | derived |
| Cyclone | 39987 | TD2372 (circle r7) | chan 2s | Snare | `Miniboss - Manifest Cyclone - Slow Proxy` | derived |
| Manifest Cyclone | 63477 | TD11236 (circle r7) | cast 2s, chan 2s | ->s39984, npc delay 500ms | `Miniboss - Manifest Cyclone - Base` | derived |
| Manifest Cyclone | 63493 |   | cast 1.5s, chan 2s | ->s63500, npc delay 500ms | `Miniboss - Manifest Cyclone - Veteran - Base` | derived |
| Cyclone | 63496 |   |  | ->s39985, ->s63498 | `Miniboss - Manifest Cyclone - Cyclone - Proxy` | derived |
| Cyclone | 63498 | TD2374 (circle r3) | chan 25s | dmg magic 3.8, forced move | `Miniboss - Manifest Cyclone - Cyclone - Veteran - Proxy` | derived |
| Electro Storm | 63622 |   | chan 25s | ->s39969 | `Miniboss - Overseer Drift-Catcher - Electro Storm - Base n` | derived |
| Slice | 74649 |   |  | dmg phys 0.8N/1.4V | `Miniboss - Arcanist Breeze-Binder - 1H Sword - Auto-Attack #1` | derived |
| Slash | 74650 |   |  | dmg phys 0.8N/1.4V | `Miniboss - Arcanist Breeze-Binder - 1H Sword - Auto-Attack #2` | derived |
| Arcane Bolt | 80243 |   |  | dmg phys 1.75V/0.95N | `Miniboss - 2HL Staff - Auto-Attack` | derived |

## Trash

Composition is **derived** (Creature2 rank, archetype, faction 586); notes on
abilities and pairing are **reference** ([SL], [DU], [RL], [JH]); placements are
**guess** (JSON spawns with a `pack` field). All trash pulls are linked, only a few can be
skipped, and several patrol (reference, [SL]).

| Mob (normal / veteran) | Rank | Notes |
|---|---|---|
| Thundercall Acolyte 17153 / 34689, Disciple 17154 / 34690 | Fodder, faction 587 | The intro rush (objective 539). Acolyte 4,566 HP, Slice/Slash; Disciple 4,486 HP, Arcane Bolt ([JH]) |
| Thundercall Sentinel 36758 / 37140 + Shaman 34697 / 37145 | Group Grunt | Always paired. Sentinel **Shockwave** (39993): wide rectangular frontal that also covers the ground under him, interruptible. Shaman **Rejuvenate** (39951): about 6 s channel healing both, 1 IA; Reloaded removed his IA and made the first tick 2 s ([SL], [RL]). Sentinel 82,715 HP, Shaman 78,651 HP ([JH]) |
| Thundercall Storm-Watcher 36862 / 37144 + 2 Thunderbeak Fleshrippers 36861 / 37143 | Grunt / Minion | **Hack and Slash** (40007): about 10 m narrow frontal, chained hits, 1 IA. **Rampage** (40006): charge ending in a leap-smash, first hit knocks down, 1 IA. Veteran Fleshrippers have 1 IA ([SL]). Storm-Watcher 82,715 HP ([JH]) |
| Thundercall Storm-Weaver 36796 / 37141 | Group Challenger | Solo or patrol. **Static Paroxysm** (39955): instant group-wide stacking DoT, dispellable. **Conduction** (39988 -> 39989/39990): stuns a non-tank and strikes a 5 m circle on them every second; 1 IA normal, 2 veteran ([SL], [DU]). Reloaded: 1 IA, the DoT no longer stacks ([RL]). 82,202 HP ([JH]) |
| Skyborn Tempest 36859 / 37142 | Group Challenger | Solo or patrol. **Tornado Alley** (39982 -> 39983: rushes a player, knockback, leaves 4 m x 20 m static trails, up to 3) and **Manifest Cyclone** (large circle on a random player, 2 IA) ([SL]). Reloaded: 1 IA, trails last 10 s, 5% less HP ([RL]) |
| Skyborn Gust 36854 / 59876 | Group Minion | Summoned by Gust Convergence; Gathering Storm (63596) grows it over 60 s (derived). 19,700 HP ([WF] Skyborn_Gust) |
| Dust Devil 36858 / 57004 | Group Superior | "Dust Devil For Dungeon Spell Cyclone" (derived): the Cyclone unit, not trash |
| Thundercall Channeler 17173 / 34702 | Group Minion | Blade-Wind's adds |

**Placement (guess, before and after Reloaded):** a Storm-Watcher cluster stood
before the Invoker, a Storm-Weaver in a cage before Aethros, and a Tempest plus a
Pell and Vulcarrion cluster on the holo-crypt ledge; Reloaded replaced the
Storm-Watcher cluster with a patrolling Storm-Weaver, removed the caged
Storm-Weaver and the ledge Tempest, and thinned the corridor pulls (reference,
[RL]). The JSON places one pack per documented spot; walk the videos to place the
rest.

**Creatures (derived, Creature2.tbl; N = normal tier 1, V = veteran tier 5):**

*Bosses (Group Prime)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 17160 | Blade-Wind the Invoker | `[STL] e312 - Invoker - Boss - Normal` | 20 | Group Prime | 17 (Vehicle) | 586 |
| 17163 | Stormtalon | `[STL] e314 - (N) Stormtalon` | 20 | Group Prime | 17 (Vehicle) | 586 |
| 17166 | Aethros | `[STL] e313 - Aethros - Boss - Normal` | 20 | Group Prime | 17 (Vehicle) | 586 |
| 32703 | Aethros | `[STL] e313 - Aethros - Boss - Veteran` | 50 | Group Prime | 17 (Vehicle) | 586 |
| 33405 | Blade-Wind the Invoker | `[STL] e312 - Invoker - Boss - Veteran` | 50 | Group Prime | 17 (Vehicle) | 586 |
| 33406 | Stormtalon | `[STL] e314 - Stormtalon - Veteran` | 50 | Group Prime | 17 (Vehicle) | 586 |
| 34706 | Thundercall High Priest | `[STL] e540 - Thundercall High-Priest - Veteran` | 50 | Group Prime | 13 (RangedDPS) | 219 |

*Minibosses and elites (Group Superior)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 24474 | Arcanist Breeze-Binder | `[STL] Miniboss - e556 - Arcanist Breeze-Binder - Normal` | 20 | Group Superior | 17 (Vehicle) | 586 |
| 31592 | Aethros Twister | `[STL] e313 - Aethros Twister - Normal - Stormtalon` | 20 | Group Superior | 1 (Bruiser) | 586 |
| 33361 | Overseer Drift-Catcher | `[STL] Miniboss - e828 - Overseer Drift-Catcher - D11 2HStaff Pell - Normal - Stormtalon` | 20 | Group Superior | 17 (Vehicle) | 586 |
| 33362 | Overseer Drift-Catcher | `[STL] Miniboss - Overseer Drift-Catcher - Veteran` | 50 | Group Superior | 17 (Vehicle) | 586 |
| 34711 | Arcanist Breeze-Binder | `[STL] Miniboss - Arcanist Breeze-Binder - Veteran` | 50 | Group Superior | 17 (Vehicle) | 586 |
| 34712 | Aethros Twister | `[STL] e313 - Aethros Twister - Veteran` | 50 | Group Superior | 1 (Bruiser) | 682 |
| 36598 | Static Wisp | `[STL] e312 - Invoker - Static Wisp` | 20 | Group Superior | 14 (RangedDPS) | 586 |
| 36858 | Dust Devil (Normal){p:Dust Devils (Normal)} | `[STL] Trash - Dust Devil For Dungeon Spell Cyclone (Normal)` | 20 | Group Superior | 10 (MeleeDPS) | 586 |
| 57004 | Dust Devil | `[STL] Trash - Dust Devil For Cyclone (Veteran)` | 50 | Group Superior | 10 (MeleeDPS) | 586 |
| 67379 | Static Wisp | `[STL] e312 - Invoker - Static Wisp Veteran` | 50 | Group Superior | 14 (RangedDPS) | 586 |

*Trash and adds (group ranks)*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 17173 | Thundercall Channeler | `[STL] e312 - Thundercall Channeler - 2H Staff - Normal - Stormtalon` | 20 | Group Minion | 14 (RangedDPS) | 586 |
| 17196 | Thundercall High Priest | `e540 - Thundercall High-Priest - Flavor - Stormtalon` | 20 | Group Challenger | 13 (RangedDPS) | 219 |
| 17316 | Gust of Aethros | `[STL] e313 - Gust of Aethros - Normal - Stormtalon's Lair` | 20 | Group Minion | 10 (MeleeDPS) | 586 |
| 22896 | [deprTEMPLATE] Terror-Dactyl - Group Solo - Unique | `Stormtalon (Bird) Terror-Dactyl - Group Solo - Unique` | 1 | Group Grunt | 20 (Tank) | 220 |
| 24315 | Thundercall High Priest | `e539 - Thundercall High-Priest - Flavor - Stormtalon` | 20 | Group Challenger | 13 (RangedDPS) | 219 |
| 34697 | Thundercall Shaman | `[STL] Trash - Thundercall Shaman - D9 2H Staff - Normal - Stormtalon` | 20 | Group Grunt | 8 (DefensiveHealer) | 586 |
| 34702 | Thundercall Channeler | `[STL] Trash - Thundercall Channeler - Veteran` | 50 | Group Minion | 14 (RangedDPS) | 586 |
| 34707 | Gust of Aethros | `[STL] e313 - Gust of Aethros - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 586 |
| 36758 | Thundercall Sentinel | `[STL] Trash - Thundercall Sentinel - D9 1HS - Normal - Stormtalon` | 20 | Group Grunt | 20 (Tank) | 586 |
| 36796 | Thundercall Storm-Weaver | `[STL] Trash - Thundercall Stormweaver - D10 2H Staff Pell - Normal - Stormtalon` | 20 | Group Challenger | 14 (RangedDPS) | 586 |
| 36854 | Skyborn Gust | `[STL] Trash - Skyborn Gust - Normal` | 20 | Group Minion | 10 (MeleeDPS) | 586 |
| 36859 | Skyborn Tempest | `[STL] Trash - Skyborn Tempest - Normal` | 20 | Group Challenger | 1 (Bruiser) | 586 |
| 36861 | Thunderbeak Fleshripper | `Thunderbeak Flesh-Ripper - D8 Vulcarrion - Normal - Stormtalon` | 20 | Group Minion | 10 (MeleeDPS) | 586 |
| 36862 | Thundercall Storm-Watcher | `[STL] Trash - Thundercall Storm-Watcher - Normal` | 20 | Group Grunt | 20 (Tank) | 586 |
| 37140 | Thundercall Sentinel | `[STL] Trash - Thundercall Sentinel - Veteran` | 50 | Group Grunt | 20 (Tank) | 586 |
| 37141 | Thundercall Storm-Weaver | `[STL] Trash - Thundercall Stormweaver - Veteran` | 50 | Group Challenger | 14 (RangedDPS) | 586 |
| 37142 | Skyborn Tempest | `[STL] Trash - Skyborn Tempest - Veteran` | 50 | Group Challenger | 1 (Bruiser) | 586 |
| 37143 | Thunderbeak Fleshripper | `[STL] Trash - Thunderbeak Fleshripper - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 586 |
| 37144 | Thundercall Storm-Watcher | `[STL] Trash - Thundercall Storm-Watcher - Veteran` | 50 | Group Grunt | 20 (Tank) | 586 |
| 37145 | Thundercall Shaman | `[STL] Trash - Thundercall Shaman - Veteran` | 50 | Group Grunt | 8 (DefensiveHealer) | 586 |
| 47441 | Sacrificial Candidate | `e540 - Sacrificial Candidate - Flavor - Stormtalon` | 20 | Group Challenger | 13 (RangedDPS) | 219 |
| 56577 | Gust of Aethros | `[STL] e313 - Aethros - Gust of Aethros - GTAE Unit - Veteran` | 50 | Group Grunt | 10 (MeleeDPS) | 586 |
| 56951 | Tether Anchor | `[STL] e314 - (V) Stormtalon - Tether Unit` | 1-99 | Group Fodder | 19 (MeleeHeavy) | 988 |
| 59876 | Skyborn Gust | `[STL] Trash - Skyborn Gust - Veteran` | 50 | Group Minion | 10 (MeleeDPS) | 586 |

*Event objects, doors, NPCs and helpers*

| Creature2 | Name | Client description | Level | Rank | Archetype | Faction |
|---|---|---|---|---|---|---|
| 17046 | Thundercall Sacrificial Prisoner | `e464 - Thundercall Sacrificial Prisoner - Flavor - Stormtalon` | 20 | Challenger | 25 (Townie) | 219 |
| 17153 | Thundercall Acolyte | `[STL] Trash - Thundercall Acolyte - Normal` | 20 | Fodder | 10 (MeleeDPS) | 587 |
| 17154 | Thundercall Disciple | `Thundercall Disciple - D1 2H Staff - Normal - Stormtalon` | 20 | Fodder | 14 (RangedDPS) | 587 |
| 17191 | Thundercall Cage | `e464 - Thundercall Cage - Event - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 17209 | Stormtalon's Thunder-Incubator | `e540 - Stormtalon's Thunder-Incubator - Flavor - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 17318 | Lightning Storm Bottom | `e312 - Lightning Storm Bottom - Stormtalon` | 19 | Challenger | 29 (Townie) | 219 |
| 17319 | Lightning Storm Top | `e312 - Lightning Storm Top - Stormtalon` | 19 | Challenger | 29 (Townie) | 586 |
| 23700 | Stormtalon's Lair | `Stormtalon's Lair - In  - Galeras Tract 3` | 21 |  | 29 (Townie) | 219 |
| 23701 | Stormtalon's Lair | `Stormtalon's Lair - Out  - Galeras Tract 3` | 21 |  | 29 (Townie) | 219 |
| 24307 | Tainted Flower Stem | `e554 - Tainted Flower Stem - Event - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 24314 | Thundercall Data Altar | `e555 - Thundercall Data Altar - Event - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 27244 | Improvement Construction Platform | `e558 - Improvement Construction Platform - Event - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 27262 | Thundercall Storm Totem | `e562 - Thundercall Storm Totem - Event - Normal - Stormtalon` | 20 | Group Challenger | 29 (Townie) | 219 |
| 31587 | Launch Pad | `e559 - Launch Pad - Event - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 33364 | Drift-Catcher's Treasure | `e829 - Drift-Catcher's Treasure - Event - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 34689 | Thundercall Acolyte | `[STL] Trash - Thundercall Acolyte - Veteran` | 50 | Fodder | 10 (MeleeDPS) | 587 |
| 34690 | Thundercall Disciple | `[STL] Trash - Thundercall Disciple - Veteran` | 50 | Fodder | 14 (RangedDPS) | 587 |
| 35180 | Stone Wall | `e312 - Stone wall - Blade-Wind Door - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 36078 | Stone Wall | `e313 - Stone Wall - Aethros Door - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 36079 | Stone Wall | `e314 - Stone Wall - Stormtalon Door - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 36707 | Invis Unit | `e314 - Invis Unit for Facility - Boss - Stormtalon` | 1 | Group Grunt | 29 (Townie) | 586 |
| 37147 | The Sacred Plan | `JRNL - Stormtalon - 1 - HealthStationUse - JOURNAL: The Sacred Plan` | 1 |  | 29 (Townie) | 219 |
| 37179 | Spurned by the Godmaker | `JRNL - Stormtalon - 1 - SpurnedByGodmaker - JOURNAL: Spurned by the Godmaker` | 1 |  | 29 (Townie) | 219 |
| 37181 | Health Station User's Manual | `JRNL - Stormtalon - 1 - HealthStationUse - JOURNAL: Health Station User's Manual` | 1 |  | 29 (Townie) | 219 |
| 37184 | The Call of Thunder | `JRNL - Stormtalon - 1 - CallOfThunder - JOURNAL: The Call of Thunder` | 1 |  | 29 (Townie) | 219 |
| 37388 | Stormtalon - Lightning Storm Invis Unit | `Stormtalon - Lightning Storm Invis Unit` | 1-99 |  | 29 (Townie) | 682 |
| 37434 | Axis Pheydra | `Axis Pheydra - Stormtalon - e145 - Comm Call NPC` | 20 | Group Prime | 25 (Townie) | 219 |
| 37704 | DATACUBE: Power Conduit | `DCUBE - Stormtalon's Lair - 1 - The Conduit - DATACUBE: Power Conduit` | 1 |  | 29 (Townie) | 219 |
| 37705 | DATACUBE: Elemental Stabilization | `DCUBE - Stormtalon's Lair - 1 - Aethros - DATACUBE: Elemental Stabilization` | 1 |  | 29 (Townie) | 219 |
| 37706 | DATACUBE: Divine Incubation | `DCUBE - Stormtalon's Lair - 1 - Incubator - DATACUBE: Divine Incubation` | 1 |  | 29 (Townie) | 219 |
| 40735 | Stone Wall | `e313 - Stone Wall Entrance - Aethros Door - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 40770 | Leave Stormtalon's Lair | `e145 - Leave Stormtalon's Lair - Portal` | 1 | Fodder | 29 (Townie) | 219 |
| 45646 | e1573 - Volume Effects Unit | `e1573 - Volume Effects Unit - StormtalonEvent` | 1 |  | 29 (Townie) | 219 |
| 46689 | Aethros Invisible Pull Unit | `[STL] e313 - Aethros - Invisible Pull Unit` | 1-50 | Group Grunt | 29 (Townie) | 586 |
| 47062 | Axis Pheydra | `Stormtalon - Flavor - Axis Pheydra Hologram` | 20 | Superior | 25 (Townie) | 219 |
| 47063 | Belle Walker | `Stormtalon - Flavor - Belle Walker Hologram` | 20 | Raid Superior (40 Man) | 23 (Townie) | 219 |
| 52430 | Cache of Grenades{p:Caches of Grenades} | `e561 - Stormtalon - Crowd Control Grenades` | 20 |  | 29 (Townie) | 219 |
| 58503 | Belle Walker | `Belle Walker - e145 - Exile Communicator NPC - Stormtalon` | 50 |  | 23 (Townie) | 219 |
| 68976 | Stormtalon Hologram | `Stormtalon Hologram - VTD` | 50 | Fodder | 29 (Townie) | 219 |
| 75729 | Force Field | `e313 - Stone Wall - Aethros Door - Stormtalon` | 1 |  | 29 (Townie) | 219 |
| 75736 | Soulfrost Canister | `[CBC] e5319 - Soulfrost Canister` | 50 |  | 29 (Townie) | 219 |

## Rewards and medals

- The tracker (as built, `reveal` of event 145): on entry the rush (539), the
  timer bonus, Kill Enemies, Deathless and the Pell kills (557, 843: the 900 s
  wave timer starts with the run, as no intro cinematic plays); the prisoner cages
  (464) and launch pads (559) within 80 m of their places; each boss's challenge
  with its boss's objective (Stormchaser with Blade-Wind, Tornado Chasing and Swift
  Sweeper with Aethros, Lightning Reflexes with Stormtalon). The walkthrough says
  optionals were revealed at certain points and challenges assigned at certain
  stages (reference, [SL]); the links are guesses. See
  `docs/design/designed-values.md`, "Revealing per instance".
- Medals at launch: bronze = all optional objectives; silver = bronze in under
  30 minutes; gold = silver plus all challenges and no deaths (reference, [SL],
  [DU], [GS]). Silver was needed for raid attunement, lowered to bronze on
  2014-09-11, when veteran gold also started awarding a single-use AMP upgrade
  (reference, https://wildstar.fandom.com/wiki/Patch_09/11/2014).
- Later builds score medals by points (derived: every objective has
  `medalPointValue`: bosses 500, optionals 375-500, challenges 400, the timer bonus
  2500 for finishing within 40 minutes, "Kill Enemies" 2000). Reloaded turned the
  timer into a description of the bonus window (reference, [RL]); the 2017 Prime
  patch removed the per-second time bonus and the no-death points and set Prime to
  -100 points per death, gold allowing about 2 deaths (reference,
  https://wildstar.fandom.com/wiki/Patch_03/08/2017). The point thresholds for
  bronze, silver and gold were not found (open question).
- Loot (reference, [WF], [JH]): Blade-Wind's Devotion, Air Walkers, Ritual
  Leggings; Aethros: Stormrender, Essence/Sliver of Aethros; Stormtalon: Heart of
  Stormtalon, Stormtalon's Bloodied Claws, Sharpened Talon, Eye, Thundering Rage
  Breastplate; Drift-Catcher: Pellweave Tassets, Oversized Backpack, Stormcharged
  Manacles. Loot tables themselves are not in the client (F5 designs them).
- Achievements (reference, [WF]): a kill per boss, bronze/silver/gold, Immortal,
  Completionist (titles "Calm in the Storm" normal, "Stormslayer" veteran),
  veteran challenges Stormchaser, Swift Sweeper, Lightning Reflexes and Pell
  Lightning Rod. Achievement category 166 (derived, MatchingGameMap 10).

## Build status (2026-10-12): Level 3

Built from this doc (`docs/research/2026-10-12-stormtalons-lair.md`):
`Scripts.StormtalonsLair` (map 382) and the encounter modules
`StormtalonsLair.BladeWind / Aethros / Stormtalon` with the `script` blocks in
`stormtalons-lair.json`; tuned with the encounter simulator
(`docs/community/test-reports/stormtalons-lair-sim-2026-10-13.md`; the first run is `-2026-10-12.md`). The 2026-10-13 rerun after the Kraggar level fix for adds moved nothing (GitHub #169); the health values were retuned for the bots' unlimited resources (GitHub #171).

| Encounter | Level | Built | Not built (issues) |
|---|---|---|---|
| Blade-Wind the Invoker | 3 | Lightning Strike on a player, Thunder Cross (IA 2), barrier at 60%, strikes breaking Channeler barriers, Static Wisp rings, phase 3 with Electrostatic Pulse, Stormchaser | veteran Channeler Shockwave 63233 |
| Aethros | 3 | Thunderbolt, Torrent, Air Shift at 75/35% with 3 Gusts, Tempest (IA 2 / 3) with the pull, wipe on completion, Twisters, teleports, Swift Sweeper, Tornado Chasing | the bolts walking out during Tempest; his move to the back of the room |
| Stormtalon | 3 | summoning in the arena, Swipe/Chomp, Lightning Strike, Static Charge and Lightning Storm, Static Wave every ~35 s (IA 2 / 4) with the explosion, Eye of the Storm with its own Thunder Call and Lightning Rod, Lightning Reflexes | the veteran rotating wave 63124; the egg drop |
| Breeze-Binder, Drift-Catcher | 2 (data only) | kits on timers, one per run, IA 1, tuning | Gust Convergence adds (summon effect), Drift-Catcher's patrol and Storm Shield |
| Trash | 1 | research packs, hostile, no respawn | the intro rush's AI (the zealots are neutral, 587), patrols |

**Chosen values** (labels as in the rest of this doc):

| Value | Chosen | Label |
|---|---|---|
| Blade-Wind phase 2 | 60% | reference ([BW]) |
| Thunder Cross / Lightning Strike / Electrostatic Pulse cadence | 30 s (first 15 s) / 8 s / 25 s (first 6 s into phase 3) | guess (simulator) / guess / reference (retail combat logs, wildstarlogs.com), first cast guess |
| Channeler barrier down after a strike | 8.5 s, strike radius 5 m + 1 | derived (63171, TD1829) + guess |
| Static Wisp rings | 2 at 24 m, 5 at 32 m, 1 at 6 m, 1 at 14 m | reference counts, guess radii |
| Aethros Gusts / Tempest | 3 / 30 s normal, 15 s veteran, IA 2 / 3 | reference / derived / reference |
| Thunderbolt cadence | 10 s after each Gust phase, then 32 s (none before the first Gusts) | reference (retail combat logs, wildstarlogs.com, four kills) |
| Torrent cadence | 16 s | guess |
| Stormtalon Static Wave / Eye | every ~35 s from ~14 s / 50% | reference (retail combat logs) / reference ([DU] veteran) used for normal: guess |
| Static Wave interrupt armor | 2 normal, 4 veteran (client 3 / 5 read as interrupts needed) | reference |
| Lightning Strike / Static Charge / Lightning Rod cadence | 10 s / 12 s / 5 s after each Thunder Call in the Eye | guess / guess / reference (retail combat logs: 4-7 s) |
| Boss health (normal) | Blade-Wind 117,600 (reference); Aethros 220,000, Stormtalon 650,000, minibosses 260,000 (reference 137,300 / 170,500 / 128,375) | reference / designed (simulator, unlimited-resource bots) |
| Boss damage scale | 1.0, the retail formula unscaled (until 2026-12 0.08 on normal, Aethros 0.05: a simulator stopgap, GitHub #169); the server still applies the old scale until a fight has been played (`held_attacks.json`) | derived / guess |
| Channeler health (normal) | 24,000 | designed (simulator) |
| Medal thresholds | bronze 1500, silver 6000, gold 7600 points | guess |

**Timings**: no guide gives ability cooldowns; normal-mode videos (Sources)
suggest kills of about 1.5-4 minutes per boss (a guess, estimated from video lengths and descriptions; nobody timed them) and a 25-35 minute run (the
portal's expected completion is 35 minutes, derived). The simulator's times are
in its report; a check against the videos in the client is open.

## Open questions

1. Phase thresholds: Blade-Wind phase 2 (60/55/50%), Stormtalon's Static Wave
   and Eye of the Storm on normal. Check against a normal-mode video.
2. Gust count (3 or 4) and Twister count and lanes.
3. Exact spawn positions of every trash pack, the totems (objective 562, 8), the
   flower stems (554, 15), the grenade caches (561, Creature2 52430) and the
   journals (37147, 37179, 37181, 37184). Only the anchored objects are placed.
4. What the unassigned anchor groups are for: the 20 anchors under Blade-Wind's
   floor (WL12761-12772, 12825-12832, y -24: perhaps Lightning Storm Bottom units
   17318), the three columns of anchors at x 40.9, y -89 to -83 (WL12638-12646,
   12849-12857), the Aethros grid, WL13127 deep below Aethros, WL28430 far south.
5. The yaw convention (see Overview) and whether the start is WL17697 or
   WL12785 (the quest's location link).
6. Medal point thresholds for the points era.
7. Prime scaling per level (health and damage multipliers) is not in the client
   tables that were read; `World.primeLevelMax` only caps it.
8. Static Wisp ring radii and speeds; Jolt's role.

## Appendix: other derived abilities


#### Trash

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Rejuvenate | 39951 |   | chan 7s | heal | `Trash - Thundercall Shaman - Rejuvenate` | derived |
| Static Paroxysm | 39955 |   |  | dmg magic DoT 0.16, DmgTakenMagic=0.1 | `Trash - Static Paroxysm - Base n` | derived |
| Tornado Alley | 39982 | TD2368+3 (rect 4w x 5l x4) |  | dmg magic 2N/3.5V, forced move, ->s80246, ->s39983 | `Trash - Tornado Alley - Base n` | derived |
| Tornado Alley | 39983 | TD2367 (rect 4w x 20l) | cast 1s, chan 20s | dmg magic DoT 0.75N | `Trash - Tornado Alley - Proxy` | derived |
| Conduction | 39988 |   | chan 5.9s | ->s39989 | `Trash - Conduction - Base n` | derived |
| Conduction | 39989 | TD2375 (circle r5) | cast 1.5s, chan 7.4s | dmg magic 1N/1.75V | `Trash - Conduction - GTAE Proxy` | derived |
| Conduction | 39990 |   | chan 7.4s | Stun 6s | `Trash - Conduction - Stun Proxy` | derived |
| Shockwave | 39993 | TD447+6 (square 5w x 5.5l x3; square 3w x 5.5l x2; circle r4; square 24w x 5.5l) | cast 2s | dmg phys 5.75N/7.5V, Knockdown 2s, MoveSpeed=0, npc delay 1000ms | `Trash - Shockwave -  Base N` | derived |
| Rampage | 40006 | TD718+4 (rect 3w x 10l x2; circle r3; rect 3w x 5l x2) | cast 1s | dmg phys 2N/4N/2N/3V/3V/6.1V, forced move, Knockback, Knockdown 2s | `Trash - Rampage - Base` | derived |
| Hack and Slash | 40007 | TD698 (rect 1.2w x 8l) | cast 3s, chan 3.3s | dmg phys 1.5N/3N/2.3V/4.6V, forced move | `Trash - Hack and Slash - Base n` | derived |
| Spore Coating | 40508 |   |  | proc | `Trash - Spore Coating - Base` | derived |
| Corrosive Spores | 40509 |   |  | dmg magic DoT 0.03 | `Trash - Spores - Proxy` | derived |
| Gathering Storm | 63596 |   | chan 60s | ->s63606, scale | `Trash - Skyborn Gust - Grow Over Time - Base` | derived |
| Gathering Storm | 63606 |   | chan 60s | DmgDealtPhys=0.1, DmgDealtTech=0.1, DmgDealtMagic=0.1 | `Trash - Skyborn Gust - Grow Over Time - Buff Proxy` | derived |
| Swing | 70274 |   |  | dmg phys 0.8N/1.65V | `Trash - Gust - Auto-Attack #1 - R2L` | derived |
| Swipe | 70275 |   |  | dmg phys 0.8N/1.65V | `Trash - Gust - Auto-Attack #2 - L2R` | derived |
| Arcane Bolt | 70285 |   |  | dmg phys 1.1N/1.75V | `Trash - 2HL Staff - Auto-Attack` | derived |
| Slice | 70286 |   |  | dmg phys 1N/2V/1.75N | `Trash - 1H Sword - Auto-Attack #1` | derived |
| Slash | 70287 |   |  | dmg phys 1N/2V/1.75N | `Trash - 1H Sword - Auto-Attack #2` | derived |
| Peck | 70296 |   |  | dmg phys 1N/1.2V | `Trash - Vulcarrion - Auto-Attack #1` | derived |
| Tear | 70297 |   |  | dmg phys 1N/1.2V | `Trash - Vulcarrion - Auto-Attack #2` | derived |
| Swing | 80244 |   |  | dmg phys 0.85N/1.65V | `Trash - Elemental - Auto-Attack #1 - R2L` | derived |
| Swipe | 80245 |   |  | dmg phys 1.65V/0.85N | `Trash - Elemental - Auto-Attack #2 - L2R` | derived |

#### Environment and events

| Ability | Spell4 | Telegraph | Timing | Effects (coeff N/V) | Client description | Label |
|---|---|---|---|---|---|---|
| Howling Wind | 26529 |   |  | MoveSpeed=1.5 | `Howling Wind - Increase Run Speed - Stormtalon's Lair - Wind Tunnel` | derived |
| Howling Wind | 26530 |   |  | MoveSpeed=0.9 | `Howling Wind - Decrease Run Speed - Stormtalon's Lair - Wind Tunnel` | derived |
| Flying Debris | 26545 |   |  | ->s26546 | `Flying Debris - Small - Stormtalon's Lair -  Pulsing Buff` | derived |
| Debris Smash | 26546 |   |  | dmg phys 0, forced move | `Debris Smash - Small - Stormtalon's Lair - Knockback and Damage Proxy` | derived |
| Debris Smash | 26547 |   |  | dmg phys 0, forced move | `Debris Smash - Large - Stormtalon's Lair - Knockback and Damage Proxy` | derived |
| Flying Debris | 26670 |   |  | ->s26547 | `Flying Debris - Large - Stormtalon's Lair -  Pulsing Buff` | derived |
| Fire Grappling Hook | 32414 |   | cast 2s | forced move | `e559 - Fire Grappling Hook - Stormtalon` | derived |
| Stun Grenade | 34360 |   | cast 0.233s, cd 8s | dmg tech 0.15, Stun 1.5s | `e561 - Vulcarrion Grenade - Stormtalon` | derived |
| Storm Leap | 35347 |   |  | forced move | `e559 - Storm Leap - Stormtalon` | derived |
| Elemental Charge | 35384 |   | chan 15s | ->s35387 | `[CBC] e562 - e456 - Elemental Charge - Stat Buff` | derived |
| Elemental Empowerment | 35387 |   | chan 1.1s | MoveSpeed=1.05, AssaultRating=1.04, SupportRating=1.04 | `e562 - e456 - Elemental Empowerment - Stat Buff` | derived |
| Activating | 44192 |   |  | ->s40508 | `e554 - Corrupted Flower Stem - Activate` | derived |
| Despawn Nearby Units | 44555 |   |  | despawn | `e556 - Despawn Nearby Units - Stormtalon's Lair - Base` | derived |
| Teleport | 72198 |   | cast 3s | despawn | `Intro Vignette - Teleport` | derived |

## Appendix: anchors

**WorldLocation2 anchors in this world (derived, WorldLocation2.tbl; yaw from the facing quaternion):**

| WL | Position (x, y, z) | Yaw | Radius | Zone | Referenced by |
|---|---|---|---|---|---|
| 1275 | (15.8, 8.9, -5.3) | 161 | 1 | 271 |  |
| 1286 | (3.7, 8.9, -7.3) | 182 | 1 | 271 |  |
| 12638 | (40.9, -89.4, 172.6) | 0 | 1 | 271 |  |
| 12639 | (40.9, -86.4, 172.6) | 0 | 1 | 271 |  |
| 12640 | (40.9, -83.4, 172.6) | 0 | 1 | 271 |  |
| 12644 | (40.9, -89.4, 181.2) | 0 | 1 | 271 |  |
| 12645 | (40.9, -86.4, 181.2) | 0 | 1 | 271 |  |
| 12646 | (40.9, -83.4, 181.2) | 0 | 1 | 271 |  |
| 12657 | (-1.6, 11.0, 68.6) | 0 | 1 | 271 |  |
| 12681 | (-221.0, -31.7, 140.2) | -97 | 1 | 271 |  |
| 12682 | (-181.6, -32.4, 111.3) | 223 | 1 | 271 |  |
| 12683 | (-143.8, -32.8, 168.2) | 0 | 1 | 271 |  |
| 12729 | (76.3, -9.8, 274.8) | 33 | 1 | 271 |  |
| 12730 | (54.1, -3.4, 257.6) | 210 | 1 | 271 |  |
| 12733 | (-88.5, -11.5, 123.6) | 203 | 1 | 271 | objective 312: 'Defeat Blade-Wind the Invoker to stop him from channeling pr' |
| 12734 | (-52.7, -48.7, 220.8) | 90 | 1 | 271 | objective 313: 'Eliminate Aethros to gain access to the summoning area'; objective 844: 'Defeat Aethros without anyone being caught by a tor |
| 12736 | (54.3, -11.6, 257.2) | 210 | 25 | 271 | objective 314: 'Destroy Stormtalon before he is unleashed upon Nexus'; objective 540: 'Battle your way through Stormtalon's Lair to put a st |
| 12761 | (-78.4, -22.6, 157.2) | 0 | 1 | 271 |  |
| 12762 | (-66.4, -24.1, 147.2) | 0 | 1 | 271 |  |
| 12763 | (-75.0, -22.6, 137.0) | 0 | 1 | 271 |  |
| 12764 | (-55.0, -24.0, 143.7) | 0 | 1 | 271 |  |
| 12765 | (-85.5, -25.0, 147.1) | 0 | 1 | 271 |  |
| 12766 | (-96.8, -22.5, 139.7) | 0 | 1 | 271 |  |
| 12767 | (-96.7, -24.1, 153.7) | 0 | 1 | 271 |  |
| 12768 | (-106.7, -24.3, 126.4) | 0 | 1 | 271 |  |
| 12769 | (-116.9, -24.1, 124.6) | 0 | 1 | 271 |  |
| 12770 | (-111.7, -23.9, 137.6) | 0 | 1 | 271 |  |
| 12771 | (-63.3, -24.1, 112.7) | 0 | 1 | 271 |  |
| 12772 | (-70.7, -24.1, 101.0) | 0 | 1 | 271 |  |
| 12785 | (-24.6, 12.1, 6.0) | -58 | 1 | 271 | Quest25497.WorldLocation2IdReceiver'[Dungeon] The Eye of the Storm' |
| 12819 | (-59.0, -9.2, 105.9) | -94 | 1 | 271 |  |
| 12820 | (-58.8, -9.6, 128.0) | -89 | 1 | 271 |  |
| 12821 | (-60.2, -9.5, 151.7) | -86 | 1 | 271 |  |
| 12825 | (-56.1, -23.9, 125.0) | 0 | 1 | 271 |  |
| 12826 | (-78.9, -22.8, 112.6) | 0 | 1 | 271 |  |
| 12827 | (-69.4, -23.7, 127.5) | 0 | 1 | 271 |  |
| 12828 | (-105.9, -24.1, 112.2) | 0 | 1 | 271 |  |
| 12829 | (-99.5, -23.9, 100.2) | 0 | 1 | 271 |  |
| 12830 | (-115.5, -24.4, 111.9) | 0 | 1 | 271 |  |
| 12831 | (-86.9, -24.9, 104.1) | 0 | 1 | 271 |  |
| 12832 | (-109.6, -24.4, 99.8) | 0 | 1 | 271 |  |
| 12849 | (40.9, -89.4, 190.5) | 0 | 1 | 271 |  |
| 12850 | (40.9, -86.4, 190.5) | 0 | 1 | 271 |  |
| 12851 | (40.9, -83.4, 190.5) | 0 | 1 | 271 |  |
| 12852 | (40.9, -89.4, 161.7) | 0 | 1 | 271 |  |
| 12853 | (40.9, -86.4, 161.7) | 0 | 1 | 271 |  |
| 12854 | (40.9, -83.4, 161.7) | 0 | 1 | 271 |  |
| 12855 | (40.9, -89.4, 152.5) | 0 | 1 | 271 |  |
| 12856 | (40.9, -86.4, 152.5) | 0 | 1 | 271 |  |
| 12857 | (40.9, -83.4, 152.5) | 0 | 1 | 271 |  |
| 12957 | (-148.4, -32.3, 140.2) | 0 | 1 | 271 |  |
| 13127 | (-95.9, -85.9, 189.9) | 0 | 1 | 271 |  |
| 17697 | (15.8, 8.9, -5.3) | 161 | 1 | 271 |  |
| 17903 | (202.4, -29.9, 224.3) | 180 | 1 | 271 | objective 556: 'Defeat Arcanist Breeze-Binder to acquire the encryption key ' |
| 17904 | (-95.9, -9.2, 157.3) | 0 | 1 | 271 | objective 555: 'Obtain the data stored in the Thundercall Data Altar' |
| 17908 | (94.9, -11.1, 246.5) | 0 | 155 | 271 |  |
| 17911 | (-191.6, -32.2, 153.1) | 0 | 80 | 271 | objective 464: 'Rescue the Thundercall Sacrificial Prisoners trapped in cage' |
| 20524 | (-1.9, 10.2, 63.7) | 0 | 1 | 271 | objective 539: 'Survive the rush of Thundercall Pell Zealots!' |
| 20740 | (-298.8, 9.4, 232.9) | -39 | 1 | 271 | objective 558: 'Activate the Improvement Construction Platform to install an'; objective 4867: 'Enable the Invoker's Holocrypt' |
| 20741 | (-301.0, 10.5, 244.4) | -41 | 1 | 271 |  |
| 20747 | (-259.5, 0.3, 137.2) | 0 | 80 | 271 | objective 559: 'Activate the Launch Pads to reach hidden areas!' |
| 24441 | (-249.4, -7.0, 73.1) | 0 | 1 | 271 |  |
| 25667 | (-337.2, -3.7, 90.1) | 0 | 1 | 271 | objective 828: 'Find and kill Overseer Drift-Catcher' |
| 25668 | (198.3, -23.0, 296.0) | 0 | 1 | 271 |  |
| 27478 | (54.3, -11.6, 257.2) | 0 | 25 | 271 |  |
| 28343 | (-107.6, -38.2, 246.6) | 9 | 1 | 271 |  |
| 28344 | (-104.0, -40.7, 195.3) | 13 | 1 | 271 |  |
| 28345 | (-78.1, -44.0, 251.8) | 10 | 1 | 271 |  |
| 28346 | (-74.6, -45.5, 186.5) | 9 | 1 | 271 |  |
| 28347 | (-47.2, -46.3, 243.6) | 9 | 1 | 271 |  |
| 28348 | (-42.0, -46.1, 181.6) | 10 | 1 | 271 |  |
| 28364 | (-26.5, -43.7, 245.5) | 0 | 1 | 271 |  |
| 28365 | (-38.6, -44.8, 246.5) | 0 | 1 | 271 |  |
| 28366 | (-51.0, -46.2, 247.0) | 0 | 1 | 271 |  |
| 28367 | (-63.1, -45.5, 247.5) | 0 | 1 | 271 |  |
| 28368 | (-75.6, -43.7, 247.0) | 0 | 1 | 271 |  |
| 28369 | (-18.9, -47.3, 234.6) | 0 | 1 | 271 |  |
| 28370 | (-30.9, -47.7, 234.7) | 0 | 1 | 271 |  |
| 28371 | (-43.7, -46.8, 234.8) | 0 | 1 | 271 |  |
| 28372 | (-56.5, -47.4, 234.6) | 0 | 1 | 271 |  |
| 28373 | (-68.6, -46.4, 235.0) | 0 | 1 | 271 |  |
| 28374 | (-0.9, -48.9, 221.3) | 0 | 1 | 271 |  |
| 28375 | (-11.8, -48.3, 221.3) | 0 | 1 | 271 |  |
| 28376 | (-24.0, -48.5, 221.5) | 0 | 1 | 271 |  |
| 28377 | (-36.1, -47.5, 221.4) | 0 | 1 | 271 |  |
| 28378 | (-49.1, -48.1, 221.9) | 0 | 1 | 271 |  |
| 28379 | (-62.5, -46.8, 222.2) | 0 | 1 | 271 |  |
| 28386 | (-88.1, -39.7, 245.6) | 0 | 1 | 271 |  |
| 28387 | (-81.4, -44.9, 234.9) | 0 | 1 | 271 |  |
| 28388 | (-93.7, -42.8, 234.8) | 0 | 1 | 271 |  |
| 28389 | (-75.6, -44.9, 222.3) | 0 | 1 | 271 |  |
| 28390 | (-88.4, -41.9, 222.6) | 0 | 1 | 271 |  |
| 28391 | (-100.9, -42.3, 223.0) | 0 | 1 | 271 |  |
| 28400 | (-6.5, -48.3, 207.6) | 0 | 1 | 271 |  |
| 28401 | (-18.9, -48.3, 207.7) | 0 | 1 | 271 |  |
| 28402 | (-30.7, -48.7, 208.2) | 0 | 1 | 271 |  |
| 28403 | (-43.4, -48.1, 208.7) | 0 | 1 | 271 |  |
| 28404 | (-56.0, -46.9, 208.8) | 0 | 1 | 271 |  |
| 28405 | (-69.6, -45.9, 209.8) | 0 | 1 | 271 |  |
| 28406 | (-82.3, -45.2, 210.1) | 0 | 1 | 271 |  |
| 28407 | (-94.5, -43.2, 210.7) | 0 | 1 | 271 |  |
| 28412 | (-11.7, -48.7, 193.8) | 0 | 1 | 271 |  |
| 28413 | (-24.3, -48.4, 194.7) | 0 | 1 | 271 |  |
| 28414 | (-37.0, -47.8, 195.5) | 0 | 1 | 271 |  |
| 28415 | (-50.1, -46.7, 195.9) | 0 | 1 | 271 |  |
| 28416 | (-62.0, -46.8, 196.8) | 0 | 1 | 271 |  |
| 28417 | (-75.6, -44.9, 197.8) | 0 | 1 | 271 |  |
| 28430 | (-67.6, 12.5, -143.5) | 0 | 1 | 271 |  |
| 28433 | (-14.5, -49.1, 203.4) | 110 | 1 | 271 |  |
| 28443 | (-124.8, -38.9, 224.5) | -90 | 1 | 271 | Spell45341.effTeleport.db0 |
| 28478 | (-13.7, -46.7, 232.8) | 17 | 1 | 271 |  |
| 28625 | (-70.1, -9.5, 118.2) | 119 | 1 | 271 |  |
| 28626 | (-80.0, -9.4, 141.8) | 30 | 1 | 271 |  |
| 28627 | (-104.1, -9.4, 132.8) | -73 | 1 | 271 |  |
| 28628 | (-94.6, -9.3, 108.9) | 217 | 1 | 271 |  |
| 28732 | (60.2, -11.5, 257.3) | 0 | 1 | 271 |  |
| 29164 | (-122.5, -39.4, 228.4) | -90 | 1 | 271 | Spell83319.effTeleport.db0 |
| 29165 | (-121.5, -38.7, 221.3) | -95 | 1 | 271 | Spell83320.effTeleport.db0 |
| 29166 | (-124.4, -38.2, 217.0) | -91 | 1 | 271 | Spell83321.effTeleport.db0 |
| 29167 | (-127.5, -38.5, 230.4) | -78 | 1 | 271 | Spell83322.effTeleport.db0 |
| 29559 | (-100.4, -39.2, 244.2) | 0 | 1 | 271 |  |
| 29560 | (-110.8, -39.9, 244.1) | 0 | 1 | 271 |  |
| 29561 | (-105.8, -42.0, 234.6) | 0 | 1 | 271 |  |
| 29562 | (-110.7, -41.5, 222.8) | 0 | 1 | 271 |  |
| 29563 | (-105.9, -42.0, 211.4) | 0 | 1 | 271 |  |
| 29564 | (-87.8, -44.5, 198.0) | 0 | 1 | 271 |  |
| 29565 | (-100.0, -42.1, 198.7) | 0 | 1 | 271 |  |
| 29566 | (-111.5, -40.0, 199.1) | 0 | 1 | 271 |  |
| 29568 | (-5.7, -49.3, 182.0) | 0 | 1 | 271 |  |
| 29569 | (-17.9, -48.8, 182.1) | 0 | 1 | 271 |  |
| 29570 | (-31.0, -45.4, 183.8) | 0 | 1 | 271 |  |
| 29571 | (-42.8, -46.7, 183.9) | 0 | 1 | 271 |  |
| 29572 | (-57.1, -46.8, 183.7) | 0 | 1 | 271 |  |
| 29573 | (-69.3, -43.6, 185.8) | 0 | 1 | 271 |  |
| 29574 | (-81.0, -44.1, 185.9) | 0 | 1 | 271 |  |
| 29575 | (-95.1, -41.8, 189.2) | 0 | 1 | 271 |  |
| 29663 | (-11.7, -47.3, 177.1) | 0 | 1 | 271 |  |
| 38051 | (3.2, 15.2, 22.6) | 163 | 1 | 271 |  |
| 38053 | (6.7, 13.4, 69.9) | 175 | 1 | 271 |  |
| 38054 | (-5.1, 9.8, 61.2) | 0 | 1 | 271 |  |
| 38055 | (-11.2, 9.1, 53.6) | 0 | 1 | 271 |  |
| 38056 | (-3.7, 17.0, 46.8) | 184 | 1 | 271 |  |
| 45700 | (19.1, -48.2, 211.5) | 0 | 1 | 271 |  |
| 45701 | (17.9, -49.1, 157.9) | 0 | 1 | 271 |  |
| 47413 | (-117.0, -34.3, 252.5) | 0 | 1 | 271 |  |
| 47414 | (-98.7, -34.4, 253.4) | 0 | 1 | 271 |  |
| 47415 | (-86.2, -37.3, 253.9) | 0 | 1 | 271 |  |
| 47416 | (-71.5, -43.0, 256.3) | 0 | 1 | 271 |  |
| 47417 | (-57.5, -40.4, 256.9) | 0 | 1 | 271 |  |
| 48039 | (-87.3, -8.8, 158.6) | 0 | 1 | 271 |  |
| 48040 | (-19.0, -43.9, 172.4) | 0 | 1 | 271 |  |
| 48041 | (18.1, -6.2, 226.7) | 0 | 1 | 271 |  |
| 48768 | (-181.5, -32.3, 175.4) | 16 | 1 | 271 |  |
| 48770 | (-185.3, -32.3, 114.9) | 90 | 1 | 271 |  |
| 48771 | (-222.3, -31.6, 135.4) | -89 | 1 | 271 |  |
| 48772 | (-216.9, -31.4, 85.9) | -98 | 1 | 271 |  |
| 50145 | (114.2, -17.1, 321.2) | 0 | 1 | 271 |  |
| 50168 | (81.8, -10.6, 305.7) | 54 | 1 | 271 |  |
| 50172 | (-47.3, -8.7, 143.6) | 87 | 1 | 271 |  |
| 51099 | (18.6, -8.9, 235.7) | 215 | 1 | 271 |  |

