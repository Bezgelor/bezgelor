defmodule BezgelorData.SettlerPlaces do
  @moduledoc """
  Where the resources of Settler hubs and projects stand round their depots, where the client names no place: up to six
  places for each resource slot of a depot, each one on ground a player can walk to. And where they lie in the wide areas the
  client does name for some hubs (WorldLocation2 rows of 61 to 156 m): up to twelve for each resource slot of an area.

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

  @doc """
  The places of resource slot `slot` (0..2) all over the area the client names with WorldLocation2 `location_id`, or nil when
  the file does not have it: the location is an exact place then.
  """
  @spec area(non_neg_integer(), 0..2) :: [place()] | nil
  def area(location_id, slot), do: get_in(areas(), [location_id, slot])

  @doc "Every area of the file: `%{world_location_id => %{slot => [place]}}`."
  @spec areas() :: %{non_neg_integer() => %{(0..2) => [place()]}}
  def areas, do: file().areas

  @doc "Every depot of the file: `%{creature_id => [{place, %{slot => [place]}}]}`."
  @spec depots() :: %{non_neg_integer() => [{place(), %{(0..2) => [place()]}}]}
  def depots, do: file().depots

  defp file do
    case :persistent_term.get(__MODULE__, nil) do
      %{depots: _, areas: _} = file ->
        file

      _ ->
        file = load()
        :persistent_term.put(__MODULE__, file)
        file
    end
  end

  @doc false
  def parse(%{"depots" => depots}) when is_list(depots) do
    Enum.group_by(depots, & &1["creature_id"], fn %{"depot" => at, "places" => slots} ->
      {place(at), slots(slots)}
    end)
  end

  @doc false
  def parse_areas(%{"areas" => areas}) when is_list(areas),
    do: Map.new(areas, fn %{"location" => id, "places" => slots} -> {id, slots(slots)} end)

  def parse_areas(_), do: %{}

  defp slots(slots),
    do:
      Map.new(slots, fn {slot, places} ->
        {String.to_integer(slot), Enum.map(places, &place/1)}
      end)

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      %{depots: parse(json), areas: parse_areas(json)}
    else
      _ -> %{depots: %{}, areas: %{}}
    end
  end

  defp place([x, y, z]), do: {x / 1, y / 1, z / 1}

  defp near?({ax, ay, az}, {bx, by, bz}),
    do: abs(ax - bx) <= @near and abs(ay - by) <= @near and abs(az - bz) <= @near
end
