defmodule BezgelorWorld.Handler.LeaderboardHandler do
  @moduledoc """
  The Leaderboards window asks for a board when it opens and for each one the player picks
  (`BezgelorProtocol.Packets.World.Leaderboard`). No ratings or run times are kept for them yet, so
  each answer is the board asked for with no rows; without one the window never leaves its loading
  screen (issue #1973). Handlers aren't told their opcode, so each message is a module of its own.
  """

  alias BezgelorProtocol.Packets.World.Leaderboard
  alias BezgelorProtocol.PacketWriter

  require Logger

  defmodule Pvp do
    @moduledoc "ClientLeaderboardPvpRequest (0x0799)."
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Packets.World.ServerLeaderboardPvp
    alias BezgelorWorld.Handler.LeaderboardHandler

    @impl true
    def handle(payload, state),
      do:
        LeaderboardHandler.answer(
          :client_leaderboard_pvp_request,
          payload,
          ServerLeaderboardPvp,
          state
        )
  end

  defmodule Pve do
    @moduledoc "ClientLeaderboardPveRequest (0x079A)."
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Packets.World.ServerLeaderboardPve
    alias BezgelorWorld.Handler.LeaderboardHandler

    @impl true
    def handle(payload, state),
      do:
        LeaderboardHandler.answer(
          :client_leaderboard_pve_request,
          payload,
          ServerLeaderboardPve,
          state
        )
  end

  @doc false
  def answer(opcode, payload, board, state) do
    case Leaderboard.read(opcode, payload) do
      {:ok, request} ->
        {:ok, writer} =
          board
          |> struct!(Map.put(request, :made_at, DateTime.utc_now()))
          |> board.write(PacketWriter.new())

        {:reply_world_encrypted, board.opcode(), PacketWriter.to_binary(writer), state}

      {:error, reason} ->
        Logger.warning("Could not parse #{opcode}: #{inspect(reason)}")
        {:ok, state}
    end
  end
end
