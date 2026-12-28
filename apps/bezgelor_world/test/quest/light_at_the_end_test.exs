defmodule BezgelorWorld.Quest.LightAtTheEndTest do
  @moduledoc """
  "Light at the End" (7674, Dominion; 8130, Exile), Southern Grimvault: the hidden alcove (GitHub #2548), and the steps
  "Check on Trilius Pates" and "Destroy Trilius Pates" (#3150), which one fight and one death do
  (`ObjectiveRules.fight_steps/0`, `BezgelorWorld.Scripts.FightStep`). "Viral Antibodies" (9006) and its Exile
  twin "Contamination" (8997) have the same two steps.
  """
  use BezgelorWorld.ScriptCase, async: false

  defmodule Stage do
    @moduledoc false
    use BezgelorWorld.Script

    # The unit, level 46 as in the client's rows, stands at the middle and stays there, so a distance is the player's.
    @impl true
    def on_load(ctx),
      do: [
        {:spawn, args(ctx), {0.0, 0.0, 0.0}, %{tag: :unit, level: 46}},
        {:set_flags, {:spawned, :unit}, %{stationary: true}}
      ]
  end

  defmodule Diver do
    @moduledoc false
    use BezgelorWorld.Script

    # Divide and Conquer: he goes under, and three Spawnlings come up.
    @impl true
    def on_load(ctx),
      do: {[{:spawn, args(ctx), {0.0, 0.0, 0.0}, %{tag: :unit}}, {:timer, :cast, 200}], nil}

    @impl true
    def on_timer(:cast, _data, _ctx), do: [{:cast, {:spawned, :unit}, 57_345, :self}]
  end

  defmodule Killer do
    @moduledoc false
    use BezgelorWorld.Script

    # The unit kills whoever comes into the zone.
    @impl true
    def on_load(ctx), do: {[{:spawn, args(ctx), {0.0, 0.0, 0.0}, %{tag: :unit}}], nil}

    @impl true
    def on_add_to_map(%{type: :player, guid: guid}, _ctx), do: [{:timer, {:kill, guid}, 200}]
    def on_add_to_map(_entity, _ctx), do: :ok

    @impl true
    def on_timer({:kill, guid}, _data, ctx),
      do: [{:hurt, guid, 100_000_000, hd(BezgelorWorld.Script.Context.spawned(ctx, :unit))}]
  end

  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Scripts.FightStep
  alias BezgelorWorld.Zone.PlayerQuests

  @grimvault 1061
  @trilius 39_407
  @moris 49_825
  @furlo 54_406
  @lucy 53_200
  @artillery_bot 42_814
  @kills [
    {7674, @trilius, [1, 0, 0]},
    {8130, @moris, [1, 0, 0]},
    {9006, @furlo, [1, 1, 0, 0]},
    {8997, @lucy, [1, 1, 0, 0]}
  ]

  # WorldLocation2 44522 and 39780, the caves' mouths 31567 and 39350, and where reports 3581 and 3582 were filed.
  @alcove {1837.6, -871.4, 451.2}
  @exile_alcove {1430.5, -910.6, -66.7}
  @mouth {2221.5, -927.8, 454.7}
  @exile_mouth {1378.0, -966.8, 330.7}
  @report_3581 {1842.0, -868.2, 449.6}
  @report_3582 {2198.3, -927.6, 436.7}

  defp player(quest, objectives) do
    %{
      character: %{id: nil, level: 46},
      quests: QuestLog.new([%{id: quest, state: 1, objectives: objectives}]),
      guid: 1
    }
  end

  defp quest(player, id), do: Enum.find(QuestLog.active(player.quests), &(&1.id == id))

  defp after_move(quest, position) do
    {player, _out} = PlayerQuests.moved(player(quest, [0, 0, 0]), @grimvault, position)
    quest(player, quest).objectives
  end

  describe "the hidden alcove" do
    test "is entered on its edge, at the end of the climb" do
      for {quest, place} <- [{7674, @alcove}, {7674, @report_3581}, {8130, @exile_alcove}],
          do: assert(after_move(quest, place) == [1, 0, 0], "#{quest} #{inspect(place)}")
    end

    test "is entered beside the unit inside, by a player who was in it already" do
      for {quest, location} <- [{7674, 31_574}, {8130, 39_783}] do
        {:ok, l} = BezgelorData.Store.get_world_location(location)
        assert after_move(quest, {l.position0, l.position1, l.position2}) == [1, 0, 0], "#{quest}"
      end
    end

    test "is not the cave's mouth, on the way in or out" do
      for {quest, place} <- [{7674, @mouth}, {7674, @report_3582}, {8130, @exile_mouth}],
          do: assert(after_move(quest, place) == [0, 0, 0], "#{quest} #{inspect(place)}")
    end
  end

  describe "one death" do
    test "the steps are those of the client's tables, and no others" do
      assert ObjectiveRules.fight_steps() == %{
               @trilius => %{quest: 7674, open: 14_423, kill: 14_424},
               @moris => %{quest: 8130, open: 14_748, kill: 14_749},
               @furlo => %{quest: 9006, open: 16_568, kill: 16_569},
               @lucy => %{quest: 8997, open: 16_403, kill: 16_404}
             }
    end

    test "does the kill for a player who has checked on him" do
      for {quest, unit, before} <- @kills do
        checked = List.replace_at(before, length(before) - 2, 1)
        {player, _out} = PlayerQuests.creature_killed(player(quest, checked), unit)
        assert %{state: 2} = quest(player, quest)
      end
    end

    test "does both steps for one who has not, as a member of the group may not have" do
      for {quest, unit, before} <- @kills do
        {player, _out} = PlayerQuests.creature_killed(player(quest, before), unit)
        done = List.duplicate(1, length(before))
        assert %{state: 2, objectives: ^done} = quest(player, quest)
      end
    end

    test "does nothing before the alcove is entered" do
      {player, _out} = PlayerQuests.creature_killed(player(7674, [0, 0, 0]), @trilius)
      assert %{state: 1, objectives: [0, 0, 0]} = quest(player, 7674)
    end
  end

  describe "the fight" do
    setup do
      id = 83_000 + 10 * System.unique_integer([:positive])
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          scripts: [{:map, :all, Stage, @trilius}, {:creature, [@trilius], FightStep, nil}]
        )

      {:ok, id: id, zone: zone}
    end

    test "does the first step at once for whoever hits him, from afar too, with his line", %{
      id: id,
      zone: zone
    } do
      guid = holder(zone, id, {25.0, 0.0, 0.0})
      damage(zone, unit(zone, @trilius), guid, 1)

      assert eventually(fn -> objectives(id) == [1, 1, 0] end, 400), inspect(objectives(id))
      assert_action(zone, {:say, :self, {:text_id, 368_838}})
      assert script_errors(zone) == []
    end

    test "does it for another player only near him", %{id: id, zone: zone} do
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)

      fighter =
        enter(zone, connection(),
          id: other,
          position: {5.0, 0.0, 0.0},
          health: 1_000_000,
          character: [level: 46, faction_id: 166]
        )

      guid = holder(zone, id, {30.0, 0.0, 0.0})

      damage(zone, unit(zone, @trilius), fighter, 1)
      assert_action(zone, {:say, :self, {:text_id, 368_838}})
      Process.sleep(600)
      assert objectives(id) == [1, 0, 0]

      Instance.player_moved(zone, guid, {6.0, 0.0, 0.0}, nil)
      assert eventually(fn -> objectives(id) == [1, 1, 0] end, 3_000), inspect(objectives(id))
      assert script_errors(zone) == []
    end

    test "a first blow that kills does both steps", %{id: id, zone: zone} do
      guid = holder(zone, id, {25.0, 0.0, 0.0})
      damage(zone, unit(zone, @trilius), guid, 10_000_000)
      assert eventually(fn -> objectives(id) == [1, 1, 1] end, 3_000), inspect(objectives(id))
      assert {2, [1, 1, 1]} == state_and_objectives(id)
      assert script_errors(zone) == []
    end

    test "a hit by the player's bot does the first step for them, from afar", %{
      id: id,
      zone: zone
    } do
      guid = holder(zone, id, {25.0, 0.0, 0.0})

      Instance.cast_spell(zone, guid, %{
        spell4_id: @artillery_bot,
        target_id: guid,
        user_initiated: false
      })

      {world, instance} = zone

      pets = fn ->
        Map.keys(
          :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid][:pets] || %{}
        )
      end

      assert eventually(fn -> match?([_], pets.()) end, 3_000)
      [bot] = pets.()
      assert objectives(id) == [1, 0, 0]

      damage(zone, unit(zone, @trilius), bot, 1)
      assert eventually(fn -> objectives(id) == [1, 1, 0] end, 400), inspect(objectives(id))
      assert script_errors(zone) == []
    end

    test "his death does the second, with his last line", %{id: id, zone: zone} do
      guid = holder(zone, id, {5.0, 0.0, 0.0})
      trilius = unit(zone, @trilius)

      damage(zone, trilius, guid, 1)
      assert eventually(fn -> objectives(id) == [1, 1, 0] end, 3_000), inspect(objectives(id))
      damage(zone, trilius, guid, 10_000_000)
      assert eventually(fn -> objectives(id) == [1, 1, 1] end, 3_000), inspect(objectives(id))
      assert_action(zone, {:say, :self, {:text_id, 368_842}})
      assert script_errors(zone) == []
    end

    test "is not asked for the step again once it is done", %{id: id, zone: zone} do
      guid = holder(zone, id, {5.0, 0.0, 0.0})
      damage(zone, unit(zone, @trilius), guid, 1)
      assert eventually(fn -> objectives(id) == [1, 1, 0] end, 3_000), inspect(objectives(id))
      Process.sleep(1_200)

      assert Enum.count(actions(zone), &match?({_, {:advance_objective, ^guid, 14_423, 1}}, &1)) ==
               1
    end

    test "he goes for a player on the step who comes near, whatever their level, and for nobody else",
         %{id: id} do
      zone =
        start_zone(
          scripts: [{:map, :all, Stage, @trilius}, {:creature, [@trilius], FightStep, nil}]
        )

      idle =
        enter(zone, connection(),
          id: id + 1,
          position: {15.0, 0.0, 0.0},
          health: 1_000_000,
          character: [level: 50, faction_id: 166]
        )

      Instance.player_moved(zone, idle, {8.0, 0.0, 0.0}, nil)
      Process.sleep(1_000)
      refute Enum.any?(actions(zone), &match?({_, {:engage, _, _}}, &1))

      guid = holder(zone, id, {15.0, 0.0, 0.0}, level: 50)
      Instance.player_moved(zone, guid, {8.0, 0.0, 0.0}, nil)
      # (the list form: it leaves out who is stealthed, still loading or immune to aggro)
      assert_action(zone, {:engage, :self, [^guid]})
      assert eventually(fn -> objectives(id) == [1, 1, 0] end, 3_000), inspect(objectives(id))
      assert script_errors(zone) == []
    end

    test "coming near him is not enough while he does not fight", %{id: id, zone: zone} do
      holder(zone, id, {5.0, 0.0, 0.0}, faction_id: 978)
      Process.sleep(1_500)
      assert objectives(id) == [1, 0, 0]
    end
  end

  test "Divide and Conquer still brings the three Spawnlings, with the script on him" do
    zone =
      start_zone(
        scripts: [{:map, :all, Diver, @trilius}, {:creature, [@trilius], FightStep, nil}]
      )

    enter(zone, connection(), position: {80.0, 0.0, 0.0})
    there = fn -> length(creatures_of(zone, 53_325, {0.0, 0.0, 0.0}, 40.0)) end
    assert eventually(fn -> there.() == 3 end, 10_000), "#{there.()}"

    # He is held to the end of the cast, 13.5 s after its start, which was a few seconds ago.
    held = Instance.get_creature(zone, unit(zone, @trilius))[:casting_until]
    assert held - System.monotonic_time(:millisecond) > 6_000

    # The cast's end lets him act again, and its last phase does not hold him once more.
    holds = fn -> for {_, {:hold, :self, ms}} <- actions(zone), do: ms end
    assert eventually(fn -> 0 in holds.() end, 13_000), inspect(holds.())
    Process.sleep(500)
    assert Enum.filter(holds.(), &(&1 > 0)) == [14_000]
    assert %{under?: false} = script_state(zone, "FightStep")
  end

  test "Furlo and Lucy speak over a player they killed, and nobody else does" do
    for {unit, line} <- [{@furlo, 585_141}, {@lucy, 585_140}, {@trilius, nil}] do
      zone =
        start_zone(scripts: [{:map, :all, Killer, unit}, {:map, :all, FightStep.Victim, nil}])

      guid = unit(zone, unit)

      victim =
        enter(zone, connection(),
          position: {5.0, 0.0, 0.0},
          character: [level: 46, faction_id: 166]
        )

      assert_action(zone, {:hurt, ^victim, _, ^guid}, 3_000)
      Process.sleep(300)

      said = for {_, {:say, ^guid, {:text_id, id}}} <- actions(zone), do: id
      assert said == List.wrap(line), "#{unit}"
      assert script_errors(zone) == []
    end
  end

  test "the script is bound to the units of the steps" do
    assert List.keymember?(
             BezgelorWorld.Script.Registry.lookup(:map, @grimvault),
             FightStep.Victim,
             0
           )

    for unit <- Map.keys(ObjectiveRules.fight_steps()),
        do:
          assert(
            List.keymember?(BezgelorWorld.Script.Registry.lookup(:creature, unit), FightStep, 0),
            "#{unit}"
          )
  end

  defp holder(zone, id, position, character \\ []) do
    MemoryStore.save_quest(id, %{id: 7674, state: 1, flags: 2, objectives: [1, 0, 0], reset: nil})

    enter(zone, connection(),
      id: id,
      position: position,
      health: 1_000_000,
      character: [level: 46, faction_id: 166] ++ character
    )
  end

  defp unit(zone, creature_id) do
    [%{entity: %{guid: guid}}] = creatures_of(zone, creature_id, {0.0, 0.0, 0.0})
    guid
  end

  defp state_and_objectives(id) do
    %{state: state, objectives: objectives} = id |> MemoryStore.dump() |> get_in([:quests, 7674])
    {state, objectives}
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, 7674]) || %{})[:objectives]
end
