#!/usr/bin/env python3
"""Quest abilities a zone calls for (`apps/bezgelor_data/priv/data/quest_zone_abilities.json`).

Some objectives are done with a spell the player is never given by any table. "Call a Greenbough
Guardian in Point Firestorm to destroy Firestorm Flingatron catapults" (Greenbough Guardian 6672,
QuestObjective 10392) is an Unknown10 objective on the Firestorm Flingatrons (30840): units with
nothing to press, cast at or fight. Retail's text: "He asks that you use a spirit stone near the
flingatrons" (the quest pushes the virtual item 942 "Spirit Stone", "Calls a Greenbough guardian to
your aid."). The spell is Spell4 34493 "Call of the Guardian" ("Q6672- Summoning Witchgiant": a
2 s cast whose only effect is a RavelSignal, a server script), with a player tooltip ("Calls a
Greenbough Guardian to destroy Dominion Catapults") and the cast prerequisite 22289 InSubZone 2840
Point Firestorm ("You must be near a Catapult in Point Firestorm"), the WorldZone of the objective's
map marker (WorldLocation2 23816). No item, unit, objective, action bar set or other spell names it.

The rule (derived; docs/design/designed-values.md, "Quest abilities"): a Spell4 is the ability of a
quest's objective when

  * its description names the quest ("Q6672 ..."), the designers' tag for a quest's spells;
  * the player sees it: it has an action bar tooltip;
  * no client table grants it: no Item2 ItemSpecial casts it, no Creature2 has it as an activate
    spell, no SpellSuccess objective names it, no ActionBarShortcutSet holds it, no AddSpell or
    Proxy effect of another spell reaches it;
  * all its effects are RavelSignals (0x51): what it does is the server's script;
  * its cast prerequisite (`prerequisiteIdCasterCast`) has an InSubZone (26) condition on the
    WorldZone of one of the objective's map markers (or a zone that holds it).

A second rule links a spell to the SucceedCSI objectives it is cast at. "Create a projection of the
Dominion Corporal" (Dominion Reserves 6440, QuestObjectives 9915-9917) is a SucceedCSI (12) on units
that have no activate spell (a right-click on them does nothing: BezgelorWorld.Quest.ClientActivation),
and the only way to act on them is Spell4 19649 "Target Projection Creator" ("Q6440_Create Projection",
tooltip, no table grants it). Its Spell4Base `targetGroupIdCastGroup` is TargetGroup 3243, the three
creatures of the three objectives. The rule: a quest-tagged, tooltip-bearing, ungranted Spell4 whose
cast group holds the creatures of a SucceedCSI objective of that quest (the objective's own
`targetGroupIdRewardPane` group, or its `data` creature) is the ability of that objective; the reach
is the spell's `targetMaxRange` (the client lets the player target a unit that far away). 6440's own spell is
no longer linked: the probe's bar holds it (`VEHICLE_BARS`).

A third rule links a spell to the ActivateTargetGroup objective whose TargetGroup is its cast group.
"Round up some Rowsdowers" (Rowsdower at Stake 7000, QuestObjective 12751) is ActivateTargetGroup
(23) on TargetGroup 4015: Rowsdower 32882, the scan rowsdowers 33411 and 45892, none with an
activate spell, and the quest's Rowsdower 33385, whose activation the client offers only to the
Dominion (prerequisiteIdAnimState 18, BaseFaction 166) while every holder of the quest is an Exile.
Spell4 36312 "Q7000 - Rowsdower Roundup" (tooltip "Round up a rowsdower.", 2 s, 15 m, an Activate
effect on its target) has Spell4Base `targetGroupIdCastGroup` 4015, the objective's own group, and
no table grants it. The rule: a quest-tagged, tooltip-bearing, ungranted Spell4 whose cast group is
the `data` TargetGroup of an ActivateTargetGroup objective of that quest is that objective's
ability, whether or not a member of the group can also be pressed (the designers made the spell for
the group); the reach is the spell's `targetMaxRange`. It finds this one link in all quests.

A fourth rule links a spell to the units its sibling Proxy flies at. "Kick Ball at Stormseeker Totem"
(Hearts To Grow 6594, QuestObjectives 10326, 10259, 10547, 10549: ActivateEntity, data 0, the
TargetGroups of the Darkwood Festers, the Stormseeker Totem, the Primal Water Vessel and the Elder
Brood-Mother) names units with nothing to press: the totem has no activate spell. The quest's spells
are Spell4 34698 "Kick Ball - Q6594 - ..." (tooltip "Kick the Ball!", only a RavelSignal, no cast
prerequisite, granted by no table) and Spell4 34445 "Kick Ball Proxy - Q6594 - ..." (no tooltip, a
missile, targetMaxRange 20 m), whose Spell4Base `targetGroupIdAoeGroup` is TargetGroup 3498: the
Broodlings, the Brood-Mother, the vessel, the Festers and the totem. Retail's script fired the Proxy
at a unit of that group near the player. The rule: a tooltip-bearing, ungranted Spell4 tagged with a
quest anywhere in its description ("... - Q6594 - ...") whose effects are all RavelSignals, with a
sibling spell of the same tag and no tooltip whose AoE group holds the creatures of one of that
quest's objectives (its own TargetGroup's, or its `data` creature), is the ability of that objective;
the reach is the sibling's targetMaxRange. The units are only aimed at, not used up
(`spends_unit: false`): the server leaves them in the player's view. Neither of the two spells draws a
ball: 34698 has no visual, and the Proxy's missile (Spell4ClientMissile 4422) has no model. The quest's
Spell4 35778 "Q6594 - Ball Missile - Player - ..." does: the caster plays Default_Throw (Spell4Visual
12332) and a blue pearl flies from it to the spell's primary target (Spell4ClientMissile 4430,
targetFlags 2). `shown_spell4_id` names it: the sibling with no tooltip, tagged with the quest and named
"... Missile - Player", whose missile has a model and flies to the primary target.

A fifth rule links a spell whose RavelSignals each wait on the caster standing near a place. "Dig at
the ..." steps of Sylvan Test of Spirit (7023, QuestObjectives 12826-12828) are SucceedCSI on the Dig
Spots 33216, 33224 and 33225, none with an activate spell. Spell4 38040 "Q7023 Dig" (tooltip, a 5 s
cast) sits only in ActionBarShortcutSet 333, the bar of the quest's Spirit Vind disguise (36424,
which no table casts: `BezgelorWorld.Quest.StepForms` puts the player in it). Its four effects are RavelSignals behind caster
prerequisites of type 16 (the caster's distance to a WorldLocation2): "within 5 m of" 25525, 25526,
25527 (the Dig Spots' places) and "beyond 5 m of all three". The rule: a quest-tagged,
tooltip-bearing Spell4 granted by no table but an action bar set, whose effects are all RavelSignals
and at least one of them waits on a "within N m of a WorldLocation2" prerequisite, is the ability
of each SucceedCSI objective of that quest whose unit has no activate spell; the reach is the
largest such N.

A sixth rule links a spell with an Activate effect to the SucceedCSI objectives on its quest's unit.
"Use the Cosmoling Cryoflash to freeze Cosmolings running around" (Cosmoling Chaser 6410, and the
repeatable copies 6532, 9652, 9653: SucceedCSI on Cosmoling 28530, no activate spell) is done with
Spell4 33426 "Q6410 - Cosmoling Cryoflash - ..." (tooltip, granted by no table, no cast group), whose
effects are an Activate on its target, a Fluff and a DespawnUnit: the unit is activated and leaves.
The rule: a quest-tagged, tooltip-bearing, ungranted Spell4 with an Activate (0x07) effect is the
ability of every SucceedCSI objective whose `data` creature has no activate spell and is the `data`
of a SucceedCSI objective of the tagged quest (so the copies of a repeatable quest share it); when
the spell has a cast group, the creature must be in it. The reach is the spell's targetMaxRange. It
finds Cosmoling Chaser, Cosmotail on the Rocks (Q6250), Call Out the Code (Q8170, "Inspire with
the Code") and the Confusion Ray of Q6948 (Captain Haku, First Mate Or'tham, Bosun Gaman).

A seventh rule links a grenade: a spell that despawns a unit of a KillCreature objective's group. "Use
deletion grenades on $m(creature=50558), then kill the resulting $m(creature=50557) in the Conduit"
(System Sweep 8582, objective 15351: KillCreature on Twitchy Surgeling 50557, TargetGroup 7728 = 50558
and 50557) is done with Spell4 43117 "Q8582 - Deletion Grenade" (tooltip, granted by no table, a
DespawnUnit (0x61) with a Fluff and a RavelSignal). The worm leaves, and the kill of the surgeling
counts. The rule: a quest-tagged, tooltip-bearing, ungranted Spell4 whose effects are a DespawnUnit and
only DespawnUnits, Fluffs and RavelSignals, and a KillCreature objective of the same quest whose `data`
creature is a member of its TargetGroup with every other member a unit with no activate spell, is the
ability of that objective. The units are those other members (`targets`, the creatures the cast is
for); the reach is the spell's targetMaxRange (25 m for 43117); the cast uses its unit up. The 50557
spawns stay as the designed spawns place them.

Beside these, a device a player uses where they stand: no unit is its target, it works on those round the
player. "Destroy ICI Surveillance Units near the Last Man Standing", "... the Chronicle House" and "... Tragg's
Gambling Den" (Bug Sweep 5074, QuestObjectives 7272, 7491 and 7492: ActivateEntity with no `data`) name units with
nothing to press. Spell4 28343 "Q5074/Q5075 - Covert-A-Tron Detection Device - ..." (tooltip "Detecting covert
agents!", 1 s, granted by no table) works round its caster (Spell4TargetMechanics targetType 2) and has no cast group; its Spell4Base `targetGroupIdAoeGroup` is TargetGroup 2266, the
three creatures of the three objectives and the hidden saboteur of Spy Hunter (5075), and its
`worldZoneIdZoneRequired` is Thermock Hold. The rule: a tooltip-bearing, ungranted Spell4 with a quest's tag
anywhere in its description, that mechanic, no cast group and only RavelSignals, Fluffs and Proxies for effects, whose required
zone holds a map marker of an ActivateEntity objective of that quest with no `data`, and whose AoE group holds
every creature of the objective's TargetGroup, none with an activate spell, is the ability of that objective. The
reach is the maxRange of the spell's Spell4AoeTargetConstraints. It finds these three links and no other. (The kill
step of 5075 is no ability's step: the device only brings the saboteur out; `BezgelorWorld.Quest.Abilities`.)

An eighth rule takes the spell an ActivateEntity objective names. "Shout at Tempest Refuge Citizens to
warn them" (Evacuate Tempest Refuge 5207, QuestObjective 7562: ActivateEntity, count 5, TargetGroup 7619 =
the citizens 21039, 21041 and 21053, none with an activate spell) has `data` 28755, no creature: Spell4
28755 "Q5207 - Shout Evacuation Orders", whose only effect is a RavelSignal and which no table grants.
The rule: an ActivateEntity objective whose `data` is a Spell4 tagged with the objective's own quest,
granted by no table, whose effects are all RavelSignals, and whose TargetGroup holds creatures none of
which has an activate spell, has that spell as its ability. The reach is the spell's targetMaxRange (none
for 28755: the server's default applies). It finds 5207 and Burn the Brides (7411, 13777: Spell4 39937
"Q7411 - Incinerate Corpse"). The tooltip is not asked for: the objective names the spell itself.

A ninth rule links a spell cast at the units of an ActivateEntity objective that names no unit
of its own. "Use the Aurin Frost Melter to thaw frozen animals" (Thawing Out the Wildlife 5061,
QuestObjective 7231) is ActivateEntity (5) with no `data` on TargetGroup 4127: the Warm-Weather
Jabbit, Pumera, Girrok and Razortail (19950, 19968-19970). Spell4 28356 "Aurin Frost Melter Q5061
Q5062 - ..." (tooltip "Aurin magic that melts the ice in mere seconds.", a 4 s cast, 10 m, one
RavelSignal) is granted by no table, and its Spell4Base `targetGroupIdCastGroup` is TargetGroup 2023,
the same four creatures. The rule: a tooltip-bearing, ungranted Spell4 tagged with a quest anywhere in
its description (one or more "Q5061" words), whose effects are all RavelSignals and which has no cast
prerequisite, is the ability of each ActivateEntity objective with no `data` of a tagged quest whose
TargetGroup's creatures are all in the spell's cast group; the reach is the spell's targetMaxRange.
It also finds "Shock the Plumclaw Prowlers" (A Shocking Solution 5924, QuestObjective 8920) with
Spell4 31756 "Q5924 - Shock Collar". Units the player can fight (Creature2 `flags` without bit 0: the
Prowlers, not the frozen animals) stay in view after the use (`spends_unit` false): one may be fighting the
player, and the Prowlers are the units of the quest's second step as well. A spell with a cast prerequisite is
left out: Throw Splorg Bait (36683, Raving Ravenok 6597) waits on one and its step is a capture and a return, not a
cast.

The server then puts it on the quest tracker for that objective while the objective is unfinished,
as for SpellSuccess objectives (`BezgelorWorld.Quest.Abilities`); what a cast does is designed there.

A tenth rule links the button of the suit the quest's first step puts on. "Equip the
$(creature=70902) in Illium's Parade Grounds" (Snowblower Stoppage 10034, QuestObjective 19131,
SucceedCSI) is a Snowblower Power Suit whose activate spell 80397 shows an ActionBarSet (an
ActionBarSet effect, dataBits00 the set); that bar's Static Charge (Spell4 80406, one button later)
is what the quest's next step counts: "Use Static Charges to jumpstart the stalled Snowblowers"
(19132, Unknown10, count 6, TargetGroup 12985 = the Winterfest Snowblower 70903, which has no
activate spell of its own). The rule: a spell of a bar shown by the activate spell of a unit an
objective of the quest names, whose effects are RavelSignals and Fluffs only, whose tag names the
quest, granted by no table but a bar, and aimed at a target (targetFlags 2 or 4), is the ability of
every other unit step of that quest whose units have no activate spell. The reach is the spell's
targetMaxRange when it has one; Static Charge has none (its min and max range are 0), so the
server's default applies.

A further rule links the tool of a step whose units the player can fight. "Implant Tracking Chips on Dusktail Harts
and Dusktail Grazers" (Conservation Efforts 5881, QuestObjective 8855) is an ActivateEntity objective on animals
with nothing to press; its tool, Spell4 31721 "Q5881 - Tracking Chip Implantation" (tooltip "Places a Tracking Chip
in the target."), is granted by no table, and killing the animals counted instead (GitHub #923). The rule: a Spell4
with the quest's tag anywhere in its description or a QuestAdvanceObjective effect for the quest, granted by no
table (a bar of buttons is one), not marked deprecated or post-launch, not for a dead target, without a cast
prerequisite other than InSubZone, whose required zone (Spell4Base `worldZoneIdZoneRequired`) holds a map marker of
the step, and whose cast group (or, for a spell without one, its area's group) holds a creature of the step's
TargetGroup that has no activate spell and that the client lets anybody attack (Creature2 `flags` without bit 0). Of
several such spells the ones with a tooltip are taken, and a step with more than one left gets none. A step the
client's text gives another way is left out by hand (`OTHER_WAY`, with the reason), and one VirtualCollect step
whose text names its tool is taken in by hand (`NAMED_TOOL`). The reach is the spell's targetMaxRange, for a spell
cast at one unit plus 3 m (ours): the client measures from one hit circle to the other, the server from centre to
centre. The use does not take the unit away (`spends_unit` false: it may be fighting the player); a DespawnUnit row of
the spell's own does, for every player, after its delay (6710, 7925, 8000). A spell for an area counts
every unit it reaches (`every_unit`). A spell that also advances the step itself (a QuestAdvanceObjective effect,
its own or of a spell it proxies) names the step (`advances_step`), and only the units count. The server counts no
kill for a step with a tool of this file, with two exceptions: a tool for a dead target (`dead_target`: Incinerate
Corpse 39937, Burn the Brides 7411), which has to be killed first, and one the client casts only at a target whose
health is low enough (`target_health`, percent: Hotfix 28447, Control, Halt, Defeat 5041), whom a strong player kills
before the tool can be used.

An eleventh rule is the third for a spell whose cast group is not the objective's own TargetGroup but a
second row that holds the same creatures. "Freeze Spybots and Beacons in Ghostpyre Plains" (Frozen Assets
7081 Dominion, 7082 Exile, QuestObjectives 12978 and 12979: ActivateTargetGroup on TargetGroups 4064 and
4065) names units with nothing to press; "use a squirt gun to douse the spy gear in water", says the quest.
Spell4 38083 "dominion water spout - q7081 - hcon" and 38065 "exile water spot - q7082 - hcon" (tooltip
"Spray equipment with water to freeze it.", 3 s, 10 m) are granted by no table, and their cast groups are
TargetGroups 4067 and 4066, the same creatures. The rule: a tooltip-bearing, ungranted Spell4 with a quest's
tag anywhere in its description, in either case ("... - q7081 - ..."), whose cast group holds every creature
of the TargetGroup an ActivateTargetGroup objective of that quest names, none of them with an activate spell,
is the ability of that objective; the reach is the spell's targetMaxRange. A spell that asks for a dead target
(its Spell4Conditions on the target, bit 1) is left out: the server looks for a living unit to use, so the button
would do nothing. That is Quest2 6515 (Spell4 33888 "Q6515 - Moodie Device", conditions 16), whose three steps
have the shape of this rule otherwise.

A twelfth rule is the eleventh for ActivateEntity objectives, held to units nothing else can be cast at. "Refuel
Captive Freebots" (Freebot Refuel 8166, QuestObjective 14953) is ActivateEntity on the Captured Freebots 41906: no
activate spell, and Creature2 `flags` bit 0, with which the client refuses every cast at a unit whose spell has no
cast group that holds it (Spell4CastResult 89; `BezgelorData.UnitFlags`). Spell4 42691
"Freebot Refuel - Q8166 - ..." (3 s, 10 m, an Activate on its target), granted by no table, is the one whose cast
group does. The rule: an ungranted Spell4 with a quest's tag anywhere in its description, whose cast group holds
every creature of the TargetGroup of an ActivateEntity objective of that quest (its `data` is not asked: 7942's is
Alyosh, an unrelated creature), each with flags bit 0 and none with an activate spell, and which has a RavelSignal or
an Activate for its target, is the ability of that objective; a spell for a dead target is left out here too. It also
finds "Apply Shock Collars to Prisoners" (Due
Process 5386, Spell4 30042), "Rescue Trapped Researchers" (Researcher Rescue 7881 and Rocket Rescue 7880, Spell4 43968
"Toss Jetpack"), "Spray Primal Ragethorn" (7858 and 7859, Spell4 43886), "Pound some courtesy into Bar Hooligans"
(Last Man Standing 5026, Spell4 29093 "Punch Hooligans"), "Choose to kill the weak Coastal Runt or save it" (Survival
of the Fittest 3295, Spell4 8298 "Club"), and by itself two links the server had by hand (6215 and 7658). A tooltip
is not asked for: the last two quests' spells have none, and with the units' bit 0 no other spell of the tables is
found. Without bit 0 the same shape is a unit the player fights: Conservation Efforts (5881) and others, which the rule
above links. The reach is the spell's targetMaxRange, at least 5 m (ours): the Shock Collar's 1 m
is the client's, from one hit circle to the other, and the server measures from centre to centre. A spell that
advances the objective itself too (42691 has a QuestAdvanceObjective row for 8166) is marked `advances_step`: the
server then counts its unit only.

A thirteenth rule is the third for an area: the spell's area, not its cast, is for the objective's own TargetGroup. "Use
your Focused Totality of Willpower on the Captive Dominion Citizens" (Psychic Rescue in Progress 9063, QuestObjective
16356: ActivateTargetGroup on TargetGroup 8007) and its Exile twin (9122, 16479, TargetGroup 8374) name captives with
nothing to press. Spell4 56427 and 60935 "Focused Totality of Willpower" (tooltip, 1.5 s, 10 m, an Activate on the units
its telegraph takes) are tagged with the quests, granted by no table and have no cast group; their Spell4Bases'
`targetGroupIdAoeGroup` are 8007 and 8374. The rule: a quest-tagged, tooltip-bearing, ungranted Spell4 without a cast
group, with an Activate effect on its telegraph's units (targetFlags 4), whose AoE group is the `data` TargetGroup of an
ActivateTargetGroup objective of that quest, is that objective's ability. It finds these two and no other.

The reach (`radius`, derived): how near one of the objective's units a cast must be. The client's
own check is only the InSubZone prerequisite: the spell targets its caster (Spell4TargetMechanics
1, targetType 0 Self), so its targetMaxRange (5 m for 34493, the value of 16,635 Spell4 rows)
never measures the distance to a unit. What shows the player where to stand is the ring the unit
wears while the objective is open: Creature2 30840 spell4VisualGroupIdAttached 21239 -> Spell4Visual
49510 -> VisualEffect 45913, the model PRP_Quest_SymbolicItems_AOIRing_000.m3 at modelScale 0.5
(under prerequisite 36660, quest 6672 in progress). The ring mesh is 19.9 m in radius (the bounds
of its submeshes in the .m3: x and z within +-19.915), so the ring on the ground is 19.9 x 0.5 x
the visual's and the creature's model scales (1.0) = 9.95 m. An objective whose unit wears no
known ring gets no radius (the server's default applies).

    python3 -I tools/quest_zone_abilities.py [--client-db DIR] [--out FILE] [--check]

`--client-db` defaults to $WILDSTAR_DB, else $XDG_DATA_HOME/bezgelor/client-data/DB. `--check` exits
1 when the committed file would change (2 without the client tables). The file holds ids and the
derived radius only.
"""
import argparse
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'apps', 'bezgelor_data', 'priv', 'data', 'quest_zone_abilities.json')
DATA_HOME = os.path.join(os.environ.get('XDG_DATA_HOME') or os.path.expanduser('~/.local/share'), 'bezgelor')
sys.path.insert(0, os.path.join(ROOT, 'tools', 'tbl_extractor'))

from tbl_extractor import TblExtractor  # noqa: E402

# "Q6672- Summoning Witchgiant", "[TEST] Q123 ...": the quest a spell was made for.
QUEST_TAG = re.compile(r'^\s*Q(\d{3,5})(?!\d)')
# "Kick Ball - Q6594 - Ellevar Tract 1.2 - BB5": the tag between dashes (the fourth rule).
QUEST_TAG_INNER = re.compile(r'\s-\s*Q(\d{3,5})\s*-\s')
# "Q6594 - Ball Missile - Player - Ellevar Tract 1.2 - BB5": the ball the player sends (the fourth rule).
PLAYER_MISSILE = re.compile(r'\bMissile - Player\b')
MISSILE_TO_PRIMARY = 0x2
RAVEL_SIGNAL = 0x51
ACTIVATE = 0x07
DESPAWN_UNIT = 0x61
QUEST_ADVANCE_OBJECTIVE = 0x2A
FLUFF = 0x11
PROXY = 0x1A
# Spell4TargetMechanics targetType of a spell for the units round its caster.
ROUND_THE_CASTER = 2
KILL_CREATURE = 2
# Effects that give a spell to the player or cast it from another: AddSpell, the Proxy family.
GRANTING_EFFECTS = {0x39, 0x13, 0x19, 0x1A, 0x5E, 0x60}
IN_SUB_ZONE = 26
# Prerequisite type 16: the unit's distance to WorldLocation2 `objectId`, compared with `value` (metres).
DISTANCE_TO_LOCATION = 16
LESS_OR_EQUAL = 6
SUCCEED_CSI = 12
ACTIVATE_ENTITY = 5
ACTIVATE_TARGET_GROUP = 23
SPELL_SUCCESS = {11, 13, 35, 36}
# Action bars the server shows on a quest's vehicle (Zone.Mounts, the projectionbots of 6346 and 6440): their spells
# are cast from there, as a recording shows, and need no button on the quest tracker.
VEHICLE_BARS = (265, 271)
# Spell4Effects targetFlags: the cast's primary target, and the units of its telegraph.
AT_TARGET = 0x02 | 0x04
# Spell4Effects targetFlags of a row for the units the spell's telegraph takes, and for no other.
TELEGRAPH_UNITS = 0x04
# The shortest reach the twelfth rule gives (metres; ours, see the docstring).
SHORTEST_REACH = 5.0
OBJECTIVE_KEYS = ['objective0'] + ['objective0%d' % i for i in range(1, 6)]

# Rings the designers drew around a quest unit: the model's radius in metres at scale 1, measured
# from the model's own bounds (in the client's archive): every submesh of AOIRing_000 lies within
# +-19.915 in x and z.
RING_MODELS = {
    'art\\prop\\constructed\\quest\\symbolicitems\\prp_quest_symbolicitems_aoiring_000.m3': 19.9,
}


def load(db, name):
    return TblExtractor(os.path.join(db, name + '.tbl')).extract()


def by_id(rows):
    key = next(iter(rows[0]))
    return {r[key]: r for r in rows}


def granted_spells(db, effects, action_bars=True):
    granted = set()
    for c in load(db, 'Creature2'):
        granted.update(c.get('spell4IdActivate%02d' % i) for i in range(4))
    for s in load(db, 'ItemSpecial'):
        granted.add(s.get('spell4IdOnActivate'))
    for o in load(db, 'QuestObjective'):
        if o['type'] in SPELL_SUCCESS:
            granted.add(o['data'])
    for a in load(db, 'ActionBarShortcutSet') if action_bars else []:
        granted.update(a.get('objectId%02d' % i) for i in range(12))
    for e in effects:
        if e['effectType'] in GRANTING_EFFECTS:
            granted.add(e['dataBits00'])
    granted.discard(0)
    granted.discard(None)
    return granted


def within(zone, root, parents):
    for _ in range(32):
        if zone == root:
            return True
        zone = parents.get(zone, 0)
        if not zone:
            return False
    return False


def ring_radius(creature, groups, visuals, effects):
    """The radius of the ring Creature2 `creature` wears (see the docstring), with how: (m, basis) or None."""
    group = groups.get((creature or {}).get('spell4VisualGroupIdAttached') or 0)
    if not group:
        return None
    for i in range(32):
        visual = visuals.get(group.get('spell4VisualIdVisual%02d' % i) or 0)
        effect = effects.get((visual or {}).get('visualEffectId') or 0)
        model = RING_MODELS.get(((effect or {}).get('modelAssetPath') or '').lower())
        if model:
            scale = effect['modelScale'] * (visual.get('modelScale') or 1.0) * (creature.get('modelScale') or 1.0)
            return round(model * scale, 2), (
                'Creature2 %d wears VisualEffect %d (spell4VisualGroupIdAttached %d, Spell4Visual %d): %s, a %.1f m '
                'ring at scale 1, drawn at %g' % (creature['ID'], effect['ID'], group['ID'], visual['ID'],
                                                   effect['modelAssetPath'].split('\\')[-1], model, scale))
    return None


def group_creatures(groups, group_id):
    """The creatures of TargetGroup `group_id` (type 1 holds Creature2 ids in data0..6)."""
    group = groups.get(group_id or 0)
    if not group or group.get('type') != 1:
        return set()
    return {group['data%d' % i] for i in range(7) if group.get('data%d' % i)}


def cast_group_abilities(spell, base, quest, objectives, groups, with_activate):
    """Ability entries for a spell cast at the units of SucceedCSI objectives (the second rule) or at
    the TargetGroup of an ActivateTargetGroup objective that is its own cast group (the third rule)."""
    cast_group = group_creatures(groups, base.get('targetGroupIdCastGroup'))
    found = []
    for key in OBJECTIVE_KEYS:
        objective = objectives.get(quest[key] or 0)
        if objective and objective['type'] == ACTIVATE_TARGET_GROUP and cast_group and \
                objective['data'] == base['targetGroupIdCastGroup']:
            found.append({
                'quest_id': quest['ID'],
                'objective_id': objective['ID'],
                'spell4_id': spell['ID'],
                'provenance': 'derived',
                'basis': ('Spell4 %d is tagged Q%d, has a player tooltip and is granted by no table; its cast '
                          'group is TargetGroup %d, the group ActivateTargetGroup objective %d names' %
                          (spell['ID'], quest['ID'], base['targetGroupIdCastGroup'], objective['ID'])),
                'radius': float(spell.get('targetMaxRange') or 0) or None,
                'radius_basis': 'Spell4 %d targetMaxRange' % spell['ID'],
            })
            continue
        # The second rule holds only where no unit of the group can be pressed.
        if not objective or objective['type'] != SUCCEED_CSI or cast_group & with_activate:
            continue
        units = group_creatures(groups, objective.get('targetGroupIdRewardPane')) or {objective['data']}
        if units and units <= cast_group:
            found.append({
                'quest_id': quest['ID'],
                'objective_id': objective['ID'],
                'spell4_id': spell['ID'],
                'provenance': 'derived',
                'basis': ('Spell4 %d is tagged Q%d, has a player tooltip and is granted by no table; its cast '
                          'group (TargetGroup %d) holds the creatures of SucceedCSI objective %d, which have no '
                          'activate spell' % (spell['ID'], quest['ID'], base['targetGroupIdCastGroup'], objective['ID'])),
                'radius': float(spell.get('targetMaxRange') or 0) or None,
                'radius_basis': 'Spell4 %d targetMaxRange' % spell['ID'],
            })
    return [{k: v for k, v in a.items() if v is not None} for a in found]


def own_area_abilities(spells, bases, effects_of, granted, quests, objectives):
    """Ability entries for a spell whose area is for the TargetGroup of an ActivateTargetGroup objective (the
    thirteenth rule)."""
    found = []
    for spell in spells:
        quest = quests.get(quest_tag(spell))
        base = bases.get(spell.get('spell4BaseIdBaseSpell') or 0) or {}
        group = base.get('targetGroupIdAoeGroup')
        if (not quest or not group or base.get('targetGroupIdCastGroup') or spell['ID'] in granted
                or not spell.get('localizedTextIdActionBarTooltip')
                or not any(e['effectType'] == ACTIVATE and e.get('targetFlags') == TELEGRAPH_UNITS
                           for e in effects_of.get(spell['ID'], []))):
            continue
        for key in OBJECTIVE_KEYS:
            objective = objectives.get(quest[key] or 0)
            if objective and objective['type'] == ACTIVATE_TARGET_GROUP and objective['data'] == group:
                found.append({
                    'quest_id': quest['ID'],
                    'objective_id': objective['ID'],
                    'spell4_id': spell['ID'],
                    'provenance': 'derived',
                    'basis': ('Spell4 %d is tagged Q%d, has a player tooltip, is granted by no table and has no cast '
                              'group; the Activate effect of its telegraph is for its AoE group, TargetGroup %d, the '
                              'group ActivateTargetGroup objective %d names' %
                              (spell['ID'], quest['ID'], group, objective['ID'])),
                    'radius': float(spell.get('targetMaxRange') or 0) or None,
                    'radius_basis': 'Spell4 %d targetMaxRange' % spell['ID'],
                })
    return [{k: v for k, v in a.items() if v is not None} for a in found]


def quest_tag(spell):
    """The quest a spell is tagged with, at the start or between dashes, or None."""
    description = spell.get('description') or ''
    m = QUEST_TAG.match(description) or QUEST_TAG_INNER.search(description)
    return int(m.group(1)) if m else None


def shown_missile(siblings, missiles):
    """The spell among a quest's that shows the player sending a missile to a unit (the fourth rule), or None."""
    for spell in siblings:
        missile = missiles.get(spell.get('spell4ClientMissileId00') or 0) or {}
        if (PLAYER_MISSILE.search(spell.get('description') or '') and not spell.get('localizedTextIdActionBarTooltip')
                and missile.get('modelPath') and missile.get('targetFlags', 0) & MISSILE_TO_PRIMARY):
            return spell['ID']
    return None


def proxy_group_abilities(spells, bases, effects_of, granted, quests, objectives, groups, missiles):
    """Ability entries for a spell whose sibling Proxy flies at an objective's units (the fourth rule)."""
    tagged = {}
    for spell in spells:
        quest_id = quest_tag(spell)
        if quest_id in quests:
            tagged.setdefault(quest_id, []).append(spell)
    found = []
    for quest_id, siblings in sorted(tagged.items()):
        quest = quests[quest_id]
        shown = shown_missile(siblings, missiles)
        for spell in siblings:
            own = effects_of.get(spell['ID'], [])
            base = bases.get(spell.get('spell4BaseIdBaseSpell') or 0) or {}
            if (not spell.get('localizedTextIdActionBarTooltip') or spell['ID'] in granted or not own
                    or any(e['effectType'] != RAVEL_SIGNAL for e in own) or spell.get('prerequisiteIdCasterCast')
                    or base.get('targetGroupIdCastGroup')):
                continue
            for proxy in siblings:
                proxy_base = bases.get(proxy.get('spell4BaseIdBaseSpell') or 0) or {}
                aoe = group_creatures(groups, proxy_base.get('targetGroupIdAoeGroup'))
                if proxy is spell or proxy.get('localizedTextIdActionBarTooltip') or not aoe:
                    continue
                for key in OBJECTIVE_KEYS:
                    objective = objectives.get(quest[key] or 0)
                    if not objective:
                        continue
                    units = (group_creatures(groups, objective.get('targetGroupIdRewardPane'))
                             or ({objective['data']} if objective['data'] else set()))
                    if units and units <= aoe:
                        found.append({
                            'quest_id': quest_id,
                            'objective_id': objective['ID'],
                            'spell4_id': spell['ID'],
                            'provenance': 'derived',
                            'basis': ('Spell4 %d is tagged Q%d, has a player tooltip, is granted by no table and only '
                                      'sends RavelSignals; its sibling Spell4 %d (Q%d, no tooltip) aims at '
                                      'TargetGroup %d, which holds the units of objective %d'
                                      % (spell['ID'], quest_id, proxy['ID'], quest_id,
                                         proxy_base['targetGroupIdAoeGroup'], objective['ID'])),
                            'radius': float(proxy.get('targetMaxRange') or 0) or None,
                            'radius_basis': 'Spell4 %d targetMaxRange' % proxy['ID'],
                            'spends_unit': False,
                            'shown_spell4_id': shown,
                        })
    return [{k: v for k, v in a.items() if v is not None} for a in found]


def place_gated_abilities(spells, effects_of, granted, granted_off_bar, quests, objectives, prerequisites,
                          with_activate):
    """Ability entries for a spell whose RavelSignals wait on the caster being near a place (the fifth rule)."""
    found = []
    for spell in spells:
        m = QUEST_TAG.match(spell.get('description') or '')
        quest = quests.get(int(m.group(1))) if m else None
        own = effects_of.get(spell['ID'], [])
        # Granted by an action bar set and by nothing else.
        if (not quest or not spell.get('localizedTextIdActionBarTooltip') or spell['ID'] not in granted
                or spell['ID'] in granted_off_bar or not own
                or any(e['effectType'] != RAVEL_SIGNAL for e in own)):
            continue
        reaches = []
        for e in own:
            prerequisite = prerequisites.get(e.get('prerequisiteIdCasterApply') or 0) or {}
            reaches.extend(prerequisite['value%d' % i] for i in range(3)
                           if prerequisite.get('prerequisiteTypeId%d' % i) == DISTANCE_TO_LOCATION
                           and prerequisite.get('prerequisiteComparisonId%d' % i) == LESS_OR_EQUAL
                           and prerequisite.get('value%d' % i))
        if not reaches:
            continue
        for key in OBJECTIVE_KEYS:
            objective = objectives.get(quest[key] or 0)
            if not objective or objective['type'] != SUCCEED_CSI or not objective['data'] \
                    or objective['data'] in with_activate:
                continue
            found.append({
                'quest_id': quest['ID'],
                'objective_id': objective['ID'],
                'spell4_id': spell['ID'],
                'provenance': 'derived',
                'basis': ('Spell4 %d is tagged Q%d, has a player tooltip, is granted only by an action bar set and '
                          'only sends RavelSignals, behind caster prerequisites "within %g m of" a WorldLocation2 '
                          '(type 16); SucceedCSI objective %d\'s unit has no activate spell'
                          % (spell['ID'], quest['ID'], max(reaches), objective['ID'])),
                'radius': float(max(reaches)),
                'radius_basis': 'the largest "within" distance of Spell4 %d\'s RavelSignal prerequisites' % spell['ID'],
            })
    return found


def activate_effect_abilities(spells, bases, effects_of, granted, quests, objectives, groups, with_activate):
    """Ability entries for a spell whose Activate effect lands on its quest's SucceedCSI unit (the sixth rule)."""
    owner = {}
    for quest in quests.values():
        for key in OBJECTIVE_KEYS:
            if quest.get(key):
                owner.setdefault(quest[key], quest['ID'])
    csi_by_creature = {}
    for objective in objectives.values():
        if objective['type'] == SUCCEED_CSI and objective['data'] and objective['ID'] in owner:
            csi_by_creature.setdefault(objective['data'], []).append(objective)
    found = []
    for spell in spells:
        quest_id = quest_tag(spell)
        if quest_id not in quests or not spell.get('localizedTextIdActionBarTooltip') or spell['ID'] in granted:
            continue
        if not any(e['effectType'] == ACTIVATE for e in effects_of.get(spell['ID'], [])):
            continue
        base = bases.get(spell.get('spell4BaseIdBaseSpell') or 0) or {}
        cast_group = group_creatures(groups, base.get('targetGroupIdCastGroup'))
        quest = quests[quest_id]
        own = {objectives[quest[k]]['data'] for k in OBJECTIVE_KEYS
               if quest.get(k) in objectives and objectives[quest[k]]['type'] == SUCCEED_CSI}
        for creature in sorted(c for c in own if c and c not in with_activate and (not cast_group or c in cast_group)):
            for objective in csi_by_creature.get(creature, []):
                found.append({
                    'quest_id': owner[objective['ID']],
                    'objective_id': objective['ID'],
                    'spell4_id': spell['ID'],
                    'provenance': 'derived',
                    'basis': ('Spell4 %d is tagged Q%d, has a player tooltip, is granted by no table and has an '
                              'Activate effect; SucceedCSI objective %d names Creature2 %d, which has no activate '
                              'spell and is the unit of Q%d\'s own SucceedCSI objective'
                              % (spell['ID'], quest_id, objective['ID'], creature, quest_id)),
                    'radius': float(spell.get('targetMaxRange') or 0) or None,
                    'radius_basis': 'Spell4 %d targetMaxRange' % spell['ID'],
                })
    return [{k: v for k, v in a.items() if v is not None} for a in found]


def despawn_abilities(spells, bases, effects_of, granted, quests, objectives, groups, with_activate):
    """Ability entries for a spell that despawns the units of its cast group, a KillCreature objective's
    other units (the seventh rule)."""
    found = []
    for spell in spells:
        quest_id = quest_tag(spell)
        if quest_id not in quests or not spell.get('localizedTextIdActionBarTooltip') or spell['ID'] in granted:
            continue
        own = effects_of.get(spell['ID'], [])
        if (not any(e['effectType'] == DESPAWN_UNIT for e in own)
                or any(e['effectType'] not in (DESPAWN_UNIT, FLUFF, RAVEL_SIGNAL) for e in own)):
            continue
        base = bases.get(spell.get('spell4BaseIdBaseSpell') or 0) or {}
        cast = group_creatures(groups, base.get('targetGroupIdCastGroup'))
        if not cast or cast & with_activate:
            continue
        quest = quests[quest_id]
        for key in OBJECTIVE_KEYS:
            objective = objectives.get(quest[key] or 0)
            if not objective or objective['type'] != KILL_CREATURE or not objective['data']:
                continue
            units = group_creatures(groups, objective.get('targetGroupIdRewardPane'))
            # The cast's units are the group's other members: the kill counts the surgeling that the
            # grenade's worm turns into, not the worm itself.
            if objective['data'] not in units or not cast <= units or objective['data'] in cast:
                continue
            targets = sorted(cast)
            found.append({
                'quest_id': quest_id,
                'objective_id': objective['ID'],
                'spell4_id': spell['ID'],
                'provenance': 'derived',
                'basis': ('Spell4 %d is tagged Q%d, has a player tooltip, is granted by no table and only despawns '
                          'units (DespawnUnit, Fluff, RavelSignal). Its cast group (TargetGroup %d) holds %s; '
                          'KillCreature objective %d counts Creature2 %d of TargetGroup %d, the same group, and '
                          'the cast units have no activate spell' % (
                              spell['ID'], quest_id, base['targetGroupIdCastGroup'],
                              ', '.join('Creature2 %d' % t for t in targets), objective['ID'],
                              objective['data'], objective['targetGroupIdRewardPane'])),
                'radius': float(spell.get('targetMaxRange') or 0) or None,
                'radius_basis': 'Spell4 %d targetMaxRange' % spell['ID'],
                'targets': targets,
            })
    return [{k: v for k, v in a.items() if v is not None} for a in found]


def round_the_player_abilities(spells, bases, effects_of, granted, quests, objectives, groups, with_activate, constraints,
                               mechanics, locations, parents):
    """Ability entries for a device used where the player stands, on the units round them (the rule after the
    seventh)."""
    found = []
    for spell in spells:
        base = bases.get(spell.get('spell4BaseIdBaseSpell') or 0) or {}
        area_group = group_creatures(groups, base.get('targetGroupIdAoeGroup'))
        zone = base.get('worldZoneIdZoneRequired')
        kinds = {e['effectType'] for e in effects_of.get(spell['ID'], [])}
        mechanic = mechanics.get(base.get('spell4TargetMechanicId') or 0) or {}
        if (not area_group or not zone or mechanic.get('targetType') != ROUND_THE_CASTER
                or base.get('targetGroupIdCastGroup') or spell['ID'] in granted
                or not spell.get('localizedTextIdActionBarTooltip')
                or RAVEL_SIGNAL not in kinds or kinds - {RAVEL_SIGNAL, FLUFF, PROXY}):
            continue
        reach = (constraints.get(spell.get('spell4AoeTargetConstraintsId') or 0) or {}).get('maxRange') or 0
        for quest_id in sorted({int(t) for t in QUEST_TAG_ANY.findall(spell.get('description') or '')} & set(quests)):
            for key in OBJECTIVE_KEYS:
                objective = objectives.get(quests[quest_id][key] or 0)
                if not objective or objective['type'] != ACTIVATE_ENTITY or objective['data'] or not reach:
                    continue
                units = group_creatures(groups, objective.get('targetGroupIdRewardPane'))
                markers = [objective['worldLocationsIdIndicator%02d' % i] for i in range(4)]
                in_zone = any(within(locations[m]['worldZoneId'], zone, parents) for m in markers if m in locations)
                if units and units <= area_group and not units & with_activate and in_zone:
                    found.append({
                        'quest_id': quest_id,
                        'objective_id': objective['ID'],
                        'spell4_id': spell['ID'],
                        'provenance': 'derived',
                        'basis': ('Spell4 %d is tagged Q%d, has a player tooltip, is granted by no table and has no cast '
                                  'group; it works in WorldZone %d, which holds the marker of ActivateEntity objective '
                                  '%d, on its AoE group (TargetGroup %d), which holds that objective\'s creatures '
                                  '(TargetGroup %d), none with an activate spell'
                                  % (spell['ID'], quest_id, zone, objective['ID'], base['targetGroupIdAoeGroup'],
                                     objective['targetGroupIdRewardPane'])),
                        'radius': float(reach),
                        'radius_basis': 'Spell4AoeTargetConstraints %d maxRange' % spell['spell4AoeTargetConstraintsId'],
                    })
    return found


def named_spell_abilities(spells, effects_of, granted, quests, objectives, groups, with_activate):
    """Ability entries for the ungranted spell an ActivateEntity objective names in its `data` (the eighth
    rule)."""
    found = []
    for quest in quests.values():
        for key in OBJECTIVE_KEYS:
            objective = objectives.get(quest[key] or 0)
            if not objective or objective['type'] != ACTIVATE_ENTITY or not objective['data']:
                continue
            spell = spells.get(objective['data'])
            if not spell or quest_tag(spell) != quest['ID'] or spell['ID'] in granted:
                continue
            own = effects_of.get(spell['ID'], [])
            if not own or any(e['effectType'] != RAVEL_SIGNAL for e in own):
                continue
            units = group_creatures(groups, objective.get('targetGroupIdRewardPane'))
            if not units or units & with_activate:
                continue
            found.append({
                'quest_id': quest['ID'],
                'objective_id': objective['ID'],
                'spell4_id': spell['ID'],
                'provenance': 'derived',
                'basis': ('ActivateEntity objective %d names Spell4 %d in its data; the spell is tagged Q%d, is '
                          'granted by no table and only sends RavelSignals; the objective\'s TargetGroup %d '
                          'holds %s, none with an activate spell' % (
                              objective['ID'], spell['ID'], quest['ID'], objective['targetGroupIdRewardPane'],
                              ', '.join('Creature2 %d' % u for u in sorted(units)))),
                'radius': float(spell.get('targetMaxRange') or 0) or None,
                'radius_basis': 'Spell4 %d targetMaxRange' % spell['ID'],
            })
    # Without a range of its own the spell has no reach to name: the server's default applies.
    return [{k: v for k, v in a.items() if v is not None and not (k == 'radius_basis' and a['radius'] is None)}
            for a in found]


# Every quest tag in a description: "Aurin Frost Melter Q5061 Q5062 - ..." (the ninth rule).
QUEST_TAG_ANY = re.compile(r'(?<![A-Za-z0-9])Q(\d{3,5})(?!\d)')
ACTIVATE_ENTITY = 5


def unit_group_abilities(spells, bases, effects_of, granted, quests, objectives, groups, creatures):
    """Ability entries for a spell whose cast group holds the units of an ActivateEntity objective with no
    `data` (the ninth rule)."""
    found = []
    for spell in spells:
        own = effects_of.get(spell['ID'], [])
        base = bases.get(spell.get('spell4BaseIdBaseSpell') or 0) or {}
        cast_group = group_creatures(groups, base.get('targetGroupIdCastGroup'))
        if (not cast_group or not spell.get('localizedTextIdActionBarTooltip') or spell['ID'] in granted
                or not own or any(e['effectType'] != RAVEL_SIGNAL for e in own)
                or spell.get('prerequisiteIdCasterCast')):
            continue
        tags = sorted({int(t) for t in QUEST_TAG_ANY.findall(spell.get('description') or '')} & set(quests))
        for quest_id in tags:
            for key in OBJECTIVE_KEYS:
                objective = objectives.get(quests[quest_id][key] or 0)
                if not objective or objective['type'] != ACTIVATE_ENTITY or objective['data']:
                    continue
                units = group_creatures(groups, objective.get('targetGroupIdRewardPane'))
                if units and units <= cast_group:
                    found.append({
                        'quest_id': quest_id,
                        'objective_id': objective['ID'],
                        'spell4_id': spell['ID'],
                        'provenance': 'derived',
                        'basis': ('Spell4 %d is tagged Q%d, has a player tooltip, is granted by no table and only '
                                  'sends RavelSignals; its cast group (TargetGroup %d) holds the creatures of '
                                  'ActivateEntity objective %d (TargetGroup %d), which names no unit of its own'
                                  % (spell['ID'], quest_id, base['targetGroupIdCastGroup'], objective['ID'],
                                     objective['targetGroupIdRewardPane'])),
                        'radius': float(spell.get('targetMaxRange') or 0) or None,
                        'radius_basis': 'Spell4 %d targetMaxRange' % spell['ID'],
                        # A unit the player can fight stays: it may be fighting, and may be wanted for another step.
                        'spends_unit': False if any(not creatures[u]['flags'] & CAST_GROUP_ONLY for u in units
                                                    if u in creatures) else None,
                    })
    return [{k: v for k, v in a.items() if v is not None} for a in found]


ACTION_BAR_SET = 0x17
# The unit steps a bar's spell can be the ability of: an objective that names units to use.
UNIT_STEPS = {5, 8, 9, 10, 12, 14, 16, 18, 21, 23, 28, 32}


def objective_units(objective, groups, creatures):
    """The creatures an objective names: its TargetGroup's members and its `data` when that is one.

    A `data` that is itself a TargetGroup of creatures names those members and no creature of the
    same id: TargetGroup 12985 and Creature2 12985 are unrelated rows."""
    units = group_creatures(groups, objective.get('targetGroupIdRewardPane'))
    data = objective.get('data') or 0
    members = group_creatures(groups, data)

    if members:
        units |= members
    elif data in creatures:
        units.add(data)

    return units


def units_basis(objective, units, groups):
    """How an objective's units read in a basis: by the TargetGroup one of its columns names, else by
    creature. `data` of a unit step is often its own TargetGroup (19132's is 12985), and that id can
    also be an unrelated Creature2 row, so a bare id would be ambiguous."""
    group = objective.get('targetGroupIdRewardPane') or 0
    creatures = ', '.join('Creature2 %d' % u for u in sorted(units))

    if group and group_creatures(groups, group):
        return 'TargetGroup %d, the units %s' % (group, creatures)

    return creatures


def bars_basis(pairs):
    """The units whose activate spell shows a bar, each once, with the objectives that name it."""
    by_creature = {}
    for objective_id, creature_id in pairs:
        by_creature.setdefault(creature_id, set()).add(objective_id)

    return ['Creature2 %d (objective%s %s)' % (
                creature_id,
                's' if len(objectives) > 1 else '',
                ', '.join(str(o) for o in sorted(objectives)))
            for creature_id, objectives in sorted(by_creature.items())]


def bar_abilities(spells, creatures, effects_of, granted_outside_bars, bars, quests, objectives,
                  groups, with_activate):
    """Ability entries for the button of a bar a quest's own unit puts on (the tenth rule).

    `granted_outside_bars` is every spell a client table grants except action bar sets: the button
    the rule takes is granted by a bar and by no other table."""
    found = []
    for quest_id in sorted(quests):
        quest = quests[quest_id]
        rows = [o for o in (objectives.get(quest[key] or 0) for key in OBJECTIVE_KEYS) if o]
        # The bars the activate spells of the quest's own units show: set => {(objective, unit)}.
        bars_of = {}
        for objective in rows:
            for creature_id in objective_units(objective, groups, creatures):
                creature = creatures.get(creature_id) or {}
                for i in range(4):
                    spell4_id = creature.get('spell4IdActivate%02d' % i) or 0
                    for effect in effects_of.get(spell4_id, []):
                        if effect.get('effectType') == ACTION_BAR_SET:
                            bars_of.setdefault(effect.get('dataBits00'), set()).add(
                                (objective['ID'], creature_id))
        for set_id in sorted(bars_of):
            bar = bars.get(set_id) or {}
            for index in range(12):
                if bar.get('shortcutType%02d' % index) not in (6, 7):
                    continue
                spell4_id = bar.get('objectId%02d' % index) or 0
                own = effects_of.get(spell4_id, [])
                # What the button does is the server's: RavelSignals and Fluffs only, at a target.
                if not own or any(e['effectType'] not in (RAVEL_SIGNAL, FLUFF) for e in own):
                    continue
                if not any(e['effectType'] == RAVEL_SIGNAL and (e.get('targetFlags') or 0) & 0x06
                           for e in own):
                    continue
                if spell4_id in granted_outside_bars:
                    continue
                tags = {int(t) for t in QUEST_TAG_ANY.findall(
                    (spells.get(spell4_id) or {}).get('description') or '')}
                if quest_id not in tags:
                    continue
                for objective in rows:
                    if objective['type'] not in UNIT_STEPS or \
                            objective['ID'] in {o for o, _ in bars_of[set_id]}:
                        continue
                    units = objective_units(objective, groups, creatures)
                    # The step's own units have nothing to press: the bar's button is their way.
                    if not units or units & with_activate:
                        continue
                    found.append({
                        'quest_id': quest_id,
                        'objective_id': objective['ID'],
                        'spell4_id': spell4_id,
                        'provenance': 'derived',
                        'basis': ('Spell4 %d is tagged Q%d, is granted by no client table but the action bar '
                                  'set %d, which the activate spell of %s shows, and only sends RavelSignals '
                                  'and Fluffs; objective %d names %s, none of them with an activate spell' % (
                                      spell4_id, quest_id, set_id,
                                      ' and '.join(bars_basis(bars_of[set_id])),
                                      objective['ID'],
                                      units_basis(objective, units, groups))),
                        'radius': float((spells.get(spell4_id) or {}).get('targetMaxRange') or 0) or None,
                        'radius_basis': 'Spell4 %d targetMaxRange' % spell4_id,
                    })
    return [{k: v for k, v in a.items() if v is not None} for a in found]


# Steps with a tool on units the player can fight (the rule after the tenth).
QUEST_ADVANCE_OBJECTIVE = 0x2A
# Spell4Effects type Proxy: the spell casts Spell4 dataBits00 (a Spell4Base when dataBits08 is 1).
PROXY = 0x1A
NOT_LIVE = re.compile(r'deprecate|postlaunch', re.IGNORECASE)
# Creature2 `flags` bit 0: only a spell whose cast group holds the unit can be cast at it, so nobody fights it.
CAST_GROUP_ONLY = 0x01
# Spell4 `targetBeginInnateRequirement`: health, in percent; the one row here (28447) compares with 9, at most.
HEALTH = 1
# Spell4Conditions bit 0: the target is dead.
DEAD = 0x01
# The client measures a range between hit circles, the server between centres (ours, metres).
HIT_CIRCLES = 3.0

# Steps that find a spell by the rule but are done another way, by the client's own text.
OTHER_WAY = {
    6424: 'Storm the Gates 4670: rockets fired from a mortar, to kill Murgh',
    7977: 'Coming Down Hard 5390: rockets launched from the watchtowers',
    8281: 'Road Kill 5535: zombies run over with a car',
    17733: 'Perpetual Emotion 9267: enrage and kill',
    17793: 'Insult to Injury 9308: insult, then kill',
    17801: 'Sticks and Moonstones 9313: taunt and kill',
    18590: 'Vulcarrion Problems 7184: a rifle, to kill the roan',
    7722: 'You Can Run... 5257: linked in the server (`BezgelorWorld.Quest.ZoneAbilities`)',
    14323: 'Rallying the Troops 7709: linked in the server, with its Exile twin 8035',
}
# "Use the De-Toothing Beam on the Larallen Slanks" (The Tooth that Bites Last 6583): the text names the tool.
NAMED_TOOL = {10479}
# One spell by hand whose rule of the seventh kind only just misses it (the ninth rule): "Finding Frozen Fuzzies"
# (5367, QuestObjective 7854) Spell4 29633 "Whitevale - 2 - Q5367 - Chua Thawing Laser" (4 s, 10 m): the only
# spell tagged with the quest, its rule fails only because of the caster's look (effect 112). The unit is used
# up (Creature2 flags bit 0 is set on all four, so no `spends_unit: false`). The reason is in the hand entry below.
BY_HAND = {
    7854: {
        'quest_id': 5367,
        'objective_id': 7854,
        'spell4_id': 29633,
        'provenance': 'derived',
        'basis': 'Spell4 29633 is tagged Q5367, has a player tooltip, is granted by no table and sends RavelSignals and gives the caster a look (effect 112), which is why the rule does not take it; its cast group holds the creatures of ActivateEntity objective 7854, all with Creature2 flags bit 0 and two of them (22764, 22765) also with the click spell 28305; taken in by hand',
        'radius': 10.0,
        'radius_basis': 'Spell4 29633 targetMaxRange',
    },
}
# A quest tag anywhere in a description, in either case: "dominion water spout - q7081 - hcon" (the eleventh rule).
QUEST_TAG_ANY_CASE = re.compile(QUEST_TAG_ANY.pattern, re.IGNORECASE)


def wants_dead_target(spell, conditions):
    """Does the spell's target have to be dead (Spell4 spell4ConditionsIdTarget)?"""
    row = conditions.get(spell.get('spell4ConditionsIdTarget') or 0) or {}
    return bool((row.get('conditionMask') or 0) & (row.get('conditionValue') or 0) & DEAD)


def nested_creatures(groups, group_id, depth=0):
    """The creatures of a TargetGroup, those of the groups a type 10 or 11 row lists included."""
    group = groups.get(group_id or 0)
    if not group or depth > 4:
        return set()
    ids = [group['data%d' % i] for i in range(7) if group.get('data%d' % i)]
    if group['type'] == 1:
        return set(ids)
    if group['type'] in (10, 11):
        return set().union(*[nested_creatures(groups, i, depth + 1) for i in ids]) if ids else set()
    return set()


def foe_abilities(spells, bases, effects_of, granted, quests, objectives, groups, creatures, with_activate,
                  prerequisites, conditions, locations, parents):
    """Ability entries for the tool of a step whose units the player can fight."""
    tagged = {}
    for spell in spells:
        description = spell.get('description') or ''
        if spell['ID'] in granted or NOT_LIVE.search(description) or wants_dead_target(spell, conditions):
            continue
        cast = prerequisites.get(spell.get('prerequisiteIdCasterCast') or 0) or {}
        if any(cast.get('prerequisiteTypeId%d' % i) not in (None, 0, IN_SUB_ZONE) for i in range(3)):
            continue
        # The quest in its description, or the one a QuestAdvanceObjective effect of its own advances.
        named = {int(t) for t in QUEST_TAG_ANY.findall(description.upper())} | {
            e['dataBits00'] for e in effects_of.get(spell['ID'], []) if e['effectType'] == QUEST_ADVANCE_OBJECTIVE}
        for tag in named & set(quests):
            tagged.setdefault(tag, []).append(spell)
    found = []
    for quest_id, own in sorted(tagged.items()):
        for index, key in enumerate(OBJECTIVE_KEYS):
            objective = objectives.get(quests[quest_id][key] or 0)
            if not objective or objective['ID'] in OTHER_WAY or not (
                    objective['type'] == ACTIVATE_ENTITY or objective['ID'] in NAMED_TOOL):
                continue
            units = {c for c in nested_creatures(groups, objective.get('targetGroupIdRewardPane'))
                     if c in creatures and c not in with_activate and c != objective['data']
                     and not creatures[c]['flags'] & CAST_GROUP_ONLY}
            markers = [locations[w]['worldZoneId'] for w in
                       (objective['worldLocationsIdIndicator%02d' % i] for i in range(4)) if w in locations]
            tools = []
            for spell in own:
                base = bases.get(spell.get('spell4BaseIdBaseSpell') or 0) or {}
                zone = base.get('worldZoneIdZoneRequired') or 0
                if zone and not any(within(m, zone, parents) for m in markers):
                    continue
                aimed = nested_creatures(groups, base.get('targetGroupIdCastGroup'))
                area = nested_creatures(groups, base.get('targetGroupIdAoeGroup'))
                if (aimed or area) & units:
                    tools.append((spell, base, bool(aimed)))
            if len(tools) > 1:
                tools = [t for t in tools if t[0].get('localizedTextIdActionBarTooltip')]
            if len(tools) != 1:
                continue
            spell, base, aimed = tools[0]
            reach = float(spell.get('targetMaxRange') or 0)
            entry = {
                'quest_id': quest_id,
                'objective_id': objective['ID'],
                'spell4_id': spell['ID'],
                'provenance': 'derived',
                'basis': ('Spell4 %d names Q%d and is granted by no table; its %s group (TargetGroup %d) holds '
                          'creatures of objective %d (TargetGroup %d), which can be fought and have no activate spell'
                          % (spell['ID'], quest_id, 'cast' if aimed else 'area',
                             base['targetGroupIdCastGroup' if aimed else 'targetGroupIdAoeGroup'], objective['ID'],
                             objective['targetGroupIdRewardPane'])),
                'radius': reach + (HIT_CIRCLES if aimed else 0.0),
                'radius_basis': 'Spell4 %d targetMaxRange%s' % (
                    spell['ID'], ' plus 3 m (ours) for the two hit circles' if aimed else ''),
                'spends_unit': False,
            }
            if not aimed:
                entry['every_unit'] = True
            own_effects = effects_of.get(spell['ID'], [])
            cast_on = [e['dataBits00'] for e in own_effects if e['effectType'] == PROXY and e.get('dataBits08') != 1]
            advanced = sorted({e.get('dataBits01') or 0 for e in own_effects + [c for i in cast_on
                                                                                 for c in effects_of.get(i, [])]
                               if e['effectType'] == QUEST_ADVANCE_OBJECTIVE and e['dataBits00'] == quest_id})
            # Of this step or of a hidden one that counts the same units (Extinguishing the Embers 6710).
            advanced = [i for i in advanced
                        if (objectives.get(quests[quest_id][OBJECTIVE_KEYS[i]] or 0) or {}).get(
                            'targetGroupIdRewardPane') == objective['targetGroupIdRewardPane']]
            if advanced:
                entry['advances_step'] = advanced[0]
            found.append(entry)
    return found


def same_units_abilities(spells, bases, granted, quests, objectives, groups, with_activate, conditions):
    """Ability entries for a spell whose cast group holds the creatures of an ActivateTargetGroup objective's own
    group, none of which can be pressed (the eleventh rule)."""
    found = []
    for spell in spells:
        base = bases.get(spell.get('spell4BaseIdBaseSpell') or 0) or {}
        cast_group = group_creatures(groups, base.get('targetGroupIdCastGroup'))
        if not cast_group or not spell.get('localizedTextIdActionBarTooltip') or spell['ID'] in granted \
                or wants_dead_target(spell, conditions):
            continue
        tags = {int(t) for t in QUEST_TAG_ANY_CASE.findall(spell.get('description') or '')} & set(quests)
        for quest_id in sorted(tags):
            for key in OBJECTIVE_KEYS:
                objective = objectives.get(quests[quest_id][key] or 0)
                if not objective or objective['type'] != ACTIVATE_TARGET_GROUP:
                    continue
                units = group_creatures(groups, objective['data'])
                if not units or units & with_activate or not units <= cast_group:
                    continue
                found.append({
                    'quest_id': quest_id,
                    'objective_id': objective['ID'],
                    'spell4_id': spell['ID'],
                    'provenance': 'derived',
                    'basis': ('Spell4 %d is tagged Q%d, has a player tooltip and is granted by no table; its cast '
                              'group (TargetGroup %d) holds the creatures of ActivateTargetGroup objective %d '
                              '(TargetGroup %d), none with an activate spell'
                              % (spell['ID'], quest_id, base['targetGroupIdCastGroup'], objective['ID'],
                                 objective['data'])),
                    'radius': float(spell.get('targetMaxRange') or 0) or None,
                    'radius_basis': 'Spell4 %d targetMaxRange' % spell['ID'],
                })
    return [{k: v for k, v in a.items() if v is not None} for a in found]


def only_way_abilities(spells, bases, effects_of, granted, quests, objectives, groups, creatures, with_activate,
                       conditions):
    """Ability entries for a spell whose cast group holds the units of an ActivateEntity objective, units the client
    lets the player neither press nor cast anything else at (the twelfth rule)."""
    found = []
    for spell in spells:
        base = bases.get(spell.get('spell4BaseIdBaseSpell') or 0) or {}
        cast_group = group_creatures(groups, base.get('targetGroupIdCastGroup'))
        own = effects_of.get(spell['ID'], [])
        if not cast_group or spell['ID'] in granted or wants_dead_target(spell, conditions):
            continue
        if not any(e['effectType'] in (RAVEL_SIGNAL, ACTIVATE) and (e.get('targetFlags') or 0) & AT_TARGET
                   for e in own):
            continue
        tags = {int(t) for t in QUEST_TAG_ANY_CASE.findall(spell.get('description') or '')} & set(quests)
        for quest_id in sorted(tags):
            for index, key in enumerate(OBJECTIVE_KEYS):
                objective = objectives.get(quests[quest_id][key] or 0)
                if not objective or objective['type'] != ACTIVATE_ENTITY:
                    continue
                units = group_creatures(groups, objective.get('targetGroupIdRewardPane'))
                if not units or units & with_activate or not units <= cast_group:
                    continue
                if any(not ((creatures.get(u) or {}).get('flags') or 0) & CAST_GROUP_ONLY for u in units):
                    continue
                ability = {
                    'quest_id': quest_id,
                    'objective_id': objective['ID'],
                    'spell4_id': spell['ID'],
                    'provenance': 'derived',
                    'basis': ('Spell4 %d is tagged Q%d and is granted by no table; its cast group '
                              '(TargetGroup %d) holds the creatures of ActivateEntity objective %d '
                              '(TargetGroup %d), none with an activate spell, all with Creature2 flags bit 0 (the '
                              'client refuses any spell without them in its cast group)'
                              % (spell['ID'], quest_id, base['targetGroupIdCastGroup'], objective['ID'],
                                 objective['targetGroupIdRewardPane'])),
                }
                reach = float(spell.get('targetMaxRange') or 0)
                if reach:
                    ability['radius'] = max(reach, SHORTEST_REACH)
                    ability['radius_basis'] = 'Spell4 %d targetMaxRange' % spell['ID']
                    if reach < SHORTEST_REACH:
                        ability['radius_basis'] += ' (%g m), at least %g m (ours)' % (reach, SHORTEST_REACH)
                if any(e['effectType'] == QUEST_ADVANCE_OBJECTIVE and e['dataBits00'] == quest_id
                       and e['dataBits01'] == index for e in own):
                    ability['advances_step'] = index
                found.append(ability)
    return found


def build(db):
    effects = load(db, 'Spell4Effects')
    creatures = by_id(load(db, 'Creature2'))
    visual_groups = by_id(load(db, 'Spell4VisualGroup'))
    visuals = by_id(load(db, 'Spell4Visual'))
    visual_effects = by_id(load(db, 'VisualEffect'))
    effects_of = {}
    for e in effects:
        effects_of.setdefault(e['spellId'], []).append(e)
    granted = granted_spells(db, effects)
    # An action bar set is no player grant for the cast-group rule.
    granted_off_bar = granted_spells(db, effects, action_bars=False)
    bars = by_id(load(db, 'ActionBarShortcutSet'))
    on_vehicle_bars = {bars[b].get('objectId%02d' % i) for b in VEHICLE_BARS for i in range(12)} - {0, None}
    quests = by_id(load(db, 'Quest2'))
    objectives = by_id(load(db, 'QuestObjective'))
    prerequisites = by_id(load(db, 'Prerequisite'))
    locations = by_id(load(db, 'WorldLocation2'))
    parents = {z['ID']: z['parentZoneId'] for z in load(db, 'WorldZone')}
    groups = by_id(load(db, 'TargetGroup'))
    bases = by_id(load(db, 'Spell4Base'))
    with_activate = set()
    for c in creatures.values():
        if any(c.get('spell4IdActivate%02d' % i) for i in range(4)):
            with_activate.add(c['ID'])

    abilities = []
    for spell in load(db, 'Spell4'):
        m = QUEST_TAG.match(spell.get('description') or '')
        quest = quests.get(int(m.group(1))) if m else None
        if not quest or not spell.get('localizedTextIdActionBarTooltip') or spell['ID'] in on_vehicle_bars:
            continue
        base = bases.get(spell.get('spell4BaseIdBaseSpell') or 0) or {}
        if spell['ID'] in (granted_off_bar if base.get('targetGroupIdCastGroup') else granted):
            continue
        if base.get('targetGroupIdCastGroup'):
            abilities.extend(cast_group_abilities(spell, base, quest, objectives, groups, with_activate))
            continue
        own = effects_of.get(spell['ID'], [])
        if not own or any(e['effectType'] != RAVEL_SIGNAL for e in own):
            continue
        prerequisite = prerequisites.get(spell.get('prerequisiteIdCasterCast') or 0) or {}
        zones = [prerequisite['value%d' % i] for i in range(3)
                 if prerequisite.get('prerequisiteTypeId%d' % i) == IN_SUB_ZONE]
        if not zones:
            continue
        for key in OBJECTIVE_KEYS:
            objective = objectives.get(quest[key] or 0)
            if not objective:
                continue
            markers = [objective['worldLocationsIdIndicator%02d' % i] for i in range(4)]
            marker_zones = [locations[w]['worldZoneId'] for w in markers if w in locations]
            hits = sorted({z for z in zones for mz in marker_zones if within(mz, z, parents)})
            if hits:
                ability = {
                    'quest_id': quest['ID'],
                    'objective_id': objective['ID'],
                    'spell4_id': spell['ID'],
                    'provenance': 'derived',
                    'basis': ('Spell4 %d is tagged Q%d, has a player tooltip, is granted by no table and only '
                              'sends RavelSignals; its cast prerequisite %d is InSubZone %s, the WorldZone of '
                              'objective %d\'s map marker' % (spell['ID'], quest['ID'], prerequisite['ID'],
                                                              ', '.join(map(str, hits)), objective['ID'])),
                }
                ring = ring_radius(creatures.get(objective['data']), visual_groups, visuals, visual_effects)
                if ring:
                    ability['radius'] = ring[0]
                    ability['radius_basis'] = ring[1]
                abilities.append(ability)

    linked = {a['objective_id'] for a in abilities}
    abilities.extend(a for a in proxy_group_abilities(load(db, 'Spell4'), bases, effects_of, granted, quests,
                                                      objectives, groups, by_id(load(db, 'Spell4ClientMissile')))
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    abilities.extend(a for a in place_gated_abilities(load(db, 'Spell4'), effects_of, granted, granted_off_bar,
                                                      quests, objectives, prerequisites, with_activate)
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    abilities.extend(a for a in activate_effect_abilities(load(db, 'Spell4'), bases, effects_of, granted, quests,
                                                          objectives, groups, with_activate)
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    abilities.extend(a for a in round_the_player_abilities(load(db, 'Spell4'), bases, effects_of, granted, quests,
                                                           objectives, groups, with_activate,
                                                           by_id(load(db, 'Spell4AoeTargetConstraints')),
                                                           by_id(load(db, 'Spell4TargetMechanics')), locations, parents)
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    abilities.extend(a for a in despawn_abilities(load(db, 'Spell4'), bases, effects_of, granted, quests,
                                                  objectives, groups, with_activate)
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    abilities.extend(a for a in named_spell_abilities(by_id(load(db, 'Spell4')), effects_of, granted, quests,
                                                      objectives, groups, with_activate)
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    abilities.extend(a for a in unit_group_abilities(load(db, 'Spell4'), bases, effects_of, granted, quests,
                                                     objectives, groups, creatures)
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    abilities.extend(a for a in bar_abilities(by_id(load(db, 'Spell4')), creatures, effects_of,
                                              granted_off_bar,
                                              by_id(load(db, 'ActionBarShortcutSet')), quests,
                                              objectives, groups, with_activate)
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    conditions = by_id(load(db, 'Spell4Conditions'))
    spells = by_id(load(db, 'Spell4'))
    abilities.extend(a for a in foe_abilities(spells.values(), bases, effects_of, granted, quests, objectives,
                                              groups, creatures, with_activate, prerequisites, conditions,
                                              locations, parents)
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    abilities.extend(a for a in same_units_abilities(spells.values(), bases, granted, quests, objectives,
                                                     groups, with_activate, conditions)
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    abilities.extend(a for a in only_way_abilities(spells.values(), bases, effects_of, granted, quests, objectives,
                                                   groups, creatures, with_activate,
                                                   conditions)
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    abilities.extend(a for a in own_area_abilities(spells.values(), bases, effects_of, granted, quests, objectives)
                     if a['objective_id'] not in linked)
    linked = {a['objective_id'] for a in abilities}
    abilities.extend(v for k, v in sorted(BY_HAND.items()) if k not in linked)
    for a in abilities:
        if wants_dead_target(spells[a['spell4_id']], conditions):
            a['dead_target'] = True
        # The client refuses the button until the target's health is down to this percentage.
        if spells[a['spell4_id']].get('targetBeginInnateRequirement') == HEALTH:
            a['target_health'] = spells[a['spell4_id']]['targetBeginInnateRequirementValue']
    abilities.sort(key=lambda a: (a['quest_id'], a['objective_id'], a['spell4_id']))
    return {
        '_comment': ('Quest abilities a zone calls for: generated by tools/quest_zone_abilities.py from the '
                     'client tables (the rule is in its docstring). Each entry puts `spell4_id` on the quest '
                     'tracker for `objective_id` while it is unfinished; a cast counts for the nearest of the '
                     'objective\'s units within `radius` metres (the ring that unit wears); what a cast does '
                     'is designed (docs/design/designed-values.md, "Quest abilities").'),
        'abilities': abilities,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--client-db', default=os.environ.get('WILDSTAR_DB') or os.path.join(DATA_HOME, 'client-data', 'DB'))
    parser.add_argument('--out', default=OUT)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()

    if not os.path.exists(os.path.join(args.client_db, 'Spell4.tbl')):
        print('no client tables in %s' % args.client_db, file=sys.stderr)
        sys.exit(2)

    text = json.dumps(build(args.client_db), indent=1) + '\n'
    if args.check:
        current = open(args.out, encoding='utf8').read() if os.path.exists(args.out) else ''
        if current != text:
            print('%s is stale: run tools/quest_zone_abilities.py' % os.path.relpath(args.out, ROOT), file=sys.stderr)
            sys.exit(1)
        return
    with open(args.out, 'w', encoding='utf8') as f:
        f.write(text)
    print('wrote %s' % os.path.relpath(args.out, ROOT))


if __name__ == '__main__':
    main()
