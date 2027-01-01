defmodule BezgelorProtocol.Handler.GameCameraConstrainedHandler do
  @moduledoc """
  Handler for ClientGameCameraConstrained: the player is below the ground of the map. If the client's camera has
  stopped following them, the session remembers it until they arrive somewhere (`BezgelorProtocol.FixedCamera`).
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.{FixedCamera, PacketReader}
  alias BezgelorProtocol.Packets.World.ClientGameCameraConstrained

  require Logger

  @impl true
  def handle(payload, state) do
    case ClientGameCameraConstrained.read(PacketReader.new(payload)) do
      {:ok, packet, _reader} ->
        session = state.session_data

        Logger.info(
          "[Fall] #{session[:character_name] || "?"} is below the ground of world #{inspect(session[:world_id])}, " <>
            "camera at #{inspect(packet.position)}" <>
            if(packet.constrained,
              do: ": it no longer follows them",
              else: ": put on the ground above"
            )
        )

        if packet.constrained,
          do: {:ok, %{state | session_data: FixedCamera.reported(session)}},
          else: {:ok, state}

      {:error, reason} ->
        Logger.warning("[Fall] ClientGameCameraConstrained not read: #{inspect(reason)}")
        {:ok, state}
    end
  end
end
