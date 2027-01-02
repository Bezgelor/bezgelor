defmodule BezgelorWorld.Quest.TagAuras do
  @moduledoc """
  Quest units that put the player under a spell when they are used.

  The client offers a unit only while its Creature2 `prerequisiteIdAnimState` holds for the player. Two quests
  ask, on the units of a step, for UnderSpell(S) (Prerequisite type 15, equal) together with a condition on the
  quest itself, while nothing in the client data puts the player under S: the units of the step before have only
  the generic activate spell 1817 (an Activate effect). In retail the server's script gave S on that use. Without
  it the next step's units are never offered:

    * Quarantine (5646): "Activate the AI Module Generator to obtain a Scanning AI" (8490, Creature2 24829), then
      "Use the Scanning AI to scan lowborn citizens" (8369, TargetGroup 2641: 24501, 24503, Prerequisite 8325 =
      QuestState(5646) Accepted AND UnderSpell(30972 "Q5646_InfiniteTag")). Reports 1048, 1135, 1137, 1492,
      1493, 1567.
    * Hazmat Training Course (5343): "Put on a Hazmat Suit" (7888, TargetGroup 2340: the suit stands 34645,
      34646), then "Use a Hazmat Suit Recharging Station to recharge your Hazmat Suit" (7890, 22731,
      Prerequisite 18148 = 7572 [QuestState(5343) AND UnderSpell(29564 "q5343 - Dominion Hazmat Suit", a
      DisguiseOutfit)] or 18146). Reports 406, 731, 1842.

  The first rule, read from the data: for objective i+1 of a quest whose units' prerequisite (through
  nested prerequisites) names the quest and UnderSpell(S) equal, each unit of objective i with an activate spell
  that is not S and does not name S in its effects gives S when used by a player holding the quest Accepted
  (`for_activation/2`). Over the client data that is exactly the two quests above. Our reading of the client's
  link, docs/design/designed-values.md, Quests.

  The second rule reads the unit itself (`handed_over/1`): a unit offered only "while the quest is on and the player
  is NOT under S" (its own prerequisite: QuestState Accepted or IsObjectiveActive, together with UnderSpell(S) not
  equal), with only the generic activate spell 1817, is the one that puts the player under S. That is:

    * Mutually Assured Destruction (5707, 5727): the jetpack of the fallen soldier (45445, 45446) and its action bar
      44437; a recording shows the bar as the pack is picked up. Report 3745.
    * the Medspray Dispenser and the Shock Paddles (17478, 17602) of 4760, which give the ten second tags 26710 and
      26711 that the wounded and the critical patients of the same step ask for;
    * the AI Module Generator above, by both rules.

  The Poisoned Farmers of 4745 (17419, 17420) have the shape too and are left out (`@not_handed_over`): their tag, "Leading
  Poisoned Farmer" 26812, should go as the farmer arrives, and nothing here takes it off, so the next farmer would
  not be offered while the player has it.

  A challenge's units have the second rule's shape too (`for_challenge/2`): offered only while the challenge runs and the
  player is not under S. Those are the dead soldiers of "Disarming Fingers" (39905 of 689, 58405 of 1088), each of whom
  leaves a "Limb in Hand" (41755, 30 s); the challenge's own ability, Limb Toss (41747), takes it off again (#4326).
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog}

  @quest_state 6
  @under_spell 15
  @other_prerequisite 11
  @equal 1
  @accepted 1
  @not_equal 2
  @objective_active 43
  @max_depth 4
  # "Generic Quest Spell - Instant Activate": one Activate effect and nothing else.
  @generic_activate 1817
  # Tags of the second rule that nothing here takes off when their use is over (see the module doc), and the blow of a
  # garbage pile, which only a failed search of it deals (`BezgelorWorld.Scripts.Housing.DumpDiving`).
  @not_handed_over [26_812, 42_759]
  @challenge_active 69

  @doc """
  The spells activating `creature_id` puts the player under, given the player's quest log before the use: those
  of the two rules (see the module doc) whose quest the log holds Accepted.
  """
  @spec for_activation(non_neg_integer(), term()) :: [non_neg_integer()]
  def for_activation(creature_id, quest_log) do
    for {quest_id, spell} <- Map.get(givers(), creature_id, []),
        match?(%QuestLog{}, quest_log),
        QuestLog.quest_state(quest_log, quest_id) == @accepted,
        uniq: true,
        do: spell
  end

  @doc """
  The spells activating `creature_id` puts a player under whose challenges `running` (ids) run: the second rule, for a
  challenge in place of a quest (see the module doc).
  """
  @spec for_challenge(non_neg_integer(), Enumerable.t()) :: [non_neg_integer()]
  def for_challenge(creature_id, running) do
    with {:ok, %{spell4IdActivate00: @generic_activate} = c} <- Store.get_creature_full(creature_id),
         conditions = conditions(Map.get(c, :prerequisiteIdAnimState, 0), @max_depth),
         true <- Enum.any?(conditions, &runs?(&1, running)) do
      for {@under_spell, @not_equal, _object, spell} <- conditions,
          spell > 0 and spell not in @not_handed_over,
          uniq: true,
          do: spell
    else
      _ -> []
    end
  end

  defp runs?({@challenge_active, @equal, challenge, _value}, running), do: challenge in running
  defp runs?(_condition, _running), do: false

  @doc "Every giver of the two rules, as creature id => [{quest id, spell}], built once from the client tables."
  @spec givers() :: %{non_neg_integer() => [{non_neg_integer(), non_neg_integer()}]}
  def givers do
    case :persistent_term.get({__MODULE__, :givers}, nil) do
      nil ->
        creatures = Store.list(:creatures_full)
        givers = build(creatures)
        # Static data not loaded yet (a test without the Store): don't cache.
        if creatures != [], do: :persistent_term.put({__MODULE__, :givers}, givers)
        givers

      givers ->
        givers
    end
  end

  @doc """
  The units (Creature2 ids) that hand over (`givers/0`) a spell the prerequisite `id` asks for: the Medspray Dispenser
  for the treatment of a wounded patient of 4760 (`BezgelorWorld.Zone.ClientSideInteractions.refusal?/2`).
  """
  @spec givers_for(non_neg_integer()) :: [non_neg_integer()]
  def givers_for(id) do
    case for {@under_spell, @equal, _object, spell} <- conditions(id, @max_depth), spell > 0, do: spell do
      [] -> []
      asked -> for {giver, list} <- givers(), Enum.any?(list, &(elem(&1, 1) in asked)), do: giver
    end
  end

  defp build(creatures) do
    # {user creature, quest, spell}: a unit whose prerequisite names the quest and asks for UnderSpell(spell).
    asks =
      for c <- creatures,
          id = Map.get(c, :ID) || Map.get(c, :id),
          is_integer(id),
          conditions = conditions(Map.get(c, :prerequisiteIdAnimState, 0), @max_depth),
          quest <- Enum.uniq(for {@quest_state, _cmp, q, _v} <- conditions, q > 0, do: q),
          spell <- Enum.uniq(for {@under_spell, @equal, _o, s} <- conditions, s > 0, do: s),
          do: {id, quest, spell}

    pairs =
      for {quest, rows} <- Enum.group_by(asks, &elem(&1, 1)),
          {:ok, info} <- [Info.get(quest)],
          {[before, step], _} <-
            Enum.with_index(Enum.chunk_every(info.objectives, 2, 1, :discard)),
          step_units = units(step),
          {user, ^quest, spell} <- rows,
          user in step_units,
          giver <- units(before),
          gives?(giver, spell),
          uniq: true,
          do: {giver, {quest, spell}}

    (pairs ++ handed_over(creatures))
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {giver, list} -> {giver, Enum.uniq(list)} end)
  end

  @doc """
  The second rule: `{creature id, {quest id, spell}}` for each of `creatures` that is offered only while its quest is on
  and the player is not under the spell, and that has nothing but the generic activate spell.
  """
  @spec handed_over([map()]) :: [{non_neg_integer(), {non_neg_integer(), non_neg_integer()}}]
  def handed_over(creatures) do
    for c <- creatures,
        Map.get(c, :spell4IdActivate00) == @generic_activate,
        id = Map.get(c, :ID) || Map.get(c, :id),
        is_integer(id),
        conditions = conditions(Map.get(c, :prerequisiteIdAnimState, 0), @max_depth),
        {@under_spell, @not_equal, _object, spell} <- conditions,
        spell > 0 and spell not in @not_handed_over,
        quest <- Enum.uniq(for condition <- conditions, q = quest_on(condition), do: q),
        uniq: true,
        do: {id, {quest, spell}}
  end

  # The quest a condition wants in progress, or nil.
  defp quest_on({@quest_state, @equal, quest, @accepted}) when quest > 0, do: quest
  defp quest_on({@objective_active, @equal, quest, _index}) when quest > 0, do: quest
  defp quest_on(_condition), do: nil

  # A unit with an activate spell that neither is `spell` nor names it in its effects (it would give it itself).
  defp gives?(creature_id, spell) do
    with {:ok, c} <- Store.get_creature_full(creature_id),
         activate when is_integer(activate) and activate > 0 <- Map.get(c, :spell4IdActivate00, 0) do
      activate != spell and
        not Enum.any?(Store.get_spell4_effects(activate), fn e ->
          Enum.any?(0..9, &(Map.get(e, :"dataBits0#{&1}") == spell))
        end)
    else
      _ -> false
    end
  end

  # The units an objective names: `data` when it is a creature, and the creatures of its TargetGroup and of
  # `data` read as a TargetGroup.
  defp units(objective) do
    data = Map.get(objective, :data, 0) || 0
    group = Map.get(objective, :target_group, 0) || 0
    named = if match?({:ok, _}, Store.get_creature_full(data)), do: [data], else: []

    Enum.uniq(
      named ++
        BezgelorData.Paths.target_group_creatures(group) ++
        BezgelorData.Paths.target_group_creatures(data)
    )
  end

  # A prerequisite's conditions {type, comparison, objectId, value}, nested ones (11) flattened.
  defp conditions(_id, 0), do: []

  defp conditions(id, depth) when is_integer(id) and id > 0 do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        Enum.flat_map(0..2, fn i ->
          case Map.get(row, :"prerequisiteTypeId#{i}", 0) do
            type when type in [0, nil] ->
              []

            @other_prerequisite ->
              nested = Map.get(row, :"objectId#{i}", 0)

              conditions(
                if(nested in [0, nil], do: Map.get(row, :"value#{i}", 0), else: nested),
                depth - 1
              )

            type ->
              [
                {type, Map.get(row, :"prerequisiteComparisonId#{i}"),
                 Map.get(row, :"objectId#{i}", 0) || 0, Map.get(row, :"value#{i}", 0) || 0}
              ]
          end
        end)

      :error ->
        []
    end
  end

  defp conditions(_id, _depth), do: []
end
