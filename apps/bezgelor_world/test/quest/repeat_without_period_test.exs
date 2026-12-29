defmodule BezgelorWorld.Quest.RepeatWithoutPeriodTest do
  @moduledoc """
  A repeatable quest with a reward and no period needs a decision before its giver is placed.

  A quest with Quest2 flag 0x20 is repeatable, also without a repeat period (`Info.take_again?/1`). Most of those are left over from the game's development and have no giver in the
  world. When a new spawn gives one of them its giver, this test fails: decide how often the quest may be
  taken, write it down in docs/design/designed-values.md, and list the quest in `@decided`.

  Not covered: a giver that only a script or an instance document places, and a quest an item starts.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, Relations}

  # Quests somebody decided on: %{quest id => the decision}.
  @decided %{}

  # Placed today, and without a reward: "Mining Opportunity" ("Loftite" Pike in Algoroc) and the three
  # scrap quests of creature 29830.
  @placed_without_reward [5284, 6565, 6569, 6570]

  test "no giver in the world offers a rewarded repeatable quest without a period undecided" do
    placed = placed_creatures()

    offered =
      for %{id: id} <- Store.list(:quests),
          {:ok, info} <- [Info.get(id)],
          Info.retakeable?(info) and Info.repeat_period(info) == 0,
          Enum.any?(Relations.givers(id), &MapSet.member?(placed, &1)),
          do: info

    assert @placed_without_reward -- Enum.map(offered, & &1.id) == []

    undecided =
      for info <- offered, rewarded?(info), info.id not in Map.keys(@decided), do: info.id

    assert undecided == []
  end

  defp rewarded?(info) do
    Info.reward_experience(info) > 0 or Info.reward_money(info) > 0 or info.rewards != %{} or
      Info.reward_reputations(info) != []
  end

  # Every creature a spawn file stands somewhere: the captured ones, and ours of `designed_*spawns.json`.
  defp placed_creatures do
    captured =
      for zone <- Store.get_all_spawn_zones(),
          spawn <- zone.creature_spawns,
          do: spawn.creature_id

    designed =
      :bezgelor_data
      |> Application.app_dir("priv/data/designed_*spawns.json")
      |> Path.wildcard()
      |> Enum.flat_map(&(&1 |> File.read!() |> Jason.decode!() |> creature_ids()))

    assert designed != []
    MapSet.new(captured ++ designed)
  end

  defp creature_ids(%{"creature_id" => id}), do: [id]
  defp creature_ids(%{} = map), do: map |> Map.values() |> Enum.flat_map(&creature_ids/1)
  defp creature_ids(list) when is_list(list), do: Enum.flat_map(list, &creature_ids/1)
  defp creature_ids(_), do: []
end
