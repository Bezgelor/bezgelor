defmodule BezgelorWorld.Zone.HousingRooms do
  @moduledoc """
  The rooms under the plots of a residence's zone instance: the Protostar Mini-House, the Underground
  Casino and the Ominous Cellar (`BezgelorWorld.Housing.Plugs.room/2`).

  * `used/3`: a player used the unit outside (`:room_door`) or the one in the room (`:room_exit`) and goes to
    the other: the same instance, so the zone tells the player's connection to teleport, as for the house's
    door (`BezgelorWorld.Zone.HousingDoors`), and into the room's own WorldZone (the casino's, the cellar's), out of it
    into the plot's.
  * `put_out/4`: the plug of a plot goes (removed, replaced or out of upkeep), and its units with it: the
    players in its room are put at the residence's entrance.
  * `plot_of/2`: the plot whose room a place is in.

  Logs `[Housing]`; telemetry `[:bezgelor, :housing, :room]` (`action: :enter | :leave | :put_out`).
  """

  alias BezgelorWorld.Housing.{PlugChallenges, Plugs, Rules}
  alias BezgelorWorld.Interaction

  require Logger

  @doc "Player `guid` used unit `unit_id`: through it, when it is a room's door or way out within reach."
  @spec used(map(), non_neg_integer(), non_neg_integer()) :: map()
  def used(%{housing: %{residence: r}} = state, guid, unit_id) do
    with %{
           spawn_def: %{housing: %{kind: kind, plot: index, plug_id: plug}},
           entity: %{position: at}
         }
         when kind in [:room_door, :room_exit] <-
           get_in(state, [:zone_creatures, Access.key(:creatures), unit_id]),
         %{position: from} <- Map.get(state.entities, guid),
         true <- Interaction.within_reach?(from, at),
         %{character: character, connection: connection} <- state.player_info[guid],
         %{} = room <- Plugs.room(plug, facing(r, index)) do
      {action, arrival, zone_id} =
        if kind == :room_door,
          do: {:enter, room.inside, Map.get(room, :zone)},
          else: {:leave, room.outside, BezgelorWorld.Housing.entrance(r).zone_id}

      Logger.info(
        "[Housing] #{character.name} uses the door of plug #{plug} on plot #{index} (#{action})",
        residence_id: r.id
      )

      :telemetry.execute([:bezgelor, :housing, :room], %{count: 1}, %{
        action: action,
        plug_item_id: plug
      })

      send(connection, {:teleport_to, place(state, r, index, arrival, zone_id)})
    end

    state
  end

  def used(state, _guid, _unit_id), do: state

  defp place(state, r, index, {{dx, dy, dz}, yaw}, zone_id) do
    {ax, ay, az} = Plugs.anchor(r.property_info_id, index)

    %{
      world_id: state.zone_id,
      position: {ax + dx, ay + dy, az + dz},
      rotation: {yaw, 0.0, 0.0},
      zone_id: zone_id
    }
  end

  @doc "Plug `plug` of plot `index` of residence `r` goes: the players in its room go to the residence's entrance."
  @spec put_out(map(), map(), non_neg_integer(), non_neg_integer()) :: :ok
  def put_out(state, r, index, plug) do
    for guid <- inside(state, r, index, plug) do
      %{connection: connection, character: character} = state.player_info[guid]

      Logger.info(
        "[Housing] #{character.name} is put out of plug #{plug}'s room on plot #{index}",
        residence_id: r.id
      )

      :telemetry.execute([:bezgelor, :housing, :room], %{count: 1}, %{
        action: :put_out,
        plug_item_id: plug
      })

      send(connection, {:teleport_to, BezgelorWorld.Housing.entrance(r)})
    end

    :ok
  end

  @doc "The players (guids) in the room of plug `plug` on plot `index` of residence `r`."
  @spec inside(map(), map(), non_neg_integer(), non_neg_integer()) :: [non_neg_integer()]
  def inside(state, r, index, plug) do
    for {guid, %{connection: _, character: _}} <- Map.get(state, :player_info, %{}),
        %{position: {_, _, _} = position} <- [Map.get(state.entities, guid)],
        in_room?(r, index, plug, position),
        do: guid
  end

  @doc "The plot of residence `r` whose plug's room `position` is in, or nil."
  @spec plot_of(map(), {number(), number(), number()}) :: non_neg_integer() | nil
  def plot_of(r, position) do
    Enum.find_value(r.plots, fn {index, plot} ->
      if in_room?(r, index, plot.plug_item_id, position), do: index
    end)
  end

  defp in_room?(r, index, plug, position) do
    case Plugs.room(plug, facing(r, index)) do
      nil ->
        false

      room ->
        area = PlugChallenges.area(Plugs.plot_socket_id(r.property_info_id, index))
        Plugs.in_room?(room, Plugs.anchor(r.property_info_id, index), area, position)
    end
  end

  defp facing(r, index), do: Rules.facing(Map.get(r.plots[index] || %{}, :plug_facing))
end
