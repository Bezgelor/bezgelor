defmodule BezgelorWorld.Zone.PendingSaves do
  @moduledoc """
  What a player is told only once it is stored, without the zone waiting for the database: a quest hand-in and the
  payment of Wake Here.

  `start/6` gives the write to the character's writer (`BezgelorDb.WriteBehind.confirm/4`) and goes on with the zone.
  The writer answers with `{:saved, guid, ref, answer}`; `saved/4` then runs `finish`, which changes the player in the
  zone and tells the client.

  In between the player has a **pending save**. The write was worked out from the player as they were when it started,
  so nothing may change their quests, experience, bags or money meanwhile. What would is held (`hold/3`), in the order
  it came, and is done right after the save: a kill counts and pays then, a second hand-in is judged on the quest log
  the first one left, and leaving the zone waits too. Only that player's own things wait.

  Kept in `state.saving`: `%{guid => %{ref, what, since, finish, held}}`.
  """

  alias BezgelorDb.WriteBehind

  require Logger

  @type state :: map()
  @type answer :: {:ok, term()} | {:error, term()}

  # A save that takes longer than this is logged when it is done.
  @slow_ms 1_000

  # How often a save that is still waiting makes sure that a writer is on it.
  @check_ms 5_000

  @doc "Can a write of this character be confirmed by its writer? (Not with write-behind off: the caller writes itself.)"
  @spec available?(term()) :: boolean()
  def available?(character_id), do: is_integer(character_id) and WriteBehind.enabled?()

  @doc "Has the player a save under way?"
  @spec saving?(state(), non_neg_integer()) :: boolean()
  def saving?(state, guid), do: is_map_key(pending(state), guid)

  @doc """
  Save `work` for player `guid` (see `BezgelorDb.WriteBehind.confirm/4`) and call `finish.(state, answer)` with what
  came of it. `work` runs on the character's writer: it must not carry the zone's state along. Its result is
  `{:ok, {result, announce}}`: `announce` is run once the write is stored, `result` goes to `finish`.
  """
  @spec start(state(), non_neg_integer(), integer(), String.t(), (-> term()), (state(),
                                                                               answer() ->
                                                                                 state())) ::
          state()
  def start(state, guid, character_id, what, work, finish) do
    zone = self()
    ref = make_ref()
    metadata = Logger.metadata()

    WriteBehind.confirm(character_id, what, fn -> with_metadata(metadata, work) end, fn
      {:ok, {result, announce}} ->
        announce.()
        send(zone, {:saved, guid, ref, {:ok, result}})

      {:error, reason} ->
        send(zone, {:saved, guid, ref, {:error, reason}})
    end)

    Process.send_after(self(), {:check_save, guid, ref, character_id}, @check_ms)

    save = %{
      ref: ref,
      what: what,
      since: System.monotonic_time(:millisecond),
      finish: finish,
      held: []
    }

    Map.put(state, :saving, Map.put(pending(state), guid, save))
  end

  @doc "Do `fun` (it takes the zone's state and returns it) once the player's save is over."
  @spec hold(state(), non_neg_integer(), (state() -> state())) :: state()
  def hold(state, guid, fun), do: update_in(state.saving[guid].held, &[fun | &1])

  @doc "The writer's answer. One that nobody waits for any more changes nothing."
  @spec saved(state(), non_neg_integer(), reference(), answer()) :: state()
  def saved(state, guid, ref, answer) do
    case pending(state) do
      %{^guid => %{ref: ^ref} = save} ->
        report(save, state)
        state = save.finish.(%{state | saving: Map.delete(state.saving, guid)}, answer)

        # One of them can start a save of its own (a second hand-in): the rest waits for that one.
        save.held
        |> Enum.reverse()
        |> Enum.reduce(state, fn fun, state ->
          if saving?(state, guid), do: hold(state, guid, fun), else: fun.(state)
        end)

      _ ->
        state
    end
  end

  @doc """
  The save is still waiting: a slow database, or the writer is gone and its supervisor gave up on it (more than three
  crashes in five seconds). The next write of the player would start a new one, but theirs are held for this save.

  A write that is no longer queued (the queue's owner ended, and the queue with it) never answers: the save is over, as
  one that could not be made. A real answer is sent before the write leaves the queue, so it is always ahead of this.
  """
  @spec check(state(), non_neg_integer(), reference(), integer()) :: state()
  def check(state, guid, ref, character_id) do
    if match?(%{^guid => %{ref: ^ref}}, pending(state)) do
      if WriteBehind.confirming?(character_id) do
        WriteBehind.resume(character_id)
        Process.send_after(self(), {:check_save, guid, ref, character_id}, @check_ms)
      else
        send(self(), {:saved, guid, ref, {:error, :lost}})
      end
    end

    state
  end

  defp pending(state), do: Map.get(state, :saving, %{})

  # The writer speaks for the zone: its events carry the zone's place.
  defp with_metadata(metadata, fun) do
    own = Logger.metadata()
    Logger.metadata(metadata)

    try do
      fun.()
    after
      Logger.reset_metadata(own)
    end
  end

  defp report(save, state) do
    took = System.monotonic_time(:millisecond) - save.since

    :telemetry.execute(
      [:bezgelor, :zone, :pending_save],
      %{duration_ms: took, held: length(save.held)},
      %{
        what: save.what,
        zone_id: state[:zone_id]
      }
    )

    if took >= @slow_ms,
      do:
        Logger.warning(
          "[Save] #{save.what} took #{took} ms; #{length(save.held)} changes of the player waited for it"
        )
  end
end
