defmodule BezgelorProtocol.Packets.World.ClientCharacterRename do
  @moduledoc """
  ClientCharacterRename (0x0786): the character screen asks for a new name for one
  of the account's characters (`CharacterScreenLib.RenameCharacter`, the Rename
  Character entry of the Account Services window).

  ## Wire Format

  ```
  character_id : uint64      - the character to rename
  name         : wide string - the new name ("First Last")
  ```

  The client's pack function (WildStar64 0x14007e540) writes 64 bits and then a
  string with the writer ClientCharacterCreate uses for its name (0x140336040).
  NexusForever's model has the same two fields.
  """

  @behaviour BezgelorProtocol.Packet.Readable

  alias BezgelorProtocol.PacketReader

  defstruct [:character_id, :name]

  @type t :: %__MODULE__{
          character_id: non_neg_integer(),
          name: String.t()
        }

  @impl true
  def opcode, do: :client_character_rename

  @impl true
  def read(reader) do
    with {:ok, character_id, reader} <- PacketReader.read_uint64(reader),
         {:ok, name, reader} <- PacketReader.read_wide_string(reader) do
      {:ok, %__MODULE__{character_id: character_id, name: name}, reader}
    end
  end
end
