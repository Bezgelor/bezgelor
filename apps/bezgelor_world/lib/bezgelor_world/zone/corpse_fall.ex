defmodule BezgelorWorld.Zone.CorpseFall do
  @moduledoc """
  A flying creature that dies comes to rest on the highest surface at or under it: the terrain, or the floor of a
  building, platform or bridge, or a prop.

  ## Why the server has to do it

  The client draws a server-controlled unit at the position the server last
  gave it. Its only ground correction (movement tick 0x1405b5070, state bit
  0x100) moves the drawn unit at most 2 m down, and dying changes nothing
  about it: the death-state handler (0x1403db870 -> unit 0x14045e740 /
  0x14045ec90) sets the dead flag, stops the unit's effects and starts the
  death sequence, but never touches its movement. NexusForever's
  UnitEntity.OnDeath sends nothing about movement either. So a creature that
  died 20 m up stayed 20 m up until its corpse went (seen in the client
  2026-10-14: two Honeysting Strikers in Galeras). In retail a dying flyer fell
  to the ground, and over a building onto its floor (a Wired Buzzard of "We
  Built This Sentry", https://www.youtube.com/watch?v=Bfzosh-Ny0w&t=855). The
  recording does not show whether the server moved it. We take the terrain from
  the client's own map files (`BezgelorData.Terrain`) and the floors from its collision meshes
  (`BezgelorData.Floors`).

  ## Who falls (designed)

  The capture has no movement type, so a flyer is told by its Creature2 flags,
  checked against the captured spawns of the Eastern, Western and NewCentral
  maps and the terrain under them (docs/research/2026-10-14-flyer-death-fall.md):

    * 0x20 is on the birds and insects (Razorbeaks, Honeystings, Buzzbings,
      Stormwings, Mossbeaks, Steamgliders), 0x1000 on hovering units (probes,
      gliders, Augmentors) and many props; non-object creatures with either
      are captured more than 3 m above the terrain in 2,059 of 4,113 spawns,
      those with neither in 2,482 of 37,341;
    * 0x200 is on the swimmers (Chaar, Shellarks, Piranhas): they stay where
      they die, in the water;
    * objects (archetype 29: nests, crystals, crates) stay where they are.

  A ground creature never falls: it dies where it stands.

  ## Where to

  One rule for all of them: the highest known surface that is not above the
  corpse. A floor counts up to 0.6 m over it, since its height is that of the
  middle of a 1 m square. Terrain up to 5 m over it is its ground, and it stays:
  a melee flyer fights at its target's height, which beside a slope can be
  inside the hill. Higher terrain, the roof of a cave, does not count. A steep
  rock or a spire is a surface like any other (no recording shows one). The
  floors are in a generated file per map (`tools/terrain/extract_floors.py`).
  Without it, or outside its cells, a flyer comes down to the floor its spawn
  names (`floor`, a script's `:spawn` option: the attackers of a holdout that come
  in on one). When it names none, the terrain is the only surface, and a flyer
  killed over a building can fall through its floor; without a terrain file either
  it stays in the air.

  ## How

  A corpse falls from more than 2 m over terrain in Walk and from more than
  0.1 m in other modes. Over a floor it falls from more than half a metre.
  It follows a straight path to the surface at free-fall pace (time sqrt(2h/g), g 9.8 m/s²),
  turning to its spawn facing (as a creature does after a fight,
  `CreatureCombat.facing_commands/2`; a corpse would otherwise keep turning to
  its last target, and a vertical path gives no direction to face along). On the
  terrain a walking unit has the ground bit 0x100, so that the client puts it on its
  own ground at the end. Hovering units keep their resting state.
  On a floor a walking unit has no ground bit because the client's correction knows the
  terrain only, and drew a corpse on a floor 1.6 m over it that much too low, with
  only its top above the floor (seen in the client 2026-12-23). The entity's
  position is the landing point at once: a player who comes into view later and
  the corpse's despawn use it, and so does the loot, unless it would lie out of
  the party's reach there (`BezgelorWorld.Zone.Loot`).
  """

  import Bitwise

  alias BezgelorData.{Floors, Store, Terrain}
  alias BezgelorProtocol.CreatureMovement

  # Creature2.flags
  @flag_flying 0x20
  @flag_hover 0x1000
  @flag_swimmer 0x200
  # Creature2ArcheType 29: objects (BezgelorWorld.Zone.SceneProps)
  @object_archetype 29

  # The client lowers a unit in Walk (state bit 0x100) by up to 2 m itself.
  @min_drop 2.0
  # In the other modes it lowers none, so the whole way down is the server's.
  @min_drop_unlowered 0.1
  # Over a floor the server does not rely on that: only the file's own error is left out.
  @min_floor_drop 0.5
  # How far a floor of the file may lie over the feet of a unit that stands on it (`geometry.STEP`).
  @step 0.6
  # Terrain up to this far over the corpse is the hill it fought beside; the captured flyers on a floor under the terrain
  # have 13 m or more over them.
  @inside_hill 5.0
  @gravity 9.8
  @min_fall_ms 250

  @typedoc "What a corpse lands on."
  @type surface :: :terrain | :floor
  @type fall :: {:fall, {float(), float(), float()}, pos_integer(), surface()}

  @doc "Do the Creature2 row's flags and archetype make it a flyer (see the moduledoc)?"
  @spec flyer_row?(map()) :: boolean()
  def flyer_row?(row) when is_map(row) do
    flags = Map.get(row, :flags, 0) || 0
    archetype = Map.get(row, :creature2ArcheTypeId, 0) || 0

    (flags &&& (@flag_flying ||| @flag_hover)) != 0 and (flags &&& @flag_swimmer) == 0 and
      archetype != @object_archetype
  end

  @doc "Is Creature2 `creature_id` a flyer?"
  @spec flyer?(non_neg_integer() | nil) :: boolean()
  def flyer?(creature_id) when is_integer(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, row} -> flyer_row?(row)
      _ -> false
    end
  rescue
    ArgumentError -> false
  end

  def flyer?(_creature_id), do: false

  @doc """
  Where a creature that died at `position` in world `world_id` comes to rest:
  `{:fall, landing, fall_ms, surface}` for a flyer above a surface, else `:stay`.
  The surface is the highest of the world's floors and its terrain; where the floors' files know nothing it is
  `spawn_floor`, the height its script spawned it on, when there is one.
  The movement mode determines whether the client lowers the unit to terrain.
  """
  @spec landing(
          non_neg_integer() | nil,
          non_neg_integer() | nil,
          {number(), number(), number()},
          number() | nil,
          non_neg_integer()
        ) :: fall() | :stay
  def landing(world_id, creature_id, position, spawn_floor \\ nil, mode \\ 0)

  def landing(world_id, creature_id, {x, y, z}, spawn_floor, mode)
      when is_number(x) and is_number(y) and is_number(z) do
    if world_id && flyer?(creature_id) do
      case Floors.at(world_id, x, z) do
        :unknown when is_number(spawn_floor) -> fall_to(spawn_floor, {x, y, z}, :floor, mode)
        :unknown -> fall_among([], world_id, {x, y, z}, mode)
        surfaces -> fall_among(surfaces, world_id, {x, y, z}, mode)
      end
    else
      :stay
    end
  end

  def landing(_world_id, _creature_id, _position, _spawn_floor, _mode), do: :stay

  defp fall_among(surfaces, world_id, {x, y, z} = position, mode) do
    floor = highest(surfaces, :floor, y + @step)

    # (The terrain's own file is finer than the floors' and goes first.)
    ground = Terrain.height_at(world_id, x, z) || highest(surfaces, :terrain, y + @inside_hill)
    ground = if ground && ground <= y + @inside_hill, do: ground

    if floor && (ground == nil or floor > ground),
      do: fall_to(floor, position, :floor, mode),
      else: fall_to(ground, position, :terrain, mode)
  end

  defp highest(surfaces, kind, limit) do
    for({height, ^kind} <- surfaces, height <= limit, do: height) |> Enum.max(fn -> nil end)
  end

  @doc """
  The fall from `{x, y, z}` to a surface at height `ground` (nil: none known), the terrain or a floor, when it is
  far enough down.
  """
  @spec fall_to(number() | nil, {number(), number(), number()}, surface(), non_neg_integer()) ::
          fall() | :stay
  def fall_to(ground, position, surface \\ :terrain, mode \\ 0)

  def fall_to(ground, {x, y, z}, surface, mode)
      when is_number(ground) and
             ((surface == :terrain and mode == 0 and y - ground > @min_drop) or
                (surface == :terrain and mode != 0 and y - ground > @min_drop_unlowered) or
                (surface == :floor and y - ground > @min_floor_drop)) do
    drop = y - ground
    fall_ms = max(round(:math.sqrt(2 * drop / @gravity) * 1000), @min_fall_ms)
    {:fall, {x / 1, ground / 1, z / 1}, fall_ms, surface}
  end

  def fall_to(_ground, _position, _surface, _mode), do: :stay

  @doc """
  The ServerEntityCommand payload of the fall: face `rotation` (`{yaw, pitch,
  roll}`), the state for the `surface` it lands on, and a straight path down that
  takes `fall_ms`.
  """
  @spec commands(
          {number(), number(), number()},
          {number(), number(), number()},
          pos_integer(),
          {number(), number(), number()},
          surface(),
          non_neg_integer()
        ) ::
          [map()]
  def commands({_, fy, _} = from, {_, ty, _} = to, fall_ms, rotation, surface, mode \\ 0) do
    [
      %{
        type: :set_state,
        state:
          if(surface == :floor and mode == 0, do: 0, else: CreatureMovement.resting_state(mode))
      },
      %{type: :set_move_defaults, blend: false},
      %{type: :set_rotation, rotation: rotation, blend: true},
      %{
        type: :set_position_path,
        positions: [from, to],
        speed: abs(fy - ty) / (fall_ms / 1000),
        spline_type: :linear,
        spline_mode: :one_shot,
        offset: 0,
        blend: true
      }
    ]
  end
end
