defmodule BezgelorProtocol.Handler.VehicleDisembarkHandler do
  @moduledoc """
  Handles ClientVehicleDisembark (0x01AF): the player leaves its mount
  (NexusForever ClientVehicleDisembarkHandler -> Player.Dismount). The client
  sends it twice when a mounted player summons another mount; the zone
  ignores it when the player isn't mounted. A player in the middle of a fall can take its speed along
  (`BezgelorProtocol.Falling`, `Mounts.dismount/2`).
  """

  @behaviour BezgelorProtocol.Handler
  @compile {:no_warn_undefined, [BezgelorWorld.Zone.Instance]}

  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  @impl true
  def handle(_payload, state) do
    session = state.session_data

    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      ZoneInstance.dismount({world_id, session[:instance_id] || 1}, guid, BezgelorProtocol.Falling.speed(session))
    end

    {:ok, state}
  end
end
