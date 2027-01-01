defmodule BezgelorWorld.Zone.WalkInFormationTest do
  @moduledoc """
  Two units captured at one point of one route, one of them beside it: the Red Ember Bomber of Clugg's Farm and his
  Nipper (GitHub #4258), the Houndmaster of Crimson Isle and his hound (#2541). They walked inside each other.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Spline}
  alias BezgelorData.Store
  alias BezgelorProtocol.CreatureMovement
  alias BezgelorWorld.Zone.Creatures

  # {world, leader, the one beside it, how many pairs, what the capture says of its place}
  @pairs [
    {22, 27_421, 27_414, 4, {-2.0, 0.0, -2.0}},
    {870, 25_677, 25_676, 4, {2.0, 0.0, 4.0}}
  ]

  # The captured spawns as the data load gives them to a zone.
  defp units(world, ids) do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world)

    {_count, cs} =
      Creatures.load_spawns(Creatures.new(world),
        spawns: Enum.filter(spawns, &(&1.creature_id in ids))
      )

    Creatures.list(cs)
  end

  defp pairs(world, leader, beside) do
    units = units(world, [leader, beside])

    leaders =
      for %{entity: %{creature_id: ^leader}, ai: %{patrol_enabled: true}} = unit <- units,
          do: unit

    for one <- leaders,
        two <- units,
        two.entity.creature_id == beside,
        AI.distance(one.ai.spawn_position, two.ai.spawn_position) < 0.1,
        do: {one, two}
  end

  # The unit `ms` after it has set out, as the zone's tick sets it out.
  defp place_after(%{ai: ai, entity: entity}, ms) do
    assert {:start_spline_patrol, under_way, _position} =
             AI.tick(ai, %{position: entity.position, attack_speed: 2000})

    AI.spline_position(
      under_way,
      under_way.movement_start_time + trunc(ai.patrol_spline_elapsed) + ms
    )
  end

  for {world, leader, beside, count, {right, _up, behind} = formation} <- @pairs do
    test "#{beside} goes beside #{leader} in world #{world}, as captured, and never inside it" do
      pairs = pairs(unquote(world), unquote(leader), unquote(beside))
      assert length(pairs) == unquote(count)
      apart = :math.sqrt(unquote(right) ** 2 + unquote(behind) ** 2)

      for {one, two} <- pairs, ms <- [0, 1_000, 7_500, 30_000, 61_000] do
        {x1, _, z1} = place_after(one, ms)
        {x2, _, z2} = place_after(two, ms)
        assert_in_delta :math.sqrt((x2 - x1) ** 2 + (z2 - z1) ** 2), apart, 0.05
      end
    end

    test "the client is told the place of #{beside} beside the route, and none for #{leader}" do
      [{one, two} | _] = pairs(unquote(world), unquote(leader), unquote(beside))
      assert %Spline{spline_id: id, mode: mode} = one.ai.patrol_spline
      assert %Spline{spline_id: ^id, mode: ^mode} = two.ai.patrol_spline

      assert %{spline_id: ^id, formation: formation} = follow_command(two)
      assert formation == unquote(Macro.escape(formation))
      refute Map.has_key?(follow_command(one), :formation)
    end
  end

  defp follow_command(unit),
    do:
      Enum.find(
        CreatureMovement.spline_commands(unit.ai.patrol_spline, 0.0),
        &(&1.type == :set_position_spline)
      )

  test "a route is one of these only when a unit was captured beside it" do
    assert Store.walked_in_formation?(22, 7759)
    # (the Highland Hunter of Larallen Highlands' lake is alone on his)
    refute Store.walked_in_formation?(22, 13_812)
    refute Store.walked_in_formation?(990_000, 7759)
  end
end
