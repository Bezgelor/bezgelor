defmodule BezgelorProtocol.Packets.World.ClientCastBindPointSpell do
  @moduledoc """
  ClientCastBindPointSpell (0x0098): the player right-clicked a
  Transmat Terminal. NexusForever defines the message, without a handler.

  Layout from the client's pack function (WildStar64 0x14007ec70): two
  uint32, `ClientSpellCastUniqueId` (the cast's id, as in ClientCastSpell) and
  `UnitId` (NexusForever: "Bind point units"; the terminal, an entity of type
  BindPoint 19 whose Creature2 has a `bindPointId`).

  The client sends it at the press (WildStar64 0x14039c1e0), before it asks
  anything. Its Yes/No window (ClientSideInteraction 175, "Are you sure you want to
  bind your recall point to this Transmat Terminal?") opens on the ServerSpellStart
  of the spell it names, "Bind to Transmatter Terminal" (Spell4 8566, GameFormula 472,
  range 10); the answer is a ClientSpellClientSideInteraction.
  """
  @behaviour BezgelorProtocol.Packet.Readable

  alias BezgelorProtocol.PacketReader

  defstruct cast_id: 0, unit_id: 0

  @impl true
  def opcode, do: :client_cast_bind_point_spell

  @impl true
  def read(reader) do
    with {:ok, cast_id, reader} <- PacketReader.read_bits(reader, 32),
         {:ok, unit_id, reader} <- PacketReader.read_bits(reader, 32) do
      {:ok, %__MODULE__{cast_id: cast_id, unit_id: unit_id}, reader}
    end
  end
end
