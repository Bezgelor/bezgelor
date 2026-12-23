defmodule BezgelorWorld.Housing.Plugs do
  @moduledoc """
  What a plug is, beyond its HousingPlugItem row (pure; the zone side is
  `BezgelorWorld.Zone.HousingPlugs`, the payment `Housing.PlugPayment`).

  ## Harvest plugs

  Four plug lines are gathering nodes on the plot: Mineral Deposit (Mining),
  Relic Excavation (Relic Hunter), Thicket (Survivalist) and Garden (Farmer),
  each in tiers 1-4 and an Elite (tier 5) version. The client's plug worlds
  (`worldIdPlug00..03`) hold their nodes, and no server-side table has those
  positions, so the node set is **designed**: a ring of harvest nodes of the
  tier's gathering creature around the plot's anchor (`anchor/3`), with the
  creature and display info per tier in `@nodes`. The nodes are ordinary
  HarvestUnit entities: the harvest flow, yields and tradeskill XP are
  `BezgelorWorld.Zone.Harvest`'s.

  ## Units on the cell's props

  Some plugs draw a prop in their plug world's cell that the player uses, and
  the client looks for a unit there. A finished plug of these stands that unit
  on the prop (`prop_unit/2`, `prop_unit_spawns/5`), drawn with a display of
  its own, as the cell already draws the prop:

    * **Crafting stations.** The Crafting Kiosk (92) and the BBQ Pit (93, and
      its internal Tier One, 5) draw a crafting table and a grill. The client
      opens its crafting windows near a unit whose Creature2
      `tradeSkillIdStation` serves one of the player's tradeskills
      (`CraftingLib.IsAtCraftingStation`), and the server's craft check wants
      that unit too (`BezgelorWorld.Crafting`): the Crafting Station 23172 (any
      tradeskill) on the kiosk's table, the Cooking Grill 6999 (Cooking) on the
      pit's grill, both Simple objects (entity type 10, as the cities' stations
      are) drawn as the invisible man.
    * **The Wishing Well** (213) draws a fountain 17 m across in its cell, with
      a column 15 m high in its middle. The Wishing Well unit 39042, a
      NonPlayer unit whose use shows the wish bar
      (`BezgelorWorld.Scripts.Housing.WishingWell`), stands at eight places
      around the inside of the rim, over the water, drawn as the invisible man,
      so that wherever the player stands at the rim one is a few metres away
      with nothing between them, within the use's 5 m (Spell4 116) (designed).
      A single unit in the middle was used from part of the rim only in the
      client.

  ## Prices (HousingContributionInfo)

  A plug's cost is its `housingContributionInfoId00..04` rows: a **Money** row
  (type 1) is `contributionPointRequirement` copper credits, a **Renown** row
  (type 3) that much renown, an **Item** row (type 2) a requirement in points
  that the client's `ClientHousingPlugUpdate` pays with items of up to five
  tiers (`item2IdTier00..04`, each worth `contributionPointValueTier00..04`
  points; the message's five times five counts are the slot's tier counts),
  and a **War Coins** row (type 4) is only for warplot plugs. The upkeep cost
  of a plug that needs repair is its `housingContributionInfoIdUpkeepCost00..04`.

  ## Upkeep

  A plug with `housingUpkeepTypeEnum` 1 and an `upkeepTime` (days) decays that
  long after it was built or last repaired: its nodes stop spawning and the
  client shows it as needing repair until the upkeep cost is paid.
  """

  import Bitwise

  alias BezgelorData.Housing, as: Data
  alias BezgelorWorld.CreatureProperties

  # plug id => {kind, tier}. HousingPlugItem names: "Mineral Deposit Tier 1..4",
  # "Elite Mineral Deposit", ... (checked against the table in the tests).
  @harvest %{
    25 => {:mining, 1},
    26 => {:mining, 2},
    27 => {:mining, 3},
    44 => {:mining, 4},
    517 => {:mining, 5},
    28 => {:relic, 1},
    66 => {:relic, 1},
    30 => {:relic, 2},
    31 => {:relic, 3},
    46 => {:relic, 4},
    518 => {:relic, 5},
    100 => {:survivalist, 1},
    121 => {:survivalist, 2},
    122 => {:survivalist, 3},
    123 => {:survivalist, 4},
    520 => {:survivalist, 5},
    8 => {:garden, 1},
    17 => {:garden, 2},
    41 => {:garden, 3},
    42 => {:garden, 4},
    519 => {:garden, 5}
  }

  # {Creature2 id, Creature2DisplayInfo id} of a tier's node (the first
  # Creature2DisplayGroupEntry of its display group); designed, see the moduledoc.
  @nodes %{
    mining: %{1 => {18_563, 27_356}, 2 => {20_408, 23_825}, 3 => {24_681, 27_366}, 4 => {32_041, 27_374}, 5 => {32_043, 27_352}},
    relic: %{1 => {26_369, 25_967}, 2 => {27_265, 26_948}, 3 => {27_267, 26_960}, 4 => {31_811, 26_971}, 5 => {31_816, 26_982}},
    survivalist: %{1 => {24_861, 24_914}, 2 => {27_281, 27_645}, 3 => {29_522, 27_661}, 4 => {29_518, 27_658}, 5 => {29_544, 27_673}}
  }

  # Garden plug: a 3 x 2 grid of plantable ground units, 5 m apart.
  @garden_ground 5_086
  @garden_ground_display 22_418
  @garden_ground_health 135
  @garden_ground_faction 994
  @garden_rows 2
  @garden_cols 3
  @garden_spacing 5.0

  @invisible_display 21_780

  # The Wishing Well's places: eight around the fountain's centre (its prop's place in the cell), 5.5 m
  # out (inside the rim, which is 6.2 m out at its narrowest and 8.3 m at its widest; the column's foot
  # is 4.4 m out) and 1 m up (the water's level there), each facing out.
  @well_centre {-0.26, 0.05}
  @well_places (for i <- 0..7 do
                  {cx, cz} = @well_centre
                  a = i * :math.pi() / 4

                  {{Float.round(cx + 5.5 * :math.sin(a), 3), 1.0,
                    Float.round(cz + 5.5 * :math.cos(a), 3)}, Float.round(a, 3)}
                end)

  # Plug world (HousingPlugItem worldIdPlug00..03) => the unit it stands on its cell's prop: its
  # Creature2, its offset {dx, dy, dz} from the cell's centre and ground and its yaw (the prop's position
  # and yaw in the world's area props; the cell is not turned for the plug's facing, so the offset is
  # not either), or `places: [{offset, yaw}]` for a unit stood at several places, the EntityType it is
  # sent as (its Creature2 CreationTypeEnum) and the display it is drawn with (the cell already draws
  # the prop).
  @prop_units %{
    # Crafting Kiosk: "Crafting Station - Non-Hub - PHC" (tradeSkillIdStation any) on
    # PRP_Tradeskill_GenericTable_000 (prop 1222399).
    1366 => %{
      kind: :station,
      creature_id: 23_172,
      offset: {2.09, 0.0, 2.71},
      yaw: 0.491,
      entity_type: 10,
      display_info: @invisible_display
    },
    # BBQ Pit and BBQ Pit Tier One: the Cooking Grill, described "crafting hobby TSCooking Workbench
    # (Housing) BBQ Pit" (tradeSkillIdStation 2, Cooking), on PRP_Marauder_BBQ_000 (prop 1100826).
    589 => %{
      kind: :station,
      creature_id: 6_999,
      offset: {0.89, 0.0, 2.73},
      yaw: 1.842,
      entity_type: 10,
      display_info: @invisible_display
    },
    # Wishing Well: "Housing - 1x1 Wishing Well - The Wishing Well - JAP" (Activate 116, 10 m) on
    # PRP_Well_WishingWell_000 (prop 2342389, at -0.26, 0, 0.05), at eight places inside its rim.
    1787 => %{
      kind: :wishing_well,
      creature_id: 39_042,
      places: @well_places,
      entity_type: 0,
      display_info: @invisible_display
    }
  }

  @ring_radius 6.0
  @node_count 4
  # Where plot anchors sit around the residence entrance (designed).
  @anchor_radius 14.0
  @anchor_spread :math.pi() * 2 / 9
  @interior_limit -10_000.0

  @upkeep_decay 1
  @seconds_per_day 86_400

  @type kind :: :mining | :relic | :survivalist | :garden

  # -- harvest plugs --------------------------------------------------------------------

  @doc "`{kind, tier}` of a harvest plug (mining, relic, survivalist, garden), or nil."
  @spec harvest(non_neg_integer() | map()) :: {kind(), 1..5} | nil
  def harvest(%{id: id}), do: harvest(id)
  def harvest(plug_id) when is_integer(plug_id), do: Map.get(@harvest, plug_id)
  def harvest(_), do: nil

  @doc "The harvest plug ids."
  def harvest_plug_ids, do: Map.keys(@harvest)

  @doc """
  The nodes of a harvest plug as spawn definitions around `anchor` (the shape
  of `creature_spawns.json`, flagged `designed` and carrying `housing:
  %{residence_id, plot, plug_id, kind}`): HarvestUnits (entity type 5).
  """
  @spec node_spawns(non_neg_integer(), non_neg_integer(), non_neg_integer(), {number(), number(), number()}) :: [map()]
  def node_spawns(residence_id, plot_index, plug_id, anchor, socket_id \\ 0)

  def node_spawns(residence_id, plot_index, plug_id, {ax, ay, az}, socket_id) do
    case harvest(plug_id) do
      nil ->
        []

      {:garden, tier} ->
        housing = %{residence_id: residence_id, plot: plot_index, plug_id: plug_id, kind: :garden, tier: tier}

        # Each ground has its own slot: a sowing is stored under "plot:slot" (Zone.HousingPlugs).
        for row <- 0..(@garden_rows - 1), col <- 0..(@garden_cols - 1) do
          housing = Map.put(housing, :slot, row * @garden_cols + col)

          %{
            entity_type: 35,
            creature_id: @garden_ground,
            socket_id: socket_id,
            health: @garden_ground_health,
            quest_checklist_idx: 0,
            position: [ax + (col - 1) * @garden_spacing, ay * 1.0, az + (row - 0.5) * @garden_spacing],
            rotation: {0.0, 0.0, 0.0},
            area_id: 0,
            display_info: @garden_ground_display,
            outfit_info: 0,
            faction1: @garden_ground_faction,
            faction2: @garden_ground_faction,
            respawn_time_ms: 0,
            patrol_path_id: nil,
            designed: true,
            housing: housing
          }
        end

      {kind, tier} ->
        count = @node_count

        for i <- 0..(count - 1) do
          {creature_id, display_info} = node(kind, tier, i)
          angle = i * 2 * :math.pi() / count

          %{
            entity_type: 5,
            creature_id: creature_id,
            quest_checklist_idx: 0,
            position: [ax + :math.cos(angle) * @ring_radius, ay * 1.0, az + :math.sin(angle) * @ring_radius],
            rotation: {angle, 0.0, 0.0},
            area_id: 0,
            display_info: display_info,
            outfit_info: 0,
            # No faction of our own: the node has its Creature2 faction ("Mining Node" 876, "Tree Node"
            # 995, "Relic Node" 996), as a captured node does; the client accepts a gathering tool only
            # on a node of its tradeskill's faction.
            respawn_time_ms: 0,
            patrol_path_id: nil,
            designed: true,
            stat_overrides: node_stats(creature_id),
            housing: %{residence_id: residence_id, plot: plot_index, plug_id: plug_id, kind: kind, tier: tier}
          }
        end
    end
  end

  defp node(kind, tier, _i), do: @nodes |> Map.fetch!(kind) |> Map.fetch!(tier)

  # The Health (stat 0) and Level (stat 10) a gathering node is sent with, as every captured node has
  # them: a HarvestUnit without them is sent as a plain entity with no health
  # (`ServerEntityCreate.from_creature/1`), which the client draws dead, lying on the ground, and
  # plays no gathering animation on. The values are the creature's own: a level of its Creature2
  # minLevel..maxLevel and its BaseHealth there, what the zone computes for a node without them.
  defp node_stats(creature_id) do
    level = CreatureProperties.level(creature_id) || 1

    [
      %{stat_id: 0, value: CreatureProperties.max_health(creature_id, level) / 1},
      %{stat_id: 10, value: level / 1}
    ]
  end

  # -- units on the cell's props ------------------------------------------------------

  @doc """
  The unit a plug at `facing` (0..3) stands on its cell's prop: `%{kind, creature_id, offset: {dx,
  dy, dz}, yaw, entity_type, display_info}` (or `places: [{offset, yaw}]` instead of `offset` and
  `yaw` for a unit stood at several places) when the plug's world at that facing
  (`worldIdPlug00..03`) holds one, else nil.
  """
  @spec prop_unit(map() | non_neg_integer() | nil, integer()) :: map() | nil
  def prop_unit(plug_id, facing) when is_integer(plug_id),
    do: prop_unit(Data.plug(plug_id), facing)

  def prop_unit(%{} = plug, facing) when facing in 0..3 do
    with world when is_integer(world) <- Map.get(plug, :"worldIdPlug0#{facing}"),
         %{} = unit <- Map.get(@prop_units, world) do
      unit
    else
      _ -> nil
    end
  end

  def prop_unit(_plug, _facing), do: nil

  @doc "The plug worlds that hold a unit on a prop."
  def prop_unit_worlds, do: Map.keys(@prop_units)

  @doc """
  The prop unit of a plug on plot `plot_index` (`prop_unit/2`) as spawn definitions, one for each of
  its places: at `anchor` (the plot's centre and ground, `anchor/3`) plus the place's offset, sent
  as its entity type and drawn with its display, with no AI (`plain`), carrying `housing:
  %{residence_id, plot, plug_id, kind}`. `[]` for a plug without one.
  """
  @spec prop_unit_spawns(
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer(),
          integer(),
          {number(), number(), number()}
        ) :: [map()]
  def prop_unit_spawns(residence_id, plot_index, plug_id, facing, {ax, ay, az}) do
    case prop_unit(plug_id, facing) do
      %{} = unit ->
        for {{dx, dy, dz}, yaw} <- places(unit) do
          %{
            entity_type: unit.entity_type,
            creature_id: unit.creature_id,
            quest_checklist_idx: 0,
            position: [ax + dx, ay + dy, az + dz],
            rotation: {yaw, 0.0, 0.0},
            area_id: 0,
            display_info: unit.display_info,
            outfit_info: 0,
            respawn_time_ms: 0,
            patrol_path_id: nil,
            designed: true,
            plain: true,
            housing: %{
              residence_id: residence_id,
              plot: plot_index,
              plug_id: plug_id,
              kind: unit.kind
            }
          }
        end

      nil ->
        []
    end
  end

  # Where a prop unit stands: its one place, or each of its places.
  defp places(%{places: places}), do: places
  defp places(%{offset: offset, yaw: yaw}), do: [{offset, yaw}]

  @doc """
  The anchor (world position) of plot `index` of property `property_id`: the
  centre its harvest ring is drawn around. First `config :bezgelor_world,
  :housing_plot_anchors, %{{property, index} => {x, y, z}}`; then the centre of
  the plot's WorldSocket rectangle (`BezgelorData.Housing.plot_socket/1`: the
  socket of the plot's HousingPlotInfo row, on the ground of the plot); a plot
  without a socket gets a **designed** place on an arc 14 m in front of the
  property's entrance, one every 40 degrees.
  """
  @spec anchor(non_neg_integer(), non_neg_integer(), map() | nil) :: {float(), float(), float()}
  def anchor(property_id, index, entrance \\ nil) do
    case Map.get(Application.get_env(:bezgelor_world, :housing_plot_anchors, %{}), {property_id, index}) do
      {_, _, _} = position -> position
      nil -> socket_anchor(property_id, index) || arc_anchor(property_id, index, entrance)
    end
  end

  # HousingPlantSeed (effect 135) plant id => {sprouting, adolescent, harvestable Creature2, growth minutes}.
  @plants %{
    1 => {28_683, 28_703, 19_814, 80},
    2 => {28_673, 28_693, 20_128, 25},
    3 => {28_679, 28_699, 5_096, 30},
    4 => {28_674, 28_694, 25_897, 30},
    5 => {28_678, 28_698, 25_898, 35},
    6 => {28_677, 28_697, 25_899, 60},
    7 => {28_676, 28_696, 25_901, 25},
    8 => {28_675, 28_695, 25_900, 20},
    9 => {28_680, 28_700, 27_930, 35},
    10 => {28_681, 28_701, 27_953, 60},
    11 => {28_682, 28_702, 27_961, 40},
    12 => {28_684, 28_704, 27_967, 40},
    13 => {28_686, 28_706, 27_975, 90},
    14 => {28_685, 28_705, 28_013, 65},
    15 => {28_688, 28_708, 28_015, 80},
    16 => {28_687, 28_707, 28_019, 60},
    17 => {28_690, 28_710, 28_022, 120},
    18 => {28_689, 28_709, 28_027, 90},
    19 => {28_691, 28_711, 28_031, 55},
    20 => {28_692, 28_712, 28_034, 105}
  }

  @doc "`{[sprouting, adolescent, harvestable], growth ms}` of a seed's plant id, or nil."
  @spec plant(non_neg_integer()) :: {[pos_integer()], pos_integer()} | nil
  def plant(id) do
    with {sprout, young, ripe, minutes} <- Map.get(@plants, id), do: {[sprout, young, ripe], minutes * 60_000}
  end

  @doc "The stage (0 sprouting, 1 adolescent, 2 harvestable) of a plant `elapsed` ms after sowing, and ms to the next."
  @spec stage(pos_integer(), non_neg_integer()) :: {0..2, non_neg_integer()}
  def stage(total, elapsed) when elapsed >= total, do: {2, 0}
  def stage(total, elapsed) when elapsed * 2 >= total, do: {1, total - elapsed}
  def stage(total, elapsed), do: {0, div(total + 1, 2) - elapsed}

  @doc "The plant at `stage` standing on a garden ground unit (its spawn): only the harvestable one (2) can be gathered, then it is gone."
  @spec grown_spawn(map(), pos_integer(), 0..2) :: map()
  def grown_spawn(ground, creature, stage \\ 2) do
    %{
      ground
      | entity_type: if(stage == 2, do: 5, else: 0),
        creature_id: creature,
        display_info: 0,
        housing: Map.merge(ground.housing, %{kind: if(stage == 2, do: :plant, else: :growing), ground: ground})
    }
    # Not the ground's faction: the plant has its Creature2 faction ("Farming Node" 994 when grown).
    |> Map.drop([:socket_id, :health, :faction1, :faction2])
    |> then(&if(stage == 2, do: Map.put(&1, :stat_overrides, node_stats(creature)), else: &1))
  end

  @doc "WorldSocket id of plot `index` of property `property_id`, or 0."
  @spec plot_socket_id(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def plot_socket_id(property_id, index) do
    case Enum.find(Data.plots_for_property(property_id), &(&1.housingPropertyPlotIndex == index)) do
      %{worldSocketId: id} -> id
      _ -> 0
    end
  end

  defp socket_anchor(property_id, index) do
    with %{worldSocketId: socket_id} <-
           Enum.find(Data.plots_for_property(property_id), &(&1.housingPropertyPlotIndex == index)),
         %{x_min: x0, z_min: z0, x_max: x1, z_max: z1, y: y} <- Data.plot_socket(socket_id) do
      {(x0 + x1) / 2, y, (z0 + z1) / 2}
    else
      _ -> nil
    end
  end

  defp arc_anchor(property_id, index, entrance) do
    %{position: {x, y, z}, rotation: {yaw, _, _}} =
      entrance || Data.entrance(property_id) || %{position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}}

    angle = yaw + (index - 3) * @anchor_spread
    {x + :math.sin(angle) * @anchor_radius, y, z + :math.cos(angle) * @anchor_radius}
  end

  @doc """
  Is `position` inside a house's interior? The interiors (HousingResidenceInfo's
  `worldLocation2IdInside..`) are at x and z below -20,000 in the housing world
  while the plots are within 1,024 m of (1472, 1440); a limit of -10,000 on
  both separates them (designed).
  """
  @spec interior?({number(), number(), number()}) :: boolean()
  def interior?({x, _y, z}), do: x < @interior_limit and z < @interior_limit
  def interior?(_), do: false

  # -- prices ---------------------------------------------------------------------------

  @typedoc """
  One cost slot: `%{slot, contribution_id, kind (:money | :item | :renown |
  :war_coins), requirement, items: [{item_id, points}] (by tier)}`.
  """
  @type slot :: %{slot: 0..4, contribution_id: pos_integer(), kind: atom(), requirement: non_neg_integer(), items: [{non_neg_integer(), non_neg_integer()}]}

  @doc "The cost slots of a plug (its placement cost)."
  @spec cost(map()) :: [slot()]
  def cost(plug), do: slots(plug, :housingContributionInfoId0)

  @doc "The cost slots of a plug's repair (its upkeep cost)."
  @spec upkeep_cost(map()) :: [slot()]
  def upkeep_cost(plug), do: slots(plug, :housingContributionInfoIdUpkeepCost0)

  defp slots(plug, prefix) do
    for i <- 0..4,
        id = Map.get(plug, :"#{prefix}#{i}", 0),
        is_integer(id) and id > 0,
        %{} = info <- [Data.contribution(id)] do
      %{
        slot: i,
        contribution_id: id,
        kind: kind(info.housingContributionTypeId),
        requirement: info.contributionPointRequirement,
        items:
          for(
            t <- 0..4,
            item = Map.get(info, :"item2IdTier0#{t}", 0),
            item > 0,
            do: {item, Map.get(info, :"contributionPointValueTier0#{t}", 0)}
          )
      }
    end
  end

  defp kind(1), do: :money
  defp kind(2), do: :item
  defp kind(3), do: :renown
  defp kind(4), do: :war_coins
  defp kind(_), do: :unknown

  @doc """
  What paying `slots` takes, from the client's `contributions` (five lists of
  five tier counts, slot by slot): `{:ok, %{money: %{currency_type => amount},
  items: %{item_id => count}}}`, or `{:error, :war_coins | :short}` when a
  slot can't be paid (an item slot's counts worth fewer points than required,
  or counting an item the slot doesn't accept).

  An item slot the client sent no counts for is paid with the slot's first
  tier (designed, for GM and scripted placement): enough of that item to
  reach the requirement.
  """
  @spec charges([slot()], [[non_neg_integer()]] | nil) :: {:ok, %{money: map(), items: map()}} | {:error, :war_coins | :short}
  def charges(slots, contributions) do
    Enum.reduce_while(slots, {:ok, %{money: %{}, items: %{}}}, fn slot, {:ok, acc} ->
      case charge(slot, tier_counts(contributions, slot.slot)) do
        {:ok, {:money, currency, amount}} ->
          {:cont, {:ok, update_in(acc.money, &Map.update(&1, currency, amount, fn a -> a + amount end))}}

        {:ok, {:items, items}} ->
          {:cont, {:ok, update_in(acc.items, fn m -> Enum.reduce(items, m, fn {i, n}, m -> Map.update(m, i, n, &(&1 + n)) end) end)}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
  end

  defp tier_counts(contributions, slot) when is_list(contributions), do: contributions |> Enum.at(slot, []) |> List.wrap()
  defp tier_counts(_, _), do: []

  # Credits are CurrencyType 1, renown 2 (BezgelorDb.Inventory.currency_field/1).
  defp charge(%{kind: :money, requirement: amount}, _counts), do: {:ok, {:money, 1, amount}}
  defp charge(%{kind: :renown, requirement: amount}, _counts), do: {:ok, {:money, 2, amount}}
  defp charge(%{kind: :war_coins}, _counts), do: {:error, :war_coins}
  defp charge(%{kind: :unknown}, _counts), do: {:ok, {:items, []}}

  defp charge(%{kind: :item, requirement: need, items: items}, counts) do
    given = for {{item, points}, n} <- Enum.zip(items, Enum.map(counts, &max(&1, 0))), n > 0, do: {item, points, n}

    cond do
      Enum.any?(Enum.drop(counts, length(items)), &(&1 > 0)) ->
        {:error, :short}

      given == [] ->
        case items do
          [{item, points} | _] when points > 0 -> {:ok, {:items, [{item, div(need + points - 1, points)}]}}
          _ -> {:ok, {:items, []}}
        end

      Enum.sum(for {_, points, n} <- given, do: points * n) >= need ->
        {:ok, {:items, for({item, _, n} <- given, do: {item, n})}}

      true ->
        {:error, :short}
    end
  end

  @doc "The money of a plug's placement as `[{currency_type, amount}]` (items aside): what the vendor lists."
  @spec money(map()) :: [{pos_integer(), non_neg_integer()}]
  def money(plug) do
    for %{kind: kind, requirement: amount} <- cost(plug), kind in [:money, :renown], do: {if(kind == :money, do: 1, else: 2), amount}
  end

  @doc "The credits a plug costs, as the vendor list's single cost value (u32, capped)."
  @spec list_price(map()) :: non_neg_integer()
  def list_price(plug) do
    credits = for({1, amount} <- money(plug), do: amount) |> Enum.sum()
    min(credits, 0xFFFF_FFFF)
  end

  # -- upkeep ---------------------------------------------------------------------------

  @doc """
  The upkeep of a plug as `%{seconds: n}` when it decays (HousingUpkeepType 1,
  `upkeepTime` days), else nil. `config :bezgelor_world, :housing_upkeep_seconds`
  overrides the period (tests, a faster server).
  """
  @spec upkeep(map()) :: %{seconds: pos_integer()} | nil
  def upkeep(%{housingUpkeepTypeEnum: @upkeep_decay, upkeepTime: days}) when is_number(days) and days > 0 do
    seconds = Application.get_env(:bezgelor_world, :housing_upkeep_seconds) || trunc(days * @seconds_per_day)
    %{seconds: seconds}
  end

  def upkeep(_), do: nil

  @doc "Is the plug internal (HousingPlugItem flag 0x2: upgrades and defaults)?"
  def internal?(%{flags: flags}), do: (flags &&& 0x2) != 0
  def internal?(_), do: false

  # -- neighbour splits -----------------------------------------------------------------

  @doc """
  The owner's share (percent) of a neighbour's harvest for a residence's
  split setting (`HousingRemodel` dropdowns): 0 -> 100 (the owner keeps
  everything), 1 -> 75, 2 -> 50, 3 -> 25, 4 -> 0; garden only: 5 -> owner
  only (`:forbidden`, neighbours may not harvest).
  """
  @spec owner_share(:harvest | :garden, non_neg_integer()) :: 0..100 | :forbidden
  def owner_share(:garden, 5), do: :forbidden
  def owner_share(_, value) when value in 0..4, do: Enum.at([100, 75, 50, 25, 0], value)
  def owner_share(_, _), do: 100

  @doc """
  Split `drops` (`%{item_id, count, ...}`) between the owner and the harvester:
  `{for_harvester, for_owner}` where the owner's part is `[{item_id, count}]`.
  The owner gets the share rounded down per item (designed), so a neighbour
  never ends up with less than its share.
  """
  @spec split([map()], 0..100) :: {[map()], [{non_neg_integer(), pos_integer()}]}
  def split(drops, 0), do: {drops, []}

  def split(drops, percent) do
    {mine, owner} =
      Enum.reduce(drops, {[], []}, fn
        %{kind: :item, item_id: item, count: count} = drop, {mine, owner} ->
          to_owner = div(count * percent, 100)

          mine = if count - to_owner > 0, do: [%{drop | count: count - to_owner} | mine], else: mine
          owner = if to_owner > 0, do: [{item, to_owner} | owner], else: owner
          {mine, owner}

        drop, {mine, owner} ->
          {[drop | mine], owner}
      end)

    {Enum.reverse(mine), owner |> Enum.reverse() |> merge()}
  end

  defp merge(items) do
    items
    |> Enum.reduce(%{}, fn {i, n}, acc -> Map.update(acc, i, n, &(&1 + n)) end)
    |> Enum.sort()
  end
end
