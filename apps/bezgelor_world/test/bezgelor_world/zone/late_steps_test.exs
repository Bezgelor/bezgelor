defmodule BezgelorWorld.Zone.LateStepsTest do
  @moduledoc """
  A QuestAdvanceObjective row later than its spell's earliest row does its step at its own time (`Zone.LateSteps`). The waiting
  itself, in a zone: `BezgelorWorld.Quest.AugmentationCaseStudyTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.Zone.{LateSteps, PlayerQuests}

  @quest_advance 0x2A

  setup_all do
    Relations.warm()
    :ok
  end

  defp info(quest_id, done) do
    {:ok, quest} = Info.get(quest_id)

    objectives =
      for {o, i} <- Enum.with_index(quest.objectives),
          do: if(i in done, do: max(o.count, 1), else: 0)

    log = QuestLog.new([%{id: quest_id, state: 1, flags: 0, objectives: objectives, reset: nil}])
    %{quests: log, level: 50, character: %{id: nil, level: 50}}
  end

  defp at(info, quest_id, index), do: Enum.at(info.quests.quests[quest_id].objectives, index)

  defp step(quest_id, index, key),
    do: %{quest: quest_id, index: index, amount: 1, unit: 77, key: key, bit: nil}

  # {spell, quest, index} of every row at least 50 ms later than its spell's earliest.
  defp late_rows do
    for row <- Store.list(:spell4_effects),
        row[:effectType] == @quest_advance,
        first =
          row.spellId
          |> Store.get_spell4_effects()
          |> Enum.map(&(&1[:delayTime] || 0))
          |> Enum.min(),
        (row[:delayTime] || 0) - first >= 50,
        uniq: true,
        do: {row.spellId, row[:dataBits00], row[:dataBits01] || 0}
  end

  test "while a step waits the use of its unit leaves it out, and it counts once" do
    console = 37_594
    waiting = LateSteps.put(info(7635, [0]), make_ref(), step(7635, 1, :console))
    assert {used, []} = PlayerQuests.activated(waiting, console, :console)
    assert at(used, 7635, 1) == 0

    # Without one it counts at once: a spell with no such row, or a row with no delay.
    {at_once, _} = PlayerQuests.activated(info(7635, [0]), console, :console)
    assert at(at_once, 7635, 1) == 1

    [ref] = Map.keys(LateSteps.all(used))
    {%{quest: 7635, index: 1}, landed} = LateSteps.pop(used, ref)
    assert LateSteps.all(landed) == %{}
    {counted, _} = PlayerQuests.objective_advanced(landed, 7635, 1, 1, :console, nil)
    assert at(counted, 7635, 1) == 1
    assert {nil, _} = LateSteps.pop(counted, ref)
  end

  test "another unit's use counts while one waits" do
    waiting = LateSteps.put(info(7635, [0]), make_ref(), step(7635, 1, :console))
    {used, _} = PlayerQuests.activated(waiting, 37_594, :other)
    assert at(used, 7635, 1) == 1
  end

  test "a quest given up or failed takes its waiting step along, and another quest's stays" do
    accepted = QuestLog.state(:accepted)
    other = step(8894, 0, :station)

    for close <- [&PlayerQuests.abandon/2, &PlayerQuests.fail/2] do
      open = info(7635, [0])

      waiting =
        open
        |> LateSteps.put(make_ref(), step(7635, 1, :console))
        |> LateSteps.put(make_ref(), other)

      assert waiting.quests.quests[7635].state == accepted
      {closed, _} = close.(waiting, 7635)
      refute closed.quests.quests[7635][:state] == accepted
      assert Map.values(LateSteps.all(closed)) == [other]

      # Taken again: the use before counts for nothing, the next one waits its own time.
      again = %{closed | quests: open.quests}

      refute LateSteps.pending?(
               again,
               7635,
               Enum.at(elem(Info.get(7635), 1).objectives, 1).id,
               :console
             )
    end
  end

  test "no unit that casts a spell with a late row does the row's step at its use" do
    rows = late_rows()
    assert length(Enum.uniq_by(rows, &elem(&1, 0))) in 45..52
    spells = Map.new(rows, &{elem(&1, 0), true})

    units =
      for creature <- Store.list(:creatures_full),
          spell = creature[:spell4IdActivate00],
          is_map_key(spells, spell),
          do: {creature[:ID] || creature[:id], spell}

    assert units != []

    for {unit, spell} <- units,
        {^spell, quest_id, index} <- rows,
        match?({:ok, _}, Info.get(quest_id)) do
      waiting =
        LateSteps.put(
          info(quest_id, Enum.to_list(0..(index - 1)//1)),
          make_ref(),
          step(quest_id, index, :unit)
        )

      {used, _} = PlayerQuests.activated(waiting, unit, :unit)
      # (Steps that nothing counts are done with any change of the log: the last three of 8262.)
      {other, _} = PlayerQuests.activated(waiting, 1, :other)

      assert {unit, quest_id, at(used, quest_id, index)} ==
               {unit, quest_id, at(other, quest_id, index)}
    end
  end
end

defmodule BezgelorWorld.Zone.LateStepsZoneTest do
  @moduledoc "A player leaves while a step waits."
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  # The Hologram Station of quest 8894, step 0: its spell 47378 does the step 25 s after the cast.
  @quest 8894
  @station 49_402
  @at {0.0, 0.0, 0.0}

  test "a step that still waits is counted as the player leaves the zone" do
    id = 81_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: [0, 0, 0],
      reset: nil
    })

    step = fn -> id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> hd() end

    {world, instance} = zone = start_zone()

    guid =
      enter(zone, connection(), id: id, position: @at, character: [level: 50, faction_id: 167])

    {:ok, unit} = Instance.spawn_creature(zone, 1, @at)

    :ok =
      Instance.update_creature(zone, unit, fn creature ->
        %{creature | entity: %{creature.entity | creature_id: @station, faction: 219}}
      end)

    Instance.activate_unit(zone, guid, unit, :cast, 1)

    waiting = fn ->
      zone_state = :sys.get_state(Instance.via_tuple(world, instance))
      map_size(BezgelorWorld.Zone.LateSteps.all(zone_state.player_info[guid]))
    end

    assert eventually(fn -> waiting.() == 1 end, 10_000)
    assert step.() == 0
    Instance.leave(zone, guid)
    assert step.() == 1
  end
end
