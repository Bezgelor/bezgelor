defmodule BezgelorCore.KillChain do
  @moduledoc """
  Double Kill, Triple Kill and so on: a player's kills in quick succession.

  Each kill within `window_ms/0` of the one before makes the chain one longer, and each step from
  the second on has a CombatReward row: the client shows the row's text and plays its voice. Three
  creatures killed at once are a Double Kill, then a Triple Kill (retail's patch notes of
  2015-02-03 say so).

  The rows are the client's. Double (2) and Triple (3) are certain; that five kills are a Super
  Kill is read from its guild achievement "Furious Five" and from the client's own big "Penta" text
  for five. The other steps and the window are ours (`docs/design/designed-values.md`, Kill chains).
  """

  @window_ms 5_000

  # Kills in the chain => CombatReward id: Double, Triple, Mega, Super, Uber, Epic, Godly.
  @rewards %{2 => 4, 3 => 5, 4 => 6, 5 => 20, 6 => 7, 7 => 21, 8 => 22}
  @longest 8

  @type t :: {kills :: pos_integer(), last_kill_at :: integer()}

  @doc "How long after a kill the next one still belongs to the chain."
  @spec window_ms() :: pos_integer()
  def window_ms, do: @window_ms

  @doc "The chain after a kill at `now` (ms); nil is no chain."
  @spec kill(t() | nil, integer()) :: t()
  def kill({kills, last}, now) when now - last <= @window_ms, do: {kills + 1, now}
  def kill(_chain, now), do: {1, now}

  @doc "The CombatReward row of a chain of `kills`, nil for a single kill. From eight on it is the Godly Kill's."
  @spec reward(pos_integer()) :: pos_integer() | nil
  def reward(kills), do: @rewards[min(kills, @longest)]

  @doc "The row a chain has just reached: each counts once in a chain for quests and achievements."
  @spec reached(pos_integer()) :: pos_integer() | nil
  def reached(kills), do: @rewards[kills]
end
