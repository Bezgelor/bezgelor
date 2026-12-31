defmodule BezgelorCore.KillChain do
  @moduledoc """
  Double Kill, Triple Kill and so on: a player's kills in quick succession.

  Each kill within `window_ms/0` of the one before makes the chain one longer. At seven lengths it
  reaches a step, a CombatReward row whose text the client shows and whose voice it plays:

      2 Double, 3 Triple, 5 Super, 8 Uber, 12 Mega, 16 Epic, 20 Godly

  Every other length is silent. Three creatures killed at once are a Double Kill, then a Triple Kill
  (retail's patch notes of 2015-02-03 say so). A chain that goes on after its Godly Kill calls it
  again: at the first kill seven seconds or more after the last Godly call, so a kill calls it and
  never the time alone. That is a call and no step: it counts for nothing.

  The steps are those of recordings of the live game, the window is worked out from the gaps between
  the calls in them, and the repeated Godly Kill is ours (`docs/design/designed-values.md`, Kill
  chains).
  """

  @window_ms 7_000

  # The least time between two Godly calls of a chain. As long as the window by chance: that one is
  # read from recordings, this one is our choice.
  @godly_again_ms 7_000

  # Kills in the chain => CombatReward id: Double, Triple, Super, Uber, Mega, Epic, Godly.
  @godly 22
  @rewards %{2 => 4, 3 => 5, 5 => 20, 8 => 7, 12 => 6, 16 => 21, 20 => @godly}

  @type t :: {kills :: pos_integer(), last_kill_at :: integer(), godly_call_at :: integer() | nil}

  @typedoc """
  What a kill calls, by CombatReward row: a step the chain has reached, the Godly Kill again (which
  does not count), or nothing.
  """
  @type call :: {:step, pos_integer()} | {:again, pos_integer()} | nil

  @doc "How long after a kill the next one still belongs to the chain."
  @spec window_ms() :: pos_integer()
  def window_ms, do: @window_ms

  @doc "The chain after a kill at `now` (ms), and what that kill calls; nil is no chain."
  @spec kill(t() | nil, integer()) :: {t(), call()}
  def kill(chain, now) do
    {kills, _, _} = chain = longer(chain, now)

    case call(chain) do
      {_, @godly} = call -> {{kills, now, now}, call}
      call -> {chain, call}
    end
  end

  defp longer({kills, last, godly}, now) when now - last <= @window_ms,
    do: {kills + 1, now, godly}

  defp longer(_chain, now), do: {1, now, nil}

  defp call({kills, _now, _godly}) when is_map_key(@rewards, kills), do: {:step, @rewards[kills]}

  defp call({_kills, now, godly}) when is_integer(godly) and now - godly >= @godly_again_ms,
    do: {:again, @godly}

  defp call(_chain), do: nil
end
