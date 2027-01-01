defmodule BezgelorCore.ElderPoints do
  @moduledoc """
  Elder Points: what a character at the level cap earns instead of experience, and the Elder Gems they
  turn into.

  A character holds two numbers: `points`, its progress towards the next gem, and `weekly`, what it has
  earned since the weekly reset. Points stop at the weekly limit; progress towards the next gem carries
  over from one week to the next.

  The price of a gem and the weekly limit are the client's (GameFormula 645), so the caller passes them in.
  The calculation uses only integers: no process, no database, no Store.
  """

  @type balance :: %{points: non_neg_integer(), weekly: non_neg_integer()}
  @type rules :: %{per_gem: pos_integer(), weekly_limit: non_neg_integer()}
  @type result :: %{
          gained: non_neg_integer(),
          gems: non_neg_integer(),
          points: non_neg_integer(),
          weekly: non_neg_integer(),
          limit_reached: boolean()
        }

  @doc """
  Adds `amount` Elder Points to a character's balance.

  `gained` is the part that fits under the weekly limit, `gems` the Elder Gems it pays, `points` and
  `weekly` the new balance. `limit_reached` is true only for the gain that reaches the limit, not for the
  ones after it.
  """
  @spec earn(balance(), integer(), rules()) :: result()
  def earn(%{points: points, weekly: weekly}, amount, %{per_gem: per_gem, weekly_limit: limit})
      when is_integer(amount) and is_integer(per_gem) and per_gem > 0 do
    gained = amount |> min(limit - weekly) |> max(0)
    total = points + gained

    %{
      gained: gained,
      gems: div(total, per_gem),
      points: rem(total, per_gem),
      weekly: weekly + gained,
      limit_reached: gained > 0 and weekly + gained == limit
    }
  end
end
