defmodule BezgelorWorld.Quest.RestoreDefaultSettingsTest do
  @moduledoc """
  GitHub #2762 (reports 3314, 3328): "Restore Default Settings" (6647, objective 11555) counts four casts of Spell4
  35436 on Hijacked Eldan Probes 31474 in the Diluvian Depths. The spell removes the probe it resets (DespawnUnit, after
  4 s) and the capture has two probes, so every player waited for probes to come back. Two more stand on the patrol path
  (spline 9638) of a captured one. (Those of the cave's other halls: diluvian_depths_test.exs.)
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store

  @world 22
  @probe 31_474
  @objective 11_555
  @path 9638
  # The middle of the cave's patrol paths.
  @cave {-820.0, -640.0, -3520.0}

  test "as many probes stand in the cave as the objective counts, the added ones on a probe's own path" do
    zone = start_zone(world_id: @world, instance_id: 854_000 + System.unique_integer([:positive]))
    {:ok, objective} = Store.get_quest_objective(@objective)

    assert length(creatures_of(zone, @probe, @cave, 100.0)) == objective.count

    {:ok, %{nodes: nodes}} = Store.get_spline(@path)

    added =
      for s <- BezgelorWorld.DesignedSpawns.for_world(@world),
          s.creature_id == @probe,
          s.label =~ "the patrol path of a captured one",
          do: List.to_tuple(s.position)

    assert length(added) == 2

    for at <- added do
      assert Enum.any?(nodes, &(dist(at, {&1.position0, &1.position1, &1.position2}) < 0.5))
    end
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
end
