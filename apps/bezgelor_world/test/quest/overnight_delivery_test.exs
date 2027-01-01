defmodule BezgelorWorld.Quest.OvernightDeliveryTest do
  @moduledoc """
  Overnight Delivery (6431, Farside, GitHub #923): "Set off a signal flare to guide Captain Deena's
  client at the landing site" (QuestObjective 9882, type 11 with no `data` and no TargetGroup) stayed at 0/1:
  no table grants the flare, Spell4 33669. It is now the step's quest ability, and its cast at the landing
  site does the step (`BezgelorWorld.Scripts.OvernightDelivery`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.OvernightDelivery

  @quest 6431
  @flare 33_669
  @flare_step 9_882
  # A reported spot, 34.6 m from the landing site's centre.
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
    {zone, id}
  end

  test "a flare set off at the landing site does the step" do
    {zone, id} = at(@report_at)
    assert eventually(fn -> progress(id) == [1, 1] end, 6_000), "progress: #{inspect(progress(id))}"
    refute Enum.any?(actions(zone), &told_where?/1)
  end

  defp told_where?({_, {:packet, _, %ServerChat{text: text}}}), do: text =~ "at the landing site"
  defp told_where?(_action), do: false

  test "a flare set off away from it does not, and the player is told where to" do
    {x, y, z} = @report_at
    {zone, id} = at({x + 100.0, y, z})
    assert eventually(fn -> Enum.any?(actions(zone), &told_where?/1) end, 6_000)
    Process.sleep(1_000)
    assert progress(id) == [1, 0]
  end
end
