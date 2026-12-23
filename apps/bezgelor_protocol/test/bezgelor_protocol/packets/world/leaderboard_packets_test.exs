defmodule BezgelorProtocol.Packets.World.LeaderboardPacketsTest do
  @moduledoc """
  The Leaderboards window's messages (`Packets.World.Leaderboard`). The request bytes are what the
  client's own pack functions (0x1400a2be0, 0x1400a2ca0) write.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{Leaderboard, ServerLeaderboardPve, ServerLeaderboardPvp}

  # FILETIME 134000000000000000, 0x01DC104A3FE70000
  @made_at ~U[2025-08-18 14:13:20Z]

  defp bytes(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    writer |> PacketWriter.to_binary() |> Base.encode16(case: :lower)
  end

  test "the requests as the client packs them" do
    assert Leaderboard.read(:client_leaderboard_pvp_request, <<0x03>>) == {:ok, %{type: 3}}

    assert Leaderboard.read(:client_leaderboard_pve_request, Base.decode16!("970800003000000000")) ==
             {:ok, %{type: 7, matching_game_map_id: 137, prime_level: 3}}
  end

  test "a board of the other kind, one the client does not have and a short request are refused" do
    assert {:error, {:unknown_board, 7}} =
             Leaderboard.read(:client_leaderboard_pvp_request, <<7>>)

    assert {:error, {:unknown_board, 0}} =
             Leaderboard.read(:client_leaderboard_pve_request, <<0::72>>)

    assert {:error, {:unknown_board, 10}} =
             Leaderboard.read(:client_leaderboard_pve_request, <<10, 0::64>>)

    assert {:error, _} = Leaderboard.read(:client_leaderboard_pve_request, <<7>>)
    assert {:error, _} = Leaderboard.read(:client_leaderboard_pvp_request, <<>>)
  end

  test "the answers: the board, when it was made, no rows" do
    assert bytes(%ServerLeaderboardPvp{type: 3, made_at: @made_at}) ==
             "030070fea304c11d0000000000"

    assert bytes(%ServerLeaderboardPve{
             type: 7,
             matching_game_map_id: 137,
             prime_level: 3,
             made_at: @made_at
           }) == "9708000030000000000070fea304c11d0000000000"
  end
end
