defmodule BezgelorWorld.Zone.TremorRidgeCagesBitsTest do
  @moduledoc """
  The captives of "Tremor Ridge Kidnappings" (4520) go from view by the checklist bits the client is sent, which open their
  cages (`BezgelorWorld.Quest.QuestLog.checklist_bit?/4`), also for a step done without its units' bits.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.TremorRidgeCages

  @quest 4520
  # (the captive of cage `bit`, by its bit)
  @captives for bit <- 0..13, into: %{}, do: {{2, bit}, 100 + bit}

  defp hidden(entry) do
    log = %QuestLog{quests: %{@quest => Map.merge(%{id: @quest, state: 1, flags: 2, reset: nil}, entry)}}
    @captives |> TremorRidgeCages.hidden(log, %{}) |> Enum.sort()
  end

  test "a step done without bits hides those whose cages it opens" do
    assert hidden(%{objectives: [1, 1, 6, 0]}) == Enum.to_list(100..105)
  end

  test "a step under way hides those the player has freed, and no other" do
    assert hidden(%{objectives: [1, 1, 2, 0], checklist: %{2 => 0b1010}}) == [101, 103]
    assert hidden(%{objectives: [1, 1, 2, 0]}) == []
  end
end
