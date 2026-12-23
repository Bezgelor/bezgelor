defmodule BezgelorWorld.Handler.LeaderboardHandlerTest do
  @moduledoc """
  The Leaderboards window (issue #1973): neither request had a handler, so the window stayed on its
  loading screen. The client leaves it when the answer's time is less than an hour old by its own
  clock (0x1404d3820); a time of 0 would keep it there.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.HandlerRegistration

  @hour 3_600 * 10_000_000

  # The client's own request bytes, to the handler registered for them.
  defp ask(opcode, payload) do
    {^opcode, handler} = List.keyfind(HandlerRegistration.registrations(), opcode, 0)
    handler.handle(payload, %{session_data: %{}})
  end

  defp read(payload, sizes) do
    {values, _r} =
      Enum.map_reduce(sizes, PacketReader.new(payload), fn size, r ->
        {:ok, value, r} = PacketReader.read_bits(r, size)
        {value, r}
      end)

    values
  end

  defp ready?(filetime) do
    now = System.os_time(:microsecond) * 10 + 116_444_736_000_000_000
    filetime != 0 and filetime <= now and filetime + @hour >= now
  end

  test "a PvP board is answered with that board, ready and empty" do
    assert {:reply_world_encrypted, :server_leaderboard_pvp, payload, %{}} =
             ask(:client_leaderboard_pvp_request, <<0x03>>)

    assert [3, made_at, 0] = read(payload, [4, 64, 32])
    assert ready?(made_at)
  end

  test "a PvE board is answered for the map and prime level asked for, ready and empty" do
    assert {:reply_world_encrypted, :server_leaderboard_pve, payload, %{}} =
             ask(:client_leaderboard_pve_request, Base.decode16!("970800003000000000"))

    assert [7, 137, 3, made_at, 0] = read(payload, [4, 32, 32, 64, 32])
    assert ready?(made_at)
  end

  test "a request that cannot be read gets no answer" do
    assert {:ok, %{}} = ask(:client_leaderboard_pve_request, <<7>>)
  end
end
