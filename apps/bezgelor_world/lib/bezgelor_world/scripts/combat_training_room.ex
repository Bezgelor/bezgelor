defmodule BezgelorWorld.Scripts.CombatTrainingRoom do
  @moduledoc """
  The Combat Training Room (world 3406, `combat-training-room.json`): the
  instanced map the "Support Training" quests send the player to (#103): two
  rooms for the Exile teleporters of Algoroc (WorldZones 4821 Healing, 4819
  Tanking) and two for the Dominion teleporters of Deradune (4822 Healing,
  4820 Tanking). Nothing in the client tables or NexusForever says how the
  training targets behave (the retail scripts are server side), so this is a
  designed script (docs/design/designed-values.md, "Combat Training Room"):

    * arriving in a room counts as entering its WorldZone (the one of the
      nearest WorldLocation2 of the map): the EnterZone objectives of the
      quests;
    * the four M.A.C.s (`BezgelorWorld.Scripts.CombatTrainingRoom.Healing`) stand
      hurt; when one is healed to full, everybody in the room gets credit for the
      healing objectives, and he stays healed until somebody comes for whom he
      has not counted yet (GitHub #1331);
    * the Holo-Assailants (`...Tanking`) never die: the first hit or threat of
      a player on one credits the taunt objectives, and it forgets its
      attackers 2.5 s later so that it can be taunted again.

  The objectives credited are those of the Support Training quests whose
  TargetGroup holds the creature (`objective_ids/1`).
  """
  use BezgelorWorld.Script, map: 3406, kind: :instanced_map

  require Logger

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, Relations}

  @world 3406
  @enter_zone 17
  @activate_entity 5
  @objective_keys [
    :objective0,
    :objective01,
    :objective02,
    :objective03,
    :objective04,
    :objective05
  ]
  @indicator_keys [
    :worldLocationsIdIndicator00,
    :worldLocationsIdIndicator01,
    :worldLocationsIdIndicator02,
    :worldLocationsIdIndicator03
  ]

  # M.A.C. (healing) and the Holo-Assailants (tanking), one creature row per
  # faction and colour: the Exile rooms' 70967, 70975 and 71386, the Dominion
  # rooms' 70966, 70968 and 71382.
  @healers [70_966, 70_967]
  @tankers [70_968, 70_975, 71_382, 71_386]

  @doc """
  The training dummies (M.A.C. of the healing rooms, the Holo-Assailants of the
  tanking rooms). Their objectives are credited by this script alone: talking to
  or pressing F on one doesn't count as healing or taunting it.
  """
  def dummies, do: @healers ++ @tankers

  @doc """
  The Support Training quests: those with an objective whose map marker lies in
  the training map.
  """
  @spec quests() :: [non_neg_integer()]
  def quests do
    key = {__MODULE__, :quests}

    case :persistent_term.get(key, nil) do
      nil ->
        quests =
          for quest <- Store.list(:quests),
              Enum.any?(@objective_keys, &objective_in_room?(Map.get(quest, &1, 0))),
              do: quest.id

        # Cached only once the data is loaded.
        if quests != [], do: :persistent_term.put(key, quests)
        quests

      quests ->
        quests
    end
  end

  @doc "Build the room's quest table now, not at the first visit."
  @spec warm() :: :ok
  def warm do
    quests()
    :ok
  end

  defp objective_in_room?(0), do: false

  defp objective_in_room?(id) do
    case Store.get_quest_objective(id) do
      {:ok, o} -> in_room?(Enum.map(@indicator_keys, &Map.get(o, &1, 0)))
      :error -> false
    end
  end

  defp in_room?(locations) do
    Enum.any?(locations, fn id ->
      match?({:ok, %{worldId: @world}}, Store.get_world_location(id))
    end)
  end

  @doc """
  QuestObjective ids of the Support Training quests that are about
  `creature_id` (ActivateEntity with a TargetGroup holding it).
  """
  @spec objective_ids(non_neg_integer()) :: [non_neg_integer()]
  def objective_ids(creature_id),
    do: for({_quest_id, _index, o} <- steps(creature_id), do: o.id)

  @doc "The objectives of `objective_ids/1`, each with its quest and its index in it."
  @spec steps(non_neg_integer()) :: [{non_neg_integer(), non_neg_integer(), map()}]
  def steps(creature_id) do
    groups = Relations.target_groups(creature_id)

    for quest_id <- quests(),
        {:ok, info} <- [Info.get(quest_id)],
        {o, index} <- Enum.with_index(info.objectives),
        o.type == @activate_entity and o.target_group in groups and in_room?(o.locations),
        do: {quest_id, index, o}
  end

  @doc """
  The WorldZone of the room a position in the training map is in: the one of
  the map's nearest WorldLocation2 (the rooms are hundreds of units apart).
  """
  @spec room_zone({number(), number(), number()}) :: non_neg_integer() | nil
  def room_zone({x, _y, z}) do
    case Store.get_world_locations_for_world(@world) do
      [] ->
        nil

      locations ->
        Enum.min_by(locations, &((&1.position0 - x) ** 2 + (&1.position2 - z) ** 2)).worldZoneId
    end
  end

  @doc "Credit actions for `players` (unit ids) on the objectives about `creature_id`."
  def credit(players, creature_id) do
    ids = objective_ids(creature_id)
    advance(for(guid <- players, id <- ids, do: {guid, id}), creature_id)
  end

  @doc "Credit actions for `{player, objective}` pairs, for creature `creature_id`."
  def advance(pairs, creature_id) do
    players = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    if players != [] do
      ids = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
      Logger.info("[Instance] Combat Training Room: #{length(players)} player(s) credited for creature #{creature_id} (objectives #{inspect(ids)})")
      :telemetry.execute([:bezgelor, :training_room, :credit], %{count: length(players)}, %{creature_id: creature_id})
    end

    for {guid, id} <- pairs, do: {:advance_objective, guid, id, 1}
  end

  @impl true
  def on_add_to_map(%{type: :player, guid: guid, position: position}, _ctx) do
    case room_zone(position) do
      nil -> :ok
      zone -> [{:quest_objective, guid, @enter_zone, zone, 1}]
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.CombatTrainingRoom.Healing do
  @moduledoc """
  M.A.C. of the Healing rooms (Creature2 70967 Exile, 70966 Dominion), four in each: hurt to
  #{25}% of his health, checked every second. Healed to full, he counts for the players within 80 units who are on a
  healing objective, once for each of them, and stays healed: the four units are the objective's count of four
  (GitHub #1331; one was hurt again after each heal and could be healed four times).

  He is hurt again when a player within 80 units is on the objective and he has not counted for them: one who came into
  the room after he was healed, or who took the quest again. What he counts for is kept as the progress it brought the
  player to, so a player whose progress is lower than that (the quest taken again) needs him anew, and a player who
  is done needs nobody. For the others in the room he does not count a second time.
  """
  use BezgelorWorld.Script, creature: [70_966, 70_967]

  alias BezgelorWorld.Quest.Info
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.CombatTrainingRoom

  @accepted 1
  @hurt_pct 25
  @check_ms 1_000
  @room_range 80.0

  @impl true
  def on_add_to_map(_ctx) do
    {[
       {:set_flags, :self, %{passive: true, stationary: true}},
       {:set_health, :self, {:pct, @hurt_pct}},
       {:timer, :check, @check_ms}
     ], %{healed?: false, counted: %{}}}
  end

  @impl true
  def on_timer(:check, _data, ctx) do
    {actions, state} =
      case Context.owner(ctx) do
        %{alive?: true} = mac -> check(mac, Context.state(ctx), ctx)
        _ -> {[], Context.state(ctx)}
      end

    {actions ++ [{:timer, :check, @check_ms}], state}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # `counted`: `%{{player, quest, index} => the progress he brought them to}`.
  defp check(mac, state, ctx) do
    counted =
      Map.filter(state.counted, fn {step, brought_to} -> still?(ctx, step, brought_to) end)

    wanted = Enum.reject(wanted(mac, ctx), fn {step, _, _} -> Map.has_key?(counted, step) end)

    cond do
      state.healed? and wanted != [] ->
        {[{:set_health, :self, {:pct, @hurt_pct}}], %{healed?: false, counted: counted}}

      not state.healed? and mac.health_pct >= 99.5 ->
        pairs = for {{guid, _, _}, objective, _} <- wanted, do: {guid, objective}
        now = for {step, _, progress} <- wanted, into: counted, do: {step, progress + 1}
        {CombatTrainingRoom.advance(pairs, mac.creature_id), %{healed?: true, counted: now}}

      true ->
        {[], %{state | counted: counted}}
    end
  end

  # The healing objectives still open of the players in the room: `[{step, objective id, progress}]`.
  defp wanted(mac, ctx) do
    for %{guid: guid} <- Context.players_in_range(ctx, mac.position, @room_range),
        {quest_id, index, o} <- CombatTrainingRoom.steps(mac.creature_id),
        progress = progress(ctx, {guid, quest_id, index}),
        progress != nil and progress < Info.max_progress(o),
        do: {{guid, quest_id, index}, o.id, progress}
  end

  # A player who has left the room keeps what he counted for.
  defp still?(ctx, {guid, _, _} = step, brought_to),
    do: Context.quest_log(ctx, guid) == nil or (progress(ctx, step) || 0) >= brought_to

  defp progress(ctx, {guid, quest_id, index}) do
    if Context.quest_state(ctx, guid, quest_id) == @accepted,
      do: Enum.at(Context.quest_objectives(ctx, guid, quest_id) || [], index, 0)
  end
end

defmodule BezgelorWorld.Scripts.CombatTrainingRoom.Tanking do
  @moduledoc """
  The Holo-Assailants of the Tanking rooms (Creature2 70975 blue and 71386 red
  of the Exile room, 70968 blue and 71382 red of the Dominion room):
  a player's first hit or threat credits the taunt objectives; 2.5 s later the
  assailant forgets its attackers (and is at full health) so that it can be
  taunted again.
  """
  use BezgelorWorld.Script, creature: [70_968, 70_975, 71_382, 71_386]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.CombatTrainingRoom

  @reset_ms 2_500

  @impl true
  def on_add_to_map(_ctx),
    do: {[{:set_flags, :self, %{passive: true, stationary: true}}, {:auto_attack, :self, false}], %{engaged?: false}}

  @impl true
  def on_threat_add(guid, ctx), do: engaged(guid, ctx)

  @impl true
  def on_damaged(attacker, _amount, ctx), do: engaged(attacker, ctx)

  @impl true
  def on_timer(:forget, _data, _ctx), do: {[{:evade, :self}], %{engaged?: false}}
  def on_timer(_name, _data, _ctx), do: :ok

  defp engaged(guid, ctx) do
    state = Context.state(ctx) || %{engaged?: false}

    with false <- state.engaged?,
         %{} <- Context.player(ctx, guid),
         %{creature_id: creature_id} <- Context.owner(ctx) do
      {CombatTrainingRoom.credit([guid], creature_id) ++ [{:timer, :forget, @reset_ms}], %{state | engaged?: true}}
    else
      _ -> :ok
    end
  end
end
