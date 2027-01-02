defmodule BezgelorWorld.Zone.Stored do
  @moduledoc """
  What the database holds of a character.

  With a database that is away or has no free connection `read/3` answers `{:error, :unavailable}`. The caller must not
  take that for "nothing there": what was not read is not written, and nothing is decided from it. What a zone only has
  to save it leaves to the character's writer (`write/4`), which waits for the database in its place.

  After a read that could not reach the database none is made for `retry_ms/0`. An error of another kind belongs to the
  one read and stops no other.

  A player's arrival does not wait for that pause: their connection asks the database first (`arrive/2`), in its own
  process, and does not go to the zone while there is no answer.
  """

  alias BezgelorDb.WriteBehind

  require Logger

  # Designed: how long a zone makes no read after one that could not reach the database.
  @retry_ms 10_000
  # Designed: how long an arrival goes on asking a database that does not answer, and the pause between two tries.
  @ask_for_ms 8_000
  @ask_again_ms 1_000
  # Designed: an answer that took longer counts as none (`:database_slow_ms`): an arrival asks more than once.
  @slow_ms 250
  # Designed: how long each try of an arrival waits for what is still being written of its character.
  @flush_ms 5_000
  @failed_at {__MODULE__, :failed_at}

  @doc "How long each try of an arrival waits for its character's queued writes (ms)."
  @spec flush_ms() :: pos_integer()
  def flush_ms, do: @flush_ms

  @doc """
  `read`'s result, or `{:error, :unavailable}`. `what` names it in the log. With `pause: false` the read is made
  whatever the last one did.
  """
  @spec read(String.t(), integer() | nil, (-> result), keyword()) :: {:ok, result} | {:error, :unavailable}
        when result: var
  def read(what, character_id, read, opts \\ []) do
    failed_at = Process.get(@failed_at)

    if Keyword.get(opts, :pause, true) and is_integer(failed_at) and now() - failed_at < retry_ms(),
      do: {:error, :unavailable},
      else: try_read(what, character_id, read)
  end

  @doc "How long no read is made after one that could not reach the database (ms)."
  @spec retry_ms() :: non_neg_integer()
  def retry_ms, do: Application.get_env(:bezgelor_world, :database_retry_ms, @retry_ms)

  @doc """
  Writes behind (`BezgelorDb.WriteBehind`) what a zone must neither wait for nor lose with a database that is away. Once
  `write` is saved `told` gets its result; both run in the character's writer. A `write` that returned an error is tried
  again and then dropped, by the writer's rules, and `told` hears nothing of it. Since a `write` can run more than once,
  it only writes: what others are to know of it belongs in `told`.
  """
  @spec write(String.t(), integer(), (-> result), (result -> term())) :: :ok when result: var
  def write(what, character_id, write, told \\ fn _result -> :ok end) do
    # The job and its `:after` run in the same process; a batch can hold several.
    key = {__MODULE__, make_ref()}

    job = fn ->
      result = write.()
      Process.put(key, result)
      result
    end

    done = fn outcome ->
      result = Process.delete(key)
      if outcome == :ok, do: told.(result)
    end

    WriteBehind.enqueue(character_id, :character, job, what: what, after: done)
  end

  @doc """
  `enter`'s result, for the connection of a player who arrives. The database is asked first, each second for some 8 s
  until it answers without delay, and an entry for which something could still not be read is made once more, so that a
  short outage turns nobody away. `{:error, :unavailable}` when the database does not answer. Not for a zone's process:
  it waits.
  """
  @spec arrive((-> result), (-> boolean())) :: result | {:error, :unavailable} when result: var
  def arrive(enter, ask \\ &answers?/0) do
    until = now() + Application.get_env(:bezgelor_world, :database_ask_for_ms, @ask_for_ms)

    with true <- answering?(ask, until),
         {:error, reason} when reason in [:unavailable, :progress_unread] <- enter.(),
         true <- answering?(ask, until) do
      enter.()
    else
      false -> {:error, :unavailable}
      result -> result
    end
  end

  defp answering?(ask, until) do
    cond do
      ask.() ->
        true

      now() + @ask_again_ms < until ->
        Process.sleep(@ask_again_ms)
        answering?(ask, until)

      true ->
        false
    end
  end

  @doc "What an arrival reads for each try: `value`'s result when it is a function."
  @spec fresh((-> result) | result) :: result when result: var
  def fresh(value) when is_function(value, 0), do: value.()
  def fresh(value), do: value

  @doc "Whether the database answers the calling process, and within #{@slow_ms} ms (a slower answer is logged)."
  @spec answers?() :: boolean()
  def answers? do
    asked = now()
    # The query keeps its own time limit: one that runs out costs the pool a connection.
    match?({:ok, _}, BezgelorDb.Repo.query("SELECT 1", [], log: false)) and in_time?(now() - asked)
  rescue
    _ -> false
  catch
    :exit, _ -> false
  end

  defp in_time?(ms) do
    in_time? = ms <= Application.get_env(:bezgelor_world, :database_slow_ms, @slow_ms)
    unless in_time?, do: Logger.warning("[Stored] the database took #{ms} ms to answer an arrival, which counts as no answer")
    in_time?
  end

  defp try_read(what, character_id, read) do
    {:ok, read.()}
  rescue
    error ->
      if error.__struct__ in [DBConnection.ConnectionError, Postgrex.Error], do: Process.put(@failed_at, now())
      failed(what, character_id, Exception.message(error))
  catch
    # The pool's process died under the read.
    :exit, reason ->
      Process.put(@failed_at, now())
      failed(what, character_id, inspect(reason, limit: 8))
  end

  defp failed(what, character_id, reason) do
    Logger.error("[Stored] #{what} of character #{inspect(character_id)} not read: #{reason}", character_id: character_id)
    {:error, :unavailable}
  end

  defp now, do: System.monotonic_time(:millisecond)
end
