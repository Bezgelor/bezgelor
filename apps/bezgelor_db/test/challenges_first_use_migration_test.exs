defmodule BezgelorDb.ChallengesFirstUseMigrationTest do
  @moduledoc """
  The migration that forgets the area unlocks of challenges the first use of a unit unlocks
  (priv/repo/migrations/20270101120000_forget_area_unlocks_of_first_use_challenges.exs).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Challenges

  @migration Path.expand(
               "../priv/repo/migrations/20270101120000_forget_area_unlocks_of_first_use_challenges.exs",
               __DIR__
             )

  defp sql do
    mod = BezgelorDb.Repo.Migrations.ForgetAreaUnlocksOfFirstUseChallenges
    unless Code.ensure_loaded?(mod), do: Code.require_file(@migration)
    mod.sql()
  end

  test "an unlocked record never run goes; one with anything on it, and another challenge's, stay" do
    {_account, character} = account_with_character()
    now = DateTime.utc_now()

    for {id, attrs} <- [
          {443, %{}},
          {328, %{completion_count: 1, best_tier: 1}},
          {315, %{failure_count: 1}},
          {554, %{reward_points: 1}},
          {687, %{last_completed_at: now}},
          {457, %{}}
        ],
        do: {:ok, _} = Challenges.upsert(character.id, id, Map.put(attrs, :unlocked_at, now))

    BezgelorDb.Repo.query!(sql())

    assert character.id |> Challenges.load() |> Map.keys() |> Enum.sort() == [
             315,
             328,
             457,
             554,
             687
           ]
  end
end
