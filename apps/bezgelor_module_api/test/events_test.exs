defmodule Bezgelor.HooksEventsTest do
  use ExUnit.Case, async: false

  @moduletag :capture_log

  alias Bezgelor.Hooks
  alias Bezgelor.Hooks.AchievementCompleted

  setup do
    on_exit(fn -> Hooks.put_table(%{}) end)

    {:ok,
     payload: %AchievementCompleted{
       character_id: 1,
       account_id: 2,
       achievement_id: 3,
       at: ~U[2026-01-01 00:00:00Z]
     }}
  end

  defp subscribe(name \\ :events_test_server) do
    Process.register(self(), name)
    Hooks.put_table(%{{:event, :achievement_completed} => [{:ev, name}]})
  end

  test "with no subscriber nothing is sent and event?/1 is false", %{payload: payload} do
    Hooks.put_table(%{})
    refute Hooks.event?(:achievement_completed)
    assert :ok = Hooks.emit(:achievement_completed, payload)
    refute_received {:bezgelor_event, _, _}
  end

  test "an event goes to every subscribed module's process, asynchronously", %{payload: payload} do
    subscribe()
    assert Hooks.event?(:achievement_completed)
    refute Hooks.any?(:achievement_completed)
    assert :ok = Hooks.emit(:achievement_completed, payload)
    assert_received {:bezgelor_event, :achievement_completed, ^payload}
  end

  test "a subscriber that is not running is skipped, never raised on", %{payload: payload} do
    Hooks.put_table(%{{:event, :achievement_completed} => [{:gone, :no_such_events_server}]})
    assert :ok = Hooks.emit(:achievement_completed, payload)
  end

  test "a mailbox over the limit has events dropped and counted", %{payload: payload} do
    subscribe()
    for n <- 1..Hooks.mailbox_limit(), do: send(self(), n)

    ref = make_ref()
    me = self()

    :telemetry.attach(
      "events-test-#{inspect(ref)}",
      [:bezgelor, :module, :event_dropped],
      fn _, m, meta, _ -> send(me, {ref, m, meta}) end,
      nil
    )

    assert :ok = Hooks.emit(:achievement_completed, payload)
    assert_received {^ref, %{count: 1}, %{module: :ev, hook: :achievement_completed}}
    refute_received {:bezgelor_event, _, _}
    :telemetry.detach("events-test-#{inspect(ref)}")
  end
end
