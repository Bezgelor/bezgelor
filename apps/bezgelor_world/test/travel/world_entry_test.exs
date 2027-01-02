defmodule BezgelorWorld.Travel.WorldEntryTest do
  @moduledoc """
  F7: the per-player login packets come from one place (MapEntry) and world
  entry is idempotent: the player's first ServerEntityCreate carries its real
  health; entering again (a duplicate ClientEnteredWorld, a teleport) leaves one
  registration everywhere and repeats nothing the map entry sent.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, ActionSets, Characters, Realms, Repo}
  alias BezgelorProtocol.{AbilityEntryGuard, AbilityPackets, Connection, MapEntry, Teleport}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.{ClientNonSpellActionSetChanges, ServerEntityCreate}
  alias BezgelorWorld.Spell.PlayerProperties
  alias BezgelorWorld.{Portal, TestHelpers, WorldManager}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @world 625

  setup tags do
    if tags[:database_ability_store] do
      previous = Application.fetch_env(:bezgelor_world, :ability_store)
      Application.put_env(:bezgelor_world, :ability_store, :db)

      on_exit(fn ->
        case previous do
          {:ok, store} -> Application.put_env(:bezgelor_world, :ability_store, store)
          :error -> Application.delete_env(:bezgelor_world, :ability_store)
        end
      end)
    end

    {:ok, account} = Accounts.create_account("entry#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "EntryRealm", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Entrytester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        level: 12,
        world_id: @world,
        world_zone_id: 0,
        location_x: 1.0,
        location_y: 2.0,
        location_z: 3.0
      })

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)

    state = %Connection{connection_type: :world, state: :authenticated, buffer: <<>>, session_data: %{account_id: account.id}}
    {:ok, character: character, state: state}
  end

  test "the player's own ServerEntityCreate has its real maximum health, not a placeholder", %{character: character} do
    expected = PlayerProperties.max_health(PlayerProperties.for_character(character, []))
    assert expected != 200 + 50 * 12

    spawn = MapEntry.entity_spawn(character, %{world_id: @world, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}}, [])
    assert spawn.max_health == expected

    packet = ServerEntityCreate.from_character(character, spawn)
    assert {0, _, ^expected} = List.keyfind(packet.stats, 0, 0)
    assert [{7, base, value}] = packet.properties
    assert trunc(base) == expected and trunc(value) == expected

    # Others see the zone's current vitals (a wounded player).
    wounded = ServerEntityCreate.from_character(character, Map.merge(spawn, %{health: 10}))
    assert {0, _, 10} = List.keyfind(wounded.stats, 0, 0)

    # A dead one is created dead (Health 0: the client puts it in the dead pose), but a
    # health of 0 without `dead` is no reason to (the fallback stays).
    dead = ServerEntityCreate.from_character(character, Map.merge(spawn, %{health: 0, dead: true}))
    assert {0, _, 0} = List.keyfind(dead.stats, 0, 0)
    unknown = ServerEntityCreate.from_character(character, Map.merge(spawn, %{health: 0}))
    assert {0, _, ^expected} = List.keyfind(unknown.stats, 0, 0)
  end

  # A unit frame draws the player's bots and Geist as members of the player's cluster (Zone.Pets).
  test "the map entry puts an Engineer in a cluster of its own, and a Warrior in none", %{character: warrior, state: state} do
    {:ok, engineer} =
      Characters.create_character(state.session_data.account_id, %{
        realm_id: warrior.realm_id,
        name: "Entryengineer#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 2,
        faction_id: 167,
        level: 12,
        world_id: @world,
        world_zone_id: 0,
        location_x: 1.0,
        location_y: 2.0,
        location_z: 3.0
      })

    clustered? = fn character ->
      guid = EntityId.player(character.id)
      {:reply_multi_world_encrypted, packets, _} = CharacterSelectHandler.handle(<<character.id::little-64>>, state)
      [create] = for {:server_entity_create, <<^guid::little-32, _::bitstring>> = bin} <- packets, do: bin
      bits = for <<byte <- create>>, i <- 0..7, into: "", do: "#{Bitwise.band(Bitwise.bsr(byte, i), 1)}"
      id = for i <- 0..31, into: "", do: "#{Bitwise.band(Bitwise.bsr(guid, i), 1)}"
      # Type 1, the cluster id, then the name id, the marker and the looks (18, 14, 17 and 15 bits), and the padding.
      bits =~ Regex.compile!("10#{id}0{64,71}$")
    end

    assert clustered?.(engineer)
    refute clustered?.(warrior)
  end

  test "entering twice, and teleporting within the world, leaves one registration", %{character: character, state: state} do
    {:reply_multi_world_encrypted, map_packets, state} = CharacterSelectHandler.handle(<<character.id::little-64>>, state)
    ref = state.session_data.map_entry_ref
    assert is_reference(ref)

    guid = EntityId.player(character.id)
    own_creates = fn packets -> Enum.filter(packets, &match?({:server_entity_create, <<^guid::little-32, _::bitstring>>}, &1)) end

    # The map entry carries the player's entity once.
    assert length(own_creates.(map_packets)) == 1

    {:reply_multi_world_encrypted, entry_packets, state} = WorldEntryHandler.handle(<<>>, state)
    # World entry doesn't send it again (NF AddVisible(self) is in OnAddToMap).
    assert own_creates.(entry_packets) == []

    assert {:reply_multi_world_encrypted, [], ^state} = WorldEntryHandler.handle(<<>>, state)
    assert state.session_data.entered_map_entry_ref == ref
    assert Instance.player_count({@world, 1}) == 1
    assert state.session_data.zone_key == {@world, 1}
    assert WorldManager.get_session_by_character(character.id)

    # Within the world: moved in place (no world change), still registered once.
    {:ok, _packets, state} = Teleport.teleport_to(state, %{world_id: @world, position: {5.0, 2.0, 3.0}})
    assert state.session_data.map_entry_ref == ref
    assert state.session_data.zone_key == {@world, 1}
    assert Instance.player_count({@world, 1}) == 1
    assert {:ok, %{position: {5.0, 2.0, 3.0}}} = Instance.get_entity({@world, 1}, guid)

    # The full world change (a location with world_change: true) re-enters once too.
    {:ok, _packets, state} =
      Teleport.teleport_to(state, %{
        world_id: @world,
        position: {6.0, 2.0, 3.0},
        world_change: true
      })

    destination_ref = state.session_data.map_entry_ref
    assert is_reference(destination_ref) and destination_ref != ref
    refute Map.has_key?(state.session_data, :zone_key)

    assert {:noreply, ^state} =
             Connection.handle_info(
               {:ability_slots_changed, ref, [21806], [{:server_item_add, <<0>>}]},
               state
             )

    {:reply_multi_world_encrypted, _p, state} = WorldEntryHandler.handle(<<>>, state)
    assert state.session_data.entered_map_entry_ref == destination_ref
    assert Instance.player_count({@world, 1}) == 1
    # (a world change gives the player's unit its other id, `EntityId.next_player/1`)
    guid = state.session_data.entity_guid
    assert {:ok, %{position: {6.0, 2.0, 3.0}, health: h, max_health: h}} = Instance.get_entity({@world, 1}, guid)
    assert h == PlayerProperties.max_health(PlayerProperties.for_character(character, []))

    state = Connection.leave_world(state)
    refute Map.has_key?(state.session_data, :map_entry_ref)
    assert Instance.player_count({@world, 1}) == 0
  end

  @tag :database_ability_store
  test "a reset is refused between the login bars and zone admission, then updates the live build",
       %{character: character, state: state} do
    original = save_pre_reset_build(character.id)
    old_bar = encoded_first_bar(original, character.level)

    assert {:reply_multi_world_encrypted, packets, state} = select(character, state)
    assert old_bar in packets
    assert WorldManager.get_session_by_character(character.id) == nil
    assert %{timer: timer} = state.session_data.ability_entry

    # The client may repeat selection while loading, but it still has the original deadline.
    assert {:reply_multi_world_encrypted, packets, state} = select(character, state)
    assert old_bar in packets
    assert %{timer: ^timer} = state.session_data.ability_entry
    refute Connection.ability_entry_expired?(state)

    assert {:error, :zone_unavailable} = Portal.ability_command(character.id, {:reset, :sets})
    assert ActionSets.load(character.id) == original

    assert {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    refute Process.read_timer(timer)
    assert :ok = Portal.ability_command(character.id, {:reset, :sets})
    assert ActionSets.load(character.id).sets == %{}

    starter = AbilityPackets.default_action_set(character)
    updated_set = %{ActionSets.empty_set() | slots: starter}
    {:server_action_set, refreshed_bar} =
      encoded_first_bar(%{original | sets: %{0 => updated_set}}, character.level)

    ref = state.session_data.map_entry_ref
    assert_receive {:ability_slots_changed, ^ref, nil, packets}
    assert {:server_action_set, refreshed_bar} in packets

    shortcut = %ClientNonSpellActionSetChanges{
      action_bar_index: 12,
      shortcut_type: 3,
      object_id: 26,
      spec_index: 0
    }

    guid = EntityId.player(character.id)
    Instance.spec_request({@world, 1}, guid, {:shortcut, shortcut})
    assert {:ok, _entity} = Instance.get_entity({@world, 1}, guid)
    assert ActionSets.load(character.id).sets[0] == %{updated_set | shortcuts: %{12 => {3, 26}}}
    _state = Connection.leave_world(state)
  end

  @tag :database_ability_store
  test "character select can retry after a reset reserved just before login",
       %{character: character, state: state} do
    original = save_pre_reset_build(character.id)
    old_bar = encoded_first_bar(original, character.level)
    test = self()
    barrier = make_ref()

    # Pause the portal after it has claimed the edit and read the saved sets,
    # but before its delete transaction. Ecto has checked the shared connection back in.
    :ok =
      :telemetry.attach(
        barrier,
        Repo.config()[:telemetry_prefix] ++ [:query],
        &__MODULE__.pause_after_reset_read/4,
        barrier
      )

    on_exit(fn -> :telemetry.detach(barrier) end)

    reset =
      Task.async(fn ->
        Process.put(barrier, test)
        Portal.ability_command(character.id, {:reset, :sets})
      end)

    assert_receive {^barrier, :admin_reserved}, 1_000
    assert {:reply_world_encrypted, :server_character_select_fail, _packet, ^state} =
             select(character, state)
    assert ActionSets.load(character.id) == original

    send(reset.pid, {barrier, :finish_reset})
    assert :ok = Task.await(reset)

    assert {:reply_multi_world_encrypted, packets, state} = select(character, state)
    refute old_bar in packets

    starter = %{ActionSets.empty_set() | slots: AbilityPackets.default_action_set(character)}
    assert encoded_first_bar(%{original | sets: %{0 => starter}}, character.level) in packets

    assert {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert ActionSets.load(character.id).sets == %{}
    _state = Connection.leave_world(state)
  end

  @tag :database_ability_store
  test "abandoning character select releases the load and cannot admit the old map",
       %{character: character, state: state} do
    save_pre_reset_build(character.id)
    assert {:reply_multi_world_encrypted, _packets, state} = select(character, state)

    state = Connection.leave_world(state)
    assert :ok = Portal.ability_command(character.id, {:reset, :sets})
    assert ActionSets.load(character.id).sets == %{}
    assert {:error, :no_character_selected} = WorldEntryHandler.handle(<<>>, state)
    assert WorldManager.get_session_by_character(character.id) == nil
  end

  @tag :database_ability_store
  test "an exited connection releases its build claim before the loading deadline",
       %{character: character, state: state} do
    save_pre_reset_build(character.id)
    test = self()

    connection =
      Task.async(fn ->
        assert {:reply_multi_world_encrypted, _packets, loading} = select(character, state)
        send(test, {:loading, self(), loading.session_data.ability_entry.timer})

        # Leave without running either the explicit logout or the timeout callback.
        receive do
          :exit -> :ok
        end
      end)

    owner = connection.pid
    assert_receive {:loading, ^owner, timer}, 1_000
    assert is_integer(Process.read_timer(timer))
    assert [{^owner, nil}] = Registry.lookup(AbilityEntryGuard, character.id)
    assert {:error, :zone_unavailable} = Portal.ability_command(character.id, {:reset, :sets})

    send(owner, :exit)
    assert :ok = Task.await(connection)
    TestHelpers.wait_until(fn -> Registry.lookup(AbilityEntryGuard, character.id) == [] end)

    assert :ok = Portal.ability_command(character.id, {:reset, :sets})
    assert ActionSets.load(character.id).sets == %{}
    assert WorldManager.get_session_by_character(character.id) == nil
  end

  @tag :database_ability_store
  test "an expired selection releases a live connection's claim and rejects its late entry",
       %{character: character, state: state} do
    save_pre_reset_build(character.id)
    test = self()

    first =
      Task.async(fn ->
        assert {:reply_multi_world_encrypted, _packets, loading} = select(character, state)
        assert %{character_id: id, timer: timer} = loading.session_data.ability_entry
        assert id == character.id
        assert is_integer(Process.read_timer(timer))
        send(test, :first_selection_waiting)
        TestHelpers.stand_by(character.id)

        receive do
          :expire_selection -> :ok
        end

        # Shorten this attempt's timer so the deadline passes while the owner is still
        # alive. Model a client acknowledgment being handled before the timeout.
        assert is_integer(Process.cancel_timer(timer))
        timer = :erlang.start_timer(0, self(), :ability_entry)
        loading = put_in(loading.session_data.ability_entry.timer, timer)
        assert_receive {:timeout, ^timer, :ability_entry} = timeout, 1_000
        assert {:error, :ability_entry_expired} = WorldEntryHandler.handle(<<>>, loading)

        assert {:stop, :normal, expired} = Connection.handle_info(timeout, loading)
        assert expired.session_data.disconnect_reason == :ability_entry_timeout

        send(test, :first_selection_expired)

        receive do
          :late_entry -> WorldEntryHandler.handle(<<>>, expired)
        end
      end)

    assert_receive :first_selection_waiting, 1_000
    assert {:error, :zone_unavailable} = Portal.ability_command(character.id, {:reset, :sets})

    assert {:reply_world_encrypted, :server_character_select_fail, _packet, ^state} =
             select(character, state)

    send(first.pid, :expire_selection)
    assert_receive :first_selection_expired, 1_000
    assert Process.alive?(first.pid)
    assert :ok = Portal.ability_command(character.id, {:reset, :sets})
    assert {:reply_multi_world_encrypted, _packets, retry} = select(character, state)
    assert %{timer: retry_timer} = retry.session_data.ability_entry

    send(first.pid, :late_entry)
    assert {:error, :no_character_selected} = Task.await(first)
    assert WorldManager.get_session_by_character(character.id) == nil

    assert {:reply_multi_world_encrypted, _packets, entered} = WorldEntryHandler.handle(<<>>, retry)
    refute Process.read_timer(retry_timer)

    assert {:noreply, ^entered} =
             Connection.handle_info({:timeout, retry_timer, :ability_entry}, entered)

    assert ActionSets.load(character.id).sets == %{}
    _state = Connection.leave_world(entered)
  end

  @doc false
  def pause_after_reset_read(_event, _measurements, %{source: "character_action_sets"}, barrier) do
    if test = Process.delete(barrier) do
      send(test, {barrier, :admin_reserved})

      receive do
        {^barrier, :finish_reset} -> :ok
      end
    end
  end

  def pause_after_reset_read(_event, _measurements, _metadata, _barrier), do: :ok

  defp select(character, state), do: CharacterSelectHandler.handle(<<character.id::little-64>>, state)

  defp save_pre_reset_build(character_id) do
    set = %{ActionSets.empty_set() | slots: %{4 => 18309}, amps: [23]}
    state = %{ActionSets.new_state() | sets: %{0 => set}}
    :ok = ActionSets.save(character_id, state)
    state
  end

  defp encoded_first_bar(state, level) do
    state
    |> AbilityPackets.action_set_packet(0, level)
    |> AbilityPackets.encode()
  end
end
