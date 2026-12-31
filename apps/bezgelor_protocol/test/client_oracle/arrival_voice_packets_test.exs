defmodule BezgelorProtocol.ClientOracle.ArrivalVoicePacketsTest do
  @moduledoc "The voice messages of a Holo-Crypt wake and a Transmat Recall, checked against the client's parser."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.{ServerHoloCryptVoice, ServerTransmatRecallVoice}

  test "ServerHoloCryptVoice and ServerTransmatRecallVoice have no payload" do
    for {opcode, packet} <- [
          server_holo_crypt_voice: %ServerHoloCryptVoice{},
          server_transmat_recall_voice: %ServerTransmatRecallVoice{}
        ] do
      assert <<>> = payload = ClientOracle.encode(packet.__struct__, packet)
      assert :ok = ClientOracle.accepts?(opcode, payload)
    end
  end
end
