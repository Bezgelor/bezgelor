defmodule BezgelorWorld.GodMode do
  @moduledoc """
  God mode for testing (`/c death god`): the players in it take no damage
  (`BezgelorWorld.Zone.Instance` checks `on?/1` before it lowers a player's health).

  One ETS row per player in god mode, keyed by the character of the player's unit id (the id
  itself changes with the world, `BezgelorCore.EntityId`), so it lasts across zones until the
  player logs out or disconnects (`Zone.Instance`, on the `leave_status` call the connection
  makes then) or the server restarts. Each `set/2`
  inserts or deletes its own row, so two GMs switching it at the same moment cannot
  undo each other's change.
  """

  @table __MODULE__

  @doc "Create the table (once, at application start)."
  @spec init() :: :ok
  def init do
    if :ets.whereis(@table) == :undefined,
      do: :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])

    :ok
  end

  @doc "Whether the player `guid` is in god mode."
  @spec on?(integer()) :: boolean()
  def on?(guid) do
    :ets.member(@table, key(guid))
  rescue
    ArgumentError -> false
  end

  @doc "Put the player `guid` in god mode (`true`) or take it out (`false`)."
  @spec set(integer(), boolean()) :: :ok
  def set(guid, true) do
    init()
    :ets.insert(@table, {key(guid)})
    :ok
  end

  def set(guid, false) do
    :ets.delete(@table, key(guid))
    :ok
  rescue
    ArgumentError -> :ok
  end

  defp key(guid), do: BezgelorCore.EntityId.character_id(guid) || guid
end
