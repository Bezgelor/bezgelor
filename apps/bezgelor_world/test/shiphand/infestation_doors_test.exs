defmodule BezgelorWorld.Shiphand.InfestationDoorsTest do
  @moduledoc """
  Infestation's doors (`BezgelorWorld.Scripts.InfestationDoors`): a Creature2 22494 on each of the map's three door props
  keeps it shut; the airlock off the Blue Sparrow opens by itself when the vents are closed (retail), the way into the
  Medical Hallway when the hull breaches are sealed, the Medical Bay's door at its panel (`Scripts.InfestationShip`, retail),
  which shuts again behind the group.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.{Infestation, InfestationDoors, InfestationShip}

  @event 95
  @door 22_494
  @proceed {0.03, -499.88, 26.0}
  # (area prop => where it stands)
  @doors %{1_070_889 => {0.01, -497.2, 100.75}, 2_209_465 => {-72.39, -512.68, 139.18}, 1_070_904 => {-34.13, -522.84, 86.57}}

  defp zone do
    # (the real world and an expedition instance: the doors are the instance document's phase 0 spawns)
    start_zone(
      world_id: 1232,
      instance_id: 891_000 + System.unique_integer([:positive]),
      instance: %{kind: :expedition, owner: {:solo, 1}},
      scripts: [
        {:map, :all, Infestation, nil},
        {:map, :all, InfestationDoors, nil},
        {:map, :all, InfestationShip, nil},
        {:public_event, [@event], Infestation.Event, nil}
      ]
    )
  end

  defp door(zone, prop) do
    [door] = creatures_of(zone, @door, @doors[prop], 1.0)
    door
  end

  defp open?(door), do: {12, 2, 4} in ServerEntityCreate.from_creature(door).stats

  test "a door on each of the three props, shut" do
    zone = zone()
    _player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_711)

    for prop <- Map.keys(@doors) do
      create = ServerEntityCreate.from_creature(door(zone, prop))
      assert create.active_prop_id == prop
      assert create.entity_type == 4
      refute open?(door(zone, prop))
    end
  end

  test "the airlock opens when the vents are closed; the way into the hallway when the breaches are sealed" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_712)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)

    move(zone, player, @proceed)
    await_status(zone, @event, 228, :active)
    advance(zone, @event, 228, 3)
    await_status(zone, @event, 228, :succeeded)

    assert eventually(fn -> open?(door(zone, 1_070_889)) end, 5_000)
    refute open?(door(zone, 2_209_465))
    refute open?(door(zone, 1_070_904))

    # (entering the Cargo Bay brings the hull breaches: Scripts.InfestationShip)
    move(zone, player, {-97.61, -502.73, 138.69})
    await_status(zone, @event, 1007, :active)
    advance(zone, @event, 1007, 6)
    await_status(zone, @event, 1007, :succeeded)
    assert eventually(fn -> open?(door(zone, 2_209_465)) end, 5_000)
    refute open?(door(zone, 1_070_904)), "the Medical Bay's door waits for its panel"
  end

  # Report 3124 stood at the shut airlock, 86 m past the start. "Proceed onto the cargo ship" (1005), which brings the
  # vents, counted only inside a circle of 5 m round (0.03, 26.0), looked at once a second.
  test "issue 2581: a player who is already at the airlock has boarded: the vents come and closing them opens it" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_714)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)
    assert %{status: :active} = objective(zone, @event, 1005)

    move(zone, player, {-1.3, -497.8, 97.6})
    await_status(zone, @event, 1005, :succeeded)
    await_status(zone, @event, 228, :active)
    assert eventually(fn -> count_of(zone, 22_493) == 3 end, 5_000)

    advance(zone, @event, 228, 3)
    assert eventually(fn -> open?(door(zone, 1_070_889)) end, 5_000)
    assert script_errors(zone) == []
  end

  # (the client's row of the step counts one player: PublicEventObjective 1005, count 1)
  # {12.0, -499.0, 30.0} lies by the hall's wall, 12.7 m from the old circle's middle: who kept to the wall ran past it.
  test "issue 2581: one player of a group boards for all by the hall's wall, while another is still at the start" do
    zone = zone()
    first = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_715)
    _behind = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_716)
    flush()
    assert eventually(fn -> match?(%{members: 2}, event(zone, @event)) end, 3_000)
    # (longer than one look: the place where a run starts is not aboard)
    Process.sleep(1_200)
    assert %{status: :active} = objective(zone, @event, 1005)

    move(zone, first, {12.0, -499.0, 30.0})
    await_status(zone, @event, 1005, :succeeded)
    await_status(zone, @event, 228, :active)
    assert script_errors(zone) == []
  end

  test "the Medical Bay's door opens at its panel and shuts behind the group" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_713)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)

    [panel] = creatures_of(zone, 22_662, {-28.65, -520.41, 88.66}, 1.0)
    assert ServerEntityCreate.from_creature(panel).initial_commands == :explicit, "kept at its height on the wall"
    refute open?(door(zone, 1_070_904))

    trigger(zone, "InfestationShip", :on_activate, [%{guid: player}, %{creature_id: 22_662, guid: panel.entity.guid}, :activate])
    assert eventually(fn -> open?(door(zone, 1_070_904)) end, 5_000)

    # (a step inside: the door shuts behind)
    move(zone, player, {-34.19, -522.65, 82.23})
    assert eventually(fn -> not open?(door(zone, 1_070_904)) end, 5_000)

    # (the panel inside opens it again, for whoever is shut in)
    [inside] = creatures_of(zone, 22_662, {-39.85, -520.41, 84.54}, 1.0)
    trigger(zone, "InfestationShip", :on_activate, [%{guid: player}, %{creature_id: 22_662, guid: inside.entity.guid}, :activate])
    assert eventually(fn -> open?(door(zone, 1_070_904)) end, 5_000)
  end
end
