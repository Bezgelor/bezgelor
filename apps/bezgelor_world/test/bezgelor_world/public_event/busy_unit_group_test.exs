defmodule BezgelorWorld.PublicEvent.BusyUnitGroupTest do
  @moduledoc """
  A busy unit (SetBusy) that counts for a public event objective holds the user's group back as well
  (`Zone.Instance`, #1425). An event objective counts each unit once for each player, so the busy time is
  what spaces the group's presses.

  The unit is the Eldan Phase Monitor (33768) of the Ruins of Kel Voreth: objective 459 of event 161 wants
  five, and its activate spell 34512 holds a used one busy for 33 s.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @event 161
  @objective 459
  @monitor 33_768
  @first 4_351
  @mate 4_352

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:spawn, {creature_id, position}, _ctx),
      do: [{:spawn, creature_id, position, []}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  setup do
    row = %{
      "id" => @event,
      "start" => %{"kind" => "script"},
      "anchor" => [0.0, 0.0, 0.0],
      "radius" => 120
    }

    definition = %{"events" => [row]} |> Definitions.parse() |> Map.fetch!(@event)
    zone = start_zone(scripts: [{:map, :all, Spawner, nil}], public_events: [definition])
    for id <- [@first, @mate], do: MemoryStore.reset(id)

    on_exit(fn ->
      for id <- [@first, @mate] do
        Manager.player_offline(id)
        MemoryStore.reset(id)
      end

      Manager.sync()
    end)

    [first, mate] =
      for id <- [@first, @mate], do: enter(zone, connection(), id: id, health: 100_000)

    {:ok, _group} = Manager.form_group([@first, @mate], @first)
    :ok = activity(zone, {:start, @event, :gm})
    :ok = activity(zone, {:activate, @event, @objective})

    for x <- [2.0, -2.0],
        do: :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {@monitor, {x, 0.0, 0.0}}])

    [a, b] = for c <- creatures_of(zone, @monitor, {0.0, 0.0, 0.0}, 10.0), do: c.entity.guid
    {:ok, zone: zone, first: first, mate: mate, a: a, b: b}
  end

  defp count(zone) do
    %{running: [event | _]} = activity(zone, :public_events)
    Map.get(event.objectives, @objective)
  end

  defp busy?(zone, guid) do
    zone
    |> creatures_of(@monitor, {0.0, 0.0, 0.0}, 10.0)
    |> Enum.any?(&(&1.entity.guid == guid and Map.get(&1, :busy, false)))
  end

  test "a groupmate's press on a monitor just used does not count for the group's objective",
       %{zone: zone, first: first, mate: mate, a: a, b: b} do
    Instance.activate_unit(zone, first, a, :cast, 1)
    assert eventually(fn -> busy?(zone, a) end, 10_000)
    assert count(zone) == 1

    # The mate presses the busy monitor, and the first player then the other one: the same cast, begun
    # later, so when it is through a press let in before it would have counted too.
    Instance.activate_unit(zone, mate, a, :cast, 1)
    Instance.activate_unit(zone, first, b, :cast, 2)
    assert eventually(fn -> busy?(zone, b) end, 10_000)
    assert count(zone) == 2

    assert script_errors(zone) == []
  end
end
