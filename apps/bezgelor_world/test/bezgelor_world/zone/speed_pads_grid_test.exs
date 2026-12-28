defmodule BezgelorWorld.Zone.SpeedPadsGridTest do
  @moduledoc """
  A movement step is checked against the speed pads about it, not every pad of the zone
  (`Zone.SpeedPads.near/3`), and no pad the step crosses or nearly misses is left out.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.SpeedPads

  @guid 7

  defp pad(i, position, opts \\ []) do
    Map.merge(
      %{
        guid: 1_000 + i,
        creature_id: 73_461,
        spell4_id: 85_424,
        position: position,
        radius: 2.0,
        cooldown_ms: 1_000,
        kind: "speed_boost",
        on_foot: false,
        moving: false,
        despawn: false,
        path: nil,
        center_height: 0.0
      },
      Map.new(opts)
    )
  end

  # About world 51's count, spread over a few square kilometres.
  defp far_pads do
    for i <- 0..479 do
      pad(i, {1_000.0 + rem(i, 24) * 130.0, -900.0, -3_000.0 + div(i, 24) * 130.0})
    end
  end

  # (`install/2` is what the zone uses; the fallback keeps this test meaningful without it.)
  defp zone_state(pads) do
    state = %{player_info: %{@guid => %{ghost: nil, mount: 1}}, zone_id: 51}

    if Code.ensure_loaded?(SpeedPads) and function_exported?(SpeedPads, :install, 2),
      do: apply(SpeedPads, :install, [state, pads]),
      else: Map.put(state, :speed_pads, pads)
  end

  test "a step away from every pad does not measure them all" do
    state = zone_state(far_pads())
    cast = fn state, _spell, _target -> state end
    step = fn -> SpeedPads.moved(state, @guid, {0.0, 0.0, 0.0}, {2.0, 0.0, 0.0}, cast) end
    assert step.() == state

    {:reductions, before} = Process.info(self(), :reductions)
    for _ <- 1..50, do: step.()
    {:reductions, now} = Process.info(self(), :reductions)
    each = div(now - before, 50)

    assert each < 600, "#{each} reductions for a step with no pad within reach of it (480 pads)"
  end

  test "no pad a step crosses or nearly misses is left out, in the same order" do
    :rand.seed(:exsss, {4, 5, 6})
    spread = fn reach -> (:rand.uniform() * 2 - 1) * reach end

    pads =
      for i <- 0..599 do
        pad(i, {spread.(300.0), spread.(10.0), spread.(300.0)},
          radius: Enum.at([1.0, 2.0, 3.2, 8.8], rem(i, 4)),
          moving: rem(i, 11) == 0
        )
      end

    state = zone_state(pads)

    steps =
      for i <- 1..4_000 do
        from = {spread.(330.0), spread.(10.0), spread.(330.0)}
        # Walking steps, boosted ones, and now and then one right across the map.
        reach = Enum.at([1.0, 4.0, 30.0, 700.0], rem(i, 4))
        {x, y, z} = from
        {from, {x + spread.(reach), y + spread.(3.0), z + spread.(reach)}}
      end

    # Steps that end, or begin, at the reach of a pad's near miss, along each axis.
    edges =
      for %{position: {x, y, z}, radius: r} <- Enum.take(pads, 100),
          d <- [r, 3 * r, 3 * r + 0.001],
          end_at <- [{x + d, y, z}, {x - d, y, z}, {x, y, z + d}, {x, y, z - d}] do
        {end_at, end_at}
      end

    hits =
      for {from, to} <- steps ++ edges, reduce: 0 do
        hits ->
          near = SpeedPads.near(state, from, to)
          crossed = SpeedPads.crossed(pads, from, to)
          missed = SpeedPads.near_misses(pads, from, to)

          # A moving pad is measured where its creature is, so it is always looked at.
          assert Enum.filter(near, & &1.moving) == Enum.filter(pads, & &1.moving)
          assert SpeedPads.crossed(near, from, to) == crossed
          assert SpeedPads.near_misses(near, from, to) == missed
          hits + length(crossed) + length(missed)
      end

    assert hits > 100
  end
end
