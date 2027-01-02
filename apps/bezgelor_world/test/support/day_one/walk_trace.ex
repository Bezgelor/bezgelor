defmodule BezgelorWorld.DayOne.WalkTrace do
  @moduledoc """
  Optional geometry-only JSONL for Day One. Each bot buffers one leg and writes
  it in one request to the shared file process, even with parallel lanes.
  The trace describes sent steps. It does not assert server acceptance.
  """

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientEntityCommand
  alias BezgelorWorld.DayOne.Wire

  defstruct [:io, :zone, :reason, positions: []]

  @interruptions [
    :server_change_world,
    :server_loading_screen,
    :server_movement_control,
    :server_movement_control_remove,
    :server_resurrection_show
  ]

  def with_output(nil, fun), do: fun.(nil)

  def with_output(path, fun) do
    File.open!(path, [:write, :exclusive], fn io -> fun.(%__MODULE__{io: io}) end)
  end

  def start(nil, _, _), do: nil

  def start(%{zone: nil} = trace, zone, from) do
    # A previous target in the bot can still be double precision. Round the
    # starting point through the same float32 encoder as its first step.
    sent(%{trace | zone: zone}, Wire.move(0, from))
  end

  def sent(nil, _), do: nil

  def sent(trace, payload) do
    case ClientEntityCommand.read(payload) do
      {:ok, %{complete: true, commands: [{:set_position, point}]}} ->
        %{trace | positions: [point | trace.positions]}

      {:ok, %{complete: true, commands: [{:set_position, point}, {:set_rotation, _}]}} ->
        %{trace | positions: [point | trace.positions]}

      _ ->
        %{trace | reason: :invalid_movement}
    end
  end

  # Include packets received while waiting to pay for a step.
  def observe(nil, _, _), do: nil
  def observe(%{zone: nil} = trace, _, _), do: trace

  def observe(trace, packets, guid) do
    reason =
      Enum.find_value(packets, fn
        {op, _} when op in @interruptions ->
          op

        {:server_entity_command, <<^guid::little-32, _time::little-32, data::binary>>} ->
          if forced_motion?(data), do: :server_entity_command

        _ ->
          nil
      end)

    %{trace | reason: trace.reason || reason}
  end

  # A blink can move the player without taking control. The command models
  # match ClientEntityCommand after the server's two flags and 5-bit count.
  defp forced_motion?(data) do
    with {:ok, _flags, r} <- PacketReader.read_bits(PacketReader.new(data), 2),
         {:ok, count, r} <- PacketReader.read_bits(r, 5),
         {:ok, bytes, r} <- PacketReader.read_bytes(r, byte_size(data) - 1),
         {:ok, last, _} <- PacketReader.read_bit(r),
         {:ok, %{complete: true, commands: commands}} <-
           ClientEntityCommand.read(<<0::32, count::little-32, bytes::binary, last>>) do
      Enum.any?(commands, fn
        {:set_position, _} -> true
        {:set_platform, _} -> true
        # Position keys, paths, splines, projectiles, velocity and move commands.
        {:set_position_keys, _} -> true
        {:other, id} -> id in 3..9 or id in 11..12
        _ -> false
      end)
    else
      _ -> true
    end
  end

  def finish(trace, reason \\ nil)
  def finish(nil, _), do: nil
  def finish(%{zone: nil} = trace, _), do: trace

  def finish(%{zone: {world, instance}} = trace, reason) do
    header = %{world_id: world, instance_id: instance, build: 16042}
    reason = trace.reason || reason || if(match?([_], trace.positions), do: :missing_step)

    cond do
      reason ->
        write(trace.io, Map.merge(header, %{mode: "unknown", reason: Atom.to_string(reason)}))

      # Turns in place carry a SetPosition too.
      Enum.all?(trace.positions, &(&1 == hd(trace.positions))) ->
        :ok

      true ->
        points = trace.positions |> Enum.reverse() |> Enum.map(&Tuple.to_list/1)
        write(trace.io, Map.merge(header, %{mode: "walk", positions: points}))
    end

    %__MODULE__{io: trace.io}
  end

  defp write(io, row), do: :ok = IO.binwrite(io, [JSON.encode!(row), "\n"])
end
