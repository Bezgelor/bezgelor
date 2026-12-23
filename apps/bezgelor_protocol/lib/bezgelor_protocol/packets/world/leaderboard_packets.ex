defmodule BezgelorProtocol.Packets.World.Leaderboard do
  @moduledoc """
  The Leaderboards window: ClientLeaderboardPvpRequest (0x0799), ClientLeaderboardPveRequest
  (0x079A) and their answers, ServerLeaderboardPvp (0x057A) and ServerLeaderboardPve (0x0579;
  `docs/community/protocol/families/social-info.md`).

  Requests: PvP is the board, 4 bits; PvE is the board, 4 bits, the MatchingGameMap id and the prime
  level, 32 bits each. Boards (`LeaderboardLib.CodeEnumLeaderboardType`): 0 the 3v3 arena, 1 to 6 the
  battlegrounds by class, 7 dungeons, 8 group and 9 solo expeditions.

  Both answers name the board they are for, then the time it was made and its rows. That time is
  what NexusForever calls `NextUpdateTime`, a Windows FILETIME. The client (build 16042) adds an hour
  to it (0x1404d3820, 0x14076d660): until then the board is ready and the window shows "Next update in
  ..."; after that, and for a time of 0, it is stale, and the window stays on its loading screen and
  asks again. The client takes a board with no rows (0x1400a31f0, 0x1400a3480): the list is empty and
  the player is unranked.
  """

  alias BezgelorProtocol.PacketReader

  @pvp 0..6
  @pve 7..9

  @doc "Parse a request: the board, and for a PvE one its map and prime level."
  @spec read(:client_leaderboard_pvp_request | :client_leaderboard_pve_request, binary()) ::
          {:ok, map()} | {:error, term()}
  def read(:client_leaderboard_pvp_request, payload) do
    with {:ok, type, _r} <- PacketReader.read_bits(PacketReader.new(payload), 4),
         true <- type in @pvp or {:error, {:unknown_board, type}},
         do: {:ok, %{type: type}}
  end

  def read(:client_leaderboard_pve_request, payload) do
    with {:ok, type, r} <- PacketReader.read_bits(PacketReader.new(payload), 4),
         true <- type in @pve or {:error, {:unknown_board, type}},
         {:ok, map_id, r} <- PacketReader.read_bits(r, 32),
         {:ok, prime_level, _r} <- PacketReader.read_bits(r, 32),
         do: {:ok, %{type: type, matching_game_map_id: map_id, prime_level: prime_level}}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerLeaderboardPvp do
  @moduledoc """
  ServerLeaderboardPvp (0x057A): a PvP board with no rows, made at `made_at`
  (`BezgelorProtocol.Packets.World.Leaderboard`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.Packets.World.ServerAchievementList
  alias BezgelorProtocol.PacketWriter

  @enforce_keys [:type, :made_at]
  defstruct [:type, :made_at]

  @impl true
  def opcode, do: :server_leaderboard_pvp

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.type, 4)
     |> PacketWriter.write_bits(ServerAchievementList.filetime(p.made_at), 64)
     |> PacketWriter.write_bits(0, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerLeaderboardPve do
  @moduledoc """
  ServerLeaderboardPve (0x0579): a PvE board with no rows, for one map and prime level, made at
  `made_at` (`BezgelorProtocol.Packets.World.Leaderboard`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.Packets.World.ServerAchievementList
  alias BezgelorProtocol.PacketWriter

  @enforce_keys [:type, :matching_game_map_id, :prime_level, :made_at]
  defstruct [:type, :matching_game_map_id, :prime_level, :made_at]

  @impl true
  def opcode, do: :server_leaderboard_pve

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.type, 4)
     |> PacketWriter.write_bits(p.matching_game_map_id, 32)
     |> PacketWriter.write_bits(p.prime_level, 32)
     |> PacketWriter.write_bits(ServerAchievementList.filetime(p.made_at), 64)
     |> PacketWriter.write_bits(0, 32)}
  end
end
