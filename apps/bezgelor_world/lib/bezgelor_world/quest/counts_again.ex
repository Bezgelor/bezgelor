defmodule BezgelorWorld.Quest.CountsAgain do
  @moduledoc """
  Quest objectives that count a unit again (`Info.counts_again?/1`): a use of a unit that already
  advanced the step advances it once more, so the step counts uses, not distinct units.

  The client marks most of these rows with QuestObjective flag 0x4, but the flag alone does not say it:
  objective 8247 ("Disarm $m(creature=24251)", quest 5593) carries it and the repo's recorded
  behaviour of that quest is one count per mine (docs/design/designed-values.md, Quests:
  "ActivateEntity counts a unit once per player"). So the reading is scoped to the objective ids of
  `apps/bezgelor_data/priv/data/designed_counts_again.json`:

    * Plushie Panic 10414 / 10415 (21083 / 21094): 8 catches of the 6 Runaway Plushies;
    * Consumerism Converts 10416 / 10417 (21095 / 21096): 6 conversions of the 3 proselytizers;
    * Rising Returns 10418 / 10432 (21097 / 21115): 8 packages of the Failed Deliveries;
    * Recommended Doses 8062 / 7757 (14556 / 14295): 8 shots at the corrupted creatures of Twilight Grove,
      which stay and fight. 14295 has no flag 0x4 and is the one a recording shows.

  Skinflint Savings 10447 / 10448 (21135 / 21136) carries the flag too and is not in the list: its 8 /makeitrain go to
  8 Hesitant Customers ("hand out these coupons to rich guys"), and each capital has more of them (GitHub #4153).

  Every other objective keeps the once-per-unit rule (`Quest.QuestLog`). A designed value
  (docs/design/designed-values.md, Quests). A missing file means no objective counts a unit again.
  """

  require Logger

  @file_name "designed_counts_again.json"

  @doc "Whether `objective_id` counts a unit again (the file's list)."
  @spec objective?(non_neg_integer()) :: boolean()
  def objective?(objective_id) when is_integer(objective_id),
    do: MapSet.member?(objective_ids(), objective_id)

  def objective?(_objective_id), do: false

  @doc "The objective ids the file lists."
  @spec objective_ids() :: MapSet.t()
  def objective_ids do
    case :persistent_term.get({__MODULE__, :ids}, nil) do
      nil ->
        ids = load()
        :persistent_term.put({__MODULE__, :ids}, ids)
        ids

      ids ->
        ids
    end
  end

  @doc false
  def parse(%{"objectives" => objectives}) do
    for o <- objectives,
        id <- o["objective_ids"] || [],
        is_integer(id),
        into: MapSet.new(),
        do: id
  end

  def parse(_), do: MapSet.new()

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      parse(json)
    else
      error ->
        Logger.warning("[Quest] No designed counts-again objectives (#{path}): #{inspect(error)}")
        MapSet.new()
    end
  end
end
