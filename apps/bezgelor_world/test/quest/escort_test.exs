defmodule BezgelorWorld.Quest.EscortTest do
  @moduledoc """
  bez-yvb: the escort and tour objectives. "Deciphering the Unknown" (6878) asks to "Escort Calidor
  as he explores the excavation site" (QuestObjective 12598, ActivateEntity with TargetGroup 7579 =
  Calidor Antevian 32509). Until bez-ie6 walking past Calidor credited it, then talking to him did.
  Now a copy of Calidor walks Spline2 9681 (nothing else uses it; it starts on his captured spawn and
  ends in the excavation site, its node events 1-5 each beside one of the five Strange Panels of the
  hidden checklist 12698) and the escort is done when he arrives (`BezgelorWorld.Scripts.Escorts`).

  The world has four Calidors: his captured spawn at the route's start, the designed receivers at the
  hand-ins of 6880 and 6881, 329 and 344 m away (report 35's rule, `designed_spawns.json`), out of view
  of the whole route, and the designed receiver at 6878's own hand-in inside the Recombination Complex
  (WorldLocation2 25375, zone 1696, 103 m below the walk's end; reports 1014, 1235), where the walk does
  not go. All four leave the escorting player's view while the copy walks.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules, Relations}

  @quest 6878
  @escort 12_598
  @calidor 32_509
  # Void Slip, tier 1 (3.5 s).
  @void_slip 58_428
  @calidor_at {-2927.675, -745.4135, -2599.531}
  # 6878's receiver location (WorldLocation2 25375), inside the Recombination Complex.
  @hand_in_6878 {-2943.994, -856.355, -2603.06}
  # The world's Calidors are within this of his captured spawn.
  @world_range 1_000.0

  setup do
    id = 72_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    MemoryStore.reset(id + 1)
    on_exit(fn -> MemoryStore.reset(id) && MemoryStore.reset(id + 1) end)

    for {key, value} <- [escort_speed: 400.0, escort_park_ms: 100] do
      Application.put_env(:bezgelor_world, key, value)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end

    {:ok, route} = Escorts.route(@escort)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 820_000 + System.unique_integer([:positive]),
        scripts: escorts()
      )

    [calidor] = creatures_of(zone, @calidor, @calidor_at, 5.0)
    world = for c <- creatures_of(zone, @calidor, @calidor_at, @world_range), do: c.entity.guid
    {:ok, id: id, zone: zone, route: route, calidor: calidor, world: world}
  end

  defp escorts,
    do: [{:map, [22], BezgelorWorld.Scripts.Escorts, %{world_id: 22, slug: {:escorts, 22}}}]

  describe "the data" do
    test "Calidor's escort is Spline2 9681 from his spawn, with the five panels on the way", %{
      route: route
    } do
      assert %{quest_id: @quest, index: 0, kind: :escort, creature_id: @calidor, world_id: 22} =
               route

      assert length(route.points) == 18
      assert flat(hd(route.points), @calidor_at) < 1.0
      assert route.events |> Map.values() |> Enum.map(& &1.creature_id) |> Enum.uniq() == [32_742]
      assert map_size(route.events) == 5
    end

    test "talking to Calidor, or activating him, no longer counts the escort" do
      {:ok, info} = BezgelorWorld.Quest.Info.get(@quest)
      escort = Enum.find(info.objectives, &(&1.id == @escort))
      groups = Relations.target_groups(@calidor)
      refute ObjectiveRules.matches?(escort, {:interact, @calidor}, groups)
      refute ObjectiveRules.matches?(escort, {:activate, @calidor}, groups)
      refute ObjectiveRules.location_objective?(escort)
    end

    test "the world's other Calidors: the receivers of 6880 and 6881 stand out of view of the route, 6878's inside the complex",
         %{zone: zone, route: route, calidor: calidor} do
      others =
        for c <- creatures_of(zone, @calidor, @calidor_at, @world_range),
            c.entity.guid != calidor.entity.guid,
            do: c.entity.position

      assert length(others) == 3

      # 6878's hand-in (WorldLocation2 25375), inside the complex, below the walk; the escorting player does not
      # see him while the copy walks (the escort hides every world Calidor, "accept, follow, credit").
      {inside, far} = Enum.split_with(others, &(distance(&1, @hand_in_6878) <= 1.0))
      assert length(inside) == 1
      assert distance(hd(inside), List.last(route.points)) > 50.0

      for p <- far,
          point <- route.points,
          do: assert(distance(p, point) > CreatureView.view_range())
    end
  end

  describe "escorting Calidor" do
    setup %{id: id} do
      Application.put_env(:bezgelor_world, :escort_wait_range, 10_000.0)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :escort_wait_range) end)
      accept(id)
      :ok
    end

    test "accept, follow, credit: a copy of Calidor walks the route and the escort is done when he arrives",
         %{id: id, zone: zone, route: route, world: world} do
      guid = enter_near(zone, id, @calidor_at)

      # The copy appears on the route's start; the world's Calidors leave this player's view.
      assert hidden(world) == Enum.sort(world)
      assert [copy] = copies(zone, world, hd(route.points), 1_000.0)
      assert objectives(id) |> hd() == 0

      # The player follows him to the end of the route: the escort, and on the way the hidden
      # checklist of the Strange Panels, are done.
      follow(zone, guid, copy, route)

      assert eventually(fn -> hd(objectives(id)) == 1 end, 5_000),
             "the escort is done: #{inspect(objectives(id))}"

      assert Enum.at(objectives(id), 2) > 0, "a Strange Panel was checked off on the way"

      # He stays a moment, then goes; the world's Calidors come back into view, where he gives his quests.
      assert eventually(fn -> copies(zone, world, hd(route.points), 1_000.0) == [] end, 3_000)
      assert unhidden(world) == Enum.sort(world)
      assert [_] = creatures_of(zone, @calidor, @calidor_at, 5.0)

      # Done: no new escort starts at the start.
      Instance.player_moved(zone, guid, @calidor_at, nil)
      Process.sleep(1_300)
      assert copies(zone, world, hd(route.points), 1_000.0) == []
    end

    # GitHub #1039: to a player in Void Slip's Void an ordinary creature is gone for those seconds.
    test "a player who slips into the Void on the way: he walks on, and the escort counts",
         %{id: id, zone: zone, route: route, world: world} do
      # (slow enough that he is under way for the whole of the Void's 3.5 s)
      length =
        route.points
        |> Enum.zip(tl(route.points))
        |> Enum.map(fn {a, b} -> distance(a, b) end)
        |> Enum.sum()

      Application.put_env(:bezgelor_world, :escort_speed, length / 5.0)

      guid = enter_near(zone, id, @calidor_at, class: 7)
      assert eventually(fn -> copies(zone, world, hd(route.points), 1_000.0) != [] end, 3_000)
      [copy] = copies(zone, world, hd(route.points), 1_000.0)

      Instance.cast_spell(zone, guid, %{
        spell4_id: @void_slip,
        target_id: guid,
        user_initiated: false
      })

      assert eventually(fn -> planes(zone, guid) == {4, 4} end, 2_000), "not in the Void"
      {:ok, from} = position(zone, copy)

      assert eventually(
               fn ->
                 with {:ok, p} <- position(zone, copy) do
                   Instance.player_moved(zone, guid, p, nil)
                   flat(p, from) > 10.0
                 else
                   _ -> false
                 end
               end,
               2_500
             ),
             "he stands still"

      assert planes(zone, guid) == {4, 4}
      follow(zone, guid, copy, route)
      assert eventually(fn -> hd(objectives(id)) == 1 end, 8_000), inspect(objectives(id))
      assert script_errors(zone) == []
    end

    test "two players at once: one Calidor each, each credited",
         %{id: id, zone: zone, route: route, world: world} do
      accept(id + 1)
      first = enter_near(zone, id, @calidor_at)
      second = enter_near(zone, id + 1, @calidor_at)

      assert eventually(
               fn -> length(copies(zone, world, hd(route.points), 1_000.0)) == 2 end,
               3_000
             )

      [a, b] = copies(zone, world, hd(route.points), 1_000.0)
      follow(zone, first, a, route)
      follow(zone, second, b, route)
      assert eventually(fn -> hd(objectives(id)) == 1 and hd(objectives(id + 1)) == 1 end, 5_000)
    end
  end

  describe "the escort resets" do
    setup %{id: id} do
      accept(id)
      :ok
    end

    test "he waits while the player falls behind, then goes on", %{
      id: id,
      zone: zone,
      route: route,
      world: world
    } do
      guid = enter_near(zone, id, @calidor_at)
      assert eventually(fn -> copies(zone, world, hd(route.points), 1_000.0) != [] end, 3_000)

      # The player stays at the start: he walks on until he is 25 m away, and waits there.
      Process.sleep(1_500)
      [copy] = copies(zone, world, hd(route.points), 1_000.0)
      {:ok, waiting} = position(zone, copy)
      assert flat(waiting, @calidor_at) > Escorts.wait_range() - 1.0
      assert flat(waiting, @calidor_at) < 60.0
      Process.sleep(1_000)
      {:ok, still} = position(zone, copy)
      assert flat(still, waiting) < 1.0
      assert hd(objectives(id)) == 0

      # The player catches up: he goes on.
      Instance.player_moved(zone, guid, waiting, nil)

      assert eventually(
               fn -> with({:ok, p} <- position(zone, copy), do: flat(p, waiting) > 5.0) end,
               3_000
             )
    end

    test "the player runs off: he goes, the world's Calidor is back, and the escort can start again",
         %{id: id, zone: zone, route: route, world: world} do
      guid = enter_near(zone, id, @calidor_at)
      assert hidden(world) == Enum.sort(world)
      [first] = copies(zone, world, hd(route.points), 1_000.0)

      {x, y, z} = @calidor_at
      Instance.player_moved(zone, guid, {x + 300.0, y, z}, nil)
      assert eventually(fn -> copies(zone, world, hd(route.points), 1_000.0) == [] end, 3_000)
      assert unhidden(world) == Enum.sort(world)
      assert hd(objectives(id)) == 0

      # Back at the start: a new escort, a new copy.
      Instance.player_moved(zone, guid, @calidor_at, nil)
      assert eventually(fn -> copies(zone, world, hd(route.points), 1_000.0) != [] end, 3_000)
      refute copies(zone, world, hd(route.points), 1_000.0) == [first]
    end

    test "the player logs out mid-escort: he goes", %{
      id: id,
      zone: zone,
      route: route,
      world: world
    } do
      guid = enter_near(zone, id, @calidor_at)
      assert eventually(fn -> copies(zone, world, hd(route.points), 1_000.0) != [] end, 3_000)
      assert {:ok, _} = Instance.leave(zone, guid)
      assert eventually(fn -> copies(zone, world, hd(route.points), 1_000.0) == [] end, 3_000)
      assert [_] = creatures_of(zone, @calidor, @calidor_at, 5.0)
    end

    test "the quest abandoned mid-escort: he goes", %{
      id: id,
      zone: zone,
      route: route,
      world: world
    } do
      guid = enter_near(zone, id, @calidor_at)
      assert eventually(fn -> copies(zone, world, hd(route.points), 1_000.0) != [] end, 3_000)
      Instance.quest_abandon(zone, guid, @quest)
      assert eventually(fn -> copies(zone, world, hd(route.points), 1_000.0) == [] end, 3_000)
    end
  end

  # -- helpers --------------------------------------------------------------------------------

  defp accept(id),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0],
        reset: nil
      })

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp planes({world_id, instance_id}, guid) do
    state = GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)
    BezgelorWorld.Zone.PlayerAuras.planes(state.player_info[guid])
  end

  defp enter_near(zone, id, {x, y, z}, character \\ []),
    do:
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 11, faction_id: 166, race: 3] ++ character,
        health: 1_000
      )

  # The copies of Calidor that walk escorts (every unit of his but the world's own, `world`).
  defp copies(zone, world, at, range) do
    for c <- creatures_of(zone, @calidor, at, range),
        c.entity.guid not in world,
        do: c.entity.guid
  end

  # The world's Calidors this player was told to hide, or to show again, sorted.
  defp hidden(world), do: received(:hide_creature, world)
  defp unhidden(world), do: received(:unhide_creature, world)

  defp received(kind, world) do
    for guid <- Enum.sort(world),
        (receive do
           {:connection_message, {^kind, ^guid}} -> true
         after
           3_000 -> false
         end),
        do: guid
  end

  defp position(zone, guid) do
    case Instance.get_creature(zone, guid) do
      %{entity: %{position: p}} -> {:ok, p}
      _ -> :error
    end
  end

  # Keep the player beside the copy until it reaches the route's end.
  defp follow(zone, guid, copy, route, tries \\ 100) do
    last = List.last(route.points)

    case position(zone, copy) do
      {:ok, p} ->
        Instance.player_moved(zone, guid, p, nil)

        if flat(p, last) > 1.0 and tries > 0 do
          Process.sleep(100)
          follow(zone, guid, copy, route, tries - 1)
        else
          Instance.player_moved(zone, guid, last, nil)
        end

      :error ->
        :ok
    end
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  defp flat({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))
end
