defmodule BezgelorWorld.Scripts.Firefighting do
  @moduledoc """
  "Firefighting" (Quest2 6673, Point Firestorm in Celestion; GitHub #1296): what retail's server script ran on the ride in
  the Fire Suppressor, as two recordings of all of it show it (https://www.youtube.com/watch?v=-dg_t2Me-fA, 17:44 to
  19:19, and https://www.youtube.com/watch?v=nzL05sQgl4Y, 27:46 to 29:21); docs/design/designed-values.md, "Firefighting".

  The objectives, by index: 0 "Steal a Fire Suppressor" (10422, the boarding), 1 "Extinguish forest fires" (10462, 18), 2
  "Repair the Fire Suppressor if it overheats" (10426, 3, optional), 3 a hidden checklist of the fires 31645 (11527). The
  second and the third name no unit, only markers up to 160 m wide, so they are this script's alone.

    * **Spray Water** (35409), one of the two buttons of the vehicle's bar (`Zone.Mounts.vehicle_bar/1`), puts out one fire
      wherever it falls: seven of thirteen presses counted with no fire near, or beside a group that counted for itself.
    * **The arms' water** (34525, 5 s, cast by the vehicle again and again) puts out a group of fires as the vehicle passes
      a numbered node of its route. The captured fires are fourteen groups by their checklist index, in the order of the
      route; each counts one, and its bit in the hidden checklist takes it from the player's view (`VisibilityGates`).
      So a ride puts out fourteen, and the rider the four that are left.
    * **Overheating** (35315, 8 s of smoke on the vehicle) comes at the four nodes with the other number. **Repair** (35293)
      counts while it lasts and ends it; at any other time the Datachron says that there is nothing to repair.

  The ride goes on to its end when the quest is done, and the vehicle can be boarded again for what is left.
  """
  use BezgelorWorld.Script, map: [51], objectives: [10_462, 10_426]

  alias BezgelorProtocol.Packets.World
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.VehicleRoutes

  @quest 6673
  @accepted 1
  @extinguish 10_462
  @mend 10_426
  # The index of the hidden checklist.
  @groups 3

  @fire_suppressor 30_875
  @fire 31_645

  # What passes at the numbered nodes of Spline2 9066, by the node's ordinal: the groups of fires (checklist index) that go
  # out, or the vehicle overheats. The four with Spline2Node eventId 1 overheat (21.5, 34.1, 54.7 and 78.2 s of the
  # ride; seen within 0.9 s of that in both recordings). Group 2 counted together with a press, no later than node 9.
  @nodes %{
    5 => [0],
    8 => [1],
    9 => [2, :overheats],
    18 => [:overheats],
    19 => [3],
    22 => [4, 5, 6, 7],
    26 => [8],
    27 => [:overheats],
    28 => [9],
    30 => [10],
    31 => [11],
    34 => [12],
    36 => [13],
    37 => [:overheats]
  }

  # "Activating Water spouts": seen from 2.7 to 3 s after the boarding on, without a gap; its visuals last 5 s.
  @water 34_525
  @first_water_ms 2_700
  @water_ms 5_000
  # "Overheating": its Fluff row lasts 8 s.
  @overheating 35_315
  @overheating_ms 8_000
  @repair_required 279_288
  @nothing_to_repair 320_930
  # ChatChannelType Datachron.
  @datachron 23
  # Who sees the vehicle's spells.
  @view 200.0

  # The state: the riders whose vehicle overheats, with the cast that shows it.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @fire_suppressor}, :activate, ctx) do
    began = now(ctx)

    nodes =
      for {node, ms} <- VehicleRoutes.numbered_nodes(@fire_suppressor),
          at = @nodes[node],
          do: {began + ms, at}

    {[{:timer, {:water, player}, @first_water_ms, nil} | next(ctx, player, nodes)],
     Map.delete(state(ctx), player)}
  end

  def on_activate(_player, _unit, _how, _ctx), do: :ok

  @impl true
  def on_timer({:node, player}, [{_at, passed} | nodes], ctx) do
    if riding?(ctx, player) do
      groups =
        for group <- passed,
            is_integer(group),
            action <- group_out(ctx, player, group),
            do: action

      {overheats, state} =
        if :overheats in passed, do: overheats(ctx, player), else: {[], state(ctx)}

      {groups ++ overheats ++ next(ctx, player, nodes), state}
    else
      {[], Map.delete(state(ctx), player)}
    end
  end

  def on_timer({:water, player}, last, ctx) do
    if riding?(ctx, player) do
      {cast, id} = vehicle_casts(ctx, player, @water)
      cast ++ finished(ctx, player, last) ++ [{:timer, {:water, player}, @water_ms, id}]
    else
      :ok
    end
  end

  def on_timer({:cooled, player}, _data, ctx), do: cooled(ctx, player)

  @impl true
  def on_signal(:sprayed, player, ctx) do
    if riding?(ctx, player) and accepted?(ctx, player),
      do: [{:advance_objective, player, @extinguish, 1}],
      else: :ok
  end

  def on_signal(:repaired, player, ctx) do
    cond do
      not riding?(ctx, player) ->
        :ok

      is_map_key(state(ctx), player) ->
        {actions, state} = cooled(ctx, player)

        {[{:advance_objective, player, @mend, 1}, {:cancel_timer, {:cooled, player}} | actions],
         state}

      true ->
        datachron(player, @nothing_to_repair)
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # The next node something passes at, by the time the ride began: a late timer does not delay those after it.
  defp next(_ctx, _player, []), do: []

  defp next(ctx, player, [{at, _} | _] = nodes),
    do: [{:timer, {:node, player}, max(at - now(ctx), 0), nodes}]

  # A group of fires goes out as one unit of it is used: the hidden checklist counts its bit, and all of the group have it.
  # One that is out already (an earlier ride) counts nothing.
  defp group_out(ctx, player, group) do
    with true <- accepted?(ctx, player) and burning?(ctx, player, group),
         %{guid: fire} <- Enum.find(Context.creatures(ctx, @fire), &(&1.checklist_idx == group)) do
      [{:use_unit, player, fire}, {:advance_objective, player, @extinguish, 1}]
    else
      _ -> []
    end
  end

  defp burning?(ctx, player, group) do
    with %{quests: %{@quest => quest}} <- Context.quest_log(ctx, player),
         {:ok, %{objectives: objectives}} <- Info.get(@quest) do
      not QuestLog.checklist_bit?(quest, Enum.at(objectives, @groups), @groups, group)
    else
      _ -> false
    end
  end

  defp overheats(ctx, player) do
    {cast, id} = vehicle_casts(ctx, player, @overheating)

    {[
       {:packet, player, ServerStoryPanelCustomShow.new(:urgent, @repair_required)},
       {:timer, {:cooled, player}, @overheating_ms} | cast
     ], Map.put(state(ctx), player, id)}
  end

  defp cooled(ctx, player) do
    {id, state} = Map.pop(state(ctx), player)
    {finished(ctx, player, id), state}
  end

  # A spell of the vehicle's own, for its visuals: the vehicle is no creature of the zone and its rider is not their caster.
  defp vehicle_casts(ctx, player, spell4_id) do
    vehicle = Context.riding_guid(ctx, player)
    %{position: at, rotation: rotation} = Context.player(ctx, player)
    yaw = if is_tuple(rotation), do: elem(rotation, 0) / 1, else: 0.0
    id = rem(System.unique_integer([:positive, :monotonic]), 0xFFFFFFFF) + 1

    start = %World.ServerSpellStart{
      server_unique_id: id,
      spell4_id: spell4_id,
      root_spell4_id: spell4_id,
      caster_id: vehicle,
      primary_target_id: vehicle,
      field_position: at,
      yaw: yaw,
      initial_positions: [%{unit_id: vehicle, position: at, yaw: yaw}],
      user_initiated_spell_cast: false
    }

    go = %World.ServerSpellGo{server_unique_id: id, primary_destination: at}
    {to_viewers(ctx, player, [start, go]), id}
  end

  defp finished(_ctx, _player, nil), do: []

  defp finished(ctx, player, id),
    do: to_viewers(ctx, player, [%World.ServerSpellFinish{server_unique_id: id}])

  defp to_viewers(ctx, player, packets) do
    with %{position: at} <- Context.player(ctx, player) do
      viewers = for %{guid: guid} <- Context.players_in_range(ctx, at, @view), do: guid
      for packet <- packets, do: {:packet, viewers, packet}
    else
      _ -> []
    end
  end

  defp datachron(player, text_id) do
    case BezgelorData.get_text(text_id) do
      {:ok, text} ->
        [{:packet, player, %ServerChat{channel_type: @datachron, text: text, unit_id: 0}}]

      _ ->
        []
    end
  end

  defp riding?(ctx, player), do: Context.riding(ctx, player) == @fire_suppressor
  defp accepted?(ctx, player), do: Context.quest_state(ctx, player, @quest) == @accepted

  defmodule Buttons do
    @moduledoc "The two buttons of the Fire Suppressor's bar, told to the quest's map script (`BezgelorWorld.Scripts.Firefighting`)."
    use BezgelorWorld.Script, spell: [35_293, 35_409]

    @impl true
    def on_cast(player, 35_293, _targets, _ctx), do: [{:signal, :map, :repaired, player}]
    def on_cast(player, 35_409, _targets, _ctx), do: [{:signal, :map, :sprayed, player}]
  end
end
