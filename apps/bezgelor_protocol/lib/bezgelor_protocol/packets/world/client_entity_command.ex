defmodule BezgelorProtocol.Packets.World.ClientEntityCommand do
  @moduledoc """
  ClientEntityCommand (0x0637): the client's movement packet.

  Layout (NexusForever `ClientEntityCommand.Read`): Time uint32, CommandCount
  uint32, then per command a 5-bit EntityCommand id followed by its model. Commands
  are bit-packed back to back, so reaching a later command means decoding every
  earlier one. Model layouts follow NexusForever's `Set*Command.Read` methods.

  Every command kind the client's own 0x0637 reader knows (0 to 29) is decoded or
  skipped by its width; the widths of the kinds this module only skips are checked
  against the client's unpack function for 0x0637 in
  `test/client_oracle/client_entity_command_packets_test.exs`. A kind outside that range
  stops parsing; everything decoded before that point is still returned
  (`complete: false`).
  """

  import Bitwise

  alias BezgelorProtocol.PacketReader

  @set_time 0
  @set_platform 1
  @set_position 2
  @set_position_keys 3
  @set_position_path 4
  @set_position_spline 5
  @set_position_multi_spline 6
  @set_position_projectile 7
  @set_velocity 8
  @set_velocity_keys 9
  @set_velocity_defaults 10
  @set_move 11
  @set_move_keys 12
  @set_move_defaults 13
  @set_rotation 14
  @set_rotation_keys 15
  @set_rotation_spline 16
  @set_rotation_multi_spline 17
  @set_rotation_face_unit 18
  @set_rotation_face_position 19
  @set_rotation_spin 20
  @set_rotation_defaults 21
  @set_scale 22
  @set_scale_keys 23
  @set_state 24
  @set_state_keys 25
  @set_state_default 26
  @set_mode 27
  @set_mode_keys 28
  @set_mode_default 29

  @type command ::
          {:set_position, {float(), float(), float()}}
          | {:set_rotation, {float(), float(), float()}}
          | {:set_rotation_face_unit, non_neg_integer()}
          | {:set_rotation_face_position, {float(), float(), float()}}
          | {:set_platform, non_neg_integer()}
          | {:set_mode, non_neg_integer()}
          | {:set_velocity, {float(), float(), float()} | nil}
          | {:set_state, non_neg_integer()}
          | {:set_position_keys, {float(), float(), float()} | nil}
          | {:other, non_neg_integer()}

  @type t :: %__MODULE__{
          time: non_neg_integer(),
          command_count: non_neg_integer(),
          commands: [command()],
          complete: boolean(),
          clock_bits: [non_neg_integer()],
          commands_bits: non_neg_integer()
        }

  # `clock_bits` is where the commands' times on the client's clock start (uint32 each), and `commands_bits`
  # how long the commands are, both in bits from the first command: the relay needs them
  # (`relayed_commands/3`).
  defstruct time: 0,
            command_count: 0,
            commands: [],
            complete: true,
            clock_bits: [],
            commands_bits: 0

  # Before the commands: Time and CommandCount.
  @header_bits 64
  @header_bytes 8

  @doc "Parse a ClientEntityCommand payload."
  @spec read(binary()) :: {:ok, t()} | {:error, term()}
  def read(payload) when is_binary(payload) do
    reader = PacketReader.new(payload)

    with {:ok, time, reader} <- PacketReader.read_uint32(reader),
         {:ok, count, reader} <- PacketReader.read_uint32(reader) do
      packet = %__MODULE__{time: time, command_count: count}
      packet = read_commands(reader, count, packet)

      {:ok,
       %{
         packet
         | commands: Enum.reverse(packet.commands),
           clock_bits: Enum.reverse(packet.clock_bits)
       }}
    end
  end

  @doc """
  The commands of `payload` (which `packet` was read from, complete) for the players who watch the mover: each time
  on the client's clock goes through `to_time`, the rest stays bit for bit. Returns the commands as a number, first
  bit lowest, and how many bits they are; the padding of the payload's last byte is not among them.

  The times are SetTime's and those of the keys (SetPositionKeys and the others): the client puts every one of them
  through the unit's clock (WildStar64.exe 0x1405b4ab0 case 0, 0x140783910, 0x140786b60). The time offsets of
  the path, spline and key commands are durations.
  """
  @spec relayed_commands(t(), binary(), (non_neg_integer() -> non_neg_integer())) ::
          {non_neg_integer(), non_neg_integer()}
  def relayed_commands(%__MODULE__{complete: true} = packet, payload, to_time) do
    <<_header::binary-size(@header_bytes), commands::binary>> = payload
    commands = :binary.decode_unsigned(commands, :little) &&& (1 <<< packet.commands_bits) - 1

    commands =
      Enum.reduce(packet.clock_bits, commands, fn at, commands ->
        time = commands >>> at &&& 0xFFFF_FFFF
        commands + ((to_time.(time) - time) <<< at)
      end)

    {commands, packet.commands_bits}
  end

  @doc "Last position in the packet, if any."
  @spec position(t()) :: {float(), float(), float()} | nil
  def position(%__MODULE__{commands: commands}), do: last(commands, :set_position)

  @doc """
  Where a move the client flies by itself ends: the last key of the packet's last SetPositionKeys, or nil when the
  packet has none or a SetPosition comes after it. The client answers a ForcedMove with one packet, the place it
  sets out from (SetPosition) and then the whole flight as keys, and says nothing more of its place until it has
  landed (a client of build 16042 flying False Retreat, 2026-12-27).
  """
  @spec flight_end(t()) :: {float(), float(), float()} | nil
  def flight_end(%__MODULE__{commands: commands}) do
    commands
    |> Enum.filter(&match?({kind, _} when kind in [:set_position, :set_position_keys], &1))
    |> List.last()
    |> case do
      {:set_position_keys, place} -> place
      _ -> nil
    end
  end

  @doc """
  The unit the client says the player stands on (SetPlatform), or nil when the packet has no
  SetPlatform. 0 is "none": the positions that follow are the world's again; any other unit
  makes them relative to it.
  """
  @spec platform(t()) :: non_neg_integer() | nil
  def platform(%__MODULE__{commands: commands}), do: last(commands, :set_platform)

  @doc """
  The movement mode the packet last sets (ModeType: 0 Walk, 1 Swim, 2 Slide, 3 Free), or nil when
  it sets none. SetModeDefault is the default mode, Walk. The keyframed form (SetModeKeys) is not
  read.
  """
  @spec mode(t()) :: non_neg_integer() | nil
  def mode(%__MODULE__{commands: commands}), do: last(commands, :set_mode)

  @doc "The packet's last velocity command (SetVelocity in m/s, or the zero of SetVelocityDefaults), or nil without one or when it is no number."
  @spec velocity(t()) :: {float(), float(), float()} | nil
  def velocity(%__MODULE__{commands: commands}), do: last(commands, :set_velocity)

  @doc """
  The movement state flags the packet last sets (NexusForever `StateFlags`: 0x2 moving, 0x40 jumping, 0x80 swimming
  or free, 0x100 on the ground, 0x800 double jump; 0x4 and 0x8 a fall), or nil when it sets none: the client sends the
  command only when the flags changed. SetStateDefault is no flag at all (a guess: no capture shows one). The
  keyframed form (SetStateKeys) is not read.
  """
  @spec state(t()) :: non_neg_integer() | nil
  def state(%__MODULE__{commands: commands}), do: last(commands, :set_state)

  @doc "Last rotation in the packet, if any."
  @spec rotation(t()) :: {float(), float(), float()} | nil
  def rotation(%__MODULE__{commands: commands}), do: last(commands, :set_rotation)

  @doc """
  The packet's last facing command: `{:rotation, {yaw, pitch, roll}}` (SetRotation),
  `{:face_unit, unit_id}` (SetRotationFaceUnit) or `{:face_position, {x, y, z}}`
  (SetRotationFacePosition), or nil. They are one group on the client (its command
  queue keeps the latest of the group, WildStar64.exe 0x140799e80 with the group
  table at 0x140b50f70), so the last one is the facing that holds.
  """
  @spec facing(t()) ::
          {:rotation, {float(), float(), float()}}
          | {:face_unit, non_neg_integer()}
          | {:face_position, {float(), float(), float()}}
          | nil
  def facing(%__MODULE__{commands: commands}) do
    Enum.reduce(commands, nil, fn
      {:set_rotation, r}, _ -> {:rotation, r}
      {:set_rotation_face_unit, id}, _ -> {:face_unit, id}
      {:set_rotation_face_position, p}, _ -> {:face_position, p}
      _, acc -> acc
    end)
  end

  defp last(commands, tag) do
    Enum.reduce(commands, nil, fn
      {^tag, value}, _ -> value
      _, acc -> acc
    end)
  end

  # The commands and their clock bits are collected last first.
  defp read_commands(reader, 0, packet), do: %{packet | commands_bits: commands_bit(reader)}

  defp read_commands(reader, remaining, packet) do
    with {:ok, id, model} <- PacketReader.read_bits(reader, 5),
         {:ok, command, reader} <- read_model(id, model) do
      read_commands(reader, remaining - 1, %{
        packet
        | commands: [command | packet.commands],
          clock_bits: Enum.reverse(clock_bits(id, model), packet.clock_bits)
      })
    else
      _ -> %{packet | complete: false}
    end
  end

  # Where the times on the client's clock are in a command, whose model starts at `model`: a SetTime is one, and the
  # keys commands have one per key, after their count.
  defp clock_bits(@set_time, model), do: [commands_bit(model)]

  defp clock_bits(id, model)
       when id in [@set_position_keys, @set_velocity_keys, @set_move_keys, @set_rotation_keys],
       do: key_bits(model, 10)

  defp clock_bits(id, model) when id in [@set_scale_keys, @set_state_keys, @set_mode_keys],
    do: key_bits(model, 8)

  defp clock_bits(_id, _model), do: []

  defp key_bits(model, count_bits) do
    {:ok, count, times} = PacketReader.read_bits(model, count_bits)
    first = commands_bit(times)
    for key <- 0..(count - 1)//1, do: first + key * 32
  end

  defp commands_bit(reader), do: PacketReader.position(reader) - @header_bits

  defp read_model(@set_position, r) do
    with {:ok, v, r} <- read_vector3(r), {:ok, _blend, r} <- PacketReader.read_bit(r) do
      {:ok, {:set_position, v}, r}
    end
  end

  defp read_model(@set_rotation, r) do
    with {:ok, v, r} <- read_vector3(r), {:ok, _blend, r} <- PacketReader.read_bit(r) do
      {:ok, {:set_rotation, v}, r}
    end
  end

  # SetRotationFaceUnit: UnitId uint32, Blend bit.
  defp read_model(@set_rotation_face_unit, r) do
    with {:ok, id, r} <- PacketReader.read_uint32(r),
         {:ok, _blend, r} <- PacketReader.read_bit(r) do
      {:ok, {:set_rotation_face_unit, id}, r}
    end
  end

  # SetRotationFacePosition: Position Vector3, Blend bit.
  defp read_model(@set_rotation_face_position, r) do
    with {:ok, v, r} <- read_vector3(r), {:ok, _blend, r} <- PacketReader.read_bit(r) do
      {:ok, {:set_rotation_face_position, v}, r}
    end
  end

  # SetPlatform: UnitId uint32 (NexusForever SetPlatformCommand).
  defp read_model(@set_platform, r) do
    with {:ok, id, r} <- PacketReader.read_uint32(r), do: {:ok, {:set_platform, id}, r}
  end

  # SetMode: Mode uint32 (NexusForever `SetModeCommand`, ModeType).
  defp read_model(@set_mode, r) do
    with {:ok, mode, r} <- PacketReader.read_bits(r, 32), do: {:ok, {:set_mode, mode}, r}
  end

  # SetModeDefault: one bit; the default mode is Walk.
  defp read_model(@set_mode_default, r) do
    with {:ok, _, r} <- PacketReader.read_bits(r, 1), do: {:ok, {:set_mode, 0}, r}
  end

  # SetVelocity: three packed floats (half precision), Blend bit.
  defp read_model(@set_velocity, r) do
    with {:ok, x, r} <- PacketReader.read_bits(r, 16),
         {:ok, y, r} <- PacketReader.read_bits(r, 16),
         {:ok, z, r} <- PacketReader.read_bits(r, 16),
         {:ok, _blend, r} <- PacketReader.read_bit(r) do
      {:ok, {:set_velocity, half_vector([x, y, z])}, r}
    end
  end

  # SetVelocityDefaults: one bit; the default velocity is none.
  defp read_model(@set_velocity_defaults, r) do
    with {:ok, _, r} <- PacketReader.read_bits(r, 1), do: {:ok, {:set_velocity, {0.0, 0.0, 0.0}}, r}
  end

  # SetState: StateFlags uint32.
  defp read_model(@set_state, r) do
    with {:ok, flags, r} <- PacketReader.read_bits(r, 32), do: {:ok, {:set_state, flags}, r}
  end

  # SetStateDefault: one bit; the default state has no flag.
  defp read_model(@set_state_default, r) do
    with {:ok, _, r} <- PacketReader.read_bits(r, 1), do: {:ok, {:set_state, 0}, r}
  end

  # Fixed-size models: {id, bits}
  defp read_model(@set_time, r), do: skip(@set_time, r, 32)
  defp read_model(@set_move, r), do: skip(@set_move, r, 48 + 1)
  defp read_model(@set_scale, r), do: skip(@set_scale, r, 16 + 1)

  defp read_model(id, r)
       when id in [
              @set_move_defaults,
              @set_rotation_defaults
            ],
       do: skip(id, r, 1)

  # Keyframe models: count(10), times[count](32), values[count], type(2), offset(32), blend(1)
  # Of the position keys the last one is kept: where the move ends.
  defp read_model(@set_position_keys, r) do
    with {:ok, count, r} <- PacketReader.read_bits(r, 10),
         {:ok, last_key} <- skip_bits(r, count * 32 + max(count - 1, 0) * 96),
         {:ok, r} <- skip_bits(r, count * (32 + 96) + 2 + 32 + 1) do
      {:ok, {:set_position_keys, if(count > 0, do: key_place(last_key))}, r}
    end
  end

  defp read_model(@set_rotation_keys, r), do: skip_keys(@set_rotation_keys, r, 96)

  defp read_model(id, r) when id in [@set_velocity_keys, @set_move_keys], do: skip_keys(id, r, 48)

  # SetStateKeys, SetModeKeys: count(8), times[count](32), values[count](32), offset(32)
  defp read_model(id, r) when id in [@set_state_keys, @set_mode_keys],
    do: skip_list(id, r, 8, 64, 32)

  # SetScaleKeys: count(8), times[count](32), scales[count](16), type(2), offset(32), blend(1)
  defp read_model(@set_scale_keys, r), do: skip_list(@set_scale_keys, r, 8, 48, 2 + 32 + 1)

  # SetPositionPath, as ServerEntityCommand writes it: count(10), points[count](96),
  # speed(16), type(2), mode(4), offset(32), blend(1)
  defp read_model(@set_position_path, r),
    do: skip_list(@set_position_path, r, 10, 96, 16 + 2 + 4 + 32 + 1)

  # SetPositionSpline, as ServerEntityCommand writes it: spline id(32), speed(32),
  # position(32), offset(48), mode(4), time offset(32), three bits
  defp read_model(@set_position_spline, r),
    do: skip(@set_position_spline, r, 32 + 32 + 32 + 48 + 4 + 32 + 3)

  # SetPositionMultiSpline: count(10), spline ids[count](32), speed(16), position(32),
  # takeoff and landing heights(64), offset(48), mode(4), time offset(32), flags(32), two bits
  defp read_model(@set_position_multi_spline, r),
    do: skip_list(@set_position_multi_spline, r, 10, 32, 16 + 32 + 64 + 48 + 4 + 32 + 32 + 2)

  # SetPositionProjectile: end and start points(192), flight time(32), gravity(32),
  # time offset(32), blend(1)
  defp read_model(@set_position_projectile, r),
    do: skip(@set_position_projectile, r, 192 + 32 + 32 + 32 + 1)

  # SetRotationSpline: spline id(32), speed(16), position(32), mode(4), time offset(32), two bits
  defp read_model(@set_rotation_spline, r),
    do: skip(@set_rotation_spline, r, 32 + 16 + 32 + 4 + 32 + 2)

  # SetRotationMultiSpline: count(10), spline ids[count](32), speed(16), position(32),
  # takeoff and landing heights(64), mode(4), time offset(32), flags(32), blend(1)
  defp read_model(@set_rotation_multi_spline, r),
    do: skip_list(@set_rotation_multi_spline, r, 10, 32, 16 + 32 + 64 + 4 + 32 + 32 + 1)

  # SetRotationSpin: rotation(96), duration(32), turn rate(16), time offset(32), blend(1)
  defp read_model(@set_rotation_spin, r),
    do: skip(@set_rotation_spin, r, 96 + 32 + 16 + 32 + 1)

  # Kinds 30 and 31 do not exist in the client's reader.
  defp read_model(_id, _r), do: {:error, :unsupported_command}

  # nil when a component is no number: the command is whole all the same, and is relayed.
  defp key_place(r) do
    case read_vector3(r) do
      {:ok, place, _} -> place
      _ -> nil
    end
  end

  # nil when a component is no number (an infinity or NaN).
  defp half_vector(halves) do
    halves
    |> Enum.map(fn bits ->
      case <<bits::16>> do
        <<value::float-16>> -> value
        _ -> nil
      end
    end)
    |> then(&if(nil in &1, do: nil, else: List.to_tuple(&1)))
  end

  defp skip_keys(id, r, value_bits), do: skip_list(id, r, 10, 32 + value_bits, 2 + 32 + 1)

  # A command with a counted list: the count, then `element_bits` per element, then a fixed tail.
  defp skip_list(id, r, count_bits, element_bits, tail_bits) do
    with {:ok, count, r} <- PacketReader.read_bits(r, count_bits),
         {:ok, r} <- skip_bits(r, count * element_bits + tail_bits) do
      {:ok, {:other, id}, r}
    end
  end

  defp skip(id, r, bits) do
    with {:ok, r} <- skip_bits(r, bits), do: {:ok, {:other, id}, r}
  end

  defp skip_bits(r, 0), do: {:ok, r}

  defp skip_bits(r, bits) do
    chunk = min(bits, 32)

    with {:ok, _, r} <- PacketReader.read_bits(r, chunk), do: skip_bits(r, bits - chunk)
  end

  defp read_vector3(r) do
    with {:ok, x, r} <- PacketReader.read_float32(r),
         {:ok, y, r} <- PacketReader.read_float32(r),
         {:ok, z, r} <- PacketReader.read_float32(r) do
      {:ok, {x, y, z}, r}
    end
  end
end
