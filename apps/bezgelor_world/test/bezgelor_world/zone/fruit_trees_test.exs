defmodule BezgelorWorld.Zone.FruitTreesTest do
  @moduledoc """
  "Fruit of the Bloom" (challenge 517, GitHub #982): the Fallen Fruit (33139) comes from a shaken Fruit Tree (34462,
  `BezgelorWorld.Scripts.FruitTrees`). It lay about all the time, and a tree gave nothing.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Scripts.FruitTrees
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @challenge 517
  @tree 34_462
  @fruit 33_139
  # A captured tree, the next is 65 m away.
  @at {2105.58, -930.23, -2546.11}

  setup do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 851_700 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: [{:map, 51, FruitTrees, nil}]
      )

    [tree] = creatures_of(zone, @tree, @at, 5.0)
    {:ok, zone: zone, tree: tree}
  end

  defp join(zone) do
    guid =
      enter(zone, connection(),
        id: 78_000 + System.unique_integer([:positive]),
        position: @at,
        character: [level: 12, faction_id: 167]
      )

    assert activity(zone, {:challenge, guid, :unlock, @challenge, 1}) == :ok
    assert activity(zone, {:challenge, guid, :activate, @challenge, 1}) == :ok
    guid
  end

  defp count(zone, guid),
    do: activity(zone, {:player_challenges, guid}).challenges.active[@challenge].count

  defp fruits(zone), do: creatures_of(zone, @fruit, @at, 14.0)

  defp shake(zone, guid, tree) do
    before = length(fruits(zone))
    press(zone, guid, tree)
    assert eventually(fn -> length(fruits(zone)) == before + FruitTrees.fruits() end, 6_000)
  end

  # The tree's spell asks the client (Spell4Base 22950, castMethod 5: shaking is an interaction of its own); the test
  # answers as the client does, started (3) and done (1).
  defp press(zone, guid, tree) do
    Instance.activate_unit(zone, guid, tree.entity.guid, :cast, 1)
    cast_id = shaking(zone, guid)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
  end

  # The player's newest cast of the tree's spell.
  defp shaking(zone, guid) do
    find = fn ->
      caster =
        :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1))).player_info[guid].caster

      Enum.max(for({id, cast} <- caster.pending, cast.spell4.id == 38_445, do: id), fn -> nil end)
    end

    assert eventually(fn -> find.() != nil end, 6_000), "the tree's spell was not cast"
    find.()
  end

  # A fruit has an activate spell (1817, "Collecting", 1 s, from 3 m), so the client casts it: ClientActivateUnitCast.
  defp take(zone, guid, fruit) do
    Instance.player_moved(zone, guid, fruit.entity.position, nil)
    Instance.activate_unit(zone, guid, fruit.entity.guid, :cast)
  end

  defp use_of(guid, tree), do: {guid, tree.entity.guid}

  test "the challenge counts the fruit, not the tree; the script runs in Celestion's world" do
    assert Challenge.creature_groups(@fruit) != []
    assert Challenge.creature_groups(@tree) == []
    assert {FruitTrees, nil} in BezgelorWorld.Script.Registry.lookup(:map, 51)
  end

  test "no fruit lies about by itself, and there are trees enough for the last tier" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    assert Enum.filter(defs, &(&1.creature_id == @fruit)) == []

    trees = Enum.count(defs, &(&1.creature_id == @tree))
    assert trees == 43
    assert trees * FruitTrees.fruits() > 2 * 25
  end

  test "a shaken tree drops its fruits on the ground beside it, and each counts one", %{
    zone: zone,
    tree: tree
  } do
    guid = join(zone)
    assert fruits(zone) == []

    shake(zone, guid, tree)
    assert count(zone, guid) == 0

    {tx, ty, tz} = tree.entity.position

    for fruit <- fruits(zone) do
      {x, y, z} = fruit.entity.position
      assert_in_delta :math.sqrt((x - tx) ** 2 + (z - tz) ** 2), 7.0, 0.5
      assert abs(y - ty) < 5.0
    end

    for {fruit, n} <- Enum.with_index(fruits(zone), 1) do
      take(zone, guid, fruit)
      assert eventually(fn -> count(zone, guid) == n end, 6_000), "fruit #{n} did not count"

      # Taken: gone from this player's view, and it counts once.
      hidden? = fn -> MapSet.member?(Instance.hidden_units(zone, guid), fruit.entity.guid) end
      assert eventually(hidden?, 3_000)
      take(zone, guid, fruit)
      Process.sleep(1_500)
      assert count(zone, guid) == n
    end
  end

  test "a press without its cast takes none", %{zone: zone, tree: tree} do
    guid = join(zone)
    shake(zone, guid, tree)
    [fruit | _] = fruits(zone)
    Instance.player_moved(zone, guid, fruit.entity.position, nil)
    Instance.loot(zone, guid, {:loot_item, fruit.entity.guid})
    Instance.activate_unit(zone, guid, fruit.entity.guid, :plain, 0)
    _ = Instance.info(zone)
    assert count(zone, guid) == 0
    take(zone, guid, fruit)
    assert eventually(fn -> count(zone, guid) == 1 end, 6_000)
  end

  test "a tree answers a player once until its time is over, and another player meanwhile", %{
    zone: zone,
    tree: tree
  } do
    guid = join(zone)
    other = join(zone)
    shake(zone, guid, tree)

    press(zone, guid, tree)
    Process.sleep(3_000)
    assert length(fruits(zone)) == FruitTrees.fruits()
    refute MapSet.member?(Instance.hidden_units(zone, guid), tree.entity.guid)

    shake(zone, other, tree)

    for one <- [guid, other],
        do: trigger(zone, "FruitTrees", :on_timer, [{:fruit, use_of(one, tree)}, nil])

    assert eventually(fn -> fruits(zone) == [] end, 3_000)

    trigger(zone, "FruitTrees", :on_timer, [{:again, use_of(guid, tree)}, nil])
    shake(zone, guid, tree)

    # The new fruits count as the first ones did.
    [fruit | _] = fruits(zone)
    take(zone, guid, fruit)
    assert eventually(fn -> count(zone, guid) == 1 end, 6_000)
  end

  test "fruit nobody takes goes", %{zone: zone, tree: tree} do
    guid = join(zone)
    shake(zone, guid, tree)
    trigger(zone, "FruitTrees", :on_timer, [{:fruit, use_of(guid, tree)}, nil])
    assert eventually(fn -> fruits(zone) == [] end, 3_000)
  end
end
