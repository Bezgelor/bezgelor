defmodule BezgelorWorld.VendorStand do
  @moduledoc """
  A vendor's unit within reach of a test's player.

  Buying, selling, Sell Junk and buyback need the opened vendor's unit in the player's zone and within
  reach (`BezgelorWorld.Handler.InventoryHandler.run_vendor/5`). A test of a vendor exchange therefore
  opens the shop at a unit its zone holds, not at a made-up guid:

      {shop, state} = VendorStand.open(state, 24_491)
      VendorPurchaseHandler.handle(payload, state)

  `state` is what the handlers take (`%{session_data: session}`). A session that has no zone gets one of
  its own, stopped when the test ends; one that has no position gets the unit's.

  The shop a connection opened lives in the process that opened it. A test that makes the exchange in
  another process calls `stand/2` and opens the shop there with `Vendor.open(creature_id, unit)`.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorWorld.Vendor
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @origin {0.0, 0.0, 0.0}

  @doc "Stand a unit of `creature_id` beside the player and open its shop in this process: `{shop, state}`."
  @spec open(map(), non_neg_integer()) :: {map(), map()}
  def open(state, creature_id) do
    {unit, state} = stand(state, creature_id)
    {:ok, shop} = Vendor.open(creature_id, unit)
    {shop, state}
  end

  @doc "Stand a unit of `creature_id` beside the player: `{unit, state}`, the session knowing where it is."
  @spec stand(map(), non_neg_integer()) :: {non_neg_integer(), map()}
  def stand(%{session_data: session} = state, creature_id) do
    session = in_a_zone(session)
    zone = {session.world_id, session[:instance_id] || 1}
    position = position(session)

    {:ok, unit} = Instance.spawn_creature(zone, 1, position)

    # A zone tick can start a wander between spawning the unit and this update: it stays where it stands.
    :ok =
      Instance.update_creature(zone, unit, fn creature ->
        %{
          creature
          | entity: %{creature.entity | creature_id: creature_id, position: position},
            ai: AI.new(position, wander_enabled: false)
        }
      end)

    {unit, beside(%{state | session_data: session}, unit)}
  end

  @doc "The state with its player standing where `unit` stands (a session without a position gets one)."
  @spec beside(map(), non_neg_integer()) :: map()
  def beside(%{session_data: session} = state, unit) do
    %{entity: %{position: position}} =
      Instance.get_unit({session.world_id, session[:instance_id] || 1}, unit)

    entity =
      case session[:entity] do
        nil ->
          guid = session[:entity_guid] || EntityId.player(session.character_id)
          %Entity{guid: guid, type: :player, name: "Customer", level: 1, position: position}

        entity ->
          %{entity | position: position}
      end

    %{state | session_data: Map.put(session, :entity, entity)}
  end

  defp position(%{entity: %{position: {_, _, _} = position}}), do: position
  defp position(_session), do: @origin

  defp in_a_zone(%{world_id: world_id} = session) when not is_nil(world_id), do: session

  defp in_a_zone(session) do
    world_id = 932_000 + System.unique_integer([:positive])

    case InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Vendor stand"}) do
      {:ok, _} ->
        on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
        Map.merge(session, %{world_id: world_id, instance_id: 1})

      # Another test's zone has the number: take the next.
      {:error, _} ->
        in_a_zone(session)
    end
  end
end
