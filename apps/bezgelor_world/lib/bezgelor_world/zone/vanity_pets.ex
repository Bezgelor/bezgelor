defmodule BezgelorWorld.Zone.VanityPets do
  @moduledoc """
  A player's vanity pet (NexusForever `PetEntity` and `HandleEffectSummonVanityPet`):
  a harmless companion creature that follows its owner. This module is pure: it
  builds the pet, the packets that show, move and remove it, and where it is. The
  zone holds the pet in the owner's player info (`BezgelorWorld.Zone.AppearanceHooks`).

  **Summon.** The SummonVanityPet effect (dataBits00 Creature2) replaces any pet
  the player has with a new one at the player's position. The owner and the players
  who have the owner get ServerEntityCreate (entity type 24, owner id, Health 800, Level 3, the
  creature's display info) and ServerPathScientistUnitScanParameters (scannable,
  as NexusForever sends for a pet).

  **Follow** (NexusForever `PetEntity.Follow`, once a second): when the pet is
  `recalculate_distance` (5 m) or more from its owner it walks to a point
  `follow_distance` (3 m) from the owner. NexusForever moves it with its navmesh
  movement manager; bezgelor has no navmesh, so the pet walks a straight line with
  the commands every walking creature gets (`CreatureMovement.path_commands/2`: the
  client plays a unit's walk only in the Move state) and, if the owner is far
  away (a teleport inside the zone), is placed beside it at once. Its speed is what
  brings it there just after the next look at the owner (`speed/1`, designed), so it
  keeps an owner's pace, on foot or mounted, and walks on without a stop between two
  looks. The pet's position between updates is dead-reckoned along that line.

  **Dismiss.** ServerEntityDestroy to the same players. A pet is also removed when its
  owner leaves the zone (logout, teleport, NexusForever `DestroyDependents`).
  """

  alias BezgelorData.Store
  alias BezgelorProtocol.CreatureMovement

  alias BezgelorProtocol.Packets.World.{
    ServerEntityCommand,
    ServerEntityCreate,
    ServerEntityDestroy,
    ServerPathScientistUnitScanParameters
  }

  # NexusForever PetEntity
  @follow_distance 3.0
  @recalculate_distance 5.0
  @follow_interval_ms 1_000
  # Further than this the pet is placed beside its owner instead of walking (designed).
  @teleport_distance 60.0
  # A leg lasts this long: a little over the interval, so the pet is still walking when the next begins (designed).
  @leg_ms 1_250
  # The slowest and fastest a pet walks, in m/s (designed).
  @min_speed 3.0
  @max_speed 40.0

  @type pet :: %{
          guid: non_neg_integer(),
          owner: non_neg_integer(),
          creature_id: non_neg_integer(),
          spell4_base_id: non_neg_integer() | nil,
          display_info: non_neg_integer(),
          faction: non_neg_integer(),
          from: {float(), float(), float()},
          to: {float(), float(), float()},
          started_at: integer(),
          arrives_at: integer(),
          rotation: {float(), float(), float()},
          next_follow_at: integer()
        }

  @type outbound :: [{:all | :others, struct()}]

  def follow_distance, do: @follow_distance
  def recalculate_distance, do: @recalculate_distance
  def teleport_distance, do: @teleport_distance

  @doc "The speed (m/s) at which a pet walks a leg of `distance` metres."
  @spec speed(float(), pos_integer()) :: float()
  def speed(distance, leg_ms \\ @leg_ms), do: (distance * 1000 / leg_ms) |> max(@min_speed) |> min(@max_speed)

  @doc """
  What a follower who stands at `here` does about an owner at `owner_position`: nil (near enough), `{:walk, to, speed}`,
  or `{:place, to}` (too far away to walk). A pet's own rule, and that of a quest's companion
  (`BezgelorWorld.Scripts.QuestCompanions`), who looks at the owner more often and so has a shorter `leg_ms`.
  """
  @spec leg({float(), float(), float()}, {float(), float(), float()}, pos_integer()) ::
          nil | {:walk, {float(), float(), float()}, float()} | {:place, {float(), float(), float()}}
  def leg(here, owner_position, leg_ms \\ @leg_ms) do
    distance = distance(here, owner_position)

    cond do
      distance < @recalculate_distance ->
        nil

      distance > @teleport_distance ->
        {:place, beside(owner_position, here)}

      true ->
        to = beside(owner_position, here)
        {:walk, to, speed(distance(here, to), leg_ms)}
    end
  end

  @doc """
  A new pet for `owner` (`%{guid, position, rotation, faction}`) of `creature_id`,
  summoned by `spell4_base_id` (nil when summoned directly), at `now` (ms).
  """
  @spec new(map(), non_neg_integer(), non_neg_integer() | nil, non_neg_integer(), integer()) :: pet()
  def new(owner, creature_id, spell4_base_id, pet_guid, now) do
    display_info =
      case Store.get_vanity_pet_creature(creature_id) do
        {:ok, %{displayInfo: info}} -> info
        _ -> 0
      end

    %{
      guid: pet_guid,
      owner: owner.guid,
      creature_id: creature_id,
      spell4_base_id: spell4_base_id,
      display_info: display_info,
      faction: owner.faction,
      from: owner.position,
      to: owner.position,
      started_at: now,
      arrives_at: now,
      rotation: owner.rotation || {0.0, 0.0, 0.0},
      next_follow_at: now + @follow_interval_ms
    }
  end

  @doc "The packets that show a new pet to everyone (NexusForever `PetEntity.OnAddToMap`)."
  @spec summon_packets(pet(), integer()) :: outbound()
  def summon_packets(pet, now) do
    [{:all, create_packet(pet, position(pet, now), 0x01)}, {:all, scan_parameters(pet)}]
  end

  @doc "The packets for a player who arrives while the pet is out (an Immediate create)."
  @spec introduce(pet(), integer()) :: [struct()]
  def introduce(pet, now), do: [create_packet(pet, position(pet, now), 0x02), scan_parameters(pet)]

  @doc "The packet that removes the pet."
  @spec dismiss_packets(pet()) :: outbound()
  def dismiss_packets(pet), do: [{:all, %ServerEntityDestroy{guid: pet.guid}}]

  @doc "Where the pet is at `now` (dead-reckoned along its walk)."
  @spec position(pet(), integer()) :: {float(), float(), float()}
  def position(%{from: from, to: to, started_at: t0, arrives_at: t1}, now) do
    cond do
      now >= t1 or t1 <= t0 -> to
      now <= t0 -> from
      true -> lerp(from, to, (now - t0) / (t1 - t0))
    end
  end

  @doc """
  The owner moved to `owner_position` at `now`. Once a second, whether or not the owner
  still moves (`AppearanceHooks.follow_owners/1`), a pet that has
  fallen `#{@recalculate_distance}` m or more behind walks (or, from further than
  `#{@teleport_distance}` m, jumps) to beside its owner. Returns the pet and the
  packets for everyone.
  """
  @spec follow(pet(), {float(), float(), float()}, integer()) :: {pet(), outbound()}
  def follow(%{next_follow_at: next} = pet, _owner_position, now) when now < next, do: {pet, []}

  def follow(pet, owner_position, now) do
    pet = %{pet | next_follow_at: now + @follow_interval_ms}
    here = position(pet, now)

    case leg(here, owner_position) do
      nil ->
        {pet, []}

      {:place, target} ->
        pet = %{pet | from: target, to: target, started_at: now, arrives_at: now}

        place = [
          %{type: :set_state_default},
          %{type: :set_move_defaults, blend: false},
          %{type: :set_position, position: target, blend: false}
        ]

        {pet, [{:all, command(pet, place)}]}

      {:walk, target, speed} ->
        path = [here, target]
        duration = round(distance(here, target) / speed * 1000)
        rotation = CreatureMovement.path_end_rotation(path, here, pet.rotation)
        pet = %{pet | from: here, to: target, started_at: now, arrives_at: now + duration, rotation: rotation}
        {pet, [{:all, command(pet, CreatureMovement.path_commands(path, speed))}]}
    end
  end

  @doc "Euclidean distance."
  @spec distance({number(), number(), number()}, {number(), number(), number()}) :: float()
  def distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  # -- geometry and packets ----------------------------------------------------------

  # The point `follow_distance` from the owner on the line towards the pet.
  defp beside({ox, oy, oz} = owner, {px, _py, pz}) do
    dx = px - ox
    dz = pz - oz
    length = :math.sqrt(dx * dx + dz * dz)

    if length < 0.001,
      do: {ox + @follow_distance, oy, oz},
      else: {ox + dx / length * @follow_distance, elem(owner, 1), oz + dz / length * @follow_distance}
  end

  defp lerp({x1, y1, z1}, {x2, y2, z2}, t), do: {x1 + (x2 - x1) * t, y1 + (y2 - y1) * t, z1 + (z2 - z1) * t}

  defp command(pet, commands) do
    %ServerEntityCommand{
      guid: pet.guid,
      time: BezgelorCore.EntityClock.now(),
      server_controlled: true,
      commands: commands
    }
  end

  defp scan_parameters(pet),
    do: %ServerPathScientistUnitScanParameters{unit_id: pet.guid, scan_reward_flags: 0, scannable: true}

  defp create_packet(pet, position, flags) do
    ServerEntityCreate.vanity_pet(%{
      guid: pet.guid,
      creature_id: pet.creature_id,
      owner_id: pet.owner,
      display_info: pet.display_info,
      position: position,
      rotation: pet.rotation,
      faction: pet.faction,
      create_flags: flags
    })
  end
end
