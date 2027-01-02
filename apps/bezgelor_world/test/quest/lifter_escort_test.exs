defmodule BezgelorWorld.Quest.LifterEscortTest do
  @moduledoc """
  GitHub #1283, "Fair Trade" (6588, Ellevar) asks to "Meet the Arcanist and escort the Lifter from
  Stormseeker Village" (10421), but only the Stormseeker Arcanist 31223 set off along Spline2 9065. The Lifter 31320,
  which the quest's hidden row 13428 names ("Escort Lifter"), stood by itself 200 m from the start. It is the
  walker's companion (`escort_routes.json` `companions`): it appears with him, walks behind him and goes with him.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{Escorts, Faction}
  alias BezgelorWorld.Quest.MemoryStore

  @quest 6588
  @escort 10_421
  @arcanist 31_223
  @lifter 31_320

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for {key, value} <- [escort_speed: 200.0, escort_park_ms: 500] do
      Application.put_env(:bezgelor_world, key, value)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end

    {:ok, route} = Escorts.route(@escort)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 840_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [22], BezgelorWorld.Scripts.Escorts, %{world_id: 22, slug: {:escorts, 22}}}
        ]
      )

    world = for c <- creatures_of(zone, @arcanist, hd(route.points), 2_000.0), do: c.entity.guid
    {:ok, id: id, zone: zone, route: route, world: world}
  end

  test "no Lifter stands about by itself", %{zone: zone, route: route} do
    assert creatures_of(zone, @lifter, hd(route.points), 2_000.0) == []
  end

  test "the Lifter sets off behind the Arcanist, and stops where he waits",
       %{zone: zone, route: route} = ctx do
    guid = accept_and_enter(ctx)
    start = hd(route.points)
    assert eventually(fn -> lifters(zone, route) != [] end, 3_000), "no Lifter came"
    assert [lifter] = lifters(zone, route)
    assert [arcanist] = walkers(ctx)

    # The player stays at the start: he goes on until he is out of the wait range, and so does the Lifter.
    assert eventually(
             fn -> flat(position(zone, arcanist), start) > Escorts.wait_range() end,
             5_000
           )

    assert eventually(fn -> together?(zone, arcanist, lifter) end, 2_000)

    assert flat(position(zone, lifter), start) >
             Escorts.wait_range() - 2 * Escorts.companion_gap()

    # The player goes with them to the end: both are there, the step is done, and both leave.
    follow(zone, guid, arcanist, route)
    assert eventually(fn -> objective(ctx) == 1 end, 5_000), "the escort is done"
    assert eventually(fn -> lifters(zone, route) == [] and walkers(ctx) == [] end, 3_000)
  end

  test "the escort is given up: the Lifter goes too, and comes again with the next one",
       %{zone: zone, route: route} = ctx do
    guid = accept_and_enter(ctx)
    assert eventually(fn -> length(lifters(zone, route)) == 1 end, 3_000)
    {x, y, z} = hd(route.points)
    Instance.player_moved(zone, guid, {x, y, z + 400.0}, nil)
    assert eventually(fn -> lifters(zone, route) == [] end, 3_000)
    Instance.player_moved(zone, guid, {x, y, z}, nil)
    assert eventually(fn -> length(lifters(zone, route)) == 1 end, 3_000)
  end

  test "a player cannot attack the Lifter" do
    for side <- [166, 167] do
      refute Faction.units_hostile?(
               %{type: :player, faction: side, reputation: %{}},
               %{type: :creature, faction: 219, creature_id: @lifter}
             )
    end
  end

  defp accept_and_enter(%{id: id, zone: zone, route: route}) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0],
      reset: nil
    })

    {x, y, z} = hd(route.points)

    enter(zone, connection(),
      id: id,
      position: {x + 2.0, y, z},
      character: [level: 8, faction_id: 166, race: 4],
      health: 1_000
    )
  end

  defp objective(%{id: id}),
    do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> hd()

  defp lifters(zone, route),
    do: for(c <- creatures_of(zone, @lifter, hd(route.points), 2_000.0), do: c.entity.guid)

  # The Arcanists that walk escorts: every one but the world's own.
  defp walkers(%{zone: zone, route: route, world: world}) do
    for c <- creatures_of(zone, @arcanist, hd(route.points), 2_000.0),
        c.entity.guid not in world,
        do: c.entity.guid
  end

  defp together?(zone, a, b),
    do: flat(position(zone, a), position(zone, b)) <= Escorts.companion_gap() + 1.0

  defp position(zone, guid) do
    case Instance.get_creature(zone, guid) do
      %{entity: %{position: p}} -> p
      _ -> {0.0, 0.0, 0.0}
    end
  end

  # Keep the player beside the walker until it reaches the route's end.
  defp follow(zone, guid, walker, route, tries \\ 200) do
    last = List.last(route.points)
    at = position(zone, walker)

    if at != {0.0, 0.0, 0.0} and flat(at, last) > 1.0 and tries > 0 do
      Instance.player_moved(zone, guid, at, nil)
      Process.sleep(50)
      follow(zone, guid, walker, route, tries - 1)
    else
      Instance.player_moved(zone, guid, last, nil)
    end
  end

  defp flat({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))
end
