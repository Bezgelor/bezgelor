defmodule BezgelorWorld.E2E.ArrivalVoiceSessionTest do
  @moduledoc """
  The voice line of an arrival (`BezgelorProtocol.ArrivalVoice`) over a real TCP session, every packet checked by the
  client's parser: a wake at a Holo-Crypt and a Transmat Recall to another world have one line each, once, behind
  ServerPlayerEnteredWorld; a Recall within the world, a refused teleport and every other teleport have none.

  The connection is asked for the teleport as the zone asks it (`Zone.DeathHooks`, `Zone.ServiceHooks`). The wake
  itself, also inside an instance: `death_session_test.exs`; one that is sent back:
  `instance_reset_arrival_session_test.exs`.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Accounts
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{TestClient, WorldManager}
  alias BezgelorWorld.Zone.InstanceSupervisor

  @moduletag timeout: 300_000

  # Small open worlds without creature spawns.
  @here 625
  @elsewhere 170
  @voices [:server_holo_crypt_voice, :server_transmat_recall_voice]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :arrival_voice_listener
      )

    on_exit(fn -> TcpListener.stop(:arrival_voice_listener) end)
    {:ok, port: TcpListener.get_port(:arrival_voice_listener)}
  end

  setup ctx do
    on_exit(fn ->
      for world <- [@here, @elsewhere], do: InstanceSupervisor.stop_instance(world, 1)
    end)

    {:ok, p: log_in(ctx.port)}
  end

  describe "a wake at a Holo-Crypt" do
    # (`world_change: true`, as the zone asks for it: the whole world change, also in the same world)
    for {where, world} <- [{"in the same world", @here}, {"in another world", @elsewhere}] do
      test "#{where}: its line once, behind ServerPlayerEnteredWorld", %{p: p} do
        {p, ops} = change_world(p, unquote(world), %{source: :holocrypt, world_change: true})
        assert voices(ops) == [:server_holo_crypt_voice]
        assert behind?(ops, :server_holo_crypt_voice, :server_player_entered_world)
        silent_from_here_on(p)
      end
    end
  end

  describe "a Transmat Recall" do
    # (nothing tells when the client's loading screen for a move within its world ends)
    test "in the same world: no line, nor at the next arrival", %{p: p} do
      {p, ops} = teleport(p, @here, %{source: :recall})
      assert :server_loading_screen in ops
      refute :server_change_world in ops
      assert voices(ops) == []
      silent_from_here_on(p)
    end

    test "in another world: its line once, behind ServerPlayerEnteredWorld", %{p: p} do
      {p, ops} = change_world(p, @elsewhere, %{source: :recall})
      assert voices(ops) == [:server_transmat_recall_voice]
      assert behind?(ops, :server_transmat_recall_voice, :server_player_entered_world)
      silent_from_here_on(p)
    end

    test "asked for a second time while the client loads: one line", %{p: p} do
      p = ask(p, @elsewhere, %{source: :recall})
      {p, ops} = change_world(p, @elsewhere, %{source: :recall})
      assert :server_generic_error in ops
      assert voices(ops) == [:server_transmat_recall_voice]
      silent_from_here_on(p)
    end
  end

  describe "no line" do
    test "for a teleport that is refused, nor for the next one", %{p: p} do
      for source <- [:holocrypt, :recall], reduce: p do
        p ->
          {p, ops} = teleport(p, @here, %{source: source, position: {1.0e6, 0.0, 0.0}})
          assert :server_generic_error in ops
          assert voices(ops) == []
          p
      end
      |> silent_from_here_on()
    end

    test "for any other teleport", %{p: p} do
      # (`:objective` first: it would wait until a move before it has settled)
      for source <- [:objective, :instance, :spell, :stuck, :teleporter], reduce: p do
        p ->
          {p, ops} = teleport(p, @here, %{source: source})
          assert :server_loading_screen in ops
          assert voices(ops) == []
          p
      end
      |> silent_from_here_on()
    end
  end

  # -- the player ----------------------------------------------------------------------------------

  # Two moves without a line, one in place and one to the other world: nothing was left over.
  defp silent_from_here_on(p) do
    world = :sys.get_state(p.connection, 30_000).session_data.world_id
    {p, ops} = teleport(p, world, %{source: :gm})
    assert :server_loading_screen in ops
    assert voices(ops) == []

    {p, ops} = change_world(p, if(world == @here, do: @elsewhere, else: @here), %{source: :gm})
    assert voices(ops) == []
    TestClient.close(p.client)
  end

  defp ask(p, world, location) do
    send(
      p.connection,
      {:teleport_to, Map.merge(%{world_id: world, position: {50.0, 20.0, 60.0}}, location)}
    )

    p
  end

  # What the client gets for a teleport it has nothing to load for.
  defp teleport(p, world, location) do
    p = ask(p, world, location)
    {client, packets} = TestClient.collect(p.client, 1_000)
    {%{p | client: TestClient.clear(client)}, opcodes(packets)}
  end

  # The same with a world change: no line while the client loads. Returns what came from then on too.
  defp change_world(p, world, location) do
    p = ask(p, world, location)
    {client, packets} = p.client |> until(:server_change_world, 60) |> TestClient.collect(1_000)
    assert voices(opcodes(packets)) == []
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)

    {client, packets} =
      client |> until(:server_player_entered_world, 60) |> TestClient.collect(1_000)

    {%{p | client: TestClient.clear(client)}, opcodes(packets)}
  end

  # (`TestClient.expect/3` takes the packet out of the inbox, and its place there is asked for)
  defp until(_client, op, 0), do: flunk("no #{op}")

  defp until(client, op, tries) do
    {client, packets} = TestClient.collect(client, 500)

    if op in opcodes(packets), do: client, else: until(client, op, tries - 1)
  end

  defp opcodes(packets), do: Enum.map(packets, &elem(&1, 0))
  defp voices(ops), do: Enum.filter(ops, &(&1 in @voices))

  defp behind?(ops, op, other),
    do: Enum.find_index(ops, &(&1 == op)) > Enum.find_index(ops, &(&1 == other))

  defp log_in(port) do
    account = create_account("voice")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    character =
      create_character!(account.id, %{
        name: "Voice#{System.unique_integer([:positive])}",
        level: 25,
        world_id: @here,
        world_zone_id: 0,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    client =
      port
      |> TestClient.connect()
      |> TestClient.hello_realm(account.id, session_key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, packets} = TestClient.collect(client, 500)
    # (a login is no arrival of these)
    assert voices(opcodes(packets)) == []
    %{connection_pid: connection} = WorldManager.list_sessions()[account.id]
    %{client: TestClient.clear(client), connection: connection}
  end
end
