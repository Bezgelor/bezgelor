defmodule BezgelorDb.WornCache do
  @moduledoc """
  What a character wears, kept in memory, so that a zone does not read the database (and wait for
  the character's queued writes, `BezgelorDb.WriteBehind`) to look at it again.

  A value is read on first use and kept until `invalidate/2`. The functions of this application
  that change what is worn call it, so every caller of theirs is covered; a zone also drops a
  character's values when it enters and when its equipment or looks are refreshed.

  Each key has a generation that `invalidate/2` raises. A value is stored with the generation seen
  before it was read, so a read that a change overtook is read again, not kept.

  Without the table (a node that was hot-upgraded and not restarted) every call reads.
  """

  use GenServer

  alias BezgelorDb.{Costumes, Inventory, Repo}

  @table __MODULE__

  @type kind :: :equipped | :costume

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [
      :set,
      :public,
      :named_table,
      read_concurrency: true,
      write_concurrency: true
    ])

    {:ok, nil}
  end

  @doc """
  The equipped items as `%{slot: EquippedItem index, item_id: id, imbuement_progress: imbuements done}`, in
  `Inventory.get_items/2` order.
  """
  @spec equipped(integer()) :: [%{slot: integer(), item_id: integer(), imbuement_progress: integer() | nil}]
  def equipped(character_id) do
    fetch(:equipped, character_id, fn ->
      character_id
      |> Inventory.get_items(:equipped)
      |> Enum.map(&%{slot: &1.slot, item_id: &1.item_id, imbuement_progress: &1.imbuement_progress})
    end)
  end

  @doc "The worn costume with its pieces, or nil (`Costumes.active/1`)."
  @spec costume(integer()) :: Costumes.costume() | nil
  def costume(character_id),
    do: fetch(:costume, character_id, fn -> Costumes.active(character_id) end)

  @doc "Forget what is held for a character: the next call reads again."
  @spec invalidate(integer(), kind()) :: :ok
  def invalidate(character_id, kind) when is_integer(character_id) do
    :ets.update_counter(
      @table,
      {:generation, kind, character_id},
      1,
      {{:generation, kind, character_id}, 0}
    )

    :ets.delete(@table, {kind, character_id})
    :ok
  rescue
    ArgumentError -> :ok
  end

  def invalidate(_character_id, _kind), do: :ok

  @doc "Every kind of a character (entering or leaving a zone)."
  @spec invalidate(integer()) :: :ok
  def invalidate(character_id) do
    invalidate(character_id, :equipped)
    invalidate(character_id, :costume)
  end

  # Inside a transaction a read may see rows the transaction has not committed, so nothing is kept.
  defp fetch(kind, character_id, read) do
    generation = generation(kind, character_id)

    case lookup({kind, character_id}) do
      [{_, ^generation, value}] ->
        value

      _ ->
        value = read.()
        unless Repo.in_transaction?(), do: store({{kind, character_id}, generation, value})
        value
    end
  end

  defp generation(kind, character_id) do
    case lookup({:generation, kind, character_id}) do
      [{_, n}] -> n
      [] -> 0
    end
  end

  defp lookup(key) do
    :ets.lookup(@table, key)
  rescue
    ArgumentError -> []
  end

  defp store(entry) do
    :ets.insert(@table, entry)
  rescue
    ArgumentError -> false
  end
end
