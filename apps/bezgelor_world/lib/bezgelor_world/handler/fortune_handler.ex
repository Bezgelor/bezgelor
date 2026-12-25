defmodule BezgelorWorld.Handler.FortuneHandler do
  @moduledoc """
  Madame Fay's Fortunes, the card game behind the Fortunes button and Madame Fay's Attendants. The
  game itself is not built: which prizes a coin could win, and how often, is not in the client's
  data. What is built is what the client needs to open the scene and leave it again (#2870).

  The client (WildStar64.exe; addresses are offsets from the image base):

    * `OpenFortunes` (0x3FA280) switches the game's input actions off, starts the scene (0x4D6290),
      sends ClientFortuneNotifyStorefront and ClientFortuneNotifyGame, and waits for
      ServerFortuneCards.
    * With the cards there it shows the scene and its Close button (0x72ABC0). Close and Escape end
      the scene through 0x7294F0, which switches the input actions on again (0x72B120).
    * Without them it gives up after 10 s (0x72807E). That way out does not pass 0x72B120: the
      scene is gone, but the mouse and Escape stay dead until the player logs in again.

  So:

    * `NotifyGame` (0x0793) is answered with an empty ServerFortuneCards, "no game is under way".
      NexusForever's note on the message says it is generally all zeroes at this point.
    * `Start` (0x03D4), a coin laid on the table, is answered with ServerFortuneReset: no game
      begins. No coin is taken, and a line in chat says so. The value is 3, the only one a client
      that waits for its game acts on (0x72920D).
  """

  defmodule NotifyGame do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Packets.World.ServerFortuneCards
    alias BezgelorProtocol.PacketWriter

    @impl true
    def handle(_payload, state) do
      {:ok, writer} = ServerFortuneCards.write(%ServerFortuneCards{}, PacketWriter.new())
      {:reply_world_encrypted, :server_fortune_cards, PacketWriter.to_binary(writer), state}
    end
  end

  defmodule Start do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Packets.World.Chat.ServerChat
    alias BezgelorProtocol.Packets.World.ServerFortuneReset
    alias BezgelorProtocol.PacketWriter
    alias BezgelorWorld.Social

    @impl true
    def handle(_payload, state) do
      line =
        ServerChat.system(
          "Madame Fay's Fortunes cannot be played yet. You keep your Fortune Coin."
        )

      Social.send_to_connection(self(), line)

      {:ok, writer} = ServerFortuneReset.write(%ServerFortuneReset{}, PacketWriter.new())
      {:reply_world_encrypted, :server_fortune_reset, PacketWriter.to_binary(writer), state}
    end
  end
end
