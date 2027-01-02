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
      quests. The room's tutorial popup is sent ("Group Roles - Healer" or
      "- Tank"); the client does not show one the player has viewed;
    * each M.A.C. (`BezgelorWorld.Scripts.CombatTrainingRoom.Healing`) fights a
      Holo-Assailant of his own and is hurt; when he is healed to full, everybody
      in the room gets credit for the healing objectives and his assailant dies;
      it comes back, and the fight goes on (from a recording of retail's room);
    * in the Tanking rooms each M.A.C. fights a Holo-Assailant too (`...Tanking`): a Taunt, or enough
      threat on a Tenacious one, turns it on the player and credits the objectives (from a recording of
      retail's room).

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

  # Tutorial.tbl rows by the room's WorldZone: 365 "Group Roles - Healer", 366 "Group Roles - Tank".
  @tutorials %{4819 => 366, 4820 => 366, 4821 => 365, 4822 => 365}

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
  def objective_ids(creature_id) do
    groups = Relations.target_groups(creature_id)

    for quest_id <- quests(),
        {:ok, info} <- [Info.get(quest_id)],
        o <- info.objectives,
        o.type == @activate_entity and o.target_group in groups and in_room?(o.locations),
        do: o.id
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

    if players != [] do
      Logger.info(
        "[Instance] Combat Training Room: #{length(players)} player(s) credited for creature #{creature_id} (objectives #{inspect(ids)})"
      )

      :telemetry.execute([:bezgelor, :training_room, :credit], %{count: length(players)}, %{
        creature_id: creature_id
      })
    end

    for guid <- players, id <- ids, do: {:advance_objective, guid, id, 1}
  end

  @impl true
  def on_add_to_map(%{type: :player, guid: guid, position: position}, _ctx) do
    case room_zone(position) do
      nil -> :ok
      zone -> [{:quest_objective, guid, @enter_zone, zone, 1} | tutorial(guid, zone)]
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  defp tutorial(guid, zone) do
    case @tutorials do
      %{^zone => id} -> [{:tutorial, guid, id}]
      _ -> []
    end
  end
end

defmodule BezgelorWorld.Scripts.CombatTrainingRoom.Healing do
  @moduledoc """
  M.A.C. of the Healing rooms (Creature2 70967 Exile, 70966 Dominion), each in a fight with the
  Holo-Assailant in front of him (71005 Draken, 71004 Granok). The blows are `Zone.Sparring`'s
  (`"spar": true` in the instance data): animation only. This script does what they cost:

    * M.A.C. starts at 25% of his health. Every 2 s in which nobody healed him he loses 15%, never
      below 12%, while his assailant stands. The assailant loses 1.5%, never below 50%.
    * Healed to full (checked every second): the players within 80 units get the healing objectives
      and his assailant dies. He stays at full health until it is back (`comes_back_ms`).
    * After that he counts again once he has fallen to 50%.

  One with no assailant near him is hurt again at once after each credit.

  The M.A.C.s of the Tanking rooms only fight (`CombatTrainingRoom.Tanking`): they stay at full health and credit
  nothing.
  """
  use BezgelorWorld.Script, creature: [70_966, 70_967]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.CombatTrainingRoom

  @assailants %{70_966 => 71_004, 70_967 => 71_005}
  @tanking_rooms [4819, 4820]
  @assailant_range 6.0
  @hurt_pct 25
  @check_ms 1_000
  # A blow lands every this many checks.
  @blow_checks 2
  @blow_pct 15
  @floor_pct 12
  @counts_below_pct 50
  @assailant_blow_pct 1.5
  @assailant_floor_pct 50
  @full_pct 99.5
  @room_range 80.0

  @impl true
  def on_add_to_map(ctx) do
    stands = {:set_flags, :self, %{passive: true, stationary: true}}

    if CombatTrainingRoom.room_zone(Context.owner(ctx).position) in @tanking_rooms,
      do: [stands],
      else:
        {[stands, {:set_health, :self, {:pct, @hurt_pct}}, {:timer, :check, @check_ms}],
         %{foe: nil, counts?: true, checks: 0, last_pct: @hurt_pct}}
  end

  @impl true
  def on_timer(:check, _data, ctx) do
    state = Context.state(ctx)

    {actions, state} =
      case Context.owner(ctx) do
        %{alive?: true} = mac ->
          check(
            mac,
            %{state | foe: state.foe || assailant(mac, ctx), checks: state.checks + 1},
            ctx
          )

        _ ->
          {[], state}
      end

    {actions ++ [{:timer, :check, @check_ms}], state}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp check(%{health_pct: pct} = mac, %{counts?: true} = state, ctx) when pct >= @full_pct do
    players = for p <- Context.players_in_range(ctx, mac.position, @room_range), do: p.guid
    credit = CombatTrainingRoom.credit(players, mac.creature_id)

    case state.foe do
      nil -> {credit ++ [{:set_health, :self, {:pct, @hurt_pct}}], state}
      foe -> {credit ++ [{:kill, foe}], %{state | counts?: false, last_pct: pct}}
    end
  end

  defp check(mac, %{checks: checks} = state, ctx) when rem(checks, @blow_checks) == 0 do
    case state.foe && Context.creature(ctx, state.foe) do
      %{alive?: true} = foe -> blow(mac, foe, state)
      _ -> {[], %{state | last_pct: mac.health_pct}}
    end
  end

  defp check(_mac, state, _ctx), do: {[], state}

  # (healed since the last blow: this one does not land, so that a slow healer gets him to full too)
  defp blow(mac, foe, state) do
    if mac.health_pct > state.last_pct + 0.5 do
      {[], %{state | last_pct: mac.health_pct}}
    else
      pct = fall(mac.health_pct, @blow_pct, @floor_pct)

      {[
         {:set_health, :self, {:pct, pct}},
         {:set_health, foe.guid,
          {:pct, fall(foe.health_pct, @assailant_blow_pct, @assailant_floor_pct)}}
       ], %{state | last_pct: pct, counts?: state.counts? or pct <= @counts_below_pct}}
    end
  end

  # (never up: one a player has hurt below the floor stays there)
  defp fall(pct, by, floor), do: min(pct, max(pct - by, floor))

  defp assailant(mac, ctx) do
    near =
      for foe <- Context.living(ctx, @assailants[mac.creature_id]),
          distance = Context.distance(foe.position, mac.position),
          distance <= @assailant_range,
          do: {distance, foe.guid}

    case near do
      [] -> nil
      _ -> near |> Enum.min() |> elem(1)
    end
  end
end

defmodule BezgelorWorld.Scripts.CombatTrainingRoom.Assailant do
  @moduledoc """
  The Holo-Assailants of the Healing rooms (Creature2 71005 Exile room, 71004 Dominion room): they fight
  M.A.C. and start no fight with a player. They come back after seconds, so their death gives no loot and no
  experience.
  """
  use BezgelorWorld.Script, creature: [71_004, 71_005]

  @impl true
  def on_add_to_map(_ctx),
    do: [
      {:set_flags, :self, %{passive: true, stationary: true, no_loot: true, no_experience: true}}
    ]
end

defmodule BezgelorWorld.Scripts.CombatTrainingRoom.Tanking do
  @moduledoc """
  The Holo-Assailants of the Tanking rooms (Creature2 70975 and the Tenacious 71386 of the Exile room,
  70968 and the Tenacious 71382 of the Dominion room), each in a fight with a M.A.C. The blows are
  `Zone.Sparring`'s, as in the Healing rooms. From a recording of retail's room:

    * A hit does not draw one off M.A.C.: it keeps fighting him while it is hurt.
    * A Taunt turns a Holo-Assailant on the player at once, and credits that player's taunt objective. Once per
      player and life.
    * A Tenacious one refuses Taunts (Creature2 `ccStateImmunitiesFlags` 8192, state 13). It turns on the player
      whose threat (damage and the extra threat of support actions) reaches 15% of its health, which credits the
      objective. A Holo-Assailant turns at that threat too, without credit.
    * Turned, it chases and attacks. It can be killed and comes back (`comes_back_ms`). With nobody left to fight
      it goes back to M.A.C. at full health.
    * M.A.C.'s blows cost it 1.5% every 2 s, down to 35% (Tenacious: 80%), until it turns.
  """
  use BezgelorWorld.Script, creature: [70_968, 70_975, 71_382, 71_386]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.CombatTrainingRoom

  @tenacious [71_382, 71_386]
  @turn_pct 15
  @blow_ms 2_000
  @blow_pct 1.5
  @floor_pct 35
  @tenacious_floor_pct 80

  @sparring %{never_fights: true, stationary: true}
  @turned %{never_fights: false, stationary: false}

  @impl true
  def on_add_to_map(ctx) do
    flags =
      Map.merge(@sparring, %{
        passive: true,
        no_loot: true,
        no_experience: true,
        taunt_immune: tenacious?(ctx)
      })

    {[{:set_flags, :self, flags}, {:timer, :blow, @blow_ms}], fresh()}
  end

  @impl true
  def on_taunted(guid, ctx) do
    state = Context.state(ctx)

    if Context.player(ctx, guid) == nil or guid in state.credited,
      do: :ok,
      else: turn(guid, credit(guid, ctx), %{state | credited: [guid | state.credited]}, ctx)
  end

  @impl true
  def on_damaged(attacker, amount, ctx), do: threat(attacker, amount, ctx)

  @impl true
  def on_threat_gained(guid, amount, ctx), do: threat(guid, amount, ctx)

  @impl true
  def on_reset(_ctx), do: {[{:set_flags, :self, @sparring}], fresh()}

  @impl true
  def on_timer(:blow, _data, ctx) do
    blow =
      case {Context.state(ctx), Context.owner(ctx)} do
        {%{turned?: false}, %{alive?: true, health_pct: pct}} ->
          floor = if tenacious?(ctx), do: @tenacious_floor_pct, else: @floor_pct

          if pct > floor,
            do: [{:set_health, :self, {:pct, max(pct - @blow_pct, floor)}}],
            else: []

        _ ->
          []
      end

    blow ++ [{:timer, :blow, @blow_ms}]
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp threat(guid, amount, ctx) do
    state = Context.state(ctx)

    with false <- state.turned?,
         %{} <- Context.player(ctx, guid),
         %{alive?: true, max_health: max} <- Context.owner(ctx) do
      sum = Map.get(state.threat, guid, 0) + amount
      state = put_in(state.threat[guid], sum)

      cond do
        sum * 100 < max * @turn_pct -> {[], state}
        tenacious?(ctx) -> turn(guid, credit(guid, ctx), state, ctx)
        true -> turn(guid, [], state, ctx)
      end
    else
      _ -> :ok
    end
  end

  defp turn(_guid, credit, %{turned?: true} = state, _ctx), do: {credit, state}

  defp turn(guid, credit, state, _ctx) do
    {credit ++ [{:set_flags, :self, @turned}, {:engage, :self, guid}], %{state | turned?: true}}
  end

  defp credit(guid, ctx), do: CombatTrainingRoom.credit([guid], Context.owner(ctx).creature_id)

  defp tenacious?(ctx), do: Context.owner(ctx).creature_id in @tenacious

  defp fresh, do: %{turned?: false, credited: [], threat: %{}}
end
