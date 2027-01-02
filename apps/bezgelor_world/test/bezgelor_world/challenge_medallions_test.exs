defmodule BezgelorWorld.ChallengeMedallionsTest do
  @moduledoc """
  "Battlesworn Medallion Collector" (challenge 492, Ruins of Kel Voreth in Auroria) counted nothing: its row names only the
  collected item (virtual item 816), and no unit gives it. A retail recording
  (https://www.youtube.com/watch?v=zx9Q0qlVSuQ&t=4469) shows the first medallion at the death of a Battlesworn
  Slaughterer, which starts the challenge, and none at the deaths of the other Battlesworn after it.
  """
  use ExUnit.Case, async: false

  alias BezgelorProtocol.WorldZone
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.Respawn

  @medallions 492
  @compound 1552
  @slaughterer 61_989
  @initiate 30_549
  @warmonger 30_347
  @overseer 30_558

  defp ctx, do: %{world_id: 22, zones: [@compound | WorldZone.ancestors(@compound)]}

  defp kill(s, creature_id, now),
    do:
      Challenge.event(s, {:kill, creature_id, Challenge.creature_groups(creature_id)}, now, ctx())

  test "a Slaughterer's death starts it with one, and twelve make gold" do
    assert %{type: 5, reward_pane: 0, collect: [], tiers: [4, 8, 12]} =
             Challenge.info(@medallions)

    {s, _} = Challenge.unlock(%Challenge{}, @medallions, 0)

    {s, _} = kill(s, @slaughterer, 1_000)
    assert s.active[@medallions].count == 1

    {s, out} =
      Enum.reduce(2..12, {s, []}, fn n, {s, _} -> kill(s, @slaughterer, 1_000 + n) end)

    refute Map.has_key?(s.active, @medallions)
    assert Enum.any?(out, &match?({:reward, @medallions, 3, _gold}, &1))
  end

  test "the other Battlesworn neither start it nor count" do
    {s, _} = Challenge.unlock(%Challenge{}, @medallions, 0)
    others = [@initiate, @warmonger, @overseer]

    s = Enum.reduce(others, s, fn cid, s -> s |> kill(cid, 1_000) |> elem(0) end)
    refute Challenge.active?(s, @medallions)

    {s, _} = kill(s, @slaughterer, 2_000)
    s = Enum.reduce(others, s, fn cid, s -> s |> kill(cid, 3_000) |> elem(0) end)
    assert s.active[@medallions].count == 1
  end

  defp apart(a, b),
    do: Enum.zip_with(a.position, b.position, &((&1 - &2) ** 2)) |> Enum.sum() |> :math.sqrt()

  test "three Slaughterers stand in the compound, and come back soon enough for gold" do
    {:ok, %{creature_spawns: spawns}} = BezgelorData.Store.get_creature_spawns(22)
    slaughterers = Enum.filter(spawns, &(&1.creature_id == @slaughterer))
    assert length(slaughterers) == 3

    # A player who goes to and fro between the nearest two (113 m, at 7 m/s) and needs 12 s for a kill gets the
    # twelfth in time: the unit is back when the player is, and eleven rounds fit in the run.
    [near | _] = for(a <- slaughterers, b <- slaughterers, a != b, do: apart(a, b)) |> Enum.sort()
    way = (near - 8.0) / 7.0

    back =
      for(s <- slaughterers, do: Respawn.for_creature(s.respawn_time_ms, 5, @slaughterer))
      |> Enum.max()

    assert back / 1_000 <= 2 * way + 12.0
    assert 11 * (way + 12.0) <= Challenge.duration_ms(@medallions) / 1_000
  end
end
