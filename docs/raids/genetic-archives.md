# Genetic Archives

WildStar's first 20-player raid: 6 bosses, 10 minibosses and 5 event rooms in
two acts, ending with Dreadphage Ohmna. This is the most complete doc in the
folder.

Labels: **derived** = client tables (table and row id), **reference** = public
record (URL), **guess** = our extrapolation with reasoning. See
[README](README.md). Machine-readable data:
`apps/bezgelor_data/priv/data/instances/genetic-archives.json`. That file has
every derived ability with all its telegraphs and effects; this doc lists the
player-facing ones.

## Overview

| | | Label |
|---|---|---|
| World | **1462** `Map\GeneticArchives`, "Genetic Archives". Type 9 (raid), flags 64, primeLevelMax 1, veteranTierScalingType 5. Root zone **1327**. | derived (World 1462, WorldZone 1327) |
| Acts | **Act 1** = zone 2770 "Corrupted Archives" (Incubation Facility 4263, Fusion Reactor 4264, Gravitron Chamber 4265, Matter Translocation Station 4266, Isolation Chamber 4267, Archive Access Core 4268). **Act 2** = zone 2769 "Techno-Phaged Laboratories" (Specimen Containment 4269, Spectrum Analysis Lab 4270, Archive Defense Systems 4271, Eldan Centrifuge 4272, Nanite Filled Room 4273, Phagetech Uplink Hub 4274, Experimentation Lab CX-33 4275, Augmentation Core 4276). **Finale** = zone 2768 "Bio-Phage Containment Pools". | derived (WorldZone parent chain) |
| Public event | **159 "From Archives into Armies"** (type 1). 51 objectives: 6 boss kills, 10 miniboss kills, 5 event rooms, power-core meters, challenges and Immortal achievements. | derived (PublicEvent 159, PublicEventObjective 410-4651) |
| Entrance | Biomech Facility Alpha, **Western Grimvault** (Isigrol), which also holds the Datascape entrance. Directions: Rapid Transport to Western Grimvault ("Arborian Camp"), then "for Genetic Archives you go to the bottom of the pit". A datacube near the entrance is at (-233.99, -4096.27). | reference: https://wildstar.fandom.com/wiki/Biomech_Facility_Alpha ; https://web.archive.org/web/20171128092548/https://www.origination-jabbit.com/index.php/Guides/Raid-entrances/ ; https://wildstar.fandom.com/wiki/DATACUBE_ENTRY:_Genetic_Archives |
| Entrance portal | InstancePortal **102** "Portal to the Genetic Archives", creature **59199** "Genetic Archives Access Panel - Zone In". Exits: InstancePortal 132 / creature 59200 (from the entrance), and 106 / creature 54969 "Genetic Archives Zone Out - End Portal". The raid hub is The Antechamber (world 1061, zone 2834) around (70, -865, -4096), where the Caretaker 42811 stands and nf-worlddb spawns the Datascape portal 59189 at (123.6, -869.2, -4095.9). The GA panel isn't in nf-worlddb. **Guess:** it is in the same facility, lower down ("bottom of the pit"), near the datacube at (-234, ?, -4096). | derived (InstancePortal, Creature2, nf-worlddb `Isigrol/WesternGrimvault.sql`); guess for the panel position |
| Attunement | Genesis Key. Final step **"ATTUNEMENT: Over the Gorge"**: kill Kythria in Veteran Ruins of Kel Voreth, then talk to the Caretaker at the GA entrance. The next step, "Ohmna-Potent" (kill Dreadphage Ohmna), leads on to Datascape. In client data, quests 9489/9559 "Ohmna-Potent" read "In order to continue with re-attunement of the Genesis Key, you must defeat $(creature=49395)". From 29 Sep 2015 the chain was cut to The Bronze Age, Over the Gorge, Ohmna-Potent and The Datascape Opens. "Arkship Libraries" (world 3023 `RaidAttunementArkshipLibraries`) exists in client data, but no source ties it to GA. | reference: https://wildstar.fandom.com/wiki/ATTUNEMENT:_Over_the_Gorge ; https://wildstar.fandom.com/wiki/Patch_09/29/2015 ; derived (Quest2 9489, 9559, 9491; World 3023) |
| Lockout | Weekly, reset Wednesday 2am PST. Any boss or miniboss kill saves you. Trash respawns within 4h. | reference: https://wildstar.fandom.com/wiki/Raid |
| Prime | Patch 11/01/2017 rescaled GA to Prime 1 (base ilvl 155) | reference: https://wildstar.fandom.com/wiki/Patch_11/01/2017 |

**Sources.**

- **Client tables:** World, WorldZone, WorldLocation2, InstancePortal, PublicEvent, PublicEventObjective, TargetGroup, Creature2, Creature2Difficulty/Tier/ArcheType, Spell4, Spell4Base, Spell4Effects, Spell4Telegraph, TelegraphDamage, Quest2, localized text.
- **Internal encounter codes**, from the `Spell4.description` and `Creature2.description` fields:
  - `e410` "Strain Mauler" = Experiment X-89
  - `e411` "Metal Maw" = Phage Maw (its internal name)
  - `e412` "Genetic Architect" = Kuralak
  - `e413` "Ghobots / 4Bots" = Phagetech Prototypes
  - `TMNS` = Phageborn Convergence (roles: Tank, Controller, Healer, DPS, Leader)
  - `e415` = Dreadphage Ohmna
- **Fandom wiki boss pages** (MediaWiki API): https://wildstar.fandom.com/wiki/Genetic_Archives , /Experiment_X-89 , /Kuralak_the_Defiler , /Phage_Maw , /Phagetech_Prototypes , /Phageborn_Convergence , /Dreadphage_Ohmna.
- **Patch notes** mirrored on the wiki: `Patch_MM/DD/YYYY`.
- **RaidCore:** https://github.com/Immemor/RaidCore/tree/master/Encounters/GA (commit 48173d4, Feb 2017).
- **LUI-BossMods:** https://github.com/laserloui/LUI-BossMods/tree/master/Encounters/GA.
- **olbat/ws-strategies:** French guild notes with datminer ids, https://github.com/olbat/ws-strategies/tree/master/ga.
- **Origination-Jabbit guides** (July 2016, archived): https://web.archive.org/web/2017/https://www.origination-jabbit.com/index.php/Guides/--ga/ .

**Cross-check.** The ids that RaidCore and LUI use for debuffs and casts are
**Spell4 ids**. RaidCore's `DEBUFFID_LITTLE_BOMB = 47316` and `DEBUFFID_BIG_BOMB
= 47285` are exactly our derived Corruption Globule (47316) and Strain Bomb
(47285). The ws-strategies datminer ids match too (Resounding Shout 47279,
Vanish into Darkness 60121, Laser Blast 60437). So every Spell4 id below that
also appears in a guide is confirmed, not guessed.

## Layout and progression

All boss and event positions are the `worldLocation2Id` anchors of their public
event objectives (**derived**). For Kuralak, the RaidCore pillar coordinates
surround the derived anchor (169.5, -110.4, -489.6). For Laveka in Redmoon
Terror and the Starmap, the anchors equal the addon room centres exactly. So
**we treat anchors as encounter centres (guess, well supported)**.

```
            ACT 1: Corrupted Archives (y ≈ -80 to -111)                  ACT 2: Techno-Phaged Laboratories (y ≈ -305 to -340)
  Hideously Malformed Mutant (-1098,-95,-126)                          Paragons NW room (2324,-340,-434)   Centrifuge NE (3258,-340,-431)
  Experiment X-89 (-1147,-111,-521)   Fetid Miscreation (-464,-93,-490)   Battery NW (2625,-331,-377)  Piston NE (2962,-331,-376)
  Genetic Monstrosity (-464,-78,-125)                                  Guardian C-432 W (2507,-340,-122)  [hub ~ (2793,-340,-122)]  Guardian C-148 E (3078,-340,-121)
  Gravitron Operator (170,-83,-123)                                    Prototypes (1848,-307,-122)                       Phage Maw (3734,-305,-125)
  Kuralak (169,-110,-490)                                              Dynamo SW (2625,-331,135)   Gear SE (2962,-331,134)
                                                                       Corrupted Beasts SW (2325,-340,191)  Nanite room SE (3264,-340,192)
                                                                       Defense Systems S (2793,-340,-722) → Convergence (2793,-341,-1126)
                                                                       FINALE: Ohmna (2793,-446,-120), power cores N/E/S/W
```

Act 2 is a hub and spokes around about (2793, -340, -122): two Guardians
east and west, four generator minibosses on the diagonals, four event rooms
beyond them, Prototypes and Phage Maw at the far west and east, and the
Convergence to the south. Ohmna is directly below the hub (y -446). This shape
is **derived** from the anchors.

**Order (reference).**

1. **Act 1:** Experiment X-89 and Kuralak in either order. X-89 first is strongly advised. Minibosses Genetic Monstrosity, Hideously Malformed Mutant and Gravitron Operator are optional. Fetid Miscreation unlocks the second floor. Sources: https://wildstar.fandom.com/wiki/Experiment_X-89 ; https://forums.craftingworlds.com/threads/wildstar-raid-boss-videos-compilation.4642/
2. **Act 2:** Phage Maw, Phagetech Prototypes and Phageborn Convergence in any order. Phagetech Guardians C-148 and C-432 are minibosses. Challenge rooms: 4 rooms, 2 open per week (Eldan Centrifuge, Archive Defense Systems, Paragons of Symbiosis, Corrupted Beasts/"dogs", Nanite room). Sources: https://wildstar.fandom.com/wiki/Phage_Maw ; Origination GA minibosses guide (archive).
3. **The "Ohmna seal":** kill the four Malfunctioning minibosses (Battery, Piston, Dynamo, Gear) to unlock the finale.
4. **Dreadphage Ohmna.**

Client hints at this gating (**derived**, interpretation **guess**). The kill
objectives carry flag bits:
- X-89 (410) and Kuralak (412) have flags `0x2000001`.
- Phage Maw (411) and Prototypes (413) have `0x2000002`.
- Ohmna (415) has `0x2000810`.
- The Convergence (416) is objective type 9.

Bits 0x1 and 0x2 likely mean "act 1 / act 2 boss".

**Act 2 hub ambience (derived).** Power Cycle (objective 2295, 60-point meter,
60001 ms failure) and "Genetic Collection" (1970) are type-21 meters.
**Guess:** they belong to the event rooms.

**What the tracker shows, and when (guess, `reveal` of event 159).** On entry the
raid sees the first floor only: X-89 (410), Kuralak (412), the Act 1 minibosses,
the Fetid Miscreation (2433) and the first two bosses' challenges. The second
floor opens room by room, as a raider's client reports the room's sub-zone: the
Guardians on reaching the Techno-Phaged Laboratories (2769), Phage Maw (411) in
4275, the Prototypes (413) in 4274, the Convergence (416) in 4276, the event rooms
in 4269-4273. Each boss's challenges open with its kill objective. The
Malfunctioning four (2388-2391) open when the Convergence's objective succeeds;
a kill of one made earlier counts when they open. Clear The Air's 30 s objective
(2615) runs only while Phage Maw is in the air: it opens at each take-off and
closes when he lands. The Ohmna seal is not tied to the tracker: it still
breaks on the four Malfunctioning minibosses' deaths alone, and Ohmna's death
completes the event. A raid that skips the Convergence can therefore finish
without the four (2388-2391) or Ohmna's objective (415) ever having shown as
open. Values and sources: `docs/design/designed-values.md`, "Revealing per
instance".

## Encounters

HP estimates are `CreatureLevel[50].BaseHealth (39,706) × Difficulty × Tier ×
ArcheType`, which is what `creature_properties.ex` computes (**guess**). Wiki
values (**reference**) are given alongside: they are mostly the 2014-15 tuning
and are 0.5-1.8x our estimates. Use the wiki values when tuning.

### 1. Experiment X-89 (e410, "Strain Mauler")

- **Creatures:** boss **49198** (Raid Prime 20, tier 8, est. 16.3M; wiki **23,170,014**). Platform helper 53579. **derived**; reference: https://wildstar.fandom.com/wiki/Experiment_X-89
- **Spawn:** objective 410, WorldLocation2 **39289** (-1147.05, -111.38, -520.53), radius 80 (the arena), Isolation Chamber. **derived**
- **Arena:** hexagonal platforms over water. The entry bridge collapses at the pull, right after the first Resounding Shout. Spell **58855** "Shattering Shockwave - Bridge Destruction" draws six 45 x 10 squares at 85-165 m ahead, which is the bridge. **reference + derived**
- **Composition:** 1-2 tanks, 2-4 healers, 15-17 DPS. **reference** (Origination; ws-strategies)

| Ability | Spell4 | Telegraph (derived) | Timing / phase | Notes | Label |
|---|---|---|---|---|---|
| Resounding Shout | **47279** | none (PBAE); cast **2.75s**, range 200 | opener, then periodic | Raid-wide knockback plus damage | derived; reference (wiki, RaidCore) |
| Repugnant Spew | **47351** base (cast 2.0s) → 47350 channel (**6s**, pulse 0.5s) → 47332 debuff (10s DoT, ticks 1s) | cone, inner 15, radius 100, 30°, offset -15. 47726/47727 rotate it CW/CCW. | periodic | ~30° cone that spins 360° | derived; reference (ws-strategies) |
| Shattering Shockwave | **47271** (cast 2.0s, range 60) → 47277/47769 | rect half-width 12 x 85 long, plus circle r8 at the boss; the 47769 variant is a circle r30 | periodic, on the tank | Destroys the last hex it touches. Since 07/31/2014 the doomed hex is highlighted from cast start (Highlighter spells 60903/74521). | derived; reference (wiki, patch 07/31/2014) |
| Corruption Globule ("little bomb") | **47316** / 58412 (cast **5s**, debuff), 47319 damage (circle r4.5), 58812 target select | circle r4.5 on the target for 0-5000ms | debuff timer 5s | Random non-tank. Explodes on one hex and destroys it. | derived; reference (RaidCore `DEBUFFID_LITTLE_BOMB`) |
| Strain Bomb ("big bomb") | **47285** (cast **10s**, circle r50), 47286 detonation (knock-up, buffs), 58813 target select, 58503 remove | circle **r50** | debuff 10s; **every 4th targets the tank** | Destroys about 10 hexes. The target jumps off and is launched back up. | derived; reference (RaidCore `DEBUFFID_BIG_BOMB`; wiki) |
| Mighty Leap | **58707** (cast 0.63s, circle r12, knockdown 2s) / 70043 (cast 0.5s); 58708/70041/71082 choose platform | circle r12 | when the tank is far | Leaps to the top-threat target | derived; reference (wiki) |
| Superheated Vapor Dispersion | **47469** / 47750 | square 19.1 x 11 plus two 120° cones (one hex footprint) | more often as HP falls | Damages a platform (tech damage) | derived; reference (Origination) |
| Platform destroyed | 58714 | circle r2.2 | on hex loss | Signals hex destruction (RavelSignal) | derived |

- **Phases:** a single phase. Running out of floor is the soft enrage. **reference**
- **Enrage:** none stated. Challenge "Skywalker": lose no more than 35 platforms (objective 2702, count 36). **derived** (PublicEventObjective 2702); Origination says "<30", **reference**
- **Roles:**
  - The main tank kites the boss along the edge, aiming Shockwaves at isolated hexes.
  - The off-tank taunts on a tank Strain Bomb.
  - The raid stacks behind the boss.

  **reference**
- **Implementation notes:**
  - Model the floor as N hex entities (**guess:** 36, from the challenge count 36 = "more than 35 platforms").
  - Corruption Globule, Shockwave and Strain Bomb remove hexes. Removing a hex makes the player fall (death by fall damage, or a void kill volume).
  - We have no hex coordinates. **Guess:** a hex grid inside radius 80 around 39289. Retail positions need a client terrain or prop dump (Open questions).
  - **Timers (guess, none published):** Shout every 30s, Spew every 25s, Shockwave every 12s, Globule every 15s, Strain Bomb every 40s.

### 2. Kuralak the Defiler (e412, "Genetic Architect")

- **Creatures:**
  - Boss **52969** (est. 16.3M; wiki **29,001,722**).
  - 54629 "Vileness Caster" (a second Kuralak unit, tier 5).
  - 58345 say-proxy.
  - Pillar of the Genetic Library 53031.
  - Pulsating Cocoon 53535 (the eggs).
  - Outbreak unit 54516.

  **derived**; reference: https://wildstar.fandom.com/wiki/Kuralak_the_Defiler
- **Spawn:** objective 412, WorldLocation2 **41681** (169.48, -110.42, -489.55), radius 80, Archive Access Core. Spells 60161/60448 teleport her back to this point. **derived**
- **Inner pillars:** E (194.44, -110.80, -483.20), S (165.79, -464.84), W (144.20, -494.38), N (175.00, -513.31). **reference** (RaidCore `Kuralak.lua`). There are 6 outer pillars; positions unknown, **guess:** a ring of radius ~45.
- **Immune** to taunt and intimidate. **reference** (Origination)

| Ability | Spell4 | Telegraph (derived) | Timing / phase | Notes | Label |
|---|---|---|---|---|---|
| Archive Overload (intro) | 60120 (cast 4s); pillar Overload 58407 (cast 3.5s) | pillar circle **r28** | pull | Pillars explode at the pull | derived; reference |
| Overload (pillars) | 58408 P1 outer (cast **10s**), 58409/58410 P2 inner (cast 5.5s), 56578 field | circle r28 | P1 / P2 | P2 explosions leave long-lasting contamination | derived; reference |
| Overload (centre) | 60965 (r8), 64902 (r13.5), 64903 (r19); knockback 61045 | circles r8 / 13.5 / 19 | P2 | Expanding centre burst | derived |
| Tainted Ventilation | **60366** (cast 3s) | **cross** (shape 3) params [1, 8, 64]: four 64 m arms | P1 | Lethal rotating lasers. Inner pillars rotate CW, outer pillars randomly. Spin spells 60397/60398 (100s casts). | derived; reference (wiki, Origination) |
| Vanish into Darkness | **60121** / 60448 (cast 2s; Blind; teleport) | - | opener; next **47s**; twice in P1 | Hides behind an outer pillar. Players on pillar duty interrupt her. "Kuralak the Defiler returns to the Archive Core". | derived; reference (RaidCore timer 47s) |
| Swirling Corruption | 60845 (cast 10.5s, channel 180s), 64918 aura | **ring 50-150** | while hidden | The "red zone" that grows while she isn't found (**guess** at the mapping) | derived |
| Vileness | **57729** (cast 1.5s, circle r3, snare), 56474 volley | circle r3 | whole fight | Small circles under 3 random players; a second hit while debuffed is lethal | derived; reference |
| DNA Siphon | **56589** (channel 3s, Transference), 56596 threat proxy, 61062 interrupt proc | - | P2 first at **37s**, then **88s** | Tank stun. The interrupter gets top threat, so **only the off-tank interrupts**. Datachron "…has been anesthetized" (Anesthetized 57785 = Disable). | derived; reference (RaidCore) |
| Chromosome Corruption | **56649** base (cast 5s), 56650 target, **56652** buff | - | marks P2 | DoT, +100% damage and healing (was +200% AP/SP until 12/16/2014). Spreads on the carrier's death. | derived; reference (wiki, patch 12/16/2014) |
| Cultivate Corruption | **60446** (cast 5s), **60559** target; Incubating **58564** (Disable, Disguise); Cocoon Interrupted 57850 | - | P2 first at **73s**, then **66s** | Turns carriers into Pulsating Cocoons (53535). Interrupting an egg frees the player and passes the debuff: 1→2→4→8. **16 eggs = wipe (enrage).** | derived; reference (RaidCore, wiki) |
| Putrid Discharge | 57837 (cast 6s) | - | an egged player dies | Raid-wide damage | derived; reference |
| Outbreak | **60623** (cast **8s**) | circle r36.6 plus 4 cones (135 m, ~62-71°) at 2/91/182.5/273° — the four pillar shadows are the safe gaps | P2 first at **15s**, then **45s** | Room-wide lethal; hide behind a clean pillar | derived; reference (RaidCore) |
| Contamination | 60159 (channel 15s), 64879 pillar cast (channel 60s) | - | P2 | Pillar contamination zones | derived |

- **Phases:**
  - **P1:** lasers plus 2 Vanishes.
  - **P2:** pillars explode, lasers stop, then Outbreak, Chromosome Corruption, eggs and DNA Siphon.
  - RaidCore warns "P2 SOON" at **74%**, so the transition is ~70% HP and/or after the 2nd Vanish. **reference** (RaidCore); threshold is a **guess**.
- **Enrage:** 16 eggs (the 5th Cultivate after the first). **reference**
- **Challenge:** "Deadly Dance Revolution": never hit by Overload or Tainted Ventilation (objective 2498; fail spell 71952). **derived**
- **Implementation notes:**
  - Pillars are units (53031), with Tainted Ventilation cast from each.
  - The egg state is a per-player status: Disable, plus a Disguise to a cocoon. Interrupting the cocoon unit (53535) transfers the debuff.
  - Cultivate must count carriers and wipe at ≥16.
  - "Dark Sky" and "Bright Sky" (69600/69604) are environment visuals for P1/P2.

### 3. Phagetech Prototypes (e413, "Gho-bots")

- **Creatures:** Commander **54032**, Augmentor **54029**, Protector **54031**, Fabricator **54030**, each est. 16.3M. The wiki gives **8,501,722**, probably each, and **guess:** shared damage. Adds:
  - Maintenance Construct C-5 54055 (repair bot)
  - Destructo Construct X 54056
  - Radioactive Waste 53839
  - Gravitational Singularity 58500
  - Phagetech Catalyst Node 58502 ("basketball")
  - Phase Realm Dweller 58694

  **derived**; reference: https://wildstar.fandom.com/wiki/Phagetech_Prototypes
- **Spawn:** objective 413, WorldLocation2 **40467** (1848.04, -306.60, -121.89), Phagetech Uplink Hub. Other hub anchors: 40130 (1936.7, -306.6, -66.8), 44680 (1917.9, -306.6, -121.1), 44681 (1873.1, -306.6, -59.8). **Guess:** the four bot pedestals. **derived**
- **Rotation:** two units active at once.
  - Commander at the pull, Augmentor at **20s**.
  - Then every **60s** the oldest powers down (59801 Powering Down, 10s channel) and the next powers up (59802 Powering Up, 5s cast): Commander → Augmentor → Protector → Fabricator.
  - **Berserk 585s.** Datachron "Phagetech <X> is now active!".

  **reference** (RaidCore `Prototypes.lua`; wiki); **derived** spell ids

| Unit | Ability | Spell4 | Telegraph (derived) | Notes | Label |
|---|---|---|---|---|---|
| Commander | Malicious Uplink (on activation) | **66646**, 66655 damage, 66667/66672 | - | Links players in pairs who hurt each other until they separate | derived; reference |
| Commander | Destruction Protocol | **59662** (cast 4.5s, Root) | - | Tank root plus heavy damage; CC-break | derived; reference |
| Commander | Forced Production | **60810** (cast **6s**; summons 54055) | - | **Interrupt.** If it completes, the next bot summon doubles. Challenge "Production Halted". | derived; reference |
| Augmentor | Reality Dissolution / Phase Realm (on activation) | 66605 target, **66635** (ChangePhase), Polarized Phase Presence 66615-66620 / 70166-70169 (YLW/BLU/RED/PPL/GRN), Phase Energy 66616/66627 (circle r2), Phasewarper's Speed 66612 | circles r2 | ~5 players go to a coloured phase. Each stands in their symbol circle to return, and on return drops a buff field. | derived; reference |
| Augmentor | Phagetech Borer | **64839** (cast 6s) → 64847 → 64840 | 2 squares (3 x 12) crossed at 90° = a plus | Static cross telegraphs | derived; reference |
| Augmentor | Summon Repairbot / Repair | **59758** (cast 1.5s, summons 54055) / 59708 (channel 10s heal) | - | Burst the bot | derived; reference |
| Protector | Gravitational Singularity (on activation) | **66472** (circle r3), 66475 (**ring 14.5-20**, pull), 66474 | ring | Pulls players toward the orb; the safe donut is the ring. Challenge "Event Horizon": the orb dies within 15s. | derived; reference |
| Protector | Pulse-A-Tron | **59719** (cast 5s) → 59706 builder (channel 20s) → 59707 wave (cone 25-27, 12°, offset -26) ; 59723 knockback (circle r20) | expanding wave segments | Knockback, then 3 expanding wave series; stack at his feet | derived; reference |
| Protector | Defensive Translocation | **64842** (cast 2.5s) / 71041 | - | Swaps places with the Augmentor | derived; reference |
| Fabricator | Techno-Phage Catalyst / Sparks (on activation) | **66494/66497** target, 66486 missile, **66487** (cast 4.5s, circle r3, DistributedDamage), 66490 Catalytic Combustion (miss); 64846 Sparks | circles r3 | About 10 circles that each need a player inside, or the raid takes Catalysis | derived; reference |
| Fabricator | Summon Destructobot / Self-Destruct | **59757** (cast 1.5s) / 59709 (cast 12s, circle **r25**) | circle r25 | 3 constructs leave permanent AoEs. Challenge "Cut the Red Wire": each dies within 5s. | derived; reference |
| any | Radiation Pool | 58741 (summons 53839), 58744/58746 (circle **r25**) | circle r25 | **guess**: the persistent construct pools | derived |

- **Challenges:**
  - Event Horizon (2500)
  - Phagetech Phasedancer (2602)
  - Cut the Red Wire (2603)
  - Production Halted (2604)
  - Merely the Prototype! (2605): all four in one kill. 07/31/2014 made all four required for challenge loot.

  **derived**; reference (patch 07/31/2014)
- **Implementation notes:**
  - One controller with a 60s state machine and two active slots. Each activation fires that bot's opener (Uplink, Phase Realm, Singularity, Catalyst).
  - The Phase Realm needs `ChangePhase` (effect 34) support in the zone. Players in phase N see only phase-N entities.
  - Shared damage: **guess** a `SharedHealthPool` effect (148) or scripted HP mirroring. No `[GA]` spell carries effect 148 (checked), so scripted mirroring is the more likely mechanism.

### 4. Phage Maw (e411, internally "Metal Maw")

- **Creatures:**
  - Boss **52974** (est. 16.3M; wiki **18,351,722**).
  - Plasma Shield Generator 53102.
  - Plasma Storage Tank 53173/53252 (the "batteries").
  - Impenetrable Plasma Shield 53192.
  - Detonation Bomb 54289.
  - Plasma Tank 54351 (the carried ball).

  **derived**; reference: https://wildstar.fandom.com/wiki/Phage_Maw
- **Spawn:** objective 411, WorldLocation2 **41639** (3734.31, -305.50, -124.50), Experimentation Lab CX-33. Second anchor 41640 (3646.1, -306.6, -177.7). **derived**
  - RaidCore `Phagemaw.lua` hard-codes three "pillar" coordinates at (1234.56/1268.17/1301.67, -800.51, 896.48/838.32). Those are the Initialization Core Y-83 room coordinates, a copy-paste in the addon, so **ignore them** (**derived** contradiction).
- **Pull:** the boss starts airborne. The raid carries Plasma Storage Tanks ("batteries", given as an action-bar ability 56780/57127 "Plasma Storage Tank", thrown with 57760 "Throw Plasma Tank") into 3 Plasma Shield Generators, 6 each. A player throws the last one. **reference + derived**

| Ability | Spell4 | Telegraph (derived) | Timing / phase | Notes | Label |
|---|---|---|---|---|---|
| Laser Blast | **60437** (cast 2s, range 250) → 60835 field (10s, ticks 0.5s), 71071 missile | squares: three 2 x 130 beams (offsets -5/0/+5) plus a 12 x 130 field, all offset 65 forward | ground phase, tank | Frontal beam that leaves fire; detonates bombs it hits. Damage −23.33% on 10/21/2015. | derived; reference |
| Detonation Bombs | **60612** (cast 3s); bomb unit 54289 casts Unstable Energy 60613 (180s channel, random knock, scale) / 60929 (damage aura); Detonation **60614** | - | after "The augmented shield has been destroyed": waves at **20 / 49 / 78s**, all bombs time out at **104s** | Bombs decay and explode raid-wide at 0 HP. P1 3 waves of 4; P2 3 waves of 5. | derived; reference (RaidCore, ws-strategies) |
| Plasma Flower | **56531** → 56532 | 7 circles r5 at hex offsets (0,±10), (±8.7,±5), plus the centre, staggered 250ms (0-3500ms) | ground phase | Flower on every non-tank | derived; reference |
| Bombardment | **56517** (cast 2.3s; LH/RH missiles 56518-56521, circle r3; crash 56522 circle r20 plus **ring 20-70**) | crash circle r20 / ring 20-70 | landing | - | derived |
| Aerial Bombardment | **57215** (cast **45s**, untargetable), 57226/58816 rockets → 57225/57619 → 57662 (circle r3); 65460 check-for-players; **65461 interrupt** | circles r3 | air phase | Untargetable; red circles everywhere. Since 09/11/2014 a failed interrupt no longer makes him permanently invulnerable. | derived; reference |
| Crater | **60442** (cast **7.5s**) | - | end of the air phase | Lethal outside the Impenetrable Plasma Shield. Datachron "Phage Maw begins charging an orbital strike". | derived; reference |
| Impenetrable Plasma Shield | 56985 "Augmentation Candidate" (grants the bar), **56945** (channel 10s, circle r8.6), 56949 (SpellEffectImmunity, 10s) | circle r8.6 | before Crater | One player gets the shield ability; the raid stacks inside | derived; reference |
| Harpoon! / Arming / Charged | 56765/58811, 57255 (cast 5s, Activate), 60913 | - | - | Harpoon terminals | derived |
| Moment of Opportunity | 57116 (Vulnerability 15s), recovery 69590 | - | after landing | - | derived |
| Obliterate | 58702 (with 58668 fluff, cast 3s) | - | - | Tank hit plus threat modification | derived |

- **Phases:** ground (Laser Blast, Plasma Flower, Detonation Bombs) alternates with air (Aerial Bombardment, then Crater). Challenge "Clear The Air": never airborne for more than 30s (objectives 2499/2615, 30000ms). 2615's timer runs per flight: it opens at take-off and closes on landing. **derived + reference**
- **Enrage:** none stated. **Guess:** Crater wipes if the shield isn't up, which acts as a soft enrage.
- **Implementation notes:**
  - Needs a temporary action-bar override (`ActionBarSet` effect 23, spells 56780/56985), which the client supports.
  - Generators count deposited tanks.
  - Deprecated spells (Divekick, Stomp, Chomp, Tackle, Crush) are prototype leftovers; skip them.

### 5. Phageborn Convergence (TMNS)

- **Creatures:**
  - Controller "God Unit - Strain Council" **53608**.
  - Ersoth Curseform **52963** (Controller; "squid"), MegaCast add version 63344.
  - Fleshmonger Vratorg **52964** (DPS; "frog").
  - Terax Blightweaver **52968** (Healer; "spider").
  - Golgox the Lifecrusher **52970** (Tank; "hammer").
  - Noxmind the Insidious **52971** (Leader; "sword"); Essence Rot unit 54027.
  - Each est. 16.3M; wiki 10,000,000 each.
  - Adds: Noxpest 53301, Noxswarm Incubator 53307, Corrupted Genetics Pod 53324, Symbiotic Pustule 53590, Proximity Mine 53617 and Launcher 53642, Bio-Phage Cannon 53654, Fester Bomb 54037, Noxspitter 54064, Defilement 54114.

  **derived**; reference: https://wildstar.fandom.com/wiki/Phageborn_Convergence
- **Role mapping:** role → name comes from the `Creature2.description` archetypes (Strain Corruptor, Strain Mauler, Strain Ravager, Phage Lord, Strain Skurge) and the spell role tags (Tank, Controller, Healer, DPS, Leader).
  - The descriptions directly confirm Noxmind = Leader.
  - The other four are **reference** (wiki behaviour descriptions):
    - Golgox's aura, cleave and Gathering Energy interrupts = Tank spells (Reinforced Form, Scatter, Demolish, Blighted Aegis).
    - Vratorg's Strain Rage and Leap = DPS.
    - Terax's Nullification aura and Stitching Strain = Healer.
    - Ersoth's Fester Bomb and Defilement = Controller.
- **Spawn:** objective 416, WorldLocation2 **41638** (2793.25, -341.14, -1126.37), Augmentation Core. "Teleport to Center" 58399 targets this point. **derived**
- **Roster:** 4 of 5 bosses each week. **reference** (wiki)
- **Timers:**
  - First midphase ("The Phageborn Convergence begins gathering its power") at about **87s**, then every **60s**. Midphase timeout **29.5s**.
  - The midphase boss casts Teleport (58399, cast 8s), then a 20s Gathering Energy. The others channel "Channeling Energy" (59721, 60s, invulnerable).
  - Noxmind's Equalize: first at **31.5s**, then every **37s**.

  **reference** (RaidCore `PhageCouncil.lua`)

| Boss | Ability | Spell4 | Telegraph (derived) | Notes | Label |
|---|---|---|---|---|---|
| Golgox (Tank) | Reinforced Form (aura) | 56602 | circle r40 plus ring 39-39.1 | Allies inside take much less damage | derived; reference |
| Golgox | Scatter | 56634 (cast 2s) | cone 2.5-25, 180° | Frontal knockback (not the tank) | derived; reference |
| Golgox | Demolish | **56877** (cast 2s) → 76817 DistributedDamage | circle r7.5 | Split among everyone inside; 5+ makes it safe | derived; reference |
| Golgox | Immobilizing Corruption / Taunted | 56867/56977 (Hold), 57088 (circle r30, Taunt) | - | Tank hold | derived |
| Golgox | MegaCast: Blighted Aegis / Gathering Energy / Blighted Nova | 57157 (20s channel), 60367, 60391/60626 absorb/reflect, 71447 Nova; IA 57163 | - | Midphase: 20s cast, **20 interrupt armor**, every interrupt deals raid damage | derived; reference |
| Vratorg (DPS) | Symbiotic Pustules (aura) | 58387/58391/58394/69996 (circle r5) | circle r5 | Ranged damage stacks a buff and spawns a pustule that seeks the attacker | derived; reference |
| Vratorg | Strain Rage | **57743** (cast 2s) | five 7 x 70 rects (two parallel, two ±45°, …) | Large lines plus knock-up | derived; reference |
| Vratorg | Mighty Leap | **57862** (cast 1s, circle r12, knockdown) + 57873 threat wipe | circle r12 | Random target | derived; reference |
| Vratorg | MegaCast: Protected Vitals / Eviscerator | **57689** (Absorption), 57838 (20s channel) | - | Absorb shield DPS check (1.35M after 12/16/2014) | derived; reference |
| Terax (Healer) | Vital Nullification Field (aura) | 57210 | circle r18 plus ring 19 | No healing plus a DoT inside | derived; reference |
| Terax | Strain Infection | 57623 → **57630** (cast 2.5s, channel 30s) / 57608 spread | circle r5 | Sticky filling circle that spreads; cleanse when full | derived; reference |
| Terax | Stitching Strain | **57410/57412** (cast 4s) → 59631 heal | - | **4 interrupt armor**; a completed cast heals every boss | derived; reference |
| Terax | Strain Field | 57416/57418/57419 | circle r20 | Healing field | derived |
| Terax | MegaCast: Reconstruct Sinew | **60377** (20s channel), 57343/66492, Genetic Enhancement 66499 | - | Midphase: kill the small pustules / wisp pods (Corrupted Genetics Pod 53324) | derived; reference |
| Noxmind (Leader) | Equalize | **57232** (cast 1s) | - | Averages the bosses' HP; 31.5s, then every 37s | derived; reference |
| Noxmind | Essence Rot | **58423** (cast 3s) → 58424-58426 (3 cones 15-20, 55°, 30s channels), 59551, 59686 damage | cones | Waves that travel and split into 3 | derived; reference |
| Noxmind | Piercing Vision | **60399** (cast 2s, 60s channel) → 59724 summons Noxspitter 54064 → 59720 (cone r30, 30°) | cone | "Eye stalks" that grow a cone, then spin | derived; reference |
| Noxmind | MegaCast: Conjure Noxswarm | **57284** (summons Noxpest 53301), 60400 spawn pools | - | Midphase: destroy 4 structures (Noxswarm Incubators 53307) | derived; reference |
| Ersoth (Controller) | Disorient aura | 56893/58562 (circle r30/32) → 56882 Disorient | circle r30 | - | derived |
| Ersoth | Fester Bomb | **57195** target → 56962 (Tether) → 56963 Burst (cast 10s, circle r10) | circle r10 | Tether to an egg; CC-break removes it | derived; reference |
| Ersoth | Foul Scourge | **56983** → 57000-57004 (circle r5, Blind) | circles r5 | Random blinding circles | derived; reference |
| Ersoth | Defilement | **57151** → 57152-57156 (circle r3, 15s, Snare) / 66634 | circles r3 | Damaging circles left behind | derived; reference |
| Ersoth | MegaCast: Devitalize / Deprivation (Subdue) | **60349** (20s channel), 60374; Deprivation 71457/73006 (Subdue), 73017-73021 (patterns of circles r5.5 at 5-44 m) | patterns | Midphase: disarm circles, **10 interrupt armor** (regenerates fast) | derived; reference |
| shared | Moment of Opportunity | 59741/59756 (Vulnerability) | - | Successful midphase: every boss gets a MoO | derived; reference |
| end | Impending Demise (closing ring) | 58494 (circle r125), 58493 … 58476 (rings 10-125 … 110-125; 180s channels) | 12 nested rings | "Room Event - Circles": after two bosses die, a lethal ring closes in | derived; reference |
| end | Proximity Mines | 58480-58539 (Explosion circle r12) | circle r12 | Random exploding orbs | derived; reference |
| end | Bio-Phage Cannon | 58560 (rotate), 58563 (cone r120, 15°, 180s) | cone | Rotating room cannon | derived |

- **Phases:**
  - Normal phase (60s), then a midphase by one boss (29.5s): interrupt, damage or solve it. Success gives a MoO on every boss. Repeat.
  - After two deaths, the end phase adds the closing ring and mines.

  **reference + derived**
- **Enrage:** Impending Demise is the hard enrage. The ring steps inward 10 m per step across 12 steps. **Guess:** about 15s per step, so ~3 min from the start of the end phase.
- **Challenge:** "Preemptive Strike": no boss finishes Gathering Energy (objective 2501). **derived**
- **Implementation notes:**
  - One god unit (53608) holds the roster (4 of 5, seeded weekly), the midphase rotation and the shared timers.
  - Equalize sets every live boss's HP to the mean.
  - Each boss has its own AI script built from its role spells.
  - Patch 02/10/2015: killing the midphase caster doesn't stop future midphases.

### 6. Dreadphage Ohmna (e415)

- **Creatures:**
  - Boss **49395** (Raid Prime 20, tier 9, est. 17.3M; wiki **24,500,000**).
  - Ravenous Maw of the Dreadphage **62881** (the P3 "mini-Ohmnas").
  - Tentacle of Ohmna 49684, Ohmna's Tentacle 54609 (Body Slam tether).
  - Phageborn Plasma Leech 49695 and 50230 (power-core tentacle).
  - Genetic Mutation adds 49503 (Stemdragon), 50841 (Snoglug), 50842 (Rootbrute), 50843 (Terminite), 50844 (Steamglider).
  - Centre Platform 49502 / hitbox 49506; Body Slam unit 49400.

  **derived**; reference: https://wildstar.fandom.com/wiki/Dreadphage_Ohmna
- **Spawn:** objective 415, WorldLocation2 **39577** (2793.2, -446.4, -119.6), Bio-Phage Containment Pools. Corner Prey (60934) teleports to 43036 (2793.2, -449.9, -119.6). **derived**
- **Power cores** (meters 2157-2160, 100 each; "Power Cycle" 2295):
  - Anchors 39607 (2879.5, -447.4, -112.0) E, 39608 (2792.5, -446.7, -199.3) N, 39609 (2707.2, -447.4, -111.3) W, 39610 (2792.8, -447.0, -28.4) S. They sit ~85 m from the centre. **derived**
  - Which compass label goes with which anchor is a **guess** (assuming -Z = north).
  - Sixteen more anchors (39396-39403, 42316-42319, 46459-46461, 43320) form a grid around the centre at y -450. **Guess:** platform tiles and Body Slam targets.
- **Platform:** central hex platforms break under Body Slam. The floor is bio-phage. **reference**

| Ability | Spell4 | Telegraph (derived) | Timing / phase | Notes | Label |
|---|---|---|---|---|---|
| Body Slam | **47359** (cast 3s; two cones 5-40, 30°); platform tentacles 48035 (cast 3.5s); final phase **72662/75717** (cone 25-150 30° plus circle r8) | cones | ×3 in sequence (P1) | Destroys a platform tile; much bigger in the final phase | derived; reference |
| Erupt | **47361** (cast 2s; circle r12 plus 3 cones r33 100° at 180/300/60°), 59764 (cast 4s, r12), **72661** (r30), 72701 (r8) | circle plus cones = everything except **3 safe lanes** (tank line, ±120°) | next "pillar" 32s after a cast | Knock-up into the goo | derived; reference (RaidCore draws 25 m lines at 0/120/240°) |
| Genetic Torrent | **47364** base (cast 4s) → **47441** damage (12s channel; rect 10 x 50, circle r12, rect 15 x 120, circle r18, **ring 70-130**), rotates 50049 CCW / 50050 CW; final 72663 → 72709 (120s channel); knockback 48148 | rotating beam | every **60s**, **40s** in the final phase | Rotating laser in a random direction | derived; reference (RaidCore) |
| Devour | **60925** (cast 5s; Ability Restriction) | - | - | Eats the tank; **4 interrupt armor**. Not in the final phase. | derived; reference |
| Ravage | 59632 (cast 0.2s; cone 5-35, 30°; Knockback), 59663 | cone | - | Tank cone (**guess**: the threat-reset hit) | derived |
| Corner Prey | 60933 / 60934 (tether, teleport to centre) | - | - | - | derived |
| Threat reset | (datachron) "Dreadphage Ohmna is bored with <player>!" | - | ~42-45s | Tank swap | reference (RaidCore) |
| Bio-Phage | 47671, 59577-59580; debuff **59981** Bio-Phage Corruption | - | standing in goo | Infinite stacks (35s): +2% damage taken, −1% HP, ~2.8k/s. One instance at a time since 07/31/2014. | derived; reference |
| Sap Power | 47745 (30s channel) | - | leeches on cores | Leeches drain the power cores. "A plasma leech begins draining" every ~25s. | derived; reference |
| Strain Spit / Stinging Strain Spit | 47499 (auto), 61022, 48372 | - | leeches, tentacles | Daze removed on 07/31/2014 | derived; reference |
| Genetic Spew | 58817 (cast 5s, cone r30, 20°), 58820 interrupted | cone | P2 platform tentacles | Interrupt and kill the tentacle | derived; reference |
| Gene Splice | 47494 → 47487 heal / 47948 AE | - | submerge interphase | **guess**: she eats arriving Genetic Mutations and heals | derived |
| Invulnerability | 47975 | - | submerge | - | derived |
| Spawn Tentacle | 72707 / 75722 | - | P3 / final | Tentacle at a player's position | derived |
| Might of the Dreadphage | **72641** (Scale, UnitPropertyModifier) | - | final phase | Ohmna triples in size | derived; reference |
| Moment of Opportunity | 47887 | - | - | - | derived |

- **Phases:**
  1. **100-50%:** rotation Body Slam ×3 → Torrent → tank swap → Devour or Erupt ×3 → tank swap → … Add interphases ("Dreadphage Ohmna submerges"): Genetic Mutations walk in from 4 corners and she eats any that arrive. Leeches drain the cores.
  2. **50%:** tentacles ("The Archives tremble…"), about every 20s.
  3. **~15%:** three Ravenous Maws (62881) at N/SE/SW, using her abilities. About every 40s they vanish and she casts Torrent.
  4. **Final:** Might of the Dreadphage (×3 size), giant Torrent (clockwise) and Body Slam.

  Thresholds: RaidCore warns at 52/20/17%; the guides say 50% and 15%. **reference**
- **Enrage:** none published. **Guess:** draining any core fully (challenge "Power Conservation", objective 2502) is the fail condition, plus a soft enrage from goo stacks.
- **Implementation notes:**
  - Four core meters (public-event objective type 21, count 100) drained by leech units. **Guess** at the wipe: a core at 0 wipes or empowers her.
  - Platform tiles are entities removed by Body Slam.
  - Phase changes at HP thresholds; the god-unit pattern isn't needed (Ohmna is the controller).

## Minibosses and event rooms

All Raid Prime 20, tier 7 (est. 15.2M HP), from Creature2 (**derived**).
Mechanics are **reference**:
- Origination GA minibosses guide (archive)
- https://github.com/olbat/ws-strategies/blob/master/ga/mini_bosses_1.md and mini_bosses_2.md
- patch notes

| Miniboss / room | Ids | Anchor (derived) | Key abilities (Spell4, derived) | Mechanics (reference) |
|---|---|---|---|---|
| Hideously Malformed Mutant (Act 1) | 56178; Uncontrolled Cellular Growth 56183 | 43493 (-1097.9, -95.1, -126.4) r70 | Cancerous Breeding 62657-62659, Mitosis 62732, **Genetic Consumption 62733** (cast 3s), Cellular Leech 62936 (circle r2.5) | Spawns squirgs that buff him if eaten; interrupt Genetic Consumption. Skippable. |
| Gravitron Operator (Act 1) | 56184; Gravitron 56163; Anti-Gravity Bubble 56173 | 43421 (170.0, -83.2, -123.1) r70 | Gravity Spike 62731/62709 (circle r5), **Gravity Swell 62736** (circle r35, pull, snare), Gravity Crush 62652 (ring 10-150, cast 6s), **Gravity Flux 70448**, Gravity Reversal 70439/62617 (circle r150), Anti-Gravity Bubble 69770 (circle r8), Safe Fall 70434 | Gravity Spike: stand still while others move away. Every 25%: the raid is set to 1 HP and launched (Flux); land in the safe zone. The two sources swap the Swell/Flux names; patch 07/01/2014 supports Flux = launch. |
| Fetid Miscreation (Act 1; unlocks Act 2) | 56377 | 43348 (-464.2, -93.4, -490.1) | Molecular Surge 62940 / Deformation 62943, Ravage 62950/62946 (circle r7), **Genetic Decomposition 62947** (cast 20s, interrupt armor 63086) | Purge stacks, interrupt Decomposition, Ravage AoEs |
| Genetic Monstrosity (Act 1) | 54968; Pustule 54970; Radiation Bath 54973 and Terminal 54972 | 43289 (-463.6, -77.5, -124.8) r80 | Foul Rupture 61341 (circle r7), Putrid Slime 61342, Repulsive Cultivation 61357, **Radiation Bath 61378** (circle r12), Activating 67475 | Kite under the "shower"; a player clicks the terminal for a MoO |
| Phagetech Guardian C-148 (E) / C-432 (W) | 54785 / 54787; probes 54893, 55047; lasers 55063 | 44836 (3078.2, -339.9, -120.9) / 44837 (2507.2, -339.9, -122.1) | Hookshot 61418 → **Eradicate 61419** (cone), Genetic Overload 61273/61321/61409 (+ interrupt armor 62925), Banish 61227 (to 43219/43220), Extermination Beam 61494-62874, Maintenance Protocol 61399/61465, Chain Lightning 61431 | Pillars blow left, right, then both; interrupt the double. Anyone hit is banished upstairs to the laser room. |
| Malfunctioning Battery (NW) | 56174; Magnetized Cell 56210 | 43639 (2624.7, -330.8, -376.7) | Over-Charge 62637, Re-Charge 62638, Resistor-Charge 62640, **Alter Polarity 62641-62643** (cast 16s), Power Siphon 70241, Voltage Storm 62683, Thermodynamic Discharge 70225 | "Pokemon" phases (blue, red, green); interrupt each Alter Polarity |
| Malfunctioning Piston (NE) | 56106 | 43640 (2962.0, -330.8, -376.5) | Lockdown 62552 (circle r15, Tether), Electrical Current 62554, Dash 62556 (rect), Friction Shielding 62563, Shear Casing 62568 (cast 10.2s), Burst Gasket 62614 | CC-break and interrupt |
| Malfunctioning Dynamo (SW) | 54935; Charge Unit 54966; Live Wire 54995; Spark 56273 | 43642 (2624.8, -330.8, 135.0) | Static Shock 70111/61330, Static Discharge 61340, Live Wire 61386-61389, Overdrive 61385, Critical Mass 61449 (circle r100), Arc Thrower 62890 | Tanks collect Static Shock; interrupt before the 4th circle |
| Malfunctioning Gear (SE) | 55066; Leaked Coolant 56085 | 43641 (2962.0, -330.8, 134.4) | **Repeat 61496** (cast 10s, 4 interrupt armor), Corrosive Fluid 70948/62515, Leaking Coolant 62521-62897 | Interrupt Repeat; tanks soak Corrosive Fluid |
| Corrupted Beasts (SW event, "Junkyard Dogs") | 56125; Shield Generators 56120/56304; god unit 60355 | 43481 (2324.8, -340.2, 191.5) | Bestial Scourge 62626/62627, Aberrant Bite 62635, Suppressed 62553 | 7 beasts break out. Challenge "Who Let the Dogs Out?" (kill 7 within 10s; objective 2492, timer 10000ms). |
| Archive Defense Systems (S event) | 56095 | 43407 (2792.7, -339.9, -722.1); 6 orbit points 43367-43372 | Security Defense Beam 62584/62611 | Orbiting beams. Challenge "Death from Above". |
| Paragons of Symbiosis (NW event) | Ultimate Symbiote 56185; god unit 56211 | 43482 (2324.2, -340.2, -433.8) | Lights Out 62693-62698 (Blind), **Reverberating Shockwave 62682** (circle r200, cast 3.5s), Symbiotic Shockwave 62706 | Fight in the dark. Challenge "Alone in the Dark". |
| Eldan Centrifuge (NE event) | Nanite Infused Defender 56169; Nanite Distribution Construct 56170 | 43479 (3257.9, -340.2, -431.0) | Nanite Empowerment 62634/70288 (circle r6), Nanite Infection 62654 | Challenge "Venn Diagram of Power" (stand in 3 overlapping fields) |
| Nanite-Filled Room (SE event) | Techno-Phage Nanite Cloud 56225 | 43480 (3263.6, -339.9, 191.8) | Nanite Injection 62718/62729, Nanite Expulsion 62719 (circle r10) | Challenge "Ah! That's the Stuff!" |

## Trash

28 `[GA] Trash` creatures, plus 88 trash abilities in the JSON (**derived**).
Packs (**reference**: https://github.com/olbat/ws-strategies/blob/master/ga/trashs_1.md):

- **Phageborn "Four Horsemen" pack (Pack #6):** Conquering 55040, Wartorn 55041, Plaguebearer 55042, Deathdealer 55043.
  - Abilities: Raging Rush 61467, Repulsive Recharge 61471 (interrupt), Pack Instincts 61463, Predatory/Protective Pack Instinct 61461/61462, Festering Taint 62881 on death.
  - Repulsive Recharge heals its caster and must be interrupted. The Plaguebearer and the Wartorn cast it (**reference**: https://pastebin.com/PAJ1h2sZ lists the abilities of each creature); the client names the spell only for the pack.
  - Kill order: Plaguebearer, Wartorn, Conquering, Deathdealer. Keep Deathdealer and Conquering apart.
- **Plague Breeder 52987:** Empowering Corruption 56544 (interrupt armor +1 per kick), Vile Reproduction 61201/69851, Thickening Skin 69873, Vile Backlash 69877.
- **Corrupted Experimental Abomination ×2, 54957 (Pack #5):** Genetic Enhancement 61327/61334, Furious Frenzy 61375, Abominable Crash 61381. Tank them 10-15 m apart.
- **Genetic Symbiote ×2, 53020:** Symbiotic Shockwave 56926, Symbiotic Link 62942, Symbiotic Reconstruction 56619. They must die within ~10s of each other.
  - **Not implemented:** the revive. Symbiotic Reconstruction is a 10s cast that restores half of the caster's own health, and the client's note on it calls it a resurrection (**derived**), so it most likely brings back a Symbiote that fell while the other lives. No source describes how that ran, so the Symbiotes don't cast it and can be killed one at a time.
- **Genetic Abomination family:** 53010, 52986 Bloated, 53017 Deficient. Mitosis 56543/56548, Burrow 56579. Genetic Reject 52985 adds.
- **Abhorrent Stalker 55052:** Entangle 61474 (tether to Web Spire 56113), Ambush 61477, Stalker's Prey 62909.
- **Pulsing Plague Dripper 55053:** Corruption Globule 61460.
- **Act 2:**
  - Volatile Phageborn Mauler 54766: Volatile Makeup 62955/61200, Adrenal Advantage 61204, Expel 62929.
  - Elder Phageborn Vilecaster 54771 and Deathspeaker 55036: Bile Expulsion 61210, Putrefy 61226, Death Spike 61415.
  - Phageborn Brute 54792 and Darksoul 55050: Stomp 61255, Beatdown 61261, Demolish 61403, Emanating Evil 61484.
  - Darkblade 55022: Castigate 61404, Insidious Slash 61405.
  - Crawler 54881: Maim 61283, Infect Essence 70342.
  - Phageborn Colossus 55065 (Pack #7): Volatile Cyst 62524, Colossal Crush 62561.
  - Techno-Phage Pylon 56473: Techno-Phage Binding 63083.

## Loot notes

- Loot tables are not in client data. Per-boss drops lived on jabbithole (`jabbithole.com/npcs/<name>-148|149`), which is offline; archive copies exist (Open questions).
- From the patches:
  - Legendary accessories can replace class tokens in challenge modes (03/17/2015).
  - Gadgets were buffed and GA no longer pulls from world loot tables (05/05/2015).
  - Prime 1 lockboxes and armor imprints (11/01/2017).

  **reference**
- Housing decor creature 72449 "Dreadphage Ohmna Simulacrum" exists. Warplot boss versions of Ohmna (60269/60271, tentacles 60283/60284) reuse the model. **derived**

## Build status (2026-10-12)

Built from this doc (`docs/research/2026-10-12-genetic-archives.md`):
`Scripts.GeneticArchives` (map 1462) and the encounter modules
`GeneticArchives.ExperimentX89 / Kuralak / PhagetechPrototypes / PhageMaw /
PhagebornConvergence / DreadphageOhmna` with the `script` blocks of
`genetic-archives.json` (written by `tools/research/genetic_archives.py`);
tuned with the encounter simulator
(`docs/community/test-reports/genetic-archives-sim-2026-10-12.md`).

| Encounter | Level | Built | Not built |
|---|---|---|---|
| Entry, lockout, event | 1 | panel 59199 (Western Grimvault, nf-worlddb position), start WL 24083 (guess), event 159 (Act 1 -> seal -> Ohmna), weekly lockout of every boss and miniboss, Act 2 teleporter (59792) on the Fetid's death, the Ohmna seal, exit portal 54969, challenges | the 2-of-4 weekly event rooms (all open), the Caretaker attunement |
| Experiment X-89 | 3 | 61-platform floor (47469's footprint), Shockwave / Globule / Strain Bomb destroying platforms, falls, Mighty Leap, Shout, bridge, Spew, platform AE, Skywalker | the real platform positions (map props); Spew's rotation |
| Kuralak the Defiler | 3 | ten pillars, Tainted Ventilation, two Vanishes with Swirling Corruption and the interrupt, phase 2 at 70 %, Outbreak, Chromosome Corruption, DNA Siphon window, eggs 1-2-4-8 with cocoons, 16-egg enrage, Vileness, Deadly Dance | the lasers' spin; pillar contamination; the outer pillars' real places |
| Phagetech Prototypes | 3 (simulator) | rotation (Commander, Augmentor at 20 s, a swap every 60 s), openers (Uplink, Singularity + Event Horizon, Catalyst Nodes), kits, Forced Production + Production Halted, Destructobots, berserk 585 s, shut-down at 3 % | the phase realm (ChangePhase), Malicious Uplink's pairing, Defensive Translocation's swap |
| Phage Maw | 3 (simulator) | the shielded pull (18 batteries, 3 generators, by walking), landing, ground phase with bomb waves 20/49/78 s and the 104 s detonation, air phase with rockets, Crater and the shield, Clear The Air | the action-bar throw, harpoon terminals, Moment of Opportunity after landing |
| Phageborn Convergence | 3 (simulator) | god unit, weekly roster 4 of 5, role kits, midphases (teleport, MegaCast with interrupt armor 20 / 10, pods, incubators, Vratorg's damage check), MoO or raid damage, Equalize, Impending Demise rings, Proximity Mines, Preemptive Strike; the four bosses at 2,500,000 each (6:13, no deaths) | the Bio-Phage Cannon, the role auras' exact effects, Fester Bomb tethers, Noxspitters |
| Dreadphage Ohmna | 2 | rotation (Body Slam x3, Torrent, Erupt, Devour IA 4, the bored tank swap), four cores drained by leeches, two submerges with Genetic Mutations, tentacles from 50 %, three Maws at 17 %, final phase at 8 %, Power Conservation | platform tiles broken by Body Slam and the goo under them, Corner Prey |
| Minibosses (10) | 1 | kits on timers, Gravitron's Flux at 75/50/25 %, interrupt armor on the must-interrupt casts, tuning | squirgs, landing zones, the Guardians' banish room and pillars, polarity colours, coolant puddles |
| Trash (28 kits), event rooms (5) | 1 | kits from the Spell4 rows naming each creature, 12 packs, room units, kill credit | places from a capture, pack behaviours (Symbiote link, Four Horsemen instincts) |

**Chosen values** are in `docs/design/designed-values.md` ("Genetic Archives
(raid, Levels 1-3)").

**Timings.** The retail evidence for this raid's timings is RaidCore's timers
(Kuralak's Vanish 47 s, DNA Siphon 37/88 s, Cultivate 73/66 s, Outbreak 15/45 s;
the Prototypes' 20/60 s rotation and 585 s berserk; Phage Maw's bomb waves
20/49/78/104 s; the Convergence's midphases 87/60/29.5 s and Equalize 31.5/37 s;
Ohmna's Torrent 60/40 s), which the scripts use as they are. No guide gives the
other cooldowns or a kill time; the simulator's kill times are compared with
the enrages (the 16-egg wipe, the berserk, the floor).

## Open questions

1. **X-89 hex layout.** We have no platform positions. Options:
   - parse the GA map props from `ClientData_listing.txt` map folders (`Map\GeneticArchives`);
   - a client prop or terrain extractor;
   - generate a grid and tune it.
2. **Ability cadences** for X-89, Phage Maw ground abilities, Ohmna's Body Slam and Erupt spacing, and most Convergence role spells. Only the RaidCore timers listed above are known.
3. **Enrage timers** except the Prototypes berserk (585s) and the Kuralak 16-egg wipe.
4. **Exact entrance coordinates** of the GA access panel (59199) in Western Grimvault.
5. **Archived jabbithole NPC pages** (2014-16) for full spell lists, tooltips and drops: `web.archive.org/web/<ts>id_/http://www.jabbithole.com/npcs/<boss>-148`. Not fetched yet; the archive rate-limits.
6. **Shared HP for the Prototypes**: confirm it, and find the mechanism.
7. **Whether the client has a hard mode for GA.** No `[GA]` hard-mode spells were seen; challenges are objective-based.
