defmodule BezgelorWorld.Spell.DiminishingReturns do
  @moduledoc """
  Diminishing returns on crowd control (pure).

  The client has a DR category per CC type (`CCStateDiminishingReturns.tbl`:
  Stun, Root, Pacify, Blind, Taunt, Knockdown, ...) and the apply result
  `DiminishingReturns_TriggerCap`, but the only rule retail published is for
  Taunt and Pacify (Detaunt): "Pacify and Taunt now can now each be applied 3
  times within a rolling 10 second window but lose 25% duration on each
  application" (patch notes 07/31/2014). That rule is applied here, to those
  two states only: in a rolling 10 s window the 1st application lasts 100%,
  the 2nd 75%, the 3rd 50%; a 4th is refused. The general curve for the other
  categories was never published (docs/research/2026-10-11-combat-audit.md),
  so they have none.

  A player who was knocked down by a snowball (Snow Ball Barrage 84032, Snow Man's Land) has a rest: for
  10 s from the hit no other snowball knocks them down, whoever throws it. A barrage is ready every 5 s and holds 3 s.
  Our choice (docs/design/designed-values.md, "Snow Man's Land"); other spells' knockdowns are not touched by it.
  """

  # CCState Taunt 13, Detaunt 14 (Pacify).
  @ruled [13, 14]
  @window_ms 10_000
  @max_applications 3
  @step 0.25

  # Spell4 => how long a player it controlled is left alone by it, from the hit on.
  @rests %{84_032 => 10_000}

  @type history :: %{(non_neg_integer() | {:spell, pos_integer()}) => [integer()]}

  @doc "The CC states this rule covers."
  def ruled, do: @ruled

  @doc "The spells that leave a player they controlled alone for a while (Spell4 => ms)."
  @spec rests() :: %{pos_integer() => pos_integer()}
  def rests, do: @rests

  @doc "The spells of `rests/0` that leave the player with this `history` alone at `now`."
  @spec resting(history(), integer()) :: [pos_integer()]
  def resting(history, now),
    do: for({spell, ms} <- @rests, [at | _] <- [Map.get(history, {:spell, spell})], now - at < ms, do: spell)

  @doc """
  A CC state `cc` is about to land at `now` on a unit with `history`
  (`%{cc => [applied_at]}`): `{:ok, duration_factor, history}` or
  `{:immune, history}` once the window holds 3 applications.
  """
  @spec apply(history(), non_neg_integer(), integer()) :: {:ok, float(), history()} | {:immune, history()}
  def apply(history, cc, now) when cc in @ruled do
    recent = history |> Map.get(cc, []) |> Enum.filter(&(now - &1 < @window_ms))

    if length(recent) >= @max_applications do
      {:immune, Map.put(history, cc, recent)}
    else
      {:ok, 1.0 - @step * length(recent), Map.put(history, cc, [now | recent])}
    end
  end

  def apply(history, _cc, _now), do: {:ok, 1.0, history}

  @doc "Scale a control aura's duration at admission, before it is stored."
  @spec apply_aura(history(), map(), integer()) :: {:ok, map(), history()} | {:immune, history()}
  def apply_aura(history, aura, now) do
    duration = Map.get(aura, :duration, 0)

    case __MODULE__.apply(history, aura[:cc_state], now) do
      {:ok, factor, history} when factor < 1.0 and is_integer(duration) and duration > 0 ->
        # A duration of zero would make a timed aura permanent (Spell.Auras).
        {:ok, %{aura | duration: max(1, trunc(duration * factor))}, history}

      {:ok, _factor, history} ->
        {:ok, aura, history}

      {:immune, history} ->
        {:immune, history}
    end
  end

  @doc "`apply_aura/3` for a player: a spell of `rests/0` leaves them alone for a while after a hit. A creature has no rest."
  @spec apply_to_player(history(), map(), integer()) :: {:ok, map(), history()} | {:immune, history()}
  def apply_to_player(history, %{spell4_id: spell} = aura, now) when is_map_key(@rests, spell) do
    if spell in resting(history, now),
      do: {:immune, history},
      else: {:ok, aura, Map.put(history, {:spell, spell}, [now])}
  end

  def apply_to_player(history, aura, now), do: apply_aura(history, aura, now)
end
