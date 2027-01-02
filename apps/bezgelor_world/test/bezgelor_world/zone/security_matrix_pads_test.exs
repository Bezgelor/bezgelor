defmodule BezgelorWorld.Zone.SecurityMatrixPadsTest do
  @moduledoc """
  Report 4343 (issue 3949): "Defeat the Custodian" (7922) sends an Exile into Primary Security Matrix E2400 under
  Farside's Bio-Dome 3, and the teleporter there did nothing. "Face the Custodian" (7997) is the Dominion's, with
  D2401.

  QuestDirection 529 (530) lists the room and then WorldLocation2 37247 (37249) for a player anywhere else: the pad
  outside. The room's exit marker (WorldZone 2400 to 37248, 2401 to 37250) is the pad inside. A recording
  (youtube 4euUaA8luac, 14:19 to 16:17) shows a player walk onto the one, land on the other and leave by it.
  `tools/teleporters/generate.py`, rule `quest_pad`.

  The client draws each pad outside switched off for the other faction (Creature2 45342 and 45343: ModelSequence 1118
  under prerequisite 18, the Dominion, and 19, the Exiles), so the way in carries its own side only.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.{DesignedSpawns, Teleporters}
  alias BezgelorWorld.Zone.{Instance, PlayerQuests}

  @exile 167
  @dominion 166

  @rooms %{
    exile: %{
      door: "wl37247-wl37248",
      quest: 7922,
      zone: 2400,
      closed_by: 18,
      outside: {1302.532, -931.813, -1196.455},
      inside: {1459.0, -1059.497, -1487.638},
      # Where the player of report 4343 stood.
      stood: {1302.9, -931.8, -1197.9}
    },
    dominion: %{
      door: "wl37249-wl37250",
      quest: 7997,
      zone: 2401,
      closed_by: 19,
      outside: {1440.722, -937.056, -1790.57},
      inside: {1539.444, -1059.497, -1487.922},
      stood: {1440.7, -937.0, -1791.9}
    }
  }

  describe "the data" do
    test "both rooms have a pad in for one faction and a pad out for anyone" do
      for {_side, room} <- @rooms do
        into = Teleporters.get(room.door <> ":in")
        out = Teleporters.get(room.door <> ":out")

        assert into.rule == "quest_pad" and into.provenance == "derived" and
                 into.quests == [room.quest]

        assert into.position == room.outside and into.to.position == room.inside
        assert into.to.world_zone == room.zone
        assert into.closed_by == room.closed_by

        assert out.position == room.inside and out.to.position == room.outside
        assert out.closed_by == nil
      end
    end

    # (the other two pads closed to a faction are one pad with two ways, `CorruptedInstallationPadsTest`)
    test "the rule finds these two doors and no other, and no other pad of Farside is closed to anyone" do
      all = Teleporters.list()

      assert for(t <- all, t.rule == "quest_pad", do: t.id) |> Enum.sort() ==
               Enum.sort(for {_, r} <- @rooms, way <- [":in", ":out"], do: r.door <> way)

      assert for(t <- all, t.world_id == 1421 and Map.get(t, :closed_by), do: t.id) |> Enum.sort() ==
               Enum.sort(for {_, r} <- @rooms, do: r.door <> ":in")
    end
  end

  test "each pad outside is its quest's own unit, in place of the client's map prop of that pad" do
    for {creature_id, prop, room} <- [
          {45_342, 2_723_720, @rooms.exile},
          {45_343, 2_657_769, @rooms.dominion}
        ] do
      assert [unit] =
               for(s <- DesignedSpawns.for_world(1421), s.creature_id == creature_id, do: s)

      assert unit.active_prop_id == prop

      [x, _, z] = unit.position
      {door_x, _, door_z} = room.outside
      assert abs(x - door_x) < 1.0 and abs(z - door_z) < 1.0
    end
  end

  # (the client draws its red screen by the unit's own gate; without the unit it draws the map's prop, still green)
  test "the used console stays in the player's view" do
    for creature_id <- [45_364, 45_365], do: assert(PlayerQuests.kept_when_used?(creature_id))
  end

  describe "a player on the pads" do
    setup do
      zone =
        start_zone(
          world_id: 1421,
          instance_id: 800_000 + System.unique_integer([:positive]),
          load_timeout: 240_000
        )

      {:ok, zone: zone}
    end

    for {side, faction} <- [exile: @exile, dominion: @dominion] do
      @side side
      @faction faction

      test "#{side}: the way in carries its own side", %{
        zone: zone
      } do
        room = @rooms[@side]
        guid = arrive(zone, beside(room.stood), @faction)

        move(zone, guid, room.stood)
        assert_receive {:teleport_to, location}, 3_000
        assert location.world_id == 1421 and location.world_zone == room.zone
        assert location.position == room.inside
      end

      test "#{side}: the pad of the other side is off", %{zone: zone} do
        room = other(@side)
        guid = arrive(zone, beside(room.outside), @faction)

        move(zone, guid, room.outside)
        # (the step reached the pad, which is there and carries nobody)
        assert (room.door <> ":in") in info(zone, guid).teleporters
        refute carried?(zone, guid)
        refute_receive {:teleport_to, _}, 1_000
      end

      test "#{side}: a player who lands inside stays, and the pad carries them out", %{zone: zone} do
        room = @rooms[@side]
        assert_stays_then_leaves(zone, room, @faction)
      end

      test "#{side}: a player who logs in inside the other side's room gets out", %{zone: zone} do
        assert_stays_then_leaves(zone, other(@side), @faction)
      end
    end
  end

  # Enters on the pad inside (as an arrival and a login do), walks off it and back on.
  defp assert_stays_then_leaves(zone, room, faction) do
    guid = arrive(zone, room.inside, faction)
    refute carried?(zone, guid)

    move(zone, guid, beside(room.inside))
    refute carried?(zone, guid)
    refute_receive {:teleport_to, _}, 800

    move(zone, guid, room.inside)
    assert_receive {:teleport_to, %{position: position}}, 3_000
    assert position == room.outside
  end

  defp arrive(zone, position, faction) do
    guid =
      enter(zone, connection(),
        id: 70_000 + System.unique_integer([:positive]),
        position: position,
        character: [level: 31, faction_id: faction],
        health: 100_000
      )

    # (These pads do not fire at a player's first step in the zone: a player walks before they reach one.)
    move(zone, guid, shift(position, 1.0))
    guid
  end

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
  end

  defp carried?(zone, guid), do: Map.has_key?(info(zone, guid), :teleporter_carry)

  # (raises when the zone has started again: the player is gone from it)
  defp info({world, instance}, guid) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))
    Map.fetch!(state.player_info, guid)
  end

  # Off the pad, away from the Custodian.
  defp beside({x, y, z}), do: {x, y, z + 9.0}
  defp shift({x, y, z}, d), do: {x + d, y, z}
  defp other(:exile), do: @rooms.dominion
  defp other(:dominion), do: @rooms.exile
end
