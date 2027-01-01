defmodule BezgelorProtocol.ClientOracle.FortunePacketsTest do
  @moduledoc """
  Madame Fay's Fortunes (#2870), checked against the client's parser: each packet is accepted whole
  and rejected when cut short.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.{ServerFortuneCards, ServerFortuneReset}

  defp check(opcode, packet) do
    payload = ClientOracle.encode(packet.__struct__, packet)
    assert :ok = ClientOracle.accepts?(opcode, payload)

    assert {:error, _} =
             ClientOracle.accepts?(opcode, binary_part(payload, 0, byte_size(payload) - 1))

    payload
  end

  test "ServerFortuneCards: the empty table, and a game with its cards" do
    # 3 + 3 * 2 + 3 * 32 + 3 bits
    assert byte_size(check(:server_fortune_cards, %ServerFortuneCards{})) == 14

    check(:server_fortune_cards, %ServerFortuneCards{
      operation: 3,
      rarities: [0, 1, 2],
      account_item_ids: [165, 85, 579],
      flipped: [true, false, true]
    })
  end

  test "ServerFortuneReset: 3 bits" do
    assert check(:server_fortune_reset, %ServerFortuneReset{}) == <<3>>
  end
end
