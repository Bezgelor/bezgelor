defmodule BezgelorWorld.MaraudersHaveLandedTest do
  @moduledoc """
  Marauders have Landed! (PublicEvent 147, Deradune, for level 5 and up): half a minute to get ready (320), then
  "Kill groups of invading Marauders" (319, eight). The invaders were Redmoon Marauders of level 31 and 32, which nobody
  there could kill; they are of the Savannah band now, level 6 to 10, the kinds players recorded in the event.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias Bezgelor.Events.TestHelpers, as: Events
  alias BezgelorCore.AI
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Spell.{Caster, Unit}

  @event 147
  @kill 319
  @world 22
  @player 9_131_471

  @tag timeout: 120_000
  test "a player who comes can kill the eight invaders, wins and is paid" do
    d = Definitions.get(@event)
    Events.subscribe([:public_event_finished])

    zone =
      start_zone(world_id: @world, instance_id: 814_700 + System.unique_integer([:positive]))

    player =
      enter(zone, connection(),
        id: @player,
        position: d.anchor,
        character: [faction_id: 166, level: 6]
      )

    :ok = sturdy(zone, player)

    # The band's own camp is next to the place. One of its people who stands where an invader would come is taken for
    # the invader, so whoever of these kinds stands round the place once the event has brought its own is killed.
    ids = Enum.map(d.objective_spawns[@kill], & &1.creature_id)

    assert :ok = activity(zone, {:start, @event, :gm})

    assert eventually(fn -> match?(%{@event => %{units: 8}}, public_events(zone)) end, 45_000),
           "the invaders did not come: #{inspect(public_events(zone)[@event])}"

    invaders = units(zone, ids, d.anchor)
    assert length(invaders) >= 8

    for unit <- invaders do
      id = unit.entity.creature_id
      assert unit.entity.level in 6..10, "invader #{id} is level #{unit.entity.level}"

      for {side, faction} <- [Dominion: 166, Exile: 167],
          do: assert(may_be_hurt?(unit, faction), "no #{side} player can attack invader #{id}")

      damage(zone, unit.entity.guid, player, 100_000_000)
    end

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

  test "the two groups are two fights: who waits at the marker is left alone, and who goes to one group meets that one" do
    {x, y, z} = anchor = Definitions.get(@event).anchor

    zone =
      start_zone(world_id: @world, instance_id: 814_700 + System.unique_integer([:positive]))

    player =
      enter(zone, connection(),
        id: @player + 1,
        position: anchor,
        character: [faction_id: 166, level: 6]
      )

    :ok = sturdy(zone, player)

    assert :ok = activity(zone, {:start, @event, :gm})
    assert eventually(fn -> map_size(invaders(zone)) == 8 end, 45_000)

    # {the four 22 m to the east, the four 25 m towards +z}
    {east, south} =
      invaders(zone) |> Enum.split_with(fn {_, c} -> elem(c.entity.position, 0) > x + 15.0 end)

    assert {length(east), length(south)} == {4, 4}

    # Nobody comes for a player who only stands at the marker.
    refute eventually(fn -> fighting(zone) != [] end, 3_000)

    Instance.player_moved(zone, player, {x + 14.0, y, z}, {0.0, 0.0, 0.0})

    assert eventually(fn -> fighting(zone) != [] end, 5_000),
           "the east group does not notice a player 8 m away"

    Process.sleep(2_000)
    assert fighting(zone) -- Enum.map(east, &elem(&1, 0)) == []
    assert script_errors(zone) == []
  end

  # The zone gives a player the health of its level, and there are enemies round the place who would kill it: this one
  # lives through the test.
  defp sturdy(zone, player),
    do: Instance.update_entity(zone, player, &%{&1 | health: 1_000_000, max_health: 1_000_000})

  # The event's own living invaders, `%{guid => creature}`.
  defp invaders({world_id, instance_id}) do
    state = Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()

    case state.public_events.events[@event] do
      nil -> %{}
      event -> Map.take(state.zone_creatures.creatures, Map.keys(event.units))
    end
  end

  defp fighting(zone), do: for({guid, c} <- invaders(zone), AI.in_combat?(c.ai), do: guid)

  defp units(zone, ids, anchor),
    do: Enum.flat_map(Enum.uniq(ids), &creatures_of(zone, &1, anchor, 45.0))

  # What a player's spell asks of its target.
  defp may_be_hurt?(creature, faction),
    do:
      Caster.damageable?(Unit.target_fields(creature), %{
        type: :player,
        faction: faction,
        reputation: %{}
      })
end
