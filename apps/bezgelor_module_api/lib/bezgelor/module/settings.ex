defmodule Bezgelor.Module.Settings do
  @moduledoc """
  Validates and completes a module's settings against the schema its `settings/0` declares:

      realm_rate: [type: :float, default: 1.0, min: 1.0, max: 10.0, doc: "XP multiplier for everyone"]

  Types are `:float` (integers are accepted), `:integer`, `:boolean` and `:string`.
  """

  @doc "Check one value against its spec: `{:ok, value}` or `{:error, reason}`."
  @spec cast(keyword(), term()) :: {:ok, term()} | {:error, String.t()}
  def cast(spec, value) do
    with {:ok, value} <- cast_type(Keyword.fetch!(spec, :type), value),
         :ok <- within(value, spec) do
      {:ok, value}
    end
  end

  @doc "The defaults of a schema: `%{key => default}`."
  @spec defaults([{atom(), keyword()}]) :: map()
  def defaults(schema),
    do: Map.new(schema, fn {key, spec} -> {key, Keyword.get(spec, :default)} end)

  @doc """
  The effective settings: defaults, overlaid with the stored values (string keys, as stored) that are known
  and valid. A stored value that no longer fits the schema is ignored, so a changed bound never breaks a boot.
  """
  @spec resolve([{atom(), keyword()}], %{String.t() => term()}) :: map()
  def resolve(schema, stored) do
    Enum.reduce(schema, defaults(schema), fn {key, spec}, acc ->
      with {:ok, raw} <- Map.fetch(stored, Atom.to_string(key)),
           {:ok, value} <- cast(spec, raw) do
        Map.put(acc, key, value)
      else
        _ -> acc
      end
    end)
  end

  defp cast_type(:float, v) when is_number(v), do: {:ok, v * 1.0}
  defp cast_type(:integer, v) when is_integer(v), do: {:ok, v}
  defp cast_type(:boolean, v) when is_boolean(v), do: {:ok, v}
  defp cast_type(:string, v) when is_binary(v), do: {:ok, v}
  defp cast_type(type, v), do: {:error, "expected #{type}, got #{inspect(v)}"}

  defp within(value, spec) when is_number(value) do
    min = Keyword.get(spec, :min)
    max = Keyword.get(spec, :max)

    cond do
      min && value < min -> {:error, "must be at least #{min}"}
      max && value > max -> {:error, "must be at most #{max}"}
      true -> :ok
    end
  end

  defp within(_value, _spec), do: :ok
end
