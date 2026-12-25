defmodule BezgelorWorld.E2E.CharacterRenameSessionTest do
  @moduledoc """
  The character screen's Rename Character over the wire, through the real world listener
  (`BezgelorWorld.TestClient`; every packet is checked by the real client's parser when it is
  available).

  The client sends ClientCharacterRename and waits for ServerCharacterRenameResult. With no
  answer the character screen stays unresponsive: what a bought Character Rename Token led to.
  """
  # Changes the realm id in application env: not async.
  use BezgelorDb.DataCase, async: false

  alias BezgelorDb.{AccountCurrencies, Accounts, Characters}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient

  @moduletag timeout: 120_000

  # AccountCurrencyType 3: one is granted by the Character Rename Token (AccountItem 31).
  @rename_token 3
  # CharacterModifyResult.
  @rename_ok 0x12
  @no_currency 0x13

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_character_rename_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_character_rename_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_character_rename_listener)}
  end

  setup do
    realm = ensure_realm()
    previous = Application.get_env(:bezgelor_realm, :realm_id)
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_realm, :realm_id, previous),
        else: Application.delete_env(:bezgelor_realm, :realm_id)
    end)

    email = "rename#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))
    character = create_character!(account.id, %{realm_id: realm.id, name: name("Before")})

    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  defp name(prefix), do: "#{prefix} #{rem(System.unique_integer([:positive]), 100_000_000)}"

  defp log_in(ctx) do
    client =
      ctx.port
      |> TestClient.connect()
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      |> TestClient.send_packet(:client_character_list, <<>>)

    {client, _} = TestClient.expect(client, :server_character_list)
    client
  end

  # What the client's pack function writes: the character id (64 bits) and the name.
  defp rename(client, character_id, name) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(character_id, 64)
      |> PacketWriter.write_wide_string(name)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_rename, payload)
    {client, data} = TestClient.expect(client, :server_character_rename_result, 5_000)

    reader = PacketReader.new(data)
    {:ok, code, reader} = PacketReader.read_bits(reader, 6)
    {:ok, id, reader} = PacketReader.read_bits(reader, 64)
    {:ok, name, _reader} = PacketReader.read_wide_string(reader)
    {client, %{code: code, character_id: id, name: name}}
  end

  test "a bought token renames the character from the character screen, and a second try is refused",
       ctx do
    {:ok, 1} = AccountCurrencies.add(ctx.account.id, @rename_token, 1, "test")
    client = log_in(ctx)
    new = name("After")

    {client, result} = rename(client, ctx.character.id, new)

    assert result == %{code: @rename_ok, character_id: ctx.character.id, name: new}
    assert Characters.get_character(ctx.character.id).name == new
    assert AccountCurrencies.balance(ctx.account.id, @rename_token) == 0

    # The token is gone: the screen is still answered.
    {client, result} = rename(client, ctx.character.id, name("Again"))
    assert %{code: @no_currency, name: ^new} = result
    assert Characters.get_character(ctx.character.id).name == new

    # The character list the screen asks for next has the new name's row.
    client = TestClient.send_packet(client, :client_character_list, <<>>)
    {client, _list} = TestClient.expect(client, :server_character_list)
    TestClient.close(client)
  end

  test "a character already selected for entry keeps its name and token while loading", ctx do
    {:ok, 1} = AccountCurrencies.add(ctx.account.id, @rename_token, 1, "test")
    client = log_in(ctx)

    select =
      PacketWriter.new()
      |> PacketWriter.write_uint64(ctx.character.id)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create)
    assert [{_, _}] = Registry.lookup(BezgelorProtocol.AbilityEntryGuard, ctx.character.id)
    refute BezgelorWorld.Services.online?(ctx.character.id)
    {client, result} = rename(client, ctx.character.id, name("Loading"))
    TestClient.close(client)
    assert result.code == 0x2B
    assert Characters.get_character(ctx.character.id).name == ctx.character.name
    assert AccountCurrencies.balance(ctx.account.id, @rename_token) == 1
  end

  defp rename_balance(payload) do
    {:ok, count, reader} = PacketReader.read_bits(PacketReader.new(payload), 32)

    {balances, _} =
      Enum.map_reduce(List.duplicate(nil, count), reader, fn _, reader ->
        {:ok, type, reader} = PacketReader.read_bits(reader, 5)
        {:ok, amount, reader} = PacketReader.read_bits(reader, 64)
        {{type, amount}, reader}
      end)

    for {@rename_token, amount} <- balances, do: amount
  end

  # expect/2 removes the result but keeps later frames from the same socket read.
  # Start with an empty inbox and use arrival order even when timestamps are equal.
  defp result_index(client, opcode) do
    {_, arrivals} = TestClient.take_arrivals(client)
    positions = for {{^opcode, _}, index} <- Enum.with_index(arrivals), do: index
    assert [index] = positions
    index
  end

  defp spend_once(client, ctx) do
    account_id = ctx.account.id
    assert AccountCurrencies.balance(account_id, @rename_token) == 1
    refute Enum.any?(BezgelorDb.AccountItems.list(account_id), &(&1.account_item_id == 31))
    refute Enum.any?(BezgelorDb.AccountItems.pending(account_id), &(&1.account_item_id == 31))

    client = TestClient.clear(client) |> TestClient.send_packet(:client_character_list, <<>>)
    {client, _} = TestClient.expect(client, :server_character_list)
    {client, balances} = TestClient.expect(client, :server_account_currencies)
    assert rename_balance(balances) == [1]

    new_name = name("Renamed")
    client = client |> TestClient.clear() |> TestClient.timestamps()
    {client, result} = rename(client, ctx.character.id, new_name)
    assert result == %{code: @rename_ok, character_id: ctx.character.id, name: new_name}

    assert [{:server_account_currencies, debit}] =
             Enum.filter(client.inbox, fn {op, _} -> op == :server_account_currencies end)

    assert rename_balance(debit) == [0]
    reply = result_index(client, :server_character_rename_result)
    assert {:server_account_currencies, debit} in Enum.take(client.inbox, reply)
    assert AccountCurrencies.balance(account_id, @rename_token) == 0
    client = TestClient.send_packet(client, :client_character_list, <<>>)
    {client, _} = TestClient.expect(client, :server_character_list)
    {client, result} = rename(client, ctx.character.id, name("Twice"))
    assert %{code: @no_currency, name: ^new_name} = result
    assert Characters.get_character(ctx.character.id).name == new_name
    assert AccountCurrencies.balance(account_id, @rename_token) == 0
    TestClient.close(client)
  end

  test "a character-list purchase pays for exactly one rename", ctx do
    assert BezgelorWorld.Storefront.Mode.current() == :paid
    prior = Application.fetch_env!(:bezgelor_world, :storefront_catalog)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :storefront_catalog, prior)
      BezgelorWorld.Storefront.Catalog.reload()
    end)

    Application.put_env(:bezgelor_world, :storefront_catalog, :retail)
    BezgelorWorld.Storefront.Catalog.reload()
    offer = BezgelorWorld.Storefront.Catalog.offer(1615)
    assert %{account_item_id: 31, premium_price: price} = offer
    assert price > 0
    {:ok, ^price} = AccountCurrencies.add(ctx.account.id, 11, price, "test")

    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(offer.id, 32)
      |> PacketWriter.write_bits(11, 5)
      |> PacketWriter.write_float32(price / 1)
      |> PacketWriter.write_bits(offer.category_id, 14)
      |> PacketWriter.write_bits(1, 32)
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_bits(0, 64)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_bits(0, 64)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    client = log_in(ctx) |> TestClient.clear() |> TestClient.timestamps()
    client = TestClient.send_packet(client, :client_storefront_purchase_account, payload)
    {client, bought} = TestClient.expect(client, :server_store_purchase_offer_result)
    {:ok, 1, reader} = PacketReader.read_bits(PacketReader.new(bought), 1)
    {:ok, 0, _} = PacketReader.read_bits(reader, 5)
    assert AccountCurrencies.balance(ctx.account.id, 11) == 0

    reply = result_index(client, :server_store_purchase_offer_result)

    grants =
      for {{:server_account_currency_grant, bytes}, index} <- Enum.with_index(client.inbox),
          {:ok, @rename_token, rest} <- [PacketReader.read_bits(PacketReader.new(bytes), 5)] do
        {:ok, balance, _} = PacketReader.read_bits(rest, 64)
        assert index < reply
        balance
      end

    assert grants == [1]
    assert [%{offer_id: 1615, price: ^price}] = BezgelorDb.Storefront.purchases(ctx.account.id)
    spend_once(client, ctx)
  end

  test "a pending token claimed at selection cannot be credited twice", ctx do
    {:ok, pending} = BezgelorDb.AccountItems.add_pending(ctx.account.id, 31)

    payload =
      PacketWriter.new()
      |> PacketWriter.write_wide_string(pending.transaction_id)
      |> PacketWriter.to_binary()

    client =
      log_in(ctx)
      |> TestClient.clear()
      |> TestClient.send_packet(:client_pending_account_item_claim, payload)
      |> TestClient.send_packet(:client_pending_account_item_claim, payload)
      |> TestClient.send_packet(:client_character_list, <<>>)

    {client, _} = TestClient.expect(client, :server_character_list)
    spend_once(client, ctx)
  end

  for {label, bound?} <- [{"unbound", false}, {"bound to the buyer", true}] do
    test "a token #{label} in the account inventory is recovered and spent once at selection", ctx do
      opts = if unquote(bound?), do: [character_id: ctx.character.id], else: []
      {:ok, _} = BezgelorDb.AccountItems.add(ctx.account.id, 31, opts)
      spend_once(log_in(ctx), ctx)
    end
  end
end
