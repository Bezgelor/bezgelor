defmodule BezgelorProtocol.FixedCamera do
  @moduledoc """
  The client's camera after a fall out of the world.

  A client whose player is below the lowest ground of the map, with no ground above to put them on, leaves its
  camera where it is and says so (`Packets.World.ClientGameCameraConstrained`). From then on the camera does not
  follow the player: not after a teleport, not in another world, and not with another character of the same client.
  It follows them again when the server says that the player is alive, ServerResurrectionShow with `dead` 0 (what
  a player who wakes up is sent), which does nothing else to a player who is alive.

  So the server says it to a player who arrives after such a report (`arrived/2`), and to one who logs in: the
  camera may have been left by the character the client played before.
  """
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerResurrectionShow

  @key :camera_fixed

  @doc "The client reported that its camera no longer follows the player."
  @spec reported(map()) :: map()
  def reported(session), do: Map.put(session, @key, true)

  @doc "Has the client reported it, and not been told since that the player is alive?"
  @spec fixed?(map()) :: boolean()
  def fixed?(session), do: Map.get(session, @key, false)

  @doc """
  The player has arrived somewhere (a world entry, a teleport within the world), alive: what lets the camera follow
  them again, if it does not or may not (`login?`), and the session after it.
  """
  @spec arrived(map(), boolean()) :: {[{atom(), binary()}], map()}
  def arrived(session, login? \\ false) do
    if login? or fixed?(session),
      do: {[alive()], Map.delete(session, @key)},
      else: {[], session}
  end

  defp alive do
    {:ok, writer} =
      ServerResurrectionShow.write(%ServerResurrectionShow{dead: false}, PacketWriter.new())

    {ServerResurrectionShow.opcode(), PacketWriter.to_binary(writer)}
  end
end
