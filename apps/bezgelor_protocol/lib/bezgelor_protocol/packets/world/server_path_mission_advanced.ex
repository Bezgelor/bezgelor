defmodule BezgelorProtocol.Packets.World.ServerPathMissionAdvanced do
  @moduledoc """
  ServerPathMissionAdvanced (0x00F4): a step of a multi-step (PowerMap) path
  mission (NexusForever `ServerPathMissionAdvanced`). The client (handler
  `0x140572430`) bumps the PowerMap step counter of the mission and fires
  `PlayerPathMissionAdvanced`.

  Layout: `path_explorer_power_map_id` 14 bits: the mission's objectId, not its own id
  (the client looks for a mission of type 18 with it, `0x1404804a0`).
  """

  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct path_explorer_power_map_id: 0

  @type t :: %__MODULE__{path_explorer_power_map_id: non_neg_integer()}

  @impl true
  def opcode, do: :server_path_mission_advanced

  @impl true
  def write(%__MODULE__{} = packet, writer),
    do: {:ok, PacketWriter.write_bits(writer, packet.path_explorer_power_map_id, 14)}
end
