defmodule BezgelorApi.Handoff.TwoNodeTest do
  @moduledoc """
  Live and a test world as two nodes with two databases (docs/design/test-world.md), driven by
  the headless client through the real packets:

    * **live** is this test node: its database is the test sandbox, and it runs the login
      server (STS), the realm server, a world listener and the private handoff listener.
    * **the test world** is a second BEAM (`:peer`) with its own database, wiped and seeded at
      the start exactly as `bezgelor-instance wipe` does (drop, create, migrate,
      `BezgelorDb.Release.seed/0`), `REALM_ID=2`, `INSTANCE_NAME=testing`, no login servers, and
      `HANDOFF_URL` pointing at live's handoff listener. Its world port opens only through the
      handoff gate.

  The player logs in on live, picks the test realm on live's Change Realm, enters the test
  world, picks live on the test world's Change Realm and is back on live, and once more to the
  test world. The failure cases: a banned account (at the door, and later by the sweep), an
  expired or reused key, the test world out of step (live keeps working, the realm shows
  offline), a wrong secret, and live's handoff listener down.

  Tagged `:two_node`: it starts a second node (about a minute and up to 2 GB more).
  """
  use ExUnit.Case, async: false

  import Ecto.Query

  alias BezgelorAuth.Test.StsClient
  alias BezgelorCrypto.PacketCrypt
  alias BezgelorDb.{Accounts, Realms, Repo}
  alias BezgelorProtocol.{ClientPackets, Framing, Opcode, PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.Handoff.Gate
  alias BezgelorWorld.TestClient

  @moduletag :database
  @moduletag :two_node
  @moduletag timeout: 900_000

  @secret "two-node-handoff-secret-" <> String.duplicate("x", 16)
  @test_realm 2
  @test_realm_name "Bezgelor - Testing"
  @password "hunter22hunter"
  @handoff_ref BezgelorApi.Handoff.TwoNodeListener

  # --- The two nodes ---------------------------------------------------------------------------

  setup_all do
    # Live's database: one sandbox owner for the module, shared with the listeners' processes.
    owner =
      Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true, ownership_timeout: :infinity)

    saved =
      for {app, key} <- saved_keys(), into: %{}, do: {{app, key}, Application.fetch_env(app, key)}

    # Live: the login server, the realm server and a world listener on free ports.
    {sts_ref, sts_port} = StsClient.start_listener()

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :realm],
        name: :two_node_realm
      )

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :two_node_live_world
      )

    live_world_port = TcpListener.get_port(:two_node_live_world)
    Application.put_env(:bezgelor_world, :port, live_world_port)
    Application.put_env(:bezgelor_world, :public_address, "127.0.0.1")

    # Live's realm row says where its world is (what `hello` and `return` hand out).
    live_id = BezgelorCore.Realm.id()
    live_row = Realms.get_realm(live_id)

    {:ok, _} =
      Realms.upsert_realm(live_id, %{
        name: live_row.name,
        address: "127.0.0.1",
        port: live_world_port,
        type: :pve,
        online: true
      })

    # Live's handoff listener, trusting realm 2.
    Application.put_env(:bezgelor_protocol, :handoff, secret: @secret, realms: [@test_realm])
    {:ok, _} = BezgelorApi.Handoff.Replay.start_link()
    handoff_port = start_handoff_listener(0)

    # The test world's row in live's realm list (`BezgelorDb.Release.put_realm/2` on a server).
    test_world_port = free_port()

    # Gated, as the entry gate fails closed (review 2, P2): `new_player/0` holds PTR Tester.
    ExUnit.CaptureIO.capture_io(fn -> BezgelorDb.Authorization.Sync.run() end)

    {:ok, _} =
      Realms.upsert_realm(@test_realm, %{
        name: @test_realm_name,
        address: "127.0.0.1",
        port: test_world_port,
        type: :pve,
        online: true,
        required_permission: "testing.enter"
      })

    peer = start_test_world(handoff_port, test_world_port)

    on_exit(fn ->
      # The test world is linked to the module's process and may already be gone.
      try do
        :peer.stop(peer)
      catch
        :exit, _ -> :ok
      end

      if pid = Process.whereis(BezgelorApi.Handoff.Replay), do: GenServer.stop(pid)
      :ranch.stop_listener(sts_ref)
      TcpListener.stop(:two_node_realm)
      TcpListener.stop(:two_node_live_world)
      Plug.Cowboy.shutdown(@handoff_ref)

      for {{app, key}, value} <- saved do
        case value do
          {:ok, v} -> Application.put_env(app, key, v)
          :error -> Application.delete_env(app, key)
        end
      end

      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end)

    {:ok,
     peer: peer,
     sts_port: sts_port,
     realm_port: TcpListener.get_port(:two_node_realm),
     live_world_port: live_world_port,
     live_id: live_id,
     handoff_port: handoff_port,
     test_world_port: test_world_port}
  end

  defp saved_keys do
    [{:bezgelor_world, :port}, {:bezgelor_world, :public_address}, {:bezgelor_protocol, :handoff}]
  end

  defp start_handoff_listener(port) do
    {:ok, _} =
      Plug.Cowboy.http(BezgelorApi.Handoff.Router, [],
        ip: {127, 0, 0, 1},
        port: port,
        ref: @handoff_ref
      )

    :ranch.get_port(@handoff_ref)
  end

  defp free_port do
    {:ok, socket} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(socket)
    :gen_tcp.close(socket)
    port
  end

  # A second node with this build, the test world's settings and its own fresh database.
  defp start_test_world(handoff_port, world_port) do
    {:ok, peer, _node} = :peer.start_link(%{connection: :standard_io, wait_boot: 60_000})
    call = fn m, f, a -> :peer.call(peer, m, f, a, 300_000) end

    true = call.(:code, :add_pathsa, [:code.get_path()]) == :ok
    {:ok, _} = call.(:application, :ensure_all_started, [:elixir])
    {:ok, _} = call.(:application, :ensure_all_started, [:logger])
    :ok = call.(Logger, :configure, [[level: :warning]])

    # This node's configuration, then the test world's own settings over it.
    skip = [:kernel, :stdlib, :elixir, :logger, :ex_unit, :mix, :iex, :compiler]

    for {app, _, _} <- Application.loaded_applications(), app not in skip do
      :ok =
        call.(Application, :put_all_env, [
          [{app, Application.get_all_env(app)}],
          [persistent: true]
        ])
    end

    repo = Application.get_env(:bezgelor_db, BezgelorDb.Repo)
    database = repo[:database] <> "_testworld"

    overrides = [
      bezgelor_db: [
        {BezgelorDb.Repo,
         repo
         |> Keyword.merge(database: database, pool: DBConnection.ConnectionPool, pool_size: 5)}
      ],
      bezgelor_realm: [realm_id: @test_realm, realm_name: "Bezgelor"],
      bezgelor_world: [
        instance: [name: "testing", default_roles: "Tester"],
        start_server: true,
        host: "127.0.0.1",
        port: world_port,
        public_address: "127.0.0.1",
        start_realm_monitor: false,
        initialize_zones: false
      ],
      bezgelor_api: [start_server: false],
      bezgelor_protocol: [handoff: [secret: @secret, url: "http://127.0.0.1:#{handoff_port}"]]
    ]

    :ok = call.(Application, :put_all_env, [overrides, [persistent: true]])

    # The wipe and reseed (bezgelor-instance wipe): drop, create, migrate, seed.
    {:ok, _} = call.(:application, :ensure_all_started, [:ecto_sql])
    {:ok, _} = call.(:application, :ensure_all_started, [:postgrex])
    config = call.(Application, :get_env, [:bezgelor_db, BezgelorDb.Repo])
    _ = call.(Ecto.Adapters.Postgres, :storage_down, [config])
    :ok = call.(Ecto.Adapters.Postgres, :storage_up, [config])
    :ok = call.(BezgelorDb.Release, :migrate, [])
    :ok = call.(BezgelorDb.Release, :seed, [])

    {:ok, _} = call.(:application, :ensure_all_started, [:bezgelor_world])
    wait_until(fn -> call.(Gate, :status, []) == :open end, 60_000)
    peer
  end

  defp on_test_world(ctx, m, f, a), do: :peer.call(ctx.peer, m, f, a, 60_000)

  defp wait_until(fun, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait(fun, deadline)
  end

  defp do_wait(fun, deadline) do
    cond do
      fun.() ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("condition not met in time")

      true ->
        Process.sleep(100)
        do_wait(fun, deadline)
    end
  end

  # Every test starts with both sides in step, the gate open and no entries counted: all of them come from one address,
  # and the test world takes five of an address in ten seconds (`handoff_flood_test.exs` tests that limit).
  setup ctx do
    Application.put_env(:bezgelor_protocol, :handoff, secret: @secret, realms: [@test_realm])

    on_test_world(ctx, Application, :put_env, [
      :bezgelor_protocol,
      :handoff,
      [secret: @secret, url: "http://127.0.0.1:#{ctx.handoff_port}"]
    ])

    :ok = on_test_world(ctx, BezgelorProtocol.Handoff.Entry, :reset_limits, [])
    :ok = on_test_world(ctx, Gate, :check, [])
    assert on_test_world(ctx, Gate, :status, []) == :open
    {:ok, _} = Realms.set_online(Realms.get_realm(@test_realm), true)
    :ok
  end

  # --- The player's side: login, realm list, realm select ---------------------------------------

  # A live account; `permitted: true` (the default) gives it PTR Tester for the test world.
  defp new_player(permitted \\ true) do
    email = "crossing#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, @password)

    if permitted do
      role = BezgelorDb.Authorization.get_role_by_name("PTR Tester")
      {:ok, _} = BezgelorDb.Authorization.assign_role(account, role, nil, realm_id: @test_realm)
    end

    account
  end

  # STS login and the realm server, as the client does: live's world port and a session key.
  defp log_in(ctx, account) do
    sts = StsClient.connect(ctx.sts_port)
    {sts, 200, _} = StsClient.srp_login(sts, account.email, @password)
    {sts, 200, _} = StsClient.request(sts, "/Auth/LoginFinish", "<Request></Request>\n")
    {sts, 200, reply} = StsClient.request(sts, "/Auth/RequestGameToken", "<Request></Request>\n")
    StsClient.close(sts)
    [_, guid] = Regex.run(~r/<Token>([0-9a-f-]{36})<\/Token>/, reply)
    token = guid |> String.split("-") |> guid_to_raw()

    {:ok, socket} = :gen_tcp.connect(~c"localhost", ctx.realm_port, [:binary, active: false])
    {:ok, <<_::little-32, _hello::binary>>} = :gen_tcp.recv(socket, 0, 5_000)
    auth = ClientPackets.client_hello_auth(email: account.email, game_token: token)

    :ok =
      :gen_tcp.send(
        socket,
        Framing.frame_packet(Opcode.to_integer(:client_hello_auth_realm), auth)
      )

    assert {:server_auth_accepted, _} = recv_realm(socket)
    assert {:server_realm_messages, _} = recv_realm(socket)
    assert {:server_realm_info, info} = recv_realm(socket)
    :gen_tcp.close(socket)

    {:ok, _address, r} = PacketReader.read_uint32(PacketReader.new(info))
    {:ok, port, r} = PacketReader.read_uint16(r)
    {:ok, key, r} = PacketReader.read_bytes(r, 16)
    {:ok, account_id, _} = PacketReader.read_uint32(r)
    assert account_id == account.id
    assert port == ctx.live_world_port
    key
  end

  # A world connection at character select (the character list answered).
  defp enter_world(port, account, key) do
    port
    |> TestClient.connect()
    |> TestClient.hello_realm(account.id, key, account.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  # The world refuses the key: no character list.
  defp refused_at_world?(port, account, key) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.hello_realm(account.id, key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)

    # A refused ClientHelloRealm is not answered and the world closes the connection, as for any
    # bad key: no character list ever comes.
    try do
      {client, packets} = TestClient.collect(client, 6_000)
      TestClient.close(client)
      not Enum.any?(packets, &match?({:server_character_list, _}, &1))
    rescue
      # The connection closed.
      ExUnit.AssertionError -> true
    end
  end

  # Change Realm: the list, then the pick. Returns the client and ServerNewRealm's key and port.
  defp change_realm(client, realm_id) do
    {client, _list} =
      client
      |> TestClient.send_packet(:client_realm_list, <<>>)
      |> TestClient.expect(:server_realm_list)

    select = PacketWriter.new() |> PacketWriter.write_uint32(realm_id) |> PacketWriter.to_binary()

    {client, payload} =
      client
      |> TestClient.send_packet(:client_realm_select, select)
      |> TestClient.expect(:server_new_realm)

    {:ok, _unused, r} = PacketReader.read_uint32(PacketReader.new(payload))
    {:ok, key, r} = PacketReader.read_bytes(r, 16)
    {:ok, address, r} = PacketReader.read_uint32(r)
    {:ok, port, _} = PacketReader.read_uint16(r)
    assert address == Realms.ip_to_uint32("127.0.0.1")
    {client, key, port}
  end

  # A pick that the world ignores (no ServerNewRealm).
  defp change_realm_ignored?(client, realm_id) do
    {client, _list} =
      client
      |> TestClient.send_packet(:client_realm_list, <<>>)
      |> TestClient.expect(:server_realm_list)

    select = PacketWriter.new() |> PacketWriter.write_uint32(realm_id) |> PacketWriter.to_binary()

    {_client, packets} =
      client |> TestClient.send_packet(:client_realm_select, select) |> TestClient.collect(1_500)

    not Enum.any?(packets, fn {op, _} -> op == :server_new_realm end)
  end

  # Whatever is still on the wire is read away; true once the server has closed.
  defp closed?(client, tries \\ 200) do
    case :gen_tcp.recv(client.socket, 0, 100) do
      {:error, :closed} -> true
      _ when tries > 0 -> closed?(client, tries - 1)
      _ -> false
    end
  end

  defp test_world_account(ctx, id), do: on_test_world(ctx, Accounts, :get_by_id, [id])

  # --- Tests -------------------------------------------------------------------------------

  test "one login: live -> test world -> live -> test world from character select", ctx do
    account = new_player()
    key = log_in(ctx, account)

    # On live, Change Realm and pick the test world.
    live = enter_world(ctx.live_world_port, account, key)
    {live, test_key, port} = change_realm(live, @test_realm)
    assert port == ctx.test_world_port
    TestClient.close(live)

    # The test world takes live's key: the account is copied with live's id, no password.
    test_world = enter_world(ctx.test_world_port, account, test_key)
    copy = test_world_account(ctx, account.id)
    assert copy.email == account.email
    assert copy.salt == "handoff:no-password" and copy.verifier == "handoff:no-password"
    # Live spent the key: it does not enter live's own world.
    assert Repo.reload!(account).session_key == nil

    # The test world lists live (its row came from hello), and picking it goes back to live.
    live_row = on_test_world(ctx, Realms, :get_realm, [ctx.live_id])
    assert live_row.port == ctx.live_world_port
    {test_world, back_key, port} = change_realm(test_world, ctx.live_id)
    assert port == ctx.live_world_port
    TestClient.close(test_world)

    live = enter_world(ctx.live_world_port, account, back_key)

    # And across once more: the copy is brought up to date, not duplicated.
    {live, again_key, _port} = change_realm(live, @test_realm)
    TestClient.close(live)
    test_world = enter_world(ctx.test_world_port, account, again_key)
    TestClient.close(test_world)
    assert test_world_account(ctx, account.id).email == account.email

    # Nothing of the test world reached live: no second account, no characters, no realm rows.
    assert Accounts.get_by_email(account.email).id == account.id
    assert BezgelorDb.Characters.list_characters(account.id, @test_realm) == []
  end

  test "a banned account is turned away at the test world, and a ban there disconnects within the sweep",
       ctx do
    banned = new_player()
    key = log_in(ctx, banned)
    live = enter_world(ctx.live_world_port, banned, key)
    {:ok, _} = Accounts.create_suspension(banned, "test", nil)

    # A ban closes live's connection at character select too, so there is no switch left to pick...
    assert closed?(live)
    TestClient.close(live)

    # ...and the test world's door refuses a live key of a banned account (a direct connect).
    {:ok, raw} = Accounts.issue_session_key(banned)
    assert refused_at_world?(ctx.test_world_port, banned, raw)
    assert test_world_account(ctx, banned.id) == nil

    # A player already on the test world, banned on live afterwards: the sweep disconnects them.
    player = new_player()
    live = enter_world(ctx.live_world_port, player, log_in(ctx, player))
    {live, test_key, _} = change_realm(live, @test_realm)
    TestClient.close(live)
    test_world = enter_world(ctx.test_world_port, player, test_key)

    # (In the world: a session the sweep sees, held by a stand-in process on the test world.)
    stand_in = on_test_world(ctx, :erlang, :spawn, [:timer, :sleep, [60_000]])

    :ok =
      on_test_world(ctx, BezgelorWorld.WorldManager, :register_session, [
        player.id,
        1,
        "Stand",
        stand_in
      ])

    {:ok, _} = Accounts.create_suspension(player, "test", 2)
    :ok = on_test_world(ctx, Gate, :sweep, [])
    {:messages, messages} = on_test_world(ctx, :erlang, :process_info, [stand_in, :messages])
    assert {:disconnect, "Your account has been suspended"} in messages
    on_test_world(ctx, BezgelorWorld.WorldManager, :unregister_session, [player.id])
    TestClient.close(test_world)
  end

  test "a gated test world: without the PTR Tester role no entry (nor a direct connect); with it in; losing it revokes",
       ctx do
    role = BezgelorDb.Authorization.get_role_by_name("PTR Tester")

    try do
      # Without the role: live's Change Realm does not send the player there.
      plain = new_player(false)
      live = enter_world(ctx.live_world_port, plain, log_in(ctx, plain))
      assert change_realm_ignored?(live, @test_realm)
      TestClient.close(live)

      # A modified client presenting its live login key at the test world's port directly:
      # live's redeem refuses it and nothing is copied to the test world.
      direct = new_player(false)
      assert refused_at_world?(ctx.test_world_port, direct, log_in(ctx, direct))
      assert test_world_account(ctx, direct.id) == nil

      # With the role, assigned for the test world's realm only: in, as before.
      tester = new_player(false)
      {:ok, _} = BezgelorDb.Authorization.assign_role(tester, role, nil, realm_id: @test_realm)
      live = enter_world(ctx.live_world_port, tester, log_in(ctx, tester))
      {live, test_key, port} = change_realm(live, @test_realm)
      assert port == ctx.test_world_port
      TestClient.close(live)
      test_world = enter_world(ctx.test_world_port, tester, test_key)

      # The role taken away while the player is there: the sweep disconnects them and the key
      # they entered with no longer opens the test world.
      stand_in = on_test_world(ctx, :erlang, :spawn, [:timer, :sleep, [60_000]])

      :ok =
        on_test_world(ctx, BezgelorWorld.WorldManager, :register_session, [
          tester.id,
          1,
          "Stand",
          stand_in
        ])

      {:ok, _} = BezgelorDb.Authorization.remove_role(tester, role)
      :ok = on_test_world(ctx, Gate, :sweep, [])
      {:messages, messages} = on_test_world(ctx, :erlang, :process_info, [stand_in, :messages])
      assert {:disconnect, "Your account may no longer enter this realm"} in messages
      on_test_world(ctx, BezgelorWorld.WorldManager, :unregister_session, [tester.id])
      TestClient.close(test_world)
      assert refused_at_world?(ctx.test_world_port, tester, test_key)

      # And at the next login it is not offered or admitted any more.
      live = enter_world(ctx.live_world_port, tester, log_in(ctx, tester))
      assert change_realm_ignored?(live, @test_realm)
      TestClient.close(live)
      assert refused_at_world?(ctx.test_world_port, tester, log_in(ctx, tester))
    after
      :ok
    end
  end

  test "an expired or already spent key does not open either world", ctx do
    account = new_player()
    live = enter_world(ctx.live_world_port, account, log_in(ctx, account))
    {live, test_key, _} = change_realm(live, @test_realm)
    TestClient.close(live)

    # Older than the 30-minute session lifetime: the test world refuses it and copies nothing.
    Repo.update_all(
      from(a in BezgelorDb.Schema.Account, where: a.id == ^account.id),
      set: [
        session_key_created_at:
          DateTime.utc_now() |> DateTime.add(-31 * 60) |> DateTime.truncate(:second)
      ]
    )

    assert refused_at_world?(ctx.test_world_port, account, test_key)
    assert test_world_account(ctx, account.id) == nil

    # A key the test world spent cannot enter live's own world.
    other = new_player()
    live = enter_world(ctx.live_world_port, other, log_in(ctx, other))
    {live, test_key, _} = change_realm(live, @test_realm)
    TestClient.close(live)
    TestClient.close(enter_world(ctx.test_world_port, other, test_key))
    assert refused_at_world?(ctx.live_world_port, other, test_key)
  end

  test "test world out of step or down: its port closes, live lists it offline and keeps working",
       ctx do
    # Live moves to a contract this test build does not speak.
    Application.put_env(:bezgelor_protocol, :handoff,
      secret: @secret,
      realms: [@test_realm],
      versions: [2]
    )

    :ok = on_test_world(ctx, Gate, :check, [])
    assert {:closed, {:version, 1, [2]}} = on_test_world(ctx, Gate, :status, [])
    assert {:error, :econnrefused} = :gen_tcp.connect(~c"127.0.0.1", ctx.test_world_port, [])

    # Live's realm monitor probes the port and lists the test world offline.
    start_supervised!(
      {BezgelorWorld.RealmMonitor, check_interval: 3_600_000, connect_timeout: 1_000}
    )

    BezgelorWorld.RealmMonitor.check_realms()
    wait_until(fn -> Realms.get_realm(@test_realm).online == false end, 5_000)

    # Live is unaffected: login, character select, and a pick of the offline realm is ignored.
    account = new_player()
    live = enter_world(ctx.live_world_port, account, log_in(ctx, account))
    assert change_realm_ignored?(live, @test_realm)

    {live, _} =
      live
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)

    TestClient.close(live)

    # Back in step: the port opens again and the monitor lists it online.
    Application.put_env(:bezgelor_protocol, :handoff, secret: @secret, realms: [@test_realm])
    :ok = on_test_world(ctx, Gate, :check, [])
    assert on_test_world(ctx, Gate, :status, []) == :open
    BezgelorWorld.RealmMonitor.check_realms()
    wait_until(fn -> Realms.get_realm(@test_realm).online end, 5_000)
  end

  test "a wrong secret keeps the test world's port closed", ctx do
    on_test_world(ctx, Application, :put_env, [
      :bezgelor_protocol,
      :handoff,
      [secret: String.duplicate("w", 40), url: "http://127.0.0.1:#{ctx.handoff_port}"]
    ])

    :ok = on_test_world(ctx, Gate, :check, [])
    assert {:closed, {:refused, 401}} = on_test_world(ctx, Gate, :status, [])
    assert {:error, :econnrefused} = :gen_tcp.connect(~c"127.0.0.1", ctx.test_world_port, [])
  end

  test "live's handoff listener down: the test world turns new players away and keeps running",
       ctx do
    account = new_player()
    live = enter_world(ctx.live_world_port, account, log_in(ctx, account))
    {live, test_key, _} = change_realm(live, @test_realm)
    TestClient.close(live)

    :ok = Plug.Cowboy.shutdown(@handoff_ref)

    try do
      assert refused_at_world?(ctx.test_world_port, account, test_key)
      assert test_world_account(ctx, account.id) == nil

      # The gate keeps the port open (players already there are not thrown out).
      :ok = on_test_world(ctx, Gate, :check, [])
      assert on_test_world(ctx, Gate, :status, []) == :open
    after
      start_handoff_listener(ctx.handoff_port)
    end

    # Live itself never noticed: the same player logs in again and plays on live.
    TestClient.close(enter_world(ctx.live_world_port, account, log_in(ctx, account)))
  end

  # --- Helpers from the login tests ---------------------------------------------------------------

  defp guid_to_raw([p1, p2, p3, p4, p5]) do
    reverse = fn hex ->
      hex |> String.graphemes() |> Enum.chunk_every(2) |> Enum.reverse() |> Enum.join()
    end

    (reverse.(p1) <> reverse.(p2) <> reverse.(p3) <> p4 <> p5) |> Base.decode16!(case: :mixed)
  end

  defp recv_realm(socket) do
    case Process.get({:buffer, socket}, <<>>) do
      <<size::little-32, _::binary>> = buffer when byte_size(buffer) >= size ->
        <<frame::binary-size(size), rest::binary>> = buffer
        Process.put({:buffer, socket}, rest)
        <<_size::little-32, _opcode::little-16, payload::binary>> = frame
        <<_len::little-32, encrypted::binary>> = payload
        crypt = PacketCrypt.new(PacketCrypt.key_from_auth_build())
        {:ok, <<inner::little-16, inner_payload::binary>>} = PacketCrypt.decrypt(crypt, encrypted)
        {:ok, name} = Opcode.from_integer(inner)
        {name, inner_payload}

      buffer ->
        {:ok, data} = :gen_tcp.recv(socket, 0, 5_000)
        Process.put({:buffer, socket}, buffer <> data)
        recv_realm(socket)
    end
  end
end
