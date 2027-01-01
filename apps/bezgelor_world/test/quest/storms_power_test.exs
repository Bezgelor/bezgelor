defmodule BezgelorWorld.Quest.StormsPowerTest do
  @moduledoc """
  The Storm's Power (6576, Ellevar, Dominion): "Disable Primal Storm Emitters", thirteen of the twenty posts of
  the Stormseeker Commune (#3500). A recording of the live game (youtube.com/watch?v=dLfSKeKixrU, 2016) shows an
  emitter storm round its post until the player has used it, and none storm once the thirteenth is done: the
  unit (Creature2 30817, visibility prerequisite 11521) goes, and the map's own post stands there.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.{Creatures, VisibilityGates}

  @quest 6576
  @objective 10_373
  @emitter 30_817

  setup_all do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)

    creatures =
      for {%{creature_id: @emitter} = d, i} <- Enum.with_index(defs), into: %{} do
        {i, %{entity: %{creature_id: @emitter}, spawn_def: d}}
      end

    zone = %{creatures: creatures}

    %{
      zone: zone,
      gates: VisibilityGates.checklist_index(zone),
      all: MapSet.new(Map.keys(creatures))
    }
  end

  defp accepted,
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil}])

  defp use_emitter(log, %{spawn_def: d}) do
    match? = fn quest_id, o -> quest_id == @quest and o.id == @objective end

    {:ok, log, _events} =
      QuestLog.objective_update_by_unit(
        log,
        match?,
        1,
        {{@emitter, d.position}, 60_000},
        d.quest_checklist_idx
      )

    log
  end

  defp hidden(ctx, log), do: VisibilityGates.checklist_hidden(ctx.zone, ctx.gates, log)

  test "each of the twenty emitters has a checklist bit of its own", %{zone: zone} do
    bits = for {_, %{spawn_def: d}} <- zone.creatures, do: d.quest_checklist_idx
    assert Enum.sort(bits) == Enum.to_list(0..19)
  end

  test "no emitter storms for a player without the quest", ctx do
    assert hidden(ctx, QuestLog.new([])) == ctx.all
  end

  test "any thirteen emitters finish the step; a used one goes, and all go with the last", ctx do
    assert hidden(ctx, accepted()) == MapSet.new()

    # (The last thirteen: with a bit above the count, as well as the first.)
    [last | others] = ctx.zone.creatures |> Enum.sort() |> Enum.reverse() |> Enum.take(13)

    log =
      Enum.reduce(others, accepted(), fn {id, emitter}, log ->
        log = use_emitter(log, emitter)
        assert id in hidden(ctx, log)
        log
      end)

    assert log.quests[@quest].objectives == [12]
    assert log.quests[@quest].state == 1
    assert hidden(ctx, log) == MapSet.new(others, &elem(&1, 0))

    log = use_emitter(log, elem(last, 1))
    assert log.quests[@quest].objectives == [13]
    assert log.quests[@quest].state == 2
    assert hidden(ctx, log) == ctx.all
  end
end
