defmodule BezgelorDb.WriteBehind.Writer do
  @moduledoc """
  One character's writer (`BezgelorDb.WriteBehind`): runs the character's
  queued jobs in order, a batch at a time, retrying a failed one with backoff.

  A **batch** is the queued jobs from the first one on, up to `batch_max_jobs`
  (50) or `batch_max_ms` (250 ms) of work, run in one `Repo.transaction`, so
  the disk is flushed once for all of them. Currency and inventory each get
  separate batches so a writer releases those row locks before starting a
  different kind of write. The jobs' own transactions join the batch.
  When a job in the batch fails (`{:error, _}`, `:error`, a raise, an
  exit, or a `Repo.rollback` of its own), the batch is rolled back and its
  jobs run again one at a time, each in a transaction of its own, the failed
  one with the retries of `BezgelorDb.WriteBehind`: one bad write never holds
  up or drops the others. A job's `:after` callback, its removal from the
  queue, the `:written` telemetry and the replies to `flush/3` all come after
  the commit, never inside the transaction. Every transaction starts with
  `SET LOCAL synchronous_commit TO OFF` unless `async_commit` is false.

  A write that fails because **the database cannot be reached** (no connection
  free in the pool, the connection lost, PostgreSQL shutting down or starting)
  is not at fault: it is not counted towards `max_attempts` and is never
  dropped for it. It waits, with the same backoff up to `max_backoff_ms`, and
  runs again for as long as it takes; the jobs behind it wait with it, in order.
  A writer told to stop meanwhile goes on for `stop_ms`, then logs how many
  writes are left.

  The jobs are in `BezgelorDb.WriteBehind.Tables`, not in this process, so
  nothing is lost when a writer stops or crashes. A writer with nothing to do
  for `idle_ms` stops: it registers as draining, unregisters its name, runs
  whatever was queued in between and exits. A writer started for the same
  character meanwhile waits for it to exit before running anything, so a
  character's jobs never run out of order.

  Every transaction ends with a **receipt** (`BezgelorDb.WriteBehind.Receipts`): the number of the
  last job it wrote. A transaction that looks failed may have been committed (the connection was
  lost before the answer came, or the writer ended before it took the job off the queue), so before
  a job is tried again, and before the first job of a new writer, the receipt is read: a job it
  covers is done, and is not written a second time.

  A **confirmed** job (`BezgelorDb.WriteBehind.confirm/4`: a quest hand-in, a payment) has a
  transaction of its own, which commits only once it is on the disk.
  """

  use GenServer, restart: :transient, shutdown: 30_000

  alias BezgelorDb.Repo
  alias BezgelorDb.WriteBehind
  alias BezgelorDb.WriteBehind.{Receipts, Tables}

  require Logger

  # How far a batch got: `{seq of the last job it reached, jobs reached}`.
  @reached :bezgelor_write_behind_reached

  def start_link(opts) do
    character_id = Keyword.fetch!(opts, :character_id)

    GenServer.start_link(__MODULE__, opts,
      name: {:via, Registry, {WriteBehind.registry(), character_id}}
    )
  end

  @doc "How long a writer may take, once told to stop, to write what is queued (ms)."
  @spec shutdown_ms() :: non_neg_integer()
  def shutdown_ms, do: child_spec(character_id: 0).shutdown

  @impl true
  def init(opts) do
    character_id = Keyword.fetch!(opts, :character_id)
    Process.flag(:trap_exit, true)
    Process.put(:bezgelor_write_behind_writer, true)
    # Database ownership in tests (the sandbox follows $callers).
    Process.put(:"$callers", Keyword.get(opts, :callers, []))
    Logger.metadata(character_id: character_id, service: :write_behind)

    blocked =
      case Registry.lookup(WriteBehind.registry(), {:draining, character_id}) do
        [{pid, _}] when pid != self() -> Process.monitor(pid)
        _ -> nil
      end

    s = WriteBehind.settings()

    state = %{
      character_id: character_id,
      waiters: [],
      attempts: 0,
      # Tries in a row that could not reach the database (not counted as attempts).
      outage: 0,
      backoff: false,
      # After a failed batch: one job at a time up to (and with) this seq.
      single_until: nil,
      # Read the receipt before the next job: an earlier try may have been committed. Until a job turns out
      # not to be covered: then none behind it is.
      check_receipt: true,
      blocked: blocked,
      settings: s
    }

    send(self(), :poke)
    {:ok, state}
  end

  @impl true
  def handle_info(:poke, state), do: run(state)

  def handle_info(:retry, state), do: run(%{state | backoff: false})

  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{blocked: ref} = state),
    do: run(%{state | blocked: nil})

  def handle_info(:timeout, state) do
    if Tables.count(state.character_id) == 0 and state.waiters == [] and state.blocked == nil,
      do: drain_and_stop(state),
      else: run(state)
  end

  def handle_info(_msg, state), do: idle(state)

  @impl true
  def handle_call({:flush, tags}, from, state) do
    if Tables.pending?(state.character_id, tags) do
      run(%{state | waiters: [{from, tags} | state.waiters]})
    else
      {:reply, :ok, state, idle_ms(state)}
    end
  end

  @impl true
  def terminate(_reason, state) do
    # Shutdown: write what is queued before the Repo goes. With the database out of reach that ends
    # at `stop_ms`, ahead of the child's shutdown, which would kill the writer without a word.
    if state.blocked == nil, do: run_all(state, now() + state.settings[:stop_ms])
    :ok
  end

  # -- running ----------------------------------------------------------------------

  # Run the next batch, then come back through the mailbox (new jobs, flushes) for the rest.
  defp run(%{blocked: ref} = state) when ref != nil, do: {:noreply, state}
  defp run(%{backoff: true} = state), do: {:noreply, state}

  defp run(state) do
    case Tables.first_job(state.character_id) do
      nil ->
        state |> reply_waiters() |> idle()

      {seq, job} ->
        state = next(state, seq, job) |> reply_waiters()
        unless state.backoff, do: send(self(), :poke)
        {:noreply, state}
    end
  end

  defp idle(state), do: {:noreply, state, idle_ms(state)}
  defp idle_ms(state), do: state.settings[:idle_ms]

  # One job at a time up to the job a failed batch reached; a batch otherwise.
  defp next(%{single_until: until} = state, seq, job) when is_integer(until) and seq <= until,
    do: step(state, seq, job)

  # A confirmed job is alone in its transaction.
  defp next(state, seq, %{confirm: true} = job), do: step(%{state | single_until: nil}, seq, job)

  # Jobs an earlier try may have written are looked at one by one.
  defp next(%{check_receipt: true} = state, seq, job) do
    case written?(state, seq) do
      {:ok, false} -> batch(%{state | single_until: nil, check_receipt: false}, seq, job)
      _ -> step(%{state | single_until: seq}, seq, job)
    end
  end

  defp next(state, seq, job), do: batch(%{state | single_until: nil}, seq, job)

  # -- batches ----------------------------------------------------------------------

  defp batch(state, seq, job) do
    started = now()
    Process.put(@reached, {seq, 1})

    outcome =
      transaction(state, fn ->
        done = collect(state, {seq, job}, [], 1, started)
        Receipts.write(state.character_id, done |> hd() |> elem(0))
        Enum.reverse(done)
      end)

    {reached, n} = Process.delete(@reached)

    case outcome do
      {:ok, done} ->
        finish(state, done)

      {:error, reason} ->
        Logger.warning(
          "[WriteBehind] a batch of #{n} writes for character #{state.character_id} failed, " <>
            "running them one at a time: #{inspect(reason, limit: 8)}"
        )

        %{state | single_until: reached, check_receipt: true}
    end
  end

  # Inside the batch's transaction: run the jobs from `{seq, job}` on, up to the cap.
  defp collect(state, {seq, job}, done, n, started) do
    cid = state.character_id
    Process.put(@reached, {seq, n})

    entry =
      if Tables.superseded?(cid, seq, job.key) do
        {seq, job, :superseded, 0}
      else
        t0 = now()

        # Each job in a nested transaction: a job that rolled back one of its own
        # comes back as an error here, before another query runs on the
        # connection (DBConnection disconnects on a query in a rolled-back transaction).
        case Repo.transaction(fn -> ok_or_rollback(attempt(job, &reason_of/1)) end) do
          {:ok, :ok} -> {seq, job, :ok, now() - t0}
          {:error, reason} -> Repo.rollback({job.what, reason})
        end
      end

    done = [entry | done]

    if n >= state.settings[:batch_max_jobs] or now() - started >= state.settings[:batch_max_ms] do
      done
    else
      with {_, next_job} = next <- Tables.next_job(cid, seq),
           false <- Map.get(next_job, :confirm, false),
           true <- lock_group(job.tag) == lock_group(next_job.tag) do
        collect(state, next, done, n + 1, started)
      else
        _ -> done
      end
    end
  end

  # Foreground writes can hold the character row before acquiring wallet and
  # inventory locks. Do not carry either lock into a job that could wait on
  # the character (including a foreign-key check) or take the other lock.
  defp lock_group(:currency), do: :currency
  defp lock_group(:inventory), do: :inventory
  # Takes the character's row, then the slots, as a craft does.
  defp lock_group(:satchel), do: :satchel
  # Takes the character's row, then the account's wallet.
  defp lock_group(:rewards), do: :rewards
  defp lock_group(_tag), do: :other

  # After the commit: take the jobs off the queue, run their callbacks, report them.
  defp finish(state, done) do
    cid = state.character_id
    committed = now()
    size = length(done)

    Enum.each(done, fn
      {seq, job, :superseded, _took} ->
        Tables.delete_job(cid, seq)
        call_after(job, :superseded)

      {seq, job, :ok, took} ->
        Tables.delete_job(cid, seq)
        call_after(job, :ok)
        written(job, cid, took, committed, size)
    end)

    %{state | attempts: 0, outage: 0}
  end

  defp written(job, cid, took, committed, size) do
    :telemetry.execute(
      [:bezgelor_db, :write_behind, :written],
      %{duration_ms: took, lag_ms: committed - job.queued_at},
      %{tag: job.tag, character_id: cid, what: job.what, batch_size: size}
    )
  end

  # -- one job at a time --------------------------------------------------------------

  # One job: skip it if superseded, else attempt it in a transaction of its own;
  # retry or drop it on failure.
  defp step(state, seq, job) do
    cid = state.character_id

    if Tables.superseded?(cid, seq, job.key) do
      Tables.delete_job(cid, seq)
      call_after(job, :superseded)
      state
    else
      started = now()

      result =
        transaction(
          state,
          fn ->
            if state.check_receipt and Receipts.written?(cid, seq) do
              Logger.warning("[WriteBehind] #{job.what} for character #{cid} was written by an earlier try")
              :before
            else
              # Nested, as in a batch: a job that rolled back a transaction of its own must not meet the
              # receipt's query.
              case Repo.transaction(fn -> ok_or_rollback(attempt(job, &reason_of/1)) end) do
                {:ok, :ok} -> Receipts.write(cid, seq)
                {:error, reason} -> Repo.rollback(reason)
              end

              :now
            end
          end,
          Map.get(job, :confirm, false)
        )

      case result do
        {:ok, written} ->
          took = now() - started
          done(job, cid, seq, :ok)
          written(job, cid, took, now(), 1)
          %{state | attempts: 0, outage: 0, check_receipt: written == :before}

        {:error, reason} ->
          failed(state, seq, job, reason)
      end
    end
  end

  # The last job of a transaction that is over. A confirmed job's answer goes out before the job leaves the queue:
  # someone waits for it, and a writer that ends in between gives it again.
  defp done(%{confirm: true} = job, cid, seq, result) do
    call_after(job, result)
    Tables.delete_job(cid, seq)
  end

  defp done(job, cid, seq, result) do
    Tables.delete_job(cid, seq)
    call_after(job, result)
  end

  # The first wait is logged, then one in this many: every character's writer says the same thing.
  @outage_log_every 12

  # The database could not be reached: the write waits for it and stays in the queue.
  defp failed(state, _seq, job, {:database_unreachable, message}) do
    cid = state.character_id
    outage = state.outage + 1
    delay = backoff_ms(state, outage)

    if outage == 1 or rem(outage, @outage_log_every) == 0 do
      Logger.warning(
        "[WriteBehind] the database cannot be reached: #{job.what} for character #{cid} and the writes " <>
          "behind it wait (try #{outage}, the next in #{delay} ms): #{message}"
      )
    end

    :telemetry.execute([:bezgelor_db, :write_behind, :retried], %{count: 1}, %{
      tag: job.tag,
      character_id: cid,
      what: job.what,
      reason: :database_unreachable
    })

    Process.send_after(self(), :retry, delay)
    %{state | outage: outage, backoff: true, check_receipt: true}
  end

  defp failed(state, seq, job, reason) do
    cid = state.character_id
    attempts = state.attempts + 1
    max = state.settings[:max_attempts]

    if attempts >= max do
      Logger.error(
        "[WriteBehind] #{job.what} for character #{cid} dropped after #{attempts} attempts: #{inspect(reason, limit: 8)}"
      )

      done(job, cid, seq, {:error, reason})

      :telemetry.execute([:bezgelor_db, :write_behind, :dropped], %{count: 1}, %{
        tag: job.tag,
        character_id: cid,
        what: job.what,
        reason: reason
      })

      %{state | attempts: 0, outage: 0, check_receipt: true}
    else
      delay = backoff_ms(state, attempts)

      Logger.warning(
        "[WriteBehind] #{job.what} for character #{cid} failed (attempt #{attempts}/#{max}), retrying in #{delay} ms: #{inspect(reason, limit: 8)}"
      )

      :telemetry.execute([:bezgelor_db, :write_behind, :retried], %{count: 1}, %{
        tag: job.tag,
        character_id: cid,
        what: job.what
      })

      Process.send_after(self(), :retry, delay)
      %{state | attempts: attempts, outage: 0, backoff: true, check_receipt: true}
    end
  end

  # The wait before try `n + 1`: `base_backoff_ms` doubling, up to `max_backoff_ms`
  # (the exponent is capped: an outage can last thousands of tries).
  defp backoff_ms(state, n) do
    min(
      state.settings[:base_backoff_ms] * Integer.pow(2, min(n - 1, 16)),
      state.settings[:max_backoff_ms]
    )
  end

  # What a raised error becomes as a failure's reason: `{:database_unreachable, message}` when it says the
  # database could not be reached, its message otherwise. No connection free in the pool and a lost
  # connection are DBConnection.ConnectionError; PostgreSQL going down or coming up answers with the codes below.
  # A query a job makes after a transaction of its own rolled back is a ConnectionError too, but the job's own
  # failure: it would come back at every try, so it is one of the job's attempts.
  @going_or_coming [:admin_shutdown, :crash_shutdown, :cannot_connect_now]
  @rolled_back "transaction rolling back"

  defp reason_of(%DBConnection.ConnectionError{message: @rolled_back}), do: @rolled_back

  defp reason_of(%DBConnection.ConnectionError{} = error),
    do: {:database_unreachable, Exception.message(error)}

  defp reason_of(%Postgrex.Error{postgres: %{code: code}} = error) when code in @going_or_coming,
    do: {:database_unreachable, Exception.message(error)}

  defp reason_of(error), do: Exception.message(error)

  # -- transactions -------------------------------------------------------------------

  # `Repo.transaction/1` with asynchronous commit (unless `async_commit: false`).
  # Overlay clears asked for inside it (`WriteBehind.clear_overlay/3` from a job)
  # wait for the commit, and are forgotten on a rollback (the job runs again).
  # Never raises: `{:ok, value}` or `{:error, reason}`; `{:error, :rollback}` when
  # a job rolled back a transaction of its own and returned as if it had not.
  # `on_disk?`: the commit waits for the disk (a confirmed job).
  defp transaction(state, fun, on_disk? \\ false) do
    WriteBehind.defer_overlay_clears()

    result =
      try do
        Repo.transaction(fn ->
          if state.settings[:async_commit] and not on_disk?,
            do: Repo.query!("SET LOCAL synchronous_commit TO OFF")

          fun.()
        end)
      rescue
        error -> {:error, reason_of(error)}
      catch
        :exit, reason -> {:error, {:exit, reason}}
        :throw, value -> {:error, {:throw, value}}
      end

    WriteBehind.end_deferred_overlay_clears(match?({:ok, _}, result))
    result
  end

  # A read of its own: with the database out of reach the job's own try says so.
  defp written?(state, seq) do
    {:ok, Receipts.written?(state.character_id, seq)}
  rescue
    _ -> :error
  catch
    :exit, _ -> :error
  end

  defp ok_or_rollback(:ok), do: :ok
  defp ok_or_rollback({:error, reason}), do: Repo.rollback(reason)

  @doc false
  # Run a job's function: `:ok` or `{:error, reason}`. A raised error's reason is its
  # message; the writer passes `raised` to tell an unreachable database apart.
  def attempt(job, raised \\ &Exception.message/1) do
    case job.fun.() do
      {:error, reason} -> {:error, reason}
      :error -> {:error, :error}
      _ -> :ok
    end
  rescue
    error -> {:error, raised.(error)}
  catch
    :exit, reason -> {:error, {:exit, reason}}
    :throw, value -> {:error, {:throw, value}}
  end

  defp call_after(%{after: nil}, _result), do: :ok

  defp call_after(%{after: fun}, result) do
    fun.(result)
  rescue
    error -> Logger.warning("[WriteBehind] after-callback failed: #{Exception.message(error)}")
  end

  defp reply_waiters(%{waiters: []} = state), do: state

  defp reply_waiters(state) do
    {done, waiting} =
      Enum.split_with(state.waiters, fn {_from, tags} ->
        not Tables.pending?(state.character_id, tags)
      end)

    Enum.each(done, fn {from, _} -> GenServer.reply(from, :ok) end)
    %{state | waiters: waiting}
  end

  # Every queued job now, without backoff (shutdown, the last run before an idle stop). While the
  # database cannot be reached it goes on until `deadline`, if there is one.
  defp run_all(state, deadline \\ nil) do
    case Tables.first_job(state.character_id) do
      nil ->
        reply_waiters(state)

      {seq, job} ->
        state = next(state, seq, job)

        cond do
          not state.backoff ->
            run_all(state, deadline)

          state.outage > 0 and deadline != nil and now() >= deadline ->
            Logger.error(
              "[WriteBehind] #{Tables.count(state.character_id)} writes for character " <>
                "#{state.character_id} are not written: the writer stops while the database cannot be reached"
            )

            state

          true ->
            tries = max(state.attempts, state.outage)
            Process.sleep(min(state.settings[:base_backoff_ms] * tries, 1_000))
            run_all(%{state | backoff: false}, deadline)
        end
    end
  end

  # Idle: hand the name over (a new writer waits for this one), then run whatever
  # was queued while the name was still ours, and stop.
  defp drain_and_stop(state) do
    registry = WriteBehind.registry()
    Registry.register(registry, {:draining, state.character_id}, nil)
    Registry.unregister(registry, state.character_id)
    state = run_all(state)
    {:stop, :normal, %{state | blocked: :stopped}}
  end

  defp now, do: System.monotonic_time(:millisecond)
end
