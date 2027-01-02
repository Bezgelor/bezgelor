defmodule BezgelorWorld.Progress.ScriptedAwards do
  @moduledoc """
  Achievements the retail server's scripts awarded and the client table gives no counter for
  (Achievement type 12, "scripted counters and events": `BezgelorData.AchievementTypes`), so
  nothing in the event stream ever completes them, yet client data reads their state.

  Camp Icefury (quest 3963, "More Important Than Revenge"): the ship controls (Creature2 27196)
  carry `prerequisiteIdAnimState` 12979 = achievement 1296 ("Warbot Wrangler: You defeated the
  Dominion Ultrabot in Northern Wilds", Achievement type 12, zone 35) AND not in the Depart
  interaction. A character without 1296 never had it awarded, so the client's own check of the
  controls never passes. 1296 is awarded when the Warbot guarding the ships (creature 12526, the
  kill objective of quest 3487) dies and when 3487 is handed in; and, for a character that took
  3963 without either (the GM `quest add`, a character that did 3487 before this existed), when
  3963 is accepted.

  Crimson Isle (quest 5594, "Last Resistance", step 8366 "Launch the Transport Ship"): the Ship
  Controls (Creature2 39962) carry `prerequisiteIdAnimState` 10053 = achievement 1730 ("That's One
  Mega Tech!: You destroyed the giant Megatech Warbot in Crimson Isle", Achievement type 12, zone
  622). 1730 is awarded when the Megatech Warbot (creature 31792, the kill of 5594's first step 8249)
  dies.

  Why the click depends on it (client, WildStar64.exe): the unit's activations are rebuilt by
  0x140479560, which first calls 0x14046c4d0. That sets the unit's state word (+0x1900) from the
  creature's AnimState prerequisite: 2 when the client's prerequisite check passes, 1 when it fails.
  At 1 the function returns before it adds any activation; and for a unit with uiFlags 0x80 (the
  consoles have 0xAF) 0x14046c6a0 stops it before the Spell activation (entry 50, the activate spell)
  unless the state is 2 or the unit has a path activation. So a console whose prerequisite names an
  achievement the character lacks shows no cursor and no prompt, and the client never sends
  ClientActivateUnit. Production (2026-12-03): each of the 43 characters who used the Camp Icefury or
  Levian Bay controls held that console's achievement (1296, 1523) before the first use; no character
  holds 1730 and the Crimson Isle controls were never used.

  Everstar Grove, Exo-Lab 71 (a Scientist's scan of the Eldan Information Construct, Creature2 25040, a lore
  target of `BezgelorWorld.Path.LoreScans`): achievement 5459 ("More Information Than You Require", type 12,
  zone 12) and 5361
  ("Information Construct", type 12, zone 1414, the Everstar Grove). A walkthrough video of the zone's
  Scientist missions shows both awarded on that scan. The same construct in the Northern Wilds' Exo-Lab
  729 (world 426) awards 5459 and 3363 (type 12, zone 590): the archive named for that lab's Stratospire.

  Everstar Grove, Flitterfly Chaser (challenge 410): each Everstar Flitterfly (Creature2 28977, "CH410 -
  Everstar Butterfly - Challenge NPC") a player catches is one step of achievement 3505 ("Flitter Flyin'",
  type 12, `value` 6, zone 1414), with or without the challenge running
  (`for_touch/1`, `BezgelorWorld.Scripts.EverstarFlitterfly`).

  Outpost M-13 (the expedition, world 1319): achievement 1937 ("Bug Hunt: Save Outpost M-13 from alien
  parasites", type 12, zone 1582, the title "The Bug Hunter") is awarded when the Hive Queen (Creature2 23513,
  69078 on veteran), the run's last boss, dies: the hive is what the achievement's "alien parasites" are.
  Nothing here awarded it before (a community tester's run).

  Thayd, Crooked Corners: "The Big Cheese" (4245, type 12, zone 122, "You found the hidden shrine in
  Thayd and kneeled before it") is advanced by the AchievementAdvance effect of Spell4 55422 ("Cheesy
  Goodness - Thayd - Flavor Buff - DWS"), and no table says what casts that spell. The achievement's
  text names the emote (/kneel, Emotes 20) and the shrine is the cheese of Crooked Corners (Creature2
  52687, "Thayd Flavor - Cheese - DWS", the same author tag as the spell): a /kneel within the spell's
  own range (Spell4 `max_range`, 10 m) of that unit casts 55422 on the player (`for_emote/1`, the zone's
  `entity_emote`).

  A character whose quest log already shows the step that awards an achievement done keeps it too
  (`for_quest_log/1`): the characters who killed the Warbot before 1730 existed, and those who took
  3963 before 1296 did, get it at their next quest change or zone change.

  Designed (docs/design/designed-values.md, "Scripted achievements"): which events award which
  achievement is derived from the achievement's text and the quest data.
  """

  alias BezgelorWorld.Quest.QuestLog

  # {event kind, id} => achievements awarded
  @awards %{
    {:kill, 12_526} => [1296],
    {:quest_complete, 3487} => [1296],
    {:quest_accepted, 3963} => [1296],
    {:kill, 31_792} => [1730],
    # Outpost M-13: the Hive Queen (23513, 69078 on veteran) ends the run
    {:kill, 23_513} => [1937],
    {:kill, 69_078} => [1937]
  }

  # {world id, creature id} => achievements a Scientist's scan of that unit awards
  @scan_awards %{
    {990, 25_040} => [5459, 5361],
    # The construct of Exo-Lab 729 (Northern Wilds): 5459 and the Caretaker Archive of the
    # Stratospire (3363, type 12, zone 590)
    {426, 25_040} => [5459, 3363]
  }

  # creature id => scripted counters (type 12 with a `value`) one step of which a player's touch of that unit is
  @touch_steps %{
    28_977 => [3505],
    # The Containment Unit's four captured spirits: each shows once its own has been stored
    # (`Scripts.Housing.ContainmentUnit`); the four are Geist Muster (5585)
    66_145 => [5579],
    66_146 => [5582],
    66_147 => [5583],
    66_148 => [5584],
    # The gel in the Corrupted Laboratory's six tubes: each shows once its tube has been filled
    # (`Scripts.Housing.CorruptedLaboratory`)
    63_696 => [5452],
    63_775 => [5453],
    63_776 => [5454],
    63_777 => [5455],
    63_778 => [5456],
    63_779 => [5457]
  }

  # Emotes id => {creature id, Spell4 id}: the spells a player's emote within the spell's range of a unit
  # of that creature casts on the player
  @emote_spells %{
    # /kneel before the Thayd cheese: Cheesy Goodness, which advances "The Big Cheese" (4245)
    20 => [{52_687, 55_422}],
    # "You found the famous Exiles in Thayd and interacted with them" (Celebrity Stalker, 4783) and the
    # same in Illium (4792). Each spell is named "You Emoted Near ..." and advances the achievement
    # whose text names the emote. The two others of these lists are achievements of type 104.
    # /wave at Dorian Walker: Waving at Walker (4778)
    23 => [{53_930, 61_177}, {53_439, 61_177}],
    # /cheer for Queen Myala: Royal Appreciation (4780); for Mondo Zax: Zeal for the Zax (4791)
    28 => [{47_562, 61_184}, {54_796, 61_243}, {52_054, 61_243}],
    # /salute Deadeye Brightland: The Deadeye Salute (4779); Toric Antevian: Tracking Down Toric (4787)
    30 => [{54_065, 61_181}, {45_495, 61_224}],
    # /bow before Judge Kain: Sign of Respect (4781)
    27 => [{47_561, 61_193}],
    # /sigh at Corrigan Doon's jokes: Jovial Jokester (4784)
    1 => [{54_438, 61_211}],
    # /sleep in Malvolio Portius' house: Sleepover at the Mayor's (4790)
    32 => [{40_636, 61_238}]
  }
  # Any emote: "You watched a vidfeed of Artemis Zin" (4785) names none, and its spell is "You Emoted Near Artemis Zin".
  # Her hologram stands in the Illium spaceport.
  @any_emote_spells [{40_628, 61_213}]

  # {quest id, objective index} => achievements a character holding that quest step done has; index
  # nil: holding the quest (Accepted or Achieved).
  @held %{
    {3963, nil} => [1296],
    {5594, 0} => [1730]
  }

  @doc "The achievement ids awarded by the creature `creature_id` dying."
  @spec for_kill(non_neg_integer()) :: [non_neg_integer()]
  def for_kill(creature_id), do: Map.get(@awards, {:kill, creature_id}, [])

  @doc "The achievement ids awarded by handing in quest `quest_id`."
  @spec for_quest_complete(non_neg_integer()) :: [non_neg_integer()]
  def for_quest_complete(quest_id), do: Map.get(@awards, {:quest_complete, quest_id}, [])

  @doc "The achievement ids awarded by accepting quest `quest_id`."
  @spec for_quest_accepted(non_neg_integer()) :: [non_neg_integer()]
  def for_quest_accepted(quest_id), do: Map.get(@awards, {:quest_accepted, quest_id}, [])

  @doc "The achievement ids awarded by a Scientist's scan of creature `creature_id` in world `world_id`."
  @spec for_scan(non_neg_integer() | nil, non_neg_integer()) :: [non_neg_integer()]
  def for_scan(world_id, creature_id), do: Map.get(@scan_awards, {world_id, creature_id}, [])

  @doc "The scripted counters a player's touch of a unit of `creature_id` advances by one."
  @spec for_touch(non_neg_integer()) :: [non_neg_integer()]
  def for_touch(creature_id), do: Map.get(@touch_steps, creature_id, [])

  @doc """
  The `{creature id, Spell4 id}` pairs for emote `emote_id` (an Emotes id): the player who plays it
  within the spell's `max_range` of a unit of that creature has the spell cast on them.
  """
  @spec for_emote(non_neg_integer()) :: [{non_neg_integer(), non_neg_integer()}]
  def for_emote(emote_id), do: Map.get(@emote_spells, emote_id, []) ++ @any_emote_spells

  @doc "The achievement ids a character with quest log `log` holds by the steps it shows done."
  @spec for_quest_log(QuestLog.t()) :: [non_neg_integer()]
  def for_quest_log(%QuestLog{} = log) do
    held =
      for {{quest_id, index}, ids} <- @held, held?(log, quest_id, index), id <- ids, do: id

    Enum.uniq(held)
  end

  def for_quest_log(_log), do: []

  @doc "Every achievement id a rule here awards."
  @spec achievement_ids() :: [non_neg_integer()]
  def achievement_ids,
    do:
      Enum.uniq(
        List.flatten(Map.values(@awards) ++ Map.values(@held) ++ Map.values(@scan_awards) ++ Map.values(@touch_steps))
      )

  defp held?(log, quest_id, nil),
    do:
      QuestLog.quest_state(log, quest_id) in [
        QuestLog.state(:accepted),
        QuestLog.state(:achieved)
      ]

  defp held?(log, quest_id, index), do: QuestLog.objective_complete?(log, quest_id, index)
end
