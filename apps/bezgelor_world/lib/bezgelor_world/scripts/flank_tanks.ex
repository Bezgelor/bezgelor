defmodule BezgelorWorld.Scripts.FlankTanks do
  @moduledoc """
  "Gates of Fire" (Quest2 7664 Dominion, 8054 Exile; GitHub #963): the ride in the Flank Tank
  (`BezgelorWorld.Quest.FlankTanks`), as three recordings of the retail quest show it.

    * Using the tank fades the screen to black and shows the player in one of their own at the edge of the Desolate
      Highlands. It crushes the small strain creatures it runs over (Tank Stomp 42050).
    * Some 20 m from each Flank Point roots hold it for 15 s (Tank Root 40961, which brings the Corrupted Root), a panel
      warns, and a second later Desolate Leachers come at it: three at the first point, one more at each next one.
    * It has its own health (`BezgelorWorld.Zone.Mounts.fights?/1`). Without a tank the player calls another from the quest
      tracker (61038): the commander answers, and it stands beside them some seconds later.
    * When the quest is achieved, given up or handed in, the tank blows up, ridden or not. So does one that its pilot
      takes out of the Highlands ("You cannot take the tank out of the area!").

  A point is secured by coming up to it in the tank (`BezgelorWorld.Quest.ObjectiveRules.approach_vehicle/1`), not on foot.
  docs/design/designed-values.md, "Flank Tanks (7664, 8054)".
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Quest.{FlankTanks, QuestLog}
  alias BezgelorWorld.Script.Context

  @stomp 42_050
  @root 40_961
  @leacher 54_697

  # The screen is black this long after the use, and clears again this long after that (recordings: 1.6 to 2 s in all).
  @black_ms 900
  @clear_ms 750
  @panel_ms 5_000
  @leachers_ms 1_000
  @leachers_first 3
  @leachers_m 8.0
  # Leachers nobody has killed go after this time.
  @leachers_stay_ms 90_000
  # A called tank stands there this long after the call's cast (a recording: 2.5 s; the commander's panel stays 9 s).
  @comes_ms 2_500
  @comes_m 8.0
  @incoming_ms 9_000
  # A tank that is still outside the Highlands this long after it left them, or was boarded there, is lost.
  @outside_ms 3_000
  # The wreck of a tank nobody was in, as `Zone.Instance` keeps that of a ridden one.
  @wreck_ms 7_000

  # `trapped`: `{player, point unit}` for the points whose roots a player has met. `black`: the players whose screen is black.
  @impl true
  def on_load(_ctx), do: {[], %{trapped: MapSet.new(), black: MapSet.new()}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: creature, guid: unit}, kind, ctx)
      when kind in [:activate, :plain] do
    cond do
      quest = FlankTanks.quest_of(:activator, creature) ->
        s = state(ctx)

        if on_quest?(ctx, player, quest) and not in_tank?(ctx, player, quest) and
             not MapSet.member?(s.black, player),
           do:
             {[{:fade, player}, {:timer, {:embark, player}, @black_ms, quest}],
              %{s | black: MapSet.put(s.black, player)}},
           else: :ok

      # The player got into a tank they had called (`Zone.Instance` `ride_parked/3`).
      quest = FlankTanks.quest_of(:vehicle, creature) ->
        if in_tank?(ctx, player, quest),
          do: [
            {:apply_aura, player, @stomp},
            {:despawn, unit} | boarded_outside(ctx, player, quest)
          ],
          else: :ok

      true ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:embark, player}, quest, ctx) do
    tank = FlankTanks.tank(quest)

    ride =
      if on_quest?(ctx, player, quest) and match?(%{alive?: true}, Context.player(ctx, player)),
        do: [
          {:dismount, player},
          {:despawn, {:spawned, {:called, player}}},
          {:push, player, tank.arrival, yaw: tank.yaw},
          {:mount, player, tank.vehicle},
          {:apply_aura, player, @stomp}
        ],
        else: []

    ride ++ [{:timer, {:clear, player}, @clear_ms}]
  end

  def on_timer({:clear, player}, _data, ctx) do
    s = state(ctx)
    {[{:fade_end, player}], %{s | black: MapSet.delete(s.black, player)}}
  end

  def on_timer({:outside, player}, {quest, ride}, ctx) do
    tank = FlankTanks.tank(quest)

    cond do
      ride != ride_id(ctx, player, quest) or not outside?(ctx, player, quest) -> :ok
      # (the ground within the reach of two of the Exiles' points lies outside: a held tank cannot turn back)
      Context.has_aura?(ctx, player, @root) -> [leaves(ctx, player, quest)]
      true -> [{:dismount, player, wreck: true}, says(player, tank, tank.taken_out)]
    end
  end

  def on_timer({:leachers, player, point}, {quest, ride, count}, ctx) do
    if ride == ride_id(ctx, player, quest) do
      tag = {:leachers, player, point}

      [
        {:spawn, @leacher, {:around, player, @leachers_m, :rand.uniform() * 2 * :math.pi()},
         count: count, tag: tag, ground: true},
        {:engage, {:spawned, tag}, player},
        {:timer, {:leachers_go, tag}, @leachers_stay_ms}
      ]
    else
      :ok
    end
  end

  def on_timer({:leachers_go, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer({:tank_comes, player}, quest, ctx) do
    tank = FlankTanks.tank(quest)

    cond do
      called?(ctx, player) or in_tank?(ctx, player, quest) or not on_quest?(ctx, player, quest) ->
        :ok

      # (they have left the Highlands since the call)
      outside?(ctx, player, quest) ->
        [says(player, tank, tank.not_here)]

      true ->
        [
          {:spawn, tank.vehicle, {:around, player, @comes_m, :rand.uniform() * 2 * :math.pi()},
           tag: {:called, player}, only_for: player, ground: true},
          {:set_flags, {:spawned, {:called, player}},
           %{passive: true, stationary: true, no_loot: true}}
        ]
    end
  end

  def on_timer({:wreck_goes, player}, _data, _ctx),
    do: [{:despawn, {:spawned, {:called, player}}}]

  # A player has come up to a Flank Point (`Scripts.FlankTanks.Points`).
  @impl true
  def on_signal("flank_point", %{player: player, point: point}, ctx) do
    s = state(ctx)

    with quest when quest != nil <- riding(ctx, player),
         [_ride, secured | _] when secured < 3 <- Context.quest_objectives(ctx, player, quest),
         true <- on_quest?(ctx, player, quest),
         # (a point secured before, in an earlier tank, is out of the player's view)
         false <-
           Context.unseen?(ctx, player, point) or MapSet.member?(s.trapped, {player, point}) do
      panel =
        ServerStoryPanelCustomShow.new(:urgent, FlankTanks.tank(quest).stuck,
          duration_ms: @panel_ms
        )

      {[
         {:player_cast, player, @root, player},
         {:packet, player, panel},
         {:timer, {:leachers, player, point}, @leachers_ms,
          {quest, ride_id(ctx, player, quest), @leachers_first + secured}}
       ], %{s | trapped: MapSet.put(s.trapped, {player, point})}}
    else
      _ -> :ok
    end
  end

  # Call in Flank Tank (`Scripts.FlankTanks.Call`).
  def on_signal("call_tank", player, ctx) do
    case Enum.find(FlankTanks.quests(), &on_quest?(ctx, player, &1)) do
      nil ->
        :ok

      quest ->
        tank = FlankTanks.tank(quest)

        cond do
          outside?(ctx, player, quest) ->
            [says(player, tank, tank.not_here)]

          called?(ctx, player) or in_tank?(ctx, player, quest) ->
            [says(player, tank, tank.still_there)]

          true ->
            [
              says(player, tank, tank.incoming, %{duration_ms: @incoming_ms}),
              {:timer, {:tank_comes, player}, @comes_ms, quest}
            ]
        end
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # Back in the Desolate Highlands without a tank: the commander says that one can be called. Out of them in one: it is
  # lost unless its pilot turns back. (`Context.world_zone/2` is still the zone they come from: a border crossed farther
  # out does not start the time again.)
  @impl true
  def on_enter_zone(%{guid: player}, world_zone, ctx) do
    case riding(ctx, player) do
      nil ->
        may_call(player, world_zone, ctx)

      quest ->
        cond do
          world_zone == FlankTanks.tank(quest).zone -> [{:cancel_timer, {:outside, player}}]
          outside?(ctx, player, quest) -> :ok
          true -> [leaves(ctx, player, quest)]
        end
    end
  end

  defp boarded_outside(ctx, player, quest),
    do: if(outside?(ctx, player, quest), do: [leaves(ctx, player, quest)], else: [])

  # A second tank can have the same pilot and model while the first one's timers are still running.
  defp ride_id(ctx, player, quest),
    do: Context.mount_guid(ctx, player, FlankTanks.tank(quest).vehicle)

  defp leaves(ctx, player, quest),
    do: {:timer, {:outside, player}, @outside_ms, {quest, ride_id(ctx, player, quest)}}

  defp outside?(ctx, player, quest),
    do: Context.world_zone(ctx, player) != FlankTanks.tank(quest).zone

  defp may_call(player, world_zone, ctx) do
    with quest when quest != nil <-
           Enum.find(FlankTanks.quests(), &(FlankTanks.tank(&1).zone == world_zone)),
         true <- on_quest?(ctx, player, quest),
         [ride | _] when ride >= 1 <- Context.quest_objectives(ctx, player, quest),
         false <- called?(ctx, player) do
      tank = FlankTanks.tank(quest)
      [says(player, tank, tank.may_call)]
    else
      _ -> :ok
    end
  end

  @impl true
  def on_quest_state_change(%{guid: player}, quest, new, old, ctx) do
    if quest in FlankTanks.quests() and new != QuestLog.state(:accepted) do
      s = state(ctx)
      ridden = if in_tank?(ctx, player, quest), do: [{:dismount, player, wreck: true}], else: []

      called =
        if called?(ctx, player),
          do: [{:kill, {:spawned, {:called, player}}}, {:timer, {:wreck_goes, player}, @wreck_ms}],
          else: []

      {[{:cancel_timer, {:tank_comes, player}}] ++ ridden ++ called, forget(s, player)}
    else
      # (taken anew: the points hold the player again, also when the quest was dropped in another world)
      if quest in FlankTanks.quests() and old != new,
        do: {[], forget(state(ctx), player)},
        else: :ok
    end
  end

  @impl true
  def on_remove_from_map(%{guid: player}, ctx) do
    s = state(ctx)
    called = if called?(ctx, player), do: [{:despawn, {:spawned, {:called, player}}}], else: []

    # Who leaves during the fade would keep the black screen until they log in again.
    black =
      if MapSet.member?(s.black, player),
        do: [
          {:cancel_timer, {:embark, player}},
          {:cancel_timer, {:clear, player}},
          {:fade_end, player}
        ],
        else: []

    cancel = for name <- [:tank_comes, :wreck_goes, :outside], do: {:cancel_timer, {name, player}}
    {cancel ++ black ++ called, %{s | black: MapSet.delete(s.black, player)}}
  end

  defp forget(s, player),
    do: %{s | trapped: MapSet.reject(s.trapped, fn {who, _} -> who == player end)}

  defp says(player, tank, text, opts \\ %{}),
    do:
      {:talking_head, player,
       {:text, text, tank.commander, Map.put(opts, :background, tank.background)}}

  defp called?(ctx, player), do: Context.spawned(ctx, {:called, player}) != []

  defp on_quest?(ctx, player, quest),
    do: Context.quest_state(ctx, player, quest) == QuestLog.state(:accepted)

  defp in_tank?(ctx, player, quest),
    do: Context.mounted(ctx, player) == FlankTanks.tank(quest).vehicle

  # The quest whose tank the player rides, or nil.
  defp riding(ctx, player), do: FlankTanks.quest_of(:vehicle, Context.mounted(ctx, player))
end

defmodule BezgelorWorld.Scripts.FlankTanks.Points do
  @moduledoc """
  A Flank Point (38456, 40419) tells `BezgelorWorld.Scripts.FlankTanks` who comes near it. The tanks of a recording stood
  still 19 and 21 m from their points, at 9 m/s a little after they had come into this range.
  """
  use BezgelorWorld.Script, creature: [38_456, 40_419], range: 23.0

  alias BezgelorWorld.Script.Context

  @impl true
  def on_enter_range(%{guid: player}, ctx) do
    %{guid: point} = Context.owner(ctx)
    [{:signal, :map, "flank_point", %{player: player, point: point}}]
  end
end

defmodule BezgelorWorld.Scripts.FlankTanks.Stomp do
  @moduledoc """
  What a Flank Tank runs over (Tank Stomp 42050, 3 m round it: "Use the Flank Tank to run over the small strain
  creatures"): the Deadly Desolate Peeps and Creeping Crawlers of its TargetGroup 6861. The client has the spell as an aura
  that strikes who comes into it; here each of them that comes within 3.5 m of the tank's pilot, inside the circle for
  both by half their hit radius, has the pilot cast it again.
  """
  use BezgelorWorld.Script, creature: [58_557, 46_330], range: 3.5

  alias BezgelorWorld.Quest.FlankTanks
  alias BezgelorWorld.Script.Context

  @impl true
  def on_enter_range(%{guid: player}, ctx) do
    if FlankTanks.quest_of(:vehicle, Context.mounted(ctx, player)),
      do: [{:player_cast, player, 42_050, player}],
      else: :ok
  end
end

defmodule BezgelorWorld.Scripts.FlankTanks.Call do
  @moduledoc "Call in Flank Tank (61038), a RavelSignal to retail's quest script: `BezgelorWorld.Scripts.FlankTanks` has the tank come."
  use BezgelorWorld.Script, spell: 61_038

  @impl true
  def on_cast(player, _spell4_id, _targets, _ctx), do: [{:signal, :map, "call_tank", player}]
end
