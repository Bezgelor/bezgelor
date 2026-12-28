defmodule BezgelorProtocol.Customization.Count do
  @moduledoc """
  Counts what the character list would change in stored looks
  (`BezgelorProtocol.Customization.repair_all/1`), without a database and without writing.

  Every look goes through `Customization.changes/2`, the function the character list itself
  asks, so the count is what the list would save. `mix bezgelor.looks.count` runs it on an
  export; the module's input is that export's lines (`parse/1`).
  """

  alias BezgelorProtocol.Customization

  @typedoc "A stored look, as `Customization.repair_all/1` takes it."
  @type look :: %{
          id: integer(),
          race: integer(),
          sex: integer(),
          faction_id: integer() | nil,
          appearance: %{labels: list(), values: list(), visuals: list()}
        }

  @typedoc """
  The count. `looks` read, `no_labels` (never judged), `no_rows` (the client tables have no row
  for the body: left alone), `kept` (judged and unchanged) and `changed`: each look that would be
  saved, with its `Customization.changes/2`. `bodies`: looks read, by race, sex and faction.
  """
  @type count :: %{
          looks: non_neg_integer(),
          no_labels: non_neg_integer(),
          no_rows: non_neg_integer(),
          kept: non_neg_integer(),
          bodies: %{{integer(), integer(), integer() | nil} => pos_integer()},
          changed: [{look(), Customization.changes()}]
        }

  # The body's ItemSlots (ItemSlot table).
  @slots %{
    24 => "skin",
    25 => "face",
    26 => "eyes",
    27 => "ears",
    28 => "hair",
    29 => "tattoo",
    30 => "tail",
    31 => "hands",
    39 => "facial hair",
    70 => "body type"
  }

  @races %{
    1 => "Human",
    3 => "Granok",
    4 => "Aurin",
    5 => "Draken",
    12 => "Mechari",
    13 => "Chua",
    16 => "Mordesh"
  }

  @doc """
  The looks of an export: one JSON object per line with `character_id`, `race`, `sex`,
  `faction_id`, `labels`, `values` and `visuals`. Blank lines are skipped; anything else
  raises with its line number, so a cut or foreign file is never counted as if it were whole.
  """
  @spec parse(Enumerable.t()) :: [look()]
  def parse(lines) do
    lines
    |> Stream.with_index(1)
    |> Stream.reject(fn {line, _number} -> String.trim(line) == "" end)
    |> Enum.map(fn {line, number} -> parse_line(line, number) end)
  end

  defp parse_line(line, number) do
    with {:ok, %{"character_id" => id, "race" => race, "sex" => sex} = row}
         when is_integer(id) and is_integer(race) and is_integer(sex) <- Jason.decode(line),
         {:ok, faction} <- Map.fetch(row, "faction_id"),
         {:ok, labels} <- list(row, "labels"),
         {:ok, values} <- list(row, "values"),
         {:ok, visuals} <- list(row, "visuals") do
      %{
        id: id,
        race: race,
        sex: sex,
        faction_id: faction,
        appearance: %{labels: labels, values: values, visuals: visuals}
      }
    else
      _ -> raise ArgumentError, "line #{number} is not a stored look"
    end
  end

  # The columns may be NULL; the character list does not judge such a look either.
  defp list(row, key) do
    case Map.fetch(row, key) do
      {:ok, nil} -> {:ok, []}
      {:ok, list} when is_list(list) -> {:ok, list}
      _ -> :error
    end
  end

  @doc "Counts what the character list would change in `looks`."
  @spec count([look()]) :: count()
  def count(looks) do
    empty = %{looks: 0, no_labels: 0, no_rows: 0, kept: 0, bodies: %{}, changed: []}

    {count, _indexes} =
      Enum.reduce(looks, {empty, %{}}, fn look, {count, indexes} ->
        body = body(look)
        count = %{count | looks: count.looks + 1, bodies: bump(count.bodies, body)}

        if judged?(look) do
          index = Map.get_lazy(indexes, body, fn -> index(body) end)
          {add(count, look, index), Map.put(indexes, body, index)}
        else
          {%{count | no_labels: count.no_labels + 1}, indexes}
        end
      end)

    %{count | changed: Enum.reverse(count.changed)}
  end

  # As `Customization.repair_all/1` picks the looks it judges.
  defp judged?(%{faction_id: faction, appearance: %{labels: [_ | _]}}), do: is_integer(faction)
  defp judged?(_look), do: false

  defp index({race, sex, faction}), do: Customization.index(race, sex, faction)

  defp add(count, look, index) do
    if Customization.pickable(index) == %{} do
      %{count | no_rows: count.no_rows + 1}
    else
      case Customization.changes(look.appearance, index) do
        :keep -> %{count | kept: count.kept + 1}
        changes -> %{count | changed: [{look, changes} | count.changed]}
      end
    end
  end

  defp body(look), do: {look.race, look.sex, look.faction_id}

  defp bump(map, key), do: Map.update(map, key, 1, &(&1 + 1))

  @doc """
  The report of a count: totals, then by body, by slot and by value, then every look that
  would change with its old and new values.
  """
  @spec render(count()) :: String.t()
  def render(count) do
    changes = Enum.map(count.changed, &elem(&1, 1))

    [
      "Stored looks read: #{count.looks}",
      "  would change: #{length(changes)}",
      "    with a value replaced: #{Enum.count(changes, &(&1.fixes != []))}",
      "    drawn otherwise, values kept: #{Enum.count(changes, &(&1.fixes == []))}",
      "    with a slot that is drawn now and would be empty: " <>
        "#{Enum.count(changes, &loses_slot?/1)}",
      "  would stay: #{count.kept}",
      "  no labels stored, never judged: #{count.no_labels}",
      "  body without rows in the client tables, left alone: #{count.no_rows}",
      "",
      "By race, sex and faction (would change / read):",
      by_body(count),
      "",
      "By slot (looks; other display / filled / emptied):",
      by_slot(changes),
      "",
      "By value replaced (label: stored -> kept, looks):",
      by_value(changes),
      "",
      "Every look that would change:",
      Enum.map(count.changed, &line/1)
    ]
    |> List.flatten()
    |> Enum.join("\n")
  end

  defp loses_slot?(%{redrawn: redrawn}), do: Enum.any?(redrawn, &(kind(&1) == :emptied))

  defp by_body(count) do
    changed = Enum.frequencies_by(count.changed, fn {look, _} -> body(look) end)

    for {body, read} <- Enum.sort(count.bodies),
        do: "  #{body_name(body)}: #{Map.get(changed, body, 0)} / #{read}"
  end

  defp by_slot(changes) do
    kinds = for %{redrawn: redrawn} <- changes, {slot, _, _} = r <- redrawn, do: {slot, kind(r)}
    counted = Enum.frequencies(kinds)

    for slot <- kinds |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort() do
      [other, filled, emptied] =
        for kind <- [:other, :filled, :emptied], do: Map.get(counted, {slot, kind}, 0)

      "  #{slot_name(slot)}: #{other + filled + emptied} (#{other} / #{filled} / #{emptied})"
    end
    |> or_none()
  end

  defp kind({_slot, nil, _drawn}), do: :filled
  defp kind({_slot, _stored, nil}), do: :emptied
  defp kind({_slot, _stored, _drawn}), do: :other

  defp by_value(changes) do
    counted = Enum.frequencies(for %{fixes: fixes} <- changes, fix <- fixes, do: fix)

    for(
      {{label, sent, kept}, n} <- Enum.sort(counted),
      do: "  #{label}: #{sent} -> #{kept}, #{n}"
    )
    |> or_none()
  end

  defp or_none([]), do: ["  none"]
  defp or_none(lines), do: lines

  defp line({look, %{fixes: fixes, redrawn: redrawn}}) do
    values = for {label, sent, kept} <- fixes, do: "label #{label}: #{sent} -> #{kept}"

    slots =
      for {slot, stored, drawn} <- redrawn,
          do: "#{slot_name(slot)}: #{stored || "none"} -> #{drawn || "none"}"

    "  #{look.id} #{body_name(body(look))}: #{Enum.join(values ++ slots, "; ")}"
  end

  defp slot_name(slot) do
    case @slots do
      %{^slot => name} -> "#{name} (#{slot})"
      _ -> "slot #{inspect(slot)}"
    end
  end

  defp body_name({race, sex, faction}) do
    sex = %{0 => "male", 1 => "female"}[sex] || "sex #{sex}"
    faction = %{166 => "Dominion", 167 => "Exile"}[faction] || "faction #{inspect(faction)}"
    "#{@races[race] || "race #{race}"} #{sex} #{faction}"
  end
end
