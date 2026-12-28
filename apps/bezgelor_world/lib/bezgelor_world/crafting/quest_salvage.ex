defmodule BezgelorWorld.Crafting.QuestSalvage do
  @moduledoc """
  What salvaging a quest's item gives. A few quests push an item that is in the client's
  `SalvageException` table and ask for other items, to be got "by salvaging the" pushed item
  ("Collect a Dusty Power Core by salvaging the Unusable Crafting Prototype in Bloodfire Village";
  quests 9035, 9044, 9048 and 9049 push item 32895 and collect 32896 and 32897). No client table
  holds the yield of a salvage, so the ordinary roll would give crafting materials and the quest
  could never progress (prod reports 129 and 149).

  The same holds for a salvage exception the quest does not push but tells the player to salvage:
  Chromatic Magnificence (9083 in Thayd, 9102 in Illium) says "recover the $(item=34057) ...,
  salvage it to obtain $(item=34058)" and collects 34058; the Damaged Protostar Dye Collection
  34057 is picked up in the world, and the ordinary roll gave Iron Chunks (report 1331).

  The yield is **derived** from the quest data: for a salvage exception that a quest pushes, or
  that a text of the quest or of its objectives names in a sentence about salvaging, the items of
  the quest's CollectItem objectives (type 4), the objective's count of each. Every other salvage
  keeps the ordinary roll of `BezgelorWorld.Crafting.Salvage`.
  """

  alias BezgelorData.{Store, Tradeskills}

  @collect_item 4
  @pushed_keys [:pushed_itemId0, :pushed_itemId01, :pushed_itemId02, :pushed_itemId03, :pushed_itemId04, :pushed_itemId05]
  @objective_keys [:objective0, :objective01, :objective02, :objective03, :objective04, :objective05]
  @quest_text_keys [:localizedTextIdText, :localizedTextIdGiverTextAccepted, :localizedTextIdReceiverTextAccepted]
  @objective_text_keys [:localizedTextIdFull, :localizedTextIdShort]
  @item_link ~r/\$i?\(item=(\d+)\)/i

  @doc "The `[{item_id, count}]` a quest salvage gives, or nil when the item is not a quest's salvage item."
  @spec contents(non_neg_integer()) :: [{non_neg_integer(), pos_integer()}] | nil
  def contents(item_id), do: Map.get(index(), item_id)

  @doc "Every quest salvage item with its yield."
  @spec all() :: %{non_neg_integer() => [{non_neg_integer(), pos_integer()}]}
  def all, do: index()

  @doc "Build the quest salvage index now, not at the first crafting window."
  @spec warm() :: :ok
  def warm do
    index()
    :ok
  end

  defp index do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        index = build()
        if index != %{}, do: :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end

  defp build do
    for quest <- Store.list(:quests),
        pushed <- Enum.uniq(pushed(quest) ++ salvaged(quest)),
        Tradeskills.salvage_exception(pushed) != nil,
        items = collected(quest),
        items != [],
        reduce: %{} do
      acc -> Map.put_new(acc, pushed, items)
    end
  end

  # The items a text of the quest or of its objectives links in a sentence about salvaging
  defp salvaged(quest) do
    objective_texts =
      for key <- @objective_keys,
          id = Map.get(quest, key),
          is_integer(id) and id > 0,
          {:ok, objective} <- [Store.get(:quest_objectives, id)],
          text_key <- @objective_text_keys,
          do: Map.get(objective, text_key)

    for text_id <- Enum.map(@quest_text_keys, &Map.get(quest, &1)) ++ objective_texts,
        text = BezgelorData.Names.text(text_id),
        is_binary(text),
        sentence <- String.split(text, ~r/(?<=[.!?])\s+/),
        sentence =~ ~r/salvag/i,
        [_, id] <- Regex.scan(@item_link, sentence),
        do: String.to_integer(id)
  end

  defp pushed(quest), do: for(key <- @pushed_keys, id = Map.get(quest, key), is_integer(id) and id > 0, do: id)

  defp collected(quest) do
    for key <- @objective_keys,
        id = Map.get(quest, key),
        is_integer(id) and id > 0,
        {:ok, %{type: @collect_item, data: item, count: count}} <- [Store.get(:quest_objectives, id)],
        item > 0 do
      {item, max(count, 1)}
    end
  end
end
