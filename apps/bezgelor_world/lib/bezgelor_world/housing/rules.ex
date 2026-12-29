defmodule BezgelorWorld.Housing.Rules do
  @moduledoc """
  Housing's rules, pure: privacy, who may visit and who may decorate, decor
  placement validation and limits, remodel options, plug placement, and the
  defaults of a new residence.

  Sources: the client's tables (`BezgelorData.Housing`), NexusForever
  (`Residence`, `Decor`, `Plot`, `ResidenceMapInstance`, the static enums) and
  designed values (docs/design/designed-values.md, "Housing").
  """

  import Bitwise, only: [band: 2, bor: 2, bsl: 2]

  alias BezgelorData.Housing, as: Data
  alias BezgelorWorld.Account.{Entitlements, Rewards, Tier}
  alias BezgelorWorld.Housing.Exterior
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Warplots.Rules, as: Warplots

  require Logger

  # ResidencePrivacyLevel (NexusForever): the value stored and the value of
  # ClientHousingResidencePrivacyLevel.
  @public 0
  @neighbours_only 1
  @roommates_only 2
  @private 3

  # HousingLib.NeighborPermissionLevel / NeighbourPermissionLevel.
  @neighbour 0
  @roommate 1
  # NeighbourPermissionLevel.Account: a character of the owner's account.
  @account 2

  # DecorType (NexusForever; "related to but completely different values from
  # HousingLib_CodeEnumDecorHookType").
  @crate 0
  @placed_types [2, 3, 4, 6, 7, 8]

  # Decor not on a plot (NexusForever Decor.Crate: int.MaxValue).
  @no_plot 0x7FFF_FFFF

  # HousingPlugFacing (NexusForever): North, South, East, West, Default.
  @facing_east 2

  # BuildState. NexusForever's enum names the values Initialising 0, Complete 1,
  # ClearingPlot 2, Starting 3, InProgress 4, Finishing 5. The client's own
  # handlers (`0x1404baf60`, `0x1404bb2f0` -> `0x1405a9a00`) treat **4 as the
  # finished plug** and every other non-zero value as a build under way, so 4 is
  # what a built plug (the yard, a house, a side plug) is stored and sent as, and
  # 3 (Starting) is what a build in progress is sent as. A plot left at 1 stays
  # "building" in the client forever and holds the loading screen (the plot
  # state gate, `0x1405b19b0`, accepts only 0, 4 and 5).
  @build_complete 4
  @build_starting 3
  # NexusForever's Complete: rows written before this was found carry it.
  @legacy_complete 1

  # The plot every house plug goes on is HousingPlotType 42; house plugs are
  # HousingPlotType 43 (Cozy, 300 decor), 44 (Spacious, 400) and 45 (Large, 500).
  # A plug of type 42 itself is not a house: the type has maxPlacedDecor 0, five
  # of its six plugs are internal (flag 0x2), and the sixth, "Granok House"
  # (125), has no HousingContributionInfo (no price) and no HousingBuild, unlike
  # every house. With it on the house plot the client never leaves the loading
  # screen, while the Cozy Granok House (80), with the same worlds, loads.
  @house_plot_type 42
  @house_plug_types [43, 44, 45]

  # NexusForever Residence.Initialise(IPlayer): plot 0 gets the "Construction
  # Yard" plug (531) until a house is placed.
  @construction_yard 531

  @doc "ResidencePrivacyLevel values."
  def privacy_levels,
    do: %{
      public: @public,
      neighbours: @neighbours_only,
      roommates: @roommates_only,
      private: @private
    }

  @doc "DecorType.Crate (0)."
  def crate, do: @crate

  @doc "The plot index of decor not on a plot (0x7FFFFFFF)."
  def no_plot, do: @no_plot

  @doc "NeighbourPermissionLevel.Roommate (1)."
  def roommate, do: @roommate

  @doc "NeighbourPermissionLevel.Normal (0)."
  def neighbour, do: @neighbour

  @doc "The Construction Yard plug (531) every new residence's plot 0 has."
  def construction_yard, do: @construction_yard

  @doc "The BuildState of a finished plug (4, what the client calls built)."
  def build_complete, do: @build_complete

  @doc "The BuildState of a plug being built (3, Starting)."
  def build_starting, do: @build_starting

  @doc """
  A stored BuildState as the client should see it at rest: a plug that was
  recorded as NexusForever's Complete (1) or left mid-build is finished (4);
  plots without a plug stay 0.
  """
  @spec settled_build_state(integer(), integer()) :: integer()
  def settled_build_state(_state, plug) when plug in [0, nil], do: 0
  def settled_build_state(_state, _plug), do: @build_complete

  @doc "Is this stored BuildState a finished plug (4, or NexusForever's 1)?"
  @spec built?(integer()) :: boolean()
  def built?(state), do: state in [@build_complete, @legacy_complete]

  @doc """
  ServerHousingBasics' privacy flags for a privacy level (NexusForever
  `ResidenceManager.SendHousingBasics`: the client converts the level to and
  from flags, see the Lua `Residence.GetResidencePrivacyLevel`).
  """
  @spec privacy_flags(0..3) :: non_neg_integer()
  def privacy_flags(@public), do: 0x00
  def privacy_flags(@private), do: 0x01
  def privacy_flags(@neighbours_only), do: 0x02
  def privacy_flags(@roommates_only), do: 0x04
  def privacy_flags(_), do: 0x00

  @doc "Is `level` a ResidencePrivacyLevel?"
  def privacy_level?(level), do: level in [@public, @neighbours_only, @roommates_only, @private]

  @doc """
  The relation of a character (`%{id, account_id}`) to a residence: `:owner`,
  `:roommate`, `:neighbour` or `:visitor`, from the residence's owner id, the
  owner's account and its neighbours (`%{character_id => %{permission: n}}`).
  The owner's other characters are roommates, listed or not: they can't be
  invited, one account has one character online.
  """
  @spec relation(map(), map()) :: :owner | :roommate | :neighbour | :visitor | {:warparty, non_neg_integer()}
  # A warplot is its warparty's: `{:warparty, permissions}` for a member (BezgelorWorld.Warplots).
  def relation(%{guild_owner_id: guild_id}, %{id: character_id}) when is_integer(guild_id),
    do: BezgelorWorld.Warplots.relation(guild_id, character_id)

  def relation(%{owner_id: owner_id}, %{id: owner_id}), do: :owner

  def relation(%{owner_account_id: account_id}, %{account_id: account_id}) when is_integer(account_id),
    do: :roommate

  def relation(residence, %{id: character_id}) do
    case Map.get(Map.get(residence, :neighbours, %{}), character_id) do
      %{permission: permission} when permission in [@roommate, @account] -> :roommate
      %{} -> :neighbour
      nil -> :visitor
    end
  end

  @doc """
  May a character with `relation` enter a residence with `privacy_level`?
  The owner always; public: everyone; neighbours only: neighbours and
  roommates; roommates only: roommates; private: the owner alone. (NexusForever
  refuses Private and has TODOs for the other two.)
  """
  @spec may_visit?(0..3, atom()) :: boolean()
  def may_visit?(_level, :owner), do: true
  def may_visit?(_level, {:warparty, _permissions}), do: true
  def may_visit?(@public, _), do: true
  def may_visit?(@neighbours_only, relation), do: relation in [:neighbour, :roommate]
  def may_visit?(@roommates_only, relation), do: relation == :roommate
  def may_visit?(_, _), do: false

  @doc """
  The ServerHousingResult code for a visit refused by privacy: Visit_Private
  (26).
  """
  def visit_refusal, do: 26

  @doc """
  May a character with `relation` place, move and crate decor? The owner and
  roommates (the Lua's housing datachron: "Roommates can only modify interior &
  exterior decor"; NexusForever's `CanModifyResidence` has the roommate TODO).
  """
  def may_decorate?({:warparty, _permissions} = relation), do: Warplots.may?(relation, :decorate_warplot)
  def may_decorate?(relation), do: relation in [:owner, :roommate]

  @doc """
  May a character with `relation` destroy decor? The owner only (WildStar's Strain patch notes: "Roommates can no longer
  delete decor."); a roommate puts it in the crate. A warplot has no owner: the ranks that may decorate it.
  """
  def may_destroy?({:warparty, _permissions} = relation), do: may_decorate?(relation)
  def may_destroy?(relation), do: relation == :owner

  @doc "May a character with `relation` remodel, rename, set privacy and plugs? The owner only."
  def may_manage?(relation), do: relation == :owner

  @doc """
  ServerHousingOwnership for a relation: 2 IsMine, 1 CanEdit (roommates),
  0 CannotEdit.
  """
  def ownership(:owner), do: 2
  def ownership(:roommate), do: 1
  def ownership({:warparty, _permissions} = relation), do: if(may_decorate?(relation), do: 1, else: 0)
  def ownership(_), do: 0

  @doc "A relation as a word, for the logs and the events."
  @spec relation_name(atom() | tuple()) :: atom()
  def relation_name({:warparty, _permissions}), do: :warparty
  def relation_name(relation), do: relation

  # -- a new residence ----------------------------------------------------------------

  @doc "A new residence's name (NexusForever: \"<name>'s House\")."
  def default_name(character_name), do: "#{character_name}'s House"

  @doc """
  The plots of a new residence on `property_id` (HousingPlotInfo): plot 0 with
  the Construction Yard in the finished BuildState (4; NexusForever hardcodes
  the yard and sends 4, `Residence.Initialise` / `Plot.SetPlug`), the others
  empty facing east (NexusForever `Plot.Initialise`).
  """
  @spec default_plots(non_neg_integer()) :: [map()]
  def default_plots(property_id) do
    for plot <- Data.plots_for_property(property_id) do
      index = plot.housingPropertyPlotIndex

      plug =
        cond do
          index == 0 -> @construction_yard
          (plot.housingPlugItemIdDefault || 0) > 0 -> plot.housingPlugItemIdDefault
          true -> 0
        end

      %{
        index: index,
        plot_info_id: plot.id,
        plug_item_id: plug,
        plug_facing: @facing_east,
        build_state: if(plug > 0, do: @build_complete, else: 0)
      }
    end
  end

  @doc """
  The remodel columns of a new residence: 0, nothing chosen (as NexusForever).
  The client has no default of its own for a 0 part; ServerHousingResidences
  sends the house plug's HousingResidenceInfo defaults instead (`Exterior`).
  """
  def default_remodel do
    %{
      wallpaper_id: 0,
      roof_decor_info_id: 0,
      entryway_decor_info_id: 0,
      door_decor_info_id: 0,
      ground_wallpaper_id: 0,
      music_id: 0,
      sky_wallpaper_id: 0,
      flags: 0,
      resource_sharing: 0,
      garden_sharing: 0
    }
  end

  # -- decor --------------------------------------------------------------------------

  # RewardProperty ExtraDecorSlots, fed by entitlement 26 (the store's Décor Limit)
  @extra_decor_property 31
  @extra_decor_entitlement 26

  @doc """
  How many decor a residence may have placed on one side, inside or outside the house: GameFormula 1178 dataint0
  and 1097 dataint0 (500 each), plus the owner's ExtraDecorSlots (`extra_decor/1`), as the client's
  `GetCurrentMaxPlacedDecorInterior` (0x1406a9e20) and `...Exterior` (0x1406a9f10) count.
  `config :bezgelor_world, :housing_placed_decor_limit` overrides it.
  """
  @spec placed_limit(:interior | :exterior, non_neg_integer()) :: pos_integer()
  def placed_limit(side, extra \\ 0) do
    Application.get_env(:bezgelor_world, :housing_placed_decor_limit) ||
      formula(if(side == :exterior, do: 1097, else: 1178), :dataint0, 500) + extra
  end

  @doc """
  How many decor a residence may own in all (crate and placed): GameFormula 1035 dataint0 (1000) plus twice the
  owner's ExtraDecorSlots, as the client's `GetMaxOwnedDecor` (0x1406aa5a0), which it checks before it buys or
  places. `config :bezgelor_world, :housing_owned_decor_limit` overrides it.
  """
  @spec owned_limit(non_neg_integer()) :: pos_integer()
  def owned_limit(extra \\ 0) do
    Application.get_env(:bezgelor_world, :housing_owned_decor_limit) ||
      formula(1035, :dataint0, 1000) + 2 * extra
  end

  @doc "Is a side of the residence that has `count` placed decor full? The owner's extra slots are read only past the base."
  @spec placed_full?(map(), :interior | :exterior, non_neg_integer()) :: boolean()
  def placed_full?(residence, side, count),
    do: count >= placed_limit(side) and count >= placed_limit(side, extra_decor(residence))

  @doc "Would `total` decor be more than the residence may own? The owner's extra slots are read only past the base."
  @spec over_owned?(map(), non_neg_integer()) :: boolean()
  def over_owned?(residence, total),
    do: total > owned_limit() and total > owned_limit(extra_decor(residence))

  @doc "The ExtraDecorSlots of the residence owner's account, at most the entitlement's maxCount."
  @spec extra_decor(map()) :: non_neg_integer()
  def extra_decor(%{owner_account_id: account_id}) when is_integer(account_id) do
    most =
      case BezgelorData.Store.get_entitlement(@extra_decor_entitlement) do
        {:ok, %{maxCount: most}} -> most
        _ -> 0
      end

    account_id
    |> Tier.of()
    |> Rewards.value(Entitlements.counts(%{account_id: account_id}), @extra_decor_property, 0)
    |> trunc()
    |> max(0)
    |> min(most)
  rescue
    error ->
      # Read in the home's zone: a database that does not answer must not end it. The home has the base limits then.
      Logger.warning(
        "[Housing] Extra decor slots of account #{account_id} not read: #{Exception.message(error)}"
      )

      0
  catch
    :exit, reason ->
      Logger.warning(
        "[Housing] Extra decor slots of account #{account_id} not read: #{inspect(reason, limit: 5)}"
      )

      0
  end

  def extra_decor(_residence), do: 0

  defp formula(id, field, default) do
    case BezgelorData.Store.get_game_formula(id) do
      {:ok, row} -> Map.get(row, field) || default
      _ -> default
    end
  rescue
    _ -> default
  end

  @doc """
  Can decor with `info` be placed in a residence that has `placed` (a list of
  decor infos already placed)? `:ok`, or the ServerHousingResult:
  Decor_MustBeUnique (42) / Decor_ExceedsDecorLimit (22) over its
  HousingDecorLimitCategory's limit. (The residence's own limit counts each side
  of the house for itself: `placed_full?/3`.)
  """
  @spec placement_limits(map(), [map()]) :: :ok | {:error, non_neg_integer()}
  def placement_limits(info, placed) do
    category = Map.get(info, :housingDecorLimitCategoryId, 0) || 0
    category_limit = Data.category_limit(category)

    if category_limit != nil and
         Enum.count(placed, &((Map.get(&1, :housingDecorLimitCategoryId, 0) || 0) == category)) >=
           category_limit,
       do: {:error, if(category_limit == 1, do: 42, else: 22)},
       else: :ok
  end

  # Designed bounds for a placed decor's position, in the residence's own axes (`world_place/3`).
  @bounds %{x: 1024.0, z: 1024.0, y_min: -4096.0, y_max: 4096.0}

  @doc "The designed position bounds of placed decor."
  def bounds, do: @bounds

  # The origin of a residence's own axes in the world: the middle of plot 0, the house's.
  @origin {1472.0, -715.0, 1440.0}
  @residence_axes %{origin: @origin, turn: :quarter, scale: 1.0}

  # The house plot, whose decor is in the axes of the house's building.
  @house_plot 0

  # House plug world (HousingPlugItem worldIdPlug00..03) => where its building's model stands in the sky:
  # from `@origin`, how it is turned and its scale. The model's place in the plug world's cell (the world's area
  # props); its height plus the height of plot 0's WorldSocket (10663 / 8 - 2048) less the plug world's own
  # (World plugAverageHeight / 8 - 2048), as the client puts the cell down (`0x1405af080`).
  @buildings %{
    1266 => {{-1.238, -0.28, -1.029}, :quarter, 1.0},
    1279 => {{-1.781, -0.09, 1.809}, :quarter, 1.0},
    1281 => {{-0.658, -0.09, 3.496}, :quarter, 1.0},
    1829 => {{-3.498, -0.44, 4.227}, :quarter, 1.0},
    1830 => {{-0.74, 0.578, 0.607}, :quarter, 1.0},
    1919 => {{-2.369, 0.982, -0.453}, :quarter, 1.0},
    1923 => {{-0.035, 0.864, 0.242}, :quarter, 1.0},
    1928 => {{-0.676, 0.796, 0.941}, :quarter, 1.0},
    1937 => {{-0.498, -0.173, 2.586}, :quarter, 1.0},
    1995 => {{8.25, -0.399, -0.156}, :quarter, 0.9415132},
    2121 => {{0.301, -0.084, 2.957}, :quarter, 1.0},
    2131 => {{-2.719, -0.094, -8.518}, :quarter, 1.0},
    2138 => {{-2.023, 0.793, 2.105}, :quarter, 1.0},
    3175 => {{-0.057, -1.274, 0.0}, :none, 1.0},
    3343 => {{-0.055, 9.669, -1.625}, :none, 1.0},
    3408 => {{-0.006, -0.644, 0.01}, :quarter, 1.0},
    3461 => {{-0.121, 0.281, 0.141}, :quarter, 1.0},
    3509 => {{8.25, -0.399, -0.156}, :quarter, 0.9415132}
  }

  @type axes :: %{origin: {float(), float(), float()}, turn: :quarter | :none, scale: float()}

  @doc """
  The axes the position and rotation of a decor on plot `plot_index` of residence `r` are in, for `world_place/3`.

  The client (`0x1404c27a0`) reads decor on the house's plot (index 0: around the house, and everything inside it)
  from the house's building, and any other from the middle of the house's plot. Derived from the client; the two
  doors clients reported of plugs 80 and 293 are where these places have them. A house plug without an entry (the
  Construction Yard) has the residence's own axes. Which axes the client uses there is open: without a building it
  takes the decor's numbers as the place in the world, and whether the yard has a building is not known.
  """
  @spec decor_axes(map(), non_neg_integer() | nil) :: axes()
  def decor_axes(r, @house_plot) do
    with %{@house_plot => %{plug_item_id: plug_id}} <- Map.get(r, :plots),
         %{} = plug <- Data.plug(plug_id),
         {{dx, dy, dz}, turn, scale} <- Map.get(@buildings, Map.get(plug, :"worldIdPlug0#{house_facing(r)}")) do
      {ox, oy, oz} = @origin
      %{origin: {ox + dx, oy + dy, oz + dz}, turn: turn, scale: scale}
    else
      _ -> @residence_axes
    end
  end

  def decor_axes(_r, _plot_index), do: @residence_axes

  # The house stands the way its property faces (`Zone.HousingHooks`).
  defp house_facing(r) do
    case Data.property(Map.get(r, :property_info_id)) do
      %{housingFacingEnum: facing} -> facing(facing)
      _ -> @facing_east
    end
  end

  @doc """
  Where a placed decor is in the world: `{position, yaw}` from the position and rotation quaternion a decor
  update carries and the axes those are in (`decor_axes/2`). The residence's own have their origin in the middle
  of the house's plot #{inspect(@origin)} and are a quarter turn from the world's: `{ox + z, oy + y, oz - x}`,
  the yaw plus a quarter turn. Derived from a decor the client reported both ways as it was placed
  (ClientHousingDecorUpdate and ClientHousingPlaceDecor, which carries the place in the world): the two agree to
  the last bit of the floats.
  """
  @spec world_place({number(), number(), number()}, {number(), number(), number(), number()}, axes()) ::
          {{float(), float(), float()}, float()}
  def world_place({x, y, z}, {qx, qy, qz, qw}, axes \\ @residence_axes) do
    %{origin: {ox, oy, oz}, turn: turn, scale: s} = axes
    yaw = :math.atan2(2 * (qx * qz + qy * qw), 1 - 2 * (qx * qx + qy * qy))

    case turn do
      :quarter ->
        yaw = yaw + :math.pi() / 2
        {{ox + s * z, oy + s * y, oz - s * x}, :math.atan2(:math.sin(yaw), :math.cos(yaw))}

      :none ->
        {{ox + s * x, oy + s * y, oz + s * z}, yaw}
    end
  end

  # The client sends a position and rotation only for FreePlace (4),
  # WarplotFreePlace (7), Landscape (6) and Mannequin (8), and a scale only for
  # FreePlace and Landscape; other types carry zeros (filler 0x1404b89a0).
  @positioned_types [4, 6, 7, 8]
  @scaled_types [4, 6]

  @doc """
  Check a decor update that places (or moves) decor in the world: a placed
  DecorType; for the types that carry a position (free place, landscape,
  warplot, mannequin), a finite position inside the bounds and a non-zero
  rotation (normalized); for the scaled types (free place, landscape), a scale
  within the decor's HousingDecorInfo minScale..maxScale (0 in the table means
  no bound; a scale of 0 becomes 1.0); a plot of the residence (or none); a
  parent that is another decor of the residence. Hook and wallpaper decor (2,
  3) carry zeros and are kept as sent. Returns `{:ok, normalized}` or
  `{:error, result}` (Decor_InvalidPosition 20, Decor_CouldNotValidate 24).
  """
  @spec validate_placement(map(), map(), map()) :: {:ok, map()} | {:error, non_neg_integer()}
  def validate_placement(residence, info, update) do
    type = update.decor_type
    positioned? = type in @positioned_types

    with true <- type in @placed_types || {:error, 24},
         {:ok, update} <- check_position(update, positioned?),
         {:ok, update} <- check_scale(update, info, type in @scaled_types),
         true <- plot_ok?(residence, update.plot_index) || {:error, 20},
         true <- parent_ok?(residence, update) || {:error, 24} do
      {:ok, update}
    end
  end

  defp check_position(update, false) do
    if Enum.all?(Tuple.to_list(update.position) ++ Tuple.to_list(update.rotation), &finite?/1),
      do: {:ok, update},
      else: {:error, 20}
  end

  defp check_position(update, true) do
    {x, y, z} = update.position

    cond do
      not Enum.all?([x, y, z], &finite?/1) ->
        {:error, 20}

      abs(x) > @bounds.x or abs(z) > @bounds.z or y < @bounds.y_min or y > @bounds.y_max ->
        {:error, 20}

      normalize_quaternion(update.rotation) == :invalid ->
        {:error, 24}

      true ->
        {:ok, %{update | rotation: normalize_quaternion(update.rotation)}}
    end
  end

  defp check_scale(update, _info, false) do
    if finite?(update.scale), do: {:ok, %{update | scale: update.scale / 1}}, else: {:error, 24}
  end

  defp check_scale(update, info, true) do
    scale = if update.scale == 0, do: 1.0, else: update.scale / 1
    min_scale = Map.get(info, :minScale) || 0.0
    max_scale = Map.get(info, :maxScale) || 0.0

    cond do
      not finite?(scale) or scale <= 0 -> {:error, 24}
      min_scale > 0 and scale < min_scale - 0.001 -> {:error, 24}
      max_scale > 0 and scale > max_scale + 0.001 -> {:error, 24}
      true -> {:ok, %{update | scale: scale}}
    end
  end

  defp finite?(v) when is_float(v), do: v == v and abs(v) < 1.0e30
  defp finite?(v) when is_integer(v), do: true
  defp finite?(_), do: false

  defp plot_ok?(_residence, index) when index >= @no_plot, do: true
  defp plot_ok?(residence, index), do: Map.has_key?(residence.plots, index)

  defp parent_ok?(residence, update) do
    parent = Map.get(update, :parent_id, 0)
    parent == 0 or (parent != update.id and Map.has_key?(residence.decor, parent))
  end

  @doc "A unit quaternion from `{x, y, z, w}`, or `:invalid` (not finite or zero length)."
  def normalize_quaternion({x, y, z, w} = q) do
    if Enum.all?([x, y, z, w], &finite?/1) do
      len = :math.sqrt(x * x + y * y + z * z + w * w)

      if len < 1.0e-6,
        do: :invalid,
        else: if(abs(len - 1.0) < 1.0e-4, do: q, else: {x / len, y / len, z / len, w / len})
    else
      :invalid
    end
  end

  @doc """
  Is decor `info` in the housing vendor's catalogue? HousingDecorInfo flag 0x1 keeps a row out of it, as it does
  in the client's list (`HousingLib.GetDecorCatalogList`): 2,219 of the 3,248 rows, most of them without a price,
  which come from items, challenges and events.
  """
  @spec sold?(map()) :: boolean()
  def sold?(info), do: band(Map.get(info, :flags) || 0, 0x1) == 0

  @doc """
  The price of decor (HousingDecorInfo `cost` in `costCurrencyTypeId`):
  `{currency_type_id, amount}`, or nil when free.
  """
  @spec decor_price(map()) :: {pos_integer(), pos_integer()} | nil
  def decor_price(%{cost: cost, costCurrencyTypeId: currency}) when cost > 0 and currency > 0,
    do: {currency, cost}

  def decor_price(_), do: nil

  # -- remodel ------------------------------------------------------------------------

  @remodel_fields [
    {:wallpaper, :wallpaper_id, :wallpaper},
    {:roof, :roof_decor_info_id, :decor},
    {:entryway, :entryway_decor_info_id, :decor},
    {:door, :door_decor_info_id, :decor},
    {:sky, :sky_wallpaper_id, :sky},
    {:music, :music_id, :music},
    {:ground, :ground_wallpaper_id, :ground}
  ]

  @doc """
  The residence columns a ClientHousingRemodel changes: each non-zero field,
  checked as NexusForever's setters do (roof, entryway and door are
  HousingDecorInfo rows; wallpaper, sky, music and ground HousingWallpaperInfo
  rows, the last three with their flag 0x40 / 0x100 / 0x200), and the price of
  the options that changed (`[{currency, amount}]`, from the rows' cost). A
  field (0 = keep, as the client sends an untouched slot) equal to what the house
  shows now (`Exterior.current/2`, the default part included) changes nothing;
  a roof, entryway or door must fit the house's hooks (`Exterior.fits?/3`).
  An option the residence has bought before (`unlocked/2`) is free: a purchase
  unlocks the option for good, as Carbine described the remodel after launch
  (Engadget, 2014-08-20). A change adds the new option and the one it replaces
  to the residence's unlocks (`attrs` then carries `:unlocked_wallpapers` or
  `:unlocked_decor`), so a residence keeps what it showed before unlocks were kept.
  `{:ok, attrs, prices}` or `{:error, :invalid_option}`.

  `facts` (`Spell.Unit.player_facts/1` of the player who remodels) gives the
  prerequisite an option is locked by, its row's `prerequisiteIdUnlock`: an option
  not yet bought whose prerequisite the player does not meet is `{:error, :locked}`
  (the Sky Remodel, 85125, completes achievement 6873, which unlocks sky 205). Without
  `facts` no prerequisite is read.
  """
  @spec remodel(map(), map(), map() | nil) ::
          {:ok, map(), [{pos_integer(), pos_integer()}]}
          | {:error, :invalid_option | :locked}
  def remodel(residence, request, facts) do
    Enum.reduce_while(@remodel_fields, {:ok, %{}, []}, fn {key, column, kind},
                                                          {:ok, attrs, prices} ->
      case Map.get(request, key, 0) do
        0 ->
          {:cont, {:ok, attrs, prices}}

        id ->
          cond do
            id == Exterior.current(residence, column) ->
              {:cont, {:ok, attrs, prices}}

            not Exterior.fits?(residence, column, id) ->
              {:halt, {:error, :invalid_option}}

            row = remodel_row(kind, id) ->
              key = unlock_key(kind)
              owned = Map.get(attrs, key) || unlocked(residence, key)
              bought? = owned?(owned, kind, id)

              if not bought? and not unlock_met?(row, facts) do
                {:halt, {:error, :locked}}
              else
                prices = if bought?, do: prices, else: price(row, prices)
                owned = unlock(owned, [Exterior.current(residence, column), id])
                {:cont, {:ok, attrs |> Map.put(column, id) |> Map.put(key, owned), prices}}
              end

            true ->
              {:halt, {:error, :invalid_option}}
          end
      end
    end)
  end

  @doc """
  May a player with `facts` choose remodel option `id` of `kind` for a residence that owns `owned`: it is bought
  already, or its row's `prerequisiteIdUnlock` is met (`remodel/3`)?
  """
  @spec open?([non_neg_integer()], atom(), non_neg_integer(), map() | nil) :: boolean()
  def open?(owned, kind, id, facts) do
    row = remodel_row(kind, id)
    row != nil and (owned?(owned, kind, id) or unlock_met?(row, facts))
  end

  @doc """
  The remodel options residence `r` has bought: `:unlocked_wallpapers`
  (HousingWallpaperInfo ids: exterior walls, sky, music, ground, interior wallpaper) or
  `:unlocked_decor` (HousingDecorInfo ids: roof, entryway, door).
  """
  @spec unlocked(map(), :unlocked_wallpapers | :unlocked_decor) :: [non_neg_integer()]
  def unlocked(r, key), do: Map.get(r, key) || []

  @doc "`owned` with `ids` added (0, no option, is never kept)."
  @spec unlock([non_neg_integer()], [non_neg_integer()]) :: [non_neg_integer()]
  def unlock(owned, ids), do: Enum.uniq(owned ++ Enum.reject(ids, &(&1 in [0, nil])))

  @doc """
  Has a residence that owns `owned` (`unlocked/2`) bought remodel option `id` of `kind`?
  A HousingDecorInfo row (roof, entryway, door) by its id; a HousingWallpaperInfo row
  also when an owned row shares its `unlockIndex`, since the client keeps one unlock bit
  per index (`unlock_bits/1`) and shows every row of that index as bought. Index 0 is no
  unlock index: eight unrelated rows have it (HousingWallpaperInfo 1, 5, 53, 54, 55, 131,
  188 and 189: walls, a sky and a music, from 35 to 250,000 credits), so a row with it is
  owned by its id only.
  """
  @spec owned?([non_neg_integer()], atom(), non_neg_integer()) :: boolean()
  def owned?(owned, :decor, id), do: id in owned

  def owned?(owned, _kind, id) do
    index = unlock_index(id)
    id in owned or (index != nil and Enum.any?(owned, &(unlock_index(&1) == index)))
  end

  @doc """
  The 64 bytes of a residence's ServerHousingResidences entry: one bit per
  HousingWallpaperInfo `unlockIndex` it owns (byte `index >>> 3`, bit `index &&& 7`).
  With a row's bit set, the client's remodel lists (`HousingLib.GetRemodelSkyExteriorList`
  and the music, ground and exterior wallpaper lists) show that row at cost 0. Bit 0 is never
  set: index 0 is no unlock index (`owned?/3`), and with its bit set the client would show all
  eight rows that have it as bought, the 250,000-credit music among them, after a 35-credit wall.
  """
  @spec unlock_bits(map()) :: binary()
  def unlock_bits(r) do
    bits =
      r
      |> unlocked(:unlocked_wallpapers)
      |> Enum.map(&unlock_index/1)
      |> Enum.filter(&(&1 in 0..511))
      |> Enum.reduce(0, &bor(&2, bsl(1, &1)))

    <<bits::little-size(512)>>
  end

  defp unlock_index(id) do
    case Data.wallpaper(id) do
      # 0 is no unlock index (`owned?/3`).
      %{unlockIndex: index} when is_integer(index) and index > 0 -> index
      _ -> nil
    end
  end

  defp unlock_key(:decor), do: :unlocked_decor
  defp unlock_key(_kind), do: :unlocked_wallpapers

  defp remodel_row(:decor, id), do: Data.decor(id)

  defp remodel_row(kind, id), do: if(Data.wallpaper_kind?(id, kind), do: Data.wallpaper(id))

  # A row's prerequisiteIdUnlock (0 or none: open) decided by the player's facts; no facts, no lock.
  defp unlock_met?(_row, nil), do: true

  defp unlock_met?(row, facts),
    do: Prerequisite.decide(Map.get(row, :prerequisiteIdUnlock) || 0, facts) == true

  defp price(%{cost: cost, costCurrencyTypeId: currency}, prices) when cost > 0 and currency > 0,
    do: [{currency, cost} | prices]

  defp price(_row, prices), do: prices

  @doc "The neighbour harvest / garden split values (3 bits each)."
  def split_ok?(value), do: value in 0..7

  # -- plugs --------------------------------------------------------------------------

  @doc """
  Can `plug` (a HousingPlugItem row) go on `plot` (`%{plot_info_id}`)? A house
  plug (plot types 43-45) only on the house plot (HousingPlotType 42); any
  other plug on a plot of its own HousingPlotType. Nothing of type 42 goes on
  the house plot (see `@house_plug_types`). `:ok` or `{:error, result}`
  (Plug_InvalidPlug 33).
  """
  @spec plug_fits?(map(), map()) :: :ok | {:error, non_neg_integer()}
  def plug_fits?(plot, plug) do
    plot_type =
      case Data.plot_info(plot.plot_info_id) do
        %{plotType: type} -> type
        _ -> nil
      end

    plug_type = plug.housingPlotTypeId

    cond do
      plot_type == nil ->
        {:error, 33}

      plot_type == @house_plot_type ->
        if plug_type in @house_plug_types, do: :ok, else: {:error, 33}

      plug_type == plot_type ->
        :ok

      true ->
        {:error, 33}
    end
  end

  @doc """
  May `plug` be bought for `plot`, which holds `plot.plug_item_id` now? Not the plug that already stands there: the
  client asks for that one only to turn it, and only when its HousingPlugItem row has flag 0x10 (its
  `CanBeRotated`), which none of the 514 rows has. `:ok` or `{:error, result}` (Plug_InvalidPlug 33).
  """
  @spec new_plug?(map(), map()) :: :ok | {:error, non_neg_integer()}
  def new_plug?(%{plug_item_id: id}, %{id: id}), do: {:error, 33}
  def new_plug?(_plot, _plug), do: :ok

  @doc """
  How long a plug takes to build (HousingBuild.buildPreDelayTimeMS + the
  build times), in ms; 0 for a plug without a build.
  """
  @spec build_ms(map()) :: non_neg_integer()
  def build_ms(plug) do
    case {computed_build_ms(plug), Application.get_env(:bezgelor_world, :housing_build_ms)} do
      {ms, override} when ms > 0 and is_integer(override) -> override
      {ms, _} -> ms
    end
  end

  defp computed_build_ms(%{housingBuildId: id}) when is_integer(id) and id > 0 do
    case Data.build(id) do
      nil ->
        0

      build ->
        times = for i <- 0..7, do: Map.get(build, String.to_atom("buildTime0#{i}"), 0.0) || 0.0

        trunc(
          (build.buildPreDelayTimeMS || 0.0) + Enum.sum(times) +
            (build.buildPostDelayTimeMS || 0.0)
        )
    end
  end

  defp computed_build_ms(_), do: 0

  @doc """
  May a player with `facts` (`Spell.Unit.player_facts/1`) place `plug`? What its row asks for:
  `prerequisiteId00` to `02`, whose tooltips are "Level 50+", "Exile Only" or an achievement, and
  `prerequisiteIdUnlock`, the achievement of the plug's unlock item or its FABkit in the bags.
  `:ok` or `{:error, 32}` (Plug_PrereqNotMet). A condition the server cannot decide does not refuse:
  the client has judged it before it asked.
  """
  @spec plug_allowed?(map(), map()) :: :ok | {:error, non_neg_integer()}
  def plug_allowed?(plug, facts) do
    asked =
      for key <- [:prerequisiteId00, :prerequisiteId01, :prerequisiteId02, :prerequisiteIdUnlock],
          do: Map.get(plug, key) || 0

    if Enum.any?(asked, &(Prerequisite.decide(&1, facts) == false)), do: {:error, 32}, else: :ok
  end

  @doc """
  Is the plug offered on the plug vendor? Not a plug flagged internal
  (HousingPlugItem flag 0x2), and not a plug of the house plot's own type (42),
  which no plot takes (see `plug_fits?/2`).
  """
  def vendor_plug?(%{flags: flags, housingPlotTypeId: type}),
    do: band(flags || 0, 0x2) == 0 and type > 0 and type != @house_plot_type

  def vendor_plug?(_), do: false

  @doc """
  The plug a stored house plot should hold: `plug_id` when it fits the plot (or
  the plot holds none or isn't the house plot). A stored house that doesn't fit
  (the "Granok House", 125, sold before `plug_fits?/2` refused it) becomes the
  house on offer with the same HousingResidenceInfo (125 -> the Cozy Granok
  House, 80: the same four worlds and the same interior), else the Construction
  Yard. Without this the owner could never load the residence again.
  """
  @spec settled_house_plug(map(), non_neg_integer()) :: non_neg_integer()
  def settled_house_plug(plot, plug_id) do
    with true <- plug_id > 0,
         %{plotType: @house_plot_type} <- Data.plot_info(plot.plot_info_id),
         %{} = plug <- Data.plug(plug_id),
         {:error, _} <- plug_fits?(plot, plug) do
      same_house(plot, plug_id) || @construction_yard
    else
      _ -> plug_id
    end
  end

  defp same_house(plot, plug_id) do
    case Data.plug_residence_info(plug_id) do
      nil ->
        nil

      info ->
        Data.plugs()
        |> Enum.filter(
          &(Data.plug_residence_info(&1.id) == info and vendor_plug?(&1) and
              plug_fits?(plot, &1) == :ok)
        )
        |> Enum.map(& &1.id)
        |> Enum.min(fn -> nil end)
    end
  end

  @doc "A HousingPlugFacing value (0..3; 4 Default becomes east)."
  def facing(f) when f in 0..3, do: f
  def facing(_), do: @facing_east
end
