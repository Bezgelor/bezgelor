# Creature shields: where the maximum comes from and how the shield behaves

Before this note a creature's shield was always 0 on our server. Its Shield stat (20) was in the retail captures and
was not used.

## The maximum

`shield = trunc(ShieldCapacityMax')`, property 41 of the creature: its Creature2OverrideProperties value as it stands
when it has one, otherwise CreatureLevel[level] x Creature2ArcheType x Creature2Difficulty x Creature2Tier. This is the rule
max health already follows, without a Stamina term.

* **Retail captures** (NexusForever world database, final live era): 49,300 spawns carry a Shield stat. Over their 9,115
  (creature, level) pairs with table data the rule gives the captured value for 9,109: 1,885 of 1,891 pairs with a
  shield, and all 7,224 without one. In the other 6 pairs, the capture is below the maximum (0, 401, 1258, 2218), as
  for a creature captured after a hit.
* **Jabbithole archive** (client add-on uploads, 2014 to 2016; it lists a health and a shield per creature): 10,086 entries
  have a creature of the same name, level and health in the client tables, and the rule gives the listed shield for 9,996
  of them: 2,496 of 2,584 with a shield and 7,500 of 7,502 without. 45 of the others list a shield where the tables give
  none, 4 are 1.15 times the table's value, and the rest are above or below it; the cause is open. 228 creatures with
  their own ShieldCapacityMax are confirmed this way.
* **Retail video**, Rage Logic at level 29 (<https://www.youtube.com/watch?v=FTnnJb4gIVo&t=115s>): the Swarmer (32302)
  shows 5.7k health and 1.4k shield, the rule gives 5,724 and 1,393. At <https://www.youtube.com/watch?v=FTnnJb4gIVo&t=356s>
  the Overseerbot (44232) shows about 3.4k and 3.4k, the rule gives 3,392 and 3,467: its own BaseHealth is 500, its
  shield has no override.
* **Overrides:** 423 creatures have their own ShieldCapacityMax. The two of them in the captures match it, and see Jabbithole above.

The archetype decides who has a shield: 13 of 31 multiply the row by more than 0 (0.22 to 0.335 for most, 0.725 for
archetype 12, 1.405 for 30, 10 for 23). Of the 48,204 captured NonPlayer spawns, 9,151 (19%) have one. Archetypes 23 and 30
include city characters whose shield is in the tens of millions, in the captures too.

## Behaviour

The other four shield properties come from the last CreatureLevel row, or from the creature's own override:

| Property | Creature | Player default |
|---|---|---|
| ShieldMitigationMax (175), share of a hit | 0.5 | from the shield item |
| ShieldRegenPct (176) | 0.05 | 0.25 |
| ShieldTickTime (177) | 500 ms | 500 ms |
| ShieldRebootTime (178) | 10,000 ms | 2,500 ms |

**Share of a hit.** Retail combat logs of the Genetic Archives
(<https://www.wildstarlogs.com/reports/YJzAxLh2b4DmGM8q>, fights 38, 39 and 49, and
<https://www.wildstarlogs.com/reports/WLJ2cQYH7k1Bf8tX>, fights 23, 24 and 35) hold 6,015 hits that a shield took a part
of, on the Nanite Infused Defender and the Nanite Distribution Construct. In every one the shield took as much as the
health, to the point: 0.5. The same holds for damage-over-time ticks and for the extra hits of a Multi-Hit, so a creature's
shield takes its share of those too. Creatures whose archetype has no shield show none: 0 of 66,281 hits in a Redmoon Terror
log (<https://www.wildstarlogs.com/reports/98ckqCFxaPnH6tVv>).

The reading of the other three, "reboot, then the share of the maximum per tick", is the one the server uses for players
(`Zone.PlayerResources`). For creatures it is derived from the tables; no recording of a creature's shield coming back was measured.

## Encounters

No dungeon or raid boss of the built encounters has an archetype with a shield. The encounter units that have one: Irontide
the Venom Snake (49404, 0.31 of his health) and Biolancer Goliath (49406, 0.27) in Deep Space Exploration, the Virtual
Eldan Defense Construct (73499, 0.31) of the new player experience, the Plasma Shield Generators of Phage Maw (53102)
and three helpers of Avatus (46266, 46268, 47771). An encounter that sets a tuned maximum health keeps it, and a shield
comes on top.
