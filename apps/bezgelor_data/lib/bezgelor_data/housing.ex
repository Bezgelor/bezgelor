defmodule BezgelorData.Housing do
  @moduledoc """
  The client's housing tables (extracted by `tools/tbl_extractor/extract_game_data.py`):

  | Table | Rows | What it gives |
  |---|---|---|
  | HousingDecorInfo | 3,248 | decor: type, hook type, cost and currency, limit category, min/max scale, active prop creature |
  | HousingPlotInfo | 420 | the plots of each property (index, plot type, world socket, default plug) |
  | HousingPlotType | 27 | the placed-decor limit of a house plug's plot type (43 Cozy 300, 44 Spacious 400, 45 Large 500) |
  | HousingPlugItem | 514 | plugs (FABkits and houses): plot type, the plug world per facing, build, contributions, upgrades |
  | HousingPropertyInfo | 65 | properties: world, WorldLocation2 entrance, zone, housing map |
  | HousingResidenceInfo | 23 | a house's default roof, entryway, door and wallpaper, and its entrances; the house plug's row from `housing_residence_plugs.json` |
  | HousingWallpaperInfo | 280 | remodel options: wallpaper, sky (flag 0x40), music (0x100), ground (0x200), cost |
  | HousingContributionInfo | 326 | contribution requirements of plug builds and upkeep |
  | HousingNeighborhoodInfo, HousingMapInfo | 13, 7 | neighbourhoods and housing maps |
  | HousingDecorLimitCategory | 4 | per-category placed limits (5, 40, 1, 50) |
  | HousingDecorType, HousingBuild | 64, 10 | decor categories, plug build timings |
  | Item2 (`housingDecorInfoId`) | 2,933 | items that become decor in the crate |

  Rows keep the table's column names (`id` for `ID`).
  """

  alias BezgelorData.Store

  require Logger

  # PropertyInfoId.Residence (NexusForever): the private sky plot every
  # character gets ("Algoroc Sky", world 1229 HousingAlgorocSky).
  @residence_property 35

  # HousingWallpaperInfo.flags: what a remodel option may be used as
  # (NexusForever Residence.Sky / Music / Ground setters).
  @wallpaper_sky 0x40
  @wallpaper_music 0x100
  @wallpaper_ground 0x200

  @doc "PropertyInfoId of an individual residence (35)."
  def residence_property, do: @residence_property

  @doc "HousingDecorInfo row."
  @spec decor(non_neg_integer()) :: map() | nil
  def decor(id), do: row(:housing_decor_info, id)

  @doc "All HousingDecorInfo rows."
  @spec decor_list() :: [map()]
  def decor_list, do: Store.list(:housing_decor_info)

  @doc "HousingWallpaperInfo row."
  @spec wallpaper(non_neg_integer()) :: map() | nil
  def wallpaper(id), do: row(:housing_wallpaper_info, id)

  @doc "Is HousingWallpaperInfo `id` usable as `kind` (`:sky`, `:music`, `:ground`, `:wallpaper`)?"
  @spec wallpaper_kind?(non_neg_integer(), :sky | :music | :ground | :wallpaper) :: boolean()
  def wallpaper_kind?(id, kind) do
    case wallpaper(id) do
      nil -> false
      %{flags: flags} -> kind_flag?(flags || 0, kind)
    end
  end

  defp kind_flag?(flags, :sky), do: Bitwise.band(flags, @wallpaper_sky) != 0
  defp kind_flag?(flags, :music), do: Bitwise.band(flags, @wallpaper_music) != 0
  defp kind_flag?(flags, :ground), do: Bitwise.band(flags, @wallpaper_ground) != 0
  defp kind_flag?(_flags, :wallpaper), do: true

  @doc "HousingPlotInfo row."
  @spec plot_info(non_neg_integer()) :: map() | nil
  def plot_info(id), do: row(:housing_plot_info, id)

  @doc "The plots of a property, by `housingPropertyPlotIndex`."
  @spec plots_for_property(non_neg_integer()) :: [map()]
  def plots_for_property(property_id) do
    :housing_plot_info
    |> Store.list()
    |> Enum.filter(&(&1.housingPropertyInfoId == property_id))
    |> Enum.sort_by(& &1.housingPropertyPlotIndex)
  end

  @doc """
  Where a plot lies in its world (WorldSocket `socket_id`): `%{world_id, x_min, z_min,
  x_max, z_max, y}`, or nil. From `housing_plot_sockets.json`
  (`tools/housing/generate_plot_sockets.py`).
  """
  @spec plot_socket(non_neg_integer()) :: map() | nil
  def plot_socket(socket_id), do: Map.get(plot_sockets(), socket_id)

  @plot_sockets_file "housing_plot_sockets.json"

  defp plot_sockets do
    case :persistent_term.get({__MODULE__, :plot_sockets}, nil) do
      nil ->
        sockets = load_plot_sockets()
        :persistent_term.put({__MODULE__, :plot_sockets}, sockets)
        sockets

      sockets ->
        sockets
    end
  end

  defp load_plot_sockets do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/#{@plot_sockets_file}")

    with {:ok, body} <- File.read(path),
         {:ok, %{"sockets" => sockets}} <- Jason.decode(body) do
      Map.new(sockets, fn s ->
        {s["socket_id"],
         %{
           world_id: s["world_id"],
           x_min: s["x_min"],
           z_min: s["z_min"],
           x_max: s["x_max"],
           z_max: s["z_max"],
           y: s["y"]
         }}
      end)
    else
      error ->
        Logger.warning("[Housing] #{@plot_sockets_file} not loaded (#{inspect(error)}): harvest plugs use designed anchors")
        %{}
    end
  end

  @doc "HousingPlotType row."
  @spec plot_type(non_neg_integer()) :: map() | nil
  def plot_type(id), do: row(:housing_plot_types, id)

  @doc "HousingPlugItem row."
  @spec plug(non_neg_integer()) :: map() | nil
  def plug(id), do: row(:housing_plug_items, id)

  @doc "All HousingPlugItem rows."
  @spec plugs() :: [map()]
  def plugs, do: Store.list(:housing_plug_items)

  @doc "HousingPropertyInfo row."
  @spec property(non_neg_integer()) :: map() | nil
  def property(id), do: row(:housing_property_info, id)

  @doc "HousingResidenceInfo row."
  @spec residence_info(non_neg_integer()) :: map() | nil
  def residence_info(id), do: row(:housing_residence_info, id)

  @doc """
  The HousingResidenceInfo id of a house plug, or nil for a plug without one.
  The client tables don't link the two; `housing_residence_plugs.json`
  (`tools/housing/generate_residence_plugs.py`) pairs each house plug with the
  row whose inside/outside WorldLocation2 lies in one of the plug's worlds.
  """
  @spec plug_residence_info(non_neg_integer()) :: non_neg_integer() | nil
  def plug_residence_info(plug_id), do: Map.get(residence_plugs(), plug_id)

  @residence_plugs_file "housing_residence_plugs.json"

  defp residence_plugs do
    case :persistent_term.get({__MODULE__, :residence_plugs}, nil) do
      nil ->
        plugs = load_residence_plugs()
        :persistent_term.put({__MODULE__, :residence_plugs}, plugs)
        plugs

      plugs ->
        plugs
    end
  end

  defp load_residence_plugs do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/#{@residence_plugs_file}")

    with {:ok, body} <- File.read(path),
         {:ok, %{"plugs" => plugs}} <- Jason.decode(body) do
      Map.new(plugs, &{&1["plug_item_id"], &1["residence_info_id"]})
    else
      error ->
        Logger.warning("[Housing] #{@residence_plugs_file} not loaded (#{inspect(error)}): houses get no remodel parts")
        %{}
    end
  end

  @doc "HousingContributionInfo row."
  @spec contribution(non_neg_integer()) :: map() | nil
  def contribution(id), do: row(:housing_contribution_info, id)

  @doc "The plugs an item is the kit of: those whose placement cost names it (HousingContributionInfo type 2, an item)."
  @spec kit_plugs(non_neg_integer()) :: [non_neg_integer()]
  def kit_plugs(item_id), do: Map.get(kits(), item_id, [])

  defp kits do
    case :persistent_term.get({__MODULE__, :kits}, nil) do
      nil ->
        kits = Enum.group_by(kit_pairs(), &elem(&1, 0), &elem(&1, 1))
        if kits != %{}, do: :persistent_term.put({__MODULE__, :kits}, kits)
        kits

      kits ->
        kits
    end
  end

  defp kit_pairs do
    for plug <- plugs(),
        slot <- 0..4,
        %{housingContributionTypeId: 2} = info <- [contribution(Map.get(plug, :"housingContributionInfoId0#{slot}", 0))],
        tier <- 0..4,
        item = Map.get(info, :"item2IdTier0#{tier}", 0),
        item > 0,
        uniq: true,
        do: {item, plug.id}
  end

  @doc "HousingDecorLimitCategory `decorLimit`, or nil for no category."
  @spec category_limit(non_neg_integer()) :: non_neg_integer() | nil
  def category_limit(0), do: nil

  def category_limit(id) do
    case row(:housing_decor_limit_categories, id) do
      %{decorLimit: limit} -> limit
      _ -> nil
    end
  end

  @doc "HousingDecorType row."
  @spec decor_type(non_neg_integer()) :: map() | nil
  def decor_type(id), do: row(:housing_decor_types, id)

  @doc "HousingBuild row."
  @spec build(non_neg_integer()) :: map() | nil
  def build(id), do: row(:housing_builds, id)

  @doc "The HousingDecorInfo id an item turns into (Item2.housingDecorInfoId), or nil."
  @spec item_decor(non_neg_integer()) :: non_neg_integer() | nil
  def item_decor(item_id) do
    case row(:item_housing_decor, item_id) do
      %{housingDecorInfoId: id} when id > 0 -> id
      _ -> nil
    end
  end

  @doc "The world a property is on (1229 for the residence sky plot)."
  @spec property_world(non_neg_integer()) :: non_neg_integer() | nil
  def property_world(property_id) do
    case property(property_id) do
      %{worldId: world_id} -> world_id
      _ -> nil
    end
  end

  @doc """
  A property's entrance (its WorldLocation2, NexusForever `ResidenceEntrance`):
  `%{world_id, zone_id, position, rotation}` (rotation `{yaw, pitch, roll}`),
  or nil.
  """
  @spec entrance(non_neg_integer()) :: map() | nil
  def entrance(property_id) do
    with %{worldLocation2Id: wl_id} <- property(property_id),
         {:ok, wl} <- Store.get_world_location(wl_id) do
      %{
        world_id: wl.worldId,
        zone_id: wl.worldZoneId,
        position: {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1},
        rotation: yaw_of({wl.facing0, wl.facing1, wl.facing2, wl.facing3})
      }
    else
      _ -> nil
    end
  end

  # NexusForever MathsExtensions.ToEuler (yaw, pitch, roll).
  defp yaw_of({x, y, z, w}) do
    p = :math.asin(max(-1.0, min(1.0, -2 * (y * z - x * w))))
    yaw = :math.atan2(2 * (x * z + y * w), 1 - 2 * (x * x + y * y))
    r = :math.atan2(2 * (x * y + z * w), 1 - 2 * (x * x + z * z))
    {yaw, p, r}
  end

  @doc "A row's localized name (`localizedTextIdName` / `localizedTextId`), or \"\"."
  @spec name(map() | nil) :: String.t()
  def name(nil), do: ""

  def name(row) do
    id = Map.get(row, :localizedTextIdName) || Map.get(row, :localizedTextId) || 0

    case BezgelorData.get_text(id) do
      {:ok, text} when is_binary(text) -> text
      _ -> ""
    end
  rescue
    _ -> ""
  end

  defp row(table, id) when is_integer(id) do
    case Store.get(table, id) do
      {:ok, row} -> row
      _ -> nil
    end
  rescue
    _ -> nil
  end

  defp row(_table, _id), do: nil
end
