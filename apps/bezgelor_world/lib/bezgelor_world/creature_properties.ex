defmodule BezgelorWorld.CreatureProperties do
  @moduledoc """
  A creature's default unit properties, ported from NexusForever
  `WorldEntity.CalculateDefaultProperty` and `NonPlayerEntity.CalculateDefaultProperty`.

  The client computes the same defaults itself (they aren't sent), so these are
  what its health bars and tooltips assume:

    * Static properties (UnitProperty2 flag 0x01) start from their UnitProperty2 default.
    * Properties below 100 come from the CreatureLevel row for the creature's
      level; properties 100 and up from the last row, at column `property - 100`.
    * The result is multiplied by the creature's Creature2ArcheType,
      Creature2Difficulty and Creature2Tier multipliers.

  Max health is property 7 (BaseHealth), and here Bezgelor goes beyond NexusForever:
  the retail servers sent

      BaseHealth = BaseHealth' + 14 x Stamina'

  where `X'` is the creature's Creature2OverrideProperties value for property X
  when it has one (the value as it stands, no multipliers) and the
  CreatureLevel x multiplier default otherwise. This reproduces the Health stat
  of the retail spawn captures (NexusForever world database, taken in the final
  live era) for 8,616 of 8,734 captured (creature, level) pairs, against 60 for
  the table default alone; the rest are creatures captured hurt. It also gives
  the archived Jabbithole health of Stormtalon (225,000), Blade-Wind (117,590)
  and Aethros (137,250) exactly. The 14 is in no client table; it is fitted from
  the captures (docs/design/semantic-registry.md, "Creature max health").

  Of these defaults BaseHealth, Stamina, the shield's five properties and the interrupt armor
  (threshold 44, its recharge time 45 and recharge count 46) take their override. Shields:
  `Zone.CreatureShield`; the captured shields of both captured creatures with their own
  ShieldCapacityMax are that value. Interrupt armor: the threshold's override is what the archived
  Jabbithole pages show (docs/research/2026-12-22-interrupt-armor-overrides.md).

  Armor (42) takes its override too, 0 included. In retail combat logs the Phageborn
  Plasma Leech (own 0) and the Terminite Genetic Mutation (own 0) take as much more
  damage as a missing armor gives, against creatures with the table's armor in the
  same fight. One creature does not follow its own value (`@table_armor`), and the
  Dominion's champions of War of the Wilds keep the table's until a log shows theirs
  (`@war_champions`).
  Measurements: docs/research/2026-12-22-creature-armor-overrides.md.

  XpMultiplier (131) takes its override too: a level 6 Dominion Ultrabot, a Superior
  (1.75) with 0.4 of its own, paid 48 XP in a retail recording where a level 6
  Dominion Swordsman (Challenger, 1.0) paid the same player 120
  (docs/research/2026-12-22-creature-xp-overrides.md).

  The other override properties (move speed, regen, ...) are not yet checked against retail
  and keep the default (#240). `own_value/2` gives any override.
  """

  alias BezgelorData.{Derived, Store}

  @property_count 200
  @move_speed_multiplier 100
  @base_health 7
  @stamina 40
  @shield_capacity_max 41
  @armor 42
  @interrupt_armor_threshold 44
  @interrupt_armor_recharge_time 45
  @interrupt_armor_recharge_count 46
  @xp_multiplier 131
  @shield_mitigation_max 175
  @shield_regen_pct 176
  @shield_tick_time 177
  @shield_reboot_time 178
  @static 0x01

  # Retail max health adds this much per point of (multiplied or overridden)
  # Stamina; fitted from the retail spawn captures, see the moduledoc.
  @health_per_stamina 14

  # Creatures whose retail max health had no Stamina part (creature id => basis), one at a time with
  # retail evidence; every other creature keeps the fitted rule above. Fragment Zero's Xenobite eggs
  # (level 1: 73 instead of 101): a single 76 hit kills one in the retail videos, even for a level 9
  # player (https://youtu.be/wUekYjjGdyI?t=201). Note the captures give 101 for 140 other creatures
  # of the same profile (archetype 29, difficulty 1, tier 1, level 1): this is the eggs' own exception.
  @no_stamina_health %{
    68_811 => "Xenobite Egg Small: dies to one 76 hit (https://youtu.be/wUekYjjGdyI?t=201)",
    68_812 => "Xenobite Egg Large: dies to one 76 hit (https://youtu.be/wUekYjjGdyI?t=201)"
  }

  # Creature2OverrideProperties columns honoured so far (see the moduledoc).
  @verified_overrides [
    @base_health,
    @stamina,
    @shield_capacity_max,
    @armor,
    @interrupt_armor_threshold,
    @interrupt_armor_recharge_time,
    @interrupt_armor_recharge_count,
    @xp_multiplier,
    @shield_mitigation_max,
    @shield_regen_pct,
    @shield_tick_time,
    @shield_reboot_time
  ]

  # Creatures that took damage in retail as with the table's armor although they have an own one
  # (creature id => basis).
  @table_armor %{
    56_185 =>
      "Ultimate Symbiote: own 3000, but it took 0.88 to 1.12 times (median 0.97) the damage of the Genetic " <>
        "Symbiote (table 5550) in seven retail raids, 1.2 would be 3000 " <>
        "(https://www.wildstarlogs.com/reports/mWFZzAg9xDKGBLqv#fight=20)"
  }

  # War of the Wilds, normal: the Dominion's ten champions and the two Phantasmal Clones keep the table's armor.
  # Designed, and one exception that can go as a whole: their rows go from level 25 to 50 and the adventure runs at 25,
  # where an own 3700 to 13800 stops 51 to 75 % of a hit; the Exile's champions have none of their own, so only Exile
  # groups would meet the ten; and the one own value above 0 that a retail log shows was not followed (`@table_armor`).
  # A retail log or video of the adventure settles it (docs/design/designed-values.md).
  @war_champions [25_703, 25_704, 25_705, 25_706, 25_707, 25_708, 25_709, 25_710, 25_711, 25_714, 44_269, 44_280]

  @doc """
  Every default property (`%{property_id => value}`) for a Creature2 id at a level.

  Worked out once and kept until the data is loaded again or this module is (`BezgelorData.Derived`):
  every creature unit asks for them, and working the 200 out takes 100 us or more. Creatures whose level,
  archetype, difficulty, tier and own verified values are the same share one kept map.
  """
  @spec properties(non_neg_integer(), non_neg_integer()) :: %{non_neg_integer() => float()}
  def properties(creature_id, level) do
    version = __MODULE__.module_info(:md5)
    profile = Derived.memo({__MODULE__, :profile, creature_id, level}, version, fn -> profile(creature_id, level) end)
    Derived.memo({__MODULE__, :properties, profile}, version, fn -> compute(creature_id, level) end)
  end

  # What `compute/2` reads of a creature: two creatures with the same profile have the same properties.
  defp profile(creature_id, level) do
    creature = creature(creature_id)
    own = honoured(creature_id)

    {level, creature[:archetype_id], creature[:difficulty_id], creature[:tier_id], own,
     Map.has_key?(@no_stamina_health, creature_id)}
  end

  @doc false
  # `properties/2` worked out afresh.
  def compute(creature_id, level) do
    {row, multipliers} = sources(creature_id, level)
    last_row = level_row(last_level())
    own = honoured(creature_id)

    props =
      Map.new(0..(@property_count - 1), fn property ->
        {property, own[property] || value(property, row, last_row, multipliers)}
      end)

    Map.put(props, @base_health, with_stamina(creature_id, props[@base_health], props[@stamina]))
  end

  @doc "One default property of a Creature2 id at a level."
  @spec property(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: float()
  def property(creature_id, level, @base_health) do
    with_stamina(
      creature_id,
      raw_property(creature_id, level, @base_health),
      raw_property(creature_id, level, @stamina)
    )
  end

  def property(creature_id, level, property), do: raw_property(creature_id, level, property)

  @doc """
  The BaseHealth row of a Creature2 id at a level (CreatureLevel x archetype x difficulty x tier),
  without its Stamina's health (`max_health/2` adds that).
  """
  @spec base_health_row(non_neg_integer(), non_neg_integer()) :: float()
  def base_health_row(creature_id, level), do: raw_property(creature_id, level, @base_health)

  defp raw_property(creature_id, level, property) do
    case honoured(creature_id)[property] do
      nil ->
        row_level = if property >= @move_speed_multiplier, do: last_level(), else: level
        {row, multipliers} = sources(creature_id, row_level)
        value(property, row, row, multipliers)

      v ->
        v
    end
  end

  defp with_stamina(creature_id, base_health, _stamina) when is_map_key(@no_stamina_health, creature_id),
    do: base_health

  defp with_stamina(_creature_id, base_health, stamina), do: base_health + @health_per_stamina * stamina

  @doc """
  The creature's own value for a property as its Creature2OverrideProperties row has it, nil when it has
  none. `property/3` takes only the verified ones (see the moduledoc); a caller with retail evidence for
  another property asks here.
  """
  @spec own_value(non_neg_integer(), non_neg_integer()) :: float() | nil
  def own_value(creature_id, property), do: Map.get(overrides(creature_id), property)

  # The creature's own values (Creature2OverrideProperties) that replace its defaults.
  defp honoured(creature_id) do
    own = Map.take(overrides(creature_id), @verified_overrides)
    if is_map_key(@table_armor, creature_id) or creature_id in @war_champions, do: Map.delete(own, @armor), else: own
  end

  defp overrides(creature_id) do
    case Store.get(:creature_overrides, creature_id) do
      {:ok, %{properties: list}} -> Map.new(list, fn [p, v] -> {p, v / 1} end)
      _ -> %{}
    end
  end

  @doc "A Creature2's factionId (nil when unknown or 0)."
  @spec faction(non_neg_integer()) :: non_neg_integer() | nil
  def faction(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{factionId: f}} when is_integer(f) and f > 0 -> f
      _ -> nil
    end
  end

  @doc """
  The level a Creature2 row gives its unit: `minLevel`, or one at random up to
  `maxLevel` when the row names a range; nil when it names none (306 of 53,137
  rows). Retail spawned at these: 48,061 of the 48,065 captured NonPlayer spawns
  with a Level stat (NexusForever world database, final live era) have it
  within their row's range.
  """
  @spec level(non_neg_integer()) :: pos_integer() | nil
  def level(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{minLevel: lo, maxLevel: hi}}
      when is_integer(lo) and is_integer(hi) and lo > 0 and hi > lo ->
        Enum.random(lo..hi)

      {:ok, %{minLevel: lo}} when is_integer(lo) and lo > 0 ->
        lo

      {:ok, %{maxLevel: hi}} when is_integer(hi) and hi > 0 ->
        hi

      _ ->
        nil
    end
  end

  @doc "Max health (BaseHealth) of a Creature2 id at a level, as an integer."
  @spec max_health(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def max_health(creature_id, level), do: trunc(property(creature_id, level, @base_health))

  defp creature(creature_id) do
    case Store.get(:creatures, creature_id) do
      {:ok, c} -> c
      :error -> %{}
    end
  end

  defp sources(creature_id, level) do
    creature = creature(creature_id)

    multipliers =
      [
        {:creature_archetypes, creature[:archetype_id]},
        {:creature_difficulties, creature[:difficulty_id]},
        {:creature_tiers, creature[:tier_id]}
      ]
      |> Enum.flat_map(fn {table, id} ->
        case id && Store.get(table, id) do
          {:ok, %{multipliers: m}} -> [List.to_tuple(m)]
          _ -> []
        end
      end)

    {level_row(level), multipliers}
  end

  defp value(property, row, last_row, multipliers) do
    {default, flags} =
      case Store.get(:unit_properties, property) do
        {:ok, entry} -> {Map.get(entry, :defaultValue, 0) / 1, Map.get(entry, :flags, 0)}
        :error -> {nil, 0}
      end

    if default == nil do
      0.0
    else
      base =
        cond do
          Bitwise.band(flags, @static) != 0 ->
            default

          property >= @move_speed_multiplier ->
            column(last_row, property - @move_speed_multiplier, default)

          true ->
            column(row, property, default)
        end

      # NonPlayerEntity multiplies every property, static ones included.
      Enum.reduce(multipliers, base, fn m, acc -> acc * column(m, property, 1.0) end)
    end
  end

  # NexusForever falls back to the UnitProperty2 default when the level has no row.
  defp column(nil, _index, default), do: default
  defp column(row, index, _default) when index < tuple_size(row), do: elem(row, index) / 1
  defp column(_row, _index, default), do: default

  defp level_row(level) do
    case Store.get(:creature_levels, level) do
      {:ok, %{values: values}} -> List.to_tuple(values)
      :error -> nil
    end
  end

  # CreatureLevel has one row per level, ids 1..N; N is the last row.
  defp last_level do
    case :persistent_term.get({__MODULE__, :last_level}, nil) do
      nil ->
        n = length(Store.list(:creature_levels))
        if n > 0, do: :persistent_term.put({__MODULE__, :last_level}, n)
        n

      n ->
        n
    end
  end
end
