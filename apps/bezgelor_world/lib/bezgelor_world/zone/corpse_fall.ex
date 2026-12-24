defmodule BezgelorWorld.Zone.CorpseFall do
  @moduledoc """
  A flying creature that dies comes down to the terrain below it.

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
  to the ground; the server knew the terrain, we take it from the client's own
  map files (`BezgelorData.Terrain`).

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

  A ground creature never falls, so a creature killed on a bridge or an upper
  floor doesn't drop through it (the terrain heights have no buildings). A
  flyer killed over a structure does, unless its spawn names the height of the
  floor there (`floor`, a script's `:spawn` option: the attackers of a holdout
  that come in on one): it comes down to that.

  ## How

  When the corpse is more than 2 m above the terrain (less is the
  client's own correction, which only a unit in Walk gets: one in hover mode
  falls from 0.1 m up), it is sent along a straight path to the terrain
  below at free-fall pace (time sqrt(2h/g), g 9.8 m/s²), its state with the
  ground bit 0x100 so that the client puts it on its own terrain at the end
  (not in hover mode, where the client would lower it to 1 m under the ground on
  most models: there it lies where the path ends, on the terrain),
  turning to its spawn facing (as a creature does after a fight,
  `CreatureCombat.facing_commands/2`; a corpse would otherwise keep turning to
  its last target, and a vertical path gives no direction to face along). The entity's
  position is the landing point at once: a player who comes into view later and
  the corpse's despawn use it, and so does the loot, unless it would lie out of
  the party's reach there (`BezgelorWorld.Zone.Loot`).
  """

  import Bitwise

  alias BezgelorData.{Store, Terrain}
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
  @gravity 9.8
  @min_fall_ms 250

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
  `{:fall, landing, fall_ms}` for a flyer above the terrain, else `:stay`.
  `height_fun` (`fn x, z -> y | nil end`) defaults to the world's terrain; `mode` is
  the movement mode the creature is in (`ServerEntityCreate.movement_mode/1`).
  """
  @spec landing(
          non_neg_integer() | nil,
          non_neg_integer() | nil,
          {number(), number(), number()},
          (number(), number() ->
             number() | nil)
          | nil,
          non_neg_integer()
        ) ::
          {:fall, {float(), float(), float()}, pos_integer()} | :stay
  def landing(world_id, creature_id, position, height_fun \\ nil, mode \\ 0)

  def landing(world_id, creature_id, {x, y, z}, height_fun, mode)
      when is_number(x) and is_number(y) and is_number(z) do
    if flyer?(creature_id) do
      height_fun = height_fun || fn hx, hz -> world_id && Terrain.height_at(world_id, hx, hz) end
      fall_to(height_fun.(x, z), {x, y, z}, mode)
    else
      :stay
    end
  end

  def landing(_world_id, _creature_id, _position, _height_fun, _mode), do: :stay

  @doc """
  The fall from `{x, y, z}` to terrain height `ground` (nil: no terrain known) of a unit in `mode`: in Walk
  from more than 2 m, else from more than 0.1 m.
  """
  @spec fall_to(number() | nil, {number(), number(), number()}, non_neg_integer()) ::
          {:fall, {float(), float(), float()}, pos_integer()} | :stay
  def fall_to(ground, position, mode \\ 0)

  def fall_to(ground, {x, y, z}, mode) when is_number(ground) do
    drop = y - ground

    if drop > min_drop(mode) do
      fall_ms = max(round(:math.sqrt(2 * drop / @gravity) * 1000), @min_fall_ms)
      {:fall, {x / 1, ground / 1, z / 1}, fall_ms}
    else
      :stay
    end
  end

  def fall_to(_ground, _position, _mode), do: :stay

  defp min_drop(0), do: @min_drop
  defp min_drop(_mode), do: @min_drop_unlowered

  @doc """
  The ServerEntityCommand payload of the fall: face `rotation` (`{yaw, pitch,
  roll}`), the state of a unit at rest in its movement `mode` (the ground bit in
  Walk), and a straight path down that takes `fall_ms`.
  """
  @spec commands(
          {number(), number(), number()},
          {number(), number(), number()},
          pos_integer(),
          {number(), number(), number()},
          non_neg_integer()
        ) ::
          [map()]
  def commands({_, fy, _} = from, {_, ty, _} = to, fall_ms, rotation, mode \\ 0) do
    [
      %{type: :set_state, state: CreatureMovement.resting_state(mode)},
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
