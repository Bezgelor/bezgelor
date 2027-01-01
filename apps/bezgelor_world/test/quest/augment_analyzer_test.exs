defmodule BezgelorWorld.Quest.AugmentAnalyzerTest do
  @moduledoc """
  "Augmentations for Analysis" (7031, Ellevar; GitHub #923): "Set down an Augment Analyzer, then kill Augmented Rockside
  Digclaws within its radius" (QuestObjective 12853). No analyzer was ever there and every kill counted. The analyzer is now
  the step's quest ability, and only a kill in its circle counts (`BezgelorWorld.Scripts.AugmentAnalyzer`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.AugmentAnalyzer

  @quest 7031
  @step 12_853
  @setting 36_863
  @circle 39_482
  @analyzer 33_369
  @digclaw 32_524
  @tunnelclaw 61_520
  @dominion 166
  @middle {0.0, 0.0, 0.0}

  setup do
    id = 77_030 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})

    world = 960_000 + System.unique_integer([:positive])

    zone =
      start_zone(
        world_id: world,
        scripts: [
          {:map, world, AugmentAnalyzer, nil},
          {:spell, [@setting], AugmentAnalyzer.Setting, nil}
        ]
      )

    guid =
      enter(zone, connection(),
        id: id,
        health: 1_000_000,
        character: [level: 12, faction_id: @dominion]
      )

    collect_packets(200)
    {:ok, zone: zone, guid: guid, id: id}
  end

  defp count(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> hd()

  defp kill({world, 1} = zone, guid, creature, at) do
    unit = spawn_creature(world, at, creature_id: creature, level: 11, health: 1_000)
    assert {:ok, :killed, _} = damage(zone, unit, guid, 100_000)
  end

  defp set_down(zone, guid) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @setting,
      target_id: 0,
      client_cast_id: 1
    })

    assert eventually(fn -> analyzers(zone) != [] end, 8_000), "no analyzer was set down"
  end

  defp analyzers(zone), do: creatures_of(zone, @analyzer, @middle, 100.0)

  test "the analyzer is the step's ability until six are analyzed" do
    log = &QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [&1, 0], reset: nil}])
    assert {@setting, @step} in Abilities.wanted(log.(0))
    assert {@setting, @step} in Abilities.wanted(log.(5))
    refute {@setting, @step} in Abilities.wanted(log.(6))
    assert {AugmentAnalyzer, nil} in BezgelorWorld.Script.Registry.lookup(:map, 22)

    assert {AugmentAnalyzer.Setting, nil} in BezgelorWorld.Script.Registry.lookup(
             :spell,
             @setting
           )
  end

  test "a kill without an analyzer counts nothing", %{zone: zone, guid: guid, id: id} do
    kill(zone, guid, @digclaw, {4.0, 0.0, 0.0})
    Process.sleep(500)
    assert count(id) == 0
  end

  test "kills in the circle count, one outside does not", %{zone: zone, guid: guid, id: id} do
    set_down(zone, guid)
    assert_action(zone, {:cast, {:spawned, {:analyzer, ^guid}}, @circle, _})

    kill(zone, guid, @digclaw, {10.0, 0.0, 0.0})
    assert eventually(fn -> count(id) == 1 end, 3_000)
    kill(zone, guid, @tunnelclaw, {0.0, 0.0, -10.0})
    assert eventually(fn -> count(id) == 2 end, 3_000)

    kill(zone, guid, @digclaw, {30.0, 0.0, 0.0})
    Process.sleep(500)
    assert count(id) == 2
    assert script_errors(zone) == []
  end

  test "the analyzer goes when its time is up, and then a kill counts nothing", %{
    zone: zone,
    guid: guid,
    id: id
  } do
    set_down(zone, guid)
    trigger(zone, "AugmentAnalyzer", :on_timer, [{:analyzer, guid}, nil])
    assert eventually(fn -> analyzers(zone) == [] end, 3_000)

    kill(zone, guid, @digclaw, {4.0, 0.0, 0.0})
    Process.sleep(500)
    assert count(id) == 0
  end
end
