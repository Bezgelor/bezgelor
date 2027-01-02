defmodule BezgelorWorld.Quest.TouringWoodhavenTest do
  @moduledoc """
  "Touring Woodhaven" (9087), its optional step "Join Rogum on a tour" (16462): Rogum's way (client Spline2 17362,
  242 m) ends 3 m from where it begins, so who stands at its start stands at its end too. He takes the whole tour with
  a player who follows him, waits for one who stays behind, and goes when they are gone for good
  (`BezgelorWorld.Scripts.Escorts`; docs/design/designed-values.md, "Escorts and tours").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 120_000

  @quest 9087
  @tour 16_462

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for {key, value} <- [escort_speed: 20.0, escort_park_ms: 100] do
      Application.put_env(:bezgelor_world, key, value)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end

    {:ok, route} = Escorts.route(@tour)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 870_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [51], BezgelorWorld.Scripts.Escorts, %{world_id: 51, slug: {:escorts, 51}}}
        ]
      )

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    # The world's own Rogum stands at the start.
    ctx = %{zone: zone, route: route, start: hd(route.points), world: []}
    {:ok, Map.merge(ctx, %{id: id, world: guides(ctx)})}
  end

  test "the tour ends beside its start", %{route: route, start: start} do
    assert %{quest_id: @quest, index: 0, kind: :escort} = route
    assert flat(start, List.last(route.points)) < Escorts.wait_range()
    assert Enum.any?(route.points, &(flat(start, &1) > Escorts.wait_range()))
  end

  test "from start to finish with a player who follows him", ctx do
    %{id: id, zone: zone, route: route, start: start} = ctx
    guid = enter_near(zone, id, start)
    assert eventually(fn -> guides(ctx) != [] end, 5_000), "he does not set out"
    [guide] = guides(ctx)

    farthest = follow(zone, guid, guide, start)
    assert farthest > Enum.max(Enum.map(route.points, &flat(start, &1))) - 5.0

    assert eventually(fn -> tour(id) == 1 end, 3_000), "the tour does not count"
    assert eventually(fn -> guides(ctx) == [] end, 3_000), "he is still there"

    # Done once, he does not go again.
    Process.sleep(2_500)
    assert guides(ctx) == []
    assert script_errors(zone) == []
  end

  # The way ends beside its start: who stood there counted as one who had gone ahead to its end, and he toured alone.
  test "he waits for a player who stays at the start, and goes on with them", ctx do
    %{id: id, zone: zone, route: route, start: start} = ctx
    guid = enter_near(zone, id, start)
    assert eventually(fn -> guides(ctx) != [] end, 5_000), "he does not set out"
    [guide] = guides(ctx)
    Instance.player_moved(zone, guid, List.last(route.points), nil)

    # At 20 m/s the whole tour would take twelve seconds.
    Process.sleep(5_000)
    waiting = place(zone, guide)
    assert flat(waiting, start) > 20.0
    Process.sleep(1_500)
    assert flat(place(zone, guide), waiting) < 0.5
    assert tour(id) == 0

    follow(zone, guid, guide, start)
    assert eventually(fn -> tour(id) == 1 end, 3_000), "the tour does not count"
    assert script_errors(zone) == []
  end

  test "left waiting for good he goes, and the tour is there again for who comes back", ctx do
    %{id: id, zone: zone, start: {x, y, z} = start} = ctx
    guid = enter_near(zone, id, start)
    assert eventually(fn -> guides(ctx) != [] end, 5_000), "he does not set out"
    [first] = guides(ctx)
    Process.sleep(3_000)
    assert guides(ctx) == [first]

    Instance.player_moved(zone, guid, {x + 400.0, y, z}, nil)
    assert eventually(fn -> guides(ctx) == [] end, 4_000), "he waits for nobody"
    Instance.player_moved(zone, guid, start, nil)
    assert eventually(fn -> guides(ctx) != [] end, 4_000), "no second tour"
    refute guides(ctx) == [first]

    assert {:ok, _} = Instance.leave(zone, guid)
    assert eventually(fn -> guides(ctx) == [] end, 4_000), "he waits for one who left the zone"
    enter_near(zone, id, start)
    assert eventually(fn -> guides(ctx) != [] end, 4_000), "no tour after coming back"
    assert tour(id) == 0
    assert script_errors(zone) == []
  end

  # -- helpers --------------------------------------------------------------------------------

  defp tour(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> hd()

  defp enter_near(zone, id, {x, y, z}),
    do:
      enter(zone, connection(),
        id: id,
        position: {x + 1.0, y, z},
        character: [level: 6, faction_id: 167, race: 1],
        health: 5_000
      )

  # The Rogums on tour: every one but the world's own (`world`).
  defp guides(%{zone: zone, route: route, start: start, world: world}),
    do:
      for(
        creature_id <- Escorts.creatures(route),
        c <- creatures_of(zone, creature_id, start, 400.0),
        c.entity.guid not in world,
        do: c.entity.guid
      )

  defp place(zone, guid) do
    case Instance.get_creature(zone, guid) do
      %{entity: %{position: position}} -> position
      _ -> nil
    end
  end

  # Go beside him until he is gone; the farthest he was from `start`.
  defp follow(zone, guid, guide, start, farthest \\ 0.0, left \\ 1_500) do
    case place(zone, guide) do
      nil ->
        farthest

      at when left > 0 ->
        Instance.player_moved(zone, guid, at, nil)
        Process.sleep(40)
        follow(zone, guid, guide, start, max(farthest, flat(at, start)), left - 1)

      _ ->
        flunk("he never arrives")
    end
  end

  defp flat({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))
end
