# Breath under water

What the client and its data say about drowning, what the server does with it, and what is still
open. Issue: characters cannot drown, no breath meter under water.

## What the client fixes

* **The meter is a unit stat, not a Hazard row.** The Hazards add-on (`hazards.lua`) draws the
  breath bar from the interface event `BreathChanged(nBreath)` against a maximum of 100 and hides it
  at 100. The event is raised by the client's setter for the unit's breath field
  (WildStar64.exe 0x140466490). That setter sits at vtable slot 0x68 of the unit class, and the
  handler of ServerEntityStatUpdateFloat (0x0935; stat setter 0x1403d9a60) calls slot 0x68 for stat
  19 (NexusForever's `Unknown19`, float). So the server sends `ServerEntityStatUpdateFloat` with
  stat 19. `HazardType_Breath` (0) in ServerHazardList is a hazard table row type and is not what
  the player's breath bar uses; the `Hazard` rows of type 0 are quest and encounter meters.
* **Damage when empty** is a `ServerPlayerHealthUpdate` with the Suffocate mask bit (0x200). The
  client's handler (0x1403da0b0) raises `Breath_FlashEvent` for it and logs the damage as type 7
  (Drowning, `DamageType.Suffocate` in NexusForever).
* **The decay** is the unit property BreathDecay (UnitProperty2 125, default 0.8). Twenty
  UnitPropertyModifier effects (type 11) change it: the "Permanent Breath" and water-breathing spells
  add -0.8 or -10 (no drain), the Explorer's Enduring Breath multiplies it by 0.7, 0.55 and 0.4, a
  test spell adds 0.8.
* **Swimming** is the movement mode ModeType 1 (Swim), sent by the client as SetMode in
  ClientEntityCommand (NexusForever `MovementManager` applies it). The spell prerequisites
  `Caster_MustBe_Swimming` show the client keeps the state.

## Where the water is (2026-12-20)

The area files carry the water's surfaces, per 32 m cell, in the WAtG chunk after the cell's data
(`Watg` in NexusForever's reader). All little-endian:

| Part | Content |
|---|---|
| u32 | number of surfaces |
| per surface: 16 u32 | look and flow (not read) |
| u32, u32, 2 u32 | index count, vertex count, two words that were 0 where looked at |
| u32 each | triangle indexes |
| 72 bytes each | vertices; the first three floats are the world x, y and z |

Checked on Western (6,163 cells with water) and Eastern (4,708): every chunk ends where this says, and
every vertex lies in its own cell. About 60 % of the surfaces are flat (lakes, the sea); rivers slope. A cell
can hold several surfaces, one over the other. `tools/terrain/extract_terrain.py` writes them to
`<Map>.bzw`, and `BezgelorData.Water` reads them. Water that is a prop and not the map's is not there.

## What is not known

* The damage rate of an empty meter. It is a designed value (docs/design/designed-values.md, "Breath under water").
  The decay (0.8 points a second) and the refill (25 points every 2 s) are read from a retail recording since 2026-12-26.
* How deep the client holds a swimmer who floats at the surface. The server's 2.5 m is designed.
* Whether the client sends SetMode as a single command or as keyframes (SetModeKeys) when it enters
  water. Only the single command is read.
* Behaviour in a live client: not observed.
