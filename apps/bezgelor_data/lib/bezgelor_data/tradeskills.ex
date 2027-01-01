defmodule BezgelorData.Tradeskills do
  @moduledoc """
  The client's tradeskill tables (extracted by `tools/tbl_extractor/extract_game_data.py`):

  | Table | Rows | What it gives |
  |---|---|---|
  | Tradeskill | 13 | the tradeskills, their kind (flags), max additives and grid axis names |
  | TradeskillTier | 56 | per tradeskill and tier: XP to reach it, XP per craft / first craft / harvest / fail, relearn cost |
  | TradeskillSchematic2 | 2,867 | schematics: output (and fail / crit output), up to five materials and counts, tier, flags, grid position of variants |
  | TradeskillAdditive | 129 | grid additives: the vector an additive moves the cursor and its spread radius |
  | TradeskillCatalyst, TradeskillCatalystOrdering | 164, 1 | catalysts (bonuses applied to a grid craft) |
  | TradeskillTalentTier, TradeskillBonus | 92, 248 | the talent (tech) tree: points to unlock a tier, respec cost, its bonuses |
  | TradeskillHarvestingInfo | 200 | harvest node: the TradeskillTier it needs, its prerequisite and map marker |
  | TradeskillMaterial, TradeskillMaterialCategory | 300, 17 | supply satchel slots: material id (the slot) for an item |
  | TradeskillProficiency | 13 | proficiency flags |
  | Item2 (`tradeskillAdditiveId`, `tradeskillCatalystId`) | 230 | the items that are additives or catalysts |
  | Creature2 (`tradeskillHarvestingInfoId`, `tradeSkillIdStation`, `tradeSkillIdTrainer`) | 367 | harvest nodes, crafting stations, trainers |

  `TradeskillSchematic2` rows carry `taughtBySpell` (derived at extraction): a
  Spell4Effects GiveSchematic (38) effect teaches the schematic, so it is not
  learned automatically with its tier.

  Rows keep the table's column names (`id` for `ID`). Tradeskill.flags, as used
  by the client's `CraftingLib.GetTradeskillInfo` (bIsHobby, bIsHarvesting,
  bIsCircuitBoardCrafting, bIsCoordinateCrafting, bIsAutoLearn): 0x1 hobby, 0x2
  harvesting, 0x4 circuit-board (gear) crafting, 0x8 coordinate (grid) crafting,
  0x10 auto-learned. TradeskillSchematic2.flags, by `GetSchematicInfo`: 0x1
  auto-learn (known at its tier), 0x2 discoverable variant, 0x4 one-use (with
  tier 0: universal, crafted at a Master Craftsman), 0x8 auto-craft (no grid or
  circuit step). See `docs/research/2026-10-11-crafting.md`.
  """

  import Bitwise

  alias BezgelorData.Store

  @hobby 0x1
  @harvesting 0x2
  @gear 0x4
  @coordinate 0x8
  @always_known 0x10

  # Tradeskill ids (CraftingLib.CodeEnumTradeskill)
  @ids %{
    weaponsmith: 1,
    cooking: 2,
    armorer: 12,
    mining: 13,
    outfitter: 14,
    survivalist: 15,
    technologist: 16,
    architect: 17,
    relic_hunter: 18,
    fishing: 19,
    farmer: 20,
    tailor: 21,
    runecrafting: 22
  }

  # Creature2.tradeSkillIdStation / tradeSkillIdTrainer: every tradeskill
  @any 0xFFFF_FFFF

  # TradeskillSchematic2.flags (client GetSchematicInfo)
  @schematic_auto_learn 0x1
  @schematic_discoverable 0x2
  @schematic_one_use 0x4
  @schematic_auto_craft 0x8

  @doc "Tradeskill id by name (`:mining`, `:weaponsmith`, ...)."
  @spec id(atom()) :: non_neg_integer()
  def id(name), do: Map.fetch!(@ids, name)

  @doc "Tradeskill row."
  @spec tradeskill(non_neg_integer()) :: map() | nil
  def tradeskill(id), do: row(:tradeskills, id)

  @doc "All Tradeskill rows, by id."
  @spec tradeskills() :: [map()]
  def tradeskills, do: :tradeskills |> Store.list() |> Enum.sort_by(& &1.id)

  @doc "The tradeskill's name (client text), or `Tradeskill <id>`."
  @spec name(non_neg_integer()) :: String.t()
  def name(id) do
    with %{localizedTextIdName: text_id} <- tradeskill(id),
         {:ok, name} when is_binary(name) and name != "" <- BezgelorData.get_text(text_id) do
      name
    else
      _ -> "Tradeskill #{id}"
    end
  end

  @doc "Is the tradeskill a hobby (cooking, fishing, farming): learned freely, not one of the two primary tradeskills?"
  def hobby?(id), do: flag?(id, @hobby)

  @doc "Is it a gathering tradeskill (mining, survivalist, relic hunter, fishing, farming)?"
  def harvesting?(id), do: flag?(id, @harvesting)

  @doc "Is it a gear tradeskill (weaponsmith, armorer, outfitter, tailor)?"
  def gear?(id), do: flag?(id, @gear)

  @doc "Does it craft on the coordinate grid (cooking, technologist, architect)?"
  def coordinate?(id), do: flag?(id, @coordinate)

  @doc "Is it known by every character without a trainer (runecrafting, farming)?"
  def always_known?(id), do: flag?(id, @always_known)

  @doc "The tradeskills a trainer can teach: not hobbies, not always known."
  @spec trainable() :: [map()]
  def trainable, do: Enum.reject(tradeskills(), &(hobby?(&1.id) or always_known?(&1.id)))

  defp flag?(id, flag) do
    case tradeskill(id) do
      %{flags: flags} -> (flags &&& flag) != 0
      _ -> false
    end
  end

  # -- tiers ---------------------------------------------------------------------

  @doc "The TradeskillTier rows of a tradeskill, by tier."
  @spec tiers(non_neg_integer()) :: [map()]
  def tiers(tradeskill_id), do: Map.get(lookups().tiers, tradeskill_id, [])

  @doc "TradeskillTier row by id."
  @spec tier_row(non_neg_integer()) :: map() | nil
  def tier_row(id), do: row(:tradeskill_tiers, id)

  @doc "The tier row of `tradeskill_id` at `tier`, or nil."
  @spec tier(non_neg_integer(), non_neg_integer()) :: map() | nil
  def tier(tradeskill_id, tier), do: Enum.find(tiers(tradeskill_id), &(&1.tier == tier))

  @doc "The highest tier row whose requiredXp `xp` reaches (tiers start at 1; nil if the tradeskill has none)."
  @spec tier_for_xp(non_neg_integer(), non_neg_integer()) :: map() | nil
  def tier_for_xp(tradeskill_id, xp) do
    tradeskill_id
    |> tiers()
    |> Enum.filter(&(&1.requiredXp <= xp))
    |> List.last()
  end

  # -- schematics ------------------------------------------------------------------

  @doc "TradeskillSchematic2 row."
  @spec schematic(non_neg_integer()) :: map() | nil
  def schematic(id), do: row(:tradeskill_schematics, id)

  @doc "The schematics of a tradeskill."
  @spec schematics(non_neg_integer()) :: [map()]
  def schematics(tradeskill_id), do: Store.get_schematics_for_tradeskill(tradeskill_id)

  @doc "A base schematic's variants (its children on the grid)."
  @spec variants(non_neg_integer()) :: [map()]
  def variants(schematic_id) do
    case schematic(schematic_id) do
      %{tradeSkillId: ts} -> ts |> schematics() |> Enum.filter(&(&1.tradeskillSchematic2IdParent == schematic_id))
      nil -> []
    end
  end

  @doc "Is the schematic a variant (it has a parent)?"
  def variant?(%{tradeskillSchematic2IdParent: parent}), do: parent != 0
  def variant?(_), do: false

  @doc "Is the variant found by crafting into it on the grid (flag 0x2)?"
  def discoverable?(%{flags: flags}), do: (flags &&& @schematic_discoverable) != 0
  def discoverable?(_), do: false

  @doc "Is the schematic known by everyone who has reached its tier (flag 0x1)?"
  def auto_learn?(%{flags: flags}), do: (flags &&& @schematic_auto_learn) != 0
  def auto_learn?(_), do: false

  @doc "Is the schematic one-use (flag 0x4)?"
  def one_use?(%{flags: flags}), do: (flags &&& @schematic_one_use) != 0
  def one_use?(_), do: false

  @doc "Does the schematic craft without a grid or circuit step (flag 0x8)?"
  def auto_craft?(%{flags: flags}), do: (flags &&& @schematic_auto_craft) != 0
  def auto_craft?(_), do: false

  @doc """
  The schematics a character knows by reaching `tier` of `tradeskill_id`
  without being taught: those with the auto-learn flag (0x1) and a tier up to
  `tier`. The client adds these itself (on ServerProfessionsLoad and on a tier
  rise), so they are never sent in the learned list; the server knows them
  for its own checks.
  """
  @spec auto_schematics(non_neg_integer(), non_neg_integer()) :: [map()]
  def auto_schematics(tradeskill_id, tier) do
    tradeskill_id
    |> schematics()
    |> Enum.filter(&(auto_learn?(&1) and &1.tier <= tier))
    |> Enum.sort_by(& &1.id)
  end

  @doc "The materials of a schematic (a variant uses its parent's): `[{item_id, count}]`."
  @spec materials(map()) :: [{non_neg_integer(), pos_integer()}]
  def materials(%{tradeskillSchematic2IdParent: parent} = s) when parent != 0 do
    case schematic(parent) do
      nil -> own_materials(s)
      base -> materials(base)
    end
  end

  def materials(s), do: own_materials(s)

  defp own_materials(s) do
    for i <- 0..4,
        item = Map.get(s, :"item2IdMaterial0#{i}", 0),
        count = Map.get(s, :"materialCost0#{i}", 0),
        item != 0 and count > 0,
        do: {item, count}
  end

  # -- additives, catalysts, materials ---------------------------------------------

  @doc "The TradeskillAdditive an item is, or nil."
  @spec additive_for_item(non_neg_integer()) :: map() | nil
  def additive_for_item(item_id) do
    case row(:item_tradeskill, item_id) do
      %{tradeskillAdditiveId: id} when id != 0 -> row(:tradeskill_additives, id)
      _ -> nil
    end
  end

  @doc "The TradeskillCatalyst an item is, or nil."
  @spec catalyst_for_item(non_neg_integer()) :: map() | nil
  def catalyst_for_item(item_id) do
    case row(:item_tradeskill, item_id) do
      %{tradeskillCatalystId: id} when id != 0 -> row(:tradeskill_catalysts, id)
      _ -> nil
    end
  end

  @doc "TradeskillAdditive row."
  def additive(id), do: row(:tradeskill_additives, id)

  @doc "The Item2Type id of an item (0 when unknown): what the bonuses' secondary and tertiary objects name."
  @spec item_type(non_neg_integer()) :: non_neg_integer()
  def item_type(item_id) do
    case row(:items, item_id) do
      %{type_id: type} -> type
      _ -> 0
    end
  end

  @doc """
  The supply satchel material (TradeskillMaterial row) that holds an item, or
  nil. The satchel takes the item named in `item2IdStatRevolution` (NexusForever
  `SupplySatchelManager`); rows without one are retired materials.
  """
  @spec material_for_item(non_neg_integer()) :: map() | nil
  def material_for_item(item_id) when is_integer(item_id) and item_id > 0,
    do: Map.get(lookups().materials, item_id)

  def material_for_item(_), do: nil

  @doc "TradeskillMaterial row (a satchel slot)."
  def material(id), do: row(:tradeskill_materials, id)

  @doc "All satchel materials with an item."
  def materials_list, do: :tradeskill_materials |> Store.list() |> Enum.filter(&(&1.item2IdStatRevolution != 0)) |> Enum.sort_by(& &1.id)

  # -- salvage, item qualities, rune sockets ---------------------------------------------

  @doc """
  Can an item be salvaged by its type and power level? True when a Salvage row
  of its Item2Type is at that power level or below (`salvage_level/2`), or when
  SalvageException names the item (any level). The table lists 30 item types
  (armour, weapons, shields, attachments, support systems, implants, decor) at
  power levels 5 to 120.
  """
  @spec salvageable?(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: boolean()
  def salvageable?(item_id, type_id, power_level) do
    salvage_level(type_id, power_level) != nil or
      Map.has_key?(salvage_index().exceptions, item_id)
  end

  @doc """
  The level of the Salvage row an item of a type and power level takes: the best one that is not above the item, as
  the client looks it up (WildStar64 `0x1404aa7d0`). Nil for an item below the type's lowest row, and for a type
  without rows. Above 50 the rows have gaps: a power level 58 item takes the row of level 56.
  """
  @spec salvage_level(non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def salvage_level(type_id, power_level),
    do: salvage_index().levels |> Map.get(type_id, []) |> Enum.find(&(&1 <= power_level))

  @doc "Is this Item2Type one the Salvage table lists (the gear types: armour, weapons, shields, attachments, support systems, implants, decor)?"
  @spec salvage_type?(non_neg_integer()) :: boolean()
  def salvage_type?(type_id), do: MapSet.member?(salvage_index().types, type_id)

  @doc "The SalvageException row of an item, or nil (`flags` 0, 1, 3 or 5)."
  @spec salvage_exception(non_neg_integer()) :: map() | nil
  def salvage_exception(item_id), do: Map.get(salvage_index().exceptions, item_id)

  defp salvage_index do
    case :persistent_term.get({__MODULE__, :salvage_rows}, nil) do
      nil ->
        rows = Enum.filter(Store.list(:salvage), &(&1.item2TypeId != 0))

        index = %{
          types: MapSet.new(rows, & &1.item2TypeId),
          # The highest first
          levels:
            rows |> Enum.sort_by(& &1.level, :desc) |> Enum.group_by(& &1.item2TypeId, & &1.level),
          exceptions: Map.new(Store.list(:salvage_exceptions), &{&1.item2Id, &1})
        }

        if index.levels != %{}, do: :persistent_term.put({__MODULE__, :salvage_rows}, index)
        index

      index ->
        index
    end
  end

  @doc "ItemQuality row (`salvageCritChance`, `runeCostMultiplier`, `defaultRunes`, `maxRunes`), or nil."
  @spec item_quality(non_neg_integer()) :: map() | nil
  def item_quality(id), do: row(:item_qualities, id)

  @doc "ItemRuneInstance row (`definedSocketCount`, `definedSocketType00..07`, `itemSetId`, `socketCountMax`), or nil."
  @spec rune_instance(non_neg_integer()) :: map() | nil
  def rune_instance(id), do: row(:item_rune_instances, id)

  # -- harvesting, stations, trainers ------------------------------------------------

  @doc """
  What a harvest node creature needs and gives: `%{creature_id, harvesting_info_id,
  tradeskill_id, tier, tier_id, prerequisite_id, level}`, or nil when the
  creature is no harvest node. `tradeskill_id` is nil for a node that needs no
  tradeskill (quest objects to destroy, such as the Fallen Trees of "A Fiery Escape").
  """
  @spec harvest_node(non_neg_integer()) :: map() | nil
  def harvest_node(creature_id) do
    with %{tradeskillHarvestingInfoId: info_id} = c when info_id != 0 <- row(:tradeskill_creatures, creature_id),
         %{} = info <- row(:tradeskill_harvesting_infos, info_id) do
      tier = tier_row(info.tradeSkillTierId)

      %{
        creature_id: creature_id,
        harvesting_info_id: info_id,
        tier_id: info.tradeSkillTierId,
        tradeskill_id: tier && tier.tradeSkillId,
        tier: tier && tier.tier,
        prerequisite_id: info.prerequisiteId,
        level: c.minLevel
      }
    else
      _ -> nil
    end
  end

  @doc "The harvest node creatures (TradeskillCreatures rows with harvesting info)."
  def harvest_creatures, do: :tradeskill_creatures |> Store.list() |> Enum.filter(&(&1.tradeskillHarvestingInfoId != 0))

  @doc "The tradeskill a crafting station creature serves: an id, `:any`, or nil (no station)."
  @spec station(non_neg_integer()) :: non_neg_integer() | :any | nil
  def station(creature_id) do
    case row(:tradeskill_creatures, creature_id) do
      %{tradeSkillIdStation: @any} -> :any
      %{tradeSkillIdStation: 0} -> nil
      %{tradeSkillIdStation: id} -> id
      _ -> nil
    end
  end

  @doc "Can a station creature be used for `tradeskill_id`?"
  def station_serves?(creature_id, tradeskill_id) do
    case station(creature_id) do
      :any -> true
      ^tradeskill_id -> true
      _ -> false
    end
  end

  @doc "Is the creature a tradeskill trainer?"
  def trainer?(creature_id) do
    case row(:tradeskill_creatures, creature_id) do
      %{tradeSkillIdTrainer: id} -> id != 0
      _ -> false
    end
  end

  # -- achievements ----------------------------------------------------------------

  @doc """
  The reward of a tradeskill achievement (TradeskillAchievementReward):
  `%{talent_points, schematics, tradeskill_id}` or nil. The tradeskill is the
  one whose Tradeskill or TradeskillTier row has the achievement's category.
  """
  @spec achievement_reward(non_neg_integer()) :: map() | nil
  def achievement_reward(achievement_id) do
    with %{} = r <- Map.get(lookups().rewards, achievement_id),
         {:ok, %{achievementCategoryId: category}} <- Store.get(:achievements, achievement_id) do
      %{
        talent_points: r.talentPoints,
        schematics: reward_schematics(r),
        tradeskill_id: category_tradeskill(category)
      }
    else
      _ -> nil
    end
  end

  @doc "Does completing a tradeskill achievement teach the schematic (TradeskillAchievementReward)?"
  @spec taught_by_achievement?(non_neg_integer()) :: boolean()
  def taught_by_achievement?(schematic_id), do: MapSet.member?(lookups().taught, schematic_id)

  defp category_tradeskill(0), do: nil

  defp category_tradeskill(category) do
    case Map.get(lookups().categories, category) do
      ts when ts != nil -> ts
      nil -> Enum.find_value(tradeskills(), &(&1.achievementCategoryId == category && &1.id))
    end
  end

  # -- talents ---------------------------------------------------------------------

  @doc "The TradeskillTalentTier rows of a tradeskill, in tree order (by points to unlock, then id)."
  @spec talent_tiers(non_neg_integer()) :: [map()]
  def talent_tiers(tradeskill_id) do
    :tradeskill_talent_tiers
    |> Store.list()
    |> Enum.filter(&(&1.tradeSkillId == tradeskill_id))
    |> Enum.sort_by(&{&1.pointsToUnlock, &1.id})
  end

  @doc "TradeskillTalentTier row."
  def talent_tier(id), do: row(:tradeskill_talent_tiers, id)

  @doc "TradeskillBonus row."
  def bonus(id), do: row(:tradeskill_bonuses, id)

  @doc "The bonus ids a talent tier offers."
  def tier_bonuses(%{} = tier), do: for(i <- 0..4, b = Map.get(tier, :"tradeSkillBonusId0#{i}", 0), b != 0, do: b)

  @doc """
  The effects of a TradeskillBonus row, one per used slot (up to three):
  `%{bonus_id, type, tradeskill_id, item_type_id, material_type_id, value, int}`.
  `type` is the row's `tradeskillBonusEnumNN`, which is also the index of the
  client's tradeskill property (ServerProfessionModifiers); the object ids are
  the primary (tradeskill), secondary (Item2Type of the output, or a socket
  group for type 12) and tertiary (Item2Type of a material, or a grid axis for
  types 14 to 16) of the same slot; `value` and `int` its `valueNN`/`valueIntNN`.
  """
  @spec bonus_entries(non_neg_integer()) :: [map()]
  def bonus_entries(bonus_id) do
    case bonus(bonus_id) do
      nil ->
        []

      row ->
        for i <- 0..2, type = Map.get(row, :"tradeskillBonusEnum0#{i}", 0), type != 0 do
          %{
            bonus_id: bonus_id,
            type: type,
            tradeskill_id: Map.get(row, :"objectIdPrimary0#{i}", 0),
            item_type_id: Map.get(row, :"objectIdSecondary0#{i}", 0),
            material_type_id: Map.get(row, :"objectIdTertiary0#{i}", 0),
            value: Map.get(row, :"value0#{i}", 0.0) / 1,
            int: Map.get(row, :"valueInt0#{i}", 0)
          }
        end
    end
  end

  @doc "The TradeskillBonus ids granted by completing an achievement (rows with `achievementId`)."
  @spec achievement_bonuses(non_neg_integer()) :: [non_neg_integer()]
  def achievement_bonuses(achievement_id), do: Map.get(lookups().bonuses, achievement_id, [])

  @doc "All TradeskillBonus rows that are granted by an achievement."
  @spec achievement_bonus_rows() :: [map()]
  def achievement_bonus_rows, do: Enum.filter(Store.list(:tradeskill_bonuses), &(&1.achievementId != 0))

  # The lookups by key over the small tradeskill tables, built once. Where several rows share a
  # key, the first one in table order answers, as a search of the table did.
  defp lookups do
    case :persistent_term.get({__MODULE__, :lookups}, nil) do
      nil ->
        tiers = Store.list(:tradeskill_tiers)

        lookups = %{
          tiers: tiers |> Enum.group_by(& &1.tradeSkillId) |> Map.new(fn {id, rows} -> {id, Enum.sort_by(rows, & &1.tier)} end),
          categories: first_by(tiers, :achievementCategoryId, & &1.tradeSkillId),
          materials: first_by(Store.list(:tradeskill_materials), :item2IdStatRevolution, & &1),
          taught:
            for(
              r <- Store.list(:tradeskill_achievement_rewards),
              s <- reward_schematics(r),
              into: MapSet.new(),
              do: s
            ),
          rewards: first_by(Store.list(:tradeskill_achievement_rewards), :achievementId, & &1),
          bonuses: Enum.group_by(Store.list(:tradeskill_bonuses), & &1.achievementId, & &1.id)
        }

        # Static data not loaded yet: don't keep.
        if tiers != [], do: :persistent_term.put({__MODULE__, :lookups}, lookups)
        lookups

      lookups ->
        lookups
    end
  end

  defp reward_schematics(row),
    do: for(i <- 0..7, s = Map.get(row, :"tradeSkillSchematicId0#{i}", 0), s != 0, do: s)

  defp first_by(rows, key, value),
    do: Enum.reduce(rows, %{}, &Map.put_new(&2, Map.fetch!(&1, key), value.(&1)))

  defp row(table, id) do
    case Store.get(table, id) do
      {:ok, row} -> row
      _ -> nil
    end
  end
end
