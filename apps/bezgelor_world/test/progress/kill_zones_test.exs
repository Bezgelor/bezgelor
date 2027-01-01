defmodule BezgelorWorld.Progress.KillZonesTest do
  @moduledoc """
  Which reputations a kill pays, by the place it happens in (#2460): the records of
  `kill_reputation_zones.json` against every creature the server places, so no place where a kill
  can serve a settlement stops paying without a written reason.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Instances, Store}
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Progress.{KillZones, Reputation}
  alias BezgelorWorld.Zone.Creatures

  @exile 167
  @dominion 166
  @sides %{exile: @exile, dominion: @dominion}

  # The worlds of several zones, or of a zone the client names: a spawn without a zone of its own
  # there counts for the zone the killer stands in (`Zone.EventHooks.killed/4`).
  @zoned_worlds [22, 51, 1061]

  defp gains(faction, side, world_id, zone_id) do
    for {f, _, _} <- Reputation.kill_gains(faction, side, KillZones.factions(world_id, zone_id)),
        do: f
  end

  # Every `{world_id, world_zone_id, creature faction}` the server places: the open world as its
  # zones spawn it, and every creature an instance's data names.
  defp placed do
    worlds = Enum.uniq(Enum.map(Store.get_all_spawn_zones(), & &1.world_id) ++ [1658, 2997, 3335])

    open =
      for world_id <- worlds,
          {:ok, defs, _} <- [Creatures.world_spawn_defs(world_id)],
          d <- defs do
        {world_id, Map.get(d, :area_id) || 0,
         Map.get(d, :faction1) || CreatureProperties.faction(d.creature_id) || 0}
      end

    instances =
      for %{"world_id" => world_id} = doc when is_integer(world_id) <- Instances.all(),
          id <- creature_ids(doc) do
        {world_id, boss_zone(doc), CreatureProperties.faction(id) || 0}
      end

    Enum.uniq(open ++ instances)
  end

  # A world boss is fought in the open world: its data names its WorldZone, and that zone's parents.
  defp boss_zone(%{"kind" => "world_boss", "zone_ids" => [zone_id | _]}), do: zone_id
  defp boss_zone(_instance), do: 0

  # The creature ids anywhere in an instance's data: `creature_id: 1`, `{normal, veteran}` or a list.
  defp creature_ids(%{} = map) do
    Enum.flat_map(map, fn {key, value} ->
      if String.contains?(to_string(key), "creature"),
        do: integers(value) ++ creature_ids(value),
        else: creature_ids(value)
    end)
  end

  defp creature_ids(list) when is_list(list), do: Enum.flat_map(list, &creature_ids/1)
  defp creature_ids(_), do: []

  defp integers(id) when is_integer(id), do: [id]
  defp integers(list) when is_list(list), do: Enum.filter(list, &is_integer/1)
  defp integers(%{} = map), do: map |> Map.values() |> Enum.filter(&is_integer/1)
  defp integers(_), do: []

  # Does the place's record say why this side earns nothing there?
  defp reason?(%{without: without}, side), do: String.length(Map.get(without, side, "")) > 20
  defp reason?(nil, _side), do: false

  setup_all do
    # %{{place name | {:unlisted, world, zone}, side} => {served anywhere, paid here}}
    totals =
      for {world_id, zone_id, faction} <- placed(),
          zone_id > 0 or world_id not in @zoned_worlds,
          {side, player} <- @sides,
          served = Reputation.kill_factions(faction, player),
          served != [],
          reduce: %{} do
        acc ->
          place = KillZones.place(world_id, zone_id)
          key = {if(place, do: place.name, else: {:unlisted, world_id, zone_id}), side}
          paid = gains(faction, player, world_id, zone_id)

          Map.update(acc, key, {served, paid}, fn {s, p} ->
            {Enum.uniq(s ++ served), Enum.uniq(p ++ paid)}
          end)
      end

    {:ok, totals: totals, places: Map.new(Store.list_kill_reputation_places(), &{&1.name, &1})}
  end

  describe "every place whose creatures are a settlement's enemies" do
    test "is listed, and pays each side or says why not", %{totals: totals, places: places} do
      # (a guard against a test that sees no spawns)
      assert map_size(totals) > 60

      silent =
        for {{name, side}, {served, []}} <- totals,
            not reason?(places[name], side),
            do: {name, side, served}

      assert silent == [],
             "kills here serve #{inspect(silent)} and pay nothing, with no reason in kill_reputation_zones.json"
    end

    test "no reason is kept for a side that is paid, or has nothing to earn", %{
      totals: totals,
      places: places
    } do
      stale =
        for {name, %{without: without}} <- places,
            {side, _} <- without,
            not match?({[_ | _], []}, totals[{name, side}]),
            do: {name, side}

      assert stale == []
    end

    test "every faction a place lists is paid by one of its creatures", %{
      totals: totals,
      places: places
    } do
      unpaid =
        for {name, %{factions: [_ | _] = factions}} <- places,
            # (none of the Halon Ring's pirates is placed yet; its record says so, and the test above
            # fails when one is)
            name != "Halon Ring",
            paid =
              Enum.flat_map(Map.keys(@sides), fn side ->
                totals |> Map.get({name, side}, {[], []}) |> elem(1)
              end),
            missing = factions -- paid,
            missing != [],
            do: {name, missing}

      assert unpaid == []
    end
  end

  test "the factions of a zone are ones its own quests pay" do
    quest_factions =
      for quest <- Store.list(:quests),
          %{factions: [_ | _], world_zone_ids: [_ | _], name: name} <- [
            KillZones.place(nil, quest.worldZoneId)
          ],
          {:ok, info} <- [BezgelorWorld.Quest.Info.get(quest.id)],
          {faction, _} <- BezgelorWorld.Quest.Info.reward_reputations(info),
          reduce: %{} do
        acc -> Map.update(acc, name, MapSet.new([faction]), &MapSet.put(&1, faction))
      end

    for %{factions: [_ | _] = factions, world_zone_ids: [_ | _], name: name} <-
          Store.list_kill_reputation_places(),
        # (no quest's WorldZone lies in the Halon Ring)
        name != "Halon Ring" do
      assert MapSet.subset?(MapSet.new(factions), Map.get(quest_factions, name, MapSet.new())),
             "#{name}: #{inspect(factions)}"
    end
  end

  # The Exiles (903) and The Dominion (914) get their share from hand-ins only
  # (`Reputation.with_main_share/2`): a recorded kill of 2014 shows the settlement's line and none of theirs.
  test "no place's kills pay a main faction" do
    places = Store.list_kill_reputation_places()
    assert length(places) > 20
    assert for(%{name: name, factions: factions} <- places, f <- factions, f in [903, 914], do: {name, f}) == []
  end

  describe "a kill pays the zone it happens in" do
    # Dominion NPC (170): an enemy of OPERATION: Galeras (261) and The Whitevale Frontier (905)
    test "one creature faction pays each zone's own settlement, and nothing in a city" do
      assert Reputation.kill_factions(170, @exile) == [261, 905]
      assert gains(170, @exile, 51, 29) == [261]
      assert gains(170, @exile, 51, 137) == [905]
      # Thayd, Illium
      assert gains(170, @exile, 51, 122) == []
      assert gains(170, @exile, 22, 2191) == []
    end

    test "a sub-zone pays what its zone pays" do
      # 121 Eastern Galeras, 143 Central Whitevale
      assert gains(170, @exile, 51, 121) == [261]
      assert gains(170, @exile, 51, 143) == [905]
    end

    test "each side earns its own version of the settlement" do
      # The Strain (978) in Southern Grimvault; the Torine Sisterhood (1240) in Wilderrun
      assert gains(978, @exile, 1061, 2067) == [913]
      assert gains(978, @dominion, 1061, 2067) == [925]
      assert gains(1240, @exile, 22, 1402) == [907]
      assert gains(1240, @dominion, 22, 1402) == [920]
      # The Strain outside Grimvault pays nothing
      assert gains(978, @exile, 22, 1402) == []
    end

    test "Containment R-12 pays the Malgrave research reputation, the rest of Malgrave its settlements" do
      assert gains(1324, @exile, 1061, 2435) == [1282]
      assert gains(1324, @dominion, 1061, 2435) == [1285]
      # Dregs (1239)
      assert gains(1239, @exile, 1061, 1890) == [909]
      assert gains(1239, @dominion, 1061, 1890) == [922]
    end

    test "instances: their own reputation, or that of the zone they belong to" do
      # Redmoon Terror: The Bloodied, for both sides
      assert gains(1454, @exile, 3032, 0) == [1453]
      assert gains(1454, @dominion, 3032, nil) == [1453]
      # Stormtalon's Lair: the Pell (586) and OPERATION: Galeras
      assert gains(586, @exile, 382, 0) == [261]
      # Sanctuary of the Swordmaiden: the Strain is no enemy of a Wilderrun settlement
      assert gains(978, @exile, 1271, 0) == []
    end

    test "a place in no record pays nothing" do
      assert KillZones.factions(999_999, nil) == []
      assert KillZones.factions(nil, 0) == []
      assert KillZones.factions(51, 999_999) == []
    end
  end
end
