defmodule BezgelorWorld.LiveEvents.WinterfestCityDecorationTest do
  @moduledoc """
  The capitals' Winterfest decoration from the contributor data of PR #408 (Quantica): for every
  creature id whose captured place count in a capital is higher than our file's, the captured
  places replace ours (`designed_live_event_spawns.json`, `events.winterfest.spawns`, provenance
  "reference"). Ids the contributor does not cover keep our placement. The map below is the
  contributor's count per {world, creature}, read from the PR's file (not in this repository).

  Round 2 decision (the lead's): every id above is one of the 12 dailies' units too. Their places
  replace the client-marker places of those dailies, and the replaced entries are listed in
  `docs/design/designed-values.md` ("City decoration from PR #408").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Zone.{Creatures, SpawnOverlap}

  @spawns Path.expand("../../../bezgelor_data/priv/data/designed_live_event_spawns.json", __DIR__)
  @basis "Contributed by Quantica (#408), from client data or retail packet captures; accepted on the contributor's account, values not checked by us"

  # {world, creature} => captured places (PR #408's live_event_spawns.json). The Package Recipients (67660, 67671,
  # 67674, 67676 in Thayd; 67677, 67867 to 67869 in Illium) and the Hesitant Customers (72519 to 72521; 72379, 72388,
  # 72389) are kept once per spot: the capture holds up to three skins of one NPC on one spot (retail shows one of
  # them), and two units on one spot draw two nameplates and two quest markers (the owner's test of 1.2.7, and a
  # player in Illium, #2946). The numbers below are the places that stay.
  @captured %{
    {22, 67677} => 18,
    {22, 67867} => 15,
    {22, 67868} => 7,
    {22, 67869} => 6,
    {22, 72197} => 7,
    {22, 72198} => 10,
    {22, 72231} => 14,
    {22, 72232} => 15,
    {22, 72233} => 8,
    {22, 72234} => 7,
    {22, 72248} => 26,
    {22, 72269} => 27,
    {22, 72379} => 13,
    {22, 72388} => 9,
    {22, 72389} => 6,
    {51, 67660} => 13,
    {51, 67671} => 3,
    {51, 67674} => 2,
    {51, 67676} => 4,
    {51, 72197} => 7,
    {51, 72198} => 10,
    {51, 72231} => 8,
    {51, 72232} => 6,
    {51, 72233} => 6,
    {51, 72234} => 9,
    {51, 72257} => 23,
    {51, 72283} => 35,
    {51, 72519} => 11,
    {51, 72520} => 8,
    {51, 72521} => 5
  }

  defp entries(world) do
    @spawns
    |> File.read!()
    |> Jason.decode!()
    |> get_in(["events", "winterfest", "spawns"])
    |> Enum.filter(&(&1["world_id"] == world))
  end

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  defp count(world, creature), do: Enum.count(entries(world), &(&1["creature_id"] == creature))

  describe "the captured places" do
    test "every captured id in a capital has exactly the contributor's number of places" do
      for {{world, creature}, places} <- @captured do
        assert count(world, creature) == places,
               "creature #{creature} in world #{world} has #{count(world, creature)} places, captured #{places}"
      end
    end

    test "no spot of a capital holds two copies of one NPC (two skins of the Package Recipient or the Hesitant Customer)" do
      stacked =
        for world <- [22, 51],
            places =
              for(
                entry <- entries(world),
                name = Creatures.variant_key(entry["creature_id"]),
                do: {name, entry}
              ),
            {{name, a}, i} <- Enum.with_index(places),
            {{^name, b}, j} <- Enum.with_index(places),
            i < j,
            dist(a["position"], b["position"]) <= SpawnOverlap.capture_radius(),
            do: {world, name, a["creature_id"], b["creature_id"], a["position"]}

      assert stacked == [],
             "two copies of one NPC on one spot: #{inspect(Enum.take(stacked, 5))}"
    end

    test "every captured place is a reference entry with the standard basis" do
      for {{world, creature}, _} <- @captured,
          entry <- entries(world),
          entry["creature_id"] == creature do
        assert entry["provenance"] == "reference"
        assert entry["basis"] == @basis
      end
    end

    test "a captured id that is placed nowhere in its capital fails" do
      for {{world, creature}, _} <- @captured do
        assert count(world, creature) > 0,
               "creature #{creature} is placed nowhere in world #{world}"
      end
    end

    test "the units are gated by winterfest: on in the world's spawn defs, off otherwise" do
      for {{world, creature}, _} <- @captured do
        LiveEvents.override("winterfest", :on)
        ids_on = LiveEvents.spawn_defs(world) |> Enum.map(& &1.creature_id)

        assert creature in ids_on,
               "creature #{creature} in world #{world} is not on while winterfest is on"

        LiveEvents.override("winterfest", :off)
        ids_off = LiveEvents.spawn_defs(world) |> Enum.map(& &1.creature_id)

        refute creature in ids_off,
               "creature #{creature} in world #{world} stands with winterfest off"
      end

      LiveEvents.override("winterfest", :auto)
    end

    test "each captured entry carries the source's display, factions and respawn (the fields designed spawns read)" do
      fixture =
        Path.expand("../fixtures/winterfest_captured_places.json", __DIR__)
        |> File.read!()
        |> Jason.decode!()
        |> Map.fetch!("spawns")

      by_place =
        Map.new(fixture, fn f -> {{f["world_id"], f["creature_id"], f["position"]}, f} end)

      captured_entries =
        for {{world, creature}, _} <- @captured,
            entry <- entries(world),
            entry["creature_id"] == creature,
            do: entry

      assert length(captured_entries) == 338
      assert map_size(by_place) == 407

      for entry <- captured_entries do
        key = {entry["world_id"], entry["creature_id"], entry["position"]}
        assert source = Map.get(by_place, key), "no captured place for #{inspect(key)}"

        for field <- ~w(display_info faction1 faction2 respawn_time_ms) do
          assert entry[field] == source[field],
                 "entry creature #{entry["creature_id"]} in world #{entry["world_id"]} at #{inspect(entry["position"])}: " <>
                   "#{field} is #{inspect(entry[field])}, the captured source has #{inspect(source[field])}"
        end
      end
    end

    @tag :zone_map
    test "each captured place stands in the area of the client's own map, the one its entry names" do
      for {{world, creature}, _} <- @captured,
          entry <- entries(world),
          entry["creature_id"] == creature do
        assert {:ok, area} = BezgelorData.ZoneMap.zone_at(world, List.to_tuple(entry["position"]))

        assert area == entry["area_id"],
               "creature #{creature} in world #{world} at #{inspect(entry["position"])} is in area #{area}, not #{entry["area_id"]}"
      end
    end

    @tag :terrain
    test "no captured place stands under the ground (the terrain files, or a client marker within 30 m)" do
      for {{world, creature}, _} <- @captured,
          entry <- entries(world),
          entry["creature_id"] == creature do
        [x, y, z] = entry["position"]

        assert height = BezgelorData.Terrain.height_at(world, x, z),
               "no terrain at #{inspect(entry["position"])}"

        rows =
          for row <- BezgelorData.Store.get_world_locations_for_world(world), do: row.position1

        assert y >= height - 1.0 or Enum.any?(rows, &(abs(&1 - y) <= 1.0)),
               "creature #{creature} in world #{world} at #{y} is under the ground #{height}"
      end
    end
  end
end
