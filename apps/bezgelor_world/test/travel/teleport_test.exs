defmodule BezgelorWorld.Travel.TeleportTest do
  @moduledoc """
  Teleport end to end through the real handlers (NexusForever Player.TeleportTo):
  character select, world entry, teleport within a world and to another world,
  re-entry on ClientEnteredWorld, and the GM chat command. The test process is
  the player's connection.
  """
  use BezgelorDb.DataCase

  import Ecto.Query, only: [from: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, ActionSets, CharacterBuffs, Characters, Realms}
  alias BezgelorProtocol.{Connection, PacketReader, PacketWriter, Teleport}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Death, Instances, WorldManager}
  alias BezgelorWorld.Handler.{ClientChatHandler, ClientCheatHandler}
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Social.Friends
  alias BezgelorWorld.Spell.{CarriedBuffs, Caster, Vital}
  alias BezgelorWorld.TestHelpers
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # Small real worlds (World table entries without creature spawns).
  @world_a 625
  @world_b 170
  @flask 52_848
  # "To the Pain - Cooldown", a persistent buff of 2 minutes.
  @short 41_138
  @licence 77_503
  @protogames_academy 3173
  # Palaver Point (Map\MordechaiReturns): no creature spawns, no zone map.
  @palaver_point 3519

  setup context do
    {:ok, account} =
      Accounts.create_account("tele#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "TeleRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Teletester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: Map.get(context, :class, 1),
        faction_id: 167,
        world_id: @world_a,
        world_zone_id: 0,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    on_exit(fn ->
      for world <- [@world_a, @world_b], do: InstanceSupervisor.stop_instance(world, 1)
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, character: character, state: state}
  end

  # Character select + ClientEnteredWorld, as the client does at login.
  defp log_in(state, character) do
    {:reply_multi_world_encrypted, packets, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    assert [{:server_world_enter, _} | _] = packets
    # At login: ServerPlayerCreate and ServerQuestInit both in the map entry, before the
    # client reports it entered the world (its communicator calls read the quest log then).
    assert :server_player_create in opcodes(packets)
    assert :server_quest_list in opcodes(packets)
    {:reply_multi_world_encrypted, entry, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(entry)
    refute :server_quest_list in opcodes(entry)
    state
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    state
  end

  defp opcodes(packets), do: Enum.map(packets, &elem(&1, 0))

  defp quiet(fun) do
    {result, _log} = ExUnit.CaptureLog.with_log(fun)
    result
  end

  # ServerChangeWorld: WorldId 15 bits, then position, yaw, pitch floats.
  defp change_world(packets) do
    {:server_world_enter, payload} = List.keyfind(packets, :server_world_enter, 0)
    <<bits::little-176>> = payload <> <<0::size(176 - bit_size(payload))>>
    import Bitwise
    world_id = bits &&& 0x7FFF

    <<x::little-float-32, y::little-float-32, z::little-float-32, yaw::little-float-32>> =
      <<bits >>> 15::little-128>>

    %{world_id: world_id, position: {x, y, z}, yaw: yaw}
  end

  defp close?({a, b, c}, {x, y, z}), do: abs(a - x) + abs(b - y) + abs(c - z) < 0.01

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, _data}} -> send(test, {:other_got, opcode})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  test "teleport within the same open world: moved in place behind a loading screen, no world change",
       %{character: character, state: state} do
    state = log_in(state, character)
    guid = EntityId.player(character.id)
    zone = {@world_a, 1}

    other = %Entity{
      guid: EntityId.player(character.id + 1_000_000),
      type: :player,
      name: "O",
      level: 1,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0}
    }

    :ok = Instance.enter(zone, other, %{character | id: character.id + 1_000_000, name: "O"}, fake_connection())

    destination = {100.0, 50.0, -200.0}

    assert {:ok, packets, state} =
             Teleport.teleport_to(state, %{
               world_id: @world_a,
               position: destination,
               rotation: {1.5, 0.0, 0.0},
               source: :recall
             })

    # No ServerChangeWorld, so no ServerPlayerCreate and no CharacterCreated in the client
    # (the Welcome window): control taken, the unit put down, the loading screen, control back.
    assert [
             :server_movement_control_remove,
             :server_entity_command,
             :server_loading_screen,
             :server_movement_control,
             :server_game_camera_rotation
           ] = opcodes(packets)

    # The camera looks the way the player was turned, a little down.
    {:server_game_camera_rotation, <<1.5::float-little-32, pitch::float-little-32>>} = List.last(packets)
    assert pitch < 0

    # A door between two places the client has loaded (`loading_screen: false`) cuts from one to the other.
    near = %{world_id: @world_a, position: {90.0, 50.0, -200.0}, rotation: {1.5, 0.0, 0.0}, loading_screen: false, source: :objective}
    assert {:ok, cut, _state} = Teleport.teleport_to(state, near)

    assert [:server_movement_control_remove, :server_entity_command, :server_movement_control] =
             opcodes(cut)

    assert {:ok, _, state} =
             Teleport.teleport_to(state, %{
               world_id: @world_a,
               position: destination,
               rotation: {1.5, 0.0, 0.0},
               source: :recall
             })

    {:server_entity_command, command} = List.keyfind(packets, :server_entity_command, 0)
    # The player's own unit (guid in the first 32 bits); the encoding is oracle-tested
    # in bezgelor_protocol's travel_packets_test.exs.
    assert <<^guid::little-32, _::binary>> = command

    # The other player sees it move; nobody sees it go.
    assert_receive {:other_got, :server_entity_command}
    refute_received {:other_got, :server_entity_destroy}

    # Still in the same zone instance, at the destination, nothing pending.
    assert {:ok, %Entity{position: ^destination, rotation: {1.5, +0.0, +0.0}}} = Instance.get_entity(zone, guid)
    assert Instance.player_count(zone) == 2
    refute Map.has_key?(state.session_data, :pending_teleport)
    assert state.session_data.world_id == @world_a
    assert state.session_data.entity.position == destination

    saved = Characters.get_character(character.id)
    assert {saved.world_id, saved.location_x} == {@world_a, 100.0}

    # The next teleport needs no ClientEnteredWorld first.
    assert {:ok, plain, _state} = Teleport.teleport_to(state, %{world_id: @world_a, position: {0.0, 0.0, 0.0}})
    # No rotation named: the camera stays as it is.
    refute :server_game_camera_rotation in opcodes(plain)
  end

  test "a mounted player takes the full world change" do
    session = %{world_id: @world_a, entity_guid: 5, instance_id: 1}
    location = %{world_id: @world_a, position: {0.0, 0.0, 0.0}, instance_id: 1, instance: nil}
    assert Teleport.in_world?(session, location)
    refute Teleport.in_world?(Map.put(session, :mount_guid, 6), location)
    refute Teleport.in_world?(session, %{location | world_id: @world_b})
    refute Teleport.in_world?(%{session | instance_id: 7}, %{location | instance_id: 7})
    refute Teleport.in_world?(session, Map.put(location, :world_change, true))
  end

  test "a rider whose trip keeps the mount is moved in place in the open world only" do
    session = %{world_id: @world_a, entity_guid: 5, instance_id: 1, mount_guid: 6}
    location = %{world_id: @world_a, position: {0.0, 0.0, 0.0}, instance_id: 1, instance: nil, keep_mount: true}
    assert Teleport.in_world?(session, location)
    refute Teleport.in_world?(session, %{location | world_id: @world_b})
    refute Teleport.in_world?(%{session | instance_id: 7}, %{location | instance_id: 7})
    refute Teleport.in_world?(session, Map.put(location, :world_change, true))
  end

  test "teleport within the same world with world_change: leaves the instance, re-adds the player in NexusForever order",
       %{character: character, state: state} do
    state = log_in(state, character)
    guid = EntityId.player(character.id)
    zone = {@world_a, 1}
    assert Instance.player_count(zone) == 1

    # Another player in the zone sees the teleporting player go.
    other = %Entity{
      guid: EntityId.player(character.id + 1_000_000),
      type: :player,
      name: "O",
      level: 1,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0}
    }

    :ok =
      Instance.enter(
        zone,
        other,
        %{character | id: character.id + 1_000_000, name: "O"},
        fake_connection()
      )

    destination = {100.0, 50.0, -200.0}

    assert {:ok, packets, state} =
             Teleport.teleport_to(state, %{
               world_id: @world_a,
               position: destination,
               rotation: {1.5, 0.0, 0.0},
               world_change: true
             })

    # SetControl(null), then OnAddToMap's packets from ServerChangeWorld on.
    assert [
             :server_movement_control_remove,
             :server_world_enter,
             :server_character_flags_updated,
             :server_entity_create,
             :server_set_unit_path_type,
             :server_player_changed,
             :server_time_of_day,
             :server_path_initialise,
             :server_housing_basics,
             :server_housing_neighbours,
             :server_instance_settings,
             :server_movement_control,
             # CostumeManager / Account.CostumeManager.SendInitialPackets
             :server_costume_list,
             :server_costume_item_list,
             # No ServerPlayerCreate after login (its CharacterCreated event opens the
             # Welcome window).
             :server_titles | _spells
           ] = opcodes(packets)

    refute :server_player_create in opcodes(packets)

    assert %{world_id: @world_a, position: pos, yaw: 1.5} = change_world(packets)
    assert close?(pos, destination)

    assert_receive {:other_got, :server_entity_destroy}

    assert Instance.get_entity(zone, guid) == :error or
             Instance.get_entity(zone, guid) == {:error, :not_found}

    assert state.session_data.pending_teleport
    refute Map.has_key?(state.session_data, :world_id)

    # The destination is saved before the client loads.
    saved = Characters.get_character(character.id)
    assert {saved.world_id, saved.location_x} == {@world_a, 100.0}

    # A second teleport while loading: InstanceTransferPending.
    assert {:error, :pending, [{:server_generic_error, <<0x7F>>}], ^state} =
             Teleport.teleport_to(state, %{world_id: @world_b, position: {0.0, 0.0, 0.0}})

    # ClientEnteredWorld: back in the instance at the destination.
    state = enter_world(state)
    refute Map.has_key?(state.session_data, :pending_teleport)
    assert state.session_data.world_id == @world_a
    guid = state.session_data.entity_guid
    assert {:ok, %Entity{position: ^destination}} = Instance.get_entity(zone, guid)
    assert Instance.player_count(zone) == 2
  end

  test "teleport to another world: leaves the old instance and joins the new one on entry",
       %{character: character, state: state} do
    state = log_in(state, character)

    assert {:ok, packets, state} =
             Teleport.teleport_to(state, %{world_id: @world_b, position: {-5.0, 1.0, 7.0}})

    assert %{world_id: @world_b} = change_world(packets)
    assert Instance.player_count({@world_a, 1}) == 0
    # The character goes with the client: no ServerPlayerCreate (CharacterCreated, the
    # Welcome window) after login.
    refute :server_player_create in opcodes(packets)

    # Re-entry: no ServerQuestInit either (it re-runs the episodes: "Episode Unlocked").
    {:reply_multi_world_encrypted, entry, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(entry)
    refute :server_quest_list in opcodes(entry)
    refute :server_spec_changed in opcodes(entry)
    assert state.session_data.world_id == @world_b
    guid = state.session_data.entity_guid
    assert {:ok, %Entity{position: {-5.0, 1.0, 7.0}}} = Instance.get_entity({@world_b, 1}, guid)
    assert Instance.player_count({@world_a, 1}) == 0

    # Logging out afterwards saves the new world.
    _state = Connection.leave_world(state)
    assert Characters.get_character(character.id).world_id == @world_b
  end

  # The client's player frame binds its buff bars to the player's unit when its id is another one than before
  # (`BezgelorCore.EntityId`): with one id for the whole session no buff icon showed after a change of world.
  describe "the player's unit id" do
    defp changed_to(packets) do
      {:server_player_changed, <<guid::little-32, _::bitstring>>} = List.keyfind(packets, :server_player_changed, 0)
      guid
    end

    defp to(world), do: %{world_id: world, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, source: :ship}

    test "is the other one in the next world and the first again at home; the zones and the session agree",
         %{character: character, state: state} do
      state = log_in(state, character)
      first = state.session_data.entity_guid
      assert first == EntityId.player(character.id)

      {:ok, out, state} = Teleport.teleport_to(state, to(@world_b))
      second = changed_to(out)
      assert second != first
      assert EntityId.character_id(second) == character.id
      assert Instance.get_entity({@world_a, 1}, first) == :error

      state = enter_world(state)
      assert state.session_data.entity_guid == second
      assert {:ok, %Entity{guid: ^second}} = Instance.get_entity({@world_b, 1}, second)

      {:ok, home, state} = Teleport.teleport_to(state, to(@world_a))
      assert changed_to(home) == first
      state = enter_world(state)
      assert state.session_data.entity_guid == first
      assert {:ok, %Entity{guid: ^first}} = Instance.get_entity({@world_a, 1}, first)
      assert Instance.get_entity({@world_b, 1}, second) == :error
    end

    test "is the other one after a world change into the same world, and the same after a move within it",
         %{character: character, state: state} do
      state = log_in(state, character)
      first = state.session_data.entity_guid

      {:ok, moved, state} = Teleport.teleport_to(state, to(@world_a))
      refute List.keymember?(moved, :server_player_changed, 0)
      assert EntityId.player(character.id) == first

      {:ok, reloaded, state} = Teleport.teleport_to(state, Map.put(to(@world_a), :world_change, true))
      second = changed_to(reloaded)
      assert second != first
      state = enter_world(state)
      assert state.session_data.entity_guid == second
      assert {:ok, _} = Instance.get_entity({@world_a, 1}, second)
      assert Instance.get_entity({@world_a, 1}, first) == :error
    end

    test "stays when a teleport is refused", %{character: character, state: state} do
      state = log_in(state, character)
      first = EntityId.player(character.id)
      assert {:error, :invalid_world, [], _state} = Teleport.teleport_to(state, to(999_999))
      assert EntityId.player(character.id) == first
      assert {:ok, _} = Instance.get_entity({@world_a, 1}, first)
    end

    test "stays when a second world change is refused while the first one loads", %{character: character, state: state} do
      state = log_in(state, character)
      {:ok, one, state} = Teleport.teleport_to(state, to(@world_b))
      assert {:error, :pending, _packets, ^state} = Teleport.teleport_to(state, to(@palaver_point))
      assert EntityId.player(character.id) == changed_to(one)
      assert enter_world(state).session_data.entity_guid == changed_to(one)
    end

    test "another connection cannot take the unit out or finish its transfer", %{
      character: character,
      state: state
    } do
      state = log_in(state, character)
      guid = state.session_data.entity_guid
      other = Task.async(fn -> Teleport.teleport_to(state, to(@world_b)) end)
      assert {:error, :not_in_world, [], ^state} = Task.await(other)
      assert {:ok, _} = Instance.get_entity({@world_a, 1}, guid)
      assert EntityId.player(character.id) == guid

      {:ok, _, loading} = Teleport.teleport_to(state, to(@world_b))
      other = Task.async(fn -> WorldEntryHandler.handle(<<>>, loading) end)
      assert {:error, :stale_transfer} = Task.await(other)
      stale = put_in(loading.session_data.map_entry_ref, make_ref())
      assert {:error, :stale_transfer} = WorldEntryHandler.handle(<<>>, stale)
      assert enter_world(loading).session_data.entity_guid == EntityId.other(guid)
    end

    # Both connections enter through the handlers. Keep the first alive so a delayed
    # objective can run in the process that owned the original unit.
    defp replace_connection(state, character) do
      parent = self()

      old =
        Task.async(fn ->
          original = log_in(state, character)
          send(parent, {:registered, self()})
          TestHelpers.stand_by(character.id)

          receive do
            {:run_old, fun} -> fun.(original)
          end
        end)

      pid = old.pid
      assert_receive {:registered, ^pid}, 5_000
      assert WorldManager.get_session(state.session_data.account_id).connection_pid == pid
      current = log_in(state, character)
      assert WorldManager.get_session(state.session_data.account_id).connection_pid == self()
      {old, current}
    end

    test "a replaced connection cannot move the current unit in place", ctx do
      {old, current} = replace_connection(ctx.state, ctx.character)
      guid = current.session_data.entity_guid
      position = current.session_data.entity.position
      target = %{to(@world_a) | source: :objective}
      send(old.pid, {:run_old, fn state -> Teleport.teleport_to(state, target) end})
      result = Task.await(old)
      assert {:ok, %{position: ^position}} = Instance.get_entity({@world_a, 1}, guid)
      saved = Characters.get_character(ctx.character.id)
      assert {saved.location_x, saved.location_y, saved.location_z} == position
      assert {:error, :not_in_world, [], _} = result
    end

    test "a replaced connection cannot change the destination or id while its successor loads", ctx do
      {old, current} = replace_connection(ctx.state, ctx.character)
      first = current.session_data.entity_guid
      assert {:ok, packets, loading} = Teleport.teleport_to(current, to(@world_b))
      guid = changed_to(packets)
      assert Instance.get_entity({@world_a, 1}, first) == :error
      assert Instance.get_entity({@world_a, 1}, guid) == :error

      target = %{to(@palaver_point) | position: {7.0, 8.0, 9.0}, source: :objective}
      send(old.pid, {:run_old, fn state -> Teleport.teleport_to(state, target) end})
      result = Task.await(old)
      assert EntityId.player(ctx.character.id) == guid
      saved = Characters.get_character(ctx.character.id)
      assert saved.world_id == @world_b
      assert {saved.location_x, saved.location_y, saved.location_z} == to(@world_b).position
      assert {:error, :not_in_world, [], _} = result
      assert enter_world(loading).session_data.entity_guid == guid
      assert {:ok, %{position: {1.0, 2.0, 3.0}}} = Instance.get_entity({@world_b, 1}, guid)
    end

    test "a late logout cannot overwrite the replacement's pending destination", ctx do
      {old, current} = replace_connection(ctx.state, ctx.character)
      assert {:ok, packets, loading} = Teleport.teleport_to(current, to(@world_b))
      send(old.pid, {:run_old, &Connection.leave_world/1})
      Task.await(old)
      saved = Characters.get_character(ctx.character.id)
      assert saved.world_id == @world_b
      assert {saved.location_x, saved.location_y, saved.location_z} == to(@world_b).position
      assert enter_world(loading).session_data.entity_guid == changed_to(packets)
    end

    test "logging out a replacement and playing another character cannot revive the first visit", ctx do
      {old, current} = replace_connection(ctx.state, ctx.character)
      assert {:ok, _, loading} = Teleport.teleport_to(current, to(@world_b))
      loading |> enter_world() |> Connection.leave_world()

      account = ctx.state.session_data.account_id
      other = create_character!(account, %{world_id: @world_a, world_zone_id: 0})
      second = log_in(ctx.state, other)
      send(old.pid, {:run_old, &Connection.leave_world/1})
      Task.await(old)

      saved = Characters.get_character(ctx.character.id)
      assert saved.world_id == @world_b
      assert {saved.location_x, saved.location_y, saved.location_z} == to(@world_b).position
      assert WorldManager.get_session(account).character_id == other.id
      Connection.leave_world(second)
    end

    test "a login cannot enter on an id different from the one announced at selection", ctx do
      current = log_in(ctx.state, ctx.character)
      parent = self()

      login =
        Task.async(fn ->
          {:reply_multi_world_encrypted, packets, selected} =
            CharacterSelectHandler.handle(<<ctx.character.id::little-64>>, ctx.state)

          send(parent, {:selected, changed_to(packets)})

          receive do
            :enter -> WorldEntryHandler.handle(<<>>, selected)
          end
        end)

      first = current.session_data.entity_guid
      TestHelpers.stand_by(ctx.character.id)
      assert_receive {:selected, ^first}, 5_000
      assert {:ok, packets, loading} = Teleport.teleport_to(current, to(@world_b))
      refute changed_to(packets) == first
      send(login.pid, :enter)
      assert {:error, :stale_transfer} = Task.await(login)
      assert WorldManager.get_session(ctx.state.session_data.account_id).connection_pid == self()
      assert enter_world(loading).session_data.entity_guid == changed_to(packets)
    end

    # A quest vehicle is requested by the zone and flown by the connection. A
    # world change can already be ahead of that request in the connection's mailbox.
    defp stinger_ride(state) do
      unit = %{position: {4619.56, -846.473, -2291.065}}
      flight = BezgelorWorld.VehicleRoutes.flight(51, 20_169, 288, unit)
      {:vehicle_route, Map.put(flight, :map_entry_ref, state.session_data.map_entry_ref)}
    end

    test "a queued quest ride cannot start while a world change is loading", ctx do
      state = log_in(ctx.state, ctx.character)
      ride = stinger_ride(state)
      assert {:ok, _, loading} = Teleport.teleport_to(state, to(@world_b))
      assert {:noreply, ^loading} = Connection.handle_info(ride, loading)
    end

    test "a queued quest ride cannot take a player back to the old route after entry", ctx do
      state = log_in(ctx.state, ctx.character)
      ride = stinger_ride(state)
      assert {:ok, _, loading} = Teleport.teleport_to(state, to(@world_b))
      entered = %{enter_world(loading) | client: self()}
      assert {:noreply, ^entered} = Connection.handle_info(ride, entered)
      assert {:ok, %{position: {1.0, 2.0, 3.0}}} = Instance.get_entity({@world_b, 1}, entered.session_data.entity_guid)
    end

    test "an admitted player can start a ride from the current visit", ctx do
      state = %{log_in(ctx.state, ctx.character) | client: self()}
      assert {:noreply, riding} = Connection.handle_info(stinger_ride(state), state)
      assert riding.session_data.taxi_flight.guid == state.session_data.entity_guid
      Connection.leave_world(riding)
    end

    test "a waiting login expires even when two world changes restore its announced id", ctx do
      current = log_in(ctx.state, ctx.character)
      first = current.session_data.entity_guid
      parent = self()

      login =
        Task.async(fn ->
          {:reply_multi_world_encrypted, packets, selected} =
            CharacterSelectHandler.handle(<<ctx.character.id::little-64>>, ctx.state)

          send(parent, {:selected, changed_to(packets)})

          receive do
            :enter -> WorldEntryHandler.handle(<<>>, selected)
          end
        end)

      TestHelpers.stand_by(ctx.character.id)
      assert_receive {:selected, ^first}, 5_000
      assert {:ok, packets, loading} = Teleport.teleport_to(current, to(@world_b))
      refute changed_to(packets) == first
      current = enter_world(loading)
      reload = Map.put(to(@world_b), :world_change, true)
      assert {:ok, packets, loading} = Teleport.teleport_to(current, reload)
      assert changed_to(packets) == first
      assert enter_world(loading).session_data.entity_guid == first

      send(login.pid, :enter)
      assert {:error, :stale_transfer} = Task.await(login)
      assert WorldManager.get_session(ctx.state.session_data.account_id).connection_pid == self()
      assert Instance.player_count({@world_a, 1}) == 0
      assert Instance.player_count({@world_b, 1}) == 1
      assert {:ok, %{position: {1.0, 2.0, 3.0}}} = Instance.get_entity({@world_b, 1}, first)
    end

    test "a zone that ends while the client loads it: the client's id is the one the session keeps",
         %{character: character, state: state} do
      state = log_in(state, character)
      {:ok, out, state} = Teleport.teleport_to(state, to(@world_b))
      InstanceSupervisor.stop_instance(@world_b, 1)
      state = quiet(fn -> enter_world(state) end)
      assert state.session_data.entity_guid == changed_to(out)
      assert EntityId.player(character.id) == changed_to(out)
    end
  end

  # World A with the event 154 at the character's place, running, and the character in it.
  defp log_in_to_event(state, character) do
    events =
      BezgelorWorld.PublicEvent.Definitions.parse(%{
        "events" => [
          %{
            "id" => 154,
            "start" => %{"kind" => "script"},
            "anchor" => [10.0, 20.0, 30.0],
            "radius" => 40,
            "units" => [%{"objective" => 371, "creature_ids" => [12_526]}],
            "cooldown_ms" => 600_000
          }
        ]
      })

    {:ok, _pid} =
      InstanceSupervisor.start_instance(@world_a, 1, %{
        id: @world_a,
        name: "Teleport test",
        public_events: Map.values(events)
      })

    state = log_in(state, character)
    assert :ok = Instance.activity({@world_a, 1}, {:start, 154, :gm})
    assert_receive {:"$gen_cast", {:send_packet, :server_public_event_start, _}}, 2_000
    state
  end

  # The leave message of event 154 is among `packets`, before the change of world.
  defp assert_left_first(packets) do
    leave = %BezgelorProtocol.Packets.World.ServerPublicEventLeave{event_id: 154, reason: 3}
    {:ok, writer} = leave.__struct__.write(leave, PacketWriter.new())
    left = {:server_public_event_leave, PacketWriter.to_binary(writer)}

    assert left in packets, inspect(opcodes(packets))
    order = opcodes(packets)

    assert Enum.find_index(order, &(&1 == :server_public_event_leave)) <
             Enum.find_index(order, &(&1 == :server_world_enter))
  end

  # The client's change of world (0x1403b6de0) resets its public events without telling its tracker, and it
  # refuses a leave message for an event that is not running: the leave has to come first (issue 1329).
  test "teleport to another world: the client is told it left the public event before it changes world",
       %{character: character, state: state} do
    state = log_in_to_event(state, character)

    {:ok, packets, _state} =
      Teleport.teleport_to(state, %{world_id: @world_b, position: {1.0, 2.0, 3.0}})

    assert_left_first(packets)
  end

  test "a world change back into the same instance: the event is left first, and starts again on entry",
       %{character: character, state: state} do
    state = log_in_to_event(state, character)

    {:ok, packets, state} =
      Teleport.teleport_to(state, %{
        world_id: @world_a,
        position: {12.0, 20.0, 30.0},
        world_change: true
      })

    assert_left_first(packets)
    refute_received {:"$gen_cast", {:send_packet, :server_public_event_start, _}}

    enter_world(state)
    assert Map.has_key?(Instance.scripts({@world_a, 1}, :public_events), 154)
    assert_receive {:"$gen_cast", {:send_packet, :server_public_event_start, _}}, 5_000
  end

  test "the number the client draws its rotating quests from stays the one of the login",
       %{character: character, state: state} do
    state = log_in(state, character)
    guid = EntityId.player(character.id)
    assert state.session_data.daily_seed == QuestLog.daily_seed()
    assert zone_seed(@world_a, guid) == state.session_data.daily_seed

    # As for a player who logged in before the last 10:00 UTC reset.
    state = put_in(state.session_data.daily_seed, 4_711)

    assert {:ok, _packets, state} =
             Teleport.teleport_to(state, %{world_id: @world_b, position: {-5.0, 1.0, 7.0}})

    state = enter_world(state)
    assert state.session_data.daily_seed == 4_711
    assert zone_seed(@world_b, state.session_data.entity_guid) == 4_711

    # The next login sends the day's.
    state = Connection.leave_world(state)
    state = log_in(state, Characters.get_character(character.id))
    assert zone_seed(state.session_data.world_id, state.session_data.entity_guid) == QuestLog.daily_seed()
  end

  test "a new quest day reaches a player who is online: packet, log and session, once", %{character: character, state: state} do
    state = log_in(state, character)
    guid = state.session_data.entity_guid
    assert zone_seed(@world_a, guid) == QuestLog.daily_seed()

    # Wednesday 23 December 2026: the daily and the weekly quests reset. A past day: on the real one nothing is new.
    now = ~U[2026-12-23 10:00:05Z]
    seed = QuestLog.daily_seed(now)
    BezgelorWorld.Quest.DayReset.check(now)
    assert zone_seed(@world_a, guid) == seed
    assert_receive {:daily_seed, ^seed}
    payload = <<seed::little-64, 3>>
    assert_receive {:"$gen_cast", {:send_packet, :server_quest_periodic_reset, ^payload}}
    assert {:noreply, %{session_data: %{daily_seed: ^seed}}} = Connection.handle_info({:daily_seed, seed}, state)

    BezgelorWorld.Quest.DayReset.check(now)
    assert zone_seed(@world_a, guid) == seed
    refute_received {:daily_seed, _}
  end

  defp zone_seed(world, guid) do
    {:ok, zone} = InstanceSupervisor.get_or_start_instance(world, 1)
    :sys.get_state(zone).player_info[guid].quests.seed
  end

  for {class, resource, grant} <- [{2, "Volatility", 37.0}, {3, "Psi", 3.0}] do
    @tag class: class
    test "a full world transfer discards #{resource} and its decay clock",
         %{character: character, state: state} do
      state = log_in(state, character)
      guid = EntityId.player(character.id)
      source = {@world_a, 1}
      source_zone = Instance.via_tuple(@world_a, 1)
      destination_zone = Instance.via_tuple(@world_b, 1)

      # Exercise transfer with both timestamps present. The combat tests cover how the
      # exit timestamp is recorded; this fixture does not need a combat encounter.
      exited_at = System.monotonic_time(:millisecond) - 1_000

      :sys.replace_state(source_zone, fn zone ->
        put_in(zone.player_info[guid][:left_combat_at], exited_at)
      end)

      assert resource_updates(take_stat_packets(), guid) == []
      Instance.change_vital(source, guid, 6, unquote(grant))

      grant = unquote(grant)

      assert %{vitals: %{6 => ^grant}, resource_gained_at: gained_at, left_combat_at: ^exited_at} =
               GenServer.call(source_zone, :get_state).player_info[guid]

      assert gained_at > exited_at
      assert resource_updates(take_stat_packets(), guid) == [grant]

      assert {:ok, transfer, state} =
               Teleport.teleport_to(state, %{world_id: @world_b, position: {-5.0, 1.0, 7.0}})

      assert %{world_id: @world_b} = change_world(transfer)
      assert :error = Instance.get_entity(source, guid)
      refute Map.has_key?(GenServer.call(source_zone, :get_state).player_info, guid)

      assert {:reply_multi_world_encrypted, entry, state} = WorldEntryHandler.handle(<<>>, state)
      assert {:server_player_entered_world, _} = List.last(entry)
      assert state.session_data.world_id == @world_b
      guid = state.session_data.entity_guid
      destination = GenServer.call(destination_zone, :get_state)
      assert_fresh_builder_state(destination, guid)
      assert resource_updates(transfer ++ entry ++ take_stat_packets(), guid) == []

      # Move only the entry time past the grace period and run an actual one-second
      # resource tick. With no subsequent gain, there must be no old pool to drain.
      # Tick the snapshot so the live destination's existing timer stays alone.
      entered_at = System.monotonic_time(:millisecond) - 4_000
      destination = put_in(destination.player_info[guid].entered_at, entered_at)
      {:noreply, after_tick} = Instance.handle_info({:creature_tick, 4}, destination)

      assert_fresh_builder_state(after_tick, guid)
      assert resource_updates(take_stat_packets(), guid) == []
      assert :error = Instance.get_entity(source, guid)
    end
  end

  defp assert_fresh_builder_state(zone, guid) do
    info = zone.player_info[guid]
    assert Map.get(info.vitals, 6, 0.0) == 0.0
    assert info[:resource_gained_at] == nil
    assert info[:left_combat_at] == nil
  end

  defp take_stat_packets do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_stat_update_float, payload}} ->
        [{:server_entity_stat_update_float, payload} | take_stat_packets()]
    after
      0 -> []
    end
  end

  defp resource_updates(packets, guid, stat \\ 3) do
    for {:server_entity_stat_update_float, payload} <- packets,
        {:ok, ^guid, reader} <- [PacketReader.read_uint32(PacketReader.new(payload))],
        {:ok, ^stat, reader} <- [PacketReader.read_bits(reader, 5)],
        {:ok, value, _reader} <- [PacketReader.read_float32(reader)],
        do: value
  end

  describe "Focus on death travel" do
    setup do
      previous = Application.fetch_env(:bezgelor_world, :death_overrides)

      on_exit(fn ->
        case previous do
          {:ok, value} -> Application.put_env(:bezgelor_world, :death_overrides, value)
          :error -> Application.delete_env(:bezgelor_world, :death_overrides)
        end
      end)
    end

    for {wake, label} <- [
          {:holocrypt, "chosen Holo-Crypt"},
          {:forced, "forced Holo-Crypt"},
          {:exit_instance, "Exit Instance"}
        ] do
      @tag class: 4, wake: wake
      test "#{label} restores half Focus before travel and full Focus on world entry",
           %{character: character, state: state, wake: wake} do
        Application.put_env(:bezgelor_world, :death_overrides, %{
          countdown_ms: 0,
          force_rez_ms: if(wake == :forced, do: 100, else: 0)
        })

        state = log_in(state, character)
        {packets, state} = Instances.teleport_in(state, @protogames_academy, %{})
        assert %{world_id: @protogames_academy} = change_world(packets)
        state = enter_world(state)
        assert {@protogames_academy, instance} = source = state.session_data.zone_key
        refute instance == 1
        on_exit(fn -> InstanceSupervisor.stop_instance(@protogames_academy, instance) end)

        guid = EntityId.player(character.id)
        source_zone = Instance.via_tuple(@protogames_academy, instance)
        focus = Vital.focus()
        focus_stat = Vital.stat(focus)
        full_focus = GenServer.call(source_zone, :get_state).player_info[guid].properties[5]
        assert full_focus > 420.0
        take_stat_packets()

        # A different effective cap before travel distinguishes revival from entry.
        # Disable both regeneration rates so only revival can change the seeded value.
        :sys.replace_state(source_zone, fn zone ->
          update_in(zone.player_info[guid], fn info ->
            %{
              info
              | properties: Map.merge(info.properties, %{5 => 840.0, 107 => 0.0, 108 => 0.0}),
                vitals: Map.put(info.vitals, focus, 100.0)
            }
          end)
        end)

        assert {:ok, :killed} = Instance.death_admin(source, guid, :kill)

        case wake do
          :forced -> :ok
          method -> Instance.resurrect(source, guid, Death.flag(method))
        end

        # Both messages come from the zone. A connection would process them in this order.
        zone_pid = GenServer.whereis(source_zone)
        assert {:focus, 420.0} = next_death_travel_event(zone_pid, guid, focus_stat)

        {destination, travel} =
          case {wake, next_death_travel_event(zone_pid, guid, focus_stat)} do
            {:exit_instance, {:exit_instance, depart}} ->
              {{@world_a, 1}, depart}

            {wake,
             {:teleport,
              %{source: :holocrypt, world_id: @protogames_academy, world_change: true} = location}}
            when wake in [:holocrypt, :forced] ->
              {source, &Teleport.teleport_to(&1, location)}
          end

        assert %{ghost: nil} = origin = GenServer.call(source_zone, :get_state).player_info[guid]
        assert Vital.value(origin, focus) == 420.0

        {world, instance} = destination
        assert {:ok, transfer, state} = travel.(state)
        assert %{world_id: ^world} = change_world(transfer)
        assert state.session_data.pending_teleport
        assert :error = Instance.get_entity(source, guid)
        assert resource_updates(transfer ++ take_stat_packets(), guid, focus_stat) == []

        state = enter_world(state)
        assert state.session_data.zone_key == destination
        guid = state.session_data.entity_guid
        info = GenServer.call(Instance.via_tuple(world, instance), :get_state).player_info[guid]
        assert info.properties[5] == full_focus
        assert Vital.value(info, focus) == full_focus
        assert resource_updates(take_stat_packets(), guid, focus_stat) == [full_focus]

        Connection.leave_world(state)
        Friends.sync()
      end
    end
  end

  defp next_death_travel_event(zone_pid, guid, focus_stat) do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_stat_update_float, payload}} ->
        case resource_updates([{:server_entity_stat_update_float, payload}], guid, focus_stat) do
          [value] -> {:focus, value}
          [] -> next_death_travel_event(zone_pid, guid, focus_stat)
        end

      {:teleport_to, location} ->
        {:teleport, location}

      {:run, ^zone_pid, _ref, travel} when is_function(travel, 1) ->
        {:exit_instance, travel}
    after
      2_000 -> flunk("no Focus update or travel after the death wake")
    end
  end

  @tag class: 3
  test "spent charges and shared cooldowns travel to the next map",
       %{character: character, state: state} do
    {:ok, character} = Characters.admin_set_level(character, 4)
    state = log_in(state, character)
    guid = EntityId.player(character.id)
    base = 28_756
    spell4 = 44_641
    request = %{spell4_base_id: base, target_id: 0, client_cast_id: 17}
    source = {@world_a, 1}
    destination = {@world_b, 1}

    # The client has a full pool on login. Spend one before starting the transfer.
    assert_ability_charges(base, 2)
    Instance.cast_spell(source, guid, request)
    assert_ability_charges(base, 1)

    source_caster = live_caster(source, guid)
    assert %{spent: 1, due_at: deadline} = source_caster.charges[base]
    assert_receive {:"$gen_cast", {:send_packet, :server_spell_cooldown_start, _}}, 1_000

    # Seed Haunt's real shared group independently of its cast and targeting.
    haunt = 32_943
    group = 229

    :sys.replace_state(Instance.via_tuple(@world_a, 1), fn zone ->
      update_in(zone.player_info[guid].caster, fn caster ->
        Caster.with_shared_cooldowns(
          caster,
          %{group => {haunt, 8_000}},
          System.monotonic_time(:millisecond)
        )
      end)
    end)

    assert {:ok, packets, state} =
             Teleport.teleport_to(state, %{world_id: @world_b, position: {-5.0, 1.0, 7.0}})

    assert {:server_cooldown_list, payload} = List.keyfind(packets, :server_cooldown_list, 0)
    assert {:ok, count, reader} = PacketReader.read_uint32(PacketReader.new(payload))

    {entries, _reader} =
      Enum.map_reduce(1..count//1, reader, fn _, reader ->
        assert {:ok, type, reader} = PacketReader.read_bits(reader, 3)
        assert {:ok, spell, reader} = PacketReader.read_bits(reader, 18)
        assert {:ok, id, reader} = PacketReader.read_uint32(reader)
        assert {:ok, ms, reader} = PacketReader.read_uint32(reader)
        {{type, spell, id, ms}, reader}
      end)

    assert [{2, ^haunt, ^group, remaining}] = Enum.filter(entries, &(elem(&1, 0) == 2))
    assert remaining in 1..8_000

    state = enter_world(state)
    assert_ability_charges(base, 1)

    guid = state.session_data.entity_guid
    destination_caster = live_caster(destination, guid)
    assert %{spent: 1, due_at: ^deadline} = destination_caster.charges[base]
    now = System.monotonic_time(:millisecond)

    assert %{^group => {^haunt, remaining}} =
             Caster.remaining_shared_cooldowns(destination_caster, now)

    assert remaining in 1..8_000
    refute Map.has_key?(state.session_data, :pending_teleport)

    # The count on the base ability's packet matches what the server accepts.
    wait_for_personal_cooldown(destination_caster, spell4)
    Instance.cast_spell(destination, guid, request)
    assert_ability_charges(base, 0)
    assert_receive {:"$gen_cast", {:send_packet, :server_spell_cooldown_start, _}}, 1_000
    wait_for_personal_cooldown(live_caster(destination, guid), spell4)
    Instance.cast_spell(destination, guid, %{request | client_cast_id: 18})

    assert_receive {:"$gen_cast", {:send_packet, :server_spell_cast_result, payload}}, 1_000
    assert {:ok, 18, reader} = PacketReader.read_uint32(PacketReader.new(payload))
    assert {:ok, ^spell4, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, 0xB6, _reader} = PacketReader.read_bits(reader, 9)
  end

  test "a persistent buff goes to the next world with the time it has left", %{character: character, state: state} do
    {state, guid, first} = with_flask(state, character)
    zone = GenServer.whereis(Instance.via_tuple(@world_a, 1))

    target = %{world_id: @world_b, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, source: :ship}
    {:ok, original} = InstanceSupervisor.get_or_start_instance(@world_b, 1)
    assert {:ok, _, state} = Teleport.teleport_to(state, target)
    assert :ok = InstanceSupervisor.stop_instance(@world_b, 1)
    state = enter_world(state)
    {:ok, restarted} = InstanceSupervisor.get_or_start_instance(@world_b, 1)
    refute original == restarted
    new = EntityId.player(character.id)
    refute new == guid
    assert flask_ends({@world_b, 1}, new) == first

    assert {:ok, _, state} = Teleport.teleport_to(state, %{target | world_id: @world_a})
    assert enter_world(state).session_data.entity_guid == guid
    assert flask_ends({@world_a, 1}, guid) == first
    assert GenServer.whereis(Instance.via_tuple(@world_a, 1)) == zone
  end

  test "a persistent buff is on again after a logout, and only once", %{character: character, state: state} do
    {state, guid, first} = with_flask(state, character)
    zone = GenServer.whereis(Instance.via_tuple(@world_a, 1))
    # (so that the write of the logout is needed, not only that of the flask's start)
    an_hour_passes(guid)
    out = Connection.leave_world(state, :logout)
    refute live_info({@world_a, 1}, guid)

    back = log_in(out, character)
    assert_in_delta flask_ends({@world_a, 1}, EntityId.player(character.id)), first - 3_600_000, 30_000
    # The zone lived through it: one that crashes on the way out comes back empty, too.
    assert GenServer.whereis(Instance.via_tuple(@world_a, 1)) == zone

    # Taken off in the game, it does not come back at the next login.
    Instance.clear_auras({@world_a, 1}, EntityId.player(character.id))
    assert CharacterBuffs.get(character.id) == []
    back |> Connection.leave_world(:logout) |> log_in(character)
    Process.sleep(300)
    refute has_aura?({@world_a, 1}, EntityId.player(character.id), @flask)
  end

  test "over a logout the time of a persistent buff stands still, that of a real-time one runs on",
       %{character: character} do
    # A house's statue (31164) has the bit for real time, the flask has not.
    with_bits(%{@flask => 0x0800_0000, 31_164 => 0x1800_0000})
    now = System.monotonic_time(:millisecond)
    buffs = for spell <- [@flask, 31_164], do: %{spell4_id: spell, stacks: 1, rows: %{1 => now + 600_000, 2 => nil}}
    CarriedBuffs.store(character.id, buffs, now)
    BezgelorDb.WriteBehind.flush(character.id)
    a_minute_ago = DateTime.add(DateTime.utc_now(), -60, :second)
    BezgelorDb.Repo.update_all(BezgelorDb.Schema.CharacterBuff, set: [kept_at: a_minute_ago])

    assert [flask, statue] = character.id |> CharacterBuffs.get() |> CarriedBuffs.stored(now)
    assert flask.rows == %{1 => now + 600_000, 2 => nil}
    assert_in_delta statue.rows[1], now + 540_000, 30_000
    assert statue.rows[2] == nil
  end

  test "a persistent buff is written down as it goes on and every few minutes, for a server that crashes",
       %{character: character, state: state} do
    {state, guid, _ends} = with_flask(state, character)
    # (no logout was needed)
    assert [%{spell4_id: @flask, rows: rows}] = CharacterBuffs.get(character.id)
    assert [left] = Map.values(rows)
    assert_in_delta left, 14_400_000, 2_000

    # An hour later: the periodic save brings the time up to date.
    an_hour_passes(guid)
    {:noreply, _} = Connection.handle_info({:save_played, state.session_data.played_token}, state)
    _ = live_info({@world_a, 1}, guid)
    assert [%{rows: rows}] = CharacterBuffs.get(character.id)
    assert_in_delta hd(Map.values(rows)), 10_800_000, 30_000
  end

  defp an_hour_passes(guid) do
    :sys.replace_state(Instance.via_tuple(@world_a, 1), fn zone ->
      update_in(zone.player_info[guid].auras, &Map.new(&1, fn {key, aura} -> {key, an_hour_later(aura)} end))
    end)
  end

  defp an_hour_later(%{spell4_id: @flask} = aura), do: %{aura | expires_at: aura.expires_at - 3_600_000}
  defp an_hour_later(aura), do: aura

  test "a persistent buff outlives a logout while a world change loads", %{character: character, state: state} do
    {state, guid, first} = with_flask(state, character)
    an_hour_passes(guid)
    target = %{world_id: @world_b, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, source: :ship}
    assert {:ok, _, state} = Teleport.teleport_to(state, target)
    Connection.leave_world(state, :logout)
    now = System.monotonic_time(:millisecond)
    assert [%{spell4_id: @flask, stacks: 1} = kept] = character.id |> CharacterBuffs.get() |> CarriedBuffs.stored(now)
    assert [ends] = Map.values(kept.rows)
    # (with the time it had as they left, not that of the write before)
    assert_in_delta ends, first - 3_600_000, 30_000
  end

  test "a login beside the unit of a lost connection takes its buffs, with the time they have now",
       %{character: character, state: state} do
    {_lost, guid, first} = with_flask(state, character)
    put_on(guid, @short)
    an_hour_passes(guid)
    log_in(state, character)
    new = EntityId.player(character.id)
    TestHelpers.wait_until(fn -> has_aura?({@world_a, 1}, new, @short) end)
    assert_in_delta flask_ends({@world_a, 1}, new), first - 3_600_000, 1_500
  end

  test "so does a login in another world, and one after a connection that broke off", %{character: character, state: state} do
    {_lost, guid, first} = with_flask(state, character)
    an_hour_passes(guid)

    # The unit of the lost connection stands in the first world, the character is stored in the second.
    from(c in BezgelorDb.Schema.Character, where: c.id == ^character.id)
    |> BezgelorDb.Repo.update_all(set: [world_id: @world_b])

    log_in(state, character)
    new = EntityId.player(character.id)
    assert_in_delta flask_ends({@world_b, 1}, new), first - 3_600_000, 1_500
    refute live_info({@world_a, 1}, guid)

    # The zone hears of a connection that ends without a word: the time is written down.
    zone = :sys.get_state(Instance.via_tuple(@world_b, 1))

    half = fn
      %{spell4_id: @flask} = aura -> %{aura | expires_at: aura.expires_at - 1_800_000}
      aura -> aura
    end

    zone = update_in(zone.player_info[new].auras, &Map.new(&1, fn {key, aura} -> {key, half.(aura)} end))
    {:noreply, _} = Instance.handle_info({:DOWN, zone.player_info[new].monitor, :process, self(), :killed}, zone)
    assert [%{rows: rows}] = CharacterBuffs.get(character.id)
    assert_in_delta hd(Map.values(rows)), 14_400_000 - 5_400_000, 30_000
  end

  test "buffs that cannot be read stay in the table, and are on again once they can", %{character: character, state: state} do
    with_bits(%{@flask => 0x0800_0000, @short => 0x0800_0000})
    row = %{character_id: character.id, spell4_id: @flask, stacks: 1, kept_at: DateTime.utc_now()}
    kept = fn -> BezgelorDb.Repo.all(from(b in BezgelorDb.Schema.CharacterBuff, select: {b.spell4_id, b.rows})) end
    # (a row's id is a number: reading this one raises)
    BezgelorDb.Repo.insert_all(BezgelorDb.Schema.CharacterBuff, [Map.put(row, :rows, %{"x" => 14_000_000})])

    state = quiet(fn -> log_in(state, character) end)
    guid = EntityId.player(character.id)
    refute has_aura?({@world_a, 1}, guid, @flask)
    # A class ability's buff: written as the player leaves, in place of all others.
    put_on(guid, @short)
    target = %{world_id: @world_b, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, source: :ship}
    assert {:ok, _, state} = Teleport.teleport_to(state, target)
    BezgelorDb.WriteBehind.flush(character.id)
    assert kept.() == [{@flask, %{"x" => 14_000_000}}]

    # The next entry reads them, and the other one is still on.
    BezgelorDb.Repo.update_all(BezgelorDb.Schema.CharacterBuff, set: [rows: %{"125147" => 14_000_000}])
    enter_world(state)
    new = EntityId.player(character.id)
    TestHelpers.wait_until(fn -> has_aura?({@world_b, 1}, new, @flask) and has_aura?({@world_b, 1}, new, @short) end)
    BezgelorDb.WriteBehind.flush(character.id)
    assert [{@flask, %{"125147" => _}}] = kept.()
  end

  test "buffs a stopped zone cannot hand over come from the table", %{character: character, state: state} do
    {state, _guid, first} = with_flask(state, character)
    assert [_] = CharacterBuffs.get(character.id)
    assert :ok = InstanceSupervisor.stop_instance(@world_a, 1)
    target = %{world_id: @world_b, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, source: :ship}
    assert {:ok, _, state} = Teleport.teleport_to(state, target)
    enter_world(state)
    assert_in_delta flask_ends({@world_b, 1}, EntityId.player(character.id)), first, 30_000
  end

  test "a buff in its last second does not come back from an older write", %{character: character, state: state} do
    for leave <- [:logout, :travel] do
      {state, guid, _ends} = with_flask(state, character)

      :sys.replace_state(Instance.via_tuple(@world_a, 1), fn zone ->
        ending = &if(&1.spell4_id == @flask, do: %{&1 | expires_at: System.monotonic_time(:millisecond) + 900}, else: &1)
        update_in(zone.player_info[guid].auras, &Map.new(&1, fn {key, aura} -> {key, ending.(aura)} end))
      end)

      target = %{world_id: @world_b, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, source: :ship}

      if leave == :travel,
        do: assert({:ok, _, _} = Teleport.teleport_to(state, target)),
        else: Connection.leave_world(state, :logout)

      assert CharacterBuffs.get(character.id) == []
    end
  end

  test "a logout without a persistent buff leaves the table alone", %{character: character, state: state} do
    state = log_in(state, character)
    kept = [%{spell4_id: @flask, stacks: 1, rows: %{125_147 => 600_000}}]
    CharacterBuffs.put(character.id, kept)
    Connection.leave_world(state, :logout)
    assert [%{spell4_id: @flask}] = CharacterBuffs.get(character.id)
  end

  test "a player who leaves as soon as the buffs they came with are on keeps them", %{character: character, state: state} do
    {_state, guid, _ends} = with_flask(state, character)
    now = System.monotonic_time(:millisecond)
    rows = fn ms -> %{125_147 => now + ms} end
    carried = [%{spell4_id: @flask, stacks: 1, rows: rows.(14_000_000)}, %{spell4_id: @short, stacks: 1, rows: %{92_095 => now + 100_000}}]

    # The zone's own steps, on its state, with nothing in between.
    zone = :sys.get_state(Instance.via_tuple(@world_a, 1))
    zone = put_in(zone.player_info[guid].auras, %{})
    {:noreply, zone} = Instance.handle_info({:carried_buffs, guid, zone.player_info[guid].monitor, carried}, zone)
    assert {:reply, {:ok, _, _}, _} = Instance.handle_call({:leave_status, guid}, {self(), make_ref()}, zone)
    # (the time that came, not that of the flask's start before)
    # (Two that go on in the same millisecond have no order of their own.)
    assert [%{spell4_id: @short, rows: %{92_095 => short}}, %{spell4_id: @flask, rows: %{125_147 => left}}] =
             Enum.sort_by(CharacterBuffs.get(character.id), & &1.spell4_id)

    assert_in_delta left, 14_000_000, 30_000
    assert_in_delta short, 100_000, 30_000
  end

  test "a buff that came with the player and did not go on is out of the table a second later",
       %{character: character, state: state} do
    {_state, guid, _ends} = with_flask(state, character)
    zone = :sys.get_state(Instance.via_tuple(@world_a, 1))
    zone = put_in(zone.player_info[guid].auras, %{})
    visit = zone.player_info[guid].monitor
    ends = System.monotonic_time(:millisecond) + 14_000_000
    # A row the spell does not have: nothing of it goes on, as if it were refused here.
    carried = [%{spell4_id: @flask, stacks: 1, rows: %{999_999 => ends}}]
    {:noreply, zone} = Instance.handle_info({:carried_buffs, guid, visit, carried}, zone)

    assert zone.player_info[guid].auras == %{}
    assert_receive {:carried_buffs_on, ^guid, ^visit} = message, 5_000
    {:noreply, _} = Instance.handle_info({:carried_buffs_on, guid, make_ref()}, zone)
    assert [%{spell4_id: @flask}] = CharacterBuffs.get(character.id)
    {:noreply, _} = Instance.handle_info(message, zone)
    assert CharacterBuffs.get(character.id) == []
  end

  test "a mount licence outlasts a death", %{character: character, state: state} do
    {_state, guid, _ends} = with_flask(state, character)
    put_on(guid, @licence)
    put_on(guid, @short)
    assert {:ok, :killed} = Instance.death_admin({@world_a, 1}, guid, :kill)
    assert has_aura?({@world_a, 1}, guid, @licence)
    refute has_aura?({@world_a, 1}, guid, @short)
    assert @licence in Enum.map(CharacterBuffs.get(character.id), & &1.spell4_id)
  end

  defp put_on(guid, spell) do
    Instance.cast_spell({@world_a, 1}, guid, %{spell4_id: spell, target_id: guid, user_initiated: false})
    TestHelpers.wait_until(fn -> has_aura?({@world_a, 1}, guid, spell) end)
  end

  # Logged in, with the Flask of Experience (4 h) on; its persistent bit is put into the casting table (Spell.CarriedBuffs).
  defp with_flask(state, character) do
    with_bits(%{@flask => 0x0800_0000, @short => 0x0800_0000})
    state = log_in(state, character)
    guid = EntityId.player(character.id)
    put_on(guid, @flask)
    {state, guid, flask_ends({@world_a, 1}, guid)}
  end

  defp with_bits(flags) do
    table = :bezgelor_data_spell4_casting

    for {spell, bits} <- flags do
      before = :ets.lookup(table, spell)
      :ets.insert(table, {spell, %{ID: spell, propertyFlags: bits}})

      on_exit(fn ->
        :ets.delete(table, spell)
        :ets.insert(table, before)
      end)
    end
  end

  defp flask_ends(zone, guid) do
    TestHelpers.wait_until(fn -> has_aura?(zone, guid, @flask) end)
    [ends] = for {_, %{spell4_id: @flask} = aura} <- live_info(zone, guid).auras, do: aura.expires_at
    ends
  end

  test "a logout during a world change leaves nothing of it for the next character",
       %{character: character, state: state} do
    state = log_in(state, character)
    target = %{world_id: @world_b, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, source: :ship}
    assert {:ok, _, state} = Teleport.teleport_to(state, target)
    assert Map.has_key?(state.session_data, :pending_teleport)
    # (it has the key when a spell of its own is on cooldown)
    state = put_in(state.session_data[:carried_cooldowns], %{1 => 1})
    state = put_in(state.session_data[:translocate], translocate_place(character))

    state = Connection.leave_world(state, :logout)

    for key <- [:pending_teleport, :carried_cooldowns, :in_world, :translocate],
        do: refute(Map.has_key?(state.session_data, key))

    # What the zone had still to say of the place comes too late.
    {:noreply, state} =
      Connection.handle_info({:translocate, translocate_place(character)}, state)

    refute Map.has_key?(state.session_data, :translocate)
  end

  describe "the place of the Translocate Beacon" do
    # On the way back the zone names the place it was, and gives it up.
    defp back(place),
      do: {:teleport_to, Map.merge(to(@world_a), %{source: :spell, translocate: place})}

    defp saved(state, character) do
      place = translocate_place(character)
      {:noreply, state} = Connection.handle_info({:translocate, place}, %{state | client: self()})
      {state, place}
    end

    defp place_of(zone, state), do: live_info(zone, state.session_data.entity_guid)[:translocate]

    test "goes along to the next world, and is used up when the player is on the way back",
         %{character: character, state: state} do
      {state, place} = state |> log_in(character) |> saved(character)
      {:ok, _, state} = Teleport.teleport_to(state, to(@world_b))
      state = enter_world(state)
      assert place_of({@world_b, 1}, state) == place

      {:noreply, state} = Connection.handle_info(back(place), state)
      assert %{location: %{world_id: @world_a}} = state.session_data.pending_teleport
      refute Map.has_key?(state.session_data, :translocate)
      assert place_of({@world_a, 1}, enter_world(state)) == nil
    end

    test "is the player's again when the way back is refused", %{
      character: character,
      state: state
    } do
      {state, place} = state |> log_in(character) |> saved(character)
      {:ok, _, state} = Teleport.teleport_to(state, to(@world_b))
      state = enter_world(state)
      # Used in the zone, as `Zone.Translocate` does it; the connection cannot take a dead player along.
      :sys.replace_state(Instance.via_tuple(@world_b, 1), fn zone ->
        update_in(zone.player_info[state.session_data.entity_guid], &Map.delete(&1, :translocate))
      end)

      dead = put_in(state.session_data[:control_guid], 0x6000_0001)
      {:noreply, dead} = Connection.handle_info(back(place), dead)
      assert dead.session_data.translocate == place
      refute Map.has_key?(dead.session_data, :pending_teleport)
      assert place_of({@world_b, 1}, dead) == place
    end

    test "is not lost when the player is already on the way to another world",
         %{character: character, state: state} do
      {state, place} = state |> log_in(character) |> saved(character)
      {:ok, _, state} = Teleport.teleport_to(state, to(@world_b))
      {:noreply, state} = Connection.handle_info(back(place), state)
      assert %{location: %{world_id: @world_b}} = state.session_data.pending_teleport
      assert place_of({@world_b, 1}, enter_world(state)) == place
    end
  end

  defp translocate_place(character),
    do: %{
      character_id: character.id,
      world_id: @world_a,
      zone_id: 0,
      position: {1.0, 2.0, 3.0},
      rotation: {0.0, 0.0, 0.0}
    }

  @tag class: 7
  test "Regenerative Pulse keeps the original window on the new unit across worlds",
       %{character: character, state: state} do
    state = log_in(state, character)
    guid = EntityId.player(character.id)
    source = {@world_a, 1}
    {:ok, _} = InstanceSupervisor.get_or_start_instance(@world_b, 1)

    Instance.cast_spell(source, guid, %{spell4_id: 78_082, target_id: guid, user_initiated: false})

    TestHelpers.wait_until(fn -> has_aura?(source, guid, 78_082) end)

    [deadline] =
      for {_, %{spell4_id: 78_082} = row} <- live_info(source, guid).auras, do: row.expires_at

    assert {:ok, _, state} =
             Teleport.teleport_to(state, %{world_id: @world_b, position: {-5.0, 1.0, 7.0}})

    new = enter_world(state).session_data.entity_guid
    refute new == guid
    assert System.monotonic_time(:millisecond) < deadline

    assert [%{expires_at: ^deadline, caster_guid: ^new}] =
             for({_, %{spell4_id: 78_082} = row} <- live_info({@world_b, 1}, new).auras, do: row)
  end

  @tag class: 7
  test "active shared cooldown resets keep their original deadlines across a world transfer",
       %{character: character, state: state} do
    state = log_in(state, character)
    guid = EntityId.player(character.id)
    now = System.monotonic_time(:millisecond)
    active_resets = %{{212, 76_834} => now + 8_000}

    :sys.replace_state(Instance.via_tuple(@world_a, 1), fn zone ->
      put_in(zone.player_info[guid].caster.shared_cooldown_resets, Map.put(active_resets, {271, 88_570}, now - 1))
    end)

    assert {:ok, _, state} =
             Teleport.teleport_to(state, %{world_id: @world_b, position: {-5.0, 1.0, 7.0}})

    enter_world(state)
    assert live_caster({@world_b, 1}, EntityId.player(character.id)).shared_cooldown_resets == active_resets
    assert state.session_data.pending_teleport.shared_cooldown_resets == active_resets
  end

  @tag class: 5
  test "round trips restore Stealth Mastery without reducing running cooldowns again",
       %{character: character, state: state} do
    previous_store = Application.get_env(:bezgelor_world, :ability_store, :memory)
    previous_passives = Application.get_env(:bezgelor_world, :innate_passives, false)
    Application.put_env(:bezgelor_world, :ability_store, :db)
    Application.put_env(:bezgelor_world, :innate_passives, true)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :ability_store, previous_store)
      Application.put_env(:bezgelor_world, :innate_passives, previous_passives)
    end)

    {:ok, character} = Characters.admin_set_level(character, 50)
    stealth_mastery = 59_417
    nano_skin = 46_073
    group = 182
    build = ActionSets.new_state()
    set = %{ActionSets.empty_set() | amps: [881]}
    :ok = ActionSets.save(character.id, %{build | sets: %{1 => set}})

    state = log_in(state, character)
    guid = EntityId.player(character.id)
    source = {@world_a, 1}
    refute has_aura?(source, guid, stealth_mastery)

    started = System.monotonic_time(:millisecond)
    initial_deadline = started + 30_000

    :sys.replace_state(Instance.via_tuple(@world_a, 1), fn zone ->
      update_in(zone.player_info[guid].caster, fn caster ->
        caster
        |> Caster.with_cooldowns(%{nano_skin => 30_000}, started)
        |> Caster.with_shared_cooldowns(%{group => {nano_skin, 30_000}}, started)
      end)
    end)

    # Applying the AMP for the first time really does shorten both running timers.
    assert :ok = Instance.spec_request(source, guid, {:set_spec, 1})
    TestHelpers.wait_until(fn -> has_aura?(source, guid, stealth_mastery) end)
    expected_deadline = initial_deadline - 3_000
    caster = live_caster(source, guid)
    assert caster.cooldowns[nano_skin] == expected_deadline
    assert caster.shared_cooldowns[group] == {nano_skin, expected_deadline}

    Enum.reduce([@world_b, @world_a, @world_b, @world_a], state, fn world, state ->
      assert {:ok, _, state} =
               Teleport.teleport_to(state, %{world_id: world, position: {1.0, 2.0, 3.0}})

      state = enter_world(state)
      zone = {world, 1}
      guid = state.session_data.entity_guid
      TestHelpers.wait_until(fn -> has_aura?(zone, guid, stealth_mastery) end)
      now = System.monotonic_time(:millisecond)
      caster = live_caster(zone, guid)
      assert caster.cooldowns[nano_skin] == expected_deadline
      assert caster.shared_cooldowns[group] == {nano_skin, expected_deadline}
      assert Caster.remaining_cooldowns(caster, now)[nano_skin] in 1..26_999
      assert {^nano_skin, remaining} = Caster.remaining_shared_cooldowns(caster, now)[group]
      assert remaining == expected_deadline - now
      state
    end)
  end

  defp has_aura?(zone, guid, spell4) do
    auras = Map.get(live_info(zone, guid) || %{}, :auras, %{})
    Enum.any?(auras, fn {_, aura} -> aura.spell4_id == spell4 end)
  end

  defp live_caster(zone, guid), do: live_info(zone, guid).caster

  defp live_info({world, instance}, guid) do
    GenServer.call(Instance.via_tuple(world, instance), :get_state).player_info[guid]
  end

  defp wait_for_personal_cooldown(caster, spell4) do
    TestHelpers.wait_until(fn ->
      not Map.has_key?(
        Caster.remaining_cooldowns(caster, System.monotonic_time(:millisecond)),
        spell4
      )
    end)
  end

  defp assert_ability_charges(base, count) do
    assert_receive {:"$gen_cast", {:send_packet, :server_spell_ability_charges, payload}}, 1_000
    assert {:ok, ^base, reader} = PacketReader.read_bits(PacketReader.new(payload), 18)
    assert {:ok, ^count, _reader} = PacketReader.read_uint32(reader)
  end

  test "a world transfer announces the restored or fallback action set after joining",
       %{character: character, state: state} do
    previous_store = Application.get_env(:bezgelor_world, :ability_store, :memory)
    Application.put_env(:bezgelor_world, :ability_store, :db)
    on_exit(fn -> Application.put_env(:bezgelor_world, :ability_store, previous_store) end)

    assert {:ok, character} = Characters.admin_set_level(character, 17)
    state = log_in(state, character)
    guid = EntityId.player(character.id)
    entry_ref = state.session_data.map_entry_ref

    # A successful zone-side switch does not update the connection's character snapshot.
    assert :ok = Instance.spec_request({@world_a, 1}, guid, {:set_spec, 1})
    assert_receive {:ability_slots_changed, ^entry_ref, _, [{:server_spec_changed, _} | _]}
    assert ActionSets.load(character.id).active == 1
    assert state.session_data.character.active_spec == 0

    assert {:ok, lowered} = Characters.admin_set_level(character, 5)
    state = transfer_with_spec(state, @world_b, 0)
    assert ActionSets.load(character.id).active == 1

    assert {:ok, _} = Characters.admin_set_level(lowered, 17)
    _state = transfer_with_spec(state, @world_a, 1)
    assert ActionSets.load(character.id).active == 1
  end

  defp transfer_with_spec(state, world, expected) do
    assert {:ok, packets, state} =
             Teleport.teleport_to(state, %{world_id: world, position: {1.0, 2.0, 3.0}})

    assert :server_action_set in opcodes(packets)
    refute :server_player_create in opcodes(packets)
    refute :server_spec_changed in opcodes(packets)

    assert {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)

    assert [{:server_spec_changed, data}, {:server_player_entered_world, _}] = Enum.take(packets, -2)
    assert {:ok, ^expected, reader} = PacketReader.read_bits(PacketReader.new(data), 3)
    assert {:ok, 0, _} = PacketReader.read_bits(reader, 32)
    assert state.session_data.character.active_spec == expected

    {:ok, zone} = InstanceSupervisor.get_or_start_instance(world, 1)
    assert :sys.get_state(zone).player_info[state.session_data.entity_guid].spec.active == expected
    state
  end

  test "the add-to-map sequence uses the character as stored now (level ups in play)",
       %{character: character, state: state} do
    state = log_in(state, character)
    :ok = Characters.set_experience(character.id, 50_000, 10)

    # Another world: the full add-to-map sequence (within a world there is none).
    assert {:ok, _packets, state} =
             Teleport.teleport_to(state, %{world_id: @world_b, position: {1.0, 2.0, 3.0}})

    assert state.session_data.character.level == 10
    # The Ability bag order the client is sent is the one casts are resolved with.
    assert state.session_data.abilities ==
             BezgelorProtocol.AbilityPackets.abilities(state.session_data.character)

    assert length(state.session_data.abilities) >
             length(BezgelorProtocol.AbilityPackets.abilities(character))
  end

  test "zone changes the client reports after a teleport are the session's WorldZone",
       %{character: character, state: state} do
    state = log_in(state, character)

    {:ok, _, state} =
      Teleport.teleport_to(state, %{world_id: @world_b, position: {1.0, 2.0, 3.0}})

    # Another world, no WorldLocation2: the WorldZone isn't known yet.
    assert state.session_data.zone_id == 0
    state = enter_world(state)

    zone_change =
      PacketWriter.new()
      |> PacketWriter.write_bits(0, 15)
      |> PacketWriter.write_bits(647, 15)
      |> PacketWriter.to_binary()

    {:ok, state} = BezgelorProtocol.Handler.ZoneChangeHandler.handle(zone_change, state)
    assert state.session_data.zone_id == 647

    _ = Connection.leave_world(state)
    assert Characters.get_character(character.id).world_zone_id == 647
  end

  # Retest r21 P3 (2026-12-05): the Transit to Palaver Point of "Walk Like a Pirate Day" (10588) moved the
  # player, but "Use the Transit to Palaver Point" (21450, EnterZone 6016) never counted. World 3519 has no
  # zone map, and the client reported zone 0 while it loaded and nothing after.
  test "the Transit to Palaver Point arrives in Palaver Point's zone, and its EnterZone step counts",
       %{character: character, state: state} do
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    on_exit(fn -> InstanceSupervisor.stop_instance(@palaver_point, 1) end)

    MemoryStore.save_quest(character.id, %{id: 10_588, state: 1, flags: 2, objectives: [0, 0, 0], reset: nil})
    state = log_in(state, character)

    %{to: to} = BezgelorWorld.ObjectiveTeleports.exit_unit(75_392, nil)
    assert %{world_id: @palaver_point, world_zone: 6016} = to
    refute BezgelorProtocol.WorldZone.server?(%{world_id: @palaver_point})

    {:ok, _, state} = Teleport.teleport_to(state, Map.put(to, :source, :objective))
    state = quiet(fn -> enter_world(state) end)
    assert state.session_data.zone_id == 6016

    # ServerQuestObjectiveUpdate: QuestId 15 bits, the objective's index, its progress.
    assert_receive {:"$gen_cast", {:send_packet, :server_quest_objective_update, update}}, 5_000
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(update), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    assert {quest_id, index, completed} == {10_588, 0, 1}

    _ = quiet(fn -> Connection.leave_world(state) end)
    assert Characters.get_character(character.id).world_zone_id == 6016
  end

  describe "a teleport that lands inside a walk-in step's area" do
    # Enter the Station (5868, Levian Bay 1387): standing at marker 19318 completes "Use the
    # Teleporter" (9206), which moves the player into the Elder Vault.
    @station 1387
    @outside {-2662.0, -1027.1, -5874.5}
    @marker {-2682.5, -1027.1, -5874.5}
    @vault {-2712.117, -1322.585, -5896.122}

    setup %{character: character, state: state} do
      alias BezgelorWorld.Quest.MemoryStore

      MemoryStore.reset(character.id)
      MemoryStore.save_quest(character.id, %{id: 5868, state: 1, flags: 2, objectives: [1, 0, 0], reset: nil})
      Application.put_env(:bezgelor_world, :relocate_settle_ms, 200)

      on_exit(fn ->
        Application.delete_env(:bezgelor_world, :relocate_settle_ms)
        MemoryStore.reset(character.id)
        InstanceSupervisor.stop_instance(@station, 1)
      end)

      {x, y, z} = @outside

      {:ok, character} =
        Characters.update_position(character, %{world_id: @station, location_x: x, location_y: y, location_z: z, level: 3})

      state = log_in(state, character)

      # The setup teleport (a GM's): inside the step's area.
      assert {:ok, _packets, state} =
               Teleport.teleport_to(state, %{world_id: @station, position: @marker, source: :gm})

      assert_receive {:teleport_to, %{source: :objective} = move}, 3_000
      # No socket: the packets the move sends go nowhere.
      {:ok, state: %{state | state: :disconnected}, move: move}
    end

    test "the step's move waits for the client and then happens", %{state: state, move: move} do
      # At once: the client is still behind the first teleport's loading screen.
      assert {:noreply, state} = Connection.handle_info({:teleport_to, move}, state)
      assert state.session_data.entity.position == @marker
      assert_receive {:teleport_to, move}, 2_000

      # Settled, but the client has not acknowledged the control given back: still waits.
      assert {:noreply, state} = Connection.handle_info({:teleport_to, move}, state)
      assert state.session_data.entity.position == @marker
      assert_receive {:teleport_to, move}, 2_000

      {:ok, state} = BezgelorProtocol.Handler.MovementControlAckHandler.handle(<<1::little-32>>, state)
      assert {:noreply, state} = Connection.handle_info({:teleport_to, move}, state)
      assert state.session_data.entity.position == @vault
    end

    test "a waiting move is dropped when the connection plays another character", %{state: state, move: move} do
      assert {:noreply, state} = Connection.handle_info({:teleport_to, move}, state)
      assert_receive {:teleport_to, waiting}, 2_000
      other = put_in(state.session_data.character_id, state.session_data.character_id + 1)
      assert {:noreply, ^other} = Connection.handle_info({:teleport_to, waiting}, other)
      refute_receive {:teleport_to, _}, 500
    end
  end

  # Security Hub Sigma (1310) lies below Olyssia (3030); the client reported it at its entrance. WorldLocation2 20019
  # is Olyssia's, outside the circle of every marker of the hub: a teleport inside one is a move within the hub
  # (`BezgelorProtocol.WorldZone.teleported/2`).
  @tag :zone_map
  test "a teleport within the world ends the interior the client reported where it stood", %{
    character: character,
    state: state
  } do
    on_exit(fn -> InstanceSupervisor.stop_instance(1387, 1) end)
    {x, y, z} = {-1767.0, -1047.5, -6025.3}

    {:ok, character} =
      Characters.update_position(character, %{
        world_id: 1387,
        location_x: x,
        location_y: y,
        location_z: z,
        level: 3
      })

    state = state |> log_in(character) |> BezgelorProtocol.WorldZone.reported(3030, 1310)
    assert %{zone_id: 1310, zone_reported: true} = state.session_data

    assert {:ok, _packets, state} =
             Teleport.teleport_to(state, %{
               world_id: 1387,
               position: {-1834.3, -956.8, -6235.2},
               source: :gm
             })

    assert %{zone_id: 3030, zone_reported: false, zone_reported_over: []} = state.session_data
  end

  test "a quest step's move waits out a world change that is loading" do
    assert Teleport.wait_ms(%{pending_teleport: %{}}) > 0
    assert Teleport.wait_ms(%{}) == 0
    assert Teleport.wait_ms(%{relocating: System.monotonic_time(:millisecond) - 1}) == 0
  end

  test "refused teleports", %{character: character, state: state} do
    assert {:error, :not_in_world, [], _} =
             Teleport.teleport_to(state, %{world_id: @world_a, position: {0.0, 0.0, 0.0}})

    state = log_in(state, character)

    assert {:error, :invalid_world, [], _} =
             Teleport.teleport_to(state, %{world_id: 0x7FFE, position: {0.0, 0.0, 0.0}})

    # Off the map grid: control removed, InstanceInvalidDestination, control back.
    assert {:error, :invalid_destination, packets, ^state} =
             Teleport.teleport_to(state, %{world_id: @world_a, position: {40_000.0, 0.0, 0.0}})

    assert opcodes(packets) ==
             [:server_movement_control_remove, :server_generic_error, :server_movement_control]

    assert {:server_generic_error, <<0x80>>} = Enum.at(packets, 1)
    assert Instance.player_count({@world_a, 1}) == 1

    # Dead (moving its ghost): refused, still in the zone.
    dead = put_in(state.session_data[:control_guid], 0x6000_0001)

    assert {:error, :dead, [], ^dead} =
             Teleport.teleport_to(dead, %{world_id: @world_a, position: {0.0, 0.0, 0.0}})

    assert Instance.player_count({@world_a, 1}) == 1

    # Riding (moving its mount) isn't dead: the teleport goes ahead (here to a
    # world that doesn't exist).
    mounted =
      update_in(
        state.session_data,
        &Map.merge(&1, %{control_guid: 0x7000_0001, mount_guid: 0x7000_0001})
      )

    assert {:error, :invalid_world, [], _} =
             Teleport.teleport_to(mounted, %{world_id: 0x7FFE, position: {0.0, 0.0, 0.0}})
  end

  test "WorldLocation2 locations face as their quaternion" do
    # Pure yaw quaternion (0, sin(a/2), 0, cos(a/2)) -> yaw a.
    a = 1.2
    assert {yaw, pitch, roll} = Teleport.to_euler({0.0, :math.sin(a / 2), 0.0, :math.cos(a / 2)})
    assert_in_delta yaw, a, 1.0e-6
    assert_in_delta pitch, 0.0, 1.0e-6
    assert_in_delta roll, 0.0, 1.0e-6

    {:ok, wl} = BezgelorData.Store.get_world_location(75)
    assert {:ok, %{world_id: 46, position: {45.0, _, 50.0}}} = Teleport.world_location(wl.id)
  end

  describe "!teleport chat command" do
    setup do
      Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)
    end

    defp chat(text, id \\ 9) do
      utf16 = :unicode.characters_to_binary(text, :utf8, {:utf16, :little})

      PacketWriter.new()
      |> PacketWriter.write_bits(4, 14)
      |> PacketWriter.write_bits(0, 64)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.write_bits(div(byte_size(utf16), 2), 7)
      |> PacketWriter.write_bytes(utf16)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_bits(id, 16)
      |> PacketWriter.to_binary()
    end

    test "coordinates in another world", %{character: character, state: state} do
      state = log_in(state, character)

      assert {:reply_multi_world_encrypted, packets, state} =
               ClientChatHandler.handle(chat("!tele coordinates 1 2 3 #{@world_b}"), state)

      assert [:server_chat_accept, :server_movement_control_remove, :server_world_enter | _] =
               opcodes(packets)

      # ServerChatAccept echoes the line's ChatMessageId.
      {:server_chat_accept, <<9, 0, _::binary>>} = hd(packets)
      assert %{world_id: @world_b, position: {1.0, 2.0, 3.0}} = change_world(packets)
      assert state.session_data.pending_teleport
    end

    test "coordinates default to the current world; location uses WorldLocation2",
         %{character: character, state: state} do
      state = log_in(state, character)

      {:reply_multi_world_encrypted, packets, state} =
        ClientChatHandler.handle(chat("!teleport coordinates 4.5 5 6"), state)

      # The current world: moved in place, no world change.
      assert :server_loading_screen in opcodes(packets)
      refute List.keyfind(packets, :server_world_enter, 0)
      assert state.session_data.entity.position == {4.5, 5.0, 6.0}

      {:reply_multi_world_encrypted, packets, _state} =
        ClientChatHandler.handle(chat("!port location 75"), state)

      assert %{world_id: 46, position: {45.0, _, 50.0}} = change_world(packets)
    end

    test "errors are System chat lines", %{character: character, state: state} do
      state = log_in(state, character)

      for line <- ["!tele location 999999999", "!tele coordinates a b c", "!tele", "!nope"] do
        assert {:reply_multi_world_encrypted, [{:server_chat_accept, _}, {:server_chat, _}], _} =
                 ClientChatHandler.handle(chat(line), state)
      end

      assert {:reply_multi_world_encrypted, [_, {:server_chat, _}], _} =
               ClientChatHandler.handle(chat("!tele coordinates 1 2 3 32766"), state)
    end

    test "transmat by name lands at the terminal's arrival spot",
         %{character: character, state: state} do
      state = log_in(state, character)

      {:reply_multi_world_encrypted, packets, state} =
        ClientChatHandler.handle(chat("!teleport transmat Thayd"), state)

      assert %{world_id: 51} = destination = change_world(packets)

      expected = BezgelorWorld.BindPoint.arrival(BezgelorWorld.BindPoint.get(21)).position
      assert close?(destination.position, expected)

      assert state.session_data.pending_teleport
    end

    test "/c teleport transmat Thayd (the client's ClientCheat) runs the same command, with no accept",
         %{character: character, state: state} do
      state = log_in(state, character)

      # What the stock client sends for "/c teleport transmat Thayd": the text after "/c".
      {:reply_multi_world_encrypted, packets, state} =
        ClientCheatHandler.handle(cheat("teleport transmat Thayd"), state)

      refute List.keymember?(packets, :server_chat_accept, 0)
      assert %{world_id: 51} = destination = change_world(packets)
      expected = BezgelorWorld.BindPoint.arrival(BezgelorWorld.BindPoint.get(21)).position
      assert close?(destination.position, expected)
      assert state.session_data.pending_teleport
    end

    test "/c tolerates a typed ! or /, and on its own lists the player commands",
         %{character: character, state: state} do
      state = log_in(state, character)

      assert {:reply_multi_world_encrypted, [{:server_chat, payload}], _} =
               ClientCheatHandler.handle(cheat("  !teleport transmat Nowhere At All "), state)

      assert system_text(payload) == "No Transmat Terminal called Nowhere At All."

      assert {:reply_multi_world_encrypted, [{:server_chat, payload}], _} =
               ClientCheatHandler.handle(cheat("/teleport"), state)

      assert system_text(payload) =~ "/c teleport transmat <name>"

      assert {:reply_multi_world_encrypted, [{:server_chat, payload}], _} = ClientCheatHandler.handle(cheat(""), state)
      assert system_text(payload) =~ "/c stuck"
      # Where /c is a chat channel of the client's language (#2330).
      assert system_text(payload) =~ "/cc stuck"
      assert system_text(payload) =~ "!stuck"
    end

    test "transmat picks the terminal of the player's faction",
         %{character: character, state: state} do
      state = log_in(state, character)

      # Both Bio-Mech Facility Alphas share the name; the Exile one is world 1061.
      {:reply_multi_world_encrypted, packets, _state} =
        ClientChatHandler.handle(chat("!teleport transmat Bio-Mech Facility Alpha"), state)

      assert %{world_id: 1061} = change_world(packets)
    end

    test "transmat with no match and with several matches is a System reply",
         %{character: character, state: state} do
      state = log_in(state, character)

      assert {:reply_multi_world_encrypted, [_, {:server_chat, payload}], _} =
               ClientChatHandler.handle(chat("!teleport transmat Nowhere At All"), state)

      assert system_text(payload) == "No Transmat Terminal called Nowhere At All."

      # Fort Glory and Fort Vigilance both start with Fort, and an Exile may use neither.
      assert {:reply_multi_world_encrypted, [_, {:server_chat, payload}], _} =
               ClientChatHandler.handle(chat("!teleport transmat Fort"), state)

      assert system_text(payload) ==
               "Several terminals match: Fort Glory, Fort Vigilance. Be more specific."

      # More than five matches: the first five and how many more ("n" matches twelve,
      # Farside's two landings among them).
      assert {:reply_multi_world_encrypted, [_, {:server_chat, payload}], _} =
               ClientChatHandler.handle(chat("!teleport transmat n"), state)

      assert system_text(payload) ==
               "Several terminals match: Eldan Excavation Site, Locus Dawn, Snowfade Grounds, " <>
                 "Dominion Camp, Prosperity Junction (and 7 more). Be more specific."
    end

    test "transmat with no name lists the world's terminals and the usage names the form",
         %{character: character, state: state} do
      state = log_in(state, character)

      # The test world has no terminals.
      assert {:reply_multi_world_encrypted, [_, {:server_chat, payload}], _} =
               ClientChatHandler.handle(chat("!teleport transmat"), state)

      assert system_text(payload) == "No Transmat Terminals here."

      assert {:reply_multi_world_encrypted, [_, {:server_chat, payload}], _} =
               ClientChatHandler.handle(chat("!teleport"), state)

      assert system_text(payload) =~ "/c teleport transmat <name>"
    end

    test "without the permission (and without the dev flag) commands are refused",
         %{character: character, state: state} do
      Application.put_env(:bezgelor_world, :gm_commands_for_all, false)
      state = log_in(state, character)

      assert {:reply_multi_world_encrypted, [_, {:server_chat, _}], state} =
               ClientChatHandler.handle(chat("!tele coordinates 1 2 3"), state)

      refute Map.has_key?(state.session_data, :pending_teleport)
    end

    test "plain chat isn't a command", %{character: character, state: state} do
      state = log_in(state, character)
      # Said in the zone (ServerChatAccept), not answered with a System line.
      assert {:reply_multi_world_encrypted, [server_chat_accept: _], ^state} =
               ClientChatHandler.handle(chat("hello"), state)
    end
  end

  # The text of a System-channel ServerChat, up to and including the wide string.
  # ClientCheat: one wide string.
  defp cheat(text), do: PacketWriter.new() |> PacketWriter.write_wide_string(text) |> PacketWriter.to_binary()

  defp system_text(payload) do
    {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
    {:ok, _chat_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _flags, r} = PacketReader.read_bits(r, 3)
    {:ok, _from_realm_id, r} = PacketReader.read_bits(r, 14)
    {:ok, _from_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _from_name, r} = PacketReader.read_wide_string(r)
    {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _r} = PacketReader.read_wide_string(r)
    text
  end
end
