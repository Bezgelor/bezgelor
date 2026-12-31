defmodule BezgelorProtocol.ClientOracle.PrimalMatrixPacketsTest do
  @moduledoc "ServerPrimalMatrixUpdate, checked against the client's own parser."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerPrimalMatrixUpdate

  test "ServerPrimalMatrixUpdate is read whole and rejected cut short" do
    for nodes <- [%{}, %{1 => 1}, %{1 => 1, 13 => 3, 136 => 1}] do
      payload =
        ClientOracle.encode(ServerPrimalMatrixUpdate, %ServerPrimalMatrixUpdate{
          nodes: nodes,
          amp_power: 9
        })

      assert byte_size(payload) == 8 + 5 * map_size(nodes)
      assert :ok = ClientOracle.accepts?(:server_primal_matrix_update, payload)
      cut = binary_part(payload, 0, byte_size(payload) - 1)
      assert {:error, _} = ClientOracle.accepts?(:server_primal_matrix_update, cut)
    end
  end
end
