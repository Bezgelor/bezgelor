defmodule BezgelorCore.LogFormatter.JSON do
  @moduledoc """
  One JSON object per log line, for production log shipping (foundation F9).

      {"time":"2026-10-11T07:04:44.767123Z","level":"info","message":"[Mail] ...",
       "feature":"Mail","zone_id":3,"instance_id":1,"character_id":42,
       "module":"BezgelorWorld.Mail","function":"send/3","pid":"#PID<0.123.0>"}

  Fields: `time` (ISO 8601, UTC, microseconds), `level`, `message`, `feature`
  (the leading `[Feature]` tag of the message, when it has one) and every
  metadata key the line carries (`account`, `char`, `character_id`, `conn_id`,
  `zone_id`, `instance_id`, `service`, `script`, ...). Values that are not
  JSON types (pids, tuples, structs) are inspected.

  Enable it with the `LOG_FORMAT=json` environment variable (`config/runtime.exs`)
  or by hand:

      config :logger, :default_formatter,
        format: {BezgelorCore.LogFormatter.JSON, :format},
        metadata: :all

  `metadata: :all` is needed: the formatter only sees the keys the logger
  hands it. The formatter never raises; a line it cannot encode is written as
  a plain JSON error object carrying the inspected message.
  """

  # Metadata keys the logger adds to every line that say nothing useful, and the request the web
  # server adds to the line of a crash: the code of a mailed link can stand in its path.
  @skip [:gl, :domain, :report_cb, :error_logger, :time, :file, :line, :conn]

  @doc "Logger formatter callback (`{module, :format}`)."
  @spec format(atom(), IO.chardata(), tuple(), keyword()) :: iodata()
  def format(level, message, timestamp, metadata) do
    message = IO.chardata_to_string(message)

    %{time: time(metadata[:time], timestamp), level: level, message: message}
    |> put_feature(message)
    |> Map.merge(fields(metadata))
    |> Jason.encode_to_iodata!()
    |> then(&[&1, ?\n])
  rescue
    error ->
      [
        Jason.encode_to_iodata!(%{
          level: "error",
          message: "log line could not be formatted: #{Exception.message(error)}",
          raw: inspect(message, limit: 200)
        }),
        ?\n
      ]
  end

  defp put_feature(map, "[" <> rest) do
    case String.split(rest, "]", parts: 2) do
      [tag, _] when byte_size(tag) in 1..32 -> Map.put(map, :feature, tag)
      _ -> map
    end
  end

  defp put_feature(map, _message), do: map

  defp fields(metadata) do
    for {key, value} <- metadata, key not in @skip, into: %{} do
      case {key, value} do
        {:mfa, {mod, fun, arity}} -> {:function, "#{inspect(mod)}.#{fun}/#{arity}"}
        {:pid, pid} -> {:pid, inspect(pid)}
        {key, value} -> {key, json_value(value)}
      end
    end
    |> then(fn fields ->
      case Map.pop(fields, :function) do
        {nil, rest} -> rest
        {function, rest} -> rest |> Map.put(:function, function) |> Map.put_new(:module, module_of(function))
      end
    end)
  end

  defp module_of(function), do: function |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")

  defp json_value(value) when is_binary(value) do
    if String.valid?(value), do: value, else: inspect(value)
  end

  defp json_value(value) when is_number(value) or is_boolean(value) or is_nil(value), do: value
  defp json_value(value) when is_atom(value), do: Atom.to_string(value)
  defp json_value(value), do: inspect(value, limit: 20)

  # The logger's own event time (microseconds since the epoch, UTC) when the
  # metadata has it (`metadata: :all`); else the formatter's local wall-clock
  # timestamp, without a zone marker.
  defp time(micro, _timestamp) when is_integer(micro),
    do: micro |> DateTime.from_unix!(:microsecond) |> DateTime.to_iso8601()

  defp time(_micro, {{year, month, day}, {hour, minute, second, millisecond}}) do
    :io_lib.format("~4..0B-~2..0B-~2..0BT~2..0B:~2..0B:~2..0B.~3..0B", [
      year,
      month,
      day,
      hour,
      minute,
      second,
      millisecond
    ])
    |> IO.iodata_to_binary()
  end
end
