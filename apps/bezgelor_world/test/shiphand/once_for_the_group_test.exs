defmodule BezgelorWorld.Shiphand.OnceForTheGroupTest do
  @moduledoc """
  Issues 4266 and 4269: a unit of an expedition's step counts once for the whole group and is used up for everybody. In
  Evil from the Ether one crew log counted once for each player who read it; in Rage Logic a wrecked machine stood unused
  before the rest of the group, who could press it again for nothing.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.{EvilFromTheEther, RageLogic, RageLogicAsteroid, RageLogicSpeeders}
  alias BezgelorWorld.Zone.{Instance, PublicEvents}

  @evil 781
  @crew_log 71_234
  @spare_parts 71_322

  @rage 214
  @transmitter 44_528
  @thruster 32_365

  defp evil_zone, do: shiphand_zone(EvilFromTheEther, EvilFromTheEther.Event, @evil)

  defp rage_zone do
    start_zone(
      scripts: [
        {:map, :all, RageLogic, nil},
        {:map, :all, RageLogicAsteroid, nil},
        {:map, :all, RageLogicSpeeders, nil},
        {:public_event, [@rage], RageLogic.Event, nil}
      ]
    )
  end

  defp all(zone, id), do: creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0)
  defp count(zone, event, objective), do: objective(zone, event, objective).count

  defp hidden?(zone, player, unit),
    do: MapSet.member?(Instance.hidden_units(zone, player), unit.entity.guid)

  # The player walks to the unit, presses it, and answers the window its spell may open.
  defp use_unit(zone, player, %{entity: %{guid: guid, position: {x, y, z}}}) do
    move(zone, player, {x + 1.0, y, z})
    Instance.activate_unit(zone, player, guid, :cast, System.unique_integer([:positive]))
  end

  defp answer_interactions(zone, players) do
    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        for player <- players,
            answer <- [3, 1],
            do: Instance.client_side_interaction(zone, player, cast_id, answer)

        answer_interactions(zone, players)
    after
      0 -> :ok
    end
  end

  defp becomes?(zone, players, event, objective, n, timeout) do
    eventually(
      fn ->
        answer_interactions(zone, players)
        count(zone, event, objective) == n
      end,
      timeout
    )
  end

  test "Evil from the Ether: a crew log and a spare parts crate count once for the group, and are gone for everybody" do
    zone = evil_zone()

    [reader, second] =
      players =
      for id <- [7_701, 7_702], do: enter_sturdy(zone, connection(), position: wl(50_210), id: id)

    assert eventually(fn -> event(zone, @evil) end, 3_000)
    advance(zone, @evil, 4895)
    await_status(zone, @evil, 4908, :active)
    for player <- players, do: move(zone, player, wl(50_278))
    await_status(zone, @evil, 4908, :succeeded)
    assert eventually(fn -> count_of(zone, @crew_log) == 1 end, 10_000)

    # The first log. The second player is still on the ship, half a kilometre from it.
    [log] = all(zone, @crew_log)
    use_unit(zone, reader, log)
    assert becomes?(zone, players, @evil, 4947, 1, 10_000), "the log did not count"

    assert eventually(fn -> Enum.all?(players, &hidden?(zone, &1, log)) end, 5_000),
           "the log still stands before a player"

    use_unit(zone, second, log)
    refute becomes?(zone, players, @evil, 4947, 2, 4_000), "one log counted twice"

    # Who comes later does not find it either.
    third = enter_sturdy(zone, connection(), position: wl(50_688), id: 7_703)
    assert eventually(fn -> hidden?(zone, third, log) end, 5_000)

    # The three crates, each used by both players.
    advance(zone, @evil, 4937)
    await_status(zone, @evil, 4956, :active)
    assert eventually(fn -> count_of(zone, @spare_parts) == 3 end, 10_000)
    [crate | others] = all(zone, @spare_parts)
    use_unit(zone, reader, crate)
    assert becomes?(zone, players, @evil, 4956, 1, 10_000), "the crate did not count"
    assert eventually(fn -> Enum.all?(players, &hidden?(zone, &1, crate)) end, 5_000)
    use_unit(zone, second, crate)
    refute becomes?(zone, players, @evil, 4956, 2, 5_000), "one crate counted twice"

    # A player alone finishes the step with the others.
    for {other, n} <- Enum.with_index(others, 2) do
      refute hidden?(zone, second, other)
      use_unit(zone, second, other)
      assert becomes?(zone, players, @evil, 4956, n, 10_000), "crate #{n}"
    end

    await_status(zone, @evil, 4956, :succeeded)
    assert script_errors(zone) == []
  end

  test "Rage Logic: a machine wrecked by one player is gone for the other; a thruster, which the client shuts itself, stays" do
    zone = rage_zone()

    [wrecker, second] =
      players =
      for id <- [7_701, 7_702], do: enter_sturdy(zone, connection(), position: wl(24_958), id: id)

    assert eventually(fn -> event(zone, 213) end, 3_000)
    advance(zone, 213, 781)
    assert eventually(fn -> match?(%{status: :active}, event(zone, @rage)) end, 10_000)

    assert eventually(fn -> count_of(zone, @thruster) == 3 end, 10_000)
    [thruster | _] = all(zone, @thruster)
    use_unit(zone, wrecker, thruster)
    assert becomes?(zone, players, @rage, 784, 1, 10_000), "the thruster did not count"
    refute eventually(fn -> hidden?(zone, second, thruster) end, 3_000)

    advance(zone, @rage, 783, 50)
    advance(zone, @rage, 784, 2)
    await_status(zone, @rage, 786, :active)
    for player <- players, do: move(zone, player, wl(36_417))
    await_status(zone, @rage, 787, :active)
    assert eventually(fn -> count_of(zone, @transmitter) == 2 end, 10_000)

    [machine, other] = all(zone, @transmitter)
    use_unit(zone, wrecker, machine)
    assert becomes?(zone, players, @rage, 787, 1, 10_000), "the machine did not count"

    assert eventually(fn -> hidden?(zone, second, machine) end, 5_000),
           "the wrecked machine still stands before the other player"

    refute hidden?(zone, second, other)

    use_unit(zone, second, machine)
    refute becomes?(zone, players, @rage, 787, 2, 4_000)
    use_unit(zone, second, other)
    assert becomes?(zone, players, @rage, 787, 2, 10_000)
    assert script_errors(zone) == []
  end

  test "which steps a unit counts for once for the group" do
    objectives = %{
      1 => %{def: %{type: :activate_target_group}},
      2 => %{def: %{type: :activate_target_group_checklist}}
    }

    state = fn scope ->
      %{
        public_events: %PublicEvents{
          events: %{
            9 => %{
              status: :active,
              definition: %{scope: scope, once_for_group: [1]},
              objectives: objectives
            }
          }
        }
      }
    end

    # A checklist: only a unit that is an entry of it (Sanctuary's one holder takes all three relics, and is none).
    assert PublicEvents.once_for_group(state.(:instance), [1, 2], 0) == [1, 2]
    assert PublicEvents.once_for_group(state.(:instance), [1, 2], nil) == [1]
    assert PublicEvents.once_for_group(state.(:instance), [1, 2], 255) == [1]
    # An event of the open world counts a unit once for each player, as before.
    assert PublicEvents.once_for_group(state.(:area), [1, 2], 0) == []
  end
end
