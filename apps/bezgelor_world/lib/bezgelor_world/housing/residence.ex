defmodule BezgelorWorld.Housing.Residence do
  @moduledoc """
  A residence as its zone instance holds it, pure (NexusForever `Residence`,
  `Decor`, `Plot`): the residence's columns, its plots by index, its decor by
  id and its neighbours by character id. The operations check a change with
  `Housing.Rules` and return the new state and what to write; the zone
  (`BezgelorWorld.Zone.HousingHooks`) does the writes and the broadcasts.

  Decor maps: `%{id, decor_info_id, decor_type, plot_index, scale, position:
  {x, y, z}, rotation: {x, y, z, w}, parent_id, colour_shift, mannequin}`
  (`mannequin`: `Housing.Mannequins`, nil for other decor).
  """

  import Bitwise, only: [|||: 2]

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store
  alias BezgelorWorld.Housing.{Exterior, Mannequins, Plugs, Rules}

  # The HousingWallpaperInfo flags of interior wallpaper (`set_wallpaper/4`).
  @interior_wallpaper 0x1 ||| 0x4 ||| 0x8 ||| 0x10 ||| 0x20 ||| 0x80

  @columns [
    :name,
    :property_info_id,
    :privacy_level,
    :wallpaper_id,
    :roof_decor_info_id,
    :entryway_decor_info_id,
    :door_decor_info_id,
    :ground_wallpaper_id,
    :music_id,
    :sky_wallpaper_id,
    :flags,
    :resource_sharing,
    :garden_sharing,
    :garden,
    :unlocked_wallpapers,
    :unlocked_decor,
    :placed_plugs
  ]

  @type t :: map()

  @doc "The residence columns a residence update may set."
  def columns, do: @columns

  @doc "From a loaded `BezgelorDb.Schema.Residence` (plots, decor, owner, neighbours preloaded)."
  @spec from_db(struct()) :: t()
  def from_db(row) do
    base = Map.take(row, [:id, :owner_id, :guild_owner_id | @columns])

    owner_name =
      case Map.get(row, :owner) do
        %{name: name} -> name
        _ -> nil
      end

    owner_level =
      case Map.get(row, :owner) do
        %{level: level} when is_integer(level) -> level
        _ -> nil
      end

    owner_account_id =
      case Map.get(row, :owner) do
        %{account_id: account_id} -> account_id
        _ -> nil
      end

    plots =
      Map.new(loaded(row.plots), fn p ->
        {p.index,
         Map.take(p, [:index, :plot_info_id, :plug_item_id, :plug_facing, :build_state, :upkeep_expires_at])}
      end)

    neighbours =
      Map.new(loaded(row.neighbours), fn n ->
        name = if match?(%{name: _}, n.character), do: n.character.name, else: nil
        {n.character_id, %{character_id: n.character_id, name: name, permission: n.permission}}
      end)

    Map.merge(base, %{
      owner_name: owner_name,
      owner_level: owner_level,
      owner_account_id: owner_account_id,
      plots: plots,
      decor: row.decor |> loaded() |> Map.new(&{&1.id, decor_from_db(&1)}) |> Mannequins.number(),
      neighbours: neighbours
    })
    |> unlink_orphans()
    |> elem(0)
  end

  defp loaded(%Ecto.Association.NotLoaded{}), do: []
  defp loaded(list) when is_list(list), do: list
  defp loaded(_), do: []

  @doc "A decor map from a `ResidenceDecor` row."
  def decor_from_db(d) do
    %{
      id: d.id,
      decor_info_id: d.decor_info_id,
      decor_type: d.decor_type,
      plot_index: d.plot_index,
      hook_index: d.hook_index || 0,
      zone_id: d.zone_id || 0,
      scale: d.scale,
      position: {d.x, d.y, d.z},
      rotation: {d.qx, d.qy, d.qz, d.qw},
      parent_id: d.decor_parent_id,
      colour_shift: d.colour_shift_id,
      mannequin: Mannequins.from_db(d)
    }
  end

  @doc "The `ResidenceDecor` columns of a decor map."
  def decor_to_db(d) do
    {x, y, z} = d.position
    {qx, qy, qz, qw} = d.rotation

    %{
      decor_info_id: d.decor_info_id,
      decor_type: d.decor_type,
      plot_index: d.plot_index,
      hook_index: Map.get(d, :hook_index, 0),
      zone_id: Map.get(d, :zone_id, 0),
      scale: d.scale / 1,
      x: x / 1,
      y: y / 1,
      z: z / 1,
      qx: qx / 1,
      qy: qy / 1,
      qz: qz / 1,
      qw: qw / 1,
      decor_parent_id: d.parent_id,
      colour_shift_id: d.colour_shift
    }
    |> Map.merge(Mannequins.to_db(Map.get(d, :mannequin)))
  end

  @doc "A new crated decor of HousingDecorInfo `decor_info_id` (NexusForever `Decor(residence, id, entry)`)."
  def new_crated(decor_info_id) do
    %{
      id: nil,
      decor_info_id: decor_info_id,
      decor_type: Rules.crate(),
      plot_index: Rules.no_plot(),
      hook_index: 0,
      zone_id: 0,
      scale: 0.0,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0, 1.0},
      parent_id: 0,
      colour_shift: 0,
      mannequin: Mannequins.new(decor_info_id)
    }
  end

  # -- queries ------------------------------------------------------------------------

  @doc """
  Is a decor an interior option (DecorType 3)? Its `decor_info_id` is a HousingWallpaperInfo id, so it never
  goes to the crate, where the client would show the HousingDecorInfo row of the same id.
  """
  @spec interior_option?(map()) :: boolean()
  def interior_option?(%{decor_type: type}), do: type == 3

  @doc "Placed decor."
  def placed(r), do: for({_id, d} <- r.decor, d.decor_type != 0, do: d)

  @doc "Crated decor."
  def crated(r), do: for({_id, d} <- r.decor, d.decor_type == 0, do: d)

  @doc "The relation of a character (`%{id, account_id}`) to the residence (`Rules.relation/2`)."
  def relation(r, character), do: Rules.relation(r, character)

  # Interior wallpaper (type 3) holds a HousingWallpaperInfo id, not a decor row, and
  # counts toward no decor limit.
  defp placed_infos(r, except \\ nil) do
    for d <- placed(r),
        d.id != except,
        d.decor_type != 3,
        info = Data.decor(d.decor_info_id),
        do: info
  end

  # The least height of a piece over the plot's ground that still counts outside (GameFormula 1099 datafloat0)
  @interior_height -60.0

  @doc """
  Which side of the house a placed decor counts for, as the client sorts them (0x1404c19c0): the interior lies far
  below the plot, so a piece more than 60 under its ground is inside, a landscape piece (DecorType 6) is always
  outside, and hooks and interior options (1 to 3) are on neither list (nil).
  """
  @spec side(t(), map()) :: :interior | :exterior | nil
  def side(r, piece), do: side_of(r).(piece)

  # `side/2` for many pieces of one residence: its ground and its axes are read once.
  defp side_of(r) do
    {_, ground, _} = Plugs.anchor(r.property_info_id, 0)
    house = Rules.decor_axes(r, 0)
    other = Rules.decor_axes(r, nil)

    fn
      %{decor_type: type} when type in 1..3 ->
        nil

      %{decor_type: 6} ->
        :exterior

      %{position: {_, y, _}, plot_index: plot} ->
        %{origin: {_, height, _}, scale: scale} = if plot == 0, do: house, else: other
        if height + scale * y - ground < @interior_height, do: :interior, else: :exterior
    end
  end

  # May a piece go where `new` puts it: is there room on that side of the house? One that stays on its side (`old`, nil
  # from the crate) may always move, so a home over its limit is not stuck.
  defp side_free(r, old, new) do
    side_of = side_of(r)
    side = side_of.(new)

    if side == nil or (old != nil and side_of.(old) == side) or not side_full?(r, side, side_of),
      do: :ok,
      else: {:error, 22}
  end

  defp side_full?(r, side, side_of) do
    placed = placed(r)

    length(placed) >= Rules.placed_limit(side) and
      Rules.placed_full?(r, side, Enum.count(placed, &(side_of.(&1) == side)))
  end

  # -- packets ------------------------------------------------------------------------

  @doc """
  ServerHousingResidences' entry for the residence. The house's
  ResidenceInfoId, roof, entryway, door and wallpaper come from
  `Housing.Exterior.parts/1` (the house plug's HousingResidenceInfo row, and
  its defaults where the player chose nothing that fits this house).
  """
  def packet_residence(r, opts \\ []) do
    exterior = Exterior.parts(r)

    %{
      id: r.id,
      neighbourhood_id: 0,
      owner_id: r.owner_id || 0,
      guild_owner_id: 0,
      # ResidenceType.Residence
      type: 1,
      tile_id: 0,
      name: r.name || "",
      property_info_id: r.property_info_id,
      residence_info_id: exterior.residence_info_id,
      wallpaper: exterior.wallpaper,
      entryway: exterior.entryway,
      roof: exterior.roof,
      door: exterior.door,
      sky: r.sky_wallpaper_id,
      music: r.music_id,
      ground: r.ground_wallpaper_id,
      flags: r.flags,
      harvest_split: r.resource_sharing,
      garden_split: r.garden_sharing,
      unlocks: Rules.unlock_bits(r),
      deleted: Keyword.get(opts, :deleted, false)
    }
  end

  @doc """
  ServerHousingPlots' entries. `settled: true` (a player's map entry) reports
  every plug as finished: the client holds the loading screen until no plot is
  mid-build (`0x1405b19b0`), so a plug still under construction is shown built
  to someone who arrives meanwhile.
  """
  def packet_plots(r, now \\ DateTime.utc_now(), opts \\ []) do
    settled? = Keyword.get(opts, :settled, false)

    r.plots
    |> Map.values()
    |> Enum.sort_by(& &1.index)
    |> Enum.map(fn plot ->
      plot
      |> Map.take([:index, :plug_item_id, :plug_facing, :plot_info_id, :build_state])
      |> Map.put(:upkeep_time, upkeep_seconds(plot, now))
      |> settle(settled?)
    end)
  end

  defp settle(plot, true),
    do: %{plot | build_state: Rules.settled_build_state(plot.build_state, plot.plug_item_id)}

  defp settle(plot, false), do: plot

  @doc """
  Seconds until a plot's plug decays (the Lua's `GetTimeRemaining`; 0.0 once it
  has, when the plot needs repair), 0.0 for a plug without upkeep.
  """
  @spec upkeep_seconds(map(), DateTime.t()) :: float()
  def upkeep_seconds(%{upkeep_expires_at: %DateTime{} = at}, now),
    do: max(DateTime.diff(at, now, :second), 0) / 1

  def upkeep_seconds(_plot, _now), do: 0.0

  @doc "ServerHousingResidenceDecor's entry for one decor."
  def packet_decor(r, d) do
    %{
      residence_id: r.id,
      id: d.id,
      decor_type: d.decor_type,
      mannequin: Mannequins.packed(d),
      # An interior option's room: the client looks one up by its room and slot.
      flags: Map.get(d, :zone_id, 0),
      hook_index: Map.get(d, :hook_index, 0),
      plot_index: d.plot_index,
      scale: d.scale,
      position: d.position,
      rotation: d.rotation,
      decor_info_id: d.decor_info_id,
      parent_id: d.parent_id,
      colour_shift: d.colour_shift
    }
  end

  @doc "Every decor's packet entry, by id."
  def packet_decor_list(r),
    do: r.decor |> Map.values() |> Enum.sort_by(& &1.id) |> Enum.map(&packet_decor(r, &1))

  @doc "The entry that tells the client a decor is gone (HousingDecorInfoId 0, NexusForever DecorDelete)."
  def packet_decor_deleted(r, id), do: %{residence_id: r.id, id: id, decor_info_id: 0}

  # -- decor operations ---------------------------------------------------------------

  @doc """
  Create decor from a ClientHousingDecorUpdate Create (buying it from the
  housing vendor, into the crate or straight into the world): the decor (no id
  yet) and its price, or `{:error, result}`. Decor_InvalidDecor (31) for an
  unknown decor info or one the vendor does not sell (`Rules.sold?/1`),
  Decor_CannotOwnMore (45) over the owned limit, then the
  placement checks when it is placed straight away.
  """
  @spec create_decor(t(), map()) ::
          {:ok, map(), {pos_integer(), pos_integer()} | nil} | {:error, non_neg_integer()}
  def create_decor(r, update) do
    info = Data.decor(update.decor_info_id)

    cond do
      info == nil or not Rules.sold?(info) ->
        {:error, 31}

      Rules.over_owned?(r, map_size(r.decor) + 1) ->
        {:error, 45}

      update.decor_type == Rules.crate() ->
        {:ok, %{new_crated(info.id) | colour_shift: colour(update)}, Rules.decor_price(info)}

      true ->
        with :ok <- Rules.placement_limits(info, placed_infos(r)),
             {:ok, u} <- Rules.validate_placement(r, info, Map.put(update, :id, nil)),
             :ok <- side_free(r, nil, u) do
          new = new_crated(info.id)

          decor = %{
            new
            | decor_type: u.decor_type,
              plot_index: u.plot_index,
              hook_index: Map.get(u, :hook_index, 0),
              scale: u.scale,
              position: u.position,
              rotation: u.rotation,
              parent_id: Map.get(u, :parent_id, 0),
              colour_shift: colour(update),
              mannequin: Mannequins.place(r.decor, new, update)
          }

          {:ok, decor, Rules.decor_price(info)}
        end
    end
  end

  defp colour(update), do: Map.get(update, :colour_shift, 0) || 0

  @doc "Add a decor (with its id, after it was written)."
  def put_decor(r, d), do: %{r | decor: Map.put(r.decor, d.id, d)}

  @doc """
  A ClientHousingDecorUpdate Change: a crated decor goes into the world, a
  placed one moves (or goes back to the crate when the update says Crate).
  `{:ok, r, decor}` or `{:error, result}` (Decor_InvalidDecor 31 for an unknown
  decor, `{:dressed, Decor_CannotModifyDecor (29)}` for a dressed mannequin that would
  go back to the crate, then the placement checks).
  """
  @spec change_decor(t(), map()) ::
          {:ok, t(), map()} | {:error, non_neg_integer() | {:dressed, non_neg_integer()}}
  def change_decor(r, update) do
    case Map.get(r.decor, update.id) do
      nil ->
        {:error, 31}

      decor ->
        cond do
          update.decor_type == Rules.crate() and decor.decor_type == Rules.crate() ->
            {:ok, r, decor}

          update.decor_type == Rules.crate() ->
            if Mannequins.dressed?(decor), do: {:error, {:dressed, 29}}, else: crate_decor(r, decor.id)

          true ->
            place(r, decor, update)
        end
    end
  end

  defp place(r, decor, update) do
    info = Data.decor(decor.decor_info_id) || %{}

    crated? = decor.decor_type == Rules.crate()
    limits = if crated?, do: Rules.placement_limits(info, placed_infos(r)), else: :ok

    with :ok <- limits,
         {:ok, u} <- Rules.validate_placement(r, info, update),
         :ok <- side_free(r, if(crated?, do: nil, else: decor), u) do
      moved = %{
        decor
        | decor_type: u.decor_type,
          plot_index: u.plot_index,
          hook_index: Map.get(u, :hook_index, 0),
          scale: u.scale,
          position: u.position,
          rotation: u.rotation,
          parent_id: Map.get(u, :parent_id, 0),
          colour_shift: colour(update),
          mannequin: Mannequins.place(r.decor, decor, update)
      }

      {:ok, put_decor(r, moved), moved}
    end
  end

  @doc """
  Put a placed decor back in the crate (NexusForever `Decor.Crate`); its children lose their parent. A
  mannequin keeps its clothes there: whether a player may put a dressed one away is `change_decor/2`'s.
  """
  @spec crate_decor(t(), integer()) :: {:ok, t(), map()} | {:error, non_neg_integer()}
  def crate_decor(r, id) do
    case Map.get(r.decor, id) do
      nil ->
        {:error, 31}

      decor ->
        crated = %{
          new_crated(decor.decor_info_id)
          | id: id,
            colour_shift: decor.colour_shift,
            mannequin: Mannequins.crate(decor)
        }

        {:ok, put_decor(r, crated), crated}
    end
  end

  @doc """
  Destroy a decor (ClientHousingDecorUpdate Delete). NexusForever only
  destroys crated decor; placed decor is destroyed here too (HousingLib's
  DestroyDecor). `{:ok, r}` or `{:error, 31}`.
  """
  @spec delete_decor(t(), integer()) :: {:ok, t()} | {:error, non_neg_integer()}
  def delete_decor(r, id) do
    if Map.has_key?(r.decor, id),
      do: {:ok, %{r | decor: Map.delete(r.decor, id)}},
      else: {:error, 31}
  end

  @doc "Crate every placed decor but the interior options (ClientHousingCrateAllDecor): `{r, crated decor}`."
  @spec crate_all(t()) :: {t(), [map()]}
  def crate_all(r) do
    r
    |> placed()
    |> Enum.reject(&interior_option?/1)
    |> Enum.reduce({r, []}, fn d, {r, acc} ->
      {:ok, r, crated} = crate_decor(r, d.id)
      {r, [crated | acc]}
    end)
  end

  @doc """
  Free the decor linked to one that is no longer placed: `{r, the freed decor}`. The client does this itself for a
  decor its player crates or destroys, not for one the server takes away (with a plug, by an admin), and it goes on
  naming a parent that is gone, which `Rules.validate_placement/3` refuses. A linked decor's position is the
  residence's as any other's (the client sends the same one when it links and unlinks), so it stays where it is.
  """
  @spec unlink_orphans(t()) :: {t(), [map()]}
  def unlink_orphans(r) do
    freed =
      for {_id, %{parent_id: parent} = d} <- r.decor,
          parent != 0,
          not match?(%{^parent => %{decor_type: type}} when type != 0, r.decor),
          do: %{d | parent_id: 0}

    {Enum.reduce(freed, r, &put_decor(&2, &1)), freed}
  end

  @doc """
  An interior wallpaper slot (ClientHousingChangeInteriorWallpaper, the
  client's PurchaseInteriorWallpaper / RemoveInteriorWallpaper): the slot's
  wallpaper decor in the room the player stands in (DecorType 3, HookIndex = slot
  1..6, Flags = the room's WorldZone id) is replaced by
  `decor_info_id`, or removed when it is 5 (the client's "none", HousingWallpaperInfo
  "Test Interior Empty"). The id is a HousingWallpaperInfo row with an interior flag
  (0x1, 0x4, 0x8, 0x10, 0x20 or 0x80, the masks the client's
  `HousingLib.GetRemodelWallpaperInteriorList` lists by slot type), priced by its cost. Returns
  `{:ok, r, removed_ids, new_decor | nil, price}` (the new decor has no id yet)
  or `{:error, result}`. An option kept under `zone_id` 0 (from before rooms were kept) or 1136 (the sky plot's),
  which the client shows nowhere, goes with the first change of its slot.
  """
  @spec set_wallpaper(t(), non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {:ok, t(), [integer()], map() | nil, {pos_integer(), pos_integer()} | nil}
          | {:error, non_neg_integer()}
  def set_wallpaper(r, zone_id, hook, decor_info_id) do
    old =
      for d <- placed(r),
          interior_option?(d),
          Map.get(d, :hook_index, 0) == hook,
          kept = Map.get(d, :zone_id, 0),
          # 0: from before rooms were kept; 1136: the sky plot. The client shows an option of neither.
          kept in [zone_id, 0, 1136],
          do: d.id

    r2 = %{r | decor: Map.drop(r.decor, old)}

    info = Data.wallpaper(decor_info_id)

    cond do
      hook not in 1..6 or not room?(zone_id, decor_info_id) ->
        {:error, 24}

      decor_info_id == 5 ->
        {:ok, r2, old, nil, nil}

      info == nil or Bitwise.band(info.flags || 0, @interior_wallpaper) == 0 ->
        {:error, 31}

      true ->
        # (A HousingWallpaperInfo id, which may be a mannequin's HousingDecorInfo id.)
        # Plot 0, as the client sends it.
        decor = %{new_crated(info.id) | decor_type: 3, hook_index: hook, zone_id: zone_id, plot_index: 0, mannequin: nil}
        {:ok, r2, old, decor, Rules.decor_price(info)}
    end
  end

  # The client cannot display a purchase in room zero. It can still clear a legacy slot.
  defp room?(0, option), do: option == 5
  defp room?(zone_id, _option), do: match?({:ok, _}, Store.get(:zones, zone_id))

  # -- residence ----------------------------------------------------------------------

  @doc "Apply residence column changes."
  def update(r, attrs), do: Map.merge(r, Map.take(attrs, @columns))

  @doc "Set a plot's plug, facing and build state."
  def put_plot(r, index, attrs),
    do: %{r | plots: Map.update!(r.plots, index, &Map.merge(&1, attrs))}

  @doc "The plot with HousingPlotInfo id `plot_info_id`, or nil."
  def plot_by_info(r, plot_info_id),
    do: Enum.find_value(r.plots, fn {_i, p} -> if p.plot_info_id == plot_info_id, do: p end)

  @doc "Replace the neighbours (`[%{character_id, name, permission}]`)."
  def put_neighbours(r, list), do: %{r | neighbours: Map.new(list, &{&1.character_id, &1})}
end
