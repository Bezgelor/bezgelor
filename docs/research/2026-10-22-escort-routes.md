# How the escort and tour objectives are done (bez-yvb)

"Escort Calidor as he explores the excavation site" (6878), "Escort the Exile Tank to its post and watch
out for Honeysting Strikers" (5101), "Wait for a Crimson Siege Tank to detonate antitank mines" (4762),
"Take the first tour of Thayd" (9898) and of Illium (9902) ask the player to go with a unit that moves.
Until 05f6a527 (bez-ie6) walking near the unit credited them; after it, only talking to the unit (which the
day-one bot did) or, for the tours, activating one of the tour's sights. This note is the search for what
the client data says, and the result: `apps/bezgelor_data/priv/data/escort_routes.json`, written by
`tools/escort_routes/generate.py` (its docstring has the rules; `--report` prints every candidate).

## What the objectives say: nothing about how

| Quest | Objective | Type | Target | Flags |
|---|---|---|---|---|
| 6878 Deciphering the Unknown | 12598 Escort Calidor as he explores | ActivateEntity (5) | TargetGroup 7579 = Calidor Antevian 32509 (the quest giver) | 0x10 |
| 6878 | 12698 "invis - updates checklist" | ActivateTargetGroupChecklist (14), count 5 | TargetGroup 3821 = Strange Panel 32742 | hidden, optional |
| 5101 A Sticky Situation | 7536 Locate the Trapped Exile Tank / 7515 Clear the Sticky Honey / 7305 Escort the Exile Tank to its post | EnterArea / ActivateEntity / ActivateEntity | 7305: TargetGroup 2018 = Exile Tank 20035 ("Quest Object - Exile Tank - Personal") | 7305: 0x1, not sequential |
| 4762 This Little Land of Mines | 6611 Plant mines / 7114 Take cover on the Cliffs / 7116 Wait for a Crimson Siege Tank to detonate antitank mines | checklist / EnterArea / ActivateEntity | 7116: TargetGroup 7611 = Crimson Siege Tank 19387 (no captured spawn) | 7116: sequential |
| 9898 Thayd Tour 1 | 18895 Hop on Jakke's Tour Grinder / 18896 Take the first tour of Thayd | ActivateEntity, both | TargetGroup 12558: the Grinder 69653 and the tour's eleven sights (holograms with no activation) | 18896: sequential |
| 9902 Illium Tour 1 | 18912 Hop on Aexa's Tour Hot Rod / 18913 Take the first tour of Illium | ActivateEntity, both | TargetGroup 12582: the nine sights only; the text names the Hot Rod 69791 | 18913: sequential |

No column links a unit or an objective to a path: Creature2 has no spline or path field, Spline2 has
`worldId` and `splineType`, Spline2Node has positions, a facing, `eventId`, `frameTime` (distance), `delay`
and `fovy`. One spell names one of these objectives: 28144 "Primal Air Stun - Q5014" advances "Follow Sera
Melfield to the Hologram Base" (5014's objective 0) 6.85 s into its cast (Spell4Effects 54115,
QuestAdvanceObjective); what cast it is not in the tables, and it is credited by that effect as before.

## What the geometry says: unused splines from the unit to where the objective goes

As for the quest vehicles (docs/research/2026-10-21-quest-vehicle-routes.md), the Spline2 table holds
splines no TaxiRoute and no captured creature uses, and for these objectives one starts where the unit
stands and ends where the objective goes:

| Objective | Unit | Spline2 | Starts | Ends | Length | Node events |
|---|---|---|---|---|---|---|
| 12598 (6878) | Calidor 32509 | 9681 | 0.0 m from his captured spawn | 11.1 m from objective marker 25374 (the excavation site), 22 m from the Recombination Complex (12604's marker) | 261 m | 1-5, each 5.6-8.4 m from one of the five Strange Panels; 99 at the start |
| 7305 (5101) | Exile Tank 20035 | 5447 | 7.1 m from the stuck tank 20063 (the giver), 8 m past the honey (15700) at node 4 | 1.1 m from 5101's receiver (14838, "his post at the top of the hill") | 352 m on the ground | 1 (twice), 2 |
| 7116 (4762) | Crimson Siege Tank 19387 | 5038 | 116 m out, where the tanks come from | 4.0 m from the mines' marker (12990, objective 6611) | 118 m | 1 |
| 6604 (4749) | Pack Kurg 17499 | 4323 | 1.5 m from its captured spawn | 4.4 m from the two "Supply Handler - Q4749" at the foot of Tempest Refuge | 409 m | 1-6 |
| 7035 (4945) | Exile Field Agent 52088 ("Personal Phase") | 4821 | 0.2 m from 18888, the agent the player meets first | 2.8 m from the Rear Entrance (13693) | 562 m | |
| 7169 (5014) | Sera Melfield 19720 | 6129 | 4.4 m from the Scan Uplink Control Panel (the quest's giver object) | 0.0 m from the Hologram Base (16303) | 95 m | |
| 10421 (6588) | Stormseeker Arcanist 31223 ("Escort Quest") | 9065 | 0.0 m from the objective's marker 23733 in Stormseeker Village | 11.1 m from the "Radiant Quartermaster - Q6588" at Lightreach Mission's gate | 476 m | 1-4, 10 |
| 6165 (4526) | Spatial Anomaly 12535 | 3377 | 4.5 m from the ship wreckage (6164's marker) | 30.7 m from 6165's marker 40764, whose radius is 40 m; it climbs 48 m | 221 m | 1-5 |
| 16462 (9087) | Rogum 53147 / 53295 | 17362 | 2.1 m from Rogum | 1.6 m from Rogum: a loop past the mailbox (4.1 m), the taxi stand (4.5 m, event 2), the mount vendor (2.8 m) and the transmat (3.5 m, event 4) | 242 m | 2, 4, 5 |
| 16591 (9170) | Demydra 54707 ("Escort NPC") | 17712 | 0.2 m from the taxi kiosk (16588's marker, event 1) | 1.0 m from 16590's marker | 266 m | 1, 5, 6 |
| 15832 (8816) | Myyn Longweed 46664 | none | | | | |

None of these splines is used by anything else, and each starts at the unit or the place the player meets it
and ends where the objective goes. Calidor's is the strongest reading: his escort walks the five Strange
Panels of the hidden checklist, a node event beside each. The tours ride their vehicles' splines
(22053, 22113; bez-2m8): "Take the first tour" is done where the tour ends. Myyn Longweed has no spline; his
route is designed: from where the player finds him (37990) through the cave to the teleport pad inside the
Arachnotorium (38139), on the floor of the client's map (the cave is under the height map). His objective's marker (38007)
is the pad at the surface.

## Who walks, and for whom

The data's escort units are separate creatures from the givers, often marked personal or gated by the quest's
state: "Galeras - 1 - Q5101 - Quest Object - Exile Tank - Personal" (20035) while the stuck giver tank (20063)
is visible only before the quest is taken (prerequisite 6404) and a third tank (20036, "Was Receiver") once it
is achieved (6395); "Exile Field Agent - Personal Phase No Combat" (52088) beside the one the player meets
(18888); Rogum's "Escort Target" (53295, prerequisite 36826) beside his giver (53147, 36825, its complement);
Demydra's "Escort NPC" (54707) shown only while 9170's tour objective is active (24761). So the server walks
one copy per player (the first of the unit and its same-named, quest-tagged copies whose visibility
prerequisite shows it to that player), and the givers stay for the others.

## The speed

Spline2 has none. The units' models do (Creature2ModelInfo `walkLand`; Creature2OverrideProperties gives some a
MoveSpeedMultiplier, the Pack Kurg 1.8, Sera Melfield 1.4): Calidor 3 u/s (no model row: the common 3), the
Exile Tank 4, the Pack Kurg 9, Sera 4.2. A unit walks, so a running player keeps up.

## Not settled

* When retail started an escort (on accepting, on talking to the unit, on arriving), whether it waited for a
  player who fell behind, and what one player saw of another's escort.
* The node events: the client's to play or the server's to send. Only Calidor's are given a meaning (a panel
  checked off); the tank's (1, 2) may have been the Honeysting Strikers' ambush, which is not built.
* Myyn Longweed's way out.

A recording of any of these escorts would settle them.
