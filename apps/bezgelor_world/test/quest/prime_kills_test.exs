defmodule BezgelorWorld.Quest.PrimeKillsTest do
  @moduledoc """
  GitHub #222: "Prime Executioner" (9940) asks to "Kill 20 enemies of Prime difficulty or higher", the client's one
  QuestObjective of type 46 (18972, data 6, count 20). The data is a Creature2Difficulty (6 = Prime), which the client
  compares with the unit's own (1.7.8.16042 0x140550c50, 0x14045ba40); it was read as a creature id, so no kill counted.

  Each kill is made in the real Grimvault, on captured placements of the Defile that stand within 200 m of each other.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, Relations}

  @moduletag timeout: 180_000

  @quest 9940
  @at {4373.0, -982.0, -4026.0}
  # Below, at and above: the Sourhive Overseer (5, Superior), the Sourhive Stinger (6, Prime) and the
  # Dreadsiege Jawbelly (7, Group Fodder, the first of the group ranks).
  @superior 63_350
  @prime 63_351
  @group_fodder 55_014
  # The Dreadsiege Keeper, another group Fodder of the same camp.
  @keeper 55_009

  setup do
    id = 78_200 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    zone = start_zone(world_id: 1061, instance_id: 863_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(), id: id, position: @at, character: [level: 50], health: 900_000)

    {:ok, id: id, zone: zone, guid: guid}
  end

  test "a kill below Prime does not count, one at Prime and one above it do", ctx do
    kill(ctx, @prime)
    assert eventually(fn -> objectives(ctx.id) == [1] end, 3_000), inspect(objectives(ctx.id))

    # (One Sourhive Overseer stands here.) The next kill counts to 2, so this one counted nothing, late or not.
    kill(ctx, @superior)
    assert objectives(ctx.id) == [1]

    kill(ctx, @group_fodder)
    assert eventually(fn -> objectives(ctx.id) == [2] end, 3_000), inspect(objectives(ctx.id))
    refute eventually(fn -> objectives(ctx.id) != [2] end, 500)
  end

  test "twenty kills achieve the contract, and handed in it is completed", ctx do
    victims =
      for creature_id <- [@prime, @group_fodder, @keeper],
          c <- creatures_of(ctx.zone, creature_id, @at, 800.0),
          c.entity.health > 0,
          do: c.entity.guid

    {nineteen, [twentieth | _]} = Enum.split(victims, 19)

    for {victim, n} <- Enum.with_index(nineteen, 1) do
      strike(ctx, victim)
      assert eventually(fn -> objectives(ctx.id) == [n] end, 3_000), "kill #{n} did not count"
    end

    assert %{state: 1} = quest(ctx.id)
    strike(ctx, twentieth)
    assert eventually(fn -> match?(%{state: 2, objectives: [20]}, quest(ctx.id)) end, 3_000)

    # The server's own hand-in, with the rewards: a contract has no receiver but the board, which comes with the
    # contracts themselves.
    assert {:ok, {:finished, @quest, false}} =
             Instance.quest_command(ctx.zone, ctx.guid, {:finish, @quest})

    # Completed, and open again with the next quest day.
    assert eventually(fn -> match?(%{state: 3, reset: %DateTime{}}, quest(ctx.id)) end, 3_000)
  end

  test "the step counts to 20, by Creature2Difficulty alone" do
    {:ok, info} = Info.get(@quest)
    assert [%{type: 46, data: 6, count: 20} = step] = info.objectives
    assert Info.max_progress(step) == 20

    for {creature, difficulty} <- [{@superior, 5}, {@prime, 6}, {@group_fodder, 7}] do
      assert {:ok, %{difficulty_id: ^difficulty}} = Store.get(:creatures, creature)

      assert ObjectiveRules.matches?(step, {:kill, creature}, Relations.target_groups(creature)) ==
               difficulty >= 6
    end
  end

  defp kill(%{zone: zone} = ctx, creature_id) do
    [creature | _] =
      for c <- creatures_of(zone, creature_id, @at, 400.0), c.entity.health > 0, do: c

    strike(ctx, creature.entity.guid)
  end

  defp strike(%{zone: zone, guid: guid}, victim) do
    damage(zone, victim, guid, 100_000_000)
    _ = Instance.info(zone)
  end

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{}
  defp objectives(id), do: quest(id)[:objectives]
end
