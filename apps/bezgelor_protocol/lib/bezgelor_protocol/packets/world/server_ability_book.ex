defmodule BezgelorProtocol.Packets.World.ServerAbilityBook do
  @moduledoc """
  ServerAbilityBook (0x01A0): the player's known abilities (NexusForever `ServerAbilities`).

  ```
  count  : uint32
  spells : [Spell4BaseId(18), TierIndexAchieved(4), SpecIndex(3)] * count
  ```

  Class abilities (spell type 5), taught teleports, mounts and vanity pets get one entry per action
  set spec; others one entry (`BezgelorProtocol.AbilityPackets.ability_book/5`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @type spell :: %{
          spell4_base_id: non_neg_integer(),
          tier: non_neg_integer(),
          spec_index: non_neg_integer()
        }
  @type t :: %__MODULE__{spells: [spell()]}

  defstruct spells: []

  @impl true
  def opcode, do: :server_ability_book

  @impl true
  def write(%__MODULE__{spells: spells}, writer) do
    writer = PacketWriter.write_uint32(writer, length(spells))

    writer =
      Enum.reduce(spells, writer, fn spell, w ->
        w
        |> PacketWriter.write_bits(spell.spell4_base_id, 18)
        |> PacketWriter.write_bits(spell.tier, 4)
        |> PacketWriter.write_bits(spell.spec_index, 3)
      end)

    {:ok, writer}
  end
end
