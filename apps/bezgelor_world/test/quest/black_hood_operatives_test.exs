defmodule BezgelorWorld.Quest.BlackHoodOperativesTest do
  @moduledoc """
  "RESCUE OP: Black Hood Operatives" (Soldier path mission 1844, Celestion; #4582): a freed Captured Operative knelt on
  where they were and vanished 6 s later. They get up and run off (`BezgelorWorld.Scripts.BlackHoodOperatives`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Path.MemoryStore
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.BlackHoodOperatives, as: Operatives

  @moduletag :path_missions

  @operatives [33_488, 33_489]
  # Celestion (path episode 256).
  @celestion 248
  # The spell that frees them takes them away this long after its cast (Spell4Effects 77229).
  @gone_ms 6_000
  @at {3295.03, -975.84, -1968.36}

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script, name: "OperativeSpawner"

    @impl true
    def on_signal({:spawn, creature_id, position}, _data, _ctx),
      do: [{:spawn, creature_id, position, %{tag: creature_id}}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  defp soldier(zone, id, {x, y, z}) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    enter(zone, connection(),
      id: id,
      position: {x, y, z - 2.0},
      health: 100_000,
      character: [active_path: 0, world_zone_id: @celestion, faction_id: 167, level: 21]
    )
  end

  # A zone of its own with one operative, and the scripts the registry binds to them.
  defp held(operative, id) do
    world = 964_000 + System.unique_integer([:positive])

    bound =
      for {module, args} <- Registry.lookup(:creature, operative),
          do: {:creature, [operative], module, args}

    zone = start_zone(world_id: world, scripts: [{:map, [world], Spawner, nil} | bound])
    guid = soldier(zone, id, @at)
    trigger(zone, "OperativeSpawner", :on_signal, [{:spawn, operative, @at}, nil])
    assert eventually(fn -> creatures_of(zone, operative, @at, 1.0) != [] end, 5_000)
    [unit] = creatures_of(zone, operative, @at, 1.0)
    {zone, guid, unit.entity.guid}
  end

  for {operative, id} <- [{33_488, 9_104_582}, {33_489, 9_104_583}] do
    test "a freed operative (#{operative}) gets up, runs off and is gone" do
      {zone, guid, unit} = held(unquote(operative), unquote(id))
      # They kneel until the 4 s of the cast are over.
      Instance.activate_unit(zone, guid, unit, :cast)
      Process.sleep(1_000)
      refute Enum.any?(actions(zone), &match?({_, {:move_path, _, _, _}}, &1))

      assert_action(zone, {:creation_effects_end, :self}, 10_000)
      assert_action(zone, {:move_path, :self, _, _}, 3_000)

      finish = @at |> Operatives.way() |> List.last()
      assert Context.distance(@at, finish) > 20.0

      assert eventually(
               fn -> creatures_of(zone, unquote(operative), finish, 2.0) != [] end,
               @gone_ms
             )

      assert eventually(
               fn -> creatures_of(zone, unquote(operative), @at, 100.0) == [] end,
               @gone_ms + 3_000
             )

      assert script_errors(zone) == []
    end
  end

  test "every captured operative has a way, which is done before they are taken away" do
    places =
      for id <- @operatives,
          spawn <- BezgelorData.Store.get_spawns_for_creature(id),
          do: List.to_tuple(spawn.position)

    assert length(places) == 21

    for place <- places do
      assert [_ | _] = way = Operatives.way(place), "no way from #{inspect(place)}"
      assert Context.distance(place, List.last(way)) > 20.0

      meters =
        [place | way]
        |> Enum.zip(way)
        |> Enum.map(fn {a, b} -> Context.distance(a, b) end)
        |> Enum.sum()

      assert Operatives.up_ms() + meters / Operatives.run_speed() * 1_000 < @gone_ms
    end
  end
end
