defmodule BezgelorMod.AccountAchievements.Classify do
  @moduledoc """
  Which of the categories the `exclude` setting names an achievement belongs to, from Achievement.tbl:

    * `:realm_first`: achievement type 116 ("Realm First: ...");
    * `:class`: a prerequisite of type 3 (the character's class);
    * `:path`: the Paths category, or a prerequisite on the character's path (types 52, 53, 54, 61, 67, 91, 155);
    * `:pvp`: the PvP category or one below it.
  """

  alias BezgelorData.Store

  @type_realm_first 116
  @prerequisite_class 3
  @prerequisite_path [52, 53, 54, 61, 67, 91, 155]
  @category_pvp 7
  @category_paths 9

  @doc "The categories of achievement `id` (empty for an achievement the tables do not know)."
  @spec categories(non_neg_integer()) :: [:realm_first | :class | :path | :pvp]
  def categories(id) do
    case Store.get_achievement(id) do
      {:ok, a} ->
        prerequisites = prerequisite_types(a)
        root = root_category(a.achievementCategoryId)

        []
        |> add(:realm_first, a.achievementTypeId == @type_realm_first)
        |> add(:class, @prerequisite_class in prerequisites)
        |> add(
          :path,
          root == @category_paths or Enum.any?(prerequisites, &(&1 in @prerequisite_path))
        )
        |> add(:pvp, root == @category_pvp)
        |> Enum.reverse()

      :error ->
        []
    end
  end

  @doc "Is the achievement in one of the categories of `exclude` (`\"realm_first,pvp\"`)?"
  @spec excluded?(non_neg_integer(), String.t()) :: boolean()
  def excluded?(id, exclude) do
    names = for name <- String.split(exclude, ","), name = String.trim(name), name != "", do: name
    names != [] and Enum.any?(categories(id), &(Atom.to_string(&1) in names))
  end

  defp add(list, category, true), do: [category | list]
  defp add(list, _category, false), do: list

  defp prerequisite_types(a) do
    for key <- [:prerequisiteId, :prerequisiteIdServer],
        id = Map.get(a, key, 0),
        id != 0,
        {:ok, p} <- [Store.get_prerequisite(id)],
        i <- 0..2,
        type = Map.get(p, :"prerequisiteTypeId#{i}", 0),
        type != 0,
        do: type
  end

  # The top of the category's parent chain (the tables have categories a few levels deep).
  defp root_category(id, depth \\ 0)

  defp root_category(id, depth) when depth < 8 do
    case Store.get_achievement_category(id) do
      {:ok, %{achievementCategoryIdParent: parent}} when parent not in [0, nil] ->
        root_category(parent, depth + 1)

      _ ->
        id
    end
  end

  defp root_category(id, _depth), do: id
end
