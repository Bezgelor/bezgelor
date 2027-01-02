defmodule BezgelorWorld.Shiphand.TheGauntletTest do
  @moduledoc """
  The Gauntlet in a real zone instance (ScriptCase), every packet checked by the client oracle when it is available: Pilot
  Taboro and the flight to the Proving Ground, the Bash Brothers, the electrified room, the Handler, the Swarm Pit, the Chamber
  of Choices, Faction Friction, the Main Event's three rounds and the judges in the Safe Zone, who end the mission.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.TheGauntlet

  @event 446
  # The Handler, Chompers and Spud.
  @handler [48_516, 48_518, 48_519]

  defp zone, do: shiphand_zone(TheGauntlet, TheGauntlet.Event, @event)

  test "from the shuttle to the judges: three rounds in the Main Event; gold with every optional objective" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(38_838), id: 7_701)
    flush()

    assert eventually(fn -> event(zone, @event) end, 3_000)
    for id <- [1951, 1957, 2001, 4707], do: assert(%{status: :active} = objective(zone, @event, id))
    assert %{status: :active} = objective(zone, @event, 1821)
    refute match?(%{status: :active}, objective(zone, @event, 1818))

    # Pilot Taboro (1821, the client's start flag), then everyone into the airlock (1818); the flight to the Proving Ground (phase 1).
    advance(zone, @event, 1821)
    await_status(zone, @event, 1818, :active)
    move(zone, player, wl(38_909))
    await_status(zone, @event, 1818, :succeeded)
    proving = await_teleport()
    assert_in_delta elem(proving.position, 2), elem(wl(38_910), 2), 1.0
    move(zone, player, proving.position)
    await_status(zone, @event, 1819, :succeeded)

    # The Bash Brothers, the electrified room (three switches), the Handler and his pets.
    assert eventually(fn -> count_of(zone, 48_454) == 1 and count_of(zone, 48_458) == 1 end, 10_000)
    kill_all(zone, [48_454, 48_458])
    await_status(zone, @event, 1822, :succeeded)
    await_status(zone, @event, 1837, :active)
    assert eventually(fn -> count_of(zone, 48_682) + count_of(zone, 48_683) + count_of(zone, 48_684) == 3 end, 10_000)
    # (two in the Generator Room's two halves and one beside the gate, not in the middle of the arena)
    for {lock, place} <- [{48_682, 38_977}, {48_683, 38_980}, {48_684, 38_981}],
        do: assert([_] = creatures_of(zone, lock, wl(place), 0.1))

    advance(zone, @event, 1837, 3)
    await_status(zone, @event, 1834, :active)
    assert eventually(fn -> count_of(zone, 48_516) == 1 end, 10_000)
    kill_all(zone, [48_516, 48_518, 48_519])
    await_status(zone, @event, 1834, :succeeded)

    # The Swarm Pit: its waves (each led by one kind), the Chamber of Choices.
    move(zone, player, wl(39_001))
    await_status(zone, @event, 1842, :succeeded)
    await_status(zone, @event, 1854, :active)
    assert eventually(fn -> count_of(zone, 48_461) + count_of(zone, 48_765) + count_of(zone, 48_793) == 3 end, 10_000)
    kill_all(zone, [48_461, 48_765, 48_793])
    await_status(zone, @event, 1854, :succeeded)
    move(zone, player, wl(39_559))
    await_status(zone, @event, 1977, :succeeded)
    assert eventually(fn -> count_of(zone, 49_218) == 1 end, 10_000)
    advance(zone, @event, 2001)

    # Faction Friction: the opposing faction's team.
    move(zone, player, wl(38_893))
    await_status(zone, @event, 1857, :succeeded)
    await_status(zone, @event, 1835, :active)
    assert eventually(fn -> count_of(zone, 48_689) == 1 and count_of(zone, 48_721) == 1 end, 10_000)
    kill_all(zone, [48_689, 48_695, 48_697])
    await_status(zone, @event, 1835, :succeeded)

    # The Main Event: the Goon Squad, Slice and Dice, the Shock King.
    move(zone, player, wl(39_109))
    await_status(zone, @event, 1858, :succeeded)
    await_status(zone, @event, 1869, :active)
    assert eventually(fn -> count_of(zone, 48_588) == 1 and count_of(zone, 48_557) == 0 end, 10_000)
    kill_all(zone, [48_588, 48_589, 48_591])
    await_status(zone, @event, 1869, :succeeded)
    assert eventually(fn -> count_of(zone, 48_557) == 1 and count_of(zone, 48_558) == 1 end, 10_000)
    kill_all(zone, [48_557, 48_558])
    await_status(zone, @event, 1871, :succeeded)
    assert eventually(fn -> count_of(zone, 48_554) == 1 end, 10_000)
    kill_all(zone, [48_554])
    await_status(zone, @event, 1874, :succeeded)

    # The optional objectives, then the judges in the Safe Zone.
    advance(zone, @event, 1951, 3)
    await_status(zone, @event, 1951, :succeeded)
    advance(zone, @event, 1957, 10)
    await_status(zone, @event, 1914, :active)
    advance(zone, @event, 1914)
    assert eventually(fn -> match?(%{status: :success}, event(zone, @event)) end, 10_000)
    assert event(zone, @event).medals == %{7_701 => 3}
    assert_action(zone, {:match, :finish, :success})
    assert_packets_accepted()
  end

  # Their Creature2 rows are Friendly To All (219), a faction that never starts a fight: the three stood by as their step
  # began, and the open gate leads on. The player is of level 50, eight above them: their own notice leaves such a player
  # alone (`CreatureCombat.level_factor/2`), and the mission is open to every level from 41.
  test "the Handler and his pets come at the player in the room as their step begins" do
    {zone, player, room} = electrified_room(7_702, 50)
    advance(zone, @event, 1837, 3)
    await_status(zone, @event, 1834, :active)

    # (nobody has touched them)
    for id <- @handler,
        do:
          assert(
            eventually(fn -> target_of(zone, id, room) == player end, 10_000),
            "#{id} stands by"
          )

    # Hostile, as the mission's other foes: their rows' 219 would only answer an attack.
    for id <- @handler,
        do: assert([%{entity: %{faction: 218}}] = creatures_of(zone, id, room, 60.0))
  end

  test "they leave one alone who has gone ahead, and the step waits for whoever comes back" do
    {zone, player, room} = electrified_room(7_703, 3)
    move(zone, player, wl(39_287))
    advance(zone, @event, 1837, 3)
    await_status(zone, @event, 1834, :active)
    assert eventually(fn -> Enum.all?(@handler, &(count_of(zone, &1) == 1)) end, 10_000)
    refute eventually(fn -> Enum.any?(@handler, &target_of(zone, &1, room)) end, 4_000)

    move(zone, player, room)
    kill_all(zone, @handler)
    await_status(zone, @event, 1834, :succeeded)
  end

  # The run up to the electrified room's switches: the zone, the player (of `level`) and the place they stand at.
  defp electrified_room(id, level) do
    zone = zone()

    player =
      enter_sturdy(zone, connection(), position: wl(38_838), id: id, character: [level: level])

    assert eventually(fn -> event(zone, @event) end, 3_000)
    advance(zone, @event, 1821)
    await_status(zone, @event, 1818, :active)
    move(zone, player, wl(38_909))
    proving = await_teleport()
    move(zone, player, proving.position)
    await_status(zone, @event, 1819, :succeeded)

    assert eventually(
             fn -> count_of(zone, 48_454) == 1 and count_of(zone, 48_458) == 1 end,
             10_000
           )

    kill_all(zone, [48_454, 48_458])
    await_status(zone, @event, 1837, :active)
    {zone, player, proving.position}
  end

  defp target_of(zone, id, room) do
    case creatures_of(zone, id, room, 60.0) do
      [unit] -> unit.ai.target_guid
      _ -> nil
    end
  end

  # On veteran the Darkspur who attack the contestants come as their veteran rows (Creature2 69275, 69276 and 69273 for
  # 49212, 49214 and 49213): their kills count too.
  test "on veteran, the Darkspur count for the contestants to save" do
    zone =
      start_zone(
        world_id: 2183,
        instance_id: 896_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, TheGauntlet, nil},
          {:public_event, [@event], TheGauntlet.Event, nil}
        ],
        instance: %{kind: :expedition, owner: nil, difficulty: 1, defeated: []}
      )

    enter_sturdy(zone, connection(), position: wl(38_838), id: 7_701)
    assert eventually(fn -> event(zone, @event) end, 3_000)

    darkspur = [69_275, 69_276, 69_273]
    assert eventually(fn -> Enum.all?(darkspur, &(count_of(zone, &1) == 1)) end, 10_000)
    assert Enum.all?([49_212, 49_214, 49_213], &(count_of(zone, &1) == 0))

    for {id, before} <- Enum.with_index(darkspur) do
      assert %{status: :active, count: ^before} = objective(zone, @event, 1951)
      kill_all(zone, [id])

      assert eventually(fn -> objective(zone, @event, 1951).count == before + 1 end, 5_000),
             "#{id}: #{inspect(objective(zone, @event, 1951))}"
    end

    await_status(zone, @event, 1951, :succeeded)
    assert script_errors(zone) == []
  end
end
