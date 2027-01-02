defmodule BezgelorData.NodeHealthSteps do
  @moduledoc """
  The health steps of mining and relic nodes and of the Osun Ore Deposit, per Creature2 id, from
  `priv/data/harvest_node_health_steps.json`.

  Retail spawned each ore and relic node with a health that is a whole multiple of a step
  of its own: 2, 3 or 4 steps for an ore node, 2 to 5 for a relic node, about equally
  often (NexusForever's captured spawns: an Iron Node 1,540, 2,310 or 3,080, a step of 770;
  a Standard Relic Node 1,232 to 3,080, a step of 616). Their harvesting data are the same;
  the chunks (`BezgelorWorld.Harvest.Yields`) and the stone a dug-in node starts with
  (`BezgelorData.BurrowedNodes.start_stage/2`) follow the steps. The step is the greatest common divisor of a node's captured
  health values (derived). `multiple/2` says how many steps a node has.

  The Osun Ore Deposits (30872) of quest 6733 are no gathering nodes, but were spawned the same way: with 5, 6, 7, 9 or
  10 times 852 health. A piece of their ore falls for each step (`BezgelorWorld.Quest.KillDrops.mined?/1`).

  The Omni-Plasm Laboratories' nodes were never captured: `relic_labs.json` gives each the step
  of the open-world node of its tier (`health_steps` there, labelled `guess` with its basis;
  only the integer entries are steps).
  """

  @file_name "harvest_node_health_steps.json"
  @labs_file "relic_labs.json"

  @doc "A node's health step, or nil when none is known."
  @spec step(non_neg_integer() | nil) :: pos_integer() | nil
  def step(creature_id), do: Map.get(all(), creature_id)

  @doc """
  How many steps a node of `creature_id` with `max_health` has (2 to 5), or nil when
  its step is unknown or the health is no such multiple.
  """
  @spec multiple(non_neg_integer() | nil, number() | nil) :: 2..5 | nil
  def multiple(creature_id, max_health) when is_number(max_health) and max_health > 0 do
    with step when is_integer(step) <- step(creature_id),
         k when k in 2..5 <- round(max_health / step),
         true <- abs(max_health - k * step) <= step / 10 do
      k
    else
      _ -> nil
    end
  end

  def multiple(_creature_id, _max_health), do: nil

  @doc "How many whole steps of `step` a node of `max_health` has lost when it is at `health`."
  @spec lost(pos_integer(), number(), number()) :: non_neg_integer()
  def lost(step, max_health, health), do: div(trunc(max_health - max(health, 0)), step)

  @doc "Every listed node: `%{creature_id => step}`."
  @spec all() :: %{non_neg_integer() => pos_integer()}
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

  defp load, do: @labs_file |> steps_of() |> Map.merge(steps_of(@file_name))

  defp steps_of(file) do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> file)

    with {:ok, body} <- File.read(path),
         {:ok, %{"health_steps" => steps}} when is_map(steps) <- Jason.decode(body) do
      # (`provenance` and `basis` beside the steps are skipped: only an integer is a step)
      for {id, step} <- steps, is_integer(step), into: %{}, do: {String.to_integer(id), step}
    else
      _ -> %{}
    end
  end
end
