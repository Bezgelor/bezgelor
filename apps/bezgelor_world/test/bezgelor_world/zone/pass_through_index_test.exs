defmodule BezgelorWorld.Zone.PassThroughIndexTest do
  @moduledoc """
  A movement step is tested against the pass-through units about it, not every one of the zone
  (`Zone.PassThrough.near/4`, the `:inert_unit_squares` of `Zone.Instance`), and no unit the step
  can cross is left out: walking steps, fast runs, relocations (a step over 20 m counts only where it
  ends) and steps right across the map, with column and sphere triggers.

  Which units a step can cross is worked out here, by plain geometry from the rule the triggers
  follow (`Zone.PassThrough`'s moduledoc: a column or a sphere of the trigger's radius about the
  spawn point, so never further than that radius sideways of the step), not by the code under test.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Zone.PassThrough

  # About world 51's count (292), spread over a few square kilometres, in the zone's entry shape
  # {spawn position, {unit id, creature id, trigger}}.
  defp units(n, spread) do
    for i <- 0..(n - 1) do
      trigger =
        case rem(i, 5) do
          0 -> {:sphere, 2.5}
          1 -> {2.0 + rem(i, 7) * 0.5, 8.0}
          2 -> {3.0, 1.5}
          3 -> {5.5, 12.0}
          4 -> {2.4, 8.0}
        end

      {{spread.(400.0), spread.(10.0), spread.(400.0)}, {10_000 + i, 40_000 + rem(i, 9), trigger}}
    end
  end

  # The part of the step that counts: a step over 20 m (3D) is a relocation and counts only where it ends.
  defp counted({fx, fy, fz} = from, {tx, ty, tz} = to) do
    if :math.sqrt((tx - fx) ** 2 + (ty - fy) ** 2 + (tz - fz) ** 2) > 20.0,
      do: {to, to},
      else: {from, to}
  end

  # The sideways (x, z) distance from `point` to the segment `a`-`b`.
  defp sideways({px, _, pz}, {ax, _, az}, {bx, _, bz}) do
    {dx, dz} = {bx - ax, bz - az}
    length2 = dx * dx + dz * dz

    t =
      if length2 == 0,
        do: 0.0,
        else: min(max(((px - ax) * dx + (pz - az) * dz) / length2, 0.0), 1.0)

    :math.sqrt((ax + t * dx - px) ** 2 + (az + t * dz - pz) ** 2)
  end

  # A unit the step can cross: the counted part of it passes within the trigger's radius sideways.
  defp reachable?({position, {_unit, _creature, trigger}}, from, to) do
    {a, b} = counted(from, to)
    sideways(position, a, b) <= radius(trigger)
  end

  defp radius({:sphere, radius}), do: radius / 1
  defp radius({radius, _height}), do: radius / 1

  test "no unit a step can cross is left out, in the list's order" do
    :rand.seed(:exsss, {7, 8, 9})
    spread = fn reach -> (:rand.uniform() * 2 - 1) * reach end
    units = units(600, spread)
    index = PassThrough.index(units)

    steps =
      for i <- 1..6_000 do
        from = {spread.(430.0), spread.(10.0), spread.(430.0)}

        # Walking steps, sprints, fast steps just under a relocation, relocations, and across the map.
        reach = Enum.at([1.0, 2.5, 6.0, 19.0, 26.0, 900.0], rem(i, 6))
        {x, y, z} = from
        {from, {x + spread.(reach), y + spread.(3.0), z + spread.(reach)}}
      end

    # Steps that end, begin, or stand at the edge of a unit's reach, along each axis.
    edges =
      for {{x, y, z}, {_, _, trigger}} <- Enum.take(units, 150),
          r = radius(trigger),
          d <- [r - 0.001, r, r + 0.001],
          at <- [{x + d, y, z}, {x - d, y, z}, {x, y, z + d}, {x, y, z - d}],
          {from, to} <- [{at, at}, {at, {x, y, z}}, {{x + 30.0, y, z}, at}] do
        {from, to}
      end

    hits =
      for {from, to} <- steps ++ edges, reduce: 0 do
        hits ->
          near = PassThrough.near(index, units, from, to)
          reachable = Enum.filter(units, &reachable?(&1, from, to))

          assert Enum.filter(near, &(&1 in reachable)) == reachable
          # In the list's order: `near/4` keeps it.
          assert near == Enum.filter(units, &(&1 in near))
          hits + length(reachable)
      end

    assert hits > 200
  end

  test "an index of another list, or none, gives the whole list" do
    spread = fn reach -> (:rand.uniform() * 2 - 1) * reach end
    units = units(40, spread)
    other = units(40, spread)

    assert PassThrough.near(nil, units, {0.0, 0.0, 0.0}, {1.0, 0.0, 0.0}) == units

    assert PassThrough.near(PassThrough.index(other), units, {0.0, 0.0, 0.0}, {1.0, 0.0, 0.0}) ==
             units

    assert PassThrough.near(PassThrough.index([]), [], {0.0, 0.0, 0.0}, {1.0, 0.0, 0.0}) == []
  end

  test "the list changing while the zone runs: a unit spawned or dropped is followed" do
    spread = fn reach -> (:rand.uniform() * 2 - 1) * reach end
    :rand.seed(:exsss, {3, 4, 5})
    units = units(200, spread)
    index = PassThrough.index(units)
    creature = Enum.find(60_000..80_000, &(PassThrough.touch_trigger(&1) != nil))
    assert creature, "no creature with a touch trigger of its own"

    # A unit a script spawns into the running zone, right on the step.
    state = PassThrough.index_spawned(%{inert_units: units}, 99_999, creature, {5.0, 0.0, 5.0})
    from = {3.0, 0.0, 5.0}
    to = {7.0, 0.0, 5.0}
    assert [{_, {99_999, ^creature, _}} | _] = state.inert_units

    # The old index is of another list: it is not used, and the whole new list is tested.
    assert PassThrough.near(index, state.inert_units, from, to) == state.inert_units

    # An index of the new list finds the spawned unit, as plain geometry does.
    fresh = PassThrough.index(state.inert_units)
    near = PassThrough.near(fresh, state.inert_units, from, to)
    reachable = Enum.filter(state.inert_units, &reachable?(&1, from, to))
    assert Enum.filter(near, &(&1 in reachable)) == reachable
    assert Enum.any?(near, &match?({_, {99_999, _, _}}, &1))

    # A unit taken is dropped: an index of the list without it no longer gives it.
    dropped = PassThrough.drop(state, 99_999)
    refute Enum.any?(dropped.inert_units, &match?({_, {99_999, _, _}}, &1))
    assert PassThrough.near(fresh, dropped.inert_units, from, to) == dropped.inert_units

    refute dropped.inert_units
           |> PassThrough.index()
           |> PassThrough.near(dropped.inert_units, from, to)
           |> Enum.any?(&match?({_, {99_999, _, _}}, &1))
  end

  test "a step away from every unit tests none of them" do
    units =
      for i <- 0..291,
          do:
            {{1_000.0 + rem(i, 18) * 120.0, -900.0, -3_000.0 + div(i, 18) * 120.0},
             {i, 1, {3.0, 8.0}}}

    index = PassThrough.index(units)

    assert PassThrough.near(index, units, {0.0, 0.0, 0.0}, {2.0, 0.0, 0.0}) == []

    assert [_] =
             PassThrough.near(
               index,
               units,
               {1_000.0, -900.0, -3_001.0},
               {1_000.0, -900.0, -2_999.0}
             )
  end
end
