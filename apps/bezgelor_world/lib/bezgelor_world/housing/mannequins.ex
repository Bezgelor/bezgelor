defmodule BezgelorWorld.Housing.Mannequins do
  @moduledoc """
  The mannequins of a residence, pure: the two decor (HousingDecorInfo 726, male, and
  1334, female) that wear a costume and stand in a pose.

  A decor map holds `mannequin: %{index, pose, visibility_mask, items}` for a mannequin
  and `mannequin: nil` for every other decor:

    * `index` (0..4): the client keeps five mannequin costumes, by index, and finds the
      one of a mannequin by the index its decor entry names. So no two placed mannequins
      of a home have the same one. It means nothing outside the zone and is not stored:
      a loaded home's mannequins are numbered by decor id. nil in the crate.
    * `pose`: a HousingMannequinPose row (1 Stand, 2 Flex, 3 Combat).
    * `visibility_mask` and `items` (`%{slot => %{item2_id, dye_data}}`): its costume, as
      `BezgelorDb.Costumes` has a character's.

  On the wire the two numbers share the decor entry's mannequin field: the index in the
  low 16 bits, the pose in the high 16. The client opens its costume window by itself
  when a player uses a mannequin, and shows there the costume it was last sent for the
  index (ServerCostume, type 1), so every mannequin's is sent to a player who enters, an
  undressed one's too: the client may still hold the one of another home.

  A mannequin that wears something can't be put in the crate or destroyed by a player
  (`dressed?/1`). One the house puts in the crate, with a plug that is removed, keeps its
  clothes there.
  """

  import Bitwise

  alias BezgelorData.Housing, as: Data
  alias BezgelorProtocol.Appearance
  alias BezgelorProtocol.Packets.World.ServerCostume

  # HousingDecorInfo.hookTypeId of the mannequins.
  @hook_type 54
  # The client's mannequin costumes. HousingDecorLimitCategory 1 allows as many in a home.
  @count 5
  # HousingMannequinPose.
  @poses 1..3
  @default_pose 1
  # Every slot shown, as a character's costume starts.
  @all_shown 0xFFFF_FFFF
  @slots 0..6
  # StandState of a unit that takes the pose of the decor it is attached to.
  @stand_state 13

  # Creature2 => {race, sex} of its model (Creature2DisplayInfo 29204 and 30222, both the
  # Exile Human's), which a change of its visuals has to name.
  @bodies %{47_305 => {1, 0}, 56_135 => {1, 1}}

  # LocalizedText 477001: "Items are still equipped on the mannequin."
  @dressed_text 477_001

  @type mannequin :: %{
          index: 0..4 | nil,
          pose: 1..3,
          visibility_mask: non_neg_integer(),
          items: %{non_neg_integer() => map()}
        }

  @doc "The StandState a mannequin's unit is created with."
  def stand_state, do: @stand_state

  @doc "The race and sex of a mannequin's model, by its creature; nil for another creature."
  @spec body(non_neg_integer()) :: {non_neg_integer(), 0..1} | nil
  def body(creature_id), do: Map.get(@bodies, creature_id)

  @doc "The LocalizedText that tells why a mannequin can't be removed."
  def dressed_text, do: @dressed_text

  # -- a decor's mannequin ------------------------------------------------------------

  @doc "An undressed mannequin for a HousingDecorInfo id, or nil when that decor isn't one."
  @spec new(non_neg_integer()) :: mannequin() | nil
  def new(decor_info_id) do
    case Data.decor(decor_info_id) do
      %{hookTypeId: @hook_type} ->
        %{index: nil, pose: @default_pose, visibility_mask: @all_shown, items: %{}}

      _ ->
        nil
    end
  end

  @doc "The mannequin of a `ResidenceDecor` row (without its index), or nil."
  @spec from_db(map()) :: mannequin() | nil
  # Interior wallpaper (type 3) holds a HousingWallpaperInfo id.
  def from_db(%{decor_type: 3}), do: nil

  def from_db(row) do
    with %{} = m <- new(row.decor_info_id) do
      pairs = Enum.zip(row.mannequin_items || [], row.mannequin_dyes || [])

      items =
        for {{item, dyes}, slot} <- Enum.with_index(pairs),
            into: %{},
            do: {slot, %{item2_id: item, dye_data: dyes}}

      %{
        m
        | pose: pose(row.mannequin_pose, m.pose),
          visibility_mask: row.mannequin_mask || @all_shown,
          items: items
      }
    end
  end

  @doc "The `ResidenceDecor` columns of a decor's mannequin."
  @spec to_db(mannequin() | nil) :: map()
  def to_db(nil),
    do: %{mannequin_pose: nil, mannequin_mask: nil, mannequin_items: nil, mannequin_dyes: nil}

  def to_db(m) do
    %{
      mannequin_pose: m.pose,
      mannequin_mask: m.visibility_mask,
      mannequin_items: for(slot <- @slots, do: piece(m, slot).item2_id),
      mannequin_dyes: for(slot <- @slots, do: piece(m, slot).dye_data)
    }
  end

  defp piece(m, slot), do: Map.get(m.items, slot, %{item2_id: 0, dye_data: 0})

  @doc "Does this decor wear anything? False for a decor that isn't a mannequin."
  @spec dressed?(map() | nil) :: boolean()
  def dressed?(%{mannequin: %{items: items}}),
    do: Enum.any?(items, fn {_slot, piece} -> piece.item2_id > 0 end)

  def dressed?(_decor), do: false

  # -- its place in the home ----------------------------------------------------------

  @doc "Number the placed mannequins of a loaded home, by decor id."
  @spec number(%{integer() => map()}) :: %{integer() => map()}
  def number(decor) do
    decor
    |> placed()
    |> Enum.sort_by(& &1.id)
    |> Enum.with_index()
    |> Enum.reduce(decor, fn {d, index}, acc ->
      Map.put(acc, d.id, put_in(d.mannequin.index, index))
    end)
  end

  @doc """
  The mannequin of decor `d` once `update` (a ClientHousingDecorUpdate entry) has placed
  or moved it among `decor`, the home's: its own index, else the one the client chose when
  no other has it, else the first free one; the pose the client names, else its own.
  """
  @spec place(%{integer() => map()}, map(), map()) :: mannequin() | nil
  def place(_decor, %{mannequin: nil}, _update), do: nil

  def place(decor, %{mannequin: m} = d, update) do
    {wanted, pose} = unpack(Map.get(update, :mannequin, 0) || 0)
    used = for other <- placed(decor), other.id != d.id, do: other.mannequin.index
    free = Enum.to_list(0..(@count - 1)) -- used

    index = Enum.find([m.index, wanted], &(&1 in free)) || List.first(free)
    %{m | index: index, pose: pose(pose, m.pose)}
  end

  def place(_decor, _d, _update), do: nil

  @doc "The mannequin of a decor that went into the crate: without an index, its clothes kept."
  @spec crate(map()) :: mannequin() | nil
  def crate(%{mannequin: %{} = m}), do: %{m | index: nil}
  def crate(_decor), do: nil

  defp pose(pose, _own) when pose in @poses, do: pose
  defp pose(_pose, own), do: own

  @doc "The placed mannequins among a home's decor."
  @spec placed(%{integer() => map()}) :: [map()]
  def placed(decor),
    do: for({_id, %{mannequin: %{}, decor_type: t} = d} when t != 0 <- decor, do: d)

  # -- the wire -----------------------------------------------------------------------

  @doc "A decor entry's mannequin field (0 for other decor and in the crate)."
  @spec packed(map()) :: non_neg_integer()
  def packed(%{mannequin: %{index: index, pose: pose}}) when is_integer(index),
    do: index ||| pose <<< 16

  def packed(_decor), do: 0

  @doc "The index and the pose of a decor entry's mannequin field."
  @spec unpack(non_neg_integer()) :: {non_neg_integer(), non_neg_integer()}
  def unpack(field), do: {field &&& 0xFFFF, field >>> 16}

  @doc "A placed mannequin's costume, in the shape of `BezgelorDb.Costumes`."
  @spec costume(mannequin()) :: map()
  def costume(m), do: Map.take(m, [:index, :visibility_mask, :items])

  @doc "ServerCostume for every placed mannequin of `decor` whose costume or index is not what it was in `before`."
  @spec costume_packets(%{integer() => map()}, %{integer() => map()}) :: [struct()]
  def costume_packets(decor, before \\ %{}) do
    for d <- decor |> placed() |> Enum.sort_by(& &1.id),
        costume = costume(d.mannequin),
        costume != before |> Map.get(d.id) |> costume_before(),
        do: %ServerCostume{costume: costume, type: 1}
  end

  defp costume_before(%{mannequin: %{} = m}), do: costume(m)
  defp costume_before(_decor), do: nil

  @doc "What a mannequin shows (`{item_slot, display_id, colour_set_id, dye_data}`); nothing for other decor."
  @spec visuals(map()) :: [Appearance.visual()]
  def visuals(%{mannequin: %{} = m}), do: Appearance.apply_costume([], costume(m))
  def visuals(_decor), do: []

  # -- dressing -----------------------------------------------------------------------

  @doc """
  A ClientCostumeSave for a mannequin without the dyes of its empty slots: the client's
  editor starts from the dyes of the gear the player wears, and nothing is there to dye.
  """
  @spec request(map()) :: map()
  def request(%{parts: parts} = request) do
    %{
      request
      | parts:
          Enum.map(parts, &if(&1.item2_id == 0, do: %{&1 | dye_ramp_ids: [0, 0, 0]}, else: &1))
    }
  end

  @doc "The decor in the costume of a checked save: `mask` and `items` (`%{slot => %{item2_id, dye_data}}`)."
  @spec dress(map(), non_neg_integer(), map()) :: map()
  def dress(%{mannequin: m} = d, mask, items),
    do: %{d | mannequin: %{m | visibility_mask: mask, items: items}}
end
