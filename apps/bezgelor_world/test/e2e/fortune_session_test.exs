defmodule BezgelorWorld.E2E.FortuneSessionTest do
  @moduledoc """
  Madame Fay's Fortunes over the wire with the headless client (#2870); every packet the server sends is checked by
  the real client's parser. The scene is opened and gets its empty table, a coin laid on it comes back, and the scene
  can be opened again on the same connection.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{AccountCurrencies, Accounts, Characters, Realms}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Social, TestClient}

  @moduletag timeout: 300_000

  # AccountCurrencyType.FortuneCoin
  @fortune_coin 5
  @coins 3

  # "No game is under way": ServerFortuneCards with nothing in it, 14 bytes of zero.
  @empty_table <<0::size(14)-unit(8)>>

  setup do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_fortune_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_fortune_listener) end)

    email = "e2efortune#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Robot#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 10,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: 4150.8,
        location_y: -724.1,
        location_z: -5382.8
      })

    {:ok, _} = AccountCurrencies.set(account.id, @fortune_coin, @coins, "test")

    client =
      :e2e_fortune_listener
      |> TcpListener.get_port()
      |> TestClient.connect()
      |> TestClient.hello_realm(account.id, session_key, email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      |> enter_world(character)

    {:ok, account: account, client: client}
  end

  test "the scene opens on an empty table, and a coin laid on it is kept", ctx do
    before = AccountCurrencies.transactions(ctx.account.id)

    client = open_scene(ctx.client)

    # A coin on the table: the client goes back to the open table, and chat says why.
    client = TestClient.send_packet(client, :client_fortune_start, <<>>)
    {client, <<3>>} = TestClient.expect(client, :server_fortune_reset)
    {client, line} = TestClient.expect(client, :server_chat)

    assert line ==
             Social.encode(
               ServerChat.system(
                 "Madame Fay's Fortunes cannot be played yet. You keep your Fortune Coin."
               )
             )

    assert AccountCurrencies.balance(ctx.account.id, @fortune_coin) == @coins
    assert AccountCurrencies.transactions(ctx.account.id) == before

    # Left and opened again: the same connection still answers.
    client |> open_scene() |> TestClient.close()
  end

  # What a click on Madame Fay or on the Fortunes button sends: both messages, in this order.
  defp open_scene(client) do
    client =
      client
      |> TestClient.clear()
      |> TestClient.send_packet(:client_fortune_notify_storefront, <<>>)
      |> TestClient.send_packet(:client_fortune_notify_game, <<>>)

    {client, @empty_table} = TestClient.expect(client, :server_fortune_cards, 5_000)
    client
  end

  defp enter_world(client, character) do
    select =
      PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    {client, _} = TestClient.collect(client, 500)
    client
  end
end
