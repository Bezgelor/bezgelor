defmodule BezgelorProtocol.ConnectionGarbageTest do
  @moduledoc "A connection gives back the memory its login needed."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.Connection

  test "the message the world entry leaves collects the connection's garbage" do
    state = %Connection{connection_type: :world, session_data: %{character_name: "Tester"}}

    {before, later, same?} =
      Task.async(fn ->
        # (a large list that nothing holds any more, as the packets of a login)
        assert 1..1_000_000 |> Enum.map(&{&1, &1}) |> length() == 1_000_000
        {:memory, before} = Process.info(self(), :memory)
        {:noreply, after_state} = Connection.handle_info(:collect_garbage, state)
        {:memory, later} = Process.info(self(), :memory)
        {before, later, after_state == state}
      end)
      |> Task.await(30_000)

    assert same?
    assert before > 5_000_000, "the test made no garbage: #{before} bytes"
    assert later < 1_000_000, "#{later} of #{before} bytes are still held"
  end
end
