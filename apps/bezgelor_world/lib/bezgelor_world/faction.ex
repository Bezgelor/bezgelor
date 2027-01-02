defmodule BezgelorWorld.Faction do
  @moduledoc """
  Faction dispositions, ported from NexusForever `FactionManager`, `FactionNode`
  and `WorldEntity.GetDispositionTo` (non-player side).

  Factions form a tree (Faction2.faction2IdParent). A Faction2Relationship row
  gives a faction a friendship level towards another faction and all of that
  faction's descendants. A unit's disposition to a faction is found by walking
  the target faction and its ancestors for a friendship towards the unit's own
  faction, then the unit's faction and its ancestors for a friendship towards
  the target; with neither, it is neutral.

  ## The client's rule, and fights between a player and a creature

  The client computes a disposition differently (`client_level/3`): only the
  unit's own side counts. For the player, its reputation comes first: the
  faction table's callback (0x1403cac00) looks the target faction up in the
  reputation overrides (ServerReputationOverrideAdd) and then in the reputation
  list the server sent (ServerPlayerCreate, ServerReputationUpdate); the first
  of the target and its ancestors with an amount gives the level on the
  reputation ladder (0x1407a2a00). There is no default standing table: a
  faction the player has no amount with falls through to the rows below (and a
  new reputation entry starts from that row level, 0x140787690). `CFactionTable::GetFactionLevel` (client 0x140787760,
  vtable 0x140b77da0 + 0x28) looks for a relationship row *of the unit's own
  faction or an ancestor* towards the other faction or one of its ancestors
  (outer loop over the other faction's ancestors). A CFactionData takes
  the rows that name it on either side and keys them by the other faction (0x1407171f0, called for both at 0x140716f5f and
  0x140716f74); `client_level/3` reads only the rows of its own faction. What that leaves out matters for a faction
  whose own row is friendly to one side of the players alone (`friend_of_one_side?/2`).
  With no row the level is Beloved (10) for the unit's own faction and Neutral
  (5) for any other; 0 to 2 is hostile, 3 to 7 neutral, 8 to 10 friendly
  (0x140787830). `Unit::GetDispositionTo` (0x14045a950) asks the unit's faction
  table this about the other unit's faction, and the Lua `Unit:GetDispositionTo`
  (0x140654830) turns the question around whenever the other unit is the
  player, so what the client shows and lets the player target is always the
  player's own view.

  Players' factions have rows towards very few factions (the other side and its
  NPCs, their own side's NPCs), so a player sees a "Friendly To All" (219) unit
  as neutral: attackable. That is how the New Player Experience's Sim-Turret
  (73494/74862) and Virtual Eldan Defense Construct (73499), and the other 219
  kill targets in Quest2 (the "Exact Change 4.0", the Silverscale Dreadnaught,
  Firewalker Jarrok), could be fought, while their own view (219 is Beloved with
  165 and 164) keeps them from attacking anyone first.

  The same holds for the "X Friendly" local factions (Lopp Friendly 363,
  Protostar 255, ...): their rows are friendly towards players, the players'
  rows don't name them, so without reputation the client sees their quest
  givers and vendors as neutral too.

  `units_hostile?/2` uses that player's view (with the player's reputation,
  `Progress.ReputationCache`) for any hit between a player (or a player's pet)
  and a creature, in both directions, with two designed additions for a
  creature the player sees as *neutral*: a service NPC (a quest giver or
  receiver, or a vendor) can't be fought, and (owner decision, 2026-10-14)
  neither can a creature of a local or reputation faction the player has no
  reputation with (`at_peace?/3`), as players remember the starting areas'
  locals. Friendly To All (219) counts as one of them (2026-10-22, report 26):
  of its creatures, only those some content asks the player to kill
  (`kill_target?/1`) can be fought.
  Between creatures, and for a creature's own aggression
  (`Zone.CreatureCombat`), the NexusForever rule above stays (designed:
  docs/design/designed-values.md, Combat: creatures).
  """

  alias BezgelorData.Store
  alias BezgelorWorld.PublicEvent.Definitions

  @type disposition :: :hostile | :neutral | :friendly

  # FactionLevel: Reviled 0 .. Disliked 3, Wary 4, Neutral 5 .. Popular 8 .. Beloved 10
  @level_disliked 3
  @level_neutral 5
  @level_popular 8
  @level_beloved 10

  @doc """
  Disposition of a unit of faction `own` towards faction `target`. With no row either way, a unit is friendly
  towards its own faction (the client's Beloved, `client_level/3`; NexusForever answers neutral, which let a
  boss's area spell hurt its own adds) and neutral towards any other.
  """
  @spec disposition(non_neg_integer(), non_neg_integer()) :: disposition()
  def disposition(own, target) do
    with :error <- friendship_up(target, line(own)),
         :error <- friendship_up(own, line(target)) do
      if own == target, do: :friendly, else: :neutral
    else
      {:ok, level} -> level_disposition(level)
    end
  end

  @doc """
  Can a unit of faction `attacker` attack a unit of faction `victim`?
  NexusForever `UnitEntity.CanAttack`: anything not friendly.
  """
  @spec can_attack?(non_neg_integer(), non_neg_integer()) :: boolean()
  def can_attack?(attacker, victim), do: disposition(attacker, victim) != :friendly

  @doc """
  The client's faction level (0..10) of a unit of faction `own` towards
  faction `target` (`CFactionTable::GetFactionLevel`, see the module doc).

  For a player, `reputation` (`Faction2 id -> amount`, what the server sent
  it) comes first: its amount with `target` or the nearest ancestor that has
  one, as a level on the client's ladder (`Progress.Reputation.level/1`; the
  client's callback 0x1403cac00 reads the reputation overrides, then the
  reputation list). Then the first relationship row of `own` or an ancestor
  towards `target` or an ancestor (the target's ancestors outermost), else 10
  when both are the same faction and 5 otherwise.
  """
  @spec client_level(non_neg_integer(), non_neg_integer(), map()) :: non_neg_integer()
  def client_level(own, target, reputation \\ %{}) do
    target_chain = ancestors(target)

    reputation_level(target_chain, reputation) ||
      Enum.find_value(target_chain, fn t -> Enum.find_value(ancestors(own), &own_row_level(&1, t)) end) ||
      if(own == target, do: @level_beloved, else: @level_neutral)
  end

  @doc "The client's disposition of a unit of faction `own` towards faction `target` (`client_level/3`)."
  @spec client_disposition(non_neg_integer(), non_neg_integer(), map()) :: disposition()
  def client_disposition(own, target, reputation \\ %{}), do: level_disposition(client_level(own, target, reputation))

  @doc """
  Can `attacker` hurt `victim` as far as factions go? Both are spell units
  (`:faction`, `:type`, `:reputation` for a player, `:owner_guid` for a pet,
  `:creature_id` and `:vendor?` for a creature).

  Between a player (or a player's pet) and a creature, in either direction, the
  player's view of the creature's faction (the client's rule,
  `client_disposition/3`, with the player's reputation) decides: hostile, yes;
  friendly, no; neutral, yes unless the creature is a service NPC
  (`service_npc?/1`) or one of a local faction the player has no reputation
  with (`at_peace?/3`); both designed, see the module doc. Between two
  creatures: NexusForever's `target.CanAttack(caster)`, `can_attack?(victim,
  attacker)`. Between two player sides (a player or a player's pet on each):
  never, whatever their factions. A pet counts as its owner there, and players
  against players are the duel and PvP rules' business (`Zone.Duels.hostile?/2`,
  `Pvp.Combat.hostile?/2`, which the checks of damage, `Spell.Caster`, and of
  crowd control, `Spell.AuraEffects`, ask before this).
  """
  @spec units_hostile?(map(), map()) :: boolean()
  def units_hostile?(attacker, victim) do
    # (166 for a unit without one, as the spell code always defaulted.)
    a = Map.get(attacker, :faction) || 166
    v = Map.get(victim, :faction) || 166

    case {player_side?(attacker), player_side?(victim)} do
      {true, false} -> player_may_fight?(a, Map.get(attacker, :reputation) || %{}, victim, :player)
      {false, true} -> player_may_fight?(v, Map.get(victim, :reputation) || %{}, attacker, :creature)
      {true, true} -> false
      {false, false} -> can_attack?(v, a)
    end
  end

  # A Friendly To All creature at peace with the player can't be hurt by the player, but its
  # own spells still reach the player: 219 units never start a fight (`Zone.CreatureCombat`
  # keeps NexusForever's rule), so what they cast is scripted on purpose (the New Player
  # Experience's mines, the environmental traps and hazards). Designed (2026-10-22).
  defp player_may_fight?(player_faction, reputation, creature, attacker) do
    # An escort's protection is against the player's damage only: its own spells still reach.
    if protected_defender?(creature) or (attacker == :player and protected_escort?(creature)),
      do: false,
      else: disposition_may_fight?(player_faction, reputation, creature, attacker)
  end

  # "Generic Soldier Faction - Aggressive": a unit of it is a foe, also where a record would name it among those to defend.
  @soldier_aggressive 1084

  @doc "Build the creature sets the checks below read, now, not in the first zone to ask."
  @spec warm() :: :ok
  def warm do
    holdout_defenders()
    Definitions.defended_creatures()
    escort_walkers()
    kill_targets()
    :ok
  end

  # The units a holdout asks the player to protect, a Soldier's or a quest's (the `defenders` of
  # `BezgelorData.QuestHoldouts`): a player can't hurt them and they never turn on a player. A
  # Soldier's faction ("Generic Soldier Faction - Friendly" 1086) reads neutral, so an area hit used
  # to damage one, it attacked the Soldier back and the holdout was lost (reports 83, 716, 1195,
  # 1270). The protection is against players and their pets only: the wave's attackers can still fight
  # them. Whatever `kill_target?/1` says: Northern Wilds' Injured Survivors are named by a kill-or-use
  # quest objective, and a quest holdout's defenders can be the targets of another quest's step. No
  # defend unit has a captured world spawn. Designed.
  #
  # The units a public event asks to keep alive (`Definitions.defended_creatures/0`: the citizens of A Ravenous
  # Rescue) are protected in the same way: what counts there is what the event's enemies do. Designed.
  @doc false
  def protected_defender?(creature) do
    creature_id = Map.get(creature, :creature_id)

    is_integer(creature_id) and
      ((MapSet.member?(holdout_defenders(), creature_id) and
          Map.get(creature, :faction) != @soldier_aggressive) or
         MapSet.member?(Definitions.defended_creatures(), creature_id))
  end

  defp holdout_defenders do
    case :persistent_term.get({__MODULE__, :holdout_defenders}, nil) do
      nil ->
        set =
          MapSet.union(
            BezgelorData.Paths.holdout_defenders(),
            BezgelorData.QuestHoldouts.defenders()
          )

        if MapSet.size(set) > 0, do: :persistent_term.put({__MODULE__, :holdout_defenders}, set)
        set

      set ->
        set
    end
  end

  # A Friendly To All unit that an escort walks (escort_routes.json): the player escorting it
  # could kill it, since nothing makes it a service NPC or a local faction ("Fair Trade" 6588,
  # the Stormseeker Arcanist 31223; reports 1111, 1233, 1823). A player can't hurt it. No quest
  # objective counts the kill of such a walker, so `kill_target?/1` is not asked. Walkers of other factions keep their faction's answer. Designed.
  @doc false
  def protected_escort?(creature) do
    creature_id = Map.get(creature, :creature_id)

    is_integer(creature_id) and friendly_to_all?(creature) and
      MapSet.member?(escort_walkers(), creature_id)
  end

  defp escort_walkers do
    case :persistent_term.get({__MODULE__, :escort_walkers}, nil) do
      nil ->
        set =
          for %{kind: kind, creature_id: id} = route <- Store.escort_routes(),
              to_string(kind) == "escort",
              walker <- [id | Map.get(route, :copies) || []],
              into: MapSet.new(),
              do: walker

        if MapSet.size(set) > 0, do: :persistent_term.put({__MODULE__, :escort_walkers}, set)
        set

      set ->
        set
    end
  end

  defp disposition_may_fight?(player_faction, reputation, creature, attacker) do
    case client_disposition(player_faction, Map.get(creature, :faction) || 166, reputation) do
      :hostile ->
        true

      :friendly ->
        false

      :neutral ->
        not service_npc?(creature) and
          not (at_peace?(player_faction, reputation, creature) and
                 not (attacker == :creature and friendly_to_all?(creature)))
    end
  end

  # Faction2 "Friendly To All".
  @friendly_to_all 219

  defp friendly_to_all?(creature), do: @friendly_to_all in ancestors(Map.get(creature, :faction) || 0)

  @doc "Is `faction_id` Friendly To All (219) or a child of it?"
  @spec friendly_to_all_faction?(non_neg_integer() | nil) :: boolean()
  def friendly_to_all_faction?(faction_id), do: friendly_to_all?(%{faction: faction_id})

  @doc """
  Is a creature the player sees as neutral one of a faction it is at peace
  with? Owner decision (2026-10-14; designed): a creature whose faction (or a
  parent) is a local faction (its own rows are friendly towards the player,
  like Protostar 255 or Lopp Friendly 363) or a reputation faction
  (`Progress.Reputation.reputation_faction?/1`) can't be fought while the
  player has no reputation amount with it or a parent. A reputation that has
  fallen to hostile makes the player's view hostile, so the creature can be
  fought again. A creature that some content asks the player to kill is not at
  peace (`kill_target?/1`); where its faction is friendly to the player's side
  and not to the other, only content that asks the player's side counts
  (`friend_of_one_side?/2`, `kill_target?/2`).

  "Friendly To All" (219) is such a faction: its own rows are Beloved towards
  165, the parent of both player factions. Its creatures are at peace too
  (report 26: a Crash Survivor 11172 standing by a yeti took a Medic's
  Discharge and fought back), so only the ones some content asks the player
  to kill can be fought (`kill_target?/1`: the New Player Experience's
  Sim-Turrets and construct, Exact Change 4.0, the Q5905 Skeledroids, ...; not
  the captives the player is sent to free, reports 84 and 168).
  Designed (2026-10-22), replacing the 2026-10-14 reading that kept every 219
  creature fightable. For 219 the peace is one way (`units_hostile?/2`): the
  player can't hurt such a creature, but its own spells, which are scripted
  (219 units never start a fight), still reach the player: the New Player
  Experience's mines, the environmental traps.
  """
  @spec at_peace?(non_neg_integer(), map(), map()) :: boolean()
  def at_peace?(player_faction, reputation, creature) do
    faction = Map.get(creature, :faction) || 0
    chain = ancestors(faction)

    reputation_level(chain, reputation) == nil and
      not asked_of?(faction, player_faction, Map.get(creature, :creature_id)) and
      (client_level(faction, player_faction) >= @level_popular or
         Enum.any?(chain, &BezgelorWorld.Progress.Reputation.reputation_faction?/1))
  end

  # Does some content ask a player of this side to kill the creature?
  defp asked_of?(faction, player_faction, creature_id) do
    case Map.get(kill_targets(), creature_id) do
      nil -> false
      sides -> player_faction in sides or not friend_of_one_side?(faction, player_faction)
    end
  end

  # Faction2 "Dominion" and "Exile", the factions of the players.
  @sides %{166 => 167, 167 => 166}

  @doc """
  Is `faction` friendly by its own rows to the side of `player_faction`, and not to the other side? Then a kill step of the
  other side's quests alone (`kill_target?/2`) says nothing to its friends, whose client shows it friendly (the row is keyed
  from both sides there, see the module doc). The captives of "Psychic Rescue in Progress": the
  Dominion's (1250, friendly to 166) are freed in 9063 and killed in 9122, the Exiles' (1251, friendly to 167) the other
  way round. A faction friendly to both sides (Friendly To All) is none.
  """
  @spec friend_of_one_side?(non_neg_integer(), non_neg_integer()) :: boolean()
  def friend_of_one_side?(faction, player_faction) when is_map_key(@sides, player_faction) do
    client_level(faction, player_faction) >= @level_popular and
      client_level(faction, @sides[player_faction]) < @level_popular
  end

  def friend_of_one_side?(_faction, _player_faction), do: false

  @doc """
  Does some content ask the player to kill this creature? A creature whose kill
  advances a quest objective (`Quest.ObjectiveRules.matches?/3` with a kill:
  KillCreature, KillTargetGroup(s), the kill cluster type, VirtualCollect, a
  kill-or-use ActivateEntity group, ...; a unit fought with a step that only another
  unit's death ends, `fought_without_credit?/3`; not a Friendly To All unit with an
  activate spell that an ActivateEntity objective names, which the player frees
  or uses: `freed_by_use?/1`), counts for a challenge (Combat,
  General, Item and Collect target groups, `Challenge.creature_groups/1`) or a
  public event's kill objective (KillTargetGroup, KillClusterTargetGroup, or a unit of the event our
  definition of it credits for one), or
  that a Soldier holdout or a quest's sends at the player (its waves and bosses), or a wave of an expedition
  (`BezgelorData.Instances.wave_attackers/0`: Exact Change 3.0 of Space Madness's lab, 46483, and 3.1, 69204, on veteran).
  Not a Friendly To All unit a quest has the player free from an object before the kill (Firewalker
  Jarrok in his cage, 3166): `Quest.Foes` turns it when that step opens; nor one a quest
  has the player help and talk to (the Injured Soldiers of 7667).
  """
  @spec kill_target?(integer() | nil) :: boolean()
  def kill_target?(creature_id) when is_integer(creature_id),
    do: is_map_key(kill_targets(), creature_id)

  def kill_target?(_), do: false

  @doc """
  Does some content ask a player of `player_faction` to kill this creature (`kill_target?/1`)? No when only quests for the
  other side do (Quest2 questPlayerFactionEnum). A challenge, a public event, a holdout and a Soldier mission ask both
  sides. So do a kill cluster step (`Quest.KillClusters`) and the kills of our own list
  (`Quest.ObjectiveRules.designed_kill_units/0`), whichever side their quest is for.
  """
  @spec kill_target?(integer() | nil, non_neg_integer()) :: boolean()
  def kill_target?(creature_id, player_faction),
    do: player_faction in Map.get(kill_targets(), creature_id, [])

  # Quest2 questPlayerFactionEnum of a quest for one side (0 Exile, 1 Dominion), as the players' factions.
  @quest_sides %{0 => [167], 1 => [166]}
  @both_sides [166, 167]

  @doc """
  Is this spell unit a target dummy: its spawn says so (`training_dummy: true`, a home's), or its Creature2
  is a "Target Dummy" by the client's internal name (`description`)? Most of those a player can hit are neutral:
  faction 1277 "Neutral to Players, Friendly to NPCs" (Everstar Grove 30006, Celestion 34600, the Holo-Targets) or
  none (2958 and the other global ones, which stand nowhere). Designed, for spells that leave neutral
  bystanders alone (`Spell.Caster`, Pounce); it does not make a unit attackable.
  """
  @spec target_dummy?(map()) :: boolean()
  def target_dummy?(%{spawn_def: %{training_dummy: true}}), do: true

  def target_dummy?(%{creature_id: id}) when is_integer(id) do
    case Store.get_creature_full(id) do
      {:ok, row} -> String.contains?(Map.get(row, :description) || "", "Target Dummy")
      _ -> false
    end
  end

  def target_dummy?(_unit), do: false

  # `%{creature_id => [the player factions asked]}`, built once from the static tables (a few thousand objectives).
  defp kill_targets do
    case :persistent_term.get({__MODULE__, :kill_targets}, nil) do
      nil ->
        both =
          BezgelorWorld.Quest.ObjectiveRules.designed_kill_units()
          |> MapSet.union(BezgelorWorld.Quest.KillClusters.all_units())
          |> MapSet.union(challenge_kill_targets())
          |> MapSet.union(event_kill_targets())
          |> MapSet.union(event_kill_units())
          |> MapSet.union(BezgelorData.Paths.holdout_attackers())
          |> MapSet.union(BezgelorData.QuestHoldouts.attackers())
          |> MapSet.union(BezgelorData.Instances.wave_attackers())
          |> MapSet.union(BezgelorData.Paths.soldier_kill_targets())
          |> Map.new(&{&1, @both_sides})

        targets = Map.merge(quest_kill_targets(), both)
        if map_size(targets) > 0, do: :persistent_term.put({__MODULE__, :kill_targets}, targets)
        targets

      targets ->
        targets
    end
  end

  # The player factions a quest objective is for, by QuestObjective id: the sides of the quests that have it.
  defp objective_sides(infos) do
    for info <- infos,
        side = BezgelorWorld.Quest.Info.field(info, :questPlayerFactionEnum),
        sides = Map.get(@quest_sides, side, @both_sides),
        objective <- info.objectives,
        reduce: %{},
        do: (acc -> Map.update(acc, objective.id, sides, &Enum.uniq(&1 ++ sides)))
  end

  # QuestObjectiveType ActivateEntity: its kill-or-use rule (`Quest.ObjectiveRules`) counts a kill too.
  @activate_entity 5

  defp quest_kill_targets do
    # (the id: rules that go by the step, `Quest.ObjectiveRules`: one its script does, a talked-to unit)
    hits =
      for o <- Store.list(:quest_objectives),
          objective = %{
            id: Map.get(o, :id) || Map.get(o, :ID),
            type: Map.get(o, :type, 0),
            data: Map.get(o, :data, 0) || 0,
            target_group: Map.get(o, :targetGroupIdRewardPane, 0) || 0
          },
          id <- objective_candidates(objective),
          groups = BezgelorWorld.Quest.Relations.target_groups(id),
          BezgelorWorld.Quest.ObjectiveRules.matches?(objective, {:kill, id}, groups) or
            BezgelorWorld.Quest.ObjectiveRules.fought_without_credit?(objective, id, groups),
          do: {id, objective.type, objective.id}

    used =
      for {id, @activate_entity, _} <- hits, freed_by_use?(id), into: MapSet.new(), do: id

    infos =
      for q <- Store.list(:quests),
          quest_id = Map.get(q, :id) || Map.get(q, :ID),
          is_integer(quest_id),
          {:ok, info} <- [BezgelorWorld.Quest.Info.get(quest_id)],
          do: info

    held = held_kill_targets(hits, infos)
    talked = talked_to_units(hits)
    sides = objective_sides(infos)

    for {id, _type, objective} <- hits,
        not MapSet.member?(used, id) and not MapSet.member?(held, id) and
          not MapSet.member?(talked, id),
        reduce: %{} do
      acc ->
        asked = Map.get(sides, objective, @both_sides)
        Map.update(acc, id, asked, &Enum.uniq(&1 ++ asked))
    end
  end

  # QuestObjectiveType TalkToTargetGroup.
  @talk_to_target_group 18

  # Friendly To All creatures a quest has the player help and talk to: every quest objective that would
  # count the kill is an ActivateEntity step (its kill-or-use rule), and a quest of one of those steps
  # also has a TalkToTargetGroup step on the creature. The Injured Soldiers (38065, 38176, 38178) and
  # Injured Troopers (40727 to 40729) of "Not On My Watch" (7667, 8057; GitHub 1554, reports 2076 and
  # 3578): "Help the Injured Soldiers up" named them as kill targets, so a player could hurt them and
  # they fought back. They are the only six. Designed (2026-12-22): such a creature is no quest kill
  # target, so it is at peace; the talk still counts.
  defp talked_to_units(hits) do
    talks = talked_groups()

    hits
    |> Enum.group_by(fn {id, _type, _objective} -> id end)
    |> Enum.filter(fn {id, hits} ->
      Enum.all?(hits, fn {_id, type, _objective} -> type == @activate_entity end) and
        Enum.any?(hits, fn {_id, _type, objective} -> id in Map.get(talks, objective, []) end) and
        friendly_to_all_creature?(id)
    end)
    |> MapSet.new(fn {id, _} -> id end)
  end

  # The creatures the TalkToTargetGroup steps of its quests name, by QuestObjective id of an ActivateEntity step.
  defp talked_groups do
    for q <- Store.list(:quests),
        quest_id = Map.get(q, :id) || Map.get(q, :ID),
        is_integer(quest_id),
        {:ok, %{objectives: objectives}} <- [BezgelorWorld.Quest.Info.get(quest_id)],
        talked =
          for(
            %{type: @talk_to_target_group, data: group} <- objectives,
            id <- BezgelorData.Paths.target_group_creatures(group),
            do: id
          ),
        talked != [],
        %{type: @activate_entity, id: id} <- objectives,
        reduce: %{} do
      acc -> Map.update(acc, id, talked, &(talked ++ &1))
    end
  end

  # QuestObjectiveType SucceedCSI: the player uses an object (opens a cage, works controls).
  @succeed_csi 12
  # Quest2 questPlayerFactionEnum of a quest for one side: 0 Exile, 1 Dominion (`Quest.Foes`).
  @one_side [0, 1]

  # Friendly To All creatures held by an earlier quest step: every quest kill objective that names
  # one belongs to a quest for one side and is a sequential step after a required SucceedCSI step of
  # that quest (`held_objectives/1`): the player frees it from an object first. "Maintaining One's
  # Honor" (3166, reports 607 and 1447): open the Mercenary Prison Cage (9885), then slay Firewalker
  # Jarrok (9799); the quest's summary (text 89781) says "When freed, he demanded a warrior's death
  # and attacked". The Astrovoid Prisoners of "Sim Core: Marvelous Mimicry" (8833) wait on the
  # Transimulator Interface the same way. Designed (2026-12-14): such a creature is no quest kill target, so it is at peace
  # while held, and once its step opens `Quest.Foes` turns it to Hates Player and it attacks.
  defp held_kill_targets(hits, infos) do
    held_objectives = held_objectives(infos)

    hits
    |> Enum.group_by(fn {id, _type, _objective} -> id end, fn {_id, _type, objective} -> objective end)
    |> Enum.filter(fn {id, objectives} ->
      Enum.all?(objectives, &MapSet.member?(held_objectives, &1)) and friendly_to_all_creature?(id)
    end)
    |> MapSet.new(fn {id, _} -> id end)
  end

  # The kill objectives (by QuestObjective id) of one-side quests that are sequential steps after
  # a required SucceedCSI step of the same quest.
  defp held_objectives(infos) do
    for info <- infos,
        BezgelorWorld.Quest.Info.field(info, :questPlayerFactionEnum) in @one_side,
        {objective, index} <- Enum.with_index(info.objectives),
        objective.type in BezgelorWorld.Quest.Foes.kill_types(),
        BezgelorWorld.Quest.Info.sequential?(objective),
        Enum.any?(
          Enum.take(info.objectives, index),
          &(&1.type == @succeed_csi and not BezgelorWorld.Quest.Info.optional?(&1))
        ),
        into: MapSet.new(),
        do: objective.id
  end

  defp friendly_to_all_creature?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} -> friendly_to_all?(%{faction: Map.get(creature, :factionId)})
      _ -> false
    end
  end

  @doc """
  Is this a Friendly To All (219) creature with an activate spell? Named by an ActivateEntity
  objective, such a unit is one the player frees or uses ("Rescue Exile Prisoners", 4745: the
  Imprisoned Survivor 14124; "Rescue ... from the Dominion", 4880: the Captive Exile Soldiers
  12537/21015/21016), not one to kill (reports 84 and 168: captives took damage and died, and the
  kill counted). Designed (2026-12-01): such a unit is no quest kill target (`kill_target?/1`),
  whatever other objective names it, and no quest foe (`Quest.Foes.turn?/2`). Its activation still credits
  the objective; a challenge, public event or holdout can still make it a target.

  So is a unit the player frees by moving through it (`Quest.ObjectiveRules.pass_through_unit?/1`): the
  Protostar Employees 26138 of "Abduction Junction" (8842, "Move through abduction beams to break their hold
  on Protostar Employees"; GitHub #1070, reports 1595, 1778, 2279, 2360: they could be fought, and only their
  kill counted). Designed (2026-12-14).
  """
  @spec freed_by_use?(integer() | nil) :: boolean()
  def freed_by_use?(creature_id) when is_integer(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        (friendly_to_all?(%{faction: Map.get(creature, :factionId)}) and
           Enum.any?(0..3, &((Map.get(creature, :"spell4IdActivate0#{&1}") || 0) != 0))) or
          BezgelorWorld.Quest.ObjectiveRules.pass_through_unit?(creature_id)

      _ ->
        false
    end
  end

  def freed_by_use?(_), do: false

  # The creatures an objective could name: `data` itself, and the members of `data` and of its
  # own TargetGroup when they are groups.
  defp objective_candidates(%{data: data, target_group: tg}) do
    Enum.uniq([data | BezgelorData.Paths.target_group_creatures(data)] ++ BezgelorData.Paths.target_group_creatures(tg))
    |> Enum.filter(&(is_integer(&1) and &1 > 0))
  end

  defp challenge_kill_targets do
    for c <- Store.list(:creatures),
        id = Map.get(c, :id),
        is_integer(id),
        BezgelorWorld.Challenge.creature_groups(id) != [],
        into: MapSet.new(),
        do: id
  end

  # The units of an event itself that its objective of a kill names in no table: our definitions of the events do
  # (`credit`). The Overbot of "Loose Ends (Protostar)" (23809, veteran 52097; objective 1400) is spawned Friendly To
  # All, and the group could not have won Crimelords of Whitevale without a hit on him.
  @event_unit_kill_types [
    :kill_event_unit,
    :kill_event_objective_unit,
    :kill_cluster_event_unit,
    :kill_cluster_event_objective_unit
  ]

  defp event_kill_units do
    types =
      for o <- Store.list(:public_event_objectives), into: %{} do
        {Map.get(o, :id) || Map.get(o, :ID),
         BezgelorData.PublicEvents.objective_type(Map.get(o, :publicEventObjectiveTypeEnum, 0))}
      end

    for {_event, definition} <- BezgelorWorld.PublicEvent.Definitions.all(),
        {objective_id, credit} <- Map.get(definition, :credit) || %{},
        types[objective_id] in @event_unit_kill_types,
        id <- Map.get(credit, :kill) || [],
        not freed_by_use?(id),
        into: MapSet.new(),
        do: id
  end

  @event_kill_types [:kill_target_group, :kill_cluster_target_group]

  defp event_kill_targets do
    for o <- Store.list(:public_event_objectives),
        BezgelorData.PublicEvents.objective_type(Map.get(o, :publicEventObjectiveTypeEnum, 0)) in @event_kill_types,
        id <- BezgelorData.Paths.target_group_creatures(Map.get(o, :objectId, 0) || 0),
        into: MapSet.new(),
        do: id
  end

  @doc """
  A creature players deal with rather than fight: it gives or receives quests
  (Creature2 `questIdGiven00..24` / `questIdReceive00..24`) or is a vendor.
  Designed: one the player sees as neutral can't be hurt by players, nor hurt
  them (see the module doc).
  """
  @spec service_npc?(map()) :: boolean()
  def service_npc?(%{vendor?: true}), do: true

  def service_npc?(%{creature_id: id}) when is_integer(id) and id > 0,
    do: BezgelorWorld.Quest.Relations.service_creature?(id)

  def service_npc?(_unit), do: false

  @doc """
  The disposition the player's reputation alone gives towards a unit of faction `target`: from the
  amount with `target` or its nearest ancestor that has one, nil when none has
  (`client_level/3` without the relationship rows).
  """
  @spec reputation_disposition(non_neg_integer(), map()) :: disposition() | nil
  def reputation_disposition(target, reputation) do
    case reputation_level(ancestors(target), reputation) do
      nil -> nil
      level -> level_disposition(level)
    end
  end

  # The player's reputation with the target or its nearest ancestor that has one.
  defp reputation_level(_chain, reputation) when map_size(reputation) == 0, do: nil

  defp reputation_level(chain, reputation) do
    Enum.find_value(chain, fn t ->
      case Map.fetch(reputation, t) do
        {:ok, amount} when is_number(amount) -> BezgelorWorld.Progress.Reputation.level(amount)
        _ -> nil
      end
    end)
  end

  @doc "Is the unit a player, or one a player owns (a pet)?"
  @spec player_side?(map()) :: boolean()
  def player_side?(unit), do: Map.get(unit, :type) == :player or Map.get(unit, :owner_guid) != nil

  # The faction and its ancestors, nearest first.
  defp ancestors(faction_id, acc \\ []) do
    if faction_id in [0, nil] or faction_id in acc do
      Enum.reverse(acc)
    else
      parent =
        case Store.get_faction2(faction_id) do
          {:ok, node} -> Map.get(node, :faction2IdParent, 0)
          :error -> 0
        end

      ancestors(parent, [faction_id | acc])
    end
  end

  # The level of `own`'s row towards exactly `target` (the first in table order).
  defp own_row_level(own, target) do
    own
    |> Store.get_faction2_relationships()
    |> Enum.find_value(fn rel -> if rel.factionId1 == target, do: Map.get(rel, :factionLevel, 0) end)
  end

  @doc "NexusForever FactionNode.GetDisposition."
  @spec level_disposition(non_neg_integer()) :: disposition()
  def level_disposition(level) when level >= @level_popular, do: :friendly
  def level_disposition(level) when level >= @level_disliked, do: :neutral
  def level_disposition(_level), do: :hostile

  # GetDispositionFromFactionFriendship: this node, then its ancestors. `line` is the faction
  # looked for and everything above it (`line/2`).
  defp friendship_up(faction_id, line) do
    case Store.get_faction2(faction_id) do
      {:ok, node} ->
        case friendship_level(faction_id, line) do
          {:ok, level} -> {:ok, level}
          :error -> friendship_up(Map.get(node, :faction2IdParent, 0), line)
        end

      :error ->
        :error
    end
  end

  # FactionNode.GetFriendshipFactionLevel: the first relationship (per related
  # faction, in table order) whose faction is the one looked for or one of its ancestors.
  defp friendship_level(faction_id, line) do
    faction_id
    |> Store.get_faction2_relationships()
    |> Enum.uniq_by(& &1.factionId1)
    |> Enum.find_value(:error, fn rel ->
      if rel.factionId1 in line, do: {:ok, Map.get(rel, :factionLevel, 0)}
    end)
  end

  # A faction and the parents above it, 0 included: a faction is under `related` exactly when
  # `related` is in this list, so no faction's children are searched.
  defp line(faction_id, acc \\ []) do
    if faction_id == nil or faction_id in acc do
      acc
    else
      case Store.get_faction2(faction_id) do
        {:ok, node} -> line(Map.get(node, :faction2IdParent), [faction_id | acc])
        :error -> [faction_id | acc]
      end
    end
  end
end
