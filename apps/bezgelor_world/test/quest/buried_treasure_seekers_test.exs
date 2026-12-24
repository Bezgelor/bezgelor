defmodule BezgelorWorld.Quest.BuriedTreasureSeekersTest do
  @moduledoc """
  "RESCUE OP: Buried Treasure Seekers" (Soldier path mission 2303, Wilderrun; report 3533, #3057): six of the eight
  Lopp Burrows dug up finish it, for either faction, and out of each comes a Rescued Treasure Seeker as a recording of
  the live game shows (`BezgelorWorld.Scripts.RescuedTreasureSeekers`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.MemoryStore
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.RescuedTreasureSeekers, as: Seekers

  @moduletag :path_missions
  @moduletag timeout: 600_000

  @mission 2303
  @wilderrun 1402
  @burrow 39_625
  @beacons %{166 => 39_497, 167 => 39_496}
  @beacon_place {3085.0, -802.6, -5007.0}
  @cavern {3334.9, -854.3, -4840.4}
  @cave_mouth {3186.0, -800.7, -4994.0}

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script, name: "BurrowSpawner"

    @impl true
    def on_signal({:spawn, creature_id, position}, _data, _ctx),
      do: [{:spawn, creature_id, position, %{tag: creature_id}}]

    def on_signal(_name, _data, _ctx), do: :ok

    # A witness: a press that reached the scripts. The zone runs the map's scripts before the unit's own, in one call.
    @impl true
    def on_activate(_player, %{creature_id: 39_625}, _kind, _ctx),
      do: [{:log, :debug, "burrow pressed"}]

    def on_activate(_player, _unit, _kind, _ctx), do: :ok
  end

  # The script as the registry binds it to a burrow, and the witness.
  defp scripts(world) do
    burrow =
      for {module, args} <- Registry.lookup(:creature, @burrow),
          do: {:creature, [@burrow], module, args}

    [{:map, [world], Spawner, nil} | burrow]
  end

  defp presses(zone), do: Enum.count(actions(zone), &match?({"BurrowSpawner", {:log, _, _}}, &1))

  # The Creature2 ids of the Lopps brought out so far.
  defp brought_out(zone),
    do:
      for(
        {_, {:spawn, creature, _, _}} <- actions(zone),
        creature == Seekers.lopp(),
        do: creature
      )

  defp mission_update(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, r} = PacketReader.read_bits(r, 32)
    {:ok, state, _} = PacketReader.read_bits(r, 32)
    %{id: id, completed: completed == 1, flags: flags, state: state}
  end

  defp await_mission(timeout \\ 60_000) do
    case mission_update(await_packet(:server_path_mission_update, timeout)) do
      %{id: @mission} = update -> update
      _ -> await_mission(timeout)
    end
  end

  defp soldier(zone, id, faction, position, path \\ 0) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        health: 100_000,
        character: [active_path: path, world_zone_id: @wilderrun, faction_id: faction, level: 40]
      )

    _ = collect_packets(300)
    guid
  end

  for {name, faction, id} <- [{"Dominion", 166, 9_103_057}, {"Exile", 167, 9_103_058}] do
    test "the #{name}'s Soldier starts at their beacon and finishes with six burrows" do
      zone =
        start_zone(
          world_id: 22,
          instance_id: 830_000 + System.unique_integer([:positive]),
          scripts: scripts(22),
          load_timeout: 240_000
        )

      guid = soldier(zone, unquote(id), unquote(faction), @beacon_place)

      assert [beacon] = creatures_of(zone, @beacons[unquote(faction)], @beacon_place, 5.0)
      Instance.activate_unit(zone, guid, beacon.entity.guid, :plain)
      assert %{completed: false, flags: 0, state: 1} = await_mission()

      # The other faction's beacon stands on the same spot, out of this one's view.
      assert [other] = creatures_of(zone, @beacons[333 - unquote(faction)], @beacon_place, 5.0)
      hidden = Instance.hidden_units(zone, guid)
      assert other.entity.guid in hidden
      refute beacon.entity.guid in hidden

      assert [_, _, _, _, _, _, seventh, _] =
               burrows = creatures_of(zone, @burrow, @cavern, 250.0)

      for {burrow, n} <- Enum.with_index(Enum.take(burrows, 6), 1) do
        Instance.player_moved(zone, guid, burrow.entity.position, nil)
        Instance.activate_unit(zone, guid, burrow.entity.guid, :cast)
        assert %{flags: ^n, completed: done} = await_mission()
        assert done == (n == 6)
        assert eventually(fn -> length(brought_out(zone)) == n end, 5_000), "burrow #{n}"
      end

      assert MemoryStore.dump(unquote(id)).missions[@mission].completed

      # The mission done, a seventh burrow counts nothing and brings nobody out.
      Instance.player_moved(zone, guid, seventh.entity.position, nil)
      Instance.activate_unit(zone, guid, seventh.entity.guid, :cast)
      assert eventually(fn -> presses(zone) == 7 end, 10_000)
      assert length(brought_out(zone)) == 6
      assert script_errors(zone) == []
    end
  end

  describe "a dig" do
    # A zone of its own with one burrow at `at` and a Soldier 2 m from it.
    defp cavern(id, opts \\ []) do
      at = {3323.5, -857.0, -4916.9}
      world = 963_000 + System.unique_integer([:positive])
      zone = start_zone(world_id: world, scripts: scripts(world))
      guid = soldier(zone, id, 166, {3323.5, -857.0, -4918.9}, opts[:path] || 0)

      trigger(zone, "BurrowSpawner", :on_signal, [{:spawn, @burrow, at}, nil])

      trigger(zone, "BurrowSpawner", :on_signal, [
        {:spawn, @beacons[166], {3330.0, -857.0, -4916.9}},
        nil
      ])

      assert eventually(fn -> creatures_of(zone, @beacons[166], at) != [] end, 5_000)
      [burrow] = creatures_of(zone, @burrow, at)
      [beacon] = creatures_of(zone, @beacons[166], at)
      %{zone: zone, guid: guid, at: at, burrow: burrow.entity.guid, beacon: beacon.entity.guid}
    end

    test "brings the Lopp out behind the digger with one of its lines, hides the burrow, and sends the Lopp off" do
      %{zone: zone, guid: guid, at: at, burrow: burrow, beacon: beacon} = cavern(9_103_060)
      Instance.activate_unit(zone, guid, beacon, :plain)
      assert %{state: 1} = await_mission()

      Instance.activate_unit(zone, guid, burrow, :cast)
      assert %{flags: 1} = await_mission()

      # The run off comes last, 2.5 s after the dig.
      assert_action(zone, {:patrol, _, _, %{mode: :one_shot}}, 10_000)
      done = for {name, action} <- actions(zone), name != "BurrowSpawner", do: action

      assert [creature] = for({:spawn, creature, ^at, _} <- done, do: creature)
      assert creature == Seekers.lopp()
      assert [line] = for({:say, _, {:text_id, line}} <- done, do: line)
      assert line in Seekers.lines()
      assert {:hide_from, guid, :self} in done

      # 2 m past the digger, who stands 2 m from the burrow.
      assert [landing] = for({:move_to, _, landing, _} <- done, do: landing)
      assert Context.distance(landing, {3323.5, -857.0, -4920.9}) < 0.01

      # From where it stands, the whole way of this burrow.
      way = Seekers.route(at)
      assert [[from | ^way]] = for({:patrol, _, route, _} <- done, do: route)
      assert Context.distance(from, landing) < 0.5
      assert {:set_flags, {:spawned, {:lopp, guid}}, %{passive: true}} in done

      timers = for {:timer, {name, _}, ms} <- done, into: %{}, do: {name, ms}
      assert %{fade: 1_000, run: 2_500, back: 300_000, gone: gone} = timers
      assert_in_delta gone, 31_600, 1_500

      # It walks to the first point of the way, not past it.
      [first | _] = way

      assert eventually(
               fn ->
                 Enum.any?(lopps(zone, at), fn %{ai: ai} ->
                   first in (Map.get(ai, :movement_path) || [])
                 end)
               end,
               10_000
             )

      # The burrow is out of the digger's view: another press brings nothing.
      assert burrow in Instance.hidden_units(zone, guid)
      Instance.activate_unit(zone, guid, burrow, :cast)
      assert eventually(fn -> presses(zone) == 2 end, 10_000)
      assert [_] = brought_out(zone)

      # Its time over, the burrow is back; its run over, the Lopp is gone.
      name = Enum.find_value(script_list(zone), &(&1.name =~ "RescuedTreasureSeekers" && &1.name))
      trigger(zone, name, :on_timer, [{:back, guid}, nil])
      assert eventually(fn -> burrow not in Instance.hidden_units(zone, guid) end, 5_000)
      assert [_] = lopps(zone, at)
      trigger(zone, name, :on_timer, [{:gone, {:lopp, guid}}, nil])
      assert eventually(fn -> lopps(zone, at) == [] end, 5_000)
      assert script_errors(zone) == []
    end

    test "that counts nothing brings no Lopp out: before the beacon, and on another path" do
      for {id, path} <- [{9_103_061, 0}, {9_103_062, 2}] do
        %{zone: zone, guid: guid, burrow: burrow} = cavern(id, path: path)
        Instance.activate_unit(zone, guid, burrow, :cast)
        assert eventually(fn -> presses(zone) == 1 end, 10_000)
        assert brought_out(zone) == []
      end
    end
  end

  defp lopps(zone, at), do: creatures_of(zone, Seekers.lopp(), at, 250.0)

  test "every burrow has a way to the cavern's mouth, without a leap" do
    assert length(Seekers.burrows()) == 8

    for burrow <- Seekers.burrows() do
      route = Seekers.route(burrow)
      assert List.last(route) == @cave_mouth
      assert Context.distance(burrow, hd(route)) < 30.0

      for {a, b} <- Enum.zip(route, tl(route)) do
        d = Context.distance(a, b)
        assert d < 60.0 and abs(elem(a, 1) - elem(b, 1)) <= 0.8 * d, inspect({burrow, a, b})
      end
    end
  end
end
