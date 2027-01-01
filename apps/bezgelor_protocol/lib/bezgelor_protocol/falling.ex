defmodule BezgelorProtocol.Falling do
  @moduledoc """
  How fast the player falls, by its client: every movement packet (`ClientEntityCommand`) says the velocity and the
  StateFlags of the unit it moves, the mount's while the player rides, when they change. The connection keeps the last
  of each (`session_data.velocity`, `session_data.move_state`).

  Seen from a client of build 16042 (2026-12-26), all in Walk mode: the flags have 0x04 in the air (0x04, 0x06, 0x16),
  and 0x100 in its place on the ground, also on a slope of 40 degrees ridden down at 17 m/s downwards. Swimming and
  sliding were not recorded; the client's default states for them (0x280, 0x480) have no 0x04.
  """

  import Bitwise

  alias BezgelorProtocol.Packets.World.ClientEntityCommand

  @in_the_air 0x04
  # Slower than this a stop in the air is not seen; nothing falls faster (m/s downwards). Designed.
  @slowest 5.0
  @fastest 90.0

  @doc "Keep what the packet says of the velocity and the state."
  @spec note(map(), ClientEntityCommand.t()) :: map()
  def note(%{session_data: session} = state, packet) do
    session = keep(session, :velocity, ClientEntityCommand.velocity(packet))
    %{state | session_data: keep(session, :move_state, ClientEntityCommand.state(packet))}
  end

  defp keep(session, _key, nil), do: session
  defp keep(session, key, value), do: Map.put(session, key, value)

  @doc "The speed downwards (m/s), or nil for a player who does not fall."
  @spec speed(map()) :: float() | nil
  def speed(%{velocity: {_x, y, _z}, move_state: flags})
      when is_integer(flags) and band(flags, @in_the_air) != 0 and y <= -@slowest and
             y >= -@fastest,
      do: -y

  def speed(_session), do: nil
end
