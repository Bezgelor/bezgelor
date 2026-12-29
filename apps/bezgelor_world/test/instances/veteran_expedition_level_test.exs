defmodule BezgelorWorld.Instances.VeteranExpeditionLevelTest do
  @moduledoc """
  An expedition the client queues at level 50 (a MatchingGameMap of its world in a MatchingGameType with
  minLevel 50: the veteran queues 82 and 88) spawns its creatures at level 50 in a veteran run. Evil from the
  Ether and Outpost M-13 had no veteran level, so a veteran run spawned them at the normal level (23 and 14).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Instances
  alias BezgelorWorld.Matching.Data, as: Matching
  alias BezgelorWorld.Zone.InstanceHooks

  defp level_50_worlds,
    do: for(m <- Matching.maps(), m.min_level == 50, into: MapSet.new(), do: m.world_id)

  test "every expedition queued at level 50 spawns its veteran creatures at level 50" do
    worlds = level_50_worlds()

    expeditions =
      for doc <- Instances.all(), doc["kind"] == "expedition", doc["world_id"] in worlds, do: doc

    # Evil from the Ether (3404) and Outpost M-13 (1319) among them.
    assert Enum.any?(expeditions, &(&1["world_id"] == 3404))
    assert Enum.any?(expeditions, &(&1["world_id"] == 1319))

    for doc <- expeditions do
      assert get_in(doc, ["level", "veteran_creature_level"]) == 50, doc["slug"]

      levels =
        for d <- InstanceHooks.spawn_defs(doc, :veteran),
            %{stat_id: 10, value: level} <- d.stat_overrides,
            do: level

      assert 50 in levels, doc["slug"]
    end
  end

  # PRIME (82) and PRIME 0 (88) take characters of level 50 and no others, so their creatures have no other level to be.
  test "the Prime maps of Evil from the Ether and Outpost M-13 admit level 50 alone" do
    prime =
      for m <- Matching.maps(), m.world_id in [1319, 3404], m.game_type_id in [82, 88], do: m

    assert Enum.map(prime, &{&1.id, &1.world_id}) == [
             {80, 1319},
             {106, 3404},
             {116, 1319},
             {130, 3404}
           ]

    for m <- prime do
      assert m.veteran?, "map #{m.id}"
      refute Matching.level_ok?(m, 49), "map #{m.id}"
      assert Matching.level_ok?(m, 50), "map #{m.id}"
      refute Matching.level_ok?(m, 51), "map #{m.id}"
    end
  end

  # The normal queue (game type 78, levels 22 to 50) admits level 50 too: that run stays at level 23.
  test "a level 50 player in Evil from the Ether's normal queue plays the normal run" do
    map = Enum.find(Matching.maps(), &(&1.world_id == 3404 and &1.game_type_id == 78))
    assert Matching.level_ok?(map, 22) and Matching.level_ok?(map, 50)
    assert Matching.difficulty(map) == 0
  end

  test "a veteran Evil from the Ether spawns at level 50, a normal one at 23" do
    doc = Instances.for_world(3404)

    level = fn difficulty ->
      for d <- InstanceHooks.spawn_defs(doc, difficulty),
          %{stat_id: 10, value: l} <- d.stat_overrides,
          uniq: true,
          do: l
    end

    assert 50 in level.(:veteran)
    refute 23 in level.(:veteran)
    assert 23 in level.(:normal)
  end
end
