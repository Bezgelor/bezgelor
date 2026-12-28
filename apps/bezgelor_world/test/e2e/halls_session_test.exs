defmodule BezgelorWorld.E2E.HallsSessionTest do
  @moduledoc """
  Halls of the Bloodsworn end to end with two headless clients (every packet they
  receive is checked by the real client's parser). A GM starts a 1v1 with
  `!matching force 99 <name>`: the two players are put on opposite teams (Red,
  Blue), loaded into one fresh instance of the map and told their team and the
  match state (preparation, then in progress). Public events 877 and 876 start.

  Round 1: the Red player stands on the Center Control Point (the server places
  the player, as the headless client does not run) until Red has 1000 victory
  points. Both clients are told the round winner (the LuaEvent
  PVP_BG_HALLS_ROUND_WINNER and the owner of the round objective), a truce
  follows and then the **sides swap**: both clients are sent to the map again,
  Red to the other end of the hall, and round 2 begins. Red wins round 2 as well,
  the scoreboard opens (PublicEventEnd), then the finder announces Red the winner
  and pays Prestige (100 + 10 for each point captured; 40 to the loser).

  The fast rules (`:pvp_hold`) make a round take a few seconds.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Matching.Manager
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  @position {4150.8, -724.1, -5382.8}
  @halls 3449
  @map 99
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]
  @center {-1136.4, -905.0, 952.5}
  @script BezgelorWorld.Scripts.HallsOfTheBloodsworn

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_halls_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_halls_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_halls_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    Application.put_env(:bezgelor_world, :pvp_prep_ms, 600)
    Application.put_env(:bezgelor_world, :pvp_wave_ms, 700)

    Application.put_env(:bezgelor_world, :pvp_hold,
      point_rate: 600,
      round_end_ms: 800,
      between_prep_ms: 1_500
    )

    on_exit(fn ->
      for k <- [:gm_commands_for_all, :pvp_prep_ms, :pvp_wave_ms, :pvp_hold],
          do: Application.delete_env(:bezgelor_world, k)

      :sys.replace_state(Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, players: for({n, i} <- Enum.with_index(["Alpha", "Beta"]), do: player(n, i))}
  end

  defp player(prefix, i) do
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

    suffix =
      System.unique_integer([:positive])
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 20,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x + i * 4.0,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle(@unchecked)
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = loaded(client)
    %{client | inbox: Enum.reject(client.inbox, fn {op, _} -> op == :server_change_world end)}
  end

  defp loaded(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 300)
    client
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

  defp change_world(client) do
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    {client, Bitwise.band(low + high * 256, 0x7FFF)}
  end

  defp eventually(fun, timeout \\ 10_000) do
    deadline = System.monotonic_time(:millisecond) + timeout

    Stream.repeatedly(fn ->
      case fun.() do
        v when v in [nil, false] ->
          Process.sleep(50)
          nil

        v ->
          v
      end
    end)
    |> Enum.find(fn v -> v != nil or System.monotonic_time(:millisecond) > deadline end)
  end

  defp hold(key) do
    %{id: id} = Instance.scripts(key, :list) |> Enum.find(&(&1.module == @script))
    {:ok, state} = Instance.scripts(key, {:state, id})
    state.hold
  end

  # The LuaEvent id: the first 14 bits of the payload.
  defp lua_id(<<b0, b1, _::binary>>), do: b0 + Bitwise.bsl(Bitwise.band(b1, 0x3F), 8)

  # Every LuaEvent id in a client's inbox so far.
  defp lua_ids(client), do: for({:server_quest_lua_event, data} <- client.inbox, do: lua_id(data))

  # Both teams in a GM match of the Halls: joined, loaded, entered, told their teams and the match states.
  defp start_match(ctx) do
    [pa, pb] = ctx.players
    a = enter(ctx.port, pa)
    b = enter(ctx.port, pb)
    cid_a = pa.character.id
    cid_b = pb.character.id

    a = chat(a, "!matching force #{@map} #{pb.character.name}")
    {a, <<joined::little-16>>} = TestClient.expect(a, :server_matching_match_joined, 30_000)
    assert Bitwise.band(joined, 0x3FFF) == @map
    {b, _} = TestClient.expect(b, :server_matching_match_joined, 30_000)

    {a, @halls} = change_world(a)
    {b, @halls} = change_world(b)
    a = loaded(a)
    b = loaded(b)

    {a, _} = TestClient.expect(a, :server_matching_match_entered, 30_000)
    {b, _} = TestClient.expect(b, :server_matching_match_entered, 30_000)

    {a, <<ta, _::binary>>} =
      TestClient.expect(a, :server_matching_match_pvp_state_initial, 30_000)

    {b, <<tb, _::binary>>} =
      TestClient.expect(b, :server_matching_match_pvp_state_initial, 30_000)

    assert Bitwise.band(ta, 3) == 0, "Alpha is Red"
    assert Bitwise.band(tb, 3) == 1, "Beta is Blue"

    {a, <<s1, _::binary>>} =
      TestClient.expect(a, :server_matching_match_pvp_state_updated, 30_000)

    assert Bitwise.band(s1, 7) == 1
    {b, _} = TestClient.expect(b, :server_matching_match_pvp_state_updated, 30_000)

    {a, <<s2, _::binary>>} =
      TestClient.expect(a, :server_matching_match_pvp_state_updated, 30_000)

    assert Bitwise.band(s2, 7) == 2
    {b, _} = TestClient.expect(b, :server_matching_match_pvp_state_updated, 30_000)

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @halls))
    {a, b, instance, cid_a, cid_b}
  end

  test "a GM 1v1: the two public events, round 1 for Red, the sides swap, round 2 for Red, the result and the reward",
       ctx do
    {a, b, instance, cid_a, cid_b} = start_match(ctx)
    key = instance.key
    guid_a = BezgelorCore.EntityId.player(cid_a)
    guid_b = BezgelorCore.EntityId.player(cid_b)

    assert {:match, _} = instance.owner
    assert %{state: :in_progress, teams: %{^cid_a => 0, ^cid_b => 1}} = Instance.pvp_info(key)

    # Red at the north end (start A), Blue at the south end (start B)
    {:ok, ea} = Instance.get_entity(key, guid_a)
    {:ok, eb} = Instance.get_entity(key, guid_b)
    assert elem(ea.position, 2) > 1_250, "Red starts at the north end: #{inspect(ea.position)}"
    assert elem(eb.position, 2) < 650, "Blue starts at the south end: #{inspect(eb.position)}"

    # Public events 877 (Hold the Line) and 876 (its sub event) took both players.
    {a, _} = TestClient.expect(a, :server_public_event_start, 30_000)
    {b, _} = TestClient.expect(b, :server_public_event_start, 30_000)
    events = Instance.scripts(key, :public_events)
    assert %{877 => %{members: 2}, 876 => %{members: 2}} = events
    assert eventually(fn -> hold(key).phase == :fight end), "round 1 did not begin"
    assert 75 in lua_ids(a), "PrepPhase reached the tracker"

    # Round 1: Alpha takes the Center Control Point and holds it.
    Instance.player_moved(key, guid_a, @center, {0.0, 0.0, 0.0})

    assert eventually(fn -> Enum.any?(hold(key).rounds, &match?({1, 0}, &1)) end),
           "round 1 not won"

    # Both clients hear it: PVP_BG_HALLS_ROUND_WINNER (106) and the system line "The Red Team has won the round!".
    {a, _} = TestClient.collect(a, 1_000)
    {b, _} = TestClient.collect(b, 300)
    assert 106 in lua_ids(a) and 106 in lua_ids(b)
    assert :server_chat in Enum.map(a.inbox, &elem(&1, 0))

    assert eventually(fn ->
             Enum.find(
               Instance.scripts(key, :public_events)[876].objective_states,
               &(&1.id == 5173)
             ).owner == 6
           end)

    # The sides swap: both are sent to the map again (a teleport within an instance reloads it).
    {a, @halls} = change_world(a)
    {b, @halls} = change_world(b)
    a = loaded(a)
    b = loaded(b)

    assert eventually(fn -> hold(key).round == 2 and hold(key).phase == :fight end),
           "round 2 did not begin"

    guid_a = BezgelorCore.EntityId.player(cid_a)
    guid_b = BezgelorCore.EntityId.player(cid_b)
    {:ok, ea} = Instance.get_entity(key, guid_a)
    {:ok, eb} = Instance.get_entity(key, guid_b)
    assert elem(ea.position, 2) < 650, "Red is now at the south end: #{inspect(ea.position)}"
    assert elem(eb.position, 2) > 1_250, "Blue is now at the north end: #{inspect(eb.position)}"
    assert hold(key).wins == %{0 => 1, 1 => 0}
    refute Instance.pvp_info(key).truce

    # Round 2: Red takes the Center again.
    Instance.player_moved(key, guid_a, @center, {0.0, 0.0, 0.0})
    assert eventually(fn -> hold(key).winner == 0 end), "Red did not win the match"

    # The scoreboard comes first, then the result.
    {a, _} = TestClient.expect(a, :server_matching_match_finished, 30_000)
    ops = Enum.map(a.inbox, &elem(&1, 0))

    assert Enum.find_index(ops, &(&1 == :server_public_event_end)) <
             Enum.find_index(ops, &(&1 == :server_matching_match_pvp_finished))

    {a, <<w, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_finished, 30_000)
    assert Bitwise.band(w, 3) == 0
    assert Bitwise.band(Bitwise.bsr(w, 2), 7) == 0
    {b, <<wb, _::binary>>} = TestClient.expect(b, :server_matching_match_pvp_finished, 30_000)
    assert Bitwise.band(wb, 3) == 0

    # Prestige: 100 for a win + 10 for each of Alpha's two captures; 40 for the loser.
    prestige = fn cid -> get_in(BezgelorWorld.Quest.MemoryStore.dump(cid), [:currency, 5]) end
    assert eventually(fn -> prestige.(cid_a) end) == 120
    assert eventually(fn -> prestige.(cid_b) end) == 40
    assert Instance.pvp_info(key).stats[cid_a].objectives == 2

    a = TestClient.send_packet(a, :client_matching_match_leave, <<>>)
    {a, _} = TestClient.expect(a, :server_matching_match_left, 30_000)
    {a, 426} = change_world(a)
    b = TestClient.send_packet(b, :client_matching_match_leave, <<>>)
    {b, _} = TestClient.expect(b, :server_matching_match_left, 30_000)
    {b, 426} = change_world(b)
    _ = Manager.sync()
    assert Manager.snapshot().matches == []

    Enum.each([a, b], &TestClient.close/1)
  end
end
