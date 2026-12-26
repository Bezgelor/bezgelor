defmodule BezgelorWorld.Zone.StepBarsTest do
  @moduledoc """
  `BezgelorWorld.Zone.StepBars.plan/4`: the step bar of Training the XAS (4621, objective 6342) is shown only in
  a slot no other source holds, and hidden only while the slot is still its own (a vehicle's or an aura's bar
  in that slot is not wiped). The other sources are given as the `occupied?` predicate here; the zone builds it
  from `Pets`, `PlayerAuras` and `Mounts` (`Zone.Instance`, `bar_occupied?/2`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.StepBars

  @guid 0x1234
  defp near, do: fn _creature, _reach -> true end
  defp far, do: fn _creature, _reach -> false end
  defp free, do: fn _slot -> false end
  # The FloatingSpellBar, the slot an ActionBarSet aura of slot word 0 takes too.
  @slot 7
  defp aura_in_slot, do: fn slot -> slot == @slot end

  defp info(progress \\ [1, 0], extra \\ %{}) do
    Map.merge(
      %{
        quests: QuestLog.new([%{id: 4621, state: 1, flags: 2, objectives: progress, reset: nil}])
      },
      extra
    )
  end

  defp shown_set(out) do
    for {:to_player, :server_show_action_bar, bin} <- out, do: bin
  end

  test "the bar is shown near the researchers with the step open and its slot free" do
    {bar, out} = StepBars.plan(@guid, info(), near(), free())

    assert bar == %{
             quest: 4621,
             index: 1,
             creature: [16_950, 16_951],
             shortcut_set: @slot,
             set: 131,
             reach: 20.0
           }

    assert [_show] = shown_set(out)
  end

  test "no bar away from the researchers, once the step is done, or when another source holds its slot" do
    assert {nil, []} = StepBars.plan(@guid, info(), far(), free())
    assert {nil, []} = StepBars.plan(@guid, info([1, 5]), near(), free())
    assert {nil, []} = StepBars.plan(@guid, info(), near(), aura_in_slot())
  end

  test "a bar shown is hidden on leaving the reach, with its slot free" do
    {bar, _} = StepBars.plan(@guid, info(), near(), free())
    {nil, out} = StepBars.plan(@guid, info([1, 0], %{step_bar: bar}), far(), free())
    assert [{:to_player, :server_show_action_bar, _hide}] = out
  end

  test "in a residence a bar's slot goes back to the house's own bar (#3387)" do
    {bar, _} = StepBars.plan(@guid, info(), near(), free())
    home = BezgelorWorld.Zone.HouseBar.entered(info([1, 0], %{step_bar: bar}))
    assert {nil, [back]} = StepBars.plan(@guid, home, far(), free())
    assert back == BezgelorWorld.Zone.PlayerAuras.action_bar(@guid, @slot, 1553)
  end

  test "a bar shown is not wiped when another source has taken its slot since" do
    {bar, _} = StepBars.plan(@guid, info(), near(), free())

    {nil, out} =
      StepBars.plan(@guid, info([1, 0], %{step_bar: bar}), far(), aura_in_slot())

    assert out == []
  end

  test "shown_bar answers the bar button lookup for the step bar's slot only" do
    {bar, _} = StepBars.plan(@guid, info(), near(), free())
    shown = info([1, 0], %{step_bar: bar})
    assert StepBars.shown_bar(shown, @slot) == 131
    assert StepBars.shown_bar(shown, 0) == nil
    assert StepBars.shown_bar(info(), @slot) == nil
  end
end
