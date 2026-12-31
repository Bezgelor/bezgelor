defmodule BezgelorWorld.PropBindings do
  @moduledoc """
  World props that captured units stand on, where the capture lacks the unit's ActivePropId
  (`apps/bezgelor_data/priv/data/prop_bindings.json`, written by
  `tools/research/npe/prop_bindings.py` from the layout's own prop records; derived).

  ServerEntityCreate sends a bound unit with WorldPlacement type 1, and the client draws the unit
  in place of that prop of its world; an unbound unit is drawn with the prop still there. The
  five wall screens of the New Player Experience's Exile docking bay (Creature2 74908) stand on
  PRP_DestinationScreen props: unbound, their picture showed for a moment and the prop's dark
  screen covered it. The nine Circuit units of the Solitude of Secrets (73737, 73738, 73739,
  75128) stand on its circuit floor props: unbound, each drew a loose walkway piece the player
  walked through.

  A bound unit has its prop's model, not its own, so a unit on a prop that draws nothing is not
  bound: Everstar Grove's landed Aurin ship (48242) stands on the ship's solid shape (prop 3349258,
  Cine_EverstarGrove_AurinArrival_collision, whose parts are all marked as not drawn), and bound to
  it the ship was invisible.

  `apply/2` sets `active_prop_id` on the spawn definitions of a world that a binding names
  (same creature, within 0.05 m) and that have none. A binding can move the unit onto
  the prop and use a display that matches its furniture. Missing file: no bindings.
  """

  require Logger

  @file_name "prop_bindings.json"
  @near 0.05

  @doc "The world's spawn definitions with the bound ones given their `active_prop_id`."
  @spec apply([map()], non_neg_integer()) :: [map()]
  def apply(defs, world_id) do
    case Map.get(all(), world_id, []) do
      [] -> defs
      bindings -> Enum.map(defs, &bind(&1, bindings))
    end
  end

  defp bind(%{creature_id: creature_id, position: position} = spawn_def, bindings)
       when is_list(position) do
    if (spawn_def[:active_prop_id] || 0) > 0 do
      spawn_def
    else
      case Enum.find(
             bindings,
             &(&1.creature_id == creature_id and distance(&1.position, position) <= @near)
           ) do
        nil ->
          spawn_def

        b ->
          spawn_def
          |> Map.put(:active_prop_id, b.active_prop_id)
          |> move(b)
          |> set_display(b)
      end
    end
  end

  defp bind(spawn_def, _bindings), do: spawn_def

  # A unit placed by rule beside its prop (Deradune's Tanking teleporters, 71103, designed at the
  # quest marker) stands where the prop is, facing as it does.
  defp move(spawn_def, %{move_to: [_, _, _] = to, yaw: yaw}),
    do: %{spawn_def | position: to} |> Map.put(:rotation, [yaw, 0.0, 0.0])

  defp move(spawn_def, _binding), do: spawn_def

  defp set_display(spawn_def, %{display_info: display}) when is_integer(display) and display > 0,
    do: Map.put(spawn_def, :display_info, display)

  defp set_display(spawn_def, _binding), do: spawn_def

  defp distance(a, b) do
    a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) * (x - y) end) |> Enum.sum() |> :math.sqrt()
  end

  @doc """
  The designed units of a world (`designed_units`): a unit put on a world prop the capture has
  no unit for, bound to it, as spawn definitions flagged `designed: true`. The eight
  PRP_DestinationScreen props of the Destiny's docking bay (dressing 1 of its layout) each get
  the Exile bay's wall screen, Creature2 74908, so they show a picture instead of staying dark.
  """
  @spec designed_spawns(non_neg_integer()) :: [map()]
  def designed_spawns(world_id), do: Map.get(designed(), world_id, [])

  defp designed do
    case :persistent_term.get({__MODULE__, :designed}, nil) do
      nil ->
        units = load() |> elem(1)
        :persistent_term.put({__MODULE__, :designed}, units)
        units

      units ->
        units
    end
  end

  @doc "Every world's bindings: `%{world_id => [%{creature_id, position, active_prop_id}]}`."
  @spec all() :: %{non_neg_integer() => [map()]}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        bindings = load() |> elem(0)
        :persistent_term.put({__MODULE__, :all}, bindings)
        bindings

      bindings ->
        bindings
    end
  end

  @doc false
  def parse(%{"bindings" => bindings}) do
    bindings
    |> Enum.map(fn b ->
      %{
        world_id: b["world_id"],
        creature_id: b["creature_id"],
        position: Enum.map(b["position"], &(&1 * 1.0)),
        active_prop_id: b["active_prop_id"],
        move_to: b["move_to"] && Enum.map(b["move_to"], &(&1 * 1.0)),
        yaw: (b["yaw"] || 0) * 1.0,
        display_info: b["display_info"]
      }
    end)
    |> Enum.group_by(& &1.world_id)
  end

  def parse(_), do: %{}

  @doc false
  def parse_designed(%{"designed_units" => units}) do
    units
    |> Enum.map(fn u ->
      %{
        world_id: u["world_id"],
        entity_type: u["entity_type"] || 10,
        creature_id: u["creature_id"],
        quest_checklist_idx: nil,
        position: Enum.map(u["position"], &(&1 * 1.0)),
        rotation: Enum.map(u["rotation"] || [0.0, 0.0, 0.0], &(&1 * 1.0)),
        area_id: 0,
        display_info: u["display_info"] || 0,
        outfit_info: 0,
        # 219 unless the entry says otherwise (`"faction1": null`: the creature's own, as a captured mailbox has).
        faction1: Map.get(u, "faction1", 219),
        faction2: Map.get(u, "faction2", 219),
        respawn_time_ms: 0,
        patrol_path_id: nil,
        active_prop_id: u["active_prop_id"],
        designed: true,
        label: u["basis"]
      }
    end)
    |> Enum.group_by(& &1.world_id)
  end

  def parse_designed(_), do: %{}

  # {bindings, designed units}, each by world.
  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      {parse(json), parse_designed(json)}
    else
      error ->
        Logger.warning("[Spawns] No prop bindings (#{path}): #{inspect(error)}")
        {%{}, %{}}
    end
  end
end
