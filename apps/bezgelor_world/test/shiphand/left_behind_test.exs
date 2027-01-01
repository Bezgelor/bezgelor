defmodule BezgelorWorld.Shiphand.LeftBehindTest do
  @moduledoc """
  An expedition that moves its group from place to place does it once, as a phase begins, and no way leads on foot
  from one place to the next. A player who enters the map at a place the group has left (woken at the Holo-Crypt,
  which is the instance's start; `/c stuck`; a late join), or who was offline or dead when the group moved, is taken
  after them, or the next step that gathers the group waits for ever: The Gauntlet's shuttle after the flight to the
  Proving Ground (issue 2720).
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.HoloCrypt
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.{DeepSpaceExploration, RageLogic, RageLogicSpeeders, Shiphand, TheGauntlet}

  # Longer than the wait before a player is taken along (2 s).
  @no_move_ms 3_500

  defp start_of(world) do
    %{position: position} = BezgelorData.Instances.start(BezgelorData.Instances.for_world(world))
    position
  end

  defp near?(%{position: at}, wl),
    do: assert(Context.distance(at, wl(wl)) < 2.0)

  defp gauntlet do
    zone = shiphand_zone(TheGauntlet, TheGauntlet.Event, 446)
    player = enter_sturdy(zone, connection(), position: start_of(2183), id: 7_701)
    assert eventually(fn -> event(zone, 446) end, 3_000)
    {zone, player}
  end

  # The flight has taken the group to the Proving Ground.
  defp flown do
    {zone, player} = gauntlet()
    advance(zone, 446, 1821)
    await_status(zone, 446, 1818, :active)
    move(zone, player, wl(38_909))
    await_status(zone, 446, 1818, :succeeded)
    there = await_teleport()
    near?(there, 38_910)
    move(zone, player, there.position)
    await_status(zone, 446, 1819, :succeeded)

    # (the arena's first bosses stand beside the arrival: nobody is taken there while they are fought)
    assert eventually(
             fn -> count_of(zone, 48_454) == 1 and count_of(zone, 48_458) == 1 end,
             10_000
           )

    kill_all(zone, [48_454, 48_458])
    await_status(zone, 446, 1822, :succeeded)

    # (a teleport inside an instance is a world change: the player leaves the map and enters it again)
    again(zone, player, there.position)
    {zone, player}
  end

  # The zone sees a world change into the same instance as the player leaving and entering again.
  defp again(zone, player, position) do
    assert {:ok, _entity, _spells} = Instance.transfer_out(zone, player, true)
    assert ^player = enter_sturdy(zone, connection(), position: position, id: 7_701)
  end

  test "The Gauntlet: a player who dies after the flight wakes at the shuttle and is taken to the Proving Ground" do
    {zone, player} = flown()

    # Every objective done or none: the Holo-Crypt of this place is its start, the shuttle.
    shuttle = start_of(2183)
    dead = %{world_id: 2183, position: wl(38_910)}
    assert {:ok, %{position: ^shuttle}, _} = HoloCrypt.instance(dead, fn _ -> true end)

    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    again(zone, player, shuttle)
    near?(await_teleport(10_000), 38_910)
    assert script_errors(zone) == []
  end

  test "The Gauntlet: a player who joins after the flight is taken to the Proving Ground" do
    {zone, _player} = flown()
    enter_sturdy(zone, connection(), position: start_of(2183), id: 7_702)
    near?(await_teleport(10_000), 38_910)
    assert script_errors(zone) == []
  end

  test "The Gauntlet: nobody is moved before the flight, nor from the arena after it" do
    {zone, _player} = gauntlet()
    enter_sturdy(zone, connection(), position: start_of(2183), id: 7_702)
    refute_receive {:teleport_to, _}, @no_move_ms

    {zone, player} = flown()
    # The Main Event, 307 m from the Proving Ground's arrival: they can walk from there.
    again(zone, player, wl(39_109))
    refute_receive {:teleport_to, _}, @no_move_ms
  end

  test "Rage Logic: a player who wakes on the Positron is taken to the asteroid" do
    zone = rage_logic()
    player = enter_sturdy(zone, connection(), position: start_of(1627), id: 7_701)
    assert eventually(fn -> event(zone, 213) end, 3_000)
    refute_receive {:teleport_to, _}, @no_move_ms

    advance(zone, 213, 781)
    near?(await_teleport(10_000), 24_756)
    again(zone, player, start_of(1627))
    near?(await_teleport(10_000), 24_756)
    assert script_errors(zone) == []
  end

  # (the speeders' script starts the assault, event 214, and lands the group)
  defp rage_logic do
    start_zone(
      scripts: [
        {:map, :all, RageLogic, nil},
        {:map, :all, RageLogicSpeeders, nil},
        {:public_event, [214], RageLogic.Event, nil}
      ]
    )
  end

  # Rage Logic with its one player at 24756, on the asteroid.
  defp asteroid do
    zone = rage_logic()
    player = enter_sturdy(zone, connection(), position: start_of(1627), id: 7_701)
    assert eventually(fn -> event(zone, 213) end, 3_000)
    advance(zone, 213, 781)
    near?(await_teleport(10_000), 24_756)
    assert eventually(fn -> event(zone, 214) end, 3_000)
    again(zone, player, wl(24_756))
    {zone, player}
  end

  # The factory's teleporter (24994) is 460 m from the corridor to Axiom's room (24962), and no way leads there on foot.
  test "Rage Logic: a player who was offline when the group went to Axiom's room is taken there" do
    {zone, player} = asteroid()
    assert Context.distance(wl(24_994), wl(24_962)) < 500.0

    assert {:ok, _entity, _spells} = Instance.transfer_out(zone, player, false)
    in_phase(zone, 214, 3)
    enter_sturdy(zone, connection(), position: wl(24_994), id: 7_701)
    near?(await_teleport(10_000), 24_962)

    # Once there, they stay.
    again(zone, player, wl(24_962))
    refute_receive {:teleport_to, _}, @no_move_ms
    assert script_errors(zone) == []
  end

  # A dead player is not teleported, and one who wakes where they lie does not enter the map again.
  test "Rage Logic: a player who was dead when the group went to Axiom's room is taken there once they live" do
    {zone, player} = asteroid()
    again(zone, player, wl(24_994))
    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    in_phase(zone, 214, 3)
    refute_receive {:teleport_to, _}, @no_move_ms

    # (what Wake Here and another player's resurrection do: alive again in place)
    assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    near?(await_teleport(10_000), 24_962)
    assert script_errors(zone) == []
  end

  test "The Gauntlet: a player is not taken into a fight, but does not wait for its end for ever" do
    {zone, player} = flown()
    late = enter_sturdy(zone, connection(), position: start_of(2183), id: 7_702)

    # The zone as it stands, with the first player in combat or not, looked at `ms` after the first look.
    zone_state = :sys.get_state(zone_pid(zone))
    script = zone_state.scripts.instances[{:map, TheGauntlet, nil}].state

    look = fn fighting, state, ms ->
      zone_state = %{zone_state | players_in_combat: MapSet.new(fighting)}
      ctx = Context.new(zone_state, {:map, TheGauntlet, nil}, nil, state, nil, %{}, ms)
      Shiphand.timer(ctx, 2183, {:catch_up, late}, nil)
    end

    wait = {:timer, {:catch_up, late}, 2_000}
    carried = {:teleport, late, {:world_location, 38_910}}

    assert {[^carried], _} = look.([], script, 0)

    assert {[^wait], waiting} = look.([player], script, 0)
    assert {[^wait], waiting} = look.([player], waiting, 299_000)
    # The fight ends, or five minutes are over.
    assert {[^carried], _} = look.([], waiting, 299_500)
    assert {[^carried], after_wait} = look.([player], waiting, 300_000)
    # The next time they wait anew.
    assert {[^wait], _} = look.([player], after_wait, 301_000)
  end

  defp zone_pid(zone), do: GenServer.whereis({:via, Registry, {BezgelorWorld.ZoneRegistry, zone}})

  # The phase alone, without its steps.
  defp in_phase(zone, event, phase) do
    :sys.replace_state(zone_pid(zone), fn state ->
      pe = BezgelorWorld.Zone.PublicEvents.get(state)

      events = Map.update!(pe.events, event, &%{&1 | phase: phase})
      Map.put(state, :public_events, %{pe | events: events})
    end)
  end

  test "Deep Space Exploration: taken to where the group is; the end is where it began, so a late join stays" do
    zone = shiphand_zone(DeepSpaceExploration, DeepSpaceExploration.Event, 447)
    player = enter_sturdy(zone, connection(), position: start_of(2188), id: 7_701)
    assert eventually(fn -> event(zone, 447) end, 3_000)

    # Aboard the Steel Serpent: from the start and from the ship on end; not from its far side, 575 m off.
    in_phase(zone, 447, 6)
    again(zone, player, start_of(2188))
    near?(await_teleport(10_000), 39_172)
    again(zone, player, wl(39_183))
    near?(await_teleport(10_000), 39_172)
    again(zone, player, wl(39_172))
    again(zone, player, {-519.0, -88.0, -952.0})
    refute_receive {:teleport_to, _}, @no_move_ms

    # The end is 85 m from the start: a late join can walk.
    in_phase(zone, 447, 11)
    enter_sturdy(zone, connection(), position: start_of(2188), id: 7_702)
    refute_receive {:teleport_to, _}, @no_move_ms
    assert script_errors(zone) == []
  end
end
