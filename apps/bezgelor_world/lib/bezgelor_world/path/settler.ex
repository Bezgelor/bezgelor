defmodule BezgelorWorld.Path.Settler do
  @moduledoc """
  Settler missions, the rules (pure): hubs and their improvements (Hub 19),
  projects (Infrastructure 21), civil service (Mayor 25), public safety
  (Sheriff 26); caches (Scout 27) are explorer nodes. NexusForever has none.

  From the client: PathSettlerHub (missionCount, resource items),
  PathSettlerImprovementGroup (the depot creature, contributionValue +
  perTierBonusContributionValue, durationPerBundleMs, maxBundleCount, tiers),
  PathSettlerImprovement (resource costs per tier, spell4IdDisplay - the
  improvement's effect: a buff, a vendor, a mailbox...), PathSettlerInfrastructure
  (depot, resource creatures and their carry spells, maxStackCount, count),
  PathSettlerMayor (tasks at places), PathSettlerSheriff (quests). The client's
  GetNumCompleted counts a Hub's or a project's flags as a number (so a hub's
  progress is the contribution value built, up to missionCount) and the
  Mayor's and Sheriff's as checklist bits.

  Designed (docs/design/designed-values.md, "Paths"):

    * resources: Settler resource nodes ("<item> - Common Settler Resource"
      creatures, which have no spawns in the data) are placed at each hub's
      resource map places, up to twelve all over each wide one, or #{6} around each depot when it has none, some
      #{35} units away where a player can walk to (`node_places/4`);
      activating one gives one resource item, with a #{20}% chance of a
      second (any path, as the items are ordinary items;
      only Settlers see the missions); it comes back after #{60} s;
    * building a tier costs what the depot window shows (`price/5`): the tier
      and the lower ones not standing yet, from the supply satchel and the
      bags together, as the client counts them; it lasts
      durationPerBundleMs, and building it again while it stands adds a bundle
      (up to maxBundleCount); its spell4IdDisplay is the station's to give, to
      who uses it, or, where no station has it as its activation spell, is cast
      on players near the depot (within #{30} units) when built and every #{30} s
      while it stands (`SettlerStructures.cast_by_use?/2`); an effect whose
      row names no duration holds for #{35} s from each cast (`hold_ms/0`);
    * the build credits the builder's hub mission with the group's
      contribution (contributionValue + perTierBonusContributionValue x tier)
      as far as its avenue has room for it (`fill_avenue/4`), and a civil
      service task whose place is within #{15} units of the depot;
    * BuildResult codes: 0 built, 1 refused (not enough resources, no such
      tier, unknown group).
    * projects: using the builder starts one (the client offers most resource
      units only while it is not Inactive); using a resource unit adds one stack
      (up to maxStackCount) and casts its carry spell; using the builder again
      takes the stacks, credits the mission and the zone's project with them,
      and `count` stacks build it. It stands for `maxTime`, then it can be
      started again; until then the builder takes no stacks from a player whose
      own mission is done (they keep them). A resource no unit of the zone gives gets #{6} in a ring of
      #{30} units around the builder.
  """

  import Bitwise

  alias BezgelorData.Paths, as: PathData

  @hub 19
  @infrastructure 21
  @mayor 25
  @sheriff 26

  @ring_count 6
  @ring_radius 35.0
  @project_radius 30.0
  @node_respawn_ms 60_000
  @node_bonus_chance 0.20
  @buff_range 30.0
  @buff_pulse_ms 30_000
  # A pulse and a margin for a late one: whoever stays near keeps the effect, and it ends after they leave.
  @hold_ms @buff_pulse_ms + 5_000
  # Two "single use" button bars: their own button takes them away.
  @carried_bars [46_020, 46_311]
  @mayor_range 15.0

  @ok 0
  @refused 1

  def hub_type, do: @hub
  def infrastructure_type, do: @infrastructure
  def mayor_type, do: @mayor
  def sheriff_type, do: @sheriff
  def node_respawn_ms, do: BezgelorCore.TimeScale.scale_ms(:respawn, @node_respawn_ms)
  def buff_range, do: @buff_range
  def buff_pulse_ms, do: @buff_pulse_ms

  @doc """
  How long an effect holds after each cast of an improvement's spell, where its row names no duration.
  Designed (docs/design/designed-values.md, "Settler builds").
  """
  def hold_ms, do: @hold_ms

  @doc "Is this the spell of an improvement whose effect is only for those who are there (`hold_ms/0`)?"
  @spec held_spell?(non_neg_integer()) :: boolean()
  def held_spell?(spell4_id),
    do: spell4_id not in @carried_bars and PathData.improvement_spell?(spell4_id)

  def result_ok, do: @ok
  def result_refused, do: @refused

  @doc """
  How many of a resource node's item one activation gives: 1, or 2 with a
  #{round(@node_bonus_chance * 100)}% chance (a community tester's retail
  recording shows a Settler collecting two Salvaged Machine Parts from one
  node, https://youtu.be/nnWrAKr0vxw?t=73). No client table gives a rate;
  designed. `rand` returns a float in [0, 1).
  """
  @spec resource_count((-> float())) :: pos_integer()
  def resource_count(rand \\ &:rand.uniform/0), do: if(rand.() < @node_bonus_chance, do: 2, else: 1)

  @doc "Resource items of a hub (non-zero item2IdResource00-02)."
  def resource_items(hub) when is_map(hub),
    do: for(i <- 0..2, item = Map.get(hub, :"item2IdResource0#{i}", 0), item > 0, do: item)

  def resource_items(_), do: []

  @doc """
  The resource items of a hub that get gatherable nodes in a zone: each one a "Common Settler
  Resource" creature is known for (`PathData.resource_node/1`). `Zone.PathHooks` places nodes for
  these items only.
  """
  @spec node_items(map()) :: [non_neg_integer()]
  def node_items(hub) do
    hub
    |> resource_items()
    |> Enum.filter(&(is_integer(PathData.resource_node(&1))))
  end

  @doc """
  Where a hub's resource nodes go: its resource map places (WorldLocation2), each an exact place or an
  area of 61 to 156 m with places all over it (`BezgelorData.SettlerPlaces.area/2`), else the places round
  each of its depots that a player can walk to (`depots` maps a depot creature id to its positions), else, for a
  depot that file does not have, a ring round it (`height_fun.(x, z)` is the terrain height the ring's nodes
  stand on).
  """
  @spec node_places(map(), %{non_neg_integer() => [tuple()]}, (number(), number() -> number() | nil)) ::
          [{float(), float(), float()}]
  def node_places(hub, depots, height_fun \\ fn _x, _z -> nil end),
    do: node_places(hub, depots, height_fun, 0)

  @doc "Where the nodes for resource slot `index` (0..2) of a hub go."
  @spec node_places(map(), %{non_neg_integer() => [tuple()]}, (number(), number() -> number() | nil), 0..2) ::
          [{float(), float(), float()}]
  def node_places(hub, depots, height_fun, index) when index in 0..2 do
    places =
      for l <- 0..3,
          id = Map.get(hub, :"worldLocation2IdMapResource0#{index}Loc0#{l}", 0),
          id > 0,
          {:ok, wl} <- [BezgelorData.Store.get(:world_locations, id)],
          place <-
            BezgelorData.SettlerPlaces.area(id, index) ||
              [{wl.position0, wl.position1, wl.position2}],
          uniq: true,
          do: place

    if places != [] do
      places
    else
      for group <- PathData.improvement_groups(hub.id),
          depot <- Map.get(depots, group.creature2IdDepot, []),
          place <- places_round(group.creature2IdDepot, depot, index, @ring_radius, height_fun) do
        place
      end
      |> Enum.uniq()
    end
  end

  @doc """
  Where the resources of slot `index` of a project go: the places round its depot (`creature` at `depot`) that a player can
  walk to, else a ring as for a hub's, 30 m from it.
  """
  @spec project_places(non_neg_integer(), tuple(), 0..2, (number(), number() -> number() | nil)) ::
          [{float(), float(), float()}]
  def project_places(creature, depot, index, height_fun),
    do: places_round(creature, depot, index, @project_radius, height_fun)

  defp places_round(creature, depot, index, radius, height_fun),
    do:
      BezgelorData.SettlerPlaces.places(creature, depot, index) ||
        ring(depot, index, radius, height_fun)

  defp ring({x, y, z}, index, radius, height_fun) do
    for i <- 0..(@ring_count - 1) do
      # Rotate each resource ring by half a node interval so different
      # resources do not occupy exactly the same six positions.
      angle = 2 * :math.pi() * (i + index * 0.5) / @ring_count
      rx = x + radius * :math.cos(angle)
      rz = z + radius * :math.sin(angle)
      {rx, ground(height_fun.(rx, rz), y), rz}
    end
  end

  # A ring node stands on the terrain under it, however far below the depot that is: a depot may stand on a platform
  # (Pump Station 1 in Auroria, 26 m up), and a node at its height would hang in the air. Terrain more than 12 m over
  # the depot is a roof or a cliff: a depot inside a structure or underground (hub 128's is 258 m below the terrain)
  # keeps its own height, as does a map with no terrain.
  @ground_limit 12.0
  defp ground(terrain, depot_y) when is_number(terrain) and terrain - depot_y <= @ground_limit,
    do: terrain / 1

  defp ground(_terrain, depot_y), do: depot_y

  @doc """
  May `group` be built while `improvements` (group id => standing, as the zone keeps them) stand at
  `now`? A group with `pathSettlerImprovementGroupIdOutpostRequired` needs that group standing first:
  Vendbot 9000 (406) is built once the Invasion Point (393) stands, as a retail recording of the
  path shows. 74 groups name one.
  """
  @spec outpost_ready?(map(), map(), integer()) :: boolean()
  def outpost_ready?(group, improvements, now) do
    case Map.get(group, :pathSettlerImprovementGroupIdOutpostRequired, 0) do
      required when is_integer(required) and required > 0 ->
        match?(%{expires_at: at} when at > now, Map.get(improvements, required))

      _ ->
        true
    end
  end

  @doc "The PathSettlerImprovement row of a group's tier, or nil."
  def tier(group, tier) when tier in 0..3 do
    case Map.get(group, :"pathSettlerImprovementIdTier0#{tier}", 0) do
      0 -> nil
      id -> PathData.row(:improvement, id)
    end
  end

  def tier(_group, _tier), do: nil

  @typedoc "A tier's two prices: the first one, and the one after the hub's mission is done."
  @type price_set :: :first | :again

  @doc "Resource costs `[{item_id, count}]` of one tier in a hub, on its own (`price/5` is what a build costs)."
  @spec costs(map(), map(), price_set()) :: [{non_neg_integer(), pos_integer()}]
  def costs(hub, improvement, set \\ :first) do
    items = resource_items(hub)

    for {item, i} <- Enum.with_index(items),
        count = Map.get(improvement, count_field(set, i), 0),
        count > 0,
        do: {item, count}
  end

  defp count_field(:first, i), do: :"countResource0#{i}"
  defp count_field(:again, i), do: :"countRecontributionResource0#{i}"

  @doc """
  What building `tier` of a group costs while its tier `standing` stands (nil: none): the chosen
  tier's costs plus those of every lower tier above the standing one, as the depot window adds them
  up (SettlerImprovement:GetImprovements, WildStar64.exe 0x140681935, with the sum at 0x140684a40).

  What stands counts per group (one building, not the whole depot) and for the zone, whoever built
  it; after it has ended nothing stands and the full sum is due again. Building the standing tier
  again, or a lower one, costs that tier alone. `set` picks the price of every tier in the sum
  (`:again` once the player is done with the hub's mission, 0x1406848f0).
  """
  @spec price(map(), map(), non_neg_integer(), non_neg_integer() | nil, price_set()) ::
          [{non_neg_integer(), pos_integer()}]
  def price(hub, group, tier, standing, set \\ :first) do
    lowest = if standing, do: standing + 1, else: 0

    due =
      for t <- Enum.concat(lowest..(tier - 1)//1, [tier]),
          %{} = improvement <- [tier(group, t)],
          cost <- costs(hub, improvement, set),
          do: cost

    for item <- resource_items(hub),
        count = Enum.sum(for {^item, n} <- due, do: n),
        count > 0,
        do: {item, count}
  end

  # ---------------------------------------------------------------------------
  # A hub's three avenues: the bars of the Expansion mission window

  # Each avenue takes ten bits of the hub mission's saved state flags, above the 32 the client is sent.
  # The highest maximum in the table is 256.
  @avenue_bits 10
  @avenue_mask bsl(1, @avenue_bits) - 1
  @avenue_shift 32
  # By settlerAvenueTypeEnum (the client's SettlerAvenue_Economy 0, _Security 1, _QualityOfLife 2).
  @avenue_maxima [:maxAvenueEconomy, :maxAvenueSecurity, :maxAvenueQualityOfLife]

  @typedoc "Contribution points in a hub's avenues: economy, security, quality of life."
  @type avenues :: {non_neg_integer(), non_neg_integer(), non_neg_integer()}

  @doc "What fills each avenue of a hub (PathSettlerHub maxAvenue*); 0: the window draws no bar for it."
  @spec avenue_maxima(map()) :: avenues()
  def avenue_maxima(hub), do: @avenue_maxima |> Enum.map(&Map.get(hub, &1, 0)) |> List.to_tuple()

  @doc """
  The hub mission's saved state flags after a contribution of `n` to `avenue` (the improvement group's
  settlerAvenueTypeEnum), and what the mission counts of it: the avenue grows up to the hub's maximum and
  never falls, and points past a full one count for nothing. An avenue the hub gives no maximum has no
  bar to fill, so the mission counts all of it: the 13 hubs with no bars, and hub 180, whose only
  improvement is of such an avenue. Designed (docs/design/designed-values.md, "Settler avenue bars").
  """
  @spec fill_avenue(non_neg_integer(), map(), non_neg_integer(), non_neg_integer()) ::
          {non_neg_integer(), non_neg_integer()}
  def fill_avenue(state_flags, hub, avenue, n) when avenue in 0..2 do
    case elem(avenue_maxima(hub), avenue) do
      0 ->
        {state_flags, n}

      maximum ->
        shift = @avenue_shift + avenue * @avenue_bits
        was = state_flags |> bsr(shift) |> band(@avenue_mask)
        now = (was + n) |> min(maximum) |> max(was)
        {bxor(state_flags, bsl(bxor(was, now), shift)), now - was}
    end
  end

  def fill_avenue(state_flags, _hub, _avenue, n), do: {state_flags, n}

  # As the client's window names them (LocalizedText 133416 to 133418).
  @avenue_names {"Economy", "Security", "Quality of Life"}

  @doc """
  The chat line for a build of `n` points that adds nothing to the hub mission with this `progress`, as its
  avenue is full; nil for one that adds something. The words are ours.
  """
  @spec full_avenue_line(map(), map(), non_neg_integer(), non_neg_integer()) :: String.t() | nil
  def full_avenue_line(%{state_flags: flags}, hub, avenue, n) do
    case fill_avenue(flags, hub, avenue, n) do
      {_flags, 0} ->
        "The #{elem(@avenue_names, avenue)} bar of this Expansion is full: this build adds nothing to your mission."

      _ ->
        nil
    end
  end

  @doc """
  The avenues of a hub as its Expansion mission's window shows them to this player: what the player's own
  builds have put in each, and every one full once the mission is done. Designed
  (docs/design/designed-values.md, "Settler avenue bars").
  """
  @spec avenues(map(), map()) :: avenues()
  def avenues(%{completed: true}, hub), do: avenue_maxima(hub)

  def avenues(%{state_flags: flags}, hub) do
    maxima = avenue_maxima(hub)

    List.to_tuple(
      for avenue <- 0..2 do
        flags
        |> bsr(@avenue_shift + avenue * @avenue_bits)
        |> band(@avenue_mask)
        |> min(elem(maxima, avenue))
      end
    )
  end

  @doc "Contribution a build of `tier` makes to the hub mission."
  def contribution(group, tier),
    do:
      max(
        Map.get(group, :contributionValue, 1) +
          Map.get(group, :perTierBonusContributionValue, 0) * tier,
        1
      )

  @doc "Duration (ms) one bundle of a group lasts."
  def bundle_ms(group) do
    case Map.get(group, :durationPerBundleMs, 0) do
      ms when ms > 0 -> ms
      _ -> 300_000
    end
  end

  @doc """
  A group's standing improvement after a build at `now`: a new one lasts one
  bundle; building the standing tier again adds a bundle (up to
  maxBundleCount); another tier replaces it.
  """
  @spec built(map() | nil, map(), non_neg_integer(), non_neg_integer(), String.t()) :: map()
  def built(current, group, tier, now, builder) do
    ms = bundle_ms(group)
    max_bundles = max(Map.get(group, :maxBundleCount, 1), 1)

    case current do
      %{tier: ^tier, expires_at: at, bundles: b} = cur when at > now ->
        bundles = min(b + 1, max_bundles)
        remaining = min(at - now + ms, bundles * ms)

        %{
          cur
          | bundles: bundles,
            expires_at: now + remaining,
            owners: Enum.uniq([builder | cur.owners]) |> Enum.take(5)
        }

      _ ->
        %{group_id: group.id, tier: tier, bundles: 1, expires_at: now + ms, owners: [builder]}
    end
  end

  @doc "The civil service task bits a build at a depot at `position` completes."
  @spec mayor_bits(map(), {number(), number(), number()}) :: [non_neg_integer()]
  def mayor_bits(%{objectId: id}, {x, y, z}) do
    case PathData.row(:mayor, id) do
      nil ->
        []

      mayor ->
        for i <- 0..7,
            Map.get(mayor, :"localizedTextId0#{i}", 0) != 0,
            loc = Map.get(mayor, :"worldLocation2Id0#{i}", 0),
            loc > 0,
            {:ok, wl} <- [BezgelorData.Store.get(:world_locations, loc)],
            (wl.position0 - x) * (wl.position0 - x) + (wl.position2 - z) * (wl.position2 - z) <=
              @mayor_range * @mayor_range,
            abs(wl.position1 - y) <= 25,
            do: i
    end
  end

  @doc "The public safety bit a completed quest sets, or nil."
  def sheriff_bit(%{objectId: id}, quest_id) do
    case PathData.row(:sheriff, id) do
      nil -> nil
      sheriff -> Enum.find(0..7, &(Map.get(sheriff, :"quest2IdSheriff0#{&1}", 0) == quest_id))
    end
  end

  @doc """
  A project's row (PathSettlerInfrastructure), its builder, the stacks that build it and its resources
  `[{slot, creature_ids, spell, max_stack}]`: using one of the creatures gives a stack.
  """
  def project(%{objectId: id}) do
    case PathData.row(:infrastructure, id) do
      nil ->
        nil

      row ->
        resources =
          for {i, creatures} <- Enum.sort(PathData.project_resources(id)),
              do:
                {i, creatures, Map.get(row, :"spell4IdResource0#{i}", 0),
                 max(Map.get(row, :"maxStackCountResource0#{i}", 1), 1)}

        %{row: row, resources: resources, depot: row.creature2IdDepot, count: max(row.count, 1)}
    end
  end

  @typedoc "A project under way in a zone: `done` stacks delivered, and once built, when it ends."
  @type project_progress :: %{done: non_neg_integer(), until: integer() | nil}

  @doc """
  A builder was used with `delivered` stacks: the project starts (nil: it was not under way), grows by
  them, and stands for its row's `maxTime` once it has `count`. A standing one takes no more.
  """
  @spec deliver(project_progress() | nil, map(), non_neg_integer(), integer()) ::
          project_progress()
  def deliver(nil, project, delivered, now),
    do: deliver(%{done: 0, until: nil}, project, delivered, now)

  def deliver(%{until: nil} = progress, project, delivered, now) do
    done = min(progress.done + delivered, project.count)
    %{done: done, until: if(done >= project.count, do: now + project.row.maxTime)}
  end

  def deliver(standing, _project, _delivered, _now), do: standing

  @doc """
  Does the builder take a player's parts? Not when they would count for nothing: the project stands and the
  player's own mission is done. They keep them for when the project can be started again.
  """
  @spec takes_parts?(project_progress() | nil, %{completed: boolean()}) :: boolean()
  def takes_parts?(%{until: until}, %{completed: true}) when is_integer(until), do: false
  def takes_parts?(_progress, _mission), do: true

  @doc """
  What the client shows of a project, `{state, percent}` (0 to 100, WildStar64.exe 0x1406f033a): Inactive 0;
  Building 1, the share delivered; Built 2, the share of its time that is left.
  """
  @spec project_status(project_progress() | nil, map(), integer()) :: {0..2, float()}
  def project_status(nil, _project, _now), do: {0, 0.0}

  def project_status(%{until: nil, done: done}, project, _now),
    do: {1, 100.0 * done / project.count}

  def project_status(%{until: until}, project, now),
    do: {2, 100.0 * max(until - now, 0) / max(project.row.maxTime, 1)}
end
