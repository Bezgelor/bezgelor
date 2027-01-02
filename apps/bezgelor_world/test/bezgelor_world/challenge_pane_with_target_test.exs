defmodule BezgelorWorld.ChallengePaneWithTargetTest do
  @moduledoc """
  A General challenge with a target and a reward pane read only the target: Help Wanted (708,
  "Clear Used Wine Glasses and Bottles") has a target (553) that is neither a Spell4 row nor a
  TargetGroup, and its pane (TargetGroup 5268) lists the wine glasses and bottles. Their uses never
  counted (reports 1061 and the 1.2.0 build). The uses of a General challenge's pane units count
  whatever its target, as they do for a challenge with no target (`pane_counts?/1`).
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

  test "using a wine glass or bottle of the pane counts; another unit does not" do
    {s, _} = Challenge.unlock(%Challenge{}, @help_wanted, 0)
    {s, _} = Challenge.activate(s, @help_wanted, 1_000, %{force: true})
    count = Challenge.info(@help_wanted).tiers |> List.last()

    {s, _} = Challenge.event(s, {:activate, 99_999, [1]}, 1_500)
    assert s.active[@help_wanted].count == 0

    groups = Challenge.creature_groups(@wine_glass)
    {s, _} = Challenge.event(s, {:activate, @wine_glass, groups}, 2_000)
    assert s.active[@help_wanted].count == 1

    groups = Challenge.creature_groups(@wine_bottle)

    {s, out} =
      Enum.reduce(2..count, {s, []}, fn n, {s, _} ->
        Challenge.event(s, {:activate, @wine_bottle, groups}, 2_000 + n)
      end)

    refute Map.has_key?(s.active, @help_wanted)
    assert Enum.any?(out, &match?({:reward, @help_wanted, _tiers, _gold}, &1))
  end

  @roan_tipping 138
  @roan_pane 7578
  @sleeping_longhorn 19_937

  test "Roan Tipping counts the shove of a longhorn, not a cast of its target: one use, one count" do
    # Roan Tipping (138) targets Spell4 28252 "Tip Roan - Activate", which no unit offers; its pane holds the
    # Sleeping Longhorn 19937, whose own activate spell is 1817. The use counts, and starts the challenge.
    assert %{type: 2, target: 28_252, reward_pane: @roan_pane, pressed_pane: true} =
             Challenge.info(@roan_tipping)

    shove =
      {:activate, @sleeping_longhorn, Challenge.creature_groups(@sleeping_longhorn)}

    {s, _} = Challenge.unlock(%Challenge{}, @roan_tipping, 0)
    {s, _} = Challenge.event(s, shove, 1_000)
    assert s.active[@roan_tipping].count == 1

    {s, _} = Challenge.event(s, {:cast, 28_252}, 1_500)
    assert s.active[@roan_tipping].count == 1

    {s, _} = Challenge.event(s, shove, 1_600)
    assert s.active[@roan_tipping].count == 2
  end

  test "no other challenge counts its pane in place of its target spell" do
    pressed =
      for %{id: id} <- BezgelorData.Store.list(:challenges),
          match?(%{pressed_pane: true}, Challenge.info(id)),
          do: id

    assert pressed == [@roan_tipping]
  end
end
