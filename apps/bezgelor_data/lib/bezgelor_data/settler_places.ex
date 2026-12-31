defmodule BezgelorData.SettlerPlaces do
  @moduledoc """
  Where the resources of Settler hubs and projects stand round their depots, where the client names no place: up to six
  places for each resource slot of a depot, each one on ground a player can walk to.

  `priv/data/settler_resource_places.json`, written by `tools/settler_nodes/generate.py` (its header has the rules). A depot
  is known by its Creature2 id and its place.
  """

  @file_name "settler_resource_places.json"
  # A depot is the file's when it stands this near to the file's place (metres).
  @near 1.0

  @type place :: {float(), float(), float()}

  @doc """
  The places of resource slot `slot` (0..2) of the depot `creature_id` at `depot`: a list, empty when there is no ground for
  any, or nil when the file does not have the depot or the slot.
  """
  @spec places(non_neg_integer(), {number(), number(), number()}, 0..2) :: [place()] | nil
  def places(creature_id, depot, slot) do
    Enum.find_value(Map.get(depots(), creature_id, []), fn {at, slots} ->
      if near?(at, depot), do: Map.get(slots, slot)
    end)
  end

  @doc "Every depot of the file: `%{creature_id => [{place, %{slot => [place]}}]}`."
  @spec depots() :: %{non_neg_integer() => [{place(), %{(0..2) => [place()]}}]}
  def depots do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        depots = load()
        :persistent_term.put(__MODULE__, depots)
        depots

      depots ->
        depots
    end
  end

  @doc false
  def parse(%{"depots" => depots}) when is_list(depots) do
    Enum.group_by(depots, & &1["creature_id"], fn %{"depot" => at, "places" => slots} ->
      {place(at),
       Map.new(slots, fn {slot, places} ->
         {String.to_integer(slot), Enum.map(places, &place/1)}
       end)}
    end)
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      parse(json)
    else
      _ -> %{}
    end
  end

  defp place([x, y, z]), do: {x / 1, y / 1, z / 1}

  defp near?({ax, ay, az}, {bx, by, bz}),
    do: abs(ax - bx) <= @near and abs(ay - by) <= @near and abs(az - bz) <= @near
end
