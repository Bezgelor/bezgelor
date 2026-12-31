defmodule Bezgelor.Runs.FeedSchema do
  @moduledoc """
  Checks an event against the protocol's schema of an event (`run-feed-v1.schema.json`, a copy of
  `protocol/schema.json` there). It knows the words that schema uses and raises on any other, so a
  newer copy cannot pass unchecked.
  """

  @schema Path.join(__DIR__, "run-feed-v1.schema.json")
  @external_resource @schema
  @doc_ @schema |> File.read!() |> Jason.decode!()

  @known ~w($schema title description type required properties allOf if then $ref $defs const enum pattern minLength
            maxLength minimum maximum items minItems maxItems uniqueItems minProperties maxProperties propertyNames
            additionalProperties dependentRequired)

  @doc "The complaints about one event, given as JSON or as a map with string keys; [] when it is good."
  def complaints(json) when is_binary(json), do: json |> Jason.decode!() |> complaints()
  def complaints(event), do: check(@doc_, event, "event")

  defp check(schema, value, at) do
    with [_ | _] = unknown <- Map.keys(schema) -- @known,
         do: raise("this check does not know #{inspect(unknown)}")

    Enum.flat_map(schema, &rule(&1, schema, value, at))
  end

  defp rule({"$ref", "#/$defs/" <> name}, _, v, at), do: check(@doc_["$defs"][name], v, at)
  defp rule({"allOf", all}, _, v, at), do: Enum.flat_map(all, &check(&1, v, at))

  defp rule({"if", condition}, %{"then" => then}, v, at),
    do: if(check(condition, v, at) == [], do: check(then, v, at), else: [])

  defp rule({"type", type}, _, v, at), do: no(type?(type, v), at, "is no #{type}: #{inspect(v)}")
  defp rule({"const", c}, _, v, at), do: no(v === c, at, "is not #{inspect(c)}")

  defp rule({"enum", all}, _, v, at),
    do: no(v in all, at, "is none of #{inspect(all)}: #{inspect(v)}")

  defp rule({"required", keys}, _, v, at) when is_map(v),
    do: for(k <- keys, not is_map_key(v, k), do: "#{at} has no #{k}")

  defp rule({"properties", p}, _, v, at) when is_map(v),
    do: for({k, s} <- p, is_map_key(v, k), c <- check(s, v[k], "#{at}.#{k}"), do: c)

  defp rule({"additionalProperties", s}, _, v, at) when is_map(v) and is_map(s),
    do: for({k, x} <- v, c <- check(s, x, "#{at}.#{k}"), do: c)

  defp rule({"propertyNames", s}, _, v, at) when is_map(v),
    do: for({k, _} <- v, c <- check(s, k, "#{at} key"), do: c)

  defp rule({"minProperties", n}, _, v, at) when is_map(v),
    do: no(map_size(v) >= n, at, "is too small")

  defp rule({"maxProperties", n}, _, v, at) when is_map(v),
    do: no(map_size(v) <= n, at, "is too big")

  defp rule({"dependentRequired", d}, _, v, at) when is_map(v),
    do:
      for(
        {k, needs} <- d,
        is_map_key(v, k),
        n <- needs,
        not is_map_key(v, n),
        do: "#{at} has #{k} but no #{n}"
      )

  defp rule({"pattern", p}, _, v, at) when is_binary(v),
    do: no(Regex.match?(pattern(p), v), at, "does not match #{p}: #{v}")

  defp rule({"minLength", n}, _, v, at) when is_binary(v),
    do: no(String.length(v) >= n, at, "is too short")

  defp rule({"maxLength", n}, _, v, at) when is_binary(v),
    do: no(String.length(v) <= n, at, "is too long")

  defp rule({"minimum", n}, _, v, at) when is_number(v), do: no(v >= n, at, "is below #{n}")
  defp rule({"maximum", n}, _, v, at) when is_number(v), do: no(v <= n, at, "is above #{n}")

  defp rule({"items", s}, _, v, at) when is_list(v),
    do: Enum.flat_map(v, &check(s, &1, "#{at}[]"))

  defp rule({"minItems", n}, _, v, at) when is_list(v), do: no(length(v) >= n, at, "has too few")
  defp rule({"maxItems", n}, _, v, at) when is_list(v), do: no(length(v) <= n, at, "has too many")

  defp rule({"uniqueItems", true}, _, v, at) when is_list(v),
    do: no(v == Enum.uniq(v), at, "says something twice")

  defp rule(_, _, _, _), do: []

  # (JSON Schema writes a character as \\u0000)
  defp pattern(p),
    do: ~r/\\u([0-9a-f]{4})/ |> Regex.replace(p, "\\\\x{\\1}") |> Regex.compile!("u")

  defp no(true, _at, _what), do: []
  defp no(false, at, what), do: ["#{at} #{what}"]

  defp type?("object", v), do: is_map(v)
  defp type?("array", v), do: is_list(v)
  defp type?("string", v), do: is_binary(v)
  defp type?("integer", v), do: is_integer(v)
  defp type?("boolean", v), do: is_boolean(v)
end
