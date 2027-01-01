defmodule BezgelorWorld.Scripts.MalgraveTrail.Parts do
  @moduledoc """
  The parts players carry at two destinations of the Malgrave Trail: the pipe, bucket and wheel of the Moisture Collectors at
  Rusty's Scrapyard (event 33), and the three parts of the Teleporter Controls at Winged Fury Crest (event 36).

  What is carried where is the `carry` of an event in the adventure block (`tools/research/malgrave_events.py`):

    * `pile`: the unit that is searched; who searches it with empty hands finds a part;
    * `parts`: the "Carrying ..." spells. A player has one at a time. The client offers the target only to who is under one of them,
      and a pile only to who is under none (the activate and state prerequisites of the two Creature2 rows);
    * `to`: the unit that takes the parts, each of them once;
    * `objective`: what counts, and `per`: once for each `part` fitted, or for each `unit` that has all of its parts;
    * `repaired`: the spell a unit is under once it has them all.

  These functions are pure: who carries what (`loads`, by player) and what was fitted where (`fitted`, by unit). The event's script
  (`.Event`) acts.
  """

  # Looks (four a second) until somebody whose spell never came is taken not to have the part.
  @patience 12

  @type load :: %{part: pos_integer(), held?: boolean(), looks: non_neg_integer()}
  @type t :: %{
          loads: %{optional(term()) => load()},
          fitted: %{optional(term()) => [pos_integer()]}
        }

  @doc "Nobody carries anything and nothing is fitted."
  @spec new() :: t()
  def new, do: %{loads: %{}, fitted: %{}}

  @doc "Is a use of `creature_id` by `player` refused: a pile for one who carries a part, the target for one who carries none."
  def refuses?(nil, _parts, _player, _creature_id), do: false
  def refuses?(%{"pile" => pile}, %{loads: loads}, player, pile), do: Map.has_key?(loads, player)
  def refuses?(%{"to" => to}, %{loads: loads}, player, to), do: not Map.has_key?(loads, player)
  def refuses?(_carry, _parts, _player, _creature_id), do: false

  @doc """
  `player` searches a pile while the units `targets` stand there: `{part, parts}`, or `nil` when nothing is missing any more.

  They find a part that is still missing, for the unit nearest to done first, and one that nobody is bringing already. When all
  that is missing is in somebody's hands they find one of those again, so a carrier who goes off holds up nobody.
  """
  def find(carry, parts, targets, player) do
    missing = missing(carry, parts, targets)

    case (missing -- for({_, %{part: part}} <- parts.loads, do: part)) ++ missing do
      [] -> nil
      [part | _] -> {part, put_in(parts.loads[player], %{part: part, held?: false, looks: 0})}
    end
  end

  @doc """
  `player` uses the unit `unit`, one of `targets`, with a part in hand: `{:fitted, part, whole?, spare, parts}`, or `:no` when it has
  that part already (the player keeps it for another). `spare` are the players whose part nothing needs now: they have empty hands.
  """
  def fit(carry, parts, targets, player, unit) do
    with %{part: part} <- parts.loads[player],
         true <- part in lacks(carry, parts, unit) do
      parts = %{
        loads: Map.delete(parts.loads, player),
        fitted: Map.update(parts.fitted, unit, [part], &[part | &1])
      }

      missing = missing(carry, parts, targets)
      spare = for {other, %{part: theirs}} <- parts.loads, theirs not in missing, do: other

      {:fitted, part, lacks(carry, parts, unit) == [], spare,
       %{parts | loads: Map.drop(parts.loads, spare)}}
    else
      _ -> :no
    end
  end

  @doc """
  One look at the carriers: `seen` says of each whether they live and whether the spell of their part is on them; nobody there is
  `nil`. Returns `{parts, lost}`: `lost` are the players who carry nothing any more (dropped, dead or gone).
  """
  def look(parts, seen) do
    {on, off} =
      parts.loads
      |> Enum.map(fn {player, load} -> {player, still(load, seen[player])} end)
      |> Enum.split_with(fn {_, load} -> load != nil end)

    {%{parts | loads: Map.new(on)}, for({player, nil} <- off, do: player)}
  end

  defp still(load, %{alive?: true, holds?: true}), do: %{load | held?: true, looks: 0}
  # Not held yet: the spell comes a moment after the search.
  defp still(%{held?: false, looks: looks} = load, %{alive?: true}) when looks < @patience,
    do: %{load | looks: looks + 1}

  defp still(_load, _seen), do: nil

  # What the units lack, for the one nearest to done first.
  defp missing(carry, parts, targets),
    do:
      targets
      |> Enum.map(&lacks(carry, parts, &1))
      |> Enum.reject(&(&1 == []))
      |> Enum.sort_by(&length/1)
      |> Enum.concat()

  defp lacks(carry, parts, unit), do: carry["parts"] -- Map.get(parts.fitted, unit, [])
end
