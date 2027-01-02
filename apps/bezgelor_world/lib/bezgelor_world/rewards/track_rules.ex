defmodule BezgelorWorld.Rewards.TrackRules do
  @moduledoc """
  Reward tracks as pure data and rules (`RewardTrack.tbl`, `RewardTrackRewards.tbl`).

  ## What the tables say

  A **track** has a type (`ContractPvP` 0, `ContractPvE` 1, `Loyalty` 2 -- the Cosmic
  Rewards program --, `Challenge` 3, and a currency track 4), up to ten point costs
  (`rewardPointCost00..09`) and, for Loyalty, a parent track: the eight Cosmic Rewards
  tiers (tracks 9, 10, 11, 12, 13, 14, 38, 39) chain by `rewardTrackIdParent`. A reward
  **row** belongs to a track and to one cost by `rewardPointFlags` (a single bit: bit i is
  the i-th cost); it holds up to three **choices** (`rewardChoiceId00..02` with a type:
  0 an Item2 id, 1 an AccountItem id; a count each), an optional currency
  (`currencyTypeId`/`currencyAmount`) and a prerequisite. A cost can have several rows:
  one per class (Contract tracks: prerequisites 3, 4, 5, 6, 7, 9 are "class is ..."), or
  several equal alternatives (Challenge tracks).

  ## What we do with them

    * a character is offered, per cost, the rows whose prerequisite it meets; when several
      remain, one is picked by a hash of (character, track, cost), so it is stable
      (`select_rows/3`; designed);
    * a reward is claimed by choosing one of the row's choices (the client sends the
      choice index);
    * the **Loyalty** tracks are account-wide and **derived**: an account's Cosmic Reward
      Points (the account currency 8) fill the tiers in order, each tier taking its
      maximum cost in points (`loyalty_progress/1`); the first unfinished tier is the
      active one. Everything else keeps its own points per character
      (`BezgelorDb.RewardTracks`).
  """

  import Bitwise

  alias BezgelorData.Store

  @loyalty 2

  @type row :: %{
          id: pos_integer(),
          track_id: pos_integer(),
          index: non_neg_integer(),
          flags: non_neg_integer(),
          prerequisite_id: non_neg_integer(),
          currency_id: non_neg_integer(),
          currency_amount: non_neg_integer(),
          choices: [%{type: 0 | 1, id: pos_integer(), count: pos_integer()}]
        }

  @type track :: %{
          id: pos_integer(),
          type: non_neg_integer(),
          name: String.t(),
          parent: non_neg_integer(),
          costs: [pos_integer()],
          prerequisite_id: non_neg_integer(),
          world_id: pos_integer() | nil,
          rows: %{non_neg_integer() => [row()]}
        }

  @key {__MODULE__, :tracks}

  @doc "The Loyalty (Cosmic Rewards) track type."
  def loyalty_type, do: @loyalty

  @doc "Every track, by id (built once from the tables)."
  @spec tracks() :: %{pos_integer() => track()}
  def tracks do
    case :persistent_term.get(@key, nil) do
      nil -> reload()
      tracks -> tracks
    end
  end

  @doc "Rebuild from the loaded tables."
  @spec reload() :: %{pos_integer() => track()}
  def reload do
    rows =
      Store.list(:reward_track_rewards)
      |> Enum.map(&row/1)
      |> Enum.group_by(& &1.track_id)

    worlds = worlds()

    tracks =
      for t <- Store.list(:reward_tracks), into: %{} do
        costs = for i <- 0..9, c = Map.get(t, :"rewardPointCost0#{i}", 0), c > 0, do: c

        {t.id,
         %{
           id: t.id,
           type: t.rewardTrackTypeEnum,
           name: BezgelorWorld.Storefront.Catalog.text(t.localizedTextId),
           parent: t.rewardTrackIdParent,
           costs: costs,
           prerequisite_id: t.prerequisiteId,
           world_id: Map.get(worlds, t.id),
           rows:
             rows
             |> Map.get(t.id, [])
             |> Enum.sort_by(& &1.id)
             |> Enum.group_by(& &1.index)}
         }
      end

    :persistent_term.put(@key, tracks)
    tracks
  end

  # The world of each Challenge track whose challenges are all in one: `%{track_id => world_id}`.
  defp worlds do
    by_track =
      for c <- Store.list(:challenges),
          id <- [c.worldLocation2IdStartLocation, c.worldLocation2IdIndicator],
          {:ok, %{worldId: world_id}} <- [Store.get_world_location(id)],
          do: {c.rewardTrackId, world_id}

    for {track_id, worlds} <- Enum.group_by(by_track, &elem(&1, 0), &elem(&1, 1)),
        [world_id] <- [Enum.uniq(worlds)],
        into: %{},
        do: {track_id, world_id}
  end

  @doc "A track by id."
  @spec get(integer()) :: track() | nil
  def get(id), do: Map.get(tracks(), id)

  @doc "A reward row by id."
  @spec row(integer()) :: row() | nil
  def row(id) when is_integer(id) do
    case Store.get_reward_track_reward(id) do
      {:ok, entry} -> row(entry)
      :error -> nil
    end
  end

  def row(entry) when is_map(entry) do
    choices =
      for i <- 0..2,
          id = Map.get(entry, :"rewardChoiceId0#{i}", 0),
          id > 0 do
        %{
          type: Map.get(entry, :"rewardTrackRewardTypeEnum0#{i}", 0),
          id: id,
          count: max(Map.get(entry, :"rewardChoiceCount0#{i}", 1), 1)
        }
      end

    %{
      id: entry.id,
      track_id: entry.rewardTrackId,
      index: bit_index(entry.rewardPointFlags),
      flags: entry.flags,
      prerequisite_id: entry.prerequisiteId,
      currency_id: entry.currencyTypeId,
      currency_amount: entry.currencyAmount,
      choices: choices
    }
  end

  @doc "Account-wide (Loyalty) or per character."
  @spec scope(track()) :: :account | :character
  def scope(%{type: @loyalty}), do: :account
  def scope(_), do: :character

  # The cost index a rewardPointFlags bit stands for (the lowest set bit).
  defp bit_index(0), do: 0

  defp bit_index(flags) do
    Enum.find(0..31, 0, fn i -> (flags &&& 1 <<< i) != 0 end)
  end

  @doc "Bit mask of the costs `points` has reached (bit i = costs[i] reached)."
  @spec unlocked_mask([pos_integer()], non_neg_integer()) :: non_neg_integer()
  def unlocked_mask(costs, points) do
    costs
    |> Enum.with_index()
    |> Enum.reduce(0, fn {cost, i}, mask -> if points >= cost, do: mask ||| 1 <<< i, else: mask end)
  end

  @doc "Bit mask of the claims of `rows` (bit i = the reward of the i-th cost)."
  @spec claims_mask([row()]) :: non_neg_integer()
  def claims_mask(rows), do: Enum.reduce(rows, 0, &(&2 ||| 1 <<< &1.index))

  @doc """
  The row a character is offered for each cost: `[row]` in cost order. `met?` is called
  with a row's prerequisite id; rows it rejects are left out, and of several equal
  candidates one is picked by a hash of (character, track, cost).
  """
  @spec select_rows(track(), integer() | nil, (non_neg_integer() -> boolean())) :: [row()]
  def select_rows(track, character_id, met? \\ fn _ -> true end) do
    for {index, rows} <- Enum.sort(track.rows),
        index < length(track.costs),
        candidates = Enum.filter(rows, &(&1.prerequisite_id == 0 or met?.(&1.prerequisite_id))),
        candidates != [] do
      Enum.at(candidates, :erlang.phash2({character_id, track.id, index}, length(candidates)))
    end
  end

  # -- Loyalty ------------------------------------------------------------------------------

  @doc """
  The Loyalty tiers in order, `[%{track_id, max, offset}]`: `max` is the tier's last cost and
  `offset` the Cosmic Reward Points that fill the tiers before it.
  """
  @spec loyalty_tiers() :: [%{track_id: pos_integer(), max: pos_integer(), offset: non_neg_integer()}]
  def loyalty_tiers do
    ts = tracks() |> Map.values() |> Enum.filter(&(&1.type == @loyalty))
    first = Enum.filter(ts, &(&1.parent == 0))

    ordered = Enum.flat_map(first, &chain(&1, ts, []))

    {tiers, _} =
      Enum.map_reduce(ordered, 0, fn t, offset ->
        max = List.last(t.costs) || 0
        {%{track_id: t.id, max: max, offset: offset}, offset + max}
      end)

    tiers
  end

  defp chain(track, all, acc) do
    case Enum.find(all, &(&1.parent == track.id)) do
      nil -> Enum.reverse([track | acc])
      child -> chain(child, all, [track | acc])
    end
  end

  @doc """
  How many points each Loyalty tier holds for an account with `crp` Cosmic Reward Points:
  `%{track_id => points}`; the last tier takes the overflow.
  """
  @spec loyalty_progress(non_neg_integer()) :: %{pos_integer() => non_neg_integer()}
  def loyalty_progress(crp) do
    tiers = loyalty_tiers()
    last = List.last(tiers)

    Map.new(tiers, fn t ->
      points = max(crp - t.offset, 0)
      {t.track_id, if(t == last, do: points, else: min(points, t.max))}
    end)
  end

  @doc "The active Loyalty track for `crp` points: the first tier that isn't full (else the last)."
  @spec loyalty_active(non_neg_integer()) :: pos_integer() | nil
  def loyalty_active(crp) do
    tiers = loyalty_tiers()

    case Enum.find(tiers, fn t -> crp < t.offset + t.max end) || List.last(tiers) do
      nil -> nil
      tier -> tier.track_id
    end
  end
end
