defmodule BezgelorWorld.AnomalyChases do
  @moduledoc """
  The anomalies a quest tells the player to chase: "Follow the Spatial Anomaly and Try to Catch It"
  (Spatial Anomaly 5684, Crimson Isle) and "Follow the Spatial Anomaly" (4526, Northern Wilds). The data is
  `priv/data/anomaly_chases.json`, the run is `BezgelorWorld.Scripts.AnomalyChases`.

  An anomaly is no escort (`BezgelorWorld.Escorts`): it waits for nobody, however far its player falls
  behind. It flies a client Spline2 at one speed and leaves residues on the way that let the player jump
  after it. Which nodes get one is the client's own data, the node's `eventId`:

    * 2 - a residue, announced by the Datachron, and by a panel when it is taken;
    * 3 - a residue without a word;
    * 4 - the top (5684: beside its marker; 4526: every node of the circles it flies there; from the first of
      them on its objective can be done, `done_ms`).

  A chase's timing, lines and spells come from recordings of the retail game (the record's `basis`);
  what no recording shows is in docs/design/designed-values.md, "Anomaly chases".
  """

  require Logger

  alias BezgelorCore.Spline
  alias BezgelorData.Store
  alias BezgelorWorld.Quest.Info
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Taxi

  @file_name "anomaly_chases.json"

  @event_residue 2
  @event_silent_residue 3

  # `BezgelorCore.Spline`: timed by the nodes' own frameTime.
  @by_table -1
  # Metres of a leg of the path along the curve.
  @leg 2.0

  # How a line is shown: in the chat alone, or as a story panel of that type.
  @shown %{"datachron" => :datachron, "default" => :default, "urgent" => :urgent}

  @crossed %{"in" => :in, "out" => :out}

  @type position :: {float(), float(), float()}
  @type line :: %{text_id: pos_integer(), as: :datachron | :default | :urgent, ms: pos_integer()}
  @type chase :: %{
          quest_id: pos_integer(),
          objective_id: pos_integer(),
          index: non_neg_integer(),
          world_id: pos_integer(),
          creature_id: pos_integer(),
          points: [position()],
          speed: float(),
          hold_ms: non_neg_integer(),
          fly_ms: non_neg_integer(),
          done_ms: non_neg_integer() | nil,
          start: [line()],
          done: [line()],
          residue: %{
            creature_id: pos_integer(),
            radius: float(),
            spell_id: pos_integer(),
            left: [line()],
            taken: [line()]
          },
          residues: [
            %{node: non_neg_integer(), at: position(), ms: non_neg_integer(), silent?: boolean()}
          ],
          ledge: %{
            center: position(),
            radius: float(),
            crossed: [:in | :out],
            spell_id: pos_integer(),
            delay_ms: non_neg_integer()
          },
          greeting:
            %{
              creature_id: pos_integer(),
              text_id: pos_integer(),
              range: float(),
              then_text_id: pos_integer(),
              then_ms: pos_integer()
            }
            | nil
        }

  @doc "The worlds that have a chase (`BezgelorWorld.Script.Registry` binds the script there)."
  @spec worlds() :: [pos_integer()]
  def worlds, do: records() |> Enum.map(& &1["world_id"]) |> Enum.uniq()

  @doc "The chases of world `world_id`."
  @spec for_world(pos_integer()) :: [chase()]
  def for_world(world_id) do
    for %{"world_id" => ^world_id, "objective_id" => id} <- records(),
        {:ok, chase} <- [chase(id)],
        do: chase
  end

  @doc "Is QuestObjective `objective_id` a chase?"
  @spec chase?(pos_integer()) :: boolean()
  def chase?(objective_id), do: Enum.any?(records(), &(&1["objective_id"] == objective_id))

  @doc "The chase of QuestObjective `objective_id`; `:error` for none, or without the client's spline."
  @spec chase(pos_integer()) :: {:ok, chase()} | :error
  def chase(objective_id) do
    with %{} = r <- Enum.find(records(), &(&1["objective_id"] == objective_id)),
         {:ok, %{nodes: nodes}} <- Store.get_spline(r["spline_id"]),
         {:ok, spline} <- Taxi.spline(r["spline_id"], @by_table),
         {:ok, info} <- Info.get(r["quest_id"]),
         index when is_integer(index) <-
           Enum.find_index(info.objectives, &(&1.id == objective_id)) do
      {:ok, build(r, index, spline, travelled(nodes, spline, r["speed"]))}
    else
      _ -> :error
    end
  end

  # The travelled nodes (all but the first and the last, the client's control points), with `ms`: when the
  # anomaly gets to each, from the moment it sets off. The table has each node's distance along the way
  # (Spline2Node frameTime, a second a metre).
  defp travelled(nodes, spline, speed) do
    for {node, arrive} <- Enum.zip(Enum.slice(nodes, 1..-2//1), spline.arrive) do
      at = {node.position0 / 1, node.position1 / 1, node.position2 / 1}

      %{
        node: node.ordinal,
        at: at,
        ms: round(arrive * spline.cycle_ms / speed),
        event: node.event_id
      }
    end
  end

  # The curve the client draws between the nodes, as a path of short straight legs.
  defp curve(spline) do
    legs = ceil(spline.cycle_ms / 1000 / @leg)
    for i <- 0..legs, do: Spline.position_at_offset(spline, i / legs)
  end

  defp length_of(points) do
    points
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [a, b] -> Context.distance(a, b) end)
    |> Enum.sum()
  end

  defp build(r, index, spline, travelled) do
    points = curve(spline)
    fly_ms = round(spline.cycle_ms / r["speed"])

    %{
      quest_id: r["quest_id"],
      objective_id: r["objective_id"],
      index: index,
      world_id: r["world_id"],
      creature_id: r["creature_id"],
      points: points,
      # (the drawn curve is a little longer than the table says: it gets to the end on time)
      speed: length_of(points) / fly_ms * 1000,
      hold_ms: r["hold_ms"],
      fly_ms: fly_ms,
      done_ms: done_ms(r["done_at_event"], travelled),
      start: lines(r["start"]),
      done: lines(r["done"]),
      residue: residue(r["residue"]),
      residues:
        for %{event: event} = n when event in [@event_residue, @event_silent_residue] <- travelled do
          %{node: n.node, at: n.at, ms: n.ms, silent?: event == @event_silent_residue}
        end,
      ledge: ledge(r["ledge"]),
      greeting: greeting(r["greeting"])
    }
  end

  defp done_ms(nil, _travelled), do: nil
  defp done_ms(event, travelled), do: Enum.find(travelled, &(&1.event == event)).ms

  defp residue(r) do
    %{
      creature_id: r["creature_id"],
      radius: r["radius"] / 1,
      spell_id: r["spell_id"],
      left: lines(r["left"]),
      taken: lines(r["taken"])
    }
  end

  defp ledge(%{"center" => [x, y, z]} = l) do
    %{
      center: {x / 1, y / 1, z / 1},
      radius: l["radius"] / 1,
      crossed: Enum.map(l["crossed"], &Map.fetch!(@crossed, &1)),
      spell_id: l["spell_id"],
      delay_ms: l["delay_ms"]
    }
  end

  defp greeting(nil), do: nil

  defp greeting(g),
    do: %{
      creature_id: g["creature_id"],
      text_id: g["text_id"],
      range: g["range"] / 1,
      then_text_id: g["then_text_id"],
      then_ms: g["then_ms"]
    }

  defp lines(lines),
    do:
      for(
        l <- lines,
        do: %{text_id: l["text_id"], as: Map.fetch!(@shown, l["as"]), ms: l["ms"] || 5_000}
      )

  @doc "Read the data file again at the next use (`BezgelorWorld.Script.Registry.reload/0`)."
  @spec reset() :: :ok
  def reset do
    :persistent_term.erase({__MODULE__, :records})
    :ok
  end

  @doc "The records of the data file, as they are."
  @spec records() :: [map()]
  def records do
    case :persistent_term.get({__MODULE__, :records}, nil) do
      nil ->
        records = load()
        :persistent_term.put({__MODULE__, :records}, records)
        records

      records ->
        records
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"anomaly_chases" => records}} <- Jason.decode(body) do
      records
    else
      error ->
        Logger.warning("[Quest] No anomaly chases (#{path}): #{inspect(error)}")
        []
    end
  end
end
