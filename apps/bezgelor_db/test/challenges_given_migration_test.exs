defmodule BezgelorDb.ChallengesGivenMigrationTest do
  @moduledoc """
  The migration that forgets the area unlocks of challenges a unit gives
  (priv/repo/migrations/20261225120000_forget_area_unlocks_of_given_challenges.exs).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Challenges

  @migration Path.expand(
               "../priv/repo/migrations/20261225120000_forget_area_unlocks_of_given_challenges.exs",
               __DIR__
             )

  defp sql do
    mod = BezgelorDb.Repo.Migrations.ForgetAreaUnlocksOfGivenChallenges
    unless Code.ensure_loaded?(mod), do: Code.require_file(@migration)
    mod.sql()
  end

  test "an unlocked record never run goes; one with anything on it, and another challenge's, stay" do
    {_account, character} = account_with_character()
    now = DateTime.utc_now()

    for {id, attrs} <- [
          {208, %{}},
          {63, %{completion_count: 1, best_tier: 1}},
          {522, %{failure_count: 1}},
          {557, %{reward_points: 1}},
          {689, %{last_tier: 1}},
          {1088, %{last_completed_at: now}},
          {457, %{}}
        ],
        do: {:ok, _} = Challenges.upsert(character.id, id, Map.put(attrs, :unlocked_at, now))

    BezgelorDb.Repo.query!(sql())

    assert character.id |> Challenges.load() |> Map.keys() |> Enum.sort() == [
             63,
             457,
             522,
             557,
             689,
             1088
           ]
  end
end
