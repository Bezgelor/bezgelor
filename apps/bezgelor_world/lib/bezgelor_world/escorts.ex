defmodule BezgelorWorld.Escorts do
  @moduledoc """
  The escort and tour objectives of the 1-15 quests (bez-yvb): "Escort Calidor as he explores the
  excavation site" (6878), "Escort the Exile Tank to its post" (5101), "Wait for a Crimson Siege Tank
  to detonate antitank mines" (4762), "Take the first tour of Thayd" (9898). No client table says how
  they are done; `tools/escort_routes/generate.py` finds them and their routes
  (`priv/data/escort_routes.json`, docs/research/2026-10-22-escort-routes.md):

    * a **ride** is done when the ride on its quest vehicle ends (`rides/1`, credited by the zone when
      `BezgelorWorld.VehicleRoutes`' flight sets its rider down);
    * an **escort** or a **watch** has a unit that walks a route, a client Spline2 (derived) or a designed
      line (a guess), and is done when the unit arrives (`BezgelorWorld.Scripts.Escorts` walks it; the
      Spatial Anomaly of 6165 is flown by `BezgelorWorld.Scripts.AnomalyChases`).

  Nothing else credits them (`on_arrival?/1`, `BezgelorWorld.Quest.ObjectiveRules`): talking to
  Calidor, killing the siege tank or using one of a tour's sights no longer counts.

  A **protect** escort (a quest's "Protect <unit> as he digs ...", 5064) has more: its `attackers`, the
  quest's own rows that stand for none of its steps, come at its walker in small groups at points
  along the route (`attacker_group/1`, `attacker_nodes/1`), and its `truffles`, the collect step's
  units, are dug up by the walker at points along the route for the escorting player alone
  (`truffles/1`), and it walks again when a walk ended short of them (`ready?/2`). Both come from `tools/escort_routes/generate.py`: the creatures derived, the counts
  and the points designed. A group enters the fight on the escorting player (a fixate on them; the
  nearest player is only how it first joins) and takes a share of its walker's health a second while
  any of it stands: a creature's own AI fights players only, so the escort deals the group's attacks
  on the walker itself (`attacker_maul/0`). A group left standing can therefore bring the walker down,
  and its death fails the escort as any other unit's does.

  An escort whose objective is SucceedCSI on a unit with an activate spell sets out when its player has **used** that
  unit (`starts_on_use`; the Pack Kurg of 4749, "Inspecting Supplies"). One a recording of the live game shows has a
  `scene` (`route/1`): who walks along with the unit, who ambushes it at the spline's own events (it stands until they are
  dead), what they say, and who greets it at the end.

  The designed choices are in docs/design/designed-values.md ("Escorts and tours"): when an escort starts
  (`start_range/0`), how far behind the player may fall before it waits (`wait_range/0`) and before it
  fails (`fail_range/0`), how long the unit stays at the end (`park_ms/0`), one unit per player, and a
  protect escort's groups, waves, fixate, health shares and dug-up truffles.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.AnomalyChases
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.VisibilityGates

  @type route :: %{
          quest_id: non_neg_integer(),
          objective_id: non_neg_integer(),
          index: non_neg_integer(),
          kind: :escort | :watch,
          world_id: non_neg_integer(),
          creature_id: non_neg_integer(),
          copies: [non_neg_integer()],
          points: [{float(), float(), float()}],
          destination: {number(), number(), number()},
          marker: {float(), float(), float()} | nil,
          destination_yaw: float(),
          speed: float(),
          events: %{non_neg_integer() => map()},
          attackers: [non_neg_integer()],
          attacker_group: pos_integer(),
          attacker_nodes: [{non_neg_integer(), tuple()}],
          truffles: [{non_neg_integer(), tuple()}],
          truffle_creature_id: non_neg_integer() | nil,
          truffle_objective_id: non_neg_integer() | nil,
          lines: %{optional(atom()) => pos_integer() | String.t()},
          challenge_id: pos_integer() | nil,
          starts_on_use: boolean(),
          scene: map() | nil,
          provenance: String.t()
        }

  # Designed (docs/design/designed-values.md, "Escorts and tours").
  @start_range 40.0
  @wait_range 25.0
  @fail_range 100.0
  @watch_range 250.0
  @event_range 10.0
  @park_ms 3_000
  @attacker_offset 6.0
  @attacker_leash 120.0
  @attacker_fixate_ms 60_000
  @attacker_maul 0.02
  @attacker_maul_cap 0.10
  @attacker_maul_range 12.0
  @truffle_offset 2.5

  @doc "An escort starts when its player is this close to the route's start (sideways), unless it `starts_on_use`."
  def start_range, do: Application.get_env(:bezgelor_world, :escort_start_range, @start_range)

  @doc "An escort's unit waits at its next point while its player is farther than this from it."
  def wait_range, do: Application.get_env(:bezgelor_world, :escort_wait_range, @wait_range)

  @doc "An escort fails when its player is farther than this from its unit."
  def fail_range, do: Application.get_env(:bezgelor_world, :escort_fail_range, @fail_range)

  @doc "A watch starts when its player is this close to the route's end, and fails beyond it."
  def watch_range, do: Application.get_env(:bezgelor_world, :escort_watch_range, @watch_range)

  @doc "A node event uses the nearest unit of its creature this close to where the data saw it."
  def event_range, do: @event_range

  @doc "How many of a protect escort's attackers come at its walker at each wave point (designed)."
  def attacker_group(route), do: route.attacker_group

  @doc """
  How close (sideways) a protect escort's attackers appear from its walker, and how close its walker
  digs up a truffle for its player. Designed.
  """
  def attacker_offset, do: @attacker_offset
  def truffle_offset, do: @truffle_offset

  @doc """
  How far a protect escort's attackers may get from where they came in before they give the fight up
  and go home, at least: longer than `fail_range/0`, so they stay with the walk along the route.
  """
  def attacker_leash, do: @attacker_leash

  @doc """
  How long a group of a protect escort's attackers stays on the escorting player, whichever player is
  nearest (a bystander passing the walk must not take the group off it). Designed.
  """
  def attacker_fixate_ms, do: @attacker_fixate_ms

  @doc """
  What each of a protect escort's attackers still standing beside its walker takes from it a second,
  as a share of the walker's maximum health, and the most the whole group takes a second: a creature's
  own AI fights players only (`Zone.CreatureCombat.aggro_target/3`), so the escort itself deals the
  group's attacks on the walker. Designed.
  """
  def attacker_maul, do: @attacker_maul
  def attacker_maul_cap, do: @attacker_maul_cap

  @doc "A protect escort's attacker counts against its walker this close (sideways) to it."
  def attacker_maul_range, do: @attacker_maul_range

  @doc """
  The creature ids a protect escort's attackers are: the quest's own Creature2 rows that stand for
  none of its steps (5064's Frost-striped Hunter Pumera 20914). Empty for every other escort.
  """
  def attackers(%{attackers: attackers}), do: attackers
  def attackers(_route), do: []

  @doc """
  The points of `route` its protect escort's attackers come in at, `{point_index, position}`, one per
  `attackers.nodes` entry of the route's data. Empty for a route with no attackers.
  """
  def attacker_nodes(%{attacker_nodes: nodes}), do: nodes
  def attacker_nodes(_route), do: []

  @doc """
  The truffles a protect escort's walker digs up, as `{point_index, position}`, or `[]` for a quest
  with no collect step the walker digs up. Only the escorting player can use them, and they appear
  only while the escort runs.
  """
  def truffles(%{truffles: truffles}), do: truffles
  def truffles(_route), do: []

  @doc "How long the unit stays where it arrived before it goes (one with a scene goes at once)."
  def park_ms, do: Application.get_env(:bezgelor_world, :escort_park_ms, @park_ms)

  @doc """
  How fast a route's unit walks, units/s: the route's `speed` (its model's walkLand times its
  MoveSpeedMultiplier, or what a recording shows). `config :bezgelor_world, escort_speed: n` overrides it (tests).
  """
  def speed(route), do: Application.get_env(:bezgelor_world, :escort_speed, route.speed) / 1

  @doc "Does the use of a unit of Creature2 `creature_id` send an escort off (4749's Pack Kurg)?"
  @spec starts_on_use?(non_neg_integer()) :: boolean()
  def starts_on_use?(creature_id),
    do:
      Enum.any?(
        Store.escort_routes(),
        &(&1[:starts_on_use] == true and &1.creature_id == creature_id)
      )

  @doc "Is QuestObjective `objective_id` an escort or a watch (done only when its unit arrives)?"
  @spec escort?(non_neg_integer()) :: boolean()
  def escort?(objective_id) when is_integer(objective_id) do
    case Store.get_escort_route(objective_id) do
      {:ok, %{kind: kind}} -> kind in ["escort", "watch"]
      _ -> false
    end
  end

  def escort?(_objective_id), do: false

  @doc """
  Is QuestObjective `objective_id` done only by an arrival: an escort's or a watch's unit arriving, or
  the end of a ride (`rides/1`)? Nothing else counts it (`BezgelorWorld.Quest.ObjectiveRules`).
  """
  @spec on_arrival?(non_neg_integer()) :: boolean()
  def on_arrival?(objective_id) when is_integer(objective_id),
    do:
      match?(
        {:ok, %{kind: kind}} when kind in ["escort", "watch", "ride"],
        Store.get_escort_route(objective_id)
      )

  def on_arrival?(_objective_id), do: false

  @doc "The quest vehicle (Creature2 id) whose ride ends ride objective `objective_id`, or nil."
  @spec ride_vehicle(non_neg_integer()) :: non_neg_integer() | nil
  def ride_vehicle(objective_id) do
    case Store.get_escort_route(objective_id) do
      {:ok, %{kind: "ride", vehicle_creature_id: vehicle}} -> vehicle
      _ -> nil
    end
  end

  @doc "The ride objectives `{quest_id, objective_id}` done when a ride on Creature2 `creature_id` ends."
  @spec rides(non_neg_integer()) :: [{non_neg_integer(), non_neg_integer()}]
  def rides(creature_id) do
    for %{kind: "ride", vehicle_creature_id: ^creature_id, quest_id: q, objective_id: o} <-
          Store.escort_routes(),
        do: {q, o}
  end

  @doc """
  The worlds that have an escort or a watch (`BezgelorWorld.Script.Registry` binds the script there), but for the
  anomalies (`BezgelorWorld.AnomalyChases`).
  """
  @spec worlds() :: [non_neg_integer()]
  def worlds do
    for(
      %{kind: kind, world_id: w, objective_id: id} <- Store.escort_routes(),
      kind in ["escort", "watch"],
      is_integer(w),
      not AnomalyChases.chase?(id),
      do: w
    )
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  The escorts and watches of world `world_id` that have a route (`route/1`), but for the anomalies
  (`BezgelorWorld.AnomalyChases`), which fly theirs on their own.
  """
  @spec for_world(non_neg_integer()) :: [route()]
  def for_world(world_id) do
    for %{kind: kind, world_id: ^world_id, objective_id: id} <- Store.escort_routes(),
        kind in ["escort", "watch"],
        not AnomalyChases.chase?(id),
        {:ok, route} <- [route(id)],
        do: route
  end

  @doc """
  The route of escort or watch objective `objective_id`: its unit, the points it walks (the travelled
  nodes of its Spline2, or its designed points), its speed and its node events by point index; `:error`
  for a ride, an objective with no route, or one whose spline is missing.
  """
  @spec route(non_neg_integer()) :: {:ok, route()} | :error
  def route(objective_id) do
    with {:ok, %{kind: kind} = record} when kind in ["escort", "watch"] <-
           Store.get_escort_route(objective_id),
         {:ok, points} when length(points) >= 2 <- points(record) |> as_far_as(record),
         {:ok, info} <- Info.get(record.quest_id),
         index when is_integer(index) <-
           Enum.find_index(info.objectives, &(&1.id == objective_id)) do
      {:ok,
       %{
         quest_id: record.quest_id,
         objective_id: objective_id,
         index: index,
         kind: if(kind == "watch", do: :watch, else: :escort),
         world_id: record.world_id,
         creature_id: record.creature_id,
         copies: record[:copies] || [],
         points: points,
         destination: List.to_tuple(record[:destination] || Tuple.to_list(List.last(points))),
         # The objective's own marker, where the walk ends short of it (a pad leads from the one to the other).
         marker: marker(record),
         destination_yaw: (record[:destination_yaw] || 0.0) / 1,
         speed: (record[:speed] || 3.0) / 1,
         events: Map.new(record[:events] || [], &{&1.node, &1}),
         attackers: route_attackers(record),
         attacker_group: route_attacker_group(record),
         attacker_nodes: nodes_of(get_in(record, [:attackers, :nodes]), points),
         truffles: nodes_of(get_in(record, [:truffles, :nodes]), points),
         truffle_creature_id: get_in(record, [:truffles, :creature_id]),
         truffle_objective_id: get_in(record, [:truffles, :objective_id]),
         # What the unit says, as text ids: the world's own one to a player whose step before the walk is open
         # (`call`), and the player's own when it sets out (`start`), with four fifths of its points behind it (`near`),
         # when it has arrived (`end`), to a player who falls behind (`far`) and to one it has lost (`lost`).
         lines: record[:lines] || %{},
         # The challenge whose goal the walk's end is (1054, "Carry the Cassian Urn to the graveyard before time runs out").
         challenge_id: record[:challenge_id],
         starts_on_use: record[:starts_on_use] == true,
         scene: record[:scene],
         provenance: record[:provenance]
       }}
    else
      _ -> :error
    end
  end

  # The way of a scene whose unit arrives before its spline ends.
  defp as_far_as({:ok, points}, %{scene: %{arrival: %{node: node}}}),
    do: {:ok, Enum.take(points, node + 1)}

  defp as_far_as(points, _record), do: points

  # `attackers`: the creature ids a protect escort spawns on its walker, and the points on the route
  # it spawns them at (`Escorts.attacker_nodes/1`).
  defp route_attackers(record) do
    case get_in(record, [:attackers, :creature_ids]) do
      [_ | _] = ids -> ids
      _ -> []
    end
  end

  defp route_attacker_group(record) do
    case get_in(record, [:attackers, :group]) do
      group when is_integer(group) and group > 0 -> group
      _ -> 1
    end
  end

  # The route's points at the travelled node indexes it names: `{point_index, position}`.
  defp nodes_of([_ | _] = nodes, points) do
    for node <- nodes, is_integer(node), point = Enum.at(points, node), do: {node, point}
  end

  defp nodes_of(_nodes, _points), do: []

  # A spline route: the travelled nodes (all but the first and the last, the client's control points).
  defp points(%{spline_ids: [_ | _] = ids}) do
    Enum.reduce_while(ids, {:ok, []}, fn id, {:ok, acc} ->
      case Store.get_spline(id) do
        {:ok, %{nodes: [_, _, _, _ | _] = nodes}} ->
          travelled =
            nodes
            |> Enum.sort_by(& &1.ordinal)
            |> Enum.slice(1..-2//1)
            |> Enum.map(&{&1.position0 / 1, &1.position1 / 1, &1.position2 / 1})

          {:cont, {:ok, acc ++ travelled}}

        _ ->
          {:halt, :error}
      end
    end)
  end

  defp points(%{points: [_, _ | _] = points}),
    do: {:ok, Enum.map(points, fn [x, y, z] -> {x / 1, y / 1, z / 1} end)}

  defp points(_record), do: :error

  defp marker(%{marker: [x, y, z]}), do: {x / 1, y / 1, z / 1}
  defp marker(_record), do: nil

  @doc """
  The creature the player's unit is made of: the route's, else the first of its `copies` (the NPC's
  other copies for the steps of its story) whose visibility prerequisite (Creature2
  `prerequisiteIdVisibility`, as `BezgelorWorld.Zone.VisibilityGates` applies it) shows it to the player
  with quest log `log` now. Rogum's escort copy 53295 for "Touring Woodhaven" (9087), while the
  giver's Rogum 53147 is hidden from a player on the tour.
  """
  @spec walker(route(), QuestLog.t() | nil) :: non_neg_integer()
  def walker(%{creature_id: creature_id, copies: copies}, log) do
    Enum.find([creature_id | copies], creature_id, fn id ->
      case VisibilityGates.gate(id) do
        nil -> true
        gate -> log != nil and VisibilityGates.shown?(gate, log)
      end
    end)
  end

  @doc "The ambush of `route`'s scene at its point `leg` (`%{creature_ids, text_id, speaker}`), or nil."
  def ambush(%{scene: %{ambushes: ambushes}}, leg), do: Enum.find(ambushes, &(&1.node == leg))
  def ambush(_route, _leg), do: nil

  @doc "The creatures of a route's ambushes, `[]` for one with none."
  def ambushers(%{scene: %{ambushes: ambushes}}),
    do: ambushes |> Enum.flat_map(& &1.creature_ids) |> Enum.uniq()

  def ambushers(_route), do: []

  @doc "The creatures a route's unit can be (`walker/2`): its own and its copies."
  @spec creatures(route()) :: [non_neg_integer()]
  def creatures(route), do: [route.creature_id | route.copies]

  @doc """
  Can the player with quest log `log` start `route` now? Its quest is accepted and the objective open
  and not waiting on a sequential step (`QuestLog.objective_active?/3`); a required (not optional)
  escort also waits for the required objectives before it ("Clear the Sticky Honey" before "Escort the
  Exile Tank", 5101, whose escort row is not marked sequential: designed).

  A route whose unit digs up what another step collects (`truffles/1`) is walked again while the walk is done and that
  step is not: nothing else brings those units, so the quest could not be finished any more (5064: designed).
  """
  @spec ready?(QuestLog.t() | nil, route()) :: boolean()
  def ready?(nil, _route), do: false

  def ready?(log, route), do: step_ready?(log, route) or digs_on?(log, route)

  defp digs_on?(log, %{quest_id: quest_id, index: index, truffle_objective_id: id})
       when is_integer(id) do
    with true <- QuestLog.objective_complete?(log, quest_id, index),
         {:ok, info} <- Info.get(quest_id),
         collect when is_integer(collect) <- Enum.find_index(info.objectives, &(&1.id == id)) do
      QuestLog.objective_active?(log, quest_id, collect)
    else
      _ -> false
    end
  end

  defp digs_on?(_log, _route), do: false

  defp step_ready?(log, %{quest_id: quest_id, index: index}) do
    with true <- QuestLog.objective_active?(log, quest_id, index),
         {:ok, info} <- Info.get(quest_id) do
      objective = Enum.at(info.objectives, index)

      Info.optional?(objective) or
        info.objectives
        |> Enum.take(index)
        |> Enum.with_index()
        |> Enum.all?(fn {o, i} ->
          Info.optional?(o) or Info.hidden?(o) or QuestLog.objective_complete?(log, quest_id, i)
        end)
    else
      _ -> false
    end
  end
end
