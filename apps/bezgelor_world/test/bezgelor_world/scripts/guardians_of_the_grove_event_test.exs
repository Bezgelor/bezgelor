defmodule BezgelorWorld.Scripts.GuardiansOfTheGroveEventTest do
  @moduledoc """
  Guardians of the Grove (public event 523, Blighthaven): the battle for the Tree of Life and the daily quest 9200 that asks for it. Before the
  event was built the quest could be taken and never finished: nothing started the event, and its one objective (17625) is a script's.

  The rounds take eight minutes each in play; the tests end a phase by its own timer's objective, as `/c event advance` does.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.PublicEvents, as: EventData
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.GuardiansOfTheGrove
  alias BezgelorWorld.Scripts.GuardiansOfTheGrove.{Battle, Defenders, Fight, Grow, Plan}

  @moduletag timeout: 400_000

  @event 523
  @quest 9200
  @battle "GuardiansOfTheGrove.Battle"
  @tree_starter 56_145
  @starter_at {3603.77, -931.35, -5649.13}
  @drusera 56_107
  @drusera_at {3309.25, -974.59, -5769.03}
  @seed_group 8405
  # Spell4Base: the Warrior's Kick, and the Medic's Mending Probes (a heal every 2 s for 12 s on the allies round the Medic).
  @kick 38_017
  @mending_probes 25_530
  # The seed's bars (ActionBarSet slot 7): Offensive, Defensive and Special Sproutling from the first button on.
  @bar_slot 7

  # Carries out what a test hands it, as any script of the zone would.
  defmodule Driver do
    use BezgelorWorld.Script, map: 0, name: "GroveDriver"

    @impl true
    def on_signal(:run, actions, _ctx), do: actions
  end

  defp scripts do
    [
      {:map, :all, GuardiansOfTheGrove, nil},
      {:map, :all, Driver, nil},
      {:public_event, [@event], Battle, nil},
      {:spell, Grow.__script__().ids, Grow, nil}
    ]
  end

  # The event alone, on an empty map, with one player of level 50 by the tree.
  defp battle(_context) do
    zone = start_zone(scripts: scripts(), public_events: [Definitions.get(@event)])

    player =
      enter(zone, connection(),
        position: Plan.centre(),
        character: [level: 50],
        health: 5_000_000
      )

    assert activity(zone, {:start, @event, :gm}) == :ok
    assert eventually(fn -> event(zone).members == 1 end, 5_000), "in the event"
    %{zone: zone, player: player}
  end

  # The event's summary: the running one's, or that of the last one that ended.
  defp event(zone), do: public_events(zone)[@event]
  defp objective(zone, id), do: Enum.find(event(zone).objective_states, &(&1.id == id))
  defp status(zone, id), do: objective(zone, id).status
  defp phase(zone), do: script_state(zone, @battle).phase

  defp living(zone, creature_id) do
    zone
    |> creatures_of(creature_id, Plan.centre(), 400.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end

  defp seeds(zone), do: creatures_of(zone, Plan.seed(), Plan.centre(), 400.0)

  defp sproutlings(zone),
    do: Enum.flat_map([:offensive, :defensive, :special], &living(zone, Plan.sproutling(&1)))

  defp strain(zone), do: Enum.flat_map(Plan.strain_kinds(), &living(zone, Plan.strain(&1)))

  # A phase ends when its timer's objective is done.
  defp done(zone, objective), do: assert(activity(zone, {:advance, @event, objective, 1}) == :ok)
  defp turn(zone), do: trigger(zone, @battle, :on_timer, [:tick, nil])
  defp run(zone, actions), do: trigger(zone, "GroveDriver", :on_signal, [:run, actions])
  defp kill(zone, units), do: run(zone, for(u <- units, do: {:kill, u.entity.guid}))

  defp plant(zone, player, form, count) do
    for seed <- zone |> seeds() |> Enum.take(count),
        do:
          trigger(zone, @battle, :on_signal, [
            :grow,
            %{player: player, form: form, targets: [seed.entity.guid]}
          ])
  end

  # A player walks up to a unit of the Strain, kicks it and goes on striking it for so many turns of the battle.
  defp strike(zone, player, %{entity: %{guid: guid, position: position}}, turns \\ 1) do
    Instance.player_moved(zone, player, position, nil)

    Instance.cast_spell(zone, player, %{
      spell4_base_id: @kick,
      target_id: guid,
      client_cast_id: System.unique_integer([:positive])
    })

    hurt(zone, player, guid, turns)
  end

  # Damage of a player's on a unit in so many turns, without a cast of theirs: what an effect on them does to an attacker.
  defp hurt(zone, player, guid, turns) do
    for _ <- 1..turns do
      damage(zone, guid, player, 1_000)
      turn(zone)
    end
  end

  # A player takes half the health of these units and dies: the units as they were then, and once they are out of the fight.
  defp wound_and_die(zone, player, [%{entity: %{position: position}} | _] = units) do
    Instance.player_moved(zone, player, position, nil)
    guids = Enum.map(units, & &1.entity.guid)
    here = fn -> Enum.map(guids, &Instance.get_creature(zone, &1)) end

    for unit <- units, do: damage(zone, unit.entity.guid, player, div(unit.entity.max_health, 2))
    before = here.()
    run(zone, [{:hurt, player, 50_000_000, nil}])

    assert eventually(
             fn -> Enum.all?(here.(), &(&1.ai.state not in [:combat, :evade])) end,
             60_000
           ),
           "home again"

    {before, here.()}
  end

  # The turns a character has fought or healed in (`turns`, seeds among them, in code that does not count these by themselves).
  defp fights(zone, character) do
    defenders = script_state(zone, @battle).defenders
    defenders |> Map.get(:fights, defenders.turns) |> Map.get(character, 0)
  end

  # One more player in the grove, by the tree.
  defp join(zone, id, position \\ Plan.centre()) do
    enter(zone, connection(),
      id: id,
      position: position,
      character: [level: 50],
      health: 5_000_000
    )
  end

  # Whose quest step was counted, in order.
  defp counted(zone),
    do: for({_, {:advance_objective, guid, 17_625, 1}} <- actions(zone), do: guid)

  # -- the plan ---------------------------------------------------------------------------------------

  describe "the plan" do
    test "places four seeds and four primals in each quadrant, none on another" do
      for places <- [Plan.seeds(), Plan.primals()] do
        assert length(places) == 16

        assert places
               |> Enum.frequencies_by(fn {{quadrant, _}, _} -> quadrant end)
               |> Map.values() == [4, 4, 4, 4]
      end

      points = for {_, at} <- Plan.seeds() ++ Plan.primals(), do: at
      for a <- points, b <- points, a != b, do: assert(Fight.dist(a, b) > 3.0)
    end

    test "brings the Strain from outside the quadrants, from both sides, and stops it beside its quadrant" do
      for quadrant <- Plan.quadrants() do
        centre = Plan.quadrant_centre(quadrant)
        [left | _] = Plan.approach(quadrant, 0)
        [right | _] = Plan.approach(quadrant, 1)
        assert Fight.dist(left, centre) > 85.0 and Fight.dist(right, centre) > 85.0
        assert Fight.dist(left, right) > 170.0

        for i <- 0..8,
            do: assert(quadrant |> Plan.approach(i) |> List.last() |> Fight.dist(centre) < 20.0)

        assert quadrant |> Plan.construct_path() |> List.last() |> Fight.dist(centre) < 12.0
      end
    end

    test "scales with the players" do
      all = Plan.quadrants()

      count = fn members ->
        Plan.wave(1, 2, members, all) |> Enum.map(fn {_, kinds} -> length(kinds) end)
      end

      assert count.(1) == [2]
      assert count.(4) == [2]
      assert count.(5) == [2, 1]
      assert count.(10) == [2, 2, 1]
      assert count.(20) == [3, 3, 2, 2]
      assert count.(40) == [5, 5, 5, 4]
      assert count.(100) == [8, 8, 8, 8]

      full = BezgelorWorld.CreatureProperties.max_health(Plan.strain(:breaker), 50)
      assert Plan.breaker_health(20) == full
      assert Plan.breaker_health(40) == full
      assert Plan.breaker_health(10) == round(full / 2)
      assert Plan.breaker_health(1) == round(full * 0.15)

      anti_primals = fn members -> members |> Plan.anti_primals() |> Keyword.values() end
      assert anti_primals.(1) == [1, 0, 0, 0]
      assert anti_primals.(2) == [1, 1, 0, 0]
      assert anti_primals.(5) == [1, 1, 1, 1]
      assert anti_primals.(6) == [2, 1, 1, 1]
      assert anti_primals.(20) == [4, 4, 4, 4]
      assert anti_primals.(40) == [4, 4, 4, 4]
    end

    # One more player never makes a leap of it: a leap was a group that lost where one smaller and one larger won.
    test "one player more is one unit more at most, spread evenly over the quadrants" do
      waves =
        for members <- 1..40 do
          for {_, kinds} <- Plan.wave(1, 2, members, Plan.quadrants()), do: length(kinds)
        end

      for units <- waves, do: assert(Enum.max(units) - Enum.min(units) <= 1, inspect(units))

      for {fewer, more} <- Enum.zip(waves, tl(waves)) do
        assert (Enum.sum(more) - Enum.sum(fewer)) in 0..1, inspect({fewer, more})
        assert (length(more) - length(fewer)) in 0..1, inspect({fewer, more})
        assert Enum.max(more) - Enum.max(fewer) <= 1, inspect({fewer, more})
      end

      for {fewer, more} <- Enum.zip(1..39, 2..40) do
        total = fn members -> members |> Plan.anti_primals() |> Keyword.values() |> Enum.sum() end
        assert (total.(more) - total.(fewer)) in 0..1
      end
    end

    test "sends a wave only against a quadrant that still has a primal, and one Grove-Breaker at most" do
      for n <- 1..3, k <- 1..Plan.waves_per_round(), members <- [1, 10, 20, 40] do
        wave = Plan.wave(n, k, members, [:red, :blue])
        assert wave != [] and Enum.all?(wave, fn {quadrant, _} -> quadrant in [:red, :blue] end)
        assert wave |> Enum.flat_map(&elem(&1, 1)) |> Enum.count(&(&1 == :breaker)) <= 1
      end
    end

    test "names the client's own objectives" do
      ids = EventData.template(@event).objectives |> MapSet.new(& &1.id)

      for n <- 1..Plan.last_round() do
        for {key, id} <- Plan.objectives(n),
            key not in [:call, :build],
            do: assert(id in ids, "#{key} #{id}")

        for quadrant <- Plan.quadrants(), do: assert(Plan.health_bar(n, quadrant) in ids)
      end

      assert Enum.map(Plan.quadrants(), &Plan.health_bar(3, &1)) == [2647, 2648, 2649, 2650]
      # The final attack phase was taken out of the game (patch 2015-09-29).
      refute Map.has_key?(Plan.objectives(3), :attack)
    end

    test "gives the medal by the Special Sproutlings that stand" do
      medal = fn specials ->
        PublicEvent.tier(%PublicEvent{thresholds: Plan.thresholds(specials)}, Plan.points())
      end

      assert Enum.map([0, 8, 9, 12, 13, 16], medal) == [1, 1, 2, 2, 3, 3]
    end
  end

  # -- a turn of the fight ------------------------------------------------------------------------------

  describe "a turn of the fight" do
    defp unit(guid, x, more),
      do: Map.merge(%{guid: guid, position: {x / 1, 0.0, 0.0}, quadrant: :green}, Map.new(more))

    defp foe(guid, x, kind, more \\ []) do
      unit(
        guid,
        x,
        [
          kind: kind,
          creature_id: Plan.strain(kind),
          max_health: 1_000,
          busy?: false,
          walking?: false
        ] ++ more
      )
    end

    defp field(more),
      do:
        Map.merge(
          %{strain: [], sproutlings: [], primals: [], constructs: [], anti_primals: []},
          Map.new(more)
        )

    test "a striker goes for the primals, a shambler for the sproutlings" do
      field =
        field(
          strain: [foe(1, 0, :striker), foe(2, 0, :shambler)],
          primals: [unit(10, 40, [])],
          sproutlings: [unit(20, -40, form: :special)]
        )

      turn = Fight.turn(field)
      assert turn.hits == %{}
      assert [{1, {37.5, _, _}, striker_pace}, {2, {-37.5, _, _}, _}] = turn.moves
      assert_in_delta striker_pace, 7.0 * 0.95, 0.01

      # Under way they are not sent again; one that stands where it stood is.
      moved = %{field | strain: [foe(1, 10, :striker), foe(2, 0, :shambler)]}
      assert [{2, _, _}] = Fight.turn(moved, turn.orders).moves
    end

    test "in reach it strikes with three quarters of its AssaultRating" do
      field = field(strain: [foe(1, 0, :striker)], primals: [unit(10, 3, [])])
      assert Fight.turn(field).hits == %{10 => Plan.blow(Plan.strain(:striker))}
      rating = BezgelorWorld.CreatureProperties.property(Plan.strain(:striker), 50, 35)
      assert_in_delta Plan.blow(Plan.strain(:striker)), rating * 0.75, 1
    end

    test "one that fights a player or is still walking in leaves the grove alone" do
      field =
        field(
          strain: [foe(1, 0, :striker, busy?: true), foe(2, 0, :striker, walking?: true)],
          primals: [unit(10, 3, [])]
        )

      assert %{hits: hits, moves: [], hunts: []} = Fight.turn(field)
      assert hits == %{}
    end

    test "a hunter looks for a player, and so does one that has nothing left in its quadrant" do
      field =
        field(
          strain: [foe(1, 0, :sniper), foe(2, 0, :striker)],
          primals: [Map.put(unit(10, 3, []), :quadrant, :red)]
        )

      assert Fight.turn(field).hunts == [1, 2]
    end

    test "the nearest sproutling's aura works on a unit, and only that one's" do
      offensive = unit(20, 5, form: :offensive)
      defensive = unit(21, 15, form: :defensive)
      primals = [unit(10, 100, [])]

      # 5 % of the maximum health, a unit that fights a player too
      field =
        field(
          strain: [foe(1, 0, :striker, busy?: true)],
          sproutlings: [offensive, defensive],
          primals: primals
        )

      assert Fight.turn(field).hits == %{1 => 50}

      # half the speed
      field =
        field(
          strain: [foe(1, 12, :striker)],
          sproutlings: [unit(20, 40, form: :offensive), defensive],
          primals: primals
        )

      assert %{hits: hits, moves: [{1, _, pace}]} = Fight.turn(field)
      assert hits == %{}
      assert_in_delta pace, 7.0 * 0.95 / 2, 0.01

      # neither out of 20 m, and nothing from a Special Sproutling
      field =
        field(
          strain: [foe(1, 0, :striker)],
          sproutlings: [unit(20, 21, form: :offensive), unit(22, 2, form: :special)],
          primals: primals
        )

      assert Fight.turn(field).hits == %{}
    end

    test "what stands for the grove leaves a unit of the Strain its last 15 %, and can fall itself" do
      whole = %{health: 1_000, max_health: 1_000}
      assert Fight.left(whole, 50, :strain) == 950
      assert Fight.left(whole, 5_000, :strain) == 150
      # (one the players have brought lower stays there)
      assert Fight.left(%{whole | health: 100}, 50, :strain) == 100
      assert Fight.left(whole, 400, :grove) == 600
      assert Fight.left(whole, 5_000, :grove) == 0
    end

    test "a construct goes to the nearest of the Strain or of its Anti-Primals and strikes it" do
      defender =
        Map.merge(unit(30, 0, []), %{creature_id: Plan.construct(:defender), walking?: false})

      assert [{30, _, _}] =
               Fight.turn(field(constructs: [defender], strain: [foe(1, 30, :sniper)])).moves

      assert Fight.turn(field(constructs: [defender], anti_primals: [unit(40, 3, [])])).hits == %{
               40 => Plan.blow(Plan.construct(:defender))
             }

      assert Fight.turn(
               field(constructs: [%{defender | walking?: true}], anti_primals: [unit(40, 3, [])])
             ).hits == %{}
    end
  end

  # -- who takes part -------------------------------------------------------------------------------------------

  describe "who takes part" do
    # `threat` on the list of unit 1 after each turn, two seconds apart, of a player who casts in each of them.
    defp fought(defenders, turns) do
      Enum.reduce(Enum.with_index(turns), defenders, fn {threat, i}, defenders ->
        {defenders, _} = Defenders.fought(defenders, threat, [], %{7 => i * 2_000}, i * 2_000)
        defenders
      end)
    end

    test "a turn's fight is threat that has grown; to be attacked is none" do
      opening = BezgelorCore.AI.opening_threat()
      new = Defenders.new()
      casts = %{7 => 0}
      assert {_, []} = Defenders.fought(new, %{{1, 7} => opening}, [], casts, 0)
      assert {one, [7]} = Defenders.fought(new, %{{1, 7} => opening + 1}, [], casts, 0)
      assert {_, []} = Defenders.fought(one, %{{1, 7} => opening + 1}, [], casts, 2_000)
      assert {_, [7]} = Defenders.fought(one, %{{1, 7} => opening + 2}, [], casts, 2_000)
      # on two units in one turn it is one turn
      assert {two, [7]} = Defenders.fought(new, %{{1, 7} => 500, {2, 7} => 500}, [], casts, 0)
      assert two.turns == %{7 => 1} and two.fights == %{7 => 1}
    end

    test "whoever strikes a unit down has fought in the turn, with a cast of their own" do
      new = Defenders.new()
      assert {one, [7]} = Defenders.fought(new, %{}, [7], %{7 => 0}, 0)
      assert one.turns == %{7 => 1} and one.fights == %{7 => 1}
      # two units, and blows on a third: one turn
      assert {two, [7]} = Defenders.fought(new, %{{3, 7} => 500}, [7, 7], %{7 => 0}, 0)
      assert two.fights == %{7 => 1}
      assert {_, []} = Defenders.fought(new, %{}, [7], %{}, 0)
      assert {_, []} = Defenders.fought(new, %{}, [7], %{7 => 0}, 15_001)
    end

    test "a turn's fight follows a cast of the player's own, fifteen seconds at most" do
      # (the clock is the BEAM's, which is often below 0)
      at = -50_000
      grown = %{{1, 7} => 500}
      new = Defenders.new()
      assert {_, [7]} = Defenders.fought(new, grown, [], %{7 => at}, at + 15_000)
      assert {late, []} = Defenders.fought(new, grown, [], %{7 => at}, at + 15_001)
      assert {never, []} = Defenders.fought(new, grown, [], %{7 => nil}, at)
      assert {_, []} = Defenders.fought(new, grown, [], %{}, at)
      for defenders <- [late, never], do: assert(Defenders.count(defenders, [7, 8], at) == 1)
      assert late.turns == %{} and never.last == %{}
    end

    test "half a minute's fight, or seeds and ten seconds of it, and one is rewarded" do
      grown = for n <- 1..15, do: %{{1, 7} => 1_000 * n}
      refute Defenders.new() |> Defenders.took_part?(7)
      refute Defenders.new() |> fought(Enum.take(grown, 14)) |> Defenders.took_part?(7)
      assert Defenders.new() |> fought(grown) |> Defenders.took_part?(7)

      seeds = fn n ->
        Enum.reduce(1..n, Defenders.new(), fn _, d -> Defenders.planted(d, 7, 0) end)
      end

      refute Defenders.took_part?(seeds.(16), 7)
      refute 16 |> seeds.() |> fought(Enum.take(grown, 4)) |> Defenders.took_part?(7)
      assert 2 |> seeds.() |> fought(Enum.take(grown, 5)) |> Defenders.took_part?(7)
      refute 1 |> seeds.() |> fought(Enum.take(grown, 9)) |> Defenders.took_part?(7)
      assert 1 |> seeds.() |> fought(Enum.take(grown, 10)) |> Defenders.took_part?(7)
    end

    test "the battle is for those who did something in the last three minutes and are here, one at least" do
      defenders = Enum.reduce(1..6, Defenders.new(), &Defenders.planted(&2, &1, 0))
      assert Defenders.count(defenders, [], 0) == 1
      assert Defenders.count(defenders, [8, 9], 0) == 1
      assert Defenders.count(defenders, [1, 2, 3, 8, 9], 180_000) == 3
      assert Defenders.count(defenders, [1, 2, 3], 180_001) == 1
    end
  end

  # -- the definition -----------------------------------------------------------------------------------------

  describe "script_counts" do
    test "the use of a seed counts nothing; without the key it would" do
      template = EventData.template(@event)
      used = {:activate, Plan.seed(), [@seed_group]}

      {event, _} = PublicEvent.new(template, Definitions.get(@event), 0)
      assert event.objectives[2582].status == :active
      assert PublicEvent.crediting(event, used) == []
      {event, _} = PublicEvent.credit(event, 1, used, 0)
      assert event.objectives[2582].count == 0
      {event, _} = PublicEvent.advance(event, 2582, 1, 0)
      assert event.objectives[2582].count == 1

      {event, _} =
        PublicEvent.new(template, Map.delete(Definitions.get(@event), :script_counts), 0)

      assert 2582 in PublicEvent.crediting(event, used)
    end
  end

  # -- the battle -----------------------------------------------------------------------------------------------

  describe "the battle" do
    setup :battle

    test "begins with sixteen seeds and sixteen primals, and the client's rules", %{zone: zone} do
      assert length(seeds(zone)) == 16
      assert length(living(zone, Plan.primal())) == 16
      assert phase(zone) == :build
      for id <- [2392, 2582, 2440, 2415], do: assert(status(zone, id) == :active)
      assert status(zone, 2598) == :inactive
      assert_action(zone, {:packet, _, %{text_id: 529_721}})
      assert_action(zone, {:talking_head, _, {:text, 530_665, _}})
      assert script_errors(zone) == []
    end

    test "a seed used shows the forms, and the form chosen grows in its place", %{
      zone: zone,
      player: player
    } do
      [seed | _] = seeds(zone)
      {x, y, z} = seed.entity.position
      Instance.player_moved(zone, player, {x + 1.0, y, z}, nil)
      Instance.activate_unit(zone, player, seed.entity.guid, :cast, 1)

      press = fn index ->
        Instance.bar_button(zone, player, %{
          set: @bar_slot,
          index: index,
          target: seed.entity.guid,
          position: nil,
          client_cast_id: System.unique_integer([:positive])
        })
      end

      # The use alone plants nothing. The second button is the Defensive Sproutling's (ActionBarShortcutSet 502).
      assert eventually(fn -> press.(1) == :cast end, 5_000), "the seed's bar is shown"

      # (pressed again while the seed's own use still holds the global cooldown)
      assert eventually(
               fn -> press.(1) && length(living(zone, Plan.sproutling(:defensive))) == 1 end,
               10_000
             ),
             "grown"

      [grown] = living(zone, Plan.sproutling(:defensive))
      assert Fight.dist(grown.entity.position, seed.entity.position) < 0.5
      assert length(seeds(zone)) == 15
      assert objective(zone, 2582).count == 1
      assert objective(zone, 2440).count == 0
      assert script_errors(zone) == []
    end

    test "a Special Sproutling counts for its challenge, and the last seed ends the phase", %{
      zone: zone,
      player: player
    } do
      plant(zone, player, :special, 3)
      assert objective(zone, 2582).count == 3
      assert objective(zone, 2440).count == 3
      plant(zone, player, :offensive, 13)
      assert status(zone, 2582) == :succeeded
      assert seeds(zone) == []

      trigger(zone, @battle, :on_timer, [:planted, nil])
      assert status(zone, 2392) == :succeeded
      assert phase(zone) == {:defend, 1}
      assert status(zone, 2598) == :active
      assert status(zone, 2440) == :inactive

      for id <- [2401, 2590, 2444, 2639, 2640, 2641, 2642],
          do: assert(status(zone, id) == :active)

      assert objective(zone, 2444).count == 100
      assert script_errors(zone) == []
    end

    test "time up in the build phase grows every seed that is left", %{zone: zone} do
      done(zone, 2392)
      assert seeds(zone) == []
      assert length(sproutlings(zone)) == 16
      assert phase(zone) == {:defend, 1}
      assert script_errors(zone) == []
    end

    test "the Strain walks in, the grove fights back, and its primals fall", %{
      zone: zone,
      player: player
    } do
      plant(zone, player, :offensive, 16)
      done(zone, 2392)
      trigger(zone, @battle, :on_timer, [:wave, nil])

      # One player: one quadrant, two strikers.
      assert [a, b] = living(zone, Plan.strain(:striker))
      full = a.entity.max_health
      assert full == b.entity.max_health and full > 100_000

      # Turn after turn: a wound that sent the unit home would be whole again before the next.
      assert eventually(
               fn ->
                 Enum.any?(living(zone, Plan.strain(:striker)), &(&1.entity.health < full * 0.5))
               end,
               120_000
             ),
             "the offensive sproutlings wound them"

      # (nine blows of one striker's)
      assert eventually(fn -> length(living(zone, Plan.primal())) < 16 end, 120_000),
             "a primal falls to them"

      assert eventually(fn -> objective(zone, 2444).count < 100 end, 10_000)
      assert Enum.any?(2639..2642, &(objective(zone, &1).count < 100))

      # What is left of them is the players' to kill.
      assert [_, _] = left = living(zone, Plan.strain(:striker))
      assert Enum.all?(left, &(&1.entity.health >= full * 0.15))
      assert_action(zone, {:packet, _, %{text_id: 527_429}})
      assert script_errors(zone) == []
    end

    test "who comes into view of the Strain on its way in is sent the rest of the way", %{
      zone: zone
    } do
      done(zone, 2392)
      trigger(zone, @battle, :on_timer, [:wave, nil])

      # (as the view of a player who has none of the units yet is looked at)
      {entering, []} =
        Instance.view_diff(zone, Plan.centre(), 200.0, 220.0, MapSet.new(), MapSet.new())

      strikers =
        for {_guid, unit} <- entering,
            unit.entity.creature_id == Plan.strain(:striker),
            do: unit |> BezgelorProtocol.CreatureView.packets_for() |> Keyword.keys()

      assert [_, _] = strikers
      assert Enum.all?(strikers, &(:server_entity_command in &1))
      assert script_errors(zone) == []
    end

    test "a round is won when its last wave is destroyed", %{zone: zone, player: player} do
      done(zone, 2392)

      for k <- 1..Plan.waves_per_round() do
        trigger(zone, @battle, :on_timer, [:wave, nil])
        if k == 1, do: strike(zone, player, hd(strain(zone)))
        kill(zone, strain(zone))
      end

      assert_action(zone, {:packet, _, %{text_id: 530_266}})
      turn(zone)
      assert eventually(fn -> phase(zone) == {:rest, 2} end, 5_000)

      for id <- [2401, 2590, 2444, 2639, 2640, 2641, 2642],
          do: assert(status(zone, id) == :succeeded, "#{id}")

      assert status(zone, 2403) == :active
      assert script_errors(zone) == []
    end

    test "a round without a fight is lost when its last wave comes, and so is the tree", %{
      zone: zone
    } do
      done(zone, 2392)

      for _ <- 1..(Plan.waves_per_round() - 1) do
        trigger(zone, @battle, :on_timer, [:wave, nil])
        kill(zone, strain(zone))
        turn(zone)
        assert phase(zone) == {:defend, 1}
      end

      trigger(zone, @battle, :on_timer, [:wave, nil])
      kill(zone, strain(zone))
      turn(zone)

      assert phase(zone) == {:attack, 1}

      for id <- [2401, 2444, 2590, 2639, 2640, 2641, 2642],
          do: assert(status(zone, id) == :failed, "#{id}")

      assert living(zone, Plan.primal()) == []
      assert length(living(zone, Plan.anti_primal())) == 1
      assert script_errors(zone) == []
    end

    test "a wave is as big as those who take part are many", %{zone: zone, player: player} do
      others = for i <- 1..11, do: join(zone, 7_800 + i)
      assert eventually(fn -> event(zone).members == 12 end, 10_000)

      # Ten of the twelve grow a seed each: five units come, to three quadrants.
      for guid <- [player | Enum.take(others, 9)], do: plant(zone, guid, :defensive, 1)
      done(zone, 2392)
      trigger(zone, @battle, :on_timer, [:wave, nil])
      assert length(living(zone, Plan.strain(:striker))) == 5
      assert script_errors(zone) == []
    end

    test "a wave is measured by who takes part, not by who is there", %{zone: zone} do
      for i <- 1..11, do: join(zone, 7_800 + i)
      assert eventually(fn -> event(zone).members == 12 end, 10_000)
      done(zone, 2392)
      trigger(zone, @battle, :on_timer, [:wave, nil])
      assert length(living(zone, Plan.strain(:striker))) == 2
      assert script_errors(zone) == []
    end

    test "those who took part are rewarded, away, dead or logged in again; nobody else is", %{
      zone: zone,
      player: player
    } do
      [dead, back, gone, idle] = for i <- 1..4, do: join(zone, 7_810 + i)
      assert eventually(fn -> event(zone).members == 5 end, 10_000)
      for guid <- [player, dead, back, gone], do: plant(zone, guid, :special, 3)
      plant(zone, idle, :special, 1)

      # The three seeds and ten seconds of fighting: enough. (The Strain falls between two of them, before it reaches the grove.)
      done(zone, 2392)

      for guid <- [player, dead, back, gone] do
        trigger(zone, @battle, :on_timer, [:wave, nil])
        strike(zone, guid, hd(strain(zone)), 5)
        kill(zone, strain(zone))
      end

      # (the kick's own damage lands a moment later, and may make it a turn more)
      for id <- [7_701, 7_811, 7_812, 7_813], do: assert(fights(zone, id) >= 5, "#{id}")
      assert fights(zone, 7_814) == 0

      # One walks out of the event's area, one falls, two log out and one of them comes back.
      {x, y, z} = Plan.centre()
      Instance.player_moved(zone, player, {x + 300.0, y, z}, nil)
      run(zone, [{:hurt, dead, 50_000_000, nil}])
      for guid <- [back, gone], do: assert({:ok, _} = Instance.leave(zone, guid))
      assert eventually(fn -> event(zone).members == 2 end, 10_000)
      assert join(zone, 7_812) == back

      for id <- [2401, 2403, 2404, 2406], do: done(zone, id)
      late = join(zone, 7_820)
      assert eventually(fn -> event(zone).members == 4 end, 10_000)
      done(zone, 2407)

      assert event(zone).status == :success
      assert Enum.sort(counted(zone)) == Enum.sort([player, dead, back])
      refute late in counted(zone)

      # Thirteen Special Sproutlings: gold for them, nothing for the others.
      medals = event(zone).medals
      assert for({id, 3} <- medals, do: id) |> Enum.sort() == [7_701, 7_811, 7_812]
      assert Map.take(medals, [7_813, 7_814, 7_820]) == %{7_813 => 0, 7_814 => 0, 7_820 => 0}
      assert script_errors(zone) == []
    end

    test "half a minute's fight is rewarded; seeds alone, and blows without a cast, are not", %{
      zone: zone,
      player: player
    } do
      [seeds, struck] = for i <- 1..2, do: join(zone, 7_830 + i)
      assert eventually(fn -> event(zone).members == 3 end, 10_000)
      plant(zone, seeds, :defensive, 16)
      done(zone, 2392)
      trigger(zone, @battle, :on_timer, [:wave, nil])
      [a, b] = zone |> strain() |> Enum.take(2)

      # What an effect on a player does to an attacker grows their threat as a blow does.
      Instance.player_moved(zone, struck, b.entity.position, nil)
      hurt(zone, struck, b.entity.guid, 20)
      threat = Instance.get_creature(zone, b.entity.guid).ai.threat_table
      assert threat[struck] > 10_000
      without_a_cast = {fights(zone, 7_832), script_state(zone, @battle).fought?}

      strike(zone, player, a, 15)
      with_casts = {fights(zone, 7_701), fights(zone, 7_832)}

      for id <- [2401, 2403, 2404, 2406, 2407], do: done(zone, id)
      assert event(zone).status == :success
      assert counted(zone) == [player]
      assert %{7_701 => 1, 7_831 => 0, 7_832 => 0} = event(zone).medals
      assert without_a_cast == {0, false}
      assert {own, 0} = with_casts
      assert own >= 15
      assert script_errors(zone) == []
    end

    test "a unit struck down between two turns is a turn's fight for its killer", %{
      zone: zone,
      player: player
    } do
      other = join(zone, 7_850)
      assert eventually(fn -> event(zone).members == 2 end, 10_000)
      done(zone, 2392)
      trigger(zone, @battle, :on_timer, [:wave, nil])
      [a, b] = strain(zone)

      # Without a cast of the player's own it is none, as with every blow.
      damage(zone, b.entity.guid, other, 2 * b.entity.max_health)
      turn(zone)
      assert living(zone, Plan.strain(:striker)) |> Enum.map(& &1.entity.guid) == [a.entity.guid]
      assert fights(zone, 7_850) == 0
      refute script_state(zone, @battle).fought?

      # The kick is the cast; the blow that kills comes before its own damage, and leaves nothing on a list for the next turn to see.
      Instance.player_moved(zone, player, a.entity.position, nil)

      Instance.cast_spell(zone, player, %{
        spell4_base_id: @kick,
        target_id: a.entity.guid,
        client_cast_id: System.unique_integer([:positive])
      })

      damage(zone, a.entity.guid, player, 2 * a.entity.max_health)
      turn(zone)
      assert strain(zone) == []
      assert fights(zone, 7_701) >= 1
      assert script_state(zone, @battle).fought?
      assert script_errors(zone) == []
    end

    test "a healer of somebody who fights is rewarded without a blow", %{
      zone: zone,
      player: player
    } do
      plant(zone, player, :defensive, 16)
      done(zone, 2392)
      trigger(zone, @battle, :on_timer, [:wave, nil])
      [unit | _] = strain(zone)
      {x, y, z} = unit.entity.position

      # A Medic of level 50 beside the one who fights, who is badly wounded.
      medic =
        enter(zone, connection(),
          id: 7_840,
          position: {x + 3.0, y, z},
          character: [level: 50, class: 4],
          health: 5_000_000
        )

      assert eventually(fn -> event(zone).members == 2 end, 10_000)

      # (neither falls: a player enters with the bar of its level, and the Sproutlings strike the unit too)
      :ok =
        Instance.update_entity(
          zone,
          player,
          &%{&1 | health: 2_000_000, max_health: 1_000_000_000}
        )

      Instance.update_creature(zone, unit.entity.guid, fn c ->
        %{c | entity: %{c.entity | health: 1_000_000_000, max_health: 1_000_000_000}}
      end)

      strike(zone, player, unit)
      kill(zone, zone |> strain() |> Enum.reject(&(&1.entity.guid == unit.entity.guid)))

      # The probes heal by the zone's own clock, every two seconds; a new cast is refused while the last one's cooldown runs.
      assert eventually(
               fn ->
                 Instance.cast_spell(zone, medic, %{
                   spell4_base_id: @mending_probes,
                   target_id: medic,
                   client_cast_id: System.unique_integer([:positive])
                 })

                 fights(zone, 7_840) >= 15
               end,
               120_000
             ),
             "healed in #{fights(zone, 7_840)} turns"

      for id <- [2401, 2403, 2404, 2406, 2407], do: done(zone, id)
      assert event(zone).status == :success
      assert medic in counted(zone)
      assert event(zone).medals[7_840] >= 1
      assert script_errors(zone) == []
    end

    test "a unit of the Strain whose last opponent dies keeps its wounds, and can be healed", %{
      zone: zone,
      player: player
    } do
      plant(zone, player, :defensive, 16)
      done(zone, 2392)
      hold_timers(zone, script(zone, @battle).id)
      trigger(zone, @battle, :on_timer, [:wave, nil])
      [unit, other] = strain(zone)

      {[before], [home]} = wound_and_die(zone, player, [unit])
      assert before.ai.state == :combat
      assert before.entity.health < unit.entity.max_health
      assert home.entity.health == before.entity.health

      # What heals it on purpose does, and the turns after leave it so; nobody touched the other one.
      guid = unit.entity.guid
      run(zone, [{:set_health, guid, {:pct, 100}}])
      for _ <- 1..2, do: turn(zone)

      for guid <- [guid, other.entity.guid],
          do: assert(Instance.get_creature(zone, guid).entity.health == unit.entity.max_health)

      assert script_errors(zone) == []
    end

    test "after a lost round the Anti-Primal and its striker keep their wounds too", %{
      zone: zone,
      player: player
    } do
      done(zone, 2392)
      hold_timers(zone, script(zone, @battle).id)
      kill(zone, living(zone, Plan.primal()))
      turn(zone)
      assert phase(zone) == {:attack, 1}
      [striker] = strain(zone)
      [anti_primal] = living(zone, Plan.anti_primal())

      {before, home} = wound_and_die(zone, player, [striker, anti_primal])
      assert hd(before).ai.state == :combat
      assert Enum.all?(before, &(&1.entity.health < &1.entity.max_health))
      assert Enum.map(home, & &1.entity.health) == Enum.map(before, & &1.entity.health)
      assert script_errors(zone) == []
    end

    test "a striker beside an Anti-Primal that runs out for a player gets there, and is not called back half-way",
         %{zone: zone, player: player} do
      done(zone, 2392)
      hold_timers(zone, script(zone, @battle).id)
      kill(zone, living(zone, Plan.primal()))
      turn(zone)
      [%{entity: %{guid: guid, position: {x, y, z}}}] = strain(zone)

      # In the 60 m it looks for a player in, beyond the 40 m a creature follows unless it is told otherwise.
      at = {x + 52.0, y, z}
      Instance.player_moved(zone, player, at, nil)
      turn(zone)
      assert Instance.get_creature(zone, guid).ai.state == :combat

      assert eventually(
               fn ->
                 striker = Instance.get_creature(zone, guid)
                 assert striker.ai.state == :combat
                 Fight.dist(striker.entity.position, at) < 10.0
               end,
               30_000
             ),
             "it reaches the player"

      assert script_errors(zone) == []
    end

    test "a striker lured to its leash's end neither ends nor holds up the round, and whoever fights it there is counted",
         %{zone: zone, player: player} do
      done(zone, 2392)
      hold_timers(zone, script(zone, @battle).id)
      kill(zone, living(zone, Plan.primal()))
      turn(zone)
      assert phase(zone) == {:attack, 1}
      [%{entity: %{guid: guid, position: {x, y, z} = home}}] = strain(zone)

      # Away from the tree, at the end of its 60 m and out of the event's area.
      {cx, _, cz} = Plan.centre()
      out = :math.sqrt((x - cx) * (x - cx) + (z - cz) * (z - cz))
      at = {x + (x - cx) / out * 58.0, y, z + (z - cz) / out * 58.0}
      assert Fight.dist(at, Plan.centre()) > Plan.radius()
      Instance.player_moved(zone, player, at, nil)
      turn(zone)

      assert eventually(
               fn ->
                 Fight.dist(Instance.get_creature(zone, guid).entity.position, home) > 45.0
               end,
               30_000
             ),
             "it comes out"

      # The fight out there counts for the player, and the round goes on.
      before = fights(zone, 7_701)
      strike(zone, player, %{entity: %{guid: guid, position: at}}, 5)
      assert fights(zone, 7_701) >= before + 5
      assert phase(zone) == {:attack, 1}
      assert status(zone, 2402) == :active

      # The Anti-Primal falls while the striker is still out: the round is over at once, and the striker is gone with it.
      assert Instance.get_creature(zone, guid).ai.state == :combat
      kill(zone, living(zone, Plan.anti_primal()))
      turn(zone)
      assert phase(zone) == {:rest, 2}
      assert status(zone, 2402) == :succeeded
      assert strain(zone) == []
      assert script_errors(zone) == []
    end

    test "a striker that dies does not end the round either", %{
      zone: zone,
      player: player
    } do
      done(zone, 2392)
      hold_timers(zone, script(zone, @battle).id)
      kill(zone, living(zone, Plan.primal()))
      turn(zone)
      [striker] = strain(zone)
      strike(zone, player, striker)
      kill(zone, [striker])
      turn(zone)

      assert strain(zone) == []
      assert length(living(zone, Plan.anti_primal())) == 1
      assert phase(zone) == {:attack, 1}
      assert status(zone, 2402) == :active
      assert script_errors(zone) == []
    end

    test "a battle with a lost round is won all the same, and rewarded", %{
      zone: zone,
      player: player
    } do
      plant(zone, player, :defensive, 16)
      done(zone, 2392)
      trigger(zone, @battle, :on_timer, [:wave, nil])
      strike(zone, player, hd(strain(zone)), 5)

      # The first round is lost, and the tree taken back.
      kill(zone, living(zone, Plan.primal()))
      turn(zone)
      assert phase(zone) == {:attack, 1}
      kill(zone, living(zone, Plan.anti_primal()))
      turn(zone)
      assert phase(zone) == {:rest, 2}
      assert status(zone, 2401) == :failed

      # The other two are held.
      for id <- [2403, 2404, 2406, 2407], do: done(zone, id)
      assert event(zone).status == :success
      assert status(zone, 2415) == :succeeded
      assert counted(zone) == [player]
      assert event(zone).medals == %{7_701 => 1}
      assert script_errors(zone) == []
    end

    test "a yes while the battle runs starts nothing and says that it has begun", %{
      zone: zone,
      player: player
    } do
      done(zone, 2392)
      yes = [player, 62_587, :succeeded]
      trigger(zone, "GuardiansOfTheGrove", :on_interaction_answer, yes)
      assert_action(zone, {:packet, ^player, %{text_id: 530_671}})
      assert phase(zone) == {:defend, 1}
      assert script_errors(zone) == []
    end

    test "a Special Sproutling that falls as the round ends is gone", %{
      zone: zone,
      player: player
    } do
      plant(zone, player, :special, 4)
      plant(zone, player, :defensive, 12)
      done(zone, 2392)
      kill(zone, zone |> living(Plan.sproutling(:special)) |> Enum.take(1))
      kill(zone, zone |> living(Plan.sproutling(:defensive)) |> Enum.take(1))
      done(zone, 2401)

      assert phase(zone) == {:rest, 2}
      assert length(living(zone, Plan.sproutling(:special))) == 3
      assert length(living(zone, Plan.sproutling(:defensive))) == 11
      assert length(seeds(zone)) == 1
      assert script_errors(zone) == []
    end

    test "in a rest a fallen sproutling has its seed again, a Special one has not", %{
      zone: zone,
      player: player
    } do
      plant(zone, player, :special, 4)
      plant(zone, player, :defensive, 12)
      done(zone, 2392)

      kill(zone, zone |> living(Plan.sproutling(:special)) |> Enum.take(1))
      kill(zone, zone |> living(Plan.sproutling(:defensive)) |> Enum.take(2))
      turn(zone)
      assert objective(zone, 2598).count == 75
      done(zone, 2401)

      assert phase(zone) == {:rest, 2}
      assert length(seeds(zone)) == 2
      assert %{status: :active, required: 2, count: 0} = objective(zone, 2592)

      # No Special Sproutling grows in a rest; another form does, and the seed nobody used grows what it was.
      plant(zone, player, :special, 1)
      assert length(seeds(zone)) == 2
      plant(zone, player, :offensive, 1)
      assert objective(zone, 2592).count == 1
      done(zone, 2403)

      assert phase(zone) == {:defend, 2}
      assert seeds(zone) == []

      assert Enum.map(
               [:special, :defensive, :offensive],
               &length(living(zone, Plan.sproutling(&1)))
             ) == [3, 11, 1]

      assert script_errors(zone) == []
    end

    test "a lost round can be made good: the Anti-Primals fall and the tree is taken back", %{
      zone: zone,
      player: player
    } do
      other = join(zone, 7_860)
      assert eventually(fn -> event(zone).members == 2 end, 10_000)
      for guid <- [player, other], do: plant(zone, guid, :offensive, 1)
      done(zone, 2392)
      kill(zone, living(zone, Plan.primal()))
      turn(zone)

      assert phase(zone) == {:attack, 1}

      for id <- [2401, 2444, 2590, 2639, 2640, 2641, 2642],
          do: assert(status(zone, id) == :failed, "#{id}")

      assert status(zone, 2402) == :active

      # Two players: two Anti-Primals in two quadrants, each with its striker, and no sproutling to help.
      assert length(living(zone, Plan.anti_primal())) == 2
      assert length(living(zone, Plan.strain(:striker))) == 2
      assert sproutlings(zone) == []
      assert_action(zone, {:packet, _, %{text_id: 529_727}})

      kill(zone, zone |> living(Plan.anti_primal()) |> Enum.take(1))
      turn(zone)
      assert objective(zone, 2591).count in 50..51
      kill(zone, living(zone, Plan.anti_primal()))
      turn(zone)

      assert phase(zone) == {:rest, 2}
      assert status(zone, 2402) == :succeeded and status(zone, 2591) == :succeeded
      assert length(living(zone, Plan.primal())) == 16
      assert length(sproutlings(zone)) == 16
      assert script_errors(zone) == []
    end

    test "an attack that runs out of time loses the event", %{zone: zone} do
      done(zone, 2392)
      kill(zone, living(zone, Plan.primal()))
      turn(zone)
      run(zone, [{:public_event, :fail, @event, 2402}])
      assert_action(zone, {:packet, _, %{text_id: 570_751}})
      trigger(zone, @battle, :on_timer, [:ejected, nil])

      assert event(zone).status == :failure
      assert script(zone, @battle) == nil
      assert living(zone, Plan.anti_primal()) == [] and strain(zone) == []
      assert script_errors(zone) == []
    end

    test "the third round has no second chance", %{zone: zone} do
      for id <- [2392, 2401, 2403, 2404, 2406], do: done(zone, id)
      assert phase(zone) == {:defend, 3}
      for id <- 2647..2650, do: assert(status(zone, id) == :active)
      kill(zone, living(zone, Plan.primal()))
      turn(zone)

      assert event(zone).status == :failure
      assert sproutlings(zone) == [] and seeds(zone) == []
      # The grove rests, and a yes at the tree says so.
      trigger(zone, "GuardiansOfTheGrove", :on_interaction_answer, [
        player_guid(),
        62_587,
        :succeeded
      ])

      assert event(zone).status == :failure
      assert_action(zone, {:packet, _, %{text_id: 525_520}})
      assert script_errors(zone) == []
    end

    test "won with nine Special Sproutlings standing it is a silver medal", %{
      zone: zone,
      player: player
    } do
      plant(zone, player, :special, 9)
      plant(zone, player, :defensive, 7)
      done(zone, 2392)
      # (ten seconds of fighting, without which nobody is rewarded; the Strain falls before it reaches the grove)
      trigger(zone, @battle, :on_timer, [:wave, nil])
      strike(zone, player, hd(strain(zone)), 5)
      kill(zone, strain(zone))
      for id <- [2401, 2403, 2404, 2406, 2407], do: done(zone, id)

      assert event(zone).status == :success
      assert event(zone).medals |> Map.values() == [2]
      assert_action(zone, {:public_event, :thresholds, 523, [5, 10, 20]})
      assert_action(zone, {:public_event, :succeed, 523, 2598})
      assert sproutlings(zone) == [] and living(zone, Plan.primal()) == []
      assert script_errors(zone) == []
    end
  end

  # -- the quest --------------------------------------------------------------------------------------------------

  test "quest 9200 is finished: taken from Drusera, the event begun at the Tree of Life and won, handed in" do
    zone =
      start_zone(
        world_id: Plan.world(),
        instance_id: 1,
        scripts: scripts(),
        load_timeout: 200_000
      )

    id = 523_500_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    quest = fn -> get_in(MemoryStore.dump(id), [:quests, @quest]) || %{} end

    {x, y, z} = @drusera_at

    player =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 50],
        health: 5_000_000
      )

    [%{entity: %{guid: drusera}}] = creatures_of(zone, @drusera, @drusera_at, 4.0)
    Instance.entity_interact(zone, player, drusera)
    Instance.quest_accept(zone, player, @quest)
    assert eventually(fn -> quest.()[:state] == 1 end, 5_000), "accepted"

    # The Tree of Life asks, and a yes begins the event.
    {tx, _, tz} = @starter_at
    Instance.player_moved(zone, player, {tx + 3.0, -935.6, tz + 3.0}, nil)
    [%{entity: %{guid: tree}}] = creatures_of(zone, @tree_starter, @starter_at, 2.0)
    Instance.activate_unit(zone, player, tree, :cast, 1)
    <<cast_id::little-32, _::binary>> = await_spell_start([62_587], 5_000)
    Instance.client_side_interaction(zone, player, cast_id, 3)
    Instance.client_side_interaction(zone, player, cast_id, 1)
    assert eventually(fn -> event(zone)[:status] == :active end, 5_000), "the event runs"
    assert eventually(fn -> event(zone).members == 1 end, 5_000), "in the event"

    plant(zone, player, :defensive, 3)
    done(zone, 2392)
    trigger(zone, @battle, :on_timer, [:wave, nil])
    strike(zone, player, hd(strain(zone)), 5)
    for id <- [2401, 2403, 2404, 2406], do: done(zone, id)
    assert quest.()[:objectives] == [0], "not before the battle is won"
    done(zone, 2407)

    assert event(zone).status == :success
    assert eventually(fn -> quest.()[:state] == 2 end, 5_000), "achieved: #{inspect(quest.())}"

    Instance.player_moved(zone, player, {x + 2.0, y, z}, nil)
    Instance.quest_complete(zone, player, @quest, 0, false)
    assert eventually(fn -> quest.()[:state] == 3 end, 8_000), "handed in"
    assert script_errors(zone) == []
  end
end
