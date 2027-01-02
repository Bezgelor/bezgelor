defmodule BezgelorCore.FloorPlanTest do
  @moduledoc """
  The way over the floors of a place (`BezgelorCore.FloorPlan`): a gallery 10 m over a hall, round an opening, and a flight
  of stairs at each of its ends.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.FloorPlan

  # The gallery runs along z in the east; the stairs go down to the west along x, to a floor all along their feet.
  @plan [
    {{0.0, 10.0}, {0.0, 60.0}, 10.0},
    {{-20.0, 0.0}, {0.0, 10.0}, {:x, 0.0, 10.0}},
    {{-20.0, 0.0}, {50.0, 60.0}, {:x, 0.0, 10.0}},
    {{-30.0, -20.0}, {0.0, 60.0}, 0.0},
    {{-20.0, 10.0}, {12.0, 48.0}, 0.0}
  ]

  defp height_of(path, x) do
    path
    |> Enum.zip(tl(path))
    |> Enum.find_value(fn {{ax, ay, _}, {bx, by, _}} ->
      if ax != bx and x >= min(ax, bx) and x <= max(ax, bx),
        do: ay + (by - ay) * (x - ax) / (bx - ax)
    end)
  end

  test "from the gallery to the hall under it: down the nearer stairs and back below" do
    from = {5.0, 10.0, 15.0}
    to = {5.0, 0.0, 20.0}
    path = FloorPlan.path(@plan, from, to)

    assert [^from, {+0.0, 10.0, 10.0}, {-20.0, +0.0, 10.0}, {-20.0, +0.0, 12.0}, ^to] = path
    assert_in_delta height_of(path, -10.0), 5.0, 1.0e-6

    # from the other end by the other stairs, and up again the same way
    from = {5.0, 10.0, 45.0}

    assert [^from, {+0.0, 10.0, 50.0}, {-20.0, +0.0, 50.0}, {-20.0, +0.0, 48.0}, _] =
             FloorPlan.path(@plan, from, {5.0, 0.0, 40.0})

    assert FloorPlan.path(@plan, {5.0, 0.0, 40.0}, from) ==
             Enum.reverse(FloorPlan.path(@plan, from, {5.0, 0.0, 40.0}))
  end

  test "from one flight to the other at the same height: over a floor, not through the air between them" do
    path = FloorPlan.path(@plan, {-4.0, 8.0, 5.0}, {-4.0, 8.0, 55.0})
    assert [_, {+0.0, 10.0, 10.0}, {+0.0, 10.0, 50.0}, _] = path
    path = FloorPlan.path(@plan, {-16.0, 2.0, 5.0}, {-16.0, 2.0, 55.0})
    assert [_, {-20.0, +0.0, 10.0}, {-20.0, +0.0, 50.0}, _] = path
  end

  test "on one floor, or on two that lie in one line, the straight line will do" do
    assert FloorPlan.path(@plan, {5.0, 10.0, 5.0}, {2.0, 10.0, 55.0}) == nil
    assert FloorPlan.path(@plan, {-25.0, 0.0, 30.0}, {5.0, 0.0, 30.0}) == nil
  end

  test "a point beside the plan is placed on the floor nearest to it, by height too" do
    # (off the east edge, on the gallery's height and on the hall's)
    assert [_, {+0.0, 10.0, _}, _ | _] =
             FloorPlan.path(@plan, {12.0, 10.4, 15.0}, {5.0, 0.0, 20.0})

    assert FloorPlan.path(@plan, {12.0, 0.3, 15.0}, {5.0, 0.0, 20.0}) == nil
  end

  test "stairs along z; floors that touch at another height, or not at all, are not joined" do
    plan = [
      {{0.0, 5.0}, {0.0, 10.0}, 0.0},
      {{0.0, 5.0}, {10.0, 20.0}, {:z, 0.0, 5.0}},
      {{0.0, 5.0}, {20.0, 30.0}, 5.0}
    ]

    assert [_, {foot_x, +0.0, 10.0}, {head_x, 5.0, 20.0}, _] =
             FloorPlan.path(plan, {2.0, 0.0, 2.0}, {2.0, 5.0, 28.0})

    assert_in_delta foot_x, 2.0, 0.001
    assert_in_delta head_x, 2.0, 0.001

    assert FloorPlan.path(
             [hd(plan), {{0.0, 5.0}, {10.0, 20.0}, 5.0}],
             {2.0, 0.0, 2.0},
             {2.0, 5.0, 18.0}
           ) == nil

    assert FloorPlan.path([hd(plan), List.last(plan)], {2.0, 0.0, 2.0}, {2.0, 5.0, 28.0}) == nil
  end

  test "short of the end by so many metres along the path, over a corner too" do
    path = [{0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}, {10.0, 0.0, 4.0}]
    assert FloorPlan.short_of(path, 0.0) == path
    assert FloorPlan.short_of(path, 1.0) == [{0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}, {10.0, 0.0, 3.0}]
    assert FloorPlan.short_of(path, 6.0) == [{0.0, 0.0, 0.0}, {8.0, 0.0, 0.0}]
    assert FloorPlan.short_of(path, 14.0) == [{0.0, 0.0, 0.0}]
    assert FloorPlan.short_of(path, 99.0) == [{0.0, 0.0, 0.0}]
  end
end
