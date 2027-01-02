defmodule BezgelorWorld.Quest.TearGasTest do
  @moduledoc """
  "Tear Gas" (Quest2 5489, Whitevale, Deadrock Prison; GitHub #1384): "Hop onto a Deadrock Patrol Copter"
  (QuestObjective 8132) and "Drop Tear Gas onto Hostile Inmates from the Deadrock Patrol Copter" (13904, 30). The copter
  stood still for 5 s with its rider and set them down, and had no gas; nine more stood in the prison yard.

  The client tables have the ride: Spline2 11288, which nothing else uses, leaves the copter's place, goes twice round
  the yard and comes back; ActionBarShortcutSet 358 holds one button, Spell4 40527 "Tear Gas - Bombing Run - Whitevale -
  Q5489" (aimed at the ground up to 60 m off, a 20 m circle, AoE TargetGroup 4607 = the inmates the step counts).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, PacketWriter, TaxiFlight}
  alias BezgelorProtocol.Packets.World.Housing.ServerShowActionBar
  alias BezgelorWorld.Quest.MemoryStore

  @quest 5489
  @copter 37_464
  @gas 40_527
  @bar 358
  @run 11_288
  # WorldLocation2 29674, the marker of "Hop onto a Deadrock Patrol Copter".
  @copter_at {1486.02, -996.4, -215.2}
  # TargetGroup 4607 (2393 and 4606).
  @inmates [
    23_097,
    23_098,
    37_421,
    37_423,
    37_428,
    37_430,
    37_431,
    37_433,
    22_587,
    61_912,
    61_914
  ]
  # On the run, over the yard.
  @over_yard {1470.0, -950.0, 111.0}
  # The gas's cooldown is 5 s, its circle 20 m, its range 60 m, and it takes at most 10 units.
  @cooldown_ms 5_100
  @circle 20.0
  @reach 55.0
  @most 10

  setup do
    id = 81_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})

    # (the script as the server finds it)
    scripts =
      for {module, args} <- BezgelorWorld.Script.Registry.lookup(:spell, @gas),
          do: {:spell, [@gas], module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 872_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {x, y, z} = @copter_at

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 23, faction_id: 166],
        health: 1_000_000
      )

    collect_packets(300)
    {:ok, id: id, zone: zone, guid: guid}
  end

  test "the copters stand where players saw them, and none in the prison yard", %{zone: zone} do
    assert [{1430.5, -171.5}, {1465.5, -200.5}, {1486.5, -215.5}] =
             zone
             |> copters()
             |> Enum.map(fn c -> {elem(c.entity.position, 0), elem(c.entity.position, 2)} end)
             |> Enum.sort()
  end

  test "hopping on does the first step, flies the run, and the copter is there to board again",
       c do
    flight = board(c.zone, c.guid)
    assert %{splines: [%{spline_id: @run}], destination: %{position: destination}} = flight
    assert flat_distance(destination, @copter_at) < 30.0

    state = take_off(c.zone, c.guid, flight)
    assert eventually(fn -> objectives(c.id) == [1, 0] end, 2_000)
    [copter | _] = copters(c.zone)
    refute copter.entity.guid in (player_info(c.zone, c.guid)[:hidden_units] || [])

    state = fly_to_end(state)
    refute Map.has_key?(state.session_data, :taxi_flight)
    assert eventually(fn -> player_info(c.zone, c.guid).taxi == nil end, 2_000)
    assert objectives(c.id) == [1, 0], "the ride itself drops nothing"

    refute copter.entity.guid in (player_info(c.zone, c.guid)[:hidden_units] || [])
    Instance.player_moved(c.zone, c.guid, @copter_at, nil)
    assert %{splines: [%{spline_id: @run}]} = board(c.zone, c.guid)
    assert script_errors(c.zone) == []
  end

  test "the rider has the Tear Gas bar for as long as the ride lasts", c do
    assert BezgelorData.Store.action_bar_shortcut(@bar, 0) == {6, @gas}
    assert press(c.zone, c.guid, @copter_at) == :none

    flight = board(c.zone, c.guid)
    {_packets, state} = TaxiFlight.start(connection_state(c.zone, c.guid), flight)
    assert {:server_show_action_bar, bar_payload(@bar, c.guid)} in collect_packets(500)

    fly_to_end(state)
    assert {:server_show_action_bar, bar_payload(0, 0)} in collect_packets(1_000)
    assert press(c.zone, c.guid, @copter_at) == :none
  end

  test "the gas counts one for each inmate it reaches", c do
    take_off(c.zone, c.guid, board(c.zone, c.guid))
    assert eventually(fn -> objectives(c.id) == [1, 0] end, 2_000)
    Instance.player_moved(c.zone, c.guid, @over_yard, nil)
    {at, hit} = best_drop(c.zone, @over_yard)
    assert length(hit) >= 2

    assert press(c.zone, c.guid, at) == :cast
    expected = [1, min(length(hit), @most)]

    assert eventually(fn -> objectives(c.id) == expected end, 5_000),
           inspect({objectives(c.id), expected})

    Process.sleep(500)
    assert objectives(c.id) == expected
    assert script_errors(c.zone) == []
  end

  test "the gas counts nothing on foot", c do
    MemoryStore.save_quest(c.id, %{id: @quest, state: 1, flags: 2, objectives: [1, 0], reset: nil})

    {at, [_ | _]} = best_drop(c.zone, @over_yard)
    Instance.player_moved(c.zone, c.guid, @over_yard, nil)

    Instance.cast_spell(c.zone, c.guid, %{
      spell4_id: @gas,
      target_id: 0,
      client_cast_id: 9,
      ground_position: at
    })

    Process.sleep(2_500)
    assert [_, 0] = objectives(c.id)
  end

  @tag timeout: 300_000
  test "a few runs are enough: 30 inmates, and the quest can be handed in", c do
    flight = board(c.zone, c.guid)
    take_off(c.zone, c.guid, flight)
    [spline] = flight.splines

    # A drop every 5.1 s, where the copter is on its run then; the next run goes on where this one ends.
    Enum.reduce_while(0..40, nil, fn n, _ ->
      at = BezgelorCore.Spline.position_at(spline, rem(n * @cooldown_ms, trunc(spline.cycle_ms)))
      Instance.player_moved(c.zone, c.guid, at, nil)

      with {point, [_ | _]} <- best_drop(c.zone, at) do
        press(c.zone, c.guid, point)
        Process.sleep(@cooldown_ms)
      end

      if objectives(c.id) == [1, 30], do: {:halt, nil}, else: {:cont, nil}
    end)

    assert objectives(c.id) == [1, 30]
    assert %{state: 2} = c.id |> MemoryStore.dump() |> get_in([:quests, @quest])
  end

  # -- helpers -------------------------------------------------------------------------------------

  # The nearest to the marker first.
  defp copters(zone),
    do:
      zone
      |> creatures_of(@copter, @copter_at, 400.0)
      |> Enum.sort_by(&flat_distance(&1.entity.position, @copter_at))

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp board(zone, guid) do
    Instance.board_vehicle(zone, guid, hd(copters(zone)).entity.guid, 3, 0)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
    flight
  end

  defp take_off(zone, guid, flight) do
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    collect_packets(300)
    assert player_info(zone, guid).taxi.creature_id == @copter
    state
  end

  # The flight's legs, one after the other, to its end.
  defp fly_to_end(state) do
    Enum.reduce_while(1..10, state, fn _, state ->
      case state.session_data do
        %{taxi_flight: %{ref: ref}} ->
          {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
          {:cont, state}

        _ ->
          {:halt, state}
      end
    end)
  end

  # The vehicle bar's first button, its reticle placed at `point` (ClientGameCommand).
  defp press(zone, guid, point) do
    Instance.bar_button(zone, guid, %{
      set: 0,
      index: 0,
      target: 0,
      position: point,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  # The point within reach of `from` whose circle holds the most living inmates, on one of them:
  # `{point, guids in the circle}`.
  defp best_drop(zone, from) do
    units =
      for {_, c} <- state(zone).zone_creatures.creatures,
          c.entity.creature_id in @inmates and c.ai.state != :dead,
          do:
            {c.entity.guid, c.entity.position,
             BezgelorWorld.Spell.Unit.hit_radius(c.entity.creature_id)}

    units
    |> Enum.filter(fn {_, at, _} -> distance(at, from) < @reach end)
    |> Enum.map(fn {_, at, _} ->
      {at, for({guid, p, r} <- units, flat_distance(p, at) <= @circle + r, do: guid)}
    end)
    |> Enum.max_by(fn {_, hit} -> length(hit) end, fn -> {from, []} end)
  end

  defp bar_payload(set_id, unit_id) do
    {:ok, writer} =
      ServerShowActionBar.write(
        %ServerShowActionBar{shortcut_set: 0, shortcut_set_id: set_id, unit_id: unit_id},
        PacketWriter.new()
      )

    PacketWriter.to_binary(writer)
  end

  defp connection_state({world_id, instance_id} = zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)

    %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: guid,
        entity: entity
      }
    }
  end

  defp player_info(zone, guid), do: state(zone).player_info[guid]
  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp flat_distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
