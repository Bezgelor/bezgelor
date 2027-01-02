defmodule BezgelorDb.ApiKeys do
  @moduledoc """
  Keys for programs that read this server's data over HTTP (docs/design/api-keys.md).

  Staff make a key for each program on the website. It is `bak_` and 32 random bytes; only its SHA-256 is kept, so
  it can be shown once and never again. What a key may do is written on it when it is made and never changes: a
  permission that is added to `permissions/0` later is on no key that exists. To change one, make another
  (`replace/2`) and revoke the old one when its program has moved over.

  `check/1` runs for every request and never asks the database: the keys that work are in an ETS table of this
  process. It is filled at the start, told at once of a key that is made or revoked here, and read again every
  30 seconds for what another node changed. Every refusal is the same `:unknown`, so an answer built on it cannot
  say whether a key exists, was revoked or has expired.

  The process also writes when each key was last used, once per round and not once per request.
  """

  use GenServer

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.ApiKey

  require Logger

  @table __MODULE__
  @prefix "bak_"
  @refresh_ms 30_000

  @permissions [
    {"runs.read", "Every recorded run"},
    {"runs.read_public", "Only the runs that were made public"}
  ]

  @typedoc "What a request with a key may do."
  @type entry :: %{
          id: integer(),
          name: String.t(),
          permissions: [String.t()],
          per_minute: pos_integer(),
          expires_at: integer() | nil
        }

  @doc "The permissions a key can be given, with a line on each."
  @spec permissions() :: [{String.t(), String.t()}]
  def permissions, do: @permissions

  # -- staff ------------------------------------------------------------------------------

  @doc "An empty changeset for the page's form."
  @spec change(map()) :: Ecto.Changeset.t()
  def change(attrs \\ %{}), do: ApiKey.changeset(%ApiKey{}, attrs, known())

  @doc """
  Make a key. `attrs`: `name`, `contact`, `permissions`, `per_minute` and, when it is to end, `expires_at`.
  `{:ok, row, key}`: `key` is the only copy.
  """
  @spec issue(map(), integer() | nil) ::
          {:ok, ApiKey.t(), String.t()} | {:error, Ecto.Changeset.t()}
  def issue(attrs, account_id) do
    key = @prefix <> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    changeset =
      %ApiKey{key_hash: hash(key), created_by: account_id}
      |> ApiKey.changeset(attrs, known())

    with {:ok, row} <- Repo.insert(changeset) do
      :ok = GenServer.call(__MODULE__, {:made, row})
      {:ok, row, key}
    end
  end

  @doc """
  A second key like key `id`, for a program that changes its key without a break: the old one works until it is
  revoked. One that ends after some time gets the same time again, from now.
  """
  @spec replace(integer(), integer() | nil) ::
          {:ok, ApiKey.t(), String.t()} | {:error, :not_found | Ecto.Changeset.t()}
  def replace(id, account_id) do
    case Repo.one(from(k in ApiKey, where: k.id == ^id and is_nil(k.revoked_at))) do
      nil ->
        {:error, :not_found}

      old ->
        expires_at =
          old.expires_at &&
            DateTime.add(now(), max(DateTime.diff(old.expires_at, old.inserted_at), 86_400))

        old
        |> Map.take([:name, :contact, :permissions, :per_minute])
        |> Map.put(:expires_at, expires_at)
        |> issue(account_id)
    end
  end

  @doc """
  Revoke a key at once. It emits `[:bezgelor, :api_key, :revoked]` with its `key_id`, for whoever holds a request of
  that key open; such a request can also ask `working?/1`.
  """
  @spec revoke(integer()) :: {:ok, ApiKey.t()} | {:error, :not_found}
  def revoke(id) do
    query = from(k in ApiKey, where: k.id == ^id and is_nil(k.revoked_at), select: k)

    case Repo.update_all(query, set: [revoked_at: now()]) do
      {1, [row]} ->
        :ok = GenServer.call(__MODULE__, {:revoked, id})
        :telemetry.execute([:bezgelor, :api_key, :revoked], %{count: 1}, %{key_id: id})
        {:ok, row}

      _ ->
        {:error, :not_found}
    end
  end

  @doc "Every key, newest first: those that work, then the newest 100 of the revoked ones."
  @spec list() :: [ApiKey.t()]
  def list do
    Repo.all(from(k in ApiKey, where: is_nil(k.revoked_at), order_by: [desc: k.id])) ++
      Repo.all(
        from(k in ApiKey, where: not is_nil(k.revoked_at), order_by: [desc: k.id], limit: 100)
      )
  end

  # -- each request -----------------------------------------------------------------------

  @doc """
  What the holder of this key may do now, and counts the request. `{:error, :unknown}` for everything that is no
  working key; `{:error, {:too_many, seconds}}` when the key has used up its requests for this minute.
  """
  @spec check(term(), integer()) ::
          {:ok, entry()} | {:error, :unknown | {:too_many, pos_integer()}}
  def check(key, now \\ System.os_time(:second))

  def check(@prefix <> _ = key, now) when byte_size(key) < 100 do
    with [{_, _id, entry}] <- :ets.lookup(@table, {:key, hash(key)}),
         true <- entry.expires_at == nil or entry.expires_at > now do
      count(entry, now)
    else
      _ -> {:error, :unknown}
    end
  rescue
    # No table: the application is starting or stopping. Nobody gets in.
    ArgumentError -> {:error, :unknown}
  end

  def check(_key, _now), do: {:error, :unknown}

  defp count(entry, now) do
    minute = div(now, 60)
    used = :ets.update_counter(@table, {:count, entry.id, minute}, 1, {nil, 0})

    if used > entry.per_minute do
      {:error, {:too_many, (minute + 1) * 60 - now}}
    else
      :ets.insert(@table, {{:used, entry.id}, now})
      {:ok, entry}
    end
  end

  @doc "Whether key `id` still works, for a request that stays open. Asks no database either."
  @spec working?(integer(), integer()) :: boolean()
  def working?(id, now \\ System.os_time(:second)) do
    case :ets.match_object(@table, {{:key, :_}, id, :_}) do
      [{_, _, %{expires_at: at}}] -> at == nil or at > now
      [] -> false
    end
  rescue
    ArgumentError -> false
  end

  # -- the process ------------------------------------------------------------------------

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Read the keys again and write when they were last used, as every 30 seconds."
  @spec refresh() :: :ok
  def refresh, do: GenServer.call(__MODULE__, :refresh)

  @impl true
  def init(_opts) do
    :ets.new(@table, [
      :named_table,
      :set,
      :public,
      read_concurrency: true,
      write_concurrency: true
    ])

    # Tests turn the rounds off: outside a test there is no connection to read with.
    case Application.get_env(:bezgelor_db, :api_key_refresh_ms, @refresh_ms) do
      nil -> {:ok, nil}
      # Before the start goes on, so that no key is refused because it was not read yet.
      ms -> {:ok, read(ms)}
    end
  end

  @impl true
  def handle_info(:round, ms), do: {:noreply, read(ms)}
  def handle_info(_msg, ms), do: {:noreply, ms}

  @impl true
  def handle_call(:refresh, _from, ms) do
    load()
    {:reply, :ok, ms}
  end

  # Made and revoked keys go through this process, so that a round that read the table before the change cannot put
  # back what it read.
  def handle_call({:made, row}, _from, ms) do
    :ets.insert(@table, object(row))
    {:reply, :ok, ms}
  end

  def handle_call({:revoked, id}, _from, ms) do
    :ets.match_delete(@table, {{:key, :_}, id, :_})
    {:reply, :ok, ms}
  end

  # A round that fails (the database is away) leaves the keys as they were and is tried again.
  defp read(ms) do
    try do
      load()
    rescue
      error -> Logger.warning("[ApiKeys] the keys were not read: #{Exception.message(error)}")
    catch
      :exit, _ -> Logger.warning("[ApiKeys] the keys were not read: no database")
    end

    Process.send_after(self(), :round, ms)
    ms
  end

  defp load do
    write_last_used()
    now = now()

    objects =
      from(k in ApiKey,
        where: is_nil(k.revoked_at) and (is_nil(k.expires_at) or k.expires_at > ^now)
      )
      |> Repo.all()
      |> Enum.map(&object/1)

    kept = MapSet.new(objects, &elem(&1, 0))

    for [hash] <- :ets.match(@table, {{:key, :"$1"}, :_, :_}),
        {:key, hash} not in kept,
        do: :ets.delete(@table, {:key, hash})

    :ets.insert(@table, objects)

    # The requests of minutes that are over.
    minute = div(System.os_time(:second), 60)
    :ets.select_delete(@table, [{{{:count, :_, :"$1"}, :_}, [{:<, :"$1", minute}], [true]}])
  end

  defp write_last_used do
    for {{:used, id} = key, at} <- :ets.match_object(@table, {{:used, :_}, :_}) do
      Repo.update_all(from(k in ApiKey, where: k.id == ^id),
        set: [last_used_at: DateTime.from_unix!(at)]
      )

      # Unless it was used again meanwhile.
      :ets.delete_object(@table, {key, at})
    end
  end

  defp object(row) do
    entry = %{
      id: row.id,
      name: row.name,
      permissions: row.permissions,
      per_minute: row.per_minute,
      expires_at: row.expires_at && DateTime.to_unix(row.expires_at)
    }

    {{:key, row.key_hash}, row.id, entry}
  end

  defp known, do: Enum.map(@permissions, &elem(&1, 0))
  defp hash(key), do: :crypto.hash(:sha256, key)
  defp now, do: DateTime.utc_now(:second)
end
