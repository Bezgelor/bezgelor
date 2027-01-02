defmodule BezgelorWorld.Quest.ZoneQuestTest do
  @moduledoc """
  "Reporting for Duty" (3480) end to end in a zone instance, at the real
  Northern Wilds positions: accept at Commander Durek, kill eight yetis
  (creature deaths from spell damage give kill credit), free the survivors,
  turn in at Deadeye Brightland for experience and credits. Every packet the
  player is sent is checked against the client's parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId, Telegraph}
  alias BezgelorProtocol.{ClientOracle, PacketReader, PacketRegistry, PacketWriter}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Quest.{Info, KillCredit, MemoryStore}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 4242
  @quest 3480

  # Northern Wilds spawn positions (creature_spawns.json, world 426).
  @durek_pos {4125.596, -686.9635, -5246.481}
  @yeti_pos {4161.42, -717.8542, -5341.663}
  @brightland_pos {4185.583, -722.6909, -5695.496}

  @durek 11061
  @brightland 11063
  @yeti_snowstalker 11945
  @yeti_frostclaw 11948

  setup do
    world_id = 940_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  # Spawn a creature (template 1) and give it a Creature2 id.
  defp spawn_creature(world_id, creature_id, position, health, overrides \\ %{}) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: health}
          # No deflect or glance rolls.
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(
          :spawn_def,
          Map.merge(%{faction1: 1208, faction2: 1208, entity_type: 0}, overrides)
        )
      end)

    guid
  end

  # Units are told apart by creature and spawn position (the quest log's used-unit
  # record): two of one creature in a test need two spots.
  defp offset({x, y, z}, n), do: {x + n * 1.0, y, z}

  # A "connection" forwarding each packet the zone sends.
  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            send(test, {:sent, opcode, data})

          {:ability_slots_changed, _ref, _slots, packets} ->
            Enum.each(packets, fn {opcode, data} -> send(test, {:sent, opcode, data}) end)
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn, character \\ %{}) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: 1,
      position: @durek_pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character =
      Map.merge(
        %{id: @character_id, class: 1, race: 1, level: 1, total_xp: 0, faction_id: 167},
        character
      )

    :ok = Instance.enter(zone, player, character, conn)
    EntityId.player(@character_id)
  end

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
  end

  # The next packet with `opcode`, checked by the client oracle and decoded. The wait ends the moment the
  # packet arrives; the timeout only bounds a packet that never comes, and a loaded machine (the quest
  # log's update trails the zone's call by a few scheduler turns) needs more than a second for it.
  defp receive_packet(opcode, timeout \\ 5_000) do
    assert_receive {:sent, ^opcode, data}, timeout
    if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
    decode(opcode, data)
  end

  defp decode(:server_quest_state_change, data) do
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, state, r} = PacketReader.read_uint32(r)
    {:ok, objective, _} = PacketReader.read_uint32(r)
    %{quest_id: quest_id, state: state, objective: objective}
  end

  defp decode(:server_quest_objective_update, data) do
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    %{quest_id: quest_id, index: index, completed: completed}
  end

  defp decode(:server_experience_gained, data) do
    <<total::little-32, rest::little-32, signature::little-32, reason::little-32, _::binary>> =
      data

    %{total: total, rest: rest, signature: signature, reason: reason}
  end

  defp decode(:server_combat_reward, data) do
    {:ok, stat, r} = PacketReader.read_bits(PacketReader.new(data), 5)
    {:ok, value, _} = PacketReader.read_uint64(r)
    %{stat: stat, value: value}
  end

  defp decode(:server_entity_stat_update_integer, data) do
    {:ok, unit, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, stat, r} = PacketReader.read_bits(r, 5)
    {:ok, value, _} = PacketReader.read_uint32(r)
    %{unit_id: unit, stat: stat, value: value}
  end

  defp decode(_opcode, data), do: data

  # Every packet left in the mailbox must pass the oracle too.
  defp drain_and_check do
    receive do
      {:sent, opcode, data} ->
        if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
        [opcode | drain_and_check()]
    after
      200 -> []
    end
  end

  # The next quest experience packet, skipping kill experience.
  defp quest_experience do
    case receive_packet(:server_experience_gained) do
      %{reason: 2} -> quest_experience()
      packet -> packet
    end
  end

  # The next money packet, skipping the banner of kills in quick succession (stat 25).
  defp money do
    case receive_packet(:server_combat_reward) do
      %{stat: 25} -> money()
      packet -> packet
    end
  end

  @tag no_client_data: :database
  test "the retry opcode restarts a botched quest and discards the old attempt", %{zone: zone} do
    quest_id = 0x7FFF
    objective_id = 9_991_657
    quest = %{id: quest_id, type: 11, questPlayerFactionEnum: 0, objective0: objective_id}
    objective = %{id: objective_id, type: 12, data: 11070, count: 3}
    assert :ets.insert_new(:bezgelor_data_quests, {quest_id, quest})
    assert :ets.insert_new(:bezgelor_data_quest_objectives, {objective_id, objective})

    on_exit(fn ->
      :ets.delete(:bezgelor_data_quest_objectives, objective_id)
      :ets.delete(:bezgelor_data_quests, quest_id)
    end)

    MemoryStore.save_quest(@character_id, %{
      id: quest_id,
      state: 4,
      flags: 0,
      objectives: [2],
      used_units: [{objective_id, 1, 0}],
      reset: nil
    })

    guid = enter(zone, fake_connection())
    {world_id, instance_id} = zone
    state = %{session_data: %{world_id: world_id, instance_id: instance_id, entity_guid: guid}}

    handler = PacketRegistry.lookup(:client_quest_retry)
    assert is_atom(handler) and not is_nil(handler)

    payload =
      PacketWriter.new() |> PacketWriter.write_bits(quest_id, 15) |> PacketWriter.to_binary()

    assert {:ok, ^state} = handler.handle(payload, state)

    assert %{quest_id: ^quest_id, state: 1, objective: 0} =
             receive_packet(:server_quest_state_change)

    retried = MemoryStore.dump(@character_id).quests[quest_id]
    assert %{state: 1, flags: 2, objectives: [0]} = retried
    refute Map.has_key?(retried, :used_units)

    assert {:ok, ^state} = handler.handle(payload, state)
    refute_receive {:sent, :server_quest_state_change, _}, 200
    assert MemoryStore.dump(@character_id).quests[quest_id] == retried
  end

  test "Reporting for Duty: accept, kill yetis, free survivors, turn in", %{
    zone: zone,
    world_id: w
  } do
    conn = fake_connection()
    spawn_creature(w, @durek, @durek_pos, 1000, %{faction1: 171, faction2: 171})
    spawn_creature(w, @brightland, @brightland_pos, 1000, %{faction1: 171, faction2: 171})
    guid = enter(zone, conn)

    # Too far from Brightland to turn in, and nothing to turn in: silently refused.
    Instance.quest_complete(zone, guid, @quest, 0, false)

    # ClientQuestAccept at Commander Durek.
    Instance.quest_accept(zone, guid, @quest)
    # (The first quest packet may build the giver lookup: allow it time.)
    assert %{quest_id: @quest, state: 1, objective: 0} =
             receive_packet(:server_quest_state_change, 5_000)

    # The zone sends Accepted before it finishes changing the player's world. Check the log
    # it has installed before timing the reply to another request.
    pid = Instance.via_tuple(w, 1)
    current = fn -> :sys.get_state(pid).player_info[guid].quests.quests[@quest] end
    assert %{state: 1, objectives: [0, 0]} = current.()
    accepted = MemoryStore.dump(@character_id).quests[@quest]
    assert %{state: 1, flags: 2, objectives: [0, 0]} = accepted

    # A client that asks again is reminded of the quest it has. The server does not accept it twice.
    Instance.quest_accept(zone, guid, @quest)
    assert %{quest_id: @quest, state: 1, objective: 0} = receive_packet(:server_quest_state_change, 200)
    assert MemoryStore.dump(@character_id).quests[@quest] == accepted
    refute_received {:sent, :server_quest_state_change, _}

    # Off to the yetis. They die from spell damage (the zone's damage path), each adding its
    # XpMultiplier's share of the per-mille step (KillCredit), until one more Snowstalker would
    # complete it...
    move(zone, guid, @yeti_pos)
    {:ok, %{objectives: objectives}} = Info.get(@quest)
    yetis = Enum.at(objectives, 1)
    snowstalker = KillCredit.permille(yetis, @yeti_snowstalker)
    frostclaw = KillCredit.permille(yetis, @yeti_frostclaw)
    assert is_integer(snowstalker) and is_integer(frostclaw)

    done =
      Enum.reduce_while(Stream.iterate(1, &(&1 + 1)), 0, fn n, done ->
        if done + snowstalker >= 1000 do
          {:halt, done}
        else
          # Both kinds, Frostclaw first, never one that would complete the step.
          {kind, permille} =
            if rem(n, 2) == 1 and done + frostclaw < 1000,
              do: {@yeti_frostclaw, frostclaw},
              else: {@yeti_snowstalker, snowstalker}

          yeti = spawn_creature(w, kind, @yeti_pos, 30)
          {:ok, :killed, _} = CreatureManager.damage_creature(w, yeti, guid, 30)

          assert %{quest_id: @quest, index: 1, completed: completed} =
                   receive_packet(:server_quest_objective_update)

          assert completed == done + permille
          {:cont, completed}
        end
      end)

    assert done > 0 and done < 1000

    # A reminder with partial credit must replay that credit without resetting or advancing it.
    assert %{state: 1, objectives: [0, ^done]} = current.()
    partial = MemoryStore.dump(@character_id).quests[@quest]
    assert %{state: 1, objectives: [0, ^done]} = partial
    Instance.quest_accept(zone, guid, @quest)
    assert %{quest_id: @quest, state: 1, objective: 0} = receive_packet(:server_quest_state_change, 200)
    assert %{quest_id: @quest, index: 1, completed: ^done} = receive_packet(:server_quest_objective_update, 200)
    assert MemoryStore.dump(@character_id).quests[@quest] == partial

    # ...and the last to a Kick cast by the player (spell pipeline end to end).
    yeti_pos = Telegraph.point_for_telegraph(@yeti_pos, :math.pi() / 2, 4.0)
    # (A level 1 Warrior's Kick does only a few points of damage.)
    spawn_creature(w, @yeti_snowstalker, yeti_pos, 1)
    Instance.cast_spell(zone, guid, %{spell4_base_id: 38017, client_cast_id: 1})

    assert %{quest_id: @quest, index: 1, completed: 1000} =
             receive_packet(:server_quest_objective_update, 2_000)

    # Free three Trapped Survivors (ClientActivateUnitCast on each: SucceedCSI), each a 2 s cast
    # (the survivor's Creature2 activateSpellCastTime on the instant 1817).
    for n <- 1..3 do
      survivor = spawn_creature(w, 11070, offset(@yeti_pos, n), 100, %{faction1: 219, faction2: 219})
      Instance.activate_unit(zone, guid, survivor)
      assert %{index: 0, completed: ^n} = receive_packet(:server_quest_objective_update, 4_000)
    end

    assert %{quest_id: @quest, state: 2} = receive_packet(:server_quest_state_change)

    assert %{quests: %{@quest => %{state: 2, objectives: [3, 1000]}}} =
             MemoryStore.dump(@character_id)

    # Turn in at Deadeye Brightland: experience, credits, Completed.
    move(zone, guid, @brightland_pos)
    Instance.quest_complete(zone, guid, @quest, 0, false)

    # (The yetis gave kill experience, reason 2, on the way.)
    assert %{total: 152, rest: 0, signature: 0, reason: 3} = quest_experience()

    assert %{stat: 0, value: 83} = money()
    assert %{quest_id: @quest, state: 3} = receive_packet(:server_quest_state_change)

    stored = MemoryStore.dump(@character_id)
    assert stored.quests[@quest].state == 3
    assert stored.total_xp >= 152 and stored.level == 1
    assert stored.currency[1] == 83

    drain_and_check()
  end

  test "abandon and a level up from quest experience", %{zone: zone, world_id: w} do
    conn = fake_connection()
    spawn_creature(w, @durek, @durek_pos, 1000, %{faction1: 171, faction2: 171})
    spawn_creature(w, @brightland, @durek_pos, 1000, %{faction1: 171, faction2: 171})
    # 600 of the 655 experience level 2 needs.
    guid = enter(zone, conn, %{total_xp: 600})

    # Entering a zone that does not rally clears the player's mentor level (Stat 11), for a client
    # coming out of a rallied run (`rally_on_entry`). Taken here, so that the next integer stat is the level up's.
    assert %{unit_id: ^guid, stat: 11, value: 0} =
             receive_packet(:server_entity_stat_update_integer)

    Instance.quest_accept(zone, guid, @quest)
    assert %{state: 1} = receive_packet(:server_quest_state_change, 5_000)

    # A communicator call delivers it, so it goes back to Mentioned (not deleted).
    Instance.quest_abandon(zone, guid, @quest)
    assert %{quest_id: @quest, state: 5} = receive_packet(:server_quest_state_change)
    assert %{@quest => %{state: 5}} = MemoryStore.dump(@character_id).quests

    Instance.quest_accept(zone, guid, @quest)
    assert %{state: 1} = receive_packet(:server_quest_state_change)
    Instance.quest_objective(zone, guid, 8, 1463, 8)
    Instance.quest_objective(zone, guid, 12, 11070, 3)
    assert %{state: 2} = receive_packet(:server_quest_state_change)

    # Hurt before the level up: the level-up restore (Spell4 410) fills health.
    :sys.replace_state(BezgelorWorld.Zone.Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state -> update_in(state.entities[guid], &%{&1 | health: 5}) end)

    Instance.quest_complete(zone, guid, @quest, 0, false)
    assert %{total: 152} = receive_packet(:server_experience_gained)

    assert %{unit_id: ^guid, stat: 10, value: 2} =
             receive_packet(:server_entity_stat_update_integer)

    # Level 2 properties and health (BaseHealth for a level 2 Warrior).
    {:ok, entity} = Instance.get_entity(zone, guid)
    assert entity.level == 2
    # Level 2 Warrior abilities: an ability item and ServerSpellUpdate each.
    {new, _} = BezgelorProtocol.AbilityPackets.level_up_packets(%{id: 1, class: 1, level: 2}, 1)
    for _ <- new, do: assert_receive({:sent, :server_spell_update, _}, 1_000)
    assert entity.max_health == trunc(BezgelorWorld.Spell.PlayerProperties.base(1, 2)[7])

    # The level-up animation, effect and sound (bez-mfde, production report 13): Spell4Base 53378
    # "Animation, PFX and Sounds displayed at level up" at tier level - 1, so 77398 (tier 1) at 2.
    casts = level_up_casts()
    assert 77_398 in casts
    assert 410 in casts

    {:ok, restored} = Instance.get_entity(zone, guid)
    assert restored.health == restored.max_health

    assert %{level: 2, total_xp: 752} = MemoryStore.dump(@character_id)
    drain_and_check()
  end

  # The Spell4 ids of the spells the zone started in the next half second.
  defp level_up_casts do
    receive do
      {:sent, :server_spell_start, data} ->
        if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(:server_spell_start, data))
        {:ok, _id, r} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4, _} = PacketReader.read_bits(r, 18)
        [spell4 | level_up_casts()]
    after
      500 -> []
    end
  end

  test "talking to a creature progresses TalkTo objectives", %{zone: zone, world_id: w} do
    conn = fake_connection()
    # 3668 "Indigenous Intelligence" starts with TalkTo Scientist Lusk (12484);
    # it needs 3671, which needs 3486 ... so seed the log as if accepted.
    MemoryStore.save_quest(@character_id, %{
      id: 3668,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0],
      reset: nil
    })

    lusk = spawn_creature(w, 12484, @durek_pos, 1000, %{faction1: 171, faction2: 171})
    guid = enter(zone, conn)

    Instance.entity_interact(zone, guid, lusk)

    assert %{quest_id: 3668, index: 0, completed: 1} =
             receive_packet(:server_quest_objective_update)

    drain_and_check()
  end

  # #91: "A Fiery Escape" (6671) asks to destroy the Fallen Trees (GatheResource
  # objectives 10356, 10360, 10361); they are HarvestUnit (5) objects, now spawned.
  test "a Fallen Tree (HarvestUnit) counts its GatheResource objective", %{
    zone: zone,
    world_id: w
  } do
    conn = fake_connection()

    MemoryStore.save_quest(@character_id, %{
      id: 6671,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    {x, y, z} = @durek_pos

    tree =
      spawn_creature(w, 30_796, @durek_pos, 1, %{
        entity_type: 5,
        creature_id: 30_796,
        position: [x, y, z]
      })

    guid = enter(zone, conn, %{level: 6})
    Instance.activate_unit(zone, guid, tree, :plain)

    assert %{quest_id: 6671, index: 0, completed: 1} =
             receive_packet(:server_quest_objective_update)

    drain_and_check()
  end

  # bez-k03: the client's fallback interaction (ClientEntityInteract) also
  # harvests a node, and that path must credit the quest too - the day-one bot
  # with a spell-less, prompt-less tree sends nothing but the interact.
  test "interacting with a Fallen Tree (no activate spell) counts its objective", %{
    zone: zone,
    world_id: w
  } do
    conn = fake_connection()

    MemoryStore.save_quest(@character_id, %{
      id: 6671,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    {x, y, z} = @durek_pos

    tree =
      spawn_creature(w, 30_796, @durek_pos, 1, %{
        entity_type: 5,
        creature_id: 30_796,
        position: [x, y, z]
      })

    guid = enter(zone, conn, %{level: 6})
    Instance.entity_interact(zone, guid, tree)

    assert %{quest_id: 6671, index: 0, completed: 1} =
             receive_packet(:server_quest_objective_update)

    drain_and_check()
  end

  # bez-k03: retail's patch note tells players to attack the Fallen Trees; a
  # HarvestUnit with health is a valid attack target (Sim-Turret precedent).
  test "destroying a Fallen Tree by damage counts its objective", %{zone: zone, world_id: w} do
    conn = fake_connection()

    MemoryStore.save_quest(@character_id, %{
      id: 6671,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    {x, y, z} = @durek_pos

    tree =
      spawn_creature(w, 30_796, @durek_pos, 200, %{
        entity_type: 5,
        creature_id: 30_796,
        position: [x, y, z]
      })

    guid = enter(zone, conn, %{level: 6})
    {:ok, :killed, _} = Instance.damage_creature(zone, tree, guid, 200)

    assert %{quest_id: 6671, index: 0, completed: 1} =
             receive_packet(:server_quest_objective_update)

    drain_and_check()
  end

  # #1022: a destroyed Fallen Tree stood as a corpse (a tree has no death animation) for half
  # its 40 s respawn, still blocking the Embertree's entrance. A HarvestUnit leaves no corpse:
  # it goes at once, as a pressed one does, and comes back on its respawn timer.
  test "a Fallen Tree destroyed by damage goes at once", %{zone: zone, world_id: w} do
    conn = fake_connection()

    MemoryStore.save_quest(@character_id, %{
      id: 6671,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    {x, y, z} = @durek_pos

    tree =
      spawn_creature(w, 30_796, @durek_pos, 200, %{
        entity_type: 5,
        creature_id: 30_796,
        position: [x, y, z]
      })

    guid = enter(zone, conn, %{level: 6})
    BezgelorWorld.CreatureViewers.add(tree, conn)
    {:ok, :killed, _} = Instance.damage_creature(zone, tree, guid, 200)

    assert_receive {:sent, :server_entity_destroy, <<^tree::little-32, _::binary>> = data}, 2_000

    if ClientOracle.available?(),
      do: assert(:ok = ClientOracle.accepts?(:server_entity_destroy, data))

    refute conn in BezgelorWorld.CreatureViewers.viewers(tree)

    # Gone from the world until it respawns: no corpse is left for range queries either.
    nearby = Instance.creatures_in_range(zone, @durek_pos, 10.0, true)
    refute Enum.any?(nearby, &(&1.entity.guid == tree))
  end

  # bez-n4e + bez-g3x: "Disarm $m(creature=24251) on Mondo's Beachhead"
  # ("Mind the Mines, Scrap the Scrab" 5593, objective 8247: ActivateEntity
  # type 5, count 3) credited the same mine on every activation, and the mine
  # kept its interaction prompt after being disarmed. A unit now credits an
  # ActivateEntity objective once per player, and goes from their view.
  test "a zone mine credits its Disarm objective once and loses its prompt", %{
    zone: zone,
    world_id: w
  } do
    # The server warms this lookup at startup. Otherwise the first spent unit can
    # make the zone scan every creature between quest credit and the destroy packet.
    BezgelorWorld.Quest.ScanSteps.all()

    conn = fake_connection()
    # Accepted 5593: objective 0 (8247, Disarm mines) at 0, objective 1 (8248) at 0.
    MemoryStore.save_quest(@character_id, %{
      id: 5593,
      state: 1,
      flags: 2,
      objectives: [0, 0],
      reset: nil
    })

    mine = spawn_creature(w, 24_251, @durek_pos, 100, %{faction1: 219, faction2: 219})
    guid = enter(zone, conn)

    # The mine's spend state hides it from the player that used it, as the
    # creature view does for every real connection (CreatureView.enter_world).
    BezgelorWorld.CreatureViewers.add(mine, conn)

    # First disarm (ClientActivateUnitCast on the mine's activate spell 42303, taking the
    # mine's Creature2 activateSpellCastTime, 2 s).
    Instance.activate_unit(zone, guid, mine)

    assert %{quest_id: 5593, index: 0, completed: 1} =
             receive_packet(:server_quest_objective_update, 4_000)

    # bez-g3x: the mine is no longer interactive for this player - gone from
    # their view, so its floating interaction prompt goes with it.
    assert_receive {:sent, :server_entity_destroy, data}, 1_000

    if ClientOracle.available?(),
      do: assert(:ok = ClientOracle.accepts?(:server_entity_destroy, data))

    refute conn in BezgelorWorld.CreatureViewers.viewers(mine)

    # bez-n4e: F-spamming the same mine credits nothing further (still 1/3).
    # (Past the 2 s cast of the press that is left.)
    Instance.activate_unit(zone, guid, mine)
    Instance.activate_unit(zone, guid, mine)
    refute_receive {:sent, :server_quest_objective_update, _}, 2_500

    assert %{quests: %{5593 => %{state: 1, objectives: [1, 0]}}} = MemoryStore.dump(@character_id)

    # A different mine is its own disarm (2/3).
    other = spawn_creature(w, 24_251, offset(@durek_pos, 1), 100, %{faction1: 219, faction2: 219})
    Instance.activate_unit(zone, guid, other)

    assert %{quest_id: 5593, index: 0, completed: 2} =
             receive_packet(:server_quest_objective_update, 4_000)

    drain_and_check()
  end

  # #1134: report 669 had 5593 accepted with the Scrab objective (8248) at 3/4 when an
  # Exile Mine "did nothing". With the Scrab kills under way the mine still disarms and
  # credits the Disarm objective (8247).
  test "an Exile Mine disarms while the Scrab objective is under way", %{
    zone: zone,
    world_id: w
  } do
    conn = fake_connection()

    MemoryStore.save_quest(@character_id, %{
      id: 5593,
      state: 1,
      flags: 2,
      objectives: [0, 3],
      reset: nil
    })

    mine = spawn_creature(w, 24_251, @durek_pos, 100, %{faction1: 219, faction2: 219})
    guid = enter(zone, conn)
    BezgelorWorld.CreatureViewers.add(mine, conn)

    Instance.activate_unit(zone, guid, mine)

    assert %{quest_id: 5593, index: 0, completed: 1} =
             receive_packet(:server_quest_objective_update, 4_000)

    assert %{quests: %{5593 => %{state: 1, objectives: [1, 3]}}} = MemoryStore.dump(@character_id)

    drain_and_check()
  end
end
