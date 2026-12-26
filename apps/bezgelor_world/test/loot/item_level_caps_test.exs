defmodule BezgelorWorld.Loot.ItemLevelCapsTest do
  @moduledoc """
  How high the item level of a piece of world gear can be, by where it comes from (`Loot.Place`, `item_level_caps` in
  `Loot.Config`): 54 from an ordinary creature, 70 from an adventure's boss, 80 from a dungeon's; no limit in raids
  and at Prime levels. (That a kill in a zone asks for its place: `loot/instance_adds_loot_test.exs`.)
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Loot
  alias BezgelorWorld.Loot.{Config, Place, Profile, Roller}
  alias BezgelorWorld.PublicEvent.Rewards

  @classes [1, 2, 3, 4, 5, 7]
  # Famished Boreal Snowstalker, a solo Challenger.
  @snowstalker 11_441
  # Arsenax Severus of the Hycrest Insurrection, and one of its townspeople.
  {@hycrest, @arsenax, @townsman} = {1149, 17_928, 17_722}
  # Stormtalon (normal and veteran) and a creature of his lair.
  {@lair, @stormtalon, @stormtalon_veteran, @lair_trash} = {382, 17_163, 33_406, 17_173}
  @datascape 1333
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

  test "a creature recorded with pieces above the cap gives those, and no other creature or reward does" do
    # Apprentice Researcher, Collegium Researcher and Collegium Analyst of The Defile, Nursery Defender of Blighthaven.
    for creature <- [54_840, 54_842, 54_844, 51_950] do
      recorded = Place.recorded(creature)
      # (each is a piece of the pool, or it could never drop)
      assert Enum.all?(recorded, &(Loot.gear_item(&1).pl in [68, 78]))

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
