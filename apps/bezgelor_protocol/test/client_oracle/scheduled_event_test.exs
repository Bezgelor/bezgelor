defmodule BezgelorProtocol.ClientOracle.ScheduledEventTest do
  @moduledoc "ServerScheduledEvent (0x036F, unnamed in NexusForever) through the client's own unpack."
  use ExUnit.Case, async: false

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerScheduledEvent

  test "the client reads the event's id and the bit that ends it" do
    for {ended, bit} <- [{false, 0}, {true, 1}] do
      payload =
        ClientOracle.encode(ServerScheduledEvent, %ServerScheduledEvent{
          event_id: 37,
          ended: ended
        })

      assert :ok = ClientOracle.accepts?(:server_scheduled_event, payload)

      assert {:error, _} =
               ClientOracle.accepts?(
                 :server_scheduled_event,
                 binary_part(payload, 0, byte_size(payload) - 1)
               )

      {:ok, %{struct: struct}} = ClientOracle.unpack(:server_scheduled_event, payload)

      assert String.starts_with?(
               struct,
               Base.encode16(<<37::little-32, bit::little-32>>, case: :lower)
             )
    end
  end
end
