defmodule BezgelorWorld.E2E.InstanceResetArrivalSessionTest do
  @moduledoc """
  An instance is reset (`Instances.force_reset/2`: `/c instance kill`, Reset on the admin page, a live event that
  closes, a match that ends) while a player is on the way into it, over a real TCP session with an expedition,
  Evil from the Ether (world 3404).

  The reset sends out the players who are inside. One on the way in is not inside yet, so the arrival has to do it:
  whatever the moment, the player ends up where they came from, on the same connection and in a zone that runs.
  (An instance the server still has is started again for a player who only waited for its zone.)

    * the transfer is being put together;
    * the client is loading;
    * the zone stops while it takes the player in (also when it is not a reset and the instance is still known);
    * the player waits for a zone that is still loading, and it stops (the same two cases);
    * a group: one is inside, the other arrives after the zone has stopped or in the two seconds before;
    * a player who is inside loads the instance again (the wake at the Holo-Crypt).

  A moment inside the server's work is held from outside: a process that is suspended (`:sys.suspend/1`), or the
  telemetry event of the database query the connection makes at that point.
  """
  use BezgelorDb.DataCase

  import ExUnit.CaptureLog
  import BezgelorWorld.TestHelpers, only: [wait_until: 1, wait_until: 2]

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, ProcessLookup, StartUp, TestClient, WorldManager}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, WorldSupervisor}

  @moduletag timeout: 400_000

  @flask 52_848
  @efte 3404
  # A small open world without spawns to come from.
  @open 625
  @home {@open, 1}
  @from {10.0, 20.0, 30.0}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :instance_reset_arrival_listener
      )

    on_exit(fn -> TcpListener.stop(:instance_reset_arrival_listener) end)
    {:ok, port: TcpListener.get_port(:instance_reset_arrival_listener)}
  end

  setup do
    # These tests assert that no instance is left; one of an earlier test may still be running empty.
    BezgelorWorld.TestHelpers.stop_all_instances()
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)

      for {world, id} <- Enum.map(Instances.list(), & &1.key) ++ [@home] do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)
  end

  test "reset while the transfer is put together: the player is sent back on arrival", ctx do
    p = log_in(ctx.port, "Built")

    # The return location is written after the instance is there and the player has left the open world.
    hold = hold_query(p, "character_instance_returns")
    p = ask_in(p)
    held(hold)
    reset(loading_key())
    release(hold)

    p |> expect_world(@efte) |> loaded() |> sent_back()
  end

  test "reset while the client is loading: the player is sent back on arrival", ctx do
    # Keep the persistent bit even with an older extraction (Spell.CarriedBuffs).
    table = :bezgelor_data_spell4_casting
    before = :ets.lookup(table, @flask)
    :ets.insert(table, {@flask, %{ID: @flask, propertyFlags: 0x0800_0000}})

    on_exit(fn ->
      :ets.delete(table, @flask)
      :ets.insert(table, before)
    end)

    p = log_in(ctx.port, "Loader")
    guid = EntityId.player(p.character.id)
    Instance.cast_spell(@home, guid, %{spell4_id: @flask, target_id: guid, user_initiated: false})
    wait_until(fn -> flask_deadlines(guid) != [] end)
    assert [deadline] = flask_deadlines(guid)
    assert is_integer(deadline)

    p = go_in(p)
    assert [%{spell4_id: @flask, rows: rows}] = session(p).pending_teleport.carried_buffs
    assert Map.values(rows) == [deadline]
    key = loading_key()
    reset(key)
    wait_until(fn -> zone_pid(key) == nil end, 5_000)
    p |> loaded() |> sent_back()
    assert EntityId.player(p.character.id) == guid
    assert flask_deadlines(guid) == [deadline]
  end

  defp flask_deadlines(guid) do
    info = :sys.get_state(zone_pid(@home)).player_info[guid]
    for {_, %{spell4_id: @flask} = aura} <- Map.get(info, :auras, %{}), do: aura.expires_at
  end

  test "a deferred login cannot enter a replacement for the zone that answered", ctx do
    p = select_character(ctx.port, "Deferred")
    {:ok, zone} = InstanceSupervisor.get_or_start_instance(@open, 1)
    p = waits_for(p, zone)
    down = Process.monitor(p.connection)

    replacement =
      during_ownership_check(p, fn -> :sys.resume(zone) end, fn :ok ->
        replace_while_loading(@home)
      end)

    wait_until(fn -> asked_by?(replacement, p.connection) or not Process.alive?(p.connection) end, 5_000)
    refute asked_by?(replacement, p.connection)
    assert_receive {:DOWN, ^down, :process, _, :normal}, 5_000
    refute WorldManager.get_session(p.character.account_id)
    refute BezgelorDb.WriteBehind.session?(p.character.id)
    assert Registry.lookup(BezgelorProtocol.AbilityEntryGuard, p.character.id) == []
  end

  test "a selection that expires during the ownership check is never admitted", ctx do
    p = select_character(ctx.port, "Expiring")
    {:ok, zone} = InstanceSupervisor.get_or_start_instance(@open, 1)
    p = waits_for(p, zone)
    timer = session(p).ability_entry.timer
    down = Process.monitor(p.connection)

    during_ownership_check(p, fn -> :sys.resume(zone) end, fn :ok ->
      assert is_integer(Process.cancel_timer(timer))
      send(p.connection, {:timeout, timer, :ability_entry})
    end)

    assert_receive {:DOWN, ^down, :process, _, :normal}, 5_000
    refute WorldManager.get_session(p.character.account_id)
    refute BezgelorDb.WriteBehind.session?(p.character.id)
    assert Instance.player_count(@home) == 0
  end

  test "a managed arrival returns without waiting for a replacement zone", ctx do
    p = ctx.port |> log_in("Changing") |> go_in()
    key = loading_key()
    has_loaded(zone_pid(key))

    {client, replacement} =
      during_ownership_check(
        p,
        fn -> TestClient.send_packet(p.client, :client_entered_world, <<0::little-16>>) end,
        fn client -> {client, replace_while_loading(key)} end
      )

    # The connection can process the queued return while the new zone answers nothing.
    try do
      :sys.get_state(p.connection)
    after
      refute asked_by?(replacement, p.connection)
    end

    assert %{zone_id: @open} = WorldManager.get_session(p.character.account_id)
    %{p | client: client} |> entered() |> sent_back()
    assert [%{key: ^key, occupants: occupants, reserved: reserved}] = Instances.list()
    assert occupants == %{} and reserved == %{}
    refute asked_by?(replacement, p.connection)
  end

  test "a selection cannot expire in the ready zone's mailbox and still enter", ctx do
    p = select_character(ctx.port, "Queued")
    {:ok, zone} = InstanceSupervisor.get_or_start_instance(@open, 1)
    timer = session(p).ability_entry.timer
    down = Process.monitor(p.connection)
    p = asks_to_enter(p, zone)

    try do
      assert is_integer(Process.cancel_timer(timer))
      send(p.connection, {:timeout, timer, :ability_entry})
    after
      :ok = :sys.resume(zone)
    end

    assert_receive {:DOWN, ^down, :process, _, :normal}, 5_000
    assert Instance.player_count(@home) == 0
    wait_until(fn -> WorldManager.get_session(p.character.account_id) == nil end)
    refute BezgelorDb.WriteBehind.session?(p.character.id)
    assert Registry.lookup(BezgelorProtocol.AbilityEntryGuard, p.character.id) == []
  end

  for character <- [:other, :same], rejection <- [:expiry, :shutdown] do
    test "a queued login (#{character} character, #{rejection}) leaves the account with its player",
         ctx do
      p = log_in(ctx.port, "Playing")
      # On shutdown, keep the first player in a different, surviving zone.
      # A second login of that character is offered the open-world return.
      p = playing_during(p, unquote(rejection))
      q = second_selection(ctx.port, p, unquote(character))
      assert session(q).spawn_location.world_id == @open
      zone = zone_pid(@home)
      timer = session(q).ability_entry.timer
      down = Process.monitor(q.connection)
      asks_to_enter(q, zone)

      owner = WorldManager.get_session(p.character.account_id).connection_pid
      reject_login(unquote(rejection), zone, q.connection, timer)
      assert_receive {:DOWN, ^down, :process, _, :normal}, 5_000

      assert owner == p.connection, "account changed hands before the zone took the login"
      assert WorldManager.get_session(p.character.account_id).connection_pid == p.connection
      assert Registry.lookup(BezgelorProtocol.AbilityEntryGuard, q.character.id) == []
      if q.character.id != p.character.id, do: refute(BezgelorDb.WriteBehind.session?(q.character.id))
      assert_active(p)
      move_and_log_out(p)
    end
  end

  test "an accepted login takes over the character and survives the old connection's logout", ctx do
    p = log_in(ctx.port, "Playing")
    q = second_selection(ctx.port, p, :same) |> loaded()
    log_out(p)
    assert_active(q)
    move_and_log_out(q)
  end

  describe "a second login with a pending communicator call" do
    alias BezgelorProtocol.PacketReader

    @call 3479
    @quest 9087

    setup do
      previous = Application.fetch_env!(:bezgelor_world, :quest_store)
      Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)
      on_exit(fn -> Application.put_env(:bezgelor_world, :quest_store, previous) end)
    end

    test "the new log includes the last abandon in the expedition", ctx do
      selected = select_character(ctx.port, "Quest")
      id = selected.character.id
      {:ok, info} = BezgelorWorld.Quest.Info.get(@quest)
      objectives = Enum.map(info.objectives, fn _ -> 0 end)
      {:ok, _} = BezgelorDb.Quests.save_quest_state(id, @quest, :accepted, objectives, 0)
      p = selected |> loaded() |> go_in() |> loaded()
      %{zone_key: key, entity_guid: guid} = session(p)
      old = zone_pid(key)
      assert %{state: 1} = :sys.get_state(old).player_info[guid].quests.quests[@quest]
      q = pending_call(ctx.port, p)
      :ok = :sys.suspend(old)

      q =
        try do
          payload = PacketWriter.new() |> PacketWriter.write_bits(@quest, 15) |> PacketWriter.to_binary()
          TestClient.send_packet(p.client, :client_quest_abandon, payload)

          wait_until(fn ->
            {:messages, messages} = Process.info(old, :messages)
            {:"$gen_cast", {:quest_abandon, guid, @quest}} in messages
          end, 5_000)

          enter_behind_visit(q, old)
        after
          :ok = :sys.resume(old)
        end

      q = entered(q)
      assert Instance.player_count(key) == 0
      assert :ok = BezgelorDb.WriteBehind.flush(id)
      refute BezgelorDb.Quests.get_quest(id, @quest)
      assert %{state: :mentioned} = BezgelorDb.Quests.get_quest(id, @call)
      log = :sys.get_state(zone_pid(@home)).player_info[guid].quests
      assert %{state: 5} = log.quests[@call]

      # A stale active entry would write the entire deleted quest back.
      Instance.quest_track(@home, guid, @quest, true)
      assert Instance.player_count(@home) == 1
      assert :ok = BezgelorDb.WriteBehind.flush(id)
      row = BezgelorDb.Quests.get_quest(id, @quest)
      assert {log.quests[@quest], row} == {nil, nil}

      changes =
        for {:server_quest_state_change, data} <- q.client.inbox,
            {:ok, @call, reader} <- [PacketReader.read_bits(PacketReader.new(data), 15)],
            do: PacketReader.read_uint32(reader) |> elem(1)

      assert changes == [5]
      log_out(p)
      assert_active(q)
      move_and_log_out(q)
    end

    for failure <- [:timeout, :destination_stopped] do
      test "the old visit survives a delayed retirement (#{failure})", ctx do
        p = ctx.port |> log_in("Playing") |> go_in() |> loaded()
        old = zone_pid(session(p).zone_key)
        q = pending_call(ctx.port, p)
        down = Process.monitor(q.connection)
        :ok = :sys.suspend(old)

        failure = unquote(failure)

        try do
          enter_behind_visit(q, old)
          interrupt_retirement(failure, down)
        after
          :ok = :sys.resume(old)
        end

        after_retirement(failure, down)

        assert Instance.player_count(old) == 1
        assert [%{occupants: occupants}] = Instances.list()
        assert occupants[p.character.id] == p.connection
        assert_refused(p)
      end
    end

    for failure <- [:expiry, :killed] do
      test "the expedition remains playable when the final login is queued (#{failure})", ctx do
        p = ctx.port |> log_in("Playing") |> go_in() |> loaded()
        old = zone_pid(session(p).zone_key)
        q = pending_call(ctx.port, p)
        timer = session(q).ability_entry.timer
        down = Process.monitor(q.connection)
        zone = zone_pid(@home)
        with_final_login_queued(q, old, zone, fn ->
          interrupt_login(unquote(failure), q.connection, timer)
        end)

        assert_receive {:DOWN, ^down, :process, _, reason}, 5_000
        assert reason == disconnect_reason(unquote(failure))
        assert Instance.player_count(zone) == 0
        assert Instance.player_count(old) == 1
        assert [%{occupants: occupants}] = Instances.list()
        assert occupants[p.character.id] == p.connection
        assert_refused(p)
      end
    end

    test "the tracker follows the login when the incumbent dies during quest loading", ctx do
      p = log_in(ctx.port, "Playing")
      q = pending_call(ctx.port, p)
      tracker = BezgelorWorld.Progress.whereis(p.character.id)
      hold = hold_query(%{connection: zone_pid(@home)}, "quests")
      client = TestClient.send_packet(q.client, :client_entered_world, <<0::little-16>>)

      try do
        held(hold)
        down = Process.monitor(p.connection)
        Process.exit(p.connection, :kill)
        assert_receive {:DOWN, ^down, :process, _, :killed}, 5_000
        wait_until(fn -> incumbent_gone?(tracker, p.connection) end, 5_000)
      after
        release(hold)
      end

      q = entered(%{q | client: client})
      assert is_pid(BezgelorWorld.Progress.whereis(q.character.id))
      assert_active(q)
      move_and_log_out(q)
    end

    test "an abandon while final admission waits reaches the replacement", ctx do
      selected = select_character(ctx.port, "Quest")
      id = selected.character.id
      {:ok, info} = BezgelorWorld.Quest.Info.get(@quest)
      objectives = Enum.map(info.objectives, fn _ -> 0 end)
      {:ok, _} = BezgelorDb.Quests.save_quest_state(id, @quest, :accepted, objectives, 0)
      p = selected |> loaded() |> go_in() |> loaded()
      %{zone_key: key, entity_guid: guid} = session(p)
      old = zone_pid(key)
      zone = zone_pid(@home)
      q = pending_call(ctx.port, p)

      q =
        with_final_login_queued(q, old, zone, fn ->
          assert %{state: 1} = :sys.get_state(old).player_info[guid].quests.quests[@quest]
          Instance.quest_abandon(key, guid, @quest)
          refute :sys.get_state(old).player_info[guid].quests.quests[@quest]
        end)
        |> entered()

      assert :ok = BezgelorDb.WriteBehind.flush(id)
      refute BezgelorDb.Quests.get_quest(id, @quest)
      refute :sys.get_state(zone).player_info[guid].quests.quests[@quest]
      log_out(p)
      assert_active(q)
      move_and_log_out(q)
    end

    test "a requester lost after retirement leaves no stranded visit", ctx do
      p = ctx.port |> log_in("Playing") |> go_in() |> loaded()
      old = zone_pid(session(p).zone_key)
      q = pending_call(ctx.port, p)
      zone = zone_pid(@home)
      hold = hold_query(%{connection: zone}, "quests")
      down = Process.monitor(p.connection)

      try do
        TestClient.send_packet(q.client, :client_entered_world, <<0::little-16>>)
        held(hold)
        assert Instance.player_count(old) == 0
        interrupt_login(:killed, q.connection, nil)
      after
        release(hold)
      end

      assert_receive {:DOWN, ^down, :process, _, :normal}, 5_000
      wait_until(fn -> Instance.player_count(zone) == 0 end)
      wait_until(fn -> WorldManager.get_session(p.character.account_id) == nil end)
      wait_until(fn -> BezgelorWorld.Progress.whereis(p.character.id) == nil end)
      refute BezgelorDb.WriteBehind.session?(p.character.id)
      assert Enum.all?(Instances.list(), &is_nil(&1.occupants[p.character.id]))
    end

    defp with_final_login_queued(q, old, zone, action) do
      :ok = :sys.suspend(old)

      q =
        try do
          q = enter_behind_visit(q, old)
          :ok = :sys.suspend(zone)
          q
        after
          :ok = :sys.resume(old)
        end

      try do
        final_login_queued(q.connection, zone)
        action.()
        q
      after
        :ok = :sys.resume(zone)
      end
    end

    defp incumbent_gone?(tracker, connection) do
      :sys.get_state(tracker).connection != connection
    catch
      :exit, _ -> not Process.alive?(tracker)
    end

    defp final_login_queued(connection, zone) do
      wait_until(fn ->
        {:messages, messages} = Process.info(zone, :messages)

        Enum.any?(messages, fn
          {:"$gen_call", {^connection, _}, {:enter, _, _, ^connection, _, _, _, _}} -> true
          _ -> false
        end)
      end, 5_000)
    end

    defp interrupt_login(:expiry, connection, timer) do
      assert is_integer(Process.cancel_timer(timer))
      send(connection, {:timeout, timer, :ability_entry})
    end

    defp interrupt_login(:killed, connection, _) do
      Process.exit(connection, :kill)
      wait_until(fn -> not Process.alive?(connection) end)
    end

    defp disconnect_reason(:expiry), do: :normal
    defp disconnect_reason(:killed), do: :killed

    test "a stalled tracker cannot block the zone or take a late login", ctx do
      p = log_in(ctx.port, "Playing")
      q = pending_call(ctx.port, p)
      zone = zone_pid(@home)
      tracker = BezgelorWorld.Progress.whereis(p.character.id)
      down = Process.monitor(q.connection)
      :ok = :sys.suspend(tracker)

      probe =
        try do
          TestClient.send_packet(q.client, :client_entered_world, <<0::little-16>>)
          wait_until(fn -> asked_by?(tracker, zone) or asked_by?(tracker, q.connection) end, 5_000)
          request = :gen_server.send_request(zone, :player_count)
          result = :gen_server.receive_response(request, 1_000)
          assert_receive {:DOWN, ^down, :process, _, :normal}, 12_000
          result
        after
          :ok = :sys.resume(tracker)
        end

      assert probe == {:reply, 1}
      assert :sys.get_state(tracker).connection == p.connection
      assert_refused(p)
    end

    defp interrupt_retirement(:timeout, down) do
      assert_receive {:DOWN, ^down, :process, _, :normal}, 12_000
    end

    defp interrupt_retirement(:destination_stopped, _) do
      :ok = DynamicSupervisor.terminate_child(WorldSupervisor.whereis(@open), zone_pid(@home))
    end

    # The timeout case already observed the disconnect while the old zone was held.
    defp after_retirement(:timeout, _), do: :ok

    defp after_retirement(:destination_stopped, down) do
      assert_receive {:DOWN, ^down, :process, _, :normal}, 5_000
    end

    defp pending_call(port, p) do
      q = second_selection(port, p, :same)
      assert session(q).spawn_location.world_id == @open

      payload =
        PacketWriter.new()
        |> PacketWriter.write_bits(@call, 15)
        |> PacketWriter.write_bits(1, 1)
        |> PacketWriter.to_binary()

      client = TestClient.send_packet(q.client, :client_communicator_action, payload)
      wait_until(fn -> session(q)[:pending_communicator] == [{@call, true}] end, 5_000)
      %{q | client: client}
    end

    defp enter_behind_visit(q, old) do
      client = TestClient.send_packet(q.client, :client_entered_world, <<0::little-16>>)
      wait_until(fn -> asked_by?(old, q.connection) end, 5_000)
      %{q | client: client}
    end

    defp assert_refused(p) do
      assert_active(p)
      assert :ok = BezgelorDb.WriteBehind.flush(p.character.id)
      refute BezgelorDb.Quests.get_quest(p.character.id, @call)
      move_and_log_out(p)
    end
  end

  defp playing_during(p, :shutdown), do: p |> go_in() |> loaded()
  defp playing_during(p, :expiry), do: p

  defp second_selection(port, p, :same), do: select_character(port, p.character)

  defp second_selection(port, p, :other) do
    other = new_character(p.character.account_id, "Other")
    select_character(port, other)
  end

  defp reject_login(:shutdown, zone, _, _) do
    :ok = DynamicSupervisor.terminate_child(WorldSupervisor.whereis(@open), zone)
  end

  defp reject_login(:expiry, zone, connection, timer) do
    try do
      assert is_integer(Process.cancel_timer(timer))
      send(connection, {:timeout, timer, :ability_entry})
    after
      :ok = :sys.resume(zone)
    end
  end

  defp assert_active(p) do
    id = p.character.id
    assert WorldManager.get_session_by_character(id).connection_pid == p.connection
    assert :sys.get_state(BezgelorWorld.Progress.whereis(id)).connection == p.connection
    assert BezgelorDb.WriteBehind.session?(id)

    # Travel checks the caller's ownership of both the account and the exact visit.
    ref = make_ref()
    check = fn state -> {WorldManager.owns_entry?(:active, state.session_data), [], state} end
    send(p.connection, {:run, self(), ref, check})
    assert_receive {^ref, true}, 5_000
  end

  defp move_and_log_out(p) do
    %{zone_key: {world, _} = key, entity_guid: guid} = session(p)
    assert :sys.get_state(zone_pid(key)).player_info[guid].connection == p.connection
    assert {:ok, %{position: {x, y, z}}} = Instance.get_entity(key, guid)
    client = BezgelorWorld.GroupRun.move(p.client, {x + 1.0, y, z})

    wait_until(fn ->
      {:ok, %{position: {at, _, _}}} = Instance.get_entity(key, guid)
      abs(at - (x + 1.0)) < 0.001
    end)

    # Only the zone knows this last step. The logout must save it even if
    # the connection has already saved the position reported by the client.
    Instance.player_moved(key, guid, {x + 2.0, y, z}, nil)
    assert {:ok, %{position: {at, _, _}}} = Instance.get_entity(key, guid)
    assert_in_delta at, x + 2.0, 0.001
    log_out(%{p | client: client})
    assert Instance.player_count(key) == 0
    assert %{world_id: ^world, location_x: saved} = Characters.get_character(p.character.id)
    assert_in_delta saved, x + 2.0, 0.001

    if world == @efte do
      assert %{logged_out_at: %DateTime{}} = BezgelorDb.Instances.get_return(p.character.id)
    end

    refute BezgelorDb.WriteBehind.session?(p.character.id)
    wait_until(fn -> WorldManager.get_session(p.character.account_id) == nil end)
  end

  defp log_out(p) do
    token = make_ref()
    :sys.replace_state(p.connection, &put_in(&1.session_data[:logout], %{token: token, due: 0}))
    send(p.connection, {:logout_due, token})
    {client, _} = TestClient.expect(p.client, :server_logout)
    TestClient.close(client)
  end

  test "the zone stops while it takes the player in: still connected, and sent back", ctx do
    p = ctx.port |> log_in("Arriver") |> go_in()
    key = loading_key()
    zone = zone_pid(key)

    p = asks_to_enter(p, zone)
    ref = Process.monitor(zone)
    reset(key)
    assert_receive {:DOWN, ^ref, :process, _, _}, 5_000
    p |> entered() |> sent_back()
  end

  # Not a reset: the world's supervisor stops the zone (as when another instance of the world keeps crashing), and
  # the Manager still has the instance.
  test "the zone goes while it takes the player in, and the instance is still known: sent back",
       ctx do
    p = ctx.port |> log_in("Orphan") |> go_in()
    key = loading_key()
    zone = zone_pid(key)

    p = asks_to_enter(p, zone)
    :ok = DynamicSupervisor.terminate_child(WorldSupervisor.whereis(@efte), zone)
    p = entered(p)
    assert [%{key: ^key}] = Instances.list()
    sent_back(p)
  end

  test "the zone stops while the player waits for it to load: still connected, and sent back", ctx do
    p = ctx.port |> log_in("Waiter") |> go_in()
    key = loading_key()
    p = waits_for(p, zone_pid(key))
    reset(key)
    p |> entered() |> sent_back()
  end

  # Like somebody who arrives a moment later: nothing of the entry has happened, and the instance is there.
  test "the zone goes while the player waits for it, and the instance is still known: it is started again", ctx do
    p = ctx.port |> log_in("Patient") |> go_in()
    key = loading_key()
    zone = zone_pid(key)
    p = waits_for(p, zone)

    # What the client sends meanwhile is handled after the entry: Walk, then Sprint.
    client = TestClient.send_packet(p.client, :client_player_movement_speed_update, <<0::little-32>>)
    client = TestClient.send_packet(client, :client_player_movement_speed_update, <<2::little-32>>)
    wait_until(fn -> length(session(p).entry_wait.held) == 2 end)
    p = %{p | client: client}

    :ok = DynamicSupervisor.terminate_child(WorldSupervisor.whereis(@efte), zone)
    p = entered(p)

    assert is_pid(zone_pid(key)) and zone_pid(key) != zone
    assert session(p).zone_key == key
    refute session(p)[:pending_teleport]
    assert {:ok, _} = Instance.get_entity(key, EntityId.player(p.character.id))
    assert [%{key: ^key, occupants: occupants}] = Instances.list()
    assert Map.keys(occupants) == [p.character.id]
    wait_until(fn -> session(p)[:move_speed_mode] == 2 end)
  end

  describe "a group, one inside and one loading" do
    setup ctx do
      a = log_in(ctx.port, "Inside")
      b = log_in(ctx.port, "Outside")
      {a, b} = group_up(a, b)
      a = a |> go_in() |> loaded()
      key = session(a).zone_key
      b = go_in(b)

      assert [%{key: ^key, occupants: occupants, reserved: reserved}] = Instances.list()
      assert Map.keys(occupants) == [a.character.id]
      assert Map.keys(reserved) == [b.character.id]
      {:ok, a: a, b: b, key: key}
    end

    test "the second arrives when the zone has gone: both are back", %{a: a, b: b, key: key} do
      reset(key)
      sent_back(a)
      wait_until(fn -> zone_pid(key) == nil end, 10_000)
      b |> loaded() |> sent_back()
    end

    test "the second arrives in the two seconds before the zone stops: both are back", ctx do
      %{a: a, b: b, key: key} = ctx
      zone = zone_pid(key)

      # The zone has the arrival in hand when the reset comes, and takes the player in after it.
      b = asks_to_enter(b, zone)
      reset(key)
      :ok = :sys.resume(zone)
      b = entered(b)

      wait_until(fn -> zone_pid(key) == nil end, 10_000)
      sent_back(b)
      sent_back(a)
    end
  end

  test "a zone that crashes while the player waits for it closes the connection", ctx do
    p = ctx.port |> log_in("Unlucky") |> go_in()
    zone = zone_pid(loading_key())
    p = waits_for(p, zone)
    ref = Process.monitor(p.connection)

    log =
      capture_log(fn ->
        Process.exit(zone, :kill)
        assert_receive {:DOWN, ^ref, :process, _, :normal}, 5_000
      end)

    assert log =~ "did not load"
  end

  test "a player inside who loads the instance again when it is reset (the wake) is sent back",
       ctx do
    p = ctx.port |> log_in("Waker") |> go_in() |> loaded()
    key = session(p).zone_key

    # What the zone asks of the connection for a wake at the Holo-Crypt (`Zone.DeathHooks`).
    wake = %{world_id: @efte, position: {-420.0, -845.0, 120.0}, source: :holocrypt}
    send(p.connection, {:teleport_to, Map.put(wake, :world_change, true)})
    p = expect_world(p, @efte)
    assert session(p)[:pending_teleport]
    reset(key)
    wait_until(fn -> zone_pid(key) == nil end, 10_000)
    p = p |> loaded() |> sent_back()

    # The wake never landed: no Holo-Crypt voice, neither there nor where the player is sent back to.
    {client, _} = TestClient.collect(p.client, 1_000)
    refute List.keymember?(client.inbox, :server_holo_crypt_voice, 0)
  end

  # -- the end every one of them must have ---------------------------------------------------------

  # The server sends the player out of the instance's world: the client gets a world change to where the player
  # came from, loads it, and stands there. What the server is going to do about the arrival it has decided when the
  # Manager and then the connection have worked off what they had, so nothing is waited for.
  defp sent_back(p) do
    _ = Manager.call(:list)
    session = session(p)

    unless get_in(session, [:pending_teleport, :location, :world_id]) == @open do
      flunk(
        "the player is left in world #{session[:world_id]}, instance #{session[:instance_id]}, " <>
          "whose zone is #{if zone_pid(session[:zone_key]), do: "running", else: "gone"}, " <>
          "and nothing sends them out"
      )
    end

    p = p |> expect_world(@open) |> loaded()
    assert session(p).zone_key == @home
    refute session(p)[:pending_teleport]
    {:ok, entity} = Instance.get_entity(@home, EntityId.player(p.character.id))
    assert entity.position == @from
    assert Process.alive?(p.connection)
    p
  end

  defp reset(key) do
    assert :ok = Instances.force_reset(key)
    assert Instances.list() == []
  end

  # -- holding a moment ----------------------------------------------------------------------------

  # The ready reply has been consumed and the connection holds the account lock.
  defp during_ownership_check(p, start, change) do
    manager = Process.whereis(WorldManager)
    :ok = :sys.suspend(manager)

    try do
      result = start.()
      wait_until(fn -> asked_by?(manager, p.connection) end, 5_000)
      change.(result)
    after
      :ok = :sys.resume(manager)
    end
  end

  defp replace_while_loading({world, id} = key) do
    :ok = StartUp.await_tables(:infinity)
    test = self()

    hold = fn ->
      send(test, {:building, self()})
      receive do: (:built -> :ok)
    end

    {:ok, _} = StartUp.start([{:hold, hold}], fn -> :ok end)
    assert_receive {:building, step}, 5_000

    on_exit(fn ->
      send(step, :built)
      StartUp.await_tables()
    end)

    zone = zone_pid(key)
    :ok = DynamicSupervisor.terminate_child(WorldSupervisor.whereis(world), zone)
    wait_until(fn -> zone_pid(key) == nil end)
    {:ok, replacement} = InstanceSupervisor.start_instance(world, id)
    assert [{^replacement, {:loading, _}}] = Registry.lookup(BezgelorWorld.ZoneRegistry, key)
    replacement
  end

  # The client has loaded, the zone has said that it is there, and the connection's request to take the player in
  # waits in the zone's mailbox: the zone is suspended while the connection is at the step before, the WorldManager's.
  defp asks_to_enter(p, zone) do
    has_loaded(zone)
    manager = Process.whereis(WorldManager)
    :ok = :sys.suspend(manager)

    client =
      try do
        client = TestClient.send_packet(p.client, :client_entered_world, <<0::little-16>>)
        wait_until(fn -> asked_by?(manager, p.connection) end, 5_000)
        :ok = :sys.suspend(zone)
        client
      after
        # Every login of the run needs it.
        :ok = :sys.resume(manager)
      end

    connection = p.connection

    wait_until(fn ->
      {:messages, messages} = Process.info(zone, :messages)

      Enum.any?(messages, fn
        {:"$gen_call", {^connection, _}, {:enter, _, _, ^connection, _, _, _}} -> true
        _ -> false
      end)
    end, 5_000)

    %{p | client: client}
  end

  # The client has loaded, and the connection waits for a zone that has not (`EnteredWorldHandler`): a suspended
  # zone stands for one that is still loading, both leave every message waiting.
  defp waits_for(p, zone) do
    has_loaded(zone)
    :ok = :sys.suspend(zone)
    client = TestClient.send_packet(p.client, :client_entered_world, <<0::little-16>>)
    wait_until(fn -> is_map_key(session(p), :entry_wait) end, 5_000)
    %{p | client: client}
  end

  # A zone answers nothing before it has loaded, and the first load of a run builds tables.
  defp has_loaded(zone), do: _ = :sys.get_state(zone, 60_000)

  # Has `connection` a call waiting in the mailbox of the suspended process `pid`?
  defp asked_by?(pid, connection) do
    {:messages, messages} = Process.info(pid, :messages)
    Enum.any?(messages, &match?({:"$gen_call", {^connection, _tag}, _request}, &1))
  end

  # Stop the player's connection at its next query of `source` (the event is raised in the process that asked).
  defp hold_query(p, source) do
    {test, connection} = {self(), p.connection}
    id = "instance-reset-#{System.unique_integer([:positive])}"
    on_exit(fn -> :telemetry.detach(id) end)

    :ok =
      :telemetry.attach(
        id,
        [:bezgelor_db, :repo, :query],
        fn _event, _measurements, meta, _config ->
          if self() == connection and meta[:source] == source do
            :telemetry.detach(id)
            send(test, {:held, id})

            receive do
              {:release, ^id} -> :ok
            after
              30_000 -> :ok
            end
          end
        end,
        nil
      )

    {id, connection}
  end

  defp held({id, _connection}), do: assert_receive({:held, ^id}, 10_000)
  defp release({id, connection}), do: send(connection, {:release, id})

  # -- the player ----------------------------------------------------------------------------------

  defp log_in(port, name) do
    p = port |> select_character(name) |> loaded()
    %{connection_pid: connection} = WorldManager.list_sessions()[p.character.account_id]
    %{p | client: TestClient.clear(p.client), connection: connection}
  end

  defp new_character(account_id, name) do
    {x, y, z} = @from

    create_character!(account_id, %{
      name: name <> letters(System.unique_integer([:positive])),
      level: 25,
      world_id: @open,
      world_zone_id: 0,
      location_x: x,
      location_y: y,
      location_z: z
    })
  end

  defp select_character(port, name) when is_binary(name) do
    account = create_account("reset")
    select_character(port, new_character(account.id, name))
  end

  defp select_character(port, character) do
    account = Accounts.get_by_id(character.account_id)
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))
    before = Registry.lookup(BezgelorWorld.AccountConnections, account.id)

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
    [{connection, _}] = Registry.lookup(BezgelorWorld.AccountConnections, account.id) -- before
    %{client: TestClient.clear(client), character: character, connection: connection}
  end

  # A number as letters: a group invitation names the player, and a name has no digits.
  defp letters(number),
    do: number |> Integer.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

  # The client has loaded the world it was sent: ClientEnteredWorld, and the loading screen goes.
  defp loaded(p) do
    client = TestClient.send_packet(p.client, :client_entered_world, <<0::little-16>>)
    entered(%{p | client: client})
  end

  defp entered(p) do
    {client, _} = TestClient.expect(p.client, :server_player_entered_world, 60_000)
    %{p | client: client}
  end

  # `/c instance enter 3404` as the client sends it (ClientCheat).
  defp ask_in(p) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_wide_string("instance enter #{@efte}")
      |> PacketWriter.to_binary()

    %{p | client: TestClient.send_packet(p.client, :client_cheat, payload)}
  end

  # The client has the world change and is loading the instance.
  defp go_in(p), do: p |> ask_in() |> expect_world(@efte)

  # ServerChangeWorld (its world id is the first 15 bits).
  defp expect_world(p, world) do
    {client, <<low, high, _::binary>>} = TestClient.expect(p.client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == world
    %{p | client: client}
  end

  defp group_up(a, b) do
    invite =
      PacketWriter.new()
      |> PacketWriter.write_wide_string(b.character.name)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    a_client = TestClient.send_packet(a.client, :client_group_invite, invite)

    {b_client, <<group::little-64, _::bits>>} =
      TestClient.expect(b.client, :server_group_invite_received)

    response =
      PacketWriter.new()
      |> PacketWriter.write_uint64(group)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    b_client = TestClient.send_packet(b_client, :client_group_invite_response, response)
    {b_client, _} = TestClient.expect(b_client, :server_group_join)
    {a_client, _} = TestClient.expect(a_client, :server_group_member_add)
    BezgelorWorld.Group.Manager.sync()
    {%{a | client: a_client}, %{b | client: b_client}}
  end

  # -- what the server has -------------------------------------------------------------------------

  defp session(p), do: :sys.get_state(p.connection, 30_000).session_data

  defp zone_pid(key), do: ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key)

  # The instance somebody is loading into: a place is kept, nobody is inside.
  defp loading_key do
    assert [%{key: {@efte, _} = key, occupants: occupants, reserved: reserved}] = Instances.list()
    assert occupants == %{} and map_size(reserved) == 1
    key
  end
end
