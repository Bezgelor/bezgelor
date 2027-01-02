defmodule BezgelorWorld.DayOne.SettlerPlan do
  @moduledoc """
  What the day-one bot does for the Settler path missions, worked out from the data (pure; the bot
  walks, activates and builds, this says where and what).

  The rules are the server's (`BezgelorWorld.Path.Settler`, `BezgelorWorld.Path.Explorer`,
  `BezgelorWorld.Zone.PathHooks`); this module reads them through those modules, so a change of a
  rule there changes the plan here, and it invents none.

    * **Cache** (Scout 27): the nodes of the mission's PathExplorerArea, one bit each. A node counts
      on the client's report from within its radius plus a margin (`Explorer.at_node?/2`).
    * **Hub** (Expansion 19): gather the hub's resource items at the nodes the server places, build a
      first-tier improvement at a depot of the hub, as often as the contribution needs.
  """

  import Bitwise

  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.Path.{Explorer, Settler}

  @doc """
  The nodes of a node mission (Cache, Vista, Area) not yet reached, in `world`: `[%{index, position, radius}]`.
  `flags` are the mission's progress flags (bit `index` set: reached).
  """
  @spec unreached_nodes(map(), non_neg_integer(), non_neg_integer()) :: [map()]
  def unreached_nodes(row, flags, world) do
    for {index, node} <- Explorer.nodes(row),
        node.world == world,
        band(flags, bsl(1, index)) == 0,
        do: Map.put(node, :index, index)
  end

  @doc "The nodes of a mission outside `world` (reached only by going to that world)."
  @spec other_world_nodes(map(), non_neg_integer(), non_neg_integer()) :: [map()]
  def other_world_nodes(row, flags, world) do
    for {index, node} <- Explorer.nodes(row),
        node.world != world,
        band(flags, bsl(1, index)) == 0,
        do: Map.put(node, :index, index)
  end

  @doc "`nodes` in the order a walk visits them: always the nearest one to the last stop next, from `from`."
  @spec visit_order([map()], {number(), number(), number()}) :: [map()]
  def visit_order(nodes, from), do: visit_order(nodes, from, [])

  # -- hub (Expansion 19) -------------------------------------------------------------------

  @doc """
  The build plan of a hub mission that still needs `remaining` contribution: the cheapest first-tier
  improvement (in resources for the contribution) whose depot stands in the world (`depot_here?`
  says whether a creature has a spawn there) and whose resource items all have gatherable nodes
  (`Settler.node_items/1`: the items the server places nodes for).

  `{:ok, plan}` with `group`, `tier`, `costs` (`[{item, n}]`), `contribution` per build, `builds` to make,
  `depot` (the depot creature) and `node_creatures` (`%{item => node creature}`); else
  `{:error, reason}`: `:done`, `:no_improvement`, `:no_depot` or `{:no_resource_nodes, items}` (the
  items of the closest option that nothing in the zone gives).

  `room` says how many more points an avenue takes (`hub_room/2`): only improvements of an avenue with room are
  planned, and `builds` are those that fill it, as a full one counts for nothing. The bot plans again after each
  build. Without it every avenue takes all.

  Only tier 0 is planned: it is what the depot's build window offers (`ServerPathSettlerBuildInvoke`
  lists the groups that have a tier 0), so the bot never asks for a tier the window did not show.
  """
  @spec hub_plan(map(), integer(), (non_neg_integer() -> boolean()), (non_neg_integer() ->
                                                                        integer() | :all)) ::
          {:ok, map()} | {:error, term()}
  def hub_plan(hub, remaining, depot_here?, room \\ fn _avenue -> :all end)
  def hub_plan(_hub, remaining, _depot_here?, _room) when remaining <= 0, do: {:error, :done}

  def hub_plan(hub, remaining, depot_here?, room) do
    node_items = Settler.node_items(hub)

    options =
      for group <- PathData.improvement_groups(hub.id),
          needs_no_other?(group),
          improvement = Settler.tier(group, 0),
          takes = room.(group.settlerAvenueTypeEnum),
          takes == :all or takes > 0,
          do:
            option(
              hub,
              group,
              improvement,
              if(takes == :all, do: remaining, else: min(remaining, takes))
            )

    # A group with no depot creature (id 0) cannot be built anywhere.
    here = Enum.filter(options, &(&1.depot > 0 and depot_here?.(&1.depot)))
    buildable = Enum.filter(here, fn o -> Enum.all?(o.costs, fn {item, _} -> item in node_items end) end)

    cond do
      options == [] ->
        {:error, :no_improvement}

      here == [] ->
        {:error, :no_depot}

      buildable == [] ->
        closest = Enum.min_by(here, fn o -> {length(missing_items(o, node_items)), total_cost(o)} end)
        {:error, {:no_resource_nodes, missing_items(closest, node_items)}}

      true ->
        best = Enum.min_by(buildable, fn o -> {total_cost(o) * o.builds, o.builds, o.group.id} end)
        {:ok, Map.put(best, :node_creatures, Map.new(best.costs, fn {item, _} -> {item, PathData.resource_node(item)} end))}
    end
  end

  @doc """
  The room in each avenue of a hub for a player with the mission `progress` (nil: none saved), for `hub_plan/4`:
  points up to the avenue's maximum, `:all` for one without a maximum (`Settler.fill_avenue/4`).
  """
  @spec hub_room(map(), map() | nil) :: (non_neg_integer() -> integer() | :all)
  def hub_room(hub, progress) do
    maxima = Settler.avenue_maxima(hub)
    filled = if progress, do: Settler.avenues(progress, hub), else: {0, 0, 0}

    fn avenue ->
      case elem(maxima, avenue) do
        0 -> :all
        maximum -> maximum - elem(filled, avenue)
      end
    end
  end

  defp option(hub, group, improvement, remaining) do
    contribution = Settler.contribution(group, 0)

    %{
      group: group,
      tier: 0,
      costs: Settler.costs(hub, improvement),
      contribution: contribution,
      builds: ceil(remaining / contribution),
      depot: group.creature2IdDepot
    }
  end

  # The zone refuses a group whose outpost does not stand (`Settler.outpost_ready?/3`), and a plan is one build.
  defp needs_no_other?(group), do: Settler.outpost_ready?(group, %{}, 0)

  defp total_cost(o), do: o.costs |> Enum.map(&elem(&1, 1)) |> Enum.sum()
  defp missing_items(o, node_items), do: for({item, _} <- o.costs, item not in node_items, do: item)

  # -- civil service (Mayor 25) -------------------------------------------------------------

  @doc """
  The builds that complete a civil service mission: a build at a depot within `Settler.mayor_bits/2`'s
  range of a task's place sets that task's bit, whichever improvement it is. `flags` are the bits already
  set, `spawns` the world's spawns by creature (`Knowledge.spawns/1`), `episode_hubs` the hubs of the
  episode's hub missions (the server places resource nodes for those only).

  `{:ok, steps}`, each step `%{depot, position, group, tier, costs, node_creatures, bits}` (a build
  plan as `hub_plan/3` makes, at a depot spawn, and the task bits it sets), chosen greedily by the bits
  they set; or `{:error, {:uncovered, bits}}` when some missing task has no depot with an improvement the
  zone's nodes can pay for; `{:error, :done}` when no task is missing.
  """
  @spec mayor_plan(map(), non_neg_integer(), map(), [non_neg_integer()]) :: {:ok, [map()]} | {:error, term()}
  def mayor_plan(row, flags, spawns, episode_hubs) do
    missing = for i <- task_bits(row), band(flags, bsl(1, i)) == 0, do: i

    if missing == [] do
      {:error, :done}
    else
      candidates = mayor_candidates(row, spawns, episode_hubs, missing)
      cover(missing, candidates, [])
    end
  end

  # The tasks of a PathSettlerMayor row: the bits whose text is set (the client lists those).
  defp task_bits(%{objectId: id}) do
    case PathData.row(:mayor, id) do
      nil -> []
      mayor -> for i <- 0..7, Map.get(mayor, :"localizedTextId0#{i}", 0) != 0, do: i
    end
  end

  defp mayor_candidates(row, spawns, episode_hubs, missing) do
    for {creature, list} <- spawns,
        groups = PathData.improvement_groups_for_depot(creature),
        groups != [],
        sp <- list,
        bits = Enum.filter(Settler.mayor_bits(row, sp.position), &(&1 in missing)),
        bits != [],
        step = cheapest_build(groups, episode_hubs),
        do: Map.merge(step, %{depot: creature, position: sp.position, bits: bits})
  end

  # The cheapest first-tier build, over the groups of a depot, that the nodes of the episode's hubs pay for.
  defp cheapest_build(groups, episode_hubs) do
    options =
      for group <- groups,
          group.pathSettlerHubId in episode_hubs,
          needs_no_other?(group),
          hub = PathData.row(:settler_hub, group.pathSettlerHubId),
          improvement = Settler.tier(group, 0),
          o = option(hub, group, improvement, 1),
          Enum.all?(o.costs, fn {item, _} -> item in Settler.node_items(hub) end),
          do: o

    case options do
      [] ->
        nil

      _ ->
        best = Enum.min_by(options, &{total_cost(&1), &1.group.id})
        Map.put(best, :node_creatures, Map.new(best.costs, fn {item, _} -> {item, PathData.resource_node(item)} end))
    end
  end

  defp cover([], _candidates, steps), do: {:ok, Enum.reverse(steps)}

  defp cover(missing, candidates, steps) do
    useful = Enum.map(candidates, fn c -> {c, Enum.filter(c.bits, &(&1 in missing))} end)

    case Enum.max_by(useful, fn {_c, bits} -> length(bits) end, fn -> nil end) do
      nil -> {:error, {:uncovered, missing}}
      {_c, []} -> {:error, {:uncovered, missing}}
      {c, bits} -> cover(missing -- bits, candidates, [%{c | bits: bits} | steps])
    end
  end

  # -- project (Infrastructure 21) -------------------------------------------------------------

  @doc """
  The rounds that complete a project mission: each round collects the project's resource units (one stack
  per activation, up to each resource's maximum stack) and turns them in at the project's depot builder,
  which adds the stacks to the mission (`Zone.PathHooks`). `flags` is the mission's count so far.

  `{:ok, %{resources: [%{index, creatures, max}], per_round, rounds, depot}}`, or `{:error, :done}`,
  `{:error, :no_resources}` (no resource creature is known for the project) or `{:error, :no_depot}`.
  """
  @spec project_plan(map(), non_neg_integer(), (non_neg_integer() -> boolean())) :: {:ok, map()} | {:error, atom()}
  def project_plan(row, flags, depot_here?) do
    remaining = BezgelorWorld.Path.Missions.needed_for(row) - flags

    case Settler.project(row) do
      _ when remaining <= 0 ->
        {:error, :done}

      nil ->
        {:error, :no_resources}

      %{resources: []} ->
        {:error, :no_resources}

      %{resources: resources, depot: depot} ->
        if depot > 0 and depot_here?.(depot) do
          resources =
            for {i, creatures, _spell, max} <- resources,
                do: %{index: i, creatures: creatures, max: max}

          per_round = resources |> Enum.map(& &1.max) |> Enum.sum()
          {:ok, %{resources: resources, per_round: per_round, rounds: ceil(remaining / per_round), depot: depot}}
        else
          {:error, :no_depot}
        end
    end
  end

  # -- public safety (Sheriff 26) --------------------------------------------------------------

  @doc """
  The quests of a public safety mission that are not done and the ones among them a lone player can do:
  `%{quests: [id], solo: [id]}`. The server sets a task's bit when the quest is completed while the mission
  is open (`PathHooks.quests_changed/5`), or when a Settler who has done it enters the zone (`entered/3`), so there is nothing to drive but the quests; a "[GROUP 2+]" quest is
  one the bot never takes (`Bot.group_quest?/1`). `done` is the set of quest ids already completed.
  """
  @spec sheriff_quests(map(), (non_neg_integer() -> boolean()), (non_neg_integer() -> boolean())) :: %{quests: [non_neg_integer()], solo: [non_neg_integer()]}
  def sheriff_quests(%{objectId: id}, done?, group?) do
    quests =
      case PathData.row(:sheriff, id) do
        nil -> []
        row -> for i <- 0..7, q = Map.get(row, :"quest2IdSheriff0#{i}", 0), q > 0, not done?.(q), do: q
      end

    %{quests: quests, solo: Enum.reject(quests, group?)}
  end

  @doc "Why a hub, civil service or project mission cannot be played, in words for a report."
  @spec describe_gap(non_neg_integer(), term()) :: String.t()
  def describe_gap(mission, :no_improvement), do: "path mission #{mission}: the hub has no first-tier improvement"
  def describe_gap(mission, :no_depot), do: "path mission #{mission}: no depot of the hub stands in this world"

  def describe_gap(mission, {:no_resource_nodes, items}) do
    "path mission #{mission}: server gap, every first-tier improvement costs resource item(s) " <>
      "#{inspect(items)} that no node in the zone gives (no resource node is known for the item)"
  end

  def describe_gap(mission, :no_resources) do
    "path mission #{mission}: server gap, no resource creature is known for the project, " <>
      "so nothing can be collected and turned in"
  end

  def describe_gap(mission, {:group_quests, quests}) do
    "path mission #{mission}: public safety quest(s) #{inspect(quests)} are group quests; the bot plays alone and " <>
      "takes none (the server credits the mission when the quest is completed while it is open)"
  end

  def describe_gap(mission, {:uncovered, bits}) do
    "path mission #{mission}: server gap, civil service task(s) #{inspect(bits)} have no depot whose improvement " <>
      "the zone's resource nodes can pay for (nodes are placed for the episode's hubs, for each item with a known node)"
  end

  defp visit_order([], _from, acc), do: Enum.reverse(acc)

  defp visit_order(nodes, from, acc) do
    next = Enum.min_by(nodes, &distance(&1.position, from))
    visit_order(List.delete(nodes, next), next.position, [next | acc])
  end

  defp distance({a, _, c}, {x, _, z}), do: :math.sqrt((a - x) ** 2 + (c - z) ** 2)
end
