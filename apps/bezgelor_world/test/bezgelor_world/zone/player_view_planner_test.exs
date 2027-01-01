defmodule BezgelorWorld.Zone.PlayerViewPlannerTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.Zone.PlayerViews

  test "a corner includes both signs and both diagonals, with exact height and distance checks" do
    positions = %{
      1 => {-0.1, 0, -0.1},
      2 => {0, 0, 0},
      3 => {-200, 0, 0},
      4 => {0, -200, 0},
      5 => {0, 200.01, 0},
      6 => {0, 0, 200},
      7 => {0, 0, -200.01},
      8 => {150, 0, 150},
      9 => {-0.1, 0, 0.1},
      10 => {0.1, 0, -0.1}
    }

    far = Map.new(11..40, fn id -> {id, {id * 500, 0, 0}} end)
    plan = PlayerViews.planner(Map.merge(far, positions), 200.0, 220.0)
    assert {[1, 3, 4, 6, 9, 10], []} = plan.(2, MapSet.new())
    assert 10 in elem(plan.(9, MapSet.new()), 0)
    assert 2 in elem(plan.(1, MapSet.new()), 0)
  end

  test "previous links use the forget range even across cells, a teleport or a departure" do
    far = Map.new(10..40, fn id -> {id, {id * 500, 0, 0}} end)

    positions =
      Map.merge(far, %{1 => {-1, 0, 0}, 2 => {219, 0, 0}, 3 => {219.01, 0, 0}, 4 => {0, 0, 0}})

    plan = PlayerViews.planner(positions, 200, 220)
    assert {[4], [3, 9, 11]} = plan.(1, MapSet.new([11, 2, 9, 3]))
    assert {[], [1, 2]} = plan.(9, MapSet.new([2, 1]))
  end

  test "every plan matches the single arrival scan across cell boundaries and custom ranges" do
    for size <- [1, 32, 33, 80, 220], view <- [0.5, 17.25, 200.0, 721.0] do
      positions =
        Map.new(1..size, fn id ->
          {id, {rem(73 * id, 1200) - 601, rem(id, 15), rem(301 * id, 1200) - 589}}
        end)

      plan = PlayerViews.planner(positions, view, view + 20)

      for id <- 1..size do
        seen = MapSet.new([id + 1, id + 7, id + 13])
        assert plan.(id, seen) == PlayerViews.plan(positions, id, seen, view, view + 20)
      end
    end
  end
end
