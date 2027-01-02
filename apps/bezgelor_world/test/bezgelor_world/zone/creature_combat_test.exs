defmodule BezgelorWorld.Zone.CreatureCombatTest do
  @moduledoc """
  Creatures fighting back, end to end in a zone instance: a hostile Famished
  Boreal Snowstalker (Creature2 11441, a level 3 Yeti) aggroes on a player,
  runs to it, hits it with the Yeti auto-attack, chases it, gives up past its
  leash and heals; a player at 0 health dies. Every packet sent is checked
  against the client's parser.
  """
  # Shared viewer registry; real zone timers.
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @snowstalker 11441
  @player EntityId.player(91)
  @player_pos {1000.0, 10.0, 1000.0}

  setup do
    world_id = 940_000 + System.unique_integer([:positive])
    {:ok, _zone_pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    # Every packet the fake connections receive is logged, and checked with the client's
    # parser when the test is over. (Checking each packet before reporting it, as this
    # test used to, takes a Python emulator run per packet: under load the report of a
    # 3 s knockdown reached the test after the knockdown had ended.)
    {:ok, log} = Agent.start(fn -> [] end)
    Process.put(:packet_log, log)
    on_exit(fn -> verify_packets(log) end)

    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp verify_packets(log) do
    packets = Agent.get(log, & &1)
    Agent.stop(log)

    if ClientOracle.available?() do
      rejected =
        packets
        |> Task.async_stream(fn {opcode, data} -> {opcode, ClientOracle.accepts?(opcode, data)} end,
          max_concurrency: System.schedulers_online(),
          timeout: :infinity
        )
        |> Enum.flat_map(fn
          {:ok, {_opcode, :ok}} -> []
          {:ok, {opcode, verdict}} -> [{opcode, verdict}]
        end)

      assert rejected == [], "packets rejected by the client: #{inspect(rejected)}"
    end
  end

  # A Snowstalker at `position`, hostile to the player's faction (171 vs 166),
  # standing still, without deflect/glance/crit luck.
  defp snowstalker(world_id, position, opts \\ []) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        level = Keyword.get(opts, :level, 3)

        %{
          c
          | entity: %{c.entity | creature_id: Keyword.get(opts, :creature_id, @snowstalker), level: level},
            ai: AI.new(position, wander_enabled: false)
        }
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
      end)

    guid
  end

  # Reports every packet sent to this "connection" at once and logs it for `verify_packets/1`.
  defp connection do
    test = self()
    log = Process.get(:packet_log)

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            Agent.cast(log, &[{opcode, data} | &1])
            send(test, {:sent, opcode, data, :ok})

          {:ability_slots_changed, _ref, _slots, packets} ->
            Enum.each(packets, fn {opcode, data} ->
              Agent.cast(log, &[{opcode, data} | &1])
              send(test, {:sent, opcode, data, :ok})
            end)

          {tag, guid} when tag in [:forget_creature, :remember_creature] ->
            send(test, {tag, guid})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn, position \\ @player_pos, character_overrides \\ %{}) do
    player = %Entity{
      guid: @player,
      type: :player,
      name: "Bait",
      level: 3,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    character =
      Map.merge(
        %{id: 91, name: "Bait", race: 1, sex: 0, class: 1, level: 3, faction_id: 166},
        character_overrides
      )

    :ok = Instance.enter(zone, player, character, conn)
  end

  # Wait for a packet.
  defp await(opcode, timeout \\ 3_000) do
    receive do
      {:sent, ^opcode, data, accepted} ->
        assert accepted == :ok, "#{opcode} rejected by the client: #{inspect(accepted)}"
        data

      {:sent, other, _data, accepted} ->
        assert accepted == :ok, "#{other} rejected by the client: #{inspect(accepted)}"
        await(opcode, timeout)
    after
      timeout -> flunk("no #{opcode} within #{timeout} ms")
    end
  end

  # Every packet until (and including) `opcode`, each checked by the client.
  defp collect_until(opcode, timeout \\ 3_000) do
    receive do
      {:sent, op, data, accepted} ->
        assert accepted == :ok, "#{op} rejected by the client: #{inspect(accepted)}"
        if op == opcode, do: [{op, data}], else: [{op, data} | collect_until(opcode, timeout)]
    after
      timeout -> flunk("no #{opcode} within #{timeout} ms")
    end
  end

  defp collect_for(ms) do
    receive do
      {:sent, op, data, accepted} ->
        assert accepted == :ok, "#{op} rejected by the client: #{inspect(accepted)}"
        [{op, data} | collect_for(ms)]
    after
      ms -> []
    end
  end

  defp eventually(fun, timeout) do
    cond do
      fun.() -> true
      timeout <= 0 -> false
      true -> Process.sleep(100) && eventually(fun, timeout - 100)
    end
  end

  defp sheathed(guid, value) do
    alias BezgelorProtocol.Packets.World.ServerEntityStatUpdateInteger

    ClientOracle.encode(ServerEntityStatUpdateInteger, %ServerEntityStatUpdateInteger{
      unit_id: guid,
      stat: ServerEntityStatUpdateInteger.stat_sheathed(),
      value: value
    })
  end

  defp player_health(zone) do
    {:ok, %Entity{health: health}} = Instance.get_entity(zone, @player)
    health
  end

  test "entering the zone sets the player's health from its properties", %{zone: zone} do
    conn = connection()
    enter(zone, conn)

    await(:server_entity_properties_update)
    await(:server_player_health_update)
    # Warrior level 3: BaseHealth 600 (NexusForever property_base).
    assert player_health(zone) == 600
  end

  test "a hostile creature aggroes, runs in, hits the player, and the player is in combat",
       %{zone: zone, world_id: w} do
    conn = connection()
    # 12 units away: inside aggro range (15 + hit radii), outside reach (5 + 2 + 1).
    guid = snowstalker(w, {1012.0, 10.0, 1000.0})
    CreatureViewers.add(guid, conn)
    enter(zone, conn)

    # Everything up to the creature's first attack, in whatever order it came.
    sent = collect_until(:server_spell_go)
    ops = Enum.map(sent, &elem(&1, 0))

    # The creature enters combat, targets the player (and tells it), runs over
    # (a path command) and attacks with the Yeti auto-attack.
    assert {:server_unit_entered_combat, <<guid::little-32, 1::8>>} in sent
    # In the combat pose (StandState Stand), weapons out (Stat Sheathed 0).
    assert {:server_entity_stand_state, <<guid::little-32, 0::little-24>>} in sent
    assert {:server_entity_stat_update_integer, sheathed(guid, 0)} in sent
    assert {:server_entity_aggro_switch, <<guid::little-32, @player::little-32>>} in sent
    assert :server_entity_target_unit in ops
    assert :server_entity_command in ops

    assert Enum.any?(sent, fn {op, data} ->
             op == :server_spell_start and match?(<<_::little-32, 33251::little-32, _::binary>>, data)
           end)

    # The player is in combat too (on its threat list), and loses health (the
    # first swing may be deflected).
    sent = sent ++ collect_for(500)
    assert {:server_unit_entered_combat, <<@player::little-32, 1::8>>} in sent
    assert eventually(fn -> player_health(zone) < 600 end, 6_000)
    CreatureViewers.remove(guid, conn)
  end

  test "chasing a moving player is smooth: no stopping between swings", %{zone: zone, world_id: w} do
    conn = connection()
    guid = snowstalker(w, {1004.0, 10.0, 1000.0})
    CreatureViewers.add(guid, conn)
    enter(zone, conn)
    await(:server_entity_aggro_switch)

    # Walk steadily away at 5 units/s for 3 s (a position update about every
    # 250 ms, as the client sends), sampling every 50 ms whether the creature
    # is moving. The position follows the clock, not the step count: on a
    # loaded machine the test process wakes late, and a player that moved
    # 1.25 units per (late) step walked slower than 5 units/s, so the
    # creature rightly caught up and stopped (the test's old flakiness).
    started = System.monotonic_time(:millisecond)

    samples =
      Enum.flat_map(1..12, fn _step ->
        elapsed = System.monotonic_time(:millisecond) - started
        Instance.player_moved(zone, @player, {1000.0 - 5.0 * (elapsed + 250) / 1000, 10.0, 1000.0}, nil)

        for _ <- 1..5 do
          Process.sleep(50)
          # Visibly moving: its current leg hasn't ended yet (a finished leg
          # with no new one is a creature standing still in the client).
          case Map.get(CreatureManager.get_creature(guid), :move) do
            %{arrives_at: arrives_at} -> arrives_at > System.monotonic_time(:millisecond)
            _ -> false
          end
        end
      end)

    # Once it has started following, it only stops to swing (one attack
    # interval is 2.5 s, so at most two swings in 3 s); before the fix it
    # stopped every time it came back into reach.
    stops =
      samples
      |> Enum.drop_while(&(not &1))
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.count(&(&1 == [true, false]))

    assert stops <= 2, "creature stopped #{stops} times: #{inspect(samples)}"
    CreatureViewers.remove(guid, conn)
  end

  # "[IMMUNE] Immune to CC, Damage (6 seconds)" (54035: AggroImmune for 6 s on the caster, no
  # persistence prerequisite) cast on the player: a hostile creature spawned 12 units away leaves
  # it alone while it lasts and attacks once it has ended. (The holoring boost 82414 lasts only
  # while its caster persistence prerequisite 38579 holds, which an unmounted player fails.)
  test "a hostile creature waits for an AggroImmune aura to end", %{zone: zone, world_id: w} do
    conn = connection()
    enter(zone, conn)
    :ok = Instance.cast_spell(zone, @player, %{spell4_id: 54_035, user_initiated: false})
    assert eventually(fn -> immune?(zone) end, 2_000)

    guid = snowstalker(w, {1012.0, 10.0, 1000.0})
    CreatureViewers.add(guid, conn)
    refute_receive {:sent, :server_unit_entered_combat, <<^guid::little-32, 1::8>>, _}, 3_000
    refute AI.in_combat?(CreatureManager.get_creature(guid).ai)
    assert immune?(zone)

    # 6 s after the cast the aura is gone and the creature attacks.
    assert eventually(fn -> AI.in_combat?(CreatureManager.get_creature(guid).ai) end, 8_000)
    refute immune?(zone)
    CreatureViewers.remove(guid, conn)
  end

  # Void Slip (Spell4 58428, the Spellslinger's, Spell4Base 37920). Its tooltip: "Transition into
  # the Void for 3.5s. Removes all CC effects and drops the caster from any creature threat lists."
  # Its rows are CCStateBreak, ChangePlane (planes 4 and 4 for 3.5 s), a Proxy and a 250 ms
  # SpellEffectImmunity: no ThreatModification, so leaving the creatures' plane is what sheds the
  # fight. Before, ChangePlane was only listed for the client: the player saw the Void's ring and
  # stayed in the fight. A creature fighting the player forgets it, the player leaves combat, the
  # creature does not take it back while the Void lasts, and does once it has ended.
  test "Void Slip takes the player out of a fight while it lasts", %{zone: zone, world_id: w} do
    conn = connection()
    guid = snowstalker(w, {1012.0, 10.0, 1000.0})
    CreatureViewers.add(guid, conn)
    enter(zone, conn, @player_pos, %{class: 7})
    await(:server_entity_aggro_switch)
    assert eventually(fn -> on_threat_list?(guid) and player_in_combat?(zone) end, 3_000)

    :ok = Instance.cast_spell(zone, @player, %{spell4_id: 58_428, user_initiated: false})
    cast_at = System.monotonic_time(:millisecond)

    assert eventually(fn -> not on_threat_list?(guid) and not player_in_combat?(zone) end, 2_000),
           "still on the creature's threat list or in combat after Void Slip"

    # 3 s into the 3.5 s Void, the creature 12 units away still leaves the player alone.
    Process.sleep(max(3_000 - (System.monotonic_time(:millisecond) - cast_at), 0))
    refute on_threat_list?(guid)

    # Out of the Void, the player is within its aggro range again.
    assert eventually(fn -> on_threat_list?(guid) end, 8_000)
    CreatureViewers.remove(guid, conn)
  end

  defp on_threat_list?(guid),
    do: Map.has_key?(CreatureManager.get_creature(guid).ai.threat_table, @player)

  defp player_in_combat?({world_id, instance}) do
    state = GenServer.call(Instance.via_tuple(world_id, instance), :get_state)
    MapSet.member?(state.players_in_combat, @player)
  end

  defp immune?({world_id, instance}) do
    state = GenServer.call(Instance.via_tuple(world_id, instance), :get_state)
    BezgelorWorld.Zone.PlayerAuras.aggro_immune?(state.player_info[@player])
  end

  test "a creature beyond aggro range leaves the player alone", %{zone: zone, world_id: w} do
    conn = connection()
    guid = snowstalker(w, {1040.0, 10.0, 1000.0})
    CreatureViewers.add(guid, conn)
    enter(zone, conn)

    refute_receive {:sent, :server_unit_entered_combat, _, _}, 1_500
    refute AI.in_combat?(CreatureManager.get_creature(guid).ai)
    CreatureViewers.remove(guid, conn)
  end

  test "past its leash the creature gives up, goes back and heals", %{zone: zone, world_id: w} do
    conn = connection()
    guid = snowstalker(w, {1012.0, 10.0, 1000.0})
    CreatureViewers.add(guid, conn)
    enter(zone, conn)
    await(:server_entity_aggro_switch)

    # Hurt it, then run 60 units away: it chases, passes its leash and evades.
    :ok = Instance.update_creature(zone, guid, &put_in(&1.entity.health, 50))
    Instance.player_moved(zone, @player, {1060.0, 10.0, 1000.0}, nil)

    assert <<^guid::little-32, 0::little-32, _::binary>> = await(:server_entity_target_unit, 8_000)
    left = await(:server_unit_entered_combat)
    assert left == ClientOracle.encode(
             BezgelorProtocol.Packets.World.ServerUnitEnteredCombat,
             %BezgelorProtocol.Packets.World.ServerUnitEnteredCombat{unit_id: guid, in_combat: false}
           )

    # Out of the combat pose (StandState State0), weapons sheathed.
    assert await(:server_entity_stand_state) == <<guid::little-32, 3::little-24>>
    assert await(:server_entity_stat_update_integer) == sheathed(guid, 1)

    # Home again at full health, idle.
    await(:server_entity_health_update, 8_000)
    creature = CreatureManager.get_creature(guid)
    assert creature.entity.health == creature.entity.max_health
    refute AI.in_combat?(creature.ai)
    CreatureViewers.remove(guid, conn)
  end

  test "a player at 0 health dies, lies as its corpse and wakes up", %{zone: zone, world_id: w} do
    conn = connection()
    enter(zone, conn)
    await(:server_player_health_update)
    :ok = Instance.update_entity(zone, @player, &%{&1 | health: 1})

    guid = snowstalker(w, {1004.0, 10.0, 1000.0})
    CreatureViewers.add(guid, conn)

    death = await(:server_entity_death_state, 5_000)
    assert <<@player::little-32, _::binary>> = death
    assert player_health(zone) == 0

    # It is offered resurrection and stays its corpse: no ghost unit, no change of
    # control (the ghost stood on the corpse in the client, the owner's report of
    # 2026-10-21), and the dialog names no ghost.
    sent = collect_until(:server_resurrection_show)
    refute List.keymember?(sent, :server_entity_create, 0)
    refute List.keymember?(sent, :server_movement_control, 0)
    assert {:server_resurrection_show, <<0::little-32, _::binary>>} = List.last(sent)

    # Dead players aren't attacked: the creature leaves combat.
    assert <<^guid::little-32, 0::little-32, _::binary>> = await(:server_entity_target_unit, 3_000)

    # Dead players can't cast.
    Instance.cast_spell(zone, @player, %{spell4_base_id: 38017, client_cast_id: 1})
    refute_receive {:sent, :server_spell_start, _, _}, 300

    # Wake Here: back with half health and alive (the alive death state stands the
    # corpse up), then the dialog is told.
    Instance.resurrect(zone, @player, 0x01)
    sent = collect_until(:server_resurrection_show)
    assert Enum.any?(
             sent,
             &match?({:server_player_health_update, <<@player::little-32, 300::little-32, _::binary>>}, &1)
           )

    assert {:server_entity_death_state,
            ClientOracle.encode(
              BezgelorProtocol.Packets.World.ServerEntityDeathState,
              %BezgelorProtocol.Packets.World.ServerEntityDeathState{unit_id: @player, dead: false, rez_health: 300}
            )} in sent

    refute List.keymember?(sent, :server_movement_control, 0)
    refute List.keymember?(sent, :server_entity_destroy, 0)
    # (No health check after this: the hostile creature 4 units away may
    # aggro again and land a hit. Regeneration has its own test.)
    CreatureViewers.remove(guid, conn)
  end

  # Avalanche (Creature2 15615) is a prop spawned as a creature: never fights.
  test "objects spawned as creatures neither aggro nor fight back", %{zone: zone, world_id: w} do
    conn = connection()
    guid = snowstalker(w, {1005.0, 10.0, 1000.0}, creature_id: 15615)
    CreatureViewers.add(guid, conn)
    enter(zone, conn)

    refute_receive {:sent, :server_unit_entered_combat, _, _}, 1_500
    {:ok, :damaged, _} = CreatureManager.damage_creature(w, guid, @player, 1)
    refute AI.in_combat?(CreatureManager.get_creature(guid).ai)
    CreatureViewers.remove(guid, conn)
  end

  test "a corpse despawns before the respawn, and the respawn reappears for players nearby", %{
    zone: zone,
    world_id: w
  } do
    conn = connection()
    enter(zone, conn)
    guid = snowstalker(w, {1030.0, 10.0, 1000.0})
    CreatureViewers.add(guid, conn)
    {:ok, :killed, _} = CreatureManager.damage_creature(w, guid, @player, 1_000_000)
    await(:server_entity_death_state)

    # (Timers fire after 30 s / the respawn time; trigger them directly.)
    {:ok, pid} = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, zone) |> then(&{:ok, &1})
    send(pid, {:despawn_corpse, guid})
    assert <<^guid::little-32, _::binary>> = await(:server_entity_destroy)
    assert_receive {:forget_creature, ^guid}
    refute conn in CreatureViewers.viewers(guid)
    assert CreatureManager.get_creatures_in_range(w, {1030.0, 10.0, 1000.0}, 5.0, include_dead: true) == []

    send(pid, {:respawn_creature, guid})
    assert_receive {:remember_creature, ^guid}
    assert <<^guid::little-32, _::binary>> = await(:server_entity_create)
    assert conn in CreatureViewers.viewers(guid)
  end

  # A creature's telegraphed attack with a cast time (here the NPE Sim-Turret's Charging, 86978: an
  # 8 s cast, a 30 m line placed on the caster) is placed facing its target, and the creature holds
  # that facing until it has fired: no command turns it after the player who walks round it during
  # the wind-up, so its model faces where the line is drawn and tested (playtest: a mob kept
  # turning to the player while its telegraph stayed put, and its blow went off to the side).
  # Then it faces the player again.
  test "a creature holds a telegraphed cast's facing while its target walks round it, then turns back",
       %{zone: zone, world_id: w} do
    conn = connection()
    guid = snowstalker(w, {1004.0, 10.0, 1000.0})
    :ok = Instance.update_creature(zone, guid, &(&1 |> Map.put(:attack_override, 86_978) |> put_in([:entity, Access.key(:health)], 100_000)))
    CreatureViewers.add(guid, conn)
    enter(zone, conn)

    # Its cast as the zone has it (the packets can reach the test late: see the Kick test).
    casting? = fn ->
      case CreatureManager.get_creature(guid) do
        %{casting_until: until} when is_integer(until) -> until > System.monotonic_time(:millisecond)
        _ -> false
      end
    end

    assert eventually(casting?, 6_000)
    {yaw, _, _} = CreatureManager.get_creature(guid).entity.rotation
    {cx, _, cz} = CreatureManager.get_creature(guid).entity.position
    assert_in_delta yaw, BezgelorCore.Telegraph.angle_to({cx, 10.0, cz}, @player_pos), 0.05

    # Round it, a quarter turn in four steps.
    for step <- 1..4 do
      a = :math.pi() + step * :math.pi() / 8
      Instance.player_moved(zone, @player, {cx + 4.0 * :math.cos(a), 10.0, cz + 4.0 * :math.sin(a)}, nil)
      Process.sleep(300)
    end

    # Its facing commands, its Charging start and the Go that follows, in the order sent.
    facing =
      for {op, data} <- collect_for(9_000), item <- facing_items(op, data, guid), do: item

    # From its start to its Go nothing turns it; the last turn before the start is to the cast's yaw.
    {before_start, [:start | rest]} = Enum.split_while(facing, &(&1 != :start))
    {during, [:go | after_go]} = Enum.split_while(rest, &(&1 != :go))
    assert {:set_rotation, sent_yaw} = List.last(before_start)
    assert_in_delta sent_yaw, yaw, 0.01
    assert during == [], "turned during its cast: #{inspect(during)}"
    assert {:face_unit, @player} in after_go, "not facing the player after the cast: #{inspect(after_go)}"
    CreatureViewers.remove(guid, conn)
  end

  defp facing_items(:server_entity_command, data, guid) do
    case BezgelorWorld.Test.SpellPacketDecode.entity_command(data) do
      %{guid: ^guid, commands: commands} -> Enum.filter(commands, &(match?({:set_rotation, _}, &1) or match?({:face_unit, _}, &1)))
      _ -> []
    end
  end

  defp facing_items(:server_spell_start, data, _guid),
    do: if(BezgelorWorld.Test.SpellPacketDecode.start(data).spell4_id == 86_978, do: [:start], else: [])

  defp facing_items(:server_spell_go, _data, _guid), do: [:go]
  defp facing_items(_op, _data, _guid), do: []

  # Kick (Spell4 58591): Damage plus CCStateSet Knockdown (CCState 8) for 3 s
  # on the creatures in its telegraph.
  test "Kick knocks a creature down for 3 s: it stops fighting, then recovers", %{zone: zone, world_id: w} do
    conn = connection()
    enter(zone, conn)
    front = BezgelorCore.Telegraph.point_for_telegraph(@player_pos, :math.pi() / 2, 4.0)
    guid = snowstalker(w, front)
    :ok = Instance.update_creature(zone, guid, &put_in(&1.entity.health, 100_000))
    CreatureViewers.add(guid, conn)

    Instance.cast_spell(zone, @player, %{spell4_base_id: 38017, client_cast_id: 1})

    # The zone's state first: the packets reach this test late (the fake
    # connection runs every packet, the creature's movement too, through the
    # client oracle), possibly after the 3 s knockdown is over.
    assert eventually(
             fn ->
               BezgelorWorld.Zone.CreatureCombat.cc_states(CreatureManager.get_creature(guid), System.monotonic_time(:millisecond))
               |> MapSet.member?(8)
             end,
             2_000
           )

    set = await(:server_entity_cc_state_set)
    assert <<^guid::little-32, _::binary>> = set

    # Knocked down: no attack for the duration, though it's in combat with us.
    refute_receive {:sent, :server_spell_start, <<_::little-32, 33251::little-32, _::binary>>, _}, 2_000
    assert <<^guid::little-32, _::binary>> = await(:server_entity_cc_state_remove, 3_000)
    # The knockdown's time ran out: the buff goes with ServerSpellBuffRemoveSingle.
    await(:server_spell_buff_remove_single)
    CreatureViewers.remove(guid, conn)
  end

  # Spell4 20 "[TEST] Basic DoT instant spell": Damage every 1.5 s for 12 s
  # on the primary target.
  test "a damage-over-time aura ticks on the creature", %{zone: zone, world_id: w} do
    conn = connection()
    enter(zone, conn)
    guid = snowstalker(w, {1003.0, 10.0, 1000.0})
    :ok = Instance.update_creature(zone, guid, &put_in(&1.entity.health, 100_000))
    CreatureViewers.add(guid, conn)

    # Spell4 20 costs 10 Kinetic Cells (innateCost, checked since the other
    # classes' work): a Warrior's Kinetic Energy.
    Instance.change_vital(zone, @player, 6, 100)

    Instance.cast_spell(zone, @player, %{spell4_id: 20, target_id: guid, client_cast_id: 1})
    await(:server_spell_go)

    # Two ticks inside ~3.5 s: health updates for the creature, combat logs.
    assert <<^guid::little-32, h1::little-32, _::binary>> = await(:server_entity_health_update, 2_500)
    assert <<^guid::little-32, h2::little-32, _::binary>> = await(:server_entity_health_update, 2_500)
    assert h2 < h1 and h1 < 100_000
    CreatureViewers.remove(guid, conn)
  end

  test "killing a creature gives experience, plus rest from the rested pool", %{zone: zone, world_id: w} do
    conn = connection()
    enter(zone, conn, @player_pos, %{rest_bonus_xp: 1000})
    # Out of aggro range, so it's the player who starts the fight.
    guid = snowstalker(w, {1030.0, 10.0, 1000.0})
    {:ok, :killed, _} = CreatureManager.damage_creature(w, guid, @player, 1_000_000)

    xp = await(:server_experience_gained)
    # 45 for a same-level Challenger at level 3 (retail's base, KillExperience), plus the
    # 50% rest bonus from the rested pool (22); ExpReason KillCreature (2).
    assert <<67::little-32, 22::little-32, 0::little-32, 2::little-32, _::binary>> = xp
  end

  test "a kill that levels the player up grants the new level's abilities", %{zone: zone, world_id: w} do
    conn = connection()
    # 2860 experience makes level 4, where Warriors gain an ability.
    enter(zone, conn, @player_pos, %{total_xp: 2850})
    guid = snowstalker(w, {1030.0, 10.0, 1000.0})
    {:ok, :killed, _} = CreatureManager.damage_creature(w, guid, @player, 1_000_000)

    sent = collect_until(:server_spell_update)
    assert {:server_entity_stat_update_integer, _} = List.keyfind(sent, :server_entity_stat_update_integer, 0)
    {:ok, entity} = Instance.get_entity(zone, @player)
    assert entity.level == 4
  end

  test "out of combat a hurt player regenerates", %{zone: zone} do
    conn = connection()
    enter(zone, conn)
    await(:server_player_health_update)
    :ok = Instance.update_entity(zone, @player, &%{&1 | health: 100})

    # MaxHealth / 200 = 3 every 0.25 s.
    assert eventually(fn -> player_health(zone) >= 112 end, 2_000)
    assert <<@player::little-32, health::little-32, _::binary>> = await(:server_player_health_update)
    assert health > 100
  end

  test "a creature that dies in combat with a player releases it: the player regenerates again",
       %{zone: zone, world_id: w} do
    conn = connection()
    guid = snowstalker(w, {1012.0, 10.0, 1000.0})
    CreatureViewers.add(guid, conn)
    enter(zone, conn)
    await(:server_player_health_update)

    # The creature holds the player on its threat list: the player is in combat, no regeneration.
    :ok = Instance.creature_enter_combat(zone, guid, @player)
    {:ok, :killed, _} = CreatureManager.damage_creature(w, guid, @player, 1_000_000)

    # Its threat went with it: out of combat, a hurt player heals again.
    :ok = Instance.update_entity(zone, @player, &%{&1 | health: 100})
    assert eventually(fn -> player_health(zone) >= 112 end, 2_000)
  end

  describe "aggro_target/3" do
    alias BezgelorWorld.Zone.CreatureCombat

    defp creature(faction) do
      %{
        entity: %Entity{guid: 1, type: :creature, creature_id: @snowstalker, level: 3, health: 100, max_health: 100},
        ai: AI.new({0.0, 0.0, 0.0}),
        spawn_def: %{faction1: faction, faction2: faction, entity_type: 0}
      }
    end

    defp player_at(position, alive? \\ true),
      do: %{position: position, hit_radius: 1.0, faction: 166, alive?: alive?, connection: nil}

    test "the nearest live hostile player within range" do
      players = %{
        10 => player_at({10.0, 0.0, 0.0}),
        11 => player_at({5.0, 0.0, 0.0}),
        12 => player_at({2.0, 0.0, 0.0}, false),
        13 => player_at({40.0, 0.0, 0.0})
      }

      assert CreatureCombat.aggro_target(creature(171), players, {0.0, 0.0, 0.0}) == 11
    end

    # Skywatch (world 51), beside the XAS Researcher and Supplier Merribell: a
    # Stormwing Striker (Creature2 23679, faction 278, hostile to Exile 167)
    # attacked the tester standing by the Holographic Data Transmitter. It is
    # part of the scene of quest 4733 "Skywatch Must Hold" (Creature2
    # prerequisiteIdVisibility 26701, the same gate as the XAS Researcher).
    @striker 23_679
    @exile 167

    defp striker(opts \\ []) do
      state = %{
        entity: %Entity{guid: 1, type: :creature, creature_id: @striker, level: 21, health: 100, max_health: 100},
        ai: AI.new({0.0, 0.0, 0.0}),
        spawn_def: %{faction1: 278, faction2: 278, entity_type: 0}
      }

      if opts[:scripted], do: Map.put(state, :script_flags, %{}), else: state
    end

    test "a hostile quest-scene creature (the Skywatch Stormwing Striker) does not start a fight" do
      exile = %{10 => %{player_at({3.0, 0.0, 0.0}) | faction: @exile}}

      assert CreatureCombat.scene_creature?(striker())
      assert CreatureCombat.aggro_target(striker(), exile, {0.0, 0.0, 0.0}) == nil

      # The control: the same creature and player, without the scene rule (as a
      # scripted unit), is hostile and aggroes.
      refute CreatureCombat.scene_creature?(striker(scripted: true))
      assert CreatureCombat.aggro_target(striker(scripted: true), exile, {0.0, 0.0, 0.0}) == 10
    end

    test "only creatures with a visibility prerequisite are scene creatures" do
      refute CreatureCombat.scene_creature?(creature(171))
      # Thayd Guardsman (44886), Supplier Merribell (19596), no gate.
      for id <- [44_886, 19_596], do: refute(CreatureCombat.scene_creature?(put_in(creature(171).entity.creature_id, id)))
      # The XAS Researcher (23681) shares the Striker's gate.
      assert CreatureCombat.scene_creature?(put_in(creature(171).entity.creature_id, 23_681))
    end

    # AggroImmune (Spell4Effects 77): the holder is left out of the players a creature picks a
    # fight with, as a stealthed one is; the next nearest is chosen.
    test "a player with an AggroImmune aura is not picked" do
      players = %{
        10 => Map.put(player_at({2.0, 0.0, 0.0}), :aggro_immune?, true),
        11 => player_at({6.0, 0.0, 0.0})
      }

      assert CreatureCombat.aggro_target(creature(171), players, {0.0, 0.0, 0.0}) == 11
      assert CreatureCombat.aggro_target(creature(171), Map.take(players, [10]), {0.0, 0.0, 0.0}) == nil
    end

    test "friendly creatures don't aggro" do
      # Faction 166 is the player's own.
      assert CreatureCombat.aggro_target(creature(166), %{10 => player_at({3.0, 0.0, 0.0})}, {0.0, 0.0, 0.0}) ==
               nil
    end
  end

  # Player report (Discord, a veteran player, the Northern Wilds Landing Site's yetis): "When I
  # stun the Yeti or when Yeti is casting a move, it still auto faces me where I move." A creature
  # that takes a player on is sent SetRotationFaceUnit, and the client keeps turning it to that
  # player by itself until a SetRotation ends it (`CreatureCombat.hold_facing/2`). A creature
  # held by crowd control was sent nothing, so the client went on turning it while it lay
  # stunned; nor was one casting a spell with a cast bar and no telegraph (the Landing Site's
  # Yeti Snowstalker 51126: Freeze Breath 47146, a 3 s cast). These drive `CreatureCombat`
  # directly, with this test process as the creature's only viewer.
  describe "facing while held" do
    alias BezgelorWorld.Test.SpellPacketDecode
    alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

    @target 10
    @origin {0.0, 0.0, 0.0}
    # CCState: Stun 0, Sleep 1, Root 2, Hold 7, Knockdown 8.
    @stun 0
    @root 2
    # Yeti - Freeze Breath: a 3 s cast bar, no telegraph.
    @freeze_breath 47_146

    defp yeti(opts \\ []) do
      guid = 0x4000_0000 + System.unique_integer([:positive])
      CreatureViewers.add(guid, self())
      on_exit(fn -> CreatureViewers.remove(guid, self()) end)

      c =
        %{
          entity: %Entity{
            guid: guid,
            type: :creature,
            creature_id: Keyword.get(opts, :creature_id, @snowstalker),
            level: 3,
            health: 100_000,
            max_health: 100_000,
            position: @origin,
            rotation: {0.0, 0.0, 0.0}
          },
          ai: AI.enter_combat(AI.new(@origin, wander_enabled: false), @target),
          spawn_def: %{faction1: 171, faction2: 171, entity_type: Keyword.get(opts, :entity_type, 0)},
          spawn_position: @origin
        }
        |> CreatureCombat.entered_combat(@origin)

      flush_facing(guid)
      {guid, %Creatures{creatures: %{guid => c}, world_id: 0}}
    end

    defp target_at(position),
      do: %{
        @target => %{
          position: position,
          hit_radius: 1.0,
          faction: 166,
          alive?: true,
          level: 3,
          connection: nil,
          unseen: MapSet.new()
        }
      }

    defp cc_aura(cc, duration),
      do: %{
        effect_unique_id: System.unique_integer([:positive]),
        effect_id: 1,
        spell4_id: 58_591,
        type: 17,
        cc_state: cc,
        caster_guid: @target,
        cast_id: System.unique_integer([:positive]),
        duration: duration
      }

    # One combat tick of the creature in `cs`.
    defp tick(cs, guid, players, now) do
      {c, _casts} = CreatureCombat.tick(cs.creatures[guid], players, now)
      %{cs | creatures: Map.put(cs.creatures, guid, c)}
    end

    # The turns sent for `guid` so far: {:set_rotation, yaw} and {:face_unit, unit}, in order.
    defp flush_facing(guid) do
      receive do
        {:"$gen_cast", {:send_packet, :server_entity_command, data}} ->
          case SpellPacketDecode.entity_command(data) do
            %{guid: ^guid, commands: commands} ->
              Enum.filter(commands, &(match?({:set_rotation, _}, &1) or match?({:face_unit, _}, &1))) ++
                flush_facing(guid)

            _ ->
              flush_facing(guid)
          end

        {:"$gen_cast", {:send_packet, _op, _data}} ->
          flush_facing(guid)
      after
        0 -> []
      end
    end

    # The player walks round the creature, 2 m off, one step a tick.
    defp circle(cs, guid, now) do
      [{-2.0, 0.0, 0.0}, {0.0, 0.0, -2.0}, {2.0, 0.0, 0.0}]
      |> Enum.with_index(1)
      |> Enum.reduce(cs, fn {at, i}, cs -> tick(cs, guid, target_at(at), now + 250 * i) end)
    end

    # The commands sent for `guid` so far, all of them.
    defp flush_commands(guid) do
      receive do
        {:"$gen_cast", {:send_packet, :server_entity_command, data}} ->
          case SpellPacketDecode.entity_command(data) do
            %{guid: ^guid, commands: commands} -> commands ++ flush_commands(guid)
            _ -> flush_commands(guid)
          end

        {:"$gen_cast", {:send_packet, _op, _data}} ->
          flush_commands(guid)
      after
        0 -> []
      end
    end

    # (a tester on the client, 2026-12-08: Invulnotron, Gromka and Iruki played their death turned toward the
    # world's origin: SetRotationDefaults faces a unit along its movement, and a stopped one has none)
    test "a creature dies facing the way it faced: a SetRotation to its heading, not SetRotationDefaults" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = yeti()
      cs = tick(cs, guid, target_at({2.0, 0.0, 0.0}), now)
      cs = tick(cs, guid, target_at({0.0, 0.0, 2.0}), now + 250)
      flush_commands(guid)
      cs = update_in(cs.creatures[guid], &Map.merge(&1, %{template: %{respawn_time: 60_000}, respawn_timer: nil}))

      {{:ok, :killed, _}, cs} = Creatures.damage(cs, guid, @target, 1_000_000, now + 300)
      commands = flush_commands(guid)
      refute 21 in commands, "SetRotationDefaults turns the corpse: #{inspect(commands)}"
      assert [{:set_rotation, yaw}] = for({:set_rotation, _} = c <- commands, do: c), inspect(commands)
      at = cs.creatures[guid].entity.position
      assert_in_delta yaw, BezgelorCore.Telegraph.angle_to(at, {0.0, 0.0, 2.0}), 0.01
    end

    # Every packet sent so far, in order, as {opcode, data}.
    defp flush_packets do
      receive do
        {:"$gen_cast", {:send_packet, op, data}} -> [{op, data} | flush_packets()]
      after
        0 -> []
      end
    end

    # (a tester on the client, 2026-12-13: a Honeyhive Harvester, Creature2 39023, killed during its Moment of
    # Opportunity gave up its loot but stayed up in its pose, with no death animation, until its corpse went)
    test "a creature killed in its Moment of Opportunity is told the Vulnerability ended before it dies" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = yeti()
      cs = update_in(cs.creatures[guid], &Map.merge(&1, %{template: %{respawn_time: 60_000}, respawn_timer: nil}))

      # "MoO - 4s" on itself: CCState 9 Vulnerability.
      moo = %{cc_aura(9, 4_000) | spell4_id: BezgelorWorld.Zone.CombatHooks.moo_spell(), caster_guid: guid}
      cs = Creatures.apply_aura(cs, guid, moo, now)
      assert CreatureCombat.incapacitated?(cs.creatures[guid], now + 100)
      assert Enum.any?(flush_packets(), &match?({:server_entity_cc_state_set, <<^guid::little-32, _::binary>>}, &1))

      {{:ok, :killed, _}, cs} = Creatures.damage(cs, guid, @target, 1_000_000, now + 1_000)
      # (Only this creature's viewer is the test.)
      ops = flush_packets()
      names = Enum.map(ops, &elem(&1, 0))

      death = Enum.find_index(names, &(&1 == :server_entity_death_state))
      assert death, "no ServerEntityDeathState: #{inspect(names)}"

      remove = Enum.find_index(ops, &match?({:server_entity_cc_state_remove, <<_::32, cc, _::binary>>} when Bitwise.band(cc, 0x1F) == 9, &1))
      assert remove, "the Vulnerability was never removed on the client: #{inspect(names)}"
      assert remove < death, "the Vulnerability ended after the death state: #{inspect(names)}"

      buff = Enum.find_index(names, &(&1 == :server_spell_buff_remove))
      assert buff && buff < death, "the Moment of Opportunity's buff did not end before the death state: #{inspect(names)}"

      # Nothing of the creature's crowd control or auras follows its death state.
      after_death = Enum.drop(names, death + 1)
      refute Enum.any?(after_death, &(&1 in [:server_entity_cc_state_set, :server_entity_cc_state_remove, :server_spell_buff_remove])),
             inspect(names)

      # Nor does the server hold it: no auras, not incapacitated.
      c = cs.creatures[guid]
      assert Map.get(c, :auras) == %{}
      refute CreatureCombat.incapacitated?(c, now + 1_100)
    end

    test "a creature that never dies is hit as any other and keeps the last point of its health" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = yeti()
      cs = update_in(cs.creatures[guid].spawn_def, &Map.put(&1, :undying, true))

      for _ <- 1..2, reduce: cs do
        cs ->
          {{:ok, :damaged, info}, cs} = Creatures.damage(cs, guid, @target, 1_000_000, now)
          assert info.remaining_health == 1
          refute Map.has_key?(info, :yielded)
          cs
      end
    end

    test "a creature that gives up loses its auras, has its armor back and takes no crowd control" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = yeti()
      # (InterruptArmour 21: two, of which one is spent)
      spawn = %{yields_at: 25, stat_overrides: [%{stat_id: 21, value: 2.0}]}

      cs =
        update_in(cs.creatures[guid], fn c ->
          c |> Map.update!(:spawn_def, &Map.merge(&1, spawn)) |> Map.put(:interrupt_armor, 1)
        end)

      moo = %{cc_aura(9, 4_000) | spell4_id: BezgelorWorld.Zone.CombatHooks.moo_spell(), caster_guid: guid}
      cs = Creatures.apply_aura(cs, guid, moo, now)
      assert CreatureCombat.incapacitated?(cs.creatures[guid], now + 100)
      flush_packets()

      {{:ok, :damaged, %{yielded: true, remaining_health: 1}}, cs} = Creatures.damage(cs, guid, @target, 1_000_000, now + 1_000)
      assert Enum.any?(flush_packets(), &match?({:server_entity_cc_state_remove, _}, &1))
      assert Map.get(cs.creatures[guid], :auras) == %{}
      assert Creatures.interrupt_armor(cs, guid) == {2, 2}

      cs = Creatures.apply_aura(cs, guid, cc_aura(0, 3_000), now + 1_100)
      assert Map.get(cs.creatures[guid], :auras) == %{}
      refute CreatureCombat.incapacitated?(cs.creatures[guid], now + 1_200)
    end

    for {name, cc} <- [stun: 0, sleep: 1, hold: 7, knockdown: 8] do
      test "#{name}: the creature stops turning to its target, and faces it again once it ends" do
        now = System.monotonic_time(:millisecond)
        {guid, cs} = yeti()

        # In reach: it faces its target (SetRotationFaceUnit), and the client turns it from then on.
        cs = tick(cs, guid, target_at({2.0, 0.0, 0.0}), now)
        assert {:face_unit, @target} in flush_facing(guid)
        cs = tick(cs, guid, target_at({0.0, 0.0, 2.0}), now + 250)
        assert flush_facing(guid) == []

        # Crowd control lands: one SetRotation, at the heading it had (toward where the target
        # last stood, from where it stopped: it kept pace with the player), ends the client's
        # turning.
        cs = Creatures.apply_aura(cs, guid, cc_aura(unquote(cc), 3_000), now + 300)
        assert [{:set_rotation, yaw}] = flush_facing(guid)
        at = cs.creatures[guid].entity.position
        assert_in_delta yaw, BezgelorCore.Telegraph.angle_to(at, {0.0, 0.0, 2.0}), 0.01

        # Held: nothing turns it while the player walks round it.
        cs = circle(cs, guid, now + 300)
        assert CreatureCombat.incapacitated?(cs.creatures[guid], now + 1_100)
        assert flush_facing(guid) == [], "turned while held"

        # It ends: it faces its target again, once.
        cs = Creatures.expire_auras(cs, now + 3_400)
        refute CreatureCombat.incapacitated?(cs.creatures[guid], now + 3_400)
        cs = tick(cs, guid, target_at({2.0, 0.0, 0.0}), now + 3_400)
        assert flush_facing(guid) == [{:face_unit, @target}]
        _ = tick(cs, guid, target_at({2.0, 0.0, 0.0}), now + 3_650)
        assert flush_facing(guid) == []
      end
    end

    # An idle creature with its back to the player, who stands 2 m behind it (forward is -Z at yaw 0).
    defp idle_yeti(ai \\ & &1) do
      {guid, cs} = yeti()

      cs =
        update_in(cs.creatures[guid], fn c ->
          %{c | ai: ai.(AI.new(@origin, wander_enabled: false))} |> Map.drop([:announced_target, :leash_position])
        end)

      {guid, cs}
    end

    @behind {0.0, 0.0, 2.0}

    # GitHub #1502: a creature stunned from behind flipped round to the stunner on its next tick.
    for {name, cc} <- [stun: 0, knockdown: 8], order <- [:hit_first, :state_first] do
      test "#{name} from behind on an idle creature (#{order}): it turns to the player when it is free, not before" do
        now = System.monotonic_time(:millisecond)
        {guid, cs} = idle_yeti()
        hit = &Creatures.enter_combat(&1, guid, @target, now)
        held = &Creatures.apply_aura(&1, guid, cc_aura(unquote(cc), 3_000), now)
        cs = if unquote(order) == :hit_first, do: cs |> hit.() |> held.(), else: cs |> held.() |> hit.()

        cs = Enum.reduce(1..11, cs, fn i, cs -> tick(cs, guid, target_at(@behind), now + 250 * i) end)
        assert CreatureCombat.incapacitated?(cs.creatures[guid], now + 2_750)
        turns = flush_facing(guid)
        away? = fn turn -> match?({:set_rotation, yaw} when abs(yaw) < 0.01, turn) end
        assert Enum.all?(turns, away?), inspect(turns)
        assert_in_delta elem(cs.creatures[guid].entity.rotation, 0), 0.0, 0.01

        cs = Creatures.expire_auras(cs, now + 3_100)
        _ = tick(cs, guid, target_at(@behind), now + 3_100)
        assert flush_facing(guid) == [{:face_unit, @target}]
      end
    end

    # East, then south: the first leg takes five seconds. The creature carries the rotation of the path's end.
    defp walking_yeti(now) do
      path = [@origin, {10.0, 0.0, 0.0}, {10.0, 0.0, 10.0}]
      {guid, cs} = idle_yeti(&AI.start_wander(&1, path, 10_000, now - 1_000))
      {guid, put_in(cs.creatures[guid].entity.rotation, {:math.pi(), 0.0, 0.0})}
    end

    test "a creature stunned as it walks keeps the way it was walking" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = walking_yeti(now)

      cs = Creatures.apply_aura(cs, guid, cc_aura(@stun, 3_000), now)
      cs = Creatures.enter_combat(cs, guid, @target, now)
      cs = Enum.reduce(1..8, cs, fn i, cs -> tick(cs, guid, target_at(@behind), now + 250 * i) end)

      east = -:math.pi() / 2
      turns = flush_facing(guid)
      assert turns != []
      east? = fn turn -> match?({:set_rotation, yaw} when abs(yaw - east) < 0.01, turn) end
      assert Enum.all?(turns, east?), inspect(turns)
      assert_in_delta elem(cs.creatures[guid].entity.rotation, 0), east, 0.01
    end

    # The stun alone starts no fight: the walk ends on the creature's next tick, and the hit comes after that.
    test "a creature stunned as it walks, and hit once it has stopped, keeps the way it was walking" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = walking_yeti(now)
      cs = put_in(cs.creatures[guid], Map.merge(cs.creatures[guid], %{wander: %{}, wander_at: nil}))

      cs = Creatures.apply_aura(cs, guid, cc_aura(@stun, 3_000), now)
      cs = Creatures.hold_wander(cs, guid, now + 100)
      assert cs.creatures[guid].ai.state == :idle
      cs = Creatures.enter_combat(cs, guid, @target, now + 500)
      cs = Enum.reduce(3..8, cs, fn i, cs -> tick(cs, guid, target_at(@behind), now + 250 * i) end)

      east = -:math.pi() / 2
      east? = fn turn -> match?({:set_rotation, yaw} when abs(yaw - east) < 0.01, turn) end
      turns = flush_facing(guid)
      assert turns != [] and Enum.all?(turns, east?), inspect(turns)
      assert_in_delta elem(cs.creatures[guid].entity.rotation, 0), east, 0.01
    end

    test "a creature killed as it walks lies the way it was walking" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = walking_yeti(now)
      cs = update_in(cs.creatures[guid], &Map.merge(&1, %{template: %{respawn_time: 60_000}, respawn_timer: nil}))

      {{:ok, :killed, _}, cs} = Creatures.damage(cs, guid, @target, 1_000_000, now)
      assert_in_delta elem(cs.creatures[guid].entity.rotation, 0), -:math.pi() / 2, 0.01
    end

    test "a creature stunned before it has turned to its new target keeps facing the old one" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = yeti()
      other = @target + 1
      players = target_at({2.0, 0.0, 0.0}) |> Map.put(other, target_at(@behind)[@target])

      cs = tick(cs, guid, players, now)
      assert {:face_unit, @target} in flush_facing(guid)

      # The other player's hits have made them the target; the creature has not been told to face them yet.
      cs =
        update_in(cs.creatures[guid].ai, &%{&1 | target_guid: other, threat_table: %{@target => 1, other => 1_000}})

      cs = Creatures.apply_aura(cs, guid, cc_aura(@stun, 3_000), now + 250)
      at = cs.creatures[guid].entity.position
      cs = Enum.reduce(2..8, cs, fn i, cs -> tick(cs, guid, players, now + 250 * i) end)
      assert [{:set_rotation, yaw}] = flush_facing(guid)
      assert_in_delta yaw, BezgelorCore.Telegraph.angle_to(at, {2.0, 0.0, 0.0}), 0.05

      cs = Creatures.expire_auras(cs, now + 3_400)
      _ = tick(cs, guid, players, now + 3_400)
      assert {:face_unit, other} in flush_facing(guid)
    end

    # A state applied some other way than `apply_aura/4`: its next tick finds it (`freeze_facing/3`).
    test "a creature found stunned before it has turned to its new target keeps facing the old one" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = yeti()
      other = @target + 1
      players = target_at({2.0, 0.0, 0.0}) |> Map.put(other, target_at(@behind)[@target])
      cs = tick(cs, guid, players, now)
      flush_facing(guid)

      aura = Map.merge(cc_aura(@stun, 3_000), %{applied_at: now + 100, expires_at: now + 3_100})
      threat = %{@target => 1, other => 1_000}

      cs =
        update_in(cs.creatures[guid], fn c ->
          Map.put(%{c | ai: %{c.ai | target_guid: other, threat_table: threat}}, :auras, %{aura.effect_unique_id => aura})
        end)

      cs = Enum.reduce(1..6, cs, fn i, cs -> tick(cs, guid, players, now + 250 * i) end)
      at = cs.creatures[guid].entity.position
      assert [{:set_rotation, yaw}] = flush_facing(guid)
      assert_in_delta yaw, BezgelorCore.Telegraph.angle_to(at, {2.0, 0.0, 0.0}), 0.05
    end

    test "a chasing creature that is stunned stops and holds its heading" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = yeti()

      cs = tick(cs, guid, target_at({0.0, 0.0, 12.0}), now)
      assert Map.get(cs.creatures[guid], :move) != nil, "not chasing"
      flush_facing(guid)

      cs = Creatures.apply_aura(cs, guid, cc_aura(@stun, 3_000), now + 250)
      assert Map.get(cs.creatures[guid], :move) == nil
      assert [{:set_rotation, yaw}] = flush_facing(guid)
      assert_in_delta yaw, BezgelorCore.Telegraph.angle_to(@origin, {0.0, 0.0, 12.0}), 0.01

      _ = circle(cs, guid, now + 250)
      assert flush_facing(guid) == []
    end

    # Root (CCState 2) stops a creature moving, not turning: no retail source says a rooted
    # creature stops turning, and a rooted player can still turn (inference). It keeps facing
    # its target, as before.
    test "a root does not stop it turning" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = yeti()

      cs = tick(cs, guid, target_at({2.0, 0.0, 0.0}), now)
      assert {:face_unit, @target} in flush_facing(guid)

      cs = Creatures.apply_aura(cs, guid, cc_aura(@root, 3_000), now + 250)
      cs = circle(cs, guid, now + 250)
      cs = Creatures.expire_auras(cs, now + 3_400)
      _ = tick(cs, guid, target_at({2.0, 0.0, 0.0}), now + 3_400)

      refute Enum.any?(flush_facing(guid), &match?({:set_rotation, _}, &1)), "a root froze its facing"
    end

    test "a turret is never sent a turn, held or not" do
      now = System.monotonic_time(:millisecond)
      {guid, cs} = yeti(entity_type: 13)

      cs = tick(cs, guid, target_at({2.0, 0.0, 0.0}), now)
      cs = Creatures.apply_aura(cs, guid, cc_aura(@stun, 3_000), now + 250)
      cs = Creatures.expire_auras(cs, now + 3_400)
      _ = tick(cs, guid, target_at({2.0, 0.0, 0.0}), now + 3_400)

      assert flush_facing(guid) == []
    end

    # Freeze Breath (47146): a 3 s cast bar, no telegraph. The Landing Site's yeti cast it when the report
    # came, and no longer does (#4026), so the yeti here is given it. Only a telegraphed cast held its facing
    # (`Spell.Caster`'s `{:hold_facing, yaw}`); this one let the client keep turning the yeti to
    # the player who walked round it. It stands for the cast facing where it started, and faces
    # its target again once the cast has gone off.
    test "a cast with a cast bar and no telegraph holds its facing until it is done" do
      assert [] = BezgelorData.Store.get_spell4_telegraphs(@freeze_breath)
      BezgelorData.CreatureAbilities.put_index(%{@snowstalker => {:designed, [@freeze_breath]}})
      on_exit(fn -> BezgelorData.CreatureAbilities.reload() end)

      now = System.monotonic_time(:millisecond)
      {guid, cs} = yeti()
      # Its Freeze Breath has come up; nothing else has.
      cs = put_in(cs.creatures[guid][:ability_ready], %{@freeze_breath => now})

      {c, casts} = CreatureCombat.tick(cs.creatures[guid], target_at({0.0, 0.0, 2.0}), now)
      assert [{^guid, %{spell4_id: @freeze_breath}}] = casts
      assert c.casting_until > now
      cs = %{cs | creatures: Map.put(cs.creatures, guid, c)}

      # The last turn it is sent is a SetRotation toward the target as the cast starts.
      assert {:set_rotation, yaw} = List.last(flush_facing(guid))
      assert_in_delta yaw, BezgelorCore.Telegraph.angle_to(@origin, {0.0, 0.0, 2.0}), 0.01

      # The player walks round it during the cast bar: nothing turns it.
      cs = circle(cs, guid, now)
      assert flush_facing(guid) == [], "turned during its cast"

      # The cast went off and finished: it faces its target again.
      done = c.casting_until
      cs = update_in(cs.creatures[guid], &(&1 |> CreatureCombat.cast_done(done) |> CreatureCombat.cast_finished(done)))
      _ = tick(cs, guid, target_at({2.0, 0.0, 0.0}), done + 1_000)
      assert {:face_unit, @target} in flush_facing(guid)
    end
  end
end
