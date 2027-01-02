#!/usr/bin/env python3
"""Designed spawns for the quest creatures the world data does not have (#102).

`creature_spawns.json` is the NexusForever world database: retail captures; a world it
has none of is read from `creature_spawns_jabbithole.json` (Farside, where the Jabbithole
archive's users saw each unit), as the server reads them (`world_zone_spawns`). Quest
NPCs, objects and monsters that were never captured (phased NPCs, script-spawned
objects) have no spawn, and the quests that need them stop. This tool places them
where the quest says they are, from the client's own tables:

  * receivers: Quest2 WorldLocation2IdReceiver (and the alternate receivers),
    one receiver per quest, as any of them takes the hand-in;
  * objective targets: the objective's map markers (QuestObjective
    worldLocationsIdIndicator00-03, WorldLocation2), one per marker, a ring of
    them around a marker when it needs several (an objective whose text names a
    vehicle to board, and the ride after it with the same TargetGroup: the
    vehicle alone, not the tour's sights the group also holds); a kill target that hides in
    another unit (the objective's targetGroupIdRewardPane names that unit too)
    beside that unit's captured spawns within the markers, one per spawn; the target signs of Firebomb the Forges
    (7911) lie on the hoods of the captured forges (FORGE_SIGNS);
  * givers: the receiver location of the quest it is given after (the chain
    rule), else its own quest's receiver location when the giver is the receiver
    too, else the first objective's marker; none for a quest no Creature2 row receives;
  * a receiver captured or placed only out of view (more than 200 m, or in another world)
    of its quest's receiver location: a second spawn there (report 35's question);
  * a quest whose completion QuestDirection is one of its objectives' and has the receiver
    location among its entries (the way in): a receiver at the direction's first entry, where the
    last step is done, when none stands within 50 m of it (Search and Rescue 8129);
  * a CompleteQuest objective (type 24) whose sub-quest has no giver within 50 m of the
    objective's point marker: a second spawn of the giver there (Lightreach Mission 6603);
  * a quest with no receiver location of its own: a receiver at each alternate
    receiver location that has none within 50 m (Getting a Head 5863);
  * an alternate receiver location under a prerequisite (the client marks it while the
    prerequisite holds) with no receiver within 50 m: a receiver there (Soulrot Survivor 7907);
  * a giver whose quest's accept prerequisite is an InSubZone (type 26, Equal)
    condition on a zone the giver does not stand in: a second spawn inside that
    zone, at the quest's receiver location (when it is the receiver too), else
    the receiver location of the quest it follows, else the first objective's
    marker there;
  * an activation objective with no marker in a spawned world that needs more units than
    exist: its QuestDirection's first location in a spawned world (the units stand on a ring
    there); with no direction either, a ring round the target's first captured spawn (guess);
  * an objective target tied to another step of the quest that names no unit of its own (Creature2
    questAnimStateId / questAnimObjectiveIndex): that step's marker, not the objective's own
    (`tied_markers`: the Turret Locations of Burn the Vermin Out 5360);
  * an objective target that another step of the quest names alone (its data, count 1) with a
    point marker (1 m wide or so): that point, not the objective's own wider marker
    (`named_markers`: the four Lopp Groomsmen of Where Have All the Groomsmen Gone? 5539);
  * a talk objective with no marker in a spawned world: its QuestDirection's first location
    there (the client's arrow for "Meet with ... inside the Augmentation Chamber");
  * an activation objective with no marker whose one target is a datacube: the Datacube's own location
    (worldLocation2Id), where every captured datacube stands (Fragments of the Past 5694);
  * path mission targets (Assassinate, Demolition, Rescue, SWAT, Explorer
    ActivateChecklist): the mission's own location rows (PathMission
    worldLocation2Id00-03);
  * units of a quest where the archive saw them, when no capture has any (SIGHTED_QUEST_UNITS: the holes of Components
    for Life 8994 and Perfect Blemishes 9002, the wisps of 9009), provenance reference;
  * the same inside buildings, with the height of the client's floor (SIGHTED_ROOM_UNITS: the elementals of 9016), and
    units with a WorldLocation2 of their own that no objective names (OWN_POINTS);
  * the Lopps in the two designed traps of Breaking Free 7002 (TRAPPED_LOPPS);
  * the hidden units a quest's device finds, where the archive saw them (SIGHTED_HIDDEN_UNITS: the listening devices of 5074,
    the hidden saboteurs of 5075), provenance reference;
  * path mission targets the capture has too few of, where the Jabbithole archive saw the others
    (SIGHTED_MISSION_UNITS: Lopp Burrows of 2303, the album of 1851, data panels of 3162), provenance reference;
  * the scan targets of the Scientist missions the capture has too few of, some of them shown to Scientists only, where
    the Jabbithole archive saw them (scan_units.py: the Hoogle Statues of 3184, twelve more missions), provenance
    as given there;
  * a Soldier mission's or holdout's second beacon: such a mission of both factions has one beacon for the
    Dominion and one for the Exiles, and the world data has one of the two; the other stands
    on the same spot (`place_faction_twins`);
  * the depot of a Settler hub mission of SETTLER_DEPOT_MISSIONS: the display point of its improvements
    (PathSettlerImprovementGroup worldLocation2IdDisplayPoint; Savage Coast 1155);
  * the unit a quest holdout is started with (designed_quest_holdouts.json, `start` use or
    talk): the record's place, else the step's first map marker (Brawn and Brains 9183);
  * a Scientist ScanChecklist mission whose area (a location with a radius) the capture never saw:
    its scan targets topped up on that area to the checklist's count (Eldan Enigma 1365);
  * the units of an objective that are props of the client's map where Jabbithole's users saw them
    (SIGHTED_QUEST_PROPS: the Primal Storm Emitters of 6576), provenance reference;
  * units of an activation or kill objective the captures have too few of, where the archive saw them
    (jabbithole_quest_places.json, tools/ground_truth/quest_places.py: the jars of A Farmer's Secret 6198, the units
    of 39 more quests), provenance reference: one unit on every place for a thing that stands still, no more than the objective
    needs for a unit that walks. The marker and the top-up below then add only what is still missing;
  * a creature none of these places, where Jabbithole's users saw it for that quest
    (jabbithole_positions.json, tools/ground_truth/jabbithole_positions.py), provenance reference;
  * a unit of a path mission whose places an archived page of Jabbithole shows (SIGHTED_UNITS), provenance reference;
  * with neither: the quest giver's own spawn (labelled so). Above level 30 an objective
    with no marker first takes its QuestDirection's location, and no unit is guessed beside a
    giver when its quest has a place of its own in another world, when the giver stands outside
    the worlds of the quest's own places and zone, or when it is a kill target
    (`guess_beside_giver`).

An objective named in WAY_IN_MARKER_OBJECTIVES, whose map marker is only the way in (its QuestDirection's
catch-all entry), places its units at that direction's first location, or at the entry named there, instead (Breaching
Security 4828); the receiver of a quest named in WAY_IN_RECEIVERS stands on the first location of its completion
QuestDirection.

A unit a rule places where no player can use it is stood by hand, after all the rules, on the spot
the client data and the capture give (CORRECTED_PLACES, each with its reason and reports). One that belongs on a prop of
the map is bound to it (ACTIVE_PROPS, or a correction's own `prop`), so the client draws it in place of that prop.
The quest units in SCRIPT_SPAWNED, which a map script spawns, are written to `unplaced` with that script as the reason.

An activation objective needs its `count` in distinct live units (a used unit
counts once until it respawns). When fewer live units exist, the tool tops the
objective up on those same markers, group members with no spawn yet first, up
to `count`; a kill objective too where the capture saw no creature on its
markers, or where only other quests have its units (`other_quests_units`). An activation whose standing group members all lack an activation spell gets the
members that have one (Rowsdower at Stake 7000). A creature none of those source rows names is written to `unplaced` with the
reason, never guessed. Every entry carries a `basis` (and a `provenance`) saying
which of those it used.

`place` refuses a position within 1 m of any spawn the world already has (a
captured live spawn or a designed unit, of whatever creature), a mission's second
beacon (`twin`) excepted, and the placement moves to the next ring slot of the same marker
(`place_on`), so a rule does not lose its unit to a taken spot. A unit set off its
marker onto the ring stands on the terrain there when the marker itself stands on the
terrain (`grounded`): the ring keeps the marker's height, which on a slope floated the unit
out of the client's 5 m reach or buried it (A Healing Hand 6575). A unit more than that
reach above the terrain, where the captured creatures around it all stand on the terrain,
stands on it too (`on_floor`: a wide marker's centre is not a floor, #1271). Only the 40 m
same-creature spacing keeps unrelated units apart. The result,
`apps/bezgelor_data/priv/data/designed_spawns.json`, is checked in so that the
placements can be read, argued with and edited; docs/design/designed-values.md
("Designed spawns") records the rules.

Usage (from the repository root; needs the client tables for display ids):

    python3 tools/designed_spawns/generate.py [--client-db $XDG_DATA_HOME/bezgelor/client-data/DB]
        [--terrain $BEZGELOR_TERRAIN_DIR] [--check]

The terrain (`tools/terrain/extract_terrain.py`) puts ring units on the ground; without a
world's terrain file they keep their marker's height.

`--check` writes nothing and exits 1 when the checked-in file differs from what the tool would write.
"""
import argparse
import collections
import itertools
import json
import math
import os
import re
DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')  # external inputs live here by default
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = os.path.join(ROOT, 'apps/bezgelor_data/priv/data/')
sys.path.insert(0, os.path.join(ROOT, 'tools/tbl_extractor'))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'terrain'))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'designed_spawns'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from scan_units import SCAN_UNITS, UNBODIED_SCAN_UNITS  # noqa: E402
from unit_name_groups import stated_units  # noqa: E402

# The objects of a challenge (jabbithole_challenge_units.json) that a script brings instead of a spawn at each sighting:
# the Fallen Fruit of "Fruit of the Bloom" (517), which lies there only once its tree was shaken
# (BezgelorWorld.Scripts.FruitTrees).
SCRIPTED_CHALLENGE_UNITS = {33139}

# The quests that matter for levelling a new character (the day-one test): the
# worlds of every faction's start and first levelling zones, up to this level,
# and the quests of the world's own faction or both: Exile Northern Wilds (426),
# Everstar Grove (990) and Alizar (51); Dominion Levian Bay (1387), Crimson Isle
# (870) and the Eastern continent (22).
FACTION_ENUM_OF_WORLD = {426: (0, 2), 990: (0, 2), 51: (0, 2), 1387: (1, 2), 870: (1, 2), 22: (1, 2)}
WORLDS = list(FACTION_ENUM_OF_WORLD)
# Levels 1-50: the whole levelling path (raised from 30 in 1.1.2).
MAX_LEVEL = 50
# Up to this level (the band of the first milestone) a quest is placed wherever its giver stands, as it always was;
# above it only a quest of a levelling zone is, and a unit whose quest has a place of its own in another world is never
# guessed beside a giver here (`guess_beside_giver`): a Farside quest (world 1421) must not get a guessed unit beside a
# giver captured in Auroria or at a capital's spaceport.
UNGATED_LEVEL = 20
# The top of the band as 1.1 placed it. Above it (levels 31-50, placed since 1.1.2) an objective target with no marker
# and no capture stands where the objective's QuestDirection (the client's direction arrow) leads, a kill target is never
# guessed round its quest giver, and no unit is guessed beside a giver outside the world of the quest's own zone
# (`guess_beside_giver`). At or below it the 1.1 placements are kept as they were played: the same rules would move 33
# guessed units of levels 6-30, Captain Thokov's hand placement among them.
BAND_1_1_LEVEL = 30
# Zones whose other-faction quests are placed in a world too: Whitevale's Dominion half stands in the Exile world 51.
WORLD_ZONE_FACTIONS = {51: {'Whitevale': (1,)}}
_zone_family = lambda zid: None   # set in main() once the zone tables are read
# Quests outside the rules above that are placed anyway, each with the world its units stand in. The five Whitevale
# quests that were named here (5357, 5532, 5535, 5539, 5546) are inside the band and the levelling zones now.
# 8873 "Straining to be Heard" (Dominion, level 28, Illium; the audit for levels 26-30): Illium is a capital, not a
# levelling zone, so a quest above UNGATED_LEVEL was never placed; its receiver 61415 had no spawn although its objective
# markers (WorldLocation2 40027) are in world 22.
# 9645 "Rock 'Em Shock 'Em" (Exile, level 10, a Shade's Eve quest in Thayd; player reports 1181, 1272, 1402): its
# Quest2 zone (WorldZone 1) is no levelling zone, so it was never in scope; its giver and receiver, the Game Facilitator
# 65383, stood in no world, and its receiver location (WorldLocation2 47258) is in world 51.
# 9318 and 9323 "Assemble Your Crew" (Exile and Dominion, level 50, The Defile; GitHub #1210): the Defile is no levelling
# zone; the objective markers of both (WorldLocation2 44019-44022, Havoc's Threshold) are in world 1061.
# 9270 and 9277 "A Sister Signal" (Exile and Dominion, level 50, Wilderrun; GitHub #2448): their Quest2 zone, 4162, has no
# WorldZone row, so they are of no levelling zone; the researchers their second step speaks to, Sera Melfield 56782 and
# Researcher Babbit 58309, stood nowhere although its markers (WorldLocation2 43951, 44829) are in world 22, where
# Jabbithole's users saw both (https://datacube.nexus, creatures 20081 and 19737).
# 9707 and 9710 "Gathering Support" (Exile, level 50, Thayd): Thayd is a capital. Their receivers, Commander Durek 66066
# and Avra Darkos 66072, stood nowhere; the receiver locations (47673 and 47674) are in world 51.
EXTRA_QUESTS = {8873: 22, 9645: 51, 9318: 1061, 9323: 1061, 9270: 22, 9277: 22, 9707: 51, 9710: 51}
# Receivers that get a spawn at their quest's receiver location although `place_far_receivers` leaves the quest out (a
# level 50 daily the player can also hand in over the datachron): quest -> (receiver, why).
# GitHub #2770: "Every Defiler Has Its Day" is a pair of twins, 9955 (Exile) and 9954 (Dominion), with one receiver,
# Drusera 68209. The capture has her on 9955's receiver location (WorldLocation2 48860, the Exile camp at Hope's Dare);
# 9954's is 48861, in the Dominion camp 134 m away, where nobody stood.
CAMP_RECEIVERS = {9954: (68209, 'the capture has her on the Exile twin 9955\'s location 48860 only')}
# Objectives at or below BAND_1_1_LEVEL with no map marker whose unit stands at the first location of the
# objective's QuestDirection (the client's direction arrow), as above the band, instead of guessed round the quest
# giver. Each is named after a review, since the rule for the whole band would move ten more 1.1 placements
# (docs/design/designed-values.md, "Designed spawns"). Objective -> why.
DIRECTION_OBJECTIVES = {
    # The four below stood round their quest givers, 0.2 to 1 km from the place the step's text names (GitHub #1216). Each
    # direction's first location is in that place, on the floor of the client's collision mesh.
    # 24465: beside 24464 (zone 2922, the Diluvian Depths); the quest is the way out of the Depths.
    11538: 'A Narrow Escape (6641): the Ikthian Transport Controls in the Diluvian Depths',
    # 26012: the middle of the wing (zone 1695) whose chambers the step before uses, 207 m under the giver.
    12614: 'An Eerie Eldan Glow (6881): the Recombinated Canimid in the Prototype Recombination Wing',
    # 15359: in the cave compound; Jabbithole's users saw the entrance 5 m from it. Its spell 41412 leads into the bunker.
    7704: 'Striking at the Snake (5111): the Bunker Entrance in the Snowshadow cave compound',
    # 14910: in the bunker (zone 1145), 6 m from its Info Column, where the quest text puts him. Place: `CORRECTED_PLACES`.
    7334: 'Striking at the Snake (5111): Axis Venin in the Junction Snowshadow ICI Bunker',
    # "Follow the Data" (6970, level 10): "Reload the Identity Module in the Identity Core Chamber". The module
    # (33948) stood beside the quest giver on the surface, 1.37 km from the chamber; QuestDirection 171's first entry,
    # WorldLocation2 26368, is in the chamber (zone 1755), and the player reports filed there stood within 6 m of it.
    12794: 'Follow the Data (6970): the Identity Module in the Identity Core Chamber',
    # "An Eerie Eldan Glow" (6881, level 11, Ellevar; GitHub 2357, report 2822): "Kill the $m(creature=32986) in the
    # Bio-Mech AH47 Complex". The kill target, the Recombinated Canimid (32986), stood round the quest giver 32509, 207 m
    # above the Prototype Recombination Wing; QuestDirection 128's first entry, WorldLocation2 26012, is inside the wing
    # (WorldZone 407), 30 m from the Recombination Prototype Controls (32833) the step before it activates, and report
    # 2822 was filed on the wing's floor.
    12614: 'An Eerie Eldan Glow (6881): the Recombinated Canimid in the Recombination Wing',
    # "Advanced Science" (6640, level 13, Ellevar; GitHub 1023, reports 1226, 1227, 1229): the Eldan Tech and Ikthian
    # Tech Data Centers (31489, 31490) and Cortex Breachscale (31000) stood round the quest giver 30567, about 1 km
    # from the Diluvian Depths. The first locations of QuestDirections 324, 325 and 884 (WorldLocation2 24904, 24905,
    # 24060, the Cortex's lab) are in the Depths; Jabbithole's users saw the two Data Centers within 3 m of theirs, and
    # the first Data Center (31488), captured, stands 3 m from the first location of 12553's QuestDirection 323.
    12554: 'Advanced Science (6640): the Eldan Tech Data Center in the Diluvian Depths',
    12555: 'Advanced Science (6640): the Ikthian Tech Data Center in the Diluvian Depths',
    10444: "Advanced Science (6640): Cortex Breachscale in the Ikthian Cortex's Lab",
    # The two Sim Core quests of level 15 (GitHub #2261, report 2725): the last step, after the boot sequence, is to destroy
    # the holograms "inside Sim Core A-01" / "in Sim Core H-01". They stood round the quest giver on the surface, 90 and
    # 120 m above the room. QuestDirections 900 and 816 lead into it first (WorldLocation2 38342, zone 2530; 41091, zone
    # 2529) and to the door on the surface for a player anywhere else. Floor places: `CORRECTED_PLACES`.
    15863: 'Sim Core: Marvelous Mimicry (8833): the Rioting Prisoners inside Sim Core A-01',
    16453: 'Sim Core: A Remarkable Discovery (8834): the Dominion Trackers inside Sim Core H-01',
}
# Objectives whose map marker is the way in, not the place: the marker is the catch-all entry (WorldZone 0, "anywhere
# else") of the objective's own QuestDirection, and the direction's first entry, for a player already inside, points at
# a place elsewhere in the same world. Their units stand on that first entry (`target_markers`), as the client's arrow
# shows a player inside; the run stops when a listed objective's marker is not its direction's catch-all entry. Named
# one by one after a review: 32 objectives of the placed quests have this shape, and the rule for all of them would move
# units nobody has looked at (docs/design/designed-values.md, "Designed spawns"). Objective -> why, or (why, the
# WorldLocation2 of the entry to use) when it is not the first.
WAY_IN_MARKER_OBJECTIVES = {
    # "Breaching Security" (4828, Algoroc level 13, report 2427): every objective's marker is WorldLocation2 37190, the
    # surface end of Exo-Lab 14's shaft (zone 786 Exo-Site 14, 165 m above the lab, where the derived teleporter
    # wl20384-wl37190 lands players). QuestDirection 83 (steps 7778, 7779) points a player in WorldZone 2773 at
    # WorldLocation2 16147, where Jabbithole's users saw the Avatar Control Panel 22115 (5036, -1229, -4218; 2 sightings);
    # QuestDirection 84 (step 6883, the Purifiers 21009 and 21571) at WorldLocation2 13474, in the same room.
    7778: 'Breaching Security (4828): the Avatar Control Panel inside Exo-Lab 14',
    6883: 'Breaching Security (4828): the Purifiers inside Exo-Lab 14',
    # The Phagelab quests behind "Shadows Over Eldan" (Western Grimvault, level 49): every marker is WorldLocation2 33429, the pad
    # in Bio-Mech Facility Alpha that leads to the Divergence. Their directions lead into Phagelab Level 2: "Clear the Air" (8157,
    # QuestDirection 496) and "Capsules of Corruption" (8160, 493) to WorldLocation2 34723, "Minutes to Madness" (8158, 795) to
    # 34724, the big room at its end.
    15162: 'Clear the Air (8157): the Exhaust Vents inside Phagelab Level 2',
    15350: 'Minutes to Madness (8158): the scientists inside Phagelab Level 2',
    15264: 'Minutes to Madness (8158): the Phagelab Panels inside Phagelab Level 2',
    15232: 'Capsules of Corruption (8160): the Techno-Phage Capsules inside Phagelab Level 2',
    # "Yeti Extermination" (4536, GitHub #1068): the marker (WorldLocation2 19404) is the mouth of Icemaw Cavern, shared with
    # the step before it. QuestDirection 107 leads a player on through the cavern's sub-zones, from the mouth (25260) by 25264
    # and 25265 to WorldLocation2 12394, a 30 m circle in the last chamber (zone 1691, floor -879.11 by the client's mesh).
    6178: 'Yeti Extermination (4536): the Icemaw Alpha in the last chamber of Icemaw Cavern',
    # "Search and Rescue" (7672, Grimvault level 46, report 2665): every step's marker is WorldLocation2 31567, the mouth of the
    # Ethereal Cavity. The steps' QuestDirections 780 to 783 point a player inside the cave (zone 2662 and on) at 31568, 31569,
    # 31570 and 31571. The capture has the second, third and fourth Low-Powered Datachron within 6 m of the last three; the
    # first (39422) is in no capture and stood at the mouth, 45 m short of 31568, where the arrow led to nothing.
    14412: 'Search and Rescue (7672): the first Low-Powered Datachron inside the Ethereal Cavity',
    # Exo-Lab Z42 (8996, 8997; Blighthaven, Exile): every marker is the teleport pad on the surface (WorldLocation2 41291), 270 m
    # above the lab. The captured units stand on the entries for a player inside: Lucy Lazarin 53200 of 8997 on 41985, a
    # Progress Panel and two Catalyzers round 41963. The panels and catalyzers are "in the Catalyst Room" by their text, the
    # second entry of a direction whose first is the Synthesis Room.
    16374: 'Synthesis (8996): the Synthesizer in the Synthesis Room of Exo-Lab Z42',
    16373: ('Synthesis (8996): the Progress Panels in the Catalyst Room of Exo-Lab Z42', 41963),
    16372: ('Synthesis (8996): the Catalyzers in the Catalyst Room of Exo-Lab Z42', 41963),
    16371: 'Synthesis (8996): the Synthesized Cure in the Synthesis Room of Exo-Lab Z42',
    16396: 'Contamination (8997): Victor Lazarin in the Decontamination Room of Exo-Lab Z42',
    # Its Dominion twin, Exo-Lab Y23 (9005): every marker is the pad on the surface (42410). The captured units stand on the
    # entries for a player inside: Mondo Zax 54405 of 9006 on 43007, a Progress Panel and two Catalyzers round 43338.
    16556: 'Containing the Destruction (9005): the Synthesizer in the Synthesis Room of Exo-Lab Y23',
    16557: ('Containing the Destruction (9005): the Progress Panels in the Catalyst Room of Exo-Lab Y23', 43338),
    16558: ('Containing the Destruction (9005): the Catalyzers in the Catalyst Room of Exo-Lab Y23', 43338),
    16559: 'Containing the Destruction (9005): the Synthesized Weapon in the Synthesis Room of Exo-Lab Y23',
}
# Quests whose receiver location is the way in likewise: the catch-all entry of the quest's completion QuestDirection
# (questDirectionIdCompletion). Their receiver stands on that direction's first entry, inside (`way_in_receiver`), and
# none is put at the way in. Quest -> why.
WAY_IN_RECEIVERS = {
    8993: "Clean Room: Lucy Lazarin in Lazarin's Laboratory, Exo-Lab Z42",
    8995: "Active Ingredients: Victor Lazarin in Lazarin's Laboratory, Exo-Lab Z42",
    9003: "Science Without Bounds: Furlo Gre in Mondo's Manufactory, Exo-Lab Y23",
    9004: "Maximum Potency: Mondo Zax in Mondo's Manufactory, Exo-Lab Y23",
}
# How far a listed objective's marker may stand from the catch-all entry's circle: 6178's marker is 36 m from the centre
# of its direction's first stop (radius 10), both at the cavern's mouth.
WAY_IN_REACH = 30.0
# The target signs of "Firebomb the Forges" (7911, Wilderrun; GitHub #3054), Plant Timed Explosive 38957, which objective
# 14310 counts: one lies on the hood of each Kel Ulgar Forge (the captured 38061), at one end of it. Jabbithole's users saw
# 18 of them (whole metres). A recording (TgZX9iYvPZw, 10:30, 11:07, 12:17 and 12:58) has the sign flat on the top of a large
# forge's hood and on the slanted end of a small one's. In the forges' own model, placed as the client's map places it (its
# scale is 1.2 to 3.0), one point of each fits every sighting to within 0.1 m: 5.2 along the forge's axis for a scale of
# 2.5 and up, on a face of 15 degrees, and 5.9 for the smaller ones, on one of 44. Height and tilt are that face's.
# Forge spawn -> (position, yaw, pitch, seen). Forge 1867 has no sighting: its sign lies as those of its size do.
FORGE_SIGNS = {
    1865: ((3242.3, -813.96, -3822.74), 0.0, -0.2618, True),
    1866: ((3286.69, -813.96, -3848.71), 3.1416, -0.2618, True),
    1867: ((3278.0, -813.96, -3975.26), 1.5708, -0.2618, False),
    1868: ((3274.98, -814.73, -3888.9), 1.5708, -0.7679, True),
    1869: ((3286.69, -813.96, -3931.54), 0.0, -0.2618, True),
    1870: ((3315.26, -798.51, -3964.68), 0.0, -0.2618, True),
    1871: ((3242.3, -813.96, -3931.57), 0.0, -0.2618, True),
    1872: ((3389.76, -792.78, -3890.54), -1.5758, -0.5456, True),
    1873: ((3333.0, -800.58, -3890.03), -1.5708, -0.7679, True),
    1874: ((3464.05, -655.5, -4113.82), 3.1366, -0.5456, True),
    1875: ((3495.47, -570.26, -4230.57), 3.1416, -0.7679, True),
    1876: ((3495.47, -570.26, -4090.61), 0.0, -0.7679, True),
    1877: ((3464.69, -655.5, -4207.2), -0.005, -0.5456, True),
    1878: ((3265.76, -797.15, -4366.32), 3.1366, -0.5456, True),
    1879: ((3331.21, -799.68, -4398.28), -1.5708, -0.7679, True),
    1880: ((3288.31, -797.15, -4513.91), -0.005, -0.5456, True),
    1881: ((3331.13, -799.68, -4462.29), -1.5708, -0.7679, True),
    1882: ((3331.49, -785.93, -4538.94), 1.0553, -0.5594, True),
    1883: ((3244.76, -795.63, -4537.66), -1.0232, -0.4929, True),
}
# Targets an objective's text speaks of and no column of it names, so no rule above finds them: quest -> (unit, objective,
# why). Each unit goes on its objective's marker.
# "No Refunds" (6779, Ellevar; #2807), objectives 10594-10597: "Use Prototype Veggie Cannon N.0 to shoot veggies at the
# target near Glitterfur Caravan". The rows have no `data` and no TargetGroup; the target is 31716 ("Veggie Cannon Marker -
# Personal Phase - Q6779" in its description), never captured. All four mark WorldLocation2 24474 (radius 1).
# "Detonator Duplicates" (6346, Auroria; #3209), objective 9724 "Use the Blackheart Detonator at the Skeech huts": the
# blast (Spell4 32900) is for TargetGroup 3138, the Blackheart Hut 28280 ("Q6346_InvisTarget_PlacedatHuts", shown while
# the step is open), whose turquoise ring a recording shows at the one marker; and the "Q6346 - Fire Unit" 28337, shown
# once the quest is achieved, is the hut that burns there afterwards.
# "Mutually Assured Destruction" (5707, 5727; #3349): "Find the fallen trooper and use his jetpack, or find another way to get
# to the top of the Terraformer" is an EnterArea; the soldier with the jetpack (45445 for the Exiles, 45446 for the Dominion,
# never captured) lies at its marker.
FALLEN_JETPACK = 'the fallen soldier whose jetpack the step tells the player to use (#3349)'
TEXT_TARGETS = [
    (5707, 45445, 13421, FALLEN_JETPACK),
    (5727, 45446, 13414, FALLEN_JETPACK),
    (6779, 31716, 10594, 'the target of the four Veggie Cannon steps (#2807)'),
    (6346, 28280, 9724, 'the hut the detonator is set off at (#3209)'),
    (6346, 28337, 9724, 'the fire at the hut once it has gone off (#3209)'),
]
# Checklist objectives (type 10) whose units stand at every place their QuestDirection lists, of which the player needs
# `count`: objective -> (quest, the units of one place, why). The units of a place share its number as their
# QuestChecklistIdx: their visibility prerequisites read that bit, so both go once the place is done.
# "Gates of Fire" (7664, 8054; #963) "Secure the Flank Points": QuestDirections 352 and 406 list the three markers and three
# places more. In two recordings the third point the player secures is one of the latter (WorldLocation2 43083). At
# each stand the Flank Point and the "Flank Point Arrow - Q7664/8054" 54696, the red arrow and beam the recordings show.
# "Rocket Surgery" (9062, 9121; #1256) "Drop psi-positories into Globellum spawns": QuestDirection 905, of both quests, lists
# sixteen Globellum Spawns, of which eight are needed. Both quests share the target 52686 ("Q9062 Q9121 - Psi-Pository
# Deployment Target").
POINTS_OF_DIRECTION = {
    14042: (7664, (38456, 54696), 'a Flank Point and its arrow (#963)'),
    14573: (8054, (40419, 54696), 'a Flank Point and its arrow (#963)'),
    16337: (9062, (52686,), 'a Psi-Pository Deployment Target (#1256)'),
}
# The same for an activation objective of count N whose units differ from place to place, or whose places the rules missed: they put
# all its units on one ring, round the step's wide marker or the direction's first place. For each quest below Jabbithole's
# users saw the units on the direction's places (https://datacube.nexus, whole metres), so the places are a retail
# sighting: objective -> (quest, the unit of each entry of the QuestDirection in turn, why).
# "All Broke Up" (9958; #3491): Gizmo's parts lie on the rocks, 17 to 35 m over the ground, for the Grapply Hook; the
# sightings also say which part is where. The five Soul Sprouts (5118) have one name in the archive; each stands at the
# marker of the ward step its activation prerequisite names (17564 to 17568). Not here: the Defiled Consoles (42552) of
# "Breaching the Core" (8356, objective 15195). Their six places are in the Techno-Core (world 1982), which the server does not have, so they
# stay at its door, where the quest can be done.
SEEN = "where Jabbithole's users saw %s"
UNITS_OF_DIRECTION = {
    19003: (9958, (70248, 70248, 70249, 70249, 70247), SEEN % "Gizmo's parts (#3491; https://datacube.nexus, creatures 31189, 31178 and 31183)"),
    7341: (5118, (20201, 20203, 20204, 20205, 20206), SEEN % 'the Soul Sprouts (https://datacube.nexus, creature 158)'),
    17863: (9368, (57065,) * 8, SEEN % 'the Illium Tour Holoprojectors (https://datacube.nexus, creature 2817)'),
    14025: (7663, (38196,) * 5, SEEN % 'the Drop Spots (https://datacube.nexus, creature 12725)'),
    14570: (8053, (40231,) * 5, SEEN % 'the Drop Spots (https://datacube.nexus, creature 12725)'),
}
# How long the use of a unit holds, for a unit that never dies: a part taken once stays taken while the step lasts (designed).
DIRECTION_RESPAWN_MS = {70247: 1_800_000, 70248: 1_800_000, 70249: 1_800_000}
# The arrow is the client's path indicator (display group 26758, "Path Indicator - Malgrave Adventure"), whose model points
# level. In a recording of 7664 (nKEc9a2ni2E, 14:44 to 14:47) it points down at the point from the air, a chevron some
# three times its own width above it: pitched down and 15 m over the point it looks the same (measured in the client).
POINTED_DOWN = {54696: 15.0}
# Designed spawns that the rules place where no player can use them, each stood by hand on the spot the client data and
# the capture give, after every rule has run (`correct_places`), so nothing else the rules place moves with them and the
# 1 m rule between spawns does not apply. (world, creature, quest) -> (position, why), or (list of positions, why) for
# a creature the rules placed several times for the quest, with an optional rotation (a yaw alone, or yaw, pitch and roll)
# and an optional provenance ('reference' for a retail sighting). A kill target whose correction is a 'guess' holds its fire
# until it is hit, unless the correction ends with {'stand_in': False}: that is for a place which is the enemy's own ground.
# A correction that matches a different number of placed units stops the run. Captured units are moved in
# designed_spawn_moves.json instead.
FUSE_SEEN = "where Jabbithole's users saw a Fuse in the Redmoon Dockyard (#2077)"
CAGE_SEEN = ("where Jabbithole's users saw a Snowshadow Energy Cage, on the origin of a cage prop of the client's map in the "
             "Snowshadow cave compound (#2597)")
SIM_CORE_FLOOR = ("stands on the open floor between the room's entrance pad and the Transimulator Interface, at the floor's "
                  "height in the client's collision mesh; the rule's ring kept the marker's height, 1.3 to 2.3 m over the "
                  "floor, and ran through the console platform (GitHub #2261)")
CONDUIT_PLACE = ("stands in the place of the captured %s, the same conduit as a player who does not have the quest sees it; "
                 "the marker is the way in on the surface, 500 m above the stations (GitHub #1961, report 3361)")
TRANSPORT_SEEN = ("where Jabbithole's users saw the Transport to Space Station Venture, on the step's marker ("
                  "https://web.archive.org/web/20170915170635/http://www.jabbithole.com/npcs/transport-to-space-station-venture-28)")
SPIRIT_WALKER = ("on the marker of the step (WorldLocation2 23356), facing as that row does; the poisoned spirit-walker to "
                 "examine (30248) and the one to talk to (30561) lie in one place, and a player sees one of them")
PORTABLE_GENERATOR = ("stands on the map's own generator (prop %d, prp_arkship_generatorsmall_000.m3, the model the unit is "
                      "drawn with), lying on its side as that prop does")
PHAGELAB_SEEN = ("where a recording of the quest has an enemy (https://www.youtube.com/watch?v=Lrd1_zXyoVw, %s; #2453), read off "
                 "its minimap, on the floor of the client's map; which of the quest's enemies stands here: guess")
OWN_GROUND = {'stand_in': False}
# Creature2 CreationTypeEnum 11, a Platform: a thing players stand on or bump into, as the captures carry it.
PLATFORM = 11
LEAD_SEEN = ("where Jabbithole's users saw them, in the camp of their faction (https://datacube.nexus), on the floor of the "
             "client's collision mesh; turned to the camp's stage, a guess")
CAMP_FACING = "facing as its receiver location (WorldLocation2 %d) does"
MARKER_FACING = "turned as the marker is, as the captured singers of the Exiles' quest are"
BOTS_SEEN = ("where Jabbithole's users saw it outside Exo-Lab 14 (https://datacube.nexus/#/creatures/%d, whole metres); where in "
             "that metre and how it is turned: matched in the client against a recording of the quest (#3602)")
WALKWAY = ('on the walkway its marker is on, between the Lugwrench Security 41512: the walkway is 4 m wide, and '
           'the ring put it 9.8 m over the ground beside it')
SNOWSHADOW_SEEN = "where Jabbithole's users saw it, at (%d, %d, %d) (Jabbithole creature %d): "
# Units of a path mission that no rule finds and the captures lack, at the places an archived page of Jabbithole shows for
# them: (world, creature) -> (places, why, page). A page gives x and z in whole metres and no height; each height here is
# the nearest captured unit's, 2 to 7 m away, or the client's ground where that is under the floor.
# "Hunt for Gallow's Lost Relic" (713, Algoroc), clue 15: its row names no unit; the page of the Slush Crate names the hunt.
# Of the page's 13 places six are the captured crates of the same name (37507, "Crowe Crate - Raw Scan", each within 1 m).
# One of the other seven, (4150, -4751), lies outside the clue's circle (WorldLocation2 16225, radius 116 m); the one at
# (4065, -4556) is inside a rock of the map, so its crate stands beside the rock, 2.2 m away.
SIGHTED_UNITS = {
    (51, 22310): ([(4055.0, -987.107, -4578.0), (4063.0, -978.44, -4634.0), (4067.0, -988.94, -4555.0),
                   (4082.0, -999.049, -4503.0), (4083.0, -968.587, -4688.0), (4165.0, -983.899, -4607.0)],
                  "a place of the Slush Crate in clue 15 of path mission 713, where Jabbithole's users saw one; its height "
                  "is the nearest captured unit's or the ground's",
                  'https://web.archive.org/web/20170915072959/http://www.jabbithole.com/npcs/slush-crate-17'),
}
# Units of an Explorer hunt that no capture and no archived page has: (creature, {WorldLocation2 row of the clue's circle:
# the spot}, why). The client gives the circle to search, not the spot in it: that the unit stands in the middle is a
# guess. `None` is the middle itself; where that hangs in the air or is under the floor, the spot is the nearest one that
# `tools/placement_check` finds free.
CLUE_UNITS = [
    # "Delaying DRED Disaster!" (3209, Illium; GitHub #3873), clue 516 "a surprise for Malvolio".
    (61375, {42371: (-3280.84, -896.25, -1147.75)}, 'clue 516 of path mission 3209'),
    # "Frazzling Chase" (3090 Dominion, 3094 Exiles, Southern Grimvault): both hunts look for the same four Wandering
    # Corruptlings, each hunt in circles of its own. Their third circles have their middles 8 m apart: one unit for both.
    (50236, {39849: (2731.46, -970.03, 105.55), 39940: (550.17, -904.46, 27.11)},
     'clues 486 and 493 of path missions 3090 and 3094'),
    (50237, {39851: (1904.37, -1011.22, -577.88), 39942: None},
     'clues 487 and 494 of path missions 3090 and 3094'),
    (50238, {39853: (2575.56, -950.42, -835.61)}, 'clues 488 and 495 of path missions 3090 and 3094'),
    (50239, {39854: None, 39946: (1943.27, -1001.57, -1208.44)},
     'clues 489 and 496 of path missions 3090 and 3094'),
]
# The unit that starts an Explorer hunt, on the mission's own point of the client: (creature, WorldLocation2, mission).
HUNT_STARTS = [
    (50055, 43291, 3090),   # the Dominion's Wandering Corruptling; the Exiles' 50277 is captured, on its mission's point 43313
]
RING_GROUND = "on the ground of the client's map: at the marker's height it stood %s"
RING_FREE = "on free ground of the mission's circle: its spot round the marker is %s in the client's map"
BOMB_SEEN = ("hangs on the wall beside the place where Jabbithole's users saw it, one of four at Drill Site "
             "\"%s\": its model is a disc made for a wall (PRP_Quest_Item_Placement_001); the height and the wall are ours, from the "
             "client's geometry")
# What a creature is drawn as whose display group names only Creature2DisplayInfo rows that the client does not have.
# For such a row the client stops its game to write and send an error report as it makes the unit, up to three times a
# session. The look is our choice.
STAND_IN_DISPLAYS = {
    # Damaged Skywatch Battlebot (group 24147, display 21560): the display of the Exile Battlebots (25839, 47969, 61853)
    # and of the dead one on Crimson Isle (25804).
    2368: 25001,
}
CORRECTED_PLACES = {
    (22, 33776, 6037): ((-4420.0, -967.75, -603.0),
                        "the first marker is in campfire 307162. Free ground beside Firewalker Guards "
                        "33751 and 33753, 5.2 m from the fire: guess", 'guess'),
    # Units of path missions the rule stood round the marker at the marker's height, where the client's map has the ground
    # elsewhere or something solid (tools/placement_check): under the ground, in the air, or inside a rock or a wall. Each
    # stands on the ground now, on its own spot of the ring or, where that is taken, on the nearest free one of its circle.
    (22, 39876, 0, (1722.32, -4197.202)): ((1722.32, -760.75, -4197.202), RING_GROUND % 'under the ground'),
    (22, 39876, 0, (1728.32, -4186.809)): ((1728.32, -761.68, -4186.809), RING_GROUND % 'under the ground'),
    (22, 39876, 0, (1740.32, -4186.809)): ((1740.32, -761.85, -4186.809), RING_GROUND % 'under the ground'),
    (22, 39876, 0, (1728.32, -4207.594)): ((1734.3, -760.35, -4197.2), RING_FREE % 'inside the shrine'),
    (22, 39876, 0, (1740.32, -4207.594)): ((1722.3, -762.25, -4174.8), RING_FREE % 'under a mound of grass'),
    (22, 39876, 0, (1746.32, -4197.202)): ((1758.3, -762.38, -4197.2), RING_FREE % 'inside a rock'),
    (51, 53771, 0, (5878.882, -1811.482)): ((5890.9, -886.14, -1823.5), RING_FREE % 'inside the gate'),
    (51, 53771, 0, (5902.882, -1811.482)): ((5902.882, -884.38, -1811.482), RING_GROUND % 'in the air, 15 m up'),
    (22, 30529, 0, (-3520.767, -3471.158)): ((-3520.767, -750.21, -3462.158), RING_FREE % 'inside the shrine'),
    (22, 30529, 0, (-3415.165, -3702.718)): ((-3415.165, -788.67, -3700.218), RING_FREE % 'inside the brazier'),
    (22, 26421, 0, (-4631.973, -191.585)): ((-4631.973, -966.29, -191.585), RING_GROUND % 'in the air, 2.4 m up'),
    (22, 29633, 0, (1363.51, -2474.488)): ((1359.5, -775.84, -2474.5), RING_FREE % 'inside a dead tree'),
    (22, 29849, 0, (4001.732, -3301.404)): ((4001.732, -617.76, -3305.4), RING_FREE % "inside the wreck's hull"),
    (22, 30881, 0, (-2667.236, -3789.9)): ((-2665.2, -790.02, -3789.9), RING_FREE % 'inside a rock'),
    (1061, 47886, 0, (1654.945, 164.808)): ((1654.945, -1009.2, 170.8), RING_FREE % 'inside a rock'),
    (1061, 47888, 0, (1630.945, 164.808)): ((1630.945, -1008.86, 164.808), RING_GROUND % "under the mine's floor"),
    (1061, 50505, 0): ((539.633, -995.87, -2939.45), RING_GROUND % 'in the air, 1.7 m up'),
    (1387, 26756, 0, (-1779.485, -5933.929)): ((-1779.485, -1053.225, -5933.929), RING_GROUND % 'under the floor'),
    (1387, 26756, 0, (-1773.485, -5923.537)): ((-1773.485, -1052.505, -5923.537), RING_GROUND % 'under the floor'),
    # Units that stood in the air in the client's own map. The heights are the floor under them there
    # (tools/placement_check), each checked to be free to stand on.
    (51, 41516, 8167, (3206.1, 3090.5)): ((3218.094, -968.578, 3086.0), WALKWAY),
    (51, 41516, 8167, (3230.1, 3090.5)): ((3218.094, -968.578, 3095.0), WALKWAY),
    (1421, 29882, 6499): ((3575.54, -737.96, -5366.05), 'on the floor a metre from its place beside the marker, which hung 2.1 m over it'),
    (51, 41814, 8168): ((3273.64, -927.632, 3114.148), 'on the floor under the marker, which is 2.8 m over it'),
    (51, 23523, 5359): ((2264.325, -995.059, -322.152),
                        'on the floor of the house it stands in, 0.73 m over the terrain, on which its five companions stand'),
    (51, 24363, 5576): ((3561.93, -938.05, -395.56),
                        'on the ledge 1 m from the marker, beside the captured Young Migisi 24177; the marker is 2.4 m '
                        'over the ground'),
    (990, 36240, 7539): ((-514.22, -905.34, -3312.32),
                         'on the platform Queen Myala stands on, 1 m from the marker, which is past its edge and 2.7 m '
                         'over the ground (#2274)'),
    (1061, 52555, 9052): ((2371.14, -1081.162, -5052.447),
                          'on the floor under the marker, which is 2 m over it; turned as the marker is', 0.538339),
    # "An Ooze Ate My Brother!" and "An Ooze Ate My Lover!" (7964, 8044; GitHub #3158): the camp in Ghostwind Hollow after
    # the rescue. Furlo Gre's captured unit at the quest's other location faces as that row does (0.891), so these do.
    (1061, 39135, 7964): ((1975.69, -1014.469, -552.666), CAMP_FACING % 32754, 1.145569),
    (1061, 39136, 7966): ((1973.323, -1014.469, -555.253), CAMP_FACING % 32749, 2.236973),
    (1061, 40081, 8044): ((1959.645, -1014.205, -556.51), CAMP_FACING % 32755, -2.160704),
    (1061, 40080, 8046): ((1961.359, -1014.402, -553.4), CAMP_FACING % 32750, -1.944229),
    (22, 28337, 6346): ((-2064.666, -929.931, -735.962),
                        "on the step's marker (WorldLocation2 21653), where a recording has the fire after the hand-in: the "
                        "camera of two of its frames, solved from the map's props in view, puts it there and not on one of "
                        "the three huts round it"),
    # "The Truth Comes Out" (3753; GitHub #1461): Prisoner Rodaeus lies on his interrogation table, a captured Platform
    # unit (25328, `@settled_platforms` of `Zone.Creatures`), which the client sets down on the map's own trestle.
    (22, 25337, 3753): ((-2476.168, -925.352, -1845.891),
                        "on the plate of the interrogation table (25328), 0.974 m over the planks it stands on (-926.326), "
                        "as two recordings of the quest show him, turned as the marker is; Jabbithole's users saw him at "
                        "(-2476, -925, -1845)", 1.570796),
    # "Power Struggle" (4826) and "Closing the Circuit" (4825; GitHub #3602): Belle's two scanbots side by side.
    (51, 23448, 4826): ((4837.9, -1071.215, -4219.6), BOTS_SEEN % 7692, 0.6, 'reference'),
    (51, 23449, 4825): ((4835.1, -1071.215, -4218.4), BOTS_SEEN % 7647, -0.15, 'reference'),
    # "Pell Interrogation" (5500; GitHub #3443): its giver is the lit cage at the XAS Forward Camp, and Armin's later copy
    # takes it in. Each stands where the capture has the earlier copy, which it replaces (`Zone.VisibilityGates`).
    (51, 16838, 5500): ((5623.734, -1013.283, -2456.895),
                        "where Jabbithole's users saw the Captive Pell, and nowhere else "
                        "(https://datacube.nexus/#/creatures/3026): on the captured empty cage (16853) and turned as it is, "
                        "as a recording of the quest has it (#3443)", -2.070518, 'reference', {'type': PLATFORM}),
    (51, 16814, 4509): ((5612.047, -1012.37, -2435.099),
                        "stands on the captured earlier copy (16594) and turned as it is: a recording has one Armin, on one "
                        "spot before and after 'Taken Away' (#3443)", -2.679376),
    # "Spy Hunter" (5075; GitHub #3741): Agent Zero waits on the hill, on the marker of the step that sends the player to him (8846, "The
    # Black Hoods" 5070), where a recording has him (https://www.youtube.com/watch?v=hVUE_kVAb2I&t=681s). The rule for givers stood
    # him on the first marker of what he asks for, 73 m off and 36 m lower.
    (51, 19923, 5075): ((4517.246, -880.545, -891.873),
                        "where Jabbithole's users saw Agent Zero in Thermock Hold (https://datacube.nexus/#/creatures/84), on "
                        "WorldLocation2 15284, the marker of the step that sends the player to him", 'reference'),
    # "Escape from Junction Snowshadow" (5112; GitHub #3835): the steps' markers lie 3.6 m under the bunker's floor (15328), in the
    # middle of the back room (15107) and where the player comes out on the roof (14960). Each unit was seen in one square metre
    # (Datacube cuts the fraction off), and each of those fits the client's own floor, wall or slope.
    (51, 20626, 5112): ((6366.983, -887.9, -76.5), SNOWSHADOW_SEEN % (6366, -887, -76, 644) + "on the dais at the end of the hall, "
                        "whose floor is at -887.9, as two recordings show it", 'reference'),
    (51, 20368, 5112): ((6281.5, -885.2, -124.5), SNOWSHADOW_SEEN % (6281, -885, -124, 534) + "the panel on the wall of the back "
                        "room, 2.4 m over its floor, as two recordings show it", 'reference'),
    (51, 52811, 5112): ((6370.5, -693.25, -73.5), SNOWSHADOW_SEEN % (6370, -693, -73, 29033) + "over the slope behind the hatch on "
                        "the roof; height and facing matched in the client against a recording", 1.2, 'reference'),
    # "A Rose Forgotten" (9614, 9615; GitHub #3574): Doctor Rose sits on the ground of her cave, as in a recording
    # (wH6_A-pAxMw, 1:39:29 and 1:40:19): the pose of the client's /sit, told from ten others by photographs from the same two sides.
    (1061, 63359, 9614): ((5924.346, -834.96, -5135.893),
                         "where Jabbithole's users saw Doctor Rose, on her marker (WorldLocation2 46790), sitting on the ground as in a "
                         "recording of the retail quest (#3574)", 2.129402, 'reference', {'stand_state': 1}),
    # "Fallen Stars" (Exile 9621, Dominion 9618; GitHub #3061): the last step's target group holds the leads of both factions,
    # so the first of the two quests, 9618, places all six, on one ring round its camp's marker. Jabbithole's users saw each of them in the
    # camp of their own faction; the height is the floor's in the client's collision mesh. Each looks to the camp's stage
    # (WorldLocation2 47080 and 46800), a guess.
    (1061, 65070, 9618): ((3989.0, -933.96, -4369.0), LEAD_SEEN, -0.1505, 'reference', {'area': 4158}),
    (1061, 65072, 9618): ((3982.0, -935.12, -4384.0), LEAD_SEEN, -0.4707, 'reference', {'area': 4158}),
    (1061, 65074, 9618): ((3969.0, -935.12, -4378.0), LEAD_SEEN, -0.6868, 'reference', {'area': 4158}),
    # "Too Late for Mutt" (8844) and objective 5 of the survey "The Starblight Spreads" (3119, episode 302): the marker stands
    # aboard the Widowmaker, but its row names The Defile, 2228 (episode 462), so the survey ended without this scan.
    (1061, 47597, 8844): ((1748.098, -1426.022, -4510.812),
                          "on its marker in the Widowmaker's Sick Bay, as the step's text says, so in that zone (2515), "
                          "not in The Defile, which the marker's row names (2228)", {'area': 2515}),
    (1061, 63620, 9618): ((4125.0, -935.94, -4391.0), LEAD_SEEN, -0.4441, 'reference'),
    (1061, 64909, 9618): ((4138.0, -935.01, -4385.0), LEAD_SEEN, -0.2077, 'reference'),
    # (Ambar was seen at (4141, -4406), on a door of the client's map: she stands 1 m beside it.)
    (1061, 64914, 9618): ((4142.0, -934.95, -4406.0), "1 m beside " + LEAD_SEEN, -0.2181),
    # Who is caught at a step's marker faces as the marker does, as the captured two of the Exiles' quest do.
    (1061, 65054, 9621): ((4615.161, -943.983, -4430.596), MARKER_FACING, 1.2867),
    # (The rules put these two 3 m beside their twins of 9618, which a player of 9621 does not see.)
    (1061, 65057, 9621): ((4071.335, -946.419, -4557.526), "its twin of 9618 is out of the player's view", 0.0),
    (1061, 65056, 9621): ((4326.033, -970.691, -4682.655), "its twin of 9618 is out of the player's view"),
    (1061, 64870, 9618): ((4615.161, -943.983, -4430.596), MARKER_FACING, 1.2867),
    (1061, 63555, 9618): ((4331.522, -930.287, -4267.64), MARKER_FACING, 0.4749),
    (1061, 64847, 9618): ((4355.912, -946.79, -4493.479), MARKER_FACING, 2.5397),
    # "Light the Sky" (6181), Vicious Vlogg beside his wreck: Kirsti's camera looks west there (her minimap has north up),
    # and he is on his hands and knees with his head to the left of the picture.
    (1421, 28105, 6181): ((3963.254, -746.534, -6093.0),
                          "facing south, as Kirsti's recording shows him "
                          "(https://www.youtube.com/watch?v=BLIwDKDgPAk&t=246)", 3.1416),
    # "Burn Them Out" (7162, Malgrave, world 1061, GitHub #1157): the belongings to burn (42237, 42239: an invisible unit
    # with a prompt) stood on rings of 12 m round the markers of objectives 13224 "dwelling tents" and 13225 "storage
    # tents", in the open; the storage ring hung 2.4 m over the floor. The client's map has the camp there: two Dreg
    # tents and shanty tarps inside the first marker's radius (48 m), a Dreg house and awnings inside the second's (44 m),
    # and piles of barrels, bags, crates and jars beside them. Each unit stands on the free floor by one of the five
    # nearest piles of two props or more to a tent, house or awning. Which five retail used is not known. The
    # watchtower's ring (42238, objective 13219) is left alone: the map's tower stands 3 m from its marker, inside it.
    (1061, 42237, 7162): ([(435.53, -970.38, 4031.85), (424.81, -970.38, 4024.14), (407.57, -970.38, 4014.12),
                           (476.55, -965.25, 4029.44), (410.51, -970.16, 4037.67)],
                          "by the five nearest piles of two or more belongings to the Dreg tents and tarps of the "
                          "client's map (the marker's ring stood in the open)"),
    (1061, 42239, 7162): ([(493.04, -974.25, 4201.06), (540.59, -974.25, 4213.64), (527.38, -974.25, 4220.07),
                           (533.81, -974.25, 4225.77), (520.94, -974.25, 4208.63)],
                          "by the five nearest piles of two or more belongings to the Dreg house and awnings of the "
                          "client's map (the marker's ring hung 2.4 m over the floor)"),
    # Override's Repurposed Part (9161): place_quest_places stands it 1.2 m beside Dipswitch's (9149), inside a totem on
    # that side, so it stands 1.2 m to the other.
    (1061, 53879, 9161, (2442.7, -5277.5)): ((2440.3, -1105.84, -5277.5),
                                             "beside the unit of 9149 seen in the same square metre, on the side away from the "
                                             "totem; the placement check's free ground", 'reference'),
    # Backed Into A Corner (8241), objective 15019: a Grimfang Cocoon stood inside a dead branch.
    (51, 42664, 8241, (723.317, 2554.509)): ((724.82, -957.06, 2555.01),
                                             "the ring's unit stood inside a dead branch; the placement check's nearest "
                                             "standing spot"),
    # "Descent Into Madness" (9017): Elyona the Mad. Her marker, WorldLocation2 41267, has no facing.
    (1061, 52295, 9017): ((2539.015, -1194.991, -8822.056),
                          "on her marker, which has no facing: she faces the way in, 248 m off at WorldLocation2 41266, as "
                          "the actors of her opening scene at the same place do", math.pi),
    # "Q9014", objective 16300: the fifth Holographic Recording Panel. The other four are captured, each on its marker and
    # bound to the map's own panel there (ACTIVE_PROPS); the map has one on this marker too. Jabbithole's users saw it there.
    (1061, 52589, 9014, (2525.668, -6843.823)): ((2525.668, -1248.725, -6843.823),
                                                 "on its marker, bound to the map's own panel there, as the captured "
                                                 "four are; Jabbithole's users saw it there (Datacube creature 21622)",
                                                 1.587),
    # "Striking Morale" (4805): Sergeant Kara gives it and Trooper Rowe takes it in; both stand on their WorldLocation2 rows
    # and face as those say (#1741).
    (51, 21779, 4803): ((5074.04, -875.505, -3239.532),
                        "faces as WorldLocation2 16048 says, to who comes up to her at the Staging Point, as a "
                        "recording of \"Striking Morale\" shows (#1741)", -2.194554),
    (51, 21844, 4806): ((5293.542, -820.443, -3503.491),
                        "faces as WorldLocation2 16053 says, down the ramp to who comes up to him, as a recording "
                        "of \"Striking Morale\" shows (#1741)", -2.748515),
    # "Indigenous Intelligence" (3668; GitHub #1341): Scientist Lusk sits in the soup of the Skeech Pot. His marker is 0.9 m off the
    # pot's middle, in its wall, so the client set him on top of it.
    (426, 12484, 3668): ((4800.97, -710.4, -5651.67),
                         "where Jabbithole's users saw Scientist Lusk, in the soup of the captured Skeech Pot (18686, by its row's name the "
                         "scientist's), head and shoulders above it: place, height and turn matched in the client against two recordings of the "
                         "quest (https://www.youtube.com/watch?v=GVFRAFZiURI&t=1110, https://www.youtube.com/watch?v=SJpYBvc5Npw&t=445; #1341)",
                         0.5, 'reference', {'keep_height': True}),
    # "Deadly Gas" (4801), after "Leave No Man Behind" (4799): Kendra Fellrock, free, stands on her marker beside Corporal
    # Fellrock (17766) and faces as he was captured facing, to who comes up to them (#3035).
    (51, 17800, 4801): ((4706.394, -870.989, -3001.623),
                        "faces as Corporal Fellrock beside her does, to who comes up to them, as a recording of the "
                        "retail quests shows (#3035)", -2.550223),
    # "Expedition: The Starchaser" (8794, Exile): Captain Tero (46027) gives it at Touchdown Site Bravo, and its step's marker
    # (WorldLocation2 37726) is the Transport to Space Station Venture's place, where Jabbithole's users saw it (4424, -5587).
    # They saw Captain Tero 10 m from it, at (4424, -5597); the archive has one entry for the captains of both factions, loaded
    # as the Dominion's 46001, so the Exiles' stands 2 m beside that unit and the transport on the marker.
    (1421, 46027, 8794): ((4426.0, -708.5, -5597.0),
                          "2 m beside where Jabbithole's users saw Captain Tero at Touchdown Site Bravo, (4424, -5597) ("
                          "https://web.archive.org/web/20170915171254/http://www.jabbithole.com/npcs/captain-tero-28); "
                          "the marker is the transport's place"),
    # The Dominion's transport (51705) is the page's other sighting, (3968, -5125), on the marker of 8793 (WorldLocation2 41069).
    (1421, 46003, 8794): ((4424.82, -708.33, -5587.08), TRANSPORT_SEEN, 'reference'),
    (1421, 51705, 8793): ((3968.68, -721.66, -5125.59), TRANSPORT_SEEN, 'reference'),
    # The Sim Core holograms (8833, 8834): three on an arc of 12 to 14 m round the marker, on its entrance side.
    (22, 47368, 8833): ((-2739.55, -955.07, -1173.18), SIM_CORE_FLOOR),
    (22, 47371, 8833): ((-2746.55, -954.88, -1171.3), SIM_CORE_FLOOR),
    (22, 47374, 8833): ((-2752.55, -955.07, -1174.91), SIM_CORE_FLOOR),
    # "Terror in the Sky" (9687): Sergeant Akida gives and takes it at the receiver location, WorldLocation2 47588. While
    # Winterfest is on, the client's own decoration of that district (designed_live_event_plugs.json, socket 2293) has the
    # base of a gate over it: a hollow 1.7 m high, closed on every side.
    (22, 65409, 9687): ((-3490.5, -884.964, -956.0),
                        "the Winterfest gate of the client's decoration (designed_live_event_plugs.json, socket 2293) stands "
                        "over the marker 47588 and would shut him in; he stands 14.7 m from it, because the gate covers "
                        "everything nearer, on a place that is free with and without the decoration, all year"),
    # "Effigy Engineer Barnard" takes 9737 at the receiver location, WorldLocation2 47820, 1.9 m over the paving. While
    # Winterfest is on, a leg of the decoration's large silo stands there and he on its foot.
    (22, 66258, 9737): ((-3490.586, -885.0, -1004.006),
                        "the Winterfest decoration of the client (designed_live_event_plugs.json, socket 2293) has a leg of its "
                        "large silo over the marker 47820, which lies 1.9 m over the paving; he stands on the paving 2.8 m from "
                        "it, on a place that is free with and without the decoration, all year"),
    # "Unwinding Webs" (8816): Myyn Longweed's step is marked at the end of his way out, WorldLocation2 38007, which is the
    # middle of the teleport pad down to the Arachnotorium (38138, 0.6 m off). Whoever walked up to him was carried down.
    (51, 46664, 8816): ((2501.2, -906.29, -1565.83),
                        "the marker 38007 is the middle of the teleport pad into the Arachnotorium, whose 4 m trigger carries "
                        "off whoever walks up to him; he stands on the pad's rim, 6 m from its centre and inside the marker's "
                        "circle, at the rim's height in the client's map, on the south-west side, where the quest's people are: guess",
                        'guess'),
    (51, 53464, 8834, (4409.6, -2127.2)): ((4404.6, -954.22, -2115.08), SIM_CORE_FLOOR),
    (51, 53465, 8834): ((4397.6, -954.25, -2113.2), SIM_CORE_FLOOR),
    (51, 53464, 8834, (4391.6, -2137.6)): ((4390.6, -954.22, -2115.08), SIM_CORE_FLOOR),
    # "Tresayne's Late Arrival" (7759, objective 18016; GitHub #2483): the Eldan Energy Shards. The marker (WorldLocation2
    # 44922) lies on the bed of the glade's pond, 1.7 m under its water, and the rule's ring with it.
    (22, 58900, 7759): ([(1430.7, -683.4, -3476.3), (1439.5, -682.8, -3451.6), (1439.0, -682.5, -3481.2),
                         (1431.3, -684.1, -3473.7), (1452.6, -682.35, -3472.9)],
                        "over the pond of the Strange Glade, where a recording of the quest has the five a player finds "
                        "(https://www.youtube.com/watch?v=Tqs8uenz6b4&t=1417): the balls' centres, solved from eleven of "
                        "its frames and the client's own pond, to 0.6 m across and 0.15 m in height (#2483)", 'reference'),
    # "The Gatekeeper" (7760): the Caretaker of the Luminai Hybridization Complex. His marker, WorldLocation2 44995, has no
    # facing, so he stood with his back to the hall and to whoever comes up to him.
    (22, 38401, 7760): ((1639.637, -990.434, -3734.866),
                        "on his marker, which has no facing: he faces the hall, to who comes up it, as a recording of the "
                        "quest shows (https://www.youtube.com/watch?v=Tqs8uenz6b4&t=1841, 30:41 to 30:54, before he is "
                        "talked to)", math.pi),
    # "Undermining Operation" (8785), objectives 15744 and 15761 "Disable the Power Conduits at Station Alpha / Beta": the
    # conduits a player of the quest destroys (52373 "Power Conduit Alpha Personal", 52384 "... Beta Personal", never captured)
    # stood round the quest giver on the surface, marker WorldLocation2 47590. The capture has the "World" copies, 45720
    # and 52383, three at each station; the client's visibility prerequisites show the World copy to a player without the
    # quest and the Personal one to a player with it (22776 / 22782 and 22777), so each stands where its World copy does.
    (22, 52373, 8785): ([(-2994.058, -1171.424, -2864.563), (-2983.663, -1171.479, -2865.254),
                         (-2991.46, -1171.424, -2856.012)],
                        CONDUIT_PLACE % 'Power Conduit Alpha World (45720)',
                        [(-1.818921, 0.0, 0.0), (0.554935, 0.0, 0.0), (-3.141593, 0.0, 0.0)]),
    (22, 52384, 8785): ([(-2766.148, -1154.624, -2465.911), (-2767.627, -1154.624, -2468.97),
                         (-2762.459, -1154.624, -2467.296)],
                        CONDUIT_PLACE % 'Power Conduit Beta World (52383)',
                        [(-2.968955, 0.0, 0.0), (0.458189, 0.0, 0.0), (-1.63368, 0.0, 0.0)]),
    # "The Lifeblood Pool" (6956), objective 12902 "Speak with Alchemist Polovic": the rule stood her (33231, no capture)
    # at the centre of the area marker WorldLocation2 25238, among the rocks at the foot of the Godwood Root (32915). The
    # recording (Checkpoint, Wildstar - Aurin Spellslinger leveling - 05 - Celestion #4, 2014) has her in front of it, 2 m
    # from WorldLocation2 28535, a row no other table names.
    (51, 33231, 6956): ((2082.759, -900.84, -2967.707),
                        "WorldLocation2 28535, where a recording of the retail quest shows her (2 m)"
                        ", in front of the Godwood Root, facing as that row does", 0.234878),
    # "Treacherous Territory" (6589): the poisoned spirit-walker is two units in one place, each with a visibility prerequisite
    # on the step 10251 (the holdout): 30248 starts it and is seen from the end of 6588 until it is done (10798),
    # 30561 gives the quest, takes it in and is seen from then until 6590 is completed (10797). The rules keep any two
    # units 1 m apart; a player sees at most one of these, and in the recording (BezScemy, Chua Medic Gameplay Part 9,
    # 2016, 38:07 and 38:58) he lies where he lay.
    (22, 30248, 6589): ((-2948.0706, -818.9601, -3661.3374), SPIRIT_WALKER, -0.222859),
    (22, 30561, 6589): ((-2948.0706, -818.9601, -3661.3374), SPIRIT_WALKER, -0.222859),
    # "The Calmwater Ritual" (5853), objective 8895: the rule stood the three Lightning-Chanters (34846) all round the circle.
    # A recording of the retail quest (F2_qgcXwiBA, 2018) shows exactly three, side by side,
    # with the gong players opposite; Jabbithole's users and Datacube have them at (2724, 1177), (2714, 1184) and (2734, 1183)
    # (whole metres, cut), 12 m from the marker's centre at 60 degrees from each other (#2586). On the terrain.
    (51, 34846, 5853): ([(2724.5, -1072.563, 1177.5), (2714.5, -1072.25, 1184.5), (2734.0, -1072.2, 1183.5)],
                        "where Jabbithole's users saw the Lightning-Chanters; a recording of the retail quest shows three, "
                        "side by side; that they face the crystal is our placement (#2586)",
                        [(-3.116718, 0.0, 0.0), (-2.057829, 0.0, 0.0), (2.183491, 0.0, 0.0)], 'reference'),
    # "Redmoon's Ruin" (5577), objective 8222 "Release splorg to ignite gunpowder kegs in the Redmoon Dockyard"
    # (ActivateTargetGroupChecklist, 6 of the 10 Fuses 24284, 24389-24397): the rule stood the ten Fuses (Red X, no
    # capture) on rings 3 to 12 m round the centres of the four markers (WorldLocation2 17781-17784, radius 73 to
    # 108 m), among the dockyard's buildings, and some could not be used (#2077, report 2651: "inside terrain
    # pieces"; the player stood 4 m from 24391). Jabbithole's users saw Fuses at 14 places in the dockyard (its
    # creature 769, one name for the ten rows); each Fuse stands at one of them inside its own marker's area, the
    # nearest to the centre first (24395: the second Fuse of 17784, whose area holds one sighting, at the nearest
    # left over, inside 17783's), 0.5 m under the sighting's height (stored cut toward zero, as #1757 reads them).
    # Provenance reference.
    (51, 24284, 5577): ((3925.0, -941.5, -234.0), FUSE_SEEN, 'reference'),
    (51, 24389, 5577): ((3813.0, -929.5, -394.0), FUSE_SEEN, 'reference'),
    (51, 24390, 5577): ((3629.0, -936.5, -330.0), FUSE_SEEN, 'reference'),
    (51, 24391, 5577): ((3806.0, -940.5, -228.0), FUSE_SEEN, 'reference'),
    (51, 24392, 5577): ((3938.0, -942.5, -283.0), FUSE_SEEN, 'reference'),
    (51, 24393, 5577): ((3692.0, -927.5, -389.0), FUSE_SEEN, 'reference'),
    (51, 24394, 5577): ((3611.0, -937.5, -297.0), FUSE_SEEN, 'reference'),
    (51, 24395, 5577): ((3673.0, -938.5, -253.0), FUSE_SEEN, 'reference'),
    (51, 24396, 5577): ((3889.0, -937.5, -174.0), FUSE_SEEN, 'reference'),
    (51, 24397, 5577): ((3791.0, -935.5, -328.0), FUSE_SEEN, 'reference'),
    # "Freedom at Snowshadow" (5315), objective 7793 "Free Exile Prisoners from Snowshadow Energy Cages"
    # (ActivateTargetGroupChecklist, 3 of the cage 20427): the capture has one cage unit (5886.0, -163.3), on its cage
    # prop; the rule stood the two top-ups 3 m round the QuestDirection entry (WorldLocation2 30715), away from the other
    # two cages the players see in the compound, so they could not be used where the cages are (#2597, report 3151: the
    # player stood 1 m from the captured one). Jabbithole's users saw the cage at three places: the captured one's and
    # these two, each with an Exile Prisoner beside it at (5900, -146). Each stands on the origin of the cage prop the
    # client's map has there, as the captured one does to the millimetre; the sightings, stored without fractions, are
    # within 1 m of them. Provenance reference. Each is bound to that prop and turned as the captured one is: unbound, it
    # stood inside the prop, and the client refused its hack ("Your target must be within line of sight", #3996). Their
    # prisoners stand in designed_scenery.json.
    (51, 20427, 5315, (5912.052, -151.832)): ((5899.805, -952.605, -144.358), CAGE_SEEN, -3.141593, 'reference',
                                              {'prop': 970431}),
    (51, 20427, 5315, (5930.052, -162.224)): ((5950.71, -950.842, -175.349), CAGE_SEEN, -3.141593, 'reference',
                                              {'prop': 970432}),
    # "Striking at the Snake" (5111): WorldLocation2 14910, where the direction of objective 7334 leads, is inside the edge of
    # the bunker's landing pad (PRP_LandingPad_Imperium_001, 1.6 to 2.6 m over the floor there in the client's collision mesh).
    (51, 19903, 5111): ((6366.57, -891.058, -96.052),
                        "stands 4 m before WorldLocation2 14910, on the bunker's bare floor on the side the entrance lands "
                        "players; the location itself is inside the edge of the chopper's landing pad (GitHub #1216)"),
    # "Calling the Arkship" (4926): Sergeant Kara takes it before the Chronicle House. The receiver location (WorldLocation2
    # 13672) is 1.0 m from where she stands here: Jabbithole's users saw her at (5193, -2318), whole metres with the rest cut
    # off, and a recording (youtube p02b2-jlGXQ, 2:46) shows her there between two Granok Troopers (36368,
    # designed_scenery.json), her back to the wall. The rule left her facing along the wall.
    (51, 18843, 4926): ((5193.95, -885.577, -2318.95),
                        "where Jabbithole's users saw Sergeant Kara, (5193, -2318), and a recording of the live game shows "
                        "her (youtube p02b2-jlGXQ, 2016, 2:46), her back to the wall", 1.570796, 'reference'),
    # "Calling the Arkship" (4926), objective 6960 "Speak with Technician Nanci behind the Chronicle House": the rule put
    # 18761 (Technician Nanci - Personal, never captured) on the marker WorldLocation2 13559 but 3 m to the side, since
    # the capture's Technician Nanci - Objective (18617) stands on it, which was inside the rock behind the Chronicle
    # House (production reports 1004 and 1818: "inside of a Rock"; 1818's player stood 3 m above her). 18617 is
    # retail's Nanci, captured 0.06 m from the marker and shown only while 4926 is not taken (prerequisiteIdVisibility
    # 6524), so the Nanci the step names stands on that spot; before the quest is taken both stand there.
    (51, 18761, 4926): ((5245.442, -882.4587, -2349.449),
                        "stood where the capture saw Technician Nanci - Objective (18617), retail's Nanci, 0.06 m from "
                        "the marker; the ring place beside it was inside the rock (production reports 1004, 1818)"),
    # "Portside of Starboard" (5578), objective 8685 "Free Young Migisi": the rule stood 25413 (Young Migisi - Personal
    # Spawn on Wooden Stake) on the objective's marker WorldLocation2 17980, the hull door outside (8232 "Enter the
    # Fortune's Fool through the hull door" has the same marker), 200 m above the room the players are in (production
    # reports 708 and 1703, both filed inside after the kill step). QuestDirection 214 sends a player in WorldZone 1833
    # to WorldLocation2 17981, the room where the capture has Redmoon First Mate Darguna (24100), Blackbeak (24106) and
    # the Wooden Stake (25412) that 25413's row names; Migisi stands on that stake.
    # "Too Important to Die" (5361), objective 7850 "Rescue Master Scribe Ernust" (SucceedCSI, 3 s, reach 1.0 m): the rule
    # stood 22734 (never captured) on the marker WorldLocation2 42653, inside the wrecked tank the players stand on
    # (production reports 408, 2404 and 2440: "stuck inside the geo of a tank"). All three players stood at one spot,
    # 0.7 to 0.9 m from the marker sideways and 4.9 to 5.4 m above it; he stands where they stood (their mean).
    (51, 22734, 5361): ((2238.633, -988.067, -313.9),
                        "stood where the players of reports 408, 2404 and 2440 stood, 5 m above the marker inside the "
                        "wrecked tank, within his 1.0 m rescue reach"),
    (51, 25413, 5578): ((3966.749, -1191.766, -140.5911),
                        "stood on the captured Wooden Stake (25412) in the room inside the Fortune's Fool where "
                        "QuestDirection 214 leads (WorldLocation2 17981); the marker is the hull door outside, 200 m "
                        "above (production reports 708, 1703)"),
    # The museum's relic pedestals (New Imperial Museum of Illium, WorldZone 4380): the objectives of these three relic
    # quests have no map marker, so the rules guessed the unit beside the quest giver (levels 13-22, the band kept as
    # played): the Warhammer 53834 1.7 km from the museum, the Stormseeker Tech-Tome 53610 1.8 km away, and the Megadroid
    # Positronic Chip 53813 in the Exile world 51 beside its giver Whitevale. Each stands on its objective's QuestDirection
    # entry in the museum, the marker the client's direction arrow leads to (16485 -> WorldLocation2 42140, 16499 -> 42356,
    # 16493 -> 42307), on the museum floor (y -1033.205, measured in the game, as Artemis Zin stands: the marker's own
    # height, -1032.306, floats 0.9 m). The floor is taken as flat between Artemis Zin's spot and these pedestals.
    # Jabbithole's users saw each unit within 1 m of its marker (jabbithole_positions.json, 2 sightings each).
    (22, 53610, 9092): ((22, (-3372.154, -1033.205, -1673.113)),
                        "stands on the Stormseeker Tech-Tome objective 16485's QuestDirection 2164 entry, WorldLocation2 42140 "
                        "in the museum (zone 4380), on the museum floor; the rule put it beside the giver 53366 (reports 2103, 2119; "
                        "Jabbithole sightings at (-3372, -1032, -1673))"),
    (22, 53834, 9143): ((22, (-3372.087, -1033.205, -1685.699)),
                        "stands on the Warhammer objective 16499's QuestDirection 2163 entry, WorldLocation2 42356 in the museum "
                        "(zone 4380), on the museum floor; the rule put it beside the giver 53840, 1.7 km away (reports 2103, 2119, "
                        "2144; Jabbithole sightings at (-3372, -1032, -1685))"),
    # "Gruesome Secrets" (5630): Agent Marcus stands on the receiver location (WorldLocation2 17937) and faces as it says,
    # to the corpse beside him, as in the recording of the quest (#2062).
    (22, 24351, 5630): ((-2666.133, -880.464, -1729.59),
                        "faces as WorldLocation2 17937 says, to the Plagued Hycrest Guard beside him, as a recording of the quest "
                        "shows (#2062)", -0.611484),
    # "Organic Dismemberment" (5905): its giver, The Caretaker B (26204, "Deradune - 3 - Quest Giver - Caretaker B - Exo-Lab
    # A37"), never captured, stood by the rule at the receiver location of 5992 (WorldLocation2 20130), 3 m beside the
    # capture's Caretaker A (26203), who gives and takes in 5992 and 5993. B takes those in too and gives 5905, which needs
    # both: the later copy of the same NPC. Jabbithole's users saw The Caretaker at one place only, (-5147, -1150, 410),
    # A's. B stands on A's spot; the server shows one of the two by quest state (BezgelorWorld.Zone.VisibilityGates,
    # production report 1614: "several copies of The Caretaker", #1300).
    (22, 26204, 5905): ((-5147.28, -1150.422, 410.0751),
                        "stood where the capture saw The Caretaker A (26203), the earlier copy of the same NPC, facing "
                        "as A does; Jabbithole's users saw The Caretaker only there; the server shows one copy by quest "
                        "state (production report 1614)", 1.570795),
    (51, 53813, 9139): ((22, (-3390.033, -1033.205, -1673.228)),
                        "stands on the Chip objective 16493's QuestDirection 2159 entry, WorldLocation2 42307 in the museum "
                        "(zone 4380, world 22), on the museum floor; the rule put it in world 51 beside the giver 53812 (report 2145; "
                        "Jabbithole sightings at (-3390, -1032, -1673))"),
    # Exo-Lab 14 (Algoroc, world 51): "Breaching Security" (4828). The way-in rule (WAY_IN_MARKER_OBJECTIVES) stands the
    # Avatar Control Panel on WorldLocation2 16147 inside the lab, where Jabbithole's users saw it, facing north: a client
    # test found it 90 degrees off the console it belongs to, and a second test turned it half a turn more. The Purifiers
    # are not placed: a script brings them once the panel is used (SCRIPT_SPAWNED).
    (51, 22115, 4828): ((5036.505, -1229.096, -4218.751),
                        "stands on WorldLocation2 16147, where the way-in rule puts it and Jabbithole's users saw the "
                        "Avatar Control Panel (2 sightings at (5036, -1229, -4218), Jabbithole creatures 1544, 28984); "
                        "turned to face along its console (client tests: a quarter, then half a turn more)",
                        -1.570796),
    # The green Caretaker of Exo-Lab 14's main room (18409, gate 5528: Last One In 4853 completed) takes the place of the
    # red Security Avatar (23836, gate 7947: 4853 not completed), which the capture places there.
    (51, 18409, 4828): ((4980.063, -1222.103, -4222.375),
                        "stands where the capture places the red Security Avatar it replaces (23836, spawn 2673), with its "
                        "facing: retail shows the green Caretaker in its place once Last One In (4853) is handed in (a "
                        "community tester)",
                        1.683948),
    # Exo-Lab 14 (Algoroc, world 51): "Caged Science" (5261). Every objective has the one marker WorldLocation2 37190,
    # the lab's door on the surface (y -1063.5), so the rules stood the four Cage Panels in a heap at the door, 160 m
    # above the lab the players are sent into (the lab's floor is at y -1222 to -1229: the captured Security Avatar
    # 23836 and Eldan Data Terminal 18414). Each stands where Jabbithole's users saw it inside the lab (Jabbithole
    # creatures 7642/29027), at the place and facing a client test measured on its pillar.
    # The four Cage Panels stand in pairs, 2 m apart, by the lab's two pairs of Eldan Cages (Jabbithole sees the cages at
    # (5177, -4194), (5165, -4187), (5179, -4222), (5168, -4232)): one panel for each cage, as the objective counts 4.
    (51, 35249, 5261): ([(5170.35, -1224.9, -4190.28), (5171.98, -1224.9, -4191.27),
                         (5172.81, -1224.9, -4227.83), (5174.49, -1224.9, -4226.5)],
                        "stands where Jabbithole's users saw a Cage Panel inside Exo-Lab 14, by the Eldan Cages (4 places, "
                        "2 sightings each, Jabbithole creatures 7642, 29027); the marker WorldLocation2 37190 is the lab's "
                        "door on the surface, 160 m above; place and facing measured on the pillar in a client test (facing then turned "
                        "half a turn and set 2 m back against the pillar, client tests), "
                        "height of the panel that showed right",
                        [(1.003913, 0.0, 0.0), (-0.00384, 0.0, 0.0), (1.654049, 0.0, 0.0), (-3.13688, 0.0, 0.0)]),
    # "An Eight-Legged Heel-Turn" (Exile 9188, Dominion 9191; GitHub #3060): the steps' map marker WorldLocation2 43401 is
    # only the way into the Queen's Den, and the rule stood Syra, Queen of the Direweb, and the cocoons there. The first
    # entry of each step's QuestDirection (2006, 2022, 2021) is a point of radius 1 on the floor of the den's inner hall
    # (zone 4042), about 145 m further in, where Jabbithole's users saw the unit too: Syra's 43397 (54 sightings), Webbed
    # Kit Brinny's 43573 and Webbed Corrigan Doon's 43394.
    (1061, 54977, 9188): ((5089.632812, -830.278076, -3792.674561),
                          "WorldLocation2 43397 (radius 1), the first entry of the step's QuestDirection 2006, in the "
                          "inner hall of the Queen's Den, where a recording of the retail quest shows her and Jabbithole's "
                          "users saw her (54 sightings); the marker is the way in"),
    (1061, 56364, 9188): ((5077.648438, -831.273071, -3796.351074),
                          "WorldLocation2 43573 (radius 1), the first entry of the step's QuestDirection 2022, on the "
                          "floor of the Queen's Den's inner hall, where Jabbithole's users saw it, facing as that row "
                          "does; the marker is the way in", -1.468559),
    (1061, 56175, 9191): ((5104.974121, -831.925659, -3803.157227),
                          "WorldLocation2 43394 (radius 1), the first entry of the step's QuestDirection 2021, on the "
                          "floor of the Queen's Den's inner hall, where a recording of the retail quest shows it and "
                          "Jabbithole's users saw it, facing as that row does; the marker is the way in", 1.67086),
    # "Protected Light" (8155) and "Shadows Over Eldan" (8156; GitHub #2453): the one marker of their steps, WorldLocation2 33429,
    # is the pad in Bio-Mech Facility Alpha that leads to the Phagelab, and the rules stood all 16 units on it. A recording has the
    # Caretaker in the Divergence behind that pad and the rest in the first hall of the lab: zone 2337 by the marker rows in
    # it, and 2336 up to its door.
    (1061, 41405, 8155): ((-1268.221436, -1020.610229, -5374.658691),
                          "where a recording of the quest has him (https://www.youtube.com/watch?v=Lrd1_zXyoVw, 1:50 to 2:36; "
                          "#2453): on WorldLocation2 34780 in the Divergence, facing as that row does",
                          'reference', {'area': 2299}),
    (1061, 41696, 8155): ((-767.0, -1032.504, -5407.0),
                          "inside the door of the Phagelab's first hall, where a recording of the quest has one lit ("
                          "https://www.youtube.com/watch?v=Lrd1_zXyoVw, 4:04; #2453); its spot, within a few metres: guess",
                          'guess', {'area': 2337}),
    # (Two in the doorway, and two in the hall.)
    (1061, 50457, 8156, (-1026.562, -4095.991)): ((-780.0, -1032.183, -5378.5), PHAGELAB_SEEN % '3:16 to 3:33', 'guess', {'area': 2336}, OWN_GROUND),
    (1061, 50457, 8156, (-1025.774, -4093.965)): ((-778.5, -1031.559, -5380.3), PHAGELAB_SEEN % '3:16 to 3:33', 'guess', {'area': 2336}, OWN_GROUND),
    (1061, 50457, 8156, (-1023.562, -4092.991)): ((-736.1, -1031.623, -5366.7), PHAGELAB_SEEN % '3:16 to 3:58', 'guess', {'area': 2337}, OWN_GROUND),
    (1061, 50457, 8156, (-1021.181, -4097.817)): ((-745.8, -1030.696, -5361.3), PHAGELAB_SEEN % '3:44 to 3:54', 'guess', {'area': 2337}, OWN_GROUND),
    (1061, 50458, 8156): ([(-778.7, -1031.623, -5410.1), (-769.8, -1031.623, -5416.0), (-766.4, -1032.055, -5419.4), (-758.2, -1032.504, -5416.7)],
                          PHAGELAB_SEEN % '3:16 to 3:58', 'guess', {'area': 2337}, OWN_GROUND),
    # (The robots' platform in the middle of the hall: three stand close together there.)
    (1061, 41977, 8156): ([(-731.3, -1030.79, -5399.0), (-727.8, -1030.79, -5397.2)],
                          PHAGELAB_SEEN % '3:26 to 3:58', 'guess', {'area': 2337}, OWN_GROUND),
    (1061, 41991, 8156): ((-731.3, -1030.79, -5402.5), PHAGELAB_SEEN % '3:26 to 3:58', 'guess', {'area': 2337}, OWN_GROUND),
    (1061, 52072, 8156): ((-705.7, -1032.504, -5383.1), PHAGELAB_SEEN % '3:28 to 3:55', 'guess', {'area': 2337}, OWN_GROUND),
    (1061, 62248, 8156): ((-705.5, -1032.504, -5373.4), PHAGELAB_SEEN % '3:28 to 3:58', 'guess', {'area': 2337}, OWN_GROUND),
    (1061, 62249, 8156): ((-696.7, -1032.055, -5405.0), PHAGELAB_SEEN % '3:29 to 3:58', 'guess', {'area': 2337}, OWN_GROUND),
    # "Locating the Crash Site" (6613): 30560, Corrigan Doon - Private Spawn, takes it in and gives "Identifying the
    # Deceased" (6617, "The shuttle crash site in the Burning Wood") and 6644. The rule stood him on 6613's receiver
    # location, WorldLocation2 23597, the bar of Lightreach Mission, where the bar's Corrigan Doon (30140) stands too:
    # players saw two (GitHub #1957, report 2543). The quest text has him go with the player ("Summon him ... to assist
    # you", "Speak to Corrigan Doon at the Emerald Plains"); retail summoned this private copy by script. He stands at
    # the crash site, 3 m from the Sensor Array Scrap (30312) of the last step 10538.
    (22, 30560, 6613): ((-2049.3, -743.0872, -3769.503),
                        "stands at the shuttle crash site, 3 m from the captured Sensor Array Scrap (30312) of the quest's last step (10538, marker WorldLocation2 24544), at its height: 6613 summons him to go with the player ('Speak to Corrigan Doon at the Emerald Plains') and this copy gives 6617 for the crash site in the Burning Wood, whose corpses (marker 23609) are 90 m away; on the receiver location 23597 he stood in the bar of Lightreach Mission beside the bar's own Corrigan Doon 30140 (GitHub #1957, report 2543)"),
    # Units that stood more than 10 m from where players saw them in the live game (Jabbithole, medians of whole metres),
    # where the client has nothing against the sighting. The rules had only a marker or a neighbouring quest to go by. The
    # WorldZone ('area') is that of the client row nearest the new place, for those that left the one their rule gave them.
    # "The Collectors" (6639): the crate gives it "in the Diluvian Depths"; its rule stood it beside Agent Cognosa, who
    # takes in the quest before.
    (22, 30899, 6639): ((-662.0, -640.92, -3403.0),
                        "stands where Jabbithole's users saw the Crate of Eldan Technology (2 sightings), in the Diluvian "
                        "Depths, where the quest's text has the Ikthians keep it and 22 m from the step's direction entry "
                        "WorldLocation2 41903; on the receiver location of the quest before it stood 926 m away", 'reference',
                        {'area': 2922}),
    # "In Memory" (8813): Felis Gladedancer gives it at the Arboria Memorial Arboretum and takes it in there as a ghost
    # (46666); the rule stood her on her family's grave, where the player is sent.
    (51, 46605, 8813): ((2889.0, -929.0625, -2304.0),
                        "stands where Jabbithole's users saw Felis Gladedancer (2 sightings), where her ghost 46666, the "
                        "quest's receiver, stands: the two have opposite visibility prerequisites (18892, 18891), so a player "
                        "sees one of them; the first objective marker 37958 is the grave the quest sends the player to", 'reference',
                        {'area': 300}),
    (51, 35865, 3769): ((3695.0, -1031.375, -4489.0),
                        "stands where Jabbithole's users saw Mercenary Grimdred (1 sighting), 7 m from WorldLocation2 28085; the "
                        "first objective marker 48831 is the middle of the area the quest sends the player to (radius 273 m)",
                        'reference',
                        {'area': 23}),
    # "Emergency Support" (5916): Scientist Gim asks for help for the expedition at Leviathan's Rest (WorldLocation2
    # 19476), where the rule stood Gim too.
    (22, 12015, 5916): ((-4989.79, -935.8656, -156.05),
                        "stands on WorldLocation2 19475, 1 m from where Jabbithole's users saw Scientist Gim; the row after it, "
                        "19476, is the place of the people Gim sends the player to, 158 m away, where the rule stood Gim too",
                        {'area': 620}),
    # "Chomping at the Roots" (9257, Galeras daily): the giver stood in the middle of the crops.
    (51, 56681, 9257): ((6043.0, -904.1875, -2354.0),
                        "stands where Jabbithole's users saw Farmer Fieldstar (1 sighting), beside the field; the marker 43838 "
                        "is the field itself", 'reference'),
    # "Absence Makes the Parts Grow Fonder" (9149 and 9161, Grimvault): the marker 45698 is the middle of an area of
    # 80 m radius, at the bottom of a hole 30 m below the place where both torsos were seen, 10 m apart.
    (1061, 60163, 9149): ((2569.0, -1074.9375, -5444.0),
                          "stands on the ground where Jabbithole's users saw it (1 sighting; its twin of quest 9161 was seen 10 m "
                          "away); the marker 45698 is the middle of an area of 80 m radius", 'reference'),
    (1061, 60164, 9161): ((2564.0, -1074.0, -5453.0),
                          "stands on the ground where Jabbithole's users saw it (1 sighting; its twin of quest 9149 was seen 10 m "
                          "away); the marker 45698 is the middle of an area of 80 m radius", 'reference'),
    # "Cuisine Commando" (9110, Grimvault): four judges, and four rows in a line, one after the other in the table; each
    # judge was seen on one of them. They face the Cooking Area (marker 45707), as the rows do.
    (1061, 53538, 9110): ((3282.23, -972.625, -6080.33),
                          "sits on WorldLocation2 45230, the first of the judges' four seats (45230 to 45233), where Jabbithole's "
                          "users saw Judge Amberglow"),
    (1061, 53540, 9110): ((3286.22, -972.625, -6080.26),
                          "sits on WorldLocation2 45231, the second of the judges' four seats (45230 to 45233), where Jabbithole's "
                          "users saw Judge Brrko"),
    (1061, 53445, 9110): ((3290.32, -972.625, -6080.39),
                          "sits on WorldLocation2 45232, the third of the judges' four seats (45230 to 45233), where Jabbithole's "
                          "users saw Judge Vew"),
    (1061, 53541, 9110): ((3294.1, -972.625, -6080.32),
                          "sits on WorldLocation2 45233, the fourth of the judges' four seats (45230 to 45233), where Jabbithole's "
                          "users saw Judge Johnn"),
    (1061, 60197, 9110): ((3276.0, -972.625, -6078.0),
                          "stands where Jabbithole's users saw Emceebot Devin (1 sighting), at the end of the judges' row",
                          'reference'),
    # "Miner Cutoff" (5357; GitHub #1305). Jabbithole's users saw four bomb spots at each drill site, twelve places of a square
    # metre (Datacube creatures 2693, 2705, 2676; two rows a metre apart are one). The spot's model (creature display 37143,
    # PRP_Quest_Item_Placement_001) is a disc that stands upright, back flat, face forward, made for a wall (its sister _000
    # lies on the floor); on the ground it is sunk to the middle. In the client's geometry each of the twelve has a wall within
    # 0.9 m (Alice's fourth: 1.6 m): the drill, the fence, the solar generator or a container. Each hangs 7 cm before that
    # wall and faces out from it.
    (51, 45043, 5357): ([(2297.18, -977.32, -638.5), (2309.522, -980.9, -622.583),
                        (2314.488, -979.3, -653.474), (2321.0, -980.8, -644.5)],
                       BOMB_SEEN % 'Alice',
                       [(1.570796, 0.0, 0.0), (-2.302674, 0.0, 0.0),
                        (2.492043, 0.0, 0.0), (-3.141593, 0.0, 0.0)], 'reference', {'keep_height': True}),
    (51, 45046, 5357): ([(2477.0, -1002.02, -496.0), (2468.93, -1002.02, -496.4),
                        (2492.479, -1003.2, -478.667), (2477.027, -1001.0, -514.685)],
                       BOMB_SEEN % 'Bertha',
                       [(-3.141593, 0.0, 0.0), (1.570796, 0.0, 0.0),
                        (0.305879, 0.0, 0.0), (-2.749893, 0.0, 0.0)], 'reference', {'keep_height': True}),
    (51, 45047, 5357): ([(2531.552, -991.6, -360.474), (2532.494, -991.7, -368.485),
                        (2547.135, -990.4, -361.127), (2521.223, -992.2, -362.562)],
                       BOMB_SEEN % 'Chuck',
                       [(-2.498092, 0.0, 0.0), (0.378651, 0.0, 0.0),
                        (1.179096, 0.0, 0.0), (-1.480136, 0.0, 0.0)], 'reference', {'keep_height': True}),
    # "Brawn and Brains" (9183) and its Exile twin (9177): the Portable Generators that start their holdouts. The map has
    # one lying at each pillar; upright on the markers the units stood inside them (tools/placement_check). Bound to them
    # by ACTIVE_PROPS.
    (1061, 56101, 9183): ((4072.3066, -995.3466, -4852.3794),
                          PORTABLE_GENERATOR % 6066913, (-2.335241, -0.101848, -1.570796)),
    (1061, 56102, 9183): ((4192.7114, -995.3978, -4761.876),
                          PORTABLE_GENERATOR % 6066973, (-0.580726, -0.050218, -1.570796)),
    (1061, 56099, 9177): ((4137.479, -995.3499, -4937.5078),
                          PORTABLE_GENERATOR % 6067010, (2.657779, -0.088103, -1.570796)),
    (1061, 56100, 9177): ((4255.3784, -995.4091, -4847.8462),
                          PORTABLE_GENERATOR % 6067002, (0.747662, -0.065474, -1.570796)),
    # "Side Effects" (8076): the Exile's Field Journal Pages. The capture has the Dominion's (48500, quest 7752) alone; in a
    # recording of each quest the pages lie at the same four places (GitHub #3164).
    (22, 48498, 8076): ([(2089.768, -762.1816, -4331.333), (2088.826, -762.3403, -4298.244),
                         (2104.851, -762.1122, -4327.752), (2076.956, -761.5588, -4308.627)],
                        "where the Dominion's Field Journal Pages (48500, quest 7752) were captured, as in the recordings of "
                        'both quests (https://www.youtube.com/watch?v=y8lFgsju0HY&t=701, '
                        'https://www.youtube.com/watch?v=MjqQkQkxHg0&t=2184; GitHub #3164)',
                        [(-2.20559, 0.0, 0.0), (2.175148, 0.1411766, 0.169999), (-3.141593, 0.0, 0.0),
                         (1.858726, 0.06425838, -0.1663655)]),
    # "Buried Shinies! Exploding Mines!" (7149): the marker of the hand-in (WorldLocation2 27062, radius 12 m) has no facing.
    # Jabbithole's users saw Treasure Hunter Pallavi 2 m from it, and a recording of the retail quest shows her there with
    # Treasure Hunter Agni (`designed_scenery.json`), both facing west, the holdout's beacon on her left (#3465).
    (1061, 34752, 7149): ((3037.5, -805.875, 4465.5),
                          "where Jabbithole's users saw Treasure Hunter Pallavi at Infiltrator's Advance, on the terrain; she "
                          "faces west, as in a recording of the retail quest (#3465)", 1.570796, 'reference'),
}
# "Clear the Air" (8157), "Minutes to Madness" (8158) and "Capsules of Corruption" (8160), Phagelab Level 2 (WorldZone 2821,
# the pads 33440 and 33441): the client gives only the area, WorldLocation2 34723 (202 m in radius) for the vents and the
# capsules, 34724 (64 m, the big room at the end) for the scientists and the panels. These spots are ours: on the client's own
# flat floor, each with a walk from the pad 33440, vents and three panels by a wall, no enemy within 30 m of a pad, no object
# within 12 m of one.
PHAGELAB_2_SPOTS = {
    (1061, 42197, 8157): [
        (-315.38, -1021.40, -5566.38), (-264.38, -1022.00, -5398.38), (-366.38, -1022.30, -5446.38),
        (-264.38, -1022.00, -5489.88), (-409.88, -1031.00, -5461.38), (-528.38, -1029.80, -5443.38),
        (-466.88, -1030.50, -5437.38), (-502.88, -1039.20, -5362.38), (-333.38, -1036.70, -5323.38),
        (-424.88, -1036.70, -5284.38),
    ],
    (1061, 43109, 8158): [
        (-459.38, -1039.20, -5344.38), (-397.88, -1036.70, -5288.88),
    ],
    (1061, 62251, 8158): [
        (-388.88, -1036.80, -5369.88), (-456.38, -1039.20, -5285.88),
    ],
    # One of each of the four panels.
    (1061, 42470, 8158): [(-451.88, -1039.20, -5344.38)],
    (1061, 51778, 8158): [(-360.38, -1037.00, -5318.88)],
    (1061, 51779, 8158): [(-453.38, -1039.20, -5273.88)],
    (1061, 51780, 8158): [(-405.38, -1037.60, -5362.38)],
    (1061, 42225, 8160): [
        (-292.88, -1021.80, -5570.88), (-351.38, -1022.00, -5398.38), (-264.38, -1022.00, -5464.38),
        (-348.38, -1022.00, -5483.88), (-282.38, -1022.00, -5398.38), (-409.88, -1030.00, -5444.88),
        (-523.88, -1030.70, -5477.88), (-505.88, -1029.30, -5407.38), (-468.38, -1030.70, -5455.38),
        (-507.38, -1039.20, -5353.38), (-333.38, -1036.70, -5344.38), (-423.38, -1036.80, -5294.88),
    ],
}
# (The scientists are on their own ground: they fight as any enemy there.)
CORRECTED_PLACES.update({
    key: (spots, "the client gives only the area of WorldLocation2 %d; this spot in it is ours, on the client's own "
                 'floor: guess' % (34724 if key[2] == 8158 else 34723), 'guess',
          *([OWN_GROUND] if key[1] in (43109, 62251) else []))
    for key, spots in PHAGELAB_2_SPOTS.items()})
# The Caretaker's other self (42697; 41405 stands in the Divergence, above, and in Phagelab Level 2, `designed_scenery.json`)
# takes 8158 to 8161, 8355 and 8604 and gives 8159: the completion direction of 8158 (QuestDirection 796) leads to
# WorldLocation2 40970 in Phagelab Level 3. He stood at the receiver location of 8355, 19463, which is in world 51, in no zone
# of the quest; 8355 and 8604 are offered and taken by a call.
CORRECTED_PLACES[(51, 42697, 8355)] = (
    (1061, (-1161.436, -1038.625, -5332.324)), 'the completion direction of 8158 leads to WorldLocation2 40970 in Phagelab '
                                               'Level 3; the receiver location of 8355 is in another world',
    0.816348, {'area': 2348})  # as 40970 faces
# Exo-Lab Z42 (8996): of the units round the Catalyst Room's marker, a Progress Panel and the Red Catalyzer come to stand on
# the rim of the room's round platform, 0.36 m higher than the marker.
CORRECTED_PLACES.update({
    key: (spot, "at the height of the platform under it in the client's map")
    for key, spot in {
        (1061, 52832, 8996, (1706.307, -4809.334)): (1706.307, -1252.568, -4809.334),
        (1061, 53001, 8996): (1708.083, -1252.568, -4809.615),
    }.items()})
# Exo-Lab Y23 (9005): the same of its Catalyst Room, and the Synthesized Weapon's marker is 1.2 m over the platform it belongs on.
CORRECTED_PLACES.update({
    key: (spot, "at the height of the platform under it in the client's map")
    for key, spot in {
        (1061, 54338, 9005, (1706.309, -5457.208)): (1706.309, -1253.832, -5457.208),
        (1061, 54340, 9005): (1708.037, -1253.831, -5457.481),
        (1061, 54345, 9005): (1994.957, -1253.407, -5450.07),
    }.items()})
# Quest units a map script spawns when their moment comes: (creature, quest) -> the reason written to `unplaced`, which begins
# with the script's module name (tools/day_one/quest_path.py reads it there). `leave_to_scripts` takes out the ones a rule has
# placed.
SCRIPT_SPAWNED = {
    (30600, 6625): 'BezgelorWorld.Scripts.SuspiciousBushes brings one out of each Suspicious Bush (GitHub #4185)',
    (21678, 5263): 'BezgelorWorld.Scripts.AvrasLair spawns her for the player who comes to meet her (GitHub #3576)',
    (26436, 5918): 'BezgelorWorld.Scripts.EldanDecryption spawns it for the player who activates the inactive one (GitHub #1337)',
    (20478, 5057): 'BezgelorWorld.Scripts.SomeTestingRequired spawns it for the player who has heard Vikmos and Avra (GitHub #2465)',
    (20479, 5057): 'BezgelorWorld.Scripts.SomeTestingRequired spawns it for the player who has heard Vikmos and Avra (GitHub #2465)',
    (20480, 5057): 'BezgelorWorld.Scripts.SomeTestingRequired spawns it for the player who has heard Vikmos and Avra (GitHub #2465)',
    (20481, 5057): 'BezgelorWorld.Scripts.SomeTestingRequired spawns it for the player who has heard Vikmos and Avra (GitHub #2465)',
    # Vicious Vlogg on his way to Spigo, and the Destroyerbot at its last stop (a retail recording, GitHub #3907).
    (28108, 6182): 'BezgelorWorld.Scripts.BringingBackTheBounty walks him to Spigo for each player on the quest',
    (28483, 6182): 'BezgelorWorld.Scripts.BringingBackTheBounty spawns it at the seventh Smack',
    # Vicious Vlogg's ship in the air over Farside (GitHub #4015).
    (27759, 6181): 'BezgelorWorld.Scripts.LightTheSky spawns it for the player in the starship',
    (27759, 6518): 'BezgelorWorld.Scripts.LightTheSky spawns it for the player in the starship',
    # Purifier Mark I and II come out of their chambers once the Avatar Control Panel is used, one after the other (a retail
    # recording and a client test).
    (21009, 4828): 'BezgelorWorld.Scripts.ExoLab14Purifiers spawns it once the Avatar Control Panel is used',
    (21571, 4828): 'BezgelorWorld.Scripts.ExoLab14Purifiers spawns it once Purifier Mark I (21009) is dead',
    (36265, 7376): 'BezgelorWorld.Scripts.ExoLabXc42 spawns him in the cube room of Exo-Lab XC42 (GitHub #2598)',
    (36265, 7377): 'BezgelorWorld.Scripts.ExoLabXc42 spawns him in the cube room of Exo-Lab XC42 (GitHub #2598)',
    (33665, 6597): 'BezgelorWorld.Scripts.RavingRavenok spawns her once the bait lies on the Bait Rock (GitHub #3847)',
    (56244, 9188): 'BezgelorWorld.Scripts.EightLeggedHeelTurn spawns her for the player who frees her (GitHub #3060)',
    # (Jabbithole's two sightings of him are the cocoon's place and one on his way out: the rule stood him between them.)
    (56098, 9191): 'BezgelorWorld.Scripts.EightLeggedHeelTurn spawns him for the player who frees him (GitHub #3060)',
    (17621, 4766): 'BezgelorWorld.Scripts.ShowAndTell spawns him in the cage for the player who has talked to Mesmer Radu (GitHub #3966)',
    (33720, 6972): 'BezgelorWorld.Scripts.CaretakerShowdown spawns him for the player who reaches the silo (GitHub #2502)',
    (33887, 6972): 'BezgelorWorld.Scripts.CaretakerShowdown spawns him for the player as the showdown ends (GitHub #2502)',
    # The Greenbough Guardian of the Shrine of the Guardian, and the one of the same name for another call (retail recordings:
    # nobody stands there before the call, nor at Woodhaven, where 47728's marker is the end of the ride).
    (31734, 6805): 'BezgelorWorld.Scripts.JourneyToWoodhaven spawns it for the player who calls it (GitHub #1295)',
    (47728, 6805): 'BezgelorWorld.Scripts.JourneyToWoodhaven spawns it for the player who calls another (GitHub #1295)',
}
# Units a zone script spawns when their moment comes, so no designed spawn stands for them: (world, creature, quest).
# "Spy Hunter" (5075; GitHub #3741): the saboteur of the step (21599) comes out only when the player's device finds the hidden one
# (19899, SIGHTED_HIDDEN_UNITS; BezgelorWorld.Scripts.CovertATron).
SCRIPTED_UNITS = {(51, 21599, 5075)}
# Units the rule places on a marker although the same creature already stands where the quest sends the player:
# (world, creature, quest). "Confronting the Caretaker" (4899) is handed in to the Caretaker inside Exo-Lab 14 (18409,
# placed for 4828 above); its marker is the lab's door on the surface, 160 m above, where a second Caretaker stood
# (a client test).
# The Sunken Temple (6794): its receiver location (WorldLocation2 24552) is the door on the bed of Lake Larallen, the way
# to Artemis Zin (31857), who stands captured in the temple. A second one stood in the doorway, under water; two
# recordings of the live game have nobody there (youtube jI__2rhHVUw at 2:23:00, sS__6KsjlCk at 0:50; GitHub #3715).
PLACED_ELSEWHERE = {(51, 18409, 4899), (22, 31857, 6794)}
# The target of the Soldier mission "Kill the Protector" (1029; a path mission's units have quest 0): Eldan Protector Mark II
# walks the upper floor of Exo-Lab 14 (designed_scenery.json), as its briefing says ("Enter the exo-lab", text 201996) and where
# Jabbithole's users saw it 90 times (https://datacube.nexus/#/creatures/8477), never outside. The mission's marker is the lab's
# door on the surface; the one the rule stood there killed Rusty and Bolt, 13 m away, with its area spells (#3602).
PLACED_ELSEWHERE |= {(51, 23850, 0)}
# Avra Darkos offers "Breaking and Entering" (5078) and takes it in over the datachron (CommunicatorMessages 2009 and 2010 deliver
# it, Quest2 flag 0x8). The giver 19935 stood in Thermock Hold and the receiver 20767 in the informant's house: three recordings
# show nobody there (https://www.youtube.com/watch?v=hVUE_kVAb2I&t=900s, https://www.youtube.com/watch?v=NuFSMnbOvRQ&t=551s,
# https://www.youtube.com/watch?v=pMD7xT6GlF4&t=2192s), and Jabbithole's users never saw her in the town (GitHub #3743).
PLACED_ELSEWHERE |= {(51, 19935, 5078), (51, 20767, 5078)}
# Perfect Blemishes (9002) and its Exile twin Components for Life (8994): what comes out of a used Terrain Tremor. The
# "Grimwort - Base" 52631 is an invisible unit, the ground it grows from (BezgelorWorld.Scripts.TerrainTremors).
SCRIPTED_UNITS |= {(1061, creature, quest) for creature in (52631, 52647, 53452) for quest in (8994, 9002)}
# The quests aboard the two crashed ships of Western Grimvault (GitHub #3267, #2536) have map markers that show the ship's
# door (WorldLocation2 32779, 38258), or a place aboard the other faction's ship (the Exiles' 8096 and 8831 are marked in the
# Fist of Azrion): the rules stood their units in the open or in the wrong ship. They stand aboard, in `crashed_ships.json`.
PLACED_ELSEWHERE |= {(1061, creature, quest) for quest, creatures in {
    7681: (38200,), 7682: (37853, 38120, 38149, 39985, 39993, 39996),
    7683: (37856, 50579, 50494, 50495, 50496, 50497, 62236),
    8095: (40389,), 8096: (37853, 40392, 46859), 8097: (40491, 58526), 8098: (46817,), 8099: (40731, 46952),
    8831: (47678, 47682), 8848: (51319,),
}.items() for creature in creatures}
# Ashella Sunfell "COMM ONLY" calls to offer Cryoship Down (8094; CommunicatorMessages 5017 delivers it): nobody stands there.
PLACED_ELSEWHERE |= {(1061, 59879, 8094)}
# The hoverbikes of "Road Kill" (5535 Exile, 5722 Dominion; #3729) stand in designed_scenery.json, one on each quest's marker: the
# rule stood both on the Exiles', where Jabbithole's users saw only the Exiles' (Datacube creatures/519, creatures/4599).
PLACED_ELSEWHERE |= {(51, 24340, 5535), (51, 46129, 5535)}
# Drusera (52445) offers "The Never-Ending Corruption" (9013) and takes it in by her calls (CommunicatorMessages 5134; "Report
# to Drusera via your Datachron"). Its first marker is the floor that breaks, where a recording shows nobody (GitHub #3265).
PLACED_ELSEWHERE |= {(1061, 52445, 9013)}
# Drusera of the call that offers "Straining to be Heard" (8873; CommunicatorMessages 4998 delivers it), "Quest Giver (Comm
# Only)" in the client's own words: nobody stands at the Mysterious Portal in Illium in a recording of "Opening Doors"
# (https://www.youtube.com/watch?v=E7QR8vuJqHA&t=173s, and &t=1224s after it).
PLACED_ELSEWHERE |= {(22, 48664, 8873)}
# Researcher Anton of the forcefield in Research Camp Echo (58789, "Reckless Research" 8077, `designed_scenery.json`), whom the
# reward pane of "Subdue Researcher Anton" (7752, 8076) names. The one they subdue is captured at their marker (58772,
# BezgelorWorld.Scripts.SideEffects): players saw two (GitHub #3164, report 3605).
PLACED_ELSEWHERE |= {(22, 58789, quest) for quest in (7752, 8076)}
# The same for one of several units a quest's rules placed: (world, creature, quest, (x, z)). "An Ooze Ate My Lover!"
# (8044): Vessa Farwander 40081 was captured at (1720.9, -649.6), where Jabbithole's users saw her too (Datacube
# creatures/12894); its alternate receiver location 32167 is 78 m from there, and nobody saw her on it.
# Chancellor Juro Takigurian (61415) takes "Opening Doors" (8870) in the Enigma Chamber, where he stands; the guess beside
# that Drusera put a second one at the portal, where the same recording shows none.
PLACED_ELSEWHERE_AT = {
    (1061, 40081, 8044, (1660.714, -698.906)),
    (22, 61415, 8873, (-3675.949, -1045.352)),
}

# Elyona the Mad (9017): dead at 2:08 and back at 3:21 of a recording that shows her alive at 0:31
# (https://www.youtube.com/watch?v=4hUPQHcs774), so 73 to 170 s after her death. Two minutes is a guess in between.
# The Dreadwatcher (55019, the last boss of the public event "Siege of the Lightspire", for a group of 20 or more; GitHub #4169):
# the server does not run the event, and he stands for the Soldier mission that asks for him (3249). An hour is our choice.
KILL_RESPAWN_MS = {52295: 120_000, 55019: 3_600_000}

# People to speak with who come back when they are killed (NPCs do not otherwise): the six who may lead the band of "Fallen
# Stars" (9618, 9621), and the camps of the ooze quests (7964, 8044), where Furlo Gre and Vessa take the quest in,
# and the later Lead Scientist Armin (16814), whose earlier copy is out of view of those who need him. A player of the other faction's quest sees them too, and can kill them.
RESPAWNING_NPCS = {63620, 64909, 64914, 65070, 65072, 65074, 39135, 39136, 40080, 40081, 16814}

# Units that walk a spline of the client's (Spline2), as captured spawns do: (world, creature, quest) -> (spline, client
# spline mode, pace in m/s, why).
PATROLS = {
    # "Fallen Stars" (GitHub #3061): the ring of 18 m round the Exanite Resonance Tower that begins at the step's marker
    # (WorldLocation2 46995). Mode 2 goes round and round; the table's frame times are the distance along it, so the pace
    # is a guess.
    (1061, 65056, 9621): (20835, 2, 3.0, "goes round Spline2 20835, which begins at the marker and on which Jabbithole's "
                                         "users saw her some 80 times; her pace, 3 m/s, is the most common one of "
                                         "captured patrols, a guess"),
    (1061, 64887, 9618): (20835, 2, 3.0, "goes round Spline2 20835, which begins at the marker, as her twin 65056 of the "
                                         "Exiles' quest does; her pace, 3 m/s, is the most common one of captured "
                                         "patrols, a guess"),
}
# Units sent at the height they were given (`keep_height`): created with the client's default movement state, the
# client lowers a unit onto what is under it. Exo-Lab 14's Cage Panels hang on a pillar: a client test saw one of a
# pair drop to the floor while the other stayed at its height. Gizmo's parts (`UNITS_OF_DIRECTION`) would lie at the foot
# of their rocks. Prisoner Rodaeus would lie under his table for a client that is sent him before it (GitHub #1461).
KEEP_HEIGHT = {(51, 20368, 5112), (51, 52811, 5112), (51, 35249, 5261), (51, 16838, 5500), (1061, 70247, 9958), (1061, 70248, 9958),
               (1061, 70249, 9958), (22, 25337, 3753)}
# Units of CORRECTED_PLACES bound to a prop of the client's map (`active_prop_id`, the prop's id): the client draws the
# unit in place of that prop (BezgelorWorld.PropBindings). The correction gives the prop's own place and turn, so the unit
# is sent at its height too (`keep_height`: a tilted unit is lowered and set upright without it).
ACTIVE_PROPS = {
    (1061, 52589, 9014): 7090994534983,
    (1061, 56101, 9183): 6066913,
    (1061, 56102, 9183): 6066973,
    (1061, 56099, 9177): 6067010,
    (1061, 56100, 9177): 6067002,
}
# The near end of a pair of teleport consoles whose far end the capture has: the console's activate spell sets a player
# down in the room (its Teleport effect's WorldLocation2), and the far console's spell sets them down here again. Quest ->
# (console, far console, where the first lands, where the second lands, height, why).
# "Batteries Not Included" (9585, step 18308): the Tech-Cache Mu (63661) stands in a room 820 m over the Bio-Mech Facility
# of Grimvault that has no other way in; the capture has the far console (63679) and not this one (63668).
TELEPORT_CONSOLES = {
    9585: (63668, 63679, 46843, 46844, -1115.48,
           "on the Eldan teleporter pad of the client's map (its top at y -1117.18), as high over it as the captured console "
           "over the floor of the room (1.70 m)"),
}
# The clues to the three codes of "Batteries Not Included" (9585, step 18308). No capture, marker or archived page has
# them; what they say (LocalizedText 596843, 596879 to 596881; Scripts.TechCacheClues) names the cache each is for, so
# each stands on the open floor beside it. The four crystals (named 2, 12, 72 and 432) are on the four crystals the
# client's map has round Tech-Cache Omega, on the side away from it. (world, creature, position, zone, height kept, why).
CACHE_CLUES = {
    9585: [
        (1061, 63737, (1852.39, -936.84, -2208.6), 2128, False,
         "what it says (text 596843), dialled on a telephone's keys, is the code of Tech-Cache Alpha: on the floor 3.4 m "
         "from it: guess"),
        (1061, 63741, (-1348.0, -1117.65, -3905.2), 4262, False,
         "the numbers it says (text 596880) add up to the code of the Teleport Console: on the floor 3.5 m from it: "
         "guess"),
        (1061, 63747, (-1352.5, -1117.65, -3910.2), 4262, False,
         "the explorer whose notes speak of a console with a code: on the floor 3.4 m from the Teleport Console: guess"),
        (1061, 63739, (-1351.0, -1117.65, -3911.2), 4262, False,
         "the notes speak of a console with a code: beside the explorer: guess"),
        (1061, 63740, (3325.5, -926.25, -6699.0), 2953, False,
         "the series it speaks of (text 596879) is the four crystals', and the next in it the code of Tech-Cache Omega: on "
         "the floor below it: guess"),
        (1061, 63663, (3336.38, -916.2, -6728.13), 2953, True,
         "on one of the four crystals of the client's map round Tech-Cache Omega (which of them: in turn): guess"),
        (1061, 63664, (3319.27, -916.2, -6719.28), 2953, True,
         "on one of the four crystals of the client's map round Tech-Cache Omega (which of them: in turn): guess"),
        (1061, 63665, (3328.22, -916.2, -6702.27), 2953, True,
         "on one of the four crystals of the client's map round Tech-Cache Omega (which of them: in turn): guess"),
        (1061, 63736, (3345.23, -916.2, -6711.12), 2953, True,
         "on one of the four crystals of the client's map round Tech-Cache Omega (which of them: in turn): guess"),
    ],
}
# Units of a path mission the captures lack whose place the client's map gives: mission -> (world, creature, position, yaw,
# zone, checklist index, provenance, why). "Power of the Resonator" (3242, Scientist, The Defile) scans four towers (indices
# 0 to 3, captured), then two Eldan Generator Controllers (5 west, 4 east: Prerequisite 33679 and 33680 of the two), which the
# capture, taken before a tower was scanned, does not have. A spawn on a console of the map faces half round from the prop, as
# the captured Power Infuser Control Panel (56579) does on its own.
MISSION_UNITS = {
    3242: [
        (1061, 56563, (4214.28, -985.929, -4738.605), -1.508, 4181, 5, 'derived',
         "on the console prop (prp_controlpanel_eldan_towermonitor_000) 0.6 m from Jabbithole's sighting (4214, -4738)"),
        (1061, 64849, (4261.244, -985.93, -4788.777), -3.0915, 4181, 4, 'derived',
         "on the console prop (prp_controlpanel_eldan_towermonitor_000) 0.8 m from Jabbithole's sighting (4261, -4788)"),
        (1061, 65757, (4212.79, -984.28, -4734.71), 0.0, 4181, None, 'guess',
         'on the loose wire of the map nearest to the western controller (prp_wire_eldanwireparts_002): guess'),
        (1061, 63785, (4265.67, -984.29, -4793.95), 0.0, 4181, None, 'guess',
         'on the loose wire of the map nearest to the eastern controller (prp_wire_eldanwireparts_008): guess'),
    ],
}
# Repeatable (daily and periodic) quests are left out of the rules by default: there are 650 of them
# in the band and none was ever placed. These are placed anyway, each with the reason. The audit
# (docs/design/quest-gear-audit-16-20.md) found "Chomping at the Roots" (Galeras level 20, Oakby Farm
# daily) with a giver, a hand-in and three crop objects that stand in no world, and the data to place
# them (an objective marker in world 51).
PLACED_REPEATABLES = {
    9257: 'Galeras level 20 daily: giver Farmer Fieldstar and the Pumpkin, Radish and Corn objects, objective marker in world 51',
    # The audit for levels 26-30 (docs/design/quest-gear-audit-26-30.md): the Whitevale "Special Delivery" dailies (Exile 5837,
    # Dominion 9105) have an activate objective (8766 / 16448) whose targets 26429, 26667, 26668 (TargetGroup 6286) stand in no world,
    # and an objective marker (WorldLocation2 19297).
    5837: 'Whitevale level 26 daily (Exile): three delivery objects 26429, 26667, 26668, objective marker 19297',
    9105: 'Whitevale level 26 daily (Dominion): the same objects, objective marker 19297',
    # Production, 2026-12-06: 46 characters held it, none ever handed it in; nobody stood at the hand-in.
    9645: "Rock 'Em Shock 'Em, Thayd level 10 (Shade's Eve): giver and receiver Game Facilitator 65383 at the receiver location 47258",
    # Production, 2026-12-10 (#1058): the taste-test step (objective 18316, SucceedCSI on the Festive Mystery Drink 63439)
    # has no spawn in the captured or generated world, so the drink never appears. Its objective marker is WorldLocation2 46903.
    9586: "Mixing Mayhem, Thayd level 12 (Shade's Eve): the Festive Mystery Drink 63439 at the taste-test step's marker 46903",
    # The Dominion twin (zone 2191, Auroria, world 22): its three gather steps (18317-18319, the same TargetGroups 10726, 10727
    # and 10789 as the Exile steps 18404-18406) and its drink step 18320 (marker 46901) have markers in world 22, where none of
    # the creatures 63430, 63745, 63746 or 63439 has a spawn (the captured ones are Shindig Hollow's, world 51).
    9587: "Mixing Mayhem, Auroria level 12 (Shade's Eve, Dominion): the gather targets 63430, 63745, 63746 at their markers "
          "47243, 47221-47224, 47239-47241 and the Festive Mystery Drink 63439 at the Parade Grounds marker 46901",
    # GitHub #1194: the quest counts eight Will o' Whims, which stood in no world (each city has a creature of its own),
    # and the Dominion giver and receiver, Sergeant Akida 65409, stood nowhere either.
    9686: "Terror in the Sky, Thayd level 15 (Shade's Eve): the Will o' Whims 65430 at the Arborian Gardens markers 47585-47587",
    9687: "Terror in the Sky, Illium level 15 (Shade's Eve, Dominion): the Will o' Whims 65425 at the Legion's Way markers "
          "47185-47188, giver and receiver Sergeant Akida 65409 at the receiver location 47588",
    # GitHub #1210: the twins share their units; the soldiers a Dominion player rescues are the ones an Exile kills.
    9318: "Assemble Your Crew, The Defile level 50 daily (Exile): the Crisis Crew 56969, 56971-56975 to rescue and the "
          "Striketeam 56976-56981 to kill at the Havoc's Threshold markers 44019-44022",
    9323: "Assemble Your Crew, The Defile level 50 daily (Dominion): the same units, the other way round",
    # GitHub #2562: the second Surge Beacon Placement (36373, Creature2 "Q7488 - Surge Beacon Placement_TWO"). Jabbithole's
    # users saw the first one (36371, the same name) at both overlooks; since #2686 the two share the sightings, so 36373
    # stands there from them and this entry places nothing while it does.
    7488: "Electrical Disturbance, Crimson Badlands level 50 daily: the second Surge Beacon Placement 36373 at objective "
          "13569's marker 28609",
    # GitHub #3061: only the Webbed and the Devoured Singer of the Exiles' quest are captured; nobody else of the band stood anywhere.
    9621: "Fallen Stars, The Defile level 50 daily (Exile): the Sticky, Desynced and Lead Singer 65054, 65056, 65057 at their "
          "steps' markers 46989, 46995, 46789, and the three who may lead the band, 65070, 65072, 65074, in Hope's Dare",
    9618: "Fallen Stars, The Defile level 50 daily (Dominion): the five singers 63555, 64847, 64870, 64887, 63616 at the same "
          "markers, and the three who may lead the band, 63620, 64909, 64914, in Final Light",
}

# Quests whose several units of one creature may stand near each other (the 40 m same-creature spacing, `NEARBY`, is
# waived): a gather step of count 6 on four markers needs six nodes, and the spacing would drop the second unit of a
# marker's ring (the client's count would then be out of reach, with respawn 60 s, on four nodes). Quest -> why.
CLUSTERED_QUESTS = {
    9587: 'Mixing Mayhem (Dominion): steps 18318 and 18319 collect 6 of one plant or bug from three or four markers',
}

# Designed spawns that a switch in bezgelor_world (config :bezgelor_world, <switch>: false) leaves out:
# a placement the tool makes where retail's own spot is not known, so it can be turned off without a
# data change. Quest -> the switch its entries carry (BezgelorWorld.DesignedSpawns, `switch`).
SWITCHED_QUESTS = {
    9586: 'mixing_mayhem_drink',
    9587: 'mixing_mayhem_dominion',
    8818: 'fezar_units',
}

# Quests whose objective units stand at the quest's own markers even though the creature already stands elsewhere
# in the world: the rules take a creature that has a spawn in the world as placed, which suits a quest and its
# faction twin standing at one place, not a twin whose giver and markers are 90 m away. "An All-Consuming Passion"
# (Dominion 8818, GitHub #969): its Dazed Mutation 46429, Loving Mutation 46525 and Tunneling Mutation 56504 are the
# units the Exile twin 8806 (Varill Goldwood, WorldLocation2 37879) placed first, 90 m from Fezar (37974), where the
# lure and the reunion are, and from the kill marker 43637. A creature counts as placed here when one stands within
# `radius + NEARBY` of the objective's marker. Quest -> why. Switched (`SWITCHED_QUESTS`).
OWN_MARKER_QUESTS = {
    8818: 'the Dominion twin of 8806: Fezar and the markers stand 90 m from the units placed for the Exile Varill Goldwood',
}


def repeats(q):
    """Is the quest repeatable (Quest2 questRepeatPeriodEnum) and not one of PLACED_REPEATABLES?"""
    return q.get('questRepeatPeriodEnum', 0) != 0 and q['ID'] not in PLACED_REPEATABLES
# The zones a character levels through (WorldZone names); chain quests of other zones are not placed. Arcterra and
# Star-Comm Basin are listed so their quests are considered, but their worlds (3335, 2979) have no spawns: their units are
# listed unplaced, with that reason. Farside's world (1421) has the Jabbithole sightings (`world_zone_spawns`).
LEVELLING_ZONES = {'Northern Wilds', 'Algoroc', 'Celestion', 'Everstar Grove', 'Crimson Isle', 'Levian Bay', 'Deradune', 'Ellevar', 'Galeras', 'Auroria', 'Whitevale',
                   'Wilderrun', 'Farside', 'Murkmire', 'Malgrave', 'Grimvault', 'Arcterra', 'Star-Comm Basin',
                   'Northern Wastes', 'Crimson Badlands'}
# The capital cities hold the same faction's low-level quests (the coverage sweep covers them).
CAPITAL_ZONES = {'Thayd', 'Illium'}

# Designed values (docs/design/designed-values.md "Designed spawns").
RING_MIN, RING_MAX = 3.0, 12.0   # units from the marker for several spawns on one marker
MAX_SPAWNS_PER_OBJECTIVE = 12
# A checklist objective (QuestObjectiveType 14, ActivateTargetGroupChecklist) counts one bit per unit, the unit's
# QuestChecklistIdx (`BezgelorWorld.Quest.ChecklistIndex`): a respawned unit has the same bit and counts no more, so
# such an objective needs `count` units standing, not MAX_SPAWNS_PER_OBJECTIVE (The Storm's Power 6576, objective
# 10373: 13 emitters to disable, 12 placed, every player stopped at 11). Only a count the 32-bit mask can hold: a
# larger one (4745's objective 7355, 99) is not one bit per unit, and keeps the plain cap.
CHECKLIST_TYPES = (14,)
PATH_CHECKLIST_TYPES = (14, 17)
MAX_CHECKLIST_UNITS = 32
# A unit that counts for several of its objective: objective -> how many (`BezgelorWorld.Quest.ObjectiveRules.pieces/1`).
# "Leave No Man Behind" (4799): each Fence Control Panel opens a pen of four captives and three do the step of ten, as a
# recording of the retail quest shows; the capture has all six panels.
# "The Truth Comes Out" (3753): the one Prisoner Rodaeus on the interrogation table is used until the count of nine is
# full (`BezgelorWorld.Scripts.TruthComesOut`), as two recordings of the retail quest show.
COUNTED_PER_UNIT = {6692: 4, 4822: 9}


def spawn_target(o, count):
    """How many units an objective of `count` gets: `count`, at most MAX_SPAWNS_PER_OBJECTIVE (a longer count is
    covered by the respawn), or all of `count` for a checklist objective of at most MAX_CHECKLIST_UNITS, which a respawn
    cannot cover. A unit that counts for several (COUNTED_PER_UNIT) is needed that much less often."""
    if o['ID'] in COUNTED_PER_UNIT:
        return math.ceil(count / COUNTED_PER_UNIT[o['ID']])
    if o.get('type') in CHECKLIST_TYPES and count <= MAX_CHECKLIST_UNITS:
        return count
    return min(count, MAX_SPAWNS_PER_OBJECTIVE)
# Path mission targets the capture has too few of, at the places the Jabbithole archive saw the others: mission ->
# (creature, area id, how the archive is cited, places). A place is (position, facing, prop): x and z are the middle of
# the archive's square metre and y the client's own floor there, or, for a unit that is a prop of the client's map, the
# prop's own place, facing and id (ActivePropId).
SIGHTED_MISSION_UNITS = {
    # "RESCUE OP: Buried Treasure Seekers" (Wilderrun) counts six Lopp Burrows; the capture has the five in the north of
    # Crushstone Cavern. The archive has eight: those five and three in the south. A recording of the live game
    # (youtube.com/watch?v=PQ_c7IiRzyk, 2015, 1:13:12) marks two more burrows while the sixth is dug up, so eight stood
    # at once. (The captured five stand 0.0 to 0.6 m above the cavern's floor.)
    2303: (39625, 1402, 'Datacube creatures 7214 and 29085', [
        ((3407.5, -872.97, -4704.5), 0.0, None),
        ((3438.5, -873.69, -4695.5), 0.0, None),
        ((3444.5, -874.85, -4718.5), 0.0, None),
    ]),
    # "OPERATIONS: Lingering Night" (Celestion) counts a Stuffed Yeti, a Science Trophy and a Photo Album, one each; the
    # capture lacks the album.
    1851: (34284, 0, 'Datacube creature 7968', [((3657.5, -840.06, -2702.5), 0.0, None)]),
    # "OPERATIONS: Ikthian Probe Data" (Ellevar) counts six Ikthian Data Panels; the capture has two of the archive's
    # seven. Both are control panels of the Diluvian Depths' own layout, bound to them; the other five sightings are the
    # square metres of five more such panels, taken here with their places and ids.
    3162: (53122, 37, 'Datacube creatures 6231 and 30355', [
        ((-615.654, -653.561, -3634.041), -1.7285, 23394688136181),
        ((-623.960, -659.391, -3579.064), -0.8829, 23901494277109),
        ((-787.932, -640.856, -3562.202), -2.4824, 24743307867125),
        ((-742.818, -639.404, -3518.494), -1.2864, 24953761264629),
        ((-597.648, -643.388, -3406.065), 0.1739, 23429047874549),
    ]),
}
# What the defence fights of Farside's quests begin with, or have beside it, that the Jabbithole archive has at another
# place, under another creature or not at all (it keys a unit by its name): (quest, creature, role, area id, place, yaw,
# prop of the client's map it is (ActivePropId), what it rests on, provenance). A place is a WorldLocation2 row or a
# point (x, y, z): the prop's, or on the client's terrain.
FIGHT_UNITS = [
    (7940, 38659, 'activate', 2032, (5063.37, -986.51, -1286.28), 1.1938, 2404206,
     "the console at the foot of the Flamewalkers' pit, the map's own prop 2404206, of the model of this unit "
     '("firewalker console - q7940 holdout start"); a recording shows it used there '
     '(https://www.youtube.com/watch?v=H9FYIfKf7dA&t=640)', 'reference'),
    (8006, 40031, 'activate', 2032, (5080.72, -986.51, -1818.68), 1.9162, 2403990,
     "the console at the foot of the Dominion's pit, the map's own prop 2403990; a recording shows it used there, under this "
     "unit's name, red before the fight and green during it (https://www.youtube.com/watch?v=qH9foYuzoBc&t=436). The "
     'archive saw the unit 1.4 m from it', 'reference'),
    (7744, 38707, 'activate', 2030, 30783, -2.356, None,
     'WorldLocation2 30783, the marker of the step this pioneer begins ("Exile Pioneer 3 - Q7744"); the archive has two '
     'pioneers of this name within 14 m, as 38704, the first group\'s', 'derived'),
    (7744, 40139, 'display', 2030, (4279.02, -908.93, -1377.09), 0.785, None,
     'beside the pioneer who begins the fight ("Exile Pioneer 3 - Q7744 Flavor"), as a recording shows the two '
     '(https://www.youtube.com/watch?v=MZImxQcGYB4&t=311); the spot is read by eye, to about 1 m', 'derived'),
    (7745, 40142, 'display', 2031, (4263.5, -897.94, -1711.1), 0.507, None,
     'beside the settler who begins the fight ("Dominion Settler 3 - Q7745 Flavor"), as a recording shows the two '
     '(https://www.youtube.com/watch?v=7yKLNXQ9EcU&t=6112); the spot is read by eye, to about 1 m', 'derived'),
    (6463, 43729, 'activate', 1423, 35768, 0.0, None,
     'WorldLocation2 35768, the marker of the step this flamethrower begins ("Q6463 Holdout Flag"); the archive saw it there '
     "under the name it shares with the Exiles' (43720)", 'derived'),
]
# Units of SIGHTED_QUEST_UNITS that rest in a ring, when a recording shows it: quest -> (StandState, {index of a place: its
# yaw}, the recording).
# Each looks to the middle of the places but those with a yaw of their own.
SIGHTED_RINGS = {
    # The herd lies down (the recording named at its places); the one near the middle looks to the south-west, read by eye to some 20 degrees.
    7191: (2, {5: 2.54}, 'ZGm9nq6pU8Q, 4:12'),
}
# Units of a quest where the Jabbithole archive's users saw them, when no capture has any: quest -> (creature, role,
# world, area id, how the archive is cited, places as (x, z) in whole metres, the fraction cut off).
# Each stands in the middle of its square metre, on the terrain.
SIGHTED_QUEST_UNITS = {
    # Get Along Little Dawngrazer (7191; GitHub #3750): the herd at Rancher Rishka's Camp, which a player sees once the
    # grazers are sent home (Creature2 prerequisiteIdVisibility 13500: 7191 achieved or completed). A recording has the nine
    # on these places (https://www.youtube.com/watch?v=ZGm9nq6pU8Q&t=252).
    7191: (35470, 'display', 1061, 415, 'Datacube creature 18210', [
        (2195, 4181), (2195, 4184), (2196, 4177), (2199, 4174), (2200, 4185), (2202, 4179), (2203, 4171), (2208, 4171),
        (2208, 4179),
    ]),
    # Components for Life (8994) and Perfect Blemishes (9002): the holes in the Harrowing Heights a Terrain Tremor is
    # deployed in. One creature serves both factions; 19 of the 53 places lie within 15 m of the
    # Exiles' marker circles, 16 of the Dominion's and the others farther away.
    8994: (52619, 'activate', 1061, 2869, 'Datacube creatures 20467 and 27305', [
        (1321, -5133), (1324, -5164), (1330, -5187), (1345, -5138), (1348, -5205), (1353, -5183), (1374, -5169),
        (1393, -4886), (1400, -4927), (1411, -4865), (1413, -4960), (1425, -4925), (1441, -5270), (1446, -4948),
        (1458, -5300), (1474, -5287), (1482, -5261), (1490, -5314), (1497, -5287), (1509, -5230), (1515, -5255),
        (1528, -5329), (1536, -5227), (1543, -5369), (1562, -4937), (1563, -4857), (1570, -5346), (1584, -4864),
        (1585, -4943), (1586, -4915), (1594, -4889), (1596, -4961), (1615, -4909), (1630, -4878), (1631, -4983),
        (1633, -4937), (1648, -4907), (1661, -4938), (1667, -4875), (1689, -5014), (1699, -4969), (1703, -5136),
        (1717, -4851), (1738, -5172), (1741, -5065), (1750, -5027), (1757, -5086), (1761, -4981), (1775, -5184),
        (1793, -5156), (1809, -5216), (1837, -5202), (1838, -5145),
    ]),
    # What's That Blue Thing Doing Here? (9009): the wisps over the Auric Gardens. The archive's sightings there lie on
    # eight places at least 10 m apart, as many as the quest counts.
    9009: (54328, 'kill', 1061, 2873, 'Datacube creature 22439', [
        (1632, -5315), (1672, -5257), (1687, -5374), (1697, -5377), (1707, -5289), (1748, -5424), (1776, -5262),
        (1801, -5334),
    ]),
}
# Hidden units of a quest that only its device finds, where the Jabbithole archive's users saw them: [(quest, creature, role, world,
# area id, how the archive is cited, ms until a used one is there again, how far it walks about in metres, places)]. A place is
# (x, z) in whole metres, the fraction cut off, on the terrain, or (x, height, z) where the client's map has a floor or a
# deck over it (its collision geometry, tools/placement_check). A fraction is ours: another unit stands in the middle of that metre.
# "Bug Sweep" (5074; GitHub #3742): the archive has one entry for the three creatures. Its 51 places lie in three groups, one round
# each step's marker. A used one stays used for half an hour (ours): the server forgets a use once the unit's own period is
# over, and at a minute one bug could be destroyed again and again.
# "Spy Hunter" (5075; GitHub #3741): the hidden saboteurs. The archive has one entry for every Snowshadow Saboteur of Whitevale; these
# are its places in Thermock Hold without those of the attackers of "Breaking and Entering" (5078, the informant's house) and of
# "Hot on the Icy Trail" (5079). How far one walks is a guess: a recording has one go a few metres and stop.
BUG_SEEN = 'https://datacube.nexus/#/creatures/181'
SIGHTED_HIDDEN_UNITS = [
    (5074, 19965, 'activate', 51, 1613, BUG_SEEN, 1_800_000, None, [
        (4611, -705), (4619, -729), (4626, -676), (4639, -706), (4641, -746), (4647, -680), (4653, -933.4, -700),
        (4655, -770), (4656, -649), (4666, -668), (4670, -725), (4677, -753), (4680, -664), (4682, -684),
        (4690, -738), (4702, -719), (4702, -693),
    ]),
    (5074, 21524, 'activate', 51, 1129, BUG_SEEN, 1_800_000, None, [
        (4550, -827), (4550, -800), (4557.5, -801.9), (4562, -836), (4575, -791), (4583, -912.4, -847),
        (4584, -912.9, -838), (4592, -913.1, -857), (4594, -817), (4598, -913.2, -872), (4604, -793),
        (4608, -913.1, -852), (4611, -913.2, -824), (4616, -912.7, -859), (4616, -912.7, -839), (4627, -912.7, -847),
        (4628, -811), (4648, -857),
    ]),
    (5074, 21525, 'activate', 51, 240, BUG_SEEN, 1_800_000, None, [
        (4453, -880.2, -897), (4466, -909), (4466, -880.9, -865), (4468, -880.0, -918), (4481, -904),
        (4487, -877.7, -913), (4491, -889), (4494, -919), (4494, -880.3, -861), (4510, -877.5, -898),
        (4511, -876.7, -933), (4512, -887), (4514, -875), (4522, -892), (4524, -877.6, -899), (4525, -876.9, -926),
    ]),
    (5075, 19899, 'hidden', 51, 240, 'https://datacube.nexus/#/creatures/1009', 60_000, 4.0, [
        (4358, -911), (4383, -863), (4398, -922.6, -848), (4414, -922.4, -841), (4418, -922.4, -814), (4422, -817), (4435, -867),
        (4444, -828), (4476, -820), (4476, -802), (4477, -894), (4478, -815), (4499, -928), (4501, -814),
        (4521, -808), (4548, -780), (4555, -795), (4640, -824),
    ]),
]
# Units of a quest inside buildings, where the terrain is no floor: quest -> (world, [(creature, role, area id, how the archive is
# cited, places)]), each with the height of the client's floor there (its collision geometry, tools/placement_check).
SIGHTED_ROOM_UNITS = {
    # Maximum Potency (9004, Dominion): the Efflorescent Exa-Bloom of the Empyreal Caverns behind Exo-Lab Y23. The captures
    # have the unit in the Exiles' twin of that cave only (Active Ingredients 8995), 678 m to the south; the quest's direction
    # (954) points at WorldLocation2 42972, 1.3 m from the place.
    9004: (1061, [
        (52586, 'activate', 2977, 'Datacube creature 27605', [(1345.5, -1277.58, -5601.5)]),
    ]),
    # Misery Loves Company (9015): the corrupted Pell of the Nursery. The captures have them in the Checkpoint, some of the
    # Observation Rooms and a few chambers, and none in the Transfusion Chamber and nine of the twelve rooms at the ends of the
    # element chambers, where the archive's users saw them about 600 times. The same recording's minimap shows three to six in
    # each room at the ends, mostly in threes: as many stand here, where the most sightings lie. It does not show how many the
    # Transfusion Chamber and the Observation Rooms had: those counts are ours (COUNTED_ROOMS).
    # The Corrupted Eyebit (51945) is on no recording and in no sighting: left out.
    9015: (1061, [
        (51944, 'kill', 2859, 'Datacube creatures 21618 and nine more of the name', [  # Corrupted Thought-Blaster, Observation Rooms
            (2502.5, -1251.67, -6804.5), (2500.5, -1251.67, -6837.5),
        ]),
        (51944, 'kill', 2860, 'Datacube creatures 21618 and nine more of the name', [  # Corrupted Thought-Blaster, Transfusion Chamber
            (2524.5, -1257.41, -7370.5), (2500.5, -1260.29, -7418.5), (2510.5, -1260.29, -7451.5),
        ]),
        (51944, 'kill', 2862, 'Datacube creatures 21618 and nine more of the name', [  # Corrupted Thought-Blaster, Air
            (1932.5, -1260.29, -7171.5),
        ]),
        (51944, 'kill', 2863, 'Datacube creatures 21618 and nine more of the name', [  # Corrupted Thought-Blaster, Logic
            (2245.5, -1159.93, -7468.5), (2222.5, -1159.93, -7700.5),
        ]),
        (51944, 'kill', 2864, 'Datacube creatures 21618 and nine more of the name', [  # Corrupted Thought-Blaster, Life
            (2771.5, -1258.38, -7452.5), (2776.5, -1258.38, -7713.5), (2775.5, -1258.38, -7707.5),
        ]),
        (51944, 'kill', 2865, 'Datacube creatures 21618 and nine more of the name', [  # Corrupted Thought-Blaster, Earth
            (3005.5, -1260.29, -7168.5),
        ]),
        (51944, 'kill', 2866, 'Datacube creatures 21618 and nine more of the name', [  # Corrupted Thought-Blaster, Water
            (2777.5, -1259.39, -7115.5), (2772.5, -1259.39, -7112.5), (2789.5, -1259.39, -7152.5),
        ]),
        (51946, 'kill', 2859, 'Datacube creatures 21684 and eleven more of the name', [  # Corrupted Eyebyte, Observation Rooms
            (2503.5, -1251.67, -6799.5),
        ]),
        (51946, 'kill', 2860, 'Datacube creatures 21684 and eleven more of the name', [  # Corrupted Eyebyte, Transfusion Chamber
            (2523.5, -1257.41, -7375.5),
        ]),
        (51946, 'kill', 2861, 'Datacube creatures 21684 and eleven more of the name', [  # Corrupted Eyebyte, Fire
            (2196.5, -1258.28, -6864.5), (2219.5, -1260.29, -7142.5),
        ]),
        (51946, 'kill', 2862, 'Datacube creatures 21684 and eleven more of the name', [  # Corrupted Eyebyte, Air
            (1925.5, -1260.29, -7175.5), (1917.5, -1260.29, -7159.5), (1926.5, -1260.29, -7434.5),
            (1960.5, -1260.29, -7428.5), (1934.5, -1260.29, -7440.5),
        ]),
        (51946, 'kill', 2863, 'Datacube creatures 21684 and eleven more of the name', [  # Corrupted Eyebyte, Logic
            (2239.5, -1159.93, -7468.5), (2241.5, -1159.93, -7463.5), (2242.5, -1160.08, -7484.5),
            (2230.5, -1159.93, -7696.5), (2229.5, -1159.93, -7703.5),
        ]),
        (51946, 'kill', 2864, 'Datacube creatures 21684 and eleven more of the name', [  # Corrupted Eyebyte, Life
            (2776.5, -1258.38, -7454.5), (2791.5, -1258.38, -7429.5), (2768.5, -1258.38, -7714.5),
        ]),
        (51946, 'kill', 2865, 'Datacube creatures 21684 and eleven more of the name', [  # Corrupted Eyebyte, Earth
            (3013.5, -1260.29, -7168.5), (2996.5, -1260.29, -7149.5), (3012.5, -1255.10, -7235.5),
            (3009.5, -1260.29, -7417.5), (3006.5, -1260.29, -7422.5),
        ]),
        (51946, 'kill', 2866, 'Datacube creatures 21684 and eleven more of the name', [  # Corrupted Eyebyte, Water
            (2770.5, -1259.39, -7118.5), (2784.5, -1257.39, -7118.5),
        ]),
        (51960, 'kill', 2859, 'Datacube creatures 22132 and nine more of the name', [  # Corrupted Mind-Seizer, Observation Rooms
            (2493.5, -1251.67, -6834.5),
        ]),
        (51960, 'kill', 2860, 'Datacube creatures 22132 and nine more of the name', [  # Corrupted Mind-Seizer, Transfusion Chamber
            (2529.5, -1257.41, -7371.5), (2495.5, -1260.29, -7417.5),
        ]),
        (51960, 'kill', 2861, 'Datacube creatures 22132 and nine more of the name', [  # Corrupted Mind-Seizer, Fire
            (2228.5, -1260.29, -6890.5), (2224.5, -1260.29, -7141.5),
        ]),
        (51960, 'kill', 2862, 'Datacube creatures 22132 and nine more of the name', [  # Corrupted Mind-Seizer, Air
            (1930.5, -1260.29, -7179.5), (1965.5, -1260.29, -7423.5),
        ]),
        (51960, 'kill', 2864, 'Datacube creatures 22132 and nine more of the name', [  # Corrupted Mind-Seizer, Life
            (2771.5, -1258.38, -7445.5),
        ]),
        (51960, 'kill', 2865, 'Datacube creatures 22132 and nine more of the name', [  # Corrupted Mind-Seizer, Earth
            (3017.5, -1260.29, -7173.5), (3009.5, -1260.29, -7411.5),
        ]),
        (51961, 'kill', 2859, 'Datacube creatures 21619 and ten more of the name', [  # Corrupted Thought-Mender, Observation Rooms
            (2503.5, -1251.67, -6809.5),
        ]),
        (51961, 'kill', 2860, 'Datacube creatures 21619 and ten more of the name', [  # Corrupted Thought-Mender, Transfusion Chamber
            (2504.5, -1260.29, -7414.5), (2509.5, -1260.29, -7446.5),
        ]),
        (51961, 'kill', 2862, 'Datacube creatures 21619 and ten more of the name', [  # Corrupted Thought-Mender, Air
            (1960.5, -1260.29, -7416.5), (1936.5, -1260.29, -7435.5),
        ]),
        (51961, 'kill', 2864, 'Datacube creatures 21619 and ten more of the name', [  # Corrupted Thought-Mender, Life
            (2797.5, -1258.38, -7424.5),
        ]),
        (51961, 'kill', 2865, 'Datacube creatures 21619 and ten more of the name', [  # Corrupted Thought-Mender, Earth
            (3011.5, -1260.29, -7173.5),
        ]),
        (51961, 'kill', 2866, 'Datacube creatures 21619 and ten more of the name', [  # Corrupted Thought-Mender, Water
            (2763.5, -1259.39, -7114.5),
        ]),
    ]),
    # Braving the Elements (9016): the six Primal Element Chambers of the Nursery (Blighthaven). The captures hold one to nine
    # units of some kinds and none of the others; the archive's users saw all of them, a creature 82 to 174 times, walking
    # and fighting, so the places are thinned out. How many stand where is read off a recording of the live game
    # (youtube.com/watch?v=pELeR-F4CAE, 2019, 41:57 to 47:18), whose minimap shows a dot for each: the small elementals stand in
    # threes, the beasts beside them or alone. Its dots lie within 1 to 3 m of the captured units, where there are any. Each
    # place here is the square metre near such a group where the most sightings lie. The essences do not move: one place
    # for each square metre with a sighting. Paradox and Grove stand on their own points (WorldLocation2 46060
    # and 46059); the four captured elementals stand on theirs (46057, 46058, 46061, 46062).
    # Not here: the Excavated Primal Geode (67434), which the "Dig" ability brings up (BezgelorWorld.Scripts.PrimalElements).
    9016: (1061, [
        (51967, 'kill', 2861, 'Datacube creatures 22147 and 27575', [  # Lavaflow Magma
            (2197.5, -1259.41, -6979.5), (2246.5, -1259.49, -6969.5),
        ]),
        (51966, 'kill', 2862, 'Datacube creatures 22232 and 27384', [  # Galeforce Gribbon
            (1905.5, -1259.15, -7308.5), (1913.5, -1259.36, -7323.5), (1926.5, -1259.17, -7322.5),
            (1994.5, -1259.85, -7286.5), (2001.5, -1259.48, -7277.5), (1914.5, -1259.41, -7281.5),
            (1932.5, -1260.76, -7264.5), (1913.5, -1255.81, -7253.5),
        ]),
        (51977, 'kill', 2862, 'Datacube creatures 22133 and 27200', [  # Primal Vortex
            (1960.5, -1258.62, -7337.5), (1956.5, -1259.34, -7342.5), (1959.5, -1259.13, -7329.5),
            (1996.5, -1258.97, -7309.5), (1996.5, -1259.09, -7316.5), (1991.5, -1258.99, -7311.5),
            (1924.5, -1259.41, -7294.5), (1917.5, -1259.28, -7296.5), (1907.5, -1259.20, -7288.5),
            (1968.5, -1259.50, -7250.5), (1974.5, -1259.62, -7250.5), (1970.5, -1259.49, -7256.5),
        ]),
        (51971, 'kill', 2863, 'Datacube creatures 22148 and 27223', [  # Recompiled Skeledroid
            (2209.5, -1162.74, -7606.5), (2272.5, -1162.74, -7605.5), (2302.5, -1162.74, -7573.5),
            (2215.5, -1162.74, -7540.5), (2267.5, -1162.49, -7536.5),
        ]),
        (51978, 'kill', 2863, 'Datacube creatures 22122 and 27221', [  # Primal Byte
            (2212.5, -1162.49, -7598.5), (2210.5, -1162.74, -7603.5), (2270.5, -1162.74, -7599.5),
            (2275.5, -1162.74, -7600.5), (2306.5, -1162.49, -7570.5), (2308.5, -1162.48, -7577.5),
            (2215.5, -1162.74, -7538.5), (2220.5, -1162.74, -7542.5), (2263.5, -1162.74, -7534.5),
            (2267.5, -1162.49, -7538.5), (2171.5, -1161.82, -7563.5), (2175.5, -1162.74, -7574.5),
            (2174.5, -1161.82, -7568.5),
        ]),
        (53515, 'activate', 2863, 'Datacube creatures 22113 and 27211', [  # Essence of Primal Logic
            (2171.5, -1161.82, -7589.5), (2197.5, -1162.74, -7550.5), (2198.5, -1162.74, -7578.5),
            (2223.5, -1162.74, -7596.5), (2232.5, -1162.74, -7553.5), (2266.5, -1162.49, -7536.5),
            (2273.5, -1162.74, -7590.5), (2288.5, -1162.74, -7567.5),
        ]),
        (51969, 'kill', 2864, 'Datacube creatures 22129 and 27206', [  # Spiritbound Rootbrute
            (2799.5, -1256.96, -7584.5), (2740.5, -1257.24, -7559.5),
        ]),
        (51979, 'kill', 2864, 'Datacube creatures 22130 and 27215', [  # Primal Spirit
            (2797.5, -1256.98, -7585.5), (2801.5, -1256.91, -7589.5), (2749.5, -1257.31, -7555.5),
            (2755.5, -1257.38, -7558.5), (2753.5, -1257.19, -7602.5), (2757.5, -1257.37, -7611.5),
            (2752.5, -1257.42, -7609.5), (2824.5, -1256.64, -7549.5), (2819.5, -1256.59, -7542.5),
            (2819.5, -1257.76, -7552.5),
        ]),
        (51976, 'kill', 2865, 'Datacube creatures 22123 and 27629', [  # Primal Geode
            (3018.5, -1259.41, -7340.5), (3013.5, -1259.31, -7333.5), (3016.5, -1259.44, -7321.5),
            (3040.5, -1259.08, -7300.5), (3039.5, -1259.08, -7306.5), (3034.5, -1259.17, -7303.5),
            (3079.5, -1259.12, -7310.5), (3073.5, -1259.00, -7306.5), (3067.5, -1258.97, -7308.5),
        ]),
        (51965, 'kill', 2865, 'Datacube creatures 22136 and 27207', [  # Rockslide Boulderback
            (3006.5, -1259.26, -7342.5),
        ]),
        (51968, 'kill', 2866, 'Datacube creatures 22114 and 27209', [  # Frostburn Gronyx
            (2785.5, -1258.64, -6958.5), (2768.5, -1258.45, -7005.5), (2711.5, -1258.87, -6995.5),
            (2779.5, -1258.51, -7051.5), (2789.5, -1258.44, -7045.5),
        ]),
        (51975, 'kill', 2866, 'Datacube creatures 22119 and 27197', [  # Primal Torrent
            (2786.5, -1258.55, -7057.5), (2787.5, -1256.60, -7065.5), (2780.5, -1258.55, -7050.5),
            (2777.5, -1258.33, -7009.5), (2773.5, -1258.34, -7014.5), (2776.5, -1258.38, -7004.5),
            (2728.5, -1258.73, -6994.5),
        ]),
        (53479, 'activate', 2866, 'Datacube creatures 22146 and 27576', [  # Essence of Primal Water
            (2733.5, -1258.58, -7012.5), (2752.5, -1257.23, -7057.5), (2768.5, -1259.37, -6975.5),
            (2782.5, -1258.53, -7032.5), (2785.5, -1256.60, -7065.5), (2804.5, -1255.81, -7045.5),
            (2814.5, -1258.76, -6946.5),
        ]),
    ]),
}
# "Breaking Free" (7002; GitHub #4242): the Trapped Lopps in our two Bone Traps, 33127 and 33255 where Jabbithole's users saw
# them (place_quest_places); the captures have three small traps with one Lopp each, all 33141. (place, basis, provenance)
LOPP_WHO = 'of the two Lopps of the quest (33141, 33142) the one the captured traps hold: which one stood in this trap is a guess'
LOPP_ROW = ("one of three side by side, about a metre apart, in the big trap, as a recording of the retail quest shows it, both "
            'times it is used (https://www.youtube.com/watch?v=OQq_W1XLLJA&t=1350, 22:30 to 22:36); how the row is turned is '
            'our guess; ' + LOPP_WHO)
TRAPPED_LOPPS = [
    ((2160.5, -869.16, -1155.5), 'in the small trap, as in each of the three captured ones; ' + LOPP_WHO, 'derived'),
    ((2190.5, -869.06, -1167.5), LOPP_ROW, 'reference'),
    ((2191.5, -869.07, -1167.5), LOPP_ROW, 'reference'),
    ((2192.5, -869.09, -1167.5), LOPP_ROW, 'reference'),
]
# Rooms of SIGHTED_ROOM_UNITS whose number of units is our count: (quest, area id) -> why, and what would settle it.
# Their kill targets attack on sight (`stand_in` false below), so a room belongs here only when it is the enemy's own ground.
COUNTED_ROOMS = {
    (9015, 2860): 'as many for each sighting as in the Nursery Checkpoint, where the captures are fullest',
    (9015, 2859): 'five beside the captured eight, for the sightings that lie apart from those',
}
# Quest units with a WorldLocation2 of their own that no objective names: (quest, creature, role, area id, WorldLocation2).
OWN_POINTS = [
    (9016, 51956, 'kill', 2863, 46060),   # Paradox, in the middle of the Chamber of Primal Logic
    (9016, 51955, 'kill', 2864, 46059),   # Grove, Chamber of Primal Life
    # "A Rose Forgotten" (Exile 9614, Dominion 9615; GitHub #3574): the pages Doctor Rose left on her way from the cryo pod.
    # Jabbithole's users saw a journal at each of the four places. The first is the first step's marker, named here because the
    # rule for a step's unit places none at a marker once the unit stands elsewhere.
    (9614, 63334, 'activate', 2228, 46689),   # at the cryo pod
    (9614, 63334, 'activate', 3018, 46687),   # at her camp fire
    (9614, 63334, 'activate', 3018, 46707),
    (9614, 63334, 'activate', 3018, 46708),   # among the dead Highland Grabbers
    # "Anti-Primal Antics" (10014; GitHub #3872), the Seraphic Wood. The archive saw the suit on its marker.
    (10014, 70436, 'activate', 3033, 49955),   # the Custodial Suit, beside the captured Controls and Charger
    (10014, 70441, 'scenery', 3033, 49957),   # the Containment Field: its model's radius (99 m) is the marker's (98.7 m)
]
# Quest units the capture has none of, each a prop of the client's map where the Jabbithole archive saw the unit:
# objective -> (quest, creature, area id, how the archive is cited, places). A place is (the prop's position, facing, prop
# id (ActivePropId)). The objective's other target creatures get no places of their own.
SIGHTED_QUEST_PROPS = {
    # "The Storm's Power" (6576, Ellevar): "Disable the Primal Storm Emitters", a checklist of 13. The archive saw emitters
    # in twenty places, and the twenty posts prp_pelltech_posttechmedium_aqua_000.m3 of the Stormseeker Commune stand in
    # the same twenty square metres, at the scale of the unit (1.5); the map has no other post of that model there. All are
    # the first of the five target creatures: it alone is shown for the quest and its own unset checklist bit only
    # (Creature2 prerequisiteIdVisibility 11521), and a recording of the live game (youtube.com/watch?v=dLfSKeKixrU, 2016,
    # 3:15 to 5:45) shows each of the thirteen emitters used, and every other one after the last, as the plain post.
    10373: (6576, 30817, 396, 'Datacube creature 4003', [
        ((-3521.258, -753.606, -3391.197), 0.1467, 1676317),
        ((-3302.650, -792.630, -3296.470), -0.2594, 1676318),
        ((-3501.814, -766.888, -3213.201), 0.8404, 1676320),
        ((-3613.105, -747.719, -3175.792), 2.3425, 1676323),
        ((-3598.580, -745.610, -3372.110), 0.9488, 1676324),
        ((-3554.249, -751.219, -3374.449), -2.8865, 3762965),
        ((-3613.898, -742.960, -3327.992), -1.8282, 3762966),
        ((-3652.682, -740.494, -3313.405), 0.7652, 3762967),
        ((-3623.363, -741.476, -3271.395), -0.7531, 3762968),
        ((-3634.415, -741.877, -3214.155), 0.7652, 3762969),
        ((-3678.313, -736.116, -3206.867), 2.3206, 3762970),
        ((-3710.564, -735.278, -3263.035), 1.1997, 3762972),
        ((-3578.818, -755.792, -3185.199), 0.8811, 3763006),
        ((-3550.853, -760.467, -3180.396), 3.0219, 3763009),
        ((-3526.538, -763.390, -3202.033), 0.6993, 3763011),
        ((-3461.778, -769.256, -3212.250), -2.6902, 3763017),
        ((-3451.135, -772.762, -3270.768), 1.0244, 3763020),
        ((-3409.837, -774.729, -3282.497), -3.1245, 3763022),
        ((-3377.206, -779.161, -3313.702), 0.4126, 3763025),
        ((-3343.828, -784.703, -3298.287), 2.5750, 3763034),
    ]),
}
MISSION_UNIT_RESPAWN_MS = 300_000   # the captured ones' own
# Prerequisites that ask for the player's faction and nothing else: 18 Dominion (166), 19 Exile (167).
FACTION_GATES = (18, 19)
# Settler hub missions whose depot this tool places (PathMission ids). The other hubs without one (Bloodstone Canyon 1166
# and Megatech Station 1185 on Crimson Isle, the worlds the server has no units for) are left as they are.
SETTLER_DEPOT_MISSIONS = (1155,)  # Savage Coast, Crimson Isle
# Citizens of Thayd of our own design, no captured or client data place them: a few who stroll (role `citizen`, tools/idle_wander makes their
# walks) and pairs and threes who stand in a talk (role `talker`), at places where the people of Shade's Eve stood all year. Printed by
# citizens.py: role, place, creature, x, y, z, yaw, and a look of that creature as captured in Thayd (display, outfit, level).
CITIZENS_WORLD = 51
CITIZENS = [
    ('talker', "Fortune's Ground", 19770, 3925.36, -842.875, -1794.92, 0.8394, 27523, 8330, 14),
    ('talker', "Fortune's Ground", 47978, 3924.8, -842.875, -1796.65, 2.9312, 31418, 9751, 16),
    ('talker', "Fortune's Ground", 47977, 3923.58, -842.875, -1795.29, -1.252, 33534, 9855, 35),
    ('talker', "Fortune's Ground", 48013, 3865.73, -842.875, -1853.05, -1.9665, 27196, 9020, 10),
    ('talker', "Fortune's Ground", 47978, 3867.31, -842.875, -1852.39, 1.1751, 30154, 9757, 28),
    ('citizen', "Fortune's Ground", 47978, 3940.26, -842.875, -1714.02, -1.8076, 33539, 9184, 12),
    ('citizen', "Fortune's Ground", 19772, 3939.22, -842.761, -1748.18, 0.0424, 25755, 8332, 14),
    ('citizen', "Fortune's Ground", 47981, 3883.34, -842.875, -1845.1, -1.0496, 25987, 9020, 15),
    ('citizen', "Fortune's Ground", 47980, 3867.38, -842.875, -1860.34, -1.2496, 30996, 7829, 25),
    ('citizen', "Fortune's Ground", 47982, 3831.72, -842.26, -1724.16, 0.9804, 29840, 9737, 25),
    ('citizen', "Fortune's Ground", 47983, 4014.34, -826.421, -1717.62, -0.7296, 33535, 9845, 16),
    ('talker', 'the Transmat square and the east auction', 47975, 4232.97, -814.875, -2440.35, -2.7677, 26198, 9001, 16),
    ('talker', 'the Transmat square and the east auction', 19770, 4233.59, -814.875, -2438.77, 0.3739, 26095, 8330, 14),
    ('talker', 'the Transmat square and the east auction', 47978, 4361.83, -788.125, -2291.8, 1.3343, 33539, 9184, 12),
    ('talker', 'the Transmat square and the east auction', 47977, 4360.17, -788.125, -2292.2, -1.8073, 30697, 9184, 48),
    ('citizen', 'the Transmat square and the east auction', 48013, 4236.56, -804.423, -2284.68, 1.0654, 31465, 9020, 10),
    ('citizen', 'the Transmat square and the east auction', 47979, 4199.88, -814.773, -2402.48, -0.0136, 29239, 9494, 45),
    ('citizen', 'the Transmat square and the east auction', 47978, 4331.94, -788.125, -2289.78, 1.0084, 30154, 9757, 28),
    ('citizen', 'the Transmat square and the east auction', 19772, 4228.42, -803.5, -2336.26, -2.3226, 31262, 8332, 14),
    ('citizen', 'the Transmat square and the east auction', 47980, 4302.26, -803.434, -2329.06, 2.1834, 30996, 9482, 15),
]
# How near a WorldLocation2 row a unit stands on it (`face_as_markers`); the tool puts a unit exactly there.
ON_MARKER = 0.15
RESPAWN_MS = 60_000              # kill targets and objects to use
NEARBY = 40.0                    # the same creature isn't placed twice this close
# Units on the captured, undrawn units of the same thing: captured creature -> (world, the unit, {zone of the captured unit: quest},
# why). "Jabbit - Q8993 - Grimvault" (52475): five for each of Clean Room (8993) and Science Without Bounds (9003), as many as
# "Follow the Golden Jabbit" counts, with the checklist indices 0 to 4; 0 stands at the quest's "Find" marker and 4 at its
# "Catch" marker, and the archive saw a jabbit within 2.2 m of all four.
STATIONS = {
    52475: (1061, 52465, {2872: 8993, 2869: 8993, 2873: 9003},
            'on the captured unit %d of 52475, the undrawn "Jabbit - Q8993 - Grimvault" of the quest\'s stations (index %d)'),
}
# "If It Ain't Broke, Break It" (4908; GitHub #2409): the Primal Air Draft 18477 ("Q4908 Boost Cloud") of its hidden step
# 6913 stands in the Eldan Power Converters, which are drawn: in a recording of the live game its name comes up each time
# the player moves into one and at no other time (https://www.youtube.com/watch?v=PUws8iJ3Smk, 5:23, 7:38, 8:16 and 8:52).
# The three captured converters all stand in the Skywind Ruins.
STATIONS |= {converter: (51, 18477, {940: 4908},
                         'in the Eldan Power Converter, the captured unit %d (index %d): in a recording of the live game its '
                         'name comes up as the player moves into one (https://www.youtube.com/watch?v=PUws8iJ3Smk&t=323)')
             for converter in (23739, 23741, 23742)}
SEEN_REACH = 300.0               # a place of jabbithole_quest_places.json counts this near a marker of its quest
OFF_GROUND = 0.3                 # a unit of it this far over the terrain is sent at its own height
SEEN_BESIDE = 1.2                # units of two quests seen in one square metre stand this far apart
SEEN_APART = 2.0                 # and this far from every unit of its name: nearer, it is that unit's own place
POINT_MARKER_RADIUS = 5.0        # a marker no wider than this marks one unit's place (`named_markers`)
HIDE_OFFSET = 2.0                # a kill target that hides in another unit stands this far beside it
PLACE_ATTEMPTS = 24              # ring places tried before a unit is dropped for want of a free spot
STACK_RADIUS = 5.0               # two receivers of one quest this close are one hand-in, one too many
GOLDEN_ANGLE = math.pi * (3 - math.sqrt(5))   # a retry turns this far round the ring from the place before
# Units a challenge counts that neither the captures nor Jabbithole's users have, read from a recording of the retail game:
# (challenge, world, creature) -> (source, [(x, z, heading)]), the heading in degrees clockwise from north (-z). The height is
# the terrain's. The minimap was laid over the client's own map: units that are captured show up within 2 m of their places.
RECORDED_CHALLENGE_UNITS = {
    # Roan Tipping: the six Sleeping Longhorns the player shoved. More of them glow in the recording, at places it does not settle.
    (138, 51, 19937): (
        'read from the minimap of a recording of the retail challenge (https://www.youtube.com/watch?v=5VRInZDbvcs&t=2785, 2018): '
        'where the player stood at each shove that counted, and the unit in front of them; within about 4 m',
        [(4075.6, -4285.4, 135), (4027.0, -4282.7, -40), (4005.5, -4260.5, 145), (3972.6, -4254.7, -165),
         (3895.4, -4264.0, 150), (3955.3, -4217.4, 148)]),
}
# The units of a challenge that stand on a marker of the client naming them, and face as it does: (challenge, world,
# creature) -> (marker, why it is the unit's). Cannonball: the two cannons the player is fired from.
MARKED_CHALLENGE_UNITS = {
    (1032, 1061, 53718): (49844, '(quest objective 19020); players saw it there (jabbithole_positions.json, within 1.5 m)'),
    (1032, 1061, 53719): (49846, '(quest objective 19021); players saw it there (jabbithole_positions.json, within 1.5 m)'),
}
ON_GROUND = 1.0                  # a marker this close to the terrain stands on it; its ring units do too
REACH = 5.0                      # the client's reach: a unit higher than this over the ground cannot be used from it
FLOOR_NEAR = 20.0                # captured creatures this close (across the ground) show the floor a unit stands on
# The units of a challenge that no capture places but a recording shows: (challenge, world, creature) ->
# (the recording, [(x, z)]). On the terrain.
SEEN_CHALLENGE_UNITS = {
    # Bursting Their Bubble: where the twenty casts of a whole run hit a vind (one place twice), read off the minimap.
    # (The first is 3 m east of its reading, which is inside a tree.)
    (1004, 51, 53365): (
        "a retail recording shows one here (Wildstar Academy, 2014-08-22, https://www.youtube.com/watch?v=Wwlkbe8t_qU): the place is read off its minimap, a few metres exact",
        [(3697.0, -1877.6), (3585.6, -1836.3), (3600.3, -1798.9), (3579.7, -1797.2), (3655.2, -1932.7), (3688.0, -1949.0),
         (3666.5, -1988.5), (3628.5, -1970.9), (3596.7, -2007.4), (3590.2, -2002.6), (3566.0, -2010.9), (3528.8, -1980.9),
         (3534.5, -1947.9), (3509.5, -1925.7), (3531.4, -1920.7), (3533.7, -1902.6), (3488.3, -1900.5), (3682.4, -2028.5),
         (3696.3, -2016.2)]),
}
# The units of a challenge that no capture, recording or page places, at spots of ours: (challenge, world, creature) ->
# (why, [(x, z)]). On the terrain. Better evidence replaces them.
CHOSEN_CHALLENGE_UNITS = {
    # Ride the Lightning: sixteen Lightning Rods for the twelve that gold asks.
    (1038, 1061, 59932): (
        "our own choice, no source shows them: free ground, evenly spread (18 m or more apart) inside the challenge's marker WorldLocation2 42275 (43.6 m)",
        [(954.0, -4928.1), (956.0, -4910.1), (958.0, -4892.1), (960.0, -4874.1), (970.0, -4938.1), (972.0, -4920.1),
         (976.0, -4884.1), (978.0, -4866.1), (988.0, -4938.1), (992.0, -4902.1), (994.0, -4882.1), (1008.0, -4928.1),
         (1010.0, -4910.1), (1010.0, -4892.1), (1014.0, -4872.1), (1028.0, -4900.1)]),
}
# Ride the Lightning's projector of the Dominion's camp: the capture has the Exiles' (at 46677, the first of the two places of
# QuestDirection 2185); its second place is the Dominion's.
DOMINION_PROJECTOR = (1038, 1061, 60070, 46678)
# Markers whose units stand on the terrain under them, whatever the marker's own height (`grounded`). A marker off the
# ground by more than ON_GROUND keeps its units at its height, which put them underground or in the air; these are
# the ones the reports show, each with the ground the players stood on. Marker id -> why.
TERRAIN_MARKERS = {
    # Terror in the Sky (9686, 9687) and Assemble Your Crew (9318, 9323): the markers are areas 70 to 155 m in radius whose
    # centre height is not the ground. At the marker's height the units stood up to 8.5 m under the terrain or 6 m over it.
    47586: "Terror in the Sky (9686): the Will o' Whims of this marker stood 0.7 to 3.7 m under the terrain",
    47186: "Terror in the Sky (9687): the Will o' Whims of this marker stood 2.7 and 4.7 m under the terrain",
    47187: "Terror in the Sky (9687): one Will o' Whim of this marker stood 8.5 m under the terrain",
    44019: "Assemble Your Crew (9318, 9323): the marker is 3.3 m over the terrain of Havoc's Threshold",
    44021: "Assemble Your Crew (9318, 9323): the marker is 6.9 m under the terrain of Havoc's Threshold",
    # Mixing Mayhem (9586), objective 18316: WorldLocation2 46903 (Shindig Hollow) stands at -834.4, 4.0 m over the terrain
    # (-838.4). The player of report 1307 stood at -838.4 beside it: the festival deck the captured NPCs stand on
    # (-835.35) is not in the client's world, so the drink stands on the ground.
    46903: "Mixing Mayhem (9586): the marker is 4.0 m over the terrain of Shindig Hollow, where the players stand (report 1307)",
    # Mixing Mayhem (Dominion 9587): the markers of the gather steps are wide areas whose centre height is not the ground
    # (47224 stands 4.2 m under the terrain at its centre, 47221 2.8 m over it), and the Parade Grounds marker 46901 of the
    # taste test 1.1 m over it. Their units stand on the terrain under them.
    46901: "Mixing Mayhem (9587): the Parade Grounds marker is 1.1 m over the terrain",
    47221: "Mixing Mayhem (9587): the marker's centre is 2.8 m over the terrain; the plants stand on the ground",
    47224: "Mixing Mayhem (9587): the marker's centre is 4.2 m under the terrain; the plants stand on the ground",
    # (Burn the Vermin Out's WorldLocation2 30951, 2.5 m over the terrain, was here: its four turrets now stand on the
    # markers of the steps they are tied to, `tied_markers`.)
    # Skywatch Must Hold (4733), objective 6538 (kill of 6): WorldLocation2 12815 (Galeras, zone 979) stands at -878.6,
    # 10.6 m under the terrain (-868.0 at its centre). Its six ring units (17359, 17361 twice, 22312, 22313, 22318) stood
    # 8.8 to 10.6 m under the ground and attacked from there. Report 2280 stood at -868.1 beside 22313, the terrain
    # there being -868.1: open ground, not a cave.
    12815: "Skywatch Must Hold (4733): the marker is 10.6 m under the terrain at Skywatch; its six foes stood 9 to 11 m "
           "under the ground and attacked from there (report 2280)",
    # The Justice Assembly (4784), objective 6634 ("Defend Judge Kain", TargetGroup 7565): WorldLocation2 13034 (Kain's
    # Camp, zone 2843) stands at -997.3, 2.5 m under the terrain (-994.8 at its centre). The captured Judge Kain (17215)
    # and Justice Graybank (17633) beside it stand on the terrain (within 0.4 m): open ground. Its three Cartel thugs
    # (17558-17560) stood 2.2 to 2.8 m under the ground, out of sight while they fought Kain (report 2044, #1267).
    13034: "The Justice Assembly (4784): the marker is 2.5 m under the terrain at Kain's Camp, where Kain stands; its "
           "three Cartel thugs stood 2.2-2.8 m under the ground, unseen (report 2044)",
    # Picking Up the Pieces (6155), objective 9387 (Expedition Supplies 27398): WorldLocation2 21155 (Farside, Ravenous
    # Ravine, radius 160 m) has its centre at -692.8, while the 65 units Jabbithole's users saw inside its area stand at
    # -604.5 to -585.5 (creature_spawns_jabbithole.json): a unit placed by it would stand about 92 m under the camp.
    21155: "Picking Up the Pieces (6155): the marker's centre is about 92 m under the Ravenous Ravine camp, where every "
           "unit players saw inside its area stands (Jabbithole sightings)",
    # Units in the air in the client's own map (every floor, wall and prop, tools/placement_check): nothing but the
    # terrain is under them, and each stands free there.
    12980: "The Darkspur town bullies of Gallow (4705): the marker is over the terrain and its 14 units, on the ring, "
           "stood 2.2 to 3.2 m in the air",
    16340: "The Sunderstone Cowards (5359): four of the marker's six units stood 2.8 to 4.4 m in the air",
    19458: "Rusthoof Corpse (5914): the marker is 4.2 m over the terrain, where the players of reports 755 and 1696 "
           "stood (#1290)",
}

# Creatures of the Combat Training Room (an instanced map, #103): placed by its
# instance definition, not in the open world.
TRAINING_ROOM = {70966, 70967, 70968, 70975, 71382, 71386}
# Quest NPCs that stand in an expedition of their own and only there: Captain Tolben (71764), who gives and takes
# "Expedition: Infestation" (10127) at its start and is the receiver the client names for the open world's calls to it
# (5346, 7583). No receiver location in Quest2, so he was guessed beside the callers' givers in worlds 51 and 22, where
# retail has nobody (a community tester on retail). The instance spawns him (instances/infestation.json).
EXPEDITION_NPCS = {71764}
# A dungeon's quest NPCs: the Toric Antevian hologram (47082) takes in "[Dungeon] Into the Flames" (9446) inside the
# Ruins of Kel Voreth (WorldLocation2 45073, world 1336), where the dungeon's script spawns him. The quest's alternate
# receiver location, WorldLocation2 45075 in Auroria, 26 m from the dungeon's portal, is the client's marker for a
# player still outside. A copy the rule stood there looked like the receiver and took nothing in: the client's gate on
# him, Prerequisite 19203, is the dungeon's own event objective 1695 Active, which is never so out there.
DUNGEON_NPCS = {47082}
NOT_OPEN_WORLD = TRAINING_ROOM | EXPEDITION_NPCS | DUNGEON_NPCS


def encounter_bosses():
    """The Creature2 ids an instance names as a boss: its encounters' bosses (both difficulties, and `defeated_by`)
    and its spawns with `role` "boss". The instance spawns them in its own map. A dungeon quest's objective to defeat
    or activate one ("Wrathbone Must Fall", 9798: Wrathbone 67944, the last boss of Protogames Academy; quest 6837's
    Rage Logic 32326 / 69099) has no map marker, and a guess round the quest giver put the boss in the open world
    beside the recruiter (production reports 1077 and 1783), where he dropped the dungeon's loot. One rule, for every
    objective role: such a boss is never guessed into the open world, and a kill of one is not listed unplaced."""
    ids = set()
    for f in sorted(os.listdir(DATA + 'instances')):
        if not f.endswith('.json'):
            continue
        inst = json.load(open(DATA + 'instances/' + f))
        for e in inst.get('encounters', []) or []:
            c = e.get('creature_id')
            ids.update(v for v in (c.values() if isinstance(c, dict) else [c]) if isinstance(v, int))
            ids.update(v for v in (e.get('defeated_by') or []) if isinstance(v, int))
        for sp in inst.get('spawns', []) or []:
            if isinstance(sp, dict) and sp.get('role') == 'boss':
                c = sp.get('creature_id')
                ids.update(v for v in (c.values() if isinstance(c, dict) else [c]) if isinstance(v, int))
    return ids

def instance_units():
    """The Creature2 ids an instance spawns in its own map, whatever their role (`spawns`): a quest's target or
    object inside a quest map ("Boss Xagg's Due", 4516: Boss Xagg 16707, the Bridge Controls 16733 and the exit
    panel 23758 of the Dust Stalker, world 1138). Their objectives have no marker in the open world, and the guess
    round the quest giver put a second Boss Xagg, level 19, in the Camp Dustdevil settlement (report 2052) while the
    instance had its own. Such a unit is never guessed into the open world; an objective marker there still places it,
    unless the objective has one in an instance's map as well (`target_markers`: then the one outside is the way in)."""
    ids = set()
    for f in sorted(os.listdir(DATA + 'instances')):
        if not f.endswith('.json'):
            continue
        inst = json.load(open(DATA + 'instances/' + f))
        for sp in inst.get('spawns', []) or []:
            if isinstance(sp, dict):
                c = sp.get('creature_id')
                ids.update(v for v in (c.values() if isinstance(c, dict) else [c]) if isinstance(v, int))
    return ids

# The entity type a unit is created as: Creature2 CreationTypeEnum, as the retail captures
# carry it (in all 97,188 captured creature and object spawns each creation type is one
# entity type, the same number but for 20, SimpleCollidable 32, and 18, BindPoint 19). A designed spawn takes it when it is one of the
# unit kinds the zone spawns through the creature pipeline (NonPlayer 0, CollectableUnit 8,
# Simple 10, AiTurret 13, SimpleCollidable 32: ServerEntityCreate's unit model); any other
# kind (a door, a portal, a taxi: their own systems) stays NonPlayer. Report 49: the
# Skeech Burrows of 5960 (26640, CreationTypeEnum 10) were spawned as NonPlayer units,
# which a player's area attack hits, and they then fought back.
CAPTURED_ENTITY_TYPE = {20: 32, 18: 19}
UNIT_ENTITY_TYPES = (0, 8, 10, 13, 32)


# Creature2 CreationTypeEnum 14, InstancePortal: a training-room entrance (`place_training_entrances`).
INSTANCE_PORTAL = 14
TRAINING_ENTRANCES = {71103, 71122, 71123, 71124}


def entity_type(creature):
    t = creature.get('CreationTypeEnum', 0) or 0
    t = CAPTURED_ENTITY_TYPE.get(t, t)
    return t if t in UNIT_ENTITY_TYPES else 0


KILL = (2, 46)
# QuestObjective flags: 0x8 hidden, 0x20 optional.
HIDDEN_OPTIONAL = 0x28
KILL_GROUP = (8, 16)
# Kill cluster steps (type 15) whose units the text names in plain words only: objective id => creature ids.
# "Kill Gorash and Borash atop the tower at Zogg's Slip" (Bringing Down the Hammer 8181).
KILL_CLUSTERS = {15167: [41565, 41572]}
ACTIVATE = (5, 9, 12)
ACTIVATE_GROUP = (14, 23)

# ActivateEntity objectives whose `data` is not a unit, though the number is also a Creature2 id: nothing is placed
# for them. "The Amenities of Lightreach" (9165): "Find the Lightreach Mailbox / Taxi Kiosk / the Transmat Terminal"
# (16585-16587) have `data` 7029, 7030, 7031, which name a dungeon power crystal, a governor of Auroria and a stub
# fire elemental, while each marker stands on the real unit (Mailbox 47108, Taxi Kiosk 33199, Transmat Terminal
# 34955, all in the world data). Placing the creatures put a stray power crystal and fire elemental in Lightreach
# Mission (reports 219, 423). The server counts the real units (`ObjectiveRules`, designed credit units).
# The security questions of Logical Security (17753 of 9282, 18821 of 9839): `data` 8582 is a placeholder Skeledroid
# Production Unit, which stood between the Caretakers (#2744; the questions are `Scripts.LogicalSecurity`).
# "The Game's Afoot" (9185, GitHub #2742): "Locate Stephanus the Traitor in the Exanite Resonance Tower" (17874) has `data`
# 8701, the placeholder "[PH] Warmaster Vek"; the step is done in the tower (designed_quest_areas.json).
# "Jump on the Airshroom" (Gotta Bounce 6385 and 8027: 9811, 14506; #3227): `data` 32685 is the Airshroom's launch spell;
# the Creature2 of that number is a Glitchbyte Leecher of Celestion, a foe, which stood beside the mushroom. The
# Airshrooms (28417) themselves are captured Platform units, which the zone places (speed_pads.json).
NOT_UNIT_DATA = {9811, 14506, 16585, 16586, 16587, 17753, 17874, 18821}

# The same for ActivateEntity and type 10 objectives whose `data` is the number of a nameless "[PH]" creature or a test unit:
# objective -> the TargetGroup of its units, or None when nothing is to be placed.
#  * "Escape the blast" (12933 of The Reaper's Harvest, 6901; `data` 4024, a "[PH]" citizen of Gallow) is a place to
#    come to, at the end of the ride.
#  * "Kill Whistlewind Canimid" (7121 of The Canimid Problem, 4985; `data` 1922, a "[PH]" pile of mill parts as a
#    creature) is hidden and optional; as a TargetGroup the number is the canimids, 26 of them captured in that cave.
#  * "Apply Shock Collars to Prisoners" (7942 of Due Process, 5386; `data` 2363, Alyosh, a world event's quest giver) has
#    the four Exile Captives in its reward-pane group.
#  * "Follow the Golden Jabbit" (16257 of Clean Room, 8993; `data` 1, the test unit "Generic Creature") has the jabbit's
#    group there, which is the `data` of the same step in the Dominion's quest (16514 of Science Without Bounds, 9003).
PLACEHOLDER_DATA = {12933: None, 7121: None, 7942: 2420, 16257: 8312}


# Units a step's quest ability is refused on, so no unit is placed for the step on them. Rowsdower at Stake 7000:
# TargetGroup 4015 names the wild Rowsdower 32882 (captured, no spell4IdActivate), the scan Rowsdowers 33411 and 45892
# and the quest's own 33385 (activate spell 35900, captured nowhere). Rowsdower Roundup (36312) is refused on a
# Rowsdower already friendly to the player (`BezgelorWorld.Quest.ZoneAbilities.friendly_spent?/1`), and 33385 is
# (Faction2 368 "Rowsdower Friendly"): the step is done on the captured wild ones.
REFUSED_BY_ABILITY = {33385}


def display_entries(client_db):
    """Creature2DisplayGroupEntry rows by display group.

    The first entry of a creature's group is the display info the spawn def carries. Read
    from the client table when it is present; otherwise from the committed extraction
    (`Creature2DisplayGroupEntry.json`), so the tool still runs (and is deterministic) on a
    machine without the retail client tables.
    """
    from tbl_extractor import TblExtractor
    path = os.path.join(client_db, 'Creature2DisplayGroupEntry.tbl')
    entries = collections.defaultdict(list)
    if os.path.exists(path):
        for r in TblExtractor(path).extract():
            entries[r['creature2DisplayGroupId']].append(r)
        return entries
    for g in load('Creature2DisplayGroupEntry.json'):
        entries[g['ID']] = [{'id': i, 'creature2DisplayInfoId': e[0]} for i, e in enumerate(g.get('entries', []))]
    return entries


def known_displays(client_db):
    """The ids of the client's Creature2DisplayInfo rows, from the same places as `display_entries`."""
    from tbl_extractor import TblExtractor
    path = os.path.join(client_db, 'Creature2DisplayInfo.tbl')
    rows = TblExtractor(path).extract() if os.path.exists(path) else load('Creature2DisplayInfo.json')
    return {r['ID'] for r in rows}


def display_of(cid, group_entries, known):
    """The display a spawn of creature `cid` carries: the first of its group's that the client has, else its stand-in,
    else 0 (none)."""
    for e in sorted(group_entries, key=lambda e: e['id']):
        if e['creature2DisplayInfoId'] in known:
            return e['creature2DisplayInfoId']
    return STAND_IN_DISPLAYS.get(cid, 0)


def cast_groups(client_db):
    """Spell4Base id -> TargetGroup id of its `targetGroupIdCastGroup`, for the bases that have one.

    The cast group is the client's own list of the units a spell may be cast at ("You can't photograph that."):
    a target outside it is refused as "Invalid Target" before the cast reaches the server. The extracted
    Spell4Base.json does not carry the column, so the client table is read.
    """
    from tbl_extractor import TblExtractor
    path = os.path.join(client_db, 'Spell4Base.tbl')
    if not os.path.exists(path):
        sys.exit('Spell4Base.tbl is not in %s: the cast groups of the SpellSuccess objectives cannot be read' % client_db)
    return {r['ID']: r['targetGroupIdCastGroup'] for r in TblExtractor(path).extract() if r.get('targetGroupIdCastGroup')}


def beyond_band(q):
    """Is the quest above the level band (or above UNGATED_LEVEL outside the levelling zones) and not one of EXTRA_QUESTS?"""
    if q['ID'] in EXTRA_QUESTS:
        return False
    return q['conLevel'] > MAX_LEVEL or (q['conLevel'] > UNGATED_LEVEL and _zone_family(q.get('worldZoneId') or 0) is None)


def faction_ok(q, world):
    """Is the quest one of the faction(s) whose levelling zones the world holds (or an EXTRA_QUESTS one of this world)?"""
    f = q.get('questPlayerFactionEnum')
    if f in FACTION_ENUM_OF_WORLD[world] or EXTRA_QUESTS.get(q['ID']) == world:
        return True
    return q['conLevel'] > UNGATED_LEVEL and f in WORLD_ZONE_FACTIONS.get(world, {}).get(_zone_family(q.get('worldZoneId') or 0), ())


def world_zone_spawns():
    """The world's spawns as the server loads them: the capture (creature_spawns.json), then each world of
    creature_spawns_jabbithole.json the capture has none of (Farside, from the Jabbithole archive's sightings;
    BezgelorData.Store reads the two files the same way)."""
    zones = json.load(open(DATA + 'creature_spawns.json'))['zone_spawns']
    return zones + [z for z in sighted_zone_spawns() if z['world_id'] not in {z['world_id'] for z in zones}]


def sighted_zone_spawns():
    path = DATA + 'creature_spawns_jabbithole.json'
    return json.load(open(path))['zone_spawns'] if os.path.exists(path) else []


def sighted_worlds():
    """The worlds whose spawns are the Jabbithole sightings (world_zone_spawns), not a capture: Farside (1421).
    Their spawns carry no area id, and stand where players saw the unit, anywhere in a marker's area."""
    captured = {z['world_id'] for z in json.load(open(DATA + 'creature_spawns.json'))['zone_spawns']}
    return {z['world_id'] for z in sighted_zone_spawns()} - captured


def load(name):
    # The extracted client tables come first, as the server reads them (BezgelorData.DataDir.resolve/1):
    # BEZGELOR_DATA_DIR, else $XDG_DATA_HOME/bezgelor/data. The committed files are the fallback.
    extracted = os.path.join(os.environ.get('BEZGELOR_DATA_DIR') or os.path.join(DATA_HOME, 'data'), name)
    d = json.load(open(extracted if os.path.exists(extracted) else DATA + name))
    ks = [k for k in d if k != '_comment']
    return d[ks[0]] if len(ks) == 1 else d


def face_as_markers(out, wl, creatures):
    """A unit that stands on a WorldLocation2 row faces as the row does, unless the tool gave it a facing of its own
    (`faced`, taken off here). Of the captured units that stand on a row with a facing (within 5 mm; visible ones that
    are turned at all), 600 of 635 face exactly as it does: 103 of 108 NPCs, 337 of 354 objects, 160 of 173 other
    creatures. A row that faces 0 says nothing (177 of 459), and nor does one for a datacube, which spins (6 of 54). Of
    several rows in one place the nearest counts."""
    rows = collections.defaultdict(list)
    for w in wl.values():
        rows[w['worldId'], round(w['position0']), round(w['position2'])].append(w)
    for e in out:
        x, y, z = e['position']
        if e.pop('faced', False) or 'datacube' in (creatures[e['creature_id']].get('description') or '').lower():
            continue
        near = [(math.dist((w['position0'], w['position1'], w['position2']), (x, y, z)), w['ID'], w)
                for dx in (-1, 0, 1) for dz in (-1, 0, 1)
                for w in rows[e['world_id'], round(x) + dx, round(z) + dz]]
        near = [n for n in near if n[0] <= ON_MARKER]
        if near:
            w = min(near)[2]
            yaw = 2 * math.atan2(w['facing1'], w['facing3'])
            yaw = math.atan2(math.sin(yaw), math.cos(yaw))
            if abs(yaw) > 0.02:
                e['rotation'] = [round(yaw, 6), 0.0, 0.0]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--client-db', default=os.path.join(DATA_HOME, 'client-data', 'DB'))
    ap.add_argument('--out', default=DATA + 'designed_spawns.json')
    ap.add_argument('--terrain', default=os.environ.get('BEZGELOR_TERRAIN_DIR') or os.path.join(DATA_HOME, 'terrain'))
    ap.add_argument('--check', action='store_true', help='exit 1 when --out differs from what the tool would write')
    args = ap.parse_args()

    entries = display_entries(args.client_db)
    displays = known_displays(args.client_db)

    creatures = {}
    for i in range(1, 5):
        for c in load('creatures_part%d.json' % i):
            creatures[c['ID']] = c
    texts = load('texts.json')
    quests = {q['ID']: q for q in load('quests.json')}
    # A Widow's Closure (9153) reuses Final Farewell's marker at Renzo's corpse (40430).
    # Its quest text and the captured wife (53909) place the hand-in in Thayd instead.
    widow_quest = quests.get(9153)
    if widow_quest is not None and widow_quest.get('WorldLocation2IdReceiver') == 40430:
        widow_quest['WorldLocation2IdReceiver'] = 0
    objectives = {o['ID']: o for o in load('quest_objectives.json')}
    groups = {g['ID']: g for g in load('TargetGroup.json')}
    wl = {w['ID']: w for w in load('world_locations.json')}
    prerequisites = {p['ID']: p for p in load('prerequisites.json')}
    directions = {d['ID']: d for d in load('QuestDirection.json')}
    direction_entries = {e['ID']: e for e in load('QuestDirectionEntry.json')}
    datacubes = {d['ID']: d for d in load('Datacube.json')}

    # Spawns the server makes: creatures, and the object kinds Zone.Creatures
    # spawns (8, 12, 19, 14, and HarvestUnits quests are about, which count as
    # spawned here when any exists).
    # (per world: a creature the capture put on another continent is still missing here)
    # A captured Platform unit (11) with a pad record stands too (`Zone.Creatures`, `placed_platform?`): the Airshrooms.
    # So does Kendra Fellrock's cage (`@standing_platforms`), the unit a step of "Leave No Man Behind" (4799) uses.
    pads = {p['creature_id'] for p in json.load(open(DATA + 'speed_pads.json'))['speed_pads']} | {17917}

    def stands(kind, s):
        return (kind == 'creature_spawns' or s.get('entity_type') in (8, 12, 19, 14, 5)
                or s.get('entity_type') == 11 and s['creature_id'] in pads)

    spawned_ids = collections.defaultdict(set)
    in_world = collections.defaultdict(lambda: collections.defaultdict(list))
    live_in_world = collections.defaultdict(lambda: collections.defaultdict(list))
    # Every live spawn of a world, whatever its creature: the 1 m rule below keeps a
    # designed unit off any of them, and every designed unit off any other.
    live_all = collections.defaultdict(list)
    placed_all = collections.defaultdict(list)
    captured_creatures = collections.defaultdict(list)   # captured NonPlayer spawns: where the capture saw a creature
    spawn_areas = collections.defaultdict(list)
    for z in world_zone_spawns():
        for kind in ('creature_spawns', 'object_spawns', 'resource_spawns'):
            for s in z.get(kind, []):
                cid = s['creature_id']
                in_world[z['world_id']][cid].append(s['position'])
                spawn_areas[cid].append((z['world_id'], s.get('area_id', 0)))
                if stands(kind, s):
                    spawned_ids[z['world_id']].add(cid)
                    live_in_world[z['world_id']][cid].append(s['position'])
                    live_all[z['world_id']].append(s['position'])
                if kind == 'creature_spawns' and s.get('entity_type', 0) == 0:
                    captured_creatures[z['world_id']].append(s['position'])

    any_spawned = set().union(*spawned_ids.values())
    bosses = encounter_bosses()
    instance_spawned = instance_units()

    # How many live units the world data already has (captured live spawns), per creature:
    # the audit's `too_few_spawns` counts a creature's spawn places the same way, one per
    # captured live spawn plus one per designed spawn (the counter below), but without the
    # Platform units that `stands` adds.
    captured_live_count = collections.Counter()
    for _w in live_in_world:
        for _cid, _ps in live_in_world[_w].items():
            captured_live_count[_cid] += len(_ps)
    designed_counts = collections.Counter()

    def name(cid):
        c = creatures.get(cid)
        return texts.get(str(c.get('localizedTextIdName'))) if c else None

    stated = stated_units()

    def members(gid, seen=()):
        g = groups.get(gid)
        if not g or gid in seen:
            return []
        if g['type'] == 9 and gid in stated:
            return stated[gid]
        ms = [g.get('data%d' % i, 0) for i in range(7)]
        ms = [m for m in ms if m]
        if g['type'] in (1, 9):
            return ms
        if g['type'] in (10, 11):
            out = []
            for m in ms:
                out += members(m, seen + (gid,))
            return out
        return []

    def named(data, tg):
        if data != 0 and data in creatures and data != tg:
            return [data]
        if tg != 0:
            return members(tg)
        if data != 0:
            return members(data)
        return []

    # TalkToTargetGroup objectives whose text names the creature (`targets`): one unit per count, each a bit of the checklist.
    text_named_talk = set()

    def after_hand_in(cid):
        """Is `cid` a unit the client shows only once a quest is handed in (every condition of its visibility
        prerequisite is QuestState, 6, Equal, 1, to Completed, 3)? It is then no target of that quest's kill step: the
        Astrovoid Prisoners of 8833 (prerequisite 23666: 8833 or 8834 completed) share the step's TargetGroup with the
        Rioting Prisoners (47368, 47371, 47374; hostile, no prerequisite), the three it is done with."""
        p = prerequisites.get(creatures[cid].get('prerequisiteIdVisibility', 0)) if cid in creatures else None
        conditions = [(p['prerequisiteTypeId%d' % i], p['prerequisiteComparisonId%d' % i], p['value%d' % i])
                      for i in range(3) if p['prerequisiteTypeId%d' % i]] if p else []
        return bool(conditions) and all(c == (6, 1, 3) for c in conditions)

    def targets(o):
        """`objective_targets`, less the kill targets shown only after a hand-in, when others are left."""
        role, ids = objective_targets(o)
        if role == 'kill':
            ids = [i for i in ids if not after_hand_in(i)] or ids
        return role, ids

    def cluster_units(o):
        """The units of a kill cluster step (type 15), as the server counts them (BezgelorWorld.Quest.KillClusters.units/1):
        `data` is the number of a cluster of the retail server, not a creature, so a Creature2 of that number is another
        unit (17173 of "Double Trouble", 7396, a Thundercall Channeler). The TargetGroup's members, of these only the ones
        the text names when it names one of them; without a TargetGroup those the text names, or KILL_CLUSTERS."""
        text = ' '.join(texts.get(str(o.get(k) or 0)) or '' for k in ('localizedTextIdFull', 'localizedTextIdShort'))
        named_in_text = [int(c) for c in re.findall(r'\$[mp]?\(?creature=(\d+)', text)]
        group = members(o.get('targetGroupIdRewardPane', 0))
        units = [m for m in group if m in named_in_text] or group or named_in_text or KILL_CLUSTERS.get(o['ID'], [])
        return list(dict.fromkeys(units))

    def objective_targets(o):
        """(role, creature ids) an objective needs, like the day-one bot's plan."""
        t, data, tg = o['type'], o['data'], o.get('targetGroupIdRewardPane', 0)
        if o['ID'] in NOT_UNIT_DATA:
            return None, []
        if o['ID'] in PLACEHOLDER_DATA:
            return 'activate', members(PLACEHOLDER_DATA[o['ID']])
        if t in KILL:
            return 'kill', [data]
        if t in KILL_GROUP:
            return 'kill', members(data)
        if t == 15:
            return 'kill', cluster_units(o)
        if t == 5 and tg != 0 and (linked_vehicles(o) or tour_groups().get(tg)):
            # Boarding the vehicle the text names is how it is done, and the ride objective after it
            # with the same TargetGroup is done when the ride ends (escort_routes.json `ride`): the
            # vehicle alone stands on the marker. The rest of the TargetGroup are a tour's sights,
            # seen from the ride; no table places them, and a ring of them on the boarding marker
            # hid the vehicle ("Hop on Aexa's Tour Hot Rod", 18912: nine holograms round the Hot
            # Rod, the tester replication 2026-10-22).
            return 'activate', linked_vehicles(o) or tour_groups()[tg]
        if t == 5 and tg != 0:
            return 'activate', list(dict.fromkeys(named(data, tg) + members(tg)))
        if t == 5 and (o.get('flags', 0) & 0x2A) == 0x0A:
            # A hidden, required, sequential step completes with the step before it
            # (Quest.ObjectiveRules.hidden_follow_up?/1): nothing is used for it. Its `data` is the
            # Spell4 of the scripted event (8295 of Capture the Mercenary 5607: Spell4 30705); a
            # Creature2 of the same number is an unrelated effect unit, not a target.
            return None, []
        if t in ACTIVATE and named(data, tg):
            return 'activate', named(data, tg)
        if t in ACTIVATE_GROUP:
            return 'activate', members(data)
        if t == 10:
            # `data` is a TargetGroup (ObjectiveRules, Unknown10); a creature of the same number is another unit. "Activate
            # the Holographic Recording" (16300 of From Genesis to Revelations, 9014): group 7933 is the recording panel
            # 52589, creature 7933 a nameless "[PH]" undertaker of Malgrave.
            return 'activate', members(data if data else tg) or ([data] if data in creatures else [])
        if t == 21:
            return 'activate', [data]
        if t == 28 and tg != 0:
            return 'activate', members(tg)
        if t == 32 and tg != 0:
            ms = members(tg)
            return ('activate', ms) if any(has_activate(m) for m in ms) else ('kill', ms)
        if t == 32:
            return virtual_collect_text_units(o)
        if t == 3:
            return 'talk', named(data, tg)
        if t == 18:
            # A type 9 group lists unit name ids (BezgelorData.UnitNameGroups). When it lists one id and the text
            # names one other creature, that creature is the target ("Give the ritual scales to the Calmwater
            # Lightningchanter", 8895: group 2787 lists 25575, a Graveyard wheelbarrow; the chanters are 34846).
            ms = members(data)
            g = groups.get(data)
            text = texts.get(str(o.get('localizedTextIdFull') or 0)) or ''
            named_in_text = list(dict.fromkeys(int(c) for c in re.findall(r'\$[mp]?\(?creature=(\d+)', text)))
            if (g and g['type'] == 9 and len(ms) == 1 and len(named_in_text) == 1 and named_in_text[0] != ms[0]
                    and named_in_text[0] in creatures):
                text_named_talk.add(o['ID'])
                return 'talk', named_in_text
            return 'talk', ms
        if t == 4 and tg != 0:
            return 'activate', members(tg)
        return None, []

    def virtual_collect_text_units(o):
        """(role, creature ids) of a VirtualCollect (32) with no TargetGroup: the creatures its text names, where its
        virtual item comes from, as the server counts them (ObjectiveRules.virtual_collect_text_units/1). The short
        text names the unit the step is done on, the full text the rest of the sentence too, so the short text's
        creatures come first: "Jump through $m(creature=58900)" (Tresayne's Late Arrival 7759, objective 18016) is
        done on the Eldan Energy Shards, which the capture never saw (they are shown only to a player on the quest);
        the full text's Primal Capacitor (58867, captured) is what the shards charge. A text that says to kill the
        unit ("Collect $vitem=1173 by killing $(creature=27743)", 18496) makes it a kill target."""
        found = {}
        for key in ('localizedTextIdShort', 'localizedTextIdFull'):
            text = texts.get(str(o.get(key) or 0)) or ''
            ids = [cid for cid in map(int, re.findall(r'\$[mp]?\(?creature=(\d+)', text)) if cid in creatures]
            if ids:
                found[key] = list(dict.fromkeys(ids))
        ids = found.get('localizedTextIdShort') or found.get('localizedTextIdFull') or []
        full = texts.get(str(o.get('localizedTextIdFull') or 0)) or ''
        kill = re.search(r'\b(?:kill|killing|defeat|defeating|slay|slaying)\b', full, re.I)
        return ('kill' if kill else 'activate'), ids

    def linked_vehicles(o):
        """Vehicles (Creature2 CreationTypeEnum 3 or 9 with a UnitVehicle) the objective's text names: boarding
        one is how the objective is done, whatever its TargetGroup holds ("Hop on $(creature=69791) for a tour of
        Illium", 18912, whose TargetGroup 12582 holds only the tour's sights; 9898's holds its Grinder too)."""
        text = texts.get(str(o.get('localizedTextIdFull') or 0)) or ''
        return [cid for cid in map(int, re.findall(r'\$\(creature=(\d+)\)', text))
                if cid in creatures and creatures[cid].get('CreationTypeEnum') in (3, 9)
                and creatures[cid].get('unitVehicleId')]

    def boarded_before(q, o, ids):
        """Does an objective of quest `q` before `o` board one of the taxis `ids` (SucceedCSI, `data` the taxi, which
        flies its own route)? A vehicle the player steers may be needed again further on (the battle suits of 6161
        and 6493)."""
        return any(b['type'] == 12 and b.get('data') in ids and creatures[b['data']].get('CreationTypeEnum') == 9
                   for b in itertools.takewhile(lambda b: b['ID'] != o['ID'], quest_objectives(q)))

    tour_group_cache = {}

    def tour_groups():
        """TargetGroup -> the vehicles of the ActivateEntity objectives with that group whose text names a
        vehicle (`linked_vehicles`): a tour's boarding group, which its ride objective shares."""
        if not tour_group_cache:
            tour_group_cache[None] = []
            for ob in objectives.values():
                g = ob.get('targetGroupIdRewardPane', 0)
                if ob['type'] == 5 and g and linked_vehicles(ob):
                    tour_group_cache.setdefault(g, [])
                    tour_group_cache[g] = list(dict.fromkeys(tour_group_cache[g] + linked_vehicles(ob)))
        return tour_group_cache

    def has_activate(cid):
        c = creatures.get(cid)
        return bool(c) and any(c.get('spell4IdActivate0%d' % i, 0) for i in range(4))

    def usable(role, ids):
        """The members an activation can be done on: those with an activation spell, when any member has one.
        A TargetGroup can mix the unit the player uses with look-alikes that cannot be used. A member the step's
        quest ability is refused on is not one (`REFUSED_BY_ABILITY`): when no other member has one, the whole group is
        returned, and nothing is placed when a member of it stands."""
        activated = [i for i in ids if has_activate(i) and i not in REFUSED_BY_ABILITY]
        if role == 'activate' and activated:
            return activated
        return ids

    def ids_of(c, prefix):
        return [c[k] for k in sorted(c) if k.startswith(prefix) and isinstance(c[k], int) and c[k] > 0]

    givers = collections.defaultdict(list)
    receivers = collections.defaultdict(list)
    for cid, c in creatures.items():
        for q in ids_of(c, 'questIdGiven'):
            givers[q].append(cid)
        for q in ids_of(c, 'questIdReceive'):
            receivers[q].append(cid)

    # A giver that is only the face of the communicator call that delivers its quests: a CommunicatorMessages row
    # with questIdDelivered = the quest and creatureId = the giver, for every quest it gives, and no quest it takes
    # in. The call offers the quest (BezgelorWorld.Quest.Communicator). Such a giver is not placed where the capture
    # has the NPC itself (`drop_call_faces` below).
    call_faces = collections.defaultdict(set)
    for m in load('CommunicatorMessages.json'):
        if m.get('questIdDelivered') and m.get('creatureId'):
            call_faces[m['creatureId']].add(m['questIdDelivered'])
    call_only_givers = {cid for cid, qs in call_faces.items() if cid in creatures
                        and set(ids_of(creatures[cid], 'questIdGiven')) <= qs
                        and not ids_of(creatures[cid], 'questIdReceive')}

    def receiver_for(qid, rec):
        """The one receiver of quest `qid` that stands at its receiver location.

        A quest's receivers (Creature2 questIdReceive) are alternatives: any of them takes
        the hand-in. Report 52: the four Artemis Zins of "Unlocking Knowledge" (5861) stood
        together at its receiver location, three of them the Deradune and Ellevar copies the
        capture saw on the other continent. One stands there: one with no captured spawn
        anywhere (the others stand where they were seen), else one whose visibility
        prerequisite names the quest (the copy the client shows for this hand-in: Scout Furlo
        23103, shown once 3297 is achieved), else the lowest id.
        """
        def names_quest(cid):
            p = prerequisites.get(creatures[cid].get('prerequisiteIdVisibility') or 0) or {}
            return any(p.get('prerequisiteTypeId%d' % i) and p.get('objectId%d' % i) == qid for i in range(3))

        return min(rec, key=lambda cid: (cid in any_spawned, not names_quest(cid), cid))

    def gate_names_quest(cid, qid, depth=3):
        """Does Creature2 `cid`'s visibility prerequisite name quest `qid` (a Quest condition, type 6, or
        an objective state, type 43, directly or through the prerequisites it combines, type 11)?"""
        def walk(pid, d):
            p = prerequisites.get(pid or 0)
            if not p or d < 0:
                return False
            for i in range(5):
                t, o = p.get('prerequisiteTypeId%d' % i), p.get('objectId%d' % i)
                if t in (6, 43) and o == qid:
                    return True
                if t == 11 and walk(o, d - 1):
                    return True
            return False
        return walk(creatures[cid].get('prerequisiteIdVisibility'), depth)

    def quest_objectives(q):
        return [objectives[q[k]] for k in ('objective0', 'objective01', 'objective02', 'objective03', 'objective04', 'objective05')
                if q.get(k) and q[k] in objectives]

    def markers(o):
        out = []
        for i in range(4):
            w = wl.get(o.get('worldLocationsIdIndicator0%d' % i, 0))
            if w:
                out.append(w)
        return out

    def direction_markers(o, worlds, way_in=False, location=None):
        """The place an objective without a map marker of its own is at: the first location of
        its QuestDirection (the client's direction arrow for the objective; the server reads the
        first one as "where the objective is" too, `Quest.Info`) that lies in one of `worlds`.
        Returned as a stand-in marker (a copy of the WorldLocation2 row, with the direction and
        entry it came from in `_direction`). With `location`, the entry of that WorldLocation2 instead of the first.

        None when the direction leads into an instance's map first (`instances/*.json`): the objective is done in there,
        and its place out here is the way in, which `way_in` asks for. Defenders of the Cube 7384 and A Race Against Time
        7376 (GitHub #2598): eight of Exo-Lab XC42's constructs and Kevo stood on the floor over the lab.
        """
        d = directions.get(o.get('questDirectionId', 0))
        if not d:
            return []
        for i in range(16):
            e = direction_entries.get(d.get('questDirectionEntryId%02d' % i, 0))
            w = wl.get(e['worldLocation2Id']) if e else None
            if w and w['worldId'] in instance_worlds and w['worldId'] not in worlds and not way_in:
                return []
            if w and w['worldId'] in worlds and location in (None, w['ID']):
                return [dict(w, _direction=(d['ID'], e['ID']))]
        return []

    def datacube_markers(ids, worlds):
        """The place of a datacube (Creature2 datacubeId) an objective without a map marker is done on: its Datacube's own
        worldLocation2Id. All 189 captured datacubes with such a location stand within 1.1 m of it. Returned as a
        stand-in marker, as `direction_markers` does. Fragments of the Past 5694 (GitHub #1216): the Fail-Safe Mechanism
        24858 stood beside the quest giver, 40 m from Datacube 100's location 47941, where Jabbithole's users saw it."""
        if len(ids) != 1:
            return []
        cube = datacubes.get(creatures[ids[0]].get('datacubeId') or 0)
        w = wl.get(cube['worldLocation2Id']) if cube else None
        return [dict(w, _datacube=cube['ID'])] if w and w['worldId'] in worlds else []

    def way_in_markers(o, worlds):
        """WAY_IN_MARKER_OBJECTIVES: the first location of the objective's QuestDirection in `worlds`, or the entry the
        table names, in place of its marker, which must stand at the direction's catch-all entry (WorldZone 0) or the
        run stops."""
        d = directions.get(o.get('questDirectionId', 0)) or {}
        own = {m['ID'] for m in markers(o)}
        catch_all = [e for e in (direction_entries.get(d.get('questDirectionEntryId%02d' % i, 0)) for i in range(16))
                     if e and e['worldZoneId'] == 0 and e['worldLocation2Id'] in wl]
        def near(e, m):
            w = wl[e['worldLocation2Id']]
            return math.dist((w['position0'], w['position1'], w['position2']),
                             (m['position0'], m['position1'], m['position2'])) <= max(m['radius'], w['radius']) + WAY_IN_REACH
        if not any(near(e, wl[m]) for e in catch_all for m in own):
            sys.exit('WAY_IN_MARKER_OBJECTIVES: objective %d: no marker of it is a catch-all entry of QuestDirection %d'
                     % (o['ID'], d.get('ID', 0)))
        why = WAY_IN_MARKER_OBJECTIVES[o['ID']]
        location = why[1] if isinstance(why, tuple) else None
        inside = direction_markers(o, worlds, location=location)
        if location and not inside and any(wl[m]['worldId'] in worlds for m in own):
            sys.exit('WAY_IN_MARKER_OBJECTIVES: objective %d: WorldLocation2 %d is no entry of QuestDirection %d in worlds %s'
                     % (o['ID'], location, d.get('ID', 0), sorted(worlds)))
        return [dict(m, _way_in=sorted(own)[0]) for m in inside]

    def way_in_receiver(qid):
        """WAY_IN_RECEIVERS: the first location of the quest's completion QuestDirection, and that direction's ID. The
        quest's receiver location must be the direction's catch-all entry (WorldZone 0) or the run stops."""
        d = directions.get(quests[qid].get('questDirectionIdCompletion', 0)) or {}
        entries = [e for e in (direction_entries.get(d.get('questDirectionEntryId%02d' % i, 0)) for i in range(16)) if e]
        if not any(e['worldZoneId'] == 0 and e['worldLocation2Id'] == quests[qid].get('WorldLocation2IdReceiver', 0)
                   for e in entries):
            sys.exit('WAY_IN_RECEIVERS: quest %d: its receiver location is no catch-all entry of QuestDirection %d'
                     % (qid, d.get('ID', 0)))
        return wl[entries[0]['worldLocation2Id']], d['ID']

    def live_count(cid):
        return captured_live_count[cid] + designed_counts[cid]

    def units_short(o, ids):
        """Does the objective have fewer live units (captured, and designed so far) than the
        count it needs, as far as the generator places them (MAX_SPAWNS_PER_OBJECTIVE)?"""
        count = max(o.get('count', 1), 1)
        return count > 1 and sum(live_count(i) for i in ids) < spawn_target(o, count)

    def target_markers(o, role, ids, worlds):
        """Where an objective's targets are placed: its map markers in `worlds`; when an
        activation has none there and needs more units than exist (a used unit counts once
        until it respawns: a checklist of one placed unit never completes), the first place its
        QuestDirection leads to in `worlds`."""
        if o['ID'] in WAY_IN_MARKER_OBJECTIVES:
            inside = way_in_markers(o, worlds)
            if inside:
                return inside
        if ids and all(i in instance_spawned for i in ids) and any(m['worldId'] in instance_worlds for m in markers(o)):
            # The instance spawns the target, and the objective has a marker in an instance's map: its marker out here is
            # the way in ("The Ascendant Champion", 5398: the Truthbound Harbinger 23419 inside world 1318, and the
            # portal to it in the Truthbound Encampment).
            return []
        mk = [m for m in markers(o) if m['worldId'] in worlds]
        if mk or role != 'activate' or not units_short(o, ids):
            return mk
        # An objective whose own markers lead into an instance is placed by the instance's
        # definition (the Combat Training Room's dummies): its direction is the way in.
        if any(m['worldId'] in instance_worlds for m in markers(o)):
            return mk
        return direction_markers(o, worlds)

    def tied_markers(q, o, cid, worlds):
        """The markers in `worlds` of the step of `q` that the unit `cid` is tied to (its Creature2
        questAnimStateId is `q`, questAnimObjectiveIndex that step), when that step is not `o` itself
        and names no unit of its own (no data, no TargetGroup): the tied unit is the only one that step
        has, and it is done where its marker is (`Quest.ObjectiveRules.anim_unit_steps/0`).
        "Place Incendiary Turrets" (7848 of Burn the Vermin Out, 5360) names the four Turret
        Locations 22696-22699 and has one marker 73 m wide (WorldLocation2 30951); each location is
        tied to its own hidden step, "Place a turret at Location Alpha" .. "Delta" (7876-7879), whose
        markers (16413-16416) stand in front of the buildings, on the terrain, where Jabbithole's
        users saw each location. A ring on the wide marker put them in a 12 m cross in the middle of
        the camp (reports 2140, 2188, 2234)."""
        c = creatures.get(cid) or {}
        if not q or c.get('questAnimStateId') != q['ID']:
            return []
        steps = quest_objectives(q)
        i = c.get('questAnimObjectiveIndex') or 0
        if i >= len(steps) or steps[i]['ID'] == o['ID'] or steps[i].get('data') \
                or steps[i].get('targetGroupIdRewardPane'):
            return []
        return [m for m in markers(steps[i]) if m['worldId'] in worlds]

    def named_markers(q, o, cid, worlds):
        """`(step, markers)`: the one other step of `q` that names the unit `cid` alone (its data, a
        count of 1), when `o` does not name it itself, and marks one point for it (markers no wider than POINT_MARKER_RADIUS) in `worlds`, or
        None. The unit stands on that point, not on `o`'s wider marker. "Find $m(creature=24119)"
        (8307 of Where Have All the Groomsmen Gone?, 5539) names the four Lopp Groomsmen 24119-24122
        by its TargetGroup and marks Softsnow Meadows (WorldLocation2 44055, 170 m wide); each
        groomsman is the data of its own hidden step, "Find Lopp Groomsman" (8239-8242), whose
        markers (17756-17759, 1 m) stand 150 to 330 m apart. A ring on the wide marker put the four
        in one cluster 23 m across away from all four (GitHub #2370)."""
        if not q or o.get('data') == cid:
            return None
        naming = [s for s in quest_objectives(q) if s['ID'] != o['ID'] and s.get('data') == cid]
        # One step only: a unit several steps name stands at several places in turn (the Invis Soul Sprount Song Trail
        # 22243, at three points of quest 5119), so no one of them is its place.
        if len(naming) != 1 or naming[0].get('count', 1) != 1:
            return None
        mk = [m for m in markers(naming[0]) if m['worldId'] in worlds]
        if mk and all(m['radius'] <= POINT_MARKER_RADIUS for m in mk):
            return naming[0], mk
        return None

    def place_target(world, q, o, role, ids, mk, j, n, label, respawn, repeat=False):
        """Place the `j`th of an objective's `n` units (`ids[j % len(ids)]`) on its markers `mk`, or,
        for a unit tied to another step that has markers (`tied_markers`), on that step's markers:
        the units of that creature are its own `n` share, slot `j // len(ids)`; or, for a unit
        another step names alone with a point marker (`named_markers`), on that point."""
        cid = ids[j % len(ids)]
        named = named_markers(q, o, cid, {world})
        if named:
            step, point = named
            share = len(range(j % len(ids), n, len(ids)))
            return place_on(world, cid, point, j // len(ids), share, q['ID'], role,
                            lambda m, o=o, step=step: ('objective %d: on the marker WorldLocation2 %d of step %d, '
                                                       'the step that names the unit alone (%s of %d)'
                                                       % (o['ID'], m['ID'], step['ID'], role, n)),
                            respawn)
        own = tied_markers(q, o, cid, {world})
        if own:
            share = len(range(j % len(ids), n, len(ids)))
            steps = quest_objectives(q)
            index = creatures[cid].get('questAnimObjectiveIndex') or 0
            step = steps[index]['ID']
            return place_on(world, cid, own, j // len(ids), share, q['ID'], role,
                            lambda m, o=o, step=step, index=index: ('objective %d: on the marker WorldLocation2 %d of step %d, '
                                                       'the step the unit is tied to (questAnimStateId %d, '
                                                       'questAnimObjectiveIndex %d) (%s of %d)'
                                                       % (o['ID'], m['ID'], step, q['ID'], index, role, n)),
                            respawn)
        return place_on(world, cid, mk, j, n, q['ID'], role, label, respawn, repeat=repeat)

    def objective_label(o, role, n, m):
        if '_freed' in m:
            return ('objective %d has no marker: at the holder Creature2 %d of the quest\'s "free" objective (%s of %d): guess'
                    % (o['ID'], m['_freed'], role, n))
        if '_way_in' in m:
            return ('objective %d marker WorldLocation2 %d is the way in: QuestDirection %d entry %d, WorldLocation2 %d (%s of %d)'
                    % (o['ID'], m['_way_in'], m['_direction'][0], m['_direction'][1], m['ID'], role, n))
        if '_datacube' in m:
            return ('objective %d has no marker: the own location of Datacube %d, WorldLocation2 %d (%s of %d)'
                    % (o['ID'], m['_datacube'], m['ID'], role, n))
        if '_direction' in m:
            return ('objective %d has no marker: QuestDirection %d entry %d, WorldLocation2 %d (%s of %d)'
                    % (o['ID'], m['_direction'][0], m['_direction'][1], m['ID'], role, n))
        return 'objective %d marker WorldLocation2 %d (%s of %d)' % (o['ID'], m['ID'], role, n)

    def display_info(cid):
        return display_of(cid, entries.get(creatures[cid].get('creature2DisplayGroupId', 0), []), displays)

    placed = collections.defaultdict(list)  # (world, cid) -> [position]
    designed_ids = set()
    out = []

    def place(world, cid, pos, zone, quest_id, role, label, respawn, repeat=False, provenance=None, twin=False):
        # Never a second unit within a metre of any spawn the world already makes, of
        # whatever creature (a captured live spawn, or a designed unit this run): two
        # spawns in one place are one too many, and the two may be different creatures.
        # (A `twin` is one no player sees together with the unit it stands on.)
        for p in [] if twin else live_all[world] + placed_all[world]:
            if math.dist(tuple(p), tuple(pos)) < 1.0:
                return False
        # A repeat (a top-up's second unit of the same creature) is meant to stand
        # near the first; the 1 m check above is what keeps them apart.
        for p in placed[(world, cid)]:
            if math.dist(p, pos) < NEARBY and role != 'kill' and not repeat:
                return False
        placed[(world, cid)].append(pos)
        placed_all[world].append(list(pos))
        designed_ids.add(cid)
        designed_counts[cid] += 1
        spawned_ids[world].add(cid)
        in_world[world][cid].append(list(pos))
        c = creatures[cid]
        level = c.get('maxLevel') or c.get('minLevel') or (quests[quest_id]['conLevel'] if quest_id in quests else 1)
        out.append({
            'world_id': world, 'creature_id': cid,
            'entity_type': INSTANCE_PORTAL if role == 'entrance' else entity_type(c), 'position': [round(v, 3) for v in pos],
            'rotation': [0.0, 0.0, 0.0], 'area_id': zone, 'display_info': display_info(cid),
            'faction1': c.get('factionId', 0), 'faction2': c.get('factionId', 0),
            'level': level, 'respawn_time_ms': respawn, 'quest_id': quest_id, 'role': role,
            # The name is the client's text (Creature2.localizedTextIdName); the
            # creature id is enough (BezgelorData.Names resolves it at load), and
            # `name` below is only the generator's filter for template rows.
            'basis': label,
            'provenance': provenance or ('guess' if label.endswith(': guess') else 'derived'),
        })
        return True

    # A hostile kill target whose objective marker lies in another world (an instance) stands, by the
    # rule below, beside the quest giver: in a town square that puts a hostile next to the NPC the player
    # must return to (Captain Thokov, quest 3770 "Finish Him!", beside Deadeye Brightland in Tremor Ridge:
    # the owner was attacked on arriving by the Camp Icefury exit, 2026-11-30). These stand apart instead:
    # creature -> (position, reason). Any role: the quest's other units of the same missing instance go
    # with it.
    # "Finish Him!" (3770) is played aboard the Skull's Eye (world 930, Map/TheSkullsEye), which the server
    # does not run. Its first objective (7792, "Meet Deadeye Brightland aboard the Skull's Eye") links
    # WorldLocation2 9377 in Algoroc's Crystal Shards (zone 365, among the Deadstar packs), 590 m west of
    # Tremor Ridge, and Jabbithole saw the Skull's Eye Access Panel 5 m from it (3348, -1044, -4297): the
    # place the ship was boarded. Thokov and the Escape Pod Terminal stand there, out of the settlement
    # (report 1200: Thokov, 40 m north of the giver, still stood in the town's road).
    SKULLS_EYE_BOARDING = (3343.728, -1045.069, -4294.48)
    # "Hot on the Icy Trail" (5079, Exile): the hidden, optional steps "Trip the ambush trigger" (16089) and three kills of
    # the Snowshadow Saboteur 22128 (7781) name no place. They stood round the giver in Thermock Hold, an Exile town
    # (#2651). The clues lead out of the town to the meeting place, the third clue; that the ambush is there is a guess.
    # They are shown on that step only (`Zone.VisibilityGates`, `@step_gates`).
    ICY_TRAIL_THIRD_CLUE = (4951.930176, -931.539978, -593.72998)
    KILL_APART = {
        13147: (SKULLS_EYE_BOARDING,
                'Captain Thokov where the Skull\'s Eye is boarded (WorldLocation2 9377, the Skull\'s Eye link of '
                'objective 7792), out of Tremor Ridge'),
        13306: (SKULLS_EYE_BOARDING,
                'the Escape Pod Terminal where the Skull\'s Eye is boarded (WorldLocation2 9377, the Skull\'s Eye '
                'link of objective 7792), out of Tremor Ridge'),
        22128: (ICY_TRAIL_THIRD_CLUE,
                'the Snowshadow Saboteurs at the third clue (WorldLocation2 15110, the marker of objective 7424), '
                'where the ambush of the hidden step waits, out of Thermock Hold'),
    }

    def ring(center, radius, j, n):
        if n <= 1:
            return list(center)
        r = max(RING_MIN, min(RING_MAX, radius * 0.5))
        a = 2 * math.pi * j / n
        return [center[0] + r * math.cos(a), center[1], center[2] + r * math.sin(a)]

    def ring_at(center, radius, a):
        r = max(RING_MIN, min(RING_MAX, radius * 0.5))
        return [center[0] + r * math.cos(a), center[1], center[2] + r * math.sin(a)]

    world_rows = {w['ID']: w for w in load('World.json')}
    terrains = {}

    def ground_height(world, x, z):
        """The terrain height under (x, z) in `world` (tools/terrain), or None without its file."""
        if world not in terrains:
            from check_spawns import Terrain
            name = ((world_rows.get(world) or {}).get('assetPath') or '').replace('\\', '/').split('/')[-1]
            path = os.path.join(args.terrain, name + '.bzt')
            terrains[world] = Terrain(path).height if name and os.path.exists(path) else None
        height = terrains[world]
        return height(x, z) if height else None

    def grounded(world, m, pos):
        """`pos` on the terrain when it is a ring place off the marker `m` and the marker stands on
        the terrain (within ON_GROUND): the ring keeps the marker's height, and on a slope that
        floats the unit or buries it. A Healing Hand (6575): the Injured Radiant Guard 12 m east of
        marker 23637 stood 5.3 m above the terrain, beyond the client's 5 m reach (a client test,
        2026-12-02: 'can't click'), and the one 12 m west 1.8 m under it. A marker off the
        terrain (a building, a bridge, a cave) leaves its ring at its own height: the terrain is
        not that floor; so does terrain that rises or falls more than the ring's own distance
        from the marker (a cliff, or a height map with no floor there: 2,330 m up beside
        marker 39350 of quest 8132)."""
        center = (m['position0'], m['position1'], m['position2'])
        if m.get('ID') in TERRAIN_MARKERS:
            here = ground_height(world, pos[0], pos[2])
            return pos if here is None else [pos[0], here, pos[2]]
        off = math.hypot(pos[0] - center[0], pos[2] - center[2])
        if off < 0.01:
            return pos
        at_marker = ground_height(world, center[0], center[2])
        here = ground_height(world, pos[0], pos[2])
        if at_marker is None or here is None or abs(center[1] - at_marker) > ON_GROUND \
                or abs(here - center[1]) > off:
            return pos
        return [pos[0], here, pos[2]]

    def on_floor(world, pos):
        """`pos` on the terrain when it stands more than REACH above it and the captured creatures
        within FLOOR_NEAR of it (at least two) all stand on the terrain (within ON_GROUND): the floor
        there is the ground they stand on, and nothing holds the unit up. A wide marker's centre is
        the middle of an area, not a floor (Big Bored Barrel 38720 of 7668 stood on the centre of
        WorldLocation2 49372, 70 m wide, 8.8 m above the ground of Radiant Beta Down, where the
        captured creatures 5 to 8 m from it stand and the player of report 2080 stood, out of reach:
        #1271). A unit under the terrain is left: it may be in a cave the capture saw no one in."""
        here = ground_height(world, pos[0], pos[2])
        if here is None or pos[1] - here <= REACH:
            return pos
        near = [p for p in captured_creatures[world] if math.hypot(p[0] - pos[0], p[2] - pos[2]) <= FLOOR_NEAR]
        if len(near) < 2:
            return pos
        for p in near:
            ground = ground_height(world, p[0], p[2])
            if ground is None or abs(p[1] - ground) > ON_GROUND:
                return pos
        return [pos[0], here, pos[2]]

    def marker_slot(markers, slot, count, attempt):
        """(position, marker) for the unit at `slot` of `count` across `markers`, after
        `attempt` earlier positions for that unit were refused.

        The first attempt is the unit's own ring slot on its marker; a refusal tries
        another place on the same ring, so a place is always tried rather than the unit
        dropped. Each retry turns by the golden angle from the slot before (report 50:
        the next of 24 slots stood 2 units from a taken one, and two Skeech Burrows of
        5960 stood side by side on each marker), so the units of a crowded marker spread
        around it. A single unit on a point (no ring) offsets onto a small ring around
        it once the point is taken.
        """
        m = markers[slot % len(markers)]
        center = (m['position0'], m['position1'], m['position2'])
        share = (sum(1 for k in range(count) if k % len(markers) == slot % len(markers))
                 if count > 1 else 1)
        if attempt == 0:
            if share > 1:
                return ring(center, m['radius'], slot // len(markers), share), m
            return list(center), m
        if share > 1:
            planned = 2 * math.pi * (slot // len(markers)) / share
            return ring_at(center, m['radius'], planned + attempt * GOLDEN_ANGLE), m
        return ring_at(center, 0.0, (attempt - 1) * GOLDEN_ANGLE), m

    def point_marker(center, radius=0.0, zone=0):
        """A stand-in WorldLocation2 row for a placement that has only a point (a spawn
        position, a mission's location): the same triangle marker_slot reads."""
        return {'ID': 0, 'position0': center[0], 'position1': center[1], 'position2': center[2],
                'radius': radius, 'worldZoneId': zone}

    def place_on(world, cid, markers, slot, count, quest_id, role, label, respawn, repeat=False):
        """Place a unit on the marker or location its rule gives it, at the first slot no
        other unit (any creature) already holds. `label` is a string or a
        `marker -> string` callable naming the position actually used. Returns True when
        the unit is placed; a rule never loses a unit to a taken spot while a free slot
        on its own marker remains.
        """
        for attempt in range(PLACE_ATTEMPTS):
            pos, m = marker_slot(markers, slot, count, attempt)
            pos = on_floor(m.get('worldId', world), grounded(m.get('worldId', world), m, pos))
            text = label(m) if callable(label) else label
            if place(m.get('worldId', world), cid, pos, m.get('worldZoneId', 0), quest_id, role, text, respawn, repeat):
                return True
        return False

    def hiding_places(world, o, ids, mk):
        """Captured spawns, within the objective's markers, of the creatures a kill objective's
        targets hide in: the objective's targetGroupIdRewardPane names them beside the targets
        (objective 15351: group 7728). Nearest the first marker first."""
        tg = o.get('targetGroupIdRewardPane', 0)
        if not tg:
            return []
        others = [m for m in dict.fromkeys(members(tg)) if m not in ids]
        areas = [((m['position0'], m['position1'], m['position2']), m['radius']) for m in mk]
        found = [(cid, tuple(p)) for cid in others for p in live_in_world[world].get(cid, [])
                 if any(math.dist(tuple(p), c) <= r for c, r in areas)]
        first = areas[0][0]
        return sorted(found, key=lambda e: (math.dist(e[1], first), e[0], e[1]))

    def place_hiding(world, o, role, ids, mk, n, qid, respawn):
        """A kill objective whose targets hide in other units (`hiding_places`): one target beside
        each hiding place in turn, rather than a ring on the marker, where they would be fought
        several at a time. (Those a script brings out are taken out again: SCRIPT_SPAWNED, the
        Bonerazer Ambushers of 6625.) True when the rule applied."""
        if role != 'kill':
            return False
        hides = hiding_places(world, o, ids, mk)
        if not hides:
            return False
        zone = mk[0].get('worldZoneId', 0)
        for j in range(n):
            hid, (x, y, z) = hides[j % len(hides)]
            place_on(world, ids[j % len(ids)], [point_marker((x + HIDE_OFFSET, y, z), 0.0, zone)], 0, 1, qid, role,
                     'objective %d: beside a spawn of %d it hides in (targetGroupIdRewardPane %d, %s of %d)'
                     % (o['ID'], hid, o['targetGroupIdRewardPane'], role, n), respawn)
        return True

    def one_pass():
        before = len(out)
        for world in WORLDS:
            offered = {}
            for cid, ps in in_world[world].items():
                c = creatures.get(cid)
                if not c:
                    continue
                for q in ids_of(c, 'questIdGiven'):
                    offered.setdefault(q, []).append((cid, ps[0]))
            for qid in sorted(offered):
                q = quests.get(qid)
                if not q or beyond_band(q) or not faction_ok(q, world):
                    continue
                if q['type'] == 5 or repeats(q) or (q.get('flags', 0) & 0x80000):
                    continue
                giver_pos = offered[qid][0][1]
                giver_cid = offered[qid][0][0]

                # receivers
                rec = [r for r in receivers.get(qid, []) if r in creatures and r not in NOT_OPEN_WORLD]
                if rec and not any(r in spawned_ids[world] for r in rec) and not (q.get('flags', 0) & 0x8):
                    locs = [wl.get(q.get('WorldLocation2IdReceiver', 0))] + [wl.get(q.get('worldLocation2IdAltReceiver0%d' % i, 0)) for i in range(3)]
                    locs = [w for w in locs if w and w['worldId'] == world]
                    # One of them (`receiver_for`): the receivers are alternatives.
                    cid = receiver_for(qid, rec)
                    if locs:
                        w = locs[0]
                        place_on(world, cid, [w], 0, 1, qid, 'receiver',
                                 'quest %d receiver location (WorldLocation2 %d)' % (qid, w['ID']), 0)
                    elif cid not in any_spawned and not handed_in_instance(q, cid) and \
                            guess_beside_giver(q, world, 'receiver', receiver_locations_anywhere(q)):
                        # (else handed in on another continent, where it stands, or in the quest map whose
                        # instance spawns it: Corrigan Doon 31899 of Knock Knock 6734 in the Tideborn tower, #996)
                        place_on(world, cid, [point_marker((giver_pos[0] + 4.0, giver_pos[1], giver_pos[2] + 4.0))], 0, 1, qid, 'receiver',
                                 "beside the quest giver %d (no receiver location in Quest2): guess" % giver_cid, 0)

                # objectives: those with a marker first, so that an objective without
                # one (a checklist of the same creatures) doesn't place them again
                objs = quest_objectives(q)
                objs.sort(key=lambda o: 0 if [m for m in markers(o) if m['worldId'] == world] else 1)
                for o in objs:
                    role, ids = targets(o)
                    if not role or not ids:
                        continue
                    ids = [i for i in dict.fromkeys(ids) if i in creatures and i not in NOT_OPEN_WORLD]
                    if qid in OWN_MARKER_QUESTS:
                        # The units of this quest's own markers: those of its creatures with none near them.
                        own = [m for m in markers(o) if m['worldId'] == world]
                        ids = [i for i in ids
                               if own and not any(math.dist(tuple(p), (m['position0'], m['position1'], m['position2'])) <= m['radius'] + NEARBY
                                                  for m in own for p in in_world[world][i])]
                        if not ids:
                            continue
                    elif (ids and any(i in spawned_ids[world] for i in ids)
                            and not any(i in spawned_ids[world] for i in usable(role, ids))):
                        # The members standing here cannot be activated; the ones that can stand nowhere here.
                        ids = usable(role, ids)
                    elif not ids or any(i in spawned_ids[world] for i in ids):
                        continue
                    mk = target_markers(o, role, ids, {world})
                    # Without a marker here the creatures are only invented when they
                    # exist nowhere (a guess beside the quest giver); with one, when
                    # they are missing from this world.
                    if not mk and any(i in any_spawned for i in ids):
                        continue
                    if not mk and all(placed[(world, i)] for i in ids):
                        continue
                    if not mk:
                        # An instance's boss (`encounter_bosses`) is spawned by the instance, never guessed into this world;
                        # nor is any other unit an instance spawns (`instance_units`: Boss Xagg 16707 and the Dust
                        # Stalker's two panels of 4516 stood round the giver in Camp Dustdevil, report 2052).
                        ids = [i for i in ids if not placed[(world, i)] and i not in bosses and i not in instance_spawned]
                        if not ids:
                            continue
                    if not mk and q['conLevel'] > UNGATED_LEVEL and markers(o):
                        # The objective's markers are in another world: its units stand there (`place_missing_creatures`),
                        # or are listed unplaced when that world has no spawns (Arcterra, Star-Comm Basin); never round a
                        # giver here.
                        continue
                    if not mk and role == 'activate':
                        mk = datacube_markers(ids, {world})
                    # A talk target without a marker stands where its QuestDirection points first ("Meet with
                    # the Augmentation Avatar inside the Augmentation Chamber", 6969: in the chamber, not by the
                    # quest giver 800 m away).
                    if not mk and (role == 'talk' or o['ID'] in DIRECTION_OBJECTIVES):
                        mk = direction_markers(o, {world})
                    if not mk and q['conLevel'] > BAND_1_1_LEVEL:
                        # No marker: the client's own direction arrow for the objective, before a guess.
                        mk = direction_markers(o, {world})
                    if not mk and not guess_beside_giver(q, world, role, []):
                        continue
                    count = max(o.get('count', 1), 1) if role != 'talk' or o['ID'] in text_named_talk else 1
                    n = max(spawn_target(o, count), len(ids)) if role != 'talk' or o['ID'] in text_named_talk else len(ids)
                    respawn = 0 if role == 'talk' else RESPAWN_MS
                    if mk and place_hiding(world, o, role, ids, mk, n, qid, respawn):
                        continue
                    for j in range(n):
                        cid = ids[j % len(ids)]
                        if mk:
                            place_target(world, q, o, role, ids, mk, j, n,
                                         lambda m, o=o, role=role, n=n: objective_label(o, role, n, m),
                                         respawn, repeat='_direction' in mk[0] or qid in CLUSTERED_QUESTS or o['ID'] in text_named_talk)
                        elif cid in KILL_APART:
                            place_on(world, cid, [point_marker(KILL_APART[cid][0], 4.0)], j, n, qid, role,
                                     'objective %d has no marker in this world: %s: guess' % (o['ID'], KILL_APART[cid][1]), respawn)
                        else:
                            point = (giver_pos[0] + 6.0, giver_pos[1], giver_pos[2]) if n == 1 else (giver_pos[0], giver_pos[1], giver_pos[2])
                            place_on(world, cid, [point_marker(point, 20.0)], j, n, qid, role,
                                     'objective %d has no marker: around the quest giver %d: guess' % (o['ID'], giver_cid), respawn)
        return len(out) - before

    # Chain quests whose giver is also their receiver and has no spawn in the world (the capture
    # never saw the NPC: "Mender Bender" 6306 and "Save the Keepers" 6304 of Queen Myala Everstar):
    # the NPC stands at the quest's receiver location, the client's own pointer to where it is
    # handed in. Only quests that follow another quest (Quest2 preq_quest0) in a levelling zone.
    zone_rows = {z['id']: z for z in load('zones.json')}

    def zone_family(zid):
        seen = 0
        while zid in zone_rows and seen < 12:
            n = texts.get(str(zone_rows[zid]['name_text_id']))
            if n in LEVELLING_ZONES:
                return n
            zid = zone_rows[zid].get('parent_zone_id')
            seen += 1
        return None

    global _zone_family
    _zone_family = zone_family

    def sweep_zone_family(zid):
        """The audit's zone family: the levelling zones and the capital cities it covers."""
        seen = 0
        while zid in zone_rows and seen < 12:
            n = texts.get(str(zone_rows[zid]['name_text_id']))
            if n in LEVELLING_ZONES or n in CAPITAL_ZONES:
                return n
            zid = zone_rows[zid].get('parent_zone_id')
            seen += 1
        return None

    def quest_in_sweep_scope(qid, q):
        """Is the quest one the coverage sweep covers? (own zone, or a giver/receiver spawn area.)"""
        if sweep_zone_family(q.get('worldZoneId') or 0) is not None:
            return True
        for cid in givers.get(qid, []) + receivers.get(qid, []):
            for _world, area in spawn_areas.get(cid, []):
                if sweep_zone_family(area) is not None:
                    return True
        return False

    recv_of = collections.defaultdict(set)
    for cid, c in creatures.items():
        for q in ids_of(c, 'questIdReceive'):
            recv_of[q].add(cid)
    for world in WORLDS:
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or not faction_ok(q, world) or q['type'] == 5
                    or repeats(q) or not q.get('preq_quest0') or zone_family(q.get('worldZoneId') or 0) is None):
                continue
            gs = [g for g in givers.get(qid, []) if g in recv_of[qid] and g in creatures and g not in NOT_OPEN_WORLD]
            loc = wl.get(q.get('WorldLocation2IdReceiver', 0))
            if not gs or not loc or loc['worldId'] != world or any(g in spawned_ids[world] or g in any_spawned for g in givers.get(qid, [])):
                continue
            place_on(world, gs[0], [loc], 0, 1, qid, 'giver',
                     'quest %d giver is its receiver and has no spawn: at the receiver location (WorldLocation2 %d), after quest %d' % (qid, loc['ID'], q['preq_quest0']), 0)

    # Givers, receivers and objective targets no capture ever saw (#308). The static audit names
    # them by code (`giver_no_spawn`, `receiver_no_spawn`, `target_no_spawn`); here they are found
    # the same way: a creature of a levelling quest that has no spawn anywhere. Each is placed from
    # the client's own pointer, in this order:
    #
    #   * a receiver: the quest's receiver location;
    #   * a giver: the receiver location of the quest it is given after (the chain rule above),
    #     else the quest's own receiver location when the giver is the receiver too, else the first
    #     objective's map marker;
    #   * an objective target: the objective's map markers, spread over the marker's radius when it
    #     needs several (the `count`);
    #   * a path mission target: the mission's own location (PathMission worldLocation2Id00-03).
    #
    # Nothing is guessed: a creature with none of these is listed as unplaced with its reason.
    spawn_worlds = set(z['world_id'] for z in world_zone_spawns())
    sighted = sighted_worlds()
    # An instance with a spawn file of its own (instances/*.json: the Exile arkship, the New
    # Player Experience) is placed there, by hand; a designed spawn would stand beside it.
    instance_worlds = set()
    for f in sorted(os.listdir(DATA + 'instances')):
        if f.endswith('.json'):
            instance_worlds.add(json.load(open(DATA + 'instances/' + f)).get('world_id'))
    spawn_worlds -= instance_worlds
    unplaced = []

    def receiver_locations_anywhere(q):
        locs = [wl.get(q.get('WorldLocation2IdReceiver', 0))]
        locs += [wl.get(q.get('worldLocation2IdAltReceiver0%d' % i, 0)) for i in range(3)]
        return [w for w in locs if w]

    def zone_root(zid):
        seen = 0
        while zid in zone_rows and zone_rows[zid].get('parent_zone_id') in zone_rows and seen < 12:
            zid = zone_rows[zid]['parent_zone_id']
            seen += 1
        return zid if zid in zone_rows else None

    # The worlds each top-level WorldZone has captured spawns in (Wilderrun: 22; Grimvault and Malgrave: 1061;
    # Farside, whose sighted spawns carry no area id, and Arcterra: none).
    root_worlds = collections.defaultdict(set)
    for _cid, _areas in spawn_areas.items():
        for _w, _area in _areas:
            if zone_root(_area):
                root_worlds[zone_root(_area)].add(_w)

    def guess_beside_giver(q, world, role, elsewhere):
        """May a unit of quest `q` with no place of its own in `world` be guessed beside or round its giver there?

        Up to UNGATED_LEVEL, as in 1.1: yes. Above it the guess is refused when the quest has a place of its own in
        another world (`elsewhere`: a receiver location; an objective's markers are handled by the caller). Above
        BAND_1_1_LEVEL it is also refused when the giver's world is not one the quest's own places (its receiver
        locations and objective markers) lie in or its zone has captured spawns in (a capital's spaceport
        giver of a Farside, Arcterra or Grimvault quest: "Report to Walker's Landing" 8730, given at Spaceport Horizon
        in Thayd, is handed in on Farside, and a receiver guessed beside the giver then gave the next Farside quest
        there, and so on through the chain), and for a kill target (a hostile ringed round the giver attacks the players
        who come to it: Captain Thokov of 3770 needed `KILL_APART`). Such a unit is listed unplaced instead."""
        if q['conLevel'] <= UNGATED_LEVEL:
            return True
        if elsewhere:
            return False
        if q['conLevel'] <= BAND_1_1_LEVEL:
            return True
        if role == 'kill':
            return False
        own = {w['worldId'] for w in receiver_locations_anywhere(q)} | {m['worldId'] for o in quest_objectives(q) for m in markers(o)}
        return world in own | root_worlds.get(zone_root(q.get('worldZoneId') or 0), set())

    def receiver_locations(q):
        locs = [wl.get(q.get('WorldLocation2IdReceiver', 0))]
        locs += [wl.get(q.get('worldLocation2IdAltReceiver0%d' % i, 0)) for i in range(3)]
        return [w for w in locs if w and w['worldId'] in spawn_worlds]

    def objective_markers(o):
        return [w for w in markers(o) if w['worldId'] in spawn_worlds]

    def first_objective_markers(q):
        for o in quest_objectives(q):
            ms = objective_markers(o)
            if ms:
                return ms
        return []

    def handed_in_instance(q, cid):
        # The quest is done in an instance's map: its receiver location is there, and an objective's marker or the zone an
        # objective is to enter (type 17: "Lost in the Ring" 9837 leads into Fragment Zero, where 71762 takes it), and the
        # instance spawns the receiver.
        inside = lambda ws: [w for w in ws if w['worldId'] in instance_worlds]
        locs = inside(receiver_locations_anywhere(q))
        roots = {zone_root(w['worldZoneId']) for w in locs if w.get('worldZoneId')}
        return cid in instance_spawned and bool(locs) and \
            any(inside(markers(o)) or (o.get('type') == 17 and zone_root(o.get('data') or 0) in roots) for o in quest_objectives(q))

    def in_instance(q):
        # The quest's own pointers lead into an instance whose spawn file places its creatures.
        locs = [wl.get(q.get('WorldLocation2IdReceiver', 0))]
        locs += [w for o in quest_objectives(q) for w in markers(o)]
        return any(w and w['worldId'] in instance_worlds for w in locs)

    def mark_unplaced(cid, role, quest_id, reason):
        if role != 'path' and quest_id in quests and in_instance(quests[quest_id]):
            return
        unplaced.append({'creature_id': cid, 'role': role, 'quest_id': quest_id, 'reason': reason})

    def zone_inside(area, zone_id):
        """Is WorldZone `area` `zone_id` or one of its descendants (through parent_zone_id)?"""
        seen = 0
        while area in zone_rows and seen < 12:
            if area == zone_id:
                return True
            area = zone_rows[area].get('parent_zone_id')
            seen += 1
        return area == zone_id

    def freed_from_markers(q, o):
        """Where a kill target with no marker stands when the quest first has the player free it: the
        spot of the unit the earlier "free X from Y" objective (type 12, `data` the holder Y) names, as
        a point marker. Report 167: Maintaining One's Honor 3166 has the player open Mercenary Prison
        Cage 9885 and then slay Firewalker Jarrok 9799, who has no spawn and no marker of his own."""
        out_markers = []
        for o2 in quest_objectives(q):
            if o2['ID'] == o['ID'] or o2.get('type') != 12 or o2.get('data') not in creatures:
                continue
            for world in sorted(spawn_worlds):
                for pos in live_in_world[world].get(o2['data'], [])[:1]:
                    w = point_marker(tuple(pos))
                    w['worldId'] = world
                    w['_freed'] = o2['data']
                    out_markers.append(w)
        return out_markers[:1]

    def place_missing_creatures():
        before = len(out)
        # The audit names a quest when *none* of the creature it needs has a spawn, not when one
        # of several is missing: only then is there nothing in the world to use.
        def none_spawned(ids):
            return not any(i in any_spawned or i in designed_ids for i in ids)

        # Copies of one NPC, each shown from another quest's hand-in on, that `place_far_receivers` stands at that hand-in.
        own_hand_in = set()

        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q)
                    or (q.get('flags', 0) & 0x80000)):
                continue
            recv_locs = receiver_locations(q)
            if qid not in EXTRA_QUESTS and not quest_in_sweep_scope(qid, q):
                continue
            first_markers = first_objective_markers(q)

            # Receivers: the quest's receiver location.
            qrec = [c for c in receivers.get(qid, []) if c in creatures and c not in NOT_OPEN_WORLD]
            if qrec and none_spawned(qrec):
                if recv_locs:
                    # (One of them, `receiver_for`: the receivers are alternatives.)
                    w = recv_locs[0]
                    place_on(w['worldId'], receiver_for(qid, qrec), [w], 0, 1, qid, 'receiver',
                             'quest %d receiver location (WorldLocation2 %d)' % (qid, w['ID']), 0)
                else:
                    elsewhere = receiver_locations_anywhere(q)
                    for cid in qrec:
                        mark_unplaced(cid, 'receiver', qid,
                                      'receiver location WorldLocation2 %d is in world %d, which the server does not spawn'
                                      % (elsewhere[0]['ID'], elsewhere[0]['worldId']) if elsewhere
                                      else 'no receiver location in Quest2, and no other source row')

            # Givers: the chain location, the same-creature receiver location, else the first marker.
            qgiv = [c for c in givers.get(qid, []) if c in creatures and c not in NOT_OPEN_WORLD]
            if qgiv and none_spawned(qgiv):
                for cid in qgiv:
                    if cid in designed_ids or cid in own_hand_in:
                        continue
                    if not receivers.get(qid):
                        # Nobody to hand it in to, in person or over the datachron: the client offers the call only for
                        # a quest some Creature2 row receives (Quest:GetContactInfo, 0x140663eb0). Torine Battlecall
                        # 6558 is the one such quest a rule below would offer; retail's players very likely never
                        # had it.
                        mark_unplaced(cid, 'giver', qid, 'no Creature2 row receives the quest, so nobody can take the hand-in')
                        continue
                    preq = quests.get(q.get('preq_quest0') or 0)
                    plocs = receiver_locations(preq) if preq else []
                    if plocs:
                        w = plocs[0]
                        place_on(w['worldId'], cid, [w], 0, 1, qid, 'giver',
                                 'quest %d giver at the receiver location of the quest it follows, %d (WorldLocation2 %d)' % (qid, preq['ID'], w['ID']), 0)
                    elif cid in receivers.get(qid, []) and recv_locs:
                        # Copies of one NPC, each shown from another quest's hand-in on: the one whose visibility
                        # prerequisite names this quest stands here, the others at their own quests' receiver
                        # locations (`place_far_receivers`). The Caretaker of Augment Facility X426 (26056, 26058,
                        # 26059, 26060; Indoctrination Denied 5824): all four stood at the marker of 5824, and one more
                        # was seen after each quest (#2662).
                        if not gate_names_quest(cid, qid) and any(gate_names_quest(c, qid) for c in qgiv):
                            own_hand_in.add(cid)
                            continue
                        w = recv_locs[0]
                        place_on(w['worldId'], cid, [w], 0, 1, qid, 'giver',
                                 'quest %d giver is its receiver and has no spawn: at the receiver location (WorldLocation2 %d)' % (qid, w['ID']), 0)
                    elif first_markers:
                        place_on(first_markers[0]['worldId'], cid, [first_markers[0]], 0, 1, qid, 'giver',
                                 'quest %d giver at the first objective marker (WorldLocation2 %d)' % (qid, first_markers[0]['ID']), 0)
                    else:
                        mark_unplaced(cid, 'giver', qid, 'no quest it follows with a receiver location, not its own receiver, no objective marker')

            # Objective targets: the objective's markers.
            for o in quest_objectives(q):
                role, ids = targets(o)
                if not role or not ids:
                    continue
                ids = [i for i in dict.fromkeys(ids) if i in creatures and i not in NOT_OPEN_WORLD]
                if ids and not none_spawned(ids) and none_spawned(usable(role, ids)):
                    # Only look-alikes that cannot be activated stand (`usable`): place the members that can.
                    ids = usable(role, ids)
                elif not ids or not none_spawned(ids):
                    continue
                ids = [i for i in ids if i not in designed_ids]
                if not ids:
                    continue
                mk = target_markers(o, role, ids, spawn_worlds)
                if not mk and role == 'activate' and not markers(o):
                    mk = datacube_markers(ids, spawn_worlds)
                if not mk and q['conLevel'] > BAND_1_1_LEVEL and not markers(o):
                    mk = direction_markers(o, spawn_worlds)
                if not mk and role == 'kill':
                    mk = freed_from_markers(q, o)
                if not mk:
                    for cid in ids:
                        if role == 'kill' and cid in bosses:
                            continue  # stands in its instance
                        mark_unplaced(cid, role, qid, 'objective %d has no map marker in a world the server spawns' % o['ID'])
                    continue
                count = max(o.get('count', 1), 1) if role != 'talk' or o['ID'] in text_named_talk else 1
                n = max(spawn_target(o, count), len(ids)) if role != 'talk' or o['ID'] in text_named_talk else len(ids)
                respawn = 0 if role == 'talk' else RESPAWN_MS
                same_world = [m for m in mk if m['worldId'] == mk[0]['worldId']]
                if place_hiding(mk[0]['worldId'], o, role, ids, same_world, n, qid, respawn):
                    continue
                for j in range(n):
                    place_target(mk[j % len(mk)]['worldId'], q, o, role, ids, mk, j, n,
                                 lambda m, o=o, role=role, n=n: objective_label(o, role, n, m), respawn,
                                 repeat='_direction' in mk[0] or o['ID'] in text_named_talk)
        return len(out) - before

    def own_height(p, world):
        """Is a unit the player uses at `p` to be sent at its own height? On a bale, a crate, a floor the client would lower it
        onto the terrain under it."""
        ground = ground_height(world, p[0], p[2])
        return ground is not None and p[1] - ground > OFF_GROUND

    def place_stations():
        for captured, (world, cid, quest_of, why) in sorted(STATIONS.items()):
            for z in world_zone_spawns():
                for s in z.get('creature_spawns', []) if z['world_id'] == world else []:
                    if s['creature_id'] != captured:
                        continue
                    if not place(world, cid, tuple(s['position']), s['area_id'], quest_of[s['area_id']], 'activate',
                                 why % (s['id'], s['quest_checklist_idx']), RESPAWN_MS, repeat=True, twin=True):
                        sys.exit('STATIONS: no place for %d on %d' % (cid, s['id']))
                    if own_height(s['position'], world):
                        out[-1]['keep_height'] = True

    def place_quest_places():
        """The units of jabbithole_quest_places.json on the places the archive has for them, in the square metre and on
        the surface that file gives. Of 109 kinds of captured quest objects the archive has eight or more places for,
        the captures hold a unit on every place (the median; three in four kinds on 81 % or more): a thing that stands
        still has one unit on each. A creature that walks was seen in many places, so it gets the objective's count and
        no more, inside the step's markers first, each next one farthest from those that stand. A place belongs to the quest
        whose marker is nearest (one Turret serves 7756 and 8061), and none beyond SEEN_REACH of every marker counts:
        the archive's creature may be another quest's too."""
        doc = json.load(open(DATA + 'jabbithole_quest_places.json'))
        steps = []
        for u in doc['units']:
            # of several steps that name the unit, the one that counts most of them
            for o in sorted(quest_objectives(quests[u['quest_id']]), key=lambda o: -o.get('count', 1)):
                role, ids = targets(o)
                if role in ('activate', 'kill') and u['creature_id'] in ids:
                    mk = [m for m in target_markers(o, role, [u['creature_id']], {u['world_id']})]
                    # without a marker: round the target's captured units, as the top-up does
                    mk = mk or [point_marker(p) for p in live_in_world[u['world_id']].get(u['creature_id'], [])]
                    if mk:
                        steps.append((u, o, role, ids, mk))
                        break

        def away(p, mk):
            return min(math.hypot(p[0] - m['position0'], p[2] - m['position2']) for m in mk)

        namesakes = collections.defaultdict(list)
        for i in creatures:
            namesakes[name(i)].append(i)
        held_here = set()  # places this rule has put a unit on
        step_units = {}  # objective -> the walking units placed for it
        needed = {}  # objective -> the walking units it lacks, shared among its creatures
        spots = [[tuple(p) for p in s[0]['places']] for s in steps]
        for n, (u, o, role, ids, mk) in enumerate(steps):
            world, cid, qid = u['world_id'], u['creature_id'], u['quest_id']
            # The archive's creature may serve several quests (the Turrets of 7756 and 8061): a place, and a unit, is the
            # quest's whose marker is nearest.
            shared = [s[4] for s in steps if s[0]['world_id'] == world and s[0]['datacube_creatures'] == u['datacube_creatures']]

            def ours(p):
                return away(p, mk) <= min([SEEN_REACH] + [away(p, m) + 0.01 for m in shared])

            # Creatures of one quest seen on the same places (the two XAS Researchers) take turns.
            mates = [k for k, s in enumerate(steps) if s[0]['quest_id'] == qid and s[0]['world_id'] == world and spots[k] == spots[n]]
            mine = [p for i, p in enumerate(p for p in spots[n] if ours(p)) if mates[i % len(mates)] == n]
            # (live units: a captured record of a kind the server never spawns holds no place, the copter of 5489)
            standing = [q for i in ids for q in live_in_world[world].get(i, []) + placed[(world, i)] if ours(q)]
            # A place where a unit of this name stands is that unit's: the archive knows a creature by its name only (the
            # Climate Beacons of Farside are the Exiles' of 7868 and the Dominion's of 7869).
            held = [q for i in namesakes[name(cid)] for q in live_in_world[world].get(i, []) + placed[(world, i)]]
            mine = [p for p in mine if all(math.hypot(p[0] - q[0], p[2] - q[2]) > SEEN_APART for q in held)]
            chosen = []
            if u['stands_still']:
                for p in mine:
                    if all(math.dist(p, q) > SEEN_APART for q in chosen):
                        chosen.append(p)
            else:
                need = needed.setdefault(o['ID'], max(spawn_target(o, max(o.get('count', 1), 1)) - len(standing), 0))
                share = [k for k, s in enumerate(steps) if s[1]['ID'] == o['ID']]
                need = need // len(share) + (share.index(n) < need % len(share))
                # inside the areas the client draws; when those hold too few, the nearest to them
                mine.sort(key=lambda p: max(0.0, min(math.hypot(p[0] - m['position0'], p[2] - m['position2']) - m['radius'] for m in mk)))
                inside = sum(any(math.hypot(p[0] - m['position0'], p[2] - m['position2']) <= m['radius'] for m in mk) for p in mine)
                mine = mine[:max(inside, need)]
                # far from every unit of the step, whatever its creature (two researchers of 4621 stood 2 m apart)
                others = step_units.setdefault(o['ID'], [])
                while mine and len(chosen) < need:
                    p = (max(mine, key=lambda p: min(math.dist(p, q) for q in others)) if others
                         else min(mine, key=lambda p: away(p, mk)))
                    others.append(p)
                    mine.remove(p)
                    chosen.append(p)
            label = ("Jabbithole's database (Datacube creature%s %s): one of %d places where its users saw this unit; the height "
                     "is the client's surface there" % ('s' if len(u['datacube_creatures']) > 1 else '',
                                                        ' and '.join(map(str, u['datacube_creatures'])), u['sightings']))
            for p in chosen:
                zone = min(mk, key=lambda m: away(p, [m])).get('worldZoneId', 0)
                ground = ground_height(world, p[0], p[2])
                # two quests' units seen in one square metre (the parts of 9149 and 9161) stand side by side
                # (a place another unit holds, a captured one of another name, stays that unit's)
                beside = [(SEEN_BESIDE, 0), (-SEEN_BESIDE, 0), (0, SEEN_BESIDE), (0, -SEEN_BESIDE)] if tuple(p) in held_here else []
                for dx, dz in [(0, 0)] + beside:
                    there = ground_height(world, p[0] + dx, p[2] + dz)
                    rise = there - ground if (dx or dz) and None not in (there, ground) else 0.0
                    if abs(rise) <= OFF_GROUND and place(
                            world, cid, (p[0] + dx, p[1] + rise, p[2] + dz), zone, qid, role,
                            label + ('; beside the unit of another quest seen there' if dx or dz else ''),
                            RESPAWN_MS, repeat=True, provenance='reference'):
                        if role == 'activate' and own_height(p, world):
                            out[-1]['keep_height'] = True
                        held_here.add(tuple(p))
                        break

    # First the units whose places the Jabbithole archive has, so that no rule guesses at them.
    for qid, (cid, role, world, area, cited, spots) in sorted(SIGHTED_QUEST_UNITS.items()):
        for i, (x, z) in enumerate(spots):
            x, z = x + math.copysign(0.5, x), z + math.copysign(0.5, z)
            height = ground_height(world, x, z)
            if height is None:
                sys.exit('SIGHTED_QUEST_UNITS: no terrain of world %d for creature %d' % (world, cid))
            if not place(world, cid, (x, height, z), area, qid, role,
                         "Jabbithole's database (%s): one of %d places where its users saw this unit; the height is the "
                         "terrain's" % (cited, len(spots)), RESPAWN_MS, repeat=True, provenance='reference'):
                sys.exit('SIGHTED_QUEST_UNITS: creature %d at %s stands on another unit' % (cid, (x, z)))
    for qid, cid, role, world, area, cited, respawn, walks, spots in SIGHTED_HIDDEN_UNITS:
        for spot in spots:
            x, z = (v if isinstance(v, float) else v + math.copysign(0.5, v) for v in (spot[0], spot[-1]))
            height = spot[1] if len(spot) == 3 else ground_height(world, x, z)
            if height is None:
                sys.exit('SIGHTED_HIDDEN_UNITS: no terrain of world %d for creature %d' % (world, cid))
            if not place(world, cid, (x, height, z), area, qid, role,
                         "Jabbithole's database (%s): one of %d places where its users saw this unit; the height is the %s"
                         % (cited, len(spots), "floor's of the client's map" if len(spot) == 3 else "terrain's"),
                         respawn, repeat=True, provenance='reference'):
                sys.exit('SIGHTED_HIDDEN_UNITS: creature %d at %s stands on another unit' % (cid, spot))
            if walks:
                out[-1]['wander'] = walks
    for qid, (world, units) in sorted(SIGHTED_ROOM_UNITS.items()):
        for cid, role, area, cited, spots in units:
            for pos in spots:
                label = ("Jabbithole's database (%s): where its users saw this unit; the height is the floor's of the "
                         "client's map" % cited)
                counted = COUNTED_ROOMS.get((qid, area))
                if counted:
                    label += ('; how many stand in this room is our count (%s): a recording of its minimap would settle it'
                              % counted)
                if not place(world, cid, pos, area, qid, role, label, RESPAWN_MS, repeat=True,
                             provenance='guess' if counted else 'reference'):
                    sys.exit('SIGHTED_ROOM_UNITS: creature %d at %s stands on another unit' % (cid, (pos,)))
                if counted and role == 'kill':
                    # Only their number is a guess: they stand on their own ground and attack on sight like the others
                    # (a guessed kill target holds its fire: `stand_in` of designed_spawns.ex).
                    out[-1]['stand_in'] = False
    place_stations()
    place_quest_places()
    for qid, cid, role, area, mark in OWN_POINTS:
        m = wl[mark]
        if not place(m['worldId'], cid, (m['position0'], m['position1'], m['position2']), area, qid, role,
                     'WorldLocation2 %d, a point of the client for this unit' % mark, RESPAWN_MS, repeat=True):
            sys.exit('OWN_POINTS: creature %d at WorldLocation2 %d stands on another unit' % (cid, mark))
        if role == 'scenery':
            # The point is the unit's own height (a containment field's middle, in the air).
            out[-1]['keep_height'] = True
    for qid, cid, role, area, where, yaw, prop, why, provenance in FIGHT_UNITS:
        if isinstance(where, int):
            m = wl[where]
            where = (m['position0'], m['position1'], m['position2'])
        # (the archive's unit that 43729 takes the place of, 0.9 m off, is retired in designed_spawn_moves.json)
        if not place(1421, cid, where, area, qid, role, why, RESPAWN_MS, repeat=True, provenance=provenance, twin=cid == 43729):
            sys.exit('FIGHT_UNITS: creature %d at %s stands on another unit' % (cid, (where,)))
        out[-1].update(rotation=[yaw, 0.0, 0.0], faced=True)
        if prop:
            out[-1].update(active_prop_id=prop, keep_height=True)
    # Before the rules, so that they find these units standing.
    for oid, (qid, cid, area, cited, spots) in sorted(SIGHTED_QUEST_PROPS.items()):
        world = wl[objectives[oid]['worldLocationsIdIndicator00']]['worldId']
        for i, (pos, yaw, prop) in enumerate(spots):
            if not place(world, cid, pos, area, qid, 'activate',
                         "Jabbithole's database (%s): a place its users saw this unit objective %d counts, %d of %d; on the "
                         "map's own prop there" % (cited, oid, i + 1, len(spots)),
                         RESPAWN_MS, repeat=True, provenance='reference'):
                sys.exit('objective %d: the unit %d at %s stands on another one' % (oid, cid, pos))
            out[-1].update(rotation=[yaw, 0.0, 0.0], faced=True, active_prop_id=prop, keep_height=True)
    for forge, (pos, yaw, pitch, seen) in sorted(FORGE_SIGNS.items()):
        lies = ("on the hood of the captured forge %d, with the height and tilt of the hood in the client's model of the forge"
                % forge)
        label = ("Jabbithole's database (https://datacube.nexus/#/creatures/12347, whole metres): one of 18 places where its "
                 'users saw this unit; %s' % lies if seen else
                 'objective 14310: no sighting, so as on the other forges of its size: %s' % lies)
        if not place(22, 38957, pos, 2071, 7911, 'activate', label, RESPAWN_MS, repeat=True,
                     provenance='reference' if seen else 'derived'):
            sys.exit('FORGE_SIGNS: the sign of forge %d stands on another unit' % forge)
        out[-1].update(rotation=[yaw, pitch, 0.0], faced=True, keep_height=True)

    # A placed quest giver offers quests of its own, whose receivers and targets
    # may be missing too: go on until nothing new is placed.
    for _ in range(6):
        if one_pass() == 0:
            break

    # The quest creatures no placed giver reaches (the audit's `giver_no_spawn`,
    # `receiver_no_spawn` and `target_no_spawn`): place them now, and let another pass
    # give the givers just placed a chance to offer their own quests' targets.
    place_missing_creatures()
    for _ in range(6):
        if one_pass() == 0:
            break

    # The giver must stand in the zone the quest's accept prerequisite names (#qzc). A quest
    # can be offered in more than one zone (the Crimson Isle and Levian Bay copies of the same
    # quest, which exclude each other): its giver's spawn in the other zone leaves the player
    # unable to meet an InSubZone (type 26, Equal) condition on the zone the copy is in. When
    # none of a quest's givers has a spawn (captured or designed) whose WorldZone is Z or inside
    # Z, each giver that lacks one gets a second spawn inside Z: at the quest's receiver
    # location (when the giver is the receiver too), else at the receiver location of the quest
    # it follows, else at the quest's first objective marker there; with none of those, the
    # giver is listed unplaced. The client's Prerequisite rows are read like the other tables
    # (prerequisites.json).
    def prerequisite_zones(q):
        p = prerequisites.get(q.get('prerequisiteId') or 0)
        if not p:
            return []
        return list(dict.fromkeys(
            p.get('value%d' % i) for i in range(3)
            if p.get('prerequisiteTypeId%d' % i) == 26 and p.get('prerequisiteComparisonId%d' % i) == 1 and p.get('value%d' % i)))

    def giver_spawn_areas(cid):
        # The captured spawns and the designed ones this run has made so far, per world.
        return list(spawn_areas.get(cid, [])) + [(e['world_id'], e['area_id']) for e in out if e['creature_id'] == cid]

    def place_zone_givers():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q)
                    or (q.get('flags', 0) & 0x80000) or not quest_in_sweep_scope(qid, q)):
                continue
            qgiv = [c for c in givers.get(qid, []) if c in creatures and c not in NOT_OPEN_WORLD]
            if not qgiv:
                continue
            for zone in prerequisite_zones(q):
                if any(zone_inside(area, zone) for c in qgiv for _w, area in giver_spawn_areas(c)):
                    continue
                for cid in qgiv:
                    if any(zone_inside(area, zone) for _w, area in giver_spawn_areas(cid)):
                        continue
                    sources = []
                    recv = wl.get(q.get('WorldLocation2IdReceiver', 0))
                    if cid in receivers.get(qid, []) and recv and zone_inside(recv['worldZoneId'], zone):
                        sources.append((recv, 'at the receiver location (WorldLocation2 %d)' % recv['ID']))
                    preq = quests.get(q.get('preq_quest0') or 0)
                    if preq:
                        ploc = wl.get(preq.get('WorldLocation2IdReceiver', 0))
                        if ploc and zone_inside(ploc['worldZoneId'], zone):
                            sources.append((ploc, 'at the receiver location of the quest it follows, %d (WorldLocation2 %d)' % (preq['ID'], ploc['ID'])))
                    marker = next((m for o in quest_objectives(q) for m in markers(o) if zone_inside(m['worldZoneId'], zone)), None)
                    if marker:
                        sources.append((marker, 'at the first objective marker inside it (WorldLocation2 %d)' % marker['ID']))
                    if not sources:
                        mark_unplaced(cid, 'giver', qid, 'no place inside zone %d the accept prerequisite names' % zone)
                        continue
                    m, where = sources[0]
                    if m['worldId'] in sighted and any(
                            math.dist(p, (m['position0'], m['position1'], m['position2'])) <= (m.get('radius') or 0)
                            for c in qgiv for p in live_in_world[m['worldId']].get(c, [])):
                        # Sighted spawns have no area id: a giver players saw inside the place's area stands in the zone
                        # (A Preemptive Strike 6154: Corporal Harlock 27369 at the Ravenous Ravine camp).
                        continue
                    if m['worldId'] not in spawn_worlds:
                        # (an Arcterra or Star-Comm Basin place: no spawns are made in that world)
                        mark_unplaced(cid, 'giver', qid, 'the place inside zone %d the accept prerequisite names is in world %d, '
                                      'which the server does not spawn' % (zone, m['worldId']))
                        continue
                    place_on(m['worldId'], cid, [m], 0, 1, qid, 'giver',
                             'quest %d giver inside WorldZone %d (accept prerequisite %d): %s' % (qid, zone, q['prerequisiteId'], where), 0)
        return len(out) - before

    place_zone_givers()

    # A receiver is in view at its quest's hand-in (report 35: the map's "1" is the quest's
    # receiver location). A quest's receiver may have been captured at another step of its
    # story, hundreds of metres from where this quest is handed in, or on another continent.
    # When none of a quest's receivers (captured live or designed) stands within VIEW_RANGE
    # (the 200 m the server sends units within) of any of its receiver locations, in that
    # location's world, the receiver the location is for (`receiver_for`) gets a second spawn
    # at the first one. A quest handed in over the communicator (Quest2 flags 0x0008) needs
    # no one there.
    VIEW_RANGE = 200.0
    escort_routes = json.load(open(DATA + 'escort_routes.json'))['escort_routes']
    escort_quests = {r['quest_id'] for r in escort_routes}

    # How close a receiver shown only for its quest's hand-in stands to the receiver location
    # (report 45, 94, 104, 111: "Waking Elderoot" 6302 is handed in at the espernetic interface, and
    # Elderoot himself stands 33 m off; the Mini Holo that appears at the location had no spawn).
    GATED_RANGE = 10.0

    # How close the nearest receiver of a quest must stand to the receiver location for the hand-in to
    # be where the marker says (report 158: Blood for Blood 3170 is handed in to Kezzia at the map's "1",
    # and she stands 110 m off, in the village: "Kezzia gone"). Further than this, the receiver the
    # location is for gets a second spawn at the marker (designed; the client's own pointer to the
    # hand-in), as for a receiver out of view.
    MARKER_RANGE = 50.0

    def receiver_in_view(rec, loc, within=VIEW_RANGE):
        world = loc['worldId']
        if world in sighted:
            # A sighted receiver stands where players saw it: inside the marker's own area is at the hand-in
            # (Ravenous Ravine's 21155, radius 160 m, whose centre is 92 m under the camp where Specialist
            # Millburn 27367 was seen).
            within = max(within, loc.get('radius') or 0)
        at = (loc['position0'], loc['position1'], loc['position2'])
        spots = [tuple(p) for cid in rec for p in live_in_world[world].get(cid, [])]
        spots += [tuple(e['position']) for e in out if e['world_id'] == world and e['creature_id'] in rec]
        return any(math.dist(p, at) <= within for p in spots)

    def in_scope_with_designed(qid, q):
        # The sweep's scope, counting the givers' and receivers' designed spawns too (a quest
        # with no zone of its own whose receiver this tool placed: Rookery Rumble 3664).
        return quest_in_sweep_scope(qid, q) or any(
            e['creature_id'] in givers.get(qid, []) + receivers.get(qid, []) and sweep_zone_family(e['area_id']) is not None
            for e in out)

    def escort_walks_to_hand_in(qid, loc):
        """Does quest `qid`'s escorted unit walk to the hand-in itself? Yes unless every walked route of the quest
        (an escort or a watch, which has a destination) ends further than MARKER_RANGE from the receiver location
        `loc`, or in another world. Deciphering the Unknown 6878: Calidor's walk ends at the Recombination
        Complex's door on the surface (spline 9681), and the quest is handed in inside the complex (WorldLocation2
        25375, zone 1696, 103 m below and 154 m from the walk's end, reached by the pad): reports 1014 and 1235
        found nobody at the marker."""
        walks = [r for r in escort_routes if r['quest_id'] == qid and r.get('destination')]
        if not walks:
            return True
        at = (loc['position0'], loc['position1'], loc['position2'])
        return any(r.get('world_id') == loc['worldId'] and math.dist(r['destination'], at) <= MARKER_RANGE
                   for r in walks)

    def place_far_receivers():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q)
                    or (q.get('flags', 0) & 0x80000) or (q.get('flags', 0) & 0x0008)
                    or not in_scope_with_designed(qid, q)):
                continue
            qrec = [c for c in receivers.get(qid, []) if c in creatures and c not in NOT_OPEN_WORLD]
            locs = receiver_locations(q)
            if not qrec or not locs:
                continue
            if qid in WAY_IN_RECEIVERS:
                w, direction = way_in_receiver(qid)
                if not receiver_in_view(qrec, w, MARKER_RANGE):
                    place_on(w['worldId'], receiver_for(qid, qrec), [w], 0, 1, qid, 'receiver',
                             'quest %d receiver location (WorldLocation2 %d) is the way in: completion QuestDirection %d, '
                             'first entry, WorldLocation2 %d' % (qid, locs[0]['ID'], direction, w['ID']), 0)
                continue
            # An escort's receiver is the escorted unit, which walks to the hand-in itself: a second,
            # standing copy at the marker would show two of him (Deciphering the Unknown 6878's Calidor,
            # 112 m from the route, escort_test), so an escort quest keeps the 200 m view test. Only when the walk
            # ends at the hand-in, though (`escort_walks_to_hand_in`): 6878's ends at the complex's door, and the
            # hand-in is inside, where nobody stood (reports 1014, 1235).
            primary_loc = wl.get(q.get('WorldLocation2IdReceiver', 0))
            walks_there = primary_loc is None or escort_walks_to_hand_in(qid, primary_loc)
            reach = VIEW_RANGE if qid in escort_quests and walks_there else MARKER_RANGE
            # The hand-in the map marks is the quest's own receiver location (WorldLocation2IdReceiver);
            # an alternate receiver standing at an alternate location does not stand in for it (reports
            # on Positive Probability 5843: Preceptor Alpha 13746 waits at the alternate location 9796 in
            # the hub, 490 m away, and nobody at Mozyk Henge, 42622, where Golthox falls; 26070, the
            # Preceptor Alpha of this hand-in, had no spawn). The alternates count only when the quest's
            # own location is in no spawned world.
            primary = wl.get(q.get('WorldLocation2IdReceiver', 0))
            if primary is None and len(locs) > 1:
                # No receiver location of its own: each alternate is a hand-in (the client marks the one whose
                # prerequisiteIdAltReceiver0N holds), and a receiver at another alternate does not stand in for it
                # (Getting a Head 5863: Analyst Spector 47076 stands at 45847, where the marker points before 5868
                # is done, and nobody stood at 19617 or 19372, where it points after; reports 139, 305).
                shown = [c for c in qrec if not creatures[c].get('prerequisiteIdVisibility') or gate_names_quest(c, qid)]
                for w in locs:
                    if shown and not receiver_in_view(qrec, w, reach):
                        place_on(w['worldId'], receiver_for(qid, shown), [w], 0, 1, qid, 'receiver',
                                 'quest %d alternate receiver location (WorldLocation2 %d): no receiver of the quest within %d m of it'
                                 % (qid, w['ID'], reach), 0)
                continue
            at_alternate = any(receiver_in_view(qrec, w, reach) for w in locs)
            if primary in locs:
                locs = [primary]
            if any(receiver_in_view(qrec, w, reach) for w in locs):
                # Near the marker is not at the hand-in: a receiver the client shows only for this hand-in
                # (its visibility prerequisite names the quest) stands at the receiver location,
                # and the quest's other receiver standing some way off does not stand in for it.
                gated = [c for c in qrec if gate_names_quest(c, qid)]
                w = locs[0]
                if not gated or any(receiver_in_view(gated, w, GATED_RANGE) for w in locs):
                    continue
                place_on(w['worldId'], min(gated), [w], 0, 1, qid, 'receiver',
                         'quest %d receiver location (WorldLocation2 %d): the copy shown for this hand-in '
                         '(visibility prerequisite %d names the quest) has none within %d m of it'
                         % (qid, w['ID'], creatures[min(gated)].get('prerequisiteIdVisibility', 0), GATED_RANGE), 0)
                continue
            w = locs[0]
            # A quest whose receiver stands only at an alternate location gets, at its own location, a
            # receiver the client shows there: one with no visibility prerequisite, or one whose prerequisite
            # names the quest (Setting Up Camp 3671's Camp Icefury Deadeye Brightland 12959 shows only once
            # 3673 is done, and would stand there unseen), and none when there is no such receiver.
            shown = qrec
            if at_alternate:
                shown = [c for c in qrec if not creatures[c].get('prerequisiteIdVisibility') or gate_names_quest(c, qid)]
                if not shown:
                    continue
            place_on(w['worldId'], receiver_for(qid, shown), [w], 0, 1, qid, 'receiver',
                     'quest %d receiver location (WorldLocation2 %d): no receiver of the quest within %d m of it'
                     % (qid, w['ID'], MARKER_RANGE), 0)
        return len(out) - before

    place_far_receivers()

    # CAMP_RECEIVERS: one named receiver each, on the quest's own receiver location.
    for qid, (cid, why) in sorted(CAMP_RECEIVERS.items()):
        w = wl[quests[qid]['WorldLocation2IdReceiver']]
        if cid in receivers[qid] and not receiver_in_view([cid], w, MARKER_RANGE):
            place_on(w['worldId'], cid, [w], 0, 1, qid, 'receiver',
                     'quest %d receiver location (WorldLocation2 %d): %s' % (qid, w['ID'], why), 0)

    # A quest with a receiver location of its own and an alternate one under a prerequisite: the client marks the
    # alternate while its prerequisiteIdAltReceiver0N holds, so the receiver has moved there for that part of the
    # story, and a receiver at the quest's own location does not stand in for it. When no receiver of the quest
    # stands within MARKER_RANGE of such an alternate, the receiver the client shows there (no visibility
    # prerequisite, or one naming the quest) gets a spawn on it. Soulrot Survivor (7907, report 2512): Adventurer
    # Kiyai 37927 is captured at the camp (31409, the quest's own location); once 7904 is completed and while 7909 is
    # neither achieved nor completed (prerequisite 15671) the hand-in is 30729 on the Ulgar Skybridge in Kel Ulgar,
    # where the completion text sends the player ("Return to Kiyai on the Ulgar Skybridge", WorldLocation2 29914),
    # and nobody stood there. An alternate with no prerequisite is left to the rules above: those are mostly the
    # places of an NPC's quest-state copies (Into Augment Facility X426 5823), which have their own gates.
    def place_gated_alternate_receivers():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q)
                    or (q.get('flags', 0) & 0x80000) or (q.get('flags', 0) & 0x0008)
                    or not in_scope_with_designed(qid, q)):
                continue
            primary = wl.get(q.get('WorldLocation2IdReceiver', 0))
            if primary is None or primary['worldId'] not in spawn_worlds:
                continue
            qrec = [c for c in receivers.get(qid, []) if c in creatures and c not in TRAINING_ROOM]
            shown = [c for c in qrec if not creatures[c].get('prerequisiteIdVisibility') or gate_names_quest(c, qid)]
            if not shown:
                continue
            for i in range(3):
                w = wl.get(q.get('worldLocation2IdAltReceiver0%d' % i, 0))
                prereq = q.get('prerequisiteIdAltReceiver0%d' % i, 0)
                if not w or not prereq or w['worldId'] not in spawn_worlds or receiver_in_view(qrec, w, MARKER_RANGE):
                    continue
                place_on(w['worldId'], receiver_for(qid, shown), [w], 0, 1, qid, 'receiver',
                         'quest %d alternate receiver location (WorldLocation2 %d), marked while prerequisite %d '
                         'holds: no receiver of the quest within %d m of it' % (qid, w['ID'], prereq, MARKER_RANGE), 0)
        return len(out) - before

    place_gated_alternate_receivers()

    # TEXT_TARGETS: one unit each, on its objective's marker.
    for qid, cid, oid, why in sorted(TEXT_TARGETS):
        w = wl[objectives[oid]['worldLocationsIdIndicator00']]
        if cid not in spawned_ids[w['worldId']]:
            place_on(w['worldId'], cid, [w], 0, 1, qid, 'cast',
                     'objective %d marker (WorldLocation2 %d): %s' % (oid, w['ID'], why), 0)

    # A quest handed in where its last step is done, deep inside a place whose way in is the receiver location. The
    # quest's completion direction (Quest2 questDirectionIdCompletion, the client's arrow to the hand-in) is the
    # direction of one of its own objectives, and the receiver location is one of that direction's entries: the
    # place a player outside is sent to first. The direction's first entry is where the step is done, and where the
    # receiver is found. Search and Rescue (8129, report 1719): "Look for Micah in the core of the Ethereal Hollow"
    # (objective 14747) and the hand-in share QuestDirection 675, whose first entry (zone 2695, the core) is
    # WorldLocation2 39790, where the Shivering Box Micah hides in stands, and whose last (any other zone) is the
    # receiver location 39350, the cave's mouth, 376 m away; "you've reached the end of the Ethereal Hollow and found
    # Micah". When no receiver of the quest stands within MARKER_RANGE of that first entry, the receiver the client
    # shows there (no visibility prerequisite, or one naming the quest) gets a spawn on it. The one at the receiver
    # location stays: the map marks the hand-in there.
    def place_completion_receivers():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q)
                    or (q.get('flags', 0) & 0x80000) or (q.get('flags', 0) & 0x0008)
                    or not in_scope_with_designed(qid, q)):
                continue
            d = directions.get(q.get('questDirectionIdCompletion', 0))
            primary = wl.get(q.get('WorldLocation2IdReceiver', 0))
            if not d or not primary or primary['worldId'] not in spawn_worlds:
                continue
            if not any(o.get('questDirectionId') == d['ID'] for o in quest_objectives(q)):
                continue
            entries = [direction_entries.get(d.get('questDirectionEntryId%02d' % i, 0)) for i in range(16)]
            entries = [e for e in entries if e]
            if not entries or primary['ID'] not in [e['worldLocation2Id'] for e in entries]:
                continue
            w = wl.get(entries[0]['worldLocation2Id'])
            if not w or w['ID'] == primary['ID'] or w['worldId'] != primary['worldId']:
                continue
            qrec = [c for c in receivers.get(qid, []) if c in creatures and c not in TRAINING_ROOM]
            shown = [c for c in qrec if not creatures[c].get('prerequisiteIdVisibility') or gate_names_quest(c, qid)]
            if not shown or receiver_in_view(qrec, w, MARKER_RANGE):
                continue
            place_on(w['worldId'], receiver_for(qid, shown), [w], 0, 1, qid, 'receiver',
                     'quest %d hand-in where its last step is done: completion QuestDirection %d (an objective\'s too) '
                     'entry %d, WorldLocation2 %d; the receiver location %d is the way in'
                     % (qid, d['ID'], entries[0]['ID'], w['ID'], primary['ID']), 0)
        return len(out) - before

    place_completion_receivers()

    # The units of a kill step whose map markers are points, one for each kill it counts: the client names the places of
    # its units, and a point with no unit of the step's TargetGroup within MARKER_RANGE gets the group's member the
    # capture never saw. Spawned Out (4987, GitHub #1170): "Destroy 3 Site 14 Augmentors" (objective 7111, TargetGroup
    # 2135: 20996 and 21534) marks three points of 1 m in Exo-Site 14, two of them on Augmentor Spawners. The capture has
    # the patrolling 21534 alone, 65 m and more from each, and not 20996 ("Despawns OOC", hostile to players), so the
    # player found nothing at the marked sites. The marker rules skip an objective once any of its units stands in the
    # world. A wider marker is an area to hunt in, not a unit's place, and is left alone: of the other kill steps up to
    # level 50 with several markers, 193 in all, none has this shape.
    POINT_RADIUS = 1.0

    def place_kill_points():
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q) or (q.get('flags', 0) & 0x80000)
                    or not in_scope_with_designed(qid, q)):
                continue
            for o in quest_objectives(q):
                mk = objective_markers(o)
                if (o['type'] not in KILL_GROUP or len(mk) < 2 or len(mk) != o.get('count', 1)
                        or any(m['radius'] > POINT_RADIUS for m in mk)):
                    continue
                ids = [i for i in dict.fromkeys(targets(o)[1]) if i in creatures and i not in TRAINING_ROOM]
                unseen = [i for i in ids if i not in any_spawned and i not in designed_ids
                          and i not in bosses and i not in instance_spawned]
                if not unseen:
                    continue
                for m in [m for m in mk if not receiver_in_view(ids, m, MARKER_RANGE)]:
                    place_on(m['worldId'], unseen[0], [m], 0, 1, qid, 'kill',
                             'objective %d marker WorldLocation2 %d: a point for each of its %d kills, no unit of the '
                             'objective within %d m of it' % (o['ID'], m['ID'], o['count'], MARKER_RANGE), RESPAWN_MS)

    place_kill_points()

    # The copy of a unit a step is done on, which the capture never saw, stands at the step's map marker when the
    # copies it did see stand far from it. Against All Odds (6605): "Confront Toric Antevian" (objective 10314, marker
    # WorldLocation2 23470 in the Larallen Highlands) names Toric 30238, whom the capture has only at his command post
    # in Lightreach Mission, 500 m away; the objective's TargetGroup 3547 holds "Toric Antevian 2" (30949), the
    # Highlands copy, who gives the next quest 6606 and stood nowhere. Players found nobody at the marker (reports
    # 1005, 1006). The marker rules skip an objective once any of its units stands in the world; this one places a
    # TargetGroup member with no spawn anywhere that is another copy of a unit the capture saw (the same name) at the
    # first marker, when no unit of a talk or activation step on one unit (captured live or designed) stands within
    # MARKER_RANGE of a marker's area.
    def place_unseen_group_members():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q) or (q.get('flags', 0) & 0x80000)
                    or not in_scope_with_designed(qid, q)):
                continue
            for o in quest_objectives(q):
                role, ids = targets(o)
                mk = objective_markers(o)
                tg = o.get('targetGroupIdRewardPane', 0)
                # A step on one unit (TalkTo 3, ActivateEntity 5, count 1): a checklist or a pile of loot carriers has
                # other rules (the top-up to count), and the copies of a named character are what this is about.
                if o['type'] not in (3, 5) or max(o.get('count', 1), 1) != 1 or not mk or not tg:
                    continue
                ids = [i for i in dict.fromkeys(ids) if i in creatures and i not in NOT_OPEN_WORLD]
                unseen = [i for i in dict.fromkeys(members(tg)) if i in ids and i not in any_spawned and i not in designed_ids]
                seen_names = {name(i) for i in ids if i in any_spawned or i in designed_ids}
                # Only another copy of a unit the capture saw (the same name): the step's one character, standing elsewhere.
                unseen = [i for i in unseen if name(i) and name(i) in seen_names]
                if not unseen:
                    continue
                if any(receiver_in_view(ids, m, MARKER_RANGE + m['radius']) for m in mk):
                    continue
                m = mk[0]
                for cid in unseen:
                    place_on(m['worldId'], cid, [m], 0, 1, qid, role,
                             'objective %d marker WorldLocation2 %d: TargetGroup %d member with no spawn, no unit of the '
                             'objective within %d m of the marker' % (o['ID'], m['ID'], tg, MARKER_RANGE),
                             RESPAWN_MS if role == 'activate' and entity_type(creatures[cid]) else 0)
        return len(out) - before

    place_unseen_group_members()

    # A CompleteQuest step (QuestObjectiveType 24, `data` the sub-quest) with a point marker (radius up to REACH) is
    # marked where the sub-quest's giver stands: the capture has the giver within 1 m of 17 of the 18 such markers in
    # the spawned worlds (Trials of the Radiant Legion 6400, All In Good Faith 6587, Last-Second Support 4759, ...).
    # The 18th is Lightreach Mission (6603): "Help Artemis Zin" (objective 10268, sub-quest 6609) is marked at
    # WorldLocation2 23723, and the capture has Artemis Zin (30240, 6609's only giver) only at the hand-in of A Daring
    # Escape (5866), 127 m away; players found nobody at the marker (reports 221, 263). When no giver of the sub-quest
    # (captured live or designed) stands within MARKER_RANGE of such a marker in a spawned world, the giver the client
    # shows there (no visibility prerequisite, or one naming the sub-quest) gets a second spawn on it. The captured
    # one stays where it was seen. A wide marker is an area to search, not a place to stand ("Find Farlo Gre among the
    # oozes", Indigestion 7966: 160 m), and is left alone.
    COMPLETE_QUEST = 24

    def place_sub_quest_givers():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q) or (q.get('flags', 0) & 0x80000)
                    or not in_scope_with_designed(qid, q)):
                continue
            for o in quest_objectives(q):
                sub = o.get('data', 0)
                if o['type'] != COMPLETE_QUEST or sub not in quests:
                    continue
                qgiv = [c for c in givers.get(sub, []) if c in creatures and c not in TRAINING_ROOM]
                shown = [c for c in qgiv if not creatures[c].get('prerequisiteIdVisibility') or gate_names_quest(c, sub)]
                if not shown:
                    continue
                for m in objective_markers(o):
                    if m['radius'] > REACH or receiver_in_view(qgiv, m, MARKER_RANGE):
                        continue
                    place_on(m['worldId'], receiver_for(sub, shown), [m], 0, 1, sub, 'giver',
                             'quest %d giver at the marker of objective %d of quest %d (CompleteQuest, WorldLocation2 %d): '
                             'no giver of the quest within %d m of it' % (sub, o['ID'], qid, m['ID'], MARKER_RANGE), 0)
        return len(out) - before

    place_sub_quest_givers()

    # The units a SpellSuccess objective's spell is cast at (QuestObjectiveType 11, 13, 35, 36), for an objective whose
    # text names a creature with a pronoun: "Take $p(creature=28005) photograph near Giant's Wall" (Everpool Escapade
    # 6372, objective 9771, Spell4 33300). The player casts the spell at a unit, so one has to stand within reach of
    # the marker; with none there the photograph has no target (report 1053). The client only lets a spell be cast at
    # the units of its Spell4Base `targetGroupIdCastGroup` and refuses any other as "Invalid Target" (Spell4CastResult
    # 89), and the creature the text names need not be one of them: the camera's group, TargetGroup 3163, holds 28381,
    # 58714 and 48853, the quest's own Artemis Zin units, and not 28005, the quest's giver. When the group does not hold
    # the named creature, its units are placed instead; a group of several units serves different objectives, and the
    # unit whose description names the objective's place in the quest ("OBJ 0", "OBJ 1, OBJ 2") is the one for it (with
    # no such unit, the group's first member). A creature that a spawn of its own (captured or designed) holds within
    # MARKER_RANGE of a marker is left as it is; the spell is not read for its range. Only the pronoun form is taken: a
    # `$(creature=N)` or `$m(creature=N)` names a thing the player uses ("Use the $(creature=46520) to attack"), and the
    # rule would stand that tool on the marker. The cast group of a spell whose text names no creature is not read: the
    # units it would add elsewhere (another 15, in 9 quests) are not shown to be missing.
    SPELL_SUCCESS_TYPES = (11, 13, 35, 36)
    spell_base = {sp['id']: sp['base_spell_id'] for sp in load('spells.json')}
    spell_cast_group = cast_groups(args.client_db)
    OBJECTIVE_KEYS = ('objective0', 'objective01', 'objective02', 'objective03', 'objective04', 'objective05')

    def objective_units(q, o):
        """The creatures a SpellSuccess objective's cast is aimed at, and what says so (see above)."""
        text = texts.get(str(o.get('localizedTextIdFull') or 0)) or ''
        named = [c for c in (int(x) for x in dict.fromkeys(re.findall(r'\$p\(creature=(\d+)\)', text)))
                 if c in creatures and c not in TRAINING_ROOM]
        group = spell_cast_group.get(spell_base.get(o['data'], 0), 0)
        ms = [c for c in dict.fromkeys(members(group)) if c in creatures and c not in TRAINING_ROOM] if named and group else []
        if not ms or set(named) & set(ms):
            return named, 'the creature the text names ($p)'
        index = next((i for i, k in enumerate(OBJECTIVE_KEYS) if q.get(k) == o['ID']), None)
        own = [c for c in ms if index in {int(n) for n in re.findall(r'OBJ\s*(\d+)', creatures[c].get('description') or '')}]
        return own or ms[:1], 'a unit of the spell\'s cast group (TargetGroup %d), which does not hold the creature the text names ($p)' % group

    def place_cast_targets():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q) or (q.get('flags', 0) & 0x80000)
                    or not in_scope_with_designed(qid, q)):
                continue
            for o in quest_objectives(q):
                if o['type'] not in SPELL_SUCCESS_TYPES or o.get('data', 0) <= 0:
                    continue
                units, why = objective_units(q, o)
                for cid in units:
                    for m in markers(o):
                        w = m['worldId']
                        if w not in WORLDS:
                            continue
                        p = (m['position0'], m['position1'], m['position2'])
                        if any(math.dist(tuple(s), p) <= MARKER_RANGE for s in in_world.get(w, {}).get(cid, [])):
                            continue
                        place_on(w, cid, [m], 0, 1, qid, 'cast',
                                 'objective %d marker WorldLocation2 %d: SpellSuccess %d is cast at %s, '
                                 'and no spawn of it lies within %d m of the marker'
                                 % (o['ID'], m['ID'], o['data'], why, MARKER_RANGE), 0)
        return len(out) - before

    place_cast_targets()

    # A SpellSuccess objective that counts several units, whose spell removes the unit it resets (DespawnUnit), with fewer
    # of them captured than it counts: objective -> (unit, world, spline, {node ordinal: place}), one more unit standing at each of
    # those nodes of a captured unit's own patrol path, a floor the capture walked. Restore Default Settings (6647,
    # GitHub #2762): four casts of 35436 on Hijacked Eldan Probes 31474, and two probes captured in the Diluvian Depths.
    CAST_PATH_SPOTS = {11555: (31474, 22, 9638, {7: (-809.95, -640.76, -3590.892), 10: (-793.351, -640.811, -3510.033)})}

    def place_cast_path_units():
        before = len(out)
        for oid, (cid, world, spline, nodes) in sorted(CAST_PATH_SPOTS.items()):
            qid = next(q for q in sorted(quests) if any(o['ID'] == oid for o in quest_objectives(quests[q])))
            area = next(a for w, a in sorted(spawn_areas[cid]) if w == world)
            for n, place_at in nodes.items():
                place_on(world, cid, [point_marker(place_at, 0.0, area)], 0, 1, qid, 'cast',
                         'objective %d counts %d units and fewer are captured: one more at node %d of spline %d, the patrol '
                         'path of a captured one: guess' % (oid, objectives[oid]['count'], n, spline),
                         RESPAWN_MS, repeat=True)
        return len(out) - before

    place_cast_path_units()

    # The unit a quest's teleporter step uses, missing from the capture, whatever the quest's level or zone (the
    # coverage test of objective_teleports.json fails while a teleporter step moves nobody): its own activate spell
    # moves the player, and it stands on one of its objective's QuestDirection locations, named here because the
    # direction's first entry is the way to the unit, not the unit (designed; creature -> (quest, objective,
    # WorldLocation2)). "Solid Gold Gangster" (8173, level 35, Murkmire: nothing captured): 'Enter the Transport
    # Ship' (42433, Spell4 42796 to WorldLocation2 34085 at the Lugwrench Loading Bay) is the way off Lady Lugwrench,
    # and the step's entry for the Main Corridor (zone 2315) points at 34087, 7.2 m from where the transport ship's
    # inbound teleport (Spell4 42795) lands, WorldLocation2 34086.
    TELEPORTER_UNITS = {42433: (8173, 15323, 34087)}
    TELEPORT_EFFECT = 0x41     # Spell4Effects Teleport: dataBits00 is the WorldLocation2
    spell_effects = collections.defaultdict(list)
    for x in load('Spell4Effects.json'):
        spell_effects[x.get('spellId')].append(x)

    def activate_spells(cid):
        return [s for s in (creatures[cid].get('spell4IdActivate0%d' % i, 0) for i in range(4)) if s] if cid in creatures else []

    def place_teleporter_units():
        for cid, (qid, oid, loc_id) in sorted(TELEPORTER_UNITS.items()):
            o, w = objectives.get(oid), wl.get(loc_id)
            d = directions.get((o or {}).get('questDirectionId', 0)) or {}
            entry = next((e for e in (direction_entries.get(d.get('questDirectionEntryId%02d' % i, 0)) for i in range(16))
                          if e and e['worldLocation2Id'] == loc_id), None)
            moves = [(s, x['dataBits00']) for s in activate_spells(cid) for x in spell_effects.get(s, [])
                     if x.get('effectType') == TELEPORT_EFFECT]
            if not (o and w and entry and cid in creatures and moves) or cid in any_spawned:
                continue
            spot = point_marker((w['position0'], w['position1'], w['position2']), 0.0, w['worldZoneId'])
            spot['worldId'] = w['worldId']
            place_on(w['worldId'], cid, [spot], 0, 1, qid, 'activate',
                     'objective %d (teleporter step) has no marker: QuestDirection %d entry %d for zone %d, '
                     'WorldLocation2 %d; the unit\'s own Spell4 %d teleports to WorldLocation2 %d'
                     % (oid, d['ID'], entry['ID'], entry['worldZoneId'], loc_id, moves[0][0], moves[0][1]), 0)

    place_teleporter_units()

    # Soldier holdouts whose beacon (the unit the player presses F on to start the
    # event) the captures lack: the beacon stands at the mission's location
    # (PathMission target data: WorldLocation2 of the holdout), quest_id 0. In any world
    # the server spawns (Grimvault's Terrible Tremors 3224 and Disturbed Wildlife 2512 are in
    # 1061), but not for a holdout with nothing to fight (no wave names a creature).
    holdouts = json.load(open(DATA + 'path_mission_targets.json')).get('holdouts', {})
    for mid in sorted(holdouts, key=int):
        h = holdouts[mid]
        world = h['location']['world']
        beacons = [b for b in h.get('beacons', []) if b in creatures]
        if world not in spawn_worlds or not beacons or any(b in spawned_ids[world] for b in beacons):
            continue
        if not h.get('boss') and not any(n for wave in h.get('waves', []) for _cid, n in wave.get('spawns', [])):
            continue
        w = wl.get(h['location'].get('id', 0)) or {}
        center = tuple(h['location']['position'])
        place_on(world, beacons[0], [point_marker(center, 0.0, w.get('worldZoneId', 0))], 0, 1, 0, 'beacon',
                 'holdout path mission %s beacon at the mission location (WorldLocation2 %s)' % (mid, h['location'].get('id')), 0)

    # Quest holdouts (designed_quest_holdouts.json, BezgelorData.QuestHoldouts) started by using or talking to a unit
    # the captures lack: the unit stands at the holdout's place, the record's own `place` or else the step's first map
    # marker (QuestObjective worldLocationsIdIndicator00), as the server reads them. Brawn and Brains (9183) and its
    # Exile twin (9177) are started at the Portable Generators (56099-56102), which no capture saw: each is a quest
    # object (prerequisiteIdVisibility: its quest accepted and not achieved) and Jabbithole's users saw one at each of
    # the four markers. A starter that designed_scenery.json stands for the same quest in the same world (any role: one
    # placed there by hand can be a unit a player talks to) is not placed again.
    with open(DATA + 'designed_scenery.json') as f:
        scenery_starters = {(s['world_id'], s['creature_id'], s.get('quest_id')) for s in json.load(f)['spawns']}
    for h in json.load(open(DATA + 'designed_quest_holdouts.json'))['holdouts']:
        start, o = h.get('start') or {}, objectives.get(h['objective_id']) or {}
        cid, mark = start.get('creature_id'), wl.get(o.get('worldLocationsIdIndicator00', 0))
        if start.get('on') not in ('use', 'talk') or cid not in creatures or not mark:
            continue
        world = mark['worldId']
        if (world not in spawn_worlds or cid in spawned_ids[world] or cid in any_spawned
                or (world, cid, h['quest_id']) in scenery_starters):
            continue
        center = tuple(h.get('place') or (mark['position0'], mark['position1'], mark['position2']))
        where = 'its place' if h.get('place') else 'its marker WorldLocation2 %d' % mark['ID']
        place_on(world, cid, [point_marker(center, 0.0, mark.get('worldZoneId', 0))], 0, 1, h['quest_id'],
                 'activate' if start['on'] == 'use' else 'talk',
                 'quest %d objective %d holdout starter (%s) at %s' % (h['quest_id'], h['objective_id'], start['on'], where), 0)

    # Path mission targets the captures lack (audit `path_no_spawn`): Assassinate, Demolition,
    # Rescue and SWAT (their target row names the creatures) and Explorer ActivateChecklist
    # (PathExplorerActivate). The mission's own location rows (PathMission worldLocation2Id00-03)
    # are where the client draws the mission; several targets spread over them. Only the missions
    # of the sweep's zones (its episodes' WorldZone), as the audit covers.
    path_mission_rows = {m['ID']: m for m in load('path_missions.json')}
    path_episodes = {e['ID']: e for e in load('path_episodes.json')}
    path_targets = {
        4: {t['ID']: t for t in load('PathSoldierAssassinate.json')},
        7: {t['ID']: t for t in load('PathSoldierSWAT.json')},
        5: {t['ID']: t for t in load('PathSoldierActivate.json')},
        6: {t['ID']: t for t in load('PathSoldierActivate.json')},
        17: {t['ID']: t for t in load('PathExplorerActivate.json')},
    }
    for mid in sorted(path_mission_rows):
        m = path_mission_rows[mid]
        table = path_targets.get(m['pathMissionTypeEnum'])
        if not table:
            continue
        row = table.get(m['objectId'])
        if not row:
            continue
        episode = path_episodes.get(m.get('pathEpisodeId'))
        if not episode or sweep_zone_family(episode.get('worldZoneId') or 0) is None:
            continue
        locs = [wl.get(m.get('worldLocation2Id0%d' % i, 0)) for i in range(4)]
        locs = [w for w in locs if w and w['worldId'] in spawn_worlds]
        ids = list(dict.fromkeys([row.get('creature2Id', 0)] + members(row.get('targetGroupId', 0))))
        ids = [i for i in ids if i in creatures and i not in NOT_OPEN_WORLD]
        if not ids or any(i in any_spawned or i in designed_ids for i in ids):
            continue
        ids = [i for i in ids if i not in designed_ids]
        if not ids:
            continue
        if not locs:
            for cid in ids:
                mark_unplaced(cid, 'path', mid, 'path mission %d has no location in a world the server spawns' % mid)
            continue
        count = max(row.get('count', 1), 1)
        # A checklist mission (Scientist ScanChecklist 14, Explorer ActivateChecklist 17) counts one bit per unit, as a
        # checklist objective does (`spawn_target`).
        checklist = m['pathMissionTypeEnum'] in PATH_CHECKLIST_TYPES and count <= MAX_CHECKLIST_UNITS
        n = max(count if checklist else min(count, MAX_SPAWNS_PER_OBJECTIVE), len(ids))
        # A mission with fewer locations than units stands several units on one location, so a unit after the first
        # on its location is a repeat: the 40 m same-creature spacing (NEARBY) refused it, and the mission stood short
        # of its count (Blow up the Bugs 1093: 3 Listening Devices on 3 locations for a count of 5, report 392). The
        # 1 m rule still keeps them apart.
        for j in range(n):
            cid = ids[j % len(ids)]
            place_on(locs[j % len(locs)]['worldId'], cid, locs, j, n, 0, 'kill' if m['pathMissionTypeEnum'] in (4, 7) else 'activate',
                     lambda w, mid=mid, row=row, n=n: 'path mission %d location WorldLocation2 %d (%s of %d)' % (mid, w['ID'], row.get('count'), n),
                     RESPAWN_MS if m['pathMissionTypeEnum'] in (4, 7) else 0, repeat=j >= len(locs))

    # Scientist ScanChecklist missions (14) whose map area the capture never saw. Such a mission counts one bit per
    # scanned unit (each unit once), so it needs PathScientistCreatureInfo.checklistCount of its scan targets standing.
    # Where no captured creature (NonPlayer) stands within its area (a PathMission location with a radius, not a pin),
    # the capture's density says nothing, and, as for a kill objective in an unseen area, the mission's targets are
    # topped up on its area until `count` of them stand in it: the targets the capture saw in the area first, else
    # the ones Jabbithole recorded for the mission (scan_targets_reference.json). Eldan Enigma (1365, #1018): two
    # Eldan Signal Relays on the edge of Security Hub Sigma (WorldLocation2 19383), six counted.
    scan_missions = json.load(open(DATA + 'path_mission_targets.json')).get('scans', {})
    scan_reference = json.load(open(DATA + 'scan_targets_reference.json')).get('missions', {})
    creature_info = {r['ID']: r for r in load('PathScientistCreatureInfo.json')}
    for mid in sorted(path_mission_rows):
        m = path_mission_rows[mid]
        if m['pathMissionTypeEnum'] != 14:
            continue
        episode = path_episodes.get(m.get('pathEpisodeId'))
        if not episode or sweep_zone_family(episode.get('worldZoneId') or 0) is None:
            continue
        count = (creature_info.get(m['objectId']) or {}).get('checklistCount', 0)
        if count < 1 or count > MAX_CHECKLIST_UNITS:
            continue
        areas = [wl.get(m.get('worldLocation2Id0%d' % i, 0)) for i in range(4)]
        areas = [w for w in areas if w and w['worldId'] in spawn_worlds and w['radius'] > 1.5]
        if not areas:
            continue
        world = areas[0]['worldId']
        areas = [w for w in areas if w['worldId'] == world]

        def in_area(p, slack, areas=areas):
            return any(math.dist(tuple(p), (w['position0'], w['position1'], w['position2'])) <= w['radius'] + slack
                       for w in areas)

        if any(in_area(p, NEARBY) for p in captured_creatures[world]):
            continue
        reference = scan_reference.get(str(mid), {}).get('creatures', [])
        scan_ids = list(dict.fromkeys(scan_missions.get(str(mid), {}).get('creatures', []) + reference))
        scan_ids = [i for i in scan_ids if i in creatures and i not in TRAINING_ROOM]
        standing = {i: sum(1 for p in live_in_world[world].get(i, []) + placed[(world, i)] if in_area(p, 0.0))
                    for i in scan_ids}
        needed = count - sum(standing.values())
        ids = [i for i in scan_ids if standing[i]] or [i for i in reference if i in scan_ids]
        if needed <= 0 or not ids:
            continue
        base = sum(standing.values())
        added = attempts = 0
        while added < needed and attempts < needed * 4 + PLACE_ATTEMPTS:
            if place_on(world, ids[attempts % len(ids)], areas, base + attempts, count, 0, 'activate',
                        lambda w, mid=mid, count=count: 'top-up to count %d for scan checklist path mission %d, whose '
                        'area the capture never saw (WorldLocation2 %d)' % (count, mid, w['ID']), 0, repeat=True):
                added += 1
            attempts += 1

    # Soldier missions (Assassinate 4, Demolition 5, Rescue 6, SWAT 7) whose beacon (Creature2.pathMissionIdSoldier,
    # the unit the player presses F on to take the mission) the captures lack: the beacon stands at the mission's
    # first location (PathMission worldLocation2Id00), as the captured ones do (134 captured beacons: within 0.3 m
    # of it for half, 1.0 m for nine in ten). Without a beacon the mission never starts.
    soldier_missions = json.load(open(DATA + 'path_mission_targets.json')).get('soldier_missions', {})
    for mid in sorted(soldier_missions, key=int):
        m = path_mission_rows.get(int(mid))
        w = wl.get((m or {}).get('worldLocation2Id00', 0))
        beacons = [b for b in soldier_missions[mid].get('beacons', []) if b in creatures]
        if not m or not w or w['worldId'] not in spawn_worlds or not beacons:
            continue
        episode = path_episodes.get(m.get('pathEpisodeId'))
        if not episode or sweep_zone_family(episode.get('worldZoneId') or 0) is None:
            continue
        if any(b in spawned_ids[w['worldId']] or b in designed_ids for b in beacons):
            continue
        place_on(w['worldId'], beacons[0], [w], 0, 1, 0, 'beacon',
                 'path mission %s beacon at the mission location (WorldLocation2 %d)' % (mid, w['ID']), 0)

    # Missions that count more units than the capture has, where the Jabbithole archive saw the others.
    for mid, (cid, area, cited, spots) in sorted(SIGHTED_MISSION_UNITS.items()):
        w = wl[path_mission_rows[mid]['worldLocation2Id00']]
        for i, (pos, yaw, prop) in enumerate(spots):
            if not place(w['worldId'], cid, pos, area or w['worldZoneId'], 0, 'activate',
                         "Jabbithole's database (%s): a place its users saw this unit path mission %d counts, %d of the "
                         '%d the capture lacks; %s' % (cited, mid, i + 1, len(spots),
                                        "on the map's own prop there" if prop else "the height is the client's floor"),
                         MISSION_UNIT_RESPAWN_MS, repeat=True, provenance='reference'):
                sys.exit('path mission %d: the unit %d at %s stands on another one' % (mid, cid, pos))
            out[-1].update(rotation=[yaw, 0.0, 0.0], faced=True)
            if prop:
                out[-1]['active_prop_id'] = prop

    # Scientist missions whose scan targets the capture lacks, where the Jabbithole archive saw them (scan_units.py).
    for mid, (world, parts) in sorted(SCAN_UNITS.items()):
        for cid, cited, provenance, spots in parts:
            for i, (pos, yaw, prop, index, area) in enumerate(spots):
                basis = ("Jabbithole's database (%s): a place its users saw this unit path mission %d counts, %d of the %d the "
                         'capture lacks%s' % (cited, mid, i + 1, len(spots), "; on the map's own prop there" if prop else ''))
                if provenance == 'guess':
                    basis = ('path mission %d: one of the places where the users of Jabbithole (%s) saw a unit of this name; '
                             'which of the creatures of the name it was: guess' % (mid, cited))
                elif provenance == 'derived':
                    basis = ("path mission %d: on the map's own prop %d, one of a set the captured units of the mission are "
                             'bound to, where the users of Jabbithole (%s) saw another thing of the set' % (mid, prop, cited))
                if not place(world, cid, pos, area, 0, 'activate', basis,
                             MISSION_UNIT_RESPAWN_MS, repeat=True, provenance=provenance,
                             twin=cid in UNBODIED_SCAN_UNITS):
                    sys.exit('scan mission %d: the unit %d at %s stands on another one' % (mid, cid, pos))
                out[-1].update(rotation=[yaw, 0.0, 0.0], faced=bool(yaw), keep_height=True)
                if prop:
                    out[-1]['active_prop_id'] = prop
                if index is not None:
                    out[-1]['quest_checklist_idx'] = index

    # A Soldier mission of both factions has two beacons, one shown to the Dominion only and one to the Exiles only
    # (Creature2 prerequisiteIdVisibility, FACTION_GATES). A capture is one player's: it has their faction's beacon and
    # never the other. The other stands on the
    # same spot: the mission has one location for both, and in all 57 missions the Jabbithole archive, which keeps both
    # beacons under one name, saw them on the captured one's square metre (49) or on it and the one beside it (8).
    def place_faction_twins():
        standing = collections.defaultdict(list)
        for z in world_zone_spawns():
            for s in z.get('creature_spawns', []):
                standing[(z['world_id'], s['creature_id'])].append((s['position'], s['rotation'], s.get('area_id', 0)))
        for e in out:
            standing[(e['world_id'], e['creature_id'])].append((e['position'], e['rotation'], e['area_id']))
        for mid, m in sorted({**holdouts, **soldier_missions}.items(), key=lambda e: int(e[0])):
            w = wl.get((path_mission_rows.get(int(mid)) or {}).get('worldLocation2Id00', 0))
            beacons = [b for b in m.get('beacons', []) if b in creatures]
            if not w or sorted(creatures[b].get('prerequisiteIdVisibility') or 0 for b in beacons) != list(FACTION_GATES):
                continue
            world = w['worldId']
            there = [b for b in beacons if standing[(world, b)]]
            if len(there) != 1:
                continue
            [missing] = [b for b in beacons if b != there[0]]
            for pos, rotation, area in standing[(world, there[0])]:
                if not place(world, missing, tuple(pos), area, 0, 'beacon',
                             "path mission %s: the other faction's beacon, on the spot of beacon %d (each is shown to "
                             'its own faction only)' % (mid, there[0]), 0, twin=True):
                    sys.exit('path mission %s: no place for the beacon %d at %s' % (mid, missing, pos))
                out[-1].update(rotation=[round(v, 6) for v in rotation], faced=True)

    place_faction_twins()

    # Settler hubs whose depot (the unit a Settler builds at) the captures lack: the depot stands at the display point
    # of its improvement groups (PathSettlerImprovementGroup worldLocation2IdDisplayPoint), where the captured ones do
    # (282 of 295 kinds within 1 m), and faces as the point says, turned half round (146 of 282 captured ones).
    # Only the hub missions of SETTLER_DEPOT_MISSIONS.
    improvement_groups = load('PathSettlerImprovementGroup.json')
    for mid in SETTLER_DEPOT_MISSIONS:
        hub = path_mission_rows[mid]['objectId']
        depots = sorted({(g['creature2IdDepot'], g['worldLocation2IdDisplayPoint'])
                         for g in improvement_groups if g['pathSettlerHubId'] == hub})
        for cid, loc_id in depots:
            w = wl[loc_id]
            if cid not in creatures or w['worldId'] not in spawn_worlds or cid in spawned_ids[w['worldId']]:
                continue
            before = len(out)
            place_on(w['worldId'], cid, [w], 0, 1, 0, 'activate',
                     'depot of Settler hub mission %d at the display point of its improvements (WorldLocation2 %d)'
                     % (mid, loc_id), 0)
            for e in out[before:]:
                yaw = 2 * math.atan2(w['facing1'], w['facing3']) + math.pi
                e.update(rotation=[round(math.atan2(math.sin(yaw), math.cos(yaw)), 6), 0.0, 0.0], faced=True)

    # Activation objectives need `count` distinct units (a unit counts once until it
    # respawns). The capture and the rules above may leave fewer live units than count;
    # top the objective up on its own markers until it has count of them (at most
    # MAX_SPAWNS_PER_OBJECTIVE, a longer count being covered by the respawn; all of it for a checklist, `spawn_target`). Group members
    # with no spawn yet go first, then members repeat in order. A top-up of a member that
    # already stands nearby is allowed (the 1 m check still keeps units apart); the
    # 40 m spacing only keeps unrelated units from piling up. A kill objective is topped
    # up the same way, but only in an area the capture never saw a creature in or where `other_quests_units` holds, and
    # counting only the units on its markers (report 50: "Kill Skeech", 9027).
    def in_marker_area(p, mk):
        return any(math.dist(tuple(p), (m['position0'], m['position1'], m['position2'])) <= m['radius'] + NEARBY
                   for m in mk if m['worldId'] == mk[0]['worldId'])

    def top_up_label(o, count, m):
        if '_captured' in m:
            return ('top-up to count %d for objective %d, which has no marker or direction: beside the captured spawn of %d: guess'
                    % (count, o['ID'], m['_captured']))
        if '_direction' in m:
            return ('top-up to count %d for objective %d (QuestDirection %d entry %d, WorldLocation2 %d)'
                    % (count, o['ID'], m['_direction'][0], m['_direction'][1], m['ID']))
        return 'top-up to count %d for objective %d (marker WorldLocation2 %d)' % (count, o['ID'], m['ID'])

    # Top-ups placed by hand where the ring round the marker is not floor: objective -> [(position, where)],
    # one unit per spot, in order. A cave marker's ring has no data saying it is walkable; each spot here
    # stands 1.5 m from a unit the capture saw there, at its height, towards another captured unit, and no
    # two share one. Rescue Exile Prisoners (3668, objective 4745): players found the three Imprisoned
    # Survivors (14124) of the 12 m ring round marker 8858 inside the walls of Coldburrow Cavern (production
    # reports 73, 81, 223). The capture has two prisoners; deeper in the cave no captured unit gives the
    # floor's height. The cave walls are model geometry no table here holds, so only a client visit
    # confirms a spot.
    TOP_UP_SPOTS = {
        4745: [
            ((4921.3, -709.1, -5671.4), 'Skeech Scratcher 11910 at (4919.9, -709.1, -5670.8)'),
            ((4899.6, -709.5, -5684.1), 'Xenobite 15728 at (4899.3, -709.5, -5682.6)'),
            ((4930.4, -709.2, -5675.5), 'Xenobite Egg 12836 at (4931.8, -709.2, -5676.1)'),
        ],
    }

    # An activation objective whose count is what is done with one unit. On Record (7419, objective 13589, count 4): one
    # Protostar Formbot (35876) asks four questions; a recording of the retail quest shows it alone (GitHub #3419).
    # The Intern (5832, objective 8872, count 3): the captured Game Show Host (26210) asks three questions, each with its
    # own action bar of answers (Spell4 31717, 32252, 32253). Two more hosts stood beside him (GitHub #1791).
    ONE_UNIT_COUNTS = {13589, 8872}

    # An activation objective whose QuestDirection lists point locations (radius at most DIRECTION_SPOT_RADIUS), one
    # of which a captured unit of its targets stands on (within DIRECTION_SPOT_MATCH), names its units' own places:
    # the top-ups stand on the points no unit of its targets holds, in the direction's order, before any marker
    # ring. Protostar Pure Loftite Survey (4530, objective 6170, checklist of 4 Pure Loftite Veins 16655): the
    # marker (WorldLocation2 20373, radius 1) is the mouth of Icemaw Cavern, and the three top-ups stood on a 3 m
    # ring round it, blocking the way in (reports 1563, 1597, 2209). QuestDirection 791 lists four points in the
    # cavern's sub-zones (12371-12374, radius 1); the captured vein stands 0.3 m from the first.
    DIRECTION_SPOT_RADIUS = 1.5
    DIRECTION_SPOT_MATCH = 2.0

    def direction_spots(o, ids):
        """[(WorldLocation2 row, held?)] of the objective's point direction entries in a world the server
        spawns, when a captured unit of `ids` stands on one of them; else []."""
        d = directions.get(o.get('questDirectionId', 0))
        if not d:
            return []
        points = []
        for i in range(16):
            e = direction_entries.get(d.get('questDirectionEntryId%02d' % i, 0))
            w = wl.get(e['worldLocation2Id']) if e else None
            if w and w['worldId'] in spawn_worlds and w['radius'] <= DIRECTION_SPOT_RADIUS:
                points.append(w)
        if not points:
            return []

        def units(world):
            return [p for i in ids for p in live_in_world[world].get(i, []) + placed[(world, i)]]

        def held(w):
            c = (w['position0'], w['position1'], w['position2'])
            return any(math.dist(tuple(p), c) <= DIRECTION_SPOT_MATCH for p in units(w['worldId']))

        captured = [w for w in points
                    if any(math.dist(tuple(p), (w['position0'], w['position1'], w['position2'])) <= DIRECTION_SPOT_MATCH
                           for i in ids for p in live_in_world[w['worldId']].get(i, []))]
        if not captured:
            return []
        return [(w, held(w)) for w in points]

    # An activation top-up goes first to the objective's markers that hold the fewest of its
    # units (captured or placed), so no marker the client draws is left empty while another
    # gets a unit it does not need. Production report 829, Risky Riches (7005): "Dig beneath
    # Loose Rocks" (12793, count 8) has three markers; the capture has six rocks, none within
    # 78 m of the middle marker's centre (WorldLocation2 25432, radius 80), and the two top-ups
    # went to the other two markers in turn, which already held their captured rocks.
    # `mk` is returned in that order, turned so the unit at slot `base` (the first top-up,
    # `marker_slot` takes marker `slot % len`) lands on the emptiest marker. Stable: equal
    # markers keep the client's order.
    def emptiest_first(mk, ids, base):
        if len(mk) < 2:
            return mk
        world = mk[0]['worldId']
        units = [p for i in ids for p in live_in_world[world].get(i, []) + placed[(world, i)]]

        def held(m):
            c = (m['position0'], m['position1'], m['position2'])
            return sum(1 for p in units if math.dist(tuple(p), c) <= m['radius'])

        ranked = sorted(mk, key=held)
        k = base % len(ranked)
        return ranked[-k:] + ranked[:-k] if k else ranked

    # The Spell4 ids on an action bar a vehicle, aura or pet shows (ActionBarShortcutSet, types 6 and 7: spells).
    bar_spells = {s['objectId%02d' % i] for s in load('ActionBarShortcutSet.json') for i in range(12)
                  if s['shortcutType%02d' % i] in (6, 7) and s['objectId%02d' % i]}

    def other_quests_units(qid, o, ids, mk):
        """Are the units of the step all designed ones, none placed for its quest and none at its markers? Counted over
        the world, the units placed for one quest left another one with the same creature none: one Backed Into A Corner (8241) after the
        other (8240), Science Without Bounds (9003) after Clean Room (8993), 550 m apart. Only for units no
        capture has: where a capture saw them is where they were."""
        return (any(live_count(i) for i in ids) and not any(captured_live_count[i] for i in ids)
                and any('_direction' not in m for m in mk)
                and not any(e['quest_id'] == qid for e in out if e['creature_id'] in ids)
                and not any(in_marker_area(p, mk) for i in ids for p in placed[(mk[0]['worldId'], i)]))

    def place_top_ups():
        before = len(out)
        for qid in sorted(quests):
            q = quests[qid]
            if (beyond_band(q) or q['type'] == 5 or repeats(q)
                    or (q.get('flags', 0) & 0x80000)):
                continue
            if qid not in EXTRA_QUESTS and not quest_in_sweep_scope(qid, q):
                continue
            for o in quest_objectives(q):
                role, ids = targets(o)
                if role not in ('activate', 'kill') or not ids:
                    continue
                count = max(o.get('count', 1), 1)
                if count <= 1 or o['ID'] in ONE_UNIT_COUNTS:
                    continue
                ids = [i for i in dict.fromkeys(ids) if i in creatures and i not in NOT_OPEN_WORLD]
                if not ids:
                    continue
                target = spawn_target(o, count)
                mk = target_markers(o, role, ids, spawn_worlds)
                if role == 'kill':
                    # A kill objective is topped up only in an area the capture never saw a creature
                    # in (no captured NonPlayer spawn on its markers: elsewhere the capture's density
                    # is retail's), or when only another quest has its units (`other_quests_units`), counting the
                    # designed units of its targets there.
                    if not mk:
                        continue
                    world = mk[0]['worldId']
                    if (any(in_marker_area(p, mk) for p in captured_creatures[world])
                            and not other_quests_units(qid, o, ids, mk)):
                        continue
                    needed = target - sum(1 for i in ids for p in placed[(world, i)] if in_marker_area(p, mk))
                elif (o.get('flags', 0) & HIDDEN_OPTIONAL == HIDDEN_OPTIONAL and any(live_count(i) for i in ids)
                        and any(set(ids) < set(targets(p)[1]) for p in quest_objectives(q) if p is not o)):
                    # The tracker does not show the step, the quest does not wait for it, and another step counts its
                    # unit among different ones. Unlikely Heroes (4944) counts three recruits (7149); its hidden step
                    # 6989 counts one of them three times, and two copies of Kit Brinny stood beside the real one
                    # (report 3965).
                    continue
                elif other_quests_units(qid, o, ids, mk):
                    needed = target
                else:
                    needed = target - sum(live_count(i) for i in ids)
                if needed <= 0:
                    continue
                if (role == 'activate' and set(ids) <= set(linked_vehicles(o)) and any(live_count(i) for i in ids)
                        and (o.get('data') in bar_spells or boarded_before(q, o, ids))):
                    # A vehicle to board that the text names, and an objective whose `data` is an ability of
                    # an action bar (ActionBarShortcutSet): one vehicle stands for every rider (a ride flies
                    # in a copy), and the count is what is done with that ability from its seat. Creative Marketing (5835, objective 8930:
                    # 22 plushies dropped from one Protostar B.L.I.M.P.) had 12 blimps, 5.6 m wide and
                    # 1.5 m apart, on a 3 m ring round its marker (GitHub #1792). Or an objective after the one that
                    # boards the taxi: Tear Gas (5489) boards the Deadrock Patrol Copter for 8132, and 13904 ("Drop
                    # Tear Gas onto Hostile Inmates from the" copter, 30) had nine more on a ring in the prison yard (#1384).
                    continue
                if not mk and role == 'activate':
                    # No marker and no direction: the one place the client data does give is the
                    # capture's own spawn of a target (the first, in a world the server spawns).
                    for i in ids:
                        for w in sorted(spawn_worlds):
                            if live_in_world[w].get(i):
                                mk = [dict(point_marker(live_in_world[w][i][0], 20.0), worldId=w, _captured=i)]
                                break
                        if mk:
                            break
                if not mk:
                    fresh = [i for i in ids if live_count(i) == 0] or ids[:1]
                    for cid in fresh:
                        mark_unplaced(cid, role, qid, 'objective %d needs a top-up to %d but has no map marker in a world the server spawns' % (o['ID'], count))
                    continue
                # Members with no spawn yet first, then the rest in order.
                ordered = [i for i in ids if live_count(i) == 0] + [i for i in ids if live_count(i) > 0]
                if o['ID'] in TOP_UP_SPOTS:
                    m0 = mk[0]
                    for j, (spot, where) in enumerate(TOP_UP_SPOTS[o['ID']][:needed]):
                        point = dict(point_marker(spot, 0.0, m0.get('worldZoneId', 0)), worldId=m0['worldId'])
                        place_on(m0['worldId'], ordered[j % len(ordered)], [point], 0, 1, qid, role,
                                 '%s: 1.5 m from the captured %s, not on the ring players found inside the cave walls: guess' % (top_up_label(o, count, m0), where),
                                 RESPAWN_MS, repeat=True)
                    continue
                if role == 'activate':
                    free = [w for w, held in direction_spots(o, ids) if not held]
                    for j, w in enumerate(free[:needed]):
                        d = o['questDirectionId']
                        if place_on(w['worldId'], ordered[j % len(ordered)], [w], 0, 1, qid, role,
                                    'top-up to count %d for objective %d on a point of QuestDirection %d '
                                    '(WorldLocation2 %d), one of which a captured unit stands on'
                                    % (count, o['ID'], d, w['ID']),
                                    RESPAWN_MS, repeat=True):
                            needed -= 1
                    if needed <= 0:
                        continue
                # Ring slots the rules above already used for this objective (one unit of
                # each member placed so far); the top-up continues after them so it does
                # not land on the same spot and drop a unit to the 1 m check.
                base = sum(designed_counts[i] for i in ids)
                if role == 'activate':
                    mk = emptiest_first(mk, ids, base)
                attempts = 0
                added = 0
                # A taken ring slot moves on to the next slot of the same marker (place_on),
                # and a few tries beyond the units cover a marker already full of spawns.
                while added < needed and attempts < needed * 4 + PLACE_ATTEMPTS:
                    cid = ordered[attempts % len(ordered)]
                    if place_on(mk[0]['worldId'], cid, mk, base + attempts, target, qid, role,
                                lambda m, o=o, count=count: top_up_label(o, count, m), RESPAWN_MS, repeat=True):
                        added += 1
                    attempts += 1
        return len(out) - before

    place_top_ups()

    # One entry per creature in one role and quest: the first reason (the older rule)
    # says why the world data has no spawn; the top-up reason is only added when the
    # objective had none either.
    seen_unplaced = set()
    deduped = []
    for u in unplaced:
        key = (u['creature_id'], u['role'], u['quest_id'])
        if key not in seen_unplaced:
            seen_unplaced.add(key)
            deduped.append(u)
    unplaced = deduped

    # Instance entrances no capture saw. First the training room's (71103, "Combat Training Room
    # Teleporter - Dominion Tanking": the world database has 71122, its Healing sibling, at both
    # M.A.C. givers like the Exile pair, but nothing of it). The instance definition
    # (instances/*.json) lists the entrance without a position; the creature's visibility
    # prerequisite names the quests that show it (QuestState, type 6: 10037 and 10069), and an
    # objective of each quest has a QuestDirection whose location in the entrance's world is where
    # the client's own arrow sends the player: the teleporter stands there, one for each quest, as
    # the sibling stands at both M.A.C. givers (about 9 units from the arrow).
    # The Drusera micro instances' portals are placed the same way: each is shown on its two quests only.
    # An entrance whose definition has both a quest and a place (the transports to Space Station Venture, which Jabbithole's
    # users saw on the marker of each faction's step) stands at that place.
    def place_training_entrances():
        for f in sorted(os.listdir(DATA + 'instances')):
            if not f.endswith('.json'):
                continue
            doc = json.load(open(DATA + 'instances/' + f))
            for e in [e for i in doc.get('instances', [doc]) for e in i.get('entrances', [])]:
                cid, world = e.get('creature_id'), e.get('world_id')
                if (e.get('kind') != 'open_world_portal' or (e.get('position') and not e.get('quest_id')) or cid not in creatures
                        or creatures[cid].get('CreationTypeEnum') != INSTANCE_PORTAL or in_world[world].get(cid)):
                    continue
                # An entrance whose definition names its quest and its place stands there.
                if e.get('position'):
                    point = point_marker(e['position'], 0.0, (wl.get(e.get('world_location_id') or 0) or {}).get('worldZoneId', 0))
                    if place_on(world, cid, [point], 0, 1, e['quest_id'], 'entrance',
                                'the instance entrance of quest %d, at the place its definition gives, with its source (instances/%s, WorldLocation2 %d)'
                                % (e['quest_id'], f, e.get('world_location_id') or 0), 0):
                        continue
                noun = 'training room entrance' if cid in TRAINING_ENTRANCES else 'instance entrance'
                prereq = prerequisites.get(creatures[cid].get('prerequisiteIdVisibility') or 0) or {}
                shown_by = sorted(prereq['objectId%d' % i] for i in range(3)
                                  if prereq.get('prerequisiteTypeId%d' % i) == 6 and prereq.get('objectId%d' % i) in quests)
                # An entrance that names its quest (one portal per faction) is read from that quest.
                if e.get('quest_id') in shown_by:
                    shown_by = [e['quest_id']]
                placed_any = False
                for qid in shown_by:
                    markers_of = [(o, m) for o in quest_objectives(quests[qid]) for m in direction_markers(o, {world}, way_in=True)]
                    if not markers_of:
                        continue
                    o, m = markers_of[0]
                    point = point_marker((m['position0'], m['position1'], m['position2']), 0.0, m.get('worldZoneId', 0))
                    placed_any = place_on(
                        world, cid, [point], 0, 1, qid, 'entrance',
                        'quest %d shows this %s (Creature2 prerequisiteIdVisibility %d); its objective %d has QuestDirection %d, '
                        'whose location in world %d (WorldLocation2 %d) is where the client points the player; the world database has no object spawn of it'
                        % (qid, noun, creatures[cid]['prerequisiteIdVisibility'], o['ID'], m['_direction'][0], world, m['ID']), 0) or placed_any
                if not placed_any:
                    unplaced.append({'creature_id': cid, 'role': 'entrance', 'quest_id': 0,
                                     'reason': 'no quest direction in world %d leads to this %s' % (world, noun)})

    place_training_entrances()

    # Quest portals of the Simple kind (Creature2 CreationTypeEnum 10) that no capture saw (`portal_link`,
    # bez-933: "Occasionally, Power Uncorrupts" 9068, its Harmonious Portal 59643, a prompt with no activate
    # spell). Restricted to what can be checked: a Simple unit whose description says "Portal" and names one
    # quest (Q<id>), in no captured world, placed on the first marker of that quest's teleporter step (an
    # objective whose text says to use, enter or take a portal, as tools/objective_teleports reads them) in
    # the step's world. The unit stands where the step stands; where the portal leads is the objective_teleports
    # entry for the unit (the location its step's text links). Returns the placed units as (unit, quest, step).
    PORTAL_STEP = re.compile(r"\b(use|take|enter|go through|step onto|step on|ride|launch|activate)\b[^.]{0,40}?"
                             r"\b(teleporters?|transporter|portal|teleport pad|transport ship)\b", re.I)

    def place_quest_portals():
        placed = []
        for cid, c in sorted(creatures.items()):
            desc = c.get('description') or ''
            named = re.search(r'\bQ(\d{3,5})\b', desc)
            if c.get('CreationTypeEnum') != 10 or not named or not re.search(r'portal', desc, re.I):
                continue
            if any(in_world[w].get(cid) for w in in_world):
                continue
            qid = int(named.group(1))
            if qid not in quests:
                continue
            for o in quest_objectives(quests[qid]):
                plain = re.sub(r'<[^>]+>', '', texts.get(str(o.get('localizedTextIdFull') or 0)) or '')
                marker = wl.get(o.get('worldLocationsIdIndicator00') or 0)
                if not marker or not PORTAL_STEP.search(plain):
                    continue
                if place_on(marker['worldId'], cid, [marker], 0, 1, qid, 'exit',
                            'quest %d step %d ("%s") says to use the portal, Creature2 %d (CreationTypeEnum 10, '
                            'a prompt with no activate spell), which no capture has; it stands on the step\'s marker '
                            'WorldLocation2 %d' % (qid, o['ID'], plain.strip()[:80], cid, marker['ID']), 0):
                    placed.append((cid, qid, o['ID']))
                break
        return placed

    quest_portals = place_quest_portals()
    print('portal_link: %d unit(s) placed: %s' % (len(quest_portals), quest_portals), file=sys.stderr)

    def place_teleport_consoles():
        """Stand the consoles of TELEPORT_CONSOLES by where their pair sets a player down, as the captured one stands by where
        a player arrives beside it: as far, on the same side of the way they face, turned and tilted as much."""
        def yaw(row):
            return 2 * math.atan2(row['facing1'], row['facing3'])

        for qid, (cid, far, there, here, height, why) in sorted(TELEPORT_CONSOLES.items()):
            there, here = wl[there], wl[here]
            seen = [s for z in world_zone_spawns() if z['world_id'] == there['worldId']
                    for s in z['object_spawns'] + z['creature_spawns'] if s['creature_id'] == far]
            if len(seen) != 1:
                sys.exit('TELEPORT_CONSOLES: the capture has %d of the console %d, not 1' % (len(seen), far))
            dx, dz = seen[0]['position'][0] - there['position0'], seen[0]['position'][2] - there['position2']
            turn = yaw(here) - yaw(there)
            away = math.atan2(dx, dz) + turn
            reach = math.hypot(dx, dz)
            pos = (here['position0'] + reach * math.sin(away), height, here['position2'] + reach * math.cos(away))
            if place(here['worldId'], cid, pos, here['worldZoneId'], qid, 'exit',
                     'by where the console of the room it leads to (Creature2 %d) sets a player down (WorldLocation2 %d), as '
                     'the captured one stands by where a player arrives (%d); %s' % (far, here['ID'], there['ID'], why), 0):
                was = seen[0]['rotation']
                out[-1].update(rotation=[round(was[0] + turn, 6), round(was[1], 6), round(was[2], 6)], faced=True)
                out[-1]['keep_height'] = True

    place_teleport_consoles()

    def place_cache_clues():
        for qid, clues in sorted(CACHE_CLUES.items()):
            for world, cid, pos, zone, kept, why in clues:
                if not place(world, cid, pos, zone, qid, 'clue', why, 0, provenance='guess'):
                    sys.exit('CACHE_CLUES: creature %d of quest %d has no room at its place' % (cid, qid))
                if kept:
                    out[-1]['keep_height'] = True

    place_cache_clues()

    def place_mission_units():
        for mid, units in sorted(MISSION_UNITS.items()):
            for world, cid, pos, yaw, zone, index, provenance, why in units:
                if not place(world, cid, pos, zone, 0, 'activate', 'path mission %d: %s' % (mid, why), 0, repeat=True,
                             provenance=provenance):
                    sys.exit('MISSION_UNITS: creature %d of mission %d has no room at its place' % (cid, mid))
                out[-1].update(rotation=[yaw, 0.0, 0.0], faced=True)
                out[-1]['keep_height'] = True
                if index is not None:
                    out[-1]['quest_checklist_idx'] = index

    place_mission_units()

    # A creature none of the client's rows places, where Jabbithole's users saw it for that quest
    # (jabbithole_positions.json, tools/ground_truth/jabbithole_positions.py: the median of its
    # sightings in that world, all within the file's `spread`). Provenance reference.
    def place_sighted():
        path = DATA + 'jabbithole_positions.json'
        if not os.path.exists(path):
            return
        doc = json.load(open(path))
        sighted = {(e['creature_id'], e['quest_id']): e for e in doc['positions']}
        still = []
        for u in unplaced:
            e = sighted.get((u['creature_id'], u['quest_id']))
            if e and u['creature_id'] in creatures and place(
                    e['world_id'], u['creature_id'], tuple(e['position']), 0, u['quest_id'], u['role'],
                    "Jabbithole's database (its users' copy): the median of %d sightings of the creature in world %d, "
                    'all within %d units (Jabbithole creature %s)' % (
                        e['sightings'], e['world_id'], doc['spread'], ', '.join(map(str, e['jabbithole_creatures']))),
                    RESPAWN_MS if u['role'] in ('kill', 'activate') else 0, provenance='reference'):
                continue
            still.append(u)
        unplaced[:] = still

    place_sighted()

    # The units of a challenge where a recording shows them (SEEN_CHALLENGE_UNITS).
    for (challenge, world, cid), (why, spots) in SEEN_CHALLENGE_UNITS.items():
        for x, z in spots:
            place(world, cid, (x, ground_height(world, x, z), z), 0, 0, 'activate',
                  'challenge %d: %s' % (challenge, why), RESPAWN_MS, repeat=True, provenance='derived')

    # The units of a challenge at spots of our own (CHOSEN_CHALLENGE_UNITS), and the Dominion's projector.
    def place_chosen_units():
        for (challenge, world, cid), (why, spots) in CHOSEN_CHALLENGE_UNITS.items():
            for x, z in spots:
                place(world, cid, (x, ground_height(world, x, z), z), 0, 0, 'activate', 'challenge %d: %s: guess' % (challenge, why),
                      RESPAWN_MS, repeat=True, provenance='guess')
        challenge, world, cid, marker = DOMINION_PROJECTOR
        w = wl[marker]
        place(world, cid, tuple(w['position%d' % i] for i in range(3)), 0, 0, 'activate',
              "challenge %d: the Dominion camp's projector on WorldLocation2 %d (QuestDirection 2185, the Dominion's place)"
              % (challenge, marker), RESPAWN_MS, repeat=True, provenance='derived')

    place_chosen_units()

    # The objects a challenge counts (its reward pane's units) that the captures lack, at each place
    # Jabbithole's users saw one (tools/ground_truth/jabbithole_challenge_units.py): the roses of
    # Picking the Desert Rose 552, the shinies of Tunnel Vision 472, and the creatures a Combat challenge
    # has its players fight (role kill). One spawn per sighting; they stand closer than NEARBY, so each
    # is a repeat.
    def place_challenge_units():
        path = DATA + 'jabbithole_challenge_units.json'
        if not os.path.exists(path):
            return
        for e in json.load(open(path))['units']:
            if e['creature_id'] not in creatures or e['creature_id'] in SCRIPTED_CHALLENGE_UNITS:
                continue
            label = ("Jabbithole's database (its users' copy): a place its users saw this unit challenge %d counts "
                     "(in its reward pane, or a Combat challenge's target) in world %d (Jabbithole creature %s)" % (
                         e['challenge_id'], e['world_id'], ', '.join(map(str, e['jabbithole_creatures']))))
            for pos in e['positions']:
                place(e['world_id'], e['creature_id'], tuple(pos), 0, 0, e.get('role', 'activate'), label, RESPAWN_MS,
                      repeat=True, provenance='reference')

    place_challenge_units()

    # (after the challenges' units: a page's places, one spawn each)
    for (world, cid), (places, why, page) in sorted(SIGHTED_UNITS.items()):
        for pos in places:
            place(world, cid, pos, 0, 0, 'activate', '%s (%s)' % (why, page), RESPAWN_MS, repeat=True,
                  provenance='reference')

    for cid, marks, why in CLUE_UNITS:
        for mark, spot in marks.items():
            m = wl[mark]
            if not place(m['worldId'], cid, spot or (m['position0'], m['position1'], m['position2']), m['worldZoneId'], 0,
                         'activate', 'the middle of the circle of %s (WorldLocation2 %d)' % (why, mark), RESPAWN_MS, repeat=True,
                         provenance='guess'):
                sys.exit('CLUE_UNITS: creature %d at WorldLocation2 %d stands on another unit' % (cid, mark))
    for cid, mark, mission in HUNT_STARTS:
        m = wl[mark]
        if not place(m['worldId'], cid, (m['position0'], m['position1'], m['position2']), m['worldZoneId'], 0, 'activate',
                     'the point of path mission %d, which it starts (WorldLocation2 %d)' % (mission, mark), 0, repeat=True):
            sys.exit('HUNT_STARTS: creature %d at WorldLocation2 %d stands on another unit' % (cid, mark))

    # The units of a challenge whose places are read from a recording of the retail game (RECORDED_CHALLENGE_UNITS).
    def place_recorded_units():
        for (challenge, world, cid), (source, spots) in RECORDED_CHALLENGE_UNITS.items():
            for x, z, heading in spots:
                y = ground_height(world, x, z)
                if y is not None and place(world, cid, (x, y, z), 0, 0, 'activate', 'challenge %d: %s' % (challenge, source),
                                           RESPAWN_MS, repeat=True, provenance='reference'):
                    # (forward is -z at yaw 0, and the yaw turns left)
                    out[-1]['rotation'] = [round(-math.radians(heading), 3), 0.0, 0.0]

    place_recorded_units()

    # "An Unexpected Enemy" (9069 Dominion, 9070 Exile): its contact has a marker in Malgrave and a second one in the
    # faction's capital (objective 16351: 41859, 41874 in Illium; 16352: 41860, 41875 in Thayd). No other talk objective
    # of the client has markers in two worlds, and the rules above place an NPC in the first (reports 3018, 3084). The
    # contact stands on the second marker too, on the landing pad's floor: Illium's marker is 4.8 m above it (the
    # player of report 3084 stood at -862.3).
    CAPITAL_CONTACTS = [
        (22, 53238, (-3652.241, -862.3, -805.316), 9069, 16351, 41874),
        (51, 53237, (3891.101, -769.869, -2384.722), 9070, 16352, 41875),
    ]

    for world, cid, pos, qid, oid, marker in CAPITAL_CONTACTS:
        place(world, cid, pos, wl[marker]['worldZoneId'], qid, 'talk',
              "objective %d marker WorldLocation2 %d (its second marker, in the capital), on the pad's floor" % (oid, marker), 0)

    # The units of a challenge on a marker of their own (MARKED_CHALLENGE_UNITS).
    def place_marked_units():
        for (challenge, world, cid), (marker, why) in MARKED_CHALLENGE_UNITS.items():
            w = wl[marker]
            pos = tuple(round(w['position%d' % i], 1) for i in range(3))
            if place(world, cid, pos, 0, 0, 'activate',
                     'challenge %d: the cannon stands on WorldLocation2 %d and faces as it does %s' % (challenge, marker, why),
                     RESPAWN_MS, repeat=True, provenance='derived'):
                out[-1]['rotation'] = [round(2 * math.atan2(w['facing1'], w['facing3']), 3), 0.0, 0.0]

    place_marked_units()

    # A receiver that only receives, placed at a hand-in where another receiver of the same
    # quest stands (one a later rule placed as the quest's giver): two copies of one NPC side
    # by side, either of which takes the hand-in. Scout Furlo 10278 gives and receives 3297
    # and stands at its receiver location; 23103 only receives it and stood 3 m away.
    def receiver_only(e):
        return e['role'] == 'receiver' and not ids_of(creatures[e['creature_id']], 'questIdGiven')

    def redundant_receiver(e):
        if not receiver_only(e):
            return False
        alternatives = set(receivers.get(e['quest_id'], [])) - {e['creature_id']}
        return any(f['world_id'] == e['world_id'] and f['creature_id'] in alternatives and not receiver_only(f)
                   and math.dist(f['position'], e['position']) <= STACK_RADIUS for f in out)

    out = [e for e in out if not redundant_receiver(e)]

    # A call's face placed within STACK_RADIUS of a captured unit of the same name is a second copy of that NPC
    # beside it. "Vectra's Distress" (6005): its giver 26779 ("Auroria - 2 - Q6005 - Vectra - Comm Call - Quest Giver
    # - TWH") is the face of call 2643; the place_sighted rule stood it 1 m from the captured Explorer Vectra 26654,
    # who takes the quest in (production report 1727: "an extra Explorer Vectra", #1300). Elsewhere the face stays
    # where the rules put it: there it is the only copy of the NPC a player meets.
    def drop_call_faces():
        kept = []
        for e in out:
            cid = e['creature_id']
            twin = None
            if e['role'] == 'giver' and cid in call_only_givers and name(cid):
                twin = next((o for o, ps in live_in_world[e['world_id']].items() if o != cid and name(o) == name(cid)
                             and any(math.dist(p, e['position']) <= STACK_RADIUS for p in ps)), None)
            if twin is None:
                kept.append(e)
                continue
            mark_unplaced(cid, 'giver', e['quest_id'],
                          'the face of the communicator call that delivers the quest, which gives it; the capture has '
                          'the NPC (%d) within %d m of where a rule placed it' % (twin, STACK_RADIUS))
        out[:] = kept

    drop_call_faces()

    def correct_places():
        """Stand the units of CORRECTED_PLACES where the table says, once every rule has placed its units.
        A correction gives its position as (x, y, z) in the unit's world, or as (world, (x, y, z)) to move it to another world;
        a third item, when given, is the yaw it faces.
        A key of (world, creature, quest, (x, z)) picks, of several units of one creature, the one the rules stood within
        1 m of (x, z).
        A list of positions stands that many units of the creature, in the order the rules placed them. An optional third
        element is the unit's rotation (a yaw alone, or yaw, pitch, roll in radians), for a unit whose facing was checked in the game, or
        a list of rotations, one for each position of a list.
        {'prop': id} at the end binds the unit to that prop of the map, as ACTIVE_PROPS does by name.
        A correction may end with its provenance ('reference' for a retail sighting; derived otherwise), and may name the
        WorldZone it moves the unit to as {'area': id}, the entity type to create it as {'type': n}, and the StandState it
        rests in as {'stand_state': n} (1 sits). {'stand_in': False} lets a guessed kill target attack on sight.
        A unit named in ACTIVE_PROPS is bound to that prop of the map."""
        if missing := set(ACTIVE_PROPS) - {key[:3] for key in CORRECTED_PLACES}:
            sys.exit('ACTIVE_PROPS: no CORRECTED_PLACES entry for %s' % sorted(missing))
        for key, (target, why, *extra) in sorted(CORRECTED_PLACES.items()):
            how = [x for x in extra if isinstance(x, str)]
            prop = next((x['prop'] for x in extra if isinstance(x, dict) and 'prop' in x), None)
            area = next((x['area'] for x in extra if isinstance(x, dict) and 'area' in x), None)
            kind = next((x['type'] for x in extra if isinstance(x, dict) and 'type' in x), None)
            stand = next((x['stand_state'] for x in extra if isinstance(x, dict) and 'stand_state' in x), None)
            stand_in = next((x['stand_in'] for x in extra if isinstance(x, dict) and 'stand_in' in x), None)
            turn = [x for x in extra if not isinstance(x, (str, dict))]
            world, cid, qid = key[:3]
            prop = prop or ACTIVE_PROPS.get(key[:3])
            targets = target if isinstance(target, list) else [target]
            hits = [e for e in out if (e['world_id'], e['creature_id'], e['quest_id']) == (world, cid, qid)
                    and (len(key) == 3 or math.dist((e['position'][0], e['position'][2]), key[3]) <= 1.0)]
            if len(hits) != len(targets):
                sys.exit('CORRECTED_PLACES: creature %d of quest %d in world %d matches %d placed units, not %d'
                         % (cid, qid, world, len(hits), len(targets)))
            # (a yaw alone turns about the vertical only)
            turn = [(turn[0], 0.0, 0.0)] if turn and isinstance(turn[0], (int, float)) else turn
            turns = turn[0] if turn and isinstance(turn[0], list) else [turn[0] if turn else None] * len(targets)
            for e, t, rotation in zip(hits, targets, turns):
                to_world, pos = t if len(t) == 2 else (world, t)
                e['world_id'] = to_world
                e['position'] = [round(v, 4) for v in pos]
                if prop is not None:
                    e.update(active_prop_id=prop, keep_height=True)
                if area:
                    e['area_id'] = area
                if kind is not None:
                    e['entity_type'] = kind
                if stand is not None:
                    e['stand_state'] = stand
                if stand_in is not None:
                    e['stand_in'] = stand_in
                if rotation:
                    e.update(rotation=[round(v, 6) for v in rotation], faced=True)
                # (A correction may say so itself, as {'keep_height': True}.)
                if any(isinstance(x, dict) and x.get('keep_height') for x in extra) or (world, cid, qid) in KEEP_HEIGHT or prop:
                    e['keep_height'] = True
                e['basis'] = '%s; corrected by hand: %s' % (e['basis'], why)
                # The spot is a client row (a marker or a direction entry), not a guess; or a retail sighting, when the
                # correction says so ('reference').
                e['provenance'] = how[0] if how else 'derived'

    def placed_elsewhere(e):
        unit = (e['world_id'], e['creature_id'], e['quest_id'])
        return unit in SCRIPTED_UNITS | PLACED_ELSEWHERE or any(
            unit == key[:3] and math.dist((e['position'][0], e['position'][2]), key[3]) <= 1.0
            for key in PLACED_ELSEWHERE_AT)

    out = [e for e in out if not placed_elsewhere(e)]
    # A unit guessed round a giver who is not placed after all says so.
    standing = {(e['world_id'], e['creature_id']) for e in out}
    for e in out:
        named = re.search(r'around the quest giver (\d+): guess$', e['basis'])
        unit = named and (e['world_id'], int(named.group(1)))
        if unit and unit not in standing and any(unit == key[:2] for key in PLACED_ELSEWHERE):
            e['basis'] = e['basis'].replace('around the quest giver', 'around the place the rules give the quest giver').replace(
                ': guess', ', who is not placed: guess')
    correct_places()

    def leave_to_scripts():
        """Take the SCRIPT_SPAWNED units out, listed as unplaced with the script that spawns them."""
        def scripted(e):
            return (e['creature_id'], e['quest_id']) in SCRIPT_SPAWNED

        listed = {(e['creature_id'], e['quest_id']): e['role'] for e in out + unplaced if scripted(e)}
        if set(listed) != set(SCRIPT_SPAWNED):
            sys.exit('SCRIPT_SPAWNED: no rule looked for %s' % sorted(set(SCRIPT_SPAWNED) - set(listed)))
        out[:] = [e for e in out if not scripted(e)]
        unplaced[:] = [u for u in unplaced if not scripted(u)]
        for (cid, qid), role in sorted(listed.items()):
            mark_unplaced(cid, role, qid, SCRIPT_SPAWNED[cid, qid])

    leave_to_scripts()

    for e in out:
        if e['creature_id'] in RESPAWNING_NPCS:
            e['respawn_time_ms'] = RESPAWN_MS
        if e['creature_id'] in KILL_RESPAWN_MS and e['role'] == 'kill':
            e['respawn_time_ms'] = KILL_RESPAWN_MS[e['creature_id']]
            e['basis'] += '; back after %d s, a guess (designed-values.md)' % (e['respawn_time_ms'] // 1000)

    def set_patrols():
        for key, (spline, mode, speed, why) in sorted(PATROLS.items()):
            hits = [e for e in out if (e['world_id'], e['creature_id'], e['quest_id']) == key]
            if len(hits) != 1:
                sys.exit('PATROLS: creature %d of quest %d in world %d matches %d placed units, not 1'
                         % (key[1], key[2], key[0], len(hits)))
            hits[0].update(patrol_path_id=spline, patrol_mode=mode, patrol_speed=speed)
            hits[0]['basis'] += '; ' + why

    set_patrols()

    # Units that stand on captured checklist units (#1261). An ActivateTargetGroupChecklist objective (type 14) whose
    # units the capture never saw, whose QuestDirection lists one entry per unit of its count, each within
    # CHECKLIST_REACH of a captured unit of one creature that carries a QuestChecklistIdx, those indices being
    # 0 to count - 1: its units stand at those entries, one per entry, with the index of the captured unit there, and
    # so do the members of its reward-pane TargetGroup the capture never saw (the units of a hidden objective of the
    # same quest that the client shows as this one). Each replaces whatever the rules above placed for those
    # creatures in that world. "Cutting the Power" (Dominion 7898, Exile 8042): objective 14482 / 14541 "Blow up the
    # Corrupted Generators" counts the Timed Explosives (39904), and the hidden 14039 / 14540 the Timed Explosive
    # Markers (39841, reward pane 7144 holds both); the capture has the eight Corrupted Generators (38488, indices 0-7)
    # of each installation on the platform 60-85 m above the terrain, and QuestDirection 350 / 392 points 6 m / 1 m
    # from each generator. The marker rule had stood the eight explosives of 7898 round marker WorldLocation2 30188,
    # 11 m under the terrain below the platform, and none at the Exile installation (marker 30187), since the
    # creature stood in the world already (report 2023). The two creatures' visibility prerequisites (15875, 15881)
    # read their own checklist bits, so the marker and the explosive of one generator share its index.
    CHECKLIST_REACH = 8.0
    checklist_units = collections.defaultdict(list)   # world -> [(position, rotation, area, index, creature)]
    for z in world_zone_spawns():
        for s in z.get('creature_spawns', []):
            if s.get('quest_checklist_idx') is not None:
                checklist_units[z['world_id']].append(
                    (s['position'], s.get('rotation') or [0.0, 0.0, 0.0], s.get('area_id', 0),
                     s['quest_checklist_idx'], s['creature_id']))

    def checklist_spots(o):
        """[(entry position, world, captured unit)] for objective `o` when the rule above holds, else []."""
        d = directions.get(o.get('questDirectionId', 0))
        if not d:
            return []
        locs = [wl.get(direction_entries[e]['worldLocation2Id'])
                for e in (d.get('questDirectionEntryId%02d' % i, 0) for i in range(16)) if e in direction_entries]
        locs = [w for w in locs if w]
        if len(locs) != o.get('count', 0):
            return []
        spots = []
        for w in locs:
            p = (w['position0'], w['position1'], w['position2'])
            near = [(math.dist(p, u[0]), u) for u in checklist_units[w['worldId']]]
            near = [n for n in near if n[0] <= CHECKLIST_REACH]
            if not near:
                return []
            spots.append((list(p), w['worldId'], min(near, key=lambda n: n[0])[1]))
        if (len({u[4] for _, _, u in spots}) != 1
                or sorted(u[3] for _, _, u in spots) != list(range(len(spots)))):
            return []
        return spots

    on_checklist_units = []
    for qid in sorted(quests):
        q = quests[qid]
        if beyond_band(q) or not quest_in_sweep_scope(qid, q):
            continue
        for o in quest_objectives(q):
            if o['type'] != 14:
                continue
            ids = [i for i in members(o['data']) if i in creatures and not captured_live_count[i]]
            if not ids or len(ids) != len(members(o['data'])):
                continue
            spots = checklist_spots(o)
            if not spots:
                continue
            extra = [i for i in members(o.get('targetGroupIdRewardPane', 0))
                     if i in creatures and i not in ids and not captured_live_count[i]]
            for cid in ids + extra:
                for pos, world, (_p, rot, area, idx, held) in spots:
                    c = creatures[cid]
                    on_checklist_units.append({
                        'world_id': world, 'creature_id': cid, 'entity_type': entity_type(c),
                        'quest_checklist_idx': idx, 'position': [round(v, 3) for v in pos],
                        'rotation': [round(v, 7) for v in rot], 'faced': True, 'area_id': area, 'display_info': display_info(cid),
                        'faction1': c.get('factionId', 0), 'faction2': c.get('factionId', 0),
                        'level': c.get('maxLevel') or c.get('minLevel') or 1, 'respawn_time_ms': RESPAWN_MS,
                        'quest_id': qid, 'role': 'activate',
                        'basis': ('objective %d QuestDirection %d entry at the captured %d with checklist index %d%s'
                                  % (o['ID'], o['questDirectionId'], held, idx,
                                     '' if cid in ids else
                                     ' (reward pane TargetGroup %d)' % o['targetGroupIdRewardPane'])),
                        'provenance': 'derived',
                    })
    # Units of a checklist at every place its quest's direction lists (POINTS_OF_DIRECTION), or one unit for each
    # place (UNITS_OF_DIRECTION).
    of_direction = [(oid, qid, lambda _, cids=cids: cids, why, 'derived')
                    for oid, (qid, cids, why) in POINTS_OF_DIRECTION.items()]
    of_direction += [(oid, qid, lambda idx, each=each: [each[idx]], why, 'reference')
                     for oid, (qid, each, why) in UNITS_OF_DIRECTION.items()]
    for oid, qid, units_at, why, provenance in sorted(of_direction, key=lambda d: d[0]):
        d = directions[objectives[oid]['questDirectionId']]
        entries_of = [d.get('questDirectionEntryId%02d' % i, 0) for i in range(16)]
        locs = [wl[direction_entries[e]['worldLocation2Id']] for e in entries_of if e in direction_entries]
        if oid in UNITS_OF_DIRECTION and len(locs) != len(UNITS_OF_DIRECTION[oid][1]):
            sys.exit('UNITS_OF_DIRECTION: objective %d has %d places' % (oid, len(locs)))
        for idx, w in enumerate(locs):
            for cid in units_at(idx):
                c = creatures[cid]
                on_checklist_units.append({
                    'world_id': w['worldId'], 'creature_id': cid, 'entity_type': entity_type(c),
                    'quest_checklist_idx': idx,
                    'position': [round(w['position%d' % i] + (POINTED_DOWN.get(cid, 0.0) if i == 1 else 0.0), 3)
                                 for i in range(3)],
                    'rotation': [0.0, round(-math.pi / 2, 6) if cid in POINTED_DOWN else 0.0, 0.0],
                    'area_id': w.get('worldZoneId', 0), 'display_info': display_info(cid),
                    'faction1': c.get('factionId', 0), 'faction2': c.get('factionId', 0),
                    'level': c.get('maxLevel') or c.get('minLevel') or 1,
                    'respawn_time_ms': DIRECTION_RESPAWN_MS.get(cid, RESPAWN_MS),
                    'quest_id': qid, 'role': 'activate',
                    'basis': 'objective %d QuestDirection %d entry %d of %d (WorldLocation2 %d): %s'
                             % (oid, d['ID'], idx + 1, len(locs), w['ID'], why),
                    'provenance': provenance,
                })
                if (w['worldId'], cid, qid) in KEEP_HEIGHT:
                    on_checklist_units[-1]['keep_height'] = True
    replaced = {(e['world_id'], e['creature_id']) for e in on_checklist_units}
    out = [e for e in out if (e['world_id'], e['creature_id']) not in replaced] + on_checklist_units
    unplaced = [u for u in unplaced if u.get('creature_id') not in {cid for _, cid in replaced}]

    # An objective's unit that designed_scenery.json already places for the same quest and world is not placed again by a
    # guess (the Leg Bone display 53703 of 9129 stands in the museum from designed_scenery.json; the rule's copy stood 1.3 km
    # away beside its giver). Receivers are left alone: a hand-in may have a copy at each of its locations.
    with open(DATA + 'designed_scenery.json') as f:
        scenery = {(s['world_id'], s['creature_id'], s.get('quest_id')) for s in json.load(f)['spawns'] if s['role'] == 'activate'}
    # The watch script spawns its own actor. A permanent activation stand-in made bystanders see a
    # parked Crimson Siege Tank alongside the moving one (4762, This Little Land of Mines). The same for
    # a protect escort's walker and the units its walker digs up: they appear only while the escort runs,
    # so a standing copy of one on the objective's marker would be a unit that "simply lies there"
    # (Truffle Sniffer 5064, report 2869: the six Tundra Truffles 20356 and the walker 20357 stood on
    # WorldLocation2 40901 while nothing dug anything up).
    scenery.update((r['world_id'], r['creature_id'], r['quest_id']) for r in escort_routes
                   if (r['kind'] == 'watch' and (r.get('spline_ids') or r.get('points')))
                   or r.get('attackers') or r.get('truffles'))
    scenery.update((r['world_id'], r['truffles']['creature_id'], r['quest_id']) for r in escort_routes
                   if (r.get('truffles') or {}).get('creature_id'))
    # The groomsmen of Where Have All the Groomsmen Gone? (5539, GitHub #2905) and the snoglug on the first of them are
    # each player's own ("Personal" in their descriptions): the quest's script (BezgelorWorld.Scripts.LoppGroomsmen)
    # spawns them. A standing copy for everyone could be talked to beside them and would never run off.
    scenery.update((51, cid, 5539) for cid in (24119, 24120, 24121, 24122, 24218, 25644))
    out = [e for e in out if not (e['role'] == 'activate' and (e['world_id'], e['creature_id'], e['quest_id']) in scenery)]

    # A point unit that stands in a designed scenery unit of its quest takes that unit's hit radius (`hit_radius`, read
    # by Spell.Unit in place of the model's). The Murgh huts of Storm the Gates (4670, objective 6540): each script
    # unit 17333 (model 2049, hitRadius 0) stands in a hut 17332 (model 3073, hitRadius 8) that designed_scenery.json
    # places on it. A player aims the Rocket Barrage (36177, a 5 m circle) at the hut they see: a shot 6 m from the
    # middle set the hut alight and missed the unit that counts (client test, 1.2.4: "I got 25% but then can't get
    # further"). Designed: a shot that hits the hut hits what it stands for.
    def model_hit_radius(cid):
        c = creatures.get(cid) or {}
        m = model_info.get(c.get('creature2ModelInfoId') or 0)
        return None if m is None else (m.get('hitRadius') or 0.0) * (c.get('modelScale') or 1.0)

    model_info = {m['ID']: m for m in load('Creature2ModelInfo.json')}
    with open(DATA + 'designed_scenery.json') as f:
        props = [s for s in json.load(f)['spawns'] if s.get('quest_id')]
    for e in out:
        if model_hit_radius(e['creature_id']) != 0.0:
            continue
        sizes = [model_hit_radius(s['creature_id']) or 0.0 for s in props
                 if s['world_id'] == e['world_id'] and s['quest_id'] == e['quest_id']
                 and math.dist(s['position'], e['position']) <= 0.5]
        if sizes and max(sizes) > 0.0:
            e['hit_radius'] = max(sizes)

    # Scenery of the client's own map that counts as its quest's target: objective -> (creature, hit radius, what it is,
    # [(map prop id, position)]). The huts players see in Mudraker Roost (Storm the Gates 4670, objective 6540 "Use the
    # rockets to destroy murgh huts in Mudraker Roost", GitHub #1735) are props of the map, PRP_Hut_MurgHutSmall_000, the
    # model of the quest's own hut 17332: ten stand inside the objective's area (WorldLocation2 12818, radius 170), 69 m
    # and more from its marker, where the four script units 17333 stand, and a rocket at one counted nothing. Each gets a
    # script unit 17333 with the hut's hit radius (Creature2DisplayInfo 23634, 8 m). No 17332 goes with it: the map draws
    # the hut, and 17333 is drawn with Art/NPC/InvisibleMan. Any four of the fourteen do the objective. That the map's
    # huts count is our choice; which huts counted in retail is not in the data. The positions are the PROp records of
    # Map/Eastern's area files (tools/research/npe/prop_bindings.py, area_records). A hut's origin is up to 4.6 m under
    # the slope it is sunk into, so its unit stands on the terrain there, where a rocket lands.
    MAP_PROP_TARGETS = {
        6540: (17333, 8.0, 'a Murgh hut of the map (PRP_Hut_MurgHutSmall_000)', [
            (44678, (6353.160, -917.618, -2599.077)),
            (44679, (6372.202, -921.135, -2601.104)),
            (44641, (6352.072, -923.257, -2587.075)),
            (49123, (6439.105, -890.580, -2725.419)),
            (45474, (6365.981, -891.679, -2804.773)),
            (44911, (6318.499, -927.186, -2521.316)),
            (49971, (6426.744, -891.125, -2785.640)),
            (44987, (6378.763, -891.164, -2816.269)),
            (44914, (6320.055, -924.935, -2509.365)),
            (44889, (6423.756, -928.320, -2527.521)),
        ]),
    }
    for oid, (cid, radius, what, props_of) in sorted(MAP_PROP_TARGETS.items()):
        qid, o = next((qid, o) for qid, q in quests.items() for o in quest_objectives(q) if o['ID'] == oid)
        m = objective_markers(o)[0]
        for prop, pos in props_of:
            ground = ground_height(m['worldId'], pos[0], pos[2])
            pos = pos if ground is None else (pos[0], ground, pos[2])
            if place(m['worldId'], cid, pos, m.get('worldZoneId', 0), qid, 'activate',
                     'objective %d: on map prop %d, %s inside the area of WorldLocation2 %d; that it counts is our choice, '
                     'not retail data: guess' % (oid, prop, what, m['ID']), RESPAWN_MS, repeat=True):
                out[-1]['hit_radius'] = radius

    # Our own citizens come last: no rule finds them standing.
    streets = [(s['position'], s['area_id']) for z in world_zone_spawns() if z['world_id'] == CITIZENS_WORLD
               for s in z['creature_spawns'] if s.get('area_id')]
    for role, where, cid, x, y, z, yaw, display, outfit, level in CITIZENS:
        area = min(streets, key=lambda a: math.dist(a[0], (x, y, z)))[1]
        what = 'strolls' if role == 'citizen' else 'stands in a talk'
        if not place(CITIZENS_WORLD, cid, (x, y, z), area, 0, role,
                     'a citizen who %s, at %s: our own design, not retail\'s, no capture or table has anybody there '
                     '(tools/designed_spawns/citizens.py); the look is one of this creature captured in Thayd: guess' % (what, where),
                     0, repeat=True):
            sys.exit('CITIZENS: creature %d at %s stands on another unit' % (cid, (x, y, z)))
        out[-1].update(rotation=[yaw, 0.0, 0.0], faced=True, display_info=display, outfit_info=outfit, level=level)

    # The relic displays (#1544). A "Relic Quest End" unit (Creature2, "... - Relic Quest End Qnnnn - ...") is the object a
    # relic stands as in the museum once its quest is handed in. It is shown by its own quest gate
    # (prerequisiteIdVisibility, a quest state, applied by the server to designed spawns: Zone.VisibilityGates.gate/1), but
    # no capture or table places it: 16 of them, none spawned. The rule stands each on its quest's pedestal (the activate
    # unit of the quest's "Relic Quest Obj" objective), where the pedestal stands, the displayed unit in place of it.
    # Whether retail's display stands in place is unconfirmed (its completion marker is the hand-in NPC's spot).
    # Behind the switch museum_displays. The pedestal has no gate of its own, so it is not hidden after the turn-in.
    def relic_quest(desc, tag):
        m = re.search(r' Q(\d{4})\b', desc or '')
        return int(m.group(1)) if m and tag in (desc or '') else None

    def quest_only_gate(pid, depth=3):
        p = prerequisites.get(pid or 0)
        if not p or depth < 0:
            return False
        for i in range(3):
            t, o = p.get('prerequisiteTypeId%d' % i, 0), p.get('objectId%d' % i, 0)
            if t == 0:
                continue
            if t == 11:
                if not quest_only_gate(o, depth - 1):
                    return False
            elif t not in (6, 68, 43, 22, 23, 33, 34, 35, 36):
                return False
        return True

    def gate_names(pid, qid, depth=3):
        # The gate names quest `qid` as a quest state (6), an objective state (43) or an objective (68, objectId the quest).
        p = prerequisites.get(pid or 0)
        if not p or depth < 0:
            return False
        for i in range(3):
            t, o = p.get('prerequisiteTypeId%d' % i, 0), p.get('objectId%d' % i, 0)
            if t in (6, 43, 68) and o == qid:
                return True
            if t == 11 and gate_names(o, qid, depth - 1):
                return True
        return False

    scenery_spawns = json.load(open(DATA + 'designed_scenery.json'))['spawns']
    captured_spawns = [(z['world_id'], s['position'], s.get('area_id', 0), s['creature_id'])
                       for z in world_zone_spawns()
                       for kind in ('creature_spawns', 'object_spawns', 'resource_spawns') for s in z.get(kind, [])]
    for cid in sorted(creatures):
        c = creatures[cid]
        desc = c.get('description') or ''
        if 'Relic Quest End' not in desc:
            continue
        qid = relic_quest(desc, 'Relic Quest End')
        q = quests.get(qid) if qid else None
        pedestals = [o['data'] for o in (quest_objectives(q) if q else [])
                     if o.get('type') in ACTIVATE + ACTIVATE_GROUP and o.get('data') in creatures
                     and relic_quest(creatures[o['data']].get('description'), 'Relic Quest Obj') == qid]
        gate = c.get('prerequisiteIdVisibility') or 0
        if q is None or len(pedestals) != 1 or not gate_names(gate, qid) or not quest_only_gate(gate):
            unplaced.append({'creature_id': cid, 'role': 'display', 'quest_id': qid or 0,
                             'reason': 'relic display: no quest-gated pedestal for it (%d pedestal objectives, gate %s)'
                                       % (len(pedestals), gate)})
            continue
        pid = pedestals[0]
        # The pedestal's position: a placed unit of this rule set, a designed scenery unit, or the capture.
        cands = [(e['world_id'], e['position'], e['area_id'], 'designed')
                 for e in out if e['creature_id'] == pid and e['quest_id'] == qid]
        cands += [(s['world_id'], s['position'], s.get('area_id', 0), 'designed_scenery.json')
                  for s in scenery_spawns if s['creature_id'] == pid and s.get('quest_id') == qid and s.get('role') == 'activate']
        cands += [(w, p, a, 'captured') for w, p, a, cid2 in captured_spawns if cid2 == pid]
        spots = []
        for w, p, a, src in cands:
            if not any(w == w2 and math.dist(p, p2) < 1.0 for w2, p2, _, _ in spots):
                spots.append((w, p, a, src))
        if len(spots) != 1:
            unplaced.append({'creature_id': cid, 'role': 'display', 'quest_id': qid,
                             'reason': 'relic display: pedestal %d of quest %d has %d positions, not 1' % (pid, qid, len(spots))})
            continue
        world, pos, zone, src = spots[0]
        if any(e['world_id'] == world and e['creature_id'] == cid and e['quest_id'] == qid for e in out):
            continue
        # The relic faces as the marker on its pedestal does (#3225): the eight captured pedestals of Thayd (world 51)
        # all stand turned as the WorldLocation2 they are on, and nothing else says how the relic lay.
        near = [(math.hypot(w['position0'] - pos[0], w['position2'] - pos[2]), w['ID']) for w in wl.values()
                if w['worldId'] == world and math.hypot(w['position0'] - pos[0], w['position2'] - pos[2]) < 1.5]
        if not near:
            unplaced.append({'creature_id': cid, 'role': 'display', 'quest_id': qid,
                             'reason': 'relic display: no marker on pedestal %d of quest %d to face as' % (pid, qid)})
            continue
        marker = wl[min(near)[1]]
        yaw = 2 * math.atan2(marker['facing1'], marker['facing3'])
        facing = [round(math.atan2(math.sin(yaw), math.cos(yaw)), 6) + 0.0, 0.0, 0.0]
        # So does the pedestal under it, where these rules place it (Illium).
        for e in out:
            if e['world_id'] == world and e['creature_id'] == pid and not any(e['rotation']):
                e['rotation'] = facing
        out.append({
            'world_id': world, 'creature_id': cid, 'entity_type': entity_type(c), 'position': [round(v, 3) for v in pos],
            'rotation': facing, 'area_id': zone, 'display_info': display_info(cid),
            'faction1': c.get('factionId', 0), 'faction2': c.get('factionId', 0),
            'level': c.get('maxLevel') or c.get('minLevel') or 1, 'respawn_time_ms': RESPAWN_MS, 'quest_id': qid,
            'role': 'display', 'switch': 'museum_displays',
            'basis': ("relic display of quest %d, shown once it is handed in (prerequisiteIdVisibility %d): stands in place on "
                      "its pedestal %d (objective of %d, %s position), facing as the marker there, WorldLocation2 %d; whether "
                      "retail's display stands there is unconfirmed, no capture or table places it: guess"
                      % (qid, gate, pid, qid, src, marker['ID'])),
            'provenance': 'guess',
        })

    # Last, so that no rule looks at them. (`twin`: each stands inside its trap.)
    for pos, basis, provenance in TRAPPED_LOPPS:
        place(51, 33141, pos, 1818, 7002, 'display', basis, RESPAWN_MS, repeat=True, provenance=provenance, twin=True)

    # A creature that is its quest's giver and receiver is listed unplaced as a receiver (no receiver
    # location) before the giver rule places it at the objective marker: it stands, so it is not unplaced.
    stands = {(e['creature_id'], e['quest_id']) for e in out}
    unplaced = [u for u in unplaced if u['role'] != 'receiver' or (u['creature_id'], u['quest_id']) not in stands]

    for e in out:
        if e['quest_id'] in SWITCHED_QUESTS:
            e['switch'] = SWITCHED_QUESTS[e['quest_id']]
    for qid, (stand, yaws, seen) in SIGHTED_RINGS.items():
        ring = [e for e in out if e['quest_id'] == qid and e['creature_id'] == SIGHTED_QUEST_UNITS[qid][0]]
        mx, mz = (sum(e['position'][k] for e in ring) / len(ring) for k in (0, 2))
        for i, e in enumerate(ring):
            yaw = yaws.get(i, math.atan2(e['position'][0] - mx, e['position'][2] - mz))
            how = 'looks as in the recording, read by eye' if i in yaws else 'looks to the middle of the places'
            e.update(rotation=[round(yaw, 6), 0.0, 0.0], faced=True, stand_state=stand,
                     basis='%s; it lies as in a recording (%s) and %s' % (e['basis'], seen, how))
    face_as_markers(out, wl, creatures)
    out.sort(key=lambda e: (e['world_id'], e['quest_id'], e['creature_id'], e['position']))
    unplaced.sort(key=lambda e: (e['creature_id'], e['role'], e['quest_id']))
    doc = {
        '_comment': ("Designed spawns for quest creatures the NexusForever world data lacks (#102): "
                     "generated by tools/designed_spawns/generate.py, checked in so the placements can be reviewed and edited. "
                     "Every entry is a designed value (docs/design/designed-values.md, 'Designed spawns'): "
                     "its `basis` says what the position comes from."),
        'worlds': sorted(set(WORLDS) | set(s['world_id'] for s in out)), 'max_level': MAX_LEVEL, 'spawns': out,
        'unplaced': unplaced,
    }
    text = json.dumps(doc, indent=1)
    if args.check:
        current = open(args.out).read() if os.path.exists(args.out) else None
        if current != text:
            print('%s is stale: run python3 -I tools/designed_spawns/generate.py' % args.out)
            sys.exit(1)
        print('%s is up to date' % args.out)
        return
    with open(args.out, 'w') as f:
        f.write(text)
    by_quest = collections.Counter(e['quest_id'] for e in out)
    print('%d spawns for %d quests -> %s' % (len(out), len(by_quest), args.out))
    print('%d creatures unplaced' % len(unplaced))
    print(collections.Counter(e['role'] for e in out), collections.Counter(e['basis'].split(':')[-1].strip()[:20] if 'guess' in e['basis'] else 'marker/location' for e in out))


if __name__ == '__main__':
    main()
