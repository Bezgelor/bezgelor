defmodule BezgelorWorld.Path.FarsideTrackingTest do
  @moduledoc """
  The Explorer's three TRACKING missions on Farside (`BezgelorWorld.Path.Tracking`): "Paradoxical Anomalies" (1678, the
  moon), "Drifting Toward Love" (2269, Bio-Dome 3) and "Hidden Flamewalker Treasure" (2315, Bio-Dome 4). Each from
  Start to its reward, with too few clouds, too far behind, and who sees the units at the start and the end.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.{MemoryStore, Tracking}

  @farside 1421
  # The WorldZone of Farside's Explorer episode (239).
  @episode_zone 936
  @explorer 3
  @soldier 0

  @entered :server_path_explorer_power_map_entered
  @started :server_path_explorer_power_map_started
  @waiting :server_path_explorer_power_map_waiting
  @failed :server_path_explorer_power_map_failed
  @advanced :server_path_mission_advanced

  # mission => its traveler, its cloud and the spell of one, by the client's tables.
  @missions %{
    1678 => %{traveler: 29_838, cloud: 29_844, spell: 34_026},
    2269 => %{traveler: 39_387, cloud: 39_399, spell: 41_479},
    2315 => %{traveler: 39_645, cloud: 39_673, spell: 41_570}
  }

  # mission => the unit that stands at the start until the run, and the one at the end once it is done.
  @standing %{2269 => {44_487, 39_401}, 2315 => {44_706, 44_707}}

  setup do
    id = 76_000 + System.unique_integer([:positive])
    for i <- [id, id + 1], do: MemoryStore.reset(i)
    on_exit(fn -> for i <- [id, id + 1], do: MemoryStore.reset(i) end)

    zone =
      start_zone(
        world_id: @farside,
        instance_id: 860_000 + System.unique_integer([:positive]),
        load_timeout: 60_000,
        scripts: [
          {:map, [@farside], BezgelorWorld.Scripts.PathTracking,
           %{world_id: @farside, slug: {:path_tracking, @farside}}}
        ]
      )

    # The run's own timers (all over a second) are fired by hand: no test races the flight.
    hold_timers(zone, script(zone, "PathTracking").id, 1_001)
    {:ok, id: id, zone: zone}
  end

  describe "the plans" do
    test "1678 flies 681 m over the moon without a pause, ten clouds and none needed" do
      assert %{needed: 0, threshold: 60, pause_ms: 10_000, legs: [_]} = plan = plan(1678)
      assert length(plan.clouds) == 10
      assert_in_delta plan.fly_ms / 1000, 681 / 7, 1.0
    end

    test "2269 stops four times for 20 s, twelve clouds and nine needed" do
      assert %{needed: 9, threshold: 30, pause_ms: 10_000} = plan = plan(2269)
      assert length(plan.clouds) == 12
      assert length(plan.legs) == 5

      flown =
        [plan.start | Enum.flat_map(plan.legs, & &1.points)]
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.sum_by(fn [a, b] -> distance(a, b) end)

      assert_in_delta plan.fly_ms / 1000, flown / 7 + 4 * 20, 1.5
    end

    # Two ways begin at its place (13584 and 11924). The one taken turns at (4528.8, -1529.9) and ends beside the gold.
    test "2315 runs 1038 m, fourteen clouds and twelve needed, and ends where the archive saw the Pell" do
      assert %{needed: 12, threshold: 50, pause_ms: 10_000, legs: [leg]} = plan = plan(2315)
      assert length(plan.clouds) == 14
      assert_in_delta plan.fly_ms / 1000, 1038 / 9, 1.0
      assert Enum.any?(leg.points, &(distance(&1, {4528.8, -693.6, -1529.9}) < 2.0))
      assert distance(finish(plan), {4421.5, -807.5, -1514.5}) < 1.0
    end

    test "each leaves its own clouds, with its own spell" do
      for {mission, cast} <- @missions do
        plan = plan(mission)
        assert plan.creature_id == cast.traveler, "#{mission}"

        casts = Enum.uniq_by(plan.clouds, &{&1.creature_id, &1.spell_id})
        assert [{cast.cloud, cast.spell}] == Enum.map(casts, &{&1.creature_id, &1.spell_id})
      end
    end
  end

  describe "a run" do
    for mission <- [1678, 2269, 2315] do
      test "#{mission}: from Start to the reward", %{id: id, zone: zone} do
        mission = unquote(mission)
        plan = plan(mission)
        %{traveler: traveler, cloud: cloud, spell: spell} = @missions[mission]
        assert units(zone, traveler) == [], "nobody has pressed Start"

        guid = run(zone, id, plan)
        assert [%{spawn_def: %{only_for: ^guid}}] = units(zone, traveler)
        assert xp(zone, guid) == 0

        for cloud <- Enum.take(plan.clouds, max(plan.needed, 1)),
            do: touch(zone, guid, plan, cloud)

        assert has?(zone, guid, spell)
        assert units(zone, cloud) == []
        refute done?(id, mission)

        Instance.player_moved(zone, guid, finish(plan), nil)
        timer(zone, {:arrived, guid, 1})
        assert eventually(fn -> done?(id, mission) end, 3_000)
        assert eventually(fn -> xp(zone, guid) > 0 end, 3_000)
        assert units(zone, traveler) == [], "the traveler of the run is gone with it"
        assert script_errors(zone) == []
      end

      test "#{mission}: farther behind than it allows, failed", %{id: id, zone: zone} do
        mission = unquote(mission)
        plan = plan(mission)
        guid = run(zone, id, plan)

        Instance.player_moved(zone, guid, away(plan.start, plan.threshold - 1.0), nil)
        timer(zone, :look)
        assert Map.has_key?(script_state(zone, "PathTracking").runs, guid)

        # Above the start: the height counts too.
        {x, y, z} = plan.start
        Instance.player_moved(zone, guid, {x, y + plan.threshold + 1.0, z}, nil)
        timer(zone, :look)
        assert power_map(await_packet(@failed)) == plan.power_map_id
        assert eventually(fn -> units(zone, plan.creature_id) == [] end, 2_000)
        refute done?(id, mission)
      end
    end

    test "1678 is done without a cloud", %{id: id, zone: zone} do
      plan = plan(1678)
      guid = run(zone, id, plan)
      Instance.player_moved(zone, guid, finish(plan), nil)
      timer(zone, {:arrived, guid, 1})
      assert eventually(fn -> done?(id, 1678) end, 3_000)
      refute_received {:sent, @advanced, _, _}
    end

    for {mission, clouds} <- [{2269, 8}, {2315, 11}] do
      test "#{mission} with #{clouds} clouds: not done, a new Start works", %{id: id, zone: zone} do
        mission = unquote(mission)
        plan = plan(mission)
        guid = run(zone, id, plan)
        for cloud <- Enum.take(plan.clouds, unquote(clouds)), do: touch(zone, guid, plan, cloud)

        Instance.player_moved(zone, guid, finish(plan), nil)
        timer(zone, {:arrived, guid, 1})
        assert power_map(await_packet(@waiting)) == plan.power_map_id
        timer(zone, :look)
        refute done?(id, mission)

        timer(zone, {:over, guid, 1})
        assert power_map(await_packet(@failed)) == plan.power_map_id
        refute done?(id, mission)
        assert eventually(fn -> units(zone, plan.creature_id) == [] end, 2_000)

        Instance.player_moved(zone, guid, plan.place, nil)
        timer(zone, :look)
        assert power_map(await_packet(@entered)) == plan.power_map_id
        Instance.path_mission(zone, guid, {:start_tracking, plan.power_map_id})
        assert power_map(await_packet(@started, 5_000)) == plan.power_map_id
        assert [_] = units(zone, plan.creature_id)

        # The clouds of the first run do not count in the second.
        assert script_state(zone, "PathTracking").runs[guid].count == 0
      end
    end

    test "the traveler goes with a player who leaves the zone", %{id: id, zone: zone} do
      plan = plan(2315)
      guid = run(zone, id, plan)
      assert [_] = units(zone, plan.creature_id)
      Instance.leave(zone, guid)
      assert eventually(fn -> units(zone, plan.creature_id) == [] end, 2_000)
    end
  end

  describe "the units at the start and the end" do
    for mission <- [2269, 2315] do
      test "#{mission}: one at the start until the run, one at the end once it is done", %{
        id: id,
        zone: zone
      } do
        mission = unquote(mission)
        plan = plan(mission)
        {at_start, at_end} = @standing[mission]
        assert [first] = near(zone, at_start, plan.place)
        assert [last] = near(zone, at_end, finish(plan))
        seen = fn guid -> {seen?(zone, guid, first), seen?(zone, guid, last)} end

        other = join(zone, id + 1, plan.place, @soldier)
        assert seen.(other) == {false, false}, "not for another path"
        Instance.leave(zone, other)

        guid = join(zone, id, plan.place)
        await_packet(@entered, 5_000)
        assert seen.(guid) == {true, false}

        Instance.path_mission(zone, guid, {:start_tracking, plan.power_map_id})
        await_packet(@started, 5_000)
        hold_look(zone)
        assert eventually(fn -> seen.(guid) == {false, false} end, 2_000)

        # Who comes to the place while the first one runs.
        second = join(zone, id + 1, plan.place)
        assert seen.(second) == {true, false}, "the run of one is not the run of the other"

        timer(zone, {:over, guid, 1})
        assert eventually(fn -> seen.(guid) == {true, false} end, 2_000)

        Instance.path_mission(zone, guid, {:start_tracking, plan.power_map_id})
        await_packet(@started, 5_000)
        for cloud <- Enum.take(plan.clouds, plan.needed), do: touch(zone, guid, plan, cloud, 2)
        Instance.player_moved(zone, guid, finish(plan), nil)
        timer(zone, {:arrived, guid, 2})
        assert eventually(fn -> seen.(guid) == {false, true} end, 3_000)
        assert seen.(second) == {true, false}
      end
    end
  end

  # -- helpers ------------------------------------------------------------------------------------

  defp plan(mission) do
    case Tracking.plan(mission) do
      {:ok, plan} -> plan
      :error -> flunk("#{mission} has no plan: it offers no Start")
    end
  end

  defp join(zone, id, position, path \\ @explorer) do
    enter(zone, connection(),
      id: id,
      position: position,
      character: [level: 30, faction_id: 167, active_path: path, world_zone_id: @episode_zone],
      health: 100_000
    )
  end

  # The mission's Start pressed at its place. From then on the looks at the run are fired by hand.
  defp run(zone, id, plan) do
    guid = join(zone, id, plan.place)
    assert power_map(await_packet(@entered, 5_000)) == plan.power_map_id
    Instance.path_mission(zone, guid, {:start_tracking, plan.power_map_id})
    assert power_map(await_packet(@started, 5_000)) == plan.power_map_id
    hold_look(zone)
    guid
  end

  # (Timers under a second still run.)
  defp hold_look(zone) do
    id = script(zone, "PathTracking").id
    hold_timers(zone, id, 0)
    hold_timers(zone, id, 1_000)
  end

  defp touch(zone, guid, plan, cloud, n \\ 1) do
    Instance.player_moved(zone, guid, cloud.at, nil)
    timer(zone, {:cloud, guid, n, cloud.node})
    trigger(zone, "PathTracking", :on_timer, [:tick, nil])
    assert power_map(await_packet(@advanced)) == plan.power_map_id
  end

  defp timer(zone, name), do: trigger(zone, "PathTracking", :on_timer, [name, nil])

  defp power_map(payload),
    do: payload |> PacketReader.new() |> PacketReader.read_bits(14) |> elem(1)

  defp finish(plan), do: List.last(List.last(plan.legs).points)

  defp done?(id, mission),
    do: match?(%{completed: true}, Map.get(MemoryStore.dump(id).missions, mission))

  defp units(zone, creature_id), do: creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 20_000.0)
  defp near(zone, creature_id, position), do: creatures_of(zone, creature_id, position, 1.0)

  defp info({world, instance}, guid),
    do: :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid]

  defp xp(zone, guid), do: info(zone, guid).path.entries[@explorer].total_xp
  defp seen?(zone, guid, unit), do: unit.entity.guid not in (info(zone, guid)[:gated_units] || [])

  defp has?(zone, guid, spell),
    do: Enum.any?(Instance.spell_state(zone, guid)[:auras] || [], &(&1.spell4_id == spell))

  defp away({x, y, z}, metres), do: {x + metres, y, z}
  defp distance(a, b), do: BezgelorWorld.Script.Context.distance(a, b)
end
