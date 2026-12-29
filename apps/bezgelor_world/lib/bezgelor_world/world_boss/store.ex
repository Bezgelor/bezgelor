defmodule BezgelorWorld.WorldBoss.Store do
  @moduledoc """
  Where a world boss's schedule is kept (`BezgelorWorld.Scripts.WorldBoss`), so that a restart of the server
  keeps the arrival it was waiting for and the week of a boss who is up.

  The implementation is `Application.get_env(:bezgelor_world, :world_boss_store)`, default
  `BezgelorWorld.WorldBoss.DbStore`. Tests use `BezgelorWorld.WorldBoss.MemoryStore`.
  """

  @typedoc "`arrives_at`: the next arrival (or the last one, while the boss is up); `leaves_at`: the end of his week, nil while he is away."
  @type schedule :: %{arrives_at: DateTime.t(), leaves_at: DateTime.t() | nil}

  @doc "The saved schedule, `{:ok, nil}` when there is none yet, `:error` when it could not be read."
  @callback load(world_id :: integer(), boss :: String.t()) :: {:ok, schedule() | nil} | :error
  @callback save(world_id :: integer(), boss :: String.t(), schedule()) :: :ok

  @doc "The configured implementation."
  @spec impl() :: module()
  def impl, do: Application.get_env(:bezgelor_world, :world_boss_store, BezgelorWorld.WorldBoss.DbStore)
end

defmodule BezgelorWorld.WorldBoss.DbStore do
  @moduledoc """
  `BezgelorWorld.WorldBoss.Store` on the database (`BezgelorDb.WorldBosses`). A write goes behind the zone
  (`BezgelorDb.WriteBehind`: in order, retried, finished before a clean stop), in a queue of its world's own:
  the queue's id is the negative world id, which no character has.
  """
  @behaviour BezgelorWorld.WorldBoss.Store

  alias BezgelorDb.{WorldBosses, WriteBehind}

  require Logger

  @impl true
  def load(world_id, boss) do
    with :ok <- WriteBehind.flush(-world_id) do
      case WorldBosses.get_schedule(world_id, boss) do
        nil -> {:ok, nil}
        row -> {:ok, Map.take(row, [:arrives_at, :leaves_at])}
      end
    else
      {:error, reason} -> unread(boss, inspect(reason))
    end
  rescue
    error -> unread(boss, Exception.message(error))
  catch
    :exit, reason -> unread(boss, inspect(reason, limit: 5))
  end

  @impl true
  def save(world_id, boss, %{arrives_at: arrives_at, leaves_at: leaves_at}) do
    WriteBehind.enqueue(
      -world_id,
      :world_boss,
      fn -> WorldBosses.put_schedule(world_id, boss, arrives_at, leaves_at) end,
      key: {:world_boss, boss},
      what: "the schedule of world boss #{boss}"
    )
  end

  defp unread(boss, reason) do
    Logger.error("[Script] the schedule of world boss #{boss} could not be read: #{reason}")
    :error
  end
end

defmodule BezgelorWorld.WorldBoss.MemoryStore do
  @moduledoc "In-memory `BezgelorWorld.WorldBoss.Store`, for tests: it outlives a zone, as the database does."
  @behaviour BezgelorWorld.WorldBoss.Store

  @impl true
  def load(world_id, boss), do: {:ok, :persistent_term.get({__MODULE__, world_id, boss}, nil)}

  @impl true
  def save(world_id, boss, schedule), do: :persistent_term.put({__MODULE__, world_id, boss}, schedule)
end
