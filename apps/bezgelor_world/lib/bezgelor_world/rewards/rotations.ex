defmodule BezgelorWorld.Rewards.Rotations do
  @moduledoc """
  Reward rotations: the bonus rewards a piece of content (a dungeon, an expedition,
  a battleground) offers for a limited time (`RewardRotationContent`, `RewardRotationItem`,
  `RewardRotationEssence`, `RewardRotationModifier`), shown in the group finder's
  "Bonus Rewards" tab.

  The client asks (`ClientRewardRotationsRequestUpdate`) and the server answers, as retail
  did, with one `ServerRewardRotations` per content type (`RewardRotationContent.contentTypeEnum`)
  and `ServerRewardRotationLockedList` (what the character has already received).

  Each rotation gives every content of its type one essence (reward type 2) and one bonus
  (type 3), and one of them an item (type 1). The schedule is a server table the client does
  not have: `priv/data/reward_rotations.json` holds the rotations retail offered, by content
  type, and they are played in turn. A rotation lasts, as on retail, 1 hour (type 3), 2 hours
  (types 1, dungeons, and 5) or a day (types 2, 4 and 6; the day starts at the 10:00 UTC
  quest reset, `Rewards.RotationEssence`).

  Finishing the content (its PublicEvent, `rewardRotationContentId`) pays the bonus once per
  rotation (`claim/4`), as retail did: the rotation's essence, `base × 7` of it, where the base
  is the content type's essence per point of the rotation's bonus (RewardRotationModifier
  `value`) times that value. Retail paid the base, half of it as the Signature bonus and five and
  a half times it as the essence bonus, each shown on the notice (ServerAccountCurrencyGrant):
  a world boss at ×5 paid 1250 + 625 + 6875 = 8750, at ×15 26250; an expedition at ×5 3500.
  The rotation's item (RewardRotationItem: its count of an account currency) is paid with it.
  A random normal dungeon has no such event (content 46, the one MatchTypeRewardRotationContent names for
  it: its item, 1000 Violet Essence, each day): the group finder's own end of the run pays it
  (`claim_content_behind/5`), from the level the client's tables ask (`minPlayerLevel`, 50).

  Then the group finder shows the bonus done: ServerRewardRotationLockedAdd and
  ServerRewardRotationLockedUpdate (flags 1, and 0x80000001 for the essence), and the locked
  list (`BezgelorDb.RewardRotationClaims`, kept across restarts) until the rotation turns over.

  Without the client tables RewardRotationModifier and RewardRotationItem (an extraction from
  before they were added) no rotation is offered and nothing is paid, and the log says why:
  the amounts would otherwise be wrong.

  Designed: the base of dungeons (type 1) and battlegrounds (type 5), which no retail data we have
  shows paid, is the expeditions'; every player gets the Signature part.
  """

  alias BezgelorProtocol.Packets.World.{
    ServerAccountCurrencyGrant,
    ServerRewardRotationLockedAdd,
    ServerRewardRotationLockedList,
    ServerRewardRotationLockedUpdate,
    ServerRewardRotations
  }

  alias BezgelorWorld.Account.Currencies
  alias BezgelorDb.{Repo, RewardRotationClaims, WriteBehind}
  alias BezgelorWorld.Rewards.RotationEssence

  require Logger

  # Essence per point of the rotation's bonus, by content type (world bosses 250, expeditions 100).
  @base_per_point %{1 => 100, 2 => 100, 3 => 100, 4 => 250, 5 => 100, 6 => 100}
  @signature_share 0.5
  @essence_bonus_share 5.5
  @claimed 1
  @essence_claimed 0x80000001

  @data_file "reward_rotations.json"
  @hour 3600
  @day 86_400
  @period_s %{1 => 2 * @hour, 3 => @hour, 5 => 2 * @hour}

  @doc "The packets answering a rotation request (every content type, whatever was asked)."
  @spec packets(map(), integer()) :: [struct()]
  def packets(ctx, _content_type), do: packets_at(DateTime.utc_now(), Map.get(ctx, :character_id))

  @doc false
  @spec packets_at(DateTime.t(), integer() | nil) :: [struct()]
  def packets_at(%DateTime{} = now, character_id \\ nil) do
    rotations =
      for {type, list} <- Enum.sort(all()), list != [] do
        %ServerRewardRotations{rotations: offer(type, list, now)}
      end

    rotations ++ [%ServerRewardRotationLockedList{rewards: locked(character_id, now)}]
  end

  @doc """
  The bonus of finishing PublicEvent `event_id` for a character of `account_id`: paid and
  recorded once per rotation, `{:ok, packets}` for the player, or `:none` (no rotation content,
  nothing on offer, already received). All of it in one transaction: a bonus that was taken but not
  paid would be gone.
  """
  @spec claim(integer(), integer(), integer(), DateTime.t()) :: {:ok, [struct()]} | :none
  def claim(character_id, account_id, event_id, now \\ DateTime.utc_now()),
    do: claim_offered(character_id, account_id, offered(event_content(event_id), now), now)

  @doc "`claim/4` for finishing RewardRotationContent `content` at `level`: only the rows the client's tables give that level."
  @spec claim_content(integer(), integer(), integer(), pos_integer(), DateTime.t()) ::
          {:ok, [struct()]} | :none
  def claim_content(character_id, account_id, content, level, now \\ DateTime.utc_now()),
    do: claim_offered(character_id, account_id, offered(content, level, now), now)

  defp claim_offered(_character_id, _account_id, nil, _now), do: :none

  defp claim_offered(character_id, account_id, offer, now) do
    {:ok, result} = Repo.transaction(fn -> claim_offer(character_id, account_id, offer, now) end)
    result
  end

  @doc """
  `claim/4` for a zone, which must neither wait for the database nor fail with it: written behind
  (`BezgelorDb.WriteBehind`, which waits for a database that is away), with the clock of now.
  `told` gets the packets once the bonus is saved, in the character's writer.
  """
  @spec claim_behind(integer(), integer(), integer(), ([struct()] -> term())) :: :ok
  def claim_behind(character_id, account_id, event_id, told) do
    now = DateTime.utc_now()
    behind(character_id, account_id, offered(event_content(event_id), now), now, told)
  end

  @doc "`claim_content/5` for a zone, as `claim_behind/4`."
  @spec claim_content_behind(integer(), integer(), integer(), pos_integer(), (list() -> term())) ::
          :ok
  def claim_content_behind(character_id, account_id, content, level, told) do
    now = DateTime.utc_now()
    behind(character_id, account_id, offered(content, level, now), now, told)
  end

  defp behind(character_id, account_id, offer, now, told) do
    if offer do
      # The job and its `:after` run in the same process, one right after the other's commit; a batch can hold several.
      key = {__MODULE__, make_ref()}

      job = fn ->
        Process.put(key, claim_offered(character_id, account_id, offer, now))
        :ok
      end

      done = fn result ->
        with {:ok, packets} <- Process.delete(key), :ok <- result, do: told.(packets)
      end

      WriteBehind.enqueue(character_id, :rewards, job, what: "reward rotation bonus", after: done)
    else
      :ok
    end
  end

  # What `content` offers at `now`: `{content, type, ends, rows}`, or nil.
  defp offered(content, now) when is_integer(content) and content > 0 do
    with {type, ends, [_ | _] = rows} <- current(content, now), do: {content, type, ends, rows}
  end

  defp offered(_content, _now), do: nil

  # The same for a character of `level`. A bonus (type 3) alone, with nothing to raise, is no offer.
  defp offered(content, level, now) do
    with {content, type, ends, rows} <- offered(content, now),
         rows = Enum.filter(rows, &(min_level(&1) <= level)),
         true <- Enum.any?(rows, &(&1.reward_type in [1, 2])) do
      {content, type, ends, rows}
    else
      _ -> nil
    end
  end

  defp min_level(%{reward_type: 1, reward_id: id}),
    do: Map.get(client_row("RewardRotationItem", id) || %{}, "minPlayerLevel", 0)

  defp min_level(%{reward_type: 2, reward_id: id}) do
    case BezgelorData.Store.get_reward_rotation_essence(id) do
      {:ok, row} -> Map.get(row, :minPlayerLevel, 0)
      _ -> 0
    end
  end

  defp min_level(%{reward_type: 3, reward_id: id}),
    do: Map.get(client_row("RewardRotationModifier", id) || %{}, "minPlayerLevel", 0)

  defp claim_offer(character_id, account_id, {content, type, ends, rows}, now) do
    with :ok <- RewardRotationClaims.take(character_id, content, ends, now) do
      {paid, packets} = pay(account_id, type, rows)

      locked =
        for r <- rows, r.reward_type in [2, 3] or (r.reward_type == 1 and paid.item?) do
          %{content_type: type, content_id: content, reward_id: r.reward_id, reward_type: r.reward_type}
        end

      updates =
        for l <- locked do
          %ServerRewardRotationLockedUpdate{reward: Map.put(l, :flags, @claimed)}
        end ++
          for l <- locked, l.reward_type == 2 do
            %ServerRewardRotationLockedUpdate{reward: Map.put(l, :flags, @essence_claimed)}
          end

      RewardRotationClaims.record(character_id, content, ends, Enum.map(locked, &Map.put(&1, :flags, @claimed)))

      Logger.info("[Rotation] Character #{character_id} received content #{content}'s bonus: #{inspect(paid)}",
        character_id: character_id
      )

      {:ok, Enum.map(locked, &%ServerRewardRotationLockedAdd{reward: &1}) ++ packets ++ updates}
    else
      _ -> :none
    end
  end

  # What the character has received of the rotations under way, as the locked list takes it.
  defp locked(character_id, now) when is_integer(character_id) do
    for claim <- RewardRotationClaims.current(character_id, now), reward <- claim.rewards do
      Map.new([:content_type, :content_id, :reward_id, :reward_type, :flags], fn key ->
        {key, Map.get(reward, Atom.to_string(key), Map.get(reward, key))}
      end)
    end
  end

  defp locked(_, _), do: []

  # The essence (base × 7, base = the type's essence per point × the bonus) and the item.
  defp pay(account_id, type, rows) do
    value = Enum.find_value(rows, 1.0, &(&1.reward_type == 3 and modifier_value(&1.reward_id)))
    base = round(Map.get(@base_per_point, type, 100) * value)
    signature = round(base * @signature_share)
    bonus = round(base * @essence_bonus_share)

    essence =
      with %{reward_id: id} <- Enum.find(rows, &(&1.reward_type == 2)),
           {:ok, %{accountCurrencyTypeId: currency}} <- BezgelorData.Store.get_reward_rotation_essence(id),
           {:ok, _balance, packets} <-
             Currencies.grant(account_id, currency, base + signature + bonus, "reward rotation", details: %{rotation_essence: id}) do
        Enum.map(packets, fn
          %ServerAccountCurrencyGrant{} = p -> %{p | signature_bonus: signature, essence_bonus: bonus}
          p -> p
        end)
      else
        _ -> []
      end

    item =
      with %{reward_id: id} <- Enum.find(rows, &(&1.reward_type == 1)),
           %{"rewardItemTypeEnum" => 3, "rewardItemObject" => currency, "count" => count} when count > 0 <-
             client_row("RewardRotationItem", id),
           {:ok, _balance, packets} <- Currencies.grant(account_id, currency, count, "reward rotation", details: %{rotation_item: id}) do
        packets
      else
        _ -> []
      end

    {%{essence: if(essence == [], do: 0, else: base + signature + bonus), item?: item != []},
     essence ++ item}
  end

  defp modifier_value(id) do
    case client_row("RewardRotationModifier", id) do
      %{"value" => v} when is_number(v) and v > 0 -> v
      _ -> nil
    end
  end

  # A row of a small client table the store doesn't load (RewardRotationModifier, RewardRotationItem).
  defp client_row(table, id), do: Map.get(client_rows(table), id)

  defp client_rows(table) do
    case :persistent_term.get({__MODULE__, table}, nil) do
      nil ->
        rows =
          with path when is_binary(path) <- BezgelorData.DataDir.resolve(table <> ".json"),
               {:ok, body} <- File.read(path),
               {:ok, json} <- Jason.decode(body) do
            json |> Map.get(String.downcase(table), []) |> Map.new(&{&1["ID"], &1})
          else
            _ -> %{}
          end

        :persistent_term.put({__MODULE__, table}, rows)
        rows

      rows ->
        rows
    end
  end

  defp event_content(event_id) do
    case BezgelorData.Store.get_public_event(event_id) do
      {:ok, row} -> Map.get(row, :rewardRotationContentId)
      _ -> nil
    end
  end

  # The rows on offer now for RewardRotationContent `content`: `{type, ends, rows}`.
  defp current(content, now) do
    Enum.find_value(all(), fn {type, list} ->
      rows = list |> then(&offer(type, &1, now)) |> Enum.filter(&(&1.content_id == content))
      if rows != [], do: {type, elem(period(type, now), 1), rows}
    end)
  end

  @doc "The rows of content type `type`'s rotation on `now`."
  @spec offer(pos_integer(), [list()], DateTime.t()) :: [map()]
  def offer(type, list, %DateTime{} = now) do
    {index, ends} = period(type, now)
    days = DateTime.diff(ends, now, :millisecond) / (@day * 1000)

    list
    |> Enum.at(rem(index, length(list)))
    |> Enum.with_index()
    |> Enum.map(fn {[content, reward_type, reward], i} ->
      %{
        # Unique per row: the content type, the period, the row.
        rotation_id: type * 10_000_000 + rem(index, 100_000) * 100 + i,
        content_id: content,
        expires_in_days: days,
        reward_type: reward_type,
        reward_id: reward
      }
    end)
  end

  # The period `now` falls in for content type `type`: its number and when it ends.
  defp period(type, now) do
    case Map.get(@period_s, type) do
      nil ->
        day = RotationEssence.quest_day(now)
        {Date.to_gregorian_days(day), DateTime.new!(Date.add(day, 1), ~T[10:00:00], "Etc/UTC")}

      seconds ->
        index = div(DateTime.to_unix(now), seconds)
        {index, DateTime.from_unix!((index + 1) * seconds)}
    end
  end

  @doc "The retail rotations by content type."
  @spec all() :: %{pos_integer() => [list()]}
  def all do
    case :persistent_term.get({__MODULE__, :rotations}, nil) do
      nil ->
        rotations = usable(load(), client_rows("RewardRotationModifier"), client_rows("RewardRotationItem"))
        :persistent_term.put({__MODULE__, :rotations}, rotations)
        rotations

      rotations ->
        rotations
    end
  end

  @doc false
  # No rotations without both client tables: the essence multiplier and the items come from them.
  def usable(rotations, modifiers, items) when map_size(modifiers) > 0 and map_size(items) > 0, do: rotations

  def usable(_rotations, _modifiers, _items) do
    Logger.warning(
      "[Rotation] RewardRotationModifier.json or RewardRotationItem.json is missing: no reward rotations are offered. Extract the client data again."
    )

    %{}
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @data_file)

    with {:ok, body} <- File.read(path),
         {:ok, %{"rotations" => rotations}} <- Jason.decode(body) do
      Map.new(rotations, fn {type, list} -> {String.to_integer(type), list} end)
    else
      _ -> %{}
    end
  end
end
