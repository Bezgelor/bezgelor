defmodule BezgelorWorld.E2E.DeathSessionTest do
  @moduledoc """
  The death flow in one session of a headless client over the real protocol, with every
  server packet checked by the client oracle (`BezgelorWorld.Death`, GitHub #100): `!death`
  shows the gentle rules; the player dies (`!death kill`) and gets the dialog
  (ServerResurrectionShow with the countdown, the Wake Here cost and the auto-release timer);
  a choice during the countdown brings the dialog back; Wake Here without the money is
  refused; "Wake at Holo-Crypt" wakes the player (its corpse stands up with the alive death
  state, the dialog is told it is alive; there is no ghost unit to take control back from) and
  moves it with the full world change (ServerChangeWorld and the whole map-entry sequence), also
  within the same world.

  The Holo-Crypt's voice (`BezgelorProtocol.ArrivalVoice`): one line for a wake there, chosen or by the
  auto-release, in the open world and in an instance; none for Wake Here and Exit Instance.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient

  @moduletag timeout: 300_000

  @position {4150.8, -724.1, -5382.8}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_death_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_death_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_death_listener)}
  end

  setup do
    saved = for key <- [:gm_commands_for_all, :death_penalty, :death_overrides], do: {key, Application.get_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    Application.put_env(:bezgelor_world, :death_penalty, :gentle)
    Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 1_000})

    on_exit(fn ->
      for {key, value} <- saved,
          do: if(value == nil, do: Application.delete_env(:bezgelor_world, key), else: Application.put_env(:bezgelor_world, key, value))
    end)

    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Mortal#{System.unique_integer([:positive])}",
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
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp enter_world(client, character) do
    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  defp chat(client, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat, payload)
  end

  defp chat_lines(client, wait_ms \\ 1_500) do
    {client, packets} = TestClient.collect(client, wait_ms)

    lines =
      for {:server_chat, payload} <- packets do
        {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
        {:ok, _id, r} = PacketReader.read_bits(r, 64)
        {:ok, _flags, r} = PacketReader.read_bits(r, 3)
        {:ok, _realm, r} = PacketReader.read_bits(r, 14)
        {:ok, _from, r} = PacketReader.read_bits(r, 64)
        {:ok, _name, r} = PacketReader.read_wide_string(r)
        {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
        {:ok, _presence, r} = PacketReader.read_bits(r, 3)
        {:ok, text, _r} = PacketReader.read_wide_string(r)
        text
      end

    {client, lines}
  end

  defp show(payload) do
    {values, _} =
      Enum.map_reduce([32, 32, 32, 1, 8, 1, 32, 32], PacketReader.new(payload), fn bits, r ->
        {:ok, v, r} = PacketReader.read_bits(r, bits)
        {v, r}
      end)

    Enum.zip([:ghost, :cost, :countdown, :dead, :flags, :caster, :wake_here_ms, :force_ms], values) |> Map.new()
  end

  defp accept(client, ghost, rez_type) do
    # The client's pack: unit 32, type 7, data 32 bits (ClientResurrectAccept).
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(ghost)
      |> PacketWriter.write_bits(rez_type, 7)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_resurrect_accept, payload)
  end

  test "the dialog, a refused choice, Wake at Holo-Crypt", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)

    {client, lines} = client |> chat("!death") |> chat_lines()
    assert Enum.any?(lines, &(&1 =~ "Death rules: gentle")), inspect(lines)
    assert Enum.any?(lines, &(&1 =~ "Wake Here costs 30 copper")), inspect(lines)
    client = TestClient.clear(client)

    client = chat(client, "!death kill")
    {client, payload} = TestClient.expect(client, :server_resurrection_show, 10_000)
    s = show(payload)
    assert s.dead == 1 and s.flags == 0x03 and s.cost == 30 and s.force_ms in 590_000..600_000
    assert s.countdown in 900..1_000
    # The player stays its corpse: no ghost unit in the dialog.
    assert s.ghost == 0

    # During the countdown: refused, the dialog comes back.
    client = TestClient.clear(client) |> accept(s.ghost, 0x02)
    {client, again} = TestClient.expect(client, :server_resurrection_show, 5_000)
    assert show(again).countdown < 1_000

    # After it: Wake Here without the money is refused too.
    Process.sleep(1_100)
    client = TestClient.clear(client) |> accept(s.ghost, 0x01)
    {client, refused} = TestClient.expect(client, :server_resurrection_show, 5_000)
    assert show(refused).countdown == 0

    # Wake at Holo-Crypt: back at full health, then the move.
    client = TestClient.clear(client) |> accept(s.ghost, 0x02)
    {client, _} = TestClient.expect(client, :server_entity_death_state, 5_000)
    # The dialog is told the player is alive (dead 0); control never left the body.
    {client, alive} = TestClient.expect(client, :server_resurrection_show, 5_000)
    assert show(alive).dead == 0
    # The Holo-Crypt is in the same world, but a death wake takes the full world change
    # (the in-place move behind ServerLoadingScreen crashed the real client right after a wake).
    {client, _} = TestClient.expect(client, :server_change_world, 10_000)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    {client, packets} = TestClient.collect(client, 500)
    refute Enum.any?(packets, fn {op, _} -> op == :server_loading_screen end)

    assert voices(client) == [:server_holo_crypt_voice]
    TestClient.close(client)
  end

  test "the auto-release has the Holo-Crypt's voice too, once", ctx do
    Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0, force_rez_ms: 1_500})
    client = ctx |> log_in() |> enter_world(ctx.character) |> chat("!death kill")
    client = arrive(client, 426)
    assert voices(client) == [:server_holo_crypt_voice]
    TestClient.close(client)
  end

  test "Wake Here has no voice and moves nobody", ctx do
    Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0, cost: 0})
    client = ctx |> log_in() |> enter_world(ctx.character) |> chat("!death kill")
    {client, dead} = TestClient.expect(client, :server_resurrection_show, 10_000)
    client = accept(client, show(dead).ghost, 0x01)
    {client, alive} = TestClient.expect(client, :server_resurrection_show, 5_000)
    assert show(alive).dead == 0
    {client, packets} = TestClient.collect(client, 1_500)
    refute List.keymember?(packets, :server_change_world, 0)
    assert voices(client) == []
    TestClient.close(client)
  end

  # Evil from the Ether, an expedition a tester enters alone.
  @instance 3404

  test "in an instance: the Holo-Crypt's voice once, and none for Exit Instance", ctx do
    Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0})
    on_exit(fn -> BezgelorWorld.TestHelpers.stop_all_instances() end)

    enter =
      PacketWriter.new()
      |> PacketWriter.write_wide_string("instance enter #{@instance}")
      |> PacketWriter.to_binary()

    client = ctx |> log_in() |> enter_world(ctx.character)
    client = client |> TestClient.send_packet(:client_cheat, enter) |> arrive(@instance) |> silent()

    client = chat(client, "!death kill")
    {client, dead} = TestClient.expect(client, :server_resurrection_show, 10_000)
    client = client |> accept(show(dead).ghost, 0x02) |> arrive(@instance)
    assert voices(client) == [:server_holo_crypt_voice]

    client = client |> TestClient.clear() |> chat("!death kill")
    {client, dead} = TestClient.expect(client, :server_resurrection_show, 10_000)
    client |> accept(show(dead).ghost, 0x20) |> arrive(426) |> silent() |> TestClient.close()
  end

  # The client is sent to `world`, loads it and is in it; the inbox has what came on the way and just after.
  defp arrive(client, world) do
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == world
    assert voices(client) == []
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    {client, _} = TestClient.collect(client, 1_000)
    client
  end

  defp silent(client) do
    assert voices(client) == []
    TestClient.clear(client)
  end

  @voices [:server_holo_crypt_voice, :server_transmat_recall_voice]
  defp voices(client), do: for({op, _} <- client.inbox, op in @voices, do: op)
end
