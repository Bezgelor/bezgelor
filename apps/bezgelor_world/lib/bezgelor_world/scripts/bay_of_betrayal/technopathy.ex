defmodule BezgelorWorld.Scripts.BayOfBetrayal.Technopathy do
  @moduledoc """
  The **Logic Charge** of the Bay of Betrayal's Technopathy (Hazard 245, a meter of 100), pure. The rows it reads
  (`docs/research/2026-10-13-bay-of-betrayal.md`):

    * Draining Energies (Spell4 76096) on an Eldan Pylon or Battery is a channel of ten pulses, each `pulse` (10) onto
      the meter;
    * Communing (76099) on Eldan tech or an augmented creature is a channel of ten pulses, each `pulse` off the meter;
    * either one starts Drain Energies (76190) anew: nothing for `full_ms` (20 s), then `decay_per_s` (2) every second.
      So a full meter is empty 70 s after the last pulse.

  A machine is held for as long as the charge given to it would have lasted in the meter (`hold_until/4`; [QT]: "a
  third person will need to re-control the first thumper just before the first person's Charge dies").

  The state is `%{guid => %{points, at, pack}}`: the points at the last pulse, when that was, and how many of them came
  out of a Battery Pack (the teleporter's panel takes only those). The data is the `technopathy` block of the adventure
  (`tools/research/bay.py`); every number of it is an integer, so the meter is one too.
  """

  @type meter :: %{points: pos_integer(), at: integer(), pack: non_neg_integer()}
  @type meters :: %{non_neg_integer() => meter()}

  @doc "The player's Logic Charge now, 0 to `max`."
  @spec level(meters(), non_neg_integer(), integer(), map()) :: non_neg_integer()
  def level(meters, guid, now, cfg) do
    case Map.get(meters, guid) do
      nil -> 0
      %{points: points, at: at} -> max(points - lost(now - at, cfg), 0)
    end
  end

  defp lost(age, %{"full_ms" => full, "decay_per_s" => decay}),
    do: div(max(age - full, 0), 1000) * decay

  @doc "How many of the player's points came out of a Battery Pack."
  @spec packed(meters(), non_neg_integer(), integer(), map()) :: non_neg_integer()
  def packed(meters, guid, now, cfg) do
    case Map.get(meters, guid) do
      nil -> 0
      %{pack: pack} -> min(pack, level(meters, guid, now, cfg))
    end
  end

  @doc """
  One pulse of Draining Energies from a source that has `left` points: `{taken, meters}`. A meter takes no more than it
  has room for, and a source gives no more than it has. `pack?`: the source is a Battery Pack.
  """
  @spec drain(meters(), non_neg_integer(), non_neg_integer(), integer(), map(), boolean()) ::
          {non_neg_integer(), meters()}
  def drain(meters, guid, left, now, cfg, pack? \\ false) do
    level = level(meters, guid, now, cfg)
    taken = cfg["pulse"] |> min(left) |> min(cfg["max"] - level)

    if taken <= 0 do
      {0, meters}
    else
      pack = packed(meters, guid, now, cfg) + if(pack?, do: taken, else: 0)
      {taken, Map.put(meters, guid, %{points: level + taken, at: now, pack: pack})}
    end
  end

  @doc """
  One pulse of Communing: `{given, packed, meters}` (what the meter gave, and how much of it was a Battery Pack's, which
  goes first), or `:empty`.
  """
  @spec give(meters(), non_neg_integer(), integer(), map()) ::
          {pos_integer(), non_neg_integer(), meters()} | :empty
  def give(meters, guid, now, cfg) do
    level = level(meters, guid, now, cfg)
    given = min(cfg["pulse"], level)
    pack = packed(meters, guid, now, cfg)
    from_pack = min(given, pack)

    cond do
      given <= 0 ->
        :empty

      given == level ->
        {given, from_pack, Map.delete(meters, guid)}

      true ->
        {given, from_pack,
         Map.put(meters, guid, %{points: level - given, at: now, pack: pack - from_pack})}
    end
  end

  @doc "A full meter (the GM signal `charge`)."
  @spec fill(meters(), non_neg_integer(), integer(), map()) :: meters()
  def fill(meters, guid, now, cfg),
    do: Map.put(meters, guid, %{points: cfg["max"], at: now, pack: 0})

  @doc "How long `points` last in a meter nobody touches: the wait before the decay and the decay."
  @spec lasts_ms(non_neg_integer(), map()) :: non_neg_integer()
  def lasts_ms(points, cfg), do: cfg["full_ms"] + div(points * 1000, cfg["decay_per_s"])

  @doc """
  Until when a machine is held after a pulse that gave it `given` points (`until`: until when it was held before, or
  nil). It holds what it was given as a meter would, and never more than a full one.
  """
  @spec hold_until(integer() | nil, non_neg_integer(), integer(), map()) :: integer()
  def hold_until(until, given, now, cfg) do
    from = max(until || now + cfg["full_ms"], now + cfg["full_ms"])
    min(from + div(given * 1000, cfg["decay_per_s"]), now + lasts_ms(cfg["max"], cfg))
  end

  @doc "Meters that have run out are forgotten."
  @spec prune(meters(), integer(), map()) :: meters()
  def prune(meters, now, cfg),
    do: Map.filter(meters, fn {guid, _} -> level(meters, guid, now, cfg) > 0 end)
end
