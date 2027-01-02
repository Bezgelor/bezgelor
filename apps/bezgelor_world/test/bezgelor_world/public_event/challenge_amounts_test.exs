defmodule BezgelorWorld.PublicEvent.ChallengeAmountsTest do
  @moduledoc "The experience, money and reputation of each medal of a challenge, against the chat and the floating lines of retail recordings."
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.PublicEvent.Rewards

  @dominion 166
  @exile 167

  # challenge => medal => {experience, copper}, as read; nil for a number that was not read. The recordings are named in
  # designed_challenge_levels.json. (The player of 439, 980 and 983 had 7 percent more experience, which is taken off here.)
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
    439 => %{1 => {nil, 1026}, 2 => {nil, 3080}, 3 => {1178, 12_321}},
    450 => %{1 => {30, 640}},
    473 => %{1 => {30, 704}},
    493 => %{1 => {30, 640}},
    520 => %{1 => {60, 105}, 2 => {120, 316}, 3 => {180, 1267}},
    525 => %{1 => {40, 181}, 2 => {80, nil}},
    531 => %{1 => {40, 121}},
    701 => %{1 => {200, 99}, 2 => {400, 297}, 3 => {600, 1190}},
    710 => %{1 => {0, 0}, 2 => {0, 0}, 3 => {0, 3}},
    979 => %{3 => {600, 18_750}},
    980 => %{1 => {392, 513}, 2 => {785, 1540}, 3 => {1178, 6160}},
    981 => %{3 => {600, 18_750}},
    983 => %{3 => {1178, 10_267}},
    1002 => %{1 => {20, 6}}
  }

  defp amounts(id, medal, level), do: Rewards.medal_amounts(Challenge.info(id), medal, level)

  test "every amount read from a recording comes out, whatever the player's level" do
    for {id, medals} <- @read, {medal, {xp, copper}} <- medals, level <- [1, 50] do
      {got_xp, got_copper} = amounts(id, medal, level)
      if xp, do: assert({id, medal, got_xp} == {id, medal, xp})
      if copper, do: assert({id, medal, got_copper} == {id, medal, copper})
    end
  end

  test "a medal pays its money, its reputation and its experience, and no item" do
    assert [{:medal_currency, 1, 105}, {:reputation, 533, 150}, {:reputation, 903, 12}, {:xp, 60, _}] =
             Rewards.for_medal(Challenge.info(520), 1, 50, @exile)

    assert [{:medal_currency, 1, 1267}, {:reputation, 533, 450}, {:reputation, 903, 36}, {:xp, 180, _}] =
             Rewards.for_medal(Challenge.info(520), 3, 50, @exile)

    assert [] = Rewards.for_medal(Challenge.info(710), 1, 50, @dominion)
  end

  # Bird Watching (980): "+150 Wilderrun Expedition Rep" and "+12 The Exiles Rep" at bronze, 300 and 24 at silver, 450 and 36 at
  # gold (https://www.youtube.com/watch?v=WDD2vA74cy4&t=3007); Licking Lolli-Lopps (531),
  # Snow's Fall (286) and Exploding Icetails (182) show the 150 of bronze, at challenge levels 11, 25 and 23; the rest
  # follows the rule.
  test "the reputation read from recordings comes out, whatever the level" do
    for {id, faction} <- [{980, 907}, {531, 533}, {286, 905}, {182, 905}], medal <- 1..3 do
      assert Rewards.medal_reputations(Challenge.info(id).zone_id, medal, @exile) ==
               [{faction, 150 * medal}, {903, 12 * medal}]
    end

    assert Rewards.medal_reputations(Challenge.info(980).zone_id, 1, @dominion) == [{920, 150}, {914, 12}]
  end

  test "a medal counts with the faction that the quests of its zone give, and with none where they give none" do
    # {zone, and each zone above it} => the quests there
    quests =
      for(quest <- Store.list(:quests), zone <- zone_and_parents(quest.worldZoneId), do: {zone, quest})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    for zone <- Enum.uniq(for %{id: id} <- Store.list(:challenges), do: Challenge.info(id).zone_id),
        {side, main} <- [{@exile, 903}, {@dominion, 914}] do
      here = zone |> zone_and_parents() |> Enum.find_value([], &if(length(quests[&1] || []) >= 15, do: quests[&1]))

      given =
        for quest <- here,
            faction <- Enum.uniq([quest.faction2IdRewardReputation00, quest.faction2IdRewardReputation01]),
            root(faction) in [main, 984],
            do: faction

      {faction, n} = given |> Enum.frequencies() |> Enum.max_by(&elem(&1, 1), fn -> {nil, 0} end)
      expected = if n > 0 and n >= 0.3 * length(here), do: [{faction, 150}], else: []
      assert {zone, side, Rewards.medal_reputations(zone, 1, side) -- [{main, 12}]} == {zone, side, expected}
    end

    # Star-Comm Control and the Guardians of the Grove stand under neither side: no share for the main faction.
    assert Rewards.medal_reputations(4197, 3, @dominion) == [{1290, 450}]
    assert Rewards.medal_reputations(2227, 3, @exile) == [{1323, 450}]
    for none <- [0, nil, 207, 122, 1630], do: assert(Rewards.medal_reputations(none, 3, @exile) == [])
    assert Rewards.medal_reputations(1402, 3, nil) == []
  end

  test "the factions name their source" do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/designed_medal_factions.json")
    rows = path |> File.read!() |> Jason.decode!() |> Map.fetch!("factions")

    for row <- rows do
      assert row["side"] in ["exile", "dominion"] and row["provenance"] in ["reference", "derived"]
      assert (row["basis"] =~ "https://") == (row["provenance"] == "reference")
      assert Challenge.medal_faction(row["zone_id"], if(row["side"] == "exile", do: @exile, else: @dominion)) == row["faction_id"]
    end

    assert rows == Enum.uniq_by(rows, &{&1["zone_id"], &1["side"]})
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
    assert Enum.at(bronze, 24) == 200 and Enum.at(bronze, 25) == 216 and Enum.at(bronze, 30) == 296
    assert Enum.at(bronze, 36) == 392 and Enum.at(bronze, 37) in 392..430
    assert List.last(bronze) == 717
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

  defp zone_and_parents(zone) do
    case Store.get(:zones, zone) do
      {:ok, %{parent_zone_id: parent}} -> [zone | zone_and_parents(parent)]
      :error -> []
    end
  end

  defp root(faction) do
    case Store.get_faction2(faction) do
      {:ok, %{faction2IdParent: parent}} when parent > 0 -> root(parent)
      _ -> faction
    end
  end
end
