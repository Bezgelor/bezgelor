defmodule BezgelorWorld.Quest.CorneredPreyTest do
  @moduledoc """
  "Cornered Prey" (3160, Western Deradune; GitHub #923): "Use the detonator from a safe distance" (QuestObjective 4115)
  was a place, so the charges went off as the player came near it and no detonator was ever there. Spell4 7622 "Detonate
  Explosives" is now the step's quest ability, and its cast does the step (`BezgelorWorld.Scripts.CorneredPrey`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Scripts.CorneredPrey

  @quest 3160
  @step 4115
  @detonator 7622
  @dominion 166
  # The client's marker of the step, and the cockpit the last charge is planted in.
  @marker {-5754.6, -994.9, 99.7}
  @cockpit {-5689.5, -991.3, 126.2}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  # The progress with the first `done` steps done: four are, when the charges are stolen and planted.
  defp progress(done) do
    {:ok, info} = Info.get(@quest)

    for {o, n} <- Enum.with_index(info.objectives),
        do: if(n < done, do: Info.max_progress(o), else: 0)
  end

  defp saved(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])

  defp planted_at(position) do
    id = 76_160 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: progress(4),
      reset: nil
    })

    zone = start_zone(scripts: [{:spell, [@detonator], CorneredPrey, nil}])

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 8, faction_id: @dominion]
      )

    collect_packets(200)
    {zone, guid, id}
  end

  defp press(zone, guid),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @detonator,
        target_id: 0,
        client_cast_id: 1
      })

  defp told?(zone, words),
    do:
      Enum.any?(
        actions(zone),
        &(match?({_, {:packet, _, %ServerChat{}}}, &1) and told(&1) =~ words)
      )

  defp told({_, {:packet, _, %ServerChat{text: text}}}), do: text

  test "the step is no place, and the detonator is its ability once the charges are planted" do
    {:ok, info} = Info.get(@quest)
    assert Enum.map(info.objectives, & &1.id) == [4163, 4164, 4114, 4307, @step, 4312]
    refute info.objectives |> Enum.at(4) |> ObjectiveRules.location_objective?()

    assert {@detonator, @step} in Abilities.wanted(log(progress(4)))
    refute {@detonator, @step} in Abilities.wanted(log(progress(3)))
    refute {@detonator, @step} in Abilities.wanted(log(progress(5)))
    assert Abilities.designed_cast_spell(@step) == @detonator
    assert {CorneredPrey, nil} in BezgelorWorld.Script.Registry.lookup(:spell, @detonator)
  end

  test "walking to the marker does nothing, the detonator ends the quest" do
    {zone, guid, id} = planted_at(@marker)
    Instance.player_moved(zone, guid, @marker, nil)
    Process.sleep(500)
    assert saved(id).objectives == progress(4)

    press(zone, guid)
    assert eventually(fn -> saved(id).state == 2 end, 6_000), "quest: #{inspect(saved(id))}"
    assert Enum.at(saved(id).objectives, 4) == 1
    assert script_errors(zone) == []
  end

  test "beside the ship the player is told to step back, and far away that it does not reach" do
    {zone, guid, id} = planted_at(@cockpit)
    press(zone, guid)
    assert eventually(fn -> told?(zone, "too close") end, 6_000)
    assert saved(id).objectives == progress(4)

    {x, y, z} = @marker
    {zone, guid, id} = planted_at({x - 200.0, y, z})
    press(zone, guid)
    assert eventually(fn -> told?(zone, "does not reach") end, 6_000)
    assert saved(id).objectives == progress(4)
  end
end
