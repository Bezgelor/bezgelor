defmodule BezgelorProtocol.Packets.World.ServerSpellList do
  @moduledoc """
  ServerSpellList (0x0551): casts that are already under way or lasting, for a client that did not see them go off
  (NexusForever `ServerSpellList` and `SpellInit`, the entries ServerEntityCreate can carry too).

  ```
  count uint32, then per cast an entry (`SpellInit`)
  ```

  The client's handler (WildStar64.exe 0x140458fe0) makes the cast's object, or takes the one it has (0x140561780),
  and adds each unit listed that the object does not have yet with its effects and their times (0x14053da80). A unit
  the client does not know is left out, so the unit's create goes first.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.SpellInit

  defstruct spells: []

  @type spell :: %{
          required(:caster_id) => non_neg_integer(),
          required(:target_id) => non_neg_integer(),
          required(:server_unique_id) => non_neg_integer(),
          required(:spell4_id) => non_neg_integer(),
          required(:targets) => [map()]
        }
  @type t :: %__MODULE__{spells: [spell()]}

  @impl true
  def opcode, do: :server_spell_list

  @impl true
  def write(%__MODULE__{spells: spells}, writer) do
    writer = PacketWriter.write_uint32(writer, length(spells))
    {:ok, Enum.reduce(spells, writer, &SpellInit.write/2)}
  end
end
