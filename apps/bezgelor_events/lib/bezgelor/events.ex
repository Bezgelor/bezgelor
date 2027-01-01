defmodule Bezgelor.Events do
  @moduledoc """
  The game event stream (master plan foundation F12; design
  `docs/plans/2026-10-11-event-stream.md`, catalogue
  `docs/research/2026-10-11-event-stream.md`).

      Bezgelor.Events.emit(:quest_completed, %{character_id: 42, quest_id: 3480, xp: 152})

  `emit/2` is the one entry point for player and game-system behaviour. It
  never blocks and never raises:

  1. The name is looked up in `Bezgelor.Events.Taxonomy` (an unknown name is
     logged once and dropped).
  2. Missing actor and location attributes are filled from the calling
     process's `Logger.metadata` (`character_id`, `conn_id`; F9's `zone_id`,
     which is the world id, and `instance_id`), so a zone or connection
     process only passes what is specific to the event.
  3. A `:telemetry` event fires under the same name
     (`[:bezgelor, :quest, :completed]`, measurements `count: 1` plus the
     numeric attributes, metadata the attributes plus `zone_id` = world id):
     F9's metrics store, LiveDashboard, `BezgelorWorld.Progress` and the
     abuse detectors subscribe to it. There is no second taxonomy.
  4. By tier:
     - `:event`: a message to the node's `Bezgelor.Events.Buffer`, which
       batch-writes to the sink; past `:max_pending` queued events it is
       dropped and counted (`stats/0`), never queued without bound;
     - `:rollup`: summed into the current minute (`Bezgelor.Events.Rollups`),
       plus a debug row when the character's debug toggle is on;
     - `:debug`: written only while the toggle is on (`Bezgelor.Events.Debug`).

  Chat contents, positions (outside the debug tier) and anything secret never
  go into the stream: metadata only, kept forever.
  """

  alias Bezgelor.Events.{Buffer, Debug, Rollups, Taxonomy}

  require Logger

  @doc """
  Emit an event. `attrs` is a map (or keyword list) of attributes; see
  `Bezgelor.Events.Event` for the keys that become columns. Always `:ok`.
  """
  @spec emit(atom(), map() | keyword()) :: :ok
  def emit(name, attrs \\ %{})

  def emit(name, attrs) when is_atom(name) do
    case Taxonomy.fetch(name) do
      nil ->
        unknown(name)

      entry ->
        attrs = attrs |> Map.new() |> fill()
        defer(fn -> dispatch(entry, attrs) end)
    end

    :ok
  rescue
    # The stream must never take a zone or connection down.
    error ->
      Logger.warning("[Events] emit #{inspect(name)} failed: #{Exception.message(error)}")
      :ok
  end

  def emit(_name, _attrs), do: :ok

  @held :bezgelor_events_held

  @doc """
  Run `fun` and keep back what it announces: the events it emits, and whatever other code hands to `defer/1`.
  Returns `{result, announce}`; call `announce.()` once what `fun` did is certain (its database transaction has
  committed), and drop it otherwise. Nothing is announced when `fun` raises.
  """
  @spec hold((-> result)) :: {result, (-> :ok)} when result: var
  def hold(fun) do
    outer = Process.put(@held, [])

    try do
      result = fun.()
      held = Enum.reverse(Process.get(@held, []))
      {result, fn -> Enum.each(held, &announce/1) end}
    after
      if outer, do: Process.put(@held, outer), else: Process.delete(@held)
    end
  end

  # One that fails does not stop the others.
  defp announce(fun) do
    fun.()
  rescue
    error -> Logger.warning("[Events] a held event failed: #{Exception.message(error)}")
  end

  @doc "Run `fun` now, or, inside `hold/1`, when what is held is announced."
  @spec defer((-> term())) :: :ok
  def defer(fun) do
    case Process.get(@held) do
      nil -> fun.()
      held -> Process.put(@held, [fun | held])
    end

    :ok
  end

  defp dispatch(%{tier: :event} = entry, attrs) do
    telemetry(entry, attrs)
    Buffer.push({:event, System.os_time(:microsecond), entry.name, attrs})
  end

  defp dispatch(%{tier: :rollup} = entry, attrs) do
    telemetry(entry, attrs)
    at = System.os_time(:microsecond)
    Rollups.record(entry, attrs, div(at, 1_000_000))
    if Debug.enabled?(attrs[:character_id]), do: Buffer.push({:debug, at, entry.name, attrs})
    :ok
  end

  defp dispatch(%{tier: :debug} = entry, attrs) do
    if Debug.enabled?(attrs[:character_id]) do
      telemetry(entry, attrs)
      Buffer.push({:debug, System.os_time(:microsecond), entry.name, attrs})
    end

    :ok
  end

  @doc """
  Whether debug recording is on for `character_id` (its own toggle or the
  global one). Callers that would compute something only for the debug tier
  (a position sample) check this first; it is one `:persistent_term` read
  while nothing is toggled.
  """
  @spec debug?(integer() | nil) :: boolean()
  def debug?(character_id), do: Debug.enabled?(character_id)

  @doc """
  Buffer statistics: `pending` (queued, not yet written), `dropped`
  (overflow since start), `written`, `failed` (sink errors, events lost),
  `rollups_written`, `debug_written`.
  """
  @spec stats() :: map()
  def stats, do: Buffer.stats()

  @doc "Write everything buffered now (tests, shutdown). Returns the buffer's stats."
  @spec flush() :: map()
  def flush do
    Rollups.flush(:all)
    Buffer.flush()
  end

  # Actor and location from the emitting process, where the caller left them out.
  @logger_fill [character_id: :character_id, conn_id: :conn_id, zone_id: :world_id, instance_id: :instance_id]

  defp fill(attrs) do
    case Logger.metadata() do
      [] ->
        attrs

      meta ->
        Enum.reduce(@logger_fill, attrs, fn {from, to}, acc ->
          case Keyword.fetch(meta, from) do
            {:ok, v} when not is_nil(v) -> Map.put_new(acc, to, v)
            _ -> acc
          end
        end)
    end
  end

  defp telemetry(entry, attrs) do
    measurements =
      Enum.reduce(attrs, %{count: 1}, fn
        {k, v}, acc when is_number(v) and k not in [:character_id, :account_id, :world_id, :instance_id] ->
          if id_key?(k), do: acc, else: Map.put(acc, k, v)

        _, acc ->
          acc
      end)

    meta =
      case attrs do
        %{world_id: world_id} -> Map.put_new(attrs, :zone_id, world_id)
        _ -> attrs
      end

    :telemetry.execute(entry.telemetry, measurements, meta)
  end

  defp id_key?(k), do: k |> Atom.to_string() |> String.ends_with?("_id")

  defp unknown(name) do
    key = {__MODULE__, :unknown, name}

    unless :persistent_term.get(key, false) do
      :persistent_term.put(key, true)
      Logger.warning("[Events] unknown event #{inspect(name)} dropped (add it to Bezgelor.Events.Taxonomy)")
    end
  end
end
