defmodule BezgelorWorld.Zone.CrashedShipCaptainsTest do
  @moduledoc """
  "Saving Commander Vaxul" (Exile 8823) and "Saving Captain Sabes" (Dominion 8539): the captain talked to on the upper deck
  stands up and runs to the rail, for that player alone (`BezgelorWorld.Scripts.CrashedShipCaptains`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.CrashedShipCaptains

  for {quest, c} <- CrashedShipCaptains.captains() do
    test "#{quest}: he stands up at the talk, runs to the rail, and stays hidden where he cowered" do
      quest = unquote(quest)
      c = unquote(Macro.escape(c))
      {zone, guid} = aboard(quest, [0, 0, 0, 0], c.at)
      [waiting] = Enum.filter(creatures_of(zone, c.waits, c.at, 5.0), &(&1.entity.creature_id == c.waits))
      refute MapSet.member?(Instance.hidden_units(zone, guid), waiting.entity.guid)

      {:ok, _} = Instance.quest_command(zone, guid, {:step, quest, 1})
      assert [copy] = eventually(fn -> some(creatures_of(zone, c.stands, c.at, 5.0)) end, 5_000)
      assert copy.spawn_def.only_for == guid
      assert MapSet.member?(Instance.hidden_units(zone, guid), waiting.entity.guid)

      rail = List.last(c.upper)
      assert eventually(fn -> creatures_of(zone, c.stands, rail, 1.5) != [] end, 25_000)
    end

    test "#{quest}: on the lower deck he runs off, and is gone" do
      quest = unquote(quest)
      c = unquote(Macro.escape(c))
      {zone, guid} = aboard(quest, [1, 1, 1, 0], c.lower_at)
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, quest})
      mine = fn -> for u <- creatures_of(zone, c.runs, c.lower_at, 100.0), u.spawn_def[:only_for] == guid, do: u end
      assert eventually(fn -> mine.() != [] end, 5_000)
      gone_by = List.last(c.off)
      assert eventually(fn -> Enum.any?(mine.(), &(Context.distance(&1.entity.position, gone_by) < 1.5)) end, 30_000)
      assert eventually(fn -> mine.() == [] end, 10_000)
    end

    for {steps, how} <- [{[:step], "after the talk"}, {[:step, :complete], "with every step done"}] do
      test "#{quest}: dropped #{how}, he cowers there again" do
        quest = unquote(quest)
        c = unquote(Macro.escape(c))
        {zone, guid} = aboard(quest, [0, 0, 0, 0], c.at)
        [waiting] = creatures_of(zone, c.waits, c.at, 5.0)
        hidden? = fn -> MapSet.member?(Instance.hidden_units(zone, guid), waiting.entity.guid) end

        for step <- unquote(steps) do
          command = if step == :step, do: {:step, quest, 1}, else: {:complete, quest}
          {:ok, _} = Instance.quest_command(zone, guid, command)
        end

        assert eventually(hidden?, 5_000)
        Instance.quest_abandon(zone, guid, quest)
        assert eventually(fn -> not hidden?.() end, 5_000)
      end
    end
  end

  test "the Vaxul at the helm is out of view while he is to be found on the upper deck" do
    c = CrashedShipCaptains.captains()[8823]
    {zone, guid} = aboard(8823, [0, 0, 0, 0], c.at)
    [helm] = creatures_of(zone, c.waits, c.helm, 5.0)
    hidden? = fn -> MapSet.member?(Instance.hidden_units(zone, guid), helm.entity.guid) end
    assert eventually(hidden?, 5_000)

    {:ok, _} = Instance.quest_command(zone, guid, {:step, 8823, 1})
    assert eventually(fn -> not hidden?.() end, 5_000)
  end

  test "8539: the jump is done on the lower deck, not at the ship's door" do
    {zone, guid} = aboard(8539, [1, 1, 0, 0], {1476.0, -1531.0, -4152.0})
    Instance.player_moved(zone, guid, {691.1, -1009.3, -4120.0}, nil)
    Process.sleep(1_000)
    assert objectives(8539) == [1, 1, 0, 0]
    Instance.player_moved(zone, guid, {1486.6, -1530.8, -4152.1}, nil)
    assert eventually(fn -> match?([1, 1, 1, _], objectives(8539)) end, 5_000)
  end

  defp objectives(quest), do: MemoryStore.dump(Process.get(:character)).quests[quest].objectives

  defp some([]), do: nil
  defp some(list), do: list

  defp aboard(quest, objectives, at) do
    id = 77_700 + System.unique_integer([:positive])
    Process.put(:character, id)
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: objectives, reset: nil})

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 868_000 + System.unique_integer([:positive]),
        scripts: [{:map, 1061, CrashedShipCaptains, nil}]
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 48, faction_id: if(quest == 8823, do: 167, else: 166), race: 1],
        health: 5_000_000
      )

    collect_packets(300)
    {zone, guid}
  end
end
