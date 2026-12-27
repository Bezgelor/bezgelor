defmodule BezgelorCore.GroupRenown do
  @moduledoc """
  Renown paid to each member of a group for a kill (docs/design/designed-values.md, Groups).

  The amounts for two to five players come from retail recordings of 2015 to 2018; the daily limit in
  the open world is our own rule. The calculations use only integers and floats: no process, no
  database, no Store.
  """

  @daily_limit 5_000
  # The share paid once the day's limit is reached: a quarter, our own choice.
  @after_limit 0.25

  # Creature2Difficulty ids, per rank: 1..6 and their 7..12 counterparts (15, 22.5, 37.5, 60, 93.75,
  # 135). Raid and world bosses (13..24) are our guess of 135.
  @weights %{
    1 => 15.0,
    2 => 22.5,
    3 => 37.5,
    4 => 60.0,
    5 => 93.75,
    6 => 135.0,
    7 => 15.0,
    8 => 22.5,
    9 => 37.5,
    10 => 60.0,
    11 => 93.75,
    12 => 135.0
  }

  @level_points [{1, 0.05}, {10, 0.2}, {20, 0.35}, {25, 0.4}, {35, 0.7}, {50, 1.0}]

  @doc "The renown weight of a Creature2Difficulty id; 0 for anything unknown."
  @spec weight(integer() | nil) :: float()
  def weight(difficulty_id) when difficulty_id in 13..24, do: 135.0
  def weight(difficulty_id), do: Map.get(@weights, difficulty_id, 0.0)

  @doc "The share of the amount for the creature's level, linearly between the fixed points."
  @spec level_share(integer()) :: float()
  def level_share(level) when level < 1, do: level_share(1)
  def level_share(level) when level >= 50, do: 1.0

  def level_share(level) when is_integer(level) do
    interpolate(@level_points, level)
  end

  @doc "The share for the number of players in the group."
  @spec size_share(integer()) :: float()
  def size_share(n) when n < 2, do: 0.0
  def size_share(2), do: 0.2
  def size_share(3), do: 0.3
  def size_share(4), do: 0.4
  def size_share(n) when n >= 5, do: 1.0

  @doc """
  Renown one member is paid for a kill: weight x level share x size share, times 1.25 for a Signature
  account, rounded down once at the end. At least 1 when weight and size share are above 0.
  """
  @spec amount(integer() | nil, integer(), integer(), boolean()) :: non_neg_integer()
  def amount(difficulty_id, creature_level, size, signature \\ false) do
    w = weight(difficulty_id)
    s = size_share(size)

    if w > 0.0 and s > 0.0 do
      raw = w * level_share(creature_level) * s * if(signature, do: 1.25, else: 1.0)
      max(floor(raw + 1.0e-6), 1)
    else
      0
    end
  end

  @doc "What a character earns in full from group kills in the open world in a day."
  @spec daily_limit() :: pos_integer()
  def daily_limit, do: @daily_limit

  @doc """
  Splits an amount around the day's limit: `{paid, new_count}`. The part up to the limit pays in full,
  the rest a quarter, rounded down. A kill that pays anything pays at least 1.
  """
  @spec within_day(non_neg_integer(), non_neg_integer()) :: {non_neg_integer(), non_neg_integer()}
  def within_day(paid_today, amount) do
    full = min(max(@daily_limit - paid_today, 0), amount)
    rest = amount - full
    paid = max(full + floor(rest * @after_limit + 1.0e-6), min(amount, 1))
    {paid, paid_today + paid}
  end

  defp interpolate([{x1, y1}, {x2, y2} | rest], x) do
    if x <= x2 do
      y1 + (y2 - y1) * (x - x1) / (x2 - x1)
    else
      interpolate([{x2, y2} | rest], x)
    end
  end
end
