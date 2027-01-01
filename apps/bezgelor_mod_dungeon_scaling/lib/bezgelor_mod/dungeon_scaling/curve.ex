defmodule BezgelorMod.DungeonScaling.Curve do
  @moduledoc """
  A curve from group size to a multiplier, written `"1:0.25,2:0.5,5:1.0"`. A size takes its own value, else the
  value of the next smaller listed size, else (below the smallest) the smallest's. Entries that are not a size
  of 1 or more with a number above 0 are left out; a curve with none is 1.0 everywhere.
  """

  @type t :: [{pos_integer(), float()}]

  @spec parse(String.t()) :: t()
  def parse(text) when is_binary(text) do
    for entry <- String.split(text, ","),
        [size, value] <- [String.split(entry, ":")],
        {size, ""} <- [Integer.parse(String.trim(size))],
        {value, ""} <- [Float.parse(String.trim(value))],
        size >= 1 and value > 0,
        do: {size, value}
  end

  def parse(_), do: []

  @spec value(t(), pos_integer()) :: float()
  def value([], _size), do: 1.0

  def value(curve, size) do
    sorted = Enum.sort(curve)

    case Enum.filter(sorted, fn {n, _} -> n <= size end) do
      [] -> sorted |> hd() |> elem(1)
      below -> below |> List.last() |> elem(1)
    end
  end
end
