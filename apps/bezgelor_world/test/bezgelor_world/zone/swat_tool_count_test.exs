defmodule BezgelorWorld.Zone.SwatToolCountTest do
  @moduledoc """
  "SWAT: Eyes and Ears Everywhere" (path mission 2424, Illium, Dominion; #2444, reports 2918, 3481, 4577 and 4614), through a
  real zone: the beacon puts the WE-75 Mark II (Spell4 42385) on the path tracker, and each Discontented Soldier (41146) it
  takes hold of counts one for whoever threw it. The Soldiers are of the player's own side (faction 170, `Illium.sql`), so
  no kill can count. Every packet is checked by the client oracle (ScriptCase).
  """
  use BezgelorWorld.ScriptCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.AmpWire
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions
  @moduletag timeout: 180_000

  @illium 2191
  @dominion 166
  @mission 2424
  @beacon 41_143
  @we_75 42_385
  @spied_upon 42_373
  @discontented_soldier 41_146
  @probebot 41_135
  # A Dominion citizen of no mission (`Spell.CastGroupsTest` uses it too).
  @citizen 20_404

  @here {4157.0, -744.0, -5536.0}
  # SpellCastResult: SpellPrerequisites (not a unit of the spell's), PrereqTargetCast (the target's own condition).
  @not_for_it 0x11
  @already_marked 0x119

  defp unit(zone, creature_id, {x, y, z}) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, {x, y, z})

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity = %{c.entity | creature_id: creature_id, health: 5_000, max_health: 5_000, position: {x, y, z}, level: 20}
        c |> Map.put(:entity, entity) |> Map.put(:spawn_def, %{faction1: 170, faction2: 170, entity_type: 0})
      end)

    guid
  end

  # A level 20 Dominion Soldier in Illium. `count`: how far they had the mission started before (nil: not started).
  defp soldier(zone, id, count \\ nil) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    if count,
      do: MemoryStore.save_mission(id, %{mission_id: @mission, completed: false, objective_flags: count, state_flags: 1})

    enter(zone, connection(),
      id: id,
      position: @here,
      character: [active_path: 0, world_zone_id: @illium, faction_id: @dominion, level: 20]
    )
  end

  defp throw_at(zone, guid, target, cast_id, spell \\ @we_75),
    do: Instance.cast_objective_ability(zone, guid, %{spell4_id: spell, target_id: target, client_cast_id: cast_id})

  defp count(id), do: MemoryStore.dump(id).missions[@mission]

  # {completed?, count} of each ServerPathMissionUpdate of the mission.
  defp updates(packets) do
    for {:server_path_mission_update, data} <- packets,
        {:ok, @mission, r} <- [PacketReader.read_bits(PacketReader.new(data), 15)],
        {:ok, completed, r} = PacketReader.read_bits(r, 1),
        {:ok, flags, _} = PacketReader.read_bits(r, 32),
        do: {completed == 1, flags}
  end

  # {spell, added?} of each ServerQuestSpellShortcut.
  defp shortcuts(packets) do
    for {:server_quest_spell_shortcut, data} <- packets do
      {:ok, spell, r} = PacketReader.read_bits(PacketReader.new(data), 18)
      {:ok, _reason_and_source, r} = PacketReader.read_bits(r, 35)
      {:ok, add, _} = PacketReader.read_bits(r, 1)
      {spell, add == 1}
    end
  end

  defp refusals(packets), do: for({:server_spell_cast_result, data} <- packets, do: AmpWire.cast_result(data))

  defp probebots(zone),
    do: for(c <- Instance.creatures_in_range(zone, @here, 60.0), c.entity.creature_id == @probebot, do: c.entity.guid)

  test "the beacon gives the WE-75; a throw marks the soldier, brings a Probebot and counts one; the same soldier is refused" do
    zone = start_zone()
    guid = soldier(zone, 9_244_401)
    beacon = unit(zone, @beacon, {4157.0, -744.0, -5538.0})
    [first, second] = for x <- [4165.0, 4169.0], do: unit(zone, @discontented_soldier, {x, -744.0, -5536.0})
    collect_packets(300)

    Instance.activate_unit(zone, guid, beacon, :plain)
    packets = collect_packets(500)
    assert updates(packets) == [{false, 0}]
    assert shortcuts(packets) == [{@we_75, true}]

    throw_at(zone, guid, first, 5)
    packets = collect_packets_for(3_000)
    assert refusals(packets) == []
    assert updates(packets) == [{false, 1}]
    assert [_] = probebots(zone)
    # (the citizen is under surveillance, not hurt)
    assert Instance.get_creature(zone, first).entity.health == 5_000

    # The tool's cooldown is 6 s, its mark lasts 60 s.
    collect_packets_for(4_000)
    throw_at(zone, guid, first, 6)
    packets = collect_packets_for(2_500)
    assert [{6, @we_75, @already_marked}] = refusals(packets)
    assert updates(packets) == []

    throw_at(zone, guid, second, 7)
    packets = collect_packets_for(3_000)
    assert refusals(packets) == []
    assert updates(packets) == [{false, 2}]
    assert %{objective_flags: 2, completed: false} = count(9_244_401)
  end

  test "a throw that does not reach a soldier counts nothing: another unit, out of range, nobody, broken off, not started" do
    zone = start_zone()
    id = 9_244_402
    guid = soldier(zone, id, 2)
    near = unit(zone, @discontented_soldier, {4165.0, -744.0, -5536.0})
    far = unit(zone, @discontented_soldier, {4197.0, -744.0, -5536.0})
    citizen = unit(zone, @citizen, {4160.0, -744.0, -5536.0})
    assert {@we_75, true} in shortcuts(collect_packets(300))

    throw_at(zone, guid, citizen, 5)
    assert [{5, @we_75, @not_for_it}] = refusals(collect_packets_for(2_500))

    for {target, cast_id} <- [{far, 6}, {0, 7}] do
      throw_at(zone, guid, target, cast_id)
      packets = collect_packets_for(2_500)
      assert updates(packets) == [], "target #{target}"
    end

    # (what counts is not what the Soldier throws)
    throw_at(zone, guid, near, 8, @spied_upon)
    refute Enum.any?(collect_packets_for(1_500), &match?({:server_spell_start, _}, &1))

    collect_packets_for(4_500)
    throw_at(zone, guid, near, 9)
    assert Enum.any?(collect_packets_for(400), &match?({:server_spell_start, _}, &1))
    # (walking off breaks the cast bar)
    Instance.player_moved(zone, guid, {4157.0, -744.0, -5530.0}, {0.0, 0.0, 0.0})
    assert updates(collect_packets_for(2_500)) == []
    assert %{objective_flags: 2} = count(id)
    assert probebots(zone) == []

    # Not started: no tool.
    fresh = soldier(zone, 9_244_403)
    collect_packets(300)
    throw_at(zone, fresh, near, 5)
    refute Enum.any?(collect_packets_for(2_000), &match?({:server_spell_start, _}, &1))
    assert count(9_244_403) == nil
  end

  test "it counts for the thrower alone, and the fifth completes a mission started before and takes the tool away" do
    zone = start_zone()
    {thrower, watcher} = {9_244_404, 9_244_405}
    guid = soldier(zone, thrower, 4)
    _ = soldier(zone, watcher, 1)
    target = unit(zone, @discontented_soldier, {4165.0, -744.0, -5536.0})
    collect_packets(300)

    throw_at(zone, guid, target, 5)
    packets = collect_packets_for(3_000)
    assert updates(packets) == [{true, 5}]
    assert shortcuts(packets) == [{@we_75, false}]
    assert %{completed: true, objective_flags: 5} = count(thrower)
    assert %{completed: false, objective_flags: 1} = count(watcher)
  end
end
