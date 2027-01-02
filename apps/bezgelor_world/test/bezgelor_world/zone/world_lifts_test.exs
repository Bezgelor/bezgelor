defmodule BezgelorWorld.Zone.WorldLiftsTest do
  @moduledoc """
  GitHub #932 (reports 1000, 1015, 1288, 1290, 1418, 1454, 1571, 1574, 1621, 1659): the elevators of Exo-Site N22
  (Celestion) and of the cliff at Algoroc's Eldan Excavation Site were missing. Each is a Platform unit on one of the
  client's own splines (`designed_lifts.json`, `Zone.Lifts`): the Algoroc cars and the N22 lift up towards the silo
  were captured at their spline's end; the N22 approach elevator is our reading of its Creature2 name.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{Entity, Spline}
  alias BezgelorData.Store
  alias BezgelorWorld.Zone.{Creatures, Lifts}

  @world 51

  # {creature, spline, the capture's parked place or nil}
  @lifts [
    {18_340, 4641, {4420.89, -1106.93, -3966.96}},
    {18_340, 4642, {4398.93, -1060.17, -3987.43}},
    {53_664, 17_245, {2939.4, -890.6, -1914.38}},
    {33_523, 9889, nil}
  ]

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp vec([x, y, z]), do: {x / 1, y / 1, z / 1}

  defp record(spline), do: Enum.find(Lifts.for_world(@world), &(&1["spline"] == spline))

  test "each lift is a Platform unit on its world's spline, placed at the spline's start" do
    for {creature, spline_id, _} <- @lifts do
      r = record(spline_id)
      assert r["creature_id"] == creature
      assert {:ok, row} = BezgelorData.get_creature(creature)
      assert Map.get(row, :creation_type) == 11

      assert {:ok, spline} = Store.get_spline(spline_id)
      assert spline.world_id == @world
      first = spline.nodes |> tl() |> hd()
      assert dist(vec(r["position"]), {first.position0, first.position1, first.position2}) < 0.01

      yaw = 2 * :math.atan2(first.facing1, first.facing3)
      yaw = if yaw > :math.pi(), do: yaw - 2 * :math.pi(), else: yaw
      assert abs(yaw - hd(r["rotation"])) < 0.001
    end
  end

  test "the captured units stand on their spline's path, at one end" do
    for {_, spline_id, {_, _, _} = captured} <- @lifts do
      {:ok, lift} = Lifts.build(0x4000_0001, record(spline_id))
      assert min(dist(lift.bottom, captured), dist(lift.top, captured)) < 3.0
    end
  end

  test "the lifts climb the cliff and the silo: the ends are tens of metres apart in height" do
    for {_, spline_id, _} <- @lifts do
      {:ok, lift} = Lifts.build(0x4000_0001, record(spline_id))
      {_, y0, _} = lift.bottom
      {_, y1, _} = lift.top
      assert abs(y1 - y0) > 30.0
    end
  end

  test "the zone spawns all four as plain Platform units" do
    {:ok, defs, designed} = Creatures.world_spawn_defs(@world)
    lifts = for d <- defs, d[:lift], do: d
    assert length(lifts) == 4

    for d <- lifts do
      assert d in designed
      assert d.entity_type == 11
      assert d.keep_height
      assert d.plain
    end
  end

  # The captured cars of 18340, 53664 and 33523 are Platform units with a captured spline
  # (`Zone.Platforms`) and so is each designed lift above: one car on one spline is one unit. The
  # overlap check does not see it (the lift rests at its spline's start, 2 to 80 m from where the
  # capture parked its car), so two cars stood at each end of the Algoroc cliff, one called by a
  # player and one running its spline on its own.
  describe "one unit per lift" do
    defp units_on_spline(defs, creature, spline) do
      Enum.filter(defs, fn d ->
        d.creature_id == creature and
          (get_in(d, [:lift, "spline"]) == spline or
             get_in(d, [:platform_spline, :spline_id]) == spline)
      end)
    end

    test "every lift is the only unit of its creature on its spline, in every world" do
      for {world, records} <- Lifts.all(), r <- records do
        {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
        units = units_on_spline(defs, r["creature_id"], r["spline"])

        assert [%{lift: ^r}] = units,
               "world #{world}, creature #{r["creature_id"]}, spline #{r["spline"]}: " <>
                 inspect(Enum.map(units, &{Map.has_key?(&1, :lift), &1.position}))
      end
    end

    test "Algoroc's cliff has two cars of 18340, one at each end, and both are lifts" do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(@world)
      cars = Enum.filter(defs, &(&1.creature_id == 18_340))

      assert length(cars) == 2
      assert Enum.all?(cars, & &1[:lift])
      refute Enum.any?(cars, & &1[:platform_spline])
    end

    test "the captured platforms that are not lifts stay" do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(@world)
      lifts = for r <- Lifts.for_world(@world), do: {r["creature_id"], r["spline"]}

      assert Enum.any?(defs, &(&1.creature_id == 53_664 and &1[:platform_spline]))
      assert Enum.any?(defs, &(&1.creature_id == 33_523 and &1[:platform_spline]))

      kept = for d <- defs, d[:platform_spline], do: {d.creature_id, d.platform_spline.spline_id}
      assert kept != []
      assert Enum.all?(kept, &(&1 not in lifts))
    end
  end

  # GitHub #2600: Cutting the Power (7898 Dominion, 8042 Exile) asks for 8 of the 16 Corrupted Generators (38488) on
  # the ledges of the two Corrupted Installations, about 52 m above the floor a player can walk to.
  describe "the platforms of the Corrupted Installations (Southern Grimvault, 1061)" do
    @grimvault 1061
    @generator 38_488

    defp tower_lifts do
      for %{"area_id" => 2127} = r <- Lifts.for_world(@grimvault) do
        {:ok, lift} = Lifts.build(0x4000_0001, r)
        {r, lift}
      end
    end

    test "each of the 16 generators has one platform up to its ledge" do
      {:ok, zone} = Store.get_creature_spawns(@grimvault)

      generators =
        for %{creature_id: @generator, position: p} <- zone.creature_spawns ++ zone.object_spawns, do: vec(p)

      assert length(generators) == 16
      lifts = tower_lifts()
      assert length(lifts) == 16

      served =
        for {_, lift} <- lifts do
          near = Enum.min_by(generators, &dist(&1, lift.top))
          assert dist(near, lift.top) < 35.0
          assert_in_delta elem(near, 1), elem(lift.top, 1), 1.0
          near
        end

      assert Enum.uniq(served) == served
    end

    test "each is a Platform unit at its spline's start and faces as the spline does" do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(@grimvault)

      for {r, lift} <- tower_lifts() do
        assert [%{entity_type: 11, keep_height: true}] = Enum.filter(defs, &(&1[:lift] == r))
        {:ok, %{world_id: @grimvault} = spline} = Store.get_spline(r["spline"])
        first = spline.nodes |> tl() |> hd()
        assert dist(vec(r["position"]), {first.position0, first.position1, first.position2}) < 0.01
        assert dist(vec(r["position"]), lift.bottom) < 0.01

        turn = 2 * :math.atan2(first.facing1, first.facing3) - hd(r["rotation"])
        assert_in_delta :math.cos(turn), 1.0, 0.0001
      end
    end

    test "a player who stands on one is carried up 52 m" do
      for {_, lift} <- tower_lifts() do
        assert_in_delta elem(lift.top, 1) - elem(lift.bottom, 1), 52.3, 0.2
        on_it = %{1 => lift.bottom}
        {lift, nil} = Lifts.step(lift, 0, on_it)
        assert {_lift, {:go, :top}} = Lifts.step(lift, lift.board_ms, on_it)
      end
    end
  end

  test "a player at the foot of the Algoroc cliff calls the car resting at the top, which comes down" do
    {:ok, lift} = Lifts.build(0x4000_0001, record(4642))
    {_, rest_y, _} = lift.bottom
    {_, foot_y, _} = lift.top
    assert rest_y > foot_y + 40

    at_foot = %{1 => lift.top}
    {lift, nil} = Lifts.step(lift, 0, at_foot)
    assert {_lift, {:go, :top}} = Lifts.step(lift, lift.board_ms, at_foot)
  end

  # Issue 3529: the cars spun round as they arrived and stood with the railing towards the ramp.
  describe "the facing of the Algoroc cars (18340)" do
    # The facing of each car at the foot and at the top of the cliff, the facings of its spline's nodes there.
    @at_foot 3.068
    @at_top -0.096

    defp same_way(a, b), do: assert_in_delta(:math.cos(a - b), 1.0, 0.0001)

    defp turn_keys(commands),
      do: Enum.find_value(commands, &(&1.type == :set_rotation_keys && &1.keys))

    test "each turns half round in the shaft, up and down alike, and comes to an end facing its landing" do
      for {spline, start, far} <- [{4641, @at_foot, @at_top}, {4642, @at_top, @at_foot}] do
        {:ok, lift} = Lifts.build(0x4000_0001, record(spline))

        for {to, from_yaw, to_yaw} <- [{:top, start, far}, {:bottom, far, start}] do
          commands = Lifts.trip_commands(lift, to, 1_000)

          # Not Move, and no move vector: with them the client turns the unit to where its path goes.
          assert [%{type: :set_state, state: 0}, %{type: :set_move, move: {+0.0, +0.0, +0.0}} | _] =
                   commands

          keys = turn_keys(commands)

          assert {1_000, {first, _, _}} = hd(keys)
          same_way(first, from_yaw)
          assert {last_at, {last, _, _}} = List.last(keys)
          assert last_at == 1_000 + round(lift.up.cycle_ms)
          same_way(last, to_yaw)

          # It faces its landing before it is there, and never jumps.
          trip = if to == :top, do: lift.up, else: lift.down
          stands = if to == :top, do: lift.top, else: lift.bottom

          for {at, {yaw, _, _}} <- keys,
              dist(Spline.position_at(trip, at - 1_000), stands) < 1.5,
              do: same_way(yaw, to_yaw)

          yaws = for {_, {yaw, _, _}} <- keys, do: yaw

          steps =
            yaws |> Enum.chunk_every(2, 1, :discard) |> Enum.map(fn [a, b] -> abs(b - a) end)

          assert Enum.max(steps) < 0.15
          assert_in_delta Enum.sum(steps), :math.pi(), 0.05
        end
      end
    end

    test "a rider turns with the car, and who comes by later sees it as it stands" do
      {:ok, lift} = Lifts.build(0x4000_0001, record(4641))
      same_way(Lifts.heading(lift, 0), @at_foot)
      same_way(Lifts.heading(%{lift | at: :top}, 0), @at_top)

      up = %{lift | moving: %{to: :top, started: 0, duration_ms: lift.up.cycle_ms}}
      same_way(Lifts.heading(up, 10_596), (@at_foot + @at_top + 2 * :math.pi()) / 2)

      [spawn_def] = Enum.filter(Lifts.spawn_defs(@world), &(&1.lift["spline"] == 4641))
      {1, creatures} = Creatures.load_spawns(Creatures.new(@world), spawns: [spawn_def])
      [{guid, lift}] = Map.to_list(Lifts.index(creatures))

      state = %{
        zone_creatures: creatures,
        lifts: %{guid => lift},
        players: MapSet.new([1]),
        entities: %{1 => %Entity{guid: 1, type: :player, position: lift.bottom}}
      }

      state = Enum.reduce([0, 1_500], state, &Lifts.tick(&2, &1, fn _, _ -> :ok end))

      %{entity: %{rotation: {yaw, _, _}, position: position}} =
        state.zone_creatures.creatures[guid]

      assert position == lift.top
      same_way(yaw, @at_top)
    end

    test "every other lift faces one way all along" do
      for {_world, records} <- Lifts.all(),
          r <- records,
          r["creature_id"] != 18_340,
          to <- [:top, :bottom] do
        {:ok, lift} = Lifts.build(0x4000_0001, r)
        assert turn_keys(Lifts.trip_commands(lift, to, 0)) == nil
        same_way(Lifts.heading(%{lift | at: to}, 0), hd(r["rotation"]))
      end
    end
  end

  test "a player on the N22 lift at the bottom is carried up 79 m in 20 s" do
    {:ok, lift} = Lifts.build(0x4000_0001, record(17_245))
    assert_in_delta lift.up.cycle_ms, 20_000.0, 50.0
    on_it = %{1 => lift.bottom}
    {lift, nil} = Lifts.step(lift, 0, on_it)
    assert {_lift, {:go, :top}} = Lifts.step(lift, lift.board_ms, on_it)
  end
end
