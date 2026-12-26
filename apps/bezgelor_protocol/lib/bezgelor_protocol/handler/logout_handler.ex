defmodule BezgelorProtocol.Handler.LogoutHandler do
  @moduledoc """
  ClientLogoutRequest (0x00BF): the player asks to log out (`initiated` 1) or
  cancels (0).

  A request is answered with ServerLogoutUpdate and the time the client counts
  down: none in Thayd (122), Illium (2191) or a residence, 30 seconds
  elsewhere (`config :bezgelor_protocol, :logout_countdown_ms`; a testing server
  may set LOGOUT_COUNTDOWN_SECONDS=0). The client then sends ClientLogoutConfirm
  (`BezgelorProtocol.Handler.LogoutConfirmHandler`), which takes the player out
  of the world no earlier than the countdown's end.

  A cancel is not answered: the client has already cleared its own state, and
  the stock interface answers a "cancelled" reply with another cancel.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorData.Housing
  alias BezgelorProtocol.{PacketReader, PacketWriter, WorldZone}
  alias BezgelorProtocol.Packets.World.ServerLogoutUpdate

  require Logger

  @default_countdown_ms 30_000
  @capitals [122, 2191]
  # The home: the zone of all housing (1630), and below it the plot under its sky (1136 "Skymap", the property's own
  # zone in HousingPropertyInfo) and the rooms of the house (1799 "Indoors"), with the zones in them: the client is in
  # one of those at home, never in 1630 itself. The others below 1630 wait: the expeditions (2790), the Underground
  # Casino (6015), the Ominous Cellar (6024).
  @housing 1630
  @home [1136, 1799]

  @impl true
  def handle(payload, state) do
    {:ok, initiated, _reader} = PacketReader.read_bits(PacketReader.new(payload), 1)

    if initiated == 1 do
      delay = delay_ms(state.session_data[:zone_id], state.session_data[:world_id])

      Logger.info(
        "Player logout requested (#{div(delay, 1000)} s, zone #{inspect(state.session_data[:zone_id])})"
      )

      logout = %{due: System.monotonic_time(:millisecond) + delay, token: make_ref()}
      {:ok, writer} = ServerLogoutUpdate.write(%ServerLogoutUpdate{time_till_logout: delay}, PacketWriter.new())

      {:reply_world_encrypted, :server_logout_update, PacketWriter.to_binary(writer),
       put_in(state.session_data[:logout], logout)}
    else
      Logger.debug("Player logout cancelled")
      {:ok, put_in(state.session_data[:logout], nil)}
    end
  end

  @doc """
  The countdown a logout from WorldZone `zone_id` waits. A player who arrived at home may have no zone yet: then the
  residences' world `world_id` tells.
  """
  @spec delay_ms(non_neg_integer() | nil, non_neg_integer() | nil) :: non_neg_integer()
  def delay_ms(zone_id, world_id \\ nil)

  def delay_ms(@housing, _world_id), do: 0

  def delay_ms(zone_id, _world_id) when is_integer(zone_id) and zone_id > 0 do
    if Enum.any?([zone_id | WorldZone.ancestors(zone_id)], &(&1 in @capitals or &1 in @home)),
      do: 0,
      else: countdown_ms()
  end

  def delay_ms(_zone_id, world_id) when is_integer(world_id),
    do: if(world_id == residence_world(), do: 0, else: countdown_ms())

  def delay_ms(_zone_id, _world_id), do: countdown_ms()

  defp residence_world, do: Housing.property_world(Housing.residence_property())

  defp countdown_ms, do: Application.get_env(:bezgelor_protocol, :logout_countdown_ms, @default_countdown_ms)
end
