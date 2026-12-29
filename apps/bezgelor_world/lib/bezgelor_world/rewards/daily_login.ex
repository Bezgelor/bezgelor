defmodule BezgelorWorld.Rewards.DailyLogin do
  @moduledoc """
  The daily login reward (the client's Welcome Window "Daily Rewards" tab,
  `AccountItemLib.GetLoginDays` / `RequestDailyLoginRewards`).

  ## Reference (the client tables and Lua)

  `DailyLoginReward.tbl` has 365 rows: login day 1 to 365, each an AccountItem
  (`rewardObjectValue`; the only reward type is AccountItem) and a tier, Normal (330 days)
  or Milestone (35 days). The Lua window lists them, marks the days up to `nLoginDaysTotal`
  as taken, offers a Claim button when `nRewardsAvailable > 0`, and sends
  `ClientDailyLoginRewardsRequest`; the server answers with `ServerDailyLoginUpdate` (and
  the new items in the account inventory). It shows one reward per day. The client counts
  `nRewardsAvailable` itself, from the days logged in and the days already claimed that the
  update carries (`BezgelorProtocol.Packets.World.ServerDailyLoginUpdate`).

  ## Rules (designed, no retail record of them)

    * a **login day** is a calendar day in UTC on which any character of the account entered
      the world; each counts once. The first world entry of a new day adds one to the
      account's total days and sends the update;
    * the total is not reset by missing a day (the table is a path of 365 rewards, not a
      streak); the **streak** (consecutive days) is kept and shown but earns nothing;
    * rewards are **claimed**, not given: a claim hands over every unclaimed day up to the
      total (so a player who ignores the window for a week gets seven rewards) in one step;
      there is nothing after day 365;
    * a day's reward goes into the **bags of the character that clicked Claim** when it is one
      plain item (the 330 normal days). It goes to the **account inventory** instead, for any
      character of the account to take, when it is multi-redeem (AccountItem flags bit 1: the
      35 milestones), grants anything besides the item or has a prerequisite, or when the item
      does not fit the bags (nothing is lost). From the client: after a claim the Daily
      Rewards box's button (`LoginIncentives_ViewRewardsInInventory`, `OnInventoryOpen` in
      `DailyRewards.lua`) fires `ShowInventory`, which opens the character's bags
      (`InventoryBag.lua`), not the account inventory (`GenericEvent_ToggleAccountInventory`);
      and the client's store-change notice (localized text 757539) says purchases go straight
      to the character's inventory while multi-claim items stay in the account inventory.
      Until 1.1.4 every reward went to the account inventory;
    * the next day becomes claimable at 00:00 UTC (`ms_until_reset/0`);
    * the premium lockbox key slot of the update is reported as Disabled: lockboxes
      are not built.
  """

  alias BezgelorData.Store
  alias BezgelorDb.DailyLogins
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Account.Items
  alias BezgelorWorld.Inventory

  import Bitwise

  require Logger

  @max_day 365
  # AccountItem flags bit 1: multi-redeem (every character of the account may take it; 202 of
  # the 219 account items in store offers described as multi-redeem carry it). The 35 milestone
  # days have it, the 330 other days do not (their flags are 1).
  @multi_redeem 0x2
  # A reward that goes to the bags grants its item and nothing else, with no prerequisite.
  @item_only_fields [:entitlementId, :accountCurrencyEnum, :genericUnlockSetId, :prerequisiteId]
  # PremiumLockboxKeyStatus.Disabled
  @key_disabled 5
  # AccountOperation.RequestDailyLoginRewards, AccountOperationResult.Ok / GenericFail
  @op_daily 16
  @ok 0
  @generic_fail 1

  @doc "The number of reward days (365)."
  def max_day, do: @max_day

  @doc "The reward of a login day: `%{account_item_id, tier}` (tier 0 normal, 1 milestone), or nil."
  @spec reward(pos_integer()) :: %{account_item_id: pos_integer(), tier: 0 | 1} | nil
  def reward(day), do: Map.get(rewards(), day)

  @doc "All rewards by login day."
  @spec rewards() :: %{pos_integer() => map()}
  def rewards do
    case :persistent_term.get({__MODULE__, :rewards}, nil) do
      nil ->
        map =
          for r <- Store.list(:daily_login_rewards), into: %{} do
            {r.loginDay, %{account_item_id: r.rewardObjectValue, tier: r.dailyLoginRewardTierEnum}}
          end

        :persistent_term.put({__MODULE__, :rewards}, map)
        map

      map ->
        map
    end
  end

  @doc "Milliseconds until the next login day starts (00:00 UTC)."
  @spec ms_until_reset(DateTime.t()) :: non_neg_integer()
  def ms_until_reset(now \\ DateTime.utc_now()) do
    tomorrow = now |> DateTime.to_date() |> Date.add(1) |> DateTime.new!(~T[00:00:00], "Etc/UTC")
    max(DateTime.diff(tomorrow, now, :millisecond), 0)
  end

  @doc """
  Count today for the account (once per UTC day) and return the update for the client.
  Emits `reward.daily_login` when a new day was counted.
  """
  @spec world_entry(integer(), integer() | nil, Date.t()) :: struct()
  def world_entry(account_id, character_id \\ nil, today \\ Date.utc_today()),
    do: account_id |> count(character_id, today) |> elem(1)

  @doc "`world_entry/3`, with `:new_day` when it counted one (else `:same_day`)."
  @spec count(integer(), integer() | nil, Date.t()) :: {:new_day | :same_day, struct()}
  def count(account_id, character_id \\ nil, today \\ Date.utc_today()) do
    {kind, row} = DailyLogins.record(account_id, today)

    if kind == :new_day do
      Logger.info("[DailyLogin] login day #{row.total_days} (streak #{row.streak_days})",
        account_id: account_id,
        character_id: character_id
      )

      :telemetry.execute([:bezgelor, :reward, :daily_login], %{total_days: row.total_days}, %{streak: row.streak_days})

      Bezgelor.Events.emit(:reward_daily_login, %{
        account_id: account_id,
        character_id: character_id,
        total_days: row.total_days,
        streak_days: row.streak_days
      })
    end

    {kind, update(row)}
  end

  @doc "The current ServerDailyLoginUpdate for an account."
  @spec packet(integer()) :: struct()
  def packet(account_id), do: update(DailyLogins.get(account_id))

  defp update(nil), do: %World.ServerDailyLoginUpdate{next_notify_ms: ms_until_reset(), key_status: @key_disabled}

  # The client works out what is waiting itself: the reward days after `claimed_days` up to
  # `login_days_total` (see ServerDailyLoginUpdate). Its Claim button sends nothing when that
  # range is empty, so the claimed count goes here, never the waiting count.
  defp update(row) do
    %World.ServerDailyLoginUpdate{
      login_days_total: row.total_days,
      streak_days: row.streak_days,
      claimed_days: min(row.claimed_through, @max_day),
      next_notify_ms: ms_until_reset(),
      key_status: @key_disabled
    }
  end

  @doc "How many days of rewards are waiting."
  @spec available(map() | nil) :: non_neg_integer()
  def available(nil), do: 0
  def available(row), do: max(min(row.total_days, @max_day) - row.claimed_through, 0)

  @doc """
  Claim every waiting day (`ClientDailyLoginRewardsRequest`). Returns `{packets, effects}`.

  Where each day's reward goes is in the module doc (Rules).
  """
  @spec claim(map()) :: {[struct()], [atom()]}
  def claim(ctx) do
    case DailyLogins.claim(ctx.account_id, @max_day) do
      {:ok, from, to} ->
        grants = for day <- from..to, reward = reward(day), do: {day, reward}

        {bag_packets, effects, to_account} = deliver(ctx, grants)

        {account_packets, failed} =
          Enum.reduce(to_account, {[], []}, fn {day, reward}, {packets, failed} ->
            case Items.grant(ctx.account_id, reward.account_item_id) do
              {:ok, p} -> {packets ++ p, failed}
              {:error, reason} -> {packets, [{day, reason} | failed]}
            end
          end)

        packets = bag_packets ++ account_packets

        if failed != [],
          do: Logger.error("[DailyLogin] days #{inspect(failed)} could not be granted", account_id: ctx.account_id)

        Logger.info("[DailyLogin] claimed days #{from}..#{to}",
          account_id: ctx.account_id,
          character_id: ctx[:character_id]
        )

        :telemetry.execute([:bezgelor, :reward, :daily_claimed], %{days: to - from + 1}, %{})

        Bezgelor.Events.emit(:reward_daily_claimed, %{
          account_id: ctx.account_id,
          character_id: ctx[:character_id],
          from_day: from,
          to_day: to,
          account_item_ids: Enum.map(grants, fn {_day, r} -> r.account_item_id end),
          source: :reward
        })

        {packets ++ [packet(ctx.account_id), %World.ServerAccountOperationResult{operation: @op_daily, result: @ok}],
         effects}

      {:error, :nothing_to_claim} ->
        Logger.warning("[DailyLogin] claim with nothing waiting", account_id: ctx.account_id)
        {[packet(ctx.account_id), %World.ServerAccountOperationResult{operation: @op_daily, result: @generic_fail}], []}
    end
  end

  # Put the plain item rewards in the claiming character's bags, all in one save. Returns
  # `{packets, effects, grants left for the account inventory}`, those in day order.
  defp deliver(%{character_id: character_id}, grants) when is_integer(character_id) do
    {model, to_bags, to_account} =
      Enum.reduce(grants, {Inventory.load(character_id), [], []}, fn grant, {model, bags, account} ->
        with {:ok, item_id} <- bag_item(elem(grant, 1)),
             {:ok, model} <- Inventory.create(model, item_id, 1, :account_item) do
          {model, [grant | bags], account}
        else
          _ -> {model, bags, [grant | account]}
        end
      end)

    to_account = Enum.reverse(to_account)

    if to_bags == [] do
      {[], [], to_account}
    else
      case Inventory.commit(model) do
        {:ok, packets} ->
          Logger.info("[DailyLogin] days #{inspect(to_bags |> Enum.map(&elem(&1, 0)) |> Enum.reverse())} into the bags",
            character_id: character_id
          )

          {packets, [:items_changed], to_account}

        {:error, reason} ->
          Logger.error("[DailyLogin] could not save the rewards in the bags (#{inspect(reason)}); account inventory instead",
            character_id: character_id
          )

          {[], [], grants}
      end
    end
  end

  defp deliver(_ctx, grants), do: {[], [], grants}

  # The item a reward puts in the bags, or :account_inventory when it stays there: a
  # multi-redeem reward, one that grants anything besides one item, or one with a prerequisite
  # (checked when a character takes it, `BezgelorWorld.Account.Items.take/2`).
  defp bag_item(%{account_item_id: id}) do
    with {:ok, %{item2Id: item_id} = entry} when is_integer(item_id) and item_id > 0 <- Store.get_account_item(id),
         0 <- Map.get(entry, :flags, 0) &&& @multi_redeem,
         true <- Enum.all?(@item_only_fields, &(Map.get(entry, &1, 0) in [0, nil])) do
      {:ok, item_id}
    else
      _ -> :account_inventory
    end
  end
end
