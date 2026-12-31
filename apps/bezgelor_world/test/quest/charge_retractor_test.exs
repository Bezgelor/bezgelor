defmodule BezgelorWorld.Quest.ChargeRetractorTest do
  @moduledoc """
  "The Observation Platform" (7927, Exile) and "The Observer's Terrace" (8002, Dominion), Farside; GitHub #3950, report
  4345. The Charge Retractor (Spell4 40934) had no button, so nobody could climb the wall. It is the ability of the
  climbing step: it flies the player to the Charge Target it is aimed at, and the step is done on top of the wall.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, ObjectiveRules, QuestLog}

  @retractor 40_934
  @target 38_594

  # The first Charge Target of each wall, a place under it, and the step's marker on top (WorldLocation2 30659, 32102).
  @walls [
    {7927, {14_393, 14_167}, 167, {1503.0, -893.5, -1097.0}, {1503.5, -901.7, -1096.4}, {1447.1, -657.7, -955.3}},
    {8002, {14_491, 14_492}, 166, {1465.0, -891.5, -1972.0}, {1475.0, -900.4, -1980.1}, {1376.9, -657.3, -2107.9}}
  ]

  for {quest, steps, faction, target, below, top} <- @walls do
    @quest_id quest
    @steps steps
    @faction faction
    @first target
    @below below
    @top top

    test "#{quest}: the retractor is on the climbing step's line, then on the cache's until that is opened" do
      log = &QuestLog.new([%{id: @quest_id, state: 1, flags: 2, objectives: &1, reset: nil}])

      {climb, cache} = @steps

      assert Abilities.wanted(log.([0, 0])) == MapSet.new([{@retractor, climb}])
      assert Abilities.wanted(log.([1, 0])) == MapSet.new([{@retractor, cache}])
      assert Abilities.wanted(log.([1, 1])) == MapSet.new()
    end

    test "#{quest}: a shot flies the player to the target and does no step; the top of the wall does it" do
      zone = start_zone(world_id: 1421, instance_id: 840_000 + System.unique_integer([:positive]))
      {id, guid} = player(zone, @quest_id, @faction, @below)
      [%{entity: %{guid: target}} | _] = creatures_of(zone, @target, @first, 3.0)

      Instance.cast_objective_ability(zone, guid, %{spell4_id: @retractor, target_id: target, client_cast_id: 1})

      assert eventually(fn -> distance(position(zone, guid), @first) < 3.0 end, 4_000),
             "the player is at #{inspect(position(zone, guid))}, not at the target"

      # (landed on the platform under it: a place the player reports)
      {x, y, z} = @first
      Instance.player_moved(zone, guid, {x, y - 8.3, z}, nil)
      _ = position(zone, guid)
      assert objectives(id, @quest_id) == [0, 0]

      Instance.player_moved(zone, guid, @top, nil)
      assert eventually(fn -> objectives(id, @quest_id) == [1, 0] end, 3_000)
    end
  end

  # Spell4 40934's range.
  @reach 50.0

  test "from the foot of each wall the targets lead to its top, each within the retractor's reach" do
    {:ok, %{max_range: @reach}} = BezgelorData.Store.get(:spells, @retractor)

    targets = places(@target)

    for {quest, _, _, _, below, top} <- @walls do
      reached = climb([below], targets, MapSet.new())

      # (the last one hangs over the deck: a player who falls from it lands on top)
      {tx, ty, tz} = top
      over_deck? = fn {x, y, z} -> y > ty and :math.sqrt((x - tx) ** 2 + (z - tz) ** 2) < 10.0 end

      {:ok, %{objectives: [climb | _]}} = Info.get(quest)

      for {x, y, z} = target <- reached, not over_deck?.(target), place <- [target, {x, y - 8.3, z}] do
        refute ObjectiveRules.at_location?(climb, 1421, place),
               "#{quest}: the climbing step is done at #{inspect(place)}, below the deck"
      end

      assert Enum.any?(reached, over_deck?),
             "#{quest}: no target over the deck is reached; the highest is at #{inspect(Enum.max_by(reached, fn {_, y, _} -> y end))}"
    end
  end

  test "each wall has its own quest's cache on top, and only that" do
    assert [{1430.0, _, -991.0}] = places(38_593)
    assert [{1400.0, _, -2076.0}] = places(39_970)
    refute Enum.any?(BezgelorWorld.DesignedSpawns.for_world(1421), &(&1.creature_id in [38_593, 39_970]))
  end

  # Every target a player gets to: from a target they fall onto the platform under it, up to 8.3 m lower.
  defp climb([], _targets, seen), do: seen

  defp climb([{x, y, z} | rest], targets, seen) do
    next = for t <- targets, t not in seen, distance(t, {x, y - 8.3, z}) <= @reach, do: t
    climb(rest ++ next, targets, Enum.into(next, seen))
  end

  defp places(creature_id) do
    file = Path.join(:code.priv_dir(:bezgelor_data), "data/creature_spawns_jabbithole.json")

    for zone <- file |> File.read!() |> Jason.decode!() |> Map.fetch!("zone_spawns"),
        zone["world_id"] == 1421,
        spawn <- zone["creature_spawns"] ++ zone["object_spawns"],
        spawn["creature_id"] == creature_id,
        do: List.to_tuple(spawn["position"])
  end

  defp player(zone, quest, faction, position) do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})

    {id,
     enter(zone, connection(), id: id, position: position, health: 100_000, character: [level: 31, faction_id: faction])}
  end

  defp objectives(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest]).objectives

  defp position({world, instance}, guid),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance))).entities[guid].position

  defp distance({x, y, z}, {a, b, c}), do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2)
end
