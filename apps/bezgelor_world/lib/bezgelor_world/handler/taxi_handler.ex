defmodule BezgelorWorld.Handler.TaxiHandler do
  @moduledoc """
  ClientPurchaseFlightPath (0x00FF): the player picked a destination on a taxi
  vendor's map (`Unit:PurchaseFlightPath`). Not in NexusForever; designed from
  the client (docs/research/2026-10-10-taxis.md).

    1. Refused while dead, teleporting or already on a taxi
       (GenericError EmbarkCannotDoWhileOnTaxi for the latter). A mounted
       player may buy: boarding the taxi dismounts it.
    2. The vendor is the unit of the last taxi interaction
       (`BezgelorWorld.Handler.NpcHandler`, session `:taxi_vendor`): a creature
       of the player's zone instance with a Creature2.taxiNodeId, within
       30 units (else GenericError VendorTooFar).
    3. The route is validated like the client builds it (`BezgelorWorld.Taxi.plan/3`:
       connected hops from the vendor's node, one world, unlocked nodes of the
       player's faction) and priced as the client shows it.
    4. Every hop needs a flight spline (GenericError EmbarkNoSplineForTaxi).
    5. Credits: GenericError VendorNotEnoughCash when short; otherwise the price
       is taken (ServerCombatReward with the new total).
    6. The taxi map closes (ServerInteractionChange for the vendor) and the
       flight starts (`BezgelorProtocol.TaxiFlight`): the player rides a taxi
       vehicle along the route (`BezgelorWorld.Zone.TaxiVehicle`). Fallbacks
       in `config :bezgelor_world, taxi_flight:` - `:spline` flies the
       player's own unit along the route instead (the flight before the taxi
       vehicle), `:teleport` teleports the player to the destination node at
       once (`BezgelorProtocol.Teleport`).

  Invalid routes (a client wouldn't send them) are logged and dropped without
  a reply, like NexusForever's InvalidPacketValueException.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorDb.Characters
  alias BezgelorProtocol.{Connection, PacketReader, PacketWriter, TaxiFlight, Teleport}

  alias BezgelorProtocol.Packets.World.{
    ClientPurchaseFlightPath,
    ServerGenericError,
    ServerInteractionChange
  }

  alias BezgelorWorld.Taxi
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  @credits 1
  @vendor_range 30.0

  @impl true
  def handle(payload, state) do
    case ClientPurchaseFlightPath.read(PacketReader.new(payload)) do
      {:ok, %ClientPurchaseFlightPath{routes: routes}, _} ->
        purchase(routes, state)

      {:error, reason} ->
        Logger.warning("ClientPurchaseFlightPath unreadable: #{inspect(reason)}")
        {:ok, state}
    end
  end

  @doc "Buy and start the flight along TaxiRoute ids `routes`."
  @spec purchase([non_neg_integer()], map()) :: {:ok, map()} | tuple()
  def purchase(routes, state) do
    # The visit that pays the fare must also be the one that departs.
    mode = Application.get_env(:bezgelor_world, :taxi_flight, :vehicle)
    Connection.with_world_lock(state.session_data, fn -> purchase(routes, state, mode) end)
  end

  defp purchase(routes, state, mode) do
    session = state.session_data

    with :ok <- check_free(session),
         {:ok, vendor} <- vendor(session),
         :ok <- check_range(vendor, session),
         {:ok, character} <- character(session),
         ctx = %{
           level: character.level || 1,
           faction_id: character.faction_id,
           unlocked: MapSet.new(Taxi.unlocked_nodes(session))
         },
         {:ok, plan} <- invalid(Taxi.plan(routes, vendor.node, ctx)),
         {:ok, flight} <- flight(plan),
         :ok <- check_credits(character.id, plan.price) do
      rewards = charge(character.id, plan.price)
      close = %ServerInteractionChange{unit_id: vendor.guid}

      Logger.info(
        "#{character.name} bought taxi #{plan.origin} -> #{plan.destination} " <>
          "(routes #{inspect(routes, charlists: :as_lists)}) for #{plan.price} credits"
      )

      # Achievements count both nodes as visited (Progress.Feed).
      Bezgelor.Events.emit(:taxi_flight, %{
        character_id: character.id,
        taxi_node_id: plan.origin,
        destination: plan.destination,
        cost: plan.price
      })

      {flight_packets, state} = depart(state, flight, mode)
      reply(encode(rewards ++ [close]) ++ flight_packets, state)
    else
      {:refuse, reason, error} ->
        Logger.info("Taxi purchase refused: #{inspect(reason)}")
        reply(encode([%ServerGenericError{error: error}]), state)

      {:invalid, reason} ->
        Logger.warning("ClientPurchaseFlightPath #{inspect(routes, charlists: :as_lists)} rejected: #{inspect(reason)}")
        {:ok, state}
    end
  end

  defp check_free(session) do
    cond do
      not Map.get(session, :in_world, false) -> {:invalid, :not_in_world}
      not Connection.owns_world_session?(session) -> {:invalid, :not_in_world}
      # A ghost (a mount is left when the taxi is boarded).
      session[:control_guid] != nil and session[:control_guid] != session[:mount_guid] -> {:invalid, :dead}
      session[:pending_teleport] -> {:invalid, :teleporting}
      TaxiFlight.flying?(session) -> {:refuse, :on_taxi, ServerGenericError.embark_cannot_do_while_on_taxi()}
      true -> :ok
    end
  end

  # The creature of the open taxi map: `%{guid, node, position}`.
  defp vendor(session) do
    with guid when is_integer(guid) <- session[:taxi_vendor],
         world_id when not is_nil(world_id) <- session[:world_id],
         %{entity: %{position: position, creature_id: creature_id}} <-
           ZoneInstance.get_unit({world_id, session[:instance_id] || 1}, guid),
         node when is_integer(node) <- Taxi.vendor_node(creature_id) do
      {:ok, %{guid: guid, node: node, position: position}}
    else
      _ -> {:invalid, {:no_taxi_vendor, session[:taxi_vendor]}}
    end
  end

  defp check_range(vendor, session) do
    case session[:entity] do
      %{position: position} when not is_nil(position) ->
        if distance(position, vendor.position) <= @vendor_range,
          do: :ok,
          else: {:refuse, :too_far, ServerGenericError.vendor_too_far()}

      _ ->
        {:invalid, :no_position}
    end
  end

  # As stored now: level and money change in play.
  defp character(session) do
    case session[:account_id] && Characters.get_character(session[:account_id], session[:character_id]) do
      %{} = character -> {:ok, character}
      _ -> {:invalid, :no_character}
    end
  end

  defp invalid({:ok, _} = ok), do: ok
  defp invalid({:error, reason}), do: {:invalid, reason}

  defp flight(plan) do
    case Taxi.flight(plan) do
      {:ok, flight} -> {:ok, flight}
      {:error, {:no_spline, _} = reason} -> {:refuse, reason, ServerGenericError.embark_no_spline_for_taxi()}
      {:error, reason} -> {:invalid, reason}
    end
  end

  defp check_credits(character_id, price) do
    have = Map.get(BezgelorDb.Inventory.money(character_id), @credits, 0)

    if have >= price,
      do: :ok,
      else: {:refuse, {:credits, have, price}, ServerGenericError.vendor_not_enough_cash()}
  end

  defp charge(_character_id, 0), do: []
  defp charge(character_id, price), do: BezgelorWorld.Vendor.apply_currency(character_id, [{@credits, -price}], :taxi)

  defp depart(state, flight, mode) do
    case mode do
      :teleport ->
        case Teleport.teleport_to_locked(state, Map.put(flight.destination, :source, :taxi)) do
          {:ok, packets, state} -> {packets, state}
          {:error, _reason, packets, state} -> {packets, state}
        end

      # The player's own unit along the splines, without a taxi vehicle.
      :spline ->
        TaxiFlight.start(state, Map.put(flight, :vehicle, nil))

      _vehicle ->
        TaxiFlight.start(state, flight)
    end
  end

  defp encode(packets) do
    Enum.map(packets, fn %module{} = packet ->
      {:ok, writer} = module.write(packet, PacketWriter.new())
      {module.opcode(), PacketWriter.to_binary(writer)}
    end)
  end

  defp reply([], state), do: {:ok, state}
  defp reply(packets, state), do: {:reply_multi_world_encrypted, packets, state}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
