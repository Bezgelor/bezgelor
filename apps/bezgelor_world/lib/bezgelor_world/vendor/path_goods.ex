defmodule BezgelorWorld.Vendor.PathGoods do
  @moduledoc """
  What the Path Hoard-O-Tron 4000 (Thayd and Illium) asks of a buyer before it sells a good.

  It sells again what a path has given: clothes, decor, flairs, FABkits and unlocks. A player gets each of them for a
  level of the path, so the merchant sells it to who has reached that level:

    * **a good of one path** (`@level_goods`): the level on that path, whether or not it is the character's active one.
      A level on another path does not do;
    * **a Festival FABkit** (`@fabkits`): the level on any path, or the achievement for having unlocked the kit;
    * **a Front Flair** (`front_flairs/0`): nothing.

  The client has a Prerequisite row for each ("Requires Soldier Path Rank 19 or higher."). Sent with a good, it switches the
  Buy button off and prints the line in the tooltip. Its rows ask for the path to be the active one, which we don't, so
  the row goes only to a buyer who lacks the level (`unmet/2`). The purchase asks the same question again.

  docs/design/designed-values.md, "The Path Hoard-O-Tron 4000 asks for the path level".
  """

  alias BezgelorData.Paths
  alias BezgelorDb.Achievements
  alias BezgelorDb.Paths, as: DbPaths

  # Thayd, Illium.
  @merchants [65_986, 66_022]

  # The Front Flairs of the mounts (Explorer, Scientist, Settler, Soldier). On retail they asked for the finished Southern
  # Grimvault path episode.
  @front_flairs [40_409, 40_424, 40_430, 40_433]

  # Goods the merchant does not offer yet. `[]`: the Front Flairs are sold to everybody; `@front_flairs`: to nobody.
  @not_yet_sold []

  # {path, level, the client's Prerequisite row, goods}. Paths: Soldier 0, Settler 1, Scientist 2, Explorer 3. The level is
  # the one at which PathLevel gives the good; 49985 to 49992 are the AMP and ability unlocks (update of September 11, 2014).
  @level_goods [
    {0, 6, 33_818, [44_812, 19_282]},
    {0, 9, 33_821, [44_810, 19_280]},
    {0, 10, 33_822, [30_562]},
    {0, 13, 33_825, [44_813, 19_283]},
    {0, 15, 33_827, [49_985]},
    {0, 16, 33_828, [44_811, 19_281]},
    {0, 19, 33_831, [44_809, 19_279]},
    {0, 21, 33_833, [44_814, 19_284]},
    {0, 24, 31_000, [40_434]},
    {0, 26, 31_002, [40_435]},
    {0, 30, 31_020, [49_989]},
    {1, 6, 33_844, [44_818, 19_288]},
    {1, 9, 33_847, [44_816, 19_286]},
    {1, 10, 33_848, [31_319]},
    {1, 13, 33_851, [44_819, 19_289]},
    {1, 15, 33_853, [49_986]},
    {1, 16, 33_854, [44_817, 19_287]},
    {1, 19, 33_857, [44_815, 19_285]},
    {1, 21, 33_859, [44_820, 19_290]},
    {1, 24, 33_860, [40_431]},
    {1, 26, 33_862, [40_432]},
    {1, 30, 33_866, [49_990]},
    {2, 6, 33_876, [44_824, 19_294]},
    {2, 9, 33_879, [44_822, 19_292]},
    {2, 10, 33_880, [30_690]},
    {2, 13, 33_883, [44_825, 19_295]},
    {2, 15, 33_885, [49_987]},
    {2, 16, 33_886, [44_823, 19_293]},
    {2, 19, 33_889, [44_821, 19_291]},
    {2, 21, 33_891, [44_826, 19_296]},
    {2, 24, 33_893, [40_425]},
    {2, 26, 33_895, [40_426]},
    {2, 30, 33_899, [49_991]},
    {3, 6, 33_905, [44_830, 19_300]},
    {3, 9, 33_908, [44_828, 19_298]},
    {3, 10, 33_909, [30_563]},
    {3, 13, 33_912, [44_831, 19_301]},
    {3, 15, 33_914, [49_988]},
    {3, 16, 33_915, [44_829, 19_299]},
    {3, 19, 33_918, [44_827, 19_297]},
    {3, 21, 33_920, [44_832, 19_302]},
    {3, 24, 33_921, [40_410]},
    {3, 26, 33_923, [40_411]},
    {3, 30, 33_927, [49_992]}
  ]

  # Festival FABkit => {level, the achievement for having unlocked it, the client's Prerequisite row}.
  @fabkits %{
    20_547 => {8, 3_368, 30_320},
    20_565 => {11, 3_369, 30_321},
    20_587 => {15, 3_370, 30_322},
    20_750 => {20, 3_371, 30_323},
    20_665 => {25, 3_372, 30_324},
    20_704 => {29, 3_373, 30_325}
  }

  @requirements for {path, level, row, items} <- @level_goods,
                    item <- items,
                    into:
                      Map.new(@fabkits, fn {kit, {level, achievement, row}} ->
                        {kit, {:any_path, level, achievement, row}}
                      end),
                    do: {item, {:path, path, level, row}}

  @doc "The creatures that sell the path goods, Thayd's and Illium's."
  @spec merchants() :: [pos_integer()]
  def merchants, do: @merchants

  @doc "The four Front Flairs, which ask for nothing."
  @spec front_flairs() :: [pos_integer()]
  def front_flairs, do: @front_flairs

  @doc "Is the good offered at all?"
  @spec on_sale?(pos_integer()) :: boolean()
  def on_sale?(item_id), do: not Enum.member?(@not_yet_sold, item_id)

  @doc "What a good asks for: `{:path, path, level, row}`, `{:any_path, level, achievement, row}` or nil."
  @spec requirement(pos_integer()) ::
          {:path, 0..3, pos_integer(), pos_integer()}
          | {:any_path, pos_integer(), pos_integer(), pos_integer()}
          | nil
  def requirement(item_id), do: @requirements[item_id]

  @doc "Which of `item_ids` the character may not buy yet, with the client's Prerequisite row that says why."
  @spec unmet(integer(), [pos_integer()]) :: %{pos_integer() => pos_integer()}
  def unmet(character_id, item_ids) do
    case for id <- item_ids, asked = requirement(id), do: {id, asked} do
      [] ->
        %{}

      asked ->
        levels = levels(character_id)

        for {item_id, requirement} <- asked,
            not met?(requirement, levels, character_id),
            into: %{},
            do: {item_id, elem(requirement, 3)}
    end
  end

  defp met?({:path, path, level, _row}, levels, _character_id), do: levels[path] >= level

  defp met?({:any_path, level, achievement, _row}, levels, character_id) do
    Enum.any?(levels, fn {_path, reached} -> reached >= level end) or
      Achievements.completed_any?(character_id, [achievement])
  end

  # (The active path only matters for `unlocked`, which is not read here.)
  defp levels(character_id) do
    for {path, entry} <- DbPaths.entries(character_id, 0),
        into: %{},
        do: {path, Paths.level_for_xp(path, entry.total_xp)}
  end
end
