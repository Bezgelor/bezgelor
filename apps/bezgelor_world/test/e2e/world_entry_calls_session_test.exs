defmodule BezgelorWorld.E2E.WorldEntryCallsSessionTest do
  @moduledoc """
  A world entry rings no communicator call before the client has settled in (the Datachron's
  "Lua event handler has exceeded 6090 ms" on 1.2.1, `Communicator_ShowSpamMsg` handled while the client
  was still loading). The zone's server-started calls wait, as after an in-world teleport
  (`BezgelorProtocol.HeldCalls`), until the client reports its zone or the hold is over.

  A call's quest taken meanwhile reaches the client Mentioned first and Accepted last (GitHub #2408).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient

  @moduletag timeout: 120_000

  # Tester's spot in Northern Wilds (world 426), near the yetis.
  @position {4150.8, -724.1, -5382.8}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        # An ephemeral port: parallel test runs on one machine never collide.
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_world_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_world_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_world_listener)}
  end

  setup do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Robot#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  defp log_in(ctx) do
    ctx.port
    |> TestClient.connect()
    |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
    # The client asks for its characters (NexusForever flow).
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp enter_world(client, character) do
    select =
      PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)

    # ClientEnteredWorld: the client finished loading.
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    # (Every packet on the way is oracle-checked: allow for a busy spot.)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    client
  end

  defp calls(packets) do
    for {:server_communicator_message, data} <- packets do
      {:ok, id, r} =
        BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)

      {:ok, check, _} = BezgelorProtocol.PacketReader.read_bit(r)
      {id, check}
    end
  end

  # The hold lasts longer than the test: only the client's zone report ends it.
  defp long_hold do
    previous = Application.get_env(:bezgelor_world, :relocate_call_hold_ms)
    Application.put_env(:bezgelor_world, :relocate_call_hold_ms, 60_000)

    on_exit(fn ->
      if previous == nil,
        do: Application.delete_env(:bezgelor_world, :relocate_call_hold_ms),
        else: Application.put_env(:bezgelor_world, :relocate_call_hold_ms, previous)
    end)
  end

  defp bits(fields),
    do:
      fields
      |> Enum.reduce(PacketWriter.new(), fn {value, width}, writer ->
        PacketWriter.write_bits(writer, value, width)
      end)
      |> PacketWriter.to_binary()

  defp states(packets, quest_id) do
    for {:server_quest_state_change, data} <- packets,
        {:ok, ^quest_id, r} <- [
          BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)
        ] do
      {:ok, state, _} = BezgelorProtocol.PacketReader.read_uint32(r)
      state
    end
  end

  # The zone answers the accept when it gets to it: wait for Accepted, not for a time.
  defp until_accepted(client, quest_id, tries \\ 60) do
    {client, packets} = TestClient.collect(client, 500)

    cond do
      1 in states(packets, quest_id) -> client
      tries > 0 -> until_accepted(client, quest_id, tries - 1)
      true -> flunk("quest #{quest_id} was not accepted")
    end
  end

  test "a login in a zone with a server-started call rings it no earlier than the hold allows",
       ctx do
    long_hold()

    client = ctx |> log_in() |> enter_world(ctx.character)

    # The zone (Northern Wilds 647) has a server-started call for this character: before 1.2.2 the zone
    # rang it while the world entry was being handled, before the client had settled in.
    {client, packets} = TestClient.collect(client, 3_000)
    assert calls(packets) == []

    # The client reports the zone the server has it in: the held call goes now.
    report =
      PacketWriter.new()
      |> PacketWriter.write_bits(647, 15)
      |> PacketWriter.write_bits(647, 15)
      |> PacketWriter.to_binary()

    # (the zone has rung it when it answers this, so the wait above did not only miss a slow zone)
    {:ok, _} =
      BezgelorWorld.Zone.Instance.get_entity(
        {426, 1},
        BezgelorCore.EntityId.player(ctx.character.id)
      )

    {client, packets} = TestClient.collect(client, 500)
    assert calls(packets) == []

    client = TestClient.send_packet(client, :client_zone_change, report)
    {client, _call} = TestClient.expect(client, :server_communicator_message)
    {client, packets} = TestClient.collect(client, 2_000)
    assert calls(packets) == []
    TestClient.close(client)
  end

  # The client drops a quest from its active quests when it is told Mentioned, and goes to the login screen
  # when an objective of a quest that is not among them moves: the last boss of Stormtalon's Lair for 9733.
  test "a call's quest taken before the zone report is Mentioned, then Accepted, for the client",
       ctx do
    long_hold()
    quest = 9733

    {:ok, character} =
      ctx.character |> Ecto.Changeset.change(level: 20) |> BezgelorDb.Repo.update()

    client = ctx |> log_in() |> enter_world(character)

    # The client shows the call (ClientCommunicatorAction, engaged) and the player takes its quest.
    client =
      TestClient.send_packet(client, :client_communicator_action, bits([{quest, 15}, {1, 1}]))

    client =
      TestClient.send_packet(client, :client_quest_accept, bits([{300, 9}, {0, 32}, {quest, 15}]))

    client = until_accepted(client, quest)
    client = TestClient.send_packet(client, :client_zone_change, bits([{647, 15}, {647, 15}]))
    {client, packets} = TestClient.collect(client, 2_000)
    assert states(packets, quest) == [5, 1]
    TestClient.close(client)
  end
end
