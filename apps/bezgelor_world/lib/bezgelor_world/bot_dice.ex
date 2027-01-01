defmodule BezgelorWorld.BotDice do
  @moduledoc """
  Dice of its own for a bot that was brought in with a `seed` (docs/plans/2026-12-14-player-bots-spec.md, 8.3), so that
  two test runs give it the same rolls in the same order.

  They are only for what the server rolls for that bot alone, each from a stream of its own, so that one roll more in
  one of them does not shift the others:

    * `:hits` - its hits and heals: deflected, spread, critical, Multi-Hit, glance, and the chances of its own spells;
    * `:ticks` - the ticks of its damage and heals over time;
    * `:taken` - the hits of creatures on it;
    * `:procs` - the procs it casts;
    * `:loot` - what a kill it has the loot of alone leaves, and its quests' items among it.

  What others share keeps the zone's dice: creatures' wandering and choices, a group's loot, the hits of
  another player on it.

  The seed is kept by character, as the unit id changes with the world (`BezgelorCore.EntityId`), and so are the
  streams: they go on in the next zone. `BezgelorBots.Manager` gives the seed, on a server that allows it, and takes it
  away when the bot is gone. Until a first seed is given on this server a roll costs one look at a flag, and nobody's
  dice but the bot's ever change.
  """

  alias BezgelorCore.EntityId

  @table __MODULE__
  @used {__MODULE__, :used}

  @type stream :: :hits | :ticks | :taken | :procs | :loot
  @typedoc "C#'s `Random.Next(low, high)`: `high` is not among the results."
  @type between :: (integer(), integer() -> integer())

  @doc "Create the table (once, at application start)."
  @spec init() :: :ok
  def init do
    if :ets.whereis(@table) == :undefined,
      do: :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])

    :ok
  end

  @doc "Character `character_id` rolls from `seed` from now on, each stream from its start."
  @spec start(pos_integer(), integer()) :: :ok
  def start(character_id, seed) when is_integer(character_id) and is_integer(seed) do
    init()
    stop(character_id)
    :ets.insert(@table, {character_id, seed})
    :persistent_term.put(@used, true)
  end

  @doc "The character has the zone's dice again."
  @spec stop(pos_integer()) :: :ok
  def stop(character_id) do
    if :ets.whereis(@table) != :undefined do
      :ets.delete(@table, character_id)
      :ets.match_delete(@table, {{character_id, :_}, :_})
    end

    :ok
  end

  @doc "The seed the character rolls from, or nil."
  @spec seed(pos_integer()) :: integer() | nil
  def seed(character_id) do
    if used?(), do: lookup(character_id)
  end

  @doc "The dice of stream `stream` of the unit `guid`, or nil when it has none of its own."
  @spec between(term(), stream()) :: between() | nil
  def between(guid, stream) do
    if id = seeded(guid) do
      fn low, high ->
        low + draw(id, stream, &:rand.uniform_s(high - low, &1)) - 1
      end
    end
  end

  @doc "As `between/2`, a number from 0.0 up to, not including, 1.0 (`:rand.uniform/0`)."
  @spec uniform(term(), stream()) :: (-> float()) | nil
  def uniform(guid, stream) do
    if id = seeded(guid), do: fn -> draw(id, stream, &:rand.uniform_s/1) end
  end

  @doc """
  The dice of a hit or heal of `attacker` on `victim` (unit maps, `BezgelorWorld.Spell.Unit`), a tick of one over time
  or not, or nil for the zone's: the attacker's own, else the victim's when a creature of nobody's hits it.
  """
  @spec for_hit(map(), map(), boolean()) :: between() | nil
  def for_hit(attacker, victim, tick?) do
    if used?() do
      between(Map.get(attacker, :guid), if(tick?, do: :ticks, else: :hits)) ||
        if(wild?(attacker), do: between(Map.get(victim, :guid), :taken))
    end
  end

  # (a pet rolls for its owner, who may be another player)
  defp wild?(unit),
    do: Map.get(unit, :type) == :creature and Map.get(unit, :owner_guid) in [nil, 0]

  defp used?, do: :persistent_term.get(@used, false)

  # The character of a unit with dice of its own, or nil.
  defp seeded(guid) do
    with true <- used?() and is_integer(guid),
         id when id != nil <- EntityId.character_id(guid),
         seed when seed != nil <- lookup(id) do
      id
    else
      _ -> nil
    end
  end

  defp draw(id, stream, roll) do
    key = {id, stream}
    {value, state} = roll.(lookup(key) || first(id, stream))
    :ets.insert(@table, {key, state})
    value
  end

  defp first(id, stream),
    do: :rand.seed_s(:exsss, {lookup(id) || 0, stream_id(stream), 0xD1CE})

  # Fixed numbers, so that a seed gives the same rolls on every build.
  defp stream_id(:hits), do: 1
  defp stream_id(:ticks), do: 2
  defp stream_id(:taken), do: 3
  defp stream_id(:procs), do: 4
  defp stream_id(:loot), do: 5

  defp lookup(key) do
    case :ets.lookup(@table, key) do
      [{_, value}] -> value
      [] -> nil
    end
  end
end
