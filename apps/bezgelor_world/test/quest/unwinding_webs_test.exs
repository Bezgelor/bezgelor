defmodule BezgelorWorld.Quest.UnwindingWebsTest do
  @moduledoc """
  "Unwinding Webs" (8816), the Arachnotorium of Celestion: "Escort Myyn Longweed to safety" (QuestObjective 15832). Myyn
  walks from where the player finds him to the teleport pad inside; the step's marker is the pad at the surface (WorldLocation2
  38007). A player who takes the pad out ahead of him, or waits at the marker from the start, still has the step done.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.MemoryStore

  @quest 8816
  @objective 15_832
  @world 51

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # Myyn is found, the walk is open.
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 0, objectives: [1, 0], reset: nil})

    for {key, value} <- [escort_speed: 40.0, escort_park_ms: 100] do
      Application.put_env(:bezgelor_world, key, value)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end

    zone =
      start_zone(
        world_id: @world,
        instance_id: 850_000 + System.unique_integer([:positive]),
        load_timeout: 120_000,
        scripts: [
          {:map, [@world], BezgelorWorld.Scripts.Escorts,
           %{world_id: @world, slug: {:escorts, @world}}}
        ]
      )

    {:ok, route} = Escorts.route(@objective)
    # The world's own Myyns, before one walks.
    {:ok, id: id, zone: zone, route: route, world: longweeds(zone, route)}
  end

  defp come(zone, id, place),
    do:
      enter(zone, connection(),
        id: id,
        position: place,
        character: [level: 11, faction_id: 167, race: 1]
      )

  defp quest(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest))

  defp longweeds(zone, route),
    do:
      for(
        id <- Escorts.creatures(route),
        c <- creatures_of(zone, id, hd(route.points), 1_000.0),
        do: c.entity.guid
      )

  # The distance on the ground, as an escort measures it.
  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  test "the marker is the pad at the surface, far from the walk", %{route: route} do
    assert {_, _, _} = route.marker
    for point <- route.points, do: assert(flat(point, route.marker) > Escorts.fail_range())
  end

  test "a player who takes the pad out ahead of Myyn has the step done", ctx do
    %{id: id, zone: zone, route: route, world: world} = ctx
    guid = come(zone, id, hd(route.points))

    assert eventually(fn -> longweeds(zone, route) -- world != [] end, 5_000),
           "Myyn does not set out"

    Instance.player_moved(zone, guid, route.marker, nil)

    assert eventually(fn -> match?(%{objectives: [1, 1 | _]}, quest(id)) end, 15_000),
           "he does not arrive: #{inspect(quest(id))}"
  end

  test "a player who waits at the marker from the start has the step done", %{
    id: id,
    zone: zone,
    route: route
  } do
    come(zone, id, route.marker)

    assert eventually(fn -> match?(%{objectives: [1, 1 | _]}, quest(id)) end, 20_000),
           "he does not arrive: #{inspect(quest(id))}"
  end
end
