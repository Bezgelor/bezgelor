defmodule BezgelorWorld.Marketplace.PriceMemory do
  @moduledoc """
  A short memory of a commodity's price book answer (commodity info), held per
  item for five seconds on the monotonic clock. The client asks for every item
  its exchange lists at once and asks again at every tab, so a repeated request
  for the same item should not run the query again.

  An order change of an item raises that item's version and forgets its answer
  before the reply is sent: an order placed (fills included) or refused, a
  cancel, a staff cancel and a sweep's expiry. An order whose time ends between
  two sweeps can still show for the five seconds. A reader takes the version first and
  stores its answer under it, so a read that began before a change cannot make
  its old answer current. Only commodity items are remembered by the caller;
  the table is public and read-concurrent. Without the table (a test without
  the application) every read misses and every write is ignored.
  """

  @table __MODULE__
  @ttl_ms 5_000

  @doc "Create the table (once, at application start)."
  @spec init() :: :ok
  def init do
    if :ets.whereis(@table) == :undefined,
      do: :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])

    :ok
  end

  @doc "The item's current version (0 when none is held, or without the table)."
  @spec version(integer()) :: non_neg_integer()
  def version(item_id) do
    case :ets.lookup(@table, {:version, item_id}) do
      [{_, v}] -> v
      [] -> 0
    end
  rescue
    ArgumentError -> 0
  end

  @doc "The item's remembered answer at `now`, or `:miss` when absent or expired."
  @spec get(integer(), integer()) :: {:ok, term()} | :miss
  def get(item_id, now \\ System.monotonic_time(:millisecond)) do
    v = version(item_id)

    case lookup_answer(item_id) do
      {^v, value, expires_at} when expires_at > now -> {:ok, value}
      _ -> :miss
    end
  end

  @doc """
  Remember `value` for `item_id` under `version` (taken before the read began),
  for five seconds from `now`. Ignored when the item's version has moved on or
  the table is absent.
  """
  @spec put(integer(), non_neg_integer(), term(), integer()) :: :ok
  def put(item_id, version, value, now \\ System.monotonic_time(:millisecond)) do
    if version(item_id) == version do
      :ets.insert(@table, {{:answer, item_id}, version, value, now + @ttl_ms})
    end

    :ok
  rescue
    ArgumentError -> :ok
  end

  @doc "Forget an item's answer and raise its version (an order of the item changed)."
  @spec forget(integer()) :: :ok
  def forget(item_id) do
    :ets.update_counter(@table, {:version, item_id}, {2, 1}, {{:version, item_id}, 0})
    :ets.delete(@table, {:answer, item_id})
    :ok
  rescue
    ArgumentError -> :ok
  end

  @doc "Read `fun` for `item_id`, remembering a successful answer for five seconds at `now`."
  @spec fetch(integer(), integer(), (-> term())) :: term()
  def fetch(item_id, now, fun) do
    case get(item_id, now) do
      {:ok, value} ->
        value

      :miss ->
        version = version(item_id)
        value = fun.()
        put(item_id, version, value, now)
        value
    end
  end

  @doc "Forget every remembered answer (tests)."
  @spec clear() :: :ok
  def clear do
    :ets.delete_all_objects(@table)
    :ok
  rescue
    ArgumentError -> :ok
  end

  defp lookup_answer(item_id) do
    case :ets.lookup(@table, {:answer, item_id}) do
      [{_, version, value, expires_at}] -> {version, value, expires_at}
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end
end
