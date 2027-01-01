defmodule BezgelorWorld.Loot.ItemLevelCapsTest do
  @moduledoc """
  How high the item level of a piece of world gear can be, by where it comes from (`Loot.Place`, `item_level_caps` in
  `Loot.Config`): 54 from an ordinary creature, 70 from an adventure's boss, 80 from a dungeon's; no limit in raids
  and at Prime levels. (That a kill in a zone asks for its place: `loot/instance_adds_loot_test.exs`.)
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Loot
  alias BezgelorWorld.Loot.{Config, Inspect, Place, Profile, Roller}
  alias BezgelorWorld.PublicEvent.Rewards

  @classes [1, 2, 3, 4, 5, 7]
  # Famished Boreal Snowstalker, a solo Challenger.
  @snowstalker 11_441
  # Arsenax Severus of the Hycrest Insurrection, and one of its townspeople.
  @hycrest 1149
  @arsenax 17_928
  @townsman 17_722
  # Stormtalon (normal and veteran) and a creature of his lair.
  @lair 382
  @stormtalon 17_163
  @stormtalon_veteran 33_406
  @lair_trash 17_173
  # Datascape and one of its ordinary creatures.
  @datascape 1333
  @datascape_trash 31_665
  @open_world 51

  defp config, do: Map.put(Config.defaults(), :multipliers, %{credits: 1.0, gear: 1.0, junk: 1.0, materials: 1.0})

  defp seeded(seed) do
    :rand.seed(:exsss, {seed, seed * 7 + 1, seed * 13 + 2})
    &:rand.uniform/0
  end

  defp profile(place, creature \\ @snowstalker), do: %{Profile.for_creature(creature, 50) | place: place}

  # `n` pieces of a quality for a class.
  defp pieces(place, quality, class, n \\ 150) do
    rand = seeded(quality * 10 + class)
    for _ <- 1..n, do: Roller.gear_item(profile(place), quality, config(), [class], rand)
  end

  defp highest(place, qualities \\ 3..6) do
    levels = for q <- qualities, class <- @classes, item <- pieces(place, q, class), do: item.pl
    Enum.max(levels)
  end

  test "a level 50 kill gives every class a piece of each quality, none above its place's item level" do
    for {place, cap} <- [world: 54, adventure_boss: 70, dungeon_boss: 80], quality <- 3..6, class <- @classes do
      items = pieces(place, quality, class)
      refute nil in items, "#{place}: no piece of quality #{quality} for class #{class}"
      assert Enum.all?(items, &(&1.pl <= cap and Loot.usable_by?(&1, class)))
    end

    assert highest(:world) == 54
    assert highest(:adventure_boss) == 70
    assert highest(:dungeon_boss) in 78..80
    assert highest(:uncapped) > 90
  end

  test "a quality with no piece that low gives one of the next below" do
    # Legendary pieces begin at item level 56.
    assert Enum.all?(pieces(:world, 6, 1), &(&1.q == 5))
    assert Enum.all?(pieces(:adventure_boss, 6, 1), &(&1.q == 6))
  end

  test "below level 47 the place changes nothing" do
    for level <- [5, 20, 35, 46], quality <- 3..5 do
      give = fn place ->
        rand = seeded(level)
        p = %{Profile.for_creature(@snowstalker, level) | place: place}
        for _ <- 1..100, do: Roller.gear_item(p, quality, config(), @classes, rand)
      end

      assert give.(:world) == give.(:uncapped)
    end
  end

  test "a rare boss gives its own list, whose level is not capped" do
    # "[RARE] Pusbelly" of The Defile: nineteen pieces of item level 60.
    list = Loot.boss_items(54_868)
    assert Enum.all?(list, &(&1.pl == 60))
    ids = MapSet.new(list, & &1.id)
    rand = seeded(5)
    p = profile(:world, 54_868)

    gear = for _ <- 1..200, %{source: :gear} = d <- Roller.roll(p, config: config(), rand: rand), do: d.item_id
    assert gear != []
    assert Enum.all?(gear, &(&1 in ids))
  end

  test "a class that can use nothing of a boss's own list gets world gear as good as the list" do
    # "[RARE] Flood" of Blighthaven, whose list of item level 60 has nothing for an Esper (3).
    assert Enum.all?(Loot.boss_items(54_927), &(&1.pl == 60 and not Loot.usable_by?(&1, 3)))
    rand = seeded(6)
    p = profile(:world, 54_927)

    # (level 60 is a rare piece: about one kill in 1,500)
    levels =
      for _ <- 1..10_000,
          %{source: :gear} = d <- Roller.roll(p, config: Map.put(config(), :smart_loot, 1.0), classes: [3], rand: rand),
          do: Loot.gear_item(d.item_id).pl

    assert Enum.max(levels) == 60
  end

  test "a creature recorded with pieces above the cap gives those, and no other creature or reward does" do
    # Collegium Researcher and Collegium Analyst of The Defile, Nursery Defender of Blighthaven, and Scorchwing.
    for creature <- [54_842, 54_843, 63_530, 54_844, 54_845, 51_950, 52_257, 53_918] do
      recorded = Place.recorded(creature)
      # (each is a piece of the pool, or it could never drop)
      assert Enum.all?(recorded, &(Loot.gear_item(&1).pl in [68, 78]))
      # (and of a quality its kills roll)
      tier = Config.tier(config(), Profile.for_creature(creature, 50).tier)
      rolled = tier.gear ++ Map.get(tier, :gear_weights, [])
      assert Enum.all?(recorded, &List.keymember?(rolled, Loot.gear_item(&1).q, 0))

      rand = seeded(creature)

      above =
        for class <- @classes,
            _ <- 1..400,
            %{pl: pl, id: id} <- [Roller.gear_item(profile(:world, creature), 5, config(), [class], rand)],
            pl > 54,
            uniq: true,
            do: id

      assert Enum.sort(above) == Enum.sort(recorded)
    end

    assert Place.recorded(@snowstalker) == []
    # (what events and challenges pay has no creature)
    assert Place.recorded(nil) == []
  end

  test "a veteran instance's creature gives the few higher pieces it is recorded with, the normal run's does not" do
    # Sanctuary of the Swordmaiden: the Corrupted Veteran Swordmaiden (29266 in the normal run, 29267 in the veteran).
    recorded = Place.recorded(29_267)
    assert length(recorded) == 11
    assert Enum.all?(recorded, &(Loot.gear_item(&1).pl in [68, 78]))
    assert Place.recorded(29_266) == []

    # Of a quality its kills roll: the Lumbering Parasite of a veteran Infestation has nine. A lone Minion never gives a
    # purple piece, so the ones its page names are not in the list (the Hookfoot Nightmare of Space Madness).
    assert length(Place.recorded(69_018)) == 9
    tier = Config.tier(config(), Profile.for_creature(69_018, 50).tier)
    assert Enum.all?(Place.recorded(69_018), &List.keymember?(tier.gear, Loot.gear_item(&1).q, 0))
    assert Place.recorded(69_207) == []

    above = fn profile ->
      rand = seeded(7)

      drops = for class <- @classes, _ <- 1..400, do: Roller.gear_item(profile, 5, config(), [class], rand)
      Enum.count(drops, &(&1.pl > 54)) / length(drops)
    end

    trash = above.(profile(:world, 29_267))
    assert trash > 0
    assert above.(profile(:world, 29_266)) == 0.0

    # Of the purples a kill gives, and a boss's kill gives far more of them.
    assert trash < 0.2
    assert above.(profile(:dungeon_boss, @stormtalon_veteran)) > 0.4
  end

  test "the place of a kill" do
    kill = fn world, instance, creature -> Place.of_kill(world, instance, Profile.for_creature(creature, 50)) end
    normal = %{kind: :dungeon, difficulty: 0, prime_level: 0}

    assert kill.(@open_world, nil, @snowstalker) == :world
    assert kill.(nil, nil, @snowstalker) == :world
    # (a boss met in the open world is an ordinary creature)
    assert kill.(@open_world, nil, @stormtalon) == :world

    assert kill.(@hycrest, normal, @arsenax) == :adventure_boss
    assert kill.(@hycrest, normal, @townsman) == :world
    assert kill.(@lair, normal, @stormtalon) == :dungeon_boss
    assert kill.(@lair, %{normal | difficulty: 1}, @stormtalon_veteran) == :dungeon_boss
    assert kill.(@lair, normal, @lair_trash) == :world

    # Ultimate Protogames: Bev-O-Rage is a boss; a Grimvoid Brawler, one of ninety and for one player, is none, though
    # the round of his wave ends with his kill.
    assert kill.(2980, normal, 61_463) == :dungeon_boss
    assert kill.(2980, normal, 61_822) == :world

    # Bay of Betrayal: a rival adventurer and the Augmented Darkclaw Alpha are fights of their own; the lone Augmented
    # Darkclaw is not. (Their loot is still that of their tier: they are not among the bosses.)
    assert kill.(3176, normal, 67_574) == :adventure_boss
    assert kill.(3176, normal, 68_325) == :adventure_boss
    assert kill.(3176, normal, 69_994) == :world
    refute MapSet.member?(Place.bosses(BezgelorData.Instances.for_world(3176)), 67_574)

    # Raids and Prime levels: any, bosses and the others alike.
    assert kill.(@datascape, normal, @lair_trash) == :uncapped
    assert kill.(@lair, %{normal | prime_level: 1}, @stormtalon) == :uncapped
    assert kill.(@lair, %{normal | prime_level: 1}, @lair_trash) == :uncapped
  end

  test "the portal's tables know a boss's place by its id" do
    place = &Place.of_creature(Profile.for_creature(&1, 50))
    assert place.(@snowstalker) == :world
    assert place.(@arsenax) == :adventure_boss
    assert place.(@stormtalon_veteran) == :dungeon_boss
    assert place.(@datascape_trash) == :uncapped
    assert place.(61_822) == :world

    assert {:ok, %{item_level_cap: 54, gear: gear}} = Inspect.creature_table(@snowstalker, 50)
    assert gear[6].count == 0 and Enum.all?(gear[5].sample, &(&1.pl <= 54))
    assert {:ok, %{item_level_cap: nil}} = Inspect.creature_table(@datascape_trash, 50)

    # Flood's list has nothing for an Esper, who gets world gear up to the best piece of it.
    assert {:ok, %{item_level_cap: 60, boss: [], boss_list?: true}} = Inspect.creature_table(54_927, 50, 3)
  end

  test "events and challenges pay an ordinary creature's item levels, but for raids and Prime levels" do
    levels = fn place ->
      rand = seeded(9)

      for kind <- [:event, :challenge], class <- @classes, _ <- 1..80,
          {:item, id, 1} <- Rewards.loot(kind, 3, 50, class, rand, place),
          do: Loot.gear_item(id).pl
    end

    assert Enum.max(levels.(:world)) <= 54
    assert Enum.max(levels.(:uncapped)) > 80
    assert Place.of_reward(@hycrest, %{prime_level: 0}) == :world
    assert Place.of_reward(@datascape, nil) == :uncapped
    assert Place.of_reward(@lair, %{prime_level: 3}) == :uncapped
  end
end
