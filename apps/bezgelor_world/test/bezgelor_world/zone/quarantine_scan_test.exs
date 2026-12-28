defmodule BezgelorWorld.Zone.QuarantineScanTest do
  @moduledoc """
  Quarantine (5646, Auroria): reports 1048, 1135, 1137, 1492, 1493, 1567 ("can't scan the lowborn citizens", "using isn't
  an option and no item or scanner given"). 0 completions in production.

  The client offers a Lowborn Citizen (Creature2 24501, 24503: TargetGroup 2641, the units of objective 8369) only to a
  player under Spell4 30972 "Q5646_InfiniteTag": their `prerequisiteIdAnimState` 8325 is QuestState(5646) = Accepted AND
  UnderSpell(30972). The AI Module Generator (24829, objective 8490 "Activate the AI Module Generator to obtain a Scanning
  AI") is offered only to a player **not** under it (8306: Accepted AND not UnderSpell(30972)). Its activate spell is the
  generic 1817, so nothing gave the player 30972: the generator was used (8490 done) and the citizens stayed closed.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.Instance

  @quest 5646
  @tag_spell 30_972
  @generator 24_829
  @citizen 24_501
  @citizen_prereq 8325
  @at {-2557.0, -889.6, -1801.0}

  setup do
    id = 71_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp start(id, quest) do
    if quest, do: MemoryStore.save_quest(id, quest)
    world_id = 962_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id)

    guid =
      enter(zone, connection(),
        id: id,
        position: @at,
        character: [level: 15, faction_id: 166],
        health: 10_000
      )

    collect_packets(200)
    {zone, guid}
  end

  defp spawn_unit(zone, creature_id, position) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> Map.put(:entity, %{
          c.entity
          | creature_id: creature_id,
            health: 100,
            position: position,
            level: 15
        })
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 10})
      end)

    guid
  end

  defp auras(zone, guid),
    do: ((Instance.spell_state(zone, guid) || %{})[:auras] || []) |> Enum.map(& &1.spell4_id)

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  # ClientActivateUnitCast; the activate spell (1817) has a 2 s cast.
  defp use_unit(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)
    Process.sleep(2_600)
  end

  defp wait_for(fun, ms \\ 4_000) do
    cond do
      fun.() -> true
      ms <= 0 -> false
      true -> Process.sleep(100) && wait_for(fun, ms - 100)
    end
  end

  test "using the AI Module Generator puts the player under 30972, which the citizens' prerequisite asks for",
       %{id: id} do
    {zone, guid} = start(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})
    generator = spawn_unit(zone, @generator, {-2557.906, -889.5951, -1799.98})

    use_unit(zone, guid, generator)

    assert wait_for(fn -> objectives(id) == [1, 0] end), "8490 done"

    assert wait_for(fn -> @tag_spell in auras(zone, guid) end),
           "the Scanning AI (30972) on the player"

    unit = %{
      quests:
        BezgelorWorld.Quest.QuestLog.new([
          %{id: @quest, state: 1, flags: 2, objectives: [1, 0], reset: nil}
        ])
    }

    assert Prerequisite.met?(@citizen_prereq, Map.put(unit, :auras, auras(zone, guid)))
  end

  test "with the Scanning AI, scanning a Lowborn Citizen counts for 8369", %{id: id} do
    {zone, guid} = start(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})
    use_unit(zone, guid, spawn_unit(zone, @generator, {-2557.906, -889.5951, -1799.98}))
    assert wait_for(fn -> @tag_spell in auras(zone, guid) end)

    use_unit(zone, guid, spawn_unit(zone, @citizen, {-2556.0, -889.6, -1802.0}))
    assert wait_for(fn -> objectives(id) == [1, 1] end)
  end

  describe "controls" do
    test "without Quarantine in the log the generator gives nothing", %{id: id} do
      {zone, guid} = start(id, nil)
      use_unit(zone, guid, spawn_unit(zone, @generator, {-2557.906, -889.5951, -1799.98}))
      Process.sleep(500)
      refute @tag_spell in auras(zone, guid)
    end

    test "the rules' givers in the client data: the generator (5646, 30972), the two suit stands (5343, 29564), and by the unit's own condition the jetpacks (5707, 5727) and the dispensers of 4760" do
      assert BezgelorWorld.Quest.TagAuras.givers() == %{
               @generator => [{@quest, @tag_spell}],
               34_645 => [{5343, 29_564}],
               34_646 => [{5343, 29_564}],
               45_445 => [{5707, 44_437}],
               45_446 => [{5727, 44_437}],
               17_478 => [{4760, 26_710}],
               17_602 => [{4760, 26_711}]
             }
    end

    test "Quarantine handed in: the generator gives nothing", %{id: id} do
      {zone, guid} = start(id, %{id: @quest, state: 3, flags: 2, objectives: [1, 4], reset: nil})
      use_unit(zone, guid, spawn_unit(zone, @generator, {-2557.906, -889.5951, -1799.98}))
      Process.sleep(500)
      refute @tag_spell in auras(zone, guid)
    end
  end
end
