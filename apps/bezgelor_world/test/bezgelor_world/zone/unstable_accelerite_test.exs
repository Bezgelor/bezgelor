defmodule BezgelorWorld.Zone.UnstableAcceleriteTest do
  @moduledoc """
  Unstable Accelerite (6485, Dominion, Deradune; #1336): picking up the crystal (Creature2 29576, objective 10177)
  puts the player under Spell4 33830 "Q6485 - Accelerite Buff", three times the run speed for 10 s, for the 60 s
  run to Bloodfire Village (objective 10030). No table casts 33830.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @quest 6485
  @crystal 29_576
  @buff 33_830
  @at {-5036.8, -972.8, -652.2}
  @crystal_at {-5036.8, -972.8, -654.2}

  setup do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # The crystal shows (Prerequisite 10331) to a player with 3170 achieved or completed whose pick-up is not done.
  defp start(id, quest) do
    MemoryStore.save_quest(id, %{
      id: 3170,
      state: 3,
      flags: 0,
      objectives: [1, 1, 1, 1, 1],
      reset: nil
    })

    MemoryStore.save_quest(id, quest)
    zone = start_zone(scripts: nil)

    guid =
      enter(zone, connection(),
        id: id,
        position: @at,
        character: [level: 7, faction_id: 166, class: 1],
        health: 1_000
      )

    collect_packets(200)
    {zone, guid}
  end

  defp spawn_crystal(zone) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, @crystal_at)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> Map.put(:entity, %{
          c.entity
          | creature_id: @crystal,
            health: 100,
            position: @crystal_at,
            level: 1,
            faction: 219
        })
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 10})
      end)

    guid
  end

  defp auras(zone, guid),
    do: ((Instance.spell_state(zone, guid) || %{})[:auras] || []) |> Enum.map(& &1.spell4_id)

  defp stored(id), do: get_in(MemoryStore.dump(id), [:quests, @quest])

  test "picking up the crystal does the step and gives the run speed", %{id: id} do
    {zone, guid} = start(id, %{id: @quest, state: 1, flags: 0, objectives: [0, 0], reset: nil})
    refute @buff in auras(zone, guid)

    # ClientActivateUnitCast; the crystal's activate spell (31722) has a 2 s cast.
    Instance.activate_unit(zone, guid, spawn_crystal(zone), :cast, 1)

    assert eventually(fn -> match?(%{objectives: [1, 0]}, stored(id)) end, 5_000),
           "objective 10177 done"

    assert eventually(fn -> @buff in auras(zone, guid) end, 3_000),
           "the player is under 33830"

    assert script_errors(zone) == []
  end

  test "a player who no longer needs the crystal gets nothing from it", %{id: id} do
    {zone, guid} = start(id, %{id: @quest, state: 1, flags: 0, objectives: [1, 0], reset: nil})
    Instance.activate_unit(zone, guid, spawn_crystal(zone), :cast, 1)
    Process.sleep(3_000)
    refute @buff in auras(zone, guid)
  end

  test "a player who drops the quest and takes it again gets the speed again", %{id: id} do
    {zone, guid} = start(id, %{id: @quest, state: 1, flags: 0, objectives: [0, 0], reset: nil})
    Instance.activate_unit(zone, guid, spawn_crystal(zone), :cast, 1)
    assert eventually(fn -> @buff in auras(zone, guid) end, 5_000)
    first = System.monotonic_time(:millisecond)

    Instance.quest_abandon(zone, guid, @quest)
    assert {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
    assert eventually(fn -> match?(%{state: 1, objectives: [0, 0]}, stored(id)) end, 3_000)

    # The first buff (10 s) and the spell's own cooldown (15 s) run out.
    assert eventually(
             fn ->
               @buff not in auras(zone, guid) and
                 System.monotonic_time(:millisecond) - first > 15_500
             end,
             20_000
           )

    Instance.activate_unit(zone, guid, spawn_crystal(zone), :cast, 2)
    assert eventually(fn -> match?(%{objectives: [1, 0]}, stored(id)) end, 5_000)
    assert eventually(fn -> @buff in auras(zone, guid) end, 3_000), "the speed comes again"
    assert script_errors(zone) == []
  end

  test "33830 triples the move speed for 10 s" do
    assert %{dataBits02: 1_077_936_128, durationTime: 10_000} =
             Enum.find(
               BezgelorData.Store.get_spell4_effects(@buff),
               &(&1.effectType == 11 and &1.dataBits00 == 100)
             )
  end
end
