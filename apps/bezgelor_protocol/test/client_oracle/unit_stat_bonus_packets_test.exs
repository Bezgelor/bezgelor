defmodule BezgelorProtocol.ClientOracle.UnitStatBonusPacketsTest do
  @moduledoc "ServerUnitStatBonus (0x093D) against the client's own unpack function (0x140097690)."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerUnitStatBonus

  test "a unit id, a stat of 5 bits and two floats, read whole by the client" do
    for value <- [0, 1, 2.0] do
      payload =
        ClientOracle.encode(ServerUnitStatBonus, %ServerUnitStatBonus{
          unit_id: 0x2000_000A,
          stat: 21,
          value: value
        })

      assert byte_size(payload) == 13
      assert {:ok, %{consumed_bits: 101}} = ClientOracle.unpack(:server_unit_stat_bonus, payload)
      assert :ok = ClientOracle.accepts?(:server_unit_stat_bonus, payload)

      assert {:error, _} =
               ClientOracle.accepts?(:server_unit_stat_bonus, binary_part(payload, 0, 12))
    end
  end
end
