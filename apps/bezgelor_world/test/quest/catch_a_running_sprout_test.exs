defmodule BezgelorWorld.Quest.CatchARunningSproutTest do
  @moduledoc """
  "Spring After Sprouts" (Quest2 5585, Whitevale; #1787): "Catch Snow Sprouts on the Snow Sprout Farm" (QuestObjectives
  8238, ActivateTargetGroup 2538: the Turnip 24103 and the Sweet Potato 24104). The sprouts run about
  (`tools/idle_wander/choose.py`, CRITTERS): a press stops one on its way, and the catch counts.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.AI
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.CreatureWander

  @moduletag timeout: 180_000
  @alizar 51
  @quest 5585
  @turnip 24_103
  # The sprouts of the Snow Sprout Farm's southern field.
  @farm {3180.0, -945.0, -372.0}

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

  test "a sprout pressed on its way stops and is caught", %{id: id, zone: zone} do
    sprout =
      zone
      |> creatures_of(@turnip, @farm)
      |> Enum.find(&(&1[:wander] != nil and longest(&1.wander) > 4.0))

    assert sprout, "no Snow Sprout runs about"
    unit = sprout.entity.guid
    {x, y, z} = sprout.spawn_position

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 28],
        health: 100_000
      )

    collect_packets(200)

    # Due for longer than the others of the farm: of those close together one sets off at a time.
    assert eventually(
             fn ->
               Instance.update_creature(zone, unit, fn c ->
                 if c.ai.state == :idle,
                   do: Map.put(c, :wander_at, System.monotonic_time(:millisecond) - 20_000),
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

  # The sprout where it is now, or nil when it is gone.
  defp now(zone, unit),
    do: zone |> creatures_of(@turnip, @farm) |> Enum.find(&(&1.entity.guid == unit))

  defp walking?(zone, unit), do: match?(%{ai: %{state: :wandering}}, now(zone, unit))

  defp longest(walks) do
    home = {0.0, 0.0, 0.0}

    walks.legs
    |> Enum.map(fn {_, to, _} -> AI.distance(CreatureWander.place(walks, home, to), home) end)
    |> Enum.max()
  end
end
