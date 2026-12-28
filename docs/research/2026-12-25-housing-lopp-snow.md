# Housing plugs: the Lopp Treasure Paradise and Snow Man's Land, 2026-12-25

Two large plugs drew their scenery and had nobody and nothing to use in them (GitHub issue 1020). This note records what
the client says about each and what is our choice. The chosen values are also in `docs/design/designed-values.md`
(Housing). The same pattern, people whom the residence's owner sends away and calls back, is in
[the Marauder Cove](2026-12-25-housing-party-plugs.md) and
[the Arborian Festival](2026-12-25-housing-festival-refugees-duel.md).

Neither the archived pages of the two fan databases nor any other source we know records a place of their units in
numbers: Datacube has the plugs' items alone, and Jabbithole's only Shiny Seeker is another creature in Malgrave. Its pages of
the two achievements of the Paradise (archived 2017-09-02: `jabbithole.com/achievements/party-crasher-6212` and
`shiny-vision-6213`) have three players' comments and one screenshot, used below.

## Lopp Treasure Paradise (535, world 3409)

The client's tables have nine units, all described as this plug's:

| Unit | Creature2 | What it is |
|---|---|---|
| Shiny Seeker | 71392, 71393 | The two Lopps, each with a GossipSet (1937, 1938) |
| Treasure Cargo Kurg | 71432 | Their pack animal |
| The three in gold | 71426, 71427, 71433 | The same models and lines, with an attached look of gold |
| Wheelbarrow | 71410 | Asks "Evacuate" (Spell4 81947), of the residence's owner alone |
| Lopp Plushie | 71411 | Asks "Summon" (81948), of the owner, a roommate or a neighbour |
| Shiny Leaf Hookah | 71425 | Casts "Shiny Seeker's Dream" (81979) on whoever uses it |

- **The Wheelbarrow and the Hookah** are also props of the cell, with the same models (7030118 and 7030055). The units
  are bound to those, at their places. The Wheelbarrow is therefore always there. The Plushie is there while the Lopps are away.
- **The dream** gives its caster the same look of gold as the golden units have, and a change of phase that has no end. The
  achievement Shiny Vision (6213) is for having seen visions of gold (text 695260). We read it so: the dreamer sees the
  three golden units where everybody else sees the plain ones. No message for a phase is known, so the server does it by
  what it shows to whom. That a second use, or leaving the residence, ends the dream is our choice.
- **Party Crasher** (6212) is for sending the Lopps away and names the Wheelbarrow, Shiny Vision the Hookah. Both are
  counted by the unit's use, as every achievement of their type is. A no to the question is not a use.
  Two players' comments on the archived pages agree with whose the units are: the Wheelbarrow could be used on one's own
  plot alone, the Hookah on any player's.
- **Who is where.** One of the client's own pictures of the plug shows nine Lopps and the kurg. The cell's props in it give
  the camera (nine points, off by 7 pixels of 1024 on average), and with it each one's place to about a metre: the kurg
  behind the couch, three on the sand before it, one at a pole of the canopy, two by a chest on the platform, one before
  the gold and two lying on it. The player's screenshot, of which only a small copy is archived, shows the kurg on the same
  spot, seen from the Wheelbarrow. Three stand a step beside the measured place, where a chest or a pole is. Which of the two
  Lopps each is, and that two on the sand dance, is our choice.

## Snow Man's Land (547, world 3441)

The client's tables have three units and four spells of this plug:

| What | Id | What it does |
|---|---|---|
| Lopp Vandal | Creature2 73132 | Has a GossipSet of taunts (2029) |
| Shovel | 73127 | Asks "Evict" (Spell4 84033), of the residence's owner alone |
| Lopp Plushie | 73128 | Asks "Summon" (84034), of the owner alone |
| Snow Fort | Spell4 84037 | A bar in the action bar's place, with one button |
| Snow Ball Barrage | 84032 | The button: 0.5 s to cast, ready again after 5 s |

- **The barrage** knocks down for 3 s whoever is in a lane 2 m wide and 15 m long before the caster, five at the most. Its
  target group (14299) is the Lopp Vandals and the players' factions, so players can throw snow at each other.
  Neither a Vandal, who is neutral, nor a friend is hostile to the caster, and the server let a crowd control land on
  hostile units alone. It now lands as well on the units that a player's area spell names by its own target group.
- **The Triple-Scoop Special** (6902) is for three Lopps with one barrage (text 743302). In a lane that narrow they have to
  be in a line. So three stand in a line at each fort, 3.6 to 3.9 m apart (our choice).
- **No unit gives the bar.** Our choice: whoever is among the forts has it, and gives it back on leaving them. It is a buff
  with an icon. A player who takes it off has their own action bar again until they come back.
- **Who is where.** The client's three pictures of the plug are smaller. One shows two figures at the foot of the
  Dominion's tower, by its door. Two of the Vandals stand there, to a metre or two. That those are Vandals is likely, not certain.
  The third in their line and the three in the Exiles' yard are ours.
- **The Shovel** lies between the two forts, and the Plushie beside it while the Vandals are away (our choice).
- The achievement Castles in the Snow (6903) is for the purchase of the plug and has no part here.

## Tried in a client (2026-12-25)

One player, on their own plot, with one plug of each kind, in two sittings:

- The Hookah was used, and used again: the dream came with its achievement (Shiny Vision), and went.
- The Shovel sent the Vandals away, and the Plushie brought them back.
- The snow forts' bar takes the action bar's place with its one button, and the snowball was thrown six times with it. In the
  first sitting the player had not noticed the bar, though it was up for 26 s and 21 s: it is one button where the eight were, and
  its icon shows ice, not a ball.

Not tried: the Wheelbarrow and its Plushie, three Vandals with one barrage, a snowball at another player, and what a second
player sees of a dream.
