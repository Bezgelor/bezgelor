defmodule BezgelorWorld.PublicEvent.ChallengeAmountsTest do
  @moduledoc "The experience and money of each medal of a challenge, against the chat of retail recordings."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.PublicEvent.Rewards

  # challenge => medal => {experience, copper}, as read; nil for a number that was not read. The recordings are named in
  # designed_challenge_levels.json.
  @read %{
    50 => %{1 => {130, 275}, 2 => {260, 826}, 3 => {390, 3307}},
    105 => %{1 => {20, 250}},
    107 => %{1 => {20, 250}},
    117 => %{1 => {30, 640}},
    119 => %{2 => {120, 95}},
    154 => %{1 => {70, 56}, 2 => {140, 168}, 3 => {210, 675}},
    172 => %{1 => {70, 112}, 2 => {140, 337}},
    182 => %{1 => {200, 264}, 2 => {400, 793}},
    185 => %{1 => {130, 165}, 2 => {260, 496}, 3 => {390, 1984}},
    211 => %{1 => {200, 198}},
    213 => %{1 => {200, 198}},
    263 => %{2 => {400, nil}, 3 => {600, 2812}},
    286 => %{1 => {200, 234}, 2 => {400, 703}, 3 => {600, 2812}},
    450 => %{1 => {30, 640}},
    473 => %{1 => {30, 704}},
    493 => %{1 => {30, 640}},
    520 => %{1 => {60, 105}, 2 => {120, 316}, 3 => {180, 1267}},
    525 => %{1 => {40, 181}, 2 => {80, nil}},
    531 => %{1 => {40, 121}},
    701 => %{1 => {200, 99}, 2 => {400, 297}, 3 => {600, 1190}},
    710 => %{1 => {0, 0}, 2 => {0, 0}, 3 => {0, 3}},
    1002 => %{1 => {20, 6}}
  }

  defp amounts(id, medal, level), do: Rewards.medal_amounts(Challenge.info(id), medal, level)

  test "every amount read from a recording comes out, whatever the player's level" do
    for {id, medals} <- @read, {medal, {xp, copper}} <- medals, level <- [1, 50] do
      {got_xp, got_copper} = amounts(id, medal, level)
      assert {id, medal, got_xp} == {id, medal, xp}
      if copper, do: assert({id, medal, got_copper} == {id, medal, copper})
    end
  end

  test "a medal pays its money, then its experience, and no item" do
    assert [{:medal_currency, 1, 105}, {:xp, 60, _}] = Rewards.for_medal(Challenge.info(520), 1, 50)
    assert [{:medal_currency, 1, 1267}, {:xp, 180, _}] = Rewards.for_medal(Challenge.info(520), 3, 50)
    assert [] = Rewards.for_medal(Challenge.info(710), 1, 50)
  end

  test "the medals of a run pay the same money together, however many they are" do
    minute = fn n -> %{id: 0, tiers: Enum.to_list(1..n)} end
    sums = for n <- 1..3, do: Enum.sum(for medal <- 1..n, do: elem(Rewards.medal_amounts(minute.(n), medal, 20), 1))
    assert [sum, sum, sum] = sums
  end

  test "a challenge with no level of its own pays by the player's, and the experience never falls with the level" do
    housing = 27
    assert Challenge.level(housing) == nil
    bronze = for level <- 1..50, do: elem(amounts(housing, 1, level), 0)
    assert bronze == Enum.sort(bronze)
    assert Enum.at(bronze, 24) == 200 and Enum.at(bronze, 25) in 200..230
    assert List.last(bronze) == 800
  end

  test "the levels name their source, and the recorded ones are marked as such" do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/designed_challenge_levels.json")
    rows = path |> File.read!() |> Jason.decode!() |> Map.fetch!("challenges")
    assert length(Enum.uniq_by(rows, & &1["id"])) == length(rows)

    for row <- rows do
      assert Challenge.info(row["id"]), "#{row["id"]} is no challenge"
      assert row["level"] in 1..50
      assert row["provenance"] in ~w(reference derived guess)
      assert (row["provenance"] == "reference") == (row["basis"] =~ "youtube.com")
    end

    recorded = for %{"provenance" => "reference", "id" => id} <- rows, do: id
    # (532's recording is of a shorter time limit than the one known here.)
    assert Enum.sort(recorded) == Enum.sort([532 | Map.keys(@read)])
  end
end
