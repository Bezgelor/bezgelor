defmodule BezgelorProtocol.ConnectionZoneWatchTest do
  @moduledoc """
  A connection watches the zone its player is in (`Connection.watch_zone/2`). A zone that fails is
  started again empty by its supervisor, so its players are in no zone: their connections end. A
  zone that is stopped (an instance reset, an empty instance unloaded) is left to the instances' own
  flow.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  import ExUnit.CaptureLog

  alias BezgelorProtocol.Connection

  @key {426, 1}

  # Stands for a zone instance: it ends with the reason it is sent.
  defp zone do
    spawn(fn ->
      receive do
        {:end, reason} -> exit(reason)
      end
    end)
  end

  # A connection whose player has entered `zone` as `key`.
  defp entered(zone, key \\ @key) do
    Connection.watch_zone(
      %Connection{connection_type: :world, state: :authenticated, session_data: %{zone_key: key}},
      zone
    )
  end

  # The zone ends with `reason`; the connection reads what its monitor sends.
  defp ends(state, zone, reason) do
    send(zone, {:end, reason})
    assert_receive {:DOWN, _ref, :process, ^zone, _reason} = down
    Connection.handle_info(down, state)
  end

  defp watched do
    {:monitors, monitors} = Process.info(self(), :monitors)
    Keyword.get_values(monitors, :process)
  end

  for {label, reason} <- [
        {"is killed", :killed},
        {"raises", {%RuntimeError{message: "boom"}, []}},
        {"exits with an error", {:badmatch, :error}}
      ] do
    test "a zone that #{label} ends the connection of a player in it" do
      zone = zone()
      state = entered(zone)

      log =
        capture_log(fn ->
          assert {:stop, :normal, state} = ends(state, zone, unquote(Macro.escape(reason)))
          assert state.session_data.disconnect_reason == :zone_down
          refute Map.has_key?(state.session_data, :zone_watch)
        end)

      assert log =~ "Zone instance 426/1 ended"
    end
  end

  test "a zone that had ended by the time it was watched ends the connection" do
    zone = zone()
    watch = Process.monitor(zone)
    send(zone, {:end, :killed})
    assert_receive {:DOWN, ^watch, :process, ^zone, :killed}

    state = entered(zone)
    assert_receive {:DOWN, _ref, :process, ^zone, :noproc} = down
    capture_log(fn -> assert {:stop, :normal, _state} = Connection.handle_info(down, state) end)
  end

  for {label, reason} <- [
        {"stops", :normal},
        {"is shut down", :shutdown},
        {"is shut down for a reason", {:shutdown, :reset}}
      ] do
    test "a zone that #{label} leaves the connection open" do
      zone = zone()
      state = entered(zone)

      assert {:noreply, state} = ends(state, zone, unquote(reason))
      refute Map.has_key?(state.session_data, :zone_watch)
      refute Map.has_key?(state.session_data, :disconnect_reason)
    end
  end

  test "the failure of a zone the player has left changes nothing" do
    zone = zone()
    # As Teleport.leave_map/2 leaves the session: in no zone until the destination's entry.
    state = update_in(entered(zone).session_data, &Map.delete(&1, :zone_key))

    assert {:noreply, state} = ends(state, zone, :killed)
    refute Map.has_key?(state.session_data, :zone_watch)
  end

  test "entering another zone watches that one alone" do
    first = zone()
    second = zone()
    state = entered(first)
    assert watched() == [first]

    state = Connection.watch_zone(put_in(state.session_data[:zone_key], {51, 1}), second)
    assert watched() == [second]

    # The first zone's end is no message to this connection any more.
    watch = Process.monitor(first)
    send(first, {:end, :killed})
    assert_receive {:DOWN, ^watch, :process, ^first, :killed}
    refute_received {:DOWN, _, :process, ^first, _}

    capture_log(fn -> assert {:stop, :normal, _state} = ends(state, second, :killed) end)
  end

  test "unwatch_zone/1 stops watching, and does nothing for a connection that watches none" do
    zone = zone()
    state = Connection.unwatch_zone(entered(zone))

    assert watched() == []
    refute Map.has_key?(state.session_data, :zone_watch)
    assert Connection.unwatch_zone(state) == state
  end
end
