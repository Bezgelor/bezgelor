defmodule BezgelorWorld.Handler.FortuneHandlerTest do
  @moduledoc """
  Opening Madame Fay's Fortunes left the mouse and Escape dead (#2870): the client waits 10 s for
  ServerFortuneCards and then ends the scene without giving the input back. The server answers, and
  answers a coin laid on the table too, although the game is not built.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.PacketRegistry
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Social

  @state %{session_data: %{character_id: 7, in_world: true}}

  defp receive_message(opcode), do: PacketRegistry.lookup(opcode).handle(<<>>, @state)

  test "opening the scene is answered with an empty table, once" do
    # 3 + 3 * 2 + 3 * 32 + 3 bits, all zero: operation 0, "no game is under way".
    empty = <<0::size(14)-unit(8)>>

    assert {:reply_world_encrypted, :server_fortune_cards, ^empty, @state} =
             receive_message(:client_fortune_notify_game)

    # The storefront half of the same click asks for nothing. A ServerFortuneReset here would end
    # the scene the broken way.
    assert receive_message(:client_fortune_notify_storefront) == {:ok, @state}
    refute_received {:"$gen_cast", {:send_packet, _, _}}
  end

  test "a coin laid on the table starts no game, and the player is told that it is kept" do
    assert {:reply_world_encrypted, :server_fortune_reset, <<3>>, @state} =
             receive_message(:client_fortune_start)

    line =
      Social.encode(
        ServerChat.system(
          "Madame Fay's Fortunes cannot be played yet. You keep your Fortune Coin."
        )
      )

    assert_received {:"$gen_cast", {:send_packet, :server_chat, ^line}}
  end
end
