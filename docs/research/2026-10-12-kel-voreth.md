# Ruins of Kel Voreth to Level 2 (2026-10-12)

Wave E. The dungeon's research is `docs/dungeons/ruins-of-kel-voreth.md`; this
note is what was built from it, with the basis of each choice and a client
test checklist. Every placement, ability and number in the data carries a
label (derived from the client tables, reference from a public guide, guess)
and a basis; the choices are in `docs/design/designed-values.md` ("Ruins of
Kel Voreth").

## Level reached

| Part | Level | What stops it there |
|---|---|---|
| Entry (portal 33528 in Auroria, `!instance enter 1336`), start, exit portal 40771, no lockout, group instances | 1 | - |
| Spawns and trash (17 kits, 96 spawns, the optional objectives' creatures reach their counts) | 2 for kits, 1 for places | Places inside the areas are ring points (guess); no capture of the dungeon exists |
| Grond the Corpsemaker | 2 | Bloodburst (veteran fleas that are not caged split) not built; cage and arena geometry are guesses |
| Darkwitch Gurka (optional) | 2 | "Afflicted Ground" is mapped to Afflicted Soil (guess); her launch bug (interrupt freeze) is not reproduced on purpose |
| Slavemaster Drokk | 2 | the veteran's room-wide shockwave (phase 6) has no spell in the tables; Enslave's edge and unit places are guesses |
| Forgemaster Trogun | 2 | the sphere lanes and the blades' geometry are guesses; the outward blades of phase 3 are Exanite Shards on the boss |
| Loot (F5, Group Prime / Superior tiers) | 1 | no dungeon tables exist in the client |
| Medals (points: bronze / silver / gold, challenges, timer bonus) | 2 | thresholds are a guess; 846, 5178 and 5344 are not part of the medals (no evidence) |
| Adventure branches | n/a | the dungeon has none (the guides and the tables show no vote) |

## What the tables gave, and what they did not

Creature2 links to no spell, so a boss's kit is the Spell4 rows whose
developer text names the encounter (`e444 - Grond - ...`,
`Miniboss - e453 - Darkwitch Gurka - ...`, `e446 - Drokk - ...`,
`e449 - Forgemaster Trogun - ...`, `Trash - ...`). The `[DEPRECATE]` rows are not
used. Casts, cooldowns, telegraphs, coefficients, the interrupt armor spell of
Drokk (39292) and the Moment of Opportunity spells of Drokk (39290, 7 s
Vulnerability) and Trogun (51596, 3.5 s) are the spells' own. The guides give
the phases and the rotation; the cadence, first casts and geometry are ours.
The client texts "Grond has a nasty itch!", "Grond goes into a murderous frenzy!"
and "The air becomes charged with exanite!" are used. The lines of Creature2ActionText
736 (Drokk) and 737 (Trogun) are the client's to say ([creature-lines.md](../design/creature-lines.md)).

## Engine additions (small, additive)

`Script.EncounterSpec` / `Script.Encounter`: per-difficulty values
(`{"normal": a, "veteran": b}` anywhere in a block, and abilities or phases
limited to a difficulty); `burst` (a spell cast several times); abilities with
only actions; hazards on every player (`all_players`); `set_phase_after`;
`fixate`, `hurt`, `push` actions and spawn lists (`at`); `moo_spell` (the boss's
own Moment of Opportunity); `events: false` for trash. `Scripts.Expedition.phase_actions/3`
takes a difficulty. Built on what Stormtalon's Lair brought to main: `tuning`, the
`points` medal rule, `on_creature_spell`, `Encounter.difficulty/1`, the
`instance.completed` and `encounter.mechanic` events (the same fields). Nothing
in Stormtalon's files was touched.

## The scripts

`Scripts.RuinsOfKelVoreth` (map script, once per instance): starts public
event 161 (its briefing stays open), spawns and moves the doors, Grond's Bone
Cages, the exo-lab blasts, the challenges and the timer bonus, and tells the
group finder when the event ends. `...Event` (event 161): Grond arrives with
phase 1; the monitors stop the blasts. `...BombshellConstruct`,
`...DestructoConstruct`, `...EnslavementUnit`, `...SphereOfPrimalFire`: the
adds' behaviour. The bosses and trash are data: `encounters[].script` and
`trash[].script` of the instance JSON.

Telemetry and game events: `encounter.phase`, `encounter.defeated`,
`encounter.reset`, `encounter.enrage` (bosses, not trash), `encounter.mechanic`
(cages, doors, lost challenges), `instance.completed`, and the existing
`instance.entered` / `instance.left`.

## Tests

* `apps/bezgelor_world/test/bezgelor_world/script/kel_voreth_test.exs` (23):
  the data (labels, spells belong to their encounter, texts, doors and
  creatures exist, difficulty resolution, objective counts reachable, Level 1
  facts), the medal rule, and zone tests with the client oracle on every packet:
  Grond normal and veteran (rotation, telegraphs, frenzy, fleas, enrage,
  interrupt armor), Gurka's circles, Drokk (Homing Barrage, the 80% interlude,
  Bombshells, the return), Trogun (the opening, the spheres), and the map script
  (briefing, doors, cages, the five challenges, the timer bonus, the monitors).
* `apps/bezgelor_world/test/e2e/kel_voreth_session_test.exs`: a headless client
  enters, the Blood Pit packs fall, Grond arrives, is pulled (cages, spell
  starts), enters the frenzy, dies: objective 444, the cages go, loot on the
  floor, no lockout, game events.

## Open questions (need the client)

1. Are the Bone Cages (Creature2 54294) visible and do they look like traps
   when spawned as plain creatures? Does Bone Clamp's stun show on a player?
2. Do the doors (EntityType 4) block anything where we placed them (the Act 2
   gate at WL25150, the Drokk door, the forcefield)? A door in the wrong place
   is a wall.
3. Are the Eldan blasts readable: a 4 m circle appears under a player and
   explodes after 20 s?
4. Does Drokk's "vanish" (invulnerable, standing) read as a phase change? He
   does not disappear visually.
5. Do the sphere runs and Trogun's Forgemaster's Call look right?

## Client test checklist

Tester: Exile Warrior (a group of any size; GM commands on).

1. `!character level 25`, `!instance enter 1336`. Expect the Blood Pit, the
   public event tracker ("Forging an Armageddon") with the first objective.
2. Kill the three packs (two Gladiators with slaves, a Necromancer). Expect
   objective "Fight your way through the Blood Pit" done and Grond appearing.
3. Pull Grond: cast bars and red telegraphs (Buck cone, Thrash line, Bellow
   on veteran), "Grond has a nasty itch!" and fleas that run at players. Step
   on a cage: you are stunned 3.5 s. (Report: no cage visible, no stun.)
4. `!script damage 60` on Grond: "murderous frenzy" and Mutilate. `!script
   damage 100`: he dies, the gate opens, loot appears.
5. `!instance enter 1336 veteran` for the veteran differences (4 interrupt
   armor pips, no frenzy, four fleas).
6. Gurka (718, -858, 719): circles under each player, five times; Blinding
   Dark.
7. Drokk (596, -882, 976): small circles then missiles; at 80% (`!script
   damage 20`) he stops and Bombshells explode; Enslave later; at 40% the
   chase. Interrupt a Suppression Wave: he is dazed (Vulnerability).
8. Trogun (-24, -736, 990): invulnerable for about 17 s; red circles; the
   spheres; at 60% the forge phase. Medals at the end: check the dungeon
   medal window (bronze with all optionals, silver in 40 minutes, gold with
   the challenges).
9. Portal `/admin/scripts`: the RuinsOfKelVoreth map script, the event and the
   encounters per instance; `/admin/instances`.

## Leftover issues (enhancement)

Filed with the final report: Bloodburst splitting, Drokk's veteran shockwave,
Gurka's launch bug and "Afflicted Ground", the Osun elimination challenge (846),
Comm Call holograms, Blood Pit entry gate, position refinement (Level 3),
simulation of a group for balance (Level 3).
