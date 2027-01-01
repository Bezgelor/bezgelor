defmodule BezgelorWorld.Zone.ExitUnitsTest do
  @moduledoc """
  Production reports 7, 9 (bez-in1x) and 16 (bez-pcj2): the Ship Controls of "Last Resistance"
  (5594, Crimson Isle) and the Portal to Celestion of "The Path to Celestion" (6844, Everstar Grove)
  have activate spells that are Activate only; using them now moves the player
  (`BezgelorWorld.ObjectiveTeleports`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import ExUnit.CaptureLog

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # ClientActivateUnitCast; the activate spell is a ClientSideInteraction (the yes/no prompt),
  # answered yes as the client's window would.
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> flunk("no spell start")
    end
  end

  defp unit(zone, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 30.0)
    creature.entity.guid
  end

  # The Bloodfire Village Taxi Kiosk (Creature2 10892) on the landing pad.
  defp landed_at_the_kiosk?(%{position: {x, _, z}}),
    do: :math.sqrt((x + 5743.1) ** 2 + (z + 615.1) ** 2) < 15.0

  test "the Ship Controls on the dock launch the ship: the step is credited and the player goes to Deradune",
       %{id: id} do
    # At the last step: the station sabotaged (8249) and 8365 done.
    MemoryStore.save_quest(id, %{id: 5594, state: 1, flags: 2, objectives: [1, 1, 0], reset: nil})
    zone = start_zone(world_id: 870, instance_id: 800_000 + System.unique_integer([:positive]))
    # Where the player of report 7 stood on the dock.
    at = {-8021.9, -926.6, -1277.7}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 5], health: 10_000)
    collect_packets(200)

    press(zone, guid, unit(zone, 39962, at))

    assert_receive {:teleport_to, location}, 6_000
    assert location.world_id == 22
    assert landed_at_the_kiosk?(location)
    assert get_in(MemoryStore.dump(id), [:quests, 5594, :objectives]) |> Enum.at(2) == 1
  end

  test "the Portal to Celestion takes a player on The Path to Celestion into Celestion", %{id: id} do
    MemoryStore.save_quest(id, %{id: 6844, state: 1, flags: 2, objectives: [0], reset: nil})
    zone = start_zone(world_id: 990, instance_id: 800_000 + System.unique_integer([:positive]))
    # Beside the portal (its activation reaches 5 m).
    at = {652.0, -957.6, -3287.0}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 4], health: 10_000)
    collect_packets(200)

    press(zone, guid, unit(zone, 32269, at))

    assert_receive {:teleport_to, location}, 6_000
    assert location.world_id == 51
    # Greenbough Glen, where a test character stood on a test server (the quest's receiver, Glenview's Bulwark in
    # zone 1569, was 158 m away in another zone).
    assert location.world_zone == 1558
    assert location.position == {883.349, -908.834, -3116.26}
    # The entry for anyone else does not move them a second time.
    refute_receive {:teleport_to, _}, 500
  end

  # A player who beat the Firestorm Tank and never took The Path to Celestion, or dropped it: the client offers the
  # portal, the yes went through and nothing happened.
  test "the Portal to Celestion takes a player without The Path to Celestion to the same place",
       %{id: id} do
    zone = start_zone(world_id: 990, instance_id: 800_000 + System.unique_integer([:positive]))
    at = {652.0, -957.6, -3287.0}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 6], health: 10_000)
    collect_packets(200)

    press(zone, guid, unit(zone, 32269, at))

    assert_receive {:teleport_to, location}, 6_000
    assert location.world_id == 51
    assert location.world_zone == 1558
    assert location.position == {883.349, -908.834, -3116.26}
    refute_receive {:teleport_to, _}, 500
  end

  # Production report 830: the Exile Hoverbike outside Woodhaven (Creature2 60247, A Visit to the Doctor 6659)
  # did nothing. Its activation (Spell4 70672) is a yes/no whose only effect is Activate; it now moves the
  # player to the end of the hoverbike's own spline (Spline2 20065), 13 m from the quest's receiver in
  # Grimveil Enclave.
  test "the Woodhaven hoverbike takes a player on A Visit to the Doctor to Grimveil", %{id: id} do
    MemoryStore.save_quest(id, %{id: 6659, state: 1, flags: 2, objectives: [], reset: nil})
    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
    # Beside the hoverbike (spawn 6021; its activation reaches 5 m).
    at = {1262.0, -948.0, -2344.0}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 9], health: 10_000)
    collect_packets(200)

    press(zone, guid, unit(zone, 60247, at))

    assert_receive {:teleport_to, location}, 6_000
    assert location.world_id == 51
    assert location.world_zone == 1577
    assert location.position == {1656.851, -908.621, -1845.818}
  end

  # The report after 1.1.0: "Portal from Everstar Grove does not take you back" (world 51, zone 2447).
  # The portal beside the Celestion arrival (Creature2 37049) casts Spell4 44214, a yes/no whose only
  # effects are Activate and a RavelSignal for retail's script: nothing in the client data moves the player.
  # A test build moved the player to Everstar Grove from it and the client crashed after the move (client
  # test of 2026-12-01). The cast now leaves its RavelSignal row out of the ServerSpellGo
  # (BezgelorWorld.Spell.SupportEffects) and the portal moves the player again: in the client test of
  # 2026-12-06 (sheet case B17, quest 6844 in the log) the player arrived in Everstar Grove, stayed, relogged
  # and took the Portal to Celestion back, with no crash. The landing spot is a guess (objective_teleports.json).
  describe "the Portal from Everstar Grove in Celestion" do
    # Beside the portal (its activation reaches 2 m).
    @celestion_portal {883.5, -909.8, -3133.6}

    for {name, quest} <- [
          {"on The Path to Celestion",
           %{id: 6844, state: 1, flags: 2, objectives: [1], reset: nil}},
          {"after The Path to Celestion",
           %{id: 6844, state: 3, flags: 2, objectives: [1], reset: nil}}
        ] do
      test "takes a player #{name} back to Everstar Grove", %{id: id} do
        MemoryStore.save_quest(id, unquote(Macro.escape(quest)))
        zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))

        guid =
          enter(zone, connection(),
            id: id,
            position: @celestion_portal,
            character: [level: 5],
            health: 10_000
          )

        collect_packets(200)

        press(zone, guid, unit(zone, 37049, @celestion_portal))

        # The yes went through (the cast goes off, its Go accepted by the client's parser when the
        # oracle is set up), and the player goes to the portal's landing spot in Everstar Grove.
        assert_receive {:sent, :server_spell_go, _, :ok}, 6_000
        assert_receive {:teleport_to, location}, 6_000
        assert location.world_id == 990
        assert location.world_zone == 2432
        assert location.position == {666.234, -956.92, -3300.236}
      end
    end

    # The client offers the Portal to Celestion only to a player on The Path to Celestion or one who has beaten the
    # Firestorm Tank. The way back asks for the quest, so nobody arrives in Everstar Grove without a portal to return by.
    test "does not move a player who never took The Path to Celestion", %{id: id} do
      zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))

      guid =
        enter(zone, connection(),
          id: id,
          position: @celestion_portal,
          character: [level: 5],
          health: 10_000
        )

      collect_packets(200)

      press(zone, guid, unit(zone, 37049, @celestion_portal))

      refute_receive {:teleport_to, _}, 1_500
    end
  end

  test "using a unit is logged with the unit and its creature (nothing else says a click arrived)",
       %{id: id} do
    MemoryStore.save_quest(id, %{id: 6844, state: 1, flags: 2, objectives: [0], reset: nil})
    zone = start_zone(world_id: 990, instance_id: 800_000 + System.unique_integer([:positive]))
    at = {652.0, -957.6, -3287.0}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 4], health: 10_000)
    collect_packets(200)
    portal = unit(zone, 32269, at)

    previous = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous) end)

    log =
      capture_log(fn ->
        press(zone, guid, portal)
        # The activation completes with the cast: the move is what says it did.
        assert_receive {:teleport_to, _}, 6_000
      end)

    assert log =~ "[Activate] player #{guid} used unit #{portal} (creature 32269)"
  end

  # Player reports 3344 and 3720 (#2792): the vent of the wreck at the Ancient Crash Site did nothing, and then led to the
  # ledge of the door's controls, which is inside the hull too. The ground outside lies 25 m under the hull's rooms.
  test "the Air Vent of the Cassian wreck in Wilderrun ends on the ground outside", %{id: id} do
    zone = start_zone(world_id: 22, instance_id: 800_000 + System.unique_integer([:positive]))
    # Where the player of the report stood.
    at = {2528.9, -735.0, -2692.0}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 37], health: 10_000)
    collect_packets(200)

    press(zone, guid, unit(zone, 49_609, at))

    assert_receive {:teleport_to, location}, 6_000
    assert location.world_id == 22
    {:ok, outside} = BezgelorData.Store.get_world_location(22_616)
    {x, y, z} = location.position
    assert abs(x - outside.position0) < 0.5 and abs(y - outside.position1) < 0.5 and abs(z - outside.position2) < 0.5
    assert y < -755
  end

  # The other way out for a player shut in there (faction 167 Exile, 166 Dominion).
  test "/c stuck from inside the wreck leads to a Holo-Crypt well outside it" do
    here = {2524.2, -738.8, -2703.7}

    for faction <- [167, 166] do
      ctx = %{world_id: 22, position: here, faction_id: faction}
      assert {:ok, location, :resurrection_point, _label} = BezgelorWorld.Stuck.destination(ctx)
      assert location.world_id == 22
      {x, _y, z} = location.position
      assert :math.sqrt(:math.pow(x - 2524.2, 2) + :math.pow(z + 2703.7, 2)) > 60
    end
  end
end
