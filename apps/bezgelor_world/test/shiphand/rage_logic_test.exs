defmodule BezgelorWorld.Shiphand.RageLogicTest do
  @moduledoc """
  Rage Logic in a real zone instance (ScriptCase), every packet checked by the client oracle when it is available: the vehicle
  choice on the Positron (event 213) takes the group down to the asteroid and begins event 214; the Ragebots, the thrusters, the
  factory, the signal relay, the teleporter (the group is taken to Axiom's control room) and Axiom.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.RageLogic

  @lobby 213
  @event 214

  defp zone, do: shiphand_zone(RageLogic, RageLogic.Event, @event)

  # A quest the test character holds before entering, with its one step at 0.
  defp hold(quest_id) do
    on_exit(fn -> MemoryStore.reset(7_701) end)

    MemoryStore.save_quest(7_701, %{id: quest_id, state: 1, flags: 0, objectives: [0], reset: nil})
  end

  defp held(quest_id), do: MemoryStore.dump(7_701).quests[quest_id]

  test "the vehicle choice begins the assault; the assault ends with Axiom; gold with every optional objective" do
    # "Expedition: Rage Logic" (6837), and "Expedition: Evil from the Ether!" (10114), whose step
    # names the same placeholder unit.
    hold(6837)
    hold(10_114)
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(24_958), id: 7_701)
    flush()

    # The Positron: event 213, one objective.
    assert eventually(fn -> event(zone, @lobby) end, 3_000)
    assert %{status: :active} = objective(zone, @lobby, 781)
    assert event(zone, @event) == nil
    advance(zone, @lobby, 781)
    assert eventually(fn -> match?(%{status: :active}, event(zone, @event)) end, 10_000)
    down = await_teleport()
    assert_in_delta elem(down.position, 0), elem(wl(24_756), 0), 1.0

    assert held(6837).objectives == [0],
           "the vehicle choice (213) is not the end of the expedition"

    # The asteroid: the Ragebots stand on it from the start of event 214.
    for id <- [783, 1493, 1496, 1499, 4704], do: assert(%{status: :active} = objective(zone, @event, id))
    assert eventually(fn -> count_of(zone, 43_827) == 6 and count_of(zone, 32_365) == 3 end, 10_000)

    # A kill is credit like any other (a Ragebot Swarmer is on the surface).
    swarmer = hd(creatures_of(zone, 32_302, {0.0, 0.0, 0.0}, 100_000.0))
    damage(zone, swarmer.entity.guid, player_guid(), 100_000_000)
    assert eventually(fn -> match?(%{count: 1}, objective(zone, @event, 783)) end, 10_000)

    advance(zone, @event, 783, 49)
    await_status(zone, @event, 783, :succeeded)
    kill_all(zone, [43_827])
    await_status(zone, @event, 1493, :succeeded)

    # The three thrusters, then the factory's door (phase 2 comes in when 786 opens).
    await_status(zone, @event, 784, :active)
    advance(zone, @event, 784, 3)
    await_status(zone, @event, 786, :active)
    assert eventually(fn -> count_of(zone, 32_420) == 1 and count_of(zone, 44_528) == 2 and count_of(zone, 32_323) == 10 end, 10_000)
    move(zone, player, wl(36_417))
    await_status(zone, @event, 786, :succeeded)

    # The factory: six machines, twenty defenders, ten infected Freebots; the Drillers hacked and the Overseerbots killed for the medal.
    for id <- [787, 789, 788], do: assert(%{status: :active} = objective(zone, @event, id))
    advance(zone, @event, 787, 6)
    advance(zone, @event, 789, 20)
    kill_all(zone, [32_323])
    advance(zone, @event, 1496, 3)
    kill_all(zone, [44_232])
    await_status(zone, @event, 1499, :succeeded)
    for id <- [787, 789, 788], do: await_status(zone, @event, id, :succeeded)

    # The signal relay, the teleporter: the group is taken to Axiom's control room (phase 3).
    advance(zone, @event, 1529)
    await_status(zone, @event, 790, :active)
    move(zone, player, wl(24_994))
    await_status(zone, @event, 790, :succeeded)
    up = await_teleport()
    assert_in_delta elem(up.position, 0), elem(wl(49_650), 0), 1.0
    assert eventually(fn -> count_of(zone, 32_326) == 1 end, 10_000)
    move(zone, player, wl(51_033))
    await_status(zone, @event, 5107, :succeeded)

    # Axiom.
    await_status(zone, @event, 791, :active)
    kill_all(zone, [32_326])
    assert eventually(fn -> match?(%{status: :success}, event(zone, @event)) end, 10_000)
    assert event(zone, @event).medals == %{7_701 => 3}

    # The end of the run does its quest, and not the other expedition's.
    assert eventually(fn -> held(6837).objectives == [1] end, 5_000),
           "6837 is not done: #{inspect(held(6837))}"

    assert held(6837).state == QuestLog.state(:achieved)
    assert held(10_114).objectives == [0]
    assert_action(zone, {:match, :finish, :success})
    assert_packets_accepted()
  end

  test "ending the vehicle choice does not end the match" do
    zone = zone()
    enter_sturdy(zone, connection(), position: wl(24_958), id: 7_701)
    flush()
    assert eventually(fn -> event(zone, @lobby) end, 3_000)
    advance(zone, @lobby, 781)
    assert eventually(fn -> match?(%{status: :active}, event(zone, @event)) end, 10_000)
    refute Enum.any?(actions(zone), &match?({:match, :finish, _}, &1))
  end
end
