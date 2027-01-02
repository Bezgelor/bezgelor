defmodule BezgelorWorld.Quest.BestSafecrackerTest do
  @moduledoc """
  "Best Safecracker This Side of Nearside" (Quest2 6499, Dominion, Farside, Warbringer's Break; GitHub #4524): a player
  solved the three colors and the quest did not go on. Four chests stand at one marker, and the steps' reward panes name
  the chest of the step after. The puzzles themselves, the chests' rows and the Exile twin (6167) say which chest is which
  step's.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.{ClientSideInteractions, VisibilityGates}

  @farside 1421
  @quest 6499
  # The steps in the quest's order, each with its chest and the colors its text asks for.
  @steps [
    {10_069, 51_395, 3},
    {10_070, 29_880, 6},
    {10_071, 29_881, 9},
    {16_164, 29_882, 12}
  ]
  @chests Enum.map(@steps, &elem(&1, 1))
  @marker {3577.7, -737.5, -5367.1}

  test "each chest's puzzle has the colors its step asks for" do
    for {{_objective, chest, colors}, index} <- Enum.with_index(@steps) do
      {:ok, creature} = Store.get_creature_full(chest)
      assert creature.questAnimStateId == @quest
      assert (Map.get(creature, :questAnimObjectiveIndex) || 0) == index

      {:ok, spell} = Store.get(:spells, creature.spell4IdActivate00)
      puzzle = ClientSideInteractions.row(spell)
      assert puzzle.threshold * puzzle.incrementValue == colors
    end
  end

  test "the Exile twin's steps have their chests from the client's table, and show one at a time too" do
    chests = [51_377, 28_802, 28_821, 28_822]

    {:ok, %{objectives: objectives}} = Info.get(6167)

    for {objective, chest} <- Enum.zip(objectives, chests) do
      assert ObjectiveRules.matches?(objective, {:activate, chest}, Relations.target_groups(chest))
      assert VisibilityGates.gate(chest)
    end
  end

  test "one chest at a time, and its puzzle does its step" do
    id = 96_400 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @farside,
        instance_id: 964_000 + System.unique_integer([:positive]),
        scripts: [],
        load_timeout: 240_000
      )

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: [0, 0, 0, 0],
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: @marker,
        character: [level: 34, faction_id: 166]
      )

    for {{_objective, chest, _colors}, index} <- Enum.with_index(@steps) do
      assert eventually(fn -> in_view(zone, guid) == [chest] end, 10_000),
             "step #{index}: #{inspect(in_view(zone, guid))}"

      solve(zone, guid, chest)
      done = List.duplicate(1, index + 1) ++ List.duplicate(0, 3 - index)
      assert eventually(fn -> objectives(id) == done end, 10_000), inspect(objectives(id))
    end

    # The open chest stays.
    assert in_view(zone, guid) == [29_882]
  end

  # The press of F at the chest, then the client's answers to its puzzle: started, then solved.
  defp solve(zone, guid, chest) do
    [%{entity: %{guid: unit, position: at}}] = creatures_of(zone, chest, @marker, 10.0)
    Instance.player_moved(zone, guid, at, nil)
    _ = collect_packets(200)
    Instance.activate_unit(zone, guid, unit, :cast)

    r = BezgelorProtocol.PacketReader.new(await_packet(:server_spell_start, 5_000))
    {:ok, cast_id, _} = BezgelorProtocol.PacketReader.read_uint32(r)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
  end

  defp in_view(zone, guid) do
    hidden = Instance.hidden_units(zone, guid)

    for chest <- @chests,
        unit <- creatures_of(zone, chest, @marker, 10.0),
        not MapSet.member?(hidden, unit.entity.guid),
        do: chest
  end

  defp objectives(id), do: MemoryStore.dump(id).quests[@quest].objectives
end
