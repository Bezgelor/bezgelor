defmodule BezgelorWorld.E2E.UnreadCharacterSessionTest do
  @moduledoc """
  A player enters the world over the wire while the database is away: at login the zone cannot read their quests and
  paths, after a teleport their own connection cannot. They are not let in: the connection ends, the zone goes on, and
  the next login has everything that was saved. One who leaves meanwhile is offline, and the place they stood at is saved
  once the database is back.
  """
  use BezgelorDb.DataCase

  import Ecto.Query, only: [from: 2]

  alias BezgelorCore.EntityId
  alias BezgelorDb.{CharacterBuffs, Quests, Repo, WriteBehind}
  alias BezgelorDb.Schema.Character
  alias BezgelorProtocol.{PacketWriter, PositionSave, TcpListener, Teleport}
  alias BezgelorWorld.{AwayDatabase, GroupRun, Services, TestClient, WorldManager}
  alias BezgelorWorld.Path.DbStore, as: PathStore
  alias BezgelorWorld.Quest.DbStore
  alias BezgelorWorld.Zone.Instance

  @moduletag :capture_log
  @moduletag timeout: 600_000

  @world 426
  @elsewhere 990
  @quest 9058
  # Stormtalon's Lair
  @instance 382
  # A Provisionary mount licence's buff and its lasting row: two hours
  @licence 77_503
  @licence_row 202_577

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_unread_character_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_unread_character_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_unread_character_listener)}
  end

  setup do
    stores = for key <- [:quest_store, :path_store], do: {key, Application.get_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :quest_store, DbStore)
    Application.put_env(:bezgelor_world, :path_store, PathStore)

    on_exit(fn ->
      BezgelorWorld.TestHelpers.stop_all_instances()
      for {key, value} <- stores, do: Application.put_env(:bezgelor_world, key, value)
      Application.delete_env(:bezgelor_world, :database_retry_ms)
    end)

    away = AwayDatabase.options()
    start_supervised!({Repo, away})

    p = GroupRun.player("Unread", 1, 1, 10)
    :ok = DbStore.save_quest(p.character.id, %{id: @quest, state: 1, flags: 2, objectives: [1, 1, 0], reset: nil})
    :ok = WriteBehind.flush(p.character.id)
    {:ok, p: p, away: away[:name]}
  end

  defp zone_pid(world) do
    [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {world, 1})
    pid
  end

  defp connection(p) do
    assert %{connection_pid: pid} = WorldManager.get_session_by_character(p.character.id)
    pid
  end

  defp leave(client, p) do
    pid = connection(p)
    down = Process.monitor(pid)
    TestClient.close(client)
    assert_receive {:DOWN, ^down, :process, ^pid, _}, 30_000
  end

  # Up to the loading screen: the server is ready to let the character in.
  defp select(port, p), do: port |> characters(p) |> choose(p, :server_player_create)

  defp characters(port, p) do
    port
    |> TestClient.connect()
    |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp choose(client, p, answer) do
    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    client |> TestClient.expect(answer, 60_000) |> elem(0)
  end

  # A write of the character waits, and is not made until the function that comes back is called.
  defp hold_writes(p) do
    cid = p.character.id
    settings = Application.get_env(:bezgelor_db, :write_behind, [])
    on_exit(fn -> Application.put_env(:bezgelor_db, :write_behind, settings) end)
    write = fn -> WriteBehind.enqueue(cid, :unread_character_test, fn -> :ok end) end
    :ok = write.()
    :ok = WriteBehind.flush(cid)
    [{writer, _}] = Registry.lookup(WriteBehind.registry(), cid)
    :sys.suspend(writer)
    :ok = write.()
    Application.put_env(:bezgelor_db, :write_behind, Keyword.put(settings, :flush_timeout, 500))

    fn ->
      Application.put_env(:bezgelor_db, :write_behind, settings)
      :sys.resume(writer)
      :ok = WriteBehind.flush(cid)
    end
  end

  defp read_to_end(socket) do
    case :gen_tcp.recv(socket, 0, 30_000) do
      {:ok, _} -> read_to_end(socket)
      other -> other
    end
  end

  # The client is told that it lost the world server (reason 15, 5 bits), and nobody is left online.
  defp told_and_closed(client, p) do
    {client, <<reason, _::binary>>} = TestClient.expect(client, :server_force_kick, 60_000)
    assert Bitwise.band(reason, 0b11111) == 15
    assert read_to_end(client.socket) == {:error, :closed}
    BezgelorWorld.TestHelpers.wait_until(fn -> WorldManager.get_session_by_character(p.character.id) == nil end)
    true
  end

  defp in_zone(world, p),
    do: :sys.get_state(zone_pid(world), 120_000).player_info[EntityId.player(p.character.id)]

  defp assert_all_there(port, p) do
    client = GroupRun.enter(port, p)
    info = :sys.get_state(zone_pid(location(p)), 120_000).player_info |> Map.values() |> Enum.find(&(&1.character.id == p.character.id))
    assert %{objectives: [1, 1, 0]} = info.quests.quests[@quest]
    leave(client, p)
    :ok = WriteBehind.flush(p.character.id)
    assert Enum.any?(Quests.get_active_quests(p.character.id), &(&1.quest_id == @quest))
  end

  defp location(p), do: BezgelorDb.Characters.get_character(p.character.id).world_id

  test "a login whose zone cannot read the character ends; the next one has the quests", %{port: port, p: p} = ctx do
    # The zone is up, with its first loads behind it.
    client = GroupRun.enter(port, p)
    leave(client, p)

    zone = zone_pid(@world)
    client = select(port, p)
    AwayDatabase.set(zone, ctx.away)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    assert told_and_closed(client, p)

    assert zone_pid(@world) == zone
    assert Process.alive?(zone)
    refute in_zone(@world, p)
    assert Instance.player_count({@world, 1}) == 0

    AwayDatabase.set(zone, Repo)
    Application.put_env(:bezgelor_world, :database_retry_ms, 0)
    assert_all_there(port, p)
  end

  test "a teleport whose arrival cannot read the character ends; the next login has the quests", %{port: port, p: p} = ctx do
    client = GroupRun.enter(port, p)
    connection = connection(p)
    down = Process.monitor(connection)

    to = %{world_id: @elsewhere, position: {-771.0, -904.0, -2269.0}}

    assert :ok =
             Services.run(p.character.id, fn state ->
               {:ok, packets, state} = Teleport.teleport_to(state, to)
               {:ok, packets, state}
             end)

    {client, _} = TestClient.expect(client, :server_change_world, 60_000)
    AwayDatabase.set(connection, ctx.away)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    assert told_and_closed(client, p)
    assert_receive {:DOWN, ^down, :process, ^connection, _}, 30_000

    assert_all_there(port, p)
  end

  # The connection that has selected the character and is not in the world yet.
  defp selecting(p) do
    [{_, pid, _, _, _}] = :ets.lookup(BezgelorWorld.WorldManager.MapEntries, {:selection, p.account.id, p.character.id})
    pid
  end

  test "a login that waits for its zone to load is told why it ends", %{port: port, p: p} = ctx do
    client = select(port, p)
    AwayDatabase.set(selecting(p), ctx.away)
    # Held from its first moment on: the login waits for it.
    BezgelorWorld.TestHelpers.stop_all_instances()
    {:ok, zone} = BezgelorWorld.Zone.InstanceSupervisor.get_or_start_instance(@world, 1)
    :ok = :sys.suspend(zone, 120_000)
    connection = selecting(p)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    BezgelorWorld.TestHelpers.wait_until(fn -> :sys.get_state(connection, 60_000).session_data[:entry_wait] end)
    :ok = :sys.resume(zone)
    assert told_and_closed(client, p)
    assert_all_there(port, p)
  end

  test "an arrival in an instance ends too, and is told why", %{port: port} = ctx do
    p = GroupRun.player("Unreadin", 2, 1, 20)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)
    client = port |> GroupRun.enter(p) |> GroupRun.chat("!instance enter #{@instance}")
    {client, @instance} = GroupRun.change_world(client)
    assert place_kept?(p)
    connection = connection(p)
    down = Process.monitor(connection)
    AwayDatabase.set(connection, ctx.away)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    assert told_and_closed(client, p)
    assert_receive {:DOWN, ^down, :process, ^connection, :normal}, 30_000
    # The place that was kept for them in the instance is free again at once.
    BezgelorWorld.TestHelpers.wait_until(fn -> not place_kept?(p) end)
  end

  defp place_kept?(p) do
    instances = :sys.get_state(BezgelorWorld.Instances.Manager).dir.instances
    Enum.any?(instances, fn {_, i} -> is_map_key(i.reserved, p.character.id) or is_map_key(i.occupants, p.character.id) end)
  end

  test "an arrival whose zone does not answer in time ends, and leaves nobody there", %{port: port, p: p} do
    {:ok, zone} = BezgelorWorld.Zone.InstanceSupervisor.get_or_start_instance(@elsewhere, 1)
    client = GroupRun.enter(port, p)
    to = %{world_id: @elsewhere, position: {-771.0, -904.0, -2269.0}}

    assert :ok =
             Services.run(p.character.id, fn state ->
               {:ok, packets, state} = Teleport.teleport_to(state, to)
               {:ok, packets, state}
             end)

    {client, _} = TestClient.expect(client, :server_change_world, 60_000)
    # (an entry asks the database some fifteen times, and the call gives up after 10 s)
    AwayDatabase.slow(zone, 1_500)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    assert told_and_closed(client, p)

    # The zone is still at it. The unit it lets in goes with the connection, which is gone.
    AwayDatabase.slow(zone, 0)
    BezgelorWorld.TestHelpers.wait_until(fn -> :sys.get_state(zone, 120_000).player_info == %{} end)
    assert zone_pid(@elsewhere) == zone
  end

  test "a player who leaves while the database is away is offline, and their place is saved later", %{port: port, p: p} = ctx do
    client = GroupRun.enter(port, p)
    test = self()
    cid = p.character.id
    :ok = WriteBehind.flush(cid)
    Repo.update_all(from(c in Character, where: c.id == ^cid), set: [location_x: 1.0, world_id: @elsewhere])

    :ok = WriteBehind.enqueue(cid, :unread_character_test, fn -> send(test, {:writer, self()}) end)
    assert_receive {:writer, writer}, 5_000
    AwayDatabase.set(writer, ctx.away)
    connection = connection(p)
    AwayDatabase.set(connection, ctx.away)
    down = Process.monitor(connection)
    TestClient.close(client)

    assert_receive {:DOWN, ^down, :process, ^connection, :normal}, 60_000
    BezgelorWorld.TestHelpers.wait_until(fn -> WorldManager.get_session_by_character(cid) == nil end)
    refute in_zone(@world, p)

    AwayDatabase.set(writer, Repo)
    assert :ok = WriteBehind.flush(cid)
    saved = BezgelorDb.Characters.get_character(cid)
    assert_in_delta saved.location_x, p.character.location_x, 50.0
    assert saved.world_id == @world
  end

  # The next session's first save of the place names no world: the one the logout wrote is written all the same.
  test "a place saved while walking does not replace the one of a logout that still waits", %{port: port, p: p} do
    client = GroupRun.enter(port, p)
    cid = p.character.id
    :ok = WriteBehind.flush(cid)
    Repo.update_all(from(c in Character, where: c.id == ^cid), set: [world_id: @elsewhere])
    written = hold_writes(p)
    leave(client, p)
    :ok = PositionSave.queue(cid, %{position: {2.0, 3.0, 4.0}, rotation: {0.0, 0.0, 0.0}})
    written.()
    assert %{world_id: @world, location_x: 2.0} = BezgelorDb.Characters.get_character(cid)
  end

  test "a character whose last writes still wait is not chosen as it was before them, and can be chosen again", ctx do
    %{port: port, p: p} = ctx
    leave(GroupRun.enter(port, p), p)
    :ok = WriteBehind.flush(p.character.id)
    written = hold_writes(p)
    client = port |> characters(p) |> choose(p, :server_character_select_fail)
    written.()
    client = choose(client, p, :server_player_create)
    TestClient.close(client)
  end

  test "a character that cannot be read can be chosen again on the same connection", %{port: port, p: p, away: away} do
    # (no session yet: that begins with the entry)
    before = :ranch.procs(:e2e_unread_character_listener, :connections)
    client = characters(port, p)
    [connection] = :ranch.procs(:e2e_unread_character_listener, :connections) -- before
    AwayDatabase.set(connection, away)
    client = choose(client, p, :server_character_select_fail)
    AwayDatabase.set(connection, Repo)
    client = choose(client, p, :server_player_create)
    TestClient.close(client)
  end

  test "a login does not go on before the last writes are made, and is told why it ends", %{port: port, p: p} do
    client = select(port, p)
    written = hold_writes(p)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    assert told_and_closed(client, p)
    refute in_zone(@world, p)
    written.()
    assert_all_there(port, p)
  end

  test "a world change does not go on before the last writes are made, and is told why it ends", %{port: port, p: p} do
    client = GroupRun.enter(port, p)
    connection = connection(p)
    down = Process.monitor(connection)
    written = hold_writes(p)
    to = %{world_id: @elsewhere, position: {-771.0, -904.0, -2269.0}}

    Services.run(p.character.id, fn state ->
      {:ok, packets, state} = Teleport.teleport_to(state, to)
      {:ok, packets, state}
    end)

    assert told_and_closed(client, p)
    assert_receive {:DOWN, ^down, :process, ^connection, :normal}, 60_000
    written.()
    assert_all_there(port, p)
  end

  test "a world change that cannot read the character does not go on, and is told why it ends", ctx do
    %{port: port, p: p, away: away} = ctx
    client = GroupRun.enter(port, p)
    connection = connection(p)
    down = Process.monitor(connection)
    to = %{world_id: @elsewhere, position: {-771.0, -904.0, -2269.0}}

    # The database is away for the world change alone.
    Services.run(p.character.id, fn state ->
      Repo.put_dynamic_repo(away)

      try do
        {:ok, packets, state} = Teleport.teleport_to(state, to)
        {:ok, packets, state}
      after
        Repo.put_dynamic_repo(Repo)
      end
    end)

    assert told_and_closed(client, p)
    assert_receive {:DOWN, ^down, :process, ^connection, :normal}, 60_000
    assert_all_there(port, p)
  end

  # A write of the character that is confirmed when it is made, as a quest hand-in is, and does not end.
  defp hand_in_open(p) do
    cid = p.character.id
    settings = Application.get_env(:bezgelor_db, :write_behind, [])
    on_exit(fn -> Application.put_env(:bezgelor_db, :write_behind, settings) end)
    :ok = WriteBehind.enqueue(cid, :unread_character_test, fn -> :ok end)
    :ok = WriteBehind.flush(cid)
    [{writer, _}] = Registry.lookup(WriteBehind.registry(), cid)
    :sys.suspend(writer)
    :ok = WriteBehind.confirm(cid, "a hand-in", fn -> {:ok, :done} end, fn _ -> :ok end)
    Application.put_env(:bezgelor_db, :write_behind, Keyword.put(settings, :flush_timeout, 200))

    fn ->
      Application.put_env(:bezgelor_db, :write_behind, settings)
      :sys.resume(writer)
      :ok = WriteBehind.flush(cid)
    end
  end

  test "a world change with a hand-in that is still being stored ends before the next world", %{port: port, p: p} do
    client = GroupRun.enter(port, p)
    connection = connection(p)
    down = Process.monitor(connection)
    stored = hand_in_open(p)
    to = %{world_id: @elsewhere, position: {-771.0, -904.0, -2269.0}}

    Services.run(p.character.id, fn state ->
      {:ok, packets, state} = Teleport.teleport_to(state, to)
      {:ok, packets, state}
    end)

    assert told_and_closed(client, p)
    assert_receive {:DOWN, ^down, :process, ^connection, :normal}, 30_000
    stored.()
    assert_all_there(port, p)
  end

  test "a character whose last writes are still waiting is not let in as it was before them", %{port: port, p: p} do
    client = GroupRun.enter(port, p)
    leave(client, p)
    :ok = WriteBehind.flush(p.character.id)
    stored = hand_in_open(p)

    client =
      port
      |> TestClient.connect()
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_character_select_fail, 60_000)

    # The same connection can choose again.
    stored.()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    TestClient.close(client)
  end

  test "a login that waits for the database comes in with its lasting buffs", %{port: port, p: p} = ctx do
    :ok = CharacterBuffs.put(p.character.id, [%{spell4_id: @licence, stacks: 1, rows: %{@licence_row => 7_200_000}}])
    :ok = WriteBehind.flush(p.character.id)

    client = select(port, p)
    connection = selecting(p)
    AwayDatabase.set(connection, ctx.away, 2_000)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)

    state = Instance.spell_state({@world, 1}, EntityId.player(p.character.id))
    assert Enum.any?(state.auras, &(&1.spell4_id == @licence))
    leave(client, p)
  end
end
