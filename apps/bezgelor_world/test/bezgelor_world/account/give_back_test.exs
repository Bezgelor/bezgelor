defmodule BezgelorWorld.Account.GiveBackTest do
  @moduledoc """
  The one-time give-back of the Multi-Claim account items an older version deleted when they were taken
  (GitHub #2978, our own repair). What an account must get is worked out here from the client's rows
  (AccountItem flags bit 1, DailyLoginReward, RewardTrackRewards), not by the code under test. An account
  that lost its items is one with records and no rows. Two logins at once and a crash halfway need their own
  database connections: `BezgelorDb.MultiClaimGiveBackConcurrencyTest`.
  """
  use BezgelorDb.DataCase

  @moduletag :capture_log

  import Bitwise
  import ExUnit.CaptureLog

  alias BezgelorData.Store
  alias BezgelorDb.{AccountItems, DailyLogins, MultiClaimGiveBacks, Repo, RewardTracks}
  alias BezgelorDb.Schema.{AccountDailyLogin, AccountItem, MultiClaimGiveBack, StorePurchase}
  alias BezgelorDb.Storefront, as: StoreDb
  alias BezgelorProtocol.Handler.CharacterListHandler
  alias BezgelorWorld.Account.{GiveBack, Items}
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Rewards.{DailyLogin, TrackRules}
  alias BezgelorWorld.Storefront.Commands
  alias BezgelorWorld.Vendor

  @last_day 365

  setup do
    {account, character} = account_with_character()
    {:ok, account: account, ctx: %{account_id: account.id, character_id: character.id, character: character}}
  end

  # -- the client's rows ---------------------------------------------------------------

  defp multi?(id) do
    {:ok, row} = Store.get_account_item(id)
    (row.flags &&& 2) != 0
  end

  # {login day, account item} of the Multi-Claim login rewards
  defp milestones do
    for r <- Store.list(:daily_login_rewards), multi?(r.rewardObjectValue), do: {r.loginDay, r.rewardObjectValue}
  end

  defp up_to(day), do: for({d, id} <- milestones(), d <= day, do: id) |> Enum.sort()
  defp first_milestone, do: Enum.min(milestones())

  # Multi-Claim items no login day gives, and one that isn't Multi-Claim
  defp others(n) do
    days = Enum.map(milestones(), &elem(&1, 1))
    for(r <- Store.list(:account_items), multi?(r.id), r.id not in days, do: r.id) |> Enum.sort() |> Enum.take(n)
  end

  defp ordinary, do: Enum.find(Store.list(:account_items), &(not multi?(&1.id) and &1.item2Id > 0)).id

  # -- helpers -------------------------------------------------------------------------

  defp claimed(account, day), do: DailyLogins.set(account.id, %{total_days: day, claimed_through: day})
  defp items(account), do: account.id |> AccountItems.list() |> Enum.map(& &1.account_item_id) |> Enum.sort()

  defp purchase(account, attrs) do
    Repo.insert!(
      struct(
        %StorePurchase{account_id: account.id, offer_id: 1, offer_name: "Offer", currency_id: 6, price: 1, list_price: 1, mode: "paid"},
        attrs
      )
    )
  end

  # What a take did before Multi-Claim items stayed: the row is gone.
  defp old_take(ctx, row) do
    result = Items.take(ctx, row.id)
    AccountItems.take(ctx.account_id, row.id)
    result
  end

  # -- the daily login -----------------------------------------------------------------

  test "the login days: none before the first milestone, then each one up to the last day claimed" do
    {first, id} = first_milestone()
    assert up_to(first) == [id]
    assert length(up_to(@last_day)) == length(milestones())

    for day <- [0, first - 1, first, @last_day, @last_day + 100] do
      account = create_account()
      claimed(account, day)
      assert GiveBack.once(account.id) == up_to(day), "day #{day}"
      assert items(account) == up_to(day), "day #{day}"
      assert MultiClaimGiveBacks.done?(account.id)
    end
  end

  test "an account with nothing gets nothing and is done", %{account: account} do
    refute MultiClaimGiveBacks.done?(account.id)
    assert GiveBack.once(account.id) == []
    assert items(account) == []
    assert MultiClaimGiveBacks.done?(account.id)
  end

  test "an account that holds everything gets no second row", %{account: account} do
    claimed(account, @last_day)
    for id <- up_to(@last_day), do: {:ok, _} = AccountItems.add(account.id, id)
    before = AccountItems.list(account.id)

    assert GiveBack.once(account.id) == []
    assert AccountItems.list(account.id) == before
  end

  test "only what is missing: a row of another character and a pending one are held", %{account: account, ctx: ctx} do
    claimed(account, @last_day)
    [bound, pending | missing] = up_to(@last_day)
    {:ok, _} = AccountItems.add(account.id, bound, character_id: ctx.character_id)
    {:ok, _} = AccountItems.add_pending(account.id, pending)

    assert GiveBack.once(account.id) == missing
    assert items(account) == [bound | missing]
    assert [%{account_item_id: ^pending}] = AccountItems.pending(account.id)
  end

  test "once only: what is gone after it stays gone", %{account: account} do
    claimed(account, @last_day)
    ids = GiveBack.once(account.id)
    assert ids != []
    for row <- AccountItems.list(account.id), do: AccountItems.take(account.id, row.id)

    assert GiveBack.once(account.id) == []
    assert items(account) == []
    assert %{account_item_ids: ^ids} = Repo.get(MultiClaimGiveBack, account.id)
  end

  test "days claimed after it give their items as always, one each", %{account: account, ctx: ctx} do
    {first, id} = first_milestone()
    claimed(account, first)
    assert GiveBack.once(account.id) == [id]

    DailyLogins.set(account.id, %{total_days: @last_day})
    DailyLogin.claim(ctx)
    assert GiveBack.once(account.id) == []
    assert Enum.filter(items(account), &multi?/1) == up_to(@last_day)
  end

  test "login days set by staff count only once they are claimed", %{account: account, ctx: ctx} do
    Commands.run("dailylogin", ["set", "#{@last_day}"], ctx)
    assert GiveBack.once(account.id) == []

    # Claimed and lost, then set again: the days claimed before are forgotten, and so are their items
    other = create_account()
    character = create_character!(other.id)
    ctx = %{account_id: other.id, character_id: character.id, character: character}
    Commands.run("dailylogin", ["set", "#{@last_day}"], ctx)
    Commands.run("dailylogin", ["claim"], ctx)
    for row <- AccountItems.list(other.id), do: AccountItems.take(other.id, row.id)
    Commands.run("dailylogin", ["set", "5"], ctx)
    assert GiveBack.once(other.id) == []
  end

  # -- the store -----------------------------------------------------------------------

  test "purchases: one row an item however many were bought, only Multi-Claim ones", %{account: account} do
    [a, b] = others(2)
    purchase(account, %{quantity: 3, account_item_ids: [a, a, a]})
    purchase(account, %{account_item_ids: [ordinary(), b, a]})

    assert GiveBack.once(account.id) == [a, b]
    assert items(account) == [a, b]
  end

  # The boxes 40691 Omni-Plasmic Threads, 42439 Highwayman's Threads and 75012 Phageform Mount Customization.
  test "the three boxes: one row an account, given back once, and one copy at a time a character", %{
    account: account,
    ctx: ctx
  } do
    boxes = for r <- Store.list(:account_items), r.item2Id in [40_691, 42_439, 75_012], do: {r.id, r.item2Id}
    assert boxes |> Enum.map(&elem(&1, 1)) |> Enum.sort() == [40_691, 42_439, 75_012]
    ids = boxes |> Enum.map(&elem(&1, 0)) |> Enum.sort()

    # Bought twice each, and one of them still held: no second row of any.
    purchase(account, %{account_item_ids: ids ++ ids})
    {:ok, kept} = AccountItems.add(account.id, hd(ids))
    assert GiveBack.once(account.id) == tl(ids)
    assert items(account) == ids
    assert GiveBack.once(account.id) == []

    for %{account_item_id: id} = row <- AccountItems.list(account.id), {^id, item_id} <- boxes do
      for _ <- 1..2, do: Items.take(ctx, row.id)
      model = Inventory.load(ctx.character_id)
      assert [%{quantity: 1, stored: %{bound: true}}] = for(i <- Inventory.items(model), i.item_id == item_id, do: i)
    end

    assert items(account) == ids
    assert kept.id in Enum.map(AccountItems.list(account.id), & &1.id)
  end

  test "a purchase as the store itself records it", %{account: account, ctx: ctx} do
    [a] = others(1)
    unit = %{offer_id: a, offer_name: "Offer", currency_id: 6, price: 0, list_price: 0, mode: :free}
    {:ok, %{items: rows}} = StoreDb.purchase(account.id, Map.merge(unit, %{quantity: 2, account_item_ids: [a]}))
    for row <- rows, do: old_take(ctx, row)
    assert items(account) == []

    assert GiveBack.once(account.id) == [a]
  end

  test "a purchase that isn't completed gives nothing back", %{account: account} do
    [a, b] = others(2)
    purchase(account, %{status: "refunded", account_item_ids: [a]})
    purchase(account, %{status: "pending", account_item_ids: [b]})
    assert GiveBack.once(account.id) == []
  end

  test "a gift is its receiver's, never its buyer's", %{account: buyer} do
    [a, b] = others(2)
    receiver = create_account()
    purchase(buyer, %{account_item_ids: [a], gift_to_account_id: receiver.id, gift_to_character: "Receiver"})
    # its receiver's account was deleted: the database cleared the account and left the name
    purchase(buyer, %{account_item_ids: [b], gift_to_character: "Gone"})

    assert GiveBack.once(buyer.id) == []
    assert GiveBack.once(receiver.id) == [a]
  end

  test "a gift still waiting to be claimed is held", %{account: buyer} do
    [a] = others(1)
    receiver = create_account()

    gift = %{
      offer_id: a,
      offer_name: "Offer",
      currency_id: 6,
      price: 0,
      list_price: 0,
      mode: :free,
      quantity: 1,
      account_item_ids: [a],
      gift_to_account_id: receiver.id,
      gift_to_character: "Receiver"
    }

    {:ok, %{pending: [pending]}} = StoreDb.purchase(buyer.id, gift)
    assert GiveBack.once(receiver.id) == []
    Items.claim(%{account_id: receiver.id}, pending.transaction_id)
    assert items(receiver) == [a]
  end

  # The store sold them until v1.1.3; `Account.Items.claimable_again?/2`, third reason
  test "an old store item given back can't be sold by its account any more, and still by others",
       %{account: account} do
    handed_out = Items.handed_out()

    kept =
      for r <- Store.list(:account_items),
          multi?(r.id),
          r.item2Id > 0,
          r.id not in handed_out,
          match?({:ok, _}, Store.get(:items, r.item2Id)),
          Vendor.sell_price(r.item2Id) != [],
          not Items.claimable_again?(r.item2Id),
          do: r

    assert kept != []
    purchase(account, %{account_item_ids: Enum.map(kept, & &1.id)})
    for r <- kept, do: refute(Items.claimable_again?(r.item2Id, account.id))
    GiveBack.once(account.id)

    for r <- kept do
      assert Items.claimable_again?(r.item2Id, account.id)
      refute Items.claimable_again?(r.item2Id, create_account_id())
    end
  end

  defp create_account_id do
    Process.get(:stranger) || tap(create_account().id, &Process.put(:stranger, &1))
  end

  # -- the reward tracks -----------------------------------------------------------------

  # {track, cost index, choices} of the Cosmic Rewards (RewardTrack type 2, the account's own)
  defp cosmic_points do
    account_wide = for t <- Store.list(:reward_tracks), t.rewardTrackTypeEnum == 2, into: MapSet.new(), do: t.id

    for r <- Store.list(:reward_track_rewards), r.rewardTrackId in account_wide do
      choices =
        for i <- 0..2, id = Map.get(r, :"rewardChoiceId0#{i}"), id > 0, do: {Map.get(r, :"rewardTrackRewardTypeEnum0#{i}"), id}

      {r.rewardTrackId, Enum.find(0..31, &(r.rewardPointFlags == 1 <<< &1)), choices}
    end
  end

  test "Cosmic Rewards: every claimed point's Multi-Claim item, no other", %{account: account, ctx: ctx} do
    points = cosmic_points()
    # A claimed point says what was given only while it has one row with one choice. It does, for all of them
    # and for every Multi-Claim item of any track.
    assert points == Enum.uniq_by(points, fn {track, index, _} -> {track, index} end)
    given = for {_, _, choices} <- points, {1, id} <- choices, multi?(id), do: id
    assert given != []
    for {_, _, choices} <- points, Enum.any?(choices, &(elem(&1, 0) == 1)), do: assert([_only] = choices)

    all_tracks =
      for r <- Store.list(:reward_track_rewards),
          i <- 0..2,
          id = Map.get(r, :"rewardChoiceId0#{i}"),
          id > 0 and Map.get(r, :"rewardTrackRewardTypeEnum0#{i}") == 1 and multi?(id),
          do: id

    assert Enum.sort(all_tracks) == Enum.sort(given)

    # Every second point claimed
    {claimed, unclaimed} = points |> Enum.with_index() |> Enum.split_with(fn {_, n} -> rem(n, 2) == 0 end)
    for {{track, index, _}, _} <- claimed, do: {:ok, _} = RewardTracks.claim(account.id, nil, track, index)
    expected = for {{_, _, [{1, id}]}, _} <- claimed, multi?(id), do: id
    assert expected != []
    # They are the account's: a character's own row of the same track says nothing
    {{track, index, _}, _} = Enum.find(unclaimed, fn {{_, _, choices}, _} -> match?([{1, _}], choices) end)
    {:ok, _} = RewardTracks.claim(account.id, ctx.character_id, track, index)

    assert GiveBack.once(account.id) == Enum.sort(expected)
  end

  # The tables have none among the account's own tracks (above), so this one is made up
  test "a claimed point that leaves a choice open is skipped", %{account: account} do
    [a, b, c, d] = others(4)
    row = fn ids -> %{choices: Enum.map(ids, &%{type: 1, id: &1, count: 1})} end
    key = {TrackRules, :tracks}
    tracks = TrackRules.tracks()
    on_exit(fn -> :persistent_term.put(key, tracks) end)
    :persistent_term.put(key, %{9 => %{rows: %{0 => [row.([a])], 1 => [row.([b, c])], 2 => [row.([c]), row.([d])]}}})
    for index <- 0..2, do: {:ok, _} = RewardTracks.claim(account.id, nil, 9, index)
    # and a track the tables don't have any more
    {:ok, _} = RewardTracks.claim(account.id, nil, 1, 0)

    assert GiveBack.once(account.id) == [a]
  end

  # -- when it runs --------------------------------------------------------------------

  test "the character list runs it, and sends what it always sent", %{account: account} do
    claimed(account, @last_day)
    state = %{session_data: %{account_id: account.id}}
    assert {:reply_multi_world_encrypted, packets, ^state} = CharacterListHandler.handle(<<>>, state)
    assert items(account) == up_to(@last_day)
    assert {:reply_multi_world_encrypted, again, ^state} = CharacterListHandler.handle(<<>>, state)
    assert Enum.map(again, &elem(&1, 0)) == Enum.map(packets, &elem(&1, 0))
    assert items(account) == up_to(@last_day)
  end

  test "without the game's tables nothing is saved, the character list still comes, the next login does it",
       %{account: account} do
    claimed(account, @last_day)
    key = {DailyLogin, :rewards}
    rewards = DailyLogin.rewards()
    :persistent_term.put(key, %{})
    on_exit(fn -> :persistent_term.put(key, rewards) end)
    state = %{session_data: %{account_id: account.id}}

    log =
      capture_log(fn ->
        assert {:reply_multi_world_encrypted, packets, _} = CharacterListHandler.handle(<<>>, state)
        assert List.keymember?(packets, :server_character_list, 0)
      end)

    assert log =~ "the next login tries again"
    refute MultiClaimGiveBacks.done?(account.id)
    assert items(account) == []

    :persistent_term.put(key, rewards)
    assert GiveBack.once(account.id) == up_to(@last_day)
  end

  test "once done, a login costs one query", %{account: account} do
    GiveBack.once(account.id)
    test = self()
    handler = "give-back-#{account.id}"
    :telemetry.attach(handler, [:bezgelor_db, :repo, :query], fn _, _, _, _ -> send(test, :query) end, nil)
    on_exit(fn -> :telemetry.detach(handler) end)

    GiveBack.once(account.id)
    assert_received :query
    refute_received :query
  end

  @tag timeout: 120_000
  test "5,000 accounts, each its own days, no row too many" do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    n = 5_000

    accounts =
      for i <- 1..n,
          do: %{email: "giveback#{i}@test.com", salt: "s", verifier: "v", inserted_at: now, updated_at: now}

    ids =
      accounts
      |> Enum.chunk_every(1_000)
      |> Enum.flat_map(&(Repo.insert_all("accounts", &1, returning: [:id]) |> elem(1)))
      |> Enum.map(& &1.id)

    rows = for {id, i} <- Enum.with_index(ids), do: %{account_id: id, total_days: @last_day, claimed_through: rem(i, @last_day + 1), inserted_at: now, updated_at: now}
    for chunk <- Enum.chunk_every(rows, 1_000), do: Repo.insert_all(AccountDailyLogin, chunk)

    for _twice <- 1..2, id <- ids, do: GiveBack.once(id)

    counts = Repo.query!("SELECT account_id, count(*), count(DISTINCT account_item_id) FROM account_items GROUP BY 1").rows
    counts = Map.new(counts, fn [id, all, distinct] -> {id, {all, distinct}} end)

    for %{account_id: id, claimed_through: day} <- rows do
      expected = length(up_to_count(day))
      assert Map.get(counts, id, {0, 0}) == {expected, expected}
    end

    assert Repo.aggregate(MultiClaimGiveBack, :count) == n
    assert Repo.aggregate(AccountItem, :count) > 0
  end

  # up_to/1, worked out once a day
  defp up_to_count(day) do
    Process.get({:up_to, day}) || tap(up_to(day), &Process.put({:up_to, day}, &1))
  end
end
