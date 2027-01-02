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
      creatures) are placed at each hub's
      resource map places, or #{6} around each depot when it has none, some
      #{35} units away where a player can walk to (`node_places/4`), but for
      a zone whose captured nodes are enough; those of the captured world
      (Farside, Galeras and nine more zones) are gathered the same way.
      Who may take one, and how many it gives, is
      `BezgelorWorld.Path.SettlerNodes`; where no recording shows the number
      it is one, with a #{20}% chance of a second. A placed node comes back
      after #{60} s, a captured one after #{7} minutes;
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
      contribution (contributionValue + perTierBonusContributionValue x tier),
      and a civil service task whose place is within #{15} units of the depot;
    * BuildResult codes: 0 built, 1 refused (not enough resources, no such
      tier, unknown group).
    * projects: activating a project resource creature adds one stack (up to
      maxStackCount) and casts its carry spell; turning in at the project's
      depot builder credits the mission with the stacks and the zone's project
      with them, `count` stacks building it (ServerPathSettlerInfrastructureUpdated
      percent; Built at 100%).
  """

  alias BezgelorData.Paths, as: PathData

  @hub 19
  @infrastructure 21
  @mayor 25
  @sheriff 26

  @ring_count 6
  @ring_radius 35.0
  @project_radius 30.0
  @node_respawn_ms 60_000
  @captured_respawn_ms 420_000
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
  @doc "In how many ms a gathered node comes back: one placed round a depot, or one of the captured world."
  @spec node_respawn_ms(:placed | :captured) :: pos_integer()
  def node_respawn_ms(kind \\ :placed)
  def node_respawn_ms(:placed), do: BezgelorCore.TimeScale.scale_ms(:respawn, @node_respawn_ms)
  def node_respawn_ms(:captured), do: BezgelorCore.TimeScale.scale_ms(:respawn, @captured_respawn_ms)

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
  How many of a resource node's item one activation gives where no recording of its
  zone shows it (`SettlerNodes.count/1`): 1, or 2 with a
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
  Where a hub's resource nodes go: its resource map places (WorldLocation2
  `{id, position}`), else the places round each of its depots that a player can walk to
  (`BezgelorData.SettlerPlaces`; `depots` maps a depot creature id to its positions), else, for a depot that
  file does not have, a ring round it (`height_fun.(x, z)` is the terrain height the ring's nodes stand on).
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
          uniq: true,
          do: {wl.position0, wl.position1, wl.position2}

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

  @doc "A project's row and its resource creatures `[{index, creature_id, spell, max_stack}]`."
  def project(%{objectId: id}) do
    case PathData.row(:infrastructure, id) do
      nil ->
        nil

      row ->
        resources =
          for i <- 0..2,
              creature = Map.get(row, :"creature2IdResource0#{i}", 0),
              creature > 0,
              do:
                {i, creature, Map.get(row, :"spell4IdResource0#{i}", 0),
                 max(Map.get(row, :"maxStackCountResource0#{i}", 1), 1)}

        %{row: row, resources: resources, depot: row.creature2IdDepot, count: max(row.count, 1)}
    end
  end
end
