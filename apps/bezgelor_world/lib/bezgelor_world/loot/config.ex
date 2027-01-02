defmodule BezgelorWorld.Loot.Config do
  @moduledoc """
  Loot rates and rules: `config :bezgelor_world, :loot` (a keyword list or
  map, merged key by key over `defaults/0`), times the realm multipliers set
  from the admin portal (`BezgelorWorld.Loot.Settings`). Every value here is
  designed (no client table or NexusForever data has drop rates); each is
  listed with its basis in `docs/design/designed-values.md` (Loot).

  ## Rank tiers

  A creature's Creature2Difficulty id is one of 24 rows, six ranks (Fodder,
  Minion, Grunt, Challenger, Superior, Prime: `rankValue` -3..2) for each of
  solo, group (5), raid 20 and raid 40 (`groupValue`). `BezgelorWorld.Loot.Profile`
  maps it to a tier: `:minor` (solo Fodder, Minion), `:standard` (Grunt,
  Challenger), `:elite` (Superior), `:prime` (solo Prime: named open-world
  elites), `:group_trash`, `:group_elite`, `:group_boss` (group Prime: dungeon
  bosses), `:raid_trash`, `:raid_boss`.

  Each tier says:

    * `junk` chance and `junk_max` items (grey/white family drops);
    * `material` chance and `material_max` (survivalist materials, beasts only);
    * `sign` chance (a runecrafting sign);
    * `gear`: `[{quality, chance}]`, tried `gear_rolls` times: one roll picks
      the best quality whose chance band it falls in;
    * `gear_guaranteed`: that many items whose quality is drawn from
      `gear_weights` (`[{quality, weight}]`), for bosses.
  """

  @tiers %{
    minor: %{
      junk: 0.40,
      junk_max: 1,
      material: 0.15,
      material_max: 1,
      sign: 0.01,
      gear: [{4, 0.001}, {3, 0.010}],
      gear_rolls: 1
    },
    standard: %{
      junk: 0.65,
      junk_max: 1,
      material: 0.25,
      material_max: 1,
      sign: 0.02,
      gear: [{5, 0.0005}, {4, 0.006}, {3, 0.040}],
      gear_rolls: 1
    },
    elite: %{
      junk: 0.85,
      junk_max: 2,
      material: 0.50,
      material_max: 2,
      sign: 0.06,
      gear: [{5, 0.004}, {4, 0.04}, {3, 0.15}],
      gear_rolls: 1
    },
    prime: %{
      junk: 1.0,
      junk_max: 2,
      material: 0.75,
      material_max: 2,
      sign: 0.15,
      gear: [{5, 0.02}, {4, 0.15}, {3, 0.40}],
      gear_rolls: 2
    },
    group_trash: %{
      junk: 0.70,
      junk_max: 1,
      material: 0.30,
      material_max: 1,
      sign: 0.05,
      gear: [{5, 0.002}, {4, 0.03}, {3, 0.08}],
      gear_rolls: 1
    },
    group_elite: %{
      junk: 0.90,
      junk_max: 2,
      material: 0.50,
      material_max: 2,
      sign: 0.10,
      gear: [{5, 0.01}, {4, 0.10}, {3, 0.25}],
      gear_rolls: 1
    },
    group_boss: %{
      junk: 1.0,
      junk_max: 2,
      material: 1.0,
      material_max: 3,
      sign: 0.50,
      gear: [{3, 0.50}],
      gear_rolls: 1,
      gear_guaranteed: 2,
      gear_weights: [{4, 75}, {5, 25}]
    },
    raid_trash: %{
      junk: 0.80,
      junk_max: 2,
      material: 0.40,
      material_max: 2,
      sign: 0.15,
      gear: [{5, 0.02}, {4, 0.10}],
      gear_rolls: 1
    },
    raid_boss: %{
      junk: 1.0,
      junk_max: 2,
      material: 1.0,
      material_max: 4,
      sign: 1.0,
      gear: [],
      gear_rolls: 0,
      gear_guaranteed: 3,
      gear_weights: [{5, 90}, {6, 10}]
    }
  }

  @defaults %{
    # Credits (copper): factor x level^exponent x Creature2Difficulty
    # clusterContributionValueDifficulty, +-spread, at least 1. About 9 copper
    # for a level 3 Challenger, 1 silver at 10, 25 silver at 50.
    credits_factor: 1.25,
    credits_exponent: 2.0,
    credits_spread: 0.25,
    # Gear: required level within [creature level - band, creature level];
    # widened by `gear_widen` when that finds nothing.
    gear_level_band: 3,
    gear_widen: 3,
    # The highest item level of a piece of the world gear pool, by where it comes from (`Loot.Place`; no entry: any).
    # A boss with a list of its own gives that list's pieces whatever their level.
    item_level_caps: %{world: 54, adventure_boss: 70, dungeon_boss: 80},
    # Share of gear rolls restricted to what the looter's class can use
    # (Class.startingItemProficiencies against the item's proficiency).
    smart_loot: 1.0,
    # Junk: power levels within [level - junk_band_below, level + junk_band_above].
    junk_band_below: 7,
    junk_band_above: 2,
    # Housing decor of kills, content, challenges and matches, times the recorded rates (`Loot.DecorFinds`); 0 for none.
    decor: 1.0,
    # A family meat (named after the creature) instead of a generic tier.
    family_meat_chance: 0.5,
    tiers: @tiers,
    # Personal loot: what a kill gives each player for themselves, `%{creature_id => [item_id]}`. Nothing has any yet.
    personal: %{},
    # Pinatas
    pinata_lifetime_ms: 180_000,
    # A drop that was held for one member stays at least this long once it is free for all.
    free_for_all_min_ms: 60_000,
    pinata_scatter: 1.5,
    # Pickup reach: the client's vacuum radius (GameFormula 326 = 30).
    loot_range: 30.0,
    # Need/greed: time to choose (LootItem.RollTime), and round robin's
    # exclusive window before the item is free for all.
    roll_time_ms: 60_000,
    round_robin_ffa_after_ms: 60_000,
    # Master loot: the master's window before the item is free for all.
    master_ffa_after_ms: 120_000,
    # Group members further than this from the corpse don't share the loot.
    group_range: 100.0,
    # Hard tags: creatures whose Creature2Difficulty is above this are tagged
    # by the first attacker (GameFormula 957, the client's IsSoftKill rule).
    soft_kill_max_difficulty: 6,
    # Recent drops kept for the portal.
    drop_log_size: 500
  }

  @doc "The defaults, before app config and realm multipliers."
  @spec defaults() :: map()
  def defaults, do: @defaults

  @doc "The effective settings: defaults, app config, then the realm multipliers."
  @spec get() :: map()
  def get do
    config = Application.get_env(:bezgelor_world, :loot, []) |> Map.new()
    tiers = Map.merge(@tiers, Map.get(config, :tiers, %{}), fn _k, a, b -> Map.merge(a, Map.new(b)) end)

    @defaults
    |> Map.merge(Map.delete(config, :tiers))
    |> Map.put(:tiers, tiers)
    |> Map.put(:multipliers, BezgelorWorld.Loot.Settings.multipliers())
    |> Map.put(:pinatas, BezgelorWorld.Loot.Settings.pinatas?())
  end

  @doc "A tier's rates."
  @spec tier(map(), atom()) :: map()
  def tier(config, tier), do: Map.get(config.tiers, tier, config.tiers.standard)

  @doc "The tier names, in order."
  def tier_names,
    do: [:minor, :standard, :elite, :prime, :group_trash, :group_elite, :group_boss, :raid_trash, :raid_boss]
end
