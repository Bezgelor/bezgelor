defmodule BezgelorWorld.Quest.SilentTalksTest do
  @moduledoc """
  GitHub #1285: steps that went by without a word. The villagers of Gargantuan Tale (6998), the recruits of Unlikely
  Heroes (4944; its roll call in `roll_call_sheet_test.exs`) and the priests of Trial of Devotion (6342) say the lines the
  client has for them.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.{SpokenSteps, TrialOfDevotion}

  # Worlds 22 and 51 load thousands of spawns.
  @moduletag timeout: 300_000

  defp zone(world, script) do
    start_zone(
      world_id: world,
      instance_id: 945_000 + System.unique_integer([:positive]),
      scripts: [script],
      load_timeout: 240_000
    )
  end

  defp player(zone, quest, objectives, {x, y, z}, character) do
    id = 69_980 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    enter(zone, connection(), id: id, position: {x + 1.5, y, z}, character: character)
  end

  defp talk(zone, guid, creature_id, {x, y, z} = at) do
    Instance.player_moved(zone, guid, {x + 1.5, y, z}, nil)
    [unit] = creatures_of(zone, creature_id, at, 5.0)
    Instance.entity_interact(zone, guid, unit.entity.guid)
    _ = Instance.info(zone)
  end

  defp said(zone),
    do: for({_, {:say, {:creature_id, who}, {:text_id, line}}} <- actions(zone), do: {who, line})

  test "the villagers of Gargantuan Tale tell what happened, each once" do
    zone = zone(51, {:map, :all, SpokenSteps, nil})
    lukadat = {2147.9, -922.3, -1981.9}
    guid = player(zone, 6998, [0, 0, 0], lukadat, level: 9)

    talk(zone, guid, 32_970, lukadat)
    assert said(zone) == [{32_970, 423_798}]
    talk(zone, guid, 32_975, {2147.9, -882.4, -1928.4})
    talk(zone, guid, 32_971, {2199.6, -855.1, -2039.2})
    assert said(zone) == [{32_970, 423_798}, {32_975, 423_801}, {32_971, 423_788}]
    assert script_errors(zone) == []
  end

  test "each recruit of Unlikely Heroes agrees to come, in words of their own" do
    zone = zone(51, {:map, :all, SpokenSteps, nil})
    kit = {4191.0, -811.0, -2226.2}
    guid = player(zone, 4944, [0, 0, 0, 0, 0, 0], kit, level: 14)

    talk(zone, guid, 18_876, kit)
    talk(zone, guid, 18_876, kit)
    assert said(zone) == [{18_876, 167_361}]
    talk(zone, guid, 18_878, {4212.4, -806.9, -2269.1})
    talk(zone, guid, 18_879, {4256.7, -803.2, -2283.3})
    assert said(zone) == [{18_876, 167_361}, {18_878, 167_360}, {18_879, 167_350}]
    assert script_errors(zone) == []
  end

  test "the priest beside the statue recites the five lines of the litany once the player has meditated" do
    zone = zone(22, {:quest, [6342], TrialOfDevotion, nil})
    hold_timers(zone, script(zone, "TrialOfDevotion").id, 0)

    for {priest, statue_at} <- [
          {49_414, {1260.9, -724.7, -1908.0}},
          {49_415, {1275.2, -724.7, -1919.0}}
        ] do
      guid = player(zone, 6342, [0, 0], statue_at, level: 35, faction_id: 166)
      before = length(said(zone))

      # "Meditate at the Statue of Korol": a 2 s cast.
      [statue] = creatures_of(zone, 28_382, statue_at, 5.0)
      Instance.activate_unit(zone, guid, statue.entity.guid)
      assert eventually(fn -> length(said(zone)) > before end, 8_000)

      [first | rest] = TrialOfDevotion.litany()[priest]
      assert List.last(said(zone)) == {priest, first}

      # The rest follow one by one (the test fires the script's own timer).
      for n <- 0..3,
          do: trigger(zone, "TrialOfDevotion", :on_timer, [{:litany, priest}, Enum.drop(rest, n)])

      assert Enum.drop(said(zone), before) == for(line <- [first | rest], do: {priest, line})
    end

    assert script_errors(zone) == []
  end
end
