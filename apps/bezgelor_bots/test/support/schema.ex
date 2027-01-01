defmodule BezgelorBots.Test.Schema do
  @moduledoc """
  Holds messages against the published schema of Bot Link (`tools/botlink/schema/botlink.v1.json`): every message a
  test's program hears goes through `server!/1` (`BezgelorBots.Test.Program`).

  It is stricter than the schema is for programs, which must pass over what they do not know: here a field, a
  percept or a reason the schema does not name is a fault, so that the schema is never behind the server.
  """

  @file_path Path.expand("../../../../tools/botlink/schema/botlink.v1.json", __DIR__)
  @external_resource @file_path
  @schema @file_path |> File.read!() |> Jason.decode!()
  @defs @schema["$defs"]

  @notes ~w($schema $id $defs title description examples)
  @words ~w($ref anyOf not const enum type required properties additionalProperties prefixItems items minItems
            maxItems minLength maxLength pattern minimum maximum exclusiveMinimum exclusiveMaximum)

  def schema, do: @schema
  def defs, do: @defs

  @doc "The words of JSON Schema this module reads."
  def words, do: @notes ++ @words

  @doc "The message, when it is one the schema says the server sends; raises with the faults else."
  def server!(message) do
    case faults(message, "server") do
      [] ->
        message

      faults ->
        raise "a message does not fit tools/botlink/schema/botlink.v1.json: " <>
                "#{Enum.join(faults, "; ")} in #{inspect(message, limit: 80)}"
    end
  end

  @doc "What is wrong with a message from `program` or `server`, in words."
  def faults(%{"op" => op} = message, who) when is_binary(op) do
    case @defs["#{who}_#{op}"] do
      nil -> ["the #{who} sends no #{op}"]
      schema -> for {at, what, _other} <- check(message, schema, "message"), do: "#{at} #{what}"
    end
  end

  def faults(_message, _who), do: ["message is no object with an op"]

  @doc "The faults of a value: `{where, what, whether another alternative was meant}`."
  def check(value, schema, at),
    do: Enum.flat_map(schema, fn {word, want} -> word(word, value, want, schema, at) end)

  defp word("$ref", _value, "#/$defs/see_unknown", _schema, at),
    do: [{at, "is a percept the schema does not name", true}]

  defp word("$ref", value, "#/$defs/" <> name, _schema, at),
    do: check(value, Map.fetch!(@defs, name), at)

  # The faults of the alternative that is meant: the one whose constants (its `op`, its kind) fit.
  defp word("anyOf", value, choices, _schema, at) do
    tried = Enum.map(choices, &check(value, &1, at))
    meant = Enum.reject(tried, fn faults -> Enum.any?(faults, &elem(&1, 2)) end)

    cond do
      [] in tried -> []
      meant != [] -> Enum.min_by(meant, &length/1)
      true -> [{at, "is none of what it may be: #{inspect(value, limit: 10)}", true}]
    end
  end

  defp word("not", value, schema, _, at),
    do: if(check(value, schema, at) == [], do: [{at, "is not allowed here", true}], else: [])

  defp word("const", value, want, _, at),
    do: fault(value === want, at, "is not #{inspect(want)}", true)

  defp word("enum", value, want, _, at),
    do: fault(value in want, at, "is none of #{inspect(want)}: #{inspect(value)}")

  defp word("type", value, want, _, at),
    do:
      fault(
        Enum.any?(List.wrap(want), &type?(&1, value)),
        at,
        "is not #{inspect(want)}: #{inspect(value)}"
      )

  # Only a list of today's words for a program; here the whole list.
  defp word("examples", value, known, _, at) when is_binary(value),
    do: fault(value in known, at, "is a word the schema does not name: #{value}")

  defp word("required", %{} = value, keys, _, at),
    do: for(key <- keys, not is_map_key(value, key), do: {"#{at}.#{key}", "is missing", false})

  defp word("properties", %{} = value, known, schema, at) do
    Enum.flat_map(value, fn {key, inner} ->
      case known do
        %{^key => schema} -> check(inner, schema, "#{at}.#{key}")
        _ -> more(inner, schema["additionalProperties"], "#{at}.#{key}")
      end
    end)
  end

  defp word("additionalProperties", %{} = value, more, schema, at)
       when not is_map_key(schema, "properties"),
       do: Enum.flat_map(value, fn {key, inner} -> more(inner, more, "#{at}.#{key}") end)

  defp word("prefixItems", value, each, _, at) when is_list(value) do
    for {{inner, schema}, i} <- value |> Enum.zip(each) |> Enum.with_index(),
        fault <- check(inner, schema, "#{at}[#{i}]"),
        do: fault
  end

  defp word("items", value, schema, _, at) when is_list(value),
    do:
      for(
        {inner, i} <- Enum.with_index(value),
        fault <- check(inner, schema, "#{at}[#{i}]"),
        do: fault
      )

  defp word("minItems", value, n, _, at) when is_list(value),
    do: fault(length(value) >= n, at, "has fewer than #{n} entries")

  defp word("maxItems", value, n, _, at) when is_list(value),
    do: fault(length(value) <= n, at, "has more than #{n} entries")

  defp word("minLength", value, n, _, at) when is_binary(value),
    do: fault(String.length(value) >= n, at, "is shorter than #{n}")

  defp word("maxLength", value, n, _, at) when is_binary(value),
    do: fault(String.length(value) <= n, at, "is longer than #{n}")

  defp word("pattern", value, form, _, at) when is_binary(value),
    do: fault(Regex.match?(Regex.compile!(form), value), at, "does not fit #{form}")

  defp word("minimum", value, n, _, at) when is_number(value),
    do: fault(value >= n, at, "is less than #{n}")

  defp word("maximum", value, n, _, at) when is_number(value),
    do: fault(value <= n, at, "is more than #{n}")

  defp word("exclusiveMinimum", value, n, _, at) when is_number(value),
    do: fault(value > n, at, "is not more than #{n}")

  defp word("exclusiveMaximum", value, n, _, at) when is_number(value),
    do: fault(value < n, at, "is not less than #{n}")

  # A note, or a word about another type than the value's.
  defp word(_word, _value, _want, _schema, _at), do: []

  defp more(inner, schema, at) when is_map(schema), do: check(inner, schema, at)
  defp more(_inner, _schema, at), do: [{at, "is a field the schema does not name", false}]

  defp fault(fits?, at, what, other \\ false), do: if(fits?, do: [], else: [{at, what, other}])

  defp type?("object", value), do: is_map(value)
  defp type?("array", value), do: is_list(value)
  defp type?("string", value), do: is_binary(value)
  defp type?("boolean", value), do: is_boolean(value)
  defp type?("null", value), do: value == nil
  defp type?("number", value), do: is_number(value)

  defp type?("integer", value),
    do: is_integer(value) or (is_float(value) and value == trunc(value))
end
