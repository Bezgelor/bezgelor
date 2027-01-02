defmodule BezgelorWorld.Quest.KillDrops do
  @moduledoc """
  What a kill leaves for a VirtualCollect (32) step such as the spider legs of quest 7205: the
  virtual item as loot on the ground, which is the step's progress when the player picks it up.

  Retail recordings show it in every such step looked at: each spider of "Deep-Fry Everything" (7205) leaves a bag,
  the tracker stands still through the fight and rises by all the bags' contents when they are taken, while a kill
  step of another quest rises at each death of the same fight (https://www.youtube.com/watch?v=8taEZG7Pl20&t=272).

  How many pieces a kill leaves is a draw. Twenty steps were read kill by kill; those a rule does not give well
  have a row in `priv/data/designed_virtual_kill_drops.json` of `bezgelor_data`. Any other has the general draw:

      mean = max(1, 0.065 * count, 1.4 * XpMultiplier ^ 0.3)

  of the step's count and the creature's XpMultiplier (`KillCredit.weight/1`: Minion 0.3, Challenger 1.0, Superior
  1.75, Prime 3.2, which is also the most it counts), and then any number from half the mean to one and a half times
  the mean, rounded up or down by chance so that the mean stays. A mean of 1 so leaves nothing once in eight kills,
  and 2 as often. A step of five or fewer without a row leaves one piece at every kill, as "Fragments are Better than
  Nothing" (6579) did. No client table gives any of this; the numbers are fitted (docs/design/designed-values.md, Quests).

  A row can also name units whose use leaves such a bag (`used`, `use_bag/3`): the crates of "Frozen Dinners" (7068),
  which hold four or five of the supplies a Skeech drops one or two of. The use itself then counts nothing.

  Or units whose use counts several pieces by itself, a draw as well, with nothing left on the ground (`collected`,
  `collected_pieces/2`): the piles of "Moodoo Voodoo" (6667), which hold one to three bones, and the crates of "Guarding
  the Front" (7463, 7467), which hold two to four munitions.

  The Osun Ore Deposits of "Exanite Examination" (6733) leave nothing when they break: a piece of their ore falls for each
  852 health they lose, the last ones with the blow that breaks them (`mined?/1`, `mined_bags/3`), as recordings of the
  retail quest show (https://www.youtube.com/watch?v=XXW_VmBTDus&t=610).

  `BezgelorWorld.Zone.PlayerQuests.kill_drops/3` says what a player's quests want from a kill,
  `BezgelorWorld.Zone.Loot.virtual_killed/4` lays it down.
  """

  alias BezgelorData.NodeHealthSteps
  alias BezgelorWorld.Quest.{Info, KillCredit, ObjectiveRules}

  require Logger

  @virtual_collect 32
  @file_name "designed_virtual_kill_drops.json"

  # The general draw, all of it: see the moduledoc.
  @per_count 0.065
  @per_rank 1.4
  @rank_power 0.3
  @top_weight 3.2
  @spread 0.5
  @one_each_up_to 5

  @type row :: %{
          amount: {non_neg_integer(), non_neg_integer()} | nil,
          creatures: %{pos_integer() => {non_neg_integer(), non_neg_integer()}},
          used: %{pos_integer() => {non_neg_integer(), non_neg_integer()}},
          collected: %{pos_integer() => {pos_integer(), pos_integer()}}
        }

  @doc """
  Does a kill leave this step's virtual item to pick up, instead of counting for the step itself? Every VirtualCollect
  does, except those whose unit drops the item when it is used (`ObjectiveRules.looted?/1`), the fragments of a primal
  crystal, which count as it breaks (`ObjectiveRules.crystal?/1`), and the hidden ones: the tracker does not show them,
  so a player who left the bag would not learn what is missing.
  """
  @spec drops?(map()) :: boolean()
  def drops?(%{type: @virtual_collect} = objective),
    do:
      not ObjectiveRules.looted?(objective) and not ObjectiveRules.crystal?(objective) and
        not Info.hidden?(objective)

  def drops?(_objective), do: false

  @doc """
  The bags one kill of `creature_id` leaves for `objective`: how many pieces each holds, `[]` for none.
  `random` gives a number from 0.0 up to, not including, 1.0 (`:rand.uniform/0`).
  """
  @spec bags(map(), non_neg_integer(), (-> float())) :: [pos_integer()]
  def bags(objective, creature_id, random \\ &:rand.uniform/0) do
    # (what it had fell off it while it was hit)
    if mined?(creature_id), do: [], else: drawn_bags(objective, creature_id, random)
  end

  defp drawn_bags(%{id: id, count: count}, creature_id, random) do
    row = Map.get(rows(), id, %{amount: nil, creatures: %{}})

    pieces =
      case Map.get(row.creatures, creature_id, row.amount) do
        {_least, _most} = range -> draw(range, random)
        nil -> general(count, KillCredit.weight(creature_id), random)
      end

    case min(pieces, count) do
      0 -> []
      n -> [n]
    end
  end

  @doc "Does what `creature_id` holds for a step fall off it while it is hit, a piece for each step of its health?"
  @spec mined?(non_neg_integer()) :: boolean()
  def mined?(creature_id), do: NodeHealthSteps.step(creature_id) != nil

  @doc "The bags that fall off `unit` (`mined?/1`) as its health goes from `from` to `to`: one piece in each."
  @spec mined_bags(map(), number(), number()) :: [pos_integer()]
  def mined_bags(%{creature_id: creature_id, max_health: max}, from, to) do
    lost = &NodeHealthSteps.lost(NodeHealthSteps.step(creature_id), max, &1)
    List.duplicate(1, max(lost.(to) - lost.(from), 0))
  end

  @doc "Does the use of `creature_id` leave this step's item to pick up (a row's `used`), instead of counting itself?"
  @spec use_leaves?(map(), non_neg_integer()) :: boolean()
  def use_leaves?(%{type: @virtual_collect, id: id}, creature_id) do
    case rows() do
      %{^id => %{used: used}} -> is_map_key(used, creature_id)
      _ -> false
    end
  end

  def use_leaves?(_objective, _creature_id), do: false

  @doc "How many pieces the bag holds that the use of `creature_id` leaves for `objective` (`use_leaves?/2`)."
  @spec use_bag(map(), non_neg_integer(), (-> float())) :: non_neg_integer()
  def use_bag(%{id: id, count: count}, creature_id, random \\ &:rand.uniform/0),
    do: rows() |> Map.fetch!(id) |> Map.fetch!(:used) |> Map.fetch!(creature_id) |> draw(random) |> min(count)

  @doc "How many pieces the use of `creature_id` counts by itself (a row's `collected`), or nil when no row says so."
  @spec collected_pieces(non_neg_integer(), (-> float())) :: pos_integer() | nil
  def collected_pieces(creature_id, random \\ &:rand.uniform/0) do
    with {_least, _most} = range <-
           Enum.find_value(rows(), fn {_id, row} -> row.collected[creature_id] end),
         do: draw(range, random)
  end

  defp draw({least, most}, random), do: least + trunc(random.() * (most - least + 1))

  @doc "The mean of the general draw for a step of `count` and a creature of XpMultiplier `weight`."
  @spec mean(pos_integer(), number()) :: float()
  def mean(count, _weight) when count <= @one_each_up_to, do: 1.0

  def mean(count, weight) do
    rank =
      if weight > 0, do: @per_rank * :math.pow(min(weight, @top_weight), @rank_power), else: 0.0

    Enum.max([1.0, @per_count * count, rank])
  end

  defp general(count, _weight, _random) when count <= @one_each_up_to, do: 1

  defp general(count, weight, random) do
    drawn = mean(count, weight) * (1 - @spread + 2 * @spread * random.())
    whole = trunc(drawn)
    if random.() < drawn - whole, do: whole + 1, else: whole
  end

  @doc """
  The steps with amounts of their own, by objective id. A file that cannot be read gives none, and is tried again at the
  next call; a row that cannot be used is left out. Both are logged: every step then has the general draw.
  """
  @spec rows() :: %{pos_integer() => row()}
  def rows do
    with nil <- :persistent_term.get({__MODULE__, :rows}, nil),
         {:ok, rows} <- load() do
      :persistent_term.put({__MODULE__, :rows}, rows)
      rows
    else
      %{} = rows -> rows
      :error -> %{}
    end
  end

  @doc "The data file."
  @spec path() :: String.t()
  def path, do: Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

  defp load do
    with {:ok, body} <- File.read(path()),
         {:ok, %{"objectives" => %{} = objectives}} <- Jason.decode(body) do
      {:ok, Map.new(Enum.flat_map(objectives, &parse/1))}
    else
      reason ->
        Logger.error("[KillDrops] #{@file_name} cannot be used: #{inspect(reason)}")
        :error
    end
  end

  defp parse({id, row}) do
    [
      {String.to_integer(id),
       %{
         amount: row["amount"] && range(row["amount"]),
         creatures: ranges(row["creatures"]),
         used: ranges(row["used"]),
         collected: ranges(row["collected"])
       }}
    ]
  rescue
    error ->
      Logger.error("[KillDrops] row #{id} of #{@file_name} left out: #{Exception.message(error)}")
      []
  end

  defp ranges(by_creature),
    do: Map.new(by_creature || %{}, fn {c, r} -> {String.to_integer(c), range(r)} end)

  defp range([least, most])
       when is_integer(least) and is_integer(most) and 0 <= least and least <= most,
       do: {least, most}
end
