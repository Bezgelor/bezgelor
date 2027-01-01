defmodule BezgelorWorld.Quest.ThornInOurSideTest do
  @moduledoc """
  Issue 1102: "Thorn in Our Side" (4945, Galeras), "Follow the Exile Field Agent to the Rear Entrance of the
  Overrun Outpost" (QuestObjective 7035, ActivateEntity, TargetGroup 7800): the escort NPC does not move.
  Report 316 stood 21 m from the rear entrance (the objective's marker, WorldLocation2 13693) with 7003
  ("Meet with the Exile Field Agent") done and 7035 at 0/1.

  The escort (`escort_routes.json`): a copy of 52088 (the field agent's personal-phase unit) walks Spline2 4821
  from the captured spawn of 18888 (the agent at his camp) to the rear entrance, 562 m at 3 u/s.

  GitHub #4820: in "Change of Plans" (4950) he stood alive at that entrance and never spoke, though the summary of 4945 has
  him "killed by Dominion defenses" there. He speaks at the camp and as he sets out, dies where his way ends, and lies there
  for who has come that far.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.MemoryStore

  @quest 4945
  @escort 7035
  @walker 52_088
  @agent 18_888
  @agent_at {4909.521, -897.5284, -2342.982}
  # Where report 316 stood, by the rear entrance.
  @reporter_at {4833.6, -855.3, -2632.6}
  # The rear entrance, where his way ends.
  @entrance {4818.633, -850.72, -2617.294}

  setup_all do
    # The script registry is built once here, not inside the first zone load of a test.
    _ = BezgelorWorld.Script.Registry.all()
    :ok
  end

  setup do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for {key, value} <- [escort_speed: 100.0, escort_park_ms: 100] do
      Application.put_env(:bezgelor_world, key, value)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end

    {:ok, route} = Escorts.route(@escort)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 830_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [51], BezgelorWorld.Scripts.Escorts, %{world_id: 51, slug: {:escorts, 51}}}
        ]
      )

    world =
      for id <- [@walker, @agent],
          c <- creatures_of(zone, id, @agent_at, 1_000.0),
          do: c.entity.guid

    # The meeting (7003) is done; the escort is open.
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [1, 0], reset: nil})
    {:ok, id: id, zone: zone, route: route, world: world}
  end

  test "the route: Spline2 4821 from the agent's camp to the rear entrance", %{route: route} do
    assert %{quest_id: @quest, index: 1, kind: :escort, creature_id: @walker, world_id: 51} =
             route

    assert flat(hd(route.points), @agent_at) < 1.0
    assert flat(List.last(route.points), @reporter_at) < 30.0
  end

  test "at the camp: the agent walks to the rear entrance and the escort is done when he arrives",
       %{id: id, zone: zone, route: route, world: world} do
    guid = enter_at(zone, id, @agent_at)

    assert [copy] = eventually(fn -> copies(zone, world, route) end, 3_000)

    # He sets off along the route (and waits 25 m on for a player who stays behind).
    assert eventually(
             fn -> with({:ok, p} <- position(zone, copy), do: flat(p, @agent_at) > 5.0) end,
             3_000
           ),
           "the agent moves off"

    follow(zone, guid, copy, route)

    assert eventually(fn -> objectives(id) == [1, 1] end, 5_000),
           "the escort is done: #{inspect(objectives(id))}"
  end

  test "the player runs on to the rear entrance, where the marker points: the agent still walks there and the escort is done",
       %{id: id, zone: zone, route: route, world: world} do
    guid = enter_at(zone, id, @agent_at)
    assert [copy] = eventually(fn -> copies(zone, world, route) end, 3_000)

    # Report 316's place, 560 m of route ahead of the agent.
    Instance.player_moved(zone, guid, @reporter_at, nil)

    assert eventually(fn -> objectives(id) == [1, 1] end, 15_000),
           "the agent reaches the rear entrance: #{inspect(objectives(id))}, " <>
             "agent at #{inspect(position(zone, copy))}"
  end

  test "a player a little ahead of the agent: he does not stop and wait",
       %{id: id, zone: zone, route: route, world: world} do
    Application.put_env(:bezgelor_world, :escort_speed, 10.0)
    guid = enter_at(zone, id, @agent_at)
    assert [copy] = eventually(fn -> copies(zone, world, route) end, 3_000)

    # 40-60 m along the route ahead of him (beyond the 25 m he waits for a player behind him).
    ahead = Enum.find(route.points, &(flat(&1, @agent_at) > 40.0))
    Instance.player_moved(zone, guid, ahead, nil)
    Process.sleep(2_000)
    {:ok, a} = position(zone, copy)
    Process.sleep(2_000)
    {:ok, b} = position(zone, copy)
    assert flat(a, b) > 5.0, "the agent stands still at #{inspect(a)}"
  end

  test "he calls the player at his camp, and warns of the forest as he sets out",
       %{id: id, zone: zone} do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})
    guid = enter_at(zone, id, @agent_at)
    assert_action(zone, {:say, _, {:text_id, 168_184}}, 3_000)

    [agent | _] = creatures_of(zone, @agent, @agent_at, 5.0)
    Instance.entity_interact(zone, guid, agent.entity.guid)
    assert eventually(fn -> hd(objectives(id)) == 1 end, 3_000)
    assert_action(zone, {:say, _, {:text_id, 168_191}}, 3_000)
  end

  test "he dies where his way ends, and his body lies there for who has come that far, and for nobody else",
       %{id: id, zone: zone, route: route, world: world} do
    # Nobody of his stands at the entrance alive: one unit of the world's own, lying.
    assert [body] = creatures_of(zone, @walker, @entrance, 30.0)
    assert {12, _, 9} = Enum.find(ServerEntityCreate.from_creature(body).stats, &(elem(&1, 0) == 12))

    # (long enough to see him fall)
    Application.put_env(:bezgelor_world, :escort_park_ms, 1_500)
    guid = enter_at(zone, id, @agent_at)
    hidden? = fn -> MapSet.member?(Instance.hidden_units(zone, guid), body.entity.guid) end
    assert hidden?.()

    assert [copy] = eventually(fn -> copies(zone, world, route) end, 3_000)
    follow(zone, guid, copy, route)
    assert eventually(fn -> objectives(id) == [1, 1] end, 5_000)

    assert eventually(
             fn -> match?(%{ai: %{state: :dead}}, Instance.get_creature(zone, copy)) end,
             1_400
           ),
           "the agent falls"

    assert eventually(fn -> not hidden?.() end, 5_000), "his body lies there"
    assert eventually(fn -> Instance.get_creature(zone, copy) == nil end, 3_000)
  end

  # -- helpers --------------------------------------------------------------------------------

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp enter_at(zone, id, {x, y, z}),
    do:
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 15, faction_id: 167, race: 1],
        health: 1_000
      )

  # The walking copies of the agent (every unit of 52088 but the world's own), wherever on the route they are.
  # One question to the zone, a circle round the whole route: one for each of its 107 points took 1.6 to 3.2 s,
  # most of the 3 s the agent has to appear in.
  defp copies(zone, world, route) do
    {centre, range} = circle(route.points)

    case for(
           c <- creatures_of(zone, @walker, centre, range),
           c.entity.guid not in world,
           do: c.entity.guid
         ) do
      [] -> nil
      guids -> guids
    end
  end

  # A circle that holds every point of the route and 60 m round it.
  defp circle(points) do
    [x, y, z] =
      for i <- 0..2 do
        {low, high} = points |> Enum.map(&elem(&1, i)) |> Enum.min_max()
        (low + high) / 2
      end

    furthest =
      for({px, py, pz} <- points, do: :math.sqrt((px - x) ** 2 + (py - y) ** 2 + (pz - z) ** 2))

    {{x, y, z}, Enum.max(furthest) + 60.0}
  end

  defp position(zone, guid) do
    case Instance.get_creature(zone, guid) do
      %{entity: %{position: p}} -> {:ok, p}
      _ -> :error
    end
  end

  # Keep the player beside the copy until it reaches the route's end.
  defp follow(zone, guid, copy, route, tries \\ 200) do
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

  defp flat({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))
end
