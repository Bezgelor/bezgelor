defmodule BezgelorWorld.Script.MapScriptsTest do
  @moduledoc """
  NexusForever's map scripts, ported: the zone intro cinematics (Northern
  Wilds, Everstar Grove, Crimson Isle, Levian Bay) for players without the
  zone's first quest, the New Player Experience's on the first entry, and the cinematic
  queue (ClientCinematicState Ended plays the next). Every packet is checked by
  the client's parser.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Registry

  alias BezgelorWorld.Scripts.{
    CrimsonIsleMapScript,
    EverstarGroveMapScript,
    LevianBayMapScript,
    NorthernWildsMapScript,
    TutorialMap
  }

  @intro_scripts [
    {NorthernWildsMapScript, 426, 3480},
    {EverstarGroveMapScript, 990, 6296},
    {CrimsonIsleMapScript, 870, 5593},
    {LevianBayMapScript, 1387, 6780}
  ]

  test "the registry binds each map script to its world (NF ScriptFilterOwnerId)" do
    for {module, world, _quest} <- @intro_scripts ++ [{TutorialMap, 3460, nil}] do
      assert {module, nil} in Registry.lookup(:map, world),
             "#{inspect(module)} not bound to #{world}"
    end
  end

  test "Northern Wilds: a player without Reporting for Duty gets the arrival cinematic, whole and accepted" do
    zone = start_zone(scripts: [{:map, :all, NorthernWildsMapScript, nil}])
    guid = enter(zone, connection(), position: {4110.0, -660.0, -5145.0})

    notify = await_packet(:server_cinematic_notify)
    # Flags 7 (EndImmediate | Unknown2 | NotifyServer), cancel 2, 11 s, CinematicId 35.
    assert <<7::little-16, 2::little-16, 11_000::little-32, _::binary>> = notify
    assert await_packet(:server_cinematic_complete) == <<>>
    assert_action(zone, {:cinematic, ^guid, BezgelorWorld.Cinematic.NorthernWildsOnCreate})
  end

  test "Northern Wilds: a player who has Reporting for Duty gets no cinematic" do
    zone = start_zone(scripts: [{:map, :all, NorthernWildsMapScript, nil}])
    id = 7_000 + System.unique_integer([:positive])

    BezgelorWorld.Quest.MemoryStore.save_quest(id, %{
      id: 3480,
      state: 3,
      flags: 0,
      objectives: [],
      reset: nil
    })

    enter(zone, connection(), id: id)
    refute_packet(:server_cinematic_notify, 500)
    refute Enum.any?(actions(zone), &match?({_, {:cinematic, _, _}}, &1))
  end

  test "every intro script plays its cinematic only without its quest" do
    for {module, _world, quest} <- @intro_scripts do
      assert module.quest() == quest
      zone = start_zone(scripts: [{:map, :all, module, nil}])
      enter(zone, connection())
      await_packet(:server_cinematic_notify)
      await_packet(:server_cinematic_complete)
    end
  end

  test "the tutorial cinematic plays on the first entry; a second cinematic waits for ClientCinematicState Ended" do
    zone =
      start_zone(
        world_id: 3460,
        instance_id: 900_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, TutorialMap, nil}, {:map, :all, NorthernWildsMapScript, nil}]
      )

    guid = enter(zone, connection())

    # Both scripts queue a cinematic: the tutorial's (50 s) plays, Northern Wilds' waits.
    <<_::16, _::16, duration::little-32, _::binary>> = await_packet(:server_cinematic_notify)
    assert duration in [50_000, 11_000]
    await_packet(:server_cinematic_complete)
    refute_packet(:server_cinematic_notify, 300)

    # The client reports the first cinematic ended: the second plays.
    Instance.cinematic_state(zone, guid, 3)
    <<_::16, _::16, second::little-32, _::binary>> = await_packet(:server_cinematic_notify)
    assert second != duration
    await_packet(:server_cinematic_complete)
  end

  # Levian Bay's landed transport (production report 21, bez-tdwd): the world unit leaves the
  # arriving player's view while the arrival cinematic lands its own copy, and comes back after.
  @landed_ship 50_576
  @ship_at {-3853.9, -980.6, -6029.7}
  @near_ship {-3850.0, -980.2, -6035.0}

  defp levian_bay_zone,
    do:
      start_zone(
        world_id: 1387,
        instance_id: 910_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, LevianBayMapScript, nil}]
      )

  defp landed_ship(zone) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, @landed_ship, @ship_at, 5.0)
    guid
  end

  test "Levian Bay: the landed transport leaves the arriving player's view for the cinematic and comes back when it ends" do
    assert LevianBayMapScript.hide_during() == [@landed_ship]
    zone = levian_bay_zone()
    ship = landed_ship(zone)

    guid =
      enter(zone, connection(),
        id: 7_100 + System.unique_integer([:positive]),
        position: @near_ship
      )

    assert_receive {:connection_message, {:hide_creature, ^ship}}, 3_000
    await_packet(:server_cinematic_notify)
    await_packet(:server_cinematic_complete)
    refute_received {:connection_message, {:unhide_creature, ^ship}}

    # The zone-entry view reads `hidden_units/2`: a player entering the zone is not sent the ship
    # with the rest of the creatures in range (vm1, 2026-11-30: a new Dominion character saw the
    # landed transport already standing there, because that set left out a script's hides).
    assert MapSet.member?(Instance.hidden_units(zone, guid), ship)

    # The client reports the cinematic ended: the ship is back for this player.
    Instance.cinematic_state(zone, guid, 3)
    assert_receive {:connection_message, {:unhide_creature, ^ship}}, 3_000
    refute MapSet.member?(Instance.hidden_units(zone, guid), ship)
  end

  test "Levian Bay: a player who already has Lighting the Way sees the landed transport at once" do
    zone = levian_bay_zone()
    ship = landed_ship(zone)
    id = 7_200 + System.unique_integer([:positive])

    BezgelorWorld.Quest.MemoryStore.save_quest(id, %{
      id: 6780,
      state: 3,
      flags: 0,
      objectives: [],
      reset: nil
    })

    enter(zone, connection(), id: id, position: @near_ship)
    refute_packet(:server_cinematic_notify, 500)
    refute_received {:connection_message, {:hide_creature, ^ship}}
  end

  test "Levian Bay: a player who leaves mid-cinematic leaves nothing behind; the hold's timer is harmless" do
    zone = levian_bay_zone()
    ship = landed_ship(zone)

    guid =
      enter(zone, connection(),
        id: 7_300 + System.unique_integer([:positive]),
        position: @near_ship
      )

    assert_receive {:connection_message, {:hide_creature, ^ship}}, 3_000

    Instance.leave(zone, guid)

    # The fallback (49 s after the start) firing after the player left does nothing and fails nothing.
    trigger(zone, "LevianBayMapScript", :on_timer, [{:intro_hold, guid}, guid])
    refute_receive {:connection_message, {:unhide_creature, ^ship}}, 500
    assert script_errors(zone) == []
  end

  # Everstar Grove's landed Aurin ship: the cinematic lands its own copy in the same place.
  @aurin_ship 48_242
  @aurin_ship_at {-773.25, -904.22, -2269.52}
  @near_aurin_ship {-771.82, -904.29, -2269.56}

  test "Everstar Grove: the landed Aurin ship leaves the arriving player's view for the cinematic and comes back when it ends" do
    assert EverstarGroveMapScript.hide_during() == [@aurin_ship]

    zone =
      start_zone(
        world_id: 990,
        instance_id: 920_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, EverstarGroveMapScript, nil}]
      )

    assert [%{entity: %{guid: ship}}] = creatures_of(zone, @aurin_ship, @aurin_ship_at, 5.0)

    # The cinematic's hide-all cannot do it: the client leaves the cinematic actors' ids out of
    # it (0x140459330), and a creature's id looks like one.
    assert Bitwise.band(ship, 0xC000_0000) == 0x4000_0000

    guid =
      enter(zone, connection(),
        id: 7_400 + System.unique_integer([:positive]),
        position: @near_aurin_ship
      )

    assert_receive {:connection_message, {:hide_creature, ^ship}}, 3_000
    await_packet(:server_cinematic_notify)
    await_packet(:server_cinematic_complete)
    refute_received {:connection_message, {:unhide_creature, ^ship}}
    assert MapSet.member?(Instance.hidden_units(zone, guid), ship)

    Instance.cinematic_state(zone, guid, 3)
    assert_receive {:connection_message, {:unhide_creature, ^ship}}, 3_000
    refute MapSet.member?(Instance.hidden_units(zone, guid), ship)
  end

  test "an intro without hide_during hides nothing and needs no end hook" do
    assert NorthernWildsMapScript.hide_during() == []
    refute function_exported?(NorthernWildsMapScript, :on_cinematic_end, 3)
  end
end
