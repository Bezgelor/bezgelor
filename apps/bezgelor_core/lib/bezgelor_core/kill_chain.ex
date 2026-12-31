defmodule BezgelorCore.KillChain do
  @moduledoc """
  Double Kill, Triple Kill and so on: a player's kills in quick succession.

  Each kill within `window_ms/0` of the one before makes the chain one longer. At seven lengths it
  reaches a step, a CombatReward row whose text the client shows and whose voice it plays:

      2 Double, 3 Triple, 5 Super, 8 Uber, 12 Mega, 16 Epic, 20 Godly

  Every other length is silent, and so is each kill after the twentieth: the chain has to end before
  a Double Kill comes again. Three creatures killed at once are a Double Kill, then a Triple Kill
  (retail's patch notes of 2015-02-03 say so).

  The steps are those of recordings of the live game, the window is worked out from the gaps between
  the calls in them (`docs/design/designed-values.md`, Kill chains).
  """

  @window_ms 7_000

  # Kills in the chain => CombatReward id: Double, Triple, Super, Uber, Mega, Epic, Godly.
  @rewards %{2 => 4, 3 => 5, 5 => 20, 8 => 7, 12 => 6, 16 => 21, 20 => 22}

  @type t :: {kills :: pos_integer(), last_kill_at :: integer()}

  @typedoc "What a kill calls: a step the chain has reached, by its CombatReward row, or nothing."
  @type call :: {:step, pos_integer()} | nil

  @doc "How long after a kill the next one still belongs to the chain."
  @spec window_ms() :: pos_integer()
  def window_ms, do: @window_ms

  @doc "The chain after a kill at `now` (ms), and what that kill calls; nil is no chain."
  @spec kill(t() | nil, integer()) :: {t(), call()}
  def kill(chain, now) do
    {kills, _} = chain = longer(chain, now)
    {chain, call(kills)}
  end

  defp longer({kills, last}, now) when now - last <= @window_ms, do: {kills + 1, now}
  defp longer(_chain, now), do: {1, now}

  defp call(kills) when is_map_key(@rewards, kills), do: {:step, @rewards[kills]}
  defp call(_kills), do: nil
end
