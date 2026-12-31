defmodule BezgelorWorld.Account.MultiClaimTest do
  @moduledoc """
  Multi-Claim account items (GitHub #2978): "unlimited number of uses for your account ... bind a
  Multi-Claim item to all of your characters" (client text 615280). The items under test and what
  must stop a second one are read here from the client's own rows (AccountItem flags, Prerequisite
  conditions, DailyLoginReward tiers), not from the code under test.
  """
  use BezgelorDb.DataCase

  @moduletag :capture_log

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorDb.{AccountCurrencies, AccountItems}
  alias BezgelorWorld.Account.{Items, Unlocks}
  alias BezgelorWorld.Handler.AccountHandler
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Rewards.Tracks
  alias BezgelorWorld.Trade.Rules

  alias BezgelorProtocol.PacketWriter

  alias BezgelorProtocol.Packets.World.{
    ServerAccountItemRemove,
    ServerAccountOperationResult,
    ServerGenericError
  }

  # AccountOperation TakeItem; AccountOperationResult Ok, AlreadyClaimed, MaxEntitlementCount, Prereq
  @take 3
  @ok 0
  @already_claimed 13
  @max_entitlement 14
  @prereq 20

  # PrerequisiteType: other prerequisite, pet flair, Spell4Base known, dye known, item held, costume unlocked
  @nested 11
  @dye_known 245
  @held 246
  @not_yet_types [190, 214, @dye_known, @held, 275]
  @equal 1
  @not_equal 2

  setup do
    {account, character} = account_with_character()
    {:ok, account: account, ctx: ctx(account, character)}
  end

  defp ctx(account, character),
    do: %{account_id: account.id, character_id: character.id, character: character}

  # -- the client's rows ---------------------------------------------------------------

  defp account_items, do: Store.list(:account_items)
  defp multi?(row), do: (row.flags &&& 2) != 0

  defp plain_item?(row),
    do: row.item2Id > 0 and row.entitlementId == 0 and row.accountCurrencyEnum == 0

  # The conditions of a prerequisite and of those it nests, `{type, comparison, object, value}`;
  # :other when one is an OR or a negated nesting, which a list of conditions does not describe.
  defp conditions(0), do: []

  defp conditions(id) do
    {:ok, row} = Store.get_prerequisite(id)

    all =
      for i <- 0..2, type = Map.get(row, :"prerequisiteTypeId#{i}"), type != 0 do
        comparison = Map.get(row, :"prerequisiteComparisonId#{i}")
        object = Map.get(row, :"objectId#{i}")

        cond do
          type == @nested and comparison == @equal -> conditions(object)
          type == @nested -> :other
          true -> [{type, comparison, object, Map.get(row, :"value#{i}")}]
        end
      end

    if (row.flags &&& 1) != 0 or :other in all, do: :other, else: Enum.concat(all)
  end

  defp not_held?(row) do
    list = conditions(row.prerequisiteId)

    is_list(list) and
      Enum.any?(list, &match?({@held, @not_equal, _, item} when item == row.item2Id, &1))
  end

  # Every condition says "does not have it yet", so a new character may take the item.
  defp only_not_yet?(row) do
    list = conditions(row.prerequisiteId)

    is_list(list) and
      Enum.all?(list, fn {type, comparison, _, _} ->
        type in @not_yet_types and comparison == @not_equal
      end)
  end

  defp find!(what, fun),
    do: Enum.find(account_items(), fun) || flunk("no #{what} in this AccountItem table")

  defp milestones do
    for r <- Store.list(:daily_login_rewards), r.dailyLoginRewardTierEnum == 1 do
      {:ok, row} = Store.get_account_item(r.rewardObjectValue)
      row
    end
  end

  # -- helpers -------------------------------------------------------------------------

  defp held(ctx, row), do: Inventory.item_count(Inventory.load(ctx.character_id), row.item2Id)
  defp ids(account), do: Enum.map(AccountItems.list(account.id), & &1.id)
  defp answer(code), do: %ServerAccountOperationResult{operation: @take, result: code}

  # Empty the bags of an item, as using or destroying it does.
  defp lose(ctx, row) do
    model = Inventory.load(ctx.character_id)

    {:ok, model} =
      model
      |> Inventory.items()
      |> Enum.filter(&(&1.item_id == row.item2Id))
      |> Enum.reduce({:ok, model}, fn item, {:ok, m} ->
        Inventory.delete(m, {item.location, item.index}, :vendor)
      end)

    {:ok, _} = Inventory.commit(model)
  end

  # The client's own message through the connection's handler, which keeps the state between two clicks.
  defp state(ctx), do: %{session_data: Map.put(ctx, :in_world, true)}

  defp click(state, id) do
    payload = PacketWriter.new() |> PacketWriter.write_bits(id, 64) |> PacketWriter.to_binary()
    result = AccountHandler.Take.handle(payload, state)
    elem(result, tuple_size(result) - 1)
  end

  # -- tests ---------------------------------------------------------------------------

  test "every login milestone can be taken by every character of the account, and stays", %{
    account: account,
    ctx: first
  } do
    second = ctx(account, create_character!(account.id))
    rows = milestones()
    assert rows != []

    for row <- rows do
      assert multi?(row)
      {:ok, stored} = AccountItems.add(account.id, row.id)

      for ctx <- [first, second] do
        {packets, effects} = Items.take(ctx, stored.id)
        assert hd(packets) == answer(@ok), "account item #{row.id} refused"
        refute Enum.any?(packets, &is_struct(&1, ServerAccountItemRemove))
        assert {:redeemed, row.item2Id} in effects
        assert held(ctx, row) == 1
        assert ids(account) == [stored.id]
        lose(ctx, row)
      end

      AccountItems.take(account.id, stored.id)
    end
  end

  test "a double click on a milestone gives one item", %{account: account, ctx: ctx} do
    for row <- milestones() do
      {:ok, stored} = AccountItems.add(account.id, row.id)
      ctx |> state() |> click(stored.id) |> click(stored.id)
      assert held(ctx, row) == 1
      assert ids(account) == [stored.id]
      lose(ctx, row)
      AccountItems.take(account.id, stored.id)
    end
  end

  test "a character that holds the item is refused by the item's own prerequisite, and may take it again without it",
       %{
         account: account,
         ctx: ctx
       } do
    row =
      find!(
        "Multi-Claim item with a not-held condition",
        &(multi?(&1) and plain_item?(&1) and not_held?(&1) and only_not_yet?(&1))
      )

    {:ok, stored} = AccountItems.add(account.id, row.id)

    Items.take(ctx, stored.id)
    assert {[answer], []} = Items.take(ctx, stored.id)
    assert answer == answer(@prereq)
    assert held(ctx, row) == 1

    lose(ctx, row)
    {packets, _} = Items.take(ctx, stored.id)
    assert hd(packets) == answer(@ok)
    assert held(ctx, row) == 1
  end

  test "a dye the account knows already is refused", %{account: account, ctx: ctx} do
    ramp = fn row ->
      list = conditions(row.prerequisiteId)

      is_list(list) &&
        Enum.find_value(list, fn {type, _, object, _} -> type == @dye_known && object end)
    end

    row =
      find!("Multi-Claim dye", fn r ->
        (multi?(r) and plain_item?(r) and only_not_yet?(r) and ramp.(r)) &&
          Unlocks.entry_for_ramp(ramp.(r))
      end)

    {:ok, stored} = AccountItems.add(account.id, row.id)
    {:ok, _} = Unlocks.unlock(account.id, Unlocks.entry_for_ramp(ramp.(row)))

    assert {[answer], []} = Items.take(ctx, stored.id)
    assert answer == answer(@prereq)
    assert ids(account) == [stored.id]
  end

  # With full bags the take stops at ItemInventoryFull after the prerequisite, so nothing changes hands.
  test "no Multi-Claim item is refused to a character that has none of them", %{
    account: account,
    ctx: ctx
  } do
    {:ok, _} = ctx.character_id |> Inventory.load() |> fill_bags() |> Inventory.commit()

    rows =
      Enum.filter(
        account_items(),
        &(multi?(&1) and plain_item?(&1) and only_not_yet?(&1) and in_items?(&1))
      )

    assert rows != []

    refused =
      for row <- rows,
          {:ok, stored} = AccountItems.add(account.id, row.id),
          {packets, _} = Items.take(ctx, stored.id),
          packets != [%ServerGenericError{error: ServerGenericError.item_inventory_full()}],
          do: {row.id, packets}

    assert refused == []
  end

  test "an item with no prerequisite: a double click gives one, a later take another", %{
    account: account,
    ctx: ctx
  } do
    row =
      find!(
        "Multi-Claim item without a prerequisite",
        &(multi?(&1) and plain_item?(&1) and &1.prerequisiteId == 0 and in_items?(&1))
      )

    {:ok, stored} = AccountItems.add(account.id, row.id)

    state = ctx |> state() |> click(stored.id) |> click(stored.id)
    assert held(ctx, row) == 1

    # a second later
    {id, at} = state.session_data.multi_claim_taken
    state = put_in(state.session_data.multi_claim_taken, {id, at - 1_000})
    click(state, stored.id)
    assert held(ctx, row) == 2
    assert ids(account) == [stored.id]
  end

  test "the copy a character takes is bound to it, and stacks with bound ones alone", %{
    account: account,
    ctx: ctx
  } do
    row =
      find!(
        "Multi-Claim item that stacks and can be passed on",
        &(multi?(&1) and plain_item?(&1) and in_items?(&1) and Rules.tradable(%{item_id: &1.item2Id}) == :ok and
            Inventory.item_info(&1.item2Id).stackable? and conditions(&1.prerequisiteId) == [])
      )

    # A free one, as somebody passed it on or it was looted.
    {:ok, model} = Inventory.create(Inventory.load(ctx.character_id), row.item2Id, 1, :loot)
    {:ok, _} = Inventory.commit(model)

    {:ok, stored} = AccountItems.add(account.id, row.id)
    for _ <- 1..2, do: Items.take(ctx, stored.id)

    held = ctx.character_id |> Inventory.load() |> Inventory.items() |> Enum.filter(&(&1.item_id == row.item2Id))
    assert held |> Enum.map(&{&1.stored.bound, &1.quantity}) |> Enum.sort() == [{false, 1}, {true, 2}]

    for item <- held do
      expected = if item.stored.bound, do: {:error, :soulbound}, else: :ok
      assert Rules.tradable(%{item_id: item.item_id, bound: item.stored.bound}) == expected
    end
  end

  test "the second click of a double click is answered AlreadyClaimed", %{
    account: account,
    ctx: ctx
  } do
    row =
      find!(
        "Multi-Claim item without a prerequisite",
        &(multi?(&1) and plain_item?(&1) and &1.prerequisiteId == 0 and in_items?(&1))
      )

    {:ok, stored} = AccountItems.add(account.id, row.id)
    session = %{multi_claim_taken: {stored.id, System.monotonic_time(:millisecond)}}

    assert {[answer], []} = Items.take(Map.put(ctx, :session, session), stored.id)
    assert answer == answer(@already_claimed)
  end

  test "a Multi-Claim entitlement stops at its maximum and stays", %{account: account, ctx: ctx} do
    row = find!("Multi-Claim entitlement", &(multi?(&1) and &1.entitlementId > 0))
    {:ok, %{maxCount: max}} = Store.get_entitlement(row.entitlementId)
    {:ok, stored} = AccountItems.add(account.id, row.id)

    # (the row's prerequisite names a tier of the Cosmic Rewards; this many points are the highest's)
    {:ok, _} = AccountCurrencies.add(account.id, Tracks.loyalty_currency(), 1_200_000, "test")

    for _ <- 1..div(max, row.entitlementCount)//1 do
      {packets, _} = Items.take(ctx, stored.id)
      assert hd(packets) == answer(@ok)
    end

    assert {[answer], []} = Items.take(ctx, stored.id)
    assert answer == answer(@max_entitlement)
    assert ids(account) == [stored.id]
  end

  test "a Multi-Claim row bound to a character is everyone's; another item's binding holds", %{
    account: account,
    ctx: ctx
  } do
    other = create_character!(account.id)
    row = hd(milestones())
    {:ok, stored} = AccountItems.add(account.id, row.id, character_id: other.id)

    assert %{character_id: nil, realm_id: 0} = Items.wire_item(stored)
    {packets, _} = Items.take(ctx, stored.id)
    assert hd(packets) == answer(@ok)

    single = single()
    {:ok, stored} = AccountItems.add(account.id, single.id, character_id: other.id)
    assert Items.wire_item(stored).character_id == other.id
    Items.take(ctx, stored.id)
    assert held(ctx, single) == 0
  end

  test "an item that is not Multi-Claim goes after one take, a double click included", %{
    account: account,
    ctx: ctx
  } do
    row = single()
    {:ok, stored} = AccountItems.add(account.id, row.id)

    ctx |> state() |> click(stored.id) |> click(stored.id)
    assert held(ctx, row) == 1
    assert [false] = for(i <- Inventory.items(Inventory.load(ctx.character_id)), i.item_id == row.item2Id, do: i.stored.bound)
    assert ids(account) == []

    {:ok, stored} = AccountItems.add(account.id, row.id)
    {packets, _} = Items.take(ctx, stored.id)
    assert %ServerAccountItemRemove{id: stored.id} in packets
  end

  defp single,
    do:
      find!(
        "single-use item",
        &(not multi?(&1) and plain_item?(&1) and &1.prerequisiteId == 0 and in_items?(&1))
      )

  defp in_items?(row), do: match?({:ok, _}, Store.get(:items, row.item2Id))

  # The Failed Craft filler (Item2 81889, one per slot) until no slot is free.
  defp fill_bags(model) do
    case Inventory.create(model, 81_889, 1) do
      {:ok, model} -> fill_bags(model)
      {:error, :item_inventory_full} -> model
    end
  end
end
