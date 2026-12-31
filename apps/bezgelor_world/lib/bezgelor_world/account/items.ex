defmodule BezgelorWorld.Account.Items do
  @moduledoc """
  The account inventory (the client's AccountInventory window,
  `AccountItemLib`): items bought, gifted or granted to the account, which a
  character **takes** into its bags, entitlements or account currencies, and
  pending items (gifts and purchases) it **claims** into the account inventory
  first. NexusForever has the messages but no logic; this is designed from the
  Lua flow in `docs/community/lua-api/server-feature-guide.md` (Account items)
  and the AccountItem.tbl rows.

  An AccountItem row can grant, all at once: an item (`item2Id`, to the
  taking character's bags), an entitlement (`entitlementId` x `entitlementCount`,
  for the character or the account, by the row's own scope), an account currency (`accountCurrencyEnum` x
  `accountCurrencyAmount`) and a generic unlock set (`genericUnlockSetId`).

  **Take** (`ClientAccountItemTake`, the row id is the client's UserInventoryId):

    1. the row must exist for the account, and, when bound to a character, be
       that character's (else InvalidAccountItem);
    2. the AccountItem row must exist (InvalidAccountItem);
    3. its prerequisite (the client gates the Take button with the same
       entry): checked when every condition is one the server can evaluate
       (level, race, class, Spell4Base known, nested prerequisites), otherwise
       **trusted to the client's gate** (the table uses types 246, 190, 275...
       that nothing evaluates yet; see docs/research/2026-10-11-appearance.md);
       a failed check is Prereq;
    4. an entitlement that would pass its maximum is MaxEntitlementCount; a
       full bag is refused with ServerGenericError ItemInventoryFull (the code
       the client shows as "inventory is full"; the AccountOperationResult enum
       has no bag-full value, so its GenericFail reads as a generic problem);
       nothing changes;
    5. the row is deleted (so a double click grants once) and the grants are
       applied in one database transaction, and the client gets the removal, the
       bag, entitlement and currency updates, then
       ServerAccountOperationResult(TakeItem, Ok) (the window waits for the bag
       update before it refreshes). A grant that can't be saved undoes the
       removal: the row stays, for another try, and the answer is GenericFail.

  A **Multi-Claim** item (`multi_claim?/1`, AccountItem flags bit 1) "has an
  unlimited number of uses for your account! This means you can bind a
  Multi-Claim item to all of your characters" (client text 615280). Four things
  differ for it:

    * the copy in the bags is bound to the character who claimed it;
    * the row stays, and no removal is sent;
    * it is never one character's: a binding on the row (a store purchase that
      named a character) is neither checked nor sent;
    * a second take is refused where the item's own prerequisite says so. Most
      rows have the condition "not in your bags, equipment or bank" (type 246)
      and "not learned yet" (mounts, pets, dyes, costumes, flair), so the second
      take of a double click is a Prereq. Conditions the server can't decide
      (loyalty, 270) are trusted to the client's gate, as above. Rows with no such
      condition can be taken again and again; there the same row twice within
      1,000 ms on one connection counts as a double click (AlreadyClaimed).

  Every function takes a context `%{account_id, character_id, character}` and
  returns `{packets, effects}`: the structs to send in order, and what the
  caller does besides (`:items_changed`; `{:redeemed, item_id}` when an item
  went to the character's bags, for the quest objectives that ask the player
  to redeem a store item, `BezgelorWorld.Zone.PlayerQuests.redeemed/2`).
  """

  alias BezgelorData.{Derived, Store}
  alias BezgelorDb.AccountItems, as: Db
  alias BezgelorDb.{Characters, Repo}
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorProtocol.Packets.World.PendingAccountItem
  alias BezgelorWorld.Spell.Unit

  alias BezgelorProtocol.Packets.World.{
    ServerAccountItemAdd,
    ServerAccountItemRemove,
    ServerAccountItems,
    ServerAccountOperationResult,
    ServerGenericError,
    ServerPendingAccountItemAdd,
    ServerPendingAccountItemRemove,
    ServerPendingAccountItemsAdd
  }

  alias BezgelorWorld.Account.{Currencies, Entitlements, Unlocks}
  alias BezgelorWorld.{Bank, EconomyEvents, Inventory}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Storefront
  alias BezgelorWorld.Storefront.Catalog
  alias BezgelorWorld.Trade.Rules
  alias BezgelorWorld.Vendor

  import Bitwise

  require Logger

  # AccountOperation
  @op_claim_pending 1
  @op_return_pending 2
  @op_take_item 3
  @op_gift_item 4

  # AccountOperationResult
  @ok 0
  @generic_fail 1
  @invalid_account_item 8
  @already_claimed 13
  @max_entitlement_count 14
  @no_gifting 16
  @cannot_return 19
  @prereq 20

  # PrerequisiteType: level, race, class, other prerequisite, Spell4Base known
  @evaluable_types [1, 2, 3, 11, 214]

  # AccountItem flags bit 1: Multi-Claim
  @multi_claim 0x2
  # The same Multi-Claim row again this soon is a double click, not a second use (designed).
  @double_click_ms 1_000

  @doc "AccountOperationResult values the server sends."
  def results,
    do: %{
      ok: @ok,
      generic_fail: @generic_fail,
      invalid_account_item: @invalid_account_item,
      already_claimed: @already_claimed,
      max_entitlement_count: @max_entitlement_count,
      no_gifting: @no_gifting,
      cannot_return: @cannot_return,
      prereq: @prereq
    }

  @doc "Is this AccountItem.tbl row a Multi-Claim item: one that stays in the account inventory when taken?"
  @spec multi_claim?(map()) :: boolean()
  def multi_claim?(entry), do: ((Map.get(entry, :flags) || 0) &&& @multi_claim) != 0

  @doc """
  Whether an Item2 id can be claimed again once it is gone, so that whatever it fetched could be fetched
  for ever. Vendors and salvage give nothing for one (our choice, `docs/design/designed-values.md`).

  A Multi-Claim account item gives it, and one of three things holds:

    * the server hands that account item out (`handed_out/0`). Refused for everyone, as an item in the bags
      is only its Item2 id and does not say how it was got;
    * a player can pass the item on, so somebody else could sell it: it doesn't bind on pickup. Not for junk,
      which creatures drop. Refused for everyone too;
    * `account_id`'s own account inventory still holds that account item, whichever of its characters asks:
      one the store sold before it had retail's catalog, or one staff gave. `account_id` may be a function
      that finds it, called only when this reason is the one to ask.
  """
  @spec claimable_again?(non_neg_integer(), integer() | nil | (-> integer() | nil)) :: boolean()
  def claimable_again?(item_id, account_id \\ nil) do
    case multi_claim_items() do
      %{^item_id => item} ->
        item.handed_out? or item.can_be_passed_on? or
          held_by?(account_id, item.account_item_ids)

      _ ->
        false
    end
  end

  defp held_by?(nil, _ids), do: false
  defp held_by?(find, ids) when is_function(find, 0), do: held_by?(find.(), ids)
  defp held_by?(account_id, ids), do: Db.holds_any?(account_id, ids)

  # What the tables say of each Item2 id a Multi-Claim account item gives. Worked out once and kept in
  # `BezgelorData.Derived`, which drops it when the game data is loaded again; the checksums of the code that
  # works it out drop it when that is hot loaded.
  defp multi_claim_items do
    version = for module <- [__MODULE__, Catalog, Rules, Vendor], do: module.module_info(:md5)
    Derived.memo({__MODULE__, :multi_claim_items}, version, &build_multi_claim_items/0)
  end

  defp build_multi_claim_items do
    handed_out = handed_out()

    ids =
      for entry <- Store.list(:account_items),
          multi_claim?(entry),
          item_id = Map.get(entry, :item2Id),
          is_integer(item_id) and item_id > 0,
          do: {item_id, entry.id}

    ids
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {item_id, ids} ->
      {item_id,
       %{
         account_item_ids: ids,
         handed_out?: Enum.any?(ids, &(&1 in handed_out)),
         can_be_passed_on?: not Rules.soulbound?(item_id) and not Vendor.junk?(item_id)
       }}
    end)
  end

  @doc """
  The AccountItem ids the server hands out: what the store sells, the daily login and the reward tracks give,
  and the chests that hold one (`BezgelorWorld.Crafting.Salvage`). Staff commands are not counted.
  """
  @spec handed_out() :: MapSet.t()
  def handed_out do
    chests =
      for chest <- Store.list(:decor_chests),
          id <- chest.account_items,
          into: MapSet.new(),
          do: id

    Catalog.sold_account_items()
    |> MapSet.union(Catalog.reward_only())
    |> MapSet.union(chests)
  end

  # -- the lists the client holds ---------------------------------------------------

  @doc "The packets that give the client its account inventory and pending items at world entry."
  @spec initial_packets(integer()) :: [struct()]
  def initial_packets(account_id) do
    pending = Db.pending(account_id)

    [list_packet(account_id)] ++
      if(pending == [],
        do: [],
        else: [
          %ServerPendingAccountItemsAdd{items: Enum.map(pending, &PendingAccountItem.from_row/1)}
        ]
      )
  end

  @doc "Add an item to the account inventory (GM, admin, purchases). Pushes ServerAccountItemAdd."
  @spec grant(integer(), integer(), keyword()) :: {:ok, [struct()]} | {:error, :unknown_item}
  def grant(account_id, account_item_id, opts \\ []) do
    with {:ok, _entry} <- Store.get_account_item(account_item_id) |> known(),
         {:ok, row} <- Db.add(account_id, account_item_id, opts) do
      Logger.info("[AccountItem] account item #{account_item_id} granted", account_id: account_id)

      :telemetry.execute([:bezgelor, :account, :item_granted], %{count: 1}, %{
        account_item_id: account_item_id
      })

      {:ok, [%ServerAccountItemAdd{item: wire_item(row)}]}
    end
  end

  @doc "Add a pending item (a gift or purchase waiting to be claimed). Pushes ServerPendingAccountItemAdd."
  @spec grant_pending(integer(), integer(), keyword()) ::
          {:ok, [struct()]} | {:error, :unknown_item}
  def grant_pending(account_id, account_item_id, opts \\ []) do
    with {:ok, _entry} <- Store.get_account_item(account_item_id) |> known(),
         {:ok, row} <- Db.add_pending(account_id, account_item_id, opts) do
      Logger.info("[AccountItem] pending account item #{account_item_id} granted",
        account_id: account_id
      )

      {:ok, [%ServerPendingAccountItemAdd{item: PendingAccountItem.from_row(row)}]}
    end
  end

  # -- take --------------------------------------------------------------------------

  @doc "Take an account inventory row into the character (see the module doc)."
  @spec take(map(), integer()) :: {[struct()], [atom() | {atom(), integer()}]}
  def take(ctx, user_inventory_id) do
    with {:ok, row} <- row(ctx, user_inventory_id),
         {:ok, entry} <- entry(row),
         :ok <- binding(ctx, row, entry),
         :ok <- prerequisite(ctx, entry),
         :ok <- double_click(ctx, row, entry),
         {:ok, grants} <- hand_over(ctx, row, entry) do
      EconomyEvents.items(ctx[:character_id], grants.gained, :account_item)

      Logger.info("[AccountItem] account item #{row.account_item_id} taken",
        character_id: ctx[:character_id]
      )

      :telemetry.execute([:bezgelor, :account, :item_taken], %{count: 1}, %{
        account_item_id: row.account_item_id
      })

      {taken(row, entry, grants.packets),
       if(grants.items_changed?, do: [:items_changed, {:redeemed, entry.item2Id}], else: []) ++
         if(multi_claim?(entry), do: [{:multi_claim_taken, row.id}], else: [])}
    else
      {:error, :item_inventory_full} ->
        Logger.warning("[AccountItem] take #{user_inventory_id} refused: bags full",
          character_id: ctx[:character_id]
        )

        {[%ServerGenericError{error: ServerGenericError.item_inventory_full()}], []}

      {:error, code} ->
        Logger.warning("[AccountItem] take #{user_inventory_id} refused: #{inspect(code)}",
          character_id: ctx[:character_id]
        )

        {[result(@op_take_item, code_value(code))], []}
    end
  end

  # The row goes and what it gives arrives, or neither: a grant that fails puts the row back.
  defp hand_over(ctx, row, entry) do
    in_turn(ctx, entry, fn ->
      with {:ok, plan} <- plan(ctx, entry),
           %{} <- use_row(ctx, row, entry),
           {:ok, grants} <- apply_plan(ctx, entry, plan) do
        grants
      else
        # deleted between the check and the take
        nil -> Repo.rollback(:invalid_account_item)
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  rescue
    error ->
      Logger.error(
        "[AccountItem] could not save the take of #{row.id}: #{Exception.message(error)}",
        character_id: ctx[:character_id]
      )

      {:error, :generic_fail}
  end

  # An item goes into the bags, which the zone fills too: like a vendor's exchange, it waits for the
  # loot that is queued and keeps new loot out until it has committed (`Inventory.exchange/2`).
  defp in_turn(%{character_id: character_id}, %{item2Id: item_id}, save)
       when is_integer(character_id) and item_id != 0 do
    Inventory.exchange(character_id, fn ->
      case Characters.lock_for_write(character_id) do
        :ok -> save.()
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp in_turn(_ctx, _entry, save), do: Repo.transaction(save)

  @doc """
  Claim a pending item (`ClientPendingAccountItemClaim`). It works at the character list (no
  character) and in the world.

  A pending row that is pure currency becomes that currency, not an inventory row: the client
  never shows a row that grants account currency (`AccountItemLib.GetAccountItems` skips it), so
  an inventory row would be a claim the player cannot see or take. The AccountItem table's row
  decides (`BezgelorWorld.Storefront.currency_components/1`), as for the login's conversion: the
  row is removed and the currency credited in one database transaction
  (`BezgelorDb.AccountItems.claim_pending_currency/3`), and the client gets the removal, the grant
  and the result.
  A refused credit (a currency at its maximum) keeps the pending row and answers GenericFail.

  Every other row - an ordinary item, or one that is also gated by a prerequisite - takes the
  account inventory path: it moves from the pending list into the inventory, and the client gets
  the removal, the item add and the result. A claim of a transaction id the account does not have
  is answered AlreadyClaimed, as before.
  """
  @spec claim(map(), String.t()) :: {[struct()], [atom()]}
  def claim(ctx, transaction_id) do
    case Db.get_pending(ctx.account_id, transaction_id) do
      nil ->
        warn_unknown(ctx, transaction_id)
        {[result(@op_claim_pending, @already_claimed)], []}

      row ->
        case Map.fetch(Storefront.currency_components([row]), row.account_item_id) do
          {:ok, %{currency_id: currency_id, amount: amount}} ->
            claim_currency(ctx, transaction_id, currency_id, amount, row.account_item_id)

          :error ->
            claim_item(ctx, transaction_id)
        end
    end
  end

  defp claim_currency(ctx, transaction_id, currency_id, amount, account_item_id) do
    plan = %{
      account_item_id: account_item_id,
      currency_id: currency_id,
      amount: amount,
      reason: "account_item_claim",
      actor: "claim"
    }

    case Db.claim_pending_currency(ctx.account_id, transaction_id, plan) do
      {:ok, result} ->
        Logger.info(
          "[AccountItem] pending item #{transaction_id} claimed as #{result.amount} of " <>
            "currency #{result.currency_id}, balance #{result.balance}",
          character_id: ctx[:character_id]
        )

        {[%ServerPendingAccountItemRemove{transaction_id: transaction_id, redeemed: true}] ++
           Currencies.credited(
             ctx.account_id,
             result.currency_id,
             result.amount,
             result.balance,
             "account_item_claim"
           ) ++ [result(@op_claim_pending, @ok)], []}

      {:error, :not_found} ->
        warn_unknown(ctx, transaction_id)
        {[result(@op_claim_pending, @already_claimed)], []}

      {:error, reason} ->
        # The row and the ledger are as they were (the transaction rolled back): the claim can be
        # tried again when what refused it is gone.
        Logger.warning(
          "[AccountItem] claim of pending item #{transaction_id} refused: #{inspect(reason)}",
          character_id: ctx[:character_id]
        )

        {[result(@op_claim_pending, @generic_fail)], []}
    end
  end

  defp claim_item(ctx, transaction_id) do
    case Db.claim_pending(ctx.account_id, transaction_id) do
      {:ok, row} ->
        Logger.info("[AccountItem] pending item #{transaction_id} claimed",
          character_id: ctx[:character_id]
        )

        {[
           %ServerPendingAccountItemRemove{transaction_id: transaction_id, redeemed: true},
           %ServerAccountItemAdd{item: wire_item(row)},
           result(@op_claim_pending, @ok)
         ], []}

      {:error, :not_found} ->
        warn_unknown(ctx, transaction_id)
        {[result(@op_claim_pending, @already_claimed)], []}
    end
  end

  defp warn_unknown(ctx, transaction_id) do
    Logger.warning("[AccountItem] claim of unknown pending item #{inspect(transaction_id)}",
      character_id: ctx[:character_id]
    )
  end

  @doc "Gifting isn't supported: the answer the client's gift buttons get."
  @spec refuse_gift() :: [struct()]
  def refuse_gift, do: [result(@op_gift_item, @no_gifting)]

  @doc "Returning a received gift isn't supported."
  @spec refuse_return() :: [struct()]
  def refuse_return, do: [result(@op_return_pending, @cannot_return)]

  # -- checks ------------------------------------------------------------------------

  defp row(ctx, id) do
    case Db.get(ctx.account_id, id) do
      nil -> {:error, :invalid_account_item}
      row -> {:ok, row}
    end
  end

  # A row bound to a character is that character's; a Multi-Claim row is every character's.
  defp binding(ctx, row, entry) do
    if row.character_id in [nil, ctx[:character_id]] or multi_claim?(entry),
      do: :ok,
      else: {:error, :invalid_account_item}
  end

  # The row this take uses: a Multi-Claim row stays, any other is deleted (nil: already gone).
  defp use_row(ctx, row, entry) do
    if multi_claim?(entry), do: row, else: Db.take(ctx.account_id, row.id)
  end

  # What a take sends. After the Ok the client's Account Inventory waits for the next bag update to draw its
  # list again, and with it the lock on what the character can't take (`OnAccountOperationResults` of the
  # client's AccountInventory.lua). So the Ok goes before the item of a row that stays: after it, the window
  # kept showing the row as free until it was opened again. A row that goes is taken off the list by its removal.
  defp taken(row, entry, granted) do
    ok = result(@op_take_item, @ok)

    if multi_claim?(entry),
      do: [ok | granted],
      else: [%ServerAccountItemRemove{id: row.id} | granted] ++ [ok]
  end

  # The deleted row stops the second take of any other item, and the prerequisite that of most
  # Multi-Claim items. The connection remembers its last one (`Appearance.Session`).
  defp double_click(ctx, row, entry) do
    with true <- multi_claim?(entry),
         {id, at} when id == row.id <- (ctx[:session] || %{})[:multi_claim_taken],
         true <- System.monotonic_time(:millisecond) - at < @double_click_ms do
      {:error, :already_claimed}
    else
      _ -> :ok
    end
  end

  defp entry(row) do
    case Store.get_account_item(row.account_item_id) do
      {:ok, entry} -> {:ok, entry}
      :error -> {:error, :invalid_account_item}
    end
  end

  defp prerequisite(_ctx, %{prerequisiteId: id}) when id in [0, nil], do: :ok

  defp prerequisite(ctx, %{prerequisiteId: id} = entry) do
    cond do
      multi_claim?(entry) ->
        multi_claim_prerequisite(ctx, id)

      not evaluable?(id) ->
        Logger.debug(
          "[AccountItem] prerequisite #{id} has conditions the server can't evaluate; trusting the client"
        )

        :ok

      Prerequisite.met?(id, unit(ctx)) ->
        :ok

      true ->
        {:error, :prereq}
    end
  end

  # The row stays, so only the prerequisite stops a character that has the item already:
  # refused as soon as what the server can decide refuses it.
  defp multi_claim_prerequisite(ctx, id) do
    with {:ok, _} <- Store.get_prerequisite(id),
         false <- Prerequisite.decide(id, Map.put(unit(ctx), :type, :player)) do
      {:error, :prereq}
    else
      _ -> :ok
    end
  end

  @doc false
  # Can the server judge this prerequisite? Every condition must be of a type it reads.
  def evaluable?(id, depth \\ 0)
  def evaluable?(_id, depth) when depth > 4, do: false

  def evaluable?(id, depth) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        conditions =
          for i <- 0..2,
              type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
              type != 0,
              do: {type, Map.get(entry, :"objectId#{i}", 0)}

        Enum.all?(conditions, fn
          {11, other} -> evaluable?(other, depth + 1)
          {type, _} -> type in @evaluable_types
        end)

      :error ->
        false
    end
  end

  defp unit(ctx) do
    character = ctx[:character] || %{}

    Unit.player_facts(character, %{abilities: abilities(character)})
  end

  defp abilities(%{id: _} = character) do
    AbilityPackets.abilities(character) ++
      AbilityPackets.mount_abilities(character) ++
      AbilityPackets.pet_abilities(character)
  rescue
    _ -> []
  end

  defp abilities(_), do: []

  # What taking would do, checked without changing anything.
  defp plan(ctx, entry) do
    with {:ok, bags} <- bag_plan(ctx, entry),
         :ok <- entitlement_plan(ctx, entry) do
      {:ok, %{bags: bags}}
    end
  end

  defp bag_plan(_ctx, %{item2Id: 0}), do: {:ok, nil}

  defp bag_plan(%{character_id: nil}, _entry), do: {:error, :generic_fail}

  # A claimed copy of a Multi-Claim item is its character's own: bound.
  defp bag_plan(ctx, %{item2Id: item_id} = entry) do
    model = Inventory.load(ctx.character_id)
    opts = if multi_claim?(entry), do: [attrs: %{bound: true}], else: []

    case Inventory.create(model, item_id, 1, :account_item, opts) do
      {:ok, model} -> {:ok, model}
      {:error, :item_inventory_full} -> {:error, :item_inventory_full}
      {:error, _} -> {:error, :generic_fail}
    end
  end

  defp entitlement_plan(_ctx, %{entitlementId: 0}), do: :ok

  defp entitlement_plan(ctx, %{entitlementId: id, entitlementCount: count} = entry) do
    scope = Entitlements.item_scope(entry)

    case Entitlements.check_add(ctx, id, count, scope) do
      :ok -> no_more_bank_slots_when_full(ctx, id, scope)
      {:error, :over_max} -> {:error, :max_entitlement_count}
      {:error, :unknown} -> {:error, :invalid_account_item}
      # (No character, or a disabled entitlement: nothing would be granted, so the item stays.)
      {:error, _reason} -> {:error, :generic_fail}
    end
  end

  # A character's bank slots are capped by the bank itself, not by the entitlement's maximum.
  defp no_more_bank_slots_when_full(ctx, id, :character) do
    if id == Bank.entitlement() and Bank.Slots.of(ctx.character_id).total >= Bank.max_bag_slots(),
      do: {:error, :max_entitlement_count},
      else: :ok
  end

  defp no_more_bank_slots_when_full(_ctx, _id, _scope), do: :ok

  # -- grants ------------------------------------------------------------------------

  # Runs in `hand_over/3`'s transaction: the first grant that fails ends it.
  defp apply_plan(ctx, entry, plan) do
    empty = %{packets: [], items_changed?: false, gained: []}

    with {:ok, acc} <- grant_item(empty, plan.bags),
         {:ok, acc} <- grant_entitlement(acc, ctx, entry),
         {:ok, acc} <- grant_currency(acc, ctx, entry) do
      {:ok, grant_unlock(acc, ctx, entry)}
    end
  end

  defp grant_item(acc, nil), do: {:ok, acc}

  defp grant_item(acc, model) do
    # The gain goes on the event stream once the transaction has committed (`take/2`).
    with {:ok, packets} <- Inventory.commit(model, emit: false, flush_pending: false) do
      {:ok,
       %{
         acc
         | packets: acc.packets ++ packets,
           items_changed?: true,
           gained: Inventory.item_deltas(model)
       }}
    end
  end

  defp grant_entitlement(acc, _ctx, %{entitlementId: 0}), do: {:ok, acc}

  defp grant_entitlement(acc, ctx, %{entitlementId: id, entitlementCount: count} = entry) do
    opts = [scope: Entitlements.item_scope(entry), to: ctx[:character_id]]

    with {:ok, _count, packets} <- Entitlements.add(ctx, id, count, opts),
         do: {:ok, %{acc | packets: acc.packets ++ packets}}
  end

  defp grant_currency(acc, _ctx, %{accountCurrencyEnum: 0}), do: {:ok, acc}

  defp grant_currency(acc, ctx, %{accountCurrencyEnum: currency, accountCurrencyAmount: amount})
       when amount > 0 do
    with {:ok, _balance, packets} <-
           Currencies.grant(ctx.account_id, currency, amount, "account_item"),
         do: {:ok, %{acc | packets: acc.packets ++ packets}}
  end

  defp grant_currency(acc, _ctx, _entry), do: {:ok, acc}

  defp grant_unlock(acc, _ctx, %{genericUnlockSetId: 0}), do: acc

  defp grant_unlock(acc, ctx, %{genericUnlockSetId: set}) do
    {_status, packets} = Unlocks.unlock_set(ctx.account_id, set)
    %{acc | packets: acc.packets ++ packets}
  end

  # -- wire --------------------------------------------------------------------------

  # The item's Identity carries the realm too: an item bound to a character is that character's
  # (realm, id) pair on the wire, and the client reads it as one identity (a realm of 0 never
  # matches the real character). Unbound items stay identity 0, and so does a Multi-Claim item,
  # which is every character's.
  @doc false
  def wire_item(row) do
    bound = if shared?(row.account_item_id), do: nil, else: row.character_id

    %{
      id: row.id,
      account_item_id: row.account_item_id,
      character_id: bound,
      realm_id: if(bound, do: BezgelorCore.Realm.id(), else: 0)
    }
  end

  defp shared?(account_item_id) do
    case Store.get_account_item(account_item_id) do
      {:ok, entry} -> multi_claim?(entry)
      :error -> false
    end
  end

  @doc "The whole account inventory as one ServerAccountItems (the client replaces its list with it)."
  @spec list_packet(integer()) :: struct()
  def list_packet(account_id) do
    items = Db.list(account_id)

    Logger.info(
      "[AccountItem] sending #{length(items)} account items to account #{account_id}: " <>
        inspect(Enum.map(items, &{&1.id, &1.account_item_id, &1.character_id}))
    )

    %ServerAccountItems{items: Enum.map(items, &wire_item/1)}
  end

  defp result(operation, value),
    do: %ServerAccountOperationResult{operation: operation, result: value}

  defp code_value(:invalid_account_item), do: @invalid_account_item
  defp code_value(:prereq), do: @prereq
  defp code_value(:already_claimed), do: @already_claimed
  defp code_value(:max_entitlement_count), do: @max_entitlement_count
  # The plan's :generic_fail, or whatever kept a grant from being saved.
  defp code_value(_reason), do: @generic_fail

  defp known({:ok, entry}), do: {:ok, entry}
  defp known(:error), do: {:error, :unknown_item}
end
