defmodule BezgelorDb.WriteBehind do
  @moduledoc """
  Per-character write-behind: the client is told first, the database follows.

  A gameplay process (a zone, a connection) that changes a character's state
  in memory tells the client at once and hands the database write to the
  character's **writer**, one process per character
  (`BezgelorDb.WriteBehind.Writer`) that runs that character's writes one at a
  time, in the order they were queued. A slow disk then delays the database,
  not the player: on 2026-10-20 single writes took 0.4-2.6 s under host I/O
  pressure while reads took 1-4 ms, and loot reached the client 7 s after the
  Vacuum key (bez-7pn).

      WriteBehind.enqueue(character_id, :character, fn -> Characters.set_experience(...) end,
        key: :experience, what: "experience")

  ## Ordering and reads

    * Jobs of one character run in queue order. A job with a `:key` is a "set
      this row to its latest value" write: a queued job is skipped when a
      later job has the same key with no keyless job between them (the later
      one writes the newer value).
    * Every job has a **tag** (`:inventory`, `:currency`, `:character`,
      `:quests`, `:paths`, `:satchel`; `:any`, a confirmed write, is all of them). `flush/2` waits until no job with those tags is
      queued or running for the character. Reads that become a character's
      in-memory state (login, a zone change, the quest log) flush first, and so
      do the synchronous writers that must see every earlier change (trade,
      mail credits, spending currency).
    * A queued gain is written as an addition to the row as it is then (credits, a
      stack of items, a satchel slot), never as the total the client was told: the
      zone does not wait for the character's other writers, so one of them may
      change the row between the zone's read and the queued write.
    * While a write is queued, the state the client was told is kept in an
      **overlay** (`put_overlay/3`, `overlay/2`), so that a reader gets the state
      as it will be, not as the database has it yet. The job that writes it
      clears the overlay (`clear_overlay/3`) when it is the last one. This is
      what a character without a session (below) and the currency and the
      satchel use.

  ## The session cache

  For the length of a session (from entering the world to logout or disconnect)
  the inventory of an online character is kept in memory, and
  `BezgelorWorld.Inventory.load/1` reads it from there: no flush and no query,
  so a zone process never waits on the database for it. It is the overlay made
  to stay: the same ETS tables, keyed `{character_id, tag}`, with a version.

    * `open_session/2` (world entry) starts it empty; the read of the inventory
      that world entry makes (`BezgelorDb.Inventory.seed_session/1`) fills it.
      `close_session/1` (logout, disconnect) drops it, and so does the end of
      the process that opened it.
    * The entry always means **the database as it will be once the queued jobs
      are written**. A write-behind commit puts the state the client was told
      (`session_put/4`) before it queues the job, and leaves it there when the
      job commits; a job that is dropped invalidates it.
    * A write that does not come from the character's own commit (trade, mail,
      auction, vendor, quest turn-ins, crafting, salvage, grants, GM commands,
      durability) invalidates it (`invalidate/2`) in its `BezgelorDb` context
      function, once the transaction has ended (`BezgelorDb.Repo.after_transaction/1`:
      a write inside a caller's transaction waits for the caller's commit).
    * A **miss** (the entry was invalidated) reads the database as before
      (flush, then query) and fills the entry (`session_fill/4`).
    * **The race.** Every entry has a version, new on every put and every
      invalidation. A reader takes the version before it reads the database and
      fills only if the version is unchanged, so rows read just before a
      commit can never land in the cache after it. The same version guards
      commits: a commit that built its state from an entry which has changed
      since (another process wrote in between) invalidates instead of putting.
      That makes the invalidations the cache's whole correctness argument, and
      a read-through fill is chosen over "only the write path fills" because the
      write path does not see writes by other processes, which would need the
      same invalidation anyway.

    * Tags: `:inventory` today. The others (`:currency`, `:character`, `:quests`,
      `:paths`, `:satchel`) can follow the same way; each needs every writer of its
      rows to invalidate.

  ## Batches and commits

    * The writer takes the queued jobs a batch at a time (up to
      `batch_max_jobs`, 50, or `batch_max_ms`, 250 ms of work) and runs them in
      one transaction, so a slow disk flushes once per batch, not once per
      write. A job's own `Repo.transaction` joins the batch's.
    * If any job of a batch fails, the batch is rolled back and its jobs run
      again one at a time (`BezgelorDb.WriteBehind.Writer`): one bad write
      never blocks or drops the others.
    * Callbacks (`:after`), the overlay clear, the `:written` telemetry and the
      replies to `flush/3` come after the commit, never inside the transaction.
      A `clear_overlay/3` called from inside a job waits for the commit too.
    * Every write-behind transaction commits asynchronously (`SET LOCAL
      synchronous_commit TO OFF`, setting `async_commit`): Postgres reports the
      commit before the WAL reaches the disk. The synchronous paths (trade,
      mail, auction, vendor, crafting) do not use the writer and keep the full
      guarantee, and so do confirmed writes (below).

  ## Confirmed writes

  A quest hand-in gives a reward that must come exactly once, so the player is told only after it is stored. It
  still must not hold the zone up. `confirm/4` queues it like any other job, waits for the disk, and hands the
  result back (`BezgelorWorld.Zone.PendingSaves` holds that player's other changes meanwhile).

  ## Written once

  A commit can succeed without its answer arriving (the connection is lost in that moment). Every transaction of
  a writer therefore stores the number of its last job (`BezgelorDb.WriteBehind.Receipts`), and a job is tried again
  only when that number does not cover it.

  ## Failures and crashes

    * A job that fails (returns `{:error, _}`, `:error`, raises or exits) is
      logged and retried with backoff (`:max_attempts`, default 5, from 200 ms
      doubling to 5 s). After the last attempt it is dropped and logged as an
      error (`[:bezgelor_db, :write_behind, :dropped]`, shown on the admin
      metrics page and in the health check): the client was told of a change
      the database never got. Nothing is lost silently.
    * A failure that says the database could not be reached (no connection
      free in the pool, the connection lost, PostgreSQL shutting down or
      starting) is not counted as an attempt and never drops the job: the job
      and the jobs behind it wait, tried again with the same backoff, until
      the database answers. A `flush/3` meanwhile times out (`{:error,
      :timeout}`) and the lag alert reports the wait.
    * Queued jobs live in an ETS table owned by `BezgelorDb.WriteBehind.Tables`,
      not in the writer, so a writer that crashes is restarted and carries on.
    * A clean stop (`systemctl stop`, the release's `stop`) writes everything
      queued before the Repo stops: the world application stops first, then
      the writers drain (up to `Writer.shutdown_ms/0`, 30 s), then the Repo.
      A database that cannot be reached is given `stop_ms` of it; the log then
      says how many writes are left.
    * A crash of the game server (the VM killed, out of memory) loses only what
      was still queued: in normal operation a few hundred milliseconds of a
      character's loot, experience, credits and quest progress; under heavy
      disk contention more, but a batch writes a whole queue in one commit, so
      the queue stays short.
    * A crash of Postgres or of the host loses at most about three times
      Postgres's `wal_writer_delay` (200 ms by default, so about 0.6 s) of
      committed write-behind work. Nothing is corrupted: the database comes
      back as it was at an earlier commit.
    * Anything that moves value between characters or out of the game
      (trades, mail, the marketplace, vendors, salvage, crafting, the guild
      bank and registration fee, plug payments) flushes the
      characters' queues before its transaction and writes synchronously (it is
      refused, with nothing changed, when they are not made in time), and a quest
      turn-in is a confirmed write behind everything queued, so
      a crash can roll a player back but never duplicate an item or credits
      (`BezgelorWorld.WriteBehind.NoDuplicateTest` checks each path).

  Settings (`config :bezgelor_db, :write_behind, ...`): `enabled` (default
  true; false runs every job at once in the caller, as before),
  `async_commit` (default true), `batch_max_jobs` (50), `batch_max_ms` (250),
  `max_attempts`, `idle_ms` (a writer with nothing to do stops after this long,
  default 30 s), `flush_timeout` (default 15 s), `stop_ms` (25 s, above).

  The queue, the lag and the dropped writes are on the admin metrics page and
  in `BezgelorDb.WriteBehind.Stats.snapshot/1`.
  """

  alias BezgelorDb.WriteBehind.{Tables, Writer}

  require Logger

  @registry BezgelorDb.WriteBehind.Registry
  @supervisor BezgelorDb.WriteBehind.Supervisor
  @deferred_clears :bezgelor_write_behind_deferred_clears
  @flushed :bezgelor_write_behind_flushed

  @type tag :: :inventory | :currency | :character | :quests | :paths | :satchel | atom()

  @doc "The children to start under the database application (after the Repo)."
  @spec children() :: [Supervisor.child_spec() | module() | {module(), term()}]
  def children do
    [
      Tables,
      BezgelorDb.WriteBehind.Stats,
      {Registry, keys: :unique, name: @registry},
      {DynamicSupervisor, name: @supervisor, strategy: :one_for_one}
    ]
  end

  @doc "The effective settings."
  @spec settings() :: keyword()
  def settings do
    Keyword.merge(
      [
        enabled: true,
        async_commit: true,
        batch_max_jobs: 50,
        batch_max_ms: 250,
        max_attempts: 5,
        idle_ms: 30_000,
        flush_timeout: 15_000,
        stop_ms: 25_000,
        base_backoff_ms: 200,
        max_backoff_ms: 5_000
      ],
      Application.get_env(:bezgelor_db, :write_behind, [])
    )
  end

  @doc "Is write-behind on? (When off, `enqueue/4` runs the job in the caller.)"
  @spec enabled?() :: boolean()
  def enabled?,
    do: Keyword.get(settings(), :enabled, true) and Process.whereis(@supervisor) != nil

  @doc """
  Queue `fun` (a zero-arity function doing the write) for `character_id`.
  Never waits for the database. Options:

    * `:key` - coalescing key (see the module doc);
    * `:what` - a short description for the logs;
    * `:after` - `fn result -> ... end`, run in the writer once the job is
      written (`:ok`), dropped after its last attempt (`{:error, reason}`), or
      skipped for a later job with the same key (`:superseded`).

  `fun` succeeds by returning anything but `{:error, _}` or `:error`.
  """
  @spec enqueue(integer(), tag(), (-> term()), keyword()) :: :ok
  def enqueue(character_id, tag, fun, opts \\ [])
      when is_integer(character_id) and is_function(fun, 0) do
    job = %{
      tag: tag,
      key: Keyword.get(opts, :key),
      what: Keyword.get(opts, :what, Atom.to_string(tag)),
      fun: fun,
      after: Keyword.get(opts, :after),
      queued_at: System.monotonic_time(:millisecond)
    }

    if enabled?() and not writer?() do
      Tables.insert_job(character_id, job)
      character_id |> ensure_writer() |> send(:poke)
      :ok
    else
      run_inline(character_id, job)
    end
  end

  # Write-behind off (or a job queuing another from inside the writer): run it now.
  defp run_inline(character_id, job) do
    result = Writer.attempt(job)

    case result do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.error(
          "[WriteBehind] #{job.what} for character #{character_id} failed: #{inspect(reason, limit: 8)}"
        )
    end

    if job.after, do: job.after.(result)
    :ok
  end

  @doc """
  Queue `work` as a **confirmed** write: something nobody is told of before it is stored (a quest hand-in, a
  payment). `work` runs on the character's writer, after everything queued before it, in a transaction of its own
  that waits for the disk. `{:ok, result}` commits and hands `result` to `deliver`; `{:error, reason}` or a raise
  rolls back and is tried again like any job.

  `deliver` gets `{:ok, result}` once the write is stored, or `{:error, reason}` after the last attempt (nothing was
  written then), on the writer. (Twice only when the writer ends while it runs.) A database that cannot be reached is waited for. A try whose commit went
  through without its answer coming back is not run again (`BezgelorDb.WriteBehind.Receipts`): `deliver` then gets the
  result of that try.

  The job counts for every tag, so any `flush/2` of the character waits for it. Never waits itself. Only while
  `enabled?/0`: with write-behind off there is no writer to ask.
  """
  @spec confirm(integer(), String.t(), (-> {:ok, term()} | {:error, term()}), ({:ok, term()} | {:error, term()} -> term())) ::
          :ok
  def confirm(character_id, what, work, deliver)
      when is_integer(character_id) and is_function(work, 0) and is_function(deliver, 1) do
    key = {:confirmed, make_ref()}

    # The result is kept beside the queue, not in the writer: a writer that ends right after the commit leaves it for
    # the next one, which finds the receipt.
    fun = fn ->
      with {:ok, result} <- work.() do
        Tables.put_overlay(character_id, key, result)
        :ok
      end
    end

    answer = fn written ->
      deliver.(with :ok <- written, do: Tables.overlay(character_id, key))
      Tables.drop_overlay(character_id, key)
    end

    Tables.insert_job(character_id, %{
      tag: :any,
      key: nil,
      what: what,
      fun: fun,
      after: answer,
      confirm: true,
      queued_at: System.monotonic_time(:millisecond)
    })

    character_id |> ensure_writer() |> send(:poke)
    :ok
  end

  @doc """
  Wait until no job with one of `tags` (`:all` for any) is queued or running for
  `character_id`. Returns at once when there is none (one ETS lookup). From the
  writer itself it returns at once.

  Returns `:ok`, or `{:error, :timeout}` after `timeout` (logged). Called inside
  a database transaction it still waits, but a queued job that needs a row the
  transaction holds cannot finish: flush before opening the transaction
  (`transaction/3`, `after_flush/2`). Inside a transaction opened that way it
  returns at once for those characters.
  """
  @spec flush(integer() | nil, :all | [tag()], timeout() | nil) :: :ok | {:error, :timeout}
  def flush(character_id, tags \\ :all, timeout \\ nil)

  def flush(character_id, tags, timeout) when is_integer(character_id) do
    cond do
      writer?() ->
        :ok

      flushed?(character_id) and in_transaction?() ->
        :ok

      not Tables.pending?(character_id, tags) ->
        :ok

      true ->
        timeout = timeout || settings()[:flush_timeout]
        started = System.monotonic_time(:millisecond)

        if in_transaction?() do
          Logger.warning(
            "[WriteBehind] flush for character #{character_id} (#{inspect(tags)}) inside a transaction; flush before opening it"
          )
        end

        result =
          try do
            GenServer.call(ensure_writer(character_id), {:flush, tags}, timeout)
          catch
            :exit, {:timeout, _} ->
              {:error, :timeout}

            # The writer stopped (idle or shutdown) after running everything; check again.
            :exit, _ ->
              if Tables.pending?(character_id, tags),
                do: flush(character_id, tags, timeout),
                else: :ok
          end

        waited = System.monotonic_time(:millisecond) - started

        :telemetry.execute([:bezgelor_db, :write_behind, :flush], %{duration_ms: waited}, %{
          character_id: character_id
        })

        if result == {:error, :timeout} do
          Logger.error(
            "[WriteBehind] flush for character #{character_id} (#{inspect(tags)}) timed out after #{waited} ms"
          )
        end

        result
    end
  end

  def flush(_character_id, _tags, _timeout), do: :ok

  @doc """
  `flush/3` for a read that becomes a character's state in memory: raises `DBConnection.ConnectionError` when the queued
  writes were not made in time, for the rows are then older than what the player was told, and a later write
  built on them would undo it.
  """
  @spec flush!(integer() | nil, :all | [tag()], timeout() | nil) :: :ok
  def flush!(character_id, tags \\ :all, timeout \\ nil) do
    case flush(character_id, tags, timeout) do
      :ok -> :ok
      {:error, reason} -> raise DBConnection.ConnectionError, "queued writes not made (#{inspect(reason)})"
    end
  end

  @doc "Flush several characters (a trade, a mail between two characters), up to the first that fails."
  @spec flush_many([integer() | nil], :all | [tag()]) :: :ok | {:error, :timeout}
  def flush_many(character_ids, tags \\ :all) do
    character_ids
    |> Enum.uniq()
    |> Enum.reduce_while(:ok, fn id, :ok ->
      case flush(id, tags) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  @doc """
  `BezgelorDb.Repo.transaction/1` for writes that must be confirmed, after
  flushing the characters it touches (so the transaction sees every earlier
  write-behind change and never waits on one while holding its locks).
  `{:error, :timeout}`, with no transaction opened, when the queued writes were
  not made in time.
  """
  @spec transaction([integer() | nil] | integer(), (-> term()), keyword()) ::
          {:ok, term()} | {:error, term()}
  def transaction(character_ids, fun, opts \\ []) do
    after_flush(character_ids, fn -> BezgelorDb.Repo.transaction(fun, opts) end)
  end

  @doc """
  Flush the characters and run `fun`, which opens the transaction itself (a context function with its own).

  The queues are waited for once, before the transaction. A `flush/3` of the same characters inside it returns at
  once: what is queued by then may need a row the transaction holds, and neither would end. Such a write lands after
  the transaction, so the two must not both store whole amounts of the same row: the transaction reads the stored
  rows under their locks, and a queued write stores its change.

  When they are not made in time, `fun` does not run and the result is `{:error, :timeout}`: the stored rows are
  older than what the player was told. The same when the database ends `fun` for its locks (`refuse_locked/1`).
  """
  @spec after_flush([integer() | nil] | integer() | nil, (-> result)) :: result | {:error, :timeout}
        when result: term()
  def after_flush(character_ids, fun) when is_function(fun, 0) do
    ids = character_ids |> List.wrap() |> Enum.filter(&is_integer/1)

    with :ok <- flush_many(ids) do
      before = Process.get(@flushed, [])
      Process.put(@flushed, ids ++ before)

      try do
        refuse_locked(fun)
      after
        Process.put(@flushed, before)
      end
    end
  end

  @lock_errors [:deadlock_detected, :lock_not_available, :serialization_failure]

  @doc """
  Run `fun`, which opens a transaction for a player's request. When PostgreSQL ends it because it and another
  transaction waited for each other, nothing of it is written and the result is `{:error, :timeout}`: the request is
  refused, as one whose queued writes were not made in time. Inside an open transaction the error is the caller's.
  """
  @spec refuse_locked((-> result)) :: result | {:error, :timeout} when result: term()
  def refuse_locked(fun) when is_function(fun, 0) do
    fun.()
  rescue
    error in Postgrex.Error ->
      with false <- BezgelorDb.Repo.transacting?(),
           %{postgres: %{code: code}} when code in @lock_errors <- error do
        Logger.error("[WriteBehind] a request met another's locks, refused: #{Exception.message(error)}")
        {:error, :timeout}
      else
        _ -> reraise(error, __STACKTRACE__)
      end
  end

  @doc "Wait for every character's writer (tests, shutdown)."
  @spec flush_all(timeout()) :: :ok
  def flush_all(timeout \\ 30_000) do
    Tables.characters() |> Enum.each(&flush(&1, :all, timeout))
  end

  @doc "Is a confirmed write (`confirm/4`) of the character still to be written?"
  @spec confirming?(integer()) :: boolean()
  def confirming?(character_id), do: Tables.pending?(character_id, [:confirmed])

  @doc "See that queued jobs of the character have a writer (one whose writers were all lost has none until then)."
  @spec resume(integer()) :: :ok
  def resume(character_id) do
    if Tables.count(character_id) > 0, do: character_id |> ensure_writer() |> send(:poke)
    :ok
  end

  @doc "Jobs queued or running for a character (or for all, with nil)."
  @spec pending(integer() | nil) :: non_neg_integer()
  def pending(character_id \\ nil), do: Tables.count(character_id)

  # -- overlay ------------------------------------------------------------------------

  @doc """
  Record the state the client was told for `{character_id, key}` while its
  write is queued; returns a token for `clear_overlay/3`.
  """
  @spec put_overlay(integer(), term(), term()) :: integer()
  def put_overlay(character_id, key, value), do: Tables.put_overlay(character_id, key, value)

  @doc "The overlay value, or `:error` when nothing is pending."
  @spec overlay(integer(), term()) :: {:ok, term()} | :error
  def overlay(character_id, key), do: Tables.overlay(character_id, key)

  @doc """
  Remove the overlay if it is still the one `token` put (a later change keeps
  its own). Inside a writer's transaction (from a job) it waits for the commit,
  and does nothing if the transaction rolls back: until the write is committed,
  a reader must still see the overlay, not the old row.
  """
  @spec clear_overlay(integer(), term(), integer()) :: :ok
  def clear_overlay(character_id, key, token) do
    case Process.get(@deferred_clears) do
      clears when is_list(clears) ->
        Process.put(@deferred_clears, [{character_id, key, token} | clears])
        :ok

      nil ->
        Tables.clear_overlay(character_id, key, token)
    end
  end

  @doc false
  # The writer, opening a transaction: hold overlay clears until it ends.
  def defer_overlay_clears, do: Process.put(@deferred_clears, [])

  @doc false
  # The writer, after the transaction: apply the held clears if it committed.
  def end_deferred_overlay_clears(committed?) do
    clears = Process.delete(@deferred_clears) || []

    if committed?,
      do: clears |> Enum.reverse() |> Enum.each(fn {c, k, t} -> Tables.clear_overlay(c, k, t) end)

    :ok
  end

  # -- session cache ------------------------------------------------------------------

  @doc """
  A character enters the world: start its session (see "The session cache"),
  owned by `owner` (the connection by default); it ends with the owner.
  """
  @spec open_session(integer(), pid()) :: :ok
  def open_session(character_id, owner \\ self()) when is_integer(character_id),
    do: Tables.open_session(character_id, owner)

  @doc """
  The character leaves the world: its cached state is dropped, if `closer` (the
  calling process) still owns the session.
  """
  @spec close_session(integer() | nil, pid()) :: :ok
  def close_session(character_id, closer \\ self())

  def close_session(character_id, closer) when is_integer(character_id),
    do: Tables.close_session(character_id, closer)

  def close_session(_character_id, _closer), do: :ok

  @doc "Is a session open for the character?"
  @spec session?(integer() | nil) :: boolean()
  def session?(character_id) when is_integer(character_id), do: Tables.session?(character_id)
  def session?(_character_id), do: false

  @doc """
  The cached state of `tag`: `{:hit, value, version}`, `{:miss, version}` or
  `:closed` (see `Tables.session_read/2`). A hit or a miss is counted
  (`[:bezgelor_db, :write_behind, :session]`).
  """
  @spec session_read(integer(), tag()) :: {:hit, term(), integer()} | {:miss, integer()} | :closed
  def session_read(character_id, tag) do
    result = Tables.session_read(character_id, tag)

    case result do
      {:hit, _, _} -> session_event(tag, :hit)
      {:miss, _} -> session_event(tag, :miss)
      :closed -> :ok
    end

    result
  end

  @doc "Cache a value read from the database at `version` (`Tables.session_fill/4`)."
  @spec session_fill(integer(), tag(), integer(), term()) :: :ok | :stale
  def session_fill(character_id, tag, version, value) do
    result = Tables.session_fill(character_id, tag, version, value)
    if result == :stale, do: session_event(tag, :stale)
    result
  end

  @doc "Cache the state a write leaves, if the entry is still at `version` (`Tables.session_put/4`)."
  @spec session_put(integer(), tag(), integer() | nil, term()) :: :ok | :stale
  def session_put(character_id, tag, version, value) do
    result = Tables.session_put(character_id, tag, version, value)
    if result == :stale, do: session_event(tag, :stale)
    result
  end

  @doc """
  A write the session cache did not see: drop the cached state of `tag` (every
  tag with `:all`). Does nothing for a character without a session. Call it
  after the write has committed; `BezgelorDb.Repo.after_transaction/1` runs it so.
  """
  @spec invalidate(integer() | nil, tag() | :all) :: :ok
  def invalidate(character_id, tag \\ :all)

  def invalidate(character_id, tag) when is_integer(character_id),
    do: Tables.invalidate(character_id, tag)

  def invalidate(_character_id, _tag), do: :ok

  defp session_event(tag, result),
    do:
      :telemetry.execute([:bezgelor_db, :write_behind, :session], %{count: 1}, %{
        tag: tag,
        result: result
      })

  # -- helpers ------------------------------------------------------------------------

  @doc "Is the calling process a writer?"
  @spec writer?() :: boolean()
  def writer?, do: Process.get(:bezgelor_write_behind_writer, false)

  defp in_transaction?, do: BezgelorDb.Repo.in_transaction?()

  defp flushed?(character_id), do: character_id in Process.get(@flushed, [])

  defp ensure_writer(character_id) do
    case Registry.lookup(@registry, character_id) do
      [{pid, _}] ->
        pid

      [] ->
        callers = [self() | Process.get(:"$callers", [])]

        case DynamicSupervisor.start_child(
               @supervisor,
               {Writer, character_id: character_id, callers: callers}
             ) do
          {:ok, pid} -> pid
          {:error, {:already_started, pid}} -> pid
        end
    end
  end

  @doc false
  def registry, do: @registry
end
