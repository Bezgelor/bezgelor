defmodule BezgelorWorld.Crafting.LootBags do
  @moduledoc """
  What a loot bag gives when it is opened. The client opens one with a right-click
  or the Salvage button (ClientItemUseLootBag); the server takes the bag and gives
  its contents. The loot bag item types are 449 (Loot Bag), 450 (Dye Loot Bag) and
  451 (Housing Decor Loot Chest). No client table holds what a bag contains, so
  every entry here is **designed** (`docs/design/designed-values.md`, "Loot bags").

  A loot bag with no entry here is refused by `BezgelorWorld.Crafting.Salvage`
  and stays in the bags (`bag_type?/1`). The challenge reward containers of
  type 212 use `BezgelorCore.ChallengeBags` before the ordinary salvage roll.

  Listed: Protostar's Revolutionary Rucksack 1-10 (80875-80884, required levels
  3, 5, 7, 10, 15, 20, 25, 30, 40, 50). A Veteran starts with the first one
  (CharacterCreation), a Novice gets it from a quest. Each holds the next
  rucksack and credits, 25 x the bag's required level squared copper (twenty kills of its level at the 1.25 x
  level^2 kill credits); the first also holds the two provisional mount
  licences (Velocirex 49854, Equivar 49979), as the 2016 notes say the
  rucksack gives provisional licences at level 3. Basis: the licences
  derived, everything else designed.

  Listed: the two Sacks of Service Tokens (84946 small, 84949 hefty; the
  tooltips say "a small quantity" and "a moderate quantity"). Each holds service
  tokens, the account currency (AccountCurrencyType 9, "Service Token"), on the
  account. The amounts are designed, the owner's call: 30 and 140, the small and
  moderate service-token bundles of the client's AccountItem table.

  Listed: the three Daily Reward
  OmniBits bags, Packet 84948 ("a moderate sum"), Satchel 84947 ("a goodly amount") and Bag 84623 ("a random
  amount"), which hold OmniBits, the account currency (AccountCurrencyType 6). The client holds no amount, so
  the amounts are designed, the owner's call: 25, 50 and (the random one, fixed) 20. They were refused and kept
  before (reports 1514, 1800).

  Listed: every housing decor chest (`decor_chest/1`, `BezgelorData.Store.decor_chest/1`). The items they
  give go to the bags, decor and FABkits alike: the player sends decor from the bags to the crate (the client's
  `ItemSentToCrate`), and the Shardspire Canyon FABKit Unlock gives an account item. Their contents are
  reference (archived Jabbithole pages: the Quaint and Adventurer's Furniture Sets, the Feretory of
  Fascinating Furnishings), derived (the Train Sets, the Shardspire unlock, Elby's Decor Bag) or a guess (the Housing Decor Bag,
  the Outdoor Furniture Set, the Collection of Capital Chattel, the Spring bags) (designed-values.md, "Loot
  bags"). The same list holds the Expedition Supplies (loot bags of decor and dyes, 55396-55398 and their later
  rows 92630-92632): one item per open, weighted by the archived Jabbithole pages' records.

  Listed: two Daily Rewards bags whose contents follow the opener's level (`level_bag/1`, `for_level/2`). The
  Plump Purse (84942, "A bag of money!", from login day 17) gives 125 x level squared copper, a hundred kills
  at the opener's level (1.25 x level^2 kill credits); the client names no amount, so it is a designed guess.
  The Nexus Survival Kit (83615, login day 1) gives five VendiShots and five food of the highest step the
  opener can use, and five Go Juice (14892): the items of a pre-launch PTR report (Salted Steak and VendiShot
  Mk. V, the level-20 step of their ladders), the step by level our guess. The Assorted Runecrafting Bag
  (83667, "a random assortment of runecrafting supplies", login day 14 and every ten days after) rolls as the
  challenge Runecrafting Bag (`BezgelorCore.ChallengeBags`) of the highest rune tier the opener can use; the
  client gives no contents, so that is a designed guess. The Runecrafting Bag (85262, "an assortment of
  Runecrafting components", a loot bag no reward hands out) rolls the same way.

  Listed: the Crafting Material Bag (83634, "Filled with useful crafting materials."). It rolls as the
  challenge Crafter's Bag of the opener's level step; nothing records its contents, so that is a designed guess.

  Listed: the Fruit Basket (47155, a reward of the quest Guardians of the Grove). It rolls as the challenge Crafter's
  Bag of the top step and holds a Superb Runecrafting Bag besides (`@rolled_bags`): a designed guess, no record of its
  contents was found.

  Listed: the Chest of Crafting Components (44094), the reward of nine quests of level 50 (Northern Wastes and
  Star-Comm Basin). It rolls as the challenge Crafter's Bag of the top step (`@rolled_bags`): a designed guess.

  Listed: the Prestigious Bag of Signs (73833) and the Prestigious Bag of Fragments (73834), which vendors sell for
  Prestige (`@rolled_bags`): 24 to 30 signs, each drawn for itself, and 10 to 12 Pure Rune Fragments, both designed
  guesses.

  Listed: Daily Rewards bags that pay one character currency (`currency_bag/1`), in the amount a player wiki of
  the live game gives. Their tooltips name the currency and no amount.

  Listed: the eight path Upgrade Kits (49993-50000), the PathReward items of path levels 15 and 30 (`path_kit/1`).
  Each gives two items on every open: at 15 its path's AMP Power Upgrade and a Festival Tier 3 FABkit, at 30 its
  path's Ability Tier Point Unlock and its 14-slot bag. Reference: the Contains tabs of the archived Jabbithole
  pages of the Soldier, Scientist and Explorer kits; the Settler's two kits have no archived page and take the
  Settler's items of the same Item2 blocks (derived).

  Listed: the two Winterfest run rewards and the Proto-Bow Collection. One roll gives one kind of item, no
  currency (`roll_pick/3`): the Winterfest Promotional Pack (85133, silver) gives 2 x Proto-Bow Collection, 5 x
  Winterfest Cider (85114), a Winterfest Festive Emblem or a Winterfest Sno-Blo-Matic; the Winterfest Bonus Bag (85134, gold) gives a
  Superb Winterfest hat in the opener's own armour class or Papa Phineas's Jacket; a Proto-Bow Collection (85108)
  gives one of the six Proto-Bows (85102 to 85107). What was seen is in the recordings (6 and 4 openings); the
  weights, the hats of other armour classes and levels and the equal chance of the six bows are our choice
  (`docs/design/designed-values.md`, "Winterfest bags").

  Listed: the eight class weapon chests (`@weapon_chests`). Each gives the one costume weapon of its set for the
  opener's class, as its tooltip says (one weapon of the set for your class). The tooltip of 74920 says Augmentor,
  the client's other name for the Techno-Phage weapons (achievement 6856). The tooltip of 74927 says Mercenary; its
  set is taken from the chest's name and the item ids beside it.
  """

  alias BezgelorCore.ChallengeBags
  alias BezgelorData.{Loot, Store}
  alias BezgelorWorld.Loot.BossBags

  @bag_types [449, 450, 451]
  @rucksacks [80_875, 80_876, 80_877, 80_878, 80_879, 80_880, 80_881, 80_882, 80_883, 80_884]
  @licences [{49_854, 1}, {49_979, 1}]
  @credits_per_level_squared 25
  @service_token 9
  @token_sacks %{84_946 => 30, 84_949 => 140}
  @omnibit 6
  @omnibit_bags %{84_948 => 25, 84_947 => 50, 84_623 => 20}

  # The Daily Rewards bags that pay a character currency: {CurrencyType, amount}. The amounts are those of the
  # WildStar Wiki (wildstar.fandom.com), whose pages were written on 4 November 2017 while the game was live.
  # The pages name one amount and no level; that it is the same for everyone is our reading.
  @currency_bags %{
    # Elder Gem Voucher; a player's sum of 200 login days (Reddit, 10 February 2016) fits: 300 Elder Gems
    83_618 => {3, 15},
    # Crafting Vouchers; the same player's sum is higher: 5000 in 200 days, about 250 a bag
    84_945 => {4, 200},
    # Renown Certificate; no second source
    84_943 => {2, 2100},
    # Medal of Glory; the player's sum of Glory (1000 in 200 days, six medals) does not settle it
    84_944 => {7, 50}
  }

  # The Daily Rewards bags whose contents follow the opener's level.
  @level_bags %{
    84_942 => :plump_purse,
    83_615 => :survival_kit,
    83_634 => :material_bag,
    83_667 => :runecrafting_bag,
    85_262 => :runecrafting_bag
  }
  # The Plump Purse: a hundred kills at the opener's level, at 1.25 x level^2 copper a kill.
  @purse_credits_per_level_squared 125
  # The Nexus Survival Kit. A pre-launch report from the free-to-play PTR ("Notes from Nexus", 2015-08-19)
  # found "5 Salted Steaks, 5 Vendishot Mk V (medkits), and 5 Go Juice" in one. Salted Steak (81911) and
  # VendiShot Mk. V (81921) are the level-20 step of two Item2 ladders, VendiShot Mk. I-X (81917-81926) and
  # food (81907-81916, Unflavored Jerky to Cold Pasta), whose steps require these levels. The kit gives five
  # of the highest step of each ladder the opener can use (the step by level is our guess) and five Go Juice.
  @kit_steps [1, 5, 10, 15, 20, 25, 30, 35, 40, 45]
  @kit_ladders [81_917, 81_907]
  @kit_count 5
  @go_juice 14_892
  # ALL the weights of these bags are this one table (a later find is a data change only).
  # The Winterfest run rewards and the Proto-Bow Collection: {weight, alternatives}. An alternative is
  # {item, count}; one chosen with equal chance when a group holds several. :hat is the opener's hat;
  # {:class_weapon, ids} is the costume weapon of the opener's class among ids.
  @promo_pack 85_133
  @bonus_bag 85_134
  @proto_bow_collection 85_108
  @proto_bows [85_102, 85_103, 85_104, 85_105, 85_106, 85_107]
  # Chests that give the one costume weapon of the opener's class: chest => its six weapons (Item2Type 192)
  @weapon_chests %{
    74_763 => 74_757..74_762,
    74_899 => 74_893..74_898,
    74_906 => 74_900..74_905,
    74_913 => 74_907..74_912,
    74_920 => 74_914..74_919,
    74_927 => 74_921..74_926,
    85_030 => 85_024..85_029,
    89_031 => 74_907..74_912
  }
  @pick_bags Map.merge(
               %{
                 @promo_pack => [
                   {4, [{85_108, 2}]},
                   {1, [{85_114, 5}]},
                   {1, [{50_448, 1}]},
                   {1, [{50_436, 1}]}
                 ],
                 @bonus_bag => [{3, :hat}, {1, [{84_811, 1}]}],
                 @proto_bow_collection => [{1, Enum.map(@proto_bows, &{&1, 1})}]
               },
               Map.new(@weapon_chests, fn {chest, weapons} ->
                 {chest, [{1, {:class_weapon, weapons}}]}
               end)
             )
  # The Winterfest hats: the first item of each level step (required level, Superb 50 down to plain 10); in a
  # step the items are Carouser's Cap, Carouser's Hat, Reveler's Cap, Reveler's Cover, Reveler's Hat,
  # Merrymaker's Cap, Merrymaker's Cover. Cap is the assault hat and Cover the support hat (seen); heavy armour
  # has no Cover, so its two hats are Cap and Hat (inferred).
  @hat_steps [{50, 85_494}, {40, 85_501}, {30, 85_508}, {20, 85_515}, {10, 85_522}]
  @hat_offsets %{heavy: [0, 1], medium: [2, 3], light: [5, 6]}
  # Class.startingItemProficiencies: bit value 2 heavy, 4 medium, 8 light armour
  @armour_bits [{2, :heavy}, {4, :medium}, {8, :light}]

  # The Assorted Runecrafting Bag and the Runecrafting Bag (85262). The client's runes of each tier, Lesser
  # to Superb, require these levels (Item2, for example the Fire Rune: Critical Hit of each tier, 78240-78320).
  # The bags roll as the challenge Runecrafting Bag of the highest tier the opener can use (83755-83760,
  # Lesser to Superb): our guess.
  @rune_tier_levels [0, 10, 20, 30, 40, 50]
  @rune_bags 83_755..83_760

  # The Crafting Material Bag rolls as the challenge Crafter's Bag (84758-84762, Novice to Expert) of the step
  # these levels give: our guess. Novice serves every level below the second step.
  @material_levels [0, 20, 30, 40, 50]
  @material_bags 84_758..84_762

  # Bags of level 50 that open with one roll of `BezgelorCore.ChallengeBags` and may hold more besides:
  # bag => {rule, items}. All of it our guess (designed-values.md, "Loot bags").
  @rolled_bags %{
    # Fruit Basket: three to five crafting materials of the top step (Crafter's Bag 84762), a Superb Runecrafting Bag
    47_155 => {ChallengeBags.rule(84_762), [{83_760, 1}]},
    # Chest of Crafting Components of the level 50 quests: three to five crafting materials of the top step
    44_094 => {ChallengeBags.rule(84_762), []},
    # Prestigious Bag of Signs, 1,000 Prestige: signs of every element and of Fusion (without Fusion: 78_089..78_094)
    73_833 => {{:signs, 24..30, 78_089..78_095}, []},
    # Prestigious Bag of Fragments, 1,250 Prestige: Pure Rune Fragments, as many as a Pure Runecrafting Bag's
    73_834 => {{:fragments, 78_102, 10..12}, []}
  }

  # The path Upgrade Kits, the PathReward items of path levels 15 and 30, in PathType order (Soldier, Settler,
  # Scientist, Explorer). Each open gives both items: the archived Jabbithole pages (snapshots of 2015-03-17)
  # record each of a kit's two items in half of its recorded openings. The Settler's kits (49994, 49998) have
  # no archived page; theirs are the Settler's items of the same Item2 blocks (derived).
  @path_kits %{
    # Path level 15: the path's AMP Power Upgrade (49985-49988) and a Festival Tier 3 FABkit (20587).
    49_993 => [{49_985, 1}, {20_587, 1}],
    49_994 => [{49_986, 1}, {20_587, 1}],
    49_995 => [{49_987, 1}, {20_587, 1}],
    49_996 => [{49_988, 1}, {20_587, 1}],
    # Path level 30: the path's Ability Tier Point Unlock (49989-49992) and its 14-slot bag (19274-19277:
    # The Colonel's Satchel, The Mayor's Briefcase, The Doctor's Baggage, The Founder's Suitcase).
    49_997 => [{49_989, 1}, {19_274, 1}],
    49_998 => [{49_990, 1}, {19_275, 1}],
    49_999 => [{49_991, 1}, {19_276, 1}],
    50_000 => [{49_992, 1}, {19_277, 1}]
  }

  # Each tier repeats eleven named bags in this Item2 slot order. The eight crates follow.
  @gear_slots {43, 57, 58, 60, 5, 6, 4, 3, 2, 1, 20}
  @gear_upgrade 0.10

  # The accessory bags take none from the world-drop pool. In each Item2 set the accessories precede the class weapon
  # by these offsets. Level six has only shield and implant there, with the other two in
  # separate blocks in the same order as the weapons, keyed by {slot, quality}.
  @accessory_offsets %{43 => 4, 57 => 3, 58 => 2, 60 => 1}
  @level_six_blocks %{{57, 3} => 89_050, {57, 4} => 89_074, {58, 3} => 89_116, {58, 4} => 89_164}

  # A voucher's tooltip names an amount and what it is of ("Contains 500 Renown", "Right-click to claim
  # 50,000 Renown!"). Character currencies by CurrencyType id (the client's: BezgelorDb.Inventory.currency_field/1)
  # and the currency items the Chase events sell for (the item has the currency's name).
  @voucher_currencies %{"renown" => 2, "elder gems" => 3, "crafting vouchers" => 4, "prestige" => 5, "glory" => 7}
  @voucher_items ["eko chit", "cogs sim-card", "big game buck", "krogg kash"]
  @voucher ~r/(\d[\d,]*)\s+(Renown|Elder Gems|Crafting Vouchers|Prestige|Glory|Eko Chits|CoGS Sim-Cards|Big Game Bucks|Krogg Kash)\b/i

  @type gear :: {pos_integer() | :crate, pos_integer(), pos_integer()}
  @type level_bag ::
          :plump_purse | :survival_kit | :runecrafting_bag | :material_bag | {:bit_of_money, pos_integer()}
  @type contents :: %{
          optional(:pick) => [
            {pos_integer(), :hat | {:class_weapon, Range.t()} | [{pos_integer(), pos_integer()}]}
          ],
          optional(:challenge) => ChallengeBags.rule(),
          optional(:omnibits) => non_neg_integer(),
          optional(:boss) => pos_integer(),
          optional(:by_level) => level_bag(),
          optional(:gear) => gear(),
          optional(:chest) => %{
            open: :all | :one,
            contents: [{pos_integer(), pos_integer()}],
            account_items: [pos_integer()]
          },
          items: [{non_neg_integer(), pos_integer()}],
          credits: non_neg_integer(),
          tokens: non_neg_integer(),
          currencies: [{pos_integer(), pos_integer()}],
          dye: nil | {:item, pos_integer()} | {:named, [pos_integer()]} | {:cost, float()}
        }

  @doc "Is this Item2Type a loot bag type (a bag, a dye bag or a decor chest)?"
  @spec bag_type?(integer() | nil) :: boolean()
  def bag_type?(type_id), do: type_id in @bag_types

  @doc "Is this Item2Type a box type of Item2 category 138 (PvP chest, tradeskill bag, loot bag, dye bag, decor chest)?"
  @spec container_type?(integer() | nil) :: boolean()
  def container_type?(type_id), do: type_id in 447..451

  @doc "The account currency a token sack gives (AccountCurrencyType 9, Service Token)."
  @spec service_token() :: pos_integer()
  def service_token, do: @service_token

  @doc "The account currency the OmniBits bags give (AccountCurrencyType 6, OmniBits)."
  @spec omnibit() :: pos_integer()
  def omnibit, do: @omnibit

  # The OmniBits a designed OmniBits bag gives, or nil.
  defp omnibits_of(item_id), do: Map.get(@omnibit_bags, item_id)

  @doc """
  The contents of a loot bag, or nil when no rule names them: a designed bag (the rucksacks, the token
  sacks, challenge rewards, the OmniBits bags, the world bosses' bags), a voucher (`voucher/1`) or a dye bag (`dye_bag/1`).
  """
  @spec contents(non_neg_integer()) :: contents() | nil
  def contents(id) when id in 85_149..85_244 do
    case Store.get(:items, id) do
      {:ok, %{type_id: 449, power_level: level, quality_id: quality}} ->
        slot = if id >= 85_237, do: :crate, else: elem(@gear_slots, rem(id - 85_149, 11))

        %{
          items: [],
          credits: 0,
          tokens: 0,
          currencies: [],
          dye: nil,
          gear: {slot, level, quality}
        }

      _ ->
        nil
    end
  end

  def contents(id) when is_map_key(@pick_bags, id),
    do: %{
      items: [],
      credits: 0,
      tokens: 0,
      currencies: [],
      dye: nil,
      pick: Map.fetch!(@pick_bags, id)
    }

  def contents(id) when is_map_key(@rolled_bags, id) do
    {rule, items} = Map.fetch!(@rolled_bags, id)
    %{challenge: rule, items: items, credits: 0, tokens: 0, currencies: [], dye: nil}
  end

  # A world boss's bag: rolled for the opener by `Loot.BossBags`, `boss` is the boss's public event.
  def contents(id) when id in 85_082..85_093 do
    if event_id = BossBags.event_of(id),
      do: %{items: [], credits: 0, tokens: 0, currencies: [], dye: nil, boss: event_id}
  end

  def contents(item_id) do
    case {Enum.find_index(@rucksacks, &(&1 == item_id)), Map.get(@token_sacks, item_id),
          omnibits_of(item_id)} do
      {nil, nil, nil} ->
        challenge_bag(item_id) || decor_chest(item_id) || level_bag(item_id) || path_kit(item_id) ||
          currency_bag(item_id) || voucher(item_id) ||
          dye_bag(item_id) || dye_collection(item_id)

      {nil, nil, omnibits} ->
        %{items: [], credits: 0, tokens: 0, currencies: [], dye: nil, omnibits: omnibits}

      {nil, tokens, _} ->
        %{items: [], credits: 0, tokens: tokens, currencies: [], dye: nil, omnibits: 0}

      {index, _, _} ->
        next = Enum.at(@rucksacks, index + 1)
        extra = if index == 0, do: @licences, else: []
        items = if(next, do: [{next, 1}], else: []) ++ extra

        %{
          items: items,
          credits: @credits_per_level_squared * required_level(item_id) ** 2,
          tokens: 0,
          currencies: [],
          dye: nil,
          omnibits: 0
        }
    end
  end

  defp challenge_bag(id) do
    with rule when not is_nil(rule) <- ChallengeBags.rule(id),
         {:ok, %{type_id: 212}} <- Store.get(:items, id) do
      %{challenge: rule, items: [], credits: 0, tokens: 0, currencies: [], dye: nil}
    else
      _ -> nil
    end
  end

  @doc "A path Upgrade Kit (49993-50000): its path's upgrade and its second item, or nil."
  @spec path_kit(non_neg_integer()) :: contents() | nil
  def path_kit(item_id) do
    case Map.get(@path_kits, item_id) do
      nil -> nil
      items -> %{items: items, credits: 0, tokens: 0, currencies: [], dye: nil}
    end
  end

  @doc """
  A bag whose contents follow the opener's level (the Daily Rewards' Plump Purse, Nexus Survival Kit, Crafting
  Material Bag and Assorted Runecrafting Bag, and the Runecrafting Bag 85262), or nil: `by_level` names it, and `for_level/2`
  gives its contents once the level is known.
  """
  @spec level_bag(non_neg_integer()) :: contents() | nil
  def level_bag(item_id) do
    case Map.get(@level_bags, item_id) do
      nil -> nil
      kind -> %{items: [], credits: 0, tokens: 0, currencies: [], dye: nil, by_level: kind}
    end
  end

  @doc """
  What a level bag gives an opener of `level`: `{items, credits}` for the Plump Purse (125 x level^2 copper)
  and the Nexus Survival Kit (five VendiShots and five food of the opener's step, Mk. I and Unflavored Jerky at
  levels 1-4 up to Mk. X and Cold Pasta from 45, and five Go Juice); `{:challenge, rule}` for the Assorted
  Runecrafting Bag and the Runecrafting Bag, the roll of the challenge Runecrafting Bag of the opener's rune
  tier (Lesser below level 10, Normal from 10, Greater from 20, Refined from 30, High from 40, Superb from 50);
  the same for the Crafting Material Bag, the roll of the challenge Crafter's Bag of the opener's step (Novice
  below level 20, Apprentice from 20, Journeyman from 30, Artisan from 40, Expert from 50);
  `{[], amount x level}` copper for "a bit of money" (`voucher/1`, the Expedition Merits).
  """
  @spec for_level(level_bag(), non_neg_integer()) ::
          {[{pos_integer(), pos_integer()}], non_neg_integer()}
          | {:challenge, ChallengeBags.rule()}
  def for_level(:runecrafting_bag, level) do
    tier = max(Enum.count(@rune_tier_levels, &(&1 <= level)) - 1, 0)
    {:challenge, ChallengeBags.rule(Enum.at(@rune_bags, tier))}
  end

  def for_level(:material_bag, level) do
    step = max(Enum.count(@material_levels, &(&1 <= level)) - 1, 0)
    {:challenge, ChallengeBags.rule(Enum.at(@material_bags, step))}
  end

  def for_level(:plump_purse, level),
    do: {[], @purse_credits_per_level_squared * max(level, 1) ** 2}

  def for_level({:bit_of_money, amount}, level), do: {[], amount * max(level, 1)}

  def for_level(:survival_kit, level) do
    step = max(Enum.count(@kit_steps, &(&1 <= level)) - 1, 0)
    {Enum.map(@kit_ladders, &{&1 + step, @kit_count}) ++ [{@go_juice, @kit_count}], 0}
  end

  @doc """
  Roll one result of a `pick` bag for a character (`%{class, level}`): a group by weight, then one of its
  alternatives with equal chance. `:hat` is the opener's Winterfest hat; `{:class_weapon, ids}` is the costume
  weapon of the opener's class among `ids`; `[]` when the class has none. Returns `[{item_id, count}]`.
  `rand` returns a float in [0, 1).
  """
  @spec roll_pick(
          [{pos_integer(), :hat | {:class_weapon, Range.t()} | [{pos_integer(), pos_integer()}]}],
          %{class: integer() | nil, level: integer()},
          (-> float())
        ) ::
          [{pos_integer(), pos_integer()}]
  def roll_pick(groups, %{class: class, level: level}, rand) do
    total = groups |> Enum.map(&elem(&1, 0)) |> Enum.sum()
    point = rand.() * total

    {_, alternatives} =
      Enum.reduce_while(groups, {point, nil}, fn {weight, alts}, {left, _} ->
        if left < weight, do: {:halt, {0, alts}}, else: {:cont, {left - weight, alts}}
      end)

    alternatives =
      case alternatives do
        :hat -> Enum.map(hats(class, level), &{&1, 1})
        {:class_weapon, ids} -> for id <- ids, usable_by_class?(id, class), do: {id, 1}
        list -> list
      end

    case alternatives do
      [] -> []
      _ -> [Enum.at(alternatives, min(trunc(rand.() * length(alternatives)), length(alternatives) - 1))]
    end
  end

  # Ask BezgelorCore.ItemClass whether the mask allows the class.
  defp usable_by_class?(item_id, class) when is_integer(class) and class > 0 do
    case Store.get(:items, item_id) do
      {:ok, %{class_required: mask}} when is_integer(mask) -> BezgelorCore.ItemClass.allows?(mask, class)
      _ -> false
    end
  end

  defp usable_by_class?(_item_id, _class), do: false

  @doc """
  Is this item decor that the Winterfest Promotional Pack gave (its own decor, the Festive Emblem and the
  Sno-Blo-Matic)? Only that decor is sent straight to the crate after an opening (the recording says "sent to
  your Crate"); decor from any other bag stays in the bags.
  """
  @spec pack_decor?(non_neg_integer()) :: boolean()
  def pack_decor?(item_id) do
    ids =
      for {_, alts} <- Map.fetch!(@pick_bags, @promo_pack), is_list(alts), {id, _} <- alts, do: id

    item_id in ids and BezgelorData.Housing.item_decor(item_id) != nil
  end

  @doc "The weights of a pick bag's table, `[{weight, alternatives}]` (for the checks of the documentation)."
  @spec pick_table(non_neg_integer()) :: [
          {pos_integer(), :hat | {:class_weapon, Range.t()} | [{pos_integer(), pos_integer()}]}
        ]
  def pick_table(bag_id), do: Map.fetch!(@pick_bags, bag_id)

  @doc "The armour class (`:heavy`, `:medium`, `:light`) of a character class, from its item proficiencies."
  @spec armour_class(integer() | nil) :: :heavy | :medium | :light
  def armour_class(class) do
    mask = BezgelorData.Loot.class_proficiency(class)

    Enum.find_value(@armour_bits, :light, fn {bit, name} ->
      if Bitwise.band(mask, bit) != 0, do: name
    end)
  end

  @doc "The Winterfest hats (assault and support) of the character's armour class at the highest level step it has reached (the lowest step below level 10)."
  @spec hats(integer() | nil, integer()) :: [pos_integer()]
  def hats(class, level) do
    {_, base} =
      Enum.find(@hat_steps, List.last(@hat_steps), fn {required, _} -> level >= required end)

    for offset <- Map.fetch!(@hat_offsets, armour_class(class)), do: base + offset
  end

  @doc "Roll one Challenger's reward for the opener's class, or nil if none fits."
  @spec roll_gear(gear(), integer(), (-> float())) :: pos_integer() | nil
  def roll_gear({slot, level, base}, class, rand) do
    quality = if slot != :crate and rand.() < @gear_upgrade, do: base + 1, else: base
    # Stay in the base world-drop tier. Level 50 also has much higher power drops.
    power = level + 2 * (quality - 3)
    pool = Loot.gear(quality, level, level) |> Enum.filter(&(&1.pl == power))

    case gear_ids(pool, slot, class, level, quality) do
      [] ->
        nil

      ids ->
        count = length(ids)
        id = Enum.at(ids, min(trunc(rand.() * count), count - 1))

        case Store.get(:items, id) do
          {:ok, %{required_level: ^level, quality_id: ^quality, power_level: ^power}} -> id
          _ -> nil
        end
    end
  end

  defp gear_ids(pool, slot, class, level, quality) when is_map_key(@accessory_offsets, slot) do
    weapons = pool |> Enum.filter(&(&1.family == 2)) |> Enum.sort_by(& &1.id)
    block = if level == 6, do: @level_six_blocks[{slot, quality}]
    offset = if level == 6 and slot == 43, do: 2, else: @accessory_offsets[slot]

    # Index the full set (two weapons per class) before selecting the opener's pair.
    for {weapon, index} <- Enum.with_index(weapons),
        Loot.usable_by?(weapon, class),
        is_nil(block) or length(weapons) == 12,
        id = if(block, do: block + index, else: weapon.id - offset),
        Store.get_item_slot(id) == slot,
        do: id
  end

  defp gear_ids(pool, slot, class, _level, _quality) do
    for item <- pool,
        Loot.usable_by?(item, class),
        slot == :crate or Store.get_item_slot(item.id) == slot,
        do: item.id
  end

  @doc """
  A housing decor chest (Item2Type 451), or an Expedition Supplies bag, with a source:
  `chest: %{open, contents, account_items}` from
  `priv/data/decor_chests.json` (`tools/housing/decor_chests.py`), or nil for a chest with none, which stays
  shut. `open_chest/2` says what one opening gives.
  """
  @spec decor_chest(non_neg_integer()) :: contents() | nil
  def decor_chest(item_id) do
    case Store.decor_chest(item_id) do
      %{contents: contents, account_items: accounts} = chest
      when contents != [] or accounts != [] ->
        %{items: [], credits: 0, tokens: 0, currencies: [], dye: nil, chest: chest}

      _ ->
        nil
    end
  end

  @doc """
  The items one opening of a decor chest gives, as `[{item_id, count}]`: every item of a set
  (`open: :all`), or `picks` different items of a grab bag (`open: :one`, one unless the chest says more),
  each picked by its weight among the items not yet picked. `rand` returns a float in [0, 1).
  """
  @spec open_chest(map(), (-> float())) :: [{pos_integer(), pos_integer()}]
  def open_chest(%{open: :all, contents: contents}, _rand), do: contents

  def open_chest(%{open: :one, contents: contents} = chest, rand) do
    {picked, _left} =
      Enum.reduce(1..Map.get(chest, :picks, 1)//1, {[], contents}, fn
        _, {picked, []} ->
          {picked, []}

        _, {picked, left} ->
          item_id = pick_weighted(left, rand)
          {[{item_id, 1} | picked], List.keydelete(left, item_id, 0)}
      end)

    Enum.reverse(picked)
  end

  defp pick_weighted(contents, rand) do
    point = rand.() * (contents |> Enum.map(&elem(&1, 1)) |> Enum.sum())

    {item_id, _} =
      Enum.reduce_while(contents, {nil, point}, fn {item_id, weight}, {_, left} ->
        if left < weight, do: {:halt, {item_id, 0}}, else: {:cont, {item_id, left - weight}}
      end)

    item_id || elem(List.last(contents), 0)
  end

  @doc "A Daily Rewards bag that pays one character currency in an amount known from the live game, or nil."
  @spec currency_bag(non_neg_integer()) :: contents() | nil
  def currency_bag(item_id) do
    case Map.get(@currency_bags, item_id) do
      nil -> nil
      pay -> %{items: [], credits: 0, tokens: 0, currencies: [pay], dye: nil}
    end
  end

  @doc """
  A voucher: a box (Item2 category 138) whose own tooltip names one amount of one currency, such as
  "Contains 500 Renown", "Right-click to claim 5000 Prestige!" or "Contains 300 Krogg Kash that can be used
  to purchase collectible items". The amount and the currency are the client's text, so the rule is
  data-backed; a tooltip that names no amount ("a small amount of Prestige"), more than one amount or a
  random result is not a voucher and the box stays shut. A voucher that also gives "a bit of money" (the
  Expedition Merits: "Can be redeemed for 20 Renown and a bit of money.") names no sum of it: it pays the
  voucher's amount times the opener's level in copper (`by_level: {:bit_of_money, amount}`, our guess).
  Returns the contents or nil.
  """
  @spec voucher(non_neg_integer()) :: contents() | nil
  def voucher(item_id) do
    with {:ok, %{category_id: 138, tooltip_text_id: text_id}} <- BezgelorData.Store.get(:items, item_id),
         text when is_binary(text) <- BezgelorData.Names.text(text_id),
         false <- text =~ ~r/random|chance|one of/i,
         [[_, amount, what]] <- Regex.scan(@voucher, text) do
      amount = amount |> String.replace(",", "") |> String.to_integer()
      what = String.downcase(what)

      contents =
        cond do
          amount <= 0 ->
            nil

          id = @voucher_currencies[what] ->
            %{items: [], credits: 0, tokens: 0, currencies: [{id, amount}], dye: nil}

          singular(what) in @voucher_items ->
            currency_item(singular(what), amount)

          true ->
            nil
        end

      bit_of_money(contents, text, amount)
    else
      _ -> nil
    end
  end

  @doc """
  The weighted pick of a dye box: one entry of `pool` (GenericUnlockEntry ids), each weighted by
  `Unlocks.dye_weight/1`. `rand` returns a float in [0, 1). The roll may land on a dye the account knows.
  """
  @spec roll_dye([pos_integer()], (-> float())) :: pos_integer()
  def roll_dye([_ | _] = pool, rand) do
    weighted = Enum.map(pool, &{&1, BezgelorWorld.Account.Unlocks.dye_weight(&1)})
    point = rand.() * (weighted |> Enum.map(&elem(&1, 1)) |> Enum.sum())

    {entry, _} =
      Enum.reduce_while(weighted, {nil, point}, fn {entry, weight}, {_, left} ->
        if left < weight, do: {:halt, {entry, 0}}, else: {:cont, {entry, left - weight}}
      end)

    entry
  end

  @doc """
  A dye box (Item2 category 138): it rolls one dye, weighted by rarity (`roll_dye/2`).

    * A crate whose tooltip names its dyes ("Contains one random dye from the Protostar Premium Dye
      collection: Black Beetle, Lava, Chrome, or Sunset.") gives one of those dyes. The names are the
      client's DyeColorRamp names, so the choice is data-backed; one that names a dye the ramp table does
      not have is not read, and the box stays shut.
    * Any other dye bag (Item2Type 450 Dye Loot Bag, or a name such as "Common Dye Bag" or "Dye Pack") puts
      a tradeable dye item into the bags ("Contains a tradeable dye, with a good chance of a rare dye.", the
      Duffel Bag of Distinguished Dyes), one of `Unlocks.crate_dyes/1`: the dyes of a lower quality than the
      crate's. The player learns it by using it, or passes it on. How often a rare one comes is not in the
      client: designed, weighted by the dye's price multiplier (the owner's call).

  Returns the contents (`dye: {:named, ramp_ids}` or `dye: {:item, crate_quality}`) or nil.
  """
  @spec dye_bag(non_neg_integer()) :: contents() | nil
  def dye_bag(item_id) do
    with {:ok, %{category_id: 138, type_id: type} = item} <- BezgelorData.Store.get(:items, item_id) do
      tooltip = BezgelorData.Names.text(item.tooltip_text_id) || ""
      name = BezgelorData.Names.text(item.name_text_id) || ""

      cond do
        tooltip =~ ~r/random dye from/i ->
          case named_dyes(tooltip) do
            [] -> nil
            ramps -> dye_contents({:named, ramps})
          end

        type == 450 or name =~ ~r/\bdye\s?(bag|crate|pack)\b/i ->
          dye_contents({:item, item.quality_id})

        true ->
          nil
      end
    else
      _ -> nil
    end
  end

  # A dye collection's quality (Item2 quality_id) -> the DyeColorRamp costMultiplier of the dyes it can give
  @collection_costs %{2 => 0.35, 3 => 0.55, 4 => 0.75, 5 => 1.0}

  @doc """
  A dye collection (Item2Type 349, "Right-click to unlock instructions for dyeing one of five colors."): it
  rolls one learnable dye of the collection's quality (`roll_dye/2`). The client names none of the five
  dyes. The dye ramps have no quality column; their price multiplier has four steps (0.35, 0.55, 0.75, 1.0),
  as the collections have four qualities (average to superb), so an average collection gives a 0.35 dye
  and a superb one a 1.0 dye (designed, the owner's call 2026-12-14, see designed-values.md "Loot bags").

  Returns the contents (`dye: {:cost, multiplier}`) or nil. The Damaged Protostar Dye Collection (34057) has
  no such tooltip: it is a quest's salvage item (`BezgelorWorld.Crafting.QuestSalvage`).
  """
  @spec dye_collection(non_neg_integer()) :: contents() | nil
  def dye_collection(item_id) do
    with {:ok, %{type_id: 349, quality_id: quality} = item} <- BezgelorData.Store.get(:items, item_id),
         cost when is_float(cost) <- Map.get(@collection_costs, quality),
         tooltip when is_binary(tooltip) <- BezgelorData.Names.text(item.tooltip_text_id),
         true <- tooltip =~ ~r/one of five colou?rs/i do
      dye_contents({:cost, cost})
    else
      _ -> nil
    end
  end

  defp dye_contents(dye), do: %{items: [], credits: 0, tokens: 0, currencies: [], dye: dye}

  # "...collection: Black Beetle, Lava, Chrome, or Sunset." -> the DyeColorRamp ids of the names; [] when a name is unknown
  defp named_dyes(tooltip) do
    with [_, list] <- String.split(tooltip, ":", parts: 2) do
      names =
        list
        |> String.trim()
        |> String.trim_trailing(".")
        |> String.split(~r/,\s*(?:or\s+)?|\s+or\s+/)
        |> Enum.map(&(&1 |> String.trim() |> String.downcase()))
        |> Enum.reject(&(&1 == ""))

      ramps = Enum.map(names, &Map.get(ramp_names(), &1, []))
      if names != [] and Enum.all?(ramps, &(&1 != [])), do: List.flatten(ramps), else: []
    else
      _ -> []
    end
  end

  defp ramp_names do
    case :persistent_term.get({__MODULE__, :ramp_names}, nil) do
      nil ->
        index =
          for ramp <- BezgelorData.Store.list(:dye_color_ramps),
              name = BezgelorData.Names.text(Map.get(ramp, :localizedTextIdName)),
              is_binary(name),
              reduce: %{} do
            acc -> Map.update(acc, String.downcase(name), [ramp.id], &[ramp.id | &1])
          end

        if index != %{}, do: :persistent_term.put({__MODULE__, :ramp_names}, index)
        index

      index ->
        index
    end
  end

  # "CoGS Sim-Cards" in a tooltip, "CoGS Sim-Card" as the item's name
  defp singular(name), do: String.replace(name, ~r/s$/, "")

  # "... and a bit of money": the voucher's amount times the opener's level in copper (for_level/2)
  defp bit_of_money(nil, _text, _amount), do: nil

  defp bit_of_money(contents, text, amount) do
    if text =~ ~r/\ba bit of money\b/i,
      do: Map.put(contents, :by_level, {:bit_of_money, amount}),
      else: contents
  end

  # The currency item of a Chase event, by its name (the Chase items are one item each)
  defp currency_item(name, amount) do
    case Map.get(currency_items(), name) do
      nil -> nil
      item_id -> %{items: [{item_id, amount}], credits: 0, tokens: 0, currencies: [], dye: nil}
    end
  end

  defp currency_items do
    case :persistent_term.get({__MODULE__, :currency_items}, nil) do
      nil ->
        index =
          for item <- BezgelorData.Store.list(:items),
              name = BezgelorData.Names.text(item.name_text_id),
              is_binary(name),
              key = name |> String.replace(~r/\{.*?\}/, "") |> String.trim() |> String.downcase() |> singular(),
              key in @voucher_items,
              reduce: %{} do
            acc -> Map.put_new(acc, key, item.id)
          end

        if index != %{}, do: :persistent_term.put({__MODULE__, :currency_items}, index)
        index

      index ->
        index
    end
  end

  @doc "The level a character needs to open the bag (Item2 requiredLevel; 0 when none)."
  @spec required_level(non_neg_integer()) :: non_neg_integer()
  def required_level(item_id) do
    case BezgelorData.Store.get(:items, item_id) do
      {:ok, %{required_level: level}} when is_integer(level) -> level
      _ -> 0
    end
  end
end
