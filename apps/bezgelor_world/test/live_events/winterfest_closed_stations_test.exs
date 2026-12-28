defmodule BezgelorWorld.LiveEvents.WinterfestClosedStationsTest do
  @moduledoc """
  The SuperMall's closed stations (public event 679, world 3094): every station the run does not
  finish is closed, whether it is one of `run.stations` or not, and a closed station is inert.

  What is closed is read from the definition: the stations of `run.stations` and of `run.units` that
  `run.finished` does not name. Their creatures are the ids their objectives credit or cast at, and the
  units the definition ties to them (`run.units`). The test:

    * the draw never picks a closed station: over 500 seeds, after a loss (`draw_again`), and for a
      player who joins a run late;
    * walking into each closed station's area finds none of its creatures standing there, unit by
      unit, and the event does not change;
    * an open station's creatures are not closed, and they stand;
    * the medal thresholds are reachable with the finished stations and the Main Event.

  The creatures of a closed station are computed here from the definition, not with the code under
  test, and checked against `PublicEvent.Run.closed_creatures/1`.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.Instances
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}
  alias BezgelorWorld.Scripts.Winterfest.Batteries
  alias BezgelorWorld.Script.Context

  @mall 3094
  @event 679
  @entry 47_085
  @seeds 500
  # A fixed sample of players' seeds for the late-joiner case (a run is a seed).
  @late_seeds [3, 17, 101, 256, 999, 1234, 4321, 7777, 9001, 31_337]

  defp definition, do: Definitions.get(@event)

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  # The run while it is going: only the running events, not the last finished one.
  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  # Every objective's state while the run goes, as a list the test can compare and diff.
  defp states(zone) do
    case running(zone) do
      nil -> []
      e -> Enum.map(e.objective_states, &Map.take(&1, [:id, :status, :count]))
    end
  end

  # -- the closed stations, read from the definition ----------------------------------------

  # Every station id the definition knows: the groups of `run.stations` and the stations of `run.units`.
  defp all_station_ids(definition) do
    from_groups = for group <- definition.run.stations, do: Run.station_id(definition, group)
    Enum.uniq(from_groups ++ Map.keys(definition.run.units || %{}))
  end

  defp closed_station_ids(definition),
    do: Enum.reject(all_station_ids(definition), &(&1 in definition.run.finished))

  # The groups of `run.stations` a station is (none for a station that is not in the pool).
  defp closed_groups(definition) do
    for group <- definition.run.stations,
        Run.station_id(definition, group) in closed_station_ids(definition),
        do: group
  end

  defp steps_of(groups), do: groups |> Enum.flat_map(&List.flatten/1) |> Enum.uniq()

  # A group's objectives with those they open beside and succeed with.
  defp objectives_of(definition, group) do
    own = List.flatten(group)

    own ++
      Enum.flat_map(own, fn o ->
        Map.get(definition.alongside || %{}, o, []) ++
          Map.get(definition.succeed_with || %{}, o, [])
      end)
  end

  # The Creature2 ids a group's objectives use: what they credit (activate, kill) and cast at.
  defp creatures_of_group(definition, group) do
    for o <- objectives_of(definition, group),
        c <- credit_creatures(definition, o) ++ ability_creatures(definition, o),
        uniq: true,
        do: c
  end

  defp credit_creatures(definition, o) do
    credit = Map.get(definition.credit || %{}, o, %{})
    Map.get(credit, :activate, []) ++ Map.get(credit, :kill, [])
  end

  defp ability_creatures(definition, o),
    do: Map.get(Map.get(definition.abilities || %{}, o, %{}), :creatures, [])

  # A closed station's creatures: its groups' and the units tied to it.
  defp closed_creatures_of(definition, station) do
    groups = Enum.filter(closed_groups(definition), &(Run.station_id(definition, &1) == station))
    tied = Map.get(definition.run.units || %{}, station, [])
    Enum.uniq(Enum.flat_map(groups, &creatures_of_group(definition, &1)) ++ tied)
  end

  # Every closed station's creatures, as the test derives them.
  defp closed_creatures(definition),
    do:
      closed_station_ids(definition)
      |> Enum.flat_map(&closed_creatures_of(definition, &1))
      |> Enum.uniq()

  # -- the draw -----------------------------------------------------------------------------

  # One test per closed station. The list is pinned (a literal), not read from the data, so that a
  # station put back into run.finished fails its own test instead of dropping out of the list.
  @closed_stations [4526, 4562, 4615, 4574, 4616, 4575, 4618, 4573]

  for station <- @closed_stations do
    test "closed station #{station} is a no-op: not finished, never drawn, its units absent" do
      definition = definition()
      station = unquote(station)

      assert station not in definition.run.finished,
             "closed station #{station} is in run.finished, so the run plays it"

      groups = for g <- definition.run.stations, Run.station_id(definition, g) == station, do: g
      steps = groups |> steps_of() |> Enum.uniq()

      for seed <- 1..@seeds do
        drawn = Run.draw(definition, seed).sequence |> List.flatten()
        refute Enum.any?(steps, &(&1 in drawn)), "seed #{seed} draws closed station #{station}"
      end

      pool = definition |> Run.pool() |> List.flatten()
      refute station in pool, "closed station #{station} is in the pool"
    end
  end

  test "the definition has closed stations to test" do
    closed = closed_station_ids(definition())

    assert closed != [],
           "every station is finished: this test has nothing closed to check (finished #{inspect(definition().run.finished)})"
  end

  test "the test's closed creatures are the code's: Run.closed_creatures/1 agrees with the definition" do
    definition = definition()

    assert Run.closed_creatures(definition) |> Enum.sort() ==
             closed_creatures(definition) |> Enum.sort()
  end

  test "a run never draws a closed station: over #{@seeds} seeds, after a loss, and for a late joiner" do
    definition = definition()

    # (`run.units` also names units of stations that are open)
    tied = Map.keys(definition.run.units || %{}) -- definition.run.finished
    closed = Enum.uniq(steps_of(closed_groups(definition)) ++ tied)

    assert closed != []

    for seed <- 1..@seeds do
      drawn = Run.draw(definition, seed)

      assert Enum.filter(List.flatten(drawn.sequence), &(&1 in closed)) == [],
             "seed #{seed} plays closed steps #{inspect(Enum.filter(List.flatten(drawn.sequence), &(&1 in closed)))}"

      # The run after this one, after a loss or a win: the redraw draws from the same pool.
      for plays <- 1..3 do
        again = Run.draw_again(definition, drawn, plays)

        assert Enum.filter(List.flatten(again.sequence), &(&1 in closed)) == [],
               "seed #{seed}, redraw #{plays}, plays closed steps"
      end
    end

    # A player who joins a run already started: the run's sequence is the drawn one.
    for seed <- @late_seeds do
      drawn = Run.draw(definition, seed)
      {e, _out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)

      late = %{
        guid: 0x2000_0100 + seed,
        character_id: 9_100 + seed,
        name: "Late",
        class: 1,
        path: 0,
        level: 20
      }

      {e, _} = PublicEvent.join(e, late, 1)

      assert Enum.filter(List.flatten(e.definition.sequence), &(&1 in closed)) == [],
             "seed #{seed}: a late joiner's run plays closed steps"
    end
  end

  # -- the zone -----------------------------------------------------------------------------

  describe "walking into each closed station's area, unit by unit" do
    setup do
      BezgelorWorld.SuperMallOpen.open()
      Stations.check!()
      :ok
    end

    test "finds none of its creatures standing, for every closed station, and the event does not change" do
      definition = definition()
      stations = closed_station_ids(definition)

      # The placed units of each closed station, from the instance document (not from the code).
      placed =
        for station <- stations,
            creature <- closed_creatures_of(definition, station),
            spawn <- Instances.spawns(Instances.for_world(@mall), :normal),
            spawn.creature_id == creature,
            do: {station, spawn}

      # Last One in Stock is not in the pool (`run.stations`) and is closed by the definition's units: its
      # unit must be placed for the walk to test it.
      refute Enum.any?(definition.run.stations, &(Run.station_id(definition, &1) == 4618))

      assert Enum.any?(placed, &match?({4618, _}, &1)),
             "Last One in Stock has no placed unit to test"

      zone =
        start_zone(
          world_id: @mall,
          instance_id: 4_304,
          scripts: Stations.zone_scripts(),
          instance: %{kind: :expedition, difficulty: 0, defeated: []}
        )

      player =
        enter(zone, connection(), id: 975_900_002, position: wl(@entry), character: [level: 20])

      assert eventually(fn -> running(zone) != nil end, 8_000) ||
               flunk("the arrival did not start event #{@event}")

      before = states(zone)

      for {station, spawn} <- placed do
        {x, y, z} = spawn.position
        move(zone, player, {x, y, z})

        standing =
          for unit <- creatures_of(zone, spawn.creature_id, {x, y, z}, 3.0),
              unit.ai.state != :dead,
              do: unit.entity.guid

        assert standing == [],
               "closed station #{station}: creature #{spawn.creature_id} (#{spawn.id}) stands at " <>
                 "#{inspect({x, y, z})}, so a player can use it"
      end

      assert states(zone) == before,
             "walking through the closed stations changed the event: #{inspect(states(zone) -- before)}"

      for group <- closed_groups(definition), o <- objectives_of(definition, group) do
        status = (objective(zone, o) || %{})[:status]

        assert status in [nil, :inactive],
               "closed objective #{o} (station #{Run.station_id(definition, group)}) is #{inspect(status)}"
      end

      # Non-vacuous: the document places closed creatures to walk to.
      assert placed != [], "the instance places none of the closed stations' creatures"
    end

    test "an open station's creatures are not closed, and they stand where the document places them" do
      definition = definition()
      finished = definition.run.finished
      closed = Run.closed_creatures(definition)

      open_creatures =
        for(
          group <- definition.run.stations,
          Run.station_id(definition, group) in finished,
          creature <- creatures_of_group(definition, group),
          do: creature
        ) ++
          for {station, ids} <- definition.run.units || %{},
              station in finished,
              id <- ids,
              do: id

      open_creatures = Enum.uniq(open_creatures)
      assert open_creatures != []

      assert Enum.filter(open_creatures, &(&1 in closed)) == [],
             "open creatures are closed: #{inspect(Enum.filter(open_creatures, &(&1 in closed)))}"

      zone =
        start_zone(
          world_id: @mall,
          instance_id: 4_305,
          scripts: Stations.zone_scripts(),
          instance: %{kind: :expedition, difficulty: 0, defeated: []}
        )

      player =
        enter(zone, connection(), id: 975_900_003, position: wl(@entry), character: [level: 20])

      assert eventually(fn -> running(zone) != nil end, 8_000) ||
               flunk("the arrival did not start event #{@event}")

      placed_open =
        for creature <- open_creatures,
            spawn <- Instances.spawns(Instances.for_world(@mall), :normal),
            spawn.creature_id == creature,
            do: spawn

      # Every open creature the document places stands at its first placement.
      for creature <- open_creatures,
          spawn <- Enum.take(Enum.filter(placed_open, &(&1.creature_id == creature)), 1) do
        {x, y, z} = spawn.position
        move(zone, player, {x, y, z})

        standing = creatures_of(zone, creature, {x, y, z}, 5.0)

        assert standing != [],
               "open creature #{creature} (#{spawn.id}) does not stand at #{inspect({x, y, z})}"
      end

      assert placed_open != [], "the document places none of the open stations' creatures"
    end
  end

  # -- the closed-station unit cases ----------------------------------------------------------

  test "a closed station's data (its batteries boost) does nothing when the station never opened" do
    # Batteries (4562) is closed here. Its finish hook is a no-op for a run in which it was never open.
    assert {[], _state} =
             Batteries.on_public_event_finish(@event, :succeeded, %Context{state: nil})

    assert {[], _state} = Batteries.on_public_event_finish(@event, :reset, %Context{state: nil})
  end

  # -- the sharing rule (a fixture: the data has no station sharing a creature with a closed one) ----

  # Shop (4603) is the station the owner has not yet decided: removing it from run.finished must close it
  # everywhere, and a run must still draw only the open stations and still reach its Main Event and reward.
  test "with Shop removed from run.finished, a run draws only open stations and still pays" do
    base = definition()
    shop = 4603

    assert shop in base.run.finished,
           "Shop (#{shop}) is no longer in run.finished; this test needs it open first"

    without = %{base | run: %{base.run | finished: List.delete(base.run.finished, shop)}}
    open = without.run.finished
    refute shop in open

    seqs = for seed <- 1..@seeds, do: Run.draw(without, seed).sequence

    for seq <- seqs do
      steps = List.flatten(seq)
      refute shop in steps, "a run with Shop closed draws it: #{inspect(seq)}"
    end

    pool = Run.pool(without) |> Enum.map(&hd/1)
    assert pool != [], "no station is left to draw"
    assert shop not in pool, "Shop is closed but is in the run's pool"

    for group <- without.run.stations,
        Run.station_id(without, group) not in open,
        do: refute(Run.station_id(without, group) in pool)

    main = without.run.main_event_objective

    assert Enum.all?(seqs, fn seq -> main in List.flatten(seq) end),
           "a run with Shop closed does not reach the Main Event #{main}"

    assert without.run.reward == base.run.reward,
           "closing Shop changed the reward: #{inspect(without.run.reward)}"
  end

  test "a creature an open station uses stays open even when a closed station uses it too" do
    fixture = %{
      run: %{
        stations: [[[1], [10]], [[2], [20]]],
        finished: [1],
        units: %{}
      },
      credit: %{10 => %{kill: [500]}, 20 => %{kill: [500, 600]}},
      abilities: %{},
      alongside: %{},
      succeed_with: %{}
    }

    assert Run.closed_creatures(fixture) == [600],
           "the shared creature 500 must stay open: #{inspect(Run.closed_creatures(fixture))}"
  end

  test "the medal thresholds are reachable with the finished stations and the Main Event" do
    definition = definition()
    drawn = Run.draw(definition, 1)
    {e, _out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)
    [bronze, silver, gold] = PublicEvent.run_thresholds(e)

    main = get_in(definition, [:run, :main_event_objective])

    closed =
      closed_groups(definition)
      |> steps_of()
      |> Enum.flat_map(&[&1 | Map.get(definition.alongside || %{}, &1, [])])

    offers = definition.offers || %{}

    # What the run offers: its steps, the objectives they open beside, its bonuses and what those offer
    # (the set PublicEvent.run_thresholds sums), without the Main Event's own points.
    steps = drawn.sequence |> List.flatten() |> Enum.uniq()
    beside = Enum.flat_map(steps, &Map.get(definition.alongside || %{}, &1, []))
    ids = Enum.uniq(steps ++ beside)

    ids =
      Enum.uniq(ids ++ Enum.flat_map(ids, &Map.get(offers, &1, [])) ++ (definition.bonus || []))

    offered = Enum.reject(ids, &(&1 == main))

    points = fn id ->
      case e.objectives[id] do
        %{def: %{medal_points: n}} when is_integer(n) -> n
        _ -> 0
      end
    end

    may_fail = definition.may_fail || []
    total = points.(main) + Enum.sum(Enum.map(offered, points))
    reachable = points.(main) + Enum.sum(for id <- offered, id not in may_fail, do: points.(id))
    may = Enum.sum(for id <- offered, id in may_fail, do: points.(id))

    IO.puts(
      "[closed-stations] finished #{inspect(definition.run.finished)}; drawn #{length(drawn.stations)} stations; " <>
        "main #{main} = #{points.(main)}; offered #{length(offered)} objectives = #{total - points.(main)} points " <>
        "(may fail #{may}); thresholds bronze #{bronze} silver #{silver} gold #{gold}; reachable #{reachable}"
    )

    assert Enum.reject(offered, &(&1 in closed)) == offered,
           "the run offers closed objectives: #{inspect(Enum.filter(offered, &(&1 in closed)))}"

    # Gold is every point the open stations offer (the thresholds sum what the drawn run offers, so
    # nothing of a closed station counts); bronze must not need the optional or timed points.
    assert gold <= total,
           "gold #{gold} counts #{gold - total} points the open stations do not offer"

    assert bronze <= reachable,
           "bronze #{bronze} needs timed or optional points (reachable without them: #{reachable})"
  end
end
