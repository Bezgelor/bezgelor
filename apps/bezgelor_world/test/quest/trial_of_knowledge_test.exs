defmodule BezgelorWorld.Quest.TrialOfKnowledgeTest do
  @moduledoc """
  Trial of Knowledge (6344, Wilderrun; GitHub #1285): a click on a scribe counted, and nobody asked anything. The priest
  now asks four questions, her scribes answer, and only the scribe with the right answer counts
  (`BezgelorWorld.Scripts.TrialOfKnowledge`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.TrialOfKnowledge

  # World 22 loads thousands of spawns.
  @moduletag timeout: 300_000

  @quest 6344
  @step 9817
  @repeat 41_918
  @hint 444_987
  @priest 28_226
  @scribes [28_453, 40_156, 40_157]
  @sanctuary {1221.0, -716.1, -2116.0}
  @name "TrialOfKnowledge"

  setup do
    zone =
      start_zone(
        world_id: 22,
        instance_id: 944_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, TrialOfKnowledge, nil},
          {:spell, [@repeat], TrialOfKnowledge.Repeat, nil}
        ],
        load_timeout: 240_000
      )

    hold_timers(zone, script(zone, @name).id, 0)
    id = 63_440 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    guid =
      enter(zone, connection(),
        id: id,
        position: @sanctuary,
        character: [level: 35, faction_id: 166]
      )

    collect_packets(300)
    {:ok, zone: zone, id: id, guid: guid}
  end

  defp quest(id), do: get_in(MemoryStore.dump(id), [:quests, @quest])
  defp trial(c), do: script_state(c.zone, @name)[c.guid]
  defp timer(c, name, data \\ nil), do: trigger(c.zone, @name, :on_timer, [name, data])

  defp unit(c, creature_id) do
    [%{entity: entity}] = creatures_of(c.zone, creature_id, @sanctuary, 60.0)
    entity.guid
  end

  # The player goes up to the scribe and uses them.
  defp press(c, scribe) do
    [%{entity: %{guid: unit, position: {x, y, z}}}] =
      creatures_of(c.zone, scribe, @sanctuary, 60.0)

    Instance.player_moved(c.zone, c.guid, {x + 1.5, y, z}, nil)
    Instance.activate_unit(c.zone, c.guid, unit, :plain)
    _ = Instance.info(c.zone)
  end

  defp scribe(c, right?),
    do: Enum.find_value(trial(c).answers, fn {scribe, _text, r} -> if r == right?, do: scribe end)

  defp panels(c) do
    for {:server_story_panel_custom_show, data} <- packets_so_far(c.zone, c.guid) do
      {:ok, text_id, _} = PacketReader.read_uint32(PacketReader.new(data))
      text_id
    end
  end

  # What was said to the player, as `{unit, text}`, from the script's own packets.
  defp said(c),
    do:
      for(
        {@name, {:packet, guid, %{unit_id: unit, text: text}}} <- actions(c.zone),
        guid == c.guid,
        do: {unit, text}
      )

  defp text(text_id) do
    {:ok, text} = BezgelorData.get_text(text_id)
    text
  end

  test "four right answers, each to a question of its own, do the trial", c do
    asked =
      for n <- 1..4 do
        timer(c, {:ask, c.guid})
        %{question: q, answers: answers} = trial(c)
        {question, right, wrong, yes, _no} = Enum.at(TrialOfKnowledge.questions(), q)

        assert panels(c) == [question]
        assert List.last(said(c)) == {unit(c, @priest), text(question)}
        assert Enum.sort(for {scribe, _, _} <- answers, do: scribe) == @scribes

        assert Enum.sort(for {_, text_id, _} <- answers, do: text_id) ==
                 Enum.sort([right | wrong])

        assert [{_, ^right, true}] = Enum.filter(answers, &elem(&1, 2))

        press(c, scribe(c, true))
        assert %{objectives: [^n]} = quest(c.id)

        timer(c, {:reply, c.guid}, yes)
        assert List.last(said(c)) == {unit(c, @priest), text(yes)}
        q
      end

    assert length(Enum.uniq(asked)) == 4
    assert %{state: 2} = quest(c.id)
    assert trial(c) == nil
    assert script_errors(c.zone) == []
  end

  test "a wrong answer counts nothing, and the next question is another one", c do
    timer(c, {:ask, c.guid})
    first = trial(c).question
    press(c, scribe(c, false))
    assert %{objectives: [0]} = quest(c.id)

    # Until she asks again, a scribe has nothing to say.
    for scribe <- @scribes, do: press(c, scribe)
    assert %{objectives: [0]} = quest(c.id)
    assert %{question: nil} = trial(c)

    timer(c, {:ask, c.guid})
    assert trial(c).question != first
    press(c, scribe(c, true))
    assert %{objectives: [1]} = quest(c.id)
  end

  test "the scribes say the answers, each his own", c do
    timer(c, {:ask, c.guid})

    for {{scribe, text_id, _}, n} <- Enum.with_index(trial(c).answers) do
      timer(c, {:answer, c.guid, n}, {scribe, text_id})
      assert List.last(said(c)) == {unit(c, scribe), text(text_id)}
    end
  end

  test "Repeat the Question is the step's ability and has her ask the same again", c do
    log = QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [1], reset: nil}])
    assert {@repeat, @step} in Abilities.wanted(log)

    timer(c, {:ask, c.guid})
    before = trial(c)
    [question] = panels(c)

    Instance.cast_objective_ability(c.zone, c.guid, %{
      spell4_id: @repeat,
      target_id: 0,
      client_cast_id: 1
    })

    assert eventually(fn -> panels(c) == [question] end, 3_000)
    assert trial(c) == before
  end

  test "taken anew it begins with the hint; a player who went away is asked nothing", c do
    Instance.quest_abandon(c.zone, c.guid, @quest)
    _ = Instance.info(c.zone)
    timer(c, {:hint, c.guid})
    assert panels(c) == []

    {:ok, _} = Instance.quest_command(c.zone, c.guid, {:add, @quest})
    assert_action(c.zone, {:timer, {:ask, _}, _})
    timer(c, {:hint, c.guid})
    assert panels(c) == [@hint]

    {x, y, z} = @sanctuary
    Instance.player_moved(c.zone, c.guid, {x + 60.0, y, z}, nil)
    timer(c, {:ask, c.guid})
    assert panels(c) == []
    assert trial(c) == nil
  end

  test "each scribe stands there once" do
    assert Enum.filter(DesignedSpawns.for_world(22), &(&1.creature_id in @scribes)) == []
  end
end
