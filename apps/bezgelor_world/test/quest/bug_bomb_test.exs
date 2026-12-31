defmodule BezgelorWorld.Quest.BugBombTest do
  @moduledoc """
  "If It Doesn't Spoil, Nuke It" (Exile 9211, Dominion 9174, The Defile; GitHub #3878, #1206): "Use the bug bomb to
  destroy Honey Pods". The quest's ability is Spell4 61266, a circle on the ground. Its damage row 149035 is three times
  its target's maximum health and is for the Honey Pod 54765 alone (target prerequisite 26591, IsCreature); row 159437 takes a
  hundredth from the Sourhive's own creatures (26596, TargetGroup 8537). Nobody else takes anything.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.Creatures

  @bug_bomb 61_266
  @honey_pod 54_765
  @sourhive 54_943
  # A guard of the Dominion's, the world boss Gargantua, and the Dreadwatcher.
  @bystanders [{65_540, 170}, {56_829, 978}, {55_019, 978}]
  @point {4348.0, -961.0, -3969.0}

  defp player(quests) do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for quest <- quests,
        do:
          MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0], reset: nil})

    id
  end

  defp in_zone(id, faction) do
    {world_id, 1} = zone = start_zone()
    {x, y, z} = @point

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 10.0, y, z},
        character: [level: 50, faction_id: faction]
      )

    # Enough to outlive the test: who is hit fights back, and heals on its way home once the player is dead.
    :ok =
      Instance.update_entity(zone, guid, fn entity ->
        # (no Multi-Hit either, BaseMultiHitChance 154: its second hit would come on top of the hundredth)
        Map.merge(entity, %{health: 2_000_000, max_health: 2_000_000, properties: %{154 => 0.0}})
      end)

    collect_packets(200)
    {zone, world_id, guid}
  end

  defp bomb(zone, guid, cast_id, point \\ @point) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @bug_bomb,
      target_id: 0,
      client_cast_id: cast_id,
      ground_position: point
    })
  end

  defp beside(world_id, creature_id, dx, faction) do
    {x, y, z} = @point

    spawn_creature(world_id, {x + dx, y, z},
      creature_id: creature_id,
      faction: faction,
      health: 10_000,
      level: 50
    )
  end

  defp dead?(zone, guid) do
    creature = Instance.get_creature(zone, guid)
    match?(%{entity: %{health: 0}}, creature) or not is_map(creature)
  end

  defp health(zone, guid), do: Instance.get_creature(zone, guid).entity.health

  defp progress(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]))[:objectives]

  for {quest, faction} <- [{9211, 167}, {9174, 166}] do
    test "#{quest}: each bomb destroys the pod it lands on and counts it" do
      id = player([unquote(quest)])
      {zone, world_id, guid} = in_zone(id, unquote(faction))
      {x, y, z} = @point

      first = beside(world_id, @honey_pod, 1.0, 218)
      bomb(zone, guid, 1)

      assert eventually(
               fn -> dead?(zone, first) and progress(id, unquote(quest)) == [1] end,
               6_000
             )

      second = beside(world_id, @honey_pod, 8.0, 218)
      # (the ability's cooldown is 5 s)
      Process.sleep(5_200)
      bomb(zone, guid, 2, {x + 8.0, y, z})

      assert eventually(
               fn -> dead?(zone, second) and progress(id, unquote(quest)) == [2] end,
               6_000
             )
    end
  end

  test "a guard, a world boss and the Dreadwatcher in the blast keep their health; a Sourhive creature loses a hundredth" do
    id = player([9211])
    {zone, world_id, guid} = in_zone(id, 167)

    pod = beside(world_id, @honey_pod, 1.0, 218)
    hive = beside(world_id, @sourhive, -2.0, 1276)

    others =
      for {{creature_id, faction}, dx} <- Enum.zip(@bystanders, [-1.0, 0.0, 2.0]),
          do: beside(world_id, creature_id, dx, faction)

    bomb(zone, guid, 1)

    assert eventually(fn -> dead?(zone, pod) end, 6_000)
    Process.sleep(1_000)

    assert Enum.map(others, &health(zone, &1)) == [10_000, 10_000, 10_000]
    # (a hundredth, by a roll of 95 to 102 %)
    assert health(zone, hive) in 9_890..9_910
  end

  test "without the quest the ability is not cast" do
    id = player([])
    {zone, world_id, guid} = in_zone(id, 167)
    pod = beside(world_id, @honey_pod, 1.0, 218)

    bomb(zone, guid, 1)
    Process.sleep(2_500)
    assert health(zone, pod) == 10_000
  end

  test "a prerequisite that names creatures holds for them alone" do
    # 26591: the Honey Pod. 26602: anybody but three kinds of asteroid (Astrovoid Adventure).
    assert Prerequisite.names_creatures?(26_591)
    assert Prerequisite.met_by_creature?(26_591, %{creature_id: @honey_pod}, %{})
    refute Prerequisite.met_by_creature?(26_591, %{creature_id: 56_829}, %{})
    refute Prerequisite.met_by_creature?(26_591, %{type: :player}, %{})

    assert Prerequisite.names_creatures?(26_602)
    refute Prerequisite.met_by_creature?(26_602, %{creature_id: 27_445}, %{})
    assert Prerequisite.met_by_creature?(26_602, %{type: :player}, %{})
    # Everybody else who asks for such a prerequisite is answered as before.
    refute Prerequisite.handled?(26_602)
  end

  test "the Dreadwatcher stands for the Soldier mission that asks for him, and comes back an hour after his death" do
    assert [%{respawn_time_ms: 3_600_000}] =
             for(
               %{creature_id: 55_019} = spawn <- BezgelorWorld.DesignedSpawns.for_world(1061),
               do: spawn
             )

    assert {:ok, %{objectId: 158}} = Store.get_path_mission(3249)
  end

  test "the Dreadwatcher stands as soon as the world is loaded: the hour runs only from his death" do
    spawns =
      for %{creature_id: 55_019} = spawn <- BezgelorWorld.DesignedSpawns.for_world(1061),
          do: spawn

    {1, creatures} = Creatures.load_spawns(Creatures.new(1061), spawns: spawns)
    assert [%{entity: %{creature_id: 55_019, health: health}}] = Map.values(creatures.creatures)
    assert health > 0
  end
end
