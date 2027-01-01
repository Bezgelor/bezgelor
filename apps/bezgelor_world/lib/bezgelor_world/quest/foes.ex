defmodule BezgelorWorld.Quest.Foes do
  @moduledoc """
  Quest foes: creatures a quest asks the player to kill whose own faction keeps the player from
  fighting them. Retail turned them with a script; the server turns them when the quest needs it.

  "The Face of Justice" (6591, Dominion, level 7) asks the player to confront Pyrius Octavian and then
  to kill him (QuestObjective 16170, ActivateEntity of TargetGroup 6299; then 10256, KillCreature
  51440, sequential). Creature2 51440 is "Pyrius Octavian - Q6591 Combat Evil Guy - Script Spawned":
  a copy of the quest giver 30256 made for the fight, still of Faction2 170 "Dominion NPC", which a
  Dominion player sees as Beloved (the player's own row 166 -> 170 is level 10). The client will not
  let the player attack a friendly unit and the server refuses the hit (`Faction.units_hostile?/2`),
  so the kill never happened (report bot6, all six Dominion lanes).

  The rule (designed, docs/design/designed-values.md, Quests): while a player has a quest of one
  side (Quest2 `questPlayerFactionEnum` 0 Exile or 1 Dominion) whose kill objective (KillCreature 2,
  KillTargetGroup(s) 8 and 16, kill cluster 15) is active (`QuestLog.objective_active?/3`: the
  quest is Accepted, the objective unfinished and not waiting on a sequential step), each live unit of
  a creature that objective counts and that the player cannot fight (`turn?/2`) turns to Faction2 218
  "Hates Player" (`turned_faction/0`): the player sees it as neutral (no row of the player factions
  names 218 or its parent 164), so it can be targeted and fought, and its own rows (218 -> 165 Player,
  level 0) make it attack (`Zone.QuestFoes`). A quest for both sides is left alone: a unit friendly to
  one side is the other side's foe there, not a turncoat.

  A kill waits for a scan of the same creature: no creature is wanted while an earlier objective of
  the same quest (`awaits_activation?/5`) asks the player to activate, use or scan it and is not yet
  done. "Outing the Mole" (7658, Dominion, level 20) scans its team and then eliminates the mole:
  QuestObjective 13944 (index 0) "Scan personnel inside the Gold Legion Listening Post" is an
  ActivateEntity of Fort Communications Specialist 37723, and 13958 (index 1) is a hidden KillCreature
  37723 that is not sequential. By the rule above the five specialists of the Gold Legion Listening
  Post (Faction2 170, friendly to a Dominion player) turned the moment the quest was accepted and
  attacked, and the player killed them before ever scanning one: 13944 stayed at 0/1 and the quest
  could not be finished (report 2677, level 19 Dominion in Auroria). Retail's own order is in the
  quest text, "Scan his team to discover the mole's identity and then eliminate that spy", and in the
  objectives' order; the specialists' Spell4 40662 even sets Faction2 218 on its target, 3 s after the
  reading. Once the scan is done the kill is wanted as any other, and `Zone.QuestFoes` re-evaluates
  the zone on the objective change (a scan credits like any activation).

  A creature a script turns itself (`turns:` of its binding, `BezgelorWorld.Script`) is wanted by no kill here: Agent
  Lazilo and Agent Zero of "Kill the Double Agent" (5080) talk first (`BezgelorWorld.Scripts.DoubleAgents`).

  Faction 218 is the hostile faction Creature2 itself uses for "Hates Player" units, and the
  captures show retail spawning units on a faction other than their Creature2 row (the Air
  Bursterbot 53057, Creature2 218, captured on 170); which faction 6591's script set is not known.
  """

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Info, KillClusters, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Script.Registry

  # QuestObjectiveType: KillCreature, KillTargetGroups, kill cluster, KillTargetGroup. Not 46, which names a rank and no
  # creature (`ObjectiveRules`).
  @kill_types [2, 8, 15, 16]
  # QuestObjectiveTypes an activation, use or scan credits (`ObjectiveRules.matches?/3` with
  # `{:activate, creature}`): ActivateEntity, ActivateEntity2, Unknown10, SucceedCSI, the target-group
  # checklists, GatherResource, ActivateTargetGroup, ClientSideInteraction and VirtualCollect.
  @activation_types [5, 9, 10, 12, 14, 21, 23, 28, 32]
  # Quest2 questPlayerFactionEnum of a quest for one side: 0 Exile, 1 Dominion.
  @one_side [0, 1]
  # Faction2 "Hates Player" (parent 164 NPC).
  @turned_faction 218

  @doc "The QuestObjectiveTypes of a kill: KillCreature, KillTargetGroups, kill cluster, KillTargetGroup."
  @spec kill_types() :: [non_neg_integer()]
  def kill_types, do: @kill_types

  @doc "The QuestObjectiveTypes an activation, use or scan credits (`activation_targets/1`)."
  @spec activation_types() :: [non_neg_integer()]
  def activation_types, do: @activation_types

  @doc "The faction a quest foe turns to: Faction2 218 \"Hates Player\"."
  @spec turned_faction() :: non_neg_integer()
  def turned_faction, do: @turned_faction

  @doc """
  The creature ids the active kill objectives of the log's one-side quests count: the units the
  player may need turned (`turn?/2` decides for each unit). A kill objective whose creature an
  earlier, unfinished objective of the quest asks the player to activate, use or scan counts nothing
  yet (`awaits_activation?/5`).
  """
  @spec wanted(QuestLog.t() | nil) :: MapSet.t(non_neg_integer())
  def wanted(%QuestLog{quests: quests} = log) do
    for {quest_id, %{state: state}} <- quests,
        state == QuestLog.state(:accepted),
        {:ok, info} <- [Info.get(quest_id)],
        Info.field(info, :questPlayerFactionEnum) in @one_side,
        {objective, index} <- Enum.with_index(info.objectives),
        objective.type in @kill_types,
        QuestLog.objective_active?(log, quest_id, index),
        id <- targets(objective),
        not awaits_activation?(log, quest_id, info, index, id),
        not Registry.scripted_turn?(id),
        into: MapSet.new(),
        do: id
  end

  def wanted(_log), do: MapSet.new()

  # A kill of `creature` waits while an earlier objective of the quest (a lower index) that is not
  # done names the same creature to activate, use or scan: "Scan his team ... and then eliminate that
  # spy" (7658: 13944 scans the specialists, 13958 kills the mole). The specialists' Spell4 40662 sets
  # their faction 218 three seconds after the reading (designed: not modelled, the turn does it).
  # An optional earlier step holds nothing: the player may skip it (`QuestLog.can_update?/4`).
  defp awaits_activation?(log, quest_id, info, index, creature) do
    info.objectives
    |> Enum.take(index)
    |> Enum.with_index()
    |> Enum.any?(fn {earlier, i} ->
      earlier.type in @activation_types and not Info.optional?(earlier) and
        creature in activation_targets(earlier) and
        not QuestLog.objective_complete?(log, quest_id, i)
    end)
  end

  @doc """
  The creatures an objective asks the player to activate, use or scan (one of `activation_types/0`):
  its `data` when that is a Creature2, and the members of its `data` and of its TargetGroup when they
  are TargetGroups (as `targets/1` reads a kill's).
  """
  @spec activation_targets(map()) :: [non_neg_integer()]
  def activation_targets(%{type: type} = objective) when type in @activation_types do
    data = Map.get(objective, :data, 0) || 0
    tg = Map.get(objective, :target_group, 0) || 0

    named = if creature?(data), do: [data], else: Paths.target_group_creatures(data)

    (named ++ Paths.target_group_creatures(tg))
    |> Enum.uniq()
    |> Enum.filter(&(is_integer(&1) and &1 > 0))
  end

  def activation_targets(_objective), do: []

  defp creature?(id),
    do: is_integer(id) and id > 0 and match?({:ok, _}, Store.get_creature_full(id))

  @doc """
  The creatures a kill of which advances `objective` (a `Quest.Info` objective of a kill type):
  `data` and the members of `data` and of its TargetGroup, or the units of a kill cluster
  (`BezgelorWorld.Quest.KillClusters.units/1`), as `ObjectiveRules.matches?/3` counts a kill.
  """
  @spec targets(map()) :: [non_neg_integer()]
  def targets(%{type: type} = objective) when type in @kill_types do
    data = Map.get(objective, :data, 0) || 0
    tg = Map.get(objective, :target_group, 0) || 0

    ([data | Paths.target_group_creatures(data)] ++
       Paths.target_group_creatures(tg) ++
       faction_group_creatures(objective, data) ++ KillClusters.units(objective))
    |> Enum.uniq()
    |> Enum.filter(&(is_integer(&1) and &1 > 0))
    |> Enum.filter(&ObjectiveRules.matches?(objective, {:kill, &1}, Relations.target_groups(&1)))
  end

  def targets(_objective), do: []

  # A KillTargetGroup(s) objective whose `data` is a FactionIdGroup counts the creatures of those
  # factions ("Unfortunate Force" 6577: group 3513 = the Stormseeker Pell faction 1018).
  defp faction_group_creatures(%{type: type}, data) when type in [8, 16] and data != 0,
    do: Relations.faction_group_creatures(data)

  defp faction_group_creatures(_objective, _data), do: []

  @doc """
  Does creature unit `creature` (a spell unit: `:faction`, `:creature_id`, `:vendor?`) need turning
  for player unit `player` (`:faction`, `:reputation`)? When the player can't fight it
  (`Faction.units_hostile?/2`), unless it is a service NPC (a quest giver or receiver, a vendor):
  turning one would take it from everyone else's quests. Nor a captive or object the player frees
  or uses (`Faction.freed_by_use?/1`): a kill objective that names one, which is then no kill target,
  reaches it by a stray group ("Securing the Area", 3797, and the Captive Exile Soldier 12537). Nor a
  unit a holdout asks the player to protect, a Soldier's or a quest's (`Faction.protected_defender?/1`):
  Northern Wilds' Injured Survivors are named by a kill-or-use objective of 3928.
  """
  @spec turn?(map(), map()) :: boolean()
  def turn?(player, creature) do
    not Faction.units_hostile?(
      Map.put(player, :type, :player),
      Map.put(creature, :type, :creature)
    ) and
      not Faction.service_npc?(creature) and
      not Faction.protected_defender?(creature) and
      not Faction.freed_by_use?(Map.get(creature, :creature_id))
  end
end
