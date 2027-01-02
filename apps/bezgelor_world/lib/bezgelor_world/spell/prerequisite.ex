defmodule BezgelorWorld.Spell.Prerequisite do
  @moduledoc """
  Prerequisite.tbl evaluation for the spell pipeline, ported from NexusForever
  `PrerequisiteManager.Meets`: each entry has up to three conditions (type,
  comparison, objectId, value), combined with AND (flags 0) or OR (flags 1).
  Conditions of type 0 are skipped; unhandled types and comparisons fail, as in
  NexusForever.

  Conditions are checked against a `BezgelorWorld.Spell.Unit` map. Handled types:

    * 4 Faction: the unit's current faction compared with `value`, Equal or NotEqual (client
      0x14049c620, below). Each gathering tool's damage rows name their node this way (the
      Faction2 children of 841 "Harvesting Nodes": 876 mining, 994 farming, 995 tree and 996
      relic node; 29471-29474), so one row lands on a node, not both.

    * 1 Level, 2 Race, 3 Class, 11 OtherPrerequisite, 6 QuestState
      (NexusForever's checks; race, class and the quest log (`:quests`) are on
      the units quest checks build).

    * 214 SpellBaseId - the unit knows the Spell4Base `objectId` (`:abilities`).
    * 221 - the Spell4Base `objectId` is on the unit's Limited Action Set
      (`:action_set`). NexusForever doesn't handle it ("Spell221 ... could be
      SpellBase"). The LAS reading comes from the Warrior auto-attack (Spell4 55543):
      its proxies cast Relentless Strikes if 221 holds for it, else Menacing Strike,
      else a plain strike. Every Warrior knows Relentless Strikes from level 1, so
      a "known" check (that's type 214) would make the other two unreachable.
    * 141 - the unit is in the world of WorldLocation2 `objectId` and nearer to it than its radius (Equal), or in that
      world and not (NotEqual) (client 0x14049e540).
    * 73 Vital - the unit's Vital `objectId` compared with `value` (Rampage:
      Kinetic Energy > 250). NexusForever has the check but disabled until it
      has vitals; this enables it (`BezgelorWorld.Spell.Vital`).
    * 15 UnderSpell - the unit is under (has an active) Spell4 `value`.
      NexusForever doesn't handle it. The unit's `:auras` list the Spell4 ids it is
      under (Relentless Strikes' Kinetic Energy grant is gated on "not under 42908").
      A rider is also under the spell that summoned its ride (`:ride_summon`).
    * 44 InTargetGroup - the unit is (Equal) or is not (NotEqual) in TargetGroup `value`: a
      creature whose Creature2 the group lists (TargetGroup types 1, and 10 and 11 through the
      groups they list; `BezgelorData.Paths.target_group_creatures/1`). The client's check
      (0x14049ee40) looks the group up by `value` and tests the unit with 0x3b4a20; Equal is the
      unit matching. A type 3 group lists factions (the gathering tools' cast targets, 1879
      "mining node or plant"): the unit's own faction is looked up. Tether Mine's trap (SummonTrap `dataBits05` 29445) is set off by no unit of
      the class pets' groups (9019-9024, 10493, 8414). Groups of other types (races, ...) hold
      no unit here.
    * 129 SpellObj - the unit has an active spell (aura) of Spell4Group
      `objectId` (Equal) or none (NotEqual), as the client's check walks the
      unit's spells. A rider also has the spell that summoned its ride (`:ride_summon`): group 638
      holds the hoverboards' summon spells. An owner has the spells that summoned its live pets
      (`:pet_spells`): group 487 holds the Geist's. NexusForever names the type but has no check. Sprint's
      speed modifiers depend on it (group 539, the Sprinter item special).
    * 93 (NexusForever "SpellCondition93", "Spell conditions not met") - the unit has an active
      spell whose Spell4Base.spellClass is `objectId` (Equal) or none (NotEqual). Read from the
      client's tables, not from its function: the five rows hold 36 (BuffDispellable) or 38
      (DebuffDispellable), `value` 0, and sit beside dispels of that same class. They say whether
      the dispel has something to take: Antidote's Focus refund (23731, "Dispelling a debuff"),
      Expulsion's two extra hits (23731 on the Warrior, "cleanse a debuff"; 23732 on the foe,
      "purge a buff"), Dematerialize's 24119, and the allies Antidote, Catharsis and Purify take
      first (43043, 43044). The gates run before the dispel, so they see what is about to go.
    * 130 (NexusForever "Spell130") - the unit has an active spell of Spell4Group `objectId`
      cast by the other unit of the check (Equal) or none (NotEqual). The client (case 130 of
      the switch, 0x1404a2bd8) passes the other unit's id to 0x140469a70, which walks the unit's
      spells (+0x15c8) for one whose caster (+0x154) is that id and that the spell table (vtable
      +0x38) puts in the group; with no other unit, Equal fails and NotEqual holds; `value`
      isn't read. The area spells' preferred targets are the use: Mending Probes 41333's 43686
      is NotEqual group 743, the group of its own HoT 41334 (list 839), so the probes go first to
      allies without this Medic's probes (`Spell.AoeTargets`). The other unit is passed to
      `met?/3`; the unit's spells and their casters are `:aura_casters` (`{spell4_id,
      caster_guid}`).
    * 86 Jump ("Jump requirement not met") - the unit is in a jump (Equal) or not (NotEqual); any other comparison
      is false, `objectId` and `value` are not read. The client tests bit 0x40 of the unit's movement state flags
      (case 0x56 of 0x1404a2100), which its take-off sets; a fall has other bits. The server has the same flags from
      the client's movement packets (`:jump`, `Zone.Jump`). Rows of attacks a jump avoids ask NotEqual (12848):
      Thunderfoot's Seismic Tremor, King Plush's King Crusher. NexusForever names the type and has no check.
    * 28 InCombat - the unit is in combat (Equal) or not (NotEqual), from its
      `:in_combat?` (the zone sets it for players: on a creature's threat
      list). NexusForever has the type but no handler. It gates resource
      builders: Flak Cannon's and Pulse Blast's Volatility (903), Mind Over
      Body's Psi Point (5060), so they build only in combat as in WildStar.
    * 227 EldanAugmentation227 ("Eldan augmentation requirement not met") - the AMP
      (EldanAugmentation id) `objectId` is among the unit's active AMPs (Equal) or is not
      (NotEqual); any other comparison is false. The client's function (case 0xe3 of
      FUN_1404a2100, vtable slot 0x198 -> 0x14049d760) takes the comparison and `objectId`
      (`value` is not read), requires the unit to be the local player and calls
      FUN_1403cdf50(player, objectId, active spec, 0), which scans the active action set's
      list of 16-bit AMP ids for it (and, while an unsaved edit is open, the edit's list):
      found is 1, not found 0; the comparison 1 returns that, 2 its negation, else 0. The
      unit's `:amp_ids` are the active set's committed AMP ids (`Spell.Unit`). The 18 uses
      gate the class abilities of level 16 (SpellLevel prerequisiteId). NexusForever names
      the type and has no check.
    * 5 Reputation - the unit's reputation with Faction2 `objectId` against `value`, any
      comparison, as floats (inline in the client's switch, 0x1404a25aa). Reads `:reputation`.
    * 231 UnlockedAmp, 245 DyeKnown, 275 CostumeUnlocked - the "already have it" gates of
      the AMP, dye and costume items: the AMP is unlocked (`:unlocked_amp_ids`), the
      account knows the DyeColorRamp and meets its prerequisite (`:known_dye_ramps` or the
      account's), the account has unlocked the costume item (`:costume_unlocks` or the
      account's). Players only (clients 0x14049d7b0, 0x1404a1790, 0x1404a17e0).
    * 270 LoyaltyRewards - the account's Cosmic Reward Points (`:cosmic_points`, or the balance of
      account currency 8) compared with `value`: the goods of the Cosmic Rewards tiers, two skies of
      a home among them. Players only.
    * 94 QuestObjective6 (a checklist unit) - the non-player unit's QuestChecklistIdx bit is
      set in objective `value` of quest `objectId` of the player's log (client 0x14049f5b0 ->
      0x140611680; see `Quest.Info.checklist?/1`). Reads the player's `:quests` and the other
      unit's `:quest_checklist_idx` (`met?/3` passes it).
    * 54, 67, 91, 155 (path) - the client's path manager: mission `value` under way (54),
      complete (67), the active path's level (91), mission `objectId`'s GetMissionState
      (155). Only the current episode's missions are known to the client. Reads
      `:path_level` and `:path_missions` (`Zone.PlayerPaths.unit_view/1`).
    * 53 PathEpisode, 61 PathMissionCount (path) - the current path episode is `value`
      (53), and how many missions of episode `objectId` (0: the current one) are complete,
      compared with `value` (61). Reads `:path_episode`, `:path_completed` and
      `:path_faction` (`Zone.PlayerPaths.unit_view/1`).
    * 10, 13, 16, 51, 107, 125, 196, 215 - read in the client with the help of a
      community table of its prerequisite processors: the local player's display gender
      (10), an item equipped (13), the distance to a WorldLocation2 of the unit's world
      (16), how many of an item the player holds (51), the non-player unit's bit in a path
      mission's objective flags (107, the path twin of 94), a challenge on cooldown (125),
      the unit's UnitRace (196) and its shield percentage
      (215). See the clauses for the client addresses.
    * 31 - a creature of a Creature2 id within `value` metres (`:creature_near?`).
    * 110, 220, 201, 123 - a path mission's completed count (110) and objective bit (220),
      a bit of an achievement's data (201), a public event objective's count (123); see the
      clauses for the client addresses.
    * 59 SpellStack - the unit's stack count of the aura Spell4 `objectId`,
      compared with `value`. NexusForever names it Spell59 ("Spell
      requirements not met") with no check. The Medic's Power Charge is the
      evidence chain: Discharge's proxy spell 80382 casts "Power Charge"
      42569 while its stacks are under 2 (prerequisite 33154: 42569, <, 2)
      and casts 80383 - whose VitalModifier grants the Actuator and whose
      SpellForceRemove clears the charges - at exactly 2 (32921: 42569,
      Equal, 2). 592 of the 610 type-59 conditions name a Spell4Aura id.
      The count is `:aura_stacks` (`%{spell4_id => stacks}`, `Spell.Unit`);
      without it, a spell listed in `:auras` counts 1.
    * 280 (NexusForever "Spell280", no check; the client's case has not been read) - as 59. Derived from
      its three rows, each an aura Spell4 in `objectId` and a small count in `value`. Two of them hold the
      Medic's Surgical to every second cast: its counter 79283 is put on at "79283 < 1" (43687) and spent
      for the Empower at "79283 > 0" (43688).
    * 19 TradeSkillProfession ("You must have the correct tradeskill tier") -
      `objectId` is a TradeskillTier row; the unit's tier in that row's
      tradeskill (`:tradeskills`, `%{tradeskill_id => tier}`, 0 without it) is
      compared with the row's tier, as the client does; `value` isn't read (the
      harvest nodes use ">= tier"). NexusForever names the type but has no check.
    * 179 - the unit's Creature2Difficulty id compared with `objectId`
      (NexusForever "Unknown179"). Prerequisites of this type test exactly the
      ids 1-12 of Creature2Difficulty, and they gate creature auto-attack damage
      (e.g. "[AUTO-ATTACK](ct) Yeti": 0.55 scaling below difficulty 6, 0.8
      above 7). Players have no difficulty, so it never holds for them.
    * 115 (NexusForever "Unit") - the unit's UnitProperty2 `objectId` compared with
      its UnitProperty2 `value`. Read from the data, not from the client's code: the
      spell that uses 6411 and 6412 is named "Unit Property Compare Prereq test"
      (Spell4 28339), and the other rows name pairs of ratings, 36 SupportRating
      against 35 AssaultRating in 43986, the prerequisite of Bolster's Psi Point
      ("If your Support Power is greater than your Assault Power").
    * 117 PublicEvent - the public event `objectId` is one the client knows (the
      player is in it: `:public_events`, a set of event ids); NotEqual: it isn't.
      The client's function (WildStar64.exe FUN_1404a0540) looks the event up and
      reads no value; any other comparison is false.
    * 118 PublicEventObjective - the status of the objective `objectId` equals
      (NotEqual: differs from) `value` (0 Inactive, 1 Active, 2 Succeeded,
      3 Failed: the client's PublicEventStatus constants). An objective the
      client doesn't know, or of an event that isn't active, reads as 0
      (FUN_1404a0590). `:public_event_objectives` maps objective id to status
      for the active events the player is in (`Zone.PublicEvents.unit_view/2`);
      a unit without the keys is in no event. The data: 2,392 of 2,422
      conditions name an objective in `objectId`; `value` is 1 in 1,689 rows and
      2 in 658.
    * 120 PublicEventTeam - the player is in the public event `objectId`, the
      event is active, and the team it joined (`:public_event_teams`, event id
      => PublicEventTeam id from its ServerPublicEventStart) is `value`; a
      `value` of 0 asks only for the active event. NotEqual negates; any other
      comparison is false. The client's function (FUN_1404a0760) compares
      `value` with the event object's vtable +0x170, the slot its Lua
      `PublicEvent:GetJoinedTeam` (0x140689f20) returns; the values in the data
      (1, 2, 3, 4, 5, 8, 9) are PublicEventTeam ids (1 Public Team, 4 Exiles,
      5 Dominion, 8 Attacker, 9 Defender). Gargantua's Lethargic (Spell4 82929)
      persists while 38825 holds: event 852 on team 1, in combat.
      119 and 200 are decoded in the registry but stay unhandled: what the
      client's objective objects return for them is not known.
    * 14 ItemOnCharacter ("Inventory requirement not met") - the item `value` is on the
      character (Equal) or is not (NotEqual); any other comparison is false. The
      client's function (WildStar64.exe 0x14049d200, vtable slot 0x128 of the
      manager) calls its inventory's `FUN_1403ac590(inventory, 0x303, item)`, which
      scans the item containers selected by the flags (0x303: the first two
      containers and containers 8 and 9) for the item id and answers a bool, and
      reads `objectId` nowhere (it is 0 in the rows, `value` the item: 81325, 40685,
      ...). NexusForever names it and has no check. The server reads the equipped items
      and the bags (`:items`, or the unit's `:character_id`, whose saved inventory is
      loaded when a condition of this type is evaluated); the bank is not counted.
    * 246 Inventory ("Inventory requirement not met") - as 14, the bank counted too: the
      client's function (0x14049d240, slot 0x130) runs the same scan with the flags 0x707.
      The added flags are the bank (0x4) and the shared realm bank (0x400), which the
      server does not have. All 793 conditions are NotEqual (the player must not hold the
      item already). The server reads the bank from the saved inventory, or a unit's
      `:bank_items`.
    * 22, 23, 33, 34, 35, 36 QuestObjective0 to QuestObjective5 ("Quest objective
      requirements not met") - the progress of objective 0 to 5 of the quest `objectId`,
      compared with `value` by any comparison. The client's function (0x14049f4d0, slot
      0x408, the selector 0 to 5 passed by the switch cases 0x16, 0x17, 0x21-0x24) looks
      the quest up, takes the objective's goal if the quest is Completed (state 3,
      FUN_140551840) and its progress otherwise (FUN_1406113b0), 0 for a quest the
      player does not have, and runs the generic compare. The data agrees: type 23
      has 379 conditions, `value` 0 to 5, 291 of them Equal. Needs the quest log
      (`:quests`).
    * 26 InSubZone ("Incorrect zone") - the player is in WorldZone `value` or in a zone
      inside it (Equal), or is not (NotEqual); `objectId` is 0 in every row. The client's
      function (0x14049e680, slot 0x2a0) calls FUN_1403c92e0(value): true when the current
      zone id (client state +0x74ec) is `value`, else it walks the current WorldZone row's
      parent (field 2, `parentZoneId`) up until it meets `value`. Any other comparison is
      false. The zone is the unit's `:world_zone_id` (ClientZoneChange's zone, set by the zone
      instance); the parent chain is `BezgelorData.Store` `:zones` `parent_zone_id`.
      NexusForever names the type and has no check.
    * 37 RandomPercent ("Random check: Failed") - a roll of 1 to 100 compared with `value`
      (the 117 rows are all comparison 6, "<=": a `value`% chance). The client (case 0x25 of
      the switch) draws a double from its random source, multiplies it by the constant
      -100.0 (0x140b7a280) and compares `1 - (int)` of that, which is 1 to 100, with
      `value`. The roll is `:random_roll` on the unit (tests), else uniform. NexusForever
      names it and has no check.
    * 68 QuestObjective ("Quest objective requirement not met") - objective `value` (an
      index) of the quest `objectId` is complete (Equal) or not (NotEqual); any other
      comparison is false. The client's function (0x14049f460, slot 0x400) looks the quest up
      and asks FUN_1405510d0(quest, index): true for a Completed quest, else the objective's
      bit in the quest's progress record; no quest, or an index past the objectives, is false.
      2,132 conditions, `value` 0 to 5, 1,431 Equal and 701 NotEqual. Needs the quest log
      (`:quests`).
    * 94 QuestChecklistBit - the unit's own bit is set (Equal) or clear (NotEqual) in the
      progress of objective `value` (an index) of the quest `objectId`. The client's function
      (0x14049f5b0) reads the unit's QuestChecklistIdx (+0x35f8, as ServerEntityCreate sent it),
      finds the quest in the player's log (0x140552f50) and tests the bit (0x140551730 ->
      0x140611680: a checklist objective, `progress & (1 << idx)` for `idx` < 32); a quest the
      player does not have, or no unit, reads as clear. Read only with the unit's index on the
      unit (`:checklist_idx`, which `Zone.VisibilityGates` passes); without it the condition is
      unhandled as before, so the type is not in `@handled_types`.
    * 83 Vehicle and 84 Mount ("Vehicle conditions not met", "Mount conditions not met"), only in the one form with
      NotEqual -1 and no object: the player is in no vehicle, and rides no mount (15591, the persistence of the Maintenance
      Probe 35271 among others). Derived from the table; the forms that name a vehicle, and Equal, are unhandled as
      before, so the types are not in `@handled_types`. Reads `:riding`.
    * 102 SpellEffect102 ("Spell effect requirements not met") - the unit has the spell
      effect `objectId` active (Equal) or has not (NotEqual); any other comparison is false.
      The client's function (case 0x66, FUN_1404a4fe0) walks the unit's list at +0x15d0 and
      compares each entry's id (vtable +0x30) with `objectId`; `value` isn't read. The
      ids are Spell4Effects ids, not Spell4 ids: 226 of the 290 distinct `objectId`s are
      Spell4Effects rows, only 34 are Spell4 ids (chance overlap in the low range), and
      where `value` is set it is the effect's own spell (row 5671: objectId 45137, a Spell4Effects
      row of Spell4 27173, `value` 27173). The server reads "the unit is under the effect's
      Spell4" (`:auras`), so an instant effect is never active.
    * 167 LiveEvent167 - the client live event `objectId` is on (Equal) or off (NotEqual), when one of our
      events carries that client id (`BezgelorWorld.LiveEvents`; Winterfest and the SuperMall carry 14).
      The rows that read it for one of ours are 40058 and 40059 (the Winterfest skybox auras 83708 and 83709).
      Other ids stay unhandled. The client's own check fails this type, so the server decides.

    * 27 InTriggerVolume ("You are out of bounds") - the player is in the trigger volume `value` (Equal), or
      is not (NotEqual). The server has no volumes, so it answers for eight alone. Four are read as a zone
      (`@volume_zones`): 8222 and 8457, the boost zones of Snowblower Stoppage in Illium and Thayd, as the zone the
      same rows name beside them, 8011, the bounds of the rowsdower of "Crafty Critter", as Southern Wilderrun,
      and 5467, the jetpack of Mutually Assured Destruction, as the Blasted Fields (a guess).
      7863, the field of a housing challenge, and 7546, the Corrupted Laboratory's, are read as "in a residence"
      (`@volume_worlds`), 7445, in Experiment X-89's room, holds everybody (`@volume_anywhere`), and 8154, the field of "Anti-Primal Antics", as the area of its marker (`@volume_places`).
      Every other volume stays unhandled, and so does the type for `handled?/1`,
      but for the prerequisites of `@checked_in_volume`.

    * 27's other volumes, 160 Challenge160 and 293 Unknown293 stay unhandled (see the
      registry entries): 27's slot in the client's manager is an empty stub that returns 0
      (0x140001ba0) and 224 of the 318 distinct values name no WorldLocation2 row, so there
      is no volume table to test; 160 reads the client's challenge field +0x14 (FUN_14049fbe0),
      the CurrentCount of ServerChallengeUpdate, in 33 rows; 293 reads a player statistic
      array by `objectId` (15 in the one row).
    * 69 ChallengeRequirement and 74 ChallengeLocked - the challenge `objectId` is activated
      (69) or unlocked (74), Equal, or is not, NotEqual (`value` unread): the client's
      challenge fields +0x30 and +0x2c, the Activated and Unlocked bits of ServerChallengeUpdate
      (its handler, 0x14048ded0, copies each entry in packet order). Reads
      `:challenges_activated` and `:challenges_unlocked` (`Zone.PlayerChallenges.unit_view/2`).
    * 4 Faction - the unit's current faction is `value`, Equal or NotEqual (client 0x14049c620,
      the faction object at unit +0x118; BaseFaction 250 reads the one at +0x110).
    * 190 PetFlair - the player has unlocked PetFlair `objectId`, Equal or NotEqual; false for
      any other unit (client 0x1404a14d0). Reads `:pet_flairs` or the character's saved flairs.
    * 40 Health ("Incorrect health") - the unit's health as a percentage of its maximum,
      compared with `value` by any comparison (`objectId` is 0 in all 406 rows). The client's
      function (FUN_1404a4d90, case 0x28 of the switch) calls the unit's vtable slots +0x40
      (health) and +0x48 (maximum health), forms `health * 100.0 / maximum` as a float
      (the constant at 0x140b7a0dc is 100.0) and runs the float compare FUN_1404a2010
      (the same comparison meanings as the integer one). A unit with no maximum has no
      percentage: only NotEqual holds, as a NaN compares. Spell 60902 (Medic Transfusion -
      Transfer) lasts while 24396 holds: health >= 30%. NexusForever names the type
      (`Health`) and has no check.
    * 133 Item2Family, 134 Item2Category and 137 item level (the item's power level)
      on a unit that carries an `:item` - the achievements for salvaging items of
      some family, category and level hold such a prerequisite as their objective.
      NexusForever names none of them.
    * 135 Item2Type of such an `:item`, Equal or NotEqual (the client's function, 0x1404a0d60, knows
      no other comparison) - the Cooking achievements ("Cook 100 Meat Meals") hold one as their
      objective: `objectId` is the Item2Type whose name the achievement gives (285 "Meat Meal").
    * 60 the unit's stacks of the aura Spell4 `objectId` that the other unit (`met?/3`)
      put on it, compared with `value` (stacks < 2, = 2, ...). Only that caster's
      applications count. With no other unit, Equal fails and NotEqual holds.
    * 106 (NexusForever "Unknown106") - the unit is in the party of the other unit (`met?/3`), Equal or
      NotEqual. Derived from the client's tables; its function (0x14049e900) has not been read.
      Prerequisite 14680 is this condition alone and its failure text (349234) is "Your target is not
      in your party"; the traps of Mirage and Rejuvenator name it (40682, 40653) and their tooltips
      say "party member". All ten conditions are Equal. With no other unit it is not decided. Not in
      `@handled_types` (see its clause).
    * 108 PositionalRequirement - where the other unit (`met?/3`) stands round the unit:
      the PositionalRequirement row `objectId` (`angleCenter`, `angleRange`, degrees;
      `flags` bit 0 measures the unit round the other unit instead). The bearing is
      `atan2(ref.x - pos.x, ref.z - pos.z) - ref yaw`; it holds within `angleRange / 2`
      of `angleCenter`. Equal holds inside, NotEqual outside; with no other unit or no
      row, Equal fails and NotEqual holds.
    * 39 IsPlayer ("Incorrect player"), 56 CCState, 77 AnyCCState and 95 Distance, read
      from the client's switch (WildStar64.exe 0x1404a2100). 39 (case 0x27) compares the
      unit's type field (+0x80) with 0x14, the Player entity type (NexusForever
      `EntityType.Player`, 20). 56 (case 0x38) asks whether the unit's slot for CC state
      `value` (+0x2d8 + value * 16, 28 slots) is set: the unit is under that crowd control.
      77 (case 0x4d) asks the same of any of the 28 slots. For the three, Equal is the
      answer, NotEqual its negation, any other comparison false (the shared tail at
      0x1404a22ec); `objectId` is not read. 95 (case 0x5f) takes the squared distance
      between the unit and the other unit (`met?/3`; positions at +0x11e0), truncated to
      an integer, and compares it with `value * value` by any comparison (FUN_1404a2090);
      with no other unit only NotEqual holds. The AMP tooltips agree: No Remorse's "Snared
      Foes" is 56 with `value` 21 (Snare), Entrapment's "Snared or Rooted" 21 or 2 (Root),
      Empowered Attacks' "a Taunted foe" 13; Overpower's "under the effects of any CC" is
      77; Sunder's "on a player" 39; True Sight's "beyond 15m" and "15-25m" are 95 with
      ">= 15" and "< 25".
    * 271 (NexusForever "Unknown271") - the execution the check is for has landed a Multi-Hit on the unit (Equal) or
      has not (NotEqual). Derived: the client leaves the type to the server, and the only rows that name it are the five
      Proxy rows of Target Acquisition's Tiers 4 to 8 (38992), "Landing a Multi-Hit deals an additional ... technology
      damage" (text 491671), which retail logs show once for each foe with a Multi-Hit (docs/design/designed-values.md).
      Reads `:multi_hit_landed?`, which `Spell.Caster` puts on a row's target.
  """

  alias BezgelorCore.EntityId
  alias BezgelorData.Store
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Path.Missions
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Spell.{Auras, Unit, Vital}
  alias BezgelorWorld.Zone.Jump

  require Logger

  @type_level 1
  @type_true_level 177
  @type_item_on_character 14
  @type_inventory 246
  @type_quest_objective_progress [22, 23, 33, 34, 35, 36]
  @type_in_sub_zone 26
  @type_in_trigger_volume 27
  # The trigger volumes read as a WorldZone (designed-values.md, "The boost of Snowblower Stoppage's suits"). The four
  # rows that name 8222 and 8457 (37925, 37943, 39804, 39805) all name the zone beside the volume, with the same
  # comparison: 2194 is Legion's Way in Illium, 2554 Fortune's Ground in Thayd.
  # 8011 bounds the rowsdower of "Crafty Critter" (47578: Prerequisite 36553, and 36447, which nothing names). The speed
  # row of the same spell, and of the quest's other potion, names zone 1405, Southern Wilderrun, for the same purpose.
  # 5467 is where the jetpack of Mutually Assured Destruction (5707, 5727) thrusts (rows 18259 and 18260 of Spell4 44428) and
  # the area of the challenges up the Terraformer (979, 981). No prerequisite row names a zone beside it, and the two
  # challenges are restricted to 143, Central Whitevale, around it: read as 1242, the Blasted Fields, with the two camps at
  # its edge, which are zones inside it (designed-values.md, "Mutually Assured Destruction").
  @volume_zones %{8_222 => 2_194, 8_457 => 2_554, 8_011 => 1_405, 5_467 => 1_242}
  # The one read as a World (designed-values.md, "The Price of Clean Energy"): 7863 is the Containment Field of that
  # housing challenge, which two rows name (35630, 35816), for the Jet Boost of its suit. The residences are one world,
  # and the challenge's script takes the suit off a player who leaves the field
  # (`BezgelorWorld.Scripts.Housing.PriceOfCleanEnergy`).
  # 7546 is the Corrupted Laboratory's: one row names it (32920), for its sky to stay (Spell4 73141) beside the step of
  # its quest, and its script says when the sky comes and goes (`BezgelorWorld.Scripts.Housing.CorruptedLaboratory`).
  @volume_worlds %{7_863 => 1_229, 7_546 => 1_229}
  # The one read as the area of a WorldLocation2 (designed-values.md, "Anti-Primal Antics"): 8154 is the Containment Field of
  # quest 10014 (37497, 37498, the Jet Boost of its suit). 49957 is the marker of the step done in the field, and its radius, 98.7 m,
  # is that of the field's model.
  @volume_places %{8_154 => 49_957}
  # 7445, of the Genetic Archives: one prerequisite names it (30022), on both rows of Experiment X-89's Repugnant Spew,
  # beside "not under the Strain Bomb's throw". Where in the raid it lies is unknown, so everybody counts as in it: it takes
  # nobody out of the stream, and the throw is asked. The prerequisites whose volume is read so count as handled.
  @volume_anywhere 7_445
  @checked_in_volume [30_022]
  @type_random_percent 37
  @type_quest_objective 68
  @type_spell_effect 102
  @type_tradeskill_profession 19
  @type_race 2
  @type_class 3
  @type_quest_state 6
  @type_objective_active 43
  @type_checklist_bit 94
  @type_other_prerequisite 11
  @type_achievement_state 7
  @type_path 52
  @type_world 109
  @type_base_faction 250
  @type_purchased_title 288
  @type_under_spell 15
  @type_under_spell_class 93
  @type_spell_obj 129
  @type_spell_obj_by_other 130
  @type_in_target_group 44
  # Faction2 "Harvesting Nodes", the parent of the node factions.
  @faction_group 3
  @type_in_combat 28
  @type_unknown50 50
  @type_unknown64 64
  @type_script_counter 76
  @type_in_party 106
  @type_unit_property 115
  @type_stealth 116
  @type_public_event 117
  @type_public_event_objective 118
  @type_public_event_team 120
  @type_faction 243
  @type_vital 73
  @type_vital_percent 71
  @type_dead_state 12
  @type_moving 87
  @type_jumping 86
  @type_spell_base_id 214
  @type_action_set_spell_base 221
  @type_creature_difficulty 179
  @type_difficulty 143
  @type_item_family 133
  @type_item_category 134
  @type_item_type 135
  @type_item_level 137
  @type_health 40
  @type_spell_stack 59
  @type_spell_stack_by_other 60
  # Spell280 ("Spell requirements not met", as 59): read as 59 (the moduledoc).
  @type_spell_280 280
  @type_positional 108
  @type_eldan_augmentation 227
  @type_recent_event 92
  @type_is_player 39
  @type_cc_state 56
  @type_any_cc_state 77
  @type_distance 95

  # The client's CC state slots (0x1404a2100 cases 0x38 and 0x4d: 28 of them).
  @cc_state_slots 28
  # NexusForever EntityType.Player, the unit type field the client compares (case 0x27).
  @entity_type_player 20
  @type_has_residence 241
  @type_dueling 204
  @type_is_pet 266
  @type_residence_owner 182
  @type_residence_plug_use 260
  @type_residence_neighbour 186
  @type_scavenger_hunt_unit 171
  @type_current_faction 4
  @type_challenge_activated 69
  @type_challenge_unlocked 74
  @type_pet_flair 190
  @type_reputation 5
  @type_unlocked_amp 231
  @type_dye_known 245
  @type_costume_unlocked 275
  @type_loyalty_rewards 270
  @type_checklist_unit 94
  @type_path_mission_active 54
  @type_path_mission_complete 67
  @type_path_level 91
  @type_path_episode 53
  @type_path_mission_count_in_episode 61
  @type_path_mission_state 155
  @type_vehicle 83
  @type_mount 84
  @type_gender 10
  @type_item_equipped 13
  @type_distance_to_location 16
  @type_in_location 141
  @type_item_quantity 51
  @type_path_checklist_unit 107
  @type_challenge_on_cooldown 125
  @type_unit_race 196
  @type_shield_percent 215
  @type_path_mission_count 110
  @type_path_mission_objective 220
  @type_achievement_objective 201
  @type_public_event_objective_count 123
  @type_creature_within_range 31
  @type_map_type 240
  @type_multi_hit_landed 271
  @type_live_event 167

  # IsCreature (38, "Incorrect creature"): the unit's Creature2 id is (Equal) or is not (NotEqual) `value`.
  # In the data `objectId` is 0 in 1,155 of the type's 1,182 conditions and `value` is a Creature2 id in 1,154;
  # the client's own function (vtable 0x350 -> 0x14049ecc0) reads the id at the start of the unit's creature
  # record (unit +0x18; a player has none and reads 0), Equal or NotEqual, any other comparison false. The type stays out of
  # `@handled_types`: its 919 prerequisites (976 through OtherPrerequisite) are named by 982 damage, proxy and
  # aura rows, 100 AoE target rows and others, and checking them all would change those rows in both directions
  # (the guarded target rows land on everyone now, the rest never). It is checked only for the prerequisites
  # listed here, each with its reason:
  #   * 36882 (68096 or 71209, Super-Invulnotron): the target of Electrical Field 78985's Proxy row, Pillar
  #     Explosion 76981, which despawns the Energized Generator. Unchecked, any unit in the 8 m field set it off
  #     and the generator vanished without dying (bot run D3, vm1 r32c 2026-12-07).
  #   * 17795 and 17796 (44232 or 69107, Rage Logic's Overseerbots): the targets of the two Damage rows of each speeder
  #     weapon (Spell4 43402, 43281, 43766, 43699, 35861). 17796, "no player and no Overseerbot", takes 180% of the
  #     maximum health, 17795 2.5 to 20%. Unchecked, both rows landed on an Overseerbot and one shot destroyed it.
  #   * 26653 (22374, 22373 or 61710, the Murgh of "Storm the Gates" 4670): the target of Rocket Barrage 36177's
  #     damage row 74589, three times the target's maximum health. Unchecked, the quest bike killed any enemy in
  #     Galeras with one shot (GitHub #2820). No other row names it.
  #   * 16168 (33837, 37200 or 56485) and 26327 (56485 or 56575), the Kel Voreth fleas and Bloodspawn, through
  #     26328 / 33535 (OtherPrerequisite): Bone Clamp 40784's rows, 1000% of the target's health for a flea and
  #     20% (normal) / 35% (veteran) for anyone else. Unchecked, the flea row landed on players too and a cage
  #     killed them (a community tester's in-game report).
  #   * 26687, 26688 and 30005, the three kinds of Osun of the housing challenge Tower Defender: the damage rows of
  #     Orbital Strike 45405 and of the tower spells 45452, 45459 and 45460, one share of the target's health for
  #     each kind. Unchecked, every Osun took all three. No other spell's rows name them.
  #   * 43916 (75487), 43918 (75489), 43919 (75498) and 43920 (75496), the Drunkards and Pugilists of "So, Ye Wanna Be a
  #     Pirate": the Disguise rows of their windows' spells 87572 and 87571, one for each side. Unchecked, no look landed
  #     and the robbed Drunkard kept his coat; the recording shows him without it (#2962). No other row names them.
  #     (43919 names the Exile Pugilist's look 75498, not him, 75497: he keeps his gloves, as the recording shows.)
  #   * 20339 (anyone but the Monolith Mauler 48892), 20340 (him alone) and 33930, which both ask for (neither 39644 nor
  #     58620): the damage rows of the Flank Tank's Ring of Fire 41118, 80% of the target's health and 20% for the Mauler,
  #     and Propane Blast 57794's. Unchecked, everybody took both of the Ring's; recordings show one number (#963). No
  #     other row names them.
  #   * 22151 (any unit but 42682, the Repairbot): the Defense rows 133445 and 133446 of the Repairbot's Shield Boost
  #     (55919), for the allies round the bot and not the bot. Unchecked, the rows landed on no one (#2911). Else only
  #     the shield rows of its channel (35658, 55872, 55873, 55876 to 55881) and of 77251 name it.
  #   * 30332 (38851, the Augmented Gronyx): one more damage row of the Eldan Test Lab's Blink Strike 45831, Wave of Light
  #     45857 and Dash Damage 45872, by the user's level and power, beside the shares of health for the holoturrets.
  #     Unchecked, every target took it as well. No other row names it.
  #   * Five creatures' attacks that carry one more damage row for one to three kinds of creature (#2595). Unchecked, a
  #     player took that row on top of the one meant for players:
  #       23680 (53457, the Strain Mauler's Regurgitated Spawn): Gorge 57676, 50 times the target's health.
  #       7233 (the Generator 21642 or the Laser Target 22062, Siege of Tempest Refuge): Battering Ram Bomb 29248,
  #       100,000, and Time Bomb 29218, half the target's health. 18225 (anyone but the Generator) and 28033 (the
  #       defense turrets 21633 or 30746) are the Time Bomb's too: its 3,000, and a SapVital row whose amount the
  #       server does not read, so it takes nothing from anyone.
  #       38311 (Super-Invulnotron's Botherbots 71213 or 68101): Kinetic Lance 82212, twice the target's health. It
  #       stands on a RavelSignal row of the same spell, whose condition is not read and which no script listens for.
  #       14046 (23176, 34264 or 34312, three units of housing): Agitated Fungal Poison 45194, 5% a second. Its
  #       twin 38371 has the same row; nothing casts it yet.
  #     No other row names them. In the world the creatures these rows are for are friends of who casts them, so the
  #     server spares them, as before.
  #   * 13215 (not 28559, an Esper's summoned Warden): the target of the Warden ability, on all nine tiers. The
  #     ability is aimed at the Esper (`Spell.Caster`, target types), so it holds for every player.
  # A creature's damage row that meets a player is held to its creatures without an entry here, and so is
  # a player's damage row that takes a share of its target's maximum health
  # (`names_creatures?/1`, `met_by_creature?/3`; `Spell.Caster`).
  @type_is_creature 38
  # (22204 and 38919: on Blitz's damage and Taunt rows)
  @checked_is_creature [
    36_882,
    26_653,
    16_168,
    26_327,
    26_687,
    26_688,
    30_005,
    22_204,
    38_919,
    43_916,
    43_918,
    43_919,
    43_920,
    20_339,
    20_340,
    33_930,
    22_151,
    23_680,
    7_233,
    18_225,
    28_033,
    38_311,
    14_046,
    17_795,
    17_796,
    30_332,
    13_215
  ]

  # Spell233 (client 0x14049d820) compares the selected rank against the required Spell4's rank.
  # Keep the other, unaudited uses unchanged. 36465 is Feedback's Tier 4 Glance proc gate.
  # 37363 holds Atomize's tier 4 cooldown cut (row 210247 of its Fluff, 54913, cast on each Multi-Hit) to
  # Atomize at that tier (Spell4 59809, rank 5).
  # 31689 holds the Medic's On Start row 210174 to Collider at its eighth tier (Spell4 70963, rank 9).
  # 37389 holds the Medic's On Start row 210374 to Annihilation at its fourth tier (Spell4 60022).
  # 38941 holds Neutralize's tier 4 "Punish resets the cost increase" (row 218741 of its debuff, 58664) to
  # Neutralize at that tier (Spell4 59530, rank 5).
  # The class tier gates of Spell.SpellModification's rows, each "the ability on the bar" (221) and its
  # rank against the ability's own Spell4 of that tier: 28977 Bio Shell tier 5 (55335, also between 30
  # and 70 Volatility), 29841 Ricochet tier 5 (54832, the same), 36657 Pyrokinetic Flame (36821, any
  # rank, with 3 Psi Points), 35940 Mortar Strike tier 5 (55504), 44288 Electro-Drill tier 5 (87986, its
  # Empower reaching Quick Burst and Bio Shell).
  # 36072 is Target Acquisition's tier 9 (54788: "hits up to N foes", the marker's Proxy row 201945 to 69513)
  # and 37033 Atomic Spear's tier 5 (50162: "Each Glance increases damage dealt by the next Atomic Spear", the
  # Proxy row 228532 to its counter 58556), each the ability on the bar and its rank.
  # 44547 is Fusion Probe's tier 9 (88578: Crisis Wave and Flash crit under an active probe, the ForcedAction
  # rows 231975 and 231980 of its marker 88570), the same.
  @type_spell_rank 233
  @checked_spell_rank [
    36_465,
    37_363,
    31_689,
    37_389,
    38_941,
    28_977,
    29_841,
    36_657,
    35_940,
    44_288,
    36_072,
    37_033,
    44_547
  ]

  # Spell191 (191, "Spell requirement not met"): the Spell4 the unit is casting right now (a cast time or a
  # channel; 0 when it casts nothing) equals / differs from `value`. Read from the data: Bosun Octog's Ink
  # Bomb (36613) persists while "191 = 41872", his own "Ink Shield - Dance 2"; Payback (AMP 494) acts on an
  # interrupted cast while "191 = 0" (17704), which holds right after the interrupt. The unit's field is
  # `:casting_spell4_id` (`Spell.Caster.casting_spell4_id/1`); a unit without it casts nothing.
  @type_casting_spell 191

  # InPhase24: the phase of the world the unit is in (`value`). The server runs none (`{:world_phase, ...}`,
  # `Script.Actions`), and what the client compares is unread, so the type stays unhandled but for these:
  #   * 36548 (phase 2 and WorldZone 4427, the Promenade of Light): the target persistence of "Logic Buff" 77359, the
  #     Coherence Fragment a player carries to the rift of the Ward of the Weaver (public event 702). Unhandled, the
  #     buff was gone on the next tick. The phase holds, the zone is still asked. No other row names it.
  @type_in_phase 24
  @checked_in_phase [36_548]
  #   * 542 (phase 1): the rows of Laveka's fight for the Realm of the Dead, which is not built (`RedmoonTerror.Laveka`):
  #     the shared hit of Necrotic Breath 75600, the second hit of the skeletons' strokes 75578 and 75579, the spread of
  #     Soulfire 75574 and the pull of Essence Void 75530. Everyone is in phase 0, so nobody meets it. The rows of phase 0
  #     beside them name 539, which stays unhandled and lands.
  @other_phase [542]

  # SpellEffect103 ("Spell effect requirements not met"): the unit is (Equal) or is not (NotEqual) under
  # Spell4Effects row `objectId` put on it by the other unit. The caster part is derived, not read in the
  # client: 10333 and 37424 pair 103 with type 50 on the same spell, and the client's type 50 compares the
  # aura's caster (0x1404699f0, aura +0x154). Only checked for the prerequisites listed here:
  #   * 37296 (not under 209687), the target of Cheap Shot's proc spell 60887. Its tooltip (526986) says "Can
  #     only occur once per" that effect's 6 s "per target", and the effect raises only its caster's damage.
  @type_spell_effect_by_other 103
  @checked_spell_effect_by_other [37_296]

  # Unknown50 with the caster compared, as the client's type 50 does (0x1404699f0, aura +0x154, the field
  # type 130 reads as the caster): the unit is under Spell4 `value` cast by the other unit. Only for the
  # prerequisites listed here; the other type 50 rows keep the reading below, which ignores the caster:
  #   * 40089 (under 77045), the foe of Annihilation's Tier 8 procs (221408, 221414 of 83745). Its tooltip
  #     (514800) says "foes affected by your" Annihilation, so another Medic's mark does not count.
  #   * 29937–29941 select the rank of the very probe that passed the ownership check (29942)
  #     on Fissure or Collider. A second Medic can have a different rank on the same foe.
  @checked_under_spell_by_other [29_937, 29_938, 29_939, 29_940, 29_941, 40_089]

  # Every type with a rule below (the semantic registry's consumers list,
  # apps/bezgelor_data/priv/semantics/prerequisites.json, names this module for them).
  @handled_types Enum.sort([
                   @type_level,
                   @type_true_level,
                   @type_race,
                   @type_class,
                   @type_quest_state,
                   @type_objective_active,
                   @type_achievement_state,
                   @type_other_prerequisite,
                   @type_under_spell,
                   @type_under_spell_class,
                   @type_spell_obj,
                   @type_spell_obj_by_other,
                   @type_tradeskill_profession,
                   @type_in_target_group,
                   @type_in_combat,
                   @type_unknown50,
                   @type_path,
                   @type_unknown64,
                   @type_vital,
                   @type_vital_percent,
                   @type_dead_state,
                   @type_world,
                   @type_unit_property,
                   @type_stealth,
                   @type_public_event,
                   @type_public_event_objective,
                   @type_public_event_team,
                   @type_item_family,
                   @type_item_category,
                   @type_item_type,
                   @type_item_level,
                   @type_health,
                   @type_creature_difficulty,
                   @type_difficulty,
                   @type_spell_base_id,
                   @type_action_set_spell_base,
                   @type_faction,
                   @type_base_faction,
                   @type_casting_spell,
                   @type_spell_stack,
                   @type_spell_stack_by_other,
                   @type_spell_280,
                   @type_positional,
                   @type_item_on_character,
                   @type_inventory,
                   @type_in_sub_zone,
                   @type_random_percent,
                   @type_quest_objective,
                   @type_spell_effect,
                   @type_eldan_augmentation,
                   @type_recent_event,
                   @type_is_player,
                   @type_cc_state,
                   @type_any_cc_state,
                   @type_distance,
                   @type_has_residence,
                   @type_dueling,
                   @type_is_pet,
                   @type_current_faction,
                   @type_challenge_activated,
                   @type_challenge_unlocked,
                   @type_pet_flair,
                   @type_residence_owner,
                   @type_residence_neighbour,
                   @type_residence_plug_use,
                   @type_scavenger_hunt_unit,
                   @type_reputation,
                   @type_unlocked_amp,
                   @type_dye_known,
                   @type_costume_unlocked,
                   @type_loyalty_rewards,
                   @type_checklist_unit,
                   @type_path_mission_active,
                   @type_path_mission_complete,
                   @type_path_level,
                   @type_path_episode,
                   @type_path_mission_count_in_episode,
                   @type_path_mission_state,
                   @type_gender,
                   @type_item_equipped,
                   @type_distance_to_location,
                   @type_in_location,
                   @type_item_quantity,
                   @type_path_checklist_unit,
                   @type_challenge_on_cooldown,
                   @type_unit_race,
                   @type_shield_percent,
                   @type_path_mission_count,
                   @type_path_mission_objective,
                   @type_achievement_objective,
                   @type_public_event_objective_count,
                   @type_creature_within_range,
                   @type_map_type,
                   @type_jumping,
                   @type_multi_hit_landed
                 ] ++ @type_quest_objective_progress)

  # PrerequisiteComparison as the client's evaluator reads it (WildStar64.exe
  # 1.7.8.16042, FUN_1404a2090 and its float twin FUN_1404a2010, called as
  # compare(comparison, actual, value)): 3 is "greater than" and 4 "greater than
  # or equal", 5 "less than" and 6 "less than or equal". NexusForever's enum
  # names 3 and 4 the other way round, and 5 and 6 likewise; the data agrees
  # with the client (116 level conditions "4, 50" would be unreachable at the
  # level cap read as "> 50"). See apps/bezgelor_data/priv/semantics/prerequisites.json.
  @equal 1
  @not_equal 2
  @greater 3
  @greater_or_equal 4
  @less 5
  @less_or_equal 6

  @eval_and 0
  @eval_or 1

  @doc "The class stance indexes whose prerequisites the player meets at this level."
  @spec stances(non_neg_integer(), pos_integer()) :: [non_neg_integer()]
  def stances(class, level) do
    case Store.get_class(class) do
      {:ok, row} ->
        unit = Unit.player_facts(%{class: class, level: level})

        for i <- 0..2,
            Map.get(row, :"spell4IdInnateAbilityActive0#{i}", 0) > 0 or Map.get(row, :"spell4IdInnateAbilityPassive0#{i}", 0) > 0,
            met?(Map.get(row, :"prerequisiteIdInnateAbility0#{i}", 0), unit),
            do: i

      :error ->
        []
    end
  end

  @doc "Does `unit` meet prerequisite `id`? 0 (no prerequisite) always does."
  @spec met?(non_neg_integer() | nil, map()) :: boolean()
  def met?(id, _unit) when id in [0, nil], do: true

  def met?(id, unit) do
    evaluate(id, unit)
  end

  @doc """
  Does `unit` meet prerequisite `id`, checked against `other` (the caster of the spell the check
  is for)? The types that compare two units (130) read `other`; the rest are as `met?/2`.
  """
  @spec met?(non_neg_integer() | nil, map(), map() | nil) :: boolean()
  def met?(id, unit, %{guid: guid} = other) do
    unit
    |> Map.put(:prerequisite_other, guid)
    |> Map.put(
      :prerequisite_other_unit,
      Map.take(other, [:position, :rotation, :residence_id, :type, :entity_type, :quest_checklist_idx, :difficulty])
    )
    |> then(&met?(id, &1))
  end
  def met?(id, unit, _other), do: met?(id, unit)

  @doc "Is `unit` in WorldZone `zone_id` or in a zone inside it, as InSubZone (26) asks?"
  @spec in_zone?(pos_integer(), map()) :: boolean()
  def in_zone?(zone_id, unit),
    do: condition_met?({@type_in_sub_zone, @equal, 0, zone_id}, unit) == true

  @doc """
  Does every condition of prerequisite `id` have a rule here, through the entries an
  OtherPrerequisite (11) condition names? False for an unknown id. A damage or proxy row's
  target prerequisite is only checked when it does (`Spell.Caster`): those rows landed
  unconditionally before, so a condition with no rule keeps them landing rather than stopping
  them (`met?/2` itself reads such a condition as false).
  """
  @spec handled?(non_neg_integer() | nil) :: boolean()
  def handled?(id), do: handled?(id, 0)

  @doc "Whether every condition of prerequisite `id` counts the stacks of an aura (type 59), and it has one."
  @spec stacks_only?(non_neg_integer()) :: boolean()
  def stacks_only?(id) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        types = for i <- 0..2, type = Map.get(entry, :"prerequisiteTypeId#{i}", 0), type != 0, do: type
        types != [] and Enum.all?(types, &(&1 == @type_spell_stack))

      _ ->
        false
    end
  end

  @doc """
  Is prerequisite `id`, as the target prerequisite of a spell's cast, also checked for a cast no player
  started (a proc's)? Only for those that are the proc's own limit per target (`Spell.Caster`).
  """
  @spec limits_triggered_cast?(non_neg_integer() | nil) :: boolean()
  def limits_triggered_cast?(id), do: id in @checked_spell_effect_by_other

  @doc "Whether a cast check uses only the caster's own auras, combat state or vitals."
  @spec caster_only?(non_neg_integer()) :: boolean()
  def caster_only?(id) do
    # Keep nested and unfamiliar conditions on the two-unit path.
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        Enum.all?(0..2, fn i ->
          Map.get(entry, :"prerequisiteTypeId#{i}", 0) in [
            0,
            @type_under_spell,
            @type_in_combat,
            @type_vital
          ]
        end)

      _ ->
        false
    end
  end

  @doc """
  Does prerequisite `id` have a rule for every condition once IsCreature (38) is read in all of it, also outside
  `@checked_is_creature`? Its answer is `met_by_creature?/3`.
  """
  @spec names_creatures?(non_neg_integer() | nil) :: boolean()
  def names_creatures?(id), do: names_creatures?(id, 0)

  @doc "`met?/3` with every IsCreature (38) condition of `id` read, for a prerequisite `names_creatures?/1` is true for."
  @spec met_by_creature?(non_neg_integer() | nil, map(), map() | nil) :: boolean()
  def met_by_creature?(id, unit, other), do: met?(id, Map.put(unit, :reads_creatures?, true), other)

  defp names_creatures?(id, depth) when is_integer(id) and id > 0 and depth < 8 do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        Enum.all?(0..2, fn i ->
          case Map.get(entry, :"prerequisiteTypeId#{i}", 0) do
            type when type in [0, @type_is_creature] -> true
            @type_other_prerequisite -> names_creatures?(Map.get(entry, :"objectId#{i}", 0), depth + 1)
            type -> type in @handled_types
          end
        end)

      _ ->
        false
    end
  end

  defp names_creatures?(_id, _depth), do: false

  # Nesting is shallow in the data; the depth guard only stops a cycle.
  defp handled?(id, depth) when is_integer(id) and id > 0 and depth < 8 do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        Enum.all?(0..2, fn i ->
          case Map.get(entry, :"prerequisiteTypeId#{i}", 0) do
            0 -> true
            @type_other_prerequisite -> handled?(Map.get(entry, :"objectId#{i}", 0), depth + 1)
            @type_in_trigger_volume -> id in @checked_in_volume
            @type_is_creature -> id in @checked_is_creature
            @type_spell_rank -> id in @checked_spell_rank
            @type_in_phase -> id in @checked_in_phase or id in @other_phase
            @type_spell_effect_by_other -> id in @checked_spell_effect_by_other
            type -> type in @handled_types
          end
        end)

      _ ->
        false
    end
  end

  defp handled?(_id, _depth), do: false

  @doc """
  Does prerequisite `id` ask that its unit is under Spell4 `spell4_id` (type 15, Equal), itself or through the
  entries an OtherPrerequisite (11, Equal) condition names?
  """
  @spec asks_under_spell?(non_neg_integer() | nil, pos_integer()) :: boolean()
  def asks_under_spell?(id, spell4_id), do: asks_under_spell?(id, spell4_id, 0)

  defp asks_under_spell?(id, spell4_id, depth) when is_integer(id) and id > 0 and depth < 8 do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        Enum.any?(0..2, fn i ->
          case {Map.get(entry, :"prerequisiteTypeId#{i}", 0),
                Map.get(entry, :"prerequisiteComparisonId#{i}", 0)} do
            {@type_under_spell, @equal} ->
              Map.get(entry, :"value#{i}", 0) == spell4_id

            {@type_other_prerequisite, @equal} ->
              asks_under_spell?(Map.get(entry, :"objectId#{i}", 0), spell4_id, depth + 1)

            _ ->
              false
          end
        end)

      _ ->
        false
    end
  end

  defp asks_under_spell?(_id, _spell4_id, _depth), do: false

  @doc """
  Does prerequisite `id` refuse a unit that is under Spell4 `spell4_id` (type 15, NotEqual) or under its Spell4Effects
  row `effect_id` (type 103, NotEqual)? Read from the table alone, whether or not the server checks the condition.
  """
  @spec refuses_mark?(non_neg_integer() | nil, pos_integer(), pos_integer() | nil) :: boolean()
  def refuses_mark?(id, spell4_id, effect_id) when is_integer(id) and id > 0 do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        Enum.any?(0..2, fn i ->
          case {Map.get(entry, :"prerequisiteTypeId#{i}", 0), Map.get(entry, :"prerequisiteComparisonId#{i}", 0)} do
            {@type_under_spell, @not_equal} -> Map.get(entry, :"value#{i}", 0) == spell4_id
            {@type_spell_effect_by_other, @not_equal} -> Map.get(entry, :"objectId#{i}", 0) == effect_id
            _ -> false
          end
        end)

      _ ->
        false
    end
  end

  def refuses_mark?(_id, _spell4_id, _effect_id), do: false

  defp evaluate(id, unit) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        conditions =
          for i <- 0..2,
              type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
              type != 0,
              do:
                {checked_type(id, type), Map.get(entry, :"prerequisiteComparisonId#{i}", 0),
                 Map.get(entry, :"objectId#{i}", 0), Map.get(entry, :"value#{i}", 0)}

        # The client reads only bit 0 of flags (FUN_1404a1ca0): clear AND, set OR.
        case Bitwise.band(Map.get(entry, :flags, 0), 1) do
          @eval_and -> Enum.all?(conditions, &(condition_met?(&1, unit) == true))
          @eval_or -> Enum.any?(conditions, &(condition_met?(&1, unit) == true))
        end

      :error ->
        false
    end
  end

  @doc """
  Three-valued `met?/2`: `true`, `false`, or `:unknown` when a condition the evaluator cannot
  decide (`:unhandled`, see `trace/2`) leaves the result open. A nested prerequisite (type 11,
  also NotEqual) carries its own `:unknown` outward, with Kleene logic for AND and OR: one false
  settles an AND, one true an OR. `met?/2` itself is unchanged (it reads `:unknown` as false).
  Used to keep a Creature2 activate slot whose prerequisite is undecided
  (`Zone.ClientSideInteractions.slot_passes?/2`).
  """
  @spec decide(non_neg_integer() | nil, map()) :: boolean() | :unknown
  def decide(id, _unit) when id in [0, nil], do: true

  def decide(id, unit) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        results =
          for i <- 0..2,
              type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
              type != 0,
              do:
                decide_condition(
                  {checked_type(id, type), Map.get(entry, :"prerequisiteComparisonId#{i}", 0),
                   Map.get(entry, :"objectId#{i}", 0), Map.get(entry, :"value#{i}", 0)},
                  unit
                )

        case Bitwise.band(Map.get(entry, :flags, 0), 1) do
          @eval_and -> kleene(results, false, true)
          @eval_or -> kleene(results, true, false)
        end

      :error ->
        false
    end
  end

  # `settles` is the value that decides the whole at once (false for AND, true for OR).
  defp kleene(results, settles, otherwise) do
    cond do
      settles in results -> settles
      :unknown in results -> :unknown
      true -> otherwise
    end
  end

  defp decide_condition({@type_other_prerequisite, comparison, id, _value}, unit) do
    nested = if id in [0, nil], do: false, else: decide(id, unit)

    cond do
      nested == :unknown -> :unknown
      comparison == @not_equal -> not nested
      true -> nested
    end
  end

  defp decide_condition(condition, unit) do
    case condition_met?(condition, unit) do
      result when is_boolean(result) -> result
      _ -> :unknown
    end
  end

  @doc """
  The conditions of entry `id` with what each evaluates to for `unit`: `true`,
  `false`, or `:unhandled` (a type or comparison this module has no rule for,
  or a handled type whose data the unit doesn't carry). `met?/2` reads
  `:unhandled` as false. Used by the semantic registry's generalisation test
  (docs/design/semantic-registry.md) to find rows the evaluator falls through on.
  Returns `:error` for an unknown id.
  """
  @spec trace(non_neg_integer(), map()) ::
          {:ok, non_neg_integer(), [{tuple(), boolean() | :unhandled}]} | :error
  def trace(id, unit) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        conditions =
          for i <- 0..2,
              type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
              type != 0,
              do:
                {checked_type(id, type), Map.get(entry, :"prerequisiteComparisonId#{i}", 0),
                 Map.get(entry, :"objectId#{i}", 0), Map.get(entry, :"value#{i}", 0)}

        {:ok, Map.get(entry, :flags, 0), Enum.map(conditions, &{&1, condition_met?(&1, unit)})}

      :error ->
        :error
    end
  end

  @doc """
  The unit keys the clauses above read, as `%{required: keys, optional: keys}`:
  `required` are the keys a clause pattern-matches (a unit without one falls
  through to `:unhandled`), `optional` the keys read with a default. Kept
  beside the clauses and checked against them by a test, so a clause that asks
  for a key the player unit does not provide fails the build's tests; every
  required key is on `BezgelorWorld.Spell.Unit.player_facts/2`'s player unit.
  """
  @spec read_keys() :: %{required: [atom()], optional: [atom()]}
  def read_keys do
    %{
      required: [
        :level,
        :race,
        :class,
        :quests,
        :achievements,
        :titles,
        :world_id,
        :world_zone_id,
        :path,
        :item
      ],
      optional: [
        :guid,
        :account_id,
        :creature_near?,
        :achievement_data,
        :public_event_objective_counts,
        :unit_race,
        :sex,
        :equipped_items,
        :item_counts,
        :jump,
        :challenges_on_cooldown,
        :shield,
        :max_shield,
        :reputation,
        :unlocked_amp_ids,
        :costume_unlocks,
        :cosmic_points,
        :known_dye_ramps,
        :riding,
        :path_level,
        :path_missions,
        :path_episode,
        :path_completed,
        :path_faction,
        :abilities,
        :action_set,
        :ability_tiers,
        :amps,
        :amp_ids,
        :auras,
        :aura_stacks,
        :aura_casters,
        :aura_caster_stacks,
        :personal_damage_modifiers,
        :ride_summon,
        :pet_spells,
        :prerequisite_other_unit,
        :position,
        :rotation,
        :prerequisite_other,
        :class,
        :vitals,
        :tradeskills,
        :in_combat?,
        :properties,
        :stealthed?,
        :public_events,
        :public_event_objectives,
        :public_event_teams,
        :creature_difficulty,
        :difficulty,
        :instance_difficulty,
        :creature_id,
        :reads_creatures?,
        :faction,
        :base_faction,
        :health,
        :max_health,
        :items,
        :character_id,
        :random_roll,
        :type,
        :entity_type,
        :cc_states,
        :dueling?,
        :multi_hit_landed?,
        :zone_residence,
        :hunt_units,
        :recent_events,
        :script_counters,
        :checklist_idx
      ]
    }
  end

  @doc "The prerequisite types this module has a rule for."
  @spec handled_types() :: [pos_integer()]
  def handled_types, do: @handled_types

  @doc """
  Does prerequisite `id` ask whether the unit is jumping (type 86), itself or through the entries an
  OtherPrerequisite (11) names? The rows that are not asked their target prerequisite otherwise (a push) are asked
  this one (`Spell.Caster`).
  """
  @spec asks_jump?(non_neg_integer() | nil) :: boolean()
  def asks_jump?(id), do: asks_jump?(id, 0)

  defp asks_jump?(id, depth) when is_integer(id) and id > 0 and depth < 8 do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        Enum.any?(0..2, fn i ->
          case Map.get(entry, :"prerequisiteTypeId#{i}", 0) do
            @type_jumping -> true
            @type_other_prerequisite -> asks_jump?(Map.get(entry, :"objectId#{i}", 0), depth + 1)
            _ -> false
          end
        end)

      _ ->
        false
    end
  end

  defp asks_jump?(_id, _depth), do: false

  # InTargetGroup (44): the unit's Creature2 in TargetGroup `value`, or its faction in a faction
  # group (the moduledoc). A player is in none of the creature groups.
  defp condition_met?({@type_in_target_group, comparison, _object_id, group}, unit) do
    in_group? = in_target_group?(unit, group)

    case comparison do
      @equal -> in_group?
      @not_equal -> not in_group?
      _ -> :unhandled
    end
  end

  defp condition_met?({@type_spell_base_id, comparison, object_id, _value}, unit),
    do: compare_membership(comparison, object_id, Map.get(unit, :abilities, []))

  defp condition_met?({@type_action_set_spell_base, comparison, object_id, _value}, unit),
    do: compare_membership(comparison, object_id, Map.get(unit, :action_set, []))

  defp condition_met?({:spell_rank, comparison, spell4_id, _value}, unit) do
    case Store.get(:spells, spell4_id) do
      {:ok, %{base_spell_id: base, tier_index: required}} ->
        rank = Map.get(Map.get(unit, :ability_tiers, %{}), base, 1)
        yes_no(comparison, rank >= required)

      :error ->
        false
    end
  end

  # Health (1) and ShieldCapacity (3) are the unit's own fields, not resource vitals (`Vital.current_and_max/2`):
  # Fortify's Defenses last "While Shields are active" (7216, Shield above 0); read from the vitals they were
  # always 0. Six conditions name them (7216, 26442, 26446 and 37434 Shield: Fortify, Bolt Caster Tier 9;
  # 3467 Health, deprecated).
  defp condition_met?({@type_vital, comparison, vital, value}, unit) when vital in [1, 3] do
    {current, _max} = Vital.current_and_max(unit, vital)
    compare_value(comparison, current, value)
  end

  defp condition_met?({@type_vital, comparison, vital, value}, unit),
    do: compare_value(comparison, Vital.value(unit, vital), value)

  # VitalPercent (71, 166 conditions; the generic failure text "Requirements not met"): vital
  # `objectId` as a percentage of its maximum compared with `value`. The client (WildStar64.exe
  # 0x1404a23ad, case 71 of the switch at 0x1404a2100, calls 0x1404a4e30) takes the vital's
  # value (0x140466520) x 100.0 / its maximum (0x1404667c0) and compares that float with `value`
  # (0x1404a2010). The rows test Health (1), Shield (3), Focus (15) and the class resources: the
  # Stalker's Suit Power under 50%, an aura that holds while Health is above 30%. With no
  # maximum the quotient is NaN or infinite: ordered comparisons fail, "not equal" holds, as for
  # Health (40).
  defp condition_met?({@type_vital_percent, comparison, vital, value}, unit) do
    case Vital.current_and_max(unit, vital) do
      {current, max} when max > 0 -> compare_value(comparison, current * 100.0 / max, value)
      _ -> comparison == @not_equal
    end
  end

  # DeadState (12, 168 conditions; "Player death state not correct"): the unit is dead (1) or
  # not (0), Equal or NotEqual `value`. The client (case 12 calls the manager's vtable +0x80,
  # 0x14049c800) sets the state to 1 when the unit's death fields (+0x250, +0x254) are set or its
  # state (+0x80) is 23, else 0, and compares it with `value`: Equal (1) and NotEqual (2) only,
  # any other comparison fails. 140 conditions ask for a living unit (Equal 0).
  defp condition_met?({@type_dead_state, comparison, _object_id, value}, unit) do
    dead = if dead?(unit), do: 1, else: 0

    case comparison do
      @equal -> dead == value
      @not_equal -> dead != value
      _ -> false
    end
  end

  # A rider is under the spell that summoned its ride (`:ride_summon`) for as long as it rides: the
  # SummonMount row lasts until removed (Spell4Effects flags 0x2) but leaves no aura here. The tutorial
  # hoverboard's "Ability Disable" (85563) stays on its rider only under the board's 85562 (Prerequisite 41771).
  defp condition_met?({@type_under_spell, comparison, _object_id, spell4_id}, unit),
    do:
      compare_membership(comparison, spell4_id, [
        Map.get(unit, :ride_summon) | Map.get(unit, :auras, [])
      ])

  # SpellCondition93: the unit is under a spell of Spell4Base.spellClass `objectId` (the moduledoc).
  defp condition_met?({@type_under_spell_class, comparison, class, _value}, unit),
    do:
      compare_membership(
        comparison,
        class,
        Enum.map(Map.get(unit, :auras, []), &Auras.spell_class/1)
      )

  # SpellObj (129): the unit has an active spell in Spell4Group `objectId`.
  # The client (WildStar64.exe 0x1404a2b5a, case 129 of the switch at
  # 0x1404a2100) walks the unit's spell list (+0x15c8) and asks the spell
  # table (vtable +0x38) whether each spell is in group `objectId`; Equal is
  # "one is", NotEqual "none is"; `value` isn't read. Sprint's speed rows
  # 22421 / 22422 test group 539, which holds only "Item Special - Sprinter"
  # 52950 (list 1317): +50% without it, +65% with it. A ride's summon spell leaves no aura here, so it is
  # asked as well, as for UnderSpell above: group 638 holds only hoverboard summons, and the rows of Firefly
  # Flourish (35740) ask for a player who is on none (38811, not 38579). Nor does a pet's: its SummonPet row lasts
  # as long as the pet. The Esper's "Geist Buff" (70277) stays under group 487 (29516), the Geist's summons.
  defp condition_met?({@type_spell_obj, comparison, group, _value}, unit) do
    spells =
      List.wrap(Map.get(unit, :ride_summon)) ++
        Map.get(unit, :pet_spells, []) ++ Map.get(unit, :auras, [])

    in_group? = Enum.any?(spells, &(group in Store.get_spell4_groups(&1)))

    case comparison do
      @equal -> in_group?
      @not_equal -> not in_group?
      _ -> :unhandled
    end
  end

  # Spell130: a spell of group `objectId` on the unit that the other unit cast (the moduledoc).
  defp condition_met?({@type_spell_obj_by_other, comparison, group, _value}, unit) do
    other = Map.get(unit, :prerequisite_other)

    cast_by_other? =
      other != nil and
        Enum.any?(Map.get(unit, :aura_casters) || [], fn {spell4_id, caster} ->
          caster == other and group in Store.get_spell4_groups(spell4_id)
        end)

    case comparison do
      @equal -> cast_by_other?
      @not_equal -> not cast_by_other?
      _ -> :unhandled
    end
  end

  # 106: the unit is in the other unit's party (the moduledoc). Read from the group table, so a zone asks
  # without a call. With no other unit it stays undecided, as before. Not in `@handled_types`: the damage
  # and AoE target rows that name it (45151; 82553, 82557) keep landing as before. An aura's persistence is
  # checked with its caster as the other unit, so the Explorer's Safe Fall (57781 to 57783, by 33469) stays on
  # a party member out of combat; it is the only spell that persists by this type.
  defp condition_met?(
         {@type_in_party, comparison, _object_id, _value},
         %{prerequisite_other: other} = unit
       ),
       do: yes_no(comparison, same_party?(Map.get(unit, :guid), other))

  # Unknown50 (NexusForever's name): every use names a Spell4 (Spell Surge's
  # 20118 "not 47439", Stealth's 16152/16153 the AMP 59389); read as
  # UnderSpell (designed).
  defp condition_met?({@type_unknown50, comparison, _object_id, spell4_id}, unit),
    do:
      compare_membership(
        comparison,
        spell4_id,
        Map.get(unit, :auras, []) ++ Map.get(unit, :amps, [])
      )

  # Unknown50 of `@checked_under_spell_by_other`: Spell4 `value` on the unit that the other unit cast. With no
  # other unit Equal fails and NotEqual holds, as in the client.
  defp condition_met?({:under_spell_by_other, comparison, _object_id, spell4_id}, unit) do
    other = Map.get(unit, :prerequisite_other)
    cast_by_other? = other != nil and {spell4_id, other} in (Map.get(unit, :aura_casters) || [])

    case comparison do
      @equal -> cast_by_other?
      @not_equal -> not cast_by_other?
      _ -> :unhandled
    end
  end

  # EldanAugmentation227: the AMP `objectId` (an EldanAugmentation id) is among the unit's
  # active AMPs (`:amp_ids`); see the moduledoc for the client's function.
  defp condition_met?({@type_eldan_augmentation, comparison, amp_id, _value}, unit),
    do: compare_membership(comparison, amp_id, Map.get(unit, :amp_ids) || [])

  # RecentEvent92: Spell4Prerequisites flag => recent event kind.
  @recent_event_kinds [{0x20, 4}, {0x40, 5}, {0x100, 6}, {0x80, 7}, {0xC00, 8}]
  @formula_recent_event_window 100

  defp condition_met?({@type_recent_event, comparison, row_id, value}, unit) do
    flags =
      case Store.get(:spell4_prerequisites, row_id) do
        {:ok, %{flags: flags}} -> flags
        _ -> 0
      end

    window =
      case {value, Store.get_game_formula(@formula_recent_event_window)} do
        {0, {:ok, %{dataint0: ms}}} -> ms
        _ -> value
      end
    events = Map.get(unit, :recent_events) || %{}
    now = System.monotonic_time(:millisecond)

    recent? =
      Enum.any?(@recent_event_kinds, fn {bit, kind} ->
        at = Map.get(events, kind)
        Bitwise.band(flags, bit) != 0 and is_integer(at) and now - at <= window
      end)

    case comparison do
      @equal -> recent?
      @not_equal -> not recent?
      _ -> false
    end
  end

  # 241: the player owns a house (the housing portal's Report Home, the house
  # account items). A lookup in the database; only casts and items name it.
  defp condition_met?({@type_has_residence, comparison, _object_id, _value}, unit) do
    case Map.get(unit, :character_id) do
      cid when is_integer(cid) -> yes_no(comparison, BezgelorWorld.Housing.residence_of(cid) != nil)
      _ -> false
    end
  end

  # 204: the player is in an active duel (blows land). Not a player: nothing holds.
  defp condition_met?({@type_dueling, comparison, _object_id, _value}, unit),
    do: is_integer(Map.get(unit, :character_id)) and yes_no(comparison, Map.get(unit, :dueling?) == true)

  # 271: the execution's own damage landed a Multi-Hit on the unit.
  defp condition_met?({@type_multi_hit_landed, comparison, _object_id, _value}, unit),
    do: yes_no(comparison, Map.get(unit, :multi_hit_landed?) == true)

  # 266: the unit is a pet (entity type 24 or 25).
  defp condition_met?({@type_is_pet, comparison, _object_id, _value}, unit),
    do: yes_no(comparison, Map.get(unit, :entity_type) in [24, 25])

  # 182, 186 and 260 ask about the player and the residence the other unit (a
  # house, plug or decor) belongs to, as the housing zone holds it
  # (`:zone_residence`): no database in the zone's evaluation. 182 and 260: the
  # player owns it (260 is plug use; the game also lets others use some plugs by
  # the plug's flags and the house's privacy, not followed here). 186: the
  # player is its neighbour or roommate. Not a player, or no residence: nothing
  # holds.
  defp condition_met?({type, comparison, _object_id, _value}, unit)
       when type in [@type_residence_owner, @type_residence_neighbour, @type_residence_plug_use] do
    case other_residence(unit) do
      {%{neighbours: neighbours}, cid} when type == @type_residence_neighbour ->
        yes_no(comparison, Map.has_key?(neighbours, cid))

      {%{owner_id: owner}, cid} ->
        yes_no(comparison, owner == cid)

      nil ->
        false
    end
  end

  # 171 scavenger hunt unit: the other unit is one of the clue units of the player's started
  # Explorer scavenger hunts (the ServerPathExplorerScavengerHuntClueAddUnitList lists, until the clue
  # is removed). Its Creature2 rows (all hunt targets) use it for their highlighted anim state.
  defp condition_met?({@type_scavenger_hunt_unit, comparison, _object_id, _value}, unit) do
    held? = MapSet.member?(Map.get(unit, :hunt_units) || MapSet.new(), Map.get(unit, :prerequisite_other))
    compare_value(comparison, held?, true)
  end

  # Spell59: the unit's stack count of the aura Spell4 `objectId` compared
  # with `value` (the moduledoc's evidence: Discharge's 33154 / 32921 on
  # Power Charge 42569, stacks < 2 to add one, Equal 2 to spend them).
  # :aura_stacks is the count; without it a listed aura counts 1 (an
  # unstacked aura and a unit the zone hasn't given the map to).
  # 60: the unit's stacks of aura `spell4_id` that the other unit put on it (the moduledoc).
  defp condition_met?({@type_spell_stack_by_other, comparison, spell4_id, value}, unit) do
    case Map.get(unit, :prerequisite_other) do
      nil when comparison == @not_equal ->
        true

      nil ->
        false

      other ->
        stacks = Map.get(Map.get(unit, :aura_caster_stacks) || %{}, {spell4_id, other}, 0)
        compare_value(comparison, stacks, value)
    end
  end

  # PositionalRequirement (108): the other unit round the unit (the moduledoc).
  defp condition_met?({@type_positional, comparison, object_id, _value}, unit) do
    case {comparison, positioned?(unit, Map.get(unit, :prerequisite_other_unit), object_id)} do
      {@equal, inside?} -> inside? == true
      {@not_equal, inside?} -> inside? != true
      _ -> :unhandled
    end
  end

  # IsPlayer (39), CCState (56), AnyCCState (77): yes/no answers (the moduledoc).
  defp condition_met?({@type_is_player, comparison, _object_id, _value}, unit),
    do: yes_no(comparison, Map.get(unit, :type) == :player or Map.get(unit, :entity_type) == @entity_type_player)

  defp condition_met?({@type_cc_state, comparison, _object_id, state}, unit),
    do: yes_no(comparison, state in 0..(@cc_state_slots - 1) and state in (Map.get(unit, :cc_states) || []))

  defp condition_met?({@type_any_cc_state, comparison, _object_id, _value}, unit),
    do: yes_no(comparison, Enum.any?(Map.get(unit, :cc_states) || [], &(&1 in 0..(@cc_state_slots - 1))))

  # Distance (95): the squared distance to the other unit against `value` squared.
  defp condition_met?({@type_distance, comparison, _object_id, value}, unit) do
    case {Map.get(unit, :position), Map.get(Map.get(unit, :prerequisite_other_unit) || %{}, :position)} do
      {{x1, y1, z1}, {x2, y2, z2}} ->
        squared = (x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1) + (z2 - z1) * (z2 - z1)
        compare_value(comparison, trunc(squared), value * value)

      _ ->
        comparison == @not_equal
    end
  end

  defp condition_met?({type, comparison, spell4_id, value}, unit) when type in [@type_spell_stack, @type_spell_280] do
    stacks = Map.get(unit, :aura_stacks) || stacks_from_auras(unit)
    compare_value(comparison, Map.get(stacks, spell4_id, 0), value)
  end

  # Unknown64: objectId a resource slot (0..7, Vital Resource0 = 5 + slot),
  # value the amount: Spell Surge's buff persists while Spell Power (slot 4)
  # is above 25 (36425). Designed reading.
  defp condition_met?({@type_unknown64, comparison, slot, value}, unit),
    do: compare_value(comparison, Vital.value(unit, 5 + slot), value)

  # BaseFaction (250) reads the original faction at unit +0x110. A match or a
  # FactionSet aura changes the current faction (type 4) but leaves this one alone.
  defp condition_met?({@type_base_faction, comparison, _object_id, value}, unit),
    do: compare_value(comparison, Map.get(unit, :base_faction) || Map.get(unit, :faction), value)

  # The client's type 243 handler (0x140001ba0) returns zero. Its only two
  # rows, 30100 (Exile) and 30101 (Dominion), OR it with BaseFaction to choose
  # the Engineer's bot. Checking the temporary faction here can select both models.
  defp condition_met?({@type_faction, _comparison, _object_id, _value}, _unit), do: false

  defp condition_met?({@type_casting_spell, comparison, _object_id, value}, unit)
       when comparison in [@equal, @not_equal],
       do: compare_value(comparison, Map.get(unit, :casting_spell4_id) || 0, value)

  # Unit property (115): UnitProperty2 `objectId` compared with UnitProperty2 `value` (the moduledoc).
  defp condition_met?({@type_unit_property, comparison, property, other}, unit) do
    case Map.get(unit, :properties) do
      %{} = properties -> compare_value(comparison, property(properties, property), property(properties, other))
      _ -> :unhandled
    end
  end

  # Stealth (116): the unit is (not) stealthed.
  defp condition_met?({@type_stealth, comparison, _object_id, _value}, unit) do
    stealthed? = Map.get(unit, :stealthed?, false)

    case comparison do
      @equal -> stealthed?
      @not_equal -> not stealthed?
      _ -> :unhandled
    end
  end

  # PublicEvent (117): the event is one the client knows (FUN_1404a0540 looks it
  # up and returns the result for Equal, its negation for NotEqual, 0 for any
  # other comparison; the value isn't read).
  defp condition_met?({@type_public_event, comparison, event_id, _value}, unit) do
    known? = Enum.member?(Map.get(unit, :public_events, []), event_id)

    case comparison do
      @equal -> known?
      @not_equal -> not known?
      _ -> false
    end
  end

  # PublicEventObjective (118): the objective's status (0 when its event isn't
  # known and active) against the value (FUN_1404a0590; PublicEventStatus 0
  # Inactive, 1 Active, 2 Succeeded, 3 Failed).
  defp condition_met?({@type_public_event_objective, comparison, objective_id, status}, unit) do
    actual = unit |> Map.get(:public_event_objectives, %{}) |> Map.get(objective_id, 0)

    case comparison do
      @equal -> actual == status
      @not_equal -> actual != status
      _ -> false
    end
  end

  # PublicEventTeam (120): FUN_1404a0760 looks the event up, requires it active
  # (event vtable +0x68), then holds when `value` is 0 or the joined team (event
  # vtable +0x170, Lua GetJoinedTeam) equals `value`; Equal returns that,
  # NotEqual its negation, any other comparison 0. `:public_event_teams` holds
  # only the active events the player is in, so a missing event reads as false.
  defp condition_met?({@type_public_event_team, comparison, event_id, team}, unit) do
    holds? =
      case unit |> Map.get(:public_event_teams, %{}) |> Map.get(event_id) do
        nil -> false
        joined -> team == 0 or joined == team
      end

    case comparison do
      @equal -> holds?
      @not_equal -> not holds?
      _ -> false
    end
  end

  defp condition_met?({@type_in_combat, comparison, _object_id, _value}, unit) do
    in_combat? = Map.get(unit, :in_combat?, false)

    case comparison do
      @equal -> in_combat?
      @not_equal -> not in_combat?
      _ -> :unhandled
    end
  end

  # Prerequisites about an item (the salvage and Cooking achievements' objectives): the item is
  # on the unit as `:item`, a row of the items table
  defp condition_met?({@type_item_family, comparison, family, _value}, %{item: item}),
    do: compare_value(comparison, item.family_id, family)

  defp condition_met?({@type_item_category, comparison, category, _value}, %{item: item}),
    do: compare_value(comparison, item.category_id, category)

  defp condition_met?({@type_item_type, comparison, type, _value}, %{item: item}),
    do: compare_value(comparison, item.type_id, type)

  defp condition_met?({@type_item_level, comparison, _object_id, value}, %{item: item}),
    do: compare_value(comparison, item.power_level || 0, value)

  # Health (40): the health percentage (FUN_1404a4d90) against `value`.
  defp condition_met?({@type_health, comparison, _object_id, value}, %{
         health: health,
         max_health: max
       })
       when is_number(health) and is_number(max) do
    # With no maximum the quotient is NaN (or infinite): ordered comparisons fail, "not equal" holds.
    if max > 0,
      do: compare_value(comparison, health * 100.0 / max, value),
      else: comparison == @not_equal
  end

  # Difficulty (named only in NexusForever): the difficulty of the content the unit is in equals `value`, 0 normal
  # and 1 veteran. All 113 conditions use Equal; 30 name 1, 6 name 0 (one more with an objectId). The rows it
  # gates come in pairs that differ by tier: the Protogames Academy bosses' Moment of Opportunity is Vulnerability
  # for 10 s under value 0 and for 5 s under value 1 (Spell4 76107, effects 197092 and 213406), and the dungeon
  # guide gives 10 s on normal. Known for a unit of an encounter (`Script.Encounter` sets it on its boss). A unit
  # without one that an encounter's unit casts at (a player hit by the boss) is checked at the caster's difficulty
  # (`met?/3`'s other unit): with the type handled, a row's target prerequisite is checked
  # (`Spell.Caster.target_apply?/3`), and a player, who has no difficulty of their own, met neither of a pair
  # (Stormtalon's 39681: damage rows 88261 for 0, 186546 for 1), so neither landed. With no difficulty on either
  # unit the condition stays unhandled. Designed (docs/design/designed-values.md, "Difficulty prerequisite").
  # The client (case 143, manager vtable +0x3a0 = 0x14049ef70) compares a field of its game global (+0x6424)
  # with `value`: one difficulty for the whole world the unit is in.
  defp condition_met?({@type_difficulty, @equal, _object_id, value}, unit) do
    other = Map.get(unit, :prerequisite_other_unit) || %{}

    case {Map.get(unit, :difficulty), Map.get(other, :difficulty), Map.get(unit, :instance_difficulty)} do
      {d, _, _} when is_integer(d) -> d == value
      {_, d, _} when is_integer(d) -> d == value
      # Neither unit is an encounter's: a player in an instance reads the instance's difficulty
      # (`Zone.Instance` puts it on a player's unit; a spell a script puts on a player).
      {_, _, d} when is_integer(d) -> d == value
      _ -> :unhandled
    end
  end

  defp condition_met?({@type_creature_difficulty, comparison, difficulty, _value}, unit) do
    case Map.get(unit, :creature_difficulty) do
      nil -> false
      actual -> compare_value(comparison, actual, difficulty)
    end
  end

  # The client (FUN_14049f0f0) compares the player's tier in the row's
  # tradeskill (0 without it) with the TradeskillTier row's own tier; the
  # condition's `value` isn't read. A missing row fails.
  defp condition_met?({@type_tradeskill_profession, comparison, tier_id, _value}, unit) do
    known = Map.get(unit, :tradeskills, %{})

    case BezgelorData.Tradeskills.tier_row(tier_id) do
      %{tradeSkillId: ts, tier: tier} -> compare_value(comparison, Map.get(known, ts, 0), tier)
      nil -> false
    end
  end

  # ItemOnCharacter (14): the item `value` is equipped or in the bags.
  defp condition_met?({@type_item_on_character, comparison, _object_id, item_id}, unit) do
    case item_ids(unit) do
      nil ->
        :unhandled

      items ->
        has? = item_id in items

        case comparison do
          @equal -> has?
          @not_equal -> not has?
          _ -> false
        end
    end
  end

  # Inventory (246, 793 conditions, all NotEqual): as ItemOnCharacter (14), with the bank.
  # The client's function (0x14049d240, manager vtable slot 0x130) calls the same
  # inventory scan, FUN_1403ac590, with the flags 0x707 where 14 passes 0x303: the
  # added bits 2 and 10 select the bank (InventoryLocation 2) and the shared realm bank
  # (flag 0x400; the flags: 0x1 equipped, 0x2 bags, 0x4 bank, 0x400 shared realm bank,
  # a community table of the client's prerequisite processors). The server has no shared
  # realm bank. `value` is the Item2 id (791 of the 793 are), `objectId` unread.
  defp condition_met?({@type_inventory, comparison, _object_id, item_id}, unit) do
    case item_ids(unit, [0, 1, 2]) do
      nil -> :unhandled
      items -> yes_no(comparison, item_id in items)
    end
  end

  # Faction (4, 299 conditions): the unit's current faction is `value` (Equal) or is not
  # (NotEqual); any other comparison is false. The client (0x14049c620, manager vtable
  # +0x58) asks the faction object at unit +0x118; BaseFaction (250, +0x60) asks the one at
  # +0x110. The server's `:faction` is the current one (a FactionSet aura changes it).
  defp condition_met?({@type_current_faction, comparison, _object_id, faction}, unit),
    do: yes_no(comparison, Map.get(unit, :faction) == faction)

  # ChallengeRequirement (69) and ChallengeLocked (74): the challenge `objectId` is
  # activated (69) or unlocked (74), Equal, or is not, NotEqual; `value` is unread. The
  # client (0x14049f990 and 0x14049fa80) looks the challenge up among those
  # ServerChallengeUpdate told it about and reads its field +0x30 or +0x2c: the update's
  # Activated and Unlocked bits (handler 0x14048ded0 copies the entry in packet order,
  # Unlocked +0x2c, Activated +0x30, OnCooldown +0x34; ChallengeLib IsActivated reads +0x30).
  # A challenge it never heard of reads 0. Reads `:challenges_activated` and
  # `:challenges_unlocked` (Zone.PlayerChallenges.unit_view/2).
  defp condition_met?({type, comparison, challenge_id, _value}, unit)
       when type in [@type_challenge_activated, @type_challenge_unlocked] do
    key = if type == @type_challenge_activated, do: :challenges_activated, else: :challenges_unlocked

    case Map.get(unit, key) do
      nil -> :unhandled
      ids -> yes_no(comparison, challenge_id in ids)
    end
  end

  # PetFlair (190, 298 conditions, all NotEqual): the player has unlocked PetFlair
  # `objectId`. The client (0x1404a14d0, vtable +0x658) answers false for a unit that is
  # not a player (entity type 20 or 23), and otherwise compares the count of the flair's
  # unlock bits the player holds with the count the PetFlair row has (2 when
  # unlockBitIndex01 is set, else 1): Equal when they match. The server keeps a flair
  # unlocked or not (`:pet_flairs`, or the character's saved flairs).
  defp condition_met?({@type_pet_flair, comparison, flair_id, _value}, unit) do
    if Map.get(unit, :type) == :player or Map.get(unit, :entity_type) in [@entity_type_player, 23] do
      case pet_flairs(unit) do
        nil -> :unhandled
        flairs -> yes_no(comparison, flair_id in flairs)
      end
    else
      false
    end
  end

  # Reputation (5, 308 conditions): the unit's reputation with Faction2 `objectId`
  # compared with `value` (a float) by any comparison. Evaluated inline in the client's
  # switch (0x1404a25aa): the faction object at unit +0x118 (the one Faction, type 4,
  # reads) answers vfunc +0x20(objectId), and the float compare 0x1404a2010 runs; a unit
  # without one compares 0.0. The values are the ladder's floors (8000 Popular, 32000
  # Beloved). A player's `:reputation` (Faction2 id => amount) lacks the factions it has
  # none with: 0.0.
  defp condition_met?({@type_reputation, comparison, faction, value}, unit) do
    case Map.get(unit, :reputation) do
      nil -> :unhandled
      amounts -> compare_value(comparison, Map.get(amounts, faction, 0) * 1.0, value * 1.0)
    end
  end

  # UnlockedAmp (231, 241 conditions, all NotEqual; "Eldan augmentation requirement not
  # met"): the AMP `objectId` is among the player's unlocked AMPs. The client (0x14049d7b0,
  # manager vtable +0x1a0) requires the unit to be the local player and scans the 16-bit
  # list at +0x6df0/+0x6df4 that ServerUnlockedAmps fills (handler 0x1403d1c00); all 240
  # distinct ids are EldanAugmentation rows. The AMP items' "already unlocked" gate.
  # Reads `:unlocked_amp_ids` (`Zone.SpecHooks`); any other unit fails.
  defp condition_met?({@type_unlocked_amp, comparison, amp_id, _value}, unit) do
    cond do
      not player?(unit) -> false
      ids = Map.get(unit, :unlocked_amp_ids) -> yes_no(comparison, amp_id in ids)
      true -> :unhandled
    end
  end

  # DyeKnown (245, 249 conditions, all NotEqual): the player knows DyeColorRamp
  # `objectId`. The client (0x1404a1790, vtable +0x698; 0x1403c16e0) looks the ramp up
  # (the table getter 0x1401fcf20 is DyeColorRamp's) and the account's generic unlock of
  # type 1 (dye) for it, and then requires the ramp's own prerequisiteId (+0x18) when it
  # has one. The dye items' "already known" gate. Reads `:known_dye_ramps`, or the
  # account's (`Account.Unlocks.known_ramp_ids/1`); any other unit fails.
  defp condition_met?({@type_dye_known, comparison, ramp_id, _value}, unit) do
    with true <- player?(unit),
         ramps when ramps != nil <- known_dye_ramps(unit) do
      known? =
        ramp_id in ramps and
          case Store.get_dye_color_ramp(ramp_id) do
            {:ok, %{prerequisiteId: pre}} when is_integer(pre) and pre > 0 -> met?(pre, unit) == true
            _ -> true
          end

      yes_no(comparison, known?)
    else
      false -> false
      nil -> :unhandled
    end
  end

  # CostumeUnlocked (275, 281 conditions, all NotEqual): the account has unlocked the
  # costume item `objectId`. The client (0x1404a17e0, vtable +0x6a0; 0x1403b91d0) looks
  # the Item2 row up (0x1400b5df0), picks the list of its slot and binary-searches the
  # sorted unlocked ids; all 281 ids are Costume items (family 26, category 99). The
  # costume items' "already unlocked" gate. Reads `:costume_unlocks`, or the account's
  # (`BezgelorDb.Costumes`); any other unit fails.
  defp condition_met?({@type_costume_unlocked, comparison, item_id, _value}, unit) do
    cond do
      not player?(unit) -> false
      ids = Map.get(unit, :costume_unlocks) -> yes_no(comparison, item_id in ids)
      is_integer(Map.get(unit, :account_id)) ->
        case stored(unit, "costumes", fn -> BezgelorDb.Costumes.unlocked?(unit.account_id, item_id) end) do
          nil -> :unhandled
          unlocked? -> yes_no(comparison, unlocked?)
        end
      true -> :unhandled
    end
  end

  # LoyaltyRewards (270, 56 conditions, `objectId` 0 on all but one): the account's Cosmic Reward Points
  # compared with `value`. From the tables: the values are the points the tiers of the Cosmic Rewards tracks
  # start at (RewardTrackRewards of the Loyalty tracks), and each row stands on a reward of its tier (the
  # skies 228 and 229 of a home, dyes, pet flairs, titles). Reads `:cosmic_points`, or the account's balance.
  defp condition_met?({@type_loyalty_rewards, comparison, _object_id, value}, unit) do
    cond do
      not player?(unit) -> false
      points = Map.get(unit, :cosmic_points) -> compare_value(comparison, points, value)
      is_integer(Map.get(unit, :account_id)) ->
        currency = BezgelorWorld.Rewards.Tracks.loyalty_currency()

        case stored(unit, "points", fn -> BezgelorDb.AccountCurrencies.balance(unit.account_id, currency) end) do
          nil -> :unhandled
          points -> compare_value(comparison, points, value)
        end
      true -> :unhandled
    end
  end

  # ChecklistUnit (94, 781 conditions; NexusForever's QuestObjective6): the unit's bit of
  # objective `value` of quest `objectId` is set. The client (0x14049f5b0, manager vtable
  # +0x410) takes the non-player of the two units (the unit, or the other unit when the unit is
  # a player; neither: Equal false, NotEqual true), finds the quest in the local player's log
  # (0x140552f50) and calls 0x140611680: an objective of a checklist type (0x1405517a0) whose
  # progress has the bit of the unit's QuestChecklistIdx (+0x35f8, below 32) set. NotEqual is
  # the negation. A Signal Flare of "Lighting the Way" stops offering itself once lit
  # (11686). Reads the player's `:quests` and the other unit's `:quest_checklist_idx`.
  # A unit's own gate is asked with `:checklist_idx` instead (Zone.VisibilityGates): that is the
  # QuestChecklistBit clause below.
  defp condition_met?({@type_checklist_unit, comparison, quest_id, index}, unit)
       when not is_map_key(unit, :checklist_idx) do
    other = Map.get(unit, :prerequisite_other_unit)

    cond do
      not player?(unit) ->
        :unhandled

      other == nil or player?(other) ->
        comparison == @not_equal

      true ->
        case Map.get(unit, :quests) do
          nil -> :unhandled
          log -> yes_no(comparison, checklist_bit_set?(log, quest_id, index, Map.get(other, :quest_checklist_idx)))
        end
    end
  end

  # The path prerequisites read the client's path manager (global 0x140c65970) and the
  # missions of its current episode (0x1403d7bc0): `:path_level` and `:path_missions`
  # (`Zone.PlayerPaths.unit_view/1`). A mission the client was not given answers 0.
  #
  # PathLevel (91): the active path's level against `value`, any comparison (0x14049ffb0:
  # the manager's vfunc +0x10, the level array +0x20 indexed by the active path +8).
  defp condition_met?({@type_path_level, comparison, _object_id, value}, unit) do
    case Map.get(unit, :path_level) do
      nil -> :unhandled
      level -> compare_value(comparison, level, value)
    end
  end

  # PathEpisode (53): the current path episode is `value`, Equal, or is not, NotEqual
  # (0x14049fd80: the path manager's current episode, +0x58, whose row id is compared). All
  # 33 conditions are Equal with `objectId` 0. No current episode: Equal false.
  defp condition_met?({@type_path_episode, comparison, _object_id, episode_id}, unit) do
    if Map.has_key?(unit, :path_episode),
      do: yes_no(comparison, Map.get(unit, :path_episode) == episode_id and episode_id != 0),
      else: :unhandled
  end

  # PathMissionCount (61): how many missions of episode `objectId` (0: the current one) are
  # complete, against `value`, any comparison (0x14049fef0 -> 0x1404a1aa0: the episode from
  # the manager's tree +0x40 by id, or its current one +0x58; each of its missions whose
  # vfunc +0x38 says complete counts). The data: episode ids in `objectId` (12, 13, 16,
  # 36-41, 282-285), counts 1-10 in `value`, Equal or GreaterOrEqual. Counted here from the
  # player's completed missions (`:path_completed`) among the episode's missions for their
  # faction; the client counts only an episode it was sent (designed: any episode).
  defp condition_met?({@type_path_mission_count_in_episode, comparison, episode_id, value}, unit) do
    with %MapSet{} = completed <- Map.get(unit, :path_completed),
         episode when is_integer(episode) and episode > 0 <-
           if(episode_id == 0, do: Map.get(unit, :path_episode), else: episode_id) do
      done =
        episode
        |> BezgelorData.Paths.episode_missions(Map.get(unit, :path_faction))
        |> Enum.count(&MapSet.member?(completed, &1.id))

      compare_value(comparison, done, value)
    else
      nil -> :unhandled
      _ -> compare_value(comparison, 0, value)
    end
  end

  # PathMissionRequirement (67): mission `value` is complete, Equal, or is not, NotEqual
  # (0x14049fe10: the mission's vfunc +0x38, its Completed field +0x24, as IsComplete).
  defp condition_met?({@type_path_mission_complete, comparison, _object_id, mission_id}, unit) do
    with_path_mission(unit, mission_id, fn
      nil -> yes_no(comparison, false)
      %{progress: progress} -> yes_no(comparison, progress.completed == true)
    end)
  end

  # "Not in any vehicle" (83) and "on no mount" (84): NotEqual to -1, no object. Read with the player's `:riding`.
  defp condition_met?({type, @not_equal, 0, any}, %{riding: riding})
       when type in [@type_vehicle, @type_mount] and any in [-1, 0xFFFFFFFF],
       do: not Map.fetch!(riding, if(type == @type_vehicle, do: :vehicle, else: :mount))

  # PathMission155: mission `objectId`'s state against `value`, any comparison
  # (0x1404a0360: the mission's vfunc +0xd0, GetMissionState 0x14056b410;
  # `Path.Missions.client_state/2`).
  defp condition_met?({@type_path_mission_state, comparison, mission_id, value}, unit) do
    with_path_mission(unit, mission_id, fn
      nil -> compare_value(comparison, 0, value)
      %{row: row, progress: progress} -> compare_value(comparison, Missions.client_state(progress, row), value)
    end)
  end

  # PlayerPathMission (54): mission `value` is under way, Equal, or is not, NotEqual
  # (0x14049fdc0 -> 0x1404a1950): known to the client, and for a Holdout (type 0) its
  # holdout running, for Assassinate to SWAT (4-7) started (state flag bit 0); any other
  # type counts once known. Here a Holdout counts when started (designed).
  defp condition_met?({@type_path_mission_active, comparison, _object_id, mission_id}, unit) do
    with_path_mission(unit, mission_id, fn
      nil ->
        yes_no(comparison, false)

      %{row: %{pathMissionTypeEnum: type}, progress: progress} when type == 0 or type in 4..7 ->
        yes_no(comparison, Missions.started?(progress))

      _known ->
        yes_no(comparison, true)
    end)
  end

  # PlayerDisplayGender (10): the local player's display gender (+0x34; 3 without one) is
  # `value`, Equal or NotEqual (client 0x14049c5e0, manager vtable +0x50). The client asks
  # the local player whatever the unit; the server reads a player unit's `:sex`.
  defp condition_met?({@type_gender, comparison, _object_id, value}, unit) do
    if player?(unit) and is_integer(Map.get(unit, :sex)),
      do: yes_no(comparison, unit.sex == value),
      else: :unhandled
  end

  # Item2IdIsEquipped (13): the item `value` is equipped (Equal) or not (NotEqual): the
  # inventory scan FUN_1403ac590 with the flags 1, equipped only (client 0x14049d1c0).
  defp condition_met?({@type_item_equipped, comparison, _object_id, item_id}, unit) do
    case equipped_item_ids(unit) do
      nil -> :unhandled
      items -> yes_no(comparison, item_id in items)
    end
  end

  # DistanceToWorldLocation2 (16): the distance from the unit to WorldLocation2 `objectId`
  # against `value` (a float), any comparison (client 0x14049e490). A location of another
  # world, or none (`objectId` 0 in 31 rows), fails.
  defp condition_met?({@type_distance_to_location, comparison, location_id, value}, unit) do
    with {x, y, z} <- Map.get(unit, :position),
         {:ok, %{worldId: world} = loc} <- Store.get_world_location(location_id) do
      if world == Map.get(unit, :world_id) do
        {lx, ly, lz} = {loc.position0, loc.position1, loc.position2}
        distance = :math.sqrt((x - lx) * (x - lx) + (y - ly) * (y - ly) + (z - lz) * (z - lz))
        compare_value(comparison, distance, signed32(value) * 1.0)
      else
        false
      end
    else
      nil -> :unhandled
      _ -> false
    end
  end

  # In the area of WorldLocation2 `objectId` (141): the unit is in its world and nearer to it than its radius, in all three
  # dimensions (Equal), or not (NotEqual), as the client's check reads it (0x14049e540: `value` and the row's
  # maxVerticalDistance are not read; another world fails both). The Holographic Tracking Device of "A Rose Forgotten"
  # (73101, 73110-73112) works in the areas of its step's markers alone (31473-31476).
  defp condition_met?({@type_in_location, comparison, location_id, _value}, unit) do
    with {x, y, z} <- Map.get(unit, :position),
         {:ok, %{worldId: world} = loc} <- Store.get_world_location(location_id) do
      dx = x - loc.position0
      dy = y - loc.position1
      dz = z - loc.position2
      world == Map.get(unit, :world_id) and yes_no(comparison, :math.sqrt(dx * dx + dy * dy + dz * dz) < loc.radius)
    else
      nil -> :unhandled
      _ -> false
    end
  end

  # CorrectNumberOfItemsInPlayerInventory (51): how many of Item2 `objectId` the player holds,
  # equipped or in the bags, against `value`, any comparison (client 0x14049d280: the
  # inventory count FUN_1403ac840 with the flags 0x303, then the int compare).
  defp condition_met?({@type_item_quantity, comparison, item_id, value}, unit) do
    case item_counts(unit) do
      nil -> :unhandled
      counts -> compare_value(comparison, Map.get(counts, item_id, 0), value)
    end
  end

  # UnitsPathMissionObjectiveIsCompleted (107): as 94 for a path mission: the non-player
  # unit's bit (its QuestChecklistIdx; -1 reads 0) is set in path mission `objectId`'s
  # objective flags (client 0x14049fff0, the mission's vfunc +0x40, field +0x1c). Neither
  # unit a non-player: Equal false, NotEqual true. Reads `:path_missions`.
  defp condition_met?({@type_path_checklist_unit, comparison, mission_id, _value}, unit) do
    other = Map.get(unit, :prerequisite_other_unit)

    cond do
      not player?(unit) ->
        :unhandled

      other == nil or player?(other) ->
        comparison == @not_equal

      true ->
        with_path_mission(unit, mission_id, fn
          nil ->
            yes_no(comparison, false)

          %{progress: progress} ->
            case Map.get(other, :quest_checklist_idx) do
              idx when is_integer(idx) and idx >= 0 ->
                yes_no(comparison, Bitwise.band(progress.objective_flags, Bitwise.bsl(1, Bitwise.band(idx, 31))) != 0)

              _ ->
                yes_no(comparison, false)
            end
        end)
    end
  end

  # ChallengeOnCooldown (125): the challenge `objectId` is on cooldown, Equal, or is not,
  # NotEqual (client 0x14049fac0: the challenge's field +0x34, ServerChallengeUpdate's
  # OnCooldown bit). Reads `:challenges_on_cooldown`.
  defp condition_met?({@type_challenge_on_cooldown, comparison, challenge_id, _value}, unit) do
    case Map.get(unit, :challenges_on_cooldown) do
      nil -> :unhandled
      ids -> yes_no(comparison, challenge_id in ids)
    end
  end

  # UnitIsRace (196): the unit's UnitRace (its row at +0xd0, 0 without one) is `value`,
  # Equal or NotEqual (client 0x14049c520). The values (35, 61, 97, 121, 169, 241-243) are
  # UnitRace ids, a creature's Creature2 unitRaceId (`:unit_race`); which UnitRace a
  # player's unit holds is not known, so a player without `:unit_race` is unhandled. But for
  # the spiders' (149): no player is one. The gas of a Barkblight Egg (70406, prerequisite
  # 19458, "not a spider") spares what hatches from it, and it hurts the scientist who scans
  # the egg (a recording of 2017, mission 1517: youtube WGTdfnKmsKQ, 3:00.7).
  @spiders 149
  defp condition_met?({@type_unit_race, comparison, _object_id, value}, unit) do
    case Map.get(unit, :unit_race) do
      nil when value == @spiders -> yes_no(comparison, false)
      nil -> if player?(unit), do: :unhandled, else: yes_no(comparison, value == 0)
      race -> yes_no(comparison, race == value)
    end
  end

  # PercentageOfUnitShieldCapacity (215): shield x 100 / maximum shield against `value`,
  # any comparison, as floats (client 0x1404a4cf0, the unit's vfuncs +0x70 and +0x78). No
  # maximum: only NotEqual holds, as for VitalPercent.
  defp condition_met?({@type_shield_percent, comparison, _object_id, value}, unit) do
    case {Map.get(unit, :shield) || 0, Map.get(unit, :max_shield) || 0} do
      {shield, max} when max > 0 -> compare_value(comparison, shield * 100.0 / max, value * 1.0)
      _ -> comparison == @not_equal
    end
  end

  # PathMissionObjectiveCompletedCount (110): path mission `objectId`'s completed count
  # against `value`, any comparison (client 0x1404a00e0: the mission's vfunc +0x30 picks
  # the bit count of its objective flags, vfunc +0x48, or the flags as a number, +0x40, as
  # GetNumCompleted does; `Path.Missions.style/1`). A mission the client was not given: 0.
  defp condition_met?({@type_path_mission_count, comparison, mission_id, value}, unit) do
    with_path_mission(unit, mission_id, fn
      nil ->
        compare_value(comparison, 0, value)

      %{row: row, progress: progress} ->
        done =
          if Missions.style(row) == :bits,
            do: Missions.popcount(progress.objective_flags),
            else: progress.objective_flags

        compare_value(comparison, done, value)
    end)
  end

  # PlayerPathMissionObjectiveIsCompleted (220): bit `value` of path mission `objectId`'s
  # objective flags is set, Equal, or is not, NotEqual (client 0x14049fe80: the mission's
  # vfunc +0x50, `1 << value & flags`). A mission the client was not given: Equal false,
  # NotEqual true.
  defp condition_met?({@type_path_mission_objective, comparison, mission_id, index}, unit) do
    with_path_mission(unit, mission_id, fn
      nil ->
        comparison == @not_equal

      %{progress: progress} ->
        yes_no(comparison, Bitwise.band(progress.objective_flags, Bitwise.bsl(1, Bitwise.band(index, 31))) != 0)
    end)
  end

  # AchievementObjectiveCompleted (201): bit `value` of achievement `objectId`'s data is
  # set, Equal, or is not, NotEqual (client 0x14049f810 -> 0x140642a00: bits 0-31 of data0
  # at +0x14, 32-63 of data1 at +0x18; a checklist's rows). An achievement without data
  # reads 0. Reads `:achievement_data` (`Progress.PlayerCache`).
  defp condition_met?({@type_achievement_objective, comparison, achievement_id, index}, unit) do
    case Map.get(unit, :achievement_data) do
      nil ->
        :unhandled

      data ->
        {data0, data1} = Map.get(data, achievement_id, {0, 0})

        set? =
          cond do
            index < 32 -> Bitwise.band(data0, Bitwise.bsl(1, index)) != 0
            index < 64 -> Bitwise.band(data1, Bitwise.bsl(1, index - 32)) != 0
            true -> false
          end

        yes_no(comparison, set?)
    end
  end

  # PublicEventObjectiveState (123): public event objective `objectId`'s count against
  # `value`, any comparison, while its event is active (client 0x1404a09d0: the event's
  # vfunc +0x68, then the objective's vfunc +0x98). The community table says the value
  # can also be the owning team for some objectives; the server reads the count
  # (designed). Reads `:public_event_objective_counts` (`Zone.PublicEvents.unit_view/2`).
  defp condition_met?({@type_public_event_objective_count, comparison, objective_id, value}, unit) do
    case Map.get(unit, :public_event_objective_counts) do
      nil -> :unhandled
      counts -> compare_value(comparison, Map.get(counts, objective_id, 0), value)
    end
  end

  # CreatureOfTypeCreature2IdWithinRange (31): a unit of Creature2 `objectId` is within
  # `value` metres of the unit, Equal, or none is, NotEqual (client 0x14049ed50: the unit
  # list at global +0x6f30, each unit's id vfunc +8, squared distance to the unit's position
  # +0x11e0 against value squared). The zone gives the unit `:creature_near?` (corpses
  # count, as the client keeps them until they respawn).
  defp condition_met?({@type_creature_within_range, comparison, creature_id, range}, unit) do
    with near? when is_function(near?, 3) <- Map.get(unit, :creature_near?),
         {_, _, _} = position <- Map.get(unit, :position) do
      yes_no(comparison, near?.(creature_id, position, range))
    else
      _ -> :unhandled
    end
  end

  # 47 is a state that only retail's server kept: its slot in the client's manager is the empty stub (0x140001ba0),
  # and no table holds its ids. One id is read, 13855: the 28 Prerequisites that name it all ask "not 13855" of a
  # Settler's carry spell (12532 of 36895, 14072 of 39790). Our server never sets it, so it is never on. The other
  # 1,760 conditions of the type stay unhandled.
  defp condition_met?({47, @not_equal, _object_id, 13_855}, _unit), do: true

  # InSubZone (26): the unit's WorldZone is `value` or inside it.
  defp condition_met?({@type_in_sub_zone, comparison, _object_id, zone_id}, %{
         world_zone_id: current
       })
       when is_integer(current) do
    inside? = zone_id in zone_and_parents(current, 0)

    case comparison do
      @equal -> inside?
      @not_equal -> not inside?
      _ -> false
    end
  end

  # InTriggerVolume (27), for the volumes of `@volume_zones`: as InSubZone of that zone, the comparison included.
  defp condition_met?({@type_in_trigger_volume, comparison, _object_id, volume}, unit)
       when is_map_key(@volume_zones, volume),
       do:
         condition_met?(
           {@type_in_sub_zone, comparison, 0, Map.fetch!(@volume_zones, volume)},
           unit
         )

  # And for those of `@volume_worlds`: as World of that world.
  defp condition_met?({@type_in_trigger_volume, comparison, _object_id, volume}, unit)
       when is_map_key(@volume_worlds, volume),
       do: condition_met?({@type_world, comparison, Map.fetch!(@volume_worlds, volume), 0}, unit)

  # And for the one that holds everybody.
  defp condition_met?({@type_in_trigger_volume, comparison, _object_id, @volume_anywhere}, _unit),
    do: comparison == @equal

  # And for the one of `@volume_places`: as in the area of that location.
  defp condition_met?({@type_in_trigger_volume, comparison, _object_id, volume}, unit)
       when is_map_key(@volume_places, volume),
       do: condition_met?({@type_in_location, comparison, Map.fetch!(@volume_places, volume), 0}, unit)

  # RandomPercent (37): a roll of 1 to 100 against `value`.
  defp condition_met?({@type_random_percent, comparison, _object_id, value}, unit),
    do: compare_value(comparison, Map.get(unit, :random_roll) || :rand.uniform(100), value)

  # QuestObjective (68): objective index `value` of quest `objectId` is complete.
  defp condition_met?({@type_quest_objective, comparison, quest_id, index}, %{quests: log}) do
    complete? = BezgelorWorld.Quest.QuestLog.objective_complete?(log, quest_id, index)

    case comparison do
      @equal -> complete?
      @not_equal -> not complete? and BezgelorWorld.Quest.QuestLog.loaded?(log, quest_id)
      _ -> false
    end
  end

  # QuestObjective0-5 (22, 23, 33-36): the progress of objective 0-5 of quest `objectId`.
  defp condition_met?({type, comparison, quest_id, value}, %{quests: log})
       when type in @type_quest_objective_progress do
    index = Enum.find_index(@type_quest_objective_progress, &(&1 == type))

    compare_value(
      comparison,
      BezgelorWorld.Quest.QuestLog.objective_progress(log, quest_id, index),
      value
    )
  end

  # SpellEffect102: the Spell4Effects row `objectId` is active on the unit, that is its Spell4 is an
  # aura of the unit.
  defp condition_met?({@type_spell_effect, comparison, effect_id, _value}, unit) do
    active? =
      case Store.get(:spell4_effects, effect_id) do
        {:ok, %{spellId: spell4_id}} -> spell4_id in Map.get(unit, :auras, [])
        _ -> false
      end

    case comparison do
      @equal -> active?
      @not_equal -> not active?
      _ -> false
    end
  end

  # SpellEffect103 of `@checked_spell_effect_by_other`: the effect `objectId` the other unit put on the unit.
  # Its rows are PersonalDmgHealMod marks, which carry their row, caster and end: one that has run out but
  # that the zone's tick has not taken off yet no longer counts.
  defp condition_met?({:spell_effect_by_other, comparison, effect_id, _value}, unit) do
    other = Map.get(unit, :prerequisite_other)

    case Map.get(unit, :personal_damage_modifiers) do
      nil ->
        :unhandled

      marks ->
        now = System.monotonic_time(:millisecond)

        active? =
          other != nil and
            Enum.any?(
              marks,
              &(&1.effect_id == effect_id and &1.caster_guid == other and
                  not Auras.expired?(&1, now))
            )

        yes_no(comparison, active?)
    end
  end

  # NexusForever PrerequisiteCheckLevel / Race / Class (race and class are on
  # the units quest checks build, see Zone.PlayerQuests).
  defp condition_met?({@type_level, comparison, _object_id, value}, %{level: level})
       when is_integer(level),
       do: compare_value(comparison, level, value)

  # TrueLevel (177, "True level requirement not met"): the unit's own level, which a level scaling
  # would not change (`:true_level` when the unit carries one; Bezgelor scales no level, so it is
  # `:level`). Prerequisite 27883 (TrueLevel >= 30) is the CasterApply of the knock-downs and
  # roots of 59 creature telegraphs (Warpig Barbed Charge, Girrok Hurl Boulder): a creature below
  # level 30 hits without them. Quests 10642/10643 ask for TrueLevel 50.
  defp condition_met?({@type_true_level, comparison, _object_id, value}, %{level: level} = unit)
       when is_integer(level),
       do: compare_value(comparison, Map.get(unit, :true_level) || level, value)

  defp condition_met?({@type_race, comparison, _object_id, value}, %{race: race})
       when comparison in [@equal, @not_equal] and is_integer(race),
       do: compare_value(comparison, race, value)

  defp condition_met?({@type_class, comparison, _object_id, value}, %{class: class})
       when comparison in [@equal, @not_equal] and is_integer(class),
       do: compare_value(comparison, class, value)

  # OtherPrerequisite: another entry met, or not met with NotEqual. The client
  # (FUN_1404a2100, case 11) negates only for comparison 2 and reads every other
  # comparison, 0 included (22 rows), as Equal; NexusForever fails those.
  # A nested id that names no row (0 in 2457, 2461, ...) is not met: the client
  # looks it up and fails, where met?/2 treats 0 as "no prerequisite".
  defp condition_met?({@type_other_prerequisite, @not_equal, id, _value}, unit),
    do: not nested_met?(id, unit)

  defp condition_met?({@type_other_prerequisite, _comparison, id, _value}, unit),
    do: nested_met?(id, unit)

  # QuestState: the quest's state equal / not equal to the value. Needs the
  # player's quest log on the unit (`:quests`, a `BezgelorWorld.Quest.QuestLog`).
  # As the client reads it (FUN_14049f690 with FUN_1405fbc40): a quest the
  # player doesn't have is state 0, and Botched, Mentioned, Abandoned and
  # Ignored (4-7) count as 0 too, so "Equal 0" means "not taken" (103 quests use
  # it, e.g. the pair 4830/4834 that exclude each other). NexusForever compares
  # the raw state, where a missing quest never equals 0. The state of a saved quest that could not be read is not
  # known: neither is met.
  defp condition_met?({@type_quest_state, comparison, quest_id, value}, %{quests: log})
       when comparison in [@equal, @not_equal] do
    state = client_quest_state(BezgelorWorld.Quest.QuestLog.quest_state(log, quest_id))
    met? = if comparison == @equal, do: state == value, else: state != value
    met? and BezgelorWorld.Quest.QuestLog.loaded?(log, quest_id)
  end

  # IsObjectiveActive (NexusForever names the type, no check): the quest (`object`) is
  # Accepted and its objective at index `value` is the one the player is on - unfinished
  # and not held back by a sequential step before it. The three QuestAdvanceObjective rows
  # of Spell4 40566 (quest 7635, steps 1, 3 and 5; prerequisites 14623-14625, value
  # 1, 3, 5) are told apart only by it.
  defp condition_met?({@type_objective_active, comparison, quest_id, value}, %{quests: log})
       when comparison in [@equal, @not_equal] do
    active? = BezgelorWorld.Quest.QuestLog.objective_active?(log, quest_id, value)
    if comparison == @equal, do: active?, else: not active? and BezgelorWorld.Quest.QuestLog.loaded?(log, quest_id)
  end

  # QuestChecklistBit (94, see the moduledoc): the unit's bit in objective `index` of the quest.
  defp condition_met?(
         {@type_checklist_bit, comparison, quest_id, index},
         %{quests: %BezgelorWorld.Quest.QuestLog{quests: quests}, checklist_idx: bit}
       )
       when comparison in [@equal, @not_equal] do
    set? =
      with %{} = quest <- Map.get(quests, quest_id),
           {:ok, info} <- BezgelorWorld.Quest.Info.get(quest_id),
           %{} = objective <- Enum.at(info.objectives, index) do
        BezgelorWorld.Quest.QuestLog.checklist_bit?(quest, objective, index, bit)
      else
        _ -> false
      end

    if comparison == @equal, do: set?, else: not set?
  end

  # The checks achievements read (the unit is `BezgelorWorld.Progress.Engine`'s):

  # NexusForever PrerequisiteCheckPath: the active path (`value`) equals the
  # unit's; NotEqual (14 rows) as the client reads it (FUN_14049fd50).
  defp condition_met?({@type_path, comparison, _object_id, value}, %{path: path})
       when comparison in [@equal, @not_equal] and is_integer(path),
       do: compare_value(comparison, path, value)

  # AchievementState (WildStar64.exe 0x14049f770, case 7 of 0x1404a2100): the completion of
  # achievement `objectId` (1 completed, 0 not) compared with `value`: Equal ==, NotEqual !=,
  # any other comparison false. 397 of the 1096 conditions are "== 0" (not completed):
  # "Learning Your Trades" (9019, 9022, 9023, 9024) is for characters without any Novice
  # tradeskill achievement. NexusForever's check ignores `value` and reads Equal as completed.
  defp condition_met?({@type_achievement_state, comparison, achievement_id, value}, %{
         achievements: done
       })
       when comparison in [@equal, @not_equal] do
    completed = if achievement_id in done, do: 1, else: 0
    compare_value(comparison, completed, value)
  end

  # NexusForever PrerequisiteCheckPurchasedTitle: the title `objectId` is (not) owned.
  defp condition_met?({@type_purchased_title, comparison, title_id, _value}, %{titles: titles})
       when comparison in [@equal, @not_equal],
       do: compare_membership(comparison, title_id, titles)

  # WorldRequirement (not in NexusForever): the unit is (not) in the World
  # `objectId`. Achievements use it to keep a kill count out of instances and
  # battlegrounds; only the first world of an entry is read.
  defp condition_met?({@type_world, comparison, world_id, _value}, %{world_id: current})
       when comparison in [@equal, @not_equal] and is_integer(current),
       do: compare_value(comparison, current, world_id)

  # The type of the map the unit is in (named only, as Unknown240, in NexusForever): World.tbl `type` against
  # `objectId` (client 0x14049e7e0: the current World row, global +0x7258, its fourth field +0x14, 0 without a
  # row; Equal, NotEqual, any other comparison false). 3 is a PvP map, 6 an adventure, 7 and 8 a Warplot, 9 a
  # raid, 11 a dungeon: the failure texts of 30684 ("Can't use in a dungeon, raid, or adventure.") and 30463
  # ("Can't use in a Warplot.") name them, and so do the maps that carry each number.
  defp condition_met?({@type_map_type, comparison, map_type, _value}, %{world_id: world})
       when is_integer(world) do
    current =
      case Store.get_world(world) do
        {:ok, row} -> Map.get(row, :type) || 0
        :error -> 0
      end

    yes_no(comparison, current == map_type)
  end

  # Unknown76 (NexusForever names it only; the client always fails it, so the server decides):
  # read here as a counter an encounter script keeps on the unit, `objectId` naming it and
  # `value` compared with it. Hypothesis from retail combat logs: Blade-Wind's Shock (40599)
  # picks its damage tier with 13638 = 1..4, and its damage steps down as the Thundercall
  # Channelers die, so 13638 counts the Channelers alive (StormtalonsLair.BladeWind sets it).
  # A unit no script gave that counter falls through to `:unhandled`, as before; the type is
  # not in `@handled_types`, so the target prerequisites that use it stay unchecked.
  defp condition_met?({@type_script_counter, comparison, counter, value}, unit) do
    case Map.get(unit, :script_counters, %{}) do
      %{^counter => n} ->
        compare_value(comparison, n, value)

      _ ->
        Logger.debug("Unhandled prerequisite type 76 (no script counter #{counter})")
        :unhandled
    end
  end

  # IsCreature (38) in a prerequisite of `@checked_is_creature`: the unit's Creature2 id against `value`. A player
  # has none: Equal fails, NotEqual holds.
  defp condition_met?({:is_creature, comparison, _object_id, creature_id}, unit)
       when comparison in [@equal, @not_equal],
       do: compare_value(comparison, Map.get(unit, :creature_id), creature_id)

  # The same in any other prerequisite, for the one caller that asks (`met_by_creature?/3`).
  defp condition_met?({@type_is_creature, comparison, _object_id, creature_id}, %{reads_creatures?: true} = unit)
       when comparison in [@equal, @not_equal],
       do: compare_value(comparison, Map.get(unit, :creature_id), creature_id)

  # InPhase (24) in a prerequisite of `@checked_in_phase`: everyone is in the world's one phase.
  defp condition_met?({:in_phase, comparison, _phase, _value}, _unit)
       when comparison in [@equal, @not_equal],
       do: comparison == @equal

  # And in one of `@other_phase`: nobody is in the phase it names.
  defp condition_met?({:other_phase, comparison, _phase, _value}, _unit)
       when comparison in [@equal, @not_equal],
       do: comparison == @not_equal

  # Type 86, "is jumping" (Equal) or not (NotEqual): the client reads bit 0x40 of the unit's movement state flags
  # (+0x1070, case 0x56 of 0x1404a2100). `objectId` and `value` are not read. A player's `:jump` says it
  # (`Zone.Jump`); a unit without one (a creature, a player who has not jumped) is not jumping.
  defp condition_met?({@type_jumping, comparison, _object_id, _value}, unit),
    do: yes_no(comparison, Jump.jumping?(Map.get(unit, :jump)))

  # Type 87, "is moving" (Equal) or not (NotEqual): Hoverboard Sprint Visual lasts on it (9185).
  # Answered only for a unit whose zone says (`moving?`, a hoverboard rider, `Zone.BoardTrail`); not in
  # `@handled_types`, and unhandled for everyone else as before.
  defp condition_met?({@type_moving, comparison, _object_id, _value}, %{moving?: moving?})
       when comparison in [@equal, @not_equal] and is_boolean(moving?),
       do: moving? == (comparison == @equal)

  # LiveEvent167 (the failure text "Live event requirement not met"). The client's own check returns 0, so
  # the server decides: `objectId` is the client's live event id, and the condition holds while an event
  # of ours that carries that id is on (Equal) or off (NotEqual). Winterfest and the SuperMall both carry 14,
  # so 40058 and 40059 (Winterfest's skybox rows, spells 83708 and 83709, zones 122 and 2191) hold while
  # Winterfest runs. SE14's rows name 8 (Shade's Eve), the HA15 flavour auras 52 (the Hoverboard zPrix
  # Invitational). An id none of our events carries (6, 23, 82) stays unhandled: its event is not ours to
  # say. Not in `@handled_types`, so a damage or proxy row's target prerequisite that names it stays
  # unchecked, as it did.
  defp condition_met?({@type_live_event, comparison, live_event_id, _value}, _unit) do
    if LiveEvents.known_live_event_id?(live_event_id),
      do: yes_no(comparison, LiveEvents.live_event_active?(live_event_id)),
      else: :unhandled
  end

  defp condition_met?({type, _comparison, _object_id, _value}, _unit) do
    Logger.debug("Unhandled prerequisite type #{type}")
    :unhandled
  end

  # A condition's type as the clauses read it, for the scoped types.
  defp checked_type(id, @type_is_creature) when id in @checked_is_creature, do: :is_creature
  defp checked_type(id, @type_spell_rank) when id in @checked_spell_rank, do: :spell_rank
  defp checked_type(id, @type_in_phase) when id in @checked_in_phase, do: :in_phase
  defp checked_type(id, @type_in_phase) when id in @other_phase, do: :other_phase

  defp checked_type(id, @type_spell_effect_by_other) when id in @checked_spell_effect_by_other,
    do: :spell_effect_by_other

  defp checked_type(id, @type_unknown50) when id in @checked_under_spell_by_other,
    do: :under_spell_by_other

  defp checked_type(_id, type), do: type

  # A WorldZone and the zones it is inside (parentZoneId), the zone itself first.
  defp zone_and_parents(0, _depth), do: []
  defp zone_and_parents(_zone_id, 16), do: []

  defp zone_and_parents(zone_id, depth) do
    case Store.get(:zones, zone_id) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
        [zone_id | zone_and_parents(parent, depth + 1)]

      _ ->
        [zone_id]
    end
  end

  # A player (entity type 20) or a dead one (23), as the client's checks read unit +0x80.
  defp player?(unit), do: Map.get(unit, :type) == :player or Map.get(unit, :entity_type) in [@entity_type_player, 23]

  # What the database holds of the character or its account; nil, as for a unit without the data, when it could not
  # be read (`BezgelorWorld.Zone.Stored`): neither "has it" nor "has it not" is met then.
  defp stored(unit, what, read) do
    case BezgelorWorld.Zone.Stored.read(what, Map.get(unit, :character_id), read) do
      {:ok, stored} -> stored
      {:error, :unavailable} -> nil
    end
  end

  defp pet_flairs(%{pet_flairs: flairs}), do: flairs

  defp pet_flairs(%{character_id: id} = unit) when is_integer(id),
    do: stored(unit, "pet flairs", fn -> BezgelorDb.PetCustomisations.flairs(id) end)

  defp pet_flairs(_unit), do: nil

  defp known_dye_ramps(%{known_dye_ramps: ramps}), do: ramps

  defp known_dye_ramps(%{account_id: id} = unit) when is_integer(id),
    do: stored(unit, "dyes", fn -> BezgelorWorld.Account.Unlocks.known_ramp_ids(id) end)

  defp known_dye_ramps(_unit), do: nil

  defp checklist_bit_set?(%QuestLog{quests: quests}, quest_id, index, bit) do
    with %{state: state} = quest <- Map.get(quests, quest_id),
         true <- state in [QuestLog.state(:accepted), QuestLog.state(:achieved)],
         {:ok, info} <- BezgelorWorld.Quest.Info.get(quest_id),
         %{} = objective <- Enum.at(info.objectives, index) do
      QuestLog.checklist_bit?(quest, objective, index, bit)
    else
      _ -> false
    end
  end

  defp checklist_bit_set?(_log, _quest_id, _index, _bit), do: false

  defp with_path_mission(unit, mission_id, fun) do
    case Map.get(unit, :path_missions) do
      nil -> :unhandled
      missions -> fun.(Map.get(missions, mission_id))
    end
  end

  # The equipped item ids: `:equipped_items`, else the saved inventory of `:character_id`.
  defp equipped_item_ids(%{equipped_items: items}), do: items
  defp equipped_item_ids(%{character_id: id} = unit) when is_integer(id), do: item_ids(Map.delete(unit, :items), [0])
  defp equipped_item_ids(_unit), do: nil

  # Item2 id => quantity equipped or in the bags: `:item_counts`, else the saved inventory.
  defp item_counts(%{item_counts: counts}), do: counts

  defp item_counts(%{character_id: id} = unit) when is_integer(id) do
    with %{bags: bags} <- stored(unit, "bags", fn -> BezgelorWorld.Inventory.load(id) end) do
      for {location, bag} <- bags, location in [0, 1], {_index, item} <- bag.items, reduce: %{} do
        acc -> Map.update(acc, item.item_id, item.quantity || 1, &(&1 + (item.quantity || 1)))
      end
    end
  end

  defp item_counts(_unit), do: nil

  defp signed32(v) when v >= 0x80000000, do: v - 0x100000000
  defp signed32(v), do: v

  # The item ids on the character: `:items` (a set), else the saved inventory of `:character_id`.
  defp item_ids(unit), do: item_ids(unit, [0, 1])

  # The item ids in the InventoryLocations given (0 equipped, 1 bags, 2 bank). A
  # unit's `:items` are its equipped and bag items, `:bank_items` its bank.
  defp item_ids(%{items: items} = unit, locations) do
    if 2 in locations, do: Enum.concat(items, Map.get(unit, :bank_items) || []), else: items
  end

  defp item_ids(%{character_id: id} = unit, locations) when is_integer(id) do
    with %{bags: bags} <- stored(unit, "bags", fn -> BezgelorWorld.Inventory.load(id) end) do
      for {location, bag} <- bags,
          location in locations,
          {_index, item} <- bag.items,
          into: MapSet.new(),
          do: item.item_id
    end
  end

  defp item_ids(_unit, _locations), do: nil

  # A unit without :aura_stacks: each aura it lists counts 1.
  defp stacks_from_auras(unit) do
    unit |> Map.get(:auras, []) |> Enum.uniq() |> Map.new(&{&1, 1})
  end

  defp nested_met?(id, _unit) when id in [0, nil], do: false
  defp nested_met?(id, unit), do: met?(id, unit)

  defp client_quest_state(state) when state in [1, 2, 3], do: state
  defp client_quest_state(_state), do: 0

  # Is the other unit within PositionalRequirement `id`'s cone round the unit? nil when it can't
  # be told (no other unit, no position or yaw, no row). Flags bit 0 swaps the two units.
  defp positioned?(unit, %{position: _, rotation: _} = other, id) do
    with %{angleCenter: center, angleRange: range} = row <- Store.positional_requirement(id),
         {ref, pos} = if(Bitwise.band(Map.get(row, :flags, 0), 1) == 1, do: {other, unit}, else: {unit, other}),
         %{position: {rx, _, rz}, rotation: {yaw, _, _}} when is_number(yaw) <- ref,
         %{position: {px, _, pz}} <- pos do
      bearing = (:math.atan2(rx - px, rz - pz) - yaw) * 180 / :math.pi()
      angle_apart(bearing, center) <= range / 2
    else
      _ -> nil
    end
  end

  defp positioned?(_unit, _other, _id), do: nil

  defp angle_apart(a, b) do
    d = :math.fmod(a - b, 360.0)
    d = if d < 0, do: d + 360.0, else: d
    min(d, 360.0 - d)
  end

  defp in_target_group?(unit, group) do
    case BezgelorData.Store.get(:target_groups, group) do
      {:ok, %{type: @faction_group} = row} ->
        faction = Map.get(unit, :faction)
        faction not in [nil, 0] and faction in for(i <- 0..6, do: Map.get(row, :"data#{i}", 0))

      _ ->
        creature_id = Map.get(unit, :creature_id)
        is_integer(creature_id) and creature_id in BezgelorData.Paths.target_group_creatures(group)
    end
  end

  defp compare_membership(@equal, object_id, set), do: object_id in set
  defp compare_membership(@not_equal, object_id, set), do: object_id not in set
  defp compare_membership(_comparison, _object_id, _set), do: :unhandled

  # The group table uses character ids. Each player alternates between two unit ids on travel.
  defp same_party?(guid, other) do
    with cid when is_integer(cid) <- EntityId.character_id(guid),
         other_cid when is_integer(other_cid) <- EntityId.character_id(other),
         group when group != nil <- Groups.group_id(cid) do
      Groups.group_id(other_cid) == group
    else
      _ -> false
    end
  end

  # The client's shared tail for yes/no checks (0x1404a22ec): Equal the answer, NotEqual its
  # negation, any other comparison false.
  defp yes_no(@equal, answer), do: answer
  defp yes_no(@not_equal, answer), do: not answer
  defp yes_no(_comparison, _answer), do: false
  # The zone's residence, when the other unit belongs to it, with the player's character id.
  defp other_residence(unit) do
    with cid when is_integer(cid) <- Map.get(unit, :character_id),
         %{residence_id: rid} when is_integer(rid) <- Map.get(unit, :prerequisite_other_unit),
         %{id: ^rid} = residence <- Map.get(unit, :zone_residence) do
      {residence, cid}
    else
      _ -> nil
    end
  end

  # A spell unit is dead when it says so (`alive?: false`, a ghost) or has no health left.
  defp dead?(unit) do
    case Map.get(unit, :alive?) do
      false -> true
      true -> false
      nil -> (Map.get(unit, :health) || 1) <= 0
    end
  end

  # A property the unit does not list has the default of its UnitProperty2 row.
  defp property(properties, id), do: Map.get(properties, id) || Store.unit_property_default(id)

  defp compare_value(@equal, actual, value), do: actual == value
  defp compare_value(@not_equal, actual, value), do: actual != value
  defp compare_value(@greater_or_equal, actual, value), do: actual >= value
  defp compare_value(@greater, actual, value), do: actual > value
  defp compare_value(@less_or_equal, actual, value), do: actual <= value
  defp compare_value(@less, actual, value), do: actual < value
  defp compare_value(_comparison, _actual, _value), do: :unhandled
end
