defmodule BezgelorWorld.Quest.CaptureAWalkingSquirgTest do
  @moduledoc """
  "For Science" (Quest2 5706 and 5726, Whitevale; #1291): "Capture an Outbreak Squirg in Outbreak Fen" (QuestObjectives
  8510 and 8544, ActivateEntity). The squirgs walk about by our choice (`tools/idle_wander/choose.py`, CRITTERS): the press
  stops one on its way, and the capture counts.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.AI
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.CreatureWander

  @moduletag timeout: 180_000
  @alizar 51
  @quest 5706
  @squirg 24_066
  # The squirgs of Outbreak Fen.
  @fen {3780.0, -969.0, 165.0}

  # The first start of world 51 in a run builds what its zones share and can take longer than a test's setup waits.
  setup_all do
    instance = 898_000 + System.unique_integer([:positive])
    zone = %{id: @alizar, name: "Warm-up", scripts: []}
    {:ok, pid} = BezgelorWorld.Zone.InstanceSupervisor.start_instance(@alizar, instance, zone)
    _ = GenServer.call(pid, :info, 60_000)
    BezgelorWorld.Zone.InstanceSupervisor.stop_instance(@alizar, instance)
    :ok
  end

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    zone =
      start_zone(
        world_id: @alizar,
        instance_id: 841_000 + System.unique_integer([:positive]),
        load_timeout: 60_000
      )

    {:ok, id: id, zone: zone}
  end

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "a squirg pressed on its way stops and is captured", %{id: id, zone: zone} do
    squirg =
      zone
      |> creatures_of(@squirg, @fen)
      |> Enum.find(&(&1[:wander] != nil and longest(&1.wander) > 4.0))

    assert squirg, "no Outbreak Squirg walks about"
    unit = squirg.entity.guid
    {x, y, z} = squirg.spawn_position

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 24],
        health: 100_000
      )

    collect_packets(200)

    assert eventually(
             fn ->
               Instance.update_creature(zone, unit, fn c ->
                 if c.ai.state == :idle,
                   do: Map.put(c, :wander_at, System.monotonic_time(:millisecond)),
                   else: c
               end)

               walking?(zone, unit)
             end,
             20_000
           )

    Instance.player_moved(zone, guid, now(zone, unit).entity.position, nil)
    Instance.activate_unit(zone, guid, unit, :cast, 21)

    # It stops (or is taken away at once), and the step counts.
    assert eventually(fn -> not walking?(zone, unit) end, 1_000)
    assert eventually(fn -> progress(id) == [1] end, 10_000), inspect(progress(id))
    assert script_errors(zone) == []
  end

  # The squirg where it is now, or nil when it is gone.
  defp now(zone, unit),
    do: zone |> creatures_of(@squirg, @fen) |> Enum.find(&(&1.entity.guid == unit))

  defp walking?(zone, unit), do: match?(%{ai: %{state: :wandering}}, now(zone, unit))

  defp longest(walks) do
    home = {0.0, 0.0, 0.0}

    walks.legs
    |> Enum.map(fn {_, to, _} -> AI.distance(CreatureWander.place(walks, home, to), home) end)
    |> Enum.max()
  end
end
