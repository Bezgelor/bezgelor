defmodule BezgelorWorld.Quest.BuriedShiniesTest do
  @moduledoc """
  "Buried Shinies! Exploding Mines!" (7149, objective 13216, Malgrave, GitHub #3465): a dig uncovers a treasure to take
  or a Venomtip Lootback to fight (`BezgelorWorld.Scripts.BuriedShinies`), and the mines go off (`Zone.Hazards`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, KillDrops, MemoryStore, ObjectiveRules, Relations}
  alias BezgelorWorld.Scripts.BuriedShinies

  @malgrave 1061
  @quest 7149
  @pile 34_794
  @treasure 34_870
  @lootback 58_268
  @mine 34_807
  @skitter 34_721
  # Beside the pile at (3129.2, -808.5, 4386.5), 7.7 m from the nearest captured mine.
  @at {3128.4, -808.5, 4386.0}
  @field {3126.985, -806.232, 4455.273}

  defp objective do
    {:ok, info} = Info.get(@quest)
    [objective] = info.objectives
    objective
  end

  defp counts?(event, id),
    do: ObjectiveRules.matches?(objective(), {event, id}, Relations.target_groups(id))

  test "the treasure counts, the dig does not, and the Lootback leaves its share as loot" do
    refute counts?(:activate, @pile)
    assert counts?(:activate, @treasure)
    assert counts?(:kill, @lootback)
    assert KillDrops.drops?(objective())
  end

  test "one dig in nine brings the Lootback" do
    assert BuriedShinies.uncovered(fn 9 -> 1 end) == @lootback
    for n <- 2..9, do: assert(BuriedShinies.uncovered(fn 9 -> n end) == @treasure)
  end

  test "what comes up has its end, and the Lootback its burst of sand" do
    pile = %{guid: 7, position: @at, rotation: {1.0, 0.0, 0.0}}
    ms = BuriedShinies.treasure_ms()

    assert [{:spawn, @treasure, @at, _}, {:timer, {:treasure, 7}, ^ms}] =
             BuriedShinies.dig(@treasure, 1, pile, nil)

    # It stands for a second first: a fight at once keeps the client from playing the burst.
    assert [
             {:spawn, @lootback, @at, %{birth: true}},
             {:set_flags, {:spawned, {:lootback, 7}}, %{passive: true}},
             {:timer, {:out, 7}, 1_000, 1},
             {:timer, {:lootback, 7}, _}
           ] = BuriedShinies.dig(@lootback, 1, pile, nil)

    assert [
             {:clear_flags, {:spawned, {:lootback, 7}}, [:passive]},
             {:engage, {:spawned, {:lootback, 7}}, 1}
           ] = BuriedShinies.on_timer({:out, 7}, 1, nil)

    # An untaken treasure is gone before its pile can be back.
    {:ok, row} = BezgelorData.get_creature(@pile)
    {soonest, _} = BezgelorWorld.Zone.Respawn.range(row.difficulty_id)
    assert ms < soonest
  end

  test "the script runs in Malgrave" do
    assert {BuriedShinies, nil} in BezgelorWorld.Script.Registry.lookup(:map, @malgrave)
  end

  test "the Lootback has the abilities its archived page lists" do
    assert Enum.sort(BezgelorData.CreatureAbilities.spell_ids(@lootback)) ==
             [25_870, 25_871, 32_493, 55_859, 55_860, 55_861, 55_862]
  end

  describe "in the Volatile Field" do
    setup do
      id = 71_490 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: @malgrave,
          instance_id: 869_000 + System.unique_integer([:positive]),
          load_timeout: 240_000,
          scripts: [{:map, @malgrave, BuriedShinies, nil}]
        )

      {:ok, id: id, zone: zone}
    end

    defp on_quest(id, progress \\ 0) do
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [progress],
        reset: nil
      })
    end

    defp digger(zone, id, at \\ @at),
      do:
        enter(zone, connection(),
          id: id,
          position: at,
          character: [level: 43],
          health: 5_000_000,
          luck: false
        )

    defp progress(id), do: MemoryStore.dump(id).quests[@quest].objectives |> hd()

    defp living(zone, creature, at \\ @at, range \\ 6.0),
      do: for(c <- creatures_of(zone, creature, at, range), c.ai.state != :dead, do: c)

    test "19 piles and the mines round them", %{zone: zone} do
      assert length(creatures_of(zone, @pile, @field, 200.0)) == 19
      assert length(creatures_of(zone, @mine, @field, 200.0)) == 101
    end

    test "a dug pile goes, and counts nothing; its treasure or its Lootback is there", %{
      id: id,
      zone: zone
    } do
      on_quest(id)
      player = digger(zone, id)
      [pile] = living(zone, @pile)

      Instance.activate_unit(zone, player, pile.entity.guid, :cast, 1)
      assert eventually(fn -> living(zone, @treasure) ++ living(zone, @lootback) != [] end, 6_000)
      assert progress(id) == 0
      assert eventually(fn -> living(zone, @pile) == [] end, 3_000)
    end

    test "taking a treasure counts one, and it is gone", %{id: id, zone: zone} do
      on_quest(id)
      player = digger(zone, id)
      treasure = dig(zone, player, @treasure)

      Instance.activate_unit(zone, player, treasure.entity.guid, :cast, 2)
      assert eventually(fn -> progress(id) == 1 end, 6_000)
      assert eventually(fn -> living(zone, @treasure) == [] end, 3_000)
    end

    test "the treasure that ends the step is gone too", %{id: id, zone: zone} do
      on_quest(id, 9)
      player = digger(zone, id)
      treasure = dig(zone, player, @treasure)

      Instance.activate_unit(zone, player, treasure.entity.guid, :cast, 2)
      assert eventually(fn -> progress(id) == 10 end, 6_000)
      assert eventually(fn -> living(zone, @treasure) == [] end, 3_000)
    end

    test "a treasure nobody takes goes", %{id: id, zone: zone} do
      on_quest(id)
      [pile] = living(zone, @pile)
      dig(zone, digger(zone, id), @treasure)
      trigger(zone, "BuriedShinies", :on_timer, [{:treasure, pile.entity.guid}, nil])
      assert eventually(fn -> living(zone, @treasure) == [] end, 3_000)
    end

    test "a Lootback attacks who dug it up and stays while it fights; one nobody fights goes", %{
      id: id,
      zone: zone
    } do
      on_quest(id)
      player = digger(zone, id)
      [pile] = living(zone, @pile)
      timer = [{:lootback, pile.entity.guid}, nil]
      dig(zone, player, @lootback)
      there = fn -> living(zone, @lootback, @at, 40.0) end
      assert eventually(fn -> match?([%{ai: %{state: :combat}}], there.()) end, 3_000)

      trigger(zone, "BuriedShinies", :on_timer, timer)
      assert [_] = there.()

      Instance.leave(zone, player)

      assert eventually(
               fn ->
                 match?([%{ai: %{state: state}}] when state not in [:combat, :evade], there.())
               end,
               20_000
             )

      trigger(zone, "BuriedShinies", :on_timer, timer)
      assert eventually(fn -> there.() == [] end, 3_000)
    end

    test "a player who is not on the quest digs up nothing", %{id: id, zone: zone} do
      player = digger(zone, id)
      [pile] = living(zone, @pile)
      Instance.activate_unit(zone, player, pile.entity.guid, :cast, 1)
      # (Dug: its spell takes it away.)
      assert eventually(fn -> living(zone, @pile) == [] end, 6_000)
      assert living(zone, @treasure) == [] and living(zone, @lootback) == []
    end

    test "Pallavi and Agni stand together at Infiltrator's Advance", %{zone: zone} do
      [pallavi] = creatures_of(zone, 34_752, {3037.5, -805.9, 4465.5}, 1.0)
      [agni] = creatures_of(zone, 34_754, {3039.5, -806.3, 4467.5}, 1.0)

      for %{entity: %{rotation: {yaw, _, _}}} <- [pallavi, agni],
          do: assert_in_delta(yaw, 1.571, 0.01)
    end

    test "a mine goes off when a player comes within its circle, and is gone", %{
      id: id,
      zone: zone
    } do
      [mine | _] = creatures_of(zone, @mine, @field, 60.0)
      {x, y, z} = mine.entity.position
      conn = connection()
      BezgelorWorld.CreatureViewers.add(mine.entity.guid, conn)

      enter(zone, conn,
        id: id,
        position: {x + 4.0, y, z},
        character: [level: 43],
        health: 5_000_000
      )

      await_spell_start([39_279])

      gone? = fn ->
        not Enum.any?(
          living(zone, @mine, mine.entity.position, 1.0),
          &(&1.entity.guid == mine.entity.guid)
        )
      end

      refute gone?.()
      assert eventually(gone?, 5_000)
    end

    test "a mine that has stunned a creature beside it is gone as soon as any other (GitHub #3709)",
         %{id: id, zone: zone} do
      [mine | _] = creatures_of(zone, @mine, @field, 60.0)
      {x, y, z} = mine.entity.position
      [skitter | _] = creatures_of(zone, @skitter, @field, 200.0)
      beside = {x, y, z + 1.0}

      :ok =
        Instance.update_creature(zone, skitter.entity.guid, fn c ->
          c
          |> put_in([:entity, Access.key!(:position)], beside)
          |> Map.put(:ai, BezgelorCore.AI.new(beside, wander_enabled: false))
        end)

      conn = connection()
      BezgelorWorld.CreatureViewers.add(mine.entity.guid, conn)

      player =
        enter(zone, conn,
          id: id,
          position: {x + 4.0, y, z},
          character: [level: 43],
          health: 5_000_000
        )

      <<cast::little-32, _::binary>> = await_spell_start([39_279])

      stunned? = fn ->
        zone
        |> Instance.get_creature(skitter.entity.guid)
        |> Map.get(:auras, %{})
        |> Map.values()
        |> Enum.any?(&(&1.spell4_id == 39_279))
      end

      assert eventually(stunned?, 3_000), "the blast did not reach the Skitter"
      # The blast's own effects last 0.9 s; its stun lasts 5 s.
      gone? = fn ->
        not Enum.any?(living(zone, @mine, {x, y, z}, 1.0), &(&1.entity.guid == mine.entity.guid))
      end

      assert eventually(gone?, 2_500), "the spent mine still stands there"
      assert stunned?.(), "the stun ended with the mine"
      # Its cast has ended on the client, as when nobody stands beside it.
      assert {:server_spell_finish, <<cast::little-32>>} in packets_so_far(zone, player)
    end

    # The dig with what it uncovers given, in place of the draw.
    defp dig(zone, player, uncovered) do
      [pile] = living(zone, @pile)
      %{position: position, rotation: rotation, guid: guid} = pile.entity
      unit = %{guid: guid, creature_id: @pile, position: position, rotation: rotation}
      :ok = trigger(zone, "BuriedShinies", :dig, [uncovered, player, unit])
      assert eventually(fn -> living(zone, uncovered) != [] end, 3_000)
      hd(living(zone, uncovered))
    end
  end
end
