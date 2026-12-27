defmodule BezgelorData.SingleUnits do
  @moduledoc """
  The rares and quest bosses of which one stands at a time, from `priv/data/single_units.json`
  (`BezgelorWorld.Zone.SingleUnits` applies them). Read once.

  An entry is one unit: its world, its creature, `near` (nil: every place the spawn data has for the
  creature in that world; else points, each standing for the place closest to it), `out_of_reach`
  (the places no player can get to) and `respawn_time_ms` (nil: its rank's time).
  """

  @file_name "single_units.json"

  @type point :: {float(), float(), float()}
  @type entry :: %{
          world_id: pos_integer(),
          creature_id: pos_integer(),
          name: String.t(),
          near: [point()] | nil,
          out_of_reach: [point()],
          respawn_time_ms: pos_integer() | nil
        }

  @doc "The entries of a world."
  @spec for_world(non_neg_integer() | nil) :: [entry()]
  def for_world(world_id), do: Map.get(all(), world_id, [])

  @doc "Every entry, by world."
  @spec all() :: %{non_neg_integer() => [entry()]}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        all = load()
        :persistent_term.put({__MODULE__, :all}, all)
        all

      all ->
        all
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"units" => units}} <- Jason.decode(body) do
      units |> Enum.map(&entry/1) |> Enum.group_by(& &1.world_id)
    else
      _ -> %{}
    end
  end

  defp entry(u) do
    %{
      world_id: u["world_id"],
      creature_id: u["creature_id"],
      name: u["name"],
      near: u["near"] && points(u["near"]),
      out_of_reach: points(u["out_of_reach"] || []),
      respawn_time_ms: u["respawn_time_ms"]
    }
  end

  defp points(list), do: for([x, y, z] <- list, do: {x / 1, y / 1, z / 1})
end
