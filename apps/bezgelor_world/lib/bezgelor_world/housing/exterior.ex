defmodule BezgelorWorld.Housing.Exterior do
  @moduledoc """
  The house's exterior as ServerHousingResidences carries it, pure: the
  HousingResidenceInfo row of the house plug and the roof, entryway, door and
  exterior wallpaper the client draws.

  What the client does with them (decompiled client):

  * `0x1405abf80` (when the house plot finishes building, and on every
    residence update with unchanged flags) attaches the roof, entryway, door and
    wallpaper ids as they arrive. An id of 0 attaches nothing, and when all four
    are 0 it attaches none at all: the house is drawn as the bare plug model,
    without roof, door or steps. There is no client-side default.
  * The Remodel lists (`0x140734ec0`, `0x140734fc0`, `0x1407355f0`, Lua
    `HousingLib.GetRemodelRoofList` and the like) offer the decor whose
    `hookTypeId` is that of the ResidenceInfoId row's default roof / entryway /
    door; without a row they use hook type 63, which no decor has (empty lists).
  * Decor placement on the house's hooks (`0x1404c1230`, `0x1405b2450`) and the
    inside/outside entrances (`0x1405af080`) read the same row.

  So the server sends the house plug's row (`BezgelorData.Housing.plug_residence_info/1`)
  and, for each part, the player's remodel choice when it fits this house (its
  hook type is the row's) or else the row's default. The stored columns stay 0
  until the player picks something, so a residence keeps working when its
  house plug changes, and a choice made for one house comes back with it.
  """

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store

  # The house plot (HousingPropertyPlotIndex 0).
  @house_plot 0

  @parts [
    {:roof, :roof_decor_info_id, :housingDecorInfoIdDefaultRoof},
    {:entryway, :entryway_decor_info_id, :housingDecorInfoIdDefaultEntryway},
    {:door, :door_decor_info_id, :housingDecorInfoIdDefaultDoor}
  ]

  @doc "The house plug on the house plot, or 0."
  @spec house_plug(map()) :: non_neg_integer()
  def house_plug(r) do
    case get_in(r, [:plots, @house_plot]) do
      %{plug_item_id: plug} when is_integer(plug) -> plug
      _ -> 0
    end
  end

  @doc "The HousingResidenceInfo id of the residence's house plug, or 0."
  @spec residence_info_id(map()) :: non_neg_integer()
  def residence_info_id(r), do: Data.plug_residence_info(house_plug(r)) || 0

  # WorldZone "Indoors", the parent of every room of a house (412, 434 to 442).
  @indoors 1799
  # The room of the houses with one, and the first of those with more.
  @first_room 412

  @doc "Is WorldZone `zone_id` a room of a house: one the client can show an interior option in?"
  @spec room?(non_neg_integer()) :: boolean()
  def room?(zone_id), do: match?({:ok, %{parent_zone_id: @indoors}}, Store.get(:zones, zone_id))

  @doc """
  The room (WorldZone id) behind the front door of residence `r`'s house: that of the door's place in the
  house's HousingResidenceInfo row (some rows have it under Outside), 412 for a house without one.
  """
  @spec entrance_room(map()) :: pos_integer()
  def entrance_room(r) do
    row = Data.residence_info(residence_info_id(r)) || %{}

    Enum.find_value(
      [
        :worldLocation2IdInside00,
        :worldLocation2IdInside02,
        :worldLocation2IdOutside00,
        :worldLocation2IdOutside02
      ],
      @first_room,
      fn column ->
        with id when is_integer(id) and id > 0 <- Map.get(row, column),
             {:ok, %{worldZoneId: zone_id}} <- Store.get_world_location(id),
             true <- room?(zone_id) do
          zone_id
        else
          _ -> nil
        end
      end
    )
  end

  @doc """
  What ServerHousingResidences sends for the house: `%{residence_info_id,
  wallpaper, roof, entryway, door}`.
  """
  @spec parts(map()) :: map()
  def parts(r) do
    info = Data.residence_info(residence_info_id(r))

    base = %{
      residence_info_id: if(info, do: info.id, else: 0),
      wallpaper: wallpaper(r, info)
    }

    Enum.reduce(@parts, base, fn {key, column, _default} = part, acc ->
      Map.put(acc, key, part(Map.get(r, column) || 0, part, info))
    end)
  end

  @doc """
  The value a remodel column has now, as the client shows it (the effective
  part for roof, entryway, door and wallpaper; the column for the others).
  """
  @spec current(map(), atom()) :: non_neg_integer()
  def current(r, :wallpaper_id), do: parts(r).wallpaper

  def current(r, column) do
    case List.keyfind(@parts, column, 1) do
      {key, _, _} -> Map.fetch!(parts(r), key)
      nil -> Map.get(r, column) || 0
    end
  end

  @doc """
  May HousingDecorInfo `decor_info_id` go on this house as `column` (roof,
  entryway or door)? Its hook type must be that of the row's default for the
  slot, as the client's Remodel list requires. Without a row nothing is known
  about the house's hooks and any decor is allowed (NexusForever's check).
  """
  @spec fits?(map(), atom(), non_neg_integer()) :: boolean()
  def fits?(r, column, decor_info_id) do
    case {List.keyfind(@parts, column, 1), Data.residence_info(residence_info_id(r))} do
      {nil, _} -> true
      {_, nil} -> true
      {part, info} -> hook_matches?(decor_info_id, part, info)
    end
  end

  defp wallpaper(r, info) do
    case r.wallpaper_id || 0 do
      0 when info != nil -> info.housingWallpaperInfoIdDefault
      id -> id
    end
  end

  # No row: the column as it is (NexusForever).
  defp part(id, _part, nil), do: id
  defp part(0, {_, _, default}, info), do: Map.fetch!(info, default)

  defp part(id, {_, _, default} = part, info),
    do: if(hook_matches?(id, part, info), do: id, else: Map.fetch!(info, default))

  defp hook_matches?(id, {_, _, default}, info) do
    with %{hookTypeId: want} <- Data.decor(Map.fetch!(info, default)),
         %{hookTypeId: ^want} <- Data.decor(id) do
      true
    else
      _ -> false
    end
  end
end
