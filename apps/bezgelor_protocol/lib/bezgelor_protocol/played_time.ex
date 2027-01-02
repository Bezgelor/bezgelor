defmodule BezgelorProtocol.PlayedTime do
  @moduledoc """
  A character's time played (`/played`). The totals are kept with the character
  (`time_played_total`, `time_played_level`, in seconds). The connection holds
  `session_data[:played_counted_at]`, the monotonic second up to which its time is
  in the totals: the elapsed time is added every `@interval_ms`, at logout and
  when the connection ends (also on a loading screen), so a lost server loses at
  most that interval. A new level starts the level's counter again in the same
  update that stores the level (`BezgelorDb.Characters.set_experience/4`).
  """

  alias BezgelorDb.{Characters, WriteBehind}

  require Logger

  @interval_ms 300_000

  @doc "Start counting at world entry. A session already counting is left as it is."
  @spec start(map()) :: map()
  def start(%{played_counted_at: at} = session) when is_integer(at), do: session

  def start(session) do
    token = make_ref()
    Process.send_after(self(), {:save_played, token}, @interval_ms)
    Map.merge(session, %{played_counted_at: now(), played_token: token})
  end

  @doc "The periodic save; a token of an earlier session ends its chain."
  @spec tick(map(), reference()) :: map()
  def tick(%{played_token: token} = session, token) do
    Process.send_after(self(), {:save_played, token}, @interval_ms)
    save(session)
  end

  def tick(session, _token), do: session

  @doc "Add the time not yet counted to the character's totals."
  @spec save(map()) :: map()
  def save(%{played_counted_at: at, character: %{id: id}} = session) when is_integer(at) do
    now = now()
    if add(id, now - at), do: %{session | played_counted_at: now}, else: session
  end

  def save(session), do: session

  # A database that does not answer ends no connection, nor the rest of what one does as it closes: the time stays
  # uncounted and goes into the next save, at the end into the character's queue (`stop/1`).
  defp add(id, seconds) do
    Characters.add_played(id, seconds) == :ok
  rescue
    error -> not_added(id, seconds, Exception.message(error))
  catch
    :exit, reason -> not_added(id, seconds, inspect(reason, limit: 8))
  end

  defp not_added(id, seconds, reason) do
    Logger.warning("[Played] #{seconds} s of character #{id} not added: #{reason}", character_id: id)
    false
  end

  @doc """
  The character left the world: save and stop counting. What a database that is away did not take is queued, and with
  `queued?` all of it.
  """
  @spec stop(map(), boolean()) :: map()
  def stop(session, queued? \\ false) do
    session = if queued?, do: session, else: save(session)

    with %{played_counted_at: at, character: %{id: id}} when is_integer(at) <- session,
         left when left > 0 <- now() - at,
         do: queue(id, left)

    Map.drop(session, [:played_counted_at, :played_token])
  end

  defp queue(id, seconds),
    do: WriteBehind.enqueue(id, :character, fn -> Characters.add_played(id, seconds) end, what: "time played")

  @doc "Seconds played and not yet in the totals."
  @spec pending(map()) :: non_neg_integer()
  def pending(%{played_counted_at: at}) when is_integer(at), do: max(now() - at, 0)
  def pending(_session), do: 0

  @doc "Seconds since the character entered the world."
  @spec session_seconds(map()) :: non_neg_integer()
  def session_seconds(%{world_entered_at: at}) when is_integer(at), do: max(now() - at, 0)
  def session_seconds(_session), do: 0

  defp now, do: System.monotonic_time(:second)
end
