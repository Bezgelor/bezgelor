defmodule BezgelorWorld.Crafting.Salvage do
  @moduledoc """
  Salvage: breaking an item into crafting materials. NexusForever has only the
  table models. What the client's data gives (reference):

    * **What can be salvaged**: the `Salvage` table lists 30 Item2Types (the
      armour slots of the three armour weights, pistols, psyblades, claws,
      greatswords, heavy guns, resonators, energy shields, weapon attachments,
      support systems, implants and decor) at power levels 5 to 120 (every
      level to 50, then the content levels), and an item between two rows takes
      the lower one (`BezgelorData.Tradeskills.salvage_level/2`);
      `SalvageException` names about 1,100 single items (junk, supply bags,
      heirloom kits).
    * **The crit chance**: `ItemQuality.salvageCritChance` (5% for good items
      and better); the Lua inventory marks items with `CanSalvage` /
      `CanAutoSalvage` and asks the server, which answers with a
      ServerItemDelete (item update reason Salvage, 5) and the loot.

  No table says what a salvage gives, so the material yield is **designed** from the
  materials the client's supply satchel holds (`docs/design/designed-values.md`,
  "Salvage"):

  | Item | Material family (primary / secondary / rare of the tier) |
  |---|---|
  | heavy armour, weapons, shields, weapon attachments | ore: chunk / crystal / gem (Mining) |
  | medium armour | leather: leather / pelt / bone |
  | light armour | cloth: cloth / cloth / cloth (the tier's three) |
  | support systems, implants | Omni-Plasm / Eldan part / relic (Relic Hunter) |
  | decor | wood (Survivalist) |
  | exceptions | by their type when it has a family, else ore |

  The tier of the material follows the item's power level through the
  Weaponsmith's `TradeskillTier.itemLevelMin` (levels 20, 30, 40, 50 start tiers
  2 to 5; there are no sixth-tier materials, so higher levels give the fifth).
  Primary: 1 or 2, plus 1 for excellent items and better; secondary 30%, rare
  5%, 1 each; a crit (the quality's chance) doubles every count.

  **Power cores.** Gear (not decor, a container or a cloth salvageable) also
  holds at most one power core: the client's texts name salvage as their main
  source (481383, 521656, 521657), and the chances are those of the archived
  item pages (`core/3`).

  **Rune Fragments.** Gear of power level 10 and above can also hold one Rune Fragment, of the highest
  fragment level it reaches. WildStar: Reloaded's notes name salvage as a source; the chances are an estimate
  (`fragment/2`).

  Salvaging is one atomic order like a craft: the item (one of a stack) goes,
  the materials arrive in the supply satchel while it has room and in the bags
  after, and nothing changes if the bags have no room for the rest.

  **Loot bags.** A bag with designed contents (`BezgelorWorld.Crafting.LootBags`,
  e.g. Protostar's Revolutionary Rucksack, or a Sack of Service Tokens) gives
  those contents, credits and account currency instead of materials, once the
  character has the bag's required level. A loot bag type with no designed
  contents is never salvaged into materials: it is refused (`:not_openable`)
  and stays in the bags. The same holds for the other items that are not
  gear (a PvP or tradeskill kit, a rune sack, a lockbox, a coffer). A dye collection rolls a dye of its
  quality (`LootBags.dye_collection/1`). A housing decor chest (`LootBags.decor_chest/1`) gives its items to
  the bags like any loot bag, decor included, and its account items to the account inventory.
  Gear, cloth salvageables and salvageable containers (supply bags, scrap boxes,
  carcasses) without specific contents roll the generic materials yield above.

  **The client's message.** The Salvage button and a right-click on a loot bag
  send ClientItemUseLootBag (0x015E: ItemLocation, then a 64-bit field read as
  the item's guid); `use_item/2` serves it. The `/c tradeskill salvage` command
  calls `salvage/3` directly.
  """

  alias BezgelorCore.ChallengeBags
  alias BezgelorData.Store
  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.CharacterCurrency
  alias BezgelorDb.Tradeskills, as: Db
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerCombatReward
  alias BezgelorWorld.{EconomyEvents, Inventory, SupplySatchel}
  alias BezgelorWorld.Account.{Currencies, Unlocks}
  alias BezgelorWorld.Crafting.{LootBags, QuestSalvage}
  alias BezgelorWorld.Harvest.Yields
  alias BezgelorWorld.Loot.BossBags
  alias Bezgelor.Events

  require Logger

  @inventory 1
  @currency_credits 1

  @light_armor 1..6
  @medium_armor 8..13
  @heavy_armor 15..20
  @support_types [299, 301]
  @decor 155

  @leather %{
    1 => {81_824, 81_825, 81_826},
    2 => {81_833, 81_834, 81_835},
    3 => {81_842, 81_843, 81_844},
    4 => {81_851, 81_852, 81_853},
    5 => {81_860, 81_861, 81_862}
  }
  @cloth %{
    1 => {81_827, 81_828, 81_829},
    2 => {81_836, 81_837, 81_838},
    3 => {81_845, 81_846, 81_847},
    4 => {81_854, 81_855, 81_856},
    5 => {81_863, 81_864, 81_865}
  }

  # The Basic and Advanced power core of each material tier (good and excellent items of Item2Category 143)
  @cores %{
    1 => {82_659, 82_660},
    2 => {82_661, 82_662},
    3 => {82_663, 82_664},
    4 => {82_665, 82_666},
    5 => {82_667, 82_668}
  }

  @secondary_chance 0.30
  @rare_chance 0.05
  @excellent 4

  # -- pure: what an item gives ----------------------------------------------------------

  @doc "The material family of an item type: `:ore`, `:leather`, `:cloth`, `:omni` or `:wood`."
  @spec family(non_neg_integer()) :: :ore | :leather | :cloth | :omni | :wood
  def family(type_id) do
    cond do
      type_id in @light_armor -> :cloth
      type_id in @medium_armor -> :leather
      type_id in @heavy_armor -> :ore
      type_id in @support_types -> :omni
      type_id == @decor -> :wood
      true -> :ore
    end
  end

  @doc """
  The material tier (1-5) of a power level: tier k starts at the Weaponsmith's
  `itemLevelMin` of its k-th tier (reference), capped at 5.
  """
  @spec tier_for_level(non_neg_integer()) :: 1..5
  def tier_for_level(level) do
    2..5 |> Enum.count(fn k -> match?(%{itemLevelMin: min} when min <= level, Data.tier(Data.id(:weaponsmith), k)) end) |> Kernel.+(1)
  end

  @doc "The `{primary, secondary, rare}` item ids of a family at a tier."
  @spec materials(atom(), 1..5) :: {non_neg_integer(), non_neg_integer() | nil, non_neg_integer() | nil}
  def materials(:leather, tier), do: Map.fetch!(@leather, tier)
  def materials(:cloth, tier), do: Map.fetch!(@cloth, tier)

  def materials(family, tier) do
    tradeskill = %{ore: 13, omni: 18, wood: 15}[family]
    {p, s, r, _range} = Yields.table(%{tradeskill_id: tradeskill, tier: tier})
    {p, s, r}
  end

  @doc """
  Roll the yield of salvaging an item: `[{item_id, count}]`. `item` is
  `%{type_id, power_level, quality_id}`; `rand` returns a float in [0, 1).
  """
  @spec roll(map(), (-> float())) :: [{non_neg_integer(), pos_integer()}]
  def roll(%{type_id: type, power_level: level, quality_id: quality}, rand \\ &:rand.uniform/0) do
    {primary, secondary, rare} = type |> family() |> materials(tier_for_level(level))
    crit = crit_chance(quality)
    multiplier = if rand.() < crit, do: 2, else: 1

    count = 1 + trunc(rand.() * 2) + if(quality >= @excellent, do: 1, else: 0)

    [
      {primary, count * multiplier},
      if(secondary && rand.() < @secondary_chance, do: {secondary, multiplier}),
      if(rare && rand.() < @rare_chance, do: {rare, multiplier}),
      if(core = gear?(type) && core(tier_for_level(level), quality, rand.()), do: {core, multiplier}),
      if(fragment = gear?(type) && fragment(level, rand.()), do: {fragment, multiplier})
    ]
    |> Enum.reject(&is_nil/1)
  end

  @doc """
  The power core a piece of gear of a tier and quality holds for a roll in [0, 1), or nil: the tier's Basic
  core, or above that chance its Advanced one. The chances are the share of salvage results that were a power
  core on the archived item pages (docs/design/designed-values.md, "Salvage").
  """
  @spec core(1..5, non_neg_integer(), float()) :: non_neg_integer() | nil
  def core(tier, quality, roll) do
    {basic, advanced} = Map.fetch!(@cores, tier)
    {basic_chance, advanced_chance} = core_chances(quality)

    cond do
      roll < basic_chance -> basic
      roll < basic_chance + advanced_chance -> advanced
      true -> nil
    end
  end

  defp core_chances(quality) when quality > @excellent, do: {0.18, 0.02}
  defp core_chances(@excellent), do: {0.15, 0.01}
  defp core_chances(_good_or_lower), do: {0.11, 0.0}

  # The Rune Fragments (Item2 78096 to 78103): the least power level of the gear that gives one, which is the
  # fragment's own power level, and the chance.
  @fragments [
    {120, 78_103, 0.06},
    {100, 78_102, 0.06},
    {80, 78_101, 0.06},
    {50, 78_100, 0.06},
    {40, 78_099, 0.05},
    {30, 78_098, 0.08},
    {20, 78_097, 0.10},
    {10, 78_096, 0.10}
  ]

  @doc """
  The Rune Fragment a piece of gear of a power level gives for a roll in [0, 1), or nil: the one of the highest
  fragment level the gear reaches, none below level 10. The chances are an estimate from the archived item pages
  (docs/design/designed-values.md, "Salvage").
  """
  @spec fragment(integer() | nil, float()) :: non_neg_integer() | nil
  def fragment(level, roll) when is_integer(level) do
    case Enum.find(@fragments, fn {least, _id, _chance} -> level >= least end) do
      {_least, id, chance} when roll < chance -> id
      _ -> nil
    end
  end

  def fragment(_level, _roll), do: nil

  defp gear?(type), do: type != @decor and Data.salvage_type?(type)

  @doc "The quality's salvage crit chance (ItemQuality.salvageCritChance)."
  @spec crit_chance(non_neg_integer()) :: float()
  def crit_chance(quality) do
    case Data.item_quality(quality) do
      %{salvageCritChance: chance} -> chance / 1
      _ -> 0.0
    end
  end

  # Cloth salvageables (Item2Type 453) are plain gear scraps named by SalvageException
  @cloth_salvageables 453
  # What the client itself lists as salvageable containers: supply bags (212, "Salvageable Container"), scrap
  # boxes (199, "Scrap - Weapon Parts") and the carcasses (400-403). They rolled materials in 1.2.0 and do again:
  # the yield is the generic designed roll by item family (`family/1`), no client table says what they hold.
  @roll_containers [212, 199, 400, 401, 402, 403]

  @doc """
  Is a salvage of this Item2Type a roll of crafting materials? Gear (a Salvage table type), the cloth
  salvageables and the containers the client lists as salvageable (supply bags 212, scrap boxes 199, carcasses
  400-403) roll the generic designed yield. Anything else SalvageException names (PvP and tradeskill kits, dye
  collections, rune sacks, lockboxes, coffers) holds something the client does not state, and a materials roll
  is not what it gives.
  """
  @spec rolls_materials?(integer() | nil) :: boolean()
  def rolls_materials?(type_id),
    do: type_id == @cloth_salvageables or type_id in @roll_containers or (is_integer(type_id) and Data.salvage_type?(type_id))

  # Item2 flag: never salvaged. The client asks for it before it looks at a row or an exception (WildStar64 0x1403d67d0).
  @no_salvage 0x100

  @doc "Can the item be salvaged (the client's `CanSalvage`)? `item` is an Item2 row."
  @spec salvageable?(map()) :: boolean()
  def salvageable?(%{flags: flags})
      when is_integer(flags) and Bitwise.band(flags, @no_salvage) != 0, do: false

  def salvageable?(%{id: id, type_id: type, power_level: level}),
    do: Data.salvageable?(id, type, level || 0)

  def salvageable?(_), do: false

  # -- the order --------------------------------------------------------------------------

  @doc """
  Salvage one item of the character's bags by its guid. `character` is
  `%{id, name}`; `opts[:rand]` replaces the random source. Returns `{:ok,
  packets, yield}` (the item's delete or stack update, the materials' item and
  satchel packets) or `{:error, reason}` (`:no_item`, `:not_in_bags`,
  `:not_salvageable`, `:item_inventory_full`, `:level_too_low` for a loot bag
  above the character's level, `:not_openable` for a loot bag with no designed
  contents, `:currency_full` for a loot bag whose currency the wallet can't hold
  in full, `:multi_claim` for an item that would roll materials and that the account
  can claim again from a Multi-Claim account item).
  """
  @spec salvage(map(), term(), keyword()) :: {:ok, [struct()], [{non_neg_integer(), pos_integer()}]} | {:error, atom()}
  def salvage(%{id: cid} = character, guid, opts \\ []) do
    rand = Keyword.get(opts, :rand, &:rand.uniform/0)

    result =
      BezgelorDb.WriteBehind.transaction(cid, fn ->
        Db.lock_character!(cid)
        model = Inventory.load(cid)
        satchel = SupplySatchel.load(cid)

        with {:ok, item, info} <- find(model, guid),
             {:ok, yield, %{credits: credits, tokens: tokens, currencies: currencies, dye: dye} = pay} <-
               yield_of(character, item, info, rand),
             omnibits = Map.get(pay, :omnibits, 0),
             model = remove_one(model, item),
             {:ok, model, satchel2} <- add_yield(model, satchel, yield),
             :ok <- wallet_room(cid, currencies),
             {:ok, credit_packets} <- pay_out(cid, credits),
             {:ok, token_packets} <- pay_tokens(cid, tokens),
             {:ok, currency_packets} <- pay_currencies(cid, currencies),
             {:ok, omnibit_packets} <- pay_omnibits(cid, omnibits),
             {:ok, dye_packets, dye_entry} <- pay_dye(cid, dye, rand),
             {:ok, account_packets} <- pay_account_items(cid, Map.get(pay, :account_items, [])),
             {:ok, packets} <- Inventory.commit(model, emit: false) do
          satchel_packets = SupplySatchel.save(cid, satchel, satchel2)

          packets =
            packets ++
              satchel_packets ++ credit_packets ++ token_packets ++ currency_packets ++ omnibit_packets ++ dye_packets ++
              account_packets

          %{
            model: model,
            satchel: satchel,
            satchel2: satchel2,
            packets: packets,
            yield: yield,
            credits: credits,
            tokens: tokens,
            currencies: currencies,
            dye: dye_entry,
            omnibits: omnibits,
            account_items: Map.get(pay, :account_items, []),
            item: item,
            info: info
          }
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, done} ->
        after_commit(character, done, Keyword.get(opts, :request))
        {:ok, done.packets, done.yield}

      {:error, reason} ->
        Logger.warning("[Salvage] #{character[:name] || cid} can't salvage #{inspect(guid)}: #{reason}", character_id: cid)
        Events.emit(:craft_refused, %{character_id: cid, schematic_id: 0, reason: reason, kind: :salvage})
        {:error, reason}
    end
  end

  @doc """
  ClientItemUseLootBag: salvage or open the item at `location`/`bag_index`.
  A nonzero `item_guid` must match that item, or identifies the item when
  the slot is empty. Returns what `salvage/3` returns.
  """
  @spec use_item(map(), %{location: non_neg_integer(), bag_index: non_neg_integer(), item_guid: non_neg_integer()}) ::
          {:ok, [struct()], [{non_neg_integer(), pos_integer()}]} | {:error, atom()}
  def use_item(%{id: cid} = character, %{location: location, bag_index: index, item_guid: guid}) do
    model = Inventory.load(cid)

    case Inventory.get_item(model, location, index) || Inventory.get_item_by_guid(model, guid) do
      # A repeated request can point to the gear that just replaced the opened bag.
      %{id: id} when guid == 0 or guid == id ->
        salvage(character, id, request: "location #{location} slot #{index}, guid #{guid}")

      _ ->
        {:error, :no_item}
    end
  end

  # A designed loot bag gives its contents, credits and tokens; a quest's own salvage item the items the
  # quest collects (QuestSalvage); a loot bag with no design is refused, never materials (the Daily Rewards
  # report: its contents are unknown, and a salvage would take the bag for crafting materials); anything
  # else its rolled materials.
  defp yield_of(character, item, info, rand) do
    cond do
      bag = LootBags.contents(item.item_id) ->
        if level(character) >= LootBags.required_level(item.item_id),
          do: bag_yield(level_contents(bag, character), character.id, rand),
          else: {:error, :level_too_low}

      items = QuestSalvage.contents(item.item_id) ->
        {:ok, items, none()}

      # The account item stays when it is taken, so its materials would never end (our choice,
      # docs/design/designed-values.md); the rows above are contents someone designed for that item.
      rolls_materials?(Map.get(info || %{}, :type_id)) and
          BezgelorWorld.Account.Items.claimable_again?(item.item_id, fn -> account_id(character.id) end) ->
        {:error, :multi_claim}

      # Gear (a Salvage table type) and the cloth salvageables roll materials; anything else is a box,
      # a kit, a sack or a carcass whose contents the client does not hold (the player's "1-2 ore")
      rolls_materials?(Map.get(info || %{}, :type_id)) ->
        {:ok, roll(info, rand), none()}

      true ->
        {:error, :not_openable}
    end
  end

  # A roll of the challenge bags, and what the bag holds besides
  defp bag_yield(%{challenge: rule} = bag, _cid, rand) do
    items = ChallengeBags.roll(rule, rand) ++ bag.items

    if Enum.all?(items, fn {id, _} -> match?({:ok, _}, Store.get(:items, id)) end),
      do: {:ok, items, bag},
      else: {:error, :not_openable}
  end

  defp bag_yield(%{gear: gear} = bag, cid, rand) do
    with %{class: class} <- BezgelorDb.Characters.get_character(cid),
         id when is_integer(id) <- LootBags.roll_gear(gear, class, rand) do
      {:ok, [{id, 1}], bag}
    else
      _ -> {:error, :not_openable}
    end
  end

  # A world boss's bag, rolled for the class and level of whoever opens it (`Loot.BossBags`)
  defp bag_yield(%{boss: event_id} = bag, cid, rand) do
    case BezgelorDb.Characters.get_character(cid) do
      %{class: _, level: _} = opener -> {:ok, BossBags.roll(event_id, opener, rand), bag}
      _ -> {:error, :not_openable}
    end
  end

  # A decor chest: every item it gives goes to the bags, decor too (the player sends decor from the bags to the
  # crate), and its account items to the account inventory (pay_account_items/2).
  defp bag_yield(%{chest: chest} = bag, _cid, rand),
    do: {:ok, LootBags.open_chest(chest, rand), Map.put(bag, :account_items, chest.account_items)}

  # One roll: one kind of item, no currency (the Winterfest packs, the Proto-Bow Collection, the class weapon chests)
  defp bag_yield(%{pick: pick} = bag, cid, rand) do
    case BezgelorDb.Characters.get_character(cid) do
      %{class: class, level: level} ->
        case LootBags.roll_pick(pick, %{class: class, level: level}, rand) do
          [] -> {:error, :not_openable}
          items -> {:ok, items, bag}
        end

      _ ->
        {:error, :not_openable}
    end
  end

  # A dye crate: the dye goes to the bags as an item, so an opened crate always leaves something, also when the
  # account knows the dye. With no dye to give, the crate is refused and stays.
  defp bag_yield(%{dye: {:item, quality}} = bag, _cid, rand) do
    case Unlocks.crate_dyes(quality) do
      dyes when map_size(dyes) == 0 ->
        {:error, :not_openable}

      dyes ->
        entry = dyes |> Map.keys() |> Enum.sort() |> LootBags.roll_dye(rand)
        {:ok, [{Map.fetch!(dyes, entry), 1}], %{bag | dye: nil}}
    end
  end

  defp bag_yield(bag, _cid, _rand), do: {:ok, bag.items, bag}

  defp account_id(cid) do
    case BezgelorDb.Characters.get_character(cid) do
      %{account_id: account_id} -> account_id
      _ -> nil
    end
  end

  # An account item a chest gives (AccountItem rows, BezgelorWorld.Account.Items.grant/3), in the transaction.
  defp pay_account_items(_cid, []), do: {:ok, []}

  defp pay_account_items(cid, ids) do
    account_id = account_id(cid)

    Enum.reduce_while(ids, {:ok, []}, fn id, {:ok, acc} ->
      case BezgelorWorld.Account.Items.grant(account_id, id) do
        {:ok, packets} -> {:cont, {:ok, acc ++ packets}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  # A Daily Rewards bag whose contents follow the opener's level (LootBags.for_level/2): its items and credits,
  # or the challenge roll it opens as (the Assorted Runecrafting Bag).
  defp level_contents(%{by_level: kind} = bag, character) do
    case LootBags.for_level(kind, level(character)) do
      {:challenge, rule} -> Map.put(bag, :challenge, rule)
      {items, credits} -> %{bag | items: items, credits: credits}
    end
  end

  defp level_contents(bag, _character), do: bag

  defp none, do: %{credits: 0, tokens: 0, currencies: [], dye: nil, omnibits: 0}

  defp bag?(%{type_id: type} = info), do: LootBags.container_type?(type) or Map.get(info, :category_id) == 138
  defp bag?(_), do: false

  defp level(%{level: level}) when is_integer(level), do: level

  defp level(%{id: cid}) do
    case BezgelorDb.Characters.get_character(cid) do
      %{level: level} when is_integer(level) -> level
      _ -> 1
    end
  end

  # A dye box rolls one dye (LootBags.roll_dye/2) over its candidates. The roll may land on a dye the account
  # knows: the box is used up. Either way the player is told which dye it was. The owner's call (2026-12-09).
  defp pay_dye(_cid, nil, _rand), do: {:ok, [], nil}

  defp pay_dye(cid, spec, rand) do
    %{account_id: account_id} = BezgelorDb.Characters.get_character(cid)

    pool =
      case spec do
        {:named, ramps} -> for ramp <- ramps, entry = Unlocks.entry_for_ramp(ramp), do: entry
        {:cost, cost} -> Unlocks.learnable_entry_ids(cost)
      end

    case pool do
      [] ->
        {:error, :not_openable}

      pool ->
        entry = LootBags.roll_dye(pool, rand)

        if entry in Unlocks.list(account_id) do
          {:ok, [ServerChat.system("You already know the dye #{Unlocks.dye_name(entry)}.")], entry}
        else
          # The client says nothing of a dye learned: without a line the box looks empty (#2443).
          {:ok, packets} = Unlocks.unlock(account_id, entry)
          {:ok, packets ++ [ServerChat.system("You learned the dye #{Unlocks.dye_name(entry)}.")], entry}
        end
    end
  end

  # The most a wallet column (a 32-bit integer) holds, for a currency with no cap of its own
  @wallet_max 2_147_483_647

  # Every currency of the bag must fit whole; asked before anything is paid, so a refused item stays and
  # no gain is logged (designed). The writer was drained when the transaction began.
  defp wallet_room(_cid, []), do: :ok

  defp wallet_room(cid, currencies) do
    held = BezgelorDb.Inventory.money(cid, flush_pending: false)

    fits? = fn {type, amount} ->
      info = CharacterCurrency.currency_info(BezgelorDb.Inventory.currency_field(type))
      Map.get(held, type, 0) + amount <= (info[:max] || @wallet_max)
    end

    if Enum.all?(currencies, fits?), do: :ok, else: {:error, :currency_full}
  end

  # Character currencies by CurrencyType id (a voucher's): each is told to the client at its new total
  defp pay_currencies(_cid, []), do: {:ok, []}

  defp pay_currencies(cid, currencies) do
    Enum.reduce_while(currencies, {:ok, []}, fn {type, amount}, {:ok, packets} ->
      with field when not is_nil(field) <- BezgelorDb.Inventory.currency_field(type),
           {:ok, currency} <- BezgelorDb.Inventory.modify_currency(cid, field, amount) do
        balance = Map.fetch!(currency, field)
        EconomyEvents.currency(cid, type, amount, balance, :salvage)
        {:cont, {:ok, packets ++ [ServerCombatReward.currency(type, balance)]}}
      else
        nil -> {:halt, {:error, :unsupported_currency}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp pay_tokens(_cid, 0), do: {:ok, []}

  defp pay_tokens(cid, tokens) do
    %{account_id: account_id} = BezgelorDb.Characters.get_character(cid)
    currency = LootBags.service_token()

    case Currencies.grant(account_id, currency, tokens, "salvage", details: %{character_id: cid}) do
      {:ok, balance, packets} ->
        EconomyEvents.currency(cid, currency, tokens, balance, :salvage)
        {:ok, packets}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp pay_omnibits(_cid, 0), do: {:ok, []}

  defp pay_omnibits(cid, omnibits) do
    %{account_id: account_id} = BezgelorDb.Characters.get_character(cid)
    currency = LootBags.omnibit()

    case Currencies.grant(account_id, currency, omnibits, "salvage", details: %{character_id: cid}) do
      {:ok, balance, packets} ->
        EconomyEvents.currency(cid, currency, omnibits, balance, :salvage)
        {:ok, packets}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp pay_out(_cid, 0), do: {:ok, []}

  defp pay_out(cid, credits) do
    case BezgelorDb.Inventory.modify_currency(cid, :gold, credits) do
      {:ok, currency} ->
        EconomyEvents.currency(cid, @currency_credits, credits, currency.gold, :salvage)
        {:ok, [ServerCombatReward.currency(@currency_credits, currency.gold)]}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp find(model, guid) do
    case Inventory.get_item_by_guid(model, guid) do
      nil ->
        {:error, :no_item}

      %{location: @inventory} = item ->
        info = item_row(item.item_id)
        # a loot bag is taken here whatever its design: yield_of refuses one with no contents
        if salvageable?(info) or bag?(info) or LootBags.contents(item.item_id) != nil,
          do: {:ok, item, info},
          else: {:error, :not_salvageable}

      _ ->
        {:error, :not_in_bags}
    end
  end

  defp item_row(item_id) do
    case Store.get(:items, item_id) do
      {:ok, row} -> row |> Map.put(:quality_id, row.quality_id || 0) |> Map.put(:id, item_id)
      _ -> nil
    end
  end

  # One item of the stack goes (the whole item when it is alone).
  defp remove_one(model, %{quantity: q} = item) when q > 1, do: Inventory.set_stack_count(model, item, q - 1, :salvage)

  defp remove_one(model, item) do
    {:ok, model} = Inventory.delete(model, {item.location, item.index}, :salvage)
    model
  end

  # The materials go to the satchel while it has room, the rest to the bags.
  defp add_yield(model, satchel, yield) do
    Enum.reduce_while(yield, {:ok, model, satchel}, fn {item_id, count}, {:ok, model, satchel} ->
      {satchel2, _added, rest} = SupplySatchel.add(satchel, item_id, count)

      case if(rest > 0, do: Inventory.create(model, item_id, rest, :salvage), else: {:ok, model}) do
        {:ok, model} -> {:cont, {:ok, model, satchel2}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp after_commit(%{id: cid} = character, done, request) do
    satchel_deltas = for {item_id, _} <- done.yield, material = SupplySatchel.material_id(item_id), diff = Map.get(done.satchel2, material, 0) - Map.get(done.satchel, material, 0), diff > 0, do: {item_id, diff}
    EconomyEvents.items(cid, merge(Inventory.item_deltas(done.model) ++ satchel_deltas), :salvage)

    Events.emit(:craft_salvaged, %{
      character_id: cid,
      item_id: done.item.item_id,
      type_id: done.info.type_id,
      power_level: done.info.power_level,
      yield: Enum.map(done.yield, fn {item, n} -> [item, n] end)
    })

    # Salvaged items count for the tradeskill achievements (types 33, 44, 77)
    BezgelorWorld.Progress.publish(cid, {:tradeskill_tiers, BezgelorWorld.Tradeskills.tiers(cid)})
    BezgelorWorld.Progress.publish(cid, {:salvage, done.item.item_id, 1})

    :telemetry.execute([:bezgelor, :craft, :salvaged], %{count: 1, materials: Enum.sum(Enum.map(done.yield, &elem(&1, 1)))}, %{type_id: done.info.type_id})

    Logger.info(
      "[Salvage] #{character[:name] || cid} #{what(done)} #{done.item.item_id} into " <>
        yield_text(done) <> if(request, do: " (#{request})", else: ""),
      character_id: cid
    )
  end

  # "salvaged item 1463", or "opened loot bag 80875" for a designed loot bag. The rucksacks' chain (80875 to
  # 80884) is one request per rucksack, and the log is the only record of the requests (2026-11-30: five of
  # them went through in 75 seconds on vm1, while the player remembered one).
  defp what(%{item: %{item_id: item_id}}) do
    case LootBags.contents(item_id) do
      nil -> "salvaged item"
      _ -> "opened loot bag"
    end
  end

  defp yield_text(done) do
    items = Enum.map_join(done.yield, ", ", fn {item, n} -> "#{n} x #{item}" end)
    money = if(done.credits > 0, do: ["#{done.credits} credits"], else: [])
    tokens = if(done.tokens > 0, do: ["#{done.tokens} service tokens"], else: [])
    currencies = for {type, n} <- done.currencies, do: "#{n} of currency #{type}"
    omnibits = if(Map.get(done, :omnibits, 0) > 0, do: ["#{done.omnibits} OmniBits"], else: [])
    dye = if(done.dye, do: ["dye entry #{done.dye}"], else: [])
    accounts = for id <- Map.get(done, :account_items, []), do: "account item #{id}"

    [items | money ++ tokens ++ currencies ++ omnibits ++ dye ++ accounts]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(", ")
  end

  defp merge(deltas) do
    deltas
    |> Enum.reduce(%{}, fn {item, n}, acc -> Map.update(acc, item, n, &(&1 + n)) end)
    |> Enum.reject(fn {_, n} -> n == 0 end)
  end
end
