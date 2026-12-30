defmodule BezgelorCore.ChallengeBags do
  @moduledoc """
  Contents of the 20 salvageable containers (Item2Type 212) offered by challenge
  reward tracks, and of the other runecrafting bags of that Item2Type (Pure,
  Divine, Gladiator's Superb, Runecrafting Starter Bag), which roll by their
  tier. RewardTrackRewards gives the bag IDs and Item2 names the tier
  and kind of reward. The pools and odds are guesses (see designed-values.md,
  "Loot bags"). Looking up a rule never rolls it.
  """

  @type rule ::
          {:crafter | :hoard, 1..5}
          | {:runecrafting, pos_integer(), Range.t(), Range.t(), Range.t()}
          | {:cache, [pos_integer()]}

  # Item2 and TradeskillMaterial: ore, leather and cloth in each quality
  # (good, excellent, superb). Hoards use the third group only.
  @materials %{
    1 => {[81_821, 81_824, 81_827], [81_822, 81_825, 81_828], [81_823, 81_826, 81_829]},
    2 => {[81_830, 81_833, 81_836], [81_831, 81_834, 81_837], [81_832, 81_835, 81_838]},
    3 => {[81_839, 81_842, 81_845], [81_840, 81_843, 81_846], [81_841, 81_844, 81_847]},
    4 => {[81_848, 81_851, 81_854], [81_849, 81_852, 81_855], [81_850, 81_853, 81_856]},
    5 => {[81_857, 81_860, 81_863], [81_858, 81_861, 81_864], [81_859, 81_862, 81_865]}
  }
  @bag_count 3..5
  @hoard_count 1..2
  @good_chance 0.70
  @excellent_chance 0.25

  @elemental 78_089..78_094
  @with_fusion 78_089..78_095

  @rules %{
    # Named tiers, since the hoards' power levels cross salvage tier boundaries.
    84_758 => {:crafter, 1},
    84_759 => {:crafter, 2},
    84_760 => {:crafter, 3},
    84_761 => {:crafter, 4},
    84_762 => {:crafter, 5},
    84_698 => {:hoard, 1},
    84_722 => {:hoard, 2},
    84_726 => {:hoard, 3},
    84_734 => {:hoard, 4},
    84_738 => {:hoard, 5},
    # Fragment ID, fragment count, sign count and eligible signs.
    83_755 => {:runecrafting, 78_096, 1..3, 2..4, @elemental},
    83_756 => {:runecrafting, 78_097, 2..4, 3..5, @elemental},
    83_757 => {:runecrafting, 78_098, 3..5, 4..6, @with_fusion},
    83_758 => {:runecrafting, 78_099, 4..6, 5..8, @with_fusion},
    83_759 => {:runecrafting, 78_100, 5..7, 6..10, @with_fusion},
    83_760 => {:runecrafting, 78_101, 6..8, 8..12, @with_fusion},
    # The runecrafting bags no reward hands out. Pure and Divine keep the Superb
    # bag's share of one basic rune of their tier (TradeskillSchematic2: 10 and
    # 12 fragments, 20 and 24 signs): 3/4 to all of its fragments, 1/2 to 3/4 of
    # its signs. The Gladiator's Superb bag rolls as the Superb bag (no PvP rune
    # material exists) and the Runecrafting Starter Bag of the first runecrafting
    # system, whose signs are retired, as the Lesser bag.
    83_761 => {:runecrafting, 78_102, 8..10, 10..15, @with_fusion},
    83_762 => {:runecrafting, 78_103, 9..12, 12..18, @with_fusion},
    85_146 => {:runecrafting, 78_101, 6..8, 8..12, @with_fusion},
    29_663 => {:runecrafting, 78_096, 1..3, 2..4, @elemental},
    # Lesser elemental runes, then the named Greater, Refined and High Fusion
    # Runes in both Item2 blocks. Whitevale offers 83756 again at 1,200 points.
    84_699 => {:cache, Enum.to_list(78_240..78_255)},
    84_727 => {:cache, Enum.to_list(80_982..80_990) ++ Enum.to_list(81_204..81_208)},
    84_735 => {:cache, Enum.to_list(80_991..81_009) ++ Enum.to_list(81_209..81_213)},
    84_739 => {:cache, Enum.to_list(81_010..81_036) ++ Enum.to_list(81_214..81_219)}
  }

  @spec rule(non_neg_integer()) :: rule() | nil
  def rule(id), do: Map.get(@rules, id)

  @doc "Is it one of the runecrafting bags?"
  @spec runecrafting?(non_neg_integer()) :: boolean()
  def runecrafting?(id), do: match?({:runecrafting, _, _, _, _}, rule(id))

  @doc """
  Every Item2 ID this module names: the bags and all they can give. The IDs are
  written here by hand, so a test checks each against the client's Item2 table.
  """
  @spec item_ids() :: [pos_integer()]
  def item_ids do
    contents =
      Enum.flat_map(@rules, fn
        {_bag, {kind, tier}} when kind in [:crafter, :hoard] ->
          {good, excellent, superb} = Map.fetch!(@materials, tier)
          if kind == :hoard, do: superb, else: good ++ excellent ++ superb

        {_bag, {:runecrafting, fragment, _, _, pool}} ->
          [fragment | Enum.to_list(pool)]

        {_bag, {:cache, runes}} ->
          runes
      end)

    Enum.uniq(Map.keys(@rules) ++ contents)
  end

  @doc "Roll once per opening and combine repeated draws into one stack per item."
  @spec roll(rule(), (-> float())) :: [{pos_integer(), pos_integer()}]
  def roll({:crafter, tier}, rand) do
    {good, excellent, superb} = Map.fetch!(@materials, tier)

    draws(pick(@bag_count, rand), fn ->
      roll = rand.()

      cond do
        roll < @good_chance -> pick(good, rand)
        roll < @good_chance + @excellent_chance -> pick(excellent, rand)
        true -> pick(superb, rand)
      end
    end)
  end

  def roll({:hoard, tier}, rand) do
    {_, _, superb} = Map.fetch!(@materials, tier)
    [{pick(superb, rand), pick(@hoard_count, rand)}]
  end

  def roll({:runecrafting, fragment, fragments, signs, pool}, rand) do
    stack = {fragment, pick(fragments, rand)}
    [stack | draws(pick(signs, rand), fn -> pick(pool, rand) end)]
  end

  def roll({:cache, runes}, rand), do: [{pick(runes, rand), 1}]

  defp draws(count, draw) do
    1..count |> Enum.frequencies_by(fn _ -> draw.() end) |> Enum.sort()
  end

  # :rand.uniform/0 can return 1.0.
  defp pick(pool, rand) do
    size = Enum.count(pool)
    Enum.at(pool, min(trunc(rand.() * size), size - 1))
  end
end
