defmodule BezgelorWorld.Scripts.LandingSiteDropPodsTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {id, at}, _ctx), do: [{:spawn, id, at, %{}}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.LandingSiteDropPodsTest do
  @moduledoc """
  The Granok mercenaries' drop pods at the Landing Site (`BezgelorWorld.Scripts.LandingSiteDropPods`):
  a landing's steps, the mercenary's run, the sweep of the world's fixed copies and the
  `stand_state` script action. The sweep runs once, at load, and only within
  `landing_site_radius/0` of the camp: the capture's copies are static spawns that load once and
  never come back once removed, and nothing of these creatures elsewhere is touched.
  """
  use BezgelorWorld.ScriptCase, async: false
  import Bitwise
  @moduletag :no_client_data

  alias BezgelorWorld.Scripts.LandingSiteDropPods
  alias BezgelorWorld.Scripts.LandingSiteDropPodsTest.Spawner

  @pod 13_747
  @decal 14_126
  @mercenary 11_467
  @door 13_867
  @camp_pod_at {4125.5, -687.1, -5246.3}
  # The captured mercenary on the camp's spline 2818 (spawn 100).
  @merc_on_camp_spline {4112.27, -688.93, -5264.23}
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  setup do
    zone =
      start_zone(scripts: [{:map, :all, LandingSiteDropPods, nil}, {:map, :all, Spawner, nil}])

    # The test fires the timers itself.
    %{id: id} = script(zone, "LandingSiteDropPods")
    hold_timers(zone, id, 0)
    spot = hd(LandingSiteDropPods.spots())
    {pod_at, _yaw} = spot.pod
    {:ok, zone: zone, spot: spot, pod_at: pod_at}
  end

  defp one(zone, creature_id, at, range \\ 0.5) do
    case creatures_of(zone, creature_id, at, range) do
      [%{entity: %{guid: guid}}] -> guid
      other -> flunk("expected one #{creature_id} at #{inspect(at)}, got #{length(other)}")
    end
  end

  # ServerEntityStandState: unit 32 bits, then the state in 4 bits.
  defp stand_state_sent?(guid, value) do
    eventually(
      fn ->
        receive do
          {:sent, :server_entity_stand_state, <<^guid::little-32, b, _::binary>>, _} ->
            (b &&& 0xF) == value
        after
          0 -> false
        end
      end,
      2_000
    )
  end

  @tag skip: @needs_client_data
  test "a landing: pod and decal, the pod opens, the mercenary climbs out and runs, all go", %{
    zone: zone,
    spot: spot,
    pod_at: pod_at
  } do
    enter(zone, connection(), position: pod_at, health: 10_000)
    collect_packets(200)

    trigger(zone, "LandingSiteDropPods", :on_timer, [{:land, 0}, nil])
    pod = one(zone, @pod, pod_at)
    _decal = one(zone, @decal, spot.decal)
    assert stand_state_sent?(pod, 3)

    trigger(zone, "LandingSiteDropPods", :on_timer, [{:open, 0}, nil])
    assert stand_state_sent?(pod, 0)

    trigger(zone, "LandingSiteDropPods", :on_timer, [{:out, 0}, nil])
    _mercenary = one(zone, @mercenary, spot.mercenary)
    # Their Creature2 factions, as the captured copies: the mercenary 171, the decal 219.
    assert [%{entity: %{faction: 171}}] = creatures_of(zone, @mercenary, spot.mercenary, 0.5)
    assert [%{entity: %{faction: 219}}] = creatures_of(zone, @decal, spot.decal, 0.5)

    trigger(zone, "LandingSiteDropPods", :on_timer, [{:run, 0}, nil])
    first_step = hd(spot.step)

    assert_action(
      zone,
      {:patrol, {:spawned, :landing_mercenary_0}, [^first_step | _],
       %{speed: 10.0, mode: :one_shot}}
    )

    for step <- [:pod_gone, :mercenary_gone, :decal_gone],
        do: trigger(zone, "LandingSiteDropPods", :on_timer, [{step, 0}, nil])

    assert eventually(fn -> creatures_of(zone, @pod, pod_at, 0.5) == [] end, 2_000)
    assert eventually(fn -> creatures_of(zone, @mercenary, spot.mercenary, 50.0) == [] end, 2_000)
    assert eventually(fn -> creatures_of(zone, @decal, spot.decal, 0.5) == [] end, 2_000)
  end

  @tag skip: @needs_client_data
  test "the cycle lands the four spots at their offsets and comes back every 68.3 s", %{
    zone: zone
  } do
    trigger(zone, "LandingSiteDropPods", :on_timer, [:cycle, nil])
    assert_action(zone, {:timer, :cycle, 68_300})

    for {spot, i} <- Enum.with_index(LandingSiteDropPods.spots()) do
      ms = max(spot.offset_ms, 1)
      assert_action(zone, {:timer, {:land, ^i}, ^ms})
    end
  end

  @tag skip: @needs_client_data
  test "the sweep removes the world's copies at the Landing Site, not the landing's units, the camp's pod or anything elsewhere",
       %{zone: zone, spot: spot, pod_at: pod_at} do
    # The landing's own pod.
    trigger(zone, "LandingSiteDropPods", :on_timer, [{:land, 0}, nil])
    landing_pod = one(zone, @pod, pod_at)

    # Not the landing's: a mercenary on the camp's spline, a decal and a pod on another spot,
    # the camp's pod, and a mercenary and a decal far from the Landing Site.
    other = Enum.at(LandingSiteDropPods.spots(), 1)
    {other_pod_at, _} = other.pod
    {x, y, z} = @camp_pod_at
    far = {x + 400.0, y, z}

    for {id, at} <- [
          {@mercenary, @merc_on_camp_spline},
          {@decal, other.decal},
          {@pod, other_pod_at},
          {@pod, @camp_pod_at},
          {@mercenary, far},
          {@decal, far}
        ],
        do: trigger(zone, "Spawner", :on_signal, [:spawn, {id, at}])

    camp_pod = one(zone, @pod, @camp_pod_at)
    far_mercenary = one(zone, @mercenary, far)

    trigger(zone, "LandingSiteDropPods", :on_timer, [:clear, nil])

    assert eventually(
             fn -> creatures_of(zone, @mercenary, @merc_on_camp_spline, 1.0) == [] end,
             2_000
           )

    assert eventually(fn -> creatures_of(zone, @pod, other_pod_at, 0.5) == [] end, 2_000)
    assert eventually(fn -> creatures_of(zone, @decal, other.decal, 0.5) == [] end, 2_000)
    assert one(zone, @pod, pod_at) == landing_pod
    assert one(zone, @pod, @camp_pod_at) == camp_pod
    assert [_] = creatures_of(zone, @decal, spot.decal, 0.5)
    assert one(zone, @mercenary, far) == far_mercenary
    assert [_] = creatures_of(zone, @decal, far, 0.5)
  end

  @tag skip: @needs_client_data
  test "in Northern Wilds the capture's copies go at load and the camp's pod stays" do
    zone =
      start_zone(
        world_id: 426,
        instance_id: 802_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, LandingSiteDropPods, nil}]
      )

    captured = fn ->
      zone
      |> Instance.creatures_in_range(@camp_pod_at, 150.0, false)
      |> Enum.filter(
        &(&1.entity.creature_id in [@pod, @decal, @mercenary] and
            (&1.spawn_def[:respawn_time_ms] || 0) > 0)
      )
    end

    assert eventually(fn -> Enum.map(captured.(), & &1.entity.creature_id) == [@pod] end, 3_000)
    assert [%{entity: %{position: {_, _, _} = at}}] = captured.()
    assert dist(at, @camp_pod_at) < 0.5
  end

  # Issue 1301: players stood in mid-air where a pod had been. The pod doors' map props are solid for the client
  # unless a door unit bound to them stands open.
  @tag skip: @needs_client_data
  test "the four pod doors stand open, and a spot's door is shut only while its pod is there" do
    zone =
      start_zone(
        world_id: 426,
        instance_id: 802_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, LandingSiteDropPods, nil}]
      )

    %{id: id} = script(zone, "LandingSiteDropPods")
    hold_timers(zone, id, 0)

    doors = fn ->
      for c <- creatures_of(zone, @door, @camp_pod_at, 100.0),
          into: %{},
          do: {c.spawn_def.active_prop_id, c[:door_open] == true}
    end

    all_open = %{489_584 => true, 489_585 => true, 489_586 => true, 489_587 => true}
    assert eventually(fn -> doors.() == all_open end, 3_000), inspect(doors.())

    # Spot 2 is where the reports stood; its door is bound to prop 489585.
    trigger(zone, "LandingSiteDropPods", :on_timer, [{:land, 2}, nil])

    assert eventually(fn -> doors.() == %{all_open | 489_585 => false} end, 2_000),
           inspect(doors.())

    trigger(zone, "LandingSiteDropPods", :on_timer, [{:pod_gone, 2}, nil])
    assert eventually(fn -> doors.() == all_open end, 2_000), inspect(doors.())

    # A pod does not close over a player who stands where it lands (report 2064's place); spot 3 is 22 m away.
    enter(zone, connection(), position: {4115.2, -680.2, -5215.5})
    trigger(zone, "LandingSiteDropPods", :on_timer, [{:land, 2}, nil])
    trigger(zone, "LandingSiteDropPods", :on_timer, [{:land, 3}, nil])

    assert eventually(fn -> doors.()[489_584] == false end, 2_000), inspect(doors.())
    assert doors.() == %{all_open | 489_584 => false}
  end

  @tag skip: @needs_client_data
  test "every landing spot has one pod door, on a map prop of its own" do
    {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(426)
    doors = Enum.filter(defs, &(&1.creature_id == @door))
    assert length(doors) == 4

    for %{pod: {at, _yaw}} <- LandingSiteDropPods.spots() do
      assert [%{door_open: true, active_prop_id: prop}] =
               Enum.filter(doors, fn %{position: [x, y, z]} -> dist({x, y, z}, at) < 6.0 end)

      assert prop > 0
    end
  end

  # The same unseen prop stands on Crimson Isle, 33 m from the beacon of the holdout "Battlebot Brawl".
  @tag skip: @needs_client_data
  test "the pod door of Crimson Isle stands open on its map prop" do
    {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(870)

    assert [%{door_open: true, active_prop_id: 1_118_721}] =
             Enum.filter(defs, &(&1.creature_id == 25_768))
  end

  @tag skip: @needs_client_data
  test "the capture's copies of these units are all at the Landing Site" do
    {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(426)
    ours = Enum.filter(defs, &(&1.creature_id in [@pod, @decal, @mercenary]))

    # Four mercenaries, three pods (one the camp's), two decals.
    assert length(ours) == 9

    for %{position: [x, y, z]} <- ours,
        do: assert(dist({x, y, z}, @camp_pod_at) < LandingSiteDropPods.landing_site_radius())
  end

  test "each spot's landing is over before the next cycle" do
    for %{offset_ms: offset} <- LandingSiteDropPods.spots(),
        do: assert(offset + 30_000 < LandingSiteDropPods.cycle_ms())
  end

  test "the script is bound to Northern Wilds" do
    assert {LandingSiteDropPods, nil} in BezgelorWorld.Script.Registry.lookup(:map, 426)
  end

  @tag skip: @needs_client_data
  test "the mercenary's run: the step down, its spot's spline, then the camp's (2818)" do
    for spot <- LandingSiteDropPods.spots() do
      run = LandingSiteDropPods.run(spot)

      spline =
        for n <- BezgelorData.Store.get_spline_nodes(spot.spline),
            do: {n.position0 / 1, n.position1 / 1, n.position2 / 1}

      camp =
        for n <- BezgelorData.Store.get_spline_nodes(2818),
            do: {n.position0 / 1, n.position1 / 1, n.position2 / 1}

      assert spline != [] and camp != []
      assert run == spot.step ++ spline ++ camp
      # The spline starts where the step down out of the pod ends.
      from = List.last(spot.step) || spot.mercenary
      assert dist(from, hd(spline)) < 3.0

      # The one-shot run is longer than the mercenary runs before it goes: it never stands at the end.
      length =
        run
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.map(fn [a, b] -> dist(a, b) end)
        |> Enum.sum()

      assert length > LandingSiteDropPods.run_ms() / 1000 * LandingSiteDropPods.run_speed() + 50.0
    end
  end

  defp dist({a, b, c}, {x, y, z}), do: :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2)
end
