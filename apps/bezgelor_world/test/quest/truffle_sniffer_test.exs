defmodule BezgelorWorld.Quest.TruffleSnifferTest do
  @moduledoc """
  Player report 2869 (level 27 Engineer, Exile, Whitevale): "Truffle Sniffer" (5064), accepted, its
  "Protect $(creature=19936) as he digs for truffles near Snowfade Grounds" (7237) at 0/1 — "no enemy
  waves spawn during the protect step; the truffles simply lie there".

  The quest and its units (client tables): 7237, an ActivateEntity (5) with the reward-pane TargetGroup
  5951 (the walker, 20357 "Whitevale - 1 - Pathing Mr. Wiggles Q5064 - Personal Phase"), and 7238, a
  VirtualCollect (32) of 6 of virtual item 426 (the Tundra Truffles 20356). The Creature2 rows that name
  the quest are 20357 (the walker), 20356 (the truffles) and 20914 (the "Frost-striped Hunter Pumera -
  Q5064 Q5117", the attackers). The capture has neither 20356, 20357 nor 20914.

  Why the truffles lay there: `tools/designed_spawns/generate.py` tops a collect objective up to its
  count on the objective's marker, and 7238 had no captured spawn of 20356, so it placed six of them on
  WorldLocation2 40901, beside a standing copy of the walker 20357 for 7237. Nothing dug them up and
  nothing attacked: they were six units on the marker from the moment the zone loaded, out of the way of
  the walk. The generator now leaves those out for a protect escort's walker and the units its walker
  digs up (as it already did for a watch's own unit); the walker digs a truffle up as it goes.

  The escort is the quest's walker: Creature2 20357, the "Pathing" row whose name the quest's own text
  links (19936, the giver's Mr. Wiggles), walking client Spline2 5502 out of the camp and back round to
  it, 850 m (rule `spline`, `tools/escort_routes/generate.py`). While it walks, the quest's attacker
  20914 is spawned on the walker in small groups and attacks the escorting player; the walker digs up a
  truffle (20356) at points along the route, which only the escorting player can use for 7238.
  The walker arriving completes 7237 as every escort does. Designed values: docs/design/designed-values.md,
  "Escorts and tours".
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 120_000

  @quest 5064
  @protect 7237
  @collect 7238
  @walker 20_357
  @truffle 20_356
  @attacker 20_914

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for {key, value} <- [escort_speed: 20.0, escort_park_ms: 100] do
      Application.put_env(:bezgelor_world, key, value)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end

    {:ok, route} = Escorts.route(@protect)
    start = hd(route.points)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 850_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [51], BezgelorWorld.Scripts.Escorts, %{world_id: 51, slug: {:escorts, 51}}}
        ]
      )

    accept(id)
    {:ok, id: id, zone: zone, route: route, start: start}
  end

  describe "the data" do
    test "5064's protect step is Mr. Wiggles' walk out of the camp and back", %{route: route} do
      assert %{quest_id: @quest, objective_id: @protect, kind: :escort, creature_id: @walker} =
               route

      assert %{quest_id: @quest, index: 0} = route
      # Spline2 5502: a loop from the camp (the captured Mr. Wiggles) round the Snowfade Grounds.
      assert length(route.points) > 100
      assert flat(hd(route.points), List.last(route.points)) < 10.0

      # The Frost-striped Hunter Pumera come at the walker in groups, at points along the walk.
      assert route.attackers == [@attacker]
      assert route.attacker_group >= 1
      assert length(route.attacker_nodes) >= 4

      for {node, position} <- route.attacker_nodes,
          do: assert(is_integer(node) and tuple_size(position) == 3)

      # Six truffles to dig up on the way, and not more, each at a point of the walk.
      assert route.truffle_creature_id == @truffle
      assert length(route.truffles) >= 4 and length(route.truffles) <= 6

      for {node, position} <- route.truffles,
          do: assert(is_integer(node) and tuple_size(position) == 3)
    end

    test "the escort is done when the walker arrives and nothing else counts it" do
      assert Escorts.on_arrival?(@protect)
      assert Escorts.escort?(@protect)
      {:ok, info} = BezgelorWorld.Quest.Info.get(@quest)
      protect = Enum.find(info.objectives, &(&1.id == @protect))
      groups = BezgelorWorld.Quest.Relations.target_groups(@walker)

      refute BezgelorWorld.Quest.ObjectiveRules.matches?(protect, {:kill, @attacker}, groups)
      refute BezgelorWorld.Quest.ObjectiveRules.matches?(protect, {:activate, @walker}, groups)
      refute BezgelorWorld.Quest.ObjectiveRules.location_objective?(protect)

      # The truffles are the collect step's: using one counts 7238, not the protect step.
      assert BezgelorWorld.Quest.ObjectiveRules.matches?(
               Enum.find(info.objectives, &(&1.id == @collect)),
               {:activate, @truffle},
               BezgelorWorld.Quest.Relations.target_groups(@truffle)
             )
    end
  end

  describe "the escort" do
    test "attackers come at the walker, truffles are dug up, and 7237 is done on arrival", ctx do
      %{id: id, zone: zone, route: route, start: start} = ctx
      guid = enter_near(zone, id, start)

      assert eventually(fn -> walkers(zone, start) != [] end, 5_000), "no walker spawned"

      [walker] = walkers(zone, start)

      seen = walk(zone, guid, walker, route, id)

      # While the walker went, the Pumera came at it, in a group, and fought.
      assert seen.attackers != [], "no Frost-striped Hunter Pumera spawned during the escort"
      assert seen.fighting, "the Pumera never attacked"

      # The walker dug truffles up on the way, and the player's use of one counted 7238.
      assert seen.truffles != [], "no truffle was dug up"
      assert collect_progress(id) > 0, "using a dug-up truffle did not count 7238"

      assert eventually(fn -> protect_progress(id) == 1 end, 5_000), "7237 not done on arrival"

      assert script_errors(zone) == []
    end

    test "no truffle and no walker stands in the world before the escort runs", ctx do
      %{zone: zone, start: start} = ctx
      Process.sleep(500)
      assert truffles(zone, start) == []
      assert walkers(zone, start) == []
      assert script_errors(zone) == []
    end

    # Mr. Wiggles' way ends beside its start: who stood in the camp counted as one who had gone ahead to its end, and he
    # walked the whole way alone.
    test "a player who stays in the camp is waited for, and followed on from there", ctx do
      %{id: id, zone: zone, start: start} = ctx
      # (between the way's start and its end, 2.4 m from the receiver)
      guid = enter_near(zone, id, start)
      assert eventually(fn -> walkers(zone, start) != [] end, 5_000), "no walker spawned"
      [walker] = walkers(zone, start)
      Instance.player_moved(zone, guid, List.last(ctx.route.points), nil)

      # At 20 m/s he would be 100 m on his way.
      Process.sleep(5_000)
      waiting = place(zone, walker)
      assert flat(waiting, start) > 20.0 and flat(waiting, start) < 50.0
      Process.sleep(1_500)
      assert flat(place(zone, walker), waiting) < 0.5
      assert protect_progress(id) == 0

      Instance.player_moved(zone, guid, waiting, nil)
      assert eventually(fn -> flat(place(zone, walker), waiting) > 10.0 end, 5_000)
      assert script_errors(zone) == []
    end

    test "a player who runs ahead to the camp from the second half of the way is not waited for",
         ctx do
      %{id: id, zone: zone, route: %{points: points}, start: start} = ctx
      guid = enter_near(zone, id, start)
      assert eventually(fn -> walkers(zone, start) != [] end, 5_000), "no walker spawned"
      [walker] = walkers(zone, start)

      turn = Enum.find(points, &(way_to(points, &1) > 0.6 * way_to(points, List.last(points))))
      assert flat(turn, List.last(points)) > Escorts.fail_range()
      follow_to(zone, guid, walker, turn)

      # (nearer the way's first point than its last, 2 m from it: he has passed that one)
      Instance.player_moved(zone, guid, start, nil)
      assert eventually(fn -> protect_progress(id) == 1 end, 30_000), "he does not come to them"
      assert script_errors(zone) == []
    end

    test "left waiting for good he goes, and he is there again for a player who comes back",
         ctx do
      %{id: id, zone: zone, start: {x, y, z} = start} = ctx
      guid = enter_near(zone, id, start)
      assert eventually(fn -> walkers(zone, start) != [] end, 5_000), "no walker spawned"
      [first] = walkers(zone, start)
      Process.sleep(3_000)
      assert walkers(zone, start) == [first]

      Instance.player_moved(zone, guid, {x + 1_500.0, y, z}, nil)
      assert eventually(fn -> walkers(zone, start) == [] end, 4_000), "he waits for nobody"
      Instance.player_moved(zone, guid, start, nil)
      assert eventually(fn -> walkers(zone, start) != [] end, 4_000), "he does not go again"
      refute walkers(zone, start) == [first]

      assert {:ok, _} = Instance.leave(zone, guid)
      assert eventually(fn -> walkers(zone, start) == [] end, 4_000), "he waits for one who left"
      enter_near(zone, id, start)
      assert eventually(fn -> walkers(zone, start) != [] end, 4_000), "he is not offered again"
      assert protect_progress(id) == 0
      assert script_errors(zone) == []
    end

    # The truffles go when a walk ends: with the walk done and fewer than six found, nothing brought another.
    test "a walk that ended short of six truffles is walked again", ctx do
      %{id: id, zone: zone, route: route, start: start} = ctx
      accept(id, [1, 2])
      guid = enter_near(zone, id, start)

      assert eventually(fn -> walkers(zone, start) != [] end, 5_000), "he does not go again"
      [walker] = walkers(zone, start)

      assert %{entity: %{position: at}} = first_truffle(zone, guid, walker, route)
      dig(zone, guid, at)
      assert eventually(fn -> collect_progress(id) == 3 end, 5_000), "the truffle did not count"
      assert protect_progress(id) == 1
      assert script_errors(zone) == []
    end

    test "with six truffles found and the walk done he does not go again", ctx do
      %{id: id, zone: zone, start: start} = ctx
      accept(id, [1, 6], 2)
      enter_near(zone, id, start)
      Process.sleep(2_500)
      assert walkers(zone, start) == []
      assert script_errors(zone) == []
    end

    test "a dug-up truffle is the escorting player's alone", ctx do
      %{id: id, zone: zone, route: route, start: start} = ctx
      guid = enter_near(zone, id, start)

      assert eventually(fn -> walkers(zone, start) != [] end, 5_000), "no walker spawned"
      [walker] = walkers(zone, start)

      # Read as soon as it is dug up: once used, or when the escort ends, it is gone.
      assert %{spawn_def: spawn_def} = first_truffle(zone, guid, walker, route),
             "no truffle was dug up"

      # The unit is the escorting player's alone (`only_for`; CreatureView.shown_to?/2).
      assert spawn_def.only_for == guid
      refute BezgelorProtocol.CreatureView.shown_to?(%{spawn_def: spawn_def}, guid + 1)

      assert script_errors(zone) == []
    end
  end

  # -- helpers --------------------------------------------------------------------------------

  defp accept(id, objectives \\ [0, 0], state \\ 1),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp protect_progress(id), do: Enum.at(objectives(id) || [0, 0], 0)
  defp collect_progress(id), do: Enum.at(objectives(id) || [0, 0], 1)

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp enter_near(zone, id, {x, y, z}),
    do:
      enter(zone, connection(),
        id: id,
        position: {x + 1.0, y, z},
        character: [level: 23, faction_id: 167, race: 1],
        health: 5_000
      )

  # The units of a creature in the zone. A protect escort's walker, its attackers and its truffles are
  # all spawned by the script; there are no standing copies of them.
  defp walkers(zone, at), do: creatures(zone, @walker, at)
  defp attackers(zone, at), do: creatures(zone, @attacker, at)
  defp truffles(zone, at), do: creatures(zone, @truffle, at)

  defp creatures(zone, creature_id, at, range \\ 400.0),
    do: for(c <- creatures_of(zone, creature_id, at, range), do: c.entity.guid)

  defp place(zone, guid) do
    %{entity: %{position: position}} = Instance.get_creature(zone, guid)
    position
  end

  # Go beside him until he is at `point` of his way.
  defp follow_to(zone, guid, walker, point, left \\ 1_500) do
    at = place(zone, walker)
    Instance.player_moved(zone, guid, at, nil)

    cond do
      flat(at, point) < 3.0 ->
        :ok

      left == 0 ->
        flunk("he never comes to the place")

      true ->
        Process.sleep(40)
        follow_to(zone, guid, walker, point, left - 1)
    end
  end

  # How long the way through `points` is from its start to `point`.
  defp way_to(points, point) do
    before = Enum.take_while(points, &(&1 != point)) ++ [point]
    before |> Enum.zip_reduce(tl(before), 0.0, &(flat(&1, &2) + &3))
  end

  defp fighting?(zone, guid) do
    case Instance.get_creature(zone, guid) do
      %{ai: %{state: state}} -> state == :combat
      _ -> false
    end
  end

  # Walk the route beside the walker, pressing a dug-up truffle when the player has not yet used
  # one, and note what it saw on the way: the attackers, whether one of them fought, the truffles.
  defp walk(
         zone,
         guid,
         walker,
         route,
         id,
         seen \\ %{attackers: [], fighting: false, truffles: []}
       ) do
    last = List.last(route.points)

    case Instance.get_creature(zone, walker) do
      %{entity: %{position: p}} ->
        seen = %{
          seen
          | attackers: Enum.uniq(seen.attackers ++ attackers(zone, p)),
            truffles: Enum.uniq(seen.truffles ++ truffles(zone, p))
        }

        seen = %{
          seen
          | fighting: seen.fighting or Enum.any?(seen.attackers, &fighting?(zone, &1))
        }

        Instance.player_moved(zone, guid, p, nil)
        if collect_progress(id) == 0, do: dig(zone, guid, p)

        case {flat(p, last) <= 1.0, protect_progress(id) == 1} do
          {true, _} ->
            Instance.player_moved(zone, guid, last, nil)
            seen

          {false, true} ->
            seen

          {false, false} ->
            Process.sleep(40)
            walk(zone, guid, walker, route, id, seen)
        end

      _ ->
        Instance.player_moved(zone, guid, last, nil)
        seen
    end
  end

  # Follow the walker, using nothing, until it digs a truffle up: that truffle's state, or nil if
  # the walk ends first.
  defp first_truffle(zone, guid, walker, route) do
    last = List.last(route.points)

    with %{entity: %{position: p}} <- Instance.get_creature(zone, walker),
         [] <- truffles(zone, p) do
      Instance.player_moved(zone, guid, p, nil)

      if flat(p, last) <= 1.0 do
        nil
      else
        Process.sleep(40)
        first_truffle(zone, guid, walker, route)
      end
    else
      [truffle | _] -> Instance.get_creature(zone, truffle)
      _ -> nil
    end
  end

  # Press the nearest truffle the walker has just dug up.
  defp dig(zone, guid, at) do
    case creatures(zone, @truffle, at, 30.0) do
      [truffle | _] ->
        %{entity: %{position: truffle_at}} = Instance.get_creature(zone, truffle)
        Instance.player_moved(zone, guid, truffle_at, nil)
        Instance.activate_unit(zone, guid, truffle, :cast, System.unique_integer([:positive]))
        # The truffle's activateSpellCastTime is 3 s.
        Process.sleep(3_400)
        _ = Instance.info(zone)

      _ ->
        :ok
    end
  end

  defp flat({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))
end
