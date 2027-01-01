defmodule BezgelorProtocol.RestedXp do
  @moduledoc """
  Rested experience accumulates while a character is logged out (GitHub issue
  #28). WildStar's exact rates aren't in the client tables or NexusForever,
  so this is designed: every hour offline (after the first 15 minutes) adds
  5% of the current level's experience span (a full level in 20 hours), up
  to 1.5 levels' worth. Kills spend it (`BezgelorWorld.Quest.Experience`:
  the 50% kill bonus comes out of the pool). Rest areas (cities) aren't
  distinguished offline; a residence's interior builds the pool while the
  character is online, faster with good decor (`online_gain/3`).
  """

  alias BezgelorData.Store

  @grace_seconds 15 * 60
  @per_hour 0.05
  @cap_levels 1.5
  @max_level 50

  @doc """
  The character's rested pool after `offline_seconds` offline at `level`. The last level has none,
  and a pool brought there is dropped: XpPerLevel's row after it is a placeholder (2 147 483 647
  experience), no level to reach, and nothing at the last level spends the pool.
  """
  @spec accrue(non_neg_integer(), pos_integer(), non_neg_integer()) :: non_neg_integer()
  def accrue(_pool, level, _offline_seconds) when level >= @max_level, do: 0

  def accrue(pool, level, offline_seconds) when offline_seconds > @grace_seconds do
    span = level_span(level)
    earned = trunc(span * @per_hour * (offline_seconds / 3600))
    min(pool + earned, trunc(span * @cap_levels))
  end

  def accrue(pool, _level, _offline_seconds), do: pool

  @doc """
  Rested experience earned in `seconds` spent resting online (inside a
  residence's interior, `BezgelorWorld.Housing.Buffs`): the offline rate times
  `1 + bonus`, as a float so short ticks add up. No grace period.
  """
  @spec online_gain(pos_integer(), number(), number()) :: float()
  def online_gain(level, seconds, bonus \\ 0.0),
    do: level_span(level) * @per_hour * (seconds / 3600) * (1 + bonus)

  @doc "The largest rested pool at `level` (1.5 levels' worth)."
  @spec cap(pos_integer()) :: non_neg_integer()
  def cap(level), do: trunc(level_span(level) * @cap_levels)

  @doc """
  The rested pool after a ModifyRestedXP spell effect (Spell4Effects 134): `levels`, the float of
  its dataBits00, is the rest experience it adds in levels' worth, up to the cap. The Flask of R&R
  (5.0, "Fills your rest xp bar, up to your maximum amount") and the Primal Elixir (1.5) both fill
  it; a negative amount (a debug spell's -1.5) takes from it. A pool already above the cap is not cut.
  Nothing changes at the last level (XpPerLevel's row after it is no level to reach).
  """
  @spec modify(non_neg_integer(), pos_integer(), float()) :: non_neg_integer()
  def modify(pool, level, _levels) when level >= @max_level, do: pool

  def modify(pool, level, levels) do
    wanted = pool + trunc(level_span(level) * levels)
    wanted |> min(max(cap(level), pool)) |> max(0)
  end

  @doc """
  What of `gain`, rested experience about to go into `character`'s pool, the server modules let in (hook
  `rest_accrual`, `Bezgelor.Hooks.RestAccrual`). `source` is `:offline`, `:housing` or `:item`. All of it without a
  module on the hook; nothing gained, or taken out of the pool, is not asked about.
  """
  @spec allowed(integer(), :offline | :housing | :item, map()) :: integer()
  def allowed(gain, source, character) do
    if gain > 0 and Bezgelor.Hooks.any?(:rest_accrual) do
      accrual = %Bezgelor.Hooks.RestAccrual{
        amount: gain,
        source: source,
        character_id: Map.get(character, :id),
        level: Map.get(character, :level),
        realm_id: BezgelorCore.Realm.id()
      }

      min(Bezgelor.Hooks.filter(:rest_accrual, accrual, %{}).amount, gain)
    else
      gain
    end
  end

  @doc "Seconds since the character was last saved (its logout), or 0."
  @spec offline_seconds(map(), DateTime.t()) :: non_neg_integer()
  def offline_seconds(character, now \\ DateTime.utc_now()) do
    last =
      [Map.get(character, :last_online), Map.get(character, :updated_at)]
      |> Enum.reject(&is_nil/1)
      |> Enum.map(&to_datetime/1)
      |> Enum.max(DateTime, fn -> nil end)

    if last, do: max(DateTime.diff(now, last), 0), else: 0
  end

  defp to_datetime(%DateTime{} = dt), do: dt
  defp to_datetime(%NaiveDateTime{} = n), do: DateTime.from_naive!(n, "Etc/UTC")

  # XpPerLevel: experience from this level to the next.
  defp level_span(level) do
    with {:ok, this} <- Store.get_xp_per_level(level),
         {:ok, next} <- Store.get_xp_per_level(level + 1) do
      max(next.minXpForLevel - this.minXpForLevel, 0)
    else
      _ -> 0
    end
  end
end
