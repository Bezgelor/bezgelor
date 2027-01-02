defmodule BezgelorWorld.Handler.HousingHandler.Macros do
  @moduledoc false

  # `message Name, :opcode`: a handler module for one client message.
  defmacro message(name, opcode) do
    quote do
      defmodule unquote(name) do
        @moduledoc false
        @behaviour BezgelorProtocol.Handler

        @impl true
        def handle(payload, state),
          do: BezgelorWorld.Handler.HousingHandler.handle(unquote(opcode), payload, state)
      end
    end
  end
end

defmodule BezgelorWorld.Handler.HousingHandler do
  @moduledoc """
  The client's housing messages (NexusForever `Handler/Housing`, 19 handlers,
  and what it leaves empty or unregistered: plug updates, edit mode, rename,
  neighbours). Each is parsed by `Packets.World.ClientHousing`, checked for a
  player in the world, and handed to:

  - the residence's zone instance (`Zone.HousingHooks`) for what changes the
    residence the player is in: decor, crate all, remodel, interior wallpaper,
    flags, plugs, edit mode, rename;
  - `BezgelorWorld.Housing` for what happens in the player's connection:
    privacy, visits, take me home, the random residence and community
    lists, the plug vendor list, an item put in the crate;
  - `BezgelorWorld.Housing.Neighbours` for neighbours and roommates.
  """

  import BezgelorWorld.Handler.HousingHandler.Macros

  alias BezgelorProtocol.Packets.World.{ClientHousing, ServerItemError}
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.Housing
  alias BezgelorWorld.Housing.Neighbours

  require Logger

  message(Privacy, :client_housing_residence_privacy_level)
  message(DecorUpdate, :client_housing_decor_update)
  message(AddItemToCrate, :client_housing_add_item_to_crate)
  message(CrateAll, :client_housing_crate_all_decor)
  message(Remodel, :client_housing_remodel)
  message(InteriorWallpaper, :client_housing_change_interior_wallpaper)
  message(FlagsUpdate, :client_housing_flags_update)
  message(PlugUpdate, :client_housing_plug_update)
  message(NeighbourInvite, :client_housing_neighbour_invite)
  message(NeighbourInviteResponse, :client_housing_neighbour_invite_response)
  message(NeighbourEvict, :client_housing_neighbour_evict)
  message(NeighbourSetPermission, :client_housing_neighbour_set_permission)
  message(VendorList, :client_housing_vendor_list)
  message(Rename, :client_housing_rename_property)
  message(RandomList, :client_housing_request_random_residence_list)
  message(RandomCommunityList, :client_housing_request_random_community_list)
  message(TakeMeHome, :client_housing_take_me_home)
  message(Visit, :client_housing_visit)
  message(EditMode, :client_housing_edit_mode)
  message(DoorInteraction, :client_housing_door_interaction)
  message(PlaceDecor, :client_housing_place_decor)

  @doc false
  def handle(opcode, payload, state) do
    with {:ok, message} <- ClientHousing.read(opcode, payload),
         %{id: cid} = character when is_integer(cid) <- state.session_data[:character],
         true <- state.session_data[:entity_guid] != nil do
      Logger.metadata(character_id: cid, character: character.name)
      Logger.debug("[Housing] #{opcode} from #{character.name}: #{inspect(message, limit: 12)}")
      run(opcode, message, state)
    else
      {:error, reason} ->
        Logger.warning("[Housing] could not read #{opcode}: #{inspect(reason)}")
        {:ok, state}

      _ ->
        arriving(opcode, payload, state)
    end
  end

  # The client has the house before it has entered the world (the plugs come with the map entry) and
  # reports its doors then, once: the residence it is loading into takes the report.
  defp arriving(:client_housing_place_decor, payload, state) do
    with %{id: _, name: _} = character <- state.session_data[:character],
         %{world_id: world_id} <- state.session_data[:spawn_location],
         {:ok, request} <- ClientHousing.read(:client_housing_place_decor, payload) do
      Housing.arriving_request(
        world_id,
        state.session_data[:instance_id],
        character,
        {:place_decor, request}
      )
    else
      other ->
        Logger.warning(
          "[Housing] a door report while loading is dropped: #{inspect(other, limit: 5)}"
        )
    end

    {:ok, state}
  end

  defp arriving(opcode, _payload, state) do
    Logger.warning("[Housing] #{opcode} outside the world")
    {:ok, state}
  end

  defp run(:client_housing_residence_privacy_level, %{privacy_level: level}, state),
    do: reply(Housing.set_privacy(state.session_data, level), state)

  defp run(:client_housing_decor_update, %{operation: op, decor: decor}, state),
    do: zone(state, {:decor_update, op, decor})

  defp run(:client_housing_add_item_to_crate, %{item_guid: guid}, state) do
    session = state.session_data

    case Access.check_item(session, session.character.id, guid) do
      :ok ->
        add_item_to_crate(guid, state)

      {:error, reason} ->
        refused(guid, reason, state)
        reply([%ServerItemError{item_guid: guid, error_code: reason}], state)
    end
  end

  defp run(:client_housing_crate_all_decor, %{residence: residence}, state),
    do: zone(state, {:crate_all, residence})

  defp run(:client_housing_remodel, request, state), do: zone(state, {:remodel, request})

  defp run(:client_housing_change_interior_wallpaper, request, state),
    do: zone(state, {:interior_wallpaper, request})

  defp run(:client_housing_flags_update, request, state), do: zone(state, {:flags, request})
  defp run(:client_housing_plug_update, request, state), do: zone(state, {:plug, request})

  defp run(:client_housing_edit_mode, %{enabled: enabled}, state),
    do: zone(state, {:edit_mode, enabled})

  defp run(:client_housing_rename_property, %{residence: residence, name: name}, state),
    do: reply(Housing.rename(state.session_data, residence, name), state)

  defp run(:client_housing_neighbour_invite, %{residence: identity, name: name}, state),
    do: reply(Neighbours.invite(state.session_data, name, identity), state)

  defp run(:client_housing_neighbour_invite_response, %{accept: accept}, state),
    do: reply(Neighbours.respond(state.session_data, accept), state)

  defp run(:client_housing_neighbour_evict, %{residence: identity, name: name}, state),
    do: reply(Neighbours.evict(state.session_data, name, identity), state)

  defp run(
         :client_housing_neighbour_set_permission,
         %{residence: identity, name: name, permission: p},
         state
       ),
       do: reply(Neighbours.set_permission(state.session_data, name, identity, p), state)

  defp run(:client_housing_vendor_list, _request, state), do: reply(Housing.vendor_list(), state)

  defp run(:client_housing_request_random_residence_list, _request, state),
    do: reply(Housing.random_list(state.session_data), state)

  defp run(:client_housing_request_random_community_list, _request, state),
    do: reply(Housing.random_community_list(), state)

  defp run(:client_housing_take_me_home, _request, state) do
    {packets, state} = Housing.take_me_home(state)
    reply(packets, state)
  end

  defp run(:client_housing_visit, request, state) do
    {packets, state} = Housing.visit(state, request)
    reply(packets, state)
  end

  # ClientHousingPlaceDecor (0x04E6): decor id, decor info, operation, a position and
  # a rotation. NexusForever reads it and never acts on it; decor is placed with
  # ClientHousingDecorUpdate. The client reports the decor it attached itself (the house's door, outside and inside): the zone
  # spawns the door's unit there (`Zone.HousingDoors`).
  defp run(:client_housing_place_decor, request, state), do: zone(state, {:place_decor, request})

  # The player used the door: to the other side (`Zone.HousingDoors`).
  defp run(:client_housing_door_interaction, request, state), do: zone(state, {:door, request})

  defp add_item_to_crate(guid, state) do
    case Housing.add_item_to_crate_packets(state.session_data, guid) do
      {:ok, packets} ->
        reply(packets, state)

      # Refused after the item was taken: it was given back, maybe under a new guid. The client is told of
      # the delete and of the item it gets back, so its bags match the server's and the item can be used.
      {:error, reason, packets} ->
        refused(guid, reason, state)
        reply(packets, state)

      # No residence yet (below the housing level): the item stays in the bags and the player is told.
      {:error, :no_residence} ->
        refused(guid, :no_residence, state)
        reply([Housing.not_a_homeowner()], state)

      {:error, reason} ->
        refused(guid, reason, state)
        {:ok, state}
    end
  end

  defp refused(guid, reason, state) do
    Logger.warning(
      "[Housing] #{state.session_data[:character_name]} add item #{guid} to crate refused: #{inspect(reason)}"
    )
  end

  # Packet structs and already encoded `{opcode, payload}` (a teleport's).
  defp reply([], state), do: {:ok, state}

  defp reply(packets, state) do
    encoded =
      Enum.map(packets, fn
        {opcode, payload} when is_atom(opcode) and is_binary(payload) -> {opcode, payload}
        packet -> Housing.encode(packet)
      end)

    {:reply_multi_world_encrypted, encoded, state}
  end

  defp zone(state, request) do
    Housing.zone_request(state.session_data, request)
    {:ok, state}
  end
end
