defmodule BezgelorWorld.VehicleRoutes do
  @moduledoc """
  The route a quest vehicle flies with its rider (bez-2m8): "Jump into the Stinger ... and
  travel to Tempest Refuge" (4767), the Hoverbikes of Wayfarer's Passage, the Greenbough
  Guardian to Woodhaven, the city tours.

  These vehicles are Taxis (EntityType 9) whose client never gets out by itself
  (`BezgelorWorld.Zone.VehicleSeats`). No client table names their route; the client's
  Spline2 table holds splines nothing else uses that start at the vehicle and end where its
  quest goes next, or, for a ride of no quest, in the zone that the question of the unit it is
  boarded from names. `tools/vehicle_routes/generate.py` matches them (derived; where
  the rider is let off in the air a guess, or reference when a recording shows it) or designs a path (a guess) into
  `priv/data/vehicle_routes.json`; the rules are in its docstring and the numbers in
  docs/research/2026-10-21-quest-vehicle-routes.md.

  A ride with a route is a taxi flight (`BezgelorProtocol.TaxiFlight`): in the player's
  connection, in a copy of the vehicle (the creature, its UnitVehicle, the spawn's display and
  faction) that the zone creates where the vehicle stands (`BezgelorWorld.Zone.TaxiVehicle`):
  the takeoff, the route at the vehicle's own speed (`speed/1`: its model's run speed on the
  ground or in the air, or one measured on a recording, else the taxi speed,
  `BezgelorWorld.Taxi.flight_speed/0`), the landing
  at the route's `destination`, where the rider is set down by the taxi's leave order. As a
  quest vehicle (`kind: :quest_vehicle`) it turns to `destination_yaw` on the way down, sets the
  rider down without waiting for a taxi's landing, and parks instead of playing the taxi's exit
  (its death: the Stinger's explodes): `BezgelorWorld.Zone.TaxiVehicle`. The world vehicle stays
  for the others. A route with `from_start` (a ride that a recording shows under way at once) differs: `as_recorded/2`.
  One boarded from another unit (`boarded_from`) has the look of the vehicle's own Creature2: `own_look/2`.
  Designed: docs/design/designed-values.md ("Quest vehicles fly a route").

  A route whose spline ends in the air (`let_off_event`: Ish'amel's Leaky Blimp of "So, Ye Wanna Be a Pirate") lets
  its rider off at the spline's numbered node: `vehicle_route_set_down_ms` after it the rider leaves the seat, in the
  air, and falls with no fall damage (`BezgelorWorld.Zone.FallDamage` exempts who comes off a vehicle). The
  `destination` is the ground under the node, and the rider's stored place until they are down
  (`BezgelorProtocol.PositionSave.let_off/4`). The vehicle goes on along the spline, to its end at most, and is
  removed `vehicle_route_park_ms` after the rider left it.

  A route with `taken_in_air` does not start from a standing vehicle: a script puts the player in the vehicle in the air
  (`{:ride_route, player, creature_id}`, `taken_in_air/2`), at its spline's first travelled node. It sets off with no
  takeoff, keeps the heading of its spline and is gone once its rider is down: the whirl of "What Goes Up..." (7414,
  `BezgelorWorld.Scripts.WhatGoesUp`) and the butterfly after path mission 1317 (`BezgelorWorld.Scripts.PathTracking`).

  A route with `hover_ms` lets its rider off in the air too, that long after its vehicle has come to the end of the spline
  and stands there: the chopper of "Escape from Junction Snowshadow" (5112, 20367), over the pads of Thermock Hold, and
  the starship of "Light the Sky" (6181, `BezgelorWorld.Scripts.LightTheSky`).

  The tours of Thayd and Illium explain their stops: the route's `lines` are the client's LocalizedText
  lines for the numbered nodes (Spline2Node `eventId`) of its spline, which the vehicle says to its
  rider as it gets there (`lines/2`).

  A route with `called_again` starts from a vehicle that stands nowhere until its player calls it: the Greenbough Guardian
  of "Journey to Woodhaven" (6805, 31734; `BezgelorWorld.Scripts.JourneyToWoodhaven`). The unit `called_again` names, which
  the script brings for another call, flies the same route, in a copy of the first. It is under way as its rider climbs on
  and gone as it arrives (`as_recorded/2`).
  """

  alias BezgelorCore.Spline
  alias BezgelorData.Store
  alias BezgelorWorld.Taxi
  alias BezgelorWorld.Zone.TaxiVehicle

  # A route starts beside its vehicle (the generator's START_RANGE, and some slack): another
  # spawn of the same creature elsewhere has none.
  @start_range 40.0

  # A stop's second line follows the first by the stop of a single line: the tours' nodes wait 8 s
  # for one line and 12 to 20 s for two (Spline2Node `delay`).
  @next_line_ms 8_000

  # A whirl that took its rider in the air stands this long with them where it ends (the recording of 7414: 9:42.2 to
  # 9:43.2).
  @whirl_stands_ms 1_000

  @doc """
  The taxi flight (`BezgelorProtocol.TaxiFlight.start/2`) for riding `unit`, a world vehicle
  of Creature2 `creature_id` in world `world_id` (`%{position, rotation, display_info,
  faction}`) whose UnitVehicle is `vehicle_id`, or nil when it has no route there.
  """
  @spec flight(non_neg_integer(), non_neg_integer(), non_neg_integer(), map()) :: map() | nil
  def flight(world_id, creature_id, vehicle_id, unit) do
    with {:ok, %{world_id: ^world_id, destination: [_, _, _] = destination} = route} <-
           route(creature_id),
         true <- beside?(route, unit.position),
         {:ok, [_ | _] = hops} <- hops(route) do
      %{
        splines: hops,
        lines: lines(route, hops),
        let_off: let_off(route, hops),
        taken_in_air: route[:taken_in_air] == true,
        origin: %{position: unit.position, rotation: Map.get(unit, :rotation)},
        destination: %{
          world_id: world_id,
          position: List.to_tuple(Enum.map(destination, &(&1 / 1))),
          rotation: {(route[:destination_yaw] || 0.0) / 1, 0.0, 0.0}
        },
        vehicle: %{
          creature_id: route.creature_id,
          vehicle_id: vehicle_id,
          display_info: Map.get(unit, :display_info) || 0,
          faction: Map.get(unit, :faction) || 0,
          passenger_spell4_id: route[:passenger_spell4_id],
          kind: :quest_vehicle,
          park_ms: if(route[:taken_in_air] == true, do: 0),
          set_down_ms:
            if(route[:taken_in_air] == true and route[:hover_ms] == nil, do: @whirl_stands_ms)
        }
      }
      |> as_recorded(route)
    else
      _ -> nil
    end
  end

  # The route of a vehicle, or the one it takes for the vehicle it is brought in place of (`called_again`).
  defp route(creature_id) do
    with :error <- Store.get_vehicle_route(creature_id) do
      case Enum.find(Store.list(:vehicle_routes), &match?(%{called_again: ^creature_id}, &1)) do
        nil -> :error
        route -> {:ok, route}
      end
    end
  end

  @doc """
  The flight of `creature_id`'s route in world `world_id` for a player whom a script puts in it in the air
  (`taken_in_air`), from where the route starts, or nil when it has no such route there. The unit is the
  creature's own: its UnitVehicle, display and faction (no standing unit is used).
  """
  @spec taken_in_air(non_neg_integer(), non_neg_integer()) :: map() | nil
  def taken_in_air(world_id, creature_id) do
    with {:ok, %{taken_in_air: true, at: [x, y, z]}} <- Store.get_vehicle_route(creature_id),
         {:ok, creature} <- Store.get_creature_full(creature_id),
         vehicle_id when is_integer(vehicle_id) and vehicle_id > 0 <-
           Map.get(creature, :unitVehicleId) do
      flight(world_id, creature_id, vehicle_id, %{
        position: {x / 1, y / 1, z / 1},
        display_info:
          Store.display_info_for_group(Map.get(creature, :creature2DisplayGroupId) || 0) || 0,
        faction: Map.get(creature, :factionId) || 0
      })
    else
      _ -> nil
    end
  end

  @doc """
  The route in world `world_id` boarded by using Creature2 `creature_id`, the vehicle's twin
  (`boarded_from`: a unit with an activate spell whose vehicle, of the same name, model and display,
  has no spawn and no activate spell of its own; `tools/vehicle_routes/generate.py`). Lukov's Speeder
  of "The Reaper's Harvest" (6901): using 32821 seats the rider in 33812. The seven Protostar Trams of
  "Housing of the Future" (9159, 9160) are boarded so too: 54143 seats the rider in 56215. With
  `asked_by` the unit is no twin: a yes to its question is the ride (the Kurg Caravan Dealer 35625 of 34531). `:error`
  when none.

  Of several routes boarded from copies of one unit, the one that starts by the unit at `position`: the Ikthian Transport
  Controls (34958) at both ends of the way to the Diluvian Depths, each with its own disc (GitHub #3716). `also_from` names
  the other units that stand there for the same ride: 30844, the controls a player on "Dead End" (6635) sees instead. Used
  from one of those the route has the quest and the step it is open for (`also_quest_id`, `also_objective_id`).

  A record without a `quest_id` is no quest's ride: whoever can use the twin may ride. Two hoverbikes, whose use is the
  yes to a question, have one: the Thermock Hoverbikes 20136 at Thermock Hold, in 54751 to the Gas 'n' Guzzle, and the
  Exile Hoverbike 60247 outside Woodhaven, in 60248 to Grimveil Enclave.
  """
  @spec boarded_from(non_neg_integer(), non_neg_integer(), {number(), number(), number()}) ::
          {:ok, map()} | :error
  def boarded_from(creature_id, world_id, position) do
    routes =
      for %{boarded_from: unit, world_id: ^world_id} = route <- Store.list(:vehicle_routes),
          creature_id in [unit | Map.get(route, :also_from, [])],
          do: route

    case Enum.find(routes, List.first(routes), &beside?(&1, position)) do
      nil -> :error
      route -> {:ok, for_step(route, creature_id)}
    end
  end

  defp for_step(%{also_from: units, also_quest_id: quest, also_objective_id: step} = route, unit) do
    if unit in units,
      do: Map.merge(route, %{quest_id: quest, objective_id: step}),
      else: route
  end

  defp for_step(route, _unit), do: route

  @doc """
  `unit`, where a ride is boarded, with the display and faction of the vehicle's own Creature2: a twin has the same,
  the unit whose question a yes answers (`asked_by`) has not (the Kurg Caravan Dealer is a Lopp).
  """
  @spec own_look(map(), non_neg_integer()) :: map()
  def own_look(unit, vehicle_creature_id) do
    with {:ok, creature} <- Store.get_creature_full(vehicle_creature_id),
         display when is_integer(display) <-
           Store.display_info_for_group(Map.get(creature, :creature2DisplayGroupId) || 0) do
      Map.merge(unit, %{
        display_info: display,
        faction: Map.get(creature, :factionId) || unit.faction
      })
    else
      _ -> unit
    end
  end

  @doc """
  `flight` (`flight/4`) of a `route` whose ride a recording shows: the Caravan Kurg of "On to Sylvan Glade" (7006, 34531;
  the unit it is `boarded_from` asks, `BezgelorWorld.Scripts.OnToSylvanGlade`), the Stinger that flies from Stormwing
  Fortress to Skywatch ("Getting Out Alive" 4930, 18515), and Krag's Hoverbike and Kezzia's Mount of "Priorities"
  (5529, 25119; 5716, 25120).

    * `from_start`: the vehicle is made at the start of the route, not where the unit stands, and is under way at once
      (one that is boarded where it is parked leaves its rider's view with that: `BezgelorWorld.Zone.Instance`);
    * `seat_height`: it is gone the moment it arrives, and its rider drops from there, that many metres over the
      `destination`, which is the rider's stored place until they are down (as at a `let_off_event`);
    * `descent_speed`: it comes down from the end of its spline with its rider, at that speed, and is gone as they stand
      on the ground (the Fire Suppressor of "Firefighting", 6673). It is `from_start` by that.

  A vehicle its player calls (`called_again`: the Greenbough Guardian of "Journey to Woodhaven", 6805) is `from_start` by
  that. Any other route's flight is returned as it is.
  """
  @spec as_recorded(map(), map()) :: map()
  def as_recorded(
        %{splines: [%Spline{points: [start | _]}]} = flight,
        %{descent_speed: speed}
      ) do
    Map.merge(flight, %{
      origin: %{flight.origin | position: start},
      taken_in_air: true,
      descent_speed: speed / 1,
      vehicle: Map.merge(flight.vehicle, %{set_down_ms: 0, park_ms: 0})
    })
  end

  def as_recorded(
        %{splines: [%Spline{points: [start | _]} = spline]} = flight,
        %{from_start: true} = route
      ) do
    {x, y, z} = flight.destination.position

    Map.merge(flight, %{
      origin: %{flight.origin | position: start},
      # (what TaxiFlight calls a vehicle that sets off at once and keeps the heading of its spline)
      taken_in_air: true,
      let_off: %{ms: round(spline.cycle_ms), position: {x, y + (route[:seat_height] || 0.0), z}},
      vehicle: Map.merge(flight.vehicle, %{set_down_ms: 0, park_ms: 0})
    })
  end

  def as_recorded(flight, %{called_again: _} = route) when not is_map_key(route, :from_start),
    do: as_recorded(flight, Map.put(route, :from_start, true))

  def as_recorded(flight, _route), do: flight

  defp beside?(%{at: [x, _y, z]}, {ux, _uy, uz}),
    do: :math.sqrt((x - ux) ** 2 + (z - uz) ** 2) <= @start_range

  defp beside?(_route, _position), do: false

  @doc """
  The speed a route is flown at, units/s: the route's `speed` (the vehicle model's Creature2ModelInfo
  runLand on the ground, runAir in the air, or what a recording shows: `tools/vehicle_routes/generate.py`), else the
  taxi speed.
  -1 plays a client spline by its nodes' own times (`BezgelorCore.Spline`): the housing trams' rides.
  `config :bezgelor_world, vehicle_route_speed: n` overrides both (tests).
  """
  @spec speed(map()) :: float()
  def speed(route) do
    case Application.get_env(:bezgelor_world, :vehicle_route_speed) || route[:speed] do
      speed when speed == -1 -> -1.0
      speed when is_number(speed) and speed > 0 -> speed / 1
      _ -> Taxi.flight_speed()
    end
  end

  # What the vehicle says on the way: `{ms from the start of the route's spline, LocalizedText id}`, in
  # order. A numbered node's lines start as the vehicle reaches it.
  defp lines(%{lines: [_ | _] = lines, spline_ids: [spline_id]}, [%Spline{} = spline]) do
    reached = reached(spline_id, spline)

    Enum.sort(
      for %{event: event, text_ids: text_ids} <- lines,
          ms <- List.wrap(reached[event]),
          {text_id, index} <- Enum.with_index(text_ids),
          do: {ms + index * @next_line_ms, text_id}
    )
  end

  defp lines(_route, _hops), do: []

  # Where and when (ms from the start of the spline) the rider of a route with a `let_off_event` is let off. The
  # zone takes the rider out of the seat a beat later (`TaxiVehicle.route_set_down_ms/0`), when the vehicle, which
  # flies on, is that much farther: the place is where it is then.
  defp let_off(%{let_off_event: event, spline_ids: [spline_id]}, [%Spline{} = spline]) do
    case reached(spline_id, spline) do
      %{^event => ms} ->
        %{ms: ms, position: Spline.position_at(spline, ms + TaxiVehicle.route_set_down_ms())}

      _ ->
        nil
    end
  end

  # One that stands in the air at its spline's end first (`hover_ms`), and lets its rider off there.
  defp let_off(%{hover_ms: hover_ms}, [%Spline{} = spline]) do
    ms = round(spline.cycle_ms)

    %{
      ms: ms + max(hover_ms - TaxiVehicle.route_set_down_ms(), 0),
      position: Spline.position_at(spline, ms)
    }
  end

  defp let_off(_route, _hops), do: nil

  @doc """
  When the vehicle `creature_id` passes the numbered nodes of its route's client spline (Spline2Node `eventId`: marks
  retail's server scripts heard), for a script that has something happen there: `[{the node's ordinal, ms from the start of
  the spline}]`, in order; [] for a vehicle with no such route.
  """
  @spec numbered_nodes(non_neg_integer()) :: [{non_neg_integer(), non_neg_integer()}]
  def numbered_nodes(creature_id),
    do: for({ordinal, _event, ms} <- route_passes(creature_id), do: {ordinal, ms})

  @doc """
  `numbered_nodes/1` by the numbers themselves, for a route whose nodes have one each
  (`BezgelorWorld.Scripts.BioDomeTours`): `[{the node's eventId, ms from the start of the spline}]`, in order.
  """
  @spec numbered_events(non_neg_integer()) :: [{pos_integer(), non_neg_integer()}]
  def numbered_events(creature_id),
    do: for({_ordinal, event, ms} <- route_passes(creature_id), do: {event, ms})

  defp route_passes(creature_id) do
    with {:ok, %{spline_ids: [spline_id]} = route} <- route(creature_id),
         {:ok, [spline]} <- hops(route) do
      passes(spline_id, spline)
    else
      _ -> []
    end
  end

  # When the vehicle reaches each numbered node of its spline.
  defp reached(spline_id, spline),
    do: for({_ordinal, event, ms} <- passes(spline_id, spline), into: %{}, do: {event, ms})

  # (The first and the last node are the curve's control points: `BezgelorCore.Spline`.)
  defp passes(spline_id, spline) do
    {:ok, %{nodes: nodes}} = Store.get_spline(spline_id)

    for {%{event_id: event, ordinal: ordinal}, arrive} <-
          Enum.zip(Enum.slice(nodes, 1..-2//1), spline.arrive),
        is_integer(event) and event > 0,
        do: {ordinal, event, round(arrive * spline.cycle_ms)}
  end

  # The route's hops: its client splines (one-shot at the route's speed, as a taxi route's at the
  # taxi's), or its designed path.
  defp hops(%{spline_ids: [_ | _] = ids} = route) do
    Enum.reduce_while(ids, {:ok, []}, fn id, {:ok, acc} ->
      case Taxi.spline(id, speed(route)) do
        {:ok, spline} -> {:cont, {:ok, acc ++ [spline]}}
        _ -> {:halt, :error}
      end
    end)
  end

  defp hops(%{points: [_, _ | _] = points} = route) do
    {:ok,
     [
       %{
         points: Enum.map(points, fn [x, y, z] -> {x / 1, y / 1, z / 1} end),
         speed: speed(route)
       }
     ]}
  end

  defp hops(_route), do: :error
end
