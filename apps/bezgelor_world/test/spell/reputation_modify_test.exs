defmodule BezgelorWorld.Spell.ReputationModifyTest do
  @moduledoc """
  ReputationModify (Spell4Effects 37, 70 rows) did nothing.

  * Its "Add Reputation" rows (dataBits02 1) give reputation: "Add Reputation - Gallow" (spell
    31514) is +100 with The Algoroc Accord (260), which the tracker applies and the client is told
    of (ServerReputationUpdate).
  * Its lasting rows override the player's standing with a faction while they last: "Settler Buff
    - Auroria Tract 1 - Canimid No Aggro" (31078) makes the player's standing with faction 882
    +32000 for 15 minutes (ServerReputationOverrideAdd), and the override goes with the aura
    (ServerReputationOverrideRemove).
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.MemoryStore
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerAuras}

  @character_id 4353
  @position {4125.596, -686.9635, -5246.481}

  @add_gallow 31_514
  @algoroc 260
  @canimid_no_aggro 31_078
  @canimid 882
  # Auroria: the buff lasts while its caster is there (Prerequisite 8489, InSubZone 36), checked every 250 ms.
  @auroria 36

  setup do
    world_id = 951_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      Progress.stop(@character_id)
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  # Enter the zone and start the tracker, as the world entry handler does.
  defp join(zone, world_id, conn, id \\ @character_id, level \\ 6) do
    player = %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "Tester#{id}",
      level: level,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: id,
      name: "Tester#{id}",
      class: 1,
      race: 1,
      level: level,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: world_id,
      world_zone_id: @auroria,
      title: 0
    }

    :ok = Instance.enter(zone, player, character, conn)
    {:ok, _} = Progress.start_tracker(conn, character)
    Progress.attach_zone(id, zone, player.guid)
    player.guid
  end

  defp receive_packet(opcode, timeout \\ 3_000) do
    assert_receive {:sent, ^opcode, data}, timeout
    if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
    data
  end

  defp float(bits), do: (<<v::float-32>> = <<bits::32>>; v)

  defp cast(zone, guid, spell4_id),
    do: Instance.cast_spell(zone, guid, %{spell4_id: spell4_id, target_id: guid, user_initiated: false})

  defp player_info({world_id, instance_id}, guid) do
    state = GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)
    state.player_info[guid]
  end

  test "an Add Reputation spell raises the player's reputation", %{zone: zone, world_id: w} do
    guid = join(zone, w, fake_connection())
    cast(zone, guid, @add_gallow)

    r = PacketReader.new(receive_packet(:server_reputation_update))
    {:ok, faction, r} = PacketReader.read_bits(r, 14)
    {:ok, bits, _} = PacketReader.read_bits(r, 32)
    assert faction == @algoroc
    assert float(bits) == 100.0
    {:ok, progress} = Progress.state(@character_id)
    assert progress.reputation[@algoroc] == 100.0
  end

  test "a lasting ReputationModify overrides the standing while it lasts", %{zone: zone, world_id: w} do
    guid = join(zone, w, fake_connection())
    cast(zone, guid, @canimid_no_aggro)

    r = PacketReader.new(receive_packet(:server_reputation_override_add))
    {:ok, unit, r} = PacketReader.read_uint32(r)
    {:ok, faction, r} = PacketReader.read_bits(r, 14)
    {:ok, bits, _} = PacketReader.read_bits(r, 32)
    assert {unit, faction, float(bits)} == {guid, @canimid, 32_000.0}
    assert PlayerAuras.reputation_overrides(player_info(zone, guid)) == %{@canimid => 32_000.0}

    # The reputation itself is not touched.
    refute_received {:sent, :server_reputation_update, _}

    assert {:ok, _} = Instance.clear_auras(zone, guid)
    r = PacketReader.new(receive_packet(:server_reputation_override_remove))
    {:ok, ^guid, r} = PacketReader.read_uint32(r)
    {:ok, @canimid, _} = PacketReader.read_bits(r, 14)
    assert PlayerAuras.reputation_overrides(player_info(zone, guid)) == %{}
  end
end
