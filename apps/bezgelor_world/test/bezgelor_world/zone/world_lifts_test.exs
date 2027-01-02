defmodule BezgelorWorld.Zone.WorldLiftsTest do
  @moduledoc """
  GitHub #932 (reports 1000, 1015, 1288, 1290, 1418, 1454, 1571, 1574, 1621, 1659): the elevators of Exo-Site N22
  (Celestion) and of the cliff at Algoroc's Eldan Excavation Site were missing. Each is a Platform unit on one of the
  client's own splines (`designed_lifts.json`, `Zone.Lifts`): the Algoroc cars and the N22 lift up towards the silo
  were captured at their spline's end; the N22 approach elevator is our reading of its Creature2 name.
  """
  use ExUnit.Case, async: true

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

  # GitHub #3894: a player in the pit of Spineridge Nest had no way out. The capture has the Return Platform (49754) on the
  # pit's floor, 33 m under the walkway round it.
  describe "the Return Platform of Spineridge Nest (Southern Grimvault, 1061)" do
    @return_platform 49_754
    @walkway_y -898.0

    defp return_platform do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(1061)
      for d <- defs, d.creature_id == @return_platform, do: d
    end

    test "it stands where the capture has it, once, as a lift" do
      assert [%{entity_type: 11, keep_height: true, lift: record, position: position}] = return_platform()
      assert dist(vec(position), {1884.821, -931.57, -2113.645}) < 0.2
      {:ok, lift} = Lifts.build(0x4000_0001, record)
      assert dist(lift.bottom, vec(position)) < 0.01
    end

    test "a player who stands on it is carried up past the walkway" do
      assert [%{lift: record}] = return_platform()
      {:ok, lift} = Lifts.build(0x4000_0001, record)
      assert elem(lift.top, 1) > @walkway_y

      on_it = %{1 => lift.bottom}
      {lift, nil} = Lifts.step(lift, 0, on_it)
      assert {_lift, {:go, :top}} = Lifts.step(lift, lift.board_ms, on_it)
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

  test "a player on the N22 lift at the bottom is carried up 79 m in 20 s" do
    {:ok, lift} = Lifts.build(0x4000_0001, record(17_245))
    assert_in_delta lift.up.cycle_ms, 20_000.0, 50.0
    on_it = %{1 => lift.bottom}
    {lift, nil} = Lifts.step(lift, 0, on_it)
    assert {_lift, {:go, :top}} = Lifts.step(lift, lift.board_ms, on_it)
  end
end
