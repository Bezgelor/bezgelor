defmodule BezgelorProtocol.Handler.StatisticsFramerateHandlerTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.Handler.StatisticsFramerateHandler

  @event [:bezgelor, :client, :framerate]

  setup do
    test = self()
    # The event is global: the character id says which test a report belongs to.
    character_id = System.unique_integer([:positive])
    id = {__MODULE__, character_id}

    :telemetry.attach(
      id,
      @event,
      fn @event, measurements, metadata, _config ->
        if metadata.character_id == character_id, do: send(test, {:framerate, measurements})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
    %{state: %{session_data: %{character_id: character_id}}}
  end

  # The client leaves one bit below each frame time (microseconds).
  defp report(recent, highest, session) do
    <<recent * 2::little-32, highest * 2::little-32, 0.0::little-float-32, 0.0::little-float-32, 0.0::little-float-32,
      0.0::little-float-32, session * 2::little-32>>
  end

  test "a report with frame times of 0 is counted as 0 frames, and the connection goes on", %{state: state} do
    assert {:ok, ^state} = StatisticsFramerateHandler.handle(report(0, 0, 0), state)
    assert_received {:framerate, %{recent_fps: +0.0, session_fps: +0.0}}
  end

  test "either average can be 0 on its own", %{state: state} do
    assert {:ok, ^state} = StatisticsFramerateHandler.handle(report(0, 40_000, 20_000), state)
    assert_received {:framerate, %{recent_fps: +0.0, session_fps: 50.0}}

    assert {:ok, ^state} = StatisticsFramerateHandler.handle(report(20_000, 40_000, 0), state)
    assert_received {:framerate, %{recent_fps: 50.0, session_fps: +0.0}}
  end
end
