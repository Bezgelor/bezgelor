defmodule BezgelorWorld.Handler.InspectHandler do
  @moduledoc """
  ClientInspectPlayerRequest (0x0552): the player inspects another player, and is answered with
  that player's equipped items (ServerInspectPlayerResponse), as NexusForever's
  `ClientInspectPlayerRequestHandler` does: the items of the Equipped location, the unit id
  echoed. A unit that is no player in the inspector's zone instance, or not friendly to them, gets no answer: the
  client's window opens for friendly players only.

  The inspect window shows more than the items: assault and support power, critical hits, armor and the other
  attributes, which the client works out from the unit's properties. For another player it has only the maximum health
  and shield, so the properties go out first (ServerEntityPropertiesUpdate). NexusForever sends every property of a
  player to everybody in range; here the one who inspects gets them, as they are at that moment, with the default of
  each property the player does not have.

  The zone says which character the unit is and what its properties are (`BezgelorWorld.Zone.Instance.inspected/3`, the
  players it holds); the items come from the database (`BezgelorDb.Inventory`).
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader

  alias BezgelorProtocol.Packets.World.{
    ClientInspectPlayerRequest,
    NetworkItem,
    ServerEntityPropertiesUpdate,
    ServerInspectPlayerResponse
  }

  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  @impl true
  def handle(payload, state) do
    case ClientInspectPlayerRequest.read(PacketReader.new(payload)) do
      {:ok, %{unit_id: unit_id}, _reader} -> inspect_unit(unit_id, state)
      {:error, reason} -> {:error, reason}
    end
  end

  defp inspect_unit(unit_id, state) do
    session = state.session_data

    with world_id when not is_nil(world_id) <- session[:world_id],
         {:ok, character_id, properties} <-
           inspected(world_id, session[:instance_id] || 1, unit_id, session[:entity_guid]) do
      InventoryHandler.reply(
        [
          %ServerEntityPropertiesUpdate{unit_id: unit_id, properties: properties},
          response(unit_id, character_id)
        ],
        state
      )
    else
      _ ->
        Logger.debug("[Inspect] unit #{unit_id} is no friendly player here")
        {:ok, state}
    end
  end

  defp inspected(world_id, instance_id, unit_id, by) do
    ZoneInstance.inspected({world_id, instance_id}, unit_id, by)
  catch
    :exit, _reason -> :error
  end

  @doc "ServerInspectPlayerResponse for unit `unit_id`: the equipped items of `character_id`."
  @spec response(non_neg_integer(), integer()) :: struct()
  def response(unit_id, character_id) do
    items =
      character_id
      |> BezgelorDb.Inventory.get_items(:equipped)
      |> Enum.map(&NetworkItem.from_db/1)

    %ServerInspectPlayerResponse{unit_id: unit_id, items: items}
  end
end
