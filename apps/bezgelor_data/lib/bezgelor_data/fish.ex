defmodule BezgelorData.Fish do
  @moduledoc """
  The placed swimmers that cannot walk: none of their models has an animation for a walk or a run, each has one for
  swimming. Creature2 ids, from `priv/data/fish.json` (written by `tools/idle_wander/fish.py`). Read once.
  """

  @file_name "fish.json"

  @doc "Is the Creature2 id a fish?"
  @spec fish?(non_neg_integer() | nil) :: boolean()
  def fish?(creature_id), do: MapSet.member?(all(), creature_id)

  @doc """
  The height of the open sea. The client draws it there on its own, in every cell of a map that does not turn it off, so the map
  files' water (`BezgelorData.Water`) does not have it.
  """
  @spec sea_level() :: float()
  def sea_level, do: -1000.0

  @doc "Every listed Creature2 id."
  @spec all() :: MapSet.t(non_neg_integer())
  def all do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        ids = load()
        :persistent_term.put(__MODULE__, ids)
        ids

      ids ->
        ids
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"creatures" => ids}} when is_list(ids) <- Jason.decode(body) do
      MapSet.new(ids)
    else
      _ -> MapSet.new()
    end
  end
end
