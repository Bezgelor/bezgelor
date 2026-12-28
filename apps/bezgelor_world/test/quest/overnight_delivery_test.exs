defmodule BezgelorWorld.Quest.OvernightDeliveryTest do
  @moduledoc """
  Overnight Delivery (6431, Farside, GitHub #923, report 2805): "Set off a signal flare to guide Captain Deena's
  client at the landing site" (QuestObjective 9882, type 11 with no `data` and no TargetGroup) stayed at 0/1:
  no table grants the flare, Spell4 33669. It is now the step's quest ability, and its cast at the landing
  site does the step (`BezgelorWorld.Scripts.OvernightDelivery`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.OvernightDelivery

  @quest 6431
  @flare 33_669
  @flare_step 9_882
  # Where report 2805 was filed, 34.6 m from the landing site's centre.
  @report_at {3664.4, -728.3, -6173.9}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the flare is the step's ability while the step is open" do
    assert Abilities.designed_cast_objective(@flare) == @flare_step
    assert {@flare, @flare_step} in Abilities.wanted(log([1, 0]))
    refute {@flare, @flare_step} in Abilities.wanted(log([1, 1]))
    assert {OvernightDelivery, nil} in BezgelorWorld.Script.Registry.lookup(:spell, @flare)
  end

  defp at(position) do
    id = 76_430 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [1, 0], reset: nil})
    zone = start_zone(scripts: [{:spell, [@flare], OvernightDelivery, nil}])
    guid = enter(zone, connection(), id: id, position: position, character: [level: 32, faction_id: 167])
    collect_packets(200)
    Instance.cast_objective_ability(zone, guid, %{spell4_id: @flare, target_id: 0, client_cast_id: 1})
    id
  end

  test "a flare set off at the landing site does the step" do
    id = at(@report_at)
    assert eventually(fn -> progress(id) == [1, 1] end, 6_000), "progress: #{inspect(progress(id))}"
  end

  test "a flare set off away from it does not" do
    {x, y, z} = @report_at
    id = at({x + 100.0, y, z})
    Process.sleep(2_000)
    assert progress(id) == [1, 0]
  end
end
