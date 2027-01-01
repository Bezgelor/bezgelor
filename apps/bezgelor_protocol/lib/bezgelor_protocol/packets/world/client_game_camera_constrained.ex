defmodule BezgelorProtocol.Packets.World.ClientGameCameraConstrained do
  @moduledoc """
  ClientGameCameraConstrained (0x00FC): the player is below the ground of the map.

  `constrained` 1 bit, then the camera's position (three float32). The client sends it once in a world, when its
  player is below the lowest ground there. `constrained` 0: it found ground above and put the player on it. 1: it
  found none, and its camera no longer follows the player (`BezgelorProtocol.FixedCamera`).
  """
  @behaviour BezgelorProtocol.Packet.Readable

  alias BezgelorProtocol.PacketReader

  defstruct constrained: false, position: {0.0, 0.0, 0.0}

  @type t :: %__MODULE__{constrained: boolean(), position: {float(), float(), float()}}

  @impl true
  def opcode, do: :client_game_camera_constrained

  @impl true
  @spec read(PacketReader.t()) :: {:ok, t(), PacketReader.t()} | {:error, term()}
  def read(reader) do
    with {:ok, constrained, reader} <- PacketReader.read_bits(reader, 1),
         {:ok, x, reader} <- PacketReader.read_float32(reader),
         {:ok, y, reader} <- PacketReader.read_float32(reader),
         {:ok, z, reader} <- PacketReader.read_float32(reader) do
      {:ok, %__MODULE__{constrained: constrained == 1, position: {x, y, z}}, reader}
    end
  end
end
