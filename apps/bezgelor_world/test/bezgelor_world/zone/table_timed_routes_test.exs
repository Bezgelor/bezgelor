defmodule BezgelorWorld.Zone.TableTimedRoutesTest do
  @moduledoc """
  Captured creatures whose spline has speed -1 go along it by the times of the client's own table (Spline2Node frameTime).
  They went along its nodes as waypoints, at 3 m/s: a ship of Whitevale that goes round in 36 s took half an hour.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The first load of world 51 on a loaded machine.
  @moduletag timeout: 300_000

  alias BezgelorCore.{AI, Spline}
  alias BezgelorData.Store
  alias BezgelorProtocol.{CreatureMovement, PacketReader}
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Zone.{Creatures, SceneProps}

  @worlds [22, 51, 1061]
  # A ship of Thermock Hold (Whitevale).
  @ship 21_776

  # The captured spawns on such a spline, as the zone gets them, and the units made of them (the two avalanches of
  # Whitevale's Explorer event are not spawned: `SceneProps.unrun_event?/1`).
  defp units(world) do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world)
    timed = Enum.filter(spawns, &match?(%{spline_config: %{speed: speed}} when speed < 0, &1))
    {_count, cs} = Creatures.load_spawns(Creatures.new(world), spawns: timed)
    {Enum.count(timed, &(not SceneProps.unrun_event?(&1.creature_id))), Creatures.list(cs)}
  end

  defp table_seconds(spline_id) do
    {:ok, %{nodes: nodes}} = Store.get_spline(spline_id)
    travelled = Enum.slice(nodes, 1..-2//1)
    List.last(travelled).frame_time - hd(travelled).frame_time
  end

  test "every one takes the table's time, in the mode it was captured with" do
    found =
      for world <- @worlds, {count, units} = units(world), unit <- units do
        assert count == length(units)
        %{spline_config: %{spline_id: id, mode: mode}, creature_id: creature} = unit.spawn_def

        assert %Spline{spline_id: ^id, mode: ^mode} = route = unit.ai.patrol_spline,
               "#{creature} has no route"

        assert_in_delta route.cycle_ms / 1000, table_seconds(id), 0.05, "#{creature} on #{id}"
        creature
      end

    assert length(found) == 41
  end

  test "a ship on a far round is under way from the load on and seen from afar, and nothing else is" do
    far =
      for world <- @worlds,
          {_count, units} = units(world),
          %{spawn_def: %{far_view: range}} = unit <- units do
        # (the attackships over the cannon of "Anti-Air Support" may have a range of their own: it fires at them from farther off)
        if unit.spawn_def.creature_id != 20_431, do: assert(range == 300.0)
        assert unit.ai.patrol_spline.mode == 2
        assert AI.spline_progress(unit.ai, System.monotonic_time(:millisecond))
        {world, unit.spawn_def.creature_id}
      end

    assert Enum.frequencies(far) == %{
             {22, 23_417} => 1,
             {22, 29_779} => 1,
             {22, 45_564} => 3,
             {22, 45_575} => 2,
             {51, 20_431} => 2,
             {51, 21_776} => 4,
             {51, 21_783} => 1,
             {51, 21_785} => 1,
             {51, 21_786} => 1,
             {51, 21_868} => 2,
             {51, 34_608} => 5,
             {51, 34_612} => 3
           }
  end

  test "a player on the move is sent a ship within 300 m, and not one farther off" do
    {_count, units} = units(51)
    ship = Enum.find(units, &(&1.spawn_def.creature_id == @ship))
    guid = ship.entity.guid
    now = System.monotonic_time(:millisecond)
    cs = %{Creatures.new(51) | creatures: %{guid => ship}, far_view: MapSet.new([guid])}
    {x, y, z} = Creatures.get(cs, guid, now).entity.position
    none = MapSet.new()
    view = fn metres, known -> Creatures.view_diff(cs, {x + metres, y, z}, 200.0, 220.0, known, none, now) end

    assert {[{^guid, _}], []} = view.(290.0, none)
    assert {[], []} = view.(310.0, none)
    assert {[], []} = view.(290.0, MapSet.new([guid]))
    # (kept a tenth farther, so that it does not come and go at the edge)
    assert {[], []} = view.(320.0, MapSet.new([guid]))
    assert {[], [^guid]} = view.(340.0, MapSet.new([guid]))
  end

  test "a ship that was destroyed sets out again with its respawn" do
    {_count, units} = units(51)
    # Its spawn lies near the end of its round, not at its first point.
    ship = Enum.find(units, &(&1.spawn_def.spline_config.spline_id == 20_331))
    guid = ship.entity.guid
    dead = put_in(ship.ai, %{ship.ai | state: :dead, movement_start_time: nil})
    # This process is a client that has the ship.
    CreatureViewers.add(guid, self())
    cs = %{Creatures.new(51) | creatures: %{guid => dead}}
    [back] = cs |> Creatures.respawn(guid) |> Creatures.list()
    assert AI.spline_progress(back.ai, System.monotonic_time(:millisecond) + 1_000)

    # The last it is told is the way, from the place of it beside the ship's spawn (the stop came before).
    %{patrol_spline: route, patrol_spline_elapsed: elapsed} = back.ai
    commands = for {:server_entity_command, data} <- casts(), do: {:server_entity_command, data}
    assert [{id, t}] = spline_starts(guid, [List.last(commands)])
    assert id == route.spline_id
    assert elapsed / route.cycle_ms > 0.9
    assert_in_delta t, elapsed / route.cycle_ms, 0.03
  end

  test "a unit that comes into the world is shown at once as far as it is seen, and no farther" do
    zone = {world_id, instance_id} = start_zone()
    {x, y, z} = here = {1000.0, 10.0, 1000.0}
    enter(zone, connection(), id: 89_000 + System.unique_integer([:positive]), position: here)

    # A ship on a far round, one of "Anti-Air Support" (500 m), and any other unit.
    for {far_view, distance, shown?} <- [{300.0, 290.0, true}, {300.0, 350.0, false}, {true, 350.0, true}, {false, 250.0, false}] do
      {:ok, guid} = CreatureManager.spawn_creature(1, {x + distance, y, z}, world_id)
      # (Before it is one seen from afar: the zone looks at those by itself, once a second.)
      assert CreatureViewers.viewers(guid) == []
      Instance.update_creature(zone, guid, &Map.put(&1, :spawn_def, Map.put(&1.spawn_def || %{}, :far_view, far_view)))

      send(GenServer.whereis(Instance.via_tuple(world_id, instance_id)), {:introduce_creature, guid})
      assert %{} = Instance.get_creature(zone, guid)

      assert CreatureViewers.viewers(guid) != [] == shown?, "far_view #{inspect(far_view)} at #{distance} m"
    end
  end

  test "a ship that has been under way for days is sent a time within its round" do
    {_count, units} = units(51)
    %{ai: %{patrol_spline: route}} = Enum.find(units, &(&1.spawn_def.creature_id == @ship))
    assert %{position: t} = List.last(CreatureMovement.spline_commands(route, 16_601.25))
    assert_in_delta t, 0.25, 1.0e-9
    assert %{position: t} = List.last(CreatureMovement.spline_commands(%{route | mode: 6}, 16_601.25))
    assert_in_delta t, 1.25, 1.0e-9
  end

  test "who stands still under its way is sent the ship as it comes by, and it is taken away as it flies on" do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 887_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: []
      )

    # Under the middle of its way, more than a kilometre from its start.
    {_count, units} = units(51)

    %{ai: %{patrol_spline: route, spawn_position: start}} =
      Enum.find(units, &(&1.spawn_def.creature_id == @ship))

    {x, y, z} = Spline.position_at(route, route.cycle_ms / 2)
    assert AI.distance(start, {x, y, z}) > 500.0

    conn = connection()
    # (a client whose packets nobody reads)
    rider = connection(spawn_link(fn -> Process.sleep(:infinity) end))
    [id, rider_id] = for _ <- 1..2, do: 89_000 + System.unique_integer([:positive])

    for {player, connection} <- [{id, conn}, {rider_id, rider}],
        do: enter(zone, connection, id: player, position: {x, y - 50.0, z}, character: [level: 50])

    seen = fn ->
      Enum.find_value(creatures_of(zone, @ship, {x, y, z}, 300.0), fn %{entity: e} ->
        if conn in CreatureViewers.viewers(e.guid), do: e.guid
      end)
    end

    assert guid = eventually(seen, 60_000)
    # Once each: the ship and its way (the look comes back every second). The zone sends this right before the ship.
    assert_receive {:remember_creature, ^guid}, 60_000
    sent = collect_packets_for(2_500)
    assert Enum.count(sent, &match?({:server_entity_create, <<^guid::little-32, _::bitstring>>}, &1)) == 1
    assert [{_spline, _t}] = spline_starts(guid, sent)

    # One of the two gets on it: that one keeps it. (Its round takes 49 s.)
    Instance.player_platform(zone, player_guid(rider_id), guid)
    assert_receive {:sent, :server_entity_destroy, <<^guid::little-32, _::bitstring>>, _}, 60_000
    assert_receive {:forget_creature, ^guid}, 5_000
    assert eventually(fn -> CreatureViewers.viewers(guid) == [rider] end, 2_000)
  end

  defp casts do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> [{opcode, data} | casts()]
    after
      0 -> []
    end
  end

  # The spline and time parameter of each SetPositionSpline the unit was sent.
  defp spline_starts(guid, packets) do
    for {:server_entity_command, <<^guid::little-32, _::bitstring>> = data} <- packets,
        start = spline_start(data),
        do: start
  end

  # (unit, time, two flags, the count; SetMode, SetState and the two defaults come before it)
  defp spline_start(data) do
    r =
      Enum.reduce_while([32, 32, 7, 5, 32, 5, 32, 6, 6], PacketReader.new(data), fn n, r ->
        case PacketReader.read_bits(r, n) do
          {:ok, _, r} -> {:cont, r}
          _ -> {:halt, nil}
        end
      end)

    with %{} <- r,
         {:ok, 5, r} <- PacketReader.read_bits(r, 5),
         {:ok, id, r} <- PacketReader.read_bits(r, 32),
         {:ok, _speed, r} <- PacketReader.read_bits(r, 32),
         {:ok, bits, _} <- PacketReader.read_bits(r, 32) do
      <<t::float-32>> = <<bits::32>>
      {id, t}
    else
      _ -> nil
    end
  end
end
