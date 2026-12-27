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
  So moving creatures get `Move | 0x100`, and resting creatures SetStateDefault.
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
  # ModeType.Walk
  @mode_walk 0

  @doc "Commands for walking a linear path (wander, waypoint patrols)."
  @spec path_commands([{float(), float(), float()}], float()) :: [map()]
  def path_commands(path, speed) do
    [
      %{type: :set_state, state: @state_move_on_ground},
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
  """
  @spec spline_commands(Spline.t(), float()) :: [map()]
  def spline_commands(%Spline{} = spline, t) do
    [
      %{type: :set_mode, mode: @mode_walk},
      %{type: :set_state, state: @state_move_on_ground},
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

  The unit faces as the same spline's node facings say (SetRotationSpline, at the same time
  parameter), so the client turns it with its path. Without it the unit keeps the rotation it was
  created with, and a captured moving platform's capture has 0 there where its spline's facing does
  not (the A9 retest of 1.1.4: lifts drawn turned).
  """
  @spec platform_commands(Spline.t(), number()) :: [map()]
  def platform_commands(%Spline{} = spline, elapsed_ms) do
    t = spline |> Spline.t_at(elapsed_ms) |> within_period(spline.mode)

    platform_motion(Application.get_env(:bezgelor_protocol, :platform_motion, :still)) ++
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

  @doc "Commands that stop a creature where it is (e.g. a patrol interrupted by combat)."
  @spec stop_commands({float(), float(), float()}) :: [map()]
  def stop_commands(position) do
    [
      %{type: :set_state_default},
      %{type: :set_move_defaults, blend: false},
      %{type: :set_position, position: position, blend: true}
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
