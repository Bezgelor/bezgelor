defmodule BezgelorProtocol.Packets.World.ServerFortuneReset do
  @moduledoc """
  ServerFortuneReset (0x03D0), 3 bits (NexusForever `ServerFortuneReset`). With 3 the client gives up
  the game it asked for: a "nothing there" sound, and the scene waits for the next coin.

  Never send it to a client that is still opening the scene: it then ends the scene the way its own
  timeout does, and the player's input stays switched off (`BezgelorWorld.Handler.FortuneHandler`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct reason: 3

  @type t :: %__MODULE__{reason: 0..7}

  @impl true
  def opcode, do: :server_fortune_reset

  @impl true
  def write(%__MODULE__{reason: reason}, writer),
    do: {:ok, PacketWriter.write_bits(writer, reason, 3)}
end
