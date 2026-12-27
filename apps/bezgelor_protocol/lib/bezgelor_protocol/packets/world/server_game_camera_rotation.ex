defmodule BezgelorProtocol.Packets.World.ServerGameCameraRotation do
  @moduledoc """
  ServerGameCameraRotation (0x0091): turn the player's camera to `yaw` and `pitch` (radians) at once. The character
  stays as it is. The client writes both into its camera, the yaw wrapped and the pitch kept within a right angle;
  yaw is that of a unit's rotation, a negative pitch looks down.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct yaw: 0.0, pitch: 0.0

  @type t :: %__MODULE__{yaw: float(), pitch: float()}

  @impl true
  def opcode, do: :server_game_camera_rotation

  @impl true
  def write(%__MODULE__{} = packet, writer) do
    {:ok,
     writer
     |> PacketWriter.write_float32_bits(packet.yaw)
     |> PacketWriter.write_float32_bits(packet.pitch)}
  end
end
