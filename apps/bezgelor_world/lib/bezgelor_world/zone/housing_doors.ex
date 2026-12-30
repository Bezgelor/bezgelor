defmodule BezgelorWorld.Zone.HousingDoors do
  @moduledoc """
  The house door in a residence's zone instance (`BezgelorWorld.Housing.Doors`
  has the reasoning).

  * `report/4`: ClientHousingPlaceDecor for the house's door decor: the zone
    spawns the decor's own unit there, Creature2 72338 "Housing Door", bound to
    the door that the client has drawn: created with the reported decor id as its
    `active_prop_id` and the WorldSocket of the house's plot as its `socket_id`,
    as the unit of a sofa or a lamp is (`Zone.HousingProps`). The door is then
    the unit's model: it lights up under the mouse and is used with a click or
    F, for which the client sends ClientHousingDoorInteraction (`interact/3`).
    With only that unit, the client offers F while the mouse is on the door and
    not to a player who walks up to it (a client test, 2026-12-25). So a second
    one stands at the same place: Creature2 47115 "Concealed Door" ("Opening")
    outside and 47118 ("Exiting") inside, bound to nothing, with the generic
    Activate spell (Spell4 1817, 2 s, 3 m) and the invisible model. Using it
    (ClientActivateUnitCast) is the door too: `used/3` runs `interact/3`.
    A different door (a remodel) replaces the units; a door reported at another
    place on the same side of the house replaces that one.
    Where the door can't be told by its id (a decor of the residence has the same
    one, or the plot has no socket), the second unit is the only one.
  * `clear/1`, `put_out/2`: the house was replaced: its doors go, and the players
    inside are put at the residence's entrance.
  * `moved/3`: a player who falls below every house is put back at the house's door.
  * `interact/3`: ClientHousingDoorInteraction: the player moves to the
    other side of the door (the zone tells its connection to teleport; same
    instance, so only the map entry repeats).

  Logs `[Housing]`; telemetry `[:bezgelor, :housing, :door]` (`action: :spawn |
  :use | :refused | :fall`).
  """

  alias BezgelorWorld.Housing.{Doors, Exit, Plugs, Props}
  alias BezgelorWorld.Zone.{Creatures, HousingRooms}

  require Logger

  # The connection takes the player out of the zone to move it; until then it goes on falling.
  @fall_again_ms 5_000

  @doc "The doors the residence zone knows (reported by clients)."
  @spec doors(map()) :: [Doors.door()]
  def doors(state), do: get_in(state, [:housing, :doors]) || []

  @doc "A client reported a decor of the house (ClientHousingPlaceDecor)."
  @spec report(map(), map(), map(), map()) :: map()
  def report(state, r, ctx, request) do
    case Doors.validate(r, request) do
      {:ok, door} -> add(state, r, ctx, door)
      {:error, reason} -> ignored(state, ctx, request, reason)
    end
  end

  # Not every decor the client reports is a door (the other parts have no active prop).
  defp ignored(state, ctx, request, reason) do
    level = if reason in [:not_the_door, :no_active_prop, :preview], do: :debug, else: :warning

    Logger.log(
      level,
      "[Housing] #{ctx.character.name}: ClientHousingPlaceDecor of decor #{inspect(request[:decor_info_id])} ignored (#{reason})"
    )

    state
  end

  defp add(state, r, ctx, door) do
    existing = doors(state)

    # A new door decor (a remodel): the old units go.
    state =
      if existing != [] and Enum.any?(existing, &(&1.decor_info_id != door.decor_info_id)),
        do: clear(state),
        else: state

    if Enum.any?(doors(state), &same?(&1, door)) do
      state
    else
      # One door a side, the latest report: the house may have changed under the same door decor.
      ground = ground(r)
      {_, y, _} = door.position
      inside? = Doors.inside?(y, ground)

      state
      |> remove(fn %{position: {_, old, _}} -> Doors.inside?(old, ground) == inside? end)
      |> spawn_door(r, ctx, door)
    end
  end

  defp ground(r), do: elem(Plugs.anchor(r.property_info_id, 0), 1)

  defp same?(a, b), do: a.decor_id == b.decor_id and close?(a.position, b.position)

  defp close?({ax, ay, az}, {bx, by, bz}),
    do: abs(ax - bx) < 0.5 and abs(ay - by) < 0.5 and abs(az - bz) < 0.5

  defp spawn_door(state, r, ctx, door) do
    {_, y, _} = door.position
    socket = Plugs.plot_socket_id(r.property_info_id, 0)
    bound? = socket > 0 and not is_map_key(r.decor, door.decor_id)

    own =
      if bound? do
        prop = Doors.active_prop(door.decor_info_id)
        [%{creature_id: prop, entity_type: Props.entity_type(prop), active_prop_id: door.decor_id}]
      else
        []
      end

    near = %{creature_id: Doors.unit_creature(y, ground(r)), entity_type: 0, active_prop_id: 0}

    {guids, cs} =
      Enum.flat_map_reduce(own ++ [near], state.zone_creatures, fn unit, cs ->
        spawn_unit(cs, r, door, socket, unit)
      end)

    if guids == [] do
      %{state | zone_creatures: cs}
    else
      Logger.info(
        "[Housing] door of residence #{r.id} reported by #{ctx.character.name}: decor #{door.decor_id} " <>
          "(#{door.decor_info_id}) at #{inspect(door.position)}, units #{Enum.join(guids, " and ")}",
        residence_id: r.id
      )

      :telemetry.execute([:bezgelor, :housing, :door], %{count: 1}, %{action: :spawn})
      door = %{door | guids: guids}
      %{state | zone_creatures: cs, housing: Map.put(state.housing, :doors, doors(state) ++ [door])}
    end
  end

  defp spawn_unit(cs, r, door, socket, unit) do
    {x, y, z} = door.position

    spawn_def =
      Map.merge(unit, %{
        socket_id: socket,
        position: [x, y, z],
        rotation: {elem(BezgelorProtocol.Teleport.to_euler(door.rotation), 0), 0.0, 0.0},
        area_id: 0,
        display_info: Exit.display_info(),
        outfit_info: 0,
        faction1: 0,
        faction2: 0,
        respawn_time_ms: 0,
        designed: true,
        housing: %{residence_id: r.id, decor: door.decor_id, kind: :door}
      })

    case Creatures.spawn_dynamic(cs, spawn_def) do
      {{:ok, guid}, cs} ->
        {[guid],
         Creatures.update(cs, guid, fn c ->
           Map.update(c, :script_flags, %{passive: true}, &Map.put(&1, :passive, true))
         end)}

      {{:error, reason}, cs} ->
        Logger.warning("[Housing] door unit #{unit.creature_id} not spawned: #{inspect(reason)}")
        {[], cs}
    end
  end

  @doc "Forget the doors and remove their units: the house they belong to is gone."
  @spec clear(map()) :: map()
  def clear(state), do: remove(state, fn _door -> true end)

  defp remove(state, fun) do
    {gone, kept} = Enum.split_with(doors(state), fun)
    cs = gone |> Enum.flat_map(& &1.guids) |> Enum.reduce(state.zone_creatures, &Creatures.remove(&2, &1))
    %{state | zone_creatures: cs, housing: Map.put(state.housing, :doors, kept)}
  end

  @doc "Is a player at `position` in the house of residence `r`? (The room under another plot is not the house.)"
  @spec in_house?(map(), {number(), number(), number()}) :: boolean()
  def in_house?(r, {_, y, _} = position), do: Doors.in_house?(y, ground(r)) and HousingRooms.plot_of(r, position) == nil

  @doc "The house of residence `r` was replaced: the players inside it go to the residence's entrance."
  @spec put_out(map(), map()) :: :ok
  def put_out(state, r) do
    for guid <- inside(state, r) do
      %{connection: connection, character: character} = state.player_info[guid]
      Logger.info("[Housing] #{character.name} is put out of residence #{r.id}'s replaced house")
      send(connection, {:teleport_to, BezgelorWorld.Housing.entrance(r)})
    end

    :ok
  end

  @doc "The players (guids) inside the house of residence `r`."
  @spec inside(map(), map()) :: [non_neg_integer()]
  def inside(state, r) do
    ground = ground(r)

    for {guid, %{connection: _, character: _}} <- Map.get(state, :player_info, %{}),
        %{position: {_, y, _} = position} <- [Map.get(state.entities, guid)],
        Doors.inside?(y, ground),
        # (Not whoever is in the room under another plot: that plug stays.)
        HousingRooms.plot_of(r, position) == nil,
        do: guid
  end

  @doc """
  Player `guid` moved to `position`: below every house (`Doors.below_houses?/1`) there is nothing to
  land on, so the player goes to the house's outside door, or to the residence's entrance when the
  zone doesn't know the door.
  """
  @spec moved(map(), non_neg_integer(), {number(), number(), number()}) :: map()
  def moved(%{housing: %{residence: r}} = state, guid, {_, y, _} = position) do
    now = System.monotonic_time(:millisecond)

    with true <- Doors.below_houses?(y),
         %{connection: connection, character: character} = info <- state.player_info[guid],
         true <- now - Map.get(info, :house_fall_at, now - @fall_again_ms) >= @fall_again_ms do
      Logger.warning(
        "[Housing] #{character.name} fell below the house of residence #{r.id} " <>
          "(plug #{r.plots[0] && r.plots[0].plug_item_id}, at #{inspect(position)}): put back at its door"
      )

      :telemetry.execute([:bezgelor, :housing, :door], %{count: 1}, %{action: :fall})
      send(connection, {:teleport_to, above(state, r, position)})
      put_in(state.player_info[guid], Map.put(info, :house_fall_at, now))
    else
      _ -> state
    end
  end

  def moved(state, _guid, _position), do: state

  defp above(state, r, position) do
    case Doors.destination(doors(state), position) do
      {:ok, %{side: :outside, position: place, rotation: rotation}} ->
        %{world_id: state.zone_id, position: place, rotation: rotation, zone_id: nil}

      _ ->
        BezgelorWorld.Housing.entrance(r)
    end
  end

  @doc """
  Player `guid` activated unit `unit_id` (ClientActivateUnit / ClientActivateUnitCast): if it is
  one of a door's units, the player goes through, as with ClientHousingDoorInteraction (the client
  sends that for the door itself; this is the same for the unit that offers F to a player nearby). A unit of
  a room under a plot is `HousingRooms.used/3`'s.
  """
  @spec used(map(), non_neg_integer(), non_neg_integer()) :: map()
  def used(state, guid, unit_id) do
    with true <- Enum.any?(doors(state), &(unit_id in &1.guids)),
         %{character: _, connection: _} = ctx <- get_in(state, [:player_info, guid]) do
      interact(state, ctx, guid)
    else
      _ -> HousingRooms.used(state, guid, unit_id)
    end
  end

  @doc "The player used the door (ClientHousingDoorInteraction): move it to the other side."
  @spec interact(map(), map(), non_neg_integer()) :: map()
  def interact(state, ctx, guid) do
    position = get_in(state, [:entities, guid, Access.key(:position)])

    case position && Doors.destination(doors(state), position) do
      {:ok, %{position: destination, rotation: rotation, side: side}} ->
        Logger.info("[Housing] #{ctx.character.name} uses the house door, to the #{side}")
        :telemetry.execute([:bezgelor, :housing, :door], %{count: 1}, %{action: :use})
        send(ctx.connection, {:teleport_to, %{world_id: state.zone_id, position: destination, rotation: rotation, zone_id: nil}})

      other ->
        Logger.warning("[Housing] #{ctx.character.name}: house door refused (#{inspect(other)})")
        :telemetry.execute([:bezgelor, :housing, :door], %{count: 1}, %{action: :refused})
    end

    state
  end
end
