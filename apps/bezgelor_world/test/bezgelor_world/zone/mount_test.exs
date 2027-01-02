defmodule BezgelorWorld.Zone.MountTest do
  @moduledoc """
  Mounts end to end in a zone instance (NexusForever SummonMount, VehicleEntity,
  Player.Dismount): summoning by casting the mount spell, riding (the client
  moves the mount), dismounting, and what other players see. Every packet sent
  to either player is checked against the client's parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, PacketWriter}
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  alias BezgelorProtocol.Packets.World.{
    Server089B,
    ServerEntityFaction,
    ServerMovementControl,
    ServerVehiclePassengerAdd,
    ServerVehiclePassengerRemove
  }

  # [PMOUNT] Summon Spell - Ground Mount - Equivar: 1.5 s cast, Creature2 8725, UnitVehicle 1.
  @equivar 2823
  @rider EntityId.player(81)
  @watcher EntityId.player(82)
  @pos {1000.0, 10.0, 1000.0}

  setup do
    world_id = 950_000 + System.unique_integer([:positive])

    {:ok, _zone_pid} =
      InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  # A fake connection: every packet sent to it is reported (with the client's
  # verdict) as {:sent, tag, opcode, data, verdict}; control changes as
  # {:control, tag, guid}.
  defp connection(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            send(test, {:sent, tag, opcode, data, if(ClientOracle.available?(), do: ClientOracle.accepts?(opcode, data), else: :ok)})

          {:control_unit, guid} ->
            send(test, {:control, tag, guid})

          {:control_unit, guid, :mount} ->
            send(test, {:control, tag, guid})

          _ ->
            :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn, guid, id, position \\ @pos) do
    player = %Entity{
      guid: guid,
      type: :player,
      name: "P#{id}",
      level: 3,
      position: position,
      rotation: {0.5, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    character = %{id: id, name: "P#{id}", race: 1, sex: 0, class: 1, level: 3, faction_id: 167}
    :ok = Instance.enter(zone, player, character, conn)
  end

  # Packets sent to `tag` until (and including) the first one `match?` accepts,
  # each checked by the client. (The fake connection checks every packet with
  # the client's parser, which takes a while: wait for packets, not for time.)
  defp collect_until(tag, match?, timeout \\ 6_000)

  defp collect_until(tag, opcode, timeout) when is_atom(opcode),
    do: collect_until(tag, &match?({^opcode, _}, &1), timeout)

  defp collect_until(tag, match?, timeout) do
    receive do
      {:sent, ^tag, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"

        if match?.({op, data}),
          do: [{op, data}],
          else: [{op, data} | collect_until(tag, match?, timeout)]
    after
      timeout -> flunk("#{tag}: the expected packet didn't come within #{timeout} ms")
    end
  end

  defp collect_for(tag, ms) do
    receive do
      {:sent, ^tag, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        [{op, data} | collect_for(tag, ms)]
    after
      ms -> []
    end
  end

  # Drops the packets already sent to `tag` (not checked again).
  defp flush_sent(tag) do
    receive do
      {:sent, ^tag, _op, _data, _verdict} -> flush_sent(tag)
    after
      0 -> :ok
    end
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp ops(packets), do: Enum.map(packets, &elem(&1, 0))

  # ServerEntityPropertiesUpdate with only MountSpeedMultiplier (191).
  defp mount_speed?({:server_entity_properties_update, <<_unit::32, 1, 191, _::binary>>}),
    do: true

  defp mount_speed?(_packet), do: false

  # The mount speed at its riding value: the riding skill (x1.0) and the mount sprint (x1.5). The
  # sprint follows the movement mode (Zone.Mobility, #1560) and is cast after the riding spells, so
  # an update at 1.0 can come first; a session that has sent no mode counts as Sprint mode.
  defp mount_sprinting?(
         {:server_entity_properties_update,
          <<_unit::32, 1, 191, _base::little-float-32, value::little-float-32>>}
       ),
       do: value == 1.5

  defp mount_sprinting?(_packet), do: false

  defp unit_of({_op, <<guid::little-32, _::binary>>}), do: guid

  defp mount_of({world_id, instance_id}, guid) do
    state = GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)
    state.player_info[guid].mount
  end

  # The packets of the summon sequence, in the order sent.
  @summon_ops [
    :server_entity_create,
    :server_path_scientist_unit_scan_parameters,
    :server_interaction_change,
    :server089b,
    :server_vehicle_passenger_add,
    :server_movement_control,
    :server_entity_faction,
    :server_entity_command
  ]

  # Mount up: cast the Equivar; the pilot's packets up to its new mount speed
  # (sent last, after the riding spells are cast).
  defp mount_up(zone) do
    Instance.cast_spell(zone, @rider, %{spell4_id: @equivar})
    sent = collect_until(:rider, &mount_sprinting?/1)
    assert_receive {:control, :rider, mount_guid} when is_integer(mount_guid), 1_000
    {mount_guid, sent}
  end

  @dismount_ops [
    :server_entity_command,
    :server_vehicle_passenger_remove,
    :server_movement_control,
    :server_entity_destroy
  ]

  # The pilot's own client is taken off the mount first (its commands, as a taxi
  # landing's), then the passenger goes, control comes back, and the mount goes
  # last: off the platform before the platform goes. Without its own commands
  # the pilot's client unlinked it with the mount and it stayed unseen.
  defp assert_off_mount_first(sent, mount) do
    order =
      for {op, data} = packet <- sent,
          op in @dismount_ops,
          op != :server_entity_command or unit_of(packet) == @rider,
          op != :server_entity_destroy or unit_of(packet) == mount,
          do: {op, data}

    assert ops(order) == @dismount_ops
  end

  test "dismounting takes the pilot off the mount for everyone, the pilot included" do
    alias BezgelorProtocol.Packets.World.{ServerEntityCommand, ServerEntityDestroy}

    mount = %{
      guid: 5_000_001,
      owner: @rider,
      position: {1.0, 2.0, 3.0},
      rotation: {0.5, 0.0, 0.0}
    }

    assert [
             {:all, %ServerEntityCommand{guid: @rider, server_controlled: true, commands: cmds}},
             {:all, %ServerVehiclePassengerRemove{self: 5_000_001, passenger: @rider}},
             {:player, %ServerMovementControl{ticket: 1, immediate: true, unit_id: @rider}},
             {:all, %ServerEntityDestroy{guid: 5_000_001}}
           ] = BezgelorWorld.Zone.Mounts.dismount(mount)

    assert cmds ==
             BezgelorProtocol.TaxiFlight.off_vehicle_commands({1.0, 2.0, 3.0}, {0.5, 0.0, 0.0})
  end

  test "recasting the mount from the bar dismounts the pilot for its own client", %{zone: zone} do
    rider = connection(:rider)
    enter(zone, rider, @rider, 81)
    {mount, _} = mount_up(zone)
    # Let the riding spells' updates settle (how many there are depends on the movement mode, #1560).
    collect_for(:rider, 500)

    # The mount's button on the bar casts its spell again: a user cast dismounts first.
    Instance.cast_spell(zone, @rider, %{spell4_id: @equivar})

    sent =
      collect_until(
        :rider,
        &match?({:server_entity_destroy, <<^mount::little-32, _::binary>>}, &1)
      )

    assert_off_mount_first(sent, mount)
    assert_receive {:control, :rider, nil}, 1_000
    assert mount_of(zone, @rider) == nil
  end

  test "casting the mount spell summons the mount and seats the pilot", %{zone: zone} do
    rider = connection(:rider)
    watcher = connection(:watcher)
    enter(zone, rider, @rider, 81)
    enter(zone, watcher, @watcher, 82)

    {mount, sent} = mount_up(zone)
    order = ops(sent)

    # The cast (1.5 s), then NexusForever's summon and PassengerAdd sequence,
    # then the riding skill and mount sprint casts.
    assert Enum.member?(order, :server_spell_start)
    assert Enum.filter(order, &(&1 in @summon_ops)) |> Enum.take(-8) == @summon_ops

    assert Enum.any?(sent, &match?({:server_entity_create, <<^mount::little-32, _::binary>>}, &1))

    assert {:server089b,
            encode(%Server089B{self: @rider, vehicle: mount, seat_type: 0, seat_position: 0})} in sent

    assert {:server_movement_control,
            encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: mount})} in sent

    assert {:server_entity_faction, encode(%ServerEntityFaction{unit_id: mount, faction: 167})} in sent

    # The riding skill (x1.0) and mount sprint (x1.5) make MountSpeedMultiplier 1.5.
    riding = Enum.drop_while(sent, &(elem(&1, 0) != :server_entity_command))
    assert Enum.count(riding, &match?({:server_spell_start, _}, &1)) == 2

    assert List.last(sent) ==
             {:server_entity_properties_update,
              encode(%BezgelorProtocol.Packets.World.ServerEntityPropertiesUpdate{
                unit_id: @rider,
                properties: [{191, 1.0, 1.5}]
              })}

    # The watcher sees the mount and its pilot, not the pilot-only packets.
    seen =
      collect_until(
        :watcher,
        &match?({:server_entity_command, <<@rider::little-32, _::binary>>}, &1)
      )

    assert Enum.any?(seen, &match?({:server_entity_create, <<^mount::little-32, _::binary>>}, &1))

    assert {:server_vehicle_passenger_add,
            encode(%ServerVehiclePassengerAdd{
              self: mount,
              seat_type: 0,
              seat_position: 0,
              unit_id: @rider
            })} in seen

    assert :server_entity_faction in ops(seen)
    refute :server089b in ops(seen)
    refute :server_movement_control in ops(seen)

    assert %{guid: ^mount, creature_id: 8725, vehicle_id: 1, display_info: 22400} =
             mount_of(zone, @rider)
  end

  # The client's mount key sends its press as a ClientCastSpell with ButtonPressed
  # clear (seen 2026-12-02: slot 256, a new cast id, once per press); the handler
  # passes it on as `released`. It was dropped as a key release before.
  test "a mount spell pressed with ButtonPressed clear (the mount key) is cast", %{zone: zone} do
    enter(zone, connection(:rider), @rider, 81)
    {:ok, %{base_spell_id: base}} = BezgelorData.Store.get(:spells, @equivar)

    Instance.cast_spell(zone, @rider, %{
      spell4_base_id: base,
      tier: 1,
      target_id: @rider,
      client_cast_id: 1508,
      confirm_cast: true,
      released: true,
      mount_slot: true
    })

    collect_until(:rider, &mount_speed?/1)
    assert_receive {:control, :rider, mount_guid} when is_integer(mount_guid), 1_000
    assert %{guid: ^mount_guid} = mount_of(zone, @rider)
  end

  # The mount key's press as CastSpellHandler passes it on (Ability slot 256 and up).
  defp mount_key(zone) do
    {:ok, %{base_spell_id: base}} = BezgelorData.Store.get(:spells, @equivar)

    Instance.cast_spell(zone, @rider, %{
      spell4_base_id: base,
      tier: 1,
      target_id: @rider,
      client_cast_id: 1509,
      confirm_cast: true,
      released: true,
      mount_slot: true
    })
  end

  test "the mount key while mounted dismounts and summons nothing", %{zone: zone} do
    enter(zone, connection(:rider), @rider, 81)
    {_mount, _} = mount_up(zone)

    mount_key(zone)
    collect_until(:rider, :server_vehicle_passenger_remove)
    assert mount_of(zone, @rider) == nil

    # No mount cast: still on foot after the 1.5 s cast would have ended.
    refute :server_spell_start in ops(collect_for(:rider, 2_500))
    assert mount_of(zone, @rider) == nil
  end

  # Whether the client sends ClientVehicleDisembark before the key's cast is not known:
  # if it does, the cast that follows is the same press.
  test "the mount key right after leaving the mount summons nothing", %{zone: zone} do
    enter(zone, connection(:rider), @rider, 81)
    {_mount, _} = mount_up(zone)

    Instance.dismount(zone, @rider)
    mount_key(zone)
    collect_until(:rider, :server_vehicle_passenger_remove)
    refute :server_spell_start in ops(collect_for(:rider, 2_500))
    assert mount_of(zone, @rider) == nil

    # A second press later is a summon again.
    mount_key(zone)
    collect_until(:rider, &mount_speed?/1)
    assert %{} = mount_of(zone, @rider)
  end

  test "an equipment change while riding keeps the mount speed", %{zone: zone} do
    enter(zone, connection(:rider), @rider, 81)
    mount_up(zone)

    Instance.refresh_equipment(zone, @rider)

    {:server_entity_properties_update, <<_unit::32, _count, entries::binary>>} =
      collect_until(
        :rider,
        &match?(
          {:server_entity_properties_update, <<_::32, count, _::binary>>} when count > 1,
          &1
        )
      )
      |> List.last()

    values =
      for <<property, _base::little-float-32, value::little-float-32 <- entries>>,
        into: %{},
        do: {property, value}

    assert values[191] == 1.5
  end

  test "riding moves the mount and the pilot; disembarking removes it", %{zone: zone} do
    rider = connection(:rider)
    watcher = connection(:watcher)
    enter(zone, rider, @rider, 81)
    enter(zone, watcher, @watcher, 82)
    {mount, _} = mount_up(zone)

    collect_until(
      :watcher,
      &match?({:server_entity_command, <<@rider::little-32, _::binary>>}, &1)
    )

    # The client moves the mount; the connection reports it as the player's move.
    Instance.player_moved(zone, @rider, {1030.0, 11.0, 990.0}, {1.0, 0.0, 0.0})
    moved = mount_of(zone, @rider)
    assert moved.position == {1030.0, 11.0, 990.0}
    assert moved.rotation == {1.0, 0.0, 0.0}
    {:ok, rider_entity} = Instance.get_entity(zone, @rider)
    assert rider_entity.position == {1030.0, 11.0, 990.0}

    # The riding spells land as auras after the mount appears (their
    # MountSpeedMultiplier updates); let them arrive first (how many depends on the movement mode, #1560).
    collect_for(:rider, 500)

    # ClientVehicleDisembark.
    Instance.dismount(zone, @rider)
    sent = collect_until(:rider, &mount_speed?/1)

    assert_off_mount_first(sent, mount)

    assert {:server_movement_control,
            encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: @rider})} in sent

    # MountSpeedMultiplier back to 1.0.
    assert List.last(sent) ==
             {:server_entity_properties_update,
              encode(%BezgelorProtocol.Packets.World.ServerEntityPropertiesUpdate{
                unit_id: @rider,
                properties: [{191, 1.0, 1.0}]
              })}

    assert_receive {:control, :rider, nil}, 1_000
    assert mount_of(zone, @rider) == nil

    # The watcher: the pilot standing where the mount was (off the platform
    # before the platform goes, Zone.Vehicles), passenger gone, mount gone.
    seen =
      collect_until(
        :watcher,
        &match?({:server_entity_destroy, <<^mount::little-32, _::binary>>}, &1)
      )

    assert Enum.filter(
             ops(seen),
             &(&1 in [
                 :server_entity_command,
                 :server_vehicle_passenger_remove,
                 :server_entity_destroy
               ])
           )
           |> Enum.take(-3) == [
             :server_entity_command,
             :server_vehicle_passenger_remove,
             :server_entity_destroy
           ]

    assert Enum.any?(
             seen,
             &match?({:server_entity_command, <<@rider::little-32, _::binary>>}, &1)
           )

    assert {:server_vehicle_passenger_remove,
            encode(%ServerVehiclePassengerRemove{self: mount, passenger: @rider})} in seen

    # A second disembark (the client sends two when swapping mounts) does nothing.
    Instance.dismount(zone, @rider)
    refute :server_vehicle_passenger_remove in ops(collect_for(:rider, 500))
  end

  # The command that puts the rider down: the usual one, with the speed of the fall at its end.
  defp assert_falls_on(sent, mount, speed) do
    assert_off_mount_first(sent, mount)

    {_, <<@rider::little-32, time::little-32, _::binary>> = own} =
      Enum.find(sent, &(unit_of(&1) == @rider and elem(&1, 0) == :server_entity_command))

    assert own ==
             encode(%BezgelorProtocol.Packets.World.ServerEntityCommand{
               guid: @rider,
               time: time,
               server_controlled: true,
               commands:
                 BezgelorProtocol.TaxiFlight.off_vehicle_commands({1030.0, 188.0, 990.0}, {1.0, 0.0, 0.0}) ++
                   [%{type: :set_velocity_keys, keys: [{time, {0.0, -speed, 0.0}}], blend: false}]
             })
  end

  defp ride_at(zone, position) do
    enter(zone, connection(:rider), @rider, 81)
    {mount, _} = mount_up(zone)
    collect_for(:rider, 500)
    Instance.player_moved(zone, @rider, position, {1.0, 0.0, 0.0})
    mount
  end

  defp until_gone(mount),
    do: collect_until(:rider, &match?({:server_entity_destroy, <<^mount::little-32, _::binary>>}, &1))

  test "a pilot who leaves the mount in the middle of a fall goes on falling", %{zone: zone} do
    mount = ride_at(zone, {1030.0, 188.0, 990.0})
    {world_id, instance_id} = zone

    # ClientVehicleDisembark, from a connection whose client says it is in the air at 27.5 m/s downwards.
    session = %{world_id: world_id, instance_id: instance_id, entity_guid: @rider, velocity: {0.0, -27.5, 0.0}, move_state: 0x04}
    {:ok, _} = BezgelorProtocol.Handler.VehicleDisembarkHandler.handle(<<>>, %{session_data: session})
    assert_falls_on(until_gone(mount), mount, 27.5)
  end

  test "so does one who presses the mount key", %{zone: {world_id, instance_id} = zone} do
    mount = ride_at(zone, {1030.0, 188.0, 990.0})
    {:ok, %{base_spell_id: base}} = BezgelorData.Store.get(:spells, @equivar)

    # ClientCastSpell: a cast id, the first mount slot (256), no target, ButtonPressed clear.
    press = <<1510::little-32, 256::little-16, 0::little-32, 0>>

    session = %{
      world_id: world_id,
      instance_id: instance_id,
      entity_guid: @rider,
      character_id: 81,
      mount_abilities: [base],
      velocity: {0.0, -27.5, 0.0},
      move_state: 0x04
    }

    {:ok, _} = BezgelorProtocol.Handler.CastSpellHandler.handle(press, %{session_data: session})
    assert_falls_on(until_gone(mount), mount, 27.5)
  end

  test "a pilot who is put back where they boarded gets no speed" do
    mount = %{
      guid: 5_000_001,
      owner: @rider,
      position: {1.0, 2.0, 3.0},
      rotation: {0.5, 0.0, 0.0},
      return_to: {{9.0, 2.0, 9.0}, {0.0, 0.0, 0.0}}
    }

    [{:all, %{commands: commands}} | _] = BezgelorWorld.Zone.Mounts.dismount(mount, falling: 27.5)
    assert commands == BezgelorProtocol.TaxiFlight.off_vehicle_commands({1.0, 2.0, 3.0}, {0.5, 0.0, 0.0})
  end

  test "a cast while mounted dismounts first", %{zone: zone} do
    rider = connection(:rider)
    enter(zone, rider, @rider, 81)
    {_mount, _} = mount_up(zone)

    # Relentless Strikes (Spell4Base 38017, Spell4 32078).
    Instance.cast_spell(zone, @rider, %{spell4_base_id: 38017, client_cast_id: 7})
    sent = collect_until(:rider, :server_vehicle_passenger_remove)
    assert mount_of(zone, @rider) == nil

    refute Enum.any?(
             sent,
             &match?({:server_spell_start, <<_::32, 32078::little-32, _::bits>>}, &1)
           )

    collect_until(:rider, :server_spell_start)
  end

  test "a player arriving later sees the mount with its pilot", %{zone: zone} do
    rider = connection(:rider)
    enter(zone, rider, @rider, 81)
    {mount, _} = mount_up(zone)

    watcher = connection(:watcher)
    enter(zone, watcher, @watcher, 82)

    seen =
      collect_until(
        :watcher,
        &match?({:server_entity_command, <<@rider::little-32, _::binary>>}, &1)
      )

    creates = for {:server_entity_create, _} = p <- seen, do: unit_of(p)
    assert @rider in creates
    assert mount in creates
  end

  test "leaving the zone while mounted takes the mount away", %{zone: zone} do
    rider = connection(:rider)
    watcher = connection(:watcher)
    enter(zone, rider, @rider, 81)
    enter(zone, watcher, @watcher, 82)
    {mount, _} = mount_up(zone)

    collect_until(
      :watcher,
      &match?({:server_entity_command, <<@rider::little-32, _::binary>>}, &1)
    )

    {:ok, _entity} = Instance.leave(zone, @rider)

    seen =
      collect_until(
        :watcher,
        &match?({:server_entity_destroy, <<@rider::little-32, _::binary>>}, &1)
      )

    assert :server_vehicle_passenger_remove in ops(seen)
    assert mount in for({:server_entity_destroy, _} = p <- seen, do: unit_of(p))
  end

  test "a hit from a creature knocks the pilot off", %{zone: zone, world_id: world_id} do
    rider = connection(:rider)
    enter(zone, rider, @rider, 81)
    {mount, _} = mount_up(zone)

    # A hostile Famished Boreal Snowstalker next to the rider.
    {:ok, guid} = CreatureManager.spawn_creature(1, {1003.0, 10.0, 1000.0}, world_id)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        %{
          c
          | entity: %{c.entity | creature_id: 11441, level: 3},
            ai: AI.new({1003.0, 10.0, 1000.0}, wander_enabled: false)
        }
        # Dominion (166): hostile to the Exile rider.
        |> Map.put(:spawn_def, %{faction1: 166, faction2: 166, entity_type: 0})
      end)

    CreatureViewers.add(guid, rider)
    sent = collect_until(:rider, :server_vehicle_passenger_remove, 10_000)
    assert mount_of(zone, @rider) == nil

    # The mount goes and the combat log says so (CombatLogMount, type 25 in
    # the low 6 bits, dismounted).
    rest =
      collect_until(:rider, fn
        {:server_combat_log, <<type, _::binary>>} -> Bitwise.band(type, 0x3F) == 25
        _ -> false
      end)

    assert Enum.any?(
             rest,
             &match?({:server_entity_destroy, <<^mount::little-32, _::binary>>}, &1)
           )

    assert_off_mount_first(sent ++ rest, mount)

    CreatureViewers.remove(guid, rider)
  end

  # The Mark IX Rocket Bike of "Storm the Gates" (4670): activate spell 39310, a SummonVehicle of
  # Creature2 22404 on UnitVehicle 317. Its vehicle bar is the pilot's own (Zone.Mounts.vehicle_bar/1),
  # so the pilot stays aboard when a creature hits it (report 4670: the bike vanished on the first hit).
  @rocket_bike 39_310

  test "a hit from a creature does not take the pilot off the rocket bike", %{
    zone: zone,
    world_id: world_id
  } do
    rider = connection(:rider)
    enter(zone, rider, @rider, 81)
    Instance.cast_spell(zone, @rider, %{spell4_id: @rocket_bike})
    BezgelorWorld.TestHelpers.wait_until(fn -> mount_of(zone, @rider) != nil end, 6_000)
    bike = mount_of(zone, @rider).guid
    # Entry and summon packets are not the hit's: only what comes after the spawn counts.
    flush_sent(:rider)

    # The same hostile snowstalker as the mount's test above, next to the rider.
    {:ok, guid} = CreatureManager.spawn_creature(1, {1003.0, 10.0, 1000.0}, world_id)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        %{
          c
          | entity: %{c.entity | creature_id: 11441, level: 3},
            ai: AI.new({1003.0, 10.0, 1000.0}, wander_enabled: false)
        }
        |> Map.put(:spawn_def, %{faction1: 166, faction2: 166, entity_type: 0})
      end)

    CreatureViewers.add(guid, rider)

    # Every hit sends the pilot its health (ServerPlayerHealthUpdate), after whatever the hit
    # does to the mount. No passenger removal came before it, and the bike is still the mount.
    sent = collect_until(:rider, :server_player_health_update, 10_000)
    refute :server_vehicle_passenger_remove in ops(sent)
    assert %{guid: ^bike} = mount_of(zone, @rider)

    CreatureViewers.remove(guid, rider)
  end

  # Reports 2704, 2716 and 3288: a landing's damage took the rider off the hoverboard.
  describe "a fall while riding" do
    setup do
      previous = Application.get_env(:bezgelor_world, :fall_damage)
      Application.put_env(:bezgelor_world, :fall_damage, :on)
      on_exit(fn -> Application.put_env(:bezgelor_world, :fall_damage, previous || :on) end)
    end

    # 30 m measured: 37.5 % of the maximum health.
    test "takes health and leaves the rider mounted", %{zone: zone} do
      enter(zone, connection(:rider), @rider, 81)
      {mount, _} = mount_up(zone)
      # The riding spells' updates come after the summon; what follows the landing is the fall's.
      collect_for(:rider, 500)
      {:ok, %{health: health, max_health: max}} = Instance.get_entity(zone, @rider)

      Instance.fall_landed(zone, @rider, 30.0)
      # The health update comes after whatever the damage does to the mount.
      sent = collect_until(:rider, :server_player_health_update)

      refute :server_vehicle_passenger_remove in ops(sent)
      assert %{guid: ^mount} = mount_of(zone, @rider)
      {:ok, %{health: left}} = Instance.get_entity(zone, @rider)
      # (a regeneration tick may come between the two)
      assert left in (health - trunc(max * 0.375))..(health - 1)//1
    end

    test "that kills ends the ride", %{zone: zone} do
      enter(zone, connection(:rider), @rider, 81)
      {_mount, _} = mount_up(zone)

      Instance.fall_landed(zone, @rider, 60.0)
      collect_until(:rider, :server_vehicle_passenger_remove)
      BezgelorWorld.TestHelpers.wait_until(fn -> mount_of(zone, @rider) == nil end)
    end
  end

  describe "riding licences (AddSpell and Disembark)" do
    # Advanced Riding License (item 49296): AddSpell 75441 (Riding Skill 2, a MountSpeedMultiplier
    # modifier), then Disembark.
    @advanced_licence 60_333
    @riding_skill_2 75_441

    test "the Riding Skill passive is one of the riding spells once learned" do
      alias BezgelorWorld.Zone.Mounts

      refute @riding_skill_2 in Mounts.riding_spells()
      assert @riding_skill_2 in Mounts.riding_spells([@riding_skill_2])
      auras = Mounts.speed_auras(%{}, [@riding_skill_2])
      assert Enum.any?(auras, &(&1.spell4_id == @riding_skill_2))
      # A taught spell that is not about mount speed is not cast on the pilot.
      refute 70_864 in Mounts.riding_spells([70_864])
    end

    test "using the licence while riding takes the pilot off the mount", %{zone: zone} do
      enter(zone, connection(:rider), @rider, 81)
      mount_up(zone)
      assert %{} = mount_of(zone, @rider)

      licence = %{spell4_id: @advanced_licence, target_id: @rider, user_initiated: false}
      Instance.cast_spell(zone, @rider, licence)
      collect_until(:rider, :server_vehicle_passenger_remove)
      assert mount_of(zone, @rider) == nil
    end

    test "the licence teaches the character Riding Skill 2 for good, and the next ride is faster",
         %{zone: zone} do
      {_account, character} = account_with_character()
      guid = EntityId.player(character.id)
      enter(zone, connection(:rider), guid, character.id)

      licence = %{spell4_id: @advanced_licence, target_id: guid, user_initiated: false}
      Instance.cast_spell(zone, guid, licence)
      learned = fn -> BezgelorDb.Collections.get_character_spells(character.id) end
      assert BezgelorWorld.TestHelpers.wait_until(fn -> learned.() == [@riding_skill_2] end)

      Instance.cast_spell(zone, guid, %{spell4_id: @equivar})

      speed =
        Stream.repeatedly(fn -> collect_until(:rider, &mount_speed?/1) |> List.last() end)
        |> Enum.find_value(fn {:server_entity_properties_update, <<_::32, _n, entries::binary>>} ->
          values =
            for <<property, _base::little-float-32, value::little-float-32 <- entries>>,
              into: %{},
              do: {property, value}

          if values[191] && values[191] > 1.5, do: values[191]
        end)

      assert speed > 1.5
    end
  end

  describe "the tutorial hoverboard (Navigating Nexus)" do
    # "Hoverboard Equip - NPEU - Part 1" (85562), cast by the Hoverboard Projector's 86744: a
    # SummonMount, then a Proxy on the rider of "Ability Disable - NPEU - Part 1" (85563): CCStateSet
    # AbilityRestriction (27) and a FallingDamageMultiplier modifier, both until removed.
    @board_equip 85_562
    @ability_disable 85_563
    @ability_restriction 27

    defp board_up(zone) do
      Instance.cast_spell(zone, @rider, %{
        spell4_id: @board_equip,
        target_id: @rider,
        user_initiated: false
      })

      assert_receive {:control, :rider, mount_guid} when is_integer(mount_guid), 3_000
      mount_guid
    end

    defp player_info({world_id, instance_id}, guid) do
      GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state).player_info[guid]
    end

    defp restricted?(zone) do
      @ability_restriction in BezgelorWorld.Spell.Auras.cc_states(
        Map.get(player_info(zone, @rider), :auras) || %{}
      )
    end

    # A creature tick now: it checks what the players' lasting spells must keep meeting.
    defp tick({world_id, instance_id} = zone) do
      send(GenServer.whereis(Instance.via_tuple(world_id, instance_id)), {:creature_tick, 1})
      player_info(zone, @rider)
    end

    test "the board holds its rider's abilities, and an ability leaves the rider on the board",
         %{zone: zone} do
      enter(zone, connection(:rider), @rider, 81)
      board = board_up(zone)
      # On the board, under its Ability Disable.
      assert BezgelorWorld.TestHelpers.wait_until(fn -> restricted?(zone) end)
      flush_sent(:rider)

      # Relentless Strikes (Spell4Base 38017): refused, and the rider stays aboard.
      Instance.cast_spell(zone, @rider, %{spell4_base_id: 38017, client_cast_id: 7})
      sent = collect_for(:rider, 1_500)
      refute :server_vehicle_passenger_remove in ops(sent)

      # The board's own spells (the riding spells, Riding License 52539 and the like, and its Ability
      # Disable) are cast after the mount appears and may still be starting here; no other spell
      # starts, Relentless Strikes (32078) included. A Spell4 id is the low 18 bits of the start's
      # second word.
      started =
        for {:server_spell_start, <<_::32, id::little-32, _::bits>>} <- sent,
            do: Bitwise.band(id, 0x3FFFF)

      assert started -- [@ability_disable | BezgelorWorld.Zone.Mounts.riding_spells()] == []
      assert :server_spell_cast_result in ops(sent)
      assert %{guid: ^board} = mount_of(zone, @rider)
    end

    # 85563 stays only while its caster is under the board's 85562 (Spell4Aura
    # prerequisiteIdCasterPersistence 41771, UnderSpell), which the zone checks every creature tick.
    test "the board's restriction stays for the ride, whatever the zone's ticks check", %{zone: zone} do
      enter(zone, connection(:rider), @rider, 81)
      board = board_up(zone)
      assert BezgelorWorld.TestHelpers.wait_until(fn -> restricted?(zone) end)

      tick(zone)
      assert restricted?(zone)

      # Relentless Strikes, after the check: still refused, and the rider stays aboard.
      Instance.cast_spell(zone, @rider, %{spell4_base_id: 38017, client_cast_id: 7})
      assert %{guid: ^board} = mount_of(zone, @rider)

      Instance.dismount(zone, @rider)
      refute restricted?(zone)
      tick(zone)
      refute restricted?(zone)
    end

    test "the ride's end lifts the board's restriction", %{zone: zone} do
      enter(zone, connection(:rider), @rider, 81)
      board_up(zone)
      assert BezgelorWorld.TestHelpers.wait_until(fn -> restricted?(zone) end)

      Instance.dismount(zone, @rider)
      collect_until(:rider, :server_vehicle_passenger_remove)
      refute restricted?(zone)

      refute Enum.any?(
               Map.values(Map.get(player_info(zone, @rider), :auras) || %{}),
               &(&1.spell4_id == @ability_disable)
             )
    end
  end
end
