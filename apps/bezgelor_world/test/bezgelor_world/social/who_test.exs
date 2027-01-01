defmodule BezgelorWorld.Social.WhoTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Social.{RateLimit, Who}

  defp record(id, attrs) do
    Map.merge(
      %{
        character_id: id,
        name: "Player#{id}",
        level: 10,
        race: 1,
        class: 1,
        sex: 0,
        faction: 167,
        path: 0,
        world_zone_id: 647,
        presence: 0,
        guild_name: ""
      },
      Map.new(attrs)
    )
  end

  defp online do
    [
    record(1, name: "Alpha", level: 5, class: 1, race: 1, path: 0, world_zone_id: 647),
    record(2, name: "Alphonse", level: 15, class: 4, race: 4, path: 2, world_zone_id: 1000),
    record(3, name: "Beta", level: 25, class: 3, race: 3, path: 3, world_zone_id: 647, guild_name: "The Guild"),
    record(4, name: "Gamma", level: 50, class: 7, race: 16, path: 1, faction: 166, world_zone_id: 2000),
    record(5, name: "Hidden", level: 10, presence: 3)
    ]
  end

  defp ask(parameters, group_counts \\ [], asker \\ hd(online())) do
    # a fresh asker id each time so the rate limit never interferes
    asker = %{asker | character_id: System.unique_integer([:positive])}
    response = Who.query(asker, %{parameters: parameters, group_counts: group_counts}, online())
    {response.result, Enum.map(response.players, & &1.name)}
  end

  describe "parameters" do
    test "name contains the text, ignoring case" do
      assert {0, ["Alpha", "Alphonse"]} = ask([{:player, "alph"}])
      assert {0, ["Beta"]} = ask([{:player, "BETA"}])
    end

    test "level range: minimum inclusive, maximum exclusive (as NexusForever)" do
      assert {0, ["Alpha", "Alphonse"]} = ask([{:level, 5, 25}])
      assert {0, ["Alpha", "Alphonse", "Beta"]} = ask([{:level, 1, 26}])
    end

    test "race, class, path, faction, zone" do
      assert {0, ["Alphonse"]} = ask([{:race, 4}])
      assert {0, ["Beta"]} = ask([{:class, 3}])
      assert {0, ["Alphonse"]} = ask([{:path, 2}])
      assert {0, ["Gamma"]} = ask([{:faction, 166}])
      assert {0, ["Alpha", "Beta"]} = ask([{:zone, 647}])
    end

    test "guild" do
      assert {0, ["Beta"]} = ask([{:guild, "guild"}])
    end

    test "combo: the first of race, path, class, zone, else the name" do
      none = %{text: "", race: 0, path: 4, class: 0, zone: 0, zone2: 0}
      assert {0, ["Alphonse"]} = ask([{:combo, %{none | race: 4}}])
      assert {0, ["Beta"]} = ask([{:combo, %{none | path: 3}}])
      assert {0, ["Gamma"]} = ask([{:combo, %{none | class: 7}}])
      assert {0, ["Alpha", "Beta"]} = ask([{:combo, %{none | zone: 647}}])
      assert {0, ["Beta"]} = ask([{:combo, %{none | text: "bet"}}])
      # path 0 (Soldier) is a real path; only 4 means "none"
      assert {0, ["Alpha"]} = ask([{:combo, %{none | path: 0}}])
    end

    test "combo: Cassian finds the Dominion's Humans, whom the client has no race for" do
      none = %{text: "", race: 0, path: 4, class: 0, zone: 0, zone2: 0}

      online = [
        record(1, name: "Exile", race: 1, faction: 167),
        record(2, name: "Lowborn", race: 1, faction: 166),
        record(3, name: "Draken", race: 5, faction: 166),
        record(4, name: "Cassiana", race: 4, faction: 167)
      ]

      names = fn text ->
        asker = %{hd(online) | character_id: System.unique_integer([:positive])}
        request = %{parameters: [{:combo, %{none | text: text}}], group_counts: []}
        Enum.map(Who.query(asker, request, online).players, & &1.name)
      end

      assert names.("Cassian") == ["Lowborn", "Cassiana"]
      assert names.("cassians") == ["Lowborn"]
      assert names.("cass") == ["Cassiana"]
    end
  end

  describe "groups" do
    test "parameters of a group are ANDed" do
      assert {0, ["Alpha"]} = ask([{:zone, 647}, {:level, 1, 10}], [])
      assert {0, []} = ask([{:zone, 1000}, {:level, 1, 10}], [])
    end

    test "groups are ORed" do
      # group counts are where the next group starts: [zone 647 | race 4]
      assert {0, ["Alpha", "Alphonse", "Beta"]} = ask([{:zone, 647}, {:race, 4}], [1])
    end

    test "group splitting" do
      asker = hd(online())
      assert [[{:a}], [{:b}, {:c}]] = Who.groups(%{parameters: [{:a}, {:b}, {:c}], group_counts: [1]}, asker)

      assert [[{:a}], [{:b}], [{:c}]] =
               Who.groups(%{parameters: [{:a}, {:b}, {:c}], group_counts: [1, 2]}, asker)
    end

    test "no parameters means my zone" do
      assert {0, ["Alpha", "Beta"]} = ask([])
    end
  end

  describe "the answer" do
    test "players who made themselves invisible aren't listed" do
      {_, names} = ask([{:level, 1, 100}])
      refute "Hidden" in names
    end

    test "the response carries what the client shows" do
      asker = %{hd(online()) | character_id: 777}
      response = Who.query(asker, %{parameters: [{:player, "Beta"}], group_counts: []}, online())

      assert [%{name: "Beta", realm: "", level: 25, race: 3, class: 3, sex: 0, faction: 167, path: 3, zone: 647}] =
               response.players
    end

    test "a long answer is cut at 50 and marked partial" do
      many = for id <- 1..60, do: record(id, name: "Many#{id}")
      asker = %{hd(many) | character_id: 888}
      response = Who.query(asker, %{parameters: [{:level, 1, 100}], group_counts: []}, many)
      assert length(response.players) == 50
      assert response.result == 1
    end

    test "asking too often is under cooldown" do
      asker = %{hd(online()) | character_id: System.unique_integer([:positive])}
      request = %{parameters: [{:player, "Alpha"}], group_counts: []}
      for _ <- 1..10, do: assert(%{result: 0} = Who.query(asker, request, online()))
      assert %{result: 2, players: []} = Who.query(asker, request, online())
    end
  end

  describe "RateLimit" do
    test "a window allows its limit and then resets" do
      key = {:test, System.unique_integer()}
      for _ <- 1..3, do: assert(RateLimit.allow?(key, {3, 10}, 1_000))
      refute RateLimit.allow?(key, {3, 10}, 2_000)
      refute RateLimit.allow?(key, {3, 10}, 5_000)
      assert RateLimit.allow?(key, {3, 10}, 12_000)
      RateLimit.reset(key)
      assert RateLimit.allow?(key, {1, 10}, 12_100)
    end
  end
end
