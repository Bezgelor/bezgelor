defmodule BezgelorData.DungeonLootTest do
  @moduledoc """
  The items of each veteran dungeon and of each of its bosses. The bosses are checked against the instance files, and which
  item is whose against its name and the players' spreadsheet (docs/design/designed-values.md, "Loot").
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{DungeonLoot, ExpeditionLoot, Instances, ScaledItems, Store}

  @classes [1, 2, 3, 4, 5, 7]
  @weapon 2

  @stormtalons_lair 382
  @kel_voreth 1336
  @skullcano 1263
  @sanctuary 1271
  @academy 3173
  @ultimate 2980
  @coldblood 3522
  @built [@stormtalons_lair, @kel_voreth, @skullcano, @sanctuary, @academy, @ultimate]
  @worlds [@coldblood | @built]

  # {world, last boss}
  @last [
    {@stormtalons_lair, 33_406},
    {@kel_voreth, 32_533},
    {@skullcano, 24_895},
    {@sanctuary, 28_736},
    {@academy, 71_226},
    {@ultimate, 61_417},
    {@coldblood, 75_459}
  ]

  # In the instance file, but gives nothing of its own: the Incinerator and the Grimvoid Brawler.
  @without [62_902, 61_822]

  defp ids(items), do: Enum.map(items, & &1.id)

  # The bosses of a world's instance file: the veteran creature, or the only one there is.
  defp in_file(world) do
    doc = Instances.for_world(world)

    spawns =
      for %{"creature_id" => c, "role" => role} <- doc["spawns"],
          role in ["boss", "miniboss"],
          do: c["veteran"] || c["normal"]

    encounters =
      for {id, _} <- Instances.encounter_creatures(doc), veteran?(doc, id), do: id

    Enum.uniq(spawns ++ encounters)
  end

  defp veteran?(doc, id) do
    normal =
      for %{"creature_id" => %{"normal" => n, "veteran" => v}} <-
            (doc["spawns"] || []) ++ (doc["encounters"] || []),
          v not in [nil, n],
          do: n

    id not in normal
  end

  test "every dungeon has items, all with a level of their own, and shares none with another or an expedition" do
    assert Enum.sort(DungeonLoot.worlds()) == Enum.sort(@worlds)
    all = Enum.flat_map(@worlds, &ids(DungeonLoot.items(&1)))
    assert all == Enum.uniq(all)
    expeditions = Enum.flat_map(ExpeditionLoot.worlds(), &ids(ExpeditionLoot.items(&1)))
    assert all -- expeditions == all

    for world <- @worlds do
      assert DungeonLoot.items(world) != [], "world #{world}"
      assert Enum.all?(DungeonLoot.items(world), &ScaledItems.scalable?/1), "world #{world}"
    end
  end

  test "each Protogames item belongs to one of the two dungeons" do
    both = ids(DungeonLoot.items(@academy)) ++ ids(DungeonLoot.items(@ultimate))

    for %{id: id} = item <- Store.list_referencing(:items, :item_source_id),
        item.item_source_id == 94 and ScaledItems.scalable?(item),
        do: assert(id in both, "item #{id}")
  end

  test "each listed shield and accessory is there" do
    # Tank Implant 8, Impact Disruptor A-21, Ablative Energy Heat Shield, Immolation Grid
    for {world, id} <- [
          {@ultimate, 91_954},
          {@coldblood, 91_751},
          {@kel_voreth, 91_743},
          {@sanctuary, 91_740}
        ],
        do: assert(id in ids(DungeonLoot.items(world)), "item #{id}")

    for world <- @worlds,
        do:
          assert(
            Enum.count(DungeonLoot.items(world), &(&1.family_id == 15)) >= 6,
            "world #{world}"
          )
  end

  test "each item is one boss's, those of the whole dungeon aside" do
    for world <- @worlds do
      whole = DungeonLoot.items(world)

      given =
        for boss <- DungeonLoot.bosses(world),
            share = DungeonLoot.share(world, boss),
            share != whole,
            do: ids(share)

      # (Invulnotron and Super-Invulnotron give the same ones, as do the three sisters)
      given = given |> Enum.uniq() |> List.flatten()
      assert Enum.sort(given) == ids(whole), "world #{world}"
    end
  end

  test "each dungeon has one weapon for every class, all with its last boss" do
    for {world, last} <- @last do
      weapons = Enum.filter(DungeonLoot.items(world), &(&1.family_id == @weapon))
      assert length(weapons) == 6, "world #{world}"
      assert weapons -- DungeonLoot.share(world, last) == [], "world #{world}"

      for class <- @classes do
        mine = Enum.filter(DungeonLoot.items_for(world, last, class), &(&1.family_id == @weapon))
        assert length(mine) == 1, "world #{world}, class #{class}: #{inspect(ids(mine))}"
      end
    end
  end

  test "the bosses are those of the instance files" do
    for world <- @built do
      assert Enum.sort(DungeonLoot.bosses(world)) == Enum.sort(in_file(world) -- @without),
             "world #{world}"
    end
  end

  test "Coldblood Citadel's bosses are the client's creatures of those names" do
    for {id, name} <- [
          {75_459, "Harizog"},
          {75_472, "Golag"},
          {75_473, "Katla"},
          {75_474, "Ulfrid"},
          {75_508, "Hailstone"},
          {75_509, "Kherax"}
        ] do
      assert id in DungeonLoot.bosses(@coldblood)
      assert BezgelorData.Names.name(:creature, id) =~ name
    end
  end

  test "every boss has something of its own for every class" do
    for world <- @worlds, boss <- DungeonLoot.bosses(world), class <- @classes do
      share = ids(DungeonLoot.share(world, boss))
      items = ids(DungeonLoot.items_for(world, boss, class))
      assert items != [], "boss #{boss}, class #{class}"
      assert items -- share == [], "boss #{boss}, class #{class}"
    end
  end

  test "an item is the boss's its name says" do
    for {world, boss, item} <- [
          # Invoker's Goggles, Windblown Sneakers, Deflector of the Overseer
          {@stormtalons_lair, 33_405, 91_446},
          {@stormtalons_lair, 32_703, 91_468},
          {@stormtalons_lair, 33_362, 91_745},
          # Prisoner's Blast Shield, Ablative Energy Heat Shield (seen on Trogun in a recording)
          {@kel_voreth, 32_539, 91_627},
          {@kel_voreth, 32_533, 91_743},
          # Tugga's Stew Thermometer
          {@skullcano, 24_898, 91_765},
          # Life-Weaver's Multitool, Contaminated Crossguard, Immolation Grid, Biophage Immolator
          {@sanctuary, 28_775, 91_771},
          {@sanctuary, 28_720, 91_942},
          {@sanctuary, 29_255, 91_740},
          {@sanctuary, 28_736, 91_939},
          # Slighty-Chewed Goggles; Soda-Stained Slacks, Viscous Vanguards, Certified Accountant's Sabatons
          {@academy, 71_226, 91_448},
          {@ultimate, 61_463, 91_439},
          {@ultimate, 61_468, 91_888},
          {@ultimate, 61_417, 91_575},
          # Soulfrost Emitter, Soulrot Detector, Hailstone Cuirass
          {@coldblood, 75_459, 91_941},
          {@coldblood, 75_509, 91_944},
          {@coldblood, 75_508, 91_605}
        ],
        do: assert(item in ids(DungeonLoot.share(world, boss)), "item #{item}")
  end

  # Read off the loot windows of recordings of the original game (docs/design/designed-values.md, "Loot"): the items the
  # players of the group got as the boss died. Those the group rolled for are left out.
  test "each boss gives what recordings of the original game show it giving" do
    for {world, boss, items} <- [
          # Blade-Wind, Aethros, Breeze-Binder, Stormtalon
          {@stormtalons_lair, 33_405, [91_446, 91_526, 91_622, 91_667]},
          {@stormtalons_lair, 32_703, [91_472, 91_754]},
          {@stormtalons_lair, 34_711, [91_429, 91_510, 91_550, 91_657, 91_781, 91_787]},
          {@stormtalons_lair, 33_406, [91_697, 91_786, 91_826]},
          # Grond, Gurka, Drokk, Trogun
          {@kel_voreth, 32_535, [91_433, 91_534, 91_804, 91_825]},
          {@kel_voreth, 33_050, [91_422, 91_432, 91_539, 91_585, 91_748, 91_755, 91_789]},
          {@kel_voreth, 32_539, [91_449, 91_538, 91_758]},
          {@kel_voreth, 32_533, [91_444, 91_743, 91_818]},
          # Thunderfoot, Bosun Octog, Mordechai Redmoon
          {@skullcano, 24_893, [91_494, 91_815]},
          {@skullcano, 24_894, [91_741]},
          {@skullcano, 24_895, [91_679, 91_776]},
          # Flame-Crazed Demon, Rayna, Deathbringer, Lifeweaver Guardian, Ondu
          {@sanctuary, 29_255, [91_486, 91_824]},
          {@sanctuary, 28_732, [91_509, 91_801, 91_965]},
          {@sanctuary, 28_996, [91_431, 91_766]},
          {@sanctuary, 28_775, [91_452, 91_518]},
          {@sanctuary, 28_720, [91_841, 91_853, 91_937]},
          # Bev-O-Rage, Slimy Feast, Hut-Hut
          {@ultimate, 61_463, [91_767, 91_870, 91_879]},
          {@ultimate, 61_468, [91_895, 91_949, 91_951]},
          {@ultimate, 61_417, [91_898, 91_851]},
          # Hailstone Gatecrasher, Kherax, the sisters, Harizog
          {@coldblood, 75_508, [91_835, 91_844, 91_874, 91_878, 91_890, 91_950]},
          {@coldblood, 75_509, [91_840, 91_863, 91_885, 91_897]},
          {@coldblood, 75_472, [91_443, 91_849, 91_872]},
          {@coldblood, 75_459, [91_464, 91_686, 91_751, 91_921, 91_941]}
        ] do
      assert items -- ids(DungeonLoot.share(world, boss)) == [], "boss #{boss}"
    end
  end

  # docs/dungeons/veteran-boss-loot.md is written by hand: a heading for each boss, its creature ids in brackets, and a row
  # for each item. A heading without rows is of bosses that give any item of the dungeon.
  test "the page of who gives what says what the lists say" do
    page = File.read!(Path.expand("../../../docs/dungeons/veteran-boss-loot.md", __DIR__))

    listed =
      for section <- page |> String.split("\n### ") |> tl(),
          [heading | rows] = String.split(section, "\n"),
          [_, bosses] = Regex.run(~r/\(([\d, ]+)\)$/, heading),
          boss <- String.split(bosses, ", "),
          into: %{} do
        items = for row <- rows, [_, id] <- [Regex.run(~r/^\| (\d+) \|/, row)], do: id
        {String.to_integer(boss), Enum.map(items, &String.to_integer/1)}
      end

    bosses = for world <- @worlds, boss <- DungeonLoot.bosses(world), do: {world, boss}
    assert Enum.sort(Map.keys(listed)) == bosses |> Enum.map(&elem(&1, 1)) |> Enum.sort()

    for {world, boss} <- bosses do
      expected = if listed[boss] == [], do: ids(DungeonLoot.items(world)), else: listed[boss]

      assert Enum.sort(expected) == Enum.sort(ids(DungeonLoot.share(world, boss))),
             "boss #{boss} of world #{world}"
    end
  end

  # The client's own names, creature against item. A word two bosses of a dungeon share (Moldwood) tells nothing.
  test "an item named after a boss is that boss's" do
    checked =
      for world <- @worlds,
          words =
            Map.new(
              DungeonLoot.bosses(world),
              &{&1, words(BezgelorData.Names.name(:creature, &1))}
            ),
          {boss, mine} <- words,
          others = words |> Map.delete(boss) |> Map.values() |> List.flatten(),
          word <- mine -- others,
          item <- DungeonLoot.items(world),
          word in words(BezgelorData.Names.name(:item, item.id)) do
        assert item.id in ids(DungeonLoot.share(world, boss)), "#{word}: item #{item.id}"
        item.id
      end

    assert length(Enum.uniq(checked)) > 100
  end

  defp words(name) do
    for word <- String.split(name || "", " "),
        word = String.replace_suffix(word, "'s", ""),
        String.length(word) > 4,
        do: word
  end

  test "a boss no name fits gives the whole dungeon's" do
    # Gromka, Bubbles
    for {world, boss} <- [{@academy, 71_319}, {@ultimate, 62_010}],
        do: assert(DungeonLoot.share(world, boss) == DungeonLoot.items(world))
  end

  test "only the three sisters are one fight" do
    sisters = [75_472, 75_473, 75_474]
    for id <- sisters, do: assert(Enum.sort(DungeonLoot.fight(@coldblood, id)) == sisters)
    # Invulnotron and Super-Invulnotron
    for id <- [71_082, 71_209], do: assert(DungeonLoot.fight(@academy, id) == [id])
  end

  test "nothing from anything else" do
    for {world, creature} <- [
          # Stormtalon of the normal dungeon, and the veteran one in another world or in none
          {@stormtalons_lair, 17_163},
          {@kel_voreth, 33_406},
          {nil, 33_406},
          # the Incinerator, the Grimvoid Brawler, the sisters' Echoes
          {@ultimate, 62_902},
          {@ultimate, 61_822},
          {@coldblood, 75_719},
          {@coldblood, 75_721},
          {@coldblood, 75_722},
          # made up
          {@stormtalons_lair, 999_999_999},
          {999_999, 33_406},
          {@stormtalons_lair, nil},
          {nil, nil}
        ] do
      refute DungeonLoot.boss?(world, creature), "#{inspect({world, creature})}"
      assert DungeonLoot.items_for(world, creature, 1) == []
    end

    assert DungeonLoot.items_for(@stormtalons_lair, 33_406, nil) == []
    assert DungeonLoot.items(999_999) == []
  end

  test "the lists can be built before the first boss dies, and are kept" do
    :persistent_term.erase(DungeonLoot)
    assert DungeonLoot.warm() == length(@worlds)
    assert %{@stormtalons_lair => %{items: [_ | _]}} = :persistent_term.get(DungeonLoot, nil)
  end
end
