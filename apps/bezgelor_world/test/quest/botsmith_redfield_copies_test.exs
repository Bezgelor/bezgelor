defmodule BezgelorWorld.Quest.BotsmithRedfieldCopiesTest do
  @moduledoc """
  Botsmith Redfield of Gallow (Algoroc; issue 1626) is three creatures: 17364 until the servomotor of "A Call to Arm"
  (4294) is found, 34936 from then on, and 50617 once "Gallow's Savior" (5425) is handed in. Only the first one stood, so
  he was gone once the quest was handed in.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog, Relations}
  alias BezgelorWorld.Zone.{Creatures, VisibilityGates}

  @algoroc 51
  @redfield 17_364
  @redfield_after 34_936
  @redfield_later 50_617
  @redfields [@redfield, @redfield_after, @redfield_later]
  @emergency_extraction 4785
  @a_call_to_arm 4294
  @gallows_savior 5425

  test "each stands once, on one spot" do
    assert [spot] = places(@redfield)
    assert places(@redfield_after) == [spot]
    assert places(@redfield_later) == [spot]
  end

  test "a player sees exactly one of them at every step from Emergency Extraction on" do
    for extraction <- [2, 3],
        call <- [nil, 1, 2, 3],
        savior <- [nil, 1, 2, 3],
        reached?(call, savior) do
      log = [
        {@emergency_extraction, extraction},
        {@a_call_to_arm, call},
        {@gallows_savior, savior}
      ]

      expected =
        cond do
          savior == 3 -> @redfield_later
          call in [2, 3] -> @redfield_after
          true -> @redfield
        end

      assert seen(log) == [expected], "with #{inspect(log)}"
    end

    assert seen([]) == []
    assert seen([{@emergency_extraction, 1}]) == []
  end

  # "Gallow's Savior" needs "The Final Showdown" (3930), and that needs "A Call to Arm".
  test "Gallow's Savior comes after A Call to Arm" do
    {:ok, savior} = Info.get(@gallows_savior)
    assert Info.field(savior, :preq_quest0) == 3930
    {:ok, showdown} = Info.get(3930)
    # (`preq_flags` bit 1: one of them would do)
    assert rem(Info.field(showdown, :preq_flags), 2) == 0

    assert @a_call_to_arm in [
             Info.field(showdown, :preq_quest0),
             Info.field(showdown, :preq_quest01)
           ]
  end

  test "the one a player sees with the servomotor takes A Call to Arm in" do
    assert @redfield_after in Relations.receivers(@a_call_to_arm)
  end

  test "in the zone: he is there after A Call to Arm" do
    id = 1_626_500 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for quest <- [@emergency_extraction, @a_call_to_arm],
        do: MemoryStore.save_quest(id, row({quest, 3}))

    zone = start_zone(world_id: @algoroc, instance_id: id, load_timeout: 120_000)
    [[x, y, z | _]] = places(@redfield)
    spot = {x, y, z}

    guid =
      enter(zone, connection(), id: id, position: spot, character: [level: 11, faction_id: 167])

    assert [%{entity: %{guid: now}}] = creatures_of(zone, @redfield_after, spot, 5.0)
    assert [%{entity: %{guid: before}}] = creatures_of(zone, @redfield, spot, 5.0)
    assert [%{entity: %{guid: later}}] = creatures_of(zone, @redfield_later, spot, 5.0)

    hidden = Instance.hidden_units(zone, guid)
    refute now in hidden
    assert before in hidden
    assert later in hidden
  end

  defp reached?(_call, nil), do: true
  defp reached?(call, _savior), do: call == 3

  defp places(creature) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@algoroc)
    for %{creature_id: ^creature, position: position} <- defs, do: position
  end

  # Which of the three a player with these quests (`{quest, state}`, nil: not taken) sees where all of them stand.
  defp seen(log) do
    creatures =
      for {id, i} <- Enum.with_index(@redfields),
          into: %{},
          do: {i, %{entity: %{creature_id: id}}}

    zone = %{creatures: creatures}
    quests = QuestLog.new(for {_, state} = quest <- log, state != nil, do: row(quest))
    hidden = VisibilityGates.hidden(zone, VisibilityGates.index(zone), quests)
    for {id, i} <- Enum.with_index(@redfields), not MapSet.member?(hidden, i), do: id
  end

  # A saved quest: an achieved or completed one has every objective done.
  defp row({quest, state}) do
    {:ok, info} = Info.get(quest)

    objectives =
      Enum.map(info.objectives, &if(state in [2, 3], do: Info.max_progress(&1), else: 0))

    %{id: quest, state: state, flags: 0, objectives: objectives, reset: nil}
  end
end
