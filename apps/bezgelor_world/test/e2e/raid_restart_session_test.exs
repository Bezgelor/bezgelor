defmodule BezgelorWorld.E2E.RaidRestartSessionTest do
  @moduledoc """
  The zone of a raid fails after a boss fell in it. Its players are disconnected
  (`zone_crash_session_test.exs`), log in again and are back in the same raid, which comes back as a
  saved one does: without the bosses killed in it. A dungeon has no lockout and begins anew. Over the
  wire, with `BezgelorWorld.TestClient`.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.TcpListener

  alias BezgelorWorld.{
    GroupRun,
    Instances,
    ProcessLookup,
    TestClient,
    TestHelpers,
    WorldManager,
    ZoneRegistry
  }

  alias BezgelorWorld.Instances.{Manager, Rules}
  alias BezgelorWorld.Zone.{Instance, WorldSupervisor}

  @moduletag timeout: 300_000

  # Genetic Archives: Experiment X-89 and Kuralak the Defiler, each with a place beside it.
  @raid 1462
  @x89 49_198
  @x89_at {-1140.0, -111.38, -515.0}
  @kuralak 52_969
  # Stormtalon's Lair (normal): Blade-Wind the Invoker, his objective, and the door his death opens.
  @dungeon 382
  @invoker 17_160
  @invoker_at {-85.0, -11.51, 120.0}
  @invoker_objective 312

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_raid_restart_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_raid_restart_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_raid_restart_listener)}
  end

  setup do
    TestHelpers.stop_all_instances()
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
      TestHelpers.stop_all_instances()
    end)
  end

  defp zone_pid(key), do: ProcessLookup.whereis(ZoneRegistry, key)
  defp standing?(key, creature_id), do: GroupRun.alive(key, creature_id) != []

  defp key_of(player) do
    Enum.find_value(
      Instances.list(),
      &(Map.has_key?(&1.occupants, player.character.id) && &1.key)
    )
  end

  defp enter_instance(client, world, mode) do
    client = GroupRun.chat(client, "!instance enter #{world} #{mode}")
    {client, ^world} = GroupRun.change_world(client)
    GroupRun.loaded(client)
  end

  # `player` beside the boss kills it with one hit.
  defp kill(key, player, creature_id, at) do
    guid = EntityId.player(player.character.id)
    Instance.player_moved(key, guid, at, {0.0, 0.0, 0.0})
    [boss] = GroupRun.wait_alive(key, creature_id)

    assert {:ok, :killed, _} =
             Instance.damage_creature(key, boss.entity.guid, guid, boss.entity.max_health * 2)
  end

  # An error in the zone's process: it has no clause for this message. Every player in it is disconnected.
  defp fail(key, players) do
    zone = zone_pid(key)

    connections =
      for p <- players, do: WorldManager.get_session_by_character(p.character.id).connection_pid

    downs = for pid <- [zone | connections], do: Process.monitor(pid)
    GenServer.cast(zone, :no_such_message)
    for down <- downs, do: assert_receive({:DOWN, ^down, :process, _, _}, 30_000)
  end

  defp saved(player) do
    # The kill's cast is handled before this call.
    _ = Manager.call(:list)
    BezgelorDb.Instances.lockout(player.character.id, @raid, 1)
  end

  # The client's logout is written before the test's database goes.
  defp close(client, player) do
    connection = WorldManager.get_session_by_character(player.character.id).connection_pid
    down = Process.monitor(connection)
    TestClient.close(client)
    assert_receive {:DOWN, ^down, :process, ^connection, _}, 30_000
  end

  test "a raid whose zone fails comes back without the boss killed in it, for the whole group",
       ctx do
    [p1, p2] =
      players = for n <- 1..2, do: GroupRun.player("Raidfail", n, 1, 50)

    {leader, [member]} = GroupRun.logged_in_group(ctx.port, players)
    clients = for c <- [leader, member], do: enter_instance(c, @raid, "veteran")
    key = key_of(p1)
    assert key_of(p2) == key

    kill(key, p1, @x89, @x89_at)
    assert %{encounters: ["experiment_x89"]} = saved(p1)

    fail(key, players)
    Enum.each(clients, &TestClient.close/1)
    clients = for p <- players, do: GroupRun.enter(ctx.port, p)

    assert Enum.map(players, &key_of/1) == [key, key], "both are back in their raid"
    refute standing?(key, @x89), "Experiment X-89, killed before the zone failed, stands again"
    assert standing?(key, @kuralak), "Kuralak, whom nobody killed, is gone"
    assert %{encounters: ["experiment_x89"]} = saved(p1)

    for {c, p} <- Enum.zip(clients, players), do: close(c, p)
  end

  test "a raid whose zone fails with the kill itself comes back without the boss", ctx do
    player = GroupRun.player("Raidkill", 1, 1, 50)
    client = ctx.port |> GroupRun.enter(player) |> enter_instance(@raid, "veteran")
    key = key_of(player)

    # The manager is still busy with something else when the boss dies and the zone fails.
    on_exit(fn -> :sys.resume(Manager) end)
    :sys.suspend(Manager)
    kill(key, player, @x89, @x89_at)
    fail(key, [player])
    TestClient.close(client)
    resume = Task.async(fn -> Process.sleep(1_000) && :sys.resume(Manager) end)
    client = GroupRun.enter(ctx.port, player)
    Task.await(resume)

    assert key_of(player) == key
    refute standing?(key, @x89), "Experiment X-89, whose death ended the zone, stands again"
    close(client, player)
  end

  test "the manager still knows a raid's killed bosses after its own restart", ctx do
    player = GroupRun.player("Raidmanager", 1, 1, 50)
    client = ctx.port |> GroupRun.enter(player) |> enter_instance(@raid, "veteran")
    key = key_of(player)
    kill(key, player, @x89, @x89_at)
    assert %{encounters: ["experiment_x89"]} = saved(player)

    manager = Process.whereis(Manager)
    Process.exit(manager, :kill)
    TestHelpers.wait_until(fn -> Process.whereis(Manager) not in [nil, manager] end)
    assert [%{key: ^key, defeated: ["experiment_x89"]}] = Instances.list()

    fail(key, [player])
    TestClient.close(client)
    client = GroupRun.enter(ctx.port, player)
    assert key_of(player) == key
    refute standing?(key, @x89), "Experiment X-89 stands again"
    close(client, player)
  end

  test "a failed raid that nobody comes back to leaves nothing behind", ctx do
    player = GroupRun.player("Raidgone", 1, 1, 50)
    client = ctx.port |> GroupRun.enter(player) |> enter_instance(@raid, "veteran")
    key = key_of(player)
    fail(key, [player])
    TestClient.close(client)

    now = System.monotonic_time(:millisecond)
    Manager.call({:tick, now + Rules.empty_unload_ms() + 1_000})
    assert Instances.list() == []
    TestHelpers.wait_until(fn -> zone_pid(key) == nil end)
    TestHelpers.wait_until(fn -> WorldSupervisor.whereis(@raid) == nil end)
  end

  test "a dungeon whose zone fails begins anew, bosses and event", ctx do
    player = GroupRun.player("Dungeonfail", 1, 1, 20)
    client = ctx.port |> GroupRun.enter(player) |> enter_instance(@dungeon, "normal")
    key = key_of(player)
    kill(key, player, @invoker, @invoker_at)
    GroupRun.until(fn -> objective(key) == :succeeded end, "the Invoker's objective")

    fail(key, [player])
    TestClient.close(client)
    client = GroupRun.enter(ctx.port, player)
    assert key_of(player) == key

    # Nothing but his death opens the door behind him: without him the group could not go on.
    assert standing?(key, @invoker), "Blade-Wind the Invoker is gone, and the way on is shut"
    assert objective(key) != :succeeded
    close(client, player)
  end

  defp objective(key) do
    for {_, event} <- Instance.scripts(key, :public_events),
        %{id: @invoker_objective, status: status} <- event.objective_states,
        reduce: nil do
      _ -> status
    end
  end
end
