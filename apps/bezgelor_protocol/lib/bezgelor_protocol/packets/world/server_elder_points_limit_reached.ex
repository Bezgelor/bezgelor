defmodule BezgelorProtocol.Packets.World.ServerElderPointsLimitReached do
  @moduledoc """
  ServerElderPointsLimitReached (0x00EE): no payload. The client announces that the character reached the
  weekly limit of Elder Points (handler at WildStar64.exe 0x1403c9180).
  """
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []

  @impl true
  def opcode, do: :server_elder_points_limit_reached

  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end
