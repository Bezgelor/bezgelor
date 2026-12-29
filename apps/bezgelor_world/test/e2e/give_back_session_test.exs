defmodule BezgelorWorld.E2E.GiveBackSessionTest do
  @moduledoc """
  An account that lost its Multi-Claim login reward to an older version, from that take to the restart after
  the update, over the wire with the headless client (GitHub #2978).
  """
  use BezgelorDb.DataCase

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorDb.{AccountItems, Accounts, DailyLogins, Repo}
  alias BezgelorDb.Schema.MultiClaimGiveBack
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.Account.Items
  alias BezgelorWorld.Handler.VendorSellHandler
  alias BezgelorWorld.{Inventory, TestClient, VendorStand}
  alias BezgelorWorld.Rewards.{DailyLogin, TrackRules}

  @moduletag :capture_log
  @moduletag timeout: 300_000

  # AccountOperation TakeItem; AccountOperationResult Ok, Prereq
  @take 3
  @ok 0
  @prereq 20
  @bags 1
  # Supply Officer Mazzu, multiplier 1.0
  @vendor 24_491

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_give_back_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_give_back_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_give_back_listener)}
  end

  setup do
    account = create_account("e2egiveback")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))
    place = %{level: 10, world_id: 426, world_zone_id: 647, location_x: 4150.8, location_y: -724.1, location_z: -5382.8}

    {:ok,
     account: account,
     session_key: session_key,
     first: create_character!(account.id, place),
     second: create_character!(account.id, place)}
  end

  defp enter(ctx, character) do
    {client, _} =
      ctx.port
      |> TestClient.connect()
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)

    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    {client, _} = client |> TestClient.send_packet(:client_character_select, select) |> TestClient.expect(:server_player_create, 30_000)
    {client, _} = client |> TestClient.send_packet(:client_entered_world, <<647::little-16>>) |> TestClient.expect(:server_player_entered_world, 90_000)
    client
  end

  # The account inventory the client was sent, by AccountItem id
  defp shown(client) do
    {client, packets} = TestClient.collect(client, 300)
    {:server_account_items, payload} = List.keyfind(packets, :server_account_items, 0)
    {:ok, count, reader} = payload |> PacketReader.new() |> PacketReader.read_bits(32)

    {ids, _} =
      Enum.map_reduce(1..count//1, reader, fn _, reader ->
        {:ok, _row, reader} = PacketReader.read_bits(reader, 64)
        {:ok, id, reader} = PacketReader.read_bits(reader, 32)
        {:ok, _, reader} = PacketReader.read_bits(reader, 5 + 1 + 14 + 64)
        {id, reader}
      end)

    {client, ids}
  end

  # The client's Take, and what the server answered
  defp take(client, row) do
    payload = PacketWriter.new() |> PacketWriter.write_bits(row.id, 64) |> PacketWriter.to_binary()
    {_client, packets} = client |> TestClient.clear() |> TestClient.send_packet(:client_account_item_take, payload) |> TestClient.collect(1_000)
    [answer] = for {:server_account_operation_result, <<op::little-32, code::little-32, _::binary>>} <- packets, do: {op, code}
    refute List.keymember?(packets, :server_account_item_remove, 0)
    answer
  end

  # A new start of the server keeps the database and nothing worked out from the game's tables.
  defp restart do
    BezgelorWorld.TestHelpers.stop_all_instances()
    :persistent_term.erase({DailyLogin, :rewards})
    :persistent_term.erase({TrackRules, :tracks})
  end

  defp rows(ctx), do: AccountItems.list(ctx.account.id)

  test "taken on the old version, given back at the next login, claimed by the other character, one row for good", ctx do
    {day, id} =
      for(r <- Store.list(:daily_login_rewards), {:ok, i} = Store.get_account_item(r.rewardObjectValue), (i.flags &&& 2) != 0, do: {r.loginDay, i.id})
      |> Enum.min()

    {:ok, %{item2Id: item}} = Store.get_account_item(id)
    held = fn character -> character.id |> Inventory.load() |> Inventory.item_count(item) end

    # The old version: the first character claims the day and takes the item, which deleted the row
    a = %{account_id: ctx.account.id, character_id: ctx.first.id, character: ctx.first}
    DailyLogins.set(ctx.account.id, %{total_days: day, claimed_through: day - 1, last_login_on: Date.utc_today()})
    DailyLogin.claim(a)
    [row] = rows(ctx)
    assert row.account_item_id == id
    {_, effects} = Items.take(a, row.id)
    assert {:redeemed, item} in effects
    AccountItems.take(ctx.account.id, row.id)
    assert rows(ctx) == [] and held.(ctx.first) == 1 and held.(ctx.second) == 0

    # The update: the second character logs in, sees it and claims it
    restart()
    {client, seen} = ctx |> enter(ctx.second) |> shown()
    assert seen == [id]
    assert [row] = rows(ctx)
    assert take(client, row) == {@take, @ok}
    TestClient.close(client)
    assert held.(ctx.second) == 1

    # The first character sees it too and is refused: it has one
    {client, seen} = ctx |> enter(ctx.first) |> shown()
    assert seen == [id]
    assert take(client, row) == {@take, @prereq}
    TestClient.close(client)
    assert held.(ctx.first) == 1

    # No vendor pays for either one: the client's tables give this item no price
    for character <- [ctx.first, ctx.second] do
      session = %{character_id: character.id, character: character, account_id: ctx.account.id, in_world: true, entity_guid: 1}
      {_shop, state} = VendorStand.open(%{session_data: session}, @vendor)
      %{index: index} = character.id |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == item))
      sale = PacketWriter.new() |> PacketWriter.write_bits(@bags, 9) |> PacketWriter.write_uint32(index) |> PacketWriter.write_uint32(1) |> PacketWriter.to_binary()
      VendorSellHandler.handle(sale, state)
      assert BezgelorDb.Inventory.get_currency(character.id, :gold) == 0
    end

    # A restart, and both log in again: the same one row
    restart()

    for character <- [ctx.first, ctx.second] do
      {client, seen} = ctx |> enter(character) |> shown()
      assert seen == [id]
      TestClient.close(client)
    end

    assert rows(ctx) == [row]
    assert %{account_item_ids: [^id]} = Repo.get(MultiClaimGiveBack, ctx.account.id)
  end
end
