defmodule BezgelorWorld.Loot.RollerTest do
  @moduledoc """
  The loot roller against the generated tables: what a kill gives, and the
  drop rates over many seeded kills (statistical: each observed rate within a
  tolerance of the configured one).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Loot
  alias BezgelorWorld.Loot.{Config, Profile, Roller}

  # Famished Boreal Snowstalker: a Challenger yeti (solo, standard tier).
  @snowstalker 11441
  # Chompy the Devourer: a solo Prime chompacabra.
  @chompy 23428
  # Stormtalon: a group Prime (dungeon boss), vulcarrion model.
  @stormtalon 17163
  # Amylee Silverstand: a humanoid NPC.
  @amylee 312
  # Elderoot Deathcap: a level 3-4 standard creature in Everstar Grove whose archived
  # Jabbithole page lists item 14400 (Salvaged Machine Parts) at 342 of 2845 drops.
  @elderoot 36_173
  @settler_resource 14_400
  # Z-537 "Berserker", level 6 in Fragment Zero.
  @fragment_zero_skeech 67_519

  @warrior 1
  @esper 3

  defp config(overrides \\ %{}),
    do: Config.defaults() |> Map.merge(overrides) |> Map.put(:multipliers, %{credits: 1.0, gear: 1.0, junk: 1.0, materials: 1.0})

  defp seeded(seed) do
    :rand.seed(:exsss, {seed, seed * 7 + 1, seed * 13 + 2})
    &:rand.uniform/0
  end

  defp kills(profile, n, opts) do
    rand = seeded(Keyword.get(opts, :seed, 42))
    cfg = Keyword.get(opts, :config, config())
    for _ <- 1..n, do: Roller.roll(profile, config: cfg, classes: Keyword.get(opts, :classes, []), rand: rand)
  end

  test "profiles: rank, group, tier and tagging from Creature2Difficulty" do
    p = Profile.for_creature(@snowstalker, 3)
    assert %Profile{rank: :challenger, group: :solo, tier: :standard, family: "yeti", body: "beast", hard_tag: false} = p
    assert p.weight == 0.8

    assert %Profile{tier: :prime, hard_tag: false} = Profile.for_creature(@chompy, 10)
    assert %Profile{rank: :prime, group: :group, tier: :group_boss, hard_tag: true} = Profile.for_creature(@stormtalon, 20)
    assert %Profile{family: "humanoid", body: "humanoid"} = Profile.for_creature(@amylee, 5)

    assert Profile.rank_group(1) == {:fodder, :solo}
    assert Profile.rank_group(18) == {:prime, :raid20}
    assert Profile.rank_group(19) == {:fodder, :raid40}
    assert Profile.rank_group(0) == {nil, nil}
    assert Profile.for_creature(nil, 3) == nil
  end

  # "[Rare] Fool's Gold", a solo Superior of Blighthaven with a list of twenty items of its own.
  @fools_gold 59_851

  test "a rare boss gives at least one piece of its own list a kill, by the recorded counts" do
    list = Loot.boss_items(@fools_gold)
    assert length(list) == 20
    profile = Profile.for_creature(@fools_gold, 50)

    gear = for kill <- kills(profile, 2_000, []), do: for(%{source: :gear} = d <- kill, do: d.item_id)
    assert Enum.all?(gear, &(&1 != []))
    counts = gear |> List.flatten() |> Enum.frequencies()
    assert MapSet.subset?(MapSet.new(Map.keys(counts)), MapSet.new(list, & &1.id))

    # The most recorded item (100 of 976) against the least (5 of 976).
    {most, least} = {hd(list), List.last(list)}
    total = Enum.sum(Map.values(counts))
    weight = Enum.sum(Enum.map(list, & &1.n))
    assert_in_delta counts[most.id] / total, most.n / weight, 0.03
    assert Map.get(counts, least.id, 0) < counts[most.id]
  end

  # "[RARE] Pusbelly" and "[RARE] Flood" of The Defile, and the world boss Gargantua.
  @pusbelly 54_868
  @flood 54_927
  @gargantua 56_829
  @dominion 166
  @exile 167

  defp multiplied(gear), do: Map.put(config(), :multipliers, %{credits: 1.0, gear: gear, junk: 1.0, materials: 1.0})
  defp gear_of(kill), do: for(%{source: :gear} = d <- kill, do: d.item_id)
  defp faction_of(item_id), do: elem(BezgelorData.get_item(item_id), 1).faction_required

  test "the realm gear multiplier is the chance of a rare boss's one piece" do
    profile = Profile.for_creature(@pusbelly, 50)
    share = fn gear -> kills = kills(profile, 2_000, config: multiplied(gear)); Enum.count(kills, &(gear_of(&1) != [])) / 2_000 end

    assert share.(0.0) == 0.0
    # The tier's own half chance (9.7 %), else one at 50 %.
    assert_in_delta share.(0.5), 0.55, 0.04
    assert share.(1.0) == 1.0
  end

  test "a boss's piece is one the looter can use by class and faction" do
    profile = Profile.for_creature(@pusbelly, 50)

    for looter <- [{@warrior, @dominion}, {@esper, @exile}], kill <- kills(profile, 400, classes: [looter]), id <- gear_of(kill) do
      item = Loot.gear_item(id)
      assert item, "#{id} is in no table"
      assert Loot.usable_by?(item, elem(looter, 0))
      assert faction_of(id) in [0, elem(looter, 1)]
    end

    # A mixed group: one of the two can use each piece, by class and by faction.
    pair = [{@warrior, @exile}, {@esper, @dominion}]
    for kill <- kills(profile, 400, classes: pair), id <- gear_of(kill), do: assert(Enum.any?(pair, &Loot.usable_by?(Loot.gear_item(id), &1)))
  end

  test "world gear does not go to the faction that cannot wear it" do
    profile = %Profile{level: 20}
    rand = seeded(7)
    ids = for _ <- 1..1_000, item = Roller.gear_item(profile, 4, config(), [{@warrior, @dominion}], rand), do: item.id
    assert length(ids) == 1_000
    assert Enum.all?(ids, &(faction_of(&1) in [0, @dominion]))
    # (there are such items in the band, or the check proves nothing)
    assert Enum.any?(Loot.gear(4, 17, 20), &(Map.get(&1, :faction, 0) == @exile))
  end

  test "a looter with nothing in the boss's list gets world gear, drawn once a piece" do
    flood = Profile.for_creature(@flood, 50)
    list = MapSet.new(Loot.boss_items(@flood), & &1.id)

    for kill <- kills(flood, 200, classes: [@esper]) do
      assert [_ | _] = ids = gear_of(kill)
      assert Enum.all?(ids, &(&1 not in list and Loot.usable_by?(Loot.gear_item(&1), @esper)))
    end

    # With a Warrior, who can use the list, a world piece is always the Esper's.
    world = for kill <- kills(flood, 400, classes: [@warrior, @esper]), id <- gear_of(kill), id not in list, do: id
    assert world != []
    assert Enum.all?(world, &Loot.usable_by?(Loot.gear_item(&1), @esper))

    # Three pieces of one kill are not all for the same looter.
    gargantua = Profile.for_creature(@gargantua, 50)
    only = fn ids, class -> Enum.any?(ids, &(Loot.usable_by?(Loot.gear_item(&1), class) and not Loot.usable_by?(Loot.gear_item(&1), @warrior + @esper - class))) end
    assert Enum.any?(kills(gargantua, 200, classes: [@warrior, @esper]), &(only.(gear_of(&1), @warrior) and only.(gear_of(&1), @esper)))
  end

  test "a smart roll keeps its looter when a boss has no usable item" do
    flood = Profile.for_creature(@flood, 50)
    list = MapSet.new(Loot.boss_items(@flood), & &1.id)
    # Only rolls that selected the Esper take the fallback. All others use the boss list.
    rolls = kills(flood, 200, classes: [@esper], config: config(%{smart_loot: 0.5}))
    {boss, world} = rolls |> Enum.flat_map(&gear_of/1) |> Enum.split_with(&(&1 in list))

    assert boss != []
    assert world != []
    assert Enum.all?(world, &Loot.usable_by?(Loot.gear_item(&1), @esper))
  end

  test "every boss with a list of its own stands in world 1061 once; Gargantua comes with his event" do
    {:ok, %{creature_spawns: captured}} = BezgelorData.Store.get_creature_spawns(1061)
    ids = Enum.map(captured, & &1.creature_id) ++ Enum.map(BezgelorWorld.DesignedSpawns.for_world(1061), & &1.creature_id)
    tables = Application.app_dir(:bezgelor_data, "priv/data/loot/imbuements.json") |> File.read!() |> Jason.decode!()

    for {creature, _list} <- tables["bosses"], id = String.to_integer(creature), id != @gargantua do
      assert Enum.count(ids, &(&1 == id)) == 1, "#{id}"
    end
  end

  test "every listed item has an imbuement the server offers" do
    tables = Application.app_dir(:bezgelor_data, "priv/data/loot/imbuements.json") |> File.read!() |> Jason.decode!()
    bosses = for {_creature, %{"items" => items}} <- tables["bosses"], item <- items, do: item["id"]
    world = Enum.map(tables["world"], & &1["id"])
    assert length(world) > 200 and length(bosses) > 200
    assert for(id <- world ++ bosses, not BezgelorWorld.Imbuements.offered?(id), do: id) == []
  end

  test "an item with an imbuement that many creatures dropped is in the gear pool of its level" do
    # Shiny Loppstuff (40288, "Incongruous Implications" 9276): blue, required level 35.
    assert Enum.any?(Loot.gear(4, 32, 35), &(&1.id == 40_288))
    # The eight Ancient Exanite chest pieces (40376 to 40383, "The Secret of Kel" 9312): purple, required level 19.
    pool = MapSet.new(Loot.gear(4, 19, 19), & &1.id)
    assert Enum.reject(40_376..40_383, &(&1 in pool)) == []
    assert Loot.boss_items(@snowstalker) == []
  end

  test "credits scale with level squared and the difficulty weight" do
    cfg = config()
    low = Profile.for_creature(@snowstalker, 3)
    high = %{low | level: 30}
    boss = Profile.for_creature(@stormtalon, 30)

    assert_in_delta Roller.base_credits(low, cfg), 1.25 * 9 * 0.8, 0.001
    assert Roller.base_credits(high, cfg) == 100 * Roller.base_credits(low, cfg)
    assert Roller.base_credits(boss, cfg) > 10 * Roller.base_credits(high, cfg)

    # The spread: within +-25% of the base.
    for drops <- kills(high, 200, seed: 1) do
      [%{kind: :cash, count: c}] = Enum.filter(drops, &(&1.kind == :cash))
      assert c >= round(900 * 0.75) and c <= round(900 * 1.25)
    end
  end

  test "a yeti's junk is yeti junk near its level" do
    p = Profile.for_creature(@snowstalker, 3)
    pool = Roller.junk_pool(p, config())
    assert pool != []
    assert Enum.all?(pool, &(&1.pl in -4..5))
    names = Enum.map(pool, & &1.name)
    assert "Chipped Yeti Claw" in names
    assert Enum.all?(names, &String.contains?(&1, "Yeti"))

    # At 40: the power-40/45 grey items.
    pool = Roller.junk_pool(%{p | level: 40}, config())
    assert Enum.all?(pool, &(&1.pl >= 33 and &1.pl <= 42))
  end

  # Report 3257: three of the five items these enemies drew from (Skeech Eyeball 479 and two more) did not stack.
  test "the skeech of Fragment Zero drop junk that stacks" do
    pool = Roller.junk_pool(Profile.for_creature(@fragment_zero_skeech, 6), config())
    assert pool != []
    assert Enum.all?(pool, &String.contains?(&1.name, "Skeech"))

    for item <- pool do
      assert {:ok, %{max_stack_count: stack}} = BezgelorData.get_item(item.id)
      assert stack == 100, "#{item.name} (#{item.id}) stacks to #{stack}"
    end
  end

  test "humanoids drop humanoid trinkets; families without named junk fall back to their body type" do
    pool = Roller.junk_pool(Profile.for_creature(@amylee, 10), config())
    assert pool != []
    assert Enum.all?(pool, &(&1.type in [234, 236, 239, 250]))
  end

  test "gear is usable by the looter's class and within the level band" do
    p = Profile.for_creature(@chompy, 20)
    cfg = config()
    rand = seeded(3)

    for _ <- 1..50 do
      item = Roller.gear_item(p, 3, cfg, [@esper], rand)
      assert item.rl in 17..20
      assert Loot.usable_by?(item, @esper)
      # Light armor or psyblades only.
      assert item.prof in [8, 262_144]
    end

    warrior = Roller.gear_item(p, 4, cfg, [@warrior], rand)
    assert Loot.usable_by?(warrior, @warrior)
    refute Loot.usable_by?(warrior, @esper)
  end

  test "statistical: drop rates of a standard creature match the configured chances" do
    p = Profile.for_creature(@snowstalker, 10)
    tier = Config.tier(config(), :standard)
    n = 20_000
    all = kills(p, n, seed: 7, classes: [@warrior])

    rate = fn source -> Enum.count(all, fn drops -> Enum.any?(drops, &(&1.source == source)) end) / n end

    assert_in_delta rate.(:credits), 1.0, 0.0
    assert_in_delta rate.(:junk), tier.junk, 0.02
    assert_in_delta rate.(:material), tier.material, 0.02
    assert_in_delta rate.(:sign), tier.sign, 0.006

    gear = all |> List.flatten() |> Enum.filter(&(&1.source == :gear))
    by_q = Enum.frequencies_by(gear, & &1.quality)
    assert_in_delta Map.get(by_q, 3, 0) / n, 0.040, 0.006
    assert_in_delta Map.get(by_q, 4, 0) / n, 0.006, 0.002
    assert Map.get(by_q, 5, 0) / n < 0.002
    assert Enum.all?(gear, &Loot.usable_by?(Loot.gear_item(&1.item_id), @warrior))
  end

  test "statistical: a dungeon boss always drops two pieces, mostly blue" do
    p = Profile.for_creature(@stormtalon, 20)
    n = 2_000
    all = kills(p, n, seed: 11, classes: [@warrior, @esper])
    guaranteed = all |> Enum.map(fn d -> Enum.count(d, &(&1.source == :gear and &1.quality >= 4)) end)
    assert Enum.all?(guaranteed, &(&1 >= 2))

    purple =
      all |> List.flatten() |> Enum.filter(&(&1.source == :gear and &1.quality == 5)) |> length()

    assert_in_delta purple / (2 * n), 0.25, 0.04
  end

  test "realm multipliers scale credits and chances" do
    p = Profile.for_creature(@snowstalker, 10)
    doubled = config() |> Map.put(:multipliers, %{credits: 2.0, gear: 3.0, junk: 1.0, materials: 0.0})
    all = kills(p, 5_000, seed: 5, config: doubled)

    credits = all |> Enum.map(fn d -> d |> Enum.find(&(&1.kind == :cash)) |> Map.fetch!(:count) end)
    assert_in_delta Enum.sum(credits) / length(credits), 2 * 1.25 * 100 * 0.8, 10

    refute Enum.any?(List.flatten(all), &(&1.source in [:material, :sign]))
    greens = all |> List.flatten() |> Enum.count(&(&1.source == :gear and &1.quality == 3))
    assert_in_delta greens / 5_000, 0.12, 0.02
  end

  test "path resources drop at the archived page's share" do
    p = Profile.for_creature(@elderoot, 4)
    cfg = config()
    rand = seeded(17)
    n = 2_000

    drops = for _ <- 1..n, do: Roller.roll(p, config: cfg, rand: rand)

    got =
      for ds <- drops, d <- ds, d.source == :path_resource, d.item_id == @settler_resource, do: d
    # The page's share, 342/2845 = 12.0%, used as the chance per kill.
    assert_in_delta length(got) / n, 342 / 2845, 0.03
    assert Enum.all?(got, &(&1.kind == :item and &1.count == 1 and &1.quality == 2))
  end

  test "path resources are in the table: the source is a reference, the per-kill rate a guess" do
    rows = Loot.path_resource_drops(@elderoot)
    row = Enum.find(rows, &(&1.item_id == @settler_resource))
    assert row.count == 342 and row.of == 2845
    # A share of recorded drops, not of kills.
    assert row.provenance == "guess"
    assert row.basis =~ "elderoot-deathcap-27"
    assert Loot.path_resource_item(@settler_resource).provenance == "reference"
  end

  test "a Squirg Burrow, a thing without a loot family, gives the Settler's resources recorded for it and nothing else" do
    burrow = Profile.for_creature(30_053, 32)
    refute Profile.lootable?(burrow)
    got = burrow |> kills(2_000, []) |> List.flatten()
    assert got |> Enum.map(&{&1.source, &1.item_id}) |> Enum.uniq() |> Enum.sort() == for(id <- [14_406, 14_418, 14_419], do: {:path_resource, id})
    # Datacube creature 13520: 18 of 34 recorded drops.
    assert_in_delta Enum.count(got, &(&1.item_id == 14_419)) / 2_000, 18 / 34, 0.05
  end

  test "objects and unknown creatures drop nothing" do
    assert Roller.roll(nil) == []
    # Stormtalon's Lair (difficulty 0, a prop model)
    assert Roller.roll(Profile.for_creature(23_700, 20)) == []
  end

  test "roll_quality picks the best band a single draw falls in" do
    bands = [{3, 0.1}, {5, 0.01}, {4, 0.04}]
    assert Roller.roll_quality(bands, 1.0, fn -> 0.005 end) == 5
    assert Roller.roll_quality(bands, 1.0, fn -> 0.02 end) == 4
    assert Roller.roll_quality(bands, 1.0, fn -> 0.10 end) == 3
    assert Roller.roll_quality(bands, 1.0, fn -> 0.2 end) == nil
    assert Roller.roll_quality(bands, 2.0, fn -> 0.2 end) == 3
  end
end
