defmodule BezgelorWorld.DayOne.SettlerPlanTest do
  @moduledoc """
  What the day-one bot plans for Settler path missions, from the data (`DayOne.SettlerPlan`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.DayOne.SettlerPlan

  @cache 27

  defp mission(id), do: PathData.mission(id)

  defp caches,
    do: Enum.filter(BezgelorData.Store.list(:path_missions), &(&1.pathMissionTypeEnum == @cache))

  defp hub(id), do: PathData.row(:settler_hub, id)
  defp everywhere(_creature), do: true
  defp nowhere(_creature), do: false

  describe "hub plan" do
    test "hub 47 (Northern Wilds): one build of its one improvement, paid in the one node item" do
      assert {:ok, plan} = SettlerPlan.hub_plan(hub(47), 1, &everywhere/1)
      assert plan.group.id == 10
      assert plan.tier == 0
      assert plan.costs == [{14_400, 8}]
      assert plan.contribution == 1
      assert plan.builds == 1
      assert plan.depot == 18_716
      assert plan.node_creatures == %{14_400 => 25_492}
    end

    test "builds are the remaining contribution over what one build gives, rounded up" do
      assert {:ok, %{builds: 4}} = SettlerPlan.hub_plan(hub(46), 4, &everywhere/1)
      assert {:ok, %{builds: 2}} = SettlerPlan.hub_plan(hub(46), 2, &everywhere/1)
    end

    test "of several improvements it takes the cheapest for the contribution" do
      # Hub 46's groups 11, 12, 13 cost 5 each and 2618 costs 8, one contribution each.
      assert {:ok, plan} = SettlerPlan.hub_plan(hub(46), 4, &everywhere/1)
      assert plan.costs == [{14_400, 5}]
      assert plan.group.id in [11, 12, 13]
    end

    test "only a depot that stands in the world counts" do
      assert {:error, :no_depot} = SettlerPlan.hub_plan(hub(47), 1, &nowhere/1)
      assert {:ok, %{group: %{id: 10}}} = SettlerPlan.hub_plan(hub(47), 1, &(&1 == 18_716))
    end

    test "nothing remaining is nothing to plan" do
      assert {:error, :done} = SettlerPlan.hub_plan(hub(47), 0, &everywhere/1)
      assert {:error, :done} = SettlerPlan.hub_plan(hub(47), -3, &everywhere/1)
    end

    test "a hub pays in every resource item that has a node; one that costs an item no node gives is a gap, naming the item" do
      # Hub 21 (Galeras): items 14404 and 14403. The server places nodes for every resource item with a node
      # creature (#859), so both are paid for; before, only the first item had nodes and this was a gap.
      assert {:ok, plan} = SettlerPlan.hub_plan(hub(21), 137, &everywhere/1)
      assert plan.costs == [{14_404, 12}, {14_403, 8}]
      assert plan.node_creatures == %{14_403 => 25_497, 14_404 => 25_500}

      # Hub 62 (Whitevale): item 14410 has no node creature at all (it drops from creatures).
      assert {:error, {:no_resource_nodes, missing}} = SettlerPlan.hub_plan(hub(62), 228, &everywhere/1)
      assert 14_410 in missing
    end

    # A full bar counts for nothing (#3080): planning again after each build must end with the mission done.
    test "the plans fill every bar of a hub, and none is made for a full one" do
      h = hub(21)
      row = mission(334)

      done =
        Enum.reduce_while(1..40, BezgelorWorld.Path.Missions.new(row), fn _, p ->
          room = SettlerPlan.hub_room(h, p)

          case SettlerPlan.hub_plan(h, h.missionCount - p.objective_flags, &everywhere/1, room) do
            {:ok, plan} ->
              avenue = plan.group.settlerAvenueTypeEnum
              assert room.(avenue) > 0

              {:cont,
               BezgelorWorld.Path.Missions.advance(
                 p,
                 row,
                 {:contribute, avenue, plan.contribution}
               )}

            {:error, :done} ->
              {:halt, p}
          end
        end)

      assert done.completed
      assert SettlerPlan.hub_room(hub(47), nil).(1) == :all
    end

    test "the gap is told in words that name the mission and the item" do
      text = SettlerPlan.describe_gap(334, {:no_resource_nodes, [14_403]})
      assert text =~ "path mission 334"
      assert text =~ "server gap"
      assert text =~ "14403"
    end

    test "the Settler hubs the zones' nodes can pay for are the ones with one resource item" do
      hubs =
        for m <- BezgelorData.Store.list(:path_missions),
            m.pathMissionTypeEnum == 19,
            h = hub(m.objectId),
            h.missionCount > 0,
            do: h

      playable = Enum.filter(hubs, &match?({:ok, _}, SettlerPlan.hub_plan(&1, &1.missionCount, fn _ -> true end)))
      refute playable == []

      # A plan always pays in the items the server places nodes for.
      for h <- playable do
        {:ok, plan} = SettlerPlan.hub_plan(h, h.missionCount, fn _ -> true end)
        nodes = BezgelorWorld.Path.Settler.node_items(h)
        assert Enum.all?(plan.costs, fn {item, _} -> item in nodes end)
        assert plan.builds * plan.contribution >= h.missionCount
      end
    end
  end

  describe "civil service plan" do
    alias BezgelorWorld.DayOne.Knowledge

    defp episode_hubs(episode, faction) do
      for h <- PathData.episode_missions(episode, faction), h.pathMissionTypeEnum == 19, do: h.objectId
    end

    # 3066 (Dominion, Grimvault episode 252, world 22): five tasks; the nodes pay for the builds at the
    # depots of tasks 2, 3 and 4 only.
    test "the builds that set the tasks a zone's nodes can pay for" do
      hubs = episode_hubs(252, 166)
      spawns = Knowledge.spawns(22)

      assert {:ok, steps} = SettlerPlan.mayor_plan(mission(3066), 0b00011, spawns, hubs)
      assert steps |> Enum.flat_map(& &1.bits) |> Enum.sort() == [2, 3, 4]

      for step <- steps do
        assert step.tier == 0
        assert step.depot > 0
        assert step.costs != []
        # The step's depot spawn is where the server's rule puts the task.
        assert Enum.all?(step.bits, &(&1 in BezgelorWorld.Path.Settler.mayor_bits(mission(3066), step.position)))
      end
    end

    test "the tasks left are planned now that every hub item has nodes; a gap is told naming the task bits" do
      hubs = episode_hubs(252, 166)

      # With tasks 2, 3 and 4 set, tasks 0 and 1 were a gap while only a hub's first item had nodes (#859).
      assert {:ok, steps} = SettlerPlan.mayor_plan(mission(3066), 0b11100, Knowledge.spawns(22), hubs)
      assert steps |> Enum.flat_map(& &1.bits) |> Enum.sort() == [0, 1]

      assert SettlerPlan.describe_gap(3066, {:uncovered, [0, 1]}) =~ "[0, 1]"
    end

    test "with every task set there is nothing to plan" do
      assert {:error, :done} = SettlerPlan.mayor_plan(mission(3066), 0b11111, Knowledge.spawns(22), [])
    end

    test "without the episode's hubs no node is placed, so nothing is buildable" do
      assert {:error, {:uncovered, [0, 1, 2, 3, 4]}} = SettlerPlan.mayor_plan(mission(3066), 0, Knowledge.spawns(22), [])
    end

    test "the Exile 15-22 civil service missions are planned (their hubs' second item has nodes since #859)" do
      hubs = episode_hubs(57, 167)
      spawns = Knowledge.spawns(51)

      for id <- [2140, 2151, 2158, 2166] do
        assert {:ok, steps} = SettlerPlan.mayor_plan(mission(id), 0, spawns, hubs)
        assert steps |> Enum.flat_map(& &1.bits) |> Enum.sort() == [0, 1, 2, 3, 4, 5]
      end
    end
  end

  describe "project plan" do
    test "PROJECT: Tremor Ridge Marketplace (1980): ten rounds of one unit, at depot 35818" do
      assert {:ok, plan} = SettlerPlan.project_plan(mission(1980), 0, &everywhere/1)
      assert plan.depot == 35_818
      assert plan.resources == [%{index: 0, creatures: [35_819], max: 1}]
      assert plan.per_round == 1
      assert plan.rounds == 10
    end

    test "rounds fall as the count rises, and stacks above one are collected per round" do
      assert {:ok, %{rounds: 4}} = SettlerPlan.project_plan(mission(1980), 6, &everywhere/1)
      # 1912 needs 10 and its resource stacks to 2: five rounds.
      assert {:ok, %{per_round: 2, rounds: 5}} = SettlerPlan.project_plan(mission(1912), 0, &everywhere/1)
      assert {:error, :done} = SettlerPlan.project_plan(mission(1980), 10, &everywhere/1)
    end

    test "a depot that does not stand in the world is no plan" do
      assert {:error, :no_depot} = SettlerPlan.project_plan(mission(1980), 0, &nowhere/1)
    end

    test "the projects of the Exile 15-22 episodes, whose rows name no resource creature, have one by its conditions" do
      for {id, creature} <- %{
            1871 => 34_421,
            1873 => 34_560,
            1874 => 34_569,
            1884 => 34_996,
            1644 => 29_621,
            1881 => 34_886,
            1932 => 35_223
          } do
        assert {:ok, %{resources: [%{creatures: [^creature]}]}} =
                 SettlerPlan.project_plan(mission(id), 0, &everywhere/1)
      end
    end
  end

  describe "public safety quests" do
    test "the quests of the mission not done, and which of them a lone player can take" do
      # 2137 (PUBLIC SAFETY: Tremor Ridge Terror): quest 4985, "[GROUP 2+]".
      assert %{quests: [4985], solo: []} = SettlerPlan.sheriff_quests(mission(2137), fn _ -> false end, &(&1 == 4985))
      assert %{quests: [], solo: []} = SettlerPlan.sheriff_quests(mission(2137), &(&1 == 4985), fn _ -> true end)
      assert %{quests: [4985], solo: [4985]} = SettlerPlan.sheriff_quests(mission(2137), fn _ -> false end, fn _ -> false end)
    end

    test "most public safety quests in the data are group quests (the bot's own test of one)" do
      ids =
        for row <- PathData.rows(:sheriff), i <- 0..7, q = Map.get(row, :"quest2IdSheriff0#{i}", 0), q > 0, uniq: true, do: q

      group = Enum.count(ids, fn q -> BezgelorWorld.Quest.Info.field(BezgelorWorld.DayOne.Knowledge.info(q), :groupSize) >= 2 end)
      assert group > length(ids) / 2
    end

    test "the Exile 15-22 public safety missions are all group quests" do
      for id <- [2137, 2145, 2157, 2165, 2393, 2407, 2413] do
        group? = fn q -> BezgelorWorld.Quest.Info.field(BezgelorWorld.DayOne.Knowledge.info(q), :groupSize) >= 2 end
        assert %{quests: [_ | _], solo: []} = SettlerPlan.sheriff_quests(mission(id), fn _ -> false end, group?)
      end

      assert SettlerPlan.describe_gap(2137, {:group_quests, [4985]}) =~ "group quests"
    end
  end

  describe "cache nodes" do
    test "CACHE: Tremor Ridge (2117) has one node, in world 51" do
      assert [%{index: 0, position: {x, _, z}, radius: r}] = SettlerPlan.unreached_nodes(mission(2117), 0, 51)
      assert_in_delta x, 3159.6, 0.1
      assert_in_delta z, -4201.6, 0.1
      assert r > 1.0
    end

    test "a node whose bit is set is reached, the others are not" do
      # 2129 (CACHE: XAS Datachrons) has six nodes.
      all = SettlerPlan.unreached_nodes(mission(2129), 0, 51)
      assert Enum.map(all, & &1.index) == [0, 1, 2, 3, 4, 5]

      rest = SettlerPlan.unreached_nodes(mission(2129), 0b000101, 51)
      assert Enum.map(rest, & &1.index) == [1, 3, 4, 5]

      assert SettlerPlan.unreached_nodes(mission(2129), 0b111111, 51) == []
    end

    test "nodes of another world are not planned for this one" do
      assert SettlerPlan.unreached_nodes(mission(2117), 0, 22) == []
      assert [%{index: 0}] = SettlerPlan.other_world_nodes(mission(2117), 0, 22)
      assert SettlerPlan.other_world_nodes(mission(2117), 0, 51) == []
    end

    test "every cache in the data has nodes, all in the one world of its episode" do
      for m <- caches() do
        world = PathData.episode(m.pathEpisodeId).worldId
        nodes = SettlerPlan.unreached_nodes(m, 0, world)
        assert nodes != [], "cache #{m.id} has no node in world #{world}"
        assert SettlerPlan.other_world_nodes(m, 0, world) == [], "cache #{m.id} has nodes outside world #{world}"
        assert length(nodes) == BezgelorWorld.Path.Missions.needed_for(m)
      end
    end

    test "the visiting order goes to the nearest node from each stop" do
      nodes = [
        %{index: 0, position: {1000.0, 0.0, 0.0}},
        %{index: 1, position: {10.0, 0.0, 0.0}},
        %{index: 2, position: {500.0, 0.0, 0.0}}
      ]

      assert nodes |> SettlerPlan.visit_order({0.0, 0.0, 0.0}) |> Enum.map(& &1.index) == [1, 2, 0]
      assert nodes |> SettlerPlan.visit_order({2000.0, 0.0, 0.0}) |> Enum.map(& &1.index) == [0, 2, 1]
      assert SettlerPlan.visit_order([], {0.0, 0.0, 0.0}) == []
    end
  end
end
