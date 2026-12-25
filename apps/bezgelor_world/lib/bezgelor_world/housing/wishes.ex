defmodule BezgelorWorld.Housing.Wishes do
  @moduledoc """
  The wishes made at Wishing Wells (`BezgelorWorld.Scripts.Housing.WishingWell`): one a day for each
  character, whichever well it is made at (designed: the client's wish spells have a 10 s cooldown
  and nothing else; docs/design/designed-values.md, "Wishing Well").

  One ETS row per character, `{character_id, date}`: the quest day of its last wish, which starts at
  the dailies' reset, 10:00 UTC (`BezgelorWorld.Rewards.RotationEssence.quest_day/1`). It is kept in
  memory, so a server restart lets everyone wish again that day. A character is in one zone at a
  time, so its claims never race.
  """

  alias BezgelorWorld.Rewards.RotationEssence

  @table __MODULE__

  @doc "Create the table (once, at application start)."
  @spec init() :: :ok
  def init do
    if :ets.whereis(@table) == :undefined,
      do: :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])

    :ok
  end

  @doc "The day a wish counts for at `now`: the quest day, from one 10:00 UTC reset to the next."
  @spec day(DateTime.t()) :: Date.t()
  def day(now \\ DateTime.utc_now()), do: RotationEssence.quest_day(now)

  @doc "Whether the character has made its wish on the quest day `today` already."
  @spec wished?(integer(), Date.t()) :: boolean()
  def wished?(character_id, today \\ day()) do
    :ets.lookup(@table, character_id) == [{character_id, today}]
  rescue
    ArgumentError -> false
  end

  @doc "Take the character's wish of `today`: `:ok`, or `:already` when it was made."
  @spec claim(integer(), Date.t()) :: :ok | :already
  def claim(character_id, today \\ day()) do
    if wished?(character_id, today) do
      :already
    else
      :ets.insert(@table, {character_id, today})
      :ok
    end
  rescue
    ArgumentError -> :ok
  end

  @doc "Forget the character's wish (tests, GM tools)."
  @spec forget(integer()) :: :ok
  def forget(character_id) do
    :ets.delete(@table, character_id)
    :ok
  rescue
    ArgumentError -> :ok
  end
end
