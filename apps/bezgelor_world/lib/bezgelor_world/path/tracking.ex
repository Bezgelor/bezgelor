defmodule BezgelorWorld.Path.Tracking do
  @moduledoc """
  The Explorer's TRACKING missions (PathMission type 18, the client's "power map"): follow a unit, the traveler, to
  the end of its way. The missions that can be played are the rows of `priv/data/path_tracking.json`; the run is
  `BezgelorWorld.Scripts.PathTracking`. This module builds a mission's plan from its row and the client's tables.

  The messages name the PathExplorerPowerMap row, the mission's objectId, not the mission: the client looks for a
  mission of type 18 with it (`0x1404804a0`), and sends it too.

  What the client does (build 16042; handlers `0x140572360` to `0x1405726ed`, `PathExplorerMissions.lua`):

    * ServerPathExplorerPowerMapEntered: the mission can be started here. Its window shows
      `PathExplorerPowerMap.localizedTextIdInfo` and a Start button; Exited closes it;
    * the button, or the path action key, sends ClientPathExplorerPowerMapProgress (`0x14056fedf`): the player asks to
      start. It is no report of a cloud;
    * Started names the unit to follow. The window shows its distance, on a bar as long as `distanceThreshold`;
    * ServerPathMissionAdvanced adds one to the counter, shown where `collectQuantity` is over 0;
    * Waiting: the unit goes in `victoryPauseMS` (GameFormula 496 when that is 0), which the window counts down;
    * Failed ends the run and says so. Nothing marks a victory but the mission's completion;
    * the effect at `worldLocation2IdVisual` is the client's own, shown while no run is on.

  The traveler's way is a Spline2 that begins at the mission's place. Its nodes say where the traveler pauses
  (`delay`) and carry events (`eventId`); the row's `clouds` says at which events a cloud is left.

  Designed (docs/design/designed-values.md, "Tracking missions"): `start_range/1`, `hold_ms/0`, `near/0`,
  `cloud_radius/0`, `hearing/0`, `silence_ms/0`, and when a run fails.
  """

  require Logger

  alias BezgelorCore.Spline
  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Taxi

  @file_name "path_tracking.json"
  # GameFormula: the wait at the end where the row has none.
  @default_pause 496
  # `BezgelorCore.Spline`: timed by the nodes' own frameTime, here metres along the way.
  @by_table -1
  # Timed by its length: a metre in a second, and the delays.
  @by_length 1.0
  # Metres of a piece of the drawn curve.
  @piece 2.0

  @type position :: {float(), float(), float()}
  @type cloud :: %{
          node: non_neg_integer(),
          at: position(),
          ms: non_neg_integer(),
          creature_id: pos_integer(),
          spell_id: pos_integer()
        }
  @type line :: %{
          at: position(),
          ms: non_neg_integer(),
          creature_id: pos_integer(),
          text_id: pos_integer(),
          nth: non_neg_integer(),
          bubble?: boolean()
        }
  @type plan :: %{
          mission_id: pos_integer(),
          power_map_id: pos_integer(),
          world_id: pos_integer(),
          creature_id: pos_integer(),
          place: position(),
          start_range: float(),
          threshold: number(),
          needed: non_neg_integer(),
          pause_ms: non_neg_integer(),
          start: position(),
          legs: [%{ms: non_neg_integer(), points: [position()], speed: float()}],
          clouds: [cloud()],
          fly_ms: non_neg_integer(),
          call: {pos_integer(), pos_integer()} | nil,
          lines: [line()],
          says: %{start: pos_integer(), clouds: [pos_integer()], end: pos_integer()} | nil,
          panel: pos_integer() | nil,
          hold_ms: pos_integer(),
          ride_back: pos_integer() | nil
        }

  @doc "How long the traveler stands at the start after Start where its row does not say, ms (recordings: 2.4 to 3.1 s)."
  def hold_ms, do: 2_700

  @doc """
  How near the player must be to the traveler at the end, m on the map (its height over the ground does not count).
  The client's window counts the height too. In the recordings 1856 was done at 15 m there, 14.6 m of them height, and
  1097 still waited at 8 m, 2.9 m of them height: between 6.5 and 7.5 m on the map.
  """
  def near, do: 7.0

  @doc "How near to the node of its line a bystander must be to say it, m."
  def hearing, do: 45.0

  @doc "For how long a bystander does not say the same line again, whoever runs past, ms."
  def silence_ms, do: 10_000

  @doc "How near a player must come to a cloud to touch it, m."
  def cloud_radius, do: 6.0

  @doc "How far from the mission's place it can be started, m: the place's radius and a little more."
  @spec start_range(number()) :: float()
  def start_range(radius), do: radius + 4.0

  @doc "The worlds that have a mission (`BezgelorWorld.Script.Registry` binds the script there)."
  @spec worlds() :: [pos_integer()]
  def worlds, do: records() |> Enum.map(& &1["world_id"]) |> Enum.uniq()

  @doc "The plans of world `world_id`, by mission."
  @spec for_world(pos_integer()) :: %{pos_integer() => plan()}
  def for_world(world_id) do
    for %{"world_id" => ^world_id, "mission_id" => id} <- records(),
        {:ok, plan} <- [plan(id)],
        into: %{},
        do: {id, plan}
  end

  @doc "The plan of a mission; `:error` for one without a row, or without the client's tables."
  @spec plan(pos_integer()) :: {:ok, plan()} | :error
  def plan(mission_id) do
    with %{} = r <- Enum.find(records(), &(&1["mission_id"] == mission_id)),
         %{} = mission <- PathData.mission(mission_id),
         %{} = map <- PathData.row(:power_map, mission.objectId),
         {:ok, place} <- Store.get(:world_locations, mission.worldLocation2Id00),
         {:ok, %{nodes: nodes}} <- Store.get_spline(r["spline_id"]),
         {:ok, spline} <- spline(r["spline_id"]) do
      {:ok, build(r, mission, map, place, nodes, spline)}
    else
      _ -> :error
    end
  end

  # The way with a metre taken as a second, as the nodes of these splines are timed. One whose times cannot be metres
  # (6906 of 1124: 8.7 for 414 m) is timed by its length instead, the nodes' delays kept.
  defp spline(id) do
    with {:ok, by_table} <- Taxi.spline(id, @by_table),
         {:ok, by_length} <- Taxi.spline(id, @by_length) do
      if metres?(by_table, by_length), do: {:ok, by_table}, else: {:ok, by_length}
    end
  end

  @doc "Do the table's times of a way count its metres (within a fifth of its length)?"
  @spec metres?(Spline.t(), Spline.t()) :: boolean()
  def metres?(by_table, by_length),
    do: abs(by_table.cycle_ms - by_length.cycle_ms) <= by_length.cycle_ms / 5

  defp build(r, mission, map, place, nodes, spline) do
    stops = stops(nodes, spline, r["speed"])

    %{
      mission_id: r["mission_id"],
      power_map_id: mission.objectId,
      world_id: r["world_id"],
      creature_id: r["creature_id"],
      place: {place.position0 / 1, place.position1 / 1, place.position2 / 1},
      start_range: start_range(place.radius),
      threshold: map.distanceThreshold,
      needed: map.collectQuantity,
      pause_ms: pause_ms(map.victoryPauseMS),
      start: hd(stops).at,
      legs: legs(stops, spline),
      clouds: clouds(stops, r["clouds"]),
      fly_ms: List.last(stops).arrive,
      call: call(r["call"]),
      lines: lines(stops, r["lines"] || []),
      says: says(r["says"]),
      panel: r["panel"],
      hold_ms: r["hold_ms"] || hold_ms(),
      ride_back: r["ride_back"]
    }
  end

  defp call(%{"text_id" => text_id, "creature_id" => creature_id}), do: {text_id, creature_id}
  defp call(nil), do: nil

  defp pause_ms(ms) when ms > 0, do: ms

  defp pause_ms(_none) do
    case Store.get(:game_formulas, @default_pause) do
      {:ok, %{dataint0: ms}} -> ms
      _ -> 0
    end
  end

  # The travelled nodes (all but the first and the last, the client's control points): when the traveler gets to each
  # and when it leaves it, ms from the moment it sets off. The table's times count a metre as a second and hold the
  # delays, which are seconds: only the metres are divided by the speed.
  defp stops(nodes, spline, speed) do
    total = spline.cycle_ms / 1000

    [Enum.slice(nodes, 1..-2//1), spline.arrive, spline.depart]
    |> Enum.zip()
    |> Enum.map_reduce(0.0, fn {node, arrive, depart}, stood ->
      delay = (node.delay || 0.0) / 1
      reached = (arrive * total - stood) / speed + stood

      {%{
         node: node.ordinal,
         event: node.event_id,
         at: {node.position0 / 1, node.position1 / 1, node.position2 / 1},
         arrive: round(reached * 1000),
         leave: round((reached + delay) * 1000),
         from: depart,
         to: arrive
       }, stood + delay}
    end)
    |> elem(0)
  end

  # The way as flights without a pause: from the start, or a node it stood at, to the next such node or the end.
  defp legs(stops, spline) do
    last = length(stops) - 1

    halts =
      for {stop, i} <- Enum.with_index(stops),
          i in [0, last] or stop.leave > stop.arrive,
          do: stop

    for [a, b] <- Enum.chunk_every(halts, 2, 1, :discard), b.arrive > a.leave do
      points = curve(spline, a.from, b.to)

      %{
        ms: a.leave,
        points: tl(points),
        # (the drawn curve and the table's length differ a little: it gets there on time)
        speed: length_of(points) / (b.arrive - a.leave) * 1000
      }
    end
  end

  defp curve(spline, from, to) do
    pieces = max(1, ceil((to - from) * spline.cycle_ms / 1000 / @piece))

    for i <- 0..pieces,
        do: Spline.position_at_offset(spline, min(to, from + (to - from) * i / pieces))
  end

  defp length_of(points) do
    points
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.sum_by(fn [a, b] -> Context.distance(a, b) end)
  end

  defp clouds(stops, kinds) do
    for stop <- stops, %{} = kind <- [kinds[to_string(stop.event)]] do
      %{
        node: stop.node,
        at: stop.at,
        ms: stop.arrive,
        creature_id: kind["creature_id"],
        spell_id: kind["spell_id"]
      }
    end
  end

  # What the bystanders say as the traveler passes a node with that event. `nth`: which unit of the creature, counted
  # from the one placed nearest to the node (0), as two of them can say the same. `bubble?`: not in the chat.
  defp lines(stops, kinds) do
    for stop <- stops, %{"event" => event} = line <- kinds, event == stop.event do
      %{
        at: stop.at,
        ms: stop.arrive + (line["after_ms"] || 0),
        creature_id: line["creature_id"],
        text_id: line["text_id"],
        nth: line["nth"] || 0,
        bubble?: line["bubble"] == true
      }
    end
  end

  defp says(%{"start" => first, "clouds" => clouds, "end" => last}),
    do: %{start: first, clouds: clouds, end: last}

  defp says(nil), do: nil

  @doc "Read the data file again at the next use (`BezgelorWorld.Script.Registry.reload/0`)."
  @spec reset() :: :ok
  def reset do
    :persistent_term.erase({__MODULE__, :records})
    :ok
  end

  @doc "The rows of the data file, as they are."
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
         {:ok, %{"path_tracking" => records}} <- Jason.decode(body) do
      records
    else
      error ->
        Logger.warning("[Path] No tracking missions (#{path}): #{inspect(error)}")
        []
    end
  end
end
