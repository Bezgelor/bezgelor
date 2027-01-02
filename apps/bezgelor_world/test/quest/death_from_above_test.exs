defmodule BezgelorWorld.Quest.DeathFromAboveTest do
  @moduledoc """
  Death from Above (4984, Algoroc, GitHub #4362): after the charges were placed nothing went off. "Detonate the Explosive
  Charges" (QuestObjective 7095) was done on coming back to Mercenary Terek; it is now done with the detonation (Spell4 27731),
  which brings a rock slide down on the gronyx bombardiers (`BezgelorWorld.Scripts.DeathFromAbove`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.DeathFromAbove

  @quest 4984
  @detonate 27_731
  @step 7_095
  @slide 19_359
  @bombardier 19_321
  @cliff {4506.7, -975.0, -4335.0}
  @under {4500.2, -1047.6, -4295.8}
  # Where the report was filed, 3 m from Mercenary Terek.
  @by_terek {4637.2, -1070.2, -4292.7}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  defp at(position) do
    id = 74_984_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [7, 1, 0],
      reset: nil
    })

    # (Alizar with its own creatures: the three bombardiers)
    zone =
      start_zone(
        world_id: 51,
        instance_id: 849_000 + System.unique_integer([:positive]),
        scripts: [{:spell, [@detonate], DeathFromAbove, nil}]
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 15, faction_id: 167],
        health: 100_000
      )

    collect_packets(300)
    {zone, guid, id}
  end

  defp detonate(zone, guid),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @detonate,
        target_id: 0,
        client_cast_id: 1
      })

  defp bombardiers(zone),
    do:
      for(
        c <- creatures_of(zone, @bombardier, @under, 60.0),
        c.ai.state != :dead,
        do: c.entity.guid
      )

  test "the detonation is the step's ability while the step is open, and the step isn't done by coming to its marker" do
    assert {@detonate, @step} in Abilities.wanted(log([7, 1, 0]))
    refute {@detonate, @step} in Abilities.wanted(log([7, 0, 0]))
    refute {@detonate, @step} in Abilities.wanted(log([7, 1, 1]))
    assert {DeathFromAbove, nil} in Registry.lookup(:spell, @detonate)

    {:ok, %{objectives: objectives}} = Info.get(@quest)
    refute objectives |> Enum.find(&(&1.id == @step)) |> ObjectiveRules.location_objective?()
  end

  test "set off beside Terek it does the step and brings the rock slide down on the bombardiers" do
    {zone, guid, id} = at(@by_terek)
    assert length(bombardiers(zone)) == 3
    assert progress(id) == [7, 1, 0]

    detonate(zone, guid)

    assert eventually(fn -> progress(id) == [7, 1, 1] end, 6_000),
           "progress: #{inspect(progress(id))}"

    assert eventually(fn -> creatures_of(zone, @slide, @cliff, 5.0) != [] end, 2_000)
    assert eventually(fn -> bombardiers(zone) == [] end, 4_000)
    # It comes to rest and is gone.
    assert eventually(fn -> creatures_of(zone, @slide, @cliff, 5.0) == [] end, 14_000)
  end

  defp told_where?({_, {:packet, _, %ServerChat{text: text}}}), do: text =~ "Take cover near"
  defp told_where?(_action), do: false

  test "set off away from Terek it does nothing, and says where to go" do
    {x, y, z} = @by_terek
    {zone, guid, id} = at({x + 60.0, y, z})
    detonate(zone, guid)

    assert eventually(fn -> Enum.any?(actions(zone), &told_where?/1) end, 6_000)
    Process.sleep(1_000)
    assert progress(id) == [7, 1, 0]
    assert creatures_of(zone, @slide, @cliff, 5.0) == []
    assert length(bombardiers(zone)) == 3
  end
end
