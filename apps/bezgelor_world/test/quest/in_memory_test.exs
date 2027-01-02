defmodule BezgelorWorld.Quest.InMemoryTest do
  @moduledoc """
  "In Memory" (8813, Celestion): each of its three steps leaves flowers on a grave. The grave marker went from the player's
  view on use, and the flowers (46635, 46638, 46639), the two other markers (52626, 52625) and the family's ghosts (46667
  to 46669) stood nowhere (`designed_scenery.json`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{PlayerQuests, VisibilityGates}

  @quest 8813
  @arvine 46_632
  @grave {2184.908, -908.057, -1919.293}
  @left [{0, [46_635]}, {1, [46_638, 52_626]}, {2, [46_639, 52_625]}]
  @ghosts [46_667, 46_668, 46_669]

  defp log(state, objectives),
    do:
      QuestLog.new([
        %{id: @quest, state: QuestLog.state(state), flags: 2, objectives: objectives, reset: nil}
      ])

  defp shown?(creature, log), do: VisibilityGates.shown?(VisibilityGates.gate(creature), log)

  test "each step leaves its flowers and its marker, and they stay after the hand-in" do
    for {step, units} <- @left, unit <- units do
      refute shown?(unit, QuestLog.new([])), "#{unit}"
      refute shown?(unit, log(:accepted, [0, 0, 0])), "#{unit}"

      for other <- 0..2 do
        done = List.replace_at([0, 0, 0], other, 1)

        assert shown?(unit, log(:accepted, done)) == (other == step),
               "#{unit} after step #{other}"
      end

      assert shown?(unit, log(:achieved, [1, 1, 1])), "#{unit}"
      assert shown?(unit, log(:completed, [1, 1, 1])), "#{unit}"
    end

    for ghost <- @ghosts do
      refute shown?(ghost, log(:accepted, [1, 1, 0]))
      assert shown?(ghost, log(:achieved, [1, 1, 1]))
    end
  end

  test "each stands where its step is done" do
    placed = Map.new(DesignedSpawns.for_world(51), &{&1.creature_id, &1.position})

    near = fn a, [x, y, z] ->
      match?([ax, ay, az] when abs(ax - x) < 1 and abs(ay - y) < 1 and abs(az - z) < 1, placed[a])
    end

    assert near.(46_635, Tuple.to_list(@grave))
    for unit <- [46_638, 52_626], do: assert(near.(unit, placed[46_633]))
    for unit <- [46_639, 52_625], do: assert(near.(unit, placed[46_634]))
    assert Enum.all?(@ghosts, &placed[&1])
  end

  test "the used grave marker stays, and the flowers come" do
    id = 88_130 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0],
      reset: nil
    })

    zone =
      start_zone(
        world_id: 51,
        instance_id: 881_300 + System.unique_integer([:positive]),
        load_timeout: 240_000
      )

    [marker] = creatures_of(zone, @arvine, @grave, 5.0)
    [flowers] = creatures_of(zone, 46_635, @grave, 5.0)

    guid =
      enter(zone, connection(), id: id, position: @grave, character: [level: 12, faction_id: 167])

    hidden? = fn unit -> MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid) end
    assert hidden?.(flowers)
    refute hidden?.(marker)

    Instance.activate_unit(zone, guid, marker.entity.guid, :cast, 1)
    assert eventually(fn -> hd(MemoryStore.dump(id).quests[@quest].objectives) == 1 end, 6_000)
    assert eventually(fn -> not hidden?.(flowers) end, 3_000)
    refute hidden?.(marker)
    assert PlayerQuests.kept_when_used?(@arvine)
  end
end
