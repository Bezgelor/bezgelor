defmodule BezgelorData.LootTest do
  @moduledoc """
  The generated loot tables (`priv/data/loot`, tools/loot/generate_loot_tables.py)
  as the server reads them: invariants every table must keep.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Loot

  # Classes (Class.tbl): Warrior 1, Engineer 2, Esper 3, Medic 4, Stalker 5, Spellslinger 7.
  @classes [1, 2, 3, 4, 5, 7]

  test "creature models resolve to families; the yeti family has yeti junk every few levels" do
    # Famished Boreal Snowstalker's model
    assert Loot.family_for_model(1410) == "yeti"
    assert Loot.family_for_model(1277) == "humanoid"
    assert Loot.family_for_model(nil) == nil

    yeti = Loot.family("yeti")
    assert yeti.body == "beast"
    assert Enum.all?(yeti.junk, &String.contains?(&1.name, "Yeti"))
    assert Enum.all?(yeti.junk, &(&1.q in [1, 2]))
    levels = yeti.junk |> Enum.map(& &1.pl) |> Enum.uniq() |> Enum.sort()
    # no gap of more than 5 power levels between 1 and 60
    assert levels |> Enum.chunk_every(2, 1, :discard) |> Enum.all?(fn [a, b] -> b - a <= 5 end)
  end

  test "every junk item and material is a real item of the right kind" do
    for {_key, f} <- Loot.families(), j <- f.junk do
      assert {:ok, item} = BezgelorData.get_item(j.id)
      assert item.category_id == 94
    end

    for kind <- ~w(leather pelt bone meat poultry bug_meat fish), m <- Loot.material_tiers(kind) do
      assert {:ok, item} = BezgelorData.get_item(m.id)
      assert item.family_id == 27
    end

    for s <- Loot.signs(), do: assert({:ok, %{category_id: 177}} = BezgelorData.get_item(s.id))
  end

  # Item2.flags 0x4000 is the client's Item:IsDeprecated() (a retired item). A tester report: the
  # first runecrafting system's Sign of Air (29604) and Sign of Logic (29600) dropped from
  # creatures of level 15 and above.
  test "no table drops a retired item; the signs are the seven current ones" do
    junk = for {_key, f} <- Loot.families(), j <- f.junk, do: j

    materials =
      for kind <- ~w(leather pelt bone meat poultry bug_meat fish),
          m <- Loot.material_tiers(kind),
          do: m

    retired =
      for item <- junk ++ materials ++ Loot.signs(),
          {:ok, %{flags: flags}} = BezgelorData.get_item(item.id),
          Bitwise.band(flags, 0x4000) != 0,
          do: item.id

    assert retired == []
    assert Loot.signs() |> Enum.map(& &1.id) |> Enum.sort() == Enum.to_list(78_089..78_095)
  end

  # Report 3257: the Skeech Eyeball and its like (29 white items of power level 1 and 2) take a bag slot a piece.
  # The Rowsdower Head (15452) does too, but archived retail pages list it as a drop.
  test "every junk item stacks but the Rowsdower Head" do
    family = for {_key, f} <- Loot.families(), j <- f.junk, do: j

    generic =
      Enum.flat_map(
        ~w(beast bird bug elemental humanoid mechanical plant strain),
        &Loot.generic_junk/1
      )

    assert length(family) > 400 and length(generic) > 100

    single =
      for j <- family ++ generic,
          {:ok, item} = BezgelorData.get_item(j.id),
          item.max_stack_count <= 1,
          do: j.id

    assert single == [15_452]
  end

  test "world-drop gear covers every class at every level band and quality 3-5" do
    for q <- 3..5, level <- [5, 10, 20, 30, 40, 50], class <- @classes do
      # the roller's band, widened once (Config gear_level_band 3, gear_widen 3)
      items = q |> Loot.gear(level - 6, level + 3) |> Enum.filter(&Loot.usable_by?(&1, class))
      assert items != [], "no quality #{q} gear for class #{class} at level #{level}"
    end
  end

  test "gear proficiency: a warrior can use heavy armor and greatswords only" do
    gear = Loot.gear(3, 10, 10)
    warrior = Enum.filter(gear, &Loot.usable_by?(&1, 1))
    assert Enum.all?(warrior, &(&1.category in [3, 8]))
    refute Enum.any?(Enum.filter(gear, &Loot.usable_by?(&1, 3)), &(&1.category in [3, 8]))
  end

  test "pinatas: most specific LootPinataInfo row wins; cash by denomination" do
    # Gnarled Yeti Claws: junk type 225 (Claw) -> "Trash - Claw" pinata
    {:ok, claws} = BezgelorData.get_item(7302)
    assert Loot.pinata_creature(claws) == 29_178
    # An unknown item: the generic white item pinata
    assert Loot.pinata_creature(%{id: 0}) == 17_512
    assert Loot.cash_pinata_creature(50) == 19_830
    assert Loot.cash_pinata_creature(500) == 19_828
    assert Loot.cash_pinata_creature(50_000) == 19_829
    assert Loot.cash_pinata_creature(5_000_000) == 19_831
  end

  test "every hub resource item is either a drop in its hubs' world, unplaced, or listed only for unspawned creatures" do
    hubs = BezgelorData.Paths.rows(:settler_hub)
    items = BezgelorData.Loot.path_resource_items()
    unplaced = BezgelorData.Loot.path_resources_unplaced()

    resources =
      hubs
      |> Enum.flat_map(fn hub ->
        for k <- 0..2, id = Map.get(hub, :"item2IdResource0#{k}") || 0, id != 0, do: {id, hub}
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    assert map_size(resources) == 27

    # A zone's world is its own or an ancestor's: WorldLocation2 rows carry both
    # worldZoneId and worldId.
    zone_worlds = fn zone_id ->
      Stream.iterate(zone_id, &zone_parent/1)
      |> Enum.take_while(&(&1 not in [nil, 0]))
      |> Enum.flat_map(fn z ->
        Enum.map(BezgelorData.Store.get_world_locations_for_zone(z), & &1.worldId)
      end)
      |> MapSet.new()
    end

    # The worlds each Creature2 id stands in (creature_spawns.json).
    creature_worlds =
      for zone <- BezgelorData.Store.list(:creature_spawns),
          spawn <- zone.creature_spawns,
          reduce: %{} do
        acc ->
          Map.update(
            acc,
            spawn.creature_id,
            MapSet.new([zone.world_id]),
            &MapSet.put(&1, zone.world_id)
          )
      end

    classify = fn id, rows ->
      hub_worlds =
        rows
        |> Enum.map(& &1.worldZoneId)
        |> Enum.reduce(MapSet.new(), &MapSet.union(&2, zone_worlds.(&1)))

      sources =
        items |> Map.get(id, %{}) |> Map.get(:sources, [])

      source_worlds =
        Enum.reduce(
          sources,
          MapSet.new(),
          &MapSet.union(&2, Map.get(creature_worlds, &1, MapSet.new()))
        )

      cond do
        MapSet.size(MapSet.intersection(hub_worlds, source_worlds)) > 0 ->
          :in_hub_world

        id in unplaced ->
          :no_archive_page

        sources != [] and
            Enum.all?(sources, &(Map.get(creature_worlds, &1, MapSet.new()) == MapSet.new())) ->
          :sources_unspawned

        true ->
          :gap
      end
    end

    by_kind = Enum.group_by(resources, fn {id, rows} -> classify.(id, rows) end, &elem(&1, 0))

    # The archive attests 11 items in a world their hubs stand in.
    assert Enum.sort(by_kind[:in_hub_world]) ==
             Enum.sort([
               14_400,
               14_401,
               14_402,
               14_403,
               14_404,
               14_407,
               14_409,
               14_410,
               14_411,
               14_421,
               14_423
             ])

    # The archive has no page for these: the generator reports them as unplaced, and the
    # designed resource nodes remain their only source. 6894/6895/12834 are the hub 4/5
    # resources; the rest belong to Farside, Wilderrun, Arcterra and the Halon Ring hubs.
    assert Enum.sort(by_kind[:no_archive_page]) ==
             Enum.sort([
               6_894,
               6_895,
               12_834,
               14_122,
               14_412,
               14_413,
               14_414,
               14_420,
               47_967,
               74_275
             ])

    # Pages list these three, but none of their creatures has a world-data spawn (the
    # Darkspur Commando, 49213/69273, stands nowhere in creature_spawns.json). Three more come from the
    # Squirg Burrow (30053), which only its Soldier holdouts put into the world.
    assert Enum.sort(by_kind[:sources_unspawned]) == [14_406, 14_415, 14_417, 14_418, 14_419, 14_422]

    # Nothing else: every remaining hub item is one of the three cases above.
    assert by_kind[:gap] == nil

    # The Everstar Grove hubs 153-155 build with 14400, and Elderoot Deathcap drops it.
    assert Enum.any?(resources[14_400], &(&1.id in [153, 154, 155]))
    assert 36_173 in items[14_400].sources
  end

  defp zone_parent(zone_id) do
    case BezgelorData.Store.get(:zones, zone_id) do
      {:ok, zone} -> Map.get(zone, :parent_zone_id)
      :error -> nil
    end
  end

  test "the generator's meta records its sources" do
    meta = Loot.meta()
    assert meta["generator"] == "tools/loot/generate_loot_tables.py"
    assert Map.has_key?(meta["sources"], "Item2")
    assert meta["counts"]["gear"] > 10_000
  end
end
