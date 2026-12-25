defmodule BezgelorWorld.Quest.APurerFormTest do
  @moduledoc """
  "A Purer Form" (7434, Shardspire Canyon, Malgrave; GitHub #3435, report 3806) and "Upstairs Management"
  (7432; #2947, reports 3453, 3805): touching a Pure Loftite Crystal (Creature2 35884) did nothing.

  In two recordings of the live game (docs/design/designed-values.md, "Speed pads") a player who touches one
  gets the high jump of Spell4 39926 for 30 s, the crystal goes, it counts one of twenty, and the first touch
  rings the call (CommunicatorMessages 3633) that offers 7434.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.{Communicator, MemoryStore, QuestLog}
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests, Respawn, SpeedPads}

  @moduletag timeout: 240_000

  @world 1061
  @canyon 1928
  @quest 7434
  @before 7426
  @crystal 35_884
  @boost 39_926
  @call 3633
  @jump_height 129
  # The effect type of the jump (the spell's other row is its glow).
  @property_modifier 11

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 840_000 + System.unique_integer([:positive]),
        load_timeout: 180_000
      )

    {:ok, id: id, zone: zone}
  end

  test "the canyon has 42 crystals, each hanging where it was captured, and none a target", %{
    zone: zone
  } do
    pads = pads(zone)
    assert length(pads) == 42
    assert Enum.all?(pads, &(&1.on_foot and &1.activates and &1.despawn))

    for pad <- pads do
      creature = creature(zone, pad.guid)
      assert creature.spawn_def[:keep_height]
      refute Unit.attackable?(Unit.from_creature(creature))
    end
  end

  test "a touched crystal gives the 30 s jump, counts one and goes; the next one counts too", %{
    id: id,
    zone: zone
  } do
    save(id, @quest, 1, [0])
    {first, second} = two_apart(pads(zone))
    guid = join(zone, id, first)
    pid = zone_pid(zone)

    through(zone, guid, first)
    assert eventually(fn -> progress(id) == 1 end, 5_000), "not counted: #{progress(id)}"
    assert eventually(fn -> boost(zone, guid) != nil end, 4_000), "no jump boost"
    assert boost(zone, guid).remaining_ms in 20_000..30_000
    assert eventually(fn -> jump_height() == 20.0 end, 5_000), "no JumpHeight x8 sent"
    assert eventually(fn -> gone?(zone, first.guid) end, 4_000), "the crystal stays"

    # The place it hung in counts nothing more; the next crystal does, and starts the 30 s again.
    through(zone, guid, first)
    _ = Instance.spell_state(zone, guid)
    assert progress(id) == 1

    left = boost(zone, guid).remaining_ms
    Instance.player_moved(zone, guid, beside(second), nil)
    through(zone, guid, second)
    assert eventually(fn -> progress(id) == 2 end, 5_000), "not counted: #{progress(id)}"

    assert eventually(fn -> boost(zone, guid).remaining_ms > left end, 4_000),
           "the boost was not renewed"

    assert length(boosts(zone, guid)) == 1
    assert zone_pid(zone) == pid
  end

  test "a crystal breaks: it dies for the client at once and is removed when the break is over", %{id: id, zone: zone} do
    [pad | _] = pads(zone)
    conn = connection()
    guid = enter(zone, conn, id: id, position: beside(pad), character: [level: 44, faction_id: 167])
    # A client that has the crystal in view.
    CreatureViewers.add(pad.guid, conn)
    through(zone, guid, pad)

    died = await_unit(:server_entity_death_state, pad.guid, 10_000)
    assert is_integer(died), "no death state"
    removed = await_unit(:server_entity_destroy, pad.guid, 10_000)
    assert is_integer(removed), "never removed"
    assert removed - died >= 500
  end

  test "walking under a crystal takes nothing, a plain jump under it does", %{id: id, zone: zone} do
    save(id, @quest, 1, [0])
    [pad | _] = pads(zone)
    {x, y, z} = creature(zone, pad.guid).spawn_position
    guid = join(zone, id, pad)
    Instance.player_moved(zone, guid, {x - 6.0, y, z}, nil)
    Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
    _ = Instance.spell_state(zone, guid)
    assert progress(id) == 0
    refute gone?(zone, pad.guid)

    # 2.1 m up, the height of a jump without the boost.
    Instance.player_moved(zone, guid, {x + 1.0, y + 2.1, z}, nil)
    assert eventually(fn -> progress(id) == 1 end, 5_000), "not counted: #{progress(id)}"
  end

  test "a crystal gives its jump with Upstairs Management open, and counts nothing", %{
    id: id,
    zone: zone
  } do
    save(id, 7432, 1, [0, 0])
    [pad | _] = pads(zone)
    guid = join(zone, id, pad)
    through(zone, guid, pad)
    assert eventually(fn -> boost(zone, guid) != nil end, 4_000), "no jump boost"
    assert eventually(fn -> gone?(zone, pad.guid) end, 4_000), "the crystal stays"
    assert get_in(MemoryStore.dump(id), [:quests, 7432, :objectives]) == [0, 0]
  end

  test "the first touch rings the call that offers the quest", %{id: id, zone: zone} do
    save(id, @before, 3, [])
    [pad | _] = pads(zone)
    guid = join(zone, id, pad)
    _ = Instance.spell_state(zone, guid)
    refute @call in rung(300)

    through(zone, guid, pad)
    assert await_call(@call, 30_000), "the touch rang nothing"
  end

  test "the touch rings nothing for a player who cannot take the quest, or has it", %{id: id, zone: zone} do
    [first, second | _] = pads(zone)
    guid = join(zone, id, first)
    through(zone, guid, first)
    refute @call in rung(1_000)

    other = id + 1
    on_exit(fn -> MemoryStore.reset(other) end)
    save(other, @before, 3, [])
    save(other, @quest, 1, [0])
    guid = join(zone, other, second)
    through(zone, guid, second)
    assert eventually(fn -> progress(other) == 1 end, 5_000)
    refute @call in rung(1_000)
  end

  test "a crystal that came back counts again, and is still no target", %{id: id, zone: zone} do
    save(id, @quest, 1, [0])
    [pad | _] = pads(zone)
    guid = join(zone, id, pad)
    through(zone, guid, pad)
    assert eventually(fn -> progress(id) == 1 and gone?(zone, pad.guid) end, 8_000)

    send(zone_pid(zone), {:respawn_creature, pad.guid})
    assert eventually(fn -> not gone?(zone, pad.guid) end, 5_000), "it did not come back"
    refute Unit.attackable?(Unit.from_creature(creature(zone, pad.guid)))

    # Its 30 s for this player are over by the time it comes back in play (45 s at the least).
    :sys.replace_state(zone_pid(zone), &put_in(&1.player_info[guid][:speed_pads], %{}))
    through(zone, guid, pad)
    assert eventually(fn -> progress(id) == 2 end, 5_000), "not counted: #{progress(id)}"
  end

  describe "the call" do
    test "rings at a touch only, for one who can take the quest" do
      row = Enum.find(BezgelorData.Store.list(:communicator_messages), &(&1.id == @call))
      assert row.questIdDelivered == @quest
      assert @call in SpeedPads.calls()

      ready = info([%{id: @before, state: 3}])
      {_info, out} = PlayerQuests.zone_entered(ready, @world, @canyon)
      refute @call in calls(out)

      assert {told, [_ | _] = out} = PlayerQuests.touch_call(ready, @call)
      assert calls(out) == [@call]

      # Within the gap no other; after it again, as long as the client has not answered.
      assert {_, []} = PlayerQuests.touch_call(told, @call, %{now: told.last_call_at + 5_000})

      assert {_, [_ | _]} =
               PlayerQuests.touch_call(told, @call, %{now: told.last_call_at + 10_000})

      assert {_, []} = PlayerQuests.touch_call(info([]), @call)

      for state <- [1, 2, 3, 5] do
        has = info([%{id: @before, state: 3}, %{id: @quest, state: state}])
        assert {_, []} = PlayerQuests.touch_call(has, @call)
      end
    end

    test "the canyon's other calls ring as before" do
      player = %{level: 44, race: 1, class: 1, faction: 167, meets_prerequisite: fn _ -> true end}
      log = QuestLog.new([%{id: @before, state: 3}, %{id: 7404, state: 3}])
      ids = Communicator.server_calls(@world, [@canyon], Map.put(player, :log, log))
      assert 3738 in ids
      refute @call in ids
    end
  end

  test "a crystal comes back within the two minutes of the recording" do
    for _ <- 1..50, do: assert(Respawn.for_creature(300_000, 2, @crystal) in 45_000..75_000)
  end

  # -- helpers --------------------------------------------------------------------------------

  defp info(quests) do
    character = %{id: 9, level: 44, race: 1, class: 1, faction_id: 167}
    %{character: character, quests: QuestLog.new(quests)}
  end

  defp save(id, quest, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 0,
        objectives: objectives,
        reset: nil
      })

  defp progress(id),
    do: MemoryStore.dump(id) |> get_in([:quests, @quest, :objectives]) |> List.first()

  defp pads(zone), do: for(p <- zone_state(zone).speed_pads, p.creature_id == @crystal, do: p)

  # Two crystals with no third on the straight way this test takes from one through the other: the zone
  # counts every crystal a move passes, and which ones come first changes from run to run.
  defp two_apart(pads) do
    pairs = for first <- pads, second <- pads, first != second, do: {first, second}

    Enum.find(pairs, fn {first, second} ->
      {x1, y1, z1} = first.position
      {x2, y2, z2} = second.position
      after_first = {x1 + 6.0, y1, z1}

      SpeedPads.crossed(pads, beside(first), after_first) == [first] and
        SpeedPads.crossed(pads, after_first, beside(second)) == [] and
        SpeedPads.crossed(pads, beside(second), {x2 + 6.0, y2, z2}) == [second]
    end)
  end

  defp join(zone, id, pad),
    do:
      enter(zone, connection(),
        id: id,
        position: beside(pad),
        character: [level: 44, faction_id: 167]
      )

  defp beside(%{position: {x, y, z}}), do: {x - 6.0, y, z}

  defp through(zone, guid, %{position: {x, y, z}} = pad) do
    Instance.player_moved(zone, guid, beside(pad), nil)
    Instance.player_moved(zone, guid, {x + 6.0, y, z}, nil)
  end

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
  defp zone_state(zone), do: :sys.get_state(zone_pid(zone), 60_000)

  defp creature(zone, guid),
    do: Creatures.get(zone_state(zone).zone_creatures, guid, System.monotonic_time(:millisecond))

  defp gone?(zone, guid), do: BezgelorCore.AI.dead?(creature(zone, guid).ai)

  defp boosts(zone, guid),
    do: Enum.filter(Instance.spell_state(zone, guid)[:auras] || [], &(&1.spell4_id == @boost and &1.type == @property_modifier))

  defp boost(zone, guid), do: zone |> boosts(guid) |> List.first()

  # The JumpHeight of the property updates sent since the last call (unit uint32, count 1, property, base, value).
  defp jump_height do
    for {:server_entity_properties_update,
         <<_unit::little-32, 1, @jump_height, _base::32, value::little-float-32, _::binary>>} <-
          collect_packets(50),
        reduce: nil,
        do: (_ -> value)
  end

  defp calls(out),
    do: for({:player, :server_communicator_message, data} <- out, do: call_id(data))

  defp rung(ms),
    do: for({:server_communicator_message, data} <- collect_packets_for(ms), do: call_id(data))

  # When a packet that begins with unit `guid` comes (ms), or false.
  defp await_unit(opcode, guid, timeout) do
    receive do
      {:sent, ^opcode, <<^guid::little-32, _::binary>>, _} -> System.monotonic_time(:millisecond)
    after
      timeout -> false
    end
  end

  # Waits for the call itself, whatever else the zone sends meanwhile.
  defp await_call(id, timeout) do
    receive do
      {:sent, :server_communicator_message, data, _} -> call_id(data) == id or await_call(id, timeout)
    after
      timeout -> false
    end
  end

  defp call_id(data) do
    {:ok, id, _} = PacketReader.read_bits(PacketReader.new(data), 15)
    id
  end
end
