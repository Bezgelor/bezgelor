defmodule BezgelorWorld.Imbuements do
  @moduledoc """
  Item imbuements (Item2 `itemImbuementId`).

  An `ItemImbuement` row names up to fifteen imbuement quests (`quest2Id00`-`14`),
  done in order, each with the reward of the same index
  (`itemImbuementRewardId00`-`14`). The item keeps how many are done
  (`inventory_items.imbuement_progress`); while it is worn, the quest of the next
  one is in the quest log (`BezgelorWorld.Zone.PlayerQuests.imbuements_changed/1`)
  and the done ones give their reward: a property bonus adds to its stats
  (`budgets/2`), an item special puts its spell on the wearer (`spells/2`).

  Offered are the imbuements whose quest asks only for kills, the collecting
  ones of `collecting/0` and the Genesis Key's round of dungeons. The others (the rest of
  the collecting ones, and those with activate, enter, other dungeon and PvP objectives) are not yet. Which items, quests
  and rewards: reference (client tables). When the quest is given and what
  counts: designed (docs/design/designed-values.md, "Imbuements").

  The client's own item tooltip lists an item's imbuements but, as far as its
  code shows, never marks one done: the count it reads is not filled from
  anything the server sends.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.Info

  # QuestObjective types that are kills: KillCreature, KillTargetGroup and
  # KillTargetGroups (BezgelorWorld.Quest.ObjectiveRules).
  @kill_types [2, 8, 16]

  # Imbuement quests of one VirtualCollect (32) step, or more, by what gives the virtual item, and one of objects that
  # are only used. All are the first and only imbuement of their items. Those not here are listed in docs/design/designed-values.md, "Imbuements".
  @collecting [
    # objects: The Eldan Giant, Incongruous Implications, Veggie Might!, Eager Egg Hunt, Malevolent Marbles
    9265,
    9276,
    9301,
    9304,
    9544,
    # kills: Waste Not, Want Not; Tails of Interest; The Core of the Matter; Milk Steak; Plumage Pillaging; Baron of the
    # North (the three shrine bosses of War of the Wilds); Scrappin' and Survivin'; Firewalker with Me
    9281,
    9284,
    9285,
    9297,
    9300,
    9303,
    9351,
    9543,
    # both: Preventative Medicine, Multi-Core Mods
    9298,
    9302,
    # an object, then a walk with a ghost (`BezgelorWorld.Escorts`): An Earnest Request
    9306,
    # nothing collected, four altars used and then a chest: The Secret of Kel
    9312
  ]

  # The Bronze Age, the first of the Genesis Key's four: a medal in each of four Prime dungeons
  # (`BezgelorWorld.Quest.ContentSteps.marked_by/4`). It gives no reward of its own.
  @dungeon_rounds [9558]

  # ItemImbuementReward type 0: a property bonus.
  @reward_property 0

  # ItemImbuementReward type 1: an ItemSpecial, whose `spell4IdOnEquip` is a passive on the wearer while it is worn.
  @reward_special 1

  @quest_columns for n <- 0..14, do: :"quest2Id#{String.pad_leading("#{n}", 2, "0")}"
  @reward_columns for n <- 0..14, do: :"itemImbuementRewardId#{String.pad_leading("#{n}", 2, "0")}"
  @columns Enum.zip(@quest_columns, @reward_columns)

  @doc "The `{quest_id, reward_id}` steps of an Item2 id's imbuement, in order."
  @spec steps(non_neg_integer()) :: [{pos_integer(), non_neg_integer()}]
  def steps(item_id) do
    with {:ok, %{itemImbuementId: id}} <- Store.get(:item_imbuement_links, item_id),
         {:ok, row} <- Store.get(:item_imbuements, id) do
      for {quest_column, reward_column} <- @columns,
          quest = Map.get(row, quest_column, 0),
          quest > 0,
          do: {quest, Map.get(row, reward_column, 0)}
    else
      _ -> []
    end
  end

  @doc """
  Whether `quest_id` is an imbuement quest: an `ItemImbuement` row names it. The quest category of that name (62) does not
  tell: it also holds the story around them, which no item asks for ("A Sister Signal" 9270 and 9277, GitHub #2448).
  """
  @spec quest?(non_neg_integer()) :: boolean()
  def quest?(quest_id), do: MapSet.member?(quest_ids(), quest_id)

  # The quests of every row, built once from the client table.
  defp quest_ids do
    case :persistent_term.get({__MODULE__, :quest_ids}, nil) do
      nil ->
        rows = Store.list(:item_imbuements)

        ids =
          for row <- rows,
              column <- @quest_columns,
              id = Map.get(row, column, 0),
              id > 0,
              into: MapSet.new(),
              do: id

        # Static data not loaded yet (a test without the Store): don't cache.
        if rows != [], do: :persistent_term.put({__MODULE__, :quest_ids}, ids)
        ids

      ids ->
        ids
    end
  end

  @doc "The collecting imbuement quests the server offers."
  @spec collecting() :: [pos_integer()]
  def collecting, do: @collecting

  @doc """
  Whether the server offers this imbuement quest: every objective is a kill, or it is one of `collecting/0` or the
  Genesis Key's round of dungeons.
  """
  @spec supported?(non_neg_integer()) :: boolean()
  def supported?(quest_id) when quest_id in @collecting or quest_id in @dungeon_rounds, do: true

  def supported?(quest_id) do
    case Info.get(quest_id) do
      {:ok, %{objectives: [_ | _] = objectives}} -> Enum.all?(objectives, &(&1.type in @kill_types))
      _ -> false
    end
  end

  @doc "Whether an Item2 id has an imbuement quest the server offers, at any step of its progress."
  @spec offered?(non_neg_integer()) :: boolean()
  def offered?(item_id), do: Enum.any?(steps(item_id), fn {quest_id, _reward} -> supported?(quest_id) end)

  @doc "The imbuement quest a worn item (`item_id`, `imbuement_progress`) asks for next, when the server offers it."
  @spec next_quest(map()) :: pos_integer() | nil
  def next_quest(item) do
    case Enum.at(steps(item.item_id), Map.get(item, :imbuement_progress) || 0) do
      {quest_id, _reward} -> if supported?(quest_id), do: quest_id
      nil -> nil
    end
  end

  @doc """
  The imbuement quests the worn items ask for now that the server offers: `%{quest_id => [item]}`.
  A broken item asks for none.
  """
  @spec wanted([map()]) :: %{pos_integer() => [map()]}
  def wanted(equipped), do: equipped |> next() |> Map.filter(fn {quest_id, _items} -> supported?(quest_id) end)

  @doc """
  The next imbuement quest of each worn item, offered or not: `%{quest_id => [item]}`. A step of such a
  quest counts only while its item is worn (`BezgelorWorld.Zone.PlayerQuests`).
  """
  @spec next([map()]) :: %{pos_integer() => [map()]}
  def next(equipped) do
    equipped
    |> Enum.reject(&BezgelorWorld.Durability.broken?/1)
    |> Enum.reduce(%{}, fn item, acc ->
      case Enum.at(steps(item.item_id), Map.get(item, :imbuement_progress) || 0) do
        {quest_id, _reward} -> Map.update(acc, quest_id, [item], &(&1 ++ [item]))
        nil -> acc
      end
    end)
  end

  @doc """
  The stat budgets (`%{property_id => budget}`) of the first `progress`
  imbuements of an item. As the client does it, only property rewards of
  budgeted properties that fit the item's slot give stats.
  """
  @spec budgets(non_neg_integer(), non_neg_integer() | nil) :: %{non_neg_integer() => float()}
  def budgets(_item_id, progress) when progress in [nil, 0], do: %{}

  def budgets(item_id, progress) do
    slots =
      case Store.get(:items, item_id) do
        {:ok, item} -> Map.get(item, :equipped_slot_flags, 0)
        _ -> 0
      end

    item_id
    |> steps()
    |> Enum.take(progress)
    |> Enum.reduce(%{}, fn {_quest, reward_id}, acc ->
      with {:ok, %{itemImbuementRewardTypeEnum: @reward_property} = reward} <-
             Store.get(:item_imbuement_rewards, reward_id),
           {:ok, property} <- Store.get(:unit_properties, reward.rewardObjectId),
           true <- fits?(Map.get(property, :equippedSlotFlags, 0), slots) do
        value = reward.rewardValueFloat
        Map.update(acc, reward.rewardObjectId, value, &(&1 + value))
      else
        _ -> acc
      end
    end)
  end

  @doc "The spells (Spell4 ids) the first `progress` imbuements of an item give its wearer: its ItemSpecial rewards."
  @spec spells(non_neg_integer(), non_neg_integer() | nil) :: [pos_integer()]
  def spells(_item_id, progress) when progress in [nil, 0], do: []

  def spells(item_id, progress) do
    for {_quest, reward_id} <- item_id |> steps() |> Enum.take(progress),
        {:ok, %{itemImbuementRewardTypeEnum: @reward_special, rewardObjectId: special}} <-
          [Store.get(:item_imbuement_rewards, reward_id)],
        {:ok, %{spell4IdOnEquip: spell}} when is_integer(spell) and spell > 0 <- [Store.get(:item_specials, special)],
        do: spell
  end

  defp fits?(0, _slots), do: true
  defp fits?(wanted, slots), do: Bitwise.band(wanted, slots) != 0
end
