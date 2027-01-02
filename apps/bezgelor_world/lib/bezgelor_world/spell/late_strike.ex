defmodule BezgelorWorld.Spell.LateStrike do
  @moduledoc """
  Spells that call in a strike: the cast is over and nothing has happened yet, every effect row lands seconds later.

  A quest step that asks for such a spell counts when the strike lands. The Targeting Laser of Burning Waters (Spell4
  39797, 5 s) is the one the client's objectives name: a recording
  (https://www.youtube.com/watch?v=vJ6zW65HGVA&t=1407) shows the step go up with the last explosion, 5 s after the cast. A
  spell with a row that lands at once counts at once, and so does one whose late rows do no damage: they are what follows
  the success (a signal, a unit that goes), not the success.
  """

  alias BezgelorData.Store

  # Spell4Effects effectType Damage.
  @damage 8
  # Rows up to this late belong to the cast: a swing's blow, a shot's flight.
  @with_the_cast_ms 2_000

  @doc "How long after the cast the strike of `spell4_id` lands (ms), or nil for a spell that is no such strike."
  @spec lands_after(non_neg_integer()) :: pos_integer() | nil
  def lands_after(spell4_id) do
    rows = Store.get_spell4_effects(spell4_id)
    first = rows |> Enum.map(&(Map.get(&1, :delayTime) || 0)) |> Enum.min(fn -> 0 end)

    if first > @with_the_cast_ms and Enum.all?(rows, &(Map.get(&1, :effectType) == @damage)),
      do: first
  end
end
