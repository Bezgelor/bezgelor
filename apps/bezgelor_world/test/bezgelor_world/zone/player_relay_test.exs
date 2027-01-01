defmodule BezgelorWorld.Zone.PlayerRelayTest do
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorWorld.Zone.Instance

  test "the relay uses the current connections and preserves the order at each viewer" do
    previous = Application.fetch_env(:bezgelor_world, :player_view)

    on_exit(fn ->
      case previous do
        {:ok, config} -> Application.put_env(:bezgelor_world, :player_view, config)
        :error -> Application.delete_env(:bezgelor_world, :player_view)
      end
    end)

    Application.put_env(:bezgelor_world, :player_view, range: 200.0)
    [mover, old, current, other, far] = for _ <- 1..5, do: connection()

    # The view still mentions player 3, who has left. Player 5 is out of range.
    zone = %{
      player_info: %{
        1 => %{connection: mover},
        2 => %{connection: old},
        4 => %{connection: other},
        5 => %{connection: far}
      },
      player_views: %{1 => MapSet.new([2, 3, 4])}
    }

    first = <<1::little-32, 10>>
    second = <<1::little-32, 20>>
    flight = <<1::little-32, 30>>
    relay(zone, first)
    zone = put_in(zone.player_info[2].connection, current)
    relay(zone, second)

    # The taxi leaves player 4 behind and comes into view of player 5.
    # Its commands also go to the rider.
    zone = put_in(zone.player_views[1], MapSet.new([2, 5]))
    {:noreply, _} = Instance.handle_cast({:relay_flight, 1, flight}, zone)

    assert packets(mover) == [flight]
    assert packets(old) == [first]
    assert packets(current) == [second, flight]
    assert packets(other) == [first, second]
    assert packets(far) == [flight]
  end

  defp relay(zone, data) do
    {:noreply, _} =
      Instance.handle_cast({:relay_from_player, 1, :server_entity_command, data}, zone)
  end

  defp connection do
    start_supervised!({Task, fn -> record([]) end}, id: make_ref())
  end

  defp record(messages) do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_command, data}} -> record([data | messages])
      {:read, from} -> send(from, {self(), Enum.reverse(messages)})
    end
  end

  defp packets(pid) do
    send(pid, {:read, self()})
    assert_receive {^pid, messages}
    messages
  end
end
