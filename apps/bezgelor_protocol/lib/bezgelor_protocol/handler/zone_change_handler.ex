defmodule BezgelorProtocol.Handler.ZoneChangeHandler do
  @moduledoc """
  Handles ClientZoneChange packets (opcode 0x063A).

  Sent by the client when crossing zone boundaries. Contains the previous
  and new zone IDs.

  ## Packet Structure (from NexusForever)

  - PreviousZoneId: 15 bits
  - NewZoneId: 15 bits

  NexusForever ignores this packet: it finds the WorldZone from its map files
  (`WorldEntity.UpdateZone` -> `Player.OnZoneUpdate`). So does the server where it
  has the world's zone map (`BezgelorProtocol.WorldZone`): the report is compared
  with the map, logged when it differs, and taken only for a subzone of the map's
  zone (an interior the terrain doesn't show). Without a zone map the client's
  report is used for the same bookkeeping (`BezgelorProtocol.WorldZone.entered/2`):
  the session's WorldZone (saved at logout, used for trigger volumes), the zone's
  trigger volumes, `QuestManager.ObjectiveUpdate(EnterZone, zoneId)` in the zone
  instance (for the zone and its parent zones, which also starts server-started
  communicator calls for the zone: `BezgelorWorld.Zone.PlayerQuests.zone_entered/4`),
  and the zone's path episode (`BezgelorWorld.Zone.PlayerPaths.zone_changed/2`).
  NexusForever's "New Zone" chat line and zone tutorial aren't sent.
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.{HeldCalls, PacketReader, WorldZone}

  require Logger

  @impl true
  def handle(payload, state) do
    reader = PacketReader.new(payload)

    with {:ok, previous_zone_id, reader} <- PacketReader.read_bits(reader, 15),
         {:ok, new_zone_id, _reader} <- PacketReader.read_bits(reader, 15) do
      state = WorldZone.reported(state, previous_zone_id, new_zone_id)
      release_held_calls(state, new_zone_id)
    else
      {:error, reason} ->
        Logger.warning("[ZoneChange] Failed to parse: #{inspect(reason)}")
        {:ok, state}
    end
  end

  # After an in-world teleport the communicator calls wait for the client to report the zone the server
  # has it in (`BezgelorProtocol.HeldCalls`): now they go, as the handler's reply. (Cast to the connection
  # they went behind what already waited there, a quest's Mentioned behind its Accepted.)
  defp release_held_calls(state, zone_id) do
    {calls, session} = HeldCalls.zone_reported(state.session_data, zone_id)

    state = %{state | session_data: session}
    if calls == [], do: {:ok, state}, else: {:reply_multi, calls, state}
  end
end
