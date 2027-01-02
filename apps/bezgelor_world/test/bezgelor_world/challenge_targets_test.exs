defmodule BezgelorWorld.ChallengeTargetsTest do
  @moduledoc """
  A General challenge whose Spell4 target is one of a unit's activate spells also counts that unit's
  other activate spells (issue #982): the Wiggleroot Radish's pulls of Everything's Coming Up Radishes.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.PlayerChallenges

  defp running(id) do
    {s, _} = Challenge.unlock(%Challenge{}, id, 0)
    {s, _} = Challenge.activate(s, id, System.system_time(:millisecond), %{force: true})

    %{
      zone_id: 1,
      zone_creatures: %BezgelorWorld.Zone.Creatures{},
      player_challenges: %{1 => %{challenges: s, character_id: nil, zones: []}},
      player_info: %{},
      entities: %{}
    }
  end

  defp count(state, id), do: PlayerChallenges.get(state, 1).challenges.active[id].count

  defp used(state, creature_id),
    do: PlayerChallenges.activated(state, 1, creature_id, fn st, _ -> st end)

  # A cast that hit a unit of each of the kinds `hit`.
  defp cast(state, spell4_id, hit \\ []) do
    units = for {creature_id, guid} <- Enum.with_index(hit, 1), into: %{}, do: {guid, unit(creature_id)}
    state = %{state | zone_creatures: %{state.zone_creatures | creatures: units}}
    PlayerChallenges.cast(state, 1, spell4_id, Map.keys(units), fn st, _ -> st end)
  end

  defp unit(creature_id), do: %{entity: %{creature_id: creature_id}}

  # 521: the Wiggleroot Radish (33717) offers 37176 (lvl 1), then 38433 (lvl 2) and 38434 (lvl 3) as
  # Gardener's Grip (38432) stacks (prerequisites 12970, 12972).
  test "Everything's Coming Up Radishes counts every pull, not only the first spell" do
    state = running(521) |> cast(37_176) |> cast(38_433) |> cast(38_434)
    assert count(state, 521) == 3
  end

  test "a General challenge whose target is its pane, or a castable spell, counts as before" do
    # 1039 "Don't Drink the Juice": target and pane 8231 are a TargetGroup.
    assert count(used(running(1039), 53_766), 1039) == 1
    # 521 does not count a use of the radish itself, only the pulls.
    assert count(used(running(521), 33_717), 521) == 0
    # A generic activate spell other units have too (1817) is not one of 521's pulls.
    assert count(cast(running(521), 1817), 521) == 0
  end

  # 286 (reward pane 2694: the Lopp children 25364 and 25369), spell 31138. Retail: 0, 2, 4, 5, 7, 9
  # ... on successive throws.
  test "Snowball Fight counts each Lopp child a throw hits, and nothing for a miss" do
    two = running(286) |> cast(31_138, [25_364, 25_369])
    assert count(two, 286) == 2
    # Two children of one kind are two, and a unit of another kind is none.
    assert count(cast(two, 31_138, [25_364, 25_364, 25_366]), 286) == 4
    assert count(cast(two, 31_138, []), 286) == 2
    # Another spell that hits them is not a snowball.
    assert count(cast(two, 1817, [25_364]), 286) == 2
  end

  test "an Ability challenge that is not measured counts each cast, whatever it hits" do
    # 182 Exploding Icetails, spell 28780, one of its Icetails.
    assert count(cast(running(182), 28_780, [19_888, 19_888]), 182) == 1
  end
end
