defmodule BezgelorProtocol.Packets.World.ServerFortuneCards do
  @moduledoc """
  ServerFortuneCards (0x03D1): the three cards of a game of Madame Fay's Fortunes. NexusForever
  `ServerFortuneCards`: operation (3 bits: 0 no game, 3 a game with its cards), three rarities
  (2 bits each), three account item ids (32 bits each), three flags for a card already turned
  (1 bit each).

  The client also waits for this message when it opens the scene, and all zeroes then means "no
  game is under way" (`BezgelorWorld.Handler.FortuneHandler`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct operation: 0,
            rarities: [0, 0, 0],
            account_item_ids: [0, 0, 0],
            flipped: [false, false, false]

  @type t :: %__MODULE__{
          operation: 0..7,
          rarities: [0..3],
          account_item_ids: [non_neg_integer()],
          flipped: [boolean()]
        }

  @impl true
  def opcode, do: :server_fortune_cards

  @impl true
  def write(
        %__MODULE__{rarities: [_, _, _], account_item_ids: [_, _, _], flipped: [_, _, _]} = p,
        writer
      ) do
    writer = PacketWriter.write_bits(writer, p.operation, 3)
    writer = Enum.reduce(p.rarities, writer, &PacketWriter.write_bits(&2, &1, 2))
    writer = Enum.reduce(p.account_item_ids, writer, &PacketWriter.write_bits(&2, &1, 32))

    writer =
      Enum.reduce(p.flipped, writer, &PacketWriter.write_bits(&2, if(&1, do: 1, else: 0), 1))

    {:ok, writer}
  end
end
