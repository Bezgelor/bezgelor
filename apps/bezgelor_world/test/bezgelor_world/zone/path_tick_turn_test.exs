defmodule BezgelorWorld.Zone.PathTickTurnTest do
  @moduledoc """
  The paths' once-a-second work (`Zone.PathHooks.tick/3`: every scanbot that is out looks round 200 m) and the idle
  creatures' turn (one creature tick in four) are not done in the same tick. They began together, with the zone's
  first tick, and a period of four ticks kept them together until the server restarted.
  """
  use BezgelorWorld.ScriptCase

  alias BezgelorWorld.Zone.PathHooks

  @idle_ticks 4

  # The numbers of the ticks, of `numbers`, in which the paths' second was due and done. A tick reads the clock
  # itself, so the time until the next is made to pass by hand: a period after the tick it was done in.
  defp done_in(state, numbers) do
    {_state, done} =
      Enum.reduce(numbers, {state, []}, fn n, {state, done} ->
        since = n - (List.first(done) || n - @idle_ticks)
        next = if since >= @idle_ticks, do: nil, else: System.monotonic_time(:millisecond) + 60_000
        # An empty zone that never ticked has no paths' state yet.
        hooks = Map.get(state, :path_hooks) || PathHooks.new()
        state = Map.put(state, :path_hooks, %{hooks | next_tick: next})
        {:noreply, state} = Instance.handle_info({:creature_tick, n}, state)
        {state, if(state.path_hooks.next_tick == next, do: done, else: [n | done])}
      end)

    Enum.reverse(done)
  end

  # The ticks are run in the zone's own process, as its messages are.
  defp in_zone({world_id, instance_id}, fun) do
    test = self()

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)), fn state ->
      send(test, {:done, fun.(state)})
      state
    end)

    assert_receive {:done, result}, 30_000
    result
  end

  test "with a player in the zone the paths' second keeps out of the idle ticks, and still comes every second" do
    zone = start_zone()
    enter(zone, connection(), id: 991_301)

    assert in_zone(zone, &done_in(&1, 0..16)) == [1, 5, 9, 13]
  end

  test "due in another tick, it stays where it is" do
    zone = start_zone()
    enter(zone, connection(), id: 991_302)

    assert in_zone(zone, &done_in(&1, 2..15)) == [2, 6, 10, 14]
  end

  test "in an empty zone the idle tick does it: it can be the only one that runs" do
    assert in_zone(start_zone(), &done_in(&1, [0, 4, 8])) == [0, 4, 8]
  end
end
