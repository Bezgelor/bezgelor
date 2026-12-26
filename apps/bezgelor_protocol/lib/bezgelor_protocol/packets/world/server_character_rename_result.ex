defmodule BezgelorProtocol.Packets.World.ServerCharacterRenameResult do
  @moduledoc """
  ServerCharacterRenameResult (0x014B): the answer to ClientCharacterRename. The
  character screen waits for it; its `CharacterRename` event carries the result
  and the name.

  ## Wire Format

  ```
  result       : 6 bits      - CharacterModifyResult
  character_id : uint64
  name         : wide string - the character's name after the request
  ```

  From the client's unpack function (WildStar64 0x140080460): 6 bits, 64 bits, a
  string. NexusForever's model has the same fields with the result in 3 bits,
  which cannot hold RenameOk (0x12).

  ## Result codes (CharacterModifyResult, NexusForever's names)

  | Code | Name | What the character screen says |
  |------|------|--------------------------------|
  | 0x12 | RenameOk | shows the new name |
  | 0x0D | RenameFailed | the rename failed |
  | 0x0E | RenameFailed_Internal | an internal error |
  | 0x0F | RenameFailed_InvalidName | the name is not valid |
  | 0x10 | RenameFailed_UniqueName | the name is taken |
  | 0x13 | RenameFailed_NoCurrency | the rename failed (no text of its own) |
  | 0x2B | RenameFailed_CharacterOnline | the character is online |
  """

  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @results %{
    ok: 0x12,
    failed: 0x0D,
    internal: 0x0E,
    invalid_name: 0x0F,
    name_taken: 0x10,
    no_currency: 0x13,
    character_online: 0x2B
  }

  defstruct result: :failed, character_id: 0, name: ""

  @type result ::
          :ok
          | :failed
          | :internal
          | :invalid_name
          | :name_taken
          | :no_currency
          | :character_online

  @type t :: %__MODULE__{
          result: result(),
          character_id: non_neg_integer(),
          name: String.t()
        }

  @impl true
  def opcode, do: :server_character_rename_result

  @impl true
  @spec write(t(), PacketWriter.t()) :: {:ok, PacketWriter.t()}
  def write(%__MODULE__{} = packet, writer) do
    writer =
      writer
      |> PacketWriter.write_bits(result_to_code(packet.result), 6)
      |> PacketWriter.write_bits(packet.character_id, 64)
      |> PacketWriter.write_wide_string(packet.name)
      |> PacketWriter.flush_bits()

    {:ok, writer}
  end

  @doc "The CharacterModifyResult code of a result."
  @spec result_to_code(result()) :: non_neg_integer()
  def result_to_code(result), do: Map.fetch!(@results, result)
end
