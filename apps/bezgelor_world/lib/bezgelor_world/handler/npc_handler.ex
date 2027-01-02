defmodule BezgelorWorld.Handler.NpcHandler do
  @moduledoc """
  ClientEntityInteract (0x07EA), ported from NexusForever
  `ClientEntityInteractionHandler`:

    * quest objectives for interacting with a visible creature (ActivateEntity,
      TalkTo, TalkToTargetGroup) run in the player's zone instance;
    * TalkTo (0x25) answers `ServerDialogStart`. There is no quest-offer packet:
      the client builds the giver/receiver dialog from Creature2
      questIdGiven/questIdReceive and the quest log it was sent;
    * Vendor (0x31) opens the vendor (`handle_vendor/2`);
    * the taxi types (0x2E FlightPathSettler, 0x2F FlightPathNew, 0x30
      FlightPath) are remembered as the session's `:taxi_vendor`: the client
      opens the taxi map by itself, and its purchase message
      (ClientPurchaseFlightPath, `BezgelorWorld.Handler.TaxiHandler`) doesn't
      name the vendor. The player's unlocked taxi nodes are sent
      (ServerFlightPathUpdate). Any other interaction (e.g. 0x65, sent with
      unit 0 when the taxi map is closed) forgets the vendor;
    * Mail (0x44, a mailbox) opens the client's mailbox window by itself; the
      server sends the inbox mail the connection hasn't had
      (`BezgelorWorld.Mail.Service.mailbox_opened/1`);
    * Bank (0x42, a banker or Depositron) opens the client's bank window by
      itself; the server records the unit as the session's `:bank_unit` once it
      is a banker within reach (`BezgelorWorld.Bank.Access`), which item moves
      into and out of the bank need. Any other interaction, including the
      client's close (type 0x65), closes the bank;
    * HousingMannequin (0x50) opens the client's mannequin window by itself, with the
      costume the home's zone sent for it; the save goes to that zone
      (`BezgelorWorld.Housing.Mannequins`);
    * GuildBank (0x48) opens the client's guild bank window by itself; the server
      records the unit as the session's `:guild_bank_unit`, which the guild bank
      messages need. Any other interaction closes it. The guild registrar (0x46)
      needs nothing from the server: the client opens its window and the
      registration message names the registrar;
    * CommodityMarketplace (0x4B, a commodities broker) and ItemAuctionhouse (0x4C, an
      auctioneer) open the client's exchange windows by themselves; the server records
      the unit as the session's `:market_unit` once it is a broker of that kind within
      reach (`BezgelorWorld.Marketplace.Access`), which listing, buying and selling need;
    * ConvertItem (0x28) and ConvertRep (0x29) open the client's Resource Conversion window by
      themselves; the server records the unit as the session's `:convert_unit` once it offers a
      conversion within reach (`BezgelorWorld.ResourceConversion`), as the Convert message names no unit;
    * None (0x65, unit 0) is the client closing an interaction window (the vendor's
      `Event_CancelVending`, the taxi map, the bank): the remembered units above go and
      nothing is sent. The client's interaction prompt ("F") is its own: it follows the
      client's target at any range, so a vendor still targeted after its window closes
      keeps the prompt (WildStar64.exe 1.7.8.16042, 0x1403971c0: the mouse-over unit, then
      the nearest unit in a 6 m cone, then the target, which has no range check; bez-nsq);
    * other interaction types aren't handled yet, as in NexusForever.
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{
    ClientEntityInteract,
    ServerDialogStart,
    ServerFlightPathUpdate
  }

  alias BezgelorWorld.Taxi
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  @impl true
  def handle(payload, state) do
    case ClientEntityInteract.read(PacketReader.new(payload)) do
      # An instance portal (BezgelorWorld.Instances): in, out, or the game mode dialog.
      {:ok, %{type: type} = packet, _reader} ->
        if type == BezgelorWorld.Instances.interaction_type() do
          case BezgelorWorld.Instances.portal_interact(state, packet.unit_id) do
            {[], state} -> {:ok, state}
            {packets, state} -> {:reply_multi_world_encrypted, packets, state}
          end
        else
          handle_interact(self(), packet, state.session_data)

          {:ok,
           state
           |> remember_taxi_vendor(packet)
           |> remember_bank(packet)
           |> remember_guild_bank(packet)
           |> remember_market(packet)
           |> remember_converter(packet)
           |> remember_stylist(packet)}
        end

      {:error, reason} ->
        Logger.warning("Failed to parse ClientEntityInteract: #{inspect(reason)}")
        {:ok, state}
    end
  end

  @doc """
  Handle an interaction: objectives in the zone, then the reply for its type
  (sent to `connection_pid` as `{:send_packet, packet}`).
  """
  @spec handle_interact(pid(), ClientEntityInteract.t(), map()) :: :ok
  def handle_interact(connection_pid, %ClientEntityInteract{} = packet, session_data) do
    with world_id when not is_nil(world_id) <- session_data[:world_id],
         guid when not is_nil(guid) <- session_data[:entity_guid] do
      ZoneInstance.entity_interact(
        {world_id, session_data[:instance_id] || 1},
        guid,
        packet.unit_id
      )
    end

    cond do
      # A unit the server keeps from this player (`{:hide_creature, _}`) is not on the screen of an
      # honest client: no dialog and no shop.
      MapSet.member?(session_data[:hidden_creatures] || MapSet.new(), packet.unit_id) ->
        Logger.debug("[Interact] unit #{packet.unit_id} is hidden from the player: ignored")

      packet.type == ClientEntityInteract.talk_to() ->
        send(connection_pid, {:send_packet, %ServerDialogStart{dialog_unit_id: packet.unit_id}})

      packet.type == ClientEntityInteract.vendor() ->
        handle_vendor(
          connection_pid,
          packet.unit_id,
          player_zone(session_data),
          session_data[:character_id]
        )

      packet.type == ClientEntityInteract.mail() ->
        # The client opens the mailbox window itself; send any mail it hasn't had.
        with %{id: character_id} <- session_data[:character],
             do: BezgelorWorld.Mail.Service.mailbox_opened(character_id)

      Taxi.interaction?(packet.type) ->
        send(
          connection_pid,
          {:send_packet, %ServerFlightPathUpdate{nodes: Taxi.unlocked_nodes(session_data)}}
        )

      # A window closed: the session's remembered taxi, bank, guild bank and market units
      # go in `handle/2`, and nothing is sent. (The client's F prompt is not ours to clear: it
      # follows the client's own target, bez-nsq.)
      packet.type == ClientEntityInteract.closed() ->
        Logger.debug("[Interact] interaction window closed")

      true ->
        Logger.debug("Unhandled interaction type #{packet.type} with unit #{packet.unit_id}")
    end

    :ok
  end

  # The zone instance the player is in, or nil before world entry.
  defp player_zone(session_data) do
    if session_data[:world_id], do: {session_data[:world_id], session_data[:instance_id] || 1}
  end

  # The guild bank whose window is open (GuildBank, 0x48): the guild bank
  # messages (BezgelorWorld.Handler.GuildHandler) need it. Cleared by any other
  # interaction, including the client's close (type 0x65).
  @guild_bank_interaction 0x48

  defp remember_guild_bank(state, %ClientEntityInteract{type: @guild_bank_interaction, unit_id: unit_id})
       when unit_id != 0,
       do: put_in(state.session_data[:guild_bank_unit], unit_id)

  defp remember_guild_bank(state, _packet), do: update_in(state.session_data, &Map.delete(&1, :guild_bank_unit))

  # The broker or auctioneer whose window is open (cleared by any other interaction).
  defp remember_market(state, %ClientEntityInteract{type: type, unit_id: unit_id}) do
    alias BezgelorWorld.Marketplace.Access

    with kind when kind != nil <- Access.kind(type),
         true <- unit_id != 0,
         {:ok, session} <- Access.open(state.session_data, kind, unit_id) do
      %{state | session_data: session}
    else
      {:error, reason} ->
        Logger.warning("[Marketplace] #{state.session_data[:character_name]} can't open unit #{unit_id}: #{reason}")
        %{state | session_data: Access.close(state.session_data)}

      _ ->
        %{state | session_data: Access.close(state.session_data)}
    end
  end

  # The creature whose Convert window is open (cleared by any other interaction).
  defp remember_converter(state, %ClientEntityInteract{type: type, unit_id: unit_id}) do
    alias BezgelorWorld.ResourceConversion

    with true <- ResourceConversion.interaction?(type) and unit_id != 0,
         {:ok, session} <- ResourceConversion.open(state.session_data, unit_id) do
      %{state | session_data: session}
    else
      {:error, reason} ->
        Logger.warning(
          "[Conversion] #{state.session_data[:character_name]} can't open unit #{unit_id}: #{reason}"
        )

        %{state | session_data: ResourceConversion.close(state.session_data)}

      false ->
        %{state | session_data: ResourceConversion.close(state.session_data)}
    end
  end

  # The banker whose window is open (cleared by any other interaction).
  defp remember_bank(state, %ClientEntityInteract{type: type, unit_id: unit_id}) do
    if type == ClientEntityInteract.bank() and unit_id != 0 do
      case BezgelorWorld.Bank.Access.open(state.session_data, unit_id) do
        {:ok, session} ->
          %{state | session_data: session}

        {:error, reason} ->
          Logger.warning("[Bank] #{state.session_data[:character_name]} can't open unit #{unit_id}: #{reason}")
          %{state | session_data: BezgelorWorld.Bank.Access.close(state.session_data)}
      end
    else
      %{state | session_data: BezgelorWorld.Bank.Access.close(state.session_data)}
    end
  end

  # The stylist the player used last (`BezgelorWorld.Appearance.Stylist`): an interaction of any
  # type with a stylist unit records it, one with another unit clears it. The client's close
  # (unit 0) keeps it, as the order of the window's close and its save is not known.
  defp remember_stylist(state, %ClientEntityInteract{unit_id: 0}), do: state

  # The everyday interactions (talk, vendor, mail, bank, guild bank, taxi, markets) are never a
  # stylist's: no zone lookup for them.
  defp remember_stylist(state, %ClientEntityInteract{type: type})
       when type in [0x25, 0x31, 0x44, 0x42, 0x48, 0x2E, 0x2F, 0x30, 0x4B, 0x4C],
       do: update_in(state.session_data, &Map.delete(&1, :stylist_unit))

  defp remember_stylist(state, %ClientEntityInteract{unit_id: unit_id}) do
    case BezgelorWorld.Interaction.unit(state.session_data, unit_id) do
      {:ok, %{creature_id: creature_id}} when is_integer(creature_id) ->
        if BezgelorWorld.Vendor.stylist?(creature_id),
          do: put_in(state.session_data[:stylist_unit], unit_id),
          else: update_in(state.session_data, &Map.delete(&1, :stylist_unit))

      _ ->
        update_in(state.session_data, &Map.delete(&1, :stylist_unit))
    end
  end

  # The taxi vendor whose map is open (cleared by any other interaction).
  defp remember_taxi_vendor(state, %ClientEntityInteract{type: type, unit_id: unit_id}) do
    if Taxi.interaction?(type) and unit_id != 0,
      do: put_in(state.session_data[:taxi_vendor], unit_id),
      else: update_in(state.session_data, &Map.delete(&1, :taxi_vendor))
  end

  @doc """
  Open a vendor (NexusForever `ClientEntityInteractionHandler.HandleVendor`):
  ServerVendorItemsUpdated from the creature's NexusForever vendor data, see
  `BezgelorWorld.Vendor`, then ServerBuybackItems (`BezgelorWorld.Vendor.buyback_list/1`).
  `zone` is the player's zone instance, where the unit is looked for first; `character_id` the buyer, whose
  unmet requirements the window names.
  """
  @spec handle_vendor(
          pid(),
          non_neg_integer(),
          {non_neg_integer(), non_neg_integer()} | nil,
          integer() | nil
        ) :: :ok
  def handle_vendor(connection_pid, npc_guid, zone \\ nil, character_id \\ nil) do
    creature_id =
      case vendor_unit(npc_guid, zone) do
        %{entity: %{creature_id: id}} when is_integer(id) -> id
        _ -> nil
      end

    case creature_id && BezgelorWorld.Vendor.open(creature_id, npc_guid, character_id) do
      {:ok, packet} ->
        # As retail: the shop, then the whole buyback list, which the client takes as its own.
        send(connection_pid, {:send_packet, packet})
        send(connection_pid, {:send_packet, BezgelorWorld.Vendor.buyback_list()})

      _ ->
        Logger.warning("Creature #{inspect(creature_id)} (unit #{npc_guid}) has no vendor data")
    end

    :ok
  end

  # The vendor's unit: from the player's own zone, so the player does not wait behind the mailboxes of the others;
  # only a unit that zone does not have is searched for in every instance.
  @doc false
  def vendor_unit(npc_guid, zone) do
    (zone && ZoneInstance.get_unit(zone, npc_guid)) ||
      BezgelorWorld.CreatureManager.get_unit(npc_guid)
  end
end
