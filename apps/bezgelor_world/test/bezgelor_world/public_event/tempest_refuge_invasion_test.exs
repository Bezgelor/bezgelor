defmodule BezgelorWorld.TempestRefugeInvasionTest do
  @moduledoc """
  Tempest Refuge Invasion (PublicEvent 43, Galeras): "Kill the invading Groundswell Fodder in Tempest Refuge"
  (PublicEventObjective 52, Exterminate, no count: every unit of the step has to die), then "Kill Captain Wungo" (53).

  The step's units were the Groundswell camp on the hill, 110 to 175 m from the event, and the three Groundswell
  Drilldozers (Creature2 37395) in the refuge, props nobody can attack: 12 of 15 was the most anybody could reach, and
  the captain never came. They are the Groundswell Surgeshots (19286) that come with the drills now.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias Bezgelor.Events.TestHelpers, as: Events
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Spell.{Caster, Unit}
  alias BezgelorWorld.{BindPoint, Taxi}

  @event 43
  @fodder 52
  @captain 53
  @wungo 19_287
  @widow_starwick 19_290
  @world 51
  @player 9_134_310

  test "an Exile who kills what can be attacked meets Captain Wungo, wins and is paid" do
    d = Definitions.get(@event)
    Events.subscribe([:public_event_finished])

    zone =
      start_zone(world_id: @world, instance_id: 843_000 + System.unique_integer([:positive]))

    player =
      enter(zone, connection(),
        id: @player,
        position: d.anchor,
        health: 1_000_000,
        character: [faction_id: 167, level: 15]
      )

    await_packet(:server_public_event_start, 10_000)
    assert %{@event => %{status: :active, units: units}} = public_events(zone)
    assert units > 0

    fodder =
      for id <- unit_ids(d, @fodder),
          creature <- creatures_of(zone, id, d.anchor, d.radius * 2),
          may_be_hurt?(creature),
          do: creature.entity

    for unit <- fodder, do: damage(zone, unit.guid, player, 100_000_000)

    assert eventually(
             fn -> state_of(zone, @captain) == :active end,
             5_000
           ),
           "#{length(fodder)} of #{units} units could be killed, and the captain did not come: " <>
             inspect(public_events(zone)[@event])

    assert eventually(fn -> creatures_of(zone, @wungo, d.anchor) != [] end, 5_000),
           "the captain's step is on, but he is not there"

    [wungo] = creatures_of(zone, @wungo, d.anchor)
    assert may_be_hurt?(wungo)
    assert_clear_of_services(zone, d, [wungo])
    damage(zone, wungo.entity.guid, player, 100_000_000)

    assert eventually(
             fn -> match?(%{@event => %{status: :success}}, public_events(zone)) end,
             5_000
           )

    # (what pays the event's reward says so; the kills give experience as well)
    assert_receive {:event, :public_event_finished,
                    %{character_id: @player, public_event_id: @event}},
                   10_000

    await_packet(:server_experience_gained, 10_000)
    assert script_errors(zone) == []
  end

  test "two invaders come up for each drill, inside the event's area and 20 m from whoever players talk to" do
    d = Definitions.get(@event)
    zone = start_zone(world_id: @world, instance_id: 843_500 + System.unique_integer([:positive]))
    drills = creatures_of(zone, 37_395, d.anchor, d.radius)
    assert length(drills) == 3

    assert :ok = activity(zone, {:start, @event, :gm})

    invaders = invaders(zone, d)

    for drill <- drills do
      assert Enum.count(invaders, &(distance(&1, drill) <= 20.0)) == 2
    end

    # An event of the Exiles: the invaders are the Dominion's people.
    for invader <- invaders do
      assert may_be_hurt?(invader, 167)
      refute may_be_hurt?(invader, 166)
    end

    assert_clear_of_services(zone, d, invaders)
  end

  # An invader that is sent at a player goes for the nearest one of the zone, whatever the distance and the faction.
  for {name, dominion?} <- [
        {"an Exile who stands with Widow Starwick is attacked neither by the invaders nor by the captain",
         false},
        {"nor when a Dominion player, whom the invaders are at peace with, stands among them",
         true}
      ] do
    test name do
      d = Definitions.get(@event)

      zone =
        start_zone(world_id: @world, instance_id: 844_000 + System.unique_integer([:positive]))

      assert [starwick] = creatures_of(zone, @widow_starwick, d.anchor, d.radius)

      others =
        if unquote(dominion?) do
          [drill | _] = creatures_of(zone, 37_395, d.anchor, d.radius)

          [
            enter(zone, connection(),
              id: @player + 1,
              position: drill.entity.position,
              health: 1_000_000,
              character: [faction_id: 166, level: 15]
            )
          ]
        else
          []
        end

      exile =
        enter(zone, connection(),
          id: @player,
          position: starwick.entity.position,
          health: 1_000_000,
          character: [faction_id: 167, level: 15]
        )

      invaders = invaders(zone, d)
      refute_attack(zone, invaders, [exile | others])

      for unit <- invaders, do: damage(zone, unit.entity.guid, exile, 100_000_000)

      assert eventually(fn -> creatures_of(zone, @wungo, d.anchor) != [] end, 5_000),
             "the captain comes when the six are dead"

      refute_attack(zone, creatures_of(zone, @wungo, d.anchor), [exile | others])
    end
  end

  # For three seconds none of `units` has one of `players` for its target.
  defp refute_attack(zone, units, players) do
    attacker = fn ->
      Enum.find(units, fn unit ->
        match?(%{ai: %{target_guid: _}}, c = Instance.get_creature(zone, unit.entity.guid)) and
          c.ai.target_guid in players
      end)
    end

    refute eventually(attacker, 3_000),
           "#{hd(units).entity.creature_id} attacks a player who only stands there"
  end

  defp invaders(zone, d) do
    assert eventually(
             fn -> length(creatures_of(zone, 19_286, d.anchor, d.radius)) == 6 end,
             10_000
           ),
           "#{length(creatures_of(zone, 19_286, d.anchor, d.radius))} Groundswell Surgeshots came, not 6"

    creatures_of(zone, 19_286, d.anchor, d.radius)
  end

  # An invader notices an Exile at 12 m: nobody who talks to a quest giver, trades, takes a flight or binds is that near.
  defp assert_clear_of_services(zone, d, units) do
    services =
      for c <- Instance.creatures_in_range(zone, d.anchor, 2.0 * d.radius, true),
          service?(c.entity.creature_id),
          do: c

    assert Enum.any?(services, &(&1.entity.creature_id == @widow_starwick))

    for unit <- units, service <- services do
      away = distance(unit, service)

      assert away >= 19.9,
             "#{unit.entity.creature_id} comes up #{Float.round(away, 1)} m from #{service.entity.creature_id}"
    end
  end

  defp service?(creature_id),
    do:
      Relations.service_creature?(creature_id) or Taxi.vendor_node(creature_id) != nil or
        BindPoint.for_creature(creature_id) != nil

  defp state_of(zone, objective),
    do: Enum.find(public_events(zone)[@event].objective_states, &(&1.id == objective)).status

  defp unit_ids(definition, objective) do
    static =
      for %{objective: ^objective, creature_ids: ids} <- Map.get(definition, :units, []),
          id <- ids,
          do: id

    spawned =
      for spec <- Map.get(definition.objective_spawns, objective, []), do: spec.creature_id

    Enum.uniq(static ++ spawned)
  end

  # What a player's spell asks of its target.
  defp may_be_hurt?(creature, faction \\ 167),
    do:
      Caster.damageable?(Unit.target_fields(creature), %{
        type: :player,
        faction: faction,
        reputation: %{}
      })

  # Between the places the two came up at, over the ground.
  defp distance(a, b) do
    {{ax, _, az}, {bx, _, bz}} = {place(a), place(b)}
    :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
  end

  defp place(unit), do: Map.get(unit, :spawn_position) || unit.entity.position
end
