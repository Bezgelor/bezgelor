defmodule BezgelorWorld.Script.HycrestInsurrectionFinishTest do
  @moduledoc """
  What could keep a group from finishing the Hycrest Insurrection, one test each: a step that could be lost for good, a farmer nobody
  found, words nobody heard. The whole run as players play it is in `HycrestInsurrectionWholeRunTest`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Scripts.HycrestInsurrection, as: Adventure
  alias BezgelorWorld.Scripts.HycrestInsurrection.Stage

  @barn {-2526.8, -925.8, -1190.9}
  @sturdy 1_000_000_000

  defp adventure_zone do
    zone =
      start_zone(
        scripts: [{:map, :all, Adventure, nil}],
        instance: %{kind: :adventure, owner: nil, difficulty: 0, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[418] end, 3_000), "event 418 did not start: #{inspect(script_errors(zone), limit: 3)}"
    zone
  end

  defp join(zone, position \\ @barn, opts \\ []) do
    guid = enter(zone, opts[:connection] || connection(), [position: position, character: %{level: 15}] ++ Keyword.delete(opts, :connection))
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
    guid
  end

  # The adventure itself runs, and its first vote does not come between: the script's timers of a second and more wait for the test.
  defp begin_adventure(zone) do
    activity(zone, {:stop, 418, :success})
    assert eventually(fn -> running?(zone, 419) end, 4_000), "the adventure did not begin: #{inspect(script_errors(zone), limit: 3)}"
    hold_timers(zone, script(zone, "HycrestInsurrection").id)
  end

  # (`stage_no` 5: the stage is the run's last)
  defp stage(zone, ev, stage_no \\ 1), do: Instance.scripts(zone, {:signal_maps, "stage", %{event: ev, stage_no: stage_no}})
  defp adv(zone, ev, objective, n \\ 1), do: activity(zone, {:advance, ev, objective, n})
  defp go_to(zone, guid, position), do: Instance.update_entity(zone, guid, &%{&1 | position: position})
  defp event(zone, id), do: public_events(zone)[id]
  defp running?(zone, id), do: match?(%{status: :active}, event(zone, id))

  defp status_of(zone, ev, objective) do
    with %{objective_states: states} <- event(zone, ev), do: Enum.find_value(states, &if(&1.id == objective, do: &1.status))
  end

  defp live(zone, id), do: zone |> creatures_of(id, @barn, 3_000.0) |> Enum.filter(&(&1.ai.state != :dead))
  defp kill_all(zone, player, id), do: for(c <- live(zone, id), do: damage(zone, c.entity.guid, player, @sturdy))

  describe "Coup de Grace" do
    # Feraakh stands in his yard from Rhadman's death on, 70 m from where the group is sent first, and does not come back.
    test "Feraakh, killed before anyone has gone to find Arsenax, counts when his step opens, and the run ends" do
      zone = adventure_zone()
      player = join(zone, Stage.anchor(38_946))
      begin_adventure(zone)
      stage(zone, 434, 5)
      assert eventually(fn -> status_of(zone, 434, 1841) == :active end, 3_000), inspect(script_errors(zone), limit: 2)
      for {objective, n} <- [{1841, 1}, {1823, 1}, {1824, 3}], do: adv(zone, 434, objective, n)

      assert eventually(fn -> live(zone, 48_613) != [] end, 3_000), "no Rhadman"
      kill_all(zone, player, 48_613)
      assert eventually(fn -> status_of(zone, 434, 1828) == :active end, 3_000)
      assert eventually(fn -> live(zone, 48_617) != [] end, 3_000), "no Feraakh"
      assert status_of(zone, 434, 1829) == :inactive

      kill_all(zone, player, 48_617)
      assert eventually(fn -> live(zone, 48_617) == [] end, 3_000)
      assert running?(zone, 434)

      go_to(zone, player, Stage.anchor(38_947))
      assert eventually(fn -> not running?(zone, 434) end, 5_000), "nobody is left to kill, and the run goes on: 1829 is #{status_of(zone, 434, 1829)}"
      assert event(zone, 434).status == :success
      assert_action(zone, {:match, :finish, :success})
      assert script_errors(zone) == []
    end
  end
end
