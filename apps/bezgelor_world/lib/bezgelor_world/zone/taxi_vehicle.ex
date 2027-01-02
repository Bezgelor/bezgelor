defmodule BezgelorWorld.Zone.TaxiVehicle do
  @moduledoc """
  The taxi a player rides on a flight-path taxi flight, in its zone instance
  (`info.taxi`). Not in NexusForever (its `TaxiEntity` is empty); designed from
  the client (docs/research/2026-10-10-taxis.md). The zone sends the packets
  built here; the flight itself (timing, splines) runs in the player's
  connection (`BezgelorProtocol.TaxiFlight`), which moves the taxi.

  The taxi model (Mount_Taxi.m3) animates by the unit's StandState, as an
  animated prop: State0 (3) is on the ground (AP_State0_Idle), State1 (4)
  flying (AP_State1_Idle); State0 -> State1 plays AP_State0_State1 (the
  takeoff, 2 s) and State1 -> State0 AP_State1_State0 (the landing: the jets
  turn down, 3.3 s). The client picks those sequences from the stand state it
  had and the one it is given (WildStar64 0x14046e720; ServerEntityStandState,
  0x14045bf30, keeps the old one in +0x1bc). A dead taxi plays the model's
  Default_Death (1.2 s), its exit.

  **Boarding**, on the origin's pad (`BezgelorProtocol.TaxiFlight` gives it;
  else at the player's position):

    1. to everyone: ServerEntityCreate of an EntityType 9 (Taxi) unit, the
       creature and its UnitVehicle (`BezgelorWorld.Taxi.vehicle/1`), with its
       creature's faction, UseDefaultBirthSequence, on the ground (State0);
    2. the player boards in the passenger seat (VehicleSeatType 1, seat 0;
       UnitVehicle 335 has no pilot seat and one passenger seat), by the
       shared passenger path (`BezgelorWorld.Zone.Vehicles`): Server089B,
       ServerVehiclePassengerAdd, SetPlatform(taxi). Nobody gets movement
       control: the server flies the taxi. Seated in a Taxi unit, the client
       plays the UnitVehicle's takeoff sound on the player by itself
       (0x14039e4d0 -> 0x14039e9f7): the driver's greeting;
    3. to everyone: StandState State1, the takeoff, which plays on the pad
       before the flight climbs (`TaxiFlight.takeoff_ms/0`).

  **Landing**, as the taxi comes down from the last hop's end onto the
  destination pad (a descent of `descent_ms`, `landing_waits/1`):

    1. `touchdown/3`, as the descent starts: ServerTaxiLanding (0x083A) to the
       player while it still sits in the taxi (the client plays the
       UnitVehicle's landing sound: the driver's goodbye);
    2. `set_down/1`, `landing_ms/0` before the touchdown (at once for a
       shorter descent): StandState State0 to everyone, the landing;
    3. `land/1`, once it is down and the landing has played: the player's
       commands put it at the destination off the platform (to everyone: the
       player's own client moves it by the server's commands until it gets
       control back), the passenger leaves (ServerVehiclePassengerRemove), the
       taxi dies (ServerEntityDeathState: its exit) and the player's movement
       control comes back (ServerMovementControl);
    4. `vanish/1`, once the exit has played (`vanish_ms/0`): the taxi's
       ServerEntityDestroy, nobody standing on it any more.

  A player who arrives mid-flight gets the taxi with its passenger
  (`introduce/1`); a passenger who leaves the zone (logout) takes the taxi
  with it (`removed/1`).

  **A quest vehicle** flying its route (`BezgelorWorld.VehicleRoutes`, `kind:
  :quest_vehicle`: the Stinger, the Fire Suppressor, the Hoverbikes, the tours)
  is a copy of a world vehicle, also an EntityType 9 unit, but its model is not
  the taxi's: its death is its own (the Stinger's an explosion), not an exit.
  It is in use for the client (ServerUnitInUse) as long as it is there, or its own rider is offered it again; a flight-path
  taxi is nothing to get into. It ends its route differently (designed, docs/design/designed-values.md,
  "Quest vehicles fly a route"):

    * it has turned to the destination's facing on the way down
      (`BezgelorProtocol.TaxiFlight`), and `touchdown/3` keeps that facing;
    * it doesn't wait for the taxi model's landing: the passenger gets off
      `vehicle_route_set_down_ms` after the touchdown (`landing_waits/2`);
    * no death state: it stays parked, empty, for `vehicle_route_park_ms`,
      then goes with a plain ServerEntityDestroy (`land/1`, `vanish_ms/1`). On a route with `from_start`
      (`VehicleRoutes.as_recorded/2`) it goes at once, as its rider gets off;
    * on a route that lets its rider off in the air (`let_off_event`) it neither turns nor
      comes down: `touchdown/3` and `set_down/1` come as it passes the node, and it goes on
      along its spline, to the spline's end at most, until it is removed;
    * one that took its rider in the air (`BezgelorWorld.VehicleRoutes`, `taken_in_air`) does not
      turn to the destination's facing on its spline, lets its rider off after its own
      `set_down_ms`, or after the `hover_ms` at the end of its spline, and goes as
      the rider gets off (`park_ms: 0`): a whirl of wind does not stay parked.
  """

  alias BezgelorProtocol.Packets.World.{
    ServerEntityCommand,
    ServerEntityCreate,
    ServerEntityDeathState,
    ServerEntityStandState,
    ServerMovementControl,
    ServerTaxiLanding,
    ServerUnitInUse
  }

  alias BezgelorProtocol.TaxiFlight
  alias BezgelorWorld.Zone.Vehicles

  # Mount_Taxi.m3: AP_State1_State0 (= Default_Landing) runs 10000-13333 ms of
  # the model's timeline, Default_Death 30000-31233 ms.
  @landing_ms 3_400
  @vanish_ms 1_300
  # A quest vehicle (designed): a beat between its touchdown and the passenger
  # getting off, and how long it stays parked after.
  @route_set_down_ms 500
  @route_park_ms 3_000

  @type t :: %{
          required(:guid) => non_neg_integer(),
          required(:passenger) => non_neg_integer(),
          required(:creature_id) => non_neg_integer(),
          required(:vehicle_id) => non_neg_integer(),
          required(:display_info) => non_neg_integer(),
          required(:faction) => non_neg_integer(),
          required(:passenger_spell4_id) => non_neg_integer() | nil,
          required(:position) => {float(), float(), float()},
          required(:rotation) => {float(), float(), float()},
          required(:stand_state) => non_neg_integer(),
          required(:kind) => kind(),
          optional(:park_ms) => non_neg_integer() | nil,
          optional(:set_down_ms) => non_neg_integer() | nil,
          optional(:boarded_unit) => non_neg_integer() | nil,
          optional(:landing) => %{position: tuple(), rotation: tuple() | nil}
        }

  @type outbound :: Vehicles.outbound()

  @typedoc """
  A flight-path taxi (`:taxi`, the default) or a quest vehicle flying its route
  (`:quest_vehicle`, `BezgelorWorld.VehicleRoutes`).
  """
  @type kind :: :taxi | :quest_vehicle

  @doc """
  How long the landing plays before the passenger gets off (config
  `taxi_landing_ms`; the model's AP_State1_State0 lasts 3.3 s).
  """
  @spec landing_ms() :: non_neg_integer()
  def landing_ms, do: Application.get_env(:bezgelor_world, :taxi_landing_ms, @landing_ms)

  @doc """
  How long the taxi's exit plays before it is removed (config
  `taxi_vanish_ms`; the model's Default_Death lasts 1.2 s).
  """
  @spec vanish_ms() :: non_neg_integer()
  def vanish_ms, do: Application.get_env(:bezgelor_world, :taxi_vanish_ms, @vanish_ms)

  @doc """
  How long `taxi` stays after its passenger gets off before it is removed: a
  taxi's exit (`vanish_ms/0`), or a quest vehicle parked (its own `park_ms`, else config
  `vehicle_route_park_ms`, 3 s).
  """
  @spec vanish_ms(t()) :: non_neg_integer()
  def vanish_ms(%{kind: :quest_vehicle, park_ms: ms}) when is_integer(ms), do: ms

  def vanish_ms(%{kind: :quest_vehicle}),
    do: Application.get_env(:bezgelor_world, :vehicle_route_park_ms, @route_park_ms)

  def vanish_ms(_taxi), do: vanish_ms()

  @doc """
  The beat between a quest vehicle's touchdown and its passenger getting off
  (config `vehicle_route_set_down_ms`, 0.5 s).
  """
  @spec route_set_down_ms() :: non_neg_integer()
  def route_set_down_ms,
    do: Application.get_env(:bezgelor_world, :vehicle_route_set_down_ms, @route_set_down_ms)

  @doc """
  A taxi `guid` for `player` (`%{guid, position, rotation}`) from a vehicle
  (`BezgelorWorld.Taxi.vehicle/1`), and the packets that create it, seat
  the player and take off.
  """
  @spec board(map(), map(), non_neg_integer()) :: {t(), outbound()}
  def board(player, vehicle, guid) do
    taxi = %{
      guid: guid,
      passenger: player.guid,
      creature_id: vehicle.creature_id,
      vehicle_id: vehicle.vehicle_id,
      display_info: Map.get(vehicle, :display_info) || 0,
      faction: Map.get(vehicle, :faction) || 0,
      passenger_spell4_id: Map.get(vehicle, :passenger_spell4_id),
      kind: Map.get(vehicle, :kind) || :taxi,
      park_ms: Map.get(vehicle, :park_ms),
      set_down_ms: Map.get(vehicle, :set_down_ms),
      # The parked vehicle this one is to its rider, whose view it has left (Zone.Instance).
      boarded_unit: Map.get(vehicle, :boarded_unit),
      position: player.position,
      rotation: player.rotation || {0.0, 0.0, 0.0},
      # The takeoff below.
      stand_state: ServerEntityStandState.state1()
    }

    {taxi,
     [{:all, create_packet(taxi, [], 0x01, ServerEntityStandState.state0())}] ++
       Vehicles.board(guid, player.guid, Vehicles.passenger()) ++
       for(p <- in_use(taxi), do: {:all, p}) ++
       [{:all, stand_state(taxi, ServerEntityStandState.state1())}]}
  end

  @doc """
  The taxi starts down onto the end of its route: the driver's goodbye to the
  passenger, still seated. The taxi remembers where its passenger gets off
  (`position`, `rotation`) for `land/1`. Its landing is `set_down/1`. A quest
  vehicle has turned to `rotation` on the way down: it faces that way from
  now on.
  """
  @spec touchdown(t(), tuple(), tuple() | nil) :: {t(), outbound()}
  def touchdown(taxi, position, rotation) do
    taxi =
      case {taxi, rotation} do
        {%{kind: :quest_vehicle}, {_, _, _}} -> %{taxi | rotation: rotation}
        _ -> taxi
      end

    {Map.put(taxi, :landing, %{position: position, rotation: rotation}),
     [{:player, %ServerTaxiLanding{}}]}
  end

  @doc """
  The landing for everyone: StandState State0 on the flying taxi plays the
  model's AP_State1_State0 (the jets turn down).
  """
  @spec set_down(t()) :: {t(), outbound()}
  def set_down(taxi) do
    state0 = ServerEntityStandState.state0()
    {%{taxi | stand_state: state0}, [{:all, stand_state(taxi, state0)}]}
  end

  @doc """
  For a descent of `descent_ms` from the route's end onto the pad: when to
  send `set_down/1` after `touchdown/3` (so the landing ends as the taxi
  touches down; at once for a descent shorter than the landing), and when
  the passenger gets off (`land/1`: down, and the landing played).
  """
  @spec landing_waits(non_neg_integer()) :: {non_neg_integer(), non_neg_integer()}
  def landing_waits(descent_ms) do
    landing = landing_ms()
    {max(descent_ms - landing, 0), max(descent_ms, landing)}
  end

  @doc """
  `landing_waits/1` for `taxi`. A quest vehicle's model has no taxi landing to
  wait for: `set_down/1` as it touches down, and the passenger off
  its own `set_down_ms`, else `route_set_down_ms/0`, later.
  """
  @spec landing_waits(t(), non_neg_integer()) :: {non_neg_integer(), non_neg_integer()}
  def landing_waits(%{kind: :quest_vehicle, set_down_ms: ms}, descent_ms) when is_integer(ms),
    do: {descent_ms, descent_ms + ms}

  def landing_waits(%{kind: :quest_vehicle}, descent_ms),
    do: {descent_ms, descent_ms + route_set_down_ms()}

  def landing_waits(_taxi, descent_ms), do: landing_waits(descent_ms)

  @doc "Is the taxi landing (`touchdown/3` done)?"
  @spec landing?(t()) :: boolean()
  def landing?(taxi), do: Map.has_key?(taxi, :landing)

  @doc """
  The landing has played: the passenger off the platform at its destination
  (`touchdown/3`'s, else the taxi's position), out of its seat, the taxi's
  exit, and the passenger's movement control back. The taxi itself goes with
  `vanish/1`. A quest vehicle has no exit: no death state (on its own model
  the death plays as such: the Stinger explodes); it stays parked until
  `vanish/1`.
  """
  @spec land(t()) :: outbound()
  def land(taxi) do
    player = taxi.passenger
    %{position: position, rotation: rotation} = Map.get(taxi, :landing, taxi)

    off_platform =
      {:all,
       %ServerEntityCommand{
         guid: player,
         time: BezgelorCore.EntityClock.now(),
         server_controlled: true,
         commands: TaxiFlight.off_vehicle_commands(position, rotation || taxi.rotation)
       }}

    exit =
      if Map.get(taxi, :kind) == :quest_vehicle,
        do: [],
        else: [{:all, %ServerEntityDeathState{unit_id: taxi.guid, dead: true}}]

    Vehicles.off_vehicle(taxi.guid, player, off_platform) ++
      exit ++
      [{:player, %ServerMovementControl{ticket: 1, immediate: true, unit_id: player}}]
  end

  @doc "The taxi's removal after its exit, or a quest vehicle's after it parked (`land/1`)."
  @spec vanish(non_neg_integer()) :: outbound()
  def vanish(taxi_guid), do: [Vehicles.destroy(taxi_guid)]

  @doc """
  The packets for the others when the passenger leaves the zone mid-flight:
  the taxi goes with it.
  """
  @spec removed(t()) :: outbound()
  def removed(taxi), do: Vehicles.leave(taxi.guid, taxi.passenger)

  @doc """
  The packets for a player who arrives while `taxi` flies: the taxi with its
  passenger (Immediate, flying or landed) and the passenger's platform
  command. It stands where it was last seen until its next leg starts.
  """
  @spec introduce(t()) :: [struct()]
  def introduce(taxi) do
    [
      create_packet(
        taxi,
        [%{seat_type: Vehicles.passenger(), seat_position: 0, unit_id: taxi.passenger}],
        0x02,
        Map.get(taxi, :stand_state, ServerEntityStandState.state1())
      ),
      Vehicles.on_vehicle_command(taxi.guid, taxi.passenger)
    ] ++ in_use(taxi)
  end

  # As a piloted vehicle (`BezgelorWorld.Zone.Mounts`): a copy of a vehicle that a quest has the player use still looked
  # usable with its rider aboard, with the light and the prompt of one.
  defp in_use(%{kind: :quest_vehicle, guid: guid}),
    do: [%ServerUnitInUse{unit_id: guid, in_use: true}]

  defp in_use(_taxi), do: []

  @doc "The taxi moved (its passenger's position follows the flight)."
  @spec moved(t(), tuple(), tuple() | nil) :: t()
  def moved(taxi, position, rotation),
    do: %{taxi | position: position, rotation: rotation || taxi.rotation}

  defp stand_state(taxi, stand_state),
    do: %ServerEntityStandState{unit_id: taxi.guid, stand_state: stand_state}

  defp create_packet(taxi, passengers, flags, stand_state) do
    ServerEntityCreate.taxi(%{
      guid: taxi.guid,
      creature_id: taxi.creature_id,
      vehicle_id: taxi.vehicle_id,
      display_info: taxi.display_info,
      faction: taxi.faction,
      position: taxi.position,
      rotation: taxi.rotation,
      passengers: passengers,
      create_flags: flags,
      stand_state: stand_state,
      level: level(taxi)
    })
  end

  # A quest vehicle shows its creature's level on its nameplate (the Caravan Kurg of "On to Sylvan Glade": 9 on its
  # recording); a taxi keeps the placeholder.
  defp level(%{kind: :quest_vehicle, creature_id: creature_id}) do
    case BezgelorData.Store.get_creature_full(creature_id) do
      {:ok, %{minLevel: level}} when is_integer(level) and level > 0 -> level
      _ -> nil
    end
  end

  defp level(_taxi), do: nil
end
