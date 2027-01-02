defmodule BezgelorProtocol.TaxiFlight do
  @moduledoc """
  Flying the connection's player along a purchased taxi route (design, not in
  NexusForever; see docs/research/2026-10-10-taxis.md).

  Each hop of the route has a client Spline2 (matched to its TaxiRoute at
  extraction). The server takes movement control from the client
  (ServerMovementControlRemove, as NexusForever's `SetControl(null)`) and
  seats the player in a taxi vehicle: an EntityType 9 (Taxi) unit created on
  the origin node's pad (its WorldLocation2), the player in its passenger seat
  (the zone instance builds it, `BezgelorWorld.Zone.TaxiVehicle`).

  The flight is a list of legs (`legs/2`), each one entity command for the
  taxi that the client plays by itself:

    1. **on the pad** (`taxi_takeoff_ms`): the taxi's takeoff plays (its
       StandState State1, sent at boarding);
    2. **the climb**: a linear SetPositionPath straight up from the pad to
       the height of the first spline's start, then across to it, at
       `taxi_vertical_speed`. The splines start above the pad (a median 8.9
       units) and are level there, so the vertical part is the server's;
    3. **the hops**: SetPositionSpline along each hop's spline, the same
       command creatures patrol with; between two hops a short straight path
       from one spline's end to the next one's start (a median 3.6 units
       apart, both above the stop): a multi-stop route flies through. A hop
       that is a designed path instead of a client spline (`%{points, speed}`,
       a quest vehicle's route with no Spline2: `BezgelorWorld.VehicleRoutes`)
       is a SetPositionPath through its points;
    4. **the descent**: across from the last spline's end to above the
       destination pad, then straight down onto it, at `taxi_vertical_speed`.
       When it starts the zone lands the taxi (`Zone.Instance.land_taxi/5`:
       the driver's goodbye, the landing animation timed to end at the
       touchdown, then the player off and the taxi gone).

  **A quest vehicle** (`vehicle.kind == :quest_vehicle`, `BezgelorWorld.VehicleRoutes`)
  settles onto its destination facing the destination's rotation (the route's
  `destination_yaw`, level) instead of the way its last spline points: its
  descent turns to it (a blended SetRotation as it starts), and when its route
  ends on the destination with no descent (the Stinger's Spline2 5470 dives
  onto Tempest Refuge's platform) the blended SetRotation goes out
  `vehicle_route_turn_ms` before the last hop ends, on its own (the client keeps
  a unit's rotation apart from its position: the spline goes on). Designed:
  docs/design/designed-values.md ("Quest vehicles fly a route"). With a `let_off` the
  flight ends on the spline: the vehicle neither turns nor settles.

  A quest vehicle that takes its rider in the air (`taken_in_air`: the whirl that catches who leaps from
  Scourwind Peak, "What Goes Up..." 7414) sets off at once, with no takeoff, and keeps the heading of its
  spline to the end.

  A quest vehicle with a guide (the tours of Thayd and Illium) explains its stops: each of the
  flight's `lines` (`{ms, LocalizedText id}`, from the start of its spline) goes to its rider as a
  ServerStoryTextUnit, said by the vehicle.

  A leg's state has Move without the ground bit 0x100, so the taxi is drawn at
  the command's height instead of being snapped to the terrain
  (`BezgelorProtocol.CreatureMovement`). Every player in the zone, the rider
  included, gets the taxi's commands from the zone, in order after the
  taxi's creation.

  While flying, the server's idea of the player's position (and the taxi's)
  follows the legs (`BezgelorCore.Spline` for a hop, the client's own timing;
  linear for a path) once a second, so the zone, creature views and saves stay
  in step. After the last leg the player is at the flight's `destination`, or at
  its `let_off` point in the air.

  Without a taxi vehicle (none in `priv/data/taxi_vehicles.json`, or
  `config :bezgelor_world, taxi_flight: :spline`) the player's own unit flies
  the splines instead, as before the taxi vehicle was built: no pad legs, the
  commands go to the player's unit, the landing puts it down with SetPosition.

  A disconnect while flying lands the player at the destination (`land/1`).

  Runs in the connection process. Timers arrive as `{:taxi_flight, ref, event}`.
  """

  @compile {:no_warn_undefined, [BezgelorWorld.Zone.Instance]}

  alias BezgelorCore.Spline
  alias BezgelorProtocol.{CreatureMovement, CreatureView, PacketWriter, PositionSave}
  alias BezgelorProtocol.Handler.MovementHandler

  alias BezgelorProtocol.Packets.World.{
    ServerMovementControl,
    ServerMovementControlRemove,
    ServerStoryTextUnit
  }

  require Logger

  @tick_ms 1000
  # NexusForever StateFlags.Move, without Unknown100 (ground snapping)
  @state_flying 0x0002

  # The taxi model's Default_Takeoff (AP_State0_State1) runs 6667-8667 ms of
  # Mount_Taxi.m3's timeline: it plays on the pad before the climb.
  @takeoff_ms 2_000
  # Climb and descent speed, units/s (designed: docs/design/designed-values.md).
  @vertical_speed 5.0
  # Shorter legs (and the across part of a climb or a descent) are left out.
  @min_leg 0.5
  # A quest vehicle turns to its destination's facing this long before the end
  # of a route with no descent (designed).
  @turn_ms 3_000

  @type position :: {float(), float(), float()}

  @typedoc """
  One leg of a flight: on the pad (`:hold`), a straight path (`:path`, the
  climb, a connection between hops or the descent: `landing: true`) or a hop's
  spline (`:spline`). `ms` is how long it lasts. A quest vehicle's last leg,
  when its route has no descent, can also have `turn`: the rotation it turns to
  `turn_ms/0` before the leg ends.
  """
  @type leg ::
          %{kind: :hold, ms: non_neg_integer(), position: position()}
          | %{
              required(:kind) => :path,
              required(:ms) => number(),
              required(:points) => [position()],
              required(:speed) => float(),
              required(:rotation) => position() | nil,
              required(:landing) => boolean(),
              optional(:turn) => position()
            }
          | %{
              required(:kind) => :spline,
              required(:ms) => number(),
              required(:spline) => Spline.t(),
              optional(:lines) => [line()],
              optional(:turn) => position()
            }

  @typedoc "A line the vehicle says: ms from the start of its spline, the LocalizedText id."
  @type line :: {non_neg_integer(), non_neg_integer()}

  @typedoc "A designed hop: a straight path through `points` at `speed` (no client spline)."
  @type path_hop :: %{points: [position()], speed: float()}

  @typedoc """
  A quest vehicle's rider let off in the air: ms from the start of its one spline, and the point. The vehicle gets
  no command then: it flies on along the spline, if any of it is left, until it is removed.
  """
  @type let_off :: %{ms: non_neg_integer(), position: position()}

  @type flight :: %{
          required(:splines) => [Spline.t() | path_hop()],
          required(:destination) => map(),
          optional(:origin) => map() | nil,
          optional(:lines) => [line()],
          optional(:let_off) => let_off() | nil,
          optional(:taken_in_air) => boolean(),
          optional(:descent_speed) => float(),
          optional(:vehicle) => map() | nil
        }
  @type packets :: [{atom(), binary()}]

  @doc """
  How long the taxi stays on the pad after boarding while its takeoff plays
  (config `taxi_takeoff_ms`; the model's takeoff lasts 2 s).
  """
  @spec takeoff_ms() :: non_neg_integer()
  def takeoff_ms, do: Application.get_env(:bezgelor_world, :taxi_takeoff_ms, @takeoff_ms)

  @doc """
  How long before the end of a route with no descent a quest vehicle turns to
  its destination's facing (config `vehicle_route_turn_ms`, 3 s).
  """
  @spec turn_ms() :: non_neg_integer()
  def turn_ms, do: Application.get_env(:bezgelor_world, :vehicle_route_turn_ms, @turn_ms)

  @doc "Climb and descent speed in units/s (config `taxi_vertical_speed`)."
  @spec vertical_speed() :: float()
  def vertical_speed,
    do: Application.get_env(:bezgelor_world, :taxi_vertical_speed, @vertical_speed) / 1

  @doc "Is the session's player on a taxi?"
  @spec flying?(map()) :: boolean()
  def flying?(session_data), do: Map.has_key?(session_data, :taxi_flight)

  @doc """
  Start flying `flight` (`BezgelorWorld.Taxi.flight/1`): in its `vehicle` when
  it has one, from the origin's pad, else on the player's own unit. Returns
  the packets for the player's client and the new state.
  """
  @spec start(map(), flight()) :: {packets(), map()}
  def start(state, %{splines: [_ | _] = splines, destination: destination} = flight) do
    session = state.session_data

    taxi = %{
      ref: make_ref(),
      splines: splines,
      destination: destination,
      let_off: flight[:let_off],
      world_id: session[:world_id],
      instance_id: session[:instance_id] || 1,
      guid: session[:entity_guid]
    }

    # The pad: the origin node's WorldLocation2, else where the player stands.
    pad = pad(flight[:origin], session[:entity], splines)

    # The unit that flies: the taxi vehicle, or the player's own.
    taxi = Map.put(taxi, :vehicle, board(taxi, flight[:vehicle], pad))
    taxi = Map.put(taxi, :unit, taxi.vehicle || taxi.guid)

    legs =
      if taxi.vehicle,
        do:
          flight
          |> Map.put(:pad, pad.position)
          |> legs(if(flight[:taken_in_air], do: 0, else: takeoff_ms()))
          |> with_lines(flight[:lines] || []),
        else: splines |> Enum.map(&hop_leg/1) |> Enum.reject(&is_nil/1)

    taxi = Map.put(taxi, :legs, legs)

    Logger.info(
      "Taxi flight for unit #{taxi.guid} (#{if taxi.vehicle, do: "in taxi #{taxi.vehicle}", else: "own unit"}): " <>
        "splines #{inspect(Enum.map(splines, &Map.get(&1, :spline_id, :designed)))}, legs: #{describe(legs)}; " <>
        "#{round(Enum.sum(Enum.map(legs, & &1.ms)) / 1000)} s to #{inspect(destination.position)}"
    )

    # In the taxi the player is on the pad (the taxi's seat) from now on.
    state = if taxi.vehicle, do: move_to(state, taxi, pad.position, nil), else: state
    {leg_packets, taxi} = begin_leg(taxi)
    schedule(taxi.ref, :tick, @tick_ms)
    state = put_in(state.session_data[:taxi_flight], taxi)
    {[control_remove() | leg_packets], state}
  end

  @doc """
  The legs of a taxi flight from `flight.pad` (a position): `hold_ms` on the
  pad, the climb to the first spline, each hop's spline (with a straight
  connection between hops), and the descent onto the destination's pad
  (`flight.destination.position`). Legs shorter than #{@min_leg} units are
  left out.

  A quest vehicle (`flight.vehicle.kind == :quest_vehicle`) with a destination
  rotation faces it on the descent; with no descent, its last leg turns to it
  (`turn`), unless it took its rider in the air (`taken_in_air`). With a `let_off`
  the flight ends on the spline, at that moment: no descent and no turn. `descent_speed`
  is a descent's own speed, for `vertical_speed/0`.
  """
  @spec legs(map(), non_neg_integer()) :: [leg()]
  def legs(%{splines: [spline], let_off: %{ms: ms}, pad: pad}, hold_ms) do
    climb = vertical_path(pad, hd(spline.points), :up, heading(spline.points))

    [%{kind: :hold, ms: hold_ms, position: pad}, climb, %{hop_leg(spline) | ms: ms}]
    |> Enum.reject(&is_nil/1)
  end

  def legs(
        %{splines: [first | _] = splines, destination: %{position: dest}, pad: pad} = flight,
        hold_ms
      ) do
    last = List.last(splines)
    start = hd(first.points)
    finish = List.last(last.points)
    arrival = arrival_rotation(flight)

    climb = vertical_path(pad, start, :up, heading(first.points))

    descent =
      vertical_path(
        finish,
        dest,
        :down,
        arrival || heading(Enum.reverse(last.points), :backward),
        flight[:descent_speed] || vertical_speed()
      )

    hops =
      splines
      |> Enum.chunk_every(2, 1)
      |> Enum.flat_map(fn
        [a, b] -> [hop_leg(a), connection(List.last(a.points), hd(b.points), b.speed)]
        [a] -> [hop_leg(a)]
      end)

    legs =
      ([%{kind: :hold, ms: hold_ms, position: pad}, climb] ++
         hops ++ [descent && %{descent | landing: true}])
      |> Enum.reject(&is_nil/1)

    if arrival && is_nil(descent) && !flight[:taken_in_air],
      do: List.update_at(legs, -1, &Map.put(&1, :turn, arrival)),
      else: legs
  end

  # The lines go with the first spline: their times count from its start.
  defp with_lines(legs, []), do: legs

  defp with_lines(legs, lines) do
    case Enum.find_index(legs, &(&1.kind == :spline)) do
      nil -> legs
      index -> List.update_at(legs, index, &Map.put(&1, :lines, lines))
    end
  end

  # A quest vehicle's facing at its destination (VehicleRoutes: the route's
  # destination_yaw), else nil: a taxi keeps the way it flew.
  defp arrival_rotation(%{
         vehicle: %{kind: :quest_vehicle},
         destination: %{rotation: {_, _, _} = rotation}
       }),
       do: rotation

  defp arrival_rotation(_flight), do: nil

  @doc """
  The command that turns a flying unit to `rotation` on its own (a quest
  vehicle settling, `legs/2`'s `turn`): blended, and only the rotation, so
  the client keeps moving it along its spline or path.
  """
  @spec turn_commands({float(), float(), float()}) :: [map()]
  def turn_commands(rotation), do: [%{type: :set_rotation, rotation: rotation, blend: true}]

  @doc "The commands of a path leg (`legs/2`): flying state, the facing, the path."
  @spec path_commands(map()) :: [map()]
  def path_commands(%{kind: :path, points: points, speed: speed} = leg) do
    facing =
      case leg[:rotation] do
        nil -> %{type: :set_rotation_defaults, blend: false}
        rotation -> %{type: :set_rotation, rotation: rotation, blend: true}
      end

    [
      %{type: :set_state, state: @state_flying},
      %{type: :set_move_defaults, blend: false},
      facing,
      %{
        type: :set_position_path,
        positions: points,
        speed: speed,
        spline_type: :linear,
        spline_mode: :one_shot,
        offset: 0,
        blend: false
      }
    ]
  end

  @doc "Where a leg puts the flying unit `elapsed_ms` after it starts."
  @spec leg_position(leg(), number()) :: position()
  def leg_position(%{kind: :hold, position: position}, _elapsed), do: position

  def leg_position(%{kind: :spline, spline: spline}, elapsed),
    do: Spline.position_at(spline, min(elapsed, spline.cycle_ms))

  def leg_position(%{kind: :path, points: points, speed: speed}, elapsed),
    do: along(points, max(elapsed, 0) / 1000 * speed)

  @doc """
  The rider's place now, for the zone and the session: it is told once a second, up to 55 m behind on a fast flight, and what
  the rider does on the way (a rocket at a ship near the end of its range) is judged from there.
  """
  @spec place_now(map()) :: map()
  def place_now(state) do
    case state.session_data[:taxi_flight] do
      %{legs: [leg | _], leg_started: started} = taxi ->
        move_to(state, taxi, leg_position(leg, now() - started), nil)

      _ ->
        state
    end
  end

  @doc "Handle a flight timer message. Returns packets for the client and the new state."
  @spec handle({:taxi_flight, reference(), atom() | {:line, non_neg_integer()}}, map()) ::
          {packets(), map()}
  def handle({:taxi_flight, ref, event}, state) do
    case state.session_data[:taxi_flight] do
      %{ref: ^ref} = taxi -> on_event(event, taxi, state)
      # A flight that ended (landed, logged out) or was replaced.
      _ -> {[], state}
    end
  end

  @doc """
  Land at once: the player's position becomes the destination (used when the
  player leaves the world mid-flight, so it logs in where it paid to go).
  """
  @spec land(map()) :: map()
  def land(state) do
    case state.session_data[:taxi_flight] do
      nil ->
        state

      # The zone removes the taxi with its passenger when the player leaves it.
      taxi ->
        state
        |> move_to(taxi, taxi.destination.position, taxi.destination[:rotation])
        |> grounded(taxi)
        |> drop_flight()
    end
  end

  # The landing is the server's move, not a step in the air: a logout right after it must
  # store the destination (BezgelorWorld.Zone.FallDamage.airborne?/2 would read the drop from the
  # flight's last height as a fall).
  defp grounded(state, taxi) do
    if taxi.world_id && taxi.guid,
      do:
        BezgelorWorld.Zone.Instance.player_grounded({taxi.world_id, taxi.instance_id}, taxi.guid)

    state
  catch
    :exit, _ -> state
  end

  # -- the taxi vehicle --------------------------------------------------------------

  # Seat the player in `vehicle` (the zone creates it): its unit id, or nil
  # to fly the player's own unit (no vehicle, or the zone refused).
  defp board(_taxi, nil, _pad), do: nil
  defp board(%{world_id: nil}, _vehicle, _pad), do: nil

  defp board(taxi, vehicle, pad) do
    case BezgelorWorld.Zone.Instance.board_taxi(
           {taxi.world_id, taxi.instance_id},
           taxi.guid,
           vehicle,
           pad
         ) do
      {:ok, vehicle_guid} ->
        vehicle_guid

      other ->
        Logger.warning(
          "Taxi for unit #{taxi.guid} not boarded (#{inspect(other)}): flying its own unit"
        )

        nil
    end
  catch
    :exit, reason ->
      Logger.warning(
        "Taxi for unit #{taxi.guid} not boarded (#{inspect(reason)}): flying its own unit"
      )

      nil
  end

  # -- events ----------------------------------------------------------------------

  defp on_event(:tick, %{legs: [leg | _]} = taxi, state) do
    position = leg_position(leg, now() - taxi.leg_started)
    schedule(taxi.ref, :tick, @tick_ms)
    {[], state |> move_to(taxi, position, nil) |> CreatureView.maybe_sync()}
  end

  # A quest vehicle turns to its destination's facing on the way down.
  defp on_event(:turn, %{legs: [%{turn: rotation} = leg | _]} = taxi, state) do
    position = leg_position(leg, now() - taxi.leg_started)
    packets = List.wrap(entity_command(taxi, turn_commands(rotation)))
    {packets, move_to(state, taxi, position, rotation)}
  end

  defp on_event({:line, text_id}, %{vehicle: vehicle}, state) when is_integer(vehicle) do
    line = %ServerStoryTextUnit{text_id: text_id, unit_id: vehicle}
    {[{ServerStoryTextUnit.opcode(), encode(line)}], state}
  end

  defp on_event(:leg_end, %{legs: [_done]} = taxi, state), do: finish(taxi, state)

  defp on_event(:leg_end, %{legs: [_done | rest]} = taxi, state) do
    {packets, taxi} = begin_leg(%{taxi | legs: rest})
    {packets, put_in(state.session_data[:taxi_flight], taxi)}
  end

  defp on_event(_event, _taxi, state), do: {[], state}

  defp begin_leg(%{legs: [leg | _]} = taxi) do
    taxi = Map.put(taxi, :leg_started, now())
    if leg[:turn], do: schedule(taxi.ref, :turn, max(round(leg.ms) - turn_ms(), 0))
    for {ms, text_id} <- leg[:lines] || [], do: schedule(taxi.ref, {:line, text_id}, ms)
    schedule(taxi.ref, :leg_end, round(leg.ms))
    {leg_packets(taxi, leg), taxi}
  end

  defp leg_packets(_taxi, %{kind: :hold}), do: []

  defp leg_packets(taxi, %{kind: :spline, spline: spline}),
    do: List.wrap(entity_command(taxi, hop_commands(spline)))

  defp leg_packets(taxi, %{kind: :path} = leg) do
    packets = List.wrap(entity_command(taxi, path_commands(leg)))

    # The descent: the zone lands the taxi as it comes down.
    if leg.landing do
      %{position: position} = destination = taxi.destination
      packets ++ landing(taxi, position, destination[:rotation], round(leg.ms))
    else
      packets
    end
  end

  # The last leg has ended: the player is at the destination, or at the let-off point in the air.
  defp finish(%{legs: [last]} = taxi, state) do
    destination = taxi.destination

    # (With no seat in the vehicle the player's own unit flew the whole spline: it ends as any flight.)
    let_off = taxi.vehicle && taxi.let_off
    %{position: position} = let_off || destination

    # Landed as the descent leg began, else (no descent: the spline ends on
    # the pad, or the player's own unit flew) now.
    packets =
      if Map.get(last, :landing),
        do: [],
        else: landing(taxi, position, destination[:rotation], 0, destination.position)

    Logger.info("Taxi flight for unit #{taxi.guid} landed at #{inspect(position)}")

    state =
      state
      |> move_to(taxi, position, destination[:rotation])
      |> grounded(taxi)
      |> drop_flight()
      |> stored_below(let_off, destination.position)
      |> CreatureView.maybe_sync()

    {packets, state}
  end

  # Let off in the air: until the rider is down, their stored place is the ground below.
  defp stored_below(state, %{position: from}, to),
    do: update_in(state.session_data, &PositionSave.let_off(&1, from, to, now()))

  defp stored_below(state, _let_off, _to), do: state

  # In the taxi: the zone lands the taxi, then the player, and removes the
  # taxi, in order with the taxi's other packets (Zone.TaxiVehicle).
  defp landing(taxi, position, rotation, descent_ms, ground \\ nil)

  defp landing(%{vehicle: vehicle} = taxi, position, rotation, descent_ms, ground)
       when is_integer(vehicle) do
    BezgelorWorld.Zone.Instance.land_taxi(
      {taxi.world_id, taxi.instance_id},
      taxi.guid,
      position,
      rotation,
      descent_ms,
      ground
    )

    []
  catch
    :exit, _ -> [control_back(taxi)]
  end

  defp landing(taxi, position, _rotation, _descent_ms, _ground),
    do: [entity_command(taxi, landing_commands(position)), control_back(taxi)]

  defp control_back(taxi),
    do:
      {:server_movement_control,
       encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: taxi.guid})}

  # -- entity commands -------------------------------------------------------------

  @doc "Commands that fly a unit along `spline` from its start."
  @spec hop_commands(Spline.t()) :: [map()]
  def hop_commands(%Spline{} = spline) do
    [
      %{type: :set_state, state: @state_flying},
      %{type: :set_move_defaults, blend: false},
      # Face along the spline
      %{type: :set_rotation_defaults, blend: false},
      %{
        type: :set_position_spline,
        spline_id: spline.spline_id,
        speed: spline.speed,
        position: 0.0,
        mode: spline.mode,
        offset: 0,
        blend: false,
        is_continuing: false,
        adjust_speed_to_length: true
      }
    ]
  end

  @doc "Commands that put the unit down at `position` (back on the ground)."
  @spec landing_commands({float(), float(), float()}) :: [map()]
  def landing_commands(position) do
    [
      %{type: :set_state_default},
      %{type: :set_move_defaults, blend: false},
      %{type: :set_position, position: position, blend: true}
    ]
  end

  @doc """
  Commands for a passenger leaving its taxi at `position` facing `rotation`:
  off the platform (positions are the world's again), the default state, at
  the destination.
  """
  @spec off_vehicle_commands({float(), float(), float()}, {float(), float(), float()} | nil) :: [
          map()
        ]
  def off_vehicle_commands(position, rotation) do
    [
      %{type: :set_platform, unit_id: 0},
      %{type: :set_state_default},
      %{type: :set_move_defaults, blend: false},
      %{type: :set_position, position: position, blend: false},
      %{type: :set_rotation, rotation: rotation || {0.0, 0.0, 0.0}, blend: false}
    ]
  end

  # The flying unit's commands. The player's own unit: its client directly and
  # the players who have it through the zone. The taxi: all of them through the
  # zone, so they follow the taxi's creation there, which goes to the same players.
  defp entity_command(taxi, commands) do
    payload = CreatureMovement.encode(taxi.unit, commands)

    if taxi.vehicle do
      relay(taxi, &BezgelorWorld.Zone.Instance.relay_flight(&1, taxi.guid, payload))
      nil
    else
      relay(
        taxi,
        &BezgelorWorld.Zone.Instance.relay_from_player(
          &1,
          taxi.guid,
          :server_entity_command,
          payload
        )
      )

      {:server_entity_command, payload}
    end
  end

  defp relay(%{world_id: world_id} = taxi, send_to_zone) when not is_nil(world_id) do
    send_to_zone.({world_id, taxi.instance_id})
  catch
    :exit, _ -> :ok
  end

  defp relay(_taxi, _send_to_zone), do: :ok

  # -- legs ------------------------------------------------------------------------

  # A hop: a client spline, or a designed path (a straight path through its points).
  defp hop_leg(%Spline{} = spline), do: %{kind: :spline, ms: spline.cycle_ms, spline: spline}
  defp hop_leg(%{points: points, speed: speed}), do: path(points, speed, nil)

  # The pad the taxi appears on, facing along the first spline: the origin's
  # WorldLocation2, else the player's position.
  defp pad(origin, entity, [first | _]) do
    position =
      case {origin, entity} do
        {%{position: {_, _, _} = position}, _} -> position
        {_, %{position: {_, _, _} = position}} -> position
        _ -> hd(first.points)
      end

    %{
      position: position,
      rotation: heading(first.points) || (entity && Map.get(entity, :rotation))
    }
  end

  # A climb (:up: straight up, then across) or a descent (:down: across, then
  # straight down) from `from` to `to`, facing `rotation`. nil when too short.
  defp vertical_path(
         {fx, fy, fz} = from,
         {tx, ty, tz} = to,
         order,
         rotation,
         speed \\ vertical_speed()
       ) do
    corner =
      case order do
        :up -> {fx, ty, fz}
        :down -> {tx, fy, tz}
      end

    corner =
      if horizontal(from, to) > @min_leg and abs(ty - fy) > @min_leg, do: [corner], else: []

    path([from] ++ corner ++ [to], speed, rotation)
  end

  # Between two hops: straight from one spline's end to the next one's start,
  # at the flight speed, facing along it.
  defp connection(from, to, speed), do: path([from, to], speed, nil)

  defp path(points, speed, rotation) do
    length = polyline_length(points)

    if length > @min_leg and speed > 0 do
      %{
        kind: :path,
        ms: length / speed * 1000,
        points: points,
        speed: speed,
        rotation: rotation,
        landing: false
      }
    end
  end

  # The facing along the first horizontal step of `points` (NexusForever's
  # spline facing, Spline.cs GetRotation: yaw = atan2(-dx, -dz), the model's
  # forward is -Z); `:backward` for points given end first.
  defp heading(points, direction \\ :forward)

  defp heading([a, b | rest], direction) do
    if horizontal(a, b) > 0.1 do
      {{ax, _, az}, {bx, _, bz}} = if direction == :forward, do: {a, b}, else: {b, a}
      {:math.atan2(-(bx - ax), -(bz - az)), 0.0, 0.0}
    else
      heading([a | rest], direction)
    end
  end

  defp heading(_points, _direction), do: nil

  defp horizontal({ax, _, az}, {bx, _, bz}), do: :math.sqrt((bx - ax) ** 2 + (bz - az) ** 2)

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((bx - ax) ** 2 + (by - ay) ** 2 + (bz - az) ** 2)

  defp polyline_length(points) do
    points
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [a, b] -> distance(a, b) end)
    |> Enum.sum()
  end

  # The point `travelled` units along `points` (its end once past it).
  defp along([point], _travelled), do: point

  defp along([a, b | rest], travelled) do
    step = distance(a, b)

    if travelled < step do
      {ax, ay, az} = a
      {bx, by, bz} = b
      s = travelled / step
      {ax + (bx - ax) * s, ay + (by - ay) * s, az + (bz - az) * s}
    else
      along([b | rest], travelled - step)
    end
  end

  defp describe(legs) do
    Enum.map_join(legs, ", ", fn
      %{kind: :hold, ms: ms} -> "pad #{ms} ms"
      %{kind: :spline, spline: spline} -> "spline #{spline.spline_id}"
      %{kind: :path, landing: true} = leg -> "descent #{Float.round(leg.ms / 1000, 1)} s"
      %{kind: :path} = leg -> "path #{Float.round(leg.ms / 1000, 1)} s"
    end)
  end

  # -- position bookkeeping --------------------------------------------------------

  # The zone owns the player's position; the connection keeps its own copy
  # (trigger volumes, creature view, saves) - as for client movement.
  defp move_to(state, taxi, position, rotation) do
    if taxi.world_id && taxi.guid do
      BezgelorWorld.Zone.Instance.player_moved(
        {taxi.world_id, taxi.instance_id},
        taxi.guid,
        position,
        rotation
      )
    end

    MovementHandler.apply_movement(state, position, rotation)
  catch
    :exit, _ -> MovementHandler.apply_movement(state, position, rotation)
  end

  defp drop_flight(state), do: update_in(state.session_data, &Map.delete(&1, :taxi_flight))

  defp schedule(ref, event, ms), do: Process.send_after(self(), {:taxi_flight, ref, event}, ms)

  defp now, do: System.monotonic_time(:millisecond)

  defp control_remove,
    do: {:server_movement_control_remove, encode(%ServerMovementControlRemove{})}

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
