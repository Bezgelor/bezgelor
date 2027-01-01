defmodule BezgelorDb.WriteBehind.Tables do
  @moduledoc """
  The write-behind tables (`BezgelorDb.WriteBehind`), owned by this process so
  they outlive any writer:

    * jobs: `ordered_set` of `{{character_id, seq}, tag, key, job}`, `seq`
      a node-wide monotonic integer, so a character's jobs sort in queue order. The tag
      `:any` counts as every tag (a hand-in can write all of them);
    * overlay: `set` of `{{character_id, key}, token, value}`;
    * session: `set` of `{{character_id, tag}, version, value}`, the state of an
      online character kept for the length of its session (see "The session cache"
      in `BezgelorDb.WriteBehind`). `value` is `:none` (nothing cached, a fill may
      land) or `{:v, term}`. `version` changes on every write and invalidation, so
      a fill or a put that was computed before one cannot land after it.

  Apart from opening and closing a session (which monitors the process that owns
  it) the process does nothing, so it does not crash.
  """

  use GenServer

  @jobs :bezgelor_write_behind_jobs
  @overlay :bezgelor_write_behind_overlay
  @session :bezgelor_write_behind_session

  # What a session caches (a tag of `BezgelorDb.WriteBehind`).
  @session_tags [:inventory]

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    # Named here, before any writer asks: two that asked at once could each name it.
    BezgelorDb.WriteBehind.Receipts.run()

    :ets.new(@jobs, [
      :ordered_set,
      :public,
      :named_table,
      write_concurrency: true,
      read_concurrency: true
    ])

    :ets.new(@overlay, [
      :set,
      :public,
      :named_table,
      write_concurrency: true,
      read_concurrency: true
    ])

    {:ok, prepare(nil)}
  end

  # The state is `%{owners: character_id => {pid, monitor ref}}`: the session goes with its
  # process. A process started before the session cache existed (a hot code load) has the state
  # `nil` and no session table; both are made on the first call, so loading this code never
  # crashes the process that owns the queue.
  defp prepare(state) do
    if :ets.whereis(@session) == :undefined do
      :ets.new(@session, [
        :set,
        :public,
        :named_table,
        write_concurrency: true,
        read_concurrency: true
      ])
    end

    case state do
      %{owners: _} -> state
      _ -> %{owners: %{}}
    end
  end

  @impl true
  def handle_call({:open_session, character_id, owner, tags}, _from, state) do
    state = release_owner(prepare(state), character_id)
    ref = Process.monitor(owner)
    for tag <- tags, do: :ets.insert(@session, {{character_id, tag}, new_version(), :none})
    {:reply, :ok, put_in(state.owners[character_id], {owner, ref})}
  end

  # Only the owner closes it: a connection that was replaced by a newer login of the
  # character (which opened the session again) must not drop the newer one's.
  def handle_call({:close_session, character_id, closer}, _from, state) do
    state = prepare(state)

    case state.owners[character_id] do
      {owner, _ref} when owner != closer ->
        {:reply, :ok, state}

      _ ->
        drop_session(character_id)
        {:reply, :ok, release_owner(state, character_id)}
    end
  end

  @impl true
  # The owner of a session ended (a crash, a kill): the session ends with it, unless
  # a newer owner has opened it again meanwhile.
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    state = prepare(state)

    case Enum.find(state.owners, fn {_cid, {_pid, r}} -> r == ref end) do
      {character_id, _} ->
        drop_session(character_id)
        {:noreply, update_in(state.owners, &Map.delete(&1, character_id))}

      nil ->
        {:noreply, state}
    end
  end

  def handle_info(_msg, state), do: {:noreply, state}

  defp release_owner(state, character_id) do
    case Map.pop(state.owners, character_id) do
      {{_pid, ref}, owners} ->
        Process.demonitor(ref, [:flush])
        %{state | owners: owners}

      {nil, _} ->
        state
    end
  end

  # -- jobs ---------------------------------------------------------------------------

  @doc false
  def insert_job(character_id, job) do
    seq = System.unique_integer([:monotonic, :positive])
    :ets.insert(@jobs, {{character_id, seq}, job.tag, job.key, job})
    seq
  end

  @doc "The first queued job of a character: `{seq, job}` or nil."
  def first_job(character_id), do: next_job(character_id, 0)

  @doc "The character's next queued job after `seq`: `{seq, job}` or nil."
  def next_job(character_id, after_seq) do
    case :ets.next(@jobs, {character_id, after_seq}) do
      {^character_id, seq} = k ->
        case :ets.lookup(@jobs, k) do
          [{_, _tag, _key, job}] -> {seq, job}
          [] -> next_job(character_id, after_seq)
        end

      _ ->
        nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc false
  def delete_job(character_id, seq), do: :ets.delete(@jobs, {character_id, seq})

  @doc """
  Is the job at `seq` superseded: a later job of the character has the same
  `key`, with no keyless job between them?
  """
  def superseded?(_character_id, _seq, nil), do: false

  def superseded?(character_id, seq, key) do
    @jobs
    |> :ets.select([
      {{{character_id, :"$1"}, :_, :"$2", :_}, [{:>, :"$1", seq}], [{{:"$1", :"$2"}}]}
    ])
    |> Enum.sort()
    |> Enum.reduce_while(false, fn
      {_, nil}, _ -> {:halt, false}
      {_, ^key}, _ -> {:halt, true}
      _, acc -> {:cont, acc}
    end)
  end

  @doc "Any job with one of `tags` (`:all`: any job) queued or running for the character?"
  def pending?(character_id, tags) do
    :ets.select_count(@jobs, [{{{character_id, :_}, :"$1", :_, :_}, guard(tags), [true]}]) > 0
  rescue
    ArgumentError -> false
  end

  defp guard(:all), do: []

  defp guard(tags) when is_list(tags),
    do: [List.to_tuple([:orelse | Enum.map([:any | tags], &{:"=:=", :"$1", &1})])]

  @doc "Characters with queued jobs."
  def characters do
    @jobs |> :ets.select([{{{:"$1", :_}, :_, :_, :_}, [], [:"$1"]}]) |> Enum.uniq()
  rescue
    ArgumentError -> []
  end

  @doc "Queued jobs of a character, or of everyone (nil)."
  def count(nil) do
    :ets.info(@jobs, :size) || 0
  end

  def count(character_id),
    do: :ets.select_count(@jobs, [{{{character_id, :_}, :_, :_, :_}, [], [true]}])

  @doc """
  The queue by character: `[{character_id, jobs, oldest_queued_at}]` (monotonic
  ms), the longest queue first.
  """
  def queues do
    @jobs
    |> :ets.select([{{{:"$1", :_}, :_, :_, %{queued_at: :"$2"}}, [], [{{:"$1", :"$2"}}]}])
    |> Enum.reduce(%{}, fn {cid, at}, acc ->
      Map.update(acc, cid, {1, at}, fn {n, oldest} -> {n + 1, min(oldest, at)} end)
    end)
    |> Enum.map(fn {cid, {n, oldest}} -> {cid, n, oldest} end)
    |> Enum.sort_by(fn {cid, n, oldest} -> {-n, oldest, cid} end)
  rescue
    ArgumentError -> []
  end

  @doc "Forget a character's queued jobs and overlays (tests: what a crash of the node loses)."
  def forget(character_id) do
    :ets.match_delete(@jobs, {{character_id, :_}, :_, :_, :_})
    :ets.match_delete(@overlay, {{character_id, :_}, :_, :_})
    drop_session(character_id)
    :ok
  end

  # -- overlay --------------------------------------------------------------------------

  @doc false
  def put_overlay(character_id, key, value) do
    token = System.unique_integer([:monotonic, :positive])
    :ets.insert(@overlay, {{character_id, key}, token, value})
    token
  end

  @doc false
  def overlay(character_id, key) do
    case :ets.lookup(@overlay, {character_id, key}) do
      [{_, _token, value}] -> {:ok, value}
      [] -> :error
    end
  rescue
    ArgumentError -> :error
  end

  @doc false
  def clear_overlay(character_id, key, token) do
    :ets.select_delete(@overlay, [{{{character_id, key}, token, :_}, [], [true]}])
    :ok
  rescue
    ArgumentError -> :ok
  end

  @doc false
  def drop_overlay(character_id, key) do
    :ets.delete(@overlay, {character_id, key})
    :ok
  rescue
    ArgumentError -> :ok
  end

  # -- session cache --------------------------------------------------------------------

  @doc "The tags a session caches."
  def session_tags, do: @session_tags

  @doc """
  Open the session of `character_id` (it enters the world) for `owner`: every tag
  starts empty, at a new version. A session already open is reset. It ends when
  `close_session/1` is called or `owner` ends.
  """
  def open_session(character_id, owner \\ self(), tags \\ @session_tags),
    do: GenServer.call(__MODULE__, {:open_session, character_id, owner, tags})

  @doc """
  End the session (logout, disconnect): its cached state is dropped. Does nothing
  when another process than `closer` owns the session now.
  """
  def close_session(character_id, closer \\ self()),
    do: GenServer.call(__MODULE__, {:close_session, character_id, closer})

  @doc "Is a session open for the character?"
  def session?(character_id) do
    Enum.any?(@session_tags, &:ets.member(@session, {character_id, &1}))
  rescue
    ArgumentError -> false
  end

  @doc """
  The cached state: `{:hit, value, version}`, `{:miss, version}` (the session is
  open, nothing is cached: read the database, then `session_fill/4` with this
  version) or `:closed` (no session: the cache is not used).
  """
  def session_read(character_id, tag) do
    case :ets.lookup(@session, {character_id, tag}) do
      [{_, version, {:v, value}}] -> {:hit, value, version}
      [{_, version, :none}] -> {:miss, version}
      [] -> :closed
    end
  rescue
    ArgumentError -> :closed
  end

  @doc """
  Cache `value`, read from the database when the version was `version`. Lands only
  if nothing was written or invalidated since (the version is unchanged) and
  nothing is cached yet; the version stays. `:stale` otherwise (the value may be
  older than the database).
  """
  def session_fill(character_id, tag, version, value) do
    key = {character_id, tag}

    case :ets.select_replace(@session, [
           {{key, version, :none}, [], [{{{:const, key}, version, {:const, {:v, value}}}}]}
         ]) do
      1 -> :ok
      0 -> :stale
    end
  rescue
    ArgumentError -> :stale
  end

  @doc """
  Replace the cached state with `value`, the state a write leaves, when the
  version is still `version` (the writer built `value` from what the cache held
  at `version`). A new version is set. When it is not (another write came
  between), the entry is invalidated instead and `:stale` is returned: a miss
  reads the database after the queued writes, so it is never wrong.
  """
  def session_put(character_id, tag, version, value) do
    key = {character_id, tag}

    case version != nil and
           :ets.select_replace(@session, [
             {{key, version, :_}, [], [{{{:const, key}, new_version(), {:const, {:v, value}}}}]}
           ]) do
      1 ->
        :ok

      _ ->
        invalidate(character_id, tag)
        :stale
    end
  rescue
    ArgumentError -> :stale
  end

  @doc """
  Drop the cached state of a tag (all tags with `:all`) and change its version,
  so a read that began earlier cannot fill it. Nothing happens for a character
  without a session.
  """
  def invalidate(character_id, :all) do
    Enum.each(@session_tags, &invalidate(character_id, &1))
  end

  def invalidate(character_id, tag) do
    key = {character_id, tag}

    :ets.select_replace(@session, [
      {{key, :_, :_}, [], [{{{:const, key}, new_version(), :none}}]}
    ])

    :ok
  rescue
    ArgumentError -> :ok
  end

  defp drop_session(character_id) do
    :ets.match_delete(@session, {{character_id, :_}, :_, :_})
  rescue
    ArgumentError -> :ok
  end

  defp new_version, do: System.unique_integer([:monotonic, :positive])
end
