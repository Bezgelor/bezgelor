defmodule BezgelorProtocol.Handler.LogoutCountdownTest do
  use ExUnit.Case, async: false

  alias BezgelorProtocol.Handler.{LogoutConfirmHandler, LogoutHandler}
  alias BezgelorProtocol.PacketWriter

  test "the countdown is 30 seconds outside a capital unless the server sets another" do
    assert LogoutHandler.delay_ms(nil) == 30_000

    Application.put_env(:bezgelor_protocol, :logout_countdown_ms, 0)
    on_exit(fn -> Application.delete_env(:bezgelor_protocol, :logout_countdown_ms) end)

    assert LogoutHandler.delay_ms(nil) == 0
  end

  # The WorldZones a client is in at home: the plot (1136, 4373 "Skymap") and the house's rooms (1799 "Indoors" and
  # the ten zones below it).
  test "at home there is no countdown, on the plot, in the house, and before the client has told its zone" do
    for zone <- [1630, 1136, 4373, 1799, 412] ++ Enum.to_list(434..442),
        do: assert({zone, LogoutHandler.delay_ms(zone, 1229)} == {zone, 0})

    for zone <- [nil, 0], do: assert({zone, LogoutHandler.delay_ms(zone, 1229)} == {zone, 0})
  end

  test "the expeditions, the casino and the cellar wait, though their zones are under Housing" do
    # Expeditions, Mayday and an airlock of it, Underground Casino, Ominous Cellar, Warplot Buildmap
    for zone <- [2790, 2791, 2792, 6015, 6024, 2272],
        do: assert({zone, LogoutHandler.delay_ms(zone, 1229)} == {zone, 30_000})

    # (Everstar Grove; no zone in another world)
    assert LogoutHandler.delay_ms(1417, 990) == 30_000
    assert LogoutHandler.delay_ms(0, 990) == 30_000
  end

  test "a player in the house logs out at once: the request says 0 ms and the confirm is not kept" do
    state = %{session_data: %{zone_id: 412, world_id: 1229}}
    request = PacketWriter.new() |> PacketWriter.write_bits(1, 1) |> PacketWriter.to_binary()

    assert {:reply_world_encrypted, :server_logout_update, <<0::little-32, _::binary>>, state} =
             LogoutHandler.handle(request, state)

    assert {:reply_world_encrypted, :server_logout, _payload, state} =
             LogoutConfirmHandler.handle(<<>>, state)

    assert state.session_data[:logout] == nil
    refute_received {:logout_due, _token}
  end
end
