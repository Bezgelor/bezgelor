defmodule BezgelorDb.ChatModeration do
  @moduledoc """
  The data behind the portal's chat moderation console (designed; NexusForever
  has none): the chat log, with a configurable retention, and administrator
  mutes.

  ## Privacy

  The log holds what players said to each other, whispers included. It is
  kept only for `config :bezgelor_world, :chat_log_retention_days` (default 7;
  0 keeps nothing), only the channels in `:chat_log_channels` are logged, and
  only accounts with the `chat.moderate` permission can read it in the portal.
  Every search is written to the audit log. See `docs/research/2026-10-11-social.md`.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{ChatLog, ChatMute}

  ## Log

  @doc "Insert log rows (maps with `ChatLog.fields/0` keys; `inserted_at` is filled in)."
  @spec insert_logs([map()]) :: non_neg_integer()
  def insert_logs([]), do: 0

  def insert_logs(rows) do
    now = DateTime.utc_now()
    rows = Enum.map(rows, &Map.put_new(&1, :inserted_at, now))
    {n, _} = Repo.insert_all(ChatLog, rows)
    n
  end

  @doc """
  Search the log. Options: `:text` (substring), `:sender` and `:recipient`
  (name substrings), `:character_id` (sender or recipient), `:channel_type`,
  `:since`, `:until` (DateTime), `:limit` (default 100, at most 500), `:offset`.
  Newest first.
  """
  @spec search(keyword()) :: [ChatLog.t()]
  def search(opts \\ []) do
    ChatLog
    |> filter_log(opts)
    |> order_by([l], desc: l.inserted_at, desc: l.id)
    |> limit(^min(Keyword.get(opts, :limit, 100), 500))
    |> offset(^Keyword.get(opts, :offset, 0))
    |> Repo.all()
  end

  @doc "How many rows match (same options as `search/1`, without paging)."
  @spec count(keyword()) :: non_neg_integer()
  def count(opts \\ []) do
    ChatLog |> filter_log(opts) |> select([l], count(l.id)) |> Repo.one()
  end

  defp filter_log(query, opts) do
    Enum.reduce(opts, query, fn
      {:text, text}, q when text not in [nil, ""] ->
        where(q, [l], ilike(l.text, ^"%#{escape(text)}%"))

      {:sender, name}, q when name not in [nil, ""] ->
        where(q, [l], ilike(l.sender_name, ^"%#{escape(name)}%"))

      {:recipient, name}, q when name not in [nil, ""] ->
        where(q, [l], ilike(l.recipient_name, ^"%#{escape(name)}%"))

      {:character_id, id}, q when is_integer(id) ->
        where(q, [l], l.sender_character_id == ^id or l.recipient_character_id == ^id)

      {:channel_type, type}, q when is_integer(type) ->
        where(q, [l], l.channel_type == ^type)

      {:since, %DateTime{} = t}, q ->
        where(q, [l], l.inserted_at >= ^t)

      {:until, %DateTime{} = t}, q ->
        where(q, [l], l.inserted_at <= ^t)

      _, q ->
        q
    end)
  end

  defp escape(text), do: String.replace(text, ["\\", "%", "_"], &"\\#{&1}")

  @doc """
  What a character wrote in the `minutes` before `until`, oldest first, at most the newest 30 lines:
  channel lines, and of its whispers only those to `reader_id`. For a report about a player: the
  whispers to others are nobody's business there.
  """
  @spec lines_before(integer(), integer() | nil, DateTime.t(), pos_integer()) :: [ChatLog.t()]
  def lines_before(character_id, reader_id, %DateTime{} = until, minutes) do
    since = DateTime.add(until, -minutes * 60, :second)

    from(l in ChatLog,
      where:
        l.sender_character_id == ^character_id and l.inserted_at >= ^since and l.inserted_at <= ^until,
      where:
        (is_nil(l.recipient_character_id) and is_nil(l.recipient_name)) or
          l.recipient_character_id == ^(reader_id || 0),
      order_by: [desc: l.inserted_at, desc: l.id],
      limit: 30
    )
    |> Repo.all()
    |> Enum.reverse()
  end

  @doc "Delete log rows older than `days` days; returns how many."
  @spec prune_logs(non_neg_integer()) :: non_neg_integer()
  def prune_logs(days) do
    cutoff = DateTime.utc_now() |> DateTime.add(-days * 86_400, :second)
    {n, _} = Repo.delete_all(from l in ChatLog, where: l.inserted_at < ^cutoff)
    n
  end

  @doc "Delete every log row of a character (a data-removal request); returns how many."
  @spec delete_logs_for(integer()) :: non_neg_integer()
  def delete_logs_for(character_id) do
    {n, _} =
      Repo.delete_all(
        from l in ChatLog,
          where: l.sender_character_id == ^character_id or l.recipient_character_id == ^character_id
      )

    n
  end

  ## Mutes

  @doc """
  Mute a character. Attributes: `:character_id` (required), `:account_id`,
  `:account_wide`, `:reason`, `:muted_by_account_id`, and either `:expires_at`
  or `:minutes` (neither: until lifted).
  """
  @spec mute(map()) :: {:ok, ChatMute.t()} | {:error, Ecto.Changeset.t()}
  def mute(attrs) do
    attrs =
      case attrs do
        %{minutes: minutes} when is_integer(minutes) and minutes > 0 ->
          expires = DateTime.utc_now() |> DateTime.add(minutes * 60, :second) |> DateTime.truncate(:second)
          attrs |> Map.delete(:minutes) |> Map.put(:expires_at, expires)

        _ ->
          Map.delete(attrs, :minutes)
      end

    %ChatMute{} |> ChatMute.changeset(attrs) |> Repo.insert()
  end

  @doc "Lift a mute now."
  @spec lift(ChatMute.t() | integer(), integer() | nil) ::
          {:ok, ChatMute.t()} | {:error, term()}
  def lift(%ChatMute{} = mute, admin_account_id) do
    mute
    |> ChatMute.changeset(%{
      lifted_at: DateTime.utc_now() |> DateTime.truncate(:second),
      lifted_by_account_id: admin_account_id
    })
    |> Repo.update()
  end

  def lift(id, admin_account_id) when is_integer(id) do
    case Repo.get(ChatMute, id) do
      nil -> {:error, :not_found}
      mute -> lift(mute, admin_account_id)
    end
  end

  @doc "Mutes in force now."
  @spec active_mutes() :: [ChatMute.t()]
  def active_mutes do
    now = DateTime.utc_now()

    Repo.all(
      from m in ChatMute,
        where: is_nil(m.lifted_at) and (is_nil(m.expires_at) or m.expires_at > ^now),
        order_by: m.id
    )
  end

  @doc "Mutes of a character, newest first (the portal's history)."
  @spec mutes_for(integer()) :: [ChatMute.t()]
  def mutes_for(character_id) do
    Repo.all(from m in ChatMute, where: m.character_id == ^character_id, order_by: [desc: m.id])
  end

  @doc "The mute with this id."
  @spec get_mute(integer()) :: ChatMute.t() | nil
  def get_mute(id), do: Repo.get(ChatMute, id)
end
