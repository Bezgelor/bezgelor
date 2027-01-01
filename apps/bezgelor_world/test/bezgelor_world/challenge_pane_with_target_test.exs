defmodule BezgelorWorld.ChallengePaneWithTargetTest do
  @moduledoc """
  A General challenge with a target and a reward pane read only the target: Help Wanted (708,
  "Clear Used Wine Glasses and Bottles") has a target (553) that is neither a Spell4 row nor a
  TargetGroup, and its pane (TargetGroup 5268) lists the wine glasses and bottles. Their uses never
  counted (reports 1061 and the 1.2.0 build). The uses of a General challenge's pane units count
  whatever its target, as they do for a challenge with no target (`pane_counts?/1`): Junk Collector (674).
  In Help Wanted itself a glass counts when the bartender gets it (GitHub #3207, `Zone.HelpWantedTest`).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Challenge

  @help_wanted 708
  @help_wanted_pane 5268
  @wine_glass 41_039
  @wine_bottle 41_043

  test "the pane of Help Wanted lists its glasses and bottles, and its target is neither a spell nor a group" do
    assert %{type: 2, target: 553, reward_pane: @help_wanted_pane} = Challenge.info(@help_wanted)
    assert :error = BezgelorData.Store.get(:spells, 553)
    assert {:ok, %{type: 1}} = BezgelorData.Store.get(:target_groups, @help_wanted_pane)
    assert @help_wanted_pane in Challenge.creature_groups(@wine_glass)
    assert @help_wanted_pane in Challenge.creature_groups(@wine_bottle)
  end

  @junk_collector 674
  @junk_pane 5041
  @junk 9288

  test "the uses of the pane's units count; another unit's does not" do
    assert %{type: 2, target: 826, reward_pane: @junk_pane} = Challenge.info(@junk_collector)
    assert :error = BezgelorData.Store.get(:spells, 826)

    {s, _} = Challenge.unlock(%Challenge{}, @junk_collector, 0)
    {s, _} = Challenge.activate(s, @junk_collector, 1_000, %{force: true})
    count = Challenge.info(@junk_collector).tiers |> List.last()

    {s, _} = Challenge.event(s, {:activate, 99_999, [1]}, 1_500)
    assert s.active[@junk_collector].count == 0

    {s, out} =
      Enum.reduce(1..count, {s, []}, fn n, {s, _} ->
        {s, out} = Challenge.event(s, {:activate, @junk, [@junk_pane]}, 2_000 + n)
        if n < count, do: assert(s.active[@junk_collector].count == n)
        {s, out}
      end)

    refute Map.has_key?(s.active, @junk_collector)
    assert Enum.any?(out, &match?({:reward, @junk_collector, _tiers, _gold}, &1))
  end

  test "picking up a wine glass or the bottle counts nothing by itself" do
    {s, _} = Challenge.unlock(%Challenge{}, @help_wanted, 0)
    {s, _} = Challenge.activate(s, @help_wanted, 1_000, %{force: true})

    for unit <- [@wine_glass, @wine_bottle] do
      {s, _} = Challenge.event(s, {:activate, unit, Challenge.creature_groups(unit)}, 2_000)
      assert s.active[@help_wanted].count == 0
    end

    {s, _} = Challenge.progress(s, @help_wanted, 1, 3_000)
    assert s.active[@help_wanted].count == 1
  end

  @roan_tipping 138
  @roan_pane 7578
  @sleeping_longhorn 19_937

  test "a target that is a cast spell does not also count its pane: one use, one count" do
    # Roan Tipping (138) targets Spell4 28252 and its pane holds the Sleeping Longhorn 19937. A use
    # that is both a cast of the target and an activation of a pane unit must advance it once.
    assert %{type: 2, target: 28252, reward_pane: @roan_pane} = Challenge.info(@roan_tipping)

    {s, _} = Challenge.unlock(%Challenge{}, @roan_tipping, 0)
    {s, _} = Challenge.activate(s, @roan_tipping, 1_000, %{force: true})
    {s, _} = Challenge.event(s, {:cast, 28_252}, 1_500)
    assert s.active[@roan_tipping].count == 1

    {s, _} =
      Challenge.event(
        s,
        {:activate, @sleeping_longhorn, Challenge.creature_groups(@sleeping_longhorn)},
        1_600
      )

    assert s.active[@roan_tipping].count == 1
  end
end
