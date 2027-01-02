defmodule BezgelorWorld.Why.Item do
  @moduledoc """
  Why an item cannot be used or equipped (`/c why <item name>`, docs/design/player-commands.md).

  The server's one check on who may wear an item is `BezgelorWorld.Marketplace.Rules.equippable_by?/5`
  (the Item2 columns `required_level`, `class_required`, `race_required` and `faction_required`,
  the same the client reads). This module asks it, and when it says no, names which column
  failed. It looks only at items the player carries (`item_ids`), and says nothing about an
  item's binding, since binding is no reason an item cannot be used.
  """

  alias BezgelorCore.ItemClass
  alias BezgelorData.Store
  alias BezgelorWorld.Marketplace.Rules
  alias BezgelorWorld.Why.Prereq

  @type match :: %{item_id: non_neg_integer(), name: String.t()}

  @doc "Carried items whose name contains `query`: exact first, then shorter names."
  @spec find(String.t(), [non_neg_integer()]) :: [match()]
  def find(query, item_ids) do
    needle = String.downcase(String.trim(query))

    if String.length(needle) < 3 do
      []
    else
      item_ids
      |> Enum.uniq()
      |> Enum.flat_map(fn id ->
        case name(id) do
          nil -> []
          name -> if String.contains?(String.downcase(name), needle), do: [%{item_id: id, name: name}], else: []
        end
      end)
      |> Enum.sort_by(&{String.downcase(&1.name) != needle, String.length(&1.name)})
    end
  end

  @doc "An item's name, or nil."
  @spec name(non_neg_integer()) :: String.t() | nil
  def name(item_id) do
    with {:ok, %{name_text_id: text_id}} when is_integer(text_id) and text_id > 0 <- Store.get(:items, item_id),
         {:ok, name} <- BezgelorData.get_text(text_id) do
      name
    else
      _ -> nil
    end
  end

  @doc "The reasons the player cannot use the item: `[]` when the server's check passes."
  @spec blockers(match(), map()) :: [map()]
  def blockers(%{item_id: item_id}, snap) do
    c = snap.character
    level = snap.level || 1
    race = Map.get(c, :race, 0)
    class = Map.get(c, :class, 0)
    faction = Map.get(c, :faction_id, 0)

    if Rules.equippable_by?(item_id, race, class, faction, level) do
      []
    else
      item = with {:ok, item} <- Store.get(:items, item_id), do: item, else: (_ -> %{})

      [
        if(Map.get(item, :required_level, 0) > level, do: "needs level #{item.required_level} (you are level #{level})"),
        if(not ItemClass.allows?(req(item, :class_required), class), do: class_only(req(item, :class_required))),
        if(req(item, :race_required) not in [0, race], do: "#{Prereq.race_name(item.race_required)} only"),
        if(req(item, :faction_required) not in [0, faction], do: "#{Prereq.faction_name(item.faction_required)} only")
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.map(&%{kind: :known, tag: nil, text: &1})
    end
  end

  defp req(item, key), do: Map.get(item, key, 0)

  defp class_only(mask) do
    case ItemClass.classes(mask) do
      [] -> "another class only"
      ids -> Enum.map_join(ids, " or ", &Prereq.class_name/1) <> " only"
    end
  end
end
