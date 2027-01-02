defmodule BezgelorProtocol.Packets.World.ServerCharacterSelectFail do
  @moduledoc """
  The server refuses a ClientCharacterSelect.

  ## Wire Format (NexusForever ServerCharacterSelectFail)

  ```
  result : 3 bits - CharacterSelectResult
  ```

  ## Result codes (NexusForever CharacterSelectResult)

  | Code | Name |
  |------|------|
  | 1 | FailedRename |
  | 2 | Failed |
  | 3 | FailedDisabled |
  | 4 | FailedCharacterInWorld |

  The client's own enum (`PreGameLib.CodeEnumCharacterSelectResults`) lists the same four
  names with the same numbers (its table at `0x140c37bd0`, WildStar64.exe 16042). NexusForever answers a character the session does not own with
  `Failed`, which is what `failed/0` is for.

  FailedCharacterInWorld is the one that says to try again: "Your account has another character
  still in the world. Please try again in a minute."
  """

  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @codes %{failed_rename: 1, failed: 2, failed_disabled: 3, failed_character_in_world: 4}

  defstruct result: :failed

  @type result :: :failed_rename | :failed | :failed_disabled | :failed_character_in_world
  @type t :: %__MODULE__{result: result()}

  @impl true
  def opcode, do: :server_character_select_fail

  @doc "A refusal because the character is not available to this session."
  @spec failed() :: t()
  def failed, do: %__MODULE__{result: :failed}

  @doc "A refusal for now: a character of the account is not out of the world yet, as far as the database knows."
  @spec in_world() :: t()
  def in_world, do: %__MODULE__{result: :failed_character_in_world}

  @doc "The numeric result code."
  @spec code(result()) :: non_neg_integer()
  def code(result), do: Map.fetch!(@codes, result)

  @impl true
  @spec write(t(), PacketWriter.t()) :: {:ok, PacketWriter.t()}
  def write(%__MODULE__{result: result}, writer) do
    writer =
      writer
      |> PacketWriter.write_bits(code(result), 3)
      |> PacketWriter.flush_bits()

    {:ok, writer}
  end
end
