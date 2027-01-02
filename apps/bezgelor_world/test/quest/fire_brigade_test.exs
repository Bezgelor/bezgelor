defmodule BezgelorWorld.Quest.FireBrigadeTest do
  @moduledoc """
  "Fire Brigade" (4757): "Use the Fire Extinguisher to extinguish fires on burning citizens and burning
  buildings" (QuestObjective 6619, TargetGroup 2074 = citizens 20404 and 20405, count 5). The citizens have no
  activate spell and no extinguisher was given (player report 1985). The quest's own spell, Spell4 26731
  "Q4757 - Extinguishing Fire", is granted by no table.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}

  @quest 4757
  @douse 6619
  @extinguish 26_731
  @citizen 20_405
  @at {5069.426, -904.637, -2401.802}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the extinguisher is the ability of the step while it is open" do
    assert ZoneAbilities.spell_for(@douse) == @extinguish
    assert ZoneAbilities.radius(@extinguish) == 10.0
    assert {@extinguish, @douse} in Abilities.wanted(log([0]))
    refute {@extinguish, @douse} in Abilities.wanted(log([5]))
  end

  # The links are read once and kept: the switch is seen after the kept copy is dropped.
  test "fire_extinguisher off: the step has no ability, the other designed link stays" do
    Application.put_env(:bezgelor_world, :fire_extinguisher, false)
    :persistent_term.erase({ZoneAbilities, :data})

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :fire_extinguisher)
      :persistent_term.erase({ZoneAbilities, :data})
    end)

    assert ZoneAbilities.spell_for(@douse) == nil
    refute {@extinguish, @douse} in Abilities.wanted(log([0]))
    # Vital Harvest's bingberry toss (9447)
    assert ZoneAbilities.spell_for(9_447) == 32_541
  end

  test "a cast beside a burning citizen counts that one" do
    id = 74_700 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    {world_id, 1} = zone = start_zone()
    spawn_creature(world_id, @at, creature_id: @citizen, faction: 219)

    {x, y, z} = @at
    guid = enter(zone, connection(), id: id, position: {x + 3.0, y, z}, character: [level: 15])
    collect_packets(200)

    Instance.cast_objective_ability(zone, guid, %{spell4_id: @extinguish, target_id: 0, client_cast_id: 7})

    assert eventually(fn -> match?([n] when n > 0, progress(id)) end, 8_000)
  end

  # "Cooling Down" (154, "Put out fires around Tempest Refuge") counts the same extinguisher's casts. While it runs, a press
  # with no burning citizen in reach is cast too; the quest alone still asks for one.
  test "far from any citizen the press is refused, and with the challenge running it is cast and counts for it alone" do
    id = 74_700 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    zone = start_zone()

    guid =
      enter(zone, connection(), id: id, position: @at, character: [level: 15, world_zone_id: 32])

    collect_packets(200)

    press =
      &Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @extinguish,
        target_id: 0,
        client_cast_id: &1,
        confirm_cast: true
      })

    press.(7)
    r = PacketReader.new(await_packet(:server_spell_cast_result, 2_000))
    {:ok, 7, r} = PacketReader.read_uint32(r)
    {:ok, @extinguish, r} = PacketReader.read_bits(r, 18)
    # (0x11: its prerequisites are not met)
    assert {:ok, 0x11, _} = PacketReader.read_bits(r, 9)

    activity = fn what -> Instance.activity(zone, what) end
    assert activity.({:challenge, guid, :unlock, 154, 1}) == :ok
    assert activity.({:challenge, guid, :activate, 154, 1}) == :ok
    count = fn -> activity.({:player_challenges, guid}).challenges.active[154][:count] end
    assert count.() == 0
    press.(8)
    assert eventually(fn -> count.() == 1 end, 6_000)
    assert progress(id) == [0]
  end
end
