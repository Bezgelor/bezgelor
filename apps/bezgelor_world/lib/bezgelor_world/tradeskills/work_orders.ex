defmodule BezgelorWorld.Tradeskills.WorkOrders do
  @moduledoc """
  The work orders whose one objective is of type 31: "draw a row from set `data`".

  The client's own tables hold the sets. 1440 QuestObjective rows (19381 to 20950) belong to no
  quest: type 38 ObtainSchematic, count 6, "Obtain Apprentice's Training Brand to be delivered to
  Thayd". They come in 240 runs of six consecutive ids, one run for each of the 240 orders 10146 to
  10404 of the Armorer, the Weaponsmith, the Outfitter and the Tailor. A run and its order share the
  tradeskill, the tier (the order's Prerequisite of type 19), the group (Training, Prototype,
  Capstone and the Master groups) and the place of the hand-in; the three pairs of each such
  combination are matched in number order (`@sets`; the test checks every one against the tables).

  How the client uses them (WildStar64.exe 1.7.8.16042): a quest remembers which of its objectives
  is of type 31 (0x14054f290, quest+0x98). ServerQuestStateChange and ServerQuestInit carry a
  QuestObjectiveId, and when it is not 0 the client puts that row in the objective's place
  (0x1405fbdc0). Its tracker then shows the row's text and counts to the row's 6.

  So the server draws one of the six rows (`draw/2`), keeps it with the quest and sends its id. The order
  asks for what that row asks for: six of the one item its schematic makes (`item/2`). They must be in
  the bags at the hand-in, which takes them. How the row is drawn is ours to choose
  (docs/design/designed-values.md, "Work orders").

  A row is drawn only when somebody can learn its schematic (`learnable?/1`). That is every row of the
  first five tiers. The 24 Master orders have none: only recipes that nothing gives teach theirs. They
  are refused, as are the twenty quests with a type 31 objective without a set we can name (eight Armorer
  titanium orders, three Armorer xenocite ones, six of the Tailor's and three outside the trades). One
  already in a log can be abandoned. GitHub issue 743.
  """

  alias BezgelorData.{Store, Tradeskills}
  alias BezgelorWorld.Quest.Info

  @draw_row 31
  @set_size 6

  # {first set, first QuestObjective row of that set, how many sets follow one another}
  @sets [
    {381, 19_381, 6},
    {387, 19_428, 6},
    {393, 19_472, 23},
    {416, 19_630, 43},
    {459, 19_908, 4},
    {464, 19_938, 39},
    {503, 20_173, 18},
    {521, 20_282, 11},
    {532, 20_349, 1},
    {533, 20_416, 80},
    {613, 20_897, 9}
  ]

  @first_rows for {set, row, sets} <- @sets,
                  i <- 0..(sets - 1),
                  into: %{},
                  do: {set + i, row + @set_size * i}

  # The rows whose text names another item than their schematic makes, so the client's tracker would ask for
  # one item and the server count another: 19735, 19949, 20134, 20152 and 20484.
  @misnamed [19_735, 19_949, 20_134, 20_152, 20_484]

  @doc "The sets we can name: `%{objective data => the set's first QuestObjective row}`."
  @spec sets() :: %{non_neg_integer() => non_neg_integer()}
  def sets, do: @first_rows

  @doc """
  A type 31 objective as its set makes it: the rows' count, flags and map markers, and as `set_items`
  the items its six rows name, of which an order asks for one (`item/2`). Any other objective, and one
  without a set, is unchanged.
  """
  @spec put_set(Info.objective()) :: Info.objective()
  def put_set(%{type: @draw_row} = objective) do
    case rows(objective) do
      [first | _] = rows ->
        items = for row <- rows, item = Info.collect_item(row), item != nil, do: item

        objective
        |> Map.merge(Map.take(first, [:count, :flags]))
        |> Map.merge(%{locations: Info.indicators(first), set_items: items})

      [] ->
        objective
    end
  end

  def put_set(objective), do: objective

  @doc "Does the quest draw its objective from a set we can name?"
  @spec order?(Info.t()) :: boolean()
  def order?(%{objectives: objectives}), do: Enum.any?(objectives, &Map.has_key?(&1, :set_items))

  @doc "Is the quest one we can offer (`refusal/1`)?"
  @spec offered?(Info.t()) :: boolean()
  def offered?(info), do: refusal(info) == nil

  @doc """
  Why the quest cannot be offered: `:work_order_unknown` (we cannot name the set it draws from),
  `:work_order_unlearnable` (nobody can learn to craft any item of the set), or nil.
  """
  @spec refusal(Info.t()) :: :work_order_unknown | :work_order_unlearnable | nil
  def refusal(%{objectives: objectives} = info) do
    cond do
      Enum.all?(objectives, &(&1.type != @draw_row)) -> nil
      order_rows(info) == [] -> :work_order_unknown
      Enum.any?(order_rows(info), &learnable?/1) -> nil
      true -> :work_order_unlearnable
    end
  end

  @doc """
  Can a character learn the schematic a row names? It comes with the tradeskill's tier, or a tradeskill
  achievement teaches it (craft some of the Training item for the Prototype, some of the Prototype for
  the Capstone).
  """
  @spec learnable?(map()) :: boolean()
  def learnable?(%{data: schematic_id}) do
    Tradeskills.auto_learn?(Tradeskills.schematic(schematic_id)) or
      Tradeskills.taught_by_achievement?(schematic_id)
  end

  @doc """
  The QuestObjective row the order names, drawn with the day's number (`QuestLog.daily_seed/1`) among the
  rows it can draw, each as likely as the others, or nil for a quest that draws none. The same for everyone
  and for the whole quest day, so abandoning an order and taking it again does not draw anew.
  """
  @spec draw(Info.t(), non_neg_integer()) :: non_neg_integer() | nil
  def draw(info, seed) do
    case drawable(info) do
      [] -> nil
      rows -> Enum.at(rows, :erlang.phash2({seed, info.id}, length(rows))).id
    end
  end

  @doc """
  The row kept with an order in the log. An order taken before rows were drawn, or with one that is not of
  its set, has the first it could have drawn; nil for a quest that draws none.
  """
  @spec drawn(Info.t(), term()) :: non_neg_integer() | nil
  def drawn(info, kept) do
    if Enum.any?(order_rows(info), &(&1.id == kept)),
      do: kept,
      else: info |> drawable() |> List.first(%{id: nil}) |> Map.fetch!(:id)
  end

  @doc "The QuestObjective row whose text the client shows for an objective of the quest in the log."
  @spec shown_row(Info.objective(), map()) :: non_neg_integer()
  def shown_row(%{type: @draw_row, id: id}, quest), do: Map.get(quest, :drawn) || id
  def shown_row(%{id: id}, _quest), do: id

  @doc """
  The item whose count in the bags is the progress of an objective of the quest in the log: for a work
  order the one its row names, else `Info.collect_item/1`'s; nil when the objective counts no item.
  """
  @spec item(Info.objective(), map() | nil) :: non_neg_integer() | nil
  def item(%{set_items: _}, quest) do
    with %{drawn: row_id} <- quest, {:ok, row} <- Store.get_quest_objective(row_id) do
      Info.collect_item(row)
    else
      _ -> nil
    end
  end

  def item(objective, _quest), do: Info.collect_item(objective)

  @doc "What the hand-in of an order in the log takes, `{item, count}`; [] for any other quest."
  @spec hand_in(Info.t(), map()) :: [{non_neg_integer(), pos_integer()}]
  def hand_in(info, quest) do
    for %{set_items: _} = o <- info.objectives,
        item = item(o, quest),
        item != nil,
        do: {item, o.count}
  end

  # The rows an order can draw: those that ask for the item their text names (`@misnamed`) and that somebody
  # can learn to craft. An order with none is not offered; one that is in a log all the same (a tester's
  # command) draws among those nobody can craft.
  defp drawable(info) do
    rows = Enum.reject(order_rows(info), &(&1.id in @misnamed))

    case Enum.filter(rows, &learnable?/1) do
      [] -> rows
      learnable -> learnable
    end
  end

  defp order_rows(info) do
    case Enum.find(info.objectives, &Map.has_key?(&1, :set_items)) do
      nil -> []
      objective -> rows(objective)
    end
  end

  # All six rows, or none (a set we cannot name, or static data without them).
  defp rows(%{data: set}) do
    with first when is_integer(first) <- Map.get(@first_rows, set),
         rows =
           for(
             id <- first..(first + @set_size - 1),
             {:ok, row} <- [Store.get_quest_objective(id)],
             do: row
           ),
         @set_size <- length(rows) do
      rows
    else
      _ -> []
    end
  end
end
