defmodule BezgelorData.Warplots do
  @moduledoc """
  The client's warplot tables: the properties a warplot is built on, what each plug may do in a battle, and the boss
  tokens.

  | Table | Rows | What it gives |
  |---|---|---|
  | HousingPropertyInfo | 96, 97, 98 | a warparty's own warplot (WarplotSkyMap, 1940) and the Red and Blue halves of the battle map (WarplotsMap, 1610) |
  | HousingWarplotPlugInfo | 112 | per plug: the Nano-Pak cost of its two upgrades in a battle and its abilities' spells |
  | HousingWarplotBossToken | 10 | per boss: the spell that summons it |
  | Item2 (`housingWarplotBossTokenId`) | 10 | the item of each boss token |

  The first is in `BezgelorData.Housing`; the others are read here from the extracted `HousingWarplotPlugInfo.json`,
  `HousingWarplotBossToken.json` and `Item2WarplotBossToken.json` (`tools/tbl_extractor/extract_game_data.py`). A
  data folder extracted before they were listed lacks them: the tables are then empty, a plug has no abilities and
  there are no tokens, and a warning names the files.

  What a battle puts on each plot is generated from the client's names and texts (`priv/data/warplot_battle_plugs.json`,
  `tools/warplots/battle_data.py`): `battle_plug/1`; the ground it stands on was measured on the client's map
  (`priv/data/warplot_battle_ground.json`, `tools/warplots/plug_ground.py`): `battle_ground/2`. The battle map itself
  (starts, nodes, generators, plots) is the instance `warplot-battle`: `battle/0`.
  """

  alias BezgelorData.{DataDir, Housing, Instances}

  require Logger

  # HousingPropertyInfo: the three properties whose plots are warplot plots.
  @home_property 96
  @red_property 97
  @blue_property 98

  # World.tbl: WarplotSkyMap and WarplotsMap.
  @home_world 1940
  @battle_world 1610

  # HousingPlugItem 343, the only plug of plot type 52 (WarplotPlugFoundation): the ground every warplot stands on.
  @foundation_plot 0
  @foundation_plug 343

  # HousingPlotType: 47 travel, 48 vehicle, 49 large, 50 small, 51 super, 52 foundation, 53 boss summoner.
  @plot_types 47..53

  @plug_file "HousingWarplotPlugInfo.json"
  @token_file "HousingWarplotBossToken.json"
  @item_file "Item2WarplotBossToken.json"
  @drop_file "warplot_token_drops.json"
  @battle_file "warplot_battle_plugs.json"
  @ground_file "warplot_battle_ground.json"
  @battle_slug "warplot-battle"

  # A side of a battle as the group finder numbers it: 0 Red, 1 Blue.
  @teams [{0, "red"}, {1, "blue"}]

  @abilities for n <- 0..11,
                 do: :"spell4IdAbility#{String.pad_leading(Integer.to_string(n), 2, "0")}"

  @type team :: :red | :blue

  @doc "The HousingPropertyInfo of a warparty's own warplot (96)."
  def home_property, do: @home_property

  @doc "The HousingPropertyInfo of a side of the battle map: 97 Red, 98 Blue."
  @spec battle_property(team()) :: pos_integer()
  def battle_property(:red), do: @red_property
  def battle_property(:blue), do: @blue_property

  @doc "The world of a warparty's own warplot (1940 WarplotSkyMap)."
  def home_world, do: @home_world

  @doc "The world of the warplot battle (1610 WarplotsMap)."
  def battle_world, do: @battle_world

  @doc "The plot index and the HousingPlugItem of the foundation, which every warplot has."
  def foundation, do: {@foundation_plot, @foundation_plug}

  @doc "Is a HousingPlugItem row a warplot plug (its plot type is one of a warplot's)?"
  @spec plug?(map() | nil) :: boolean()
  def plug?(%{housingPlotTypeId: type}), do: type in @plot_types
  def plug?(_), do: false

  @doc "Every warplot plug a warparty can place: the plugs with a HousingWarplotPlugInfo row, by id."
  @spec plugs() :: [map()]
  def plugs, do: for(id <- Enum.sort(Map.keys(table(:plugs))), plug = Housing.plug(id), do: plug)

  @doc """
  What HousingWarplotPlugInfo says of a plug: `%{info_id, upgrade_costs: {first, second, third}, abilities: [spell4_id]}`,
  or nil. The costs are Nano-Paks, the first (always 0) the tier the plug starts a battle at.
  """
  @spec plug_info(non_neg_integer()) ::
          %{info_id: pos_integer(), upgrade_costs: tuple(), abilities: [pos_integer()]} | nil
  def plug_info(plug_item_id), do: Map.get(table(:plugs), plug_item_id)

  @doc "`plug_info/1` by the row's own id, which a plug's building carries in a battle (`info_id`)."
  @spec plug_info_row(non_neg_integer()) :: map() | nil
  def plug_info_row(info_id),
    do:
      Enum.find_value(table(:plugs), fn {_plug, info} -> if info.info_id == info_id, do: info end)

  @doc "Every boss token: `%{id, spell4_id, item_id, tier, plug_item_id}`, by the table's id. `item_id` is nil for a token without an item."
  @spec boss_tokens() :: [map()]
  def boss_tokens, do: :tokens |> table() |> Map.values() |> Enum.sort_by(& &1.id)

  @doc "The boss token of an item, or nil."
  @spec token_of_item(non_neg_integer()) :: map() | nil
  def token_of_item(item_id), do: Enum.find(boss_tokens(), &(&1.item_id == item_id))

  @doc "The boss tokens creature `creature_id` can drop: `[%{item_id, chance}]` (`priv/data/warplot_token_drops.json`)."
  @spec token_drops(non_neg_integer()) :: [%{item_id: pos_integer(), chance: float()}]
  def token_drops(creature_id), do: Map.get(table(:token_drops), creature_id, [])

  @doc """
  What a plug puts on its plot in a battle, or nil:

    * `family` - the plug without its variant (`"warbot"`, `"silo"`, ...), `kind` - `:large`, `:small`, `:travel`,
      `:super` or `:boss`;
    * `structure` - the Creature2 whose health is the plug's;
    * `stationed`, `mobile` - how many guards stand there and how many go out; `guards` - their creatures, by team;
    * `event`, `objectives` - by the plug's team, the sub event and the objectives (north, south; or one) that ask the
      other team to destroy it;
    * `buffs` - the spell its team has while it works, by tier; `strike` - what a super weapon has strike, or nil:
      `casters` by team, `spells` by tier, how long it stands (`ms`) and, when it fires again and again, `every_ms`.

  Teams are the group finder's: 0 Red, 1 Blue.
  """
  @spec battle_plug(non_neg_integer()) :: map() | nil
  def battle_plug(plug_item_id), do: Map.get(table(:battle_plugs), plug_item_id)

  @doc """
  The ground of a plug on one of the battle map's plots, or nil: `floor`, its height in the middle of the plot, and `posts`,
  places for its guards around the building, evenly spread (`{dx, y, dz}`: metres from the middle, and a height). From
  `warplot_battle_ground.json`, measured on the client's map with the plug on it (`tools/warplots/plug_ground.py`).
  """
  @spec battle_ground(non_neg_integer(), pos_integer()) :: %{floor: float(), posts: [tuple()]} | nil
  def battle_ground(plug_item_id, socket_id), do: Map.get(table(:battle_grounds), {plug_item_id, socket_id})

  @doc "The creature a boss token summons for a team (0 Red, 1 Blue), or nil."
  @spec boss(non_neg_integer(), 0..1) :: pos_integer() | nil
  def boss(token_id, team), do: get_in(table(:bosses), [token_id, team])

  @doc """
  The battle map: `%{nodes: [node], sides: %{0 => side, 1 => side}, cannon: creature_id}` with positions as tuples. A
  node has `id`, `creature_id`, `objective_id` and `position`; a side `generators`, `plots`, `boss`, `exits` and the
  objectives its abilities read (`super_weapon`, `teleport_center`, `reinforcements`), `energy` and `nano_paks`.
  """
  @spec battle() :: map()
  def battle do
    key = {__MODULE__, :battle}

    with nil <- :persistent_term.get(key, nil) do
      battle = parse_battle(Instances.get(@battle_slug)["pvp"])
      :persistent_term.put(key, battle)
      battle
    end
  end

  @doc "The slug of the battle map's instance data."
  def battle_slug, do: @battle_slug

  @doc "The extracted tables that are missing from the data folder."
  @spec missing() :: [String.t()]
  def missing,
    do: Enum.reject([@plug_file, @token_file, @item_file], &File.exists?(DataDir.resolve(&1)))

  # -- loading ----------------------------------------------------------------------------

  defp table(what) do
    key = {__MODULE__, what}

    case :persistent_term.get(key, nil) do
      nil ->
        rows = load(what)
        # (An empty table is not kept: the file may be extracted while the server runs.)
        if rows != %{}, do: :persistent_term.put(key, rows)
        rows

      rows ->
        rows
    end
  end

  defp load(:plugs) do
    for row <- rows(@plug_file, "housingwarplotpluginfo"), into: %{} do
      {row["housingPlugItemId"],
       %{
         info_id: row["ID"],
         upgrade_costs: {row["upgradeCost00"], row["upgradeCost01"], row["upgradeCost02"]},
         abilities: for(column <- @abilities, id = row[Atom.to_string(column)], id > 0, do: id)
       }}
    end
  end

  defp load(:battle_plugs) do
    for family <- rows(@battle_file, "families"), plug <- family["plugs"], into: %{} do
      {plug["plug"],
       %{
         family: family["family"],
         kind: String.to_atom(family["kind"]),
         structure: plug["structure"],
         stationed: plug["stationed"],
         mobile: plug["mobile"],
         guards: by_team(family["guards"], []),
         event: by_team(family["events"], nil),
         objectives: by_team(family["objectives"], []),
         buffs: family["buffs"] || [],
         strike:
           with(
             %{"casters" => casters, "spells" => spells, "ms" => ms} = strike <- family["strike"],
             do: %{casters: casters, spells: spells, ms: ms, every_ms: strike["every_ms"]}
           )
       }}
    end
  end

  defp load(:battle_grounds) do
    for row <- rows(@ground_file, "grounds"), plug <- row["plugs"], into: %{} do
      {{plug, row["socket"]}, %{floor: row["floor"], posts: Enum.map(row["posts"] || [], &List.to_tuple/1)}}
    end
  end

  defp load(:bosses),
    do: Map.new(rows(@battle_file, "bosses"), &{&1["token"], %{0 => &1["red"], 1 => &1["blue"]}})

  defp load(:token_drops) do
    @drop_file
    |> rows("drops")
    |> Enum.group_by(& &1["creature_id"], &%{item_id: &1["item_id"], chance: &1["chance"]})
  end

  defp load(:tokens) do
    items =
      for row <- rows(@item_file, "item2warplotbosstoken"),
          into: %{},
          do: {row["housingWarplotBossTokenId"], row["ID"]}

    for row <- rows(@token_file, "housingwarplotbosstoken"), into: %{} do
      {row["ID"],
       %{
         id: row["ID"],
         spell4_id: row["spell4IdSummon"],
         item_id: Map.get(items, row["ID"]),
         tier: row["minimumUpgradeTierEnum"],
         plug_item_id: row["housingPlugItemIdLinked"]
       }}
    end
  end

  defp by_team(rows, default),
    do: Map.new(@teams, fn {team, name} -> {team, (rows || %{})[name] || default} end)

  defp parse_battle(pvp) do
    %{
      cannon: pvp["defensive_cannon"]["creature_id"],
      nodes:
        for(
          n <- pvp["nodes"],
          do: %{
            id: n["id"],
            label: n["label"],
            creature_id: n["creature_id"],
            objective_id: n["objective_id"],
            position: List.to_tuple(n["position"])
          }
        ),
      sides:
        Map.new(@teams, fn {team, name} ->
          side = pvp["sides"][name]

          {team,
           %{
             property: side["property"],
             energy: pvp["energy"]["objectives"][name],
             nano_paks: pvp["nano_paks"]["objectives"][name],
             generators:
               Map.new(side["generators"], fn g ->
                 {sector(g["sector"]),
                  %{
                    creature_id: g["creature_id"],
                    objective_id: g["objective_id"],
                    position: List.to_tuple(g["position"])
                  }}
               end),
             plots:
               Map.new(side["plots"], fn p ->
                 {p["index"],
                  %{
                    kind: String.to_atom(p["kind"]),
                    sector: sector(p["sector"]),
                    socket_id: p["socket_id"],
                    position: List.to_tuple(p["position"])
                  }}
               end),
             boss: %{
               summon: List.to_tuple(side["boss"]["summon"]["position"]),
               arrival: List.to_tuple(side["boss"]["arrival"]["position"]),
               patrol: Enum.map(side["boss"]["patrol"], &List.to_tuple/1),
               may_summon: side["boss"]["objectives"]["may_summon"],
               place: side["boss"]["objectives"]["place"]
             },
             exits: %{north: exit_points(side, "north"), south: exit_points(side, "south")},
             super_weapon: side["super_weapon"]["objective"],
             teleport_center: side["teleport_center"]["objective"],
             reinforcements: %{
               north: side["reinforcements"]["north"],
               south: side["reinforcements"]["south"]
             }
           }}
        end)
    }
  end

  defp exit_points(side, sector), do: Enum.map(side["exits"][sector], &List.to_tuple/1)

  defp sector("north"), do: :north
  defp sector("south"), do: :south
  defp sector("centre"), do: :centre

  defp rows(file, key) do
    with {:ok, body} <- File.read(DataDir.resolve(file)),
         {:ok, %{^key => rows}} <- Jason.decode(body) do
      rows
    else
      error ->
        Logger.warning(
          "[Warplots] #{file} not loaded (#{inspect(error, limit: 3)}): extract the client's tables again " <>
            "(tools/extract/README.md)"
        )

        []
    end
  end
end
