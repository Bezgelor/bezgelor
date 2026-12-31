defmodule BezgelorProtocol.Packets.World.ServerHoloCryptVoice do
  @moduledoc """
  ServerHoloCryptVoice (0x010D; the name is ours): no payload. The client plays a random line of its
  Holo-Crypt voice bank (GameFormula 1076: random text line 28350, or 29141, the music alone, with
  "Enable Holo-Crypt Voices" off). When it is sent: `BezgelorProtocol.ArrivalVoice`.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []

  @impl true
  def opcode, do: :server_holo_crypt_voice

  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

defmodule BezgelorProtocol.Packets.World.ServerTransmatRecallVoice do
  @moduledoc """
  ServerTransmatRecallVoice (0x00B7; the name is ours): no payload. The client plays a random line of its
  Transmat Recall voice bank (GameFormula 1077: random text line 28349). When it is sent:
  `BezgelorProtocol.ArrivalVoice`.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  defstruct []

  @impl true
  def opcode, do: :server_transmat_recall_voice

  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end
