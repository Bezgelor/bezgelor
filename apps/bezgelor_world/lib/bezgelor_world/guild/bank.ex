defmodule BezgelorWorld.Guild.Bank do
  @moduledoc """
  The guild bank: tabs of items and the guild's credits, designed from the
  client (NexusForever has only the message layouts): the Lua `GuildBank`
  addon, the decompiled senders in `Guild:BeginBankItemTransfer`,
  `EndBankItemTransfer`, `MoveBankItemToInventory`, `DepositMoney` and
  `WithdrawMoney`, and the rank bits of `SetBankTabPermissions`.

  ## What the client sends

  | Message | Meaning |
  |---|---|
  | `ClientGuildBankTabOpen` (location 100 + tab) | send the tab's items |
  | `ClientGuildBankTransaction2`, destination in the bank | deposit from the bags |
  | `ClientGuildBankTransaction2`, destination the inventory | withdraw (right click uses the first free slot) |
  | `ClientGuildBankTransaction` | move inside the bank (same tab or another) |
  | `ClientGuildBankMoneyTransaction` | credits: negative deposits, positive withdraws |

  ## Rules (designed)

  * The player must be a member of a **guild** (type 1) or warparty with a rank that sees
    the tab; a guild has as many tabs as bank tab perks (up to 5, 128 slots each).
  * Deposit needs the rank's deposit bit; a bound item can't go in. A stack
    may be split (the count the client sends, 0 = all). A stack dropped on the
    same item merges up to the stack limit; dropping on a different item is refused.
  * Withdraw needs a withdraw limit above 0 (`Permissions.withdraw_limits/0`:
    0, 1, 2, 5, 10, 25, 50 or unlimited **withdrawals** a day per tab; the UI
    counts withdrawals, not items). The item goes to the bags (stackable items
    merge); a full bag refuses.
  * Moving inside a tab needs its deposit bit or a withdraw limit, and counts
    nothing. Moving to another tab is a withdrawal from the one and a deposit in
    the other: it needs both rights and is one of the day's withdrawals of the tab
    the item leaves, for a whole stack or a part. Dropping on another item swaps
    them (between two tabs an item leaves each, so both rights and one withdrawal
    in both), on the same item merges.
  * Credits: a deposit needs the credits on the character, a withdrawal needs the
    rank's money limit for the day (copper; -1 unlimited) and the credits in the
    bank. The day is the UTC date.
  * Every deposit and withdrawal of an item or credits is logged (the log the
    bank window shows); moves are not.
  * A **warparty** (type 3) has one tab, for its boss tokens and warplot kits only
    (`Warplots.Rules.bankable?/1`), and no credits. What is in it is used there: nothing can be withdrawn.

  ## Reliability

  Every operation is **one database transaction** holding the guild's data row
  (and the member's row) locked: the player's items and credits, the bank's
  items and credits, the day's counters and the log line change together or not at
  all, so two members racing, a disconnect or a crash can't duplicate or lose
  anything. After the commit the manager is told, and sends the changes to the
  members who have the tab open.
  """

  alias BezgelorData.Store
  alias BezgelorDb.Guilds
  alias BezgelorDb.Schema.GuildBankItem
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P
  alias BezgelorProtocol.Packets.World.ServerCombatReward
  alias BezgelorWorld.Guild.{Manager, Permissions, Result, Rules}
  alias BezgelorWorld.Inventory

  require Logger

  # The guild types with a bank: a guild, and a warparty (`BezgelorWorld.Warplots`), whose bank holds what its warplot
  # uses and gives nothing back.
  @warparty 3
  @banks [1, @warparty]

  @slots 128
  @credits 1
  @location_inventory 1
  @tab_base 100

  @type ctx :: %{character_id: integer(), character_name: String.t()}

  @doc "Slots per bank tab."
  def slots, do: @slots

  ## Tab contents

  @doc "`ClientGuildBankTabOpen`: the items of tab `location - 100`, or the reason it can't be seen."
  @spec open_tab(ctx(), integer(), integer()) :: [struct()]
  def open_tab(ctx, gid, location) do
    tab = location - @tab_base

    with {:ok, access} <- access(gid, ctx.character_id),
         :ok <- tab_exists(access, tab),
         :ok <- visible(access, tab) do
      Manager.tab_opened(ctx.character_id, gid, tab)
      items = Guilds.bank_items(gid, tab)
      [%P.BankTabInventory{id: gid, tab: location, items: Enum.map(items, &wire/1)}]
    else
      {:error, reason} -> refuse(ctx, gid, :open_tab, reason)
    end
  end

  ## Items

  @doc """
  Deposit from the bags: `req` has `tab` (0-based), `slot` (0-based, nil for the
  first free one), `inventory_guid` and `count` (0 = the whole stack).
  Returns the packets for the requester.
  """
  @spec deposit(ctx(), integer(), map()) :: [struct()]
  def deposit(ctx, gid, req) do
    cid = ctx.character_id
    now = DateTime.utc_now()

    # The player's queued write-behind writes (loot, credits) land first, before the transaction.
    BezgelorDb.WriteBehind.flush(cid)

    result =
      Guilds.transaction(fn ->
        access = lock(gid, cid)
        tab = req.tab
        check!(tab_exists(access, tab))
        check!(visible(access, tab))
        perms = Permissions.tab(access.rank.bank_permissions, tab)
        check!(if perms.deposit, do: :ok, else: {:error, :bank_tab_does_not_accept_deposits})

        model = Inventory.load(cid)

        item =
          case Inventory.get_item_by_guid(model, req.inventory_guid) do
            %{location: @location_inventory} = i -> i
            _ -> rollback(:no_bank_item_selected)
          end

        if BezgelorWorld.Trade.Rules.soulbound?(item.item_id, Map.get(item.stored, :bound) == true),
          do: rollback(:cannot_deposit_bank_item)

        if access.type == @warparty and not BezgelorWorld.Warplots.Rules.bankable?(item.item_id),
          do: rollback(:cannot_deposit_bank_item)

        count = pick_count(req.count, item.quantity)
        slot = req.slot || Guilds.first_free_slot(gid, tab, @slots) || rollback(:cannot_deposit_bank_item)
        if slot not in 0..(@slots - 1), do: rollback(:cannot_deposit_bank_item)

        before = touched(gid, tab, slot)

        moved =
          case Guilds.lock_bank_slot(gid, tab, slot) do
            nil ->
              {:ok, _} = Guilds.insert_bank_item(snapshot(item, gid, tab, slot, count))
              count

            %{item_id: id} = row when id == item.item_id ->
              room = row.max_stack - row.quantity
              if room <= 0, do: rollback(:cannot_deposit_bank_item)
              n = min(count, room)
              {:ok, _} = Guilds.update_bank_item(row, %{quantity: row.quantity + n})
              n

            _other ->
              rollback(:cannot_deposit_bank_item)
          end

        model =
          if moved == item.quantity do
            {:ok, model, _} = Inventory.take_whole(model, item.id, :player_requested)
            model
          else
            Inventory.set_stack_count(model, item, item.quantity - moved, :player_requested)
          end

        packets =
          case Inventory.commit(model) do
            {:ok, packets} -> packets
            {:error, reason} -> rollback(reason)
          end

        log!(gid, 100_000 + 1000 * tab, cid, item.item_id, moved, now)
        {packets, diff(gid, before, touched(gid, tab, slot)), tab, slot, item.item_id, moved}
      end)

    case result do
      {:ok, {packets, tab_packets, tab, slot, item_id, moved}} ->
        Logger.info("[Guild] #{ctx.character_name} deposited #{moved} x item #{item_id} into tab #{tab} slot #{slot} of guild #{gid}")
        telemetry(:deposit_item, %{count: moved}, %{guild: gid})
        Manager.bank_changed(gid, %{tab_packets: tab_packets})
        packets

      {:error, reason} ->
        refuse(ctx, gid, :deposit, reason)
    end
  end

  @doc """
  Withdraw to the bags: `req` has `tab`, `slot` (0-based, the bank slot),
  `count` (0 = all). The item goes to the first free bag slot (stackable
  items merge into stacks).
  """
  @spec withdraw(ctx(), integer(), map()) :: [struct()]
  def withdraw(ctx, gid, req) do
    cid = ctx.character_id

    # The player's queued write-behind writes (loot, credits) land first, before the transaction.
    BezgelorDb.WriteBehind.flush(cid)

    result =
      Guilds.transaction(fn ->
        access = lock(gid, cid)
        now = DateTime.utc_now()
        tab = req.tab
        check!(tab_exists(access, tab))
        check!(visible(access, tab))
        # (Nothing comes out of a warparty's bank.)
        if access.type == @warparty, do: rollback(:bank_tab_cannot_withdraw)
        withdraw = count_withdrawal!(access, withdrawals_today(access.member, now), tab)

        if req.slot not in 0..(@slots - 1), do: rollback(:no_bank_item_selected)
        row = Guilds.lock_bank_slot(gid, tab, req.slot) || rollback(:no_bank_item_selected)
        before = touched(gid, tab, req.slot)
        count = pick_count(req.count, row.quantity)
        info = Inventory.item_info(row.item_id)
        model = Inventory.load(cid)

        model =
          if info.stackable? do
            case Inventory.create(model, row.item_id, count, :player_requested) do
              {:ok, model} -> model
              {:error, _} -> rollback(:cannot_withdraw_bank_item)
            end
          else
            case Inventory.add(model, row.item_id, count, :player_requested, bank_attrs(row)) do
              {:ok, model} -> model
              {:error, _} -> rollback(:cannot_withdraw_bank_item)
            end
          end

        packets =
          case Inventory.commit(model) do
            {:ok, packets} -> packets
            {:error, reason} -> rollback(reason)
          end

        if count == row.quantity,
          do: Guilds.delete_bank_item(row),
          else: {:ok, _} = Guilds.update_bank_item(row, %{quantity: row.quantity - count})

        save_withdrawals!(gid, cid, withdraw, now)
        log!(gid, 100_000 + 1000 * tab + 1, cid, row.item_id, count, now)

        {packets, diff(gid, before, touched(gid, tab, req.slot)), withdraw, row.item_id, count}
      end)

    case result do
      {:ok, {packets, tab_packets, withdraw, item_id, count}} ->
        Logger.info("[Guild] #{ctx.character_name} withdrew #{count} x item #{item_id} from tab #{req.tab} of guild #{gid}")
        telemetry(:withdraw_item, %{count: count}, %{guild: gid})
        Manager.bank_changed(gid, %{tab_packets: tab_packets, member: {cid, withdraw}})
        packets

      {:error, reason} ->
        refuse(ctx, gid, :withdraw, reason)
    end
  end

  @doc """
  Move inside the bank: `req` has `from` and `to` as `{tab, slot}` and `count`
  (0 = all). Between two tabs it is one of the day's withdrawals of the tab an item leaves.
  """
  @spec move(ctx(), integer(), map()) :: [struct()]
  def move(ctx, gid, %{from: {from_tab, from_slot}, to: {to_tab, to_slot}} = req) do
    cid = ctx.character_id

    result =
      Guilds.transaction(fn ->
        access = lock(gid, cid)
        now = DateTime.utc_now()
        for tab <- Enum.uniq([from_tab, to_tab]), do: (check!(tab_exists(access, tab)); check!(visible(access, tab)))
        if to_slot not in 0..(@slots - 1), do: rollback(:cannot_deposit_bank_item)

        same_tab? = from_tab == to_tab
        from_perm = Permissions.tab(access.rank.bank_permissions, from_tab)
        to_perm = Permissions.tab(access.rank.bank_permissions, to_tab)

        allowed =
          if same_tab?,
            do: from_perm.deposit or Permissions.items_per_day(from_perm.limit_id) != 0,
            else: to_perm.deposit

        unless allowed, do: rollback(:bank_tab_does_not_accept_deposits)

        # nil: nothing to count, the item stays in its tab.
        withdraw =
          unless same_tab?,
            do: count_withdrawal!(access, withdrawals_today(access.member, now), from_tab)

        if from_slot not in 0..(@slots - 1) or {from_tab, from_slot} == {to_tab, to_slot},
          do: rollback(:no_bank_item_selected)

        before = touched(gid, from_tab, from_slot) ++ touched(gid, to_tab, to_slot)
        source = Guilds.lock_bank_slot(gid, from_tab, from_slot) || rollback(:no_bank_item_selected)
        target = Guilds.lock_bank_slot(gid, to_tab, to_slot)
        count = pick_count(req.count, source.quantity)

        withdraw =
          cond do
            target == nil and count == source.quantity ->
              {:ok, _} = Guilds.update_bank_item(source, %{tab: to_tab, slot: to_slot})
              withdraw

            target == nil ->
              {:ok, _} = Guilds.update_bank_item(source, %{quantity: source.quantity - count})
              {:ok, _} = Guilds.insert_bank_item(clone(source, to_tab, to_slot, count))
              withdraw

            target.item_id == source.item_id and target.quantity < target.max_stack ->
              n = min(count, target.max_stack - target.quantity)
              {:ok, _} = Guilds.update_bank_item(target, %{quantity: target.quantity + n})

              if n == source.quantity,
                do: Guilds.delete_bank_item(source),
                else: {:ok, _} = Guilds.update_bank_item(source, %{quantity: source.quantity - n})

              withdraw

            count == source.quantity ->
              # swap: the target leaves its tab for the source's, with the same rights
              unless same_tab? or from_perm.deposit,
                do: rollback(:bank_tab_does_not_accept_deposits)

              withdraw = withdraw && count_withdrawal!(access, withdraw, to_tab)

              # Park the target on a slot nobody uses while the source moves. It comes back from there: against the row
              # as it was, a slot with the same number would not be written.
              {:ok, parked} = Guilds.update_bank_item(target, %{slot: -1})
              {:ok, _} = Guilds.update_bank_item(source, %{tab: to_tab, slot: to_slot})
              {:ok, _} = Guilds.update_bank_item(parked, %{tab: from_tab, slot: from_slot})
              withdraw

            true ->
              rollback(:cannot_deposit_bank_item)
          end

        if withdraw, do: save_withdrawals!(gid, cid, withdraw, now)
        after_rows = touched(gid, from_tab, from_slot) ++ touched(gid, to_tab, to_slot)
        {diff(gid, before, after_rows), withdraw}
      end)

    case result do
      {:ok, {tab_packets, nil}} ->
        Manager.bank_changed(gid, %{tab_packets: tab_packets})
        []

      {:ok, {tab_packets, withdraw}} ->
        Manager.bank_changed(gid, %{tab_packets: tab_packets, member: {cid, withdraw}})
        []

      {:error, reason} ->
        refuse(ctx, gid, :move, reason)
    end
  end

  ## Credits

  @doc """
  `ClientGuildBankMoneyTransaction`: `amount` is signed, negative a deposit
  (the client's `DepositMoney` negates the amount). Returns the packets for the
  requester (their credits).
  """
  @spec money(ctx(), integer(), integer()) :: [struct()]
  def money(ctx, gid, amount) when amount != 0 do
    cid = ctx.character_id

    # The player's queued write-behind writes (loot, credits) land first, before the transaction.
    BezgelorDb.WriteBehind.flush(cid)

    result =
      Guilds.transaction(fn ->
        access = lock(gid, cid)
        if access.type == @warparty, do: rollback(:no_bank)
        now = DateTime.utc_now()
        withdraw = withdrawals_today(access.member, now)

        if amount < 0 do
          n = -amount

          balance =
            case BezgelorDb.Mail.adjust_credits(cid, -n) do
              {:ok, balance} -> balance
              {:error, :insufficient_funds} -> rollback(:insufficient_money_on_character)
            end

          {:ok, total} = Guilds.adjust_money(gid, n)
          log!(gid, 1000, cid, 0, n, now)
          {balance, total, withdraw, :deposit, n}
        else
          limit = access.rank.money_withdrawal_limit

          cond do
            limit == 0 -> rollback(:exceeded_money_withdraw_limit_today)
            limit > 0 and withdraw.money + amount > limit -> rollback(:exceeded_money_withdraw_limit_today)
            true -> :ok
          end

          total =
            case Guilds.adjust_money(gid, -amount) do
              {:ok, total} -> total
              {:error, :insufficient} -> rollback(:insufficient_money_in_guild)
            end

          {:ok, balance} = BezgelorDb.Mail.adjust_credits(cid, amount)
          withdraw = %{withdraw | money: withdraw.money + amount}
          save_withdrawals!(gid, cid, withdraw, now)
          log!(gid, 1001, cid, 0, amount, now)
          {balance, total, withdraw, :withdraw, amount}
        end
      end)

    case result do
      {:ok, {balance, total, withdraw, kind, n}} ->
        Logger.info("[Guild] #{ctx.character_name} #{kind} #{n} copper in guild #{gid} (bank now #{total})")
        telemetry(:money, %{amount: n}, %{guild: gid, kind: kind})
        Manager.bank_changed(gid, %{money: total, member: {cid, withdraw}})
        [ServerCombatReward.currency(@credits, balance)]

      {:error, reason} ->
        refuse(ctx, gid, :money, reason)
    end
  end

  def money(_ctx, _gid, 0), do: []

  @doc """
  Would a repair costing `price` be paid from the guild's credits? The same
  checks as `pay_repair/3` without changing anything, so the player can be told
  why before the repair runs. `:ok` or `{:error, result_atom}`.
  """
  @spec check_repair(ctx(), integer(), non_neg_integer()) :: :ok | {:error, atom()}
  def check_repair(ctx, gid, price) do
    with {:ok, access} <- access(gid, ctx.character_id),
         data when not is_nil(data) <- Guilds.get(gid) && Guilds.get(gid).data do
      used = withdrawals_today(access.member, DateTime.utc_now())
      limit = access.rank.repair_limit

      cond do
        limit == 0 -> {:error, :exceeded_money_withdraw_limit_today}
        limit > 0 and used.repair + price > limit -> {:error, :exceeded_money_withdraw_limit_today}
        data.money < price -> {:error, :insufficient_money_in_guild}
        true -> :ok
      end
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :not_a_guild}
    end
  end

  @doc """
  Pay a repair from the guild's credits (`ClientRepairItems` with a guild id):
  the rank's repair limit for the day (copper; -1 unlimited) and the bank's
  credits decide. Returns `:ok` or `{:error, result_atom}`; the caller repairs
  the items and charges the player nothing.
  """
  @spec pay_repair(ctx(), integer(), non_neg_integer()) :: :ok | {:error, atom()}
  def pay_repair(ctx, gid, price) do
    cid = ctx.character_id

    result =
      Guilds.transaction(fn ->
        access = lock(gid, cid)
        now = DateTime.utc_now()
        used = withdrawals_today(access.member, now)
        limit = access.rank.repair_limit

        cond do
          limit == 0 -> rollback(:exceeded_money_withdraw_limit_today)
          limit > 0 and used.repair + price > limit -> rollback(:exceeded_money_withdraw_limit_today)
          true -> :ok
        end

        total =
          case Guilds.adjust_money(gid, -price) do
            {:ok, total} -> total
            {:error, :insufficient} -> rollback(:insufficient_money_in_guild)
          end

        used = %{used | repair: used.repair + price}
        save_withdrawals!(gid, cid, used, now)
        log!(gid, 2000, cid, 0, price, now)
        {total, used}
      end)

    case result do
      {:ok, {total, used}} ->
        Logger.info("[Guild] #{ctx.character_name} repaired for #{price} copper from guild #{gid}")
        telemetry(:repair, %{amount: price}, %{guild: gid})
        Manager.bank_changed(gid, %{money: total, member: {cid, used}})
        :ok

      {:error, reason} ->
        Logger.warning("[Guild] repair from guild #{gid} refused for #{ctx.character_name}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  ## A warparty's bank, without a member's bags

  @doc """
  Put `count` of an item in tab 0, inside the caller's transaction, as bought by member `cid`: the tab packets for
  `Guild.Manager.bank_changed/2` once it is committed. Rolls back with `:cannot_deposit_bank_item` when the tab is full.
  """
  @spec put!(integer(), pos_integer(), pos_integer(), integer()) :: [tuple()]
  def put!(gid, item_id, count, cid) do
    info = Inventory.item_info(item_id)

    changed_tab(gid, fn ->
      give!(gid, 0, item_id, count, if(info.stackable?, do: info.max_stack, else: 1), nil)
      log!(gid, 100_000, cid, item_id, count, DateTime.utc_now())
    end)
  end

  @doc """
  Take `count` of an item out of tab 0, inside the caller's transaction, as used by member `cid`: the tab packets, as
  `put!/4`. Rolls back with `:cannot_afford` when the bank has fewer.
  """
  @spec take!(integer(), pos_integer(), pos_integer(), integer()) :: [tuple()]
  def take!(gid, item_id, count, cid) do
    Guilds.lock_data(gid) || rollback(:not_a_guild)

    changed_tab(gid, fn ->
      left =
        for %{item_id: ^item_id} = row <- Guilds.bank_items(gid, 0), reduce: count do
          0 ->
            0

          left when row.quantity <= left ->
            Guilds.delete_bank_item(row)
            left - row.quantity

          left ->
            {:ok, _} = Guilds.update_bank_item(row, %{quantity: row.quantity - left})
            0
        end

      if left > 0, do: rollback(:cannot_afford)
      log!(gid, 100_001, cid, item_id, count, DateTime.utc_now())
    end)
  end

  defp changed_tab(gid, change) do
    before = Guilds.bank_items(gid, 0)
    change.()
    diff_rows(gid, before, Guilds.bank_items(gid, 0))
  end

  ## Game master

  @doc """
  Change the bank as a game master: `{:money, delta}`, `{:give, tab, item_id, count}`
  or `{:take, bank_item_id}`. Returns `:ok` or `{:error, reason}`.
  """
  @spec admin(integer(), tuple(), String.t()) :: :ok | {:error, atom()}
  def admin(gid, action, by) do
    now = DateTime.utc_now()

    result =
      Guilds.transaction(fn ->
        data = Guilds.lock_data(gid) || rollback(:not_found)
        tabs = tab_count(gid, Guilds.get(gid).type)

        case action do
          {:money, delta} ->
            case Guilds.adjust_money(gid, delta) do
              {:ok, total} -> %{money: total}
              {:error, _} -> rollback(:insufficient_money_in_guild)
            end

          {:give, tab, item_id, count} ->
            if tab not in 0..(tabs - 1)//1, do: rollback(:not_a_bank_tab)
            if Store.get(:items, item_id) == :error, do: rollback(:unknown_item)
            info = Inventory.item_info(item_id)
            max = if info.stackable?, do: info.max_stack, else: 1
            before = Guilds.bank_items(gid, tab)

            give!(gid, tab, item_id, count, max, data)
            after_rows = Guilds.bank_items(gid, tab)
            log!(gid, 100_000 + 1000 * tab, 0, item_id, count, now)
            %{tab_packets: diff_rows(gid, before, after_rows)}

          {:take, id} ->
            row = Guilds.lock_bank_item(gid, id) || rollback(:not_found)
            before = [row]
            Guilds.delete_bank_item(row)
            log!(gid, 100_000 + 1000 * row.tab + 1, 0, row.item_id, row.quantity, now)
            %{tab_packets: diff_rows(gid, before, [])}
        end
      end)

    case result do
      {:ok, change} ->
        Logger.info("[Guild] #{by} changed the bank of guild #{gid}: #{inspect(action)}")
        Manager.bank_changed(gid, change)
        :ok

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp give!(gid, tab, item_id, count, max, _data) do
    # Top up existing stacks, then fill the first free slots.
    rows = Guilds.bank_items(gid, tab)

    remaining =
      Enum.reduce(rows, count, fn row, left ->
        if left > 0 and row.item_id == item_id and row.quantity < row.max_stack do
          n = min(left, row.max_stack - row.quantity)
          {:ok, _} = Guilds.update_bank_item(row, %{quantity: row.quantity + n})
          left - n
        else
          left
        end
      end)

    fill!(gid, tab, item_id, remaining, max)
  end

  defp fill!(_gid, _tab, _item_id, 0, _max), do: :ok

  defp fill!(gid, tab, item_id, left, max) do
    slot = Guilds.first_free_slot(gid, tab, @slots) || rollback(:cannot_deposit_bank_item)
    n = min(left, max)

    {:ok, _} =
      Guilds.insert_bank_item(%{
        guild_id: gid,
        tab: tab,
        slot: slot,
        item_id: item_id,
        quantity: n,
        max_stack: max
      })

    fill!(gid, tab, item_id, left - n, max)
  end

  ## Transaction helpers

  # Lock the guild and the member; load their rank and the guild's tab count. A day's count is read and written with a
  # time taken after this: whoever waited for the lock over midnight counts for the new day.
  defp lock(gid, cid) do
    data = Guilds.lock_data(gid) || rollback(:not_a_guild)
    member = Guilds.lock_member(gid, cid) || rollback(:not_in_that_guild)
    guild = Guilds.get(gid)
    if guild.type not in @banks, do: rollback(:no_bank)
    rank = Guilds.get_rank(gid, member.rank) || rollback(:not_in_that_guild)
    %{data: data, member: member, rank: rank, type: guild.type, tabs: tab_count(gid, guild.type)}
  end

  # A warparty has the one tab its bank window opens, without a perk.
  defp tab_count(_gid, @warparty), do: 1

  defp tab_count(gid, _type) do
    ids = MapSet.new(Guilds.perk_ids(gid))
    Rules.bank_tab_count(Map.new(ids, &{&1, true}))
  end

  defp tab_exists(%{tabs: tabs}, tab) when tab >= 0 and tab < tabs, do: :ok
  defp tab_exists(_, _), do: {:error, :not_a_bank_tab}

  defp visible(%{rank: rank}, tab) do
    if Permissions.tab(rank.bank_permissions, tab).visible, do: :ok, else: {:error, :bank_tab_not_visible}
  end

  # The access of a member outside a transaction (opening a tab).
  defp access(gid, cid) do
    with %{type: type} when type in @banks <- Guilds.get(gid),
         %{} = member <- Guilds.get_member(gid, cid),
         %{} = rank <- Guilds.get_rank(gid, member.rank) do
      {:ok, %{member: member, rank: rank, type: type, tabs: tab_count(gid, type)}}
    else
      %{} -> {:error, :no_bank}
      _ -> {:error, :not_in_that_guild}
    end
  end

  defp check!(:ok), do: :ok
  defp check!({:error, reason}), do: rollback(reason)

  defp rollback(reason), do: Guilds.rollback(reason)

  defp pick_count(requested, quantity) when requested in [0, nil], do: quantity
  defp pick_count(requested, quantity), do: min(max(requested, 1), quantity)

  defp pad(list), do: Enum.take(list ++ List.duplicate(0, 10), 10)

  # Today's counters of a member (zero when the day has changed).
  defp withdrawals_today(member, now) do
    today = Rules.bank_day(now)

    if member.withdraw_day == today do
      %{day: today, money: member.money_withdrawn, repair: member.repair_money, tabs: pad(member.tab_withdrawals)}
    else
      %{day: today, money: 0, repair: 0, tabs: pad([])}
    end
  end

  # One more withdrawal from `tab` in the day's counters `used`, or the refusal the rank's limit gives.
  defp count_withdrawal!(access, used, tab) do
    perms = Permissions.tab(access.rank.bank_permissions, tab)
    per_day = Permissions.items_per_day(perms.limit_id)
    taken = Enum.at(used.tabs, tab, 0)

    cond do
      per_day == 0 -> rollback(:bank_tab_cannot_withdraw)
      per_day > 0 and taken >= per_day -> rollback(:bank_tab_withdraws_exceeded)
      true -> %{used | tabs: List.replace_at(pad(used.tabs), tab, taken + 1)}
    end
  end

  defp save_withdrawals!(gid, cid, w, _now) do
    Guilds.save_member(gid, cid, %{
      withdraw_day: w.day,
      money_withdrawn: w.money,
      repair_money: w.repair,
      tab_withdrawals: w.tabs
    })
  end

  defp log!(gid, type, cid, item_id, amount, now) do
    Guilds.insert_event(gid, %{type: type, character_id: cid, item_id: item_id, amount: amount, at: now})
  end

  ## Item rows

  defp snapshot(item, gid, tab, slot, count) do
    stored = item.stored

    %{
      guild_id: gid,
      tab: tab,
      slot: slot,
      item_id: item.item_id,
      quantity: count,
      max_stack: item.info.max_stack,
      durability: Map.get(stored, :durability) || 100,
      max_durability: Map.get(stored, :max_durability) || 100,
      bound: false,
      charges: Map.get(stored, :charges),
      random_seed: Map.get(stored, :random_seed),
      enchant_id: Map.get(stored, :enchant_id),
      gem_ids: Map.get(stored, :gem_ids) || []
    }
  end

  defp clone(row, tab, slot, count) do
    row
    |> Map.from_struct()
    |> Map.drop([:id, :__meta__])
    |> Map.merge(%{tab: tab, slot: slot, quantity: count})
  end

  defp bank_attrs(row) do
    %{
      durability: row.durability,
      max_durability: row.max_durability,
      bound: row.bound,
      charges: row.charges,
      random_seed: row.random_seed,
      enchant_id: row.enchant_id,
      gem_ids: row.gem_ids
    }
  end

  # The rows at a slot (zero or one), for the before/after of a change.
  defp touched(gid, tab, slot) do
    case Guilds.bank_item_at(gid, tab, slot) do
      nil -> []
      row -> [row]
    end
  end

  # What viewers need to hear between two sets of rows: removed, added, counts.
  defp diff(gid, before, after_rows), do: diff_rows(gid, before, after_rows)

  defp diff_rows(gid, before, after_rows) do
    old = Map.new(before, &{&1.id, &1})
    new = Map.new(after_rows, &{&1.id, &1})

    removed =
      for {id, row} <- old, not Map.has_key?(new, id), do: {row.tab, %P.BankInventoryRemove{id: gid, item_guid: GuildBankItem.guid(id)}}

    added =
      for {id, row} <- new, not Map.has_key?(old, id), do: {row.tab, %P.BankInventoryAdd{id: gid, item: wire(row)}}

    changed =
      Enum.flat_map(new, fn {id, row} ->
        case old[id] do
          nil ->
            []

          %{tab: t, slot: s} = o when t != row.tab or s != row.slot ->
            [
              {o.tab, %P.BankInventoryRemove{id: gid, item_guid: GuildBankItem.guid(id)}},
              {row.tab, %P.BankInventoryAdd{id: gid, item: wire(row)}}
            ]

          %{quantity: q} when q != row.quantity ->
            [{row.tab, %P.BankInventoryCount{id: gid, item_guid: GuildBankItem.guid(id), count: row.quantity}}]

          _ ->
            []
        end
      end)

    removed ++ added ++ changed
  end

  @doc "A bank row as the `Item` the packets carry."
  @spec wire(GuildBankItem.t()) :: map()
  def wire(row) do
    %{
      guid: GuildBankItem.guid(row),
      item_id: row.item_id,
      location: @tab_base + row.tab,
      bag_index: row.slot,
      stack_count: row.quantity,
      charges: row.charges || 0,
      durability: row.durability
    }
  end

  ## Refusals

  defp refuse(ctx, gid, op, reason) do
    result = result_atom(reason)

    Logger.warning(
      "[Guild] bank #{op} refused for #{ctx.character_name} (#{ctx.character_id}) in guild #{gid}: #{inspect(reason)}"
    )

    :telemetry.execute([:bezgelor, :guild, :bank_refused], %{count: 1}, %{op: op, reason: result})
    [%P.Result{id: gid, result: Result.code(result)}]
  end

  defp result_atom(reason) when is_atom(reason) do
    if reason in Result.atoms(), do: reason, else: :unable_to_process
  end

  defp result_atom(_), do: :unable_to_process

  defp telemetry(name, measurements, metadata),
    do: :telemetry.execute([:bezgelor, :guild, :bank, name], measurements, metadata)
end
