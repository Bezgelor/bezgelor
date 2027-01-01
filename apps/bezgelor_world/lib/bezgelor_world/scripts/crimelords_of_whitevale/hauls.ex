defmodule BezgelorWorld.Scripts.CrimelordsOfWhitevale.Hauls do
  @moduledoc """
  The goods players carry in the sub-events of the Crimelords of Whitevale: the Crates of Valuables of the Robbery (113), the
  Darkspur Hoverbikes of the Theft (114) and the Bot Parts of the Great Bot Robbery (339).

  A haul is the `haul` of an event in the adventure block (`tools/research/crimelords_events.py`):

    * `good`: the unit that is picked up; a player has one at a time;
    * `carrying`: the spell its carrier has (a crate's has the client's bar with the one button "Drop Object"), or `vehicle`: the
      Hoverbike its driver sits on;
    * `to`: the unit that takes the goods from a carrier who uses it, or `marker` and `reach`: the sign at the container, and how
      near to it (metres) a driver brings a bike;
    * `objectives`: what each delivery counts for; `taken`: the objective that the first pick-up fulfils.

  These functions are pure: who carries what (`loads`, by player) and what became of it. The event's script (`.Event`) acts.
  """

  # Looks (four a second) until a driver who never sat on the bike is taken not to have got it.
  @patience 12

  @type load :: %{at: tuple(), held?: boolean(), looks: non_neg_integer()}
  @type seen :: %{position: tuple(), alive?: boolean(), holds?: boolean()} | nil

  @doc "Is a use of `creature_id` by `player` refused: goods by one who carries some, the receiver by one who carries none."
  def refuses?(nil, _loads, _player, _creature_id), do: false
  def refuses?(%{"good" => good}, loads, player, good), do: Map.has_key?(loads, player)
  def refuses?(%{"to" => to}, loads, player, to), do: not Map.has_key?(loads, player)
  def refuses?(_haul, _loads, _player, _creature_id), do: false

  @doc "`player` picks goods up at `at`."
  def take(loads, player, at), do: Map.put(loads, player, %{at: at, held?: false, looks: 0})

  @doc """
  One look at the carriers. `seen` has each carrier's place, whether they live and whether they still hold the goods (the spell is on
  them, they sit on the bike); nobody there is `nil`. `place` is the container of a haul by vehicle, `nil` for one by hand.

  Returns `{loads, delivered, lost}`: the carriers who go on, the drivers who reached the container, and the goods that lie on the
  ground again, `[{player, where}]`.
  """
  @spec look(map(), %{optional(term()) => load()}, %{optional(term()) => seen()}, tuple() | nil) :: {map(), list(), list()}
  def look(haul, loads, seen, place) do
    Enum.reduce(loads, {%{}, [], []}, fn {player, load}, {on, delivered, lost} ->
      case fate(haul, load, seen[player], place) do
        {:on, load} -> {Map.put(on, player, load), delivered, lost}
        :delivered -> {on, [player | delivered], lost}
        {:lost, at} -> {on, delivered, [{player, at} | lost]}
      end
    end)
  end

  defp fate(_haul, load, nil, _place), do: {:lost, load.at}
  defp fate(_haul, _load, %{alive?: false, position: at}, _place), do: {:lost, at}

  defp fate(haul, _load, %{holds?: true, position: at}, place) do
    if place != nil and near?(at, place, haul["reach"]), do: :delivered, else: {:on, %{at: at, held?: true, looks: 0}}
  end

  # Was held, and is not any more: dropped, or got off.
  defp fate(_haul, %{held?: true}, %{position: at}, _place), do: {:lost, at}

  # Not held yet: the spell and the bike come a moment after the use. Somebody who never got a bike has none to bring.
  defp fate(haul, load, %{position: at}, _place) do
    if haul["vehicle"] && load.looks >= @patience, do: {:lost, load.at}, else: {:on, %{load | at: at, looks: load.looks + 1}}
  end

  defp near?({x, _, z}, {px, _, pz}, reach), do: (x - px) * (x - px) + (z - pz) * (z - pz) <= reach * reach
end
