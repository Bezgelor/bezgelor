defmodule BezgelorWorld.Quest.GoldenJabbitTest do
  @moduledoc """
  "Follow the Golden Jabbit" of "Clean Room" (8993, Exile) and "Science Without Bounds" (9003, Dominion), Blighthaven: the
  client offers no use of a Golden Jabbit (52465) during that step, so walking up to the five does it
  (`BezgelorWorld.Scripts.GoldenJabbit`, #4061).
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of world 1061 can take minutes to load on a loaded machine.
  @moduletag timeout: 300_000

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.GoldenJabbit

  @world 1061
  @jabbit 52_465
  # By index: investigate, find, follow, catch, defend, enter the lab.
  @follow 2
  # {quest, faction, the marker of its "Find" step}: its jabbits are the five within 300 m, the others 400 m away or more.
  @quests [{8993, 167, 41_371}, {9003, 166, 42_381}]

  defp jabbits(marker) do
    {:ok, at} = Store.get(:world_locations, marker)

    for %{creature_id: @jabbit, position: p} <- DesignedSpawns.for_world(@world),
        {x, y, z} = xyz(p),
        :math.sqrt((x - at.position0) ** 2 + (z - at.position2) ** 2) < 300.0,
        do: {x, y, z}
  end

  defp xyz([x, y, z]), do: {x, y, z}
  defp xyz({x, y, z}), do: {x, y, z}

  defp objectives(id, quest), do: MemoryStore.dump(id).quests[quest].objectives

  test "the client's condition for a use of a jabbit names every step with one but the step to follow it" do
    {:ok, %{prerequisiteIdAnimState: gate}} = Store.get_creature_full(@jabbit)
    {:ok, any} = Store.get_prerequisite(gate)

    steps =
      for id <- [any.objectId0, any.objectId1, any.objectId2],
          {:ok, row} = Store.get_prerequisite(id),
          {quest, step} <- [{row.objectId0, row.value0}, {row.objectId1, row.value1}],
          do: {quest, step}

    assert Enum.sort(steps) == for(quest <- [8993, 9003], step <- [1, 3, 4], do: {quest, step})
  end

  for {quest, faction, marker} <- @quests do
    test "a player who walks up to the five jabbits has followed them (#{quest})" do
      quest = unquote(quest)

      zone =
        start_zone(
          world_id: @world,
          instance_id: 870_000 + System.unique_integer([:positive]),
          scripts: [{:creature, [@jabbit], GoldenJabbit, nil}],
          load_timeout: 240_000
        )

      assert [{x, y, z} | _] = places = jabbits(unquote(marker))
      assert length(places) == 5

      id = 87_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 0, objectives: [1, 1, 0, 0, 0, 0], reset: nil})

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 3 * GoldenJabbit.reach(), y, z},
          health: 50_000_000,
          character: [level: 50, faction_id: unquote(faction)]
        )

      Process.sleep(1_000)
      assert Enum.at(objectives(id, quest), @follow) == 0

      for {{x, y, z}, n} <- Enum.with_index(places, 1) do
        Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)

        assert eventually(fn -> Enum.at(objectives(id, quest), @follow) == n end, 5_000),
               "at jabbit #{n}: #{inspect(objectives(id, quest))}"
      end

      # (the next step is a press: standing there does not do it)
      Process.sleep(1_000)
      assert [1, 1, 5, 0 | _] = objectives(id, quest)
      assert script_errors(zone) == []
    end
  end

  test "a live zone runs the script on the jabbits" do
    assert Enum.any?(Registry.lookup(:creature, @jabbit), &(elem(&1, 0) == GoldenJabbit))
  end
end
