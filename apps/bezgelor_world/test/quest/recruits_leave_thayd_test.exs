defmodule BezgelorWorld.Quest.RecruitsLeaveThaydTest do
  @moduledoc """
  "Unlikely Heroes" (4944): the player recruits three people in Thayd (7149) and meets them again at the East Gate. The
  client's visibility conditions of the three in Thayd, and of Cordelia Bronson beside Daniel, read the unit's bit in the
  quest's hidden step 6989 "Recruit Maddie Cullen, Daniel Bronson, and Matthias Black" and the quest not completed.
  Nothing counted 6989 and it names one of them, so three stood there for good, and after "Last-Second Support" (4759)
  two Cordelias side by side (#3794).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests, VisibilityGates}

  @quest 4944
  @step 6989
  @last_second_support 4759

  @maddie 18_876
  @matthias 18_878
  @daniel 18_879
  @cordelia 18_933
  @cordelia_later 20_265
  @units [@maddie, @matthias, @daniel, @cordelia, @cordelia_later]

  setup_all do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)

    units =
      for {d, unit_id} <- Enum.with_index(defs, 1), d.creature_id in @units, into: %{} do
        entity = %{creature_id: d.creature_id, position: at(d.position)}
        {unit_id, %{entity: entity, spawn_def: d}}
      end

    {:ok, zone: %{creatures: units}}
  end

  test "each recruit leaves as the player recruits them, and Cordelia goes with Daniel",
       %{zone: zone} do
    info = info([quest(@quest, :accepted)])
    assert in_view(zone, info) == [@maddie, @matthias, @daniel, @cordelia]

    info = talk(zone, info, @daniel)
    assert in_view(zone, info) == [@maddie, @matthias]

    info = talk(zone, info, @maddie)
    assert in_view(zone, info) == [@matthias]

    info = talk(zone, info, @matthias)
    assert in_view(zone, info) == []

    {:ok, %{objectives: objectives}} = Info.get(@quest)
    step = Enum.find_index(objectives, &(&1.id == @step))
    assert Enum.at(info.quests.quests[@quest].objectives, step) == 3
  end

  test "a player without the quest sees them there", %{zone: zone} do
    assert in_view(zone, info([])) == [@maddie, @matthias, @daniel, @cordelia]
  end

  test "one Cordelia stands there once Last-Second Support is done", %{zone: zone} do
    done = for id <- [@quest, @last_second_support], do: quest(id, :completed)
    assert in_view(zone, info(done)) == [@cordelia_later]
  end

  # The player's talk to the unit, which the zone passes on with its guid and its checklist index.
  defp talk(zone, info, creature_id) do
    {unit_id, %{spawn_def: d}} =
      Enum.find(zone.creatures, fn {_, c} -> c.entity.creature_id == creature_id end)

    {info, _packets} =
      PlayerQuests.interacted(info, creature_id, unit_id, d.quest_checklist_idx)

    info
  end

  defp in_view(zone, %{quests: log}) do
    hidden =
      MapSet.union(
        VisibilityGates.hidden(zone, VisibilityGates.index(zone), log),
        VisibilityGates.checklist_hidden(zone, VisibilityGates.checklist_index(zone), log)
      )

    ids = for {unit_id, c} <- zone.creatures, unit_id not in hidden, do: c.entity.creature_id
    Enum.sort(ids)
  end

  defp info(quests) do
    %{
      character: %{id: nil, level: 15, race: 1, class: 1, faction_id: 167},
      quests: QuestLog.new(quests)
    }
  end

  defp quest(id, state) do
    {:ok, %{objectives: objectives}} = Info.get(id)
    progress = if state == :completed, do: &Info.max_progress/1, else: fn _ -> 0 end

    %{
      id: id,
      state: QuestLog.state(state),
      flags: 2,
      objectives: Enum.map(objectives, progress),
      reset: nil
    }
  end

  defp at({_, _, _} = position), do: position
  defp at([x, y, z]), do: {x, y, z}
end
