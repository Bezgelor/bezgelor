defmodule BezgelorWorld.Zone.PortalPadsQuietTest do
  @moduledoc """
  A step with no walk-in portal near it is left alone (`Zone.PortalPads.quiet?/4`). Walking steps,
  fast runs, steps over the 20 m a crossing allows, relocations and position-only moves, about 18
  pads as world 51 has.

  What a step is near is worked out here, by plain geometry from the rules in `Zone.PortalPads`'
  docs, not by the code under test: a pad fires within its trigger's radius of where the player
  stands, is crossed within it sideways of the step, and a pass within 4 m of its centre (2 m
  outside a wider trigger) is logged as a near miss. No step within that reach of a pad is quiet,
  and a quiet step changes, logs and sends nothing.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  import ExUnit.CaptureLog

  alias BezgelorWorld.Zone.PortalPads

  @guid 9

  # The near-miss and use lines are info lines; the tests run at :warning.
  setup do
    Logger.put_module_level(PortalPads, :debug)
    on_exit(fn -> Logger.delete_module_level(PortalPads) end)
  end

  defp pads(spread) do
    for i <- 0..17 do
      %{
        id: 700 + i,
        guid: 5_000 + i,
        creature_id: 70_970,
        position: {spread.(250.0), spread.(6.0), spread.(250.0)},
        radius: Enum.at([0.5, 1.0, 2.5, 6.0], rem(i, 4)),
        lit: nil
      }
    end
  end

  defp state(pads, prior) do
    info = %{connection: self(), character: %{name: "Tester"}, portal_pads: prior, quests: nil}
    %{zone_id: 51, portal_pads: pads, player_info: %{@guid => info}}
  end

  # The sideways (x, z) distance from `point` to the step `a`-`b` (a position alone when `a` is nil).
  defp sideways({px, _, pz}, a, {bx, _, bz} = b) do
    {ax, _, az} = a || b
    {dx, dz} = {bx - ax, bz - az}
    length2 = dx * dx + dz * dz

    t =
      if length2 == 0,
        do: 0.0,
        else: min(max(((px - ax) * dx + (pz - az) * dz) / length2, 0.0), 1.0)

    :math.sqrt((ax + t * dx - px) ** 2 + (az + t * dz - pz) ** 2)
  end

  # Within reach of the step: a trigger it can fire or cross, or a near miss it can be logged for.
  defp near?(%{position: p, radius: r}, from, to), do: sideways(p, from, to) <= max(4.0, r + 2.0)

  defp drain(acc) do
    receive do
      message -> drain([message | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "a step within reach of a pad is never quiet; a quiet step changes, logs and sends nothing" do
    :rand.seed(:exsss, {3, 1, 4})
    spread = fn reach -> (:rand.uniform() * 2 - 1) * reach end
    pads = pads(spread)

    steps =
      for i <- 1..3_000 do
        from = {spread.(270.0), spread.(6.0), spread.(270.0)}
        reach = Enum.at([0.0, 1.0, 2.5, 7.0, 19.5, 24.0, 600.0], rem(i, 7))
        {x, y, z} = from

        {if(rem(i, 13) == 0, do: nil, else: from),
         {x + spread.(reach), y + spread.(2.0), z + spread.(reach)}}
      end

    # Steps that end at, cross, or pass just outside each pad's trigger and near-miss reach.
    edges =
      for %{position: {x, y, z}, radius: r} <- pads,
          d <- [r - 0.01, r + 0.01, max(4.0, r + 2.0) - 0.01, max(4.0, r + 2.0) + 0.01],
          {from, to} <- [
            {{x - 10.0, y, z + d}, {x + 10.0, y, z + d}},
            {{x + d, y, z}, {x + d, y, z}},
            {nil, {x, y, z + d}}
          ] do
        {from, to}
      end

    quiet =
      for {from, to} <- steps ++ edges, reduce: 0 do
        quiet ->
          state = state(pads, MapSet.new())
          quiet? = PortalPads.quiet?(pads, MapSet.new(), from, to)

          if Enum.any?(pads, &near?(&1, from, to)), do: refute(quiet?, "#{inspect({from, to})}")

          if quiet? do
            {moved, log} =
              with_log([level: :debug], fn -> PortalPads.moved(state, @guid, from, to) end)

            assert moved === state
            refute log =~ "[Portal]"
            assert drain([]) == []
            quiet + 1
          else
            quiet
          end
      end

    total = length(steps) + length(edges)
    assert quiet > div(total, 2) and quiet < total
  end

  test "a step across a pad still takes the player through it" do
    pad = %{
      id: 1,
      guid: 2,
      creature_id: 70_970,
      position: {100.0, 0.0, 100.0},
      radius: 1.0,
      lit: nil
    }

    # Walking across, a fast run across, and a step that ends on it.
    for {from, to} <- [
          {{98.5, 0.0, 100.2}, {101.5, 0.0, 100.2}},
          {{91.0, 0.0, 99.8}, {109.0, 0.0, 100.3}},
          {{97.0, 0.0, 100.0}, {100.0, 0.0, 100.4}}
        ] do
      refute PortalPads.quiet?([pad], MapSet.new(), from, to)
      PortalPads.moved(state([pad], MapSet.new()), @guid, from, to)
      assert_received {:use_portal, 2}
    end
  end

  test "the first step after an arrival, or one still disarmed for a pad, is never quiet" do
    pads = [
      %{id: 1, guid: 2, creature_id: 70_970, position: {0.0, 0.0, 0.0}, radius: 1.0, lit: nil}
    ]

    assert PortalPads.quiet?(pads, MapSet.new(), {500.0, 0.0, 500.0}, {501.0, 0.0, 500.0})
    refute PortalPads.quiet?(pads, nil, {500.0, 0.0, 500.0}, {501.0, 0.0, 500.0})
    refute PortalPads.quiet?(pads, MapSet.new([1]), {500.0, 0.0, 500.0}, {501.0, 0.0, 500.0})
    refute PortalPads.quiet?(pads, MapSet.new(), {-10.0, 0.0, 3.9}, {10.0, 0.0, 3.9})
  end
end
