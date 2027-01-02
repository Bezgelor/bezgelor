defmodule BezgelorWorld.DayOne.ExplorerPlanTest do
  @moduledoc """
  What the day-one bot plans for Explorer path missions, from the data (`DayOne.SettlerPlan` for the node
  missions it shares with the Settler's caches, `DayOne.ExplorerPlan` for the rest).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.DayOne.{ExplorerPlan, SettlerPlan}

  @area 3
  @vista 15

  defp mission(id), do: PathData.mission(id)

  defp of_type(type),
    do: Enum.filter(BezgelorData.Store.list(:path_missions), &(&1.pathMissionTypeEnum == type))

  describe "area and vista nodes" do
    test "Vista 703 (Galeras) has one node and Area 846 sixteen, all in world 51" do
      assert [%{index: 0}] = SettlerPlan.unreached_nodes(mission(703), 0, 51)
      assert Enum.map(SettlerPlan.unreached_nodes(mission(846), 0, 51), & &1.index) == Enum.to_list(0..15)
      assert SettlerPlan.other_world_nodes(mission(846), 0, 51) == []
    end

    test "every vista and area in the data has nodes, as many as the server needs bits" do
      for m <- of_type(@vista) ++ of_type(@area) do
        world = PathData.episode(m.pathEpisodeId).worldId
        nodes = SettlerPlan.unreached_nodes(m, 0, world)
        other = SettlerPlan.other_world_nodes(m, 0, world)

        # Mission 1183 is the one area whose PathExplorerArea has no node with a usable place: nothing to
        # walk to (the client counts it as needing 1).
        unless m.id == 1183 do
          assert nodes ++ other != [], "mission #{m.id} has no node"
          assert length(nodes) + length(other) == BezgelorWorld.Path.Missions.needed_for(m)
        end
      end
    end
  end

  describe "doors" do
    @door 12

    test "a door with an entrance is opened by activating it; one with a kill group also by killing" do
      # 788 (door 12): the surface entrance 21134 only.
      assert {:ok, %{activate: [21134], kill: []}} = ExplorerPlan.door_plan(mission(788), fn _ -> true end)

      # 789 (door 13): kill group 7776 (21222) and two surface entrances.
      assert {:ok, %{activate: [57037, 57048], kill: [21222]}} = ExplorerPlan.door_plan(mission(789), fn _ -> true end)

      # Only what has a spawn in the world is planned.
      assert {:ok, %{activate: [], kill: [21222]}} = ExplorerPlan.door_plan(mission(789), &(&1 == 21222))
    end

    test "a door that names no creature, or none with a spawn, is a gap with its reason" do
      # 704 (door 4) and 1339 (door 36): no target group, entrances of creature 0.
      assert {:error, :no_door_creature} = ExplorerPlan.door_plan(mission(704), fn _ -> true end)
      assert {:error, :no_door_creature} = ExplorerPlan.door_plan(mission(1339), fn _ -> true end)
      assert {:error, {:door_no_spawn, [21134]}} = ExplorerPlan.door_plan(mission(788), fn _ -> false end)

      text = ExplorerPlan.describe_gap(704, :no_door_creature)
      assert text =~ "path mission 704"
      assert text =~ "server gap"
    end

    test "the rows the plan reads are the ones the server credits" do
      for m <- of_type(@door) do
        plan = ExplorerPlan.door_plan(m, fn _ -> true end)

        case BezgelorWorld.Path.Explorer.door_creatures(m) do
          [] ->
            assert plan == {:error, :no_door_creature}

          creatures ->
            assert {:ok, %{activate: a, kill: k}} = plan
            assert Enum.sort(a ++ k) == Enum.sort(creatures)
        end
      end
    end
  end

  describe "scavenger hunts" do
    @hunt 13

    defp spawned_in_51 do
      spawns = BezgelorWorld.DayOne.Knowledge.spawns(51)
      fn id -> Enum.any?(Map.get(spawns, id, []), & &1.live) end
    end

    test "816 (kill, kill, dig) is played in order: start, two unit clues, a search" do
      assert {:ok, %{start: 21529, clues: [a, b, d]}} = ExplorerPlan.hunt_plan(mission(816), 0, 51, spawned_in_51())
      assert %{index: 0, kind: :kill, creatures: [_ | _]} = a
      assert %{index: 1, kind: :kill} = b
      assert %{index: 2, kind: :dig, clue: clue, site: %{radius: r}} = d
      assert is_integer(clue) and r >= 20.0
    end

    test "a clue whose bit is set is not planned again" do
      assert {:ok, %{clues: [%{index: 2, kind: :dig}]}} = ExplorerPlan.hunt_plan(mission(816), 0b011, 51, spawned_in_51())
      assert {:ok, %{clues: []}} = ExplorerPlan.hunt_plan(mission(816), 0b111, 51, spawned_in_51())
    end

    test "an activate clue that names no creature is a gap: the server solves a clue only by a creature" do
      # 796 clue 0: an ActivateCreature clue with creature 0 and target group 0 (a place and a radius), whose chest
      # stands nowhere.
      assert {:error, {:clue_no_creature, 0, :activate}} = ExplorerPlan.hunt_plan(mission(796), 0, 51, spawned_in_51())

      text = ExplorerPlan.describe_gap(796, {:clue_no_creature, 0, :activate})
      assert text =~ "path mission 796"
      assert text =~ "server gap"
      assert text =~ "no creature"
    end

    test "a clue whose row leaves its unit out is used at the unit made for it" do
      assert {:ok, %{clues: [%{index: 0, kind: :activate, creatures: [21180]} | _]}} =
               ExplorerPlan.hunt_plan(mission(787), 0, 51, spawned_in_51())

      assert {:ok, %{clues: [_, _, %{index: 2, kind: :activate, creatures: [21530]}]}} =
               ExplorerPlan.hunt_plan(mission(815), 0, 51, spawned_in_51())
    end

    test "a kill clue whose creatures are placed as objects is a gap: no attack reaches them" do
      # 792 clue 2 wants an Ikthian Dissector (21373) killed. No clue of the data is such a gap; `unit?` makes it one.
      only_objects = fn _ -> false end
      assert {:error, {:clue_object, 2, [21373]}} = ExplorerPlan.hunt_plan(mission(792), 0, 51, spawned_in_51(), only_objects)

      text = ExplorerPlan.describe_gap(792, {:clue_object, 2, [21373]})
      assert text =~ "server gap"
      assert text =~ "objects"

      # With a unit among them the kill is planned.
      assert {:ok, %{clues: [_, _, %{kind: :kill, creatures: [21373]}]}} =
               ExplorerPlan.hunt_plan(mission(792), 0, 51, spawned_in_51(), fn id -> id == 21373 end)
    end

    test "the objects of an activate clue are used: snow mounds (792), lockboxes and ammo crates (879)" do
      unit? = fn id -> id not in [21211, 23135, 23137] end

      assert {:ok, %{clues: [%{kind: :activate, creatures: [21211]} | _]}} =
               ExplorerPlan.hunt_plan(mission(792), 0, 51, spawned_in_51(), unit?)

      assert {:ok, %{clues: [%{kind: :activate, creatures: [23135]}, %{kind: :activate, creatures: [23137]}, %{kind: :kill}]}} =
               ExplorerPlan.hunt_plan(mission(879), 0, 51, spawned_in_51(), unit?)
    end

    test "a start creature with no spawn is a gap" do
      # 831: start creature 21917 has no spawn in world 51.
      assert {:error, {:start_no_spawn, 21917}} = ExplorerPlan.hunt_plan(mission(831), 0, 51, spawned_in_51())
      assert ExplorerPlan.describe_gap(831, {:start_no_spawn, 21917}) =~ "server gap"
    end

    test "a dig clue in another world is a gap" do
      assert {:error, {:clue_other_world, _, world}} = ExplorerPlan.hunt_plan(mission(816), 0b011, 22, fn _ -> true end)
      assert world == 51
    end

    test "how many hunts of the data can be played in their world, and why the others cannot" do
      results =
        for m <- of_type(@hunt) do
          world = PathData.episode(m.pathEpisodeId).worldId
          spawns = BezgelorWorld.DayOne.Knowledge.spawns(world)
          live = fn id -> Enum.filter(Map.get(spawns, id, []), & &1.live) end
          ExplorerPlan.hunt_plan(m, 0, world, &(live.(&1) != []), fn id -> Enum.any?(live.(id), &(&1.entity_type == 0)) end)
        end

      # docs/design/explorer-hunts-doors-and-checklists.md counts them.
      assert Enum.count(results, &match?({:ok, _}, &1)) == 43
      refute Enum.any?(results, &match?({:error, {:clue_object, _, _}}, &1))

      for {:error, reason} <- results do
        assert is_binary(ExplorerPlan.describe_gap(1, reason))
      end
    end
  end

  describe "cartography" do
    @explore_zone 16

    # Where a player can stand in the mission's world: its spawns, as the bot gives them.
    defp spots(mission), do: ExplorerPlan.spots(PathData.episode(mission.pathEpisodeId).worldId)

    test "1254 (Northern Wilds): each planned spot reveals its hex group of MapZone 1 on the server" do
      row = mission(1254)
      groups = BezgelorData.Lore.hex_groups(1)

      assert {:ok, %{map: 1, visits: visits, unplaced: unplaced}} =
               ExplorerPlan.cartography_plan(row, MapSet.new(), spots(row))

      assert length(visits) + length(unplaced) == map_size(groups)
      assert visits != []

      for %{group: group, position: position} <- visits do
        {_, fresh} = BezgelorWorld.Lore.ZoneMap.explore(%{}, 1, position)
        assert group in fresh, "standing at #{inspect(position)} does not reveal group #{group}"
      end
    end

    test "a revealed group is not planned again; a fully revealed map plans nothing" do
      row = mission(1254)
      all = BezgelorData.Lore.hex_groups(1) |> Map.keys() |> MapSet.new()
      [first | _] = Enum.sort(all)

      assert {:ok, %{visits: visits, unplaced: unplaced}} =
               ExplorerPlan.cartography_plan(row, MapSet.new([first]), spots(row))

      refute first in (Enum.map(visits, & &1.group) ++ unplaced)

      assert {:ok, %{visits: [], unplaced: []}} =
               ExplorerPlan.cartography_plan(row, all, spots(row))
    end

    test "1674: group 894 of MapZone 27 has no spawn within a hex; its point is on its hex nearest a spawn" do
      row = mission(1674)
      assert {:ok, %{map: 27, visits: visits, unplaced: []}} =
               ExplorerPlan.cartography_plan(row, MapSet.new(), spots(row))

      assert %{position: position} = Enum.find(visits, &(&1.group == 894))

      {_, fresh} = BezgelorWorld.Lore.ZoneMap.explore(%{}, 27, position)
      assert 894 in fresh
    end

    test "a hex's centre is in that hex" do
      for hex <- [{0, 0}, {668, 537}, {665, 538}, {760, 482}, {785, 501}, {1023, 1024}] do
        {x, z} = ExplorerPlan.hex_centre(hex)
        assert BezgelorData.Lore.hex_of({x, 0.0, z}) == hex
      end
    end

    test "2414 (Halon Ring) is a gap: its map, MapZone 48, has no hex groups" do
      row = mission(2414)
      assert {:error, {:no_hex_groups, 48}} =
               ExplorerPlan.cartography_plan(row, MapSet.new(), spots(row))

      text = ExplorerPlan.describe_gap(2414, {:no_hex_groups, 48})
      assert text =~ "server gap"
      assert text =~ "MapZone 48"
    end

    test "every other cartography mission of the data has a map with hex groups and spots that reveal some" do
      results =
        for m <- of_type(@explore_zone),
            do: {m.id, ExplorerPlan.cartography_plan(m, MapSet.new(), spots(m))}

      assert [{2414, {:error, {:no_hex_groups, 48}}}] =
               Enum.filter(results, &match?({_, {:error, _}}, &1))

      for {id, {:ok, plan}} <- results do
        assert plan.visits != [],
               "mission #{id}: no spawn of its world stands near any hex group of map #{plan.map}"
      end
    end
  end

  describe "power maps" do
    test "a power map is a gap, worded with the numbers of its row" do
      assert {:error, :power_map} = ExplorerPlan.power_map_plan(mission(1097))
      text = ExplorerPlan.describe_gap(1097, :power_map)
      assert text =~ "bot gap"
      assert text =~ "collect 5"
      assert ExplorerPlan.describe_gap(1363, :power_map) =~ "server gap"
    end
  end

  describe "activate checklists" do
    test "a checklist that wants more units than there are spawns says why it may not finish" do
      assert ExplorerPlan.checklist_hint(mission(3205), 4) =~ "needs 6 units and the world has 4 spawn(s)"
      assert ExplorerPlan.checklist_hint(mission(3205), 6) == nil
    end
  end
end
