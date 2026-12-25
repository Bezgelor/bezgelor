defmodule BezgelorWorld.ChallengeUseCreaturesTest do
  @moduledoc """
  A General challenge with no target was read as "reach the indicator": Frantic Field Medicine (112,
  "Heal wounded roan or wounded humans in Crosswind Fields") ended at its indicator, and healing the
  wounded counted nothing. Its reward pane (TargetGroup 4376) lists the wounded; the uses of a
  General challenge's pane units now count, as an Item or Collect challenge's do.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Challenge

  @medicine 112
  @medicine_pane 4376
  @wounded_roan 17_071
  @mines 114
  @mines_pane 7331
  @mine 16_718

  test "the pane lists the units the progress text names" do
    assert %{type: 2, target: 0, reward_pane: @medicine_pane, time_tiered: false} =
             Challenge.info(@medicine)

    assert %{type: 2, target: 0, reward_pane: @mines_pane} = Challenge.info(@mines)
    assert {:ok, %{type: 1, data0: @mine}} = BezgelorData.Store.get(:target_groups, @mines_pane)
  end

  test "healing the wounded counts, other uses do not, and the last tier completes it" do
    {s, _} = Challenge.unlock(%Challenge{}, @medicine, 0)
    {s, _} = Challenge.activate(s, @medicine, 1_000, %{force: true})
    count = Challenge.info(@medicine).tiers |> List.last()

    {s, _} = Challenge.event(s, {:activate, 99_999, [1]}, 1_500)
    {s, _} = Challenge.event(s, {:touch, @wounded_roan}, 1_600)
    assert s.active[@medicine].count == 0

    {s, out} =
      Enum.reduce(1..count, {s, []}, fn n, {s, _} ->
        Challenge.event(s, {:activate, @wounded_roan, [@medicine_pane]}, 2_000 + n)
      end)

    refute Map.has_key?(s.active, @medicine)
    assert Enum.any?(out, &match?({:reward, @medicine, _tiers, _gold}, &1))
  end

  test "reaching the indicator no longer completes Minefield Mayhem; a mine counts" do
    {s, _} = Challenge.unlock(%Challenge{}, @mines, 0)
    {s, _} = Challenge.activate(s, @mines, 1_000, %{force: true})
    info = Challenge.info(@mines)
    {:ok, wl} = BezgelorData.get_world_location(info.indicator)

    {s, _} =
      Challenge.tick(s, 2_000, %{
        zones: [info.zone_id, info.restriction_zone],
        position: {wl.position0, wl.position1, wl.position2}
      })

    assert s.active[@mines].count == 0
    {s, _} = Challenge.event(s, {:activate, @mine, [@mines_pane]}, 2_500)
    assert s.active[@mines].count == 1
  end

  test "standing at the urn does not complete An Urnest Request; the end of the ghost's walk does" do
    # Its indicator is its own start (WorldLocation2 43265); `Scripts.Escorts` adds 1 at the graveyard.
    {s, _} = Challenge.unlock(%Challenge{}, 1054, 0)
    {s, _} = Challenge.activate(s, 1054, 1_000, %{force: true})
    info = Challenge.info(1054)
    {:ok, wl} = BezgelorData.get_world_location(info.indicator)
    at = {wl.position0, wl.position1, wl.position2}
    {s, _} = Challenge.tick(s, 2_000, %{zones: [info.zone_id, info.restriction_zone], position: at})
    assert s.active[1054].count == 0

    {s, _} = Challenge.progress(s, 1054, 1, 2_500)
    refute Challenge.active?(s, 1054)
    assert s.records[1054].completion_count == 1
  end

  test "What's that doing here? collects the four objects of Incongruous Implications" do
    assert Enum.sort(Challenge.collect_creatures(951)) == [53_556, 53_558, 53_568, 53_569]
  end

  test "a time-tiered challenge and one whose tier is 0 keep their indicator" do
    # Pulp-Gulp Guzzler (666) is time-tiered; Top of the World (753) climbs to its indicator.
    for id <- [666, 753] do
      info = Challenge.info(id)
      assert info.type == 2 and info.target == 0 and info.reward_pane > 0
      {s, _} = Challenge.unlock(%Challenge{}, id, 0)
      {s, _} = Challenge.activate(s, id, 1_000, %{force: true})
      {s, _} = Challenge.event(s, {:activate, 1, [info.reward_pane]}, 1_500)
      assert s.active[id].count == 0
    end
  end
end
