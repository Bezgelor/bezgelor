# King Plush, Zoetic, Tower-Engineer Renhakul and Sulak the Xenophage to Level 2; all four checked (2026-10-13)

Wave E, master plan section 11: the last four open-world bosses of the "[GROUP 20+]" public events built from
**playable** (Level 1: the spawn place, the summon and respawn rules, real abilities, phases, enrage, loot and event
credit) to **faithful** (Level 2: every documented mechanic, with timers from the tables and guides). The earlier
batches (Metal Maw, Metal Maw Prime, Scorchwing, Dreamspore: `docs/research/2026-10-13-world-bosses-level-2.md`;
Gargantua, Grendelus, King Honeygrave, Mechathorn and the retired Doomthorn: `-2b.md`) and the shared pieces are the
template: the `WorldBoss` map script for the lifecycle, the generic encounter runner plus an encounter module for the
mechanics, `Scripts.BossKit` for the timed ground zones, the public event tracker and its rewards, the summon, arrival
and countdown flow, addressed signals (`world_boss.default_in_world`) and `on_cast_completed` for "the bar ran out" (#287).
The target is the **final live game** (the Reloaded build of 2015-09-29 and what followed, to the 2018 shutdown); sources
of an older era are labelled with it.

Labels as everywhere (docs/design/provenance.md): **derived** (the client's tables), **reference** (the public record),
**guess**, **designed** (our choice, listed in `docs/design/designed-values.md`, "World bosses: Level 2 (King Plush, ...)").

## Level reached

| Boss | Level | Why |
|---|---|---|
| King Plush | 2 | Windbreak's chain on the tables' timeline (wind 15 s, Vulnerable 7 s, the Foul Wind), Foul Weather, Whirlwind Uppercut, King Crusher; Level 3 needs the simulator (#278) and the jump (#274) |
| Zoetic | 2 | Flash Flood, Raging Storms with tornados, Thunderclap, Nature's Fury (Conduction and Rampant Growth), the Mossy Guardians and Natural Might |
| Tower-Engineer Renhakul | 2 | the machine cycle (Power Crystal, Glacial Wall, elementals and their amplification, Moment of Opportunity), Icy Veins, Icy Headwinds, Flash Freeze and its Ice Sheets; the cycle itself is read from tooltips (guess) |
| Sulak the Xenophage | 2 | Triple Leap Stomp, Corruption Eruption and its blasts, Sustained Life Drain, Call of the Mutated (Bursters, Binders), the Mutated Ship Captain, Captain's Orders, Mutagenic Resurrection; no source for the fight survives (guess) |

**The retirement check, as for Doomthorn:** each of the four was checked against the final game's tables for a fight:
King Plush has ten `[WB] Galeras - King Plush` Spell4 rows, Creature2 71731 (Raid Prime, level 50) and PublicEvent 847;
Zoetic 46 `[WB] Wilderrun - Zoetic` rows, Creature2 43506 and PublicEvent 491; Renhakul 25 `(Zone Boss) Tower-Engineer` rows
(the earlier search for "Renhakul" found none because the rows do not carry his name), Creature2 70445 and PublicEvent 870;
Sulak 19 `Sulak - Strain Mauler` rows (ids 84090 to 84393 in the data, and the autos 84073 and 84074, the newest kit of the world bosses), Creature2 44661 and PublicEvent
641. **None is retired**; no retired-style corpse row (description "Retired ...") exists for any of them. A data test per
boss holds the kit to it (`king_plush_test.exs`, `zoetic_test.exs`, `renhakul_test.exs`, `sulak_test.exs`: "the data").

## Evidence

| Source | Era | What it gave |
|---|---|---|
| Client tables (`world-bosses.json`, the final build) | final | Every Spell4 row of the four kits with cast times, channels, cooldowns, telegraphs and effect chains (with their delays); the Creature2 rows of the bosses and their adds; PublicEvent 847 / 491 / 870 / 641 and their objectives (Renhakul's 5144 is five minutes and his kill objective 5120 is of type 1); the anchors; the Data Cache; the yells (Creature2ActionText 1128 and 1135); the tooltips of Renhakul's machine rows ("The machine is powering up for something. Droplets of water begin forming ...", "Channeling magic into the Condensation Matrix causing Engineered Elementals to form periodically.", "Immune to all damage.") and the localized texts "The Engineered Harmonic Stabilizer begins feeding power to the Tower-Engineer's machines!", "The Tower-Engineer is healing by draining the life from an elemental!", "The Mutated Ship Captain has emerged! All nearby Mutated Crew attacks inflict more damage!", "Looks like that Sulak thing done came outa its cave again ..." and the Plague Prevention Team quest |
| Reloaded patch notes, 2015-09-29 (archived Fandom) | final | King Plush: "There is now a swank dust devil in Galeras potentially leading to a showdown with a deadly plushie-obsessed Murgh"; Zoetic: "The wildlife around the entrance to Sanctuary of the Sword Maiden is now five-man group content. Zoetic's Primal Sacrifices are no longer required to spawn him. Encounter has been updated and he is now always level 50."; "Most of the large scale 20-man bosses on Nexus now have a system in place that allows players to force spawn them"; "World bosses will now properly grant players world boss achievements" |
| Patch notes 2014-09-11 (archived Fandom), 2015-10-21 and 2015-12-09, official post 2015-11-12 | launch / final | "Monster Hunter" tracks Zoetic among eight bosses; no closed tagging, reward bags for everyone who takes part; two minute spawn delay for all world bosses; balanced for 20; back after one to two days |
| Patch notes 2016-05-04 and 2016-06-07 (cited by the earlier research doc; not in the archive cache) | final | Renhakul: "master architect of Shiverskull Tower", a "World Boss Cache" on his kill, 40 free Progenitor Access Particles in the Boss Hunter event |
| Dulfy, world boss attunement guide 2014-07-24 (archived) | launch | Zoetic: no map icon, "kill all of the mobs in that spawn area" (a circle of stone mobs) to spawn him, "often bugs out" |
| Archived Jabbithole NPC pages (cache outside the repository): `zoetic-26` (Drop 5, level 40, 5,760,045 health; Lightning Strike, Raging Storms, Flash Flood x6, Noxious Ground, Rusting Grasp, Swat, Pound, Shocking Explosion, Shocking Strike, Conductive Water), `zoetic-78` (Illium homonym), `primal-sacrifice-26` (the twelve stone sacrifices: 891.8k life, interrupt armor 2, "Purpose: Kill for Progenitor Access Particles"), `mossy-guardian-26`, `infested-root-26`, `infused-rootbrute-26` | Drop 3 to 6 (older) | what the launch kit and the pre-Reloaded spawn were; no page for King Plush, Renhakul or Sulak |
| Gaiscioch world boss thread | final | King Plush: "jump before his air attack lands"; Zoetic: "the hardest world boss, often skipped" |
| The ground truth fact store (`tools/ground_truth/query.py`) | | `creature 71731 / 43506 / 70445 / 44661`: no fact; `guide Plush / Zoetic / Renhakul / Sulak / Xenophage`: nothing |
| NexusForever world database | final | no capture of Galeras' kingdom, Arcterra's Winterbone Woods or the Empyreal's Last Voyage; the twelve Primal Sacrifices of Zoetic's old fight |

The final-era Spell4 kits differ from the launch lists (Zoetic's Noxious Ground, Rusting Grasp, Shocking Strike are not
in the final tables; Overgrowth, Thunderclap, Nature's Fury, Natural Might are not on the Drop 5 page). The tables are
the authority for the final game; the older lists confirm only that a name existed.

What no source gives for any of the four: an ability cadence, a phase threshold, an enrage, a kill time, the loot table.
**No guide, post or video description states a kill time**, so the kill time of a 20-player group is a guess everywhere.
For **Sulak and Renhakul no description of the fight at all survives**; how the pieces of their kits fit is read from
names, tooltips and three texts and is labelled guess.

## Level 1 for each boss

| | King Plush | Zoetic | Renhakul | Sulak |
|---|---|---|---|---|
| Event, world | 847, 51 (Eastern, with Kraggar, Metal Maw Prime and Grendelus) | 491, 22 (Western, with Metal Maw, Dreamspore and King Honeygrave) | 870, 3335 (Arcterra) | 641, 1068 (Halon Ring) |
| Anchor (WorldLocation2) | 50698 (6886.0, -552.2, -2415.7) | 40639 (1092.6, -699.0, -3605.4) | 51106 (-914.6, -844.6, 169.2) | 47442 (-13027.4, -40.7, -5096.2) |
| Level, health | 50, 16,781,287 | 50, 16,781,287 | 50, 13,215,140 | 50, 9,659,956 |
| Summon | GM `!script signal summon king-plush` (Eastern has four: name him), portal trigger (Kraggar answers a signal naming no boss), natural timer 24 to 48 h (reference), Data Cache not built (#181) | `... zoetic` (Dreamspore answers an unnamed signal) | `... tower-engineer-renhakul` | `... sulak` |
| Wait before he arrives | countdown 5029 (120 s), kill objective 4991 | countdown 5036 "reforming" (120 s), 2176 | countdown 5144 (**300 s**), kill objective 5120 (**type 1**) | countdown 5257 (120 s), 3191 |
| Abilities | 4 spells and the autos | 5 spells and the auto | 3 spells (and the module's cycle) | 5 spells and the autos |
| Phases, enrage | one, none documented | one, none documented | one, none documented | one; the captain comes at 50% (guess) |
| Loot, credit | generic Raid Prime table; the event ends in success with the tracker, history rows and reward bags for everyone who took part | same | same | same |

## What Level 2 added

Shared pieces (this batch):

* **`delay_proxies`** (a script flag, `Spell.Caster`, `Spell.Unit`, `Zone.Instance`): the tables give King Plush's Windbreak
  a Proxy to Moment of Opportunity with a **15 s delay**; the pipeline cast every Proxy at once, so the Vulnerable window and
  A Foul Wind Blows came in the first seconds of the wind (the safe wedge behind him was gassed at 2 s). A creature that opts
  in has its delayed Proxies cast after the delay (`{:delayed_cast, ms, request}`); only King Plush opts in, because the
  earlier modules sequence such chains themselves (#303 for the rest). Since #303 every creature waits and the flag is gone.
* **Renhakul's two table differences**: his kill objective 5120 is of type 1 ("Kill ..."), the others type 0 ("Defeat ..."),
  and his arrival countdown is 300 s; `EncounterSpec.world_boss/3` takes either type, `lifecycle(.., countdown_ms=300000)`
  writes the five minutes, `wb_scripts_events.py` the matching event definition.
* `Scripts.BossKit.hurt_all/4` (a raid-wide hit except the units the spell already hit) and `aimed/3` (the player a cast was aimed at).
* Public event definitions for 491, 847, 870, 641 (`public_event_definitions.json`, written by `wb_scripts_events.py`).
* `tools/research/wb_scripts.py` writes the four new script blocks next to the other eight; `gen_wb.py` now matches Renhakul's rows
  (`(Zone Boss) Tower-Engineer`) and lists the helper creatures of Renhakul and Sulak.

### King Plush (`Scripts.KingPlush`)

| Ability | First | Every | Cast | What it does |
|---|---|---|---|---|
| Whirlwind Uppercut 82467 | 10 s | 20 s | 0.7 s | 7 m circle round the target: damage, knock up, threat change |
| Foul Weather 82456 | 15 s | 40 s | 2.5 s | a 7 m lightning circle under a player from a hazard unit, magic damage and a push; three strikes five seconds apart (Lightning Base 82462 ticks every 5 s) |
| Windbreak 82568 | 30 s | 75 s | 16 s | Blocking 82453: a 60 m, 300 degree cone, damage every 0.5 s for 15 s (stand in the 60 degrees behind him); 15 s after the start Moment of Opportunity 82488 (Vulnerable, 7 s) and A Foul Wind Blows 82475 (a cone behind him, 2 s cast, a damage-over-time and a disorient) |
| King Crusher 82499 | 50 s | 90 s | 14 s | when the bar runs out everyone its spell did not hit takes 5.0 x assault power (physical); the "air attack" (Gaiscioch) that players jump (#274) |

### Zoetic (`Scripts.Zoetic`)

| Ability | First | Every | Cast | What it does |
|---|---|---|---|---|
| Flash Flood 48128 | 20 s | 55 s | 3.0 s | a 12 m centre circle and a 50 to 65 m ring, twelve wave cones (75 degrees, 12 m, 30 degrees apart) for 10 s, knockback, technology damage every 1.5 s, Shock Wave after |
| Raging Storms 69713 | 45 s | 100 s | 3.0 s + 30 s | a 100 m channel of physical damage; a Tornado (59000) near a player every 5 s: 4 m, 1.0 x support power a second, 10 s |
| Thunderclap 82518 | 25 s | 40 s | 3.5 s | the whole group takes 2.0 x support power (magic) when the bar runs out |
| Conduction 82551 | 12 s | 30 s | 4.0 s | a 4 m circle under a player, then a Conductive Basin 82700 for 10 s: stun 4 s, burns every second |
| Rampant Growth 82684 | 27 s | 30 s | 4.0 s | three 5.5 x 15 m strips 120 degrees apart, then Hungering Roots 82698 for 10 s, magic damage every 2 s |
| Mossy Guardians 59029 | 40 s | 120 s | | two come (up to four); each casts Natural Might 69490 on him (6.5 s cast, channel up to 120 s) |

### Tower-Engineer Renhakul (`Scripts.Renhakul`)

| Ability | First | Every | Cast | What it does |
|---|---|---|---|---|
| Icy Headwinds 80234 | 15 s | 35 s | 3 s warning | three 8 x 30 m strips and a ring: magic damage, push, Ice Encrusted 82210 (10 s) |
| Multiple Flash Freeze 82355 | 25 s | **45 s** (its cooldown) | | three 7 m Ice Sheets under random players (1.2 s, 60 s, at most six): Ice Encrusted for whoever stands in one |
| Machines | 60 s | 150 s | | the Power Crystal 71814 appears 20 m from him; the Glacial Wall (immune) 93 s; an Engineered Elemental 70582 (level 45) every **9 s** (Coalescing Elemental's cooldown), at most six; after 60 s of charge they become Amplified Elementals 70584; the crystal's death ends the wall, clears the elementals and gives his Moment of Opportunity 80365 (Vulnerable, 15 s) |
| Icy Veins 81697 | 20 s | **30 s** (its cooldown), while an elemental lives | 8.5 s | when the bar runs out he drains one elemental and heals 4% of his health |

### Sulak the Xenophage (`Scripts.Sulak`)

| Ability | First | Every | Cast | What it does |
|---|---|---|---|---|
| Triple Leap Stomp 84334 | 15 s | 40 s | 2.3 s | a 10 m circle under a player: knockdown, damage; a Corrupting Wave (14 m, 60 degree cone) and three Noxious Waves |
| Corruption Eruption 84155 | 25 s | 50 s | | a 15 m circle under him (magic damage); 1.5 s later a 5 m blast of technology damage under every player (84157, hazard units) |
| Sustained Life Drain 84164 | 40 s | 70 s | 1 s + channel | a Transference channel on a player (stun 2 s): what it takes heals him |
| Call of the Mutated 84172 | 20 s | 60 s | | two Xenophage Bursters 73216 and two Binders 73227 (at most eight); a Mutant Bloom (84090, 8 s channel) every 16 s, a Binding (84102, root and 12 s of damage) every 24 s |
| Mutated Ship Captain 73249 | at 50% | | | emerges with the text; the crew hits 50% harder while he lives (Captain's Orders 84349); Pheromones 84291; killed, he rises once 6 s later with half his health (Mutagenic Resurrection 84393) |

## Tuning

Damage scale **0.4** for all four, health **untouched**. Basis: Kraggar is the same creature class (Raid Prime, level 50, tier 6) and
the encounter simulator tuned him to 0.4 for a group of about 20 (`docs/community/test-reports/kraggar-sim-2026-10-12.md`); the
official 2015 post says the bosses are balanced for 20. **These four have not been simulated** (#278): the number is Kraggar's,
labelled guess; the adds hit at 0.4 too. The kill time of a 20-player group is unknown. The numbers a zone test saw are against
level 50 test characters with 50 million health; they say the rule runs, not that the fight is balanced.

## Not built, with the reason

#273 (a warning before instant creature casts), #274 (the jump over King Crusher; the pushes of Flash Flood, Icy Headwinds and
Triple Leap Stomp), #278 (the simulator), #181 (the Data Cache summon). New leftovers: #299 (King Plush), #300 (Zoetic), #301
(Renhakul), #302 (Sulak), #303 (delayed Proxy effects of the other bosses). The stopping rule applies: the rest of what is missing
is guesswork or needs the client or a capture (the Dust Devil, the machines as props, the Empyreal wreck's crew, the cave).

## Tests

* `test/bezgelor_world/script/king_plush_test.exs`, `zoetic_test.exs`, `renhakul_test.exs`, `sulak_test.exs`: the data (and that
  each still has a fight in the final tables) and the registry bindings; the addressing of signals in the shared worlds (Eastern and
  Western now hold four bosses each); the lifecycle (summon, arrival at the anchor at level 50, the kill and the event; Renhakul's
  five minutes and type 1 kill objective); every mechanic above through a zone instance with players; the wipe (everything the fight
  spawned goes with the reset); and one test per boss that fires its telegraphed abilities and has the **client oracle** check
  every packet that reaches the players (spell starts and goes, creature spawns).
* King Plush's Windbreak is tested on the clock: the wind at once, the Vulnerable aura 82488 on the boss after the 16 s bar.
* `test/e2e/king_plush_session_test.exs`: five headless clients of different classes log in into King Plush's Kingdom (Galeras,
  world 51), group up, call him (`!script signal summon king-plush`), he arrives, the group pulls him and has him start Windbreak
  (the cone's aura appears), the group kills him; all five get the event's end packet and a history row (contribution above 0),
  the group the loot. Packets checked by the oracle (sampled).
* The earlier batches' tests changed in one line each: the sets of bosses bound to Western (four) and Eastern (four), the
  Honeygrave test's shared-world case (Zoetic joins), and `public_event_test`'s allowed worlds (1068 and 3335).

## Admin and observability

`/admin/scripts` shows each boss's map script (lifecycle phase) and encounter state: King Plush `windbreaks`, `crushes`; Zoetic
`zones` (tornados, basins, roots with their kind, position and end), `calls`, `might`; Renhakul `zones` (the Ice Sheets), `machine`
(`started`, `amplified`, `wall`), `cycles`; Sulak `calls`, `captain`, `risen`, `rez`. The Trigger hook drives `on_timer` /
`on_signal` / `on_cast_completed` (for example `:guardians`, `:might`, `{:tornado, 0}`, `:machines`, `:elemental`, `:amplify`,
`:crystal_check`, `:veins`, `:bloom`, `:binding`, `:captain_check`, `{:ability, n}`). GM: `!script signal summon | spawn_now |
despawn [boss]`, `!script damage <percent>`. Logs `[Script]`; events through `Bezgelor.Events.emit/2`: `encounter.engaged`, `.phase`,
`.defeated`, `.reset` (the runner's) and `encounter.mechanic` for each mechanic (King Plush: whirlwind_uppercut, foul_weather,
windbreak (cast, completed), king_crusher (cast, landed); Zoetic: flash_flood, raging_storms, thunderclap (cast, landed), conduction,
rampant_growth, tornado (set), mossy_guardians (called); Renhakul: icy_headwinds, multiple_flash_freeze, icy_veins (cast, drained,
starved), machines (started, amplified, crystal_destroyed), glacial_wall (expired), elemental (formed); Sulak: triple_leap_stomp,
corruption_eruption, sustained_life_drain, call_of_the_mutated, mutated_ship_captain (emerged), mutagenic_resurrection (risen));
`public_event.*` per player.

## Open questions (need the client or footage)

1. King Plush: how big is the Windbreak cone, is the 60 degree wedge behind him really safe, and what does King Crusher do (damage
   and push, or a jump)? Where is the Dust Devil?
2. Zoetic: do Conduction and Rampant Growth alternate, what do Storm Shield and the Tornado that finds a guardian do, and who
   sends the Mossy Guardians?
3. Renhakul: is the machine cycle what the tooltips suggest (the crystal ends the wall, the machines amplify), how often does it
   come, and how much does Icy Veins heal?
4. Sulak: where do the crew come from (the wreck's mobs?), when does the captain emerge, and what does Binding do to the player?
5. Kill time for 20: none has a published or simulated figure.
6. Interrupt armor: Zoetic (MoO 82753) and Renhakul (MoO 80365) have Moment of Opportunity rows, so they have armor in the
   retail game; the data has no value.

## Client test checklist

Tester: Exile Warrior "Tester"; GM commands on. `!character level 50` first. Each boss has its own place; use `!teleport
coordinates x y z world`. Solo is enough to see the mechanics; `!script damage <percent>` moves the fight along. Issue #304
("Client test: World bosses Level 2, third batch") has the same steps.

**King Plush** (Galeras, Eastern world 51): `!teleport coordinates 6886 -552 -2415 51`. `!script signal summon king-plush`.
1. The tracker "His Own Kingdom [GROUP 20+]" and the two minute countdown (`!script signal spawn_now` skips it); he appears at the anchor, level 50.
2. Whirlwind Uppercut (a circle round the target), Foul Weather (three lightning circles under players, five seconds apart).
3. Windbreak: a 16 s cast; a cone round him blows for 15 s (the 60 degrees behind him are safe); then he is Vulnerable for 7 s and breaks wind behind him.
4. King Crusher: a 14 s cast, everyone takes the slam.
5. Kill him (`!script damage 100`): the event ends in success with rewards and loot bags.

**Zoetic** (The Silent Clearing, Western world 22): `!teleport coordinates 1092 -699 -3605 22`. `!script signal summon zoetic`.
1. The tracker "Forgotten Trial of Tresayne [GROUP 20+]" and the countdown ("reforming"); level 50.
2. Flash Flood, Raging Storms (a tornado near you every 5 s), Thunderclap.
3. Conduction (a pool that stuns), Rampant Growth (three strips, then roots).
4. Two Mossy Guardians at 40 s (more every 120 s, up to four), each casting Natural Might on him; kill them and see if it stops.
5. Kill him: success.

**Tower-Engineer Renhakul** (Winterbone Woods, Arcterra world 3335): `!teleport coordinates -914 -844 169 3335`. `!script signal summon tower-engineer-renhakul`.
1. The tracker and a **five minute** countdown; he yells on the pull.
2. Icy Headwinds, Multiple Flash Freeze (sheets that take your footing).
3. After 60 s of fight: the Power Crystal appears, the text about the machines, he is immune, elementals form every 9 s and are amplified after 60 s. Kill the crystal (`!script damage 100` on it): the wall falls, he is Vulnerable for 15 s.
4. Icy Veins: heals when it ends if an elemental lives.
5. Kill him: success.

**Sulak the Xenophage** (Empyreal's Last Voyage, Halon Ring world 1068): `!teleport coordinates -13027 -40 -5096 1068`. `!script signal summon sulak`.
1. The tracker and the countdown; level 50.
2. Triple Leap Stomp, Corruption Eruption (a small blast under every player), Sustained Life Drain.
3. Call of the Mutated: Bursters and Binders (Mutant Bloom, Binding).
4. `!script damage 50`: the Mutated Ship Captain emerges; kill him and he rises once.
5. Kill him: success.

Issues: the client test #304, leftovers #299 to #303, #273, #274, #278, #181, #219 (footage).
