defmodule BezgelorWorld.Spell.PlayerProperties do
  @moduledoc """
  A player's base unit properties: NexusForever `Player.SetBaseCharacterProperties`
  with the `property_base` seed data from NexusForever's character database
  (`CharacterContext`, type 0 = every player, type 1 = per class).

  `ModType` LevelScale (3) values are multiplied by the player's level; the rest
  are flat. Properties not listed take their UnitProperty2 default.
  `for_character/1` adds the equipped items' properties
  (`BezgelorWorld.ItemProperties`), as NexusForever adds item properties to the
  base value; broken items (durability 0) add nothing.
  """

  require Logger

  # {property, mod_type, value}: NexusForever property_base, type 0.
  @player [
    # Strength, Dexterity, Technology, Magic, Wisdom
    {0, 0, 0.0},
    {1, 0, 0.0},
    {2, 0, 0.0},
    {3, 0, 0.0},
    {4, 0, 0.0},
    # Base HP per level
    {7, 3, 200.0},
    # Endurance and its regen
    {9, 0, 500.0},
    {16, 0, 0.0225},
    # Assault / Support Rating per level
    {35, 3, 18.0},
    {36, 3, 18.0},
    # Dash energy and its regen
    {38, 0, 200.0},
    {39, 0, 0.045},
    # Shield capacity base
    {41, 0, 0.0},
    # Movement speed
    {100, 0, 1.0},
    # Avoid (deflect) and crit chance
    {101, 0, 0.05},
    {102, 0, 0.05},
    # Focus recovery in / out of combat
    {107, 0, 0.0},
    {108, 0, 0.0},
    # Multi-hit amount
    {112, 0, 0.3},
    # Gravity multiplier
    {130, 0, 0.8},
    # Damage taken offsets: physical, tech, magic
    {150, 0, 1.0},
    {151, 0, 1.0},
    {152, 0, 1.0},
    # Multi-hit chance, damage reflect amount
    {154, 0, 0.05},
    {155, 0, 0.05},
    # Mount movement speed
    {191, 0, 1.0},
    # Glance amount
    {195, 0, 0.3},
    # "Warrior - Base Kinetic Energy Regen" (seeded as type 0 in NexusForever)
    {17, 0, 1.0}
  ]

  # Focus for the classes whose abilities cost it (Esper, Medic, Spellslinger;
  # Spell4 innateCostType 15). Beyond NexusForever, which seeds no Focus pool
  # and 0 recovery. The client's maximum Focus is property BaseFocusPool (5),
  # which no starting item gives (it's a gear stat, valuePerPoint 1.5), so a
  # base pool is designed: 1000, against level 1-6 costs of 16 (Runic Healing
  # per tick) to 152 (Crisis Wave). Recovery is UnitProperty2's default for
  # BaseFocusRecoveryInCombat / OutofCombat (107 / 108, 0.011), read as a share
  # of the pool per second (11 Focus/s).
  @focus [{5, 0, 1000.0}, {107, 0, 0.011}, {108, 0, 0.011}]

  # NexusForever property_base, type 1 (subtype = class id), plus Focus.
  @class %{
    # Warrior: kinetic energy cap
    1 => [{10, 0, 1000.0}],
    # Engineer: volatile energy cap
    2 => [{10, 0, 100.0}],
    # Esper: psi point cap
    3 => [{10, 0, 5.0}] ++ @focus,
    # Medic: medic core cap
    4 => [{10, 0, 4.0}] ++ @focus,
    # Stalker: suit power cap and regen. The regen is 0.07 of the cap per second, retail's
    # 7 Suit Power a second (a retail player's account, GitHub #2530); NexusForever seeds 0.035.
    5 => [{12, 0, 100.0}, {19, 0, 0.07}],
    # Spellslinger: spell power cap; its regeneration (ResourceRegenMultiplier_4)
    # isn't seeded by NexusForever: 0.05 of the cap per second is designed
    # (base abilities don't build Spell Power, surged ones cost 25).
    7 => [{13, 0, 100.0}, {20, 0, 0.05}] ++ @focus
  }

  @level_scale 3

  @doc """
  A character's properties: base for its class and level plus its equipped items
  (`equipped_items/1` unless given). Without a database (or on error) only the
  base properties.

  `level` is the level to compute them at (`BezgelorWorld.LevelScaling.level/1`):
  below the character's own, the base is that level's and no item counts above it
  as its power level. nil: the character's level.
  """
  @spec for_character(map(), [map()] | nil, pos_integer() | nil) ::
          %{non_neg_integer() => float()}
  def for_character(character, items \\ nil, level \\ nil) do
    items = items || equipped_items(character)
    real = Map.get(character, :level)
    level = level || real
    base = base(Map.get(character, :class), level)
    # Scaled down: items count at most at the effective level (nil: as they are). Boosted
    # (LevelScaling.boost_level/2): their power is scaled up in proportion to the level gained,
    # so a level 10 item in its wearer's hands is worth about its level 50 power.
    max_power_level =
      cond do
        is_integer(real) and is_integer(level) and level < real -> level
        is_integer(real) and is_integer(level) and level > real -> {:scale, level / real}
        true -> nil
      end

    # A broken item (durability 0, BezgelorWorld.Durability) gives no stats.
    worn =
      items
      |> Enum.reject(&BezgelorWorld.Durability.broken?/1)
      |> Enum.map(
        &Map.merge(BezgelorData.ScaledItems.carry(&1), %{
          item_id: &1.item_id,
          circuit: Map.get(&1, :circuit),
          runes: Map.get(&1, :runes),
          imbuement_progress: Map.get(&1, :imbuement_progress)
        })
      )

    # Rune set bonuses: offsets add to the property, scalars multiply its total.
    {set_offsets, set_scalars} = BezgelorWorld.ItemProperties.set_bonuses(worn)
    # The Primal Matrix adds its ratings, health and Heroism as they are, at any effective level (a 2017
    # post, "Primal Matrix Update - The Truth": level scaling does not reduce them).
    offsets = Enum.concat(set_offsets, BezgelorData.PrimalMatrix.character_rewards(character).properties)

    props =
      base
      |> Map.merge(BezgelorWorld.ItemProperties.sum(worn, max_power_level), fn _property, a, b ->
        a + b
      end)
      |> then(fn props ->
        # A property the character does not hold yet starts at its default (critical severity 1.5),
        # so an offset adds to it instead of replacing it.
        Enum.reduce(offsets, props, fn {property, offset}, acc ->
          Map.update(
            acc,
            property,
            BezgelorData.Store.unit_property_default(property) + offset,
            &(&1 + offset)
          )
        end)
      end)
      |> then(fn props ->
        Enum.reduce(set_scalars, props, fn {property, scalar}, acc ->
          Map.update(
            acc,
            property,
            BezgelorData.Store.unit_property_default(property) * scalar,
            &(&1 * scalar)
          )
        end)
      end)

    if is_integer(real) and is_integer(level) and level > real,
      do: cap_boosted(props, Map.get(character, :class), for_character(character, items, real)),
      else: props
  end

  # A boosted player's health and ratings are capped at the real 50 reference of its class
  # (`LevelScaling.boost_cap/2`), but never below its own unboosted value (`unboosted`, at its real
  # level). Applied to the level and gear part only: buffs and shields come after.
  defp cap_boosted(props, class, unboosted) do
    Enum.reduce([7, 35, 36], props, fn property, acc ->
      with cap when is_number(cap) <- BezgelorWorld.LevelScaling.boost_cap(class, property),
           value when is_number(value) <- Map.get(acc, property) do
        limit = max(cap, Map.get(unboosted, property, 0.0))
        if value > limit, do: Map.put(acc, property, limit), else: acc
      else
        _ -> acc
      end
    end)
  end

  @doc """
  Maximum health from a character's properties: BaseHealth (property 7), the
  value NexusForever's MaxHealth reads; `fallback` when it is missing. The value
  is taken as the float32 the client is sent (ServerEntityPropertiesUpdate), so a
  modifier such as x1.05 (1.0499999523 in the table) gives the maximum the client
  shows: 2000 becomes 2100 on both sides, not 2099 here.
  """
  @spec max_health(map(), pos_integer()) :: pos_integer()
  def max_health(properties, fallback \\ 100) do
    case Map.get(properties, 7) do
      value when is_number(value) and value >= 1 -> trunc(BezgelorWorld.Durability.f32(value))
      _ -> fallback
    end
  end

  @doc "A character's equipped inventory items ([] without a database or on error)."
  @spec equipped_items(map()) :: [map()]
  # A character carrying its equipment (`%{item_id, slot}` maps): the
  # encounter simulator's bots, which have no database rows.
  def equipped_items(%{equipped: items}) when is_list(items), do: items

  def equipped_items(%{id: id}) when is_integer(id) do
    BezgelorDb.Inventory.get_items(id, :equipped)
  rescue
    error ->
      Logger.debug("No equipment for character #{id}: #{Exception.message(error)}")
      []
  catch
    :exit, reason ->
      Logger.debug("No equipment for character #{id}: #{inspect(reason)}")
      []
  end

  def equipped_items(_character), do: []

  @doc "Base properties (`%{property_id => value}`) for a class at a level."
  @spec base(non_neg_integer() | nil, non_neg_integer() | nil) :: %{non_neg_integer() => float()}
  def base(class, level) do
    level = max(level || 1, 1)

    (@player ++ Map.get(@class, class, []))
    |> Map.new(fn
      {property, @level_scale, value} -> {property, value * level}
      {property, _mod_type, value} -> {property, value}
    end)
  end
end
