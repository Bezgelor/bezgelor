defmodule BezgelorWorld.Zone.ChallengeChecklistUnitsTest do
  @moduledoc """
  A ChecklistActivate challenge's ObjectiveCompletion is a bitmask with one bit per unit, its QuestChecklistIdx: the
  client draws a unit done, and offers it no more, by its bit (prerequisite type 176; WildStar64.exe 0x14049fc70).
  Debugging one console of Temple Consolation Prize showed all five debugged (#4498).
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.{ActivityHooks, Creatures, PlayerChallenges}

  @prize 532
  @console 34_191
  @ellevar 22

  defp consoles do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@ellevar)
    Enum.filter(defs, &(&1.creature_id == @console))
  end

  defp zone(consoles) do
    {s, _} = Challenge.unlock(%Challenge{}, @prize, 0)
    {s, _} = Challenge.activate(s, @prize, System.system_time(:millisecond), %{force: true})

    creatures =
      for {spawn_def, i} <- Enum.with_index(consoles, 100), into: %{} do
        {i, %{entity: %{creature_id: @console}, spawn_def: spawn_def}}
      end

    %{
      zone_id: @ellevar,
      player_challenges: %{1 => %{challenges: s, character_id: nil, zones: [402]}},
      player_info: %{},
      entities: %{},
      zone_creatures: %{creatures: creatures}
    }
  end

  defp sent(state) do
    s = PlayerChallenges.get(state, 1).challenges
    Challenge.entry(s, @prize, System.system_time(:millisecond))
  end

  defp use_unit(state, unit_id),
    do: ActivityHooks.used(state, 1, :activate, unit_id, fn state, _ -> state end)

  test "the five consoles have a bit each" do
    assert consoles() |> Enum.map(& &1.quest_checklist_idx) |> Enum.sort() == [0, 1, 2, 3, 4]
  end

  test "a debugged console shows itself debugged, not the others, and the next one counts" do
    consoles = consoles()
    [first, second | others] = Enum.map(consoles, & &1.quest_checklist_idx)
    state = zone(consoles)
    assert %{current_count: 0, objective_completion: 0} = sent(state)

    state = use_unit(state, 100)
    assert %{current_count: 1, objective_completion: done} = sent(state)
    assert done == 1 <<< first

    state = use_unit(state, 101)
    assert %{current_count: 2, objective_completion: done} = sent(state)
    assert done == (1 <<< first ||| 1 <<< second)
    for bit <- others, do: assert((done &&& 1 <<< bit) == 0)
  end
end
