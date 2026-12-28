defmodule BezgelorWorld.Travel.RapidTransportTest do
  @moduledoc """
  Rapid Transport end to end (NexusForever ClientRapidTransportHandler ->
  Spell4 82922 -> RapidTransport effect -> Player.TeleportTo), with the spell's
  cooldown carried to the destination. The test process is the connection.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{Connection, PacketReader, PacketWriter}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.Handler.RapidTransportHandler
  alias BezgelorWorld.RapidTransport
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @world_a 625
  # TaxiNode 9: WorldLocation2 17240 in world 170, AutoUnlockLevel 0.
  @node 9
  @node_world 170
  # TaxiNode 5: AutoUnlockLevel 3.
  @level_3_node 5
  @rapid_transport 82922
  # The fare to node 9 (contentTier 1) from another world: 1 x 2,500 (GameFormula 1310
  # datafloat01) + 1 x 40 x 132.75 (1310 datafloat0 x 952 datafloat0) copper.
  @fare_to_node 7_810
  @purse 100_000

  setup do

    {:ok, account} =
      Accounts.create_account("taxi#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "TaxiRealm", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Taxitester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: @world_a,
        world_zone_id: 0,
        location_x: 160.0,
        location_y: -952.0,
        location_z: 350.0
      })

    {:ok, _} = BezgelorDb.Inventory.modify_currency(character.id, :gold, @purse)

    on_exit(fn ->
      for world <- [@world_a, @node_world], do: InstanceSupervisor.stop_instance(world, 1)
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {:reply_multi_world_encrypted, _, state} = WorldEntryHandler.handle(<<>>, state)
    flush()

    {:ok, character: character, state: state, guid: EntityId.player(character.id)}
  end

  defp flush do
    receive do
      _ -> flush()
    after
      50 -> :ok
    end
  end

  defp rapid_transport(node) do
    PacketWriter.new()
    |> PacketWriter.write_bits(node, 14)
    |> PacketWriter.write_bits(1234, 32)
    |> PacketWriter.to_binary()
  end

  # Read fields LSB-first as the client does: :u32 or a bit width.
  defp fields(data, widths) do
    {values, _} =
      Enum.map_reduce(widths, PacketReader.new(data), fn
        :u32, r -> {:ok, v, r} = PacketReader.read_uint32(r); {v, r}
        n, r -> {:ok, v, r} = PacketReader.read_bits(r, n); {v, r}
      end)

    values
  end

  defp sent(opcode) do
    receive do
      {:"$gen_cast", {:send_packet, ^opcode, data}} -> data
    after
      1_000 -> flunk("#{opcode} not sent")
    end
  end

  test "the cast's RapidTransport effect teleports to the node, cooldown carried over",
       %{state: state, guid: guid} do
    zone = {@world_a, 1}
    assert {:ok, ^state} = RapidTransportHandler.handle(rapid_transport(@node), state)

    # ServerSpellStart for Rapid Transport (5 s cast); run it now.
    assert [cast_id, @rapid_transport] = fields(sent(:server_spell_start), [:u32, 18])
    [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, zone)
    send(pid, {:spell_execute, guid, cast_id})

    sent(:server_spell_cooldown_start)
    sent(:server_spell_go)
    assert_receive {:teleport_to, location}, 1_000
    assert %{world_id: @node_world, position: {x, _, _}} = location
    assert_in_delta x, 4330.6, 0.1
    # The trip carries its fare; the zone has taken nothing itself.
    assert %{fare: %{copper: @fare_to_node}} = location
    assert purse(state) == @purse

    # What the connection does with it: the fare is paid as it goes (report 762: it was
    # free), the client told the new total.
    assert {:ok, packets, state} = RapidTransport.ride(state, location)
    assert List.keyfind(packets, :server_combat_reward, 0)
    assert purse(state) == @purse - @fare_to_node
    assert Instance.player_count(zone) == 0

    # The 1 h cooldown goes with the player: in the re-sent ServerCooldownList...
    {:server_cooldown_list, list} = List.keyfind(packets, :server_cooldown_list, 0)
    assert [1, 1, @rapid_transport] = fields(list, [:u32, 3, 18])

    # ...and in the destination's caster.
    {:reply_multi_world_encrypted, _, state} = WorldEntryHandler.handle(<<>>, state)
    flush()
    assert state.session_data.world_id == @node_world
    refute Map.has_key?(state.session_data, :carried_cooldowns)

    guid = state.session_data.entity_guid
    Instance.cast_spell({@node_world, 1}, guid, %{spell4_id: @rapid_transport, taxi_node: @node})
    assert [_, @rapid_transport, result] = fields(sent(:server_spell_cast_result), [:u32, 18, 9])
    assert result == Caster.cast_results().spell_cooldown
  end

  test "a node above the player's level or an unknown node is rejected", %{state: state} do
    assert {:ok, ^state} = RapidTransportHandler.handle(rapid_transport(@level_3_node), state)
    assert {:ok, ^state} = RapidTransportHandler.handle(rapid_transport(0x3FFF), state)
    refute_receive {:"$gen_cast", {:send_packet, :server_spell_start, _}}, 200
  end

  test "Caster: RapidTransport and Teleport effects make teleport actions after SpellGo" do
    unit = %{guid: 0x2000_0001, type: :player, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0},
             level: 1, health: 100, max_health: 100, alive?: true, faction: 167}

    {caster, _} = Caster.cast(Caster.new(), %{spell4_id: @rapid_transport, taxi_node: @node}, unit, 0)
    [id] = Map.keys(caster.pending)
    {_caster, actions} = Caster.execute(caster, id, unit, 5_000, %{})

    go = Enum.find_index(actions, &match?({:to_all, :server_spell_go, _}, &1))
    tp = Enum.find_index(actions, &match?({:teleport, _, _}, &1))
    assert go < tp
    # The teleport names the node whose fare it owes: neither goes without the other.
    assert {:teleport, 0x2000_0001, %{world_id: @node_world, taxi_node: @node, rotation: {yaw, _, _}}} =
             Enum.at(actions, tp)

    assert_in_delta yaw, 0.0, 1.0e-6
  end

  # Cast Rapid Transport and run it, `before` it goes. What the connection is sent.
  defp depart(state, guid, before) do
    assert {:ok, ^state} = RapidTransportHandler.handle(rapid_transport(@node), state)
    assert [cast_id, @rapid_transport] = fields(sent(:server_spell_start), [:u32, 18])
    [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {@world_a, 1})
    before.()
    send(pid, {:spell_execute, guid, cast_id})
    assert_receive {:teleport_to, location}, 1_000
    {pid, location}
  end

  test "a fare that cannot be written: no ride, nothing taken, the zone goes on",
       %{state: state, guid: guid} do
    # Rolled back with the test's transaction.
    refuse = fn ->
      BezgelorDb.Repo.query!("ALTER TABLE character_currencies ADD CONSTRAINT test_refuse CHECK (false) NOT VALID")
    end

    {pid, location} = depart(state, guid, refuse)
    assert Process.alive?(pid)

    assert {:error, {:fare_not_taken, _}, [], ^state} = RapidTransport.ride(state, location)
    # The connection's own path with the same message.
    assert {:noreply, ^state} = Connection.handle_info({:teleport_to, location}, state)
    assert purse(state) == @purse
    assert Instance.player_count({@world_a, 1}) == 1
  end

  test "a ride refused after the fare is taken gives the fare back", %{state: state, guid: guid} do
    {_pid, location} = depart(state, guid, fn -> :ok end)
    busy = put_in(state.session_data[:pending_teleport], true)

    assert {:error, :pending, packets, _state} = RapidTransport.ride(busy, location)
    # Taken, then given back: the client is told both totals.
    assert Enum.count(packets, &match?({:server_combat_reward, _}, &1)) == 2
    assert purse(state) == @purse
  end

  defp purse(state), do: Map.fetch!(BezgelorDb.Inventory.money(state.session_data.character_id), 1)

  test "a player who cannot pay the fare is refused and does not travel", %{state: state} do
    {:ok, _} =
      BezgelorDb.Inventory.modify_currency(state.session_data.character_id, :gold, -@purse)

    assert {:reply_world_encrypted, :server_generic_error, <<0x14, _::binary>>, ^state} =
             RapidTransportHandler.handle(rapid_transport(@node), state)

    refute_receive {:"$gen_cast", {:send_packet, :server_spell_start, _}}, 200
  end

  test "the fare follows the client's formula" do
    # Another world: the tier's 2,500 on top of the base.
    assert RapidTransport.price(@node, @world_a, {160.0, -952.0, 350.0}) == {:ok, @fare_to_node}
    # The same world: the distance to the node on top of the base (5,310), here about 10 m.
    assert {:ok, fare} = RapidTransport.price(@node, @node_world, {4330.6, 2074.5, -5207.1})
    assert fare in 5_319..5_320
    # Node 1 (contentTier 0) in world 625, about a metre away: the distance alone.
    assert {:ok, 1} = RapidTransport.price(1, @world_a, {160.0, -952.0, 350.0})
    assert RapidTransport.price(0x3FFF, @world_a, {0.0, 0.0, 0.0}) == :error
  end
end
