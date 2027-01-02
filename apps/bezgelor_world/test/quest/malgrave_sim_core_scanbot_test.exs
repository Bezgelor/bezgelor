defmodule BezgelorWorld.Quest.MalgraveSimCoreScanbotTest do
  @moduledoc """
  "Sim Core: The Malgrave Trail" (Quest2 9091, Grimvault; GitHub #3915). Its player takes Barkberry's scanbot Jetsome
  (Creature2 53341) over the Sim Core and uses the Ground Penetrating Radar on three marked places. Jetsome stood still
  with its rider for 5 s and put them down again.

  The client tables have the ride: Jetsome is a Taxi, Spline2 17066 starts and ends at it and circles over the three
  Radar Targets (53344), and the radar, Spell4 57413, is the one button of ActionBarShortcutSet 483.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, PacketWriter, TaxiFlight}
  alias BezgelorProtocol.Packets.World.Housing.ServerShowActionBar
  alias BezgelorWorld.Quest.MemoryStore

  @quest 9091
  @jetsome 53_341
  @target 53_344
  @radar 57_413
  @bar 483
  @flight 17_066
  @jetsome_at {1897.481, -859.016, 1625.116}
  @sim_core {1915.6, -866.1, 1341.1}
  # Southern Grimvault's scientist, who waits beside one of the targets.
  @barkberry_at {1907.127, -866.714, 1344.634}
  @range 90.0
  # The radar's cooldown is 2 s.
  @cooldown_ms 2_100

  setup do
    id = 79_500 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0],
      reset: nil
    })

    zone = start_zone(world_id: 1061, instance_id: 880_000 + System.unique_integer([:positive]))
    {x, y, z} = @jetsome_at

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 50, faction_id: 166],
        health: 1_000_000
      )

    collect_packets(300)
    {:ok, id: id, zone: zone, guid: guid}
  end

  test "Jetsome flies its rider over the Sim Core and back to Barkberry", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    flight = board(zone, guid)
    assert %{splines: [%{spline_id: @flight} = spline], destination: %{position: down}} = flight
    assert distance(down, @jetsome_at) < 10.0
    assert eventually(fn -> objectives(id) == [1, 0, 0] end, 2_000)

    for %{entity: %{position: at}} <- targets(zone) do
      nearest =
        0..trunc(spline.cycle_ms)//200 |> Enum.map(&distance(over(spline, &1), at)) |> Enum.min()

      assert nearest < @range, "the flight stays #{round(nearest)} m from #{inspect(at)}"
    end
  end

  test "the rider has the radar for as long as the ride lasts", %{zone: zone, guid: guid} do
    assert BezgelorData.Store.action_bar_shortcut(@bar, 0) == {6, @radar}
    assert press(zone, guid, @sim_core) == :none

    flight = board(zone, guid)
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    assert {:server_show_action_bar, bar_payload(@bar, guid)} in collect_packets(500)

    fly_to_end(state)
    assert {:server_show_action_bar, bar_payload(0, 0)} in collect_packets(1_000)
    assert press(zone, guid, @sim_core) == :none
  end

  @tag timeout: 120_000
  test "one flight is enough for the three marked places", %{id: id, zone: zone, guid: guid} do
    assert length(targets(zone)) == 3
    flight = board(zone, guid)
    take_off(zone, guid, flight)
    [spline] = flight.splines

    left =
      Enum.reduce(0..trunc(spline.cycle_ms / @cooldown_ms), targets(zone), fn n, left ->
        at = over(spline, n * @cooldown_ms)
        Instance.player_moved(zone, guid, at, nil)

        case Enum.find(left, &(distance(&1.entity.position, at) < @range - 5.0)) do
          nil ->
            left

          target ->
            assert press(zone, guid, target.entity.position) == :cast
            scanned = 3 - length(left) + 1

            assert eventually(fn -> objectives(id) == [1, scanned, 0] end, 5_000),
                   inspect({scanned, objectives(id)})

            Process.sleep(@cooldown_ms)
            List.delete(left, target)
        end
      end)

    assert left == []
    assert objectives(id) == [1, 3, 0]
  end

  test "the radar is for the marked place, not for the scientist beside it", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    take_off(zone, guid, board(zone, guid))
    Instance.player_moved(zone, guid, {1918.3, -831.2, 1339.9}, nil)

    # Barkberry (53429) stands 3 m from this point, and the Radar Target 8 m.
    near =
      Enum.min_by(targets(zone), &distance(&1.entity.position, @barkberry_at)).entity.position

    {x, y, z} = @barkberry_at
    {tx, _, tz} = near
    assert press(zone, guid, {x + (tx - x) * 0.3, y, z + (tz - z) * 0.3}) == :cast
    assert eventually(fn -> objectives(id) == [1, 1, 0] end, 5_000), inspect(objectives(id))
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp targets(zone), do: creatures_of(zone, @target, @sim_core, 100.0)

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp over(spline, ms), do: BezgelorCore.Spline.position_at(spline, ms)

  defp board(zone, guid) do
    [jetsome] = creatures_of(zone, @jetsome, @jetsome_at, 20.0)
    Instance.board_vehicle(zone, guid, jetsome.entity.guid, 3, 0)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
    flight
  end

  defp take_off(zone, guid, flight) do
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    collect_packets(300)
    assert state(zone).player_info[guid].taxi.creature_id == @jetsome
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

  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
