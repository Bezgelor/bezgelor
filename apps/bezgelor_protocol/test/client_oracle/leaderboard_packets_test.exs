defmodule BezgelorProtocol.ClientOracle.LeaderboardPacketsTest do
  @moduledoc """
  The empty leaderboards, read by the client's own parser: a board with no rows is accepted, cut
  short it is not, and the client has the board, map, prime level and time we sent.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.{ServerLeaderboardPve, ServerLeaderboardPvp}

  # FILETIME 0x01DC104A3FE70000
  @made_at ~U[2025-08-18 14:13:20Z]
  @filetime 0x01DC104A3FE70000

  defp struct_of(%module{} = packet) do
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(module.opcode(), payload)

    assert {:error, _} =
             ClientOracle.accepts?(
               module.opcode(),
               binary_part(payload, 0, byte_size(payload) - 1)
             )

    {:ok, %{struct: struct}} = ClientOracle.unpack(module.opcode(), payload)
    Base.decode16!(struct, case: :mixed)
  end

  test "ServerLeaderboardPvp with no rows, for each board" do
    for type <- 0..6 do
      # (the client's struct: type, padding, time, row count, padding, rows)
      assert <<^type::little-32, _::32, @filetime::little-64, 0::little-32, _::binary>> =
               struct_of(%ServerLeaderboardPvp{type: type, made_at: @made_at})
    end
  end

  test "ServerLeaderboardPve with no rows, for each board" do
    for type <- 7..9 do
      # (type, map, prime level, padding, time, row count, padding, rows)
      assert <<^type::little-32, 137::little-32, 3::little-32, _::32, @filetime::little-64,
               0::little-32, _::binary>> =
               struct_of(%ServerLeaderboardPve{
                 type: type,
                 matching_game_map_id: 137,
                 prime_level: 3,
                 made_at: @made_at
               })
    end
  end
end
