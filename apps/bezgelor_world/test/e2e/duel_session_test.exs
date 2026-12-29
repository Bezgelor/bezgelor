defmodule BezgelorWorld.E2E.DuelSessionTest do
  @moduledoc """
  Duels end to end with two headless clients (two accounts) in Northern Wilds:
  challenge, accept, countdown, fight to 1 HP, result (recorded in the
  database); a second duel forfeited by leaving the area; a challenge to a
  player who isn't there; the ignore-duel-requests setting. Every packet
  either client receives is checked by the real client's parser.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{BossWire, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag :database
  @moduletag timeout: 400_000

  @position {4150.8, -724.1, -5382.8}
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    port = 49_000 + :rand.uniform(999)

    {:ok, _} =
      TcpListener.start_link(
        port: port,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_duel_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_duel_listener) end)
    {:ok, port: port}
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    # Finished duels go to the database here.
    Application.put_env(:bezgelor_world, :duel_store, BezgelorWorld.Duel.DbStore)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :duel_store, BezgelorWorld.Duel.MemoryStore)
    end)

    {x, y, z} = @position
    {:ok, alpha: player("Alpha"), beta: player("Beta", {x + 2.0, y, z})}
  end

  defp player(prefix, {x, y, z} \\ @position) do
    # Random, not System.unique_integer: other test runs share the database,
    # and an equal email or name would wait on their sandbox transaction.
    uniq = :rand.uniform(1_000_000_000_000)
    email = "e2e-duel-#{uniq}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "Duel#{uniq}",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    suffix =
      uniq
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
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
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  defp guid(p), do: BezgelorCore.EntityId.player(p.character.id)

  defp challenge(a, b, target) do
    a = TestClient.send_packet(a, :client_entity_select, <<target::little-32>>)
    a = TestClient.send_packet(a, :client_duel_initate, <<>>)
    {a, b}
  end

  # ClientEntityCommand: SetPosition (command 2) to `position`.
  defp move(client, position) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1000)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_vector3(position)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_entity_command, payload)
  end

  test "challenge, accept, fight to 1 HP; then a forfeit by leaving the area", ctx do
    a = enter(ctx.port, ctx.alpha)
    b = enter(ctx.port, ctx.beta)
    alpha = guid(ctx.alpha)
    beta = guid(ctx.beta)
    zone = {426, 1}
    ids = <<alpha::little-32, beta::little-32>>

    # Alpha selects Beta and picks Duel (ClientDuelInitate).
    {a, b} = challenge(a, b, beta)
    {a, ^ids} = TestClient.expect(a, :server_duel_challenge)
    {b, ^ids} = TestClient.expect(b, :server_duel_challenge)

    # Beta accepts: the countdown (GameFormula 896, 5 s), then the fight.
    b = TestClient.send_packet(b, :client_duel_accept, <<>>)
    {a, ^ids} = TestClient.expect(a, :server_duel_countdown)
    {b, ^ids} = TestClient.expect(b, :server_duel_countdown)
    {a, ^ids} = TestClient.expect(a, :server_duel_start, 15_000)
    {b, ^ids} = TestClient.expect(b, :server_duel_start, 15_000)

    # Beta is nearly done; Alpha's punch (ClientCastDefaultAttack) would kill.
    :ok = Instance.update_entity(zone, beta, &%{&1 | health: 3})
    a = TestClient.send_packet(a, :client_entity_select, <<beta::little-32>>)

    # A player deflects one attack in twenty and loses no health to it: Alpha punches again after a deflect.
    a =
      BossWire.attack_until_hit(a, alpha, beta, 15_000, fn a, _n ->
        TestClient.send_packet(a, :client_cast_default_attack, <<1>>)
      end)

    {b, health} = TestClient.expect(b, :server_player_health_update, 15_000)
    assert <<^beta::little-32, 1::little-32, _::binary>> = health

    {b, <<^alpha::little-32, ^beta::little-32, 0>>} =
      TestClient.expect(b, :server_duel_result, 15_000)

    {a, <<^alpha::little-32, ^beta::little-32, 0>>} =
      TestClient.expect(a, :server_duel_result, 15_000)

    {:ok, entity} = Instance.get_entity(zone, beta)
    assert entity.health > 0

    assert [%{reason: "defeated", winner_id: winner, loser_id: loser}] =
             BezgelorDb.Duels.recent(5, ctx.alpha.character.id)

    assert winner == ctx.alpha.character.id and loser == ctx.beta.character.id

    # A second duel: Beta runs off and stays out (GameFormula 953, 10 s).
    a = TestClient.clear(a)
    b = TestClient.clear(b)
    {a, b} = challenge(a, b, beta)
    {b, _} = TestClient.expect(b, :server_duel_challenge)
    b = TestClient.send_packet(b, :client_duel_accept, <<>>)
    {a, _} = TestClient.expect(a, :server_duel_start, 15_000)
    {b, _} = TestClient.expect(b, :server_duel_start, 15_000)

    {x, y, z} = @position
    b = move(b, {x + 90.0, y, z})
    {b, <<>>} = TestClient.expect(b, :server_duel_left_area, 10_000)

    {b, <<^alpha::little-32, ^beta::little-32, 1>>} =
      TestClient.expect(b, :server_duel_result, 20_000)

    {a, <<^alpha::little-32, ^beta::little-32, 1>>} =
      TestClient.expect(a, :server_duel_result, 20_000)

    assert %{wins: 2, losses: 0} = BezgelorDb.Duels.record_for(ctx.alpha.character.id)

    TestClient.close(a)
    TestClient.close(b)
  end

  test "refusals over the wire: a player who isn't here, and ignored duel requests", ctx do
    a = enter(ctx.port, ctx.alpha)
    b = enter(ctx.port, ctx.beta)
    beta = guid(ctx.beta)

    # A player who isn't in this zone (offline, or elsewhere): Invalid duel target (12).
    {a, b} = challenge(a, b, BezgelorCore.EntityId.player(999_999))
    {a, <<12>>} = TestClient.expect(a, :server_duel_failure)

    # Beta ticks "Ignore Duel Requests" (ClientSetIgnoreDuelRequests): saved, confirmed.
    b = TestClient.send_packet(b, :client_set_ignore_duel_requests, <<1>>)
    {b, <<8, 0, 0, 0>>} = TestClient.expect(b, :server_character_flags_updated)
    assert Characters.get_character(ctx.beta.character.id).flags == 8

    # Alpha's challenge is refused (15), and Beta never sees it.
    Process.sleep(200)
    {a, b} = challenge(a, b, beta)
    {a, <<15>>} = TestClient.expect(a, :server_duel_failure)
    {b, packets} = TestClient.collect(b, 500)
    refute Enum.any?(packets, fn {op, _} -> op == :server_duel_challenge end)

    TestClient.close(a)
    TestClient.close(b)
  end
end
