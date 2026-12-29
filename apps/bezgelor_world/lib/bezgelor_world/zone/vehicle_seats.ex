defmodule BezgelorWorld.Zone.VehicleSeats do
  @moduledoc """
  Vehicles in the world that a player boards: the Exile Stinger of "Pack Your Bags" (4767,
  "Jump into the Stinger ... and travel to Tempest Refuge", SucceedCSI on creature 20169), the
  Fire Suppressor of "Firefighting" (6673), the Hoverbikes of "Wayfarer's Passage" (6997, 7055),
  the Greenbough Guardian of "Journey to Woodhaven" (6805).

  **What the client does** (WildStar64.exe 1.7.8.16042). A unit's activations are entries of
  the table at 0x140c48150 (0x48 bytes each, the lowest active one is used: 0x14047a060).
  Entry 27 is "Vehicle" (handler 0x14039d600 -> 0x14039e260). 0x140479560 sets it for a unit
  whose class is a vehicle (vtable +0x20) with a free seat (0x14047b5c0: fewer pilots,
  passengers or gunners in it than its UnitVehicle row has seats), not a mount, while the
  player is not in a vehicle other than a mount (0x14039e0e0 / 0x14039e0a0). Using it checks
  the range (the unit's activate spell's range, else 5 m) and sends **0x01B0** (37 bits: the
  unit id, a seat type of 3 and a seat position of 0; pack 0x140089250), which NexusForever
  doesn't name: `BezgelorProtocol.Packets.World.ClientVehicleBoard`. Entry 27 comes before
  "Datacube" (38), "Interact" (39) and "Spell" (50), so a vehicle unit is boarded even when it
  has an activate spell: that spell gives only the range. A vehicle unit is one the client
  created with its Vehicle model, EntityType 3 (Vehicle) or 9 (Taxi), which carries the
  UnitVehicle (ServerEntityCreate unpack 0x140096750); sent as a plain NonPlayer unit, the
  Stinger (no activate spell, no prompt) offers nothing at all.

  **Getting out.** The client's exit (`GameLib.Disembark`, 0x1406f73c0, and the actions that
  leave a vehicle first, all through 0x14039e400) sends ClientVehicleDisembark (**0x01AF**, no
  fields; pack 0x140001ba0) only when the player sits in a vehicle unit that is **not** an
  EntityType 9 (Taxi) (`cmp [vehicle+0x80], 9`, 0x14039e45e), not of UnitVehicle type 7
  (0x14039e1a0), at most once in 3 s. `CanDisembarkVehicle` (0x140702890) still says yes for
  a taxi, so the exit is offered and does nothing. Every quest vehicle spawned in the 1-15
  zones is a Taxi (the Stinger, the Fire Suppressor, the Hoverbikes, the tour Grinders and Hot
  Rods): their riders can't get out by themselves, the server sets them down, as a taxi
  flight's landing does.

  **What the server does here** (designed; docs/design/designed-values.md, Quests):

    * a spawn whose Creature2 is a Vehicle or Taxi (CreationTypeEnum 3 or 9) with a UnitVehicle
      that has a seat is created as that EntityType with its `unit_vehicle_id` (`mark/2`);
    * ClientVehicleBoard on it seats the player (`seat/4`: the seat type asked for, or with 3
      the first free one: in a Vehicle in the client's own order, pilot, passenger, gunner; in a
      Taxi, which the server drives, passenger first, as on a flight-path taxi) by the passenger
      path the mounts and taxis share (`BezgelorWorld.Zone.Vehicles`); the unit stays where it
      stands;
    * in a Taxi the player's movement control is taken first (ServerMovementControlRemove, as a
      taxi flight does), so its client neither walks the seated unit away nor ignores the
      server's SetPlatform for it, and after `ride_ms/0` the server sets the player down
      (`leave/4`);
    * boarding is using the unit: its quest and path objectives count as an activation does
      (SucceedCSI 6972 "Get in the Stinger");
    * ClientVehicleDisembark (a Vehicle's exit) or the end of a Taxi ride puts the player down
      at the vehicle and gives its movement back (`leave/4`), as a taxi's landing does; the
      vehicle, a world unit, stays.

  One whose bar is how its pilot acts (`Zone.Mounts.vehicle_bar/1`: Hycrest's Securitybots, the hoverbikes of Road Kill)
  seats nobody either: its player rides one of their own of that kind (`Zone.Instance` `ride_parked/3`).

  **Not boarded** (`@parked`): the Snowtron 9000 of Winterfest's Snowtron Smash (70852 in Illium, 70853 in Thayd). Its
  row is a vehicle with a pilot's seat, and retail's players drove it; here nothing is built for its pilot, who would
  take the controls while the server's unit, the one the snowballs hit, stays where it stands. It is created as a plain unit, so the client offers no
  seat, and a ClientVehicleBoard on it is refused.

  Retail flew these (the Stinger to Tempest Refuge, a Hoverbike along Wayfarer's Passage, the
  city tours). A Taxi with a route (`BezgelorWorld.VehicleRoutes`: a client spline that starts at
  it and ends where its quest goes) is flown as a taxi flight instead of seating the rider here
  (`Zone.Instance.seat_on_vehicle/5`); one without stands still for `ride_ms/0`.
  """

  alias BezgelorData.Store

  alias BezgelorProtocol.Packets.World.{
    ServerEntityCommand,
    ServerMovementControl,
    ServerMovementControlRemove
  }

  alias BezgelorProtocol.TaxiFlight
  alias BezgelorWorld.Zone.Vehicles

  # Creature2 CreationTypeEnum = EntityType: Vehicle 3, Taxi 9.
  @vehicle_types [3, 9]
  @taxi 9
  # VehicleSeatType: Pilot 0, Passenger 1, Gunner 2; ClientVehicleBoard's 3 asks for any.
  @any_seat 3
  @seat_counts [{0, :numberPilots}, {1, :numberPassengers}, {2, :numberGunners}]

  # The range the client checks before it sends ClientVehicleBoard (0x14039e260): the unit's
  # activate spell's maximum, else 5 m (0x140b79ff8), from the unit's body: the client sent a board
  # from about 10 m off the Caravan Kurg's centre (hit radius 6.6 m). Movement updates lag, so a little more.
  @board_range 5.0
  @range_slack 2.0

  # How long a Taxi's rider sits before the server sets them down (one with no route: it doesn't move).
  @ride_ms 5_000

  # Vehicles nobody can board yet: the Snowtron 9000 (Illium, Thayd), whose piloting isn't built.
  @parked [70_852, 70_853]

  @type vehicle :: %{
          entity_type: 3 | 9,
          unit_vehicle_id: pos_integer(),
          seats: %{(0..2) => non_neg_integer()}
        }
  @type passenger :: %{
          seat_type: 0..2,
          seat_position: non_neg_integer(),
          unit_id: non_neg_integer()
        }

  @doc """
  The vehicle a spawn of Creature2 `creature_id` is, or nil: a Vehicle or Taxi
  (CreationTypeEnum 3 or 9) whose UnitVehicle has at least one seat. One that is only parked
  (`@parked`) is none.
  """
  @spec vehicle(non_neg_integer()) :: vehicle() | nil
  def vehicle(creature_id) when creature_id in @parked, do: nil

  def vehicle(creature_id) do
    with {:ok, creature} <- Store.get_creature_full(creature_id),
         type when type in @vehicle_types <- Map.get(creature, :CreationTypeEnum),
         vehicle_id when is_integer(vehicle_id) and vehicle_id > 0 <-
           Map.get(creature, :unitVehicleId),
         {:ok, row} <- Store.get_unit_vehicle(vehicle_id),
         seats = Map.new(@seat_counts, fn {seat, key} -> {seat, Map.get(row, key) || 0} end),
         true <- Enum.any?(seats, fn {_, n} -> n > 0 end) do
      %{entity_type: type, unit_vehicle_id: vehicle_id, seats: seats}
    else
      _ -> nil
    end
  end

  @doc """
  A spawn definition made a vehicle when its creature is one (`vehicle/1`) and the spawn
  names no other entity type: `entity_type` and `unit_vehicle_id` set.
  """
  @spec mark(map(), non_neg_integer()) :: map()
  def mark(spawn_def, creature_id) do
    with type when type in [nil, 0] <- spawn_def[:entity_type],
         %{} = v <- vehicle(creature_id) do
      spawn_def
      |> Map.put(:entity_type, v.entity_type)
      |> Map.put(:unit_vehicle_id, v.unit_vehicle_id)
    else
      _ -> spawn_def
    end
  end

  @doc "Is the spawn a vehicle unit (`mark/2`)?"
  @spec vehicle_spawn?(map() | nil) :: boolean()
  def vehicle_spawn?(%{entity_type: type, unit_vehicle_id: id})
      when type in @vehicle_types and is_integer(id) and id > 0,
      do: true

  def vehicle_spawn?(_), do: false

  @doc """
  The seat a player boarding gets, as `{seat_type, seat_position}`, or nil when it is taken
  (or the vehicle has no seat of that type): `requested_type` 0-2 asks for that type
  (`requested_position` within it when free, else its first free one), 3 for the first free
  seat of any type: pilot first in a Vehicle (the client's own order, 0x14047b5c0), passenger
  first in a Taxi, which the server drives.
  """
  @spec seat(vehicle(), [passenger()], non_neg_integer(), non_neg_integer()) ::
          {0..2, non_neg_integer()} | nil
  def seat(%{seats: seats} = vehicle, passengers, requested_type, requested_position \\ 0) do
    types =
      cond do
        requested_type != @any_seat -> [requested_type]
        taxi?(vehicle) -> [1, 0, 2]
        true -> [0, 1, 2]
      end

    Enum.find_value(types, fn type ->
      taken = for %{seat_type: ^type, seat_position: p} <- passengers, into: MapSet.new(), do: p
      free = for p <- 0..(Map.get(seats, type, 0) - 1)//1, not MapSet.member?(taken, p), do: p

      cond do
        free == [] -> nil
        requested_position in free -> {type, requested_position}
        true -> {type, hd(free)}
      end
    end)
  end

  @doc """
  Is the vehicle a Taxi (EntityType 9)? Its client never sends ClientVehicleDisembark
  (0x14039e400), so the server ends the ride (`ride_ms/0`).
  """
  @spec taxi?(vehicle()) :: boolean()
  def taxi?(%{entity_type: type}), do: type == @taxi

  @doc """
  How long a Taxi's rider sits before the server sets them down (config
  `world_vehicle_ride_ms`; designed: a vehicle with no route stands still).
  """
  @spec ride_ms() :: non_neg_integer()
  def ride_ms, do: Application.get_env(:bezgelor_world, :world_vehicle_ride_ms, @ride_ms)

  @doc """
  The range from the vehicle's centre within which ClientVehicleBoard is accepted for Creature2
  `creature_id`: its hit radius (`BezgelorWorld.Spell.Unit.hit_radius/1`), plus its activate spell's
  range (`activateSpellMaxRange`) or 5 m, and a little slack.
  """
  @spec board_range(non_neg_integer()) :: float()
  def board_range(creature_id) do
    range =
      case Store.get_creature_full(creature_id) do
        {:ok, %{spell4IdActivate00: spell} = c} when is_integer(spell) and spell > 0 ->
          max((Map.get(c, :activateSpellMaxRange) || 0) * 1.0, @board_range)

        _ ->
          @board_range
      end

    BezgelorWorld.Spell.Unit.hit_radius(creature_id) + range + @range_slack
  end

  @doc """
  The packets that seat `player` on the world vehicle `vehicle_guid` (`Zone.Vehicles.board/5`).
  In a Taxi (`taxi?/1`) the player's movement control goes first: the server moves the seated
  unit until `leave/4` gives it back.
  """
  @spec board(vehicle(), non_neg_integer(), non_neg_integer(), {0..2, non_neg_integer()}) ::
          Vehicles.outbound()
  def board(vehicle, vehicle_guid, player, {seat_type, seat_position}) do
    if taxi?(vehicle) do
      [{:player, %ServerMovementControlRemove{}}] ++
        Vehicles.board(vehicle_guid, player, seat_type, seat_position)
    else
      # A pilot of a Vehicle drives it: its client takes the vehicle's movement control, as a
      # mount's pilot does (`Zone.Mounts`, NexusForever's Pilot branch). A client that keeps
      # control of its own unit ignores the server's SetPlatform onto the vehicle
      # (docs/research/2026-10-10-taxis.md), so the rider stood beside the bike.
      extras =
        if seat_type == Vehicles.pilot(),
          do: [{:player, %ServerMovementControl{ticket: 1, immediate: true, unit_id: vehicle_guid}}],
          else: []

      Vehicles.board(vehicle_guid, player, seat_type, seat_position, extras)
    end
  end

  @doc """
  The packets that take `player` off the world vehicle `vehicle_guid`, which stays: off the
  platform at `position` (the vehicle's place) facing `rotation`, out of the seat, and its
  movement control back (as a taxi's landing, `BezgelorWorld.Zone.TaxiVehicle.land/1`).
  """
  @spec leave(non_neg_integer(), non_neg_integer(), tuple(), tuple() | nil) :: Vehicles.outbound()
  def leave(vehicle_guid, player, position, rotation) do
    off_platform =
      {:all,
       %ServerEntityCommand{
         guid: player,
         time: BezgelorCore.EntityClock.now(),
         server_controlled: true,
         commands: TaxiFlight.off_vehicle_commands(position, rotation)
       }}

    Vehicles.off_vehicle(vehicle_guid, player, off_platform) ++
      [{:player, %ServerMovementControl{ticket: 1, immediate: true, unit_id: player}}]
  end

  @doc "The packets for the others when a seated player leaves the zone: out of the seat."
  @spec removed(non_neg_integer(), non_neg_integer()) :: Vehicles.outbound()
  def removed(vehicle_guid, player),
    do: for({:all, packet} <- Vehicles.off_vehicle(vehicle_guid, player), do: {:others, packet})
end
