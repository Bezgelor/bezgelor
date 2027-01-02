defmodule BezgelorProtocol.CreatureMovement do
  @moduledoc """
  ServerEntityCommand payloads for server-driven creature movement, shared by
  the creature AI broadcasts and the view sync that sends a creature's current
  movement to a player who has just come into range.

  ## State flags

  The client keeps a server-controlled unit on the ground only while its state
  has bit `0x100` (set by the client itself for Walk mode under SetStateDefault).
  With an explicit state lacking it, the unit is drawn at its raw position and
  floats wherever that is above the terrain (client movement tick 0x1405b5070).
  So moving creatures get `Move | 0x100`, and resting creatures SetStateDefault. A creature in another
  mode than Walk gets the state the client derives for that mode instead, without the bit
  (`path_commands/3`, `resting_state/1`). The client lowers a unit onto the terrain, which knows no props: one that walks
  on a prop of the map (`:raised`) gets no bit either, and is drawn at the height of its path.
  """

  alias BezgelorCore.{EntityClock, Spline}
  alias BezgelorProtocol.Packets.World.ServerEntityCommand
  alias BezgelorProtocol.PacketWriter

  # NexusForever StateFlags: Move = 0x02, Unknown100 = 0x100 (on the ground)
  @state_move_on_ground 0x0102
  # Move without the Walk bit, as a lift's trip (BezgelorWorld.Zone.Lifts).
  @state_move 0x0002
  # No flag: not moving, so the client does not turn the unit to its move vector (a platform).
  @state_still 0x0000
  # ModeType.Walk and Swim
  @mode_walk 0
  @mode_swim 1

  @typedoc "How a creature moves (`ServerEntityCreate.walk_mode/2`)."
  @type mode ::
          non_neg_integer() | :raised | :swim | {:ashore, non_neg_integer() | :raised}

  @doc """
  Commands for moving along a linear path (wander, waypoint patrols, chases, a script's path).

  `mode` is the unit's own movement mode (`ServerEntityCreate.movement_mode/1`): a hovering creature gets
  the state of that mode, not the ground bit, which would draw most of them up to 1 m in the ground while
  they move. The mode itself is not sent: the unit has it from its creation. `:raised`: one in Walk mode that is not on the
  terrain (`ServerEntityCreate.walk_mode/2`). One that swims in the water and walks on land is told its mode with each way:
  `:swim`, or `{:ashore, mode}` with the mode it walks in.
  """
  @spec path_commands([{float(), float(), float()}], float(), mode()) :: [map()]
  def path_commands(path, speed, mode \\ @mode_walk)

  def path_commands(path, speed, :swim = mode),
    do: mode_commands(mode) ++ path_commands(path, speed, @mode_swim)

  def path_commands(path, speed, {:ashore, walk} = mode),
    do: mode_commands(mode) ++ path_commands(path, speed, walk)

  def path_commands(path, speed, mode) do
    [
      %{type: :set_state, state: moving_state(mode)},
      %{type: :set_move_defaults, blend: false},
      # Auto-face along the path
      %{type: :set_rotation_defaults, blend: false},
      %{
        type: :set_position_path,
        positions: path,
        speed: speed,
        spline_type: :linear,
        spline_mode: :one_shot,
        offset: 0,
        blend: true
      }
    ]
  end

  @doc """
  The state of a unit in `mode` that does not move by itself, as the client derives it: `moving_state/1`
  without Move. For a unit whose state is set and not left to the client (`Zone.CorpseFall`).
  """
  @spec resting_state(non_neg_integer()) :: non_neg_integer()
  def resting_state(mode), do: moving_state(mode) - @state_move

  @doc """
  The rotation a unit has at the end of `path_commands/2`'s path, walked from `from`: the client
  faces it along the path (SetRotationDefaults), so it ends facing its last leg, the client's yaw
  `atan2(-dx, -dz)`. Pitch and roll are kept; with no leg (an empty path, or one that ends where
  it starts) `rotation` stays.
  """
  @spec path_end_rotation(
          [{number(), number(), number()}],
          {number(), number(), number()},
          tuple()
        ) ::
          tuple()
  def path_end_rotation(path, from, rotation) do
    case Enum.take([from | path], -2) do
      [{ax, _, az}, {bx, _, bz}] when ax != bx or az != bz ->
        {_yaw, pitch, roll} = rotation
        {:math.atan2(-(bx - ax), -(bz - az)), pitch, roll}

      _ ->
        rotation
    end
  end

  @doc """
  Commands for following a client table spline from time parameter `t`
  (NexusForever SplineAI: SetMode(Walk) + LaunchSpline). The client animates the
  whole spline, including mode, pauses and Catmull-Rom curves, by itself. `t` is
  sent within the mode's period: the parameter is a 32-bit float, too coarse for
  the rounds of a unit that has been under way for days.

  `mode` is the unit's own movement mode (`ServerEntityCreate.movement_mode/1`). It keeps it after the
  patrol: a hovering creature put in Walk has no hover animations any more, its death among them. The
  state goes with it (`moving_state/1`).
  """
  @spec spline_commands(Spline.t(), float(), non_neg_integer() | :swim) :: [map()]
  def spline_commands(spline, t, mode \\ @mode_walk)
  def spline_commands(spline, t, :swim), do: spline_commands(spline, t, @mode_swim)

  def spline_commands(%Spline{} = spline, t, mode) do
    [
      %{type: :set_mode, mode: mode},
      %{type: :set_state, state: moving_state(mode)},
      %{type: :set_move_defaults, blend: false},
      %{type: :set_rotation_defaults, blend: false},
      %{
        type: :set_position_spline,
        spline_id: spline.spline_id,
        speed: spline.speed,
        position: within_period(t, spline.mode),
        mode: spline.mode,
        offset: 0,
        blend: false,
        is_continuing: false,
        adjust_speed_to_length: true
      }
    ]
  end

  # The state the client itself derives for a moving unit in each mode (0x140783231). Only Walk has the
  # ground bit 0x100: with it the client would lower a unit in hover mode to `groundOffsetHover` above the
  # terrain, which is -1 on most models, so up to 1 m into the ground (0x1405b5553).
  defp moving_state(1), do: 0x0282
  defp moving_state(2), do: 0x0482
  defp moving_state(3), do: 0x0082
  defp moving_state(:raised), do: @state_move
  defp moving_state(_walk), do: @state_move_on_ground

  @doc """
  Commands that hold a unit at `position`, turned by `rotation`, with no motion of its own: state 0, without the ground bit,
  so the client does not stand it on the terrain.
  """
  @spec held_commands({number(), number(), number()}, {number(), number(), number()}) :: [map()]
  def held_commands(position, rotation) do
    [
      %{type: :set_state, state: 0},
      %{type: :set_move_defaults, blend: false},
      %{type: :set_position, position: position, blend: false},
      %{type: :set_rotation, rotation: rotation, blend: false}
    ]
  end

  @doc """
  Commands that put a platform on its client table spline `elapsed_ms` after it started: the client
  carries on along it by itself. The explicit state is 0 and the move vector 0 (`platform_motion/1`):
  not the Walk bit, so the unit is not lowered onto the terrain, and not Move with the path's velocity,
  which makes the client face the unit where its path goes. The time parameter is taken within the mode's period,
  so it stays small however long the zone has run.

  The unit faces as the same spline's node facings say, turned by 180 degrees in the reversed modes 3 and 5
  (docs/research/2026-10-09-client-error-logs.md has every mode; SetRotationSpline, at the same time
  parameter), so the client turns it with its path. Without it the unit keeps the rotation it was
  created with, and a captured moving platform's capture has 0 there where its spline's facing does
  not (the A9 retest of 1.1.4: lifts drawn turned).
  """
  @spec platform_commands(Spline.t(), number()) :: [map()]
  def platform_commands(%Spline{} = spline, elapsed_ms) do
    t = spline |> Spline.t_at(elapsed_ms) |> within_period(spline.mode)

    platform_motion() ++
      [
        %{
          type: :set_rotation_spline,
          spline_id: spline.spline_id,
          speed: spline.speed,
          position: t,
          mode: spline.mode,
          offset: 0,
          blend: false,
          adjust_speed_to_length: true
        },
        %{
          type: :set_position_spline,
          spline_id: spline.spline_id,
          speed: spline.speed,
          position: t,
          mode: spline.mode,
          offset: 0,
          blend: false,
          is_continuing: false,
          adjust_speed_to_length: true
        }
      ]
  end

  @doc """
  Commands that move a unit along `spline` by its places and their times (SetPositionKeys) instead of the
  spline's id: from `elapsed_ms` after the start, for `for_ms`, a place every `step_ms`, the first one now
  (`clock`, entity time). For a path the client's tables have only in another world's coordinates: the lift
  and the ferris wheel of two housing plugs, whose splines lie where the plug's cell was built. The state and
  the move vector are 0, as `platform_commands/2`'s, so the unit keeps the facing it was created with.
  """
  @spec key_commands(Spline.t(), number(), number(), pos_integer(), non_neg_integer()) :: [map()]
  def key_commands(%Spline{} = spline, elapsed_ms, for_ms, step_ms, clock \\ EntityClock.now()) do
    keys =
      for i <- 0..ceil(for_ms / step_ms), at = min(i * step_ms, round(for_ms)) do
        {rem(clock + at, 0x1_0000_0000), Spline.position_at(spline, elapsed_ms + at)}
      end

    platform_motion(:still) ++ [%{type: :set_position_keys, keys: keys, blend: false}]
  end

  @doc "The commands for the state and the move vector of a platform on its way (see `platform_commands/2`)."
  @spec platform_motion() :: [map()]
  def platform_motion,
    do: platform_motion(Application.get_env(:bezgelor_protocol, :platform_motion, :still))

  # A platform's state and move vector (designed, `config :bezgelor_protocol, :platform_motion`). The client's
  # movement tick (0x1405b5070) turns a unit to face its move vector, over the facing its rotation commands
  # give, when its state has the Move bit (0x2) and the move vector is not zero; SetMoveDefaults makes the move
  # vector its SetPositionSpline's velocity. A lift's path is up and down, so that heading is float noise and
  # small drifts (the A9 retest of 1.1.4: wiggles, a 45 degree turn on landing and take-off).
  # :still (default): state 0 and move 0, the facing is SetRotationSpline's alone.
  # :still_state: state 0, move from the path. :moving: Move and move from the path (1.1.4 round 2).
  defp platform_motion(:moving),
    do: [%{type: :set_state, state: @state_move}, %{type: :set_move_defaults, blend: false}]

  defp platform_motion(:still_state),
    do: [%{type: :set_state, state: @state_still}, %{type: :set_move_defaults, blend: false}]

  defp platform_motion(_still),
    do: [
      %{type: :set_state, state: @state_still},
      %{type: :set_move, move: {0.0, 0.0, 0.0}, blend: false}
    ]

  defp within_period(t, mode) do
    case period(mode) do
      nil -> t
      period -> t - Float.floor(t / period) * period
    end
  end

  # How much of the time parameter one cycle of a looping spline mode takes (BezgelorCore.Spline).
  defp period(mode) when mode in [1, 4, 6, 7], do: 2.0
  defp period(mode) when mode in [2, 5], do: 1.0
  defp period(_mode), do: nil

  @doc """
  Turn a creature to face `rotation` (`{yaw, pitch, roll}`, what it was spawned
  with): for a creature that has been fighting (the client otherwise keeps it
  facing the last unit it turned to) or has just respawned.
  """
  @spec face_commands({float(), float(), float()}, boolean()) :: [map()]
  def face_commands({_, _, _} = rotation, blend \\ true),
    do: [%{type: :set_rotation, rotation: rotation, blend: blend}]

  @doc "The command that puts one that swims (`path_commands/3`) in its mode; none for any other, which keeps the one it was made in."
  @spec mode_commands(mode()) :: [map()]
  def mode_commands(:swim), do: [%{type: :set_mode, mode: @mode_swim}]
  def mode_commands({:ashore, _walk}), do: [%{type: :set_mode, mode: @mode_walk}]
  def mode_commands(_mode), do: []

  @doc """
  Commands that stop a creature where it is (e.g. a patrol interrupted by combat). One that is `:raised` (see
  `path_commands/3`) keeps its height; any other is left to the client, which stands it on the ground, or lets it
  swim where it is (`:swim`).
  """
  @spec stop_commands({float(), float(), float()}, mode()) :: [map()]
  def stop_commands(position, mode \\ @mode_walk)

  def stop_commands(position, :swim = mode),
    do: mode_commands(mode) ++ stop_commands(position, @mode_swim)

  def stop_commands(position, {:ashore, walk} = mode),
    do: mode_commands(mode) ++ stop_commands(position, walk)

  def stop_commands(position, mode) do
    [
      if(mode == :raised, do: %{type: :set_state, state: 0}, else: %{type: :set_state_default}),
      %{type: :set_move_defaults, blend: false},
      %{type: :set_position, position: position, blend: true}
    ]
  end

  @doc """
  Commands that carry a creature from `from` to `to` in `ms` milliseconds: a charge or a leap of its own
  spell. On the ground as it stands, and facing as it does (no rotation is sent): a move backwards does
  not turn it round. `mode` as in `stop_commands/2`: one that is `:raised` keeps the heights of its way.
  """
  @spec carry_commands(
          {number(), number(), number()},
          {number(), number(), number()},
          pos_integer(),
          mode()
        ) :: [map()]
  def carry_commands(from, to, ms, mode \\ @mode_walk)

  def carry_commands(from, to, ms, :swim = mode),
    do: mode_commands(mode) ++ carry_commands(from, to, ms, @mode_swim)

  def carry_commands(from, to, ms, {:ashore, walk} = mode),
    do: mode_commands(mode) ++ carry_commands(from, to, ms, walk)

  def carry_commands({fx, fy, fz} = from, {tx, ty, tz} = to, ms, mode)
      when is_integer(ms) and ms > 0 do
    length = :math.sqrt((tx - fx) * (tx - fx) + (ty - fy) * (ty - fy) + (tz - fz) * (tz - fz))

    [
      if(mode == :raised, do: %{type: :set_state, state: 0}, else: %{type: :set_state_default}),
      %{type: :set_move_defaults, blend: false},
      %{
        type: :set_position_path,
        positions: [from, to],
        speed: length * 1000 / ms,
        spline_type: :linear,
        spline_mode: :one_shot,
        offset: 0,
        blend: true
      }
    ]
  end

  @doc """
  Like `encode/2` but not server controlled: for a player's own unit, whose
  movement its client keeps (a ForcedMove such as Gate's blink).
  """
  @spec encode_unit_command(non_neg_integer(), [map()]) :: binary()
  def encode_unit_command(guid, commands) do
    packet = %ServerEntityCommand{
      guid: guid,
      time: BezgelorCore.EntityClock.now(),
      time_reset: false,
      server_controlled: false,
      commands: commands
    }

    {:ok, writer} = ServerEntityCommand.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  @doc "Serialize commands into a ServerEntityCommand payload for `guid`."
  @spec encode(non_neg_integer(), [map()]) :: binary()
  def encode(guid, commands) do
    packet = %ServerEntityCommand{
      guid: guid,
      time: BezgelorCore.EntityClock.now(),
      time_reset: false,
      server_controlled: true,
      commands: commands
    }

    {:ok, writer} = ServerEntityCommand.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
