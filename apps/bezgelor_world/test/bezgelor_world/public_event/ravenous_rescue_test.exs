defmodule BezgelorWorld.PublicEvent.RavenousRescueTest do
  @moduledoc """
  A Ravenous Rescue (221) without a zone: what its definition places, the count that a DefendObjectiveUnit objective
  names as the number to keep alive (`PublicEvent`), and the ways the Ravenous take (`Scripts.RavenousRescue.way/3`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.Faction
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Scripts.RavenousRescue

  @citizens 811
  @ravenous 813
  @north {3496.0, -839.1, -2208.0}
  @north_east {3512.0, -839.1, -2226.0}
  @south {3496.0, -839.1, -2270.0}

  defp definition, do: Definitions.get(221)

  defp flat({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))

  defp at(point), do: %{position: point}

  # Where the captures have units of these creatures, within 400 m of the event.
  defp captured(ids) do
    {:ok, %{creature_spawns: spawns}} = BezgelorData.Store.get_creature_spawns(51)

    for %{creature_id: id, position: [x, y, z]} <- spawns,
        id in ids,
        flat({x, y, z}, definition().anchor) < 400.0,
        do: {x, y, z}
  end

  describe "the definition" do
    # What a player of either side may do to a unit of a creature: the zone's own rule.
    defp hostile?(player_faction, creature_id) do
      {:ok, creature} = BezgelorData.Store.get_creature_full(creature_id)

      Faction.units_hostile?(
        %{type: :player, faction: player_faction, reputation: %{}},
        %{type: :creature, faction: creature.factionId, creature_id: creature_id, vendor?: false}
      )
    end

    test "every Ravenous that counts can be fought by both sides, and no citizen by either" do
      d = definition()
      specs = fn map -> map |> Map.values() |> List.flatten() |> Enum.map(& &1.creature_id) end

      ravenous =
        specs.(d.phase_spawns) ++
          specs.(Map.delete(d.objective_spawns, @citizens)) ++ d.credit[@ravenous].kill

      for id <- Enum.uniq(ravenous), {side, faction} <- [Dominion: 166, Exile: 167] do
        assert hostile?(faction, id), "#{side} players cannot hurt #{id}"
      end

      # The Ravenous Mordesh that stand about Celestion, which the event counted before, are at peace with everybody.
      refute hostile?(166, 52_374) or hostile?(167, 52_374)

      for spec <- d.objective_spawns[@citizens],
          {side, faction} <- [Dominion: 166, Exile: 167] do
        refute hostile?(faction, spec.creature_id), "#{side} players can hurt #{spec.creature_id}"
      end

      assert d.units == [] and d.spawns == []
    end

    test "only units an event brings to be kept alive are kept from the players' hits" do
      assert Definitions.defended_creatures() == MapSet.new(33_179..33_182)
      # A unit of the same event that is to be killed is not among them.
      assert hostile?(166, 32_843) and hostile?(167, 32_843)
    end

    test "the objective counts the Ravenous that come and those the captures have in the streets" do
      d = definition()

      come =
        for spec <- d.phase_spawns |> Map.values() |> List.flatten(),
            reduce: 0,
            do: (n -> n + spec.count)

      # They are the zone's own units, inside the event's area and out of the citizens' way.
      there = captured(d.credit[@ravenous].kill)
      assert length(there) == 9
      assert Enum.all?(there, &(flat(&1, d.anchor) < d.radius))

      for place <- [@north, @north_east, @south], position <- there do
        assert flat(position, place) > 25.0
      end

      assert d.counts[@ravenous] == come + length(there)
      assert Map.keys(d.phase_spawns) |> Enum.sort() == Enum.to_list(1..RavenousRescue.waves())

      needed = Enum.find(Data.template(221).objectives, &(&1.id == @citizens)).count
      assert needed == 5
      assert d.objective_spawns[@citizens] |> Enum.map(& &1.count) |> Enum.sum() > needed
    end

    test "each wave comes through the gate that is named: beside its captured controls, which the area holds" do
      d = definition()
      # North to south, as the script takes them in turn.
      controls = [32_416] |> captured() |> Enum.sort_by(&elem(&1, 2), :desc)
      assert length(controls) == 3
      gates = Enum.zip([:north, :central, :south], controls)
      {ax, _, az} = d.anchor
      assert map_size(d.phase_spawns) == 9

      for {n, specs} <- d.phase_spawns, %{offset: {ox, _, oz}} <- specs do
        control = Keyword.fetch!(gates, RavenousRescue.gate(n))
        assert flat({ax + ox, 0.0, az + oz}, control) < 20.0, "wave #{n} is not at its gate"
        assert flat(d.anchor, control) < d.radius
      end
    end

    test "the last wave comes with time left to beat it" do
      hold = Enum.find(Data.template(221).objectives, &(&1.id == 815)).failure_ms
      assert (RavenousRescue.waves() - 1) * RavenousRescue.wave_ms() <= hold - 60_000
    end
  end

  describe "a DefendObjectiveUnit objective" do
    defp defending(units) do
      {e, _} = PublicEvent.new(Data.template(221), definition(), 0)
      {e, _} = PublicEvent.activate(e, @citizens, 0)

      for guid <- 1..units, reduce: e do
        e ->
          elem(PublicEvent.add_unit(e, guid, @citizens, %{creature_id: 33_179, spawned: true}), 0)
      end
    end

    defp lose(e, guid), do: elem(PublicEvent.unit_killed(e, guid, 33_179, [], nil, 1_000), 0)

    test "with a count is lost when fewer than that many are left, and counts those alive" do
      e = defending(8)
      assert e.objectives[@citizens].count == 8

      e = Enum.reduce(1..3, e, &lose(&2, &1))
      assert %{status: :active, count: 5} = e.objectives[@citizens]
      assert e.status == :active

      e = lose(e, 4)
      assert %{status: :failed, count: 4} = e.objectives[@citizens]
      assert e.status == :failure
    end

    test "loses a unit nobody killed too, while a kill objective's unit nobody killed counts for nobody" do
      e = Enum.reduce(1..3, defending(8), &elem(PublicEvent.unit_lost(&2, &1, 1_000), 0))
      assert %{status: :active, count: 5} = e.objectives[@citizens]

      {e, _} = PublicEvent.add_unit(e, 50, nil, %{creature_id: 32_843, spawned: true})
      assert {^e, []} = PublicEvent.unit_lost(e, 50, 1_000)
      assert {^e, []} = PublicEvent.unit_lost(e, 99, 1_000)

      {e, _} = PublicEvent.unit_lost(e, 4, 1_000)
      assert %{status: :failed, count: 4} = e.objectives[@citizens]
      assert e.status == :failure
    end

    test "that never had that many units is lost with its last one, as before" do
      e = defending(2) |> lose(1)
      assert %{status: :active, count: 1} = e.objectives[@citizens]
      assert lose(e, 2).objectives[@citizens].status == :failed
    end
  end

  describe "the way of a Ravenous" do
    test "leads from each gate to the citizens nearest to it, and ends beside them" do
      everywhere = Enum.map([@north, @north_east, {3512.0, -839.1, -2252.0}, @south], &at/1)

      for {gate, place} <- [
            {{3610.0, -844.2, -2180.0}, @north},
            {{3626.0, -844.2, -2234.0}, @north_east},
            {{3618.0, -844.2, -2276.0}, @south}
          ] do
        way = RavenousRescue.way(gate, everywhere, 7)
        assert length(way) >= 4
        assert flat(List.last(way), place) < 2.1
      end
    end

    test "goes on round the square when a place has nobody left" do
      way = RavenousRescue.way({3497.0, -839.1, -2209.0}, [at(@south)], 3)
      # North, north-east, south-east, south: the straight line is walled off.
      assert [{3512.0, _, -2226.0}, {3512.0, _, -2252.0}, last] = Enum.take(way, -3)
      assert flat(last, @south) < 2.1
    end

    test "does not turn back to a point it has passed, and there is none without citizens" do
      # On the street between the third and the fourth point from the north gate, nearer to the third.
      [first | _] = RavenousRescue.way({3525.0, -844.0, -2202.8}, [at(@north)], 0)
      assert {3518.0, _, -2208.0} = first
      assert RavenousRescue.way(@north, [], 0) == []
    end
  end
end
