defmodule BezgelorWorld.Instances.ManagerMonitorsTest do
  use ExUnit.Case, async: false

  alias BezgelorWorld.Instances.{Directory, Manager}

  @moduletag :no_client_data

  setup do
    connection = start_supervised!({Agent, fn -> :ok end})
    first = {3404, System.unique_integer([:positive]) + 1_000_000}
    second = {3404, elem(first, 1) + 1}
    {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, second, 2)

    instance = %{
      occupants: %{1 => connection},
      reserved: %{},
      empty_since: nil,
      kind: :expedition,
      difficulty: 0
    }

    instances = %{first => instance, second => put_in(instance.occupants[2], connection)}
    old = Process.monitor(connection)
    current = Process.monitor(connection)
    other = Process.monitor(connection)

    # As after adopting both sides of a transfer, before the first indexed lookup.
    state = %{
      dir: %Directory{instances: instances},
      monitors: %{old => {first, 1}, current => {second, 1}, other => {second, 2}}
    }

    %{
      state: state,
      first: first,
      second: second,
      pid: connection,
      old: old,
      current: current,
      other: other
    }
  end

  defp cast(state, message) do
    {{:noreply, state}, _} = Bezgelor.Events.hold(fn -> Manager.handle_cast(message, state) end)
    state
  end

  defp down(state, ref, pid) do
    {{:noreply, state}, _} =
      Bezgelor.Events.hold(fn ->
        Manager.handle_info({:DOWN, ref, :process, pid, :normal}, state)
      end)

    state
  end

  test "replacing one visit preserves the other visit and ignores the retired monitor", c do
    state = cast(c.state, {:replaced, c.first, 1, c.pid})
    assert state.refs_by_character == %{1 => [c.current], 2 => [c.other]}
    refute Map.has_key?(state.monitors, c.old)
    refute Process.demonitor(c.old, [:info])
    assert state.dir.instances[c.first].occupants == %{}
    assert state == down(state, c.old, c.pid)

    state = down(state, c.current, c.pid)
    assert state.refs_by_character == %{2 => [c.other]}
    assert state.monitors == %{c.other => {c.second, 2}}
    assert state.dir.instances[c.second].occupants == %{2 => c.pid}
  end

  test "arrival retires all previous monitors for the character and leaving retires the new one",
       c do
    state = cast(c.state, {:entered, c.second, 1, self()})
    assert [ref] = state.refs_by_character[1]
    assert ref not in [c.old, c.current]
    refute Process.demonitor(c.old, [:info])
    refute Process.demonitor(c.current, [:info])
    assert state.monitors == %{ref => {c.second, 1}, c.other => {c.second, 2}}
    assert state == down(state, c.current, c.pid)
    assert state == cast(state, {:replaced, c.second, 1, c.pid})

    state = cast(state, {:left, c.second, 1, :exit})
    assert state.monitors == %{c.other => {c.second, 2}}
    assert state.refs_by_character == %{2 => [c.other]}
    assert state == down(state, ref, self())
  end

  test "a disconnect can be the first message after loading new code", c do
    stop_supervised!(Agent)
    old = c.old
    assert_receive {:DOWN, ^old, :process, _, :shutdown}
    state = down(c.state, c.old, c.pid)
    assert state.refs_by_character == %{1 => [c.current], 2 => [c.other]}
    assert state.dir.instances[c.second].occupants == %{1 => c.pid, 2 => c.pid}
  end
end
