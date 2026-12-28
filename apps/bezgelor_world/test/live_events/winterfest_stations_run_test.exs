defmodule BezgelorWorld.LiveEvents.WinterfestStationsRunTest do
  @moduledoc """
  The SuperMall's station (BATTERIES NOT INCLUDED) in the run (public event 679, world 3094)
  and over the data. The station's state follows the definition: while its gather is in
  `run.finished` it is open, and while it is not it is closed.

    * open: a drawn run reaches its gather and its main objective, the pool holds the gather,
      and every unit the station relies on is placed in the instance document
      (`instances/protostar-supermall.json`) as many times as it needs, and is not closed;
    * closed: no run draws its gather or its main objective, the pool does not hold the gather,
      and the units it relies on are closed (`Run.closed_creatures/1`), so the instance does not
      place them.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent.{Definitions, Run}
  alias BezgelorWorld.WinterfestStations

  @mall 3094
  @event 679

  # {station, gather, main objective, units the station relies on: creature => placements needed}
  @stations [{:batteries, 4562, 4581, %{68_226 => 22}}]

  defp definition, do: Definitions.get(@event)

  defp placed_counts do
    @mall
    |> Instances.for_world()
    |> Instances.spawns(:normal)
    |> Enum.frequencies_by(& &1.creature_id)
  end

  test "each station is open when the run finishes it, and closed when it does not" do
    definition = definition()
    finished = definition.run.finished
    closed = Run.closed_creatures(definition)
    pool = Run.pool(definition) |> Enum.map(&hd/1)
    seqs = for seed <- 1..300, do: Run.draw(definition, seed).sequence
    counts = placed_counts()

    for {station, gather, main, needs} <- @stations do
      if gather in finished do
        # Open: drawn, played to its main objective, in the pool, its units placed and not closed.
        drawn = Enum.filter(seqs, &(gather in List.flatten(&1)))

        assert drawn != [], "#{station} (gather #{gather}) is never drawn in 300 runs"

        assert Enum.all?(drawn, fn seq -> main in List.flatten(seq) end),
               "#{station}: a drawn run plays its gather but not its main objective #{main}"

        assert gather in pool, "#{station}: its gather #{gather} is not in the run's pool"

        for {creature, count} <- needs do
          placed = Map.get(counts, creature, 0)

          assert placed >= count,
                 "#{station}: Creature2 #{creature} is placed #{placed} time(s) in the instance document, needs #{count}"

          refute creature in closed, "#{station} is open, but its Creature2 #{creature} is closed"
          assert creature in WinterfestStations.creature_ids(station)
        end
      else
        # Closed: never drawn, not in the pool, and its units are closed (the instance leaves them out).
        assert Enum.all?(seqs, fn seq ->
                 gather not in List.flatten(seq) and main not in List.flatten(seq)
               end),
               "#{station} is closed (not in run.finished) but a run draws it"

        refute gather in pool, "#{station} is closed but its gather #{gather} is in the pool"

        for {creature, _count} <- needs do
          assert creature in closed,
                 "#{station} is closed but its Creature2 #{creature} is not closed, so the instance places it"
        end
      end
    end
  end
end
