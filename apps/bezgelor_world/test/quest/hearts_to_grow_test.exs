defmodule BezgelorWorld.Quest.HeartsToGrowTest do
  @moduledoc """
  Hearts To Grow (6594, Ellevar, Stormseeker Village): "Kick Ball at Stormseeker Totem", at the
  Primal Water Vessel and at the Elder Brood-Mother (QuestObjectives 10259, 10547, 10549, and
  10326 at the Darkwood Festers) are ActivateEntity steps on units with nothing to press. A player
  reported there was no ball to kick: the quest's "Kick the Ball!" (Spell4 34698) was never put on
  the tracker. `tools/quest_zone_abilities.py` (fourth rule) now links it through its sibling
  "Kick Ball Proxy" (34445), whose AoE group 3498 holds those units; a cast within the Proxy's
  20 m counts the nearest one, and the unit stays in view (the Brood-Mother takes the quest in).

  Neither spell draws a ball (#2987): the quest's "Ball Missile - Player" (35778) does, whose missile
  (Spell4ClientMissile 4430, `targetFlags` 0x2) the client flies from the caster to the cast's
  primary target. A kick that counts shows it at the counted unit.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @quest 6594
  @kick 34_698
  @ball 35_778
  @festers 10_326
  @totem_step 10_259
  @vessel_step 10_547
  @lake_step 10_548
  @mother_step 10_549
  @fester 30_269
  @totem 30_742
  @vessel 30_493
  @mother 30_246
  # creature_spawns.json, world 22: a Darkwood Fester (spawn 855), a Stormseeker Totem (1359), a Primal Water
  # Vessel (1169) and the Elder Brood-Mother (734).
  @fester_at {-2918.048, -818.4737, -3645.515}
  @vessel_at {-2922.713, -817.6371, -3601.507}
  @totem_at {-2828.677, -814.2968, -3617.336}
  @mother_at {-2831.577, -815.492, -3533.687}
  # CastResult SpellPreRequisites.
  @prerequisites 0x11

  test "Kick the Ball! is the ability of the four steps at units, 20 m reach, units not used up" do
    for objective <- [@festers, @totem_step, @vessel_step, @mother_step],
        do: assert(ZoneAbilities.spell_for(objective) == @kick)

    # The lake step is a place: being inside its marker (WorldLocation2 23622) does it.
    assert ZoneAbilities.spell_for(@lake_step) == nil
    assert ZoneAbilities.radius(@kick) == 20.0
    refute ZoneAbilities.spends_unit?(@kick)
    assert ZoneAbilities.spends_unit?(34_493)
    assert ZoneAbilities.shown_spell(@kick) == @ball
    assert ZoneAbilities.shown_spell(34_493) == nil

    # Festers done: the shortcut is on the totem step (the steps after it are sequential).
    log = QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [1, 0, 0, 0, 0], reset: nil}])
    assert {@kick, @totem_step} in Abilities.wanted(log)
    assert Abilities.allowed?(log, @kick)
  end

  defp setup_zone(objectives) do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil})
    zone = start_zone(world_id: 22, instance_id: 840_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp kick(zone, guid, client_cast_id \\ 7) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @kick,
      target_id: 0,
      client_cast_id: client_cast_id
    })

    _ = Instance.info(zone)
    Process.sleep(300)
    _ = Instance.info(zone)
  end

  defp unit(zone, creature, at) do
    [unit] = creatures_of(zone, creature, at, 1.0)
    unit.entity.guid
  end

  defp destroyed?({:server_entity_destroy, data}, unit) do
    {:ok, unit_id, _} = PacketReader.read_uint32(PacketReader.new(data))
    unit_id == unit
  end

  defp destroyed?(_packet, _unit), do: false

  # The balls sent: `{caster, primary target}` of each start of 35778 whose ServerSpellGo followed.
  defp balls(packets) do
    gone = for {:server_spell_go, data} <- packets, do: Decode.go(data).server_unique_id

    for {:server_spell_start, data} <- packets,
        start = Decode.start(data),
        start.spell4_id == @ball and start.server_unique_id in gone,
        do: {start.caster_id, start.primary_target_id}
  end

  defp cast_results(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {cast_id, spell4_id, result}
    end
  end

  describe "at the Darkwood Festers" do
    setup do: setup_zone([0, 0, 0, 0, 0])

    test "a kick counts a Fester, which stays, and the ball flies at it", %{id: id, zone: zone} do
      {x, y, z} = @fester_at
      guid = enter(zone, connection(), id: id, position: {x + 12.0, y, z}, character: [level: 9])
      # Festers walk about: whichever is nearest.
      festers = for f <- creatures_of(zone, @fester, @fester_at, 32.0), do: f.entity.guid
      assert festers != []
      collect_packets(200)

      kick(zone, guid)
      assert objectives(id) == [1, 0, 0, 0, 0]
      packets = collect_packets(500)
      assert [{^guid, fester}] = balls(packets)
      assert fester in festers
      refute Enum.any?(packets, &destroyed?(&1, fester))
    end
  end

  describe "at the Primal Water Vessel" do
    setup do: setup_zone([1, 1, 0, 0, 0])

    test "a kick counts the vessel, which stays, and the ball flies at it", %{id: id, zone: zone} do
      {x, y, z} = @vessel_at
      guid = enter(zone, connection(), id: id, position: {x + 12.0, y, z}, character: [level: 9])
      vessel = unit(zone, @vessel, @vessel_at)
      collect_packets(200)

      kick(zone, guid)
      assert objectives(id) == [1, 1, 1, 0, 0]
      packets = collect_packets(500)
      refute Enum.any?(packets, &destroyed?(&1, vessel))
      assert balls(packets) == [{guid, vessel}]
    end
  end

  describe "at the Stormseeker Totem" do
    setup do: setup_zone([1, 0, 0, 0, 0])

    test "a kick within 20 m counts the totem, which stays; a kick from 40 m is refused", %{
      id: id,
      zone: zone
    } do
      {x, y, z} = @totem_at
      guid = enter(zone, connection(), id: id, position: {x + 40.0, y, z}, character: [level: 9])
      totem = unit(zone, @totem, @totem_at)
      collect_packets(200)

      kick(zone, guid)
      refused = collect_packets(300)
      assert {7, @kick, @prerequisites} in cast_results(refused)
      assert objectives(id) == [1, 0, 0, 0, 0]
      assert balls(refused) == []

      Instance.player_moved(zone, guid, {x + 12.0, y, z}, nil)
      kick(zone, guid, 8)
      assert objectives(id) == [1, 1, 0, 0, 0]
      packets = collect_packets(500)
      refute Enum.any?(packets, &destroyed?(&1, totem))
      assert balls(packets) == [{guid, totem}]
    end
  end

  describe "at the Elder Brood-Mother" do
    setup do: setup_zone([1, 1, 1, 1, 0])

    test "the last kick completes the quest and she stays in view to take it in", %{id: id, zone: zone} do
      {x, y, z} = @mother_at
      guid = enter(zone, connection(), id: id, position: {x + 10.0, y, z}, character: [level: 9])
      mother = unit(zone, @mother, @mother_at)
      collect_packets(200)

      kick(zone, guid)
      assert objectives(id) == [1, 1, 1, 1, 1]
      packets = collect_packets(500)
      refute Enum.any?(packets, &destroyed?(&1, mother))
      assert balls(packets) == [{guid, mother}]
    end
  end
end
