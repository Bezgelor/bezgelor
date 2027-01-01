defmodule BezgelorWorld.Harvest.Yields do
  @moduledoc """
  What a harvest node gives (pure). No client table says what a node drops (the
  retail server's loot tables are lost), so the yields are **designed** from
  the client's supply satchel materials (TradeskillMaterial, by category and
  display order) and the node's TradeskillHarvestingInfo tier:

  | Tradeskill | Primary (always, 2-4) | Secondary (25%, 1) | Rare (5%, 1) |
  |---|---|---|---|
  | Mining (13) | the tier's ore chunk: Iron, Titanium, Platinum, Xenocite, Galactium | its crystal: Luminite, Zyphyrite, Hydrogem, Shadeslate, Novacite | its gem: Quartz, Sapphire, Diamond, Chrysalus, Starshard |
  | Relic Hunter (18) | the tier's Omni-Plasm: Standard to Kinetic | its Eldan part: Transformer to Acceleron | a reclaimed Eldan relic (tiers 2-5) |
  | Survivalist (15) | the tier's wood: Knotted Heartwood, Ironbark, Ancient, Augmented Hardwood, Primal Hardwood | - | - |
  | Farmer (20) | the plant of the node's look (Spirovine, Yellowbell, ...: one Creature2 display group per plant); an overgrown node (TradeskillHarvestingInfo 169-188) gives 3-6 | the plant's own seeds: 10%, overgrown 50% (`seeds/1`) | - |

  An ore or relic node's primary count follows its health instead of 2-4: retail spawned
  each with 2 to 5 steps of health (`BezgelorData.NodeHealthSteps`), and it gives 2 chunks
  at 2 steps, 3-4 at 3, 4-5 at 4 and 5 at 5 (`table/1`, from `:max_health` on the node).

  Item ids are the materials' `item2IdStatRevolution` (what the satchel
  holds). Nodes without a gathering tradeskill (quest objects to destroy, such
  as the Fallen Trees) give nothing. The ranges and chances are designed
  (`docs/design/designed-values.md`, Tradeskills).
  """

  @mining_id 13
  @survivalist_id 15
  @relic_id 18
  @farmer_id 20

  @primary {2, 4}
  @overgrown {3, 6}
  @secondary_chance 0.25
  @rare_chance 0.05

  # {primary, secondary, rare} by tier
  @mining %{
    1 => {81_821, 81_822, 81_823},
    2 => {81_830, 81_831, 81_832},
    3 => {81_839, 81_840, 81_841},
    4 => {81_848, 81_849, 81_850},
    5 => {81_857, 81_858, 81_859}
  }
  @relic %{
    1 => {14_781, 14_774, nil},
    2 => {14_782, 14_775, 14_987},
    3 => {14_783, 14_776, 14_992},
    4 => {14_784, 14_777, 14_997},
    5 => {16_565, 14_778, 15_002}
  }
  @survivalist %{1 => {14_700, nil, nil}, 2 => {14_701, nil, nil}, 3 => {14_702, nil, nil}, 4 => {14_703, nil, nil}, 5 => {14_704, nil, nil}}

  # The herb of a farm node by the node creature's Creature2 display group: each of the twenty
  # herbs of the supply satchel (TradeskillMaterialCategory "Herbs and Produce") has its own
  # group, shared by its two plain nodes and its overgrown one. Mushroom nodes (Growthshroom,
  # Harvestshroom, Renewshroom) have other groups and give nothing. No node or item name is read,
  # so the language of the text table does not matter (derived: each group was matched to its herb
  # through the English node and item names, 60 of 60 nodes).
  @herbs %{
    27_489 => 3_908,
    27_488 => 12_815,
    27_491 => 12_816,
    27_505 => 14_181,
    27_529 => 14_196,
    27_519 => 14_203,
    27_526 => 14_426,
    27_521 => 14_615,
    27_510 => 14_649,
    27_524 => 15_482,
    27_516 => 15_624,
    27_525 => 15_626,
    27_512 => 15_628,
    27_506 => 15_630,
    27_520 => 15_632,
    27_515 => 15_634,
    27_518 => 15_640,
    27_514 => 15_642,
    27_517 => 15_647,
    27_509 => 15_771
  }
  # Each herb's seeds, the item to plant in a garden (Item2 of category 104 whose spell sows that herb, effect
  # HousingPlantSeed). Derived: matched through the English names, 20 of 20.
  @seeds %{
    3_908 => 4_687,
    12_815 => 4_685,
    12_816 => 4_686,
    14_181 => 14_182,
    14_196 => 14_197,
    14_203 => 14_204,
    14_426 => 14_427,
    14_615 => 14_616,
    14_649 => 15_646,
    15_482 => 15_483,
    15_624 => 15_625,
    15_626 => 15_627,
    15_628 => 15_629,
    15_630 => 15_631,
    15_632 => 15_633,
    15_634 => 15_635,
    15_640 => 15_641,
    15_642 => 15_643,
    15_647 => 15_648,
    15_771 => 15_772
  }
  # "Farmers gather plants and their seeds" (client text 235999); retail gave them more often from an overgrown
  # plant, not always (GitHub #1790). No source says how often: both chances are designed.
  @seed_chance 0.1
  @overgrown_seed_chance 0.5
  # TradeskillHarvestingInfo 169-188: the overgrown nodes ("Giant Growth"), one per herb.
  @overgrown_infos 169..188

  @doc "The table of a node: `{primary, secondary, rare, primary_range}` or nil (gives nothing)."
  @spec table(map() | nil) :: {non_neg_integer(), non_neg_integer() | nil, non_neg_integer() | nil, {pos_integer(), pos_integer()}} | nil
  def table(%{tradeskill_id: @mining_id, tier: tier} = node), do: with_range(Map.get(@mining, tier), primary_range(node))
  def table(%{tradeskill_id: @relic_id, tier: tier} = node), do: with_range(Map.get(@relic, tier), primary_range(node))
  def table(%{tradeskill_id: @survivalist_id, tier: tier}), do: with_range(Map.get(@survivalist, tier), @primary)

  def table(%{tradeskill_id: @farmer_id, creature_id: creature_id} = node) do
    with {:ok, %{display_group_id: group}} <- BezgelorData.Store.get(:creatures, creature_id),
         {:ok, item} <- Map.fetch(@herbs, group) do
      {item, nil, nil,
       if(Map.get(node, :harvesting_info_id) in @overgrown_infos, do: @overgrown, else: @primary)}
    else
      _ -> nil
    end
  end

  def table(_node), do: nil

  @doc "The seeds a plant node can give besides its herb, `{item_id, chance}`, or nil (no plant)."
  @spec seeds(map() | nil) :: {pos_integer(), float()} | nil
  def seeds(%{tradeskill_id: @farmer_id} = node) do
    with {herb, _, _, _} <- table(node),
         {:ok, seeds} <- Map.fetch(@seeds, herb) do
      overgrown? = Map.get(node, :harvesting_info_id) in @overgrown_infos
      {seeds, if(overgrown?, do: @overgrown_seed_chance, else: @seed_chance)}
    else
      _ -> nil
    end
  end

  def seeds(_node), do: nil

  # An ore or relic node gives as many chunks as its health has steps (BezgelorData.NodeHealthSteps), up to one
  # more: 2 steps 2, 3 steps 3-4, 4 steps 4-5, 5 steps 5. Fitted to chunks counted on retail recordings (2 from
  # nodes broken with 1,225 to 1,442 damage, 4 or 5 from 2,036 to 2,754); designed. A node of unknown steps keeps
  # the general range.
  @chunks_by_steps %{2 => {2, 2}, 3 => {3, 4}, 4 => {4, 5}, 5 => {5, 5}}

  defp primary_range(%{creature_id: creature_id, max_health: max_health}) do
    case BezgelorData.NodeHealthSteps.multiple(creature_id, max_health) do
      k when is_integer(k) -> Map.fetch!(@chunks_by_steps, k)
      nil -> @primary
    end
  end

  defp primary_range(_node), do: @primary

  defp with_range(nil, _range), do: nil
  defp with_range({p, s, r}, range), do: {p, s, r, range}

  @doc """
  Roll a node's yield: `[%{kind: :item, item_id, count, quality, source: :harvest}]`.
  `rand` returns a float in [0, 1). `opts` may set another `primary_range` (`{low, high}`) and
  `secondary_chance` (an active relic node's, `BezgelorWorld.Zone.ActiveRelicNodes`).
  """
  @spec roll(map() | nil, (-> float()), keyword()) :: [map()]
  def roll(node, rand \\ &:rand.uniform/0, opts \\ []) do
    case table(node) do
      nil ->
        []

      {primary, secondary, rare, range} ->
        {low, high} = Keyword.get(opts, :primary_range, range)
        secondary_chance = Keyword.get(opts, :secondary_chance, @secondary_chance)

        [
          drop(primary, low + trunc(rand.() * (high - low + 1))),
          if(secondary && rand.() < secondary_chance, do: drop(secondary, 1)),
          if(rare && rand.() < @rare_chance, do: drop(rare, 1)),
          roll_seeds(seeds(node), rand)
        ]
        |> Enum.reject(&is_nil/1)
    end
  end

  defp roll_seeds({seeds, chance}, rand), do: if(rand.() < chance, do: drop(seeds, 1))
  defp roll_seeds(nil, _rand), do: nil

  defp drop(item_id, count) do
    quality =
      case BezgelorData.Store.get(:items, item_id) do
        {:ok, item} -> Map.get(item, :quality_id, 2)
        _ -> 2
      end

    %{kind: :item, item_id: item_id, count: count, quality: quality, source: :harvest}
  end
end
