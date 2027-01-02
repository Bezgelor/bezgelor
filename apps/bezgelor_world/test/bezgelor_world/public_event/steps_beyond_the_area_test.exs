defmodule BezgelorWorld.PublicEvent.StepsBeyondTheAreaTest do
  @moduledoc """
  An event whose steps lie outside its area. The Iceblood Coven (858, Arcterra) starts at Bula the Blinding; its area
  reaches 300 units from there and a member left beyond 375, while the way goes on to Zura and Dura (330), the totem
  (490) and Kulgha's room (569). Nobody could be in the event and at its last steps at once. A member now stays while
  it stands in the circle the client gives a step that has opened, and the units of those steps stand at their steps.

  The other half: that circle is no way to be paid for nothing. Who only stands in it, far from the event's area and
  from its last step, gets nothing at the end, and a passer-by does not join there.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.PublicEvents, as: EventData
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Zone.PublicEvents

  @coven 858
  @bula 71_444
  @zura 71_442
  @dura 71_443
  @kulgha 70_448
  @entrance {-124.6, -1089.5, -181.5}
  # The client's WorldLocation2 of the steps 5056, 5057, 5152 and 5058.
  @sisters {-360.8, -1112.8, 48.0}
  @orbs {-231.2, -1150.3, 364.4}
  @totem {-264.9, -1142.6, 283.2}
  @throne {-231.8, -1150.3, 371.1}
  # In the 450 units around (-265.7, 1.0) of the step "Frosthounds" (5059), 671 from the entrance, 297 from Kulgha.
  @outskirts {-528.7, -1112.8, 353.0}
  # Beyond every step.
  @away {-1_200.0, -1112.8, 1_200.0}

  @still {0.0, 0.0, 0.0}
  @hit 1_000_000_000

  defp coven_zone, do: start_zone(public_events: [Definitions.get(@coven)])

  defp event(zone), do: public_events(zone)[@coven]

  defp step(zone, id),
    do: Enum.find(event(zone).objective_states, &(&1.id == id)).status

  # (with full health again: the zone gives a player the health of its level, and the coven's bosses hit)
  defp stand(zone, player, position) do
    sturdy(zone, player)
    :ok = Instance.player_moved(zone, player, position, @still)
  end

  defp sturdy(zone, player),
    do: Instance.update_entity(zone, player, &%{&1 | health: @hit, max_health: @hit})

  # A connection whose packets reach the test as `{name, {:sent, ...}}`.
  defp named_connection(name) do
    test = self()
    connection(spawn_link(fn -> relay(test, name) end))
  end

  defp relay(test, name) do
    receive do
      message -> send(test, {name, message})
    end

    relay(test, name)
  end

  # No ServerPublicEventLeave within `ms` (the zone is in a fight, so it is never quiet).
  defp assert_stays(ms),
    do: refute(List.keymember?(collect_packets_for(ms), :server_public_event_leave, 0))

  defp kill_at(zone, player, creature_id, place, count) do
    units =
      eventually(
        fn ->
          # (the living ones: Kulgha falls twice, close together)
          found =
            for c <- Instance.creatures_in_range(zone, place, 40.0),
                c.entity.creature_id == creature_id,
                do: c

          length(found) == count and found
        end,
        5_000
      )

    assert is_list(units), "#{count} of #{creature_id} should stand at #{inspect(place)}"

    for unit <- units, do: damage(zone, unit.entity.guid, player, @hit)
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # The circle the client gives an objective.
  defp circle(%{location: location}) do
    with true <- is_integer(location) and location > 0,
         {:ok, wl} <- BezgelorData.get_world_location(location) do
      {{wl.position0, wl.position1, wl.position2}, max(wl.radius, 5.0)}
    else
      _ -> nil
    end
  end

  # {event id, definition, objective id, its centre, its radius, distance from the event's anchor, leave radius}
  defp placed_steps do
    for {id, d} <- Definitions.all(),
        {anchor, _join, leave} <- [PublicEvents.area(id)],
        o <- EventData.template(id).objectives,
        o.id not in Map.get(d, :omit, []),
        {center, r} <- [circle(o)],
        do: {id, d, o.id, center, r, distance(center, anchor), leave}
  end

  test "The Iceblood Coven can be played to its end: the member stays in it from the entrance to Kulgha's room" do
    zone = coven_zone()
    player = enter(zone, connection(), position: @entrance, health: @hit)
    await_packet(:server_public_event_start, 4_000)
    sturdy(zone, player)

    kill_at(zone, player, @bula, @entrance, 1)
    assert eventually(fn -> step(zone, 5056) == :active end, 3_000)

    stand(zone, player, @sisters)
    kill_at(zone, player, @zura, @sisters, 1)
    kill_at(zone, player, @dura, @sisters, 1)
    assert eventually(fn -> step(zone, 5057) == :active end, 3_000)

    # Two rounds of the member check at every place beyond 375 units.
    stand(zone, player, @orbs)
    assert_stays(2_500)
    kill_at(zone, player, @kulgha, @orbs, 1)
    assert eventually(fn -> step(zone, 5152) == :active end, 3_000)

    stand(zone, player, @totem)

    assert eventually(fn -> step(zone, 5058) == :active end, 4_000),
           "standing at the totem is the step"

    stand(zone, player, @throne)
    assert_stays(2_500)
    kill_at(zone, player, @kulgha, @throne, 1)
    await_packet(:server_public_event_end, 4_000)
    await_packet(:server_experience_gained, 4_000)

    assert %{status: :success} = event(zone)
    assert script_errors(zone) == []
  end

  test "a member beyond every step leaves, and comes back at a step it took part from" do
    zone = coven_zone()
    player = enter(zone, connection(), position: @entrance, health: @hit)
    await_packet(:server_public_event_start, 4_000)

    stand(zone, player, @away)
    await_packet(:server_public_event_leave, 4_000)
    assert %{members: 0} = event(zone)

    stand(zone, player, @sisters)
    await_packet(:server_public_event_start, 4_000)
    assert %{members: 1, status: :active} = event(zone)

    # A lost connection at the totem: the player enters the zone there again.
    {:ok, _} = Instance.leave(zone, player)
    assert eventually(fn -> event(zone).members == 0 end, 3_000)
    enter(zone, connection(), position: @totem, health: @hit)
    await_packet(:server_public_event_start, 4_000)
    assert %{members: 1, status: :active} = event(zone)
  end

  test "a passer-by at a step far from the entrance does not join" do
    zone = coven_zone()
    enter(zone, connection(), position: @entrance, health: @hit)
    await_packet(:server_public_event_start, 4_000)

    enter(zone, named_connection(:passer_by), id: 7_702, position: @outskirts, health: @hit)
    refute_receive {:passer_by, {:sent, :server_public_event_start, _, _}}, 2_500
    assert %{members: 1} = event(zone)
  end

  test "who only stood by far away is paid nothing; who stands at the last step or at the entrance is, as before" do
    zone = coven_zone()

    # Three members without a single hit. The steps are advanced by a GM, so nobody has a contribution.
    enter(zone, named_connection(:at_entrance), id: 7_701, position: @entrance, health: @hit)
    healer = enter(zone, named_connection(:healer), id: 7_702, position: @entrance, health: @hit)
    idler = enter(zone, named_connection(:idler), id: 7_703, position: @entrance, health: @hit)
    assert eventually(fn -> match?(%{members: 3}, event(zone)) end, 4_000)

    for {objective, count} <- [{5055, 1}, {5056, 2}, {5057, 1}, {5152, 1}],
        do: assert(:ok = activity(zone, {:advance, @coven, objective, count}))

    assert step(zone, 5058) == :active

    stand(zone, healer, @throne)
    stand(zone, idler, @outskirts)
    refute_receive {_, {:sent, :server_public_event_leave, _, _}}, 2_500
    assert %{members: 3} = event(zone)

    assert :ok = activity(zone, {:advance, @coven, 5058, 1})
    assert %{status: :success} = event(zone)

    for name <- [:at_entrance, :healer, :idler],
        do: assert_receive({^name, {:sent, :server_public_event_end, _, _}}, 3_000)

    assert_receive {:at_entrance, {:sent, :server_experience_gained, _, _}}, 3_000
    assert_receive {:healer, {:sent, :server_experience_gained, _, _}}, 3_000
    refute_receive {:idler, {:sent, :server_experience_gained, _, _}}, 1_000
    assert script_errors(zone) == []
  end

  test "a run is reset when only members who stood by far away are left; one who took part keeps it open" do
    zone = start_zone(public_events: [Map.put(Definitions.get(@coven), :idle_reset_ms, 2_000)])

    fighter =
      enter(zone, named_connection(:fighter), id: 7_701, position: @entrance, health: @hit)

    idler = enter(zone, named_connection(:idler), id: 7_702, position: @entrance, health: @hit)
    assert eventually(fn -> match?(%{members: 2}, event(zone)) end, 4_000)

    kill_at(zone, fighter, @bula, @entrance, 1)
    assert eventually(fn -> step(zone, 5056) == :active end, 3_000)

    # Both far from the area and from the last step: the one who fought keeps the run open.
    stand(zone, fighter, @outskirts)
    stand(zone, idler, @outskirts)
    refute_receive {_, {:sent, :server_public_event_leave, _, _}}, 4_500
    assert %{members: 2, status: :active} = event(zone)

    # The fighter goes home. Near the entrance the other one keeps the run open, as in every event ...
    stand(zone, idler, @entrance)
    stand(zone, fighter, @away)
    assert_receive {:fighter, {:sent, :server_public_event_leave, _, _}}, 4_000
    refute_receive {:idler, {:sent, :server_public_event_leave, _, _}}, 4_500
    assert %{members: 1, status: :active} = event(zone)

    # ... and far away no longer.
    stand(zone, idler, @outskirts)
    assert_receive {:idler, {:sent, :server_public_event_leave, _, _}}, 6_000
    refute match?(%{status: :active}, event(zone))
    assert script_errors(zone) == []
  end

  test "The Iceblood Coven is the only event with a step beyond the area its members keep" do
    steps = placed_steps()
    assert length(steps) > 100

    beyond = for {id, _d, oid, _center, _r, far, leave} <- steps, far > leave, do: {id, oid}
    assert Enum.sort(beyond) == [{@coven, 5057}, {@coven, 5058}, {@coven, 5152}]

    # No other event's circle reaches further than its members could go before.
    reaching =
      for {id, _d, _oid, _center, r, far, leave} <- steps,
          far + r > leave + 1.0,
          uniq: true,
          do: id

    assert reaching == [@coven]
  end

  test "the units of a step outside the event's area stand at that step" do
    checked =
      for {id, d, oid, center, r, far, _leave} <- placed_steps(),
          {anchor, join, _} = PublicEvents.area(id),
          far > join,
          spec <- Map.get(d.objective_spawns, oid, []),
          uniq: true do
        {ax, ay, az} = anchor
        {ox, oy, oz} = spec.offset
        away = distance({ax + ox, ay + oy, az + oz}, center)
        assert away <= r, "event #{id}, step #{oid}: its units stand #{round(away)} from it"
        {id, oid}
      end

    assert Enum.sort(checked) == [{@coven, 5056}, {@coven, 5057}, {@coven, 5058}]
  end
end
