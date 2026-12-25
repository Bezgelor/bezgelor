defmodule BezgelorWorld.E2E.CarolingSessionTest do
  @moduledoc """
  "Commercial Caroling" (Exile 10460) over the wire, in one session: a level 15 player takes it from the Protostar
  Cheer Coordinator in Thayd, visits six homes in none of which a microphone was placed, sings at the one
  Winterfest puts by each entrance (`BezgelorWorld.Zone.HousingMicrophone`), leaves housing and hands the quest in.
  The player's messages are the client's own: ClientQuestAccept, ClientHousingVisit, a move,
  ClientActivateUnitCast, the recall menu's EscapeHouse and ClientQuestComplete.

  The homes are as most are in play: their owners are offline and nobody has the plot loaded, so the visit
  loads it.

  Not covered: that the client offers the key at the microphone, and what the song looks like.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Inventory, Realms, WriteBehind}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{Housing, Instances, LiveEvents, TestClient, WorldManager}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  @quest 10_460
  @cold_cash 9
  @house 1229
  @thayd 51
  # Two metres from the Coordinator (67507).
  @position {3742.5, -840.656, -1661.4}
  # On the landing pad, 3 m from the microphone.
  @beside {1574.5, -707.93, 1325.7}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_caroling_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_caroling_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_caroling_listener)}
  end

  setup do
    before =
      for key <- [:live_event_overrides, :quest_store],
          do: {key, Application.fetch_env(:bezgelor_world, key)}

    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)
    LiveEvents.override("winterfest", :on)

    on_exit(fn ->
      for i <- Instances.list(), do: Instances.force_reset(i.key)

      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    :ok
  end

  test "one player takes the quest, sings in six homes without a placed microphone and hands it in",
       %{port: port} do
    hosts = for n <- 1..6, do: host(n)
    singer = player("Singer")
    client = enter(port, singer)

    client = TestClient.send_packet(client, :client_quest_accept, Wire.quest_accept(@quest))
    {client, state} = TestClient.expect(client, :server_quest_state_change)
    assert Wire.quest_state(state) == {@quest, 1}

    # The six homes are what the client's list of random visits gives this player: each once, not their own.
    [list] = Housing.random_list(%{character_id: singer.character.id})

    assert Enum.sort(Enum.map(list.residences, & &1.id)) ==
             Enum.sort(Enum.map(hosts, & &1.owner_id))

    client =
      hosts
      |> Enum.with_index(1)
      |> Enum.reduce(client, fn {host, n}, client ->
        # Its owner is not in the world, and nobody has opened the home.
        refute Map.has_key?(WorldManager.list_sessions(), host.account_id)
        assert Housing.call_zone(host.rid, :summary) == {:error, :not_running}

        client = visit(client, host.name)
        microphone = microphone!(singer.character.id, host.rid)

        assert sent?(client, microphone),
               "home #{n}: the client was not sent the microphone, unit #{microphone}"

        client =
          client
          |> TestClient.clear()
          |> TestClient.send_packet(:client_entity_command, Wire.move(0, @beside))
          |> TestClient.send_packet(:client_activate_unit_cast, Wire.activate_unit(n, microphone))

        {client, update} = TestClient.expect(client, :server_quest_objective_update)
        assert {@quest, 0, mask} = Wire.objective_update(update)
        assert ones(mask) == n, "home #{n}: the client counts #{ones(mask)} homes"

        # Sung in, the home's microphone goes from the singer's view.
        {client, gone} = TestClient.expect(client, :server_entity_destroy)
        assert Wire.destroyed_unit(gone) == microphone
        assert Db.load(host.rid).decor == [], "home #{n} has decor its owner never placed"
        client
      end)

    {client, achieved} = TestClient.expect(client, :server_quest_state_change)
    assert Wire.quest_state(achieved) == {@quest, 2}

    # Out of housing, back beside the Coordinator, and the hand-in.
    client = game_command(TestClient.clear(client), 0x14)
    {client, @thayd} = change_world(client)
    client = client |> loaded() |> TestClient.clear()

    client = TestClient.send_packet(client, :client_quest_complete, Wire.quest_complete(@quest))
    {client, done} = TestClient.expect(client, :server_quest_state_change)
    assert Wire.quest_state(done) == {@quest, 3}

    WriteBehind.flush(singer.character.id)
    assert Map.get(Inventory.money(singer.character.id), @cold_cash, 0) == 25
    TestClient.close(client)
  end

  test "a visitor without the quest is not sent the microphone", %{port: port} do
    host = host(1)
    guest = player("Guest")
    client = port |> enter(guest) |> visit(host.name)

    # It stands there all the same, for a visitor who has the step open.
    microphone = microphone!(guest.character.id, host.rid)
    refute sent?(client, microphone), "a visitor without the quest was sent the microphone"

    # Nor by the view that follows a move.
    client =
      client
      |> TestClient.clear()
      |> TestClient.send_packet(:client_entity_command, Wire.move(0, @beside))

    {client, _} = TestClient.collect(client, 2_500)

    refute sent?(client, microphone),
           "a visitor without the quest was sent the microphone after a move"

    TestClient.close(client)
  end

  # -- the homes and the players -----------------------------------------------------------------

  defp host(n) do
    %{character: character, account: account} = player("Host#{n}x")
    {:ok, residence} = Housing.ensure_residence(character)
    %{name: character.name, owner_id: character.id, account_id: account.id, rid: residence.id}
  end

  defp player(prefix) do
    email = "carol#{System.unique_integer([:positive])}@test.com"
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
        name: "#{prefix}#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 15,
        faction_id: 167,
        world_id: @thayd,
        world_zone_id: 4408,
        location_x: x,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  # -- the client --------------------------------------------------------------------------------

  # Entering the world, as the client does. A connection the server drops while the zone of the test before winds
  # down is made again, once (as in `supermall_offer_refusal_session_test.exs`).
  defp enter(port, p, tries \\ 2) do
    enter_once(port, p)
  rescue
    error in ExUnit.AssertionError ->
      if tries > 1 and error.message =~ "closed" do
        IO.puts("caroling session: the server closed the connection at login, second login made")
        Process.sleep(1_500)
        enter(port, p, tries - 1)
      else
        reraise error, __STACKTRACE__
      end
  end

  defp enter_once(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command, :server_item_add])
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client |> loaded() |> TestClient.clear()
  end

  # The world is loaded: everything sent since the player went in stays in the inbox.
  defp loaded(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    {client, _} = TestClient.collect(client, 1_500)
    client
  end

  # ClientHousingVisit by the owner's name.
  defp visit(client, name) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(0, 64)
      |> PacketWriter.write_bits(0, 14)
      |> PacketWriter.write_bits(0, 64)
      |> PacketWriter.write_wide_string(name)
      |> PacketWriter.write_bits(0, 14)
      |> PacketWriter.write_bits(0, 64)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    client =
      client |> TestClient.clear() |> TestClient.send_packet(:client_housing_visit, payload)

    {client, @house} = change_world(client)
    loaded(client)
  end

  defp game_command(client, command) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(command, 32)
      |> PacketWriter.write_bits(0, 4)
      |> PacketWriter.write_bits(0, 4)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_game_command, payload)
  end

  defp change_world(client) do
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    {client, Bitwise.band(low + high * 256, 0x7FFF)}
  end

  defp sent?(client, unit),
    do:
      Enum.any?(client.inbox, &match?({:server_entity_create, <<^unit::little-32, _::bits>>}, &1))

  # The unit of the home `character_id` is in, which must be residence `rid`.
  defp microphone!(character_id, rid) do
    {world_id, instance_id} =
      Enum.find_value(Instances.list(), fn i ->
        if Map.has_key?(i.occupants, character_id), do: i.key
      end)

    housing = :sys.get_state(Instance.via_tuple(world_id, instance_id)).housing
    assert housing.residence.id == rid
    Map.get(housing, :microphone) || flunk("no microphone stands in residence #{rid}")
  end

  defp ones(mask), do: mask |> Integer.digits(2) |> Enum.sum()
end
