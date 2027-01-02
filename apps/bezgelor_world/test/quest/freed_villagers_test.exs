defmodule BezgelorWorld.Quest.FreedVillagersTest do
  @moduledoc """
  "Predators and Prey" (6620, Celestion; GitHub #4138): a Captured Villager stayed in the opened Bonerazer Cage and went on
  calling for help. The villagers (31019, 31020) are in view while their bit of the quest's hidden step 10516 is clear
  (prerequisite 11071). That step names no unit, and nothing counted it. Its units are the cages: each villager stands in
  one and has its checklist index.
  """
  use BezgelorDb.DataCase

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests, VisibilityGates}

  @celestion 51
  @quest 6620
  @cage 30_762
  @villagers [31_019, 31_020]
  @hidden_step 10_516
  # The steps' places in the quest.
  @open_cages 2
  @kills 3
  @hidden 4

  setup_all do
    {:ok, defs, _} = Creatures.world_spawn_defs(@celestion)

    creatures =
      for {d, i} <- Enum.with_index(defs), d.creature_id in [@cage | @villagers], into: %{} do
        {i,
         %{
           entity: %{creature_id: d.creature_id, position: List.to_tuple(d.position)},
           spawn_def: %{quest_checklist_idx: d[:quest_checklist_idx]}
         }}
      end

    zone = %{creatures: creatures}
    {:ok, zone: zone, gates: VisibilityGates.checklist_index(zone)}
  end

  defp player(progress, extra \\ %{}) do
    saved = Map.merge(%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}, extra)
    %{character: %{id: nil, level: 10}, quests: QuestLog.new([saved]), guid: 1}
  end

  defp quest(info), do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == @quest))

  defp units(zone, ids),
    do: for({i, %{entity: %{creature_id: id}} = c} <- zone.creatures, id in ids, do: {i, c})

  defp distance(%{entity: %{position: {x, y, z}}}, %{entity: %{position: {a, b, c}}}),
    do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2)

  defp bit(%{spawn_def: %{quest_checklist_idx: idx}}), do: idx || 0

  defp open(info, {i, cage}) do
    {info, _out} = PlayerQuests.activated(info, @cage, 1_073_800_000 + i, bit(cage))
    info
  end

  test "opening a cage takes its villager out of the player's view, and no other", %{
    zone: zone,
    gates: gates
  } do
    cages = units(zone, [@cage])
    villagers = units(zone, @villagers)
    assert {length(cages), length(villagers)} == {4, 4}

    info = player([1, 1, 0, 0, 0])
    assert VisibilityGates.checklist_hidden(zone, gates, info.quests) == MapSet.new()

    Enum.reduce(Enum.with_index(cages, 1), {info, MapSet.new()}, fn {{_, cage} = unit, n},
                                                                    {info, gone} ->
      info = open(info, unit)
      {freed, _} = Enum.min_by(villagers, fn {_, v} -> distance(v, cage) end)
      gone = MapSet.put(gone, freed)

      assert VisibilityGates.checklist_hidden(zone, gates, info.quests) == gone
      assert MapSet.size(gone) == n
      assert Enum.at(quest(info).objectives, @open_cages) == n
      {info, gone}
    end)
  end

  test "the hidden step is the cages' too, and counts with the visible one" do
    {:ok, %{objectives: objectives}} = Info.get(@quest)
    hidden = Enum.at(objectives, @hidden)

    assert hidden.id == @hidden_step
    assert Info.hidden?(hidden) and Info.checklist?(hidden)
    assert hidden.count == Enum.at(objectives, @open_cages).count
    assert ObjectiveRules.designed_use_units(@hidden_step) == [@cage]
    refute Info.undriven?(hidden)
  end

  test "a quest saved with opened cages loses their villagers as it is loaded", %{
    zone: zone,
    gates: gates
  } do
    info = player([1, 1, 2, 0, 0], %{checklist: %{@open_cages => 0b1001}})
    assert quest(info).objectives == [1, 1, 2, 0, 2]

    gone = for {i, v} <- units(zone, @villagers), bit(v) in [0, 3], into: MapSet.new(), do: i
    assert MapSet.size(gone) == 2
    assert VisibilityGates.checklist_hidden(zone, gates, info.quests) == gone
  end

  test "the quest is achieved with the cages open and the Draken killed" do
    {:ok, %{objectives: objectives}} = Info.get(@quest)
    # (the kills are a bar that fills to 1000, not a count of 8)
    info = player([1, 1, 0, Info.max_progress(Enum.at(objectives, @kills)), 0])
    info = Enum.reduce(0..3, info, &elem(PlayerQuests.activated(&2, @cage, &1, &1), 0))
    assert quest(info).state == QuestLog.state(:achieved)
  end
end
