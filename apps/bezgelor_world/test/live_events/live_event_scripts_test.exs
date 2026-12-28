defmodule BezgelorWorld.LiveEvents.LiveEventScriptsTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{LiveEvents, TestHelpers}
  alias BezgelorWorld.Zone.Scripts

  # The Snowman is a real festival spawn. Give it a script whose lifetime we can observe
  # independently of Snowtron Smash and its public event.
  @snowman 72_265

  defmodule Watch do
    use BezgelorWorld.Script

    @impl true
    def on_add_to_map(ctx) do
      send(args(ctx), {:added, owner(ctx).guid})
      [{:timer, :watch, 60_000}]
    end

    @impl true
    def on_unload(ctx) do
      send(args(ctx), {:unloaded, owner(ctx).guid})
      :ok
    end
  end

  setup do
    TestHelpers.stop_all_instances()
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}

    on_exit(fn ->
      for {key, value} <- before do
        case value do
          {:ok, previous} -> Application.put_env(:bezgelor_world, key, previous)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    for key <- keys, do: Application.delete_env(:bezgelor_world, key)
    :ok
  end

  test "closing and reopening Winterfest between activity ticks retires the old run" do
    alias BezgelorWorld.PublicEvent.Definitions
    alias BezgelorWorld.Scripts.SnowtronSmash

    :ok = LiveEvents.schedule(["winterfest"])

    # An unrelated open-world event runs in the same zone.
    %{154 => other} =
      Definitions.parse(%{"events" => [%{"id" => 154, "anchor" => [0.0, 0.0, 0.0]}]})

    zone =
      start_zone(
        world_id: 22,
        instance_id: 1,
        public_events: [Definitions.get(733), other],
        scripts: [{:creature, [70_852], SnowtronSmash, nil}]
      )

    pid = GenServer.whereis(Instance.via_tuple(22, 1))
    assert :ok = Instance.activity(zone, {:start, 154, :gm})
    assert :ok = Instance.activity(zone, {:start, 733, :gm})
    assert [%{module: SnowtronSmash, owner: old, timers: timers}] = script_list(zone)
    assert :leave in timers

    old_key = {:creature, old, SnowtronSmash}
    assert %{timers: %{leave: {timer, _}}} = Scripts.get(:sys.get_state(pid).scripts, old_key)
    assert is_integer(Process.read_timer(timer))
    observer = self()

    # Handle both notifications in one turn of the real zone. The once-a-second activity
    # tick must not get a chance to end the old run for us.
    :sys.replace_state(pid, fn state ->
      closed =
        try do
          Application.put_env(:bezgelor_world, :live_event_calendar_on, [])
          {:noreply, closed} = Instance.handle_cast(:live_events_changed, state)
          closed
        after
          Application.put_env(:bezgelor_world, :live_event_calendar_on, ["winterfest"])
        end

      send(
        observer,
        {:closed, Map.has_key?(closed.zone_creatures.creatures, old),
         Scripts.creature_keys(closed.scripts, old), Process.read_timer(timer)}
      )

      {:noreply, opened} = Instance.handle_cast(:live_events_changed, closed)
      opened
    end)

    assert_received {:closed, false, [], false}
    assert %{154 => %{status: :active}} = public_events(zone)
    refute match?(%{733 => %{status: :active}}, public_events(zone))
    assert :ok = Instance.activity(zone, {:start, 733, :gm})
    assert [%{module: SnowtronSmash, owner: new, timers: timers}] = script_list(zone)
    assert new != old
    assert :leave in timers
    new_key = {:creature, new, SnowtronSmash}

    assert %{timers: %{leave: {replacement, _}}} =
             Scripts.get(:sys.get_state(pid).scripts, new_key)

    assert replacement != timer
    assert is_integer(Process.read_timer(replacement))
    assert %{733 => %{status: :active}} = public_events(zone)
    assert script_errors(zone) == []
  end

  test "the calendar adds the Snowman's script once per appearance and cancels its timer on removal" do
    zone =
      start_zone(world_id: 22, instance_id: 1, scripts: [{:creature, [@snowman], Watch, self()}])

    pid = GenServer.whereis(Instance.via_tuple(22, 1))
    assert script_list(zone) == []

    for _ <- 1..2 do
      :ok = LiveEvents.schedule(["winterfest"])
      assert [%{module: Watch, owner: guid, timers: [:watch]}] = script_list(zone)
      assert_received {:added, ^guid}
      key = {:creature, guid, Watch}
      scripts = :sys.get_state(pid).scripts
      assert [^key] = Scripts.creature_keys(scripts, guid)
      assert %{timers: %{watch: {timer, _}}} = Scripts.get(scripts, key)
      assert is_integer(Process.read_timer(timer))

      # Another notification while the same unit is standing leaves its script alone.
      Instance.live_events_changed(pid)
      assert [%{module: Watch, owner: ^guid, timers: [:watch]}] = script_list(zone)
      refute_received {:added, _}
      refute_received {:unloaded, _}

      :ok = LiveEvents.schedule([])
      assert script_list(zone) == []
      assert_received {:unloaded, ^guid}
      refute_received {:unloaded, _}
      assert Process.read_timer(timer) == false
      state = :sys.get_state(pid)
      refute Map.has_key?(state.zone_creatures.creatures, guid)
      assert Scripts.creature_keys(state.scripts, guid) == []
      assert script_errors(zone) == []
    end
  end
end
