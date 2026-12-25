defmodule BezgelorWorld.Quest.ZoneAbilitiesTest do
  @moduledoc """
  bez-c57: "Call a Greenbough Guardian in Point Firestorm to destroy Firestorm Flingatron
  catapults" (Greenbough Guardian 6672, QuestObjective 10392, Unknown10 on the Flingatrons 30840,
  count 3) was completed only by walking past them until bez-ie6. A Flingatron has nothing to
  press; the quest's ability "Call of the Guardian" (Spell4 34493) is on the tracker
  (`BezgelorWorld.Quest.ZoneAbilities`) and a cast near a Flingatron uses it up.

  bez-tk6: the cast reaches as far as the ring the Flingatrons wear (9.95 m; the client checks
  only the subzone), a press with no Flingatron in reach is refused, and with the spell's script
  (`BezgelorWorld.Scripts.CallOfTheGuardian`) a Greenbough Guardian appears, smashes the
  Flingatron, the use counts when the smash lands, and the guardian goes.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, ObjectiveRules, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.CallOfTheGuardian

  @quest 6672
  @objective 10_392
  @call 34_493
  @flingatron 30_840
  @guardian 51_696
  @smash 45_917
  # A Flingatron in Point Firestorm, Celestion (creature_spawns.json, world 51); the nearest
  # other one is 64 m away.
  @flingatron_at {1530.1, -875.5, -3119.1}
  # The call's caster prerequisite 22289 (type 26, InSubZone): WorldZone 2840, the zone at that spot.
  @point_firestorm 2_840
  # CastResult SpellPreRequisites.
  @prerequisites 0x11

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  test "the link, the reach and the tracker while the objective is open" do
    assert ZoneAbilities.spell_for(@objective) == @call
    assert ZoneAbilities.objectives_of(@call) == [@objective]
    # The ring of VisualEffect 45913 (AOIRing_000, 19.9 m, at 0.5) the Flingatrons wear.
    assert ZoneAbilities.radius(@call) == 9.95
    assert ObjectiveRules.inert_scenery?(@flingatron)

    log = QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil}])
    assert {@call, @objective} in Abilities.wanted(log)
    assert Abilities.allowed?(log, @call)

    # At world entry (BezgelorProtocol.Handler.WorldEntryHandler): "Use quest ability" on the
    # objective (reason 2, source the QuestObjective id), accepted by the client's parser.
    assert [{:server_quest_spell_shortcut, data}] = Abilities.entry_packets(log)
    {:ok, @call, r} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, 2, r} = PacketReader.read_bits(r, 3)
    {:ok, @objective, r} = PacketReader.read_uint32(r)
    {:ok, 1, _} = PacketReader.read_bits(r, 1)

    if ClientOracle.available?(),
      do: assert(:ok = ClientOracle.accepts?(:server_quest_spell_shortcut, data))

    done = QuestLog.new([%{id: @quest, state: 2, flags: 2, objectives: [3], reset: nil}])
    refute Abilities.allowed?(done, @call)
  end

  test "Create Projection (6440) is on its probe's bar, not on the quest tracker" do
    for objective <- [9915, 9916, 9917], do: assert(ZoneAbilities.spell_for(objective) == nil)
    assert BezgelorData.Store.action_bar_shortcut(271, 0) == {7, 33_665}

    {:ok, quest} = BezgelorWorld.Quest.Info.get(6440)
    ctx = %{members: %{}, effects: MapSet.new(), events: %{}}

    for id <- [9915, 9916, 9917] do
      refute Registry.owned_objective?(id)
      objective = Enum.find(quest.objectives, &(&1.id == id))
      assert BezgelorWorld.Sweep.Semantics.route(objective, ctx) == :quest_script
    end

    log = QuestLog.new([%{id: 6440, state: 1, flags: 2, objectives: [1, 0, 0, 0], reset: nil}])
    refute Abilities.allowed?(log, 33_665)
  end

  test "the spell's script is bound, and the smash lands in its phase 1" do
    assert {CallOfTheGuardian, nil} in Registry.lookup(:spell, @call)
    # SpellPhase of 45917: 1000, 466 and 34 ms; the ground explosion is phase 1's.
    assert CallOfTheGuardian.smash_lands_ms() == 1_466
  end

  defp setup_zone(scripts) do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    zone =
      start_zone(
        world_id: 51,
        instance_id: 830_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  defp press(zone, guid, client_cast_id \\ 7) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @call,
      target_id: 0,
      client_cast_id: client_cast_id
    })

    _ = Instance.info(zone)
  end

  # A press and its 2 s cast.
  defp cast_call(zone, guid) do
    press(zone, guid)
    Process.sleep(2_600)
    _ = Instance.info(zone)
  end

  defp flingatron(zone) do
    [unit] = creatures_of(zone, @flingatron, @flingatron_at, 1.0)
    unit.entity.guid
  end

  defp cast_results(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {cast_id, spell4_id, result}
    end
  end

  describe "in Point Firestorm, without the spell's script" do
    setup do: setup_zone([])

    test "walking past does nothing; a cast within the ring uses the Flingatron at once, once", %{
      id: id,
      zone: zone
    } do
      {x, y, z} = @flingatron_at
      guid = enter(zone, connection(), id: id, position: {x + 60.0, y, z}, character: [level: 6, world_zone_id: @point_firestorm])
      collect_packets(200)

      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      Instance.player_moved(zone, guid, {x - 1.0, y, z + 1.0}, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [0]

      Instance.player_moved(zone, guid, {x + 8.0, y, z}, nil)
      cast_call(zone, guid)
      assert objectives(id) == [1]

      # That Flingatron is used up: a second press there finds none in reach and is refused.
      collect_packets(100)
      press(zone, guid, 8)
      assert {8, @call, @prerequisites} in cast_results(collect_packets(300))
      assert objectives(id) == [1]
    end
  end

  describe "in Point Firestorm, with the spell's script" do
    setup do: setup_zone([{:spell, [@call], CallOfTheGuardian, nil}])

    test "a cast within 5 m: the guardian appears, smashes the Flingatron, the use counts when it lands, it goes",
         %{id: id, zone: zone} do
      {x, y, z} = @flingatron_at
      guid = enter(zone, connection(), id: id, position: {x + 4.0, y, z}, character: [level: 6, world_zone_id: @point_firestorm])
      unit = flingatron(zone)
      collect_packets(200)

      cast_call(zone, guid)

      # The guardian stands beside the Flingatron, 6 m from it, not on the player.
      assert [guardian] = creatures_of(zone, @guardian, @flingatron_at, 10.0)
      {gx, _, gz} = guardian.entity.position
      assert_in_delta :math.sqrt((gx - x) * (gx - x) + (gz - z) * (gz - z)), 6.0, 0.2
      assert :math.sqrt((gx - x - 4.0) * (gx - x - 4.0) + (gz - z) * (gz - z)) > 6.0
      # Not yet: the smash has not landed.
      assert objectives(id) == [0]

      # It casts Unearthing Smash at the Flingatron.
      assert_action(zone, {:cast, {:spawned, _}, @smash, ^unit}, 3_000)

      starts =
        collect_until(
          fn ps -> Enum.any?(ps, &smash_start?(&1, guardian.entity.guid, unit)) end,
          3_000
        )

      assert Enum.any?(starts, &smash_start?(&1, guardian.entity.guid, unit))

      # The smash lands: the credit, with the Flingatron's own checklist bit, which the client
      # reads (prerequisite 11343, type 94) to draw it wrecked (AP_State1_Idle).
      assert eventually(fn -> objectives(id) == [1] end, 3_000)
      packets = starts ++ collect_packets(300)
      bit = checklist_idx(zone)
      assert Enum.any?(packets, &objective_bit?(&1, bit)), "no objective update with bit #{bit}"

      # The guardian goes; the wreck stays in view.
      assert eventually(
               fn -> creatures_of(zone, @guardian, @flingatron_at, 10.0) == [] end,
               4_000
             )

      refute Enum.any?(packets ++ collect_packets(1_000), &destroyed?(&1, unit))
      assert objectives(id) == [1]
      assert script_errors(zone) == []

      # And it is used up: a second press beside it is refused.
      press(zone, guid, 9)
      assert {9, @call, @prerequisites} in cast_results(collect_packets(300))
    end

    test "a press 10 m away is refused: no guardian, no credit", %{id: id, zone: zone} do
      {x, y, z} = @flingatron_at
      guid = enter(zone, connection(), id: id, position: {x + 10.0, y, z}, character: [level: 6, world_zone_id: @point_firestorm])
      collect_packets(200)

      press(zone, guid)
      assert {7, @call, @prerequisites} in cast_results(collect_packets(300))
      Process.sleep(2_600)
      assert creatures_of(zone, @guardian, @flingatron_at, 30.0) == []
      assert objectives(id) == [0]
    end

    test "a press far from any Flingatron is refused", %{id: id, zone: zone} do
      {x, y, z} = @flingatron_at

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 400.0, y, z + 400.0},
          character: [level: 6, world_zone_id: @point_firestorm]
        )

      collect_packets(200)

      press(zone, guid)
      assert {7, @call, @prerequisites} in cast_results(collect_packets(300))
      assert objectives(id) == [0]
    end
  end

  # Packets until `done?` holds for those gathered, or `ms` pass.
  defp collect_until(done?, ms) do
    deadline = System.monotonic_time(:millisecond) + ms
    collect_until(done?, deadline, [])
  end

  defp collect_until(done?, deadline, acc) do
    acc = acc ++ collect_packets(100)

    if done?.(acc) or System.monotonic_time(:millisecond) > deadline,
      do: acc,
      else: collect_until(done?, deadline, acc)
  end

  defp smash_start?({:server_spell_start, data}, caster, target) do
    {:ok, _id, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster_id, r} = PacketReader.read_uint32(r)
    {:ok, _, r} = PacketReader.read_uint16(r)
    {:ok, target_id, _} = PacketReader.read_uint32(r)
    spell4_id == @smash and caster_id == caster and target_id == target
  end

  defp smash_start?(_packet, _caster, _target), do: false

  defp checklist_idx(zone) do
    [unit] = creatures_of(zone, @flingatron, @flingatron_at, 1.0)
    unit.spawn_def.quest_checklist_idx
  end

  # ServerQuestObjectiveUpdate for the quest's objective 0 with checklist bit `bit` set.
  defp objective_bit?({:server_quest_objective_update, data}, bit) do
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    quest_id == @quest and index == 0 and Bitwise.band(completed, Bitwise.bsl(1, bit)) != 0
  end

  defp objective_bit?(_packet, _bit), do: false

  defp destroyed?({:server_entity_destroy, data}, unit) do
    {:ok, unit_id, _} = PacketReader.read_uint32(PacketReader.new(data))
    unit_id == unit
  end

  defp destroyed?(_packet, _unit), do: false
end
